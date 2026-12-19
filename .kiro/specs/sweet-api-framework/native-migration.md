# Mojo runtime migration

> **Finalized · 2026-12-19 (Asia/Kolkata) · N1 dependency boundary**
> Shipped features, tools and fallbacks use Mojo. Only enumerated OS operations
> may cross private platform bindings. Independent oracles stay outside the shipped
> build and runtime. An OS-installed codec still fails [Req 26](requirements.md#requirement-26-runtime-dependencies).
> [Admission of each binding](mojo-stability.md), migration tasks and release evidence remain open.

[Architectural review](requirements.md#architectural-review)

[S1](mojo-stability.md) applies to every migration step. Keep the existing Linux adapter
for study. Its unmarked Mojo OS bindings block implementation and release.

**Decision N1 · 2026-12-12 · accepted by the owner.** Sweet's runtime and libraries
must be Mojo. OS interfaces and separate verification tools are allowed. This replaces
the dependency choices in DR-04, DR-06, DR-15, DR-17, DR-27 and DR-28 and the borrowed
compression option in A8b-5.5. Other parts of those decisions still apply. Keep the
[Mojo pin and Flare study](../../../sweet/.specify/memory/constitution.md).
The bootstrap cutover is partial. The release gates below remain binding.

## Observed bootstrap on 2026-12-13

The Linux x86-64 worker uses 128 slots, 8 KiB reads and a ten-second deadline renewed after each completed persistent reply. One response can be pending per connection. The slot retains unread pipeline bytes until the previous write finishes. Exact paths accept optional method selection, GET can answer HEAD, and the handler sees a separate query and owned body bytes. Use `request.text()` when a schema requires UTF-8. Headers and trailers share an 8 KiB and 100-field budget, paths have 2 KiB, queries have 4 KiB and the default configurable body limit is 10 MiB. Total non-body framing is capped at 64 KiB. Duplicate fields, unsupported transfer codings, Expect and upgrades are rejected. Chunk extensions are validated and discarded. Trailer fields stay separate. The 2 MiB response budget is checked before wire concatenation. Handler-side allocations still need their own limits.

The [client](../../../src/sweet/client/protocol.mojo) has a standalone, deadline-bound [epoll channel](../../../src/sweet/reactor/outbound.mojo). The synchronous caller waits and must stay outside the server loop. It uses one IPv4 connection per HTTP/1.1 exchange. The response decoder recognizes interim responses, HEAD, 204, 304, chunked, fixed and close-delimited bodies. The shared [JSON codec](../../../src/sweet/json/serializer.mojo) includes a typed object writer with escaped-byte accounting. Schema generation, streaming and allocation measurements remain open.

[DNS](../../../src/sweet/client/dns_wire.mojo) can query an explicitly configured IPv4 recursive peer for A or AAAA records, with bounded pointer traversal, in-answer CNAME resolution, TTL caching and one TCP retry on truncation. IPv6 dialing, family racing, separate alias follow-up queries, worker cancellation and a shared resolver scheduler remain open. The [PostgreSQL exchange](../../../src/sweet/postgres/wire.mojo) accepts explicit trusted loopback only, one parameterized statement, text parameters and bounded rows. It rejects credential challenges. Remote authentication, TLS, transaction pooling and recovery remain gated. See [transport commands](../../../docs/getting-started.md).

[The build audit](../../../verification/differential/native.py) compares direct dependencies, GNU link inputs, recursive loader paths and hashes of four binaries with a minimal build. It observes dynamic loading during offline CLI source checks. This leaves compiler archive internals, live traffic and error-path loading unaudited. The [formal runner](../../../verification/README.md) checks selected Mojo request framing and readiness decisions. It does not cover the full protocol or an entire worker.

The old loaders, installation steps and three Git links have been removed from the project. Existing local checkouts are ignored and preserved. Replacing old wrapper imports requires migrating callers to the typed server and codec APIs. The retirement of the old code does not establish full feature parity.

## What may ship

1. Use the pinned Mojo language and standard library first. Compile a small fixture on
   that pin and inspect its dependencies before adopting an API. Where it lacks a required
   capability, implement the supported contract entirely in Mojo. A port must include
   the full path through errors, cleanup and edge cases. Record provenance and retain
   applicable notices for adapted code. Document unsupported features explicitly.
2. Put direct OS calls behind private, target-specific Mojo modules under `sweet.platform`.
   Allow only enumerated system operations such as socket I/O, polling, clocks, entropy,
   signals, thread control, memory mapping and files. Prefer standard APIs when equivalent.
   Test ABI sizes, alignment, return widths, errors and interrupted calls on each target.
   Expose typed outcomes and owned resources to the rest of Sweet. Keep parsing, address
   conversion, resolution, scheduling and retries in Mojo.
3. Account for the compiler's own runtime and required system ABI using a minimal Mojo
   binary on the same pin and target. Review each addition by symbol and purpose. A matching library name alone never grants access to all its functions. The
   OS allowance does not cover a protocol or codec library installed by the OS.
   Prohibit foreign libraries through static links, dynamic loading, transitive wrappers,
   generated foreign objects, plug-ins or helper processes in **every** shipped feature.
   A runtime component cannot delegate its work to a command-line program.
4. Ship the [Sweet AX query engine, language service and migration tools](../sweet-agent-experience/design.md)
   in Mojo. Keep the Python AX pilots in the separate verification environment.
   Build infrastructure, TLC, Lean, test drivers, independent reference programs and benchmarks
   may run separately. Keep them out of application builds, packages and startup. Store
   fixtures as data. A user-selected database or upstream HTTP service is a protocol peer.
   Sweet implements its side of that protocol in Mojo.
5. For unsupported capabilities report a stable `unsupported_capability` with feature,
   target, and config path or operation ID at check/startup, or as a typed error before
   use for dynamic inputs. Show enabled capabilities and selected reactor in inspection
   output. No silent fallback to weaker security, an external implementation or fake data.

## Replacement contracts

| Current evidence or old decision | Mojo target | Exit condition |
|---|---|---|
| [HTTP server](../../../src/sweet/server/http.mojo) uses the [Mojo request parser](../../../src/sweet/http/parser.mojo) | Incremental scalar `HttpParser` with separate request and response modes | Framing gate below, real targets and ordered pipelined replies |
| [Native JSON subset](../../../src/sweet/json/serializer.mojo) | Shared Mojo JSON reader and bounded writer with typed schema adapters | Same bytes and diagnostics across in-process, wire and tooling fixtures |
| [DNS cache and literals](../../../src/sweet/client/dns.mojo) | Mojo DNS client querying configured recursive servers over the reactor | Answer correlation, deadlines, TTL and truncation tests below. Never return a hostname as a resolved address |
| [TCP server](../../../src/sweet/server/tcp.mojo) uses [epoll](../../../src/sweet/reactor/epoll.mojo) | One Mojo reactor per worker with Linux epoll first. Optional direct io_uring interface later | Real multi-client tests, drain, descriptor reuse, backpressure and cancellation on each backend |
| [Log sink](../../../src/sweet/logging/sink.mojo) uses the shared [platform adapter](../../../src/sweet/platform/linux.mojo) | Reuse platform socket operations and Mojo address encoding | Fault-inject setup, sends and close. Verify file descriptor count after failures |

### HTTP and JSON

Return consumed bytes plus need-input, complete or typed failure from each parse step.
Advance monotonically. Resume at the first unexamined byte. A complete message leaves
the next byte untouched. Track buffer leases independently from the parser state.
Use [RFC 9112 framing](https://www.rfc-editor.org/rfc/rfc9112.html#section-6.3)
with Sweet's strict rejection policy in [P-S1–4](tasks.md). Exercise chunk extensions,
trailers, overflow, EOF in each state, bodyless responses including HEAD and 204, interim
responses, and close-delimited responses. Never pool a connection with unresolved framing.

Check every split of short fixtures and seeded fragmentation of long inputs. Compare
message boundaries, actual method/target or status, fields, body, errors and unread suffix
against independently labeled fixtures. Require at least 10 million differential fuzz
inputs before release, zero known crashes and zero unexplained differences. Run references
out of process. Record intentional policy differences and minimize every mismatch into a
regression. Keep this correctness gate even if SIMD never ships.

Use [RFC 8259](https://www.rfc-editor.org/rfc/rfc8259.html) syntax with an explicit
Sweet profile. Validate UTF-8, escapes, surrogate pairs, number grammar and exact end of
input. Reject duplicate decoded object keys, unpaired surrogates, non-finite output and
out-of-range conversions. Bound bytes, nesting, token length, member counts and scratch
before growth. Decode into declared types directly. Borrow only contiguous unchanged
values while live. Unescape into budgeted storage. Check malformed and round-trip
corpora, equivalent escaped keys, embedded NUL, exact integer boundaries, arbitrary
splits and one-byte-short writes. Return a bounded field path and offset on failure.

### DNS and reactor

Start with address literals, a bounded hosts snapshot and explicit resolver configuration.
Support A and AAAA, bounded CNAME traversal, UDP and TCP retry on truncation within
one deadline. Match the endpoint tuple, transaction ID and question before accepting
a response ([RFC 5452 §9.1](https://www.rfc-editor.org/rfc/rfc5452.html#section-9.1)).
Limit outstanding queries, bytes, labels, compression hops and retries. Reject pointer
cycles and out-of-range offsets. Use monotonic expiry and distinguish negative answers
from transport failures per [CLI-06](../sweet-http-client/requirements.md) item 9.
Test a scripted nameserver, wrong IDs, late packets after cancellation, TTL zero,
family races and split TCP frames. No implicit NSS plug-ins or blocking resolver fallback.

Use nonblocking sockets with [level-triggered epoll](https://man7.org/linux/man-pages/man7/epoll.7.html)
for the first Linux backend. Bound work per turn. Enable writable interest only while
needed and suppress reads at high water. Track a slot generation in readiness events,
reject stale events after descriptor reuse, and keep unsent bytes through short writes.
An event grants a chance to attempt I/O. Only the actual I/O result advances the cursor.
Model readiness separately from kernel-owned operations in the optional completion backend.
Run the same scripted partial-I/O, timeout, peer-close and drain traces against both.
Select a backend before accepting work. Never change ownership rules under live requests.

## Why start with scalar parsing and epoll

Scalar parsing gives every vectorized path an executable reference for offsets, bounds
and fragmented input. A readiness backend lets us test connection state and borrowing
without also modeling outstanding kernel buffer ownership. These choices minimize the
first correctness surface. Neither has a measured speed advantage in Sweet yet. Run the
[performance profiles](implementation-roadmap.md#performance-gate) with the same workload,
connection budget and enabled features. Include bytes copied, syscalls per request, CPU
per correct completion, buffer occupancy and tail latency. Retain failing cases.

## Cutover sequence

- [ ] **0 · Inventory.** Capture the current imports, loaders, installer, tests and
  tracked gitlinks. Snapshot behavior as test data. Use the protocol contracts to adjudicate
  known defects such as the literal root path. Prove the pinned platform ABI and a minimal
  application build. Record the baseline system dependencies and start the audit below.
- [ ] **1 · In process.** Implement scalar HTTP and JSON independently of sockets.
  Run the same handler, validation, serialization and failure fixtures from [milestone 1](tasks.md).
  Keep native contract tests for the removed JSON wrapper and extend the corpus.
- [ ] **2 · One worker.** Implement the platform module and epoll reactor. Move sockets,
  log sinks, timers and lifecycle events. Switch the server and parser together. Extend
  native socket and parser contracts. Run profiles A and C and the HTTP correctness
  gate. Retire the old adapters. A failed cutover blocks release.
- [ ] **3 · Outbound.** Replace the DNS placeholder. Reuse the reactor, HTTP response
  parser and JSON codec for the client. Exercise real loopback sockets and PostgreSQL
  with an explicit supported authentication mode before claiming profile B.
- [ ] **4 · Clean build.** Remove obsolete wrapper exports, test targets, installation
  steps, link flags, CI caches and setup instructions. Check that [setup](../../../scripts/install-deps.sh) uses only the lockfile and no vendor directory or obsolete system dependency. Re-run the audit from a fresh checkout.
- [ ] **5 · Optimize.** Compare optional Mojo SIMD to scalar and io_uring to epoll
  under the [roadmap gates](implementation-roadmap.md). Keep the simpler Mojo paths
  available. Publish the release migration notes and measured tradeoffs.

## Release audit

Run for the default build, each optional adapter, and supported combinations on every
advertised target. Fail closed on an unexplained dependency.

* Build with the pinned toolchain alone, no vendor tree, development libraries,
  network fetches or verification tools. Inventory source imports, generated inputs,
  foreign-call sites, build commands, archives and link maps, including static objects.
* Inspect packaged files and recursive dynamic dependencies. Compare them to the
  reviewed toolchain and OS baseline. Trace library opens and child execution during
  startup, requests, fallback, errors and shutdown. Exercise a test-only forbidden
  static dependency and a late-loaded one to show the checks catch both.
* Publish a stable report containing target, pin, features, evidence path, offending
  dependency, introducing module or link input and exemption basis for OS calls.
  Use the [SW301 diagnostic](design.md#agent-and-developer-interface) for violations.
  A contributor must be able to locate the first forbidden edge from one diagnostic.

## Capabilities held behind the same rule

| Area | Release decision |
|---|---|
| HTTPS, JWT signatures, database authentication and TLS | Require reviewed Mojo implementations, known-answer and negative tests, peer validation where applicable and independent review before enabling. No automatic downgrade. Explicit HTTP behind separately managed TLS termination remains a deployment choice. |
| HTTP/2 and HTTP/3 | Defer until Mojo framing, HPACK or QPACK, stream control and required transport security pass interoperability and resource tests. No nghttp2 or foreign QUIC provider. |
| PostgreSQL, MySQL and SQLite | Prioritize the Mojo PostgreSQL wire client. Defer MySQL transport. SQLite SQL generation can proceed independently. Embedded execution requires a compatible Mojo engine, with persistence, locking and recovery evidence. No libsqlite3 exception. |
| Compression and other codecs | Start with identity encoding. Advertise only fully implemented, bounded Mojo codecs. Gate gzip, deflate, Brotli and task compression separately. No vendored zstd or LZ4 fallback. |
