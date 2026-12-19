# Design: Sweet Resilience (Tenacity + EffectTS `Schedule`)

[Architectural review](requirements.md#architectural-review)

**Status:** Normative architecture target; implementation is held by S1 and N1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`.
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md), [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Sweet Memory](../sweet-memory/design.md), [Sweet Scheduler](../sweet-scheduler/design.md), and [requirements](requirements.md).

---

## 1. Architecture: Canonical Lowered Pipeline + Sans-I/O Schedule Kernel

Sweet Resilience separates **policy math** (pure, value-typed, zero-I/O, deterministic) from **reactor execution** (`TimerWheel` + `PendingSlot`), and eliminates middleware-ordering bugs by lowering `CanonicalOpIR` resilience declarations at `AppPlan.freeze()` into **one fixed, non-negotiable execution onion**:

```text
CanonicalOpIR (replay_safe, abs_deadline_ns, attempt_timeout_ms, budget_id, breaker_id)
       │
       ▼  AppPlan.freeze() (SW208 replay/hedge gate, RES-12 <=4 product cap, SW210 park-size check, dual-timeout check)
  ┌───────────────────────────────────────────────────────────────────────────────────┐
  │ 1. Total Deadline (abs_deadline_ns — inherited monotonic cap across all stages)   │
  │   └─► 2. Retry Loop + RetryBudget (0 permits held during TimerWheel sleep!)       │
  │         └─► 3. Hedge Coordinator (opt-in, strict replay_safe == True only;        │
  │               │   leg #2 gated by RetryBudget + Circuit!=Open + Bulkhead idle)    │
  │               └─► 4. CircuitBreaker (per-leg fast-fail; infra-only error count)   │
  │                     └─► 5. Bulkhead (bounds live in-flight I/O; released on exit) │
  │                           └─► 6. AttemptTimeout (<= remaining abs_deadline_ns)    │
  │                                 └─► Invoke Operation -> Outcome[A, E]             │
  └───────────────────────────────────────────────────────────────────────────────────┘
```

**Why Fixed Lowering Beats Free-Form Middleware Stacking:**
- Wrapping `Bulkhead(Retry(op))` pins concurrency permits across multi-second backoff sleeps until `100%` of permits hold sleeping timers doing zero I/O.
- Wrapping `CircuitBreaker(Retry(op))` lets an inner retry loop hammer a dead upstream `K` times before the breaker sees 1 failure, and lets already-entered retry loops ignore an `Open` trip.
- Omitting `AttemptTimeout` lets Attempt 1 hang until `abs_deadline_ns`, starving Attempt 2 completely (`AppPlan.freeze()` rejects `attempt_timeout_ms >= total_deadline_ms` whenever `max_attempts > 1`).

**Retry Decision Sequence (Budget-Leak & Overflow Proof):**
1. Record `1` original request in `RetryBudgetSlot` on `attempt == 1` only (retries and hedges NEVER inflate the request denominator).
2. Execute inner pipeline (`Hedge -> CircuitBreaker -> Bulkhead -> AttemptTimeout -> Op`), releasing any `Bulkhead` permit immediately upon attempt exit.
3. If `Outcome::Ok(A)`, `Outcome::Abort`, or `Fail(CircuitOpen)` -> return immediately (`Abort` and `CircuitOpen` NEVER sleep or retry).
4. Evaluate `RetryIf(outcome)` and `Stop(state, now_ns)`; compute overflow-safe `effective_delay_ms = max(Wait(state, rng), state.retry_after_ms)`.
5. **Pre-Budget Deadline & Tarpit Guard:** Verify `state.retry_after_ms <= max_retry_after_ms` (default `30_000 ms`), `now_ns < abs_deadline_ns`, and `abs_deadline_ns - now_ns >= effective_delay_ns + min_attempt_ns`. If false -> `GiveUp` immediately **before** touching `RetryBudgetSlot` (so unschedulable `Retry-After` headers never burn scarce retry tokens).
6. Call `RetryBudgetSlot.try_acquire_retry(now_ns)`. If denied -> `GiveUp(BudgetExhausted)`.
7. Fire infallible scalar `before_sleep` hook -> compact `ParkSafe` state (`RetryState` + `WideEventSlot` handle + owned input) into an `SWPD`-tagged `256 B` `PendingSlot` -> reset `RequestArena` (with `@secret` volatile wipe per `INV-M7`) -> arm core-local `TimerWheel` with `(slot_id, expected_gen)`.

---

## 2. Exact Struct Layouts (`64 B` Cache-Line Friendly, Zero Heap Allocs)

Immutable policy parameters (`CircuitBreakerSpec`, `RetryPolicySpec`) reside in `.rodata` indexed by `UInt16`/`UInt32` IDs. Mutable core-private state fits in single `64 B` cache lines with **zero atomics**:

| Struct | Size | Align | Exact Field Layout (`64 B` Verified) |
|---|---:|---:|---|
| `RetryState` | `64 B` | `64 B` | `attempt: UInt16` (`2`), `flags: UInt16` (`2`), `last_error_code: UInt32` (`4`), `start_ns: UInt64` (`8`), `abs_deadline_ns: UInt64` (`8`), `last_sleep_ms: UInt64` (`8`), `total_sleep_ms: UInt64` (`8`), `rng_state: UInt64` (`8`), `policy_id: UInt32` (`4`), `budget_id: UInt32` (`4`), `retry_after_ms: UInt32` (`4`), `min_attempt_ms: UInt32` (`4`) |
| `RetryBudgetSlot` | `64 B` | `64 B` | `window_idx: UInt64` (`8`), `reqs_curr: UInt32` (`4`), `reqs_prev: UInt32` (`4`), `retries_curr: UInt32` (`4`), `retries_prev: UInt32` (`4`), `window_ns: UInt64` (`8`, default `10s`), `denied_total: UInt64` (`8`), `admitted_total: UInt64` (`8`), `ratio_bps: UInt16` (`2`, `2000`=20%), `min_floor_per_core: UInt16` (`2`, default `1`), `budget_id: UInt32` (`4`), `pad: UInt64` (`8`) |
| `CircuitBreakerSlot` | `64 B` | `64 B` | `window_idx: UInt64` (`8`), `open_until_ns: UInt64` (`8`), `state_epoch_ns: UInt64` (`8`), `reqs_curr: UInt32` (`4`), `fails_curr: UInt32` (`4`), `reqs_prev: UInt32` (`4`), `fails_prev: UInt32` (`4`), `trips_total: UInt64` (`8`), `rejects_total: UInt64` (`8`), `breaker_id: UInt16` (`2`), `state: UInt8` (`1`), `half_open_inflight: UInt8` (`1`), `half_open_successes: UInt8` (`1`), `flags: UInt8` (`1`), `pad: UInt16` (`2`) |
| `BulkheadSlot` | `64 B` | `64 B` | `inflight: UInt16` (`2`), `max_inflight: UInt16` (`2`), `waiter_count: UInt16` (`2`), `max_waiters: UInt16` (`2`), `waiter_head_slot: UInt32` (`4`, `0xFFFF_FFFF`=empty), `waiter_tail_slot: UInt32` (`4`), `bulkhead_id: UInt32` (`4`), `pad0: UInt32` (`4`), `acquired_total: UInt64` (`8`), `rejected_total: UInt64` (`8`), `wait_timeouts_total: UInt64` (`8`), `aborted_waiters_total: UInt64` (`8`), `pad1: UInt64` (`8`) |

### Shared `DualBucketWindow` Primitive (Zero-Float, Idle-Jump Safe)
Both `RetryBudgetSlot` and `CircuitBreakerSlot` share the same FPU-free monotonic 2-bucket continuous sliding window (`window_ns` = `10_000_000_000` ns = `10s` default):
1. `bucket_idx = now_ns // window_ns`; `delta = bucket_idx - slot.window_idx`:
   - `delta == 0`: stay in current bucket.
   - `delta == 1`: `prev = curr; curr = 0; slot.window_idx = bucket_idx`.
   - `delta >= 2` (**idle/cold-start jump**): `prev = 0; curr = 0; slot.window_idx = bucket_idx` (prevents 5-minute-old bursts from granting phantom retry budget or tripping stale breakers).
2. `elapsed_ns = now_ns - (bucket_idx * window_ns)`; `prev_weight_q16 = ((window_ns - elapsed_ns) << 16) // window_ns` (`0..65536`).
3. `eff_count = UInt64(curr) + ((UInt64(prev) * prev_weight_q16) >> 16)` (safe up to `UInt32.MAX` without `UInt64` overflow).
4. **Single `RetryBudget` Authority & Strict Admission:** `sweet-resilience` owns the single `RetryBudgetSlot` per `(origin_id | port_id)`. `allowed = max(UInt64(min_floor_per_core), (eff_reqs * UInt64(ratio_bps)) // 10_000)`, admitting a retry/hedge iff strict `eff_retries < allowed` **after** deadline + `Retry-After` feasibility passes, with a freeze-time nested retry-amplification product cap `<= 4` (`RES-12`). The floor applies independently per core. With 64 active cores a floor of one can authorize 64 near-simultaneous retries at low volume. For a strict ratio set the floor to zero. A fleet ceiling or a partition of it remains an independent hard limit. Do not infer an instantaneous rate bound from the width of a window.

---

## 3. Composable Policy Algebra & Saturating Backoff Math

Policies compose as **value-type Mojo structs** parameterized at compile time—LLVM inlines the entire `Stop | Wait | RetryIf` tree with zero vtables and zero heap closures:

- **`Stop` Trait:** `def should_stop(self, state: RetryState, now_ns: UInt64) -> Bool`
  - Combinators: `StopAny[A, B]` (`a | b`), `StopAll[A, B]` (`a & b`); elapsed checks use subtraction `now_ns - state.start_ns >= max_delay_ns`.
  - Freeze-time law: `StopNever` is rejected unless paired with a finite `abs_deadline_ns` AND `StopAfterAttempt` / `StopAfterDelay`.
- **`Wait` Trait (Saturating 64-Bit Arithmetic Only):** `def next_delay_ms(self, state: RetryState, mut rng: Rng) -> UInt64`
  - **Full Jitter (default):** `cap = min(max_ms, saturating_shl(base_ms, min(state.attempt, 30)))`; returns `rng.next_u64(0, cap)`.
  - **Decorrelated Jitter (Overflow & Attempt-1 Safe):** `prev_ms = max(base_ms, state.last_sleep_ms)` (guards `last_sleep_ms == 0` on Attempt 1 so `lo <= hi`); `hi = min(max_ms, saturating_mul(prev_ms, 3))` (clamped *before* sampling so `UInt64` never wraps and draws do not clump at `max_ms`); returns `rng.next_u64(min(base_ms, hi), hi)`.
  - **Combinators:** `WaitCombine[A, B]` (`min(max_ms, saturating_add(a, b))`), `WaitChain[A, B]` (`A` for first `K` attempts, then `B`).
  - **`Retry-After` Normalization:** Transport mappers parse `Retry-After` delta-seconds or subtract wall-clock `now` from `HTTP-date` once at parse boundary (`max(0, http_date_ms - wall_now_ms)`), storing monotonic `retry_after_ms` in `RetryState` (malformed values ignored; `> max_retry_after_ms` triggers immediate tarpit fail-fast).
- **`RetryIf` Trait, `BodyLease` Disposition & `@secret`-Safe Hooks:**
  - `Outcome::Abort` and `CircuitOpen` bypass `RetryIf` completely. `RetryIfResult` SHALL NOT retry an HTTP response whose body bytes were already delivered to the caller unless the single named HTTP client finalizer has completed terminal `BodyLease` disposition (`consume()`/`discard()` or connection retirement) and proved connection-sync *before* charging `RetryBudgetSlot` or parking in `PendingSlot`.
  - Lifecycle hooks (`before`, `after`, `before_sleep`) are `noexcept`/infallible, non-blocking, and receive `RetryState` by value (`64 B` scalar pod—zero raw arguments, headers, bodies, or `RequestArena` views per `INV-M5`/`P-M8`). Structured logs inside hooks emit through `.rodata` `CallsiteDescriptor`s obeying `R-LOG-11` (`0` `@secret` bytes on the worker ring).

---

## 4. Formal Circuit Breaker FSM & CRDT Cross-Core Convergence

`CircuitBreakerSpec` (`.rodata`) defines `(window_ns=10s, cooldown_ms=15_000, failure_rate_bps=5000, min_reqs=20, max_probes=1, close_threshold=2)`. Only infrastructure failures (`5xx`, timeouts, resets) call `RequestFail`; caller `Abort` and `4xx` validation/auth errors are ignored as breaker signals:

| Current State | Event | Guard | Next State | Action |
|---|---|---|---|---|
| `Closed` | `RequestOk` | always | `Closed` | Roll `DualBucketWindow`; `reqs_curr = sat_add(reqs_curr, 1)` |
| `Closed` | `RequestFail` | `eff_reqs < min_reqs` OR `eff_fails * 10_000 < eff_reqs * rate_bps` | `Closed` | Roll window; `reqs_curr++`, `fails_curr++` |
| `Closed` | `RequestFail` | `eff_reqs >= min_reqs` AND `eff_fails * 10_000 >= eff_reqs * rate_bps` | `Open` | `open_until_ns = now + jitter_cooldown(core_id, rng)` (`±10%`), `state_epoch_ns = now`, `trips_total++`, SPSC broadcast `Open(open_until_ns, state_epoch_ns)` |
| `Open` | `BeforeCall(now)` | `now < open_until_ns` | `Open` | Fast-fail `CircuitOpen`, `rejects_total++` |
| `Open` | `BeforeCall(now)` | `now >= open_until_ns` | `HalfOpen` | `half_open_inflight = 1`, `half_open_successes = 0`; admit probe |
| `HalfOpen` | `BeforeCall` | `half_open_inflight < max_probes` | `HalfOpen` | `half_open_inflight++`; admit probe |
| `HalfOpen` | `BeforeCall` | `half_open_inflight >= max_probes` | `HalfOpen` | Fast-fail `CircuitOpen`, `rejects_total++` |
| `HalfOpen` | `ProbeOk(now, epoch, id)` | `epoch == state_epoch_ns && valid_probe(id) && half_open_successes + 1 < close_threshold` | `HalfOpen` | `half_open_inflight--`, `half_open_successes++` (stale `(epoch, id)` completions are ignored!) |
| `HalfOpen` | `ProbeOk(now, epoch, id)` | `epoch == state_epoch_ns && valid_probe(id) && half_open_successes + 1 >= close_threshold` | `Closed` | Clear window & probe counters, `state_epoch_ns = now`, SPSC broadcast `Closed(0, now)` |
| `HalfOpen` | `ProbeFail / ProbeAbort(now, epoch, id)` | `epoch == state_epoch_ns && valid_probe(id)` | `Open` | `half_open_inflight = 0`, `half_open_successes = 0`, `open_until_ns = now + jitter_cooldown`, `state_epoch_ns = now`, `trips_total++`, SPSC broadcast `Open(open_until_ns, now)` (`ProbeAbort` reopens `HalfOpen` so timed-out probes never renew probes indefinitely!) |

**Oscillation-Free Cross-Core SPSC Merge (Join-Semilattice CRDT):**
1. **No Re-Broadcast:** Remote SPSC transitions update only local state and are NEVER re-forwarded (`O(N)` fanout on trip/close, never `O(N^2)` ping-pong).
2. **Monotonic LWW Semilattice `(state_epoch_ns, Open > Closed)`:** Every SPSC message carries the sender's **absolute `open_until_ns`** (`(target_state, sender_open_until_ns, rem_epoch_ns)`) stamped from `CLOCK_MONOTONIC` (never recomputing jitter on receivers). A remote event applies iff `(rem_epoch_ns > local.state_epoch_ns)` OR `(rem_epoch_ns == local.state_epoch_ns and target_state == Open and local.state != Open)`:
   - On remote `Open`: set `state = Open`, `half_open_inflight = 0`, `half_open_successes = 0`, `state_epoch_ns = rem_epoch_ns`, and `open_until_ns = max(local.open_until_ns, sender_open_until_ns)`.
   - On remote `Closed`: clear window & probe counters, set `state = Closed`, `open_until_ns = 0`, `state_epoch_ns = rem_epoch_ns`.
   Delayed, reordered, or duplicate SPSC packets become O(1) no-ops, and all cores converge deterministically to the same absolute reopen timestamp.

---

## 5. Bulkhead, Brownout-Safe Hedging & `PendingSlot` Cancellation

- **Intrusive O(1) `Bulkhead` Waiter Discipline:**
  - If `inflight < max_inflight`: `inflight++`, stamp `RES_FLAG_HOLDS_PERMIT`, proceed immediately.
  - Else if `waiter_count >= max_waiters` OR `remaining_deadline_ns < min_attempt_ns`: reject immediately (`BulkheadRejected`, `rejected_total++`).
  - Else: link `PendingSlot` index into `(waiter_head_slot, waiter_tail_slot)` doubly-linked `UInt32` ring inside `PendingSlot` scratch space (`0` pointers, `0` allocs). On timeout or `Outcome::Abort`, O(1)-unlink `slot_id` (`waiter_count--`), disarm `TimerWheel`, wipe `@secret`, and increment `PendingSlot.gen`. On `release_permit()` (idempotent via `RES_FLAG_HOLDS_PERMIT`), pop live head waiter matching `(slot_id, expected_gen)` with remaining deadline and transfer the permit directly; if none remain, `inflight--`.
- **Brownout-Safe `Hedge(delay_ms)` & Shared Slab Quarantine:**
  - Frozen only for strict `replay_safe == True` (`SW208` rejects `IdempotencyContract`-only mutations because concurrent duplicate keys contend on `409 InProgress`), and records **one** circuit-breaker outcome per original hedged request (never double-counting losing hedge legs).
  - When `hedge_delay_ms` fires while Primary #1 is still in flight, Hedge #2 launches **iff**: (a) `CircuitBreaker != Open`, (b) `Bulkhead` has idle capacity (`inflight < max_inflight`), (c) `OriginPool` provides a **distinct** connection, (d) remaining deadline fits `min_attempt_ns`, and (e) `RetryBudgetSlot.try_acquire_retry()` succeeds—automatically throttling hedges to `<= 20%` during systemic brownouts!
  - Outbound serialized TX slabs carry `tx_refcount: UInt8` (`1..2`) in `Retiring_Quarantine` (`INV-M4`, `P-M11`) until both legs' kernel `epoll` / `io_uring` (`CQE_F_NOTIF`) completions settle. First valid winner cancels the loser (or disarms the unfired hedge timer if Primary #1 fails early with a non-retryable error).
- **Generation-Guarded `PendingSlot` & `DRAINING` Shutdown:**
  - `PendingSlot` (`256 B` cap enforced by `SW210` at `AppPlan.freeze()`, forensic tag `"SWPD"`) stores non-zero 32-bit `gen` (`INV-M8`). Every `TimerWheel` wakeup checks `slot.gen == expected_gen` (`SW501`, `sweet_resilience_stale_wakes_total++` on mismatch) so same-turn disconnect + timer races never wake a recycled slot. During `sweet-lifecycle` `DRAINING`, sleeps exceeding `drain_deadline_ns` abort immediately with `Outcome::Abort(ServerShutdown)`.

---

## 6. Production Config Defaults, Metrics & Chosen-Ones Fast Paths

- **Defaults:** `max_attempts = 3`, `wait = WaitExponentialJitter(base=50ms, max=5000ms)`, `max_retry_after_ms = 30_000ms`, `retry_budget = 20% over 10s (per-core floor 1)`, `circuit_trip = 50% over min 20 reqs / 10s`, `circuit_cooldown = 15s (±10% core jitter)`, `close_threshold = 2`.
- **Metrics (`sweet_resilience_*`):** `attempts_total{op_id, outcome}`, `budget_denied_total{budget_id}`, `circuit_state{breaker_id}`, `circuit_trips_total{breaker_id}`, `bulkhead_rejected_total{op_id}`, `bulkhead_wait_timeouts_total{op_id}`, `hedges_total{op_id, result=won|lost|skipped_budget}`, `stale_wakes_total`.
- **Chosen-Ones — Pre-Budget Deadline & `Retry-After` Short-Circuiting:** Most retry libraries sleep blindly (discovering timeout *after* waking) or check `RetryBudget` *before* checking `abs_deadline` (burning scarce retry tokens on `Retry-After: 10s` responses that never had time to run). Sweet checks `abs_deadline_ns - now_ns >= effective_delay_ns + min_attempt_ns` **before** touching `RetryBudgetSlot` or `TimerWheel`—preserving retry tokens for requests that can actually win and returning the real upstream `Fail(E)` in `0 ns` instead of a delayed `DeadlineExceeded`.
- **Chosen-Ones — Unified `DualBucketWindow` + CRDT Circuit Breaker:** Both `RetryBudgetSlot` and `CircuitBreakerSlot` share one 16-byte FPU-free 2-bucket sliding window (`64 B` per slot, `0` ring buffers, `delta >= 2` idle reset) paired with a join-semilattice SPSC absolute-`open_until_ns` timestamp merge—giving exact brownout sensitivity, zero cache-line ping-pong, and mathematically impossible cross-core split-brain oscillation.
