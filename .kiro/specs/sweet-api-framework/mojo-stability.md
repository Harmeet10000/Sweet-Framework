# S1 · Mojo feature admission

**Owner decision · 2026-12-13 · applies across Sweet.** Keep the [locked compiler](../../../pixi.toml)
on Mojo 1.2.0 (2016d0cd). **No Mojo implementation slice is currently cleared.**
Design, protocol analysis, proof work and isolated verification tools can proceed.
Preserve the bootstrap and pilots for observation. Do not extend, promote or ship an
unapproved dependency, including in a fallback, optional feature, example or spike.
An unchecked package task describes desired behavior. Its implementation waits for admission.

## What counts

Check the [stable release](https://mojolang.org/releases/) and [Modular stability policy](https://mojolang.org/docs/api-docs/stability/).
For **every** required Modular API record the exact symbol, type, member or overload,
versioned upstream marker (`@stable(since=...)` or corresponding documentation badge)
and selected target. Cover implicit operations, instantiated generics, adapters, emitted
code and dependencies too. A stable type confers no guarantee on its methods. An unmarked,
ambiguous or indirectly required API blocks its consumers. No allowance for primitives,
operators, existing uses or privately wrapped calls. OS interfaces remain permissible under
[N1](native-migration.md), but their Mojo bindings must independently pass S1.

For syntax and language semantics, which have no API badge mechanism, require documented
stable support in a released compiler. Check associated APIs separately. The
[1.2 release notes](https://mojolang.org/releases/v1.2.0/) document pattern matching.
That alone says nothing about an exhaustive result representation, `Variant.isa` or
move-only payloads. Internal async keywords remain unstable. The
[roadmap](https://mojolang.org/docs/roadmap/) supplies context only. No nightly,
release candidate, expected date, compiler success, performance win or major/minor
version automatically unlocks anything. Sweet milestone numbers are independent.

## Reproduce the hold

Run `python3 verification/tooling/stability.py` at the root. The [isolated audit](../../../verification/tooling/stability.py)
compiles objects with `pixi run --locked mojo build --warn-on-unstable-apis -I src --emit object`.
It never starts a server. Representative warnings from this checkout follow.

| Consumer | Evidence on 1.2.0 | Current decision |
|---|---|---|
| HTTP and TCP example servers | `Int`, `external_call` and unmarked members | Hold transport, Linux ABI bindings, buffers, framing and route integration |
| Standalone transport | Unmarked numeric, string and OS operations | Hold DNS, HTTP client and database implementation |
| Sweet CLI | `Int`, `Dict`, `print` and member calls | Hold Mojo CLI and editor implementation |
| Typed endpoint pilot | `Variant`, `isa` and numeric operations | Hold result representation, DI and generated codecs |
| Readiness replay | `Int` and arithmetic | Hold Mojo changes even to the pure transition functions |

The release profile records counts and first locations per **diagnostic name** in
`mojo_stability.targets`. Names can collide across overloads. Uninstantiated code,
other build profiles and internal syntax can escape this scan. Precompiling the
package alone produced no warnings here. A silent scan means **review required**.
The standalone audit exits 1 for blocked or review required, 2 for inconclusive.
Only complete positive evidence can clear the [release gap](../../../verification/registry/targets.json).
Re-running unchanged historical experiments measures behavior only.

## Work order while implementation waits

Use the [execution model](execution-model.md) before selecting a task. The following
are design and verification deliverables, in dependency order. The [product milestones](implementation-roadmap.md)
continue to describe acceptance after admission.

| Layer and owners | Work now | Evidence to produce before implementation |
|---|---|---|
| 1. Linux runtime, memory, lifecycle, observability | Specify ABI layouts, one worker per connection, bounded slots, absolute deadlines, shutdown and telemetry ownership | Model stale delivery, timeout, epoch exhaustion and retirement. Account for every reserved byte and full-queue action |
| 2. Protocol engine, HTTP client | Define incremental framing, EOF, retained prefix, chunk limits, response order and retry ownership | Extend the [pipeline model](../../../verification/tla/Pipeline.tla) to malformed/truncated messages and chunk boundaries. Check progress assumptions separately from safety |
| 3. Framework core and simulation | Freeze route precedence, request context, explicit middleware, closed errors, JSON and response mapping | Classify every exit of users.get. Prove mapper coverage, reverse cleanup and no post-rejection effects using abstract values |
| 4. Application and agent interfaces | Specify one operation descriptor, providers, Settings precedence, validation, OpenAPI and editor diagnostics | Map descriptors to wire and inspection outcomes. Document unsupported cases. Keep the signed-off behavior independent of syntax |
| Application services | Specify ORM session ownership, task receipts, scheduler, cancellation and trustworthy retries | Model ambiguous commits, duplicate delivery, stale leases, deadline races and shutdown. Preserve transaction ownership across disconnect |
| Later protocols and scale | Specify WebSocket/SSE and separate HTTP/2, QUIC, io_uring, SIMD and worker scaling criteria | Keep existing protocol, OS and measurement gates. These also require S1 before implementation |

## Deferred capabilities

| Dependency | Hold | Design independently |
|---|---|---|
| Native coroutine ownership and cancellation | Async handlers, client awaitables, async validator syntax and job continuations | Explicit pending slots, completions, deadlines and detach rules |
| ADTs, unmarked sum-type APIs and exhaustiveness | Specific representation for results, SQL values, unions and protocol states | Closed cases, exactly one payload and total mapping |
| Existentials, dynamic traits, classes, struct extensions, distributed language runtime | Open plugin loading, runtime DI, post-hoc extensions and transparent remote execution | Explicit provider edges, closed registration, message ownership and protocol contracts |
| Richer metatypes, dynamic reflection, custom compiler hooks and decorators | SP-1, automatic field discovery, ORM macros, implicit validation hooks and arbitrary semantic edits | Explicit schemas, named functions, typed query plans and offline graph semantics |
| Internal origins, aliasing or reference invalidation still under development | Compiler-enforced arena or cursor lifetime promises | Scope, copy-out, epochs, outstanding borrows and retirement proofs |
| Unverified compile-time and tool APIs | SP-2 cron and SP-3 dispatch experiments, compiler passes, packaging, profiler or LSP-dependent automation | Boot-time cron and registration contracts, editor protocol and conservative unknown-impact rules |

## How to reopen one slice

1. Identify the smallest independently useful feature, owner, task IDs, target and all
   transitive prerequisites. Record each as **held**, **unknown** or **verified** with
   marker links and released versions. Missing evidence defaults to held.
2. Verify the release supports the exact semantics. If outside the current pin, complete
   a separately reviewed [migration](../../../docs/supported-environments.md) first.
   Keep the manifest, lock, release matrix and migration notes synchronized.
3. Recheck the full instantiated surface on that lock. Preserve the command, compiler
   version, source revision, diagnostic output and marker inventory. Require zero
   unstable warnings and review the dependencies the checker cannot see.
4. Record the reviewed decision here and in the owning backlog. Reopen only tasks
   whose entire dependency closure cleared. Existing correctness, AX, ownership,
   N1 and performance gates still apply. Revoke clearance on drift. Replace the
   release hold in the verifier only when every shipping profile has positive evidence.
