# Requirements Document: Sweet Scheduler

**Recorded SP-2 decision.** Under [S1](../sweet-api-framework/mojo-stability.md),
parse cron once at startup into normalized bitsets and reject invalid expressions before admission.
This selects the documented baseline for design. Compile-time alternatives and
their criteria below are conditional on later admission. No spike has passed.

## Introduction

This document specifies the cron/periodic scheduling subsystem for the sweet framework: a per-core hashed timing wheel (tick 1 ms, 2048 buckets, on-demand hierarchical overflow wheels) as the shared timer substrate, startup-parsed cron triggers with Vixie weekday numbering (0 = Sunday) and UTC default, wall-clock cron semantics with an explicit DST policy, a three-way misfire policy enum (`fire_now | skip | coalesce`) with `max_instances = 1` default, an in-memory job store in V1, and metrics on per-core cells. The wheel is runtime infrastructure shared with task-retry parking (sweet-tasks), connection/socket timeouts, SSE keep-alives, and rate-limiter refills (R6 §B.1 finding 1).

The spec supersedes master-spec Component 10 (which becomes a pointer at the amendment pass; R10 §3.3 SJ-1). The startup parsing decision satisfies the R10 §5 design selection. Multi-node coordination (DB JobStore + lease claim) is an explicit V2 deferral riding the durable queue's idempotency model (DR-28), with ShedLock's own caveats quoted as the honesty standard.

**Source precedence:** house-format encoding of `docs/research/06-runtime-services.md` §B.3 + §B.4 (R6), approved for merge by R10 §3.0 item N4 / decision DR-11. Source requirement numbering (R6 §B.3 requirements 1–10) is preserved as Requirements 1–10.

## Glossary

- **Timer_Wheel**: per-core hashed timing wheel (Varghese–Lauck / Kafka shape); O(1) insert/stop
- **Overflow_Wheel**: coarser wheel created on demand when a deadline exceeds the current wheel's span; resolution multiplies by the wheel size per level
- **Bucket**: one timer list slot in the wheel; 2048 default
- **Tick**: wheel granularity; default 1 ms (deadline fuzziness bound)
- **Cron_Expr**: cron expression materialized as five bitsets (minute/hour/dom/month/dow) plus timezone id
- **Vixie_Numbering**: `crontab(5)` weekday numbering — 0 = Sunday (the divergence from APScheduler's 0 = Monday is documented)
- **Misfire_Policy**: enum `fire_now | skip | coalesce` with `grace_ms` (Quartz/apscheduler vocabulary, semantics mirrored)
- **Max_Instances**: per-job cap on concurrent runs; default 1 (apscheduler semantics)
- **Job_Store**: trigger/job registry; V1 = MemoryJobStore (jobs are code; restart = re-registration)
- **Boot_Catchup**: one evaluation per job after a pause with known history; capped, never unbounded
- **Full_Jitter**: interval placement randomized uniformly over the interval to prevent synchronized herds
- **Wall_Clock / Monotonic**: cron next-fire computes on wall-clock time in the job's timezone; waits and durations use the monotonic clock

## Requirements

### Requirement 1: Timer Substrate

**User Story:** As a framework developer, I want one per-core hashed timing wheel as the shared timer substrate, so that cron, retries, timeouts, and keep-alives all get O(1) timer churn without locks.

**Source:** R6 §B.3 requirement 1; R6 X4; DR-11.

#### Acceptance Criteria

1. THE scheduler SHALL dispatch all timers through the per-core hashed timing wheel; base-wheel insertion, in-place deadline re-arm, and direct-handle cancellation SHALL be O(1) (Varghese–Lauck; Kafka TimingWheel evidence)
2. WHEN a deadline exceeds the current wheel's span, THE wheel SHALL cascade into hierarchical overflow levels up to a fixed horizon (`MAX_WHEEL_LEVELS = 4`, span $2^{44}\text{ ms} \approx 557.8\text{ years}$) pre-reserved at core initialization so steady-state `add_timer` performs zero heap allocations (`INV-M1`); deadlines exceeding the horizon SHALL return a typed `Outcome::Fail(TimerError.DeadlineExceedsHorizon)` rather than allocating unbounded levels
3. THE wheel SHALL be core-local: no locks, no cross-core wheel state (R2 law); WHEN work must run elsewhere, THE wheel SHALL enqueue a durable task via the sweet-tasks broker — never share wheel state; WHEN a job lifecycle mutation (`add_job`, `modify_job`, `pause_job`, `resume_job`, `remove_job`) originates on a non-owning core, THE scheduler SHALL route a fixed-size command over the owning core's bounded SPSC control ring rather than mutating remote wheel/slot memory
4. The wheel SHALL serve as the shared substrate for: cron/interval/calendar/date dispatch, task-retry backoff parking, connection/socket timeouts, SSE keep-alives, `sweet-state` `after` timers, and rate-limiter token refills; a reserved emergency quota of `TimerNode` slots SHALL remain exclusively available to cancellation, drain, and socket-close deadlines under timer-pool saturation
5. WHEN a job handler risks blocking or starving the scheduler core, the job SHALL default to `enqueue` mode (durable task) rather than inline execution; inline mode is reserved for fast jobs (R6 §B.5 risk 5)
6. THE wheel SHALL enforce a per-tick callback drain cap (`max_callbacks_per_tick`) and publish a stall-detection metric (handler or tick drain exceeding the tick budget) per the observability spec (R6 X4 mitigation)
7. Application scheduled jobs (`cron`, `interval`, `calendar`, `date`) SHALL default to process-singleton ownership (deterministically assigned to one owning core per job key) so an $M$-core process fires each scheduled occurrence once rather than $M$ times; per-core runtime maintenance timers SHALL opt into explicit `PerCore` scope

### Requirement 2: Triggers

**User Story:** As an application developer, I want cron, interval, and one-shot triggers with crontab-familiar numbering, so that scheduling config reads like the industry standard.

**Source:** R6 §B.3 requirement 2; R6 §B.1 finding 2.

#### Acceptance Criteria

1. THE scheduler SHALL support `cron`, `interval`, one-shot (`date`), `calendar_interval` (APScheduler 4.x parity), and bounded composite (`and`, `or`) triggers
2. THE scheduler SHALL parse literals at startup unless an admitted SP-2 implementation passes all optimization criteria.
3. WHEN a cron expression is dynamic (non-literal), THE scheduler SHALL parse and validate it before admission (bounded to `<= 256` ASCII bytes, rejecting zero steps such as `*/0`, control bytes, and impossible calendar dates such as `0 0 30 2 *` or `0 0 31 4 *`)
4. Cron weekday numbering SHALL follow `crontab(5)` (0 = Sunday, 7 = Sunday normalized to bit 0, Vixie numbering) with the divergence from APScheduler 3.x (0 = Monday) documented; WHEN neither `DOM` nor `DOW` is a bare `*` wildcard, day matching SHALL follow standard `crontab(5)` OR-semantics (`dom_match || dow_match`), preserving `DOM_STAR` / `DOW_STAR` flags at parse time (with opt-in `day_or = False` intersection mode for explicit keyword constructors)
5. WHEN a literal fails to parse at compile time, THE failure SHALL be a compile error naming the literal (SP-2 acceptance)
6. `CalendarIntervalTrigger` SHALL step `(years, months)` relative to an immutable anchor date (clamping month-end overflows such as Jan 31 + 1 month → Feb 28/29 without drifting subsequent months away from the 31st: Jan 31 → Feb 28/29 → Mar 31) before adding `(weeks, days)`
7. `AndTrigger` and `OrTrigger` composition depth SHALL be capped at `<= 4` (`<= 15` nodes) and `AndTrigger` intersection search SHALL enforce a hard step budget (`MAX_COMPOSITE_SEARCH_ITERATIONS = 1,024`, horizon `<= 8 years`); unsatisfiable composite triggers (e.g. conflicting weekdays or disjoint phases) SHALL fail admission rather than looping unboundedly on the reactor core

### Requirement 3: Clocks

**User Story:** As an application developer, I want waits on the monotonic clock and cron math on the wall clock, so that intervals never drift and cron fires at wall-clock times.

**Source:** R6 §B.3 requirement 3.

#### Acceptance Criteria

1. Scheduling waits SHALL use the monotonic clock (per-core coarse cache per the observability spec); `advance(now_ms)` SHALL clamp `now_ms = max(now_ms, cursor_ms)` so the wheel cursor never regresses, and `add_timer` with `deadline_ms <= cursor_ms` SHALL dispatch on the current/next tick rather than wrapping behind `cursor_ms` into a future wheel revolution
2. Cron, calendar-interval, and date next-fire computation SHALL use wall-clock time in the job's timezone; `IntervalTrigger` SHALL advance on an un-jittered monotonic grid (`anchor_mono_ms + k * every_ms`, `every_ms >= 1`) so handler execution duration and per-fire jitter never accumulate into period drift
3. THE scheduler SHALL NOT extrapolate cron intervals across DST boundaries — next_fire SHALL be recomputed after each run

4. Tests SHALL inject independently adjustable monotonic and civil clocks. Advancing civil time cannot shorten an existing request deadline. A periodic wall-vs-monotonic skew monitor plus a monotonically non-decreasing per-job `last_scheduled_wall_ms` watermark SHALL recompute civil triggers after forward/backward NTP jumps without firing early or duplicating an occurrence.

### Requirement 4: DST Policy

**User Story:** As an operator, I want documented gap and repeat behavior, so that DST transitions are predictable instead of surprising.

**Source:** R6 §B.3 requirement 4; apscheduler "this is not a bug" precedent.

#### Acceptance Criteria

1. WHEN a job is scheduled into a nonexistent local time (spring-forward gap), THE job SHALL NOT fire that day (documented)
2. WHEN a job falls in repeated local time (fall-back), THE job SHALL fire once on the first occurrence (`fold = 0`) and explicitly skip the repeated pass (`fold = 1`) when recomputing `next_fire`
3. THE default timezone SHALL be UTC; IANA timezone ids are opt-in per job
4. Non-UTC timezone behavior SHALL carry a documented test-matrix deferral to V2 (R6 §B.4)

### Requirement 5: Misfire Policy

**User Story:** As an operator, I want explicit misfire handling with bounded catch-up, so that scheduler downtime never causes unbounded replay storms.

**Source:** R6 §B.3 requirement 5; R6 §B.1 finding 4.

#### Acceptance Criteria

1. THE scheduler SHALL implement `fire_now`, `skip`, and `coalesce` policies with `grace_ms`
2. After a pause with a known watermark, evaluate the misfire window once and dispatch at most one catch-up per job without enumerating the entire outage. A cold V1 restart has no persisted history. Schedule from now and report unknown history
3. THE default policy SHALL be `fire_now` with `grace_ms = 60_000` (Quartz SMART_POLICY ≈ FIRE_NOW)

### Requirement 6: Concurrency Guard

**User Story:** As an operator, I want `max_instances = 1` by default, so that an overrunning job can never pile up concurrent runs.

**Source:** R6 §B.3 requirement 6; apscheduler semantics.

#### Acceptance Criteria

1. WHEN a job's in-flight count reaches `max_instances` (default `1`), a due run SHALL NOT launch an extra concurrent instance (`INV-S3`); it SHALL be classified as a misfire (`skip` drops immediately; `coalesce` and within-grace `fire_now` record at most one deferred pending run evaluated when `in_flight` drops below `max_instances`)
2. Per-job `max_instances` overrides SHALL be validated at boot/admission in `1..=255` (`max_instances == 0` rejected)
3. An overrunning run SHALL be counted by the overrun metric, and `in_flight` SHALL be decremented by an unconditional scope guard across all `Outcome[A, E]` exits (`Ok`, `Fail`, `Abort`) so cancelled or failing runs never leak concurrency permits

### Requirement 7: Jitter

**User Story:** As an operator, I want automatic herd control on fleet-wide intervals, so that many instances of an interval job never synchronize into a thundering herd.

**Source:** R6 §B.3 requirement 7; R6 §A.1 finding 4 evidence.

#### Acceptance Criteria

1. Interval jobs with more than 100 instances SHALL apply full jitter to interval placement to prevent synchronized herds
2. Jitter SHALL be full jitter (uniform over the interval window), not level/value arithmetic pseudo-jitter (R4 A6 defect class)

### Requirement 8: Multi-Node (V2)

**User Story:** As an operator, I want a documented V2 lease model for multi-node cron, so that single-node V1 makes no silent multi-node promises.

**Source:** R6 §B.3 requirement 8; ShedLock caveats; DR-28.

#### Acceptance Criteria

1. Multi-node **lease-claim** scheduling (ShedLock-style `lease_until` rows, fencing tokens) SHALL NOT be implemented in V1 — V1 leadership for shared-PostgreSQL deployments is the advisory-lock claim of Requirement 11 **Amended:** stress-test D5 / owner-ratified 2026-11-28 (single-instance deployments remain the default V1 shape; 8.2–8.4 lease semantics unchanged for V2)
2. THE V2 design SHALL claim each fire via `UPDATE jobs SET owner=?, lease_until=? WHERE name=? AND (lease_until < now() OR owner=?)` (ShedLock `lock_until` model) over the durable tier's PostgreSQL
3. THE V2 documentation SHALL state, verbatim-grade, the duplicate-execution risks on clock skew and lease overrun (ShedLock's own caveats: "more than one process will effectively hold the lock"; "the task can be executed more than once")
4. Multi-node duplicate protection SHALL ride sweet-tasks idempotency keys (at-least-once contract; R6 §B.5 risk 3)

### Requirement 9: Persistence

**User Story:** As an operator, I want a code-defined job table in V1, so that restart recovery is re-registration with no persistence layer to operate.

**Source:** R6 §B.3 requirement 9; R6 §B.4.

#### Acceptance Criteria

1. V1 SHALL use MemoryJobStore: the job table is code (comptime/boot registration), so restart is recovery by re-registration
2. THE DB JobStore with persisted `last_completed` for cross-restart catch-up SHALL be V2 (rides the durable tier's PostgreSQL; DR-28)
3. Cron → HTTP dispatch (Platformatic's model) as a special `enqueue` form SHALL be V2 (R6 §B.4)

### Requirement 10: Metrics

**User Story:** As an operator, I want fires, misfires, overruns, wheel depth, and catch-up counts on per-core cells, so that scheduler health is observable under the framework's standard contracts.

**Source:** R6 §B.3 requirement 10; R6 X4 stall metric.

#### Acceptance Criteria

1. THE scheduler SHALL expose `fires_total`, `misfires_total{policy}`, `overrun_total`, `wheel_depth` per core, and catch-up count as metrics per the observability spec (per-core cells)
2. THE stall-detection metric (Requirement 1.6) SHALL be published on the same cells

3. Publish `*_oldest_age_ms` and depth for each bounded command or dispatch queue per M12. Measure ready dwell separately from intentional time until due. During drain, release or transfer queued work within the shutdown budget and return head age to zero.
4. Bind each firing to a stable schedule and occurrence identity. Catch-up and leader handoff must not invent a new effect for the same occurrence. Preserve its tenant-scoped [ExecutionIdentity](../sweet-auth/design.md) and evidence through enqueue. Before each protected fire or retry check AUTH-21 with current revocation progress and a fresh authorized resource binding. An enqueue-time lower bound alone cannot authorize a firing. Refuse revoked grants. Count denied, stale and missed occurrences separately.

### Requirement 11: V1 Cron Leadership (PostgreSQL Advisory Lock)

**User Story:** As an operator running multiple scheduler-capable sweet instances against the same PostgreSQL, I want cron leadership claimed via a single PostgreSQL advisory lock riding the durable task queue's existing connection pool, so that exactly one instance fires cron jobs and standbys take over on leader loss — without any lease infrastructure to operate.

**Source:** stress-test D5 / owner-ratified 2026-11-28. Amends the V1 single-node posture of Requirement 8.1: shared-PostgreSQL deployments (the durable task queue's store) get exactly-one-firing leadership via the advisory lock. Full lease infrastructure (fencing tokens, dynamic re-election sophistication) remains deferred to V2 (Requirement 8; DR-28).

#### Acceptance Criteria

1. WHEN multiple scheduler-capable instances run against the same PostgreSQL, THE scheduler instances SHALL claim leadership via a single domain-separated 64-bit PostgreSQL advisory lock (`pg_try_advisory_lock(blake2b_64("sweet.scheduler.v1:" + namespace))`) acquired over a pinned direct/session-scoped connection (`pool_max_size >= 2` validated at boot so pinning 1 session never starves `sweet-tasks`). THE coordinator SHALL verify `pg_backend_pid()` stability across sequential statements before claiming leadership and reject transaction/statement poolers (e.g., PgBouncer transaction mode) with `SchedulerError.TransactionPoolerUnsupported`. If explicit `pg_advisory_unlock` fails or times out on step-down, THE connection SHALL be poisoned and hard-closed (`close(fd)`), never returned to the pool
2. WHEN an instance holds verified leadership (`mono_now_ms < verified_until_mono_ms`), THE instance SHALL be the only instance that fires cluster-scoped scheduled jobs; WHEN an instance does not hold leadership, THE instance SHALL stand by (dispatch suppressed — jobs neither run inline nor enqueue, are not counted as misfires, and advance cleanly to `trigger.next_fire(after = now)` rather than spinning on next-tick re-arms)
3. WHEN the leader's connection drops or fails periodic `SELECT pg_backend_pid()` renewal (`renew_interval_ms = 2_000`, `renew_ttl_ms = 5_000` with socket `TCP_USER_TIMEOUT`), local `is_leader` SHALL clear immediately once `mono_now_ms >= verified_until_mono_ms` or `pg_backend_pid()` changes, bounding partitioned local inline split-brain; PostgreSQL auto-releases the session lock on disconnect so one standby acquires leadership and resumes firing. Use a durable unique occurrence key (`namespace`, `job_id`, `scheduled_utc_ms`) for duplicate-sensitive jobs and require idempotent effects
4. THE system SHALL satisfy the property: At most one database session holds leadership. In a healthy connected deployment one leader eventually resumes dispatch. Test a gap during handover, transaction-pooler rejection, silent network blackhole expiry, and duplicate attempts against the same scheduled occurrence with N ≥ 2 (design Property 7)
5. WHEN an instance runs with no PostgreSQL configured (single-node default), THE scheduler SHALL fire without leadership claims — the V1 single-node posture is unchanged for that deployment shape
6. Full lease infrastructure — fencing tokens, lease rows (`lease_until`), and dynamic re-election sophistication beyond the advisory-lock handover — SHALL stay deferred to V2 with trigger (Requirement 8; DR-28)

### Requirement 12: Intrusive Handle Safety, Shutdown Ordering, and Capability Hygiene

**User Story:** As a systems operator, I want ABA-proof timer/job handles, deadlock-free shutdown draining, and static capability/redaction enforcement, so that high timer churn and rolling deploys never corrupt memory, leak slots, or hang shutdown.

**Source:** Phase 0 Wisdom Engineer production-hardening audit (2026-12-15); `INV-M1..M8`, `OUT-1..OUT-5`, `sweet-lifecycle` Shutdown Steps 1–8.

#### Acceptance Criteria

1. `TimerHandle` and `JobHandle` SHALL pack `(gen: UInt32, slot_idx: UInt32)` with `0` reserved as the disarmed sentinel; slot generations SHALL initialize at `1` and wrap `UInt32.MAX -> 1` (skipping `0`), and `TimerNode.gen` SHALL increment immediately on pop *before* callback invocation so stale or re-entrant `stop_timer` / `rearm_timer` calls are O(1) idempotent no-ops immune to ABA slot reuse
2. Every public fallible scheduler and timer API SHALL return Sweet's linear three-exit `Outcome[A, E]` (`Ok | Fail | Abort`, `OUT-1..OUT-5`) rather than dual-optional `Result`
3. Graceful shutdown SHALL separate job-scheduler freeze from timer-wheel teardown (`sweet-lifecycle` Steps 1–8): in Step 1, `JobScheduler.freeze_dispatch()` SHALL stop new scheduled job launches and immediately `pg_advisory_unlock` + close the leadership session for zero-delay standby takeover; enqueued job intents SHALL flush through `Commit_Batcher` before `sweet-tasks` executor drain completes (Steps 3–4); and `TimerWheel.advance()` SHALL remain live through Step 7 to service HTTP drain deadlines, outbound client timeouts, task soft-deadlines, and telemetry flush timeouts before tearing down at Step 8
4. Scheduled jobs SHALL compile as first-class `CanonicalOpIR` operations: `AppPlan.freeze()` SHALL reject scheduled operations that depend on request-scoped HTTP extractors (`SW101`) or use `Enqueue` retry without `replay_safe == True` or an explicit occurrence idempotency policy (`SW208`), and all `WideEvent` / `FlightRecorder` lifecycle telemetry SHALL scrub `@secret` fields via compile-time redaction bitmaps

## Deferred to V2 (with triggers)

1. **DB JobStore + multi-node lease claim (full lease infrastructure: fencing tokens, `lease_until` rows, dynamic re-election sophistication)** — V2, over the durable tier's PostgreSQL (Requirements 8, 9.2, 11.6; DR-28). Trigger: a demonstrated duplicate-fire across an advisory-lock leader transition (advisory locks are exclusive but not fencing-safe against stalled leaders re-firing past their tenure), or an operator requirement for partial-partition safety beyond session-scoped lock semantics. **Amended:** stress-test D5 / owner-ratified 2026-11-28 — V1 leadership itself (single advisory lock) is NOT deferred; see Requirement 11.
2. **Non-UTC timezone test matrix** — V2 (R6 §B.4)
3. **Persisted `last_completed` cross-restart catch-up** — V2 (R6 §B.4)
4. **Cron → HTTP hop** as a special `enqueue` form — V2 (R6 §B.4)

## Non-Functional Requirements

### Performance

1. Timer insert SHALL be O(1) per level (`m <= 4` pre-reserved levels) and stop/rearm-timer O(1) with zero steady-state heap allocations (`INV-M1`; wheel-vs-heap measurement E1 quantifies ≥ 2× insert win on churn-heavy mixes [est. hypothesis, to be measured])
2. Wheel dispatch SHALL be core-local with zero locks [design; R2 law]
3. Comptime cron materialization SHALL add zero boot parse cost for literals [design; measured anyway in SP-2]

### Reliability & Security

1. A wedged or slow job handler, or an overflow-cascade burst, SHALL NOT stall other timers or I/O completions on the core beyond `max_callbacks_per_tick` / the tick budget without the stall metric firing (R6 X4)
2. Boot catch-up SHALL always be capped at one execution per job (Requirement 5.2)
3. Zero-step intervals (`every_ms == 0`, zero calendar deltas, `*/0` cron steps), impossible cron dates (`Feb 30`, `Apr 31`), and unsatisfiable `AndTrigger` trees SHALL fail deterministically at admission without unbounded loops or panics
4. Pinned PostgreSQL leadership sessions SHALL never leak locked connections back into shared pools and SHALL fail closed within `renew_ttl_ms` on silent network partitions

### Compatibility

1. THE implementation SHALL compile with Mojo 1.3.0 stable under the current pin (Principle I, stable channel per DR-01): `def`, `(imm)/mut/var/out/deinit/ref`, `Pointer`, `StringSpan`, `alloc(Layout)`, `Array`, `length`
2. Cron syntax SHALL follow `crontab(5)` field semantics (minute hour dom month dow) with Vixie weekday numbering

### Maintainability

1. Spec freeze is gated on SP-2 (comptime cron bitset materialization) passing — or its documented boot-time-parse fallback being selected in writing (R10 §5 gate rule, DR-20)
2. The wheel SHALL be property-tested library code (R6 X4 mitigation; R10 §6 Step 9: wheel first as the shared substrate)
3. The wheel-vs-heap measurement (R6 §7 E1: 10^6 mixed-deadline timers, wheel vs 4-ary heap) SHALL be committed so the substrate choice stays measured, not doctrinal

## Evidence & Traceability

- **Primary sources:** `docs/research/06-runtime-services.md` §B.1 (findings: Varghese–Lauck SOSP '87; Kafka TimingWheel.java @ 3.9.0 header comment; Go per-P heaps; apscheduler cron/misfire/max_instances; Quartz misfire vocabulary; ShedLock lease caveats), §B.3 (spec draft requirements 1–10), §B.4 (V1 slice), §B.5 (risks), §6 X4, §7 E1/E4.
- **Synthesis decisions:** DR-11 (new spec; shared substrate), DR-20 (SP-2 freeze gate), DR-28 (DB JobStore/multi-node V2 deferral), R10 §3.0 N4, R10 §6 Steps 2 and 9 (timer wheel first — tasks/retry/transport consume it), R10 §7 risk 13 (shared single point — this spec carries the mitigation set).
- **Cross-references:** sweet-tasks (retry parking; `enqueue` mode default for risky handlers), sweet-lifecycle (scheduler stops dispatching early in shutdown order; jobs in flight left to lease semantics), sweet-observability (per-core metric cells), http/reactor specs (connection timeouts and SSE keep-alives consume the wheel — S1/S5 amendments are MERGE-B).
- **Amended:** stress-test D5 / owner-ratified 2026-11-28 — added Requirement 11 (V1 cron leadership via a single PostgreSQL advisory lock riding the durable task queue's connection pool; N instances + 1 PG → exactly 1 firing; non-leaders stand by and re-assert on leader loss) and amended Requirement 8.1 + the V2 deferral list accordingly (full lease infrastructure stays V2 with trigger).

## Architectural review

### Cron leadership (Requirement 11.1–11.3 and 12.3)

- **Identity** — Namespace, job ID and scheduled UTC milliseconds identify one occurrence across takeover.
- **Authority** — At dispatch check freeze, verified session identity and monotonic expiry. Suppress standby launches.
- **Ownership** — The coordinator pins the lock session. The commit batcher takes queued intents.
- **Lifetime** — Unlock and close on freeze, hard-close on uncertain unlock. Flush accepted intents before executor drain completes. Already launched effects still need duplicate protection.
- **Evidence (hypothetical counterexample)** — After the backend PID changes, the old leader enqueues a delayed occurrence alongside the standby.

### Timer handles (Requirement 12.1 and 12.3)

- **Identity** — A slot and generation identify one arm.
- **Authority** — Check both on stop or rearm. Advance generation before invoking the callback.
- **Ownership** — The wheel owns intrusive nodes. Callers hold revocable handles.
- **Lifetime** — Pop invalidates the handle. Keep callback inputs alive through use and advance the wheel through step 7 before teardown at step 8.
- **Evidence (hypothetical counterexample)** — A callback stops a replacement timer using its popped handle.
