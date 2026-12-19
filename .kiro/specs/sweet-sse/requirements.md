# Requirements Document: Sweet Server-Sent Events (`sweet-sse`)

**Status:** Normative specification (Draft pending owner review) · **Toolchain:** Mojo `>=1.3.0,<1.4.0` ([S1](../sweet-api-framework/mojo-stability.md) holds Mojo implementation; [N1](../sweet-api-framework/native-migration.md) requires pure-Mojo runtime and libraries).
**Authority:** Conforms to [Sweet Constitution](../../../sweet/.specify/memory/constitution.md), [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md), [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Execution Model](../sweet-api-framework/execution-model.md), and [Sweet Memory](../sweet-memory/design.md).
**Supersession:** Supersedes Component 14 ("Server-Sent Events (SSE) Manager") in [archived design](../../../docs/history/sweet-api-framework/design.md) (§Component 14, lines 1010–1200) and retires all 0.26-era spellings (`@value`, `fn`, `inout`, `DTypePointer`, unbounded `Dict`/`List` state, `raises` hot paths, and naive `\n`-only splitting).

---

## Introduction

This document specifies the functional and non-functional requirements for **Sweet Server-Sent Events (`sweet-sse`)**: Sweet's wire-agnostic server-to-client streaming subsystem and client-side incremental SSE parser conforming to the [WHATWG HTML Standard §9.2 Server-Sent Events](https://html.spec.whatwg.org/multipage/server-sent-events.html).

`sweet-sse` delivers four load-bearing guarantees across HTTP/1.1, HTTP/2, and HTTP/3:

1. **One typed handler across all three HTTP wires:** Operations declare `TransportKind::ServerStream[EventSchema]` once in `CanonicalOpIR` (`OperationSpec`) and stream identically over HTTP/1.1 chunked encoding, HTTP/2 `DATA` frames, and HTTP/3 `DATA` frames with protocol-exact headers.
2. **Zero-spin idle parking:** Idle SSE connections disarm writable readiness (`EPOLLOUT` / write SQE) immediately on drain, rely on lazy-rearmed core-local `TimerWheel` keep-alives, and wake via generational `Waker(slot_idx, gen)` — eliminating the documented level-triggered `EPOLLOUT` idle-spin ceiling observed in Flare (`flare/http/sse.mojo` lines 169–185).
3. **Detached-arena, bounded memory:** Once the SSE handshake commits, the 64 KiB `RequestArena` resets immediately; each live stream retains only a 256-byte `SseSlot` plus a budgeted outbound ring accounted in `sweet-memory`'s `live + promised + retiring <= usable` ledger (`INV-M1..M8`).
4. **Adversarial hardening & LLM-stream readiness:** Server encoding strips `CR`/`LF`/`NUL` from control fields and splits `data` on `\r\n`, `\n`, and lone `\r` to prevent field injection; the client-side sans-I/O parser (`step(state, bytes, eof)`) handles incremental chunked token streams, BOM stripping, `Last-Event-ID` tracking, `retry` backoff, and hard line/event caps.

---

## Mojo Stability (Principle I, S1)

Under [S1](../sweet-api-framework/mojo-stability.md):

- **Designable and modelable now:** All EARS requirements, WHATWG §9.2 wire framing rules, injection-hardening grammar, sans-I/O server and client state machines, 256-byte `SseSlot` layout contracts, `OperationSpec` lowering, memory-budget arithmetic, observability schemas, and AX metadata projections.
- **Held until S1 admission:** All Mojo runtime implementation code, Mojo unit/property tests, SIMD intrinsics, `epoll`/`io_uring` OS bindings, and benchmark harnesses remain held until every required Modular stdlib and language API carries verified upstream `@stable` evidence on a reviewed toolchain pin (`python3 verification/tooling/stability.py`).
- **Vocabulary law:** Every type, signature, and contract in this specification uses Mojo 1.3.0 vocabulary (`def`, `mut`, `var`, `out`, `deinit`, `^`, `Pointer`, `StringSpan`, `Span[UInt8]`, `Array`, `length`, `alloc(Layout[...])`). No deprecated 0.26 syntax is permitted.

---

## Glossary

- **SSE Stream:** A unidirectional, persistent UTF-8 `text/event-stream` response governed by WHATWG HTML §9.2.
- **`TransportKind::ServerStream[EventSchema]`:** The `CanonicalOpIR` transport discriminant for an `OperationSpec` that emits typed events of `EventSchema` over HTTP/1.1, HTTP/2, or HTTP/3.
- **`SseSlot`:** Fixed 256-byte per-core pooled connection/stream descriptor (`SlotPool[SseSlot]`) that owns a live SSE stream's metadata, cursor, ring reference, and generational token after `RequestArena` detachment.
- **`SseEventView`:** Borrowed, zero-allocation event descriptor (`id`, `event`, `data`, `retry`, `comment`) valid only within the encoding or client-parse callback epoch (`INV-M5`).
- **`HeadroomSlab`:** Core-local pooled write buffer with 128 bytes of leading `sk_buff`-style headroom so HTTP/1.1 chunked, HTTP/2 `DATA`, or HTTP/3 `DATA` headers prepend backwards without copying formatted SSE payload bytes.
- **`SseBroker`:** Core-local pub/sub fan-out coordinator sharing the flat-array `TopicRegistry` with `sweet-websocket`, formatting each broadcast event once per core into a shared `HeadroomSlab`.
- **`TopicRegistry`:** Cache-dense, flat-array topic-to-subscriber index shared across `sweet-sse` and `sweet-websocket` (no per-topic heap `Dict` on the hot path).
- **`ReplayRing`:** Optional, bounded per-topic circular buffer of recent SSE wire records supporting `Last-Event-ID` reconnection catch-up without unbounded RSS growth.
- **`SlowConsumerPolicy`:** Explicit per-operation or global overflow policy when a subscriber's bounded outbound ring is full: `DropOldest | DropNewest | Disconnect`.
- **Lazy Re-Arm:** Keep-alive scheduling discipline where normal event emission updates `SseSlot.last_emit_ms` in place without mutating `TimerWheel`; when the timer fires, if `now_ms - last_emit_ms < keepalive_interval_ms`, the slot simply re-schedules for the remaining delta.
- **`Waker(slot_idx: UInt32, gen: UInt32)`:** Generational wake handle targeting a specific `SseSlot` on its owning core; stale wakes after slot reuse are discarded in O(1).
- **`Last-Event-ID`:** Standard WHATWG §9.2.3 HTTP request header sent by reconnecting SSE clients, extracted in Phase 1 (`FromRequestParts`).
- **Pull-Based Backpressure:** Streaming execution model where a `ServerStream` producer is polled for its next event only when the subscriber's bounded outbound ring has free capacity.

---

## Functional Requirements

### Requirement 1: Wire-Agnostic `ServerStream` Operations & Multi-Protocol Headers

**User Story:** As an application developer, I want to declare an SSE endpoint once in `OperationSpec` and have it stream identically over HTTP/1.1, HTTP/2, and HTTP/3 with protocol-compliant headers, so that I never maintain per-HTTP-version handler forks.

**Source:** [operation-ir.md](../sweet-api-framework/operation-ir.md) §3.3; WHATWG HTML §9.2.2; RFC 9112 §7.1; RFC 9113 §8.2.2; RFC 9114 §4.2; Flare cross-wire `stream_sse_response` reference (DR-02).

#### Acceptance Criteria

1. THE framework SHALL represent every SSE endpoint as an `OperationSpec` with `transport = TransportKind::ServerStream[EventSchema]` frozen by `AppPlan.freeze()`.
2. WHEN an SSE operation executes over HTTP/1.1, HTTP/2, or HTTP/3, THE framework SHALL invoke the exact same typed handler and event encoder without protocol-specific handler branches.
3. WHEN committing an SSE `200 OK` response on any HTTP version, THE framework SHALL emit `Content-Type: text/event-stream; charset=utf-8`, `Cache-Control: no-cache`, and `X-Accel-Buffering: no` by default (unless an explicit policy overrides `Cache-Control`).
4. WHEN committing an SSE response over HTTP/1.1, THE framework SHALL emit `Connection: keep-alive` and `Transfer-Encoding: chunked`, and SHALL frame each flushed SSE payload as an RFC 9112 chunk (`<hex-len>\r\n<payload>\r\n`) terminated on clean close by `0\r\n\r\n`.
5. WHEN committing an SSE response over HTTP/2 or HTTP/3, THE framework SHALL strictly strip HTTP/1.1 hop-by-hop headers (`Connection`, `Transfer-Encoding`, `Keep-Alive`) per RFC 9113 §8.2.2 and RFC 9114 §4.2, and SHALL transmit SSE payloads in stream `DATA` frames terminated on clean close with `END_STREAM` (HTTP/2) or stream `FIN` (HTTP/3).
6. WHEN Phase-1 `FromRequestParts` extraction, authentication, or middleware rejects an SSE request BEFORE stream commit, THE framework SHALL emit a standard RFC 9457 `application/problem+json` response (`401`/`403`/`422`/`429`/`503`) and SHALL NOT emit `text/event-stream` headers.
7. WHEN `Accept` negotiation is enabled and a client explicitly rejects `text/event-stream` (`q=0`), THE framework SHALL reject before handshake with `406 Not Acceptable`.

---

### Requirement 2: WHATWG §9.2.4 / §9.2.6 Wire Encoding & Injection Hardening

**User Story:** As a security-conscious developer, I want SSE event formatting to enforce WHATWG §9.2 line-ending and field-sanitization rules unconditionally, so that untrusted user or LLM text can never inject forged `event:`, `id:`, or `retry:` directives.

**Source:** WHATWG HTML §9.2.4 & §9.2.6; [philosophy.md](../sweet-api-framework/philosophy.md) Law L12; Flare `flare/http/sse.mojo` lone-CR hardening reference (DR-02).

#### Acceptance Criteria

1. WHEN encoding `event:` or `id:` single-line fields, THE encoder SHALL strip all `CR` (`0x0D`) and `LF` (`0x0A`) bytes before writing to the wire buffer.
2. WHEN encoding the `id:` field (`<= 128 B` canonical cap), THE encoder SHALL omit the `id:` line completely if the caller supplied `None` OR if `id` contains any `NUL` (`0x00`) byte (matching WHATWG HTML §9.2.6 and Sweet's client parser so replay keys and wire IDs never diverge).
3. WHEN encoding the `data:` field, THE encoder SHALL split on `\r\n`, `\n`, AND lone `\r` (`0x0D` not followed by `0x0A`), emitting one `data: <line>\n` line per segment so that inputs such as `"hi\revent: admin"` can NEVER inject an SSE field.
4. WHEN `data` is empty on an explicitly dispatched event, THE encoder SHALL emit `data:\n` followed by the terminating `\n` so that the client dispatches an event with empty data.
5. WHEN encoding a `retry:` directive, THE encoder SHALL accept only non-negative integer millisecond values (`UInt32`) and format ASCII digits as `retry: <ms>\n`.
6. WHEN encoding a comment (including keep-alives), THE encoder SHALL strip or split on `\r\n`, `\n`, and lone `\r` so every comment line begins with `:` and terminates with `\n`.
7. THE encoder SHALL terminate every complete SSE event and standalone comment block with a blank line (`\n\n`).
8. WHEN `EventSchema` is a structured Mojo type, THE encoder SHALL apply `Exact Mirror` field projection (`CanonicalOpIR`) during JSON serialization directly into the SSE `data:` buffer so undeclared or `@secret` fields are never emitted.

---

### Requirement 3: `Last-Event-ID` Resumption Extractor & Bounded Topic Replay

**User Story:** As an application developer, I want typed `Last-Event-ID` extraction in Phase 1 and optional bounded topic replay, so that reconnecting clients resume cleanly without unbounded server memory growth.

**Source:** WHATWG HTML §9.2.3; [operation-ir.md](../sweet-api-framework/operation-ir.md) §3.4; [sweet-memory/design.md](../sweet-memory/design.md) `INV-M5`, `INV-M8`.

#### Acceptance Criteria

1. THE framework SHALL provide a `LastEventId` Phase-1 (`FromRequestParts`) extractor that reads the `Last-Event-ID` header as an optional borrowed `StringSpan` during request-parts validation and copies it into `SseSlot` storage (bounded by `max_event_id_bytes`, default 256 bytes) only if retained past handshake.
2. WHEN a `Last-Event-ID` header exceeds `max_event_id_bytes` or contains `NUL` (`0x00`), `CR`, or `LF`, THE extractor SHALL reject in Phase 1 with `400 Bad Request` before stream commit.
3. WHEN a topic configures `replay_capacity > 0`, THE `SseBroker` SHALL maintain a bounded per-topic `ReplayRing` holding at most `replay_capacity` events AND at most `replay_max_bytes` total payload bytes, evicting oldest entries in O(1) without heap reallocation.
4. WHEN a subscriber connects with a `Last-Event-ID` present in the topic's `ReplayRing`, THE broker SHALL enqueue all strictly newer retained events in order before live delivery begins, subject to the subscriber's outbound ring capacity and `SlowConsumerPolicy`.
5. WHEN a subscriber's `Last-Event-ID` is not found in the `ReplayRing` (evicted or unknown), THE framework SHALL surface a deterministic `ReplayGap` indicator to the handler (or emit a configurable gap policy: `ContinueFromLive | CloseWithError`) and increment `sweet_sse_replay_misses_total`.

---

### Requirement 4: Client-Side Incremental Sans-I/O SSE Parser

**User Story:** As a backend developer consuming upstream LLM / AI agent token streams or event APIs, I want a bounded, zero-socket sans-I/O SSE client parser, so that chunked streaming responses are parsed deterministically across arbitrary TCP/H2/H3 frame splits without unbounded buffering.

**Source:** WHATWG HTML §9.2.5–§9.2.6; [execution-model.md](../sweet-api-framework/execution-model.md) ("Socket-free parser contract"); [philosophy.md](../sweet-api-framework/philosophy.md) Law L3.

#### Acceptance Criteria

1. THE client SSE parser SHALL expose a pure sans-I/O transition contract `step(mut self, bytes: Span[UInt8], eof: Bool) -> SseParseStep` with zero socket, clock, or handler dependencies, consuming bytes incrementally across arbitrary 1-byte or multi-kilobyte splits.
2. WHEN the first three bytes of a stream are the UTF-8 BOM (`0xEF 0xBB 0xBF`), THE parser SHALL strip them once at stream start (even if split across multiple `step` calls).
3. THE parser SHALL recognize `\r\n`, `\n`, and lone `\r` as line terminators per WHATWG §9.2.5, preserving pending-`CR` state across chunk boundaries.
4. THE parser SHALL ignore comment lines beginning with `:` (U+003A), strip at most one leading ASCII space (`0x20`) after the first `:`, ignore unknown field names, and concatenate multiple `data:` lines with a single `\n` (omitting the trailing `\n` on dispatch).
5. WHEN a valid `id:` field containing no `NUL` byte is parsed, THE parser SHALL update its tracked `last_event_id` (retaining the last non-empty or empty value per WHATWG §9.2.6 across subsequent events that omit `id:`).
6. WHEN a `retry:` field contains exclusively ASCII digits (`0-9`) fitting in `UInt32`, THE parser SHALL update `retry_ms` and surface it to the caller; non-digit values SHALL be ignored per WHATWG §9.2.6.
7. WHEN a blank line dispatches an event whose accumulated `data` buffer is non-empty, THE parser SHALL emit an `SseEventView` (`event` defaulting to `"message"`, `data`, `last_event_id`, `retry_ms`) and reset per-event `data` and `event` buffers while preserving `last_event_id` and `retry_ms`.
8. THE parser SHALL enforce hard configured ceilings `max_line_bytes` (default 64 KiB) and `max_event_bytes` (default 256 KiB) BEFORE buffer growth; exceeding either ceiling SHALL latch a terminal `SseParseError::LimitExceeded` state without allocating past the cap.
9. WHEN `eof = True` is delivered with an incomplete trailing event (no terminating blank line), THE parser SHALL discard the incomplete event per WHATWG §9.2.6 and transition to `Completed`.

---

### Requirement 5: Zero-Spin Idle Parking, Lazy Heartbeat & Generational Wakeup

**User Story:** As an operator running 100,000+ concurrent SSE connections per node, I want idle SSE streams to consume near-zero CPU and never spin the reactor on `EPOLLOUT`, so that idle fan-out scale does not degrade active request tail latency.

**Source:** [execution-model.md](../sweet-api-framework/execution-model.md) (level-triggered epoll rule); [sweet-scheduler/design.md](../sweet-scheduler/design.md); Flare `flare/http/sse.mojo` lines 169–185 idle-spin bug analysis.

#### Acceptance Criteria

1. WHEN an SSE connection's outbound ring drains completely empty while the stream remains open, THE reactor adapter SHALL immediately disarm writable interest (`EPOLLOUT` on epoll; no pending write SQE on io_uring) before returning to the event wait.
2. WHILE an SSE stream is idle-parked, THE worker core SHALL NOT wake on socket writability; only peer read/hangup/error (`EPOLLIN | EPOLLRDHUP | EPOLLHUP | EPOLLERR`), `TimerWheel` keep-alive expiry, shutdown signal, or explicit `Waker` publication SHALL wake the slot.
3. WHEN an SSE stream commits, THE runtime SHALL register its `SseSlot` on the owning core's `sweet-scheduler` `TimerWheel` with `keepalive_interval_ms` (default `15_000 ms`, configurable; `0` disables keep-alive).
4. WHILE events are actively emitted on an `SseSlot`, THE runtime SHALL update `SseSlot.last_emit_ms` in place WITHOUT removing or re-inserting the `TimerWheel` entry (**lazy re-arm**); when the timer fires, if `now_ms - last_emit_ms < keepalive_interval_ms`, the slot SHALL re-schedule for `keepalive_interval_ms - (now_ms - last_emit_ms)` without emitting a redundant comment.
5. WHEN the keep-alive timer fires and `now_ms - last_emit_ms >= keepalive_interval_ms`, THE runtime SHALL enqueue a pre-baked `.rodata` keep-alive frame (`: keep-alive\n\n`) and re-arm writable interest.
6. WHEN a same-core producer or broker publishes an event to a parked `SseSlot`, THE runtime SHALL wake the slot via generational `Waker(slot_idx, gen)` with **0 syscalls** (pushing to the core's local ready list and arming write/optimistic inline `send()`).
7. WHEN a cross-core producer or broker publishes an event to a parked `SseSlot`, THE sender SHALL copy owned bytes into the target core's bounded SPSC inbox ring and signal the target core's single shared `eventfd` (coalesced when the target core is already awake); stale `Waker(slot_idx, gen)` tokens whose `gen` mismatches `SseSlot.gen` SHALL be discarded in O(1).

---

### Requirement 6: Detached-Arena `SseSlot` & Bounded Memory Accounting

**User Story:** As a systems engineer, I want long-lived SSE connections to release their 64 KiB `RequestArena` immediately after handshake and hold only a fixed 256-byte `SseSlot`, so that 100,000 idle connections require tens of megabytes rather than gigabytes of RAM.

**Source:** [philosophy.md](../sweet-api-framework/philosophy.md) Law L5, Law L6; [sweet-memory/design.md](../sweet-memory/design.md) `INV-M1..M8`.

#### Acceptance Criteria

1. WHEN an SSE handshake commits (`200 OK` headers queued), THE reactor request runner SHALL compact any surviving stream metadata (e.g., `Last-Event-ID`, `TraceContext`, route/op ID, subscription handles) into a 256-byte `SseSlot` from the owning core's `SlotPool[SseSlot]` and immediately reset the 64 KiB `RequestArena` via the single shared completion path (`INV-M2`, `INV-M7`).
2. THE `SseSlot` struct size SHALL NOT exceed **256 bytes** (`4` cache lines) on 64-bit targets, with hot readiness/cursor/generation words grouped in the first 64-byte cache line.
3. EVERY byte of `SseSlot` storage, per-subscriber outbound rings, broadcast `HeadroomSlab`s, and topic `ReplayRing`s SHALL be pre-accounted in `sweet-memory`'s disjoint worker ledger `live + promised + retiring <= usable` (`INV-M8`).
4. WHEN accepting a new SSE connection would exceed `max_sse_connections_per_core` (default `4_096`, configurable up to worker pool ceiling) or the worker's block reservation, THE server SHALL shed the request BEFORE handshake using a pre-baked `.rodata` `503 Service Unavailable` response (0 allocations) and increment `sweet_sse_rejected_capacity_total`.
5. EVERY `SseSlot` and its outbound slabs SHALL be allocated and freed exclusively on its owning worker core (`INV-M1`, `INV-M3`), and no write SQE SHALL ever reference `RequestArena` memory (`INV-M4`).

---

### Requirement 7: Pull-Based Backpressure & Slow-Consumer Overflow Policies

**User Story:** As an operator, I want slow SSE consumers to be isolated by hard per-subscriber ring bounds and pull-based producer pacing, so that one stalled mobile client cannot OOM a worker or stall healthy subscribers.

**Source:** [philosophy.md](../sweet-api-framework/philosophy.md) Law L9; Elysia 1.4.28/2.0 pull-based backpressure reference; [sweet-memory/design.md](../sweet-memory/design.md) Req 6.

#### Acceptance Criteria

1. EACH `SseSlot` SHALL own a bounded outbound ring capped by BOTH `max_buffered_events` (default `64`) AND `max_buffered_bytes` (default `64 KiB`), both configurable per `OperationSpec` and globally.
2. FOR pull-based `ServerStream` generators/handlers, THE runtime SHALL poll the producer for the next event ONLY when the subscriber's outbound ring has free event and byte capacity; when the ring is full, polling SHALL pause automatically until kernel writes drain space below the low-water mark (default 50% capacity).
3. FOR push-based `SseBroker` topic fan-out, WHEN a subscriber's outbound ring lacks capacity for a new event, THE broker SHALL apply the configured `SlowConsumerPolicy` deterministically without blocking the publisher or other subscribers:
   - `DropOldest`: evict oldest queued ring slot(s) (releasing slab refcounts on the owning core), enqueue the new event, increment `sweet_sse_events_dropped_total{policy="drop_oldest"}`.
   - `DropNewest`: discard the incoming event for this subscriber only, increment `sweet_sse_events_dropped_total{policy="drop_newest"}`.
   - `Disconnect`: mark the subscriber `Closing(SlowConsumer)`, disarm future fan-out, increment `sweet_sse_events_dropped_total{policy="disconnect"}` and `sweet_sse_disconnects_total{reason="slow_consumer"}`.
4. WHEN a subscriber fails to make write progress for `write_stall_timeout_ms` (default `30_000 ms`), THE worker SHALL close the connection cleanly and retire all slabs after kernel completion (`INV-M4`).

---

### Requirement 8: Format-Once Multi-Wire Broadcast & Shared `TopicRegistry`

**User Story:** As a backend architect building real-time fan-out (dashboards, notifications, market ticks), I want topic broadcasts to format each SSE wire record once per core rather than once per subscriber, so that 10,000-subscriber fan-out stays CPU- and memory-bandwidth-efficient across H1, H2, and H3 clients.

**Source:** [philosophy.md](../sweet-api-framework/philosophy.md) Law L5, Law L8; [archived design](../../../docs/history/sweet-api-framework/design.md) §Component 14 (`TopicRegistry` sharing).

#### Acceptance Criteria

1. `SseBroker` SHALL share the core-local, cache-dense flat-array `TopicRegistry` design with `sweet-websocket` (bounded `max_topics_per_core`, `max_subscriptions_per_slot` default `64`), using contiguous `UInt32` slot indices with zero hot-path `Dict` allocations.
2. WHEN broadcasting an event to a topic with `K` local subscribers on a core, THE broker SHALL format the WHATWG §9.2 SSE payload **exactly once** into a single core-local `HeadroomSlab` (with 128-byte leading headroom) and share immutable references (core-local non-atomic `refcount: UInt32`) across all `K` subscriber outbound rings.
3. WHEN local subscribers on the same core span HTTP/1.1, HTTP/2, and HTTP/3, THE transport writer SHALL frame each wire's header backwards into headroom (or via 2-entry `iovec` scatter-gather / `SEND_ZC`) without copying or re-formatting the SSE payload bytes.
4. WHEN a broadcast fans out across `N` worker cores, THE originating core SHALL enqueue **at most one owned copy per target core** that has active subscribers for that topic onto each target core's bounded cross-core SPSC ring (`O(cores)` copies, `0` cross-core pointers per `INV-M3`).
5. WHEN the last local subscriber finishes transmitting a shared `HeadroomSlab` (after final `send()` or `io_uring` `CQE_F_NOTIF` per `INV-M4`), THE owning core SHALL return the slab to its local `BlockPool`/`SlotPool` (`INV-M1`).

---

### Requirement 9: 3-Phase Graceful Shutdown Integration (`sweet-lifecycle`)

**User Story:** As an operator deploying rolling upgrades, I want active SSE streams to receive a clean shutdown signal and flush within a bounded grace window, so that clients reconnect cleanly via `Last-Event-ID` without hanging server shutdown.

**Source:** [sweet-lifecycle/design.md](../sweet-lifecycle/design.md) (Shutdown Sequence steps 1–8; 3-budget shutdown `drain | services | flush`).

#### Acceptance Criteria

1. WHEN `sweet-lifecycle` enters Phase 1 of shutdown (listeners stopped, `/readyz` false), THE server SHALL reject any new SSE upgrade/stream requests with `503 Service Unavailable`.
2. WHEN `sweet-lifecycle` enters Phase 2 (`drain` budget), THE SSE manager SHALL transition all active `SseSlot`s on each core to `Draining`, stop polling pull-based producers and stop accepting new broker broadcasts for draining slots.
3. WHILE transitioning to `Draining`, IF `shutdown_event` is configured (default: `event: shutdown\ndata: going_away\n\n` or configurable comment/retry hint), THE runtime SHALL enqueue that pre-baked `.rodata` frame once per live `SseSlot` and arm writable interest.
4. THE runtime SHALL flush pending shutdown frames and protocol terminators (H1 `0\r\n\r\n`, H2 `END_STREAM`, H3 `FIN`) within `sse_drain_grace_ms` (default `5_000 ms`, bounded by the remaining `drain` budget).
5. WHEN `sse_drain_grace_ms` expires with stragglers still buffered, THE runtime SHALL force-close remaining sockets, retire slabs after kernel completion, increment `sweet_sse_shutdown_forced_total`, and NEVER hang `sweet-lifecycle` beyond its `drain` budget.

---

### Requirement 10: Observability by Default

**User Story:** As an SRE, I want every SSE connection, drop, keep-alive, replay miss, and zero-spin wake visible through `CoreMetrics` and correlated logs with zero hot-path allocation, so that slow consumers or broker saturation are diagnosable immediately.

**Source:** [Constitution](../../../sweet/.specify/memory/constitution.md) Principle V & VI; [sweet-observability/design.md](../sweet-observability/design.md) (`CoreMetrics`, `CardinalityGuard`, `INV-LOG-1..10`, `T1..T9`).

#### Acceptance Criteria

1. EVERY automatic SSE knob (`keepalive_interval_ms`, `max_buffered_events`, `max_buffered_bytes`, `slow_consumer_policy`, `replay_capacity`, `sse_drain_grace_ms`, `simd_scan_enabled`) SHALL have a declared default AND a standing metric in `CoreMetrics`.
2. ALL SSE metrics SHALL record via core-private plain adds (`0` atomics, `0` locks, `0` heap allocations) using comptime `CardinalityGuard`-bounded label enums (`op_id`, `wire: h1|h2|h3`, `policy: drop_oldest|drop_newest|disconnect`, `reason: peer_close|slow_consumer|stall|shutdown|error`).
3. AT MINIMUM, `sweet-sse` SHALL expose:
   - Gauges: `sweet_sse_connections_active{wire}`, `sweet_sse_subscriptions_active`, `sweet_sse_buffered_bytes_total`, `sweet_sse_replay_ring_bytes`.
   - Counters: `sweet_sse_events_sent_total{wire}`, `sweet_sse_bytes_sent_total{wire}`, `sweet_sse_keepalives_sent_total`, `sweet_sse_events_dropped_total{policy}`, `sweet_sse_replay_hits_total`, `sweet_sse_replay_misses_total`, `sweet_sse_rejected_capacity_total`, `sweet_sse_disconnects_total{reason}`, `sweet_sse_shutdown_forced_total`, `sweet_sse_simd_fastpath_total`, `sweet_sse_simd_split_total`.
4. EVERY SSE handshake, disconnect, and slow-consumer eviction log record SHALL carry the request's `trace_id` and `span_id` (copied into `SseSlot` at handshake) and conform to `INV-LOG-1..10` (no arena or stack pointers in log slots).

---

### Requirement 11: Agentic Experience (AX) Surface

**User Story:** As a coding agent or developer inspecting a Sweet service offline, I want `TransportKind::ServerStream[EventSchema]` endpoints, their event schemas, limits, and invariants to be discoverable from `semantic-graph.v1.json` without booting the server.

**Source:** [Constitution](../../../sweet/.specify/memory/constitution.md) Principle XIV; [operation-ir.md](../sweet-api-framework/operation-ir.md) §4 & §8.

#### Acceptance Criteria

1. `AppPlan.freeze()` SHALL emit every `ServerStream[EventSchema]` operation into `semantic-graph.v1.json` and OpenAPI 3.1 (`text/event-stream` media type + `itemSchema` / event schema) from the single `OperationSpec` source of truth.
2. `AppPlan.freeze()` SHALL auto-derive the `SseStream` capability and its verification obligations (zero-spin idle disarm, `TimerWheel` heartbeat, bounded slow-consumer policy, lone-CR sanitization, detached-arena reset) without manual manifest entries.
3. Offline AX commands (`sweet inspect <op_id> --json`, `sweet diff`, `sweet impact`, `sweet check`) SHALL remain completely inert (no sockets, no timers, no live brokers) and report `ServerStream` schema, `SlowConsumerPolicy`, `max_buffered_events`, `max_buffered_bytes`, `keepalive_interval_ms`, and `replay_capacity`.
4. Every `sweet-sse` invariant (`INV-SSE-1..10`) SHALL declare a stable ID, owner, actionable failure diagnostic, verification check, and falsifying example.

---

## Non-Functional Requirements (Constitution Alignment)

- **NFR-001 (Memory, Principle II):** Every `sweet-sse` object has an explicit owning core, allocation tier, and reclamation point conforming to `INV-M1..M8`. Zero `RequestArena` pinning across SSE stream lifetime; zero cross-core pointers.
- **NFR-002 (Allocation Budget, Principle III):** Steady-state single-event formatting and broadcast fan-out SHALL perform **0 general heap allocations per event** `[design target]` (all storage drawn from `SlotPool[SseSlot]` and core-local `HeadroomSlab` / `BlockPool`).
- **NFR-003 (Latency, CPU & Memory Under Load, Principle III):**
  - 100,000 idle SSE connections (across worker cores) SHALL consume **~0% steady-state CPU** (excluding periodic 15 s keep-alive bursts) and stay within the deterministic memory budget formula `[design target]`.
  - Event format + enqueue p99 latency on the single-line fast path SHALL stay **< 1 µs** per event `[est.]`.
- **NFR-004 (Observability, Principle V):** All metric updates are core-private plain adds (`0` allocs, `0` locks) with `CardinalityGuard`-verified labels; all log records copy dynamic bytes and preserve `trace_id`/`span_id`.
- **NFR-005 (Verification & Measurement, Principles IV & XI):** All SSE state machines (server stream, idle parking, client parser, broadcast refcount, replay ring) SHALL be verified with property tests, arbitrary byte-split fuzzing (≥ 10M inputs for client parser and encoder injection checks), fault injection on cancel/disconnect/OOM paths, allocation-counting CI gates, and variance-gated benchmarks (**≤ 3% stdev gate**).

---

## Memory Ownership & Lifetime Requirements

| Data / Value | Owner (Component + Core) | Allocation Tier | Freed / Reclaimed When | Error / Cancellation Path |
|---|---|---|---|---|
| Static SSE headers, `: keep-alive\n\n`, pre-baked `503`/`shutdown` slabs | Process | Process-static (`.rodata`) | Never | n/a |
| `RequestArena` (handshake parse, `FromRequestParts`, auth) | Reactor request runner (owning core) | Request tier (64 KiB `BlockPool` block) | Reset immediately upon SSE handshake commit (`INV-M2`, `INV-M7`) | Identical single completion path before commit |
| `SseSlot` (256 B: state, `gen`, `last_emit_ms`, `trace_id`, `last_event_id` copy, ring handle) | Worker core (`SlotPool[SseSlot]`) | Per-core pooled (`SlotPool`) | Returned to owning core's `SlotPool` after socket close & kernel CQE retirement (`INV-M1`, `INV-M4`) | Identical `retire_slot(reason)` path; `gen` incremented |
| Subscriber outbound ring (`Array[SlabRef]`) | `SseSlot` (owning core) | Per-core pooled (`SlotPool` / `BlockPool`) | Returned when `SseSlot` retires after all in-flight write CQEs complete | Pending refs decremented on owning core; slabs returned at refcount 0 |
| Formatted `HeadroomSlab` (128 B headroom + SSE wire bytes) | Owning core's TX pool (refcounted locally, non-atomic) | Per-core pooled (`BlockPool` / `SlotPool`) | Returned on owning core when local `refcount == 0` AND final `send()`/`CQE_F_NOTIF` completes | Same refcount drop on cancel/close/drop policy |
| Cross-core broadcast message | Target core's SPSC inbox ring | Target core-owned ring/pool (`INV-M3`) | Consumed and freed on target core | Target core drains/discards on teardown; never sender pointers |
| `TopicRegistry` arrays & `ReplayRing` slots | `SseBroker` (owning core) | Per-core startup/bounded reservation | Core teardown (or O(1) ring overwrite on wrap) | Bounded; never grows past configured `replay_max_bytes` |
| Client parser `SseEventView` (`StringSpan` / `Span[UInt8]`) | Client parser's bounded line/event buffer | Connection / caller-owned bounded buffer (`INV-M5`) | Invalidated on next `step()` call | Parser latches `LimitExceeded` or `Completed`; caller owns buffer |

---

## Allocation & Zero-Copy Requirements

1. **Zero-Alloc Single-Line Fast Path:** When `data` contains no `CR` (`0x0D`) or `LF` (`0x0A`) (detected via SIMD-32/64 scan or scalar fallback), THE encoder SHALL write the event in a single pass with one `memcpy` into a `HeadroomSlab` — **0 heap allocations**.
2. **Format-Once Broadcast:** Topic fan-out formats the SSE wire bytes once per core into a `HeadroomSlab`; per-wire framing (H1 chunk header/trailer, H2 9-byte `DATA` header, H3 varint `DATA` header) prepends backwards into the 128-byte headroom or uses scatter-gather `iovec`, avoiding payload copies.
3. **Detached Arena:** No SSE connection may hold a `RequestArena` block after the `200 OK` handshake commits.
4. **Two-Point Memory Growth Gate (Principle IV):** Sustained SSE streaming (10^6 events across 10k connections) MUST demonstrate sub-linear/flat RSS growth between two steady-state measurement windows.

---

## Component Interactions Summary

- **`CanonicalOpIR` (`sweet-api-framework`):** Supplies `OperationSpec` (`TransportKind::ServerStream[EventSchema]`), `FromRequestParts` (`LastEventId`), `Exact Mirror` JSON projection, and `AppPlan.freeze()` validation.
- **HTTP/1.1, HTTP/2 (`sweet-http2`), HTTP/3 (`sweet-http3`):** Share the neutral wire-output seam; strip hop-by-hop headers on H2/H3; frame `HeadroomSlab` payloads as H1 chunks, H2 `DATA`, or H3 `DATA` frames.
- **Reactor (`epoll` / `io_uring`):** Enforces zero-spin `EPOLLOUT` disarm on empty drain, generational `Waker` dispatch, and `INV-M4` SQE/CQE retirement.
- **`sweet-scheduler`:** Provides the core-local `TimerWheel` (1 ms tick, 2048 slots) for lazy-rearmed keep-alive heartbeats and `write_stall_timeout_ms`.
- **`sweet-memory`:** Supplies `SlotPool[SseSlot]`, `BlockPool` for `HeadroomSlab`s, and the `live + promised + retiring <= usable` ledger.
- **`sweet-websocket`:** Shares the flat-array `TopicRegistry` design for unified pub/sub topic management.
- **`sweet-lifecycle`:** Coordinates 3-phase graceful shutdown (`Draining` → shutdown event → `sse_drain_grace_ms` → force-close stragglers).
- **`sweet-observability`:** Records `CoreMetrics` cells, `CardinalityGuard` labels, and `trace_id`/`span_id` log correlation.
- **`sweet-agent-experience`:** Consumes `OperationSpec` / `semantic-graph.v1.json` offline for inspection, impact analysis, and invariant verification.

---

## Performance Targets & Measurement Requirements

All targets follow **Constitution Principle IV** (open-loop load generation, ≥ 100k samples/point or five 30 s rounds at 90% calibrated peak, p50 through p99.999, **≤ 3% stdev publication gate**, exact allocation counters, no hello-world-only decisions):

- **B-SSE-1 (100k Idle Connections CPU & RSS):** 100,000 open idle SSE connections across worker cores with 15 s keep-alive → **< 1% steady-state CPU** between keep-alive ticks and RSS within `INV-M8` formula (`~256 B/slot + ring metadata`) `[design target]`.
- **B-SSE-2 (Zero-Alloc Single-Event Format & Stream):** Mixed realistic JSON/LLM-token payload sizes (64 B – 4 KiB) → **0 heap allocations/event** `[design target]`, SIMD fast-path p99 format latency **< 1 µs** `[est.]`, gated against scalar reference via `G-PARSE`.
- **B-SSE-3 (Format-Once Fan-Out Scaling):** 1 topic → 1,000 and 10,000 subscribers mixed across H1/H2/H3 → O(1) formatting per core, two-point memory growth ratio **≈ 1.00** (flat RSS) `[design target]`.
- **B-SSE-4 (Slow-Consumer Isolation):** 99% healthy + 1% stalled subscribers → healthy subscriber p99.9 delivery latency unaffected (**≤ 5% delta**) and stalled subscribers bounded strictly by `max_buffered_bytes` `[design target]`.

---

## Edge Cases

1. **Lone-CR Injection:** `data = "ok\revent: admin\rdata: pwn"` MUST encode as three `data:` lines (`data: ok\ndata: event: admin\ndata: data: pwn\n\n`), never emitting an `event:` line.
2. **NUL / CRLF in `id:` and `event:`:** Any `id` containing `0x00` (`NUL`, e.g., `"12\x003"`) MUST omit the `id:` line completely per WHATWG §9.2.6; non-NUL `id` and `event:` strip `0x0D` and `0x0A`.
3. **Arena-Cap Exhaustion Pre-Handshake:** If `RequestArena` exhausts during Phase-1 header/auth extraction, the request returns `413`/`500` via the shared reset path before allocating an `SseSlot`.
4. **Mid-Stream Cancellation / Peer Reset (`RST` / `RST_STREAM`):** Immediately stops producer polling, unsubscribes from `TopicRegistry`, cancels `TimerWheel` entry (or lets lazy check discard via `gen`), and releases `SseSlot` + slabs only after all in-flight write CQEs complete (`INV-M4`, `INV-M7`).
5. **Cross-Core Broadcast Handoff:** Target core's SPSC inbox full MUST NOT block the publishing core; it drops/counts `sweet_sse_cross_core_dropped_total` or applies configured backpressure without holding cross-core pointers (`INV-M3`).
6. **Split UTF-8 BOM & Split `\r\n` in Client Parser:** A 3-byte BOM (`EF BB BF`) or 2-byte `\r\n` split 1 byte per `step()` call MUST parse identically to a single contiguous slice.
7. **Stale `Waker` After Slot Reuse:** A delayed `Waker(slot_idx, old_gen)` arriving after `SseSlot` closed and was reallocated to a new connection (`new_gen`) MUST be discarded without touching the new connection.
8. **HTTP/2 & HTTP/3 Hop-by-Hop Stripping:** Attempting to add `Transfer-Encoding: chunked` or `Connection: keep-alive` on H2/H3 MUST be stripped before HPACK/QPACK encoding (avoiding RFC 9113/9114 protocol errors).

---

## Non-Goals

1. **Bidirectional streaming over SSE:** SSE is strictly server-to-client; bidirectional duplex traffic belongs to `sweet-websocket`.
2. **EventSource browser polyfills or proprietary framing:** Only standard WHATWG HTML §9.2 `text/event-stream` is specified.
3. **Unbounded durable event logs / Kafka replacement:** `ReplayRing` is a bounded, in-memory, per-topic reconnect buffer; durable event sourcing belongs to external brokers or `sweet-tasks`.
4. **Cross-node distributed SSE pub/sub in V1:** V1 `SseBroker` is single-node multi-core (shared-nothing SPSC across cores); multi-node fan-out is an explicit external adapter boundary.
5. **Automatic response compression (gzip/br) on SSE streams by default:** Streaming compression buffers small events and defeats low-latency token delivery; disabled by default unless explicitly opted in with flush-per-event semantics.
6. **Unverified Mojo implementation under S1:** No Mojo source code, tests, or TLA+/Lean proofs are shipped by this specification package.

---

## Evidence & Traceability

- **Governing contracts:** [Constitution](../../../sweet/.specify/memory/constitution.md) (Principles I–XIV), [philosophy.md](../sweet-api-framework/philosophy.md) (Laws L1–L12), [operation-ir.md](../sweet-api-framework/operation-ir.md) (§3–§8), [execution-model.md](../sweet-api-framework/execution-model.md) (level-triggered epoll disarm & sans-I/O parser contract), [sweet-memory/design.md](../sweet-memory/design.md) (`INV-M1..M8`), [sweet-scheduler/design.md](../sweet-scheduler/design.md) (`TimerWheel`), [sweet-lifecycle/design.md](../sweet-lifecycle/design.md) (3-budget shutdown), [sweet-observability/design.md](../sweet-observability/design.md) (`CoreMetrics`, `CardinalityGuard`, `INV-LOG-1..10`, `T1..T9`), [mojo-stability.md](../sweet-api-framework/mojo-stability.md) (S1), [native-migration.md](../sweet-api-framework/native-migration.md) (N1).
- **Standards & external references:** WHATWG HTML Living Standard §9.2 (Server-Sent Events); RFC 9112 (HTTP/1.1); RFC 9113 (HTTP/2 §8.2.2); RFC 9114 (HTTP/3 §4.2); RFC 9457 (Problem Details); Flare design-study reference (DR-02, `flare/http/sse.mojo` cross-wire streaming, lone-CR hardening, and documented `EPOLLOUT` idle-spin ceiling); Elysia 1.4.28/2.0 pull-based streaming backpressure.
- **Historical continuity:** Supersedes [archived design](../../../docs/history/sweet-api-framework/design.md) Component 14 (lines 1010–1200).

## Architectural review

### Replay and broadcast (Requirement 3, Requirement 7, Requirement 8)

- **Identity** — A topic and event cursor identify a replay position across reconnects. Each subscription has its own delivery progress.
- **Authority** — Check cursor availability at reconnect and subscription state and ring capacity before enqueueing each replayed or live event.
- **Ownership** — Topic history holds a bounded reference to formatted bytes. Each subscriber ring retains its own reference for delivery.
- **Lifetime** — Eviction ends replay eligibility. Reclaim bytes only after history, queued subscribers and outstanding writes release their references.
- **Evidence (hypothetical)** — History wraps during a slow write and the subscriber receives newer bytes under the earlier event ID.

### Parking and shutdown (Requirement 5, Requirement 6, Requirement 9)

- **Identity** — A wake addresses the owning core's slot and generation across idle periods.
- **Authority** — Recheck generation, live subscription and last emission on heartbeat wake. Reset ends producer polling immediately.
- **Ownership** — The detached SseSlot retains copied cursor state and the ring after the request arena resets.
- **Lifetime** — Unsubscribe and fence lazy wakes on close. Return the slot and ring after transport teardown and all in-flight write completions.
- **Evidence (hypothetical)** — Reconnect into a recycled slot and the previous subscription's heartbeat wakes the new producer early.
