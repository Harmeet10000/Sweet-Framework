# Requirements: Sweet Server Runtime Shell

**Status:** Normative design requirements; Mojo implementation held by S1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`.
**Authority:** Sweet Constitution; [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Execution Model](../sweet-api-framework/execution-model.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Sweet Lifecycle](../sweet-lifecycle/requirements.md); [Sweet Memory](../sweet-memory/design.md); [Research](research.md).
**Scope:** Endpoint configuration, listeners and transports, connection admission and limits, connection lifetime deadlines, connection feature pipeline, protocol handoff, graceful shutdown/lame duck, multi-worker supervision, and server observability. Protocol framing, routing, schemas, and lifecycle orchestration are owned elsewhere and referenced, not redefined.

## 1. Introduction

Sweet Server (`sweet-server`) is the runtime shell between the Linux kernel and Sweet's sans-I/O protocol engines. It binds configured endpoints, accepts connections within explicit limits, owns each connection's runtime slot and deadlines, runs a small ordered connection-feature pipeline, selects the protocol adapter for the endpoint, and drains everything within a monotonic shutdown budget.

`sweet-server` does not parse HTTP, frames, WebSocket, SSE, QUIC, or TLS records. It does not route requests, validate schemas, serialize responses, run request middleware, or manage application services. Those belong to [sweet-http2](../sweet-http2/requirements.md), [sweet-http3](../sweet-http3/requirements.md), [sweet-websocket](../sweet-websocket/requirements.md), [sweet-sse](../sweet-sse/requirements.md), [sweet-api-framework](../sweet-api-framework/requirements.md), [sweet-lifecycle](../sweet-lifecycle/requirements.md), and the HTTP/1.1 wire adapter in `sweet.http`.

The runtime is thread-per-core per [Requirement 9](../sweet-api-framework/requirements.md). One worker core owns a connection from accept through retirement. All runtime code is Mojo-only per [Requirement 26](../sweet-api-framework/requirements.md), and implementation remains held by S1 per [Requirement 27](../sweet-api-framework/requirements.md).

## 2. Glossary and Normative Language

- **Endpoint:** one configured listen target: address/port, Unix socket path, inherited descriptor, or explicit bind-only rule, with its transports, protocol set, limits, and connection features.
- **Listener:** the bound operating-system socket object owned by a worker or supervisor; binding is not accepting.
- **Transport:** the byte or datagram carrier under a connection: TCP, TLS-over-TCP, Unix domain stream, or UDP/QUIC. Transport owns its handshake and record I/O boundary only.
- **Connection slot:** the per-core, generation-tagged runtime record holding a descriptor/fixed-file index, connection state, deadlines, protocol adapter lease, and feature state.
- **Connection feature:** an ordered, capability-gated runtime stage that runs once per connection before protocol dispatch (for example trusted `PROXY` validation, TLS handshake, connection metrics, idle policy).
- **Protocol adapter:** the runtime glue that binds one connection slot to a sans-I/O engine (HTTP/1.1, HTTP/2, HTTP/3, WebSocket, SSE) and its `CanonicalOpIR` dispatch path.
- **Protocol set:** the compile-time or configuration-selected set of protocols an endpoint may speak: `H1`, `H2`, `H3`, and upgrade/stream capabilities required by the endpoint.
- **Admission:** the decision to accept a new connection or upgraded stream into a slot under configured limits, or to refuse it with a typed outcome.
- **Drain:** the three-phase shutdown sequence of [Requirement 23.6](../sweet-api-framework/requirements.md): stop accepting, finish in-flight work, enforce a deadline.
- **Lame duck:** the period after listeners stop accepting and before termination, during which accepted connections finish or receive protocol-specific shutdown notifications.
- **`ConnectionArena`:** bounded connection-lifetime storage owned by the connection's core and reset at retirement.
- **`RequestArena`, `PendingSlot`:** defined in [sweet-memory](../sweet-memory/design.md) and the execution model; not redefined here.
- **Tier-0:** bounded nonblocking socket/epoll baseline. **Tier-1:** probed `io_uring`/kernel-batching optimizations preserving Tier-0 semantics.
- **`[design]`:** selected acceptance target, not a measured claim.

“MUST”, “SHALL”, and “MUST NOT” are normative. Acceptance criteria use EARS-style “WHEN”, “WHILE”, and “THE system SHALL” statements.

## 3. Requirements

### Requirement 1: Boundary, Ownership, and Dependency Policy

**User story:** As a framework maintainer, I want the server shell to stay a thin runtime owner, so that protocols, routing, and application behavior keep their single owners.

1. `sweet-server` SHALL own endpoint configuration, listeners, transports, connection admission and slots, connection deadlines, connection feature ordering, drain orchestration, worker supervision, and server-level diagnostics.
2. `sweet-server` SHALL NOT parse or serialize HTTP/1.1 messages, HTTP/2 or HTTP/3 frames, HPACK/QPACK, WebSocket frames, SSE events, TLS records, or QUIC packets.
3. `sweet-server` SHALL NOT own route resolution, schema validation, request middleware, handler invocation, `Outcome` mapping, or response encoding; those operations remain with `sweet-api-framework` and `CanonicalOpIR`.
4. `sweet-server` SHALL NOT own service boot order, dependency waves, scheduler/task draining, or process exit sequencing beyond the listener and connection phases delegated by `sweet-lifecycle`.
5. `sweet-server` SHALL be Mojo-only at runtime with no foreign runtime dependency, and SHALL follow the S1 stability hold before implementation.
6. Protocol selection SHALL use the neutral `sweet.http.wire` layer and its adapters; `sweet-server` SHALL NOT import protocol packages in a cycle or duplicate their dispatch tables.
7. `sweet-server` SHALL introduce no allocator primitive; all connection and slab storage SHALL come from `sweet-memory` pools and arenas.

### Requirement 2: Typed Configuration and Pre-Bind Validation

**User story:** As an operator, I want one validated, immutable server configuration, so that invalid or unsafe settings fail before any socket is bound.

1. THE configuration SHALL be a typed `ServerConfig` containing worker count, listener count, endpoint definitions, global connection limits, deadline defaults, shutdown budgets, observability switches, and defaults for bind/accept behavior.
2. `ServerConfig` SHALL contain one or more `EndpointConfig` values; each endpoint SHALL declare its bind target (host/port, Unix socket path, or inherited descriptor), transport set, protocol set, per-endpoint limits, feature pipeline, and TLS/QUIC capability references.
3. WHEN configuration validation fails, THE entrypoint SHALL report one typed diagnostic with domain and hint and exit before binding any socket, per [Requirement 17.10](../sweet-api-framework/requirements.md).
4. THE validator SHALL reject port values outside `1..65535`, `num_workers < 1`, negative or nonsensical limits, zero listener counts, duplicate bind targets unless explicitly permitted, unsupported protocol/transport combinations, and any buffer/slot budget that exceeds the configured `sweet-memory` budget.
5. THE validator SHALL require an explicit reviewed Mojo provider for TLS or QUIC endpoints; a missing or held capability SHALL fail validation with `SW302 unsupported_capability` (or the confirmed server diagnostic range) and SHALL NOT downgrade to cleartext or another protocol.
6. Protocol limit structs (for example HTTP/2 stream limits, HTTP/3 limits, WebSocket/SSE upgrade limits) SHALL be defined by their owning specs and embedded or referenced in `EndpointConfig`; `sweet-server` SHALL validate range/consistency without redefining their semantics.
7. AFTER validation and startup, THE configuration view SHALL be immutable process-lifetime state; reload SHALL follow validate → drain-or-rollback → rebuild per [Requirement 17.12](../sweet-api-framework/requirements.md) and SHALL NOT mutate live config in place.
8. THE cascade and environment handling SHALL reuse the framework configuration engine and `SWEET_` prefix rules of [Requirement 17.8–17.14](../sweet-api-framework/requirements.md); `sweet-server` SHALL NOT introduce a parallel environment parser.
9. `@secret` fields (certificate paths, tokens, keys) SHALL be redacted in diagnostics, admin status, logs, and dumps.

### Requirement 3: Listener Binding, Accept Strategies, and Accept Failure Handling

**User story:** As an operator, I want reliable nonblocking accept with predictable failure behavior, so that connection floods or host resource exhaustion do not spin or crash a core.

1. THE supervisor SHALL bind all configured listeners after configuration freeze and service readiness prerequisites, and SHALL arm accept only when the application is ready to process work per [Sweet Lifecycle](../sweet-lifecycle/requirements.md).
2. EACH endpoint SHALL use a nonblocking listening socket with configurable `backlog`, `SO_REUSEADDR` policy, optional `SO_REUSEPORT`, TCP `TCP_NODELAY`/`TCP_QUICKACK` policy, and optional inherited descriptor (`fd`) support.
3. THE accept strategy SHALL be selectable per installation/config: `reuseport` distribution across workers (initial choice where supported, pending the DR-29 comparison) or supervisor-bound shared descriptor (including inherited `fd`), and SHALL be recorded in admin status.
4. Tier-1 SHALL use `io_uring` multishot accept with fixed-file indices when probed and enabled, preserving Tier-0 semantics; Tier-0 SHALL use nonblocking `accept`/`accept4`.
5. WHEN accept returns a transient error, THE worker SHALL retry within a bounded turn budget and back off exponentially (design target 5 ms → 1 s cap) without blocking the reactor or spinning.
6. WHEN accept fails due to descriptor/resource exhaustion (`EMFILE`, `ENFILE`, `ENOBUFS`, `ENOMEM`), THE runtime SHALL enter a typed degraded state, pause admission on that endpoint, report a stable diagnostic, and resume with probe/backoff rather than terminating the worker or silently dropping connections.
7. WHEN accept fails persistently due to a fatal listener error, THE worker SHALL report the failure and stop that endpoint without corrupting unrelated endpoints or live connections.
8. A bound listener SHALL be closed on all startup-failure and shutdown paths; no path SHALL leak descriptors across worker restart or reload.
9. `sweet-server` SHALL support TCP and Unix domain stream listeners; datagram listeners for HTTP/3 SHALL bind and validate through the same endpoint model and hand packets to the `sweet-http3` adapter.
10. Keep `SO_INCOMING_CPU` an explicit opt-in. Report whether the requested affinity was applied. Do not infer support from `SO_REUSEPORT` or change the accept strategy silently.
11. An optional completion backend SHALL leave SQPOLL disabled unless requested. Reject an unavailable required capability before accepting work. In automatic mode report the fallback and its reason. See [selection and probes](design.md#42-accept-strategies).

### Requirement 4: Transport Abstraction and Protocol Dispatch

**User story:** As an application author, I want one endpoint to select the right protocol safely across transports, so that HTTP/1.1, HTTP/2, HTTP/3, WebSocket, and SSE share one application path.

1. `sweet-server` SHALL expose a narrow listener/transport boundary (bind, register readiness, accept new connection or datagram, read/write window hooks or handoff, close) that protocol adapters consume without owning descriptors.
2. THE endpoint SHALL select protocol from its configured `ProtocolSet` and transport: TLS ALPN where applicable, HTTP/2 prior-knowledge preface and configured `h2c` upgrade per [sweet-http2 Requirement 2](../sweet-http2/requirements.md), HTTP/3 over QUIC per [sweet-http3](../sweet-http3/requirements.md), and HTTP/1.1 fallback only where the endpoint explicitly allows it.
3. WHEN a protocol or transport capability is unavailable, held, or not negotiated, THE endpoint SHALL reject or close according to the protocol's defined unsupported path with one stable diagnostic and SHALL NOT reinterpret bytes as another protocol or silently downgrade.
4. Protocol detection SHALL be delegated to the neutral `sweet.http.wire` dispatcher and sans-I/O engines; `sweet-server` SHALL preserve peeked/unconsumed bytes and SHALL NOT consume protocol bytes before handoff.
5. TLS handshakes and QUIC handshakes SHALL be bounded by explicit handshake deadlines and SHALL occur through the reviewed capability boundary; `sweet-server` owns the deadline and connection slot, not the cryptographic records.
6. `sweet-server` SHALL support trusted-edge deployment modes (reverse proxy TLS termination, `PROXY` protocol v1/v2, `h2c`) only when explicitly configured with trusted peer sets; untrusted peers SHALL NOT supply proxy identity, and a configured PROXY preface SHALL fail closed on malformed input.
7. Connection-level upgrade to WebSocket or SSE (`Duplex`/`ServerStream`) SHALL keep the connection tracked by the server slot for lifetime, deadlines, observability, and drain; the server SHALL NOT treat upgraded connections as untracked app-owned descriptors.

### Requirement 5: Connection Admission, Capacity, and Backpressure

**User story:** As an operator, I want bounded connection admission with clear refusal semantics, so that load cannot exhaust memory or starve ordinary requests.

1. EACH worker core SHALL own a bounded connection slot table with generation identifiers; slot reuse SHALL require generation match, and exhausted tables SHALL refuse admission without corrupting existing slots.
2. THE runtime SHALL enforce configurable limits for total concurrent connections (per core and optional process snapshot), upgraded connections/streams, active request concurrency, and per-protocol slot state; limits SHALL have documented defaults derived from the memory budget or explicit configuration.
3. WHEN a limit is reached, THE admission decision SHALL be one of a closed typed set: pause accepting for an endpoint, refuse an accepted connection with a protocol-appropriate response where one is legal, or close immediately; the chosen policy SHALL be configurable and counted.
4. THE runtime SHALL count and expose admitted, refused, active, and retired connections per endpoint and core, and SHALL distinguish refusal causes.
5. LONG-LIVED upgraded connections (`Duplex`, `ServerStream`) SHALL be subject to their own configured limit so they cannot starve ordinary request admission; exceeding it SHALL use the typed refusal path.
6. ADMISSION SHALL implement readiness/backpressure: a full queue or exhausted slot budget SHALL pause reads or accept rather than buffering without bound, and SHALL NOT give a worker permission to park indefinitely while work is runnable.
7. WHEN a connection is refused or closed before dispatch, THE server SHALL release its slot, descriptor/fixed-file index, and arena exactly once and record one terminal outcome.

### Requirement 6: Connection Deadlines and Slowloris Defenses

**User story:** As an operator, I want explicit absolute deadlines per connection phase, so that slow or stalled peers cannot pin connections or memory forever.

1. THE runtime SHALL schedule connection deadlines through the shared intrusive `TimerWheel` using lazy arm/disarm rules; it SHALL NOT create per-connection timer threads or scan all connections every event turn.
2. THE runtime SHALL maintain distinct deadlines with explicit start points and reset rules:
   - handshake deadline for TLS/QUIC handshake completion;
   - header receive deadline measured absolutely from the first byte of each message to completion of its header block, independent of read-drip count;
   - idle keep-alive deadline restarted only at complete message boundaries between requests;
   - write-progress deadline while output bytes are pending, enforcing minimum forward drain progress;
   - minimum data-rate windows for request and response bodies with configured bytes-per-second and grace period;
   - an optional maximum connection lifetime and maximum requests per connection.
3. WHEN a peer sends data too slowly or stalls past its deadline, THE runtime SHALL terminate the affected connection with the appropriate protocol error/close path and release resources once, without affecting unrelated connections.
4. THE header deadline SHALL be enabled by default with a safe value; a disabled or zero timeout SHALL NOT be the accidental default, and every timeout's `0`/unset semantics SHALL be explicit and documented.
5. THE runtime SHALL expose current deadline state for diagnostics and tests without requiring wall-clock sleeps, using an injectable monotonic clock and deterministic test clock.
6. THE runtime SHALL support per-connection and per-endpoint overrides of deadline values where the protocol feature allows it, validated before application.
7. DEADLINE firing SHALL be race-free with slot reuse: a stale timer or event for a retired/reused slot SHALL be discarded by generation/epoch comparison.

### Requirement 7: Connection Feature Pipeline

**User story:** As a framework maintainer, I want ordered connection-level features with clean teardown, so that cross-cutting transport concerns compose without touching protocol or application middleware.

1. THE runtime SHALL allow an ordered list of connection features per endpoint; each feature SHALL declare its capabilities and whether it can short-circuit the connection.
2. EACH feature SHALL receive a bounded connection context and MAY inspect/modify metadata, wrap the transport or I/O boundary, attach connection features/flags, or reject the connection with a typed outcome before protocol dispatch.
3. FEATURES SHALL run in configured order before protocol dispatch; entered features SHALL unwind in reverse order through infallible, non-parking finalizers that never overwrite a primary error or `Abort`.
4. BUILT-IN connection features SHALL include at minimum: connection lifecycle observability (transition events/metrics), trusted-proxy validation (`PROXY`/forwarded-header trust setup), optional TLS/QUIC handshake feature, connection logging, and deadline/admission policy application.
5. THE pipeline SHALL NOT run request-level middleware, route handlers, or response serializers; request middleware remains owned by `sweet-api-framework`.
6. WHEN a feature rejects a connection, THE runtime SHALL drain/close the connection according to the feature's typed outcome and SHALL NOT dispatch any protocol or application work.
7. FEATURE state SHALL live within the connection's bounded storage; no feature SHALL introduce unbounded per-connection allocation or hidden cross-core calls on the hot path.

### Requirement 8: Protocol Handoff and Per-Connection Lifecycle

**User story:** As a framework user, I want every connection to follow one lifecycle regardless of protocol, so that limits, observability, cancellation, and drain behave consistently.

1. THE server SHALL expose a protocol-adapter contract covering initialization with a connection slot, processing readiness and incoming bytes, emitting output intents, handling protocol drain/close signals, and finalization; the contract SHALL be independent of any specific protocol package.
2. THE server SHALL drive parsing and response production through the sans-I/O engines' explicit step contracts; it SHALL own buffers and I/O readiness, while engines own deterministic protocol state and events.
3. THE connection lifecycle SHALL have explicit states (for example `Accepted → Features → Handshake/Detect → Active → Draining → Closing → Retired`) and SHALL record transitions for diagnostics.
4. A connection SHALL be owned and mutated by exactly one worker core from accept to retirement; cross-core work SHALL use bounded SPSC messages or delegated tasks and SHALL NOT mutate connection state directly.
5. `ServerStream` (SSE) and `Duplex` (WebSocket) connections SHALL remain first-class connections with idle `EPOLLOUT` disarmed, `TimerWheel` keep-alive/notification handling, and drain participation, delegating their framing to the owning specs.
6. WHEN application work suspends on I/O, the runtime SHALL allow parking with request arena reset and `PendingSlot` continuation per the execution model; no connection slot may keep a request arena pinned across a wait.
7. ON terminal error, protocol close, peer EOF, or deadline expiry, THE runtime SHALL finalize the adapter exactly once, release I/O registrations and leases, reset the connection arena, and recycle the slot with a new generation.

### Requirement 9: Graceful Shutdown, Lame Duck, and Drain

**User story:** As an operator, I want predictable, bounded shutdown with protocol-correct notifications, so that active work completes, clients can retry safely, and hung peers cannot hold the process open.

1. THE server SHALL implement the three-phase drain of [Requirement 23.6](../sweet-api-framework/requirements.md) under `sweet-lifecycle` orchestration: Phase 1 stop accepting on all listeners and disarm multishot accept; Phase 2 drain active connections within the normal response path; Phase 3 enforce the absolute `drain_deadline` and force-close remaining connections.
2. DURING Phase 2, THE server SHALL signal protocol adapters so HTTP/1.1 responses carry `Connection: close`, HTTP/2 and HTTP/3 send graceful GOAWAY and refuse new streams, and idle keep-alive connections close immediately.
3. UPGRADED `Duplex`/`ServerStream` connections SHALL be tracked and notified with their protocol-appropriate shutdown message before force-close at their configured shorter grace, rather than being left open or silently dropped at deadline.
4. THE drain SHALL use monotonic absolute deadlines and SHALL continue servicing connections and timers throughout the drain; the worker SHALL NOT drop a connection state while it is still completing drain work.
5. WHEN the process receives a shutdown signal (`SIGINT`/`SIGTERM`), THE supervisor SHALL begin drain via the lifecycle sequence and SHALL stop accepting before completing application/service shutdown; signal handlers SHALL be minimal and defer work to the server/lifecycle loop.
6. THE server SHALL support lame-duck behavior: workers finish only previously admitted work on existing connections during the configured lame-duck window while listeners are closed, with handlers/streams able to observe drain state through a read-only context flag where the operation contract permits.
7. AFTER Phase 3, THE server SHALL finalize all remaining connections, flush configured server diagnostics/metrics, and report one terminal shutdown summary; no path SHALL block indefinitely waiting for peer close.
8. FORCED termination SHALL close descriptors and release resources deterministically; no drain path SHALL abandon an in-flight protocol state machine mid-update or double-finalize a connection.
9. Repeated shutdown requests SHALL join the same drain without extending deadlines or repeating notifications, cleanup or summaries. Every admitted request SHALL end once in a response or recorded abort. At forced abort fence all new writes, including callbacks and queued suffixes. Late completions may only retire outstanding leases.

### Requirement 10: Multi-Worker Supervision and Worker Lifecycle

**User story:** As an operator, I want a supervision model for workers and zero-downtime reloads, so that crashes or rolling restarts do not drop traffic unnecessarily.

1. THE runtime SHALL support `num_workers >= 1`; the single-worker mode SHALL avoid supervisor overhead while preserving identical semantics.
2. IN multi-worker mode, A supervisor SHALL bind/share listeners according to the accept strategy (reuseport or inherited/shared descriptor), spawn workers, track readiness, and report aggregated status.
3. EACH worker SHALL report readiness only after listeners are armed and startup prerequisites are complete; failures during worker startup SHALL be reported with a stable diagnostic and SHALL NOT mark the server ready.
4. WHEN a worker terminates unexpectedly, THE supervisor SHALL restart it according to configured policy with bounded backoff and SHALL surface crash counts; repeated crash loops SHALL fail loudly rather than silently spinning.
5. THE runtime SHALL support `max_requests` rotation with per-worker jitter, triggering graceful drain and replacement without dropping in-flight work; jitter SHALL be deterministic under test clock/random and entropy-seeded in production.
6. RELOAD SHALL follow validate → drain-or-rollback → rebuild and SHALL support socket inheritance or zero-downtime handoff where platform capabilities allow; no reload SHALL mutate frozen config in place.
7. WORKER shutdown SHALL coordinate with `sweet-lifecycle` budgets, ensuring services/schedulers/tasks are drained in the lifecycle order after listeners stop and within the declared budgets.

### Requirement 11: Observability, Diagnostics, and Admin Integration

**User story:** As an operator, I want connection-level visibility without hot-path allocation, so that saturation, accept failures, and drain behavior are explainable.

1. THE server SHALL record bounded, low-cardinality metrics/cells for active connections, accepted/closed/refused connections, upgraded connections, accept errors/backoff state, deadline expirations by class, drain phase, and worker restarts, following [sweet-observability](../sweet-observability/requirements.md) ownership rules (per-core write, scrape merge).
2. CONNECTION lifecycle transitions and abnormal closes SHALL emit compact, bounded records to the core-local Flight Recorder and, where appropriate, one `WideEvent` with redacted fields per [sweet-observability](../sweet-observability/requirements.md) and [sweet-debugging](../sweet-debugging/requirements.md).
3. THE server SHALL not allocate on the per-connection hot path for counters/tracing; heavy tracing tiers SHALL be subscriber-gated per observability requirements.
4. THE server SHALL expose its active reactor (epoll/io_uring), fallback reason, accept strategy, endpoint states, degraded accept state, and worker readiness through admin status, without exposing secrets.
5. DIAGNOSTICS SHALL use stable typed codes for server failures (configuration, bind, accept degradation, capability unavailable, drain timeout) and SHALL include the endpoint identity and cause without untrusted input in log field keys.
6. ADMIN/health listeners (for example UDS `/healthz /readyz /status /metrics`) SHALL be owned by `sweet-lifecycle`; `sweet-server` SHALL supply the connection/readiness facts those endpoints read.

### Requirement 12: Fault Handling and Resource Safety

**User story:** As a maintainer, I want every failure to release exactly the resources it acquired, so that long-running servers stay leak-free under error and attack conditions.

1. EVERY accepted descriptor/fixed-file index, connection slot, arena/slab lease, timer entry, and event registration SHALL have one owner and be released exactly once on success, error, cancellation, deadline, or forced shutdown.
2. WHEN `io_uring` or Tier-1 features are enabled, slots with in-flight submissions or pending zero-copy notifications SHALL remain quarantined until terminal kernel completion before reuse, per the execution model.
3. THE runtime SHALL enforce bounded receive/transmit windows and output ceilings per endpoint, and SHALL close a connection that would exceed its configured bounds rather than growing memory.
4. ACCEPT and protocol errors SHALL NOT corrupt unrelated connections or worker state; error formatting and slow paths SHALL remain off the hot instruction footprint.
5. THE runtime SHALL be robust to duplicate/stale events using generation/epoch checks and SHALL not act on readiness for a retired or reused slot.
6. THE runtime SHALL treat untrusted peer input (PROXY preface, proxy headers, ALPN, early protocol bytes) as untrusted until validated under configured limits and trust rules.

### Requirement 13: Performance and Measurement

**User story:** As a performance engineer, I want the server shell to stay outside the critical-path budget, so that end-to-end targets remain achievable.

1. Tier-0 SHALL use bounded nonblocking sockets and level-triggered epoll with optimistic inline send and `EPOLLOUT` armed only on partial write, per the execution model.
2. Tier-1 SHALL probe and enable `io_uring` multishot accept, provided-buffer receive, and submission batching only when both kernel support and the [driver policy gate](design.md#driver-contract) pass. Report observable seccomp and LSM policy, delegation constraints and unknowns. Preserve Tier-0 semantics and fallback.
3. THE server shell's steady-state per-request overhead SHALL be measured separately from protocol parsing, routing, and handler execution, and reported with syscalls, allocations, and cache/instruction footprint per [Requirement 18](../sweet-api-framework/requirements.md).
4. CONNECTION admission, slot lookup, and deadline checks SHALL be bounded O(1) with no heap allocation and no cross-core lock on the local path.
5. SCALING efficiency across worker cores, accept distribution balance, and drain latency SHALL be measured and reported per the roadmap profiles; measured results SHALL distinguish server overhead from protocol/application cost.
6. Apply the [driver contract](design.md#driver-contract) before admission and the [loaded latency protocol](design.md#loaded-latency) to transport comparisons. When a turn exhausts its budget with work still ready, requeue the generation-tagged connection once for a later turn without waiting for another edge. Recheck generation and backpressure on dispatch. Readiness establishes neither framing nor completion.
7. The server owns static-asset transfer after routing and authorization. Apply the [asset rules](design.md#static-assets) and [memory release fences](../sweet-memory/design.md#zero-copy-boundary-matrix) to every adapter.

### Requirement 14: Non-Goals and Explicit Boundaries

**User story:** As a reader, I want to know what this spec does not own, so that I do not duplicate or contradict neighboring specs.

1. `sweet-server` SHALL NOT specify HTTP/1.1, HTTP/2, HTTP/3, WebSocket, or SSE framing, parser state machines, header/HPACK/QPACK rules, or their detailed limits; those remain with their owning specs.
2. `sweet-server` SHALL NOT specify routing, `CanonicalOpIR` lowering, schema validation, middleware, error mapping, serialization, or OpenAPI/agent-graph generation.
3. `sweet-server` SHALL NOT specify TLS/QUIC cryptography or the `TlsProvider` internals.
4. `sweet-server` SHALL NOT specify scheduler/task/ORM/service shutdown ordering or admin endpoint implementations beyond the connection/readiness facts it supplies to `sweet-lifecycle`.
5. `sweet-server` SHALL NOT define a second configuration cascade, environment parser, logger core, allocator, timer wheel, or metrics registry.
6. WHERE a neighboring spec and this spec differ on a runtime-shell behavior, the master requirements and [Execution Model](../sweet-api-framework/execution-model.md) own cross-package behavior, and this spec SHALL be reconciled to them rather than forking behavior.

## 4. Requirement Traceability

| # | Requirement | Design section | Primary evidence / source |
|---|---|---|---|
| 1 | Boundary, ownership, dependency policy | §2, §17 | Execution Model; Constitution; Req 26/27 |
| 2 | Typed config and pre-bind validation | §3 | Req 17; Kestrel options/endpoints; Uvicorn settings |
| 3 | Listener binding, accept, failure handling | §4 | Go `net/http` Serve backoff; Kestrel transports; Execution Model |
| 4 | Transport abstraction and protocol dispatch | §5 | Ki H2/H3 specs; `sweet.http.wire`; Kestrel `HttpProtocols` |
| 5 | Connection admission and backpressure | §6 | Kestrel limits; Uvicorn `limit_concurrency`; hyper `poll_ready` |
| 6 | Connection deadlines and slowloris defenses | §7 | Kestrel `RequestHeadersTimeout`/`MinDataRate`; Go timeouts; hyper pitfall |
| 7 | Connection feature pipeline | §8 | Kestrel connection middleware; tower layers |
| 8 | Protocol handoff and connection lifecycle | §9 | Execution Model; Go `ConnState`; H2/H3/WS/SSE specs |
| 9 | Graceful shutdown, lame duck, drain | §10 | Req 23.6; sweet-lifecycle; Uvicorn server behavior; hyper shutdown guide |
| 10 | Multi-worker supervision | §11 | Uvicorn workers/`fd`/`limit_max_requests`; Go/Kestrel hosting |
| 11 | Observability and diagnostics | §12 | Observability/debugging specs; Go `ConnState`; Kestrel heartbeat |
| 12 | Fault handling and resource safety | §13, §14 | Execution Model; Memory LAW; `INV-M1..M8` |
| 13 | Performance and measurement | §13 | Request Lifecycle Perf; Req 18; roadmap profiles |
| 14 | Non-goals and boundaries | §15 | Spec ownership map |

## Architectural review

### Admission and handoff (Requirement 3, Requirement 5, Requirement 8)

- **Identity** — The accepting core, slot and generation identify one admitted connection across protocol selection and descriptor reuse.
- **Authority** — The worker checks endpoint acceptance and capacity at admission, then checks generation and connection state before handing bytes to the selected adapter.
- **Ownership** — The worker retains the descriptor, arena and capacity charge. The adapter receives a lease over that connection.
- **Lifetime** — Failed dispatch ends the lease. Close once, settle outstanding I/O and adapter references, then reset storage and return capacity. Reject stale callbacks by generation.
- **Evidence (hypothetical)** — After failed negotiation and descriptor reuse, a late handshake timeout closes the next client's connection.

### Drain (Requirement 6, Requirement 9, Requirement 10)

- **Identity** — Each worker tracks the connections admitted before its listener stopped accepting.
- **Authority** — Lame duck closes admission. The owner rechecks the drain deadline and live slot on each delayed wake before allowing continued work.
- **Ownership** — The supervisor coordinates shutdown. Workers retain their listeners, deadline records and live transports through cleanup.
- **Lifetime** — Deadline expiry forces remaining work to stop. Worker teardown waits for accept and connection operations to retire and timers to lose access to worker state.
- **Evidence (hypothetical)** — An accept completes after admission closes and the active count rises during drain.

### Static file transfer (Requirement 13.7)

- **Identity** — The authorized lease pins the opened inode and byte range across pathname replacement.
- **Authority** — Routing selects the resource. Auth and Guard grant access before the server accepts the [file lease](design.md#static-assets).
- **Ownership** — One ordered writer owns the lease and output offset. Advance only by actual progress, including across a buffered fallback.
- **Lifetime** — Cancellation stops further submissions. Keep the lease through outstanding file operations and the corresponding buffer references through transport release. Keep the published inode immutable even after the final application send.
- **Evidence (hypothetical)** — Send 4096 bytes of an 8192-byte range before `ENOSYS`. Restarting buffered transfer at byte zero would duplicate the first half.
