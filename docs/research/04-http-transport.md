# R4 — HTTP Client + Server Transport (parser verdict, pooling/timeouts/DNS/retry, io_uring, multi-core accept, h2/h3, drain)

**Research report** — 2026-11-28 (all external citations accessed this date)
**Project:** sweet (Mojo 1.2.0 per [R1](01-mojo-toolchain-verification.md), thread-per-core reactor, io_uring primary + epoll fallback, zero-alloc request path, vendored C libs: llhttp, yyjson, c-ares in `vendor/`)
**Inputs read:** `.kiro/specs/http-client-and-logger-enhancement/{requirements,design,tasks}.md` (R1–R26, Properties 1–22, tasks 1.1–1.2 done), `.kiro/specs/sweet-api-framework/design.md` (Components 1–2, SIMD HTTP parsing algorithm ~L1490–1643, Component 12), `.kiro/specs/sweet-api-framework/{requirements.md Req 23.6, implementation-roadmap.md "What NOT to Use" ~L642–668}`, `docs/useful_info.md`, `docs/rough_plan_blitz.md`, `docs/rough_plan_server.md`, implemented `src/sweet/server/{tcp,http}.mojo`, `src/sweet/http/parser.mojo` (stub), `src/sweet/client/*.mojo` (~1,200 lines, read-only).
**Companion reports referenced, not re-derived:** [R1 toolchain](01-mojo-toolchain-verification.md) (Mojo 1.2.0 vocabulary: `(imm)`/`mut`/`var`/`out`/`deinit`, `def`, `StringSpan`, `alloc(Layout)`), [R5 observability](05-observability.md) (logger Flusher io_uring batched writes already specified there — this report does not re-specify logger writes).

Numbers below are labeled **[measured]** (from a cited source's own benchmark/data), **[est.]** (engineering estimate with basis), or **[design]** (property of the proposed design).

---

## 1. Lead findings

### F1 — Parser verdict: V1 = llhttp behind an `HttpParser` trait; V2 = native zero-copy SIMD parser behind the same trait, gated on a fuzz + benchmark gate. The spec conflict resolves in favor of the roadmap, with a bounded escape hatch.

- **The spec conflict is real.** Master design Component 2 (`design.md` L122–179, L1490–1643) specifies a `SimdHttpParser` with `find_crlf_simd` and zero-copy `StringRef` headers; `implementation-roadmap.md` L651–656 says "❌ Don't Build from Scratch: HTTP parser (use llhttp)". Implemented code today follows the roadmap: `src/sweet/server/http.mojo` imports `sweet.ffi.llhttp`; `src/sweet/http/parser.mojo` is a two-line stub.
- **History's strongest signal: custom hand-written parsers rot.** Node.js spent 2019 replacing its own hand-written C `http_parser` — created by Node's author — because it was "practically unmaintainable. Even introduction of a single new method results in a significant code churn" ([llhttp README](https://github.com/nodejs/llhttp)). The replacement, llhttp, is a **generated** state machine (~1,400 lines of TypeScript → C via llparse) with an explicit graph llparse can check for loop absence, and it measured **~2.6× faster than http_parser in the repo's own benchmark** (1777 vs 695 MB/s; "llhttp is faster by approximately 156%") [measured, llhttp repo benchmark]. llhttp became Node's default in Node 12.0.0 ([Node blog, 10→12 LTS comparison](https://nodejs.org/en/blog/uncategorized/10-lts-to-12-lts)); the legacy parser was fully removed in Node 24 (May 2025) ([Node 24 coverage](https://nodesource.com/blog/Node.js-version-24)). Even now Node is preparing its *third* parser (Milo, Rust, ~30 states vs llhttp's ~80, strict HTTP/1.1-only) ([Nearform, "Milo"](https://nearform.com/digital-community/milo-a-new-http-parser-for-node-js)) — a reminder that parser correctness/security is a perpetual maintenance obligation, not a one-time build.
- **Bun — the fastest runtime of the era — does not write its own parser.** Bun's HTTP server uses **picohttpparser** ("Currently, Bun uses picohttpparser for HTTP parsing", [Bun issue #21580](https://github.com/oven-sh/bun/issues/21580)) and ships **a fork of uWebSockets** ([Bun license docs](https://bun.com/docs/project/license)). picohttpparser is "stateless and does not allocate memory by itself… it sets up the pointers in the latter to point at the necessary portions of the buffer" ([picohttpparser README](https://github.com/h2o/picohttpparser)) — i.e., the zero-copy property sweet wants is achievable with a borrowed C parser.
- **The one big custom-parser success (uWebSockets) carries a correctness tax.** uWS's custom parser (`src/HttpParser.h`, no attribution to pico/llhttp) powers top TechEmpower plaintext claims, but uWS 19.0.0–20.8.0 shipped **CVE-2021-45945, an out-of-bounds write / stack-based buffer overflow** [measured, CVE record]. Fast custom parsing is compatible with occasional memory-safety incidents; a framework whose value proposition is memory safety should not inherit that risk in V1.
- **Envoy made the opposite trade at maturity, not at birth.** Envoy ran Node's unmaintained `http_parser` for years, then replaced it with **Balsa** (from the QUICHE/Chromium stack) in Envoy 1.30 (April 2024), citing "The current http_parser is no longer maintained and adding features … is non-trivial" ([envoyproxy/envoy#21245](https://github.com/envoyproxy/envoy/issues/21245), [v1.30.0 changelog](https://www.envoyproxy.io/docs/envoy/latest/version_history/v1.30/v1.30.0)) — and kept the old parser behind runtime guards during the transition. This is the **template for sweet's V2**: swap behind a codec/trait interface, with the old implementation retained as a fallback during soak.
- **Mojo-specific precedent exists for V2 feasibility.** Flare (Mojo, MIT, verified in [R1](01-mojo-toolchain-verification.md)) ships native HTTP/1.1+2+3 codecs "proved against the RFCs in Lean 4" with "63 fuzz harnesses (9M+ runs, zero known crashes)" — so a native Mojo parser is achievable, but only paired with fuzzing+formal-methods investment. That is the price of admission for V2, stated plainly.
- **The current spec's parser sketch is not merge-ready regardless of who parses.** `parse_http_request_simd` (design.md L1490–1643) has no chunked transfer-encoding decoder (Step 4 treats the whole remainder as body — wrong for every client that streams), no Content-Length framing, no header-count/size limits, no obs-fold policy, no 100-continue, and case-sensitive header handling — i.e., it is request-smuggling-vulnerable as written (see §3.2 amendments and [R1's note that `StringRef` must become immutable `StringSpan`](01-mojo-toolchain-verification.md) §1.6).
- **Quantified stakes [est.]:** parsing a ~1 KB request with picohttpparser/llhttp-class code costs ~100–300 ns; an epoll read+write pair costs ~1–10 µs of syscall overhead. A custom SIMD parser buys nothing until the syscall layer (io_uring) is done, then buys at most ~0.1–0.3 µs/req — worthwhile only as a V2 polish behind evidence, never as the V1 gate.

**Decision (merge-ready):** keep `trait HttpParser` as the seam; V1 ships `LlhttpParser` (vendored, already in `vendor/llhttp`); V2 ships `SimdHttpParser` behind the same trait after passing gate G-PARSE (§5, E1: differential fuzzing vs llhttp + end-to-end benchmark win ≥10% p50 on sweet workloads, measured). Master design Component 2 gets the amendments in §3.2; roadmap's "don't build parsers" stays normative for V1.

### F2 — Spec Req 2 (mandatory HTTP/1.1 pipelining) should be downgraded to optional, default-off, and deferred. Every major reference client either removed it or ships it disabled.

- Firefox removed HTTP/1.1 pipelining entirely in Firefox 54: [Bug 1340655 "Remove H1 Pipeline Support"](https://bugzilla.mozilla.org/show_bug.cgi?id=1340655); Chromium removed it in 2014 ([CL 275953002 "Remove HTTP pipelining support"](https://codereview.chromium.org/275953002); [Chromium design doc](https://www.chromium.org/developers/design-documents/network-stack/http-pipelining) citing "known crashing bugs and front-of-queue blocking").
- **Undici — the very library the sweet spec says it is inspired by — ships pipelining disabled**: default `pipelining: 1`, "Pipelining is disabled by default", "Only enable values greater than `1` when the remote server is trusted", "Has no effect once HTTP/2 is negotiated" ([Undici Client API](https://undici.nodejs.org/api/Client)) [measured, docs].
- RFC 9112 keeps pipelining legal but hedged: a client "SHOULD retry unanswered requests if the connection closes before it receives all of the corresponding responses", "MUST NOT pipeline immediately after connection establishment" when retrying after a failure (the TCP-reset-replay problem), and "a user agent SHOULD NOT pipeline requests after a non-idempotent method" ([RFC 9112 §9.3.2, §9.4](https://www.rfc-editor.org/rfc/rfc9112.html)) — the retry-on-close rule is what makes Req 2.3 ("retry remaining requests on a new connection") expensive and subtly dangerous: retried non-idempotent pipelined requests can double-apply side effects.
- Head-of-line blocking is the reason browsers stopped: RFC 9112 §9.4 notes clients limit parallel connections partly "to avoid the 'head-of-line blocking' problem".
- Server support is rare in modern deployments (no browser ships it; h2 replaced it); the integration test plan ("Test pipelining with real server", tasks 22.1) will struggle to find a real target.

**Decision:** keep Req 2's properties (6–8) as *tests for an opt-in feature*, move task 3.3 (pipelining) out of the V1 critical path behind `enable_pipelining` (already exists in `ClientConfig`), default `false`, and add a trust requirement mirroring Undici.

### F3 — Pooling should be keyed by **origin** (scheme+host+port+proxy), not "host-port". Current spec language and code are one proxy/redirect away from a connection-identity bug.

- Go pools idle connections by `connectMethodKey{proxy, scheme, addr, onlyH1}` (`net/http/transport.go`) — proxy, scheme, and even "HTTP/1-only" capability are part of the identity. `MaxConnsPerHost` counts "connections in the dialing, active, and idle states" and "on limit violation, dials will block" [measured, source].
- hyper's pool key is `(Scheme, Authority)` (`hyper-util/src/client/legacy/pool.rs`) with `idle_timeout` and `max_idle_per_host` knobs; reqwest wraps it with `pool_idle_timeout` default **90 s** and `pool_max_idle_per_host` default **unlimited** (`reqwest/src/async_impl/client.rs`) [measured, source].
- httpx: `Limits(max_connections=100, max_keepalive_connections=20, keepalive_expiry=5s)` — a global connection ceiling plus a per-client keep-alive expiry, applied through origin/proxy-aware pools ([httpx resource limits](https://www.python-httpx.org/advanced/resource-limits/)).
- curl bundles connections by connection identity (scheme+host+port+proxy) and multiplexes h2 streams over one bundle.
- Sweet's spec (R1.1 "separate pools per host-port combination") and `pool.mojo` (`HostPort` key) miss **scheme** (an HTTP and an HTTPS conn to `host:80` vs `host:443` differ; and `host:80`-cleartext must never be reused for `https://`), **proxy**, and **TLS capability**. The fix is a one-line key change (§3.1, Amendment A1) plus a global ceiling like httpx's.

### F4 — Timeout model: adopt the layered deadline ladder (total/connect/TLS/response-header/stall/idle/DNS) with curl+Go semantics, and make the **total deadline include redirects and body reads**.

- curl: `CURLOPT_TIMEOUT` is "the maximum time … you allow the entire transfer operation to take. The whole thing, from start to end", explicitly including the connection phase; curl recommends low-speed limit/time or progress callbacks for stall detection ([CURLOPT_TIMEOUT](https://curl.se/libcurl/c/CURLOPT_TIMEOUT.html)).
- Go: `Client.Timeout` "includes connection time, any redirects, and reading the response body. The timer remains running … and will interrupt reading of the Response.Body" (`net/http/client.go`); `Transport` layers `TLSHandshakeTimeout`, `IdleConnTimeout`, `ResponseHeaderTimeout`, `ExpectContinueTimeout` on top; the `Dialer` adds connect timeout + RFC 6555 `FallbackDelay` [measured, source].
- Spec Req 5 currently has connect/request/idle/DNS but **lacks TLS handshake timeout and response-header timeout as separately named knobs**, and does not state whether "request timeout" covers redirects + body read (the two real-world ambiguity sources). Amendment A4 fixes both, and adds deadline propagation (a single `deadline` clock folded across the ladder, like Go's context deadline).

### F5 — DNS: c-ares is the right borrow; the spec is missing Happy Eyeballs (RFC 8305) and needs negative-TTL caps + stale-while-revalidate. Master design Component 12 contradicts the client spec on resolver output.

- c-ares is "a modern DNS (stub) resolver library … interfaces for asynchronous queries … without blocking, or … multiple DNS queries in parallel" ([c-ares.org](https://c-ares.org)) — socket-driven, so its fds integrate with the reactor (rough_plan_server already specifies the io_uring fd handoff). getaddrinfo-style resolvers are blocking syscalls and require threadpool offload (libuv threadpool; Go's pure-Go resolver exists precisely to avoid the cgo/threadpool cost). Trade-off to document: c-ares does not consult nsswitch for exotic NSS modules — acceptable for a client library, must be stated.
- RFC 8305 Happy Eyeballs v2 numbers [measured, RFC]: **Resolution Delay 50 ms**, **Connection Attempt Delay 250 ms** default, **MUST NOT start a subsequent attempt within 10 ms**, recommended minimum 100 ms, maximum 2 s. Sweet's DNS spec (R6) has TTL+LRU+negative caching but no multi-address race — for a client that wants low p95, this matters more than the cache.
- Negative caching (R6.6) needs a **cap** (RC 2308 semantics: negative TTL comes from SOA minimum; cap at ≤5 min) so a transient outage doesn't pin NXDOMAIN.
- **Conflict to fix:** master design Component 12's `DnsResolver` is `thread_pool # spawn_blocking for DNS in V1` + `cache: Dict[String, String]` (single IP, no TTL, no negative caching) — contradicts client-spec R6 (c-ares, TTL, LRU, negative, List[IPAddress]) and `dns.mojo` (already caches `List[String]` + negative). Amendment S3 makes Component 12 defer to the client spec.

### F6 — Retry: RFC 9110 gives the exact semantic; add a retry budget and real random jitter (current `retry.mojo` jitter is deterministic, i.e., not jitter).

- RFC 9110 §9.2.1/9.2.2 [measured, RFC]: safe = GET/HEAD/OPTIONS/TRACE; "PUT, DELETE, and safe request methods are idempotent"; "A client SHOULD NOT automatically retry a request with a non-idempotent method unless it has some means to know that the request semantics are actually idempotent … or some means to detect that the original request was never applied" — that clause is the hook for **Idempotency-Key** opt-in POST retry. Spec R7.5 (no default retry on POST/PATCH) is correct; the refinement is *when*: retry-on-connection-failure-before-any-response-bytes is materially safer than retry-after-partial-response (the RFC's "guess" case).
- Jitter must be **full jitter** `sleep = random_between(0, min(cap, base·2^attempt))` — AWS's experiment: "The no-jitter exponential backoff approach is the clear loser", full jitter wins on work, equal jitter "is the loser" ([Brooker, AWS Architecture Blog](https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/)). `retry.mojo`'s `jittered_delay_ms` computes `base + (attempt % (jitter+1))` — a deterministic, request-correlated offset; it does **not** decorrelate a thundering herd. Amendment A6.
- Retry storms need a budget: Finagle's default budget "allows for about 20% of the requests" (`RetryBudget.scala`, default 0.2 with min retries/sec floor); Envoy's `retry_budget.budget_percent` defaults to **20%** with `min_retry_concurrency` **3** and `max_retries` default 3 ([Envoy circuit_breaker.proto](https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/cluster/v3/circuit_breaker.proto)). Spec R7 has attempts+backoff but no budget — a client that hammers a failing upstream at 20% extra retries per host is the classic failure mode. Amendment A6.

### F7 — Sync+async on one pool (R9) is solvable but must NOT be a `block_in_place`-style trick on reactor cores. Pattern: parked waiter + completion ring, or a dedicated blocking pool (Seastar "alien threads" template).

- Tokio's evidence: `block_in_place` "cannot be used within a current_thread runtime … panics", and works only by handing other tasks to *additional* worker threads ([tokio docs](https://docs.rs/tokio/latest/tokio/task/fn.block_in_place.html)) — i.e., the sync caller never blocks the executor; the executor moves work away from it. On sweet's thread-per-core reactor there is **no second worker per core to hand to** — a blocking sync call would stall the core's entire event loop. The correct mapping is the rough_plan_blitz "Alien Thread Integration" pattern (blocking calls on a separate thread pool that completes back via eventfd/SPSC): sync API = submit via reactor, park the calling thread on a completion slot (futex/condvar), pool stays shared and per-core sharded. This is exactly what tokio's `spawn_blocking` (not `block_in_place`) does for blocking work, and what libuv does for getaddrinfo.

### F8 — io_uring guidance: multishot accept + multishot recv + provided buffer rings are the target design and pair naturally with sweet's arena recycling; SQPOLL is opt-in (costs a core); everything is version-gated, so keep the epoll fallback and feature-probe at runtime.

Primary-source kernel-version gate table (all from liburing man pages, axboe/liburing `man/`):

| Feature | Kernel | Source (repo+path) |
|---|---|---|
| SQPOLL (kernel-side submit polling; unprivileged) | 5.13+ (was CAP_SYS_NICE) | `axboe/liburing man/io_uring_setup.2` |
| `IORING_FEAT_SUBMIT_STABLE` (SQE data no longer must live to completion) | 5.5+ | `man/io_uring.7` (liburing) |
| Registered buffers updatable in place (`IORING_FEAT_RSRC_TAGS`) | 5.13+ | `man/io_uring_setup.2` |
| `IORING_SETUP_SUBMIT_ALL` | 5.18+ | `man/io_uring_setup.2` |
| **Multishot accept** (`io_uring_prep_multishot_accept*`) | **5.19+** | `man/io_uring_prep_accept.3` |
| `IORING_SETUP_COOP_TASKRUN` | 5.19+ | `man/io_uring_setup.2` |
| **Provided buffer rings** (`io_uring_register_buf_ring`, `IOSQE_BUFFER_SELECT`) | **5.19+** (man dated liburing-2.2) | `man/io_uring_register_buf_ring.3` |
| **Multishot recv** (`io_uring_prep_recv_multishot`) | **6.0+** | `man/io_uring_prep_recv.3` |
| `IORING_SETUP_DEFER_TASKRUN` | 6.1+ | `man/io_uring_setup.2` |
| `IORING_FEAT_REG_REG_RING` (register ring fd) | 6.3+ | `man/io_uring_setup.2` |

- **The lifetime trap, stated by the man page itself** (`man/io_uring.7`, "SQE pointer lifetimes & data stability"): for READ/WRITE, "the pointers to a buffer used as part of a IORING_OP_WRITE or IORING_OP_READ operation **must remain valid until completion**", and with SQPOLL, "you must ensure any provided pointers remain valid until completion". This maps 1:1 onto `docs/useful_info.md`'s "io_uring Memory Lifetime Trap" and onto arena design: buffers handed to the ring must be owned by the connection's arena segment (or a provided-buffer pool), never a request-scoped stack frame. Sweet's design should encode this as an invariant (S1 below).
- **Provided buffer rings are the missing piece in Component 1's design.** They give "clear ownership of the buffer lifetime, and a way to have more read/receive type of operations in flight than buffers available" (`io_uring_register_buf_ring.3`) — i.e., the kernel picks a free buffer per multishot recv (buffer selection, `bgid`), and the app returns it. This is exactly arena-recycling-shaped: a per-core ring of fixed 16 KiB buffers, handed out by the kernel, returned on parse completion. It also removes the classic per-connection-provisioned-buffer memory blowup.
- **SQPOLL caution:** the kernel polls the SQ from a dedicated thread; when idle > `sq_thread_idle` ms it sets `IORING_SQ_NEED_WAKEUP` and the app must call `io_uring_enter` with an acquire barrier (`io_uring_setup.2`). Cost model: one busy-spinning core per ring. For sweet: default off; enable as opt-in config flag for latency-critical single-purpose deployments, never on by default in shared deployments. `DEFER_TASKRUN`/`COOP_TASKRUN` are the cheaper wins (avoid IPI storm on completions).
- **The target loop shape [design]:** one ring per core; multishot accept on the listener (one SQE lives forever, CQE per conn); multishot recv + provided buffers per connection; registered buffers/files where the pool is stable; linked SQE chains for writev-style response scatter-gather. Feature-probe at startup (liburing `io_uring_get_probe`), fall back to plain submit/receive on older kernels, epoll as final fallback. This matches `rough_plan_blitz.md`'s "aggressive zero-syscall I/O loop" but with honest gating.
- **Logger Flusher writes are already specified** in [R5](05-observability.md) §3.1.2 (Req 11.2: flusher "draining per-core rings and writing batched blocks via io_uring") — this report adds nothing there except the buffer-lifetime rule above, which applies to the Flusher's batch buffer identically.

### F9 — Multi-core accept: SO_REUSEPORT is the right V1 mechanism (already in the roadmap); SO_INCOMING_CPU + eBPF reuseport steering are documented, cheap-to-adopt refinements; XDP/kTLS/AF_XDP are horizons, not V1.

- SO_REUSEPORT (Linux 3.9+) lets multiple sockets bind the same port and the kernel hashes connections across them — "socket sharding" ([LWN 542629](https://lwn.net/Articles/542629)). Seastar's shard model: each shard owns its listener; on the native stack connection distribution is even selectable per algorithm (`connection_distribution`, `port`) (`seastar/net/api.hh`, `listen_options`).
- The `useful_info.md` notes (SO_INCOMING_CPU pinning, `SO_ATTACH_REUSEPORT_EBPF` steering so the packet's RX queue CPU == the accepting process CPU) are sound and match Cloudflare-class practice; adopt them as **config flags** in V1.3 (multi-core), defaulting to plain reuseport.
- XDP early-drop (Cloudflare [L4Drop](https://blog.cloudflare.com/l4drop-xdp-ebpf-based-ddos-mitigations), ["How to drop 10 million packets per second"](https://blog.cloudflare.com/how-to-drop-10-million-packets-per-second)) is an ops/edge concern; keep at V3 alongside AF_XDP (rough_plan_blitz already frames it as horizon).
- kTLS: hand TLS session keys to the kernel after the userspace handshake; Netflix measured FreeBSD kTLS+NIC-offload moving per-server throughput from ~25 GB/s to ~55 GB/s with 5–20% CPU reduction [measured, Gallatin EuroBSDCon 2019 slides](https://people.freebsd.org/~gallatin/talks/euro2019-ktls.pdf); Cloudflare extended Linux kTLS TX offload ([blog](https://blog.cloudflare.com/bringing-tls-offload-to-cloudflare-and-netflix)). Buys most on *large static responses*; irrelevant for small JSON API payloads [est.]. Sweet: note as V2+ when a TLS story exists; do not design around it now.

### F10 — HTTP/2 + HTTP/3 roadmap realism: borrow nghttp2 for h2 (client *and* server); treat h3 as V3; the spec's "handle server push frames" (R3.4) should be downgraded to "ignore and reset" because the industry deleted push.

- Chrome disabled HTTP/2 push in Chrome 106 (2022) ([Chrome blog](https://developer.chrome.com/blog/removing-push)); Firefox 132 removed it (Oct 2024); alternatives are preload/Early Hints. A client requirement to *process* push (R3.4) is building a dead feature; the standard client behavior is RST_STREAM on PUSH_PROMISE.
- Flow-control pitfall to encode (from Go's transport): `transportDefaultStreamFlow = 4 MB` (`golang/net http2/transport.go`) — the per-stream recv window Go raises beyond the 64 KiB RFC default. Sweet's h2 config should default connection+stream windows in the MB range or h2 will be slower than h1.1 for big bodies [measured source, est. impact].
- **Borrow, don't build, h2:** HPACK (dynamic table + Huffman) is a second parser-shaped risk. nghttp2 (MIT, C) is the canonical borrow for both h2 client and server; it was notably absent from the roadmap's library table — add it to V2's table. Native-Mojo h2 is credible long-term (Flare proves it with Lean proofs + 63 fuzz harnesses) but that investment is V2+.
- **h3:** userspace stacks are mature C/C++: ngtcp2+nghttp3 (MIT, [OSTIF audits complete](https://ostif.org/nghttp3-ngtcp2-audits-complete)), Cloudflare quiche (BSD-2-Clause, requires BoringSSL, "low level API … application is responsible for providing I/O … as well as an event loop with support for timers" — a poor fit for a foreign event loop without adapter work), MsQuic (MIT, C API). curl still marks its h3 (ngtcp2/quiche) builds **EXPERIMENTAL** ([curl HTTP/3 docs](https://curl.se/docs/http3.html)) — maturity signal. Adoption: HTTP/3 is used by **41.2% of websites** per W3Techs' site survey (45.6% of top-1M) but **~20% of web requests** by request-based measurement — the site-share number overstates traffic share; methodology matters ([W3Techs](https://w3techs.com/technologies/details/ce-http3)). Verdict: h3 = V3, behind ngtcp2+nghttp3 FFI, no before-then.

### F11 — Graceful drain (master Req 23.6): a three-phase drain maps cleanly, with explicit WS/SSE carve-outs.

- Go's `Server.Shutdown` semantics [measured, source]: "first closing all open listeners, then closing all idle connections, and then waiting indefinitely for connections to return to idle"; it "does not attempt to close nor wait for hijacked" connections (`net/http/server.go`) — i.e., sweet must handle WS/SSE separately, exactly like Go does.
- Seastar's listener stop: "The returned future resolves once this listener has stopped accepting and the connections it accepted have drained: they are told to stop reading" (`seastar/http/httpd.hh`) — stop reading, let the in-flight response finish. Envoy drains similarly at the listener level.
- Amendment S5 encodes: Phase 1 close listeners (reuseport sockets) → Phase 2 stop reading new requests, emit `Connection: close` (h1) / GOAWAY (h2), with a bounded deadline → Phase 3 force-abort stragglers + abort WS/SSE after notification, and wait for the logger Flusher to drain (R5's shutdown drain) before exit. Property: no request accepted after drain begins is unanswered; no in-flight request is dropped before the deadline.

---

## 2. Evidence tables

### 2.1 Part A — client

**Axis (a) Pooling granularity**

| System | Pool key / structure | Idle policy | Citation (repo+path / docs) | Implication for sweet |
|---|---|---|---|---|
| Go net/http | `connectMethodKey{proxy, scheme, addr, onlyH1}`; MaxConnsPerHost counts dialing+active+idle; dials block on limit | `MaxIdleConns`, `MaxIdleConnsPerHost` (default 2), `IdleConnTimeout` | `golang/go net/http/transport.go` | Key must include scheme+proxy, not just host-port |
| hyper (1.x, hyper-util) | `Key = (Scheme, Authority)` | `idle_timeout`, `max_idle_per_host` | `hyperium/hyper-util src/client/legacy/pool.rs` | Protocol-agnostic pool = right shape (sweet's design already does this) |
| reqwest | hyper pool + `pool_idle_timeout` default 90 s, `pool_max_idle_per_host` default unlimited | explicit expiry | `seanmonstar/reqwest src/async_impl/client.rs` | Defaults: 90 s idle, unlimited idle-per-host |
| httpx | Global `Limits`: max_connections 100, max_keepalive 20, keepalive_expiry 5 s | per-client expiry | python-httpx.org/advanced/resource-limits | Add a global ceiling alongside per-origin |
| curl | Connection bundle identity (scheme+host+port+proxy); h2 multiplexing within bundle | connection cache w/ timeouts | everything.curl.dev / curl docs | h2 = 1 conn per origin inside same pool abstraction |

**Axis (b) HTTP/1.1 pipelining**

| System | Stance | Evidence | Citation |
|---|---|---|---|
| Firefox | Removed entirely (FF54, 2017) | Bug 1340655 "Remove H1 Pipeline Support"; earlier bugs on obscure failures | [bugzilla.mozilla.org 1340655](https://bugzilla.mozilla.org/show_bug.cgi?id=1340655) |
| Chromium | Removed (2014); design doc cites crashing bugs + front-of-queue blocking | CL 275953002; HTTP Pipelining design doc | [chromium design doc](https://www.chromium.org/developers/design-documents/network-stack/http-pipelining), [CL 275953002](https://codereview.chromium.org/275953002) |
| Undici | Ships disabled: default `pipelining: 1`; "Only enable values greater than 1 when the remote server is trusted"; "Has no effect once HTTP/2 is negotiated" | Client API docs | [undici.nodejs.org/api/Client](https://undici.nodejs.org/api/Client) |
| RFC 9112 | Legal but hedged: SHOULD retry unanswered pipelined requests; MUST NOT pipeline immediately after reconnect; SHOULD NOT pipeline after non-idempotent method; §9.4 HOL | §9.3.2, §9.4 | [rfc9112](https://www.rfc-editor.org/rfc/rfc9112.html) |
| Browsers generally | HOL + retry hazards → superseded by h2 multiplexing | RFC 9112 §9.4; FF/Chromium removals | as above |

**Axis (c) Lazy HTTP/2 via ALPN**

| System | ALPN flow | Pitfall handled | Citation |
|---|---|---|---|
| reqwest | Offer `["h2","http/1.1"]` (or explicit); after handshake, `negotiated_alpn == b"h2"` → `connected.negotiated_h2()` | version preference per-request config | `reqwest src/async_impl/client.rs` + `src/connect.rs` |
| Go http2 | Transports configure NextProtos; h2 via x/net/http2 wrapped Transport | GOAWAY: no new streams after GOAWAY (per R3.6 in spec — matches RFC 9113) | `golang/net http2/transport.go` |
| Flow control | Go raises stream recv window to 4 MB (`transportDefaultStreamFlow = 4 << 20`) | undersized windows kill h2 throughput | `golang/net http2/transport.go` |
| Sweet spec | Lazy h2 via ALPN + 1.1 fallback (design decisions 3–5) — **correct** | needs window sizing + GOAWAY-already-present; push handling should become "ignore+reset" | design.md L66–70 |

**Axis (d) Layered timeouts**

| System | Total | Connect | TLS | Response header | Stall/idle | Citation |
|---|---|---|---|---|---|---|
| Go | `Client.Timeout` = connect+redirects+body read; timer keeps running after Do returns | `Dialer.Timeout` | `TLSHandshakeTimeout` | `ResponseHeaderTimeout` | `IdleConnTimeout` (pool) | `net/http/client.go`, `transport.go` |
| curl | `CURLOPT_TIMEOUT` "the entire transfer operation… The whole thing, from start to end" (includes connect; overall wins over CONNECTTIMEOUT) | `CURLOPT_CONNECTTIMEOUT` | (part of connect) | — | `CURLOPT_LOW_SPEED_LIMIT/TIME` | [CURLOPT_TIMEOUT](https://curl.se/libcurl/c/CURLOPT_TIMEOUT.html) |
| reqwest | `timeout` (total) + `connect_timeout` + `read_timeout` | ✓ | via TLS backend | — | pool idle timeout | reqwest docs |
| sweet R5 | connect, request(total), idle(chunk gap), DNS | ✓ | **missing** | **missing** | ✓ | requirements.md R5 |

**Axis (e) DNS**

| System | Resolver | Async model | Caching | Citation |
|---|---|---|---|---|
| c-ares | stub resolver library, C | socket-driven, non-blocking, parallel queries | none built-in (app caches) | [c-ares.org](https://c-ares.org) |
| getaddrinfo path | libc | blocking → threadpool (libuv; Go cgo resolver) | n/a (OS resolver cache) | libuv docs; Go net.Resolver |
| Go dialer | happy eyeballs built-in (`FallbackDelay`, RFC 6555 → 8305 semantics) | concurrent A/AAAA race | OS-level | `net/dial.go` |
| RFC 8305 | Resolution Delay **50 ms**; Connection Attempt Delay **250 ms** default, min 100 ms (MUST NOT < 10 ms), max 2 s | — | — | [RFC 8305 §5.3–5.5](https://www.rfc-editor.org/rfc/rfc8305.txt) |
| sweet R6 | c-ares (chosen), TTL+LRU+negative cache (`dns.mojo` implements structure; no resolver backend wired yet) | — | stale-while-revalidate already specified in rough_plan_server | requirements.md R6; `src/sweet/client/dns.mojo` |

**Axis (f) Retry & idempotency**

| System | Default retry set | Budget | Jitter | Citation |
|---|---|---|---|---|
| RFC 9110 | idempotent = PUT, DELETE + safe (GET/HEAD/OPTIONS/TRACE); non-idempotent only with means to know idempotency or detect non-application (→ Idempotency-Key) | — | — | §9.2.1–9.2.2 [rfc9110.txt](https://www.rfc-editor.org/rfc/rfc9110.txt) |
| Finagle | — | default budget ≈ **20%** of requests (min-retries floor + TTL) | app-level | `twitter/finagle finagle-core/src/main/scala/com/twitter/finagle/service/RetryBudget.scala` |
| Envoy | `max_retries` default 3 | `retry_budget.budget_percent` default **20%**, `min_retry_concurrency` 3 | — | [circuit_breaker.proto](https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/cluster/v3/circuit_breaker.proto) |
| AWS | — | — | **full jitter** `random_between(0, min(cap, base·2^n))`; "no-jitter … clear loser"; equal jitter "the loser" | [Brooker 2015](https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/) |
| sweet R7 | no default retry on POST/PATCH (correct) | **missing** | `jitter_percent` but implementation is deterministic (`retry.mojo` `base + attempt % (jitter+1)`) — **bug** | requirements.md R7; `src/sweet/client/retry.mojo` |

**Axis (g) Streaming / interceptors / sync+async**

| System | Mechanism | Relevance | Citation |
|---|---|---|---|
| hyper/h2 | `Body`/`Recv` streams, h2 DATA frames flow-controlled | streaming req/resp via callbacks; backpressure = flow control | hyper docs/book |
| tokio | `block_in_place` panics on current_thread runtime; moves other tasks to new worker threads; blocking code uncancellable | the *wrong* shim for sweet (no second worker per core) | [tokio docs](https://docs.rs/tokio/latest/tokio/task/fn.block_in_place.html) |
| Seastar | "alien threads" for blocking C calls → complete back via eventfd | the *right* template (also in rough_plan_blitz) | rough_plan_blitz.md; seastar docs |
| undici | `pipelining` interacts with streaming (pipelined body must be fully known) | argues for streaming-first, pipelining-optional | undici docs |
| sweet R4/R8/R9 | callbacks/iterators for streams (4), interceptor trait (8), sync+async one pool (9) | design matches; sync must park on completion slot, not block the core | design.md |

### 2.2 Part B — server transport

**Axis (h) Parser**

| System | Parser choice | Why / evidence | Citation | Lesson for sweet |
|---|---|---|---|---|
| Node.js 2019 | http_parser (custom C) → llhttp (generated) | "practically unmaintainable"; llparse-generated graph, verifiable, ~156% faster [repo bench] | [llhttp README](https://github.com/nodejs/llhttp) | hand-written parsers rot; generated/verified state machines don't |
| Node 12→24 | llhttp default since 12.0.0; legacy removed in 24 (2025) | release notes | [Node blog](https://nodejs.org/en/blog/uncategorized/10-lts-to-12-lts); [Node 24](https://nodesource.com/blog/Node.js-version-24) | parser maintenance is perpetual (Milo next) |
| Bun | **picohttpparser** (borrowed) + forked uWebSockets; not custom SIMD | "Currently, Bun uses picohttpparser" | [Bun #21580](https://github.com/oven-sh/bun/issues/21580), [license docs](https://bun.com/docs/project/license) | even speed-obsessed runtimes borrow parsers |
| picohttpparser | stateless, zero-alloc, pointer-into-buffer | "does not allocate memory by itself"; used by Plack/Starman/Starlet/H2O | [README](https://github.com/h2o/picohttpparser) | zero-copy ≠ must-build |
| uWebSockets | custom parser (src/HttpParser.h), top plaintext claims | CVE-2021-45945 OOB write in 19.0.0–20.8.0 | CVE record | fastest ≠ safest; correctness tax real |
| Envoy | http_parser → **Balsa** (QUICHE-derived) at 1.30 (2024), runtime-guarded transition | "The current http_parser is no longer maintained and adding features … is non-trivial" | [envoy#21245](https://github.com/envoyproxy/envoy/issues/21245), [v1.30.0](https://www.envoyproxy.io/docs/envoy/latest/version_history/v1.30/v1.30.0) | swap-behind-trait template for sweet V2 |
| Flare (Mojo) | native Mojo codecs | Lean 4 proofs + 63 fuzz harnesses, 9M+ runs | [R1 §1.5](01-mojo-toolchain-verification.md) | native Mojo parser is feasible **with** verification investment |
| sweet master design | custom SIMD + StringRef | sketch lacks chunked/CL/smuggling defenses | design.md L1490–1643 | not merge-ready as-is; needs §3.2 amendments |

**Axis (i) io_uring** — see F8 table (kernel version gates) and liburing man pages: `io_uring.7` (SQE lifetimes; READ/WRITE buffers must live to completion; SQPOLL pointer rule; SUBMIT_STABLE 5.5), `io_uring_setup.2` (SQPOLL + `sq_thread_idle` + `IORING_SQ_NEED_WAKEUP` + unpriv 5.13; COOP_TASKRUN 5.19; DEFER_TASKRUN 6.1), `io_uring_prep_accept.3` (multishot accept 5.19), `io_uring_prep_recv.3` (multishot recv 6.0, `IORING_RECVSEND_BUNDLE`), `io_uring_register_buf_ring.3` (`IOSQE_BUFFER_SELECT`, bgid, ring_entries power-of-2 ≤ 2^15, "clear ownership of the buffer lifetime … more operations in flight than buffers available").

**Axis (j) Multi-core accept**

| Mechanism | Evidence | Kernel/era | Citation | Sweet status |
|---|---|---|---|---|
| SO_REUSEPORT | kernel hashes conns across bound sockets; socket sharding | Linux 3.9 (2013) | [LWN 542629](https://lwn.net/Articles/542629) | roadmap already says "Use SO_REUSEPORT" — correct for V1.3 |
| SO_INCOMING_CPU + eBPF reuseport steering | pin RX-queue CPU == accepting CPU; `SO_ATTACH_REUSEPORT_EBPF` | 4.4+ (attach ebpf) | useful_info.md (consistent with kernel docs) | config flags, V1.3+ |
| XDP early drop | drop before sk_buff alloc; Cloudflare L4Drop; 10M pps drop | kernel 4.10+ era | [L4Drop](https://blog.cloudflare.com/l4drop-xdp-ebpf-based-ddos-mitigations); [10M pps](https://blog.cloudflare.com/how-to-drop-10-million-packets-per-second) | V3 horizon (matches blitz plan) |
| kTLS | keys handed to kernel; Netflix 25→55 GB/s, 5–20% CPU [measured]; Cloudflare TX offload | Linux 4.13 (2017) | [Gallatin 2019](https://people.freebsd.org/~gallatin/talks/euro2019-ktls.pdf); [Cloudflare](https://blog.cloudflare.com/bringing-tls-offload-to-cloudflare-and-netflix) | V2+ when TLS exists; wins on big static bodies, not small JSON [est.] |
| Seastar shard model | shard-local listeners; native-stack load-balancing algorithms; drain on stop | — | `seastar/net/api.hh` (listen_options, load_balancing_algorithm), `seastar/http/httpd.hh` | adopt drain semantics + per-core listeners |

**Axis (k) HTTP/2 + HTTP/3**

| Option | License | Language/API | Maturity signals | Citation |
|---|---|---|---|---|
| nghttp2 (h2) | MIT | C | canonical; used by curl/nginx-class stacks | nghttp2.org |
| ngtcp2 + nghttp3 (h3) | MIT | C | OSTIF audits complete | [OSTIF](https://ostif.org/nghttp3-ngtcp2-audits-complete) |
| quiche (h3) | BSD-2-Clause | Rust w/ C API; requires BoringSSL; app provides I/O + timers | curl h3 experimental | [quiche README](https://github.com/cloudflare/quiche) |
| MsQuic (h3) | MIT | C API, client+server | Microsoft-maintained | [msquic API](https://microsoft.github.io/msquic/msquicdocs/docs/API.html) |
| Adoption | — | — | HTTP/3: 41.2% of *websites* (W3Techs site survey; 45.6% top-1M) vs ~20% of *requests* (request-based) — methodology matters | [W3Techs](https://w3techs.com/technologies/details/ce-http3) |
| Server push | — | — | removed: Chrome 106 (2022), Firefox 132 (2024) | [Chrome blog](https://developer.chrome.com/blog/removing-push) |

**Axis (l) Graceful drain**

| System | Semantics | Citation | Sweet mapping (Req 23.6) |
|---|---|---|---|
| Go `Server.Shutdown` | close listeners → close idle → wait for active to go idle; does NOT wait for hijacked conns | `net/http/server.go` | Phase 1+2; WS/SSE handled explicitly |
| Go `CloseIdleConnections` | immediate idle close | same | part of Phase 2 fast path |
| Seastar listener stop | "stopped accepting and the connections it accepted have drained: they are told to stop reading" | `seastar/http/httpd.hh` | Phase 2 semantics (stop reading, finish reply) |
| Envoy | listener drain: stop new, finish in-flight with drain timeout | Envoy docs (drain_time_s) | deadline model |
| sweet | Req 23.6 = "graceful shutdown to drain in-flight requests" (one line) | master requirements.md R23.6 | needs the 3-phase spec (§3.2 S5) |

---

## 3. Spec refinement (merge-ready amendments)

### 3.1 Amendments to `.kiro/specs/http-client-and-logger-enhancement/requirements.md` + design.md (keyed to req numbers)

> **A1 — Req 1 (Connection Pooling): re-key the pool by origin.**
> 1.1. THE Connection_Pool SHALL key pools by **origin** = (scheme, host, port, proxy), not host-port. Connections SHALL NOT be reused across origins (prevents cleartext/TLS confusion and proxy bleed). *(Alignment: Go `connectMethodKey{proxy, scheme, addr, onlyH1}`; hyper `Key=(Scheme,Authority)`.)*
> 1.2. THE Connection_Pool SHALL enforce a **global** `max_connections` in addition to per-origin limits (httpx: 100 default; keepalive 20).
> 1.3. THE Connection_Pool SHALL record `scheme` and negotiated protocol in `Connection` and SHALL route via ProtocolHandler (existing design decision 4 stands).
> *Code impact: `src/sweet/client/pool.mojo` `HostPort` → `Origin` struct (add scheme, proxy); metrics unchanged.*

> **A2 — Req 2 (Pipelining): downgrade to optional, default-off, deferred.**
> 2.1. HTTP/1.1 pipelining SHALL be a configurable, **disabled-by-default** feature (`ClientConfig.enable_pipelining = false`).
> 2.2. WHERE pipelining is enabled, THE HTTP_Client SHALL only pipeline over connections whose remote is trusted (config-level trust attestation, mirroring Undici's warning).
> 2.3. THE HTTP_Client SHALL NOT pipeline requests after a non-idempotent request until its final response status is received (RFC 9112 §9.3.2).
> 2.4. THE HTTP_Client SHALL NOT pipeline immediately after re-establishing a failed pipelined connection (RFC 9112 §9.3.2 TCP-reset-replay guard).
> 2.5. Tasks 3.3–3.7 move behind task 12 (after the basic client works); Properties 6–8 remain the tests for the opt-in path.
> *Rationale: Firefox/Chromium removals; Undici default=1; HOL; retry hazard.*

> **A3 — Req 3 (HTTP/2): keep ALPN-lazy h2; make push a no-op; add window sizing.**
> 3.1. THE HTTP_Client SHALL negotiate h2 via ALPN offering `["h2","http/1.1"]` and select handlers by the negotiated protocol (reqwest flow). Unchanged from spec.
> 3.2. WHEN a PUSH_PROMISE frame is received, THE HTTP_Client SHALL reset the stream (RST_STREAM) and count it in metrics — it SHALL NOT surface pushed responses (industry behavior: Chrome 106/Firefox 132 removed push).
> 3.3. THE HTTP2Handler SHALL default per-stream receive window to ≥ 4 MB and connection window ≥ 4 MB, configurable (Go `transportDefaultStreamFlow = 4 MB`).
> 3.4. THE h2 implementation SHALL be **borrowed (nghttp2, MIT, C)** for V1 of h2 unless the native-Mojo path passes gate G-H2 (differential fuzz vs nghttp2 + property suite). HPACK dynamic-table + Huffman correctness is the specific risk.
> 3.5. WHEN a GOAWAY frame is received, THE Connection_Multiplexer SHALL retry non-started streams on another connection (GOAWAY with `last_stream_id` semantics), not merely stop creating streams (spec R3.6 tightened).

> **A4 — Req 5 (Timeouts): complete the ladder; define the total deadline.**
> 5.1. THE HTTP_Client SHALL support, per request and per client: `connect_timeout`, `tls_handshake_timeout`, `response_header_timeout`, `dns_timeout`, `read_timeout` (stall: time between data chunks — rename of "idle"), `pool_acquire_timeout` (queue time for a pooled slot — Go blocks dials on MaxConnsPerHost; a queue-wait timeout prevents unbounded p99), and `total_timeout`.
> 5.2. THE `total_timeout` SHALL cover connection establishment, all redirects, TLS, and reading the response body (Go `Client.Timeout` semantics: "includes connection time, any redirects, and reading the response body"; curl: "the entire transfer operation… from start to end").
> 5.3. THE client SHALL implement the ladder as a single absolute deadline (created at request start, propagated through redirects/retries); each layer checks `now < deadline`.
> 5.4. WHEN any timeout fires, THE client SHALL cancel the underlying operation and close the connection (except pool-acquire, which cancels the queue wait only).

> **A5 — Req 6 (DNS): add Happy Eyeballs, cap negative TTL, wire the actual resolver.**
> 6.1. THE DNS_Resolver SHALL return the full ordered address list (AAAA-first per policy) — already in `dns.mojo` — and the client SHALL race address families per RFC 8305: Resolution Delay 50 ms; Connection Attempt Delay 250 ms default; MUST NOT start a subsequent attempt within 10 ms; minimum delay 100 ms; maximum 2 s.
> 6.2. THE negative cache TTL SHALL be capped at 5 minutes regardless of SOA minimum (RFC 2308 semantics, bounded blast radius).
> 6.3. THE resolver SHALL support stale-while-revalidate: on TTL expiry, serve the stale entry and refresh in the background (already specified in rough_plan_server; promote it into the client spec).
> 6.4. THE V1 resolver backend SHALL be c-ares (async, socket-driven, fds integrated with the reactor) with a threadpool getaddrinfo fallback (rough_plan_server's documented fallback); the doc SHALL state the c-ares limitation (no nsswitch NSS-module lookup beyond hosts/dns) explicitly.
> 6.5. Master design Component 12's `DnsResolver` (thread_pool + `Dict[String, String]`) is **superseded** by the client spec and `dns.mojo` — amend design.md Component 12 accordingly (see S3).

> **A6 — Req 7 (Retry): correct jitter, add budget, sharpen idempotency.**
> 7.1. WHEN jitter is enabled, THE RetryPolicy SHALL use **full jitter**: `delay = random_between(0, min(max_delay, base_delay · 2^attempt))` (AWS Brooker). The current deterministic `attempt % (jitter+1)` offset in `retry.mojo` is a bug — it is request-correlated and does not decorrelate a herd.
> 7.2. THE client SHALL enforce a **retry budget** per origin: concurrent or in-window retries ≤ 20% of requests (default, Finagle/Envoy precedent), with a minimum floor of 3 retries (Envoy `min_retry_concurrency`), and a per-origin reset.
> 7.3. THE client SHALL retry idempotent methods (GET/HEAD/OPTIONS/TRACE/PUT/DELETE) on connection failure **before any response bytes are received**; it SHALL NOT retry after partial response receipt unless the app opts in (RFC 9110 §9.2.2 "SHOULD NOT automatically retry a request with a non-idempotent method unless…").
> 7.4. WHERE an `Idempotency-Key` header is present on POST/PATCH, THE client MAY retry that request per the idempotency contract (RFC 9110 §9.2.2's "means to know that the request semantics are actually idempotent").
> 7.5. Retried requests SHALL count against the budget of the *new* attempt too (no free retries).

> **A7 — Req 8 (Interceptors): no change of substance.** Registration-order execution + abort semantics match property 20–22. One addition:
> 8.1. THE interceptor chain SHALL run per request with a request-scoped context (metadata dict) so interceptors can attach tracing fields without mutating the Request body (aligns with R5's TraceContext carried in RequestContext).

> **A8 — Req 9 (Sync+async on one pool): specify the bridging mechanism.**
> 9.1. THE sync API SHALL NOT block a reactor core. It SHALL submit work to the reactor and park the calling thread on a completion slot (futex/condvar) that the reactor signals on completion (Seastar alien-threads / libuv-threadpool pattern).
> 9.2. THE async API SHALL return a callback/future wired to reactor completions (no thread parks).
> 9.3. Both APIs SHALL acquire from the same per-core-sharded pool; a sync call from thread T uses pool shard of T's core — no cross-core pool locking (thread-per-core).
> 9.4. WHEN the caller runs on a non-reactor thread (library usage), THE sync API SHALL use the shared pool via its shard's completion ring; a `block_in_place`-style in-core blocking shim is **forbidden** (tokio evidence: panics on current-thread runtimes; sweet cores are exactly current-thread runtimes).

> **A9 — Req 16 (client benchmarks): add comparison targets** — reqwest/Go as reference clients, plus the llhttp-vs-native parser microbench (feeds E1) and a per-request allocation count assertion (0 allocs warm path, mirroring R5's Req 26 assertion style).

### 3.2 Amendments to `.kiro/specs/sweet-api-framework/design.md` (Components 1–2) + master requirements

> **S1 — Component 1 (Reactor): io_uring feature plan + lifetime invariant.**
> 1.1. The io_uring reactor SHALL feature-probe at startup (liburing `io_uring_get_probe`): multishot accept (5.19+), multishot recv (6.0+), provided buffer rings (5.19+), SUBMIT_ALL (5.18+), COOP_TASKRUN (5.19+), DEFER_TASKRUN (6.1+), unprivileged SQPOLL (5.13+). Missing features degrade to plain accept/recv; epoll remains the final fallback (unchanged).
> 1.2. THE reactor SHALL use **multishot accept** on the listener and **multishot recv with provided buffer rings** (`IOSQE_BUFFER_SELECT`, per-core `bgid`) as the default read path when available; provided buffers SHALL be allocated from the per-core arena and recycled on completion (the kernel hands out buffers; "clear ownership of the buffer lifetime" — liburing `io_uring_register_buf_ring.3`). This is the arena-recycling pairing the design intends.
> 1.3. **INV-R1 (buffer lifetime):** any pointer submitted to io_uring for READ/WRITE SHALL remain valid until the CQE fires; it SHALL be owned by the connection arena segment or the provided-buffer ring — never a request-scoped stack frame or a temporary. (liburing `io_uring.7`: READ/WRITE "pointers to a buffer … must remain valid until completion"; with SQPOLL, "any provided pointers remain valid until completion".) Cross-ref: `useful_info.md` "io_uring Memory Lifetime Trap"; same rule binds the logger Flusher batch buffer (R5 §3.1.2).
> 1.4. SQPOLL SHALL be opt-in config, default off (it busy-polls a core per ring; when idle > `sq_thread_idle` ms the app must handle `IORING_SQ_NEED_WAKEUP` with acquire ordering — `io_uring_setup.2`). DEFER_TASKRUN (6.1+) is the recommended default when available.
> 1.5. Multi-core accept (V1.3): one listener socket per core with SO_REUSEPORT (roadmap-consistent; LWN 542629); optional `SO_INCOMING_CPU` pinning and `SO_ATTACH_REUSEPORT_EBPF` steering behind config flags.
> 1.6. Mojo-1.2.0 conformance ([R1](01-mojo-toolchain-verification.md) §1.6): spec wording `StringRef` → **`StringSpan`** (immutable in 1.2.0 — parser views are read-only by nature, so this is a vocabulary fix, not a capability loss); parser mutation (chunked decode, buffer compaction) SHALL use `Span[UInt8]` over owned/arena buffers; `fn` → `def`; `alloc(count)` → `alloc(Layout[T](count=…))`.

> **S2 — Component 2 (Parser): resolve the conflict — trait now, native later.**
> 2.1. V1 SHALL ship `LlhttpParser` (vendored llhttp) conforming to `trait HttpParser`; the roadmap's "Don't Build from Scratch: HTTP parser (use llhttp)" remains normative for V1. Master design Component 2's `SimdHttpParser` section is re-labeled **V2 target** behind the same trait.
> 2.2. V2's native parser SHALL ship only after gate **G-PARSE**: (a) differential fuzzing against llhttp over ≥ 10M inputs (Flare-scale), (b) property suite P1–P36 extended with smuggling properties P-S1..S4 (below), (c) end-to-end benchmark on sweet workloads showing ≥ 10% p50 improvement vs llhttp path (not a microbench), (d) zero known crashes over the fuzz corpus.
> 2.3. The parser contract SHALL add, regardless of implementation: chunked transfer-encoding decoding (incremental), Content-Length framing, trailer handling, obs-fold policy (reject by default; RFC 9112 §7.1), header count/size limits, strict method/target grammar, case-insensitive header names, and the smuggling defenses of RFC 9112 §11.2 (reject requests with both Content-Length and Transfer-Encoding; reject CL-variants/CL-TE confusions; uniform handling of whitespace delimiters).
> 2.4. New correctness properties (extend design.md's property list):
> - **P-S1:** any request with both CL and TE is rejected 400.
> - **P-S2:** any duplicate/differing Content-Length values are rejected 400.
> - **P-S3:** header parsing is total (no panic/no OOB) for arbitrary input (fuzz-asserted).
> - **P-S4:** obs-fold rejected unless configured; CR/LF bare violations rejected.
> 2.5. Parser FFI-cost note: llhttp is callback-based; per-header callbacks cross FFI. Budget: batch header retrieval (llhttp stores into user-provided buffer; retrieve once per message) to keep FFI crossings per request ≤ ~5 [est.]; measure in E1.

> **S3 — Component 12 (master HTTP client): reconcile.**
> 3.1. Component 12's `DnsResolver` (thread_pool + single-IP cache) is replaced by a pointer to the client spec's `DNSResolver` (c-ares + TTL/LRU/negative/stale-while-revalidate + multi-address). Its `ConnectionPool` gains the origin key (A1). Its request/response models defer to the enhancement spec's richer Request/Response (builder, streaming).
> 3.2. Component 12's sync-API story is upgraded to A8's completion-slot mechanism (its current `submit_write`/`submit_read` sketch blocks implicitly).

> **S4 — Component 13+ / roadmap: h2 borrow + h3 horizon.**
> 4.1. Add **nghttp2 (MIT)** to the roadmap's V1/V2 library table for HTTP/2 (client + server) — it is missing today.
> 4.2. HTTP/3 stays V3 via ngtcp2+nghttp3 (MIT, audited) or MsQuic (MIT); quiche (BSD-2 + BoringSSL, foreign event loop) is the least ergonomic fit. No h3 before G-QUIC spike (E5).
> 4.3. Req R3.4 (server push) in the client spec is amended by A3.2; the master framework's server never *sends* push (no requirement exists — keep it that way).

> **S5 — Master Req 23.6 (graceful drain): three-phase specification.**
> 5.1. Phase 1 (stop accepting): all listeners closed (each per-core reuseport socket); reactor stops re-arming multishot accept.
> 5.2. Phase 2 (drain): stop reading new requests on open connections (Seastar "told to stop reading"); in-flight requests complete with their normal responses; h1 responses carry `Connection: close`; h2 sends GOAWAY (graceful, new-streams-forbidden) — mirrors client-side R3.6 handling.
> 5.3. Phase 3 (deadline): after `drain_deadline` (default 30 s [est., Envoy-class]), remaining connections are aborted (RST); hijacked/WS/SSE connections receive a notification frame/message and are then force-closed after their own (shorter) grace — Go precedent: `Shutdown` never waits on hijacked conns.
> 5.4. THE shutdown sequence SHALL, after Phase 3, wait for the logger Flusher drain (R5 Req 11.5) before process exit.
> 5.5. Properties: no request accepted before Phase 1 is unanswered unless it exceeds `drain_deadline`; zero responses are written after Phase 3 begins for aborted conns; idempotent double-shutdown.

### 3.3 Implementation-status corrections the amendments imply (for the implementer)

| # | File | Observation | Amendment |
|---|---|---|---|
| I1 | `src/sweet/client/pool.mojo` | pool keyed by `HostPort` (no scheme/proxy) | A1 |
| I2 | `src/sweet/client/dns.mojo` | cache structure exists (TTL/LRU/negative) but **no resolver backend** is wired (fallback entry appended unconditionally) | A5.4 |
| I3 | `src/sweet/client/retry.mojo` | `jittered_delay_ms` is deterministic, not random; no budget | A6.1, A6.2 |
| I4 | `src/sweet/client/config.mojo` | `enable_pipelining` exists (good) but no trust flag; timeouts lack tls/response-header knobs | A2.2, A4.1 |
| I5 | `src/sweet/client/protocol.mojo` | `ProtocolHandler`/`HTTP1Pipeline`/`HTTP2Multiplexer` skeletons exist as `Copyable` structs — protocol logic unimplemented (expected; tasks 3–4 unchecked) | A2/A3 gate their sequencing |
| I6 | `src/sweet/server/http.mojo` | llhttp-based, parses only method+version, path hardcoded "/" (comment: "until llhttp path extraction is added") | S2.1 is the current path; finish llhttp slice before any V2 talk |
| I7 | `src/sweet/server/tcp.mojo` | libuv, **one active client at a time** ("Week 2 server"), per-read `UnsafePointer.alloc` + free — no arena, no multishot | S1.2/S1.3 define the V1.1 target shape |
| I8 | `src/sweet/http/parser.mojo` | stub (comment only) | becomes the `HttpParser` trait home (S2.1) |

---

## 4. Risk register

| ID | Risk | Severity | Evidence/basis | Mitigation |
|---|---|---|---|---|
| R-T1 | Native parser V2 ships without fuzz/verification and repeats http_parser/uWS history (CVE-2021-45945-class bugs) | Critical (if ungated) | llhttp README ("unmaintainable"); uWS CVE; Envoy #21245 | G-PARSE gate (S2.2); keep llhttp as fallback impl behind trait even after V2 ships (Envoy transition pattern) |
| R-T2 | Pipelining implemented early drags on complexity (retry-on-close semantics, trust) and gets enabled by users | High | FF54 removal; Chromium design doc; Undici default=1 + trust warning | A2: default off, deferred task order, trust flag, RFC 9112 guards |
| R-T3 | Sync API blocks a reactor core (hangs all connections on that core) | Critical (if shipped) | tokio `block_in_place` panics on current-thread runtime; sweet cores are current-thread runtimes | A8: completion-slot parking; forbidden-shim rule; test with 2+ concurrent sync calls per core |
| R-T4 | io_uring buffer freed before CQE (lifetime trap) → use-after-free under load | Critical | liburing `io_uring.7` lifetime rules; useful_info.md trap | INV-R1 (S1.3); provided-buffer ring (kernel hands out buffers) removes most hand-managed buffers |
| R-T5 | SQPOLL enabled by default burns a core and confuses shared-host deployments | Medium | `io_uring_setup.2` (poll thread, NEED_WAKEUP path) | default off; opt-in config; DEFER_TASKRUN default |
| R-T6 | Kernel feature drift: sweet targets Linux 7.0 (per useful_info) but real deployments span 5.15–6.x | Medium | version-gate table (F8) | runtime feature probe + graceful degrade + epoll fallback; document minimum supported kernel |
| R-T7 | h2 HPACK implementation bug (if built natively) → state-machine corruption/DoS | High | HPACK dynamic table + Huffman complexity; Node h2 stalled partly due to complexity (Nearform note) | S4.1: borrow nghttp2; native only behind G-H2 |
| R-T8 | Retry storm against a failing upstream (no budget) amplifies outages | High | Finagle/Envoy budget defaults (20%) | A6.2 retry budget |
| R-T9 | DNS negative cache pinning NXDOMAIN during transient outage | Medium | RFC 2308 negative TTL semantics | A5.2 cap ≤ 5 min; stale-while-revalidate |
| R-T10 | Pool reuse across proxy/TLS boundaries (origin key too weak) | Medium | Go connectMethodKey includes proxy+scheme+onlyH1 | A1 origin key |
| R-T11 | Drain leaves WS/SSE clients hanging or drops in-flight requests | Medium | Go Shutdown does not wait for hijacked | S5.3 explicit WS/SSE notification + shorter grace |
| R-T12 | Mojo 1.2.0 vocabulary drift in specs (StringRef etc.) causes implementation churn | Low-Medium | R1 §1.6 (StringSpan immutable; alloc(Layout)) | S1.6: sweep Components 1–2 wording when migrating |
| R-T13 | 0-RTT TLS replay (when TLS story lands) silently replays POSTs | Low-Medium (V2+) | TLS 1.3 0-RTT semantics (RFC 8446 §8); retry+0-RTT compound | default disable 0-RTT for non-idempotent requests; note in TLS spec |
| R-T14 | Spec's 36+ properties untestable as written for parser (chunked/CL missing) | Medium | design.md L1490–1643 sketch gaps | S2.3/S2.4: parser contract + P-S1..S4 |

---

## 5. Open questions & experiments

**E1 — llhttp vs native SIMD parser on sweet's workload (gate G-PARSE input).**
Method: implement the trait with (a) llhttp and (b) a native Mojo SIMD parser (the design's algorithm, amended per S2.3); drive both with sweet's realistic corpus (mix: 70% small JSON API reqs ~600 B, 20% chunked uploads, 10% header-heavy ~20 headers); measure end-to-end p50/p99 request latency and per-request FFI callback count for (a). **Expected [est.]:** parse-only microbench delta 2–5× favoring SIMD; end-to-end delta < 10% until syscalls are removed — which is why the gate is end-to-end. Decision rule: V2 ships only if (b) ≥ 10% p50 end-to-end AND fuzz-clean.

**E2 — io_uring multishot recv + provided buffers vs per-conn recv on 5.19+/6.0+ kernels.**
Method: echo-style loop with (a) per-connection recv SQEs, (b) multishot recv + buffer ring; 10k conns, 8 KiB messages; measure CPU/req and memory overhead. **Expected [est.]:** (b) fewer SQEs in flight → lower kernel memory; similar or better CPU; validate `bgid` recycling against INV-R1 under artificial delays (worst case for lifetime bugs).

**E3 — SQPOLL on/off at realistic load.**
Method: sweet hello-world on io_uring, SQPOLL on vs off vs DEFER_TASKRUN, 1 and 4 cores. **Expected [est.]:** SQPOLL wins ~5–15% p50 when a core is free; loses on 1-core shared deployments. Feeds the config default.

**E4 — Sync-API bridging cost.**
Method: sync GET via completion-slot parking vs async equivalent; measure added latency (park/unpark) under 1k concurrent sync callers. **Expected [est.]:** +2–10 µs per request (futex round trip); confirm no reactor-core stall (core p99 unchanged). Gate for A8.

**E5 — QUIC stack spike (V3 gate G-QUIC).**
Method: bind ngtcp2+nghttp3 from Mojo (minimal client GET over QUIC to a local server); record FFI surface size and loop-integration friction (quiche's "app provides event loop" vs MsQuic's full API). Output: go/no-go and library choice for V3.

**E6 — Drain soak.**
Method: S5 three-phase drain under 5k live conns (mix h1 keep-alive, streaming, WS); assert: zero unanswered accepted requests, drain completes < deadline, Flusher drains post-abort. Feeds `drain_deadline` default.

**E7 — Happy Eyeballs vs sequential connect on real DNS skew.**
Method: dual-stack lab host with AAAA-first policy and induced IPv6 blackhole; measure connect-completion time with/without RFC 8305 delays (50 ms resolution / 250 ms attempt). **Expected [measured by RFC]:** 8305 recovers in ~250 ms vs SYN-retry timeout (~1 s+). Validates A5.1 constants on sweet's stack.

**Open question for the language team / follow-up agents:**
1. Does Mojo 1.2.0 expose a non-blocking completion-park primitive (futex/condvar) suitable for A8's completion slots, or should slots be built on `std.atomic` + syscall futex via FFI? (R1's roadmap check: first-class async is Phase 2 🚧 — the reactor boundary stays FFI for now.)
2. The parser-trait seam for the *client* (response parsing) vs *server* (request parsing): llhttp covers both modes (`HTTP_REQUEST`/`HTTP_RESPONSE`); confirm vendored llhttp version supports both and carries no CVEs at the pinned version (vendor audit task).
3. Confirm `vendor/` llhttp build config (makefile) supports static linking into sweet's AOT binary without pulling Node-specific compile flags.

---

*Report ends. No files under `.kiro/`, `src/`, or other `docs/` content were modified; this report is the only file written. All external citations accessed 2026-11-28; quotes verified against fetched primary text (RFC 9110 §9.2.1–9.2.2 and RFC 9112 §9.3.2/9.4 fetched verbatim via rfc-editor.org; Go sources via raw.githubusercontent.com/golang/go; reqwest/hyper-util/liburing/Finagle/quiche/picohttpparser/uWS via raw.githubusercontent.com; liburing man pages via axboe/liburing `man/`).*
