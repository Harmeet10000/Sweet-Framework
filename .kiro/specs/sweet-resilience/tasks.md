# Implementation Plan: Sweet Resilience (Tenacity + EffectTS `Schedule`)

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) & [N1](../sweet-api-framework/native-migration.md) · implementation held.**

### Phase 0 — Pure Sans-I/O Algebra (`Stop`, `Wait`, `RetryIf`)
- [ ] **0.1 Implement `RetryState` (64 B) & `Stop`/`Wait`/`RetryIf` value-type combinators:** `StopAfterAttempt`, `StopAfterDelay`, `StopAny`, `StopAll`, `WaitFixed`, `WaitRandom`, `WaitIncrementing`, `WaitExponential`, `WaitExponentialJitter`, `WaitDecorrelatedJitter`, `WaitChain`, `WaitCombine`, `RetryIfError`, `RetryIfResult`.
- [ ] **0.2 Enforce `Outcome::Abort` immunity & `SW208` freeze-time check:** At freeze, apply [RES-05](requirements.md). Reject sequential retry without either `replay_safe = True` or an `IdempotencyContract`. Reject every concurrent `Hedge` without `replay_safe = True` (runtime detector `SW406`). Include a contract-only mutation that passes the sequential gate and fails the hedge gate. Neither path may retry `Abort`.
- [ ] **0.3 Lost payment response.** Simulate a timeout before the first claim commits and a lost reply after commit. With the original key expect an in-progress conflict first, then an authorized replay and exactly one charge. Change the body and expect a mismatch. Route to an independent ledger or expire the retry window and expect no resend. Lose evidence of an external commit and expect `Indeterminate` even after lease expiry.

### Phase 1 — Budgets, Bulkheads, Circuit Breaker & Hedging
- [ ] **1.1 Core-local `RetryBudgetSlot` (64 B) & `CircuitBreakerSlot` (64 B):** Implement §4 FSM, 2-bucket approximate sliding window (20% / per-core floor `1`, `eff_retries < allowed`, nested product cap `<= 4`), `(epoch, probe_id)` probe binding, and SPSC cross-core absolute `open_until_ns` broadcast.
- [ ] **1.2 `Bulkhead` & `Hedge(delay_ms)`:** Bounded in-flight + waiter cap; distinct-connection hedging with single winner + loser cancellation.

### Phase 2 — Reactor Integration & Falsifiers
- [ ] **2.1 Async `PendingSlot` + `TimerWheel` runner:** Reset `RequestArena` before sleep; generation-checked wake; deadline-aware pre-sleep short-circuit.
- [ ] **2.2 Deterministic `TestClock`/`TestRandom` property suite:** Prove bit-identical replay across 10,000 seeds, 0 heap allocations on retry loop, zero `Abort` retries, and retry-storm containment under simulated 90% upstream brownout.
