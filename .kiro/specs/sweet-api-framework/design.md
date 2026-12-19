# Sweet operation and runtime design

[Architectural review](requirements.md#architectural-review)

**Current work.** Follow [S1](mojo-stability.md), [philosophy](philosophy.md), [Canonical Operation IR](operation-ir.md), and the [worker execution model](execution-model.md).
This design specifies behavior while implementation waits for stable APIs. The compiled
example below is historical feasibility evidence. Its `Variant`, `isa` and numeric
dependencies fail admission. Leave the representation undecided.

**Decision, 2026-12-12 (unified 2026-12-13).** Make ONE canonical `OperationSpec` + `SchemaNode` IR ([operation-ir.md](operation-ir.md)) the single source of truth for routing, validation, serialization, error mapping, DI, OpenAPI 3.1, AX discovery, and derived verification obligations across all five transports (`HTTP/1.1`, [HTTP/2](../sweet-http2/design.md), [HTTP/3](../sweet-http3/design.md), [WebSocket](../sweet-websocket/design.md), and [SSE](../sweet-sse/design.md)). Build and freeze wiring once via `AppPlan.freeze()`, materialize core-private `!Send` state per worker (Actix-web model), execute simple operations directly, and detach 64 KiB `RequestArena`s into 256-byte `PendingSlot`s before parking on I/O.

## One endpoint from declaration to test

Consider a lookup with a test repository. This is the core of the [compiled example](../experiments/endpoint.mojo).

```mojo
comptime Lookup = Variant[User, UserMissing]

trait Users:
    def lookup(self, id: Int) -> Lookup:
        ...

def get_user[T: Users](users: T, id: Int) -> Lookup:
    return users.lookup(id)
```

The caller can supply a fixture or an empty store. Nothing in this function can look up
a database by string. A compiler error points at an incompatible adapter. The closed
result prevents returning an unrelated failure. A separate build check must still
ensure every allowed failure has a mapping. A catch-all branch can silently hide a new tag.

For a complete route, this is the **proposed declaration shape**, shown as pseudocode.
The final spelling is gated on a compiled fluent example. Users declare the fields once.

```text
users = Route.get("users.get", "/users/:id")
    .path(id = DecimalInt(0, 2147483647))
    .use(authenticate)
    .handle(get_user)
    .respond(User, 200)
    .fail(UserMissing, 404)

app = App().provide(DbPool).provide(UserRepo).provide(Verifier).route(users).build()
test_app = App().provide(FixtureUsers).provide(TestVerifier).route(users).build()
```

The route binds a handler whose signature supplies its port and result types.
The schema provides the decoder and public wire format. The authentication middleware
requires a Verifier and provides a Principal for downstream code. It contributes Denied
(401) even when the handler has no auth parameter. Route validation contributes
ValidationError (422). The route adapter projects the ports actually used. The handler
receives no general resolver. A route without auth, ports or a body should need only
an ID, method, path, handler and response codec with defaults for successful status.

| Input to the worked route | Observable behavior | Calls to Users |
|---|---|---|
| GET /users/7, valid credentials, fixture has 7 | 200 with a User | 1 |
| Same call, empty store | 404 with UserMissing | 1 |
| GET /users/2147483648, valid credentials | 422 at path.id | 0 |
| GET /users/7, missing credentials | 401 with Denied | 0 |
| GET /users/me with a separate static route | Static route wins | 0 |
| POST /users/7 when only GET is registered | 405 with Allow listing GET | 0 |
| GET /other | 404 before domain dispatch | 0 |

The compiled probe covers the status-only subset without auth, serialization or sockets.
The [graph model](../experiments/contract.py) separately exercises middleware and wiring.
The [AX pilot](../sweet-agent-experience/experiments/README.md) checks a smaller compiled
declaration against an offline reader. Joining the complete graph and production operation
under a single Mojo declaration remains the first implementation gate.

## What Sweet takes from Effect

[Effect's success, error and requirement types](https://effect.website/docs/v3/getting-started/the-effect-type)
make interactions inspectable before running them. [Layers](https://effect.website/docs/v4/requirements-management/layers)
make construction dependencies explicit. [Scopes](https://effect.website/docs/v3/resource-management/scope)
give resources an exit path. Sweet adopts these semantics with a different execution model.

| Concept | Sweet decision | Work paid per request |
|---|---|---|
| Success A | Typed output and codec | Encode once into owned write storage |
| Expected error E | Closed tagged result, stable error code and wire mapper | Branch on tag, render bounded fields on failure |
| Requirements R | Named ports, checked provider graph, narrow typed arguments | Borrow selected worker or request fields |
| Layer | Provider declares inputs, output, acquisition errors and scope | No construction of worker providers |
| Scope and exit | One owner records completion, interruption or defect and unwinds resources | Fixed state plus explicitly acquired resources |
| Retry schedule | Explicit at an outbound operation with clock, jitter source and replay policy | No implicit replay of a handler or transaction |

An operation description is inert. Building validates and freezes it. Starting the app
acquires real resources. The test runner can execute the same route with test providers
and a manual clock. Direct Mojo functions are eager when called. V1 requires neither a
per-request instruction tree nor a fiber interpreter, implicit global context, Python
runtime or a new compiler pass. The descriptor records declared effects. Undeclared effects
or hidden globals in application code are outside what this type contract can prove.

### Composition rules

* Sequence two operations by feeding the first success to the second. On failure skip the
  second. The resulting error set is the union minus tags explicitly handled. Add the
  recovery operation's errors and requirements. Never erase an error by converting it to text.
* Track required ports through **ordered** stages. A stage may read only earlier outputs or
  provided roots. Subtract a provided port only downstream on branches where it exists.
  A provider's own inputs remain requirements. A scoped override is explicit at composition,
  with a single winner for each port. Reject duplicate providers and cycles with the full path.
* Separate worker acquisition errors from per-call errors. A provider acquired once per
  worker may not retain a request value. Session, transaction, principal and cursor are
  scoped borrows. Project them into functions that request them. Freeze bindings, while
  keeping mutable pool state local to its owning worker.
* The transport adapter owns RequestContext, containing trace, deadline, cancellation
  and bounded scratch. It passes domain values and narrow ports down. Keep the existing
  HttpServer callback shape as a compatibility adapter. Convert legacy raises once there.
  New hot functions have one expected failure channel. Setup may raise.
* Middleware enters in registration order. Unwind only entered stages, in reverse.
  Short circuits skip the handler. Run a route-local mapper before the global fallback.
  Defects are sanitized, recorded separately from declared failures, and never retried
  automatically. Process aborts cannot be recovered by a result wrapper.
* Model asynchronous operations explicitly as ready or pending. A pending operation stores
  a bounded continuation, deadline and owned arguments in a worker slot. Resume through
  the same operation identity. No stack borrow survives suspension. Exhaustion is an
  observable refusal. A blocking adapter requires a bounded off-reactor executor.
  Child work inherits the tighter deadline. Join or cancel children before releasing their
  borrowed scope. Detached work must cross the task ownership and durability interface.

## How a declaration becomes hot code

See [operation-ir.md](operation-ir.md) for the normative `CanonicalOpIR`, `Outcome[A, E]`, `AppPlan.freeze()`, and Profile-Stratified Hybrid Lowering contracts.

1. **Single-source build-time freeze (`AppPlan.freeze()`):** Normalize method, path segments, named captures, `FromRequestParts` metadata extractors, at-most-one `FromRequest` body consumer (Axum single-body law), Sucrose static field-usage bitmask (Elysia v2: skip query/cookie/body work when unread), ordered middleware, `FromRef`-narrow port edges, `Ref:Rain`-deduplicated `SchemaNode`s (`structural_digest` separated from `doc_digest`), `Exact Mirror` output projections, RFC 9457 Problem Details error mappings, and budgets into ONE immutable `AppPlan`. Derive runtime dispatch, validation, OpenAPI 3.1, JSON Schema, typed client metadata, `CardinalityGuard` route labels, provider waves, test fixtures, AX `semantic-graph.v1.json`, and capability-derived verification obligations from it. Require explicit stable operation IDs. Dense runtime indices are local to a build and never durable IDs.
2. **Pre-handler contract ergonomics & per-worker `!Send` materialization:** A fluent builder is setup syntax (preferring Elysia v2's contract-before-handler readability). `AppPlan.freeze()` validates the whole graph once; `Runtime.start()` materializes core-private `!Send` `RuntimeContext` instances per worker (Actix-web model) — zero `Arc`, zero cross-core locks on the hot path. No runtime plugin mutations after start.
3. **Hybrid `.rodata` Router (Static MPH + Flat DFS Radix):** Partition exact static routes into a `.rodata` Minimal Perfect Hash (or length-bucketed SWAR switch) for O(1) dispatch, and parameterized/wildcard routes into a **pointer-free, DFS-packed flat `Array[CompactNode]`** (16 bytes/node = 4 nodes/cache line, `UInt16` child offsets). Match the most specific **complete path** first (literal > nonempty parameter > terminal wildcard). Reject ambiguous shapes, duplicate capture names, and nonterminal wildcards at freeze time (`SW203`). Select method via bitmask; emit `405` + `Allow` for disallowed known methods ([RFC 9110 §15.5.6](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5.6)). Never fall back to a less specific route after method or validation failure.
   - At composition use an ordered `List[RouteDecl]` for registration and a `Dict[RouteKey, Int]` only for normalized duplicate lookup. Sort normalized keys before assigning dense frozen indexes. Never expose iteration order or a dense index as a stable operation ID. Freeze to immutable contiguous route records and radix edges. The exact-key path compares the stored key even on a perfect-hash hit. An unknown path must never dispatch to a coincident slot.
4. **Zero-Dict Captures & 10-Header SWAR Framing Index:** Split raw path from query first. Store captures as bounded `(offset: UInt16, len: UInt16)` spans on the stack; decode numeric params via SWAR straight into registers. Index the exact 10 hot framing/security headers owned by [operation-ir.md](operation-ir.md) (`Host`, `Content-Length`, `Transfer-Encoding`, `Connection`, `Authorization`, `Content-Type`, `Traceparent`, `Cookie`, `Upgrade`, `Last-Event-ID`) during framing into a fixed 10-slot array + `UInt16` presence bitmask (1-cycle L1 read, zero `Dict`, avoiding the 70-header PHF regression). Reject encoded separators and NUL in path segments by default.
5. **Profile-Stratified Hybrid Lowering & Optional Hot Text Packing (L1i / µop-Cache / iTLB Defense):** Do NOT blindly monomorphize 500–1,000 routes into 4–12 MiB of `.text` (which thrashes the 32 KiB L1i, µop-cache, BTB, and iTLB).
   - **Tier-A Default (all routes):** Lower `SchemaNode` validation, fused single-pass validate-while-parse JSON decoding, `Exact Mirror` projection, and serialization into compact `.rodata` descriptor tables executed by ONE permanently L1i-resident (`< 4 KiB`) SIMD/SWAR core.
   - **Tier-B Selective Specialization:** Specialize top-K `@hot` or PGO/BOLT-identified routes into direct machine code with pre-baked `.rodata` HTTP header & JSON fragments within a hard `.text.sweet.hot` size budget (default ≤ 1.5 MiB).
   - **Cold outlining and hot text.** Outline error formatting, diagnostics and other cold paths. Keep ordinary executable mappings as the baseline. A huge-page variant needs [placement and mapping evidence](operation-ir.md#53-hot-text-placement-and-mapping-evidence) before claiming an instruction-cache or translation benefit.
   - Compare direct, compact-index, and stratified lowering at 1–1,000 routes under the [roadmap gate](implementation-roadmap.md).

## Ownership through a request

Each worker owns one Mojo reactor, SoA connection tables (**64-byte cache-line-aligned `HotConnMeta`** separate from `ColdConnState`), incremental sans-I/O protocol engines (HTTP/1.1, [HTTP/2](../sweet-http2/design.md), [HTTP/3](../sweet-http3/design.md), [WebSocket](../sweet-websocket/design.md), [SSE](../sweet-sse/design.md)), receive slabs, a core-local `BlockPool` & `SlotPool`, a 256-byte `PendingSlot` pool, a core-local intrusive `TimerWheel` with lazy `IdleDeadline`, 128-byte headroom TX slabs, core-local cached `Date:` slab, and `CoreMetrics`.
The Tier-0 Linux `epoll` adapter uses optimistic inline `send()` + 3-cycle keep-alive drain to minimize syscalls. The Tier-1 `io_uring` adapter uses `SINGLE_ISSUER | DEFER_TASKRUN | COOP_TASKRUN`, direct-to-fixed-file multishot accept (`IORING_FILE_INDEX_ALLOC`), multishot `recv` with provided buffer rings (`RECVSEND_BUNDLE`), tick-coalesced submission, `SEND_ZC` for large/broadcast slabs, and optional `SO_ATTACH_REUSEPORT_EBPF` symmetric RSS + QUIC SCID steering. Both implement [N1 contracts](native-migration.md) and share identical sans-I/O transition semantics.

| Stage | Live owner | At interruption or failure |
|---|---|---|
| Receive and frame | Connection retains sans-I/O codec state and unread suffix across reads; SWAR known-header bitmask + LUT framing | Close on ambiguous framing before allocating. Return input slabs after last consumer |
| Parts (`FromRequestParts`) | Request borrows input views (`StringSpan`) and uses capped `RequestArena` scratch; Sucrose mask skips unread parts | Reject (401/403/422) before buffering or decoding body; drain framed body within limits or close |
| Body (`FromRequest`, ≤ 1) | Single-consumer fused validate-while-parse into target struct; unescaped strings stay zero-copy `StringSpan` | Reject with bounded zero-echo RFC 9457 `422` (`{pointer, code, expected}` `errors[]` `<= 4 KiB`, zero raw value echo) or `413` before handler runs |
| Acquire, Park & Run | Scope registers reverse cleanup; **before parking on I/O, compact surviving owned args into a 256 B `PendingSlot` and reset the 64 KiB `RequestArena` immediately** (Law 6); read-only DB ops may direct-transcode PG binary → TX slab | `Abort` unwinds entered stages in reverse (never swallowed by `.recover()`); `PendingSlot.release(reason)` runs once via generational `Waker(slot, gen)` |
| Encode and commit | Write payload into 128 B headroom TX slab (`Exact Mirror` filter, budget checked *during* write), prepend H1/H2/H3/WS framing backwards (or 2-entry `iovec` for shared broadcast slabs) | Before first sent byte, emit at most one pre-baked `.rodata` fallback if writable. After commit terminate stream |
| Complete | Runner records one terminal `Outcome`, updates plain-add `CoreMetrics`, copies 128 B log/span slot, resets once | Late completions verify `(slot, gen)` and release only kernel/pool storage they own |

A request ending and an I/O operation retiring are distinct events. Use a worker-local
(slot, generation) for each waiter. An old completion checks the generation before
delivery and still retires its own operation. Never reuse storage while the kernel,
broker or a borrower can access it. A cancel acknowledgement and the original completion
can arrive in either order ([Linux cancellation contract](https://man7.org/linux/man-pages/man7/io_uring_cancelation.7.html)).
Wait for the original terminal completion and any required buffer-release notifications.
Generation checks on asynchronous handles stay enabled in release builds.

Use a bounded fallback response independent of exhausted request scratch. Return 413
for declared body limits, 431 for header limits, 414 for the target limit, 503 for
capacity refusal and a sanitized 500 for an internal budget violation when still writable.
A disconnected client gets no synthetic 500. On abort record the cause exactly once.
The [memory spec](../sweet-memory/requirements.md) owns cleanup and budgeting.

## Agent experience in the build architecture

[Sweet AX](../sweet-agent-experience/design.md) is a first-class consumer of the frozen
operation table. A declaration has two outputs. Dispatch gets only the indices, codecs,
ports and budgets it needs. The offline toolchain gets a versioned semantic graph with
stable IDs, source ranges, effects, ownership, capabilities, public failures and evidence
links. A build fingerprint ties the two together. Never acquire application services to
produce a hover, open a manifest or search the local documentation index.

Use that graph for CLI and editor answers, code actions, compatibility diffs, architecture
lint, documentation retrieval and verification selection. Each package owns its facts and
contributes an invariant record and falsifying fixture. AX owns projection and governance.
[Formal verification](../formal-verification-methodology/design.md) owns evidence strength.
Unknown dependencies broaden the impact set. A reported verification plan confers no pass.

For a pending operation, the simulator, model translator and opt-in bounded runtime
recorder share [event semantics](../sweet-agent-experience/deterministic-replay.md).
Replay substitutes all external effects. Preserve operation, slot and generation identity.
The production worker does no trace formatting, schema traversal or graph queries.
Keep scheduler recording disabled by default. Account for its enabled cost independently.

## Agent and developer interface

Follow the [Effect language service](https://github.com/Effect-TS/language-service/blob/main/README.md)
pattern of a compact overview, actionable diagnostics and reviewable fixes. Treat these
as build outputs. They must run offline without credentials, listening sockets or acquiring
providers. See the [complete command contract](../sweet-agent-experience/operation-manifest.md) for discovery, explain, impact, verification, simulation, replay and editing. These are **planned commands**. Today's runnable fixture is [here](../experiments/README.md).

| Command | Contract |
|---|---|
| `sweet inspect users.get --json` | Versioned route, source span, input and output types, all errors and statuses, ordered middleware, provider paths and scopes, allocation limits, required capabilities, compiled target support and test selector |
| `sweet check --json` | Stable sorted diagnostics with code, operation, file and range, dependency path, expected and actual facts, suggested edit and exact recheck command |
| `sweet test users.get` | Same compiled route, deterministic fake clock, controlled completions, no network by default |
| `sweet diff old.json new.json` | Report removed operations, tightened inputs, changed success or failure responses, added requirements and budget increases by stable ID |

For JSON mode, one UTF-8 document on stdout, ancillary messages on stderr, exit 0 on
success, 1 for contract violations and 2 for invocation/tool failures. Use repository-relative
paths and stable order. Exclude timestamps, absolute directories, secrets and input values.
Human diagnostics and JSON share the same records. Unknown schema major versions fail
explicitly. Fix previews never edit a file by default.

**Caller obligations.** Review each new public interface for hidden globals,
undocumented call order and cleanup left to the caller. Encode ownership and
finalization in the returned type or scope. For streams and iterators, include
a case that stops after one item and releases the lease exactly once.

**Generated claims.** Schema validation establishes shape only. Compare generated
documentation and read-only projections with the authoritative frozen plan and
its revision. Flag a well-formed but stale operation or an unsupported capability
claim. Check disclosure permission independently before rendering either surface.

**Example repair.** Start with `users.get → Users → Db` missing. SW101 identifies the
unprovided Db port and the application root. In production supply the pool there.
In a unit test replace Users with FixtureUsers, which drops the entire Db edge. Neither
repair changes the handler. Verify a one-operation diff, then rerun the selector.
SW102 identifies cycles, SW103 duplicate providers, SW104 scope violations and SW201
unmapped errors. Add route collision, undeclared error and unhandled operation checks
with positive and negative fixtures before exposing automatic fixes.

**Dependency diagnostics.** Report SW301 for a forbidden runtime dependency. Include
the shortest path from a shipped feature to the introducing import, object or loader.
Report SW302 (`unsupported_capability`) when a requested feature is absent. For example,
an unavailable SQLite execution engine points at the session configuration and leaves
offline SQL generation usable. Keep compiled capabilities separate from runtime OS
probes. Offline inspection marks unprobed kernel features as unknown. Startup records
the actual backend and reason. A diff flags new OS requirements or lost capabilities.

## Design limits

The [original design](../../../docs/history/sweet-api-framework/design.md) retains historical sketches from `2efae77`. Its WebSocket and SSE drafts are now superseded by the dedicated protocol specifications under the [constitution](../../../sweet/.specify/memory/constitution.md) — [sweet-http2](../sweet-http2/design.md), [sweet-http3](../sweet-http3/design.md), [sweet-websocket](../sweet-websocket/design.md), and [sweet-sse](../sweet-sse/design.md). Its sample code, property numbers, and stale 0.26 syntax are retired. Package requirements, [philosophy.md](philosophy.md), [operation-ir.md](operation-ir.md), and [active gates](tasks.md) govern implementation.

## Public module review

Document the owner at acquisition, the valid call sequence and the point of release,
including exceptions, cancellation and early iterator exit. Require scoped cleanup or
an explicit transfer for leases, streams and work that outlives a call. Reject an API
whose correctness depends on a hidden global or an undocumented second call.
Use the tagged configuration cascade in Req 17.15 for overrides.
