# Design Document: Sweet Server-Sent Events (`sweet-sse`)

[Architectural review](requirements.md#architectural-review)

**Status:** Normative architecture specification (Draft pending owner review) · **Toolchain:** Mojo `>=1.3.0,<1.4.0` ([S1](../sweet-api-framework/mojo-stability.md) holds Mojo implementation; [N1](../sweet-api-framework/native-migration.md) requires pure-Mojo runtime and libraries).
**Authority:** Realizes [sweet-sse/requirements.md](requirements.md) under [Sweet Constitution](../../../sweet/.specify/memory/constitution.md), [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md), [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Execution Model](../sweet-api-framework/execution-model.md), and [Sweet Memory](../sweet-memory/design.md).
**Supersession:** Replaces Component 14 in [archived design](../../../docs/history/sweet-api-framework/design.md) (lines 1010–1200).

---

## 1. Overview

### 1.1 Purpose and Scope

`sweet-sse` implements Sweet's Server-Sent Events (WHATWG HTML §9.2) server streaming engine, topic broadcast broker, and client-side incremental parser across **HTTP/1.1**, **HTTP/2**, and **HTTP/3**.

The design solves four concrete failure modes common to naive SSE implementations (including both the historical Sweet 0.26 sketch and Flare's documented `flare/http/sse.mojo` limitations):

1. **Solving Flare's `EPOLLOUT` Idle-Spin Ceiling:** Flare's SSE path (`flare/http/sse.mojo` lines 169–185) keeps level-triggered `EPOLLOUT` armed on open idle SSE channels, causing the reactor to spin continuously at 100% CPU when connections are idle. Sweet disarms writable interest the instant the outbound ring drains empty, parks the `SseSlot` on the core-local `sweet-scheduler` `TimerWheel` with **lazy re-arm**, and wakes solely on peer events, keep-alive expiry, or generational `Waker(slot_idx, gen)`.
2. **Eliminating Per-Event Heap Churn:** Flare's `format_sse_event` performs 5–10 heap allocations per event. Sweet performs a single-pass SIMD-32/64 scan for `0x0D`/`0x0A` (with scalar reference fallback per Principle VIII) and copies clean single-line `data` payloads via **one `memcpy`** directly into a 128-byte headroomed write slab (`0` heap allocations).
3. **Eliminating Request-Arena Pinning:** Holding a 64 KiB `RequestArena` across a long-lived SSE connection would consume 6.4 GiB for 100k connections. Sweet detaches and resets `RequestArena` immediately at handshake commit, retaining only a **256-byte `SseSlot`** (`25.6 MiB` for 100k slots).
4. **Eliminating Per-Subscriber Broadcast Re-Formatting:** `SseBroker` formats each broadcast event **once per core** into a refcounted core-local `HeadroomSlab`, prepending H1 chunked / H2 `DATA` / H3 `DATA` framing backwards into the 128-byte headroom (or via `writev`/`SEND_ZC`), and performs at most `O(cores)` SPSC copies across cores (`INV-M3`).

### 1.2 Key Design Principles

1. **Wire-agnostic handler, wire-exact framing:** One `OperationSpec` (`TransportKind::ServerStream[EventSchema]`) drives H1 chunked, H2 `DATA`, and H3 `DATA` streams; hop-by-hop headers are stripped on H2/H3.
2. **Zero-spin idle parking:** Disarm `EPOLLOUT` on empty ring drain; lazy-rearm `TimerWheel` keep-alives; generational `Waker` wakeup.
3. **Single-pass SIMD with scalar oracle:** Scalar encoder/parser is the normative reference and fallback; SIMD-32/64 newline detection promotes only after passing `G-PARSE`.
4. **Detached arena & bounded ledger:** `RequestArena` resets at handshake commit; every `SseSlot`, ring, slab, and `ReplayRing` byte is accounted in `live + promised + retiring <= usable` (`INV-M1..M8`).
5. **Adversarial safety by construction:** Lone-`\r` splitting, `CR`/`LF`/`NUL` stripping, `Exact Mirror` JSON projection, and hard pre-allocation parser caps.

### 1.3 Target Performance Characteristics

| Metric | Tier-0 Baseline | Tier-1 Hardware Fast Path | Basis / Label |
|---|---|---|---|
| Idle CPU at 100,000 SSE connections | `< 1%` between 15 s keep-alive ticks | `< 0.5%` (with `io_uring` `DEFER_TASKRUN`) | `[design target]` (zero-spin disarm) |
| Per-connection steady-state metadata | `256 B` (`SseSlot`) + ring header | `256 B` (`SseSlot`) + ring header | `[design]` (vs 64 KiB pinned arena) |
| Heap allocations per SSE event (steady state) | `0` | `0` | `[design target]` (`INV-M6`) |
| Single-line event format latency (64 B – 4 KiB) | `~150–400 ns` (scalar scan + `memcpy`) | `~40–120 ns` (SIMD-32/64 scan + `memcpy`) | `[est.]` (gated by `G-PARSE`) |
| Broadcast format cost for `K` subscribers on `C` cores | `O(1)` format/core, `O(C)` SPSC copies | `O(1)` format/core + `SEND_ZC` (≥ 4 KiB) | `[design]` |
| Client parser throughput (LLM token stream) | `> 1.5 GiB/s` (scalar LUT) | `> 4 GiB/s` (SIMD newline scan) | `[est.]` |

---

## 2. S1 Stability Hold & N1 Pure-Mojo Compliance

- **S1 Hold ([mojo-stability.md](../sweet-api-framework/mojo-stability.md)):** §5 defines intended interfaces and contracts. The `SseEventView` and `SseClientParser` sketches in §§5.1 and 5.7 are illustrative, not syntax-normative Mojo 1.3.0 contracts: in particular, binding caller-owned spans to their buffer origins and expressing their lifetime constraints remains open. Implementation, spikes, SIMD kernels, and OS bindings remain **held** until Modular `@stable` markers cover every required stdlib and language API.
- **N1 Pure-Mojo Boundary ([native-migration.md](../sweet-api-framework/native-migration.md)):** All SSE encoding, client parsing, `TopicRegistry`, `ReplayRing`, and framing logic are pure Mojo with zero foreign C/Rust libraries; only reviewed OS interfaces (`epoll`, `io_uring`, `eventfd`, `writev`/`send`) behind `sweet.platform` are used.

---

## 3. Architecture

### 3.1 System Architecture Diagram

```mermaid
graph TB
    subgraph "CanonicalOpIR (.rodata, Process-Static)"
        OP[OperationSpec<br/>ServerStream EventSchema]
        HDR[Pre-baked .rodata<br/>SSE Headers / Keep-Alive / Shutdown]
    end

    subgraph "Per Worker Core (× N, Shared-Nothing, !Send)"
        RA[RequestArena 64 KiB<br/>Reset Immediately at Handshake]
        SP[SlotPool SseSlot<br/>256 B Fixed Slots]
        BP[BlockPool / TX Pool<br/>128 B HeadroomSlabs]
        TW[sweet-scheduler TimerWheel<br/>Lazy-Rearm Keep-Alive + Stall]
        TR[TopicRegistry + ReplayRing<br/>Flat Arrays, Shared w/ sweet-websocket]
        BRK[SseBroker<br/>Format-Once Fan-Out]
        ENC[SseEncoder<br/>SIMD-32/64 + Scalar Fallback]
        WIRE[Multi-Wire Framing<br/>H1 Chunked / H2 DATA / H3 DATA]
        REACT[Reactor: epoll / io_uring<br/>Zero-Spin Disarm + Generational Waker]
        MET[CoreMetrics + Log Ring<br/>Zero-Alloc Plain Adds]
    end

    subgraph "Cross-Core Boundary (INV-M3)"
        SPSC[Bounded SPSC Inbox Rings<br/>Owned Byte Copies + Shared eventfd]
    end

    OP --> RA
    HDR --> WIRE
    RA -->|Handshake Commit: Detach & Reset| SP
    SP --> TW
    SP --> TR
    BRK --> TR
    BRK --> ENC
    ENC --> BP
    BP --> WIRE
    WIRE --> REACT
    BRK -->|Owned Copy, O cores| SPSC
    SPSC -->|Wake via eventfd| REACT
    REACT --> MET
    BRK --> MET
```

### 3.2 Handshake & Arena Detachment Sequence

```mermaid
sequenceDiagram
    participant Wire as H1 / H2 / H3 Adapter
    participant Runner as Reactor Request Runner
    participant RA as RequestArena (64 KiB)
    participant Slot as SlotPool[SseSlot] (256 B)
    participant TW as TimerWheel (Core-Local)

    Wire->>Runner: Request headers complete
    Runner->>RA: Phase 1 FromRequestParts (Auth, Path, Query, LastEventId)
    alt Rejected (401/403/406/422/429) or Capacity Shed (503)
        Runner->>Wire: Pre-baked RFC 9457 / 503 response
        Runner->>RA: Shared completion path -> reset()
    else Accepted for ServerStream
        Runner->>Slot: acquire() -> SseSlot(slot_idx, gen)
        Runner->>Slot: Copy bounded LastEventId + TraceContext + op_id
        Runner->>Wire: Enqueue protocol-exact 200 SSE headers (H2/H3 strip hop-by-hop)
        Runner->>TW: Register keep-alive timer (lazy re-arm, default 15_000 ms)
        Runner->>RA: IMMEDIATELY run cleanup handlers & reset() (Law L6, INV-M2/M7)
        Note over Slot,Wire: Connection now holds 256 B SseSlot only — 0 RequestArena bytes pinned
    end
```

### 3.3 Zero-Spin Idle Parking & Wakeup Mechanics

Flare's `flare/http/sse.mojo` (lines 169–185) leaves level-triggered `EPOLLOUT` armed on idle SSE sockets, causing `epoll_wait` to return immediately on every tick. Sweet eliminates this structurally with a three-step invariant:

1. **Immediate Disarm on Empty Drain:** Whenever `SseSlot.outbound_ring` transitions from non-empty to empty during a write turn (and no partial slab suffix remains unsent), the reactor **immediately removes `EPOLLOUT`** (via `epoll_ctl(EPOLL_CTL_MOD, EPOLLIN | EPOLLRDHUP)`) or submits **no further write SQE** on `io_uring`. The slot transitions to `IdleParked`.
2. **Lazy-Rearm `TimerWheel` Heartbeat:** While events flow normally, every emitted event simply writes `slot.last_emit_ms = core.now_coarse_ms` (1 store, 0 wheel mutations). When the 15,000 ms `TimerWheel` entry fires:
   - Compute `elapsed = core.now_coarse_ms - slot.last_emit_ms`.
   - If `elapsed < keepalive_interval_ms`: re-insert into `TimerWheel` for `keepalive_interval_ms - elapsed` (no wire traffic).
   - If `elapsed >= keepalive_interval_ms`: enqueue the static `.rodata` `: keep-alive\n\n` slab, re-arm writable interest (or optimistic inline `send()`), and re-insert for `keepalive_interval_ms`.
3. **Generational `Waker(slot_idx, gen)`:**
   - **Same-core publish:** Push `Waker(slot_idx, gen)` onto the core's local ready queue (0 syscalls). The reactor validates `slots[slot_idx].gen == gen`, attempts optimistic inline `send()`, and arms `EPOLLOUT` / write SQE **only if `EAGAIN` / partial write leaves unsent bytes**.
   - **Cross-core publish:** Copy the formatted event payload into the target core's bounded SPSC inbox ring (`INV-M3`), then write to the target core's single shared `eventfd` only if the target core's `sleeping` flag is set (atomic acquire/release coalescing — 1 syscall per sleep/wake cycle, never per event).

---

## 4. Sans-I/O State Machines

### 4.1 Server-Side `SseSlot` State Machine

All transitions execute exclusively on the owning worker core (`INV-M1`).

```text
  [Free] ──acquire()──▶ [Handshake] ──headers_queued──▶ [StreamingActive]
                             │                                │      ▲
                     reject / 503                      ring empty   Waker / Timer
                             │                         (disarm OUT) (arm OUT / send)
                             ▼                                ▼      │
                        [Retired] ◀───all CQEs reaped─── [IdleParked]
                             ▲                                │
                             │         peer EOF / RST /       │ shutdown /
                             │         stall / slow_drop      │ Draining
                             │                                ▼
                        [Closing] ◀────grace expired──── [Draining]
                                       or FIN drained
```

| State | Writable Interest (`EPOLLOUT` / Write SQE) | Producer Polled? | Permitted Transitions |
|---|---|---|---|
| `Handshake` | Armed for 200 headers | No | `-> StreamingActive` (reset `RequestArena`), `-> Closing` (fatal send err) |
| `StreamingActive` | Armed ONLY while unsent bytes > 0 | Yes, if ring has capacity | `-> IdleParked` (ring drained empty, **disarm writable**), `-> Draining` (shutdown), `-> Closing` (EOF/RST/stall/disconnect) |
| `IdleParked` | **Strictly DISARMED** | Yes, on next wakeup | `-> StreamingActive` (Waker / keep-alive due), `-> Draining` (shutdown), `-> Closing` (peer EOF/RST/error) |
| `Draining` | Armed for shutdown frame + wire FIN | **No** (stopped) | `-> Closing` (FIN flushed OR `sse_drain_grace_ms` expired) |
| `Closing` | Disarmed; awaiting in-flight CQE retirement | **No** | `-> Retired` (only when `in_flight_writes == 0`, `INV-M4`) |
| `Retired` | None; `gen += 1`; returned to `SlotPool` | No | `-> Free` (quarantined if `gen == UInt32.MAX`) |

### 4.2 Client-Side Incremental Sans-I/O Parser (`step(state, bytes, eof)`)

Pure state machine with zero sockets, timers, or heap allocations. Mirrors [execution-model.md](../sweet-api-framework/execution-model.md): `step(mut self, bytes: Span[UInt8], eof: Bool) -> SseParseStep`.

| Phase | Trigger / Input | State Retained Across Splits | Output / Next Phase |
|---|---|---|---|
| `BomCheck` | First 0–3 bytes of stream | `bom_matched: UInt8` (0..2) | Strips `EF BB BF` if matched; replays partial non-BOM prefix into `LineStart` |
| `LineStart` | `\n`, `\r`, `:`, or field byte | `pending_cr: Bool`, `data_len`, `event_len` | Blank line -> `Dispatch`; `:` -> `SkipComment`; byte -> `FieldName` |
| `SkipComment` | Bytes until `\r` or `\n` | `line_len` (checked against `max_line_bytes`) | Line end -> `LineStart` (comment discarded) |
| `FieldName` | Bytes until `:`, `\r`, or `\n` | `field_kind` (`data\|event\|id\|retry\|unknown`), `line_len` | `:` -> `ColonSpace`; line end -> apply empty-value field -> `LineStart` |
| `ColonSpace` | Single optional `0x20` byte | `field_kind` | If `0x20`, consume 1 byte -> `FieldValue`; else stay -> `FieldValue` |
| `FieldValue` | Bytes until `\r` or `\n` | Bounded field/data buffer cursor, `line_len`, `event_len` | Append bytes (enforcing `max_line_bytes` & `max_event_bytes` BEFORE write); line end -> apply field -> `LineStart` |
| `PendingCR` | Next byte after `\r` | Previous phase | If `\n`, consume 1 byte as `\r\n`; else re-process byte as new line (lone `\r` handled) |
| `Dispatch` | Blank line with `data_seen == True` | `last_event_id`, `retry_ms` preserved | Emit `SseParseStep::Event(SseEventView)` (borrowing buffer until next `step()`); reset `data`/`event` |
| `Completed` | `eof == True` | `last_event_id`, `retry_ms` | Discard incomplete trailing event (WHATWG §9.2.6); emit `SseParseStep::Eof` |
| `Rejected` | `line_len > max_line_bytes` or `event_len > max_event_bytes` | Latched `SseParseError::LimitExceeded` | Terminal; never resynchronizes or allocates |

---

## 5. Components and Interfaces (Mojo 1.3.0 Vocabulary)

The interface sketches target Constitution Principle I (Mojo 1.3.0: `def`, `mut`, `var`, `out`, `deinit`, `^`, `Pointer`, `StringSpan`, `Span[UInt8]`, `Array`, `length`, `alloc(Layout[...])`) and are held from implementation under S1.

### 5.1 Configuration, Policy & Event Views

```mojo
struct SlowConsumerPolicy:
    var code: UInt8
    comptime DROP_OLDEST: UInt8 = 0
    comptime DROP_NEWEST: UInt8 = 1
    comptime DISCONNECT: UInt8 = 2

struct WireKind:
    var code: UInt8
    comptime HTTP1_CHUNKED: UInt8 = 0
    comptime HTTP2_DATA: UInt8 = 1
    comptime HTTP3_DATA: UInt8 = 2

struct SseConfig:
    var keepalive_interval_ms: UInt32       # Default: 15_000 (0 disables)
    var write_stall_timeout_ms: UInt32      # Default: 30_000
    var sse_drain_grace_ms: UInt32          # Default: 5_000
    var max_connections_per_core: UInt32    # Default: 4_096
    var max_buffered_events: UInt16         # Default: 64
    var max_buffered_bytes: UInt32          # Default: 65_536 (64 KiB)
    var max_subscriptions_per_slot: UInt16  # Default: 64
    var max_event_id_bytes: UInt16          # Default: 256
    var slow_consumer_policy: SlowConsumerPolicy  # Default: DISCONNECT
    var default_retry_ms: UInt32            # Default: 3_000
    var simd_scan_enabled: Bool             # Default: True (gated by G-PARSE)

struct SseEventView:
    # INV-M5: a view expires at callback return or before the next parser step,
    # whichever applies first. The illustrative fields borrow bytes from the
    # caller-owned buffers that supplied them and remain valid only while those
    # backing buffers remain alive and unmoved. The caller must not reuse or
    # mutate the viewed ranges while a view is live; copy bytes before retaining
    # them beyond that interval. Exact Mojo origin-binding syntax is open.
    var id: StringSpan
    var event: StringSpan
    var data: Span[UInt8]
    var retry_ms: UInt32
    var has_id: Bool
    var has_event: Bool
    var has_retry: Bool
    var is_comment: Bool
```

### 5.2 Detached-Arena `SseSlot` (256 Bytes Fixed)

Allocated from per-core `SlotPool[SseSlot]`. Hot fields live in cache line 0 (`0..63`) so readiness checks and lazy keep-alive updates touch a single cache line.

```mojo
struct Waker:
    var slot_idx: UInt32
    var gen: UInt32

struct SseSlot:                             # Static assert: size_of[SseSlot]() <= 256
    # --- Cache Line 0 (64 B): Hot I/O, Generation & Lazy Heartbeat ---
    var slot_idx: UInt32
    var gen: UInt32                         # Incremented on every retire (Waker / Timer safety)
    var conn_or_stream_id: UInt64           # H1 fd/slot, H2 stream_id, or H3 stream_id
    var last_emit_ms: UInt64                # Updated in-place on send (lazy TimerWheel re-arm)
    var write_deadline_ms: UInt64           # Stall detection deadline
    var buffered_bytes: UInt32              # Current ring byte occupancy
    var buffered_events: UInt16             # Current ring event count
    var in_flight_writes: UInt16            # INV-M4: slot cannot retire until == 0
    var state: UInt8                        # Handshake..Retired
    var wire_kind: UInt8                    # HTTP1_CHUNKED | HTTP2_DATA | HTTP3_DATA
    var writable_armed: UInt8               # 0 when IdleParked (zero-spin invariant)
    var slow_policy: UInt8
    var op_id_index: UInt16                 # CardinalityGuard comptime enum index
    var sub_count: UInt16                   # Active TopicRegistry subscriptions
    var timer_handle: UInt64                # Core-local TimerWheel min-deadline multiplexer handle (heartbeat, write_stall, shutdown_drain)
    var ring_head: UInt16
    var ring_tail: UInt16
    var ring_cap: UInt16
    var _pad0: UInt16

    # --- Cache Lines 1..3 (192 B): Ownership Handles, Trace & Resumption ---
    var outbound_ring: Pointer[SlabRef]     # Core-local pooled ring (INV-M1)
    var active_slab_offset: UInt32          # Partial-write cursor into head slab
    var trace_id_hi: UInt64                 # W3C TraceContext copied at handshake (T1..T9)
    var trace_id_lo: UInt64
    var span_id: UInt64
    var producer_slot: UInt32               # Optional PendingSlot/generator handle (pull mode)
    var last_event_id_len: UInt16           # Bounded <= 128 B canonical inline cap
    var flags: UInt16                       # PullPaused, ShutdownQueued, ReplayPending
    var last_event_id_inline: Array[UInt8, 128]
```

### 5.3 Zero-Alloc Single-Pass SIMD Event Encoder (`SseEncoder`)

Replaces both Flare's multi-alloc `format_sse_event` and the historical `event.data.split("\n")` (which leaked lone `\r` and allocated per line).

**Algorithm (Single-Pass, Bounded, Scalar Oracle + SIMD Fast Path):**
1. **Reserve Headroom:** Begin writing SSE payload at `slab.base + 128` (`HEADROOM_BYTES = 128`). Verify remaining slab capacity BEFORE each write; return `SseWireError::EventTooLarge` without overrunning.
2. **Sanitized Single-Line Fields (`id:`, `event:`):**
   - `id:` (`<= 128 B`) omits the `id:` line completely if `id` contains `0x00` (`NUL`, per WHATWG HTML §9.2.6), and strips `0x0D` (`CR`) and `0x0A` (`LF`) otherwise.
   - `event:` strips `0x0D` and `0x0A`.
3. **SIMD-32/64 Newline Scan on `data`:**
   - Scan `data` in 32-byte (AVX2) or 64-byte (AVX-512) / 16-byte (NEON) vectors computing `mask = (v == 0x0D) | (v == 0x0A)` (scalar byte loop when `simd_scan_enabled == False` or for tail bytes).
   - **Fast Path (~99% of JSON / LLM token events):** If the aggregate OR of all vector masks is `0` (zero `CR` and zero `LF` bytes in `data`), write `"data: "` (6 bytes) + **one `memcpy(dst, data.ptr, data.length)`** + `"\n"`. Increment `sweet_sse_simd_fastpath_total`.
   - **Multi-Line / Injection-Hardened Slow Path:** When any `0x0D` or `0x0A` is detected, use the SIMD bitmask (`ctz` jump to exact delimiter offset) to emit `"data: " + segment + "\n"` for every `\r\n` (consuming 2 bytes), `\n` (1 byte), and **lone `\r`** (1 byte). Increment `sweet_sse_simd_split_total`.
4. **Optional `retry:` & Terminator:** Write `"retry: "` + stack-formatted ASCII digits + `"\n"`, then append the terminating `"\n"`.

```mojo
struct SseEncoder:
    @staticmethod
    def encode_into_slab(
        event: SseEventView,
        mut slab: HeadroomSlab,
        simd_enabled: Bool,
    ) -> Outcome[UInt32, SseWireError]:
        # Writes WHATWG §9.2 record starting at slab.payload_offset (128).
        # Returns exact payload byte length. 0 heap allocations.
        ...
```

### 5.4 Format-Once Multi-Wire Broadcast Slab & Backwards Framing

```text
HeadroomSlab layout (core-local BlockPool / SlotPool):
┌─────────────────────────────┬──────────────────────────────────────────┬──────────┐
│  128 B Leading Headroom     │  Formatted SSE Payload (written ONCE)    │ 8 B Tail │
│  ◀── prepend frame header   │  event: tick\ndata: {"p":42}\n\n         │ \r\n     │
└─────────────────────────────┴──────────────────────────────────────────┴──────────┘
  • HTTP/1.1 chunked: prepend "<hex-len>\r\n" backwards into headroom + "\r\n" in tail
  • HTTP/2 DATA:      prepend 9-byte RFC 9113 DATA frame header (per stream_id via iovec[0])
  • HTTP/3 DATA:      prepend 2..9-byte RFC 9114 DATA varint header (via iovec[0])
```

- **Shared Broadcast Case (`refcount > 1`):** Because H2/H3 frames carry per-stream IDs and H1 chunk headers are identical across all H1 subscribers, H1 subscribers share the prepended H1 chunk header directly in-place, while H2/H3 subscribers emit a 2-entry `iovec` (`[per-stream small frame header, shared SSE payload slice]`) via `writev` or `io_uring` `SEND_ZC` — **zero payload copies across all three protocols**.
- **Slab Lifetime (`INV-M1`, `INV-M4`):** `HeadroomSlab.refcount` is a plain non-atomic `UInt32` mutated exclusively by the owning core. A slab returns to the core's pool only when `refcount == 0` AND all kernel write completions (`send()` return or `io_uring` `CQE_F_NOTIF`) have retired.

### 5.5 `SseBroker`, Shared `TopicRegistry` & Bounded `ReplayRing`

- **`TopicRegistry` (Shared with `sweet-websocket`):** Flat core-local arrays (`topics: Array[TopicEntry]`, `subscribers: Array[SubLink]` using `UInt32` indices, intrusive doubly-linked list per topic for O(1) subscribe/unsubscribe, zero `Dict` heap nodes).
- **Fan-Out Complexity:**
  - Same core: `1` `SseEncoder.encode_into_slab()` call → `K` local `SlabRef` pushes (`refcount += 1` each) → `Waker(slot_idx, gen)` on idle slots.
  - Cross core: Check `topic.core_subscriber_mask: UInt64` bitmask; for each remote core bit set, copy the already-formatted SSE payload bytes ONCE into that remote core's SPSC inbox (`O(cores)` copies, never `O(subscribers)`). Target core wraps the received bytes into a local `HeadroomSlab` and fans out locally.
- **Bounded `ReplayRing`:** Optional per-topic ring buffer backed by pre-reserved core-local blocks (`replay_capacity` events, `replay_max_bytes` bytes). Each entry stores `(id_hash: UInt64, id_bytes: Span[UInt8], payload_slice: Span[UInt8])`. Oldest entries overwrite in O(1) when either count or byte limit is reached.

### 5.6 Pull-Based `ServerStream` Producer & `LastEventId` Extractor

```mojo
# Phase-1 FromRequestParts extractor (runs before handshake, zero body buffering)
struct LastEventId:
    var value: StringSpan                   # Borrowed from RequestArena / read buffer
    var present: Bool

# Pull-based producer trait (polled ONLY when SseSlot ring has capacity)
trait ServerStreamProducer:
    def poll_next(
        mut self,
        mut slab: HeadroomSlab,
    ) -> Outcome[UInt8, SseStreamError]:
        # Returns: EMITTED (slab filled) | PENDING (wait for Waker) | COMPLETE (close cleanly)
        ...
```

When `SseSlot.buffered_events >= max_buffered_events` or `SseSlot.buffered_bytes >= max_buffered_bytes`, the worker sets `SseSlot.flags |= PULL_PAUSED` and stops invoking `poll_next` until kernel writes drain below 50% capacity (matching Elysia 1.4.28/2.0 pull-based backpressure).

### 5.7 Client-Side Incremental Sans-I/O Parser (`SseClientParser`)

```mojo
struct SseParseStep:
    var kind: UInt8                         # NEED_MORE | EVENT | EOF | ERROR
    var consumed: Int                       # Bounded <= input bytes.length
    var event: SseEventView                 # Valid when kind == EVENT (until next step)
    var error_code: UInt8                   # Valid when kind == ERROR

struct SseClientParser:
    # Illustrative only: these spans refer to caller-owned bounded buffers.
    # The caller keeps each backing buffer alive and unmoved for the parser's
    # use, and must not reuse or mutate its ranges while parser state or an
    # emitted SseEventView can refer to them. Copy bytes before longer retention.
    # Exact Mojo origin-binding syntax is an open design question.
    var phase: UInt8
    var bom_matched: UInt8
    var pending_cr: Bool
    var data_seen: Bool
    var max_line_bytes: UInt32              # Default: 65_536
    var max_event_bytes: UInt32             # Default: 262_144
    var retry_ms: UInt32
    var has_retry: Bool
    var last_event_id_buf: Span[UInt8]      # Caller-owned bounded buffer
    var last_event_id_len: UInt32
    var event_type_buf: Span[UInt8]         # Caller-owned bounded buffer
    var event_type_len: UInt32
    var data_buf: Span[UInt8]               # Caller-owned bounded buffer
    var data_len: UInt32

    def step(
        mut self,
        bytes: Span[UInt8],
        eof: Bool,
    ) -> SseParseStep:
        # Pure, socket-free, zero-alloc incremental transition.
        ...
```

---

## 6. Memory Ownership & Lifetime Table (`INV-M1..M8`)

| Object | Owner (Core) | Tier | Freed / Retired When | Error / Cancel Path |
|---|---|---|---|---|
| Static SSE headers, `: keep-alive\n\n`, `shutdown` & `503` slabs | Process | Process-static (`.rodata`) | Never | n/a |
| `RequestArena` (handshake phase) | Reactor runner (owning core) | Request tier (64 KiB block) | Immediately upon SSE handshake commit (`INV-M2`, `INV-M7`) | Identical reset path on pre-commit rejection |
| `SseSlot` (256 B) | Worker core (`SlotPool[SseSlot]`) | Per-core pooled | After close + `in_flight_writes == 0` (`INV-M1`, `INV-M4`) | Identical `retire_slot(reason)`; `gen += 1` |
| `outbound_ring` (`Array[SlabRef]`) | `SseSlot` (owning core) | Per-core pooled | With `SseSlot` retirement | Unsent `SlabRef`s decremented on owning core |
| `HeadroomSlab` (128 B headroom + SSE bytes) | Owning core's TX pool | Per-core pooled | Local `refcount == 0` AND kernel CQE / `CQE_F_NOTIF` reaped | Identical refcount drop on drop/cancel/disconnect |
| Cross-core broadcast payload | Target core's SPSC inbox | Target-core owned (`INV-M3`) | Consumed/copied on target core | Discarded on target-core teardown; zero sender pointers |
| `TopicRegistry` & `ReplayRing` | `SseBroker` (owning core) | Per-core bounded reservation | Core teardown (ring slots overwritten in O(1)) | Bounded by `replay_max_bytes` (`INV-M8`) |
| `SseClientParser` buffers | Caller / outbound HTTP connection | Connection / caller bounded buffer | Connection close | Latches `LimitExceeded`; never overflows |

### Worker Memory Budget Formula (`INV-M8`)

Per-worker SSE reservation added to `sweet-memory`'s disjoint ledger (`live + promised + retiring <= usable`):

```text
sse_worker_bytes =
    max_connections_per_core * (256 + max_buffered_events * size_of[SlabRef])
  + sse_tx_slab_pool_blocks * 65_536
  + topic_registry_fixed_bytes
  + sum_topics(replay_max_bytes)
  + (num_cores - 1) * spsc_inbox_bytes
```

**Concrete example (100,000 idle connections across 8 cores = 12,500/core, `max_buffered_events = 64`, `SlabRef = 16 B`):**
- `SseSlot`s: `12,500 × 256 B = 3.2 MiB/core` (`25.6 MiB` total across 8 cores).
- Outbound ring descriptors: `12,500 × 1 KiB = 12.8 MiB/core` (`102.4 MiB` total) — vs **`6,400 MiB`** if 64 KiB `RequestArena`s were pinned!

---

## 7. Allocation & Zero-Copy Strategy

1. **Zero-Alloc Hot Path:** Steady-state event formatting, keep-alives, and topic fan-out perform **0 general heap allocations** (`INV-M6`), drawing exclusively from pre-warmed core-local `SlotPool[SseSlot]` and `HeadroomSlab` pools.
2. **Single-`memcpy` SIMD Fast Path:** 99% of JSON/LLM-token payloads contain no `CR`/`LF`; SIMD-32/64 verifies zero delimiters and copies once into the `HeadroomSlab`.
3. **Zero-Copy Multi-Wire Broadcast:** One formatted payload per core serves H1, H2, and H3 subscribers via backwards headroom prepend (H1) and 2-entry `iovec` / `SEND_ZC` (H2/H3).
4. **Zero-Alloc Pre-Baked Control Frames:** `: keep-alive\n\n`, default `event: shutdown\ndata: going_away\n\n`, and `503 Service Unavailable` shedding responses live in `.rodata` and are transmitted directly with `0` formatting and `0` allocations.

---

## 8. Component Interactions

| Component | Interaction Contract with `sweet-sse` |
|---|---|
| **`CanonicalOpIR`** | Lowers `TransportKind::ServerStream[EventSchema]` into route table, Phase-1 `LastEventId` extractor, `Exact Mirror` JSON serializer, OpenAPI 3.1, and `semantic-graph.v1.json`. |
| **HTTP/1.1, `sweet-http2`, `sweet-http3`** | Own socket/stream framing. H1 emits `Connection: keep-alive` + `Transfer-Encoding: chunked` + `0\r\n\r\n` terminator; H2/H3 strictly strip hop-by-hop headers and emit `DATA` frames + `END_STREAM`/`FIN`. |
| **Reactor (`epoll` / `io_uring`)** | Disarms `EPOLLOUT` on empty ring drain; dispatches `Waker(slot_idx, gen)` and `eventfd` wakes; enforces `INV-M4` buffer retirement before slot/slab reuse. |
| **`sweet-scheduler`** | Hosts core-local `TimerWheel` (1 ms tick, 2048 buckets) for lazy-rearmed keep-alives and `write_stall_timeout_ms`. |
| **`sweet-memory`** | Owns `SlotPool[SseSlot]`, `BlockPool`, `RequestArena` reset at handshake, and the `INV-M8` budget ledger. |
| **`sweet-websocket`** | Shares the flat-array `TopicRegistry` data structure so pub/sub topics unify WS and SSE subscribers without duplicating registries. |
| **`sweet-lifecycle`** | Drives 3-phase shutdown: stops new SSE upgrades in Phase 1; transitions active slots to `Draining` in Phase 2, emits shutdown event, flushes within `sse_drain_grace_ms`, and force-closes stragglers. |
| **`sweet-observability`** | Records core-private `CoreMetrics` cells with `CardinalityGuard` labels and copies `trace_id`/`span_id` into `SseSlot` for `INV-LOG-1..10` log correlation. |

---

## 9. Observability Contract

All metrics record via core-private plain `UInt64` adds (`0` allocs, `0` atomics, `0` locks) merged at `/metrics` scrape (`sweet-observability` M1–M10):

- **Gauges:** `sweet_sse_connections_active{wire}`, `sweet_sse_subscriptions_active`, `sweet_sse_buffered_bytes_total`, `sweet_sse_replay_ring_bytes`.
- **Counters:** `sweet_sse_events_sent_total{wire}`, `sweet_sse_bytes_sent_total{wire}`, `sweet_sse_keepalives_sent_total`, `sweet_sse_events_dropped_total{policy}`, `sweet_sse_replay_hits_total`, `sweet_sse_replay_misses_total`, `sweet_sse_rejected_capacity_total`, `sweet_sse_disconnects_total{reason}`, `sweet_sse_shutdown_forced_total`, `sweet_sse_cross_core_dropped_total`, `sweet_sse_simd_fastpath_total`, `sweet_sse_simd_split_total`.
- **CardinalityGuard Allowlists:** `wire ∈ {h1, h2, h3}`, `policy ∈ {drop_oldest, drop_newest, disconnect}`, `reason ∈ {peer_close, slow_consumer, stall, shutdown, error}`.

---

## 10. Invariants & Correctness Properties

Every invariant carries a stable ID, owner, actionable failure, check, and falsifying example (Constitution Principle XIV):

| ID | Owner | Invariant Statement | Actionable Failure | Verification Check | Falsifying Example |
|---|---|---|---|---|---|
| **INV-SSE-1** | Reactor / Wire | Idle-parked `SseSlot` MUST have writable interest (`EPOLLOUT` / write SQE) disarmed (`writable_armed == 0`). | `SSE001`: Idle slot left writable armed, causing reactor CPU spin. | Property test + `strace`/`epoll` event-count check on idle connections. | Ring drains empty while `EPOLLOUT` remains set → `epoll_wait` spins at 100% CPU (Flare lines 169–185). |
| **INV-SSE-2** | `SseEncoder` | No `CR`, `LF`, or lone `\r` in `data` may produce an unprefixed line; no `CR`/`LF` in `event:`/`id:` and no `NUL` in `id:`. | `SSE002`: Unsanitized control byte enables SSE field injection. | Differential fuzz test (≥ 10M inputs) comparing SIMD vs scalar oracle + round-trip client parse. | `data = "ok\revent: admin"` emitted without splitting on `\r`. |
| **INV-SSE-3** | H2 / H3 Wire | `Connection`, `Transfer-Encoding`, and `Keep-Alive` MUST NEVER appear on HTTP/2 or HTTP/3 SSE responses. | `SSE003`: Hop-by-hop header violates RFC 9113 §8.2.2 / RFC 9114 §4.2. | Wire conformance test across H1, H2, and H3 frames. | H2 `HEADERS` block includes `transfer-encoding: chunked`. |
| **INV-SSE-4** | Request Runner | `RequestArena` MUST reset immediately upon SSE handshake commit; zero arena bytes survive into `StreamingActive`. | `SSE004`: Pinned 64 KiB `RequestArena` leaks per idle SSE stream. | Allocation/epoch check asserting `arena.epoch` incremented and `offset == 0` before first event. | Handler retains a `StringSpan` into `RequestArena` inside `SseSlot`. |
| **INV-SSE-5** | `SseSlot` / Reactor | `SseSlot` and `HeadroomSlab` MUST NOT be reused while `in_flight_writes > 0` (`INV-M4`) or `refcount > 0`, and stale `Waker(slot_idx, old_gen)` MUST be ignored. | `SSE005`: Use-after-free or cross-connection wakeup corruption. | Fault-injection test: cancel mid-write + delayed `Waker` after slot reallocation. | Stale `Waker` wakes a newly accepted client on the recycled `slot_idx`. |
| **INV-SSE-6** | `SseBroker` | Cross-core fan-out MUST copy owned bytes into target SPSC inbox; zero sender-core pointers cross cores (`INV-M3`). | `SSE006`: Cross-core pointer violates shared-nothing memory law. | Address-range debug audit (`R2 E6`) on SPSC ring entries. | Broker passes a `Pointer[HeadroomSlab]` from core 0 into core 1's ring. |
| **INV-SSE-7** | `SseSlot` / Broker | Subscriber outbound ring MUST enforce `buffered_events <= max_buffered_events` and `buffered_bytes <= max_buffered_bytes`, applying `SlowConsumerPolicy` without blocking peers. | `SSE007`: Slow consumer causes unbounded RSS or blocks healthy subscribers. | Property test with stalled reader + healthy peers verifying bounded occupancy and metric increments. | Publisher blocks waiting on one full subscriber ring. |
| **INV-SSE-8** | `SseClientParser` | `step(bytes, eof)` MUST produce identical events under any byte-split partition (including 1-byte splits) and enforce `max_line_bytes`/`max_event_bytes` before allocation. | `SSE008`: Chunk-boundary misparse or OOM on adversarial stream. | Property test partitioning streams at every 1..N byte boundary + fuzzing (≥ 10M inputs). | BOM `EF BB BF` or `\r\n` split across two `step()` calls corrupts first event. |
| **INV-SSE-9** | `TimerWheel` Adapter | Lazy re-arm MUST NOT mutate `TimerWheel` during active event emission and MUST emit keep-alive within `keepalive_interval_ms + tick_ms` of true idleness. | `SSE009`: Wheel churn under high event rate or missed keep-alive causing proxy drop. | Simulated-clock test verifying 0 wheel ops during burst and exact keep-alive after idle gap. | Every emitted event calls `stop_timer` + `add_timer` on every token. |
| **INV-SSE-10** | `sweet-lifecycle` | Shutdown Phase 2 MUST transition all live `SseSlot`s to `Draining`, stop new polling, and terminate within `sse_drain_grace_ms`. | `SSE010`: Straggler SSE client hangs process shutdown past `drain` budget. | Shutdown fault-injection test with wedged TCP peer. | Reactor waits indefinitely for wedged client to ACK `0\r\n\r\n`. |

**Correctness Properties (`P-SSE-1..10`):** Each `P-SSE-k` directly validates `INV-SSE-k` via property-based tests, deterministic simulated-clock runs, and fault-injection harnesses (Constitution Principle XI).

---

## 11. Tier-0 vs Tier-1 Performance Targets & Measurement Method

All measurements obey **Constitution Principle IV**: open-loop load generation, ≥ 100k timed operations per point (or five 30 s rounds at 90% calibrated peak), p50 through p99.999, **≤ 3% stdev publication gate**, exact allocation counters, and realistic mixed payloads (no hello-world-only decisions).

| Benchmark | Workload | Tier-0 Target | Tier-1 Target | Measurement Method |
|---|---|---|---|---|
| **B-SSE-1 (100k Idle Scale)** | 100,000 open SSE streams across 8 cores, 15 s keep-alive | `< 1%` steady-state CPU; RSS within `INV-M8` (`~128 MiB` slots+rings) `[design target]` | `< 0.5%` steady-state CPU (`io_uring` `DEFER_TASKRUN`) `[design target]` | `pidstat` / `perf stat` CPU%, `/proc/pid/smaps_rollup` RSS, 5 × 60 s windows, ≤ 3% stdev |
| **B-SSE-2 (Encoder Fast Path)** | Mixed 64 B – 4 KiB JSON/LLM token payloads (99% single-line, 1% multi-line) | `0` heap allocs/event; p99 `< 1 µs` (scalar) `[est.]` | `0` heap allocs/event; ≥ 2× throughput over scalar (SIMD-32/64, gated by `G-PARSE`) `[est.]` | Allocation-counting harness + ≥ 10^6 timed ops, p50–p99.999, ≤ 3% stdev |
| **B-SSE-3 (Format-Once Fan-Out)** | 1 topic → 10,000 subscribers (mixed H1/H2/H3), 1,000 events/s | `O(1)` format/core; two-point RSS growth ratio `≤ 1.02` `[design target]` | Same + `SEND_ZC` reduces kernel copy CPU on ≥ 4 KiB slabs `[design target]` | Open-loop publisher + two-point RSS check (t = 5 min vs t = 25 min), ≤ 3% stdev |
| **B-SSE-4 (Slow-Consumer Isolation)** | 9,900 healthy + 100 stalled readers (`DROP_OLDEST` and `DISCONNECT`) | Healthy p99.9 delta `≤ 5%`; stalled occupancy `<= max_buffered_bytes` `[design target]` | Same `[design target]` | Fault-injected stalled sockets + per-subscriber delivery histogram |
| **B-SSE-5 (Client Parser Split Fuzz)** | 10^6 LLM token events with random 1–512 B chunk splits | `0` heap allocs; `> 1.5 GiB/s` `[est.]` | `> 4 GiB/s` (SIMD newline scan) `[est.]` | Deterministic split harness + ≥ 10M fuzz corpus |

---

## 12. Agentic Experience (AX) Surface (Principle XIV)

- **Single-Source Graph Emission:** `AppPlan.freeze()` emits every `TransportKind::ServerStream[EventSchema]` operation into `semantic-graph.v1.json` with `op_id`, `source_span`, `event_schema_id`, `last_event_id_extractor`, `slow_consumer_policy`, `max_buffered_events`, `max_buffered_bytes`, `keepalive_interval_ms`, `replay_capacity`, and `capabilities: ["SseStream"]`.
- **Zero-Runtime-Cost Metadata:** Editing SSE OpenAPI descriptions or event examples modifies `doc_digest` only; `.text.sweet.hot` and `.rodata` wire tables remain byte-identical.
- **Offline Inspection & Verification Selection:** `sweet inspect <op_id> --json` and `sweet impact` operate purely on `semantic-graph.v1.json` (inert, zero sockets) and automatically select `INV-SSE-1..10` verification checks whenever a change touches an SSE operation or `sweet-sse` module.
- **AX Evaluation Protocol:** Public changes to `sweet-sse` contracts are measured for representative correctness, context consumed, commands, edits, diagnosis time, and verification time under [agent-evaluations.md](../sweet-agent-experience/agent-evaluations.md). Unmeasured claims remain explicitly labeled `[est.]` or `[design]`.

---

## 13. Non-Goals

1. **Bidirectional / full-duplex messaging:** Handled by `sweet-websocket`.
2. **Durable broker / infinite replay log:** `ReplayRing` is bounded in-memory reconnect catch-up only; durable streaming belongs to external log brokers or `sweet-tasks`.
3. **Multi-node distributed fan-out in V1:** V1 `SseBroker` is single-node multi-core; multi-node pub/sub is an opt-in external adapter.
4. **Implicit per-event gzip/brotli compression:** Disabled by default to preserve token-level latency and zero-copy broadcast slabs.
5. **Mojo implementation, tests, or formal proofs in this spec:** Held under [S1](../sweet-api-framework/mojo-stability.md).

---

## 14. Evidence & Traceability

- **Internal specifications:** [sweet-sse/requirements.md](requirements.md); [Constitution](../../../sweet/.specify/memory/constitution.md); [philosophy.md](../sweet-api-framework/philosophy.md) (Laws L1–L12); [operation-ir.md](../sweet-api-framework/operation-ir.md) (§3–§8); [execution-model.md](../sweet-api-framework/execution-model.md); [sweet-memory/design.md](../sweet-memory/design.md) (`INV-M1..M8`); [sweet-scheduler/design.md](../sweet-scheduler/design.md) (`TimerWheel`); [sweet-lifecycle/design.md](../sweet-lifecycle/design.md) (3-budget shutdown); [sweet-observability/design.md](../sweet-observability/design.md) (`CoreMetrics`, `CardinalityGuard`, `INV-LOG-1..10`, `T1..T9`); [mojo-stability.md](../sweet-api-framework/mojo-stability.md) (S1); [native-migration.md](../sweet-api-framework/native-migration.md) (N1).
- **Superseded historical artifact:** [archived design](../../../docs/history/sweet-api-framework/design.md) Component 14 (lines 1010–1200).
- **External primary sources:** WHATWG HTML Living Standard §9.2; RFC 9112 §7.1; RFC 9113 §8.2.2; RFC 9114 §4.2; RFC 9457; Flare design-study reference (DR-02, `docs/research/07-flare-foundation-evaluation.md`, `flare/http/sse.mojo` cross-wire streaming, lone-CR injection defense, and `EPOLLOUT` idle-spin analysis); Elysia 1.4.28/2.0 pull-based streaming backpressure.
- **Async Header & `ReplayRing` Lifetime Closures (`INV-M4`):** Async `io_uring`/`SEND_ZC` SSE chunks use slot-pinned `HeadroomSlab` headers (never stack headers), and `ReplayRing` entries live in refcounted immutable slabs overwritten **only** when `refcount == 0`.
