# Mojo HTTP Server: Specification Volume 2 (Draft)

*Companion to Volume 1. References such as V1 6.6 point to sections of Volume 1. Pseudocode is illustrative, and every Mojo-specific assumption is tagged **\[VERIFY\]** and collected in Appendix D.*

## 0. Scope, map and build order

Volume 1 specified the core: bytes, connections, engines, the handler contract, the Express-parity middleware and basic operations. Volume 2 covers what separates a server that works from a platform you can run for years: protocol extensions, the auth primitives your service actually needs, platform services, runtime internals, an operations playbook, and the framework surface developers touch.

| Part | Topic | Priority for an auth API |
| --- | --- | --- |
| A | Protocol extensions: SSE, WebSocket, uploads, static files, HTTP/2, HTTP/3, TLS | A.3 uploads P1; the rest P2 to P3 |
| B | Auth platform: token validation, password hashing, sessions, API keys, request signing, abuse defense | **P0** |
| C | Platform services: multi-tenancy, API lifecycle, outbound client and SSRF, async operations, caching | C.3 outbound client P0; the rest P1 |
| D | Runtime internals: memory, queues, timers, epoll, io\_uring, TCP tuning | P0 for the engine |
| E | Operations: latency playbook, deploys, capacity, runbooks, alerts, kill switches, releases | P0 |
| F | Framework: developer API, validation, test kit, secure defaults, audit log | P1 |

**Recommended build order for you:** finish V1 milestones M0 to M3, then Part B and C.3 (they are what your auth service lives on), then Part D as you tune the engine, then Part E before any production traffic, then Part F as the public API stabilizes. Part A is deliberately last: SSE, WebSocket and HTTP/2 are expensive to get right and can sit behind your edge proxy for a long time.

**Conventions.** Requirement IDs use a part prefix (`EXT-` for Part A, `AUTH-`, `PLAT-`, `INT-`, `OPS-`, `FW-`, `AUD-`). MUST, SHOULD and MAY follow RFC 2119. Every MUST gets a conformance test with the same ID (V1 section 14).

## A. Protocol extensions

Volume 1 ignores `Upgrade` entirely (V1 4.1). From here on, upgrades are available only on **routes that explicitly opt in** (WebSocket), never globally. `Upgrade: h2c` remains ignored everywhere.

### A.1 Server-Sent Events (SSE)

SSE is a long-lived HTTP response carrying a text event stream. It is the simplest correct choice for one-way push (notifications, progress, live dashboards).

**Wire format.** `Content-Type: text/event-stream`, UTF-8 only. An event is lines of `id:`, `event:`, `data:` and `retry:`, terminated by a blank line. A line starting with `:` is a comment (used for heartbeats).

- **EXT-SSE-01** Response headers: `Content-Type: text/event-stream`, `Cache-Control: no-store`, and `X-Accel-Buffering: no` (nginx honors it; document the equivalent for Caddy’s flush interval and any CDN). Compression is off by default (V1 L3-GZ-06); if enabled it must flush after every event.
- **EXT-SSE-02** **Heartbeat:** send a comment line (`: ping`) every 15 to 25 s. It keeps intermediaries from idle-closing the stream and surfaces dead clients through write errors (combined with `TCP_USER_TIMEOUT`, V1 2.1).
- **EXT-SSE-03** **Resume:** honor `Last-Event-ID`. Each stream keeps a bounded replay ring (N events or T seconds). If the requested id is older than the ring, send a `resync` event telling the client to refetch full state, rather than silently skipping events.
- **EXT-SSE-04** **Slow consumers:** each connection has a bounded output queue (default 256 KiB or 1000 events). On overflow, either coalesce by key (latest value wins, for state-like data), drop oldest, or disconnect after sending an `overflow` event. The policy is per stream and explicit. A slow client never blocks the publisher.
- **EXT-SSE-05** **Limits:** max streams per principal (default 5), per IP, and total; max lifetime 1 h, after which the server closes with a jittered `retry:` value so clients reconnect and rebalance. `handler_timeout` does not apply; `stream_max_lifetime` replaces it.
- **EXT-SSE-06** **Auth:** validate at connect and close the stream when the token expires, after sending an `auth_expired` event. `EventSource` in browsers cannot set custom headers, so it is limited to cookies or URL parameters. Never put long-lived tokens in a URL (they leak into logs and referrers): use a **single-use, short-lived ticket** (30 s, bound to the principal and route) obtained from an authenticated call, passed in the query string and consumed on first use.
- **EXT-SSE-07** **Drain:** on SIGTERM send a `reconnect` event, then close. Spread closes across the drain window (for example 10% per second) to avoid a thundering reconnect.
- **EXT-SSE-08** **Fan-out without copies:** a published event is serialized once into an immutable, reference-counted buffer. Each subscribed connection holds a reference and an offset, so memory per additional subscriber is a few words, not the event size. Account the buffer against the global memory budget until the last reference drops.
- **Browser limit worth knowing:** over HTTP/1.1, browsers allow only about 6 connections per origin, so each open stream consumes one of them. HTTP/2 raises this to roughly 100 streams, which is a practical reason to terminate HTTP/2 at the edge and let SSE-heavy apps benefit.

### A.2 WebSocket (RFC 6455)

Use WebSocket only for true bidirectional, low-latency traffic. For one-way push prefer SSE.

**Handshake**

- **EXT-WS-01** Request must be `GET`, HTTP/1.1, no body, `Connection` containing `Upgrade`, `Upgrade: websocket`, `Sec-WebSocket-Version: 13` (otherwise 426 with `Sec-WebSocket-Version: 13`), and a `Sec-WebSocket-Key` that decodes to exactly 16 bytes. Duplicate `Upgrade` or key headers are 400.
- **EXT-WS-02** `Sec-WebSocket-Accept` is base64 of SHA-1 over the key concatenated with the fixed GUID `258EAFA5-E914-47DA-95CA-C5AB0DC85B11`. Reply `101 Switching Protocols`.
- **EXT-WS-03** **Origin check is mandatory** on browser-facing routes and uses the same exact-match allowlist as CORS (V1 L3-CORS-01). Browsers do not apply the same-origin policy or CORS to WebSockets, so without this check any website can open an authenticated socket to your API using the visitor’s cookies (cross-site WebSocket hijacking).
- **EXT-WS-04** Subprotocols are negotiated against a route allowlist (token syntax validated). Extensions are none by default (see EXT-WS-12).
- **EXT-WS-05** Auth happens at the handshake, before the 101: cookie, short-lived ticket (see EXT-SSE-06), or `Authorization` for non-browser clients. Re-check expiry mid-session and close with 1008.

**Framing rules (all enforced, all tested with the Autobahn suite)**

| Rule | Violation response |
| --- | --- |
| Client frames MUST be masked; server frames MUST NOT be | Close 1002 |
| RSV bits zero unless a negotiated extension defines them | Close 1002 |
| Control frames (close, ping, pong) at most 125 bytes and never fragmented | Close 1002 |
| Payload length uses the minimal encoding; 64-bit length has its top bit clear | Close 1002 |
| Unknown opcode | Close 1002 |
| Fragmented messages: continuation frames only after a start frame; control frames may interleave | Close 1002 |
| Message larger than `max_message_bytes` (default 1 MiB), checked as fragments arrive | Close 1009 |
| Text message that is not valid UTF-8 (validated incrementally, also across fragments) | Close 1007 |

- **EXT-WS-06** Unmasking is a SIMD XOR over 8, 16 or 32 bytes at a time, in place in the read buffer.
- **EXT-WS-07** **Close handshake:** send a Close frame with a code, wait up to 5 s for the peer’s Close, then close TCP. Codes the server uses: 1000 normal, 1001 going away (shutdown), 1002 protocol error, 1003 unsupported data, 1007 invalid payload, 1008 policy violation (rate limit, auth), 1009 too big, 1011 internal error, 1012 service restart, 1013 try again later (overload shed). 1005 and 1006 are never sent on the wire. Reason text is at most 123 bytes.
- **EXT-WS-08** **Liveness:** ping every 25 s; if nothing (pong or any frame) arrives within two intervals, close. Answer incoming pings with the same payload promptly, even under backlog.
- **EXT-WS-09** **Backpressure:** bounded output queue per connection (same policy options as EXT-SSE-04). When the application’s inbound message queue is full, stop reading the socket so TCP pushes back on the sender.
- **EXT-WS-10** **Per-connection message limits:** a token bucket for messages per second and bytes per second; exceeding it closes with 1008. Max sockets per principal and per IP; max lifetime with a jittered reconnect hint.
- **EXT-WS-11** **Serialize once:** server-to-client frames are unmasked, so a broadcast frame is byte-identical for every recipient. Build it once in a shared immutable buffer and queue a reference per connection (same mechanism as EXT-SSE-08). This is a structural advantage over client-masked traffic.
- **EXT-WS-12** `permessage-deflate` (RFC 7692) is **off by default**. Each connection’s compressor and decompressor contexts can cost hundreds of KiB, and compressing mixed secret and attacker data has BREACH-style risk (V1 8.3). If enabled: `server_no_context_takeover`, window bits at most 10 to 12, pooled contexts, and a cap on concurrent compressed connections.

**Runtime model**

- A new connection state `Upgraded` is added to the V1 state machine (V1 3.4). After the 101 the HTTP parser is out of the picture; invariants I-1 through I-11 still apply, and buffers remain bounded.
- Handlers implement `on_open`, `on_message`, `on_close`. Messages from one connection are delivered serially and in order, on the worker pool, never on the I/O loop. Slow handlers cause backpressure, not unbounded queues.
- **Drain:** close with 1012 or 1001, staggered over the drain window, with a jittered reconnect delay hint in the application protocol.
- Load-shed rule: when degradation level is 3 or higher (V1 8.6), new upgrades are refused with 503.

### A.3 Uploads: multipart and streaming bodies

Uploads are where memory limits, disk, security and slow clients all meet. Opt-in per route (V1 4.3: limits rise only by explicit opt-in).

**Multipart parser**

- **EXT-UP-01** Streaming state machine, never buffering a whole part. The boundary comes from the `Content-Type` parameter (1 to 70 characters, quoted form handled); a missing or oversized boundary is 400. Boundary search uses a fast substring search over the stream, carrying `boundary_length - 1` bytes across chunk edges.
- **EXT-UP-02** Limits: max parts 100; part header block 8 KiB; non-file field value 64 KiB; file size per route (explicit); total body per route; field and file name length 255 bytes. Exceeding any aborts with 413 (or 400 for structure errors) and a lingering close.
- **EXT-UP-03** **Never use the client’s filename as a path.** The server generates the storage name (a random ULID). The original name is kept only as metadata after Unicode normalization (NFC), removal of control characters and path separators, and truncation. Both `filename` and the RFC 8187 `filename*` form are parsed; if both exist, `filename*` wins.
- **EXT-UP-04** The part’s `Content-Type` is the client’s claim and is not trusted. Sniff the first bytes against a small magic-number table and enforce a per-route allowlist of actual types. Mismatch is 415.
- **EXT-UP-05** **Serving uploads back:** `Content-Disposition: attachment` plus `X-Content-Type-Options: nosniff`, and preferably from a separate registrable domain so uploaded HTML or SVG can never run with your cookies.

**Storage and flow control**

- **EXT-UP-06** Stream to a temporary file on the same filesystem as the final location (`O_TMPFILE` then `linkat`, or a temp name then atomic `rename`), so a crash never leaves a partial file under a final name. A startup sweep and TTL remove orphaned temp files. Per-request and per-principal disk quotas apply.
- **EXT-UP-07** **File writes never run on the I/O loop.** They run on the worker pool (or through io\_uring). The socket is read only as fast as the sink drains, in bounded chunks (64 KiB), so a slow disk becomes TCP backpressure instead of memory growth.
- **EXT-UP-08** Integrity: compute SHA-256 while streaming. If the request carries `Content-Digest` (RFC 9530), a mismatch is rejected with a 4xx. The digest is stored with the file.
- **EXT-UP-09** **Scanning and transformation** (antivirus, image resizing, document parsing) never run in the server process. They run out-of-process under cgroup limits and timeouts. Image processing enforces pixel-count limits to stop decompression bombs.
- **EXT-UP-10** The `100-continue` precheck in V1 L2-EXPECT-01 applies: authenticate, rate-limit and check Content-Length against the route limit before inviting the body.
- **EXT-UP-11** Recommended pattern for large files: the API issues a **pre-signed URL** to object storage and the client uploads directly, bypassing your server. Keep in-server uploads for small and medium files.
- **EXT-UP-12** Optional resumable uploads (the tus protocol or the IETF resumable-upload draft): `HEAD` reports the current offset, `PATCH` appends with an offset check, and a mismatched offset gets 409. Track the draft’s status before committing to a header set. \[VERIFY\]

### A.4 Static file serving

Not a CDN replacement, but needed for docs, an admin UI, or small deployments.

- **EXT-STATIC-01** **Path safety by construction:** resolve with `openat2` using `RESOLVE_BENEATH` (and `RESOLVE_NO_MAGICLINKS`, and `RESOLVE_NO_SYMLINKS` by default) relative to a root directory fd (Linux 5.6+). This removes traversal and symlink-escape races that userspace prefix checks (`realpath` then compare) cannot, because the check and the open are one atomic step. Fallback for older kernels is documented as weaker. \[VERIFY FFI struct for open\_how\]
- **EXT-STATIC-02** Only GET and HEAD. Dotfiles (`.git`, `.env`) are denied by default. No directory listings. Paths over 4096 bytes are 414.
- **EXT-STATIC-03** **ETags come from content, not inode and mtime.** An ETag derived from inode and modification time differs between instances serving identical files, so behind a load balancer revalidation (`If-None-Match`) misses and caches thrash. Use a content hash (computed at startup or on first request, cached), strong for identity and a distinct value per precompressed variant.
- **EXT-STATIC-04** Caching headers: fingerprinted assets get `Cache-Control: public, max-age=31536000, immutable`; HTML gets `no-cache` (always revalidate); everything else a short default.
- **EXT-STATIC-05** **Precompressed sidecars:** if `index.js.br` or `.gz` exists and the client accepts it, serve it with `Content-Encoding` and `Vary: Accept-Encoding`. No on-the-fly compression for static content.
- **EXT-STATIC-06** Delivery: large files via `sendfile` (V1 L1-OUT-02); small files from a bounded in-memory LRU cache. Cache stat results for 1 to 5 s so a hot path does not call `stat` per request, and invalidate on change. File reads never run on the I/O loop.
- **EXT-STATIC-07** Range requests follow V1 L3-COND-04 (single range only).
- **EXT-STATIC-08** Content types come from a compiled-in extension table, default `application/octet-stream`, with `charset=utf-8` for text types, and `X-Content-Type-Options: nosniff` always.
- **EXT-STATIC-09** SPA fallback serves `index.html` only for GET requests that accept `text/html` and have no file extension. Missing assets with an extension are real 404s (otherwise a deploy mistake returns HTML to a script tag and fails mysteriously).
- **EXT-STATIC-10** Case-insensitive filesystems (macOS dev machines) can mask case-mismatch bugs that appear on Linux in production. CI runs the static tests on Linux.

### A.5 HTTP/2 (optional, later; default is to terminate it at the edge)

This section specifies how the server would speak HTTP/2 so the design leaves room for it. Implementing it is a large, attack-prone surface; the default deployment keeps HTTP/2 and HTTP/3 at Caddy or Envoy and speaks HTTP/1.1 to the origin.

**Entry.** Over TLS via ALPN `h2`. On cleartext, only on internal listeners configured for **prior knowledge** (an edge proxy that is known to speak h2c), detected by the 24-byte client preface (`PRI * HTTP/2.0`, blank line, `SM`, blank line). The HTTP/1.1 `Upgrade: h2c` path stays ignored (V1 4.1).

**Frame layer**

- **EXT-H2-01** Every frame has a 9-byte header: 24-bit length, 8-bit type, 8-bit flags, 1 reserved bit plus a 31-bit stream id. Types: DATA 0, HEADERS 1, PRIORITY 2, RST\_STREAM 3, SETTINGS 4, PUSH\_PROMISE 5, PING 6, GOAWAY 7, WINDOW\_UPDATE 8, CONTINUATION 9.
- **EXT-H2-02** Frames longer than our advertised max frame size (16384 by default) are a connection error (FRAME\_SIZE\_ERROR). Unknown frame types are ignored, **except** while a header block is open (only CONTINUATION may follow). Client stream ids must be odd and strictly increasing. Frames on stream 0 must be of connection-level types.
- **EXT-H2-03** Settings we advertise: `HEADER_TABLE_SIZE` 4096; `ENABLE_PUSH` 0 (server push is effectively dead); `MAX_CONCURRENT_STREAMS` 100 (lowered dynamically under degradation level 2 or higher, V1 8.6); `INITIAL_WINDOW_SIZE` 65535 default, raised only after measuring memory cost; `MAX_FRAME_SIZE` 16384; `MAX_HEADER_LIST_SIZE` 16 KiB (advisory to clients, **enforced** regardless). A SETTINGS frame must be acknowledged; no ACK within 10 s gives GOAWAY with SETTINGS\_TIMEOUT.

**Header compression (HPACK)**

- **EXT-H2-04** The dynamic table is bounded by the negotiated size; an entry costs name length plus value length plus 32 bytes. Integer decoding is overflow-checked; Huffman decoding is bounded by the remaining header-list budget.
- **EXT-H2-05** The decoded header list is measured as you decode (sum of name, value and 32 per field) and aborted the moment it exceeds the limit. Never decode first and measure after: that is the HPACK bomb.
- **EXT-H2-06** The compression context is shared by the whole connection. If a header block fails to decode, the context is corrupt for every stream, so the response is a **connection** error (COMPRESSION\_ERROR), not a stream error. A header block that decodes fine but is rejected for policy reasons must still be fully decoded to keep the table in sync.
- **EXT-H2-07** Request validation: pseudo-headers `:method`, `:scheme`, `:path`, `:authority` present and before regular headers; names lowercase (uppercase is malformed); connection-specific headers (`Connection`, `Keep-Alive`, `Proxy-Connection`, `Transfer-Encoding`, `Upgrade`) are malformed; `TE` only with `trailers`; `:authority` and `Host` must agree; `Content-Length` must equal the sum of DATA payloads; multiple `Cookie` fields are joined with ` ;  ` before reaching the handler.
- Decoded strings are materialized in a per-stream decode arena (Huffman output cannot point into the network buffer). They remain valid until the handler returns, so invariant I-6 holds, but I-7 (zero allocation) becomes zero allocation from pools.

**Streams and flow control**

- **EXT-H2-08** Stream states follow RFC 9113 (idle, open, half-closed in each direction, closed). A stream error becomes RST\_STREAM; a connection error becomes GOAWAY. Frames for recently closed streams are tolerated for a bounded window using a bounded set of recent ids, then treated as a protocol error. Never keep per-stream state for closed streams.
- **EXT-H2-09** Flow control: the receiver sends WINDOW\_UPDATE only after consuming at least half the window (avoids silly-window storms). A window that would exceed 2^31-1 is FLOW\_CONTROL\_ERROR. We never send DATA beyond the peer’s window; per-stream buffering is bounded by that window and a per-connection total cap.
- **EXT-H2-10** Scheduling uses the RFC 9218 `Priority` header (urgency 0 to 7 and the incremental flag) with weighted round-robin. The old RFC 7540 priority tree is not implemented; PRIORITY frames are parsed, counted and ignored.
- **EXT-H2-11** Each stream maps to one handler invocation with its own Context. RST\_STREAM sets that stream’s cancel token (V1 5.3). Handler contract and middleware are unchanged.

**Abuse resistance (each row has a test)**

| Attack | Mechanism | Required defense |
| --- | --- | --- |
| Rapid Reset (2023) | Open a stream, reset it immediately, repeat; the concurrent-stream cap never binds | Rate-limit streams **started** per connection per window; track the reset-to-open ratio; count canceled streams as in-flight work until their handler acknowledges cancel; breach gives GOAWAY with ENHANCE\_YOUR\_CALM |
| CONTINUATION flood (2024) | Endless CONTINUATION frames without END\_HEADERS | Cap total header-block bytes (compressed and decoded), cap frame count, add a time limit; never hand a request to the app before END\_HEADERS; breach closes the connection |
| HPACK bomb | Tiny compressed block expands enormously | EXT-H2-05, enforced during decode |
| Control-frame floods (PING, SETTINGS, empty DATA, WINDOW\_UPDATE, RST\_STREAM, PRIORITY) | Each elicits a response or burns CPU | A leaky-bucket budget of frames per second and per payload byte; a **bounded** queue of pending outbound control frames; closing the connection when exceeded |
| Data dribble and slow read | Client sets a tiny window and requests big responses, forcing buffering | Never buffer beyond the peer window; per-stream write stall timeout; close when a window stays at zero beyond 30 s |
| Many tiny DATA frames | 1-byte frames burn per-frame overhead | Frames-per-second budget; reject zero-length DATA without END\_STREAM beyond a small count |

- **EXT-H2-12** **Graceful shutdown uses two GOAWAYs:** first with last-stream-id 2^31-1 plus a PING; after the PING returns (about one RTT), a second GOAWAY with the real last-stream-id. This lets requests already in flight complete without being rejected.
- **EXT-H2-13** Idle connections send PING every 30 s of inactivity to check liveness. Handshake budget: preface plus first SETTINGS within 10 s.
- Metrics: `h2_streams_active`, `h2_rst_received_total{code}`, `h2_goaway_sent_total{reason}`, `h2_frames_total{type}`, `h2_hpack_table_bytes`, `h2_window_stalled_seconds`.
- Testing: h2spec, nghttp2 and curl interop, a Rapid Reset harness, and frame-level fuzzing in the simulation harness (V1 section 14).

### A.6 HTTP/3 and QUIC: edge only, with origin-side consequences

QUIC means a user-space transport over UDP with integrated TLS 1.3. Implementing it is out of scope. Even with an edge doing it, three things reach your origin:

- **EXT-H3-01 (0-RTT replay):** early-data requests can be replayed by an attacker. A trusted proxy marks them with `Early-Data: 1`. The origin MUST answer **425 Too Early** to any non-idempotent request carrying that header (RFC 8470). This also applies to TLS 1.3 0-RTT over TCP.
- **EXT-H3-02 (connection migration):** a client’s IP can change mid-connection. Do not bind sessions or tokens to a source IP; key limiters and anomaly detection on principals, with IP as one signal among several.
- **EXT-H3-03:** `Alt-Svc` advertisement belongs to the edge. The origin does not emit it.

### A.7 In-process TLS (optional)

Only when no edge is available, when mutual TLS to the origin is required, or when kernel TLS offload matters. Never implement cryptography yourself: bind a maintained library (OpenSSL, BoringSSL or a Rust TLS library through a C interface). \[VERIFY\]

- **EXT-TLS-01** Policy: TLS 1.2 minimum (1.3 only for new internal services), AEAD cipher suites only, no renegotiation, ALPN offering `h2` and `http/1.1`, SNI-based certificate selection. Prefer ECDSA P-256 certificates: handshake signing is much cheaper than RSA.
- **EXT-TLS-02** Handshakes are CPU-heavy and run on the worker pool, never on the I/O loop. Cap concurrent handshakes and rate-limit handshakes per IP, since handshake floods are a cheap DoS.
- **EXT-TLS-03** Session tickets: rotate keys at least daily and **share ticket keys across all instances**; otherwise resumption fails behind a load balancer, and a long-lived key weakens forward secrecy.
- **EXT-TLS-04** Certificates reload on SIGHUP without dropping connections: new handshakes use the new certificate, existing connections continue. Export `tls_cert_expiry_seconds` and alert at 14 and 7 days. OCSP stapling is losing relevance as some CAs retire OCSP; follow your CA’s current guidance.
- **EXT-TLS-05** Kernel TLS (kTLS) hands session keys to the kernel after the handshake so `sendfile` works over TLS and copies disappear. \[VERIFY kernel and library support\]
- **EXT-TLS-06** Mutual TLS: validate the client chain, check revocation, and map subject or SAN to a principal through a configured rule, never by string matching on the whole subject.
- **EXT-TLS-07** 0-RTT is disabled by default; if enabled, EXT-H3-01 applies. Metrics: handshake duration, handshake failures by reason, resumption ratio.

## B. Auth platform primitives

Your service is an authentication service, so these are the highest-priority parts of this volume. Auth endpoints are also the most attacked and the most expensive per request, which changes how every earlier mechanism (rate limiting, overload shedding, memory budgets) must be tuned.

### B.1 Token validation (JWT and bearer tokens)

- **AUTH-JWT-01** **Algorithms come from configuration, never from the token.** Each issuer or key has an allowlist (for example `EdDSA`, `ES256`, `RS256`). The `alg` header is only compared against the key’s configured algorithm. `none` is always rejected. Key objects are typed so a public key can never be used as an HMAC secret (the RS256/HS256 confusion attack).
- **AUTH-JWT-02** Required checks: `iss` matches an allowlisted issuer exactly; `aud` contains this service; `exp` is present and in the future; `nbf` and `iat` are sane; `sub` is present. Clock-skew leeway at most 60 s (configurable). Reject tokens whose lifetime (`exp` minus `iat`) exceeds the policy maximum (default 24 h).
- **AUTH-JWT-03** **Header hardening:** reject `jku`, `jwk`, `x5u` and `x5c` (attacker-supplied key material or URLs). `kid` is only a lookup key: charset-restricted, at most 64 bytes, and never used in a file path, SQL query or URL. Unknown `crit` parameters reject the token. Check `typ` (for example `at+jwt` per RFC 9068) so an ID token cannot be replayed as an access token.
- **AUTH-JWT-04** Parsing limits: whole token at most 8 KiB; strict base64url; JSON header and payload obey the V1 L3-JSON-03 limits; compact serialization only.
- **AUTH-JWT-05** **Key set (JWKS) management:** cache per issuer; TTL from `Cache-Control` clamped to 1 minute to 24 hours; fetches go through the outbound client with SSRF protection and strict timeouts (C.3). Refresh is **single-flight** (one fetch in progress, everyone else waits or uses the stale set). An unknown `kid` triggers at most **one** forced refresh per issuer per 60 s, so an attacker cannot turn random `kid` values into a fetch storm. Keep stale keys usable for up to 24 h if the issuer is unreachable, and support rotation overlap.
- **AUTH-JWT-06** Verification is CPU work: run it on the worker pool. Cache successful verifications in a bounded LRU keyed by a hash of the token, with TTL `min(exp - now, 60 s)`, so hot tokens skip repeated signature checks. Cache entries die on a revocation event.
- **AUTH-JWT-07** **Revocation:** primary mechanism is short access tokens (5 to 15 minutes) with rotating refresh tokens (B.3). For immediate revocation keep a `jti` denylist and a per-user `tokens_valid_after` timestamp in Redis, read through a local cache; a miss policy of `fail_closed` for admin and sensitive routes and `fail_open` elsewhere, as in V1 L3-RL-05.
- **AUTH-JWT-08** `Authorization` parsing is strict: scheme matched case-insensitively, exactly one space, token68 characters only; more than one `Authorization` header is 400. Tokens are **never** accepted from query strings, except the single-use tickets of EXT-SSE-06. For opaque tokens, use introspection (RFC 7662) with a short cache.
- **AUTH-JWT-09** Output is a typed `Principal` (subject, tenant, scopes, session id, authentication time, authentication methods). Routes declare required scopes in code; the compiler turns them into both enforcement and the OpenAPI security requirements (V1 L3-DOC-01), so docs and enforcement cannot drift.
- **AUTH-JWT-10** Failures return 401 with a `WWW-Authenticate: Bearer` challenge carrying a generic `invalid_token` error. The precise internal reason (bad signature, wrong audience, expired) goes to the log with the request id, not to the client. Missing permission with a valid token is 403.
- **AUTH-JWT-11** Sender-constrained tokens (DPoP, RFC 9449, or certificate-bound tokens, RFC 8705) are a planned extension through the `cnf` claim; keep the Principal and the validation chain extensible for it.

### B.2 Password hashing and other CPU- and memory-hard work

The real denial-of-service surface of an auth service is the login endpoint itself. A memory-hard hash can cost tens of milliseconds of CPU and tens of MiB of memory per attempt, so 100 concurrent logins at 64 MiB each is 6.4 GB.

- **AUTH-PW-01** Argon2id (RFC 9106). Choose parameters so one hash takes roughly 50 to 250 ms on **production hardware** (benchmark it), starting from current OWASP guidance (for example 19 MiB, 2 iterations, parallelism 1, or 46 MiB with 1 iteration). \[VERIFY current OWASP numbers\] Parameters live in the stored PHC string; on successful login, transparently rehash if the parameters are outdated. Legacy bcrypt or scrypt hashes verify and migrate on login. An optional server-side pepper (HMAC with a key from a KMS, with a key id stored alongside) adds protection against database-only theft.
- **AUTH-PW-02** **Dedicated hashing pool**, with its own thread count and a **memory budget**: maximum concurrent hashes is `hash_memory_budget / memory_cost`. The queue is bounded with a short timeout; when no slot appears within 500 ms, return 503 with `Retry-After`. Hashing never runs on the I/O loop or the general pool, or logins would starve the rest of the API (and the reverse).
- **AUTH-PW-03** **Admission control before expensive work:** the auth-tier rate limits (V1 6.6) run first, then per-IP and global caps on in-flight hashes. Shed hash-bound requests at degradation level 2 or higher before anything else except P0 (V1 L3-OVL-04 puts login at P1; document the trade-off per deployment).
- **AUTH-PW-04** **No user enumeration:** unknown user and wrong password take the same code path, with a dummy hash computed against a fixed fake record, the same status and body, and the same failure accounting. Registration and password reset also give identical responses whether or not the address exists (‘if an account exists, an email was sent’).
- **AUTH-PW-05** Input rules: maximum password length 1024 bytes (reject, never truncate); NFKC normalization before hashing so the same password works across devices; minimum length 8 (NIST SP 800-63B) with no composition rules; check against a breached-password set (a local bloom filter or a k-anonymity lookup). If bcrypt is ever used, pre-hash to avoid its 72-byte truncation. Password fields are redacted by name in all logging (V1 L4-LOG-02).
- **AUTH-PW-06** Throttling uses **progressive delays and step-up challenges**, not hard lockouts: a hard lockout lets an attacker lock out any victim on demand. Per-account failure counters live in Redis with decay; the legitimate user is notified of repeated failures.
- **AUTH-PW-07** Reset flows: token of at least 128 random bits, single use, 15 to 30 minutes, stored server-side only as a hash; used or password-changed tokens die; all sessions are revoked on reset; the link comes from the canonical base URL (V1 L4-HOST-02); the reset page sends `Referrer-Policy: no-referrer` so the token never leaks.
- **AUTH-PW-08** Secrets in memory: password buffers are zeroized after use with a write the compiler cannot elide \[VERIFY in Mojo\], and sensitive routes get zero-on-release buffers and arenas (V1 L1-BUF-04).
- **AUTH-PW-09** Metrics: `password_hash_seconds`, `hash_pool_queue_delay_seconds`, `hash_pool_rejected_total`, `hash_memory_in_use_bytes`, `login_outcome_total{result}`.

### B.3 Sessions, refresh tokens and step-up authentication

**Cookie sessions**

- **AUTH-SES-01** The session id is 256 random bits from the OS CSPRNG, opaque, stored server-side (Redis) with: principal, creation time, last-seen time, absolute expiry, idle expiry, coarse device description, and a session version. The cookie is `__Host-sid` with `HttpOnly; Secure; SameSite=Lax; Path=/` (V1 L3-COOKIE-03). Typical policy: idle timeout 30 minutes, absolute lifetime 12 hours (configurable per tenant).
- **AUTH-SES-02** **Rotate the session id on any privilege change** (login, MFA completion, step-up). This defeats session fixation. Logout deletes the server-side record; ‘sign out everywhere’ bumps a per-user session version that invalidates every session and token at once.
- **AUTH-SES-03** CSRF for cookie sessions: `SameSite`, plus the fetch-metadata and Origin check of V1 L3-CORS-07, plus an anti-CSRF token for legacy clients.

**Refresh token rotation with reuse detection**

- **AUTH-REF-01** Refresh tokens are 256 random bits, stored server-side only as a hash (SHA-256 is correct here: the input is high-entropy, so no slow hash is needed and lookup by hash is possible). Absolute lifetime 30 to 90 days, idle lifetime 14 days.
- **AUTH-REF-02** Every refresh token is **single use** and belongs to a **family**. A refresh call atomically (one Redis Lua script or one database transaction, compare-and-swap on token state) marks the presented token used, issues a successor, and returns a new access and refresh pair.
- **AUTH-REF-03** **Reuse detection:** presenting an already-used token means either theft or a lost response. Policy: within a 10 to 30 s grace window, return the same successor again (tolerates retries after a dropped response); outside it, **revoke the entire family** and raise a security event. Two concurrent refreshes with the same token resolve to exactly one winner, and the loser gets the grace behavior.
- **AUTH-REF-04** Optionally bind a family to a device or client id, or to a DPoP key (AUTH-JWT-11).

**Step-up and MFA**

- **AUTH-MFA-01** Tokens carry `auth_time` and authentication-method claims. A route can declare `fresh_auth(5m)`; if the last strong authentication is older, answer 401 with a step-up challenge (RFC 9470 style) instead of 403.
- **AUTH-MFA-02** TOTP (RFC 6238): 30 s step, accept plus or minus one step, and **store the last accepted counter** so a code cannot be replayed. Recovery codes are random, single use, stored hashed. Passkeys and WebAuthn are preferred because they resist phishing. All verification endpoints get attempt limits like AUTH-PW-06.

### B.4 API keys and request signing

**API keys**

- **AUTH-KEY-01** Format: `prefix_publicid_secret` (for example `ak_live_<id>_<secret>`), where the secret is 256 random bits. The prefix makes leaked keys findable by secret-scanning services and by your own tooling.
- **AUTH-KEY-02** Store only the id and a SHA-256 of the secret; look up by id, then compare in constant time. Show the full key exactly once. Support two active keys per client so rotation has an overlap.
- **AUTH-KEY-03** Each key has scopes, an optional expiry, an optional IP allowlist, and its own rate-limit class (V1 6.6). Record `last_used` as a coarse write-behind update (at most once per minute per key), never a write per request.
- **AUTH-KEY-04** Keys travel only in headers (`Authorization` or a dedicated header), never URLs. A leak-report endpoint revokes a key immediately.

**HMAC request signing (machine clients and inbound webhooks)**

- **AUTH-SIG-01** Implement a subset of RFC 9421 (HTTP Message Signatures): sign the method, the target path and query, selected headers, a timestamp, and a body digest (`Content-Digest`). HMAC-SHA256 with a key id. For simple webhook-style integrations, a documented `timestamp plus signature` header format is acceptable if it covers the same elements.
- **AUTH-SIG-02** Timestamp window of plus or minus 5 minutes. **Replay protection:** for non-idempotent requests store a nonce (or signature) with SET-NX and a TTL equal to the window; a repeat is rejected.
- **AUTH-SIG-03** Compare signatures in constant time. Canonicalization is the classic bug source: sign and verify the **same bytes**, defined by the spec, after the server’s own parsing and normalization (V1 4.6).
- **AUTH-SIG-04** HMAC secrets must be recoverable, so they are stored encrypted with envelope encryption (a KMS-held key encryption key), unlike API key secrets which are only hashed.

### B.5 Abuse defense beyond rate limiting

Per-IP and per-account limits fail against a **distributed credential-stuffing attack**: thousands of IPs, a few attempts per account each. Detection has to look at aggregate shape.

- **AUTH-ABUSE-01** **Signals:** velocity per IP, subnet (/24 for IPv4, /64 for IPv6), ASN, device fingerprint and account; failure ratio per endpoint (a global login failure rate that jumps from 5% to 60% is the clearest alarm); distinct accounts tried per source; user-agent anomalies; and edge-supplied reputation headers (country, ASN, TLS fingerprint such as JA3 or JA4). Edge-supplied values are trusted only from the trusted edge peer (V1 L4-IP-02), never from the client.
- **AUTH-ABUSE-02** **Action ladder:** allow, then delay (a jittered tarpit), then challenge (CAPTCHA, proof of work, or email or OTP step-up), then temporary block with exponential backoff, then alert. The decision engine is a middleware hook with the interface `risk(signals) -> action`, with hot-reloadable rules, deterministic output, and a logged reason for every non-allow decision (explainability for support and for false-positive review).
- **AUTH-ABUSE-03** A tarpit holds a connection, so the number of concurrently tarpitted connections is capped; beyond the cap, escalate to block.
- **AUTH-ABUSE-04** **Honeypots:** hidden form fields and decoy routes (`/.env`, `/wp-login.php`, `/admin.php`) that no legitimate client calls. A hit marks the source for a block, which is a nearly free filter against scanners.
- **AUTH-ABUSE-05** **Cost-based limits for messaging:** every OTP or reset message that sends an SMS or email costs money, and attackers exploit this (SMS pumping and toll fraud). Enforce: a cooldown between sends (60 s), per-destination and per-country caps, a daily spend budget per tenant, and an alert on destination-country shifts.
- **AUTH-ABUSE-06** Long-window counters (24 h and 7 d) catch slow attacks that stay under per-minute limits.
- **AUTH-ABUSE-07** Blocklists are held in memory as a prefix trie (IPv6 aggregated to /64), replaced atomically on update from Redis pub/sub, bounded in size, with TTLs per entry.
- **AUTH-ABUSE-08** Account takeover controls: new-device notification, a session list the user can revoke, impossible-travel flags, passkey promotion.
- **AUTH-ABUSE-09** IP addresses and fingerprints are personal data in many regimes. Apply retention limits and document what is stored (see section F.5).

## C. Platform services

### C.1 Multi-tenancy

- **PLAT-TEN-01** **Tenant resolution order:** (1) the verified token claim is authoritative; (2) a subdomain, validated against a tenant registry; (3) a header, accepted only from trusted service-to-service callers. If the token’s tenant and the host’s tenant disagree, answer 403. This blocks tenant-confusion attacks.
- **PLAT-TEN-02** **Fairness inside the worker pool:** per-tenant sub-queues served by deficit round robin, so one noisy tenant cannot fill the queue and starve the others. Each tenant has a concurrency cap expressed as a fraction of the pool, a rate limit, a memory share, and storage quotas. Under overload, shed order follows plan tier and then recent usage.
- **PLAT-TEN-03** **Metrics cardinality:** never label every metric by tenant. Track the top K tenants with a space-saving sketch and aggregate the rest as `other`; deeper per-tenant analysis comes from logs and analytical storage.
- **PLAT-TEN-04** **Make cross-tenant access unrepresentable:** data-access functions take a `TenantScope` handle that cannot be constructed from request input; database row-level security is a second layer; cache keys, Redis keys and log fields always include the tenant id.
- **PLAT-TEN-05** **Cross-tenant test:** a property test calls every route with tenant-A credentials and asserts that no response contains tenant-B data, run in CI against seeded multi-tenant fixtures.
- **PLAT-TEN-06** A per-tenant **quarantine switch** (kill switch, E.6) refuses or throttles a tenant instantly without a deploy.
- At large scale, partition tenants into **cells** (independent deployments) with tenant-to-cell routing at the edge; the blast radius of any failure becomes one cell.

### C.2 API lifecycle and conventions

- **PLAT-API-01** **Versioning:** a major version in the URL (`/v1/`) for breaking changes; additive changes never bump it. Clients ignore unknown response fields (tolerant reader). The server **rejects unknown request fields by default** (this prevents mass-assignment bugs and gives clients clear errors); a route can opt into ignoring them.
- **PLAT-API-02** **Deprecation:** emit the `Deprecation` header and `Sunset` (RFC 8594) plus a `Link` to migration docs. A counter `deprecated_route_calls_total{route,client}` identifies who still calls a route, so you can contact them before removal. \[VERIFY current status of the Deprecation header RFC\]
- **PLAT-API-03** **Breaking-change detection in CI:** diff the generated OpenAPI document (V1 L3-DOC-01) against the last release and fail on removed fields, type changes, newly required fields, narrowed enums, or removed routes unless a major version bump is declared.
- **PLAT-API-04** **Feature flags** are evaluated against an in-memory snapshot (V1 L4-CONF-01). Percentage rollouts use stable hashing of the tenant or principal so a user’s experience does not flip. Every flag has an owner and an expiry date, and metrics carry the flag variant.
- **PLAT-API-05** **Shadow traffic:** mirror a sample of requests to a candidate version with responses discarded, marked `X-Shadow: 1` so downstream calls skip side effects. Compare outputs offline. Only enable for routes that are safe or stubbed.
- **PLAT-API-06** **Pagination:** cursor-based. The cursor is opaque and **signed or encrypted** (last key, sort, filter hash), and tampered cursors are rejected. `limit` defaults to 20 with a maximum of 100. Sort orders end in a unique tiebreaker. Offset pagination is not offered on large collections. Total counts are optional because they are expensive.
- **PLAT-API-07** **Bulk endpoints:** capped item count (default 100), per-item results in the body, explicit partial-failure semantics, per-item idempotency.
- **PLAT-API-08** **Error catalog:** stable machine-readable `code` strings (documented and tested), separate from human text and localization.
- **PLAT-API-09** Conventions: timestamps are RFC 3339 in UTC with `Z`; ids are UUIDv7 or ULID (time-ordered, index-friendly); money is integer minor units plus a currency code, never floats.

### C.3 Outbound HTTP client and SSRF defense (P0)

Your server will fetch things: key sets (B.1), webhook targets, OAuth endpoints, user-supplied URLs. An outbound client built carelessly is both a reliability hazard and a security hole.

**Client behavior**

- **PLAT-OUT-01** Connection pool per (scheme, host, port): max connections, max idle, idle timeout **shorter** than typical server keep-alive (for example 30 s versus 60 to 75 s) so the client closes first, and a maximum connection age. Before reusing an idle connection, check it is still open with a non-blocking zero-byte read. On a failure over a reused connection, retry once automatically if the request is idempotent.
- **PLAT-OUT-02** Separate timeouts for DNS (2 s), connect (2 s), TLS handshake (3 s), time to first byte (per call), idle read, and the total, which comes from the Context deadline (V1 L3-CTX-01). No timeout means no deadline, so there is no default of ‘infinite’.
- **PLAT-OUT-03** **DNS:** libc `getaddrinfo` is blocking and can stall a thread for seconds, so resolution runs on a dedicated small pool or an async resolver. Cache respecting TTLs clamped to 5 to 60 s, cache negative answers briefly, serve stale on resolver failure for a bounded time, and use Happy Eyeballs (RFC 8305) for dual-stack hosts. Mark failing addresses unhealthy and rotate among healthy ones.
- **PLAT-OUT-04** Response handling: maximum response size (default 1 to 8 MiB), header limits, a decompression-bomb guard (V1 8.4), JSON limits (V1 L3-JSON-03).
- **PLAT-OUT-05** **Redirects are off by default.** If a route enables them: at most 3 hops, no downgrade from HTTPS, every hop revalidated by the SSRF rules, and `Authorization` and cookies stripped on any cross-origin hop.
- **PLAT-OUT-06** Recommended deployment: all outbound traffic flows through an **egress proxy with a destination allowlist** (Smokescreen-style), so network policy, not only application code, decides where the service can connect.

**SSRF protection for user-influenced URLs** (webhook endpoints, avatar URLs, JWKS and OAuth discovery URLs)

- **PLAT-SSRF-01** Parse the URL once with one strict parser (parser differentials between components are a classic bypass). Allow `https` only (plus `http` where explicitly configured); reject userinfo (`user:pass@host`), unexpected ports unless allowlisted, IP-literal hosts unless allowed, and anything else.
- **PLAT-SSRF-02** Resolve DNS yourself and check **every** resolved address against the deny list: loopback (127.0.0.0/8, ::1), private ranges (10/8, 172.16/12, 192.168/16, fc00::/7), link-local (169.254.0.0/16 and fe80::/10, which includes the **cloud metadata address 169.254.169.254**), CGNAT (100.64.0.0/10), 0.0.0.0/8, multicast, broadcast, documentation ranges, and IPv6 transition forms (IPv4-mapped `::ffff:0:0/96`, NAT64 and 6to4: check the embedded IPv4 address).
- **PLAT-SSRF-03** **Connect to the validated IP address, not to the hostname again.** Otherwise DNS rebinding changes the answer between your check and your connect. Keep the original name for the `Host` header and TLS SNI and certificate validation.
- **PLAT-SSRF-04** Never reflect the fetched response to the caller. Blind SSRF still leaks through status codes, timing and error text, so errors returned to users are generic and detailed reasons stay in logs.
- **PLAT-SSRF-05** Defense in depth: egress firewall rules or network policy blocking internal ranges; on cloud instances require the hardened metadata service version (IMDSv2) and block link-local at the network layer.

### C.4 Asynchronous operations and webhooks

**Long-running work**

- **PLAT-ASYNC-01** The pattern: respond **202 Accepted** with `Location: /operations/{id}` and `Retry-After`. The operation resource exposes state (`pending`, `running`, `succeeded`, `failed`, `canceled`), optional progress, a result link or a problem+json error, timestamps, and an expiry (7-day retention). `DELETE` cancels. An `Idempotency-Key` (V1 8.1) on the creating call returns the same operation.
- **PLAT-ASYNC-02** The durable queue (for example RabbitMQ, which you already use) gives **at-least-once** delivery, so consumers are idempotent. Use visibility timeouts, bounded retries with exponential backoff and jitter, a dead-letter queue, and an alert on dead-letter growth. Poison messages are quarantined after a maximum attempt count.
- **PLAT-ASYNC-03** Scheduled jobs use leader election (a Redis lock with a **fencing token**, or a database lock) and jitter, and are written to tolerate running twice.
- Status can also stream over SSE (A.1) for clients that want push.

**Outbound webhooks**

- **PLAT-HOOK-01** **Signing:** every delivery carries a timestamp and an HMAC-SHA256 signature over timestamp plus raw body, using a per-endpoint secret. Support **multiple simultaneous signatures** in the header so secrets can rotate without breaking receivers. Document replay protection (reject timestamps older than 5 minutes).
- **PLAT-HOOK-02** **Delivery:** at-least-once; 5 to 10 s timeout; success is any 2xx; retries use exponential backoff with jitter over 24 to 72 hours; a `410 Gone` disables the endpoint; consecutive-failure thresholds trigger automatic disabling and notification, with a circuit breaker per endpoint.
- **PLAT-HOOK-03** **Ordering is not guaranteed.** Include an event id (for deduplication) and a sequence or timestamp. Prefer thin events plus a fetch API (smaller, no stale data) with an event replay API for receivers that missed deliveries.
- **PLAT-HOOK-04** Be a good citizen: a per-endpoint concurrency cap, per-tenant fairness (C.1), and a published list of egress IP addresses so customers can allowlist them. Verify new endpoints with a challenge. All target URLs pass the SSRF rules of PLAT-SSRF.
- **PLAT-HOOK-05** Keep a delivery log (status, latency, response snippet limited and redacted) for support, with retention limits.

### C.5 Caching and request coalescing

- **PLAT-CACHE-01** **Layers:** HTTP caches (client, CDN), in-process cache, Redis, database. Each layer states its consistency and TTL; the shortest wins for user-visible freshness.
- **PLAT-CACHE-02** **In-process cache:** sharded per core so lookups take no locks; byte-weighted, with an admission policy (TinyLFU-style) so a one-off scan cannot evict the hot set; TTLs with plus or minus 10% jitter; all bytes counted against the memory budget (D.1). Read-mostly shared data (routes, configs, key sets) uses immutable snapshots swapped atomically.
- **PLAT-CACHE-03** **Single-flight:** concurrent misses on one key share one backend fetch through a per-key in-flight table. Waiters are bounded (default 1000) and each has its own deadline. A waiter that gives up must not cancel the shared fetch. Failures are shared with all waiters and **negatively cached for 1 to 5 s** so a failing backend is not hit again by every waiter at once.
- **PLAT-CACHE-04** **Stale handling:** stale-while-revalidate (serve stale for up to X while exactly one refresh runs) and stale-if-error, mirroring RFC 5861 for HTTP-level caching.
- **PLAT-CACHE-05** **Expiry stampedes:** TTL jitter, plus probabilistic early refresh for hot keys (the XFetch technique), plus lock-based refresh as the fallback.
- **PLAT-CACHE-06** **Hot keys:** detect with a count-min sketch and replicate them into the local cache with short TTLs instead of hammering one Redis shard.
- **PLAT-CACHE-07** **Keys:** include tenant, schema version, locale and every `Vary` dimension; normalize inputs (sorted query parameters) to avoid fragmentation; hash anything secret. Authenticated responses are `Cache-Control: private` by default (V1 L3-COND-05) and never stored in shared caches unless keyed by principal.
- **PLAT-CACHE-08** Short **negative caching** of expensive not-found lookups deflects scanners.
- **PLAT-CACHE-09** Prefer TTL plus versioned keys over explicit invalidation. Where invalidation is needed, use pub/sub with at-least-once delivery and idempotent handlers, and accept that it can be missed (the TTL is the safety net).
- Metrics: hit ratio per cache, evictions, coalesced waiters, stale served, bytes in use.

## D. Runtime internals

### D.1 Memory architecture

- **INT-MEM-01** **Budgeted classes.** At startup the total budget (cgroup limit times 0.8, minus fixed overhead) is split into: connection slab, buffer pools, arenas, caches, hashing pool (B.2), compressor pool, long-lived stream buffers (SSE, WebSocket, H2), and a 15% unallocated reserve. Each class has an `in_use` counter and a hard cap; exceeding a cap applies backpressure or shedding for that class, never silent allocation. Exported as `memory_in_use_bytes{class}`.
- **INT-MEM-02** **Preallocate and prefault.** Map pools at startup and touch every page (or `MAP_POPULATE`) so first requests do not pay page-fault latency. Do not return pool memory to the OS in steady state.
- **INT-MEM-03** **Transparent huge pages** can cause latency spikes through compaction and background collapse. Use `madvise` mode and apply it only to large, long-lived regions, or disable THP for the process. Measure before enabling.
- **INT-MEM-04** **Buffer pool:** size classes 4, 16, 64 and 256 KiB; per-core intrusive free lists; chunks carved from 1 to 2 MiB aligned regions. A buffer released by a worker thread goes back to its **owning core** through a return queue (the remote-free pattern used by mimalloc and snmalloc), so no core ever contends on another core’s free list.
- **INT-MEM-05** **Arena:** a bump allocator over chunks starting at 16 KiB and doubling to 256 KiB, reset in O(1) by keeping the first chunk. A hard per-request cap (default 1 MiB) turns a runaway handler into a 500 or 413. Arena contents have no destructors, so arena types are plain data or register a cleanup list. \[VERIFY Mojo destructor semantics with arena allocation\]
- **INT-MEM-06** **Everything else** (cold paths: config, route table) uses a general allocator. Prefer mimalloc or jemalloc over glibc malloc: glibc creates many per-thread arenas, and multithreaded servers show steady RSS growth from fragmentation that is routinely misdiagnosed as a leak. If glibc is unavoidable, cap it with `MALLOC_ARENA_MAX`.
- **INT-MEM-07** **NUMA:** allocate per-core structures from the thread that will use them, after pinning, so first-touch places memory on the right node; on multi-socket hosts prefer one process per NUMA node (V1 L4-PROC-02).
- **INT-MEM-08** **OOM strategy:** the kernel kills the process at the cgroup limit with no cleanup. Set `memory.high` below `memory.max` for early throttling and a pressure signal, and export the `memory.events` counters (`high`, `oom_kill`). Shedding at 85% (V1 L3-OVL-07) is the real defense.
- **INT-MEM-09** **Leak assertion:** after any load test, every memory class returns to its idle baseline within 5%; the soak test fails otherwise. Allocations larger than 64 KiB are forbidden on the request hot path (use pooled or streamed buffers).

### D.2 Queues, wakeups and the worker pool

- **INT-Q-01** **SPSC ring:** power-of-two capacity; head and tail indices on separate cache lines; each side keeps a cached copy of the other side’s index to avoid cache-line ping-pong; publish in batches. The producer writes the slot and then release-stores the tail; the consumer acquire-loads the tail.
- **INT-Q-02** **Results back to cores:** one SPSC ring per (worker, core) pair (N cores times M workers is small), which is simpler and faster than a shared MPSC queue. The pool’s input queue is a bounded MPMC queue (or per-tenant sub-queues with deficit round robin, PLAT-TEN-02).
- **INT-Q-03** **Lost-wakeup-free eventfd protocol.** The producer pushes to the ring and then `if (!pending.exchange(true)) write(eventfd)`. The consumer, when woken, clears `pending` **first**, then drains the ring, then checks the ring once more before sleeping. This ordering closes the race where an item arrives between the drain and the clear, and it coalesces many pushes into one syscall.
- **INT-Q-04** **Worker parking:** futex-based parking with **LIFO wake order** (wake the most recently parked worker, whose caches are warm), waking exactly one worker per item. When the queue was non-empty recently, spin briefly (tens of microseconds) before parking, a trade of a little CPU for lower wake latency.
- **INT-Q-05** **Pool sizing:** for blocking I/O handlers, workers are about `cores x (1 + wait_time / compute_time)`, capped by the downstream connection pool; for CPU-bound work, about `cores`. Use **separate pools** per workload class (general, hashing, compression, file I/O, outbound DNS) so each is a bulkhead.
- **INT-Q-06** **Atomics policy:** counters use relaxed operations; queue indices, wake flags and cancellation flags use acquire/release; sequentially consistent operations are avoided unless proven necessary. Every atomic field is cache-line padded when written by one thread and read by another. \[VERIFY the Mojo atomics API and available orderings\]
- **INT-Q-07** **No locks on the I/O loop.** Where a mutex exists elsewhere, it is never held across a syscall or an allocation from a shared pool.
- **INT-Q-08** **Shutdown:** workers exit on a sentinel item per worker, after finishing current work or hitting the drain deadline.
- **INT-Q-09** **Testing concurrency:** run the queues under the deterministic simulation scheduler with randomized interleavings and under thread sanitizers where available \[VERIFY\]; add specific tests for the lost-wakeup window of INT-Q-03.

### D.3 Timers in depth

V1 3.7 specified a hashed timing wheel. This section fixes the details that cause real incidents.

- **INT-TMR-01** **Hierarchical wheel:** level 0 has 256 slots of 100 ms (25.6 s span); level 1 has 64 slots of 25.6 s (about 27 minutes). Deadlines beyond level 0 enter level 1 and cascade down when level 0 wraps. This covers the 75 s idle timeout and 10-minute upload caps without a giant flat wheel.
- **INT-TMR-02** **Lazy cancellation:** a connection stores its authoritative `deadline` and a `timer_gen`; wheel entries hold `(conn, gen, deadline)`. When an entry fires: if the generation is stale, drop it; if the connection’s deadline moved later, reinsert; otherwise expire. Activity on a connection then costs one integer write, not a wheel operation.
- **INT-TMR-03** **Bounded catch-up:** after a stall, process at most 1024 expirations per loop iteration and continue next iteration, so timer work cannot itself become a latency spike.
- **INT-TMR-04** **Expiry bursts:** connections created together (after a deploy, after a load balancer reconnect) expire together. Apply plus or minus 5% jitter to idle deadlines and cap closes per iteration.
- **INT-TMR-05** **Poll timeout:** compute it from the next non-empty slot and round **up**. Rounding down causes a busy spin of zero-length waits; with `epoll_pwait2` (Linux 5.11) a nanosecond-resolution timeout is available. \[VERIFY\]
- **INT-TMR-06** **Time discontinuities:** `CLOCK_MONOTONIC` does not advance during VM suspension or live migration pauses, and a stalled process can see a large jump when it resumes. If a loop iteration observes a gap above 5 s, treat it as a discontinuity: extend every deadline by the gap once and log it, instead of expiring every connection simultaneously and triggering a mass-close storm.
- **INT-TMR-07** Compute ticks from absolute time, not by accumulating increments, so drift cannot build up.

### D.4 epoll semantics that bite

- **INT-EP-01** **Level-triggered by default.** Edge-triggered mode requires draining each socket until `EAGAIN`, which conflicts with the fairness budgets of V1 3.5 (`reads_per_wakeup`). Level-triggered with budgets gives bounded work per iteration and no stuck connections.
- **INT-EP-02** **Event masks by state:** Idle and ReadingHead register `EPOLLIN | EPOLLRDHUP`; Writing adds `EPOLLOUT` only after an optimistic `write` returns `EAGAIN` and removes it when drained; read interest is removed only for backpressure. Avoid `epoll_ctl(MOD)` on every request.
- **INT-EP-03** `EPOLLRDHUP` reports a peer that shut down its write side even with unread data pending (used for hang-up detection while Dispatched, V1 L1-SM-02). `EPOLLHUP` means both directions are closed. On `EPOLLERR`, read `SO_ERROR` for the cause.
- **INT-EP-04** `close(fd)` removes a descriptor from an epoll set only when **all duplicates** of the underlying open file description are closed. With `fork`, `exec` or `dup` this does not happen, so use `SOCK_CLOEXEC` everywhere and call `epoll_ctl(DEL)` before closing in any multi-process design. Stale events for reused fd numbers are handled by generation tokens (V1 L0-ID-01).
- **INT-EP-05** Spurious readiness is legal: a `read` after `EPOLLIN` may return `EAGAIN`. Treat it as ‘not ready’, never as an error.
- **INT-EP-06** **Regular files are always ‘ready’ and cannot be added to epoll** (it returns `EPERM`). File I/O therefore goes to the worker pool or io\_uring (A.3, A.4).
- **INT-EP-07** `epoll_wait` `maxevents` of 256 to 1024 per call. Wake-up channels (eventfd, signalfd, timers) are ordinary registered descriptors, level-triggered.
- **INT-EP-08** `EPOLLEXCLUSIVE` on a listener shared by several loops reduces the thundering herd but favors the most recently waiting thread (the busiest), so per-core `SO_REUSEPORT` listeners remain the default. `EPOLLONESHOT` is only for handing a connection to another thread, which the shared-nothing design avoids.

### D.5 The io\_uring engine (E4) in detail

- **INT-URING-01** **Ring setup per core:** `IORING_SETUP_SINGLE_ISSUER` (Linux 6.0) and `DEFER_TASKRUN` (6.1) reduce overhead for one-thread-per-ring designs. SQ and CQ sizes are powers of two; CQ at least twice SQ.
- **INT-URING-02** **Registered resources:** a fixed file table (direct descriptors, including from accept) and registered buffers avoid per-operation reference counting.
- **INT-URING-03** **Provided buffer rings** (5.19+) let the kernel choose a buffer when data actually arrives, so an idle connection holds **no** read buffer. This matches V1 L1-BUF-01 exactly. Buffers are returned after the bytes are consumed or copied. `-ENOBUFS` means the pool ran dry: re-arm after replenishing, and count it.
- **INT-URING-04** **Multishot accept** (5.19) and **multishot recv** (6.0): one submission yields many completions. If a completion arrives **without** the `MORE` flag, the multishot operation ended and must be re-armed.
- **INT-URING-05** **Submit once per loop iteration** (`submit_and_wait`), not per operation. SQPOLL (a kernel polling thread) burns a CPU core and is never the default.
- **INT-URING-06** **Buffer ownership:** a send’s buffers and iovecs must stay alive until its completion (this is why V1 3.1 uses owned buffers). Zero-copy send (`SEND_ZC`, 6.0) produces **two** completions (the operation and a later notification that the buffer is free); only use it for large payloads where page pinning pays off.
- **INT-URING-07** **Slot lifetime:** a connection slot is reused only when its in-flight operation count reaches zero. Closing a connection with operations in flight means issuing an async cancel by fd or user data and waiting for all completions first.
- **INT-URING-08** **Completion queue overflow:** check the overflow flag; on overflow, flush by entering the kernel to reap, and monitor `cq_overflow_total`. Verify the `NODROP` feature at startup.
- **INT-URING-09** Timeouts stay on the userland timer wheel (D.3) with async cancel. Linked operations (`IOSQE_IO_LINK`) are used only where failure of one op should cancel the next, and `IO_DRAIN` barriers are avoided.
- **INT-URING-10** **Availability checks at startup:** probe feature flags and operations; honor the `kernel.io_uring_disabled` sysctl (kernel 6.6 and later); expect seccomp profiles in some container runtimes to block it; on kernels before 5.12 ring memory counts against `RLIMIT_MEMLOCK` and setup can fail with ENOMEM. Always fall back to epoll with one clear log line.
- **INT-URING-11** Ship criteria: E4 must beat E3 on your benchmark in p99 latency or CPU per request, with equal or lower idle memory, across a kernel matrix (for example 5.19, 6.1, 6.6, newest), with fault injection for CQ overflow and buffer exhaustion.

### D.6 TCP-level tuning and visibility

- **INT-TCP-01** **`TCP_NOTSENT_LOWAT`:** limits how many unsent bytes sit in the socket send buffer, and makes the socket report writable only when below the threshold. Effects: lower kernel memory per slow connection and fresher data for scheduling decisions (important for HTTP/2 prioritization). Start at 128 KiB for streaming and file responses; evaluate 16 KiB for multiplexed traffic.
- **INT-TCP-02** **Header plus file:** when sending headers and then `sendfile`, avoid a separate small packet by using `MSG_MORE` on the header send or `TCP_CORK` around both. Vectored writes of in-memory buffers need neither. Remember that corking holds data until uncorked.
- **INT-TCP-03** **`TCP_INFO` visibility:** read `getsockopt(TCP_INFO)` once at connection close (cheap) and for a sample of live connections. Export `tcp_rtt_seconds`, retransmit ratio, and congestion window histograms. This is the only way the server itself can tell whether a latency problem is the network.
- **INT-TCP-04** **Congestion control:** the default is CUBIC. BBR (with the `fq` qdisc on older kernels) can help on lossy or long-RTT paths such as mobile networks; test per workload, and note that `TCP_CONGESTION` can be set per socket. Keep `tcp_slow_start_after_idle=0` for keep-alive traffic (V1 L4-NET-03).
- **INT-TCP-05** **MTU and path-MTU blackholes:** symptom: small responses work, large ones stall after the headers. Cause: ICMP ‘fragmentation needed’ is dropped somewhere (VPNs, tunnels, overlay networks), so full-size segments vanish. Fixes: allow that ICMP type, enable `net.ipv4.tcp_mtu_probing=1`, and clamp MSS at the load balancer or NAT.
- **INT-TCP-06** **Kernel socket memory is real memory.** Socket buffers are counted in the container’s memory (`memory.stat`, field `sock`) but are outside your allocator budget (D.1). At 100,000 connections with large autotuned buffers this can reach gigabytes. Include it in budgets, bound `tcp_rmem` and `tcp_wmem` maxima, and watch `sock` in alerts.
- **INT-TCP-07** **NIC and interrupts:** align NIC receive queues, IRQ affinity and your per-core loops (disable `irqbalance` on latency-critical hosts; consider RPS and RFS). Advanced: steer each connection to the core that handles its receive interrupt with `SO_INCOMING_CPU` or a reuseport steering program, so packet handling and request handling share a warm cache. \[VERIFY\]
- Busy polling (`SO_BUSY_POLL`) trades CPU for latency and is a niche option.

## E. Operations

### E.1 The latency diagnosis playbook

Method: **(1)** compare server-side latency (from the stage histograms below) with client-side latency; a gap means the problem is network or queueing, not the handler. **(2)** Check queues first (accept queue, loop lag, pool queue delay, output queues), then saturation, then errors. **(3)** Only then profile code.

- **OPS-TL-01** Record per-request **stage timestamps** (accepted, first byte read, head parsed, dispatched, handler start, handler end, first byte written, write complete) using the cached per-iteration clock. Export stage-to-stage histograms and attach the full timeline to the log line of any request slower than a threshold. This turns ‘it is slow’ into ‘it waited 80 ms in the pool queue’.

| Symptom | Likely cause | How to confirm | Fix |
| --- | --- | --- | --- |
| p99 spikes at about 1 s, 3 s, 7 s with idle CPU | Accept queue overflow, SYN retransmits | `nstat` shows ListenOverflows and ListenDrops; `ss -ltn` Recv-Q near Send-Q | Raise backlog and somaxconn, accept in batches, add listeners |
| Latency in steps of about 100 ms under a container CPU limit | CFS quota throttling | `cpu.stat` `nr_throttled` and `throttled_time` growing | Derive core count from the quota (V1 L4-PROC-01), raise the limit, or use cpuset pinning |
| Constant stalls of about 40 ms on small responses | Nagle with delayed ACK from split writes | `tcpdump` shows two segments with a gap; missing NODELAY | `TCP_NODELAY`, coalesce header and body writes |
| Latency steps of about 200 ms or more after packet loss | Retransmission timeout | `ss -ti` retrans counters; `TCP_INFO` metrics | Network fix; BBR trial; check MTU (INT-TCP-05) |
| Periodic spikes every N seconds | Page-cache writeback, THP compaction, log fsync, scrape contention | `/proc/vmstat` (thp and writeback counters), `perf trace`, correlate with scrape interval | Tune `vm.dirty_*`; madvise-mode THP; async logging; sharded metrics |
| Tail rises sharply at 70 to 80% utilization | Normal queueing knee | `queue_delay_seconds` histogram climbs before CPU saturates | Add capacity, shed earlier (V1 6.7), reduce work per request |
| One core hot, others idle | REUSEPORT imbalance from few long-lived connections | `connections_open{core}` skewed | Connection rotation, more upstream connections, steering program (V1 L4-LB-02) |
| Slow only right after deploy | Cold pools, page faults, empty caches, DNS and TLS session cold start | Latency decays over minutes | Prefault, warm-up before readiness, LB slow start (E.2) |
| Intermittent 502 from the load balancer | Server closed an idle connection the LB reused | LB logs; server idle timeout below LB idle timeout | Fix timeout ordering (V1 L4-LB-01) |
| Large responses stall, small ones fine | Path MTU blackhole | `tcpdump`: full-size segments retransmitted, small ones fine | MSS clamp, allow ICMP, MTU probing |
| RSS grows but pool gauges are flat | Allocator fragmentation or kernel socket memory | Compare RSS with `memory_in_use_bytes`; `memory.stat` `sock`; allocator stats | jemalloc or mimalloc, arena caps; bound socket buffers |
| Latency grows with connection count | Accidental O(n) scan (timers, per-connection loops) | Profile with `perf`; flat profile shows a loop over connections | Keep everything O(1) per event (V1 I-2) |
| Handler fast, clients slow | Slow readers: data queued in send buffers | `ss -tn` Send-Q large; `write_stalls_total` | `TCP_NOTSENT_LOWAT`, output watermarks, per-route write timeout |
| Latency blip at each second boundary | `Date` refresh, log rotation, metrics aggregation lock | Time-correlated flame graph | Per-core `Date` cache; lock-free metric shards |
| Dependency tail latency | Connection pool exhaustion waits | Pool wait histogram; deadline exceed counters | Size by Little’s law, bulkheads, deadline propagation |
| Random multi-second stalls on outbound calls | Blocking DNS in the resolver | Resolver pool queue depth; `perf trace` shows `getaddrinfo` | Dedicated resolver pool, caching, async resolver |
| Unexplained slowness across the board | Noisy neighbor, CPU steal | `mpstat` steal column; `/proc/stat` | Dedicated instances or cpusets; move the workload |
| One core saturated in softirq | NIC interrupts not spread | `/proc/softirqs` NET\_RX skew; `mpstat -I` | RSS and IRQ affinity, RPS and RFS |

**Toolbox:** `ss -tin`, `nstat`, `mpstat`, `pidstat`, `perf` (top, record, trace), `bpftrace` and the BCC tools (`runqlat`, `tcpretrans`, `tcplife`, `offcputime`), `ethtool -S`, `tcpdump`. Use heavy tracers (`strace`) only off the production path.

### E.2 Deployment, rollout and Kubernetes behavior

- **OPS-DEP-01** **Rollout:** rolling updates with `maxUnavailable: 0` and a modest surge; canary stages (1%, 10%, 50%, 100%) with automated analysis on error rate, p99, shed rate and restarts, and automatic rollback. Blue-green for risky changes. Config changes ride the same pipeline (V1 L4-CONF-01).
- **OPS-DEP-02** **Readiness gating and warm-up:** an instance reports ready only after prefaulting pools, loading caches, and serving synthetic warm-up requests (including TLS or upstream connections if relevant). `minReadySeconds` prevents a flapping instance from advancing a rollout.
- **OPS-DEP-03** **Load balancer slow start:** a cold instance given a full traffic share spikes latency. Enable the balancer’s slow-start ramp (ALB and Envoy both offer one) and prefer least-outstanding-requests balancing over round robin when request times vary.
- **OPS-DEP-04** **The Kubernetes shutdown race.** On pod deletion the kubelet sends SIGTERM while endpoint removal propagates to kube-proxy and ingress controllers **concurrently**, taking seconds. Fix: a `preStop` sleep of 5 to 10 s before SIGTERM, plus the server’s own `pre_drain` (V1 L4-DRAIN-01; set `pre_drain` to 0 if `preStop` already covers it, so the delay is not double-counted). `terminationGracePeriodSeconds` must be at least `preStop + pre_drain + drain_deadline + 10 s` margin.
- **OPS-DEP-05** **Probes:** a generous `startupProbe`; a conservative liveness probe (failureThreshold times period at least 30 s) that depends on nothing external (V1 L4-HEALTH-02); an aggressive readiness probe.
- **OPS-DEP-06** **Resources:** integer CPU limits equal to requests where possible (and the static CPU manager for pinning on latency-critical tiers), memory limit equal to request, core count derived from the cgroup (V1 L4-PROC-01).
- **OPS-DEP-07** **Scaling:** autoscale on in-flight requests or queue delay per pod, not on CPU alone (a server shedding load can look idle). Use stabilization windows. Scale-in rotates connections (V1 3.9) so drained pods do not strand long-lived clients. At least 3 replicas across 2 to 3 availability zones with topology spread constraints and a PodDisruptionBudget.
- **OPS-DEP-08** **Schema compatibility:** every release runs against schema N and N+1 (expand, then contract), so a rollback never meets a schema it cannot read.
- **OPS-DEP-09** The service is **stateless**: sessions and tokens live in Redis and the database, so no session affinity is required at the load balancer.

### E.3 Capacity planning

**Core formulas**

- **Little’s law:** concurrency `L = arrival rate x time in system`. At 4,000 requests per second with a mean of 50 ms, about 200 requests are in flight.
- **Queueing knee:** for a single-server queue, mean time in system is `service time / (1 - utilization)`: at 50% utilization it is 2x the service time, at 80% 5x, at 90% 10x, at 95% 20x. Real multi-core pools knee later but just as sharply, and tail latency worsens before the mean does. Target at most 60 to 70% peak utilization for latency-sensitive routes.
- **Per-core throughput model:** for each route class, run an open-loop test that raises the rate until p99 breaks the SLO; that rate per core, times cores, times 0.65 headroom, is the usable capacity.
- **Failure-domain headroom:** with `A` equal availability zones, each can run at most `(A - 1) / A` utilization to survive losing one (66% for 3 zones), and that is **before** your 0.7 headroom factor.

**Resource math**

- **Connections:** file descriptors, idle memory per connection (slab), active memory per connection (buffers up to the caps), kernel socket memory (D.6), and bandwidth.
- **Dependency amplification:** one request can cost several dependency operations (rate-limit check, session read, cache read, database query). Redis operations per second equals requests per second times that multiplier; database connections equal replicas times pool size and must stay under the database maximum.
- **Recovery surges:** after an outage, clients retry, refresh tokens and log in at once. Plan for 3 to 5 times baseline. Clients should refresh tokens at a **random point** between 70 and 90% of their lifetime so refreshes never synchronize, and `Retry-After` carries jitter (V1 L3-OVL-05).

**Acceptance tests:** sustain target plus 30% for an hour within SLO; a 3x spike for 5 minutes with graceful shedding and recovery; a 24-hour soak (V1 11.3).

### E.4 Incident runbooks

Each alert links to its runbook row. First action is always to check for a recent change (deploy, config, flag) and revert it if the timeline matches.

| Incident | Detect | Immediate mitigation | Then check | Prevent |
| --- | --- | --- | --- | --- |
| Accept queue overflow | `listen_overflows_total` rising; connect latency steps | Add instances; raise backlog and somaxconn | Accept batch size, per-core loop lag, SYN flood | Capacity headroom; backlog alerts |
| fd exhaustion | `fd_in_use_ratio` above 0.8; EMFILE logs | Shed new connections; raise limit; restart if leaking | Leaked connections by state (SIGUSR1 dump); upstream pool sizes | fd budget at startup (V1 L0-PROC-02) |
| Memory near limit | `memory_in_use_bytes` and cgroup events | Degradation level up; shed P3; recycle instance | Which class grew (D.1); kernel socket memory; allocator | Class budgets; leak assertions |
| CPU throttling | `nr_throttled` growing; latency steps | Raise CPU limit; fix core count | Core derivation; hot route | V1 L4-PROC-01 |
| Redis down or slow | Backend error counters; breaker open | Confirm fail-open for general, fail-closed for login; local fallback limiter | Redis latency, memory, failover | Timeouts 5 to 10 ms; breaker; replicas |
| Database slow or pool exhausted | Pool wait histogram; deadline counters | Shed P3; extend breaker; kill-switch heavy routes | Slow queries; lock waits; pool sizing | Bulkheads; per-dependency deadlines |
| Bad deploy | Error-rate or latency regression in canary | Roll back; freeze rollout | Diff of code, config, flags | Canary analysis; flag-gated changes |
| Load balancer 502 or 504 spikes | LB metrics; server idle-close counters | Align idle timeouts; drain suspicious instance | Keep-alive and timeout ordering; handler deadlines | V1 L4-LB-01 |
| Stuck workers | `workers_stuck` above 25% | Restart instance (automatic via readiness) | Which route and dependency; missing deadline checks | Cooperative cancellation (V1 L3-TO-03) |
| Retry storm or recovery surge | In-flight and request rate far above baseline after an incident | Raise shedding; enable brownout level; widen Retry-After jitter | Client retry behavior; refresh synchronization | Retry budgets; jitter; adaptive LIFO |
| Credential stuffing | Global login failure ratio jump; distinct-account velocity | Raise challenge level; block offending ranges; step-up for risky logins | Source ASNs; breached credential overlap | B.5 controls; breached-password checks |
| Certificate expiry | `tls_cert_expiry_seconds` alerts | Renew and reload (SIGHUP) | Why automation failed | 14 and 7 day alerts; automated renewal |
| Clock skew (token failures) | Spike in `nbf` or `exp` rejections | Increase leeway temporarily; fix NTP or chrony | Which hosts drifted | Time sync monitoring; leeway of at most 60 s |
| DNS failure | Resolver errors; outbound deadline counters | Serve stale DNS; use pinned addresses | Resolver health and TTLs | DNS caching and stale-on-error (PLAT-OUT-03) |
| Disk full | Disk usage alert; write errors | Rotate and prune; stop uploads | Temp file orphans; log volume | Quotas; sampling; temp-file sweeps |
| Hash pool saturation | `hash_pool_queue_delay` and rejected counts | Tighten login limits; add a hashing tier | Parameter cost vs hardware; attack traffic | Dedicated pool and memory budget (B.2) |

### E.5 SLOs and alerting

- **OPS-SLO-01** SLIs per route class: availability (non-5xx and not shed; shed responses count as failures because clients experienced them) and latency (p99 below a per-class threshold). Login has its own latency class because the hash cost is intentional.
- **OPS-SLO-02** Targets (examples to tune): 99.9% availability over 30 days; p99 latency objective met in 99% of 5-minute windows.
- **OPS-SLO-03** **Multi-window burn-rate alerts** (the Google SRE workbook pattern): page when the error budget burn rate exceeds 14.4x over 1 hour **and** 5 minutes; page at 6x over 6 hours **and** 30 minutes; open a ticket at 1x over 3 days. Pseudo-expression (quote label values in real PromQL): `sum(rate(http_requests_total{status_class=5xx}[1h])) / sum(rate(http_requests_total[1h]))` compared to `14.4 x (1 - SLO)`.
- **OPS-SLO-04** **Page on symptoms** (SLO burn); everything else is a ticket or dashboard, except hard safety signals that page directly: fd ratio above 0.9, accept-queue overflows, watchdog aborts, certificate expiry under 7 days, memory above 90%, and any `oom_kill` event.
- **OPS-SLO-05** Dashboards: golden signals per route; saturation per core (loop lag, queue delay, connections, buffers); dependencies (latency, errors, breaker state); degradation level and shed counters; deploy markers on every graph.
- **OPS-SLO-06** Every alert is actionable and links its runbook. Review alert noise quarterly and delete alerts nobody acts on.

### E.6 Kill switches, maintenance mode and runtime controls

- **OPS-CTL-01** Switchable at runtime, per target: a route (503 with `Retry-After`), a tenant (PLAT-TEN-06), a feature flag, a dependency (force its circuit breaker open), compression off, rate-limit failure policy overrides, signup off, webhook delivery pause, and a manual pin of the degradation level.
- **OPS-CTL-02** Every switch has a mandatory `expires_at`, so a forgotten switch reverts by itself. Changes take effect on all cores within 1 s through the config snapshot (V1 L4-CONF-01) and are written to the audit log (F.5) with actor and reason.
- **OPS-CTL-03** Control plane: the internal listener, protected by mutual TLS plus an IP allowlist, or a flag service, never the public port. If the control plane is unreachable, the server keeps its last-known configuration.
- **OPS-CTL-04** **Maintenance mode:** 503 with `Retry-After` (seconds or an HTTP date) and a small static body; health, readiness and metrics stay up; an operator allowlist can bypass it for verification.
- **OPS-CTL-05** **Break-glass access** for emergency changes requires stronger authentication and generates an extra-visible audit event and a review ticket.

### E.7 Release engineering and supply chain

- **OPS-REL-01** **Versioning:** semantic versioning for the framework. The public API surface (handler trait, Request and Response, middleware traits, config schema, metric names) is listed explicitly with three stability tiers (stable, preview, internal). Deprecations last at least two minor releases. Metric renames emit **both** old and new names for one release so dashboards do not silently break.
- **OPS-REL-02** **Reproducible builds:** pinned toolchain version, dependency lockfile, hermetic build container. Pin the Mojo compiler version and test a nightly matrix against it separately \[VERIFY\]. Vendor and pin FFI libraries (zlib or libdeflate, the TLS library, Redis client code) with CVE monitoring.
- **OPS-REL-03** **Artifacts:** an SBOM (SPDX or CycloneDX), signed images and binaries (for example with cosign), and build provenance (SLSA-style attestations).
- **OPS-REL-04** **CI gates:** unit and golden tests; conformance on all engines; short differential fuzz run; N simulation seeds; performance regression thresholds (parser throughput, allocations per request, framework overhead); static analysis; license check. Nightly: long fuzz, large seed runs, soak.
- **OPS-REL-05** **Security process:** a `SECURITY.md` with a disclosure address, a triage SLA (critical fixes in 48 hours), and a documented patch and backport policy.
- **OPS-REL-06** **Dogfooding:** your own services run the release candidate first (the canary of the canary).

## F. The framework surface

Everything so far is machinery. This part is what a developer using your framework actually sees, and the principle is a **pit of success**: the secure, bounded, observable way is the default and the unsafe way needs an explicit, greppable opt-out.

### F.1 Developer API

Pseudocode only: Mojo’s metaprogramming and registration syntax must be validated first. \[VERIFY compile-time route tables and parametric registration\]

```
struct LoginReq:
    email: Email
    password: Secret[BoundedBytes[1, 1024]]

fn login(req: Json[LoginReq], ctx: Context, deps: AuthDeps) raises -> Response:
    ...   # returns Ok(Json(tokens)) or raises HttpError(...)

alias routes = RouteTable(
    Route.post['/v1/auth/login', login, Policy(
        public=True,                     # explicit: no auth required
        class_=RateClass.AuthLogin,      # required: every route has a rate class
        priority=P1, sensitive=True,     # no compression, zeroized buffers
        max_body=4 * KiB, rate_fail=Closed)],
    Route.get['/v1/users/{id:u64}', get_user, Policy(
        scopes=['users:read'], priority=P2,
        cache=Private(seconds=60))],
)

fn main():
    Server[Chain[Metrics, SecHeaders, Overload, Cors, RateLimit, Auth, Body, Router], EpollPerCore](
        routes, Config.load()).run()
```

- **FW-API-01** **Typed extractors** declare what a handler needs: `Json[T]`, `Query[T]`, `Path[T]`, `Header[T]`, `Principal`, `Context`, `State[T]` (immutable application state, or per-core clones for resources that are not thread-safe). Extraction and validation happen before the handler runs; failures map to the standard error responses.
- **FW-API-02** **Policy is data attached to each route**, checked by the compiler. Missing mandatory fields are **compile errors**: auth stance (`public=True` or scopes), rate class, priority class, and for non-GET methods a CSRF stance and an idempotency stance. There is no ‘unlimited’ default and no ‘public’ default.
- **FW-API-03** **Responses are typed values:** `Ok[T]`, `Created[T]`, `NoContent`, `Problem`, `Stream`, `File`. JSON is the default; content negotiation is limited to what a route declares.
- **FW-API-04** **Lifecycle hooks:** `on_start` (warm-up), `on_ready`, `on_drain`, `on_stop`. State is built once at startup and passed in; there are no globals.
- **FW-API-05** **Extension points are traits:** `Middleware`, `Engine`, `Authenticator`, `LimiterBackend` (Redis or in-memory), `CacheBackend`, `MetricsSink`, `LogSink`, `Clock`, `Rng`. Anything that talks to the outside world has a trait so it can be faked in tests and simulation.
- **FW-API-06** The route table is introspectable, and OpenAPI, the security test generator (F.3) and the metric label set are all generated from it.

### F.2 Validation

- **FW-VAL-01** **Schema comes from types.** Fields use constraint types (`Email`, `BoundedStr[min, max]`, `Range[Int, lo, hi]`, enums, `Optional`). Validators are generated at compile time and run in one pass without runtime reflection.
- **FW-VAL-02** Unknown fields are rejected by default (PLAT-API-01); duplicate keys are rejected (V1 L3-JSON-03).
- **FW-VAL-03** **Errors are aggregated** (up to 20) into the problem+json body as an `errors` array, each with a JSON Pointer (RFC 6901) `pointer`, a stable `code` and a short message. Values of `Secret` and `sensitive` fields are never echoed.
- **FW-VAL-04** **Strings:** valid UTF-8 only; NFC-normalized for identifiers; control characters rejected except in free-text fields; length limits apply to both bytes and code points. Usernames and handles additionally get case-folding and a confusable **skeleton** check (Unicode UTS #39) so ‘paypa1’-style and mixed-script lookalikes cannot be registered.
- **FW-VAL-05** **Email:** pragmatic syntax check (total length at most 254, domain lowercased and converted to punycode for internationalized names), unique on the normalized form. The only real validation is sending a verification message. Plus-addressing is not stripped by default.
- **FW-VAL-06** **No implicit coercion.** A string where an integer is expected is an error. Numbers are range-checked integers; money is integer minor units (PLAT-API-09).
- **FW-VAL-07** Query and path parameters go through the same system (repeated keys for arrays, with count limits).
- **FW-VAL-08** Cross-field rules live in an explicit `validate()` hook returning typed errors. Checks that need the database (uniqueness) belong in the service layer and must be backed by a database constraint, which is the source of truth when two requests race.
- **FW-VAL-09** Validation runs after authentication and rate limiting and before expensive work, so unauthenticated garbage costs as little as possible.

### F.3 Test kit

- **FW-TEST-01** `TestClient` drives the **entire chain** through in-memory byte pipes (no sockets) with an injectable `Clock`. It supports keep-alive sequences, split reads, pipelining, and sending raw bytes for protocol-level tests.
- **FW-TEST-02** In-memory fakes for every external trait (Redis, database, outbound client, clock, random) with **fault injection**: latency, errors, partitions, timeouts.
- **FW-TEST-03** Property-based request generators (valid and malformed) with invariants: no 5xx for malformed input, every response has a request id, every header is valid, no response without a matching request.
- **FW-TEST-04** Snapshot tests for the generated OpenAPI document and the error catalog; contract tests generated from OpenAPI.
- **FW-TEST-05** **Application-level simulation:** users can run their own app under the same simulated clock and network as the server’s own tests (V1 14.3). Very few frameworks offer this.
- **FW-TEST-06** **Generated security tests from the route table:** for every non-public route assert 401 with no credentials, 401 with a tampered token, 403 with insufficient scope, and the cross-tenant check (PLAT-TEN-05).
- **FW-TEST-07** **Dev server:** hot reload, readable errors with stack traces, a request inspector and the OpenAPI UI. These are compiled out of release builds, not just disabled by a flag.

### F.4 Secure-by-default posture

| Concern | Default | How to override |
| --- | --- | --- |
| Authentication | Every route requires it | `public=True` (greppable) |
| Unknown request JSON fields | Rejected | Per-route `ignore_unknown` |
| Request body size | 64 KiB | Per-route, explicit |
| CORS | No origins allowed | Config allowlist |
| Cookies | Secure, HttpOnly, SameSite=Lax | Per-cookie, explicit |
| Security headers | On for every response | None (baseline is mandatory) |
| `Server` and version headers | Never emitted | None |
| Compression | Off for `sensitive` routes | None for sensitive |
| Rate class | Required on every route | None (compile error) |
| Error bodies in production | Generic | Dev builds only |
| Outbound redirects | Off | Per-call, bounded |
| Outbound to private ranges | Denied | Egress allowlist with justification |
| Trusted proxies | None | Config |
| Allowed hosts | Required in production | Config |
| Debug and admin endpoints | Internal listener only, mutual TLS | None |
| Log redaction | Authorization, cookies, secrets, sensitive bodies | Extend only |
| Every wait and every queue | Has a timeout and a bound | `unsafe_allow_unbounded` (V1 L4-CONF-02) |

### F.5 Audit logging and data governance

**Audit log (separate from operational logs)**

- **AUD-01** Events: authentication success and failure, MFA enrollment and removal, password change and reset, session and token revocation, API key create, rotate and revoke, role and permission changes, admin actions, kill-switch changes (OPS-CTL), data export and deletion, configuration changes, tenant changes. Fields: event id (ULID), UTC timestamp, actor (principal or system), tenant, action, target, outcome, request id, resolved client IP, truncated user agent, a before-and-after summary **without secrets**, and a reason or ticket reference.
- **AUD-02** **Tamper evidence:** append-only storage separate from application logs, with a hash chain (each record includes the previous record’s hash and periodic signed checkpoints are anchored elsewhere) or write-once object storage. The application’s role is write-only.
- **AUD-03** **Delivery:** through a durable local buffer so events survive a sink outage. Policy per event class: for high-risk actions (admin changes, key issuance) **refuse the action if the audit record cannot be durably queued**; for low-risk events, buffer to a cap and count drops.
- **AUD-04** Never record secrets, tokens, passwords or full personal payloads; use ids and references.
- **AUD-05** Retention follows policy (for example a year hot and longer cold). Access to the audit log is itself audited.

**Data governance**

- Email addresses, IP addresses, user agents and device fingerprints are personal data in many regimes. Minimize what you store, document the purpose of each field, set retention (for example IPs in logs for 30 to 90 days), keep user ids rather than emails in operational logs, and support export and erasure workflows that account for caches and backups.
- Legal obligations vary by jurisdiction and change over time (for example India’s Digital Personal Data Protection Act, 2023 and its rules). Confirm current requirements with qualified counsel; this specification does not give legal advice.

## Appendix A: Additional conformance tests (extending V1 section 14)

| Test ID | Assertion |
| --- | --- |
| EXT-SSE-resume-old-id-sends-resync | A `Last-Event-ID` older than the replay ring yields a `resync` event, not a silent gap |
| EXT-SSE-slow-consumer-bounded | A consumer that never reads cannot grow server memory past its queue cap |
| EXT-WS-origin-mismatch-403 | A WebSocket handshake from a non-allowlisted origin is refused |
| EXT-WS-unmasked-client-frame-1002 | An unmasked client frame closes with 1002 |
| EXT-WS-invalid-utf8-across-fragments-1007 | Invalid UTF-8 split over fragments closes with 1007 |
| EXT-WS-autobahn-suite-passes | The Autobahn test suite passes (excluding deliberately unsupported extensions) |
| EXT-UP-filename-never-a-path | A filename of `../../etc/passwd` never affects the storage path |
| EXT-UP-boundary-at-chunk-edge | A boundary split across read chunks is detected |
| EXT-UP-temp-file-cleanup-after-abort | An aborted upload leaves no temp file after the sweep |
| EXT-STATIC-traversal-matrix | Encoded and double-encoded traversal, symlink escape and dotfile requests all fail |
| EXT-STATIC-etag-stable-across-instances | Two instances serve identical ETags for identical content |
| EXT-H2-rapid-reset-triggers-goaway | A reset flood causes GOAWAY with ENHANCE\_YOUR\_CALM within the budget |
| EXT-H2-continuation-flood-closes | An endless CONTINUATION sequence is cut off at the byte and frame caps |
| EXT-H2-hpack-bomb-aborts-during-decode | Decoded size is enforced while decoding, not after |
| EXT-H3-early-data-unsafe-method-425 | A trusted `Early-Data: 1` request with POST gets 425 |
| AUTH-JWT-alg-none-rejected | A token with `alg: none` is rejected |
| AUTH-JWT-hs-with-public-key-rejected | An HS256 token signed with the RSA public key is rejected |
| AUTH-JWT-kid-injection-inert | Path, SQL and URL payloads in `kid` have no effect |
| AUTH-JWT-jwks-refresh-single-flight | 1000 concurrent requests with an unknown kid trigger one refresh, at most one per 60 s |
| AUTH-PW-enumeration-timing-equal | Unknown-user and wrong-password paths are statistically indistinguishable in response and timing |
| AUTH-PW-hash-pool-sheds-not-starves | Under login flood, non-login routes keep meeting their latency SLO |
| AUTH-REF-reuse-revokes-family | Reusing a rotated refresh token outside the grace window revokes the family |
| AUTH-REF-concurrent-refresh-one-winner | Two simultaneous refreshes yield exactly one new pair (the loser gets the grace behavior) |
| AUTH-SIG-replayed-nonce-rejected | A repeated signed request inside the window is rejected |
| PLAT-TEN-cross-tenant-isolation | No route returns another tenant’s data with valid credentials |
| PLAT-SSRF-rebinding-pinned | A hostname that resolves to a public address then a private one never connects privately |
| PLAT-SSRF-ipv4-mapped-ipv6-blocked | `::ffff:127.0.0.1` and variants are denied |
| PLAT-OUT-redirect-strips-credentials | A cross-origin redirect drops Authorization and cookies |
| PLAT-CACHE-single-flight-failure-shared | One failed backend fetch fails all waiters once and is negatively cached |
| INT-Q-lost-wakeup-window | A producer pushing during the consumer’s drain is never missed |
| INT-TMR-discontinuity-extends-deadlines | A simulated 60 s clock gap does not mass-expire connections |
| INT-URING-cq-overflow-recovers | Forced CQ overflow is detected and recovered without losing events |
| OPS-DEP-sigterm-zero-errors-k8s | A simulated pod deletion under load produces zero failed requests |
| OPS-CTL-switch-expires | A kill switch reverts at `expires_at` without intervention |
| AUD-refuse-action-when-audit-unavailable | A high-risk action is refused when its audit record cannot be queued |

## Appendix B: Header handling reference

| Header | Direction | Server behavior |
| --- | --- | --- |
| Host | In | Required for 1.1; exactly one; checked against allowed\_hosts |
| Content-Length, Transfer-Encoding | In | Strict framing (V1 4.4) |
| Content-Type | In | Must match the route’s declared body type, else 415 |
| Content-Encoding | In | Rejected unless request decompression is enabled (8.4) |
| Expect | In | Only `100-continue` |
| Authorization | In | Exactly one; strict parsing; redacted in logs |
| Cookie | In | Lazy, bounded parse |
| X-Forwarded-For, X-Forwarded-Proto, Forwarded | In | Honored only from trusted proxies |
| X-Request-Id, traceparent | In | Validated and propagated (6.1) |
| Origin, Access-Control-Request-\* | In | CORS and WebSocket origin checks |
| Sec-Fetch-Site | In | Optional CSRF guard |
| Idempotency-Key | In | Idempotency layer (8.1) |
| Early-Data | In | Trusted proxy only; 425 on unsafe methods |
| Last-Event-ID | In | SSE resume |
| Range, If-Match, If-None-Match, If-Modified-Since, If-Unmodified-Since, If-Range | In | Conditional and range logic (8.2) |
| Upgrade | In | Ignored, except WebSocket on opted-in routes |
| Date | Out | Cached, once per second |
| Content-Length, Transfer-Encoding, Connection | Out | Server-owned |
| Vary | Out | Set whenever the representation depends on a request header |
| ETag, Cache-Control | Out | Per route policy; `no-store` for auth |
| Retry-After | Out | On 429, 503 (jittered); on 202 for operations |
| RateLimit-\* | Out | On limited routes (names configurable) |
| Set-Cookie | Out | One line per cookie, hardened defaults |
| Location | Out | Built from the canonical base URL, never from Host |
| Deprecation, Sunset | Out | Deprecated routes |
| X-Request-Id | Out | Always |
| Strict-Transport-Security | Out | Only when the request arrived over TLS |

## Appendix C: Linux settings and tools cheat sheet

| Setting or tool | Why |
| --- | --- |
| `net.core.somaxconn`, `net.ipv4.tcp_max_syn_backlog` | Accept and SYN queue ceilings (V1 8.9) |
| `net.ipv4.tcp_slow_start_after_idle=0` | Keep-alive connections keep their congestion window |
| `net.ipv4.tcp_mtu_probing=1` | Survives path-MTU blackholes |
| `net.ipv4.tcp_rmem`, `net.ipv4.tcp_wmem` | Bound per-socket kernel memory |
| `net.ipv4.ip_local_port_range`, `tcp_tw_reuse` | Outbound connection capacity |
| `fs.file-max`, `fs.nr_open`, `RLIMIT_NOFILE` | File descriptor ceilings |
| `kernel.io_uring_disabled` | Whether io\_uring is allowed (kernel 6.6 and later) |
| `vm.dirty_*`, THP mode | Writeback and compaction latency |
| cgroup v2 `cpu.max`, `cpu.stat`, `memory.max`, `memory.high`, `memory.events`, `memory.stat`, pressure files | Quotas, throttling, OOM signals, kernel socket memory, PSI |
| `ss -ltn`, `ss -tin` | Accept queue depth; per-connection TCP internals |
| `nstat -az` | Kernel counters (ListenOverflows, retransmits) |
| `perf`, `bpftrace`, BCC tools | CPU profiles, run-queue latency, retransmits, off-CPU time |
| `tcpdump`, `ethtool -S`, `mpstat -I` | Packet-level, NIC and interrupt diagnosis |
| `h2spec`, Autobahn, wrk2, HTTP Garden | Protocol conformance and load tools |

## Appendix D: Additional Mojo items to verify (continuing V1 section 17)

19. SHA-1 and base64 for the WebSocket accept key (base64 exists in the stdlib; SHA-1 and SHA-256 likely need FFI), and HMAC.
20. The `openat2` syscall and its `open_how` structure through FFI (EXT-STATIC-01).
21. io\_uring bindings (liburing or raw syscalls), registered buffers, provided buffer rings, multishot operations.
22. Futex and eventfd access for the parking and wake protocols (INT-Q-03, INT-Q-04).
23. An Argon2 implementation or binding (the reference C library) and its memory behavior (AUTH-PW-01).
24. A TLS library binding if in-process TLS is ever pursued (EXT-TLS).
25. Fast SIMD UTF-8 validation (WebSocket text, JSON, identifiers).
26. A zeroization primitive the optimizer cannot remove (AUTH-PW-08).
27. Thread pinning, per-thread arenas and first-touch NUMA behavior (INT-MEM-07).
28. Compile-time route tables with typed policy and compile errors for missing policy fields (FW-API-02).
29. Whether `epoll_pwait2` and `SO_ATTACH_REUSEPORT_CBPF` are reachable through the FFI layer (INT-TMR-05, V1 L4-LB-02).
30. Reading `/proc` and cgroup files efficiently for the saturation signals (V1 L3-OVL-01).

## Appendix E: A realistic plan for your first 90 days

This volume is a map, not a sprint plan. Built in full, it is a multi-quarter effort for one engineer, so a 90-day goal should be a **vertical slice** you can run for real behind your edge proxy.

**The slice:** the V1 parser and serializer (zero-copy, strict), the thread-per-connection engine (E1), the handler contract, the router, and the parity middleware that matters most for your auth service (correlation IDs, body limits, timeouts with real cancellation, GCRA rate limiting on Redis, overload gate, security headers, CORS, metrics on the internal listener), plus the JWT validation and a hashing pool design (B.1, B.2). Run it behind Caddy with canary traffic.

| Weeks | Focus | Exit check |
| --- | --- | --- |
| 1 to 2 | V1 M0 spikes; a Go prototype of the incremental parser and the connection state machine to learn the semantics cheaply | Prototype passes your own byte-by-byte and pipelining tests; every \[VERIFY\] item has a written answer |
| 3 to 5 | Mojo parser and serializer; simulation harness skeleton with Clock and Network seams; differential fuzzing against a known parser | Corpora green; first seeds running nightly |
| 6 to 8 | E1 engine, handler contract, router, error mapper; body, timeout and security-header middleware | Conformance suite green; hello-world behind Caddy |
| 9 to 10 | Rate limiting (GCRA, Redis, fail policies), overload gate, metrics and health on the internal listener, graceful drain | Chaos tests: SIGTERM under load, Redis down, slow client |
| 11 to 12 | JWT validation, parity replay against your Express service, soak test, canary at 1% | Replay diff reviewed; soak flat; rollback rehearsed |

Defer for later quarters: the epoll engines (E2 and E3), HTTP/2, WebSocket, SSE, uploads, multi-tenancy, and io\_uring. The E1 engine comfortably serves an auth service of modest scale, and everything above the engine contract carries over unchanged when you add E3.
