# Implementation Plan: Sweet Scheduler

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) · implementation held.** Only design,
external verification and observation of existing artifacts are active. All Mojo work
below, including spikes, waits for per-API stable evidence.

## Overview

The SP-2 baseline is selected in writing. The contract is to parse cron once at startup into normalized bitsets and reject invalid expressions before admission.
Design the shared timer wheel before retry parking. Keep the public constructor
unchanged if a future specialization qualifies. Task 1 retains the criteria for
that optional optimization and does not block the design of task 2 onward.

## Implementation Strategy

**Key Principles:**
- Gate before freeze: SP-2 passes — or its documented boot-time-parse fallback is selected in writing — before this spec freezes (R10 §5 gate rule, DR-20)
- The wheel is library code: property-tested (R6 X4 mitigation), core-local, lock-free by construction
- Correctness is the SP-2 gate, not speed ("next_fire matches a reference set … correctness is the gate, not speed" — R10 §5)
- Consumers integrate behind one substrate; no consumer implements its own timer structure
- Risky handlers default to `enqueue` (durable task) — inline is opt-in per job

**Performance Targets:**
- Timer insert O(1)/level; tick 1 ms; 2048 buckets; overflow wheels on demand
- Comptime cron boot cost ≈ 0 for literals (measured in SP-2 regardless)
- Wheel-vs-heap: committed E1 measurement decides the substrate default

## Tasks

- [ ] 1. Deferred optimization SP-2 comptime cron bitset materialization (R10 §5; R6 §B.5 risk 4)
  - [ ] 1.1 Implement the comptime cron parser + `next_fire` for a fixed literal (`"0 9 * * 1-5"` shape) within comptime-interpreter constraints
    - _Requirements: 2.2_
  - [ ] 1.2 Parse ≥ 10 representative literals at comptime (wildcards, ranges, lists, steps)
    - **Acceptance (SP-2, criterion 1):** all parse at comptime
  - [ ] 1.3 Validate `next_fire` against ≥ 50 reference test vectors including DST gap/repeat cases (UTC default)
    - **Acceptance (SP-2, criterion 2):** correctness is the gate, not speed
  - [ ] 1.4 Measure boot parse cost for 100 jobs in both modes (comptime expected ≈ 0; record anyway)
    - **Acceptance (SP-2, criterion 3)**
  - [ ] 1.5 Verify malformed cron at comptime is a compile error naming the literal
    - **Acceptance (SP-2, criterion 4)**
  - [ ] 1.6 Record the outcome (comptime primary vs boot-time-parse fallback) in a written note; either outcome unblocks the freeze, silence does not
    - _Requirements: NFP Maintainability 1_
  - [ ] 1.7 Verify the constructor-swap invariant: the comptime and zero-metaprogramming fallback implementations SHALL present the identical user-facing API shape; the spike outcome swaps the constructor only — user code SHALL NOT change between outcomes
    - **Proven patterns:** croniter/apscheduler boot-time parsing (runtime path production-proven, per-fire cost identical) + Kafka TimingWheel (R6 §B.1) **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28

- [ ] 2. TimerWheel substrate
  - [ ] 2.1 Implement the per-core hashed wheel: tick 1 ms default, 2048 buckets, `cursor_ms` advance, on-demand overflow wheels (resolution ×= wheelSize per level)
    - _Requirements: 1.1, 1.2_
  - [ ] 2.2 Implement add/stop timer with O(1) per-level cost and entry-id cancellation
    - _Requirements: 1.1_
  - [ ] 2.3 Keep the wheel core-local: no locks, no atomics in the wheel; document the owning-core contract
    - _Requirements: 1.3_
  - [ ]* 2.4 Write property tests: randomized add/stop/advance interleavings with overflow cascades — every timer fires exactly once at the first tick boundary ≥ deadline (modulo quantization) or is stopped exactly once
    - **Property: wheel timer completeness (Design Property 1; R6 X4 suite)**
    - **Validates: Requirements 1.1–1.3**
  - [ ] 2.5 Run the cross-core-confinement audit over wheel operations (sweet-memory E6 harness pattern)
    - _Requirements: 1.3; Design Property 6_

- [ ] 3. Cron and trigger layer
  - [ ] 3.1 Parse all expressions at startup into the same `CronExpr` bitsets
    - _Requirements: 2.1, 2.2, 2.3_
  - [ ] 3.2 Document Vixie weekday numbering (0 = Sunday) and the APScheduler divergence in the cron docs
    - _Requirements: 2.4_
  - [ ] 3.3 Implement interval and one-shot triggers on the same wheel; waits use the monotonic coarse cache
    - _Requirements: 3.1_
  - [ ] 3.4 Implement wall-clock `next_fire` with recompute-after-each-run (never extrapolate across DST); gap = no fire, repeat = fire once (first occurrence); UTC default
    - _Requirements: 3.2, 3.3, 4.1, 4.2, 4.3_
  - [ ]* 3.5 Write property test: cron vector correctness — materialized expressions match the ≥ 50-vector reference set including DST gap/repeat
    - **Property: cron vector correctness (Design Property 2)**
    - **Validates: Requirements 2.2, 2.5, 4.1–4.3**

- [ ] 4. Checkpoint — wheel + triggers verified; SP-2 gate recorded
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 5. Misfire, concurrency, jitter
  - [ ] 5.1 Implement MisfirePolicy enum (`fire_now | skip | coalesce`) with `grace_ms`; default `fire_now` with `grace_ms = 60_000`
    - _Requirements: 5.1, 5.3_
  - [ ] 5.2 Implement bounded boot catch-up: evaluate one window with a known watermark, count catch-up and skip replay on cold restart
    - _Requirements: 5.2_
  - [ ] 5.3 Implement `max_instances` (default 1) with boot-validated overrides and the overrun counter
    - _Requirements: 6.1, 6.2, 6.3_
  - [ ] 5.4 Implement full-jitter interval placement with the > 100-instance automatic activation
    - _Requirements: 7.1, 7.2_
  - [ ]* 5.5 Write property tests: misfire classification per policy under saturation; known pause vs cold restart, pinned leader loss during enqueue and duplicate occurrence suppression; herd suppression placement distribution
    - **Property: misfire/bounded-catch-up/jitter semantics (Design Properties 3–5)**
    - **Validates: Requirements 5.1–5.2, 6.1, 7.1**

- [ ] 6. MemoryJobStore and dispatch modes
  - [ ] 6.1 Implement MemoryJobStore over the task-table registration mechanism (SP-3's shared answer from the sweet-tasks gate; boot-time-registration fallback shared)
    - _Requirements: 9.1_
  - [ ] 6.2 Implement per-job `run_inline | enqueue` mode with `enqueue` default for jobs at blocking/starvation risk (R6 §B.5 risk 5 mitigation)
    - _Requirements: 1.5_
  - [ ] 6.3 Implement the stall-detection path: handler exceeding the tick budget increments the stall metric (R6 X4)
    - _Requirements: 1.6_

- [ ] 7. Metrics
  - [ ] 7.1 Publish `fires_total`, `misfires_total{policy}`, `overrun_total`, `wheel_depth` (per core), and catch-up count on the observability per-core cells
    - _Requirements: 10.1, 10.2_

- [ ] 8. Substrate measurement (R6 §7 E1)
  - [ ] 8.1 Commit the wheel-vs-heap benchmark: insert/pop 10^6 timers (mixed 1 ms–10 min deadlines) on one core — hashed wheel (tick 1 ms, 2048 buckets) vs 4-ary heap; report median + variance per the measurement methodology (DR-23)
    - **Acceptance:** the substrate default is a recorded measurement, not doctrine; the heap alternative remains the documented fallback for exact-deadline pops
    - _Requirements: NFP Performance 1, 3; NFP Maintainability 3_
