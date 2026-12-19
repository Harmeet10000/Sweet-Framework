# Design: Sweet State (XState v5 + EffectTS Statechart & Workflow Engine)

[Architectural review](requirements.md#architectural-review)

**Status:** Normative architecture target; implementation is held by S1 and N1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`.
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md), [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md), [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Sweet Memory](../sweet-memory/design.md), [Sweet Debugging](../sweet-debugging/design.md), and [requirements](requirements.md).

---

## 1. Philosophy: XState v5's Visual Statecharts × EffectTS's Typed Effect System

XState v5 nailed **explicit statecharts** (hierarchical states, parallel regions, history, LCA entry/exit, `invoke`, `after`, visual inspection), but JavaScript/TypeScript cannot guarantee zero-allocation execution, memory-safe cancellation, or compile-time capability checking. EffectTS nailed **typed `Outcome[A, E]` + `R` capabilities + structured concurrency + deterministic `TestClock`**, but lacks first-class hierarchical statechart topology and visual graph semantics.

**Sweet State fuses both into one Mojo-native, `.rodata`-compiled statechart engine:**

```text
  MachineSpec[StateEnum, EventUnion, ContextStruct, PortsR]
         │
         ▼  AppPlan.freeze() (Compile / Startup Static Analyzer)
  ┌──────────────────────────────────────────────────────────────────────┐
  │ 1. Assign runtime bit IDs 0..63 in topological DFS pre-order + LUT   │
  │ 2. Color state co-activity graph -> dense ScopeSlot[0..K-1] indices  │
  │ 3. Precompute LCA exit_domain_mask / entry_mask + redaction_bitmap   │
  │ 4. Verify reachability, parallel conflicts, SW101/SW201/SW208, R     │
  │ 5. Emit AX JSON / Mermaid / SCXML graph + full-table machine_digest  │
  └──────────────────────────────────────────────────────────────────────┘
         │
         ▼  Runtime (Owner Worker Core — 0 allocs, 0 atomics, < 15 ns [design] step)
  Pure Kernel: step(ActiveMask, HistorySlots, Context, Event)
         │       -> TentativeSnapshot(NextActive, NextHistorySlots, NextContext, StepOutput)
         │          where StepOutput = (exited_mask: UInt64, entered_mask: UInt64,
         │                              matched_rows: Array[UInt16, 8])
         ▼
  Stage-Then-Commit Effect Interpreter (Owner-Core Reactor + TimerWheel + Ports)
         ├── RunExitActions(exited leaf->LCA, MSB->LSB) # runs BEFORE scope cancel per SCXML
         ├── CancelExitedScopes(exited_mask)            # O(popcnt) ScopeSlot cancel
         ├── StageFallibleScopes(entered_mask, ++epoch) # reserve TimerWheel + PendingSlot
         ├── CommitSnapshot + RunEntryActions(LCA->leaf, LSB->MSB) # unwind on stage fail/Abort
         └── EmitFlightRecord(16 B, 0 payload/secrets)  # causally linked to WideEvent
```

---

## 2. Exact Binary & Cache-Line Struct Layouts

### 2.1 `.rodata` Compiled `MachineTable` (0 Heap Bytes Per Instance)
At `AppPlan.freeze()`, every hierarchical/parallel `MachineSpec` (`<= 64` states per machine; larger workflows compose via hierarchical `invoke`d child `MachineSpec`s so every machine retains single-register `UInt64` speed) assigns runtime bit positions `0..63` strictly in **topological depth-first pre-order** (root = `0`, ancestor `<` descendant, preserving left-to-right document order — proving LSB-to-MSB `entered_mask` = LCA-to-leaf entry order and MSB-to-LSB `exited_mask` = leaf-to-LCA exit order, while mapping durable `@state_id`s via a 64-byte `.rodata` permutation LUT on PG load/save), and compiles into immutable `.rodata` tables keyed by a 64-bit `machine_digest` hashing the **entire** `MachineTable` (states, transitions, guards, targets, `after_ms`, flags):

- **`StateDescriptor` (`32 B` exact — 2 per `64 B` cache line, 0 padding holes):**
  - `descendants_mask: UInt64` (`8 B`, offset `0`): strict descendants bitmask (`0` for atomic states); used for O(1) `History` snapshots and subtree containment.
  - `default_entry_mask: UInt64` (`8 B`, offset `8`): transitively closed bitmask entered when targeting this state directly (includes `self` plus recursive `initial_child` across compound/parallel subtrees).
  - `after_ms: UInt32` (`4 B`, offset `16`): delay duration in ms (paired with `HAS_AFTER` bit in `kind_and_flags` so `after(0)` is distinct from "no timer").
  - `invoke_op_id: UInt32` (`4 B`, offset `20`): `0` if none; index into `CanonicalOpIR` operation or child-machine table.
  - `entry_action_idx: UInt16` (`2 B`, offset `24`) and `exit_action_idx: UInt16` (`2 B`, offset `26`).
  - `state_id: UInt8` (`1 B`, offset `28`), `parent_id: UInt8` (`1 B`, offset `29`, `0xFF` = root), `kind_and_flags: UInt8` (`1 B`, offset `30`: low 4b `Atomic | Compound | Parallel | Final | HistoryShallow | HistoryDeep`, bit 4 `HAS_AFTER`, bits 5..7 `history_slot_idx`), `scope_slot: UInt8` (`1 B`, offset `31`: `0 .. max_active_scopes - 1` assigned via static interference-graph coloring, `0xFF` if state owns neither `HAS_AFTER` nor `invoke`).
- **`TransitionRow` (`32 B` exact — 2 per `64 B` cache line, 0 padding holes, immutable in `.rodata`):**
  - `exit_domain_mask: UInt64` (`8 B`, offset `0`): precomputed `descendants_mask` of the transition's LCA (`0` when `TransitionFlags.INTERNAL` is set). At runtime, `actual_exit_mask = active_mask & row.exit_domain_mask` in 1 instruction.
  - `entry_mask: UInt64` (`8 B`, offset `8`): immutable `.rodata` bitmask from LCA down to `target_state`'s `default_entry_mask` (`0` for `INTERNAL`; when `IS_HISTORY_*` is set, the runtime OR-combines `row.entry_mask` with resolved `HistorySlot[h]` bits in a register — never mutating `.rodata`).
  - `guard_idx: UInt16` (`2 B`, offset `16`), `action_idx: UInt16` (`2 B`, offset `18`), `flags: UInt16` (`2 B`, offset `20`: `INTERNAL | EVENTLESS_ALWAYS | IS_HISTORY_SHALLOW | IS_HISTORY_DEEP | RAISES_EVENT | IS_AFTER_TIMEOUT`).
  - `raised_event_tag: UInt8` (`1 B`, offset `22`), `from_state: UInt8` (`1 B`, offset `23`), `event_tag: UInt16` (`2 B`, offset `24`), `target_state: UInt8` (`1 B`, offset `26`), `lca_state: UInt8` (`1 B`, offset `27`), `priority_order: UInt16` (`2 B`, offset `28`: deterministic SCXML document order), `_reserved: UInt16` (`2 B`, offset `30`).
- **`HistoryDescriptor` (`.rodata` side table, `16 B` per history pseudo-state):** `(direct_children_mask: UInt64, fallback_entry_mask: UInt64)` for O(1) shallow/deep restoration without bloating `StateDescriptor`.
- **`RedactionMetadata` (`.rodata`):** compile-time `context_redaction_bitmap` and `event_redaction_bitmap` identifying `@secret` fields for zero-reflection scrubbing.

### 2.2 Per-Instance `StateActorSlot[Context, K=4]` (Cache-Split Hot Kernel + Colored `ScopeSlot`s)

Two states interfere iff one is an ancestor of the other or they belong to distinct orthogonal regions of a common `Parallel` ancestor. `AppPlan.freeze()` colors this interference graph into `K <= max_active_scopes` (default `4`, compile-time configurable up to `8`) `ScopeSlot`s so nested parent SLA timers + child retries + parallel region `invoke`s **never overwrite one another** and **never allocate**:

| Region / Field | Offset | Size | Purpose |
|---|---:|---:|---|
| **Cache Line 0 — Hot Pure Kernel & Identity (`64 B` exact)** | | | Touched on every pure transition; `0` cache misses into effect handles when no timers/ops arm |
| `forensic_tag: UInt32` | `0` | `4 B` | `"SWST"` ASCII tag (`sweet-debugging` §5.1 core-dump forensics) |
| `gen: UInt32` | `4` | `4 B` | Generational handle for owner-core `SlotPool` (`INV-M8`) |
| `core_id: UInt8` | `8` | `1 B` | Owner reactor core ID (enforces SPSC routing for cross-core `send()`) |
| `active_scope_mask: UInt8` | `9` | `1 B` | Bitmask of currently armed `ScopeSlot`s (`0..K-1`) for O(popcnt) cancel/drain |
| `machine_id: UInt16` | `10` | `2 B` | Index into `.rodata` `MachineTable` |
| `flags: UInt16` | `12` | `2 B` | `FINAL \| DURABLE \| STRICT \| TRACE \| IN_DISPATCH \| ABORTED \| DRAINING` |
| `event_q_head / tail: UInt8 × 2` | `14` | `2 B` | Bounded non-re-entrant mailbox indices (`max_queued_events = 16`) |
| `active_mask: UInt64` | `16` | `8 B` | Active state hierarchy + parallel regions in **1 register** |
| `pending_completion_mask: UInt32` + `history_count: UInt32` | `24` | `8 B` | Non-rejectable internal `ScopeSlot` completion bitmask (`PendingInvokeDone \| PendingAfterFired`) + active `HistorySlot` count (`H <= 8`) |
| `actor_epoch: UInt64` | `32` | `8 B` | Monotonic 64-bit counter (never wraps: 584 yrs at 1 ns/step) |
| `durable_version: UInt64` | `40` | `8 B` | Optimistic-locking `version` for `@durable` PG persistence |
| `fr_last_seq: UInt64` | `48` | `8 B` | Last `FlightRecorder` sequence stamped for `WideEvent` causal linking |
| `machine_digest: UInt64` | `56` | `8 B` | Pinned full-`MachineTable` `.rodata` digest (`SW502` fail-closed replay/migration check) |
| **Cache Lines 1..2 — `scopes: Array[ScopeSlot, K]` (`4 × 32 B = 128 B`)** | `64` | `128 B` | Each `ScopeSlot` = `(scope_epoch: UInt64, entry_deadline_ns: UInt64, timer_handle: UInt64, invoke_and_completion: UInt64)` — includes dedicated coalescable completion slot immune to 16-slot external `send()` mailbox full |
| **Cache Line 3 — `history_slots: Array[UInt64, 8]` (`8 × 8 B = 64 B`)** | `192` | `64 B` | Per-compound `HistorySlot[0..H-1]` masks (eliminating nested-compound history overwrites) |
| **Inline Bounded Mailbox + `ContextStruct`** | `256` | Fixed | Ring of `max_queued_events` (external `send()` only) + inline user `ContextStruct` (`0` pointer indirection) |

### 2.3 Zero-Overflow `StepOutput` (`32 B` — Replaces Overflow-Prone `FixedEffectBatch[8]`)
Instead of pushing per-state `CancelScope` / `ExitAction` / `EntryAction` / `ArmTimer` / `InvokeOp` items into a fixed 8-element buffer that overflows when exiting deep parallel trees, `step()` returns bitmasks directly:
- `exited_mask: UInt64` (`8 B`): exact set of exited states (encodes up to 64 `exit` actions + 64 scope cancellations in MSB-to-LSB leaf-to-root pre-order bit order).
- `entered_mask: UInt64` (`8 B`): exact set of entered states (encodes up to 64 `entry` actions + 64 `after`/`invoke` scope arms in LSB-to-MSB root-to-leaf pre-order bit order).
- `matched_rows: Array[UInt16, 8]` (`16 B`): winning `TransitionRow` indices across up to 8 orthogonal parallel regions (`0xFFFF` = unused).
Overflow of state exit/entry effects is **structurally impossible**.

---

## 3. W3C SCXML Execution, Conflict Preemption & Re-Entrancy Semantics

1. **Multi-Region Event Dispatch & Conflict Preemption:**
   - Iterate active atomic leaf states in `active_mask`; within each leaf, walk ancestor chain leaf-to-root looking up `(state_id, event_tag)` in `.rodata` `TransitionRow`s and evaluating pure `guard(ctx, event) -> Bool`.
   - First passing transition for a leaf becomes that region's candidate with `cand_exit = active_mask & row.exit_domain_mask`.
   - Sort candidate transitions strictly by **`priority_order`** (SCXML document order, never raw leaf bit-ID scan order) and accumulate `exited_mask |= cand_exit`. Any later candidate whose `cand_exit` intersects `exited_mask` (`(cand_exit & exited_mask) != 0`) is **preempted** per W3C SCXML; non-conflicting orthogonal transitions execute together in the same macrostep.
   - For `TransitionFlags.INTERNAL` transitions (`S -> S` internal or targetless actions), `exit_domain_mask = 0` and `entry_mask = 0`: active child states, `after` timers, `invoke` handles, and `scope_epoch`s remain completely undisturbed. External self-transitions (`target = S`) set `exit_domain_mask` to include `S` + descendants, cleanly cancelling and re-arming `S`'s scope.
2. **Per-Compound `HistorySlot` Resolution (O(1) Branchless Fallback & Parallel Restore):**
   - **On Microstep Exit:** For any exited compound/parallel state $C$ owning `history_slot_idx = h`, update `history_slots[h] = active_mask & C.descendants_mask`.
   - **On Entry to `HistoryDeep(P, h)`:** Let `saved = history_slots[h] & P.descendants_mask`; effective entry bits OR-combine `saved` if `saved != 0`, else `H.fallback_entry_mask`.
   - **On Entry to `HistoryShallow(P, h)`:** Let `child_bits = history_slots[h] & H.direct_children_mask`; if `child_bits != 0`, OR-combine `StateDescriptor[c].default_entry_mask` across **every** set bit `c` in `child_bits` (preserving all active direct children of a parallel region rather than dropping all but lowest-ID), else `H.fallback_entry_mask`.
3. **Stage-Then-Commit Effect Protocol & Per-Scope 64-Bit Generation Isolation:**
   - `step()` produces a tentative `NextSnapshot` without publishing it. Per W3C SCXML, the interpreter runs **exit actions BEFORE cancelling exited `ScopeSlot`s**, stages fallible `after`/`invoke` reservations for `entered_mask`, and **commits `NextSnapshot` atomically only after staging succeeds** (unwinding staged resources and transitioning to a documented fault/abort terminal state on staging failure or `Outcome::Abort`).
   - For every bit $S \in \text{exited\_mask}$ with `scope_slot = s != 0xFF`: cancel `scopes[s].timer_handle` and `scopes[s].invoke_handle`, clear bit `s` in `active_scope_mask`, and set `scopes[s].scope_epoch = 0`.
   - For every bit $S \in \text{entered\_mask}$ with `scope_slot = s != 0xFF`: set `scopes[s].scope_epoch = ++actor_epoch`, record `entry_deadline_ns`, mark bit `s` in `active_scope_mask`, and arm `TimerWheel` / `PendingSlot` carrying token `(actor_slot, gen, scope_slot = s, owner_state = S, token_epoch = scopes[s].scope_epoch)`.
   - **Completion Gate:** An incoming timer/op completion is accepted iff `slot.gen == gen`, `(slot.active_mask & (1ULL << S)) != 0`, and `slot.scopes[s].scope_epoch == token_epoch`; otherwise it is dropped in O(1) (`SW501`, `sweet_state_stale_events_total++`).
4. **Non-Re-Entrant Run-to-Completion (RTC) & Thread-Per-Core Affinity:**
   - Pure guards and `assign` reducers receive `(read Context, read Event)` and have no access to `StateActor` handles.
   - While the interpreter executes actions/arms scopes, `flags |= IN_DISPATCH`. Synchronous `raise()` or external `send()` calls never recurse on the C stack; they append to the bounded inline mailbox (`max_queued_events = 16`; full ring returns `Outcome::Fail(StateError::MailboxFull)` and increments `sweet_state_mailbox_overflow_total`).
   - Eventless `always` transitions and queued internal events drain iteratively under `max_microsteps = 32` (`StateError::MicrostepLimitExceeded` on cycle).
   - Cross-core `send()` inspects `handle.core_id`: if `caller_core != owner_core`, the event is forwarded via Sweet's lock-free SPSC cross-core inbox so `StateActorSlot` keeps **zero atomic instructions** on its hot path. On `sweet-lifecycle` shutdown (`DRAINING`), new non-durable spawns reject cleanly and remaining in-flight scopes receive `Outcome::Abort(ServerShutdown)` at drain deadline.

---

## 4. EffectTS Integration, Security & Durable Workflow Evolution

### 4.1 Typed `invoke`, `Outcome[A, E]` & `FlightRecorder` Privacy
- **`invoke`d Operations & Child Machines:** A state declares `invoke(op = StripeChargeOp, on_done = Event.Charged, on_error = Event.ChargeFailed)`.
  - `AppPlan.freeze()` lifts `StripeChargeOp`'s required ports `R` and unmapped errors into the parent `MachineSpec` (`SW101` / `SW201` on missing wiring) and enforces `SW208` if a retry transition loops into a non-replay-safe `invoke` without an `IdempotencyContract`.
  - `Outcome::Ok(A)` -> `on_done(A)`; `Outcome::Fail(E)` -> `on_error(E)`; `Outcome::Abort` immediately aborts the actor and runs active `exit` cleanup scopes (never swallowed by `on_error`).
- **Zero-Secret `FlightRecorder` & Snapshot Redaction:**
  - Every committed transition writes the exact `sweet-debugging` §3.3 16 B record `(tsc_delta_ns: UInt32, event_tag: UInt16, machine_and_row: UInt16, next_active_mask: UInt64)`—zero pointers, zero `Context` bytes, zero `Event` payloads.
  - Admin UDS dumps (`sweet dump --live`), `sweet inspect-state`, `WideEvent` promotions, and `sweet bundle export` apply `.rodata` `RedactionMetadata` before copying bytes so `@secret` fields are replaced with redaction markers.
  - External HTTP/WS/webhook endpoints never accept raw `(core_id, slot_idx, gen)` handles; external lookup resolves opaque domain workflow IDs scoped to authenticated `tenant_id`/`principal_id`.

### 4.2 Schema-Safe, Fenced `@durable` Workflows (V2 PG Outbox)
Persisting raw struct bytes or unpinned enum ordinals corrupts live workflows on the very next deploy. `@durable` workflows enforce four production invariants:
1. **Pinned Durable `@state_id` Permutation LUT & Full-Table Digest:** States in a `@durable` `MachineSpec` carry explicit `@state_id(0..63)` indices mapped to/from topological pre-order runtime bit positions via a 64-byte `.rodata` permutation LUT on PG load/save. `AppPlan.freeze()` computes `machine_digest = BLAKE3(full_rodata_machine_table || state_id_lut || canonical_context_schema)` covering all states, transitions, guards, targets, `after_ms`, and flags. Removing/renumbering a state or changing topology/`ContextStruct` incompatibly without registering a pure `upcast(from_schema_version, old_snapshot) -> new_snapshot` migrator fails `sweet diff` / runtime hydration closed (`SW502`).
2. **Canonical Versioned `ctx_bytes` & `@secret` Protection:** `ContextStruct` serializes via Sweet's versioned deterministic wire codec (never raw `memcpy`). `@secret` fields in a `@durable` `ContextStruct` fail `AppPlan.freeze()` (`UnprotectedDurableSecret`) unless marked `@ephemeral` or sealed via an explicit `SecretBoxPort` AEAD envelope carrying key-rotation `kid`.
3. **Fenced Optimistic Concurrency & Epoch-Preserving Hydration:** The interpreter commits `(workflow_id, schema_version, machine_digest, version = $expected + 1, lease_epoch, durable_active_mask, durable_history_slots, actor_epoch, saved_scope_epochs_and_deadlines, canonical_ctx_bytes)` and outbox jobs in **one PostgreSQL transaction** guarded by `WHERE workflow_id = $id AND version = $expected AND lease_epoch = $lease`, preventing split-brain dual execution across worker failovers. Hydration restores per-slot `(scope_epoch, entry_deadline_ns)` **without** incrementing `scope_epoch`, ensuring deterministic outbox idempotency keys stay stable across restarts.
4. **Deterministic Outbox Idempotency:** Every durable `invoke` job derives `idempotency_key = BLAKE3(workflow_id || scope_slot || scope_epoch || invoke_op_id)` forwarded to external `CanonicalOpIR` ports, guaranteeing at-most-once side effects even if a worker crashes between external execution and PG acknowledgment.

---

## 5. Two-Tier Model Checking, Production Defaults & Chosen-Ones Fast Paths

- **Two-Tier `sweet simulate --machine <name>` (Defeating State-Space Explosion):**
  1. **Tier 1 — Exhaustive Control-Flow BFS (`VerifiedExhaustive`):** Evaluates opaque `guard_idx` predicates non-deterministically as `{True, False}` over `(active_mask, history_mask)` transitions. Proves reachability, absence of non-final sink deadlocks, parallel conflict freedom, and `max_active_scopes` bounds in milliseconds regardless of `ContextStruct` cardinality.
  2. **Tier 2 — Bounded Concrete Simulation (`VerifiedBounded(visited, max_depth, seed)`):** Executes concrete `guard` + `assign` + user `invariant(active_mask, ctx) -> Bool` over explicit finite input domains (`SimulationBounds`: `max_visited_states = 100_000`, `max_depth = 64`, deterministic `TestClock`/`TestRandom` `--seed`), never claiming unbounded proof over infinite `ContextStruct` types.
- **Defaults:** `max_states_per_machine = 64` (compose larger workflows via `invoke`d child machines), `max_hierarchy_depth = 8`, `max_active_scopes = 4` (configurable `<= 8`), `max_orthogonal_regions = 8`, `max_microsteps = 32`, `max_queued_events = 16`.
- **Metrics (`sweet_state_*`):** `transitions_total{machine_id, from, to, event}`, `rejected_events_total{machine_id, event}`, `stale_events_total{machine_id}`, `mailbox_overflow_total{machine_id}`, `microstep_overflow_total{machine_id}`, `schema_mismatch_total{machine_id}`, `active_actors{machine_id}`.
- **Chosen-Ones — Bitmasks *Are* the Effect Batch (`UInt64` Active + Exited + Entered Masks):** Traditional XState runtimes walk JS object trees and allocate temporary arrays of state-node strings and action closures on every transition (`~2–10 µs`), while naive fixed effect arrays overflow on deep parallel exits. By compiling state hierarchies into `UInt64` bitmasks in `.rodata` and returning `(exited_mask, entered_mask)` directly from `step()`, Sweet State encodes up to **64 cancellations, 64 exits, and 64 entries in 16 bytes with zero overflow and ~10–15 ns latency**—powering HTTP/2 stream FSMs and durable checkout workflows with one engine.
- **Chosen-Ones — Static Interference-Graph Coloring for `ScopeSlot`s:** Instead of dynamic hash maps of active timers/invokes or a single handle that breaks on parent+child timeouts, `AppPlan.freeze()` graph-colors co-active states into `K = 4` inline `ScopeSlot`s with 64-bit `scope_epoch`s and dedicated non-rejectable internal completion slots—giving O(1) nested/parallel cancellation with zero false sibling invalidations, zero mailbox-full deadlocks, and zero heap allocations. (S1-held intrinsics such as bit-scan trailing-zero helpers map to admitted Mojo 1.3 primitives once S1 clears.)

## Protected cached projections

A statechart may coordinate a refresh or cancellation. [Sweet Cache](../sweet-cache/requirements.md)
owns storage policy, coalescing, expiration and eviction. [AUTH-19](../sweet-auth/design.md#88-protected-artifact-release-auth-19)
decides whether each caller may see the result. Eviction cannot remove a durable
workflow checkpoint or an effect claim. A late refresh after a state exit must
pass the cache generation check before publication.
