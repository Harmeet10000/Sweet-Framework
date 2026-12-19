# Requirements: Sweet State (XState v5 + EffectTS Statechart & Workflow Engine)

**Status:** Normative design target; implementation is held by S1 and N1.
**Scope:** Deterministic, zero-allocation, compile-time-verified finite state machines, hierarchical statecharts, and typed actor/workflow execution used both internally by Sweet subsystems and directly by backend applications.
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md); [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Sweet Memory](../sweet-memory/design.md); [Sweet Scheduler](../sweet-scheduler/design.md); [Sweet Debugging](../sweet-debugging/requirements.md).
**Design-study anchors:** **XState v5** (David Khourshid — W3C SCXML-grounded hierarchical statecharts, parallel orthogonal regions, history states, guarded transitions, `entry`/`exit` actions, `invoke` actors, `after` delayed transitions, pure transition function, visual graph export) and **EffectTS** (typed `Outcome[A, E]` + explicit `R` capability requirements, structured concurrency / automatic cancellation on state exit, deterministic `TestClock`/`TestRandom`, and exhaustive compile-time verification).

---

## 1. Purpose, Scope, and Normative Language

Sweet State provides **one unified, deterministic statechart engine** across two tiers:
1. **Tier A — Zero-Alloc Hot-Path Protocol/Runtime FSMs (Internal & Embedded):** Flat or bounded hierarchical statecharts compiled to dense integer jump tables with `0` heap allocations and `< 15 ns` `[design]` transition latency (powering `sweet-http-client`, `sweet-http2`, `sweet-http3`, `sweet-logger`, `sweet-scheduler`, and `sweet-resilience`).
2. **Tier B — Application Domain Operations & Durable Workflows (User-Facing):** Explicit, inspectable business-logic statecharts (e.g., `OrderFulfillment`, `PaymentCheckout`, `UserOnboarding`, `SubscriptionLifecycle`) where every state, event, guard, side-effect (`R` port), timeout (`after`), failure (`Fail(E)`), and cancellation boundary is statically typed, lowered into `CanonicalOpIR`, and optionally persisted via event sourcing / snapshots.

`SHALL` states a requirement. `[design]` identifies a target, not a measured result.

---

## 2. Cockburn Use Cases

### UC-ST-01 — Executing a Pure, Deterministic Transition (`step`)
- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Sweet runtime subsystem or application domain handler
- **Scope:** `MachineSpec`, pure `transition(snapshot, event)` kernel, and effect interpreter
- **Preconditions:** Machine definition passed `AppPlan.freeze()` static reachability, determinism, interference-coloring, and capability checks; caller supplies a valid `Snapshot[S, C]` and typed `Event`.
- **Minimal Guarantees:** `transition(snapshot, event)` is 100% pure (zero I/O, zero clocks, zero allocations, zero side effects, zero `StateActor` handle access); illegal `(State, Event)` transitions are either rejected at compile time or explicitly routed to a typed `TransitionRejected` outcome; guards and `assign` reducers are pure, non-re-entrant, and side-effect-free.
- **Success End Condition:** Returns `(NextSnapshot, StepOutput)` where non-conflicting orthogonal transitions, exited state masks (leaf-to-LCA), transition actions, and entered state masks (LCA-to-leaf, including dynamic `History` restoration) are ordered strictly per W3C SCXML semantics with zero fixed-buffer overflow.
- **Main Success Scenario:**
  1. Kernel resolves active state(s) and evaluates outgoing transitions in declaration order from innermost leaf to root across all active orthogonal regions, preempting any candidate whose exit domain intersects an earlier selected transition's exit domain.
  2. First non-preempted transition per orthogonal region whose pure `guard(ctx, event)` returns `True` is selected.
  3. Kernel computes exact exited and entered state bitmasks relative to each transition's Lowest Common Ancestor (LCA), resolving `HistoryShallow`/`HistoryDeep` targets against `history_mask` (or `0` masks for `INTERNAL` transitions).
  4. Kernel updates `Context` via pure `assign` reducers and returns `(NextSnapshot, StepOutput)` carrying `exited_mask`, `entered_mask`, and matched `TransitionRow` indices so the interpreter cancels exited scopes, runs `exit` -> transition -> `entry` actions, and arms newly entered scopes in strict SCXML order.
- **Extensions:**
  - **2a.** No transition matches or all guards return `False`: state remains unchanged; returns `TransitionResult::NoOp` (or `Rejected` in strict mode) and emits zero side effects.
  - **3a.** `INTERNAL` transition (targetless, or a self-transition with `reenter = False`): `exited_mask = 0` and `entered_mask = 0`; executes transition `assign`/actions without cancelling active `invoke` operations, resetting `after` timers, or advancing `scope_epoch`. A transition to a different state still computes exit and entry masks from the LCA. The flag alone cannot suppress that change.
  - **4a.** Entering a `final` state: cancels all scopes in the completed region (or entire machine if root `final`), emits `Done(output)` to parent actor (if invoked), and marks region/machine terminal.

### UC-ST-02 — Structured Cancellation on State Exit (XState `invoke`/`after` + EffectTS Scoped Concurrency)
- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** `StateActor` runner on a worker core
- **Scope:** `StateActor`, statically colored `ScopeSlot`s, `PendingSlot`, `TimerWheel`, and invoked `CanonicalOpIR` child operations
- **Preconditions:** Machine enters one or more simultaneously active states (e.g., an outer compound SLA state plus an inner child state, or sibling `Parallel` regions) declaring `invoke`d operations and/or `after(ms)` timeout transitions.
- **Minimal Guarantees:** Exiting any state for *any* reason (timeout, user cancel, cross-region preemption, parent abort, server drain) **automatically cancels** every `invoke`d operation and stops every `after` timer owned by `exited_mask` while preserving un-exited ancestor and sibling-region scopes untouched; late completions from exited scopes fail 64-bit `scope_epoch` checks (`SW501`) and are never delivered.
- **Success End Condition:** Zero handle overwrites across nested/parallel scopes, zero false sibling cancellations, zero orphaned timers, zero leaked HTTP/DB requests, and zero stale-event state corruption.

### UC-ST-03 — Offline AX Graph Inspection, Model Checking & Deterministic Replay
- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Coding agent (`sweet inspect --machine`) or developer (`sweet replay` / `sweet simulate`)
- **Preconditions:** Machine is declared via `MachineSpec` and registered in `AppPlan`.
- **Minimal Guarantees:** Exporting the machine graph requires booting zero servers and making zero network calls; control-flow graph verification terminates deterministically without state-space explosion on unbounded `Context` fields; replaying a validated `(machine_digest, initial_snapshot, event_log, seed)` reproduces bit-identical state trajectories while redacting `@secret` fields in exported bundles.
- **Success End Condition:** Agent receives a complete JSON/Mermaid/SCXML-compatible statechart (states, events, guards, required `R` ports, scope-slot coloring, reachable final states, dead-state/conflict warnings) and explicit verification status (`VerifiedExhaustive` control-flow BFS vs. `VerifiedBounded` concrete context simulation).

---

## 3. EARS Requirements (`ST-01`..`ST-12`)

1. **ST-01 (Pure Sans-I/O Transition Kernel & Zero-Overflow Output):** `transition(state, ctx, event) -> (next_state, next_ctx, step_output)` SHALL be a pure function with zero I/O, zero locks, zero re-entrant `send()` access, and zero heap allocations (`< 15 ns` `[design]` for flat/bounded machines). Exited and entered state sets SHALL be represented as exact `UInt64` bitmasks (`exited_mask`, `entered_mask`) so exiting arbitrary deep/parallel state trees can never overflow a fixed effect array.
2. **ST-02 (XState v5 / W3C SCXML Statechart Semantics):** THE engine SHALL support:
   - Atomic, **Compound (Hierarchical)**, **Parallel (Orthogonal)**, and **Final** states (`<= 64` states per `MachineSpec`; larger workflows compose via hierarchical `invoke`d child `MachineSpec`s without widening the `UInt64` kernel),
   - **Multi-region orthogonal dispatch & conflict preemption** per W3C SCXML (non-conflicting transitions across parallel regions step together; intersecting `exit_domain_mask` transitions preempt deterministically in declaration order),
   - **External vs. Internal transitions** (`EXTERNAL` self-transitions exit/re-enter and reset timers/invokes; `INTERNAL` transitions preserve active scopes, timers, and `scope_epoch`),
   - **History states** (`shallow` and `deep`, bounded depth `<= 8`, dynamically resolved via `history_mask` with static default fallback),
   - Pure **Guards** (`guard(ctx, event) -> Bool`) and pure **Assign** context updates,
   - **Entry / Exit / Transition Actions** ordered strictly by W3C SCXML LCA rules,
   - **Delayed `after(ms)` transitions** backed by the core-local `TimerWheel`,
   - **`invoke`d Actors / Operations** routing `onDone(A)` and `onError(E)` back as typed events.
3. **ST-03 (EffectTS Typed Capabilities & Closed `Outcome`):** EVERY `invoke`d operation and side-effecting action SHALL declare its typed `Outcome[A, E]` and required capability ports `R` in `CanonicalOpIR`. `Outcome::Abort` (including `ServerShutdown` drain) SHALL immediately unwind active `exit` cleanup scopes and SHALL never be swallowed by `onError(E)`.
4. **ST-04 (Per-Scope 64-Bit Generation Isolation — No Sibling Clobber or Wraparound):** `AppPlan.freeze()` SHALL color the machine's state co-activity (interference) graph so no two simultaneously active states owning `after` or `invoke` share a `ScopeSlot` (`0 .. max_active_scopes - 1`, default `4`). Every state entry into slot `s` SHALL stamp `scopes[s].scope_epoch` from a monotonic 64-bit `actor_epoch: UInt64` (eliminating 32-bit wraparound); exiting that state SHALL zero `scopes[s].scope_epoch` without invalidating un-exited parent or sibling parallel scopes. Any `invoke` completion or `after` timer whose `(owner_state, scope_epoch)` fails active-mask + `UInt64` equality SHALL be discarded (`SW501`) and counted in `sweet_state_stale_events_total`.
5. **ST-05 (Compile-Time / Freeze-Time Static Analysis):** `AppPlan.freeze()` SHALL statically verify every registered `MachineSpec` and reject (or warn per strictness):
   - Unreachable states (`SW304`) and state count `> 64` (recommending child `MachineSpec` extraction),
   - Deadlock / sink non-final states with zero outgoing transitions,
   - Unguarded cross-region parallel exit conflicts on the same `Event`,
   - Co-active `after`/`invoke` scope count exceeding `max_active_scopes`,
   - Missing capability ports `R` in the provider graph (`SW101`) or unmapped public failures (`SW201`),
   - Unbounded event queue or nesting depth `> max_depth (8)`,
   - Automatic retries of non-replay-safe `invoke` targets without an applicable `IdempotencyContract` (`SW208`).
6. **ST-06 (Thread-Per-Core Affinity, Non-Re-Entrant Mailbox & Graceful Drain):** Active `StateActor` instances SHALL live in fixed owner-core `SlotPool`s (`INV-M8`, forensic tag `SWST`) with zero `RequestArena` retention while parked. Re-entrant `send()`/`raise()` during effect dispatch SHALL never recurse on the call stack; events enqueue into a bounded ring (`max_queued_events`, default `16`) with explicit `OverflowPolicy::Reject` (`Outcome::Fail(StateError::MailboxFull)`, counted in `sweet_state_mailbox_overflow_total`). Cross-core `send()` SHALL route via bounded SPSC core inboxes (`0` atomics on owner `step()`), and `sweet-lifecycle` shutdown SHALL drain active actors within deadline before aborting remaining scopes.
   - Apply M12 to mailboxes and cross-core rings. Publish depth and `*_oldest_age_ms`. P-S11 cancellation removes only the waiter and releases its permits once. Drained queues return to zero age within budget.
7. **ST-07 (Deterministic Event Replay & Zero-Payload `FlightRecorder`):** Given `(machine_digest, initial_snapshot, event_stream, TestClock, TestRandom)`, THE engine SHALL replay bit-identically (failing closed with `SW502` on `machine_digest` mismatch or corrupt records) and emit exact 16 B `FlightRecorder` records `(tsc_delta_ns: UInt32, event_tag: UInt16, machine_and_row: UInt16, next_active_mask: UInt64)` containing zero pointers and zero raw context/event payload bytes.
8. **ST-08 (Schema-Safe, Fenced `@durable` Workflow Persistence — V2 / PG Adapter):** Application workflows marked `@durable` SHALL pin explicit state bit IDs (`@state_id(0..63)`) and persist `(workflow_id, schema_version, machine_digest, version, lease_epoch, active_mask, history_mask, actor_epoch, canonical_ctx_bytes, outbox_effects)` atomically in PostgreSQL (`mojo-orm`) using canonical versioned serialization (never raw `memcpy` struct layouts), fenced worker leases (`WHERE version = $expected AND lease_epoch = $lease`), and deterministic outbox idempotency keys `BLAKE3(workflow_id || scope_slot || scope_epoch || invoke_op_id)`. Deploying a changed `machine_digest` with incompatible persisted states SHALL require an explicit pure `upcast(old_version, snapshot) -> new_snapshot` migrator or fail closed (`SW502`).
   - Persist a versioned checksum over the canonical header, state, context and ordered effect intents, excluding the checksum itself. Validate length, framing and checksum before decoding or upcasting. Corruption fails closed (`SW502`). Integrity against a malicious writer requires separately authenticated storage.
   - Commit scoped input event ID and digest with the fenced transition and outbox. Same input twice yields one transition and one set of effects. Same ID with different bytes is a conflict. Of two writers at one version only one can advance. Restore and replay the same suffix twice from independent copies and compare canonical state and effect keys without dispatching live effects.
   - A restore that changes live state must pass the same version and lease fence. Preserve the record of committed effects across restore. Restoring an earlier state cannot retract a delivered effect or authorize a duplicate. Any compensation requires a separate authorized transition and effect key.
9. **ST-09 (Dual Usage — Framework & User Code):** Sweet's internal FSMs (`sweet-http-client`, `sweet-http2`, `sweet-http3`, `sweet-logger`, `sweet-scheduler`, `sweet-resilience`) and user domain workflows SHALL use the exact same `MachineSpec` contract.
10. **ST-10 (Zero-Cost AX & Visual Export):** `sweet inspect --machine <name> --format json|mermaid|scxml` SHALL emit the full statechart graph, pinned state bit IDs, scope-slot assignments, required ports, failure modes, and derived verification obligations offline.
11. **ST-11 (Security — `@secret` Redaction, Durable Encryption & Handle Confinement):** `AppPlan.freeze()` SHALL generate a compile-time `redaction_bitmap` over `ContextStruct` and `EventUnion` so `@secret` fields are automatically scrubbed from `WideEvent` promotions, Admin UDS snapshots, `sweet inspect-state`, and `sweet bundle export`. Persisting `@secret` fields in a `@durable` `ContextStruct` SHALL fail freeze (`StateCompileError::UnprotectedDurableSecret`) unless marked `@ephemeral` or encrypted via an explicit `SecretBoxPort` AEAD envelope (with key-ID rotation metadata). External wire routes SHALL never accept raw internal `(core_id, slot_idx, gen)` handles, resolving actors solely via authenticated tenant/principal-scoped domain IDs.
12. **ST-12 (Two-Tier Model Checking — Bounded State-Space Honesty):** `sweet simulate --machine <name>` SHALL execute (a) **Tier 1 Exhaustive Control-Flow BFS** treating opaque guards as `{True, False}` branches over all reachable `(active_mask, history_mask)` configurations, and (b) **Tier 2 Bounded Concrete Simulation** over explicit finite generator domains (`max_visited_states`, `max_depth`, `--seed`), reporting `VerifiedExhaustive` vs. `VerifiedBounded` explicitly without hanging on unbounded `ContextStruct` fields.

## Architectural review

### Actor scopes (ST-03, ST-04, ST-06)

- **Identity** — The owner state and entry epoch identify one activation. Siblings retain their epochs on local exit.
- **Authority** — At delivery check active mask and scope epoch. Zero the exiting epoch and count stale completions.
- **Ownership** — The owner core holds actor slots and mailbox entries. Other cores send via bounded inboxes.
- **Lifetime** — Cancel exiting work. Drain or abort scopes before actor reuse and ensure late messages can only be discarded without dereferencing retired storage.
- **Evidence (hypothetical counterexample)** — After exit and re-entry, an old timer changes the new state instead of incrementing the stale counter.

### Durable workflows (ST-07, ST-08, V2)

- **Identity** — Workflow ID persists across claims. Digest and schema determine snapshot interpretation.
- **Authority** — Check compatibility on restore and fence each write by expected version and lease epoch.
- **Ownership** — PostgreSQL holds snapshot and outbox atomically. Workers own transient decoded state.
- **Lifetime** — Release decoded inputs after serialization and pending writes cease using them. Preserve committed effects for delayed delivery across worker loss.
- **Evidence (hypothetical counterexample)** — After takeover, a stale worker advances the persisted version with its previous lease.
