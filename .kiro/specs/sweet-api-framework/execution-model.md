# How one Sweet request runs

[Architectural review](requirements.md#architectural-review)

This is the V1 design contract. [S1](mojo-stability.md) holds Mojo implementation.
The source links identify existing observations. New requirements below remain open.

## Boundaries

1. **Linux runtime** owns file descriptors (or `io_uring` fixed-file indices), event registrations, **64-byte SoA `HotConnMeta`** slots, intrusive `TimerWheel` deadlines with lazy `IdleDeadline`, slot generations, 256-byte `PendingSlot` continuations, `sleeping`-flag-gated cross-core `eventfd` wakes, and bounded headroom read/write slabs. One worker mutates a connection. Other workers send owned messages through bounded SPSC queues. Check event layout, alignment, widths, byte order and errno handling against the target Linux ABI.
2. **Protocol engines (sans-I/O)** accept bytes and EOF (`step(state, bytes, eof)`). They emit message/frame/stream boundaries, request values, and errors for HTTP/1.1, [HTTP/2](../sweet-http2/design.md), [HTTP/3](../sweet-http3/design.md), [WebSocket](../sweet-websocket/design.md), and [SSE](../sweet-sse/design.md). They know nothing about sockets, routes, middleware, or JSON. Serializers write payload into 128-byte headroom TX slabs and prepend protocol headers backwards (or emit 2-entry `iovec` scatter-gather for shared multi-wire broadcast slabs).
3. **Framework** owns hybrid `.rodata` MPH + flat-radix method/path resolution, stack captures, `FromRequestParts` metadata extraction (gated by Sucrose `usage_mask`), single-consumer `FromRequest` body decoding, `RequestContext`, middleware, `Outcome[A, E]` (`Ok | Fail | Abort`) handling, `Exact Mirror` response projection, and RFC 9457 error mapping via ONE frozen `AppPlan` ([operation-ir.md](operation-ir.md)).
4. **Developer API** declares `OperationSpec`, `SchemaNode`, and `ProviderGraph` once. `AppPlan.freeze()` validates and lowers that single source of truth into the Profile-Stratified `.text.sweet.hot` / `.rodata` execution image, OpenAPI 3.1, and [agent tools](../sweet-agent-experience/design.md).

## Hot-path syscall, cache & parking discipline

- **Tier-0 `epoll` fast path:** Use [level-triggered epoll](https://man7.org/linux/man-pages/man7/epoll.7.html) with **optimistic inline `send()`** immediately after serialization and a **3-cycle inline keep-alive drain** (consuming buffered pipelined suffixes or immediate next-request reads without bouncing through `epoll_ctl`). Arm `EPOLLOUT` *only* on `EAGAIN` (partial write / slow reader) and disarm immediately after drain — dropping steady-state syscalls from 4 → ~1 per request. Idle open SSE/WS connections disarm `EPOLLOUT` immediately and park on the shared `TimerWheel` + generational `Waker` (zero idle CPU spin).
- **Tier-1 `io_uring` fast path & 4-Slot CQE Prefetch Pipeline:** Probe and enable `IORING_SETUP_SINGLE_ISSUER | IORING_SETUP_DEFER_TASKRUN | IORING_SETUP_COOP_TASKRUN`, direct-to-fixed-file multishot accept (`IORING_FILE_INDEX_ALLOC`), multishot `recv` with provided buffer rings (`IORING_RECVSEND_BUNDLE`, governed by a sans-I/O `_bufring_ledger` conservation law where `return_buf == has_buf` on every arm and batched `Ordering.RELEASE` tail publish), canonical 64-bit `(op:8b | gen:32b | slab_idx:24b)` `user_data` (addressing up to 16.7M per-core slots while avoiding the 655 ms LIFO wraparound of a 16-bit generation; `gen == 0` is reserved as invalid and `gen == 0xFFFF_FFFF` permanently quarantines the slot off the free list), **2-stage 4-slot CQE `prefetcht0` lookahead** (`HotConnMeta[slot_{i+4}]` and `recv_slab[i+4]`; optional `SchemaDesc[route_{i+2}]` only in two-pass batch mode) + write-combine tick submission (exporting `sweet_io_sqes / sweet_io_submits`), `IORING_OP_SEND_ZC` for large/broadcast slabs (≥ 4 KiB, retiring strictly on `IORING_CQE_F_NOTIF`), optional `SO_ATTACH_REUSEPORT_EBPF` symmetric RSS + QUIC-LB SCID steering, zero-alloc PROXY protocol v1/v2 for trusted edge terminators, and `recvmmsg`/`sendmmsg`/`UDP_GRO`/`UDP_SEGMENT`/`SO_TXTIME` for HTTP/3. Any slot with `inflight_sqes > 0 || pending_zc_notifs > 0` stays quarantined in `Retiring` state off the `SlotPool` free list until the final kernel CQE arrives (`INV-M4`). See [request-lifecycle-perf.md](request-lifecycle-perf.md) for the complete 10-stage specification.
- **Split Slowloris-Proof Deadlines & 3-State `_FIRING` Watchdog:** Separate three monotonic deadlines so 1-byte drips can never pin memory indefinitely: (1) `IdleDeadline(deadline_ms, armed_timer_ms)` inside `HotConnMeta` advances *only* on complete message/frame boundaries between keep-alive requests (one L1 write, re-arming the `TimerWheel` only when the armed timer fires early or tightens); (2) `HeaderReceiveDeadline` enforces an absolute wall cap (`max_header_time_ms`) from first request byte to `\r\n\r\n` regardless of read drips; and (3) `WriteProgressDeadline` enforces minimum forward drain progress while `EPOLLOUT` / TX slabs are occupied so slow-reader tarpits cannot starve `BlockPool`. Any cross-thread cooperative deadline watchdog uses Flare's 3-state CAS (`deadline -> _FIRING (-1) -> 0`) with `_settle()` to eliminate cancel-after-slot-reuse races.
- **Detached-arena parking (Law 6) & Mojo ASAP-Destruction Pinning:** Because [Mojo lifetimes](https://mojolang.org/docs/manual/values/) extend through the last use, including uses through live references, but can end before scope exit, `RequestRunner` pins `RequestArena` and `ReceiveSlab` leases explicitly across extraction, handler execution, and serialization (`INV-M2`, `INV-M5`). Before any `Pending` operation suspends on DB, HTTP, DNS, or timer I/O, compact only `ParkSafe` owned continuation state (`<= 256 B`, zero `Span`/`Pointer`/`RequestView` fields, plus an 8-byte generational `WideEventHandle`) into a `PendingSlot` from the worker `SlotPool` (or explicit `BudgetedPark` blocks declared in `AppPlan`) and **reset the 64 KiB `RequestArena` immediately**. No request arena may remain pinned across an I/O wait.
- **Cross-core SPSC & Dekker Wake Discipline (`INV-M3`):** Cross-core SPSC producers emit an explicit `SeqCst` fence between publishing the ring tail and reading `consumer.sleeping`, paired with a consumer `SeqCst` fence between setting `sleeping = 1` and re-checking ring emptiness before `epoll_wait` / `io_uring_enter` (preventing lost `eventfd` wakes under ARM64 / LLVM store-load reordering). A full target SPSC ring never spins or blocks the sender; apply the declared O(1) overflow policy (`DropCounted | Shed503 | CloseSubscriber`) immediately to prevent symmetric cross-core deadlock.
- **CPU frontend packing, Wide Events & Flight Recorder (Law 7):** Pack the reactor loop, framing LUTs, hybrid router, and `< 4 KiB` L1i-resident descriptor codec into `.text.sweet.hot` with optional alignment under [the mapping evidence rule](operation-ir.md#53-hot-text-placement-and-mapping-evidence); keep error formatting and slow paths `@noinline` in `.text.sweet.cold`. Record compact 16-byte transitions into the core-local Flight Recorder ([sweet-debugging](../sweet-debugging/design.md)) and flush one canonical `WideEvent` on exit ([sweet-observability](../sweet-observability/design.md)) with all `@secret` values redacted and unmatched `400/404/405` paths bucketed under static `_unmatched` / `_rejected` IDs.

## Worker transitions

Only the event wait may sleep. Bound it by the earliest absolute deadline and
shutdown budget. Re-evaluate remaining time after interruption. A full queue
never gives the worker permission to park. A disconnect below means terminal
failure or reset. A peer closing its write side can still receive a response.

| Transition | Owner and blocking | Failure and retry | Disconnect | Capacity exhausted |
|---|---|---|---|---|
| Listener → accept | Worker, nonblocking | Retry transient errors on a bounded turn. Report persistent listener failure | Close any unregistered fd | Pause admission or close the new fd |
| Kernel → event batch | Worker, bounded wait | Recompute timeout on interruption. Fail worker on fatal poll errors | Resolve readiness and hangup against live slot | Process bounded batch, yield to timers |
| Event → connection | Worker checks slot, 32-bit generation and deadline, no wait | Discard stale event without touching replacement | Mark closing once | Quarantine slots with `inflight_sqes > 0 \|\| pending_zc_notifs > 0` until retired; wrap 32-bit generation skipping `0` |
| Socket → unread window | Connection owns buffer, nonblocking receive | Would-block preserves offsets. Report EOF separately | Finalize EOF, reject incomplete input | Pause reads until space returns or expire deadline |
| Window → framing | Parser owns state, borrows this slice, no wait | Need-input retains state. Terminal error closes after at most one bounded rejection | Drop incomplete message. Never dispatch a partial body | Reject over-limit input (`max_head_bytes <= 65,535`), stop before next request |
| Complete → route | Request scope owns decoded values, no wait | Match raw `/` segments before percent-decoding; reject `%2F`, `%5C`, `%00`. Static before parameter route. Resolve method and Allow. Missing route or invalid field short-circuits | Cancel before acquisition | Refuse before side effects |
| Middleware → handler | Scope enters ordered stages with capability-masked context, no blocking calls | Unwind entered stages in reverse via infallible, non-parking finalizers that never overwrite `Abort`. Map declared `Fail(E)` once | Detach waiter, cancel scoped work and join borrowers | Reserve child slots before submitting work, otherwise refuse |
| Pending → resume | Worker owns `ParkSafe` continuation, producer retains its operation, no wait | Check 32-bit generation and deadline. Replay only `replay_safe == True` outbound operations within budget | Retire late completion under original owner. Preserve independent commit receipt | Keep completion capacity reserved from submission |
| Outcome → response slot | Serializer moves owned bytes into one slot, no wait | Before first byte, bounded fallback if safe. Never rerun handler to rebuild output | Release unsent bytes after last borrower | Stop dispatch while occupied. Use reserved refusal or close |
| Writable → send | Worker owns unsent suffix, nonblocking | Advance by positive count only. Preserve tail on would-block. Close on fatal error or zero progress from send | Drop remaining output, record one terminal outcome | Keep read admission paused and enforce `WriteProgressDeadline` |
| Drained → next or retire | Worker, no wait | Consume buffered suffix immediately only if prior request's framed body reached EOF (or `<= 4 KiB` unread body was synchronously drained); otherwise force `Connection: close` and discard suffix | Close after final response if peer sent EOF | Reserve local continuation or process bounded work before sleeping |
| Shutdown → cleanup | Worker stops admission, drains to absolute deadline | Unwind acquired resources once. No automatic transaction retry after uncertain commit | Reclaim only after all users release | Cancel remaining waiters, retain outstanding operation storage until terminal notification |

Use [level-triggered epoll](https://man7.org/linux/man-pages/man7/epoll.7.html).
An unread suffix already copied into user memory may be the only remaining work.
Waiting for another kernel read notification can strand it indefinitely. While a
write is pending enable writable interest. Remove that interest after the last byte
to prevent a writable socket from spinning the worker.

## Socket-free parser contract

`step(state, bytes, eof) → (new_state, consumed, event)`. Represent logical mutation
with one owner. No clock, allocation policy, handler or fd affects the boundary.
Consume at most one message. `consumed` is relative to this slice, bounded by its
length. The caller retains exactly `bytes[consumed:]`. Apply EOF only after the
last available byte has been offered, including any deferred suffix.

| Phase | Transition | State retained across splits |
|---|---|---|
| Start → request line | Validate method token, target, version and CRLF | Partial line, pending CR, target length |
| Headers | Normalize field names, validate field syntax and Host. Commit one framing decision at empty line | Header budget, seen fields, length and coding facts |
| Fixed body | Zero length completes at head. Otherwise consume exactly the declared count | Remaining count, owned bytes or scoped segments |
| Chunked | Size and bounded extensions → data → CRLF → next size. Zero size → trailers → empty line | Checked size, remaining bytes, aggregate data and framing budgets |
| Complete | Emit one request and persistence decision. Require explicit reset before next message | Immutable result and unconsumed suffix |
| Rejected | Latch one reason. Never resynchronize on a guessed boundary | Rejection code and close decision |

Follow [RFC 9112 framing](https://www.rfc-editor.org/rfc/rfc9112.html#section-6.3),
[pipelining](https://www.rfc-editor.org/rfc/rfc9112.html#section-9.3.2), and
[early-response connection Tear-Down](https://www.rfc-editor.org/rfc/rfc9112.html#section-9.6).
Sweet rejects mixed `Transfer-Encoding` and `Content-Length`, duplicate singleton framing/security
headers (`Host`, `Authorization`, `Content-Length`, `Content-Type`, `Upgrade`), `:authority != Host`
mismatches on H2/H3, header blocks exceeding `max_head_bytes <= 65,535` (preserving non-wrapping
`UInt16` `(off, len)` spans), invalid line endings, folding, overflow, and ambiguous coding chains
(`Cookie` chains multiple header lines per RFC 9113 §8.2.3). Never forward a rejected suffix.
When Phase-1 (`FromRequestParts`), routing, or body-limit enforcement rejects a request **before**
its framed HTTP/1.1 body has been consumed to EOF, synchronously drain and discard the remaining
body only if `<= 4 KiB` is already resident in the receive buffer; otherwise force `Connection: close`,
discard any unread suffix, and retire the socket after the error response flushes so attacker-controlled
body bytes can never be parsed as the next pipelined request. Accept `PROXY v1/v2`, `Forwarded` /
`X-Forwarded-*`, and incoming W3C `traceparent` exclusively from configured `trusted_proxies`
(failing closed on non-PROXY prefaces when enabled, and never letting client `sampled=01` flags
bypass local `WideEvent` rate caps). Distinguish normal idle EOF from truncation mid-message.
Response encoders honor method and status body restrictions. The first positive send commits the
response on the wire. A database commit has its own independent point of no return.

**Example.** A read ends in the first byte of a two-byte body. The next read contains
the second byte and the complete next request. Consume one byte from that second read,
hold the suffix and dispatch request 1. A short send advances only its output cursor.
A would-block leaves both cursors intact. After the final send, feed the suffix without
another receive. On abort discard it. No request 2 effects may precede response 1 drain.

## What has evidence

- [RequestParser.consume](../../../src/sweet/http/parser.mojo) already returns a
  per-chunk count and status. The [HTTP adapter](../../../src/sweet/server/http.mojo)
  currently joins parse, dispatch and serialization. Keep the pure boundary observable.
- [Client.step](../../../src/sweet/reactor/epoll.mojo) uses one pending response,
  128 worker slots, 8192-byte receive windows and a 2 MiB output check after
  serialization. The [serializer](../../../src/sweet/http/response.mojo) also checks
  before concatenation. Neither check bounds the handler's peak allocation. Budget before encoding,
  including retained body, parser overhead, scratch and fallback bytes.
- [Readiness](../../../verification/tla/Readiness.tla) projects selected decisions via
  [replay](../../../verification/replay/readiness.mojo) onto the same
  [current and WriteProgress.advance](../../../src/sweet/reactor/progress.mojo) used
  by epoll. Reuse that split for parser and transport decisions. A future coroutine
  adapter would change how callers wait, leaving byte ownership and progress intact.
- Run `python3 verification/check.py pipeline` after `bash verification/setup.sh tlc`.
  [Pipeline](../../../verification/tla/Pipeline.tla) explores 417 states with two
  abstract heads, 0–2 body bytes each, all read partitions, one response slot,
  two bytes per reply, short sends and abort. Weak fairness assumes opportunities
  to advance. TLC rejects discarding the suffix and overwriting the live reply.
  This model abstracts syntax, EOF, deadlines and the kernel. No production
  refinement follows. Next compare consumed offsets, pending bytes, issue order and
  terminal reason at each transition, including truncation and capacity refusal.

## Reactor Liveness Turn Bound & Linux C ABI Seam Guard (Swarm §26 / §35 / §37)

- **Normative Reactor Turn Bound (`max_io_batch_per_turn = 64`):** Every worker reactor turn SHALL process at most `max_io_batch_per_turn` (`64`, configurable `16..256`) I/O completions/events before yielding back to `TimerWheel.advance()`, drain-deadline enforcement (`SF(ForceClose)`), and `PendingSlot` wakeups—providing the finite turn-bound fairness premise required by all drain, retry, and keepalive liveness properties (`◇Stopped`).
- **Linux Syscall Seam Bounds (`platform/linux.mojo`):** Every `send_some`/`send_bytes` wrapper enforces `0 <= sent <= len` (returning `-1` with `errno = EINVAL` on out-of-bounds `sent < 0` or `sent > len`, and `0` on `sent == len`, while `receive` rejects `len(buf) <= 0` with `EINVAL`), preventing negative `Int` -> huge `size_t` unsigned wrap, OOB pointer arithmetic, and empty-buffer false-EOF disconnects on C ABI `send(2)`/`recv(2)`.
- **Executable Phase 0 Formal Controls Wired into `verification/check.py` (`smt` & `phase0`, `refinement_proved: false`, model-checked / SMT-proved at bounds):**
  - `verification/smt/{handle,authz_filter,stratify,allocation_padded}.smt2` (Z3 4.15.4): 64-bit `(op:8|gen:32|slab:24)` + `arena_id` injectivity & `release_gen` quarantine (`65,536`-cycle 16-bit wrap witness), 3VL Kleene filter soundness, universal 19,683-graph 3-node stratification `iff`, and 77-pair alignment×stride padded arena arithmetic.
  - `verification/tla/{Seqlock,ParkSafety,AuthzOrder,AuthzSnapshot,BodyLease,Upgrade,PullRelease,IdempotencyFence}.tla` (TLC 1.7.4, zero warnings, zero `Mutant*` tokens in invariants, explicit `PrintT` witnesses): all 8 clean models PASS and all 15 must-fail mutants VIOLATE their target invariants.
