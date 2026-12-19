# Mojo HTTP Server: Specification v0.1 (Draft)

*Design-first draft. Nothing here is implemented yet. Pseudocode is illustrative: Mojo syntax and stdlib are still moving, so every Mojo-specific assumption is tagged **\[VERIFY\]** and collected in section 17.*

## 0. Purpose and conventions

**Goal.** A production-grade HTTP/1.1 origin server and API framework in Mojo, built from first principles, with the middleware you already run in your Express services (compression, body limits, timeouts, rate limiting, overload protection, security headers, CORS, metrics, correlation IDs, API docs) as first-class, tested components.

**Design priorities, in order:** (1) correct bytes: never emit or accept an ambiguous message; (2) bounded resources: every buffer, queue, table and wait has a limit; (3) predictable tail latency under overload; (4) operability: drain, observe, debug; (5) raw speed.

**Non-goals for v1:** in-process TLS (terminate at Caddy, Envoy or nginx), HTTP/2, HTTP/3, WebSockets, acting as a general reverse proxy, static-file serving at CDN scale.

**Conventions.** MUST, SHOULD and MAY follow RFC 2119. Requirement IDs such as `L2-FRAME-03` map 1:1 to conformance tests (section 14). Defaults are written `name = value`, and every default is a config knob (section 12). Sizes use KiB and MiB (1024-based).

## 1. Architecture

```
 L5  Edge/platform   TLS, HTTP/2+3, load balancer, WAF   (Caddy / Envoy / nginx, not us)
 L4  Operations      config, signals, drain, metrics, logs, health, supervisor
 L3  Application     router, middleware chain, handler contract, context
 L2  HTTP core       incremental parser, framing, serializer, limits  (pure: bytes in, bytes out)
 L1  Engines         thread-per-conn | epoll | epoll thread-per-core | io_uring
 L0  OS layer        sockets, epoll/io_uring, clocks, signals  (the ONLY module that touches FFI)
```

Dependency rule: a layer imports only the layer directly below it. L2 and L3 contain no syscalls, so they can be tested with byte buffers and a fake clock, and engines stay swappable.

**Request lifecycle (event-loop engine):** accept, borrow a read buffer on first readable, parse the head (resumable), route and run pre-body middleware (limits, auth, rate limit), read the body (bounded), dispatch to the handler pool, handler returns a Response, serialize into iovecs, write (partial writes are queued), then either return buffers and arm the idle timer (keep-alive) or drain and close.

### 1.1 Global invariants

| ID | Invariant |
| --- | --- |
| I-1 | Every buffer, queue, table and wait has a configured upper bound. No unbounded growth anywhere. |
| I-2 | Work per received byte is O(1) amortized. No regex, no backtracking, no rescanning the buffer from the start. |
| I-3 | Ambiguity is rejected: when two readings of a message are possible, respond 400 and close. |
| I-4 | Wire data is bytes, never String. Header values and paths are not assumed to be UTF-8. \[VERIFY String validity guarantees\] |
| I-5 | Shared-nothing: one core owns a connection for its whole life. Cross-core communication is by message queues only. |
| I-6 | Handlers receive borrowed views into connection buffers, valid until the handler returns. Retaining data requires copying. |
| I-7 | Zero heap allocation per request in steady state: buffer pools, a per-request arena, slab-allocated connections. |
| I-8 | Deadlines use the monotonic clock. The wall clock is used only for the Date header and logs. |
| I-9 | Overload is explicit: shed early with 503 and Retry-After instead of queueing silently. |
| I-10 | Every failure maps to exactly one status code, one close policy, one metric and one log event (section 13). |
| I-11 | Engines are interchangeable behind one contract. Client-visible behavior MUST be identical across engines. |

## 2. L0: OS layer

L0 exposes a small, platform-neutral surface: listen, accept, read, write/writev, sendfile, shutdown, close, poll/submit, monotonic and wall clocks, resource limits, signals. Linux x86-64 and arm64 are the targets; macOS (kqueue) is dev-only; Windows is a non-goal. \[VERIFY how libc is called from Mojo: the ffi module’s external\_call, and struct layouts for sockaddr, epoll\_event, iovec\]

### 2.1 Listener and socket options

| Option | Setting | Why |
| --- | --- | --- |
| accept4 flags | SOCK\_NONBLOCK and SOCK\_CLOEXEC | Saves two syscalls per accept; CLOEXEC stops fds leaking into child processes. |
| SO\_REUSEADDR | on | Restart without ‘address in use’ while old sockets sit in TIME\_WAIT. |
| SO\_REUSEPORT | on (per-core engine) | One listener per core; the kernel hashes connections across them. |
| listen backlog | 1024; effective = min(value, net.core.somaxconn) | The kernel silently caps it. Old kernels default somaxconn to 128 (4096 since Linux 5.4). Log the effective value at startup. |
| TCP\_NODELAY | on, set explicitly on every accepted socket | Avoids the Nagle plus delayed-ACK stall of roughly 40 ms on split writes. |
| TCP\_USER\_TIMEOUT | 30 s | Kills connections with unacknowledged data to a dead peer; the default retransmission give-up is about 15 minutes. |
| SO\_KEEPALIVE | off | App-level idle timeouts cover it; kernel default probes only start after 2 hours. |
| SO\_RCVBUF, SO\_SNDBUF | do not set | Setting them disables kernel buffer autotuning. Change only with benchmarks. |
| SO\_LINGER | off; (on, 0) only to abort abusive peers | Zero linger sends RST instead of FIN and discards unsent data. |
| TCP\_DEFER\_ACCEPT | off by default | Hides silent connections from your timeouts and metrics; enable only if accept-queue churn from idle connects is measured. |
| IPV6\_V6ONLY | off (dual-stack) | One listener serves both address families. |

### 2.2 Process setup

- **L0-PROC-01** At startup raise the RLIMIT\_NOFILE soft limit to the hard limit and log both.
- **L0-PROC-02** Compute the fd budget: `max_connections + upstream_pool_sizes + listeners + log/files + 64 reserve`. Refuse to start if the budget exceeds the limit.
- **L0-PROC-03** Ignore SIGPIPE (or use MSG\_NOSIGNAL on every send) and treat EPIPE as an ordinary close.
- **L0-PROC-04** Block all signals in worker threads. SIGTERM, SIGINT, SIGHUP and SIGUSR1 are consumed by one thread via signalfd or a self-pipe and turned into engine events.
- **L0-PROC-05** Optionally pin each core’s thread to a CPU; never pin more than one loop per CPU.

### 2.3 Error policy

| Call | Errno | Action |
| --- | --- | --- |
| accept | EAGAIN | Queue drained; return to poll. |
| accept | EINTR, ECONNABORTED, EPROTO | Retry; count `accept_errors_total{kind}`. |
| accept | EMFILE, ENFILE | Run the spare-fd protocol (2.4); pause accept 100 ms, doubling to 1 s. |
| accept | ENOBUFS, ENOMEM | Pause accept with backoff; alert. |
| read | EAGAIN | Wait for readiness. |
| read | ECONNRESET, ETIMEDOUT | Close immediately, no response. |
| read | 0 (EOF) | Peer half-closed. Mid-parse: close. Response pending: finish writing, then close. |
| write | EAGAIN | Queue the remainder, wait for writability. |
| write | EPIPE, ECONNRESET | Close; cancel the handler through its cancellation token. |

### 2.4 Spare-fd protocol (EMFILE)

When accept fails with EMFILE the pending connection stays in the kernel queue, the listener stays readable, and a level-triggered loop spins at 100% CPU serving nothing.

1. At startup open `/dev/null` and keep it as `spare_fd`.
2. On EMFILE: close `spare_fd`, accept once, immediately close that connection (shed it), reopen `spare_fd`.
3. If the condition persists, pause accept and back off. Expose `fd_in_use_ratio` as a gauge and alert at 80%.

### 2.5 Connection identity (the epoll ABA problem)

A closed fd number is reused by the next accept, so an event already queued for the old connection can be delivered to the new one. **L0-ID-01:** each connection slot carries a generation counter; the epoll token is `(slot_index, generation)` packed into 64 bits, and events with a stale generation are dropped.

### 2.6 Clocks

- **L0-CLK-01** Deadlines use CLOCK\_MONOTONIC (or MONOTONIC\_COARSE where 1 to 4 ms resolution is acceptable). The loop reads the clock once per iteration and passes `now` down; per-connection clock calls are forbidden on the hot path.
- **L0-CLK-02** The wall clock is read at most once per second to refresh the cached `Date` header.

### 2.7 Kernel feature matrix

| Feature | Min Linux | Use |
| --- | --- | --- |
| epoll, accept4 | 2.6.28 | Baseline engine |
| SO\_REUSEPORT | 3.9 | Per-core listeners |
| EPOLLEXCLUSIVE | 4.5 | Shared listener without thundering herd |
| io\_uring basic | 5.1 | Experimental engine |
| io\_uring multishot accept, provided buffer rings | 5.19 | Memory scales with active connections |
| io\_uring multishot recv | 6.0 | Fewer submissions |

Target a 6.1+ LTS kernel for the io\_uring engine. Some container runtime default seccomp profiles block io\_uring entirely, so the server MUST probe at startup and fall back to epoll with a log line. \[VERIFY\]

## 3. L1: Engines

### 3.1 Engine contract

The contract is completion-style with owned buffers, because readiness can be emulated on top of completion cheaply and the reverse cannot.

```
ops    (L2/L3 -> engine): accept(listener), read(conn, buf), write(conn, iovecs),
                          close(conn, mode), set_deadline(conn, t), wake(core)
events (engine -> L2/L3): Accepted(conn), ReadDone(conn, n|err), WriteDone(conn, n|err),
                          DeadlineFired(conn, kind), Woken(core), Shutdown
```

**L1-CONTRACT-01** Client-visible behavior (status codes, close behavior, header bytes) MUST be identical across engines; the conformance suite runs against each.

### 3.2 Engines

| Engine | Model | Use it when | Notes |
| --- | --- | --- | --- |
| E1 thread-per-connection | One blocking thread per connection; SO\_RCVTIMEO and SO\_SNDTIMEO for timeouts | Under about 500 connections; simplest to debug; the reference implementation | Hard cap = max threads; small stacks. The accept thread answers 503 above the cap. |
| E2 epoll, single loop | One thread, level-triggered | Dev and small deployments | Handlers MUST NOT block; blocking work goes to the pool. |
| E3 epoll, thread-per-core | N loops, SO\_REUSEPORT, shared-nothing | **Default for production** | Each core owns slab, timers, buffer pool, metrics shard. |
| E4 io\_uring | E3 with io\_uring instead of epoll | Experimental, behind a flag | Must beat E3 in your own benchmark to ship; many HTTP workloads gain little. |

### 3.3 Per-core runtime (E3)

Each core owns exactly: its listener, its poll instance, a preallocated **connection slab** (array indexed by slot, with a free list), a **timer wheel**, a **buffer pool**, an **arena** pool, a **metrics shard**, and an **inbox** (MPSC queue plus eventfd) for results returning from the handler pool. No locks on the hot path.

### 3.4 Connection state machine

| State | Buffers held | Armed deadline | Exits |
| --- | --- | --- | --- |
| Idle | none (slot only) | idle\_timeout (75 s) | readable: ReadingHead; deadline: Closed |
| ReadingHead | read buffer (4 KiB, grows to max\_header\_bytes) | header\_timeout (10 s total, plus minimum rate) | head complete: ReadingBody or Dispatched; error: Responding(error) |
| ReadingBody | body buffer or stream | body minimum rate (see 6.2) | body complete: Dispatched; limit or timeout: Responding(error) |
| Dispatched | request buffers pinned | handler deadline | response ready: Writing; deadline: cancel and 503; peer hang-up: cancel |
| Writing | output iovecs (bounded) | write\_timeout (30 s, progress-based) | drained: Idle or Draining; stalled: Closed |
| Draining (lingering close) | tiny | linger 2 s | peer EOF or deadline: Closed |
| Closed | none | none | slot returns to the free list, generation incremented |

- **L1-SM-01** Only the table above may change a connection’s state; transitions are logged at trace level with the connection id.
- **L1-SM-02** While Dispatched, keep read interest only to detect hang-up (EPOLLRDHUP or EOF) and to buffer pipelined bytes up to the read buffer cap; on hang-up, flip the cancellation token.
- **L1-SM-03** Close after any framing error, after any error response sent before the body was fully consumed, and whenever `Connection: close` was sent.
- **L1-SM-04** Closing with unread inbound data makes the kernel send RST, and the client may lose your error response. Every error close uses a lingering close: write the response, `shutdown(SHUT_WR)`, read and discard for up to `linger_ms`, then close.

### 3.5 Fairness and starvation control

- Accept at most `accept_batch = 64` connections per wakeup.
- Read at most `reads_per_wakeup = 4` times per connection per loop iteration, then move on.
- Process at most `events_per_iteration = 256` ready events, then re-check timers and the inbox.
- **L1-FAIR-01** The loop records `loop_lag_ms` (actual minus intended iteration start) per core. This is the signal behind overload protection (6.7).

### 3.6 Handler execution

Handlers run on a bounded **worker pool**, never on the I/O loop, unless a route is explicitly marked `inline` (pure, non-blocking, under 50 microseconds, such as health checks). The pool has a bounded queue (`pool_queue_max`); when full, the request is rejected with 503 immediately. Results return to the owning core through its inbox, so all socket writes stay on the owning loop.

### 3.7 Timers

A hashed timing wheel per core: 100 ms tick, 4096 slots, lazy cancellation (each connection stores its authoritative deadline; a wheel entry that fires early is reinserted). The poll timeout is the time to the next non-empty slot. Idle-class timeouts need only second-level precision, which keeps timer cost O(1) per packet.

### 3.8 Buffer pools and write queues

- **L1-BUF-01** A connection holds no read buffer while Idle. On first readability a 4 KiB buffer is borrowed and grown in steps up to `max_header_bytes`; after the head, the body is read into a separate bounded buffer or stream.
- **L1-BUF-02** After a request completes with no residual bytes, the buffer returns to the pool. Residual pipelined bytes are compacted to the front, never copied into a new allocation.
- **L1-BUF-03** Pool exhaustion applies backpressure: stop reading (remove read interest) and shed new accepts. Never allocate past the cap.
- **L1-OUT-01** Output queue high watermark 256 KiB, low watermark 64 KiB: above high, stop reading new requests from that connection; resume below low.
- **L1-OUT-02** Use writev for header plus body in one syscall and sendfile for file bodies; do not concatenate.
- **L1-BUF-04** Buffers that held data from a route flagged `sensitive` (auth endpoints) are zeroed on release and are never logged raw.

### 3.9 Balancing across cores

SO\_REUSEPORT hashes by 4-tuple, so a few heavy long-lived connections can unbalance cores. Mitigations: (a) `max_requests_per_connection = 1000` and `max_connection_age = 10 min` (plus or minus 10% jitter), after which the server sends `Connection: close` so clients rebalance, which also lets new instances take load after a scale-out; (b) the handler pool is shared across cores, so CPU-heavy handlers balance even when I/O does not; (c) per-core `connections` and `loop_lag` gauges make imbalance visible.

## 4. L2: HTTP/1.1 core

### 4.1 Scope

HTTP/1.1 and HTTP/1.0 request parsing and response serialization (RFC 9110 and 9112). HTTP/0.9 is rejected. Upgrade requests, including `Upgrade: h2c`, are ignored and never honored: h2c upgrade is a known request-smuggling vector.

### 4.2 Parser design

- **L2-PARSE-01** Incremental and resumable: `feed(bytes) -> NeedMore | Head(consumed) | Error(code)`. Parser state is a small per-connection struct (state enum, offsets, counters).
- **L2-PARSE-02** Single forward pass, table-driven (256-entry token and value class tables), with SIMD scanning for CRLF and delimiters where Mojo makes it cheap. No regex, no backtracking.
- **L2-PARSE-03** Output is offsets (start and length as u32) into the connection buffer, never copies. The request view is invalid after the handler returns.
- **L2-PARSE-04** Header lookup is case-insensitive. Names are lowercased into a perfect-hash id for the roughly 40 headers the server itself reads; others are scanned linearly (max 100 headers).
- **L2-PARSE-05** Parser memory is O(1) beyond the buffer: no per-header allocation.

### 4.3 Limits

| Knob | Default | Exceeded gives |
| --- | --- | --- |
| max\_request\_line\_bytes | 8192 | 414 URI Too Long |
| max\_header\_bytes (whole head) | 16384 | 431 |
| max\_header\_count | 100 | 431 |
| max\_body\_bytes (global default) | 64 KiB | 413 |
| max\_chunk\_ext\_bytes | 1024 | 400 |
| max\_trailer\_bytes | 4096 | 431 |
| max\_requests\_per\_connection | 1000 | Connection: close on that response |
| max\_connections (per core and total) | from the fd budget | 503 at accept, then close |
| max\_connections\_per\_ip | 256 (key is the client IP from 7.1) | 503 |

Per-route overrides may raise a limit only by explicit opt-in (file uploads), never by default.

### 4.4 Message framing decision table (RFC 9112 section 6.3, strict)

| Condition (checked in order) | Result |
| --- | --- |
| Response to HEAD, or status 1xx, 204, 304 | No body, regardless of headers |
| Both Transfer-Encoding and Content-Length present | **400 and close.** The RFC lets TE win; we refuse the ambiguity |
| Transfer-Encoding present | Must be exactly `chunked` as the final coding, else 400 (501 for unsupported codings); not allowed in HTTP/1.0 |
| Content-Length present | Digits only: no sign, no hex, no inner whitespace; must fit u64 and the body limit; multiple Content-Length fields, even equal ones, give 400 |
| Neither (request) | Body length 0 |
| Neither (response) | The server never relies on close-delimited bodies for 1.1 clients; it uses chunked |

### 4.5 Strictness table

| Input | Action |
| --- | --- |
| Bare LF or bare CR as a line terminator | 400, close |
| Whitespace between header name and colon | 400 (RFC 9112 requires rejection) |
| Obsolete line folding | 400 |
| Header name containing a non-token byte | 400 |
| Header value containing NUL, CR, LF or other control bytes (HTAB allowed) | 400 |
| Missing Host in HTTP/1.1, duplicate Host, or Host with userinfo | 400 |
| Request-target forms | origin-form accepted; absolute-form accepted (Host derived consistently); authority-form only for CONNECT (answered 501); asterisk-form only for OPTIONS |
| Fragment (`#`) in the request-target | 400 |
| Version other than HTTP/1.0 or HTTP/1.1 (case-sensitive) | 505 for other valid HTTP versions, 400 for garbage |
| Unknown method | 501. CONNECT and TRACE also 501 (TRACE enables cross-site tracing; never support it) |
| Expect other than `100-continue` | 417 |
| Request line or header split across reads | Fine: the parser is resumable |

### 4.6 Target and path handling

- **L2-URI-01** Split path and query at the first `?`. Route on **raw segments**: split on `/` first, then percent-decode each segment. `%2F` therefore stays inside its segment and cannot change routing.
- **L2-URI-02** Reject `%00`, malformed percent-escapes, and (by default) decoded segments that are not valid UTF-8. Decode once, never twice.
- **L2-URI-03** Resolve `.` and `..` segments before routing; a path escaping the root is 400.
- **L2-URI-04** Do not collapse `//`; it is a distinct path (404 unless a route matches). Trailing-slash policy is in 5.5.
- **L2-URI-05** Query parsing is lazy and bounded: max 100 parameters, max 8 KiB total, no nested bracket syntax (see 6.3).

### 4.7 Chunked request bodies

State machine: size line (hex, at most 16 digits, overflow-checked), then an optional bounded extension (ignored), data, CRLF, repeated, then the `0` chunk, bounded trailers (parsed and dropped by default), done. Decoded bytes count against max\_body\_bytes as they arrive, so a limit breach aborts mid-stream without buffering the rest.

### 4.8 Persistence, pipelining, 100-continue

- **L2-CONN-01** HTTP/1.1 is persistent by default; HTTP/1.0 only with `Connection: keep-alive`. Responses carry `Connection: close` whenever the server will close.
- **L2-CONN-02** Pipelined requests are parsed from buffered bytes but handled strictly one at a time, with responses in order. Buffered pipeline depth is bounded by the read buffer cap.
- **L2-EXPECT-01** On `Expect: 100-continue`: if routing or pre-body middleware rejects (auth, rate limit, Content-Length over the limit), send the final 4xx without ever sending 100, then a lingering close. Otherwise send `HTTP/1.1 100 Continue` once, when the handler first requests the body. Clients that never see 100 send the body anyway after about a second, so this is an optimization, not a correctness requirement.

### 4.9 Response serializer

- **L2-RESP-01** The status line is always `HTTP/1.1`, whatever the request version. Reason phrases come from a fixed table.
- **L2-RESP-02** Server-owned headers are Content-Length, Transfer-Encoding, Connection, Date and Upgrade. A handler that sets one is dropped, logged once per route, and counted in `handler_forbidden_header_total`.
- **L2-RESP-03** `Date` is a cached IMF-fixdate string (`Thu, 17 Dec 2026 10:00:00 GMT`) refreshed once a second. It needs only an epoch-to-civil-date routine, no timezone database.
- **L2-RESP-04** No `Server` header by default, and never a version string.
- **L2-RESP-05** Framing: known size gives Content-Length; unknown size gives chunked (1.1 clients). For HTTP/1.0 clients with unknown size, buffer up to a limit or close-delimit and close. HEAD gets the GET headers and no body. 1xx, 204 and 304 carry no Content-Length and no body.
- **L2-RESP-06** Header names must be tokens; values containing CR, LF or NUL are refused at serialization (the request becomes a logged 500, never a malformed response). Response head max 16 KiB.
- **L2-RESP-07** The header model is an ordered multimap. `Set-Cookie` is always emitted as separate lines, never comma-joined.
- **L2-RESP-08** A declared Content-Length is enforced: writing more or fewer bytes aborts the connection with no clean terminator. A chunked stream that fails is aborted without the final zero chunk, so truncation is visible to the client.
- **L2-RESP-09** Server-generated errors use fixed small bodies, `application/problem+json` (RFC 9457) with `type`, `title`, `status`, `request_id`. They never echo request bytes, always carry `Cache-Control: no-store` and the baseline security headers (6.9), and carry `Connection: close` whenever framing cannot be trusted.
- **L2-RESP-10** Commit point: once the first response byte is on the wire the status can no longer change. A failure after that point aborts the connection.

### 4.10 Request-smuggling defense checklist

1. The strict framing table (4.4) is the only framing logic; there are no fallbacks and no ‘be liberal’ paths.
2. Ambiguity gives 400 and close. Never repair a malformed message.
3. **L2-CONN-03 (the CL.0 defense)** If a route does not consume the request body, the server still frames it: discard up to `drain_limit = 64 KiB` of declared body, otherwise close. Leftover body bytes MUST NEVER be parsed as the next request.
4. A connection is never reused after a parse error or after an error response sent with an unread body.
5. Ignore `Upgrade` entirely (no h2c, no WebSocket in v1).
6. Run differential tests of your parser against llhttp and httparse, and run the server behind nginx, Caddy and Envoy in CI against the HTTP Garden corpora.
7. Obfuscation cases that MUST be in the corpus: `Transfer-Encoding : chunked`, `Transfer-Encoding: xchunked`, tab-prefixed values, duplicate TE and CL in both orders, CL with a leading plus, and chunk sizes with 17 or more hex digits.

## 5. L3: Application layer

### 5.1 Handler contract

```
trait Handler:
    fn serve(self, req: Request, mut ctx: Context) raises -> Response

struct Server[H: Handler, E: Engine]:   # handler type is a compile-time parameter
    ...
```

- **L3-H-01** Handlers are synchronous and run on the worker pool. They may block (database, outbound HTTP) but only within `ctx.deadline`, and must check `ctx.cancelled()` at I/O boundaries.
- **L3-H-02** `Request` is borrowed (I-6). Anything kept past return must be copied into owned memory first.
- **L3-H-03** The return value is a `Response` value, which makes handlers unit-testable without sockets.
- **L3-H-04** `Response.body` is a variant: `Bytes` (owned or static), `Stream` (pull source: `next(buf) -> n | End | Err`, driven by the server under backpressure) or `File(fd, offset, len)` (served with sendfile).
- **L3-H-05** A raised error goes through the error mapper (5.4). Handlers never write to the socket.
- Making the handler a type parameter lets the compiler inline the whole chain: no virtual dispatch, no allocation for the chain. The cost is that middleware is composed at compile time (5.6). \[VERIFY parametric traits and conditional conformance in current Mojo\]

### 5.2 Core types

| Type | Contents |
| --- | --- |
| Request | method (enum), raw target view, path segments (lazy), query (lazy), version, header view, body (`BodyReader`: bounded, streaming or buffered), client address (resolved per 7.1), `is_tls` (from trusted proxy signal) |
| Response | status (u16), header multimap, body variant |
| HeaderMap | ordered multimap over byte slices; `get` (first), `get_all`, case-insensitive; `append` is the only way to add a second value |
| BodyReader | `read(buf) -> n`, `remaining_limit`, `consumed`; reading past the route limit raises `TooLarge` |

### 5.3 Context

Context is passed explicitly. There are no thread-locals and no globals, which keeps tests and multi-threading simple.

| Field | Meaning |
| --- | --- |
| request\_id | Validated inbound or generated (6.1) |
| trace | Parsed W3C `traceparent` (trace id, parent span id, flags) |
| deadline | Monotonic nanoseconds; defaults to `now + handler_timeout` |
| cancel | Atomic flag set on client hang-up, deadline expiry, or forced shutdown |
| arena | Per-request bump allocator, reset after the response is written |
| route | Route id and template string (for logs and metric labels) |
| principal | Typed slot filled by auth middleware |
| logger | Handle with request\_id and route pre-attached |

- **L3-CTX-01** Outbound calls (database, HTTP) take the Context and inherit its deadline minus a 10% margin.
- **L3-CTX-02** A Context MUST NOT outlive its request; it points into the arena.

### 5.4 Error model and mapping

| Raised or returned | Client sees | Notes |
| --- | --- | --- |
| HttpError(status, code, detail) | That status, problem+json | Detail is app-authored and safe to show |
| TooLarge | 413 | Close after lingering drain |
| DeadlineExceeded (nothing written yet) | 503 with Retry-After (504 if an upstream timed out) | Handler result is discarded |
| Cancelled (client gone) | Nothing | Counted, not logged as an error |
| Any other error | 500 with a generic body | Message goes to the log with request\_id, never to the client in production |
| Process fault or abort | Connection reset | The supervisor restarts the worker process (L4) |

### 5.5 Router

- **L3-ROUTE-01** Compressed radix tree over path segments. Precedence: static segment, then typed parameter, then catch-all. No regex in route patterns.
- **L3-ROUTE-02** Typed parameters: `{id:u64}`, `{slug}` (non-empty, no `/`), `{rest...}` (last segment only). A failed type check is a 404, not a 400, because the resource does not exist.
- **L3-ROUTE-03** Conflicting or ambiguous routes are a build-time error, detected while composing the route table at compile time. \[VERIFY compile-time metaprogramming limits\]
- **L3-ROUTE-04** 404 when no path matches; 405 with an `Allow` header when the path matches but the method does not. HEAD is served from GET automatically (body stripped). OPTIONS is answered automatically with `Allow`, and CORS preflight is handled earlier (6.10).
- **L3-ROUTE-05** Trailing slash policy: strict by default (`/a` and `/a/` are different, the other is 404). Optional `redirect` mode answers 308 to the canonical form; use 308, never 301, so methods are preserved.
- **L3-ROUTE-06** Paths are case-sensitive.
- **L3-ROUTE-07** The matched route template (for example `/users/{id}`) is stored in Context and used as the label for logs and metrics. Unmatched requests are labeled `__unmatched__`, never with the raw path.

### 5.6 Middleware: composition and ordering

A middleware is a type that wraps another handler type. Each may act in up to three phases: **on\_head** (after headers are parsed, before the body is read: cheap rejections), **around** (wraps the handler), and **on\_response** (decorates or transforms the outgoing response).

Order, outermost first:

| # | Middleware | Phase | Why here |
| --- | --- | --- | --- |
| 1 | Metrics and access log | around | Outermost, so shed, rate-limited and error responses are counted |
| 2 | Security headers | on\_response | Covers every response, including server-generated errors |
| 3 | Correlation and trace ID | on\_head | Every later log line needs it |
| 4 | Overload gate | on\_head | Shed before spending any other work |
| 5 | CORS (including preflight) | on\_head | Preflights must not need auth and must not consume quota |
| 6 | Global rate limit (IP class) | on\_head | Cheap abuse filter before auth |
| 7 | Route match | n/a | Required to know per-route policy |
| 8 | Auth | on\_head | Establishes the principal |
| 9 | Per-principal and per-route rate limits | on\_head | Needs the principal |
| 10 | Body limit, read, parse | around | After cheap rejections, so rejected requests never cost body bytes |
| 11 | Deadline setup | around | Starts the cancel token and timer |
| 12 | Handler | n/a |  |
| 13 | Compression | on\_response | Innermost transform, after headers are final |

**L3-MW-01** The order is fixed in code and tested. Reordering requires an explicit opt-in in the composition expression, and a conformance test asserts that shed and rate-limited responses carry the security headers.

## 6. Middleware catalogue (Express parity and beyond)

Each entry lists the parity target from your Express service, what that setup does wrong or ignores, and the spec.

### 6.1 Correlation and trace IDs

**Parity:** a nanoid per request, written to the request header and `req.correlationId`.

**Gap:** it always overwrites, so an ID from an upstream gateway or another service is discarded and distributed traces break at your service.

**Spec:**

- **L3-ID-01** Accept an inbound `X-Request-Id` only if it is 8 to 128 bytes of `[A-Za-z0-9._-]`; otherwise generate a new 128-bit random ID (hex). The restricted charset also prevents log injection.
- **L3-ID-02** Parse `traceparent` per W3C Trace Context (55 bytes, version 00); on a parse error ignore it and start a new trace. Propagate it on outbound calls with a fresh span id.
- **L3-ID-03** Echo the ID in `X-Request-Id`, in every log line, and in every problem+json body.
- **L3-ID-04** IDs come from a per-core PRNG seeded from getrandom. They are not secrets and MUST NOT be used as CSRF tokens or session values.

### 6.2 Read-side limits and the minimum-rate rule

**Parity:** none (Node’s server has coarse built-in timeouts only).

**Spec:**

- **L3-READ-01** Header phase: `header_timeout = 10 s` total from the first byte.
- **L3-READ-02** Body phase: after a 10 s grace, the connection must sustain `min_body_rate = 1 KiB/s` over a rolling 5 s window, or the request is aborted with 408. This is the mod\_reqtimeout idea: a fixed total deadline punishes honest slow uploads, while a rate floor catches drip-feed attacks.
- **L3-READ-03** Total body time cap: `max(30 s, declared_length / min_body_rate)`, hard-capped at 10 minutes for opted-in upload routes.
- **L3-READ-04** If Content-Length exceeds the route limit, answer 413 immediately, before reading any body and without sending 100-continue. Chunked bodies are counted as they stream.
- **L3-READ-05** Metric: `read_timeouts_total{phase=header|body|idle}`.

### 6.3 Body parsers: JSON, urlencoded, cookies

**Parity:** `express.json({limit: '64kb'})`, `express.urlencoded({extended: true})`, `cookieParser()`.

**Gaps:** (a) `express.json` silently skips bodies whose Content-Type does not match and leaves an empty body, a classic source of auth bugs where a missing field is treated as absent instead of the request being rejected. (b) `extended: true` uses bracket syntax (`a[b][c]=1`), a source of prototype-pollution and parameter-pollution bugs. (c) JSON duplicate keys are parsed differently by different parsers, so a gateway and a service can disagree about what a request says.

**Spec (JSON):**

- **L3-JSON-01** Default limit 64 KiB (parity), per-route override. Applied to decoded bytes.
- **L3-JSON-02** A route declares its body type. Mismatched Content-Type gives 415; a required but empty body gives 400. UTF-8 only; a BOM is rejected.
- **L3-JSON-03** Parser limits: nesting depth 32, 1000 members per object, 10000 total nodes. Duplicate keys are rejected. NaN, Infinity and lone surrogates are rejected. Integers beyond 2^53 are surfaced as exact integers or rejected, never silently rounded.
- **L3-JSON-04** The parser reads straight from the connection buffer with no intermediate copy, and a failure returns 400 with a byte offset only, never an echo of the input.
- **L3-JSON-05** Request `Content-Encoding` is rejected with 415 unless request decompression is enabled (8.4).

**Spec (urlencoded):**

- **L3-FORM-01** Flat `key=value` only (the `extended: false` behavior). Bracket nesting is not supported. Limits: 64 KiB body, 200 fields.
- **L3-FORM-02** Duplicate keys are preserved in order; `get` returns the first and `get_all` returns all. `+` decodes to a space in form bodies and query strings, and is a literal plus in paths.

**Spec (cookies):**

- **L3-COOKIE-01** Lazy parse of the `Cookie` header: max 8 KiB and 50 cookies. Names must be tokens, values may be quoted, and nothing is percent-decoded implicitly. On duplicate names the first wins.
- **L3-COOKIE-02** Signed cookies use HMAC-SHA256 with a key list for rotation (sign with the first key, verify against all) and a constant-time compare.
- **L3-COOKIE-03** The `Set-Cookie` builder defaults to `Secure; HttpOnly; SameSite=Lax` for auth cookies, prefers Max-Age over Expires, caps each cookie at 4096 bytes, and supports the `__Host-` prefix (which requires Secure, Path=/, and no Domain). `SameSite=None` requires Secure.

### 6.4 Handler timeouts and cancellation

**Parity:** a 30 s timeout that logs and answers 408.

**Gaps:** (1) 408 means the client was slow sending the request, so it is the wrong code for a slow handler: use 503 (with Retry-After if retrying is sensible) or 504 when an upstream timed out. (2) Express-style timeout middleware only responds early; the handler keeps running, holds its database connections, and later tries to write to a finished response. The work is wasted and side effects still happen.

**Spec:**

- **L3-TO-01** `ctx.deadline = now + handler_timeout` (default 30 s, per-route override). A client-supplied shorter deadline header is honored, never a longer one.
- **L3-TO-02** At the deadline: set the cancel token, send 503 immediately if no response bytes were written, discard whatever the handler eventually returns, and count `handler_deadline_total{route}`. If streaming had begun, abort the connection.
- **L3-TO-03** All outbound clients take the Context and check cancellation at suspension points. Long CPU loops call `ctx.check()`.
- **L3-TO-04** A worker thread cannot be killed, so the pool tracks workers running past deadline plus a 5 s grace as `workers_stuck`. When stuck workers exceed 25% of the pool, readiness goes unhealthy and the supervisor replaces the process.
- **L3-TO-05** Only idempotent requests are retried automatically, and outbound deadlines are propagated, not reset.

### 6.5 Compression

**Parity:** `compression({level: 6, threshold: 15 * 1000, filter})` with an `x-no-compression` request-header bypass and the default content-type filter.

**Spec:**

- **L3-GZ-01** Negotiate from `Accept-Encoding` with q-values. Supported: `br` (dynamic level 4), `gzip` (level 6, parity), optional `zstd` (level 3). Server preference breaks q ties.
- **L3-GZ-02** Threshold: parity profile is 15000 bytes. Recommended default is 1024: below roughly one TCP segment (about 1.4 KB) compression saves no packets. At 15000 bytes, typical JSON auth responses are never compressed, so the setting is nearly a no-op for them.
- **L3-GZ-03** Skip when: the body is under the threshold; `Content-Encoding` is already set; `Cache-Control: no-transform`; status 204, 206 or 304; HEAD; the content type is not on the compressible allowlist (text/\*, JSON and +json, XML and +xml, JavaScript, SVG); or the request carries `x-no-compression` (parity).
- **L3-GZ-04** `Vary: Accept-Encoding` MUST be set on every response whose representation depends on it, **including the uncompressed ones** (below threshold, skipped). Omitting it on the small-response path poisons shared caches.
- **L3-GZ-05** When compressing, a strong ETag MUST change (suffix per coding) or become weak (`W/`); the representation is different.
- **L3-GZ-06** Streaming: `text/event-stream` is never compressed by default; compressed streams flush with a sync flush at each logical message.
- **L3-GZ-07** Compression runs on the worker pool. A semaphore of N (cores) bounds concurrent compressions; above it, or under overload (6.7), skip compression and count `compression_skipped_total{reason}`. This is a free brownout lever.
- **L3-GZ-08** Compressor contexts (a zlib deflate state is hundreds of KiB) are pooled per worker, never allocated per response. Cache compressed bodies for static and semi-static content keyed by ETag and coding.
- Library: zlib-ng or libdeflate via FFI. libdeflate is one-shot and fastest for bodies up to about 1 MiB. \[VERIFY FFI linking story\]
- See 8.3 for BREACH, which constrains when compressing secrets is safe.

### 6.6 Rate limiting

**Parity:** Redis-backed fixed window, 500 requests per 15 minutes per IP, 429 with a message, standard headers, a logging handler.

**Gaps in that setup:**

1. A fixed window allows up to double the limit across a window boundary (500 at 14:59, 500 at 15:00).
2. Behind a proxy, the key is the proxy’s IP unless trusted-proxy parsing is configured, so all users share one bucket. See 7.1.
3. When Redis is unavailable, many limiters fail closed by default, so a Redis blip becomes a full API outage.
4. Per-IP only: mobile carrier NAT (very common in India) puts thousands of users behind few addresses, so IP limits punish legitimate users and barely slow a botnet.
5. Login, OTP and password reset need far stricter, account-scoped limits than the general API.

**Spec:**

- **L3-RL-01** Default algorithm: **GCRA** (generic cell rate algorithm). State is one timestamp per key (the theoretical arrival time), updated atomically; there is no window boundary, and burst is explicit. Alternatives available per limiter: sliding-window counter, token bucket, and a concurrency limiter (max in-flight per key).
- **L3-RL-02** Parity profile: `rate = 500 per 900 s` (one request per 1.8 s) with `burst = 500`. This matches the average of the fixed window without the boundary double-burst.
- **L3-RL-03** Two tiers: a per-core local limiter (no network) as a pre-filter, and Redis as the shared authority. To cut round trips, cores lease batches of tokens from Redis (for example 10 at a time) and spend them locally.
- **L3-RL-04** Redis side is a single Lua script via EVALSHA running GCRA atomically, using Redis server time so client clock skew cannot matter. Key TTL = emission interval times burst. Use hash tags (`{key}`) for cluster compatibility. Call budget 5 to 10 ms.
- **L3-RL-05** Failure policy is per limiter. General API: `fail_open`, backed by a local fallback limiter at 2x the nominal rate to bound abuse. Login, OTP and password reset: `fail_closed`, because security outranks availability there. A circuit breaker around Redis stops every request paying a 10 ms timeout during an outage.
- **L3-RL-06** Keys: `route_class | principal-or-IP`. IPv4 uses the full address; IPv6 uses the /64 prefix (one user controls an entire /64). The client IP comes from 7.1, never from raw `X-Forwarded-For`.
- **L3-RL-07** Response: 429, integer `Retry-After`, and `RateLimit-Limit`, `RateLimit-Remaining`, `RateLimit-Reset` (header names are configurable because the IETF draft has changed shape across revisions), problem+json body. Health checks, metrics scrapes and CORS preflights are exempt from the general bucket; preflights get a separate small bucket.
- **L3-RL-08** Logging mirrors parity (ip, path, method, request\_id) but is sampled: log the first 10 denials per key per minute, then count only, so a flood cannot turn the limiter into a log-volume attack.
- **L3-RL-09** `count_on: failure` mode (the equivalent of skipSuccessfulRequests) counts only failed attempts, for login lockouts.

Auth endpoint defaults:

| Endpoint class | Per account and IP | Per IP | Global alarm |
| --- | --- | --- | --- |
| Login | 5 per minute | 20 per minute | 1000 per minute |
| Password reset request | 3 per hour | 10 per hour | alert on spike |
| OTP verify | 5 attempts, then lock with exponential backoff | 20 per hour | alert on spike |

### 6.7 Overload protection

**Parity:** overload-protection samples event-loop delay every 5 ms and answers 503 with `Retry-After: 1` when it exceeds 100 ms; heap and RSS limits are disabled.

**Spec:** Mojo has no single Node event loop, so overload is measured from several signals:

- **L3-OVL-01** Signals: per-core `loop_lag_ms` (L1-FAIR-01); worker-pool **queue delay** (time from enqueue to dequeue); in-flight requests against a limit; memory (RSS or cgroup `memory.current` against `memory.max`, plus buffer pool occupancy); fd ratio; and Linux pressure stall information (`/proc/pressure/cpu`, cgroup v2 `cpu.pressure`) where available.
- **L3-OVL-02** Parity mode: shed when loop lag exceeds 100 ms, exit shedding below 50 ms sustained for 5 s (hysteresis prevents flapping).
- **L3-OVL-03** Recommended mode: control **queue delay, not queue length** (the CoDel idea). If the minimum queue delay over a 100 ms interval stays above target, start dropping a rising fraction of new work, not all of it.
- **L3-OVL-04** Priority classes set per route: P0 health, readiness, metrics (never shed); P1 authentication and token refresh (shed last); P2 normal API; P3 bulk and background (shed first). Client-supplied priority headers are ignored.
- **L3-OVL-05** A shed answers 503 with `Retry-After` of 1 plus 0 to 2 s of random jitter (synchronized retries create the next wave), optionally with `Connection: close` to push clients toward other instances, and a problem+json body of type `overloaded`.
- **L3-OVL-06** Shedding is decided at head-parse time from atomic reads only, before the body is read. A shed must cost microseconds, or the shedding itself becomes the overload.
- **L3-OVL-07** Memory guard: refuse new work above 85% of the cgroup limit and fail readiness; the supervisor restarts above 95%.
- **L3-OVL-08** Metrics: `shed_total{reason,class}`, `queue_delay_seconds` histogram, `in_flight`, `loop_lag_seconds{core}`.

### 6.8 Outbound limiter, bulkheads and circuit breakers

**Parity:** Bottleneck with `minTime: 200` (5 per second), `maxConcurrent: 5`, `reservoir: 10`, shared across instances through Redis under one group id.

**Gaps:** (1) In Bottleneck a `reservoir` with no `reservoirRefreshInterval` and `reservoirRefreshAmount` is a one-time quota, not a burst allowance: after 10 jobs the limiter stops until the reservoir is refilled by hand. Your comment says ‘initial burst’, so this is most likely unintended; verify it in your service. (2) The queue is unbounded unless `highWater` is set, so a slow dependency turns into unbounded memory and latency.

**Spec:**

- **L3-OUT-01** `OutboundLimiter { rate: 5/s, burst: 10, max_concurrent: 5, queue_max: 100, queue_timeout: 2 s, scope: instance | cluster }`. Token-bucket semantics with continuous refill.
- **L3-OUT-02** The queue is always bounded. When it is full or a wait exceeds `queue_timeout`, fail fast with a distinct error mapped to 503 (never an unbounded wait).
- **L3-OUT-03** Cluster scope reuses the Redis GCRA lease mechanism from 6.6.
- **L3-OUT-04** **Bulkheads:** each dependency gets its own concurrency pool, so one slow upstream cannot consume every worker. Size a pool with Little’s law: concurrency is about request rate times p99 latency.
- **L3-OUT-05** **Circuit breaker** per dependency: closed, open, half-open. Open when the failure rate over a rolling window exceeds a threshold with a minimum request volume; stay open 30 s plus jitter; half-open admits a few probes.
- **L3-OUT-06** **Retry budget:** retries add at most 10% extra load per window; exponential backoff with full jitter; honor upstream `Retry-After`; retry only idempotent calls or calls carrying an idempotency key (8.1). Per-try timeout is always less than the remaining deadline.

### 6.9 Security headers

**Parity:** `helmet` with a CSP written for an HTML app, `noSniff`, frame deny, `Referrer-Policy: same-origin`, COEP off, HSTS commented out.

**Gaps:** a CSP naming style, font and image sources does nothing on JSON responses, so a JSON API needs a different, stricter profile. HSTS belongs at the TLS edge. If the security-header middleware is registered after the rate limiter or the error handler, those responses ship without it.

| Header | JSON API value | Notes |
| --- | --- | --- |
| X-Content-Type-Options | nosniff | Always |
| Content-Security-Policy | `default-src 'none'; frame-ancestors 'none'` | API routes. Keep your fuller policy only for routes that serve HTML (docs UI) |
| X-Frame-Options | DENY | Redundant with frame-ancestors; kept for old browsers |
| Referrer-Policy | no-referrer | Stricter than parity (`same-origin`); API responses are rarely navigated to |
| Cross-Origin-Resource-Policy | same-origin (helmet default) | Does not block CORS-enabled fetches |
| Cache-Control | `no-store` | Mandatory on auth, token and any per-user response |
| X-XSS-Protection | 0 | The old filter creates vulnerabilities; helmet disables it too |
| Strict-Transport-Security | `max-age=31536000; includeSubDomains` | Emit only when the request arrived over TLS per 7.4. Add `preload` only as a deliberate, near-irreversible decision. Prefer setting it at the TLS edge |
| Server, X-Powered-By | never emitted | No version fingerprinting |

- **L3-SEC-01** Security headers are an on\_response decorator at position 2 in the middleware order, and the L2 error generator applies the baseline subset itself, so server-generated errors are covered too.

### 6.10 CORS

**Parity:** one hard-coded origin (`http://localhost:5173`), a methods list, an allowed-headers list, `credentials: true`.

**Spec:**

- **L3-CORS-01** Origins come from config as an allowlist matched exactly on scheme, host and port. Wildcard subdomains only through an explicit suffix rule with a dot-boundary check (`example.com` must not match `evil-example.com`). Never reflect an arbitrary `Origin`. `Origin: null` is rejected.
- **L3-CORS-02** `Access-Control-Allow-Credentials: true` is sent only for allowlisted origins, and a wildcard origin together with credentials is a config-load error.
- **L3-CORS-03** Send `Vary: Origin` on every response whose CORS headers depend on the request origin, **including responses that carry no CORS headers**. Missing Vary enables cache poisoning.
- **L3-CORS-04** Preflight (`OPTIONS` with `Access-Control-Request-Method`) is answered at position 5, before auth and outside the main rate-limit bucket, with 204, `Allow-Methods`, `Allow-Headers` (only requested headers that are on the allowlist, matched case-insensitively) and `Access-Control-Max-Age` (default 600 s; browsers cap it, for example Chromium at 2 hours).
- **L3-CORS-05** `Access-Control-Expose-Headers` lists what browser JavaScript needs to read: `X-Request-Id`, `Retry-After`, `RateLimit-*`. Forgetting this is the most common reason client code cannot see rate-limit headers.
- **L3-CORS-06** Startup validation: a production environment with `localhost` or `127.0.0.1` origins in the allowlist fails to start unless explicitly overridden.
- **L3-CORS-07** CORS is not CSRF protection. For cookie-authenticated, state-changing routes, enable the optional `fetch_metadata_guard`: reject when `Sec-Fetch-Site` is `cross-site` (or `Origin` mismatches the allowlist) unless the route opts out.

### 6.11 Metrics

**Parity:** express-prom-bundle with method, path and status labels, a `project` label, process metrics with timestamps.

**Gaps:** (a) labeling by raw path creates unbounded cardinality (user ids, scanner traffic); (b) explicit client-side timestamps on default metrics disable Prometheus staleness handling, so dead series linger; (c) `/metrics` on the public port is reachable by anyone unless a proxy blocks it, and it dies exactly when the main port is overloaded.

**Spec:**

- **L3-MET-01** Labels come from the route table: `route` (template), `method`, `status_class` plus exact code for a fixed set. Unmatched requests use `route=__unmatched__`. Label sets are fixed at startup, so counters are preallocated arrays indexed by (route, method, status).
- **L3-MET-02** Counters and histograms are sharded per core and summed at scrape time with relaxed loads. No locks and no shared cache lines on the hot path.
- **L3-MET-03** Duration histogram buckets in seconds: 0.001, 0.002, 0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10. Separate size histograms for request and response bytes.
- **L3-MET-04** No explicit timestamps in exposition. Optional OpenMetrics exemplars attach `trace_id` to histogram samples.
- **L3-MET-05** `/metrics`, `/livez`, `/readyz` are served on a separate internal listener with its own small engine, priority P0, never shed, never rate limited.
- **L3-MET-06** Static labels (`project`, `version`, `instance`) go on a single `build_info` metric rather than on every series.

### 6.12 API documentation

**Parity:** a swagger JSON file read at startup, with a stub document if it is missing.

**Spec:**

- **L3-DOC-01** An OpenAPI 3.1 document is generated from the route table and handler signatures at compile time. It is the single source of truth, not a separate file that can drift.
- **L3-DOC-02** Served at `/openapi.json` with a strong ETag, `Cache-Control: public, max-age=300`, and compression. A docs UI is a separate route group that needs its own CSP (6.9) and is disabled in production by default.
- **L3-DOC-03** Docs that are not built return 404, never a 200 stub.

## 7. Edge and trust boundaries

The server usually sits behind Caddy, Envoy, nginx or a cloud load balancer. Most real-world security bugs in this area come from trusting data about the client that an attacker can set.

### 7.1 Client IP resolution

This decides whether your rate limiter keys on real users or on your own proxy. It is the Express `trust proxy` setting, made explicit.

- **L4-IP-01** Config: `trusted_proxies` (CIDR list).
- **L4-IP-02** If the TCP peer is not in the trusted set, the client IP is the peer address and `X-Forwarded-For` is ignored entirely.
- **L4-IP-03** If the peer is trusted, walk the `X-Forwarded-For` entries from the **right**, skipping addresses in the trusted set; the first untrusted address is the client. Never take the leftmost entry: the client controls it. Malformed or missing header gives the peer address. Multiple header lines are joined in order. Parse at most 1 KiB.
- **L4-IP-04** If your edge sets a single header (for example one containing the connecting IP) and overwrites any inbound value, you may use it, but only if the origin accepts connections solely from that edge (enforce with firewall or security group).
- **L4-IP-05** Strict IP parsing: IPv4 as four decimal octets with no leading zeros (`0177.0.0.1` is ambiguous across parsers), IPv6 without zone ids, IPv4-mapped IPv6 normalized to IPv4.
- **L4-IP-06** Log both the peer and the resolved client address.

### 7.2 PROXY protocol (v1 and v2)

When an L4 load balancer (for example AWS NLB or HAProxy) cannot add headers, it prepends the original client address to the TCP stream.

- **L4-PP-01** Enabled per listener, and **required** on that listener, never optional. If it were optional, a direct client could send its own PROXY header and forge its address. Accept it only from trusted source CIDRs.
- **L4-PP-02** The header is read before any HTTP bytes, with a 3 s timeout and a 4 KiB cap. v2 begins with the 12-byte signature `0D 0A 0D 0A 00 0D 0A 51 55 49 54 0A`; unknown TLVs are skipped.
- **L4-PP-03** TLS-termination information carried in the header feeds `is_tls` (7.4).

### 7.3 Host header and absolute URLs (relevant to auth flows)

- **L4-HOST-01** `allowed_hosts` config. A request whose Host is not on the list gets 421 Misdirected Request.
- **L4-HOST-02** Links in emails and redirects (password reset, verification, OAuth callbacks) are built from a configured canonical base URL, never from `Host` or `X-Forwarded-Host`. Otherwise an attacker can poison a reset link with their own host.

### 7.4 Scheme detection

- **L4-TLS-01** `is_tls` is true only if a trusted proxy signals it (PROXY protocol TLV, or `X-Forwarded-Proto` from a trusted peer). It drives HSTS emission, the `Secure` cookie requirement and redirect behavior. Redirecting HTTP to HTTPS is the edge’s job.

## 8. Production semantics that are rarely documented

### 8.1 Idempotency keys

Network retries are inevitable; duplicate side effects (double signups, double charges) are optional. For POST routes that create resources, support the `Idempotency-Key` header.

- **L3-IDEM-01** Scope the key per principal. Store: key, a fingerprint (method, route, body hash), state (`in_progress` or `completed`), and the response (status, selected headers, body up to 64 KiB) in Redis with a 24 h TTL.
- **L3-IDEM-02** Flow: SET-NX the key as `in_progress` with a lock TTL of handler deadline plus margin, then run the handler and store the result. A repeat with the same key and fingerprint returns the stored response with `Idempotent-Replayed: true`. A repeat while in progress returns 409 with `Retry-After`. The same key with a different fingerprint returns 422.
- **L3-IDEM-03** Do not store 5xx or timeout outcomes: they should be retryable.
- **L3-IDEM-04** The hard part is the crash window between the side effect and storing the result. Handlers must make the side effect and the idempotency record atomic (database transaction or outbox). What you get is effectively-once, never exactly-once.

### 8.2 Conditional requests, ETag and Range

- **L3-COND-01** GET handlers may supply an ETag. `If-None-Match` matching returns 304 with ETag, Cache-Control and Vary, and no body.
- **L3-COND-02** `If-Match` on PUT, PATCH and DELETE returns 412 on mismatch. This gives APIs optimistic concurrency and prevents silent lost updates.
- **L3-COND-03** Precondition evaluation follows RFC 9110 section 13.2.2 order: If-Match, If-Unmodified-Since, If-None-Match, If-Modified-Since, If-Range.
- **L3-COND-04** Range: supported only on `File` bodies. One range gives 206 with Content-Range; unsatisfiable gives 416; **multiple ranges are not supported** (overlapping-range amplification), so the header is ignored and 200 is served. `Accept-Ranges: bytes` appears only on file routes.
- **L3-COND-05** Cache-Control defaults: `no-store` for auth and per-user data; public caching is opt-in per route, and Vary must list every request header the response depends on.

### 8.3 Compression and BREACH

BREACH needs HTTPS, compression, a secret in the response body, and attacker-controlled input reflected in the same body, with the attacker able to repeat requests and observe compressed length.

- **L3-BREACH-01** Routes flagged `sensitive` (auth, token and CSRF-bearing responses) are never compressed. This costs nothing: those responses are tiny and usually under the threshold anyway.
- **L3-BREACH-02** Where a secret must share a compressed body with reflected input, mask it per response (XOR with a random pad) and rate limit. TLS-level compression stays disabled.

### 8.4 Request decompression and compression bombs

- **L3-DEC-01** Request `Content-Encoding` is rejected by default (415). If enabled, only `gzip` is accepted, never stacked codings.
- **L3-DEC-02** Inflate incrementally with an output cap equal to the route’s `max_body_bytes` (the limit applies to decoded bytes) and a maximum expansion ratio (100:1). Exceeding either aborts with 413. Decompression runs on the worker pool.

### 8.5 Connection lifecycle and load-balancer interplay

- **L4-LB-01** **Idle timeout ordering.** The server’s `idle_timeout` MUST exceed the idle timeout of every proxy or load balancer in front of it, so the front closes first and cleanly. Otherwise the server closes a connection at the instant the proxy reuses it, and the user sees a phantom 502. Check your balancer’s real value (ALB defaults to 60 s; NLB’s TCP idle timeout is 350 s as far as I know) and set the server above it. \[VERIFY for your infrastructure\]
- **L4-LB-02** **Few long-lived upstream connections break SO\_REUSEPORT balancing.** A proxy that keeps four keep-alive connections to eight cores leaves cores idle, because the hash spreads connections, not requests. Remedies: ask the proxy for more upstream connections (at least 4x cores), rotate connections (3.9), or attach a reuseport steering program (`SO_ATTACH_REUSEPORT_CBPF` or EBPF) that distributes round-robin. \[VERIFY\]
- **L4-LB-03** Streaming and long-poll routes may override `idle_timeout` but never the write timeout or the minimum-rate rules.
- **L4-LB-04** The close-versus-reuse race cannot be eliminated server-side. The defenses are timeout ordering (L4-LB-01) and clients retrying idempotent requests that fail on a reused connection.

### 8.6 Brownout: a graceful degradation ladder

Shedding is blunt. A ladder lets the server give up optional work first.

| Level | Trigger (with hysteresis) | Actions |
| --- | --- | --- |
| 0 normal | none | Full behavior |
| 1 light | queue delay above 20 ms for 5 s | Skip compression; drop debug logs and sampling to 1%; serve stale cached responses where allowed |
| 2 moderate | queue delay above 50 ms, or memory above 75% | Disable routes flagged `degradable` (expensive optional endpoints); shed class P3 |
| 3 heavy | loop lag above 100 ms, or memory above 85% | Shed P2 probabilistically (rising fraction); readiness goes unhealthy |
| 4 critical | sustained level 3 for 30 s | Only P0 and P1 are served; `Connection: close` on responses to rebalance clients |

- **L4-BROWN-01** The current level is a gauge (`degradation_level`) and appears in every access log line.
- **L4-BROWN-02** Moving up is fast (seconds); moving down requires 30 s below the lower threshold, so the system does not oscillate.

### 8.7 Retry storms and metastable failure

With three retries at each of three layers, one failed request becomes 27. Once a system is overloaded, retries can keep it overloaded after the original trigger is gone (a metastable failure).

- **L3-RETRY-01** **Deadline-aware dequeue:** when a worker takes a request off the queue, drop it without running if `ctx.deadline` has passed, since the client already gave up.
- **L3-RETRY-02** **Adaptive LIFO:** when queue delay is high, serve the newest requests first. The oldest are the likeliest to have already timed out, so LIFO maximizes the number of useful responses.
- **L3-RETRY-03** Clients are told to retry later through `Retry-After` with jitter (L3-OVL-05); the server’s own retries follow the retry budget (L3-OUT-06).
- **L3-RETRY-04** Never retry a request that timed out on the client side unless it is idempotent.

### 8.8 Health probes

| Endpoint | Meaning | Fails when | Must not fail because of |
| --- | --- | --- | --- |
| `/livez` | The process is making progress | A core’s loop heartbeat is stale for more than 10 s | Any dependency outage |
| `/readyz` | Safe to send traffic | Not bound yet, draining, degradation level 3 or higher, workers stuck above 25%, a **hard** dependency is unreachable | Soft-dependency failures |
| `/startupz` | Warmup finished | Pools not prefaulted, caches not loaded | n/a |

- **L4-HEALTH-01** Dependency checks run in the background and are cached for 1 to 2 s with a short timeout; probes never run a database query on the request path.
- **L4-HEALTH-02** A dependency outage must never fail liveness: that turns a database blip into a fleet-wide restart storm. Each dependency is declared `hard` or `soft` for readiness.
- **L4-HEALTH-03** A watchdog thread checks per-core heartbeat counters. A loop wedged for more than 10 s aborts the process with a core dump so the supervisor restarts it.
- **L4-HEALTH-04** Probes are P0, unauthenticated, served from the internal listener, and exempt from rate limiting.

### 8.9 Accept queue and SYN backlog diagnosis

When the accept queue overflows and `tcp_abort_on_overflow` is 0 (the default), the kernel drops the client’s final handshake ACK and the client retransmits. The symptom is connect latency in steps of about 1 s, 3 s and 7 s while your CPU looks idle. It is invisible in application metrics.

- **L4-NET-01** Export `accept_queue_depth` and `accept_queue_limit` (what `ss -ltn` shows as Recv-Q and Send-Q for the listener) \[VERIFY best source from Mojo: sock\_diag netlink or /proc/net/tcp\].
- **L4-NET-02** Export `listen_overflows_total` and `listen_drops_total` from `/proc/net/netstat` (`TcpExtListenOverflows`, `TcpExtListenDrops`). Any growth is an alert.
- **L4-NET-03** Document the sysctls that matter: `net.core.somaxconn`, `net.ipv4.tcp_max_syn_backlog`, `net.ipv4.ip_local_port_range` (outbound), `net.ipv4.tcp_slow_start_after_idle` (set to 0 for keep-alive API traffic, otherwise idle connections restart congestion control from a small window), and `fs.file-max`.
- In containers and Kubernetes, also watch the conntrack table (`nf_conntrack: table full` drops packets silently) and ephemeral-port exhaustion on the client or proxy side.

### 8.10 Process model and CPU accounting

- **L4-PROC-01** Core count for the engine is derived from the cgroup CPU quota (`cpu.max`, rounded up) and the scheduler affinity mask, **not** the machine’s CPU count. A container limited to 2 CPUs on a 64-core host would otherwise start 64 loops, hit CFS quota throttling, and show latency spikes in 100 ms steps. (Go had the same trap until its runtime became cgroup-aware.)
- **L4-PROC-02** One server process per node by default, with a supervisor (systemd or Kubernetes) restarting it. Optionally one process per NUMA node.
- **L4-PROC-03** Crash loops back off exponentially. Recycling workers after N requests or a memory threshold is available as a guard against slow leaks.

### 8.11 Graceful shutdown, zero-downtime upgrade, config reload

- **L4-DRAIN-01** On SIGTERM: (1) flip readiness unhealthy; (2) keep accepting for `pre_drain = 5 s`, because load balancer deregistration is asynchronous; (3) close the listener; (4) close idle connections at once; (5) let in-flight requests finish with `Connection: close` on their responses; (6) at `drain_deadline = 25 s` force-close everything; (7) flush logs and metrics, then exit. Keep `drain_deadline` below the orchestrator’s termination grace period (Kubernetes defaults to 30 s).
- **L4-DRAIN-02** Zero-downtime upgrade: the old process passes its listening sockets to the new binary over a Unix socket (SCM\_RIGHTS) or systemd socket activation, so the kernel accept queue survives and no connection is refused. `SO_REUSEPORT` overlap is the fallback but can drop connections queued on the closing listener.
- **L4-CONF-01** Config is an immutable snapshot swapped atomically on SIGHUP (each core adopts it at a loop-iteration boundary). Reloadable: rate limits, allowlists (CORS, hosts), log level, degradation thresholds. Restart-only: listeners, engine, buffer sizes, limits that size memory. A failed validation keeps the old config and logs the error.

## 9. Observability

### 9.1 Metric catalog

| Metric | Type | Labels |
| --- | --- | --- |
| http\_requests\_total | counter | route, method, status |
| http\_request\_duration\_seconds | histogram | route, method |
| http\_request\_bytes, http\_response\_bytes | histogram | route |
| http\_in\_flight | gauge | none |
| connections\_open | gauge | core |
| connections\_total | counter | outcome (accepted, shed, error) |
| conn\_state | gauge | state, core |
| read\_timeouts\_total | counter | phase |
| write\_stalls\_total | counter | none |
| loop\_lag\_seconds | histogram | core |
| queue\_delay\_seconds | histogram | pool |
| workers\_busy, workers\_stuck | gauge | pool |
| shed\_total | counter | reason, class |
| degradation\_level | gauge | none |
| rate\_limited\_total | counter | limiter, key\_class |
| rate\_limit\_backend\_errors\_total | counter | policy |
| handler\_deadline\_total | counter | route |
| compression\_skipped\_total | counter | reason |
| buffer\_pool\_in\_use\_bytes, fd\_in\_use\_ratio | gauge | core |
| accept\_queue\_depth, listen\_overflows\_total | gauge, counter | none |
| parse\_errors\_total | counter | reason |
| log\_dropped\_total | counter | none |
| build\_info | gauge | version, commit, engine |

### 9.2 Logging

- **L4-LOG-01** JSON lines with fields: `ts`, `level`, `msg`, `request_id`, `trace_id`, `route`, `method`, `status`, `duration_ms`, `bytes_in`, `bytes_out`, `client_ip`, `peer_ip`, `user_agent` (truncated to 256 bytes), `degradation_level`.
- **L4-LOG-02** Redaction: never log `Authorization`, `Cookie`, `Set-Cookie`, request or response bodies of `sensitive` routes, or their query strings. All logged values are escaped (control characters become escapes), which prevents log injection.
- **L4-LOG-03** **Logging never blocks the hot path.** Each core writes to a bounded SPSC ring; a writer thread drains it. When the ring is full the line is dropped and `log_dropped_total` increments.
- **L4-LOG-04** Always log: 5xx, aborted streams, handler deadlines, parse errors (sampled), requests slower than 1 s. 2xx access logs are sampled when degradation level is 1 or higher.

### 9.3 Tracing and SLOs

- Spans: one `http.server` span per request (route template as name), child spans for outbound calls. Sampling is parent-based, honoring the `traceparent` sampled flag, plus a low base rate (1%) for requests with no parent and always-on for errors.
- **SLIs:** availability counts 5xx and shed responses as failures (clients experienced them); latency is p99 per route; saturation uses the USE signals (per-core CPU, loop lag, queue delay, fd ratio, buffer pool, accept queue, memory against limit).
- Alert on multi-window error-budget burn rates, not on single thresholds.

### 9.4 Debuggability

- **L4-DBG-01** SIGUSR1 dumps to the log: per-core counts of connections by state, the oldest connection age per state, pool occupancy, timer wheel size, and the five slowest in-flight requests.
- **L4-DBG-02** A flight recorder keeps the last N request heads (redacted) per core in a ring and writes them with a crash dump.
- **L4-DBG-03** Core dumps are enabled under the supervisor, and release binaries keep symbols for `perf` and flame graphs.

## 10. Security checklist

| Threat | Control | Where |
| --- | --- | --- |
| Slowloris and slow POST | Header timeout, body minimum rate | L3-READ-01, 02 |
| Slow reader (client never reads) | Write timeout, output watermarks | L1-OUT-01, 3.4 |
| Request smuggling and desync (including CL.0) | Strict framing, drain-or-close | 4.4, L2-CONN-03 |
| Response splitting and header injection | Output header validation | L2-RESP-06 |
| Header and body flooding | Hard limits with specific status codes | 4.3, 6.3 |
| Path traversal and routing confusion | Decode once, per-segment decode, dot-segment resolution | L2-URI-01 to 04 |
| Host header poisoning | allowed\_hosts, canonical base URL | L4-HOST-01, 02 |
| Client IP spoofing | Trusted proxies, rightmost-untrusted walk | L4-IP-01 to 03 |
| PROXY header forgery | Required per listener, trusted sources only | L4-PP-01 |
| Credential stuffing and OTP brute force | Account-scoped limits, fail-closed | 6.6 |
| CSRF | SameSite cookies, fetch-metadata guard | 6.10 |
| Cache poisoning | Vary on Accept-Encoding and Origin | L3-GZ-04, L3-CORS-03 |
| BREACH | No compression on `sensitive` routes | 8.3 |
| Decompression bomb | Output cap and ratio cap | 8.4 |
| JSON abuse (depth, duplicates, huge numbers) | Parser limits | L3-JSON-03 |
| Hash flooding | Per-process random seed for every hash table keyed by client data (headers, cookies, query keys, rate-limit keys) | **L3-HASH-01** |
| Timing side channels | Constant-time compare for tokens, HMACs and signatures | L3-COOKIE-02 |
| Log injection | Escaping, restricted ID charset | L4-LOG-02, L3-ID-01 |
| Information disclosure | No Server header, generic 500 bodies, no stack traces | L2-RESP-04, 5.4 |
| Memory-safety bugs in unsafe code | Confine unsafe code to L0 and parser inner loops; fuzz with sanitizers where available | 14 \[VERIFY\] |
| Supply chain | Pin and audit FFI libraries (zlib, libdeflate) and dependencies | 14 |

## 11. Performance engineering

### 11.1 Budgets (enforced by tests)

- **Allocations:** zero heap allocations per request in steady state, asserted with a counting allocator in tests.
- **Syscalls for a small keep-alive request:** one read and one write; poll calls are amortized across many events. No clock syscall per connection, no timer syscalls.
- **Memory:** idle connection under 512 bytes of state (slab slot only); active connection bounded by the buffer caps.
- **Latency overhead of the framework** (parse to handler entry to first byte queued): tracked as a p99 microsecond budget on the benchmark machine and gated in CI.

### 11.2 Hot-path techniques

- Per-core structures padded to 64-byte cache lines; metric shards and counters never share a line across cores.
- A branch-light, table-driven parser with SIMD for delimiter search; fixed-capacity hash tables with seeds (L3-HASH-01).
- Vectored writes (`writev`), `sendfile` for files, and batching of `epoll_ctl` changes. Try `write` optimistically before registering for writability.
- A cached `Date` string, and a single clock read per loop iteration.

### 11.3 Benchmark methodology

- **Open-loop, constant-rate load** (wrk2, vegeta, k6 constant-arrival-rate). Closed-loop tools wait for each response and hide stalls (coordinated omission). Record latency with HdrHistogram and report p50, p99, p99.9 and max.
- Run the load generator on separate machines and verify it is not the bottleneck. Pin and warm up (30 to 60 s) before measuring.
- Test matrix: keep-alive versus connection-per-request; small and large bodies; 1, 100, 10,000 and 100,000 connections; slow clients; mixed fast and slow handlers.
- Baselines on the same hardware: Go `net/http`, nginx, and Kestrel or uvicorn if you want cross-ecosystem comparison. Publish the method with the numbers.
- **Soak test** for 24 hours watching fd count, RSS slope, buffer pool occupancy and timer wheel size, to catch leaks.
- Plaintext pipelined benchmarks flatter servers in ways real APIs never see; weight your results toward realistic JSON handlers with a database round trip.

## 12. Configuration reference

- **L4-CONF-02** Every limit has a finite default. Setting any limit to zero or ‘unlimited’ requires an explicit `unsafe_allow_unbounded = true` and logs a startup warning (invariant I-1).
- **L4-CONF-03** Startup validation fails fast on: wildcard origin with credentials; `localhost` CORS origins when `env = production`; a missing `canonical_base_url` in production; an fd budget above the fd limit; `idle_timeout` not greater than `proxy_idle_timeout` when that is set; `drain_deadline` not below the orchestrator grace period when that is set.
- Environment variable form is `SERVER_<SECTION>_<KEY>` in upper case. Config precedence: defaults, then file, then environment, then flags.

| Key | Default | Reloadable |
| --- | --- | --- |
| listen.addr | 0.0.0.0:8080 | no |
| internal.addr (metrics, health) | 127.0.0.1:9090 | no |
| engine | epoll\_per\_core | no |
| cores | auto (cgroup quota and affinity) | no |
| listen.backlog | 1024 | no |
| trusted\_proxies | empty (trust nobody) | yes |
| allowed\_hosts | empty (production requires it) | yes |
| canonical\_base\_url | required in production | yes |
| limits.max\_connections\_per\_ip | 256 | yes |
| timeouts.idle | 75 s | yes |
| timeouts.header | 10 s | yes |
| timeouts.min\_body\_rate | 1 KiB/s after 10 s grace | yes |
| timeouts.write | 30 s | yes |
| timeouts.handler | 30 s | yes |
| timeouts.linger | 2 s | yes |
| limits.request\_line / header\_bytes / header\_count | 8192 / 16384 / 100 | no |
| limits.body | 64 KiB | no (per-route overrides in code) |
| limits.max\_requests\_per\_connection / max\_connection\_age | 1000 / 10 min | yes |
| pool.workers / pool.queue\_max | 2x cores / 1024 | no |
| buffers.read\_initial / output\_high / output\_low | 4 KiB / 256 KiB / 64 KiB | no |
| compression.threshold | 1024 (express\_compat profile: 15000) | yes |
| compression.gzip\_level / brotli\_level | 6 / 4 | yes |
| rate\_limit.general | 500 per 900 s, burst 500, fail\_open | yes |
| rate\_limit.auth.\* | see 6.6 table, fail\_closed | yes |
| overload.mode | parity (loop lag 100 ms, exit 50 ms) | yes |
| overload.retry\_after | 1 s plus 0 to 2 s jitter | yes |
| cors.origins | empty | yes |
| cors.max\_age | 600 s | yes |
| drain.pre\_drain / drain.deadline | 5 s / 25 s | no |
| log.level / log.access\_sample | info / 1.0 (auto-sampled under load) | yes |

## 13. Failure matrix

Every row is one invariant-10 mapping: one status, one close policy, one metric.

| Failure | Detected by | Client sees | Connection | Metric |
| --- | --- | --- | --- | --- |
| Malformed request or ambiguous framing | Parser | 400 | Close (lingering) | parse\_errors\_total{reason} |
| Request line too long | Parser | 414 | Close | parse\_errors\_total |
| Headers too large or too many | Parser | 431 | Close | parse\_errors\_total |
| Body over limit | Content-Length check or running count | 413 | Close (lingering) | http\_requests\_total{413} |
| Unsupported media type or request encoding | Router or body parser | 415 | Keep if body drained | http\_requests\_total{415} |
| Header phase timeout | Timer | 408 | Close | read\_timeouts\_total{header} |
| Body below minimum rate | Rate window | 408 | Close | read\_timeouts\_total{body} |
| Idle keep-alive timeout | Timer | nothing | Close | read\_timeouts\_total{idle} |
| Write stalled | Write deadline | nothing | Abortive close | write\_stalls\_total |
| Rate limited | Limiter | 429 with Retry-After | Keep | rate\_limited\_total |
| Overload shed | Overload gate | 503 with Retry-After | Keep or close by level | shed\_total |
| Worker queue full | Pool | 503 | Keep | shed\_total{reason=queue} |
| Handler deadline | Context timer | 503 (504 for upstream) | Keep if nothing written, else abort | handler\_deadline\_total |
| Handler error | Error mapper | 500 generic | Keep | http\_requests\_total{500} |
| Client hang-up mid-request | EOF or RDHUP | nothing | Closed | cancelled\_total |
| fd exhaustion | accept EMFILE | refused or reset | Shed | fd\_in\_use\_ratio, accept\_errors\_total |
| Rate-limit backend down | Timeout or breaker | Per policy: allowed or 503 | Keep | rate\_limit\_backend\_errors\_total |
| Dependency down (hard) | Health cache | readiness fails | n/a | dependency\_up |
| Worker stuck | Pool watchdog | n/a | n/a | workers\_stuck |
| Event loop wedged | Heartbeat watchdog | n/a (process aborts) | Reset | watchdog\_aborts\_total |
| Process crash or OOM kill | Supervisor | Reset | Reset | restarts (external) |

## 14. Test and conformance strategy

Every MUST in this document has an ID, and every ID has at least one test with the same ID in its name. A traceability report maps requirements to tests, and CI fails on any MUST without one.

1. **Unit and golden tests.** RFC 9112 and 9110 examples; parser fed one byte at a time, split at every offset, and pipelined; limit boundaries at n-1, n and n+1.
2. **Differential fuzzing.** Feed the same bytes to your parser, llhttp and httparse, and flag any disagreement about accept versus reject or message boundaries. Disagreements are smuggling bugs until proven otherwise. Run continuously with a corpus seeded from the HTTP Garden and known desync corpora.
3. **Deterministic simulation.** Because L1 is behind a contract and L2 and L3 do no I/O, run the whole server against a simulated clock and network in one thread with a seeded PRNG. Inject partial reads and writes, EAGAIN, resets, delays, reordering, slow peers and handler stalls. Check invariants after every step: exactly one response or close per request, no leaked buffers or fds, bounded memory, state machine legality. Run millions of seeds nightly and keep failing seeds as regression tests. (This is the FoundationDB and TigerBeetle approach, and it is the single highest-leverage investment here.) It requires a `Clock` and `Network` seam in L0 from day one.
4. **Engine conformance.** The same black-box suite runs against E1, E2, E3 and E4 (L1-CONTRACT-01).
5. **Interoperability.** curl, browsers, and the server running behind nginx, Caddy and Envoy in CI.
6. **Chaos.** `tc netem` for delay, loss and reorder; SIGTERM under load (assert zero failed requests); `kill -9`; `ulimit -n 64`; cgroup memory limits; Redis down, slow, and flapping; DNS failure for upstreams.
7. **Security corpora.** Smuggling (CL.TE, TE.CL, TE.TE obfuscation, CL.0), header injection, path traversal encodings, oversized and malformed everything.
8. **Load, soak and performance gates.** Section 11, with CI thresholds on parser throughput, allocations per request and framework overhead.
9. **Parity oracle.** Record real traffic (sanitized) to your Express service and replay it against the Mojo server with the `express_compat` profile; diff status codes, headers and bodies, and review every difference. This is the fastest way to prove the middleware set behaves the way your current service does.

Sample named tests: `L2-FRAME-CL-TE-both-rejected`, `L2-FRAME-CL-duplicate-rejected`, `L2-CONN-03-unread-body-never-parsed-as-request`, `L3-GZ-04-vary-set-on-uncompressed`, `L3-RL-05-fail-closed-login-when-redis-down`, `L3-TO-02-handler-result-discarded-after-deadline`, `L4-DRAIN-01-zero-errors-on-sigterm-under-load`, `L0-ID-01-stale-epoll-event-dropped`, `L0-PROC-03-sigpipe-does-not-kill-process`.

## 15. Roadmap with exit criteria

| Milestone | Scope | Exit criteria |
| --- | --- | --- |
| M0 Spikes | Resolve every \[VERIFY\] item with a small program: libc sockets and epoll through FFI, threads and atomics, SPSC and MPSC queues, borrowed-view lifetimes, compile-time handler generics, zlib FFI | Each item has a short written result and an ADR if it changes this spec |
| M1 L2 core | Parser, serializer, limits, simulation harness skeleton | Corpora green; 24 h fuzz clean; zero allocation per parse |
| M2 E1 plus L3 contract | Thread-per-connection engine, handler contract, router, error mapper | Conformance suite green; hello-world serves traffic |
| M3 E3 | epoll thread-per-core, timers, pools, state machine | Same suite green on E3; 100k idle connections within memory budget; loop lag measured |
| M4 Middleware | Section 6 set under the `express_compat` profile | Parity replay shows no unexplained differences |
| M5 Operations | Drain, health, metrics, config reload, brownout, supervisor | Chaos suite green; rolling deploy with zero errors |
| M6 Hardening | Security corpora, soak, performance gates, docs | 24 h soak flat; all MUSTs traced to tests |
| M7 Optional | io\_uring engine; HTTP/2 design | io\_uring beats E3 on your benchmark or is dropped |

**HTTP/2 and later (design note, out of v1):** keep HTTP/2 and HTTP/3 at the edge. Implementing HTTP/2 means HPACK, a stream state machine, flow control and priority handling, plus defenses for Rapid Reset (2023) and the CONTINUATION flood (2024): count work in flight rather than open streams, and cap the total header block size across frames. WebSockets and in-process TLS are the next candidates after that, and should be separate specs.

## 16. Decision log

| ADR | Decision | Rationale | Revisit when |
| --- | --- | --- | --- |
| 001 | Synchronous handlers on a bounded worker pool | One contract for all engines; blocking drivers are safe; avoids needing first-class async | Mojo gets stable async and a scheduler |
| 002 | Requests are borrowed views | Zero-copy parsing, zero allocation | Never, unless ergonomics prove too costly |
| 003 | Completion-style engine contract with owned buffers | Readiness can be emulated on completion, not the reverse | Never |
| 004 | Strict parsing: reject ambiguity | Smuggling defense outweighs leniency | Only for a specific, documented client |
| 005 | GCRA instead of fixed window | No boundary double-burst; one timestamp of state | A product requirement needs calendar windows |
| 006 | Compile-time middleware composition | Inlining; no dynamic dispatch available today | Mojo gains dynamic traits and measured cost is low |
| 007 | TLS, HTTP/2 and HTTP/3 at the edge | Scope control; mature implementations exist | There is a need for end-to-end in-process TLS |
| 008 | Separate internal listener for metrics and health | Works during overload; not publicly exposed | Never |
| 009 | Shared-nothing thread-per-core default | No locks on the hot path | Workload shows severe imbalance |
| 010 | RFC 9457 problem+json for server errors | Standard, machine-readable, no input echo | Never |
| 011 | No bracket-nesting urlencoded mode | Avoids prototype and parameter pollution | A client genuinely requires it |
| 012 | Shed early rather than queue | Bounded latency; protects accepted work | Never |
| 013 | 503 or 504 for handler timeouts, 408 only for slow reads | Matches RFC semantics | Never |

## 17. Items to verify against current Mojo (\[VERIFY\] index)

Because the language and stdlib are still moving, resolve these in milestone M0 before freezing any API:

1. Calling libc through the `ffi` module: `external_call`, struct layout and packing for `sockaddr`, `epoll_event`, `iovec`, `io_uring` structures.
2. Thread creation, pool primitives, thread stack size control, and CPU affinity.
3. Atomics and memory-ordering primitives; whether lock-free SPSC and MPSC queues must be written by hand.
4. `String` versus raw bytes: whether `String` guarantees valid UTF-8 (I-4), and the span and origin types for borrowed views (I-6, L3-H-02).
5. Parametric traits and conditional conformance for `Server[H, E]` and compile-time middleware wrapping.
6. Compile-time metaprogramming limits for building the route table and detecting conflicts (L3-ROUTE-03) and generating OpenAPI (L3-DOC-01).
7. Linking zlib, zlib-ng, libdeflate, brotli and zstd; whether static linking works.
8. A Redis client: none in the stdlib, so either implement the RESP protocol over your own sockets (simple, and pipelining is easy) or bind hiredis.
9. A JSON parser: write one against the limits in L3-JSON-03, or bind simdjson.
10. SHA-256, HMAC and a secure random source (`getrandom`): bind libcrypto or implement.
11. signalfd, eventfd and signal masking from FFI.
12. The stdlib `time` module has clocks but no calendar, so the epoch-to-civil-date routine for the `Date` header is yours to write.
13. Allocator control for arenas and slabs, and a counting allocator for the zero-allocation tests.
14. Sanitizers and fuzzing tooling for Mojo binaries (section 10).
15. Stability markers on stdlib APIs, and a policy to isolate unstable ones behind L0.
16. io\_uring bindings (liburing via FFI).
17. Reading cgroup files (`cpu.max`, `memory.max`, `memory.current`, pressure files) for L4-PROC-01 and L3-OVL-07.
18. A seam for `Clock` and `Network` traits in L0 that the simulation harness can replace (section 14).

## Appendix A: Express to Mojo parity map

| Your Express component | Spec section | Parity setting, and the deliberate difference |
| --- | --- | --- |
| correlationIdMiddleware (nanoid) | 6.1 | Honors a valid inbound ID and traceparent instead of always overwriting |
| compression level 6, threshold 15000, x-no-compression | 6.5 | Parity profile keeps all three; adds Vary on every path and BREACH exemption |
| express.json limit 64kb | 6.3 | 64 KiB kept; mismatched Content-Type is 415, not silent skip; parser limits added |
| express.urlencoded extended | 6.3 | Flat parsing only, by design |
| cookieParser | 6.3 | Lazy, bounded, signed-cookie key rotation, hardened Set-Cookie defaults |
| timeout.handler 30 s, 408 | 6.4 | 30 s kept; code becomes 503 or 504; the handler is actually cancelled |
| limiter 500 per 15 min with Redis | 6.6 | Same average via GCRA; trusted-proxy IP; per-limiter fail policy |
| extLimiter (Bottleneck) | 6.8 | Same rate and concurrency; bounded queue; reservoir semantics made explicit |
| overloadProtector (100 ms lag) | 6.7 | Parity mode available; queue-delay mode and priorities recommended |
| securityHeaders (helmet) | 6.9 | JSON-API profile; HSTS gated on TLS; applied to every response |
| metricsMiddleware (prom-bundle) | 6.11 | Route-template labels; internal listener; no explicit timestamps |
| corsOptions (localhost origin) | 6.10 | Allowlist from config with production validation |
| swaggerDocument | 6.12 | Generated from the route table; 404 when absent |

## Appendix B: Status code usage

| Code | Used for |
| --- | --- |
| 400 | Malformed or ambiguous request; failed validation of framing |
| 404 / 405 | No route / route exists but method not allowed (with Allow) |
| 408 | Client too slow sending the request (header or body phase only) |
| 411 | Length required (when a route demands a Content-Length) |
| 413 | Body over limit |
| 414 | Request line too long |
| 415 | Unsupported media type or request Content-Encoding |
| 417 | Unsupported Expect |
| 421 | Host not on the allowlist |
| 422 | Idempotency-Key reuse with a different request |
| 429 | Rate limited (with Retry-After) |
| 431 | Header fields too large |
| 500 | Unhandled handler error (generic body) |
| 501 | Unknown, CONNECT or TRACE method; unsupported transfer coding |
| 503 | Overload shed, queue full, handler deadline (with Retry-After where retrying makes sense) |
| 504 | An upstream dependency timed out |
| 505 | HTTP version not supported |

## Appendix C: Reading list

- Normative: RFC 9110 (semantics), RFC 9112 (HTTP/1.1), RFC 9457 (problem details), RFC 6265bis (cookies), RFC 7239 (Forwarded), W3C Trace Context, the HAProxy PROXY protocol specification.
- Implementations to read: Go `net/http` server, fasthttp, nginx event module and parser, Kestrel with System.IO.Pipelines, Pingora, Caddy, httparse, llhttp, picohttpparser, Seastar.
- Security: James Kettle’s HTTP desync research, the HTTP Garden, the HTTP/2 Rapid Reset and CONTINUATION flood advisories.
- Reliability: Brendan Gregg’s USE method, Google SRE material on overload, handling cascading failures and retries, CoDel and adaptive LIFO papers, ‘Metastable Failures in Distributed Systems’.
- Testing: FoundationDB and TigerBeetle deterministic-simulation talks; Gil Tene on coordinated omission and HdrHistogram.
