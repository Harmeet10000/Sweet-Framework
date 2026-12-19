# Design Document: Sweet WebSocket (`sweet-websocket`)

[Architectural review](requirements.md#architectural-review)

**Status:** Normative architecture specification (Draft pending owner review) · **Toolchain:** Mojo `>=1.3.0,<1.4.0` ([S1](../sweet-api-framework/mojo-stability.md) holds Mojo implementation; [N1](../sweet-api-framework/native-migration.md) requires pure-Mojo runtime and libraries).
**Authority:** Realizes [sweet-websocket/requirements.md](requirements.md) under [Sweet Constitution](../../../sweet/.specify/memory/constitution.md), [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md), [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Execution Model](../sweet-api-framework/execution-model.md), and [Sweet Memory](../sweet-memory/design.md).
**Supersession:** Replaces Component 13 in [archived design](../../../docs/history/sweet-api-framework/design.md) (lines 809–1009).

---

## 1. Overview

### 1.1 Purpose and Scope

`sweet-websocket` implements Sweet's pure-Mojo, sans-I/O, full-duplex WebSocket server and client engine across **HTTP/1.1 Upgrade** (RFC 6455), **HTTP/2 Extended CONNECT** (RFC 8441), **HTTP/3 Extended CONNECT** (RFC 9220), and gated pure-Mojo **`permessage-deflate`** (RFC 7692).

The architecture is engineered explicitly to eliminate structural bottlenecks present in both Flare's `flare/ws/` design-study reference (DR-02) and the superseded Sweet 0.26 historical sketch (`docs/history/sweet-api-framework/design.md` lines 809–1009):

| Dimension | Legacy History Sketch (0.26) | Flare Reference (`flare/ws/`, DR-02) | Sweet WebSocket (`sweet-websocket`) |
|---|---|---|---|
| **Unmask + UTF-8 Validation** | Separate AVX-512-only unmask; no fused UTF-8 validation; raw `DTypePointer` | Allocates heap `List[UInt8]` per frame, copies + SIMD-32 unmasks, then runs a **second** scalar UTF-8 pass | **Fused single-pass in-place SIMD-32/64 unmask + RFC 3629 UTF-8** in the same vector registers (`0` heap allocs, `1` memory read pass) + scalar oracle fallback |
| **Idle Connection Footprint** | Connection-lifespan heap `Arena` + `List[String]` subscriptions + `Dict[Int, WebSocketConnection]` | Pooled buffers + heap `String`/`List[UInt8]` frame objects | **Detached `RequestArena`** (reset at handshake commit) → **256-byte `WsSlot`** + `0` B idle reassembly (`~128 MiB` for 100k slots+rings vs `6.4 GiB` pinned arenas) `[design]` |
| **Topic Registry & Fan-Out** | `Dict[String, List[Int]]` + `Dict[Int, List[String]]` (heap pointer chasing) | App-managed fan-out; per-frame heap copies | **Per-core flat packed `TopicSubscriber` arrays** (16 B/entry = 4/cache line, O(1) swap-remove, shared with `sweet-sse`) |
| **Multi-Wire Broadcast** | Single H1 path; unbudgeted copy per subscriber | Separate `server_h2`/`server_h3` adapters; copies per subscriber | **Format-once `HeadroomSlab`** (2/4/10 B WS header prepended backwards once) + immutable 2-entry `iovec` / `SEND_ZC` across H1, H2, and H3 + `O(cores)` SPSC + `sleeping`-flag-gated `eventfd` |
| **H2 / H3 Bridging** | HTTP/1.1 only | Dedicated `server_h2`/`server_h3` modules; `raises` error model | One `CanonicalOpIR` `Duplex[InSchema, OutSchema]` route across H1/H2/H3; **`Http3Tunnel` 64-bit `conn_serial` guard** + consumption-driven QUIC `MAX_DATA` credit |
| **Dependencies (N1)** | Assumed libuv/foreign helpers | OpenSSL C++, Rust `rustls` cdylib, `zlib`/`libdeflate` C FFI | **100% pure Mojo** (SHA-1, Base64, UTF-8, framing, gated pure-Mojo DEFLATE); `SW302` while unavailable; OS syscalls isolated in `sweet.platform` |

### 1.2 Key Design Principles

1. **One `Duplex` contract, three HTTP wires:** `OperationSpec` (`TransportKind::Duplex[InSchema, OutSchema]`) owns route matching, Phase-1 `FromRequestParts` (auth, path, query, cookies, CSWSH `Origin`, subprotocols), typed `SchemaNode` validation, `Exact Mirror` serialization, OpenAPI/AX projection, and `Outcome[A, E]` error mapping identically across H1, H2, and H3.
2. **Pre-buffer rejection before allocation:** Frame headers, reserved bits, opcodes, minimal length encoding, MSB=1, `max_frame_bytes`, and `max_message_bytes` are validated from the 2–10 byte header *before* reserving or buffering payload bytes (`CLOSE(1002)` / `CLOSE(1009)`).
3. **Single-pass fused SIMD with scalar oracle:** In-place SIMD-32/64 unmask + RFC 3629 UTF-8 runs on exclusively owned receive slabs in one memory read pass; a pure-Mojo scalar DFA is the normative oracle and fallback, with SIMD gated by `G-PARSE` (Principle VIII).
4. **Shared-nothing memory law (`INV-M1..M8`):** Every `WsSlot`, `HeadroomSlab`, `TopicRegistry` entry, and on-demand reassembly block is allocated and freed on one owning core; cross-core fan-out sends at most `O(cores)` owned byte copies over bounded SPSC rings (`INV-M3`) with `sleeping`-flag-gated `eventfd` wakeups.
5. **Zero-spin idle parking & bounded slow consumers:** Disarm `EPOLLOUT` on empty drain; ride `sweet-scheduler` `TimerWheel` with lazy re-arm on inbound traffic; bound every outbound queue with explicit `DropOldest | DropNewest | Close1008` policy plus a reserved 1-slot control bypass for `CLOSE`/`PONG`/`PING`.

### 1.3 Target Performance Characteristics

| Metric | Tier-0 Baseline | Tier-1 Hardware Fast Path | Basis / Label |
|---|---|---|---|
| Heap allocations per frame (single-frame steady state) | `0` | `0` | `[design target]` (`INV-M6`) |
| Fused unmask + UTF-8 (1 KiB masked `TEXT`, 90% ASCII) | `~600–1,200 ns` (scalar XOR + DFA) | `< 250 ns` (SIMD-32/64 fused pass) | `[est.]` (gated by `G-PARSE`) |
| Fused unmask + UTF-8 throughput (64 KiB `TEXT`) | `~1.5–3 GiB/s` (scalar) | `> 10 GiB/s` (AVX2/AVX-512 single-read) | `[est.]` (gated by `G-PARSE`) |
| Idle connection metadata | `256 B` (`WsSlot`) + `0 B` reassembly | `256 B` (`WsSlot`) + `0 B` reassembly | `[design]` (vs 64 KiB pinned arena) |
| Idle CPU at 100,000 WS connections (30 s lazy ping) | `< 1%` between ping ticks | `< 0.5%` (`io_uring` `DEFER_TASKRUN`) | `[design target]` |
| Broadcast cost (`K` subs across `C` cores, H1+H2+H3) | `O(1)` encode/core, `O(C)` SPSC copies | Same + `IORING_OP_SEND_ZC` (`>= 4 KiB`) | `[design]` |

---

## 2. S1 Stability Hold & N1 Pure-Mojo Compliance

- **S1 Hold ([mojo-stability.md](../sweet-api-framework/mojo-stability.md)):** Every Mojo 1.3.0 interface in §5 is a syntax-normative design contract. Implementation, SIMD intrinsics, pure-Mojo SHA-1/Base64/DEFLATE code, `getrandom`/`epoll`/`io_uring` platform wrappers, tests, and benchmarks remain **held** until Modular `@stable` markers cover every required API and transitive dependency on a reviewed pin.
- **N1 Pure-Mojo Boundary ([native-migration.md](../sweet-api-framework/native-migration.md)):** Zero foreign runtime libraries (`uWebSockets`, `zlib`, `libdeflate`, OpenSSL, `rustls`). Only reviewed Linux OS syscalls (`epoll`, `io_uring`, `eventfd`, `getrandom`, `send`, `writev`) behind private `sweet.platform` modules are permitted.
- **Explicit `SW302` Capability Gates:**
  - **`ws.permessage_deflate`:** Returns `SW302 unsupported_capability` whenever required before pure-Mojo RFC 1951 DEFLATE/INFLATE passes S1 and N1 gates.
  - **`ws.http3` (RFC 9220):** Returns `SW302 unsupported_capability` whenever required before `sweet-http3` clears its S1 and crypto gates (`sweet-http3/design.md` §3.2).
  - **SHA-1 Scope:** Pure-Mojo SHA-1 (FIPS 180-4) is strictly private to RFC 6455 §1.3 `Sec-WebSocket-Accept` framing and SHALL NOT be exported as a general-purpose cryptographic hash.

---

## 3. Architecture

### 3.1 System Architecture Diagram

```mermaid
graph TB
    subgraph "CanonicalOpIR (.rodata, Process-Static)"
        OP[OperationSpec<br/>Duplex InSchema OutSchema]
        TBL[L1i-Resident Schema Tables<br/>Exact Mirror + Pre-baked CLOSE/PING/503]
        PMASK[Atomic core_subscriber_mask<br/>Cold-Path 0<->1 Presence Bits]
    end

    subgraph "Per Worker Core (× N, Shared-Nothing, !Send)"
        RA[RequestArena 64 KiB<br/>Reset Immediately at Upgrade Commit]
        SP[SlotPool WsSlot<br/>256 B Fixed Slots]
        BP[BlockPool / TX Pool<br/>128 B HeadroomSlabs + On-Demand Reassembly]
        CODEC[WsCodec Sans-I/O<br/>Pre-Buffer Check + Fused SIMD Unmask & UTF-8]
        WIRE[Multi-Wire Bridges<br/>H1 Upgrade · H2 RFC 8441 · H3 Http3Tunnel]
        TR[Shared TopicRegistry<br/>Flat Packed Subscriber Arrays, O1 Swap-Remove]
        BRK[WsBroker<br/>Format-Once Slab + 2-Entry iovec / SEND_ZC]
        TW[sweet-scheduler TimerWheel<br/>Lazy Ping/Pong + Stall + Close Grace]
        REACT[Reactor: epoll / io_uring<br/>Zero-Spin Disarm + Generational Waker]
        MET[CoreMetrics + Log Ring<br/>Zero-Alloc Plain Adds]
    end

    subgraph "Cross-Core Boundary (INV-M3)"
        SPSC[Bounded SPSC Inbox Rings<br/>Owned Copies O cores + sleeping-Gated eventfd]
    end

    OP --> RA
    TBL --> CODEC
    TBL --> BRK
    RA -->|Handshake Commit: Detach & Reset| SP
    WIRE <--> CODEC
    CODEC <--> SP
    SP <--> BP
    SP <--> TW
    SP <--> TR
    TR -.->|0<->1 cold flip| PMASK
    BRK --> TR
    BRK --> BP
    BRK --> WIRE
    BRK -->|Owned Copy, O cores| SPSC
    SPSC -->|Wake only if sleeping==1| REACT
    WIRE <--> REACT
    REACT --> MET
    CODEC --> MET
    BRK --> MET
```

### 3.2 Unified Multi-Wire Handshake & Arena Detachment Sequence

```mermaid
sequenceDiagram
    participant Peer as Client (H1 / H2 / H3)
    participant Wire as H1 / H2 / H3 Adapter
    participant Runner as Reactor Request Runner
    participant RA as RequestArena (64 KiB)
    participant Slot as SlotPool[WsSlot] (256 B)
    participant TW as TimerWheel (Core-Local)

    Peer->>Wire: GET Upgrade (H1) OR CONNECT :protocol=websocket (H2/H3)
    Wire->>Runner: Request head complete (retain any H1 trailing bytes)
    Runner->>RA: Phase-1 FromRequestParts (Auth, Path, Query, Cookies, CSWSH Origin, Subprotocol)
    alt Rejected (400/401/403/422/426/429) or Capacity Shed (503)
        Runner->>Wire: Pre-baked RFC 9457 / 503 response
        Runner->>RA: Shared completion path -> reset()
    else Accepted for Duplex
        Runner->>Slot: acquire() -> WsSlot(slot_idx, gen, conn_serial)
        Runner->>Slot: Copy TraceContext, op_id_index, subprotocol_idx, wire_kind, flags
        Runner->>Wire: Enqueue 101 Switching Protocols (H1, SHA-1/Base64) OR :status 200 (H2/H3)
        Runner->>TW: Register lazy ping timer (default 30_000 ms)
        Runner->>RA: IMMEDIATELY run cleanup handlers & reset() (Law L6, INV-M2/M7)
        Note over Slot,Wire: Connection retains 256 B WsSlot only — 0 RequestArena bytes pinned
        opt H1 trailing bytes present in receive buffer
            Wire->>Slot: Feed unread suffix immediately to WsCodec.step(...)
        end
    end
```

### 3.3 Zero-Spin Idle Parking & `sleeping`-Flag-Gated `eventfd` Wakeup

Aligned directly with [sweet-sse/design.md](../sweet-sse/design.md) §3.3 so both realtime engines share one reactor wakeup primitive:

1. **Immediate Writable Disarm on Empty Drain:** Whenever `WsSlot.pending_frames == 0`, `WsSlot.ctrl_slab == null`, and no partial head-slab suffix remains unsent, the reactor immediately disarms `EPOLLOUT` (epoll) or submits no write SQE (`io_uring`) and marks `writable_armed = 0` (`IdleParked`).
2. **Same-Core Wakeup (0 Syscalls):** Local broadcasts or handler writes push `Waker(slot_idx, gen)` onto the core's local ready queue. The worker checks `slots[slot_idx].gen == gen`, attempts optimistic inline `send()` (H1) or H2/H3 frame emission, and arms `EPOLLOUT` / write SQE **only** when `EAGAIN` or flow-control window exhaustion leaves unsent bytes.
3. **Cross-Core `sleeping`-Flag-Gated `eventfd` Protocol (Eliminating Syscall Storms):**
   - Each worker core publishes a cache-line-padded atomic `core_sleeping: AtomicUInt8` (`0 = running`, `1 = entering/in kernel wait`).
   - **Consumer (entering wait):** Before calling `epoll_wait` / `io_uring_enter`, the worker stores `core_sleeping.store(1, SeqCst)`, re-checks all `(N - 1)` SPSC inbox tails (`Acquire`) to close the lost-wakeup window; if any inbox is non-empty, it stores `core_sleeping.store(0, Relaxed)` and drains immediately without sleeping. On return from kernel wait, it immediately clears `core_sleeping.store(0, Relaxed)`.
   - **Producer (cross-core broadcast):** Copies the formatted unmasked WS frame payload ONCE into the target core's SPSC slot, advances the SPSC tail (`Release`), executes a `SeqCst` load of `target.core_sleeping`, and invokes `write(target.eventfd, 1)` **ONLY IF `target.core_sleeping == 1`**.
   - **Result:** Under high broadcast load (active target cores), cross-core `eventfd` syscalls drop to **~0/s**; when target cores are idle, wake latency is a single `eventfd` write per sleep cycle (`sweet_ws_eventfd_wakes_total`).

---

## 4. Sans-I/O State Machines

### 4.1 `WsCodec` Incremental Frame Parser & Reassembler (`step(mut self, bytes, eof)`)

Pure, socket-free, clock-free state machine mirroring [execution-model.md](../sweet-api-framework/execution-model.md). `consumed` is strictly monotonic and bounded by `bytes.length`.

| Phase | Bytes / Trigger | Validation & Pre-Buffer Checks | State Retained Across Splits | Next Phase / Output |
|---|---|---|---|---|
| `HeaderByte0` | Byte 0 (`FIN \| RSV1..3 \| Opcode`) | Reject `RSV2!=0`, `RSV3!=0`, unnegotiated `RSV1!=0`, `RSV1!=0` on `CONTINUATION`/control, reserved opcodes `0x3..0x7`/`0xB..0xF`, fragmented control (`FIN==0` & `opcode>=0x8`), invalid `CONTINUATION`/interleaved data (`1002`). | `frame_flags`, `frame_opcode`, `msg_opcode` | `HeaderByte1` |
| `HeaderByte1` | Byte 1 (`MASK \| Len7`) | Server: reject `MASK==0` (`1002`). Client: reject `MASK==1` (`1002`). Control: reject `Len7 > 125` (`1002`). If `Len7 <= 125`: check `max_frame_bytes` & `max_message_bytes` (`1009`). | `frame_remaining` (if `<= 125`), `ext_len_bytes_read = 0` | `ExtLen16` (`126`), `ExtLen64` (`127`), `MaskKey` (`MASK==1`), or `PayloadInPlace`/`ControlPayload`/`FrameComplete` |
| `ExtLen16` | 2 bytes (big-endian `UInt16`) | Reject non-minimal `< 126` (`1002`). Check `len > max_frame_bytes` or `msg_bytes_accum + len > max_message_bytes` (`1009`) **BEFORE allocating**. | `hdr_scratch[0..2]`, `ext_len_bytes_read` | `MaskKey` (`MASK==1`) or `PayloadInPlace` |
| `ExtLen64` | 8 bytes (big-endian `UInt64`) | Reject `MSB == 1` (`bit 63`, `1002`) and non-minimal `< 65_536` (`1002`). Check overflow-safe `len > max_frame_bytes` or `msg_bytes_accum + len > max_message_bytes` (`1009`) **BEFORE allocating**. | `hdr_scratch[0..8]`, `ext_len_bytes_read` | `MaskKey` (`MASK==1`) or `PayloadInPlace` |
| `MaskKey` | 4 bytes (`mask_key_u32`) | Accumulate up to 4 bytes across splits; set `mask_offset = 0`. | `hdr_scratch[0..4]`, `mask_bytes_read` | `ControlPayload` (if control), `PayloadInPlace` (if `frame_remaining > 0`), else `FrameComplete` |
| `PayloadInPlace` | `n = min(avail, frame_remaining)` | Unmask `bytes[pos..pos+n]` **in place** via fused SIMD-32/64 XOR (+ incremental RFC 3629 UTF-8 if `TEXT` message and uncompressed). Fail fast with `1007` on invalid UTF-8. Append to on-demand `reassembly_buf` ONLY if multi-frame or spanning receive slabs. | `frame_remaining -= n`, `mask_offset`, `utf8_state`, `msg_bytes_accum += n` | Stay in `PayloadInPlace` if `frame_remaining > 0`, else `FrameComplete` |
| `ControlPayload` | `n = min(avail, frame_remaining)` (`<= 125 B`) | Unmask into inline 125-byte stack/control scratch (never touches active `reassembly_buf` so interleaved control frames preserve open data fragments!). | `frame_remaining`, `mask_offset` | `CloseValidating` (`0x8`) or emit `Ping`/`Pong` -> `HeaderByte0` |
| `CloseValidating` | Complete `CLOSE` payload (`0..125 B`) | Reject `len == 1` (`1002`). If `len >= 2`: validate wire-legal close code (`1000..1003`, `1007..1014`, `3000..4999`; else `1002`) and validate `payload[2..]` UTF-8 (`1007`). | `close_code` | Emit `WsStepEvent::Close(code, reason_span)` -> `HeaderByte0` |
| `FrameComplete` | `frame_remaining == 0` | If `FIN == 0`: keep `msg_opcode` open, return to `HeaderByte0`. If `FIN == 1`: if compressed (`RSV1`), finalize incremental INFLATE (`<= max_decompressed_bytes`, `1009`) & validate UTF-8 (`TEXT`); else verify `utf8_state == UTF8_ACCEPT` (`1007`). Emit complete `WsMessageView`. | Reset `msg_opcode = 0`, `msg_bytes_accum = 0`, `utf8_state = 0` | Emit `WsStepEvent::Message(view)` -> `HeaderByte0` |
| `Rejected` | Any protocol/UTF-8/size error or mid-frame `eof` | Latch exact RFC 6455 close code (`1002` / `1007` / `1009` / `1006`). Never resynchronize or consume further bytes. | `close_code` | Terminal (`WsStepEvent::Error(code)`) |

### 4.2 Connection Lifecycle & Closing Handshake State Machine

All transitions execute exclusively on the owning worker core (`INV-M1`).

```text
  [Free] ──acquire()──▶ [Handshake] ──101 / 200 queued──▶ [OpenActive]
                             │                               │     ▲
                     reject / 503                     tx empty   Waker / Timer /
                             │                      (disarm OUT) Inbound PING/Msg
                             ▼                               ▼     │
                        [Retired] ◀──in_flight==0 &── [IdleParked]
                             ▲         ZC notifs==0          │
                             │                               │ local/peer CLOSE,
                             │      grace expired /          │ 1002/1007/1008/1009,
                             │      peer CLOSE echo          │ shutdown Phase 3
                             │                               ▼
                        [Draining] ◀────CLOSE queued──── [Closing]
```

| State | Writable Armed | Reads Admitted | Topic Fan-Out | Permitted Transitions |
|---|---|---|---|---|
| `Handshake` | Armed for `101`/`200` | No (upgrade head done) | No | `-> OpenActive` (reset `RequestArena`), `-> Retired` (pre-commit reject) |
| `OpenActive` | Armed ONLY while unsent > 0 | Yes (unless `ReadPaused`) | Yes | `-> IdleParked` (tx drained, **disarm OUT**), `-> Closing` (CLOSE / error / shutdown) |
| `IdleParked` | **Strictly DISARMED (`0`)** | Yes | Yes | `-> OpenActive` (Waker / Timer / inbound frame), `-> Closing` (peer CLOSE/EOF/RST/timeout/shutdown) |
| `Closing` | Armed for `ctrl_slab` `CLOSE` | Drain until peer `CLOSE` or EOF | **No** (unsubscribed O(1)) | `-> Draining` (`CLOSE` flushed to kernel), `-> Retired` (fatal RST & `in_flight == 0`) |
| `Draining` | Disarmed after `CLOSE` flush | Await peer `CLOSE` within grace | **No** | `-> Retired` (peer `CLOSE`/EOF or `close_timeout_ms`/`ws_shutdown_grace_ms` expired AND `in_flight == 0` AND `zc_notifs == 0`) |
| `Retired` | None; `gen += 1`; returned to `SlotPool` | No | No | `-> Free` (quarantined if `gen == UInt32.MAX`) |

### 4.3 Multi-Wire Transport Bridges (H1, H2 RFC 8441, H3 RFC 9220)

| Wire | Upgrade Commit | Inbound Bytes → `WsCodec` | Flow-Control Credit | Outbound `WsFrame` → Wire | Peer Close / Reset Mapping |
|---|---|---|---|---|---|
| **HTTP/1.1** (`H1_UPGRADE`) | Rejects any upgrade carrying non-zero `Content-Length` or `Transfer-Encoding` (`400 Bad Request`); commits `101 Switching Protocols` + pure-Mojo SHA-1/Base64 `Sec-WebSocket-Accept`; preserves TLS/kTLS wrapper (APP-48 guard) | Direct mutable TCP/TLS receive slab + immediate handoff of any trailing pipelined WS frame bytes after `\r\n\r\n` | TCP window (pause `EPOLLIN` if `ReadPaused`) | Direct contiguous `[ws_hdr + ws_payload]` from slot-pinned `HeadroomSlab` (`send` / `IORING_OP_SEND` / `SEND_ZC`) | TCP FIN → `eof=True`; TCP RST → `Abort(PeerClosed)` / `1006` |
| **HTTP/2** (`H2_CONNECT`, RFC 8441) | `SETTINGS_ENABLE_CONNECT_PROTOCOL=1`; `:method=CONNECT`, `:protocol=websocket` → `:status=200` (strips H1 hop-by-hop) | H2 stream `DATA` payload slices (worker-owned plaintext receive slab → in-place unmask works identically) | Credit H2 stream + coalesced conn `WINDOW_UPDATE` for **all** consumed stream bytes (WS hdr + mask + payload + control) **only after** `WsCodec` + handler consume bytes | Unicast (`refcount==1`): prepend 9 B H2 `DATA` hdr into headroom; **Broadcast (`refcount>1`)**: **immutable 2-entry `iovec` `[slot_pinned_9B_hdr, shared_ws_slice]`** (stack hdr allowed *only* for synchronous `writev`) split to `min(max_frame_size, window)` | H2 `END_STREAM` → `eof=True`; `RST_STREAM` → `Abort(PeerClosed)` / `1006` |
| **HTTP/3** (`H3_CONNECT`, RFC 9220) | `SETTINGS_ENABLE_CONNECT_PROTOCOL=1` (crypto-ready only, else `SW302`); `:method=CONNECT`, `:protocol=websocket` → `:status=200` | `Http3Tunnel` verifies `conn_serial`, passes decrypted H3 `DATA` payload slices to `WsCodec` | `Http3Tunnel.credit_consumed(n)` credits **all** consumed stream bytes (hdr + mask + payload + control) into QUIC `MAX_STREAM_DATA` + `MAX_DATA` **only after** WS consumption | **Immutable 2-entry `iovec` `[slot_pinned_h3_varint_hdr, shared_ws_slice]`** debiting H3 `DATA` varint hdr + payload against QUIC stream/conn credit | H3 stream `FIN` → `eof=True`; `RESET_STREAM`/`STOP_SENDING` → `Abort(PeerClosed)` / `1006` |

---

## 5. Components and Interfaces (Mojo 1.3.0 Vocabulary)

All interfaces obey Constitution Principle I (Mojo 1.3.0: `def`, `mut`, `var`, `out`, `deinit`, `^`, `Pointer`, `StringSpan`, `Span[UInt8]`, `Array`, `length`, `alloc(Layout[...])`, `comptime`) and remain held from implementation under S1.

### 5.1 Opcodes, Close Codes, Policies & Configuration

```mojo
struct WsOpcode:
    var code: UInt8
    comptime CONTINUATION: UInt8 = 0x0
    comptime TEXT: UInt8 = 0x1
    comptime BINARY: UInt8 = 0x2
    comptime CLOSE: UInt8 = 0x8
    comptime PING: UInt8 = 0x9
    comptime PONG: UInt8 = 0xA

struct WsCloseCode:
    var code: UInt16
    comptime NORMAL: UInt16 = 1000
    comptime GOING_AWAY: UInt16 = 1001
    comptime PROTOCOL_ERROR: UInt16 = 1002
    comptime UNSUPPORTED_DATA: UInt16 = 1003
    comptime INVALID_PAYLOAD: UInt16 = 1007
    comptime POLICY_VIOLATION: UInt16 = 1008
    comptime MESSAGE_TOO_BIG: UInt16 = 1009
    comptime MANDATORY_EXT: UInt16 = 1010
    comptime INTERNAL_ERROR: UInt16 = 1011

struct WsWireKind:
    var code: UInt8
    comptime H1_UPGRADE: UInt8 = 0
    comptime H2_CONNECT: UInt8 = 1
    comptime H3_CONNECT: UInt8 = 2

struct WsOverflowPolicy:
    var code: UInt8
    comptime DROP_OLDEST: UInt8 = 0
    comptime DROP_NEWEST: UInt8 = 1
    comptime CLOSE_1008: UInt8 = 2

struct WsDeflateMode:
    var code: UInt8
    comptime DISABLED: UInt8 = 0            # Default; never negotiates RSV1
    comptime OPTIONAL: UInt8 = 1            # Negotiate only when pure-Mojo DEFLATE is S1-cleared
    comptime REQUIRED: UInt8 = 2            # Fails freeze/start with SW302 while unavailable

struct WsOriginPolicy:
    var require_origin_header: Bool         # Default: True in prod (CSWSH fail-closed)
    var allow_wildcard_opt_in: Bool         # Default: False (audited by sweet check)
    var allowed_origins: Span[StringSpan]   # Process-static .rodata normalized origins

struct WsConfig:
    var max_frame_bytes: UInt64             # Default: 1_048_576 (1 MiB), checked pre-buffer
    var max_message_bytes: UInt64           # Default: 10_485_760 (10 MiB), checked pre-buffer
    var max_decompressed_bytes: UInt64      # Default: 16_777_216 (16 MiB) zip-bomb cap
    var max_connections_per_core: UInt32    # Default: 4_096
    var max_pending_frames: UInt16          # Default: 64
    var max_pending_bytes: UInt32           # Default: 65_536 (64 KiB)
    var max_subscriptions_per_slot: UInt16  # Default: 64
    var max_broadcast_fanout_per_tick: UInt32  # Default: 1_024
    var overflow_policy: WsOverflowPolicy   # Default: CLOSE_1008
    var ping_interval_ms: UInt32            # Default: 30_000 (0 disables)
    var pong_timeout_ms: UInt32             # Default: 10_000
    var close_timeout_ms: UInt32            # Default: 5_000
    var write_stall_timeout_ms: UInt32      # Default: 30_000
    var ws_shutdown_grace_ms: UInt32        # Default: 5_000 (Phase-3 shorter WS grace)
    var max_messages_per_sec: UInt32        # Default: 100 (0 disables)
    var max_bytes_per_sec: UInt32           # Default: 1_048_576 (0 disables)
    var max_validation_errors: UInt16       # Default: 32 (Elysia 1.4.31 hardening)
    var zc_threshold_bytes: UInt32          # Default: 4_096 (IORING_OP_SEND_ZC threshold)
    var deflate_mode: WsDeflateMode         # Default: DISABLED
    var paranoia_mode: Bool                 # Default: False (strict PING nonce PONG check)
    var simd_unmask_utf8_enabled: Bool      # Default: True (gated by G-PARSE)

struct WsMessageView:
    # Borrowed view valid ONLY for the synchronous handler invocation epoch (INV-M5)
    var opcode: UInt8                       # WsOpcode.TEXT | WsOpcode.BINARY
    var payload: Span[UInt8]                # Points into in-place receive slab OR reassembly_buf
```

### 5.2 Detached-Arena `WsSlot` (Exact 256 Bytes = 4 Cache Lines)

Allocated from per-core `SlotPool[WsSlot]`. Every hot I/O, generation, `conn_serial`, lazy keepalive, and queue field fits in Cache Line 0 (`0..63`) so idle checks and frame dispatch avoid cold cache misses.

```mojo
struct SubBackRef:                          # 8 bytes: O(1) swap-remove back-pointer
    var topic_id: UInt32
    var pos_in_topic: UInt32

struct WsSlot:                              # Static assert: size_of[WsSlot]() == 256
    # --- Cache Line 0 (bytes 0..63): Hot I/O, Generation, Serial & Lazy Keepalive ---
    var slot_idx: UInt32                    # 0..3
    var gen: UInt32                         # 4..7   Incremented on every retire (Waker/Timer guard)
    var conn_serial: UInt64                 # 8..15  Monotonic 64-bit conn serial (H1/H2/Http3Tunnel)
    var stream_id: UInt64                   # 16..23 0 for H1; H2/H3 stream ID
    var last_rx_ms: UInt64                  # 24..31 Updated in-place on inbound frame (lazy ping)
    var deadline_ms: UInt64                 # 32..39 Pong timeout / stall / close grace deadline
    var pending_bytes: UInt32               # 40..43 Current outbound data queue byte occupancy
    var pending_frames: UInt16              # 44..45 Current outbound data queue frame count
    var in_flight_writes: UInt16            # 46..47 INV-M4: slot cannot retire until == 0
    var state: UInt8                        # 48     Handshake..Retired
    var wire_kind: UInt8                    # 49     H1_UPGRADE | H2_CONNECT | H3_CONNECT
    var writable_armed: UInt8               # 50     0 when IdleParked (zero-spin invariant)
    var overflow_policy: UInt8              # 51     DropOldest | DropNewest | Close1008
    var op_id_index: UInt16                 # 52..53 CardinalityGuard comptime enum index
    var sub_count: UInt16                   # 54..55 Active TopicRegistry subscriptions
    var flags: UInt16                       # 56..57 AwaitingPong|CloseSent|CloseRecv|Deflate|ReadPaused|CtrlPending|Paranoia|Draining
    var subprotocol_idx: UInt16             # 58..59 Negotiated subprotocol index (0xFFFF = none)
    var ring_head: UInt16                   # 60..61
    var ring_tail: UInt16                   # 62..63

    # --- Cache Line 1 (bytes 64..127): Queues, Control Bypass, On-Demand Reassembly ---
    var timer_handle: UInt64                # 64..71  Core-local TimerWheel min-deadline multiplexer handle (pong, write_stall, close_grace, shutdown)
    var outbound_ring: Pointer[SlabRef]     # 72..79  Core-local pooled outbound ring (INV-M1)
    var ctrl_slab: Pointer[HeadroomSlab]    # 80..87  Reserved 1-slot bypass for CLOSE/PONG/PING
    var reassembly_buf: Pointer[UInt8]      # 88..95  null when idle; on-demand BlockPool block
    var reassembly_len: UInt32              # 96..99
    var reassembly_cap: UInt32              # 100..103
    var active_slab_offset: UInt32          # 104..107 Partial-write cursor into head slab
    var h3_pending_credit: UInt32           # 108..111 Coalesced QUIC MAX_DATA/MAX_STREAM_DATA credit
    var ring_cap: UInt16                    # 112..113
    var close_code: UInt16                  # 114..115 Latched RFC 6455 close code
    var ping_nonce: UInt32                  # 116..119 Correlated PING/PONG payload token
    var sub_table: Pointer[SubBackRef]      # 120..127 Pooled back-pointer array for O(1) swap-remove

    # --- Cache Line 2 (bytes 128..191): Incremental WsCodec State & Lazy Rate Limiter ---
    var frame_remaining: UInt64             # 128..135 Remaining bytes in current WS frame
    var msg_bytes_accum: UInt64             # 136..143 Cumulative bytes in current message
    var rate_msg_tokens: UInt32             # 144..147 Fixed-point inbound message token bucket
    var rate_byte_tokens: UInt32            # 148..151 Inbound byte token bucket
    var rate_last_refill_ms: UInt64         # 152..159 Monotonic ms of last lazy refill
    var mask_key_u32: UInt32                # 160..163 Current frame 4-byte masking key
    var codec_phase: UInt8                  # 164      HeaderByte0..Rejected
    var frame_opcode: UInt8                 # 165
    var msg_opcode: UInt8                   # 166      0 if no open fragmented message
    var frame_flags: UInt8                  # 167      FIN | RSV1 | MASK | is_ctrl
    var mask_offset: UInt8                  # 168      0..3 chunk-split offset modulo 4
    var utf8_state: UInt8                   # 169      Incremental RFC 3629 DFA state (0 = ACCEPT)
    var ext_len_bytes_read: UInt8           # 170
    var mask_bytes_read: UInt8              # 171
    var hdr_scratch: Array[UInt8, 8]        # 172..179 Split extended-length / mask assembly
    var deflate_ctx_slot: UInt32            # 180..183 0xFFFF_FFFF when stateless / disabled
    var h3_conn_slot: UInt32                # 184..187 Owning H3 connection slot (H3_CONNECT)
    var handler_state_slot: UInt32          # 188..191 Optional user session slot handle

    # --- Cache Line 3 (bytes 192..255): W3C TraceContext, Principal & Diagnostics ---
    var trace_id_hi: UInt64                 # 192..199 Copied at handshake (sweet-observability T1..T9)
    var trace_id_lo: UInt64                 # 200..207
    var span_id: UInt64                     # 208..215
    var principal_id: UInt64                # 216..223 Compact authenticated identity handle
    var frames_rx: UInt64                   # 224..231
    var frames_tx: UInt64                   # 232..239
    var bytes_rx: UInt64                    # 240..247
    var bytes_tx: UInt64                    # 248..255
```

### 5.3 Fused Single-Pass In-Place SIMD Unmask + RFC 3629 UTF-8 Validator

Flare's `flare/ws/frame.mojo` allocates a heap `List[UInt8]`, copies and unmasks into it, and then performs a second scalar traversal to validate UTF-8 (`2` memory passes + heap allocation). Sweet eliminates both the allocation and the second memory pass:

**Precondition (`INV-M4`, `INV-M5`):** The caller supplies a mutable `Span[UInt8]` pointing into a worker-exclusively-owned receive slab (after kernel read CQE completion for H1, or decrypted plaintext receive slab for H2/H3). Never invoked on shared or read-only buffers.

**Algorithm (Single Memory Read Pass + Register-Resident UTF-8 Validation):**
1. **Key Rotation Across Arbitrary Chunk Splits:** Given `mask_key_u32` and current `mask_offset` (`0..3`), rotate `mask_key_u32` right by `(mask_offset * 8)` bits on little-endian (producing `rot_key = [k[off], k[(off+1)&3], k[(off+2)&3], k[(off+3)&3]]`) and broadcast `rot_key` into a `W`-byte vector (`W = 64` AVX-512, `32` AVX2, `16` NEON).
2. **Main Vector Loop (`pos + W <= buf.length`):**
   - Load `masked_vec = SIMD[DType.uint8, W]` from `buf[pos..pos+W]` (**1 memory read**).
   - Compute `plain_vec = masked_vec ^ key_vec` in-register.
   - Store `plain_vec` back into `buf[pos..pos+W]` (in-place unmask).
   - **If `validate_utf8 == True`:**
     - **1-Instruction ASCII Fast Path (~90%+ of JSON/RPC traffic):** Check `if utf8_state == UTF8_ACCEPT and (plain_vec & 0x80).reduce_or() == 0:` → entire `W`-byte block is valid ASCII UTF-8 (`sweet_ws_simd_ascii_fastpath_total += 1`; continue loop with zero extra work!).
     - **Non-ASCII SIMD Path (Keiser–Lemire Nibble-LUT):** When any MSB=1 byte is present (or `utf8_state != UTF8_ACCEPT`), classify leading/continuation bytes, overlong 2/3/4-byte sequences, UTF-16 surrogates (`U+D800..U+DFFF`), and `> U+10FFFF` directly on `plain_vec` and the 3-byte carry from the preceding vector in YMM/ZMM registers — **zero second RAM read** (`sweet_ws_simd_utf8_slowpath_total += 1`). On error, return `WsCodecError::InvalidUtf8` immediately (`fail-fast CLOSE(1007)`).
3. **Scalar Tail & Reference Oracle (`pos < buf.length` or `simd_enabled == False`):**
   - For the final `< W` bytes (or unconditionally when `simd_unmask_utf8_enabled == False`), unmask each byte `b = buf[pos] ^ rot_key[pos & 3]`, store in place, and advance the compact 2-table Hoehrmann RFC 3629 DFA (`utf8_state = dfa[256 + utf8_state + byte_class[b]]`).
   - Update `mask_offset = (mask_offset + UInt8(buf.length & 3)) & 3`.
4. **End-of-Message Check:** When `FIN == 1` finishes the frame, assert `utf8_state == UTF8_ACCEPT` (catching truncated trailing multi-byte sequences with `CLOSE(1007)`).

```mojo
struct WsMaskUtf8Result:
    var ok: Bool
    var new_mask_offset: UInt8
    var new_utf8_state: UInt8

struct WsFusedScanner:
    @staticmethod
    def unmask_and_validate_in_place(
        mut payload: Span[UInt8],           # Exclusively owned receive slab (INV-M4)
        mask_key_u32: UInt32,
        mask_offset: UInt8,
        utf8_state: UInt8,
        validate_utf8: Bool,
        simd_enabled: Bool,
    ) -> WsMaskUtf8Result:
        # 0 heap allocations, 1 memory read pass.
        # Scalar oracle executes when simd_enabled == False (Principle VIII, G-PARSE).
        ...
```

### 5.4 Pure-Mojo Handshake, CSWSH `Origin` Guard, SHA-1/Base64 & Subprotocol Negotiator

- **CSWSH `Origin` Validator:** Compares the normalized `Origin` header (`scheme://host[:port]`, lowercased scheme/host, explicit default-port normalization) against `.rodata` `WsOriginPolicy.allowed_origins` using exact byte equality. Rejects prefix/suffix tricks (`https://example.com.evil.com`), `Origin: null`, and missing `Origin` (when `require_origin_header == True`) with `403 Forbidden` (RFC 9457) before `WsSlot` acquisition.
- **Pure-Mojo SHA-1 + Base64 (`Sec-WebSocket-Accept`):** Reads the validated 24-byte `Sec-WebSocket-Key` (`StringSpan`), feeds `key || "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"` (fixed 60 bytes + 9-byte FIPS 180-4 padding/bit-length = 2 fixed 64-byte SHA-1 blocks) through a pure-Mojo stack-only FIPS 180-4 SHA-1 compression function, and Base64-encodes the 20-byte digest directly into a 28-byte slice inside the `101` `HeadroomSlab` — **0 heap allocations, fixed 2-block SHA-1 compression**.
- **Subprotocol Negotiation:** Parses `Sec-WebSocket-Protocol` comma-separated tokens using the shared comptime RFC 9110 `tchar` LUT (zero allocations), rejects malformed or duplicate tokens (`400`), and matches the first token present in the route's frozen subprotocol table.

### 5.5 Multi-Wire Adapters & `Http3Tunnel` Connection Serial Guard

```mojo
struct Http3Tunnel:
    var h3_conn_slot: UInt32                # Owning H3 connection slot on this core
    var h3_conn_serial: UInt64              # Monotonic 64-bit serial guard against recycle
    var h3_stream_id: UInt64                # RFC 9220 bidirectional Extended CONNECT stream
    var pending_credit_bytes: UInt32        # Coalesced consumed bytes pending MAX_DATA credit
    var credit_threshold_bytes: UInt32      # Emit MAX_STREAM_DATA + MAX_DATA at >= 50% window

    def verify_live(self, h3_table: Pointer[H3ConnTable]) -> Bool:
        # O(1) serial guard: h3_table[h3_conn_slot].serial == h3_conn_serial
        ...

    def credit_consumed(
        mut self,
        consumed_bytes: UInt32,
        mut h3_table: Pointer[H3ConnTable],
    ) -> None:
        # Called ONLY after WsCodec + handler finish processing bytes.
        # Credits both QUIC MAX_STREAM_DATA(h3_stream_id) and connection MAX_DATA.
        ...
```

- **HTTP/2 `H2WsBridge`:** Identical consumption-driven credit contract — incoming H2 `DATA` payloads do NOT emit `WINDOW_UPDATE` on socket read; `H2WsBridge.credit_consumed(n)` emits stream + coalesced connection `WINDOW_UPDATE(0)` only after `WsCodec` + handler consumption.
- **TLS Integrity Guard (APP-48 Prevention):** The H1 upgrade adapter preserves the connection's `TransportChannel` (`PlainTcp` vs `TlsChannel`/`kTlsChannel`) inside `HotConnMeta`; an upgraded TLS WebSocket connection can never bypass the TLS record layer.

### 5.6 Typed Message Validation (`CanonicalOpIR` L1i-Resident Engine + `Exact Mirror`)

- **Inbound (`InSchema`):** When `WsCodec` emits `WsMessageView(opcode, payload)`:
  - If `InSchema` is raw `Bytes` / `Text`, the handler receives `WsMessageView` zero-copy directly.
  - If `InSchema` is a structured JSON schema (for `TEXT` frames), the shared **L1i-resident (`< 4 KiB`) `.rodata` descriptor validator** (`sweet-validator` Tier-A, or top-K `@hot` Tier-B codec) decodes and validates directly from `payload` into the worker's transient per-dispatch `RequestArena` (reset immediately after synchronous message handling, or compacted into a 256 B `PendingSlot` before parking on async DB/HTTP I/O per Law L6) or stack scratch, with bounded zero-echo error collection (`max_validation_errors = 32`, rendered `{pointer, code, expected}` `<= 4 KiB`, zero raw value echo).
  - Failures produce `Fail(WsValidationError)` routed to the operation's declared mapper (structured error frame or `CLOSE(1003/1007/1008)`).
- **Outbound (`OutSchema`):** Typed outbound replies and broadcasts serialize via `Exact Mirror` directly into a core-local `HeadroomSlab` starting at byte offset `128`, stripping any undeclared or `@secret` fields in the single serialization pass.

### 5.7 Format-Once Shared `HeadroomSlab`, 2-Entry `iovec` + `SEND_ZC`, Shared `TopicRegistry` & Cross-Core Fan-Out

#### Format-Once Multi-Wire `HeadroomSlab` Layout

```text
HeadroomSlab (core-local BlockPool / SlotPool, frozen read-only once broadcast begins):
┌──────────────────────┬──────────┬──────────────────────────────────────────┐
│  Unused Headroom     │ WS Hdr   │  Unmasked Server WS Payload (written 1×) │
│  [0 .. 128-ws_hdr)   │ 2/4/10 B │  [128 .. 128 + payload_len)              │
└──────────────────────┴──────────┴──────────────────────────────────────────┘
                       ▲
                       └─ ws_start = 128 - ws_hdr_len (prepended backwards ONCE)
                       └───────────────── shared_ws_frame_slice ──────────────┘

  • HTTP/1.1 subscribers: send(shared_ws_frame_slice) or IORING_OP_SEND_ZC (>= 4 KiB)
  • HTTP/2 subscribers:   writev (stack hdr ok) / async io_uring SEND_ZC (MUST use slot-pinned WsSlot hdr):
                            iov[0] = slot-pinned 9 B H2 DATA hdr (per-stream ID + chunk len; live until CQE_F_NOTIF)
                            iov[1] = sub-slice of immutable shared_ws_frame_slice
                          (NEVER mutates shared headroom — sweet-http2 Req 6.6!)
  • HTTP/3 subscribers:   2-entry iovec / split-segment QUIC STREAM write:
                            iov[0] = slot-pinned 2..9 B H3 DATA varint hdr (debited from QUIC window)
                            iov[1] = sub-slice of immutable shared_ws_frame_slice
```

- **Zero-Copy Retirement (`INV-M4`):** Each `HeadroomSlab` carries core-local non-atomic `refcount: UInt32` AND `pending_zc_notifs: UInt32`. When `IORING_OP_SEND_ZC` is used (`len >= zc_threshold_bytes`, default `4_096`, runtime kernel-probed), `pending_zc_notifs` increments on SQE submit and decrements ONLY on receipt of the kernel `IORING_CQE_F_NOTIF` notification CQE (never on the initial bytes-sent CQE!). The slab returns to its owning core's pool ONLY when `refcount == 0 AND pending_zc_notifs == 0`.
- **Deflate Broadcast Partitioning:** If a topic mixes plain subscribers and `permessage-deflate` subscribers, the broker encodes at most two shared slabs per core: one uncompressed slab (`RSV1=0`) and one compressed slab (`RSV1=1`, for `server_no_context_takeover` subscribers). Subscribers with stateful context takeover encode individually into their own budgeted connection TX slab.

#### Shared Cache-Dense Intrusive `TopicRegistry` (Shared with `sweet-sse`)

Replaces `docs/history/sweet-api-framework/design.md`'s pointer-chasing `Dict[String, List[Int]]` with contiguous flat packed arrays for hardware-prefetched linear broadcast scans and O(1) swap-remove on unsubscribe/disconnect:

```mojo
struct TopicSubscriber:                     # 16 bytes -> 4 subscribers per 64-byte cache line
    var slot_idx: UInt32                    # ConnSlotId (WsSlot or SseSlot index on this core)
    var gen: UInt32                         # Generational tag verified before delivery
    var kind: UInt8                         # 0 = WS, 1 = SSE
    var flags: UInt8                        # Per-sub flags (e.g., DeflateNoCtx)
    var sub_back_idx: UInt16                # Index inside slot.sub_table for O(1) swap-remove fixup
    var _pad: UInt32

struct TopicEntry:
    var topic_id: UInt32
    var subs: Pointer[TopicSubscriber]      # Contiguous core-local pooled array
    var length: UInt32                      # Active local subscribers
    var capacity: UInt32
```

- **O(1) Subscribe:** Append `TopicSubscriber(slot_idx, gen, kind, flags, back_idx)` at `topic.subs[topic.length]`, record `SubBackRef(topic_id, pos)` in `slot.sub_table[back_idx]`, increment `topic.length`. If `topic.length` transitioned `0 -> 1`, set bit `core_id` in the process-static atomic `core_subscriber_mask[topic_id]` (cold-path atomic bit-set).
- **O(1) Swap-Remove Unsubscribe / Disconnect:** Let `pos = slot.sub_table[back_idx].pos_in_topic` and `last_idx = topic.length - 1`. If `pos != last_idx`, copy `moved = topic.subs[last_idx]` into `topic.subs[pos]` and update `slots[moved.slot_idx].sub_table[moved.sub_back_idx].pos_in_topic = pos`. Decrement `topic.length`. If `topic.length` transitioned `1 -> 0`, clear bit `core_id` in `core_subscriber_mask[topic_id]`.
- **Linear Broadcast Fan-Out:** Iterate `i in 0..topic.length` linearly over `topic.subs` (bounded by `max_broadcast_fanout_per_tick` per reactor tick, resuming via cursor on next tick if giant) — 4 subscribers per cache line, zero pointer chasing, zero allocations!
- **Cross-Core Broadcast (`INV-M3`):** Load `mask = core_subscriber_mask[topic_id]` (`Acquire`). For every remote bit `c != self.core_id` set in `mask`, copy `[opcode, payload_bytes]` ONCE into `spsc_inbox[self.core_id -> c]` (`O(cores)` copies total) and execute the `sleeping`-flag-gated `eventfd` wake (§3.3). Target core `c` wraps the owned bytes into one local `HeadroomSlab` and fans out locally.

### 5.8 RFC 7692 `permessage-deflate` Pure-Mojo Seam (`SW302` Gated)

```mojo
struct WsDeflateResult:
    var status: UInt8                       # OK | ZIP_BOMB_1009 | CORRUPT_1007 | UNSUPPORTED_SW302
    var bytes_written: UInt32

trait WsDeflateCodec:
    def inflate_chunk(
        mut self,
        input: Span[UInt8],
        mut output: Span[UInt8],
        max_decompressed_bytes: UInt64,
        total_decompressed_so_far: UInt64,
        is_final: Bool,
    ) -> WsDeflateResult:
        # Pure-Mojo RFC 1951 INFLATE. Checks max_decompressed_bytes BEFORE writing
        # each output block; returns ZIP_BOMB_1009 immediately on cap breach.
        ...
```

While the pure-Mojo RFC 1951 codec is held under S1, `WsDeflateMode.REQUIRED` rejects at `AppPlan.freeze()` with `SW302 unsupported_capability`; `WsDeflateMode.DISABLED` / `OPTIONAL` declines the extension cleanly.

### 5.9 `TimerWheel` Lazy-Rearmed Ping/Pong & Token-Bucket Rate Limiter

- **Lazy Ping/Pong on `sweet-scheduler` `TimerWheel`:**
  - Every valid inbound frame executes `slot.last_rx_ms = core.now_coarse_ms` (`1` store, `0` timer wheel operations).
  - When the wheel entry fires (verified against `(slot_idx, gen)`):
    - If `awaiting_pong == False`: if `now - last_rx_ms < ping_interval_ms`, re-insert for `ping_interval_ms - (now - last_rx_ms)`; else transmit `PING` (with `ping_nonce += 1`), set `awaiting_pong = True`, re-insert for `pong_timeout_ms`.
    - If `awaiting_pong == True`: terminate connection (`1006`), emit `sweet_ws_disconnects_total{reason="pong_timeout"}`.
- **Lazy Token-Bucket Inbound Rate Limiter:**
  - On each inbound frame, compute `elapsed_ms = core.now_coarse_ms - slot.rate_last_refill_ms`, lazily refill `rate_msg_tokens` (capped at `max_messages_per_sec` burst) and `rate_byte_tokens` (capped at `max_bytes_per_sec` burst), and debit `1` message + `frame_bytes`. Zero extra timers; breach emits `CLOSE(1008)` via `ctrl_slab` and increments `sweet_ws_rate_limited_total`.

### 5.10 WebSocket Client (`WsClient`) & Mandatory OS CSPRNG `MaskSource`

```mojo
trait MaskSource:
    def next_mask_u32(mut self) -> Outcome[UInt32, PlatformError]:
        # Production impl: sweet.platform.getrandom (4 CSPRNG bytes, RFC 6455 §5.3).
        # Never zero-key or predictable PRNG in production.
        ...
```

- **ALPN Auto-Dispatch:** `WsClient.connect(url, config)` inspects negotiated ALPN (`h3` → RFC 9220 `Http3Tunnel`; `h2` + peer `SETTINGS_ENABLE_CONNECT_PROTOCOL==1` → RFC 8441 `H2WsBridge`; else `http/1.1` → RFC 6455 Upgrade). Rejects silent `wss://` → `ws://` downgrade and fails with `SW302` if a caller explicitly forces `h3` while `sweet-http3` is held.
- **Role-Symmetric `WsCodec`:** Runs the exact same sans-I/O `WsCodec` in `Client` role (`MASK == 0` required on all server frames, else `CLOSE(1002)`; `max_frame_bytes`/`max_message_bytes` checked pre-buffer; UTF-8 validated on `TEXT`/`CLOSE`).

---

## 6. Memory Ownership & Lifetime Table (`INV-M1..M8`)

| Object | Owner (Core) | Tier | Freed / Retired When | Error / Cancel Path |
|---|---|---|---|---|
| `.rodata` 101/200 prefixes, `PING`, `CLOSE(1001/1002/1007/1008/1009)`, `503` slabs, `SchemaTable` | Process | Process-static (`.rodata`) | Never | n/a |
| `core_subscriber_mask` presence array | Process | Process-static atomic array | Process exit (fixed `max_topics`) | Never holds pointers (`INV-M3`) |
| `RequestArena` (handshake phase) | Reactor runner (owning core) | Request tier (64 KiB block) | Immediately upon `101`/`200` commit (`INV-M2`, `INV-M7`) | Identical reset path on pre-commit rejection |
| `WsSlot` (256 B) | Worker core (`SlotPool[WsSlot]`) | Per-core pooled | After close AND `in_flight_writes == 0` (`INV-M1`, `INV-M4`) | Identical `retire_slot(reason)`; `gen += 1` |
| Inbound receive slab | Worker receive pool / pbuf ring | Per-core pooled | Returned after `WsCodec` + synchronous handler views expire (`INV-M4`, `INV-M5`) | Returned identically on frame reject / close |
| `reassembly_buf` (on-demand) | `WsSlot` (owning core) | Per-core `BlockPool` | Returned immediately after message dispatch (`0 B` when idle) | Returned identically on `1009`/`1007`/`1002`/cancel/close |
| `outbound_ring` & `sub_table` | `WsSlot` (owning core) | Per-core pooled | With `WsSlot` retirement | Unsent `SlabRef`s decremented; O(1) swap-remove from topics |
| `HeadroomSlab` (128 B headroom + WS frame) | Owning core's TX pool | Per-core pooled | `refcount == 0` AND `pending_zc_notifs == 0` (`INV-M4`) | Same refcount drop on `DropOldest`/`Close1008`/cancel |
| Cross-core broadcast payload | Target core's SPSC inbox | Target-core owned (`INV-M3`) | Consumed into target-local `HeadroomSlab` | Discarded on target teardown; zero sender pointers |
| `TopicRegistry` packed subscriber arrays | Core broker (shared w/ `sweet-sse`) | Per-core bounded pool | Core teardown (O(1) swap-remove compaction) | Bounded by `max_topics_per_core`, `max_subscriptions_per_slot` |
| Optional `DeflateCtx` LZ77 window | `WsSlot` (owning core) | Per-core `SlotPool` (if context takeover enabled) | `WsSlot` retirement | Returned identically on `1009` zip-bomb or close |

### Worker Memory Budget Formula (`INV-M8`)

Per-worker WebSocket reservation accounted in `sweet-memory`'s disjoint ledger (`live + promised + retiring <= usable`):

```text
ws_worker_bytes =
    max_ws_connections_per_core * (
        256                                             # WsSlot (4 cache lines)
      + max_pending_frames * size_of[SlabRef]           # Outbound ring descriptors (16 B each)
      + max_subscriptions_per_slot * size_of[SubBackRef]# Back-pointer table (8 B each, or lazy pooled)
    )
  + ws_tx_slab_pool_blocks * 65_536                     # Shared HeadroomSlabs
  + ws_reassembly_pool_blocks * 65_536                  # Shared on-demand fragment pool
  + topic_registry_fixed_bytes                          # Shared with sweet-sse (counted once!)
  + (num_cores - 1) * ws_spsc_inbox_bytes               # Cross-core owned copy rings
  + optional_deflate_ctx_slots * deflate_window_bytes   # 0 when no_context_takeover (default)
```

**Concrete example (100,000 idle WebSocket connections across 8 cores = 12,500/core, `max_pending_frames = 64`, `SlabRef = 16 B`, lazy-pooled `sub_table`, `no_context_takeover`):**
- `WsSlot`s: `12,500 × 256 B = 3.2 MiB/core` (**`25.6 MiB`** across 8 cores) `[design]`.
- Outbound ring descriptors: `12,500 × 1,024 B = 12.8 MiB/core` (**`102.4 MiB`** across 8 cores) `[design]`.
- Idle reassembly buffers: **`0 B`** (`reassembly_buf == null`) `[design]`.
- Total per-connection idle footprint across 100k connections: **`~128 MiB`** — vs **`6,400 MiB`** if 64 KiB `RequestArena`s were pinned!

---

## 7. Allocation & Zero-Copy Strategy

1. **Zero-Alloc Single-Frame Receive:** Single-frame messages fitting in one receive slab run header check → in-place SIMD unmask + UTF-8 → L1i-resident `SchemaNode` decode → handler dispatch with **0 heap allocations** and **0 payload copies** (`1` memory read pass).
2. **Format-Once Multi-Wire Broadcast:** One unmasked server WS frame per core in a `HeadroomSlab` serves H1 directly and H2/H3 via immutable 2-entry `iovec` + `IORING_OP_SEND_ZC` (`>= 4 KiB`), with zero mutation of shared headroom and zero payload copies.
3. **On-Demand Reassembly Only:** Multi-frame or cross-slab messages borrow blocks from `BlockPool` only after passing pre-buffer `max_message_bytes` and `INV-M8` checks, and return them immediately after dispatch.
4. **Pre-Baked `.rodata` Control & Error Slabs:** `CLOSE(1001)`, `CLOSE(1002)`, `CLOSE(1007)`, `CLOSE(1008)`, `CLOSE(1009)`, static `PING`, and `503 Service Unavailable` live in `.rodata` (`0` formatting, `0` allocations).

---

## 8. Component Interactions

| Component | Interaction Contract with `sweet-websocket` |
|---|---|
| **`CanonicalOpIR`** | Lowers `TransportKind::Duplex[InSchema, OutSchema]` into frozen routes, Phase-1 `FromRequestParts`, L1i-resident `SchemaNode` validators, `Exact Mirror` serializers, `Outcome[A, E]` error mappers, and `semantic-graph.v1.json`. |
| **HTTP/1.1** | Performs RFC 6455 Upgrade (`101`), pure-Mojo SHA-1/Base64 `Sec-WebSocket-Accept`, immediate trailing-byte handoff, TLS context preservation (APP-48), and direct `HeadroomSlab` send / `SEND_ZC`. |
| **`sweet-http2` (RFC 8441)** | Advertises `SETTINGS_ENABLE_CONNECT_PROTOCOL=1`, validates Extended CONNECT (`:status=200`), bridges `DATA` ↔ `WsCodec`, credits `WINDOW_UPDATE` post-consumption, and emits immutable 2-entry `iovec` broadcast frames. |
| **`sweet-http3` (RFC 9220)** | Advertises `SETTINGS_ENABLE_CONNECT_PROTOCOL=1` (crypto-ready only; else `SW302`), binds `Http3Tunnel` with 64-bit `conn_serial` guard, credits QUIC `MAX_STREAM_DATA`/`MAX_DATA` post-consumption, and emits 2-entry `iovec` broadcast frames. |
| **Reactor (`epoll` / `io_uring`)** | Enforces zero-spin `EPOLLOUT` disarm, generational `Waker`, `sleeping`-flag-gated `eventfd`, `IORING_OP_SEND_ZC` + `CQE_F_NOTIF` retirement (`INV-M4`), and `getrandom` via `sweet.platform`. |
| **`sweet-scheduler`** | Hosts core-local `TimerWheel` (1 ms, 2048 slots) for lazy-rearmed ping intervals, pong deadlines, write-stall deadlines, and close-handshake grace timers. |
| **`sweet-memory`** | Owns `SlotPool[WsSlot]`, `BlockPool`, `RequestArena` immediate reset at upgrade commit, and the `INV-M8` worker budget ledger. |
| **`sweet-sse`** | Shares the flat packed-array `TopicRegistry` (O(1) swap-remove), `HeadroomSlab` format-once contract, and `sleeping`-flag-gated `eventfd` cross-core wake protocol. |
| **`sweet-validator`** | Supplies L1i-resident `< 4 KiB` `.rodata` `SchemaNode` validation tables, `Exact Mirror` masks, and bounded validation errors (`<= 32`, no `> 4 KiB` echo). |
| **`sweet-lifecycle`** | Drives 3-phase shutdown: `503` on new upgrades (Phase 1), broadcast halt (Phase 2), `CLOSE(1001 Going Away)` via `ctrl_slab` + `ws_shutdown_grace_ms` (default `5_000 ms`) + force-close stragglers (Phase 3). |
| **`sweet-observability`** | Records core-private `CoreMetrics` cells with `CardinalityGuard` labels and carries `trace_id`/`span_id` in `WsSlot` (`INV-L1..L6`, `T1..T9`). |

---

## 9. Observability Contract

All metrics record via core-private plain `UInt64` adds (`0` allocs, `0` atomics, `0` locks) merged at `/metrics` scrape (`sweet-observability` M1–M10):

- **Gauges:** `sweet_ws_connections_active{wire}`, `sweet_ws_subscriptions_active`, `sweet_ws_pending_bytes_total`, `sweet_ws_reassembly_bytes_active`.
- **Counters:** `sweet_ws_handshakes_total{wire,outcome}`, `sweet_ws_handshake_rejected_total{reject_reason}`, `sweet_ws_frames_rx_total{wire,opcode}`, `sweet_ws_frames_tx_total{wire,opcode}`, `sweet_ws_bytes_rx_total{wire}`, `sweet_ws_bytes_tx_total{wire}`, `sweet_ws_frames_dropped_total{policy}`, `sweet_ws_rate_limited_total{kind}`, `sweet_ws_disconnects_total{reason}`, `sweet_ws_pings_sent_total`, `sweet_ws_pongs_received_total`, `sweet_ws_broadcasts_total`, `sweet_ws_broadcast_deliveries_total`, `sweet_ws_cross_core_dropped_total`, `sweet_ws_eventfd_wakes_total`, `sweet_ws_send_zc_total`, `sweet_ws_simd_ascii_fastpath_total`, `sweet_ws_simd_utf8_slowpath_total`, `sweet_ws_zip_bomb_rejected_total`, `sweet_ws_rejected_capacity_total`, `sweet_ws_shutdown_forced_total`.
- **CardinalityGuard Allowlists:** `wire ∈ {h1, h2, h3}`, `policy ∈ {drop_oldest, drop_newest, close_1008}`, `opcode ∈ {text, binary, close, ping, pong, continuation}`, `kind ∈ {messages, bytes}`, `outcome ∈ {accepted, rejected}`, plus fixed finite `reason` and `reject_reason` enums (never raw URLs, raw origins, or topic names as Prometheus labels).

---

## 10. Invariants & Correctness Properties

Every invariant carries a stable ID, owner, actionable failure code, verification check, and falsifying example (Constitution Principle XIV). **Note:** These are testable design and future verification obligations; no TLA+ or Lean proofs are asserted or invented in this package.

| ID | Owner | Invariant Statement | Actionable Failure | Verification Check | Falsifying Example |
|---|---|---|---|---|---|
| **INV-WS-1** | `WsCodec` | Declared `payload_length > max_frame_bytes` or cumulative `> max_message_bytes` MUST reject with `CLOSE(1009)` BEFORE buffering/allocating; `MSB==1` or non-minimal length MUST reject with `CLOSE(1002)`. | `WS001`: Post-hoc allocation allows single-header OOM attack. | Header-only adversarial test + allocation counter asserting `0` bytes allocated on 10-byte `2^62` header. | Codec allocates a buffer of `payload_length` before checking `max_frame_bytes`. |
| **INV-WS-2** | `WsCodec` | Non-zero `RSV2`/`RSV3`, unnegotiated `RSV1`, reserved opcodes `0x3..0x7`/`0xB..0xF`, fragmented control, control `> 125 B`, unmasked client frame (server), masked server frame (client), or illegal `CLOSE` code/1-byte payload MUST fail with `CLOSE(1002)`. | `WS002`: RFC 6455 framing smuggling or protocol desync. | Autobahn conformance suite + property fuzz across all 256 header byte-0/byte-1 combinations. | Server accepts `MASK=0` client frame or `CLOSE(1005)` on wire. |
| **INV-WS-3** | `WsFusedScanner` | Fused in-place SIMD unmask + RFC 3629 UTF-8 MUST match the scalar reference byte-for-byte on output, error offset (`1007`), and cross-chunk/cross-frame split state with `0` heap allocations. | `WS003`: SIMD divergence, bad key rotation, or missed invalid UTF-8. | ≥ 10M differential fuzz inputs (1-byte to 64 KiB splits, split 4-byte code points, surrogates, overlongs) + `G-PARSE`. | 4-byte emoji split across `TEXT` + `CONTINUATION` fails or invalid `ED A0 80` surrogate passes. |
| **INV-WS-4** | Handshake / Origin | CSWSH `Origin` allowlist MUST execute in Phase 1 using exact normalized equality (fail-closed in prod) before upgrade commit; TLS upgrades MUST remain on the TLS transport (APP-48). | `WS004`: Cross-Site WebSocket Hijacking or cleartext leak on TLS. | Security matrix test (`Origin: https://ok.evil.com`, `Origin: null`, missing `Origin`, TLS upgrade sniff). | Server checks `origin.starts_with(allowed)` or writes plaintext `101` to raw TLS fd. |
| **INV-WS-5** | Request Runner | `RequestArena` (64 KiB) MUST reset immediately upon `101`/`200` upgrade commit; idle `WsSlot` holds `<= 256 B` and `reassembly_buf == null`. | `WS005`: Pinned 64 KiB arena leaks per idle WebSocket connection. | Epoch/offset assertion before first WS frame + 100k-connection RSS audit. | Handler stores `StringSpan` from `RequestArena` inside `WsSlot`. |
| **INV-WS-6** | `WsSlot` / Reactor | Idle-parked `WsSlot` MUST disarm writable interest (`writable_armed == 0`); `WsSlot` and `HeadroomSlab` MUST NOT retire while `in_flight_writes > 0` or `pending_zc_notifs > 0` (`INV-M4`). | `WS006`: `EPOLLOUT` CPU spin or `SEND_ZC` use-after-free wire corruption. | `strace`/`epoll` idle event-count check + fault injection reusing slab before `CQE_F_NOTIF`. | Slab reused on `SEND_ZC` bytes-sent CQE before `IORING_CQE_F_NOTIF` arrives. |
| **INV-WS-7** | `WsBroker` / H2 / H3 | Shared broadcast `HeadroomSlab` MUST NEVER be mutated by H2/H3 per-stream framing; cross-core fan-out MUST transfer owned copies (`INV-M3`) and gate `eventfd` writes on `target.core_sleeping == 1`. | `WS007`: Cross-stream header corruption, cross-core pointer violation, or `eventfd` syscall storm. | Mixed H1+H2+H3 concurrent broadcast test + `R2 E6` address-range audit + `eventfd` syscall counter. | H2 writer overwrites shared headroom with its `stream_id` while H1/H3 still read slab. |
| **INV-WS-8** | `TopicRegistry` | Subscribe, O(1) swap-remove unsubscribe, and disconnect cleanup MUST preserve back-pointer bijection (`slots[s].sub_table[b].pos_in_topic == pos`) with zero hot-path `Dict` allocations. | `WS008`: Dangling subscriber index or corrupt swap-remove on disconnect. | Randomized subscribe/unsubscribe/disconnect property test verifying full bijection after every op. | Swap-remove moves last subscriber without updating moved slot's `pos_in_topic`. |
| **INV-WS-9** | `Http3Tunnel` / H2 | `Http3Tunnel` MUST reject stale operations whose `conn_serial` mismatches the live H3 slot, and MUST credit QUIC `MAX_DATA`/`MAX_STREAM_DATA` (and H2 `WINDOW_UPDATE`) ONLY after WS consumption. | `WS009`: Cross-connection tunnel corruption or premature window credit causing OOM. | Stale-serial fault injection + stalled WS consumer test verifying QUIC window stops advancing. | H3 adapter credits `MAX_DATA` on UDP receipt while WS handler is backpressured. |
| **INV-WS-10** | `WsSlot` / Broker | Outbound queue MUST enforce `pending_frames <= max_pending_frames` and `pending_bytes <= max_pending_bytes` via `WsOverflowPolicy`, while reserved `ctrl_slab` still delivers `CLOSE(1008)`/`CLOSE(1001)`. | `WS010`: Slow consumer causes OOM or fails to receive `CLOSE(1008)`/`CLOSE(1001)`. | Stalled-reader property test with 64/64 queued frames verifying `CLOSE(1008)` delivery and flat RSS. | `CLOSE(1008)` dropped because data ring is full. |
| **INV-WS-11** | `TimerWheel` / Limiter | Lazy ping re-arm MUST perform `0` wheel mutations on active inbound frames; inbound rate limiter MUST enforce `max_messages_per_sec`/`max_bytes_per_sec` via `CLOSE(1008)`. | `WS011`: Wheel churn on high message rate or unbounded inbound flood. | Simulated-clock test verifying `0` wheel ops during burst + flood test triggering `CLOSE(1008)`. | Every incoming WS frame calls `stop_timer` + `add_timer` on the wheel. |
| **INV-WS-12** | `WsClient` | Production `WsClient` MUST obtain a fresh 4-byte OS CSPRNG mask per frame (`getrandom`), MUST reject masked server frames (`1002`), and MUST NEVER silently downgrade `wss://` to `ws://`. | `WS012`: RFC 6455 §10.3 cache-poisoning vulnerability or silent downgrade. | Entropy-audit test rejecting static/zero keys + negative server-masked frame test. | Client sends `mask_key = 0x00000000` for speed in production. |
| **INV-WS-13** | `WsDeflateCodec` | Pure-Mojo `permessage-deflate` MUST abort incrementally at `max_decompressed_bytes` (default `16 MiB`) with `CLOSE(1009)` and MUST report `SW302` whenever required while unavailable (zero foreign `zlib`). | `WS013`: Zip-bomb OOM or N1 dependency violation. | 10 KiB→1 GiB deflate zip-bomb fixture + N1 link/source audit + `SW302` startup test. | Inflate expands full message before checking `max_decompressed_bytes`. |
| **INV-WS-14** | `sweet-lifecycle` | Shutdown Phase 3 MUST enqueue `CLOSE(1001)` via `ctrl_slab` on all live `WsSlot`s, flush within `ws_shutdown_grace_ms`, force-close wedged peers, and retire slabs cleanly (`INV-M4`). | `WS014`: Wedged WebSocket peer hangs rolling deployment past `drain` budget. | Shutdown fault-injection test with wedged H1/H2/H3 peers + idempotent double-shutdown test. | Shutdown waits indefinitely for unresponsive peer to echo `CLOSE(1001)`. |

**Correctness Properties (`P-WS-1..14`):** Each property `P-WS-k` directly verifies `INV-WS-k` through deterministic property tests, Autobahn-class conformance vectors, differential fuzzing, and fault-injection harnesses (Constitution Principle XI).

---

## 11. Tier-0 vs Tier-1 Performance Targets & Measurement Method

All measurements obey **Constitution Principle IV**: open-loop load generation (or calibrated-peak five 30 s rounds at 90% peak), ≥ 10^5 timed operations per point, median + variance (stdev %) + p50 through p99.999, **≤ 3% stdev publication gate**, allocation-counting CI gate, and realistic mixed payloads (no hello-world-only decisions). Comparative runs against Flare MUST pin the exact Flare revision and execute on the same host, kernel, NIC, and payload mix (no pre-claimed measured wins).

| Benchmark | Workload | Tier-0 Baseline Target | Tier-1 Hardware Target | Measurement Method |
|---|---|---|---|---|
| **B-WS-1 (Fused Unmask + UTF-8)** | 64 B, 1 KiB, 64 KiB masked `TEXT` frames (90% ASCII JSON, 10% multi-byte UTF-8) | `0` heap allocs; scalar `~1.5–3 GiB/s` `[est.]` | `0` heap allocs; ≥ 2.5× scalar, `> 10 GiB/s` (SIMD-32/64, gated by `G-PARSE`) `[est.]` | Allocation harness + ≥ 10^6 timed frames, p50–p99.999, ≤ 3% stdev |
| **B-WS-2 (100k Idle Scale)** | 100,000 open WS connections across 8 cores, 30 s lazy ping/pong | `< 1%` steady-state CPU; RSS within `INV-M8` (`~128 MiB` slots+rings) `[design target]` | `< 0.5%` CPU (`io_uring` `DEFER_TASKRUN`) `[design target]` | `pidstat` / `perf stat`, `/proc/pid/smaps_rollup`, 5 × 60 s windows, ≤ 3% stdev |
| **B-WS-3 (Multi-Wire Broadcast Fan-Out)** | 1 topic → 10,000 subscribers (mixed H1+H2+H3), 1,000 msg/s (256 B & 8 KiB) | `O(1)` encode/core, `O(C)` SPSC copies; two-point RSS growth `<= 1.02` `[design target]` | Same + `IORING_OP_SEND_ZC` (`>= 4 KiB`) lowers kernel copy CPU; ~0 cross-core `eventfd` syscalls `[design target]` | Open-loop publisher + two-point RSS (t = 5 min vs t = 25 min) + `perf`/`strace` syscall count, ≤ 3% stdev |
| **B-WS-4 (Slow-Consumer & Flood Isolation)** | 9,900 healthy + 100 stalled / rate-flooding peers (`Close1008` & `DropOldest`) | Healthy p99.9 delta `<= 5%`; stalled occupancy `<= max_pending_bytes` `[design target]` | Same `[design target]` | Fault-injected stalled & flooding clients + per-subscriber delivery histogram |
| **B-WS-5 (Typed Duplex Echo)** | Mixed JSON RPC + Phase-1 auth + `InSchema` validate + `OutSchema` `Exact Mirror` over H1/H2/H3 | `0` heap allocs/msg; H2 p99 ≤ 1.20× H1 `[design target]` | `0` heap allocs/msg; H2 p99 ≤ 1.15× H1 `[design target]` | Open-loop calibrated-peak 5 × 30 s rounds, p50–p99.999, ≤ 3% stdev |
| **B-WS-6 (Pinned Flare A/B Gate)** | Identical 1 KiB masked JSON echo + 1,000-sub broadcast on same host | Published only when stdev `<= 3%` against pinned Flare commit `[design gate]` | Demonstrate repeatable allocation & throughput win before claiming "beats Flare" `[design gate]` | Calibrated-peak same-host A/B with response-byte integrity check |

---

## 12. Agentic Experience (AX) Surface (Principle XIV)

- **Single-Source Graph Emission:** `AppPlan.freeze()` projects every `TransportKind::Duplex[InSchema, OutSchema]` into `semantic-graph.v1.json` with `op_id`, `source_span`, `in_schema_id`, `out_schema_id`, `origin_policy`, `subprotocols`, `max_frame_bytes`, `max_message_bytes`, `max_pending_frames`, `max_pending_bytes`, `overflow_policy`, `rate_limits`, `deflate_mode`, capability readiness (`ready | held | unsupported` with `SW302` explanation), and auto-derived `INV-WS-1..14` obligations.
- **Zero-Runtime-Cost Documentation:** Editing WebSocket descriptions/examples changes `doc_digest` only; `.text.sweet.hot` and `.rodata` tables remain byte-identical.
- **Offline Inertness & Diagnostics:** `sweet inspect <op_id> --json`, `sweet check --json`, `sweet diff`, and `sweet impact` operate purely on frozen metadata (no sockets, no timers, no live broker) and flag unmapped `Fail(E)` tags (`SW201`), forbidden foreign deps (`SW301`), missing capabilities (`SW302`), and unsafe production `Origin: *` wildcards.
- **AX Evaluation Protocol:** Public contract changes are measured for representative correctness, context consumed, commands, edits, diagnosis time, and verification time under [agent-evaluations.md](../sweet-agent-experience/agent-evaluations.md); unmeasured claims remain labeled `[est.]` or `[design]`.

---

## 13. S1 Stability Hold & Release Gate

Under Constitution Principle I and [S1](../sweet-api-framework/mojo-stability.md):

1. All Mojo implementation, spikes, and promotion remain **held** until every required language and stdlib API (`Pointer`, `Span`, `StringSpan`, `Array`, `SIMD`, `alloc(Layout[...])`, atomics, trait/comptime primitives, and `sweet.platform` OS bindings) carries a verified upstream `@stable` marker inventory on a reviewed pin (`python3 verification/tooling/stability.py`).
2. `permessage-deflate` additionally requires a pure-Mojo RFC 1951 DEFLATE/INFLATE gate (N1 audit + zip-bomb corpus + RFC 7692 conformance); until cleared, `WsDeflateMode.REQUIRED` returns `SW302`.
3. WS-over-H3 (RFC 9220) additionally requires `sweet-http3`'s crypto and S1 release gates; until cleared, forcing H3 WebSocket returns `SW302`.
4. Release promotion requires passing: Autobahn-class RFC 6455/8441/9220 conformance, ≥ 10M differential fuzz inputs (`G-PARSE` SIMD vs scalar), allocation-counting CI gate (`0` heap allocs), `R2 E6` cross-core audit, N1 source/build/package/runtime audit, and variance-gated (`<= 3%` stdev) `B-WS-1..B-WS-6` benchmarks.

---

## 14. Non-Goals

1. **Foreign WebSocket or compression dependencies (`uWebSockets`, `zlib`, `libdeflate`, OpenSSL, `rustls`):** Permanently excluded under N1.
2. **Unidirectional server event streams:** Owned by `sweet-sse`.
3. **WebTransport / HTTP/3 Datagrams:** Separate future specification.
4. **Socket.IO / GraphQL-WS protocol layers inside core:** Optional external subprotocol adapters over `Duplex`.
5. **Distributed multi-node broker (Redis/NATS) inside core V1:** External opt-in adapter decoupled from core framing.
6. **Mojo implementation code, tests, or TLA+/Lean proofs in this spec:** Held under S1; no proofs are invented here.

---

## 15. Evidence & Traceability

- **Internal specifications:** [sweet-websocket/requirements.md](requirements.md); [Constitution](../../../sweet/.specify/memory/constitution.md); [philosophy.md](../sweet-api-framework/philosophy.md) (Laws L1–L12); [operation-ir.md](../sweet-api-framework/operation-ir.md) (§3–§8); [execution-model.md](../sweet-api-framework/execution-model.md); [sweet-memory/design.md](../sweet-memory/design.md) (`INV-M1..M8`); [sweet-sse/design.md](../sweet-sse/design.md) (shared `TopicRegistry`, `HeadroomSlab`, `sleeping`-flag-gated `eventfd`); [sweet-http2/design.md](../sweet-http2/design.md) (RFC 8441 & immutable 2-entry `iovec`); [sweet-http3/design.md](../sweet-http3/design.md) (RFC 9220 & `SW302` crypto gate); [sweet-scheduler/design.md](../sweet-scheduler/design.md) (`TimerWheel`); [sweet-lifecycle/design.md](../sweet-lifecycle/design.md) (3-budget shutdown); [sweet-observability/design.md](../sweet-observability/design.md) (`CoreMetrics`, `CardinalityGuard`, `INV-LOG-1..10`, `T1..T9`); [mojo-stability.md](../sweet-api-framework/mojo-stability.md) (S1); [native-migration.md](../sweet-api-framework/native-migration.md) (N1).
- **Research corpus:** `docs/research/01-mojo-toolchain-verification.md`; `docs/research/02-memory-architecture.md`; `docs/research/04-http-transport.md` (Amendment S5 Phase 3 WS/SSE shutdown & uWS CVE-2021-45945); `docs/research/05-observability.md`; `docs/research/06-runtime-services.md`; `docs/research/07-flare-foundation-evaluation.md` (DR-02 Flare study, `flare/ws/` 6,253-line audit, APP-48 TLS cleartext defect); `docs/research/08b-platformatic-perf-engineering.md` (3% stdev & two-point memory growth gates).
- **Superseded historical artifact:** [archived design](../../../docs/history/sweet-api-framework/design.md) Component 13 (lines 809–1009).
- **External primary sources:** RFC 6455; RFC 8441; RFC 9220; RFC 7692; RFC 1951; RFC 3629; FIPS 180-4 (SHA-1); RFC 9110 / RFC 9112 / RFC 9113 / RFC 9114 / RFC 9457; Keiser & Lemire ("Validating UTF-8 in Less Than One Instruction Per Byte", *SPE* 2021); Linux `io_uring_prep_send_zc(3)` / `IORING_CQE_F_NOTIF` & `getrandom(2)`; Elysia v2 (`2.0.0-rc.4`) `.ws()` ergonomics & Elysia 1.4.31 hardening.
