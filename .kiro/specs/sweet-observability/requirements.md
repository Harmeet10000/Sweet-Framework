# Requirements Document: Sweet Observability

## Introduction

This document specifies the metrics and tracing requirements for the sweet framework: a compile-time metric registry with per-core metric cells merged at scrape, the CardinalityGuard against label explosion, the admin `/metrics` endpoint in Prometheus text format, W3C Trace Context parsing with zero allocation, deterministic head sampling, arena-owned span records, per-core span rings, and NDJSON V1 span export through the logging pipeline. The binding constraint is inherited from the research program: **observability must never break the zero-alloc hot path** (R5 preamble).

The spec supersedes master-spec Req 24's eight bullets (Req 24 becomes a pointer at the amendment pass, mirroring the pointer pattern; R10 §3.3 OBS-1) and integrates three refinements ratified in the synthesis: R8a §3.6 observability configuration rules (sampler enum fail-loud, noise filters, instance identity at scrape-merge, boot-time-only label changes), R8b F-L6 subscriber-gated heavy tracing, and R8b A8b-9 dev-mode profiling surface (design.md, Component P). OTLP export and in-process tail sampling are explicit non-goals with triggers (R5 §3.2 non-goals; DR-28).

**Source precedence:** house-format encoding of `docs/research/05-observability.md` §3.2 (R5), approved for merge by R10 §3.0 item N2 / decision DR-09. Source IDs (M1–M10, T1–T9, INV-M1..M4, INV-T1..T5, P-M1..P-M4, P-T1..P-T5) are preserved verbatim and are the canonical reference used across the synthesis and sibling specs.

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
3. THE merged counter series SHALL equal the total events recorded within one scrape interval (property P-M1)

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

1. THE framework SHALL expose its own health metrics: log dropped totals, log queue depth, sink error totals, oversized-datagram drops, span-ring drops, metric scrape counts, label rejections, registry size (series count)

### Requirement M10: Performance and Correctness Tests

**User Story:** As a framework developer, I want committed benchmarks and property tests for the metrics paths, so that the zero-alloc and merge-correctness contracts are continuously verified.

**Source:** R5 §3.2 Requirement M10; R8b A8b-8/A8b-9 refinements (DR-22, DR-23).

#### Acceptance Criteria

1. THE committed benchmarks SHALL measure: counter increment ns, histogram record ns, gauge read ns at scrape, exposition bytes and render time for the full registry
2. THE property tests SHALL verify P-M1 (sum of per-core counters equals recorded events), P-M2 (histogram bucket counts sum to `_count`), and P-M3 (0 heap allocations in record paths, measured)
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

**User Story:** As an operator, I want tail sampling delegated to external collectors, so that sweet never buffers whole traces in memory under load.

**Source:** R5 §3.2 Requirement T9 (out-of-process constraint is permanent).

#### Acceptance Criteria

1. Tail sampling SHALL be out of scope in-process (it requires all spans of a trace on one collector instance and buffers whole traces in memory) and SHALL be delegated to an external collector in V2 deployments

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

1. EVERY NDJSON record emitted through the logging pipeline — log events AND sampled span exports (T7.1) — SHALL carry a `schema_version` field whose value identifies the wire format version of that record
2. WHEN the NDJSON record format evolves within a schema version, THE change SHALL be additive-only: new fields MAY be added; existing fields SHALL NOT be renamed, repurposed, or removed
3. WHEN a field is deprecated, THE framework SHALL continue emitting it unchanged for a documented deprecation window (minimum one minor release cycle) before removal; removal of a previously emitted field SHALL require a `schema_version` bump
4. WHEN the NDJSON wire format changes (including `schema_version` increments and deprecation announcements), THE change SHALL be release-noted per the Release & Compatibility policy: per-release changelog entry, migration notes, and upgrade guide
5. THE `schema_version` field SHALL be the first field considered by the serializer when rendering a record, so ingest pipelines can dispatch on it before interpreting the rest of the payload

## Non-Functional Requirements

### Performance

1. THE metric record path SHALL complete a counter add in 1–2 ns [est., core-private; R5 §3.2 Component M]
2. THE traceparent parse SHALL complete in 20–40 ns [est., R5 E7] with zero allocations on any input (INV-T2)
3. THE scrape render SHALL complete in < 1 ms for 10k series [est., R5 E6]; full scrape < 5 ms at target registry size
4. THE subscriber-gated tier cost SHALL be zero when no subscriber is attached [design, R8b F-L6]

### Reliability

1. THE seqlock snapshot SHALL never block the hot path longer than the bounded retry budget; skipped cores SHALL be counted (P-M4)
2. THE metrics/tracing subsystems SHALL degrade by dropping-and-counting, never by blocking or raising into the request path (INV-T5)

### Security

1. THE /metrics endpoint SHALL live on the admin plane (network segregation assumed; TLS is a non-goal in V1)
2. Metric labels SHALL never carry user-controlled raw values (M8.3)

### Compatibility

1. THE implementation SHALL compile with Mojo 1.2.0 stable under the ratified pin (constitution Principle I; DR-01)
2. THE exposition format SHALL be Prometheus text (OpenMetrics-compatible), parseable by standard tooling
3. THE trace context SHALL conform to W3C Trace Context (traceparent) including the Level 2 validation rules

### Maintainability

1. THE registry series-count CI test (M10.4) SHALL run on every registry change
2. The profiling surface (design.md Component P) SHALL be dev/CI-first; production use of the sampling tier is governed by its documented overhead budget (A8b-9.3)

## Evidence & Traceability

- **Primary source:** `docs/research/05-observability.md` §3.2 (full metrics + tracing spec draft: M1–M10, T1–T9, Component M/T, ownership table, INV-M1..M4, INV-T1..T5, P-M1..P-M4, P-T1..P-T5, non-goals); §3.1 (logger invariants INV-L1..L6 — normative for the ring machinery this spec reuses; logger amendments live in the enhancement spec, not here).
- **Refinements merged (mandatory with N2 per R10 §3.0):** R8a §3.6.1–.5 → M4.3, M8.4, M11, T10.3; R8b F-L6 / §4 principle 6 → T10.1–T10.2; R8b A8b-9 → design.md Component P (Profiling); M10.3–M10.4 (DR-22).
- **Synthesis decisions:** DR-09 (new spec; Req 24 becomes pointer — the pointer edit itself is MERGE-B), DR-22 (profiling surface), DR-23 (benchmark methodology gates referenced by M10), DR-28 (OTLP V2 + trigger; tail sampling out-of-process).
- **Cross-references:** observability risk R-08 (cardinality) is R10 §7 risk 11 with M8 as mitigation; shutdown flush behavior (rings drained within the `flush` budget) is owned by the sweet-lifecycle spec.
- **Amended:** stress-test D4 / owner-ratified 2026-11-28 — added Requirement T11 (NDJSON stream schema versioning: `schema_version` on every log and sampled-span record; additive-only evolution with deprecation windows; release-noted wire-format changes per the Release & Compatibility policy, stress-test D6).
