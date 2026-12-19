# Research: Sweet Server Runtime Shell

**Evidence only.** [Requirements](requirements.md) govern this package. Research synthesis grounding the `sweet-server` spec.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`.
**Primary sources:** Kestrel (ASP.NET Core) official options/endpoints/hosting docs; Uvicorn settings and server-behavior docs; Go `net/http` package documentation and server source; Rust `hyper`, `axum::serve`, `tower`, and `tokio` graceful-shutdown documentation.
**Related Sweet specs:** [Execution Model](../sweet-api-framework/execution-model.md), [Sweet Lifecycle](../sweet-lifecycle/requirements.md), [Sweet HTTP/2](../sweet-http2/design.md), [Sweet HTTP/3](../sweet-http3/design.md), [Sweet WebSocket](../sweet-websocket/design.md), [Sweet SSE](../sweet-sse/design.md), [Sweet Observability](../sweet-observability/design.md), [Sweet Memory](../sweet-memory/design.md), [Request Lifecycle Perf](../sweet-api-framework/request-lifecycle-perf.md).

## 1. Why this study

Sweet already specifies protocol engines (sans-I/O HTTP/1.1, HTTP/2, HTTP/3, WebSocket, SSE), a thread-per-core reactor, and application-level lifecycle. What is missing is the **server runtime shell** between the operating system and those engines: endpoint binding, listener and transport abstraction, connection admission and limits, connection-level deadlines, connection feature/middleware ordering, protocol handoff, multi-worker supervision, graceful shutdown/lame-duck behavior, and runtime observability.

Four mature servers define the feature surface worth matching, while each also carries an architectural choice Sweet must not copy:

| Server | Language/runtime model | Strength to adopt | Architecture Sweet must not copy |
|---|---|---|---|
| **Kestrel** (ASP.NET Core) | Thread-pool + async `ValueTask`; transports abstracted (`SocketTransportFactory`, `QuicTransportFactory`) | Most complete option/limits model, explicit endpoint configuration, connection middleware, heartbeat, transport abstraction, HTTP/1+2/3 protocol flags | Per-connection managed-heap state, TLS via managed SslStream, thread-pool scheduling hidden behind `Task` |
| **Uvicorn** | Python `asyncio`; connector/protocol split; ASGI lifespan | Operator-facing knobs and process model: `limit_concurrency`, `limit_max_requests`, keep-alive/graceful/lame-duck timeouts, multi-worker shared socket, proxy header trust, lifespan-before-accept | One event loop thread per worker with per-connection Python objects; GIL-bound parsing; config reload heuristics |
| **Go `net/http`** | Goroutine-per-connection, blocking-style API over netpoller | Clean `http.Server` lifetime API (`Serve`, `Shutdown`, `Close`), explicit timeout fields, `ConnState` observability hook, accept-error backoff, `MaxHeaderBytes` | Goroutine-per-connection (stack growth, scheduler); per-request heap allocations; implicit `DefaultServeMux`; no built-in connection admission cap |
| **Rust `hyper` / `axum`** | `tokio` tasks, `tower::Service` readiness, ownership | `http1`/`http2`/`auto` builder split, `poll_ready` backpressure contract, `tower` layered services, `watch`-driven graceful shutdown, zero-copy body types | Task-per-connection scheduling on a work-stealing pool; no read-header/handshake deadline by default; graceful shutdown waits only for in-flight requests unless the app adds a timeout |

The synthesis: adopt Kestrel's **option/limit completeness and transport/connection-middleware seams**, Uvicorn's **operator ergonomics and multi-worker semantics**, Go's **explicit server lifetime and connection-state hooks**, and hyper/axum's **readiness/backpressure and builder-based protocol selection** — then re-express them over Sweet's thread-per-core reactor, `CanonicalOpIR`, and bounded-memory invariants.

## 2. Kestrel

### 2.1 Surface

- **Server options** (`KestrelServerOptions`): `Limits` (`KestrelServerLimits`), `AddServerHeader`, `AllowSynchronousIO`, `ApplicationName`, `DisableStringReuse`.
- **Limits** (`KestrelServerLimits`):
  - `MaxConcurrentConnections` (default `null` = unlimited), `MaxConcurrentUpgradedConnections` (upgraded/WebSocket connections leave the normal pool and are counted separately).
  - `MaxRequestBodySize` (overridable per request via `IHttpMaxRequestBodySizeFeature`, read-only once reading starts).
  - `MinRequestBodyDataRate` / `MinResponseDataRate` (bytes/sec + grace period; checked each second; response rate not available per-request for HTTP/2).
  - `KeepAliveTimeout` (default ~2 min), `RequestHeadersTimeout` (default ~30 s in current releases; also applies to H2/H3 trailers in .NET 11+; not to HTTP/1.1 trailers).
  - `Http2`: `MaxStreamsPerConnection`, `HeaderTableSize` (4096), `MaxFrameSize` (16 KiB), `MaxRequestHeaderFieldSize`, `InitialConnectionWindowSize` (128 KiB default in docs), `InitialStreamWindowSize` (96 KiB default in docs), `KeepAlivePingDelay`, `KeepAlivePingTimeout`.
- **Endpoints**: `UseUrls`, `Listen`, `ListenLocalhost`, `ListenAnyIP`, `ListenUnixSocket`, `ListenNamedPipe`; per-endpoint `UseHttps`, `UseConnectionLogging`, `UseConnectionLimits`/`ConnectionLimits`, `UseQuic`, `UseHttps` ALPN, `HttpProtocols` flags (`Http1`, `Http2`, `Http3`, `Http1AndHttp2`, `Http1AndHttp2AndHttp3`).
- **Connection middleware**: `ListenOptions.Use(ConnectionDelegate next)` wraps `ConnectionContext`; middleware can inspect/modify the connection, add features, filter by remote IP, or short-circuit. Middleware is ordered and composed like ASP.NET pipeline but at connection lifetime.
- **Architecture (from source names/public docs):** `TransportManager` selects/creates transport factories, `ConnectionManager` tracks connections per heartbeat, `Heartbeat` periodically scans connection managers (default 1 s), `AddressBinder` binds endpoints, `ConnectionDispatcher` runs connection middleware per accepted connection, `IConnectionMiddleware`/`ConnectionDelegate` pipeline, `HttpProtocol` per-connection engines.
- **Shutdown:** Host `StopAsync` stops listeners first, then drains connections up to host shutdown timeout; Kestrel adds `Connection: close` on HTTP/1 responses during drain and GOAWAY for HTTP/2 via the protocol handler; `Heartbeat` participates in closing timed-out connections.

### 2.2 Lessons for Sweet

1. Make **limits a first-class validated struct**, not ad-hoc checks deep in parsers. Separate connection-wide limits from protocol limits (`Http2`/`Http3` sub-structs live with their owning specs, re-exported through server config).
2. Connection middleware is a clean seam for PROXY protocol, TLS, connection logging/metrics, idle timeout policy, and IP allow/deny before protocol detection. It must be **ordered, capability-gated, and unwind in reverse** on failure, mirroring request middleware rules.
3. **Transport abstraction** (TCP vs TLS-over-TCP vs QUIC/UDP vs Unix socket) must not leak into protocol drivers. A `Transport`/`ListenerFactory` boundary composes transport × protocol dispatch.
4. **Separate upgraded connections** (WebSocket/SSE/Duplex) from the general connection cap or long-lived streams can starve admission of ordinary requests; Uvicorn and Go lack this split and suffer under mixed workloads.
5. **Heartbeat** is useful for sweeping stale connections and reporting connection counts, but Sweet's `TimerWheel` with lazy deadlines is finer-grained than a 1 s sweep; use the sweep only as a coarse backstop, never as the primary deadline mechanism.
6. Kestrel's debugger exemptions are a debugging convenience; Sweet should expose a **test clock / debug mode** rather than silently ignoring limits.

## 3. Uvicorn

### 3.1 Surface

- **Config knobs:** `host`, `port`, `uds`, `fd` (inherit listening socket), `workers`, `reload`, `http` (`auto|h11|httptools`), `ws` (`auto|none|websockets|wsproto`), `lifespan` (`auto|on|off`), `interface` (`auto|asgi3|asgi2|wsgi`), `env_file`, `log_config`, `access_log`, `headers` (default server/date headers), `server_header`, `date_header`, `forwarded_allow_ips`, `root_path`, `proxy_headers`, `factory`.
- **Capacity/timeouts:** `limit_concurrency` (max concurrent connections/tasks; excess get 503 where possible or are paused at accept), `limit_max_requests` (graceful restart after N requests; jittered to avoid worker thundering herd), `backlog`, `timeout_keep_alive` (default 5 s), `timeout_notify`, `timeout_graceful_shutdown` (None = wait forever), and a recent `timeout_lame_duck` distinction between finishing in-flight requests and stopping accept. `h11_max_incomplete_event_size` bounds incomplete-event buffering.
- **Server behavior:** binds listening sockets before startup work so the OS backlog absorbs connections; **lifespan startup must complete before accepting/processing connections** (ASGI equivalence); installs signal handlers for `SIGINT`/`SIGTERM`; on shutdown stops accepting, optionally signals workers, serves in-flight connections until graceful timeout, then force-closes. Multi-worker uses a supervisor process with workers inheriting the bound socket; workers report readiness to parent; supervisor restarts crashed workers; `--workers` + `--reload` are mutually exclusive.
- **Proxy handling:** `forwarded_allow_ips` (default `127.0.0.1`) + `proxy_headers` gate trust of `X-Forwarded-*`; `root_path` supports mounted prefixes.

### 3.2 Lessons for Sweet

1. **Operator knobs are product surface**, not afterthoughts: `limit_concurrency`, `limit_max_requests` with jitter, `timeout_keep_alive`, `timeout_graceful_shutdown`, `timeout_lame_duck`, `backlog`, socket inheritance (`fd`), and readiness/lifespan ordering all deserve explicit fields in `ServerConfig`.
2. **Bind-before-start + lifespan-before-accept** becomes Sweet's boot sequence: socket bind happens only after config freeze and service waves are started; listener interest is armed only when the app is ready; if startup fails, sockets close before exit. `sweet-lifecycle` owns the overall sequence; `sweet-server` owns the listener half and readiness gate.
3. **Multi-worker socket sharing** should be the default (reuseport or inherited listening fd), with a parent supervisor handling signals, worker restarts, and zero-downtime reloads. Jittered `max_requests` restarts prevent synchronized reconnects.
4. **Lame duck** is a distinct phase: connections already accepted may keep serving while listeners are closed and before final termination; this is where handlers can receive a signal to finish and long-lived streams can be told to go away. Sweet's three-phase drain (Req 23.6) maps onto stop-accept → drain → deadline, with lame-duck notifications integrated through protocol adapters.
5. **Trusted proxy gate** (`forwarded_allow_ips` / `proxy_headers`) aligns with Sweet's rule: proxy metadata only from configured peers, never inferred from headers.
6. `limit_concurrency` in uvicorn counts tasks/connections, not requests; Sweet must state precisely what is capped (connections, active requests, upgraded connections, per-core slots) and how refusal is signaled (503 vs accept pause vs close).

## 4. Go `net/http`

### 4.1 Surface

- `http.Server` fields: `Addr`, `Handler`, `DisableGeneralOptionsHandler`, `TLSConfig`, `ReadTimeout`, `ReadHeaderTimeout`, `WriteTimeout`, `IdleTimeout`, `MaxHeaderBytes`, `ConnState` hook, `ErrorLog`, `BaseContext`, `ConnContext`, `TLSNextProto`, `Protocols` (Go 1.24+ HTTP/1, HTTP/2, unencrypted HTTP/2).
- **Timeouts** are absolute per-connection phases: `ReadTimeout` covers request line+headers+body; `ReadHeaderTimeout` only headers; `WriteTimeout` from end of header read (or start for HTTPS) until response write; `IdleTimeout` between requests (falls back to `ReadTimeout` if zero).
- **Connection state hook:** `ConnState` is called on `StateNew`, `StateActive`, `StateIdle`, `StateHijacked`, `StateClosed` — an observability/lifecycle seam at connection transitions.
- **Accept loop:** on transient `Accept` errors, retries with exponential backoff (5 ms → 1 s cap) until listener closes; on `EMFILE`-style resource exhaustion, sleeps and retries; temporary network errors do not terminate `Serve`.
- **Shutdown:** `Shutdown(ctx)` closes listeners, then waits for active/idle connections to become idle and closes them; hijacked connections are **not** tracked or closed (app owns them — a known gap). `Close()` closes listeners and all connections immediately. `Server.RegisterOnShutdown` runs hooks at shutdown start.
- **Limits:** `MaxHeaderBytes` bounds request header size (plus small slop); body limits are handler-owned (`MaxBytesReader`), not server-owned. No built-in max connections or min data rate.
- **HTTP/2:** enabled automatically for TLS with ALPN; `TLSNextProto`/`Protocols` allow explicit control; h2c support requires explicit configuration.

### 4.2 Lessons for Sweet

1. **Header timeout must be separate from overall read timeout** (slowloris). Go's `ReadHeaderTimeout` plus Kestrel's `RequestHeadersTimeout` both validate Sweet's split `HeaderReceiveDeadline`/`IdleDeadline`/`WriteProgressDeadline` in the execution model. Also note Go's subtle bug surface: `WriteTimeout` starting at header completion, `IdleTimeout` fallback to `ReadTimeout` when zero — Sweet should define each deadline's start point, reset rule, and zero value explicitly.
2. **Connection state transitions are observable** (`ConnState`). Sweet should emit a bounded transition record to Flight Recorder/WideEvent and maintain counters without hot-path allocation.
3. **Accept backoff is mandatory**: persistent accept failures (e.g., fd exhaustion, listener error) must not spin the core or crash the worker. Bound retry delay and report listener failure with stable diagnostics; unlike Go, Sweet should expose fd/resource exhaustion as a typed degraded state (accept paused/shedding) instead of an opaque sleep.
4. **Graceful shutdown must include upgraded/hijacked connections.** Go's `Shutdown` ignores hijacked connections (WebSockets), leaving them open until process exit. Sweet's drain must explicitly track `Duplex`/`ServerStream` (WS/SSE) connections, send their protocol-specific go-away/notification, then force-close after their shorter grace (Req 23.6).
5. **Server-owned body limits matter.** Go pushes body limits to handlers; Sweet owns them in `ServerConfig`/endpoint limits with per-operation overrides validated by `AppPlan`, and enforces them before buffering.
6. **`ConnContext`** is useful for attaching a per-connection identity; Sweet's equivalent is `ConnectionArena` metadata created at accept and passed to protocol adapters.

## 5. Rust `hyper` / `axum` / `tower` / `tokio`

### 5.1 Surface

- **hyper builders:** `http1::Builder` (`title_case_headers`, `preserve_header_case`, `max_buf_size`, `max_headers`, `header_read_timeout`, `keep_alive`, `pipeline_flush`, `writev`, `half_close`), `http2::Builder` (initial stream/connection windows, `max_concurrent_streams`, `max_frame_size`, `max_send_buffer_size`, `keep_alive_interval`, `keep_alive_timeout`), `auto::Builder` for unified h1/h2 prior-knowledge detection. `serve_connection` yields a `Connection` future that performs all I/O; graceful shutdown is driven by `Connection::graceful_shutdown()` (must be pinned and polled every turn).
- **`axum::serve`:** binds a `tokio::net::TcpListener`, accepts in a loop, spawns a task per connection with `hyper_util`, and takes a `graceful_shutdown` future (commonly `tokio::signal::ctrl_c` or a `watch` channel). Per-connection tasks grow memory with concurrency; `Serve` does not enforce connection caps or header-timeout defaults beyond hyper's builder.
- **`tower::Service` / `poll_ready`:** readiness backpressure — a service signals whether it can accept another request before receiving it; `Layer` composes per-connection and per-request wrappers. `axum` uses `tower` layers for middleware and extensions.
- **tokio graceful-shutdown guide:** broadcast/watch signal → stop accepting → notify connections to finish → wait for tasks → timeout with `tokio::time::timeout`. Hyper's guide notes HTTP/1 idle connections should be closed promptly (`Connection::graceful_shutdown` shuts down idle/idle-keepalive connections; HTTP/2 sends GOAWAY), and that graceful shutdown must continue driving connections (dropping the connection future aborts it). Hyper's known pitfall: without an explicit `header_read_timeout`, a slowloris client can hold a connection indefinitely.
- **Body types:** `hyper::body::Incoming` streams frames; `http-body-util` wraps; backpressure propagates via `Poll` readiness rather than eager buffering.

### 5.2 Lessons for Sweet

1. **Readiness/backpressure is explicit.** Sweet's connection/request admission should be a `Ready`/capacity check before dispatch, matching the `poll_ready` contract: a worker refuses or pauses rather than queueing unbounded work. This aligns with execution-model rule "A full queue never gives the worker permission to park."
2. **Builder-based protocol selection** maps to `EndpointConfig.protocols: ProtocolSet` (H1, H2, H3, WS/SSE upgrades) — compile-time/comptime known sets lower to a switch, avoiding runtime string matching and import cycles via the neutral `sweet.http.wire` layer.
3. **Graceful shutdown must keep polling connections.** In Sweet's per-core reactor, the worker loop must continue servicing connections during drain and must not drop socket state until the drain deadline; idle keep-alive connections must close immediately on drain start, active ones finish, h2 gets GOAWAY, h3 gets GOAWAY, and upgraded streams get their close notification.
4. **Explicit `header_read_timeout` is non-negotiable** — hyper lacks a default and that is a documented production hazard. Sweet makes `RequestHeadersTimeout` required with a safe default and enforces it from the first byte of each message, not just once per connection.
5. **Write-side buffering bounds** (`max_buf_size`, `max_send_buffer_size`) validate Sweet's 2 MiB output ceiling + `WriteProgressDeadline` and `MinResponseDataRate`; these must be configurable per endpoint with memory-budget validation.
6. **Tower layers** show the value of separating *connection-level* middleware from *request-level* middleware. Sweet already owns request middleware in the framework; `sweet-server` introduces only the connection-level layer, keeping the two contracts distinct and avoiding duplicated routing/middleware semantics.

## 6. Cross-server comparison of key decisions

| Concern | Kestrel | Uvicorn | Go `net/http` | hyper/axum | Sweet `sweet-server` decision |
|---|---|---|---|---|---|
| Execution unit | async task per connection on thread pool | asyncio task per connection | goroutine per connection | tokio task per connection | **Connection slot owned by one worker core; no per-connection thread/task migration** |
| Max connections | `MaxConcurrentConnections`, separate upgraded cap | `limit_concurrency` (connections/tasks) | none | none | **Explicit connection admission per core + cluster-wide snapshot; separate upgraded-stream cap; refusal policy typed** |
| Header timeout | `RequestHeadersTimeout` | `h11_max_incomplete_event_size` + timeout | `ReadHeaderTimeout` | `http1::header_read_timeout` (off by default) | **Absolute `HeaderReceiveDeadline` per message, default on, independent of read drips** |
| Idle keep-alive timeout | `KeepAliveTimeout` | `timeout_keep_alive` | `IdleTimeout` | `http1::keep_alive` + timer | **`IdleDeadline` via shared `TimerWheel`, lazy re-arm at message boundaries** |
| Min data rate | request+response min bytes/s with grace | none | none | none (`max_buf_size` only) | **Both request and response min-rate deadlines with grace, wired to `WriteProgressDeadline`** |
| Connection middleware | `ListenOptions.Use` connection delegates | limited (proxy middleware) | `ConnState`/`ConnContext` hooks | tower layers | **Ordered connection feature pipeline (PROXY, TLS, logging, limits, observability) with reverse unwind** |
| Protocol selection | `HttpProtocols` flags; per-endpoint TLS/QUIC | `http`, `ws`, `lifespan` knobs | TLS ALPN / `Protocols` | `http1`/`http2`/`auto` builders | **Per-endpoint `ProtocolSet`; dispatch owned by `sweet.http.wire` and sans-I/O engines** |
| Transport abstraction | `SocketTransportFactory`/`QuicTransportFactory` | TCP/UDS/fd inheritance | listeners | `Listener` trait | **`Listener`/`Transport` seam: TCP, Unix, TLS-over-TCP, UDP/QUIC; transport never leaks into protocol drivers** |
| Shutdown phases | stop accept → drain → host timeout | stop accept → graceful wait → force | close listeners → wait idle → close | signal → stop accept → graceful per-connection wait | **Three-phase drain (req 23.6) + lame-duck notifications + per-class grace (upgraded shorter)** |
| Upgrade/hijack shutdown | tracked separately | tracked | **hijacked connections untracked (gap)** | tracked by app | **Upgraded WS/SSE tracked; receive protocol go-away/close then force-close at shorter deadline** |
| Multi-worker | host-managed | supervisor, shared socket, readiness | app-managed | app-managed | **Supervisor with reuseport or inherited fd, readiness report, crash restart, jittered max-requests reload** |
| Observability | heartbeat + logging | access log, stats | `ConnState` hook + `ErrorLog` | tracing/metrics layers | **Connection transition events → Flight Recorder + `WideEvent` + `CoreMetrics` cells, no hot-path alloc** |
| Accept failure handling | heartbeat-retried | loop retry | exponential backoff 5 ms→1 s | loop retry | **Bounded turn retry + exponential backoff; typed degraded state on fd/resource exhaustion** |

## 7. Anti-patterns to avoid

1. **Goroutine/task-per-connection scheduling.** Sweet is thread-per-core with bounded connection slots; a connection never migrates between cores (except explicitly handed-off work through SPSC queues).
2. **Hidden timeouts or zero-means-infinite traps.** Every timeout has an explicit default, start point, reset rule, and overflow guard. `0`/unset must mean a documented value, not an accidental infinite wait.
3. **Shutdown that waits forever or drops active connections silently.** The three-phase drain has absolute monotonic deadlines; the server never parks waiting for a client to close.
4. **Unbounded per-connection buffers.** Read/write windows, request headers, body accumulation, and output all have endpoint limits validated against the memory budget before bind.
5. **Protocol logic in the server shell.** `sweet-server` never parses HTTP frames, routes requests, encodes responses, or manages WebSocket framing; it delegates via `Protocol`/adapter traits to sans-I/O engines and `sweet-api-framework`.
6. **Implicit protocol downgrade.** If TLS/QUIC/HTTP2 capability is missing or gated, the endpoint refuses to advertise and reports a stable diagnostic instead of silently falling back to cleartext H1.
7. **Single monolithic config object with cross-package coupling.** `ServerConfig` owns runtime knobs; protocol limits are nested structs defined by their owning specs and validated through the shared config validator.
8. **Trusting proxy headers.** No `X-Forwarded-*`/PROXY metadata is read unless the peer is in configured `trusted_proxies`; invalid PROXY preface fails closed.
9. **Reload by in-place mutation.** Config freeze is permanent; reload follows validate → drain-or-rollback → rebuild (Req 17.12).
10. **Startup accepting before readiness.** Listeners are bound early (to absorb backlog) but armed only after config freeze, service start waves, and lifespan-start completion.

## 8. Design decisions derived

1. **`sweet-server` is a runtime shell, not a protocol or router.** Public surface: `ServerConfig`, `EndpointConfig`, `Server`, `Listener`/`Transport`, `ConnectionFeature`, `ProtocolHandler`/adapter, `WorkerSupervisor`, `DrainController`, diagnostics.
2. **Thread-per-core owns connections.** Each worker has a bounded connection slot table with generation IDs; all connection state, deadlines, and protocol adapters are core-local.
3. **Connection admission is explicit and typed.** Limits cover total connections (per core + optional process-wide snapshot), upgraded streams, per-core protocol slots, and request concurrency; refusal is one of a small closed set (`AcceptPause`, `Reject503`, `Close`) with counters.
4. **Deadlines live on the shared `TimerWheel`** with split absolute deadlines per the execution model: header, idle, write-progress, min-data-rate, TLS/QUIC handshake, keep-alive max lifetime, shutdown grace. No per-component timer threads.
5. **Connection features are a small ordered pipeline** before protocol detection, with capability masks (like middleware) and infallible reverse unwind; finalizers never overwrite a primary error.
6. **Protocol dispatch is owned by `sweet.http.wire`**, driven by endpoint `ProtocolSet` + transport (ALPN, preface peek, h2c upgrade, H3 via UDP). The server shell only selects the adapter and hands over the connection slot.
7. **Drain is a first-class state machine** (`Accepting → Draining → Deadline → Closed`) coordinated with `sweet-lifecycle`, with protocol go-away hooks, `Connection: close` hints, upgraded-stream notifications, and jittered max-requests worker rotation.
8. **Observability is causal and low-cardinality:** accept/close/state-transition counters, per-core gauge cells, bounded diagnostic codes (`SW5xx` range reserved — confirm exact block in implementation), Flight Recorder transitions, and one `WideEvent` for abnormal close (redacted).
9. **Memory ownership follows `sweet-memory`:** connection-lifetime `ConnectionArena` reset per connection; bounded receive/transmit slabs from per-core block pools; no request arena held across I/O or during drain wait.
10. **S1 hold applies:** all Mojo implementation is held behind stable markers; this spec defines behavior and boundaries now.

## 9. Open questions to resolve during design review

- Exact naming/codes for new server diagnostics (`SW5xx` range) and whether connection rejections need an HTTP response when protocol is not yet detected (recommend: close or raw 503 only when HTTP/1.1 request line was already parsed; otherwise close with counter).
- Default connection cap: `null` (unlimited like Kestrel) vs derived from per-core slot budget (`SLOTS = 128` bootstrap) — recommend deriving from declared memory budget with explicit config override.
- Whether `limit_concurrency` semantics cap connections, active requests, or both; recommend separate `max_connections` and `max_concurrent_requests` with per-core defaults.
- Whether `max_requests` rotation belongs to `sweet-server` supervisor or `sweet-lifecycle` (recommend supervisor owns worker rotation; lifecycle owns process signal sequence).
- Exact integration point of `WideEvent` for connection close vs `sweet-observability` ownership (recommend server emits minimal connection event fields; observability owns schema/sink).

## 10. Citations

- Microsoft Learn — Configure options for Kestrel: https://learn.microsoft.com/aspnet/core/fundamentals/servers/kestrel/options
- Microsoft Learn — Kestrel endpoints: https://learn.microsoft.com/aspnet/core/fundamentals/servers/kestrel/endpoints
- Microsoft Learn — Kestrel hosting/connection middleware and transport/architecture: https://learn.microsoft.com/aspnet/core/fundamentals/servers/kestrel
- Uvicorn — Settings: https://www.uvicorn.org/settings/
- Uvicorn — Server behavior: https://www.uvicorn.org/server-behavior/
- Go `net/http` — Server, ConnState, Shutdown documentation: https://pkg.go.dev/net/http#Server
- hyper — Server/builder and graceful shutdown guide: https://hyper.rs/guides/1/server/graceful-shutdown/ and https://docs.rs/hyper/latest/hyper/
- axum — `axum::serve` and graceful shutdown: https://docs.rs/axum/latest/axum/serve/index.html
- tokio — Graceful shutdown guide: https://tokio.rs/tokio/topics/shutdown
- RFC 9112 keep-alive and connection semantics: https://www.rfc-editor.org/rfc/rfc9112

## 11. Chosen-ones notes

- **The server shell is where most "framework" bugs actually live:** not in parsing or routing, but in the few dozen lines of accept/close/deadline/shutdown bookkeeping that decide whether a worker spins, a slowloris pins memory, or a signal leaves a socket half-open. Kestrel and Uvicorn both grew their `Limits` structs by accretion after production incidents — Sweet defines them once, validates them against the memory budget before binding, and makes every deadline's start point/reset rule explicit.
- **Separate upgraded-connection admission** is the quiet differentiator: Kestrel split `MaxConcurrentUpgradedConnections` from `MaxConcurrentConnections` because WebSocket/SSE streams would otherwise exhaust the accept budget for ordinary requests. Uvicorn's single `limit_concurrency` and hyper/axum's uncapped accept path leave that failure mode open; Sweet makes the split structural.
- **Go's `Shutdown` ignores hijacked connections, and hyper's graceful handler only covers in-flight requests unless you add a timeout** — both are famous production footguns. Sweet's drain treats upgraded `Duplex`/`ServerStream` connections as first-class tracked members with their own shorter grace, not as app-owned leaks.
- **Hyper's missing `header_read_timeout` default is a slowloris CVE-class hazard.** Sweet's `HeaderReceiveDeadline` is absolute from first byte, independent of read drips, and separate from `IdleDeadline`; Kestrel's `RequestHeadersTimeout` also covers H2/H3 trailers in newer versions, which Sweet mirrors through the sans-I/O engines' header-block bounds.
- **`limit_max_requests` without jitter causes synchronized worker restarts** (thundering herd against upstream). Jitter must be per-worker deterministic from `TestRandom` in tests and from process entropy in production.
- **Accept backoff should be stateful and observable:** Go's 5 ms→1 s loop is the minimum; Sweet adds a typed degraded state (fd exhaustion, listener fatal) so the admin status/metrics expose *why* admission is paused, instead of silent sleeps that look like latency.
