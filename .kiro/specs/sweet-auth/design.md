# Design: Sweet Auth (Pure-Mojo Security & Authentication)

[Architectural review](requirements.md#architectural-review)

**Status:** Normative architecture target; implementation is held by S1 and N1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`.
**Authority:** Sweet Constitution, [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Sweet Memory](../sweet-memory/design.md), [Sweet HTTP Client](../sweet-http-client/design.md), [Sweet State](../sweet-state/design.md), [Sweet Guard](../sweet-guard/design.md), [Authorization Research](authorization-research.md), and [requirements](requirements.md).

---

## 1. Architecture, Library Mapping & Domain-Separated Key Hierarchy

| Reference Library | Sweet Auth Module | Hot-Path / Off-Core Execution |
|---|---|---|
| `argon2-cffi>=25.1.0` | `sweet.auth.argon2` | **Phase 1:** Off-reactor CPU pool (1 pre-faulted `64 MiB` `MADV_DONTDUMP` slab/worker, `INV-M8`-budgeted, reactor-core-disjoint) + `Law L6` `PendingSlot` park + `verify_login_or_dummy` |
| `bcrypt>=5.0.0` | `sweet.auth.bcrypt` | **Phase 2 (`SW302`-gated legacy verify-only):** Off-reactor CPU pool + `PendingSlot` park (`$2b$` unsigned schedule, `72 B` & NUL guards, transparent Argon2id re-hash on login) |
| `itsdangerous>=2.2.0` | `sweet.auth.signer` | **Phase 1:** Core-local zero-alloc HMAC-SHA256/512 (`HMAC(secret, salt)`) + right-split verify-before-decode + signed `Int64` clock-skew bounds |
| `authlib>=1.6.9` | `sweet.auth.jose` & `sweet.auth.oauth2` | **Phase 1 (`EdDSA`, `HS256`, OAuth2/OIDC) / Phase 2 (`ES256`, `RS256` via `SW302`):** Core-local JWT verify (`PublicVerifier` / `HmacVerifier`); lock-free `JwksSnapshot` SWR + atomic one-time `tx_id` OAuth2 FSM |
| **PASETO v4 / PASERK** | `sweet.auth.paseto` | **Phase 1:** Core-local zero-alloc `v4.local` (XChaCha20 + BLAKE2b CMT-4, `MasterKeyRing`) & `v4.public` (strict Ed25519); verifies MAC/sig *before* decrypt/JSON |
| **Root KDF & CSPRNG** | `sweet.auth.kdf` | **Phase 1:** `sweet.platform` OS `getrandom(..., 0)` + keyed BLAKE2b-KDF deriving isolated subkeys per `TokenPurpose` across active + retiring `MasterKeyRing` |
| **Casbin / OpenFGA / OPA / Cedar / Cerbos / Better Auth (ideas only)** | `sweet.auth.z` | **Phase 1 (`LocalAuthorizer`, `SqlAuthorizer`) / Phase 2 (`RemotePdpAuthorizer` via `SW302`):** Fused authorization core: typed relation tuples + virtual schema relations + rewrite rules + compiled predicates |

### 1.1 Ridiculously Simple CVE Elimination: `Verifier[KeyKind, Purpose]` + Subkey KDF
Most historical auth CVEs stem from **reusing one runtime key bag or secret across algorithms and token types** (`RS256 -> HS256` confusion, `alg="none"`, or replaying an OAuth `state` / `id_token` / password-reset token as an API `AccessToken`). Sweet Auth makes both impossible by construction:

1. **`MasterKeyRing` -> Cryptographically Disjoint Subkeys:** Operators configure a `MasterKeyRing` (`1` active 32-byte `MasterKey` + up to `3` retiring rotation keys, or PASERK `k4.local` / asymmetric keyset). At `AppPlan.freeze()`, `sweet.auth.kdf` derives independent 32-byte subkeys per ring slot via keyed BLAKE2b (`BLAKE2b(key=master_key, msg="sweet.auth.v1." || purpose_tag, out=32)`) into `MADV_DONTDUMP` pages for `AccessToken`, `RefreshToken`, `SessionCookie`, `OidcStateTx`, `CsrfToken`, `StreamUpgradeTicket`, `ApiKeyHmac`, and `ClusterRevocationSubkey`.
2. **Disjoint Static Key Types + Bound `TokenPurpose`:** `Ed25519Verifier[Purpose]`, `Es256Verifier[Purpose]`, `Rs256Verifier[Purpose]`, `PasetoLocalCipher[Purpose]`, and `HmacSigner[Purpose]` are distinct Mojo structs with **no runtime cross-family dispatch**. `Purpose` is bound directly into PASETO `implicit_assertion`, `signer` `salt`, or JWT `(typ, aud)` checks—so a valid `RefreshToken`, `StreamUpgradeTicket`, or `OidcStateTx` fails MAC/signature verification if presented to `AuthUser[Claims]`.

---

## 2. Core Data Structures, Compiler Barriers & Zero-Copy Verification

### 2.1 `SecretBytes`, `MADV_DONTDUMP` Slabs & Mojo / LLVM Constant-Time Barriers
Moving a `Movable` value struct with inline secret bytes across stack frames or registers can leave **un-zeroized stack-spill copies**, while LLVM `-O3` (`InstCombine` / `SimplifyCFG` / dead-store elimination) routinely optimizes naive `ct_eq` XOR loops into short-circuit branches and strips dead `memset(0)` calls:

- **Non-`Copyable` Handle-Backed Secrets:** Long-lived keys reside in pinned `MADV_DONTDUMP` `KeySlab` pages (`SWKY` forensic tag, redacted by `sweet dump`); request-scoped secret scratch (`v4.local` plaintext, decoded secrets) allocates via `Arena.alloc(..., is_secret=True)` so `Arena.reset()` wipes `[0 .. secret_dirty_end)` automatically (`P-M12`). Moving a `SecretBytes` handle copies an 8/16-byte descriptor—**never** raw key bytes across stack frames.
- **Opaque LLVM Optimization Barriers:**
  - `ct_eq(a, b)`, `ct_select(mask, x, y)`, and Curve25519/P-256 `cswap` pass accumulator/mask words through an opaque register barrier (`value_barrier(w)` via inline empty `asm volatile("" : "+r"(w))`) so LLVM cannot introduce secret-dependent `je`/`jne` branches or `memcmp` calls.
  - `volatile_zero(span)` writes volatile words/bytes followed by a compiler memory clobber (`asm volatile("" : : "r"(ptr) : "memory")`), preventing dead-store elimination on `deinit` and arena reset.
  - Base64URL and Hex codecs operating on secrets use branchless arithmetic range masks rather than 64/256-byte lookup tables (preventing L1d cache-bank timing leaks).

### 2.2 `PrincipalView` (`128 B` = 2 Cache Lines) & `ParkSafe` `AuthSlotPool`
To prevent `>= 64` role/scope bit-shift UB and multi-tenant issuer spoofing while staying zero-alloc, `AppPlan.freeze()` interns declared roles (`<= 128`, else `SW507`) and scopes (`<= 256`, else `SW507`) into fixed inline bitsets:

| Cache Line / Field | Offset | Size | Purpose |
|---|---:|---:|---|
| **Cache Line 0 — Identity & Lifetime (`64 B` exact)** | | | |
| `subject_span: StringSpan` | `0` | `16 B` | Verified `sub` slice inside `RequestArena` (sync frame only) |
| `tenant_span: StringSpan` | `16` | `16 B` | Pinned `IssuerConfig` tenant or verified first-party `tid` |
| `jti_tag: UInt64` | `32` | `8 B` | Lower 64b of `BLAKE2b(ClusterRevocationSubkey, "jti\0" \|\| tenant \|\| jti)` |
| `key_id_tag: UInt64` | `40` | `8 B` | Lower 64b of `BLAKE2b(ClusterRevocationSubkey, "kid\0" \|\| issuer_id \|\| kid)` |
| `issued_at_s: Int64` | `48` | `8 B` | Signed 64-bit UTC epoch seconds (checked vs `min_issued_at_s`) |
| `expires_at_s: Int64` | `56` | `8 B` | Signed 64-bit UTC epoch seconds (`exp`) |
| **Cache Line 1 — Capabilities & Provenance (`64 B` exact)** | | | |
| `roles_mask: Array[UInt64, 2]` | `64` | `16 B` | Up to `128` frozen roles (0 heap alloc; unknown wire roles -> `None`) |
| `scopes_mask: Array[UInt64, 4]` | `80` | `32 B` | Up to `256` frozen scopes (1 AVX2 `vpand` check in `require_scopes`) |
| `claims_res: UInt64` | `112` | `8 B` | Packed `(start: UInt32, end: UInt32)` `RequestArena` custom `Claims` slice |
| `auth_ver: UInt32` | `120` | `4 B` | Subject `auth_version` watermark for instant password-reset revocation |
| `issuer_id: UInt16` | `124` | `2 B` | Frozen `IssuerId` (`0` = first-party; binds external IdPs to pinned tenant) |
| `auth_scheme: UInt8` | `126` | `1 B` | `PasetoV4Local \| PasetoV4Public \| JwtBearer \| ApiKey \| SessionCookie` |
| `amr_flags: UInt8` | `127` | `1 B` | `MFA_VERIFIED \| HARDWARE_KEY \| FRESH_LOGIN \| FALLBACK_KEY_USED` |

**`ParkSafe` Detachment (`8 B` `AuthSlotHandle` in `PendingSlot`):** `subject_span`, `tenant_span`, and `claims_res` borrow `RequestArena` and are strictly forbidden inside a `PendingSlot` (`SW106`). Because runtime user IDs (`sub` UUIDs/strings) cannot be `.rodata`-interned without a locked global heap map (`INV-M3`/`INV-M6`)—and inlining strings + claims directly into `PendingSlot` would breach the `256 B` `PendingSlot` ceiling (`SW210`)—each worker core pre-allocates a fixed-shape `AuthSlotPool` (`SlotPool[ParkedAuthContext]`, budgeted under `INV-M8`). Before `RequestArena.reset()` on park, the runner copies bounded owned identity (`sub_bytes[<=128]`, `tenant_bytes[<=64]`, `auth_ver`, `issuer_id`, `roles_mask`, `scopes_mask`) into one `ParkedAuthContext` slot and stores only the **`8 B` `SlotHandle[ParkedAuthContext]`** inside `PendingSlot` (`release()` wipes tainted bytes per `P-M12`).

### 2.3 Hardened Zero-Alloc Verification Pipelines

1. **PASETO v4 Path (`v4.local` & `v4.public` — First-Party Default):**
   - **Wire & Base64URL Gate (Stack-Only):** Enforce `len(token) <= 4096`, the exact scheme literal (`"v4.local."` is 9 bytes, `"v4.public."` is 10 bytes), optional `.footer_b64` `<= 512 B` wire length, strict unpadded canonical Base64URL decode on both payload and optional footer (reject `=`, whitespace, and non-zero trailing pad bits), and **decoded payload length `>= 64 B`** (preventing integer underflow when slicing `32 B` nonce + `32 B` tag or `64 B` signature).
   - **Untrusted Footer & `PAE` Rule:** Before MAC/signature verification, decoded `footer_bytes` are **never** passed to a general JSON parser; at most a bounded `<= 64 B` PASERK `k4.lid.` / `k4.pid.` / `kid` prefix is scanned in O(1) to select the `MasterKeyRing` / `PublicKey` slot, and the **Base64URL-decoded `footer_bytes`** (empty `b""` when absent) enter `PAE(...)` per the PASETO v4 specification.
   - **CMT-4 Key Commitment & Pre-Parse Auth:**
     - `v4.local`: Split `32 B` nonce `n`, ciphertext `c` (`len >= 0`), and `32 B` tag `t`. Derive `Ek || n2 = BLAKE2b(key=k, msg="paseto-encryption-key" || n, out=56)` (`Ek = out[0..32]`, `n2 = out[32..56]`) and `Ak = BLAKE2b(key=k, msg="paseto-auth-key-for-aead" || n, out=32)`. Compute `t' = BLAKE2b(key=Ak, msg=PAE("v4.local.", n, c, footer_bytes, purpose_assertion), out=32)`. Verify `ct_eq(t, t')` **before** XChaCha20 decrypting `c` with **`(key=Ek, nonce=n2, counter=0)`** (never `n[0..24]`) into `Arena.alloc(..., is_secret=True)`. Encryption always draws `n` (`32 B`) from `sweet.platform` OS CSPRNG (`getrandom`).
     - `v4.public`: Verify strict RFC 8032 §5.1.7 Ed25519 signature over `PAE("v4.public.", m, footer_bytes, purpose_assertion)` **before** touching message `m`.
   - **Claims & Revocation:** Parse strict non-duplicate RFC 8259 JSON + RFC 3339 UTC timestamps (`exp` required, `nbf`, `iat`, `iss`, `aud`), check `RevocationFilter` (`~10 ns`), and populate `PrincipalView`.

2. **High-Entropy API Key Fast-Path (`~200 ns`, Zero CPU Pool):**
   - Keys follow `sw_live_<8B-public-id>_<32B-secret>` (256-bit CSPRNG entropy). Lookup indexes by the 8-byte public ID and verifies `ct_eq(stored_mac, BLAKE2b(key=ApiKeySubkey, msg=secret))` directly on the reactor core—reserving Argon2id strictly for low-entropy human passwords.

3. **JOSE / JWT Path (`EdDSA`, `HS256` in Phase 1; `ES256`, `RS256` Phase-2 `SW302`-Gated — Third-Party OIDC Interop):**
   - **Wire & Header Firewall (`512 B` Stack Scratch):** Enforce `len(jwt) <= 8192`, 3-segment split, and canonical unpadded Base64URL decode of header (`<= 512 B`). Parse with duplicate-key rejection; **unconditionally reject** `jku`, `x5u`, `jwk`, and `x5c` (blocking SSRF and self-signed key injection); reject empty, duplicate, or unknown `crit` headers (RFC 7515 §4.1.11); enforce expected `typ` and static `Verifier` algorithm family (`alg="none"` structurally absent, `SW504`).
   - **Strict Cryptographic Primitives:**
     - **Ed25519 (`EdDSA` & `v4.public`, Phase 1):** Reject non-canonical encodings of $A$ or $R$ ($y \ge 2^{255}-19$ or `(x=0, sign=1)`), reject $S \ge L$ (non-malleable), reject small-order torsion points (`[8]A == O` or `[8]R == O`), and check cofactored $[8][S]B = [8]R + [8][k]A$.
     - **ECDSA (`ES256`, Phase-2 `SW302`-gated):** Require exact `64 B` IEEE P1363 `r || s` (reject ASN.1 DER/BER), enforce $1 \le r, s < n$ (blocking `CVE-2022-21449` zero signatures) and NIST SP 800-56A on-curve non-infinity JWKs; sign with hedged RFC 6979 deterministic nonces + low-S ($s \le (n-1)/2$) normalization.
     - **RSA (`RS256`, Phase-2 `SW302`-gated):** Verify-only default (signing disabled unless explicit opt-in with RSA blinding); require odd `n` with `2048 <= modulus_bits <= 4096` and odd `65537 <= e <= 2^32 - 1` (`SW504`); reconstruct exact RFC 8017 `EM'` (`0x00 || 0x01 || 0xFF* || 0x00 || DigestInfo_SHA256 || hash`) and verify `ct_eq(EM, EM')` with **zero ASN.1 parser** (eliminating Bleichenbacher padding attacks).
   - **Claims, Tenant Pinning & Revocation:** After signature verification, decode claims (`<= 4096 B`, no duplicate keys), check `exp`/`nbf`/`iat` (`clock_skew_s <= 60 s`), `iss` -> `IssuerConfig` (enforcing `pinned_tenant_id` for external IdPs, `SW506`), `aud`, and `RevocationFilter`.

4. **`itsdangerous>=2.2.0` Compatible `Signer` / `TimestampSigner`:**
   - Derives `subkey = HMAC-SHA256(secret, salt)` (`key_derivation="hmac"`, where Sweet's native default sets `salt = "sweet.signer.v1." || purpose_tag` and external Python `itsdangerous>=2.2.0` interop passes the caller's exact frozen `salt`; `SHA-1` / `django-concat` rejected with `SW504` unless `LegacyItsDangerousSha1Compat` is explicitly enabled); right-splits `sep` (default `'.'`, verified disjoint from Base64URL at freeze) and checks `ct_eq` MAC over raw `payload [|| sep || ts]` **before** decoding signed `Int64` timestamps (`now_s - ts_s <= max_age_s` and `ts_s <= now_s + max_clock_skew_s`) or payload bytes across `<= 8` `fallback_keys`. A pinned `itsdangerous>=2.2.0` compatibility vector freezes the exact derivation and wire bytes.

---

## 3. Off-Reactor Password Pool, JWKS SWR, OAuth2 FSM & Revocation

### 3.1 Off-Reactor Password Pool (`Law L6` Detachment + Anti-Enumeration)
- **Zero-`mmap` Pre-Faulted Scratch & CPU Isolation:** Argon2id (`m=64 MiB`) never allocates at runtime. Each password worker thread (`N_pw` configured at boot, pinned strictly outside reactor `sched_setaffinity` CPU cores so DRAM bandwidth bursts never cause `SW409` reactor stalls) `mmap`s and pre-faults one `64 MiB` `MADV_DONTDUMP` scratch slab at startup (`N_pw * 64 MiB` pre-charged in the `INV-M8` startup memory ledger) and volatile-wipes used lanes on completion.
- **`Law L6` Arena Reset Before Park:** On `hash_password` / `verify_login_or_dummy`, the reactor validates `!contains_nul(pw)` and `len(pw) <= 1024` (`<= 72` for Phase-2 `$2b$` legacy bcrypt verify), copies `(pw, phc_or_dummy_hash, deadline_ns)` into a bounded `SecretPendingPayload` (`MADV_DONTDUMP`), **immediately resets `Request_Arena`** (`0` pinned 64 KiB blocks while parked), and parks on `PendingSlot`.
- **Constant-Work Enumeration Defense & Load Shedding:** Missing-username logins substitute a process-boot-generated dummy PHC hash with identical `(m, t, p)` parameters so queue wait + Argon2id runtime match valid accounts. Dequeued jobs past `deadline_ns` or with cancelled waiters abort immediately without hashing; full queues shed via `Outcome.Abort(CapacityShed)` (`503` + `Retry-After`) behind `sweet-guard` per-IP/account GCRA limits.

### 3.2 Lock-Free Epoch-Published `JwksSnapshot` (SWR + `stale-if-error`)
- **Zero-Lock Cross-Core Reads & Pre-Filtered `32`-Key Cap:** Each configured OIDC `IssuerId` filters upstream JWKS entries to signing keys matching configured algorithms (`use == "sig"` or omitted, matching `alg`/`kty`, discarding encryption/unrelated keys before admission) and publishes an immutable `JwksSnapshot` (`Array[JwkEntry, 32]` = up to `16` active + `16` retiring grace keys, plus `snapshot_gen: UInt64`). Reactor cores observe `snapshot_gen` with an acquire load and copy updated key entries into core-local storage only when it advances; publication uses a release store. Retired snapshots remain leased until quiescent readers drain.
- **Outage Resilience & Rotation Overlap:** Background `SingleFlight` refresh triggers asynchronously at `soft_ttl` (e.g., `80%` of `Cache-Control: max-age`) while serving warm keys (`stale-while-revalidate`). If the upstream IdP returns `5xx` or times out, un-revoked keys continue serving up to `hard_stale_ttl` (`stale-if-error`). Replaced keys remain valid for `retired_key_grace_s` (default `300 s`, bypassed on emergency flush). Unknown `kid` misses obey a per-issuer `min_refresh_interval_s` (`10 s`) plus a 64-slot negative-`kid` ring (`60 s`) so random-`kid` floods trigger at most `0.1` req/s outbound over `sweet-http-client` (`HTTPS`, `EgressPolicy.PublicOnly` or explicit `EgressPolicy.AllowInternal(cidr_allowlist)` for private-VPC enterprise IdPs).

### 3.3 OAuth2 / OIDC Transaction Binding & Refresh-Token Family Reuse Detection
- **Atomic One-Time OAuth Transaction (Multi-Tab & Multi-Core Safe):** Authorization redirects mint a 128-bit CSPRNG `tx_id` and store `(tx_id, state, pkce_s256_verifier, oidc_nonce, exact_redirect_uri, provider_iss)` either in a `sweet-state` one-time flow slot or a transaction-suffixed `v4.local`-encrypted `__Host-sweet_oauth_tx_<tx_id_short>` cookie (`HttpOnly; Secure; SameSite=Lax; Path=/; Max-Age=600`, preventing concurrent browser tabs from overwriting each other). Callback handling verifies `ct_eq(state)` and RFC 9207 `iss == provider_iss` (blocking multi-IdP mix-up), **atomically claims/consumes `tx_id` server-side once** (`NodeExact` atomic ring on single-node deployments or shared CAS store on multi-instance deployments, plus `Set-Cookie: Max-Age=0`) so concurrent callback replays across `SO_REUSEPORT` cores cannot double-redeem authorization codes, exchanges the code over `HTTPS` (`EgressPolicy.PublicOnly` or explicit `AllowInternal`, `0` cross-origin redirects), verifies OIDC `nonce`/`aud`/`azp`/`at_hash`/`c_hash`, and rotates the session ID.
- **Refresh-Token Family Revocation:** First-party refresh tokens carry `(family_id, rotation_counter)`. Atomic compare-and-increment (`UPDATE ... WHERE family_id = $1 AND rotation_counter = $2`) rotates valid tokens; if a smaller (already-spent) `rotation_counter` arrives, the entire `family_id` is immediately revoked and logged via `WideEvent` (`auth.refresh_token_reuse_detected`).
- **Transport CSRF & Browser Stream Upgrade Gate:** `AppPlan.freeze()` requires CSRF verification (`Sec-Fetch-Site` check + purpose-bound `CsrfToken`, `SW505`) on every mutating route (`POST`/`PUT`/`PATCH`/`DELETE`) accepting `CookieAuth`, while `Bearer` / `ApiKey` header extractors remain stateless (and URL query-string credentials are rejected). Because browser `WebSocket` and `EventSource` cannot send custom `X-CSRF-Token` headers, credentialed upgrades enforce strict `OriginMatcher` (`Origin` mandatory on WS; `Sec-Fetch-Site == "same-origin"` + `Origin`/`Referer` match on SSE) plus either a `POST`-minted short-lived (`<= 30 s`) single-use `TokenPurpose.StreamUpgradeTicket` or `__Host-` `SameSite=Lax|Strict` cookie binding (with first-frame `CsrfToken` verification before any mutating `Duplex` WebSocket message runs).

### 3.4 Core-Local Zero-I/O `RevocationFilter` (4-Way Cache-Line Buckets + Monotonic Tenant-Floor Eviction)
Stateless short-lived access tokens (`ttl <= 5..15 min`) pair with an epoch-replicated core-local `RevocationFilter` (`INV-M8`). Keys are cryptographically domain-separated across kinds, tenants, and issuers via `BLAKE2b-128(key=ClusterRevocationSubkey, msg=kind_tag || len_le16(tenant) || tenant || u16_le(issuer_id) || raw_id)` (eliminating 64-bit cross-kind/cross-tenant hash collisions and per-node random SipHash seed mismatch). Publication uses release/acquire on an epoch snapshot or SPSC delta ring; emergency key blocklists take a synchronous/fail-closed path:
1. **4-Way Cache-Line `jti` Buckets (`64 B` aligned):** Fixed-capacity 4-way set-associative `(jti_tag, expires_at_s)` buckets reclaiming naturally expired slots (`now_s >= expires_at_s`) first and debt-pinning minimum expiry on collision.
2. **4-Way Subject Watermark Buckets + Skew-Dominated Timestamp Floor Promotion:** Maps domain-separated `(tenant_id, issuer_id, subject_id)` to `(min_issued_at_s: Int64, min_auth_ver: UInt32, expires_at_s: Int64)` alongside a bounded per-tenant timestamp floor table (`tenant_floor_issued_at_s`) and `global_floor_issued_at_s`. Acceptance checks **strict** `token.issued_at_s > max(tenant_floor_issued_at_s[tenant], global_floor_issued_at_s)` (eliminating the 1-second boundary race) AND, on subject hit, `token.issued_at_s > entry.min_issued_at_s && token.auth_ver >= entry.min_auth_ver`. On bucket miss: reclaim any expired slot (`now_s >= expires_at_s`) losslessly; if all 4 slots carry active unexpired watermarks, evict `victim = argmin(min_issued_at_s)` and promote **`tenant_floor_issued_at_s[tenant] = max(tenant_floor_issued_at_s[tenant], victim.min_issued_at_s, now_s + max_clock_skew_s)`** (and likewise into `global_floor_issued_at_s` if the tenant floor table saturates). **Critical anti-lockout rule:** per-subject `victim.min_auth_ver` is **never** promoted onto a tenant or global floor — because `auth_ver` is a per-user counter, promoting User A's `auth_ver = 500` to a tenant/global floor would permanently lock out innocent User B (`auth_ver = 1`) even after User B re-authenticates! Because token issuance reads authoritative primary `auth_ver` and `AUTH-03` rejects future-dated tokens (`issued_at_s > now_s + max_clock_skew_s`), every token carrying a stale `auth_ver < victim.min_auth_ver` satisfies `issued_at_s <= now_s + max_clock_skew_s <= promoted_floor` and stays strictly rejected (`issued_at_s > floor` is `False`) while innocent users refresh cleanly without lockout. Deployments that permit stale-replica token minting (violating the primary-read `auth_ver` invariant) MUST fail closed for that tenant/scope on eviction instead. Revocation thresholds remain monotonically non-decreasing (zero false-allow), isolated per tenant (zero cross-tenant DoS), and **never trigger a server-wide fail-closed lockout** under logout floods.
3. **Emergency Key Blocklist:** Inline array of compromised `key_id_tag` values rejecting matching `kid` / `k4.lid` / `k4.pid` tokens in `< 5 ns` while `MasterKeyRing`/JWKS rotates.

---

## 4. Security Invariants (`INV-AUTH-1..10`)

- **`INV-AUTH-1` (Compiler-Fenced Constant Time & Anti-Enumeration Envelope):** Every secret comparison (`ct_eq`), conditional swap/select, secret Base64URL/Hex codec, MAC, stream/AEAD cipher, asymmetric signature, and Argon2id's `Argon2i` half-pass executes in constant time across `value_barrier` fences with zero secret-dependent branches or secret-indexed LUTs; memory-hard Argon2id `Argon2d` passes and Phase-2 `$2b$` bcrypt execute off-reactor inside `verify_login_or_dummy` constant-work envelopes to prevent timing enumeration.
- **`INV-AUTH-2` (Zero Reactor-Core Stalls & `Law L6` Park):** `Argon2id` and `bcrypt` NEVER run on a reactor core (isolated CPU affinity + `INV-M8`-budgeted pre-faulted slabs), NEVER `mmap` per request, and ALWAYS reset `Request_Arena` before parking on `PendingSlot`.
- **`INV-AUTH-3` (Bounded Outbound JWKS/OIDC & SSRF Confinement):** `JwksSnapshot` refreshes are bounded (`SingleFlight` + cooldown + negative-`kid` ring + signing-key pre-filter) with SWR/`stale-if-error` resilience and strict `HTTPS` + `EgressPolicy.PublicOnly` (or explicit `AllowInternal` CIDR) confinement.
- **`INV-AUTH-4` (Dead-Store-Proof Zeroization & `@secret` Redaction):** `SecretBytes` is non-`Copyable`, backed by `MADV_DONTDUMP` slabs or `secret_dirty_end`-tracked arenas, wiped via compiler-fenced volatile stores before release, and redacted across logs, traces, core dumps, and errors.
- **`INV-AUTH-5` (Fail-Closed Default-Deny & Transport CSRF):** Unauthenticated, unauthorized, revoked, query-token, or CSRF-unverified cookie-mutating/upgrade requests fail closed before handler business logic; `AuthPolicy.Strict` is the freeze default and rejects routes lacking an explicit auth extractor or `PublicRoute` (`SW507`).
- **`INV-AUTH-6` (Verify-Before-Parse Envelope):** Every token scheme (`PASETO`, `JWT`, `Signer`, `ApiKey`) validates wire length/floor caps and authenticates its cryptographic MAC/signature **before** decryption, `RequestArena` claims allocation, or full JSON parsing; JWT headers `jku`/`x5u`/`jwk`/`x5c` and unknown `crit` extensions are unconditionally rejected.
- **`INV-AUTH-7` (Type-Separated Keys & `TokenPurpose` Isolation):** Asymmetric public keys, AEAD keys, and HMAC secrets are disjoint types bound to compile-time `TokenPurpose` tags across `MasterKeyRing`; cross-algorithm and cross-purpose token confusion are unrepresentable (`SW504`).
- **`INV-AUTH-8` (Single-Use OAuth `tx_id` & Refresh Family Revocation):** OAuth2/OIDC authorization transactions (`tx_id` + `state` + PKCE `S256` + `nonce` + exact `redirect_uri` + `provider_iss`) consume atomically once server-side; replaying a rotated refresh token revokes its entire `family_id`.
- **`INV-AUTH-9` (Overflow-Free Capabilities, `ParkSafe` Auth Slots & Multi-Tenant Pinning):** Role (`<= 128`) and scope (`<= 256`) bitsets forbid `>= 64` UB shifts and freeze-fail on overflow (`SW507`); parked requests carry an `8 B` `SlotHandle[ParkedAuthContext]` (`SW106`/`SW210`); external `IssuerConfig`s pin `tenant_id` (`SW506`) so cross-tenant claim spoofing is structurally rejected.
- **`INV-AUTH-10` (Staged N1 Cryptographic Verification Gate):** Phase 1 admits only verified pure-Mojo `BLAKE2b`, `SHA-256/512 + HMAC`, `XChaCha20`, `Ed25519`, and `Argon2id` (gating `ES256`, `RS256`, `bcrypt`, and `RemotePdpAuthorizer` with `SW302` until Phase 2); no primitive ships without passing Wycheproof/RFC/PHC vectors, `>= 10^7` differential fuzz inputs, and (for non-memory-hard primitives + `Argon2i`) `dudect` timing checks and LLVM assembly verification of `value_barrier` and `volatile_zero`.

---

## 5. Unified Authorization Core: Typed Relations, Rewrite Rules & Compiled Predicates

`authz` is a one-way module boundary: it consumes `VerifiedPrincipal`/`TenantId` from authentication, but identity code never imports the authorization engine. This keeps credential verification and policy soundness on separate S1/verification gates and allows one to remain held without blocking the other.

### 5.1 Chosen Model

Sweet does not embed Casbin, OpenFGA, OPA, Cedar, Cerbos, or Better Auth. It takes their strongest separable ideas and fuses them into one typed core:

| Source idea | Sweet mechanism | Deliberate difference |
|---|---|---|
| Casbin PERM + domains + effects | Typed schema, tenant-scoped tuples, fixed deny-overrides effect | No per-request matcher strings; no custom/priority effect expressions in the first core |
| OpenFGA/Zanzibar tuples + usersets + computed relations | `RelationTuple`, `SubjectRef.Userset`, `Computed`, `TupleToUserset`, versioned snapshots | Typed IDs; object data stays in the application database; no mandatory remote service |
| Cedar PARC + schema + forbid-overrides | `CheckQuery(subject, action, resource, context)`, deny guards, freeze-time schema validation | Evaluation errors on deny guards block instead of being skipped |
| OPA/Cerbos partial evaluation | `filter()` returns a residual `FilterExpr` with `Exact`/`Superset` completeness | Only a closed, side-effect-free expression language; no raw SQL or general-purpose policy runtime |
| Better Auth statements + org roles | `{ resource: [actions] }` and organization/tenant roles lower to the same core | Server-authoritative decisions only; no plugin runtime, admin UI, or full IdP |
| Casbin/OpenFGA list queries | SQL-pushdown filter plans | Collection filtering is preferred over returning an unbounded ID set |

### 5.2 Frozen Schema

All declarations are inert source syntax until `AppPlan.freeze()`. The compiler emits interned IDs and immutable tables consumed by every reactor core:

```mojo
# Pseudocode only; concrete layout follows the S1 Mojo stability gates.
# No raw pointers escape the frozen plan.

struct AuthzSchema:
    schema_epoch: UInt32
    digest: Blob32                 # canonical schema + predicate digest
    types: TypeTable               # .rodata
    relations: RelationTable
    permissions: PermissionTable
    predicates: PredicateTable
    tuple_index_shape: TupleIndexShape
```

```mojo
struct TypeDecl:
    type_id: TypeId
    name: StringSpan
    relation_ids: Span[RelationId]
    permission_ids: Span[PermissionId]

struct RelationDecl:
    relation_id: RelationId
    allowed_subjects: SubjectTypeSet   # user types, object types, usersets, explicit public
    rewrite: RewriteRule

struct PermissionDecl:
    permission_id: PermissionId
    action_id: ActionId
    resource_type: TypeId
    allow: RewriteRule
    deny: Span[DenyRule]

enum RewriteRule:
    Direct
    Computed(relation: RelationId)
    TupleToUserset(tupleset: RelationId, computed: RelationId)
    Union(children: Span[RewriteRule])
    Intersection(children: Span[RewriteRule])
    Difference(base: RewriteRule, subtract: RewriteRule)
    Not(child: RewriteRule)
    Predicate(program: PredicateId)
    Const(Bool)
```

`Direct` matches a relation tuple (or a declared `FieldCatalog` virtual schema-backed relation such as `owner -> owner_id`). `Computed` evaluates another relation on the same object. `TupleToUserset` follows usersets (for example `document#parent -> folder#viewer`). `Difference` and three-valued `Not` provide structural exclusion (`!expr` in allow or deny rules lowers to `Not(expr)`); neither is a global override on its own. `DenyRule` is a separate top-level guard evaluated against the same request using the same rewrite/predicate grammar; it is the Cedar `forbid` analogue and always overrides an allow.

Objects and subjects are typed and interned at the edge; no policy decision operates on unvalidated text:

```mojo
struct ObjectRef:
    type_id: TypeId
    id: IdSpan                     # borrowed or arena-backed; never a JS-style stringly type

enum SubjectRef:
    User(ObjectRef)
    Userset(ObjectRef, RelationId)  # object#relation, evaluated as a set
    Public(TypeId)                  # explicit public grant only; never an implicit fallback

struct ResourceRef:
    object: ObjectRef
    attrs: AttrView                 # declared fields only; absent field => Indeterminate
```

### 5.3 Role and Statement Sugar

RBAC is not a second engine. A `role` declaration lowers to relations and permissions; a static role hierarchy lowers to `Computed`/`Union` rules in `.rodata`. Role assignments, organization memberships, and direct grants are versioned tuples written at runtime. Better Auth-style statements lower mechanically:

```mojo
# Illustrative authoring surface; exact builder syntax is settled by S1.
# document: [read, update, delete] generates permission/action IDs at freeze.
role "editor" grants "document": ["read", "update"]
role "admin"  inherits "editor" grants "document": ["delete"]

object "document":
    relation owner: User
    relation viewer: User | Group#member
    relation parent: Folder
    permission read: owner | viewer | parent->read
    deny read: archived & !admin
```

The schema compiler MUST reject duplicate declarations, unknown relation/action/type references, subject-type violations, and undeclared fields. Static role hierarchy changes require a new schema epoch; dynamic role *assignments* do not.

### 5.4 Predicate Programs

Attribute predicates are compiled into a bounded, side-effect-free instruction stream over declared fields:

```mojo
enum AttrSource:
    Subject
    Resource
    Context
    Action

struct PredicateProgram:
    fields: Span[FieldRef]          # frozen field IDs + source + type
    ops: Span[PredicateOp]          # closed operator set
    constants: Span[AttrValue]
    max_steps: UInt16
```

The operator set is closed: boolean logic, `Eq`, `Ne`, `Lt`, `Le`, `Gt`, `Ge`, `In`, `Has`, and declared scalar/set membership. Strings are length-bounded and support exact equality/membership; regex, glob, user-defined functions, reflection, allocation, and I/O are absent. Type conflicts and missing fields return `Indeterminate`, never a coerced `false`. The same operators must have SQL equivalents with matching null/unknown behavior, or the filter compiler must conservatively widen/reject the expression.

### 5.5 Compilation, Stratification & Immutability

The freeze pipeline is:

1. Normalize names and lower roles/statements into relations and permissions.
2. Intern object/relation/action/field IDs and validate subject-type restrictions and schema references.
3. Build the relation dependency graph. **Reject any cycle containing a negative edge** (`Difference.subtract` or `Not.child`, `SW511`): unstratified negation has no well-defined least fixed point. Positive recursion is allowed and evaluated to its least fixed point with a runtime depth bound.
4. Compile every predicate against the field catalog supplied by `SchemaNode`/operation schemas; reject unknown fields, unsupported operators, and type mismatches (`SW511`). Multiple deny guards form one `deny_expr` by disjunction, so the effective grant is `allow_expr ∧ ¬deny_expr`; an unknown deny guard is not false, and therefore still blocks.
5. Emit immutable `.rodata` tables, schema/predicate digests, and per-action permission indices. Publish the frozen plan once; workers receive a read-only pointer.
6. Reject any attempt to mutate policy code at runtime. Runtime writes mutate tuples only and advance a snapshot version.

No request ever parses a matcher, compiles a predicate, or resolves a relation by name string.

### 5.6 Three-Valued Truth and Effect Algebra

Evaluation uses `True`, `False`, and `Indeterminate`. This is the smallest algebra that can represent missing attributes, adapter failure, and budget exhaustion without silently granting:

- `Union`: `True` if any child is `True`; `Indeterminate` if no `True` and any `Indeterminate`; otherwise `False`.
- `Intersection`: `False` if any child is `False`; `Indeterminate` if no `False` and any `Indeterminate`; otherwise `True`.
- `Not(child)`: `False` if `child` is `True`; `True` if `child` is `False`; `Indeterminate` if `child` is `Indeterminate`.
- `Difference(base, subtract)`: equivalent to `Intersection([base, Not(subtract)])` — `True` iff `base` is `True` and `subtract` is `False`; `False` if `base` is `False` or `subtract` is `True`; otherwise `Indeterminate`.
- A direct missing tuple is `False`; a store error is `Indeterminate`.
- A predicate with a missing/type-invalid field or exhausted budget is `Indeterminate`.

Overall decision:

```text
if any deny guard is True:                     Deny
else if any deny guard is Indeterminate:       Deny (fail closed)
else if allow rule is True:                    Allow
else if allow rule is Indeterminate:           Indeterminate (publicly denied)
else:                                          Deny (default deny)
```

An errored deny guard is treated exactly like an `Indeterminate` deny guard. This deliberately diverges from Cedar's skip-on-error: a broken guardrail must never disappear and allow the request. The client receives a generic denial or concealment result; operator diagnostics retain the rule/relation IDs and error class.

---

## 6. `Authenticator` and `Authorizer` Traits

### 6.1 Request-Path Traits

`Authenticator` proves identity. `Authorizer` decides access. Keeping them separate prevents a verified token from being mistaken for an authorization decision and lets authentication be swapped independently from the authorization engine.

The Mojo below is an illustrative authoring surface, not a claim that the locked compiler admits every construct literally. The implementation uses one concrete/generic engine selected at freeze, not a runtime trait object. `authenticate` returns one `Outcome[AuthResult, AuthError]` (principal + context), not an `out` channel plus a second return. Compiled rewrite/filter tables are flat tagged arrays (`kind: UInt8`, `UInt32` child indices), not recursive payload enums. No `Span` or borrowed arena data crosses a `PendingSlot` park.

```mojo
struct AuthResult[Principal: Movable]:
    principal: Principal
    context: AuthContext

trait Authenticator[Principal: Movable]:
    def authenticate(
        self,
        request: RequestView,
    ) -> Outcome[AuthResult[Principal], AuthError]

trait Authorizer:
    def snapshot(
        self,
        consistency: Consistency,
    ) -> Outcome[AuthzSnapshot, AuthzError]

    def check(
        self,
        query: CheckQuery,
        snapshot: AuthzSnapshot,
    ) -> Decision

    def filter(
        self,
        query: FilterQuery,
        snapshot: AuthzSnapshot,
    ) -> FilterPlan
```

- `authenticate` may perform off-reactor work (password, JWKS, OAuth exchange) according to `AUTH-01`..`AUTH-10`; it returns `AuthResult` (`PrincipalView` / `SlotHandle[ParkedAuthContext]` plus bound tenant/org context). It never evaluates object permissions.
- `snapshot` acquires the pinned read view and may wait for a bounded consistency target. `check` and `filter` are total: they always return a `Decision`/`FilterPlan`, though remote adapters may perform bounded I/O and encode timeout/failure as non-allow values. They never throw on the request path and never return `Allow` on an error.
- Engines implement the same trait: `LocalAuthorizer`, `SqlAuthorizer`, `RemotePdpAuthorizer` (`SW302`-gated until Phase 2). A test/fake engine can implement it deterministically for AX and verification.
- Tuple administration is a separate `AuthzTupleStore` trait (write batch, expected version, return version token) implemented by local/SQL stores and vendor-specific remote adapters. Read authorization does not require mutable global state.

### 6.2 Query, Decision & Filter Types

```mojo
struct CheckQuery:
    tenant_id: TenantId
    subject: SubjectRef
    action: ActionId
    resource: ResourceRef
    context: AttrView

struct FilterQuery:
    tenant_id: TenantId
    subject: SubjectRef
    action: ActionId
    resource_type: TypeId
    context: AttrView
```

`tenant_id` is mandatory and derived from the verified principal/session, never from an untrusted body/query field. The engine rejects a subject/resource whose tenant does not match it, and every tuple index/filter predicate includes the tenant component. A type/ID collision across tenants cannot match.

```mojo
enum Decision:
    Allow(reason: ReasonCode)
    Deny(reason: ReasonCode)
    Indeterminate(reason: ReasonCode)

enum Completeness:
    Exact
    Superset

enum FilterPlan:
    AlwaysAllow
    AlwaysDeny(reason: ReasonCode)
    Conditional(expr: FilterExpr, completeness: Completeness)
    Unsupported(reason: ReasonCode)
```

`ReasonCode` is a small stable enum (unknown action, no grant, explicit deny, attribute missing, depth exceeded, adapter unavailable, and so on). It is for server telemetry and AX diagnostics; the public HTTP mapper collapses all non-allow results to a generic denial/concealment or `503` without policy details.

### 6.3 Snapshot & Park Lifetime

An `AuthzSnapshot` is a pure immutable value: schema epoch, monotonic version, store identity, and optional consistency token. It carries no lease, pointer, core-local cursor, database connection, or request-arena borrow; it is `Copyable` and safe to pass by value into `check`/`filter`. Passing it does not transfer ownership.

Adapter read views distinguish non-blocking memory pins from core-owned transactional connection handles:

- `LocalAuthorizer` pins an immutable in-memory snapshot under an RCU/quiescent-state or append-only scheme for one synchronous check segment (zero I/O, zero parks). Publication uses release/acquire ordering, and retired snapshots remain leased until quiescent readers drain. If an operation parks on unrelated I/O between two local checks, it drops the RCU pin before parking and re-pins + re-validates `AtLeast(snapshot.version)` on resume.
- `SqlAuthorizer` binds a core-owned `REPEATABLE READ` PostgreSQL transaction via an **`8 B` `ParkSafe` generational `DbTxHandle(conn_slot_idx: UInt32, generation: UInt32)`** pinned to the owning worker core across the operation's entire `load -> check -> handler mutate -> Same-Tx Idempotency commit` sequence (or multi-page `Superset` post-check). Because every async SQL query parks on `PendingSlot` while awaiting socket CQEs, dropping the transaction on park would release `FOR UPDATE` row locks and open a second MVCC snapshot on resume—breaking `INV-AUTH-13` (New-Enemy) and atomic mutation guarantees. Instead, `DbTxHandle` stays pinned on its home core, bounded by `OperationSpec.deadline_ms` and the `SW404` transaction-duration guard (forbidding outbound HTTP parks inside an open DB transaction), and rolls back deterministically via `OUT-6` on `Fail`/`Abort` (`EAGAIN -> poison+close`).
- A synchronous `LocalAuthorizer` check may read `RequestArena` slices in place. Any operation that parks (`SqlAuthorizer` or `RemotePdpAuthorizer`) detaches principal/query inputs into core-local `AuthSlotPool` / bounded engine pending slots via `8 B` `SlotHandle`s before `RequestArena.reset()` (`Law L6`, `SW106`/`SW210`)—never retaining a `Span` or pointer into a reset `RequestArena`.

### 6.4 Identity Claims Versus Authorization State

`VerifiedPrincipal` role/scope bitsets remain useful for coarse route capabilities (`AUTH-06`) and cheap UX hints. They are not the authoritative source for object-level grants. Object-level roles, memberships, and sharing relations are versioned tuples evaluated against the snapshot, so a role revocation takes effect when the authorization snapshot advances rather than when a long-lived JWT happens to expire. Bitsets are a derived cache/hint, not a second role authority; when a token claim and tuple state disagree, tuple state wins. Applications that intentionally make token claims authoritative can model them as declared subject attributes, but the framework SHALL NOT silently treat a verified token as a current object grant.

---

## 7. Check Evaluation

### 7.1 Algorithm

1. Intern/validate the subject, resource, action, and context against the frozen schema. Unknown action, resource type, relation, or malformed object ID is `Indeterminate`/deny.
2. Pin the supplied `AuthzSnapshot`; reject snapshots from another schema epoch.
3. Evaluate the permission's deny guards and allow rewrite with three-valued semantics. Use the tuple store's forward index for direct/relation lookups and the reverse index for usersets.
4. Resolve `TupleToUserset` by expanding the tupleset relation to candidate objects and evaluating the computed relation on each candidate. Expansion is bounded by tuple fanout and depth.
5. Memoize results by `(relation_id, resource_type, resource_id, subject)` in a request-scoped bounded table. The memo never crosses a snapshot version.
6. Apply the effect algebra, emit a stable reason code, and (when enabled internally) a compact proof/trace of the determining guard or grant. The trace is not exposed to untrusted clients.

### 7.2 Termination and Budgets

- Positive recursion is evaluated as a least fixed point. A DFS "in progress" marker may return `False` only within an active semi-naive SCC iteration; the engine MUST NOT memoize a value computed under an in-progress assumption and **MUST converge the entire runtime `(ObjectRef, RelationId)` SCC to its fixed point (or map budget exhaustion to `Indeterminate`) before publishing memo entries or crossing any negative-polarity boundary (`Difference.subtract`, `Not`, `DenyRule`)**. Otherwise an unconverged temporary `False` on a positive userset cycle (e.g., cyclic `Group.member`) underneath `Difference.subtract` or `DenyRule` would invert to `True` and grant unauthorized access, or `A.computed(B), B.computed(A)` would become evaluation-order-dependent.
- Negative static recursion is impossible in a frozen schema because cycles containing a `Difference.subtract` or `Not.child` edge are rejected at `AppPlan.freeze()` (`SW511`). This is a compile-time property, not a runtime hope.
- Freeze-configurable bounds cover relation depth, userset expansion width, tuple reads, predicate steps, memo entries, and total decision budget. The initial defaults are deliberately conservative and may be raised by measurement, not by silently falling back to allow.
- Any limit breach yields `Indeterminate`/deny, increments a bounded `authz_budget_exhausted_*` counter, and records the operation/action IDs in the `WideEvent`. No raw attributes or secrets are logged.

### 7.3 Attribute Evaluation

`AttrView` exposes only fields declared by the action/resource schema. The view may project selected fields rather than copying an entire ORM row; missing fields are distinct from null values. Null handling is explicit and identical in the in-memory and SQL evaluators. Predicates never read ambient state, clocks, randomness, or I/O; time/IP conditions belong in the request `context` supplied by a declared middleware, not inside policy code.

### 7.4 Check Cost Model

The intended hot path is a bounded graph walk over cached tuple indexes: no policy parsing, no SQL, no network, and no heap allocation outside the request arena/bounded memo for `LocalAuthorizer`. Static role hierarchy fragments can be resolved to masks or compiled relations at freeze. `SqlAuthorizer` may execute one indexed query/CTE per check; callers should prefer `filter()` for collections. No adapter may loop `check()` over every row of a list endpoint.

---

## 8. Snapshots, Consistency, and the New-Enemy Problem

### 8.1 Versions and Tokens

Tuple writes advance a monotonically increasing authorization version. Each write returns a `ConsistencyToken`; local/SQL adapters use a scalar version, while remote adapters may use an opaque token. A token is meaningful only for the policy lineage that produced it (schema epoch + store identity). `AtLeast(token)` is a freshness floor, not an exact-version request: the adapter may serve a newer snapshot.

```mojo
enum Consistency:
    Latest
    AtLeast(token: ConsistencyToken)
```

`Latest` may serve the adapter's current snapshot. `AtLeast` MUST NOT serve an older snapshot. If the adapter cannot reach the floor within its bounded wait, it returns `Unavailable`/`Indeterminate`; it never substitutes a cached older decision.

### 8.2 The New-Enemy Rule

Consider: Bob is removed from `folder:A` at version 10; Alice then adds `document:D` to `folder:A` at version 11. If a request reads `D` at version 11 but evaluates the folder relation at version 9, Bob sees the new document. The stale grant is a security bug even though each individual read was "successful."

Sweet enforces New-Enemy safety via two deployment-matched rules without polluting shared-DB schemas:

- **Shared PostgreSQL Database (Default — Zero Mandatory `authz_token` Column on Domain Tables):** When resource tables and `authz_tuple` share one PostgreSQL database, the operation reuses one core-pinned `REPEATABLE READ` transaction (`DbTxHandle`) across data fetch, filter pushdown, object check, and `Superset` post-check. PostgreSQL MVCC snapshot identity guarantees that resource visibility and tuple state are observed at the exact same commit boundary—no extra `authz_token` column is required on domain tables.
- **Separate Tuple Store (`LocalAuthorizer` Replica or `RemotePdpAuthorizer` — Single-Row `authz_token` Floor):** When resource rows live in a separate store from the authorization tuples:
  - Every resource row whose visibility depends on authorization state carries a commit-visible `authz_token` written or advanced whenever an authorization-relevant field (`owner`, `tenant`, `parent`, `visibility`, sharing scope, and schema-declared equivalents) changes.
  - For a single-row check, the framework loads the row internally (never exposing it to the handler), computes `effective_floor = max(caller_token, row.authz_token)`, and acquires/refreshes the snapshot at `AtLeast(effective_floor)` before checking. `AtLeast(token)` is valid only when `token` denotes a commit-visible state for that store (never an allocated-but-uncommitted sequence number).
  - For a collection, v1 requires tuples and resource rows in one shared PostgreSQL database under one `REPEATABLE READ` transaction (`DbTxHandle`). Cross-store collection filters are `Unsupported` (`SW512`) because `MAX(authz_token)` or scalar watermarks cannot prove MVCC visibility across independent commit clocks.

### 8.3 Atomic Check and Mutation

For a mutation, a check followed by an unrelated write is a TOCTOU hole: ownership can change between the decision and the commit. The operation SHALL either:

- open a core-pinned `DbTxHandle`, load the row with `FOR UPDATE` (holding the lock across async SQL parks within `deadline_ms`/`SW404`), check both current state and intended post-state, and write in the same transaction;
- use a conditional update whose `WHERE` includes the authorization-relevant predicates/version; or
- re-check immediately before commit under the same lock/snapshot.

If a mutation changes an authorization-relevant field, it requires its own declared action/contract (`SW510`) and is authorized against both old and proposed new state. `authorization_relevant_fields` is declared in the frozen schema so `AppPlan.freeze()` rejects contracts that cannot make their write atomic.

### 8.4 Snapshot Acquisition and Local Deployment

- `LocalAuthorizer` publishes immutable snapshots via an epoch pointer. Writes are serialized through one authoritative process; reactor cores read without locks. In a multi-instance deployment, a process-local snapshot is not authoritative unless every instance receives all writes; otherwise use `SqlAuthorizer` or a remote PDP. A bounded read-replica/local cache is allowed only with an explicit `AtLeast` mechanism and fail-closed behavior. When resource data lives in a different store, the commit-visible single-row token rule in §8.2 applies; cross-store collections are `Unsupported` (`SW512`) in v1.
- `SqlAuthorizer` reads tuple tables (and virtual schema-backed relation columns) inside the operation's `REPEATABLE READ` transaction (`DbTxHandle`). Its version source is a commit-visible tuple revision, not a raw sequence allocation. It uses `FOR UPDATE`/`FOR SHARE` row locks only on mutations; read checks remain pure index lookups. If application data and tuple tables share one PostgreSQL database, `DbTxHandle` MUST be reused across the entire operation; opening a second connection snapshot is forbidden.
- `RemotePdpAuthorizer` (`SW302`-gated until Phase 2) uses the vendor's consistency token capability when available. Without a commit-visible token, `AtLeast` requests fail closed. A remote collection filter is usable only when the PDP returns Sweet's canonical JSON `FilterExpr` wire schema plus a verifiable snapshot floor at least as new as the data; otherwise the adapter returns `Unsupported`. Cross-store collection filters remain `Unsupported` in v1.

### 8.5 Decision Caching

Decision caching is optional and disabled by default for the safest configuration:

- Key: `(schema_epoch, authz_version, tenant_id, subject_type, subject_id, action_id, resource_type, resource_id, context_digest)`.
- Context digest is a collision-resistant digest (BLAKE2b-256 or stronger) and a cache hit MUST either compare the canonical context bytes or be restricted to context-free/static queries. A hash-only collision must never produce an `Allow`.
- Entries are bounded per core, tenant-isolated, and invalidated when the snapshot version or schema epoch advances. Old entries are evicted; there is no stale-allow path.
- `AtLeast` requests either bypass the cache or only hit entries proven to have a version at least as new as the floor. A remote/PDP cache is trusted only within its declared consistency capability.
- A local `authz_version` is not proof of a remote PDP's freshness. A remote decision cache is permitted only when the PDP returns a verifiable policy/consistency version and the cache key includes it; otherwise remote caching is disabled and `Allow` is not cached across a policy generation.

### 8.6 Relationship to Credential Revocation

`RevocationFilter` (`AUTH-09`) answers whether a credential/session is still valid. Authorization tuples answer whether a valid principal may perform an action on a resource. Both are checked; an unrevoked token does not imply a grant, and a current grant does not revive a revoked credential. Logout/password reset can therefore block access even before the authorization snapshot advances, while a revoked share is removed by tuple write/version advance.

### 8.7 Separate-Store & Legacy Grant Backfill

When migrating legacy grant tables into `authz_tuple` or enabling separate-store single-row `authz_token` checks, rows lacking a required `authz_token` fail closed until backfilled; `null` is not version `0` (shared-DB `REPEATABLE READ` tables that authorize purely via MVCC do not require an `authz_token` column). The backfill writes legacy grants into tuples and assigns `token = backfill_version` in the same transaction while writes are fenced. A dual-read window uses tuple-wins plus a reconciliation report. Rollback freezes/exports tuples and never silently drops authorization state. A store-birth epoch prevents tokens from a previous deployment from being compared with a new store.

---

### 8.8 Protected artifact release (AUTH-19)

[Sweet Cache](../sweet-cache/requirements.md) owns general cache metadata and invalidation. Auth owns the release decision. Bind each artifact to canonical
TEN-02 bytes for schema epoch, store epoch, authz_version, tenant, issuer, scheme,
subject type and identity, action, resource or normalized filter, policy context,
projection, corpus/retrieval revision and generation settings where applicable.
Index by digest and compare canonical scope before release. A missing dimension
that could affect disclosure disables reuse. Apply this to bodies, query rows,
aggregates, counts, exports, summaries, graph edges, embeddings, citations and answers.

Revalidate credentials and run current check/filter against the pinned snapshot
even on hits. Require matching revisions and scope. Semantic similarity is an
additional selection criterion only. Never populate from unchecked Superset rows
or counts. Preserve secret and purity restrictions. Invalidate on version advance
and reject stale entries even if physical eviction lags.

### 8.9 ExecutionIdentity and independent freshness proofs (AUTH-20/21)

Auth owns the descriptor shared by tasks, scheduler, events and webhooks
`(tenant_id, issuer_id, principal_or_service_id, auth_scheme, enqueue_auth_ver, enqueue_authz_token, correlation_id)`.
Bind it to operation, resource, arguments and credential evidence (issuance time,
expiry, token and session identifiers where applicable) by authenticated envelope
or trusted transactional storage. Never persist bearer secrets. Only static service
definitions may be interned at freeze. Carry dynamic values as bounded owned bytes
or core-local generational handles per TEN-02. A service must still be enabled
with an explicit grant in this tenant. User delegation cannot outlive its evidence.

Commit the entitlement change, version bump and durable revocation publication
intent together. Track contiguous applied positions against authoritative progress.
Missing events, clock uncertainty beyond policy or expired freshness proof disable
allow until repaired. A recent local poll of a lagging replica proves nothing.
At execution require both checks independently.

- Validate AUTH-09 credential floors, expiry, key and session state within
  `max_revocation_stale_ms`. Compare enqueue version against current subject version.
  For high risk require shared authoritative revocation state.
- Acquire a fresh AuthzSnapshot satisfying AtLeast(enqueue_authz_token) **and**
  authoritative execution-time revision for the relevant scope. Require replica
  lag within `max_authz_stale_ms` and catch up to that revision before checking.
  Mutations and high-risk work use primary REPEATABLE READ with authorization
  and writes in the same transaction where supported. Unsupported consistency
  or either unproven bound yields Indeterminate without effects.

Both limits are deployment-declared `max_stale` policies. Absent limits require
authoritative reads or denial. Only bounded infrastructure recovery can retry
an indeterminate check, always with fresh evidence and the original effect key.

---

## 9. Filter Plans, Partial Evaluation, and SQL Pushdown

### 9.1 Closed Filter Algebra

```mojo
enum FilterExpr:
    Const(Bool)
    Compare(field: ResourceFieldId, op: CmpOp, value: AttrValue)
    InSet(field: ResourceFieldId, values: AttrValueSet)
    TupleMember(relation: RelationId, subject: SubjectRef)  # current row is the resource
    And(children: Span[FilterExpr])
    Or(children: Span[FilterExpr])
    Not(child: FilterExpr)
```

Leaves contain only declared resource fields, interned relations, and typed values. Subject/context values are already folded into constants by partial evaluation. `TupleMember` means "the current row is related to `subject` through `relation`"; the SQL compiler may translate direct membership to an `EXISTS` subquery and supported computed/TTU relations to bounded CTEs. It is not a raw predicate string.

`TupleMember` lowering MUST match `check()` semantics for the relation's admitted subject kinds. If the relation admits usersets, the compiled condition includes bounded reverse userset expansion; if it admits `Public`, the condition includes the explicit public-grant disjunct. A relation whose userset/public expansion is not supported by the SQL subset forces `Superset` with mandatory post-check, or `Unsupported`; a direct-membership-only `Exact` plan that omits allowed rows is forbidden.

### 9.2 Partial Evaluation

`filter()` evaluates the permission/rewrite graph with the resource identity and (where needed) resource attributes unknown:

1. Subject, action, context, and static schema facts are known. Fold all decisions that depend only on them.
2. Resource-attribute predicates become `Compare`/`InSet` leaves or small boolean trees.
3. Direct relation tuples become `TupleMember` leaves. Computed/TTU relations expand structurally where the compiler supports them; otherwise the plan is widened conservatively.
4. Explicit deny guards lower to `allow_expr ∧ ¬deny_expr`. If the deny portion cannot be represented soundly, the compiler may drop the deny portion (a superset) and require a post-check, or return `Unsupported`/`AlwaysDeny`. It must never keep a weaker allow condition that omits an allowed row.
5. Unconditional operations collapse to `AlwaysAllow` or `AlwaysDeny`. `AlwaysDeny` returns zero rows without issuing a data query.

### 9.3 Completeness and Soundness

The cardinal rule is **no false negatives**:

- `Exact`: the filter condition is true for exactly the rows `check()` would allow (for the same snapshot and context).
- `Superset`: every allowed row satisfies the filter; extra rows may also satisfy it. Each candidate must pass `check()` before it is released.
- A subset/under-approximation is a correctness bug: it silently hides resources the caller is entitled to see. No fallback path may produce one.
- Widening an unrepresentable **allow** subtree to `True` preserves a superset. Widening an unrepresentable **deny** subtree by dropping it also preserves a superset. Negation reverses polarity: an unrepresentable subtree under negation must widen its nearest positive enclosing expression, or the whole plan becomes `Unsupported` or `Conditional(Const(true), Superset)` with a mandatory post-check. `AlwaysAllow` is reserved for a permission that is provably unconditional (no deny guard, no attribute leaf); a widening fallback MUST NOT emit `AlwaysAllow` because that plan carries no completeness marker and would release rows without a post-check. The compiler never guesses at polarity.
- If no bounded post-check is possible (for example an unbounded collection or an aggregate), the plan is `AlwaysDeny`/`Unsupported`; the operation does not run unfiltered.

### 9.4 SQL Compilation & Virtual Schema-Backed Relations

`SqlFilterCompiler` consumes the frozen `FieldCatalog` and emits a parameterized `BoundFilter`:

- Identifiers come only from `FieldCatalog` (table/column/alias). Values are bound parameters; no string interpolation of values or identifiers.
- **Virtual Schema-Backed Relations (Zero Duplicate Tuple Rows):** `FieldCatalog` may bind structural ownership and foreign-key hierarchy relations directly to domain columns (for example `document#owner -> d.owner_id`, `document#parent -> d.folder_id`, `document#public_viewer -> d.is_public = TRUE`). `SqlFilterCompiler` compiles those relations into native index-friendly column predicates (`d.owner_id = $1`, `EXISTS (SELECT 1 FROM folders f WHERE f.id = d.folder_id AND ...)`), keeping `authz_tuple` lean for dynamic shares/group memberships and preserving PostgreSQL composite B-tree index selectivity.
- Operators map to declared SQL operators only. Their null/unknown semantics must match the predicate interpreter; if a backend cannot represent the semantics exactly, the expression is widened or rejected. A plan is not labelled `Exact` until a generated NULL corpus plus differential execution against the interpreter passes.
- v1 relation membership compiles direct-tuple `EXISTS`, `FieldCatalog` virtual column relations, non-recursive bounded (`<= 2`-hop acyclic) `Computed`/`TupleToUserset` joins (such as `document#parent -> folder#read`), bounded reverse userset expansion, and explicit public-grant disjuncts. Recursive relation cycles, nullable expressions under negation without proven Kleene equivalence, or any construct the compiler cannot prove sound force `Superset` with post-check or freeze-reject `SW512`.
- Recursive SQL CTEs are not part of the v1 filter subset. If a future release adds them, it MUST include a `CYCLE`/visit budget and a `statement_timeout`; AST caps alone do not bound data.
- The compiler enforces AST depth/node/parameter caps and never accepts raw SQL from a remote PDP or user policy.
- The authorization filter is conjoined with domain predicates (tenant, soft delete, lifecycle state). `AlwaysAllow` removes only the authorization conjunction; it never disables tenant/domain constraints.

Example shape:

```sql
-- Row-level predicate for document.read; values are bound parameters.
(d.owner_id = $1
 OR EXISTS (SELECT 1 FROM authz_tuple t
            WHERE t.tenant_id = $2
              AND t.resource_type = $3 AND t.resource_id = d.id
              AND t.relation = $4
              AND t.subject_type = $5 AND t.subject_id = $6)
 OR d.is_public = TRUE)
AND d.tenant_id = $2
AND d.deleted_at IS NULL
AND NOT (d.archived = TRUE AND d.owner_id <> $1)
```

The exact SQL is generated by the compiler, not by the policy author or a remote service.

### 9.5 Post-Check, Resumable Cursors, `read_only_projection`, Counts, and Exports

- **Cursor-Resumable `Superset` Post-Check (Zero Stateless Error Loops):** For `Superset`, candidate rows are fetched in bounded windows (`<= max_scan_rows`) inside the same `DbTxHandle` snapshot, post-checked via `check()`, and only allowed rows are emitted. If `max_scan_rows` candidates are inspected before `page_size` allowed rows accumulate (and underlying table rows remain), the endpoint returns the admitted partial page **with a non-null opaque `next_cursor` advancing past the last scanned candidate key**—never throwing a stateless retryable error that would re-scan page 1 forever, and never returning `next_cursor = null` to falsely imply end-of-collection. Endpoints lacking cursor pagination that cannot bound `Superset` post-checking fail `AppPlan.freeze()` (`SW512`).
- **Direct-to-Wire `read_only_projection` Gate (`SW207`):** Because `read_only_projection` streams PostgreSQL binary columns directly into outbound TX slabs without entity hydration, it is permitted **only** when the frozen filter plan is `AlwaysAllow` or `Conditional(_, Exact)` (all authorization predicates pushed into SQL `WHERE`). Combining `read_only_projection` with a `Superset` plan fails `AppPlan.freeze()` (`SW207`/`SW512`).
- Counts, aggregates, existence probes, and export streams MUST use the same filter plan. A raw `COUNT(*)`/`SUM()` over a superset is forbidden because it counts unauthorized rows. Exact filters may push counts down; superset counts require bounded post-filtering or `Unsupported` (`SW512`).
- Pagination/cursors are computed after authorization filtering (or encode the exact post-checked candidate resume key above). Filtering after `LIMIT`/`OFFSET` without a resume cursor is forbidden.
- `AlwaysAllow` still applies tenant/domain/soft-delete predicates; it only means "no additional authorization predicate."

### 9.6 Filter Cost and N+1 Prevention

Collection operations issue one bounded data query with the authorization predicate embedded (plus bounded post-check queries only for a declared superset strategy). An adapter that can only answer per object is not permitted to loop over an unbounded list; it may return `Unsupported` so the operation can choose a different engine or fail closed.

---

## 10. Object-Level Enforcement, BOLA Prevention, and `CanonicalOpIR`

### 10.1 `AuthzContract` & `AuthzScope`

`OperationSpec` declares one canonical authorization scope so protected resources, creation endpoints, and self-session routes are never ambiguous or duplicated in handlers:

```mojo
enum ResourceBinding:
    Path(param_id: ParamId)
    Query(param_id: ParamId)
    Body(field_id: FieldId)
    Collection(type_id: TypeId)
    Singleton(type_id: TypeId)

enum AuthzMode:
    ObjectCheck
    CreateCheck
    ListFilter

struct AuthzContract:
    action: ActionId
    resource_type: TypeId
    binding: ResourceBinding
    mode: AuthzMode
    consistency: Consistency
    conceal_as_not_found: Bool

enum AuthzScope:
    Public                              # requires PublicRoute
    SelfPrincipal                       # caller's own session/token only (e.g. POST /auth/logout, GET /auth/me); 0 protected object types bound/returned
    Protected(contract: AuthzContract)  # mandatory whenever any protected resource type is bound, created, mutated, or returned
```

- `ObjectCheck` is used when the operation reads, mutates, or deletes an existing protected instance (`Path`, `Query`, `Body`, or `Singleton` binding). The framework loads the instance through the `Authorized[T]` seam, checks it (locking + checking old & proposed post-state on mutations), and only then exposes it.
- `CreateCheck` is used when creating a new protected instance (for example `POST /documents` or `POST /folders/{id}/documents`): no target row exists yet to load, so the framework checks the action against the bound parent container (`Path`/`Body`) or tenant `Singleton` plus the validated Phase-2 proposed post-state attributes (`owner`, `tenant`, `parent`, `visibility`) before insert.
- `ListFilter` is used for collections, counts, exports, and streams (`Collection` binding). The filter is composed before the query and any `Superset` post-check occurs before serialization.
- `AppPlan.freeze()` validates `AuthzScope` and `mode` × `binding` (`SW510`): any operation whose input/output schemas reference a protected `TypeId` MUST use `AuthzScope.Protected` (`SelfPrincipal` is rejected with `SW510` if a protected type appears anywhere in inputs/outputs); `Collection` requires `ListFilter` (or `CreateCheck` when creating inside a tenant root collection); `ObjectCheck` requires `Path`/`Query`/`Body`/`Singleton`.
- Route-level `require_roles`/`require_scopes` bitsets execute in Phase 1 as zero-body-read fast rejections and NEVER substitute for `AuthzScope.Protected`.

### 10.2 Freeze-Time Obligations

`AppPlan.freeze()` SHALL:

1. Verify every operation satisfies `AuthPolicy.Strict` (declares an auth extractor or `PublicRoute`, else `SW507`) and identify every operation whose path/query/body/return schema references a protected object type from the frozen `AuthzSchema`.
2. Require `AuthzScope.Protected(AuthzContract)` on every protected operation and validate `mode` × `binding` + sensitive-field action separation (`SW510`).
3. Validate action/resource/relation IDs, subject types, predicate fields, and negative-edge stratification (`Difference.subtract` / `Not.child` cycle freedom) against the schema (`SW511`).
4. Validate the filter's `FieldCatalog`, virtual/tuple table access, NULL-equivalent operator support, `read_only_projection` exactness (`SW207`), and cursor-resumable bounded post-check strategy (`SW512`).
5. Verify tenant binding rules (`SW506`/`SW510`): external IdPs must pin `tenant_id`, and tenant-scoped operations reject client tenant IDs that disagree with the verified principal/session unless explicitly authorized.
6. Derive AX/OpenAPI metadata from the contract (action/resource IDs and coarse security requirements). Policy internals and rule bodies are not exported to untrusted clients.

Freeze validates the declaration and the generated seam; it is not a whole-program taint analysis. It cannot prove that a handler never loads a second object after checking the first. The guarantee comes from the framework-owned `Authorized[T]` load-check-return seam plus the canonical binding check, not from static data-flow inference over arbitrary handler code.

### 10.3 Canonical Execution Flow (Unified Across `operation-ir.md` & `sweet-guard`)

```text
1-3. Pre-Router Perimeter -> Route Match -> Phase-1 Parts (0 body bytes read)
4.   Authenticate & RevocationFilter -> Transport CSRF -> Principal/Route GCRA
     -> Optional coarse role/scope bitset pre-filter (0 body bytes read; 401/403/429 exit early)
5.   Bounded Phase-2 Body Parse + Streaming BLAKE2b-256 request_hash (only if route has body;
     zero DB connections or row locks held while reading client socket bytes)
6.   Canonical Resource-ID Check (reject mismatched path/query/body IDs closed)
     -> AuthzContract Enforcement:
          • ObjectCheck: open/reuse core DbTxHandle (REPEATABLE READ; FOR UPDATE on mutation),
            load row (or separate-store row + AtLeast(max(caller_tok, row.authz_token))),
            check(old_state [+ proposed_post_state]) -> Allow exposes Authorized[T]; else 403/404
          • CreateCheck: open/reuse DbTxHandle, check(parent_or_tenant + proposed_post_state)
          • ListFilter:  open/reuse DbTxHandle, compile BoundFilter (+ resumable Superset post-check)
7.   Idempotency-Key Claim/Replay (principal-scoped; replay checks active credential & receipt TTL)
     -> App Middleware & Handler (executes inside same pinned DbTxHandle) -> Same-Tx Commit
```

If the contract also carries a caller-supplied `AtLeast(token)`, the effective floor is `max(caller_token, row.authz_token)`. The handler receives `Authorized[T]` or `BoundFilter` and never sees raw protected data before an `Allow` decision.

### 10.4 BOLA/IDOR Rules

- Never authorize only from a path prefix, role claim, or list-level scope. The object identity used by the handler is the identity that was checked.
- Reject mismatched path/body/query resource IDs rather than picking one silently.
- Do not trust a client-supplied tenant/org ID; derive it from the verified principal/session and verify it against the resource.
- Optional `404` concealment may avoid revealing existence, but it is a response-mapping choice, not an alternative authorization decision. Telemetry still records the deny reason.
- A list endpoint must not fetch the full table and check each row in the handler; use the filter plan or fail closed.

### 10.5 Mutation Races

The authorization-relevant fields are declared in the schema (`owner`, `tenant`, `parent`, `visibility`, sharing scope, and app-defined equivalents). For writes that change them:

- Lock/read the current row and evaluate the required old-state and new-state permissions in the same transaction.
- Require a distinct action/contract for sensitive-field writes. An object-level `update` grant is not authority to transfer `owner`, change `tenant`/`parent`/`visibility`, grant roles, or administer tuples. Freeze rejects a contract that exposes those fields without an explicit action-level or field-level decision.
- Protect tuple/role administration with its own authz action. Self-grant, last-admin removal, and ownership/tenant transfer are denied by default unless the policy explicitly permits them.
- Include the authorization version/predicate in the write when using a conditional update.
- Advance the resource's authorization token/revision in the same transaction as the field change.
- If a separate tuple store is authoritative, ensure the tuple write and resource write are either co-transactional or reconciled through an explicit outbox with `AtLeast` and fail-closed reads. Dual writes without a reconciliation design are forbidden.

### 10.6 Framework Projections

The frozen `AuthzContract` participates in:

- dispatch pre-checks and the object/list enforcement seam;
- `sweet inspect` / AX semantic graph (action/resource/check mode, not policy secrets);
- OpenAPI security metadata (coarse schemes) and documentation warnings that an operation requires object-level authorization;
- verification obligations (model tests, filter soundness, race tests);
- cardinality/observability labels (`authz_action`, `authz_result`, `authz_reason`) with bounded cardinality.

No hand-written route manifest may declare a contradictory authorization mode.

---

## 11. Engines and Adapters

### 11.1 `LocalAuthorizer`

- In-process immutable tuple snapshots published by an epoch pointer; reactor cores read without locks.
- Intended for single-process deployments, embedded apps, tests, and static/small relationship sets.
- Zero network I/O per check; all work bounded by the decision budget.
- Multi-instance use requires that every instance receives all tuple writes or that a transactional/remote engine is used. A stale local replica is allowed only with explicit `AtLeast` enforcement and fail-closed behavior.

### 11.2 `SqlAuthorizer`

- Versioned tuple table(s) in PostgreSQL (or another supported transactional store):
  - forward lookup: `(tenant_id, resource_type, resource_id, relation) -> subjects`;
  - reverse lookup: `(tenant_id, subject_type, subject_id, subject_relation, relation) -> resources`;
  - uniqueness and subject-type constraints enforced at write time;
  - a monotonic sequence/transaction version for consistency tokens.
- Reads participate in the application's transaction/read snapshot where possible, allowing data fetch, tuple membership, and post-check to share one snapshot. Indexed `EXISTS`/CTE predicates are the normal filter shape; no per-row network round trips.
- Tuple writes validate schema/tenant restrictions, advance the version, and return the token; the audit record is written in the same transaction as the tuple change. An outbox is not a substitute for a token that is returned before the audit is durable. Tuple/role administration is itself a protected operation with a bootstrap `system` singleton; a caller cannot grant itself authority. Domain writes that change authorization-relevant fields update the resource token in the same transaction.
- Local replicas must use a declared `max_stale` with NOTIFY/poll or equivalent; `Latest` on a replica that can exceed `max_stale` fails closed rather than silently serving stale state.

### 11.3 `RemotePdpAuthorizer` (Phase-2 `SW302`-Gated)

- Optional HTTP adapter (gated behind `SW302` until Phase-2 adapter admission clears) for organizations operating OpenFGA, Cerbos, Permify, OPA-compatible, or similar PDPs. Never linked as a foreign library.
- Capability flags: `snapshot_tokens`, `query_plan`, `batch_check`, `check`, `list_objects`. Unsupported capabilities are declared, not emulated unsafely.
- Bounded request/response sizes, timeouts, connection pooling, retries only for idempotent check/filter requests, circuit breaker, and single-flight. Per-row calls on a collection are prohibited; an adapter that cannot produce a validated `FilterExpr` returns `Unsupported`.
- In v1, remote filter plans accept only Sweet's canonical JSON `FilterExpr` wire schema validated against `FieldCatalog` under strict node/depth/operator caps; vendor-specific Cerbos/OPA condition AST translators remain `SW302`-held for Phase 2 and return `Unsupported` rather than embedding a second unverified policy parser. Raw SQL, shell commands, URLs, or executable expressions from the PDP are unconditionally rejected.
- Egress follows `Sweet HTTP Client` (`HTTPS`, `EgressPolicy.PublicOnly` or explicit `AllowInternal` CIDR allowlist), PDP credentials are `@secret`, and only the minimum subject/resource/context attributes required by the policy are sent. Logs/traces redact tokens and sensitive attributes.
- Timeout, TLS, malformed response, unsupported AST, or consistency-floor failure yields `Indeterminate`/`Unavailable` (non-allow). The adapter never falls back to `AlwaysAllow` or a stale cached allow.

### 11.4 N1 and Foreign Libraries

The authorization core, local engine, SQL compiler, and tuple validation are pure Mojo. External authorization systems are network services, not linked dependencies. A C FFI binding to libsodium/OpenSSL is out of scope under N1 and `AUTH-10`; the authorization core does not require new cryptographic primitives, and linking a foreign runtime would bypass Sweet's constant-time/zeroization verification gates.

---

## 12. Authorization Security Invariants (`INV-AUTH-11`..`INV-AUTH-21`)

- **`INV-AUTH-11` (One Compiled Model):** RBAC, ReBAC, and ABAC lower to one typed frozen schema; relations, permissions, deny guards, and predicates are compiled before serving, and no request parses or interprets policy text.
- **`INV-AUTH-12` (Deny-Overrides & Fail-Closed):** No satisfied grant means deny; any satisfied deny guard denies; `Indeterminate` never allows; an errored/indeterminate deny guard blocks; backend unavailability never returns resource data.
- **`INV-AUTH-13` (One Snapshot, Cross-Park `DbTxHandle`, No New Enemy):** Every check, filter, and post-check in a request uses one snapshot; shared-DB operations preserve one core-pinned `REPEATABLE READ` transaction (`DbTxHandle`) across async SQL parks (zero mandatory `authz_token` column on domain rows), while separate-store single-row checks enforce commit-visible `AtLeast(row.authz_token)`; snapshot publication uses release/acquire ordering and retired snapshots remain leased until quiescent readers drain.
- **`INV-AUTH-14` (Filter Soundness & Cursor-Resumable Post-Check):** A filter is `Exact` or a `Superset` and never omits an allowed row; superset candidates are post-checked under the same snapshot with resumable scan cursors before any row, count, aggregate, export, or stream is released, and `read_only_projection` (`SW207`) is restricted to `AlwaysAllow` / `Exact` plans.
- **`INV-AUTH-15` (Object-Level Enforcement):** Every protected operation has a freeze-verified `ObjectCheck`, `CreateCheck`, or `ListFilter` (`SW510`); Phase-1 Auth/CSRF/GCRA executes at `0` body bytes before Phase-2 body parse and `AuthzContract` enforcement; route-level role/scope bitsets, path prefixes, and client tenant IDs cannot substitute; sensitive-field and tuple/role administration require a distinct action (`SW510`).
- **`INV-AUTH-16` (Bounded Evaluation, Runtime SCC Convergence & Termination):** Positive cycles resolve by full runtime SCC least-fixed-point convergence prior to memo publication or negative-polarity inversion (`Difference.subtract`, `Not`, `DenyRule`); negative static cycles are rejected at freeze (`SW511`); depth, fanout, tuple, predicate, and memo budgets bound every decision and fail closed on exhaustion.
- **`INV-AUTH-17` (Parameterized Pushdown & Virtual Relations):** SQL filters use `FieldCatalog`-whitelisted identifiers (including virtual schema-backed relations), bound values, and interpreter-identical NULL/3VL semantics; raw SQL, policy strings, and side-effecting predicates are absent; authorization filters are conjoined with tenant/domain predicates.
- **`INV-AUTH-18` (Adapter Isolation & Fail-Closed Remote):** External PDPs are optional Phase-2 (`SW302`-gated) HTTP adapters with bounded I/O, capability declarations, `FieldCatalog`-validated canonical `FilterExpr` inputs, and non-allow failure semantics; no foreign runtime is linked into the Sweet process under N1.

- **INV-AUTH-19** — No cache-only authorization path. All protected disclosures pass §8.8.
- **INV-AUTH-20** — Gate Phase-1 bitsets on §8.9 revocation progress. Preserve timestamp-only eviction floors in §3.4. A subject counter cannot order different users.
- **INV-AUTH-21** — Bind `Authorized[T]`, leases and immutable protected views to opener principal, tenant, action, resource and snapshot version. Reject rebinding. Version advance requires recheck and a new handle. Re-derive capabilities from RuntimeContext after a park or worker hop.

### Draft acceptance obligations

- Race a weak PHC upgrade with a reset. Preserve the reset and reject compromised logins until replacement. Compare unknown-user and wrong-password bytes and timing distributions.
- Rotate two tokens in one session. Revoke one jti, then sid. Check sibling survival only in the first case and isolation of other sessions. Use a domain-separated AUTH-09 session deny entry through the latest possible token expiry, blocking further issuance on that sid. On saturation escalate to subject revocation.
- Add an action under enumerated and wildcard grants. Only the wildcard expands with a visible diff. Exercise both admin coverage modes and inspect redacted audit records for success and denial.
- Substitute a principal after park and advance a tuple revision under an open lease. Neither original view may release protected bytes. Apply the [tenant matrix](../sweet-tenancy/tasks.md) to caches and jobs.
