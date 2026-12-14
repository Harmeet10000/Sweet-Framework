# Requirements Document

> **Superseded by dedicated package specifications (2026-12-13).**
> This combined enhancement document has been split and upgraded into two dedicated, Constitution-v3.2.0-compliant specifications engineered for 10×–100× hot-path performance:
> - **HTTP Client:** [sweet-http-client/requirements.md](../sweet-http-client/requirements.md) and [design.md](../sweet-http-client/design.md) (Undici `dispatch` + fasthttp 0-alloc + Hyper/libcurl/Flare H1/H2/H3 + Platformatic coalescing + `CanonicalOpIR` typed outbound ops).
> - **Structured Logger ("Photon v2"):** [sweet-logger/requirements.md](../sweet-logger/requirements.md) and [design.md](../sweet-logger/design.md) (Quill/NanoLog deferred binary SPSC frontend → off-core TSC-merged Flusher + Uber Zap pre-baked `With(...)` prefix & tick-window sampler + Rust `tracing` `Callsite`/`Interest` + backtrace ring + NDJSON/SweetBin sinks).
>
> All ratified requirements (Reqs 1–28), R4/R5/R8b amendments, and defect fixes (`D1–D12`) below are preserved and expanded in those two authoritative packages. Retain this file for historical traceability.

## Introduction

**Release scope.** Follow [N1](../sweet-api-framework/native-migration.md). Build HTTP/1.1,
Mojo DNS and identity encoding first. HTTP/2, TLS, compression and their tests apply only
when the corresponding Mojo capability passes its gate. Reject unsupported requests
before sending bytes. Never advertise unavailable protocols or codecs.

This document specifies requirements for enhancing the Sweet web framework with production-grade HTTP client and structured logging components. The HTTP client will provide connection pooling, HTTP/1.1 pipelining, HTTP/2 multiplexing, and advanced features inspired by Undici and httpx. The logger will provide high-performance structured logging with asynchronous processing inspired by Pino and Zap.

## Glossary

- **HTTP_Client**: The HTTP client component responsible for making outbound HTTP requests
- **Connection_Pool**: Component managing reusable HTTP connections
- **DNS_Resolver**: Component resolving domain names to IP addresses with caching
- **Logger**: The structured logging component
- **Log_Sink**: Output destination for log messages (stdout, file, network)
- **Log_Worker**: Background thread processing log messages asynchronously
- **Request_Pipeline**: Queue of HTTP requests on a single connection
- **Connection_Multiplexer**: Component managing multiple concurrent requests on HTTP/2 connections
- **Interceptor**: Hook for modifying requests or responses
- **Child_Logger**: Logger instance inheriting context from parent logger
- **Log_Sampler**: Component filtering logs based on sampling rate
- **Arena_Allocator**: Memory allocator from Sweet framework for efficient allocation/deallocation

## Requirements

### Requirement 1: HTTP Connection Pooling

**User Story:** As a developer, I want connection pooling with automatic reuse, so that I can minimize connection overhead and improve performance

#### Acceptance Criteria

1. THE Connection_Pool SHALL maintain separate pools per **origin** = (scheme, host, port, proxy), not host-port; connections SHALL NOT be reused across origins (prevents cleartext/TLS confusion and proxy bleed) — **Amended:** 04-http-transport A1 / DR-17
2. WHEN a request is made, THE Connection_Pool SHALL reuse an idle connection if available
3. WHEN no idle connection exists, THE Connection_Pool SHALL create a new connection up to the maximum pool size
4. WHEN the maximum pool size is reached, THE Connection_Pool SHALL queue only within bounded worker and origin limits. Return PoolBusy on overflow, unlink cancelled waiters and apply the earlier of request and acquire deadlines
5. THE Connection_Pool SHALL enforce a **global** `max_connections` ceiling in addition to per-origin limits (httpx defaults: 100 total, 20 keepalive) — **Amended:** 04-http-transport A1 / DR-17
6. WHEN a connection error occurs, THE Connection_Pool SHALL remove the connection from the pool
7. THE Connection_Pool SHALL track connection lifecycle metrics (created, reused, closed, errors)
8. THE Connection_Pool SHALL record `scheme` and the negotiated protocol on each `Connection` and SHALL route via the ProtocolHandler
9. WHEN a pool has multiple connections per origin, THE Connection_Pool SHALL dispatch to the connection with the fewest outstanding requests (least-outstanding, memcached precedent); WHEN a connection is CONNECTING and a second request targets the same origin, THE client SHALL join the pending dial rather than opening a duplicate — **Amended:** 08b §3.1 A8b-3 / DR-17

### Requirement 2: HTTP/1.1 Pipelining

**User Story:** As a developer, I want HTTP/1.1 pipelining support, so that I can send multiple requests without waiting for responses

#### Acceptance Criteria

1. HTTP/1.1 pipelining SHALL be a configurable feature that is **disabled by default** (`ClientConfig.enable_pipelining = false`) and deferred until after the basic client works — **Amended:** 04-http-transport A2 / DR-05
2. WHERE pipelining is enabled, THE HTTP_Client SHALL only pipeline over connections whose remote is trusted (config-level trust attestation, mirroring Undici's warning) — **Amended:** 04-http-transport A2 / DR-05
3. THE HTTP_Client SHALL NOT pipeline requests after a non-idempotent request until its final response status is received (RFC 9112 §9.3.2) — **Amended:** 04-http-transport A2 / DR-05
4. THE HTTP_Client SHALL NOT pipeline immediately after re-establishing a failed pipelined connection (RFC 9112 §9.3.2 TCP-reset-replay guard) — **Amended:** 04-http-transport A2 / DR-05
5. WHEN the server sends Connection close header, THE HTTP_Client SHALL not pipeline additional requests on that connection
6. WHERE pipelining is enabled, THE HTTP_Client SHALL use a bounded-in-flight queue (`max_inflight`, default 5, Kafka precedent) with per-request completion slots and strict FIFO matching per [RFC 9112 §9.2](https://www.rfc-editor.org/rfc/rfc9112.html#section-9.2). Informational responses do not advance the queue. A cancelled sent slot remains until its final response drains or the connection is closed. Exclude upgrades from pipelining. On any response-ordering desync, THE client SHALL destroy-and-rekey the connection, failing already-sent requests (server may have processed them) and retrying not-yet-written requests on a new connection only if idempotent — **Amended:** 08b §3.1 A8b-2 / DR-17
7. THE HTTP_Client SHALL coalesce consecutive request writes per connection and submit them as one reactor write operation (linked SQE chains or a single staged buffer); THE flush point SHALL be configurable (`flush_mode: 'immediate' | 'loop_tick'`, default `'immediate'`), and THE client SHALL export writes/flushes counters whose ratio is the coalescing factor — **Amended:** 08b §3.1 A8b-1 / DR-17

### Requirement 3: HTTP/2 Support

**User Story:** As a developer, I want HTTP/2 support with request multiplexing, so that I can maximize connection efficiency

#### Acceptance Criteria

1. THE HTTP_Client SHALL negotiate HTTP/2 via ALPN during TLS handshake (offering `["h2","http/1.1"]` and selecting handlers by the negotiated protocol)
2. WHEN HTTP/2 is negotiated, THE Connection_Multiplexer SHALL send multiple concurrent requests on a single connection
3. THE Connection_Multiplexer SHALL respect server SETTINGS_MAX_CONCURRENT_STREAMS limit
4. WHEN a PUSH_PROMISE frame is received, THE HTTP_Client SHALL reset the stream (RST_STREAM) and count it in metrics — it SHALL NOT surface pushed responses (industry behavior: Chrome 106/Firefox 132 removed push) — **Amended:** 04-http-transport A3 / DR-06
5. THE Connection_Multiplexer SHALL implement flow control per stream and per connection, with default per-stream and connection receive windows of ≥ 4 MB (Go `transportDefaultStreamFlow`), configurable — **Amended:** 04-http-transport A3 / DR-06
6. WHEN a GOAWAY frame is received, THE Connection_Multiplexer SHALL retry non-started streams on another connection (GOAWAY `last_stream_id` semantics), not merely stop creating streams — **Amended:** 04-http-transport A3 / DR-06
7. G-H2 SHALL require a Mojo implementation with independent interoperability and differential fuzz tests covering HPACK table limits, Huffman errors, stream and connection flow control, and bounded resource use. Enable ALPN only with a reviewed Mojo TLS provider.

### Requirement 4: Request and Response Streaming

**User Story:** As a developer, I want to stream request and response bodies, so that I can handle large payloads efficiently

#### Acceptance Criteria

1. THE HTTP_Client SHALL accept streaming request bodies via callback or iterator interface
2. THE HTTP_Client SHALL provide streaming response bodies via callback or iterator interface
3. WHEN streaming a request, THE HTTP_Client SHALL use chunked transfer encoding for HTTP/1.1
4. WHEN streaming a response, THE HTTP_Client SHALL process chunks as they arrive without buffering the entire body
5. THE HTTP_Client SHALL support backpressure for both request and response streams

### Requirement 5: Configurable Timeouts

**User Story:** As a developer, I want configurable timeouts at all levels, so that I can prevent hanging requests

#### Acceptance Criteria

1. THE HTTP_Client SHALL support the full timeout ladder, per request and per client: `connect_timeout`, `tls_handshake_timeout`, `response_header_timeout`, `dns_timeout`, `read_timeout` (stall: time between data chunks), `pool_acquire_timeout` (queue time for a pooled slot), and `total_timeout` — **Amended:** 04-http-transport A4 / DR-17
2. THE `total_timeout` SHALL cover connection establishment, all redirects, TLS, and reading the response body (Go `Client.Timeout` semantics) — **Amended:** 04-http-transport A4 / DR-17
3. THE client SHALL implement the ladder as a single absolute deadline bounded by the parent operation deadline, created at request start and propagated through redirects/retries; each layer checks `now < deadline` — **Amended:** 04-http-transport A4 / DR-17
4. On timeout, detach the waiter. Remove queued acquisitions without closing a connection. Cancel a shared dial only after its last waiter leaves. Retire an HTTP/1.1 connection if it cannot be drained within budget. In HTTP/2 cancel the affected stream unless the transport itself failed — **Amended:** 04-http-transport A4 / DR-17

### Requirement 6: DNS Caching

**User Story:** As a developer, I want DNS caching with TTL support, so that I can reduce DNS lookup overhead

#### Acceptance Criteria

1. THE DNS_Resolver SHALL cache DNS lookup results with TTL from DNS response
2. WHEN a cached entry exists and is not expired, THE DNS_Resolver SHALL return the cached result
3. WHEN a cached entry is expired, THE DNS_Resolver SHALL perform a new lookup
4. THE DNS_Resolver SHALL support configurable maximum cache size
5. WHEN the cache is full, THE DNS_Resolver SHALL evict the least recently used entry
6. Cache positive answers and eligible NXDOMAIN or NODATA responses. Never cache timeouts, cancellation, malformed replies or transient server failures as absence.
7. THE DNS_Resolver SHALL return the full ordered address list and the client SHALL race address families per RFC 8305 Happy Eyeballs (Resolution Delay 50 ms; Connection Attempt Delay 250 ms default; MUST NOT start a subsequent attempt within 10 ms; minimum delay 100 ms; maximum 2 s) — **Amended:** 04-http-transport A5 / DR-17
8. For eligible negative answers use the minimum of SOA TTL, SOA MINIMUM and five minutes. Skip caching without a usable SOA or at TTL zero. Scope NXDOMAIN to name and class, NODATA to name, type and class, within one resolver configuration ([RFC 2308 §5](https://www.rfc-editor.org/rfc/rfc2308.html#section-5)).
9. Refresh expired entries by default. Optional stale-while-revalidate requires a finite configured window, positive answers only and one bounded refresh per key.
10. V1 SHALL use Mojo DNS with nonblocking UDP, TCP on truncation and the [N1 resolver tests](../sweet-api-framework/native-migration.md#dns-and-reactor). Document the hosts and resolver configuration subset. Exclude NSS modules and blocking lookup fallbacks.

### Requirement 7: Retry Logic with Backoff

**User Story:** As a developer, I want automatic retry with exponential backoff, so that I can handle transient failures

#### Acceptance Criteria

1. THE HTTP_Client SHALL support configurable maximum retry attempts
2. THE HTTP_Client SHALL retry on connection errors and configurable HTTP status codes
3. WHEN retrying, THE HTTP_Client SHALL use exponential backoff with configurable base delay and maximum delay
4. WHEN jitter is enabled, THE RetryPolicy SHALL use **full jitter**: `delay = random_between(0, min(max_delay, base_delay · 2^attempt))` (AWS Brooker); the current deterministic `attempt % (jitter+1)` offset is a bug — it is request-correlated and does not decorrelate a herd — **Amended:** 04-http-transport A6 / DR-17
5. THE HTTP_Client SHALL not retry non-idempotent requests (POST, PATCH) by default
6. WHERE retry is enabled for non-idempotent requests, THE HTTP_Client SHALL only retry if explicitly configured
7. THE client SHALL enforce a **retry budget** per origin: concurrent or in-window retries ≤ 20% of requests (Finagle/Envoy precedent) with a minimum floor of 3 retries and per-origin reset; retried requests SHALL count against the budget of the new attempt too — **Amended:** 04-http-transport A6 / DR-17
8. Subject to policy, deadline and budget, THE client MAY retry idempotent methods (GET/HEAD/OPTIONS/TRACE/PUT/DELETE) on connection failure **before any response bytes are received**; it SHALL NOT retry after partial response receipt unless the app opts in (RFC 9110 §9.2.2) — **Amended:** 04-http-transport A6 / DR-17
9. WHERE an `Idempotency-Key` header is present on POST/PATCH, THE client MAY retry that request per the idempotency contract — **Amended:** 04-http-transport A6 / DR-17

10. Every retry requires a replayable body, an active waiter and time for both backoff and the next attempt. An idempotency key requires a known server deduplication contract. Do not replay a consumed stream or a response already delivered to application code.
11. Expose typed acquisition, transport, timeout, protocol and response failures. Consume the worker clock and jitter source through explicit ports so tests can advance time deterministically.

### Requirement 8: Request and Response Interceptors

**User Story:** As a developer, I want request and response interceptors, so that I can add cross-cutting concerns like authentication and logging

#### Acceptance Criteria

1. THE HTTP_Client SHALL support registering multiple request interceptors
2. THE interceptor chain SHALL run per request with a request-scoped context (metadata) so interceptors can attach tracing fields without mutating the Request body — **Amended:** 04-http-transport A7 / DR-17
3. THE HTTP_Client SHALL execute request interceptors in registration order before sending requests
4. THE HTTP_Client SHALL support registering multiple response interceptors
5. THE HTTP_Client SHALL execute response interceptors in registration order after receiving responses
6. THE Interceptor SHALL modify request or response objects
7. THE Interceptor SHALL abort the request and return an error
8. WHEN an interceptor returns an error, THE HTTP_Client SHALL not execute subsequent interceptors

### Requirement 9: Synchronous and Asynchronous APIs

**User Story:** As a developer, I want both sync and async APIs, so that I can choose the appropriate model for my use case

#### Acceptance Criteria

1. THE HTTP_Client SHALL provide synchronous methods that block until completion; the sync API SHALL NOT block a reactor core — it SHALL submit work to the reactor and park the calling thread on a completion slot (futex/condvar) that the reactor signals on completion (Seastar alien-threads pattern) — **Amended:** 04-http-transport A8 / DR-17
2. THE HTTP_Client SHALL provide nonblocking submission returning a bounded completion ticket or immediate refusal
3. THE HTTP_Client SHALL use the same underlying connection pool for both sync and async requests; both APIs SHALL acquire from the same per-core-sharded pool — a sync call from thread T uses the pool shard of T's core, with no cross-core pool locking — **Amended:** 04-http-transport A8 / DR-17
4. The worker SHALL advance an explicit operation state from readiness and deadline events. Defer native awaitables under [S1](../sweet-api-framework/mojo-stability.md)
5. WHEN the caller runs on a non-reactor thread (library usage), THE sync API SHALL use the shared pool via its shard's completion ring; a `block_in_place`-style in-core blocking shim is **forbidden** (tokio evidence: panics on current-thread runtimes; sweet cores are exactly current-thread runtimes) — **Amended:** 04-http-transport A8 / DR-17

### Requirement 10: High-Performance Structured Logging

**User Story:** As a developer, I want high-performance structured logging, so that I can log extensively without impacting application performance

#### Acceptance Criteria

1. THE Logger SHALL write log messages as NDJSON bytes directly into fixed wire slots (master design Component 11 §11.1) and SHALL NOT construct Dict, LogEntry, or intermediate String objects on the hot path
2. THE Logger SHALL measure allocations per log call in committed benchmarks; THE target SHALL be 0 heap allocations per call for enabled levels (Req 26.1 becomes an assertion, not a study)
3. THE Logger SHALL support six levels (TRACE, DEBUG, INFO, WARN, ERROR, FATAL) matching master design Component 11
4. WHEN compile-time stripping is enabled, THE Logger SHALL eliminate the formatting body of stripped calls (`comptime if`), and arguments SHALL be pure per the documented purity contract (no side effects, no raising; verified by the E2 binary-diff experiment, not assumed)
5. THE Logger SHALL include timestamp (coarse cached clock), level, message, structured fields, and source location (via callsite metadata) in each entry
6. THE Logger SHALL not block the calling thread when writing logs

**Amended:** 05-observability L-1 / DR-18 — pointer-based `.bind()` context is superseded: dynamic values are copied into wire slots (INV-L1/L2); only process-lifetime comptime-static callsite bytes may be borrowed.

### Requirement 11: Asynchronous Logging

**User Story:** As a developer, I want asynchronous logging with background processing, so that logging does not block my application

#### Acceptance Criteria

1. THE Log_Queue SHALL be a fixed-slot SPSC ring buffer per producer core; slots SHALL be pre-allocated at startup and reused (Disruptor model)
2. Multi-core mode SHALL use a dedicated Mojo Flusher pinned to a flusher core. In single-core mode Phase 3 may flush nonblocking sinks directly. Offload blocking writes to a bounded Mojo worker. Optional direct io_uring follows N1.
3. WHEN the ring is full, THE Logger SHALL drop the record and increment a per-core `dropped` counter (drop mode, default) or apply bounded backpressure (block mode restricted to off-reactor callers)
4. THE Logger SHALL expose dropped counts and queue depth as self-metrics (sweet-observability M9) in addition to the existing accessor
5. THE framework SHALL provide a shutdown drain: on exit, the flusher drains rings within a bounded deadline; any residual records are counted as dropped; a shutdown guard SHALL be held for program lifetime (WorkerGuard precedent, tracing-appender issue #1120)
6. WHEN flushing, `flush()` on parent or child SHALL drain the same shared pipeline and SHALL be best-effort, never raising

**Amended:** 05-observability L-2 / DR-18 — fixed-slot SPSC ring per producer core; dedicated Flusher; drop mode default + counters; shutdown drain with deadline + guard.

### Requirement 12: Child Loggers with Context Inheritance

**User Story:** As a developer, I want child loggers that inherit context, so that I can add request-specific fields without repeating them

#### Acceptance Criteria

1. THE Logger SHALL support creating child loggers
2. THE Child_Logger SHALL inherit all fields from the parent logger
3. THE Child_Logger SHALL add additional fields without modifying the parent
4. THE Child_Logger SHALL use the same Log_Worker as the parent
5. THE Child_Logger SHALL respect the parent log level unless explicitly overridden

### Requirement 13: Custom Serializers for Sensitive Data

**User Story:** As a developer, I want custom serializers for sensitive fields, so that I can redact or mask sensitive information in logs

#### Acceptance Criteria

1. THE Logger SHALL support registering custom serializers for specific field names or types
2. WHEN a field has a custom serializer, THE Logger SHALL use it instead of default serialization
3. THE Logger SHALL provide built-in serializers for common sensitive data (passwords, tokens, credit cards)
4. THE Logger SHALL support serializer chaining for complex transformations
5. THE serializer chain SHALL match on field keys via the static callsite table (no per-call string compares against registered names where comptime matching suffices)
6. THE built-in serializers SHALL honor `preserve_suffix` (the current implementation returns the replacement prefix unconditionally — defect D7 fix)
7. THE serializer SHALL operate on slot bytes in place (masking during serialization), not on copies

**Amended:** 05-observability L-3 / DR-18 — callsite-table matching, `preserve_suffix` honored (D7), in-place slot-byte masking.

### Requirement 14: Multiple Log Sinks

**User Story:** As a developer, I want to write logs to multiple destinations, so that I can send logs to different systems simultaneously

#### Acceptance Criteria

1. THE Logger SHALL support registering multiple Log_Sink instances
2. THE Logger SHALL write each log message to all registered sinks
3. THE Log_Sink SHALL support stdout, file, and network destinations
4. WHEN a sink write fails, THE Logger SHALL continue writing to other sinks
5. THE Logger SHALL track write errors per sink

### Requirement 15: Log Sampling

**User Story:** As a developer, I want log sampling for high-throughput scenarios, so that I can reduce log volume while maintaining visibility

#### Acceptance Criteria

1. WHERE sampling is enabled, THE Log_Sampler SHALL sample log messages based on configured rate
2. THE Log_Sampler SHALL always log messages at Error and Fatal levels regardless of sampling rate
3. THE deterministic sampler SHALL derive its basis from a stable hash of the callsite id (template identity), not message length; the random sampler SHALL use the per-core CSPRNG, not level arithmetic — **Amended:** 05-observability L-4 / DR-18 (defect D8 fix)
4. THE Log_Sampler SHALL include sampling metadata in sampled messages

### Requirement 16: HTTP Client Performance Benchmarking

**User Story:** As a developer, I want comprehensive performance benchmarks, so that I can verify the client meets performance targets

#### Acceptance Criteria

1. THE HTTP_Client SHALL include benchmarks measuring requests per second for various scenarios
2. THE HTTP_Client SHALL include benchmarks measuring latency percentiles (p50, p95, p99)
3. THE HTTP_Client SHALL include benchmarks comparing connection pooling vs no pooling
4. THE HTTP_Client SHALL include benchmarks comparing HTTP/1.1 vs HTTP/2
5. THE HTTP_Client SHALL include memory allocation profiling benchmarks
6. THE benchmark suite SHALL include reqwest and Go `net/http` as reference client targets — **Amended:** 04-http-transport A9 / DR-17
7. Benchmark scalar Mojo parsing and optional SIMD over the same request and response corpus. Apply G-PARSE to end-to-end results.
8. THE benchmark suite SHALL include a per-request allocation-count assertion (0 allocations on the warm path), per the A8b-8 methodology (docs/research/08b §3.4) — **Amended:** 04-http-transport A9 / DR-17

### Requirement 17: Logger Performance Benchmarking

**User Story:** As a developer, I want comprehensive logger benchmarks, so that I can verify the logger meets performance targets

#### Acceptance Criteria

1. THE Logger SHALL include benchmarks measuring log throughput (messages per second)
2. THE Logger SHALL include benchmarks measuring logging latency impact on caller
3. THE Logger SHALL include benchmarks comparing synchronous vs asynchronous logging
4. THE Logger SHALL include memory allocation profiling benchmarks
5. THE Logger SHALL include benchmarks with varying message sizes and field counts

### Requirement 18: HTTP Client Connection Lifecycle Testing

**User Story:** As a developer, I want comprehensive connection lifecycle tests, so that I can ensure proper connection management

#### Acceptance Criteria

1. THE HTTP_Client SHALL include tests verifying connection reuse
2. THE HTTP_Client SHALL include tests verifying idle connection cleanup
3. THE HTTP_Client SHALL include tests verifying connection pool limits
4. THE HTTP_Client SHALL include tests verifying connection error handling
5. THE HTTP_Client SHALL include tests verifying graceful shutdown with active connections

### Requirement 19: HTTP Client Concurrency Testing

**User Story:** As a developer, I want concurrency tests under high load, so that I can ensure thread safety and performance under stress

#### Acceptance Criteria

1. THE HTTP_Client SHALL include tests with concurrent requests from multiple threads
2. THE HTTP_Client SHALL include tests verifying no connection pool corruption under concurrent access
3. THE HTTP_Client SHALL include tests measuring performance degradation under increasing concurrency
4. THE HTTP_Client SHALL include tests verifying proper cleanup when requests are cancelled

### Requirement 20: Logger Concurrency Testing

**User Story:** As a developer, I want logger concurrency tests, so that I can ensure thread safety under high load

#### Acceptance Criteria

1. THE Logger SHALL include tests with concurrent logging from multiple threads
2. THE Logger SHALL include tests verifying no message corruption or loss under concurrent access
3. THE Logger SHALL include tests verifying proper queue behavior when full
4. THE Logger SHALL include tests measuring throughput under increasing concurrency

### Requirement 21: HTTP Client Property-Based Testing

**User Story:** As a developer, I want property-based tests for the HTTP client, so that I can verify correctness across a wide range of inputs

#### Acceptance Criteria

1. THE HTTP_Client SHALL include property tests verifying request-response round-trip correctness
2. THE HTTP_Client SHALL include property tests verifying connection pool invariants (connections created equals connections destroyed)
3. THE HTTP_Client SHALL include property tests verifying retry logic with various failure patterns
4. THE HTTP_Client SHALL include property tests verifying timeout behavior with various delays

### Requirement 22: Logger Property-Based Testing

**User Story:** As a developer, I want property-based tests for the logger, so that I can verify correctness across a wide range of inputs

#### Acceptance Criteria

1. THE Logger SHALL include property tests verifying all logged messages are eventually written (no loss)
2. THE Logger SHALL include property tests verifying message ordering is preserved
3. THE Logger SHALL include property tests verifying child logger context inheritance
4. THE Logger SHALL include property tests verifying serialization round-trip for structured fields

### Requirement 23: HTTP Client Integration Testing

**User Story:** As a developer, I want integration tests with real servers, so that I can verify end-to-end functionality

#### Acceptance Criteria

1. THE HTTP_Client SHALL include integration tests against a real HTTP/1.1 server
2. THE HTTP_Client SHALL include integration tests against a real HTTP/2 server
3. THE HTTP_Client SHALL include integration tests verifying TLS handshake and certificate validation
4. THE HTTP_Client SHALL include integration tests verifying redirect following
5. THE HTTP_Client SHALL include integration tests verifying compression (gzip, deflate, brotli)

### Requirement 24: Logger Integration Testing

**User Story:** As a developer, I want integration tests with real sinks, so that I can verify end-to-end functionality

#### Acceptance Criteria

1. THE Logger SHALL include integration tests writing to real files
2. THE Logger SHALL include integration tests writing to network sinks
3. THE Logger SHALL include integration tests verifying log rotation behavior
4. THE Logger SHALL include integration tests verifying graceful shutdown and flush

### Requirement 25: HTTP Client Memory Profiling

**User Story:** As a developer, I want memory profiling for the HTTP client, so that I can identify and eliminate memory leaks

#### Acceptance Criteria

1. THE HTTP_Client SHALL include memory profiling tests measuring allocations per request
2. THE HTTP_Client SHALL include memory profiling tests verifying no memory leaks over extended operation
3. THE HTTP_Client SHALL include memory profiling tests measuring connection pool memory overhead
4. THE HTTP_Client SHALL include memory profiling tests measuring peak memory usage under load

### Requirement 26: Logger Memory Profiling

**User Story:** As a developer, I want memory profiling for the logger, so that I can verify minimal allocation design

#### Acceptance Criteria

1. THE Logger SHALL include memory profiling tests measuring allocations per log message
2. THE Logger SHALL include memory profiling tests verifying arena allocator reuse
3. THE Logger SHALL include memory profiling tests measuring queue memory overhead
4. THE Logger SHALL include memory profiling tests measuring peak memory usage under load

### Requirement 27: Sink Transport Correctness

**User Story:** As an operator, I want log sinks to behave correctly under load and rotation, so that log data is not lost or leaked.

#### Acceptance Criteria

1. THE file sink SHALL append via a persistent fd; it SHALL NOT re-read the file to write (defect D4 fix — O(n²) I/O, data loss)
2. THE network sink SHALL hold one persistent UDP socket for its lifetime and SHALL close it at core teardown (defect D5 fix — fd leak); datagrams SHALL be capped at 2048 bytes (RFC 5426) with oversized lines dropped and counted
3. WHEN rotation is in-process, rotation SHALL rename and reopen; it SHALL never truncate the active file in place (defect D6 fix — data loss)
4. THE memory-accounting sink SHALL be test-only and SHALL NOT retain entries in production configurations (defect D10 fix — unbounded memory)

**Amended:** 05-observability L-5 / DR-18 (new requirement; fixes D4/D5/D6/D10 from the R5 §3.1.3 defect ledger).

### Requirement 28: Logger Self-Observability

**User Story:** As an operator, I want the logger to expose its own health metrics, so that log dropage and sink failures are visible.

#### Acceptance Criteria

1. THE Logger SHALL expose: `dropped_total` (per core and sum), `queue_depth`, `sink_error_total{sink}`, `dropped_oversized_total`, and `flush_lag_ms` (last drain age) — as metrics per the sweet-observability spec M9
2. WHEN a request context carries trace context, THE Logger SHALL attach `trace_id` and `span_id` to every request-path log line automatically (sweet-observability T8)
3. A failing sink SHALL be tripped to `unavailable` (fail-fast, skip writes, periodic health probe) and SHALL never propagate an error to the logging caller or panic

**Amended:** 05-observability L-6 / DR-18 (new requirement).
