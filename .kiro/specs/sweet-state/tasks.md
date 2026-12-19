# Implementation Plan: Sweet State (XState v5 + EffectTS Statechart Engine)

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) & [N1](../sweet-api-framework/native-migration.md) · implementation held.**

### Phase 0 — `.rodata` `MachineTable` Compiler & Static Analyzer
- [ ] **0.1 Define `MachineSpec` & `AppPlan.freeze()` lowering:** Flatten atomic/compound/parallel/final/history states (up to 64 states, depth `<= 8`) into `.rodata` `StateDescriptor` + `TransitionRow` with precomputed LCA `exit_mask`/`entry_mask`.
- [ ] **0.2 Static soundness checks:** Detect unreachable states (`SW304`), non-final sink deadlocks, unwired `R` capability ports (`SW101`), and `SW208` non-replay-safe retries at freeze time.
- [ ] **0.3 Offline AX export:** Implement `sweet inspect --machine <name> --format json|mermaid|scxml`.

### Phase 1 — Pure Bitmask Transition Kernel (`< 15 ns`, 0 Allocs)
- [ ] **1.1 Implement pure `step(active_mask, history_mask, ctx, event)`:** Leaf-to-root matching, pure guards, LCA exit/entry ordering, shallow/deep history snapshot & restore, `FixedEffectBatch[8]`, and `max_microsteps = 32` loop guard.
- [ ] **1.2 Falsifiers:** W3C SCXML conformance vector suite (compound, parallel, history, LCA order, eventless `always` microsteps, 0 heap allocations).

### Phase 2 — Reactor `StateActor`, Structured Cancellation & `FlightRecorder`
- [ ] **2.1 Core-local `StateActorSlot` & Effect Interpreter:** Wire `after(ms)` to core-local `TimerWheel`, `invoke(op)` to `CanonicalOpIR` + `PendingSlot`, and `state_epoch` stale-completion rejection.
- [ ] **2.2 `Outcome::Abort` propagation & Flight Recorder integration:** Record 16 B transitions into core-local `FlightRecorder` and verify automatic cancellation of all child timers/ops on state exit.
- [ ] **2.3 Internal Dogfooding Migration:** Validate that `sweet-http-client` (§13), `sweet-resilience` (§4), and `sweet-scheduler` (§4) FSMs express cleanly on `sweet-state` with zero performance regression.

### Phase 3 — Deterministic Replay & Durable `@durable` Workflows (V2)
- [ ] **3.1 Exhaustive `sweet simulate --machine` BFS explorer & event-log replay** with `TestClock`/`TestRandom`.
- [ ] **3.2 Optional `@durable` PostgreSQL snapshot + outbox adapter** (`WHERE version = $expected`) for crash-safe business workflows.
