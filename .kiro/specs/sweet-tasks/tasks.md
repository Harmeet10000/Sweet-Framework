# Implementation Plan: Sweet Tasks

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) · implementation held.** Only design,
external verification and observation of existing artifacts are active. All Mojo work
below, including spikes, waits for per-API stable evidence.

## Overview

The SP-3 baseline is selected in writing. The contract is to validate the handler registry at startup and freeze dispatch entries before accepting jobs.
Design the shared timer wheel before retry parking. Keep the public constructor
unchanged if a future specialization qualifies. Task 1 retains the criteria for
that optional optimization and does not block the design of task 2 onward.

## Implementation Strategy

**Key Principles:**
- Gate before build: SP-3 passes — or its documented fallback is selected in writing — before Phase 3+ (R10 §5 gate rule, DR-20)
- Every queue structure is fixed-slot (INV-TK4); any `List` growth on a hot path is a defect
- The at-most-once window is measured and published before worker mode ships (X1 is a release gate, not documentation debt)
- Property tests validate universal correctness; fault-injection tests validate the crash windows
- The zero-metaprogramming fallback path (boot-time registration) is kept compiling in CI regardless of SP-3's outcome

**Performance Targets:**
- Intent-ring enqueue: 0 heap allocations (producer core)
- Durable tier: ≥ 2,000 tasks/s/core [est. target]; hard gate ≥ 1,000/s/core with p99 < 5 ms fetch
- Retry ladder: full jitter, base 1 s, cap 600 s, max_attempts 5

## Tasks

- [ ] 1. Deferred optimization SP-3 comptime task-table registry (R10 §5; R6 §A.5 risk 5)
  - [ ] 1.1 Build the 100-entry comptime table both ways: comptime list of function values vs parametric tuple; document the failing encoding with the compiler diagnostic if one fails (this answers R1 §5.4 empirically)
    - _Requirements: Design Components → Executor; DR-20_
  - [ ] 1.2 Dispatch 10^6 lookups through the allocation-counting harness; record hash-lookup cost
    - **Acceptance (SP-3):** both encodings compile or the failure is documented; dispatch = 0 heap allocations; unknown-task lookup returns `Err(TaskError.UnknownTask)` without allocation; handler signature is `Result[None, TaskError]` with no raises
  - [ ] 1.3 Record the outcome (primary path vs fallback) in a written note; either outcome unblocks the freeze, silence does not
    - _Requirements: NFP Maintainability 1–2_
  - [ ] 1.4 Verify the constructor-swap invariant: the comptime and zero-metaprogramming fallback implementations SHALL present the identical user-facing API shape; the spike outcome swaps the constructor only — user code SHALL NOT change between outcomes
    - **Proven pattern:** boot-time registration into a hash map — pre-comptime framework precedent, the Fastify plugin registry (R8a §3.2) **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28

- [ ] 2. Foundation: envelope and intent ring
  - [ ] 2.1 Implement `TaskHeader` (fixed 40-byte big-endian wire layout, magic/version/flags/name_hash/task_id/correlation/attempt/lease_ms/payload_len) with encode/decode round-trip tests
    - _Requirements: 11.1, NFP Compatibility 2_
  - [ ] 2.2 Implement the fixed-slot SPSC `IntentRing` with payload bytes copied into the slot (small-task default) and the Block_Pool overflow path on the producing core
    - _Requirements: 11.1, 11.2, 11.3_
  - [ ]* 2.3 Write property test: payload isolation — after the producing request's arena reset, a debug scan of all intent slots and overflow blocks finds no request-arena-range bytes or pointers
    - **Property: Task payloads never reside in or reference request arenas (T-2)**
    - **Validates: Requirements 11.1–11.4; Design Property 7**
  - [ ] 2.4 Implement `enqueue_sync()` completion slots (suspend until commit, detach on cancellation and retire on broker completion)
    - _Requirements: 2.4_

- [ ] 3. Commit batcher (durable path)
  - [ ] 3.1 Implement the per-core `Commit_Batcher` with `linger_ms` (default 0), `batch_max_bytes` (default 256 KiB), and the in-flight accumulation cap; settings-tuple keying with flush-before-enqueue on incompatible settings
    - _Requirements: 2.6, 2.7_
  - [ ] Test unknown commit outcomes, stale generations after slot reuse, hash collisions and late ack after lease reassignment. Verify no double enqueue and no stale mutation.
  - [ ] 3.2 Implement batch-completion fan-out to parked completion slots (arithmetic per-task results where the protocol allows)
    - _Requirements: 2.9_
  - [ ] 3.3 Publish `enqueue_commit_lag_ms` per the observability spec (per-core cell)
    - _Requirements: 2.3, 9.1_
  - [ ] 3.4 Run the durability-window experiment (R6 E5): p50/p99 lag at batch sizes 1/8/64 under 10k req/s enqueue load; document the window and pick the batch-size default from the output
    - **Acceptance (X1):** the window is measured, published, and stated in getting-started docs
    - _Requirements: 2.5, 9.2_

- [ ] 4. Checkpoint — envelope, ring, batcher, and the X1 window all verify
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 5. PostgresBroker (durable tier)
  - [ ] 5.1 Implement transactional enqueue in the caller's DB session (River semantics: visible on commit, removed on rollback)
    - _Requirements: 2.1_
  - [ ] 5.2 Implement batch `FOR UPDATE SKIP LOCKED` fetch (batch 10) and `COPY FROM` inserts for batches > 8 over the mojo-orm native wire transport
    - _Requirements: 14.1_
  - [ ] 5.3 Implement lease/ack/fail with renewal timer decoupled from the work loop; compare-and-set acquisition; fenced epochs (superseded writes = evidence)
    - _Requirements: 13.3, 13.4_
  - [ ] 5.4 Enforce the scoped partial index, preserve the winning intent on duplicate return and commit the effect mapping before dispatch
    - _Requirements: 3.1–3.4, 13.9–11_
  - [ ] 5.5 Implement the durability dial (`flush: local | replicated | survivable`) with documented failover gap, and the content-hash schema pin with loud replay failure on mismatch
    - _Requirements: 13.5, 13.6_
  - [ ] 5.6 Run the throughput gate (R6 E2): ≥ 2,000 tasks/s/core [est. target] on localhost PG; if fetch cannot hold ≥ 1,000/s/core at p99 < 5 ms, file the DR-28 Redis-promotion trigger
    - _Requirements: 14.2, 14.3_
  - [ ]* 5.7 Write property tests: phantom-durability (rollback removes; commit exposes) and at-least-once redelivery (injected clock: lapse → exactly one redelivery, attempt increments)
    - **Property: transactional enqueue and lease redelivery behave per River/JetStream semantics**
    - **Validates: Requirements 2.1, 1.2, 6.3; Design Properties 2, 3**
  - [ ]* 5.8 Write property test: fenced recovery — simulated writer crash/takeover never applies superseded-epoch writes; recovery memory bounded by one segment-page buffer
    - **Property: fenced single-writer recovery (A8b-6.3)**
    - **Validates: Requirements 13.1–13.5; Design Property 8**

- [ ] 6. Executor, retries, and the dead set
  - [ ] 6.1 Implement dispatch by `name_hash` through the Phase-1-selected table (comptime primary or boot-time-registration fallback) with per-task-name concurrency caps
    - _Requirements: 8.1, 8.2_
  - [ ] 6.2 Implement the cooperative deadline token and `Err(TaskError.DeadlineExceeded)` semantics; document the no-force-kill asymmetry verbatim in task docs
    - _Requirements: 6.1, 6.2, 6.4_
  - [ ] 6.3 Implement retry scheduling with full jitter (base 1 s, cap 600 s, max_attempts 5) parking on the sweet-scheduler TimerWheel; per-task overrides via the task table
    - _Requirements: 4.1, 4.2, 4.3_
  - [ ] 6.4 Implement the dead set: `dead` state, `max_dead = 10_000`, `dead_retention = 6 months`, `on_dead` handler list, replay + inspect APIs on the admin socket
    - _Requirements: 5.1, 5.2, 5.3_
  - [ ]* 6.5 Write property tests: retry ladder shape (uniform full-jitter window, cap, exhaustion → dead + hooks) and dead-set boundedness (caps never exceeded; replay removes what it replays)
    - **Property: retry/dead-set semantics**
    - **Validates: Requirements 4.1, 5.1–5.3; Design Properties 5, 6**

- [ ] 7. Checkpoint — durable tier end-to-end: enqueue (fast + sync + transactional), fetch, ack/fail, retry, dead, replay
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 8. Worker mode and drain
  - [ ] 8.1 Implement `sweet worker` (separate process, dedicated cores) with `tasks.mode = "inline" | "worker"` config (default `worker` when a durable broker is configured)
    - _Requirements: 7.1, 7.2_
  - [ ] 8.2 Implement the drain phases (R4 S5): stop-fetch → finish in-flight with lease renewal → ack/flush → exit within the lifecycle `services` budget; SIGQUIT data-loss semantics cross-checked with sweet-lifecycle
    - _Requirements: 7.1_
  - [ ] 8.3 Verify the pull-based consume shape: arena-batched fetches with `min_bytes`/`max_wait`, prefetch never beyond consumer arena capacity
    - _Requirements: 13.7_

- [ ] 9. Observability and admin surface
  - [ ] 9.1 Publish per-core executor utilization, queue depth, lease-expired count, dead count, and lag gauges per the observability spec (per-core cells, scrape merge)
    - _Requirements: 9.1_
  - [ ] 9.2 Wire dead-set list/replay/inspect endpoints behind the admin UDS auth posture (lifecycle X7: V1 fs-perms)
    - _Requirements: 5.3; NFP Security 2_
  - [ ] 9.3 Verify broker wire parsing discipline where a sweet-implemented client exists: incremental two-state parser, payload copy-out, FIFO correlation + opaque desync token
    - _Requirements: 12.1, 12.2, 12.3_

- [ ]* 10. Final property sweep
  - Re-run the full property suite (Design Properties 1–10) with fault injection: crash between every envelope state transition, clock skew, batch-size boundaries, and the SP-3 allocation assertion on every dispatch path.
  - **Validates: Design Properties 1–10**

- [ ] 11. Spike: SP-4 mini-WAL durability upgrade (V1.5 upgrade path — sequenced after the SP-1..3 gate phases and the V1 phases; no V1 phase depends on it; R8b §A8b-6 journal discipline) **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28
  - The intent ring writes to ONE pre-allocated, sequentially-appended journal file (bounded segments, single-writer, fencing tokens per A8b-6), replayed on boot; the existing numbering is untouched — this phase is additive
  - _Requirements: 2.10 (durability-window forward-reference); Design "Durability upgrade path (V1.5)"_
  - **Acceptance (SP-4, criterion a):** durability window closes to segment-fsync granularity without per-enqueue fsync cost
  - **Acceptance (SP-4, criterion b):** crash-injection property test — `kill -9` between enqueue and durable-tier ack, then replay recovers every committed segment, or the loss is exactly the documented window (extends Design Property 1)
  - **Acceptance (SP-4, criterion c):** journal size grows sub-linearly with task count (R8b measured precedent: WAL 4.1× → RSS 1.22×, A8b-6.1)
  - **Acceptance (SP-4, criterion d):** no regression to the two-tier enqueue contract (`enqueue` async at-most-once / `enqueue_sync` durable) — SP-4 tightens the async tier's window, it does not change the API

## External effects, expiry and queue alarms (Requirements 3, 9.3 and 13.9–11)

- [ ] Race two publishers in one scope, then reuse the same key after completion and in a second tenant. Only the concurrent duplicate shares the original intent. With a fixed effect discriminator, verify each new intent gets a distinct downstream key and never receives the earlier token.
- [ ] Run [Property 10](design.md#property-10-expiry-during-claim) with independent store and worker clocks. Delay the claim response past the remaining lifetime, then delay only the quota grant. Check the dead-letter reason and zero dispatches. Include a control whose remaining lifetime permits one call.

- [ ] Replay one scoped task across three permitted attempts with a recording provider. Require identical effect keys and reuse of the issued token after restart. Change tenant or effect and require isolation. Lose an ack without downstream deduplication and require reconciliation before another send.
- [ ] Hold depth constant as poison jobs enter the dead set and older records expire. Require a distinct dead-letter alert. Cross the configured lag, lease and arrival imbalance thresholds independently and compare with a healthy queue of equal depth.
