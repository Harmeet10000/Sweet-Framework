# Requirements Document: Sweet Tasks

**Recorded SP-3 decision.** Under [S1](../sweet-api-framework/mojo-stability.md),
validate the handler registry at startup and freeze dispatch entries before accepting jobs.
This selects the documented baseline for design. Compile-time alternatives and
their criteria below are conditional on later admission. No spike has passed.

## Introduction

This document specifies the background-task queue for the sweet framework: a two-tier durability design combining (1) a zero-allocation in-process `TaskIntent` ring for fire-and-forget work — **documented at-most-once** — and (2) a durable Postgres-backed queue over the mojo-orm pool (River model: transactional enqueue, lease/ack, retries with full jitter, dead set) behind a `Broker` trait. The spec supersedes master-spec Component 9 and Req 20.7 (those become pointers at the amendment pass; R10 §3.3 TQ-1).

Two synthesis resolutions are encoded normatively here: (a) the task-intent payload placement (R10 §8 T-2) — the intent ring slot carries the fixed header **plus the payload bytes** (copied at enqueue), with a producing-core Block_Pool overflow path; `payload_off` never references the request arena (R2 INV-M3); and (b) the at-most-once durability window of the intent ring (R10 §3.1.3 item d; R6 X1) — stated as a published metric, an explicit `enqueue_sync()`, and loud documentation, not hidden. Broker/perf refinements from R8b (A8b-5 produce batching, A8b-6 journal discipline, A8b-7.2 wire parsing) are merged per R10 §3.0 N3. Redis/NATS broker adapters, priorities, and result backends are explicit V2 deferrals with triggers (DR-28).

**Source precedence:** house-format encoding of `docs/research/06-runtime-services.md` §A.3 + §A.4 (R6), refined by `docs/research/08b-platformatic-perf-engineering.md` §3.3 (A8b-5/6/7), approved for merge by R10 §3.0 item N3 / decision DR-10. Source requirement numbering (R6 §A.3 requirements 1–10) is preserved as Requirements 1–10.

## Glossary

- **TaskIntent**: fixed-capacity slot owning its encoded header and inline payload or a producer-local overflow handle on the producer core's intent ring
- **Intent_Ring**: per-core SPSC ring of task intents (small-task default: header + payload bytes in slot)
- **TaskHeader**: fixed 40-byte wire header in network byte order without alignment padding (`[magic u16][version u16][flags u16][name-hash u32][task-id u64][correlation u64][attempt u16][lease-ms u64][payload-len u32]`; gRPC length-prefix precedent)
- **Broker**: trait over queue backends; V1 impls: MemoryBroker (ring), PostgresBroker (durable)
- **Commit_Batcher**: per-core batcher that commits intent-ring batches to the durable broker (renamed from "flusher" per R10 §8 T-5 to avoid confusion with the logger Flusher)
- **Lease**: time-bounded ownership of a fetched task; expiry without ack triggers redelivery
- **Ack / Nak**: explicit post-execution completion / failure verbs (NATS JetStream four-verb interface)
- **Dead_Set**: bounded store of exhausted-attempt tasks with retention, hooks, and replay (Sidekiq DeadSet model)
- **Full_Jitter**: retry delay = uniform random in `[0, min(cap, base × 2^attempt)]` (AWS evidence via R4 A6)
- **Soft_Deadline**: cooperative deadline token checked by the handler between steps; no force-kill exists
- **Durability_Dial**: per-queue setting `flush: local | replicated | survivable` with documented failover gap (A8b-6.5)
- **Fencing_Token**: epoch token making a superseded writer's writes evidence, never applied (A8b-6.3)
- **Idempotency_Key**: optional unique task key with publish-side dedup (JetStream `Nats-Msg-Id` precedent)
- **Growth_Ratio**: published two-point acceptance property: journal/WAL bytes × N ⇒ RSS × f(N), f « N (A8b-6.1)

## Requirements

### Requirement 1: Delivery Semantics

**User Story:** As an application developer, I want honest, explicit delivery semantics per tier, so that I never discover duplicate or lost execution from production behavior.

**Source:** R6 §A.3 requirement 1; R6 X5; DR-10 at-most-once caveat (normative).

#### Acceptance Criteria

1. THE DB queue SHALL provide at-least-once execution with explicit post-execution ack
2. On expiry without ack, redeliver within the attempt limit or move to the dead set
3. THE documentation SHALL state that a task which completed but did not ack before lease expiry may run again
4. THE in-process intent ring SHALL be documented at-most-once (lost on process exit) and SHALL carry `flags.durable = 0` in its envelope
5. Exactly-once execution SHALL be a documented non-goal; apply the separate publish and execution safeguards of Requirement 3
6. THE documentation SHALL adopt Sidekiq-grade warning wording about at-least-once execution (R6 X5 mitigation)

### Requirement 2: Enqueue and the Durability Window

**User Story:** As an application developer, I want transactional enqueue on the durable tier and an honestly published durability window on the fast tier, so that I can choose per task whether a crash may lose it.

**Source:** R6 §A.3 requirement 2; R6 X1 (normative per DR-10); A8b-5 (produce path).

#### Acceptance Criteria

1. WHEN `enqueue` is called inside a DB session, THE PostgresBroker SHALL insert the task row in the caller's transaction (River semantics: visible only on commit, removed on rollback)
2. WHEN enqueue is called outside a session, THE producer SHALL batch via the per-core intent ring, and THE Commit_Batcher SHALL commit batches (`COPY FROM` for batches > 8 [design, River batch-insertion precedent])
3. Report `enqueue_commit_lag_ms` for confirmed commits and separate pending count and oldest pending age. The lag histogram cannot contain lost jobs
4. THE framework SHALL provide an explicit `enqueue_sync()` that returns a confirmed receipt only after commit. Suspend the operation without blocking a reactor thread. Reject waiting on the caller’s still-open transaction. Distinguish local acceptance, transaction staging, confirmed commit and an unknown commit outcome after timeout
5. THE getting-started documentation SHALL state the at-most-once window of intent-ring enqueues as the first-class caveat it is (R6 X1: "the single most likely 'sweet lost my task' report")
6. THE produce path SHALL batch with linger: `linger_ms` (default 0 = off; 5–10 ms for throughput profiles [design]), `batch_max_bytes` (default 256 KiB), and an in-flight accumulation cap so faster-than-storage producers grow batches, not request counts (A8b-5.1)
7. Batching SHALL key on a settings tuple (delivery guarantee, compression, ordering mode); incompatible sends SHALL flush before enqueueing (A8b-5.2). V1 uses identity encoding. Reject unavailable codecs at configuration time per [N1](../sweet-api-framework/native-migration.md).
8. WHEN ordering semantics are enabled per partition, THE broker SHALL serialize in-flight operations per partition via tail-waiter chains with depth-1 in-flight (A8b-5.4)
9. EACH batch completion SHALL fan out to waiting producers by computing per-task results arithmetically where the protocol allows; a bounded worker pool owns completion slots through broker retirement. Cancellation detaches the waiter. A late result checks slot generation and cannot access a request arena. See the [lifetime experiment](../experiments/README.md)
10. The V1 at-most-once window (criteria 3–5) SHALL remain unchanged in this contract version (versioned per D6); spike SP-4 — a mini-WAL durability upgrade (ONE pre-allocated, sequentially-appended journal file, bounded segments, single-writer with fencing tokens, replayed on boot; R8b §A8b-6; design.md "Durability upgrade path (V1.5)") — is the planned V1.5 mechanism narrowing the window; SP-4 tightens the async tier's window and SHALL NOT change the two-tier enqueue API **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28

### Requirement 3: Idempotency

**User Story:** As an application developer, I want an optional idempotency key with publish-side dedup, so that retries can avoid publishing another active job.

**Source:** R6 §A.3 requirement 3; R6 X5; A8b-6.6.

#### Acceptance Criteria

1. THE queue SHALL scope the optional `idempotency_key` to the verified tenant and queue namespace. Enforce uniqueness for non-null keys while state differs from `done`. Each newly accepted task SHALL receive a distinct durable intent ID, even when a publisher reuses a completed task’s key. Duplicate returns, retries and replay preserve the original intent ID.
2. WHEN a conflicting insert occurs, THE broker SHALL return `Ok(duplicate)` with the existing task id (publish-side dedup, JetStream `Nats-Msg-Id` precedent)
3. Publish deduplication SHALL be distinguished from execution safety. On redelivery the same row may run again. Require idempotent handlers or a durable business key enforced atomically with the effect, including downstream APIs where relevant
4. Before external dispatch persist a stable downstream key per effect. Frame the verified scope, durable intent ID and effect discriminator using [TenantScope framing](../sweet-tenancy/design.md#tenantscope) under TEN-02. Exclude attempt and clock. A reusable publish key alone cannot identify an intent. Preserve any additional business-level uniqueness constraint across separate intents. Persist any returned provider idempotency token securely and reuse it under the same scope on permitted retries. Preserve this mapping through replay and unresolved outcomes. Apply RES-03-G before resending after ambiguity.

### Requirement 4: Retries

**User Story:** As an application developer, I want exponential backoff with full jitter and a dead-set escape, so that retry storms cannot hammer a recovering dependency.

**Source:** R6 §A.3 requirement 4 (absorbs master-spec Req 20.7 per R10 §3.3 TQ-1).

#### Acceptance Criteria

1. THE default retry policy SHALL be `max_attempts = 5`, exponential backoff with **full jitter**, base 1 s, cap 600 s (Celery `retry_backoff_max` default)
2. Per-task overrides SHALL be declared via the validated task table
3. THE jitter SHALL be true full jitter (uniform over the computed window) — deterministic pseudo-jitter is a defect class (R4 A6 evidence)

### Requirement 5: Dead Letter

**User Story:** As an operator, I want a bounded dead set with hooks, replay, and inspection, so that exhausted tasks are visible and recoverable instead of silently dropped.

**Source:** R6 §A.3 requirement 5.

#### Acceptance Criteria

1. WHEN attempts are exhausted, THE task SHALL move to `dead` state with `max_dead = 10_000` and `dead_retention = 6 months` defaults (Sidekiq DeadSet)
2. THE framework SHALL invoke registered `on_dead` handlers (Sidekiq `death_handlers` precedent)
3. THE framework SHALL expose replay and inspect APIs on the admin socket

### Requirement 6: Deadlines and Leases

**User Story:** As an application developer, I want cooperative deadlines and lease-based safety nets, so that stuck tasks convert into bounded duplicate work instead of infinite stalls.

**Source:** R6 §A.3 requirement 6; R6 §A.1 finding 5.

#### Acceptance Criteria

1. Every task SHALL declare `soft_deadline_ms` (cooperative check token) and `lease_ms` (default 30 min for the DB queue)
2. WHEN a handler misses its soft deadline, THE executor SHALL return `Err(TaskError.DeadlineExceeded)` at the next check point
3. On lease lapse, permit redelivery within the retry policy. Each claim increments a lease generation. Renew, ack and fail SHALL compare task ID, current lease generation and active lease atomically. Stale attempts cannot modify a newer claim
4. THE documentation SHALL document the no-force-kill asymmetry versus Celery's process-kill model — the single biggest semantic difference for migrating users

### Requirement 7: Worker Mode

**User Story:** As an operator, I want a separate worker process mode with budgeted drain, so that task execution is process-isolated from the HTTP fleet and shutdowns are clean.

**Source:** R6 §A.3 requirement 7; R6 §A.1 finding 7; R4 S5 drain phases.

#### Acceptance Criteria

1. THE CLI SHALL provide `sweet worker` (separate process, dedicated cores) draining in R4 S5 phases: stop-fetch → finish in-flight with lease renewal → ack/flush → exit within budget
2. In-process execution SHALL be opt-in (`tasks.mode = "inline" | "worker"`); the default SHALL be `"worker"` when a durable broker is configured
3. Idle-core local execution (work stealing into HTTP cores) SHALL NOT be implemented in V1 (R6 §A.1 finding 7; V2+ item)

### Requirement 8: Fairness

**User Story:** As an operator, I want per-task-name concurrency caps owned by the queue layer, so that one task type cannot starve the pool.

**Source:** R6 §A.3 requirement 8; R6 §A.1 finding 3.

#### Acceptance Criteria

1. THE executor SHALL enforce per-task-name concurrency caps (apscheduler `max_instances` analog) so one task type cannot starve the pool
2. THE queue layer SHALL own fairness — not the executor (Celery prefetch-starvation caveat; `rate_limit` is per-worker and the queue must not replicate that confusion)

3. Partition eligible work by tenant and class under explicit capacity limits. Charge claimed, prefetched and unacknowledged work. V1 rotates bounded service shares across eligible tenants without priority fields. V2 priority classes require distinct queues and separately budgeted worker capacity. Where priorities are enabled, reserve a minimum share for lower classes or use bounded aging with deterministic ties. No strict-priority-only policy.
4. Declare maximum dwell or counted shedding per class. Under sustained saturation by one tenant, an eligible second tenant receives its configured share or an explicit refusal within that bound. Never select work beyond the consumer's safe claim capacity.
5. Bound the scheduling table itself. Reject new partitions at capacity, without merging tenants or evicting active claims. Export aggregate starvation counters and per-class oldest age, never dynamic tenant labels.

### Requirement 9: Observability

**User Story:** As an operator, I want queue depth, lease, dead, and lag metrics on per-core cells, so that task-queue health is observable with the same contracts as the rest of the framework.

**Source:** R6 §A.3 requirement 9; R6 §A.5 E5; observability spec M5/M9.

#### Acceptance Criteria

1. THE queue SHALL expose queue depth, lease-expired count, dead count, `enqueue_commit_lag_ms`, and per-core executor utilization as metrics per the observability spec (per-core cells, scrape merge)
2. THE durability-window experiment (R6 E5: p50/p99 `enqueue_commit_lag_ms` at batch sizes 1/8/64 under 10k req/s enqueue load) SHALL be committed and its output documented
3. Configure bounded alarm windows and thresholds for p99 enqueue commit lag, lease expiry rate and sustained excess of arrivals over successful service. Alert separately on dead-letter growth even at flat depth. Count new dead letters before retention or redrive can hide them. Depth alone cannot establish a stall.

### Requirement 10: No Result Backend in V1

**User Story:** As an application developer, I want task state via the queue itself, so that no promise-style backend inflates the V1 operational surface.

**Source:** R6 §A.3 requirement 10; R6 §A.1 finding 8.

#### Acceptance Criteria

1. Result retrieval SHALL be by task-state query (`queued → running → done | failed | dead` rows readable via the DB queue)
2. A promise-style result backend SHALL NOT be built in V1; it is V2 behind a `ResultBackend` trait

### Requirement 11: Task Payload Memory Discipline

**User Story:** As a framework developer, I want task payloads to live in ring slots or pool blocks — never in request arenas, so that a drained request can never corrupt a queued task.

**Source:** R10 §8 T-2 (resolved tension — normative encoding); R2 §2.3 hop table + INV-M3; R6 §A.1 finding 6 (Sidekiq serialization discipline).

#### Acceptance Criteria

1. THE intent-ring slot SHALL carry the fixed `TaskHeader` **plus the payload bytes** copied at enqueue (small-task default)
2. WHEN a payload exceeds the slot capacity, THE overflow path SHALL allocate from the producing core's Block_Pool; the producer copies into receiver-owned storage before handoff and reclaims its own block per INV-M3
3. `payload_off` SHALL reference the intent-ring slot or the pool block — NEVER an offset into the request arena
4. Payloads SHALL follow the Sidekiq discipline (identifiers and scalars, not object graphs): no embedded pointers into any sender-owned memory
5. Cross-core task dispatch SHALL be an owned transfer or a copy into receiver-owned storage (INV-M3; R2 §2.3 "Request → background task" hop)

### Requirement 12: Wire Parsing Discipline

**User Story:** As a framework developer, I want broker wire parsing that never scans payload bytes for delimiters and always copies variable-size payloads out of the network buffer, so that protocol fast paths cannot corrupt memory.

**Source:** R8b A8b-7.2 (merged with N3 per R10 §3.0); R2 INV-M5.

#### Acceptance Criteria

1. WHERE a broker protocol guarantees in-order processing, THE client SHALL correlate responses by FIFO order and SHALL carry an opaque token mirrored by the server as a defensive desync check (A8b-7.1)
2. THE response parser SHALL be an incremental two-state machine (line/frame) that never scans payload bytes for delimiters
3. THE parser SHALL copy variable-size payloads out of the network buffer (memcached `STATE_VALUE` discipline = R2 INV-M5)
4. WHEN sharding across broker nodes is implemented, THE client SHALL use consistent hashing with deterministic ring construction (tie-break by node index) and SHALL NOT rehash keys away from a down node (A8b-7.3)

**Wire gate.** Encode fields individually. The [layout check](../experiments/verify.py)
uses `!HHHIQQHQI`. A native struct size is not a wire layout. Reject unknown versions,
invalid lengths and duplicate 32-bit name hashes before dispatch. Bind the table
to the versioned registry so a retired hash cannot silently resolve to another task.

### Requirement 13: Journal and Recovery Discipline

**User Story:** As an operator, I want the durable tier's journal behavior specified as bounded-memory, fenced, and schema-pinned, so that recovery after a crash or upgrade is deterministic and honest about its gap.

**Source:** R8b A8b-6 (merged with N3 per R10 §3.0).

#### Acceptance Criteria

1. THE durable journal SHALL be append-only segments written streaming; peak recovery/consume memory SHALL be bounded by one segment-page buffer, not journal size
2. THE spec SHALL publish the two-point growth ratio (journal × N ⇒ RSS × f(N), f « N) as an acceptance property; the evidence shape is sqlite-js-stream's 4.1× WAL / 1.22× RSS [measured] (A8b-6.1)
3. Queue ownership SHALL be single-writer via a lease with a renewal timer decoupled from the work loop; acquisition SHALL use conditional writes or an equivalent compare-and-set (A8b-6.2)
4. Ownership transfer SHALL be fenced: a superseded writer's writes to the old epoch are recorded as evidence, never applied (A8b-6.3)
5. THE journal header SHALL pin the task-payload schema/version by content hash; replay after upgrade with a mismatched pin SHALL fail loudly (A8b-6.4)
6. EACH queue SHALL declare a durability dial: `flush: local | replicated | survivable`, with the documented failover gap (the last interval before a crash is lost) stated, not hidden (A8b-6.5)
7. THE consume path SHALL be pull-based over arena-batched fetches with an explicit `min_bytes`/`max_wait` fetch shape (kafka consumer defaults minBytes=1, maxBytes=50 MB, maxWaitTime=5 s are cited starting points [measured defaults, not sweet constants]) and SHALL NOT prefetch beyond the consumer arena's capacity (A8b-6.7)

8. During [deployment skew](../sweet-lifecycle/requirements.md), exercise old and new workers against each supported payload. Resolve the exact schema pin first. Unknown versions or hashes go to quarantine with a reason, without dispatch. Journal recovery may not skip a corrupt record.
9. Commit the intent, scoped effect identity, immutable fingerprint and [AUTH-21 execution envelope](../sweet-auth/design.md#89-executionidentity-and-independent-freshness-proofs-auth-2021) together. Retry and redelivery preserve the first three and allocate a fresh attempt ID. Re-authorize at claim and before each effect. Quarantine an absent or malformed envelope. Denial is terminal. Unavailable freshness evidence permits bounded waiting only, never an implicit worker grant.
10. TTL is independent of handler and lease timeouts. Persist expiry against the durable store clock. Return remaining TTL at claim, conservatively anchor it to the worker's monotonic time **before** that round trip, and clamp by the local deadline. Never compare raw monotonic stamps across hosts. Recompute on redelivery. Check before every dispatch and after quota waits. Expiry dead-letters with `expired_before_dispatch` and makes no provider call.
11. For an ambiguous external effect keep the same identity and reconcile before any further send. Expiring a job cannot erase an uncertain claim. Retain deduplication state through the replay horizon and until ambiguity resolves, whichever is later. If the retained-effect budget fills, stop admitting work that needs it and report saturation. Dead-set eviction cannot free a live effect record. [Events](../sweet-events/requirements.md) owns atomic publication and inbox processing.

### Requirement 14: Durable Tier Throughput Gate

**User Story:** As an owner, I want the PostgresBroker held to a measured throughput gate with an explicit escape hatch, so that the durable tier's cost is a decision, not a discovery.

**Source:** R6 §A.5 risk 2; R6 §7 E2; DR-28 Redis promotion trigger.

#### Acceptance Criteria

1. THE PostgresBroker SHALL use batch `FOR UPDATE SKIP LOCKED` fetches and `COPY FROM` inserts
2. THE committed experiment SHALL measure durable tasks/s/core on localhost PG via the mojo-orm native wire transport against the ≥ 2,000 tasks/s/core [est. target] goal, with p99 < 5 ms fetch
3. WHEN the gate fails (fetch cannot hold ≥ 1,000 durable tasks/s/core with p99 < 5 ms), THE Redis adapter SHALL be promoted from V2 to V1 per the DR-28 trigger

## Deferred to V2 (with triggers)

1. **Redis / NATS broker adapters** — V2; promoted to V1 only if the Requirement 14 PG-throughput gate fails (DR-28; R6 §7 E2)
2. **Result backend** — V2 behind a `ResultBackend` trait (Requirement 10)
3. **Priorities** — V2 (R6 §A.4; Redis n-lists emulation evidence shows the trap to avoid)
4. **WAL fallback for broker-outage buffering** — V2 (historical mmap WAL proposal in `1109985:docs/rough_plan_server.md`; R8b durable-workflows findings may refine it; R6 §A.4)
5. **Cross-node worker leases beyond the DB row lock** — V2 (R6 §A.4)
6. **Temporal-class durable execution** — V3+ study item; the four-service operational weight is the documented reason (R6 §A.1 finding 1)

### Queue progress and cancellation

Apply [M12](../sweet-observability/requirements.md) to intent rings, commit batches,
ready queues and lease waiters. Record `*_oldest_age_ms` alongside depth, including
reserved capacity. Under [P-S11](../sweet-scheduler/design.md), detach a cancelled
waiter once. A cancelled commit waiter supplies no evidence of rollback. Preserve the
operation ID for later resolution. On shutdown, account for every queued item by
completion, durable transfer or explicit loss within the owning budget.

## Non-Functional Requirements

### Performance

1. THE intent-ring enqueue SHALL be allocation-free on the producer core [design; R6 §A.4 slice 1]
2. THE durable-tier throughput SHALL meet the Requirement 14 gate or trigger its escape hatch
3. THE produce path SHALL batch by the linger settings (Requirement 2.6) with hard caps as constants, not drifting knobs (A8b-5.1; R8b R-P4)

### Reliability

1. THE durable queue SHALL survive process restart with at-least-once semantics (lease/ack; Requirement 1)
2. Journal recovery SHALL be bounded by one segment-page buffer of memory regardless of journal size (Requirement 13.1)
3. A superseded writer's partial writes SHALL never be applied (fencing; Requirement 13.4)

### Security

1. Task payloads SHALL be length-prefixed and bounds-checked before any copy (envelope discipline; Requirement 11)
2. Admin-socket replay/inspect endpoints SHALL sit behind the admin plane's auth posture (sweet-lifecycle X7 rule: V1 fs-perms)

### Compatibility

1. THE implementation SHALL compile with Mojo 1.3.0 stable under the current pin (Principle I, stable channel per DR-01): `def`, `(imm)/mut/var/out/deinit/ref`, `Pointer`, `StringSpan`, `alloc(Layout)`, `Array`, `length`
2. THE envelope SHALL be version-tagged for rolling upgrades (`version u16`; R8a T1 discipline)
3. The durable tier SHALL run on PostgreSQL via the mojo-orm native wire transport (mojo-orm A5)

### Maintainability

1. The comptime task-table registry is spike-gated: SP-3 must pass (or its documented fallback be selected in writing) before this spec freezes (R10 §5 gate rule DR-20)
2. The zero-metaprogramming fallback (boot-time registration, same mechanism as plugins) SHALL remain a maintained path regardless of SP-3's outcome (R6 X3 mitigation)

## Evidence & Traceability

- **Primary sources:** `docs/research/06-runtime-services.md` §A.1–A.5 (findings, comparison, spec draft requirements 1–10, V1 slice, risks) and §6 X1/X5 (risk register); `docs/research/08b-platformatic-perf-engineering.md` §3.3 (A8b-5 produce path, A8b-6 journal & recovery, A8b-7 wire discipline).
- **Synthesis decisions:** DR-10 (new spec, at-most-once caveat normative), DR-20 (SP-3 freeze gate), DR-28 (Redis/NATS + result backend + WAL deferrals with triggers), R10 §8 T-2 (payload placement resolution — encoded as Requirement 11 and design.md TaskIntent), R10 §8 T-5 (commit-batcher rename), R10 §7 risks 7 (durability window — this spec is the named owner), R10 §6 Steps 2 and 9 (spike gate; implementation ordering: timer wheel → broker).
- **Cross-references:** sweet-memory (INV-M3 ownership law; Block_Pool overflow path), sweet-scheduler (delayed retries park on the per-core timer wheel), sweet-lifecycle (worker drain budgets; admin-socket dead-set endpoints), sweet-observability (M5/M9 gauge and self-metric contracts), mojo-orm amendments A5/A8 (native wire transport, pool checkout — MERGE-B).

## Application delivery profiles (draft)

> **Finalized · 2026-12-19 · Decision 10.** Applications choose notification
> content, recipients and preferences. Sweet supplies durable scheduling,
> deduplication, rate limits and reconciliation for uncertain delivery.
>
> [`INV-TK3`](../../../verification/registry/invariants.json) covers the
> lease check on acknowledgement. The [Requirement 3 provider replay](tasks.md#external-effects-expiry-and-queue-alarms-requirements-3-93-and-13911)
> still needs to show reconciliation after a lost acknowledgement when the
> provider lacks deduplication.

**Payloads.** Reject payloads exceeding the queue's byte cap before commit. An
application may explicitly replace a larger payload with a bounded immutable
reference under the [events contract](../sweet-events/requirements.md). Store
and authorize the object first, cover the replay horizon and reclaim orphaned
objects if enqueue fails. A missing reference never counts as a completed job.

**Notifications.** The application owns recipients, preferences, suppression and
channel adapters. Within this profile, persist one intent and expand it into distinct
recipient/channel effects. Deduplicate by scoped intent, recipient and channel through
the retry window. Recheck preferences, authority, TTL, channel size and quotas before
delivery. Record suppression without exposing recipient details. Use RES-14 with
bounded attempts and explicit delivered, failed, suppressed, expired and uncertain
outcomes. Distinguish provider acceptance from proof of recipient delivery.

Aggregate digest windows in durable storage. Atomically seal a window and commit its
outgoing intent with a single dedupe key. A crash before sending must leave it
recoverable. Only an explicitly loss-tolerant at-most-once class may use volatile
aggregation. At capacity defer within TTL or shed with a counted reason. No
framework-owned notification service or channel SDK is required.

## Architectural review

### Delivery (Requirements 3, 4, 6.1–6.3, 13.10)

- **Identity** — Task identity survives redelivery. Each claim advances the lease generation.
- **Authority** — Atomically compare task ID, generation and active lease on renew, ack and fail. Check TTL separately from cooperative deadlines.
- **Ownership** — The store owns claim state. The worker owns the running attempt and its local resources.
- **Lifetime** — Lease lapse permits redelivery. Keep old attempt storage until its handler and delayed users finish, even after the store rejects its ack.
- **Evidence (hypothetical counterexample)** — After a second claim, a late first ack removes the newer claim.

### Payload transfer (Requirements 2, 11.1–11.5, 12)

- **Identity** — The header and copied payload describe the same intent across the handoff.
- **Authority** — Validate wire bounds before copying and resolve offsets only against the owning slot or block.
- **Ownership** — The producer copies into the ring or uses its own overflow block and copies into receiver storage before handoff.
- **Lifetime** — Release producer overflow after copy. Reuse the slot only once the consumer has finished reading or taken its own copy for delayed processing.
- **Evidence (hypothetical counterexample)** — A delayed consumer sees different payload bytes after the enqueueing request resets.
