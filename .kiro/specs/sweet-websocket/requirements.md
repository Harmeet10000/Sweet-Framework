# Requirements Document: Sweet WebSocket (`sweet-websocket`)

**Status:** Normative specification (Draft pending owner review) · **Toolchain:** Mojo `>=1.3.0,<1.4.0` ([S1](../sweet-api-framework/mojo-stability.md) holds Mojo implementation; [N1](../sweet-api-framework/native-migration.md) requires pure-Mojo runtime and libraries).
**Authority:** Conforms to [Sweet Constitution](../../../sweet/.specify/memory/constitution.md), [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md), [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Execution Model](../sweet-api-framework/execution-model.md), and [Sweet Memory](../sweet-memory/design.md).
**Supersession:** Supersedes Component 13 ("WebSocket Manager") in [archived design](../../../docs/history/sweet-api-framework/design.md) (§Component 13, lines 809–1009) and retires all 0.26-era spellings (`@value`, `fn`, `inout`, `alias`, `DTypePointer`, unbounded `Dict[String, List[Int]]` topic registries, connection-lifespan heap arenas, `raises` hot paths, and unvalidated separate-pass unmasking).

---

## Introduction

This document specifies the functional and non-functional requirements for **Sweet WebSocket (`sweet-websocket`)**: Sweet's pure-Mojo, sans-I/O, full-duplex WebSocket server and client subsystem implementing [RFC 6455](https://www.rfc-editor.org/rfc/rfc6455.html) (HTTP/1.1 Upgrade), [RFC 8441](https://www.rfc-editor.org/rfc/rfc8441.html) (Bootstrapping WebSockets with HTTP/2 Extended CONNECT), [RFC 9220](https://www.rfc-editor.org/rfc/rfc9220.html) (Bootstrapping WebSockets with HTTP/3 Extended CONNECT), and [RFC 7692](https://www.rfc-editor.org/rfc/rfc7692.html) (`permessage-deflate`, pure-Mojo gated).

`sweet-websocket` delivers five load-bearing guarantees across all three HTTP transports:

1. **One typed `Duplex` contract across H1, H2, and H3:** Every WebSocket endpoint declares `TransportKind::Duplex[InSchema, OutSchema]` once in `CanonicalOpIR` (`OperationSpec`). The exact same Phase-1 `FromRequestParts` extractors (auth, path, query, cookies, CSWSH `Origin`, subprotocol), typed `SchemaNode` validation, and handler execute identically over HTTP/1.1 Upgrade, HTTP/2 Extended CONNECT, and HTTP/3 Extended CONNECT.
2. **Zero-allocation, single-pass fused SIMD unmask + UTF-8 validation:** Unlike heap-copying implementations (including Flare's `flare/ws/frame.mojo`, which allocates a heap `List[UInt8]` per frame, copies and unmasks, then runs a separate scalar UTF-8 pass), Sweet checks frame headers and length caps *before* buffering, then unmasks **in place** inside the exclusively owned receive slab using 32/64-byte SIMD XOR while validating RFC 3629 UTF-8 on the **same vector registers in one memory pass** (`0` heap allocations, `1` memory read; scalar reference fallback mandatory per Constitution Principle VIII).
3. **Format-once multi-wire broadcast & cache-dense `TopicRegistry`:** Topic broadcasts encode the unmasked server WebSocket frame **once per core** into a refcounted `HeadroomSlab` (prepending the 2/4/10-byte WS header backwards into 128-byte headroom for H1 and pairing immutable slices via 2-entry `iovec` / `IORING_OP_SEND_ZC` with per-stream H2/H3 headers), scan flat packed `UInt32` subscriber arrays (shared with `sweet-sse`, O(1) swap-remove on disconnect), and transfer at most `O(cores)` owned copies cross-core via lock-free SPSC rings with `sleeping`-flag-gated `eventfd` wakeups.
4. **Detached-arena `WsSlot` & bounded everything:** Upon handshake commit (`101` on H1; `200` on H2/H3), the 64 KiB `RequestArena` resets immediately; each live connection retains only a **256-byte `WsSlot`** plus on-demand bounded reassembly blocks and a bounded outbound queue accounted in `sweet-memory`'s `live + promised + retiring <= usable` ledger (`INV-M1..M8`).
5. **Adversarial hardening & strict N1/S1 honesty:** Pre-buffer `CLOSE(1009)` rejection, fail-closed CSWSH `Origin` allowlists, mandatory OS CSPRNG client masking, pure-Mojo SHA-1/Base64, bounded zip-bomb `max_decompressed_bytes` (default `16 MiB`) with `SW302` while pure-Mojo DEFLATE or HTTP/3 is unavailable, per-connection rate limits, and 3-phase graceful shutdown (`CLOSE(1001 Going Away)` within a bounded shorter WS grace window).

---

## Mojo Stability (Principle I, S1)

Under [S1](../sweet-api-framework/mojo-stability.md):

- **Designable and modelable now:** All EARS requirements, RFC 6455/8441/9220/7692 framing and handshake rules, sans-I/O `step(state, bytes, eof)` state machines, fused SIMD unmask + UTF-8 algorithm contracts, 256-byte `WsSlot` layout, `Http3Tunnel` serial guard and QUIC credit discipline, shared `TopicRegistry` layout, `OperationSpec` lowering, memory-budget formulas, observability schemas, and AX metadata projections.
- **Held until S1 admission:** All Mojo runtime implementation code, Mojo unit/property tests, SIMD kernels, pure-Mojo SHA-1/Base64/DEFLATE implementations, `getrandom`/`epoll`/`io_uring` OS bindings, and benchmark harnesses remain held until every required Modular stdlib and language API carries verified upstream `@stable` evidence on a reviewed toolchain pin (`python3 verification/tooling/stability.py`).
- **Vocabulary law:** Every type, signature, and contract in this specification uses Mojo 1.3.0 vocabulary (`def`, `mut`, `var`, `out`, `deinit`, `^`, `Pointer`, `StringSpan`, `Span[UInt8]`, `Array`, `length`, `alloc(Layout[...])`). No deprecated 0.26 syntax (`fn`, `borrowed`, `inout`, `StringRef`, `UnsafePointer`, `DTypePointer`, `@value`, `alias`) is permitted.

---

## Glossary

- **`TransportKind::Duplex[InSchema, OutSchema]`:** The `CanonicalOpIR` transport discriminant for a full-duplex WebSocket `OperationSpec` declaring typed inbound (`InSchema`) and outbound (`OutSchema`) message schemas unified across HTTP/1.1, HTTP/2, and HTTP/3.
- **`WsCodec`:** Pure-Mojo, socket-free sans-I/O RFC 6455 incremental frame parser, in-place unmasker, incremental UTF-8 validator, and fragment reassembler driven by `step(mut self, bytes: Span[UInt8], eof: Bool)`.
- **`WsSlot`:** Fixed 256-byte per-core pooled connection descriptor (`SlotPool[WsSlot]`) holding hot readiness state, generation tag, `conn_serial`, codec state, rate-limit token buckets, lazy keepalive timestamp, and queue handles after `RequestArena` detachment.
- **`HeadroomSlab`:** Core-local pooled write buffer with 128 bytes of leading `sk_buff`-style headroom (`shared` contract with `sweet-sse`, `sweet-http2`, and `sweet-http3`) enabling backwards WebSocket header prepend without copying payload bytes.
- **`TopicRegistry`:** Cache-dense, per-core flat packed array registry of `(ConnSlotId, gen, kind)` subscribers with O(1) swap-remove on unsubscribe/disconnect, shared between `sweet-websocket` and `sweet-sse` (zero hot-path `Dict` allocations).
- **`Http3Tunnel`:** The HTTP/3 Extended CONNECT (RFC 9220) bidirectional stream bridge carrying a monotonic 64-bit `conn_serial` guard and coalesced consumption-driven QUIC `MAX_DATA` / `MAX_STREAM_DATA` flow-control credit.
- **`WsOverflowPolicy`:** Per-operation or global slow-consumer outbound queue overflow policy: `DropOldest | DropNewest | Close1008`.
- **CSWSH (Cross-Site WebSocket Hijacking):** Attack where a third-party browser origin initiates an ambient-credential WebSocket handshake against a server that omits strict `Origin` validation.
- **Lazy Ping Re-Arm:** Keepalive discipline where any valid inbound frame updates `WsSlot.last_rx_ms` in place without mutating `TimerWheel`; on timer fire, if `now_ms - last_rx_ms < ping_interval_ms`, the timer simply reschedules for the remaining delta.
- **`sleeping`-Flag-Gated `eventfd` Wake:** Cross-core wakeup protocol (shared with `sweet-sse`) where a publishing core writes to a remote core's single shared `eventfd` only when that remote core's atomic `sleeping` flag indicates it is blocked in `epoll_wait`/`io_uring_enter`.
- **`MaskSource`:** Narrow entropy seam providing cryptographically random 4-byte client masking keys from OS CSPRNG (`getrandom` via `sweet.platform`) in production, and deterministic seeds solely inside isolated sans-I/O test harnesses.
- **`SW302 unsupported_capability`:** Normative Sweet diagnostic returned before admission when an explicitly required feature (such as `permessage-deflate` before pure-Mojo DEFLATE clears S1, or WS-over-H3 before `sweet-http3` clears its crypto/S1 gates) is unavailable.

---

## Functional Requirements

### Requirement 1: Unified `Duplex[InSchema, OutSchema]` Operations & Multi-Wire Handshake (RFC 6455, RFC 8441, RFC 9220)

**User Story:** As an application developer, I want to declare a WebSocket endpoint once using `OperationSpec` (`TransportKind::Duplex[InSchema, OutSchema]`) and serve HTTP/1.1, HTTP/2, and HTTP/3 WebSocket clients through the exact same typed handler and Phase-1 extractors, so that protocol evolution never fragments business logic or security enforcement.

**Source:** [operation-ir.md](../sweet-api-framework/operation-ir.md) §3.3–§3.4; RFC 6455 §4; RFC 8441; RFC 9220; [sweet-http2/requirements.md](../sweet-http2/requirements.md) Req 5; [sweet-http3/requirements.md](../sweet-http3/requirements.md) Req 8; Elysia v2 unified `.ws()` ergonomics; Flare cross-wire bridge (DR-02).

#### Acceptance Criteria

1. THE framework SHALL represent every WebSocket endpoint as an `OperationSpec` with `transport = TransportKind::Duplex[InSchema, OutSchema]` and `body_mode = None` frozen by `AppPlan.freeze()`.
2. BEFORE committing a WebSocket upgrade on ANY transport (HTTP/1.1, HTTP/2, or HTTP/3), THE framework SHALL execute Phase-1 `FromRequestParts` extractors (route path captures, query parameters, headers, cookies, auth `Principal`, CSWSH `Origin` validation, and subprotocol negotiation) and narrow `FromRef` port resolution; any Phase-1 rejection SHALL emit a standard RFC 9457 `application/problem+json` HTTP error (`400`/`401`/`403`/`422`/`426`/`429`/`503`) without allocating a `WsSlot`.
3. WHEN handling an **HTTP/1.1 Upgrade** request (RFC 6455 §4), THE server SHALL verify: method is `GET`, version is `HTTP/1.1`, `Upgrade` contains case-insensitive token `websocket`, `Connection` contains case-insensitive token `Upgrade`, `Sec-WebSocket-Version` equals `13` (otherwise reject with `426 Upgrade Required` including `Sec-WebSocket-Version: 13`), and `Sec-WebSocket-Key` is a valid 24-byte Base64 encoding of exactly 16 bytes; upon acceptance, THE server SHALL compute `Sec-WebSocket-Accept = Base64(SHA-1(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))` using pure-Mojo SHA-1 and Base64 (zero foreign dependencies, zero heap allocations) and respond with `101 Switching Protocols`.
4. WHEN an HTTP/1.1 Upgrade commits and unread bytes already follow the `\r\n\r\n` request head in the receive buffer, THE adapter SHALL pass that trailing slice immediately to `WsCodec.step(...)` without waiting for another kernel read notification or discarding bytes.
5. WHEN handling an **HTTP/2 Extended CONNECT** request (RFC 8441), THE server SHALL advertise `SETTINGS_ENABLE_CONNECT_PROTOCOL = 1` (`0x08`) only when WS-over-H2 is enabled and a `Duplex` route exists; validate `:method = CONNECT`, `:protocol = websocket`, `:scheme`, `:authority`, `:path`, and `sec-websocket-version: 13`; reject forbidden HTTP/1.1 hop-by-hop headers (`Upgrade`, `Connection`, `Sec-WebSocket-Key`); respond with `:status = 200`; and bridge HTTP/2 stream `DATA` frames bidirectionally to `WsCodec` while crediting HTTP/2 `WINDOW_UPDATE` strictly after WebSocket consumption.
6. WHEN handling an **HTTP/3 Extended CONNECT** request (RFC 9220), THE server SHALL advertise `SETTINGS_ENABLE_CONNECT_PROTOCOL = 1` (`0x08`) only when `sweet-http3` is crypto-ready and a `Duplex` route exists; validate `:method = CONNECT`, `:protocol = websocket`, `:scheme`, `:authority`, `:path`, and `sec-websocket-version: 13`; respond with `:status = 200`; and bind an **`Http3Tunnel`** guarded by a monotonic 64-bit `conn_serial` that credits consumed payload bytes back to QUIC stream `MAX_STREAM_DATA` and connection `MAX_DATA` only after WebSocket consumption.
7. WHILE `sweet-http3` or WS-over-H3 capability is unavailable (including under S1 or pending crypto admission), explicitly requiring WS-over-H3 SHALL fail deterministically with `SW302 unsupported_capability` before listener advertisement; an upgrade over TLS (`wss://`, H2, or H3) SHALL NEVER emit cleartext bytes onto a TLS connection (preventing Flare audit defect APP-48).

---

### Requirement 2: Strict RFC 6455 Sans-I/O Frame Codec, Pre-Buffer Rejection & Protocol Hardening

**User Story:** As a security-focused systems engineer, I want WebSocket framing to be a pure sans-I/O state machine that rejects oversized or malformed frames immediately from the header before allocating or buffering payload bytes, so that adversarial peers cannot trigger OOM, protocol desync, or buffer overflows.

**Source:** RFC 6455 §§5.1–5.8, §7.4; [execution-model.md](../sweet-api-framework/execution-model.md) ("Socket-free parser contract"); [philosophy.md](../sweet-api-framework/philosophy.md) Law L3, Law L12.

#### Acceptance Criteria

1. THE WebSocket frame engine (`WsCodec`) SHALL expose a pure sans-I/O transition contract `step(mut self, bytes: Span[UInt8], eof: Bool) -> WsStepOutcome` with zero socket, clock, allocator-policy, or handler dependencies, producing identical results under any arbitrary byte-split partition (including 1-byte splits).
2. IMMEDIATELY upon parsing a frame's 2–10 byte length header and BEFORE reading or allocating payload storage:
   - IF the 64-bit extended payload length has its most significant bit (`bit 63`) set to `1` OR uses non-minimal length encoding (RFC 6455 §5.2: length `< 126` encoded in 16/64-bit form, or `< 65_536` encoded in 64-bit form), THE codec SHALL latch `Rejected(1002)` immediately.
   - IF the declared `payload_length > max_frame_bytes` (default `1 MiB`) OR cumulative `msg_bytes_accum + payload_length > max_message_bytes` (default `10 MiB`, or tighter per `OperationSpec`), THE codec SHALL immediately emit `CLOSE(1009 Message Too Big)` and latch `Rejected(1009)` without allocating or buffering payload bytes.
3. THE codec SHALL reject with `CLOSE(1002 Protocol Error)` any frame exhibiting ANY of the following RFC 6455 violations:
   - `RSV2 != 0` or `RSV3 != 0`, or `RSV1 != 0` when `permessage-deflate` was not negotiated for the connection (or `RSV1 != 0` on a `CONTINUATION` or control frame per RFC 7692 §6.1);
   - Reserved opcodes `0x3..0x7` (non-control) or `0xB..0xF` (control);
   - Fragmented control frame (`FIN == 0` on `CLOSE`/`PING`/`PONG`);
   - Control frame with `payload_length > 125`;
   - Unexpected `CONTINUATION` (`0x0`) when no fragmented message is open, OR a new `TEXT`/`BINARY` data frame while a fragmented message is open (interleaved control frames `PING`/`PONG`/`CLOSE` between data fragments SHALL be permitted per RFC 6455 §5.4);
   - On a **server** endpoint: any client frame with `MASK == 0` (RFC 6455 §5.1);
   - On a **client** endpoint: any server frame with `MASK == 1` (RFC 6455 §5.1).
4. WHEN parsing a `CLOSE` (`0x8`) frame, THE codec SHALL reject a 1-byte payload with `CLOSE(1002)`, accept a 0-byte payload as code `1005` (internal only, never sent on wire), and for payloads `>= 2` bytes validate that the big-endian 16-bit close code is wire-legal (`1000..1003`, `1007..1011`, IANA `1012..1014`, or `3000..4999`; rejecting `0..999`, `1004..1006`, `1015..2999`, and `>= 5000` with `CLOSE(1002)`) and that any remaining reason bytes are valid RFC 3629 UTF-8 (otherwise rejecting with `CLOSE(1007)`).
5. WHEN receiving a valid `PING` (`0x9`) frame on an `Open` connection, THE connection state machine SHALL enqueue a matching `PONG` (`0xA`) echoing the exact payload bytes (`0..125` B) via the reserved control bypass slot; WHEN receiving a valid `CLOSE` frame while `Open`, THE connection SHALL echo a `CLOSE` frame once, cease transmitting further data frames, and transition through `Closing -> Draining -> Retired`.

---

### Requirement 3: Fused Single-Pass In-Place SIMD Unmask + Incremental RFC 3629 UTF-8 Validation

**User Story:** As a low-latency systems engineer, I want masked client frames to be unmasked in place and UTF-8 validated in a single SIMD pass over the receive buffer without heap allocation or a second memory traversal, while maintaining an exact scalar reference fallback.

**Source:** [Constitution](../../../sweet/.specify/memory/constitution.md) Principle III, VIII; [philosophy.md](../sweet-api-framework/philosophy.md) Law L5, Law L7; RFC 6455 §5.3; RFC 3629; Flare `flare/ws/frame.mojo` architectural comparison (DR-02).

#### Acceptance Criteria

1. WHEN unmasking an inbound masked payload on an exclusively owned mutable receive slab (after kernel read completion per `INV-M4`), THE codec SHALL unmask payload bytes **in place** without allocating a heap copy.
2. WHEN processing `TEXT` frames (including `CONTINUATION` frames of a `TEXT` message) and `CLOSE` reason payloads, THE codec SHALL execute **fused single-pass unmask + RFC 3629 UTF-8 validation**:
   - Load 32-byte (AVX2) or 64-byte (AVX-512) / 16-byte (NEON) vectors from the receive slab, XOR against the broadcast 4-byte masking key rotated by `(mask_offset * 8)` bits, validate RFC 3629 UTF-8 directly on the unmasked vector registers (taking a 1-instruction ASCII fast path when `(unmasked & 0x80) == 0` and `utf8_state == ACCEPT`, and Keiser–Lemire SIMD nibble-LUT / DFA validation on non-ASCII vectors), and store the unmasked bytes back in place — **0 heap allocations, 1 memory read pass**.
3. THE codec SHALL carry incremental `mask_offset: UInt8` (`0..3`) and incremental UTF-8 DFA state (`utf8_state`) across arbitrary TCP/H2/H3 chunk splits AND across `TEXT` → `CONTINUATION` frame boundaries, validating multi-byte code points split across frames without delaying invalid-byte rejection past the offending chunk (`fail-fast CLOSE(1007)`).
4. WHEN `FIN == 1` completes a `TEXT` message (or a `CLOSE` reason ends) with `utf8_state != UTF8_ACCEPT` (truncated trailing multi-byte sequence), THE codec SHALL immediately reject with `CLOSE(1007 Invalid frame payload data)`.
5. PER Constitution Principle VIII, THE codec SHALL provide a pure-Mojo **scalar reference implementation** (incremental scalar XOR + RFC 3629 DFA) that serves as both the normative differential oracle and runtime fallback; enabling the SIMD fused fast path SHALL be explicitly gated by [G-PARSE](../sweet-api-framework/implementation-roadmap.md#freeze-gates-and-choices), configurable (`simd_unmask_utf8_enabled`), and verified byte-for-byte identical against the scalar oracle across ≥ 10 million differential fuzz inputs.

---

### Requirement 4: CSWSH Origin Protection, Subprotocol Negotiation & Typed `SchemaNode` Validation

**User Story:** As an application developer, I want Cross-Site WebSocket Hijacking blocked by default and every inbound and outbound WebSocket message validated and projected through the same `CanonicalOpIR` `SchemaNode` engine used by HTTP routes, so that WebSocket APIs share identical security and type guarantees.

**Source:** RFC 6455 §4.2.1, §10.2; [operation-ir.md](../sweet-api-framework/operation-ir.md) §3.2, §3.5, §5.1; [philosophy.md](../sweet-api-framework/philosophy.md) Law L2, Law L7, Law L12; Elysia 1.4.31/2.0 hardening.

#### Acceptance Criteria

1. **CSWSH `Origin` Protection (Fail-Closed):** DURING Phase-1 handshake validation on H1, H2, and H3, THE server SHALL validate the `Origin` header against an explicit per-route or server-level `allowed_origins` allowlist using exact normalized `scheme://host[:port]` equality (never substring or suffix matching):
   - IF `Origin` is present and not in `allowed_origins`, THE server SHALL reject the handshake with `403 Forbidden` (RFC 9457 Problem Details) and increment `sweet_ws_handshake_rejected_total{reason="origin_denied"}`.
   - IN production mode, an empty `allowed_origins` list SHALL fail closed (`403`) on browser `Origin` headers; wildcard `*` OR missing-`Origin` allowance (`allow_missing_origin = True` for non-browser native/CLI clients) SHALL require explicit opt-in configuration (audited by `sweet check`).
2. **Subprotocol Negotiation:** WHEN a client sends `Sec-WebSocket-Protocol` (comma-separated RFC 9110 tokens), THE server SHALL reject syntactically invalid or duplicate tokens (`400 Bad Request`), select at most one mutually configured subprotocol in client preference order, echo it in the `101`/`200` response, and record `subprotocol_idx` inside `WsSlot`; IF the route requires a subprotocol and none matches, THE server SHALL reject with `400 Bad Request` (or configured rejection status) before upgrade.
3. **Inbound Typed Validation (`InSchema`):** WHEN a complete inbound `TEXT` (JSON) or `BINARY` message is ready, THE framework SHALL decode and validate it against `OperationSpec.InSchema` directly from the in-place unmasked receive slice (or bounded reassembly buffer) via the **L1i-resident (`< 4 KiB`) `.rodata` descriptor engine** (Tier-A) or selective `@hot` specialized codec (Tier-B), enforcing bounded validation errors (`max_validation_errors`, default `32`; never echoing payloads > 4 KiB; Elysia 1.4.31 hardening).
4. **Inbound Validation Failure Mapping:** WHEN inbound message validation fails, THE framework SHALL emit a typed `Fail(WsValidationError)` to the operation's explicit error mapper (which either transmits a bounded structured error frame or closes with `1003`/`1007`/`1008` per `OperationSpec`), ensuring zero unmapped failures (`SW201`) and zero handler invocation with invalid data.
5. **Outbound `Exact Mirror` Projection (`OutSchema`):** WHEN encoding typed outbound messages (`OutSchema`), THE serializer SHALL apply `CanonicalOpIR`'s `Exact Mirror` field projection directly into a 128-byte `HeadroomSlab` so undeclared or `@secret` fields can never leak onto the wire, and precomputed schema defaults in `.rodata` SHALL be immutable (zero shared mutable default aliasing).

---

### Requirement 5: RFC 7692 `permessage-deflate` Pure-Mojo Gate & Zip-Bomb Protection

**User Story:** As a security-conscious operator, I want `permessage-deflate` compression to remain strictly pure-Mojo under N1, cap decompressed message size incrementally to defeat zip bombs, and fail loudly with `SW302` while the pure-Mojo DEFLATE codec is unavailable.

**Source:** RFC 7692; [Constitution](../../../sweet/.specify/memory/constitution.md) Principle VII (N1); [operation-ir.md](../sweet-api-framework/operation-ir.md) §8 (`SW302`).

#### Acceptance Criteria

1. ANY `permessage-deflate` implementation shipped in Sweet SHALL be **100% pure Mojo** (zero `zlib`, `libdeflate`, `uWebSockets`, C, or Rust foreign dependencies per Constitution Principle VII / N1).
2. WHILE the pure-Mojo RFC 1951 DEFLATE/INFLATE codec is unavailable (or held under S1):
   - IF an application or `OperationSpec` explicitly requires `permessage_deflate = Required`, `AppPlan.freeze()` / startup SHALL fail deterministically with `SW302 unsupported_capability` naming `ws.permessage_deflate`.
   - UNDER the default `permessage_deflate = Disabled` (or `Optional`), THE server SHALL NOT negotiate `permessage-deflate` in `Sec-WebSocket-Extensions`, SHALL NOT set `RSV1 = 1` on outbound frames, and SHALL reject any inbound frame with `RSV1 = 1` with `CLOSE(1002)`.
3. ONCE pure-Mojo DEFLATE clears S1 and N1 gates and is negotiated:
   - THE server SHALL default to `server_no_context_takeover` and `client_no_context_takeover` (avoiding 32 KiB+ per-connection LZ77 sliding-window pinning on idle connections); enabling context takeover SHALL explicitly charge each LZ77 window into the `INV-M8` memory ledger.
   - THE decoder SHALL enforce **`max_decompressed_bytes`** (default **`16 MiB`**, configurable per `OperationSpec`) **incrementally during INFLATE** before writing past the budget; exceeding `max_decompressed_bytes` on a compressed payload (zip bomb) SHALL abort decompression immediately, emit `CLOSE(1009 Message Too Big)`, and increment `sweet_ws_zip_bomb_rejected_total`.
   - THE codec SHALL enforce RFC 7692 §6.1: `RSV1` is set ONLY on the first frame of a compressed message (never on `CONTINUATION` or control frames) and the `0x00 0x00 0xFF 0xFF` trailing sync-flush marker is stripped on transmit and appended on receive.

---

### Requirement 6: Detached-Arena `WsSlot` (256 B), On-Demand Reassembly & Bounded Memory (`INV-M1..M8`)

**User Story:** As an operator serving 100,000+ concurrent WebSocket connections, I want every upgraded connection to release its 64 KiB `RequestArena` immediately at handshake commit and occupy only a 256-byte `WsSlot` when idle, so that memory usage is predictable and strictly bounded by configuration.

**Source:** [philosophy.md](../sweet-api-framework/philosophy.md) Law L5, Law L6; [sweet-memory/design.md](../sweet-memory/design.md) `INV-M1..M8`.

#### Acceptance Criteria

1. WHEN a WebSocket handshake commits (`101` on H1 or `200` on H2/H3), THE reactor request runner SHALL compact surviving metadata (`trace_id`/`span_id`, `op_id_index`, `wire_kind`, `conn_serial`, `subprotocol_idx`, negotiated flags, bounded `principal_id`) into a **256-byte `WsSlot`** acquired from the owning core's `SlotPool[WsSlot]` and IMMEDIATELY reset the 64 KiB `RequestArena` via the single shared completion path (`INV-M2`, `INV-M7`).
2. THE `WsSlot` struct size SHALL NOT exceed **256 bytes** (`4` cache lines) on 64-bit targets, with hot readiness, generation, `conn_serial`, lazy keepalive timestamp, and outbound queue counters packed into Cache Line 0 (`0..63`).
3. **On-Demand Bounded Reassembly:** An idle or single-frame-in-receive-slab WebSocket connection SHALL hold **0 bytes** of dedicated reassembly memory (`reassembly_buf == null`); ONLY when a message spans multiple frames or exceeds one receive slab SHALL the worker borrow a bounded reassembly buffer from the owning core's `BlockPool` (pre-checking `max_message_bytes` and `INV-M8` ledger capacity before acquisition) and return that block to `BlockPool` immediately after message dispatch or abort.
4. EVERY byte of `WsSlot`, outbound ring storage, `HeadroomSlab` pools, `TopicRegistry` arrays, on-demand reassembly blocks, cross-core SPSC rings, and optional DEFLATE windows SHALL be pre-accounted in `sweet-memory`'s disjoint worker ledger `live + promised + retiring <= usable` (`INV-M8`).
5. WHEN accepting a new WebSocket connection would exceed `max_ws_connections_per_core` (default `4_096`, tunable up to worker pool capacity) or the worker's memory ledger, THE server SHALL shed the handshake BEFORE upgrade using a pre-baked `.rodata` `503 Service Unavailable` response (`0` allocations) and increment `sweet_ws_rejected_capacity_total`.
6. EVERY `WsSlot`, `HeadroomSlab`, and reassembly block SHALL be allocated and freed exclusively on its owning worker core (`INV-M1`, `INV-M3`), and NO kernel write SQE SHALL ever reference `RequestArena` memory (`INV-M4`).

---

### Requirement 7: Format-Once Shared Broadcast Slab, Cross-Wire `iovec`/`SEND_ZC`, Shared `TopicRegistry` & Cross-Core Fan-Out

**User Story:** As an architect building high-fan-out real-time systems (chat rooms, order books, collaborative editing, telemetry), I want topic broadcasts to encode the server WebSocket frame once per core into a shared read-only slab, fan out linearly across flat subscriber arrays without `Dict` pointer chasing, and wake remote cores without `eventfd` syscall storms.

**Source:** [philosophy.md](../sweet-api-framework/philosophy.md) Law L5, Law L8; [sweet-sse/requirements.md](../sweet-sse/requirements.md) Req 8; [sweet-http2/requirements.md](../sweet-http2/requirements.md) Req 6.6; [archived design](../../../docs/history/sweet-api-framework/design.md) §Component 13.

#### Acceptance Criteria

1. **Shared Cache-Dense `TopicRegistry`:** `sweet-websocket` SHALL share a per-core, flat packed-array `TopicRegistry` with `sweet-sse`:
   - Each topic stores a contiguous array of `TopicSubscriber(slot_idx: UInt32, gen: UInt32, kind: UInt8, ...)` entries for hardware-prefetched sequential broadcast scans (banning `Dict[String, List[Int]]` on the hot path).
   - Each `WsSlot` tracks its active subscriptions (capped at `max_subscriptions_per_slot`, default `64`) with back-pointers `(topic_id, pos_in_topic)` so unsubscribe and disconnect execute in **O(1) via swap-remove**.
2. **Format-Once Shared `HeadroomSlab`:** WHEN broadcasting an unmasked server WebSocket message to `K` local subscribers on a core, THE broker SHALL write the payload once into a core-local `HeadroomSlab` (at offset `128`), prepend the 2-, 4-, or 10-byte RFC 6455 unmasked server frame header backwards into headroom ONCE, freeze the slab read-only, and push core-local refcounted `SlabRef`s (`refcount += 1`, plain non-atomic `UInt32`) to all `K` local subscribers.
3. **Zero-Copy Multi-Wire Scatter/Gather (`H1 + H2 + H3`):**
   - HTTP/1.1 subscribers transmit the frozen `[ws_header + ws_payload]` slice directly via `send()` / `IORING_OP_SEND` / `IORING_OP_SEND_ZC` (for slabs `>= zc_threshold_bytes`, default `4 KiB`, gated by kernel probe and `CQE_F_NOTIF` retirement per `INV-M4`).
   - HTTP/2 and HTTP/3 subscribers NEVER mutate the shared broadcast slab; they emit a 2-entry `iovec` (`[per_stream_h2_or_h3_data_header, shared_ws_frame_slice]`) respecting each stream's `max_frame_size` and flow-control window (`writev` / `SEND_ZC`).
4. **`O(cores)` Cross-Core Fan-Out (`INV-M3`):** WHEN broadcasting across `N` worker cores, THE originating core SHALL inspect the topic's per-core presence bitmask (`core_subscriber_mask`, updated only on `0 -> 1` / `1 -> 0` local topic transitions) and copy **at most ONE owned message per remote core** with subscribers into that target core's bounded lock-free SPSC inbox ring (`O(cores)` copies instead of `O(subscribers)`; zero cross-core pointers).
5. **`sleeping`-Flag-Gated `eventfd` Wakeup:** WHEN enqueueing into a remote core's SPSC ring, THE sender SHALL write to the target core's single shared `eventfd` ONLY IF the target core's atomic `sleeping` flag indicates it is currently parked in the reactor wait (acquire/release coalescing aligned with `sweet-sse`, eliminating cross-core `eventfd` syscall storms under high message rates).
6. **Clean Slab Reclamation:** A shared `HeadroomSlab` SHALL return to its owning core's pool ONLY when BOTH its core-local `refcount == 0` AND all associated kernel zero-copy notifications (`IORING_CQE_F_NOTIF`) have completed (`INV-M1`, `INV-M4`).

---

### Requirement 8: Bounded Backpressure, Slow-Consumer Isolation, Rate Limits & Bounded Fan-Out

**User Story:** As an operator, I want every WebSocket connection protected by hard outbound queue limits, explicit slow-consumer overflow policies, per-connection message/byte rate limits, and bounded fan-out batches, so that slow or abusive peers cannot exhaust worker memory or starve healthy connections.

**Source:** [philosophy.md](../sweet-api-framework/philosophy.md) Law L9; Elysia 1.4.31 hardening; [archived design](../../../docs/history/sweet-api-framework/design.md) §Component 13.

#### Acceptance Criteria

1. **Bounded Outbound Queue:** EACH `WsSlot` SHALL own a bounded outbound queue capped by BOTH `max_pending_frames` (default `64`) AND `max_pending_bytes` (default `64 KiB`), configurable per `OperationSpec` and globally, and accounted in `sweet-memory`'s `INV-M8` ledger.
2. **Explicit Overflow Policy (`WsOverflowPolicy`):** WHEN enqueueing a data frame would exceed `max_pending_frames` or `max_pending_bytes`, THE runtime SHALL apply the configured per-route policy without blocking the sender or sibling subscribers:
   - `DropOldest`: evict oldest queued data `SlabRef`(s) (decrementing refcounts on owning core), enqueue the new frame, increment `sweet_ws_frames_dropped_total{policy="drop_oldest"}`.
   - `DropNewest`: drop the incoming frame for this subscriber only, increment `sweet_ws_frames_dropped_total{policy="drop_newest"}`.
   - `Close1008` (default): enqueue a pre-baked `.rodata` `CLOSE(1008 Policy Violation)` into the connection's **reserved 1-slot control bypass**, stop accepting further data frames, transition to `Closing`, and increment `sweet_ws_frames_dropped_total{policy="close_1008"}` and `sweet_ws_disconnects_total{reason="slow_consumer"}`.
3. **Reserved Control Bypass Slot:** EACH `WsSlot` SHALL maintain a dedicated 1-slot priority control slot (`ctrl_slab`) for `CLOSE`/`PONG`/`PING` frames so that a saturated outbound data queue NEVER blocks a protocol-mandated `CLOSE(1008)`, `CLOSE(1001)`, or `PONG` reply.
4. **Per-Connection Inbound Rate Limiting:** EACH `WsSlot` SHALL enforce configurable per-connection inbound token buckets (lazily refilled from `core.now_coarse_ms`, zero extra timers): `max_messages_per_sec` (default `100`; `0` disables) and `max_bytes_per_sec` (default `1 MiB/s`; `0` disables). Exceeding either limit SHALL close the connection with `CLOSE(1008 Policy Violation)` (or pause read readiness under opt-in `Throttle` mode) and increment `sweet_ws_rate_limited_total{kind}`.
5. **Bounded Fan-Out & Write-Stall Defense:** Broadcast dispatch per reactor tick SHALL process at most `max_broadcast_fanout_per_tick` subscriber deliveries before yielding to timers and pending I/O; cross-core SPSC inbox overflow SHALL never block the sender (counting `sweet_ws_cross_core_dropped_total`); and any connection making zero write progress for `write_stall_timeout_ms` (default `30_000 ms`) SHALL be closed cleanly (`INV-M4`).

---

### Requirement 9: Shared `TimerWheel` Ping/Pong Keepalive (Lazy Re-Arm) & Zero-Spin Idle Parking

**User Story:** As an operator running 100,000+ mostly-idle WebSocket connections, I want ping/pong heartbeats to share the core-local `TimerWheel` with lazy re-arm on inbound traffic and idle connections to disarm writable readiness immediately, so that idle scale consumes near-zero CPU.

**Source:** [sweet-scheduler/design.md](../sweet-scheduler/design.md); [sweet-sse/requirements.md](../sweet-sse/requirements.md) Req 5; [execution-model.md](../sweet-api-framework/execution-model.md).

#### Acceptance Criteria

1. **Zero-Spin Writable Disarm:** WHEN a `WsSlot`'s outbound queue and control bypass slot drain empty, THE reactor adapter SHALL immediately disarm writable interest (`EPOLLOUT` removed on epoll; no write SQE submitted on io_uring) and transition the slot to `IdleParked`.
2. **Shared `TimerWheel` Registration:** WHEN a `WsSlot` enters `Open`, THE runtime SHALL register its keepalive check on the owning core's `sweet-scheduler` `TimerWheel` (1 ms tick, 2048 slots) using `ping_interval_ms` (default `30_000 ms`; `0` disables automatic pings).
3. **Lazy Re-Arm on Inbound Traffic:** WHILE valid frames arrive on a `WsSlot`, THE runtime SHALL update `WsSlot.last_rx_ms = core.now_coarse_ms` in place WITHOUT removing or re-inserting the `TimerWheel` entry. WHEN the `TimerWheel` entry fires and `awaiting_pong == False`:
   - IF `now_ms - last_rx_ms < ping_interval_ms`, THE runtime SHALL reschedule the timer for `ping_interval_ms - (now_ms - last_rx_ms)` without transmitting a `PING`.
   - IF `now_ms - last_rx_ms >= ping_interval_ms`, THE runtime SHALL transmit a `PING` frame (embedding `ping_nonce: UInt32` when correlation is enabled), set `awaiting_pong = True`, and arm `pong_timeout_ms` (default `10_000 ms`).
4. **Pong Satisfaction & Timeout:** Receiving a matching `PONG` (or any valid inbound frame when `paranoia_mode == False`; strictly a `PONG` matching `ping_nonce` when `paranoia_mode == True`) SHALL clear `awaiting_pong` and reschedule the next `ping_interval_ms` check. IF `pong_timeout_ms` expires while `awaiting_pong == True`, THE runtime SHALL terminate the connection as abnormal close (`1006`) and increment `sweet_ws_disconnects_total{reason="pong_timeout"}`.
5. **Generational Wake Safety:** Every `TimerWheel` callback and same-core `Waker(slot_idx, gen)` SHALL verify `slots[slot_idx].gen == gen` in O(1) (including in release builds) and discard stale events silently.

---

### Requirement 10: WebSocket Client (`WsClient`) — ALPN Auto-Dispatch & Mandatory CSPRNG Masking

**User Story:** As a backend developer connecting outbound from Sweet to external WebSocket services (exchanges, realtime APIs, AI voice/streaming gateways), I want an ALPN-aware pure-Mojo WebSocket client that auto-selects H3/H2/H1, enforces RFC 6455 OS CSPRNG masking, and rejects masked or malformed server frames.

**Source:** RFC 6455 §4.1, §5.1, §5.3, §10.3; RFC 8441; RFC 9220; [Constitution](../../../sweet/.specify/memory/constitution.md) Principle VII, XII.

#### Acceptance Criteria

1. **ALPN-Aware Auto-Dispatch:** `WsClient` SHALL negotiate and dispatch automatically across HTTP/3 (RFC 9220 Extended CONNECT when `h3` negotiated and crypto-ready), HTTP/2 (RFC 8441 Extended CONNECT when `h2` negotiated and peer advertises `SETTINGS_ENABLE_CONNECT_PROTOCOL == 1`), and HTTP/1.1 (RFC 6455 Upgrade for `http/1.1` or `ws://`), falling back from H2 to H1 only if configured policy permits and peer omits `SETTINGS_ENABLE_CONNECT_PROTOCOL`; `WsClient` SHALL NEVER silently downgrade `wss://` to cleartext `ws://`.
2. **Mandatory OS CSPRNG Masking (RFC 6455 §5.3):** For EVERY outbound client frame in production, `WsClient` SHALL generate a fresh, unpredictable 4-byte masking key from OS entropy (`getrandom` behind `sweet.platform` via `MaskSource`); static zero-keys (`0x00000000`) or non-cryptographic PRNGs SHALL be prohibited in production builds (deterministic `MaskSource` implementations are restricted to isolated sans-I/O test harnesses).
3. **Handshake Verification:** On HTTP/1.1, `WsClient` SHALL generate a fresh 16-byte CSPRNG `Sec-WebSocket-Key` (Base64-encoded to 24 bytes), verify HTTP status `101`, `Upgrade: websocket`, `Connection: Upgrade`, exact constant-time equality of `Sec-WebSocket-Accept`, and that any returned `Sec-WebSocket-Protocol` was in the client's offered list. On H2/H3, `WsClient` SHALL verify `:status == 200` and offered subprotocol membership.
4. **Server Frame Strictness:** `WsClient` SHALL reuse the exact same sans-I/O `WsCodec` in client role: enforcing `MASK == 0` on all server frames (closing with `1002` if a server sets `MASK == 1`), enforcing `max_frame_bytes` / `max_message_bytes` pre-buffer (`1009`), validating UTF-8 on `TEXT`/`CLOSE` (`1007`), and honoring server `PING` and `CLOSE` handshakes.
5. **Bounded Client Lifetimes:** `WsClient` SHALL honor explicit absolute connect/handshake/idle/close deadlines, release all buffers on cancellation (`INV-M4`, `INV-M7`), and perform `0` hidden heap allocations per frame on the steady-state receive/send path.

---

### Requirement 11: 3-Phase Graceful Shutdown Integration (`sweet-lifecycle`)

**User Story:** As an operator performing zero-downtime rolling deployments, I want active WebSocket connections to receive `CLOSE(1001 Going Away)` during shutdown Phase 3 and flush within a bounded shorter WS grace window, so that clients reconnect cleanly without hanging process shutdown.

**Source:** [sweet-lifecycle/design.md](../sweet-lifecycle/design.md) (3-budget shutdown `drain | services | flush`); `docs/research/04-http-transport.md` Amendment S5 (Phase 1 / Phase 2 / Phase 3).

#### Acceptance Criteria

1. **Phase 1 (Stop Admission):** WHEN `sweet-lifecycle` stops listeners and flips `/readyz` to false, THE server SHALL reject any new WebSocket upgrade attempts (H1, H2, or H3) with pre-baked `.rodata` `503 Service Unavailable`.
2. **Phase 2 (Suspend Broadcasts & HTTP Drain):** DURING shutdown drain, THE WebSocket manager SHALL stop dispatching new topic broadcasts and stop polling outbound producers for draining slots while active unary HTTP requests drain.
3. **Phase 3 (WS `CLOSE(1001)` & Bounded Shorter Grace Window):** THE WebSocket manager SHALL transition every live `WsSlot` on each core to `Draining`, enqueue a pre-baked `.rodata` `CLOSE(1001 Going Away)` frame via each slot's reserved control bypass slot (succeeding even on slow consumers with full data queues), arm writable interest, and wait up to `ws_shutdown_grace_ms` (default **`5_000 ms`**, strictly clamped to `<= remaining_drain_ms`) for `CLOSE(1001)` flush and peer `CLOSE` echo.
4. **Forced Termination & Clean Retirement:** WHEN `ws_shutdown_grace_ms` expires with connections still open or wedged, THE runtime SHALL force-close remaining connections/streams (TCP close/`RST` on H1, `RST_STREAM(NO_ERROR)`/`GOAWAY` on H2, `RESET_STREAM` on H3), increment `sweet_ws_shutdown_forced_total`, retire all `WsSlot`s and `HeadroomSlab`s after kernel CQE completion (`INV-M4`), and NEVER stall `sweet-lifecycle` beyond its `drain` budget.
5. **Idempotent Shutdown:** Invoking shutdown transition more than once SHALL be idempotent and never emit duplicate `CLOSE(1001)` frames on the same `WsSlot`.

---

### Requirement 12: Observability by Default (`CoreMetrics`, `CardinalityGuard`, `INV-L1..L6`, `T1..T9`)

**User Story:** As an SRE operating real-time WebSocket services, I want every automatic knob, frame count, drop policy, rate limit, UTF-8/protocol error, and broadcast fan-out metric exposed with zero hot-path allocation and correlated with W3C `trace_id`/`span_id`.

**Source:** [Constitution](../../../sweet/.specify/memory/constitution.md) Principle V & VI; [sweet-observability/design.md](../sweet-observability/design.md).

#### Acceptance Criteria

1. EVERY automatic WebSocket knob (`max_frame_bytes`, `max_message_bytes`, `max_pending_frames`, `max_pending_bytes`, `overflow_policy`, `ping_interval_ms`, `pong_timeout_ms`, `max_messages_per_sec`, `max_bytes_per_sec`, `ws_shutdown_grace_ms`, `max_decompressed_bytes`, `simd_unmask_utf8_enabled`, `zc_threshold_bytes`) SHALL declare an explicit default AND a standing metric in `CoreMetrics`.
2. ALL WebSocket metrics SHALL record via core-private plain `UInt64` adds (`0` atomics, `0` locks, `0` heap allocations) merged at `/metrics` scrape, using comptime `CardinalityGuard`-bounded label enums (`op_id`, `wire ∈ {h1, h2, h3}`, `policy ∈ {drop_oldest, drop_newest, close_1008}`, `reason ∈ {normal_1000, going_away_1001, protocol_1002, unsupported_1003, invalid_utf8_1007, policy_1008, too_big_1009, slow_consumer, rate_limit, pong_timeout, stall, peer_reset, shutdown_forced}`, `reject_reason ∈ {origin_denied, bad_headers, bad_version, bad_subprotocol, auth_denied, capacity_shed, unsupported_capability}`).
3. AT MINIMUM, `sweet-websocket` SHALL expose:
   - Gauges: `sweet_ws_connections_active{wire}`, `sweet_ws_subscriptions_active`, `sweet_ws_pending_bytes_total`, `sweet_ws_reassembly_bytes_active`.
   - Counters: `sweet_ws_handshakes_total{wire,outcome}`, `sweet_ws_handshake_rejected_total{reject_reason}`, `sweet_ws_frames_rx_total{wire,opcode}`, `sweet_ws_frames_tx_total{wire,opcode}`, `sweet_ws_bytes_rx_total{wire}`, `sweet_ws_bytes_tx_total{wire}`, `sweet_ws_frames_dropped_total{policy}`, `sweet_ws_rate_limited_total{kind}`, `sweet_ws_disconnects_total{reason}`, `sweet_ws_pings_sent_total`, `sweet_ws_pongs_received_total`, `sweet_ws_broadcasts_total`, `sweet_ws_broadcast_deliveries_total`, `sweet_ws_cross_core_dropped_total`, `sweet_ws_eventfd_wakes_total`, `sweet_ws_send_zc_total`, `sweet_ws_simd_ascii_fastpath_total`, `sweet_ws_simd_utf8_slowpath_total`, `sweet_ws_zip_bomb_rejected_total`, `sweet_ws_rejected_capacity_total`, `sweet_ws_shutdown_forced_total`.
4. EVERY WebSocket handshake, validation rejection, rate-limit teardown, CSWSH refusal, and abnormal disconnect log record SHALL carry `trace_id` and `span_id` (copied into `WsSlot` at handshake) and obey `INV-LOG-1..10` (no arena or stack pointers in log slots; no raw payload/secret leakage).

---

### Requirement 13: Agentic Experience (AX) Surface (Principle XIV)

**User Story:** As a coding agent or developer inspecting a Sweet application offline, I want `TransportKind::Duplex[InSchema, OutSchema]` endpoints, their schemas, origin policy, subprotocols, limits, capability gates, and invariant checks discoverable from `semantic-graph.v1.json` without booting the server.

**Source:** [Constitution](../../../sweet/.specify/memory/constitution.md) Principle XIV; [operation-ir.md](../sweet-api-framework/operation-ir.md) §4, §8.

#### Acceptance Criteria

1. `AppPlan.freeze()` SHALL emit every `Duplex[InSchema, OutSchema]` operation into `semantic-graph.v1.json` (and AsyncAPI/OpenAPI extension projections derived from the same IR) containing `op_id`, `source_span`, `in_schema_id`, `out_schema_id`, `allowed_origins` policy class (redacting secrets), `subprotocols`, `max_frame_bytes`, `max_message_bytes`, `max_pending_frames`, `max_pending_bytes`, `overflow_policy`, `rate_limits`, `permessage_deflate` mode, and `capabilities: ["WsDuplex"]` (plus `WsOverH2`, `WsOverH3`, `WsDeflate` where enabled).
2. `AppPlan.freeze()` SHALL auto-derive the `WsDuplex` verification obligations (pre-buffer `1009` check, CSWSH `Origin` check, in-place unmask + UTF-8 check, backpressure watermark, detached arena, `CLOSE(1001)` shutdown) without manual `targets.json` maintenance.
3. Offline commands (`sweet inspect <op_id> --json`, `sweet check --json`, `sweet diff`, `sweet impact`) SHALL remain completely inert (zero sockets, zero timers, zero live topics), report `SW302` capability gaps explicitly, and flag unsafe production wildcards (`Origin: *`) or unmapped `Fail(E)` tags (`SW201`).
4. Every `sweet-websocket` invariant (`INV-WS-1..14`) SHALL declare a stable ID, owner, actionable failure code (`WS001..WS014`), verification check, and falsifying example, and public changes SHALL be evaluated under [agent-evaluations.md](../sweet-agent-experience/agent-evaluations.md).

---

## Non-Functional Requirements (Constitution Alignment)

- **NFR-001 (Memory, Principle II):** Every `sweet-websocket` object has an explicit owning core, allocation tier, and reclamation point conforming to `INV-M1..M8`. Zero `RequestArena` pinning past handshake commit; zero cross-core pointers; zero `io_uring` buffer reuse before `CQE` / `CQE_F_NOTIF`.
- **NFR-002 (Allocation Budget, Principle III):** Steady-state single-frame receive (in-place unmask + UTF-8 + validation), unicast send, ping/pong, and topic broadcast fan-out SHALL perform **0 general heap allocations per frame/message** `[design target]`.
- **NFR-003 (Latency, CPU & Memory Under Load, Principle III):**
  - 100,000 idle WebSocket connections across 8 worker cores SHALL consume **< 1% steady-state CPU** between 30 s keepalive ticks and fit within the derivable `INV-M8` memory formula (`256 B/WsSlot` + outbound ring descriptors = `~128 MiB` total vs `6.4 GiB` if 64 KiB arenas were pinned) `[design target]`.
  - Fused in-place SIMD unmask + UTF-8 validation on 1 KiB masked `TEXT` frames SHALL complete in **< 250 ns p99** on Tier-1 AVX2/AVX-512 `[est.]` (single memory read pass).
- **NFR-004 (Pure-Mojo Dependency Boundary, Principle VII / N1):** Zero foreign runtime dependencies (`uWebSockets`, `zlib`, `libdeflate`, OpenSSL, `rustls`); all framing, SHA-1, Base64, UTF-8, and optional DEFLATE run in pure Mojo; OS calls (`epoll`, `io_uring`, `eventfd`, `getrandom`, `send`/`writev`) sit strictly behind `sweet.platform`.
- **NFR-005 (Observability, Principle V):** All metric updates are core-private plain adds (`0` allocs, `0` locks) with `CardinalityGuard` labels; logs carry `trace_id`/`span_id` and copy dynamic bytes per `INV-L1..L6`.
- **NFR-006 (Verification & Measurement, Principles IV & XI):** All protocol and memory state machines SHALL be verified with Autobahn-class RFC 6455/8441/9220 conformance vectors, property tests across arbitrary 1-byte chunk splits, ≥ 10M differential fuzz inputs (SIMD vs scalar unmask+UTF-8, pre-buffer length attacks, zip-bomb streams), fault injection on cancel/disconnect/OOM/shutdown paths, allocation-counting CI gates, and variance-gated benchmarks (**≤ 3% stdev gate**).

---

## Memory Ownership & Lifetime Requirements

| Data / Value | Owner (Component + Core) | Allocation Tier | Freed / Reclaimed When | Error / Cancellation Path |
|---|---|---|---|---|
| Static 101/200 header prefixes, pre-baked `PING`, `CLOSE(1001/1002/1007/1008/1009)`, `503` slabs | Process | Process-static (`.rodata`) | Never | n/a |
| `RequestArena` (handshake HTTP parse, `FromRequestParts`, auth, `Origin`) | Reactor request runner (owning core) | Request tier (64 KiB `BlockPool` block) | Reset immediately upon WS handshake commit (`INV-M2`, `INV-M7`) | Identical single completion path before commit |
| `WsSlot` (256 B: state, `gen`, `conn_serial`, codec state, rate buckets, `trace_id`, ring handle) | Worker core (`SlotPool[WsSlot]`) | Per-core pooled (`SlotPool`) | Returned to owning core's `SlotPool` after close AND `in_flight_writes == 0` (`INV-M1`, `INV-M4`) | Identical `retire_slot(reason)`; `gen += 1` |
| Inbound receive slab (mutable while worker-owned) | Owning worker receive pool / provided buffer ring | Per-core pooled (`BlockPool` / pbuf ring) | Returned after `WsCodec` + handler views expire (`INV-M4`, `INV-M5`) | Returned identically on frame reject / disconnect |
| On-demand fragment reassembly buffer (`reassembly_buf`) | `WsSlot` (owning core) | Per-core pooled (`BlockPool`), acquired ONLY on multi-frame / cross-slab message | Returned to owning core's `BlockPool` immediately after message dispatch or reject | Returned identically on `1009`/`1007`/`1002`/cancel/close |
| Outbound ring (`Array[SlabRef]`) & `SubBackRef` table | `WsSlot` (owning core) | Per-core pooled (`SlotPool` / `BlockPool`) | Returned when `WsSlot` retires after all write CQEs complete | Pending `SlabRef`s decremented on owning core; O(1) swap-remove from all topics |
| Shared broadcast / unicast `HeadroomSlab` (128 B headroom + WS frame) | Owning core's TX pool (local non-atomic `refcount` + `pending_zc_notifs`) | Per-core pooled (`BlockPool` / `SlotPool`) | Returned on owning core ONLY when `refcount == 0` AND `pending_zc_notifs == 0` (`INV-M4`) | Same refcount decrement on drop policy, close, or cancel |
| Cross-core broadcast payload | Target core's SPSC inbox ring | Target core-owned ring/pool (`INV-M3`) | Consumed and wrapped into target-local `HeadroomSlab` on target core | Target core drains/discards on teardown; zero sender pointers |
| `TopicRegistry` flat subscriber arrays & `core_subscriber_mask` | `WsBroker` / shared broker (owning core; presence mask process-static) | Per-core startup/bounded pool reservation | Core teardown (entries compacted in O(1) via swap-remove) | Bounded by `max_topics_per_core` and `max_subscriptions_per_slot` |
| Optional `permessage-deflate` LZ77 window (when context takeover enabled) | `WsSlot` (owning core) | Per-core pooled (`SlotPool[DeflateCtx]`), explicitly budgeted in `INV-M8` | Returned on `WsSlot` retirement | Returned identically on `1009` zip-bomb or close |

**View Discipline (`INV-M5`):** `WsMessageView` (`Span[UInt8]` / `StringSpan`) borrows directly from the in-place unmasked receive slab (single-frame fast path) or the connection's `reassembly_buf` (fragmented path) ONLY for the synchronous duration of the message handler invocation. Any data retained past message dispatch (e.g., into a `PendingSlot`, cross-core message, or log slot) MUST copy into destination-owned budgeted storage.

---

## Allocation & Zero-Copy Requirements

1. **Zero-Alloc Single-Frame Fast Path:** Complete single-frame inbound messages fitting inside the receive slab execute header check → in-place SIMD unmask + UTF-8 validation → L1i-resident `SchemaNode` decode → handler dispatch with **0 heap allocations** and **0 payload copies** (`1` memory read pass).
2. **Format-Once Multi-Wire Broadcast:** Broadcasting to `K` subscribers across H1, H2, and H3 on one core formats the server WS frame ONCE into a `HeadroomSlab` (prepended backwards into 128-byte headroom); H1 transmits directly and H2/H3 transmit via 2-entry `iovec` (`[per_stream_hdr, shared_ws_frame]`) with `IORING_OP_SEND_ZC` for large slabs (`>= 4 KiB`) — **0 payload copies** across subscribers and protocols.
3. **Detached Arena & Zero Idle Reassembly Memory:** `RequestArena` resets at handshake commit; idle `WsSlot`s hold `reassembly_buf = null` (0 bytes).
4. **Two-Point Memory Growth Gate (Principle IV):** Sustained bidirectional WebSocket traffic and topic broadcast fan-out (≥ 10^6 frames across 10k connections) MUST demonstrate flat/sub-linear RSS growth (two-point ratio `<= 1.02` `[design target]`) across two steady-state measurement windows.

---

## Component Interactions Summary

- **`CanonicalOpIR` (`sweet-api-framework`):** Supplies `OperationSpec` (`TransportKind::Duplex[InSchema, OutSchema]`), Phase-1 `FromRequestParts` extractors, L1i-resident `SchemaNode` validation tables, `Exact Mirror` serializers, RFC 9457 error mappers, and `AppPlan.freeze()` validation.
- **HTTP/1.1, `sweet-http2` (RFC 8441), `sweet-http3` (RFC 9220):** Own handshake transport framing, hop-by-hop header hygiene, H2 `DATA` / `WINDOW_UPDATE` bridging, and H3 `Http3Tunnel` (`conn_serial` guard + QUIC `MAX_DATA`/`MAX_STREAM_DATA` consumption credit) without duplicating routing or handler contracts.
- **Reactor (`epoll` / `io_uring`):** Enforces zero-spin `EPOLLOUT` disarm on empty drain, generational `Waker(slot_idx, gen)`, `sleeping`-flag-gated `eventfd` cross-core wakeups, `IORING_OP_SEND_ZC` + `CQE_F_NOTIF` retirement (`INV-M4`), and `getrandom` via `sweet.platform`.
- **`sweet-scheduler`:** Hosts core-local `TimerWheel` (1 ms tick, 2048 slots) driving lazy-rearmed ping intervals, pong deadlines, write-stall timeouts, and close-handshake grace timers.
- **`sweet-memory`:** Owns `SlotPool[WsSlot]`, `BlockPool` (for `HeadroomSlab`s and on-demand reassembly blocks), `RequestArena` reset at handshake, and the `INV-M8` ledger.
- **`sweet-sse`:** Shares the per-core flat packed-array `TopicRegistry`, `HeadroomSlab` format-once contract, and `sleeping`-flag-gated `eventfd` wakeup discipline.
- **`sweet-validator`:** Compiles `InSchema`/`OutSchema` into shared `.rodata` descriptor tables (Tier-A) or top-K `@hot` codecs (Tier-B) with bounded validation errors.
- **`sweet-lifecycle`:** Drives 3-phase graceful shutdown (`503` on new upgrades in Phase 1; suspend broadcasts in Phase 2; `CLOSE(1001)` + bounded `ws_shutdown_grace_ms` + force-close stragglers in Phase 3).
- **`sweet-observability`:** Records core-private `CoreMetrics` cells with `CardinalityGuard` labels and copies `trace_id`/`span_id` into `WsSlot` (`INV-L1..L6`, `T1..T9`).
- **`sweet-agent-experience`:** Projects `Duplex` operations, policies, capability status (`SW302`), and `INV-WS-1..14` verification obligations into `semantic-graph.v1.json` offline.

---

## Performance Targets & Measurement Requirements

All measurements obey **Constitution Principle IV**: open-loop load generation (or calibrated-peak rounds: settle → probe → binary search → five 30 s rounds at 90% peak), ≥ 10^5 timed operations per point, median + variance (stdev %) + tail percentiles through p99.999, **≤ 3% stdev publication gate**, allocation-counting CI gate, and realistic mixed payloads (no hello-world-only architecture decisions). All numbers below are design/estimated targets until measured post-S1:

- **B-WS-1 (Fused SIMD Unmask + UTF-8 Throughput):** 64 B, 1 KiB, and 64 KiB masked `TEXT` payloads (90% ASCII JSON, 10% multi-byte UTF-8) → **0 heap allocations/frame** `[design target]`; Tier-1 SIMD-32/64 ≥ **2.5×** throughput over Tier-0 scalar reference and **> 10 GiB/s** single-core on 64 KiB ASCII/mixed frames `[est.]` (gated by `G-PARSE`).
- **B-WS-2 (100k Idle Connections CPU & RSS):** 100,000 open WebSocket connections across 8 worker cores, 30 s lazy ping/pong → **< 1% steady-state CPU** between keepalive ticks and RSS within `INV-M8` formula (`256 B/slot` + ring descriptors, `0` reassembly bytes) `[design target]`.
- **B-WS-3 (Format-Once Multi-Wire Broadcast Fan-Out):** 1 topic → 10,000 subscribers (mixed H1/H2/H3) at 1,000 msg/s (256 B & 8 KiB payloads) → `O(1)` encode/core, `O(cores)` cross-core SPSC copies, two-point RSS growth ratio **≤ 1.02** `[design target]`; Tier-1 `SEND_ZC` reduces kernel copy CPU on ≥ 4 KiB slabs `[design target]`.
- **B-WS-4 (Slow-Consumer & Rate-Limit Isolation):** 9,900 healthy + 100 stalled / flooding peers → healthy subscriber p99.9 latency delta **≤ 5%**; stalled/flooding connections bounded strictly by `max_pending_bytes` and terminated cleanly via `CLOSE(1008)` `[design target]`.
- **B-WS-5 (Typed Duplex Echo Mixed Workload):** Mixed small JSON RPC + auth + `InSchema`/`OutSchema` `Exact Mirror` over H1/H2/H3 → **0 heap allocations/message** `[design target]`; same-host pinned-revision Flare comparison reported ONLY under identical machine, payloads, and ≤ 3% stdev gate (no pre-claimed measured win).

---

## Edge Cases

1. **Pre-Buffer 64-Bit Oversized / MSB=1 Frame Attack:** A client sends a 10-byte header declaring `payload_length = 0x7FFF_FFFF_FFFF_FFFF` (`> max_frame_bytes`) or `0x8000_0000_0000_0001` (`MSB=1`) with 0 payload bytes following → codec MUST immediately reject with `1009` (oversized) or `1002` (`MSB=1`) without allocating a single payload byte.
2. **Non-Minimal Length Encoding:** A client encodes a 10-byte payload using the 16-bit (`126`) or 64-bit (`127`) extended length field → codec MUST reject immediately with `CLOSE(1002)` per RFC 6455 §5.2.
3. **Multi-Byte UTF-8 Code Point Split Across `TEXT` + `CONTINUATION` Frames:** A 4-byte UTF-8 emoji (`F0 9F 98 80`) split across 4 separate 1-byte fragments with an interleaved `PING` frame in between MUST decode and validate cleanly as valid UTF-8, while an invalid continuation byte (e.g., `F0 9F 20`) MUST fail fast on the offending fragment with `CLOSE(1007)`.
4. **Arbitrary Split Across 4-Byte Masking Key & Payload:** Splitting a masked frame 1 byte at a time across header, extended length, masking key, and payload MUST produce the exact same unmasked bytes and UTF-8 decision as a contiguous buffer (testing `mask_offset` rotation modulo 4).
5. **Trailing Bytes Immediately After HTTP/1.1 `101` Handshake:** A client pipelines its first WebSocket frame in the same TCP packet as the HTTP/1.1 Upgrade request → unread bytes after `\r\n\r\n` MUST feed `WsCodec.step(...)` immediately without hanging on `epoll_wait`.
6. **Arena-Cap Exhaustion Pre-Upgrade:** If `RequestArena` exhausts during Phase-1 auth/header/query extraction, the request returns RFC 9457 `413`/`431`/`500` via the shared reset path without acquiring a `WsSlot`.
7. **Mid-Frame Cancellation / Peer `RST` / `RST_STREAM`:** Immediately unsubscribes from `TopicRegistry` via O(1) swap-remove, cancels/invalidates `TimerWheel` via `gen`, returns `reassembly_buf` to `BlockPool`, decrements queued `SlabRef`s, and retires `WsSlot` ONLY after `in_flight_writes == 0` and all `IORING_CQE_F_NOTIF` arrive (`INV-M4`, `INV-M7`).
8. **Stale `Http3Tunnel` Write or Credit After QUIC Migration/Recycle:** A delayed wake or credit referencing an old `(h3_conn_slot, old_conn_serial)` after slot reuse MUST be rejected in O(1) by the 64-bit `conn_serial` guard.
9. **Full Data Queue During `CLOSE(1008)` or Shutdown `CLOSE(1001)`:** Because control frames use the dedicated 1-slot `ctrl_slab` priority bypass, a slow consumer with 64/64 queued data frames still receives `CLOSE(1008)` / `CLOSE(1001)` deterministically.
10. **Cross-Core SPSC Ring Full During Broadcast Burst:** Must NOT block the publishing core or leak sender pointers (`INV-M3`); drops cleanly for the saturated remote core and increments `sweet_ws_cross_core_dropped_total`.
11. **`permessage-deflate` Zip Bomb:** A 10 KiB compressed frame inflating toward 1 GiB MUST abort incrementally the instant decoded output exceeds `max_decompressed_bytes` (default `16 MiB`) with `CLOSE(1009)` and `0` allocations past the cap.
12. **CSWSH `Origin` Bypass Attempts:** `Origin: https://trusted.com.evil.com` or `Origin: null` against allowlist `["https://trusted.com"]` MUST reject with `403 Forbidden`.
13. **Upgrade Over TLS Cleartext Leak (Flare APP-48 Class):** An HTTP/1.1 WebSocket upgrade arriving over TLS MUST remain bound to the TLS/kTLS transport wrapper after `101`; raw plaintext socket writes on a TLS connection are structurally unrepresentable.
14. **Wire-Illegal `CLOSE` Codes & 1-Byte `CLOSE` Payload:** Receiving `CLOSE` with payload length `1`, or status code `1005`, `1006`, `1015`, `999`, or `5000` MUST fail with `CLOSE(1002)`.

---

## Non-Goals

1. **Foreign C/Rust WebSocket or compression libraries:** `uWebSockets`, `zlib`, `libdeflate`, OpenSSL, and `rustls` are permanently prohibited under Constitution Principle VII / N1.
2. **Unidirectional server-only text streams:** Handled by `sweet-sse` (`ServerStream`).
3. **WebTransport / HTTP/3 Datagrams:** Separate future capability requiring its own spec (`sweet-http3` non-goal).
4. **Proprietary RPC framing (Socket.IO, GraphQL-WS) baked into core:** Belong as optional user-space subprotocol adapters layered cleanly on top of `Duplex[InSchema, OutSchema]` and `Sec-WebSocket-Protocol`.
5. **Distributed multi-node broker (Redis/NATS pub/sub) in core V1:** `TopicRegistry` and `WsBroker` own single-node multi-core fan-out (`INV-M3`); multi-node pub/sub adapters (superseding `docs/history/sweet-api-framework/design.md`'s `RedisPubSubAdapter`) are opt-in external service adapters cleanly decoupled from core framing.
6. **Mojo implementation, test suites, or TLA+/Lean formal proofs in this specification package:** Held under [S1](../sweet-api-framework/mojo-stability.md).

---

## Evidence & Traceability

- **Governing repository contracts:** [Constitution](../../../sweet/.specify/memory/constitution.md) (Principles I–XIV); [philosophy.md](../sweet-api-framework/philosophy.md) (Laws L1–L12); [operation-ir.md](../sweet-api-framework/operation-ir.md) (§3–§8); [execution-model.md](../sweet-api-framework/execution-model.md); [sweet-memory/design.md](../sweet-memory/design.md) (`INV-M1..M8`); [sweet-sse/design.md](../sweet-sse/design.md) (shared `TopicRegistry`, `HeadroomSlab`, `sleeping`-flag-gated `eventfd`); [sweet-http2/design.md](../sweet-http2/design.md) (RFC 8441 & immutable broadcast 2-entry `iovec`); [sweet-http3/design.md](../sweet-http3/design.md) (RFC 9220 Extended CONNECT & crypto/`SW302` gate); [sweet-scheduler/design.md](../sweet-scheduler/design.md) (`TimerWheel`); [sweet-lifecycle/design.md](../sweet-lifecycle/design.md) (3-budget shutdown); [sweet-observability/design.md](../sweet-observability/design.md) (`CoreMetrics`, `CardinalityGuard`, `INV-L1..L6`, `T1..T9`); [mojo-stability.md](../sweet-api-framework/mojo-stability.md) (S1); [native-migration.md](../sweet-api-framework/native-migration.md) (N1).
- **Research corpus:** `docs/research/01-mojo-toolchain-verification.md` (original 1.2.0 pin and vocabulary); `docs/research/02-memory-architecture.md` (`INV-M1..M8`, budget formula); `docs/research/04-http-transport.md` (Amendment S5 3-phase shutdown & uWS CVE-2021-45945 custom-parser risk); `docs/research/05-observability.md`; `docs/research/06-runtime-services.md`; `docs/research/07-flare-foundation-evaluation.md` (DR-02 Flare study, `flare/ws/` heap-per-frame analysis, APP-48 TLS cleartext audit finding); `docs/research/08b-platformatic-perf-engineering.md` (3% stdev & two-point memory growth gates).
- **Superseded historical artifact:** [archived design](../../../docs/history/sweet-api-framework/design.md) Component 13 (lines 809–1009).
- **External standards & primary references:** RFC 6455 (The WebSocket Protocol); RFC 8441 (Bootstrapping WebSockets with HTTP/2); RFC 9220 (Bootstrapping WebSockets with HTTP/3); RFC 7692 (Compression Extensions for WebSocket); RFC 1951 (DEFLATE); RFC 3629 (UTF-8); FIPS 180-4 (SHA-1, handshake framing only); RFC 9110 / RFC 9112 / RFC 9113 / RFC 9114 / RFC 9457; Keiser & Lemire ("Validating UTF-8 in Less Than One Instruction Per Byte", *Software: Practice and Experience*, 2021); Elysia v2 (`2.0.0-rc.4`) `.ws()` ergonomics & Elysia 1.4.31 hardening.

## Architectural review

### Handshake and message assembly (Requirement 1, Requirement 2, Requirement 3, Requirement 4, Requirement 6)

- **Identity** — One negotiated duplex session spans the handshake and trailing bytes. A fragmented message keeps its opcode and UTF-8 state across interleaved control frames.
- **Authority** — Check origin and subprotocol before commit. Validate frame bounds before buffering and completed message validity before typed delivery.
- **Ownership** — On H1 commit the adapter passes unread bytes to the codec once. The detached WsSlot owns incremental state and on-demand reassembly.
- **Lifetime** — A protocol error ends message delivery. Release partial assembly after codec views expire, retaining only independently owned bytes for any pending close write.
- **Evidence (hypothetical)** — An Upgrade and first frame arrive together and the application receives the first message twice.

### Fan-out and close (Requirement 7, Requirement 8, Requirement 9, Requirement 11)

- **Identity** — A subscriber's connection serial and slot generation distinguish its queue from a later occupant.
- **Authority** — The receiving core checks target identity, close state and queue limits on delayed fan-out. Recheck activity before acting on lazy keepalive timers.
- **Ownership** — Each accepted queue entry retains a shared slab reference. The sending core accounts for its transport's outstanding references.
- **Lifetime** — Closing stops new application sends. Drop queued references on teardown and retire submitted references after writes and required zero-copy notifications. Only the final release frees the slab.
- **Evidence (hypothetical)** — One subscriber disconnects during broadcast and another's pending send exposes overwritten payload bytes.
