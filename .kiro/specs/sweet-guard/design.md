# Design: Sweet Guard (Rate Limiting, Security Perimeter & Idempotency)

**Status:** Normative architecture target; implementation is held by S1 and N1.
**Toolchain target:** Mojo `>=1.2.0,<1.3.0`.
**Authority:** Sweet Constitution v3.2.0, [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Sweet Memory](../sweet-memory/design.md), [Sweet Auth](../sweet-auth/design.md), [Sweet Scheduler](../sweet-scheduler/design.md), [Sweet Resilience](../sweet-resilience/design.md), and [requirements](requirements.md).

---

## 1. Architecture: One Fixed 8-Stage Lowered Perimeter Pipeline

Most perimeter security vulnerabilities in FastAPI (`slowapi` + `fastapi-guard` + `CORSMiddleware`) and Express stem from **user-ordered middleware stacking** (rate-limiting before `X-Forwarded-For` extraction so all users share the load balancer's IP, running `Auth` before `OPTIONS` preflight, omitting `Access-Control-Allow-Origin` on `429`/`500` errors, or claiming `Idempotency-Key` locks before `Auth`/`CSRF`/schema validation).

`AppPlan.freeze()` outlaws ad-hoc middleware ordering and lowers `CanonicalOpIR` guard contracts into **one non-negotiable execution pipeline**:

```text
TCP Accept / HTTP Head Framed (<= 16 KiB, duplicate singleton headers rejected)
  │
  ├─► 1. TrustedProxy & IP Canonicalizer (0 allocs)
  │        PROXY v2 / rightmost-untrusted X-Forwarded-For -> ::ffff:0:0/96 unwrap -> IPv6 /64 mask
  ├─► 2. IP Perimeter, Volumetric Shield & OPTIONS Preflight Fast-Path (0 allocs, 0 body read)
  │        CIDR Radix Allow/Block -> CGNAT-safe AutoBan/Tarpit -> IP-prefix GCRA -> OPTIONS .rodata reply
  ├─► 3. Error-Safe Response Header Stamp (0 allocs)
  │        OriginMatcher + Vary: Origin + .rodata HSTS/CSP/nosniff latched onto ResponseFrame for ALL exits
  ├─► 4. Authentication & Revocation (sweet-auth Phase 1, 0 body read)
  │        PASETO / JWT / ApiKey / SessionCookie -> VerifiedPrincipal (128 B)
  ├─► 5. Transport CSRF Gate (CookieAuth state-changing methods only, 0 body read)
  │        Sec-Fetch-Site != "cross-site" + Origin/Referer match + __Host- session-bound CsrfToken ct_eq
  ├─► 6. Principal & Route Cost-Weighted GCRA (NodeExact / Distributed + L1 reject-cache, 0 body read)
  │        Tenant / Subject / ApiKey + Route limits enforced before decoding payload bytes
  ├─► 7. Single-Pass Bounded Body Parse + Streaming BLAKE2b-256 (Phase 2, <= max_bytes)
  │        Fused SIMD validate-while-parse + in-register request_hash over method||path_query||ctype||body
  └─► 8. Principal-Scoped Idempotency-Key FSM -> Handler -> Same-Tx Commit / OUT-6 Unwind
           Claim (principal_scope_hash, op_id, key, request_hash) -> replay OR execute + release on 5xx/Abort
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
- **`Distributed` (`Redis` Lua / `PostgreSQL` SQL) + L1 Reject-Cache:** Executes atomic remote GCRA, but whenever remote `allow_at > now_ns` (`429`), caches `(key_hash, allow_at)` in the local `CoreLocalBucket`. Subsequent flood retries short-circuit locally in `~8 ns` (`0` Redis/PG traffic until `now_ns >= allow_at`). If the remote store trips its `CircuitBreaker` or times out, policy degrades to `NodeExact` (`FailToLocal`, default) or `503` (`FailClosed`).

---

## 3. Canonical IP Perimeter, CGNAT-Safe Abuse & `O(R + O)` CORS / CSRF

### 3.1 Trusted-Proxy Extraction & IPv6 `/64` Canonicalization
1. **Right-to-Left Trusted Hop Walk:** If and only if `peer_ip` matches `trusted_proxy_cidrs`, the extractor scans `X-Forwarded-For` tokens from **right to left** across all header instances, stopping at the first valid IP outside `trusted_proxy_cidrs`. Any malformed token terminates parsing closed (`400 Bad Request`), never falling through to attacker-controlled leftmost entries. Listeners with `proxy_protocol=True` parse binary HAProxy `PROXY v2` headers strictly from `trusted_proxy_cidrs` peers and reject plain HTTP bytes.
2. **Dual-Stack & `/64` Normalization:**
   - Unwrap IPv4-mapped IPv6 (`::ffff:a.b.c.d`) to canonical `IPv4(UInt32)` so dual-stack sockets cannot double quotas or bypass IPv4 blocklists.
   - Mask global unicast IPv6 (`2000::/3`) to its upper **`64` bits** (`/64` prefix, configurable `/48`..`/128`) for rate-limit and abuse keys, neutralizing `IP_FREEBIND` `2^64`-address rotation within a single ISP/cloud `/64` allocation.
3. **Flat Radix Trie & CGNAT-Safe Progressive Tarpit:**
   - Static/RCU-swapped CIDR rules compile into a contiguous 8-bit stride flat radix trie in `.rodata`/slab memory (`< 15 ns`, zero pointer chasing, zero regexes).
   - `trusted_proxy_cidrs`, loopback, and allowlisted CIDRs are structurally immune to `AutoBanTable` insertion. Unauthenticated scanner probes apply per-`(ip_prefix, route_class)` GCRA tarpits that **never block requests bearing a valid `VerifiedPrincipal`**, and login brute-force buckets key on `(account_hash)` + `(ip_prefix, account_hash)`—preventing a single attacker behind carrier-grade NAT or corporate Wi-Fi from blackholing thousands of co-located users.

### 3.2 `O(R + O)` Zero-Alloc CORS & Cache-Poisoning Immunity
Pre-baking full header blocks per `(route × origin)` explodes `.rodata` at `500 routes × 200 origins`. Sweet Guard decouples them into `O(R + O)` static memory:
- **Per-Route `.rodata` Policy Descriptor (`O(R)`):** Pre-formats constant `Access-Control-Allow-Methods`, `Allow-Headers`, `Expose-Headers`, `Max-Age`, `Allow-Credentials`, and `Vary` slices.
- **Shared `OriginMatcher` (`O(O)`):** Exact MPH lookup for literal origins (`scheme://host[:port]`, `"null"` rejected at freeze) plus non-regex dot-boundary suffix check for `https://*.example.com` (requiring exact scheme, port, valid RFC 6454 host bytes, and a `.` label separator so `https://evil-example.com` never matches).
- **Mandatory `Vary` Discipline:** Any policy other than uncredentialed literal `*` unconditionally emits `Vary: Origin` on **every** response (allowed, disallowed, missing-`Origin`, and errors) and `Vary: Origin, Access-Control-Request-Method, Access-Control-Request-Headers` on `OPTIONS` preflights.

### 3.3 Two-Layer Transport CSRF (`sweet-auth` Integrated)
State-changing routes (`POST`/`PUT`/`PATCH`/`DELETE`) accepting `CookieAuth` enforce both:
1. **Browser Metadata Firewall (`< 5 ns`):** Reject `403 CsrfRejected` if `Sec-Fetch-Site == "cross-site"`, or if `Origin` (or `Referer` origin fallback) is present and fails `OriginMatcher`.
2. **Cryptographic Session-Bound Token:** Require `__Host-` cookie prefix (`Secure; Path=/; no Domain` in prod, defeating subdomain cookie tossing) + `SameSite=Lax|Strict`, and verify `X-CSRF-Token` against `sweet.auth` `HmacSigner[TokenPurpose.CsrfToken]` bound to `VerifiedPrincipal` session identity via compiler-fenced `ct_eq`.

---

## 4. Principal-Scoped `Idempotency-Key` FSM & Zero-`VACUUM` Storage

### 4.1 Formal Idempotency State Machine
Scoped composite key: `(principal_scope_hash, op_id, idempotency_key)` where `principal_scope_hash = BLAKE2b-256(tenant_id || 0x00 || subject_id)` and `request_hash = BLAKE2b-256(method || 0x00 || raw_path_and_query || 0x00 || content_type || 0x00 || raw_body)`:

| Stored State | Incoming Condition | Transition / Wire Action |
|---|---|---|
| `Absent` or `Expired` (`now >= expires_at`) | Valid key (`1..255` visible ASCII) | Atomically insert `InProgress(request_hash, locked_until = now + lease_ttl)`; execute handler |
| `InProgress` (`now < locked_until`) | `stored.request_hash == incoming.request_hash` | Return `409 Conflict` (`IdempotencyInProgress`) + `Retry-After: 1` |
| `InProgress` or `Completed` (`now < expires_at`) | `stored.request_hash != incoming.request_hash` | Return `422 Unprocessable Entity` (`IdempotencyKeyMismatch`) |
| `InProgress` (active owner) | Handler returns `2xx` or deterministic `4xx` (`<= max_cached_response_bytes`) | Strip `Set-Cookie`, `WWW-Authenticate`, and `@secret` headers; commit `Completed(status, ctype, safe_headers, body, expires_at = now + ttl)` |
| `InProgress` (active owner) | Handler returns `5xx`, `429`, or `Outcome::Abort` before commit | `OUT-6` infallible `defer_hook` deletes/releases claim (`FailedRetryable`) so immediate retry succeeds |
| `InProgress` (`now >= locked_until`, worker crashed) | `stored.request_hash == incoming.request_hash` | If same-DB-Tx operation (uncommitted Tx auto-rolled back): atomically steal expired lease and re-run; if external non-Tx side effect: fail closed `409/503 IndeterminateState` for reconciliation |
| `Completed` (`now < expires_at`) | `stored.request_hash == incoming.request_hash` | Replay stored status, safe headers + `Idempotency-Replayed: true`, and exact body bytes (`0` handler execution) |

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
- **`INV-GRD-7` (Dual-Layer Cookie CSRF):** Every `CookieAuth` mutation verifies `Sec-Fetch-Site` / `Origin` metadata **and** a `__Host-` session-bound `TokenPurpose.CsrfToken` via compiler-fenced `ct_eq` before body decode.
- **`INV-GRD-8` (Tenant/Subject-Isolated, Secret-Clean Idempotency):** `Idempotency-Key` claims bind `(tenant_id, subject_id, op_id, key)` and full `(method, path_query, content_type, body)` `BLAKE2b-256` hashes *after* Auth/CSRF/GCRA/validation, cap cached body bytes, strip `Set-Cookie`/`@secret` headers, release on `5xx`/`Abort` via `OUT-6`, and expire `InProgress` leases deterministically.
- **`INV-GRD-9` (Zero-I/O Probes & Internal-Default Admin Surfaces):** `/healthz` and `/readyz` perform zero per-request I/O; `/metrics` and `/_sweet/openapi*` fail `AppPlan.freeze()` if publicly exposed in `EnvMode.Prod` without explicit opt-in.
- **`INV-GRD-10` (Zero Raw Secret Telemetry):** `WideEvent` and `sweet_guard_*` metrics record structured rule IDs and bounded enums while never logging raw `Idempotency-Key`, `Cookie`, or `Authorization` values.
