# Design Document: Sweet Scheduler

[Architectural review](requirements.md#architectural-review)

**Recorded SP-2 decision.** Under [S1](../sweet-api-framework/mojo-stability.md),
parse cron once at startup into normalized bitsets and reject invalid expressions before admission.
This selects the documented baseline for design. Compile-time alternatives and
their criteria below are conditional on later admission. No spike has passed.

## Overview

### Purpose and Scope

Sweet Scheduler provides the framework's periodic/deferred-time substrate: a per-core hashed timing wheel (Varghese–Lauck / Kafka shape) shared by every deferred-time consumer (cron dispatch, task-retry parking, connection timeouts, SSE keep-alives, rate-limiter refills), comptime cron materialization with Vixie numbering and UTC default, a misfire policy enum with bounded boot catch-up, `max_instances = 1` herd protection, and a code-defined MemoryJobStore. The wheel is core-local by the memory law (no locks, no cross-core state); cross-core work moves through the sweet-tasks broker as durable tasks.

The wheel is deliberately a separate spec from consumers: its correctness is load-bearing for the whole runtime (R6 X4 — "a wheel bug or a blocking job handler stalls cron, retries, timeouts, SSE keep-alives on that core"), so it is property-tested library code with a stall-detection metric, and risky handlers default to durable-task dispatch instead of inline execution.

### Key Design Principles

1. **O(1) churn beats O(log n) simplicity at sweet's scale.** Kafka's production proof: "A timing wheel has O(1) cost for insert/delete … whereas priority queue based timers … have O(log n) insert/delete cost"; overflow wheels are created on demand (R6 §B.1 finding 1)
2. **Core-local, shared-nothing.** One wheel per core; cross-core dispatch via owned transfer through the broker (R2 INV-M3). Kafka's thread-safety caveat ("no add calls while advanceClock is executing") is satisfied free by thread-per-core ownership
3. **Wall clock for cron, monotonic for waits.** Never extrapolate intervals across DST boundaries; recompute `next_fire` after each run (R6 §B.1 finding 2)
4. **Misfires are policy, not accidents.** Quartz's vocabulary (`FIRE_NOW / DO_NOTHING / coalesce`), apscheduler's knobs (`misfire_grace_time`, `coalesce`, `max_instances`), semantics mirrored exactly
5. **Multi-node honesty.** V1 is single-node by default; shared-PostgreSQL deployments get exactly-one-firing cron leadership via a single PostgreSQL advisory lock (Requirement 11 **Amended:** stress-test D5 / owner-ratified 2026-11-28), and the V2 lease model quotes ShedLock's own failure modes as documentation. Full lease infrastructure (fencing tokens, dynamic re-election) stays V2
6. **Measured substrate.** Wheel-vs-heap is decided by E1 measurement, and every consumer sits behind the same library
7. **Fluent/comptime duality.** Runtime registration and static literals produce the same bitset format; the constructor-swap invariant holds for every comptime-gated component (SP-2): the spike outcome swaps the constructor only — user code does not change between the comptime and fallback outcomes **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28

### Target Performance Characteristics

- Timer insert: **O(1)** per level; stop-timer **O(1)**; insert across levels O(m), m = wheel levels
- Tick: **1 ms** default (deadline fuzziness bound = tick size)
- Wheel size: **2048 buckets**; overflow resolution multiplies by wheel size per level
- Comptime cron parse: **≈ 0 boot cost** for literals [design]; measured in SP-2 regardless
- Wheel-vs-heap: **≥ 2× insert win on churn-heavy mixes** [est. hypothesis — E1 measures; heap remains the fallback for exact-deadline pops]

## Architecture

### System Architecture Diagram

```mermaid
graph TB
    subgraph "Per Core (Shared-Nothing)"
        TW[TimerWheel<br/>tick 1ms · 2048 buckets · 4 pre-reserved levels]
        JS[JobSlotPool<br/>Singleton-sharded or PerCore · 128B slots]
        CRON[TriggerSpecs + TriggerNodePool<br/>Cron / Interval / Calendar / Date / And / Or]
        CMD[SPSC SchedulerCmd Ring<br/>cross-core add/pause/remove]
    end
    subgraph "Consumers (same-core)"
        CD[Scheduled job dispatch]
        RP[Task-retry parking<br/>sweet-tasks]
        CT[Connection timeouts<br/>reactor]
        SK[SSE keep-alives]
        SA[Statechart after timers<br/>sweet-state]
        RL[Rate-limiter refills]
    end
    subgraph "Cluster & Durable Boundary"
        LC[LeadershipCell<br/>pinned PG session + freshness TTL]
        BRK[Broker enqueue<br/>sweet-tasks Intent_Ring / PG]
    end
    subgraph "Observability"
        MET[fires / misfires{policy} / overrun<br/>wheel_depth / catch-up / stall]
    end

    CMD --> JS
    JS --> TW
    CRON --> JS
    LC -.->|relaxed TTL read| CD
    TW --> CD
    TW --> RP
    TW --> CT
    TW --> SK
    TW --> SA
    TW --> RL
    CD --> BRK
    TW --> MET
```

### Dispatch Flow

```mermaid
sequenceDiagram
    participant W as TimerWheel (owning core)
    participant J as JobSlot (Active)
    participant L as LeadershipCell
    participant B as Broker (sweet-tasks)

    W->>W: advance(now_ms, max_callbacks) — bump node.gen BEFORE dispatch
    W->>J: WheelDue(now)
    J->>L: check Singleton leadership (mono_now < verified_until)
    alt !is_leader (standby)
        J->>W: suppress dispatch; re-arm next_fire(after = now)
    else is_leader && in_flight >= max_instances
        J->>J: overrun_total += 1; apply Skip or latch PENDING_MISFIRE
        J->>W: re-arm next_fire(after = now)
    else is_leader && in_flight < max_instances (Inline)
        J->>J: in_flight += 1 (explicit Mojo try/finally across Ok|Fail|Abort; never implicit-drop RAII)
        J->>W: re-arm next_fire; invoke handler with deadline token
    else is_leader && in_flight < max_instances (Enqueue)
        J->>B: try_enqueue durable task (occurrence key)
        B-->>J: Ok -> in_flight += 1; re-arm next_fire
    end
    Note over W,J: civil triggers: recompute next_fire from max(wall_now, last_scheduled_ms)
```

## Components and Interfaces

### Timer Wheel

```mojo
struct TimerWheel:                     # 4-level flat hashed wheel, Varghese-Lauck / Kafka shape
    var tick_ms: UInt32                # default 1
    var active_levels: UInt8           # bitmask over MAX_WHEEL_LEVELS = 4 (span 2^44 ms ≈ 557.8 yr)
    var levels: Array[WheelLevel, 4] # 2048 bucket heads + SIMD[UInt64, 32] bitmap per level
    var nodes: SlotPool[TimerNode]     # pre-allocated 32 B intrusive nodes + emergency quota
    var cursor_ms: UInt64              # monotonic ms, rounded to tick (monotonically non-decreasing)

    def add_timer(
        mut self,
        deadline_ms: UInt64,
        kind: TimerKind,
        owner_handle: UInt64,
        priority: TimerPriority = TimerPriority.Normal,
    ) -> Outcome[TimerHandle, TimerError]
    def rearm_timer(mut self, handle: TimerHandle, new_deadline_ms: UInt64) -> Outcome[TimerHandle, TimerError]
    def stop_timer(mut self, handle: TimerHandle) -> Outcome[Bool, TimerError]
    def advance(mut self, now_ms: UInt64, max_callbacks: UInt32 = 4096) -> UInt32
        # pops due buckets up to max_callbacks; returns fired count; feeds stall detection
```

Core-local by construction: the owning core is the only mutator (Kafka's "no add calls while advanceClock is executing" is free under thread-per-core). Pre-reserving `MAX_WHEEL_LEVELS = 4` (`2,048` buckets × `4` levels × `8 B` `(head_idx, tail_idx)` + `4 × 256 B` bitmaps ≈ `65 KiB`/core) covers a **$2^{44}\text{ ms} \approx 557.8\text{-year}$** horizon with **zero steady-state heap allocations (`INV-M1`)** and **zero unbounded level-chain DoS** (`delta_ms >= (1 << 44)` returns `Outcome::Fail(TimerError.DeadlineExceedsHorizon)`). Heaps remain the documented alternative only if E1 measures a regime where the wheel loses (substrate choice stays measured, R6 §7 E1).

**Edge-Case Hardening Contracts:**
- **`TimerHandle` & ABA Immunity:** `TimerHandle` packs `(UInt64(gen) << 32) | UInt64(slot_idx)` with `0` reserved as `NONE`. `TimerNode.gen` starts at `1` and wraps `UInt32.MAX -> 1` (never `0`). When `advance` pops a due `TimerNode` or `stop_timer` unlinks one, `node.gen` advances *before* any consumer dispatch runs so re-entrant `stop_timer` / `rearm_timer` calls on a stale handle return `Outcome::Ok(False)` in O(1) without double-unlinking or corrupting a reused slot.
- **Past/Immediate Deadlines & Monotonicity:** `advance(now_ms)` clamps `effective_now_ms = max(now_ms, cursor_ms)`. `add_timer(deadline_ms)` clamps `effective_deadline_ms = max(deadline_ms, cursor_ms)` (placed into `cursor_bucket` for next-tick drain, or dispatched inline when cascaded during an active `advance` step where `deadline_ms < step_ms + tick_ms`) — never hashing behind `cursor_ms` into a `2,048 ms` late wraparound.
- **Chronological Multi-Level Cascade & Wraparound-Safe `SIMD[UInt64, 32]` Scan:** When `delta_ticks = (effective_now_ms - cursor_ms) // tick_ms` crosses a `2,048`-tick epoch boundary, higher wheel levels cascade chronologically at each `2048^L` boundary *before* scanning that epoch's base buckets. Any scan of `steps` (`1..2048`) starting at `start = (cursor_ms // tick_ms) & 2047` splits into at most two contiguous bitmask ranges — `[start, min(start + steps, 2048))` and, when `start + steps > 2048`, `[0, start + steps - 2048)` — avoiding `2047 -> 0` wraparound skips and `>= 64` shift UB.
- **Emergency Cancellation Quota & Drain Budget:** `TimerNode` pool reserves `5%` of capacity exclusively for `TimerPriority.System` deadlines (socket close/drain timeouts, task soft-deadlines) so connection/retry floods can never starve the timers required to shed load. Exceeding `max_callbacks` in one `advance` pauses `cursor_ms` at the current due bucket for the next reactor turn and increments `scheduler_tick_stall_total`.

### Cron Expressions (comptime where literal)

```mojo
struct CronExpr:                       # Vixie numbering: 0 = Sunday, 7 normalized to 0
    var minute: Bitset64
    var hour: Bitset24
    var dom: Bitset31
    var month: Bitset12
    var dow: Bitset7
    var flags: UInt8                   # bit 0: DOM_STAR, bit 1: DOW_STAR, bit 2: DAY_MATCH_AND
    var tz: TzId                       # UTC default; IANA id opt-in

    def next_fire(self, after_wall_ms: Int64, tz: Tz) -> ?Int64
```

Under the deferred optimization, literals would be parsed at compile time into the five bitset constants plus `flags` with an inline `next_fire` — **SP-2-gated** (comptime parser + materialization; malformed literal at comptime = compile error). Non-literals parse at boot (`<= 256` ASCII bytes; `*/0` zero steps fail immediately). `AppPlan.freeze()` checks trigger satisfiability **symbolically over the 400-year Gregorian calendar cycle** respecting `crontab(5)` `DOM_STAR`/`DOW_STAR` OR-semantics (so `0 0 30 2 *` and `0 0 31 4 *` fail admission as unsatisfiable, whereas `0 0 30 2 1` is accepted as every Monday in February and `Feb 29 ∩ Monday` is never falsely rejected by a finite step count; runtime `MAX_COMPOSITE_SEARCH_ITERATIONS` bounds per-tick latency only, never acting as an unsatisfiability proof).

**Vixie `DOM`/`DOW` Semantics, Stored DST `fold` Watermark & Clock-Jump Routing:** Because `*` and `1-31` normalize to the identical `Bitset31` mask, the parser records `DOM_STAR` and `DOW_STAR` explicitly before bitset normalization. Per `crontab(5)`, when neither `DOM_STAR` nor `DOW_STAR` is set (and `DAY_MATCH_AND` is not requested), a date matches when `(dom_match or dow_match)`; otherwise `(dom_match and dow_match)`. `next_fire` jumps field-by-field using bit scans across up to an **8-year horizon** (required across non-leap century boundaries such as `2096 -> 2104` for `0 0 29 2 *`). `JobSlot` persists `(last_fired_civil_ms: Int64, last_fired_fold: UInt8)` so DST rules execute without ambiguity: spring-forward gap = no fire that day; fall-back repeat = fire once on `fold = 0` and skip `fold = 1`; forward wall-clock jumps route missed civil occurrences through the configured misfire evaluator (`fire_now | skip | coalesce`) rather than silently skipping them (Requirement 3.3–3.4, 4.1–4.2).

### Job Record, Multi-Core Ownership, and Misfire Policy

```mojo
struct JobSpec:
    var op_id: UInt32                  # CanonicalOpIR OperationSpec index
    var name: StringSpan
    var trigger: Trigger               # date | interval | cron | calendar_interval | and | or
    var policy: MisfirePolicy          # fire_now | skip | coalesce (grace_ms)
    var max_instances: UInt8           # validated 1..255; default 1
    var scope: JobScope                # Singleton (default) | PerCore
    var jitter_ms: UInt32              # interval jobs; full jitter for herd control
```

- **Singleton Ownership vs. Per-Core Timers:** Application scheduled jobs default to `JobScope.Singleton`, deterministically sharded to a single owning core (`owner_core = fnv1a64(job_name) % num_cores`, or Core `0` for `<= 1,024` jobs) so an $M$-core process fires `@app.cron` **once** rather than $M$ times while keeping `JobSlot` 100% lock-free (`INV-S1`). Dynamic lifecycle calls (`add_job`, `modify_job`, `pause_job`, `resume_job`, `remove_job`) invoked from Core $X \neq \text{owner\_core}$ enqueue a fixed `128 B` `SchedulerCmd` onto `owner_core`'s SPSC control ring. Runtime maintenance ticks (rate-limiter refills, coarse clock/skew checks) use `JobScope.PerCore`.
- **Misfire Evaluation:** A due run that cannot start (`in_flight >= max_instances`, or boot catch-up outside `grace_ms`) never launches an extra instance (`INV-S3`); it increments `overrun_total` and applies policy — `skip` drops immediately, while `coalesce` and within-grace `fire_now` latch at most one `PENDING_MISFIRE` bit evaluated when `RunFinished` drops `in_flight < max_instances`. Cold V1 boot has no watermark, so it schedules from `now`.

### MemoryJobStore

Register jobs at startup with the shared SP-3 baseline. Restart = re-registration; no persistence in V1. Per-job config selects execution mode: `Inline` (fast non-blocking jobs on `owner_core`) or `Enqueue` (durable task via `sweet-tasks` broker) — `Enqueue` is the default for any job with starvation or blocking risk (Requirement 1.5).

### Cron Leadership (V1, shared-PostgreSQL deployments)

When more than one scheduler-capable instance points at the same PostgreSQL (the durable task queue's store), cluster-singleton job dispatch is gated on holding **one PostgreSQL advisory lock**:

- **Domain-Separated Key & Session Budget:** A single Coordinator task acquires `pg_try_advisory_lock(blake2b_64("sweet.scheduler.v1:" + namespace))` over a dedicated pinned session reserved from the durable pool (`pool_max_size >= 2` validated at boot so pinning 1 connection never starves `sweet-tasks`; Requirement 11.1).
- **Pooler Verification (PgBouncer Transaction-Mode Guard):** Session advisory locks are undefined over transaction/statement poolers. Before claiming leadership, the Coordinator executes two separate transactions reading `SELECT pg_backend_pid()` (and rejects PgBouncer/pooler transaction mode if the backend PID shifts or session-pinning fails) with `SchedulerError.TransactionPoolerUnsupported`.
- **Single-Word Atomic Freshness Lease (`LeadershipCell`):** Because PostgreSQL session lock release on a silent network partition does not notify a partitioned process in RAM, the Coordinator configures socket `TCP_USER_TIMEOUT` and runs a non-blocking `SELECT pg_backend_pid()` check every `renew_interval_ms = 2_000`, publishing one packed `Atomic[UInt64]` word `(leader_epoch: 16b | verified_until_mono_ms: 48b)` (`renew_ttl_ms = 5_000`; `0` on step-down) into a cache-line-padded `64 B` read-mostly `LeadershipCell` (`Ordering.release` store, `Ordering.acquire` load — zero torn two-word reads and zero redundant sticky boolean bit). Cores derive `is_leader == (mono_now_ms < verified_until_mono_ms)` — failing closed within `5 s` of a network blackhole or PID change.
- **Non-Leaders (No Spin-Storm):** Stand by — dispatch is suppressed (neither inline nor enqueue; no misfire count) and due jobs advance cleanly to `trigger.next_fire(after = now)` rather than spinning on `now + 1 ms` re-arms (Requirement 11.2–11.3).
- **Poison-Close Discipline & Shutdown Step-Down:** On graceful shutdown Step 1 (`freeze_dispatch()`) or step-down, the Coordinator issues `SELECT pg_advisory_unlock(key)` so a standby takes over immediately without waiting for HTTP drain; if unlock fails, times out, or returns `false`, the socket is **poisoned and hard-closed (`close(fd)`)**, never returned to the pool.
- **Single-Node Default & Honest Limit:** With no PostgreSQL configured, `is_leader` is unconditionally `True` (Requirement 11.5). Advisory locks are exclusive on PG but not fencing-safe across `renew_ttl_ms` overlap; duplicate-sensitive jobs carry deterministic occurrence keys `(namespace, job_id, scheduled_utc_ms)` into `sweet-tasks`.

This leadership check gates `JobScope.Singleton` scheduled jobs only (`PerCore` runtime timers — retry parking, socket timeouts, SSE keep-alives, `sweet-state` `after`, and rate-limiter refills — are never leadership-gated).

### Consumer Integration Points

| Consumer | Use of the wheel | Where specified |
|---|---|---|
| Cron/interval dispatch | direct (this spec) | Requirements 2–7 |
| Task-retry parking | backoff timers | sweet-tasks (retry requirement; design retry ladder) |
| Connection/socket timeouts | idle/read timeouts | reactor/http specs (S1 amendments — MERGE-B pointer) |
| SSE keep-alives | ping scheduling | http specs (R4) |
| Rate-limiter refills | token bucket ticks | framework rate limiting |

Kafka's idle-connection lesson is adopted by consumers: re-arm the idle timer when busy rather than firing blind (R8b §3.5).

## Data Models

### Job Lifecycle States (Orthogonal to `in_flight`, V1)

Conflating schedule lifecycle with execution count creates unreachable/missing FSM transitions (`Pause` while running, `WheelDue` when `max_instances > 1`). `JobSlot.state` is strictly orthogonal to `in_flight: UInt8` (`0 .. max_instances`):

| Lifecycle `state` | `in_flight` | Meaning |
|---|---|---|
| `Idle` | `0` | Unallocated slot in `JobSlotPool` free list |
| `Active` | `0 .. max_instances` | Next occurrence armed in `TimerWheel` (or terminal one-shot awaiting completion); runs may be in flight |
| `Paused` | `0 .. max_instances` | `TimerNode` stopped; no new occurrences armed; any pre-existing `in_flight` runs drain without un-pausing |
| `Removing` | `1 .. max_instances` | `TimerNode` stopped and handle invalidated; slot returns to `Idle` once final `RunFinished` drops `in_flight` to `0` |

### Ownership and Lifetimes (INV-M3 conformance)

| Object | Owner | Freed when |
|---|---|---|
| `TimerWheel` (`4` pre-reserved levels + `32 B` `TimerNode` pool) | Owning core | Step 8 Core teardown (stays live through Shutdown Steps 1–7) |
| `JobSlotPool` (`128 B` slots) + `TriggerNodePool` (`64 B` composite nodes) | Owning core (`Singleton` shard or `PerCore`) | Slot retirement (`Idle`) or process teardown |
| `LeadershipCell` (`64 B` cache-line-padded epoch + `verified_until_mono_ms`) | Coordinator writer, per-core relaxed readers | Step 1 `freeze_dispatch()` (`pg_advisory_unlock` + close) |
| Dispatched durable task | Broker slot (receiver-owned) | `sweet-tasks` rules (flushed before Step 4 drain) |
| Metric cells | Per-core (observability spec) | Process lifetime |

## Invariants (normative)

- **INV-S1 (core-local wheel & slot confinement):** a `TimerWheel` and `JobSlotPool` are mutated only by their owning core; no locks exist in the wheel. Cross-core job mutations route via bounded SPSC `SchedulerCmd` rings.
- **INV-S2 (bounded catch-up):** a known pause window is evaluated once per job, capped at one execution. An unknown window yields no catch-up (Requirement 5.2).
- **INV-S3 (concurrency bound & leak immunity):** `in_flight <= max_instances` holds at every instant (`1 <= max_instances <= 255`); `in_flight` is decremented unconditionally across `Outcome::Ok | Fail | Abort` so aborted/failing runs never leak permits (Requirement 6).
- **INV-S4 (wall-clock cron & non-duplicating skew recovery):** civil triggers (`cron`, `calendar_interval`, `date`) recompute `next_fire` from `max(wall_now_ms, last_scheduled_wall_ms)` without DST extrapolation; backward NTP jumps never early-fire or double-fire an occurrence, and monotonic timers never shift when civil time jumps (Requirement 3.3–3.4).
- **INV-S5 (no blocking substrate):** handlers default to `Enqueue` (durable task) when blocking or starvation risk exists; per-tick callback drain caps and stall metrics bound inline latency (Requirement 1.5–1.6).
- **INV-S6 (verified single firing leader):** in shared-PostgreSQL deployments, `JobScope.Singleton` firing requires a verified session-scoped advisory lock (`mono_now_ms < verified_until_mono_ms` on a non-transaction-pooled session); non-leaders suppress dispatch and advance to `next_fire(after = now)` without spinning (Requirement 11; **Amended:** stress-test D5 / 2026-12-15 hardening).
- **INV-S7 (ABA-free non-zero generation handles):** `TimerHandle(0)` and `JobHandle(0)` are reserved disarmed sentinels; slot `gen` values wrap `UInt32.MAX -> 1` (skipping `0`) and bump *before* callback execution so stale/re-entrant cancellations are O(1) no-ops (Requirement 12.1).
- **INV-S8 (bounded trigger evaluation):** every `next_fire` call terminates in bounded steps (`<= 1,024` composite leapfrog iterations; `<= 8`-year field-jumping cron horizon; zero-step and impossible-date expressions rejected at admission; Requirement 2.3, 2.7).
- **INV-S9 (two-phase shutdown drain):** `JobScheduler.freeze_dispatch()` halts new job launches and unlocks PG leadership at Shutdown Step 1, `Commit_Batcher` flushes queued job intents before Step 4 executor drain, and `TimerWheel.advance()` stays active through Step 7 for drain/deadline timers (Requirement 12.3).

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — a formal statement bridging human-readable specifications and machine-verifiable correctness guarantees.* (House preamble.)

### Property 1: Wheel Timer Completeness & Bitmap Wraparound Safety (R6 X4 property suite)

*For any* interleaving of `add_timer` (including `deadline_ms <= cursor_ms` and multi-level deadlines up to $2^{44}-1\text{ ms}$), `rearm_timer`, `stop_timer`, and `advance` (including `2047 -> 0` bucket wraparounds and multi-epoch jumps `delta_ticks >= 2048`), every non-stopped timer fires in chronological order at the first tick boundary ≥ `max(deadline_ms, insert_cursor_ms)` and every stopped handle never fires.

**Validates:** Requirements 1.1–1.4, 3.1 (INV-S1, INV-S7)

### Property 2: Cron Vector & Vixie `DOM`/`DOW` Correctness (SP-2)

*For any* representative literal ≥ 10 cases (wildcards, ranges, lists, steps, restricted `DOM`+`DOW` OR-mode vs `*` AND-mode, `2096 -> 2104` Feb 29 century leap gap), materialization matches a reference set of ≥ 50 `next_fire` test vectors including DST spring-forward gap skip and fall-back `fold = 0` single-fire; malformed or impossible-date literals (`0 0 30 2 *`, `*/0`) fail admission/compilation naming the literal.

**Validates:** Requirements 2.2–2.5, 4.1–4.3 (INV-S4, INV-S8)

### Property 3: Misfire Classification Under Saturation

*For any* due run while `in_flight == max_instances`, `in_flight` never exceeds `max_instances`, `overrun_total` increments, and the run is classified per policy — `skip` (dropped), `coalesce` (at most one deferred run regardless of missed count), or `fire_now` (at most one deferred run iff `RunFinished` occurs within `grace_ms`) — counted in `misfires_total{policy}`.

**Validates:** Requirements 5.1, 6.1–6.3 (INV-S3)

### Property 4: Bounded Boot Catch-Up

A pause with known history permits at most one catch-up per job. A cold restart without history cannot reconstruct missed occurrences.

**Validates:** Requirements 5.2 (INV-S2)

### Property 5: Drift-Free Monotonic Grid & Herd Suppression

*For any* `IntervalTrigger` with > 100 instances, initial placement is uniformly full-jittered over `[0, every_ms)` while subsequent deadlines follow `anchor_mono_ms + k * every_ms` (+ optional bounded non-accumulating jitter), exhibiting zero cumulative drift across $10^6$ firings.

Collisions are valid. Include 101 instances on a ten-tick interval and
a one-tick interval. For a distribution check, predeclare seeds, sample
count, bins and tolerance against the discrete uniform distribution.
Check drift independently of initial placement.

**Validates:** Requirements 3.2, 7.1–7.2

### Property 6: Core-Local Confinement & SPSC Command Routing

*For any* wheel or `JobSlotPool` operation — including dynamic `add_job` / `pause_job` / `remove_job` originating from non-owning cores — a core-affinity audit observes zero cross-core wheel/slot memory writes and zero lock acquisitions.

**Validates:** Requirements 1.3, 1.7 (INV-S1; R2 INV-M3)

### Property 7: Leadership Exclusivity, Pooler Guard, and Partition Expiry

For N ≥ 2 schedulers sharing PostgreSQL: (a) transaction-mode poolers changing `pg_backend_pid()` are rejected before claim; (b) at most one session holds leadership; (c) on silent network blackhole, the partitioned leader halts local inline firing within `renew_ttl_ms`; (d) standby instances advance schedules without next-tick spin storms and resume firing after lock release; and (e) duplicate-sensitive enqueues commit once per `(namespace, job_id, scheduled_utc_ms)`.

**Validates:** Requirements 11.1–11.4 (INV-S6; **Amended:** stress-test D5 / 2026-12-15 hardening)

### Property 8: Handle Generation Wraparound & Re-Entrant ABA Safety

*For any* sequence of $2^{32}+16$ simulated generation increments (`UInt32.MAX -> 1`), stale `TimerHandle` / `JobHandle` values and `0` sentinels never alias a live reallocated slot, and calling `stop_timer` / `remove_job` from inside an inline callback never double-unlinks or corrupts bucket lists.

**Validates:** Requirement 12.1 (INV-S7)

### Property 9: Calendar Month-End Non-Drift & Composite Termination

`CalendarIntervalTrigger(months=1)` anchored on Jan 31 produces `Jan 31 -> Feb 28/29 -> Mar 31 -> Apr 30 -> May 31` with zero permanent day-28 drift, and arbitrary `AndTrigger`/`OrTrigger` trees (including disjoint `Mon && Tue` schedules) terminate within `MAX_COMPOSITE_SEARCH_ITERATIONS = 1,024` steps.

**Validates:** Requirements 2.6–2.7 (INV-S8)

### Property 10: `Outcome::Abort` Permit Release & Two-Phase Shutdown

*For any* inline or enqueued job exiting with `Outcome::Ok`, `Outcome::Fail`, or `Outcome::Abort`, `in_flight` returns to `0` (`Pause` during `in_flight > 0` remains `Paused` on completion), and during Shutdown Steps 1–7 `JobScheduler` dispatches zero new jobs while `TimerWheel` continues expiring HTTP/task drain deadlines.

**Validates:** Requirements 6.3, 12.2–12.3 (INV-S3, INV-S9)

### Property 11: Cancellation completeness (P-S11)

At freeze enumerate wait sites from operation and consumer tables. Each entry names
owner, absolute deadline, Abort route, cleanup and shutdown budget. Include timers,
command rings, enqueue/commit waits, mailboxes, lease renewal, leader freshness and
parked continuations. Reject an unbounded or unreachable wait. At each site cancel
before registration, while blocked and racing completion. Within the budget the waiter
must terminate once, with no permit leak, stale callback or resumed business effect.
Keep a detached completion owner until the underlying resource is safe to retire.

### Calendar arithmetic

Compute civil weekdays when selecting the next firing, outside the per-tick loop.
Use an independent calendar reference for leap years, century boundaries and
pre-epoch dates. Consider unsigned multiply-shift only after bounding the date range,
establishing equivalence and measuring improvement. Retain the simpler path otherwise.

## Non-Goals

1. **Multi-node lease-claim scheduling in V1** — single-node default; the DB lease claim model (fencing tokens, `lease_until` rows, dynamic re-election) is V2 with ShedLock's caveats quoted (Requirement 8; DR-28). V1 shared-PostgreSQL deployments are covered by the single advisory-lock leadership of Requirement 11 (**Amended:** stress-test D5 / owner-ratified 2026-11-28)
2. **DB JobStore / persisted catch-up** — V2 (Requirement 9.2)
3. **Non-UTC timezone matrix** — V2 (documented deferral; UTC default is the mitigation)
4. **Cron → HTTP dispatch form** — V2 (R6 §B.4)
5. **Exact-deadline guarantee** — wheel expiry is tick-quantized (1 ms fuzziness); documented; heap alternative only if E1 shows a regime where it wins (R6 §B.5 risk 1)
6. **Distributed locks dressed as leases** — never; V2 rides the durable tier's lease model and idempotency keys (R6 §B.1 finding 3)

## Evidence & Traceability

- **Primary sources:** `docs/research/06-runtime-services.md` §B.1 (evidence: Varghese & Lauck, "Hashed and Hierarchical Timing Wheels," SOSP '87 / IEEE-ACM Trans. Networking 4(6) 1996; Kafka `TimingWheel.java`/`SystemTimer.java` @ 3.9.0; Go `src/runtime/time.go` per-P heaps; Seastar timer-set/lowres; apscheduler 3.x/4.x cron & calendar docs; Quartz tutorial 6 misfire instructions; ShedLock README), §B.3 (requirements 1–10 + struct sketches), §B.4 (V1 slice), §B.5 (risks), §6 X4, §7 E1/E4.
- **Synthesis decisions:** DR-11 (new spec; Component 10 superseded by pointer — the pointer edit is MERGE-B), DR-20 (SP-2 gate; SP-3's task-table answer shared by the MemoryJobStore registration path), DR-28 (multi-node/DB JobStore V2), R10 §3.0 N4, R10 §5 SP-2 (acceptance criteria reproduced in tasks.md), R10 §6 Steps 2/9, R10 §7 risk 13.
- **Cross-references:** sweet-tasks (broker dispatch mode; retry parking; Commit_Batcher shutdown flush), sweet-memory (INV-M1/INV-M3 core-local law; E6 audit pattern), sweet-observability (metric cells; stall/depth gauges), sweet-lifecycle (Shutdown Step 1 job-dispatch freeze + PG unlock vs. Step 8 wheel teardown).
- **Amended:** stress-test D5 / owner-ratified 2026-11-28 — added the Cron Leadership component note, INV-S6, and Property 7; **Hardened 2026-12-15** — closed ABA handle wraparound, `32 B` `TimerNode` / `128 B` cache-aligned `JobSlot`, orthogonal `Idle|Active|Paused|Removing` FSM, Vixie `DOM`/`DOW` star flags, bounded `AndTrigger` search, anchor-clamped `CalendarIntervalTrigger`, PG transaction-pooler guard + local freshness lease, multi-core `Singleton` sharding, and two-phase shutdown drain.

---

## APScheduler 3.11.2 / 4.x Production Parity & Formal Extensions (2026-12-13 · Hardened 2026-12-15)

To make `sweet-scheduler` usable as a drop-in, production-day-one replacement for `apscheduler>=3.11.2` / `4.x` while preserving Sweet's core-local zero-alloc invariants (`INV-M1..M8`, `INV-S1..S9`, `OUT-1..OUT-5`):

### 1. Complete Trigger Algebra (APScheduler Parity, Bounded & Drift-Free)

| Trigger Variant | Parameters (`<= 64 B` inline spec) | Next-Fire & Edge-Case Semantics |
|---|---|---|
| `DateTrigger` | `run_at_utc_ms: Int64` | Fires once at `>= run_at_utc_ms`; sets `TERMINAL_ONESHOT` and retires `JobSlot` once `in_flight == 0` |
| `IntervalTrigger` | `every_ms: UInt64 >= 1`, `anchor_mono_ms: UInt64`, `end_wall_ms?`, `jitter_ms?` | Advances on immutable monotonic grid `anchor_mono_ms + k * every_ms` (`O(1)` division jump); full-jitter offsets placement without accumulating period drift |
| `CronTrigger` | 5 Vixie bitsets (`0=Sun`, `7->0`), `DOM_STAR`/`DOW_STAR`/`DAY_MATCH_AND` flags, `tz_id`, `start_ms?`, `end_ms?` | `crontab(5)` OR-semantics when both `DOM` & `DOW` are restricted; `cttz` field-jumping across 8-yr leap horizon; impossible dates (`Feb 30`, `Apr 31`) & `*/0` rejected at admission; DST gap skipped, fall-back fires once (`fold = 0`) |
| `CalendarIntervalTrigger` | `anchor_ymd: PackedYMD`, `years`, `months`, `weeks`, `days` (not all `0`), `hms`, `tz_id` | Steps `(years, months)` from immutable `anchor_ymd`, clamping month-end (`Jan 31 + 1m -> Feb 28/29`, `Jan 31 + 2m -> Mar 31` — zero permanent day-28 drift), then adds `(weeks, days)` |
| `AndTrigger(t1, t2)` | Root index into per-core `TriggerNodePool` (`64 B` nodes, depth `<= 4`, `<= 15` nodes) | Leapfrog intersection capped at `MAX_COMPOSITE_SEARCH_ITERATIONS = 1,024` (horizon `<= 8 yr`); unsatisfiable schedules fail admission (`SchedulerError.UnsatisfiableTrigger`) |
| `OrTrigger(t1, t2)` | Root index into per-core `TriggerNodePool` (`64 B` nodes, depth `<= 4`, `<= 15` nodes) | `min(t1.next_fire, t2.next_fire)`; deduplicates identical timestamps when both branches coincide |

### 2. Bounded Runtime Job Lifecycle API (`JobSlotPool` + Linear `Outcome`)
Jobs live in a fixed-capacity per-core `JobSlotPool` (default `1,024` jobs/core) paired with a fixed `TriggerNodePool` (default `2,048` nodes/core for composite `And`/`Or` trees — zero unbounded `Dict` or heap growth):
- `add_job(op_spec, trigger, misfire_policy, max_instances=1, mode=Enqueue|Inline, scope=Singleton|PerCore) -> Outcome[JobHandle, SchedulerError]`
- `modify_job(handle, ...) -> Outcome[None, SchedulerError]` and `reschedule_job(handle, new_trigger) -> Outcome[None, SchedulerError]` (O(1) `rearm_timer` in place)
- `pause_job(handle) -> Outcome[None, SchedulerError]` (stops active `TimerNode`, retains `JobSlot` in `Paused` while any `in_flight` runs finish), `resume_job(handle) -> Outcome[None, SchedulerError]` (recomputes `next_fire` from current clock)
- `remove_job(handle) -> Outcome[None, SchedulerError]` (O(1) `stop_timer`, invalidates handle; frees `JobSlot` + any `TriggerNodePool` subtree once `in_flight == 0`)
- Cross-core calls (`caller_core != owner_core`) serialize a fixed `128 B` `SchedulerCmd` over `owner_core`'s bounded SPSC control ring (`INV-S1`).
- All lifecycle transitions (`JOB_ADDED`, `JOB_EXECUTED`, `JOB_ERROR`, `JOB_MISSED`, `JOB_MAX_INSTANCES`, `JOB_PAUSED`, `JOB_RESUMED`, `JOB_REMOVED`) emit `@secret`-redacted `WideEvent` / `CoreMetrics` records with zero heap allocations.

### 3. Exact Cache-Aligned Intrusive Struct Layouts (Verified Byte Math)
Explicitly avoids both Flare's `List[UInt64]` per-tick heap-copy trap and 40-byte/unaligned cache-line straddling:
- **`TimerNode` (`32 B` exact — 2 per `64 B` cache line, 0 straddles, 0 indirect jump pointers):**
  - `deadline_ms: UInt64` (`8 B`, offset `0..8`)
  - `owner_handle: UInt64` (`8 B`, offset `8..16`, packed `(owner_gen: UInt32, owner_idx: UInt32)`)
  - `gen: UInt32` (`4 B`, offset `16..20`, wraps `UInt32.MAX -> 1`, bumped *before* callback)
  - `prev_idx: UInt32` (`4 B`, offset `20..24`, `0xFFFF_FFFF` = none)
  - `next_idx: UInt32` (`4 B`, offset `24..28`, `0xFFFF_FFFF` = none)
  - `bucket_idx: UInt16` (`2 B`, offset `28..30`, `0..2047`)
  - `level: UInt8` (`1 B`, offset `30..31`, `0..3`, `0xFF` = disarmed)
  - `kind: UInt8` (`1 B`, offset `31..32`, closed enum `CronJob | TaskRetry | ConnTimeout | SseKeepAlive | RateRefill | StateAfter` — static switch dispatch, zero function-pointer indirect jumps)
- **`JobSlot` (`128 B` exact — 2 × `64 B` cache lines, 0 padding holes, 0 CL splits):**
  - **Cache Line 0 (`0..64`, hot FSM, civil/fold watermark & dispatch counters):** `gen: UInt32` (`0..4`), `op_id: UInt32` (`4..8`), `state: UInt8` (`8..9`: `Idle | Active | Paused | Removing`), `mode: UInt8` (`9..10`), `misfire_policy: UInt8` (`10..11`), `max_instances: UInt8` (`11..12`, `1..255`), `in_flight: UInt8` (`12..13`), `trigger_kind: UInt8` (`13..14`), `last_fired_fold: UInt8` (`14..15`), `flags: UInt8` (`15..16`: `PENDING_MISFIRE | TERMINAL_ONESHOT | PER_CORE_LOCAL | REPLAY_SAFE`), `grace_ms: UInt32` (`16..20`), `jitter_ms: UInt32` (`20..24`), `next_fire_ms: Int64` (`24..32`), `last_fired_civil_ms: Int64` (`32..40`), `timer_handle: UInt64` (`40..48`), `fires_total: UInt64` (`48..56`), `misfires_total: UInt64` (`56..64`).
  - **Cache Line 1 (`64..128`, cold/recompute trigger spec):** `trigger_payload: Array[UInt8, 64]` (`64..128`, 64-byte aligned leaf `TriggerSpec` or `TriggerNodePool` root descriptor).

### 4. Formal Orthogonal Job Execution FSM (`JobSlot.state` × `in_flight`)

**Execution & Permit Boundary:**
- `Inline` mode wraps the single runner callsite in an explicit `try: ... finally:` block (never a non-existent `defer` keyword and never an unused local `__deinit__` RAII struct, which Mojo ASAP destruction would drop *before* `handler()` executes) that posts `RunFinished` across `Outcome::Ok | Fail | Abort`.
- `Enqueue` mode increments `in_flight` *only after* `Intent_Ring.try_enqueue` succeeds (on ring backpressure, applies misfire policy without leaking `in_flight`). Cross-core `RunFinished` notifications set a **coalescable per-slot atomic completion bitmask** (never dropped by a full SPSC ring) and decrement `in_flight` on **execution receipt** rather than enqueue-commit; external multi-process `sweet worker` concurrency/dedup is enforced in PostgreSQL via `(namespace, job_id, scheduled_utc_ms)`.

| `state` | Event | Guard | Next `state` | Action |
|---|---|---|---|---|
| `Active` | `WheelDue(now)` | `civil_trigger && wall_now < next_fire_ms` | `Active` | Early wake after backward NTP jump: re-arm wheel for `mono_now + (next_fire_ms - wall_now)` (no fire) |
| `Active` | `WheelDue(now)` | `!is_leader` | `Active` | Suppress dispatch (no misfire count); recompute `next_fire(after = now)` & re-arm wheel (zero spin) |
| `Active` | `WheelDue(now)` | `is_leader && in_flight < max_instances` | `Active` (or `Idle` if terminal & `in_flight == 0`) | Dispatch (`Inline` / `Enqueue`); on accept `in_flight += 1`, `fires_total += 1`; update `last_scheduled_ms`, recompute `next_fire` & re-arm (or set `TERMINAL_ONESHOT`) |
| `Active` | `WheelDue(now)` | `is_leader && in_flight >= max_instances` | `Active` | Increment `overrun_total`; `Skip`: `misfires_total += 1`; `Coalesce`/`FireNow`: latch `PENDING_MISFIRE` + due timestamp; recompute `next_fire` & re-arm wheel |
| `Active` | `Pause` | always | `Paused` | O(1) `stop_timer(timer_handle)`, clear `PENDING_MISFIRE` (any `in_flight > 0` runs continue draining) |
| `Paused` | `Resume(now)` | always | `Active` | Evaluate bounded watermark window once (`<= 1` catch-up), recompute `next_fire(now)` & arm wheel |
| `Active` | `RunFinished` | `in_flight > 0` | `Active` (or `Idle` if `TERMINAL_ONESHOT && in_flight == 1 && !PENDING_MISFIRE`) | `in_flight -= 1`, emit `WideEvent`; if `PENDING_MISFIRE` is latched and within `grace_ms` (or `Coalesce`), clear latch & dispatch 1 deferred run |
| `Paused` | `RunFinished` | `in_flight > 0` | `Paused` | `in_flight -= 1`, emit `WideEvent` (remains `Paused` — never silently re-arms) |
| `Active \| Paused` | `Remove` | `in_flight == 0` | `Idle` | O(1) `stop_timer`, free composite `TriggerNode`s, bump `gen` (`MAX -> 1`), return `JobSlot` |
| `Active \| Paused` | `Remove` | `in_flight > 0` | `Removing` | O(1) `stop_timer`, clear `PENDING_MISFIRE`, bump `gen` so external handles reject immediately |
| `Removing` | `RunFinished` | `in_flight > 1` | `Removing` | `in_flight -= 1`, emit `WideEvent` |
| `Removing` | `RunFinished` | `in_flight == 1` | `Idle` | `in_flight = 0`, emit `WideEvent`, free composite `TriggerNode`s, return `JobSlot` |

### 5. `CanonicalOpIR` Integration, Shutdown Drain & Chosen-Ones Fast Paths
- **Typed Scheduled Operations & Static Diagnostics:** Every scheduled job lowers through `CanonicalOpIR` declaring required ports `R`, timeouts, `replay_safe` status, and `@secret` redaction bitmaps—visible offline via `sweet inspect --jobs --json`. `AppPlan.freeze()` rejects request-extractor dependencies (`SW101`) and non-idempotent `Enqueue` retries lacking explicit occurrence keys (`SW208`).
- **Two-Phase Shutdown Drain (`sweet-lifecycle` Steps 1–8):** Step 1 calls `JobScheduler.freeze_dispatch()` (halting new scheduled dispatches and immediately unlocking/closing the PG leadership session for zero-gap standby failover); Steps 3–4 flush `Commit_Batcher` before `sweet-tasks` executor drain; `TimerWheel.advance()` remains live through Step 7 so HTTP drain timeouts, task soft-deadlines, and telemetry flush budgets continue firing deterministically until Step 8 Core teardown.
- **Chosen-Ones — Wraparound-Safe Bitmask Skipping (`SIMD[UInt64, 32]`):** Each wheel level maintains a 256-byte (`32 × UInt64`) occupancy bitmap. Advancing across idle ticks scans `64` buckets per `cttz` across `[start, min(start + steps, 2048))` and optional wraparound `[0, wrap)` instead of iterating 2,048 empty lists—keeping idle reactor tick overhead `< 20 ns` `[design]`.
- **Chosen-Ones — Pre-Reserved 4-Level `32 B` Intrusive Cascade:** Pre-reserving 4 levels ($2^{44}\text{ ms} \approx 557.8\text{ yr}$) and shrinking `TimerNode` from `40 B` to `32 B` (2 per `64 B` cache line via closed `TimerKind` enum dispatch) eliminates heap `malloc`, eliminates 40% split-cache-line accesses, and splices overflow cascades with 0 heap movement.
