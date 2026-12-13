# Sweet operation and runtime design

**Current work.** Follow [S1](mojo-stability.md) and the [worker execution model](execution-model.md).
This design specifies behavior while implementation waits for stable APIs. The compiled
example below is historical feasibility evidence. Its `Variant`, `isa` and numeric
dependencies fail admission. Leave the representation undecided.

**Decision, 2026-12-12.** Make the operation the unit of composition, testing and discovery.
Build its wiring once. Execute simple operations as direct calls. Only work that actually
waits for I/O needs a resumable state and a completion slot.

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

1. At build time normalize method, path segments, named captures, ordered middleware,
   port edges, result codecs, failure mappings and budgets into one immutable operation
   table. Derive validation, OpenAPI, JSON Schema, typed client metadata, route labels,
   provider waves, test fixtures and the inspection view from it. Require explicit stable
   operation IDs. Dense runtime indices are local to a build and never durable IDs.
2. A fluent builder is setup syntax. A runtime string cannot become a compile-time
   constant by calling build. Use typed declarations for static routes, and a validated
   boot constructor over the same frozen format when specialization is unavailable.
   The public handler stays the same. No runtime plugin mutations after start.
3. Compile a compact segment index with shared literal prefixes and numbered capture
   offsets into the request target. Match the most specific **complete path** first,
   comparing literal, nonempty parameter, then terminal wildcard at each segment.
   A dead literal branch may fall back to a complete parameter match. Reject ambiguous
   shapes for the same method, duplicate capture names and nonterminal wildcards.
   Select method from that path's method set. Emit 405 plus Allow for disallowed known
   methods ([RFC 9110 §15.5.6](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5.6)).
   Never fall back to a less specific route after method or validation failure.
4. Split raw path from query first. Match delimiters before decoding, preserve case and
   trailing slash, validate escapes, decode a capture once into bounded storage if needed.
   Reject encoded separators and NUL in path segments by default. All consumers including
   auth use the same normalized route and captures. No per-request capture dictionary.
5. Use direct calls inside the selected operation. Share cold code for error rendering,
   schemas and metrics. A fully unrolled table may still compare every route on a miss.
   Compare it to the compact index using the [roadmap gate](implementation-roadmap.md).
   Do not promise constant-time dispatch or identical code size across route sets.

## Ownership through a request

Each worker owns one Mojo reactor, connection state, incremental scalar HTTP parsers,
receive buffers, bounded request slots, a timer wheel, write queues and counters.
The Linux epoll adapter reports readiness. The connection advances after an actual
read or write. The optional direct io_uring adapter owns submitted operations until
retirement. Both implement the [N1 contracts](native-migration.md) and run the same
partial-read, short-write and cancellation scenarios. Limit platform calls to private
Mojo modules. Keep HTTP, typed JSON, DNS and error handling independent of the OS ABI.

| Stage | Live owner | At interruption or failure |
|---|---|---|
| Receive and frame | Connection retains parser state and unread suffix across reads | Close on ambiguous framing. Return input buffers after the last consumer |
| Route and validate | Request borrows input and uses capped scratch | Reject before handler. Drain a framed body within limits or close |
| Acquire and run | Scope registers cleanup after each successful acquisition | Stop new children, revoke waiters, join borrowers, run cleanup in reverse |
| Encode and commit | Worker write pool owns bytes before submission | Before commit send at most one safe response. After commit terminate the stream |
| Complete | Runner records one terminal result, copies telemetry, resets once | Late completions release only resources they own |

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

The [original design](history/design.md) retains detailed WebSocket, SSE and future
optimization sketches. Its sample code, property numbers and alternate algorithms are
historical. Package requirements and [active gates](tasks.md) govern implementation.
