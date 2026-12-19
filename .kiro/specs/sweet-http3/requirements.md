# Requirements: Sweet HTTP/3

**Status:** Normative design requirements; implementation held by S1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`.
**Authority:** Sweet Constitution, especially Principles I–XIV; [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Execution Model](../sweet-api-framework/execution-model.md); [Sweet Memory](../sweet-memory/design.md).
**Scope:** QUIC v1, TLS 1.3 integration, loss recovery/congestion control, QPACK, HTTP/3, and RFC 9220 Extended CONNECT over HTTP/3. RFC 7838 Alt-Svc is the discovery mechanism. Linux is the initial runtime target.

## 1. Introduction

Sweet HTTP/3 specifies a pure-Mojo, sans-I/O QUIC v1, QPACK, and HTTP/3 protocol engine, plus the narrow Linux UDP runtime seam and integration with Sweet's existing HTTP application model. It does not replace `CanonicalOpIR`, define a second router, or change handler semantics. A frozen application continues to serve the same `Unary`, `ServerStream`, and `Duplex` operations through HTTP/1.1, HTTP/2, and HTTP/3.

The protocol engine is deterministic over explicit input, state, and time. It does not own file descriptors, schedule work, allocate unbounded storage, or silently select a foreign crypto implementation. Linux-specific batching and pacing are adapters around the same protocol state machines. Any unavailable required capability fails explicitly with `SW302 unsupported_capability`; no cleartext, unauthenticated, or foreign-runtime fallback is permitted.

This package specifies design and future verification obligations only. It does not authorize implementation while S1 is active and does not claim cryptographic validation, performance wins, or formal proofs that have not been produced.

## 2. Glossary and Normative Language

- **Connection owner:** the worker core that exclusively mutates a QUIC connection and owns its arenas, pools, timers, and packet buffers.
- **Sans-I/O engine:** a deterministic protocol state machine that consumes explicit bytes, events, and time and returns state changes, output intents, or typed errors without performing I/O.
- **`QuicCrypto`:** the QUIC cryptographic operations seam for packet protection, header protection, key updates, and Retry integrity processing.
- **`TlsProvider`:** the TLS 1.3 handshake seam that produces QUIC secrets and handshake events; it does not write TLS records to a TCP stream.
- **`FrameHandler`:** a caller-supplied callback receiving each parsed QUIC frame and its bounded fields, without constructing a frame-value union or retaining parser-owned views.
- **`ConnectionArena`:** connection-lifetime storage owned and reset by the connection's core.
- **`RequestArena`:** request-lifetime storage, reset by the request runner on the same completion path for success, failure, and cancellation.
- **Tier-0:** Linux-compatible correctness baseline using ordinary datagram I/O and core-local timer pacing.
- **Tier-1:** runtime-probed Linux batching, steering, offload, and kernel EDT pacing paths.
- **[design]:** a target or invariant selected for this package, not a measured result.
- **[est.]:** an estimate awaiting measurement.
- **[measured]:** a result produced by the named protocol and workload measurement method.

“MUST”, “SHALL”, and “MUST NOT” are normative. Acceptance criteria use EARS-style “WHEN”, “WHILE”, and “THE system SHALL” statements.

## 3. Requirements

### Requirement 1: Protocol Boundary and Shared Application Contract

**User story:** As an application author, I want one operation contract across all supported HTTP versions, so that transport selection does not fork my handlers or schemas.

1. THE protocol engine SHALL expose sans-I/O QUIC v1, QPACK, and HTTP/3 boundaries; it SHALL NOT own sockets, routes, middleware, handlers, or application JSON.
2. THE server SHALL bind HTTP/3 to the same frozen `CanonicalOpIR` and route/operation metadata used by HTTP/1.1 and HTTP/2.
3. THE server SHALL invoke the same `Unary`, `ServerStream`, and `Duplex` operation semantics and response/error mapping on all three HTTP versions.
4. THE application SHALL be able to enable or disable HTTP/3 independently without changing the operation declaration.
5. WHEN the crypto gate or a required platform capability is unavailable, THE server SHALL reject HTTP/3 activation with `SW302 unsupported_capability` before advertising or accepting HTTP/3; it SHALL preserve any independently enabled TCP listeners.

### Requirement 2: QUIC Cryptography and TLS Provider Gate

**User story:** As an operator, I want cryptographic dependencies and readiness to be explicit, so that HTTP/3 cannot accidentally ship with unverified crypto or a foreign runtime.

1. THE runtime SHALL use only Mojo for shipped TLS 1.3 and QUIC cryptography and SHALL have zero foreign runtime dependencies, including zero Rust `rustls` cdylib.
2. THE QUIC engine SHALL define a narrow `QuicCrypto` seam and a `TlsProvider` seam; QUIC packet protection SHALL use secrets from the TLS provider and SHALL NOT implement TLS record transport.
3. THE approved cipher-suite set SHALL include AES-128-GCM, AES-256-GCM, and ChaCha20-Poly1305, with QUIC header protection as required by RFC 9001.
4. WHILE any required primitive or API lacks the required evidence, THE HTTP/3 capability SHALL remain held and report `SW302 unsupported_capability`; THE implementation SHALL NOT silently downgrade, substitute foreign crypto, or enable unauthenticated traffic.
5. THE crypto gate SHALL require applicable Wycheproof and CAVP vector coverage, protocol-level known-answer tests, independent constant-time review, and documented handling of secrets, key updates, and failure paths before a production enablement decision.
6. THE TLS 1.3 integration SHALL follow RFC 9001's QUIC-specific handshake and key-schedule requirements, including transport-parameter authentication and encryption-level transitions.
7. THE retry-token authenticator and the RFC-mandated Retry packet integrity tag SHALL be distinct concepts; an HMAC-authenticated address token SHALL NOT be substituted for the Retry packet integrity algorithm.

### Requirement 3: QUIC Packet, Frame, and Transport-Parameter Processing

**User story:** As a protocol implementer, I want bounded parsing and explicit connection rules, so that malformed or adversarial datagrams cannot cause ambiguous state or unbounded memory use.

1. THE packet engine SHALL implement QUIC v1 long- and short-header parsing, packet-number reconstruction, packet-number spaces, transport-parameter encode/decode, and all applicable RFC 9000 packet and frame rules.
2. THE parser SHALL expose `parse_frame_into[H]`-style callback-driven frame dispatch through `FrameHandler`, covering every RFC 9000 §19 frame encoding and variant without materializing a tagged frame union.
3. THE varint codec SHALL accept and emit all RFC 9000 §16 encodings, reject truncated or overflowing inputs, and enforce each containing frame's declared length before accessing payload bytes.
4. THE parser SHALL validate stream direction, connection and stream flow-control limits, frame legality by packet type and encryption level, connection-ID rules, and transport-parameter constraints before mutating state.
5. WHEN input is malformed, forbidden in the current state, or exceeds a configured bound, THE engine SHALL return one typed protocol error and a deterministic connection- or stream-level disposition; it SHALL NOT guess a new packet or frame boundary.
6. THE engine SHALL bound CRYPTO reassembly, including out-of-order bytes ahead of the contiguous offset, to at most 64 KiB per connection by default; exceeding the bound SHALL fail closed without further allocation.
7. THE engine SHALL enforce the server's three-times amplification limit until the client's address is validated and SHALL account bytes received and sent before permitting output.
8. THE server SHALL use bounded address-validation tokens; token verification SHALL bind the token to its intended context and SHALL reject invalid or expired tokens before treating an address as validated.
9. WHEN an unknown short-header destination connection ID is received, THE server SHALL emit a stateless reset only when it can do so safely and within applicable size/amplification constraints; it SHALL NOT allocate a connection merely to answer an unknown ID.
10. THE QUIC close/drain state machine SHALL retain state for at least three Probe Timeout periods where RFC 9000 requires it, then retire connection resources exactly once.
11. THE QUIC engine SHALL expose a `CongestionController` seam. CUBIC with HyStart++ SHALL be the selected server default when its implementation gate is cleared; Reno SHALL remain an explicitly selectable deterministic test fallback, not an implicit production downgrade.
12. THE loss-recovery engine SHALL implement RFC 9002 acknowledgment processing, loss detection, PTO, congestion response, pacing intent, and ECN validation/echo behavior. Invalid or inconsistent ECN feedback SHALL follow RFC 9002 recovery rules rather than being trusted.

### Requirement 4: HTTP/3 and QPACK Compliance

**User story:** As a client or server peer, I want strict HTTP/3 framing and bounded header compression, so that HTTP/2 behavior cannot leak into HTTP/3 and compression state cannot exhaust memory.

1. THE HTTP/3 engine SHALL implement RFC 9114 control, request, push-related protocol handling where enabled, SETTINGS, stream types, and connection/stream error scopes.
2. THE engine SHALL reject HTTP/2-reserved frame types `0x02`, `0x06`, `0x08`, and `0x09` with `H3_FRAME_UNEXPECTED`.
3. THE engine SHALL reject HTTP/2-reserved SETTINGS identifiers as specified by RFC 9114 with `H3_SETTINGS_ERROR`; it SHALL reject invalid, duplicate, or inconsistent settings as required by the RFC.
4. WHEN a control stream carries `DATA`, `HEADERS`, or `PUSH_PROMISE`, THE engine SHALL fail the connection with `H3_FRAME_UNEXPECTED`.
5. THE engine SHALL enforce unidirectional stream type rules, one control stream per endpoint, control-stream SETTINGS ordering, and the required critical-stream behavior.
6. THE default QPACK settings SHALL be `QPACK_MAX_TABLE_CAPACITY = 0` and `QPACK_BLOCKED_STREAMS = 0`, eliminating dynamic-table storage and blocked-stream head-of-line waiting by default.
7. WHEN the bounded dynamic-table profile is enabled, THE dynamic table and encoder/decoder instruction buffers SHALL be bounded by explicit per-connection byte and entry limits, backed by `ConnectionArena` storage; over-limit instructions SHALL fail according to RFC 9204.
8. THE QPACK static table's 99 indices SHALL map to immutable known-header/value descriptors, including `KnownHeaderId` where applicable, without per-field string allocation.
9. THE field-section decoder SHALL enforce compressed and decompressed byte limits before allocation, validate pseudo-header ordering/uniqueness and field syntax, and reject prohibited connection-specific fields.
10. THE implementation SHALL use one comptime byte-class lookup table for field-name/value byte classification, shared by HTTP/3 validation paths; scalar behavior SHALL remain the reference behavior.
11. THE decoder SHALL prevent dynamic-table references from escaping the stream/connection epoch that owns them and SHALL never expose a borrowed field view after its backing packet or arena is retired.

### Requirement 5: HTTP Semantics, Overload, and Stream Isolation

**User story:** As a framework user, I want HTTP/3 requests to obey the same application semantics as TCP requests while isolating stream failure and overload.

1. THE request/response mapping SHALL preserve `CanonicalOpIR` method, path, schema, middleware, `Outcome`, status, and header semantics across H1, H2, and H3.
2. THE engine SHALL map a malformed request to the RFC-defined HTTP/3 stream or connection error at the narrowest applicable scope; one request stream's failure SHALL NOT corrupt unrelated streams.
3. WHEN an early body limit or application rejection (including 413) occurs while a peer is still uploading, THE server SHALL send the response where possible and issue `STOP_SENDING` with `H3_NO_ERROR` for the request's inbound direction; it SHALL stop consuming and account for the reset without turning an expected rejection into a connection failure.
4. THE stream API SHALL represent the two directions independently: local send reset SHALL use `RESET_STREAM`, and local receive cancellation SHALL use `STOP_SENDING`; either half-reset SHALL preserve the still-valid opposite direction.
5. THE server SHALL enforce explicit per-connection limits for concurrent streams, header bytes, body bytes, buffered response bytes, QPACK state, and queued output; every limit SHALL have an observable counter and a documented refusal/reset action.
6. WHEN a capacity limit is reached, THE server SHALL shed work before unbounded growth, preserve the connection's ability to process control/close traffic within reserved capacity, and record the reason.
7. THE H3 serialization path SHALL honor the same response status/body restrictions and declared output bounds as other HTTP transports.

### Requirement 6: Alt-Svc, Client Discovery, and Connection Racing

**User story:** As a client and operator, I want safe discovery and selection of HTTP/3, so that clients can upgrade opportunistically without duplicate request effects.

1. THE framework SHALL provide middleware that can emit `Alt-Svc: h3=":port"; ma=...` using configured authority and maximum-age values, and SHALL omit the advertisement when HTTP/3 is not ready.
2. THE client SHALL maintain an origin-keyed, expiry-aware Alt-Svc cache and SHALL reject malformed, expired, or disallowed alternatives without corrupting the origin's other entries.
3. WHEN HTTP/3 and HTTP/2 connection establishment are raced, THE client SHALL send the application request exactly once, on the selected winner; losing connections SHALL be cancelled and retired without sending a duplicate request.
4. THE race SHALL have bounded connection attempts and an explicit fallback policy; fallback to HTTP/2 SHALL not be described as a cryptographic downgrade because both transports retain their independently configured security requirements.
5. THE client SHALL expose protocol selection, Alt-Svc cache status, and race outcome through bounded diagnostics/metrics without adding unbounded origin-cardinality labels.

### Requirement 7: 0-RTT Replay Safety

**User story:** As a client, I want early data only for operations declared safe, so that rejected early data is retried without duplicating unsafe side effects.

1. THE client SHALL permit 0-RTT only for operations whose frozen `CanonicalOpIR` declares an idempotent, replay-safe effect profile and whose transport/provider policy explicitly allows early data.
2. THE client SHALL NOT infer replay safety solely from an HTTP method token when the operation's declared effects permit non-idempotent side effects.
3. WHEN the server rejects early data, THE client SHALL replay the operation automatically at 1-RTT only if the operation remains within its deadline and the replay-safety declaration remains valid.
4. WHEN replay safety cannot be established or the deadline has expired, THE client SHALL return an explicit typed outcome and SHALL NOT silently replay.
5. THE server SHALL apply its anti-replay policy and SHALL not represent 0-RTT acceptance as proof that an application operation has committed exactly once.

### Requirement 8: RFC 9220 Extended CONNECT

**User story:** As a WebSocket application author, I want HTTP/3 Extended CONNECT to reach the existing WebSocket implementation without a parallel handler stack.

1. THE HTTP/3 server SHALL implement RFC 9220 Extended CONNECT negotiation for the `websocket` protocol only when the associated `Duplex` operation and `sweet-websocket` capability are available.
2. THE server SHALL validate the required pseudo-headers, `:protocol`, authority, path, and WebSocket handshake fields before establishing the tunnel.
3. WHEN Extended CONNECT succeeds, THE adapter SHALL bridge bidirectional HTTP/3 stream bytes directly to `sweet-websocket` framing and lifecycle semantics without creating a second route registry or changing the `Duplex` handler contract.
4. WHEN negotiation is malformed, unsupported, or rejected by policy, THE server SHALL return the specified HTTP response or stream error and SHALL release all provisional stream and arena state.
5. WebSocket close, backpressure, cancellation, and half-close behavior SHALL remain aligned with the `sweet-websocket` contract; transport-specific stream reset mapping SHALL be explicit.

### Requirement 9: Linux UDP Runtime, Steering, and Pacing

**User story:** As an operator, I want a portable baseline and measurable fast paths, so that Linux optimizations never change protocol semantics or ownership.

1. THE Tier-0 runtime SHALL use nonblocking UDP datagram I/O, core-local connection ownership, bounded batches, and a core-local `TimerWheel` pacing fallback.
2. THE Tier-1 ingress path SHALL runtime-probe and, when supported, use `recvmmsg(MSG_WAITFORONE)` and `UDP_GRO`; its fallback SHALL use ordinary datagram receive without changing protocol state or packet boundaries.
3. THE Tier-1 egress path SHALL runtime-probe and, when supported, use `sendmmsg` and `UDP_SEGMENT` to batch compatible 1-RTT datagrams; fallback SHALL preserve datagram boundaries and packet accounting.
4. THE Tier-1 pacing path SHALL use `SO_TXTIME` with Linux FQ qdisc EDT pacing when all required kernel/socket/qdisc capabilities are verified; on unsupported or failed setup, THE runtime SHALL report the capability and use the core-local `TimerWheel`, never an unpaced send path.
5. THE Tier-1 server SHALL use `SO_ATTACH_REUSEPORT_EBPF` for ingress worker selection when supported. Server-issued SCIDs SHALL carry a versioned, bounded, obfuscated worker identifier that survives client address migration; incoming DCIDs SHALL be routed to the encoded owner without IP/port affinity.
6. THE SCID encoding SHALL be authenticated or integrity-checked, rotation-safe, collision-bounded, and fail closed for unknown versions or invalid identifiers; it SHALL not expose a raw worker index if the chosen encoding requires obfuscation.
7. THE steering design SHALL state and test the supported worker-count/SCID-length limits and behavior when the kernel program cannot safely parse a DCID; there SHALL be no unbounded cross-core forwarding fallback.
8. THE kernel-facing adapter SHALL isolate ABI layouts, alignment, byte order, return values, capability errors, and ownership transfers behind private platform seams.
9. Every Tier-1 option SHALL be independently configurable, runtime-probed, observable, and disableable without changing sans-I/O protocol behavior.

### Requirement 10: Memory Ownership, Cancellation, and Zero-Copy

**User story:** As a framework maintainer, I want every packet, stream, arena, and timer to have one bounded owner, so that throughput improvements do not violate Sweet's memory law.

1. THE design SHALL conform to `INV-M1..M8` from Sweet Memory; no QUIC/H3 path may introduce a second allocator law.
2. THE connection owner SHALL exclusively mutate its QUIC state, `ConnectionArena`, connection timers, QPACK state, and stream slots.
3. THE server SHALL decrypt received datagrams in place in a receive slab only while the slab remains exclusively owned and no kernel operation or parser view can observe conflicting bytes.
4. THE response serializer SHALL be able to prepend HTTP/3 HEADERS/DATA framing varints backwards into the 128-byte headroom of a response write slab using an `emit_response_split`-style split-segment result; payload ownership SHALL not be copied merely to prepend framing.
5. THE egress path SHALL be able to seal 1-RTT packets directly into the reserved GSO send batch without an intermediate per-packet `List[UInt8]`.
6. THE implementation SHALL retain every kernel-referenced buffer until its corresponding completion/retirement event; no `RequestArena` buffer SHALL be a kernel I/O target.
7. WHEN a stream parks, THE request runner SHALL compact only live owned continuation data into a 256-byte `PendingSlot`, reset the 64 KiB `RequestArena` through the common completion protocol, and never retain borrowed spans across the park.
8. WHEN `RESET_STREAM` or `STOP_SENDING` terminates a stream operation, THE runtime SHALL deliver `Abort(PeerClosed)` to that stream's continuation once, reclaim its state after borrowers retire, and leave independent streams and the opposite half intact.
9. THE design SHALL provide a configured memory formula that counts connection metadata, stream slots, packet and receive slabs, arenas, pending slots, QPACK bounds, timers, GSO batches, and emergency capacity without double-counting transferred buffers.
10. Every allocation/refill site on the hot path SHALL draw from a named, budgeted pool or arena; unaccounted general-heap growth is prohibited.

### Requirement 11: Timers, Loss Recovery, and Scheduling

**User story:** As an operator, I want every timer and retransmission deadline to be bounded and observable, so that idle, loss, and shutdown behavior is deterministic.

1. THE connection owner SHALL schedule PTO, ACK delay, idle timeout, pacing, closing, and draining deadlines on the shared core-local `TimerWheel`; protocol engines SHALL receive explicit monotonic time/deadline events.
2. THE effective idle timeout SHALL follow QUIC transport-parameter negotiation, including the minimum applicable non-zero endpoint timeout, and configured idle policy SHALL not undercut the design floor of three PTOs.
3. THE wheel SHALL use lazy deadline invalidation or generation-checked entries so that replacing a timer cannot leave a stale firing that mutates a reused connection slot.
4. THE worker SHALL process due timers in bounded turns and SHALL not let a continuously readable UDP socket starve PTO, shutdown, or application-deadline work.
5. THE loss engine SHALL account retransmittable data at the frame/stream layer and SHALL not retransmit ACK-only or otherwise non-retransmittable frames as if they were lost application data.
6. THE runtime SHALL expose bounded per-core counters/gauges for PTO, loss, retransmission, ECN, pacing delay, timer-wheel occupancy, and expiry.

### Requirement 12: Evidence, Stability, and Agentic Surface

**User story:** As a maintainer and coding agent, I want every contract and unsupported capability discoverable and traceable, so that implementation and diagnosis do not depend on folklore.

1. THE spec and future implementation metadata SHALL identify operations, effects, required capabilities, error mappings, resource lifetimes, budgets, and verification obligations from authoritative declarations; it SHALL not introduce a hand-maintained shadow operation manifest.
2. THE HTTP/3 AX projection SHALL expose stable diagnostic IDs, protocol capability readiness, configured bounds, error mappings, and links to the invariants affected by an operation or configuration change.
3. Offline inspection SHALL be inert: it SHALL not bind a socket, perform a handshake, acquire providers, mutate configuration, or contact a remote peer.
4. Proposed automated repairs SHALL be revision-bound, previewable, and require explicit approval; no offline AX command may silently enable HTTP/3 or a crypto provider.
5. EVERY invariant SHALL have a stable ID, named owner, actionable failure, check, and falsifying example in the design artifact.
6. Implementation SHALL remain held under S1 until every required Mojo API, transitive runtime/library API, OS binding, generated-code dependency, and tooling API has an upstream stable marker inventory and a compatible reviewed pin.
7. No TLA+, Lean, or other formal proof SHALL be claimed or invented by this package; sans-I/O readiness for future formal work is a design property only.

## 4. Non-Functional Requirements

### 4.1 Performance and Measurement

1. THE hot path SHALL target zero general-heap allocations per established request after warm-up; no more than two amortized block acquisitions per request are permitted as a design ceiling `[design]`.
2. THE target deployment profile SHALL measure both steady-state and burst behavior with H3 mixed request traffic, including small unary, bounded body upload, response streaming, duplex traffic, loss, and multiple concurrent streams.
3. Every published comparison SHALL report throughput, p50, p99, p99.9, p99.99 and p99.999 latency, CPU/core, peak and per-connection memory, allocations/request, packet batch sizes, retransmissions, and standard deviation.
4. A benchmark result SHALL NOT be used as evidence or published as a decision result when standard deviation exceeds 3%.
5. The workload SHALL use an open-loop calibrated-peak method with at least five 30-second rounds at 90% of measured peak after settling, or at least 100,000 timed operations per point; it SHALL include full response delivery/acknowledgment semantics and avoid coordinated omission.
6. H3 results SHALL be compared on the same host, kernel, NIC, client, crypto suite, payload distribution, and route mix against Sweet H2 and the selected Flare reference revision. No cross-machine ratio SHALL be presented as a transport win.
7. Until measurements exist, all target values are `[design]` and all forecasts are `[est.]`; no design target is a claim that Sweet beats Flare.
8. For streaming paths, THE measurement SHALL publish a two-point memory-growth ratio at two declared concurrency/body-duration points; the acceptance analysis SHALL distinguish bounded per-stream buffering from total concurrency growth and compare observed RSS to the enforced memory ledger.

### 4.2 Reliability and Security

1. All untrusted packet, frame, stream, header, token, and compressed-field lengths SHALL be checked before growth or copying.
2. Every receive, transmit, stream, connection, table, timer, and work queue SHALL have a hard bound and explicit capacity action.
3. Peer-controlled identifiers and lengths SHALL not select unbounded memory, unbounded CPU loops, or cross-core raw pointers.
4. Unknown critical protocol behavior SHALL fail closed; RFC-permitted unknown extensions SHALL be ignored only where the relevant RFC explicitly permits it.
5. Crypto and field validation SHALL follow Philosophy Law L12; constant-time properties SHALL be established by review and measurement for the specific compiler/toolchain path, not assumed from source shape.

### 4.3 Compatibility

1. Public application behavior SHALL remain derived from the shared `CanonicalOpIR`; transport-specific capability failures SHALL be explicit and typed.
2. Linux Tier-1 features SHALL be optional and probe-gated; Tier-0 remains the compatibility and correctness reference.
3. All normative Mojo vocabulary SHALL follow Mojo 1.3.0: `def`, `mut`, `var`, `out`, `deinit`, `^`, `Pointer`, `StringSpan`, `Span[UInt8]`, `Array`, `length`, and `alloc(Layout[...])`. Specs SHALL NOT use deprecated `fn`, `borrowed`, `inout`, `StringRef`, `UnsafePointer`, or `DTypePointer`.

## 5. Requirement Traceability

| Requirement | Primary design sections | Governing evidence |
|---|---|---|
| 1 Shared operation contract | Design §§1–2, 10.1 | Constitution IX; Philosophy L2–L4; Operation IR §§1, 3 |
| 2 Crypto and TLS gate | Design §§3, 16 | Constitution I, VII, IX; Philosophy L12; RFC 9001 |
| 3 QUIC packet/frame semantics | Design §§3.3, 4–5 | RFC 9000 §§5, 8, 12–16, 19; RFC 9002 |
| 4 HTTP/3 and QPACK | Design §7 | RFC 9114; RFC 9204 |
| 5 Stream and overload semantics | Design §§7.2, 8, 9 | RFC 9114; Execution Model; Sweet Memory INV-M8 |
| 6 Alt-Svc and client connection | Design §§10.2–10.3 | RFC 7838; RFC 9114 |
| 7 0-RTT | Design §§3, 11 | RFC 9001; RFC 9114; Philosophy L10/L12 |
| 8 Extended CONNECT | Design §10.4 | RFC 9220; `sweet-websocket` contract |
| 9 Linux fast paths | Design §§6, 12 | Philosophy L8; Constitution VII/VIII |
| 10 Ownership and zero-copy | Design §9 | Sweet Memory INV-M1..M8; Philosophy L5/L6 |
| 11 Timers/loss | Design §5 | RFC 9000; RFC 9002; Execution Model |
| 12 AX/S1/evidence | Design §§14–16, 18 | Constitution I, IX, XIV; Operation IR §8 |

## 6. Evidence & Traceability

- Sweet Constitution: Principles I (verified vocabulary and S1), II (INV-M1..M8), III–IV (allocation budgets and variance gate), VII (Mojo-only shipped runtime), VIII (protocol-level optimization), IX (evidence precedence), X–XII (debuggability, verification, interface consistency), and XIV (AX).
- Sweet Engineering Philosophy: Laws L2–L4 (one IR, protocol seams, inert description), L5–L6 (core ownership and detach-before-park), L7–L9 (front-end discipline, kernel boundary, bounded work), L10 (honest outcomes), L11 (measurement), and L12 (crypto/parser verification).
- Canonical Operation IR: operation types, closed `Outcome`, shared transport mapping, capability-derived obligations, diagnostics `SW302`, and S1 hold.
- Execution Model: nonblocking workers, bounded event turns, independent request completion, timer fairness, and disconnect/capacity semantics.
- Sweet Memory: single-core ownership, one resetter, no cross-core pointers, I/O buffer liveness, scoped views, no hidden heap, reset completeness, and derivable memory budget.
- Primary protocol specifications: RFC 9000 (QUIC v1); RFC 9001 (TLS 1.3 and QUIC cryptography); RFC 9002 (loss detection and congestion control); RFC 9114 (HTTP/3); RFC 9204 (QPACK); RFC 9220 (Extended CONNECT over HTTP/3); RFC 7838 (Alt-Svc).
- Linux platform references for future implementation review: `recvmmsg(2)`, `sendmmsg(2)`, `udp(7)` (`UDP_GRO`, `UDP_SEGMENT`), `socket(7)` (`SO_ATTACH_REUSEPORT_EBPF`, `SO_TXTIME`), and the Linux FQ qdisc documentation. Kernel availability and ABI details are runtime-probed, not assumed.
- Flare is a design-study and measurement reference only; Constitution DR-02 prohibits treating it as Sweet's implementation foundation. The exact upstream revision and harness configuration MUST be pinned before comparative benchmark claims.


### GOAWAY and transport evidence

Stop new request admission on GOAWAY. Server boundaries SHALL be valid
client-bidirectional stream IDs and never increase. After the initial
maximum advisory, send the first ID that will not be processed within the
drain budget. Reject requests at or above that ID. Apply [CLI-08](../sweet-http-client/requirements.md)
on a fresh connection. Lower incomplete IDs are uncertain.

G-QUIC remains a pending native Mojo study. Require independent peer
interoperability, loss/reordering, migration, anti-amplification, shutdown
and fallback traces, bounded memory and matched H2/H3 loaded latency before
promotion. Apply the [memory matrix](../sweet-memory/design.md#zero-copy-boundary-matrix)
to datagram leases.

## Architectural review

### Loss recovery (Requirement 3, Requirement 9, Requirement 10, Requirement 11)

- **Identity** — A stream byte range stays the same when retransmission uses a new packet number on the owning QUIC connection.
- **Authority** — The owner checks timer generation, current deadline and outstanding ranges before scheduling recovery. An ACK can invalidate queued recovery work.
- **Ownership** — The connection owns recovery records and stream data. The UDP runtime holds submitted batch buffers through kernel retirement.
- **Lifetime** — Retire recovery data once acknowledged or abandoned with no remaining recovery references. Independently wait for every kernel reference before recycling batch storage.
- **Evidence (hypothetical)** — A delayed loss timer fires after slot reuse and sends old stream bytes on the replacement connection.

### Discovery and replay (Requirement 6, Requirement 7, Requirement 10)

- **Identity** — The original origin and logical request survive changes of alternative endpoint and racing connection.
- **Authority** — Recheck alternative validity and origin authentication before relying on a candidate. Check replay safety before early data and reassess request disposition before resending after rejection.
- **Ownership** — Discovery retains endpoint metadata. Each connection owner retains its handshake and packet state. Selecting a winner transfers request scheduling to that path.
- **Lifetime** — Expiry removes discovery permission. A losing path stops competing immediately but its timers must be fenced and submitted packets retired before freeing its state.
- **Evidence (hypothetical)** — A delayed H3 handshake wins after H2 has dispatched and a second copy of an unsafe mutation reaches the origin.
