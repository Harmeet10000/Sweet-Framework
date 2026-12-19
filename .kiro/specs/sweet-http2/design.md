# Design: Sweet HTTP/2

[Architectural review](requirements.md#architectural-review)

**Status:** Normative architecture design; implementation held by S1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`.
**Authority:** Sweet Constitution; [Requirements](requirements.md); [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Execution Model](../sweet-api-framework/execution-model.md); [Sweet Memory](../sweet-memory/design.md).
**Protocol scope:** RFC 9113, RFC 7541 HPACK, RFC 8441 Extended CONNECT.

## 1. Overview

Sweet HTTP/2 is a pair of protocol-only byte engines surrounded by explicit runtime adapters. The server and client engines are deterministic over input bytes, EOF, connection state, and explicitly supplied events. They do not perform socket I/O, allocate through a hidden heap, dispatch application routes, or own TLS. The listener, per-core reactor, and `CanonicalOpIR` adapter supply those capabilities.

The selected architecture combines:

- One-listener dispatch from HTTP/1.1, cleartext H2 prior knowledge / configured `h2c` Upgrade, or TLS ALPN `h2`.
- Strict RFC 9113 framing and HTTP semantics; HPACK state remains connection-local and bounded.
- A `ConnectionArena` circular HPACK table, direct static-table descriptors, and a table-driven Huffman fast path.
- Request stream scheduling and `PendingSlot` cancellation connected to the existing memory and execution contracts.
- Immutable shared body slabs with per-stream frame headers, fair flow control, tick-coalesced writes, and bounded admission.
- A security gate that prevents unaudited TLS or foreign runtime code from becoming a hidden dependency.

The design is not an implementation authorization. S1 holds all Mojo implementation until the required API and transitive dependency marker inventory is complete and reviewed.

## 2. Boundaries and Component Interactions

```text
Linux listener / reactor (one connection owner per core)
    ├── cleartext 24-byte preface peek ──┬── HTTP/1.1
    │                                    └── H2 prior knowledge / h2c
    ├── TLS adapter + ALPN "h2" ─────────── H2
    └── configured HTTP/1.1 Upgrade ────── H2
                                             │
                                    sweet.http.wire
                                             │
                                  H2 sans-I/O byte driver
                                    ├── frame state machine
                                    ├── HPACK codec / header validator
                                    ├── flow-control and stream state
                                    └── output intents
                                             │
                                   CanonicalOpIR adapter
                         ┌───────────────────┼─────────────────┐
                      Unary            ServerStream           Duplex
                         │                   │                    │
                   Sweet handler       SSE/shared slabs     sweet-websocket
```

### 2.1 Ownership boundaries

1. **Linux runtime:** owns file descriptors, readiness, socket read/write windows, absolute deadlines, bounded event turns, and Tier-1 kernel submissions. One worker mutates a connection.
2. **TLS adapter:** calls the private `TlsProvider` boundary after its security gate. It owns record I/O and handshake progression, not H2 frames or routing. External edge TLS termination is a separately configured deployment mode.
3. **H2 protocol driver:** owns no descriptor, clock, route table, handler, application codec, or socket. It consumes caller-provided bytes and emits deterministic protocol output intents.
4. **`sweet.http.wire`:** owns only transport-neutral request/response field representations, protocol selection outcomes, and framing interfaces shared across versions. It imports neither the HTTP/1.1 nor HTTP/2 package.
5. **Framework adapter:** converts complete H2 request metadata into the existing frozen `CanonicalOpIR`, then runs the existing extraction, middleware, operation, `Outcome`, and response path.
6. **`sweet-memory`:** supplies the existing arenas, block/slot pools, and ownership rules. HTTP/2 introduces no allocator primitive.

The H2 layer may map validated header slices into the neutral wire representation. A `StringSpan` or `Span[UInt8]` remains valid only for the lifetime of its owning input slab or `ConnectionArena` epoch. Any value that survives the relevant epoch is copied into storage charged to the receiving tier.

## 3. Sans-I/O Driver and State Machines

### 3.1 Step contract

The server and client expose the same conceptual `step(state, bytes, eof)` contract. A step:

- consumes no more than the offered `Span[UInt8]` and returns a `consumed` count in `[0, bytes.length]`;
- reports `NeedInput`, one complete protocol event, one or more bounded output intents, or one typed terminal/stream error;
- retains only explicitly owned partial frame/header state in its connection state;
- never reads time, calls a socket, routes an operation, allocates unbounded storage, or guesses a boundary;
- preserves `bytes[consumed:]` with the caller for immediate subsequent processing.

EOF is applied after all available bytes have been offered, including any retained suffix. EOF between frames may be normal connection closure; EOF inside the preface, frame header, frame payload, or header block is truncation. A completed request is immutable until its caller explicitly advances or retires it.

### 3.2 Server connection phases

| Phase | Accepted input | State retained | Output / transition | Failure |
|---|---|---|---|---|
| `AwaitPreface` | Exact client preface, segmented arbitrarily | At most 24 bytes and bounded deadline | On exact match, consume it and enter `SettingsExchange` | Mismatch is returned to listener for H1 replay; EOF/incomplete deadline is terminal |
| `SettingsExchange` | Client preface followed by legal initial frames | First-settings state and peer settings | Emit server SETTINGS, including required bounds and CONNECT setting only when enabled | Invalid first frame/settings produce RFC-scoped error |
| `Open` | Complete frames and permitted extensions | Frame cursor, HPACK state, stream table, flow credit | Emit request/response events and output intents | Frame, compression, or stream error at RFC-required scope |
| `Draining` | Control frames and already-active stream traffic | GOAWAY phase, last processed stream ID, absolute drain deadline | Reject new streams; continue eligible streams | Deadline cancels remaining work and retires once |
| `Closing` | Only protocol input allowed by close rules | Close reason and outstanding I/O leases | Send bounded terminal output if possible, then retire | No resynchronization or new application work |

### 3.3 Client connection phases

| Phase | Accepted input | State retained | Output / transition | Failure |
|---|---|---|---|---|
| `AwaitServerSettings` | Server preface and initial settings | Peer setting snapshot and ACK state | Emit client preface and SETTINGS, with push disabled | Invalid preface/settings terminate connection |
| `Open` | Frames, response headers, DATA and stream resets | Stream correlation, HPACK, credits | Deliver complete events, emit fair writes and control ACKs | Stream-local errors remain isolated |
| `GoAway` | GOAWAY and active responses | Last accepted stream ID and retry eligibility | Classify per CLI-08 | Uncertain requires replay_safe, never repeat completed streams |
| `Closing` | Close-only input | Connection generation and outstanding buffers | Retire resources after leases complete | Late events are discarded by generation check |

### 3.4 Frame parser

The parser maintains an explicit phase (`FrameHeader`, `FramePayload`, `HeaderBlockContinuation`, `Rejected`) and at most one in-progress frame. It first validates the nine-byte header, stream ID, length, flags, and type-specific constraints; only then does it expose the payload to a frame handler. For DATA and HEADERS, payload slices remain tied to the input slab. For HPACK, partial integer/string state and bounded table references are retained across calls.

A header block cannot be interleaved with another frame before its terminal HEADERS/CONTINUATION flag. The parser counts continuation frames and rejects at the configured maximum. A malformed frame latches one disposition; the parser does not scan for the next apparent frame header.

### 3.5 Stream state & Parity-Shifted `StreamSlab`

Each stream has independent request/response state, send and receive windows, half-close flags, reset reason, generation, and operation continuation. Active streams live in a fixed-capacity, core-local **parity-shifted `StreamSlab`** carved from `SlotPool` (adapted from Flare `flare/http2/stream_slab.mojo` and hardened for `INV-M8`):
- **Parity-shifted index:** `_slot(sid) = (sid >> 1) & (CAP - 1)` so odd client-initiated (or even server-initiated) stream IDs utilize 100% of the power-of-two ring rather than leaving half the slots dead.
- **Parallel `fast_sid` tag array (no `Optional[LargeStruct]`):** Stores plain stream state alongside an `Array[Int32, CAP]` owner-tag array (`-1 = empty`) to avoid large `Optional` tag/move overhead, and **forbids any unbounded overflow `Dict`** (`MAX_CONCURRENT_STREAMS` is strictly bounded at slab capacity per `INV-M8`).
- **O(1) `SIMD[DType.uint64, 4]` readiness bitmask:** Replaces linear `ready: List[Int]` scans/shifts with a 256-bit readiness mask (`cttz` lowest-ready selection + round-robin cursor) and lazy `_settle()` summary deltas; all handles carry `(slot_idx, gen)` instead of unchecked `unsafe_origin_cast` references (`INV-M5`).

State transitions are checked against the endpoint role and RFC rules before mutation. `RST_STREAM` terminates only its addressed stream. If its handler is parked, the connection owner immediately advances that stream's generational `Cancel` to `Abort(PeerClosed)`. Cleanup follows the common request completion path; sibling streams remain live. A late completion carrying an old stream generation is discarded without touching a reused slot.

## 4. Listener Dispatch, `h2c`, and TLS

### 4.1 Cleartext dispatch

The single TCP listener holds a bounded 24-byte prefix while comparing it byte-for-byte with the RFC 9113 client connection preface. Matching is incremental across reads. On the first mismatch, all bytes consumed for comparison are replayed in original order to the HTTP/1.1 parser; no byte is lost or duplicated. An incomplete prefix is not treated as H2 until all 24 bytes match. A bounded deadline prevents a client from parking a connection indefinitely with a prefix fragment.

Prior-knowledge H2 is the default cleartext H2 entry. When explicitly enabled, RFC 9113 §3.2 Upgrade is parsed by the H1 path, including validation and application of the `HTTP2-Settings` header, and transitions only after the valid `101` response point. The H1 request becomes H2 stream 1 as defined by the RFC; buffered bytes after the upgrade request are then passed to the H2 driver exactly once. Invalid upgrade attempts receive an H1 rejection and are never reinterpreted as prior-knowledge H2.

An edge-proxy `h2c` backend is explicit configuration, not an implicit trust mode. The listener can bind a dedicated private address/port or use an explicit allowed-peer policy. Forwarded identity/protocol metadata is ignored unless the source peer is trusted under that policy, and accepted metadata has bounded size and a declared canonicalization rule. No TLS claim is made for this hop.

### 4.2 TLS and ALPN

When the reviewed `TlsProvider` is available, the TLS adapter selects the H2 driver only for ALPN `h2`. It supplies decrypted application bytes and receives encrypted output through its own bounded record path. No TLS state is added to the H2 sans-I/O connection machine.

The TLS provider and all of its transitive APIs remain held while S1 marker review, Wycheproof/CAVP coverage, constant-time audit, and secret-lifetime review are incomplete. A request to enable TLS-backed H2 during the hold fails closed with `SW302 unsupported_capability`. A separately configured edge-proxy `h2c` service may be available even while TLS remains held; one capability does not imply the other.

After the TLS gate is cleared, Linux `kTLS` is an optional bulk record optimization. It is capability-probed and measured; record semantics and H2 correctness remain identical when it is unavailable. The adapter reports `SW302` rather than selecting a foreign TLS implementation.

### 4.3 Neutral package layering

`sweet.http.wire` defines neutral field/value views, request framing policy, response framing policy, and dispatch decisions. H1/H2/H3 own protocol-specific encodings and may adapt to the neutral types. The dependency direction is one-way from protocol packages to the neutral layer and from framework adapters to `CanonicalOpIR`; there is no `http` ↔ `http2` import cycle.

## 5. Frames, Settings, and Protocol Policy

The implementation follows RFC 9113 frame definitions and state restrictions. Frame length is verified before payload access. Unknown frame types are ignored only where the RFC permits; unknown critical behavior and invalid sequencing fail closed. SETTINGS changes are validated before they change live limits. ACK state is tracked so duplicates, unexpected ACKs, and flood behavior are explicit.

### 5.1 Push removal

Server push is absent from the application and serializer model. The server never generates `PUSH_PROMISE` and does not create promised-stream slots. A client communicates `SETTINGS_ENABLE_PUSH = 0`. A server does not send this client-only setting where the RFC forbids it; the server's behavior is still unconditionally push-disabled. If a client receives `PUSH_PROMISE`, it emits `RST_STREAM(REFUSED_STREAM)`, increments `h2_push_promise_rejected_total`, drops the promise state, and never dispatches it.

### 5.2 Extended CONNECT

The server advertises `SETTINGS_ENABLE_CONNECT_PROTOCOL = 1` only after the RFC 8441 path is enabled and the `sweet-websocket` capability is available. The framework validates `:method`, `:protocol`, `:scheme`, `:authority`, `:path`, uniqueness/order, and the route's `Duplex` capability before allocating WebSocket framing state.

For `:protocol = websocket`, the H2 stream is an adapter into the existing `sweet-websocket` framing/lifecycle logic. H2 DATA payloads are passed as scoped segments; outbound WS bytes are framed by the existing WS subsystem, then split into H2 DATA according to flow credit and frame-size limits. Stream reset, half-close, close code, and backpressure remain owned by their respective stream states. Unsupported protocols are rejected by policy and do not silently become ordinary CONNECT.

### 5.3 Error scope

The parser and adapter distinguish connection protocol errors, connection compression errors, stream protocol errors, application failures, and cancellation. Each maps through a closed error table to the RFC-required GOAWAY/RST disposition or `CanonicalOpIR` response. A connection error is not disguised as an HTTP response; an application failure is not escalated to a connection failure without protocol reason.

## 6. HPACK and Header Validation

### 6.1 Dynamic table

Each connection owns one bounded HPACK dynamic table in its `ConnectionArena`. The default maximum is 4 KiB `[design]`; configured table capacity may be smaller and cannot exceed the advertised/peer-permitted setting. The table uses a circular byte region plus a fixed-capacity descriptor ring containing each entry's name/value offsets, lengths, and RFC entry-size accounting. Insert copies validated bytes into reserved table storage, wraps at the end, and evicts oldest entries until the RFC capacity rule is satisfied. An entry larger than the current capacity empties the table as required.

Insert and eviction perform no general-heap allocation. When byte ranges wrap, the descriptor resolves the value as one or two bounded slices; if downstream storage requires contiguity, the bounded field is copied once into the request tier after all limits have passed. Dynamic references are valid only within the owning connection epoch. SETTINGS-driven capacity reduction evicts deterministically before later decoding.

### 6.2 Static table and Huffman

The 61 RFC 7541 static entries are immutable process-lifetime descriptors. An index lookup directly yields the known header identity plus static name/value slices, where available. It does not allocate a `String`, normalize a copy, or hash a name. The descriptor preserves exact static values and still participates in duplicate, pseudo-header, and semantic validation.

Huffman decoding uses a 256-entry 8-bit root fan-out table (`(sym << 8) | clen`) for 5–8 bit codes and a left-aligned canonical limit search for 9–30 bit codes (adapted from Flare `hpack_huffman_simd.mojo`), **anchored in immutable process-static `.rodata` spans** (avoiding Mojo 1.2's ~1.5 KiB per-call `materialize` stack copy across every header!) with **branchless 64-bit bulk accumulator refill** (`UInt64` load + `byte_swap`, consuming up to 56 bits/refill) writing directly into bounded `RequestArena` output pointers (`Result[Int, HuffmanErr]`, zero `List[UInt8]`). The scalar implementation is the correctness reference. Invalid EOS symbols, excess padding, truncated codes, or output exceeding the remaining field-section budget fail before materialization. The design target is 3–4× scalar decode throughput `[design]`; no speedup is claimed until measured.

### 6.3 Field validation and header policy

One 256-byte comptime byte-class lookup table classifies valid RFC 9113 field-name and field-value bytes. The field parser uses the same table for inbound requests, inbound responses, and outbound headers. It rejects uppercase field names, invalid control bytes, malformed pseudo-headers, pseudo-headers after regular fields, duplicates where prohibited, and missing required request/response pseudo-header sets.

Inbound `Connection`, `Keep-Alive`, `Transfer-Encoding`, `Proxy-Connection`, and `Upgrade` fields are rejected as malformed H2 fields. `TE` is accepted only with the token `trailers`; it is never forwarded as a general hop-by-hop field. The H2 serializer refuses these fields rather than stripping them after output has been committed. When translating a trusted upstream H1 request, the H1 adapter removes hop-by-hop fields before creating the neutral H2 representation and preserves only allowed `TE: trailers`.

`MAX_FIELD_SECTION_SIZE` defaults to 8 KiB `[design]`. The decoder tracks the complete decoded field section and RFC accounting before allocating a materialized value. Compressed input size and decompressed output size are bounded independently so compression ratios cannot evade the decoded limit.

## 7. Request and Response Mapping

The H2 adapter resolves validated `:method`, `:authority`, `:scheme`, and `:path` using the existing canonical route tables. It does not introduce route precedence or path normalization. Header and body extraction follow `CanonicalOpIR`'s phase order; route, auth, and metadata failures can short-circuit before body buffering.

For each completed header section, the adapter reserves the request slot, stream budget, request-arena capacity, and declared response allowance before entering side effects. DATA remains segmented while consumed by a streaming operation. A buffered body is assembled only within its explicit endpoint bound and worker budget. Invalid framing is never forwarded to an application.

Response status and header mapping is common to H1/H2/H3. H2 framing applies the selected stream ID, peer frame-size maximum, and flow-control credit. The first positive socket send is the wire commitment point under the Execution Model; after commitment, the runtime never rebuilds or reruns a handler to replace the response.

## 8. Flow Control and Fair Multiplexing

### 8.1 Initial and adaptive windows

The design target is a 4 MiB receive window per active stream and a 4 MiB target connection window `[design]`. The RFC initial connection window remains 65,535 bytes until the endpoint sends legal connection-level `WINDOW_UPDATE(0)` frames. The server advertises the configured stream initial window through SETTINGS and grows connection credit only after its worker ledger and receive capacity are reserved.

The optional BDP estimator uses bounded PING round-trip samples and acknowledged delivery to estimate useful in-flight bytes. It can raise target windows up to 16 MiB `[design]`, never beyond the configured cap or 31-bit protocol limit. RTT samples are not accepted from unsolicited/flooded PING traffic. A logical increase in flow credit does not pre-allocate that many bytes; buffers are charged as actual data is admitted.

### 8.2 Coalescing and stream scheduling

After a socket read, the connection owner aggregates connection-level receive-credit replenishment and emits at most one `WINDOW_UPDATE(0)` decision for that read. It does not emit a connection update for every DATA frame. Stream credit is accumulated independently; a closed remote direction receives no further stream update after END_STREAM.

The outbound pump visits ready streams round-robin. One scheduling turn is bounded by the minimum of connection window, stream window, available payload, peer maximum frame size, and per-turn work budget. A blocked stream is skipped without delaying siblings. Control frames retain reserved capacity so a full DATA queue cannot prevent SETTINGS ACK, PING ACK, RST_STREAM, or GOAWAY processing.

No stream receives unbounded priority or queue growth. Priority information is only advisory; it cannot bypass memory admission or starve other eligible streams.

## 9. Memory Ownership and Lifetime (`INV-M1..M8`)

### 9.1 Ownership and lifetime table

| Object | Owner / allocation tier | Lifetime and release | Error or cancellation path |
|---|---|---|---|
| Frozen `CanonicalOpIR`, static HPACK descriptors, byte-class and Huffman tables | Process; static/read-only | Process lifetime | No request-path mutation |
| Connection record and H2 state | One connection-owner core; `SlotPool` and `ConnectionArena` | Until close and all stream, write, and kernel leases retire | Generation-checked retirement; no cross-core raw pointer |
| HPACK circular byte region and descriptor ring | Connection owner; `ConnectionArena` | Connection epoch; cleared/reused only by owner | Compression error releases with connection retirement |
| Socket receive slab and any `StringSpan`/`Span[UInt8]` view | Worker connection; bounded receive pool | Until unread suffix and every parser/view user retire | On reset, cancel consumers and return only after last user |
| Per-stream metadata, windows, continuation generation | Connection owner; bounded stream-slot pool | Until stream close/reset and late completions are fenced | Reset cancels only matching stream; siblings remain live |
| `RequestArena` (64 KiB) and parsed request values | Reactor request runner; core `BlockPool` | Active CPU request scope only; reset before parking | Same cleanup handlers and reset path for success, failure, and cancellation |
| `PendingSlot` (256 B) | Owning worker `SlotPool` | Parked continuation through completion, reset, timeout, RST, or drain | Generational wake/cancel; release exactly once |
| Single-stream output slab with 9-byte headroom | Connection/worker TX pool | Until final successful send or kernel retirement | Drop unsent suffix on close; keep kernel target live |
| Shared immutable broadcast payload | Originating owner and explicit payload lease | Until all per-connection frame references and sends retire | No in-place prepend; each connection owns its small frame header |
| Stack frame header in scatter/gather output | Current connection-owner turn | Until the synchronous `writev` call consumes it; for async submission, copy into an owned submission descriptor | Never retain stack storage past call/submission lifetime |
| `SEND_ZC` slab and notification state | Connection TX pool | Through send completion and zero-copy notification | Release only after final notification/retirement |
| Cross-core control or payload message | Sender-owned transfer or receiver-owned copy | Until receiver consumes; no sender-pool pointer escapes | On queue refusal, sender retains ownership |
| Log/metric event | Core-local fixed ring/counter | Ring reuse after consumer drains; static callsite text only may be referenced | Drop-counted on full; never retain request arena pointers |

### 9.2 Invariant mapping

| Invariant | HTTP/2 enforcement | Owner / falsifying example |
|---|---|---|
| **INV-M1 single owner** | Connection, arena, table, stream slots, and TX leases mutate/free on their owning core | Connection owner; falsified by freeing an HPACK block on another core |
| **INV-M2 one resetter** | Request runner is the sole `RequestArena` resetter | Request runner; falsified by a stream callback resetting the arena |
| **INV-M3 no cross-core pointers** | Cross-core queues transfer owned values or copy bytes | Sender/receiver owners; falsified by enqueueing a `StringSpan` into another core |
| **INV-M4 SQE liveness** | Every `io_uring` target survives its CQE; `SEND_ZC` storage survives notification | Connection TX owner; falsified by returning a slab after send CQE but before zero-copy retirement |
| **INV-M5 view scoping** | Parser and field views are tied to the input/arena epoch; escaping values copy | Protocol/handler boundary; falsified by retaining a header view after receive slab return |
| **INV-M6 no hidden heap** | All parse, table, stream, and output growth comes from named bounded pools/arenas | Connection owner; falsified by an unbudgeted dynamic string during HPACK decode |
| **INV-M7 reset completeness** | One idempotent completion path runs cleanup exactly once before reset | Request runner; falsified by reset skipping a cleanup handler on RST |
| **INV-M8 bounded memory** | Admission counters enforce `live + promised + retiring <= usable` | Worker ledger; falsified by admitting stream 101 without a stream slot/block reservation |

### 9.3 Memory formula and admission

For each worker core, reserve:

```text
worker_bytes =
  fixed_worker
  + connections × (connection_meta + connection_arena_cap
                   + hpack_table_cap + rx_slab_cap + tx_control_cap)
  + streams × (stream_slot + pending_slot_cap + bounded_stream_stage)
  + shared_payload_leases
  + timer_and_event_slots
  + emergency_refusal_reserve
```

Every term is a configured physical reservation or a maximum live charge, not a duplicate logical limit. H2's 4 MiB receive windows are credit limits, not allocations; actual DATA storage is charged to receive slabs, streaming consumers, and any bounded staging. A transferred slab moves its charge; a copy reserves a second charge first. `ConnectionArena` growth and stream admission are refused before consuming the emergency reserve.

At request-header completion the runtime reserves stream slot and request/reply budgets before handler side effects. For streamed bodies, it reserves each chunk before accepting it. If the consumer stalls, the runtime reduces advertised credit, pauses reads, or resets/refuses within bounded control capacity. It never lets many partial bodies each hold the last block while waiting for growth.

## 10. Allocation and Zero-Copy Strategy

### 10.1 HPACK and parsing

- The HPACK ring and fixed descriptor array are acquired from `ConnectionArena` at connection initialization; their capacities are configuration-checked before listening.
- Known static entries and the 256-byte validator table are process-static. Known-header lookup is direct by static index or bounded field descriptor; no runtime string hashing is on the common path.
- Decoded dynamic values are copied only if they must outlive the input slab or connection table epoch. All copies reserve destination capacity before writing.
- Parse loops use bounded indices and table-driven classification. Cold protocol error details, GOAWAY construction, and diagnostic formatting are outlined away from the hot frame loop.

### 10.2 Outbound framing

One immutable broadcast payload slab may be leased by H1, H2, and H3 serializers concurrently; each protocol owns only its framing metadata and lease, never mutates shared payload bytes, and returns its lease after its own final write completion. For an exclusively owned H2 payload slab, the serializer reserves nine bytes of headroom and writes the frame header in place. For a shared H2 payload, it creates a per-connection nine-byte header on the current stack/write descriptor and submits two vectors: header and the bounded payload slice. Each connection independently selects `stream_id`, DATA chunk length, and window debit. Shared payload bytes and headroom are never mutated.

The per-turn frame list is bounded and coalesced into a tick-flushed `writev` or a bounded `io_uring` submission. `SEND_ZC` is subject to the [memory crossover gate](../sweet-memory/design.md#zero-copy-boundary-matrix) and eligible only when completion/notification ownership is tracked. If the platform cannot keep a stack header alive for an async submission, the header is copied into an owned submission descriptor before enqueue.

### 10.3 Arena detachment and cancellation

Before any handler parks on external I/O, the request runner compacts only live owned values into the 256-byte `PendingSlot`, records the stream generation and cancellation handle, and resets the 64 KiB `RequestArena` immediately through the common completion routine. RST_STREAM flips the matching generational `Cancel` to `Abort(PeerClosed)` without altering sibling slots. A completion arriving after reset is fenced by slot and generation before it can touch memory.

## 11. Security, Flood Limits, and Diagnostics

### 11.1 Flood-control defaults

The following are bounded design defaults and require per-core counters:

| Input/work class | Default limit `[design]` | Exhaustion behavior |
|---|---:|---|
| CONTINUATION frames per header block | 16 | Reject block / protocol error at RFC-required scope |
| SETTINGS changes | 32 per 60 seconds per connection | Protocol error and bounded close |
| PING frames | 10 per 60 seconds per connection | Protocol error and bounded close |
| Empty DATA frames | 128 per second per connection | Stop processing abusive stream/connection per policy |
| Concurrent streams | 100 per connection | Refuse new stream before allocation |
| Field-section decoded size | 8 KiB | Reject before materialization |
| HPACK dynamic table | 4 KiB default | Evict per RFC; reject invalid updates |
| Rapid Reset | Token bucket, configurable bounded burst/refill | Stop new work for reset streams; apply connection abuse policy |

The Rapid Reset limiter is per connection, uses saturating bounded counters, and does not cancel unrelated stream operations. Its initial burst/refill values are deployment knobs with safe hard ceilings; changing them cannot disable the limiter. Telemetry records rate-limited/rejected totals and the selected policy without peer-controlled metric labels.

### 11.2 `SW*` diagnostics and capability model

| Diagnostic | Meaning | Required action |
|---|---|---|
| `SW301` | Forbidden foreign runtime dependency detected | Block package/runtime enablement |
| `SW302` | Requested capability is unsupported or held (including TLS gate) | Report unavailable capability; do not downgrade |
| `SW305` | Invalid or internally inconsistent H2 configuration | Identify the conflicting limit before opening listener |
| `SW306` | Memory-ledger reservation or stream-admission budget unavailable | Refuse/pause before allocation and expose the exhausted budget |

Protocol error codes remain RFC wire outcomes and are not replaced with `SW*` diagnostics. Diagnostic metadata is bounded and carries the relevant stream/connection generation, stable invariant ID, configuration key, and remediation. Secrets, raw authorization values, and unbounded peer strings are excluded.

Capability readiness is derived from the runtime feature probes, TLS gate evidence, adapter availability, and `CanonicalOpIR` transport/effect declarations. Offline `inspect` reads frozen metadata only; it performs no handshake, binds no socket, starts no provider, and changes no configuration.

## 12. Graceful Drain and Worker Transitions

Shutdown is an absolute-deadline sequence:

1. Stop listener admission and send GOAWAY with `last_stream_id = 2^31 - 1`.
2. Allow the configured grace interval for in-flight dispatch decisions to settle. Do not admit new application streams during this phase.
3. Send a second GOAWAY with the actual last processed client-initiated stream ID.
4. Drain active eligible streams until `drain_ms`; then cancel outstanding stream work independently, retain any I/O buffers until terminal notification, and close.

The first GOAWAY gives peers a race-free signal that shutdown started; the second communicates the final processing boundary. Both phases are idempotent and share one absolute shutdown deadline. IDs above the final boundary establish non-processing. Other incomplete streams require explicit `replay_safe` and all CLI-08 guards before another attempt.

Worker transitions follow [Execution Model](../sweet-api-framework/execution-model.md): bounded nonblocking receive; parse one bounded frame batch; process timers and local continuations fairly; queue writes; advance only by positive send counts; preserve suffixes on would-block; retire only when all views, completions, and slab leases are gone. No waiting operation can retain the request arena.

## 13. Performance Targets and Measurement

### 13.1 Tier-0 and Tier-1

| Area | Tier-0 correctness baseline | Tier-1 optimized path |
|---|---|---|
| I/O | Nonblocking sockets, level-triggered `epoll`, bounded read/write turns | Runtime-probed `io_uring`, tick submission and supported zero-copy send |
| Frame/Huffman | Scalar reference with 256-byte field-class table | Table-driven Huffman and compact frame dispatch; same scalar fallback semantics |
| Header/output | Bounded HPACK ring; owned 9-byte headroom slab | Immutable shared payload with two-vector scatter/gather and coalesced multi-stream flush |
| TLS | Explicit edge TLS termination; configured `h2c` backend | Reviewed pure-Mojo TLS provider plus optional Linux `kTLS` bulk offload after gate |
| Flow control | Fixed 4 MiB targets, 100 streams, fair round-robin | BDP target growth to 16 MiB, still bounded by physical ledger |

All Tier-1 paths are independently configured, runtime-probed, observable, and disableable. The protocol driver remains the single correctness reference.

### 13.2 Acceptance targets

| Benchmark | Workload | Target |
|---|---|---|
| **B-H2-1: Mixed protocol overhead** | Same Sweet operation mix over H1 and H2: small unary, bounded upload, SSE, WebSocket, 1/100/500 routes; open-loop peak | Tier-0 H2 p50 ≤ 1.15× and p99 ≤ 1.20× H1; Tier-1 p50 ≤ 1.10× and p99 ≤ 1.15× `[design]` |
| **B-H2-2: Flare comparison** | Same host, compiler/runtime, client, TLS mode, payloads, and 500-route mixed workload against pinned Flare revision | Tier-1 throughput ≥ 1.10× Flare and p99 no worse `[design]`; no cross-machine claim |
| **B-H2-3: HPACK fast path** | Representative headers with static, dynamic, and Huffman fields; full valid/invalid corpus | Table-driven Huffman 3–4× scalar throughput `[design]`; identical acceptance/rejection behavior |
| **B-H2-4: Multiplex fairness** | 100 streams, mixed payload sizes, one slow consumer, reset/flood traffic | No eligible stream starves; bounded work-turn latency and all bytes within ledger `[design]` |
| **B-H2-5: Memory under load** | Two concurrency points with sustained SSE/WS fan-out and slow readers | Report RSS growth ratio, per-connection bytes, slab leases, and `live + promised + retiring`; no unexplained reservation growth `[design]` |
| **B-H2-6: Coalescing and zero-copy** | Multi-stream DATA, shared immutable payload ≥4 KiB, Tier-0/Tier-1 | Report writes/flushes, vectors/write, zero-copy eligible bytes, retirement delay, and allocations; no lifetime violations |

### 13.3 Measurement method

Use the repository's calibrated-peak `wrk2` procedure: settle, probe, binary-search peak, then five 30-second rounds at 90% of peak; alternatively gather at least 100,000 timed operations per point. Preserve end-to-end delivery/acknowledgment semantics and avoid coordinated omission. Report p50 through p99.999, throughput, variance, allocations/request, CPU/core, peak RSS, per-connection memory, stream count, flow windows, HPACK settings, batch sizes, and `writes/flushes`. Standard deviation must be at most 3%; otherwise the result is not decision evidence.

Measure one variable per comparison. Use the same host, kernel, Mojo pin, client, route and payload distribution, security configuration, and pinned Flare revision. Include a realistic mixed workload; hello-world and isolated codec microbenchmarks may diagnose a component but cannot establish a product win. Until a run meets the method, targets are `[design]`; estimates are `[est.]`; only recorded harness outputs are `[measured]`.

## 14. S1 Stability Hold

Constitution S1 applies to the whole implementation, including optional and transitive APIs. A stable compiler release alone is insufficient. Before implementation, inventory and verify stable markers for every required Mojo operation, container, trait behavior, pointer/layout API, runtime/library dependency, generated-code dependency, Linux binding, tooling path, and provider call. Review a compatible pin and re-run the inventory on pin changes.

Until that review is complete, implementation, optimization spikes, and promotion remain held. Preserve this document as architecture only. The pure-Mojo TLS gate independently remains closed until its cryptographic test corpus and constant-time/secret-lifetime reviews pass. In particular, a TLS gate failure is `SW302`, not permission to load a foreign provider. Edge-proxy `h2c` is a separately described deployment capability, not a TLS substitute advertised to public clients.

This design specifies deterministic sans-I/O transitions as readiness for possible future formal work. It does not include or claim TLA+, Lean, or other formal proofs.

## 15. Non-Goals

1. Implementing nghttp2 bindings, foreign TLS, or a foreign runtime fallback.
2. Server push, promised-stream application APIs, or client push caches.
3. A new router, request IR, handler model, schema registry, or cross-version import dependency.
4. Unbounded connection, stream, HPACK, header, body, queue, timer, or output storage.
5. Pinning a `RequestArena` across I/O or retaining request-owned views after reset.
6. Mutating a shared SSE/WebSocket payload slab to prepend a per-connection H2 header.
7. Treating logical flow-control credit as reserved physical memory.
8. Making TLS client-facing H2 available before the S1, Wycheproof/CAVP, and constant-time gates pass.
9. Claiming a Flare performance win without same-host, variance-gated measurement.
10. Adding TLA+/Lean specifications or claiming a proof in this package.

## 16. Agentic Experience and Invariant Verification

| Invariant / obligation | Owner | Actionable failure | Check and falsifying example |
|---|---|---|---|
| H2 decode is independent of route/runtime state | Protocol driver | Typed protocol error; no route dispatch | Feed each frame split at every byte boundary; falsified if same bytes produce different events |
| Static HPACK indices allocate nothing | HPACK decoder | Reject if descriptor index invalid | Allocation counter on static-only header corpus; falsified by per-header string allocation |
| Dynamic table is bounded and connection-owned | Connection owner | Compression error or bounded eviction | Fill, wrap, resize, and evict table; falsified if heap grows or entry survives beyond connection epoch |
| Header limits precede materialization | Header decoder | Reject section before handler entry | Oversize decoded section; falsified if a field allocation occurs before rejection |
| Stream reset is isolated | Connection owner / request runner | Abort only matching continuation | Reset one of two parked streams; falsified if sibling cancellation generation changes |
| Shared payload remains immutable | TX scheduler | Refuse if second vector cannot be retained | Broadcast through different stream windows/IDs; falsified if payload bytes/headroom change |
| Window updates and scheduler are bounded | Connection owner | Pause or reject before budget exhaustion | Exhaust one stream window; falsified if sibling stops despite available connection credit |
| Connection and stream admission honor INV-M8 | Worker ledger | `SW306` / refusal before allocation | Attempt stream 101 at cap; falsified if a slot is allocated without reservation |
| TLS gate is explicit | Capability manager | `SW302`, no fallback | Request TLS while gate open; falsified by a foreign provider load or ALPN advertisement |
| AX inspection is inert | Offline tool | Report metadata only | Run inspect with no listener/provider; falsified by socket, handshake, or config mutation |

`CanonicalOpIR` is the authoritative source for route and capability facts. Offline AX outputs stable diagnostics and links changed limits/capabilities to these invariants. Verification outcomes are labeled as selected checks, passing tests, measured results, or proved properties; this design contains no proved property claim.

## 17. Evidence & Traceability

- [Requirements](requirements.md) defines EARS requirements, defaults, gates, diagnostics, and acceptance targets.
- [Sweet Constitution](../../../sweet/.specify/memory/constitution.md) governs S1, Mojo vocabulary, ownership, budgets, evidence labels, variance gate, N1, and AX.
- [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md) grounds the sans-I/O boundary, shared IR, shared-nothing ownership, detached arenas, CPU frontend discipline, kernel boundary, and adversarial parser posture.
- [Canonical Operation IR](../sweet-api-framework/operation-ir.md) owns route, operation, effect, capability, `Outcome`, and verification-obligation truth.
- [Execution Model](../sweet-api-framework/execution-model.md) owns bounded worker transitions, suffix preservation, send progress, disconnect behavior, and drain cleanup.
- [Sweet Memory](../sweet-memory/design.md) owns `INV-M1..M8`, `RequestArena`, `PendingSlot`, block ledger, and buffer lifetime rules.
- RFC 9113: HTTP/2 framing, connection/stream states, flow control, header field validation, HTTP/1.1 Upgrade, and GOAWAY.
- RFC 7541: HPACK representation, dynamic table accounting, static table, and Huffman coding.
- RFC 8441: Extended CONNECT and `SETTINGS_ENABLE_CONNECT_PROTOCOL`.
- RFC 9110 and RFC 9112: shared HTTP semantics and HTTP/1.1 Upgrade boundary.
- CVE-2023-44487 documents the Rapid Reset threat motivating bounded per-connection reset work.
- Linux Tier-1 adapter details require review against the pinned kernel ABI and Mojo stable markers; support is runtime-probed.
- Flare remains a design-study and comparison reference only, consistent with ratified DR-02. Comparative results require a pinned revision and identical workload/hardware.
