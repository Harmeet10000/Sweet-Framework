# Design: Sweet Server Runtime Shell

[Architectural review](requirements.md#architectural-review)

**Status:** Normative architecture design; implementation held by S1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`.
**Evidence.** [Server research](research.md) records design alternatives.

**Authority:** Sweet Constitution; [Requirements](requirements.md); [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Execution Model](../sweet-api-framework/execution-model.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Sweet Lifecycle](../sweet-lifecycle/requirements.md); [Sweet Memory](../sweet-memory/design.md).
**Runtime scope:** Listener, transport, connection slot, deadline, connection feature pipeline, protocol dispatch, drain, worker supervision, server diagnostics.

## 1. Overview

`sweet-server` is the runtime shell that turns configured endpoints into live, bounded, thread-per-core connections and drains them deterministically. It owns no protocol grammar and no application semantics. Its job is to make the seams between the kernel, the sans-I/O engines, `sweet-lifecycle`, and `sweet-memory` explicit and small.

The design combines lessons from four mature servers without inheriting their runtime models:

- **Kestrel:** typed limits, endpoint options, transport abstraction, connection middleware, heartbeat/observability.
- **Uvicorn:** operator knobs (`limit_concurrency`, `limit_max_requests` with jitter, keep-alive/graceful/lame-duck timeouts, `fd` inheritance, workers), readiness-before-accept, proxy trust gates.
- **Go `net/http`:** explicit `Serve`/`Shutdown` lifetime, separated header/read/write/idle timeouts, `ConnState` transitions, accept backoff.
- **hyper/axum/tower:** builder protocol selection, readiness backpressure, layered connection wrappers, `watch`-driven shutdown — plus explicit avoidance of hyper's missing default read-header timeout and Go's untracked hijacked connections.

The runtime is deliberately small in steady state: slot lookup, time check, readiness dispatch. Everything protocol-specific lives in an adapter; everything policy-specific lives in connection features or configuration.

This design is not implementation authorization. S1 holds all Mojo implementation until the API and transitive dependency marker inventory is complete and reviewed.

## 2. Boundaries and Component Interactions

```text
                 supervisor (signal handling, worker table, readiness)
                        │ bind / share listeners (reuseport or fd)
                        ▼
   endpoint config ──► listener (TCP / Unix / UDP-QUIC / inherited fd)
                        │ accept (Tier-0 epoll or Tier-1 multishot)
                        ▼
                connection admission (limits, typed refusal)
                        │ allocate slot + ConnectionArena
                        ▼
           connection feature pipeline (ordered, capability-gated)
     ┌───────────────┬───────────────┬────────────────┬─────────────────┐
   observability   trusted-proxy     TLS/QUIC        connection log
     └───────────────┴───────────────┴────────────────┴─────────────────┘
                        │ detect / dispatch via sweet.http.wire
                        ▼
             protocol adapter (runtime glue only)
        ┌───────────────┬───────────────┬────────────────┬─────────────┐
      HTTP/1.1        HTTP/2          HTTP/3        WebSocket/SSE
   (sans-I/O engine) (sweet-http2) (sweet-http3)   (sweet-websocket/sse)
        └───────────────┴───────┬───────┴────────────────┴─────────────┘
                                 ▼
                     CanonicalOpIR dispatch
                      (sweet-api-framework)
```

### 2.1 Ownership boundaries

| Owner | Owns | Does not own |
|---|---|---|
| `sweet-server` | Endpoint config validation, listeners, accept strategies, admission, connection slots, connection deadlines, connection feature ordering, protocol handoff, drain controller, worker supervisor, server diagnostics | Protocol grammar, routing, request middleware, handler execution, serialization, TLS/QUIC crypto, service lifecycle order |
| `sweet.http.wire` | Transport-neutral request/response wire types and protocol selection outcome | Socket I/O, connection slots, app dispatch |
| Sans-I/O engines (`sweet.http`, `sweet-http2`, `sweet-http3`, `sweet-websocket`, `sweet-sse`) | Deterministic byte/frame state machines, protocol events, output intents, protocol-level limits | File descriptors, clocks, connection admission, routes, app effects |
| `sweet-api-framework` | `CanonicalOpIR` lowering, extraction, request middleware, handler invocation, `Outcome`, response serialization | Listener/transport, connection lifetime, drain phases |
| `sweet-lifecycle` | Boot order, service start/stop waves, signal sequence, shutdown budgets, admin listener | Connection slots, accept loop, per-connection deadlines |
| `sweet-memory` | Arenas, block/slot pools, ownership laws | Connection policy |
| `sweet-observability` / `sweet-debugging` | Metric/event schemas, sinks, Flight Recorder format, diagnostics conventions | Connection lifecycle decisions |

### 2.2 Module layout (planned)

```text
src/sweet/server/
    config.mojo        # ServerConfig, EndpointConfig, limits, validation
    listener.mojo      # Listener trait, TCP/Unix/UDP bind + accept strategies
    transport.mojo     # Transport boundary and handshake hooks
    admission.mojo     # typed admission decisions, slot table, capacity accounting
    slot.mojo          # ConnectionSlot, generation, state, feature state, arena ref
    deadlines.mojo     # deadline classes, TimerWheel adapters, lazy arming
    features.mojo      # ConnectionFeature pipeline + built-in features
    dispatch.mojo      # protocol set selection handoff (calls sweet.http.wire)
    adapter.mojo       # ProtocolAdapter contract used by all protocol specs
    drain.mojo         # DrainController state machine + notifications
    supervisor.mojo    # worker spawn, readiness, restart, reload handoff, signals
    diagnostics.mojo   # server codes, counters, status snapshots
    server.mojo        # facade wiring worker loop
```

No protocol package is imported by `server.mojo`; adapters are registered through the neutral wire/dispatch seam.

## 3. Configuration and Endpoint Model

### 3.1 `ServerConfig`

```text
ServerConfig
  num_workers: Int                    # >= 1; single-worker skips supervisor
  accept_strategy: ReusePort | SharedFd | InheritedFd
  endpoints: List[EndpointConfig]     # >= 1
  limits: ServerLimits
  shutdown: ShutdownConfig
  observability: ObservabilityConfig
  debug: DebugConfig                  # disables nothing silently; exposes test clock hooks
```

### 3.2 `EndpointConfig`

```text
EndpointConfig
  id: EndpointId
  bind: Tcp(host, port) | Unix(path) | InheritedFd(fd) | Udp(host, port)
  transports: TransportSet            # Tcp, Tls(TlsRef), Quic(QuicRef), Unix
  protocols: ProtocolSet              # H1, H2, H3, UpgradeWs, Sse
  limits: EndpointLimits
  features: List[FeatureKind]         # ordered connection features
  trusted_proxies: TrustedProxySet
  backlog: Int
  socket_options: SocketOptions       # reuseaddr, reuseport, nodelay, quickack
  protocol_limits: ProtocolLimits     # nested structs owned by protocol specs
```

### 3.3 Limits

Server-wide and endpoint limits are typed and validated before bind. Protocol detail limits (HTTP/2 `MaxStreamsPerConnection`, header table/frame/window sizes, HTTP/3 transport params, WebSocket/SSE max buffers) live in their owning specs and are embedded by reference, so this spec never forks their meaning.

| Limit | Default | Range/validation | Notes |
|---|---|---|---|
| `max_connections` | derived from per-core slot budget (bootstrap `128` slots/core) or explicit | `> 0` or documented unlimited | Per core; optional process snapshot |
| `max_upgraded_connections` | derived fraction of slot budget | `>= 0` | Keeps WS/SSE from starving requests |
| `max_concurrent_requests` | protocol/worker defined | `>= 1` | Separate from connection cap |
| `max_requests_per_connection` | `0` = unlimited | `>= 0` | Jittered rotation when set |
| `request_headers_timeout_ms` | safe default (e.g. 30 s `[design]`) | `> 0` | Absolute from first message byte |
| `request_body_min_rate` | bytes/sec + grace `[design]` | `> 0` | Mirrors Kestrel min rate |
| `response_min_rate` | bytes/sec + grace `[design]` | `> 0` | Bound to write-progress deadline |
| `keep_alive_timeout_ms` | safe default (e.g. 5–120 s `[design]`) | `> 0` | Reset at message boundary only |
| `handshake_timeout_ms` | safe default `[design]` | `> 0` | TLS/QUIC handshake |
| `write_progress_timeout_ms` | safe default `[design]` | `> 0` | Slow-reader defense |
| `max_connection_lifetime_ms` | `0` = unlimited | `>= 0` | Optional absolute cap |
| `read_window_bytes` / `write_window_bytes` | memory-budget derived | validated against pool | No unbounded accumulation |
| `max_output_bytes` | existing 2 MiB ceiling or config | validated against pool | Checked before encoding |
| `drain_deadline_ms` | 30 s `[design]` (per Req 23.6) | `> 0` | Owned with lifecycle |
| `upgraded_grace_ms` | shorter than drain `[design]` | `>= 0` | WS/SSE shorter grace |

Validation rules: ranges checked; bind targets unique unless permitted; protocol/transport combinations checked (`H3` requires UDP/QUIC, `H2` with TLS requires ALPN capability, upgrade flags require their protocol engine to be present); every timeout's `0`/unset semantics explicit; budget totals checked against `sweet-memory`.

### 3.4 Config freeze and reload

Configuration is parsed once through the framework cascade and frozen. Reload follows validate → drain-or-rollback → rebuild (Req 17.12). `sweet-server` never mutates an active `ServerConfig` in place; the supervisor starts a replacement worker/process with a new frozen config and retires the old one under drain.

## 4. Listener Abstraction and Accept Strategies

### 4.1 Listener boundary

```text
Listener (trait)
  bind(endpoint) -> BoundListener
  register(reactor) -> Registration
  accept() -> Accepted | WouldBlock | Transient(error) | Exhausted(error) | Fatal(error)
  pause() / resume()
  local_addr() / endpoint_id()
  close()
```

- `BoundListener` carries only descriptor/fixed-file index and bind metadata.
- Binding is separated from arming accept so the supervisor can bind early (absorb backlog) and arm only at readiness.
- `Exhausted` is distinct from `Transient`/`Fatal` so `sweet-server` can enter a typed degraded state instead of sleeping opaquely.

### 4.2 Accept strategies

1. **`ReusePort` (initial choice where supported):** each worker binds its own socket to the same address with `SO_REUSEPORT`; kernel distributes incoming connections. No cross-worker handoff on the accept path.
2. **`SharedFd`:** supervisor binds one listener before workers start; workers inherit the descriptor and accept concurrently (or a designated acceptor distributes over SPSC queues). Used where reuseport is unavailable or undesirable (e.g. `SO_REUSEPORT` scheduling skew).
3. **`InheritedFd`:** a pre-opened descriptor (systemd socket activation, container orchestrator, Uvicorn-style `--fd`) is adopted and validated against the endpoint.

Tier-0 uses nonblocking `accept`/`accept4`; Tier-1 uses `io_uring` multishot accept with fixed-file indices and file-index allocation when probed and enabled. The accept strategy and tier are reported in admin status.

**Draft selection rules for DR-29.** Compare `ReusePort` with a shared
`EPOLLEXCLUSIVE` listener at Sweet V1.3. Use the same worker placement, arrival
pattern and connection budget. Record per-worker distribution and tail latency.
Keep optional `SO_INCOMING_CPU` steering off for the baseline and vary it
independently. The final default remains open.

The following are [R4 F8](../../../docs/research/04-http-transport.md) planning
references. They do not impose a kernel floor on epoll. Probe the actual feature
combination at startup, including permissions and buffer registration. A kernel
version string cannot establish availability.

| Optional feature | Kernel version recorded by R4 | Decision before serving |
|---|---|---|
| Unprivileged SQPOLL | 5.13 | Off by default. Require explicit CPU budget and a wakeup path. |
| `SUBMIT_ALL` | 5.18 | Handle partial submission independently of this flag. |
| Multishot accept, provided buffer rings, `COOP_TASKRUN` | 5.19 | Probe each independently. A successful accept probe says nothing about receive. |
| Multishot receive | 6.0 | Require receive support and usable buffer rings together for this path. |
| `DEFER_TASKRUN` | 6.1 | Check the actual single-issuer setup and progress strategy. |

Use the [N1](../sweet-api-framework/native-migration.md) platform boundary for
all probes. In automatic mode fall back to epoll if the required combination
fails. A required explicit mode fails startup instead. Never change backends
under an outstanding buffer lease.

### 4.3 Accept failure state machine

```text
Accepting ──transient──► Backoff(delay) ──turn/probe──► Accepting
Accepting ──exhausted──► Degraded(reason) ──probe/backoff──► Accepting
Accepting ──fatal──────► Stopped(endpoint) ──shutdown──► Closed
```

- Transient errors retry within a bounded turn budget, then exponential backoff (5 ms → 1 s cap `[design]`) using the worker's timer wheel, never a blocking sleep.
- Exhaustion (`EMFILE`, `ENFILE`, `ENOBUFS`, `ENOMEM`) pauses admission on the endpoint, increments a counter, reports a stable diagnostic, and retries on timer backoff.
- Fatal listener errors stop only that endpoint, report failure, and leave unrelated endpoints/connections intact.
- Every absorbed descriptor that cannot be admitted is closed exactly once before the turn returns.

## 5. Transport Abstraction and Protocol Dispatch

### 5.1 Transport boundary

Transports implement connection establishment, handshake progression, and byte/datagram I/O framing only:

- **TCP:** nonblocking stream socket, `TCP_NODELAY`/`TCP_QUICKACK` per endpoint, Level-triggered epoll or `io_uring` readiness.
- **Unix:** stream socket for local deployment; same connection machinery.
- **TLS-over-TCP:** delegates handshake/record protection to the reviewed `TlsProvider` boundary; handshake is bounded by `handshake_timeout_ms`; ALPN result is exposed to dispatch.
- **UDP/QUIC:** datagram sockets owned by the listener; packets handed to `sweet-http3` adapter with `recvmmsg`/GSO/`SO_TXTIME` hooks per that spec; connection ids map to connection slots via the H3 adapter.
- **Inherited/fd:** any of the above over a provided descriptor.

Transport never exposes crypto or protocol types to `sweet-server` beyond a narrow capability handle and the transformed byte interface.

### 5.2 Protocol selection

Selection is delegated to `sweet.http.wire` given `(ProtocolSet, transport, negotiated ALPN, peeked bytes)`:

- Cleartext TCP: peek for exact HTTP/2 preface without consuming; mismatch replays bytes to HTTP/1.1.
- TLS: use ALPN (`h2`, `http/1.1`); absent/unknown ALPN follows endpoint policy (reject, never silently infer if configured strict).
- `h2c` upgrade path only when explicitly configured.
- HTTP/3 over QUIC uses ALPN `h3` handled by the H3 adapter.
- When `ProtocolSet` allows only one protocol, dispatch is comptime-known; otherwise the neutral dispatcher performs detection.
- Unavailable/held capability yields a stable diagnostic and protocol-defined rejection; no cleartext downgrade.

### 5.3 Trusted-proxy boundary

`PROXY` protocol v1/v2, `Forwarded`/`X-Forwarded-*`, and incoming `traceparent` trust is configured per endpoint. The proxy feature runs before protocol dispatch (for PROXY preface) or sets a trust flag consumed by the request path (for headers). Untrusted peers are never allowed to supply identity; malformed PROXY prefaces fail closed with a diagnostic.

## 6. Connection Admission and Slot Table

### 6.1 Slot structure

Each worker core owns a fixed-size slot table (bootstrap `SLOTS = 128`, configurable up to memory budget). A slot is a soa-friendly record:

```text
ConnectionSlot
  fd_or_fixed_index: Int
  generation: UInt32             # skips 0, wraps skipping 0
  state: Accepted | Features | Handshake | Active | Draining | Closing | Retired
  deadline_class: enum + TimerWheel entry
  arena: ConnectionArena lease
  adapter_handle: adapter id + opaque state index
  feature_state: bounded inline/bitset + indices
  read_slab / write_slab leases
  protocol_meta: bounded per-protocol header (owned by adapter)
```

No slot stores unbounded strings or vectors; dynamic protocol state lives in the `ConnectionArena` or adapter-owned bounded storage charged to the memory budget.

### 6.2 Admission decision

```text
AdmissionDecision = Admit(slot) | PauseAccept | Reject503 | Close
```

Rules:

1. Check endpoint enabled and not draining; check connection cap (per core and optional snapshot), upgraded cap for upgrade-capable endpoints, and slot availability.
2. On failure choose the configured refusal policy: pause accept (backpressure), reject with HTTP response when protocol detection has already produced a legal request (otherwise close), or close immediately.
3. Count admitted/refused with cause; release/close descriptor on refusal exactly once.
4. Apply readiness/backpressure: a full table pauses reads/accept rather than buffering. Long-lived WS/SSE occupy the upgraded budget, not the ordinary request budget.

## 7. Deadlines and Slowloris Defenses

All deadlines use the shared intrusive `TimerWheel` and the execution model's split-deadline discipline.

### 7.1 Deadline classes

| Class | Starts | Resets | Fires |
|---|---|---|---|
| `HandshakeDeadline` | connection accepted (TLS/QUIC) | never | handshake not complete → close |
| `HeaderReceiveDeadline` | first byte of each message | never within message | header block not complete (`\r\n\r\n`, H2/H3 HEADERS complete) → protocol 408/close or GOAWAY/RST as scoped |
| `IdleDeadline` | message boundary (after response drained) | only at next complete message boundary | no new request bytes before deadline → close |
| `WriteProgressDeadline` | first buffered unsent output | positive send progress / drain completion | peer read too slowly → close |
| `RequestBodyRateDeadline` | body bytes expected | grace then measured window | rate below min → close/408 as scoped |
| `ResponseBodyRateDeadline` | response body sending | grace then measured window | rate below min → close |
| `ConnectionLifetimeDeadline` | connection admitted | never | max lifetime → drain/close |
| `DrainDeadline` | shutdown begins | never | force-close remaining |

Lazy arming: `IdleDeadline` keeps `(deadline_ms, armed_timer_ms)` in the slot and re-arms only on boundary changes or early timer firing; `HeaderReceiveDeadline` is absolute from first byte and overlaps per-message read progress. Deadline checks compare monotonic `now` against slot state at event entry, before touching the slot, and use generation/epoch to reject stale entries.

### 7.2 Slowloris and tarpit defenses

- A connection cannot keep a slot indefinitely by dripping headers: the absolute header deadline bounds total header time regardless of bytes sent.
- Response tarpits are bounded by write-progress/min-response-rate deadlines, not just output size.
- Connections waiting on application I/O park with reset `RequestArena` and `PendingSlot` continuation; no request arena remains pinned while parked.
- Slow peers in drain are subject to `DrainDeadline` and upgraded streams to the shorter `upgraded_grace_ms`.

## 8. Connection Feature Pipeline

```text
ConnectionFeature (trait)
  name() / capabilities()
  enter(mut ctx: ConnectionContext) -> Continue | Reject(outcome)
  wrap_io? / attach_flags?
  finalize(mut ctx)                      # infallible, non-parking, reverse order
```

- Ordered per endpoint; each entered feature records its entry so reverse unwind happens exactly once.
- `ConnectionContext` contains slot identity (generation), endpoint id, peer/local addresses, transport view, trust flags, and bounded feature storage.
- Built-in features: `Observability`, `TrustedProxy`, `TlsHandshake` (delegating to provider), `ConnectionLog`, `LimitsPolicy`.
- Features may short-circuit (e.g. malformed PROXY → reject). Finalizers never overwrite a primary error or `Abort`.
- Features never perform request routing or middleware responsibilities.

## 9. Protocol Handoff and Connection Lifecycle

```text
Accepted
   │ admission allocates slot + arena
   ▼
Features ──reject──► Closing ──► Retired
   │ all continue
   ▼
Handshake / Detect (bounded by handshake/header deadline)
   │ adapter selected
   ▼
Active ◄──────────────────────────────────────────────┐
   │ request/response steps, pings, upgrades           │
   │ ◄── ServerStream/Duplex remain Active with idle   │
   │     EPOLLOUT disarmed + TimerWheel keep-alive     │
   ▼ drain signal / protocol close / EOF / deadline     │
Draining ──► Closing ──► Retired (finalize adapter, release leases, bump generation)
```

- One worker mutates a slot from accept to retirement.
- The `ProtocolAdapter` contract:

```text
ProtocolAdapter
  init(slot, endpoint_limits, wire_selection) -> AdapterState
  on_readable(slot, bytes) -> StepOutcome
  on_writable(slot) -> StepOutcome
  on_timer(slot, deadline_class) -> StepOutcome
  begin_drain(slot) -> emits protocol go-away/Connection: close/idle close
  on_drain_tick(slot) -> progress or close notification for upgraded streams
  finalize(slot) -> release adapter state exactly once
```

- Step outcomes are deterministic and map directly onto the sans-I/O engines' `NeedInput`/events/output-intents/errors.
- Parking for application I/O detaches safe continuation into `PendingSlot` and resets the request arena before suspending (execution model Law 6).
- Retirement is single-shot: stale events/timers for a new generation are ignored.

## 10. Graceful Shutdown, Lame Duck, and Drain

### 10.1 Drain state machine

```text
Running ──signal/reload──► AcceptingStopped ──► Draining ──deadline──► ForcedClose ──► Stopped
   │                             │                  │
   │                             │                  └─ all connections retired early ──► Stopped
   │                             └─ lame duck window (accepted work continues; listeners closed)
   ▼
Failed(startup) ──cleanup──► Stopped
```

### 10.2 Phases (aligned with Req 23.6 and `sweet-lifecycle`)

1. **Phase 1 — Stop accepting:** close/pause all listeners and disarm multishot accept; publish drain signal to workers; reject new connections with close; workers notify adapters.
2. **Phase 2 — Lame duck / drain:** adapters begin graceful shutdown: HTTP/1 responses add `Connection: close` and idle keep-alive connections close immediately; HTTP/2 and HTTP/3 send GOAWAY (refusing new streams); upgraded WS/SSE receive their protocol close notification; in-flight requests complete normally within the drain budget. Lame duck state is observable to handlers/streams through a read-only flag where the contract supports it.
3. **Phase 3 — Deadline:** at `drain_deadline` force-close remaining connections (WS/SSE after their shorter grace); finalize adapters once; release descriptors/leases; report terminal summary. `sweet-lifecycle` then continues service/task/scheduler drain and logger flush.

The worker keeps polling connections and timers throughout drain; it never blocks waiting on a peer close. Forced shutdown closes descriptors and releases resources deterministically without abandoning mid-update protocol state.

### 10.3 Signals

Signal handlers (`SIGINT`, `SIGTERM`) are minimal: set a flag/eventfd and wake the supervisor/lifecycle loop; all drain work runs outside the signal handler. `SIGHUP`/admin reload triggers the validate → drain-or-rollback → rebuild path, not in-place mutation.

## 11. Multi-Worker Supervision and Reload

- `num_workers == 1` runs the worker inline without supervisor process overhead but with the same state machine.
- Multi-worker supervisor: binds/shares listeners per accept strategy, spawns workers, tracks readiness (worker ready only after listeners armed and startup prerequisites done), aggregates status, restarts crashed workers with bounded backoff and crash-loop detection.
- `max_requests` rotation: each worker counts requests and, at the jittered threshold, triggers local drain and supervisor replacement. Jitter is per-worker seeded from process entropy in production and `TestRandom` in tests.
- Reload: supervisor validates new frozen config, starts new workers/processes, hands off/listens (inherited fd or reuseport), drains old workers; rollback on validation failure leaves old workers untouched.
- Crash reports include endpoint/worker identity, last lifecycle state, and diagnostic code; repeated crash loops fail loudly.

## 12. Observability and Diagnostics

### 12.1 Metrics and events

Low-cardinality per-core cells (merged at scrape) and bounded transition records:

- `active_connections`, `accepted_total`, `refused_total{reason}`, `closed_total{reason}`, `upgraded_connections`, `accept_errors_total{kind}`, `accept_backoff_state`, `deadline_expired_total{class}`, `drain_phase`, `worker_restarts_total`.
- Per-connection state transitions (`Accepted`, `Active`, `Draining`, `Closing`) written to the core-local Flight Recorder as compact records; abnormal closes produce one redacted `WideEvent` where observability policy allows.
- No hot-path heap allocation; heavy tracing subscriber-gated.

### 12.2 Diagnostics and admin status

- Stable typed codes for config/bind/accept degradation/capability unavailable/drain timeout (server range to be registered in `sweet-debugging`/`sweet-observability` code registry; candidate block reserved in implementation).
- Admin status (served by `sweet-lifecycle` admin listener) exposes active reactor + fallback reason, accept strategy, endpoint states, degraded accept reason, worker readiness, and drain phase.

### 12.3 Invariants

- `INV-SRV-1`: Every accepted descriptor/slot/lease has one owner and is released exactly once on every exit path.
- `INV-SRV-2`: A connection is mutated by exactly one worker core for its lifetime.
- `INV-SRV-3`: No deadline-less wait: every blocking/parking state is bounded by an absolute monotonic deadline or the drain budget.
- `INV-SRV-4`: No request arena remains pinned across an I/O wait.
- `INV-SRV-5`: No connection is reused without an incremented non-zero generation; stale events/timers are discarded.
- `INV-SRV-6`: No protocol/application work is dispatched before features complete and protocol detection succeeds.
- `INV-SRV-7`: Shutdown stops acceptance before drain begins and never waits indefinitely for a peer.
- `INV-SRV-8`: No unavailable capability silently downgrades protocol or transport.

## 13. Memory Ownership and Allocation

- `ConnectionArena` per active connection from per-core block pools; reset at retirement; allocation core == free core.
- Bounded receive/transmit slabs per connection from per-core pools; read pauses when windows are full; output bounded before encoding.
- Connection features store bounded metadata; TLS/QUIC protocol state is charged to the connection/adapter budget and released exactly once.
- Request arenas reset before parking; `PendingSlot` carries continuation state across waits.
- No per-connection owned `String`/dynamic array growth on the hot path; slow paths/error formatting off the hot footprint.

### 13.1 Steady-state performance

- Slot lookup, admission, generation check, and deadline check are O(1) with no heap allocation and no cross-core lock on the local path.
- Tier-0 uses optimistic inline send after serialization and arms `EPOLLOUT` only on partial write; Tier-1 multishot accept/provided-buffer receive/batched submission activation is probed and gated, preserving Tier-0 semantics.
- Server-shell overhead is measured separately from protocol parsing, routing, and handler execution; accept balance, scaling efficiency, and drain latency are reported per roadmap profiles.


## 14. Fault Handling and Flood Defenses

- Accept exhaustion → typed degraded state + paced probe; malformed PROXY/ALPN/early bytes rejected under limits; untrusted proxy headers ignored.
- Slot table full → typed refusal/pause, not unbounded queue growth; upgraded streams capped separately.
- Slowloris/tarpits defeated by absolute header, write-progress, and min-data-rate deadlines.
- Fatal listener error scoped to endpoint; other endpoints/connections proceed.
- Kernel completion quarantine for Tier-1 slots with in-flight submissions or pending zero-copy notifications until terminal CQE.
- Duplicate/stale readiness ignored via generation/epoch checks.

## 15. Non-Goals and Explicit Boundaries

1. No HTTP/1.1, HTTP/2, HTTP/3, WebSocket, or SSE grammar/limits; owned by their specs.
2. No routing, `CanonicalOpIR`, schema validation, middleware, serialization; owned by `sweet-api-framework`.
3. No TLS/QUIC cryptography internals; owned by the reviewed capability boundary.
4. No service/scheduler/task/ORM shutdown ordering; owned by `sweet-lifecycle`, which consumes this runtime's listener/connection phases.
5. No second config cascade, environment parser, allocator, timer wheel, logger core, or metrics registry.
6. No hot config mutation or implicit protocol downgrade.

## 16. Agentic Experience and Invariant Verification

- Every public runtime type, limit, diagnostic, and state transition carries machine-readable doc comments emitted into the AX semantic graph so agents can answer "what happens if I set X" or "why did a connection close" without booting a server.
- Property tests/model checks target: admission/retirement resource conservation (`INV-SRV-1`), generation safety (`INV-SRV-5`), deadline coverage (`INV-SRV-3`), drain ordering (`INV-SRV-7`), and feature unwind.
- Deterministic test clock and `TestRandom` (jitter) keep timeout, backoff, rotation, and drain tests offline and reproducible; the TLA pipeline/readiness models should be extended or mirrored for connection-slot admission/retirement and drain phases.
- Diagnostics are versioned and stable; unknown capability before use produces an explicit typed error for both humans and agents.

## 17. S1 Stability Hold

`sweet-server` implementation is held by S1. The spec records the intended public surface and invariants; Mojo implementation begins only after the required API/member marker inventory (including FileDescriptor/io_uring/epoll/TimerWheel/memory/observability dependencies) is reviewed. Existing bootstrap code (`src/sweet/server/http.mojo`, `src/sweet/server/tcp.mojo`, `src/sweet/reactor/epoll.mojo`, `src/sweet/config/server.mojo`) remains available for observation and is not evidence of shipped compliance.

## 18. Evidence & Traceability

| Requirement | Design § | Source / evidence |
|---|---|---|
| 1 Boundary/ownership | §1, §2, §15 | Execution Model; Constitution; Req 26/27 |
| 2 Configuration | §3 | Req 17; Kestrel options/endpoints; Uvicorn settings |
| 3 Listeners/accept | §4 | Go `net/http` Serve backoff; Kestrel transports; Execution Model |
| 4 Transport/dispatch | §5, §9 | HTTP/2 Req 2; HTTP/3; `sweet.http.wire` |
| 5 Admission | §6 | Kestrel limits; Uvicorn `limit_concurrency`; hyper readiness |
| 6 Deadlines | §7 | Kestrel timeouts/min-rate; Go timeouts; hyper header-timeout hazard |
| 7 Feature pipeline | §8 | Kestrel connection middleware; tower layers |
| 8 Handoff/lifecycle | §9 | Execution Model; Go `ConnState`; WS/SSE/H2/H3 specs |
| 9 Drain/lame duck | §10 | Req 23.6; sweet-lifecycle; Uvicorn server behavior; hyper shutdown guide |
| 10 Supervision | §11 | Uvicorn workers/`fd`/`limit_max_requests` |
| 11 Observability | §12 | Sweet Observability/Debugging; Go `ConnState` |
| 12 Resource safety | §13, §14 | Execution Model; Memory `INV-M1..M8` |
| 13 Performance | §13 | Request Lifecycle Perf; Req 18 |
| 14 Non-goals | §15 | Spec ownership map |

**Current evidence.** The Linux bootstrap has a minimal `TcpServer`, `HttpServer`, epoll loop with 128 fixed slots, 8 KiB receive window, 10 s deadlines, and a 2 MiB output check. This is observation-level evidence only; it lacks connection admission typing, feature pipeline, drain state machine, supervisor, and the bounded ownership above. See [research.md](research.md) and [requirements.md](requirements.md) for the full contract.

### Driver contract

`DriverPort` describes the worker boundary for both backends. Probe and
freeze capabilities, register a generation-tagged slot, arm interest or submit
owned buffers, poll within the turn budget, cancel and retire. Return progress,
would-block, EOF, terminal error and buffer release distinctly. Require the
same stale-event, partial-write, budget requeue and exactly-once retirement
traces across backends. Keep feature introduction dates in §4.2 distinct
from the Linux 6.1 project floor.

Before enabling io_uring record the effective `io_uring_disabled` setting,
Seccomp and NoNewPrivs state, actual setup and operation probes, deployment
mediation requirement and enforcement evidence. Mark unreadable facts
unknown. Seccomp checks on enter cannot inspect individual SQEs. Ring
restrictions on a disabled ring cover that ring only. Where operation-level
controls are required, prove coverage for every allowed operation under the
deployed host policy or disable the backend. Prefer the simplest sufficient
filter and assume no inherited filtering capability at the baseline.
Fail closed on unknown required evidence. Log each probe outcome and reason
once, fall back to epoll in automatic mode and refuse a required failed mode
before bind. Expose the same redacted facts, requested and selected backend,
feature flags, fallback causes and steering observations in admin status
and the planned `sweet doctor` driver report.

`SteeringProbe` reads queue counts, RSS table and hash fields (ethtool
-l/-x/-n), interrupt deltas, effective IRQ affinity, version-decoded softnet
deltas, NUMA local CPUs, irqbalance policy and boot affinity. Trace RX queue
through IRQ and softirq CPU to actual worker. Reuseport and QUIC connection
routing alone cannot establish locality or distribute one ordered flow.
Compare many flows against one hot flow before changing queue capacity.
Operators own persistent steering changes and post-reboot checks.

Report TLS mode separately for TX and RX per connection where observable,
including unknown, userspace, kernel software and device record processing.
Count setup failures and device downgrades by direction, with aggregate
kernel counters as corroboration only. Userspace retains certificate and
handshake policy. Include kernel and device keys in exposure review. Require
sequence, nonce, control record and rekey pause/resume correctness through
segmentation, retransmission, reordering, resync and resource exhaustion
before promotion. No kTLS claim for QUIC or full TCP offload.

### Static assets

> **Finalized · 2026-12-19 · Decision 4.** The server owns authorized file leases, `sendfile` and bounded fallback.
> Routing selects the resource. Auth and Guard decide access. Applications
> or external tools own asset builds, transformations and CDN delivery.
>
> [Requirement 13.7](requirements.md#static-file-transfer-requirement-137)
> still needs a partial send followed by buffered fallback. The
> [`INV-WRITE`](../../../verification/registry/invariants.json) progress
> model alone cannot establish that the file resumes at the correct offset.

Accept only authorized regular-file leases rooted beneath a configured asset
directory. Reject traversal, symlink escapes and mutable sources. Publish
immutable versions by writing and syncing a sibling then atomically renaming.
Keep the old inode immutable even after the last application send. Validate
size and ranges on the opened descriptor. Offload blocking file work including
potentially faulting sendfile calls away from reactor turns with exclusive
ordered writer ownership and bounded cancellation.

Where framing permits, advance sendfile by actual progress up to the smaller
of remaining bytes, turn allowance and 0x7ffff000 per call. Resume short
writes, park on EAGAIN, fail premature EOF and count EINVAL/ENOSYS fallbacks
to bounded buffered transfer from the current offset. Corking changes packet
timing only. Compression and userspace TLS require transformed output.
Claim TLS file copy avoidance only with proven TX device processing,
`TLS_TX_ZEROCOPY_RO` and immutable pages throughout retransmission.

### Loaded latency

For each server and client transport profile declare an added-p95 limit,
queue sojourn target and observation interval before running. Use matched
protocol, priority, packet size and offered rate. Report p50/p95/p99 idle,
upload saturation, download saturation, simultaneous saturation and recovery
to baseline. Compare each loaded p95 minus idle p95 with its limit and report
recovery time. ICMP alone is insufficient. Without a declared budget or
attribution evidence report observations only.

Identify where delay accrues before recommending changes. Record queue age
and bytes divided by observed drain bytes/s as estimated seconds of delay.
Report stalled queues separately. Bound unsent bytes by write progress.
Operators own qdisc and shaping changes.

| Queue | Evidence to collect |
|---|---|
| Application output | Oldest enqueue, retained bytes and socket notsent |
| TCP small queues | Socket memory, pacing and TSQ throttle traces |
| qdisc | tc backlog, drops and marks |
| Driver ring and BQL | Descriptor occupancy, byte limit and driver drops |
| NIC and PHY | Hardware pause and error counters |
| Upstream | Paired path probes and access-link telemetry |
| Receiver socket | Receive queue, advertised window and receive drops |

Separate softnet, driver, qdisc and protocol drops. Mark inaccessible stages
unknown. Calculate burst BDP in bytes as measured bits/s × loaded RTT in
seconds / 8. Never target that as standing backlog. Compare configured TCP
settings with negotiated window scaling, live receive window and limiting
time. Preserve autotuning by leaving SO_RCVBUF and SO_SNDBUF unset unless a
specific flow has a measured override. Budget actual socket memory across
concurrent flows plus overhead against tcp_mem in pages. Protocol credit is
charged on admission. Record congestion controller, loss, verified path MTU
and offloads before attributing changes to window sizing.

For a tail regression examine ancestor cgroup cpu.stat interval deltas
(periods, throttles and throttled time), steal and frequency, producer logging
cost and collector pressure including overflow counters, then allocations and
faults. Throttled periods are not CPU lost. Audit synchronous DNS, file I/O
and fsync on workers and require zero steady-state major faults on the
reference run. Separate CPU and blocked time. For SPSC or bridge stalls
correlate process lifetime, object, address and call site with owner wall and
CPU time, waiter scheduling delay and quota of both parties. Decide spin
versus park by hold tails and CPU per completion.

Test cache hypotheses with LLC MPKI, IPC and backend stalls at matched load.
For packing, outlining or monomorphization require deployed hot addresses,
correlated host-supported fetch/front-end/iTLB events and a single-change
variant improving throughput or tails at equivalent correctness. Flat
counters or section size alone cannot establish causality.

For each profile register a numeric syscall ceiling per completed request
from a reproducible baseline before comparing variants. Include poll,
submission, wakeups, failed calls and batch sizes. An unset ceiling blocks
a pass. XDP early drop remains research only. Exclude AF_XDP and device
memory receive from the driver set. Reconsider only after repeatable evidence
of a receive bottleneck after steering and batching, equivalent safety and
an independently measured benefit.
