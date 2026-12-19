# Requirements: Sweet Structured Logger ("Photon v2")

**Provenance.** The [archived logger requirements](../../../docs/history/http-client-and-logger-enhancement/requirements.md) explain the original numbering. The live ledger and tasks own current obligations.

**Status:** Draft requirements. Only the [DR-19 defect IDs and order](tasks.md) are finalized. Implementation is held by S1 and N1.
**Scope:** Core-local deferred-formatting structured logging frontend, off-core flusher with bounded timestamp reordering, pre-baked child-logger context, sampling, backtrace ring, sinks, and integration with `sweet-observability` (`WideEvent`) and `sweet-debugging` (`FlightRecorder`).
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md); [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Request Lifecycle Performance](../sweet-api-framework/request-lifecycle-perf.md); [Sweet Memory](../sweet-memory/design.md); [Sweet Observability](../sweet-observability/requirements.md); [Sweet Debugging](../sweet-debugging/requirements.md); [DR-19 sequence](tasks.md) ([live ledger](design.md#12-dr-19-regression-ledger)).
**Evidence.** The owning specifications define behavior. Research records rationale. References to Uber Zap, Quill, NanoLog, fmtlog, Pino, and Rust `tracing` are design-study anchors, not runtime dependencies or proof of Sweet performance.

---

## 1. Purpose, Scope, and Normative Language

Sweet Structured Logger ("Photon v2") provides a zero-allocation, deferred-formatting structured logging pipeline for Mojo worker cores. Its implementation is a deep module: callers emit typed structured events at compile-time-registered callsites; the module owns level/interest filtering, sampling, binary staging into per-core SPSC rings, off-core merging of per-core streams, JSON/binary encoding, secret redaction, backtrace ring capture, and sink I/O behind that seam.

`SHALL` states a requirement. `[design]` identifies a target, not a measured result. `[est.]` identifies an estimate with its basis. `[measured]` is reserved for a reproducible repository result that passes Constitution Principle IV. This specification authorizes no implementation while S1 or N1 is unsatisfied.

Photon v2 stages binary records on the worker and formats NDJSON off-core. This supersedes the older worker-side NDJSON encoding in historical requirement 10.1. The allocation, ownership and output guarantees still apply. Section 4.5 preserves the original twelve defect IDs and their order.

---

## 2. Vocabulary and Contract

- **CallsiteId (`UInt32`):** Compile-time-registered identifier for a log statement's static metadata (level, module, target, message template, static field schema, and 64-bit `@secret` redaction mask). Stored once in `.rodata`; never copied per log event.
- **Interest (`NEVER | SOMETIMES | ALWAYS`):** Rust `tracing`-inspired cached callsite filter state evaluated in a single relaxed atomic load (`< 1 ns` `[design]`).
- **PrebakedContext & BoundContext:** Uber Zap-inspired pre-encoded immutable context fragments. Startup/module child loggers (`logger.with_static(...)`) intern into a bounded `.rodata`/startup `PrebakedContext` table (`static_ctx_id: UInt16`); dynamic request/entity loggers (`log.bind(...)`, `log.contextualize(...)`) carry a bounded stack/arena `BoundContext` (`<= 256 B`) spliced inline into `LogRecordFrame` so per-request `bind()` never exhausts a global slab or causes cross-thread UAF/ABA.
- **LogRecordFrame:** Compact 8-byte-aligned binary record staged into a core-local SPSC ring containing `(flags_len: UInt32, callsite_id: UInt32, tsc_raw: UInt64, trace_id: UInt64, span_id: UInt64, static_ctx_id: UInt16, inline_ctx_len: UInt16, aux_seq: UInt32, inline_ctx_bytes..., raw_payload_bytes...)`. Zero formatting occurs on the worker core, and `@secret` fields emit **0 payload bytes** into the ring.
- **Flusher:** Dedicated off-core background thread that drains all worker SPSC rings via a streaming `N`-way min-heap with bounded reorder grace, converts `tsc_raw` (or monotonic fallback) to calibrated UTC nanoseconds within a calibration epoch, encodes NDJSON, TTY dev output, or `SweetBin`, and flushes batched writes to sinks.
- **BacktraceRing:** Strictly worker-private (`!Send`, `!Sync`) bounded circular byte buffer of recent `DEBUG`/`TRACE` `LogRecordFrame`s that remain unformatted and unshared across threads; when an `ERROR`/`FATAL` fires, the owning worker drains the snapshot into its own `CoreLogRing` (subject to a per-core cooldown).
- **DropCounter:** Per-core monotonic counter tracking dropped records under backpressure, emitted as an explicit synthetic drop-summary record when ring capacity recovers.

---

## 3. Cockburn Use Cases

### UC-LOG-01 — Emitting a Zero-Allocation Structured Log on a Hot Worker Core

- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Sweet application handler or framework subsystem on a worker core
- **Scope (System under Design):** Callsite filter, sampler, and core-local SPSC ring
- **Stakeholders & Interests:** The caller needs `< 20 ns` `[design]` hot-path latency and zero heap allocations; operators need structured machine-readable logs with trace correlation; security owners require `@secret` fields to be redacted before leaving the process.
- **Preconditions:** Callsite is registered at compile time (`CallsiteId`); worker core owns a pre-allocated SPSC ring; `Flusher` is initialized.
- **Minimal Guarantees:** No heap allocation, no JSON formatting, no lock acquisition, and no blocking syscall occurs on the worker core; if the ring is full, strictly **drop-newest-only** SPSC overflow (with `error_reserve_bytes` reserving tail capacity for `ERROR`/`FATAL` without violating single-consumer `read_pos` ownership) executes deterministically and increments atomic `DropCounter`s; `@secret`-marked fields, `SecretBytes`, and values bound under credential-denylist keys emit **0 raw bytes** on the worker core and never enter `CoreLogRing`, `BacktraceRing`, `BoundContext`, crash dumps, or any sink.
- **Success End Condition:** A compact 8-byte-aligned binary `LogRecordFrame` is committed to the core-local SPSC ring with a single release store on the write cursor.
- **Trigger:** Application or runtime code invokes `log.info(...)`, `log.error(...)`, etc.
- **Main Success Scenario:**
  1. The frontend checks `callsite.interest` (relaxed load); if `NEVER`, returns immediately (`~0.5 ns` `[design]`).
  2. If `SOMETIMES`, apply the selected sampling policy (R-LOG-09). `ERROR` and `FATAL` bypass sampling.
  3. The frontend captures `tsc_raw` (invariant hardware counter or vDSO `CLOCK_MONOTONIC` fallback) and reserves `aligned_len` contiguous 8-byte-aligned bytes in the core-local SPSC ring.
  4. After applying field masks (D7), the frontend copies permitted primitive values (`Int64`, `Float64`, `Bool`, bounded string slices), `static_ctx_id`, and any inline `BoundContext` bytes into the ring slot (omitting `@secret` fields at zero byte cost).
  5. The frontend advances the SPSC write index with release semantics.
- **Extensions:**
  - **1a.** Callsite is statically below `COMPTIME_MIN_LEVEL`: the formatting body is eliminated at compile time. Eager arguments SHALL be pure (no side effects and no raising). Verify argument elimination separately with R5 E2 for each toolchain. Use a call-site `comptime if` or lazy thunk when evaluation must be skipped.
  - **2a.** Record is sampled out: increment core-local `sampled_out_count` and return without touching the ring.
  - **3a.** SPSC ring has insufficient space:
    - If `level < ERROR`: drop record, increment `drop_count_low`, return immediately (never block reactor).
    - If `level >= ERROR`: if configured `error_reserve_bytes` is available, stage into reserve; otherwise increment `drop_count_error` and fall back to bounded emergency stderr write only for `FATAL`.
  - **4a.** Dynamic string exceeds `max_field_bytes`: truncate cleanly at UTF-8 boundary, set `TRUNCATED` flag, never overflow ring slot.

### UC-LOG-02 — Off-Core Merging and Batched Sink Flushing

- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Off-core `Flusher` thread
- **Scope (System under Design):** SPSC ring consumers, TSC calibrator, k-way merger, encoders, and `LogSink`s
- **Stakeholders & Interests:** Operators need valid NDJSON in per-core publication order (or `SweetBin`) output; worker cores must never experience cache-line thrashing from the flusher; idle worker cores must never stall active cores; crash/shutdown must not silently lose buffered `ERROR`/`FATAL` records.
- **Preconditions:** One or more worker SPSC rings exist; at least one `LogSink` is configured.
- **Minimal Guarantees:** Every drained record is decoded according to its immutable `CallsiteId` schema; `ring.read_pos` is published strictly *after* frames are formatted out of ring memory (zero consumer UAF); malformed frames cannot crash the flusher; idle cores never block k-way merge progress; per-core sequence is preserved through timestamp ties and clock jumps (R-LOG-06); sink errors are isolated per sink and counted without stalling healthy sinks or worker cores; shutdown drains committed bytes until the deadline and counts residual records as dropped.
- **Success End Condition:** Merged records are formatted (with static `PrebakedContext` and inline `BoundContext` spliced verbatim), `@secret` placeholders synthesized from `.rodata` `secret_mask`, batched into a write buffer, and flushed to configured sinks.
- **Trigger:** Flusher poll interval (`flush_interval_us`), ring high-watermark, explicit `flush()`, or process shutdown signal.
- **Main Success Scenario:**
  1. The flusher refreshes `cached_write_pos` across worker SPSC rings and computes `safe_tsc = now_tsc - reorder_grace_tsc` so in-flight worker writes settle without stalling on idle cores.
  2. The flusher merges eligible head frames (`tsc_raw <= safe_tsc`, or all frames during `Draining`) across cores using a streaming `N`-element min-heap (one head cursor per active core).
  3. For each popped frame, the flusher resolves `CallsiteId` from `.rodata`, splices `PrebakedContext` / inline `BoundContext`, formats primitives using SIMD integer/float/JSON-escape routines (replacing invalid UTF-8 sequences with `U+FFFD`), emits `"[REDACTED]"` for every bit set in `secret_mask`, and advances the core's local consumed offset.
  4. Once a batch is formatted into the sink buffer, the flusher release-stores `ring.read_pos` once per touched core, and emits a synthetic `log.dropped` warning record if `DropCounter` increased since the last emission.
  5. The flusher batches stream writes (up to `batch_bytes`, e.g. 64 KiB) using `write` / `writev`. UDP applies the per-line D5 limit before sending.
- **Extensions:**
  - **5a.** A sink returns `EAGAIN`/`ENOSPC`/network error: retry up to sink policy or drop per sink backpressure policy, increment `sink_error_count`, and continue draining other sinks.
  - **5b.** Graceful shutdown (`SIGTERM`/`SIGINT`): workers stop accepting new requests, commit final records, and flusher drains until all rings are empty or `shutdown_drain_timeout_ms` expires.

### UC-LOG-03 — Triggering a Backtrace Ring Dump on Error

- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Worker core emitting an `ERROR`/`FATAL` event (or `sweet dump` / `SIGUSR1` routed via core-local event loop)
- **Scope (System under Design):** Core-local `BacktraceRing` (`!Send`, `!Sync`), `CoreLogRing`, and `Flusher`
- **Stakeholders & Interests:** Developers need `DEBUG`/`TRACE` context leading up to a production failure without paying the cost of emitting `DEBUG` logs during healthy traffic or introducing cross-thread data races.
- **Preconditions:** `backtrace_capacity_bytes > 0` is configured for the worker core.
- **Minimal Guarantees:** `BacktraceRing` is 100% worker-private (never read cross-thread by the `Flusher`), allocates zero memory, omits `@secret` payload bytes at capture time, overwrites oldest entries in O(1), and rate-limits dumps (`backtrace_cooldown_ms`) so error storms cannot amplify ring bandwidth.
- **Success End Condition:** Valid uncommitted `DEBUG`/`TRACE` frames in `BacktraceRing` on that core are copied by the owning worker directly into `CoreLogRing` with `FLAG_BACKTRACE` and the triggering `trace_id`/`error_seq` immediately ahead of the triggering `ERROR` record.
- **Trigger:** An `ERROR` or `FATAL` log event is emitted on the core (and `now_ms - last_backtrace_ms >= backtrace_cooldown_ms`).
- **Main Success Scenario:**
  1. During normal traffic, `DEBUG`/`TRACE` callsites with `backtrace_enabled` stage binary frames into the worker-private `BacktraceRing` (overwriting oldest complete frames) instead of `CoreLogRing`.
  2. An `ERROR` event fires on the core outside the cooldown window.
  3. The owning worker copies the active `BacktraceRing` frames sequentially into `CoreLogRing` (tagged with `FLAG_BACKTRACE` and `backtrace_for_seq`), resets `BacktraceRing`, and stages the triggering `ERROR` frame.
  4. The flusher drains and formats the `FLAG_BACKTRACE` frames and `ERROR` record through the standard `CoreLogRing` SPSC path with zero cross-thread synchronization on `BacktraceRing`.

### UC-LOG-04 — Dynamic Log-Level & Callsite Interest Reload Without Restart

- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Operator or `sweet` admin control plane
- **Scope (System under Design):** Static `Callsite` interest table and worker hot-path filter
- **Stakeholders & Interests:** Operators need to temporarily enable `DEBUG` for one module (`sweet.http.client`) in production without restarting or degrading unrelated cores; worker cores must never acquire a lock or pause during reload.
- **Preconditions:** Callsites are registered in the immutable `.rodata` table with a parallel mutable `Atomic[UInt8]` interest array; target level is `>= COMPTIME_MIN_LEVEL`.
- **Minimal Guarantees:** Reload never blocks worker cores, never allocates on workers, and never leaves a callsite in an undefined state; dynamically enabling `DEBUG`/`TRACE` defaults to `Interest.SOMETIMES` (governed by `TickWindowSampler`) unless explicit `unbounded=True` is authorized; attempts to enable levels below `COMPTIME_MIN_LEVEL` return an explicit typed warning.
- **Success End Condition:** Every matching callsite's `interest` byte is updated atomically with relaxed visibility; worker cores observe the new filter on their next iteration without restart.
- **Main Success Scenario:**
  1. Control plane parses a validated module-prefix filter rule (e.g., `sweet.pg=DEBUG`).
  2. Control plane iterates the `.rodata` `CallsiteDescriptor` table off-core and writes the new `Interest` (`NEVER | SOMETIMES | ALWAYS`) to each matching callsite's atomic byte.
  3. Control plane emits one audit log event recording the rule diff and actor.
- **Extensions:**
  - **1a.** Rule syntax is invalid or targets a level compiled out by `COMPTIME_MIN_LEVEL`: reject atomically before mutating any callsite interest byte.

### UC-LOG-05 — Crash / `SIGSEGV` / `FATAL` Async-Signal-Safe Emergency Flush

- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** OS signal handler (`SIGSEGV`, `SIGABRT`, `SIGBUS`, `SIGFPE`, `SIGILL`) or `log.fatal(...)`
- **Scope (System under Design):** Emergency signal handler, core-local `BacktraceRing`, and `FlightRecorder`
- **Stakeholders & Interests:** On-call engineers need the final moments before a crash guaranteed on `stderr` / crash fd without deadlocking on heap locks, re-faulting on torn ring cursors, or leaking `@secret` data.
- **Preconditions:** Crash signal handler is installed with `SA_ONSTACK | SA_RESETHAND` on a dedicated `sigaltstack`; `BacktraceRing` and `FlightRecorder` live in pre-allocated static/mmap regions.
- **Minimal Guarantees:** Emergency path uses **only** async-signal-safe syscalls (`write(2)`, `tgkill(2)`/`raise(3)` with `SIG_DFL`, `_exit(2)`), enforces a one-shot atomic `crash_latch` so concurrent faulting threads never race, validates every ring offset, `committed_seq`, and `callsite_id < CALLSITE_TABLE_LEN` before dereferencing `.rodata` (skipping torn mid-write slots rather than re-faulting), writes zero `@secret` bytes (omitted at producer capture), and bounds total output (`<= 16 KiB` from a BSS/stack scratch buffer).
- **Success End Condition:** Validated summary of triggering `FATAL` / signal metadata, committed `BacktraceRing` callsite entries, and recent `FlightRecorder` transitions are written to dedicated crash fd / `stderr` before re-raising default signal disposition for kernel core generation.

### UC-LOG-06 — Hardened Rotating File & Degraded Network Sink Isolation

- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Off-core `Flusher` managing `RotatingFileSink` and `NetworkSink`
- **Scope (System under Design):** Sink pipeline, hardened `openat`/`renameat` file rotation, incremental compression, and bounded network output buffer
- **Stakeholders & Interests:** Operators need bounded disk usage (`max_file_bytes * (max_files + 1)`), strict `0600` file permissions immune to symlink/TOCTOU attacks, non-stalling compression, and uninterrupted local logging even when a remote log collector is unreachable or slow.
- **Preconditions:** One or more sinks are configured with finite disk/buffer ceilings; log directory is pinned via `O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW` descriptor (`mode 0700`).
- **Minimal Guarantees:** A slow or failing `NetworkSink` SHALL NEVER stall `StdoutSink`, `RotatingFileSink`, or worker cores; `RotatingFileSink` opens files strictly via `openat` with `O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC` (`mode 0600`) and verifies `S_ISREG && st_nlink == 1` via `fstat`; compression runs incrementally (`<= 64 KiB` per tick) without blocking ring drain; disk usage never exceeds `max_file_bytes * (max_files + 1)`; rotation is atomic (`renameat` + open new fd) with no partial NDJSON line or headerless `SweetBin` segment.
- **Success End Condition:** Log batches rotate cleanly on size/time boundaries (emitting a fresh `SWBN` + `CallsiteDict` preamble on binary files), expired files are pruned via `unlinkat`, and unhealthy remote sinks shed load into bounded drop counters with explicit health metrics.

---

## 4. Functional & Performance Requirements

### 4.1 Hot-Path Performance & Zero-Allocation (historical Reqs 10, 12, 17, 26)
1. **R-LOG-01 (Deferred Formatting):** Worker cores SHALL NOT perform JSON escaping, integer-to-ASCII conversion, timestamp formatting, or sink I/O on the hot path.
2. **R-LOG-02 (Zero Heap Allocation):** Steady-state logging on a worker core SHALL perform **0 heap allocations** (`[design]` target: `< 20 ns` p50, `< 50 ns` p99 per accepted log event; `< 1 ns` per disabled callsite).
3. **R-LOG-03 (Two-Tier Pre-Baked Child Context — Zap Pattern Without Slab Exhaustion):** Static startup child loggers (`logger.with_static(k=v, ...)`) SHALL intern pre-encoded fragments into a fixed startup `PrebakedContext` table (`static_ctx_id: UInt16`). Dynamic request/entity child loggers (`log.bind(k=v, ...)`) and `log.contextualize(...)` SHALL pre-encode into a bounded stack/arena `BoundContext` (`<= 256 B`) spliced inline into `LogRecordFrame`, requiring zero global slab allocations, zero cross-thread reference counting, and zero UAF risk.
4. **R-LOG-04 (Compile-Time Callsite Registration — Quill/NanoLog/tracing Pattern):** Static format strings, field keys, field types (`<= 64` fields enforced at compile time), source locations, and 64-bit `@secret` masks SHALL be interned at compile time into `.rodata` descriptors indexed by `CallsiteId`.

### 4.2 Concurrency, Ordering, and Backpressure (historical Reqs 11, 20, 22)
5. **R-LOG-05 (Per-Core 8-Byte-Aligned SPSC Rings):** Each worker core SHALL own an isolated, cache-line-padded (64 B) power-of-2 SPSC ring buffer maintaining 8-byte cursor alignment (`write_pos % 8 == 0`, `read_pos % 8 == 0`). No mutex, no MPSC contention, and no cross-core atomic CAS SHALL exist on the worker hot path.
   - **Rollout gate (R5 E3).** Start with the bounded worker-local reference path. Permit the cross-core flusher only after E3 establishes ordered publication, exact loss accounting, safe wrap, shutdown and steady-state throughput under contention against that reference. Record the build, core topology and load. Missing evidence blocks promotion of the SPSC path. Never expose a core-local queue to a second thread as a fallback.
6. **R-LOG-06 (Per-Core Order and Shared Clock):** Follow [Observability's ordering contract](../sweet-observability/design.md#cross-core-ordering-and-unified-clock-calibration). Each core SHALL refresh `cached_timestamp_ms` from `CLOCK_REALTIME_COARSE` once per event-loop tick. Through merge and sink dispatch the flusher SHALL retain per-core publication order identified by `(core_id, seq)`. A format that omits this identity cannot promise offline reconstruction. See [the format decision](design.md#7-draft-sweetbin-v2-container-format). Cross-core timestamps give no sub-millisecond ordering guarantee. Workers SHALL use an invariant, synchronized counter or vDSO `CLOCK_MONOTONIC` fallback without a per-record clock syscall. The `Flusher` SHALL maintain the shared `ClockCalibration` table using a monotonic slope and realtime UTC offset. Its bounded `reorder_grace_tsc` horizon SHALL never stall on idle cores. The UTC display floor applies only within the calibration epoch and grace bound. Only a calibration re-anchor resets the floor and emits `clock_jump_ns`. Delayed records and replay preserve capture times without changing the clock (design §4, step 2).
7. **R-LOG-07 (Bounded Backpressure & Explicit Drop Accounting):** SPSC rings SHALL have fixed bounded capacity (`INV-M8`), enforcing `max_record_bytes <= (ring_bytes_per_core - error_reserve_bytes) / 4` at `AppPlan.freeze()`. Overflow SHALL NEVER block the worker reactor; dropped counts SHALL be tracked per core and surfaced via synthetic `log.dropped` records and `CoreMetrics`.
   - After field-level truncation and redaction, check the complete frame including its header, context and padding. On arithmetic overflow or size above `max_record_bytes`, drop the record once with reason `frame_too_large` before reserving space. Leave the write cursor unchanged. The later UDP datagram cap has a separate counter.
8. **R-LOG-08 (Graceful & Crash-Safe Drain):** A process-lifetime guard SHALL drain committed records at shutdown until empty or `shutdown_drain_timeout_ms` expires and count any remainder as dropped. Ring release transfers responsibility to the flusher. Shutdown SHALL include formatted batches, compressed chunks and partial sink writes. Report incomplete deliveries by sink separately from records lost before dispatch. Parent and child `flush()` SHALL share one pipeline and be best-effort and non-raising. Emergency `FATAL` / signal handlers SHALL validate ring commit sequence numbers and flush recent `BacktraceRing` + `FlightRecorder` metadata using async-signal-safe `write(2)` under a one-shot `crash_latch`.

### 4.3 Sampling, Filtering, and Redaction (historical Reqs 13, 15)
9. **R-LOG-09 (Sampling):** The logger SHALL support a core-local, lock-free tick-window sampler (`first_N` per `tick_ms`, then `1` of every `thereafter_M` per `(CallsiteId, level)`), as well as deterministic and random rate sampling (D8). Sampled records SHALL include `sample_rate` and `sampled=true`. Every policy SHALL pass `ERROR` and `FATAL` regardless of rate. R-LOG-07 still governs ring overflow.
10. **R-LOG-10 (Dynamic Level & Interest Reload):** Runtime log-level updates SHALL update `Callsite.interest` atomically without restarting the server or taking locks on worker cores, defaulting dynamically elevated `DEBUG`/`TRACE` rules to `SOMETIMES` (sampled) unless `unbounded=True` is explicitly requested.
11. **R-LOG-11 (Producer-Side Zero-Byte `@secret` Omission):** Any field marked `@secret` in `CanonicalOpIR`, wrapped in `SecretBytes`, or flagged in `CallsiteDescriptor.secret_mask` SHALL emit **0 raw payload bytes** on the worker core (never entering `CoreLogRing`, `BacktraceRing`, `PrebakedContext`, `BoundContext`, crash dumps, or core files) and SHALL render as `"[REDACTED]"` across TTY, NDJSON, and `SweetBin` sinks.

### 4.4 Sinks, Formats, and Ecosystem Integration (historical Reqs 14, 24, 27, 28)
12. **R-LOG-12 (Pluggable Sinks):** The `Flusher` SHALL support `StdoutSink`, hardened `RotatingFileSink` (size/time rotation + bounded file count), and `NetworkSink` (via Sweet's nonblocking reactor / bounded buffer, never blocking the flusher's local sinks).
13. **R-LOG-13 (Dual Wire Formats with Self-Contained Binary Segments):** The `Flusher` SHALL support:
    - **NDJSON** (default for non-TTY / production compatibility, `schema_version` first per Observability T11, SIMD-escaped per RFC 8259 with `U+2028`/`U+2029` escaped and invalid UTF-8 replaced by `\ufffd`), and
    - **`SweetBin` v2** (compact binary framed log with mandatory per-chunk header+payload CRC32C and embedded `SWBN` + `CallsiteDict` + `PrebakedContextDict` preamble written at the start of every rotated file and reconnected stream).
    - The [v3 ordering extension](design.md#7-draft-sweetbin-v2-container-format) is required only for offline per-core sequence recovery. V2 alone never advertises this capability.
14. **R-LOG-14 (`WideEvent` & `FlightRecorder` Coexistence):** Per [sweet-observability](../sweet-observability/requirements.md), request-level telemetry SHALL prefer one canonical `WideEvent` per request over chatty per-step logs. `sweet-logger` SHALL automatically attach `trace_id`, `span_id`, and `op_id` from `RequestContext` when invoked inside a request, and share the `Flusher` I/O thread with `WideEvent` emission.

### 4.5 DR-19 Defect Closures (`D1–D12`)
The IDs follow the [R5 §3.1.3 ledger](../../../docs/research/05-observability.md), which records their origin. [Design §12](design.md#12-dr-19-regression-ledger) is the live ledger: it defines each defect and gives one regression test per defect. Execute [the three waves](tasks.md) only after the implementation gates clear. Photon safeguards `P1–P12` and hardening cases `H1–H6` remain separate.

- **Wave 1 — sinks.** `D4` SHALL use a persistent append fd without re-reading or rewriting prior bytes. `D5` SHALL keep one UDP socket per sink, close it at teardown, and send at most 2048 bytes per datagram. Drop and count oversized encoded lines whole.
- **Wave 2 — pipeline.** `D1` SHALL stage directly into preallocated storage without constructing a `LogEntry`, `Dict` or intermediate string. `D2` SHALL publish through a bounded SPSC ring per producer. `D3` SHALL run a dedicated off-core flusher in multi-core mode. `D9` SHALL use the shared clock in R-LOG-06. `D11` SHALL support TRACE, DEBUG, INFO, WARN, ERROR and FATAL. `D12` SHALL resolve each event's source file and line via its callsite. `D10` SHALL restrict the memory-accounting sink to tests. Production sinks SHALL retain no entry history.
- **Wave 3 — rotation, masking and sampling.** `D6` SHALL rename and reopen at a complete record boundary without truncating in place. `D7` SHALL honor `preserve_suffix` for fields eligible for partial masking. Omission under R-LOG-11 or the credential denylist always takes precedence, including over a custom serializer. `D8` SHALL use a stable hash of `(CallsiteId, level, core_id, attempt_seq)` for deterministic rate sampling and the per-core CSPRNG for random sampling.

### 4.6 Loguru-Inspired Developer Experience (DX) & Agent Experience (AX) (R-LOG-15..20)
To match **Loguru 0.7.3**'s zero-friction ergonomics without adding a single nanosecond or allocation to the Photon v2 worker hot path:
15. **R-LOG-15 (Zero-Config Out-of-the-Box Defaults & Sanitized TTY Auto-Switch):** Importing and calling `log.info(...)` SHALL work with zero boilerplate configuration. When attached to an interactive TTY in development mode, the `Flusher` SHALL render compact, ANSI-colored, aligned human-readable output while escaping all control/ANSI/BiDi bytes in user strings (`R-LOG-21`); in non-TTY / production mode, it SHALL default to RFC 8259 NDJSON.
16. **R-LOG-16 (Lexical `bind` & Scoped `contextualize`):** `log.bind(k=v, ...)` SHALL pre-encode into an inline `BoundContext` (`<= 256 B`, `@secret` redacted at `bind` time); `with log.contextualize(request_id=..., tenant=...):` SHALL push a bounded `ContextFrame` onto core-local `RequestContext` (max depth 8, 0 heap allocations), automatically inherited by nested calls and popped on scope exit (and cleared across async park/reset boundaries).
17. **R-LOG-17 (Zero-Cost `opt(lazy=True)` & Custom Levels):** `log.opt(lazy=True).debug(thunk)` SHALL NOT evaluate `thunk` when `Callsite.interest == NEVER` or when sampled out. Custom application levels (`log.level("AUDIT", no=25, color="cyan")`) SHALL register into the static `.rodata` level table at `AppPlan.freeze()` using an enum allowlist of safe ANSI SGR colors (never raw escape strings).
18. **R-LOG-18 (Structured `FailureChain` & Compile-Time-Gated `diagnose` Capture — Loguru `catch`/`diagnose`):** Logging an `Outcome::Fail(E)` or `Outcome::Abort` SHALL emit a structured `FailureChain` (typed error code, origin `op_id`, source file:line, cause chain). Local-variable `diagnose` capture SHALL be hard-disabled at compile time in release/production builds (`COMPTIME_ALLOW_DIAGNOSE = False`, never toggleable via runtime reload); when explicitly compiled into dev/test builds, it SHALL enforce both `@secret` type omission and a case-insensitive sensitive-identifier denylist (`password`, `passwd`, `secret`, `token`, `api_key`, `apikey`, `authorization`, `cookie`, `set_cookie`, `private_key`, `credential`).
19. **R-LOG-19 (Declarative Non-Stalling Rotation, Retention & Compression):** `RotatingFileSink` SHALL accept declarative policies (`rotation = Size(100 MiB) | Daily("00:00") | Interval(6h)`, `retention = MaxFiles(10) | MaxAge(7d)`, `compression = None | Zstd | Gzip` when codec gate passes), executed off-core in bounded `<= 64 KiB` incremental chunks per `Flusher` tick so compression never stalls SPSC ring draining.
20. **R-LOG-20 (AX Machine Introspection — `sweet logs callsites --json`):** Because every log statement is registered as a `.rodata` `CallsiteDescriptor`, `sweet logs callsites --json` SHALL enumerate every log event, level, module, static field schema, 64-bit `@secret` mask, and source span offline—allowing coding agents to verify log coverage, write exact `sweet analyze` queries, and detect unredacted sensitive fields without booting the server.

### 4.7 Security & Deserialization Hardening Requirements (R-LOG-21..24)
21. **R-LOG-21 (Terminal Escape, Log-Forging & BiDi Injection Prevention):** In TTY dev mode, only framework-owned static templates SHALL emit ANSI SGR sequences; all dynamic keys, messages, and string values SHALL escape `0x00..0x1F` (including `\x1b` ESC, `\r`, `\n`), `0x7F` (`DEL`), C1 controls (`U+0080..U+009F`), Unicode line separators (`U+2028`, `U+2029`), and Unicode BiDi override/isolate characters (`U+202A..U+202E`, `U+2066..U+2069`) into visible safe escapes so untrusted inputs cannot forge log lines or execute OSC 52 / CSI terminal attacks.
22. **R-LOG-22 (`RotatingFileSink` Symlink, TOCTOU & Permission Hardening):** `RotatingFileSink` SHALL pin its target directory via `open(..., O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)` (creating missing leaf directories with `0700`), execute all file opens, rotations, and deletions via `openat`/`renameat`/`unlinkat` with `O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC` and mode `0600` (overriding permissive `umask`), and verify `S_ISREG(st.st_mode) && st.st_nlink == 1` via `fstat` before writing.
23. **R-LOG-23 (`SweetBin` Total Deserialization & Bounds Safety):** Offline readers (`sweet analyze`, `sweet replay`) SHALL treat `.swbn` inputs as untrusted bytes: every chunk SHALL validate 64-bit checked length bounds (`payload_len <= max_chunk_bytes`, default `1 MiB`), verify mandatory CRC32C over `[chunk_type..payload_end)` before decoding, enforce strict forward progress (`aligned >= 40 && pos + aligned <= payload_len`), validate `callsite_id` and `static_ctx_id` against bounded dictionary tables (`MAX_CALLSITES = 65,536`, `MAX_LOG_FIELDS = 64`), and surface corrupt/truncated chunks as typed diagnostics with zero panics and zero unbounded allocations.
24. **R-LOG-24 (Signal-Handler Re-Fault & Concurrency Immunity):** The crash emergency handler (`UC-LOG-05`) SHALL execute on `sigaltstack` with `SA_RESETHAND`, serialize entry via an atomic `crash_latch`, verify per-frame commit tags and `.rodata` index bounds before dereferencing, cap loop iterations to fixed ring capacity, handle `EINTR`/short `write(2)` without blocking indefinitely on `O_NONBLOCK` descriptors, and re-raise default signal disposition so kernel core dumps remain accurate.

## Architectural review

### Producer and flusher (R-LOG-04–R-LOG-11, R-LOG-16)

- **Identity** — A registered callsite survives interest changes. Committed records retain producer order per core.
- **Authority** — Read current interest before encoding and omit secrets before publication. The flusher reads committed records only.
- **Ownership** — Each worker writes its ring. The flusher consumes self-contained records after publication.
- **Lifetime** — Lexical context can end after encoding. Reuse bytes only after consumption or independent copy. Resolve pending records under the shutdown budget before destroying rings.
- **Evidence (hypothetical counterexample)** — A delayed flush after scope exit prints a later request's bound field.

### File rotation (R-LOG-19, R-LOG-22, D6)

- **Identity** — A sealed segment remains distinct from the new active file even when the active pathname repeats.
- **Authority** — Use the pinned directory and validate each reopen before accepting writes.
- **Ownership** — The sink owns the active file and hands sealed segments to background processing.
- **Lifetime** — Rotate at a complete record boundary. Release a sealed segment only when delayed readers and compression have finished and retention allows removal.
- **Evidence (hypothetical counterexample)** — Rotation during a slow compression job causes the archive to contain records from the replacement file.

### DR-19 sink resources (D4, D5)

- **Identity** — A file sink identifies its current append target. Each UDP sink has one socket across messages. See the [live ledger](design.md#12-dr-19-regression-ledger) and [fix sequence](tasks.md).
- **Authority** — R-LOG-22 governs safe file opens. D5 permits one complete encoded line of at most 2048 bytes per datagram. Drop and count larger lines.
- **Ownership** — The file sink owns its persistent append descriptor. The UDP sink owns its socket across failed sends and accounts for its teardown.
- **Lifetime** — A failed open publishes no usable descriptor. Finish pending uses before closing a successfully acquired descriptor exactly once on replacement or teardown.
- **Evidence (hypothetical)** — Append twice to a seeded file without rotation and inject a short write. A reread or lost prefix would violate D4. A socket count that grows across failed sends would violate D5.
