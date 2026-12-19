# Design: Sweet HTTP Client

[Architectural review](requirements.md#architectural-review)

**Status:** Normative architecture target; implementation is held by S1 and N1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`; every required API is independently subject to Constitution Principle I stable-marker admission.
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md), [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md), [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Request Lifecycle Performance](../sweet-api-framework/request-lifecycle-perf.md), [Sweet Memory](../sweet-memory/design.md), [N1 native migration](../sweet-api-framework/native-migration.md), and [requirements](requirements.md).

## 1. Overview

Sweet HTTP Client is a deep outbound-transport module. Its narrow caller interface accepts frozen typed endpoint metadata and owned input, then returns a typed result or an explicitly owned pull stream. Behind that seam it coordinates request slots, reactor I/O, DNS, connection pools, protocol state machines, retries, redirects, body disposal, decompression, and telemetry.

The design combines:

1. **Undici's flat `dispatch` lifecycle** as a state-machine reference, retaining a callback/slot core rather than Promise/Web-Streams machinery.
2. **fasthttp's explicit request/response slot lifecycle** as a pooling reference, retaining `Acquire`/`Release` ownership but not unsafe aliasing across epochs.
3. **libcurl multi, Hyper/Reqwest, and Flare's sans-I/O protocol work** as reactor and protocol references, with all runtime networking implemented in Mojo and scheduled by Sweet's existing worker reactor.
4. **Platformatic write coalescing and least-outstanding scheduling** as explicit, measured policies with bounded queues and standing metrics.
5. **Sweet-native static lowering** from `CanonicalOpIR`, per-core `sweet-memory` pools, absolute deadlines, detached arenas, and effect-derived resilience.

These are architectural adaptations, not code imports or runtime dependencies. Flare remains a design-study reference under the ratified DR-02 decision; N1 supersedes all prior foreign dependency choices. Product decisions are owned by Sweet's requirements and invariants, not upstream library defaults.

## 2. Architecture at a Glance

```text
CanonicalOpIR
     |
     +-- AppPlan.freeze()
            |-- validate endpoint, effects, capabilities, budgets
            |-- intern origin -> OriginId: UInt16
            |-- emit ClientEndpointSpec + immutable wire templates
            |-- derive AX / diagnostics / verification projections
                         |
Worker core             v
  Caller -> Client Interface -> ClientReqSlot -> OriginPool[OriginId]
                                      |               |-- least-outstanding selection
                                      |               |-- bounded PendingDial join
                                      |               |-- H1/H2/H3 protocol slots
                                      |               |-- retry/bulkhead/circuit/single-flight
                                      v
                              owning epoll / optional admitted io_uring reactor
                                      |
                         DNS -> nonblocking dial -> negotiated protocol
                                      |
                    receive slab -> sans-I/O parser -> typed hydration / BodyLease
                                      |
                    consume / discard / reset -> release slots -> pool or retire
```

The reactor owns progress. No HTTP request, DNS query, timer, or H3/H2 candidate starts an operating-system thread. Tier-0 is nonblocking epoll and scalar Mojo protocol parsing; Tier-1 options such as io_uring, SIMD, H2, H3, compression, and TLS are enabled only after their own S1, N1, correctness, security, and end-to-end performance gates.

## 3. Modules and Interfaces

### 3.1 Frozen Endpoint Interface

`ClientEndpointSpec` is a compact immutable descriptor lowered from an outbound `CanonicalOpIR` operation. It contains:

| Field group | Frozen data | Runtime use |
|---|---|---|
| Identity | Stable `op_id`, descriptor version, origin registration reference | Diagnostics, AX, capability checks |
| Request | Method, normalized path prefix, typed input layout, constant header set | Select template and patch declared dynamic values |
| Response | Typed decoder descriptor or stream mode, success/error mapping | Direct receive-slab hydration and typed failure |
| Effects | `replay_safe`, idempotency contract, retry, hedge, single-flight eligibility | Decide if another attempt is legal |
| Limits | Absolute/relative deadline defaults, request/response header and body byte caps, stream/decompression limits | Pre-admission and incremental bound checks |
| Security & Capabilities | `EgressPolicy` (`PublicOnly` default \| `AllowInternal`), scheme-downgrade policy, DNS, proxy, TLS, H1/H2/H3, compression, cache requirements | Connect-time CIDR confinement, freeze-time diagnostics, and `SW302` |

Static method, path, `Host`, `Accept`, `User-Agent`, and other constant headers are emitted once into process-static immutable templates. On a warm request, the client copies the selected template into a TX slab with 128 bytes of headroom and patches only validated dynamic fields. Dynamic values are never concatenated into a per-request header string.

Templates are created only after validating header-name syntax, header-value control bytes, path normalization, body framing, and the endpoint's finite budgets. The dynamic patcher is bounded by the descriptor's precomputed maximum lengths; overflow is a typed error before bytes are submitted.

### 3.2 Origin Registry and Pool Interface

At registration, the client canonicalizes `(scheme, host, port, proxy, tls_profile)` and assigns a unique `OriginId: UInt16`. `origin_pools[origin_id]` is the request-time lookup. The canonicalization and registry mutation occur outside the request hot path. Registry exhaustion is explicit; IDs are never silently reused while a pool or connection can still reference them.

Each worker has a core-private pool array and finite global/per-origin connection ceilings (`max_connections_per_origin_per_core <= 64` so connection state maps 1:1 onto single-word `UInt64` bitmasks with zero multi-word loops or shift UB). Each origin pool includes:

- Fixed connection records and protocol-specific state, with a 48-bit generation (`GenerationalHandle`) on reusable slots and jittered `max_connection_lifetime_ms` (`±10%`) to prevent synchronized load-balancer expiry storms.
- `idle_bitmask: UInt64` (0 active streams) and `available_bitmask: UInt64` (usable connections with remaining stream/pipeline capacity) in Cache Line 0, plus a bounded waiter ring.
- A bounded `PendingDial` entry; one eligible dial per origin/configuration key, owned by the pool rather than any individual caller.
- Per-connection outstanding work counters used for least-outstanding selection across `available_bitmask`.
- Passive reactor registration (`EPOLLIN | EPOLLRDHUP | EPOLLHUP | EPOLLERR`) on idle pooled sockets plus a pre-reuse unread-byte/EOF check so half-closed upstream `FIN`s (`SW402`) or unsolicited bytes evict the socket before any non-replay-safe write.
- Pool lifecycle and refusal counters.

Acquire checks `idle_bitmask` first (`cttz` fast path) and falls back to scanning set bits of `available_bitmask` for the least-outstanding multiplexed connection. A full pool returns `PoolBusy` or queues only within the configured bounded waiter count and deadline. Waiter cancellation removes only that waiter. A shared pending dial is cancelled only after its final waiter detaches.

### 3.3 Flat Dispatch and Body Ownership

The transport follows a flat, explicit dispatch state machine rather than a nested Promise or stream graph. A request progresses through bounded states such as `Queued`, `Resolving`, `Acquiring`, `Connecting`, `Negotiating`, `Writing`, `ReadingHeaders`, `ReadingBody`, `Draining`, `Complete`, and `Retiring`. Each transition is driven by a reactor readiness/completion event or the core-local `TimerWheel`.

The request/response slot lifecycle is explicit:

1. `Acquire` fixed request and response slot(s) from the owning core's `SlotPool`.
2. Bind their generation, origin, operation ID, and deadline.
3. Submit bytes and preserve any kernel-visible TX storage until its terminal completion, including an admitted zero-copy notification.
4. Deliver a typed result or a single-consumer `BodyLease`.
5. `Release` every slot exactly once after result consumption, body completion/disposal, or connection retirement.

`consume()` means the complete response body and framing have been processed. `discard()` drains only within a configured byte and time budget. If an H1 response cannot be drained, the connection is closed; if a multiplexed stream cannot be drained, that stream is reset without discarding unrelated streams. Neither path returns unread body bytes as a reusable connection. A stale completion is rejected by slot generation.

### 3.4 Connection Protocol Adapters

Protocol adapters are internal seams over the same pool, slot, deadline, and body contracts:

- **HTTP/1.1:** Strict RFC 9112 incremental scalar parser first: enforces `max_response_header_bytes` (`16 KiB` default), `max_response_headers` (`128` default), and `max_informational_responses` (`4` default, charged cumulatively); treats `HEAD`, `204`, and `304` responses as zero-body regardless of `Content-Length`; rejects unsolicited `101 Switching Protocols`, bare `LF`, `obs-fold`, field-name whitespace before `:`, NUL/CTL header bytes, duplicate/signed/non-digit `Content-Length`, non-final or duplicate `chunked` `Transfer-Encoding`, oversized chunk extensions, and forbidden framing/routing/auth/cache headers in trailers (`Content-Length`, `Transfer-Encoding`, `Host`, `Set-Cookie`, `Authorization`, `Cache-Control`, `Vary`). Optional pipelining is default-off, trusted-origin-only, FIFO, and bounded to five in-flight requests by default. Informational responses do not complete queue entries. A cancelled sent item remains until its final response drains or the connection is retired. Desynchronization destroys and re-keys the connection.
- **HTTP/1.1 Proxy `CONNECT` Tunnel:** Explicit forward/tunnel proxies are part of `OriginId`. `Proxy-Authorization` is emitted exclusively to the proxy on forward-proxy requests or the outer `CONNECT host:port HTTP/1.1` request—never inside an established tunnel or to a direct origin, and origin `Proxy-Authenticate` headers are ignored. On `CONNECT`, any non-`2xx` status fails without entering TLS or the origin pool; a `2xx` response containing `Content-Length`, `Transfer-Encoding`, or extra bytes buffered past `\r\n\r\n` prior to TLS `ClientHello` fails closed (`ProxyConnectFailed` / `SW324`) to prevent proxy response smuggling.
- **HTTP/2:** Multiplexed stream table and flow-control ledgers are bounded by peer and local settings. The initial receive window is configurable and targets at least 4 MiB where the per-core memory ledger allows. BDP adaptation is bounded to 4–16 MiB and exports the selected window. `PUSH_PROMISE` is refused with `RST_STREAM(REFUSED_STREAM)` and counted. On `GOAWAY`, IDs above `last_stream_id` establish non-processing. Apply CLI-08 including the uncertainty rule.
- **HTTP/3:** QUIC/H3 implementation is a Mojo capability held until S1/N1 and its protocol/security gates pass. `Alt-Svc` is bounded, origin-scoped, and expiry-checked. H3 stream and connection flow control and QPACK state have hard caps.
- **ALPN:** When TLS and H2 are admitted, offer `["h2", "http/1.1"]` and dispatch only by the negotiated result. Unsupported protocol requests return `SW302`; no ALPN result can silently select cleartext.

Every parser is sans-I/O and deterministic at its internal seam: input bytes, EOF, and current state produce consumed-byte count, next state, bounded outputs, or typed failure. Network readiness and syscalls remain outside the parser.

### 3.5 DNS and Happy Eyeballs

The DNS resolver is a pure-Mojo, nonblocking protocol module scheduled on the owning reactor. It issues bounded UDP queries, validates transaction ID, peer tuple and question, retries truncated responses over TCP, validates compression-pointer ranges and loops, and returns an ordered, bounded A/AAAA address list. It supports a documented explicit resolver configuration and hosts snapshot; no NSS plug-in or blocking lookup fallback is used.

Positive cache entries use response TTL. Negative NXDOMAIN/NODATA cache entries require usable SOA data and use `min(SOA TTL, SOA MINIMUM, 5 minutes)`; zero TTL and missing SOA are not cached. Transport errors, cancellation, timeouts, malformed replies, and transient server failures are not negative answers. Optional stale-while-revalidate is positive-only, finite-window, bounded, and single-flight per key.

Address attempts follow the ratified RFC 8305 timing contract: 50 ms resolution delay, 250 ms default connection-attempt delay, minimum 100 ms between subsequent attempts, never less than 10 ms, and a 2 s maximum. All timers use the same absolute deadline. An address candidate and resolver request are cancelled on deadline or after a winner is committed.

### 3.6 H3/H2 Nonblocking Dial Coordination

One `PendingDial` coordinates DNS answers, address-family attempts, protocol candidates, and joined callers. The coordinator is an explicit core-local state machine; it does not call `pthread_create`, `std.Thread.spawn`, or equivalent.

If H3 is available through a valid `Alt-Svc` and H2 fallback is enabled, the coordinator may schedule QUIC/H3 and TCP/H2 candidates according to an explicit `protocol_race_delay_ms` (default `50 ms`, range `10..500 ms`, `max_race_candidates <= 4` total across protocols and address families). Candidate creation and readiness are nonblocking. Each candidate has its own generation, socket, handshake state, bounded timer, and per-transport `loser_refs` decrement owner (TCP `close(fd)` + kernel CQE retirement vs. QUIC `CONNECTION_CLOSE` + UDP TX completion). A secure candidate is publishable only after protocol negotiation and peer validation (including original origin SAN verification) succeed.

The first acceptable candidate is installed in the pool keyed by the complete original origin, proxy and TLS profile with negotiated authority as an additional discriminator (never aliased onto a different origin's `OriginPool` when `Alt-Svc` shifts authority) before waiters are notified. Every loser is cancelled, its socket and buffers are retired after any kernel operation releases them (`loser_refs == 0`), and its generation is invalidated. If H3 wins, no H2 handshake or application request proceeds after winner commitment; an H2 handshake already in progress is cancelled immediately. The design does not claim that pre-win work is free. Failure of H3 may proceed to H2 only when H2 is an explicitly permitted secure fallback.

### 3.7 Streaming, Decompression, and Cache

Request and response bodies use pull/backpressure semantics. The consumer requests bounded chunks; the client reads only while downstream capacity and receive-budget remain available. No complete-body buffering is implicit. H1 unknown-length streaming uses chunked framing. Response headers and parsed lengths are validated before body allocation.

`max_response_body_bytes` and `max_decompressed_bytes` are finite, default to 16 MiB, and are charged before buffer growth. `max_encoding_layers` is fixed at five. Decoders are nested only to that depth; each output increment is checked before delivery. A zip bomb or malformed encoding causes a typed failure and immediate stream cancellation/disposal.

The optional RFC 9111 cache interceptor is disabled by default. When enabled, it has explicit limits for entries, metadata, and body bytes and applies freshness, validators, `Vary`, invalidation, and cacheability semantics. Cached bodies are owned bounded storage, never request-arena views. Cache state is included in the memory ledger and its metrics.

### 3.8 Redirects, Cookies, Proxy, and Egress Security

**Connect-Time Binary-IP Egress Gate (`validate_egress_ip`):** Rather than scattering brittle string-based SSRF checks across URL parsers and losing to `TTL=0` DNS-rebinding TOCTOU, every outbound TCP `connect()` and QUIC initial packet send passes its resolved binary socket address through one pure, branch-minimal gate:

1. Reject non-canonical/octal/hex IPv4 literals and IPv6 zone IDs (`%iface`) during host parsing.
2. Canonicalize IPv4-embedded IPv6 forms—IPv4-mapped (`::ffff:0:0/96`), IPv4-compatible, NAT64 (`64:ff9b::/96`), 6to4 (`2002::/16`), and Teredo (`2001:0000::/32`)—down to their 32-bit IPv4 target before policy evaluation.
3. Under the default `EgressPolicy::PublicOnly`, reject unspecified (`0.0.0.0/8`, `::/128`), loopback (`127.0.0.0/8`, `::1/128`), RFC 1918 private (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`), CGNAT (`100.64.0.0/10`), link-local and cloud metadata (`169.254.0.0/16`, `fe80::/10`, `fd00:ec2::254/128`), unique-local (`fc00::/7`), and multicast/reserved (`224.0.0.0/4`, `240.0.0.0/4`, `ff00::/8`) with `EgressBlocked` (`SW323`) unless explicitly matched by the operation's frozen `AllowInternal` CIDR table. Because the validated binary `sockaddr` is passed directly to `connect()`, DNS rebinding, redirect-to-IMDS, and `Alt-Svc`-to-loopback are defeated at one choke point. When a forward proxy is configured under `PublicOnly`, the client additionally rejects private/loopback/IMDS literal target hostnames before issuing `CONNECT`, requires an explicitly attested egress-filtering proxy declaration (`SW323` otherwise), and forbids QUIC/H3 races through HTTP/1.1 `CONNECT`.

Redirect resolution follows RFC 3986 and a finite hop limit. Redirects consume the original total deadline and forbid `https://` to `http://` scheme downgrades by default (`allow_https_to_http_redirect = false`). On cross-origin redirects, the client strips `Authorization`, `Cookie`, and `Proxy-Authorization` before the next request. Credential forwarding requires an explicit destination-scoped policy; URL user-info is not an implicit credential source.

Cookie storage follows RFC 6265 scoping and is attached to an explicit jar, not ambient process state. A cookie jar has finite entry/byte limits and cannot cause pool-key aliasing. TLS peer verification, hostname validation (including verifying the *original* origin host SAN on `Alt-Svc` connections), trust roots, and ALPN are a held pure-Mojo capability; the client never falls back to plain HTTP when HTTPS was requested.

All untrusted fields are length-checked before copying or decoding. Conflicting `Content-Length`/`Transfer-Encoding`, malformed framing, invalid header bytes, CR/LF injection, forbidden trailer fields, proxy `CONNECT` smuggling, invalid redirect targets, response-size overflow, and excessive encoding depth fail closed. Diagnostics carry bounded IDs and error classes, never raw credentials or body payloads.

## 4. Resilience and Cancellation

### 4.1 Effect-Derived Policies

Retry, timeout, bulkhead, circuit breaker, hedge, and single-flight are derived from outbound effects in `CanonicalOpIR`, not from a parallel effect map:

- **Deadline:** One absolute monotonic deadline begins before DNS and covers all redirects, attempts, headers, body reads, and drain/discard.
- **Retry:** Full jitter with injected `TestRandom`; use RES-06 with a 20% default ratio and a per-core floor of `1` per window, subordinate to the RES-13 fleet ceiling. Sequential retry requires [RES-05](../sweet-resilience/requirements.md), a replayable body, an active waiter, remaining budget and enough time for backoff plus a full next attempt. Valid `Retry-After` headers on `429`/`503` are honored when `now + retry_after < abs_deadline` and otherwise fail fast immediately without sleeping. POST/PATCH retries also require a caller key covered by a declared server deduplication contract.
- **Bulkhead:** Per-origin in-flight counters and finite pending slots reject overflow before queue growth.
- **Circuit breaker:** Per-core state avoids contention; state changes use bounded SPSC broadcast and expose transition metrics.
- **Hedge:** Opt-in `Hedge(delay_ms)`, requires `replay_safe = True`, distinct eligible connection, sufficient remaining deadline and budget. First valid completion wins; losing attempts are cancelled. Cancellation is not proof the upstream did not process a request.
- **SingleFlight:** Restricted at `AppPlan.freeze()` to core-local, non-streaming Unary `GET`/`HEAD` operations without per-caller `Authorization`/`Cookie` inputs (preventing cross-caller auth bleed and `INV-M3`/`INV-M5` violations), keyed by canonical frozen request bytes `(OriginId, method, path_query, canonical_headers_excl_trace_ids, body_hash)`. Like `PendingDial`, the in-flight exchange is owned by the `OriginPool` under **`effective_deadline = min(active_waiter_deadlines)`** (recomputed on waiter timeout/cancel and checked per waiter before delivery so a later caller never stretches an earlier waiter's parent deadline), and all callers attach as uniform waiters (`waiter_count == 0` cancels the exchange).
- **TLS 0-RTT:** If implemented, early data is opt-in and derived from the frozen effect contract. It is forbidden unless the operation and body are replay-safe; a 0-RTT rejection follows the same replay budget and deadline as any other retry. No transport-level heuristic may override `CanonicalOpIR`.

All resilience timers use the same `TimerWheel` and monotonic clock. No path may schedule a new attempt after the total deadline. Late completion is settled through generation checks and cannot double-release a slot.

### 4.2 Sync/Async Bridge

An in-worker asynchronous call cannot retain a 64 KiB `RequestArena` while waiting. Before parking, the request runner copies or transfers only surviving owned continuation data into a fixed 256-byte `PendingSlot`, resets the request arena through the registered owner, and resumes through a generation-checked completion.

An off-reactor synchronous caller first checks the thread-local reactor sentinel (`is_reactor_thread()`); calling the sync bridge from inside a reactor worker fails immediately in O(1) with `InvalidRequest(SyncCallOnReactorCore)` (`SW310`) rather than deadlocking the event loop. Legitimate external callers submit an owned request description through a bounded SPSC inbox to the target worker shard (`PoolBusy` on full ring) and park on a futex completion slot. The reactor never parks on that caller and never calls `block_in_place`. Completion copies/transfers an owned typed result back to the caller; no pointer into worker pools or request arenas crosses cores. The sync path uses the same per-core pool as async work.

## 5. Allocation & Zero-Copy Strategy

### 5.1 Hot Path

- Static endpoint templates, origin IDs, descriptor tables, and fixed configuration live in process-static read-only storage.
- `ClientReqSlot`, `ClientRespSlot`, connection records, DNS query state, timer nodes, pending dials, stream records, and completion tickets use fixed per-core `SlotPool` arrays.
- TX bytes are written into a bounded pool slab with 128-byte headroom. The template is copied once, dynamic fields are patched in place, and the protocol header is prepended in headroom where wire format permits.
- Receive bytes remain in worker-owned receive slabs. Scalar parsers return offsets and typed state. Typed hydration writes directly to the result storage; a DOM or intermediate response `String` is not constructed on the hot path.
- Zero-copy views are scoped to a receive-slab epoch. Any value retained after the buffer lease ends is copied into explicitly owned storage.
- Optional compression necessarily has bounded scratch/output storage; each layer is charged before growth. Cache insertion and cookies are explicit non-hot or bounded paths.

### 5.2 Allocation Targets

| Path | Target | Status |
|---|---:|---|
| Warm pooled typed request, response fits configured slabs | 0 general-heap allocations and 0 pool acquisitions/request `[design]` | To be measured |
| Request wire construction | One template `memcpy` plus bounded dynamic patch `[design]` | To be measured |
| Typed response decode | Direct receive-slab-to-struct hydration, no DOM `[design]` | To be validated against exact response corpus |
| Cold dial, DNS miss, retry, cache insertion, diagnostics subscriber active | Bounded fixed-slot/pool work; any allocation explicitly charged `[design]` | Per-path ledger required |
| Streaming | Memory bounded by receive window + consumer chunk budget + decoder scratch, independent of total body size `[design]` | Two-point growth verification required |

The fasthttp `0 B/op, 0 allocs/op` result is a reference implementation measurement, not a claim about Sweet. Sweet must establish its own allocation counts using the exact typed workload, allocator hooks, compiler pin, and completed-response semantics.

## 6. Memory Ownership & Lifetime Table

| Object | Owner / allocation tier | Lifetime and reclamation | Error, abort, timeout, or cancellation |
|---|---|---|---|
| Frozen `ClientEndpointSpec`, static templates, stable IDs | Process; immutable `.rodata` | Process image lifetime | Invalid digest or unsupported descriptor rejects use |
| Origin registry and pool index | Process registry; immutable after freeze where possible | Process or full plan replacement | Capacity exhaustion fails registration; no ID alias |
| Per-core pool, `SlotPool`, `TimerWheel`, metrics | Owning worker core; startup-reserved memory | Core teardown | Startup failure occurs before serving; release only on owner core |
| Connection record and protocol state | Owning worker core's connection `SlotPool` | Until close and all kernel/protocol references retire | Generation invalidated; buffers released only after final completion |
| `PendingDial` and candidate sockets | Owning worker core | Winner published or all waiters cancel/fail | Cancel candidates; retain in-flight buffers through kernel completion |
| `ClientReqSlot` / `ClientRespSlot` | Owning worker core's `SlotPool` | One operation; release exactly once | Common finalizer covers success, `Fail`, `Abort`, cancellation, timeout, peer reset |
| TX template copy and body slab | Owning worker TX pool/connection tier | Final send/CQE and optional `CQE_F_NOTIF` | Never return storage while kernel can reference it (`INV-M4`) |
| Receive slab | Worker receive pool or admitted ring | Last parser/body view and kernel lease end | Return once; generation and lease checks reject stale access |
| `BodyLease` / decoder state | Owning connection/stream slot | EOF, consume, discard, reset, deadline, or shutdown | Bounded drain; otherwise retire H1 connection or reset only stream |
| DNS query and cache entry | Owning resolver shard; fixed bounded cache | Query completion/cancel or TTL eviction | Late response rejected by query generation; transient error not negative-cached |
| `PendingSlot` continuation | Owning worker `SlotPool`, 256 B fixed slot | Completion, cancellation, timeout, drain | Request arena resets before park; stale wake rejected by generation |
| Cross-core completion payload | Receiver-owned inbox/result storage | Receiver consumes it | Copy or owned transfer only; no sender pointer |
| Optional cache entry / cookie jar state | Explicit configured owner and bounded storage | Eviction, expiry, jar/client teardown | Accounted in `INV-M8`; failure is explicit, never unlimited growth |
| Wide event / diagnostic slot | `sweet-observability` per-core ring | Flusher consumes copied bytes | Subscriber-gated; overflow counted; no arena pointer or secret value |

This table applies the established memory law:

- **INV-M1:** every arena, pool, ring, and slot has one owning core; allocation core equals free core.
- **INV-M2:** only the registered request runner resets its request arena.
- **INV-M3:** no pointer to core-owned memory crosses cores; transfer owned values or copy bytes.
- **INV-M4:** every in-flight kernel buffer outlives its terminal CQE and any zero-copy notification; request arenas are never SQE targets.
- **INV-M5:** `StringSpan` and `Span[UInt8]` views never outlive their source buffer epoch.
- **INV-M6:** every hot-path allocation is charged to a named bounded pool, arena, or static region.
- **INV-M7:** cleanup runs exactly once on success, error, cancellation, peer reset, and shutdown before reset.
- **INV-M8:** worst-case memory is derivable from configuration and each term is enforced before admission.

Any resource-owning value needs an explicit `deinit`/finalizer policy consistent with its owning core. Language-level destructor behavior for held APIs is not assumed.

## 7. Component Interactions

| Module | Contract |
|---|---|
| `CanonicalOpIR` / `AppPlan.freeze()` | Sole source for operation identity, typed input/output, effects, replay safety, required capabilities, limits, and verification obligations; emits the frozen endpoint descriptor. |
| `sweet-memory` | Supplies per-core block/slot pools, request and connection lifetime rules, generation/view discipline, detached `PendingSlot`, and the normative `INV-M1..M8` ledger. |
| `sweet-reactor` / `sweet.platform` | Supplies nonblocking readiness, monotonic clock, entropy, socket operations, and optional admitted completion operations behind private Mojo platform seams. It owns reactor progress; the client owns protocol state. |
| `sweet-http2` / `sweet-http3` | Supply sans-I/O protocol state machines and framing when independently admitted. The client owns pool scheduling, deadlines, operation policies, and typed result lifecycle. |
| `sweet-observability` | Supplies per-core metrics, subscriber-gated channels, and copied wide-event slots. Client labels are bounded IDs; secrets and body bytes are excluded. |
| `sweet-debugging` | Receives bounded diagnostics for `SW401`, `SW402`, `SW403`, and `SW406`; no live pointer or secret is exported. |
| DNS configuration / operator | Provides an explicit resolver configuration and bounded hosts snapshot. The resolver implements DNS in Mojo and never delegates to NSS or a helper process. |
| Caller operation | Supplies typed inputs, request context, and cancellation; receives a typed result or a resource-owning stream with explicit terminal disposition. |
| Independent verification tools | May use separate reference clients and languages outside shipped runtime/package; their binaries and dependencies are excluded from Sweet applications. |

## 8. Performance Targets & Measurement Method

All performance statements below are `[design]` targets until measured. A performance target does not override correctness, security, or capability holds.

### 8.1 Tier-0 and Tier-1

| Tier | Scope | Target and admission |
|---|---|---|
| **Tier-0: correctness baseline** | Scalar Mojo parsing, epoll readiness, H1 pooling, finite slots/bodies/deadlines, typed hydration | Establish the correct, reproducible baseline first. No speedup is assumed. |
| **Tier-1: admitted fast paths** | Template copy/patch, SIMD parser, optional io_uring, TLS, H2/H3, BDP windows, compression, cache | Each requires stable API markers, N1 compliance, protocol/security verification, and end-to-end measurements. Keep the Tier-0 path as reference/fallback where capability policy permits. |
| **Stretch comparison** | Warm typed pooled operation CPU cost versus interpreted clients and Go `net/http` | 10x–100x versus interpreted clients and 4x–10x versus Go are hypotheses `[design]`, measured only on a named matched workload. Failure to meet a target must be reported; it is not evidence to omit the result. |
| **Reference ceiling** | fasthttp, reqwest, Undici, and other same-host clients | Compare as independent baselines; no universal superiority is claimed. Include costs and semantic differences. |

### 8.2 Benchmark Plan

Use independent benchmark executables for Mojo Sweet, Python `httpx`, Go `net/http`, fasthttp, Undici, and reqwest. Keep all comparison clients off the shipped runtime path. Run on the same host, core affinity, network namespace, upstream implementation, payload corpus, TLS/protocol semantics, connection reuse mode, response-consumption behavior, and error policy. Publish absolute values as well as ratios.

Workloads include a mixed steady-state corpus (typed JSON, small and bounded large bodies, redirects, several origins, concurrent requests, and realistic error proportions), cold DNS/dial and pending-dial joins, streaming at two body sizes and backpressure rates, H1 pooling, separately admitted H2/H3, and bounded brownout/retry/hedge cases. A pure hot-path microbenchmark may explain a result but cannot determine adoption alone.

For each point, run at least `10^5` timed completed operations or the calibrated-peak open-loop protocol: settle, probe, find peak, then five 30-second rounds at 90% of peak. Report p50, p95, p99, p99.9, p99.99, p99.999 where sample count permits, standard deviation, throughput, CPU per completed response, allocations/op, bytes copied, syscalls/op, peak RSS, connection reuse, and all enabled features. Reject results above 3% stdev. Change one variable per comparison and do not infer cross-machine ratios.

### 8.3 Budget Formula

The enforced client budget is charged once per actual backing reservation:

```text
RSS_client_max =
    process_static_templates_and_registry
  + cores * (
        origin_records
      + max_connections_per_core * connection_and_protocol_state
      + max_pending_dials * dial_state
      + max_pending_waiters * waiter_slot
      + max_h2_h3_streams * stream_state
      + rx_pool_bytes
      + tx_pool_bytes
      + dns_cache_bytes
      + timer_and_retry_slots
      + optional_cache_bytes_per_core
      + optional_diagnostic_slots
    )
  + process_cache_bytes
  + emergency_refusal_reserve
```

Each configured count has a hard capacity. `live + promised + retiring <= usable worker capacity` is enforced before reserving a request or growing a body. Shared storage is charged to one owner only. A copy reserves its destination before copying. The response and decompression caps do not double-charge the same backing slab.

### 8.4 Required Verification Evidence

Performance evidence must be paired with protocol conformance and failure tests: connection create/reuse/retire, idle cleanup, pending-dial join, cancellation of individual and final dial waiters, deadline propagation through redirects/body/discard, pipeline ordering/desync, H2 limits/GOAWAY/push rejection, H3/H2 loser cancellation, retry budget and idempotency, streaming backpressure, decompression limits, cookie/redirect scope, DNS correlation/negative TTL, and no-leak memory profiling. Test references may be built separately but are not shipped.

## 9. AX Surface (Principle XIV)

The frozen offline projection SHALL expose, per outbound operation: stable ID and source span; request/response type IDs; target capability set; origin identity class without credentials; replay-safety and idempotency contract; deadlines; body, stream, decoder, cache, retry, hedge, bulkhead, and pool limits; error mapping; resource ownership; and verification selectors.

Inspection is deterministic, bounded JSON with stable ordering and a versioned schema. It does not resolve DNS, acquire a provider, open a socket, or reveal secrets. Unknown or held capabilities remain explicit. `SW302` includes the feature, target, configuration path or operation ID, and the missing admission evidence. The AX evaluation follows Constitution Principle XIV; it does not claim a passing evaluation without recorded evidence.

## 10. S1 Hold and N1 Boundary

### S1 Stable API Admission

The stable Mojo channel alone does not admit an API. Before any implementation slice, enumerate every direct, implicit, and transitive Mojo API used by that slice, including `Pointer` layout, memory allocation, atomics, arrays, sockets, timers, DNS, crypto, protocol parsing, code generation, and OS bindings. Require stable language semantics and upstream stable markers for each API. Record target/pin evidence and review it; absent evidence holds implementation, spikes, and promotion. `@stable` on a high-level wrapper does not admit unmarked dependencies it invokes.

Until that review clears, this document specifies interfaces, state machines, invariants, schemas, budgets, and falsifying verification obligations only. It authorizes no Mojo source changes or workaround using an unmarked, foreign, or OS-installed protocol library.

### N1 Pure-Mojo Runtime

Every shipped client runtime path, including optional features and transitive dependencies, is implemented in Mojo. Private target-specific Mojo modules may issue enumerated OS operations such as sockets, polling, clocks, entropy, file operations, and memory mapping. They do not outsource DNS, TLS, HTTP framing, compression, QUIC, or caching to foreign libraries, dynamic loaders, helper processes, or system protocol libraries.

The client has no c-ares, libcurl, OpenSSL, rustls, or foreign runtime dependency. libcurl multi, Hyper/Reqwest, fasthttp, Undici, Platformatic, and Flare are reference implementations only. Separate build/test/reference programs are allowed only outside application builds and packages. Every unsupported capability returns an explicit typed error/`SW302` before use. HTTPS never silently falls back to cleartext.

## 11. Non-Goals

- Shipping or loading the reference clients or their runtime dependencies.
- Enabling TLS, H2, H3, QUIC, compression, or io_uring based only on platform presence; each feature needs its own S1/N1/security and correctness admission.
- Default-on pipelining, unbounded keep-alive state, an ambient global cookie jar, implicit environment proxy behavior, or uncapped caches.
- Holding a request arena while parked on network or timer I/O.
- Delivering an unread response while returning its H1 socket to the pool.
- Promising generic 10x–100x or 4x–10x latency improvements independent of workload and upstream/network time.
- TLA+/Lean proof artifacts.

## 12. Evidence & Traceability

| Decision | Source and rationale | Verification/falsifier |
|---|---|---|
| Flat zero-Promise dispatch and body terminality | [Undici Dispatcher](https://undici.nodejs.org/#/docs/api/Dispatcher), Diagnostics Channel; historical client Req 4 | Unread body followed by reuse must never corrupt the next exchange; diagnostics-disabled path allocation/instruction comparison |
| Fixed request/response slot lifecycle and response cap | [fasthttp client API](https://pkg.go.dev/github.com/valyala/fasthttp); Sweet `INV-M5/M6/M8` | Warm-path allocation count; maximum untrusted response must never exceed configured reservation |
| Reactor-integrated multiplexing | [libcurl multi](https://curl.se/libcurl/c/libcurl-multi.html) as reference; Sweet Request Lifecycle §2; N1 | Thread count remains unchanged during dial/stream load; all state advances through reactor events |
| H2/H3 and ALPN contracts | [RFC 9113](https://www.rfc-editor.org/rfc/rfc9113.html), [RFC 9114](https://www.rfc-editor.org/rfc/rfc9114.html), [RFC 7301](https://www.rfc-editor.org/rfc/rfc7301.html) | Interop, differential/fuzz corpora, bounded stream/flow state; no capability advertised before gate |
| DNS and address racing | [RFC 5452](https://www.rfc-editor.org/rfc/rfc5452.html), [RFC 8305](https://www.rfc-editor.org/rfc/rfc8305.html), [RFC 2308](https://www.rfc-editor.org/rfc/rfc2308.html), N1 DNS requirements | Scripted nameserver validates wrong IDs, truncation, TTL, negative scope, cancellation and family race |
| Origin-keyed pool, least outstanding, dial join, pipeline/write coalescing | Historical client Req 1–2 and A8b amendments; Platformatic 08b §3.1 | Lifecycle/concurrency properties; `writes/flushes`; desync must destroy/re-key without unsafe replay |
| Retry, hedge, and single-flight semantics | Canonical Operation IR §3.4.1; historical client Req 7; RFC 9110 | Deterministic clock/random tests; no attempt on unsafe/consumed request; 20% budget and deadline invariants |
| Redirects, cookies, proxy `CONNECT`, and egress security | [RFC 3986](https://www.rfc-editor.org/rfc/rfc3986.html), [RFC 6265](https://www.rfc-editor.org/rfc/rfc6265.html), [RFC 9110 §9.3.6](https://www.rfc-editor.org/rfc/rfc9110.html), [RFC 9111](https://www.rfc-editor.org/rfc/rfc9111.html), [RFC 4291](https://www.rfc-editor.org/rfc/rfc4291.html), [RFC 6890](https://www.rfc-editor.org/rfc/rfc6890.html) | Cross-origin/tunnel secret isolation; `https->http` downgrade refusal; `CONNECT` smuggling corpus; DNS-rebinding TOCTOU & IPv4-mapped IPv6 CIDR tests; cookie/cache bounds |
| Decompression caps | Undici `maxHeaderSize`/content decoder implementation as a source to audit; historical `max_encoding_layers` security requirement | Five-layer boundary and 16 MiB output boundary tests; no partial over-limit data is delivered |
| Memory and pending-slot ownership | [Sweet Memory](../sweet-memory/design.md); [Request Lifecycle](../sweet-api-framework/request-lifecycle-perf.md); Philosophy Laws L5–L6 | INV-M1..M8 properties, before-park reset, SQE lifetime, same-core free, two-point streaming memory growth |
| Measurement claims | Constitution Principles III–IV; Req 16 and research 08b §3.4 | At least 100,000 completions or calibrated peak; report tails and allocations; reject >3% stdev; no cross-machine ratio |
| Agentic visibility and diagnostics | Constitution Principle XIV; [Sweet Debugging](../sweet-debugging/requirements.md) | Stable offline projection, explicit unknown/held capability, redaction, `SW401`/`SW402`/`SW403`/`SW406` |

All upstream products are primary-source anchors for design study. No upstream performance number is attributed to Sweet. Any assertion that Sweet meets an allocation or relative-performance target requires a reproducible `[measured]` result under the exact workload and method in §8.

---

## 13. Formal Finite State Machines (Normative Transition Tables)

Every transition below is executed strictly on the owning worker core inside a reactor callback or `TimerWheel` tick. Any event arriving with a mismatched `(slot_id, gen)` is silently dropped as a stale completion and increments `sweet_client_stale_events_total`.

### 13.1 Request Dispatch FSM (`ClientReqSlot.state`)

| Current State | Event | Guard | Next State | Normative Action |
|---|---|---|---|---|
| `Idle` | `Submit(op, deadline)` | `now < deadline` & slot acquired | `Acquiring` | Stamp `gen += 1`, `fr_start_seq`, `abs_deadline`, bind `OriginId` |
| `Acquiring` | `PoolHit(conn)` | `conn.usable() && !conn.has_unread_or_eof() && conn.gen == expected` | `Writing` | Bind `conn_slot`, copy frozen template into TX headroom slab, patch dynamic fields |
| `Acquiring` | `PoolHitStale(conn)` | `conn.has_unread_or_eof()` | `Acquiring` | Evict half-closed/dirty socket (`SW402`), increment `stale_idle_evictions_total`, re-select |
| `Acquiring` | `PoolMissDial` | `origin_pool.can_dial()` | `Connecting` | Create or join pool-owned `PendingDial`; enqueue waiter with `min(acquire_dl, abs_deadline)` |
| `Acquiring` | `PoolSaturated` | `waiters == max_waiters` | `Complete(PoolBusy)` | Increment `pool_busy_total`, emit wide event, release `ClientReqSlot` |
| `Connecting` | `DialWon(conn)` | `waiter_active && now < abs_deadline` | `Writing` | Unlink from `PendingDial`, bind `conn`, transition to TX staging |
| `Connecting` | `DialFailed(err)` | `retry_eligible(err)` | `Acquiring` | Consume retry budget, arm full-jitter timer in `TimerWheel` |
| `Connecting` | `DialFailed(err)` | `!retry_eligible(err)` | `Complete(err)` | Release slot, record error class |
| `Writing` | `TxComplete` | always | `ReadingHeaders` | Arm `response_header_deadline = min(now + hdr_to, abs_deadline)` |
| `Writing` | `TxError(err)` | `bytes_sent == 0 && retry_eligible` | `Acquiring` | Retire failed conn, schedule retry with remaining deadline |
| `Writing` | `TxError(err)` | `bytes_sent > 0 && !replay_safe` | `Retiring` | Fail with `UncertainWrite(err)`; retire conn (never replay unsafe writes) |
| `ReadingHeaders` | `HeadersComplete` | `status == 101` (unsolicited) | `Retiring` | Fail closed with `ProtocolViolation` (`SW316`); destroy & re-key conn |
| `ReadingHeaders` | `HeadersComplete` | `status in 100..199 && status != 101 && info_cnt < max_info` | `ReadingHeaders` | `info_cnt += 1`; charge cumulative `max_response_header_bytes`; do NOT advance pipeline FIFO |
| `ReadingHeaders` | `HeadersComplete` | `3xx && redirect_enabled && hops < max_hops && scheme_ok` | `Draining` | Validate RFC 3986 target & no forbidden `https->http` downgrade; strip `Authorization`/`Cookie`/`Proxy-Authorization` on cross-origin; drain body then re-enter `Acquiring` |
| `ReadingHeaders` | `HeadersComplete` | `method == HEAD \|\| status in {204, 304}` | `Complete(Ok)` | Zero-body framing rule: hydrate headers, run finalizer, return synced conn to idle pool |
| `ReadingHeaders` | `HeadersComplete` | `valid_len <= max_response_body_bytes` | `ReadingBody` | Arm `min(now + read_stall_to, abs_deadline)`; hydrate inline or issue single-consumer `BodyLease` |
| `ReadingHeaders` | `ParseError / LimitExceeded` | always | `Retiring` | Return typed `ProtocolViolation` / `BodyLimitExceeded`; close H1 conn or `RST_STREAM` H2/H3 |
| `ReadingBody` | `BodyEOF` | `framing_synced` | `Complete(Ok)` | Run exactly-once finalizer; return conn to idle list if keep-alive |
| `ReadingBody` | `ConsumerDiscard` | `remaining <= drain_budget_bytes` | `Draining` | Drain up to `min(drain_budget_ms, abs_deadline)` then return conn; else `Retiring` |
| `Draining` | `DrainComplete` | `framing_synced` | `Complete` | Return conn to pool (or follow redirect to `Acquiring`) |
| `Draining` | `DrainBudgetExceeded` | always | `Retiring` | Close H1 socket (never reuse unsynced H1) or `RST_STREAM` multiplexed stream |
| **Any non-terminal** | `DeadlineExpired` / `CallerCancel` | always | `Retiring` | Detach waiter; cancel `PendingDial` iff last waiter; never close healthy conn if unstarted; run single finalizer |
| `Retiring` | `KernelRefsZero` | `in_flight_sqe == 0 && notif_done` | `Idle` | Invalidate `gen`, return TX/RX slabs and `ClientReqSlot` to owning `SlotPool` |

### 13.2 `PendingDial` & RFC 8305 / H3-H2 Race FSM

| Current State | Event | Guard | Next State | Normative Action |
|---|---|---|---|---|
| `DialIdle` | `StartDial(origin, waiter)` | `active_dials < max_pending_dials` | `DnsResolving` | Issue nonblocking Mojo UDP DNS query (A + AAAA); arm `dns_deadline` |
| `DnsResolving` | `DnsTruncated` | `now < dns_deadline` | `DnsResolving` | Retry identical query over nonblocking TCP |
| `DnsResolving` | `DnsAnswer(addrs)` | `len(addrs) > 0` | `Racing` | Filter & canonicalize binary IPs via `validate_egress_ip(addr, egress_policy)` (`SW323` if all blocked); populate RFC 8305 table (max 4 concurrent); arm 50 ms / 250 ms timers & optional `Alt-Svc` H3 `protocol_race_delay_ms` |
| `Racing` | `ProxyTunnelNeeded(c)` | `https_via_http_proxy` | `ProxyTunneling` | Send outer `CONNECT host:port` (`Proxy-Authorization` isolated here); require `2xx` with no `CL`/`TE` or trailing bytes before TLS `ClientHello` (`SW324` on violation) |
| `ProxyTunneling` | `TunnelEstablished(c)` | `2xx && no_smuggled_bytes` | `Racing` | Start TLS handshake + ALPN (`["h2", "http/1.1"]`) inside tunnel without `Proxy-Authorization` |
| `Racing` | `CandidateReady(c)` | `tls_verified && orig_san_ok && alpn_valid` | `WinnerCommitted` | Atomically install `c` in `OriginPool`; cancel all losing candidates (`close` / QUIC `CONNECTION_CLOSE`); wake eligible waiters |
| `Racing` | `CandidateFailed(c)` | `remaining_candidates > 0` | `Racing` | Immediately advance next address family (respecting `>= 10 ms` floor) |
| `Racing` | `WaiterCancelled(w)` | `waiter_count > 1` | `Racing` | Unlink `w` only; keep shared dial alive for remaining waiters |
| `Racing` | `WaiterCancelled(w)` | `waiter_count == 1` | `DialAborted` | Cancel all candidates & DNS queries; retire sockets after kernel completion |
| `WinnerCommitted` | `AllWaitersNotified` | `loser_refs == 0` | `DialIdle` | Release `PendingDial` slot back to core-local `SlotPool` |

---

## 14. Exact Binary & Cache-Line Struct Layouts

All hot-path structs are core-private, fixed-size, and aligned to eliminate false sharing and heap indirection:

| Struct | Size | Alignment | Exact Key Fields |
|---|---:|---:|---|
| `GenerationalHandle` | `8 B` | `8 B` | Canonical kernel `user_data` packing owned by [operation-ir.md](../sweet-api-framework/operation-ir.md): `(op: 8b \| gen: 32b \| slab_idx: 24b)`, `gen != 0`, `gen == 0xFFFF_FFFF` quarantines slot permanently; in-core unpacked struct encodes/decodes at kernel boundary |
| `ClientReqSlot` | `128 B` (2 CL) | `64 B` | `gen: UInt32`, `state: UInt8`, `flags: UInt8`, `origin_id: UInt16`, `attempt: UInt8`, `redirect_hops: UInt8`, `info_cnt: UInt8`, `pad1: UInt8`, `op_id: UInt32`, `abs_deadline_ns: UInt64`, `stage_deadline_ns: UInt64`, `conn_handle: UInt64`, `tx_slab_handle: UInt64`, `rx_slab_handle: UInt64`, `replay_slab_handle: UInt64`, `fr_start_seq: UInt64`, `wide_event_handle: UInt64`, `pending_slot_ref: UInt64`, `bytes_sent: UInt64`, `bytes_recv: UInt64`, `reserved: 24 B` (exact `128 B`) |
| `HeadroomTxSlab` | `4,096 B` (default) | `64 B` | `[0..128)` protocol framing headroom (H2 9 B frame / H3 VARINT / TLS 5 B record header), `[128..4096)` copied static wire template + bounded dynamic patches; retryable/hedged bodies use a generation-stamped `ReplaySlabHandle` charged as `BudgetedPark` with explicit epoll/`io_uring` release |
| `OriginPoolHeader` | `64 B` (1 CL) | `64 B` | `origin_id: UInt16`, `protocol_mask: UInt8`, `circuit_state: UInt8`, `active_conns: UInt16`, `idle_conns: UInt16`, `waiter_count: UInt16`, `pending_dial_idx: UInt16`, `max_conns: UInt16` (`<= 64`), `max_waiters: UInt16`, `retry_budget_id: UInt32` (indexes `sweet-resilience` `RetryBudgetSlot`), `pad0: UInt32`, `idle_bitmask: UInt64`, `available_bitmask: UInt64`, `writes_total: UInt64`, `flushes_total: UInt64`, `pad1: 8 B` |
| `BodyLease` | `56 B` | `8 B` | Pure generational token: `conn_handle: UInt64`, `rx_slot: UInt32`, `rx_gen: UInt32`, `slab_epoch: UInt64`, `consumer_gen: UInt32`, `stream_id: UInt32`, `flags: UInt32`, `pad: UInt32`, `remaining_budget_bytes: UInt64`, `decompressed_bytes: UInt64` — HTTP client is the sole idempotent finalizer; `ReadingBody` arms both `read_stall` and `abs_deadline`; consumer park must copy out or transfer lease |

---

## 15. Typed Error Taxonomy (`ClientError`)

Every failure returns an explicit typed variant—never an untyped string or swallowed exception:

| `ClientError` Variant | Code | Retryable? | Uncertain Side Effect? | Connection Action |
|---|---|---|---|---|
| `UnsupportedCapability(feature)` | `SW302` | Never | No | None (fails before I/O) |
| `InvalidConfig / InvalidRequest / SyncCallOnReactorCore` | `SW310` | Never | No | None (fails before I/O) |
| `PoolBusy(origin_id)` | `SW311` | Policy | No | None |
| `DnsResolutionFailed(rcode)` | `SW312` | Policy | No | None |
| `ConnectFailed(errno)` | `SW313` | Policy | No | Retire candidate |
| `TlsHandshakeFailed(reason)` | `SW314` | Never (cert) / Policy (net) | No | Close socket |
| `DeadlineExceeded(stage)` | `SW315` | Never (total expired) | Yes if `bytes_sent > 0` | Retire H1 / `RST_STREAM` H2-H3 |
| `ProtocolViolation(detail)` | `SW316` | Never | Yes if `bytes_sent > 0` | Destroy & re-key conn |
| `PipelineDesync` | `SW317` | Unsent only | Yes for sent slots | Destroy & re-key conn |
| `BodyLimitExceeded(cap)` | `SW318` | Never | No | Retire H1 / `RST_STREAM` |
| `DecompressionBomb(layers/cap)` | `SW319` | Never | No | Retire H1 / `RST_STREAM` |
| `RedirectLoop / CrossOriginOrDowngradeDenied` | `SW320` | Never | No | Keep conn if drained |
| `CircuitOpen(origin_id)` | `SW321` | Never | No | None |
| `UpstreamStatus(status)` | `SW322` | Policy (`429`/`503` + `replay_safe`) | Per op contract | Reuse if body disposed |
| `EgressBlocked(reason)` | `SW323` | Never | No | None (blocked pre-`connect()`) |
| `ProxyConnectFailed(reason)` | `SW324` | Never (smuggling/407) / Policy (5xx) | No | Close tunnel candidate |
| `Cancelled / Abort` | `Abort` | **Forbidden** | Yes if `bytes_sent > 0` | Retire H1 / `RST_STREAM` |

---

## 16. Normative Production Configuration Schema & Safe Defaults

All bounds are validated at `AppPlan.freeze()`; out-of-range or unbounded (`0` meaning infinite) values are rejected at startup:

| Parameter | Default | Hard Allowed Range | Rationale |
|---|---:|---|---|
| `max_connections_global_per_core` | `100` | `1..4,096` | Bounded FD & `INV-M8` RSS ceiling |
| `max_connections_per_origin_per_core` | `20` | `1..64` | Exact 1:1 fit in `OriginPoolHeader` `UInt64` bitmasks; prevents FD starvation (`SW401`) |
| `max_pending_waiters_per_origin` | `64` | `0..1,024` | Fast-fail `PoolBusy` under saturation |
| `max_pending_dials_per_core` | `32` | `1..256` | Bounds concurrent DNS/handshake memory |
| `idle_connection_timeout_ms` | `30,000` | `1,000..300,000` | Safely below typical 60s upstream LB/Nginx keep-alive to prevent `SW402` FIN-vs-POST races |
| `max_connection_lifetime_ms` | `300,000` | `10,000..3,600,000` | Applied with `±10%` jitter for graceful L4/DNS rebalancing without thundering herds |
| `dns_timeout_ms` | `2,000` | `100..30,000` | Bounded UDP/TCP DNS resolution |
| `connect_timeout_ms` | `3,000` | `100..30,000` | Covers RFC 8305 family race |
| `tls_handshake_timeout_ms` | `3,000` | `100..30,000` | Prevents slow-loris TLS stalls |
| `response_header_timeout_ms` | `10,000` | `100..120,000` | Bounded TTFB |
| `read_stall_timeout_ms` | `10,000` | `100..120,000` | Max gap between body chunks |
| `total_timeout_ms` | `30,000` | `100..300,000` | Covers full request + redirects + retries + body |
| `max_response_header_bytes` | `16 KiB` | `4 KiB..64 KiB` | Cumulative across `1xx` + final headers; prevents header-flood slab exhaustion |
| `max_response_headers` | `128` | `16..512` | Bounds parser header-table work |
| `max_informational_responses` | `4` | `0..16` | Prevents `100`/`103` infinite trickle loops |
| `max_response_body_bytes` | `16 MiB` | `4 KiB..256 MiB` | Charged before growth (`INV-M8`) |
| `max_decompressed_bytes` | `16 MiB` | `4 KiB..256 MiB` | Anti-zip-bomb hard ceiling |
| `max_encoding_layers` | `5` | `1..5` | Fixed security ceiling |
| `discard_drain_max_bytes` | `64 KiB` | `0..1 MiB` | Above this, retire H1 conn instead of wasting bandwidth |
| `retry_budget_ratio` | `0.20` | `0.00..0.50` | Prevents retry storms (per-core floor = `1` retry/window) |
| `allow_https_to_http_redirect` | `false` | `bool` | Rejects silent TLS-stripping redirects by default (`SW320`) |
| `enable_pipelining` | `false` | `bool` | Opt-in + trusted-origin attestation only |
| `max_inflight_pipeline` | `5` | `1..16` | Bounded FIFO queue |
| `flush_mode` | `immediate` | `immediate \| loop_tick` | Explicit latency vs. syscall coalescing knob |
| `h2_initial_window_bytes` | `4 MiB` | `64 KiB..16 MiB` | BDP-adaptive ceiling `16 MiB` |

---

## 17. Production Metrics Catalog & Graceful Shutdown

### 17.1 Bounded-Cardinality Metrics (`sweet_client_*`)
Every metric is updated in core-local counters (zero atomics) and scraped lock-free. Labels are strictly bounded to `{op_id, origin_id, protocol, outcome}`:
- `sweet_client_requests_total{op_id, origin_id, protocol, outcome}` (Counter)
- `sweet_client_duration_us{op_id, origin_id, protocol}` (HDR Histogram)
- `sweet_client_pool_connections{origin_id, state=idle|active|connecting}` (Gauge)
- `sweet_client_pool_busy_total{origin_id}` (Counter)
- `sweet_client_dial_joins_total{origin_id}` (Counter — measures thundering-herd deduplication)
- `sweet_client_writes_total{origin_id}` & `sweet_client_flushes_total{origin_id}` (Counters — ratio = coalescing factor)
- `sweet_client_retries_total{origin_id, reason}` & `sweet_client_hedges_total{origin_id, result=won|lost}` (Counters)
- `sweet_client_h2_push_refused_total{origin_id}` & `sweet_client_h2_goaway_total{origin_id}` (Counters)
- `sweet_client_dns_cache_total{result=hit|miss|neg_hit|swr}` (Counter)
- `sweet_client_body_discard_retires_total{origin_id}` (Counter — detects callers forgetting to consume bodies)
- `sweet_client_egress_blocked_total{origin_id, reason}` (Counter — SSRF/rebinding/CIDR denials)
- `sweet_client_stale_idle_evictions_total{origin_id}` (Counter — passive `EPOLLRDHUP` / pre-reuse `SW402` evictions)

### 17.2 Graceful Shutdown Sequence (`SIGTERM` / Worker Drain)
1. **Fence New Work:** Reject new external submissions with `ClientError::ShuttingDown`; stop starting new `PendingDial`s and retries.
2. **Close Idle Connections:** Immediately send H2 `GOAWAY` / QUIC `CONNECTION_CLOSE` on idle multiplexed connections and `close(fd)` on idle H1 sockets.
3. **Drain In-Flight:** Allow active requests to complete until `min(req.abs_deadline, shutdown_drain_deadline)`.
4. **Force Retire:** On drain expiry, cancel remaining requests (`Abort`), close sockets, wait for any in-flight kernel SQE/zero-copy completions (`INV-M4`), and release all core-local `SlotPool`s cleanly.

---

## 18. Chosen-Ones Systems Optimizations (Normative Fast Paths)

These five non-obvious systems patterns are formally part of Sweet HTTP Client's architecture:

1. **Zero-Branch Dual-Offset Wire Template Patching & `ReplaySlabHandle`:** At `AppPlan.freeze()`, every outbound operation's constant bytes (`POST /v1/charges HTTP/1.1\r\nHost: api.stripe.com\r\n...`) are laid out in `.rodata` with a compile-time `PatchTable` of `(fixed_offset, max_len, encoder_kind)` descriptors. A warm request executes a single `unsafe_memcpy` of the template into `HeadroomTxSlab[128..]` and overwrites dynamic fields without `String` concatenation or `Dict` lookups. Retryable or hedged request bodies live in a generation-stamped connection-tier `ReplaySlabHandle` charged as `BudgetedPark` (with explicit epoll/`io_uring` `tx_refcount` quarantine until all legs finish kernel I/O, `INV-M4`; unmaterialized streaming request bodies are freeze-rejected for `Retry`/`Hedge` via `SW208`).
2. **Dual-Bitmask Pool Selection (`idle_bitmask` + `available_bitmask` in `UInt64`):** Capping `max_connections_per_origin_per_core <= 64` lets `OriginPoolHeader` keep both `idle_bitmask` (0 active streams) and `available_bitmask` (multiplexed/pipelined capacity remaining) directly in Cache Line 0 with zero bit-shift UB. Acquiring a warm idle socket is `cttz(idle_bitmask)` (1 CPU instruction, ~1 cycle), while multiplexed H2/H3 least-outstanding selection scans only set bits of `available_bitmask` (`blsr` loop) with zero linked-list pointer chasing.
3. **Canonical 64-Bit Kernel `GenerationalHandle` (`(op: 8b | gen: 32b | slab_idx: 24b)`):** Unified with [operation-ir.md](../sweet-api-framework/operation-ir.md) and [sweet-memory](../sweet-memory/design.md), kernel `user_data` packs an 8-bit op tag, non-zero 32-bit generation (`0xFFFF_FFFF` quarantines the slot permanently so generation wraparound is structurally impossible), and 24-bit slab index into one 8-byte `UInt64`; stale kernel CQEs, timers, or `BodyLease` tokens fail a register compare with zero atomics.
4. **Causally-Linked Outbound Flight-Recorder Anchoring:** `ClientReqSlot` stamps `fr_start_seq` on submission (and `WideEvent` stamps `fr_end_seq` on completion, ~0.5 ns). When an outbound call triggers a `p99.9` tail spike, `DeadlineExceeded`, or `SW401`/`SW402`/`SW406`, the promoted `WideEvent` attaches the exact core-local Flight Recorder slice `[fr_start_seq..fr_end_seq]`—exposing whether the stall was upstream RTT, local DNS, pool queueing, or a neighbor handler hogging the reactor core.
5. **Single Choke-Point Binary-IP Egress Gate + Pool-Owned Waiter Coalescing:** Unmapping IPv4-in-IPv6 (`::ffff:0:0/96`, NAT64, 6to4, Teredo) and enforcing `EgressPolicy` on the binary `sockaddr` at the exact `connect()` call site eliminates DNS-rebinding TOCTOU, redirect SSRF, and URL-parser differentials in ~20 lines of branchless bitmasks; similarly, making `OriginPool` own every `PendingDial` and `SingleFlight` exchange while treating all callers (including the first) as uniform `WaiterNode`s deletes leader-promotion state machines and cross-caller arena bugs outright.
