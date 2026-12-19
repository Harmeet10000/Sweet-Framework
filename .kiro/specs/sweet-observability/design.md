# Design Document: Sweet Observability

[Architectural review](requirements.md#architectural-review)

**Status:** Normative design specification · **Toolchain:** Mojo `>=1.3.0,<1.4.0` ([S1](../sweet-api-framework/mojo-stability.md) holds Mojo implementation; [N1](../sweet-api-framework/native-migration.md) requires pure-Mojo runtime and tooling).

## Overview

### Purpose and Scope

Sweet Observability provides the framework's metrics, tracing, and canonical wide-event contracts: a comptime metric registry with per-core cells merged at scrape (Seastar/ScyllaDB model), the CardinalityGuard, the admin `/metrics` exposition, zero-alloc W3C Trace Context handling, deterministic head sampling, arena-owned span records drained through per-core span rings, NDJSON V1 export via the logging pipeline, and **Component W** — canonical arbitrarily-wide structured request events (`WideEvent`) with zero-alloc local tail-biased target-rate sampling, event-driven SLO classification, and offline BubbleUp-style dimension-diffing (`sweet analyze`) adapted from Charity Majors, Liz Fong-Jones & George Miranda (*Observability Engineering*). A dev-mode profiling surface (Component P) and subscriber-gated heavy tracing (T10) layer on top without ever touching the always-on zero-alloc tier.

The design adopts the Seastar metrics model wholesale: metric cells are written only by their owning core with plain adds (no atomics, no locks), and the exporter merges per-core cells at scrape using declared aggregation. Trace propagation is explicit — the context travels in the request context (master-spec Model 1 `TraceContext` field) because a thread-per-core runtime has no ambient-context problem to solve. High-cardinality, high-dimensionality debugging is served by emitting ONE bounded canonical `WideEvent` per completed request instead of scattered log lines, keeping `CoreMetrics` strictly low-cardinality while making unknown-unknowns debuggable for humans and coding agents alike.

### Key Design Principles

1. **Per-core cells, scrape-time merge.** Record path is a plain integer add on the owning core's cell `[est. 1–2 ns]`; all merging is cold-path (R5 F6)
2. **Cardinality is comptime for metrics; wide events own high cardinality.** Prometheus `CoreMetrics` label schemas are declared at compile time with hard series caps (`CardinalityGuard`, R5 R-08). Arbitrary high-cardinality / high-dimensionality debugging fields (`user_id`, `tenant_id`, `request_id`, `sql_plan_hash`, `peer_asn`, `build_sha`, `stream_id`, `feature_flags`) belong exclusively in canonical `WideEvent`s, bounded per event by `wide_event_max_bytes` and `@secret` redaction (Majors et al., Ch. 2, 5, 8)
3. **Total parsing.** `traceparent` parsing allocates nothing, raises nothing, panics nothing, on any input (R5 F7)
4. **Deterministic head sampling + zero-alloc local tail-biased promotion.** Head sampling (T6) remains deterministic on `trace_id` bits with `Upstream-Sample-Rate` propagation. Because `WideEventSlot` already lives until request exit, the exit gate promotes 100% of errors, `Abort`s, defects, reactor stalls, and slow outliers (`sample_rate = 1`) and dynamically target-rate samples baseline traffic per `(op_id, status_class)` without cross-request trace buffering (Majors et al., Ch. 17)
5. **Spans and wide events ride the log pipeline.** V1 span and wide-event export is NDJSON (`schema_version` first per T11) through the existing Flusher/sink machinery — log↔trace↔wide-event correlation by construction (R5 F7)
6. **Zero cost when off.** Subscriber-gated heavy tiers cost nothing until a consumer attaches (R8b F-L6); the always-on tier (span rings, wide-event slot pool, counters) is bounded by construction (`INV-M8`)
7. **Text exposition.** Prometheus text format: gzip-compressed scrapes erase the protobuf size advantage and OpenMetrics text is a regular grammar designed for cheap parsing (R5 F6)
8. **Offline Core Analysis Loop.** BubbleUp-style dimension-diffing (`sweet analyze`) and event-driven SLO burn-rate calculations run purely offline in pure Mojo (Principle VII) with zero worker-core CPU or memory cost (Majors et al., Ch. 8, 12–13)

### Target Performance Characteristics

- Counter add (core-private): **1–2 ns** `[est.]` vs 5–30 ns contended atomics `[est.]`
- Histogram record: **< 20 ns** `[est.]`
- `traceparent` parse: **20–40 ns** `[est.]`, single pass, ≤ 55 bytes
- `WideEventSlot` fixed-field append: **< 15 ns** `[est.]`, **0 heap allocations** `[design]`
- Dynamic tail-biased exit sampler: **< 25 ns** `[est.]` (core-local sliding-window integer math, zero locks, **0 heap allocations** `[design]`)
- `WideEventSlot` bounded memory footprint: **2 KiB or 4 KiB** configurable per active slot `[design]` (counted in `INV-M8` budget formula)
- Cached coarse timestamp: **~2–10 ns/read** `[est.]` (per-tick `CLOCK_REALTIME_COARSE`; vDSO monotonic ~20 ns `[measured anchor]` reserved for span and wide-event durations)
- Scrape render: **< 1 ms** per 10k series `[est.]`; full scrape **< 5 ms** at target registry size `[est.]`
- Allocation on record, sampling, and flush paths: **0** `[design]` (exact counter as CI gate, A8b-9.4, W6.3)

## Architecture

### System Architecture Diagram

```mermaid
graph TB
    subgraph "Per Core (× N)"
        MC[Core_Metrics cell<br/>counters + hist buckets + gauge slots + seqlock word]
        SR[Span_Ring<br/>SPSC fixed slots]
        WR[WideEvent_Ring<br/>SPSC fixed slots, INV-LOG-1..10]
        TC[TraceContext<br/>in RequestContext]
        SPAN[SpanRecord<br/>arena-owned]
        WES[WideEventSlot<br/>SlotPool 2–4 KiB, survives PendingSlot park]
        WSAMP[Dynamic Exit Sampler<br/>per-key sliding window + tail promotion]
    end
    subgraph "Process (.rodata / static)"
        REG[MetricRegistry<br/>comptime descriptors + CardinalityGuard]
        CT[Callsite/span-name tables<br/>comptime, static]
        CIR[CanonicalOpIR tables<br/>op_id, @secret bitmaps, SLO budgets]
        SAMP[Head sampler<br/>trace-id low bits + Upstream-Sample-Rate]
    end
    subgraph "Admin Plane"
        SCRAPE[/metrics scrape<br/>seqlock snapshot + merge + text render<br/>singleflight scrape arena/]
        UDS[Admin UDS 0600 + SO_PEERCRED<br/>/healthz /readyz /status /metrics]
    end
    subgraph "Flusher Core"
        FL[Flusher<br/>batch buffer per batch, schema_version first]
        SINKS[Sinks: stdout / file / UDP]
    end
    subgraph "Offline CLI (Pure Mojo, Zero Runtime Cost)"
        AN[sweet analyze<br/>BubbleUp dimension-diffing + SLO burn-rate]
    end

    MC --> SCRAPE
    REG --> SCRAPE
    SCRAPE --> UDS
    TC --> SAMP
    SAMP --> SPAN
    SPAN --> SR
    CT --> SPAN
    CIR --> WES
    TC --> WES
    WES --> WSAMP
    WSAMP --> WR
    SR --> FL
    WR --> FL
    FL --> SINKS
    SINKS -. NDJSON .-> AN
```

### One Request, End to End

accept → parse headers → trust-gate inbound `traceparent` / `tracestate` / `Upstream-Sample-Rate` against `trusted_trace_peers` (`INV-T6`: untrusted public edges recompute `sampled` locally and strip `Upstream-Sample-Rate`, preventing telemetry-flood and SLO-weight poisoning) or generate root (T4) → `RequestContext.trace_context` set once (`INV-T1`), `WideEventSlot` acquired from core-local `SlotPool[WideEventSlot]` (`INV-W1`), and `fr_start_seq` stamped from core `FlightRecorder` → route match stamps `op_id` (`CanonicalOpIR`) → pipeline stages append structured fields (`transport`, auth `principal_id`/`tenant_id` redacted via `@secret` bitmap, `db_query_count`, `db_total_us`, `pool_wait_us`, `cache_hit`, `retry_count`, `bytes_in`, `bytes_out`, bounded custom app fields) in place; on async I/O park, `WideEventHandle` moves linearly into `PendingSlot` while `RequestArena` resets immediately (Law L6, `INV-W2`) → middleware/handlers write arena span records on span close (T5) → single shared completion path (`Ok|Fail|Abort`, BEFORE `RequestArena` reset per `INV-M2`/`INV-M7`): stamp `fr_end_seq` + saturating `total_duration_us`, compute deterministic `sli_eligible`/`sli_good` (W5), evaluate local tail-biased target-rate exit sampler (W3), stamp exact integer `sample_rate >= 1` (`INV-W4`), copy variable-length 8-byte-aligned wide-event frame into core SPSC `WideEvent_Ring` (with 80% high-water shedding for baseline traffic so the final 20% headroom stays reserved for tail-promoted anomalies; drop-and-count if full, `INV-W5`), release `WideEventSlot` (bumping odd→even `generation`), reset `RequestArena` → per-core rings drained by Flusher with SIMD RFC 8259 JSON escaping → NDJSON (`schema_version` first, T11) out; `/metrics` served from the `0600` + `SO_PEERCRED`-verified admin plane independently of the request path; offline `sweet analyze` diffs NDJSON cohorts using bounded sketches with zero worker-core cost.

### Architectural Division: Low-Cardinality Metrics vs. High-Cardinality Wide Events

| Dimension | Prometheus / `CoreMetrics` (Component M) | Canonical `WideEvent` (Component W) |
|---|---|---|
| **Primary Purpose** | Always-on alerting, coarse RED/USE dashboards, infrastructure gauges, scrape health | Unknown-unknown debugging, BubbleUp dimension-diffing (`sweet analyze`), exact event-driven SLOs, agentic diagnosis |
| **Cardinality Policy** | Strictly low-cardinality, comptime-declared via `CardinalityGuard` (default 512 series cap, M8) | Arbitrarily high-cardinality & high-dimensionality (`user_id`, `tenant_id`, `request_id`, `sql_plan_hash`, `peer_asn`, `build_sha`, `stream_id`, `feature_flags`) |
| **Bounding Mechanism** | Comptime enum allowlists + series cap + `sweet_metrics_label_rejected_total` | Per-event byte ceiling (`wide_event_max_bytes`, default 2–4 KiB `[design]`) + `CanonicalOpIR` `@secret` redaction bitmap + dynamic target-rate sampling |
| **Hot-Path Cost** | 1–2 ns `[est.]` plain add, 0 allocs | < 15 ns `[est.]` in-place field append + < 25 ns `[est.]` exit sampler, 0 allocs |
| **Overflow Behavior** | Reject label combo, increment `sweet_metrics_label_rejected_total` | Truncate excess fields (`sweet_wide_events_truncated_total`); drop-and-count on ring full (`sweet_wide_events_dropped_total`) |

## Components and Interfaces

### Component M: Metrics

```mojo
# Mojo 1.3.0 normative sketch (implementation held under S1)
@fieldwise_init
struct MetricDesc(Copyable, Movable):
    # name/help/type/agg/labels — comptime table row
    var name: StringSpan
    var help: StringSpan
    var kind: UInt8
    var agg: UInt8

struct CoreMetrics:                     # one per core, cache-line padded hot words
    var counters: Array[UInt64, K]
    var hist_buckets: Array[UInt64, B]  # log-linear, pre-allocated
    var gauge_slots: Array[UInt64, G]   # written by owner at natural points
    var seq: UInt64                     # seqlock word for scrape

struct MetricRegistry:
    var cells: Array[CoreMetrics, num_cores]   # static — NOT per-core heap
```

**Record path (hot):** Each mutating request-completion metric/histogram checkpoint on the owning core's cell brackets its multi-word counter + bucket + `_count` updates with a writer-side `seq` seqlock bump (`seq += 1` odd before stores, `Ordering.release` `seq += 1` even after stores; zero CAS/RMW atomics `[est. 1–2 ns]`). Bucket index: log-linear clamp math, one multiply + clz (HdrHistogram constant-footprint guarantee).

**Scrape path (cold) & Exposition Security (`INV-OBS-M5`):** for each core: seqlock snapshot (read `seq_pre` → read cells → re-read `seq_post`; accept iff `seq_pre == seq_post && (seq_pre & 1) == 0` so `Σ buckets == _count` is never torn; bounded retries per M7.4) → merge per descriptor aggregation → render text into the scrape arena → socket write. Gauge semantics: pool/arena/queue gauges are published by owning cores at natural checkpoints into `gauge_slots` and read during snapshot — never sampled on the hot path.
- **Admin UDS Authentication & Singleflight Scrape Guard:** `/metrics` is served exclusively over the Admin UDS bound inside a `0700` `O_NOFOLLOW` runtime directory with pre-`bind` mode `0600` (or `0660` when `admin_allowed_gid` is configured) and peer verification via `SO_PEERCRED` (Linux) / `LOCAL_PEERCRED` (BSD/macOS) requiring `peer_uid == geteuid() || peer_uid == 0` (or group match). Concurrent `/metrics` requests coalesce behind a singleflight scrape guard (or `min_scrape_interval_ms`, default `250 ms` cached snapshot) so a hostile local scraper loop cannot spin worker seqlocks or allocate parallel scrape arenas.
- **Prometheus Text Injection Prevention:** `AppPlan.freeze()` validates all metric names against `^[a-zA-Z_:][a-zA-Z0-9_:]*$` and label keys against `^[a-zA-Z_][a-zA-Z0-9_]*$`. Every `HELP` string, comptime enum label value, `op_id` / route template, and scrape-merge `application_name` / `instance` label (`M4.3`) is OpenMetrics-escaped (`\` → `\\`, `"` → `\"`, `\n` → `\n`, rejecting raw C0 control bytes) once when pre-baking static exposition fragments at startup — making newline/series injection into `/metrics` structurally impossible.

**Aggregation mapping (Seastar model):** counters sum; latency histograms sum bucket-wise (`_sum` sums, `_count` sums); gauges per descriptor sum or avg; per-core RPS: sum plus optional bounded per-core series (`sweet_core`, count ≤ core count).

**Exposition names (Prometheus naming practices: base units, `_total`):** `sweet_http_requests_total`, `sweet_http_request_duration_seconds_bucket/_sum/_count`, `sweet_arena_bytes_used`, `sweet_pool_*`, `sweet_task_queue_depth`, `sweet_errors_total{error_class}`, `sweet_core_requests_total{core}`, self-metrics under `sweet_self_*`, wide-event self-metrics (`sweet_wide_events_dropped_total`, `sweet_wide_events_truncated_total`, `sweet_wide_events_promoted_total`, `sweet_wide_events_sampled_out_total`, `sweet_wide_events_baseline_shed_total`, `sweet_wide_events_stale_handle_total`), trace trust-gate rejections (`sweet_trace_untrusted_sanitized_total`), rejections as `sweet_metrics_label_rejected_total`.

### Component T: Tracing

```mojo
# Mojo 1.3.0 normative sketch (implementation held under S1)
@fieldwise_init
struct TraceContext(Copyable, Movable):
    var trace_id: Array[UInt8, 16]      # W3C trace-id
    var span_id: Array[UInt8, 8]        # current span
    var flags: UInt8                    # bit 0 = sampled
    var upstream_sample_rate: UInt32    # 0 = absent; >= 1 = Upstream-Sample-Rate (T6.4)
    # lives in the request context (explicit field); copied by value through middleware

@fieldwise_init
struct SpanRecord(Copyable, Movable):   # arena-owned, fixed size (~64 B)
    var trace_id: Array[UInt8, 16]
    var span_id: Array[UInt8, 8]
    var parent_span_id: Array[UInt8, 8]
    var name_id: UInt32                 # comptime span-name table
    var start_ns_rel: UInt64            # from the monotonic request timer
    var end_ns_rel: UInt64
    var status: UInt8                   # ok / error enum
```

**Parse (T2):** one pass, fixed offsets (`00-` + 32 + `-` + 16 + `-` + 2 = 55 bytes); nibble-table decode into two `UInt64` halves; strict W3C validation (lengths, lowercase hex, non-zero ids, version ≠ `ff`); invalid ⇒ `TraceContext.absent` — no partial adoption.

**Ingress Trust Boundary & Amplification Defense (`INV-T6`):** An untrusted public client MUST NEVER be able to force 100% span/wide-event export (`traceparent` `flags=01`) or poison SLO/BubbleUp aggregates via forged `Upstream-Sample-Rate: 4294967295`.
- **Trusted internal peer** (peer IP/socket matches `trusted_trace_peers` / `sweet-guard` `TrustedProxy` or mTLS mesh): honor inbound `trace_id`, `parent_span_id`, `flags.sampled`, bounded `tracestate` (≤ 512 B), and `Upstream-Sample-Rate` clamped to `[1 .. max_upstream_sample_rate]` (default `100_000`; invalid, zero, or out-of-range headers map to `0 = absent` and increment `sweet_trace_untrusted_sanitized_total`).
- **Untrusted public edge** (default when peer is outside `trusted_trace_peers`): under default `untrusted_traceparent_policy = "mint_root"`, mint a fresh CSPRNG `trace_id` (T4) and drop inbound `tracestate` and `Upstream-Sample-Rate`; under optional `"recompute_sample"`, preserve a syntactically valid `trace_id` for edge correlation ONLY after unconditionally stripping `Upstream-Sample-Rate` (`0`), dropping untrusted `tracestate`, and **recomputing `flags.sampled` locally** from `(trace_id_low_u64 % 10000) < rate_basis_points` (ignoring the client's `01` bit and incrementing `sweet_trace_untrusted_sanitized_total` when `01` was cleared).

**Sampling (T6):** decision on trace-id low bits — `sampled = (low bits mod 10000) < rate_basis_points`; same algorithm everywhere ⇒ consistent cross-service decisions (OTel head-sampling contract). Validated `Upstream-Sample-Rate` is preserved across trusted hops (T6.4) so downstream wide-event aggregators reconstruct consistent totals. Rate from config (runtime), dev-profile default 10% `[design default, R5 §3.2 Component T]`.

**Export (T7):** completed sampled spans → per-core `Span_Ring` (SPSC, same machinery as the log ring, 128 B slots) → Flusher renders NDJSON through the sink pipeline (V1), or OTLP batches (V2 behind the E7 gate: ≤ 1 alloc/span at the Flusher; batch + drop-on-full per collector exporterhelper semantics).

**Sampler configuration (M11):** the config sampler enum uses OTEL names; `traceidratio` maps to the trace-id-bits ratio; `parentbased_*` is rejected at boot with the documented reason (no ambient parents in sweet; R8a §5.6). Unknown names fail loudly at boot.

### Component W: Canonical Wide Events, Tail-Biased Target-Rate Sampling, Event-Driven SLOs & `sweet analyze`

Source: Charity Majors, Liz Fong-Jones & George Miranda (*Observability Engineering*, Ch. 2, 5–8, 12–14, 17); [operation-ir.md](../sweet-api-framework/operation-ir.md) §3.2–3.3; [request-lifecycle-perf.md](../sweet-api-framework/request-lifecycle-perf.md) Stages 7 & 10.

#### W.1 `WideEventSlot` Memory Layout & Lifecycle (`INV-W1`, `INV-W2`)

Instead of emitting 10 scattered log lines per request, each worker core owns a pre-warmed `SlotPool[WideEventSlot]` (default slot payload cap `wide_event_max_bytes = 2048` or `4096` bytes `[design]`, counted in `INV-M8`'s RSS budget formula).

```mojo
# Mojo 1.3.0 normative sketch (implementation held under S1)
@fieldwise_init
struct WideEventHandle(Copyable, Movable):
    var slot_idx: UInt32                # U32_MAX = null/dropped sentinel
    var generation: UInt32              # non-zero odd=leased / even=free epoch; prevents ABA across PendingSlot parks

struct WideEventHeader(Copyable, Movable):
    var schema_version: UInt16          # T11 wire contract
    var transport: UInt8                # 0=h1 | 1=h2 | 2=h3 | 3=ws | 4=sse
    var outcome_exit: UInt8             # 0=Ok | 1=Fail | 2=Abort (Outcome[A, E])
    var http_status: UInt16
    var op_id_idx: UInt16               # index into CanonicalOpIR .rodata table (0 = unmatched)
    var error_tag_id: UInt16            # 0 = none; closed ErrorTag / AbortCause id
    var core_id: UInt16
    var conn_slot: UInt32
    var stream_id: UInt32               # H2/H3 stream id or 0 for H1
    var trace_id: Array[UInt8, 16]
    var span_id: Array[UInt8, 8]
    var parent_span_id: Array[UInt8, 8]
    var start_ns_mono: UInt64
    var total_duration_us: UInt64
    var db_total_us: UInt64
    var pool_wait_us: UInt64
    var bytes_in: UInt64
    var bytes_out: UInt64
    var fr_start_seq: UInt64            # FlightRecorder seq at request entry (sweet-debugging §3.4)
    var fr_end_seq: UInt64              # FlightRecorder seq at request exit (sweet-debugging §3.4)
    var arena_peak_bytes: UInt32
    var park_count: UInt16
    var db_query_count: UInt16
    var retry_count: UInt16
    var custom_field_count: UInt8       # capped at max_custom_fields (default 32)
    var reserved_pad: UInt8
    var flags: UInt16                   # bit0=cache_hit, bit1=sli_eligible, bit2=sli_good,
                                        # bit3=truncated, bit4=reactor_stall, bit5=tail_promoted,
                                        # bit6=fr_slice_attached, bit7=fr_slice_wrapped,
                                        # bit8=untrusted_trace_sanitized
    var sample_rate: UInt32             # exact integer >= 1 (INV-W4; NEVER 0)
    var kv_length: UInt16               # bytes used in inline custom KV buffer

struct WideEventSlot[MAX_KV_BYTES: Int = 2048]:
    var slot_generation: UInt32         # odd while leased, bumped to next non-zero even on release
    var header: WideEventHeader
    var kv_buf: Array[UInt8, MAX_KV_BYTES]  # length-prefixed binary KV pairs (0 secret bytes stored)

    def append_kv(mut self, key: StringSpan, val: Span[UInt8], is_secret: Bool) -> Bool:
        # Enforces max_custom_fields (32), ASCII key grammar <= 64 B, reserved/sensitive key blocklist,
        # and UTF-8 codepoint-boundary value cap (<= 256 B).
        # When is_secret or key matches sensitive blocklist: emits 0 value bytes + VAL_KIND_REDACTED tag
        # (never storing plaintext secrets in kv_buf or core dumps; INV-W3, INV-LOG-4).
        # Never stores pointers into RequestArena (INV-W2).
        # If remaining capacity < entry bytes or custom_field_count >= max_custom_fields:
        # sets truncated flag, increments sweet_wide_events_truncated_total, returns False.
        ...
```

- **Fixed-field fast path (`< 15 ns` `[est.]`):** Framework stages (`transport`, `op_id_idx`, `park_count`, `db_query_count`, `db_total_us`, `pool_wait_us`, `cache_hit`, `retry_count`, `bytes_in`, `bytes_out`, `fr_start_seq`, `fr_end_seq`, `arena_peak_bytes`, `outcome_exit`, `error_tag_id`, `http_status`, `total_duration_us`) write directly into `WideEventHeader` fixed registers/slots with zero formatting on the hot path.
- **High-cardinality dynamic KV buffer, DoS Caps & `@secret` Bypass Prevention (`kv_buf`, `INV-W3`, `INV-W6`):**
  - Auth `principal_id`/`tenant_id`, `request_id`, `sql_plan_hash`, `peer_asn`, `feature_flags`, and custom app fields (`ctx.wide_event.set(...)`) copy raw UTF-8 bytes directly into `kv_buf` (never retaining a `StringSpan` into `RequestArena`). Process-static `.rodata` identifiers (`build_fingerprint`, `code_digest`, `binary_sha256`, `config_sha256`, `flag_set_digest`, `op_id` string) are resolved by index at Flusher NDJSON render time (`INV-LOG-1` comptime-static borrow; release-mode boot fails closed on deployment-identity attestation mismatch).
  - **Compile-time `Secret[T]` trap & zero-byte redaction:** Passing `Secret[T]` or `SecretBytes` to `ctx.wide_event.set(...)` either fails compilation or dispatches to an overload that writes `0` value bytes + `VAL_KIND_REDACTED` (matching `sweet-logger` `INV-LOG-4`), so plaintext secrets never touch `kv_buf`, SPSC rings, or crash dumps.
  - **Reserved & sensitive key guard:** `append_kv` rejects canonical header field names (`schema_version`, `sample_rate`, `sli_eligible`, `sli_good`, `outcome_exit`, `http_status`, `op_id`, `total_duration_us`) so application code can never shadow or spoof SLO/sampling metadata in NDJSON, and automatically treats case-insensitive credential key patterns (`authorization`, `cookie`, `set-cookie`, `password`, `passwd`, `secret`, `token`, `api_key`, `private_key`, `client_secret`) as `is_secret = True`.
  - **Per-event field & UTF-8 bounds:** Custom fields are bounded by `max_custom_fields` (default `32`), `max_key_bytes` (`64`, ASCII `[a-zA-Z0-9_.-]`), and `max_val_bytes` (`256`, truncated strictly on UTF-8 codepoint boundaries so multi-byte sequences are never split). At Flusher render time, all dynamic keys and values pass through SIMD RFC 8259 JSON escaping (escaping `"`, `\`, C0 controls `0x00..0x1F`, and `U+2028`/`U+2029`, replacing invalid UTF-8 maximal subparts with `\ufffd` per `INV-LOG-5`), preventing NDJSON line-splitting injection.
- **Linear `PendingSlot` Park Handoff & ABA Immunity (Law L6, `INV-W2`):** When a request parks on async DB/HTTP/timer I/O, `RequestArena` resets immediately (`~64 KiB` reclaimed), while the 8-byte `WideEventHandle` moves linearly into `PendingSlot` (setting `RequestContext.wide_event = WideEventHandle.null()` so two carriers never alias the handle). Every lookup validates `slot_idx < capacity && pool[slot_idx].slot_generation == handle.generation` (no-op on `U32_MAX`; mismatch increments `sweet_wide_events_stale_handle_total`), guaranteeing stale post-`Abort` wakes (`SW501`) can never corrupt a recycled `WideEventSlot`.
- **Single Shared Completion Path, Variable-Length Ring Framing & Shadow-Cursor 80% Anomaly Headroom (`INV-M2`, `INV-M7`, `INV-W5`):** On `Ok`, `Fail`, or `Abort` — BEFORE `RequestArena` reset — Sweet computes saturating `total_duration_us` and `arena_peak_bytes`, classifies `sli_eligible`/`sli_good`, evaluates the exit sampler, and (if kept) writes a variable-length 8-byte-aligned binary frame (`WideEventHeader + kv_buf[0..kv_length] + optional fr_slice`, `SKIP_TO_ZERO` wraparound, `read_pos` released strictly *after* Flusher formatting per `INV-LOG-2`) into the core's SPSC `WideEvent_Ring`. Baseline (`!tail_promoted`) events check occupancy against producer-local **`cached_read_pos`** (refreshing `Ordering.acquire` `read_pos` *only* when the shadow check hits `baseline_ring_high_water_pct`, default `80%`, eliminating cross-core MESI ping-pong on every request and incrementing `sweet_wide_events_baseline_shed_total` when shed), reserving the final `20%` ring capacity exclusively for `sample_rate == 1` `5xx`/`Abort`/`Fail(Defect)`/slow anomalies during sink backpressure, before returning `WideEventSlot` (bumping `slot_generation` to the next non-zero even integer) to `SlotPool[WideEventSlot]`.

#### W.2 Zero-Alloc Consistent Dynamic Tail-Biased Target-Rate Sampling (Majors Ch. 17)

Component W composes **deterministic head sampling (T6)** with **local single-hop tail-biased target-rate sampling** at `WideEvent` exit, using zero extra RAM and zero cross-request buffering (preserving Non-Goal #2: cross-service distributed tail sampling remains out-of-process forever):

```mojo
# Mojo 1.3.0 normative sketch (implementation held under S1)
struct SamplingWindowCell:
    var window_start_sec: UInt64
    var prev_count: UInt32
    var curr_count: UInt32
    var current_rate: UInt32            # invariant: initialized to 1, ALWAYS >= 1 (NEVER 0)

struct WideEventSampler[NUM_OP_BUCKETS: Int]:
    # Collision-free direct table sized at AppPlan.freeze() to 4 * (op_count + 1) — zero hash collisions!
    var cells: Array[SamplingWindowCell, NUM_OP_BUCKETS]
    var core_window: SamplingWindowCell         # enforces true per-core aggregate ceiling
    var target_events_per_sec_per_core: UInt32  # e.g., 50 [design default]; 0 = anomalies only
    var window_sec: UInt64                      # >= 1 s (default 10 s sliding window)

    def decide_on_exit(
        mut self,
        mut header: WideEventHeader,
        now_sec: UInt64,
        op_slow_threshold_us: UInt64,
        trusted_head_sampled: Bool,
        trusted_upstream_rate: UInt32,
        trace_high_u64: UInt64,
    ) -> Bool:
        # 1. Local single-hop tail-biased promotion (100% kept, sample_rate = 1, wired to config)
        var is_anomaly = (
            (self.promote_on_5xx and header.http_status >= 500)
            or (self.promote_on_abort and header.outcome_exit == 2)  # Outcome::Abort
            or (header.flags & 0x0040) != 0                          # Outcome::Fail(Defect)
            or (header.flags & 0x0010) != 0                          # reactor_stall
            or header.total_duration_us > op_slow_threshold_us
        )
        if is_anomaly:
            header.sample_rate = 1
            header.flags |= 0x0020                      # tail_promoted
            return True

        # 2. Effective head x exit sample rate (default head_factor = 1 if header absent)
        var head_factor: UInt32 = 1
        if trusted_head_sampled and trusted_upstream_rate >= 1:
            head_factor = trusted_upstream_rate         # clamped <= max_upstream_sample_rate
            header.sample_rate = head_factor
            return True

        # 3. Zero-baseline mode: target_events_per_sec_per_core == 0 keeps anomalies only (no DIV 0!)
        if self.target_events_per_sec_per_core == 0:
            return False

        # 4. Continuous interpolated sliding-window rate (zero boundary sawtooth, zero idle burst hangover):
        #    - If now_sec >= window_start_sec + 2 * window_sec: prev_count = 0; curr_count = 0
        #    - Else if now_sec >= window_start_sec + window_sec: prev_count = curr_count; curr_count = 0
        #    - weighted = curr_count * window_sec + prev_count * (window_sec - elapsed)
        #    - rate = max(1, key_rate, core_aggregate_rate) — guaranteed >= 1 (DIV-by-zero impossible)
        #    - Keep iff (splitmix64(trace_high_u64 ^ UInt64(op_bucket)) % UInt64(rate)) == 0
        #      and stamp effective `header.sample_rate = sat_mul_u32(head_factor, rate)`
        #      (decorrelated from T6's trace_low_u64 % 10000 modulus so head & exit rates never alias!)
        ...
```

- **Why this is free & drift-proof:** `WideEventSlot` is already in L1/L2 cache at request exit. Sizing `cells` to `4 * (op_count + 1)` eliminates noisy-neighbor hash collisions (`/healthz` can never starve `/billing/refund`); coupling per-key cells with `core_window` guarantees a service with 500 active routes still respects `target_events_per_sec_per_core`; continuous two-bucket interpolation eliminates both 10-second rollover sawtooth spikes and stale post-idle suppression; and `rate >= 1` + `target == 0` short-circuiting defines `sample_rate == 0` division-by-zero out of existence.
- **Unbiased reconstruction (`INV-W4`):** Every emitted wide event stamps its exact integer `sample_rate >= 1`. High-volume healthchecks (e.g., 10,000 req/s/core) automatically drop to `sample_rate = 200`–`1000`, rare admin endpoints stay at `sample_rate = 1`, and 100% of `5xx`/`Abort`/slow outliers emit with `sample_rate = 1`.

#### W.3 Event-Driven SLO Classification & Burn-Rate Math (Majors Ch. 12–13)

- `OperationSpec` in `CanonicalOpIR` declares optional SLO fields: `slo_latency_us` (default `50000` µs `[design]`), `slo_target` (default `0.999` `[design]`, validated in `(0.0, 1.0)` at `AppPlan.freeze()`), and `slo_eligible_mask` (e.g., excluding `4xx` client errors or `OPTIONS`/`HEAD` probes per M11.3).
- At request completion, the worker stamps two booleans in `WideEventHeader.flags` (zero allocs) wired directly to configured status bitsets (`slo_eligible_statuses`, `slo_good_statuses`):
  - `sli_eligible`: request matches the operation's configured `slo_eligible_statuses` / method predicate.
  - `sli_good`: `sli_eligible && outcome_exit != Abort && http_status in slo_good_statuses && total_duration_us <= slo_latency_us`.
- Exact event-based SLI and error-budget burn rate over any window `W` are computed directly from emitted wide events using saturating `UInt64`/`UInt128` accumulation over stamped `sample_rate >= 1` (rejecting any malformed offline record with `sample_rate == 0`):
  - `eligible_total = Σ(UInt64(e.sample_rate) | e.sli_eligible)`
  - `good_total = Σ(UInt64(e.sample_rate) | e.sli_eligible && e.sli_good)`
  - `bad_total = eligible_total - good_total`
  - If `eligible_total == 0`, report `burn_rate = 0.0` with `status = "insufficient_eligible_events"` (never `0 / 0 = NaN`); otherwise `burn_rate(W) = (Float64(bad_total) / Float64(eligible_total)) / (1.0 - slo_target)`.

#### W.4 Offline Core Analysis Loop & Dimension-Diffing (`sweet analyze`, Majors Ch. 8)

`sweet analyze` is a pure-Mojo (Principle VII) offline CLI tool that runs strictly against recorded NDJSON wide-event streams with **zero runtime cost on worker cores**, **bounded O(1) analyzer memory**, and **zero live service dependencies** (Principle XIV):

```text
sweet analyze <wide-events.ndjson> \
  --baseline "op_id=orders.create AND sli_good=true" \
  --anomaly  "op_id=orders.create AND total_duration_us>50000" \
  [--slo-report] [--top 15] [--json]
```

- **Algorithm (Bounded-Memory BubbleUp Weighted Divergence):**
  1. Stream-parse NDJSON records (`O_RDONLY | O_NOFOLLOW`, enforcing `max_line_bytes = 64 KiB` and `max_json_depth = 16`), validating `schema_version` (T11) and `sample_rate >= 1` (`INV-W4`, clamping `sample_rate <= max_upstream_sample_rate` unless `--allow-unbounded-weights` is set), and partitioning events into `baseline` and `anomaly` cohorts.
  2. Cap tracked dimensions at `max_tracked_keys` (default `256`), counting excess keys under `omitted_key_count` so adversarial custom-key sprawl cannot exhaust CLI memory.
  3. For every observed key `k`:
     - **Categorical keys** (`tenant_id`, `user_id`, `op_id`, `build_fingerprint`, `error_tag`, `sql_plan_hash`, `core_id`, `feature_flags`, etc.): maintain a bounded **Space-Saving / Misra-Gries heavy-hitter table (`K = 1,024` slots + `"__other__"` residual mass)** per cohort rather than an unbounded `Dict`, preventing OOM on 100%-unique keys (`trace_id`, `request_id`, `span_id`). Automatically demote/flag near-bijective identifier keys (unique-value ratio `> 0.95` with max per-value support `== 1`, plus built-in `trace_id`/`span_id`/`request_id`) into `high_entropy_id_keys` so disjoint unique IDs never produce spurious `TVD = 1.0` false-positive rankings. Rank remaining keys by sample-rate-weighted **Total Variation Distance** `TVD(k) = 0.5 × Σ_v |P_anom(v) - P_base(v)|`, reporting top shifted values and lift ratios.
     - **Numeric keys** (`total_duration_us`, `db_total_us`, `pool_wait_us`, `db_query_count`, `park_count`, `bytes_in`, `arena_peak_bytes`, etc.): maintain fixed-footprint DDSketch / streaming quantile summaries (`p50`, `p95`, `p99`) and two-sample Kolmogorov-Smirnov (KS) shift score between baseline and anomaly cohorts.
  4. Emit deterministic JSON (sorted by descending divergence score, tie-broken lexicographically by key name) so both humans and coding agents get repeatable, diffable root-cause rankings in a single command.

#### W.5 Observability-Driven Development (ODD, Majors Ch. 14)

- Feature PRs declare operation SLO budgets and `@secret` field annotations in `CanonicalOpIR` (`operation-ir.md` §3.2–3.3), automatically wiring wide-event redaction, `op_id` attribution, and SLI classification with zero boilerplate.
- Sweet's test harness exposes an in-memory `WideEventCapture` sink on the completion path so unit/integration tests assert emitted wide-event dimensions, `sli_good`, `sample_rate`, and redaction alongside response assertions (W6.1).

### Component P: Profiling (dev mode)

Source: R8b A8b-9 (merged per DR-22; appended to this design as required by R10 §3.0 N2 refinement 3).

1. **Zero-config dev profiling & signal safety.** The dev profile enables allocation counting always-on; CPU and allocation sampling profiles start via authorized Admin UDS CLI (`sweet profile start --type=cpu|alloc`) or a `SIGUSR2` toggle. Per `sweet-lifecycle` E7a, `SIGUSR2` is blocked before worker threads spawn and consumed strictly via `signalfd` on the admin/reactor loop (never an asynchronous signal handler racing per-core state), and is disabled in `production` builds unless `profiling.allow_in_prod = True`
2. **Value-blind pprof output (`0600`).** Profiles emit in pprof protobuf format (`openat` with `O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC`, mode `0600`) recording instruction pointers / comptime function IDs and byte counts only — never heap object contents, stack local bytes, or `@secret` values
3. **Concurrent capture.** WHEN profiling runs, CPU and allocation samples SHALL be captured concurrently with shared timestamps (flame precedent); the documented overhead budgets (CPU 1–5%, heap 5–10% [measured, @datadog/pprof]) gate whether each tier is production-safe
4. **Exact counter as CI gate.** The allocation counter (exact tier) is the CI regression gate — 0 new allocations on the reference workload; the sampling tier is the production leak-finder

### Config Schema (M11, W1–W5)

```text
observability:
  enabled: Bool
  application_name: String                # OpenMetrics-escaped once at startup
  admin_uds:
    socket_mode: UInt16                   # 0600 default (0660 with allowed_gid); SO_PEERCRED enforced
    allowed_gid: Optional[UInt32]
    min_scrape_interval_ms: UInt32        # singleflight / snapshot cache floor [design default: 250]
  exporter:  { type: otlp|file, endpoint, protocol, headers, interval }   # otlp = V2
  sampler:   { type: <OTEL sampler-name enum>, options }                  # unknown => boot failure
  trace_trust:
    trusted_trace_peers: List[Cidr]       # default [] (empty = untrusted public edge)
    untrusted_traceparent_policy: String  # "mint_root" (default) | "recompute_sample"
    max_upstream_sample_rate: UInt32      # clamp ceiling on trusted hops [design default: 100000]
  instrumentations: List
  red_metrics: { exclude_methods: [OPTIONS, HEAD], exclude_routes: [] }   # R8a http-metrics shape
  wide_events:
    enabled: Bool                         # default true [design]
    max_bytes: UInt16                     # 2048 or 4096 [design default: 2048]
    max_custom_fields: UInt8              # per-event custom KV cap [design default: 32]
    max_key_bytes: UInt8                  # ASCII key cap [design default: 64]
    max_val_bytes: UInt16                 # UTF-8 codepoint-safe value cap [design default: 256]
    slot_pool_capacity: UInt32            # per-core SlotPool cap, counted in INV-M8
    ring_bytes_per_core: UInt32           # per-core 8B-aligned variable-frame SPSC ring [default: 524288]
    baseline_ring_high_water_pct: UInt8   # shed baseline >= 80%, reserving 20% for anomalies [default: 80]
    slow_threshold_ms: UInt32             # global fallback if OperationSpec omits slo_latency_us [design default: 50]
    target_events_per_sec_per_core: UInt32 # dynamic baseline target rate (0 = anomalies only) [default: 50]
    sliding_window_sec: UInt16            # >= 1 s dynamic sampler window [design default: 10]
    promote_on_5xx: Bool                  # default true [design]
    promote_on_abort: Bool                # default true [design]
```

Every `wide_events` knob is paired with a standing self-metric (`sweet_wide_events_dropped_total`, `sweet_wide_events_truncated_total`, `sweet_wide_events_promoted_total`, `sweet_wide_events_sampled_out_total`) per Constitution Principle VI. Label-schema changes and sampler changes take effect only through a restart driven by the sweet-lifecycle reload path (M8.4; no runtime relabel).

## Data Models

### Ownership and Lifetimes

| Object | Owner | Freed when |
|---|---|---|
| `TraceContext` (in request context) | Request arena / stack | Request end |
| `SpanRecord` | Request arena | Request end (after copy to ring) |
| `Span_Ring` slot | Ring | Reused after Flusher consumes |
| `WideEventSlot` | Core `SlotPool[WideEventSlot]` (`sweet-memory` `INV-M1`, `INV-W1`) | Released on single shared completion path after ring copy/drop (survives `PendingSlot` parks) |
| `WideEvent_Ring` slot | Core SPSC ring (`INV-LOG-1..10`) | Reused after Flusher consumes |
| `WideEventSampler` window table | Worker core (static/core-local) | Never (core lifetime) |
| Span / WideEvent NDJSON bytes / export batch | Flusher (per batch) | Per batch |
| `MetricRegistry` + `CoreMetrics` cells | Process (static) | Never (process lifetime) |
| Scrape render buffer | Scrape arena (per scrape) | End of scrape |
| Callsite / span-name / `CanonicalOpIR` tables | Comptime/static (`.rodata`) | Never |
| `sweet analyze` cohort tables | Offline CLI process | CLI exit (never loaded in server workers) |

### Cross-Core Ordering and Unified Clock Calibration

Each core refreshes `cached_timestamp_ms` once per event-loop tick using `CLOCK_REALTIME_COARSE` (vDSO userspace memory read; Red Hat recommends coarse clocks for logging). Log, span, and wide-event records never invoke per-record clock syscalls. Within one core, `seq` defines emission order. Across cores, `(core_id, seq)` identifies records and provides a deterministic tie-break for display. A calibrated timestamp can estimate proximity but cannot prove which core acted first. Preserve causal links separately.

To eliminate TSC drift, wrap, and calibration skew across `sweet-observability` (`SpanRecord`, `WideEvent`), `sweet-logger` (`LogRecordFrame.tsc_raw`), and `sweet-debugging` (`FlightRecorder`, `CoreTimeline`), all three subsystems read **one shared lock-free seqlock `ClockCalibration` table** maintained off-core every 100 ms by the `Flusher` (`sweet-logger` §4.2):
- At boot, Sweet probes `InvariantTSC` (`x86_64`) / `cntvct_el0` (`aarch64`) and cross-core sync, falling back transparently to vDSO `CLOCK_MONOTONIC` if absent or skewed.
- Worker cores convert raw tick deltas via fixed-point `(UInt128(saturating_sub(end_raw, start_raw)) * mult_q32) >> shift` (3 instructions, zero floating-point ops). Saturating `end_raw >= start_raw ? end_raw - start_raw : 0` guarantees minor multi-socket/VM TSC jitter can **never** underflow `UInt64` into `1.8 × 10^19 µs` and falsely trigger 100% slow-outlier promotion storms.

## Invariants (normative)

- **INV-OBS-M1:** no heap allocation and no locks on any metric record path.
- **INV-OBS-M2:** a `CoreMetrics` cell is written only by its owning core (bumping `seq` odd→even around multi-word checkpoints); scrape reads may be concurrent and validate `seq_pre == seq_post && even` (seqlock guards torn reads).
- **INV-OBS-M3:** metric names/labels are comptime-declared; the runtime can only select from declared enums (CardinalityGuard).
- **INV-OBS-M4:** series count per metric ≤ cap (512 default); rejections are counted, never silently dropped.
- **INV-OBS-M5:** `/metrics` is served exclusively over `0600` + `SO_PEERCRED`-authenticated Admin UDS behind a singleflight scrape guard, and all metric/label names, `HELP` strings, and static merge labels are OpenMetrics-escaped at startup so exposition line injection is impossible.
- **INV-T1:** a request carries exactly one trace id for its lifetime, set once at the edge.
- **INV-T2:** traceparent parsing is total (no alloc/raise/panic) on any input.
- **INV-T3:** a `SpanRecord`'s lifetime is within the request arena's; export copies fixed bytes into the ring — the ring never borrows arena memory.
- **INV-T4:** unsampled traces emit no span bytes except the root access-log line.
- **INV-T5:** span export never blocks or allocates on the request thread; overflow is dropped-and-counted.
- **INV-T6:** inbound `traceparent` `flags.sampled`, `tracestate`, and `Upstream-Sample-Rate` are honored ONLY from configured `trusted_trace_peers` (with `Upstream-Sample-Rate` clamped to `[1 .. max_upstream_sample_rate]`); untrusted public edges never accept client-forced `sampled=01` or external sample-rate weights.
- **INV-W1:** `WideEventSlot` acquisition, in-place field enrichment, exit sampling, and ring copy perform **0 heap allocations** and take **0 locks**; every slot is owned and freed by its originating core (`INV-M1`) with non-zero odd/even `slot_generation` ABA protection.
- **INV-W2:** `WideEventSlot` and `WideEvent_Ring` frames NEVER hold pointers or `StringSpan`s into `RequestArena`; all dynamic bytes are copied into `WideEventSlot.kv_buf` on write and into the 8-byte-aligned ring frame before `RequestArena` reset, and `WideEventHandle` moves linearly across `PendingSlot` parks (Law L6).
- **INV-W3:** `@secret` redaction (derived from `CanonicalOpIR` bitmaps, compile-time `Secret[T]` traps, and sensitive-key blocklists) emits `0` plaintext bytes into `WideEventSlot.kv_buf` or any ring slot; subscriber attachment never authorizes raw secret capture.
- **INV-W4:** every emitted `WideEvent` stamps its exact integer `sample_rate >= 1` (NEVER `0`; `1` for tail-promoted errors, `Abort`s, defects, stalls, and slow outliers; active integer interpolated dynamic rate for baseline traffic), guaranteeing division-by-zero-free unbiased weighted aggregation.
- **INV-W5:** ring or `SlotPool[WideEventSlot]` saturation degrades strictly by drop-and-count (`sweet_wide_events_dropped_total`), shedding baseline traffic at `baseline_ring_high_water_pct` (`80%`) so the final `20%` ring headroom remains reserved for tail-promoted anomalies, and NEVER blocks, spins, allocates, or raises on the request thread.
- **INV-W6:** custom `WideEvent` fields enforce `max_custom_fields`, reserved canonical-key rejection, UTF-8 codepoint-safe truncation, and Flusher SIMD RFC 8259 JSON escaping (`INV-LOG-5`), while offline `sweet analyze` enforces fixed-memory heavy-hitter (`K = 1,024`) and quantile sketches.

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — a formal statement bridging human-readable specifications and machine-verifiable correctness guarantees.* (House preamble.)

For historical R5 citations, metric properties P-M1 through P-M4 map by
ordinal to P-OBS-M1 through P-OBS-M4 here. Use the qualified IDs for new
references. The memory package retains its own P-M series.

### Property 1: Counter Merge Completeness (P-OBS-M1)

*For any* window between two scrapes, the sum over cores of a counter's delta equals the number of recorded events in that window (property test with injected event counts).

**Validates:** M2.3

### Property 2: Histogram Bucket Conservation (P-OBS-M2)

*For any* exposed histogram, Σ bucket counts == `_count` at every scrape.

**Validates:** M3.2, M10.2

### Property 3: Zero-Allocation Record Paths (P-OBS-M3)

*For any* metric or span record path, the allocation-tracked harness measures 0 heap allocations.

**Validates:** M1.3, M3.3, T5.2, M10.2–M10.3 (`INV-OBS-M1`, `INV-T5`)

### Property 4: Bounded Scrape Interference (P-OBS-M4)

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

### Property 10: Zero-Alloc WideEvent Lifecycle (P-W1)

*For any* request lifecycle (sync fast path, parked async `PendingSlot` path, `Ok`, `Fail`, or `Abort`), `WideEventSlot` acquisition, field enrichment, dynamic exit sampling, and SPSC ring copy measure **0 heap allocations** in the allocation-tracked CI harness.

**Validates:** W1.1, W3.3, W6.2–W6.3 (`INV-W1`)

### Property 11: Arena-Pointer Freedom & Park Survival (P-W2)

*For any* wide event emitted across immediate `RequestArena` poison/reuse or across one or more `PendingSlot` parks, the Flusher decodes valid, uncorrupted UTF-8 NDJSON matching the exact appended values with zero dangling arena references.

**Validates:** W1.3–W1.4, W6.2 (`INV-W2`, `INV-LOG-1..10`)

### Property 12: Pre-Copy Secret Redaction (P-W3)

*For any* field marked `@secret` in `CanonicalOpIR`, the raw secret byte sequence NEVER appears in `WideEventSlot.kv_buf`, in any SPSC ring slot, or in any emitted NDJSON line, regardless of whether subscribers are attached.

**Validates:** W2.3–W2.4, W6.2 (`INV-W3`, T10.1)

### Property 13: Exact Sample-Rate Weighting & 100% Anomaly Promotion (P-W4)

*For any* request exiting with `http_status >= 500`, `Outcome::Abort`, `Fail(Defect)`, reactor stall, or `total_duration_us > op_slow_threshold_us`, the exit sampler emits the event with `sample_rate == 1`; for baseline traffic, weighted totals `Σ(sample_rate)` converge within statistical bounds to true request counts and exact event-driven SLI ratios.

**Validates:** W3.2–W3.5, W5.2–W5.3, W6.2 (`INV-W4`)

### Property 14: Non-Blocking Ring & Pool Saturation with Anomaly Reserve (P-W5)

*For any* workload with a stalled Flusher or exhausted `SlotPool[WideEventSlot]`, request completion latency remains unaffected, zero slots leak on `Ok`/`Fail`/`Abort`, baseline wide events shed at `baseline_ring_high_water_pct` (`80%`) preserving the upper `20%` ring capacity for `sample_rate == 1` anomalies, and `sweet_wide_events_dropped_total + sweet_wide_events_baseline_shed_total` equals the exact count of un-emitted wide events.

**Validates:** W1.6, W6.2, UC-OBS-2 (`INV-W5`)

### Property 15: Untrusted Trace-Flood & Weight-Poisoning Immunity (P-T6)

*For any* adversarial public-edge stream supplying `traceparent` with `flags=01` and arbitrary `Upstream-Sample-Rate` values (`0`, `1`, `UInt32.MAX`), span and wide-event export rates remain strictly bounded by local `rate_basis_points` and `target_events_per_sec_per_core`, `sample_rate` is never `0` or client-forged, and SLO burn-rate math never overflows or divides by zero.

**Validates:** T2.1, T6.1, T6.4, W3.3–W3.5 (`INV-T6`, `INV-W4`)

### Property 16: Exposition & NDJSON Injection / OOM Safety (P-W6)

*For any* adversarial `application_name` / static label input and any custom `WideEvent` key/value byte sequence (including `\n`, `"`, `\`, NUL, truncated UTF-8, reserved header names, or 10^7 unique `request_id`s fed to `sweet analyze`), `/metrics` parses as valid OpenMetrics without injected series, every Flusher line parses as valid single-line RFC 8259 JSON with canonical header fields intact, and `sweet analyze` stays within its fixed sketch memory cap.

**Validates:** M7.1, M8.1, T11.1, W1.5, W2.3–W2.4, W4.2 (`INV-OBS-M5`, `INV-W6`)

## Non-Goals (V1)

1. **OTLP export** — V2, gated on R5 E7 (≤ 1 alloc/span at the Flusher); NDJSON V1 keeps the hot path clean (DR-28)
2. **Cross-service distributed tail sampling in-process** — out-of-process forever; requires all spans of a multi-service trace on one collector instance and buffers whole traces in memory (T9). Note: Component W's *local single-hop* tail-biased exit promotion operates strictly on the request's already-live `WideEventSlot` with zero extra buffering and does not violate this boundary.
3. **Metric push** — agentless pull only (Prometheus model)
4. **Histograms with unbounded cardinality; per-user/per-path Prometheus metrics** — `CardinalityGuard` forbids by construction (high-cardinality dimensions live exclusively in Component W `WideEvent`s)
5. **TLS on /metrics** — admin network segregation assumed
6. **Client-side span buffering beyond the ring**
7. **Runtime label relabeling** — restart-time only (M8.4)

## S1 Stability & Implementation Hold

Under [Constitution Principle I (S1)](../../../sweet/.specify/memory/constitution.md) and [mojo-stability.md](../sweet-api-framework/mojo-stability.md), **all Mojo implementation of Components M, T, P, and W (including `sweet analyze`) is held** pending Modular `@stable` API marker inventory on the current `mojo >=1.3.0,<1.4.0` pin. All struct sketches above use Mojo 1.3.0 vocabulary (`def`, `mut`, `var`, `out`, `deinit`, `^`, `Pointer`, `StringSpan`, `Span[UInt8]`, `Array`, `length`) as syntax-independent semantic contracts; wire schemas, invariants (`INV-OBS-M1..M5`, `INV-T1..T6`, `INV-W1..W6`), sampling math, and offline CLI contracts are normative now.

## Evidence & Traceability

- **Primary source:** `docs/research/05-observability.md` §3.2 (M1–M10, T1–T9, Component M/T sketches, ownership table, INV-M/T sets, P-M/P-T properties, non-goals); §1 findings F6–F8; §3.1 INV-L1..L6 (ring-ownership discipline reused here via INV-T3/INV-W2/P-M8 dependency).
- **Observability Engineering integration (2026-12-13):** Charity Majors, Liz Fong-Jones & George Miranda (*Observability Engineering* — Ch. 2, 5–8, 12–14, 17) → Component W (`WideEventSlot`, `W1–W6`, `INV-W1..W5`, `P-W1..P-W5`, high-cardinality division vs `CardinalityGuard`, local single-hop tail-biased target-rate sampling, event-driven SLO burn-rate support, offline pure-Mojo `sweet analyze` BubbleUp dimension-diffing, ODD workflow, and Cockburn use cases `UC-OBS-1`/`UC-OBS-2`).
- **Refinements merged per R10 §3.0 N2 (mandatory):** R8a §3.6.1–.5 → M4.3, M8.4, M11, T10.3; R8b F-L6 / §4 principle 6 → T10; R8b A8b-9 → Component P, M10.3.
- **Synthesis decisions:** DR-09 (spec merge; Req 24 pointer edit deferred to MERGE-B), DR-22 (profiling surface + allocation-counter CI gate), DR-23 (variance-first methodology referenced by M10 benchmarks), DR-28 (OTLP V2 trigger; cross-service tail sampling boundary), R10 §7 risks 11 (cardinality), 12 (measurement methodology), 14 (profile surface overhead).
- **Implementation ordering:** R10 §6 Step 10 — per-core cells (M1–M7), CardinalityGuard, traceparent parse (T1–T4), span rings + NDJSON export (T5–T8), Component W wide-event slot pool + dynamic exit sampler + offline `sweet analyze` (W1–W6); CI gates live here: allocation counting (P-OBS-M3/P-W1/P-M5 cross-ref sweet-memory), variance gate (DR-23), registry series-count test (M10.4).
- **Related specs:** `sweet-memory` (`INV-M1..M8` budget discipline, `P-M8` ring-scan harness), `sweet-api-framework/operation-ir.md` (`CanonicalOpIR` `op_id`, `@secret` bitmaps, SLO budgets), `sweet-api-framework/request-lifecycle-perf.md` (Stage 7 `PendingSlot` park survival, Stage 10 wide events), `sweet-tasks` (queue-depth gauge M5), `sweet-lifecycle` (admin UDS hosting `/metrics`; `flush` budget drains rings at shutdown), `sweet-logger` (sink backpressure and logger self-metrics; the L-5/L-6 amendments merged in MERGE-B, whose source text is the historical `http-client-and-logger-enhancement`).
- **Amended (2026-12-15):** Phase 0 Wisdom Engineer security & production-hardening review — added Admin UDS `0600` + `SO_PEERCRED` + singleflight scrape guard and OpenMetrics startup escaping (`INV-OBS-M5`); ingress `trusted_trace_peers` trust-boundary gate against `traceparent` `sampled=01` telemetry-flood and `Upstream-Sample-Rate` SLO/BubbleUp weight-poisoning attacks (`INV-T6`, `P-T6`); synchronized `WideEventHeader` (`fr_start_seq`, `fr_end_seq`), linear `PendingSlot` odd/even generational handle handoff, compile-time `Secret[T]` / reserved-key / UTF-8-safe custom-field caps, SIMD RFC 8259 NDJSON escaping, variable-length 8B-aligned ring frames with `80%` baseline shedding (`20%` anomaly headroom), division-by-zero-free interpolated `4 * (op_count + 1)` + global-ceiling `WideEventSampler` (`SplitMix64` decorrelation), bounded Space-Saving (`K = 1,024`) + unique-ID-suppressed `sweet analyze` (`INV-W6`, `P-W6`), `signalfd`-confined `0600` value-blind Component P profiling, and unified lock-free `ClockCalibration` across `sweet-observability`, `sweet-logger`, and `sweet-debugging`.
- **Amended (2026-12-15, Swarm §19 Reconciliation):** (1) **Effective Sample Rate (`§19 #4`):** `sample_rate` stamped on `WideEvent` is strictly `effective_sample_rate = head_factor * exit_rate` (when trusted `flags.sampled=01` arrives without `Upstream-Sample-Rate`, default `head_factor = 1` and apply local exit roll explicitly rather than silently dropping head probability). (2) **Seqlock Writer Discipline (`§19 #5`, `§21 #3`):** Every mutating `CoreMetrics` histogram/counter checkpoint bumps `seq` (`odd` before -> `even` after) so scrapes validate `seq_pre == seq_post && (seq_pre & 1) == 0` with zero torn `Σ buckets != _count`. (3) **Shadow-Cursor 80% Shedding (`§19 #6`):** `WideEvent_Ring` 80% baseline shedding checks producer-local `cached_read_pos` (refreshed only on threshold hit), eliminating cross-core MESI ping-pong on every request. (4) **Wired Config Knobs (`§19 #9`):** `is_anomaly` threads `promote_on_5xx`, `promote_on_abort`, and `Outcome::Fail(Defect)` explicitly; `sli_good`/`sli_eligible` derive directly from configured `slo_eligible_statuses`/`slo_good_statuses`. (5) **Disjoint Invariant Namespace (`§19 #8`):** Observability metric invariants are canonically namespaced **`INV-OBS-M1..M5`** (eliminating collision with `sweet-memory`'s `INV-M1..M8`), and legacy `INV-L1..L6` citations map to `sweet-logger`'s `INV-LOG-1..10`. (6) **Deployment Identity Attestation (`§35`):** Process startup computes and stamps immutable `(binary_sha256, config_sha256, flag_set_digest)` onto `WideEventHeader`, `/metrics` build info, and admin status; release-mode boot fails closed if expected attested identity disagrees with the running binary/config tuple.
