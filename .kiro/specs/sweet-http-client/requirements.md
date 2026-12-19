# Requirements: Sweet HTTP Client

**Status:** Normative design target; implementation is held by S1 and N1.
**Scope:** Outbound HTTP client runtime, its offline frozen endpoint descriptors, and diagnostic projections.
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md); [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Request Lifecycle Performance](../sweet-api-framework/request-lifecycle-perf.md); [Sweet Memory](../sweet-memory/design.md); [N1 native migration](../sweet-api-framework/native-migration.md); the ratified HTTP transport requirements carried forward from the historical [http-client-and-logger-enhancement](../http-client-and-logger-enhancement/requirements.md) and mapped in the traceability table below.
**Evidence precedence:** Sweet research and established `.kiro/specs/` contracts take precedence over generic defaults. References to Undici, fasthttp, libcurl, Hyper/Reqwest, and Flare are design-study anchors, not runtime dependencies or proof of Sweet performance.

## 1. Purpose, Scope, and Normative Language

Sweet HTTP Client provides a typed, bounded, reactor-native outbound HTTP interface for operations derived from `CanonicalOpIR`. Its implementation is a deep module: callers describe an outbound operation and consume a typed result or resource-safe stream; the module owns DNS, pooling, protocol state, deadlines, retries, backpressure, and connection retirement behind that interface.

`SHALL` states a requirement. `[design]` identifies a target, not a measured result. `[est.]` identifies an estimate with its basis. `[measured]` is reserved for a reproducible repository result that passes Constitution Principle IV. This specification authorizes no implementation while S1 or N1 is unsatisfied.

The package carries forward the ratified HTTP requirements for origin-scoped pooling, default-off trusted HTTP/1.1 pipelining, HTTP/2 push rejection and GOAWAY handling, streaming, absolute deadlines, Mojo DNS, retry budgets and idempotency, reactor-submitted synchronous calls, and their stated test and memory obligations. It supersedes the stale 0.26-era sketches in the historical combined spec.

## 2. Vocabulary and Contract

- **ClientEndpointSpec:** Frozen typed outbound operation metadata, including method, path prefix, static headers, response type, effects, and resource limits.
- **OriginId:** A process-registered `UInt16` index for `(scheme, host, port, proxy, tls_profile)`.
- **ClientReqSlot / ClientRespSlot:** Fixed-shape request and response storage acquired from the owning worker's `SlotPool`.
- **PendingDial:** A single in-progress origin dial to which concurrent eligible callers may join.
- **BodyLease:** The single-consumer response stream handle whose explicit terminal action is `consume()` or `discard()`.
- **Total deadline:** One absolute monotonic deadline inherited from the parent operation and covering DNS, pool wait, connection setup, redirects, retries, headers, and body completion.
- **EgressPolicy:** A frozen per-operation network confinement rule (`PublicOnly` by default, or explicit `AllowInternal(cidr_allowlist)`) enforced on canonicalized binary socket addresses at `connect()` time.
- **Trusted origin:** An origin explicitly enabled for a documented opt-in behavior, such as HTTP/1.1 pipelining; trust is not inferred from successful DNS, TLS, or a previous response.
- **Capability hold:** A capability not enabled until its Mojo implementation, stable API markers, security evidence, and interoperability gates pass; an unsupported request returns `SW302`.

The stable caller-facing interface is conceptually `request(ClientEndpointSpec, typed_input, RequestContext) -> Outcome[typed_response, ClientError]`, plus an explicit pull-stream result for streaming operations. Exact Mojo signatures and awaitable syntax remain held pending S1. Errors are typed and distinguish invalid configuration, unsupported capability, pool saturation, DNS, egress policy denial, proxy tunnel failure, deadline, transport, protocol, body limit, redirect, and upstream status outcomes. Cancellation and defects are not recoverable domain errors.

## 3. Cockburn Use Cases

### UC-CLI-01 — Issuing a Zero-Allocation Pooled Typed Call

- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Sweet application operation
- **Scope (System under Design):** Sweet HTTP Client and the owning worker reactor
- **Stakeholders & Interests:** The caller needs a typed response under its operation contract; users need bounded latency and no leaked connection; operators need pool metrics; maintainers need one frozen source of endpoint metadata.
- **Preconditions:** `AppPlan.freeze()` produced a valid `ClientEndpointSpec`; its origin has a registered `OriginId`; required capabilities are admitted; the caller has an active deadline.
- **Minimal Guarantees:** The request uses only its registered origin and configured budgets; no unbounded allocation occurs; every acquired slot is released exactly once; a returned response body is either consumed, discarded, or its connection is retired.
- **Success End Condition:** A typed response is hydrated directly from the receive slab into caller-owned result storage, and reusable transport state returns to its pool.
- **Trigger:** A handler or port invokes a frozen outbound operation.
- **Main Success Scenario:**
  1. The caller supplies typed inputs and explicit request context.
  2. The client acquires a core-local request slot and selects the origin pool by `OriginId`.
  3. The pool selects the least-outstanding eligible connection, or joins an existing `PendingDial`.
  4. The client patches dynamic values into the precompiled wire template and submits I/O to the owning reactor.
  5. The protocol parser validates framing and limits while receiving.
  6. The typed decoder hydrates the result directly from the receive slab without constructing a DOM.
  7. The client releases request, response, and connection leases according to their respective lifetimes.
- **Extensions:**
  - **2a.** No slot is available before the acquire deadline: return typed `PoolBusy`; do not grow an unbounded queue.
  - **3a.** A connection is connecting: join the bounded origin `PendingDial`; do not create a duplicate dial.
  - **5a.** Framing, body size, or decoding is invalid: fail the operation, discard or retire the connection as required, then release all slots.
  - **6a.** A response body is not requested by the caller: execute the bounded discard contract before reuse, otherwise destroy the connection.

### UC-CLI-02 — Joining a Cold Dial and Racing H3/H2 Without Blocking

- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Sweet application operation
- **Scope (System under Design):** DNS resolver, origin pool, and owning worker reactor
- **Stakeholders & Interests:** The caller needs a prompt first connection; other callers need to share cold-start work; operators need dial outcomes; security owners require that protocol selection never silently weakens security and that DNS resolution never dials prohibited internal or metadata addresses.
- **Preconditions:** A valid origin and total deadline exist; the configured protocol set, egress policy, and TLS profile have passed capability admission; the worker's reactor is active.
- **Minimal Guarantees:** DNS and connection attempts are nonblocking; no client-owned thread is spawned; every candidate binary IP passes `EgressPolicy` validation immediately before `connect()`; joined waiters are bounded and independently cancellable; a losing candidate is cancelled and cannot enter the pool; a weaker protocol is never silently selected.
- **Success End Condition:** The first valid negotiated connection is entered into the correct origin pool and wakes eligible waiters; all losing candidates are retired.
- **Trigger:** A request finds no reusable connection and initiates or joins a dial.
- **Main Success Scenario:**
  1. The resolver returns an ordered, validated address set under the request's absolute deadline.
  2. The pool creates one `PendingDial` for the origin; concurrent requests join its bounded waiter list.
  3. The reactor schedules address-family attempts using the configured RFC 8305 delays and advances them from readiness/timer events.
  4. When H3 is admitted and an `Alt-Svc` entry is valid, an H3 candidate and eligible H2 fallback are coordinated as nonblocking reactor state machines, not pthreads.
  5. The candidate that completes an acceptable secure negotiation first is atomically installed in the pool.
  6. The reactor cancels losing candidates, closes their transport state, and wakes waiters with the winning connection or one explicit failure.
- **Extensions:**
  - **1a.** DNS truncates: retry over TCP within the same deadline; malformed or mismatched answers are rejected.
  - **2a.** All waiters cancel: cancel the shared dial and release its state; one cancelled waiter alone does not cancel other waiters' work.
  - **3a.** An address fails: advance the bounded race schedule; do not exceed the configured attempt count or remaining deadline.
  - **3b.** A candidate address (including IPv4-mapped/translated IPv6 or an `Alt-Svc` target) violates the operation's `EgressPolicy`: reject that candidate before `connect()` with `EgressBlocked` (`SW323`) and never cache or pool it.
  - **4a.** TLS, H2, H3, or compression is held: return `SW302` before emitting an incompatible request; do not downgrade silently.
  - **5a.** No candidate wins before deadline: retire all candidates and return the most informative typed failure.
  - **5b.** H3 wins while H2 has started: cancel H2 immediately; no H2 handshake or application request may continue after the winner is committed.

### UC-CLI-03 — Streaming a Response With Backpressure and Mandatory Drain

- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Typed operation or streaming consumer
- **Scope (System under Design):** Sweet HTTP Client, protocol stream, and consumer pull interface
- **Stakeholders & Interests:** The consumer needs incremental bytes; upstreams need flow-control compliance; other callers need pooled connections not pinned by abandoned bodies; operators need bounded memory and cancellation visibility.
- **Preconditions:** The operation declares streaming mode and a finite encoded/decompressed byte budget; transport streaming capability is admitted; consumer owns a live `BodyLease`.
- **Minimal Guarantees:** The client never buffers the whole body implicitly; consumer backpressure stops further application delivery and bounds upstream reads; the body reaches exactly one terminal action; an unread body never makes an HTTP/1.1 connection reusable.
- **Success End Condition:** EOF is observed or the consumer explicitly stops; the body is fully consumed or discarded within its budget, and its stream/connection resources are released or retired.
- **Trigger:** The caller requests a streaming response or the typed operation declares a pull-stream result.
- **Main Success Scenario:**
  1. The client returns a `BodyLease` after validating response headers and declared length constraints.
  2. The consumer requests the next bounded chunk.
  3. The protocol state machine reads only within downstream demand and available receive capacity.
  4. The consumer processes the chunk and requests another, or pauses to apply backpressure.
  5. At EOF, the client validates framing, finalizes decompression within limits, and calls the resource finalizer once.
  6. The client releases the stream slot and reuses a connection only if the protocol confirms it is synchronized.
- **Extensions:**
  - **2a.** Consumer stops early: `discard()` drains within a configured byte/time budget; if drain cannot safely complete, retire the H1 connection or reset only the affected multiplexed stream.
  - **3a.** Encoded or decompressed limit is exceeded: stop delivery, return a typed limit error, cancel/reset the stream, and release owned storage.
  - **4a.** Consumer is slow: suspend reads or advertise flow-control credit only as permitted by the bounded receive ledger; do not allocate another body buffer.
  - **5a.** Peer reset, timeout, or shutdown occurs: run the same exactly-once finalizer and cleanup path as EOF.

### UC-CLI-04 — Handling Brownout With Deadlines, Retry, and Safe Hedging

- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Sweet application operation
- **Scope (System under Design):** Sweet HTTP Client resilience policy and origin pool
- **Stakeholders & Interests:** The caller needs bounded failure time; upstreams need overload amplification constrained; users need no duplicate unsafe side effects; operators need actionable, low-cardinality diagnostics.
- **Preconditions:** The operation declares its effect and `replay_safe` status in `CanonicalOpIR`; retry and hedge policies are explicit; clock and random sources are injected; the request has an absolute deadline.
- **Minimal Guarantees:** No attempt starts after the deadline; retries consume the per-origin budget; request bodies are replayable before replay; hedging is rejected unless `replay_safe = True`; every losing attempt is cancelled and drained/reset; response and arena resources are released once.
- **Success End Condition:** The first valid acceptable response is delivered, or a typed terminal error is returned with all attempts retired and the operation's minimal resource guarantees preserved.
- **Trigger:** An upstream timeout, connection failure, retryable response, circuit state, or configured hedge delay occurs.
- **Main Success Scenario:**
  1. The client checks the operation's frozen replay-safety and body-replay contract.
  2. The initial attempt consumes the shared total deadline and origin bulkhead capacity.
  3. A qualifying pre-response failure may schedule full-jitter backoff if the retry budget and remaining deadline permit.
  4. If `Hedge(delay_ms)` is configured, a second attempt may start only after the delay, on a distinct healthy eligible connection, and only for a replay-safe operation.
  5. The first valid response wins; the client cancels other attempts and applies the response body terminal contract.
  6. Metrics and a wide event record bounded outcome and attempt counts without body or credential values.
- **Extensions:**
  - **1a.** Refuse both policies if the body cannot be replayed. If the operation lacks replay safety, refuse hedging and allow sequential retry only with a valid key covered by the declared server deduplication contract.
  - **3a.** Retry budget is exhausted or deadline cannot cover backoff plus another attempt: return the original typed failure.
  - **4a.** Candidate shares the same failing connection or bulkhead: do not treat it as an independent hedge.
  - **5a.** A losing request may have been processed upstream: do not claim rollback; report uncertain completion according to the operation contract.
  - **5b.** Cancellation races with completion: exactly one terminal outcome wins; late completions fail generation checks and cannot double-release slots.

## 4. EARS Requirements

### CLI-01 — Frozen Typed Outbound Operations

1. THE client SHALL derive outbound endpoint descriptors, effect declarations, retry safety, budgets, and verification obligations from `CanonicalOpIR`; a manually maintained runtime shadow manifest is prohibited.
2. WHEN `AppPlan.freeze()` validates an outbound endpoint, THE compiler SHALL reject inconsistent method/path/header templates, missing finite body limits, invalid policy combinations, and unadmitted capabilities with stable diagnostics.
3. THE `ClientEndpointSpec` SHALL support a static method, path prefix, `Host`, `Accept`, `User-Agent`, and constant headers; those bytes SHALL be stored once in immutable process-static wire templates.
4. WHEN a request uses a frozen template, THE client SHALL copy the static template to a bounded 128-byte-headroom TX slab and patch only declared dynamic fields; the steady-state pooled path SHALL NOT build header `String` values or a `Dict`.
5. THE origin registry SHALL intern `(scheme, host, port, proxy, tls_profile)` once as `OriginId: UInt16`; request-time pool selection SHALL be O(1) indexed lookup and SHALL NOT concatenate host and port strings.
6. IF origin registration exceeds the representable registry or configured capacity, THE client SHALL fail registration explicitly; it SHALL NOT wrap, alias, or allocate an unbounded fallback map.

### CLI-02 — Reactor, Pool, and Slot Ownership

1. THE client SHALL use the owning worker core's existing nonblocking `epoll` reactor; an admitted direct `io_uring` path SHALL use the same ownership and completion contracts.
2. THE client SHALL NOT spawn a thread per request, dial, protocol race, or socket; network progress SHALL be advanced by readiness/completion and the core-local timer wheel.
3. THE connection pool SHALL be keyed by the complete origin identity including proxy and TLS profile; a connection SHALL NOT be reused across origin keys.
4. WHEN multiple eligible connections exist for an origin, THE pool SHALL select the connection with the least outstanding work.
5. WHEN no idle connection exists, THE pool SHALL open a connection only within per-origin and global `max_connections` limits.
6. WHEN a dial for an origin is already pending, THE pool SHALL join eligible requests to that bounded `PendingDial` rather than start duplicate cold dials.
7. WHEN pool capacity or the bounded waiter queue is exhausted, THE client SHALL return typed `PoolBusy` before unbounded growth.
8. THE worker SHALL acquire and release `ClientReqSlot` and `ClientRespSlot` through explicit `Acquire`/`Release` lifecycle operations on the same core.
9. THE client SHALL expose per-origin and per-core pool occupancy, created/reused/closed/error counts, pending dials, queue depth, and refusal counters without request-path locks or heap allocation.
10. WHILE a pooled connection is idle, THE worker reactor SHALL monitor it for peer half-close and errors (`EPOLLIN | EPOLLRDHUP | EPOLLHUP | EPOLLERR`), evict connections exceeding jittered `max_connection_lifetime_ms`, and verify zero unread bytes/EOF readiness immediately before reuse so stale upstream `FIN`s (`SW402`) or unsolicited bytes never receive a new request.

### CLI-03 — HTTP/1.1 Lifecycle and Pipelining

1. THE client SHALL parse HTTP/1.1 incrementally and SHALL never pool a connection with incomplete, ambiguous, or failed framing.
2. THE client SHALL make response body disposition explicit: `consume()` completes normal body processing; `discard()` drains within configured byte/time budgets or retires the connection. An unread response SHALL NOT leave a reusable keep-alive connection.
3. FOR `HEAD` requests and `204 No Content` or `304 Not Modified` responses, THE parser SHALL treat the response message body as zero bytes regardless of `Content-Length` headers; an unsolicited `101 Switching Protocols` response SHALL fail closed as a protocol violation and destroy the connection.
4. THE client SHALL bound interim `1xx` responses to `max_informational_responses` (default `4`) and charge their cumulative bytes against `max_response_header_bytes` and the total deadline.
5. WHERE pipelining is enabled, THE client SHALL require explicit origin trust attestation and SHALL default `enable_pipelining = false`.
6. WHERE pipelining is enabled, THE client SHALL use a bounded FIFO in-flight queue with `max_inflight = 5` by default; informational responses SHALL NOT advance the queue, cancelled sent requests SHALL retain their slot until final response drain or connection close, and upgrades SHALL NOT be pipelined.
7. THE client SHALL NOT pipeline after a non-idempotent request until its final status is received, after re-establishing a failed pipelined connection, or after a connection-close signal.
8. ON response-order desynchronization, THE client SHALL destroy and re-key the connection, fail already-sent requests as uncertain, and retry not-yet-written requests only when replay-safe and within policy.
9. THE client SHALL support `flush_mode: immediate | loop_tick`, default `immediate`, and SHALL coalesce consecutive staged writes per connection at the selected flush point.
10. THE client SHALL export `sweet_client_writes_total` and `sweet_client_flushes_total`; their ratio SHALL describe write coalescing and SHALL use bounded labels.

### CLI-04 — HTTP/2 and HTTP/3

1. WHEN TLS, ALPN, and H2 are admitted, THE client SHALL offer ALPN in the order `["h2", "http/1.1"]` and route exclusively through the negotiated protocol handler.
2. WHEN H2 is admitted, THE multiplexer SHALL respect peer `SETTINGS_MAX_CONCURRENT_STREAMS` and maintain bounded per-stream and per-connection flow-control state; initial receive-window configuration SHALL be explicit and have a design default of at least 4 MiB where the peer and memory ledger permit.
3. WHEN an H2 `PUSH_PROMISE` arrives, THE client SHALL send `RST_STREAM(REFUSED_STREAM)`, increment a push-rejection metric, and never surface the pushed response.
4. On GOAWAY stop new streams and apply CLI-08 on another connection. H2 IDs above the final last-stream ID are known unprocessed. In H3 this includes the first rejected ID.
5. WHEN H3 and H2 fallback are both admitted and a valid `Alt-Svc` entry exists, THE dial coordinator SHALL race eligible QUIC/H3 and TCP/H2 candidates as nonblocking states inside the worker reactor; it SHALL spawn zero threads.
6. WHEN one secure candidate wins, THE client SHALL immediately pool the winner and cancel/retire every loser; no losing candidate may become visible to waiters or continue application writes after winner commitment.
7. THE client SHALL cache `Alt-Svc` entries with bounded origin scope and expiry; stale, malformed, or incompatible entries SHALL be ignored without altering the origin identity.
8. THE client SHALL adapt H2 flow-control windows to measured bandwidth-delay product only within configured bounds of 4 MiB through 16 MiB; observations and selected values SHALL be visible to diagnostics.
9. IF a required H2/H3/TLS/QUIC primitive lacks a stable admitted Mojo implementation or required evidence, THE client SHALL return `SW302` before use; it SHALL NOT silently downgrade, substitute a foreign library, or advertise the capability.
10. WHERE TLS 0-RTT is implemented and explicitly enabled, THE client SHALL permit early data only for operations whose frozen effect contract is replay-safe and whose method/body semantics allow replay; ambiguous or side-effecting operations SHALL use a full handshake without early data.

### CLI-05 — Streaming, Body Bounds, and Compression

1. THE client SHALL provide bounded pull-based streaming for request and response bodies with backpressure; it SHALL process received chunks incrementally and SHALL NOT buffer an unbounded complete body.
2. WHEN streaming an H1 request, THE client SHALL use correct chunked framing if no fixed content length is known; it SHALL not emit both conflicting length and transfer-encoding framing.
3. WHEN a response or request stream terminates by EOF, consumer drop, peer reset, timeout, cancellation, or shutdown, THE client SHALL invoke one idempotent finalizer exactly once.
4. THE client SHALL enforce finite `max_response_body_bytes` and `max_decompressed_bytes` limits before each growth or delivery; defaults SHALL be 16 MiB and configurable only within an explicitly finite memory budget.
5. THE client SHALL cap `Content-Encoding` nesting at `max_encoding_layers = 5`; a deeper or unsupported encoding chain SHALL fail before unbounded decode work.
6. THE client SHALL keep `Content-Encoding` parsers and output storage within the operation's memory ledger; it SHALL stop decompression as soon as the decoded-byte cap would be crossed.
7. WHEN a consumer abandons a response, THE client SHALL `discard()` within a bounded drain policy; if the body cannot be safely drained, it SHALL reset the multiplexed stream or retire the H1 connection.
8. Compression algorithms and TLS remain capability-gated Mojo implementations; availability in the host OS does not grant permission to load or call a foreign codec.

### CLI-06 — Absolute Deadlines and DNS

1. THE client SHALL support per-client and per-request `dns`, `pool_acquire`, `connect`, `tls_handshake`, `response_header`, `read_stall`, and `total` timeout settings.
2. WHEN a request starts, THE client SHALL derive one absolute monotonic deadline bounded by the parent operation deadline; every DNS, pool, connect, handshake, redirect, retry, header, and body stage SHALL use the earlier of its local deadline and that absolute deadline.
3. THE `total` timeout SHALL cover all redirects and the complete response-body disposition, not only receipt of response headers.
4. WHEN an acquisition waiter times out or is cancelled, THE client SHALL unlink it without closing an otherwise usable connection; a shared dial SHALL be cancelled only after its final waiter leaves.
5. WHEN an H1 exchange cannot be drained safely within deadline, THE client SHALL retire that connection; for H2/H3, it SHALL reset only the affected stream unless the transport itself failed.
6. THE V1 resolver SHALL be implemented entirely in Mojo over nonblocking UDP with TCP retry on truncation; it SHALL verify transaction ID, endpoint tuple, and question correlation before accepting a reply.
7. THE resolver SHALL support bounded A/AAAA answers and CNAME traversal, return the full ordered address list, and apply RFC 8305 Happy Eyeballs delays: 50 ms resolution delay, 250 ms default connection-attempt delay, no subsequent attempt within 10 ms, 100 ms minimum, and 2 s maximum.
8. THE resolver SHALL cache positive answers by TTL and eligible NXDOMAIN/NODATA only; negative TTL SHALL be the minimum of SOA TTL, SOA MINIMUM, and five minutes, and SHALL NOT be cached without usable SOA data or with TTL zero.
9. THE resolver SHALL NOT cache timeout, cancellation, malformed response, or transient server failure as a negative answer; optional stale-while-revalidate SHALL be positive-answer-only, bounded, and single-flight per key.
10. THE resolver SHALL use explicit resolver configuration and a documented hosts/configuration subset; it SHALL exclude NSS modules, blocking resolver fallbacks, c-ares, and other foreign runtime dependencies.

### CLI-07 — Redirects, Cookies, Proxy, and Cache

1. WHEN redirect following is enabled, THE client SHALL resolve `Location` under RFC 3986, enforce a finite redirect count, validate the target against the operation's `EgressPolicy`, and include every hop within the original total deadline and retry budget.
2. BY DEFAULT, THE client SHALL reject `https://` to `http://` scheme-downgrade redirects (`SW320`) unless the operation explicitly enables `allow_https_to_http_redirect`.
3. WHEN a redirect changes origin, THE client SHALL strip `Authorization`, `Cookie`, and `Proxy-Authorization` before dispatching the next hop; credentials SHALL not be reintroduced unless an explicit destination-scoped policy permits them.
4. WHEN an explicit HTTP proxy is configured, THE client SHALL emit `Proxy-Authorization` only to the configured proxy (on forward-proxy requests or the outer `CONNECT authority-form` request) and SHALL NEVER emit `Proxy-Authorization` to a direct origin or inside an established `CONNECT` tunnel; `Proxy-Authenticate` challenges from origin servers SHALL be ignored.
5. WHEN establishing an HTTPS tunnel via HTTP/1.1 `CONNECT`, THE client SHALL reject any `2xx` `CONNECT` response carrying `Content-Length`, `Transfer-Encoding`, or extra bytes buffered past the response header terminator before TLS `ClientHello` as proxy response smuggling (`SW324`), and SHALL NEVER enter TLS or pool the socket on a non-`2xx` `CONNECT` status.
6. THE cookie jar SHALL implement RFC 6265 domain, path, expiry, secure, and host-only scoping; cookies SHALL be isolated by configured jar and SHALL not cross origin boundaries by accidental pool reuse.
7. WHERE the optional cache interceptor is enabled, THE client SHALL implement the bounded RFC 9111 freshness, validation, and invalidation contract; cache capacity, entry count, and body bytes SHALL be finite and accounted in `INV-M8`.
8. THE cache SHALL be opt-in, refuse unsafe responses by default and expose hit, miss, revalidation, eviction and refusal counters. For protected data apply AUTH-19 and TEN-04 on every release. When the client cannot establish current authorization, bypass storage and reuse. Never share an in-flight response across distinct authorization scopes.

### CLI-08 — Retry, Resilience, and SingleFlight

1. THE client SHALL use an explicit clock and random source for deterministic timeout and retry verification.
2. WHEN retry is enabled, THE client SHALL use full jitter: `random(0, min(max_delay, base_delay * 2^attempt))`; WHEN a retryable `429` or `503` includes a valid `Retry-After` header, THE client SHALL respect it if `now + retry_after < abs_deadline` and otherwise fail immediately without sleeping or retrying early.
3. THE client SHALL enforce the [RES-06](../sweet-resilience/requirements.md) per-origin retry budget. Its 20% default ratio has a low-volume floor of one per core per window. This may exceed 20% at low volume. Include every core’s floor in the RES-13 fleet allocation and charge the next attempt to its destination origin. No local allowance overrides an exhausted fleet allocation.
4. THE client MAY retry idempotent methods only when policy, active waiter, replayable body, remaining absolute deadline, and failure phase permit; by default it SHALL NOT replay after response bytes have been delivered.
5. THE client MAY retry POST/PATCH only when a caller-supplied `Idempotency-Key` is covered by a declared server deduplication contract; otherwise it SHALL refuse the retry. Reuse the original scoped key and identical request fingerprint. Allow reconnection or failover only within the same enforcing ledger and retention window. Treat `InProgress` as pending, respect the wait budget, and never generate a fresh key to bypass a conflict. Stop automatic replay on mismatch, loss of coverage or `Indeterminate`.
6. THE client SHALL provide per-origin bulkhead limits, circuit-breaker state, and optional core-local `SingleFlight` coalescing as explicit named policies with bounded state and standing metrics; `AppPlan.freeze()` SHALL reject `SingleFlight` on streaming operations or operations accepting per-caller `Authorization`/`Cookie` inputs, and active `SingleFlight` exchanges SHALL be pool-owned with uniform waiter detachment rather than leader ownership handoff.
7. WHERE `Hedge(delay_ms)` is configured, THE client SHALL permit it only when the frozen `CanonicalOpIR` declares `replay_safe = True`; the second attempt SHALL use a distinct eligible connection, and the loser SHALL be cancelled and finalized once.
8. THE circuit breaker SHALL trip per core and distribute state through bounded SPSC messages; it SHALL not add cross-core locks to the request path.
9. WHEN a request is abandoned or its deadline expires, THE client SHALL stop scheduling retries and hedges and SHALL settle or generation-reject late completions.
10. Incomplete streams without proof of non-processing are uncertain. Return a typed uncertain outcome unless the frozen operation is explicitly `replay_safe` and all retry guards pass. A deduplication key alone cannot authorize uncertain replay. Never repeat a completed response. Even proven non-processing requires a replayable body, policy authorization, no delivered response bytes, a live waiter, budget and remaining original deadline.

### CLI-08A — Request and Response Interceptors

1. THE client SHALL allow a frozen, ordered chain of request and response interceptors with request-scoped metadata.
2. THE request interceptor chain SHALL execute in registration order before wire submission and SHALL NOT mutate the typed request body through an untyped side channel.
3. THE response interceptor chain SHALL execute in registration order after validated response headers/body are available, respecting the declared body-consumption mode.
4. WHEN an interceptor returns a typed failure, THE client SHALL stop the remaining chain, finalize or discard any response body already acquired, and return the failure without leaking a slot or connection lease.
5. THE interceptor registry SHALL be finalized before runtime serving; interception SHALL not introduce request-time reflection, string-keyed resolution, or unbounded allocations.

### CLI-09 — Synchronous and Asynchronous Interfaces

1. THE client SHALL provide a nonblocking submission interface returning a bounded completion ticket or immediate typed refusal.
2. WHEN invoked from a reactor worker, an asynchronous outbound wait SHALL compact surviving owned state into a 256-byte `PendingSlot` before parking and reset the `RequestArena` before the wait.
3. WHEN a synchronous caller is outside the reactor, THE client SHALL submit through a bounded SPSC inbox to the caller's owning shard and park that caller on a futex completion slot until completion or deadline.
4. THE synchronous interface SHALL NOT block a reactor core; `block_in_place`-style in-core blocking is forbidden, and calling the synchronous interface from a reactor worker thread SHALL fail immediately in O(1) (`SW310` / `SyncCallOnReactorCore`) before touching any futex.
5. Sync and async callers SHALL share the same per-core-sharded pools and obey identical origin, deadline, body, and cleanup contracts; no pool pointer crosses cores.

### CLI-10 — Protocol, Security, and Error Semantics

1. THE client SHALL enforce finite `max_response_header_bytes` (default `16 KiB`) and `max_response_headers` (default `128`) and SHALL reject malformed or ambiguous request/response framing before unbounded allocation: duplicate, signed, or non-digit `Content-Length`; conflicting `Content-Length` and `Transfer-Encoding`; non-final or duplicate `chunked` `Transfer-Encoding`; oversized chunk extensions; bare `LF` line endings; `obs-fold` line folding; whitespace between header field-name and `:`; NUL or disallowed CTL bytes in headers; and forbidden framing, routing, authentication, or cache-control fields in trailers (`Content-Length`, `Transfer-Encoding`, `Host`, `Set-Cookie`, `Authorization`, `Cache-Control`, `Vary`) SHALL fail closed (`SW316`).
2. THE client SHALL reject invalid outbound header names/values, non-canonical/octal/hex IP literals, IPv6 zone identifiers, and CR/LF injection before wire emission.
3. BY DEFAULT (`EgressPolicy::PublicOnly`), THE client SHALL canonicalize IPv4-mapped (`::ffff:0:0/96`), IPv4-compatible, NAT64 (`64:ff9b::/96`), 6to4 (`2002::/16`), and Teredo (`2001:0000::/32`) IPv6 addresses to IPv4 and validate the exact binary peer IP immediately before every `connect()` or QUIC dial (covering initial dials, DNS responses, redirects, and `Alt-Svc`), rejecting unspecified (`0.0.0.0/8`, `::/128`), loopback (`127.0.0.0/8`, `::1/128`), RFC 1918 private (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), CGNAT (`100.64.0.0/10`), link-local and cloud metadata (`169.254.0.0/16`, `fe80::/10`, `fd00:ec2::254/128`), unique-local (`fc00::/7`), and multicast/reserved (`224.0.0.0/4`, `240.0.0.0/4`, `ff00::/8`) ranges with `EgressBlocked` (`SW323`) unless explicitly permitted by the operation's frozen `AllowInternal` CIDR list.
4. THE client SHALL validate certificates, peer identity (including original-origin SAN verification for `Alt-Svc`), and TLS policy when HTTPS is enabled; missing TLS capability SHALL be reported as `SW302`, never replaced by cleartext or an external implementation.
5. THE client SHALL apply bounded `Cookie`, `Authorization`, proxy, redirect, DNS, decompression, and cache state; secrets and body bytes SHALL not appear in ordinary diagnostics.
6. THE client SHALL integrate `SW401` (ephemeral-port exhaustion), `SW402` (zombie idle connection), and `SW406` (unsafe replay even when a key is present) with bounded evidence; `SW403` may report H2 flow-control starvation where H2 is admitted.
7. WHEN an unsupported configured feature is selected, THE client SHALL return `SW302` with feature, target, configuration path or operation ID, and the relevant capability hold.
8. THE client SHALL distinguish `Fail(E)` from cancellation/defect `Abort`; retries or interceptors SHALL not swallow `Abort`.

### CLI-11 — Performance, Verification, and Memory

1. THE warm pooled typed request path SHALL target zero general-heap allocations and zero per-request `String`/`Dict` header churn; any remaining pool-block acquisition SHALL be counted separately and charged to its owner.
2. THE `ClientEndpointSpec` steady-state path SHALL target one bounded template copy plus dynamic patching into the TX slab; response hydration SHALL target direct typed decode from receive slabs without an intermediate DOM.
3. THE benchmark suite SHALL compare against reqwest, Go `net/http`, fasthttp, Undici, and an interpreted client such as Python `httpx` only under matched semantics, same host, same upstream, same payloads, and full response-consumption semantics.
4. THE aspirational CPU-cost targets are 10x–100x over interpreted clients and 4x–10x over Go `net/http` for the stated warm, typed, pooled workload `[design]`; these are hypotheses, not general network-latency guarantees. A benchmark that does not achieve them SHALL report the measured result and block any claim of attainment.
5. THE benchmark plan SHALL include connection reuse, cold DNS/dial, H1, H2/H3 when admitted, typed decode, streaming/backpressure, retry, concurrency, and mixed realistic workloads; a hello-world or isolated pure microbenchmark SHALL NOT decide adoption.
6. THE verification method SHALL use at least 100,000 timed operations per point or a calibrated-peak open-loop run, report p50 through p99.999 and standard deviation, exact allocation counts and peak RSS, isolate one variable, and reject results above 3% stdev.
7. THE HTTP client verification obligations SHALL cover lifecycle, concurrency, properties, real-server integration, TLS validation when admitted, redirect behavior, compression when admitted, and memory profiling as carried from historical Requirements 16, 18, 19, 21, 23, and 25.
8. THE memory design SHALL enforce `INV-M1..INV-M8`, including bounded pools and queues, same-core allocation/free, view epochs, SQE buffer liveness, exactly-once cleanup, and a derivable peak RSS budget.

### CLI-12 — Observability and Agentic Experience

1. THE client SHALL use core-local counters and subscriber-gated diagnostics; when no diagnostics subscriber is attached, detailed diagnostic work SHALL be absent from the hot path.
2. THE client SHALL publish bounded metrics for pool state, dial join/coalescing, writes/flushes, retries, hedges, cache, body-limit failures, push rejection, protocol races, and capability refusal.
3. THE client wide event SHALL include operation ID, origin ID, protocol, phase timings, attempt count, bytes, outcome class, and deadline result, but SHALL exclude authorization values, cookies, request/response bodies, and unbounded labels.
4. THE offline AX projection SHALL expose operation effects, replay safety, requirements, required capabilities, limits, timeout ladder, cache/retry/hedge policy, error mapping, and verification obligations from `CanonicalOpIR`.
5. THE client SHALL provide a declared `sweet verify --plan <selector>` verification selector for each public surface change; selected checks, completed checks, and proved properties SHALL be distinguished.
6. FOR each public interface change, THE package SHALL record the Principle XIV evaluation plan for correctness, harmful edits, command/file counts, diagnosis and verification time, context consumed, retries, and cost.

## 5. Cross-Requirement Invariants

- **CLI-I1 — Origin isolation:** Every pooled connection and cache/Alt-Svc entry is scoped to the complete registered origin identity.
- **CLI-I2 — Body terminality:** Every response body has one terminal disposition; no incomplete H1 response is pooled.
- **CLI-I3 — Deadline monotonicity:** Every nested phase and retry uses a deadline no later than its parent absolute deadline.
- **CLI-I4 — Replay proof:** Retry and hedge require replayable input, an active waiter, budget, time and the corresponding [RES-05 gate](../sweet-resilience/requirements.md). Apply the additional POST/PATCH key requirement above.
- **CLI-I5 — Capability honesty:** Held or unsupported features fail explicitly before use; no silent downgrade or foreign fallback.
- **CLI-I6 — Boundedness:** Every queue, body, cache, stream table, retry state, decompression stage, and dial candidate has a hard configured bound.
- **CLI-I7 — Single completion:** Success, error, timeout, cancellation, peer reset, and shutdown converge on one exactly-once resource cleanup path.
- **CLI-I8 — No view escape:** No view into a request arena or receive slab outlives its epoch; cross-core work transfers owned data or copies bytes.
- **CLI-I9 — Connect-time egress confinement:** Every dial validates its canonicalized binary peer IP against the operation's frozen `EgressPolicy` immediately before `connect()` and pins that socket tuple, eliminating DNS-rebinding TOCTOU, redirect/`Alt-Svc` SSRF, and IPv4-mapped IPv6 bypasses.
- **CLI-I10 — Credential and tunnel isolation:** `Authorization` and `Cookie` never cross origins or `SingleFlight` callers; `Proxy-Authorization` never enters a `CONNECT` tunnel or direct origin connection.

## 6. Non-Goals

- A foreign runtime, libcurl, c-ares, OpenSSL, rustls, or other non-Mojo protocol implementation shipped or loaded by Sweet.
- Unbounded retries, connection queues, DNS caches, cookie jars, response bodies, decompression, or HTTP caches.
- Default-on HTTP/1.1 pipelining, server push consumption, or transparent security downgrade.
- Retrying or hedging operations whose replay safety cannot be established from the frozen operation contract.
- A general-purpose browser Fetch implementation or automatic proxy/environment behavior not declared in the frozen configuration.
- Claiming the aspirational speedup targets as measured, portable, or inclusive of upstream/network time without matching evidence.
- TLA+/Lean proofs or any formal proof artifact in this package.

## 7. Evidence & Traceability

| Evidence | Design use | Trace |
|---|---|---|
| [Sweet Constitution](../../../sweet/.specify/memory/constitution.md), Principles I–IX and XIV | Verified vocabulary, S1, memory law, variance gate, N1, explicit knobs, evidence, AX | CLI-01..12; design §§4–10 |
| [Historical HTTP client requirements](../http-client-and-logger-enhancement/requirements.md), Req 1–9, 16, 18, 19, 21, 23, 25 | Ratified pool, pipeline, H2, streaming, timeout, DNS, retry, interface, benchmark, lifecycle, concurrency, property, integration, and memory obligations | CLI-02..11 |
| [N1 native migration](../sweet-api-framework/native-migration.md) | Pure-Mojo DNS/reactor, nonblocking I/O, explicit unsupported capabilities, no foreign runtime dependency | CLI-04, CLI-06, CLI-10; design §9 |
| [Canonical Operation IR](../sweet-api-framework/operation-ir.md), §§3.3–3.4.1, 4, 6–9 | Typed operation metadata, effects, replay safety, budgets, S1 hold, `SW302` | CLI-01, CLI-08, CLI-12 |
| [Request Lifecycle Performance](../sweet-api-framework/request-lifecycle-perf.md), §§2–5 | TimerWheel, 128-byte headroom TX, detached `PendingSlot`, coalescing, measurement discipline | CLI-02, CLI-06, CLI-09, CLI-11 |
| [Sweet Memory](../sweet-memory/design.md), §§3–6 | `INV-M1..M8`, pool/slot ownership, no request arena across waits, budgeted buffers | CLI-02, CLI-05, CLI-09, CLI-11 |
| Undici [`Dispatcher` interface](https://undici.nodejs.org/#/docs/api/Dispatcher), [Diagnostics Channel](https://undici.nodejs.org/#/docs/api/DiagnosticsChannel), [Cache](https://undici.nodejs.org/#/docs/api/CacheStorage) | Flat dispatch state machine, explicit body lifecycle, subscriber-gated diagnostics, optional cache | CLI-03, CLI-07, design §§3, 5 |
| [fasthttp client API](https://pkg.go.dev/github.com/valyala/fasthttp) | Fixed request/response acquisition lifecycle and bounded body handling as a design reference | CLI-02, CLI-05; no transfer of Go allocation claims to Sweet |
| [libcurl multi interface](https://curl.se/libcurl/c/libcurl-multi.html), [RFC 9113](https://www.rfc-editor.org/rfc/rfc9113.html), [RFC 9114](https://www.rfc-editor.org/rfc/rfc9114.html) | Reactor multiplexing and H2/H3 protocol contracts | CLI-04 |
| [RFC 8305](https://www.rfc-editor.org/rfc/rfc8305.html), [RFC 3986](https://www.rfc-editor.org/rfc/rfc3986.html), [RFC 6265](https://www.rfc-editor.org/rfc/rfc6265.html), [RFC 9111](https://www.rfc-editor.org/rfc/rfc9111.html) | Address racing, redirects, cookies, and HTTP caching semantics | CLI-06, CLI-07 |
| [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html), [RFC 9112](https://www.rfc-editor.org/rfc/rfc9112.html), [RFC 2308](https://www.rfc-editor.org/rfc/rfc2308.html), [RFC 5452](https://www.rfc-editor.org/rfc/rfc5452.html), [RFC 4291](https://www.rfc-editor.org/rfc/rfc4291.html), [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890.html) | HTTP semantics/proxy `CONNECT`/strict framing, DNS negative caching/correlation, IPv4-mapped IPv6 canonicalization, and special-purpose CIDR egress blocking | CLI-03, CLI-06, CLI-07, CLI-08, CLI-10 |

No performance result is asserted by this specification. Any later `[measured]` claim must identify commit, toolchain, hardware, workload, protocol semantics, run count, variance, tail percentiles, allocations, and memory.

## Architectural review

### Response disposition (CLI-02, CLI-03, CLI-04, CLI-05)

- **Identity** — A sent H1 exchange keeps its FIFO position through informational responses. A multiplexed exchange keeps its connection and stream ID.
- **Authority** — Abandonment stops consumer delivery. The pool checks framing and drain limits before permitting reuse.
- **Ownership** — The caller holds the body handle. Discard returns cleanup responsibility to the owning reactor.
- **Lifetime** — Keep a cancelled H1 position until final drain or close. Reset an abandoned H2/H3 stream independently. Release buffers only after outstanding reads and writes retire.
- **Evidence (hypothetical)** — Cancel the FIFO head after a 103 response and the next caller receives the cancelled request's 200 body.

### Shared calls and attempts (CLI-06, CLI-08, CLI-I10)

- **Identity** — A coalesced exchange survives its first waiter's departure. Each waiter and each competing attempt has a separate terminal outcome.
- **Authority** — Exclude streaming and per-caller credentials at freeze. Recheck deadline, cancellation, replay permission and budget before launching another attempt. Deliver only to attached waiters.
- **Ownership** — The pool owns the exchange and detaches each waiter independently. Winning an attempt transfers result delivery while the pool cleans up losers.
- **Lifetime** — A winner ends competition. Drain or reset losers and settle waiter references before reclaiming shared storage. Reject stale completions against the slot generation.
- **Evidence (hypothetical)** — The first waiter times out while a second remains eligible and the pool cancels the second caller's response.
