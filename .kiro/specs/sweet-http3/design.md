# Design: Sweet HTTP/3

[Architectural review](requirements.md#architectural-review)

**Status:** Normative design; implementation is held under S1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`; every required API awaits an individual stable-marker audit.
**Authority:** Sweet Constitution; [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Execution Model](../sweet-api-framework/execution-model.md); [Sweet Memory](../sweet-memory/design.md); [Requirements](requirements.md).

## 1. Overview and Scope

Sweet HTTP/3 adds one protocol projection to the existing Sweet server. Its protocol core comprises QUIC v1, QUIC loss recovery and congestion-control interfaces, TLS 1.3 handshake integration, QPACK, HTTP/3, and RFC 9220 Extended CONNECT. A separate Linux adapter owns UDP sockets, kernel capabilities, batching, and event delivery. Neither layer owns route selection or application behavior: `CanonicalOpIR` remains the sole source of operation identity, effects, schema, transport, limits, and error mapping.

The architecture applies the same deterministic protocol engine to Tier-0 and Tier-1. Tier-1 may change how packets are received, steered, paced, and transmitted, but not how packets are authenticated, parsed, sequenced, or mapped to application operations.

**Readiness is gated.** TLS 1.3 and QUIC cryptography are pure Mojo by policy, but their APIs and implementations are not considered production-capable until the specific S1 and crypto gates pass. Until then, a request to enable HTTP/3 returns `SW302 unsupported_capability` before listener advertisement or admission. No temporary `rustls`, OpenSSL, foreign library, or cleartext substitute is allowed.

### 1.1 Design goals

- Strict, bounded implementations of RFC 9000/9001/9002/9114/9204/9220/7838.
- A sans-I/O state machine with callback-driven frame parsing and typed output intents.
- Identical application semantics across H1, H2, and H3 using the frozen `CanonicalOpIR`.
- One-owner-per-core memory and stream cancellation with no request arena pinned across a wait.
- A portable Linux baseline and capability-probed, measurable Tier-1 kernel fast paths.
- Explicit evidence, failure behavior, memory budgets, and agent-readable obligations.

### 1.2 Non-goals

- Replacing or duplicating the router, operation IR, schema registry, middleware model, or handler interface.
- HTTP/3 server push, unless a later separately ratified spec defines its security and resource contract. Push-related control frames are still parsed and validated as RFC 9114 requires.
- HTTP/3 datagrams or WebTransport; these require their own capability and bounds specification.
- Cross-core sharing of connection state or pointers, packet forwarding as a normal steering fallback, and unbounded per-origin caches.
- A foreign TLS/QUIC runtime, a silent crypto downgrade, or an unaudited production crypto implementation.
- Formal TLA+/Lean proofs in this package.

## 2. Component Architecture

```text
                  frozen CanonicalOpIR / AppPlan
                                |
       +------------------------+------------------------+
       |                        |                        |
     HTTP/1.1                 HTTP/2                   HTTP/3
                                                        |
       +------------------------+------------------------+
                                |
         shared request context, middleware, Outcome,
            response policy, observability contracts
                                |
        +-----------------------+-----------------------+
        |                                               |
   H3 protocol adapter                         HTTP/3 sans-I/O core
  stream/request binding                       QUIC + TLS seams
        |                                      QPACK + H3 codec
        |                                               |
   Linux UDP adapter <--- packets/events/intents ---> state machine
        |
    Tier-0: datagram I/O + TimerWheel pacing
    Tier-1: reuseport eBPF + mmsg/GRO/GSO + SO_TXTIME/FQ
```

### 2.1 Ownership boundaries

1. **Sans-I/O protocol core:** accepts packet bytes, explicit monotonic time, peer/local events, and crypto-provider results. Returns bounded parse outcomes, state changes, application events, and packet intents. It does not allocate outside the caller-provided budget, call syscalls, or retain unscoped views.
2. **TLS/crypto seam:** `TlsProvider` provides QUIC-specific TLS handshake progression and secret installation. `QuicCrypto` provides packet AEAD, header protection, key update, and Retry integrity functions. The interfaces expose typed failures and explicit key epochs; secret ownership and erasure obligations are recorded in §9.
3. **H3 adapter:** maps a validated HTTP/3 request stream into the same request context and `CanonicalOpIR` execution path as H1/H2. It maps `Outcome` back to H3 status, headers, body frames, stream resets, and cancellation.
4. **Linux UDP adapter:** owns descriptors, socket options, batched syscall buffers, reuseport maps/programs, pacing setup, and timer delivery. ABI details stay behind private platform seams.
5. **Application framework:** owns routing, middleware, body extraction, operation effects, response policy, and shared `sweet-websocket` bridging. H3 cannot introduce a second route registry.

Each connection has one owning worker. A worker alone mutates that connection's QUIC state, packet-number spaces, QPACK state, streams, arenas, timers, counters, and transmit queue. Any cross-core message is an owned value or receiver-owned byte copy; no pointer into the sender's connection or request storage crosses cores.

## 3. Crypto and TLS Integration

### 3.1 TLS 1.3 over QUIC

QUIC uses TLS 1.3 handshake messages and secrets but not TLS records. The handshake state machine therefore consumes and emits bounded CRYPTO data at the QUIC encryption levels. Transport parameters are included and authenticated through the TLS handshake as required by RFC 9001. The provider reports handshake progression, alerts, negotiated cipher suite, traffic secrets, and completion; it does not own the QUIC connection or packet schedule.

The versioned `TlsProvider` contract must state:

- Supported TLS 1.3 handshake and cipher-suite set.
- Secret installation and retirement at Initial, Handshake, and 1-RTT levels.
- Key update coordination and packet-number-space transitions.
- Authentication, certificate-validation, signature, and alert outcomes.
- Ownership and zeroization of transient secrets on success, error, abort, and teardown.

The `QuicCrypto` contract must state:

- AES-128-GCM, AES-256-GCM, and ChaCha20-Poly1305 AEAD seal/open operations.
- RFC 9001 header-protection masks and packet-number protection boundaries.
- QUIC Initial secrets and Retry integrity handling.
- In-place operation constraints, overlap guarantees, tag failure behavior, and secret/key lifetime.
- Constant-time expectations for secret-dependent operations and failure behavior.

No operation may fall back to a different cipher, plaintext, foreign runtime, or non-constant-time implementation when a configured primitive is missing. Such configuration fails with `SW302 unsupported_capability` before advertisement. A packet authentication failure is handled as a protocol input failure and MUST NOT expose unauthenticated plaintext to the H3 layer.

### 3.2 Crypto admission gate

Production admission requires, for every enabled primitive and selected compiler/toolchain path:

1. Applicable Wycheproof vector results and applicable CAVP evidence, with the exact source/version recorded.
2. Independent QUIC/TLS known-answer and interop coverage for packet protection, header protection, key derivation, Retry integrity, key update, and failure cases.
3. A constant-time audit covering generated machine code and relevant compiler transformations, not source-level intent alone.
4. Fuzzing and boundary review for nonce, packet-number, tag, key-epoch, and length handling.
5. S1 evidence that every required Mojo API, transitive library API, and OS binding carries a compatible upstream stable marker.
6. A reviewed release gate and an operational rollback/disable procedure that does not enable cleartext.

Passing one primitive's gate does not clear unrelated primitives or APIs. While any dependency remains uncleared, HTTP/3 remains unsupported. A `TlsProvider` trait seam is an architectural boundary, not permission to load an external implementation at runtime.

### 3.3 Retry and address validation

The server begins each connection subject to the QUIC three-times amplification limit until address validation. It tracks bytes received and sent for the relevant address-validation state and refuses output that would exceed the limit.

Retry address tokens are bounded, opaque, time-limited, and context-bound. Their authenticator (which may be HMAC as an implementation choice after crypto review) is separate from the Retry packet integrity tag mandated by RFC 9001. The implementation must not describe a token HMAC as the Retry integrity algorithm. Token rotation must allow a bounded validation overlap without accepting stale/forged tokens indefinitely.

Retry generation is a cold path. It must not allocate an unbounded token or connection record and must not violate anti-amplification accounting. Invalid, expired, or context-mismatched tokens leave the address unvalidated.

## 4. QUIC Packet and Connection State Machines

### 4.1 Packet processing pipeline

For each datagram, the owner executes a bounded pipeline:

1. Classify the datagram and validate minimum packet/header sizes before indexing bytes.
2. Parse version and connection IDs; route only to the selected owner.
3. Select packet-number space and key epoch, apply header protection, reconstruct packet number, then authenticate/decrypt in place when permitted by the receive-slab contract.
4. Parse frames through `parse_frame_into[H]` and a `FrameHandler`; each callback receives only length-checked fields scoped to the current packet.
5. Apply frame effects to the connection/stream state, update ACK/loss/ECN state, and produce bounded response intents.
6. Retire the input slab only after all borrowed parser views are dead.

An unauthenticated or malformed packet cannot mutate authenticated transport state. Parsing consumes only the declared payload slice. No parser attempts to resynchronize by scanning for a plausible next frame.

### 4.2 Frame parser

The parser uses a compact, table-driven dispatch path with a scalar reference implementation. The handler is called for all RFC 9000 §19 frame types and wire encodings, including frame variants (for example STREAM flag combinations and ACK with/without ECN). The parser does not instantiate a heap-owned or tagged frame collection. A callback may update its caller-owned state or emit a bounded error; it may not retain a `Span[UInt8]` beyond the packet's lifetime.

The RFC §16 varint codec validates the encoded length class, input availability, target integer range, and containing frame budget. Frame parsers validate each fixed and variable field before advancing. Unknown frame types are not silently treated as known; behavior follows QUIC's frame-type extensibility rules and packet context.

### 4.3 Connection and stream state

The state machine separates:

- Connection lifecycle: Initial/handshake/active, two-phase RFC 9114 §5.2 `GOAWAY` drain (`max_stream_id` advisory first, then the first rejected request ID after a bounded RTT grace. IDs at or above that boundary are unprocessed under CLI-08), closing, draining, retired.
- Packet-number spaces & coalesced datagrams: Initial, Handshake, and Application Data; the UDP receive pipeline loops over each datagram using each long-header packet's `Length` field (bounded by `max_coalesced_packets = 4`), accounting and decrypting `Initial + Handshake` / `Initial + 0-RTT + Handshake` per logical packet.
- Send/receive keys, `key_phase` FSM & AEAD limits: bounded `prev / current / next` 1-RTT key epochs enforcing RFC 9001 §6.6 confidentiality/integrity packet limits, bounded update frequency, `KEY_UPDATE_ERROR` on illegal phase flips, and explicit secret zeroization when `prev` retires.
- Local and peer transport parameters and flow-control counters.
- Locally initiated and peer-initiated bidirectional/unidirectional stream IDs.
- Stream send half and receive half, each with independent terminal state.
- ACK ranges, loss/PTO deadlines, congestion state, ECN state, and path validation state.

State transitions are single-owner operations. Active streams reside in four fixed-capacity, core-local **4-family parity-shifted `StreamSlab`s** (`_slot(sid) = (sid >> 2) & (CAP - 1)` for client-bidi, server-bidi, client-uni, server-uni, adapted from Flare `stream_slab.mojo` with parallel tag arrays, `SIMD[DType.uint64, 4]` readiness bitmasks, and zero overflow `Dict`). Path MTU discovery and ECN validation embed inline as flat zero-heap value structs inside `QuicConnSlot` (adapted from Flare `_pmtud.mojo` 72-byte RFC 8899 binary-search `PmtuDiscovery` gated on DF capability + black-hole fallback to 1200 B, and `_ecn.mojo` 24-byte RFC 9000 §13.4.2.1 `EcnValidator` using `Span[UInt64]` rather than heap `List`s). Stream ID direction and initiator bits are validated before stream-slot acquisition. Flow-control updates are monotonic within RFC-defined bounds. Stream-local errors reset only that stream; connection errors move the connection into closing and then draining. Closing/draining retain minimum protocol state for the applicable three-PTO interval before retirement. Timer events are generation-checked against the connection slot so an old deadline cannot mutate a reused slot.

### 4.4 Transport parameters and migration

Transport parameters are encoded and validated as a bounded TLS extension. The endpoint rejects malformed encodings, duplicate parameters where forbidden, out-of-range values, and prohibited changes with the corresponding QUIC transport error.

The implementation accounts for address migration and path validation separately from connection identity. A path change cannot transfer connection ownership: worker steering uses the stable destination connection ID, not source IP/port. Each path tracks independent `(cwnd, RTT, PMTU, PTO, anti_amplification_credit)` state, honors `disable_active_migration`, resets congestion/RTT/PMTU on peer IP change (preserving state only on NAT-rebinding port-only changes), and retires old `NEW_CONNECTION_ID`s within bounded rotation limits.

## 5. Loss Recovery, Congestion, ECN, and Timers

The loss-recovery engine follows RFC 9002 and receives explicit monotonic timestamps. It tracks sent packets and ACK/loss status within a bounded history, computes RTT samples and ACK delay, declares packet/time-threshold losses, updates congestion state, and determines PTO. The engine returns send/pacing intents; it does not sleep or call the kernel.

`CongestionController` is a narrow algorithm seam with explicit packet-acked, packet-lost, congestion-event, and available-credit operations. CUBIC with HyStart++ is the intended default after its implementation and interoperability gate. Reno is a deterministic test fallback. The selected algorithm and negotiated/runtime capability are visible in diagnostics; selecting Reno is never an implicit production response to a CUBIC error.

ECN code points are recorded on sent packets and received acknowledgments. ECN counters and validation follow RFC 9002. Invalid or non-monotonic feedback is not used to increase the congestion window; it follows the RFC's ECN-validation and recovery behavior. The server reports ECN validation failures and the chosen fallback state.

Every connection timer is registered with the owning core's `TimerWheel`: PTO, ACK delay, idle expiry, pacer wakeup when kernel EDT is unavailable, closing, and draining. Deadline replacement uses generations/lazy invalidation. The worker bounds timer work per turn and rechecks the earliest absolute deadline after interruption. It cannot sleep with due local work or an exhausted queue.

The effective idle timeout follows the RFC's non-zero negotiated endpoint values. The configured service policy targets a timeout no shorter than three PTOs; this is a policy floor, not a replacement for RFC timeout negotiation. An endpoint that disables its advertised idle timeout does not cause the other endpoint's timeout to be ignored.

## 6. Connection IDs, Worker Steering, and UDP Runtime

### 6.1 Connection ID routing

On Tier-1, the server's SCID format includes a versioned obfuscated worker identifier sufficient for the reuseport eBPF program to select the owning socket/worker on later packets, including after client IP/port migration. The program parses only bounded DCID bytes, performs no allocation, and returns a documented fallback action for packets it cannot safely classify. eBPF restrictions, supported lengths, maximum worker count, encoding collision behavior, and verifier constraints are design-time admission criteria.

The masking/integrity design must account for the eBPF instruction/verifier budget and key rotation. Do not assume a general-purpose AES or SipHash implementation is verifier-safe or cheap: select and document a bounded encoding that is both acceptable for the threat model and implementable in the target eBPF subset. The worker index is not exposed as plaintext where the scheme requires obfuscation. Unknown format versions and invalid encodings fail closed; there is no cross-core connection-state forwarding fallback.

### 6.2 Tier-0 and Tier-1 packet paths

| Stage | Tier-0 baseline | Tier-1 candidate |
|---|---|---|
| Ingress | Nonblocking datagram receive into a bounded owner-core slab | `recvmmsg(MSG_WAITFORONE)` with `UDP_GRO`, after runtime probing |
| Worker selection | Core-local socket ownership; stable CID routing where available | `SO_ATTACH_REUSEPORT_EBPF` using server SCID-encoded worker steering |
| Egress | Ordinary datagram send; one packet per datagram | `sendmmsg` and `UDP_SEGMENT` GSO for compatible 1-RTT batches |
| Pacing | Core-local `TimerWheel`, monotonic time | `SO_TXTIME` + Linux FQ qdisc EDT pacing |
| Capability failure | Remain on ordinary datagram path | Disable only failed optimization, report reason, preserve protocol behavior |

The adapter normalizes GRO aggregates into bounded datagram slices before protocol processing and records GSO segmentation boundaries before send. Both `BatchReceiver` (`recvmmsg` + inline 8-byte-aligned CMSG ECN extraction) AND **`BatchSender` / `GsoSender`** (`sendmmsg` + `UDP_SEGMENT`) pre-wire their `mmsghdr`/`iovec`/`sockaddr`/`cmsg` structures once at worker startup inside `BlockPool` (eliminating Flare `udp/batch.mojo`'s per-call 4× `malloc`/`free` bug on TX) and re-arm ONLY slots `0..prev_count` from the previous tick so cold slots stay untouched in L1d. Packet accounting, encryption boundaries, ACK/loss tracking, and anti-amplification bytes count logical QUIC datagrams, not merely syscalls or aggregate buffers.

`SO_TXTIME` is enabled only after socket and FQ-qdisc capability checks. A setup error, unsupported kernel, `ENOSYS`, or runtime pacing error transitions to TimerWheel pacing; it must never mean “send immediately without pacing.” TimerWheel pacing is the correctness fallback and is separately measured.

## 7. HTTP/3 State and Compliance

### 7.1 Stream types and control stream

Each peer may create the RFC-required critical streams and control stream under RFC 9114 constraints. The receiver validates stream type before accepting payload, enforces one control stream per sender, and requires SETTINGS as the first frame on that control stream. Loss of a critical stream is a connection error. Control frames are parsed only on the control stream; request frames are parsed only in legal request-stream positions.

`DATA`, `HEADERS`, and `PUSH_PROMISE` on a control stream are rejected with `H3_FRAME_UNEXPECTED`. HTTP/2-reserved frame types `0x02`, `0x06`, `0x08`, and `0x09` are rejected with the same code. HTTP/2-reserved or invalid HTTP/3 SETTINGS identifiers are rejected with `H3_SETTINGS_ERROR`. These checks occur before table growth or application dispatch.

Unknown extension frames and settings are handled only as RFC 9114 permits. This does not authorize treating known reserved H2 frame types or identifiers as unknown extensions. SETTINGS values are validated, duplicates handled per the RFC, and peer values applied before affected streams proceed.

### 7.2 Request stream machine

The request-stream state machine:

1. Reads a complete HEADERS field section under compressed/decompressed bounds.
2. Validates pseudo-header ordering and uniqueness, required request pseudo-headers, lowercase field names, field values, and prohibited connection-specific fields.
3. Resolves method/authority/path and operation using the shared frozen router.
4. Runs the same ordered metadata extractors and at most one body-consuming extractor prescribed by `CanonicalOpIR`.
5. Delivers stream body chunks subject to per-stream and connection flow control and application body budgets.
6. Serializes response headers and body with the common response policy and bounded H3 framing.
7. Completes, half-closes, or resets the stream, releasing request-scope state through the common success/error/abort completion path.

The request parser never buffers a body solely to make H3 semantics differ from H1/H2. A streamed body can backpressure its stream and connection. Response body bytes remain charged until the last send completion or connection retirement.

### 7.3 QPACK profile

The default is static-table-only: dynamic table capacity and blocked streams are both zero. This removes dynamic-table memory and QPACK dependency blocking from the common profile. The 99 QPACK static indices resolve through immutable descriptors containing a `KnownHeaderId` for recognized names and a compact static-value descriptor; no per-header string allocation is needed.

The optional dynamic profile is explicitly selected for bandwidth-constrained use. It uses bounded ring-buffered state in `ConnectionArena`, with separate encoder and decoder instruction limits, dynamic table byte/entry capacities, and a configured blocked-stream ceiling. The profile is not enabled by changing a peer-provided setting alone: local resource policy caps negotiated values. Instruction parsing validates lengths before reservation. Eviction, references, Required Insert Count reconstruction, acknowledgments, cancellation, and blocked-stream release follow RFC 9204. A stream cannot wait indefinitely; its blocked state consumes a counted slot and is cancelled/reset at deadline or capacity refusal.

### 7.4 Header validation and lookup

One comptime byte-class lookup table is the authoritative scalar classifier for field-name/value validation. Header decoding validates syntax and limits before copying values. Known names map to `KnownHeaderId`; unknown names may be represented as a scoped byte view only while the packet/arena epoch remains live, or copied into request-owned bounded storage when they escape that scope.

Pseudo-headers are validated before normal fields; repeated or misplaced pseudo-headers fail the request stream. Header-list size accounts both encoded and decoded bytes with overflow-safe arithmetic. No header map may grow from peer input without an explicit budget reservation.

## 8. Error Mapping, Rejection, and Backpressure

QUIC errors, HTTP/3 errors, application failures, and cancellation remain distinct typed domains:

- A transport violation uses the QUIC transport error and closes the connection where required.
- An H3 connection error closes the H3 connection with an H3 error code.
- A request-stream error resets only the affected stream.
- A declared application `Fail(E)` uses the existing operation error/status mapper.
- `Abort(PeerClosed)` cancels only the associated stream scope unless connection teardown requires broader cancellation.
- Capacity shedding uses a documented stream/HTTP response action and a metric; it is not misreported as malformed syntax.

The server reserves bounded control/close output so overload cannot prevent essential connection teardown. All limits are checked before growth: concurrent stream slots, receive slabs, connection and request arena blocks, header-list bytes, compressed field bytes, QPACK ring bytes, blocked streams, queued packets, response bytes, pending operations, timers, and per-worker cross-core owned messages.

For an early application rejection while upload continues, the server sends the response if possible and sends `STOP_SENDING(H3_NO_ERROR)` for the request receive direction. It does not send an application error as a connection close. The peer may continue to send briefly before reset propagation; those bytes are bounded and discarded under the stream's terminal state.

## 9. Memory Ownership, Lifetimes, and Allocation

### 9.1 Memory Ownership & Lifetime Table

The table applies INV-M1 through INV-M8. The request runner is the only resetter of a request arena; completion on success, failure, or cancellation follows the same cleanup path.

| Object / view | Owner and allocation tier | Lifetime and release | Error/cancellation behavior | Invariants |
|---|---|---|---|---|
| Frozen operation tables, QPACK static descriptors, field byte-class LUT | Process; static/read-only | Process lifetime | No mutable request state | M6, M8 |
| Per-core UDP receive slabs | Owning worker; bounded receive pool | Return after all parser views and kernel use end | Drop/retire only after ownership returns | M1, M4, M5 |
| QUIC connection record and `ConnectionArena` | One connection owner core; slot/block pools | Close/drain completion, then owner-core retirement | Cleanup once after timers, streams, and I/O borrowers retire | M1, M2, M7 |
| Packet plaintext/ciphertext scratch | Connection owner; receive/TX slab | One packet operation or send completion | Authentication failure exposes no plaintext; wipe secret-bearing scratch as required | M1, M4, M5, M6 |
| TLS/QUIC traffic secrets and key epochs | Provider/connection owner; bounded secret storage | Epoch retirement or connection teardown | Erase through defined teardown on all exits | M1, M7 |
| QUIC sent-packet/loss records | Connection owner; bounded connection storage | ACK, loss retirement, or connection teardown | Never retain packet buffer beyond I/O completion | M1, M4, M8 |
| Stream and QPACK state | Connection owner; stream slots and `ConnectionArena` | Stream terminal state and last borrower retirement | Reset stream state independently; release dynamic state once | M1, M2, M7, M8 |
| Parsed H3 headers and body views | Request runner; scoped input views/request storage | Request completion or input buffer retirement | Copy only at ownership-tier escape; never survive arena epoch | M2, M5 |
| `RequestArena` (64 KiB base) | Request runner; owning core's `BlockPool` | Reset on common completion path | Before park, compact continuation then reset | M1, M2, M7 |
| `PendingSlot` (256 bytes) | Owning core's slot pool | Operation completion, peer reset, deadline, or shutdown | Generation-check late completions; one terminal release | M1, M3, M7, M8 |
| Response write slab (128-byte headroom) | Connection/worker TX pool | Final send completion or kernel retirement | Retain until all send/GSO references retire | M1, M4, M5 |
| GSO batch and `SO_TXTIME` metadata | Owning worker TX pool | Completion or definite send failure | Preserve logical packet ownership and counters | M1, M4, M8 |
| Timer wheel entries | Owning core | Deadline fire or generation-checked lazy invalidation | Stale entry cannot touch reused connection slot | M1, M7, M8 |
| SCID routing metadata and rotation keys | Process configuration plus owner connection | Key epoch/rotation policy; connection retirement | Invalid version fails closed; never exposes a cross-core pointer | M1, M3, M8 |
| Alt-Svc client cache entries | Client worker/origin-cache owner | Expiry, replacement, or client teardown | Malformed entry rejected; bounded eviction | M1, M8 |
| Cross-core control/completion message | Receiver-owned queue slot; owned transfer or copy | Consume at receiver | No sender arena/pool pointer; late generation rejected | M3, M7 |

### 9.2 INV-M1..M8 application

- **INV-M1 — single owner:** a connection, arena, pool, receive ring, timer wheel, and slot has exactly one owning core; allocation and free occur on that core.
- **INV-M2 — one resetter:** the request runner resets each request arena once; no stream callback or provider resets it directly.
- **INV-M3 — no cross-core pointers:** ownership transfer uses `^` or bytes copied to receiver-owned storage. A worker ID in a SCID is a routing value, never a pointer.
- **INV-M4 — I/O liveness:** every in-flight kernel buffer remains live until definitive completion; request arenas are never I/O targets.
- **INV-M5 — view scope:** `Span[UInt8]` and `StringSpan` remain within their backing buffer epoch; escaping data is copied or moved to an owned tier.
- **INV-M6 — no hidden heap:** hot-path allocations come only from named, budgeted arenas/pools; QPACK and packet processing do not create untracked `List[UInt8]` copies.
- **INV-M7 — reset completeness:** cleanup callbacks run exactly once and then reset; reset is idempotent; stale timer/completion generations cannot resurrect retired state.
- **INV-M8 — bounded memory:** all fixed and variable capacity is in the startup budget; admission refuses before reservation exhaustion.

### 9.3 Allocation and zero-copy strategy

The common receive path reuses bounded datagram slabs and may decrypt in place only after exclusive ownership is established. Header parsing is view-based until request or operation lifetime requires retention. The response serializer writes HTTP/3 frame varints backwards into 128 bytes of TX headroom and returns a split header/body view; packet sealing writes into the egress batch. These views are scoped to the TX slab and are not generalized as application-owned buffers.

When a handler parks, the framework copies or moves only live continuation fields into the 256-byte `PendingSlot`; it resets the 64 KiB `RequestArena` before waiting. A continuation too large for the fixed slot is rejected or uses a separately budgeted overflow path explicitly declared by the operation; no hidden arena pinning is allowed.

No per-request heap `String`, dynamic QPACK table allocation, per-packet intermediate `List[UInt8]`, or unbudgeted dictionary is permitted on the hot path. Cold error/handshake/Retry paths may do additional bounded work but remain within explicit pools and budgets. Keys and secret scratch are handled under the crypto gate's zeroization contract.

### 9.4 Derivable memory budget

The startup/freeze admission check must derive a per-worker and process upper bound. Define:

```text
RSS_http3 <=
  process_static_tables
  + cores * (
      max_connections * (hot_conn_meta + cold_conn_state
                         + max_streams * stream_slot
                         + max_qpack_bytes
                         + max_loss_history
                         + connection_arena_cap)
      + receive_slab_count * receive_slab_size
      + tx_slab_count * (128 + tx_payload_cap)
      + gso_batch_count * gso_batch_cap
      + pending_slot_count * 256
      + timer_capacity * timer_entry
      + control_reserve
    )
  + bounded_client_alt_svc_cache
```

All terms are nonnegative configured constants with named metrics. Shared buffers are charged once to their current owner; a copy charges a second reservation before it starts; a moved buffer transfers its charge. Kernel socket memory is measured and reported separately if it is not directly reserved by Sweet. The memory check runs before listener bind and rejects configurations whose sum exceeds the worker/process cap. There is no assumption that a logical byte limit by itself bounds allocator or kernel RSS.

## 10. HTTP/3 Application Integration and Extended CONNECT

### 10.1 Shared execution

The H3 adapter converts validated request fields into the same request value used by HTTP/1.1 and HTTP/2. Routing and operation lookup use the frozen `AppPlan`; middleware order, `Outcome` semantics, extractors, schemas, statuses, problem details, response headers, body limits, and observability context are shared.

The H3 adapter must not hold QPACK views or packet-slab views after request dispatch unless their backing owner explicitly lends them for the request's complete lifetime. The request runner owns arena reset and follows the shared reverse-cleanup path. On a stream reset, its continuation receives `Abort(PeerClosed)` once and unrelated streams remain live.

### 10.2 Alt-Svc

The server middleware emits `Alt-Svc: h3=":port"; ma=...` only after HTTP/3 is crypto-ready and bound. The configured authority/port and `ma` value are validated at freeze/start; no malformed value is interpolated into a header. The advertisement is omitted during startup, after capability loss, and during shutdown/drain.

The client cache is keyed by normalized origin and stores bounded alternative authority, protocol ID, expiry, and provenance. Cache entries are parsed strictly, aged monotonically, and replaced/evicted under a fixed capacity. Invalid entries do not poison a valid prior entry. Clear operations and cache metrics are origin-cardinality bounded.

### 10.3 HTTP/3 versus HTTP/2 race

The client may race connection establishment for H3 and H2, but the operation's request bytes are not sent on either candidate until a single winner is selected. Candidate establishment and winner selection are generation-checked. On winner selection, the request is submitted once. Losing candidates are cancelled, drained/closed, and cannot later send the request. If the race deadline expires, the configured protocol fallback policy applies before request submission.

### 10.4 RFC 9220 Extended CONNECT

The H3 adapter recognizes Extended CONNECT only where the operation declares `Duplex` and the provider graph includes the WebSocket capability. It validates `:method = CONNECT`, `:protocol = websocket`, `:scheme`, `:authority`, `:path`, and the required WebSocket handshake fields before changing stream mode.

After acceptance, bytes flow between the HTTP/3 stream and the existing `sweet-websocket` frame engine. The H3 adapter maps stream closure/reset into the WebSocket close/cancellation contract and applies both H3 flow control and WebSocket backpressure. Handshake rejection stays an HTTP response; invalid transport framing remains a stream/connection error. No bespoke websocket route table or new handler signature is introduced.

## 11. Client Early Data and Replay

0-RTT eligibility is derived from the frozen operation's declared effects, not inferred from a method alone. Operations with durable writes, external side effects, non-idempotent task enqueue, or unclassified providers are ineligible by default. An operation is eligible only when its effect graph is explicitly replay-safe, server policy permits early data, and the client has valid early-data keys.

The client records whether early data was accepted or rejected. If rejected, replay is a new 1-RTT submission under the same operation deadline and only after checking the frozen replay-safety declaration. It cannot create a second application invocation after server acceptance. Unknown/ambiguous handshake outcome does not permit automatic replay of a side-effecting operation. The result is a typed transport outcome with enough diagnostic context to distinguish rejected early data from an application error.

The server's anti-replay policy is part of the production crypto/security gate. No early-data success implies exactly-once processing or durable commit. Durable operation semantics continue to use their existing receipts and idempotency contracts.

## 12. Performance Tiers and Measurement

### 12.1 Targets

Every value below is a target, not a claim of existing performance.

| Area | Tier-0 target | Tier-1 target | Status |
|---|---|---|---|
| Hot-path heap allocations | 0 general-heap allocations/request after warm-up; at most 2 amortized pool-block refills | Same | `[design]` |
| Small unary request latency | H3 p50 ≤ 1.25× H2 p50 and p99 ≤ 1.35× H2 p99 on same-host Profile A | H3 p50 ≤ H2 p50 and p99 ≤ 1.15× H2 p99 on same-host Profile A | `[design]` |
| Throughput | At least 80% of H2 request throughput/core on same-host Profile A | At least 1.2× Tier-0 H3 throughput on Profile A if kernel features are supported | `[design]` |
| Parked state | 256-byte `PendingSlot` plus separately charged live continuation, not a pinned 64 KiB request arena | Same | `[design]` |
| QPACK common profile | 0 dynamic-table bytes and 0 blocked streams | Same by default; optional dynamic profile bounded by configuration | `[design]` |
| Variance | Standard deviation ≤ 3% for publishable point | Standard deviation ≤ 3% for publishable point | `[design]` gate |
| Flare comparison | Report only against pinned revision, same host and workload; no predeclared win | Demonstrate a repeatable advantage in targeted paths before claiming “beats Flare” | `[design]` gate |

The H2 comparisons are transport and protocol comparisons, not cross-machine ratios. If H2's crypto/runtime setup differs, the difference must be reported and the run cannot support a H3-specific ratio claim. Failure to meet a target triggers analysis and a documented decision; it does not authorize dropping protocol checks or changing the workload.

### 12.2 Measurement method

Use the repository's calibrated open-loop `wrk2` methodology after server and client warm-up: settle, locate peak, then run five 30-second rounds at 90% of peak. For micro-components not expressible as a service workload, gather at least 100,000 timed operations per point but do not use microbenchmarks alone to justify architecture. A result is decision-eligible only when stdev is at most 3%.

Required profiles:

- **Profile A:** mixed small unary GET/POST, authorization middleware, schema validation, and response encoding.
- **Profile B:** bounded uploads including accepted and early-413 paths.
- **Profile C:** server-stream and duplex/WebSocket traffic with slow consumers.
- **Profile D:** many concurrent streams with controlled packet loss, reordering, migration, and ECN where the test path supports it.

Report p50, p99, p99.9, p99.99, p99.999, throughput, CPU/core, allocations/request, RSS and memory ledger, packet sizes, syscalls/request, GSO/GRO batch sizes, RTT, loss, retransmission, PTO, congestion window, ECN validation, pacing delay, queue depths, and connection/stream refusal counts. For streaming paths, publish a two-point memory-growth ratio at declared concurrency/body-duration points and compare observed growth with bounded per-stream buffering and the enforced ledger. Compare Tier-0/Tier-1 and Sweet H2/Flare under identical machine, kernel, NIC, client, crypto, payloads, and operation mix. Pin Flare revision and exact harness configuration. No result with >3% stdev is published or used for an architectural decision.

### 12.3 L1i and cold-path discipline

QUIC varints, packet headers, H3 frame headers, QPACK static lookup, and scalar byte classification are compact, table-driven hot-path candidates in `.text.sweet.hot`. The common path must avoid broad route-specific monomorphization and large inlined error formatting. Handshake, Retry, malformed-packet formatting, and diagnostic rendering are cold paths and should be outlined (`@noinline` where stable and supported). The actual section placement, code size, L1i behavior, and CPU frontend benefit are `[est.]` until measured; no static instruction count is claimed as a result.

## 13. Component Interactions

| Component | HTTP/3 interaction | Ownership/failure constraint |
|---|---|---|
| `CanonicalOpIR` / router | Supplies route, `Unary`/`ServerStream`/`Duplex`, schemas, effects, limits, error mapping, and AX obligations | Single source of truth; no H3 shadow manifest |
| HTTP/1.1 and HTTP/2 | Share operation dispatch, middleware, response policy, outcomes, and metrics | Transport-specific framing remains in its protocol adapter |
| `sweet-memory` | Supplies per-core pools, arenas, slots, headroom slabs, ownership law, and budgets | INV-M1..M8; no request arena held across I/O |
| `sweet-lifecycle` | Enables H3 only after crypto/provider readiness; drains H3 admission before connection shutdown | Readiness false before drain; shared shutdown budgets |
| `sweet-websocket` | Receives RFC 9220 accepted stream as a `Duplex` transport | Same framing, close, and backpressure rules |
| `sweet-observability` | Records bounded transport, connection, stream, congestion, pool, and error metrics | Core-local writes; no unbounded origin/SCID labels |
| `sweet-agent-experience` | Projects IDs, effects, capabilities, budgets, errors, checks, and impact links | Offline inspection is inert; derived from authoritative IR |
| Linux platform adapter | Binds sockets, probes optional features, performs batch I/O and pacing | ABI isolated; no change to protocol state semantics |

ORM and application providers remain behind the existing operation/provider graph. An H3 operation with a DB or outbound capability has the same transaction, cancellation, deadline, and commit-receipt semantics as its H1/H2 counterpart. A transport reset does not imply database rollback after an uncertain commit; application-level durability rules remain authoritative.

## 14. Invariants and Verification Obligations

These are design and future verification obligations, not claimed proofs. A check must identify its evidence artifact and failure action before implementation promotion.

| ID | Owner | Invariant / falsifying example | Required check and failure action |
|---|---|---|---|
| H3-I1 | QUIC packet core | A malformed varint/frame length cannot read beyond its packet; falsifier: truncated 8-byte varint accepted | Boundary/property fuzz; typed reject before state mutation |
| H3-I2 | QUIC packet core | Unauthenticated packet bytes cannot mutate transport/application state; falsifier: bad AEAD tag advances stream offset | Crypto negative vectors and state-diff test; reject packet |
| H3-I3 | Connection owner | One core exclusively mutates/frees a connection; falsifier: migrated source tuple moves a connection pointer across cores | Migration/steering test and owner-generation assertions; fail closed, no pointer forwarding |
| H3-I4 | QUIC admission | Pre-validation sent bytes never exceed 3× received bytes; falsifier: Retry/ACK burst exceeds budget | Deterministic amplification accounting test; suppress output |
| H3-I5 | H3 frame parser | Reserved H2 frame types and H2 settings IDs fail with prescribed H3 errors; falsifier: `0x08` accepted as extension | RFC conformance cases; reject with `H3_FRAME_UNEXPECTED` / `H3_SETTINGS_ERROR` |
| H3-I6 | QPACK | Default dynamic table and blocked-stream capacity are zero; falsifier: peer inserts a table entry in default profile | Settings and allocation audit; reject protocol violation |
| H3-I7 | H3 control-stream parser | `DATA`, `HEADERS`, or `PUSH_PROMISE` on control stream fails connection with `H3_FRAME_UNEXPECTED`; falsifier: handler dispatch occurs | Stream-state conformance test; close connection |
| H3-I8 | Request runner | Parking detaches owned continuation and resets 64 KiB request arena; falsifier: DB-waiting request retains an arena block | Park/cancel/timeout fault-injection memory test; reject promotion |
| H3-I9 | Stream adapter | `RESET_STREAM` and `STOP_SENDING` affect independent halves; falsifier: receive stop destroys still-valid response send | Bidirectional reset state-machine cases; isolate correct half |
| H3-I10 | H3 overload | Early 413/rejection stops inbound upload with `H3_NO_ERROR` and preserves response attempt; falsifier: connection-wide application close | Slow-upload/early-rejection integration case; stream-local action |
| H3-I11 | Linux egress | `SO_TXTIME` failure never results in unpaced fallback; falsifier: `ENOSYS` followed by immediate send | Capability fault injection; route through TimerWheel and increment fallback metric |
| H3-I12 | Client race | At most one raced connection sends a request; falsifier: delayed loser sends after winner selection | Deterministic race/cancel test with request counter; cancel loser before submit |
| H3-I13 | 0-RTT client | Rejected early data is replayed only for declared replay-safe operations; falsifier: durable write automatically replays | Effect-derived eligibility and rejection tests; return typed outcome |
| H3-I14 | Crypto owner | Missing or uncleared crypto capability yields `SW302` before advertisement; falsifier: server emits Alt-Svc while provider is unavailable | Startup/readiness negative test and dependency audit; keep H3 disabled |
| H3-I15 | QPACK/H3 memory owner | Every peer-controlled growth reserves against `INV-M8`; falsifier: decoded headers exceed budget before refusal | Allocation-counting and high-water saturation test; refuse before growth |
| H3-I16 | AX owner | Public operation capability/effect/error/lifetime data derives from `CanonicalOpIR`; falsifier: a hand-maintained H3-only mapping differs | IR snapshot consistency check; reject stale projection |

Formal state-machine readiness: all protocol transitions consume explicit state, bytes, events, and monotonic time, making them suitable for future abstraction/refinement. No TLA+/Lean artifacts or proof results are asserted here.

## 15. AX Surface (Principle XIV)

The package's future AX projection is generated from `CanonicalOpIR`, transport configuration, and the invariant registry. For each H3-reachable operation it exposes:

- Stable operation ID and transport capability (`Http3`, optional `WsExtendedConnect`).
- Declared effects and required providers, including replay-safety eligibility for 0-RTT.
- Request/response byte, stream, timeout, and memory bounds.
- Error mapping across application outcomes, H3 stream errors, and QUIC connection errors.
- Resource lifetimes for request arena, connection arena, pending slot, stream, and output slab.
- Required crypto/platform capabilities and current state (`ready`, `held`, or `unsupported`), with `SW302` explanation.
- Verification obligations and affected invariant IDs H3-I1..H3-I16.

Offline inspect/diff/impact operations read frozen metadata only and never bind sockets, handshake, mutate Alt-Svc, or instantiate TLS. A proposed change such as enabling dynamic QPACK or early data must show the exact resource/effect delta and a revision-bound preview before an operator can apply it. No AX projection claims that a selected check is a passing test or that a test is a proof.

## 16. S1 Stability Hold and Release Gate

This specification defines syntax-independent contracts. It does not establish that any Mojo API is stable merely because the toolchain version is stable. Under Constitution Principle I and S1:

1. Implementation, spikes, and promotion remain held until every required Mojo API and all implicit/transitive APIs have an upstream stable marker, including `Pointer`, layout/allocation operations, networking/OS bindings, atomics, SIMD (if used), crypto primitives, trait/metaprogramming features, generated code, and build/runtime support.
2. Each API inventory records exact symbol, upstream marker evidence, minimum compatible toolchain, transitive dependencies, and review date.
3. Any unmarked API keeps the dependent feature held. No substitution with a different unreviewed API or foreign helper is permitted.
4. A stable marker review and crypto validation are separate gates; passing one does not satisfy the other.
5. Before production enablement, run the RFC, crypto, memory, race, fault-injection, interop, allocation, and variance-gated performance checks specified here and in `requirements.md`.
6. N1 source/build/package/runtime audits must confirm there is no foreign shipped runtime dependency, including dynamically loaded helpers and transitive shared libraries.

`SW302 unsupported_capability` is the explicit externally visible result of a held/unavailable feature. It is not a success-shaped fallback and must include a bounded diagnostic naming the unmet capability without exposing secrets.

## 17. Non-Goals and Deferred Decisions

1. **No production TLS/QUIC crypto before gates:** Wycheproof/CAVP, constant-time audit, S1 API inventory, and N1 audit remain mandatory.
2. **No foreign runtime fallback:** no OpenSSL, rustls, or other foreign runtime crypto or QUIC library.
3. **No unbounded dynamic QPACK:** dynamic QPACK is opt-in and bounded; the default is static-only with no blocked streams.
4. **No H3 push:** parsing/validating applicable control semantics does not enable server push.
5. **No WebTransport/HTTP datagrams:** separate future capability/spec.
6. **No generic cross-core migration of live connections:** SCID routing prevents packet forwarding; ownership is stable for connection lifetime.
7. **No claim of beating Flare from design alone:** comparative results require pinned source, same-host workload, and <=3% stdev.
8. **No invented formal proof:** future TLA+/Lean work may project these state machines but is outside this package.
9. **No unconditional assumption that Tier-1 APIs exist:** eBPF, GRO/GSO, `SO_TXTIME`, qdisc, and syscall support are probed and independently gated.
10. **No fixed worker-ID cryptographic construction mandated here:** the exact SCID masking/integrity mechanism is a design review decision constrained by verifier support, threat model, rotation, and no raw-ID exposure; it must be selected and evidenced before implementation.

## 18. Evidence & Traceability

### 18.1 Governing repository sources

- `sweet/.specify/memory/constitution.md`: S1 and Mojo vocabulary (Principle I), INV-M1..M8 (II), measurement and allocation budgets (III–IV), Mojo-only runtime (VII), kernel/protocol optimization (VIII), evidence precedence (IX), verification (XI), release and AX (XIII–XIV).
- `.kiro/specs/sweet-api-framework/philosophy.md`: Laws L2–L12; specifically L2 single source of truth, L3 sans-I/O deep modules, L5/L6 ownership and detach-before-park, L7 CPU frontend discipline, L8 Linux batching/steering/pacing, L9 bounded resources, L10 failure semantics, L11 benchmark discipline, L12 crypto/parser verification.
- `.kiro/specs/sweet-api-framework/operation-ir.md`: `CanonicalOpIR`, transport kinds, `Outcome`, capability-derived verification, `SW302`, shared H1/H2/H3 surface, and S1 hold.
- `.kiro/specs/sweet-api-framework/execution-model.md`: bounded worker turns, connection ownership, parsing/dispatch boundaries, pending completion and capacity failure behavior.
- `.kiro/specs/sweet-memory/design.md`: arena and pool ownership, request resetter, view scope, in-flight I/O liveness, bounded memory equation, debug checks, and zero-heap target.
- `.kiro/specs/sweet-lifecycle/requirements.md`: readiness, listener admission, and bounded shutdown semantics.
- `sweet-websocket` spec: existing `Duplex`, websocket framing, close, and backpressure contract (consume its ratified design before implementation).

### 18.2 Protocol and platform sources

- RFC 9000: QUIC version 1; connection IDs and migration (§5), address validation/amplification and Retry (§8), connection lifecycle (§10), ACK/loss signaling (§13), datagram/varint/frame formats (§§12, 16, 19).
- RFC 9001: TLS 1.3 integration, QUIC key schedule, packet protection, header protection, and Retry integrity.
- RFC 9002: loss detection, PTO, congestion control, ECN, and pacing.
- RFC 9114: HTTP/3 streams, control stream, SETTINGS, frame legality, error codes, field sections, and HTTP/2-reserved values.
- RFC 9204: QPACK static/dynamic tables, encoder/decoder streams, blocked streams, and field-section decoding.
- RFC 9220: Extended CONNECT over HTTP/3.
- RFC 7838: Alt-Svc advertisement and alternative service handling.
- Linux man-pages/kernel documentation: `recvmmsg(2)`, `sendmmsg(2)`, `udp(7)` (`UDP_GRO`, `UDP_SEGMENT`), `socket(7)` (`SO_ATTACH_REUSEPORT_EBPF`, `SO_TXTIME`), eBPF verifier documentation, and FQ qdisc documentation. Exact kernel ABI/capability evidence is required at implementation review.
- Cryptographic evidence for release: applicable Wycheproof and CAVP sources, named and version-pinned in the release evidence bundle; independent constant-time review against generated code.

### 18.3 Evidence status

The RFCs and governing repository specifications establish normative protocol and architecture constraints. Performance numbers in §12 are `[design]` targets only. Memory constants must be configured and measured for the selected deployment; no peak RSS or throughput measurement is claimed. Crypto is gated, no RFC interoperability result is claimed, and no formal proof is claimed.

