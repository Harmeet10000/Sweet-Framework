# Design Document: Sweet Tasks

[Architectural review](requirements.md#architectural-review)

**Recorded SP-3 decision.** Under [S1](../sweet-api-framework/mojo-stability.md),
validate the handler registry at startup and freeze dispatch entries before accepting jobs.
This selects the documented baseline for design. Compile-time alternatives and
their criteria below are conditional on later admission. No spike has passed.

## Overview

### Purpose and Scope

Sweet Tasks is the framework's background-task subsystem: a `Broker` trait over two V1 tiers — the zero-alloc in-process intent ring (at-most-once, documented) and a Postgres-backed durable queue (at-least-once via lease/ack) — plus an executor with cooperative deadlines, retry with full jitter, a bounded dead set, a `sweet worker` process mode, and the admin-socket inspection surface. Durable *execution* (replayable event histories) stays out of scope indefinitely; durable *queueing* is the product (R6 §A.1 finding 1 — Temporal's own four-service operational weight is the recorded reason).

The design's two resolved tensions are encoded structurally: **T-2 payload placement** — the intent-ring slot carries header plus payload bytes (small-task default) with a producing-core Block_Pool overflow path, so no post-request reference to request-arena memory can exist; and **X1 durability honesty** — the intent ring's at-most-once window is a published metric (`enqueue_commit_lag_ms`) plus an opt-in `enqueue_sync()`, per DR-10's normative caveat.

### Key Design Principles

1. **The lease/ack model is the product, not the broker.** Whatever sits behind `Broker` must provide lease-redelivery; the lease-vs-ETA interaction is documented (Celery Redis visibility-timeout evidence, R6 §A.1 finding 2)
2. **Transactional enqueue.** Tasks inserted in the caller's DB transaction are enqueued iff the transaction commits (River semantics) — "whole classes of distributed systems problems are avoided"
3. **Memory law conformance.** Cross-core task dispatch is an owned transfer or a copy into receiver-owned storage; payloads never point into request arenas (INV-M3; T-2 resolution)
4. **Bounded everything.** Dead set bounded (`max_dead`/`retention`), batches capped (`batch_max_bytes`, in-flight accumulation cap), journal recovery bounded to one segment-page buffer, prefetch bounded by consumer arena capacity
5. **Every magic is a knob with a metric.** Linger, durability dial, batching caps, and the durability window are named config with attached counters (R8b §4 principle 9)
6. **Honesty first.** At-least-once is stated in Sidekiq's own words; the failover gap of the durability dial is stated, not hidden; exactly-once is a non-goal
7. **Fluent/comptime duality.** Runtime composition (fluent registration, boot-time tables) feeds the comptime table; the constructor-swap invariant holds for every comptime-gated component (SP-3): the spike outcome swaps the constructor only — user code does not change between the comptime and fallback outcomes **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28

### Target Performance Characteristics

- Intent-ring enqueue: **0 heap allocations** on the producer core [design]
- Commit batcher: `COPY FROM` for batches > 8 [design, River precedent]; `linger_ms` default 0 (off), 5–10 ms for throughput profiles [design]
- Durable tier target: **≥ 2,000 durable tasks/s/core** [est. target]; hard gate **≥ 1,000/s/core with p99 < 5 ms fetch** else the Redis adapter promotes (R6 §7 E2 / DR-28)
- Retry ladder: base 1 s, cap 600 s, full jitter, `max_attempts` 5
- Lease default: **30 min** (DB queue); soft deadline per task

## Architecture

### System Architecture Diagram

```mermaid
graph TB
    subgraph "Producer Core"
        H[Handler / route code]
        IR[Intent_Ring<br/>SPSC: header + payload bytes]
        PB[Block_Pool<br/>payload overflow blocks]
    end
    subgraph "Commit Batcher (per core)"
        CB[Commit_Batcher<br/>linger + batch_max_bytes + COPY FROM]
    end
    subgraph "Durable Tier"
        PG[(PostgreSQL<br/>task rows, SKIP LOCKED, dead set)]
        LEASE[Lease/ack/fail<br/>redelivery on lease lapse]
    end
    subgraph "Executor (task core or worker process)"
        EX[Executor<br/>comptime task table dispatch]
        DL[Deadline token<br/>cooperative soft deadline]
    end
    subgraph "Runtime services"
        TW[TimerWheel<br/>sweet-scheduler: retry parking]
        ADM[Admin UDS<br/>dead list/replay/inspect]
        MET[Metrics: depth, lag, dead, lease-expired]
    end

    H --> IR
    H --> PB
    PB --> IR
    IR --> CB
    CB --> PG
    PG --> LEASE
    LEASE --> EX
    EX --> DL
    EX --> TW
    EX --> MET
    ADM --> PG
```

### Enqueue Flow (durable path)

```mermaid
sequenceDiagram
    participant H as Handler
    participant IR as Intent_Ring (producer core)
    participant CB as Commit_Batcher
    participant PG as Postgres (durable)

    alt local acceptance
        H->>IR: enqueue(header, payload copied)
        IR-->>H: LocalReceipt (may be lost before commit)
    else commit required
        H->>IR: enqueue_sync(header, payload copied) with worker waiter
    end
    CB->>CB: linger window elapses OR batch_max_bytes reached
    CB->>PG: COPY FROM batch insert
    PG-->>CB: commit confirmation
    CB->>IR: fan out per-task completion (arithmetic where possible)
    Note over IR,H: notify a live waiter once with CommittedReceipt, then retire the slot
```

## Components and Interfaces

### Envelope (fixed-layout, length-prefixed)

gRPC PROTOCOL-HTTP2 length-prefix precedent; version-tagged per the R8a T1 discipline.

```mojo
struct TaskHeader:
    var magic: UInt16          # 'SW' — broker/interop guard
    var version: UInt16        # envelope version (rolling upgrades)
    var flags: UInt16          # bit 0: durable; bit 1: idempotency-keyed
    var name_hash: UInt32      # fnv1a64(task_name) low 32 — dispatch key
    var task_id: UInt64        # monotonic per-producer + boot nonce
    var correlation: UInt64    # request trace correlation (TraceContext id)
    var attempt: UInt16
    var lease_ms: UInt64
    var payload_len: UInt32    # length prefix; payload follows as Span[UInt8]
    # 40 bytes on wire, big endian, encode field by field
```

### Intent Ring and the Resolved Payload Placement (T-2)

R6's original sketch carried `payload_off: UInt32  # offset into the request arena's payload block`. That is a use-after-reset by construction when the consumer drains after request end, and it violates the memory law (INV-M3 forbids any post-request reference to request-arena memory; R2 §2.3 hop table mandates an owned copy). **Resolution encoded per R10 §8 T-2:**

```mojo
struct TaskIntent:              # ring slot: header + payload bytes (small-task default)
    var header: TaskHeader
    var payload: Array[UInt8, INLINE_CAP]  # storage, never a retained caller view
    # payload_off, where a slot cannot inline the bytes, references the
    # producing core's Block_Pool block — NEVER the request arena.

struct IntentRing:
    # fixed-slot SPSC per producer core (Disruptor immortal-slot model)
    def enqueue(mut self, header: TaskHeader, payload: Span[UInt8]) -> Result[LocalReceipt, TaskError]:
        # copies payload bytes into the slot; overflow -> Block_Pool block on
        # the producing core (producer copies out and frees on its own core)

    def enqueue_sync(mut self, header: TaskHeader, payload: Span[UInt8]) \
        -> Result[CommittedReceipt, TaskError]:
        # suspends the waiter on a worker slot until the Commit_Batcher confirms
        # the durable commit (closes the X1 window for this task)
```

The intent struct is an owned copy by construction; cross-core dispatch to the executor is a copy into receiver-owned storage or an owned transfer — the R2 hop-table law verbatim.

### Broker Trait

```mojo
trait Broker:
    def enqueue(mut self, header: TaskHeader, payload: Span[UInt8]) -> Result[None, TaskError]
    def fetch(mut self, batch: Int) -> Result[Array[Lease], TaskError]
        # Lease = header + lease deadline
    def ack(mut self, task_id: UInt64, generation: UInt64) -> Result[None, TaskError]
    def fail(mut self, task_id: UInt64, generation: UInt64, backoff_ms: UInt64) -> Result[None, TaskError]
```

V1 impls: MemoryBroker (intent ring + inline executor), PostgresBroker (durable). V2 adapters (Redis/NATS) sit behind the same trait; promotion trigger is Requirement 14's throughput gate. Use identity encoding first. Defer A8b-5.5 until a bounded Mojo codec passes [N1](../sweet-api-framework/native-migration.md) and batch round-trip tests.

### Commit Batcher

Per-core batcher committing intent-ring batches to the durable broker. **Named `Commit_Batcher`, not "flusher"** — the logger Flusher (observability spec / INV-L6) is a different component sharing only the concept; the rename prevents implementer confusion (R10 §8 T-5). Settings: `linger_ms` (default 0; 5–10 ms throughput profile), `batch_max_bytes` (default 256 KiB), in-flight accumulation cap; batching keyed on the settings tuple (delivery guarantee, compression, ordering mode); incompatible sends flush before enqueueing (A8b-5.2). Batch completion fans out to parked `enqueue_sync` slots by computing per-task results arithmetically where the protocol allows (A8b-5.3).

### Durability Upgrade Path (V1.5)

**Amended:** stress-test risk-mitigation / owner-approved 2026-11-28. The intent ring's at-most-once window is the V1 contract (X1; Property 1); its planned V1.5 narrowing is spike SP-4 (tasks.md Phase 11): the intent ring's stream mirrors into ONE pre-allocated, sequentially-appended journal file — bounded segments, single-writer with fencing tokens, replayed on boot — closing the durability window to segment-fsync granularity without per-enqueue fsync cost. ScyllaDB's commitlog is the closest full analog (in-memory ring → sequential commitlog segments → replay on boot); the journal discipline (bounded recovery memory, growth-ratio acceptance property, content-hash schema pin, fencing) is R8b §A8b-6, already normative for the durable tier (Requirement 13). The two-tier enqueue contract (`enqueue` async at-most-once / `enqueue_sync` durable) is versioned per D6 and unchanged — SP-4 tightens the async tier's window, it does not change the API.

### PostgresBroker

Transactional enqueue in the caller's session (visible only on commit, removed on rollback — River semantics); batch `FOR UPDATE SKIP LOCKED` fetch; `COPY FROM` inserts for batches > 8; lease/ack/fail with redelivery on lapse; dead set (`max_dead = 10_000`, `dead_retention = 6 months`). Single-writer per queue via lease with a renewal timer decoupled from the work loop; acquisition by compare-and-set; fenced epochs (A8b-6.2/6.3). The journal discipline (append-only segments, bounded recovery memory, growth-ratio acceptance property, content-hash schema pin, durability dial `local | replicated | survivable`) applies to the durable tier's persistence behavior (Requirement 13; A8b-6).

### Executor

Comptime task table (`name_hash` → handler) dispatch — **SP-3-gated**: a comptime table of handlers dispatching by `name_hash` with zero heap allocation is the primary path; the documented fallback is boot-time registration (same mechanism as plugins), which is the maintained path regardless of SP-3's outcome (R6 X3; R10 §5). Handler signature survives the memory spelling: `Result[None, TaskError]`, no raises. Cooperative deadline token checked between steps; on miss the executor returns `Err(TaskError.DeadlineExceeded)`; lease lapse redelivers regardless of handler state (the documented no-force-kill asymmetry). Per-task-name concurrency caps enforced by the queue layer (fairness; Requirement 8).

Retry parking uses the sweet-scheduler per-core TimerWheel (the shared substrate; delayed retries are wheel timers). Handler default mode is `enqueue` (durable task) when starvation risk exists; inline reserved for fast jobs (R6 §B.5 risk 5 mitigation shared with the scheduler).

### Worker Mode

`sweet worker`: separate process, dedicated cores, drain per R4 S5 phases — stop-fetch → finish in-flight with lease renewal → ack/flush → exit within the sweet-lifecycle `services` budget. SIGQUIT fast-abort semantics are documented by the lifecycle spec (in-flight leases lapse → redelivered).

## Data Models

### Task Row (durable tier)

| Column | Type | Notes |
|---|---|---|
| task_id | u64 | monotonic per-producer + boot nonce |
| name_hash | u32 | dispatch key (comptime task table) |
| state | enum | `queued → running → done \| failed \| dead` |
| publish_scope | bounded bytes | canonical verified tenant and queue namespace, including a distinct single-tenant scope |
| idempotency_key | text, nullable | unique with publish_scope while present and state differs from `done` |
| intent_id | durable identifier | assigned once on acceptance, preserved across replay and never recycled for another intent |
| payload | bytea | envelope header + bytes (version-tagged) |
| attempt | u16 | incremented per delivery |
| lease_until | timestamptz | redelivery scan key |
| lease_generation | bigint | monotonic claim token checked on renewal, ack and failure |
| correlation | u64 | opaque correlation value. Store the full 128-bit trace ID separately for propagation |
| queued_at / completed_at | timestamptz | state-query surface (no result backend) |

### Ownership and Lifetimes (INV-M3 conformance)

| Object | Owner | Freed when |
|---|---|---|
| Intent-ring slot (header + payload bytes) | Ring | Reused after Commit_Batcher/executor consumes |
| Overflow payload block | Producing core's Block_Pool | Producer copies bytes into receiver storage, then frees on its own core (INV-M3) |
| Lease (fetched batch) | Executor / worker | ack / fail / lease lapse |
| Task row | PostgreSQL | dead-retention expiry (never silent drop) |
| Completion slot | Worker completion pool | Retire at final broker outcome. Request end only detaches the waiter. Check generation before delivery |
| Dead-set entry | PostgreSQL | retention window or replay |
| Scoped effect key, outcome and protected token | Durable effect ledger | replay horizon elapsed and outcome resolved, independent of dead-set retention |

## Invariants (normative)

- **INV-TK1 (owned dispatch):** no task intent, payload, or completion slot ever references a request arena after the producing request ends (T-2 resolution; INV-M3).
- **INV-TK2 (single writer):** at most one writer owns a queue's journal epoch at a time; superseded epochs' writes are evidence, never applied (A8b-6.3).
- **INV-TK3 (ack honesty):** a successful task requires an ack for its active lease. Lease lapse allows redelivery up to the dead-set threshold (Requirement 1.2).
- **INV-TK4 (bounded queues):** every queue structure in the task path is fixed-slot; no `List` growth on hot paths (A8b §3.5 fixed-slot rule; R5 defect ledger D2/D10 lesson).
- **INV-TK5 (window published):** every enqueue on the non-transactional path passes through a state whose durability is published (`enqueue_commit_lag_ms`) — no hidden durability (X1).

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — a formal statement bridging human-readable specifications and machine-verifiable correctness guarantees.* (House preamble.)

### Property 1: Crash Window and Commit Evidence (X1)

Record submitted IDs outside the crashing producer. After recovery verify every confirmed commit survives within the chosen durability policy. Reconcile uncertain IDs against broker state before retry. Pending depth and oldest age describe exposure. Commit latency alone omits intents lost before commit.

**Validates:** Requirements 2.3–2.5 (INV-TK5)

### Property 2: No Phantom Durability

*For any* `enqueue` inside a DB session that rolls back, no task row exists afterward; for a committing session, the task is visible to fetchers immediately after commit (River semantics, property test).

**Validates:** Requirement 2.1

### Property 3: At-Least-Once Redelivery

Expire a lease with an injected clock. At most one new worker claims the next generation. Its attempt increments and late acks for prior generations change no rows. An exhausted job moves to the dead set.

**Validates:** Requirements 1.2, 1.3, 6.3 (INV-TK3)

### Property 4: Idempotency-Key Dedup

For concurrent submissions with the same non-null publish key in one scope,
only one active intent wins. Duplicates return its task ID. A different tenant
or a new acceptance after completion gets a separate intent. Persist the
downstream key and protected provider token under the intent and effect
discriminator. Redelivery reuses that mapping, even after restart. Keep it
through the replay horizon and while any result is uncertain.

**Validates:** Requirements 3.1–3.4 and 13.9–11

### Property 5: Retry Ladder Shape

*For any* attempt n < max_attempts, the scheduled delay is drawn uniformly from `[0, min(600 s, 1 s × 2^n)]` (full jitter), and exhaustion moves the task to `dead` with `on_dead` handlers invoked.

**Validates:** Requirements 4.1, 5.1–5.2

### Property 6: Dead Set Boundedness

*For any* workload, the dead set never exceeds `max_dead` entries or `dead_retention` age, and replay removes the entry it replays.

**Validates:** Requirement 5.1, 5.3

### Property 7: Payload Isolation (T-2)

*For any* task enqueued from a request, a debug scan finds no task payload or intent bytes residing in (or pointing into) any request-arena range after the producing request's arena reset (sweet-memory P-M8 harness pattern extended to task slots).

**Validates:** Requirements 11.1–11.4 (INV-TK1)

### Property 8: Fenced Recovery

*For any* simulated writer crash and takeover, the superseded writer's post-lapse writes are recorded as evidence and never applied to queue state; recovery memory is bounded by one segment-page buffer regardless of journal size.

**Validates:** Requirements 13.1–13.5 (INV-TK2)

### Property 9: Zero-Alloc Dispatch (SP-3)

*For any* 10^6 dispatch lookups through the comptime task table, the allocation-counting harness measures 0 heap allocations, and an unknown `name_hash` returns `Err(TaskError.UnknownTask)` without allocation (SP-3 acceptance criteria; fallback: boot-time registration meets the same property).

**Validates:** Requirement 14 of tasks.md gate; NFP Performance 1 (INV-TK4)

### Property 10: Expiry during claim

With five milliseconds left at the store and eight milliseconds elapsed
on the worker since it began the claim, the task is already ineligible.
Repeat at equality and across a quota wait. Each expired attempt records
`expired_before_dispatch` and issues zero provider calls. On redelivery
obtain a fresh remaining interval against the original durable expiry.

**Validates:** Requirement 13.10

## Non-Goals

1. **Exactly-once execution** — documented non-goal; idempotency keys are the defense (A8b-6.6)
2. **Result backend** — V2 behind `ResultBackend` trait (Requirement 10)
3. **Redis/NATS broker adapters** — V2 unless the Requirement 14 gate promotes them (DR-28)
4. **Priorities** — V2 (R6 §A.4)
5. **WAL fallback for broker-outage buffering** — V2 (R6 §A.4)
6. **Temporal-class durable execution** — V3+ study (four-service operational weight documented, R6 §A.1 finding 1)
7. **Idle-core work stealing** — V2+; breaks process isolation (R6 §A.1 finding 7)
8. **Force-kill of a running handler** — no child-process model; cooperative deadline + lease lapse is the whole story (Requirement 6.4)

## Evidence & Traceability

- **Primary sources:** `docs/research/06-runtime-services.md` §A.3 (spec draft + envelope/trait sketches), §A.4 (V1 slice), §A.5/X1/X5 (risks), §7 E2/E5 (experiments); `docs/research/08b-platformatic-perf-engineering.md` §3.3 (A8b-5/6/7); `docs/research/02-memory-architecture.md` §2.3 (hop table) and INV-M3.
- **Synthesis decisions:** DR-10 (merge + at-most-once caveat normative), DR-20 (SP-3 gate), DR-28 (deferrals + Redis promotion trigger), R10 §3.0 N3 (source list), R10 §8 T-2 (payload placement — resolved and encoded here, Requirement 11 + design TaskIntent), R10 §8 T-5 (Commit_Batcher rename), R10 §5 SP-3 (acceptance criteria reproduced in tasks.md), R10 §6 Steps 2/9 (gate and ordering), R10 §7 risk 7.
- **Spec-freeze gate:** SP-3 must pass — or its documented fallback be selected in writing — before this spec freezes (R10 §5 gate rule). The zero-metaprogramming fallback (boot-time registration) is spec-complete either way.
