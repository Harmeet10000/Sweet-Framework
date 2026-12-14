# Implementation Plan: Sweet Structured Logger ("Photon v2")

**[S1](../sweet-api-framework/mojo-stability.md) & [N1](../sweet-api-framework/native-migration.md) · implementation held.** Only specification, verification design, and observation of existing artifacts are active until per-API Mojo `>=1.2.0,<1.3.0` stable-marker evidence clears.

Execution strictly preserves the ratified **DR-19 defect-closure order (`D4/D5 -> D1-D3/D9-D12 -> D6-D8`)**.

---

### Phase 0 — S1 Stable-API Audit & Compile-Time Callsite Registry
- [ ] **0.1 Audit Mojo 1.2.0 primitives:** Stable-marker evidence for `Atomic` acquire/release/relaxed, 64 B alignment, `rdtsc`/`cntvct_el0`, `SIMD[DType.uint8, 32]`, `writev(2)`, `rename(2)`, `fsync(2)`, and `sigaltstack`.
- [ ] **0.2 `.rodata` `CallsiteDescriptor` & `Interest` table:** Implement compile-time callsite registration, `COMPTIME_MIN_LEVEL` dead-code elimination, `@secret` bitmask lowering from `CanonicalOpIR`, and atomic `Interest` reload (`UC-LOG-04`).

### Phase 1 — Memory Safety & Shadow-Cursor SPSC Core (`D4`, `D5`)
- [ ] **1.1 64 B-padded `CoreLogRing`:** Implement `CL0`/`CL1` shadow-cursor batching, `SKIP_TO_ZERO` (`0xFFFF_FFFF`) contiguous wraparound, and `error_reserve_bytes` protection (§6).
- [ ] **1.2 `LogRecordFrame` binary serializer (worker hot path):** 40 B header + aligned raw primitives + `PrebakedContext` 4-byte `context_ref`; verify **0 heap allocations** and `< 20 ns` `[design]` hot-path staging.
- [ ] **1.3 Falsifiers (`D4/D5`):** Static cache-line alignment assertions, SPSC wraparound property tests, multi-core soak under TSAN/Valgrind, and TLA+ ring-wraparound model check.

### Phase 2 — Off-Core `Flusher`, SIMD Escaping, Ordering & Redaction (`D1–D3`, `D9–D12`)
- [ ] **2.1 Off-core `Flusher` & k-way min-heap merge:** Drain all worker rings, merge by `tsc_raw`, calibrate `(rdtsc, CLOCK_REALTIME)` every 100 ms with Hinnant `DateCache` (`D12`).
- [ ] **2.2 SIMD RFC 8259 NDJSON encoder & `SweetBin` v2 container:** 32 B/iter SIMD JSON escaping (`D1`), UTF-8 boundary-safe truncation (`D2`), `@secret` redaction (`D11`), and `SweetBin` CRC32C chunks (§7).
- [ ] **2.3 Drop accounting, Zap sampler & graceful shutdown:** Synthetic `log.dropped` recovery records (`D9`), zero-atomic coarse-tick `(first_N, thereafter_M)` sampler, `Draining` FSM (`D10`), and async-signal-safe `BacktraceRing` + `FlightRecorder` emergency flush (`UC-LOG-05`).
- [ ] **2.4 Falsifiers (`D1–D3`, `D9–D12`):** 100k-case RFC 8259 differential fuzz test, UTF-8 boundary truncation suite, `emitted + dropped == attempted` invariant test, `SIGTERM` zero-loss drain test, and secret-absence audit.

### Phase 3 — Production Sinks & Isolation (`D6–D8`)
- [ ] **3.1 `StdoutSink` & `RotatingFileSink`:** 64 KiB coalesced `writev()`, line-preserving atomic `rename` rotation (`D6`), and hard `file_max_bytes * (max_files + 1)` retention ceiling (`D7`).
- [ ] **3.2 Bounded `NetworkSink` & `WideEvent` unified I/O:** Nonblocking bounded remote sink with `Degraded` FSM isolation (`D8`) and shared `Flusher` emission for `sweet-observability` `WideEvent`s.
- [ ] **3.3 Falsifiers (`D6–D8`):** 100-rotation concurrency test, disk-ceiling test, and blackholed-network-sink isolation test verifying zero latency regression on `StdoutSink` or worker cores.

### Phase 4 — Observability & Comparative Benchmark Gate
- [ ] **4.1 Self-monitoring metrics:** Export all `sweet_log_*` counters/gauges/histograms (§11).
- [ ] **4.2 Comparative benchmark gate:** Matched structured-logging workload (`>= 10^6` events, 1/4/8/16 cores) against Uber Zap, Pino, Rust `tracing`/`slog`, and Quill (`<= 3%` stdev, worker-core p50/p99/p99.9 ns/log, 0 allocs/op, end-to-end throughput, peak RSS).
