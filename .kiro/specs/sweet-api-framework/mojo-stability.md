# S1 · Mojo feature admission

> **Finalized · 2026-12-19 (Asia/Kolkata) · S1 admission rule**
> A slice stays held if any required operation lacks evidence, including an
> implicit call on an otherwise stable type. Reopen only the reviewed dependency
> closure on its recorded compiler and target under [Req 27](requirements.md#requirement-27-stable-mojo-dependencies).
> The inventory and individual admission decisions remain open.

[Architectural review](requirements.md#architectural-review)

**Owner decision · 2026-12-13 · applies across Sweet.** The original S1 review used Mojo 1.2.0
(`2016d0cd`). The [manifest](../../../pixi.toml) now requires `>=1.3.0,<1.4.0` and
[the lock](../../../pixi.lock) selects Mojo 1.3.0 (`421b1046`). Recheck the complete
API inventory on that build. **No Mojo implementation slice is currently cleared.**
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
move-only payloads. No native async contract has passed S1. The
[roadmap](https://mojolang.org/docs/roadmap/) supplies context only. No nightly,
release candidate, expected date, compiler success, performance win or major/minor
version automatically unlocks anything. Sweet milestone numbers are independent.

## Reproduce the hold

Run `python3 verification/tooling/stability.py` at the root. The [isolated audit](../../../verification/tooling/stability.py)
compiles objects with `pixi run --locked mojo build --warn-on-unstable-apis -I src --emit object`.
It never starts a server. The table records the original audit and its reproduction
on the current lock. Reproduce diagnostics again whenever the lock or the compiled
sources change before citing them as current evidence.

| Consumer | Evidence on 1.2.0 | Evidence on 1.3.0 (2026-12-19) | Current decision |
|---|---|---|---|
| HTTP and TCP example servers | `Int`, `external_call` and unmarked members | 3,011 and 901 warnings; 70 and 48 names | Hold transport, Linux ABI bindings, buffers, framing and route integration |
| Standalone transport | Unmarked numeric, string and OS operations | 5,515 warnings; 78 names | Hold DNS, HTTP client and database implementation |
| Sweet CLI | `Int`, `Dict`, `print` and member calls | 2,124 warnings; 65 names | Hold Mojo CLI and editor implementation |
| Typed endpoint pilot | `Variant`, `isa` and numeric operations | 120 warnings; 25 names | Hold result representation, DI and generated codecs |
| Readiness replay | `Int` and arithmetic | 97 warnings; 17 names | Hold Mojo changes even to the pure transition functions |

The release profile records counts and first locations per **diagnostic name** in
`mojo_stability.targets`. Names can collide across overloads. Uninstantiated code,
other build profiles and internal syntax can escape this scan. Precompiling the
package alone produced no warnings here. A silent scan means **review required**.
The standalone audit exits 1 for blocked or review required, 2 for inconclusive.
Only complete positive evidence can clear the [release gap](../../../verification/registry/targets.json).
Re-running unchanged historical experiments measures behavior only.

The 1.3.0 column is the reproduction of 2026-12-19: `python3 verification/tooling/stability.py`
at the root, compiler `Mojo 1.3.0 (421b1046)`, every compiled input at `1109985`,
exit 1. It reported 11,768 warnings under 96 diagnostic names. The release-profile
report of 2026-12-13 recorded 8,097 warnings under 85 names on 1.2.0. Thirteen
names are new to the record, among them `Equatable`, `MAX`, `StringSlice`,
`UInt128` and `unwrap`; two are gone, `take` and `unsafe_offset`. `Int` is flagged
on both builds. The same-revision comparison under the 1.2 to 1.3 review below
attributes the rise to source changes, not to the compiler. The per-symbol marker
inventory required by step 1 of
[How to reopen one slice](#how-to-reopen-one-slice) is still open, and a warning
count clears nothing.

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

## First slice candidate

**Design only. Admitted scope is empty.** The `sweet-api-framework` owner
proposes one worker on Linux x86-64 at the locked build above. Limit the
candidate to scalar HTTP/1.1 message boundaries, conflicting length rejection,
slot generations and write progress under epoll readiness semantics. Keep
socket integration, TLS, SIMD and completion backends outside the candidate.

These four [registry](../../../verification/registry/invariants.json) rows select
observations of the [parser](../../../src/sweet/http/parser.mojo) and
[readiness decisions](../../../src/sweet/reactor/progress.mojo). Requirement numbers
refer to the [framework](requirements.md) unless marked [server](../sweet-server/requirements.md).

| Criterion | Claim and predicate | Observed symbol | Witness | Failing control |
|---|---|---|---|---|
| 1.1 | `INV-FRAME` · `HttpFraming.Boundary` | `RequestParser.consume` | `body_then_suffix` | `StopAtHead` |
| 1.4 | `INV-HTTP` · `Headers.Unique` | `RequestParser.field` | `rejected_conflict` | `AcceptConflict` |
| 20.9, server 5.1 and 6.7 | `INV-READY` · `Readiness.NoStale` | `current` | stale between partial sends | `AcceptStale` |
| 8.4 | `INV-WRITE` · `Readiness.Complete` | `WriteProgress.advance` | partial send then EAGAIN | `SkipTail` |

**Admission gap.** The [reopening procedure](#how-to-reopen-one-slice) still
requires the full per-symbol marker inventory, including implicit and transitive
operations. Each entry needs its exact overload, consumer, released marker,
target, source revision and disposition. The reviewed decision remains open.

**Refinement gap.** All four rows record `implementation_validated` with
`implementation_proved: false`. A future refinement argument must map each
concrete step to a model step or justified stutter, including unread suffix,
slot generation and sent offset. Preserve the revision, input digest, first
divergence and evidence that each control fails for its intended reason.
Neither replay nor admission alone establishes that correspondence.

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

## Toolchain syntax and upgrade obligations

Examples and implementation notes in this specification use the current bounded
stable pin recorded in `pixi.toml` and `pixi.lock`. Keep examples aligned with the
repository's current Mojo conventions: `def` functions, `mut` for mutable parameters,
`Layout`-based allocation and `Array`/`Span` APIs where applicable. Do not copy
historical `fn`, `inout`, `UnsafePointer`, `InlineArray`, `StringSlice` or
`@parameter` spellings into new examples. These are audit leads, not blanket search
and replace rules: preserve quoted historical syntax, compiler diagnostics and
legitimate non-Mojo syntax, and update old prose only when its meaning remains valid.

Every compiler minor bump is a reviewed migration, even when the lock resolves
cleanly. Before accepting a bump, record the old and new bounded pins, review the
release notes and migration fix-its, update migration notes and all declared support
references, regenerate the lock, then rerun the full syntax/API inventory and the
required build profiles on the new lock. Preserve compiler version, target, source
revision, commands and diagnostics as evidence. A changed pin without that review
does not clear any S1 hold. The 0.26-to-1.2 migration notes are historical evidence;
they do not satisfy the 1.2-to-1.3 review.

### Migration watch items (R10)

Use migration guides and compiler fix-its as a checklist, not proof of semantic
equivalence. For each upgrade, inspect ownership and mutation changes, allocation
and deallocation signatures, collection and string/span APIs, compile-time
parameter syntax, and any changed diagnostics or implicit member calls. Classify
each finding as applied, irrelevant to current code, or still open, with source and
target compiler versions. Recheck the complete instantiated dependency closure after
mechanical edits; a successful compile does not establish stable API status or
preserved ownership behavior.

### Migration record for the 1.3 draft

The previous 1.2 lock is historical. The current range and selected build are recorded
above. Keep `pixi.toml` as the range authority and `pixi.lock` as the selected
build. Before any build, require the selected compiler and package versions
to agree and reject nightly channels, missing lock entries or a selection
outside the declared range. Report the offending file and values.

Carry forward three unanswered probes. Can a stored function type use an unbound
`_` origin without weakening its lifetime? Does an interior view held across reset
fail at compile time? Can the static route builder materialize the frozen table
within its compile budget? Until there is evidence, retain concrete origins in
stored signatures, generation guards for borrowed views and deterministic boot
construction. Revisit roadmap watch items at every minor upgrade. No probe result
or dependency admission is implied by this migration record.

### 1.2 to 1.3 change review · 2026-12-19

The previous stable range was `>=1.2.0,<1.3.0`. Commit `1109985` moved it to
`>=1.3.0,<1.4.0` on Linux x86-64. This retrospective review covers the
[1.3.0 release notes](https://mojolang.org/releases/v1.3.0/) and the watch
items in [R1 §5](../../../docs/research/01-mojo-toolchain-verification.md).
The earlier pin change did not include this review. The S1 marker inventory,
compiler probes and builds remain outstanding.

| Watch item | Consequence for Sweet |
|---|---|
| Interior origins | 1.3 tracks interior borrows through more collections and allocation APIs. Separate the documented list-mutation diagnostic from the untested arena-reset and stored-function cases. Reacquire views after mutation and retain the runtime epoch and lease checks. |
| Sum types and matching | The compiler now accepts `enum` and `union` declarations. Generated members, traits and layouts remain unstable. Keep public discriminants and wire formats explicit. Audit identifiers that now collide with keywords and use `.some` and `.none` for Optional cases. |
| Async | The [nightly notes](https://mojolang.org/releases/nightly/) describe rebuilding the async library. Keep explicit reactor continuations. Nightly work supplies no released dependency admission. |
| Debugger and profiler | The [roadmap](https://mojolang.org/docs/roadmap/) and release notes establish no readiness result for Sweet's pinned diagnostic workflows. Preserve offline traces and keep profiler-dependent work gated on a reproducible run. |
| Library surface | Revisit listed stabilizations such as `List.clear`, `Span.__len__` and specific `Pointer` initializers by exact overload. Do not transfer the old hold or a new type-level badge to every member without review. Unresolved call paths stay held. |

On any proposed representation change, retain a workload that uses both the
old public contract and the candidate implementation. Record the source profile,
compiler flags and affected diagnostics before changing admission. A rollback
must restore the previous manifest and lock set together and invalidate results
that depended on the newer compiler.

### Same-revision compiler comparison · 2026-12-19

Both compilers ran the audit command above on the pre-bump revision `87280e2`:
1.2.0 (`2016d0cd`) from that revision's lock and 1.3.0 (`421b1046`). Five of the
six consumers build under both. They give 8,016 warnings under 81 names on 1.2.0
and 8,013 under 80 on 1.3.0. 1.3.0 flags no name that 1.2.0 does not. The higher
count on the current sources therefore comes from source changes in `1109985`,
not from the compiler.

- **One name leaves the scan.** 1.2.0 flags `unsafe_offset` at
  `src/sweet/platform/linux.mojo:132` and `:224` and `src/sweet/server/tcp.mojo:26`;
  1.3.0 does not flag the same lines. The [1.3.0 reference](https://mojolang.org/docs/std/memory/pointer/Pointer/),
  read on 2026-12-19, shows why. `Pointer` there carries a method-level badge, since
  1.3.0, on `unsafe_offset(self, offset: Int, /) -> Self` and on 17 other method
  sections, where the [1.2.0 page](https://mojolang.org/1.2.0/docs/std/memory/pointer/Pointer/)
  carries the type badge alone. `unsafe_load`, `unsafe_store`, `unsafe_free` and
  24 other `Pointer` sections stay unmarked. That is one verified symbol for the
  inventory. It clears neither `Pointer` nor its callers here, which still use
  `unsafe_ptr` and unmarked operations.
- **One consumer stops building.** The pre-bump Sweet CLI fails on 1.3.0 at
  `src/sweet/json/serializer.mojo:216`: a `StringSpan` derived from `text["bytes"]`
  no longer converts to `StringSpan[origin_of(text)]`. This is the interior-origins
  row above, observed. `1109985` resolved it by inferring the origin,
  `Reader(StringSpan(text))`.
- **One name is reported more often.** On identical sources 1.3.0 reports
  `external_call` 37 times where 1.2.0 reports 24 for the HTTP example, and 39
  where 1.2.0 reports 25 for the standalone transport. The inventory must explain
  the difference before either count is cited.
