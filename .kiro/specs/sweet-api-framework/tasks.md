# Sweet implementation plan

[Architectural review](requirements.md#architectural-review)

The [roadmap](implementation-roadmap.md) defines release gates. The [archived
tasks](../../../docs/history/sweet-api-framework/tasks.md) preserve old identifiers.
All Mojo implementation remains **held** under [Req 27 and S1](mojo-stability.md).
Checked items record scoped observations of earlier artifacts. No package checklist,
spike, finalized decision or milestone overrides admission.

## Active design and formal work

- [x] Specify the [execution model](execution-model.md) from admission to retirement.
- [x] Check [ordered pipeline progress](../../../verification/tla/Pipeline.tla) across read partitions, abort and short sends. Reproduce with `python3 verification/check.py pipeline`.
- [ ] Extend the protocol model with EOF during each phase, chunk/trailer limits and half-close. Keep the prefix, ordering and progress obligations distinct.
- [ ] Bound live bytes across slots, pending output, retained bodies, scratch and queues. Specify the overload action before every acquisition.
- [ ] Map each users.get exit to an owned value, typed failure, cleanup trace and public projection. Check totality before selecting a representation.
- [ ] Use the [first slice candidate](mojo-stability.md#first-slice-candidate)
  for the future S1 review of HTTP/1.1 framing and readiness. Record the admission
  decision separately from any refinement result. No implementation is cleared.

## Build order

The numbered milestones describe user-visible outcomes. Waves order the dependencies
of each outcome. Never start wave k+1 until each prerequisite from wave k needed
for that slice has S1 admission, a clean locked build, evidence that detects the
specified failure and a clean quick check under the [verification contract](../sweet-verification/requirements.md).
Unrelated optional features stay deferred. Record status and evidence in the owning
package's tasks. Use [style](../sweet-style/requirements.md), [architecture checks](../sweet-static-analysis/requirements.md)
and [N1](native-migration.md) across all waves.

| Wave | Scope in dependency order | Evidence needed by consumers |
|---|---|---|
| 0 | Framework results and private platform calls, memory pools and generational handles | Reject double consumption, stale handles, allocation overflow and forbidden dependencies. |
| 1 | [State transitions](../sweet-state/requirements.md), scheduler wheel, then cron and job slots | Reject stale completions and mailbox overflow. Exercise cancellation, timer cascades and calendar boundaries. |
| 2 | Observability, debugging and bounded log transport | Demonstrate clock ordering, wrap safety, secret omission and counted drops. Keep the client-dependent [DR-19](../sweet-logger/tasks.md) fixes separate. |
| 3 | Validator and settings, lifecycle and plugins, operation IR, router, OpenAPI and offline inspection | Reject malformed inputs, conflicting bindings and startup leaks. Compare dispatch with the declaration. |
| 4 | Resilience, guard, authentication and one HTTP/1.1 worker | Exercise expiry, admission, authorization, fragmented input, short writes, graceful drain and profiles A and C. |
| 5 | HTTP client and DNS, PostgreSQL, durable tasks, WebSocket and SSE | Check lease ownership, recovery, redelivery, upgrade boundaries and profile B against real services. |
| 6 | Optional acceleration, TLS, additional auth mechanisms, HTTP/2 and HTTP/3 | Apply the [roadmap gates](implementation-roadmap.md#freeze-gates-and-choices) separately, including baseline comparison, capability probes and interoperability. |
| 7 | Integrated simulation and agent tooling, tenancy, events and webhooks, optional cache | Exercise tenant isolation, publication and replay across stores. Check the uncached path and cold-start recovery. |

Use statecharts for cancellable phases and keep byte parsing independent of statechart dispatch.
Begin AX and evidence work at the first relevant milestone. Enforce tenancy at the first
tenant boundary. Integrate events after tasks and state, webhooks after events and the
client, and cache after memory, tenancy, authority and telemetry. The
[porting backlog](../porting-backlog.md) confers no place in this sequence.

## Agent experience across milestones (Req 22, 26)

Use the [AX backlog](../sweet-agent-experience/tasks.md) as the single detailed work list.
Attach evidence for the corresponding [roadmap gate](implementation-roadmap.md#agent-experience-gates)
to each milestone. A prototype run cannot close a product deliverable.

- [x] Pilot a literal Mojo descriptor, status parity, code emission, graph impact,
  structured edit, editor parity and TLC witness replay in [isolated fixtures](../sweet-agent-experience/experiments/README.md).
- [ ] Deliver AX tasks 1–3 with the in-process operation, 4–5 with the worker,
  6–7 with the application and 8 with scale. Preserve all prior checks at each step.

## Bootstrap observations

- [x] Build native offline capability and direct dependency checks, a bounded JSON object writer, persistent HTTP/1.1 and an explicit standalone transport driver. See [scope and omissions](native-migration.md#observed-bootstrap-on-2026-12-13).
- [x] Project the finite framing and readiness models onto selected production Mojo decisions. Retain the full protocol, concurrency, scheduling, differential and performance gates.

- [x] Compare direct dependencies of the native examples and CLI on Linux x86-64 with [the build audit](../../../verification/differential/native.py).
- [x] Compare 64-bit allocation arithmetic against a widened reference for the selected layout using [Z3](../../../verification/smt/allocation.smt2). BlockCursor is a cursor only. Keep pool, cleanup and whole-worker allocation gates open.
- [x] Build a compiled AX example and share its declaration with the pilot. The integrated application workflow remains open.

## 0. Establish evidence

- [ ] Apply Req 26 and [N1](native-migration.md) throughout milestones 0–4. Start the
  dependency inventory, minimal pinned build and ABI checks before changing adapters.
- [ ] Reproduce the vendor-free build from a clean snapshot including all replacement
  sources. Compare the installed command with the lock and bind reports to the
  revision, toolchain and shipped package. Preserve local edits in reference checkouts.

- [x] Compile a typed handler against two providers. Reject a wrong provider and an
  undeclared failure. Check optimized object code and status parity with a reference.
- [x] Model missing, duplicate, circular and shorter-lived providers and an unmapped
  middleware error. Check stable machine output and exit codes.
- [x] Enumerate bounded cancellation orderings and demonstrate counterexamples to early
  buffer release and request-owned commit slots. See [experiments](../experiments/README.md).
- [ ] Capture the current socket behavior and toolchain in a repeatable baseline. Add
  regressions for the literal root path, shared active client and fragmented messages.
  Preserve the existing hello example. Record the memory API audit and R2 E2 results.

## 1. Complete one in-process operation (Req 1–6, 14–16, 21–22)

- [ ] Define the closed result interface with constructors, exhaustive fold, map and
  and_then. Prevent inconsistent tag and payload construction. Test move-only payloads
  and size before selecting a representation. Keep the result live across explicit
  cleanup and consume it exactly once. Bridge legacy raises at entry only.
- [ ] Use the [operation IR](operation-ir.md) for every projection. Avoid an unrelated
  `Operation` type. Map validator behavior for each field. Change the ID limit and
  require schema, dispatch and diagnostics to change together. Remove the Users
  provider and expect a named failure before any socket bind.
- [ ] Compile the [users.get example](design.md) from one typed declaration. Add a
  provider graph with build-time cycle paths, scope checks, deterministic waves and
  explicit overrides. Compile a missing-port and wrong-error example. Keep SP-1 deferred.
- [ ] Implement an incremental scalar Mojo HTTP/1.1 parser in isolation. Validate
  consumed bytes, errors and suffixes on the N1 request and response corpus.
- [ ] Implement the bounded Mojo JSON reader and writer. Run N1 malformed-input,
  round-trip and exhaustion fixtures. Replace legacy loader tests and retire the adapter.
- [ ] Build automatic decoder, response mapping, OpenAPI and inspection output together.
  Reject duplicate route shapes, missing bindings and missing failure codecs. Assert
  schema and wire parity on success and each public failure.
- [ ] Drive the registered route through an in-process runner with fake ports, test
  clock and controlled completions. Assert call counts, middleware order, no effects
  after rejection, scoped cleanup, cancellation and exactly one terminal outcome.
- [ ] Implement offline inspect/check/test/diff. Snapshot stable JSON and human errors.
  Add SW301 and SW302 fixtures. Show a forbidden transitive edge and a missing feature
  without acquiring providers. Run the DX/AX gate with a clean build and a single edit.

## 2. Serve it on one worker (Req 1, 7–9, 13, 17, 19–20, 23–24)

- [ ] Map admission, outcome, partial writes, release and retirement to the
  [request model](../../../verification/tla/Request.tla). Distinguish bytes sent
  synchronously from a buffer retained by a completion backend. Report the first
  divergent generation or duplicate cleanup. For `INV-FRAME`, `INV-HTTP`,
  `INV-READY` and `INV-WRITE`, link the [registry](../../../verification/registry/invariants.json)
  predicate to a production symbol, witness, failing control and input digest. Block
  release on missing required evidence. Selected observations do not prove refinement.
- [ ] Exercise the worker with bounded local logging and enabled-level allocation
  checks. Record missing sink evidence independently of request processing.
- [ ] Implement [memory](../sweet-memory/design.md) pools, arenas, budgets and completion
  ownership. Test INV-M1–8, epoch rollover, partial acquisition, stale handles,
  allocation control, cancellation and delayed completions under real I/O.
- [ ] Implement config freeze, provider startup rollback, readiness, basic counters,
  deadline timers and bounded drain. Test all three phase budgets with a manual clock.
- [ ] Build the private Mojo platform module and level-triggered epoll reactor. Route
  sockets, timers, signals and sink I/O through it. Test stale readiness after fd reuse.
- [ ] Connect the scalar Mojo parser to per-connection unread bytes and write state.
  Run the N1 framing gate. Exercise every byte split, two messages in one read, short
  writes, early EOF and pipelined response ordering. P-S1–4 reject CL+TE, duplicate CL,
  crashes/out-of-bounds and invalid folding/line endings respectively.
- [ ] Wire bounded captures, validation, the shared Mojo JSON codec and response
  storage. Check Req 19 limits at N−1, N and N+1. Replay the in-process corpus over
  epoll with multiple simultaneous clients. Retire old parser and reactor loaders. Run profiles A and C.

## 3. Exercise the batteries together (Req 10–13, 15, 23–24)

- [ ] Complete bounded outbound calls, origin pools, absolute deadline, replay controls
  and Mojo DNS over UDP and TCP per N1. Prove blocking calls are excluded from reactor workers.
- [ ] Once migration and a working basic client are established, follow the
  [DR-19 ledger and wave order](../sweet-logger/tasks.md). Retain failing controls
  for each defect and repeat the worker profiles with the intended sinks enabled.
- [ ] Add PostgreSQL in [ORM order](../mojo-orm/tasks.md), including scoped cursors,
  timeout recovery and pool reset. Pass G-PG-PIPE before opt-in pipelining.
- [ ] Keep the recorded SP-2 and SP-3 fallbacks until a replacement passes its gate. Follow
  [task](../sweet-tasks/tasks.md) and [scheduler](../sweet-scheduler/tasks.md) plans.
  Test transactional enqueue, ambiguous commit, expired lease, old ack, isolated
  payload, cron leader turnover and cold restart without persisted history.
- [ ] Complete [lifecycle](../sweet-lifecycle/requirements.md) and
  [observability](../sweet-observability/requirements.md) contracts. Test that queued
  telemetry survives arena reset. Run the account-creation flow and profile B.
- [ ] Complete N1 cutover step 4, including installer and gitlink retirement with local
  edits preserved. Publish the release audit, including negative controls.

## 4. Optimize behind the same tests (Req 8–9, 18, 25)

- [ ] Validate ownership interleavings against a concurrency model and real traces.
  Compare independent reactors and listener strategies. Run all four performance
  profiles and publish the machine, raw runs, failures, agent evaluations and variance.
  Test portable fallback.
- [ ] Compare routing alternatives and application build costs. Gate SIMD parsing,
  additional protocols, new backends and compiler work per the roadmap.

## Research runs still awaiting evidence

These are [audit](../../../docs/research/FINDINGS-DISPOSITION.md) references
under the existing gates. They introduce no new release prerequisite. On an
admitted slice, retain the exact question, draft revision, workload, comparator,
failure cases and raw result. Record an abandoned comparator separately. A
fallback decision leaves the original empirical question unanswered.

| Source | Where to pick up the work |
|---|---|
| [R2 E1–7](../../../docs/research/02-memory-architecture.md) | Memory owns allocation counts, six misuse cases, route sizing, reset, overload and cross-core release. Coordinate the final buffer comparison with R4 E2 and report lease retention as well as throughput. |
| [R3 X1–8](../../../docs/research/03-orm-deep-dive.md) | ORM owns hydration, uncontended checkout, identity map, statement replay, tenant isolation, pooler compatibility, authentication support and query-depth limits. Keep [checkout eligibility and recovery](../mojo-orm/tasks.md) separate from the fast-path timing. |
| [R4 E1–7](../../../docs/research/04-http-transport.md) | Server owns parser variants, receive buffers, SQPOLL and drain. Client owns sync bridging and address racing. Retain QUIC as a later investigation. Under N1 compare native scalar and optimized parsing only. That comparison cannot yield a historical llhttp result. |
| [R5 E1–8](../../../docs/research/05-observability.md) | Logger owns allocations, stripping, publication, clocks and overload. Observability owns instruments, exposition and tracing. Keep cross-core publication behind E3 even if the single-worker path passes. |
| [R6 E1–7](../../../docs/research/06-runtime-services.md) and [DR-20 SP-1–3](../../../docs/research/10-toolchain-migration-notes.md) | Scheduler owns wheel choice and cron, tasks own the queue, durability and registry, lifecycle owns freeze and health cost. Link E3/E4 to SP-1/SP-2 where workloads coincide. Keep each criterion visible and count one run once. |
| [R7 E-F5](../../../docs/research/07-flare-foundation-evaluation.md) | The upstream memory study remains post-V1. DR-02 and N1 retire the other comparisons. |
| [R8b E8b-1–7](../../../docs/research/08b-platformatic-perf-engineering.md) | Coordinate write batching, database pipelining, CRC, journal growth, dispatch, CI variance and profile export with the owning package. Apply the roadmap's measurement gates before promoting any variant. |
