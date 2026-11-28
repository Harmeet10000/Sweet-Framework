# Design Document: Sweet Observability

## Overview

### Purpose and Scope

Sweet Observability provides the framework's metrics and tracing contracts: a comptime metric registry with per-core cells merged at scrape (Seastar/ScyllaDB model), the CardinalityGuard, the admin `/metrics` exposition, zero-alloc W3C Trace Context handling, deterministic head sampling, arena-owned span records drained through per-core span rings, and NDJSON V1 export via the logging pipeline. A dev-mode profiling surface (Component P) and subscriber-gated heavy tracing (T10) layer on top without ever touching the always-on zero-alloc tier.

The design adopts the Seastar metrics model wholesale: metric cells are written only by their owning core with plain adds (no atomics, no locks), and the exporter merges per-core cells at scrape using declared aggregation. Trace propagation is explicit — the context travels in the request context (master-spec Model 1 `TraceContext` field) because a thread-per-core runtime has no ambient-context problem to solve.

### Key Design Principles

1. **Per-core cells, scrape-time merge.** Record path is a plain integer add on the owning core's cell [est. 1–2 ns]; all merging is cold-path (R5 F6)
2. **Cardinality is comptime.** Label schemas are declared at compile time; runtime selects from bounded enums; overflow is rejected and counted, never silently dropped (R5 R-08)
3. **Total parsing.** traceparent parsing allocates nothing, raises nothing, panics nothing, on any input (R5 F7)
4. **Deterministic head sampling.** One decision function on trace-id bits — consistent across services, stable across repeats (OTel probability-sampler contract)
5. **Spans ride the log pipeline.** V1 span export is NDJSON through the existing Flusher/sink machinery — log↔trace correlation by construction (R5 F7)
6. **Zero cost when off.** Subscriber-gated heavy tiers cost nothing until a consumer attaches (R8b F-L6); the always-on tier (span rings, counters) is bounded by construction
7. **Text exposition.** Prometheus text format: gzip-compressed scrapes erase the protobuf size advantage and OpenMetrics text is a regular grammar designed for cheap parsing (R5 F6)

### Target Performance Characteristics

- Counter add (core-private): **1–2 ns** [est.] vs 5–30 ns contended atomics [est.]
- Histogram record: **< 20 ns** [est.]
- traceparent parse: **20–40 ns** [est.], single pass, ≤ 55 bytes
- Cached coarse timestamp: **~2–10 ns/read** [est.] (per-tick `CLOCK_REALTIME_COARSE`; vDSO monotonic ~20 ns [measured anchor] reserved for span durations)
- Scrape render: **< 1 ms** per 10k series [est.]; full scrape **< 5 ms** at target registry size
- Allocation on record paths: **0** (exact counter as CI gate, A8b-9.4)

## Architecture

### System Architecture Diagram

```mermaid
graph TB
    subgraph "Per Core (× N)"
        MC[Core_Metrics cell<br/>counters + hist buckets + gauge slots + seqlock word]
        SR[Span_Ring<br/>SPSC fixed slots]
        TC[TraceContext<br/>in RequestContext]
        SPAN[SpanRecord<br/>arena-owned]
    end
    subgraph "Process"
        REG[MetricRegistry<br/>comptime descriptors]
        CT[Callsite/span-name tables<br/>comptime, static]
        SAMP[Head sampler<br/>trace-id low bits]
    end
    subgraph "Admin Plane"
        SCRAPE[/metrics scrape<br/>seqlock snapshot + merge + text render<br/>scrape arena/]
        UDS[Admin UDS<br/>/healthz /readyz /status /metrics]
    end
    subgraph "Flusher Core"
        FL[Flusher<br/>batch buffer per batch]
        SINKS[Sinks: stdout / file / UDP]
    end

    MC --> SCRAPE
    REG --> SCRAPE
    SCRAPE --> UDS
    TC --> SAMP
    SAMP --> SPAN
    SPAN --> SR
    CT --> SPAN
    SR --> FL
    FL --> SINKS
```

### One Request, End to End

accept → parse headers → parse traceparent (T2) or generate root (T4) → `RequestContext.trace_context` set once (INV-T1) → middleware/handlers write arena span records on span close (T5) → request end: root span record + access-log line with trace fields (T8) → per-core rings drained by Flusher → NDJSON out; `/metrics` served from the admin plane independently of the request path.

## Components and Interfaces

### Component M: Metrics

```mojo
@value
struct MetricDesc:
    # name/help/type/agg/labels — comptime table row

struct CoreMetrics:                     # one per core, cache-line padded hot words
    var counters: StaticArray[UInt64, K]
    var hist_buckets: StaticArray[UInt64, B]   # log-linear, pre-allocated
    var gauge_slots: StaticArray[UInt64, G]    # written by owner at natural points
    var seq: UInt64                            # seqlock word for scrape

struct MetricRegistry:
    var cells: StaticArray[CoreMetrics, num_cores]   # static — NOT per-core heap
```

**Record path (hot):** `counters[i] += 1` and `hist[bucket(lat)] += 1` on the owning core's cell — plain adds, no atomics, no locks [est. 1–2 ns]. Bucket index: log-linear clamp math, one multiply + clz (HdrHistogram constant-footprint guarantee).

**Scrape path (cold):** for each core: seqlock snapshot (read seq → read cells → re-read seq; bounded retries per M7.4) → merge per descriptor aggregation → render text into the scrape arena → socket write. Gauge semantics: pool/arena/queue gauges are published by owning cores at natural checkpoints into `gauge_slots` and read during snapshot — never sampled on the hot path.

**Aggregation mapping (Seastar model):** counters sum; latency histograms sum bucket-wise (`_sum` sums, `_count` sums); gauges per descriptor sum or avg; per-core RPS: sum plus optional bounded per-core series (`sweet_core`, count ≤ core count).

**Exposition names (Prometheus naming practices: base units, `_total`):** `sweet_http_requests_total`, `sweet_http_request_duration_seconds_bucket/_sum/_count`, `sweet_arena_bytes_used`, `sweet_pool_*`, `sweet_task_queue_depth`, `sweet_errors_total{error_class}`, `sweet_core_requests_total{core}`, self-metrics under `sweet_self_*`, rejections as `sweet_metrics_label_rejected_total`.

### Component T: Tracing

```mojo
@value
struct TraceContext:
    var trace_id: [16]UInt8    # W3C trace-id
    var span_id: [8]UInt8      # current span
    var flags: UInt8           # bit 0 = sampled
    # lives in the request context (explicit field); copied by value through middleware

struct SpanRecord:                   # arena-owned, fixed size (~64 B)
    var trace_id: [16]UInt8
    var span_id: [8]UInt8
    var parent_span_id: [8]UInt8
    var name_id: UInt32              # comptime span-name table
    var start_ns_rel: UInt64         # from the monotonic request timer
    var end_ns_rel: UInt64
    var status: UInt8                # ok / error enum
```

**Parse (T2):** one pass, fixed offsets (`00-` + 32 + `-` + 16 + `-` + 2 = 55 bytes); nibble-table decode into two UInt64 halves; strict W3C validation (lengths, lowercase hex, non-zero ids, version ≠ `ff`); invalid ⇒ `TraceContext.absent` — no partial adoption.

**Sampling (T6):** decision on trace-id low bits — `sampled = (low bits mod 10000) < rate_basis_points`; same algorithm everywhere ⇒ consistent cross-service decisions (OTel head-sampling contract). Rate from config (runtime), dev-profile default 10% [design default, R5 §3.2 Component T].

**Export (T7):** completed sampled spans → per-core Span_Ring (SPSC, same machinery as the log ring, 128 B slots) → Flusher renders NDJSON through the sink pipeline (V1), or OTLP batches (V2 behind the E7 gate: ≤ 1 alloc/span at the Flusher; batch + drop-on-full per collector exporterhelper semantics).

**Sampler configuration (M11):** the config sampler enum uses OTEL names; `traceidratio` maps to the trace-id-bits ratio; `parentbased_*` is rejected at boot with the documented reason (no ambient parents in sweet; R8a §5.6). Unknown names fail loudly at boot.

### Component P: Profiling (dev mode)

Source: R8b A8b-9 (merged per DR-22; appended to this design as required by R10 §3.0 N2 refinement 3).

1. **Zero-config dev profiling.** The dev profile enables allocation counting always-on; CPU and allocation sampling profiles start via CLI (`sweet profile start --type=cpu|alloc`) and a `SIGUSR2` toggle
2. **pprof output.** Profiles emit in pprof protobuf format so existing viewers render them (flame precedent)
3. **Concurrent capture.** WHEN profiling runs, CPU and allocation samples SHALL be captured concurrently with shared timestamps (flame precedent); the documented overhead budgets (CPU 1–5%, heap 5–10% [measured, @datadog/pprof]) gate whether each tier is production-safe
4. **Exact counter as CI gate.** The allocation counter (exact tier) is the CI regression gate — 0 new allocations on the reference workload; the sampling tier is the production leak-finder

### Config Schema (M11)

```text
observability:
  enabled: Bool
  application_name: String
  exporter:  { type: otlp|file, endpoint, protocol, headers, interval }   # otlp = V2
  sampler:   { type: <OTEL sampler-name enum>, options }                  # unknown => boot failure
  instrumentations: List
  red_metrics: { exclude_methods: [OPTIONS, HEAD], exclude_routes: [] }   # R8a http-metrics shape
```

Label-schema changes and sampler changes take effect only through a restart driven by the sweet-lifecycle reload path (M8.4; no runtime relabel).

## Data Models

### Ownership and Lifetimes

| Object | Owner | Freed when |
|---|---|---|
| `TraceContext` (in request context) | Request arena / stack | Request end |
| `SpanRecord` | Request arena | Request end (after copy to ring) |
| Span_Ring slot | Ring | Reused after Flusher consumes |
| Span NDJSON bytes / export batch | Flusher (per batch) | Per batch |
| MetricRegistry + CoreMetrics cells | Process (static) | Never (process lifetime) |
| Scrape render buffer | Scrape arena (per scrape) | End of scrape |
| Callsite/span-name tables | Comptime/static | Never |

### Cross-Core Ordering and Timestamps

Each core refreshes `cached_timestamp_ms` once per event-loop tick using `CLOCK_REALTIME_COARSE` (vDSO userspace memory read; Red Hat recommends coarse clocks for logging). Log and span records never read the clock directly. Cross-core ordering is defined by `(core_id, seq)`, not timestamps; sub-millisecond cross-core ordering is explicitly not guaranteed. Span durations use the monotonic request timer (TSC-derived), never per-record clock reads (R5 F4).

## Invariants (normative)

- **INV-M1:** no heap allocation and no locks on any metric record path.
- **INV-M2:** a `CoreMetrics` cell is written only by its owning core; scrape reads may be concurrent (seqlock guards torn reads).
- **INV-M3:** metric names/labels are comptime-declared; the runtime can only select from declared enums (CardinalityGuard).
- **INV-M4:** series count per metric ≤ cap (512 default); rejections are counted, never silently dropped.
- **INV-T1:** a request carries exactly one trace id for its lifetime, set once at the edge.
- **INV-T2:** traceparent parsing is total (no alloc/raise/panic) on any input.
- **INV-T3:** a `SpanRecord`'s lifetime is within the request arena's; export copies fixed bytes into the ring — the ring never borrows arena memory.
- **INV-T4:** unsampled traces emit no span bytes except the root access-log line.
- **INV-T5:** span export never blocks or allocates on the request thread; overflow is dropped-and-counted.

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — a formal statement bridging human-readable specifications and machine-verifiable correctness guarantees.* (House preamble.)

### Property 1: Counter Merge Completeness (P-M1)

*For any* window between two scrapes, the sum over cores of a counter's delta equals the number of recorded events in that window (property test with injected event counts).

**Validates:** M2.3

### Property 2: Histogram Bucket Conservation (P-M2)

*For any* exposed histogram, Σ bucket counts == `_count` at every scrape.

**Validates:** M3.2, M10.2

### Property 3: Zero-Allocation Record Paths (P-M3)

*For any* metric or span record path, the allocation-tracked harness measures 0 heap allocations.

**Validates:** M1.3, M3.3, T5.2, M10.2–M10.3 (INV-M1, INV-T5)

### Property 4: Bounded Scrape Interference (P-M4)

*For any* scrape overlapping hot-path writes, snapshot retries never block the hot path longer than the bounded retry budget, and skipped cores are counted.

**Validates:** M7.4

### Property 5: W3C Grammar Completeness (P-T1)

*For any* input, parsing accepts the full valid W3C traceparent grammar and rejects every malformed case in the W3C test corpus.

**Validates:** T2.1 (INV-T2)

### Property 6: Root Id Uniqueness (P-T2)

*For any* generated root trace, ids are never all-zero and are unique across 10^7 generated ids in a test window.

**Validates:** T4.2

### Property 7: Sampling Determinism (P-T3)

*For any* fixed trace id, the sampling decision is stable across repeated invocations and across cores.

**Validates:** T6.1–T6.2

### Property 8: Correlation Completeness (P-T4)

*For any* sampled request, every request-path log line contains matching `trace_id`/`span_id`.

**Validates:** T8.1

### Property 9: Cross-Service Sampling Consistency (P-T5)

*For any* two services running the same decision function, the same trace id yields the same sampled flag (documented property of deterministic head sampling).

**Validates:** T6.2

## Non-Goals (V1)

1. **OTLP export** — V2, gated on R5 E7 (≤ 1 alloc/span at the Flusher); NDJSON V1 keeps the hot path clean (DR-28)
2. **Tail sampling in-process** — out-of-process forever; requires all spans of a trace on one collector instance and buffers whole traces in memory (T9)
3. **Metric push** — agentless pull only (Prometheus model)
4. **Histograms with unbounded cardinality; per-user/per-path metrics** — CardinalityGuard forbids by construction
5. **TLS on /metrics** — admin network segregation assumed
6. **Client-side span buffering beyond the ring**
7. **Runtime label relabeling** — restart-time only (M8.4)

## Evidence & Traceability

- **Primary source:** `docs/research/05-observability.md` §3.2 (M1–M10, T1–T9, Component M/T sketches, ownership table, INV-M/T sets, P-M/P-T properties, non-goals); §1 findings F6–F8; §3.1 INV-L1..L6 (ring-ownership discipline reused here via INV-T3/P-M8 dependency).
- **Refinements merged per R10 §3.0 N2 (mandatory):** R8a §3.6.1–.5 → M4.3, M8.4, M11, T10.3; R8b F-L6 / §4 principle 6 → T10; R8b A8b-9 → Component P, M10.3.
- **Synthesis decisions:** DR-09 (spec merge; Req 24 pointer edit deferred to MERGE-B), DR-22 (profiling surface + allocation-counter CI gate), DR-23 (variance-first methodology referenced by M10 benchmarks), DR-28 (OTLP V2 trigger; tail sampling boundary), R10 §7 risks 11 (cardinality), 12 (measurement methodology), 14 (profile surface overhead).
- **Implementation ordering:** R10 §6 Step 10 — per-core cells (M1–M7), CardinalityGuard, traceparent parse (T1–T4), span rings + NDJSON export (T5–T8); CI gates live here: allocation counting (P-M3/P-M5 cross-ref sweet-memory), variance gate (DR-23), registry series-count test (M10.4).
- **Related specs:** sweet-memory (INV-M6 budget discipline, P-M8 ring-scan harness), sweet-tasks (queue-depth gauge M5), sweet-lifecycle (admin UDS hosting `/metrics`; `flush` budget drains rings at shutdown), http-client-and-logger-enhancement (sink/self-metric amendments L-5/L-6 in MERGE-B).
