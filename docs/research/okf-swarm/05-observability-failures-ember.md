---
type: ResearchNote
title: "05 — Observability, failure semantics, deployment skew, probes, and durable effects (OKF → Sweet)"
description: "Evidence-grounded spec deltas for telemetry causality, latency attribution, ghost latency/cgroup throttling, deployment skew, HTTP/2 GOAWAY and probe semantics, webhook inbox durability, DB failover admission, PostgreSQL plan evidence, flags/exposure accounting, and notification backpressure."
tags: [observability, failure-semantics, deployment-skew, probes, goaway, webhooks, idempotency, outbox, failover, postgres, feature-flags, notifications]
generated:
  by: "opencode/muse-ember-1.1-free (agent 05)"
  at: "2026-12-16"
status: research-only
sources_inspected: see "Scope and sources inspected"
---

# 05 — Observability, failure semantics, deployment skew, probes, durable effects

> Research note only. No existing Sweet spec was edited. Every proposed ID below is
> marked **PROPOSED**; owning-spec ID spaces must be reconciled before adoption.
> Labels: **[fact]** primary-source/recorded in cited file, **[inf]** inference,
> **[prop]** proposal, **[open]** needs owner decision.

## Scope and sources inspected

**OKF bundle** (`/home/harmeet/Desktop/OKF/knowledge/`, read-only):

- `enhanced/telemetry-causality-11.md` — enhanced synthesis (lines 1–46 before
  `<!-- okf:verbatim-migration:v1 -->`): signal roles, context propagation,
  cardinality, attempt-vs-operation checks.
- `enhanced/latency-debugging.md` — enhanced synthesis (1–73).
- `enhanced/ghost-latency-cache-pollution.md` — enhanced synthesis incl.
  "The counters that tell the truth", "A controlled experiment…",
  "Guardrails that survive peak load", "Triage sequence".
- `enhanced/deployment-skew.md` — enhanced synthesis (1–63).
- `enhanced/http2-probe-recovery-11.md` — enhanced synthesis (1–52).
- `enhanced/webhook-delivery.md` — enhanced synthesis (1–67).
- `enhanced/database-failover-stampede.md` — enhanced synthesis (1–~94, before the
  preserved transcript at "I. The 3 AM Failover Catastrophe").
- `enhanced/postgres-evidence-11.md` — enhanced synthesis (1–62); remainder is
  preserved original text, **not** used as normative evidence.
- `enhanced/product-experiments-and-entitlements.md` — enhanced synthesis (1–66).
- `enhanced/flag-experiment-11.md` — enhanced synthesis (1–50).
- `enhanced/notification-systems-architecture.md` — §§1–3 (priority lanes, durable
  digests, adaptive rate control) + decision matrix; preserved notes after
  "Preservation record" not used normatively.
- `playbooks/rollout-compatible-version.md`, `playbooks/receive-webhook.md`,
  `playbooks/triage-slow-query.md` (full, short).
- `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`,
  `playbooks/transactional-outbox-pg-relay.md`,
  `playbooks/implementing-event-driven-messaging-outbox.md` (headings + guarantees;
  deferred in depth to agent 06 — only durable-effect invariants taken here).
- `systems/research-and-corrections.md` (scope, correction register, preserved
  uncertainties).
- `revisions/cfs-quota-throttling-2026-11-05.md` (full) — supersedes/qualifies the
  ghost-latency note on quota counters. `revisions/llm-weight-loading-2026-11-15.md`
  headings scanned; not load-bearing for this theme. No other revision files exist
  (`revisions/` contains only these two + `index.md`).

**Sweet specs** (workspace `/home/harmeet/Desktop/Projects/sweet`):

- `.kiro/specs/sweet-observability/requirements.md` (M1–M11, T1–T11, W1–W6,
  UC-OBS-1/2) and `design.md` headings/invariants (INV-W, P-M/P-T/P-W).
- `.kiro/specs/sweet-debugging/requirements.md` (DBG-01…DBG-12, SW401–SW409) and
  `design.md` headings (§5.2 crash-vs-hang, §6 detector registry, §14 failure semantics).
- `.kiro/specs/sweet-server/requirements.md` Reqs 5, 9–13 (admission, drain,
  observability, measurement); `.kiro/specs/sweet-http2/{requirements,design}.md`
  (Req 9.5 / §10 GOAWAY); `.kiro/specs/sweet-http-client/{requirements,design}.md`
  (UC-CLI-04, CLI-03.4 GOAWAY retry); `.kiro/specs/mojo-orm/requirements.md`
  (Req 60 automatic EXPLAIN ANALYZE).
- `.kiro/specs/sweet-resilience/requirements.md` (UC-RES-01/02, RES-01…RES-12).
- `.kiro/specs/sweet-lifecycle/requirements.md` Reqs 4–6, 8–10 (shutdown budgets,
  supervision, health/probe mapping, reload, signals).
- `.kiro/specs/sweet-guard/requirements.md` (GRD-01…GRD-10; esp. GRD-05 idempotency,
  GRD-07 observability, GRD-08 zero-I/O probes).
- `.kiro/specs/sweet-tasks/requirements.md` Reqs 1–14 + V2 deferrals.
- `.kiro/specs/sweet-api-framework/requirements.md` Req 6 (`Outcome[A,E]`, lines
  115–125), Req 17.12 (reload, line 279), Req 20 (error recovery, 316–330),
  Req 23 (deployment/drain, 367–378), Req 24 (points at sweet-observability, 381–390).
- `docs/research/05-observability.md` §1 F1–F8 + Axis tables (prior art; confirms
  Sweet's zero-alloc/CardinalityGuard/per-core-cell foundations predate this swarm).

Method note: where an OKF file carries `stale_after:` (deployment-skew and
http2-probe-recovery both say `2026-12-11`, i.e. already stale at writing), the
enhanced synthesis is treated as **[inf]** engineering reasoning over cited primary
sources (RFC 9113, k8s probe docs, Vercel docs), never as a current provider contract.

## Executive verdict

Counts over 11 findings (F-OBS-01…F-OBS-11): **AMEND ×8, NEW-SPEC ×2, OPEN ×1**
(F-OBS-09 counts as NEW-SPEC with an OPEN scope question; F-OBS-10 is OPEN pending
OPEN-D4 on whether Sweet ships entitlements at all; see table). **ADOPT ×0**
verbatim — OKF material is never adopted unedited into Sweet; every delta below is
a re-expression in Sweet's owner-spec + Mojo 1.2 vocabulary. **REJECT** applies to
12 quarantined claims listed after the proposals.

Sweet's existing posture is unusually strong on the *recording* side (WideEvent,
sample weighting, CardinalityGuard, SLO flags, zero-I/O probes, `Outcome` Abort
semantics) and weakest on the *failure-boundary* side: what a GOAWAY permits you to
retry, what an HTTP 200 webhook ack promises, how fast a promoted primary may admit
traffic, and how long old deployments/clients must keep working. Those boundaries
are where duplicate/lost effects are born.

Three highest-leverage findings:

1. **F-OBS-06 (NEW-SPEC): webhook/provider-event inbox durability is unowned.**
   Sweet has client-facing `Idempotency-Key` (GRD-05) and publish-side task dedup
   (tasks Req 3), but no spec for "verify raw bytes → one transactional inbox record
   → ack → idempotent effect → outbox publication" for provider webhooks. The
   two-write trap (SETNX-then-enqueue crash window) is exactly the class of bug
   Sweet otherwise eliminates structurally.
2. **F-OBS-04 (AMEND): no deployment-skew contract exists.** `build_fingerprint`/
   `code_digest` are stamped on WideEvents (observability W1.2) but nothing defines
   a supported skew window, expand→observe→contract migrations, or an
   expired-deployment recovery response. A destructive migration breaks pinned old
   workers even when routing is perfect.
3. **F-OBS-05 + F-OBS-07 (AMEND): recovery signals are half-specified.**
   Server-side GOAWAY on drain exists (server Req 9.2; `sweet-http2` Req 9.1–9.2),
   client-side `stream_id > last_stream_id` retry exists (`sweet-http2` Req 9.5;
   `sweet-http-client` CLI-03.4), and probes are well mapped (lifecycle Req 8), yet
   (a) *close-without-usable-GOAWAY* and `<= last_stream_id` are not surfaced into
   `sweet-resilience` as typed `UncertainOutcome(operation_id)`, and (b) failover
   *admission ramping* to a promoted writer ("promotable ≠ can carry traffic") is
   absent. Both convert a recoverable event into duplicate effects or a retry stampede.

## Findings table

| ID | Verdict | OKF source(s) | Sweet target spec(s) | Current coverage | Gap / contradiction | Proposed change (short) | Evidence | Pri |
|---|---|---|---|---|---|---|---|---|
| F-OBS-01 | AMEND | telemetry-causality-11 (§§ signals, cardinality, "Proposed checks") | sweet-observability (T8, W1–W3); sweet-tasks (Req 12 header) | Trace context, `op_id`, `retry_count` stamped; CardinalityGuard M8/W2 caps metric labels | No normative attempt-vs-operation identity split across queue/retry handoffs; propagation ≠ authz/tenant/cancel/idempotency conflation risk unstated | PROPOSED T12 (`OBS-C1`): distinct `operation_id` (dedup) vs `attempt_id` (new span per attempt); propagation carries correlation only | [fact] OTel docs cited in OKF | P1 |
| F-OBS-02 | AMEND | latency-debugging (CPU/off-CPU, quantiles, pool, discriminating experiment) | sweet-observability (M3, W1, W4, W5); sweet-debugging (DBG-03, DBG-05) | Histograms are cumulative buckets + `_sum/_count` (M3.2); WideEvent has `pool_wait_us`, `db_total_us` (W1.2) | No stage-budget decomposition requirement (admission vs pool-wait vs service vs TX) with overlap rule; no denominator discipline (timeouts/rejects/offered rate); quantile-averaging hazard unstated | PROPOSED W1.2 + M12 (`OBS-C2`): mandatory stage fields + `_count`/reject/timeout accounting on every latency cohort; forbid sum/average of parallel spans & per-instance quantiles | [fact] Prometheus histogram docs via OKF | P1 |
| F-OBS-03 | AMEND | ghost-latency-cache-pollution (counters, experiment, guardrails); revisions/cfs-quota-throttling-2026-11-05 | sweet-debugging (DBG-05, DBG-10); sweet-observability (M9, M10, W6); sweet-server (Req 13) | Self-metrics include log/ring drops (M9); one-variable diff exists (DBG-05) | No cgroup-quota/PSI detector; leaf-vs-ancestor throttling invisibility unrecorded; no observability-cost budget (bytes+events/req, producer p99) or open-loop A/A protocol; "async" producer-cost illusion unaddressed | PROPOSED SW410/SW411 + DBG-05.5 (`DBG-C1/C2`): quota detector with ancestor walk + delta counters; observability budget gate in M10.5/W6.4 | [fact] kernel cgroup-v2/PSI docs (revision) | P1 |
| F-OBS-04 | AMEND | deployment-skew (pin class, DB outside pin, failure sequences, tests); playbooks/rollout-compatible-version | sweet-lifecycle (new Req 11 PROPOSED); sweet-api-framework Req 23; sweet-tasks Req 13 (already pins journal schema) | Reload = full shutdown+boot (lifecycle Req 9); signed build identity on events (W1.2); task envelope `version u16` | No skew window, no expand/observe/contract rule, no expired-deployment behaviour, cache-key↔deployment↔schema triple unowned; rollback defined for code only | PROPOSED lifecycle Req 11 + Req 23.8 + tasks Req 13.8 (`LC-C1`): declared `supported_skew`, expand-migrate-observe-contract, deliberate expired-deployment response, code+data rollback plan | [inf] over Vercel docs; stale_after passed | P1 |
| F-OBS-05 | AMEND | http2-probe-recovery-11 (GOAWAY, probes, proposed checks) | sweet-http2 Req 9.5 + sweet-http-client CLI-03.4 + sweet-resilience RES-03; sweet-lifecycle Req 8; sweet-server Req 9 | Drain sends GOAWAY (server 9.2, H2 9.1–9.2); client retries only `> last_stream_id` (H2 9.5, CLI-03.4); liveness shallow, readiness state-only (lifecycle 8.2–8.6, GRD-08) | Close without usable GOAWAY = `Uncertain` (not retryable unless `replay_safe`) unstated; typed `UncertainOutcome(operation_id)` handoff to `RES-03` absent; startup-budget = worst legitimate init path not normative | PROPOSED RES-03-G (`RES-C1`) + lifecycle Req 8.10–8.12 (`LC-C2`): `>last` `Unprocessed`, `<=last` or no-GOAWAY close = `UncertainOutcome(operation_id)`; probe-depth rules | [fact] RFC 9113 §GOAWAY; k8s docs | P1 |
| F-OBS-06 | NEW-SPEC | webhook-delivery (raw-verify, two-write trap, 4 failure sequences); playbooks/receive-webhook | **new `sweet-webhooks`** candidate; interim pointers in sweet-guard (GRD-05 sibling), sweet-tasks (Reqs 2–3), sweet-validator (raw body) | GRD-05 covers inbound API idempotency; tasks Req 2.4 distinguishes commit outcomes (local/tx/confirmed/unknown) | No provider-webhook inbox state machine; raw-byte signature ordering vs parse unspecified; out-of-order version guard, duplicate-ID-different-payload anomaly, signed-timestamp vs business-time split all missing | PROPOSED WH-01…WH-06 in candidate spec (reconciled to WH-01…10 in `drafts/sweet-webhooks.md`): atomic inbox record, ack= durable acceptance, lease-claimed processing, outbox publication, fault-injection suite | [fact] Stripe/Svix/AWS outbox docs cited in OKF | P0 |
| F-OBS-07 | AMEND (+OPEN owner) | database-failover-stampede (first queue, warm-up, drill, veteran notes) | sweet-resilience (RES-06/RES-07); sweet-lifecycle (Req 8 readiness); mojo-orm pool (owner OPEN) | Retry budget ≤20%/10s per port (RES-06); breaker infra-only (RES-03); pool gauges (M5) | "Single writer" capacity admission ramp absent; fleet connection-budget multiplication (poolers×pairs×reserves, incl. rollout overlap) uncounted; shrinking-wait-queue-via-timeout misread risk; multi-layer retry (gateway+client+pool) unbounded | PROPOSED RES-13 (`RES-C2`) + lifecycle Req 8.13 (`LC-C3`): one-layer retry accounting across stack; readiness = writer-exclusivity ∧ admission-cohort, never role-only; widen on distinct on-time completions | [inf] over PG/Patroni/PgBouncer docs | P1 |
| F-OBS-08 | AMEND | postgres-evidence-11 (plan as data-flow, memory multiplication, parameters change plan); playbooks/triage-slow-query | sweet-debugging (DBG-10, new detector); sweet-observability (W1/W2 fields); `mojo-orm` Req 60 (cross-ref, owner OPEN) | SW404 long-tx, SW405 SELECT* (DBG-10); `sql_plan_hash` (W2.2); `mojo-orm` Req 60.1 auto-runs `EXPLAIN ANALYZE` on slow queries | **Hazard in `mojo-orm` Req 60.1**: auto-`EXPLAIN ANALYZE` on write queries executes mutations twice! Also missing: `actual×loops`/spills/buffers/cold-vs-warm contract + `work_mem×…×(parallel_workers+1)` formula | PROPOSED SW412 (`DBG-C3`) + W2.2 (`OBS-C3`) + amend `mojo-orm` Req 60.1 (forbid auto `EXPLAIN ANALYZE` on mutating SQL; rollback-wrap manual probes) + memory-budget formula | [fact] PG docs cited in OKF | P2 |
| F-OBS-09 | NEW-SPEC (+OPEN scope) | flag-experiment-11 (stable exposure, exposure≠assignment, SRM); product-experiments-and-entitlements (unit/denominator, entitlement state machine) | **new `sweet-experiments`** candidate OR fold into sweet-observability as telemetry-only slice (OPEN) | `feature_flags` allowed as WideEvent field (W2.2); guard has ShadowMode (GRD-03.3) | No bucketing function, eval-reason enum, exposure-event identity, or SRM gate; entitlement durability unowned (belongs with F-OBS-06, not flags) | PROPOSED FX-01…FX-04 candidate: `hash(subject‖flag‖hash_version)`, reason enum, assignment/exposure split, SRM blocks interpretation; scope decision OPEN-D3 | [fact] Microsoft Research SRM via OKF | P3 |
| F-OBS-10 | OPEN (via F-OBS-06) | product-experiments-and-entitlements (entitlement durable state machine) | candidate `sweet-webhooks` (entitlement events are provider webhooks) | None (billing/entitlement not in Sweet scope docs inspected) | Old renewal must not undo later revocation; pending-vs-double-charge state after lost ack — same inbox/version-guard machinery as webhooks | PROPOSED WH-07 (`WH-09` in `drafts/sweet-webhooks.md`): versioned entitlement record, monotonic transitions, reconciliation state — **[open]** whether Sweet ships entitlements at all (OPEN-D4) | [inf] | P3 |
| F-OBS-11 | AMEND | notification-systems-architecture §§1–3 (starvation `μ_low=max(0,μ−λ_high)`, durable digest, 429/Retry-After, AIMD); database-failover-stampede (retry storm) | sweet-tasks (Reqs 4, 6, 8; V2 priorities); sweet-resilience (RES-02/RES-06) | Full jitter (tasks Req 4.3, RES-02); fairness = per-name caps (tasks Req 8); `Retry-After` floor + tarpit cap (RES-02) | Strict-priority starvation bound absent (aging/min-share); dispatch-time TTL check (expired OTP must not burn provider quota) absent; durable-digest bucket-claim pattern absent; adaptive outbound rate (AIMD w/ ceiling+cooldown) absent; per-process limiter ×N cores hazard only solved inbound (GRD-01) | PROPOSED tasks Req 8.3–8.5 (`TASK-C1`) + dispatch TTL (`TASK-C2`) + RES-14 (`RES-C3`): aging/min-share when priorities land; fleet-counted outbound limiter, DB-clock→monotonic TTL dispatch, AIMD params as config | [fact] RFC 9110/6585/5681 cited; numbers [inf] | P2 |

## Detailed proposals

Conventions: proposed requirement language uses Sweet EARS style. Mojo-facing
sketches obey Mojo 1.2 vocabulary (`def`, `(imm)`/`mut`/`var`/`out`/`deinit`/`ref`,
`StringSpan`, `Array`, `alloc(Layout)`) — no `fn`, no `borrowed`/`inout`/`^`/
`StringSlice`/`InlineArray`. All IDs PROPOSED; reconcile against the owning spec's
existing registry (e.g. observability M/T/W, debugging SW4xx, lifecycle Reqs)
before merge. S1 hold applies: proposals are spec text, not implementation licence.

### F-OBS-01 — Attempt vs operation identity; propagation carries correlation only

**OKF evidence.** telemetry-causality-11.md: "Context propagation carries
correlation identifiers… It does not automatically propagate authorization, tenant
scope, cancellation, or business idempotency"; proposed check: "distinguish attempt
IDs from operation IDs" through HTTP→queue→retry→worker. Cardinality paragraph:
stable service/deployment attributes in resource context; high-cardinality detail
in sampled traces/bounded logs.

**Current Sweet.** Observability T1–T8 carry `trace_id/span_id` in `RequestContext`;
W1.2 stamps `op_id`, `retry_count`; tasks `TaskHeader` carries
`[task-id u64][correlation u64][attempt u16]` (tasks Glossary). GRD-05 derives
idempotency scope from authenticated principal (`principal_scope_hash`), correctly
independent of trace context — but no spec states the general law.

**PROPOSED insertion — `.kiro/specs/sweet-observability/requirements.md`, new
Requirement T12 (PROPOSED), after T11 (line ~303, before W1):**

> **Requirement T12 (PROPOSED): Attempt/Operation Identity Separation.**
> 1. EVERY WideEvent and span record SHALL distinguish `operation_id` (the stable
>    identity of the intended business effect, used for deduplication) from
>    `attempt_id` (a fresh identity per execution attempt, retry, hedge leg, or
>    queue redelivery). A retry SHALL mint a new `attempt_id` and SHALL reuse the
>    identical `operation_id`; minting a new `operation_id` per retry is a defect.
> 2. Queue handoffs (tasks, scheduler, outbox relay) SHALL preserve `operation_id`
>    for dedup AND record a new `attempt_id` when a worker claims the work.
>    Tasks `TaskHeader.attempt` is an attempt counter, not an `attempt_id` (§OPEN-D1).
> 3. Trace-context propagation SHALL carry correlation (`trace_id`, `span_id`,
>    sampling provenance per T6.4) ONLY. Authorization, tenant scope,
>    cancellation, deadline, and idempotency scope SHALL be re-derived and
>    re-validated at each trust boundary; no consumer SHALL treat a propagated
>    traceparent as evidence of any of them.
> 4. Metric labels SHALL remain bounded per M8/W2; per-attempt and per-operation
>    identifiers in WideEvents/logs SHALL be access-controlled high-cardinality
>    fields, redacted per `@secret` bitmaps (W2.4), never metric labels.
>
> Acceptance: trace one request HTTP→queue→retry→worker; assert parent/child =
> new attempt, dedup key = old operation; forge traceparent claiming another
> tenant and assert authz still fails; load `10^6` distinct user ids and assert
> series count stays within M8 caps (extends M10.4).

**Risk/decision:** OPEN-D1 — reuse tasks `attempt: UInt16` counter promoted into
WideEvent, or mint opaque `attempt_id: UInt64`? Counter is cheaper and matches
`TaskHeader`; opaque ids survive cross-process claims. Owner: sweet-tasks +
sweet-observability.

### F-OBS-02 — Stage budgets, denominators, non-additive quantiles

**OKF evidence.** latency-debugging.md: "Build a request budget from separate
spans: admission queue, connection acquisition, remote service, CPU
transformation, response transmission. Parallel spans cannot simply be summed…
identify the critical path and overlap. Missing spans are uncertainty, not zero."
"Quantiles are not additive… timeouts excluded from a 'successful requests'
latency chart can make a failing release look faster." Pool paragraph: observe
checked-out duration, pending waiters, completion rate, cancellation cleanup;
enlarging the pool may worsen downstream waits.

**Current Sweet.** M3.2 exposes cumulative buckets + `_sum`/`_count`; W1.2 fields
include `pool_wait_us`, `db_total_us`, `total_duration_us`, `retry_count`,
`sli_eligible/sli_good` (W5). Missing: admission-queue time as distinct from
pool-wait; any rule that a latency figure must carry its denominator; any ban on
averaging per-core quantiles when merging (M7.2 merge is per-cell scrape — correct
for counters, ambiguous for derived quantiles).

**PROPOSED insertion — `sweet-observability/requirements.md`:**

- Amend **W1.2** (line ~313) adding fields (PROPOSED): `admission_queue_us`
  (accept→handler-start, excluding pool acquisition), `offcpu_wait_us` class
  (lock/pool/scheduling stall attributed to the holding request only, per
  latency-debugging off-CPU caution), `span_completeness` (`complete|partial`
  + missing-stage bitmask). Missing stage SHALL stamp `partial`, never `0`.
- New **Requirement M12 (PROPOSED)** after M11: "Latency denominator discipline."
  1. Every exported latency histogram series SHALL be accompanied, in the same
     scrape, by `_count` and by rejected/timed-out/aborted counts for the same
     selector (M6 classes). A dashboard/`sweet analyze` cohort (W4) that filters
     to successes SHALL print the excluded count and rate.
  2. Per-core/per-instance quantiles SHALL NOT be averaged to form a service
     quantile; aggregation SHALL occur over merged histogram buckets (M3) or
     `sample_rate`-weighted events (W3/W5). `sweet analyze` SHALL reject a
     baseline/anomaly comparison whose cohorts lack `sample_rate` or counts.
  3. Stage durations that overlap in wall time SHALL NOT be summed into
     `total_duration_us`; the analyzer SHALL use max/critical-path composition
     and label summed compositions `overlap_suspect`.
  4. Load-bearing perf claims (Req 18 family) SHALL report offered, accepted,
     and completed rates; a run where offered ≠ accepted by >1% is `inconclusive`
     unless the gap is explained by counted refusals (server Req 5.4).

**Acceptance tests:** inject fixed downstream delay vs fixed CPU transform;
assert dashboards/analyzer attribute queue-wait vs service-time correctly
(latency-debugging discriminating experiment). Cancel-while-waiting-for-pool vs
cancel-while-holding: assert waiter unlink + exactly-once permit release
(RES-07 Bulkhead already requires this — add to W6 property list).

### F-OBS-03 — Ghost latency: cgroup quota detector + observability cost budget

**OKF evidence.** ghost-latency-cache-pollution.md: utilisation ≠ retirement
(measure IPC, LLC MPKI, backend stalls, page faults, throttling, steal); "the
producer pays before the async boundary"; controlled experiment = open-loop
offered rate, baseline, one-variable change, handler-vs-queue separation, PMU
capture, A/A control; guardrails = log budget (events/bytes/fields/producer
p99), bounded queue + published policy, collector-as-service.
revisions/cfs-quota-throttling-2026-11-05.md (superseding): quota is aggregate
CPU-time per period consumed concurrently by runnable threads; counters are
deltas; `nr_throttled/nr_periods` is NOT "% CPU lost"; leaf `cpu.stat` is
non-hierarchical — ancestor throttling is invisible at the leaf (use
`cpu.stat.local` where available); PSI says "stalled for CPU", not "quota-caused";
falsifier = throttle deltas absent, or quota canary moves throttling but not latency.

**Current Sweet.** DBG-10 detectors SW401–SW409 cover ports, zombie conns,
flow-control, long tx, SELECT*, unsafe retry, core skew, Nagle, reactor stall —
no quota/PSI/cache detector. DBG-03.6 Sites classifies waiting-for-CPU/memory/
network but labels TMA detail unavailable. M9 counts drops; M10/W6 gate
allocations, not producer time or bytes. Server Req 13.3 measures shell overhead
separately from handler cost (good foundation).

**PROPOSED insertions:**

1. `.kiro/specs/sweet-debugging/requirements.md` DBG-10 table — add two rows
   (**PROPOSED codes, reconcile SW4xx registry §6 of design.md first**):
   - `SW410 (PROPOSED)` Cgroup CPU-quota throttling aligned with request latency:
     evidence = interval deltas of `cpu.max`, `cpu.stat`/`cpu.stat.local`,
     `cpu.pressure` (PSI) at the owning cgroup **and every ancestor**, runnable
     count, affinity; detector SHALL report deltas + window, SHALL NOT report
     `nr_throttled/nr_periods` as a percentage of CPU lost, and SHALL label
     ancestor-only throttling distinctly. Correlation without a one-variable
     quota/concurrency canary SHALL be reported as hypothesis, not cause.
   - `SW411 (PROPOSED)` Observability-producer saturation: evidence = log/ring
     queue depth, drop counters (M9), producer p99 time, bytes-per-request ×
     requests-per-second vs cache/bandwidth budget; fires when turning the log
     level/sampling down (rollback control) is indicated. SHALL distinguish
     producer cost (pre-async) from sink/collector cost.
2. `sweet-observability/requirements.md` M10/W6 — add budget gate (**PROPOSED
   M10.5 / W6.4**): committed benchmark SHALL publish, for the reference workload,
   events/req, bytes/event, producer p99 ns, sink lag, drop rate; regression >
   3% (DBG-05.4 gate) fails CI. Log level, sampling, encoder, destination SHALL
   be runtime-changeable rollback controls (no redeploy), each change itself
   WideEvent-stamped so incidents can diff "what changed".
3. `sweet-debugging/requirements.md` DBG-05 — add (**PROPOSED DBG-05.5**):
   perf comparisons SHALL use open-loop offered-rate generation, report
   offered/accepted/completed, run an A/A control, and separate admission-queue
   time from handler service time (feeds F-OBS-02 fields). Closed-loop latency
   under spikes SHALL be labelled coordinated-omission-suspect.

**Acceptance:** quota canary (raise leaf quota only, hold mix/offered load/
replicas constant): quota causal ONLY if throttle deltas fall AND request p99
moves without node/neighbour harm; otherwise detector downgrades to
hypothesis (revision's falsifier). Ghost drill: toggle one observability
variable; if LLC MPKI/backend stalls don't move while latency does, cache
pollution rejected as primary cause (ghost note, experiment step 5).

### F-OBS-04 — Deployment skew contract (retention + expand/contract)

**OKF evidence.** deployment-skew.md: pin only the request class that needs it
(framework-managed asset/nav/action/prefetch pinned; arbitrary `fetch()` not;
full nav gets latest); "The database is outside the pin" — destructive migration
breaks the pinned old process; use expand→migrate→observe→contract; failure
sequences (CDN-evicted chunk 404, cross-tab cookie collision, past-retention tab
with no correct target, partial pin); proposed workflow test (old session through
a deploy, purge asset, delay response, migrate schema after session start).
playbooks/rollout-compatible-version.md: enumerate old clients/workers/readers;
expand before depending; exercise old tabs + offline return + old-worker retries
+ rollback; observe old population before removing compat paths; "binary rollback
is not complete recovery if old code cannot interpret migrated data".
Chosen-ones invariant: deployment identity, cache key, schema version must agree
for the operation's lifetime; log all three on acceptance+completion, alert on
disagreement.

**Current Sweet.** W1.2 stamps `build_fingerprint`, `code_digest`; T11 versions
NDJSON; tasks Req 13.5 pins journal payload schema by content hash, replay with
mismatched pin fails loudly; lifecycle Req 9 reload = validate→shutdown→boot;
server Req 10.5/10.6 max-requests rotation + socket-inheritance reload. Nothing
defines: how long skew is supported, which request classes are pinned, what an
expired client receives, or migration phasing. (Sweet is a framework/library —
the *adopter's* deployment is the skew surface; Sweet's contract is what the
framework guarantees/must stamp to make adopter skew observable.)

**PROPOSED insertions:**

1. `.kiro/specs/sweet-lifecycle/requirements.md` — new **Requirement 11
   (PROPOSED): Deployment Skew & Compatibility Window**, after Req 10:
   1. The framework SHALL define a declared `supported_skew` window (versions
      and/or duration, explicit config, no silent default) covering: HTTP
      clients, cached prefetches/assets, queued task payloads, scheduler jobs,
      persisted rows, and replayed webhooks arriving from old producers.
   2. Schema/contract evolution SHALL follow expand→migrate→observe→contract:
      new representations are additive and readable by old code within the
      window; contract (removal) SHALL NOT ship until the window has elapsed
      AND old-version population is observably zero (per rollout playbook step 5).
   3. Requests/tasks/events stamped with an out-of-window `build_fingerprint`/
      schema version SHALL receive a deliberate, typed recovery response
      (refresh/resume semantics, RFC 9457 problem) — never silent misrouting,
      never a generic 500. Stamping SHALL include deployment identity, schema
      version, and cache-key namespace (chosen-ones triple).
   4. Cache keys for framework-managed responses/assets SHALL include the
      deployment/schema identity wherever a mismatched generation could be
      served; a pin at the origin alone SHALL NOT be documented as skew safety.
   5. Rollback plans SHALL cover code AND data: if migrated data is unreadable
      by the old binary, rollback requires the documented data path, stated at
      release time (playbook "Recovery").
   6. Equality of the identity triple SHALL be assertable in tests and alertable
      in ops (WideEvent fields exist per W1.2 — add `schema_version` of the
      operation + `cache_namespace` (PROPOSED) so disagreement is queryable).
2. `.kiro/specs/sweet-api-framework/requirements.md` Req 23 — add criterion 8
   (PROPOSED): deployment docs SHALL state the supported-skew window and the
   expand/observe/contract operator sequence; "latest is live" SHALL NOT be
   documented as implying existing sessions belong to the latest deployment.
3. `sweet-tasks` Req 13 — append (PROPOSED 13.8): cross-version redelivery
   (old worker deserializes new payload and vice versa) SHALL be tested within
   the declared skew window; unknown-version payloads dead-letter with reason,
   never dispatch on a guessed layout (builds on Req 12 wire gate).

**Acceptance (workflow, not string unit test):** old-session-through-deploy
drill from deployment-skew "Proposed tests", adapted server-side: hold an old
client/job, deploy new build, purge one cached asset, delay one response,
expand schema mid-session; assert supported requests complete on one compatible
contract, expired identity gets the typed recovery, in-flight state survives
the chosen reload policy. **[open]** OPEN-D2: does the window live in
lifecycle (process) or a new deployment spec? Lifecycle recommended; duration/
identity format OPEN.

### F-OBS-05 — GOAWAY retry classification; probe depth law

**OKF evidence.** http2-probe-recovery-11.md: GOAWAY `last_stream_id` — streams
`>` id may be retried on a new connection; `≤` id may have reached the app, so
retrying non-idempotent ops duplicates effects; retry needs method-aware policy +
operation identity; close without usable GOAWAY = more uncertainty, not blanket
permission. Probes: startup delays liveness/readiness; liveness failure restarts,
readiness only withdraws traffic; overly deep liveness turns dependency outage
into cascading restarts; readiness from bounded/cached state, not a DB query per
probe; probe endpoints tiny, must not create the load they report.

**Current Sweet (mostly covered — say so).** Server Req 9.2 and `sweet-http2`
Req 9.1–9.2 send two-phase GOAWAY on drain; `sweet-http2` Req 9.5 and
`sweet-http-client` CLI-03.4 already specify that the client retries *only*
streams above `last_stream_id` known to be unprocessed and permitted by
operation replay policy, deadline, and retry budget; lifecycle 8.2 liveness =
cores-heartbeat only, "SHALL NOT check services"; 8.4 hysteresis, no rate/queue
thresholds; 8.5 startupProbe=`/readyz` until first success, budget =
threshold×period; 8.6 callbacks non-blocking state reads; GRD-08 `/healthz
/readyz` pre-baked `<50ns`, zero DB/network I/O, bitmask + drain latch. The
remaining gaps are: (a) classifying connection close *without* a usable GOAWAY
as `Uncertain` (not `Unprocessed`), (b) surfacing a typed
`UncertainOutcome(operation_id)` from `sweet-http-client` into
`sweet-resilience` RES-03, and (c) two probe-budget tightenings.

**PROPOSED insertions:**

1. `.kiro/specs/sweet-resilience/requirements.md` RES-03 — add sub-clause
   (**PROPOSED RES-03-G**, table alias `RES-C1`): WHEN an HTTP/2 or HTTP/3 attempt
   fails with GOAWAY carrying `last_stream_id`, the runner (extending
   `sweet-http2` Req 9.5 and `sweet-http-client` CLI-03.4) SHALL classify the
   attempt `Unprocessed` iff `stream_id > last_stream_id`, else `Uncertain`;
   connection close without a usable GOAWAY after request bytes left the socket
   SHALL also classify as `Uncertain`. `Unprocessed` MAY retry under RES-05
   (`OperationSpec.replay_safe == True` or `IdempotencyContract` within
   `abs_deadline_ns` and `RetryBudget`). `Uncertain` SHALL NOT auto-retry unless
   `OperationSpec.replay_safe == True` (raw HTTP verb `GET`/`HEAD` alone NEVER
   overrides `OperationSpec.replay_safe == False`, `SW208`; an
   `IdempotencyContract` mutation on `Uncertain` may sequentially retry only
   with the identical `operation_id`/idempotency key, never `Hedge` per RES-05)
   — otherwise return `Fail` with a typed `UncertainOutcome` cause carrying
   `operation_id` (F-OBS-01) for reconciliation.
2. `.kiro/specs/sweet-http-client` (cross-ref pointer only from resilience;
   owner reconciliation OPEN): client SHALL surface `last_stream_id` +
   classification on the failure value; SHALL NOT internally retry above the
   resilience runner (single retry layer, F-OBS-07).
3. `.kiro/specs/sweet-lifecycle/requirements.md` Req 8 — append (**PROPOSED
   8.10–8.12**): liveness SHALL NOT depend on any downstream service, DB, or
   provider (dependency outage ⇒ readiness withdrawal, never restart cascade);
   startup budget SHALL cover the worst legitimate init path (waves incl.
   pool warm-up), sized by measurement not default; probe responses SHALL be
   tiny/bounded and probe handling SHALL NOT acquire pools/locks that serving
   traffic needs (extends 8.6 + GRD-08).

**Acceptance:** GOAWAY fault-injection matrix at several `last_stream_id`s —
assert retry/uncertain per operation class (OKF proposed checks); dependency
outage drill — readiness withdraws, zero restarts; deadlock drill — liveness
recovers; startup beyond budget — startup probe holds, liveness stays silent.

### F-OBS-06 — NEW-SPEC candidate: `sweet-webhooks` (durable inbox + outbox)

**OKF evidence.** webhook-delivery.md: "A successful HTTP response should
correspond to a durable responsibility transfer, not merely successful parsing";
verify signature over **raw bytes** before parse/re-serialize (Svix envelope =
message id + timestamp; Stripe separate scheme — do not merge); signed delivery
timestamp ≠ business event time; two-write trap (`SETNX`→enqueue crash loses
work; reverse order duplicates); durable inbox = one transactional record
(provider, account scope, event id, payload digest, status, retry info) with
lease-claimed workers; four failure sequences (ack lost after commit; effect
done but completion unrecorded → reuse stable downstream key/reconcile; B-before-A
ordering with version guard; duplicate id + different payload = anomaly, never
silent overwrite); integration events are public contracts (thin-vs-fat choice,
historical fact vs snapshot); crash-point tests. playbooks/receive-webhook.md
fault injection: duplicate, crash-after-effect, bad signature, expired replay
window, missing predecessor, revoked tenant, queue outage at intake.

**Current Sweet.** GRD-05 (inbound API `Idempotency-Key`, `(principal, op, key,
request_hash)`, lease, same-tx commit for mojo-orm) is the right machinery for a
*different* boundary (caller retries with its key). Tasks Req 2.4 names commit
states local/staged/confirmed/unknown; Req 3 publish-dedup ≠ execution safety.
No spec owns provider events. Raw-body retention: guard hashes raw body during
single-pass read (GRD-05) — signature-over-raw-bytes ordering vs validation/
parse is nowhere stated.

**PROPOSED candidate spec `.kiro/specs/sweet-webhooks/` (requirements + design),
owned jointly sweet-guard (auth/signature) × sweet-tasks (inbox/relay) ×
mojo-orm (tx):**

> **WH-01 (PROPOSED) Raw-bytes authentication first.** Signature verification
> SHALL run over the exact received bytes with the provider's scheme, before
> JSON parse/transform/dispatch. Signed-timestamp tolerance SHALL be checked
> per provider protocol; business/event time SHALL be used only for domain
> ordering. Provider schemes SHALL NOT be unified into an invented header contract.
> **WH-02 (PROPOSED) Atomic durable acceptance.** Ack (2xx) SHALL be sent only
> after ONE transactional inbox record commits: (provider, tenant/account scope,
> event_id, payload_digest, received_at, status=`accepted`, attempt/lease state).
> The (provider, tenant, event_id) tuple SHALL be unique. Mark-seen-then-enqueue
> as separate writes is FORBIDDEN (two-write trap).
> **WH-03 (PROPOSED) Claimed, resumable processing.** Workers claim `accepted`
> records by lease (tasks Req 6 generation-fenced claim applies); status
> `accepted→processing→completed|failed|dead` is observable; crash recovery
> resumes from last committed status. Ack-loss retry finds the existing record
> and re-acks without repeating the effect.
> **WH-04 (PROPOSED) Stable downstream idempotency.** Before any external effect
> the worker SHALL fix a downstream idempotency key derived from
> (provider, tenant, event_id) and reuse it verbatim across retries/reconciliation
> (never regenerated per attempt — F-OBS-01 `operation_id`). Expiry SHALL cover
> the provider's actual replay horizon, declared per provider, not a generic TTL.
> **WH-05 (PROPOSED) Ordering + collision law.** Domain application SHALL be
> version-guarded: an older-version event arriving after a newer applied event
> SHALL NOT roll state backward (no-op + counted). Duplicate event_id with a
> different payload digest SHALL raise an observable anomaly and preserve the
> original record (never overwrite).
> **WH-06 (PROPOSED) Outbox publication.** Business write + outbound event SHALL
> commit in one transaction (outbox row); relay dispatches with lease-claimed
> `FOR UPDATE SKIP LOCKED`-style polling (definition owned by agent-06 data
> theme; here only the invariant: dispatch is at-least-once, consumers idempotent).
> Integration-event payloads SHALL be versioned public contracts; internal-only
> steps SHALL NOT be published as events.
> **WH-07 (PROPOSED, see F-OBS-10)** Entitlement/payment events apply WH-02…WH-05
> with monotonic version guards (old renewal never undoes newer revocation).

**Acceptance:** crash-injection at each WH-02/03/04 boundary (after commit,
after effect, after completion-store) — exactly one business effect, states
observable; duplicate/out-of-order/collision matrix; bad-signature and
replay-window expiry; queue outage at intake (ack withheld, provider retries);
B-before-A then A (no rollback). **Interim (pre-new-spec):** add pointer
requirements to sweet-guard Req 2 (raw-signature ordering) and sweet-tasks
Req 3.4 (PROPOSED) so the boundary is not silently unowned during S1 hold.
**[open]** OPEN-D5: new spec vs `sweet-guard` section? NEW-SPEC recommended —
inbox is a durability subsystem, not perimeter middleware.

### F-OBS-07 — Failover admission: promotable ≠ ready; one retry layer; fleet budget

**OKF evidence.** database-failover-stampede.md: "Promotion answers 'who may
write?' Recovery answers 'how many customer operations finish on time?'";
diagnose the first queue (attempts, distinct on-time completions, pool waits,
DB waits, device latency — same node, short intervals; lifetime hit ratios lie);
`blks_read` ≠ disk bottleneck; `cl_waiting/maxwait` climb = waiting *before*
backend; lock vs I/O wait discrimination; warm via bounded representative
read-only replay, not full-table sweep; count real server connections across
poolers×pairs×reserves×direct (worked example 4×3×20=240, +1 pooler = 300);
fence old writer, never split writes, admit bounded cohort to the ONE writer,
widen only on deadlines/queue-age; drill pass condition = distinct on-time
completions AT target rate + tail in objective + oldest pool wait non-growing;
veteran notes: hot canary tells a cold lie; shrinking queue via timeout ≠ recovery.

**Current Sweet.** RES-06 retry budget per `(origin|port)`; RES-03 breaker counts
infra failures only; M5 exposes pool stats at scrape; lifecycle readiness = all
services ready (Req 8.3) — a promoted-but-cold primary passes. No admission-ramp
state, no fleet-connection accounting, no single-retry-layer rule across
(api-gateway timeout → http-client retry → pool reconnect).

**PROPOSED insertions:**

1. `.kiro/specs/sweet-resilience/requirements.md` — append (**PROPOSED RES-13**):
   "Single retry layer & fleet accounting."
   1. For any operation path, retry/hedge amplification SHALL be owned by exactly
      one layer (the RES runner). Gateways, clients, and pool reconnect logic in
      the same path SHALL NOT independently retry the same operation; total
      effective attempts = product across layers (extends RES-12 depth guard to
      failover/reconnect paths) and SHALL appear in `sweet inspect --json`.
   2. Reconnect after writer loss SHALL use capped exponential backoff with full
      jitter (RES-02), bounded by `abs_deadline`; ambiguous commits (effect
      possibly applied, ack lost) SHALL return typed `UncertainOutcome` keyed by
      `operation_id` (F-OBS-01) for reconciliation — never blind re-execution.
   3. The client fleet SHALL declare an aggregate connection budget computed at
      the largest simultaneous fleet (incl. rolling-deploy overlap):
      `poolers × db/user pairs × server_conn + reserves + direct`. Exceeding it
      requires explicit config change; autoscaling pooler count alone SHALL NOT
      silently raise the DB backend budget (alert/metric, owner mojo-orm OPEN-D6).
2. `.kiro/specs/sweet-lifecycle/requirements.md` Req 8 — append (**PROPOSED
   8.13**, table alias `LC-C3`, after F-OBS-05's 8.10–8.12): readiness for a writer-dependent service SHALL require
   (a) confirmed single-writer exclusivity (fenced predecessor) AND
   (b) admission state `ramping|open` with cohort bound; role/leader-lock alone
   SHALL NOT report ready. Admission widens only while distinct on-time
   completions hold at offered rate, tail within SLO (W5), and oldest pool-wait
   non-growing over the declared window; queue shrinkage accompanied by rising
   timeouts SHALL be treated as non-recovery. Lower-priority work sheds first.
3. `sweet-debugging` — detectors cross-ref (PROPOSED DBG-10 note): pool-wait
   timelines SHALL be readable as (waiters, oldest-wait age, distinct completions,
   timeouts) from WideEvent `pool_wait_us` + counts (F-OBS-02), same-node
   short-interval only.

**Acceptance:** staging drill per OKF (two matched runs: representative-read
standby vs replay-only; fixed offered rate/retry/pool topology; report outage→
writer-confirmed→first-ack→sustained-recovery separately; repeat runs, no single
mean). Fleet-arithmetic test: bump pooler count, assert budget metric/alert fires.

### F-OBS-08 — PostgreSQL plan evidence + memory multiplication

**OKF evidence.** postgres-evidence-11.md: `EXPLAIN` estimates vs `EXPLAIN
ANALYZE` executes (writes really happen unless rollback-wrapped); compare
estimated vs actual rows, multiply actual×loops; `cost` is not ms; `shared hit`
vs `shared read` ≠ physical I/O; warm plan ≠ cold claim. Memory: `work_mem` is
per sort/hash operation; a query can run several, sessions multiply, hash uses
`work_mem × hash_mem_multiplier`, parallel workers multiply again — budget =
product, admission control is part of memory design. Parameters change plans:
generic vs custom prepared plans; capture per tenant-size/predicate class;
re-plan after DDL/statistics changes. playbooks/triage-slow-query.md steps
1–7 + completion evidence (separate conn-wait/exec/transfer; execution order
warning; median AND heavy tenants).

**Correction-register link.** `systems/research-and-corrections.md` lists
"`work_mem` is a per-connection memory limit" as a corrected original claim —
the multiplication reading above is the corrected one; do not re-import the old claim.

**Current Sweet.** WideEvent may carry `sql_plan_hash` (W2.2); SW404/SW405 exist;
`mojo-orm` Requirement 60 (`Automatic Query Plan Analysis`,
`mojo-orm/requirements.md:1052`) **currently specifies** `THE Session SHALL
automatically execute EXPLAIN ANALYZE for queries exceeding slow_query_threshold`
— a live correctness/data-corruption defect if applied to `INSERT`/`UPDATE`/
`DELETE` or side-effecting functions, because `EXPLAIN ANALYZE` actually executes
the statement! Nor does Req 60 capture `actual×loops`, spills, buffer hits/reads,
cold-vs-warm cache temperature, or parameter selectivity classes.

**PROPOSED insertions:**

1. `.kiro/specs/mojo-orm/requirements.md` Req 60.1 — **AMEND (P1 safety fix):**
   automatic `EXPLAIN ANALYZE` on live slow queries SHALL be restricted strictly
   to read-only (`SELECT` without volatile/mutating functions) queries or replaced
   by `auto_explain`-equivalent passive plan capture; manual `EXPLAIN ANALYZE` on
   write statements in `sweet doctor`/tests SHALL execute inside an explicit
   `BEGIN … ROLLBACK` transaction.
2. `.kiro/specs/sweet-debugging/requirements.md` DBG-10 — new detector row
   (**PROPOSED `SW412`**, table alias `DBG-C3`, reconcile registry): plan-shape regression — estimated
   vs actual rows diverge beyond declared factor at some node, work multiplied
   by loops, spills, or buffer reads spike for `sql_plan_hash`, per tenant class.
   Evidence SHALL include parameter distribution class (median/heavy tenant),
   never raw bind secrets (DBG-06.4).
3. `.kiro/specs/sweet-observability/requirements.md` — amend W2.2 field list
   (**PROPOSED**, table alias `OBS-C3`): when a plan is captured (debug bundles DBG-06 / `sweet doctor`
   live probes only, never hot path), record planning_ms, execution_ms,
   rows_est/actual×loops per node, buffers, spill bytes, cache temperature
   (cold|warm), stats age. Hot-path WideEvents carry the hash + counts only.
4. `mojo-orm` (owner OPEN-D6) — PROPOSED budget formula requirement:
   `peak_mem ≤ Σ_sessions Σ_operators work_mem × (hash_multiplier if hash)
   × (parallel_workers + 1)` — participating processes INCLUDE the query leader,
   so zero parallel workers still budgets the leader's own `work_mem` (e.g. an
   operator sort); the bound excludes planning memory and non-operator allocations,
   which SHALL be stated wherever the bound is quoted. Admission bound (queue/deadline/reject); prepared
   plans SHALL be captured per selectivity class in tests (`EXPLAIN EXECUTE`
   with representative binds; write forms rollback-wrapped).

**Acceptance:** cold vs warm + small vs large tenant plan captures differ in
recorded shape (not just timing); memory-budget property test with synthetic
multi-operator/multi-session load; completion evidence per playbook (results
preserved, bottleneck improved, budgets unexceeded, on median and heavy tenants).

### F-OBS-09 — Flags: stable exposure, exposure≠assignment, SRM gate

**OKF evidence.** flag-experiment-11.md: bucket = `hash(stable_subject_key ‖
flag_identity)` into fixed range, canonical encoding + documented hash version,
no process-local randomness; subject-key or flag-reuse changes the population;
evaluation returns a reason (targeted rule / bucket / default / missing config /
fail-safe); cache config with staleness bound + defined control-plane-down
behaviour; "An assignment event says who was eligible… An exposure event says
the user actually encountered the behaviour"; SRM check before interpreting lift;
remove flags after decision; kill-switch owner/propagation/audit. Proposed
checks: cross-process stability, bucket boundaries, missing subject, hash-version
migration, control-plane outage, duplicate/delayed exposure, skewed assignment
blocks analysis.
product-experiments…md adds: define unit/denominator/eligibility/attribution
window before any rate; pre-declare primary outcome + guardrails.

**Current Sweet.** Only `feature_flags` as an allowed WideEvent field (W2.2) and
GRD-03 ShadowMode. No flag subsystem spec inspected.

**PROPOSED candidate** (`sweet-experiments`, scope OPEN-D3 — telemetry slice may
fold into observability without owning product experimentation):

> **FX-01 (PROPOSED)** Bucketing SHALL be `bucket = H(hash_version, flag_id,
> subject_key) mod 10000`-style stable function (exact H owned by spec;
> Sweet precedent: trace-id low-bits sampling T6). Process-local randomness
> SHALL NOT decide assignment. Reusing a flag id for a new experiment or changing
> the subject key definition SHALL mint a new flag identity.
> **FX-02 (PROPOSED)** Every evaluation SHALL return a bounded reason enum
> (`targeted|bucket|default|missing_config|fail_safe`) stamped (bounded, no raw
> subject) on WideEvent; config staleness bound + control-plane-unavailable
> behaviour SHALL be declared per flag (fail-safe path named).
> **FX-03 (PROPOSED)** Assignment and exposure SHALL be distinct events sharing
> one event identity (retry-safe, F-OBS-01); analyses claiming treatment effects
> SHALL require exposure events, not assignments. Sample-ratio check SHALL run
> before interpretation; SRM failure SHALL block the analysis verdict
> (`srm_suspect`, reason) rather than publishing a lift.
> **FX-04 (PROPOSED)** Flag removal/kill-switch: owner, propagation bound, and
> audit event SHALL be declared; expired flags SHALL be removable without
> behaviour change (dead-branch elimination test).

**Acceptance:** same subject across processes/reload = same bucket; boundary
values ±1 bucket; injected duplicate/delayed exposure = single count; skewed
assignment fixture = analysis blocked. Priority P3: build only if Sweet grows a
flag surface; the WideEvent stamping half (FX-02) can land as observability
amendment alone.

### F-OBS-10 — Entitlement as durable (webhook-shaped) state

Entitlement content (product-experiments…md: durable state machine over
purchase/renewal/refund/revocation/grace; old renewal must not undo later
revocation; lost-ack ⇒ pending/reconciliation, never "pay again with new identity";
audit trail payment≠grant≠device-sync; platform policy as versioned constraint)
is **[inf]** application of F-OBS-06 machinery, not a framework primitive.
**PROPOSED:** if adopters build entitlements on Sweet webhooks, WH-05's version
guard + WH-04 stable keys already give monotonic transitions and no-double-charge
reconciliation; Sweet's spec obligation is only WH-07's generic rule + documenting
that entitlement is adopter-domain state. Whether Sweet ships entitlement features
at all is OPEN-D4. The Hook Model / startup / persuasion material in the same OKF
file is quarantined (below).

### F-OBS-11 — Notifications/backpressure: starvation bound, TTL dispatch, durable digest, adaptive rate

**OKF evidence.** notification-systems-architecture.md §§1–3 + matrix:
strict priority starves low class when `λ_high ≥ μ` (queueing formula);
mitigations = weighted shares, aging `P_eff = P_base + α·t_wait` (needs units/
bounds/tie-breaks), dedicated fleets (shared deps still couple); broker priority
reality (Rabbit prefetch cannot reorder unacked; Kafka no native priority;
SQS none — separate queues/topics). Digests: ephemeral cache TTL loses windows on
eviction/restart; durable tumbling/hybrid windows, atomic bucket claim
(`FOR UPDATE SKIP LOCKED` in one tx / Lua RENAME), read-receipt suppression,
quiet hours. Rate: per-process bucket ×N pods multiplies quota breach;
429 `Retry-After` floor + bounded jitter after (never before); TTL-expired
messages dead-letter BEFORE dispatch (don't burn quota on dead OTPs); AIMD with
ceiling/floor/cooldown as *illustrative* params (RFC 5681 is TCP, not provider law).

**Current Sweet.** Inbound side solved (GRD-01 `LimitScope` anti-×N). Tasks:
full jitter Req 4, per-name caps Req 8, priorities deferred V2 (Deferral 3);
resilience RES-02 `Retry-After` floor + 30 s tarpit cap, RES-06 budget.
Missing for outbound/async: starvation bound, dispatch-time TTL, digest claim,
fleet-counted provider limiter, adaptive controller.

**PROPOSED insertions:**

1. `.kiro/specs/sweet-tasks/requirements.md` Req 8 — append (**PROPOSED
   8.3–8.5**, binding when V2 priorities land): strict-priority scheduling SHALL
   NOT be the sole policy; scheduler SHALL provide aging (effective priority
   grows with dwell, bounded, deterministic tie-break) and/or a minimum-share
   guarantee per class, with starvation metrics (oldest-wait per class) in
   Req 9 observability. Prefetch/unacked buffers SHALL be counted as reserved
   capacity in fairness accounting (broker prefetch hazard, generic form).
2. `sweet-tasks` Req 4 + Req 6 — append (**PROPOSED TASK-C2**): at dispatch/claim
   time (not only enqueue), if the task's TTL has elapsed the task SHALL
   dead-letter with reason `expired_before_dispatch` WITHOUT invoking the
   handler/provider call. Because bare `CLOCK_MONOTONIC` timestamps are not
   comparable across hosts/boots and host wall clocks can skew across producers
   and workers, durable `PostgresBroker` rows SHALL persist `expires_at_utc`
   computed on the store's clock (alongside `attempt` count for retry caps) and
   the `FOR UPDATE SKIP LOCKED` claim query SHALL return
   `remaining_ttl_ms = (expires_at_utc - clock_timestamp())` (or dead-letter
   `remaining_ttl_ms <= 0` directly in SQL); on positive claim, the worker
   anchors `local_deadline_mono_ns = mono_now_ns + remaining_ttl_ns` on its own
   monotonic clock (the same clock leases use).
3. `.kiro/specs/sweet-resilience/requirements.md` — new (**PROPOSED RES-14**,
   table alias `RES-C3`): Outbound provider rate limiting.
   1. Provider quotas are fleet-scoped: local per-core/per-process limiters
      SHALL be configured as partition of one declared fleet budget (analog of
      GRD-01 `LimitScope` outbound), or coordinated via shared store/egress
      proxy; N× multiplication SHALL be a freeze-time warning (SW-class diag).
   2. On 429: `sleep ≥ Retry-After` then bounded jitter (RES-02 floor stands);
      expired messages fall to TASK-C2 dead-letter, never consume tokens.
   3. Adaptive control (AIMD): parameters are explicit config (ceiling from
      current provider quota, floor, eval window, cooldown); OKF's example
      numbers SHALL NOT be copied as constants. Controller state SHALL be
      observable (current rate, last 429, cooldown-until) on WideEvent/admin.
4. Durable-digest pattern (PROPOSED note in sweet-tasks Req 13 or candidate
   notification spec, OPEN-D7): aggregation windows SHALL live in durable
   storage (DB/outbox), claimed atomically (single-tx status transition);
   in-memory/cache aggregation with TTL is acceptable only for loss-tolerant
   classes explicitly declared `at_most_once` (tasks Req 1.4 honesty).

**Acceptance:** starvation drill (λ_high ≥ μ sustained: low class still completes
within declared bound or sheds with counted reason); expired-OTP fixture (zero
provider calls after TTL); N=4 limiter nodes vs quota Q (aggregate ≤ Q);
429 storm (no retry before Retry-After; spread after; breaker/cooldown visible).

## Rejection / quarantine list

OKF claims that must NOT be copied into Sweet specs, and why:

1. **Verbatim transcript runs** in every enhanced file (marked
   `okf:verbatim-migration` / "Preservation record"): historical source text, not
   reviewed guidance. Only the enhanced synthesis + its cited primaries are usable.
2. **Microarchitecture constants as universals** (ghost-latency: 64 B lines,
   "L3 = 40 cycles", every-core-evicts-every-core): OKF itself qualifies these;
   Sweet specs are portable — use counters/ratios, never constants.
3. **"600 B logging saturates the memory bus"**: OKF's own arithmetic check rejects
   it (60 MB/s at 100k rps). Require bytes/s arithmetic before mechanism claims.
4. **CFS folk readings corrected by the revision**: "`nr_throttled/nr_periods` =
   % CPU lost"; leaf-counter-only diagnosis; "`cpu.max = max` ⇒ dedicated CPU";
   removing limits as universal tuning. Import only the revision's delta +
   ancestor-walk + canary-falsifier method.
5. **Portable failover constants**: "10% cohort", "3–5 min grace", hot-canary-as-
   readiness (OKF: hot canary tells a cold lie). Pass conditions are shapes, not numbers.
6. **Merged Stripe/Svix header contract** and **Vercel cookie/retention specifics**
   (deployment-skew `stale_after` already passed; provider contracts must be
   re-verified against the deployed platform at adoption time).
7. **Broker priority recipes** (RabbitMQ `x-max-priority` ranges, Kafka topic-per-
   class, SQS FIFO): Sweet V1 has no broker; import only the generic laws
   (prefetch reserves capacity; strict priority starves; partition order ≠ priority).
8. **AIMD example parameters** (`+2 req/s`, `β=0.5`, 10 s/30 s windows) and any
   "sub-second OTP" promise: OKF labels them illustrative; RFC 5681 governs TCP.
9. **Product/marketing material** in product-experiments…md (Hook Model, habit
   loops, startup pillars) and Apple-policy universals: not framework engineering;
   platform rules are per-storefront versioned constraints to verify, not copy.
10. **Corrected originals** per `systems/research-and-corrections.md` register —
    notably "`work_mem` is a per-connection limit" (F-OBS-08 uses the corrected
    multiplicative reading) and any breaker-store-failure fail-open/closed claim
    imported without re-derivation (cf. GRD-02's explicit FailToLocal/FailClosed).
11. **`EXPLAIN` keyword-ranking folklore, 5–10× retry multipliers, `SETNX`
    ttl-as-durability**: each OKF note corrects or bounds these; copy the corrected
    mechanism, never the original slogan.
12. **Historical-platform claims** (Node `nextTick` starvation as a Sweet concern,
    Python/C-sized examples in outbox playbooks): Sweet is thread-per-core Mojo;
    translate invariants (bounded deferral, owned payloads) or drop.

## Open decisions for the owner

- **OPEN-D1 (F-OBS-01):** `attempt_id` opaque `UInt64` vs promoted task `attempt`
  counter in WideEvent. Owner: sweet-tasks + sweet-observability.
- **OPEN-D2 (F-OBS-04):** skew-window ownership (lifecycle Req 11 recommended)
  and window units (versions vs duration vs both); expired-deployment response
  shape (problem type + resume semantics) — needs api-framework Req 6/20 alignment.
- **OPEN-D3 (F-OBS-09):** does Sweet grow a flags/experiments surface at all?
  If not, land only FX-02 stamping as an observability amendment.
- **OPEN-D4 (F-OBS-10):** entitlements in-scope for Sweet, or documented adopter
  pattern over `sweet-webhooks`? Recommendation: adopter pattern only.
- **OPEN-D5 (F-OBS-06):** new `sweet-webhooks` spec vs sweet-guard section.
  Recommendation: new spec; guard/tasks keep pointers. Also: which providers'
  signature schemes are V1-supported (scheme-per-provider, WH-01)?
- **OPEN-D6 (F-OBS-07/08):** mojo-orm ownership of fleet connection budget,
  failover admission state, and plan-memory budget formula. This note proposes
  the contracts; mojo-orm spec must own the mechanisms (agent-06 overlap).
- **OPEN-D7 (F-OBS-11):** notifications as framework capability vs adopter
  pattern on sweet-tasks. Minimum viable: TASK-C starvation/TTL law in
  sweet-tasks regardless; digest/queue-class machinery only if owned.
- **OPEN-D8 (F-OBS-03):** detector code allocation — SW410/SW411/SW412 are
  PROPOSED placeholders; sweet-debugging §6 registry + collision gate
  (`DBG-I10`) must confirm free codes before any merge.

## Appendix — "chosen-ones" (senior-only rationale, still source-bound)

1. **Ack is a durability statement, not a parse result.** Every system in this
   theme fails at a boundary where "received" was confused with "owned":
   webhook 200-before-commit (webhook-delivery), GOAWAY-uncertain retry
   (http2-probe), promoted-primary role-as-readiness (failover-stampede),
   timer-flushed digest loss (notification §2). Sweet's structural advantage:
   name the owned state (`accepted`, `Uncertain`, `ramping`) in the type, and
   the bug class becomes unrepresentable — same move as `Outcome::Abort`.
2. **The queue you see shrink may be emptying through the timeout door.**
   Failover veteran note: falling `cl_waiting` + rising client failures =
   zero recovery. General form for Sweet metrics: every queue gauge must be
   paired with distinct on-time completions and timeout counts (F-OBS-02/07),
   or the dashboard rewards dropping your slowest customers.
3. **A leaf cgroup counter can be innocent while its parent kills you** —
   and the standard dashboard denominator (node cores) hides both. The revision's
   ancestor-walk + delta discipline is the observability analog of Sweet's
   "no pointer crosses cores": evidence has an owner hierarchy; read all of it.
4. **Memory budgets multiply; they never add.** `work_mem` × operators ×
   sessions × hash-multiplier × workers; poolers × pairs × connections ×
   fleet-size; local rate limiters × N pods; retry layers × attempts. Every
   Sweet budget that is per-core/per-session/per-node needs its fleet-product
   written next to it (M8 caps, RES-06, GRD-01 already model this — extend).
5. **Deployment identity × cache key × schema version, or it didn't happen.**
   Deployment-skew's chosen-ones triple is the release-time version of
   F-OBS-01's identity law: pinning one leg (origin routing) while another
   (shared DB, CDN key) drifts is partial pinning = no pinning. WideEvent
   already stamps two legs; close the triple.
6. **Correlation is not causation-carrying.** Trace context propagates ids;
   it does not propagate tenant, authz, cancel, or idempotency (telemetry-
   causality). The systems that conflate them don't fail noisily — they fail
   by trusting forged context. Sweet re-derives at boundaries (GRD-05) — make
   it a stated law (T12.3) so future handoffs (queues, workers) inherit it.
7. **SRM before story.** A beautiful treatment lift on a skewed assignment is
   a logging bug wearing a lab coat (flag-experiment-11). Same shape as
   "p99 without denominator" and "hot canary": measurement validity is a
   precondition to interpretation, and Sweet analyzers should enforce the
   precondition mechanically (FX-03, OBS-C2) rather than trusting readers.
8. **Producer pays before async.** Ghost-latency's durable law: moving work
   across a ring/thread changes who waits, not whether the request thread
   spent cache lines, allocator metadata, and formatting cycles. Any Sweet
   "async therefore free" claim (logging, tracing tiers T10) must be budgeted
   at the producer (F-OBS-03), verified by counters, falsifiable by A/A runs.

— End of agent 05 note. Synthesis/consolidation intentionally left to the parent pass.
