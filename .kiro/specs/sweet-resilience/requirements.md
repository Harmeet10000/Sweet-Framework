# Requirements: Sweet Resilience (Tenacity + EffectTS `Schedule`)

> **Finalized · 2026-12-19 (Asia/Kolkata) · RES-05 replay eligibility**
> An operation that relies on deduplication alone may qualify for a sequential
> retry. It cannot launch an overlapping hedge or send early data. For example,
> a keyed payment can still be in progress when a duplicate arrives. A retry
> must reach the same enforcing ledger with the original scope, key and request.
> If that guarantee expires or the effect is uncertain, stop automatic retries.
> [SW208](../sweet-api-framework/operation-ir.md) rejects unsafe policies at freeze.
> Body replay, transport limits, deadlines and budgets remain independent checks.
> Other resilience requirements and tuning parameters are drafts.
>
> [Tasks 0.2–0.3](tasks.md) still need a contract-only operation that
> passes the retry gate, fails the hedge gate and stops on an uncertain
> external commit. [`INV-REPLAY`](../../../verification/registry/invariants.json)
> covers consumed bodies only.

**Status:** Normative design target; implementation is held by S1 and N1.
**Scope:** Composable, type-safe, zero-allocation retry, backoff, jitter, budget, bulkhead, circuit-breaker, and hedging primitives for Mojo operations.
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md); [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Sweet Memory](../sweet-memory/design.md); [Sweet Scheduler](../sweet-scheduler/design.md); [Sweet HTTP Client](../sweet-http-client/design.md).
**Design-study anchors:** Python `tenacity>=9.1.2` (composable `stop`/`wait`/`retry`/`before`/`after`/`before_sleep` combinators & `RetryCallState`) and EffectTS `Schedule` (pure algebraic `(In, State) -> (Decision, Delay, Out)` recurrence combinators, `TestClock`/`TestRandom` determinism, and `Outcome[A, E]` `Fail` vs. `Abort` separation).

---

## 1. Purpose, Scope, and Normative Language

Sweet Resilience provides a single, formal, zero-allocation retry and fault-tolerance library used both internally by Sweet (`sweet-http-client`, `mojo-orm`, `sweet-tasks`) and directly by application developers. It unifies Tenacity's ergonomic combinator algebra with EffectTS's pure, deterministic, `Outcome`-aware `Schedule` model.

`SHALL` states a requirement. `[design]` identifies a target, not a measured result.

---

## 2. Cockburn Use Cases

### UC-RES-01 — Executing a Composable Typed Retry Policy With Absolute Deadline
- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Application operation or framework subsystem
- **Scope:** Canonical lowered resilience pipeline (`RetryPolicy`, `RetryBudget`, `CircuitBreaker`, `Bulkhead`, `Hedge`), `TimerWheel`, and `PendingSlot`
- **Preconditions:** Operation declares `replay_safe` status (or `IdempotencyContract` for sequential retries) in `CanonicalOpIR`; policy has finite `Stop`, `Wait`, and per-attempt timeout bounds; caller supplies an active monotonic `abs_deadline_ns` and injected `Clock`/`Random`.
- **Minimal Guarantees:** `Outcome::Abort` (cancellation or defect) and `CircuitOpen` are NEVER retried; no attempt begins or sleeps past `abs_deadline_ns`; per-attempt `Bulkhead` permits are released BEFORE parking on any backoff sleep; `RequestArena` is reset (with `@secret` volatile zeroization per `INV-M7`/`P-M12`) before parking in `PendingSlot`; retry budget is strictly enforced (`<= 20%` default over `10s` with conservative per-core floor `1` to prevent N-core retry-storm multiplication) and only charged after deadline feasibility passes.
- **Success End Condition:** Operation returns `Outcome::Ok(A)` or exhausts its finite stop condition / budget / deadline and returns the final typed `Outcome::Fail(E)` alongside structured `RetryStats`.
- **Main Success Scenario:**
  1. Runner initializes a stack/slot-allocated `RetryState` (`64 B`, `0` heap allocations) and records 1 original request in `RetryBudgetSlot` (`attempt == 1` only).
  2. Runner checks `CircuitBreaker`, acquires a per-attempt `Bulkhead` permit, invokes the operation under `min(attempt_timeout_ns, remaining_deadline_ns)`, and releases the `Bulkhead` permit immediately upon attempt completion.
  3. Runner evaluates `RetryIf(outcome)`. If `Outcome::Ok(A)` or `!retry_if`, runner finishes and emits attempt metrics.
  4. Runner evaluates `Stop(state, now_ns)` and computes overflow-safe `effective_delay_ms = max(Wait(state, rng), server_retry_after_ms)`.
  5. Runner verifies `server_retry_after_ms <= max_retry_after_ms`, `now_ns < abs_deadline_ns`, and `abs_deadline_ns - now_ns >= effective_delay_ns + min_attempt_ns`.
  6. Runner acquires a retry token via `RetryBudget.try_acquire_retry(budget_id)`.
  7. Runner fires infallible scalar `before_sleep` hook, compacts `ParkSafe` state into an `SWPD`-tagged `256 B` `PendingSlot`, resets `RequestArena`, and arms the core-local `TimerWheel` with `(slot_id, expected_gen)`.
  8. On generation-verified timer wake, runner executes the next attempt from step 2.
- **Extensions:**
  - **2a.** Operation returns `Outcome::Abort` or `CircuitBreaker` rejects with `CircuitOpen`: immediately propagate without invoking `Wait`, consuming `RetryBudget`, or sleeping.
  - **2b.** Sequential retry lacks both `replay_safe == True` and `IdempotencyContract`, OR concurrent `Hedge` lacks `replay_safe == True`: reject at `AppPlan.freeze()` (`SW208`; runtime telemetry detector mirror `SW406`).
  - **5a.** Upstream `Retry-After` exceeds `max_retry_after_ms` (tarpit defense) OR remaining deadline cannot fit `effective_delay_ns + min_attempt_ns`: fail fast immediately and return the last `Fail(E)` without consuming `RetryBudget` or sleeping.
  - **7a.** Downstream caller disconnects (`Outcome::Abort`) or worker enters `sweet-lifecycle` `DRAINING` past `drain_deadline_ns` while parked: disarm `TimerWheel` in O(1), compiler-fence-wipe any `@secret` bytes (`P-M12`), increment non-zero 32-bit `PendingSlot.gen` (`SW501` stale-wake immunity), and propagate `Abort`.

### UC-RES-02 — Deterministic Testing & Simulation of Complex Retry Schedules
- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Developer or coding agent writing unit/simulation tests
- **Preconditions:** Policy uses injected `TestClock` and seeded `TestRandom`.
- **Minimal Guarantees:** Identical `(seed, failure_sequence)` produces bit-identical backoff delays, attempt counts, and final outcomes across runs without real wall-clock sleeping.
- **Success End Condition:** Thousands of backoff/jitter/budget/brownout schedules execute in milliseconds under `sweet simulate --seed`.

---

## 3. EARS Requirements (`RES-01`..`RES-14`)

1. **RES-01 (Algebraic `Stop` Combinators — Tenacity Parity):** THE library SHALL support composable `Stop` predicates: `StopNever` (forbidden unless bounded by `abs_deadline` and a finite attempt/delay cap), `StopAfterAttempt(n)`, `StopAfterDelay(ms)`, `StopBeforeDelay(ms)`, plus boolean combinators `StopAny(a, b)` (`|`) and `StopAll(a, b)` (`&`). Every production policy SHALL be finite at `AppPlan.freeze()`.
2. **RES-02 (Overflow-Safe `Wait` Combinators & `Retry-After` Floor):** THE library SHALL support `WaitNone`, `WaitFixed(ms)`, `WaitRandom(min, max)`, `WaitIncrementing(start, step, max)`, `WaitExponential(multiplier, min, max, base=2)`, `WaitExponentialJitter(initial, max, exp_base, jitter)` (full jitter & decorrelated jitter), `WaitChain(w1, w2, ...)`, and `WaitCombine(w1 + w2)`. ALL `Wait` and deadline calculations SHALL use saturating 64-bit integer arithmetic (`WaitDecorrelatedJitter` SHALL seed `prev_ms = max(base_ms, last_sleep_ms)` when `last_sleep_ms == 0` and clamp `hi = min(max_ms, saturating_mul(prev_ms, 3))` BEFORE sampling `rng` to prevent inverted bounds, `UInt64` wrap, and `max_ms` boundary clumping). WHEN a retryable failure carries a validated server `Retry-After` hint (delta-seconds or wall-clock `HTTP-date` converted once to monotonic delta `retry_after_ms`), THE runner SHALL apply `effective_delay_ms = max(policy_wait_ms, retry_after_ms)` if `retry_after_ms <= max_retry_after_ms` (default `30,000 ms`) and `abs_deadline_ns - now_ns >= effective_delay_ns + min_attempt_ns`, and SHALL otherwise fail fast immediately without sleeping or charging `RetryBudget`.
3. **RES-03 (Typed `RetryIf` Predicates & Infra-Only Breaker Classification):** THE library SHALL match retries against typed `Outcome::Fail(E)` variants (`RetryIfError[E]`, `RetryIfErrorMatch(pred)`), typed result predicates (`RetryIfResult(pred)`), and boolean combinators (`|`, `&`, `~`). `Outcome::Abort` and `CircuitOpen` SHALL be structurally un-retryable. `CircuitBreaker` failure accounting SHALL count only genuine upstream availability/infrastructure failures (e.g., `5xx`, connect/read timeouts, peer resets) and SHALL exclude caller `Outcome::Abort` cancellations and client/validation `4xx` errors to prevent cross-tenant circuit-breaker poisoning.
   - **RES-03-G.** For an unfinished, potentially sent request, a usable final H2 GOAWAY proves non-processing only above the last accepted stream ID. H3 proves it at or above the first rejected ID. Otherwise, including close without a usable boundary, surface `UncertainOutcome(operation_id)` unless explicitly `replay_safe` and eligible under every client guard. A key alone never authorizes uncertain replay. Known unprocessed requests still need reproducible bytes, RES-05 eligibility, remaining time and budget on a new connection. Never resend a completed response.
4. **RES-04 (`@secret`-Safe Lifecycle Hooks & Scalar `RetryState`):** THE library SHALL expose infallible, non-blocking `before`, `after`, and `before_sleep` hooks receiving a value-copied scalar `RetryState` (`64 B` `ParkSafe` pod: `attempt`, `flags`, `last_error_code`, monotonic timestamps, sleep durations, `policy_id`, `budget_id`). `RetryState` and built-in hooks SHALL NEVER hold `RequestArena` views/pointers (`INV-M5`, `P-M8`), raw request arguments, headers, or response payloads, and any hook logging SHALL obey producer-side zero-byte `@secret` omission (`R-LOG-11`).
5. **RES-05 (Replay-Safety vs Concurrent Hedging Gate — `SW208` / Runtime `SW406`):** WHEN a sequential `Retry` policy is attached to a `CanonicalOpIR` operation, `AppPlan.freeze()` SHALL verify `replay_safe == True` or an explicit `IdempotencyContract`; WHEN a concurrent `Hedge` policy is attached, `AppPlan.freeze()` SHALL require strict `replay_safe == True` (rejecting `IdempotencyContract`-only mutations to prevent concurrent duplicate-key `409` contention) and otherwise emit freeze diagnostic `SW208` (with `SW406` reserved for the `sweet-debugging` runtime retry detector).
   - **Contract-backed sequential retry.** Require an atomic claim covering the actual effect across every eligible destination. Reuse the same principal scope, operation, key and request fingerprint throughout the retry window. A header alone is insufficient. A local timeout does not cancel the upstream operation. The ledger must reject a duplicate execution while the claim is live, replay only an authorized completed result, and hold ambiguous effects for reconciliation. If the next attempt could outlive the retention window or reach an independent ledger, return a typed uncertain outcome without resending. See [GRD-05](../sweet-guard/requirements.md) and the [client contract](../sweet-http-client/requirements.md).
6. **RES-06 (Per-Port Monotonic Sliding `RetryBudget` — Anti-Retry-Storm):** THE library SHALL own the single lock-free core-local 2-bucket continuous sliding-window `RetryBudget` per `(origin_id | port_id)` (`10s` default monotonic window, clearing both buckets when `delta_buckets >= 2` after idle gaps, counting ONLY original `attempt == 1` dispatches in the request denominator, default `20%` ratio with conservative per-core floor `1` retry per `10s` window configurable `0..100`, counted across cores under RES-13, admitting iff `eff_retries < allowed`). Both retry attempts (`attempt >= 2`) and secondary `Hedge` legs SHALL draw once from this budget ONLY after deadline + `Retry-After` feasibility succeeds.
7. **RES-07 (Hardened Bulkhead, Windowed CRDT Circuit Breaker & Brownout-Safe Hedging):**
   - A future external breaker store must declare the unavailable-store policy per operation. Allowing traffic on lookup failure is fail-open for that decision. Breaker fallback cannot grant access, waive quota, clear an uncertain claim or override an unavailable authorization decision.
   - `Bulkhead(max_inflight, max_waiters)` SHALL enforce bounded core-local concurrency and an intrusive index-linked waiter queue (`0` heap allocations), unlinking timed-out or `Abort`ed waiters in O(1), skipping stale generations on permit handoff, and releasing permits exactly once across `Ok`/`Fail`/`Abort` (and ALWAYS before `Retry` backoff sleep).
   - `CircuitBreaker(Closed | Open | HalfOpen)` SHALL evaluate 2-bucket windowed failure rates (`min_reqs` + `failure_rate_bps` over `10s` default rather than consecutive-only streaks that miss 95% brownouts), track `half_open_inflight` separately from `half_open_successes` (up to `close_threshold`), jitter per-core `open_until_ns` cooldowns (`±10%`) to prevent N-core synchronized `HalfOpen` herds, and merge cross-core SPSC transitions via non-rebroadcasting monotonic CRDT timestamps (`open_until_ns` / `state_epoch_ns`) so stale updates cannot cause split-brain oscillation.
   - `Hedge(delay_ms)` SHALL launch at most 1 secondary attempt on a distinct connection ONLY when `replay_safe == True`, `RetryBudget` admits a token, `CircuitBreaker != Open`, `Bulkhead` has idle capacity (`0` queued waiters), and remaining deadline permits; shared TX request slabs SHALL stay refcounted in `Retiring_Quarantine` until both legs settle (`INV-M4`, `P-M11`), and the first valid completion SHALL immediately cancel the losing leg or pending hedge timer.
8. **RES-08 (Zero-Alloc `PendingSlot` Parking, Generation Guard & Shutdown Drain):** WHEN waiting between attempts or in a `Bulkhead` queue on a worker core, THE runner SHALL compact `ParkSafe` continuation state into an `SWPD`-tagged `256 B` `PendingSlot` (failing `AppPlan.freeze()` with `SW210` if `> 256 B` without `BudgetedPark`), reset `RequestArena` beforehand, wipe `@secret` regions via compiler-fenced volatile zeroization on release (`P-M12`), validate `(slot_id, expected_gen)` on every `TimerWheel` wake (`SW501`), and abort pending sleeps with `Outcome::Abort(ServerShutdown)` when `sweet-lifecycle` `DRAINING` cannot fit the backoff before `drain_deadline_ns`.
9. **RES-09 (Deterministic Monotonic Clock & PRNG):** ALL delays, jitter, 2-bucket sliding windows, and circuit-breaker cooldowns SHALL read injected monotonic `Clock` and `Random` traits (`TestClock`/`TestRandom` in tests), never ambient wall-clock or thread-global RNG state.
10. **RES-10 (Observability & AX Projection):** EVERY retry/circuit/bulkhead/hedge policy SHALL export bounded metrics (`sweet_resilience_*`), stamp `retry_count` + `retry_sleep_us` onto `WideEvent` (`WideEventSlot` handle carried across `PendingSlot` parks per `INV-W2`), and project its effective lowered pipeline and amplification bounds in `sweet inspect --json`.
11. **RES-11 (Canonical Resilience Composition Order & Dual Timeout Law):** `AppPlan.freeze()` SHALL lower resilience policies into one canonical execution order—`TotalDeadline -> Retry+Budget -> Hedge -> CircuitBreaker -> Bulkhead -> AttemptTimeout -> Operation`—so sleeping retries never hold `Bulkhead` permits and retries never bypass an `Open` `CircuitBreaker`; freeze-time validation SHALL reject inverted wrapper compositions or `attempt_timeout_ms >= total_deadline_ms` when `max_attempts > 1`.
12. **RES-12 (Nested Retry Amplification Guard):** Outbound resilience runners SHALL inherit the caller's remaining monotonic `abs_deadline_ns` and propagate `retry_depth: UInt8` across internal `CanonicalOpIR` calls, rejecting static nested retry products `effective_attempts > 4` at `AppPlan.freeze()` and surfacing amplification bounds in `sweet inspect --json`.

13. **RES-13 · Failover admission.** One layer owns attempts for each logical effect. A client, proxy or pool underneath cannot independently replay it. Charge hedges and retries against the inherited budget. Share a single reconnect probe per origin and worker with bounded waiters, jittered across workers. Allocate a fleet ceiling across replicas and cores, including rollout overlap, probes and idle pools. Repartition before scaling or reject excess acquisition.
    - After [lifecycle 8.13](../sweet-lifecycle/requirements.md), start at a configured minimum share. Raise by a bounded step per healthy window only when distinct on-time completions meet admitted demand, tail stays within budget and oldest wait does not grow. Hold or decrease on overload and shed lower priority first. Queue shrinkage through timeout is failure. A drill must distinguish a cold promoted primary from a ready one and show dispersed reconnects within the fleet cap.
14. **RES-14 · Outbound quotas.** Coordinate provider tokens globally or partition the provider ceiling across all active senders. Reject a plan that multiplies the full quota by replica count. Use explicit minimum, ceiling, additive step, multiplicative decrease factor, evaluation window and cooldown. On 429 reduce the rate, honor Retry-After, then spread attempts with bounded jitter. Increase only after a healthy window. Check expiry before spending a token and again before send. Expose rate, last throttle and cooldown without credentials.

## Architectural review

### Replay and hedging (RES-03-G, RES-05, RES-07, RES-13)

- **Identity** — Attempts share one logical effect and inherited deadline. A contract-backed retry preserves the scoped key and fingerprint across eligible destinations.
- **Authority** — Recheck replay eligibility at dispatch. H2 excludes IDs strictly above its final boundary, H3 at or above it. A contract alone permits no hedge. Recheck replay safety, idle capacity, breaker, budget and time before overlap.
- **Ownership** — One layer schedules attempts and accounts for losers. A destination accepting contract-backed retries must share the atomic claim covering the effect.
- **Lifetime** — A terminal outcome prevents new attempts. Cancel losers and retain their cleanup records until outstanding work settles. Local completion cannot erase remote deduplication evidence.
- **Evidence (hypothetical)** — An H2 stream equal to the final boundary is classified as unprocessed and an uncertain mutation executes twice.

### Delayed admission (RES-06, RES-08, RES-09, RES-14)

- **Identity** — A parked generation identifies one waiting execution. Provider quota spans all active senders across local retry windows.
- **Authority** — On wake check generation, cancellation and monotonic expiry before spending quota and check expiry again before sending. Respect throttle cooldown and Retry-After.
- **Ownership** — The worker owns compact parked state and local retry accounting. Senders share or partition the provider ceiling.
- **Lifetime** — Cancellation invalidates the waiter. Unlink queue references and fence delayed wakes before slot reuse. Preserve budget history until its accounting window expires.
- **Evidence (hypothetical)** — A cancelled waiter's timer fires after reuse and consumes a provider token for the replacement operation.
