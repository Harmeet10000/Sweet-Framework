# Implementation Plan: Sweet Server Runtime Shell

[Architectural review](requirements.md#architectural-review)

Only items marked `[x]` have evidence. Unchecked Mojo implementation tasks are **held** under [Requirement 27 and S1](../sweet-api-framework/mojo-stability.md). Status here is design/specification status unless tied to a concrete verification artifact.

## Active design and formal work

- [x] Research Kestrel, Uvicorn, Go `net/http`, and hyper/axum/tower for the runtime-shell feature surface and anti-patterns. See [research.md](research.md).
- [x] Specify [`ServerConfig`](requirements.md#requirement-2-typed-configuration-and-pre-bind-validation), listeners/accept strategies, connection admission, split deadlines, connection features, protocol dispatch, drain/lame duck, worker supervision, and diagnostics. See [requirements.md](requirements.md) and [design.md](design.md).
- [ ] Review the diagnostic code range with [sweet-debugging](../sweet-debugging/requirements.md) and [sweet-observability](../sweet-observability/requirements.md); register server codes and metric names.
- [ ] Reconcile drain and signal handoff responsibilities with [sweet-lifecycle](../sweet-lifecycle/requirements.md) so boot/shutdown sequencing has one owner and no duplicated budgets.
- [ ] Confirm the neutral `sweet.http.wire` dispatch API shape with [sweet-http2](../sweet-http2/design.md), [sweet-http3](../sweet-http3/design.md), [sweet-websocket](../sweet-websocket/design.md), and [sweet-sse](../sweet-sse/design.md); no protocol-package import cycles.
- [ ] Extend the TLA/readiness models to cover connection-slot admission/retirement, stale-event generation safety, and drain phases (stop-accept → drain → deadline).
- [ ] Review released Mojo API/member markers for the candidate implementation closure (fd/socket, epoll/io_uring, `TimerWheel`, `sweet-memory`, observability, config validator) and record evidence in S1.

## Stage 0 — Configuration and bind (held)

- [ ] Define `ServerConfig`, `EndpointConfig`, embeddable protocol limit structs, and typed validation errors; reject bad ports/workers/limits/budgets and unsupported transport-protocol-capability combinations before bind.
- [ ] Implement endpoint bind for TCP, Unix, UDP, and inherited-fd targets with socket options (`SO_REUSEADDR`, `SO_REUSEPORT`, `TCP_NODELAY`, `TCP_QUICKACK`, `backlog`).
- [ ] Separate bind from arm; bind after config freeze and service readiness prerequisites; close all bound listeners on any startup failure.
- [ ] Wire the framework configuration cascade and `SWEET_` environment rules; keep `@secret` fields redacted in diagnostics/status.

## Stage 1 — Listener, accept, admission (held)

- [ ] Exercise the [DR-29 matrix](design.md#42-accept-strategies). Deny multishot receive while allowing buffer registration. Expect automatic epoll fallback and explicit-mode rejection. Check that no default enables SQPOLL. Record accept fairness and tails with affinity off before comparing opt-in steering.

- [ ] Implement the `Listener` boundary with `WouldBlock | Transient | Exhausted | Fatal` outcomes and Tier-0 nonblocking accept.
- [ ] Implement `accept_strategy` selection: `ReusePort`, `SharedFd`, `InheritedFd`; report active strategy in admin status.
- [ ] Implement accept backoff (bounded turn retry, 5 ms → 1 s exponential cap via timer wheel), typed degraded state on fd/resource exhaustion, and endpoint-scoped fatal stop.
- [ ] Implement the per-core generation-tagged connection slot table and typed admission decisions (`Admit | PauseAccept | Reject503 | Close`) covering connection, upgraded, and active-request limits.
- [ ] Ensure refused/unadmitted descriptors are closed exactly once and counted by cause.

## Stage 2 — Connection lifecycle, deadlines, feature pipeline (held)

- [ ] Implement the connection lifecycle state machine (`Accepted → Features → Handshake/Detect → Active → Draining → Closing → Retired`) with one owner per slot.
- [ ] Implement split absolute deadlines on the shared `TimerWheel`: handshake, absolute header-receive, idle at message boundaries, write-progress, request/response min-data-rate with grace, lifetime, drain; include injectable monotonic clock/test clock.
- [ ] Implement generation/epoch stale-event and stale-timer rejection and exact-once retirement.
- [ ] Implement the ordered connection-feature pipeline with capability masks, short-circuit outcomes, and infallible reverse finalize.
- [ ] Implement built-in features: observability transitions, trusted-proxy validation (PROXY v1/v2 fail-closed, configured peer sets), TLS/QUIC handshake feature via reviewed provider boundary, connection logging, limits policy.
- [ ] Verify feature failure paths release acquired resources once and run finalizers in reverse without overwriting a primary error.

## Stage 3 — Protocol handoff and adapters (held)

- [ ] Define the `ProtocolAdapter` contract (init, readable, writable, timer, begin-drain, drain tick, finalize) independent of protocol packages.
- [ ] Connect `sweet.http.wire` detection: clear TCP preface peek with byte replay, TLS ALPN, configured `h2c` upgrade, QUIC ALPN `h3`; reject unsupported/held capability without downgrade.
- [ ] Integrate HTTP/1.1 adapter and `CanonicalOpIR` dispatch path without duplicating parser/routing logic.
- [ ] Integrate HTTP/2 and HTTP/3 adapters (when their S1 gates open) including GOAWAY drain and DATAGRAM/fixed-file hooks for QUIC.
- [ ] Integrate WebSocket (`Duplex`) and SSE (`ServerStream`) as tracked upgraded connections with idle `EPOLLOUT` disarm, timer keep-alive, and drain notification.
- [ ] Enforce parking discipline: reset request arena and detach `PendingSlot` before application I/O waits; no arena pinned across waits.

## Stage 4 — Drain, lame duck, supervision (held)

- [ ] Implement `DrainController` phases stop-accept → drain → deadline with monotonic absolute budgets and protocol notifications (`Connection: close`, GOAWAY, upgraded close messages).
- [ ] Implement lame-duck window with observable read-only drain flag and lazy handling for idle keep-alive connections.
- [ ] Ensure the worker continues polling connections/timers throughout drain and never blocks waiting for peer close; force-close at deadline without abandoning mid-update protocol state.
- [ ] Integrate minimal signal handlers (`SIGINT`, `SIGTERM`) that wake the supervisor/lifecycle loop; implement validate → drain-or-rollback → rebuild reload.
- [ ] Implement `num_workers >= 1` with inline single-worker fast path, multi-worker supervisor with listener sharing, readiness reporting, crash restart with backoff/crash-loop detection.
- [ ] Implement jittered `max_requests` worker rotation with deterministic `TestRandom` in tests.

## Stage 5 — Observability, diagnostics, admin facts (held)

- [ ] Implement low-cardinality per-core server metric cells (connections, refusals by cause, accept errors/backoff, deadline expiries by class, drain phase, worker restarts) and scrape-merge ownership.
- [ ] Emit compact Flight Recorder connection transitions and redacted abnormal-close `WideEvent`s where policy allows; keep hot path allocation-free.
- [ ] Emit stable typed server diagnostics and expose reactor/fallback, accept strategy, endpoint states, degraded reason, worker readiness, and drain phase to admin status without secrets.

## Stage 6 — Performance and evidence (held)

- [ ] Measure server-shell steady-state overhead separately from protocol parsing, routing, and handlers; report syscalls, allocations, and hot-footprint size.
- [ ] Verify Tier-0 optimistic inline send/`EPOLLOUT`-on-partial-write discipline; probe and gate Tier-1 multishot accept/provided-buffer receive/submission batching with exact-once final CQE quarantine.
- [ ] Measure accept-distribution balance, scaling efficiency across cores, and drain latency against the roadmap profiles; record measured results with method.

## Open design questions (resolve in review)

- [ ] Confirm default limits: derived-from-budget vs explicit unlimited for connections; exact default milliseconds for header/idle/handshake/write-progress/min-rate.
- [ ] Confirm refusal policy default when protocol is not yet detected (close vs raw 503 after HTTP/1.1 parse only).
- [ ] Confirm whether `max_requests` rotation is owned by `sweet-server` supervisor or `sweet-lifecycle`; record the boundary.
- [ ] Confirm diagnostic code block assignment and metric naming with observability/debugging owners.

## Pending transport studies under existing gates

- [ ] Compare scalar and candidate SIMD parsing under G-PARSE with identical framing corpus, allocation counts and end-to-end tails. Keep scalar fallback.
- [ ] Share the memory E7 ring comparison. Separately vary SQPOLL off/on at matched load, including idle CPU, wakeup progress, fairness and loaded latency.
- [ ] Soak 5,000 mixed connections including upgrades, blocked writers and late completions. Repeat shutdown in every phase. Require one terminal outcome per admission, unchanged deadline, one summary and zero write submissions after abort.
- [ ] Exercise denied and unknown mediation, stale queued work and budget stops with no subsequent edge. Record driver report and per-profile syscall baseline.
