# Design: Sweet Auth (Pure-Mojo Security & Authentication)

**Status:** Normative architecture target; implementation is held by S1 and N1.
**Toolchain target:** Mojo `>=1.2.0,<1.3.0`.
**Authority:** Sweet Constitution v3.2.0, [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Sweet Memory](../sweet-memory/design.md), [Sweet HTTP Client](../sweet-http-client/design.md), [Sweet State](../sweet-state/design.md), [Sweet Guard](../sweet-guard/design.md), [Authorization Research](authorization-research.md), and [requirements](requirements.md).

---

## 1. Architecture, Library Mapping & Domain-Separated Key Hierarchy

| Reference Library | Sweet Auth Module | Hot-Path / Off-Core Execution |
|---|---|---|
| `argon2-cffi>=25.1.0` | `sweet.auth.argon2` | Off-reactor CPU pool (1 pre-faulted `64 MiB` `MADV_DONTDUMP` slab/worker) + `Law L6` `PendingSlot` park + `verify_login_or_dummy` |
| `bcrypt>=5.0.0` | `sweet.auth.bcrypt` | Off-reactor CPU pool + `PendingSlot` park (`$2b$` unsigned schedule, `72 B` & NUL guards, `verify_login_or_dummy`) |
| `itsdangerous>=2.2.0` | `sweet.auth.signer` | Core-local zero-alloc HMAC-SHA256/512 + right-split verify-before-decode + signed `Int64` clock-skew bounds |
| `authlib>=1.6.9` | `sweet.auth.jose` & `sweet.auth.oauth2` | Core-local zero-copy JWT verify (`PublicVerifier` / `HmacVerifier`); lock-free epoch `JwksSnapshot` SWR + `sweet-state` OAuth2 FSM |
| **PASETO v4 / PASERK** | `sweet.auth.paseto` | Core-local zero-alloc `v4.local` (XChaCha20 + BLAKE2b CMT-4) & `v4.public` (strict Ed25519); verifies MAC/sig *before* decrypt/JSON |
| **Root KDF & CSPRNG** | `sweet.auth.kdf` | `sweet.platform` OS `getrandom(..., 0)` + keyed BLAKE2b-KDF deriving isolated subkeys per `TokenPurpose` from one `MasterKey` |
| **Casbin / OpenFGA / OPA / Cedar / Cerbos / Better Auth (ideas only)** | `sweet.auth.z` | Fused authorization core: typed relation tuples + rewrite rules + compiled predicates; frozen schema; local/SQL adapters + optional remote-PDP HTTP adapter |

### 1.1 Ridiculously Simple CVE Elimination: `Verifier[KeyKind, Purpose]` + Subkey KDF
Most historical auth CVEs stem from **reusing one runtime key bag or secret across algorithms and token types** (`RS256 -> HS256` confusion, `alg="none"`, or replaying an OAuth `state` / `id_token` / password-reset token as an API `AccessToken`). Sweet Auth makes both impossible by construction:

1. **One Master Secret -> Cryptographically Disjoint Subkeys:** Operators configure a single 32-byte `MasterKey` (or PASERK `k4.local` / asymmetric keyset). At `AppPlan.freeze()`, `sweet.auth.kdf` derives independent 32-byte subkeys via keyed BLAKE2b (`BLAKE2b(key=master_key, msg="sweet.auth.v1." || purpose_tag, out=32)`) into `MADV_DONTDUMP` pages for `AccessToken`, `RefreshToken`, `SessionCookie`, `OidcStateTx`, `CsrfToken`, and `ApiKeyHmac`.
2. **Disjoint Static Key Types + Bound `TokenPurpose`:** `Ed25519Verifier[Purpose]`, `Es256Verifier[Purpose]`, `Rs256Verifier[Purpose]`, `PasetoLocalCipher[Purpose]`, and `HmacSigner[Purpose]` are distinct Mojo structs with **no runtime cross-family dispatch**. `Purpose` is bound directly into PASETO `implicit_assertion`, `signer` subkey salt, or JWT `(typ, aud)` checks—so a valid `RefreshToken` or `OidcStateTx` fails MAC/signature verification if presented to `AuthUser[Claims]`.

---

## 2. Core Data Structures, Compiler Barriers & Zero-Copy Verification

### 2.1 `SecretBytes`, `MADV_DONTDUMP` Slabs & Mojo 1.2 / LLVM Constant-Time Barriers
Because Mojo 1.2 moves value structs across stack frames/registers with ASAP destruction, storing raw secret bytes inline inside a `Movable` value struct leaves **un-zeroized stack-spill copies**, while LLVM `-O3` (`InstCombine` / `SimplifyCFG` / dead-store elimination) routinely optimizes naive `ct_eq` XOR loops into short-circuit branches and strips dead `memset(0)` calls:

- **Non-`Copyable` Handle-Backed Secrets:** Long-lived keys reside in pinned `MADV_DONTDUMP` `KeySlab` pages (`SWKY` forensic tag, redacted by `sweet dump`); request-scoped secret scratch (`v4.local` plaintext, decoded secrets) allocates via `Arena.alloc(..., is_secret=True)` so `Arena.reset()` wipes `[0 .. secret_dirty_end)` automatically (`P-M12`). Moving a `SecretBytes` handle copies an 8/16-byte descriptor—**never** raw key bytes across stack frames.
- **Opaque LLVM Optimization Barriers:**
  - `ct_eq(a, b)`, `ct_select(mask, x, y)`, and Curve25519/P-256 `cswap` pass accumulator/mask words through an opaque register barrier (`value_barrier(w)` via inline empty `asm volatile("" : "+r"(w))`) so LLVM cannot introduce secret-dependent `je`/`jne` branches or `memcmp` calls.
  - `volatile_zero(span)` writes volatile words/bytes followed by a compiler memory clobber (`asm volatile("" : : "r"(ptr) : "memory")`), preventing dead-store elimination on `deinit` and arena reset.
  - Base64URL and Hex codecs operating on secrets use branchless arithmetic range masks rather than 64/256-byte lookup tables (preventing L1d cache-bank timing leaks).

### 2.2 `VerifiedPrincipal` (`128 B` = 2 Cache Lines Exact, `RequestArena`, Zero Overflow)
To prevent `>= 64` role/scope bit-shift UB and multi-tenant issuer spoofing while staying zero-alloc, `AppPlan.freeze()` interns declared roles (`<= 128`) and scopes (`<= 256`) into fixed inline bitsets:

| Cache Line / Field | Offset | Size | Purpose |
|---|---:|---:|---|
| **Cache Line 0 — Identity & Lifetime (`64 B` exact)** | | | |
| `subject_span: StringSpan` | `0` | `16 B` | Verified `sub` slice inside `RequestArena` |
| `tenant_span: StringSpan` | `16` | `16 B` | Pinned `IssuerConfig` tenant or verified first-party `tid` |
| `jti_hash: UInt64` | `32` | `8 B` | SipHash-1-3 of `jti` / session ID for `RevocationFilter` |
| `key_id_hash: UInt64` | `40` | `8 B` | SipHash-1-3 of `kid` / `k4.lid` / `k4.pid` for key-kill checks |
| `issued_at_s: Int64` | `48` | `8 B` | Signed 64-bit UTC epoch seconds (checked vs `min_issued_at_s`) |
| `expires_at_s: Int64` | `56` | `8 B` | Signed 64-bit UTC epoch seconds (`exp`) |
| **Cache Line 1 — Capabilities & Provenance (`64 B` exact)** | | | |
| `roles_mask: InlineArray[UInt64, 2]` | `64` | `16 B` | Up to `128` frozen roles (0 heap alloc; unknown wire roles -> `None`) |
| `scopes_mask: InlineArray[UInt64, 4]` | `80` | `32 B` | Up to `256` frozen scopes (1 AVX2 `vpand` check in `require_scopes`) |
| `claims_res: UInt64` | `112` | `8 B` | Packed `(start: UInt32, end: UInt32)` `RequestArena` custom `Claims` slice |
| `auth_ver: UInt32` | `120` | `4 B` | Subject `auth_version` watermark for instant password-reset revocation |
| `issuer_id: UInt16` | `124` | `2 B` | Frozen `IssuerId` (`0` = first-party; binds external IdPs to pinned tenant) |
| `auth_scheme: UInt8` | `126` | `1 B` | `PasetoV4Local \| PasetoV4Public \| JwtBearer \| ApiKey \| SessionCookie` |
| `amr_flags: UInt8` | `127` | `1 B` | `MFA_VERIFIED \| HARDWARE_KEY \| FRESH_LOGIN \| FALLBACK_KEY_USED` |

### 2.3 Hardened Zero-Alloc Verification Pipelines

1. **PASETO v4 Path (`v4.local` & `v4.public` — First-Party Default):**
   - **Wire & Base64URL Gate (Stack-Only):** Enforce `len(token) <= 4096`, exact 10-byte prefix (`"v4.local."` or `"v4.public."`), optional `.footer` `<= 512 B`, and strict unpadded canonical Base64URL (reject `=`, whitespace, and non-zero trailing pad bits).
   - **Untrusted Footer Rule:** Before MAC/signature verification, `footer` bytes are **never** passed to a general JSON parser; at most a bounded `<= 64 B` PASERK `k4.lid.` / `k4.pid.` / `kid` prefix is scanned in O(1), and the exact raw `footer` bytes enter `PAE(...)`.
   - **CMT-4 Key Commitment & Pre-Parse Auth:**
     - `v4.local`: Split `32 B` nonce `n`, ciphertext `c`, `32 B` tag `t`. Derive `Ek || n2 = BLAKE2b(key=k, msg="paseto-encryption-key" || n, out=56)` and `Ak = BLAKE2b(key=k, msg="paseto-auth-key-for-aead" || n, out=32)`. Compute `t' = BLAKE2b(key=Ak, msg=PAE("v4.local.", n, c, footer, purpose_assertion), out=32)`. Verify `ct_eq(t, t')` **before** XChaCha20 decrypting `c` into `Arena.alloc(..., is_secret=True)`. Encryption always draws `n` (`32 B`) from `sweet.platform` OS CSPRNG (`getrandom`).
     - `v4.public`: Verify strict RFC 8032 §5.1.7 Ed25519 signature over `PAE("v4.public.", m, footer, purpose_assertion)` **before** touching message `m`.
   - **Claims & Revocation:** Parse strict non-duplicate RFC 8259 JSON + RFC 3339 UTC timestamps (`exp` required, `nbf`, `iat`, `iss`, `aud`), check `RevocationFilter` (`~10 ns`), and populate `VerifiedPrincipal`.

2. **High-Entropy API Key Fast-Path (`~200 ns`, Zero CPU Pool):**
   - Keys follow `sw_live_<8B-public-id>_<32B-secret>` (256-bit CSPRNG entropy). Lookup indexes by the 8-byte public ID and verifies `ct_eq(stored_mac, BLAKE2b(key=ApiKeySubkey, msg=secret))` directly on the reactor core—reserving Argon2id/bcrypt strictly for low-entropy human passwords.

3. **JOSE / JWT Path (`EdDSA`, `ES256`, `RS256`, `HS256` — Third-Party OIDC Interop):**
   - **Wire & Header Firewall (`512 B` Stack Scratch):** Enforce `len(jwt) <= 8192`, 3-segment split, and canonical unpadded Base64URL decode of header (`<= 512 B`). Parse with duplicate-key rejection; **unconditionally reject** `jku`, `x5u`, `jwk`, and `x5c` (blocking SSRF and self-signed key injection); reject empty, duplicate, or unknown `crit` headers (RFC 7515 §4.1.11); enforce expected `typ` and static `Verifier` algorithm family (`alg="none"` structurally absent).
   - **Strict Cryptographic Primitives:**
     - **Ed25519 (`EdDSA` & `v4.public`):** Reject non-canonical encodings of $A$ or $R$ ($y \ge 2^{255}-19$ or `(x=0, sign=1)`), reject $S \ge L$ (non-malleable), reject small-order torsion points (`[8]A == O` or `[8]R == O`), and check cofactored $[8][S]B = [8]R + [8][k]A$.
     - **ECDSA (`ES256`):** Require exact `64 B` IEEE P1363 `r || s` (reject ASN.1 DER/BER), enforce $1 \le r, s < n$ (blocking `CVE-2022-21449` zero signatures) and NIST SP 800-56A on-curve non-infinity JWKs; sign with hedged RFC 6979 deterministic nonces + low-S ($s \le (n-1)/2$) normalization.
     - **RSA (`RS256`):** Verify-only default (signing disabled unless explicit opt-in with RSA blinding); require odd `n` with `2048 <= modulus_bits <= 4096` and odd `65537 <= e <= 2^32 - 1`; reconstruct exact RFC 8017 `EM'` (`0x00 || 0x01 || 0xFF* || 0x00 || DigestInfo_SHA256 || hash`) and verify `ct_eq(EM, EM')` with **zero ASN.1 parser** (eliminating Bleichenbacher padding attacks).
   - **Claims, Tenant Pinning & Revocation:** After signature verification, decode claims (`<= 4096 B`, no duplicate keys), check `exp`/`nbf`/`iat` (`clock_skew_s <= 60 s`), `iss` -> `IssuerConfig` (enforcing `pinned_tenant_id` for external IdPs), `aud`, and `RevocationFilter`.

4. **`itsdangerous` Compatible `Signer` / `TimestampSigner`:**
   - Derives `subkey = HMAC-SHA256(secret, salt || "::" || purpose)` (`SHA-1` rejected unless `LegacyItsDangerousSha1Compat`); right-splits `sep` (verified disjoint from Base64URL at freeze) and checks `ct_eq` MAC over raw `payload [|| sep || ts]` **before** decoding signed `Int64` timestamps (`now_s - ts_s <= max_age_s` and `ts_s <= now_s + max_clock_skew_s`) or payload bytes across `<= 8` `fallback_keys`.

---

## 3. Off-Reactor Password Pool, JWKS SWR, OAuth2 FSM & Revocation

### 3.1 Off-Reactor Password Pool (`Law L6` Detachment + Anti-Enumeration)
- **Zero-`mmap` Pre-Faulted Scratch:** Argon2id (`m=64 MiB`) never allocates at runtime. Each password worker thread (`N_pw` configured at boot, separate from reactor cores) `mmap`s and pre-faults one `64 MiB` `MADV_DONTDUMP` scratch slab at startup and volatile-wipes used lanes on completion.
- **`Law L6` Arena Reset Before Park:** On `hash_password` / `verify_login_or_dummy`, the reactor validates `!contains_nul(pw)` and `len(pw) <= 1024` (`<= 72` for bcrypt), copies `(pw, phc_or_dummy_hash, deadline_ns)` into a bounded `SecretPendingPayload` (`MADV_DONTDUMP`), **immediately resets `Request_Arena`** (`0` pinned 64 KiB blocks while parked), and parks on `PendingSlot`.
- **Constant-Work Enumeration Defense & Load Shedding:** Missing-username logins substitute a process-boot-generated dummy PHC hash with identical `(m, t, p)` parameters so queue wait + Argon2id runtime match valid accounts. Dequeued jobs past `deadline_ns` or with cancelled waiters abort immediately without hashing; full queues shed via `Outcome.Abort(CapacityShed)` (`503` + `Retry-After`) behind `sweet-guard` per-IP/account GCRA limits.

### 3.2 Lock-Free Epoch-Published `JwksSnapshot` (SWR + `stale-if-error`)
- **Zero-Lock Cross-Core Reads:** Each configured OIDC `IssuerId` publishes an immutable `JwksSnapshot` (`InlineArray[JwkEntry, 16]` + `snapshot_gen: UInt64`). Reactor cores check `snapshot_gen` via a single relaxed load (`~0.5 ns`, zero MESI lock contention) and copy updated key entries into core-local storage only when `snapshot_gen` advances.
- **Outage Resilience & Rotation Overlap:** Background `SingleFlight` refresh triggers asynchronously at `soft_ttl` (e.g., `80%` of `Cache-Control: max-age`) while serving warm keys (`stale-while-revalidate`). If the upstream IdP returns `5xx` or times out, un-revoked keys continue serving up to `hard_stale_ttl` (`stale-if-error`). Replaced keys remain valid for `retired_key_grace_s` (default `300 s`, bypassed on emergency flush). Unknown `kid` misses obey a per-issuer `min_refresh_interval_s` (`10 s`) plus a 64-slot negative-`kid` ring (`60 s`) so random-`kid` floods trigger at most `0.1` req/s outbound over `sweet-http-client` (`HTTPS`, `EgressPolicy.PublicOnly`).

### 3.3 OAuth2 / OIDC Transaction Binding & Refresh-Token Family Reuse Detection
- **Atomic One-Time OAuth Transaction:** Authorization redirects mint a `v4.local`-encrypted `__Host-sweet_oauth_tx` cookie (`HttpOnly; Secure; SameSite=Lax; Path=/; Max-Age=600`) or `sweet-state` flow slot containing `(state, pkce_s256_verifier, oidc_nonce, exact_redirect_uri, provider_iss)`. Callback handling verifies `ct_eq(state)` and RFC 9207 `iss == provider_iss` (blocking multi-IdP mix-up), atomically invalidates/consumes the transaction slot **once**, exchanges the code over `HTTPS` (`EgressPolicy.PublicOnly`, `0` cross-origin redirects), verifies OIDC `nonce`/`aud`/`azp`/`at_hash`/`c_hash`, and rotates the session ID.
- **Refresh-Token Family Revocation:** First-party refresh tokens carry `(family_id, rotation_counter)`. Atomic compare-and-increment (`UPDATE ... WHERE family_id = $1 AND rotation_counter = $2`) rotates valid tokens; if a smaller (already-spent) `rotation_counter` arrives, the entire `family_id` is immediately revoked and logged via `WideEvent` (`auth.refresh_token_reuse_detected`).
- **Transport CSRF Gate:** `AppPlan.freeze()` requires CSRF verification (`Sec-Fetch-Site` check + purpose-bound `CsrfToken`) on every mutating route (`POST`/`PUT`/`PATCH`/`DELETE`) accepting `CookieAuth`, while `Bearer` / `ApiKey` header extractors remain stateless.

### 3.4 Core-Local Zero-I/O `RevocationFilter`
Stateless short-lived access tokens (`ttl <= 5..15 min`) pair with an epoch-replicated core-local `RevocationFilter`:
1. **Bounded `jti` Ring:** Open-addressed `(jti_hash: UInt64, expires_at_s: Int64)` table auto-evicting naturally expired entries (`now_s > expires_at_s`).
2. **Subject / Tenant Watermark Table:** `(subject_or_tenant_hash: UInt64 -> (min_issued_at_s: Int64, min_auth_ver: UInt32))` invalidating all prior tokens on logout-all, password change, or tenant suspension.
3. **Emergency Key Blocklist:** Small inline array of compromised `key_id_hash` values rejecting matching `kid` / `k4.lid` / `k4.pid` tokens in `< 5 ns` while JWKS/config rotates.

---

## 4. Security Invariants (`INV-AUTH-1..10`)

- **`INV-AUTH-1` (Compiler-Fenced Constant Time):** Every secret comparison (`ct_eq`), conditional swap/select, and secret Base64URL/Hex codec executes in constant time across `value_barrier` fences with zero secret-dependent branches or secret-indexed LUTs; missing-user logins execute `verify_login_or_dummy` to prevent timing enumeration.
- **`INV-AUTH-2` (Zero Reactor-Core Stalls & `Law L6` Park):** `Argon2id` and `bcrypt` NEVER run on a reactor core, NEVER `mmap` per request, and ALWAYS reset `Request_Arena` before parking on `PendingSlot`.
- **`INV-AUTH-3` (Bounded Outbound JWKS/OIDC & SSRF Confinement):** `JwksSnapshot` refreshes are bounded (`SingleFlight` + cooldown + negative-`kid` ring) with SWR/`stale-if-error` resilience and strict `HTTPS` + `EgressPolicy.PublicOnly` confinement.
- **`INV-AUTH-4` (Dead-Store-Proof Zeroization & `@secret` Redaction):** `SecretBytes` is non-`Copyable`, backed by `MADV_DONTDUMP` slabs or `secret_dirty_end`-tracked arenas, wiped via compiler-fenced volatile stores before release, and redacted across logs, traces, core dumps, and errors.
- **`INV-AUTH-5` (Fail-Closed Default-Deny & Transport CSRF):** Unauthenticated, unauthorized, revoked, or CSRF-unverified cookie-mutating requests fail closed before handler business logic; `AuthPolicy.Strict` rejects routes lacking an explicit auth extractor or `PublicRoute` at `AppPlan.freeze()`.
- **`INV-AUTH-6` (Verify-Before-Parse Envelope):** Every token scheme (`PASETO`, `JWT`, `Signer`, `ApiKey`) validates wire length caps and authenticates its cryptographic MAC/signature **before** decryption, `RequestArena` claims allocation, or full JSON parsing; JWT headers `jku`/`x5u`/`jwk`/`x5c` and unknown `crit` extensions are unconditionally rejected.
- **`INV-AUTH-7` (Type-Separated Keys & `TokenPurpose` Isolation):** Asymmetric public keys, AEAD keys, and HMAC secrets are disjoint types bound to compile-time `TokenPurpose` tags; cross-algorithm and cross-purpose token confusion are unrepresentable.
- **`INV-AUTH-8` (Single-Use OAuth State & Refresh Family Revocation):** OAuth2/OIDC authorization transactions (`state` + PKCE `S256` + `nonce` + exact `redirect_uri` + `provider_iss`) consume atomically once; replaying a rotated refresh token revokes its entire `family_id`.
- **`INV-AUTH-9` (Overflow-Free Capabilities & Multi-Tenant Pinning):** Role (`<= 128`) and scope (`<= 256`) bitsets forbid `>= 64` UB shifts and freeze-fail on schema overflow; external `IssuerConfig`s pin `tenant_id` so cross-tenant claim spoofing is structurally rejected.
- **`INV-AUTH-10` (N1 Cryptographic Verification Gate):** No pure-Mojo auth primitive ships without passing Project Wycheproof adversarial vectors, RFC/PASETO/PHC/`$2b$` vectors, `>= 10^7` differential fuzz inputs, `dudect` timing checks, and LLVM assembly verification of `value_barrier` and `volatile_zero`.

---

## 5. Unified Authorization Core: Typed Relations, Rewrite Rules & Compiled Predicates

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
    Predicate(program: PredicateId)
    Const(Bool)
```

`Direct` matches a relation tuple. `Computed` evaluates another relation on the same object. `TupleToUserset` follows usersets (for example `document#parent -> folder#viewer`). `Difference` is structural exclusion inside the allow algebra; it is not a global deny. `DenyRule` is a separate guard evaluated against the same request and has the same rewrite/predicate grammar. A deny guard is the Cedar `forbid` analogue and always overrides an allow.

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
3. Build the relation dependency graph. **Reject any cycle containing a negative edge** (the `subtract` side of `Difference`): unstratified negation has no well-defined least fixed point. Positive recursion is allowed and evaluated to its least fixed point with a runtime depth bound.
4. Compile every predicate against the field catalog supplied by `SchemaNode`/operation schemas; reject unknown fields, unsupported operators, and type mismatches. Multiple deny guards form one `deny_expr` by disjunction, so the effective grant is `allow_expr ∧ ¬deny_expr`; an unknown deny guard is not false, and therefore still blocks.
5. Emit immutable `.rodata` tables, schema/predicate digests, and per-action permission indices. Publish the frozen plan once; workers receive a read-only pointer.
6. Reject any attempt to mutate policy code at runtime. Runtime writes mutate tuples only and advance a snapshot version.

No request ever parses a matcher, compiles a predicate, or resolves a relation by name string.

### 5.6 Three-Valued Truth and Effect Algebra

Evaluation uses `True`, `False`, and `Indeterminate`. This is the smallest algebra that can represent missing attributes, adapter failure, and budget exhaustion without silently granting:

- `Union`: `True` if any child is `True`; `Indeterminate` if no `True` and any `Indeterminate`; otherwise `False`.
- `Intersection`: `False` if any child is `False`; `Indeterminate` if no `False` and any `Indeterminate`; otherwise `True`.
- `Difference(base, subtract)`: `True` iff `base` is `True` and `subtract` is `False`; `False` if `base` is `False` or `subtract` is `True`; otherwise `Indeterminate`.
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

```mojo
trait Authenticator[Principal: Movable]:
    def authenticate(
        self,
        request: RequestView,
        out auth_ctx: AuthContext,
    ) -> Outcome[Principal, AuthError]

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

- `authenticate` may perform off-reactor work (password, JWKS, OAuth exchange) according to `AUTH-01`..`AUTH-10`; it returns a `VerifiedPrincipal` plus bound tenant/org context. It never evaluates object permissions.
- `snapshot` acquires the pinned read view and may wait for a bounded consistency target. `check` and `filter` are total: they always return a `Decision`/`FilterPlan`, though remote adapters may perform bounded I/O and encode timeout/failure as non-allow values. They never throw on the request path and never return `Allow` on an error.
- Engines implement the same trait: `LocalAuthorizer`, `SqlAuthorizer`, `RemotePdpAuthorizer`. A test/fake engine can implement it deterministically for AX and verification.
- Tuple administration is a separate `AuthzTupleStore` trait (write batch, expected version, return version token) implemented by local/SQL stores and vendor-specific remote adapters. Read authorization does not require mutable global state.

### 6.2 Query, Decision & Filter Types

```mojo
struct CheckQuery:
    subject: SubjectRef
    action: ActionId
    resource: ResourceRef
    context: AttrView

struct FilterQuery:
    subject: SubjectRef
    action: ActionId
    resource_type: TypeId
    context: AttrView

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

### 6.3 Snapshot Lifetime

An `AuthzSnapshot` is an immutable, engine-owned, `ParkSafe` handle: a version, a schema epoch, and an opaque lease/read-view descriptor. It MUST NOT borrow `RequestArena` memory, a reactor-local cursor, or a mutable policy map. If the adapter's view cannot remain valid across a `PendingSlot` park, the request completes the authorization read plus data query in one bounded operation or fails closed. Per `Law L6`, any wait resets the request arena before parking; the snapshot handle remains valid independently.

### 6.4 Identity Claims Versus Authorization State

`VerifiedPrincipal` role/scope bitsets remain useful for coarse route capabilities (`AUTH-06`) and cheap UX hints. They are not the authoritative source for object-level grants. Object-level roles, memberships, and sharing relations are versioned tuples evaluated against the snapshot, so a role revocation takes effect when the authorization snapshot advances rather than when a long-lived JWT happens to expire. Applications that intentionally make token claims authoritative can model them as declared subject attributes, but the framework SHALL NOT silently treat a verified token as a current object grant.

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

- Positive recursion is evaluated as a least fixed point. A DFS "in progress" marker returns `False` for that recursive branch; final results are memoized after evaluation. This makes `A.computed(B), B.computed(A)` terminate with no grant unless a base tuple grants it.
- Negative recursion is impossible in a frozen schema because cycles containing a `Difference` subtract edge are rejected. This is a compile-time property, not a runtime hope.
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

Sweet's rule is therefore stronger than "use one snapshot for checks":

- If a resource row's visibility depends on authorization state, the row carries (or is transactionally tied to) an authorization token/revision from the write that established that visibility.
- A check or filter that authorizes the row MUST use `AtLeast(row.authz_token)` or share the same transactional snapshot as the row read.
- For a single-row check in separate stores, the framework loads the row's `authz_token` internally (never exposing the row to the handler), then acquires or refreshes the snapshot at `AtLeast(token)` before checking. A snapshot older than the row's token is invalid.
- For a collection in separate stores, the filter snapshot MUST be at least as new as every row the query can return. Establish a watermark from the same repeatable-read data snapshot (for example `MAX(authz_token)` for the candidate scope, or a maintained per-tenant high-watermark), acquire `AtLeast(watermark)`, and then evaluate and fetch under that same snapshot. If a bounded watermark cannot be proven, the plan is `Unsupported`/deny; a stale collection filter is forbidden.
- A watermark is usable only when tokens share one comparable scalar lineage (local version or SQL sequence/LSN). With opaque remote tokens, a separate-store collection filter is `Unsupported` unless the PDP exposes an orderable watermark capability; do not compare opaque tokens by string.
- Any mutation that changes an authorization-relevant field (`owner`, `tenant`, `parent`, `visibility`, sharing scope, and schema-declared equivalents) MUST advance/attach the token in the same transaction as the mutation. A mutation that bypasses this bookkeeping breaks the guarantee and is a policy/schema violation.
- When tuples and resource rows live in one PostgreSQL database, the preferred design is one transaction/read snapshot for data fetch, filter evaluation, and post-check. When they live in separate stores, the token/watermark floor is mandatory; if it cannot be met, deny/`503`.

### 8.3 Atomic Check and Mutation

For a mutation, a check followed by an unrelated write is a TOCTOU hole: ownership can change between the decision and the commit. The operation SHALL either:

- load the row with a row lock, check the intended post-state, and write in the same transaction;
- use a conditional update whose `WHERE` includes the authorization-relevant predicates/version; or
- re-check immediately before commit under the same lock/snapshot.

If a mutation changes an authorization-relevant field, the action must be authorized against the intended new state (and the old state where the policy requires it). `authorization_relevant_fields` is declared in the frozen schema so `AppPlan.freeze()` can reject contracts that cannot make their write atomic.

### 8.4 Snapshot Acquisition and Local Deployment

- `LocalAuthorizer` publishes immutable snapshots via an epoch pointer. Writes are serialized through one authoritative process; reactor cores read without locks. In a multi-instance deployment, a process-local snapshot is not authoritative unless every instance receives all writes; otherwise use `SqlAuthorizer` or a remote PDP. A bounded read-replica/local cache is allowed only with an explicit `AtLeast` mechanism and fail-closed behavior. When resource data lives in a different store, the single-row token and collection watermark rules in §8.2 still apply.
- `SqlAuthorizer` reads tuple tables inside a transaction/read snapshot. Its tuple sequence/LSN is the version source. It may use `FOR SHARE`/row locks only where required; normal checks should remain index lookups. If the application data and tuple tables share one PostgreSQL database, the application transaction MUST be reused; opening a second connection snapshot silently breaks the new-enemy guarantee.
- `RemotePdpAuthorizer` uses the vendor's consistency token capability when available. Without a token, `AtLeast` requests fail closed. `Latest` may use the remote's default freshness, but a resource token that requires a floor still forces `AtLeast` or denial. A remote collection filter is usable only when its snapshot can be proven at least as new as the data watermark; otherwise the adapter returns `Unsupported`.

### 8.5 Decision Caching

Decision caching is optional and disabled by default for the safest configuration:

- Key: `(schema_epoch, authz_version, subject_type, subject_id, action_id, resource_type, resource_id, context_digest)`.
- Context digest is a collision-resistant digest (BLAKE2b-256 or stronger) and a cache hit MUST either compare the canonical context bytes or be restricted to context-free/static queries. A hash-only collision must never produce an `Allow`.
- Entries are bounded per core, tenant-isolated, and invalidated when the snapshot version or schema epoch advances. Old entries are evicted; there is no stale-allow path.
- `AtLeast` requests either bypass the cache or only hit entries proven to have a version at least as new as the floor. A remote/PDP cache is trusted only within its declared consistency capability.

### 8.6 Relationship to Credential Revocation

`RevocationFilter` (`AUTH-09`) answers whether a credential/session is still valid. Authorization tuples answer whether a valid principal may perform an action on a resource. Both are checked; an unrevoked token does not imply a grant, and a current grant does not revive a revoked credential. Logout/password reset can therefore block access even before the authorization snapshot advances, while a revoked share is removed by tuple write/version advance.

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
- Widening an unrepresentable **allow** subtree to `True` preserves a superset. Widening an unrepresentable **deny** subtree by dropping it also preserves a superset. Negation reverses polarity: an unrepresentable subtree under negation must widen its nearest positive enclosing expression, or the whole plan becomes `AlwaysAllow`/`Unsupported`. The compiler never guesses at polarity.
- If no bounded post-check is possible (for example an unbounded collection or an aggregate), the plan is `AlwaysDeny`/`Unsupported`; the operation does not run unfiltered.

### 9.4 SQL Compilation

`SqlFilterCompiler` consumes the frozen `FieldCatalog` and emits a parameterized `BoundFilter`:

- Identifiers come only from the catalog (table/column/alias). Values are bound parameters; no string interpolation of values or identifiers.
- Operators map to declared SQL operators only. Their null/unknown semantics must match the predicate interpreter; if a backend cannot represent the semantics exactly, the expression is widened or rejected.
- Relation membership compiles against declared tuple tables/views. Recursive relations compile to bounded CTEs only when the schema subset is supported; otherwise the relation condition is widened/dropped for a superset plan with post-check.
- The compiler enforces AST depth/node/parameter caps and emits an index-friendly predicate. It never accepts raw SQL from a remote PDP or user policy.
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

### 9.5 Post-Check, Pagination, Counts, and Exports

- For `Superset`, candidate rows are fetched in bounded pages, checked with the same snapshot, and only allowed rows are returned. If the candidate window is exhausted before a full page of allowed rows is produced, the operation returns a typed retryable error or continues within a declared bound; it never returns a short page implying there are no more allowed rows.
- Counts, aggregates, existence probes, and export streams MUST use the same filter plan. A raw `COUNT(*)`/`SUM()` over a superset is forbidden because it counts unauthorized rows. Exact filters may push counts down; superset counts require post-filtering or `Unsupported`.
- Pagination/cursors are computed after authorization filtering. Filtering after pagination is forbidden (it can leak counts and produce empty pages while allowed rows exist later).
- `AlwaysAllow` still applies tenant/domain/soft-delete predicates; it only means "no additional authorization predicate."

### 9.6 Filter Cost and N+1 Prevention

Collection operations issue one bounded data query with the authorization predicate embedded (plus bounded post-check queries only for a declared superset strategy). An adapter that can only answer per object is not permitted to loop over an unbounded list; it may return `Unsupported` so the operation can choose a different engine or fail closed.

---

## 10. Object-Level Enforcement, BOLA Prevention, and `CanonicalOpIR`

### 10.1 `AuthzContract`

`OperationSpec` gains one canonical authorization contract. It is not duplicated in handlers or OpenAPI metadata:

```mojo
enum ResourceBinding:
    Path(param_id: ParamId)
    Query(param_id: ParamId)
    Body(field_id: FieldId)
    Collection(type_id: TypeId)

enum AuthzMode:
    ObjectCheck
    ListFilter

struct AuthzContract:
    action: ActionId
    resource_type: TypeId
    binding: ResourceBinding
    mode: AuthzMode
    consistency: Consistency
    conceal_as_not_found: Bool
```

- `ObjectCheck` is used when the operation loads/returns/mutates one instance. The framework loads the instance through the declared capability (or the handler supplies it through the authorized-resource seam), checks the instance, and only then exposes it.
- `ListFilter` is used for collections, counts, exports, and streams. The filter is composed before the query and any superset post-check occurs before serialization.
- `AppPlan.freeze()` validates the `mode` × `binding` combination: `Collection` requires `ListFilter`; `Path`/`Query`/`Body` object bindings require `ObjectCheck` unless the operation explicitly targets a declared singleton. A mismatch is `SW510`.
- Global operations must target a declared singleton (`system`, `tenant`) or a collection resource type. A route-level `require_roles`/scope check is only an early rejection; it never substitutes for a contract targeting the protected resource.

### 10.2 Freeze-Time Obligations

`AppPlan.freeze()` SHALL:

1. Identify every operation whose path/query/body schema binds a protected object type or whose return schema exposes protected resource data. The type registry comes from the frozen authz schema, not from hand-written route annotations.
2. Require a complete `AuthzContract`; reject missing/mismatched bindings (`SW510`).
3. Validate action/resource/relation IDs, subject types, and predicate fields against the schema (`SW511`).
4. Validate the filter's field catalog, tuple table/view access, operator support, and bounded post-check strategy (`SW512`). A list endpoint with no sound filter and no bounded post-check does not freeze.
5. Verify tenant binding rules: a tenant-scoped operation cannot accept an arbitrary tenant ID that disagrees with the verified principal/session unless the policy explicitly grants cross-tenant access.
6. Derive AX/OpenAPI metadata from the contract (action/resource IDs and coarse security requirements). Policy internals and rule bodies are not exported to untrusted clients.

### 10.3 Object-Check Flow

```text
parse/validate request
  -> authenticate (VerifiedPrincipal + tenant/org context)
  -> resolve the one canonical resource ID binding
  -> load resource (tenant-scoped, authorization-relevant columns included):
       shared DB: open transaction/read snapshot before the load
       separate stores: load framework-internally, then snapshot(AtLeast(authz_token))
  -> authorize.check(subject, action, resource, context, snapshot)
       Allow          -> handler may read/mutate/serialize
       Deny/Indeterminate -> 403 (or concealed 404); handler never runs
  -> for mutations: check and write under the same lock/transaction
```

If the contract also carries a caller-supplied `AtLeast(token)`, the effective floor is the maximum of that token and the row's visibility token. The handler never sees the row before the final decision.

The handler receives an `Authorized[T]`/authorized-resource view, not an untrusted raw row. The load and check are a single framework seam so a handler cannot accidentally skip authorization. If the handler chooses a different resource after loading (for example a body ID), that ID must be the declared canonical binding or the request is rejected.

### 10.4 BOLA/IDOR Rules

- Never authorize only from a path prefix, role claim, or list-level scope. The object identity used by the handler is the identity that was checked.
- Reject mismatched path/body/query resource IDs rather than picking one silently.
- Do not trust a client-supplied tenant/org ID; derive it from the verified principal/session and verify it against the resource.
- Optional `404` concealment may avoid revealing existence, but it is a response-mapping choice, not an alternative authorization decision. Telemetry still records the deny reason.
- A list endpoint must not fetch the full table and check each row in the handler; use the filter plan or fail closed.

### 10.5 Mutation Races

The authorization-relevant fields are declared in the schema (`owner`, `tenant`, `parent`, `visibility`, sharing scope, and app-defined equivalents). For writes that change them:

- Lock/read the current row and evaluate the required old-state and new-state permissions in the same transaction.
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
- Tuple writes validate schema/tenant restrictions, advance the version, and return the token; audit records are written in the same transaction or a durable outbox. Domain writes that change authorization-relevant fields update the resource token in the same transaction.

### 11.3 `RemotePdpAuthorizer`

- Optional HTTP adapter for organizations that already operate OpenFGA, Cerbos, Permify, OPA-compatible, or similar PDPs. It is not the default and is never linked as a foreign library.
- Capability flags: `snapshot_tokens`, `query_plan`, `batch_check`, `check`, `list_objects`. Unsupported capabilities are declared, not emulated unsafely.
- Bounded request/response sizes, timeouts, connection pooling, retries only for idempotent check/filter requests, circuit breaker, and single-flight. Per-row calls on a collection are prohibited; an adapter that cannot produce/normalize a filter plan returns `Unsupported`.
- Remote condition ASTs are parsed into Sweet's `FilterExpr` with the same node/operator/depth caps and then compiled to SQL locally. Raw SQL, shell commands, URLs, or executable expressions from the PDP are rejected.
- Egress follows `Sweet HTTP Client` (`HTTPS`, `EgressPolicy.PublicOnly` or explicit private allowlist), PDP credentials are `@secret`, and only the minimum subject/resource/context attributes required by the policy are sent. Logs/traces redact tokens and sensitive attributes.
- Timeout, TLS, malformed response, unsupported AST, or consistency-floor failure yields `Indeterminate`/`Unavailable` (non-allow). The adapter never falls back to `AlwaysAllow` or a stale cached allow.

### 11.4 N1 and Foreign Libraries

The authorization core, local engine, SQL compiler, and tuple validation are pure Mojo. External authorization systems are network services, not linked dependencies. A C FFI binding to libsodium/OpenSSL is out of scope under N1 and `AUTH-10`; the authorization core does not require new cryptographic primitives, and linking a foreign runtime would bypass Sweet's constant-time/zeroization verification gates.

---

## 12. Authorization Security Invariants (`INV-AUTH-11`..`INV-AUTH-18`)

- **`INV-AUTH-11` (One Compiled Model):** RBAC, ReBAC, and ABAC lower to one typed frozen schema; relations, permissions, deny guards, and predicates are compiled before serving, and no request parses or interprets policy text.
- **`INV-AUTH-12` (Deny-Overrides & Fail-Closed):** No satisfied grant means deny; any satisfied deny guard denies; `Indeterminate` never allows; an errored/indeterminate deny guard blocks; backend unavailability never returns resource data.
- **`INV-AUTH-13` (One Snapshot, No New Enemy):** Every check, filter, and post-check in a request uses one snapshot; resource visibility and tuple state are tied by `AtLeast(token)` or a shared transaction; stale snapshots cannot authorize a fresher resource.
- **`INV-AUTH-14` (Filter Soundness):** A filter is `Exact` or a `Superset` and never omits an allowed row; superset candidates are post-checked before any row, count, aggregate, export, or stream is released.
- **`INV-AUTH-15` (Object-Level Enforcement):** Every protected operation has a freeze-verified object check or list filter; route-level role/scope checks, path prefixes, client tenant IDs, and handler-local checks cannot substitute; one canonical resource binding is checked.
- **`INV-AUTH-16` (Bounded Evaluation & Termination):** Positive cycles resolve by least fixed point; negative cycles are rejected at freeze; depth, fanout, tuple, predicate, and memo budgets bound every decision and fail closed on exhaustion.
- **`INV-AUTH-17` (Parameterized Pushdown):** SQL filters use catalog-whitelisted identifiers, bound values, and the same unknown/null semantics as the interpreter; raw SQL, policy strings, and side-effecting predicates are absent; authorization filters are conjoined with tenant/domain predicates.
- **`INV-AUTH-18` (Adapter Isolation & Fail-Closed Remote):** External PDPs are optional HTTP adapters with bounded I/O, capability declarations, normalized ASTs, and non-allow failure semantics; no foreign runtime is linked into the Sweet process under N1.
