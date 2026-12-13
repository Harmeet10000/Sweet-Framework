# How one Sweet request runs

This is the V1 design contract. [S1](mojo-stability.md) holds Mojo implementation.
The source links identify existing observations. New requirements below remain open.

## Boundaries

1. **Linux runtime** owns file descriptors, event registrations, deadlines, slot
   generations and bounded read/write storage. One worker mutates a connection.
   Other workers send owned messages through bounded queues. Check event layout,
   alignment, widths, byte order and errno handling against the target Linux ABI.
2. **Protocol engine** accepts bytes and EOF. It emits message boundaries, request
   values and errors. It knows nothing about sockets, routes, middleware or JSON.
   The serializer accepts response data and a framing policy.
3. **Framework** owns method and path resolution, captures, query decoding,
   request context, middleware, handler outcome and mapping to status, headers
   and body. Use a closed registry of adapters with one request-to-outcome contract.
4. **Developer API** describes application routes, validation, providers, lifecycle
   hooks and response codecs. Freeze that description once. The same facts drive
   OpenAPI and [agent tools](../sweet-agent-experience/design.md).

## Worker transitions

Only the event wait may sleep. Bound it by the earliest absolute deadline and
shutdown budget. Re-evaluate remaining time after interruption. A full queue
never gives the worker permission to park. A disconnect below means terminal
failure or reset. A peer closing its write side can still receive a response.

| Transition | Owner and blocking | Failure and retry | Disconnect | Capacity exhausted |
|---|---|---|---|---|
| Listener → accept | Worker, nonblocking | Retry transient errors on a bounded turn. Report persistent listener failure | Close any unregistered fd | Pause admission or close the new fd |
| Kernel → event batch | Worker, bounded wait | Recompute timeout on interruption. Fail worker on fatal poll errors | Resolve readiness and hangup against live slot | Process bounded batch, yield to timers |
| Event → connection | Worker checks slot, generation and deadline, no wait | Discard stale event without touching replacement | Mark closing once | Retire exhausted generations, never wrap into a live identity |
| Socket → unread window | Connection owns buffer, nonblocking receive | Would-block preserves offsets. Report EOF separately | Finalize EOF, reject incomplete input | Pause reads until space returns or expire deadline |
| Window → framing | Parser owns state, borrows this slice, no wait | Need-input retains state. Terminal error closes after at most one bounded rejection | Drop incomplete message. Never dispatch a partial body | Reject over-limit input, stop before next request |
| Complete → route | Request scope owns decoded values, no wait | Static before parameter route. Resolve method and Allow. Missing route or invalid field short-circuits | Cancel before acquisition | Refuse before side effects |
| Middleware → handler | Scope enters ordered stages, no blocking calls | Unwind entered stages in reverse. Map declared failures once | Detach waiter, cancel scoped work and join borrowers | Reserve child slots before submitting work, otherwise refuse |
| Pending → resume | Worker owns continuation, producer retains its operation, no wait | Check generation and deadline. Replay only explicitly safe outbound operations within budget | Retire late completion under original owner. Preserve independent commit receipt | Keep completion capacity reserved from submission |
| Outcome → response slot | Serializer moves owned bytes into one slot, no wait | Before first byte, bounded fallback if safe. Never rerun handler to rebuild output | Release unsent bytes after last borrower | Stop dispatch while occupied. Use reserved refusal or close |
| Writable → send | Worker owns unsent suffix, nonblocking | Advance by positive count only. Preserve tail on would-block. Close on fatal error or zero progress from send | Drop remaining output, record one terminal outcome | Keep read admission paused and enforce write deadline |
| Drained → next or retire | Worker, no wait | Consume buffered suffix immediately or schedule local work. Failed rearm retires fd | Close after final response if peer sent EOF | Reserve local continuation or process bounded work before sleeping |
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

Follow [RFC 9112 framing](https://www.rfc-editor.org/rfc/rfc9112.html#section-6.3)
and [pipelining](https://www.rfc-editor.org/rfc/rfc9112.html#section-9.3.2).
Sweet rejects mixed Transfer-Encoding and Content-Length, duplicate lengths, invalid
line endings, folding, overflow and ambiguous coding chains. Never forward a rejected
suffix. Distinguish normal idle EOF from truncation mid-message. Response encoders
honor method and status body restrictions. The first positive send commits the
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
