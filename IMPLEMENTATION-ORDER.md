# Sweet Framework — Master Implementation Order & Agent Handoff Guide

**Authority:** Synthesizes the [current specification index](.kiro/specs/README.md) and the 1-to-1 porting backlog in [`TODO.md`](TODO.md).
**Toolchain:** Locked **Mojo 1.3.0 (`421b1046`)** via `pixi run --locked mojo` (pure-Mojo runtime under N1/`SW301`; [S1](.kiro/specs/sweet-api-framework/mojo-stability.md) holds implementation and release).
**Purpose:** Gives both humans and downstream coding agents **one unambiguous topological build order** — answering *what to build first, why `sweet-state` unlocks everything above it, what is already working today, and exact done-gates per wave*.

---

## 1. The Architectural Call: Should `sweet-state` Come First?

**YES — `sweet-state` belongs at Wave 1 (immediately after the 3 bedrock primitives in Wave 0, and BEFORE every protocol, server, client, guard, auth flow, scheduler, and task module).**

### Why Wave 1 (Not Wave 0, and Not Wave 5)
1. **Why after Wave 0 (3 bedrock primitives only):** `sweet-state` itself depends on closed 3-exit `Outcome[A, E]` (`Abort` is never swallowed by `onError`), fixed-width generational handles & `SlotPool` memory rules (`INV-M1..M8`), and `sweet-style`/`SW301` lint rules.
2. **Why BEFORE everything else:** Nearly every subsystem in Sweet contains an explicit phase/lifecycle state machine:
   - `sweet-scheduler`: `JobSlot` (`Idle | Active | Paused | Removing`)
   - `sweet-resilience`: `CircuitBreakerSlot` (`Closed | Open | HalfOpen`)
   - `sweet-logger`: `Flusher` (`Init | Running | Draining | Stopped`) & `RotatingFileSink` (`Open | Rotating | Degraded`)
   - `sweet-guard`: `Idempotency-Key` (`Empty | InProgress | Completed | Indeterminate`)
   - `sweet-http-client`: `ClientReqSlot` dispatch + `PendingDial` RFC 8305 / H3–H2 race
   - `sweet-auth`: OAuth2/OIDC transaction flow & refresh-token family rotation
   - `sweet-server` / `sweet-lifecycle`: Boot waves, lame-duck drain, graceful shutdown
   - `sweet-http2` / `sweet-http3` / `sweet-websocket` / `sweet-sse`: Stream & connection phase machines
   - User backend workflows (`OrderFulfillment`, `PaymentCheckout`, `WebhookEntitlement`)
3. **What putting `sweet-state` at Wave 1 buys across the entire framework:**
   - **One** pure sans-I/O `step()` kernel (`0` allocs, `< 15 ns` `[design]`),
   - **One** `ScopeSlot` / `scope_epoch` cancellation & stale-completion rejection mechanism,
   - **One** 16 B `FlightRecorder` transition hook (every subsystem gets causal debugging for free!),
   - **One** offline Mermaid/JSON graph exporter (`sweet inspect --machine`), and
   - **One** `sweet simulate --machine` BFS reachability/deadlock checker.

### Where NOT to Force `sweet-state` (Avoid Over-Abstraction)
- **Use `sweet-state` for:** connection/request/stream/job/circuit/idempotency/lifecycle/workflow **phase machines** (`2..64` states, timers, retries, cancellation scopes).
- **Keep as tight SIMD/SWAR byte loops:** byte-level streaming parsers and wire encoders (`http/parser.mojo`, `websocket/frame.mojo`, `json/serializer.mojo`, `postgres/wire.mojo`, `auth/{blake2b,sha256,xchacha20,ed25519}.mojo`). Never put a statechart dispatch inside a per-byte loop!

---

## 2. Topological Implementation Order (Waves 0 → 7)

> **Rule:** Never start Wave `k+1` until every prerequisite in Wave `k` compiles cleanly on `Mojo 1.3.0`, passes its adversarial (non-tautological) test suite, and clears `./verification/sweet verify --quick` (`0` diagnostics).

### Wave 0 — Bedrock Primitives (No Framework Dependencies)
*The 4 irreducible building blocks every other module stands on.*

| Order | Spec Package | Core Artifact(s) | Current Status (`m1-live-runtime`) | Gate / Falsifier |
|---:|---|---|---|---|
| **0.1** | `sweet-style` + `sweet-static-analysis` | `SW301` / `ARCH-001..008` lints, `admitted_profile.mojo`, 73-code `diagnostic-catalog.md` | **Built & Passing** (`verify --quick` 0 diags) | `./verification/sweet verify --quick` + `tests/probes/admitted_profile.mojo` |
| **0.2** | `sweet-api-framework` (`Outcome`) | Linear `@explicit_destroy` `not Deinitable` 3-exit `Outcome[A, E]` (`24 B` single-tag) + single-`Variant` `Result[T, E]` | **Built & Passing** (`src/sweet/core/{outcome,result}.mojo`) | `tests/test_slice1_core.mojo` + negative double-unwrap / unconsumed-Outcome compile fail |
| **0.3** | `sweet-memory` | `BlockCursor` (`arena_id`, `block_idx`, `SIMD_TAIL_PAD`, canary, `secret_dirty_end`), `GenerationalHandle` `(op:8\|gen:32\|slab:24)`, `SlotPool`, `BlockPool`, `PendingSlot` (`<= 256 B`) | **Core cursor built & passing** (`arena.mojo`); full `BlockPool`/`SlotPool`/`MADV_DONTDUMP` slabs next | `tests/test_slice1_core.mojo` + `check.py smt` (`handle`, `allocation_padded`) + `check.py phase0` (`ParkSafety`) |
| **0.4** | `sweet-api-framework` (`platform/linux`) | 16 enumerated Linux syscalls (`epoll`, `accept4`, `recv`, `send`, `clock_gettime`, `getrandom`) with `EINVAL` bounds guards | **Built & Passing** (`src/sweet/platform/linux.mojo`) | `mojo build --emit object` + `SW301` audit |

---

### Wave 1 — Universal Statechart Engine & Core Timing Substrate
*The two foundational runtime engines used by every subsystem above.*

| Order | Spec Package | Core Artifact(s) | Uses `sweet-state`? | Current Status | Gate / Falsifier |
|---:|---|---|---|---|---|
| **1.1** | **`sweet-state` (BUILD FIRST!)** | `.rodata` bitmask `MachineTable`, topological pre-order `cttz`/`ctlz`, `HistorySlot[8]`, `ScopeSlot[4]`, stage-then-commit exit-before-cancel, non-rejectable internal completion slot, Mermaid/JSON export | **IS the engine** | **Sans-I/O core built & passing** (`src/sweet/state/*`) | `tests/test_statechart.mojo` (permuted IDs, parallel preemption, stale epoch, full mailbox) |
| **1.2** | `sweet-scheduler` (`TimerWheel` first, then `CronExpr` + `JobSlot`) | 4-level intrusive `TimerWheel` (`32 × UInt64` bitmap skip, `5%` system reserve), Vixie `CronExpr` + symbolic Gregorian satisfiability, orthogonal `JobSlot` + `try/finally`, DST `fold`, atomic `LeadershipCell` | Yes (`JobSlot` lifecycle) | **Sans-I/O core built & passing** (`timing_wheel.mojo`, `cron/*`) | `tests/test_scheduler_wheel.mojo` (2,600 timers, `2^33 ms` cascade, leap `2096->2104`, `Jan 31`) |

---

### Wave 2 — Telemetry, Logging & Causal Diagnostics (Zero-Blind-Spot Floor)
*Build observability BEFORE networking & business logic so every bug from Wave 3 onward is immediately visible.*

| Order | Spec Package | Core Artifact(s) | Uses `sweet-state`? | Current Status | Gate / Falsifier |
|---:|---|---|---|---|---|
| **2.1** | `sweet-observability` + `sweet-debugging` | `ClockCalibration` (saturating TSC), `FlightRecorder` (64 KiB wrap-safe head+tail + post-copy double-read), `CoreMetrics` seqlock, `WideEventSlot` + SplitMix64 exit sampler + `80%` shadow-cursor shedding | Yes (`FlightRecorder` & trace hooks wired to `sweet-state`) | **Sans-I/O core built & passing** (`src/sweet/observability/*`) | `tests/test_obs_debug_core.mojo` + `check.py phase0` (`Seqlock`) |
| **2.2** | `sweet-logger` ("Photon v2") | Shadow-cursor SPSC (`flags_len@0`, `error_reserve_bytes`), zero-byte `@secret` omission, SIMD RFC 8259 escaper, UTF-8 truncation, Zap sampler, `BacktraceRing`, k-way merge, off-core `Flusher` + `RotatingFileSink` | Yes (`Flusher` & `RotatingFileSink` FSMs) | **Sans-I/O core built & passing** (`logging/{photon,serializer}.mojo`); after admission, [DR-19 wave 1](.kiro/specs/sweet-logger/tasks.md) covers D4 file append and D5 UDP socket lifetime and size limits before the flusher | `tests/test_logger_photon.mojo` (raw-RAM secret scan, `tsc_raw=0xFFFFFFFF` wrap) |

---

### Wave 3 — `CanonicalOpIR`, Validation, Settings, Plugins & Lifecycle (The Framework Spine)
*Collapses the framework into ONE single source of truth (`AppPlan.freeze()`).*

| Order | Spec Package | Core Artifact(s) | Uses `sweet-state`? | Current Status | Gate / Falsifier |
|---:|---|---|---|---|---|
| **3.1** | `sweet-validator` + `sweet-settings` | Value-blind `ValidationError`, `BitSet64/256/4096` dup/alias guard, Applicative `ValidationReport`, `Decimal128`, RFC 3629/NUL/BiDi, 6-source settings cascade + `__` deep-merge (`SW212`) | No (tight SIMD/work-stack engine) | **Core built & passing** (`validation/*`, `config/server.mojo`) | `tests/test_validator_core.mojo` + `tests/test_tasks_settings.mojo` |
| **3.2** | `sweet-lifecycle` + `sweet-plugins` | `PluginManifest`, freeze-time `ScopeNode` encapsulation (`app.mount` / `app.use`), sealed security ports, diamond dedup, 2-level owning-core LIFO unwind, 256-slot readiness | Yes (boot/drain/unwind wave FSM) | **Compiler & simulated unwind built & passing** (`plugins/{trait,registry}.mojo`) | `tests/test_plugins.mojo` (sibling isolation, sealed port `SW103`, Core-2 failure unwind) |
| **3.3** | `sweet-api-framework` (`CanonicalOpIR` + Router + OpenAPI 3.1 + CLI) | `OperationSpec`, `AppPlan.freeze()` (`SW101–SW210`), parameterized router (`SW203`, `405 Allow`, path-smuggling guard), OpenAPI 3.1 generator, offline AX `cli.mojo` | Yes (request/operation phase pipeline) | **Built & passing for `users.get`** (`app.mojo`, `ax/*`, `routing/*`, `openapi/*`, `cli.mojo`) | `tests/test_slice2_users_get.mojo` + CLI build + `verify --quick` |

---

### Wave 4 — Resilience, Security Perimeter, Auth & Live HTTP/1.1 Server
*Everything required to put a real, hardened production HTTP/1.1 API on the internet.*

| Order | Spec Package | Core Artifact(s) | Uses `sweet-state`? | Current Status | Gate / Falsifier |
|---:|---|---|---|---|---|
| **4.1** | `sweet-resilience` | Composable `Stop`/`Wait` (pre-draw `DecorrelatedJitter`), `Abort` immunity, pre-budget deadline short-circuit, `DualBucketWindow` `RetryBudgetSlot`, `CircuitBreakerSlot`, `BulkheadSlot` | Yes (`CircuitBreakerSlot` FSM) | **Built & passing** (`src/sweet/client/retry.mojo`) | `tests/test_resilience_guard.mojo` |
| **4.2** | `sweet-guard` | 4-way `64 B` debt-pinned GCRA + IPv6 `/64` + `::ffff:` normalization, CIDR radix trie, CORS (`Vary: Origin`), `__Host-` CSRF, fenced `Idempotency-Key` store, zero-I/O `/healthz`/`/readyz` | Yes (`Idempotency-Key` FSM) | **GCRA core built & passing** (`rate_limit.mojo`); CORS/CSRF/Idempotency store wiring next | `tests/test_resilience_guard.mojo` + `check.py phase0` (`IdempotencyFence`) |
| **4.3** | `sweet-auth` (Phase-1 Crypto + Authz) | `ct_eq`, `SecretBytes`, skew-dominated `RevocationFilter`, 3VL Kleene LFP `AuthzCore` + sound filter compiler, pure-Mojo `BLAKE2b`, `SHA-256`/`SHA-512`/HMAC, `XChaCha20`, cofactored `Ed25519`, `PASETO v4.local`/`v4.public`, off-reactor `Argon2id` | Yes (OAuth2/OIDC flow FSM) | **Auth core + Phase-1 Crypto + PASETO v4 built & passing** (`auth/{crypto,revocation,authz,blake2b,sha256,xchacha20,ed25519,paseto}.mojo`); off-reactor `Argon2id` next | `tests/test_auth_core.mojo` + `tests/test_auth_paseto_crypto.mojo` + `check.py smt` (`authz_filter`, `stratify`) + `check.py phase0` (`AuthzOrder`, `AuthzSnapshot`) |
| **4.4** | `sweet-server` (Tier-0 Live HTTP/1.1 `epoll`) | Live `epoll` runtime shell wiring `AppPlan` + `GCRA` + `Auth` + `Validator` + `TimerWheel` + `WideEvent`/`FlightRecorder` + `Photon v2` + `SIGTERM` graceful drain + multi-core worker launch | Yes (connection & shutdown-drain FSM) | **Single-core live loopback shell built & passing** (`server/live.mojo`, `examples/rest-api/main.mojo`) | `tests/test_live_loopback_http.mojo` + Profile-A loopback benchmark (`wrk` / `strace -c`) |

---

### Wave 5 — Data, Background Jobs, Streaming & Outbound HTTP/1.1
*Completes the batteries-included single-node / PostgreSQL backend stack.*

| Order | Spec Package | Core Artifact(s) | Uses `sweet-state`? | Current Status | Gate / Falsifier |
|---:|---|---|---|---|---|
| **5.1** | `sweet-http-client` (H1 + Mojo DNS) | Connect-time binary `EgressPolicy` (`SW323`), dual-bitmask `OriginPool`, `PendingDial` join + RFC 8305 Happy Eyeballs, generational `BodyLease`, RFC 9112 framing, pure-Mojo nonblocking UDP/TCP DNS | Yes (`ClientReqSlot` & `PendingDial` FSMs) | **Live H1 loopback client built & passing** (`client/*`, `reactor/outbound.mojo`); live DNS racing next | `tests/test_http_client_core.mojo` + `tests/test_live_outbound_client.mojo` + `check.py phase0` (`BodyLease`) |
| **5.2** | `mojo-orm` (PG Binary Wire + `PgPoolLedger`) | Single-pass `_begin_msg`/`_patch32` PG v3 binary codec, Sync-delimited 3-queue pipelining, core-local `PgPoolLedger`, `DbTxHandle`, `Pull[Row, SessionScope]`, SCRAM-SHA-256 auth | Yes (`PgPoolLedger` & cursor/tx FSMs) | **Sans-I/O PG wire + pool ledger built & passing** (`postgres/wire.mojo`); live PG socket driver + ORM query builder next | `tests/test_pg_wire_http_status.mojo` + `check.py phase0` (`PullRelease`) + live PG test |
| **5.3** | `sweet-tasks` | `LocalReceipt` vs `CommittedReceipt`, monotonic `lease_epoch` + job ID fencing, `PostgresBroker` (`SKIP LOCKED` + `clock_timestamp()` TTL), worker executor | Yes (job claim/retry/DLQ FSM) | **Sans-I/O lease queue built & passing** (`tasks/*`); live `PostgresBroker` adapter next | `tests/test_tasks_settings.mojo` |
| **5.4** | `sweet-websocket` + `sweet-sse` | RFC 6455 pre-buffer `1009`, fused unmask+UTF-8, H1 upgrade smuggling guard, `WsRoomManager`, WHATWG SSE lone-CR & NUL `id:` omission, refcounted `ReplayRing`, `SseTopicManager` | Yes (`WsConnection` & `SseConnection` FSMs) | **Live loopback managers built & passing** (`websocket/*`, `sse/*`) | `tests/test_ws_sse_codecs.mojo` + `tests/test_live_ws_sse.mojo` + `check.py phase0` (`Upgrade`) |

---

### Wave 6 — Tier-1 Hardware Fast Paths & Next-Gen Protocols (Measurement-Gated!)
*NEVER touch before Wave 4 Profile-A baseline numbers are measured and S1/N1 gates pass.*

| Order | Spec Package | Prerequisite Gate |
|---:|---|---|
| **6.1** | Pure-Mojo TLS 1.3 (`G-TLS`) + Phase-2 Auth (`ES256`, `RS256`, `bcrypt`) | Wycheproof + `>= 10^7` differential fuzz + `dudect` + LLVM asm check (`INV-AUTH-10`) |
| **6.2** | `io_uring` Tier-1 Reactor (`IORING_SETUP_SINGLE_ISSUER`, `PBUF_RING`, `SEND_ZC`) | Linux 6.1+ capability probe + two-phase `CQE_F_NOTIF` quarantine proof + end-to-end Profile-A win over `epoll` |
| **6.3** | `sweet-http2` (`G-H2`) | `G-TLS` + HPACK ring buffer + `StreamSlab` + Rapid-Reset + differential interop |
| **6.4** | `sweet-http3` (`G-H3`) | `G-TLS` + QUIC v1 coalescing/key-update/migration/two-GOAWAY + QPACK + `recvmmsg`/GSO |

---

### Wave 7 — Formal-Verification Expansion, AX Tooling & Ecosystem Batteries
*Promoted only after Waves 0–5 run real apps smoothly.*

1. **Verification & AX Tooling:** `sweet-verification` (Evidence v3, out-of-tree C differential oracles for `llhttp`/`yyjson`/`c-ares`), `sweet-simulation` (shared production transitions), `sweet-agent-experience` + `sweet-agent-tooling` (`sweet doctor`, `sweet analyze` BubbleUp, `sweet replay --seed`, `sweet codegen`).
2. **Draft integration packages.** Follow the package requirements in the index. Apply tenant isolation at the first tenant-aware boundary, even before end-to-end integration in this wave. Dependencies include `sweet-tenancy` (on `mojo-orm` RLS + `sweet-auth`), `sweet-events` (outbox/inbox on `sweet-tasks` + `sweet-state`), `sweet-webhooks` (on `sweet-http-client` + `sweet-events` + `sweet-state`).
   [Sweet Cache](.kiro/specs/sweet-cache/requirements.md) is optional. Admit it only after its memory, tenancy, authority and telemetry dependencies. Keep the uncached path independent of it. Distributed adapters remain deferred.
3. **1-to-1 Ecosystem Ports ([`TODO.md`](TODO.md)):** `msgspec` (`sweet-codec`), `asyncpg` (`sweet-pg`), `alembic` (`sweet-migrate`), `celery` (`sweet-celery`), `faststream` (`sweet-stream`), `flower` (`sweet-flower`), `crawl4ai` (`sweet-crawl`), `docling` (`sweet-docling`).

---

## 3. Standard Agent Handoff Contract (Copy-Paste Into Any Sub-Agent Brief)

These instructions apply only after [S1 admission](.kiro/specs/sweet-api-framework/mojo-stability.md). A finalized design or passing pilot does not authorize implementation.

```text
Toolchain:   pixi run --locked mojo (Mojo 1.3.0, 421b1046)
Syntax:      Use `def` (0 `fn`); explicit `out`/`mut`/`var`/`^`; watch ASAP destruction
             (NEVER use implicit `__deinit__` RAII guards; use `try/finally` or explicit consume).
Stdlib Map:  from std.utils import Variant
             from std.collections import Optional, Array, Span
             from std.atomic import Atomic
             from std.bit import count_trailing_zeros, count_leading_zeros
             SIMD[DType.uint8, 32] | Pointer (NOT deprecated UnsafePointer)
Linear Exit: src/sweet/core/outcome.mojo uses `@explicit_destroy` + `not Deinitable` Outcome[A, E].
             Always consume via `.fold(...)` / `.unwrap*()` — hold live across infallible cleanup!
SW301 / N1:  Pure Mojo ONLY. Zero C/Python FFI imports and zero forbidden lexical tokens
             (ffi, dlopen, python, libuv, llhttp, yyjson, c_ares) even in comments outside
             src/sweet/platform/linux.mojo. Zero raw `alloc()` outside src/sweet/memory/ (ARCH-003).
             Never name a non-IR struct `Operation` (ARCH-006).
Statecharts: Express phase/lifecycle/workflow machines on src/sweet/state/ (sweet-state);
             keep byte-level parsers as tight SIMD/SWAR loops.
Testing:     NO tautological or vacuous tests. Every test suite must exercise real failure modes,
             boundary overflows, stale epochs/leases, canary secret non-leakage, or official RFC vectors.
Required     1. pixi run --locked mojo run -I src <your_test.mojo>
Checks:      2. ./verification/sweet verify --quick   (MUST exit 0 with diagnostics: [])
             3. python3 verification/check.py smt && python3 verification/check.py phase0
             4. git diff --check
```
