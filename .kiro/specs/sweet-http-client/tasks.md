# Implementation Plan: Sweet HTTP Client

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) & [N1](../sweet-api-framework/native-migration.md) · implementation held.** Only specification, external verification design, and observation of existing artifacts are active until per-API Mojo `>=1.3.0,<1.4.0` stable-marker evidence clears.

---

## Execution Order & Gate Discipline

Every task below is ordered by dependency and gated by falsifying verification evidence before promotion to the next phase.

### Phase 0 — S1 Stable-API Audit & `CanonicalOpIR` Lowering
- [ ] **0.1 Enumerate & audit Mojo 1.3.0 APIs:** Record stable-marker evidence for `Pointer` and its operations, fixed arrays, SIMD, atomics, nonblocking Linux sockets, `epoll`, `clock_gettime`, `getrandom`, and `futex`.
- [ ] **0.2 Implement `ClientEndpointSpec` & `OriginId` registry:** Lower outbound `CanonicalOpIR` declarations in `AppPlan.freeze()` into `.rodata` wire templates, `PatchTable`, and `UInt16` `OriginId`s; reject unbounded configs or held capabilities (`SW302`).
- [ ] **0.3 Offline AX projection:** Emit deterministic JSON for `sweet inspect` covering effects, replay safety, timeout ladder, budgets, and verification selectors.

### Phase 1 — Core-Local Memory, Slots & Flat Dispatch FSM (Tier-0 Correctness Baseline)
- [ ] **1.1 Core-local `SlotPool` & `GenerationalHandle`:** Implement `ClientReqSlot` (128 B), `OriginPoolHeader` (64 B, `idle_bitmask` + `cttz`), `HeadroomTxSlab` (128 B headroom), and `BodyLease` (32 B).
- [ ] **1.2 Sans-I/O HTTP/1.1 response parser & framing validator:** Incremental scalar parser rejecting duplicate/conflicting `Content-Length`/`Transfer-Encoding`, CR/LF injection, and oversized headers/bodies before growth.
- [ ] **1.3 Flat Dispatch FSM & mandatory `BodyLease` disposition:** Implement §13.1 transitions, `consume()`/`discard()` bounded drain, and exactly-once finalizer across success, error, timeout, cancel, peer reset, and shutdown.
- [ ] **1.4 Falsifiers:** Property tests for `INV-M1..M8`, stale-generation rejection, zero unread-H1-connection reuse, and leak-free Valgrind/allocator-hook runs.

### Phase 2 — Nonblocking Mojo DNS, `PendingDial` & RFC 8305 Happy Eyeballs
- [ ] **2.1 Pure-Mojo nonblocking DNS resolver:** UDP query + TCP retry on truncation, TXID/tuple/question validation, compression-pointer loop guards, positive TTL + RFC 2308 negative SOA caching, optional positive-only SWR.
- [ ] **2.2 `PendingDial` join & RFC 8305 address-family race:** Implement §13.2 FSM (50 ms resolution / 250 ms attempt / 10 ms floor / 2 s cap); partial waiter cancellation vs. last-waiter dial abort.
- [ ] **2.3 Falsifiers:** Scripted adversarial nameserver tests (spoofed TXID, truncated replies, malformed pointers, zero-TTL SOA, transient SERVFAIL never negative-cached).

### Phase 3 — Resilience, Streaming, Redirects, Cookies & Sync/Async Bridge
- [ ] **3.1 Absolute deadline ladder & effect-derived resilience:** Full-jitter retry (`TestClock`/`TestRandom`), 20% per-origin budget (per-core floor `1`, nested product cap `<= 4`), `replay_safe`-gated `Hedge(delay_ms)`, per-origin bulkhead, SPSC circuit breaker, and GET `SingleFlight` (`min(waiter_deadlines)`).
- [ ] **3.2 Pull streaming & bounded decompression:** Backpressure-driven `BodyLease` chunks, `max_response_body_bytes` (16 MiB), `max_decompressed_bytes` (16 MiB), and `max_encoding_layers = 5` zip-bomb stops.
- [ ] **3.3 Redirects, cookies & optional RFC 9111 cache:** RFC 3986 redirect resolution with cross-origin `Authorization`/`Cookie`/`Proxy-Authorization` stripping; explicit RFC 6265 jar; opt-in bounded cache.
- [ ] **3.4 Sync/Async bridge:** 256 B `PendingSlot` park + pre-park `RequestArena` reset for in-worker async; bounded SPSC inbox + futex wake for off-reactor sync callers (zero `block_in_place`).

### Phase 4 — Tier-1 Fast Paths & Capability-Gated Protocols
- [ ] **4.1 Write coalescing & opt-in H1 pipelining:** `flush_mode: immediate | loop_tick`, `writes/flushes` counters, trusted-origin-only bounded FIFO (`max_inflight = 5`), desync destroy-and-rekey.
- [ ] **4.2 Pure-Mojo TLS & ALPN (`G-TLS`):** Peer/hostname verification, ALPN `["h2", "http/1.1"]`, replay-safe-only 0-RTT; zero silent cleartext downgrade.
- [ ] **4.3 HTTP/2 multiplexing (`G-H2`) & HTTP/3 QUIC (`G-H3`):** `StreamSlab`, 4–16 MiB BDP flow control, `PUSH_PROMISE -> RST_STREAM(REFUSED_STREAM)`, `GOAWAY` unprocessed-stream retry, nonblocking H3/H2 dial race with immediate loser cancellation.

### Phase 5 — Telemetry, Diagnostics & Comparative Benchmarks
- [ ] **5.1 Metrics, `WideEvent` & `SW401–SW406` detectors:** Export §17.1 counters/histograms and attach `[fr_start_seq..fr_end_seq]` Flight-Recorder slices on slow/failed outbound calls.
- [ ] **5.2 Graceful shutdown & chaos suite:** Verify §17.2 drain sequence under `SIGTERM`, partial writes, peer resets, and brownouts.
- [ ] **5.3 Matched comparative benchmark gate (§8.2):** `>= 10^5` completions or calibrated-peak open-loop against `httpx`, Go `net/http`, `fasthttp`, `Undici`, and `reqwest` (`<= 3%` stdev, full p50..p99.999 + allocations/op + peak RSS).

## Pending integration and measurement under existing gates

- [ ] Exercise live requests across same-host scheme, proxy and TLS-profile changes, missing pipeline trust, pool/TLS/header expiry and full-jitter budget exhaustion. Require distinct pools, refusal without trust, one deadline and actual retry admission through the budget.
- [ ] Exercise both sides and equality of H2/H3 GOAWAY boundaries, missing final boundary, uncertain mutation, consumed body and exhausted deadline. Check attempt counts and destination.
- [ ] Compare at least two concurrent synchronous callers per worker against async submission. Inject cancellation and deadline races, require worker progress and refusal of in-worker blocking. Measure wake delay, owner and waiter time and CPU per completion.
- [ ] Compare family racing with sequential dial under broken IPv4, broken IPv6 and delayed answers. Report connect tails, extra attempts and loser retirement. Use the [server loaded latency protocol](../sweet-server/design.md#loaded-latency) for window and transport claims.
