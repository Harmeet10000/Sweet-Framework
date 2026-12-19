# Implementation Plan: Sweet Structured Logger ("Photon v2")

[Architectural review](requirements.md#architectural-review)

**Implementation held under [S1](../sweet-api-framework/mojo-stability.md) and [N1](../sweet-api-framework/native-migration.md).** Only specification, verification design and observation of existing artifacts are active. The target is Mojo `>=1.3.0,<1.4.0`. Per-API stable-marker evidence is required.

## Finalized 2026-12-19 (Asia/Kolkata) — DR-19 defect identities and order only

After migration and a working basic client, follow [the live DR-19 ledger](design.md#12-dr-19-regression-ledger) in this order. [R5 §3.1.3](../../../docs/research/05-observability.md) and [the original tasks](../../../docs/history/http-client-and-logger-enhancement/tasks.md) record the sources of the identifiers.

1. **Wave 1** — D4 file append, D5 persistent UDP socket and datagram cap.
2. **Wave 2** — D1 worker allocation, D2 SPSC queue, D3 background flusher, D9 real clock, D11 TRACE level, D12 source location, D10 test-only sink retention.
3. **Wave 3** — D6 file rotation, D7 suffix masking, D8 sampling.

These IDs and their sequence are the only finalized content here. No defect is marked fixed and no implementation gate is lifted.
[Wave 1](#wave-1--persistent-sinks) still needs integrated evidence for
D4 append preservation and D5 socket lifetime and datagram limits.

## Draft implementation and acceptance plan

Use [design §12](design.md#12-dr-19-regression-ledger) for the proposed regression tests. Photon checks P1–P12 and hardening checks H1–H6 support these tasks. Evidence from a standalone component cannot close a defect on the integrated path.

### Phase 0 — Admission

- [ ] **0.1** Record stable-marker evidence for affected primitives, including atomic memory ordering, alignment, clocks, SIMD, file and socket operations, `writev`, `fsync` and signal handling. Check S1, N1 and DR-19 prerequisites before implementation.

### Wave 1 — Persistent sinks

- [ ] **1.1 D4** Replace file re-read and rewrite with a persistent append fd. Apply R-LOG-22 safe opens from the first write. Test short writes and pre-existing data.
- [ ] **1.2 D5** Hold one UDP socket per sink, close it at teardown and count oversized drops above 2048 encoded bytes. Test both send errors and the size boundary.

### Wave 2 — Worker and flusher

- [ ] **2.1 D1** Lower callsite descriptors, atomic interest reload and static field masks. Stage a 40-byte header, static context ID, bounded inline context and permitted payload directly into preallocated storage. Check zero allocations and the `< 20 ns` p50 design target. Keep P1–P3 and P11 coverage for escaping, truncation, framing and secret omission.
- [ ] **2.2 D2** Implement the per-core SPSC publication protocol, 64-byte cursor separation, shadow cursors, `SKIP_TO_ZERO`, error reserve and post-format release. Cover P4/P5 with alignment assertions, forced wrap, cross-core soak, the TLA+ model and E3 sequence checks.
  - [ ] Keep cross-core consumption disabled until the E3 comparison in R-LOG-05 passes. If the reference cannot meet production requirements, hold the release.
- [ ] **2.3 D3** Wire the dedicated off-core flusher to the live pipeline and shared `WideEvent` output. Cover drop summaries, graceful drain, worker-private backtrace and emergency signal handling (P9/P10, H3/H5). Verify independent progress with idle workers and a bounded shutdown under sink failure.
- [ ] **2.4 D9** Refresh coarse wall time once per tick, maintain shared clock calibration and merge eligible ring heads without breaking FIFO. Test ties, clock steps, replay and idle cores (P12).
- [ ] **2.5 D11** Add TRACE and test all six levels through filtering, dynamic reload and compile-time stripping. Require pure, non-raising arguments. Use E2 to distinguish dead formatting code from eliminated argument evaluation.
- [ ] **2.6 D12** Carry source file and line through the static callsite table, exported catalog and rendered events.
- [ ] **2.7 D10** Restrict memory-accounting retention to tests. Check bounded production sink memory under sustained overload.

- [ ] **2.8 R-LOG-07** Combine individually valid fields at the aligned frame limit, then one byte past it. Inject length overflow. Require one drop per rejected record, no partial frame, an unchanged cursor and a clean drain of the next valid record.

### Wave 3 — Rotation, masking and sampling

- [ ] **3.1 D6** Rotate by rename and reopen. Test line and chunk boundaries, file retention, incremental compression, independent SweetBin v2 decoding and hostile paths (P6/P7, H4/H6).
- [ ] **3.2 D7** Honor `preserve_suffix` only for eligible fields. Apply static serializer chains in place and verify omission takes precedence for secret and denylisted fields.
- [ ] **3.3 D8** Test repeatable mixed sampling decisions at one callsite, per-core CSPRNG sampling and the tick-window policy independently. Preserve sampling metadata and ERROR/FATAL bypass.

### Phase 4 — Integrated acceptance

- [ ] **4.1** Expose the metrics in design §11. Run R5 E1 with one million enabled calls and two static plus two dynamic fields. Record the baseline and enforce zero worker allocations per call.
- [ ] **4.2** Run R5 E8 at ten times drain capacity for 60 seconds. Check worker p99, bounded memory, exact drop counts and post-load drain within the deadline. Include the P8 blackholed network sink case alongside healthy local sinks. Empty both rings, complete two records on sink A, and expire sink B halfway through its second record. Expect zero ring losses, zero drops on A and one incomplete delivery on B.
- [ ] **4.3** Complete the Photon and hardening suites in design §12, including 100k-case JSON differential fuzzing, TTY control injection and bounded context lifetime tests (H1/H2).
- [ ] **4.4** Compare matched workloads against Zap, Pino, Rust `tracing`/`slog` and Quill with at least one million events on 1/4/8/16 cores. Report worker p50/p99/p99.9, allocations, throughput and peak RSS with at most 3% standard deviation.

- [ ] Exercise D7 with one multibyte scalar, whole-field suffixes, invalid UTF-8 and the omission denylist. Inspect pre-flush bytes.
- [ ] Decode interleaved, rotated segments independently. Require v2 to report missing producer order and v3 to preserve identity across rotation and reject truncated prefixes.
