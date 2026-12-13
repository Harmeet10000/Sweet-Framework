# Design Document: Sweet Scheduler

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
    subgraph "Per Core"
        TW[TimerWheel<br/>tick 1ms · 2048 buckets · cursor_ms]
        OW[Overflow_Wheel<br/>on demand, resolution ×= 2048]
        JS[MemoryJobStore<br/>comptime/boot-registered jobs]
        CRON[CronExpr<br/>5 bitsets + tz id]
    end
    subgraph "Consumers (same-core)"
        CD[Cron/interval dispatch]
        RP[Task-retry parking<br/>sweet-tasks]
        CT[Connection timeouts<br/>reactor]
        SK[SSE keep-alives]
        RL[Rate-limiter refills]
    end
    subgraph "Cross-core / durable"
        BRK[Broker enqueue<br/>sweet-tasks durable task]
    end
    subgraph "Observability"
        MET[fires / misfires{policy} / overrun<br/>wheel_depth / catch-up / stall]
    end

    TW --> OW
    JS --> TW
    CRON --> JS
    TW --> CD
    TW --> RP
    TW --> CT
    TW --> SK
    TW --> RL
    CD --> BRK
    TW --> MET
```

### Dispatch Flow

```mermaid
sequenceDiagram
    participant W as TimerWheel (owning core)
    participant J as Job record
    participant B as Broker (sweet-tasks)
    participant M as Max_Instances guard

    W->>W: advance(cursor to now, rounded to tick)
    W->>J: bucket due → pop timer entries
    alt run_inline (fast job) and instances < max
        W->>M: check in-flight count
        M-->>W: ok
        W->>J: invoke handler with deadline token
    else enqueue mode OR max_instances reached (misfire)
        W->>B: enqueue durable task (owned transfer / copy)
    end
    Note over W,J: cron: recompute next_fire on wall clock (never extrapolate across DST)
```

## Components and Interfaces

### Timer Wheel

```mojo
struct TimerWheel:                     # hashed wheel, Varghese-Lauck / Kafka shape
    var tick_ms: UInt32                # default 1
    var buckets: Array[TimerList]      # wheelSize default 2048
    var overflow: ?*TimerWheel         # created on demand, resolution ×= wheelSize
    var cursor_ms: UInt64              # monotonic ms, rounded to tick

    def add_timer(mut self, deadline_ms: UInt64, entry: TimerEntry) -> Result[None, TimerError]
    def stop_timer(mut self, entry_id: UInt64) -> Result[None, TimerError]
    def advance(mut self, now_ms: UInt64) -> Int
        # pops due buckets; returns fired count; feeds stall detection
```

Core-local by construction: the owning core is the only mutator (Kafka's "no add calls while advanceClock is executing" is free under thread-per-core). Far-future one-shots cascade into overflow wheels on demand; heaps remain the documented alternative only if E1 measures a regime where the wheel loses (substrate choice stays measured, R6 §7 E1).

### Cron Expressions (comptime where literal)

```mojo
struct CronExpr:                       # Vixie numbering: 0 = Sunday (documented)
    var minute: Bitset64
    var hour: Bitset24
    var dom: Bitset31
    var month: Bitset12
    var dow: Bitset7
    var tz: TzId                       # UTC default; IANA id opt-in

    def next_fire(self, after_wall_ms: Int64, tz: Tz) -> ?Int64
```

Under the deferred optimization, literals would be parsed at compile time into the five bitset constants with an inline `next_fire` — **SP-2-gated** (comptime parser + materialization; malformed literal at comptime = compile error). Non-literals parse at boot. DST rules: spring-forward gap = no fire that day; fall-back repeat = fire once (first occurrence); `next_fire` recomputed after every run from the wall clock in the job's timezone (Requirement 3.3).

### Job Record and Misfire Policy

```mojo
struct Job:
    var name: StringSpan
    var trigger: Trigger               # cron | interval_ms | once_ms
    var handler: *const def(mut JobCtx) -> Result[None, TaskError]
    var policy: MisfirePolicy          # fire_now | skip | coalesce (grace_ms)
    var max_instances: UInt8           # default 1
    var jitter_ms: UInt32              # interval jobs; full jitter for herd control
```

Misfire evaluation: a due run that cannot start (previous run in flight under `max_instances`, or boot catch-up outside `grace_ms`) is classified by policy — `fire_now` (default, `grace_ms = 60_000`), `skip`, or `coalesce` (roll missed executions into one). Evaluate one bounded window per job when the last completion is known. Cold V1 boot has no watermark, so it starts from now.

### MemoryJobStore

Register jobs at startup with the shared SP-3 baseline. Restart = re-registration; no persistence in V1. Per-job config selects execution mode: `run_inline` (fast jobs on the job core) or `enqueue` (durable task via the broker) — `enqueue` is the default for any job with starvation or blocking risk (Requirement 1.5).

### Cron Leadership (V1, shared-PostgreSQL deployments)

When more than one scheduler-capable instance points at the same PostgreSQL (the durable task queue's store), cron firing is gated on holding **one PostgreSQL advisory lock**:

- The lock is a single session-scoped advisory lock (`pg_try_advisory_lock` on a fixed, documented sweet-scheduler key id) acquired over the **durable task queue's existing connection pool** — no new pool, no separate lock store, no lease rows (Requirement 11.1).
- **Leader:** the instance holding the lock; it is the only instance whose wheel dispatches cron jobs.
- **Non-leaders:** stand by — cron dispatch is suppressed entirely (jobs neither run inline nor enqueue; no misfire counting) — and re-assert the claim when the lock becomes free (Requirement 11.2–11.3).
- **Leader loss:** the advisory lock is auto-released by PostgreSQL when the leader's connection drops (session-scoped lifetime — no TTL, no heartbeat protocol to implement); one standby acquires it and resumes firing. Property: exclusive session ownership and eventual resumption (Requirement 11.4; Property 7).
- **Single-node default:** with no PostgreSQL configured, the scheduler fires with no leadership claims (Requirement 11.5) — the V1 single-node posture is unchanged.
- **Honest limit:** advisory locks are exclusive but not fencing-safe — a stalled former leader can still have work in flight. Pin one [session](https://www.postgresql.org/docs/current/explicit-locking.html#ADVISORY-LOCKS), suppress dispatch on uncertainty, unlock before returning it, and deduplicate durable occurrences separately.

This is an architecture note riding the existing dispatch path: the leadership check sits in front of cron dispatch only (retry parking, timeouts, keep-alives, and rate-limiter refills are per-core runtime timers and are NOT leadership-gated).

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

### Job States (in-memory, V1)

| State | Meaning |
|---|---|
| registered | in MemoryJobStore, awaiting trigger schedule |
| scheduled | next_fire computed and inserted in wheel |
| running | in-flight instance (≤ max_instances) |
| misfired | due run classified by policy (counted) |

### Ownership and Lifetimes (INV-M3 conformance)

| Object | Owner | Freed when |
|---|---|---|
| TimerWheel + buckets + overflow chain | Owning core | Core teardown |
| Job records | MemoryJobStore (process/static code) | Process lifetime (V1) |
| Timer entries | Wheel bucket lists | Fire or stop |
| Dispatched durable task | Broker slot (receiver-owned) | sweet-tasks rules |
| Metric cells | Per-core (observability spec) | Process lifetime |

## Invariants (normative)

- **INV-S1 (core-local wheel):** a wheel is mutated only by its owning core; no locks exist in the wheel.
- **INV-S2 (bounded catch-up):** a known pause window is evaluated once per job, capped at one execution. An unknown window yields no catch-up (Requirement 5.2).
- **INV-S3 (single-flight default):** with the default `max_instances = 1`, a job never has two in-flight runs; overrides are boot-validated (Requirement 6).
- **INV-S4 (wall-clock cron):** cron `next_fire` is always recomputed from the wall clock after each run; intervals are never extrapolated across DST boundaries (Requirement 3.3).
- **INV-S5 (no blocking substrate):** handlers default to `enqueue` (durable task) when blocking or starvation risk exists; inline handlers exceeding the tick budget trip the stall metric (Requirement 1.5–1.6).
- **INV-S6 (single firing leader):** cron firing is gated on holding the leadership advisory lock; a non-leader never dispatches cron jobs (Requirement 11.2; **Amended:** stress-test D5 / owner-ratified 2026-11-28).

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — a formal statement bridging human-readable specifications and machine-verifiable correctness guarantees.* (House preamble.)

### Property 1: Wheel Timer Completeness (R6 X4 property suite)

*For any* interleaving of add/stop/advance operations on one wheel, every inserted timer fires exactly once at the first tick boundary ≥ its deadline (modulo tick quantization) or is stopped exactly once — no lost, duplicated, or orphaned timers (property test with randomized operation mixes and injected overflow-wheel cascades).

**Validates:** Requirements 1.1–1.3 (INV-S1)

### Property 2: Cron Vector Correctness (SP-2)

*For any* representative literal ≥ 10 cases (wildcards, ranges, lists, steps), comptime materialization matches a reference set of ≥ 50 `next_fire` test vectors including DST gap/repeat cases (UTC default); malformed literals fail compilation naming the literal.

**Validates:** Requirements 2.2, 2.5, 4.1–4.3 (INV-S4)

### Property 3: Misfire Classification

*For any* due run while `max_instances` is saturated, the run is classified exactly per policy — `fire_now` (within grace), `skip`, or `coalesce` (one combined run) — and counted in `misfires_total{policy}`.

**Validates:** Requirements 5.1, 6.1 (INV-S3)

### Property 4: Bounded Boot Catch-Up

A pause with known history permits at most one catch-up per job. A cold restart without history cannot reconstruct missed occurrences.

**Validates:** Requirements 5.2 (INV-S2)

### Property 5: Herd Suppression

*For any* interval job with more than 100 registered instances, interval placements are jittered such that no two instances share an exact placement with probability 1 (uniform full jitter), and jitter applies only to placement, not period.

**Validates:** Requirements 7.1–7.2

### Property 6: Core-Local Confinement

*For any* wheel operation, a debug/core-affinity audit observes no cross-core wheel memory access and no lock acquisition (sweet-memory E6 audit harness pattern applied to the wheel).

**Validates:** Requirements 1.3 (INV-S1; R2 INV-M3)

### Property 7: Leadership Exclusivity and Recovery

For N ≥ 2 schedulers sharing PostgreSQL, at most one session holds the leadership lock. Kill the owner and verify standby takeover after session release. Allow a handover gap. Delay an old enqueue across takeover, then verify duplicate-sensitive dispatch commits one occurrence per durable key (Requirement 11.4).

**Validates:** Requirements 11.1–11.4 (INV-S6; **Amended:** stress-test D5 / owner-ratified 2026-11-28)

## Non-Goals

1. **Multi-node lease-claim scheduling in V1** — single-node default; the DB lease claim model (fencing tokens, `lease_until` rows, dynamic re-election) is V2 with ShedLock's caveats quoted (Requirement 8; DR-28). V1 shared-PostgreSQL deployments are covered by the single advisory-lock leadership of Requirement 11 (**Amended:** stress-test D5 / owner-ratified 2026-11-28)
2. **DB JobStore / persisted catch-up** — V2 (Requirement 9.2)
3. **Non-UTC timezone matrix** — V2 (documented deferral; UTC default is the mitigation)
4. **Cron → HTTP dispatch form** — V2 (R6 §B.4)
5. **Exact-deadline guarantee** — wheel expiry is tick-quantized (1 ms fuzziness); documented; heap alternative only if E1 shows a regime where it wins (R6 §B.5 risk 1)
6. **Distributed locks dressed as leases** — never; V2 rides the durable tier's lease model and idempotency keys (R6 §B.1 finding 3)

## Evidence & Traceability

- **Primary sources:** `docs/research/06-runtime-services.md` §B.1 (evidence: Varghese & Lauck, "Hashed and Hierarchical Timing Wheels," SOSP '87 / IEEE-ACM Trans. Networking 4(6) 1996; Kafka `TimingWheel.java`/`SystemTimer.java` @ 3.9.0; Go `src/runtime/time.go` per-P heaps; Seastar timer-set/lowres; apscheduler 3.x cron docs; Quartz tutorial 6 misfire instructions; ShedLock README), §B.3 (requirements 1–10 + struct sketches), §B.4 (V1 slice), §B.5 (risks), §6 X4, §7 E1/E4.
- **Synthesis decisions:** DR-11 (new spec; Component 10 superseded by pointer — the pointer edit is MERGE-B), DR-20 (SP-2 gate; SP-3's task-table answer shared by the MemoryJobStore registration path), DR-28 (multi-node/DB JobStore V2), R10 §3.0 N4, R10 §5 SP-2 (acceptance criteria reproduced in tasks.md), R10 §6 Steps 2/9, R10 §7 risk 13.
- **Cross-references:** sweet-tasks (broker dispatch mode; retry parking), sweet-memory (INV-M3 core-local law; E6 audit pattern), sweet-observability (metric cells; stall/depth gauges), sweet-lifecycle (shutdown step 3 — scheduler stops dispatching before executor drain).
- **Amended:** stress-test D5 / owner-ratified 2026-11-28 — added the Cron Leadership component note, INV-S6, and Property 7 (V1 cron leadership via a single PostgreSQL advisory lock over the durable task queue's connection pool; N instances + 1 PG → exactly 1 firing; non-leaders stand by and re-assert on leader loss; full lease infrastructure stays V2 with trigger).
