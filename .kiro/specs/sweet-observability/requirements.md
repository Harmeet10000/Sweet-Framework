# Requirements Document: Sweet Observability

## Introduction

This document specifies the metrics, tracing, and canonical wide-event requirements for the sweet framework: a compile-time metric registry with per-core metric cells merged at scrape, the CardinalityGuard against label explosion, the admin `/metrics` endpoint in Prometheus text format, W3C Trace Context parsing with zero allocation, deterministic head sampling, arena-owned span records, per-core span rings, NDJSON V1 export through the logging pipeline, and **Component W** — arbitrarily-wide canonical structured request events (`WideEvent`) with zero-alloc local tail-biased target-rate sampling, event-driven SLO classification, and offline BubbleUp-style dimension-diffing (`sweet analyze`) adapted from Charity Majors, Liz Fong-Jones & George Miranda (*Observability Engineering*). The binding constraint is inherited from the research program: **observability must never break the zero-alloc hot path** (R5 preamble; Constitution Principles II, III, V).

The spec supersedes master-spec Req 24's eight bullets (Req 24 becomes a pointer at the amendment pass, mirroring the pointer pattern; R10 §3.3 OBS-1) and integrates three refinements ratified in the synthesis: R8a §3.6 observability configuration rules (sampler enum fail-loud, noise filters, instance identity at scrape-merge, boot-time-only label changes), R8b F-L6 subscriber-gated heavy tracing, and R8b A8b-9 dev-mode profiling surface (design.md, Component P). OTLP export and in-process cross-service distributed tail sampling are explicit non-goals with triggers (R5 §3.2 non-goals; DR-28).

**Source precedence:** house-format encoding of `docs/research/05-observability.md` §3.2 (R5), approved for merge by R10 §3.0 item N2 / decision DR-09. Metric invariants are canonically namespaced `INV-OBS-M1..M5` (disjoint from `sweet-memory` `INV-M1..M8`), and ring-transport invariants map to `sweet-logger` `INV-LOG-1..10` (superseding research-draft `INV-L1..L6`). Additive requirements `W1–W6`, invariants `INV-W1..W6`, and properties `P-W1..P-W6` extend `M1–M11` and `T1–T11`.

**S1 Stability & Implementation Hold (Constitution Principle I):** All Mojo implementation of these requirements is held under [S1](../sweet-api-framework/mojo-stability.md) pending Modular `@stable` API marker inventory on the current `mojo >=1.3.0,<1.4.0` pin. Wire schemas, invariants, sampling math, and offline CLI contracts remain normative now.

## Glossary

- **Metric_Registry**: static comptime table of metric descriptors (name, help, type, unit, label schema)
- **Core_Metrics**: per-core metric cell owned by exactly one core; written only by its owner
- **Scrape**: Prometheus pull over the admin `/metrics` endpoint; merges per-core cells at scrape time
- **CardinalityGuard**: comptime label-schema enforcement with a per-metric series cap and rejection counter
- **Trace_Context**: W3C traceparent-derived fixed struct (16-byte trace id, 8-byte span id, 1-byte flags) carried explicitly in the request context
- **Span_Record**: fixed-size arena-owned span record
- **Span_Ring**: per-core SPSC ring of span records
- **Head_Sampling**: deterministic decision at trace start on trace-id low bits
- **Callsite_Table**: process-static comptime table of span names / log callsite metadata
- **Seqlock**: sequence-counter snapshot protocol guarding scrape reads against hot-path writes
- **NDJSON**: newline-delimited JSON; the V1 span export format
- **OTLP**: OpenTelemetry Line Protocol (protobuf) — V2 export tier
- **Subscriber-gated**: instrumentation tier whose cost is zero unless a subscriber (exporter/profiler) is attached (R8b F-L6)
- **WideEvent**: a single canonical, arbitrarily-wide structured NDJSON event emitted once per completed request, accumulating high-cardinality and high-dimensionality execution context across every pipeline stage (Majors et al., Ch. 5–7)
- **WideEventSlot**: core-local fixed-capacity slab (default 2 KiB or 4 KiB configurable cap `[design]`) drawn from `SlotPool[WideEventSlot]` at request edge; zero heap allocations, survives `PendingSlot` I/O parks
- **Tail-Biased Target-Rate Sampling**: zero-alloc local exit-gate sampling that promotes 100% of anomalous requests (`sample_rate = 1`) and dynamically samples baseline traffic per `(op_id, status_class)` key using a core-local sliding-window counter, stamping the exact integer `sample_rate` on every emitted event (Majors et al., Ch. 17)
- **BubbleUp / Dimension-Diffing**: offline statistical comparison (`sweet analyze`) ranking every wide-event key by distribution divergence between a baseline cohort and an anomaly cohort (Majors et al., Ch. 8)
- **Event-Driven SLI / SLO**: per-request boolean classification (`sli_eligible`, `sli_good`) derived from `OperationSpec` latency/status budgets in `CanonicalOpIR`, enabling exact sample-rate-weighted error-budget burn-rate calculation directly from wide events (Majors et al., Ch. 12–13)
- **ODD (Observability-Driven Development)**: engineering practice of treating wide-event context, SLI classification, and redaction verification as part of feature definition and CI gating (Majors et al., Ch. 14)

## Requirements

### Requirement M1: Metric Registry

**User Story:** As a framework developer, I want every metric declared at compile time with a label schema, so that undeclared or unbounded series cannot exist and the record path stays allocation-free.

**Source:** R5 §3.2 Requirement M1.

#### Acceptance Criteria

1. THE Metric_Registry SHALL declare every metric at compile time: name, help text, type (counter/gauge/histogram), unit, and label schema
2. THE Metric_Registry SHALL reject undeclared metric names and label keys at compile time (comptime tables) where possible and at startup otherwise
3. THE record path of any metric SHALL NOT allocate heap memory and SHALL NOT take locks
4. THE Metric_Registry SHALL store per-core metric cells; each cell SHALL be written only by its owning core

### Requirement M2: Counters

**User Story:** As an operator, I want counters whose merged values exactly equal recorded events, so that dashboards and alerts are trustworthy.

**Source:** R5 §3.2 Requirement M2.

#### Acceptance Criteria

1. WHEN a counter is incremented on a core, THE Core_Metrics cell SHALL perform a local (non-atomic when the cell is core-private) integer add
2. THE Scrape SHALL merge per-core counters using the descriptor's aggregation (default sum)
3. THE merged counter series SHALL equal the total events recorded within one scrape interval (property P-OBS-M1)

### Requirement M3: Latency Histograms

**User Story:** As an operator, I want constant-footprint latency histograms, so that quantiles are available in Prometheus without any allocation on the record path.

**Source:** R5 §3.2 Requirement M3.

#### Acceptance Criteria

1. THE framework SHALL record request latency into fixed log-linear buckets pre-allocated at startup (HdrHistogram-style, constant footprint)
2. THE /metrics endpoint SHALL expose cumulative buckets plus `_sum` and `_count` so quantiles (p50, p95, p99, p999) are computed by Prometheus; a DDSketch-style fixed sketch MAY be exposed as an alternative series for exact-ish p999
3. THE histogram record path SHALL NOT allocate and SHALL complete in a bounded number of instructions (one bucket index computation + one add)

### Requirement M4: Per-Core RPS

**User Story:** As an operator, I want per-core request rates to diagnose skew, with series counts bounded by core count, so that per-core visibility never becomes a cardinality problem.

**Source:** R5 §3.2 Requirement M4; R8a §3.6.2 refinement (instance identity at scrape-merge).

#### Acceptance Criteria

1. THE framework SHALL expose total requests per core as counters merged by sum
2. THE Scrape MAY additionally expose per-core series (`sweet_core` label) for skew debugging; per-core series count SHALL be bounded by core count
3. Instance/application identity SHALL appear only as scrape-merge keys, never as hot-path metric labels (R8a §3.6.2; Platformatic's blanket instance labeling is the counter-example)

### Requirement M5: Infrastructure Gauges

**User Story:** As an operator, I want memory, pool, and queue gauges read at scrape time, so that infrastructure health is observable without sampling the hot path.

**Source:** R5 §3.2 Requirement M5.

#### Acceptance Criteria

1. THE framework SHALL expose memory arena utilization, connection-pool statistics (created/reused/in-flight/idle/leaked), and background-task queue depth as gauges read at scrape time from owning-core state
2. THE gauges SHALL NOT be sampled on the hot path
3. Gauge values SHALL be published by owning cores at natural checkpoints (request end, pool operations) into gauge slots

### Requirement M6: Error Rates

**User Story:** As an operator, I want errors counted under a bounded enum, so that error-rate series can never grow unbounded.

**Source:** R5 §3.2 Requirement M6.

#### Acceptance Criteria

1. THE framework SHALL count errors by a bounded, comptime-declared error-type enum (HTTP status class, timeout, decode failure, upstream failure, internal)
2. WHEN an error does not map to the enum, THE framework SHALL count it under `other` (never a new label value)

### Requirement M7: Prometheus Exposition

**User Story:** As an operator, I want a Prometheus text `/metrics` endpoint on the admin plane that merges per-core cells at scrape, so that standard tooling works without any hot-path locking.

**Source:** R5 §3.2 Requirement M7.

#### Acceptance Criteria

1. THE framework SHALL expose the admin `/metrics` endpoint serving Prometheus text format (OpenMetrics-compatible), on a port/socket separate from the data plane
2. THE Scrape SHALL merge per-core cells at scrape time per declared aggregations; merging SHALL be lock-tolerant (seqlock snapshot or per-core snapshot via the existing message channel)
3. THE scrape rendering SHALL write into a scrape-scoped arena buffer and SHALL NOT allocate from the global heap
4. WHEN a scrape overlaps a hot-path write, THE reader SHALL retry the snapshot a bounded number of times and SHALL otherwise skip that core's delta (stale-read avoidance), counting skips

### Requirement M8: CardinalityGuard

**User Story:** As an operator, I want comptime label schemas with a hard series cap, so that metric cardinality can never explode through route ids, user ids, or raw paths.

**Source:** R5 §3.2 Requirement M8; R10 §7 risk 11.

#### Acceptance Criteria

1. THE CardinalityGuard SHALL enforce comptime-declared label schemas; runtime label values SHALL only come from bounded allowlists (registered route ids, HTTP method enum, status class enum)
2. THE CardinalityGuard SHALL cap series per metric (default 512); WHEN the cap is exceeded, THE guard SHALL reject the label combination and increment `sweet_metrics_label_rejected_total`
3. THE CardinalityGuard SHALL never accept raw request paths, user ids, emails, or trace ids as metric labels (Prometheus naming practices)
4. Label-schema changes SHALL be a restart-time operation, never runtime relabeling (R8a §3.6.5; registry-wipe semantics in Platformatic prove runtime relabel is a dead end)

### Requirement M9: Self-Metrics

**User Story:** As an operator, I want the framework to expose its own health metrics, so that observability subsystem failures are visible before they cause silent data loss.

**Source:** R5 §3.2 Requirement M9; R5 §3.1.2 Req 28 (logger self-observability).

#### Acceptance Criteria

1. THE framework SHALL expose its own health metrics: log dropped totals, log queue depth, sink error totals, oversized-datagram drops, span-ring drops, wide-event ring drops (`sweet_wide_events_dropped_total`), wide-event truncations (`sweet_wide_events_truncated_total`), wide-event tail promotions (`sweet_wide_events_promoted_total`), wide-event dynamic sample-outs (`sweet_wide_events_sampled_out_total`), metric scrape counts, label rejections, registry size (series count)

### Requirement M10: Performance and Correctness Tests

**User Story:** As a framework developer, I want committed benchmarks and property tests for the metrics paths, so that the zero-alloc and merge-correctness contracts are continuously verified.

**Source:** R5 §3.2 Requirement M10; R8b A8b-8/A8b-9 refinements (DR-22, DR-23).

#### Acceptance Criteria

1. THE committed benchmarks SHALL measure: counter increment ns, histogram record ns, gauge read ns at scrape, exposition bytes and render time for the full registry
2. THE property tests SHALL verify P-OBS-M1 (sum of per-core counters equals recorded events), P-OBS-M2 (histogram bucket counts sum to `_count`), and P-OBS-M3 (0 heap allocations in record paths, measured)
3. THE exact allocation counter SHALL run as a CI regression gate on the reference workload (R8b A8b-9.4; DR-22)
4. A CI test SHALL assert the registry's total series count stays within the M8 caps (R5 R-08 mitigation)

### Requirement M11: Observability Configuration

**User Story:** As an operator, I want a typed observability config with a fail-loud sampler enum and default noise filters, so that misconfiguration fails at boot and noise never reaches series.

**Source:** R8a §3.6.1 (telemetry config schema; sampler enum; `red_metrics` noise filters); R10 §3.0 N2 refinement 1 (mandatory with N2).

#### Acceptance Criteria

1. THE observability configuration SHALL mirror the split: `{ enabled, application_name, exporter, sampler, instrumentations }` with the sampler `type` drawn from the OTEL sampler-name enum
2. WHEN an unknown sampler name is configured, THE framework SHALL fail loudly at boot (fail-loud on unknown; R8a §3.6.1)
3. THE HTTP metric RED aggregation SHALL exclude OPTIONS and HEAD methods by default (`exclude_methods`); route exclusion SHALL be configurable (`exclude_routes`)
4. WHEN the mapping from an OTEL sampler name to sweet's trace-id-ratio model is undefined (e.g., `parentbased_*`, which presumes ambient parents sweet does not have), THE framework SHALL reject it at boot with the reason documented (R8a §5.6)

### Requirement M12: Denominators and cost

1. Publish counts for offered, accepted, completed, rejected, aborted and timed-out work over aligned windows and selectors. Show in-flight changes and the count and rate excluded by every success filter. Unexplained offered-to-accepted loss above 1% makes a performance comparison inconclusive.
2. Merge compatible histogram buckets before computing percentiles. For sampled events weight by inverse inclusion probability. Reject comparisons missing counts or sampling provenance. Never average per-core percentiles or sum overlapping stages. Use elapsed critical-path time.
3. Every bounded queue publishes depth, drops, oldest eligible age (`*_oldest_age_ms`) and observation validity. Zero on a known empty queue, unknown on missing observation. Track time in reservation and delayed state separately. A queue stuck at depth one must show increasing age.
4. On the reference workload report events/request, bytes/event, producer p99 time, sink lag and drops. Separate enqueue work from collection. Require a repeatable A/A control and the Req 18 variance gate. Flag cost regressions above 3% on like-for-like runs, with explicit absolute budgets for zero baselines. Record changes to level, sampling, encoder or destination. Use authorized predeclared controls or Req 17 drain/restart for frozen settings.

### Requirement T1: Trace Context Struct

**User Story:** As a framework developer, I want a fixed-size trace context carried explicitly in the request context, so that propagation is allocation-free and free of ambient state.

**Source:** R5 §3.2 Requirement T1.

#### Acceptance Criteria

1. THE Trace_Context SHALL be a fixed-size value type (16-byte trace id, 8-byte span id, 1-byte flags) carried explicitly in the request context (master design, RequestContext); no ambient/global propagation state
2. THE Trace_Context SHALL be copyable without heap allocation

### Requirement T2: traceparent Parsing

**User Story:** As a framework developer, I want strict, total W3C traceparent parsing, so that malformed or hostile headers can never allocate, raise, or panic.

**Source:** R5 §3.2 Requirement T2.

#### Acceptance Criteria

1. WHEN a `traceparent` header is present, THE parser SHALL validate strictly per W3C Trace Context: exact lengths (32/16 hex chars), lowercase hex, non-zero ids, version not `ff`; invalid SHALL be treated as absent
2. THE parser SHALL be a total function: no allocation, no raising, no panic, single pass over ≤ 55 bytes

### Requirement T3: tracestate

**User Story:** As an operator, I want bounded raw `tracestate` passthrough, so that vendor context survives without parsing cost or header-abuse exposure.

**Source:** R5 §3.2 Requirement T3.

#### Acceptance Criteria

1. THE framework SHALL preserve a bounded (≤ 512-byte) raw `tracestate` value for pass-through; parsing vendor keys is out of scope for V1
2. WHEN the `tracestate` value exceeds the bound, THE framework SHALL treat it as absent (R5 R-13)

### Requirement T4: Root Trace Generation

**User Story:** As an operator, I want unique root trace ids generated without per-request syscalls, so that traces work at C10M scale with no entropy bottleneck.

**Source:** R5 §3.2 Requirement T4.

#### Acceptance Criteria

1. WHEN no valid traceparent exists, THE framework SHALL generate a 128-bit trace id from per-core CSPRNG state seeded from OS entropy at boot, without per-request syscalls or allocations
2. THE generated trace id SHALL satisfy W3C global-uniqueness expectations (≥ 96 random bits) and SHALL NOT be all zeros

### Requirement T5: Span Records

**User Story:** As a framework developer, I want fixed-size arena-owned span records, so that span creation never allocates on the request thread.

**Source:** R5 §3.2 Requirement T5.

#### Acceptance Criteria

1. THE Span_Record SHALL be a fixed-size struct owned by the request arena: callsite span-name id (comptime table), trace/span/parent ids, start/end from the monotonic request timer, status enum, head-sampling decision
2. THE span lifecycle SHALL NOT allocate: creation writes into the arena; completion copies fixed bytes into the per-core Span_Ring (INV-T3)

### Requirement T6: Head Sampling

**User Story:** As an operator, I want deterministic head sampling on trace-id bits, so that sampling decisions are consistent across services and stable across repeats.

**Source:** R5 §3.2 Requirement T6.

#### Acceptance Criteria

1. THE framework SHALL decide sampling deterministically at trace start: `sampled = (trace_id low bits mod 10000) < rate_basis_points`, with the decision stored in flags and propagated
2. THE same trace id SHALL receive the same decision in every service using this rule (cross-service consistency property P-T5)
3. WHEN sampling is disabled (rate=10000), all traces SHALL be recorded
4. WHEN propagating outbound trace context or receiving inbound `Upstream-Sample-Rate` metadata, THE framework SHALL preserve upstream sampling rate provenance so downstream services and wide-event aggregators reconstruct consistent cross-service totals (Majors et al., Ch. 17)

### Requirement T7: Span Export

**User Story:** As an operator, I want sampled spans exported as NDJSON log events in V1, with a trigger-gated OTLP path in V2, so that correlation works today and OpenTelemetry backends remain reachable later.

**Source:** R5 §3.2 Requirement T7; DR-28 deferral with trigger.

#### Acceptance Criteria

1. V1: THE Span_Ring SHALL deliver sampled span records to the Flusher, which SHALL render them as NDJSON log events through the existing sink pipeline with fields `trace_id`, `span_id`, `parent_span_id`, `name`, `duration_ms`, `status`
2. V2 (explicit later slice): an OTLP/protobuf exporter in the Flusher thread with batching and drop-on-full queue semantics; when the export queue is full, THE exporter SHALL drop and increment a dropped-spans counter (collector exporterhelper semantics)
3. THE span export path SHALL NOT allocate on the request thread
4. THE OTLP exporter SHALL NOT be adopted until the R5 E7 gate passes: ≤ 1 allocation per span at the Flusher (never on request threads) (DR-28 trigger)

### Requirement T8: Correlation

**User Story:** As an operator, I want trace ids attached to every request-path log line automatically, so that logs and traces correlate without developer effort.

**Source:** R5 §3.2 Requirement T8; R5 §3.1.2 Req 28.2.

#### Acceptance Criteria

1. WHEN trace context exists in the request context, THE Logger SHALL attach `trace_id` and `span_id` to every request-path log line (single source of truth: the request context)
2. THE access-log record SHALL include `request_id`; WHEN no external request id was supplied, `request_id` SHALL equal the trace id hex

3. Attach a stable operation ID from the same build table used by inspect. Use a bounded unmatched sentinel before routing. Never use raw paths, trace IDs, failure messages or input values as metric dimensions.
4. Count exactly one terminal outcome per operation (success, expected failure, defect or interruption). Record late completion, saturation and exporter drops separately. Preserve emitted bytes across immediate arena reuse and test that no late callback changes the earlier outcome.

### Requirement T9: Tail Sampling Boundary

**User Story:** As an operator, I want cross-service distributed tail sampling delegated to external collectors, so that sweet never buffers whole multi-service traces in memory under load.

**Source:** R5 §3.2 Requirement T9 (out-of-process constraint is permanent); harmonized with Component W local single-hop exit promotion (W3).

#### Acceptance Criteria

1. Cross-service distributed tail sampling SHALL be out of scope in-process (it requires all spans of a trace on one collector instance and buffers whole traces in memory) and SHALL be delegated to an external collector in V2 deployments
2. Local single-hop tail-biased exit promotion on a request's already-live `WideEventSlot` (Requirement W3) SHALL NOT buffer additional spans or cross-request trace state and SHALL remain strictly bounded by per-core `SlotPool[WideEventSlot]` capacity

### Requirement T10: Subscriber-Gated Heavy Tracing and Loopback Suppression

**User Story:** As a framework developer, I want heavy tracing tiers to cost zero unless a subscriber consumes them, and loopback/admin calls to emit no client spans, so that always-on instrumentation stays free and trace streams stay clean.

**Source:** R8b F-L6 / §4 principle 6 (subscriber-gated refinement — mandatory with N2 per R10 §3.0); R8a §3.6.4 (internal-call span suppression).

#### Acceptance Criteria

1. Heavy tracing tiers (attribute enrichment and exporter batching beyond the ring) SHALL skip construction without subscribers. A subscriber alone never authorizes payload capture. Redact before copying to a slot (R8b F-L6)
2. THE per-core Span_Ring SHALL remain the always-on tier; subscriber-gated tiers SHALL layer on top of it, not replace it (R8b §4 principle 6)
3. THE framework SHALL NOT emit client spans for loopback or admin-socket calls (R8a §3.6.4; Platformatic's `.plt.local` skip precedent)
4. WHEN no subscriber is attached to a gated tier, attaching and detaching SHALL be possible at runtime without allocation on the request path

### Requirement T11: NDJSON Stream Schema Versioning

**User Story:** As an adopter running an ingest pipeline over sweet's NDJSON output (e.g., an OpenTelemetry Collector receiver), I want every NDJSON record to carry a schema version and format evolution to be additive-only with deprecation windows, so that my ingest pipeline survives sweet upgrades without silent breakage.

**Source:** stress-test D4 / owner-ratified 2026-11-28. Rationale: the NDJSON stream is a **public interface** for adopters' ingest pipelines — the reference external user ingests via OpenTelemetry Collector-standard tooling, and V1 has no OTLP export (T7.2 deferral, DR-28), so the NDJSON records (log events AND sampled span exports, T7.1) are the only machine-readable telemetry contract in V1. Wire-format discipline follows the Release & Compatibility policy (constitution, Release & Compatibility principle; stress-test D6).

#### Acceptance Criteria

1. EVERY NDJSON record emitted through the logging pipeline — log events, sampled span exports (T7.1), AND canonical wide events (W1) — SHALL carry a `schema_version` field whose value identifies the wire format version of that record
2. WHEN the NDJSON record format evolves within a schema version, THE change SHALL be additive-only: new fields MAY be added; existing fields SHALL NOT be renamed, repurposed, or removed
3. WHEN a field is deprecated, THE framework SHALL continue emitting it unchanged for a documented deprecation window (minimum one minor release cycle) before removal; removal of a previously emitted field SHALL require a `schema_version` bump
4. WHEN the NDJSON wire format changes (including `schema_version` increments and deprecation announcements), THE change SHALL be release-noted per the Release & Compatibility policy: per-release changelog entry, migration notes, and upgrade guide
5. THE `schema_version` field SHALL be the first field considered by the serializer when rendering a record, so ingest pipelines can dispatch on it before interpreting the rest of the payload

### Requirement T12: Identity and latency across handoffs

1. Keep the route's build-table `op_id` distinct from the logical effect's scoped `operation_id` and a fresh `attempt_id` per execution, hedge, retry and redelivery. Preserve the effect identity through durable handoff. Derive distinct linked identities for distinct effects of one event. An attempt count cannot identify parallel executions.
2. Propagated trace fields supply correlation only. Reestablish authority, tenant, idempotency scope, cancellation and deadlines at each trust boundary. Emit safe opaque identifiers in access-controlled records only, never raw keys or metric labels. Apply TEN-07 and AUTH-15 to security events even when ordinary traces are sampled out.
3. In the same W1 slot capture applicable identities, build fingerprint, operation schema version and cache namespace at acceptance and compare them at completion. Keep the T11 record format version separate. An unmatched request or a rejection before effect creation has no effect identity. Use explicit absence. Record the final attempt and bounded counts in the request slot, with individual attempt IDs on their spans or durable execution records. Flag inconsistent transitions. Separate `admission_queue_us` from pool acquisition, service and attributed `offcpu_wait_us`. Track `span_completeness` and a missing-stage mask. Missing observations cannot be recorded as zero. Account for field bytes in the existing slot budget before enabling a projection.

### Requirement W1: Canonical Arbitrarily-Wide Structured Request Events (`WideEvent`)

**User Story:** As an engineer or coding agent debugging a production anomaly, I want one rich, canonical structured event emitted per completed request instead of scattered log lines, so that all request, transport, auth, database, cache, memory, and outcome context is correlated in a single zero-alloc record.

**Source:** Majors, Fong-Jones & Miranda (*Observability Engineering*, Ch. 5–7); [request-lifecycle-perf.md](../sweet-api-framework/request-lifecycle-perf.md) Stage 10; Constitution Principles II, V, XIV.

#### Acceptance Criteria

1. AT request edge, THE framework SHALL initialize ONE bounded `WideEventSlot` drawn from a core-local fixed `SlotPool[WideEventSlot]` (configurable `wide_event_max_bytes`, default 2 KiB or 4 KiB `[design]`) and attach its handle to `RequestContext.wide_event` with zero heap allocations (`INV-W1`)
2. EVERY pipeline stage SHALL append structured key-value context into that single `WideEventSlot` in place, covering at minimum: `schema_version`, `event_kind` (`"wide"`), `transport` (`h1|h2|h3|ws|sse`), `op_id` (from `CanonicalOpIR`, or bounded unmatched sentinel before routing), `build_fingerprint`, `code_digest`, `trace_id`, `span_id`, `parent_span_id`, `core_id`, `conn_slot`, `stream_id`, auth `principal_id` and `tenant_id` (redacted per `CanonicalOpIR` `@secret` bitmap), `park_count`, `db_query_count`, `db_total_us`, `pool_wait_us`, `cache_hit`, `retry_count`, `bytes_in`, `bytes_out`, `arena_peak_bytes`, `outcome_exit` (`Ok|Fail|Abort`), `error_tag`, `http_status`, `total_duration_us`, `sli_eligible`, `sli_good`, `sample_rate`, and bounded custom app-attached context fields
3. WHEN a request parks on async I/O (`PendingSlot`, Law L6), THE `WideEventSlot` handle SHALL travel inside `PendingSlot` rather than `RequestArena`, so `RequestArena` resets immediately before parking while the wide event survives across parks and increments `park_count` (`INV-W2`)
4. AT request completion (on the single shared completion path covering `Ok`, `Fail`, and `Abort`, BEFORE `RequestArena` reset per `sweet-memory` `INV-M2`/`INV-M7`), THE framework SHALL evaluate the exit sampling gate (W3) and, if kept, flush ONE canonical NDJSON wide event into the core's SPSC ring (`INV-LOG-1..10`), copying all dynamic bytes into the ring slot and never borrowing `RequestArena` pointers (`INV-W2`)
5. WHEN custom fields exceed `wide_event_max_bytes`, THE `WideEventSlot` SHALL truncate deterministically (marking `wide_event_truncated: true` and incrementing `sweet_wide_events_truncated_total`) without heap allocation, panic, or request failure
6. WHEN the core SPSC ring is full, THE flush path SHALL drop the wide event, increment `sweet_wide_events_dropped_total`, release the `WideEventSlot`, and NEVER block or raise on the request thread (`INV-W5`)

### Requirement W2: Reconciling High-Cardinality Debugging vs. `CardinalityGuard`

**User Story:** As a platform operator and developer, I want an explicit architectural boundary between low-cardinality Prometheus metrics and high-cardinality wide events, so that dashboards stay bounded while unknown-unknown production bugs remain debuggable without pre-declared labels.

**Source:** Majors et al. (*Observability Engineering*, Ch. 2, 5, 8); R5 §3.2 M8; [operation-ir.md](../sweet-api-framework/operation-ir.md) §3.2–3.3.

#### Acceptance Criteria

1. THE Prometheus / `CoreMetrics` subsystem SHALL remain strictly low-cardinality and comptime-bounded via `CardinalityGuard` (M8: default 512 series cap per metric; no `user_id`, `tenant_id`, raw paths, `request_id`, or `trace_id` labels)
2. THE canonical `WideEvent` subsystem SHALL explicitly support **high-cardinality, high-dimensionality** fields (`user_id`, `tenant_id`, `request_id`, `sql_plan_hash`, `peer_asn`, `build_sha`, `stream_id`, `feature_flags`, custom business keys) so engineers and coding agents can slice arbitrary combinations to diagnose unknown-unknowns without pre-declaring metric labels or dashboards
3. HIGH-CARDINALITY wide-event fields SHALL be bounded per event by `wide_event_max_bytes` and governed by `CanonicalOpIR` `@secret` redaction bitmaps before ring copy (`INV-W3`), NEVER by series-cardinality caps
4. NO field marked `@secret` in `CanonicalOpIR` (`SchemaNode` or `OperationSpec`) SHALL ever be written unredacted into a `WideEventSlot` or copied into an SPSC ring slot, regardless of subscriber attachment (`INV-W3`, harmonizing with T10.1)

### Requirement W3: Zero-Alloc Consistent Dynamic Tail-Biased Target-Rate Sampling

**User Story:** As an operator running high-throughput services, I want 100% of errors, aborts, and slow outliers preserved while baseline traffic is dynamically target-rate sampled per endpoint with exact weighting, so that telemetry cost stays bounded without losing rare failures or distorting aggregates.

**Source:** Majors et al. (*Observability Engineering*, Ch. 17); R5 §3.2 T6 & T9.

#### Acceptance Criteria

1. THE framework SHALL preserve deterministic head-based consistent sampling on `trace_id` low bits (T6) and propagate `Upstream-Sample-Rate` across hops so child spans remain consistent across services
2. AT `WideEvent` exit (zero extra RAM, zero cross-request buffering), THE framework SHALL apply local single-hop tail-biased promotion with `sample_rate = 1` (100% kept) whenever ANY of the following hold:
   - `http_status >= 500`
   - `outcome_exit == Abort`
   - `error_tag` indicates `Fail(Defect)` or reactor stall
   - `total_duration_us > op_slow_threshold_us` (derived from `OperationSpec` p99 SLO threshold or global `wide_events.slow_threshold_ms` default)
3. FOR non-promoted baseline traffic (`2xx` and fast `4xx`), THE framework SHALL apply per-key target-rate dynamic sampling keyed on `(op_id, status_class)` using a core-local sliding-window request counter (plain integer arithmetic, zero locks, zero heap allocations) so high-volume endpoints (e.g., healthchecks) sample down (e.g., `1:1000`) while low-volume endpoints remain at `1:1`
4. EVERY emitted `WideEvent` SHALL stamp the exact integer `sample_rate` (`>= 1`) under which it was kept (`1` for tail-promoted anomalies; the active integer dynamic rate for baseline traffic), enabling downstream queries and `sweet analyze` to reconstruct unbiased totals, error rates, and latency distributions (`INV-W4`)
5. WHEN `Upstream-Sample-Rate` is present on an inbound head-sampled request and no local tail promotion overrides it, THE stamped `sample_rate` SHALL reflect the consistent effective rate without double-counting

### Requirement W4: Offline Core Analysis Loop & Dimension-Diffing (`sweet analyze`)

**User Story:** As a developer or coding agent investigating a tail-latency spike or error burst, I want an offline pure-Mojo CLI analyzer that ranks every wide-event dimension by divergence between baseline and anomaly cohorts, so that root-cause dimensions surface automatically without runtime worker overhead.

**Source:** Majors et al. (*Observability Engineering*, Ch. 8 "BubbleUp"); Constitution Principles VII (pure Mojo) & XIV (AX).

#### Acceptance Criteria

1. THE framework SHALL ship an offline pure-Mojo CLI command `sweet analyze <wide-events.ndjson> --baseline "<expr>" --anomaly "<expr>"` that operates strictly on recorded NDJSON wide-event streams with zero runtime cost on worker cores
2. THE analyzer SHALL compute BubbleUp-style ranked dimension divergence across ALL keys present in the wide events (categorical distribution divergence such as Total Variation Distance / Jensen-Shannon divergence; numeric quantile/range shift), weighting every event by its stamped `sample_rate` (`INV-W4`)
3. THE analyzer SHALL emit deterministic, machine-readable JSON (and an optional human-readable summary table) listing for each ranked dimension: key name, divergence score, baseline top values/distribution, anomaly top values/distribution, cohort weighted event counts, and `schema_version` compatibility diagnostics
4. `sweet analyze` SHALL remain completely inert (no network I/O, no server boot, no database access) per Constitution Principle XIV and SHALL reject malformed or unsupported `schema_version` records explicitly

### Requirement W5: Event-Driven SLO Classification & Burn-Rate Support

**User Story:** As an SRE or service owner, I want every wide event to carry deterministic SLI eligibility and goodness flags derived from `OperationSpec` SLO budgets, so that error budgets and burn rates are computed directly from request events rather than coarse time-bucketed metrics.

**Source:** Majors et al. (*Observability Engineering*, Ch. 12–13); [operation-ir.md](../sweet-api-framework/operation-ir.md) §3.3.

#### Acceptance Criteria

1. `OperationSpec` in `CanonicalOpIR` MAY declare an SLO budget (`slo_latency_us`, `slo_eligible_statuses` / `slo_good_statuses`, `slo_target` e.g. `0.999`); when omitted, declared defaults apply (explicit knob per Constitution Principle VI)
2. AT `WideEvent` completion, THE framework SHALL deterministically compute and stamp `sli_eligible: Bool` and `sli_good: Bool` directly from the operation's `CanonicalOpIR` SLO budget, `http_status`, `outcome_exit`, and `total_duration_us` with zero heap allocations
3. `sweet analyze` (and external NDJSON consumers) SHALL be able to compute exact event-based SLI ratios and multi-window burn rates directly from emitted wide events by weighting each event by `sample_rate`: `good_events = Σ(sample_rate where sli_eligible && sli_good)` and `eligible_events = Σ(sample_rate where sli_eligible)`

### Requirement W6: Observability-Driven Development (ODD) & Wide-Event Verification

**User Story:** As a framework developer and service author, I want wide-event instrumentation, `@secret` redaction, sampling weighting, and SLI classification verified in automated tests and CI gates, so that observability stays coupled to feature correctness rather than bolted on after an incident.

**Source:** Majors et al. (*Observability Engineering*, Ch. 14); Constitution Principles XI, XIV.

#### Acceptance Criteria

1. THE test harness SHALL support in-memory wide-event capture on the single completion path so unit and integration tests can assert emitted `WideEvent` keys, `sli_eligible`/`sli_good` classification, `outcome_exit`, and `sample_rate` for any operation without starting external collectors
2. THE property test suite SHALL verify `INV-W1..W5` (zero heap allocations, no `RequestArena` pointer escapes across immediate arena reuse or `PendingSlot` park, `@secret` redaction before ring copy, exact `sample_rate` stamping and 100% anomaly promotion, non-blocking drop-and-count on ring saturation)
3. THE CI allocation-counting regression gate (M10.3) SHALL run with `WideEvent` assembly and dynamic tail-biased sampling enabled on the reference workload and verify **0 heap allocations** on the hot path

## Operational Use Cases (Cockburn Format)

### Use Case UC-OBS-1: Diagnosing an Unknown-Unknown p99.9 Regression via `WideEvent` + `sweet analyze`

- **Primary Actor:** On-call engineer or coding agent (AX workflow).
- **Goal in Context:** Isolate the root-cause dimension(s) behind an unexpected p99.9 latency regression on `orders.create` without having pre-declared Prometheus labels for the culprit attribute.
- **Preconditions:** Service runs with Component W enabled (W1–W5); NDJSON wide events are drained to local file or collector sink; `orders.create` declares `slo_latency_us = 50000` (`50 ms`) in `CanonicalOpIR`.
- **Minimal Guarantees:** Production worker cores pay zero extra heap allocations and zero locks; `@secret` fields remain redacted in all captured events; baseline traffic stays rate-bounded while 100% of `> 50 ms` outliers are retained with `sample_rate = 1`.
- **Main Success Scenario:**
  1. Prometheus alert fires on `sweet_http_request_duration_seconds` p99.9 breach or event-driven SLO burn rate.
  2. Actor selects the recent NDJSON wide-event slice and runs `sweet analyze events.ndjson --baseline "op_id=orders.create AND sli_good=true" --anomaly "op_id=orders.create AND total_duration_us>50000" --json`.
  3. `sweet analyze` weights every record by `sample_rate`, diffs distributions across all wide-event keys (`tenant_id`, `build_fingerprint`, `core_id`, `park_count`, `db_query_count`, `db_total_us`, `pool_wait_us`, `sql_plan_hash`, `feature_flags`, etc.), and returns ranked divergence scores.
  4. Top-ranked dimensions immediately reveal e.g. `tenant_id="acme-corp"` (94% of anomaly cohort vs 0.4% of baseline) paired with `pool_wait_us > 42000` and `db_query_count = 14`.
  5. Actor correlates the exact `trace_id` and `code_digest` from the anomaly cohort to fix the query/pool contention and adds an ODD regression assertion (W6.1) covering `db_query_count` and `sli_good`.
- **Extensions:**
  - *2a. Ring saturation occurred during the incident:* `sweet analyze` flags `sweet_wide_events_dropped_total` metadata / gap notice; because anomalies were promoted at `sample_rate = 1` and baseline traffic was dynamically throttled, anomaly visibility degrades gracefully rather than vanishing.
  - *3a. Malformed or mixed `schema_version` lines exist in the input file:* `sweet analyze` reports explicit `schema_version` diagnostics and skips malformed lines without crashing.
  - *4a. Anomaly is an unmapped `5xx` / `Abort(Defect)`:* Actor filters `--anomaly "outcome_exit=Abort OR http_status>=500"`, inspecting `error_tag` and `build_fingerprint` (sanitized on wire per RFC 9457, full diagnostic in wide event).

### Use Case UC-OBS-2: Operating Under Wide-Event / Span Ring Saturation Without Hot-Path Stalls

- **Primary Actor:** Worker core reactor loop (under sustained traffic burst or slow sink backpressure).
- **Goal in Context:** Complete HTTP/H2/H3/WS/SSE requests within latency and memory budgets even when the Flusher core or downstream log sink falls behind.
- **Preconditions:** Worker core has fixed-capacity `SlotPool[WideEventSlot]` and bounded SPSC `WideEvent_Ring` / `Span_Ring` (`INV-M8`).
- **Minimal Guarantees:** Request processing never blocks, never allocates from the global heap, never leaks a `WideEventSlot` or `RequestArena` block, and always records accurate drop counts in `CoreMetrics`.
- **Main Success Scenario:**
  1. Downstream sink stalls (e.g., slow disk or full pipe), causing the Flusher core to stop draining the per-core SPSC ring.
  2. Worker core completes a request on the single shared completion path, evaluates the exit sampling gate (W3), and attempts a non-blocking SPSC push into the ring.
  3. Ring reports full; worker core does NOT spin or wait — it increments `sweet_wide_events_dropped_total` (plain core-local add, 1–2 ns `[est.]`), releases the `WideEventSlot` back to `SlotPool[WideEventSlot]`, and proceeds to reset `RequestArena` (`INV-M2`, `INV-M7`).
  4. Admin `/metrics` scrape surfaces the rising `sweet_wide_events_dropped_total` and `sweet_log_queue_depth` gauges immediately for operator alerting (M9).
  5. When the sink recovers, the Flusher drains the ring and normal wide-event emission resumes automatically with zero restart or state corruption.
- **Extensions:**
  - *1a. `SlotPool[WideEventSlot]` is exhausted at request edge (concurrent parked requests exceed pool cap):* Worker sets `RequestContext.wide_event` to a null/sentinel handle, increments `sweet_wide_events_dropped_total`, and serves the request normally without blocking or allocating.
  - *2a. Request aborts via peer disconnect or deadline timeout:* Shared completion path runs identical release-and-drop logic; zero slot leaks (`INV-M7`, `INV-W5`).

## Non-Functional Requirements

### Performance

1. THE metric record path SHALL complete a counter add in 1–2 ns `[est., core-private; R5 §3.2 Component M]`
2. THE traceparent parse SHALL complete in 20–40 ns `[est., R5 E7]` with zero allocations on any input (INV-T2)
3. THE scrape render SHALL complete in < 1 ms for 10k series `[est., R5 E6]`; full scrape < 5 ms at target registry size
4. THE subscriber-gated tier cost SHALL be zero when no subscriber is attached `[design, R8b F-L6]`
5. THE `WideEventSlot` field append path SHALL execute in < 15 ns per fixed-field write `[est.]` with **0 heap allocations** `[design]` (`INV-W1`)
6. THE dynamic tail-biased exit sampler SHALL execute in < 25 ns `[est.]` using core-local plain integer sliding-window counters with zero locks and **0 heap allocations** `[design]`

### Reliability

1. THE seqlock snapshot SHALL never block the hot path longer than the bounded retry budget; skipped cores SHALL be counted (P-OBS-M4)
2. THE metrics/tracing/wide-event subsystems SHALL degrade by dropping-and-counting, never by blocking or raising into the request path (`INV-T5`, `INV-W5`)

### Security

1. THE /metrics endpoint SHALL live on the admin plane (network segregation assumed; TLS is a non-goal in V1)
2. Metric labels SHALL never carry user-controlled raw values (M8.3)
3. `WideEvent` fields marked `@secret` in `CanonicalOpIR` SHALL be redacted before ring copy (`INV-W3`); arbitrary custom keys SHALL be bounded by `wide_event_max_bytes` to prevent memory or log-flood amplification

### Compatibility

1. THE implementation SHALL compile with Mojo 1.3.0 stable under the current pin (Principle I, stable channel per DR-01), subject to the S1 stability hold (`mojo-stability.md`)
2. THE exposition format SHALL be Prometheus text (OpenMetrics-compatible), parseable by standard tooling
3. THE trace context SHALL conform to W3C Trace Context (traceparent) including the Level 2 validation rules
4. THE `WideEvent` NDJSON wire format SHALL obey T11 (`schema_version` first, additive-only evolution, deprecation windows)

### Maintainability

1. THE registry series-count CI test (M10.4) SHALL run on every registry change
2. The profiling surface (design.md Component P) SHALL be dev/CI-first; production use of the sampling tier is governed by its documented overhead budget (A8b-9.3)
3. Wide-event schemas and SLI budgets SHALL derive solely from `CanonicalOpIR` (Law L2, zero shadow manifests)

## Evidence & Traceability

- **Primary source:** `docs/research/05-observability.md` §3.2 (full metrics + tracing spec draft: M1–M10, T1–T9, Component M/T, ownership table, INV-M1..M4, INV-T1..T5, P-M1..P-M4, P-T1..P-T5, non-goals); §3.1 (logger invariants INV-L1..L6 — normative for the ring machinery this spec reuses; logger amendments live in the enhancement spec, not here).
- **Refinements merged (mandatory with N2 per R10 §3.0):** R8a §3.6.1–.5 → M4.3, M8.4, M11, T10.3; R8b F-L6 / §4 principle 6 → T10.1–T10.2; R8b A8b-9 → design.md Component P (Profiling); M10.3–M10.4 (DR-22).
- **Synthesis decisions:** DR-09 (new spec; Req 24 becomes pointer — the pointer edit itself is MERGE-B), DR-22 (profiling surface), DR-23 (benchmark methodology gates referenced by M10), DR-28 (OTLP V2 + trigger; tail sampling out-of-process).
- **Cross-references:** observability risk R-08 (cardinality) is R10 §7 risk 11 with M8 as mitigation; shutdown flush behavior (rings drained within the `flush` budget) is owned by the sweet-lifecycle spec; `CanonicalOpIR` (`operation-ir.md` §3.2–3.3) supplies `op_id`, `@secret` redaction bitmaps, `build_fingerprint`, `code_digest`, and SLO budgets; `request-lifecycle-perf.md` Stage 7 & Stage 10 govern `PendingSlot` park survival and wide-event exit emission.
- **Amended (2026-11-28):** stress-test D4 / owner-ratified 2026-11-28 — added Requirement T11 (NDJSON stream schema versioning: `schema_version` on every log and sampled-span record; additive-only evolution with deprecation windows; release-noted wire-format changes per the Release & Compatibility policy, stress-test D6).
- **Amended (2026-12-13):** Integrated *Observability Engineering* (Charity Majors, Liz Fong-Jones & George Miranda — Ch. 2, 5–8, 12–14, 17) as Component W (`W1–W6`, `INV-W1..W5`, `UC-OBS-1`, `UC-OBS-2`), preserving 100% of existing `M1–M11`, `T1–T11`, `Component P`, `INV-M1..M4`, `INV-T1..T5`, `INV-L1..L6`, and `CardinalityGuard` contracts under Constitution and S1 hold.

## Optional application experiment telemetry

> **Finalized · 2026-12-19 · Decision 10.** Applications own rollout policy,
> experiment design and statistical decisions. Sweet supplies deterministic
> evaluation, stable assignment and distinct exposure telemetry.
>
> The [telemetry cases](#optional-experiment-telemetry-decision-10) still
> need a trace with one assignment and no exposure, followed by an exposed
> subject whose duplicate exposure leaves the treatment count unchanged.

When emitting experiment records, declare the owner, hash version, flag identity, subject-key
definition, stale bound, fallback and audited kill-switch propagation bound.
Bucket deterministically across restarts from the versioned flag and scoped subject.
Changing the subject definition requires a new flag identity. Record a bounded reason
(targeting, bucket, default, missing configuration or fail-safe) without raw subjects.

Record assignment and actual exposure separately, linked by a stable allocation ID.
Deduplicate retransmissions per event kind and occurrence. Require exposures for
treatment analysis and apply the predeclared sample-ratio check to eligible
assignments first. Missing or skewed samples withhold the verdict. A duplicate exposure
cannot increase the treatment count. Removal of an expired flag must preserve behavior.
These conventions require no framework-owned experiment service.

## Architectural review

### Effect correlation (T11, T12.1–T12.3, M8)

- **Identity** — A scoped operation ID survives retries. Each attempt gets a fresh ID. The route ID belongs to the build.
- **Authority** — Reestablish tenant, authority, cancellation and deadlines at each trust boundary. Trace fields confer no permission.
- **Ownership** — The request slot holds bounded summaries. Spans or durable records retain individual attempt IDs.
- **Lifetime** — Copy correlation into owned handoff records before request retirement. Late attempts cannot mutate a completed request slot.
- **Evidence (hypothetical counterexample)** — Two concurrent hedges share one attempt ID and their durations cannot be separated.

### Wide events (W1–W3, T10)

- **Identity** — One request slot accumulates fields through the final sampling decision.
- **Authority** — Apply redaction before capture, check subscriber interest for heavy tracing and decide tail promotion at exit.
- **Ownership** — The worker owns the slot and publishes retained bytes into its ring for the flusher.
- **Lifetime** — Release the slot after copy or counted drop. Keep published ring bytes until consumption, including during a sink stall.
- **Evidence (hypothetical counterexample)** — When the ring fills, dropped events leave slots occupied and subsequent requests exhaust the pool.

### Optional experiment telemetry (Decision 10)

- **Identity** — A versioned flag and scoped subject determine a stable assignment. Distinguish assignment from exposure even when both share an allocation ID.
- **Authority** — Applications control targeting, kill switches and statistical decisions. Check the active flag version and propagation bound when recording the reason for a decision.
- **Ownership** — The application defines the population. Telemetry owns bounded records and deduplicates by kind and occurrence without recording raw subjects.
- **Lifetime** — Expiry ends eligibility for new allocations. Preserve fallback behavior on removal and keep old observations tied to their original population.
- **Evidence (hypothetical)** — Assign a visitor who leaves before exposure. Counting the visitor as treated, or counting a retransmitted exposure twice, would bias the result.
