# Requirements: Sweet Guard (Rate Limiting, Security Middleware & Idempotency)

**Status:** Normative design target; implementation is held by S1 and N1.
**Scope:** Pure-Mojo ports of `slowapi` (rate limiting) + `fastapi-guard` (IP allow/block, penetration/abuse detection, security headers, CORS, CSRF), **plus** production criteria neither library fulfills (eviction-hardened GCRA across `SO_REUSEPORT` cores & distributed Redis/PG stores, `/64`-canonicalized IPv6 perimeter, cache-poisoning-proof CORS/CSRF, crash-safe tenant-scoped `Idempotency-Key` deduplication, trusted-proxy enforcement, and fixed `CanonicalOpIR` perimeter lowering).
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Sweet Memory](../sweet-memory/design.md); [Sweet Auth](../sweet-auth/requirements.md); [Sweet Scheduler](../sweet-scheduler/design.md); [Sweet Resilience](../sweet-resilience/requirements.md).

---

## 1. Why Sweet Guard Extends Beyond `slowapi` & `fastapi-guard`

`slowapi` and `fastapi-guard` provide ergonomic Python decorators and middleware, **but suffer from structural production vulnerabilities** that Sweet Guard eliminates by construction:
1. **Overflow-Safe Monotonic GCRA + N-Core Accuracy:** Eliminates fixed-window `2×` boundary spikes using 8-byte `CLOCK_MONOTONIC` `TAT` state, saturating 64-bit cost arithmetic, and explicit `LimitScope` (`NodeExact` atomic slab vs `CoreLocalDivided` volumetric shield vs `Distributed` with local L1 reject-caching) so `N` `SO_REUSEPORT` cores never silently multiply an attacker's quota by `N×`.
2. **4-Way Cache-Line Set-Associative Table + Debt-Pinned Eviction (`INV-M8`):** Replaces open-addressed tombstone tables and unbounded Python dicts with 64-byte-aligned 4-way buckets (`4 × 16 B = 1 cache line`) that never allocate, never grow probe chains, and **monotonically preserve minimum bucket `TAT` debt on collision** so attackers cannot flood random spoofed keys to evict their own rate-limit penalty.
3. **IPv6 `/64` Prefix Canonicalization & CGNAT-Safe Abuse Controls:** Normalizes IPv4-mapped IPv6 (`::ffff:0:0/96`) to IPv4 and masks global IPv6 clients to their `/64` routing prefix before rate-limiting or banning (closing the `2^64` single-subnet rotation bypass), while replacing blunt CGNAT-hostile IP blackholes with progressive tarpits that spare authenticated `VerifiedPrincipal` sessions.
4. **Fixed 8-Stage Lowered Perimeter Pipeline:** Compiles proxy extraction, IP/volumetric shields, `OPTIONS` preflight, error-preserving CORS/security headers, Auth, CSRF, principal GCRA, and single-pass hashed `Idempotency-Key` claims into **one non-negotiable `AppPlan.freeze()` order**, making middleware-ordering CVEs unrepresentable.
5. **Principal-scoped idempotency.** One scoped key identifies a claim. A stored fingerprint detects conflicting payloads. See GRD-05 for recovery and retention.

---

## 2. EARS Requirements (`GRD-01`..`GRD-10`)

1. **GRD-01 (Rate Limiting — `slowapi` Parity, Overflow-Safe GCRA & `LimitScope`):**
   - Derive authenticated tenant buckets with TEN-02 framing. A shared pre-auth IP limit cannot replace tenant partitioning.
   - THE guard SHALL support per-route, per-principal, and global rate limits (`N/second`, `N/minute`, `N/hour`, burst allowance, cost-weighted tokens `1 <= cost <= max_cost`) using **GCRA** (default) or Token Bucket over `CLOCK_MONOTONIC` nanoseconds (`now_ns`), emitting IETF `RateLimit-Limit`, `RateLimit-Remaining`, `RateLimit-Reset`, and `Retry-After` headers on `429 Too Many Requests`.
   - GCRA updates SHALL use **saturating 64-bit integer arithmetic** (`saturating_mul` / `saturating_add`) so large `cost` values or long emission intervals never wrap `UInt64`, and SHALL NOT advance stored `tat_ns` on rejected (`429`) requests (preventing infinite `Retry-After` runaway under client retry loops).
   - To prevent `SO_REUSEPORT` `N`-core multiplication, every limit SHALL execute under an explicit `LimitScope`:
     - `NodeExact` (default whenever `rate_per_window < 4 * N_cores` or keyed by principal/auth target): shared process-static 64-byte-aligned 4-way atomic GCRA slab enforcing the exact `1×` node quota across all cores without throttling single-connection HTTP/2 or keep-alive clients.
     - `CoreLocalDivided` (explicit opt-in for high-RPS volumetric shields): zero-atomic core-local table enforcing `ceil(rate / N_cores)` with `max(min_core_burst, ceil(burst / N_cores))`.
     - `Distributed` (`Redis` Lua / `PostgreSQL` SQL): cluster-wide atomic GCRA fronted by a core-local **L1 reject-cache** (`blocked_until_ns = allow_at`) so already-throttled keys are shed locally in O(1) with zero network/DB I/O until `now_ns >= blocked_until_ns`.

2. **GRD-02 (Bounded 4-Way Cache-Line Table, Debt-Pinned Eviction & Store Outage Policy):**
   - Core-local and `NodeExact` `RateLimitTable`s SHALL use fixed-capacity, 64-byte-aligned **4-way set-associative buckets** (`INV-M8`, `0` heap allocations, `0` tombstones, worst-case `1` CPU cache line per lookup) keyed by `SipHash-1-3(boot_csprng_key, canonical_key_bytes)` (`0` mapped to `1` so `0` marks empty slots).
   - WHEN all 4 slots in a target bucket are occupied, eviction SHALL select an expired/debt-free slot (`tat_ns <= now_ns`) first; if all 4 slots carry active debt (`tat_ns > now_ns`), THE table SHALL replace the slot with the **minimum `tat_ns`** (`victim = argmin(tat_ns)`) and initialize the incoming entry's base arrival time to **`max(now_ns, victim.tat_ns)`**—guaranteeing bucket minimum debt never decreases under random-key eviction floods.
   - WHEN a `Distributed` Redis/PostgreSQL backend times out or trips its `sweet-resilience` `CircuitBreaker`, THE guard SHALL degrade deterministically to `NodeExact` local enforcement (`FailToLocal`, default) or reject with `503 Service Unavailable` (`FailClosed`, required opt-in for strict billing/quota gates), never failing completely open without a local bound.

3. **GRD-03 (Security Perimeter, IPv6 `/64` Canonicalization & CGNAT-Safe Auto-Ban — `fastapi-guard` Parity):**
   - Before CIDR matching, rate-limit hashing, or abuse tracking, THE guard SHALL canonicalize IPv4-mapped/compatible IPv6 addresses (`::ffff:0:0/96`) to canonical IPv4 (`UInt32`) and mask global unicast IPv6 addresses (`2000::/3`) to their **`/64` subnet prefix** by default (configurable `/48`..`/128`) so rotating `2^64` addresses within one `/64` allocation shares one rate-limit and abuse identity.
   - THE guard SHALL evaluate static/RCU-swapped IPv4 (`UInt32`) and IPv6 (`UInt128`) CIDR allow/block radix tries in O(1) memory with zero regexes, plus bounded non-backtracking scanner/bot path & `User-Agent` rules.
   - Auto-ban / abuse controls SHALL protect shared CGNAT, corporate NAT, and CDN infrastructure from collateral blackholing:
     - `trusted_proxy_cidrs`, loopback (`127.0.0.0/8`, `::1/128`), and explicit allowlist CIDRs SHALL be **structurally unbannable**.
     - Unauthenticated path/scanner probes SHALL trigger bounded per-`(ip_prefix, route_class)` GCRA penalty tarpits (`429`) that do **not** block requests carrying an already-valid `VerifiedPrincipal` from the same CGNAT IP, while auth-failure limits key primarily on `(target_account_hash)` and `(ip_prefix, target_account_hash)`.
     - Active bans SHALL reside in a fixed-capacity table (`INV-M8`) with debt-pinned `expires_at_ns` eviction and support `ShadowMode` (log + metric only, no block) for zero-risk production rollout.
   - THE guard SHALL attach strict `.rodata` security headers (`Strict-Transport-Security`, `Content-Security-Policy`, `X-Content-Type-Options: nosniff`, `X-Frame-Options`, `Referrer-Policy`, `Cross-Origin-Opener-Policy`) on **all** responses (`2xx`, `4xx`, `5xx`).

4. **GRD-04 (Cache-Safe CORS & Defense-in-Depth CSRF):**
   - **CORS:** `AppPlan.freeze()` SHALL reject `allow_origins=["*"]` combined with `allow_credentials=True`, unconditionally reject `"null"` in `allow_origins`, reject origin entries containing paths, queries, fragments, or trailing slashes (RFC 6454 `scheme "://" host [":" port]`), and compile `https://*.example.com` subdomain patterns into non-regex **strict label-boundary matchers** (preventing `https://evil-example.com` suffix bypasses).
   - Whenever CORS policy is anything other than static literal `*` without credentials, THE guard SHALL emit `Vary: Origin` on **every** response (including disallowed/missing-`Origin` and `4xx`/`429`/`5xx` error responses to prevent CDN cache poisoning and opaque browser `TypeError` failures) and `Vary: Origin, Access-Control-Request-Method, Access-Control-Request-Headers` on `OPTIONS` preflights.
   - **CSRF:** For every state-changing method (`POST`, `PUT`, `PATCH`, `DELETE`) accepting cookie credentials (`CookieAuth`), THE guard SHALL enforce **two independent layers** before reading request body bytes:
     1. **Fetch Metadata & Origin Gate:** Reject (`403 CsrfRejected`) if `Sec-Fetch-Site` is `"cross-site"`, or if `Origin` (or `Referer` origin fallback) is present and mismatches configured allowed/target origins.
     2. **Session-Bound `__Host-` Token Gate:** Require `__Host-` cookie prefix (`Secure; Path=/; no Domain` in prod mode, blocking subdomain cookie-tossing) + `SameSite=Lax|Strict`, and verify a session-bound `sweet.auth` `CsrfToken` (`TokenPurpose.CsrfToken`) using compiler-fenced constant-time `ct_eq`.

5. **GRD-05 (Crash-Safe, Principal-Scoped `Idempotency-Key` Store):**
   - Apply [§4.3](design.md#43-durable-handoff-and-disclosure) to outbox, relay and webhook handoffs. Preserve logical IDs across retries, commit deduplication with local effects and retain evidence through all allowed replay windows. An AUTH-19 mismatch blocks stored disclosure without releasing a claim.
   - WHEN an operation declares `IdempotencyContract(header="Idempotency-Key", ttl=24h)`, `AppPlan.freeze()` SHALL require an authenticated principal extractor unless `PublicIdempotency(ip_scoped=True)` is explicitly declared, and SHALL verify `max_cached_response_bytes <= reply_cap_bytes` (default `64 KiB`).
   - During the bounded body read, compute the fingerprint below. Only after authentication, CSRF, rate limiting, validation and authorization succeed may the guard access the claim store. Validate the wire `Idempotency-Key` (`1 <= len <= 255` visible ASCII `0x21..0x7E`, else `400 Bad Request`), bind `request_hash = BLAKE2b-256(method || 0x00 || raw_path_and_query || 0x00 || content_type || 0x00 || raw_body)` during single-pass body read, and atomically claim `(principal_scope_hash, op_id, key)`. Bind tenant, issuer, authentication scheme and subject or API-key identity as in [design §4.1](design.md#41-formal-fenced-idempotency-state-machine). For an explicitly public operation use its declared trusted client scope. Store `request_hash` on the claim and compare it before any state-dependent response. Including the hash in the unique key would let a changed payload execute twice.
     - A matching live request (`now < locked_until`) returns `409 Conflict` (`IdempotencyInProgress`) with `Retry-After: 1`.
     - A different fingerprint on the same scoped key returns `422 Unprocessable Entity` (`IdempotencyKeyMismatch`).
     - Same scope and fingerprint + `Completed` (`now < expires_at`) after rechecking current authorization -> replay stored `(status_code, content_type, safe_headers, body_bytes)` with `Idempotency-Replayed: true` without invoking the handler.
   - **Recovery.** Fence all completion, takeover and release operations by the full scoped key and current `lease_epoch`. Use `locked_until = now + max(2 * deadline_ms, 30s)`. Allow release only after establishing that no effect escaped and any domain writes rolled back. A timeout, lost response, expired lease or failure status alone cannot establish this. Keep unresolved external effects `Indeterminate` until reconciliation. Refuse re-execution even after expiry. For same-database operations commit the result and domain writes together or roll back both.
   - **Stored results.** Strip `Set-Cookie`, `WWW-Authenticate` and secret headers. Never truncate a result to fit the cap. An uncacheable outcome after a possible effect must still block duplicate execution. Retention cleanup must preserve live and unresolved claims.

6. **GRD-06 (Trusted-Proxy & `PROXY v2` Client IP Extraction):**
   - THE guard SHALL extract client IP strictly by walking `X-Forwarded-For` hops **right-to-left** (across all `X-Forwarded-For` header lines per RFC 9110 §5.3) only when the immediate TCP peer matches `trusted_proxy_cidrs`, stopping at the **rightmost untrusted valid IP**; if `trusted_proxy_cidrs` is unset or the TCP peer is untrusted, `X-Forwarded-For` and `Forwarded` SHALL be ignored completely.
   - Malformed IP tokens encountered during right-to-left traversal SHALL fail closed (stopping at the boundary or returning `400 Bad Request`, NEVER falling back to leftmost client-supplied tokens). Listeners configured with `proxy_protocol=True` SHALL require valid HAProxy `PROXY v2` binary headers strictly from `trusted_proxy_cidrs` peers and reject plain-HTTP connections on that port.

7. **GRD-07 (Redacted Observability & `WideEvent` Diagnostics):**
   - Every `429`, CIDR/auto-ban rejection, CORS/CSRF rejection, proxy-header violation, and idempotency hit/conflict/mismatch/lease-recovery SHALL increment bounded core-local `sweet_guard_*` counters (`0` dynamic label cardinality) and stamp `guard_decision` + `guard_rule_id` on the request's `WideEvent` without logging raw `Idempotency-Key` secrets, cookies, or `Authorization` tokens (`SW205` `@secret` law).

8. **GRD-08 (Zero-I/O Health Probes & Internal-By-Default Metrics / OpenAPI):**
   - Follow lifecycle Req 8 for readiness and admission. Missing, stale or failed required state and draining SHALL publish not-ready before refusing ordinary work. Keep probes available through drain while the listener is active.
   - `/healthz` and `/readyz` (`sweet-health`) SHALL serve pre-baked `.rodata` responses in `< 50 ns` backed by an atomic provider-readiness bitmask (updated asynchronously by `sweet-scheduler`) plus the K8s `SIGTERM` drain latch—executing **zero per-request DB/network I/O** so probe floods cannot amplify into backend outages.
   - In `EnvMode.Prod`, `/metrics` and `/_sweet/openapi*` (JSON + Scalar/Swagger UI) SHALL bind exclusively to a dedicated admin/loopback listener or enforce `InternalNetworkOnly` CIDRs / `Bearer` scrape authentication by default; exposing either publicly in `Prod` without explicit `allow_public_metrics=True` / `allow_public_openapi=True` SHALL fail `AppPlan.freeze()`.

9. **GRD-09 (Fixed Perimeter Lowering & Freeze-Time Safety Gate):**
   - `AppPlan.freeze()` SHALL lower all guard policies into a single fixed 8-stage perimeter pipeline (`TrustedProxy -> IpShield & OPTIONS Preflight -> Error-Safe CORS/SecHeaders -> Auth & Revocation -> CSRF -> Principal GCRA & Coarse Bitsets -> Bounded Body + Hash -> AuthzContract + Scoped Idempotency`) rather than user-ordered middleware layers, and SHALL reject invalid configurations (wildcard+credentials CORS, `"null"` origin, regex origin/UA rules, `CookieAuth` mutations without CSRF, unauthenticated `IdempotencyContract` without `PublicIdempotency`, `GET`/`HEAD` routes with `IdempotencyContract`, or any `Hedge` without `replay_safe = True`, even with an `IdempotencyContract`, per `SW208`) before startup.

10. **GRD-10 (Adversarial Perimeter & Differential Verification Gate):**
    - Before leaving S1/N1 hold, `sweet-guard` SHALL pass property-based and adversarial fuzz suites covering: 4-way GCRA bucket flood monotonicity (verifying zero active-debt reset under `10^7` random key collisions), `UInt64` `cost * emission_interval_ns` saturation, multi-line `X-Forwarded-For` right-to-left spoofing vectors, IPv4-mapped IPv6 & `/64` prefix canonicalization, CORS subdomain/cache-poisoning vectors, CSRF `ct_eq` constant-time checks, and deterministic `sweet-simulation` worker-crash fault injection over `Idempotency-Key` leases.

## Architectural review

### Perimeter and debt (GRD-01, GRD-02, GRD-03, GRD-06)

- **Identity** — The trusted peer chain determines the canonical client address. The configured limit scope determines which requests share debt.
- **Authority** — Check peer trust before accepting forwarded identity on each request. Reassess debt at admission and before eviction.
- **Ownership** — The perimeter resolves identity. The configured limiter store retains the scope's accounting state across requests.
- **Lifetime** — Rejection ends this request's access. Closing its socket leaves debt intact. Evict only once debt has cleared and no active update can still target the entry.
- **Evidence (hypothetical)** — Fill a set with colliding keys while a client owes debt and the same client immediately regains a full burst.

### Claim recovery and disclosure (GRD-05)

- **Identity** — The full scoped key identifies one claim across lease epochs. A changed fingerprint conflicts with that claim.
- **Authority** — Complete perimeter checks before lookup and recheck current authorization before replay. Fence completion, release and takeover by scoped key and current lease epoch.
- **Ownership** — The store retains the fingerprint, effect evidence and safe result. A worker holds only the current lease. Durable relays preserve the logical effect ID.
- **Lifetime** — Lease expiry permits recovery evaluation. Release requires proof of no effect. Result expiry ends disclosure but cleanup must preserve live or unresolved claims and evidence through every allowed replay window.
- **Evidence (hypothetical)** — A worker crashes after the effect commits and a replacement treats lease expiry as proof of no effect, producing a second charge.
