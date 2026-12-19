# Requirements: Sweet HTTP/2

**Status:** Normative design requirements; Mojo implementation held by S1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`.
**Authority:** Sweet Constitution; [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Execution Model](../sweet-api-framework/execution-model.md); [Sweet Memory](../sweet-memory/design.md).
**Scope:** HTTP/2 server and client protocol engines, HPACK, RFC 8441 Extended CONNECT, transport dispatch, Linux TCP/TLS integration, bounded streaming, lifecycle, diagnostics, and performance acceptance.

## 1. Introduction

Sweet HTTP/2 specifies pure-Mojo, sans-I/O client and server byte drivers conforming to RFC 9113, HPACK as specified by RFC 7541, and WebSocket Extended CONNECT as specified by RFC 8441. It is a wire adapter for Sweet's frozen `CanonicalOpIR`; it does not define another router, handler contract, schema registry, or application execution model.

The protocol drivers consume explicit state, bytes, and EOF, then return deterministic state changes, consumed-byte counts, events, and output intents. They do not own sockets, timers, routes, TLS records, or application effects. Linux runtime adapters own readiness, deadlines, buffers, and writes. The single-listener dispatcher selects HTTP/1.1, HTTP/2 cleartext, or TLS ALPN without an `http` ↔ `http2` import cycle.

The server never performs HTTP/2 server push. It advertises push disabled where endpoint role permits the setting, never initiates a push, and rejects an inbound `PUSH_PROMISE` on the client with `RST_STREAM(REFUSED_STREAM)` while incrementing a bounded rejection counter.

Pure-Mojo TLS 1.3 remains behind `TlsProvider` and is not production-enabled until its evidence gate passes. During that hold, a configured edge proxy may terminate TLS and connect to Sweet using explicitly enabled cleartext HTTP/2 (`h2c`). A missing gate or capability is reported as `SW302 unsupported_capability`; there is no silent fallback to a foreign runtime, cleartext client-facing transport, or HTTP/1.1.

## 2. Glossary and Normative Language

- **Sans-I/O driver:** a deterministic protocol state machine over explicit state, input bytes, EOF, and protocol events; it performs no I/O or hidden allocation.
- **Connection owner:** the worker core that exclusively mutates a connection, its `ConnectionArena`, frame state, HPACK table, stream slots, and deadlines.
- **`TlsProvider`:** the narrow TLS 1.3 handshake and record-protection capability boundary. It is not an HTTP/2 parser and cannot select a foreign implementation.
- **`ConnectionArena`:** bounded connection-lifetime storage owned and reset by the connection's core.
- **`RequestArena`:** the 64 KiB request-lifetime arena reset by the request runner on the common success, failure, and cancellation path.
- **`PendingSlot`:** the 256-byte fixed continuation record used after compacting live owned values and resetting the request arena before parking.
- **`h2c`:** cleartext HTTP/2. Prior-knowledge detection uses the exact 24-byte client connection preface; optional HTTP/1.1 Upgrade follows RFC 9113 §3.2.
- **Tier-0:** correctness baseline using bounded nonblocking TCP, `epoll`, scalar byte parsing, and ordinary writes.
- **Tier-1:** independently probed Linux `io_uring`, `writev`, and zero-copy send optimizations that preserve Tier-0 semantics.
- **`[design]`, `[est.]`, `[measured]`:** selected acceptance target, estimate, or result from the named method. No value is measured merely by appearing here.

“MUST”, “SHALL”, and “MUST NOT” are normative. Acceptance criteria use EARS-style “WHEN”, “WHILE”, and “THE system SHALL” statements.

## 3. Requirements

### Requirement 1: Protocol Boundary, Dependency Policy, and Shared Application Contract

**User story:** As a framework maintainer, I want one deterministic protocol boundary and one operation model, so that HTTP/2 does not fork application behavior or introduce a foreign runtime.

1. THE client and server SHALL expose pure-Mojo sans-I/O byte drivers whose step operation accepts protocol state, `Span[UInt8]`, and EOF, and returns updated state, bounded consumed length, protocol events, output intents, or one typed error.
2. THE driver SHALL consume at most the bytes it reports and SHALL leave every unconsumed suffix with its caller; it SHALL preserve state across arbitrary input splits and report truncation distinctly from idle EOF.
3. THE driver SHALL NOT own file descriptors, route selection, middleware, timers, TLS records, JSON codecs, or application handlers.
4. THE shipped HTTP/2 runtime and its transitive runtime libraries SHALL be Mojo-only and SHALL have no nghttp2 or other foreign runtime dependency.
5. THE adapter SHALL lower decoded request metadata into the existing frozen `CanonicalOpIR` and SHALL invoke its `Unary`, `ServerStream`, or `Duplex` operation, middleware, `Outcome`, and error mapping without a parallel dispatch table.
6. WHEN HTTP/2, TLS, or a required platform feature is unavailable or held, THE application SHALL receive an explicit capability diagnostic before advertisement or use; THE runtime SHALL NOT silently downgrade.

### Requirement 2: Unified Listener and Cleartext/TLS Dispatch

**User story:** As an operator, I want one listener to identify HTTP/2 safely, so that edge TLS termination and negotiated TLS share the same application path.

1. THE cleartext listener SHALL peek without consuming the exact 24-byte RFC 9113 §3.4 client preface. A full match SHALL select prior-knowledge HTTP/2; a mismatch SHALL replay every peeked byte, in order, to the HTTP/1.1 parser.
2. THE dispatcher SHALL distinguish incomplete preface input from mismatch, preserve bytes across read boundaries, enforce a bounded peek deadline, and never infer HTTP/2 from a partial match.
3. WHEN TLS is active through an approved `TlsProvider`, THE dispatcher SHALL route ALPN `h2` to the HTTP/2 driver and SHALL reject unknown or absent ALPN according to the configured endpoint policy.
4. THE listener SHALL support explicitly configured edge-proxy `h2c` termination as a first-class backend mode. It SHALL not infer trusted proxy identity from untrusted headers, and proxy metadata SHALL be accepted only from configured peers and bounded rules.
5. THE listener SHALL implement RFC 9113 §3.2 HTTP/1.1 `Upgrade: h2c` when that mode is enabled, including the HTTP/1.1 upgrade response and initial stream mapping; otherwise it SHALL reject the upgrade cleanly without losing or reinterpreting bytes.
6. THE neutral `sweet.http.wire` layer SHALL contain shared protocol selection and wire-level types; HTTP/1.1, HTTP/2, and HTTP/3 packages SHALL depend on that neutral layer rather than importing one another.
7. WHEN the TLS gate is open, THE endpoint SHALL report `SW302 unsupported_capability` for TLS-backed HTTP/2 while continuing to expose any separately enabled, policy-approved edge-proxy `h2c` endpoint.

### Requirement 3: RFC 9113 Framing, Connection State, and Error Scope

**User story:** As a peer, I want strictly framed HTTP/2 messages, so that malformed input cannot desynchronize connections or streams.

1. THE driver SHALL implement RFC 9113 frame headers, frame sizes, stream identifiers, frame-specific length rules, reserved-bit handling, connection preface, SETTINGS exchange, and connection/stream error scopes.
2. THE driver SHALL enforce frame-size bounds before buffering or interpreting a payload and SHALL reject invalid stream IDs, illegal frame sequencing, invalid padding, invalid priority fields, and connection-state violations at the narrowest RFC-required scope.
3. THE driver SHALL require CONTINUATION frames for a header block to remain contiguous on the connection and SHALL reject interleaving frames or wrong-stream continuation.
4. THE driver SHALL enforce a configurable `MAX_CONTINUATION_FRAMES` limit, default 16 `[design]`; exceeding it SHALL fail the affected header block or connection as required by RFC 9113 and release partial state.
5. THE server SHALL emit `SETTINGS_ENABLE_PUSH = 0` only where permitted by endpoint role, SHALL never initiate server push, and SHALL treat push as unsupported.
6. WHEN the client driver receives `PUSH_PROMISE`, THE client SHALL send `RST_STREAM(REFUSED_STREAM)`, increment `h2_push_promise_rejected_total`, and release the promised stream state without dispatching an application operation.
7. WHEN a protocol error occurs, THE driver SHALL latch one terminal or stream-local outcome and SHALL NOT scan for a guessed frame boundary or dispatch partial headers or bodies.

### Requirement 4: HPACK, Header Validation, and Field-Section Bounds

**User story:** As an operator, I want bounded compression and strict header validation, so that hostile fields cannot trigger unbounded memory or CPU work.

1. THE HPACK decoder and encoder SHALL implement RFC 7541 static/dynamic indexing, table-size updates, integer encoding, string literals, Huffman coding, and compression error behavior.
2. THE dynamic table SHALL use a bounded circular byte buffer owned by `ConnectionArena`, with a default 4 KiB capacity and explicit configured maximum. Insert and eviction SHALL use pre-reserved storage and SHALL cause zero heap allocation.
3. THE decoder SHALL check encoded and decoded lengths, table-size updates, arithmetic overflow, and field-section budget before materializing or retaining field values.
4. THE default `MAX_FIELD_SECTION_SIZE` SHALL be 8 KiB `[design]`, enforced before materialization across the complete field section, including decoded name/value bytes and the RFC-defined per-field accounting overhead.
5. THE HPACK static-table indices 1–61 SHALL map through immutable descriptors directly to `KnownHeaderId` where applicable, with static name/value slices and no per-field string allocation or runtime hashing.
6. THE HPACK Huffman decoder SHALL use a 256-entry table-driven fast path, retain a scalar reference path for exact behavior, and reject invalid EOS, padding, and terminal states.
7. THE field validator SHALL use one comptime 256-byte byte-class lookup table for RFC 9113 §8.2.1 field-name and field-value validation, shared by request and response paths.
8. THE receiver SHALL reject prohibited connection-specific fields (`Connection`, `Keep-Alive`, `Transfer-Encoding`, `Proxy-Connection`, and `Upgrade`) and SHALL accept `TE` only when its value is `trailers`, as required by RFC 9113 §8.2.2. The serializer SHALL never emit prohibited fields.
9. THE validator SHALL enforce lowercase field names, pseudo-header ordering and uniqueness, required pseudo-header sets, forbidden connection-specific semantics, and header-list limits before routing.

### Requirement 5: HTTP Semantics, Push Removal, and Extended CONNECT

**User story:** As an application author, I want HTTP/2 streams to map to existing operations, including WebSocket duplex operations, without creating a second framework.

1. THE HTTP/2 adapter SHALL preserve the shared `CanonicalOpIR` method, authority, path, schema, middleware, status, header, and response semantics.
2. THE adapter SHALL map each request stream's success, declared failure, abort, cancellation, and transport error independently; a stream failure SHALL NOT corrupt unrelated streams unless RFC 9113 requires connection failure.
3. THE server SHALL advertise `SETTINGS_ENABLE_CONNECT_PROTOCOL = 1` only when RFC 8441 bridging is enabled and `sweet-websocket` is available; otherwise it SHALL reject Extended CONNECT by the protocol's defined unsupported path.
4. WHEN a valid Extended CONNECT request has `:protocol = websocket`, THE adapter SHALL route it through the matching `Duplex` operation and bridge DATA bytes directly to `sweet-websocket` framing and lifecycle semantics.
5. THE Extended CONNECT adapter SHALL validate pseudo-headers and operation policy before acquiring WebSocket state; it SHALL preserve half-close, backpressure, cancellation, and close behavior and SHALL release provisional resources on rejection.
6. THE server SHALL NOT advertise, construct, or send `PUSH_PROMISE`; the client rejection behavior is defined in Requirement 3.
7. THE H2 adapter SHALL expose inbound body data as bounded stream segments or owned request data according to the operation contract; it SHALL not buffer an unbounded body before enforcing endpoint and memory limits.

### Requirement 6: Stream and Connection Flow Control

**User story:** As an operator, I want bounded adaptive flow control and fair stream scheduling, so that one stream cannot monopolize a connection or worker.

1. THE server SHALL use 4 MiB default stream and connection receive-window targets `[design]`, subject to RFC 9113 limits; the connection's initial RFC window SHALL be increased using valid `WINDOW_UPDATE` frames rather than assumed to start at that target.
2. THE receiver SHALL coalesce connection-level `WINDOW_UPDATE(0)` output to at most one update decision per socket read, not one update per DATA frame.
3. THE receiver SHALL NOT issue a stream-level `WINDOW_UPDATE` after that stream has reached `END_STREAM`.
4. THE BDP estimator MAY increase stream and connection window targets up to 16 MiB `[design]`, using bounded PING RTT samples and observed delivery, while checking 31-bit window arithmetic and configured memory admission before increasing credit.
5. THE sender SHALL schedule ready streams in fair round-robin order and SHALL send no more than `min(connection_window, stream_window, available_output, configured_frame_limit)` bytes in one DATA scheduling decision.
6. THE runtime SHALL treat receive credit as a protocol limit, not a reservation of equal-sized physical memory. It SHALL reserve backing blocks before reading or buffering data that consumes the budget.
7. WHEN a stream or connection window is exhausted, THE sender SHALL pause only the affected scope, retain bounded output ownership, and resume only after valid credit; it SHALL not busy-loop.

### Requirement 7: Memory Ownership, Cancellation, and Zero-Copy Output

**User story:** As a framework maintainer, I want every frame, stream, and slab to have one bounded owner, so that multiplexing and fan-out do not violate Sweet's memory law.

1. THE design SHALL conform to `INV-M1..M8` from Sweet Memory; no HTTP/2 path may introduce another allocator or ownership law.
2. THE connection owner SHALL exclusively mutate frame state, HPACK state, stream slots, flow-control counters, and connection deadlines.
3. THE runtime SHALL detach only live owned continuation data into a `PendingSlot` before parking, reset the 64 KiB `RequestArena` immediately on the common completion path, and never retain request-arena views across a park.
4. WHEN `RST_STREAM` terminates a request stream, THE runtime SHALL immediately flip that stream's generational `Cancel` to `Abort(PeerClosed)` in its parked `PendingSlot`; sibling stream continuations and their cancellation state SHALL remain unchanged.
5. THE single-stream writer SHALL reserve 9 bytes of headroom and prepend the HTTP/2 frame header in place when it exclusively owns the output slab.
6. THE shared multi-stream, SSE, and WebSocket broadcast writer SHALL preserve its immutable shared payload and emit each frame as a two-entry scatter/gather vector `[stack_header_9B, shared_payload_slice]`; it SHALL apply per-connection stream IDs and flow-control chunking without modifying shared headroom. The same payload slab MAY be leased by H1, H2, and H3 serializers concurrently, with each protocol retaining its own framing metadata and lease.
7. THE writer SHALL coalesce multiple stream frames into a tick-flushed `writev` or `io_uring` submission. When Tier-1 `SEND_ZC` is supported, it MAY use it only under the [measured crossover and release rules](../sweet-memory/design.md#zero-copy-boundary-matrix). Treat 4 KiB as a study point.
8. THE runtime SHALL retain every write slab until its final write completion and, for zero-copy sends, until the corresponding notification retires; no request arena is an I/O target.
9. THE runtime SHALL account for a transfer as one live charge and for a copy as a second charge before copying; all pool refills and emergency refusal storage SHALL be included in the worker memory ledger.

### Requirement 8: Flood, Reset, and Admission Defenses

**User story:** As an operator, I want explicit work and memory limits, so that protocol abuse cannot exhaust a connection or worker.

1. THE runtime SHALL apply a per-connection token bucket to inbound `RST_STREAM` frames and SHALL enforce a non-disableable Rapid Reset response policy; default refill and burst limits SHALL be configurable, bounded, and observable.
2. THE runtime SHALL cap CONTINUATION frames per header block, SETTINGS updates, PING frames, zero-length DATA frames, stream count, header-section size, queued output, and all parser work.
3. THE default `MAX_CONCURRENT_STREAMS` SHALL be 100 `[design]`; admission SHALL reserve stream-slot capacity against the `sweet-memory` block ledger and maintain `live + promised + retiring <= usable` (`INV-M8`).
4. THE default SETTINGS and PING flood limits SHALL be no more than 32 SETTINGS changes and 10 PING frames per connection per 60 seconds `[design]`. The empty-DATA guard SHALL allow no more than 128 zero-length DATA frames per connection per second `[design]`. Exceeding a flood budget SHALL trigger the configured RFC-appropriate stream or connection error and increment a bounded counter.
5. WHEN the Rapid Reset bucket is exhausted, THE server SHALL stop creating request work for reset streams and SHALL apply its configured connection-level abuse action without allowing one stream's reset to cancel siblings.
6. THE server SHALL reject over-limit header sections before field materialization and SHALL refuse capacity before body growth or handler side effects.
7. THE memory ledger SHALL couple advertised stream admission to available block capacity; exhaustion SHALL pause admission or close/refuse the connection using reserved bounded response state, never grow storage without a charge.
8. THE parser's hot dispatch and HPACK loops SHALL remain compact, table-driven, and eligible for `.text.sweet.hot`; cold GOAWAY, diagnostic formatting, and error mapping paths SHALL be outlined with `@noinline`.

### Requirement 9: Graceful Drain and Client Retry

**User story:** As an operator, I want bounded graceful shutdown, so that active streams finish while clients can safely retry streams not accepted by the server.

1. WHEN shutdown begins, THE server SHALL stop new connection admission and send an initial GOAWAY with `last_stream_id = 2^31 - 1`.
2. THE server SHALL wait a configured, bounded grace interval for in-flight dispatch decisions, then send a second GOAWAY with the actual last processed client-initiated stream ID.
3. THE server SHALL drain eligible active streams for at most `drain_ms`, then cancel remaining stream operations independently, retire connection resources after all borrowers and kernel operations release them, and close the connection.
4. THE server SHALL make repeated shutdown requests idempotent and SHALL not extend the absolute drain deadline.
5. Only IDs strictly above the final GOAWAY boundary establish non-processing. For other incomplete streams treat processing as uncertain. Apply [CLI-08](../sweet-http-client/requirements.md) before any retry on a fresh connection.
6. THE client SHALL preserve operation-level correlation and report a terminal outcome if a stream cannot be safely retried or its deadline expires.

### Requirement 10: TLS Gate and Platform Capability Reporting

**User story:** As an operator, I want TLS readiness to be evidence-based, so that H2 cannot ship on unaudited cryptography.

1. THE design SHALL define a pure-Mojo TLS 1.3 `TlsProvider` trait boundary and SHALL not bind protocol state machines to a particular TLS provider implementation.
2. WHILE any required Mojo API, TLS primitive, transitive runtime/library API, or OS binding lacks the S1 marker inventory and compatible reviewed pin, THE TLS-backed HTTP/2 capability SHALL remain held and report `SW302 unsupported_capability`.
3. THE production TLS gate SHALL require applicable Wycheproof and CAVP vectors, protocol-level known-answer tests, independent constant-time review for the compiled toolchain path, secret-lifetime review, and documented failure behavior.
4. WHEN the TLS gate is cleared, THE runtime SHOULD use Linux `kTLS` for eligible bulk record processing only after runtime capability probing and end-to-end equivalence measurement; protocol correctness SHALL not depend on `kTLS`.
5. THE runtime SHALL NOT silently substitute nghttp2, OpenSSL, Rust TLS, another foreign runtime, plaintext, or an insecure cipher suite.

### Requirement 11: Agentic Experience, Diagnostics, and Observability

**User story:** As a maintainer or coding agent, I want HTTP/2 capabilities and failures inspectable from authoritative declarations, so that diagnosis does not depend on source archaeology.

1. THE package SHALL derive supported operation transports, effects, capabilities, mappings, bounds, and verification obligations from `CanonicalOpIR`; it SHALL not add a hand-maintained operation manifest.
2. THE runtime SHALL expose bounded per-core counters and gauges for active connections/streams, resets, flood rejections, HPACK bytes/evictions, field-section rejections, frame errors, WINDOW_UPDATE coalescing, flow-control stalls, GOAWAY phase, and capability readiness.
3. THE runtime SHALL use bounded, low-cardinality labels and SHALL never allocate or lock on a metrics-record path.
4. THE diagnostics SHALL include stable `SW*` identifiers, actionable failure text, the affected invariant, and the capability/configuration that caused the failure. At minimum: `SW301` forbidden runtime dependency; `SW302` unsupported or held capability; `SW305` invalid HTTP/2 configuration; `SW306` memory-ledger admission failure.
5. Offline inspection SHALL be inert and SHALL not bind sockets, initiate TLS, acquire providers, mutate settings, or contact a peer.
6. Any proposed automated repair SHALL be revision-bound, previewable, and require explicit approval; an AX command SHALL not silently enable TLS, `h2c`, Extended CONNECT, or a flood-limit relaxation.
7. A selected verification check, passing test, measured result, and proved property SHALL be represented distinctly; this package SHALL claim no formal proof.

## 4. Non-Functional Requirements

### 4.1 Performance, Allocation, and Measurement

1. After warm-up, an established H2 request fitting configured bounds SHALL target zero general-heap allocations, with no more than two amortized block acquisitions per request `[design]`.
2. Tier-0 H2 protocol overhead against the same Sweet HTTP/1.1 operation on the mixed reference workload SHALL target p50 no more than 15% and p99 no more than 20% above the H1 baseline `[design]`.
3. Tier-1 H2 protocol overhead on the same host/workload SHALL target p50 no more than 10% and p99 no more than 15% above the H1 baseline `[design]`.
4. At 500 routes, Tier-1 H2 SHALL target at least 10% higher throughput than the pinned Flare reference with p99 no worse than Flare `[design]`. This is an acceptance goal, not a claim that Sweet currently beats Flare.
5. Benchmarks SHALL use an open-loop calibrated-peak method with full response delivery semantics, at least five 30-second rounds at 90% of measured peak after settling, or at least 100,000 timed operations per point. Hello-world and pure microbenchmarks SHALL not decide architecture.
6. Every published result SHALL report throughput, p50, p99, p99.9, p99.99, p99.999, CPU/core, peak and per-connection memory, allocations/request, `writes/flushes`, stream concurrency, SETTINGS/window configuration, and stdev.
7. A result SHALL NOT be published or used for a decision if standard deviation exceeds 3%. Comparisons SHALL use the same machine, kernel, compiler pin, client, route mix, payload distribution, security mode, and Flare revision; no cross-machine ratio is valid.
8. Streaming and broadcast workloads SHALL publish a two-point memory-growth ratio over declared concurrency and duration points and compare measured RSS against the enforced memory ledger.
9. All target values above remain `[design]` until measured under the named method; estimates SHALL be labeled `[est.]`, and measured values SHALL cite their exact harness, workload, and revision.

### 4.2 Reliability and Compatibility

1. Every peer-controlled length, count, stream identifier, table update, and queue depth SHALL be checked before growth or copy.
2. Every connection, stream, table, queue, timer, and work loop SHALL have a hard bound and explicit capacity action.
3. Linux Tier-1 features SHALL be independently configurable, probed, observable, and disableable without changing sans-I/O behavior.
4. All design vocabulary SHALL follow Mojo 1.3.0 conventions, including `def`, `mut`, `var`, `out`, `deinit`, `^`, `Pointer`, `StringSpan`, `Span[UInt8]`, `Array`, `length`, and `alloc(Layout[...])`.

## 5. Requirement Traceability

| Requirement | Primary design sections | Governing evidence |
|---|---|---|
| 1 Protocol boundary and shared IR | Design §§1–3, 10 | Constitution VII, IX; Philosophy L2–L4; Operation IR §§1, 3 |
| 2 Unified listener and h2c | Design §4 | RFC 9113 §§3.1–3.4; Execution Model |
| 3 Frames and connection state | Design §§3, 5 | RFC 9113 §§3–6, 8, 9 |
| 4 HPACK and field validation | Design §§5–6 | RFC 7541; RFC 9113 §§4, 8.2 |
| 5 HTTP semantics and Extended CONNECT | Design §§2, 5.2, 7 | RFC 9113; RFC 8441; Operation IR |
| 6 Flow control | Design §8 | RFC 9113 §5.2 |
| 7 Ownership and output | Design §§9–10 | Sweet Memory INV-M1..M8; Philosophy L5, L6, L8 |
| 8 Flood defense | Design §§5, 6, 8, 11 | RFC 9113; RFC 7541; CVE-2023-44487; Sweet Memory INV-M8 |
| 9 Graceful drain | Design §§3, 12 | RFC 9113 §6.8; Execution Model |
| 10 TLS and platform gate | Design §§4.2, 13–14 | Constitution I, VII; Philosophy L12; N1/S1 |
| 11 AX and observability | Design §§11.2, 16 | Constitution V, IX, XIV; Operation IR §8 |

## 6. Evidence & Traceability

- Sweet Constitution: Principle I and S1 (stable marker hold); II (`INV-M1..M8`); III–IV (allocation budgets and variance gate); V (bounded observability); VII–VIII (Mojo-only runtime and protocol-first optimization); IX (evidence precedence); XIV (AX).
- Sweet Engineering Philosophy: L2–L4 (one IR, sans-I/O boundary, inert description); L5–L6 (core ownership and detach-before-park); L7–L9 (CPU frontend, kernel boundary, bounded work); L11–L12 (measurement and adversarial protocol validation).
- Canonical Operation IR: `Unary | ServerStream | Duplex`, capability derivation, stream-isolated cancellation, `SW301`/`SW302`, and S1 implementation hold.
- Execution Model: nonblocking worker ownership, bounded reads/writes, parser suffix retention, disconnect semantics, response commitment, and shutdown cleanup.
- Sweet Memory: single-core ownership, one resetter, no cross-core pointers, I/O buffer liveness, scoped views, no hidden heap, reset completeness, and `live + promised + retiring <= usable`.
- Primary protocol specifications: RFC 9113 (HTTP/2); RFC 7541 (HPACK); RFC 8441 (Extended CONNECT for WebSocket); RFC 9112 (HTTP/1.1 upgrade path); RFC 9110 (HTTP semantics).
- Security source: CVE-2023-44487 (Rapid Reset). The rate limits in this document are design defaults, not claims that one threshold is universally optimal.
- Flare is a design-study and measurement reference only under ratified DR-02. Pin its exact upstream revision and harness configuration before comparative benchmark claims.
- No TLA+, Lean, or other formal proof is asserted. The explicit state machines and deterministic byte boundaries are readiness for possible future formal work only.

## Architectural review

### Compression and reset (Requirement 3, Requirement 4, Requirement 7)

- **Identity** — Stream IDs distinguish requests within one connection whose HPACK history spans streams.
- **Authority** — Reset aborts the matching continuation immediately. Recheck stream state before dispatch while preserving required connection-level decoding.
- **Ownership** — The connection owns the dynamic table and field-section decoder. The parked request owns only its continuation.
- **Lifetime** — Discard suppressed fields after required decoding. Keep dynamic entries until HPACK eviction or connection teardown, even after the originating stream ends.
- **Evidence (hypothetical)** — Reset a stream during a field section and a sibling's valid reference to the newly inserted entry triggers a compression error.

### Output and drain (Requirement 6, Requirement 7, Requirement 9)

- **Identity** — Each DATA range belongs to one stream. A final GOAWAY identifies the last potentially processed stream on that connection.
- **Authority** — Recheck stream state and both windows before DATA submission. Only IDs strictly above the usable final boundary prove non-processing through GOAWAY.
- **Ownership** — The connection scheduler charges both windows and retains submitted write slabs for the transport.
- **Lifetime** — Reset suppresses unsent work. Submitted slabs survive final write completion until any required zero-copy notification also arrives.
- **Evidence (hypothetical)** — Reset after write completion but before notification lets a sibling overwrite bytes still visible to the kernel.
