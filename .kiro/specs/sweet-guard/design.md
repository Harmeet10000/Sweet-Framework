# Design: Sweet Guard (Rate Limiting, Security Perimeter & Idempotency)

**Status:** Normative architecture target; implementation is held by S1 and N1.
**Toolchain target:** Mojo `>=1.2.0,<1.3.0`.
**Authority:** Sweet Constitution v3.2.0, [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Sweet Memory](../sweet-memory/design.md), [Sweet Auth](../sweet-auth/design.md), [Sweet Scheduler](../sweet-scheduler/design.md), [Sweet Resilience](../sweet-resilience/design.md), and [requirements](requirements.md).

---

## 1. Architecture: One Fixed 8-Stage Lowered Perimeter Pipeline

Most perimeter security vulnerabilities in FastAPI (`slowapi` + `fastapi-guard` + `CORSMiddleware`) and Express stem from **user-ordered middleware stacking** (rate-limiting before `X-Forwarded-For` extraction so all users share the load balancer's IP, running `Auth` before `OPTIONS` preflight, omitting `Access-Control-Allow-Origin` on `429`/`500` errors, or claiming `Idempotency-Key` locks before `Auth`/`CSRF`/schema validation).

`AppPlan.freeze()` outlaws ad-hoc middleware ordering and lowers `CanonicalOpIR` guard contracts into **one non-negotiable execution pipeline**:

```text
TCP Accept / HTTP Head Framed (default <= 8 KiB head / <= 16 KiB framing, duplicate singletons rejected)
  │
  ├─► 1. TrustedProxy & IP Canonicalizer (0 allocs)
  │        PROXY v2 / rightmost-untrusted X-Forwarded-For -> ::ffff:0:0/96 unwrap -> IPv6 /64 mask
  ├─► 2. IP Perimeter, OriginMatcher, Volumetric Shield & OPTIONS Preflight (0 allocs, 0 body read)
  │        CIDR Radix -> latch tarpit_candidate -> IP-prefix GCRA -> canonical OriginMatcher -> OPTIONS .rodata exit
  ├─► 3. Error-Safe Response Header Stamp (0 allocs)
  │        Validated CORS + Vary: Origin + .rodata HSTS/CSP/nosniff latched onto ResponseFrame for ALL exits
  ├─► 4. Authentication, Revocation & Post-Auth Tarpit/Login Gate (sweet-auth Phase 1)
  │        Verify principal (128 B); enforce tarpit_candidate ONLY if unauthenticated; login routes run <= 2 KiB pre-auth account GCRA
  ├─► 5. Transport CSRF Gate (CookieAuth mutations + credentialed WS/SSE GET Upgrade & H2/H3 Extended CONNECT)
  │        Sec-Fetch-Site != "cross-site" + Origin/Referer match + __Host- session-bound CsrfToken ct_eq
  ├─► 6. Principal & Route Cost-Weighted GCRA + Coarse Role/Scope Bitsets (0 body read)
  │        Tenant / Subject / ApiKey + Route limits & coarse capability fast-reject before decoding payload bytes
  ├─► 7. Single-Pass Bounded Body Parse + Streaming BLAKE2b-256 (Phase 2, <= max_bytes)
  │        Fused SIMD validate-while-parse + in-register request_hash over method||path_query||ctype||body
  └─► 8. AuthzContract Enforcement + Fenced Idempotency-Key FSM -> Handler -> Same-Tx Commit / OUT-6 Unwind
           Canonical ID check -> ObjectCheck / CreateCheck / ListFilter -> Fenced Claim (lease_epoch) -> authz-checked replay OR execute (ambiguous external 5xx -> Indeterminate)
```

**Why Stage 3 & Stage 8 Placement Eliminates Classic Production Bugs:**
- Latching validated CORS + `Vary: Origin` + security header descriptors onto `ResponseFrame` in **Stage 3** guarantees `401`, `403`, `422`, `429`, and `5xx` RFC 9457 responses always carry `Access-Control-Allow-Origin` and `Retry-After`, preventing opaque browser `TypeError: Failed to fetch` failures.
- Placing `Idempotency-Key` claim in **Stage 8** ensures unauthenticated requests (`401`), CSRF attacks (`403`), throttled callers (`429`), and malformed JSON payloads (`400`/`422`) **never touch or lock idempotency state**.

---

## 2. Cache-Line Set-Associative GCRA, Debt-Pinned Eviction & `LimitScope`

### 2.1 Why 4-Way `64 B` Cache-Line Buckets Beat Open-Addressed Tables
Open-addressed linear-probing tables fail adversarially under random-key floods: tombstones accumulate until O(1) lookups degrade into `O(N)` full-slab scans, and naive clock/LRU eviction lets an attacker spray `65,536` spoofed keys to **evict their own penalized `TAT` entry** (resetting their rate limit to zero debt).

Sweet Guard packs **one complete associative set into a single `64 B` CPU cache line** (`0` probe chains, `0` tombstones, deterministic worst-case `1` cache-line load):

| Table Variant | Size / Align | Exact `64 B` Cache-Line Layout | Concurrency & Cost |
|---|---:|---|---|
| `CoreLocalBucket` (`CoreLocalDivided` & L1 Reject-Cache) | `64 B` / `64 B` | `slots: InlineArray[RateLimitEntry, 4]` (`4 × 16 B`: `key_hash: UInt64`, `tat_ns: UInt64`) | Core-private (`0` atomics, `~8 ns`) |
| `NodeExactBucket` (`NodeExact` shared process slab) | `64 B` / `64 B` | `lock_seq: Atomic[UInt64]` (`8`), `floor_tat_ns: UInt64` (`8`), `slots: InlineArray[RateLimitEntry, 3]` (`3 × 16 B = 48`) | 64-bit spin-free bucket lock (`~18 ns` uncontended; `0` `cmpxchg16b` dependency) |

- **Key Hashing:** `key_hash = max(1, SipHash13(boot_csprng_seed, canonical_key_bytes))` (`0` is reserved exclusively as the empty-slot sentinel; `bucket_idx = key_hash & (num_buckets - 1)`, default `16,384` buckets = `1 MiB` pre-faulted slab).
- **Overflow-Safe Monotonic GCRA Step (`CLOCK_MONOTONIC` only):**
  1. `inc_ns = saturating_mul(clamp(cost, 1, max_cost), emission_interval_ns)` (prevents `UInt64` wraparound to `0`).
  2. `base_tat = max(now_ns, entry_or_floor_tat_ns)`.
  3. `new_tat = saturating_add(base_tat, inc_ns)`.
  4. `allow_at = new_tat - min(new_tat, burst_tolerance_ns)` (unsigned underflow-proof).
  5. If `now_ns < allow_at`: **reject (`429`) without updating `tat_ns`** (so client retries during cooldown never push `tat_ns` toward infinity); emit `Retry-After = max(1, (allow_at - now_ns + 999_999_999) // 1_000_000_000)`, `RateLimit-Limit`, `RateLimit-Remaining: 0`, and `RateLimit-Reset`.
  6. Else: commit `entry.tat_ns = new_tat` and allow.

### 2.2 Debt-Pinned Conservative Floor Eviction (Self-Eviction Proof)
On a bucket miss when lookup finds no matching `key_hash`:
1. **Lossless Reclaim First:** If any slot is empty (`key_hash == 0`) or naturally expired (`tat_ns <= now_ns`), claim it with `base_tat = max(now_ns, floor_tat_ns)`. An entry with `tat_ns <= now_ns` carries **zero GCRA debt**, so evicting it is mathematically lossless.
2. **Saturated Bucket (`all slots have tat_ns > now_ns`):** Select victim `v = argmin_i(slots[i].tat_ns)` (never evicting higher-debt penalized attackers!), raise `floor_tat_ns = max(floor_tat_ns, slots[v].tat_ns)` (or directly seed `base_tat = max(now_ns, slots[v].tat_ns)` in `CoreLocalBucket`), and overwrite `slots[v]`.
   - **Monotonic Debt Invariant:** Across arbitrary random-key floods, the bucket's minimum active `tat_ns` is **monotonically non-decreasing**—an attacker can neither evict a heavily penalized slot via lower-debt chaff nor reset bucket state below `min_i(tat_ns)`.

### 2.3 Solving `SO_REUSEPORT` N-Core Multiplication (`LimitScope`)
Because Linux `SO_REUSEPORT` hashes TCP 4-tuples across `N_cores`, an attacker opening `N` connections hits every core:
- **`NodeExact` (Default for `< 4 * N_cores` req/window & Principal/Auth Limits):** Uses the process-static `NodeExactBucket` slab (`mmap`-prefaulted once at startup). Diverse keys hit disjoint `64 B` cache lines with zero cross-core contention, while a single attacker spraying `64` connections across `64` cores serializes on **one** bucket and receives the exact `1×` configured quota—without under-throttling a legitimate HTTP/2 user pinned to 1 core.
- **`CoreLocalDivided` (Explicit Volumetric DDoS Tier):** Divides `rate / N_cores` (`emission_interval_ns * N_cores`) in core-private `CoreLocalBucket` slabs (`0` atomics, `0` MESI invalidations even at `10M` pps from one botnet IP).
- **`Distributed` (`Redis` Lua / `PostgreSQL` SQL) + L1 Reject-Cache:** Keyed by explicit `(limit_id, scope_kind, canonical_key_bytes)`. Remote stores return **relative nanosecond/millisecond deltas** (`retry_after_ns`, `reset_after_ns`) rather than host-local `CLOCK_MONOTONIC` timestamps; whenever `retry_after_ns > 0` (`429`), the core caches `(key_hash, now_ns + retry_after_ns)` in its local `CoreLocalBucket` (`~8 ns` local short-circuit). Across multi-process/multi-node deployments, `NodeExact` and `FailToLocal` divide quotas explicitly by configured replica count `N` (`q_i = Limit / N`) or fail `AppPlan.freeze()` for strict gates (`FailClosed` is mandatory on auth and financial routes).

---

## 3. Canonical IP Perimeter, CGNAT-Safe Abuse & `O(R + O)` CORS / CSRF

### 3.1 Trusted-Proxy Extraction & IPv6 `/64` Canonicalization
1. **Right-to-Left Trusted Hop Walk:** If and only if `peer_ip` matches `trusted_proxy_cidrs`, the extractor scans `X-Forwarded-For` tokens from **right to left** across all header instances, stopping at the first valid IP outside `trusted_proxy_cidrs`. Any malformed token terminates parsing closed (`400 Bad Request`), never falling through to attacker-controlled leftmost entries. Listeners with `proxy_protocol=True` parse binary HAProxy `PROXY v2` headers strictly from `trusted_proxy_cidrs` peers and reject plain HTTP bytes.
2. **Dual-Stack & `/64` Normalization:**
   - Unwrap IPv4-mapped IPv6 (`::ffff:a.b.c.d`) to canonical `IPv4(UInt32)` so dual-stack sockets cannot double quotas or bypass IPv4 blocklists.
   - Mask global unicast IPv6 (`2000::/3`) to its upper **`64` bits** (`/64` prefix, configurable `/48`..`/128`) for rate-limit and abuse keys, neutralizing `IP_FREEBIND` `2^64`-address rotation within a single ISP/cloud `/64` allocation.
3. **Flat Radix Trie & CGNAT-Safe Progressive Tarpit:**
   - Static/RCU-swapped CIDR rules compile into a contiguous 8-bit stride flat radix trie in `.rodata`/slab memory (`< 15 ns`, zero pointer chasing, zero regexes).
   - `trusted_proxy_cidrs`, loopback, and allowlisted CIDRs are structurally immune to `AutoBanTable` insertion. Stage 2 latches a `tarpit_candidate` bit without dropping immediately, enforcing the tarpit post-Stage-4 **only when no valid `VerifiedPrincipal` authenticated** (preventing CGNAT collateral damage). Login endpoints declare an explicit bounded pre-auth account-keyed throttling stage (`max_login_body_bytes <= 2 KiB`) keyed on `(account_hash)` + `(ip_prefix, account_hash)` so distributed credential stuffing cannot bypass IP-only limits.

### 3.2 `O(R + O)` Zero-Alloc CORS & Cache-Poisoning Immunity
Pre-baking full header blocks per `(route × origin)` explodes `.rodata` at `500 routes × 200 origins`. Sweet Guard decouples them into `O(R + O)` static memory and runs `OriginMatcher` **before** `OPTIONS` preflight exit:
- **Per-Route `.rodata` Policy Descriptor (`O(R)`):** Pre-formats constant `Access-Control-Allow-Methods`, `Allow-Headers`, `Expose-Headers`, `Max-Age`, `Allow-Credentials`, and `Vary` slices.
- **Shared `OriginMatcher` (`O(O)`):** Canonicalizes `(scheme, ascii_lower_host, default_port_stripped)` and performs exact MPH lookup for literal origins (`"null"` rejected at freeze) plus non-regex dot-boundary suffix check for `https://*.example.com` (requiring exact scheme, port, valid RFC 6454 host bytes, and a `.` label separator so `https://evil-example.com` never matches).
- **Mandatory `Vary` Discipline:** Any policy other than uncredentialed literal `*` unconditionally emits `Vary: Origin` on **every** response (allowed, disallowed, missing-`Origin`, and errors) and `Vary: Origin, Access-Control-Request-Method, Access-Control-Request-Headers` on `OPTIONS` preflights.

### 3.3 Two-Layer Transport CSRF & Credentialed Stream Upgrades (`sweet-auth` Integrated)
State-changing routes (`POST`/`PUT`/`PATCH`/`DELETE`) **and** credentialed WebSocket/SSE upgrades (`GET` `Upgrade` and HTTP/2–HTTP/3 Extended `CONNECT` carrying cookies) are classified as state-changing establishment operations and enforce both (while per-message mutating WS frames remain subject to operation-level auth, `AuthzContract`, GCRA, and idempotency):
1. **Browser Metadata Firewall (`< 5 ns`):** Reject `403 CsrfRejected` if `Sec-Fetch-Site == "cross-site"`, or if `Origin` (or `Referer` origin fallback) is present and fails `OriginMatcher`.
2. **Cryptographic Session-Bound Token:** Require `__Host-` cookie prefix (`Secure; Path=/; no Domain` in prod, defeating subdomain cookie tossing) + `SameSite=Lax|Strict`, and verify `X-CSRF-Token` against `sweet.auth` `HmacSigner[TokenPurpose.CsrfToken]` bound to `VerifiedPrincipal` session identity via compiler-fenced `ct_eq`.

---

## 4. Principal-Scoped `Idempotency-Key` FSM & Zero-`VACUUM` Storage

### 4.1 Formal Fenced Idempotency State Machine
Scoped composite key: `(principal_scope_hash, op_id, idempotency_key)` where `principal_scope_hash = BLAKE2b-256(tenant_id || 0x00 || issuer_id || 0x00 || auth_scheme || 0x00 || subject_id_or_api_key_id)` and `request_hash = BLAKE2b-256(method || 0x00 || raw_path_and_query || 0x00 || content_type || 0x00 || raw_body)`, guarded by a monotonic `lease_epoch: UInt64` fencing token:

| Stored State | Incoming Condition | Transition / Wire Action |
|---|---|---|
| `Absent` or `Expired` (`now >= expires_at`) | Valid key (`1..255` visible ASCII) | Atomically insert `InProgress(request_hash, lease_epoch = ++epoch, locked_until = now + lease_ttl)`; execute handler |
| `InProgress` (`now < locked_until`) | `stored.request_hash == incoming.request_hash` | Return `409 Conflict` (`IdempotencyInProgress`) + `Retry-After: 1` |
| `InProgress`, `Indeterminate`, or `Completed` (`now < expires_at`) | `stored.request_hash != incoming.request_hash` | Return `422 Unprocessable Entity` (`IdempotencyKeyMismatch`) |
| `InProgress` (`lease_epoch` matches) | Handler returns `2xx` or deterministic `4xx` (`<= max_cached_response_bytes`) | Strip `Set-Cookie`, `WWW-Authenticate`, and `@secret` headers; fenced `UPDATE ... SET state='Completed', authz_version=$v WHERE key=$1 AND lease_epoch=$2` (stale zombie `lease_epoch` rejected!) |
| `InProgress` (`lease_epoch` matches) | Uncommitted same-DB-Tx failure or pre-effect `429`/`5xx`/`Abort` (`external_bytes_sent == 0`) | `OUT-6` infallible `defer_hook` releases claim (`WHERE lease_epoch=$2`) so immediate retry succeeds |
| `InProgress` (`lease_epoch` matches or `now >= locked_until`) | Ambiguous external side effect (`5xx`/`Abort` after `external_bytes_sent > 0`, or worker crash on non-same-DB-Tx op) | Transition to **`Indeterminate`** and fail closed `409/503 IndeterminateState` (NEVER auto-releasing to permit a duplicate charge); same-DB-Tx expired leases (uncommitted Tx rolled back) atomically increment `lease_epoch` on steal |
| `Completed` (`now < expires_at`) | `stored.request_hash == incoming.request_hash` AND current `AuthzContract` / `authz_version` still authorizes principal | Replay stored status, safe headers + `Idempotency-Replayed: true`, and exact body bytes (`0` handler execution; `403` if authorization was revoked since original execution) |

### 4.2 Storage Backends: Same-Tx Atomic Commit & Zero-`VACUUM` Partition Reaper
- **Same-Transaction Gold Path (`mojo-orm` PostgreSQL):** When an operation mutates PostgreSQL via `mojo-orm`, finalizing `sweet_idempotency_keys` to `Completed` executes inside the **same SQL transaction** as the domain write—making partial-commit crash windows mathematically impossible.
- **O(1) Partition Drop (Eliminating PostgreSQL `VACUUM` Bloat):** High-throughput `DELETE WHERE expires_at < now()` creates massive dead-tuple and WAL amplification. `sweet_idempotency_keys` is range-partitioned by time window (hourly/daily); `sweet-scheduler` creates upcoming partitions ahead of time and reaps expired partitions via **`DROP TABLE`** in O(1) metadata time with zero `VACUUM` load.
- **Single-Node Core Slab (`INV-M8`):** Fixed-capacity pre-faulted response slab ring + 4-way hash index (`max_cached_response_bytes` default `64 KiB`, `0` heap allocs, lazy overwrite of `expires_at_ns <= now_ns`).

---

## 5. Companion Perimeter Batteries (`sweet-health` & `sweet-openapi`)

- **Zero-I/O `sweet-health` (`/healthz`, `/readyz`):** Serves static `.rodata` slices in `< 50 ns` by reading an atomic `provider_ready_mask: Atomic[UInt64]` (maintained asynchronously by `sweet-scheduler` background checks) and `sigterm_draining: Atomic[Bool]`. External probe storms never trigger synchronous DB/Redis queries.
- **Internal-By-Default `/metrics` & `sweet-openapi` (`/_sweet/openapi.json`, Scalar/Swagger UI):** Generated directly from `CanonicalOpIR` `SchemaNode` + `sweet-auth` `securitySchemes` with zero schema drift. In `EnvMode.Prod`, both bind exclusively to a dedicated admin listener or require `InternalNetworkOnly` CIDR + optional `Bearer` token (`AppPlan.freeze()` rejects unguarded public exposure unless `allow_public_metrics=True` / `allow_public_openapi=True` is explicitly set).

---

## 6. Security & Perimeter Invariants (`INV-GRD-1..10`)

- **`INV-GRD-1` (Fixed Perimeter Stage Order):** Proxy IP extraction, IP/volumetric shields, `OPTIONS` preflight, error-safe CORS/security headers, Auth, CSRF, Principal GCRA, bounded body hashing, and Idempotency execute in one frozen pipeline; user-reordered security middleware is unrepresentable.
- **`INV-GRD-2` (Single-Cache-Line Bounded GCRA & Monotonic Debt Eviction):** Every `RateLimitTable` lookup touches `1` `64 B` cache line with `0` heap allocations and `0` tombstones (`INV-M8`), uses saturating `CLOCK_MONOTONIC` arithmetic, never advances `tat_ns` on `429`, and never decreases bucket minimum active `tat_ns` on collision eviction.
- **`INV-GRD-3` (`SO_REUSEPORT` Quota Integrity):** Low-rate and principal-scoped limits default to `NodeExact` (or `Distributed` + L1 `blocked_until_ns` reject-cache), preventing `N`-connection `N×` quota multiplication across cores.
- **`INV-GRD-4` (Right-to-Left Proxy Trust & IPv6 `/64` Canonicalization):** `X-Forwarded-For` is ignored unless `peer_ip` is in `trusted_proxy_cidrs`, parsed strictly right-to-left failing closed on malformed hops, unwrapped from `::ffff:0:0/96`, and masked to `/64` for IPv6 rate/abuse keys.
- **`INV-GRD-5` (CGNAT & Proxy Auto-Ban Immunity):** `trusted_proxy_cidrs`, loopback, and allowlisted CIDRs can never be auto-banned; unauthenticated scanner tarpits never sever valid `VerifiedPrincipal` sessions sharing a CGNAT IP.
- **`INV-GRD-6` (`Vary: Origin` & Error-Complete Headers):** Non-`*` CORS policies emit `Vary: Origin` on every response, forbid `"null"` and regex suffix bypasses, and attach CORS + security headers across all `2xx`/`4xx`/`5xx` exits.
- **`INV-GRD-7` (Dual-Layer Cookie & Upgrade CSRF):** Every `CookieAuth` mutation and credentialed WS/SSE upgrade (`GET` `Upgrade` / Extended `CONNECT`) verifies `Sec-Fetch-Site` / `Origin` metadata **and** a `__Host-` session-bound `TokenPurpose.CsrfToken` via compiler-fenced `ct_eq` before body decode or tunnel open.
- **`INV-GRD-8` (Fenced, Authz-Revalidated, Secret-Clean Idempotency):** `Idempotency-Key` claims bind `(tenant_id, issuer_id, auth_scheme, subject_id_or_api_key_id, op_id, key)` and full `(method, path_query, content_type, body)` `BLAKE2b-256` hashes *after* Auth/CSRF/GCRA/validation, fence `Completed` commits via `lease_epoch`, transition ambiguous external outcomes to `Indeterminate` (never blindly releasing), re-validate `AuthzContract` / `authz_version` on replay, and strip `Set-Cookie`/`@secret` headers.
- **`INV-GRD-9` (Zero-I/O Probes & Internal-Default Admin Surfaces):** `/healthz` and `/readyz` perform zero per-request I/O; `/metrics` and `/_sweet/openapi*` fail `AppPlan.freeze()` if publicly exposed in `EnvMode.Prod` without explicit opt-in.
- **`INV-GRD-10` (Zero Raw Secret Telemetry):** `WideEvent` and `sweet_guard_*` metrics record structured rule IDs and bounded enums while never logging raw `Idempotency-Key`, `Cookie`, or `Authorization` values.
