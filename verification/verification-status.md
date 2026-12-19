# Sweet verification status

The inventory was reviewed on 2026-12-13. The generated snapshot below describes
only its recorded inputs. Moving this document did not refresh the snapshot. It grants no
[S1 admission](../.kiro/specs/sweet-api-framework/mojo-stability.md).
Use [the runbook](README.md) to publish a result for a new revision. Rows describe
the strongest available evidence for a subset of each target. No component has checked
refinement. Every file under `src/sweet/` below exists at review time. A stub contains
only a comment. Proposed destinations under `verification/` are marked **planned**.

| Task | Target | Formal artifact | Source under `src/sweet/` | Evidence and next obligation |
|---|---|---|---|---|
| 6 | SPSC_Ring_Buffer | [Ring](tla/Ring.tla), [Publication](tla/Publication.tla) | [logging/queue.mojo](../src/sweet/logging/queue.mojo), [logging/worker.mojo](../src/sweet/logging/worker.mojo) | Sequential replay on the phase-aware LogQueue and bounded publication model. Verify actual producer/consumer atomics when implemented |
| 7 | HTTP_Parser_State_Machine | [HttpBoundary](tla/HttpBoundary.tla), [Pipeline](tla/Pipeline.tla) | [http/parser.mojo](../src/sweet/http/parser.mojo), [reactor/epoll.mojo](../src/sweet/reactor/epoll.mojo), [server/http.mojo](../src/sweet/server/http.mojo) | [Framing](tla/HttpFraming.tla) and delimiter models. The [header model](tla/Headers.tla) bounds framing conflicts separately from the native parser and epoll. [Native replay](replay/http.mojo) compares 25 bounded observations. The pipeline model checks abstract reply ordering. Missing concrete response, chunk and full fragmentation gates |
| 8 | Memory_Arena | [Sweet.Arena](lean/Sweet/Arena.lean) | [memory/arena.mojo](../src/sweet/memory/arena.mojo) | [Lifetime](lean/Sweet/Lifetime.lean) and [allocation](../../../verification/smt/allocation.smt2) cover abstract non-overlap, retirement and one width. BlockCursor implements checked offsets, explicit pool-supplied identity and reset. Its correspondence remains open. Backing allocation, cleanup and block pools remain open |
| 10 | WebSocket_Manager | **planned** `tla/WebSocket.tla` | [websocket/manager.mojo](../src/sweet/websocket/manager.mojo), [handshake.mojo](../src/sweet/websocket/handshake.mojo) | Stubs. Interrupt each handshake and close step |
| 11 | Radix_Trie_Router | [Byte trie](lean/Sweet/Router.lean) | [routing/router.mojo](../src/sweet/routing/router.mojo) | Four Lean results cover exact byte paths, branch independence and counted visits. Parameter precedence and conflicts remain open. The existing server dictionary is a separate implementation |
| 12 | Timing_Wheel_Scheduler | [Timer](tla/Timer.tla), [dispatch](lean/Sweet/Lifetime.lean) | [sse/timing_wheel.mojo](../src/sweet/sse/timing_wheel.mojo) | Stub. Confirm ownership of the shared timer before binding a symbol. Check wrap, cancellation and stalls |
| 14 | SSE_Broadcaster | **planned** `tla/Broadcast.tla` | [sse/manager.mojo](../src/sweet/sse/manager.mojo) | Stub. Include slow consumers, disconnect and bounded pending bytes |
| 15 | io_uring_State_Machine | **planned** `tla/Completion.tla` | [reactor/io_uring.mojo](../src/sweet/reactor/io_uring.mojo) | Optional backend stub. Check cancellation before and after terminal notification and slot reuse |
| 16 | Linearizability_Proofs | **planned** `tla/History.tla` | [logging/queue.mojo](../src/sweet/logging/queue.mojo) | No concurrent ring here. Compare overlapping invocation histories with a legal sequential order |
| 18 | Redis_PubSub | **planned** `tla/PubSub.tla` | [websocket/redis_adapter.mojo](../src/sweet/websocket/redis_adapter.mojo) | Stub. Model lost publications during disconnect separately from durable jobs |
| 19 | Background_Task_Queue | [Jobs](tla/Jobs.tla) | [tasks/queue.mojo](../src/sweet/tasks/queue.mojo) | Model checks discard and stale acknowledgement. The model includes a failed first attempt and immediate retry. The queue implementation is still a stub |
| 20 | End_To_End_Properties | [Request](tla/Request.tla), **planned** `lean/Sweet/Effects.lean` | [server/http.mojo](../src/sweet/server/http.mojo), [core/result.mojo](../src/sweet/core/result.mojo) | 278 prefixes on a Mojo fixture. [Readiness](tla/Readiness.tla) projects 48 histories onto [worker decisions](../src/sweet/reactor/progress.mojo). [Lifecycle](tla/Lifecycle.tla) checks startup, drain and retry abstractly. [Earlier experiments](../experiments/README.md) are independent evidence. Bind actual operation, terminal and cleanup events |

For each planned TLA+ file add a same-stem `.cfg`. Import new Lean modules from
`lean/Sweet.lean` and add each goal to `lean/Audit.lean` and the runner inventory.
For a new mapping copy [the evidence record](../.kiro/specs/formal-verification-methodology/design.md#evidence-record)
to `mappings/<task>.md`. Name the production symbol only after locating its definition.

<!-- CURRENT-EVIDENCE -->

## Generated evidence snapshot

Profile `release` returned **blocked**. Input digest `c2d372b19c2cb1469e7e726fa10fb7846858577f75040a9b6a5876411fa5f537`.

**Warning**  No production refinement proof is present. The release register has 9 open items.

The denominator includes every registered claim, even while release is blocked. Categories overlap. The component inventory above is separate. This table measures registered claims only.

| Evidence | Claims | Share |
|---|---:|---:|
| Registered contract | 26/26 | 100.0% |
| Bounded TLC model | 18/26 | 69.2% |
| Lean theorem | 4/26 | 15.4% |
| Z3 layout | 1/26 | 3.8% |
| Named implementation symbol | 5/26 | 19.2% |
| Implementation replay | 5/26 | 19.2% |
| Checked refinement | 0/26 | 0.0% |

Components with at least one formal artifact listed in the inventory cover 7/12. 5 first models remain pending, including deferred adapters. A model alone gives no component-wide guarantee.

### Target assumptions

| Target | Observed bound or proof count | Assumption |
|---|---|---|
| arena | 11 audited goals | Natural numbers, one block, explicit owner. No finite epoch wrap or pointer semantics. |
| http | bounded states 147, framing states 48, header states 7, native observations 25 | Six finite delimiter inputs and abstract zero to three byte bodies. Projection covers request mode at suspension or completion only. A whole HTTP head is one token. Client responses and chunk coding are excluded. Framing fields alone range over two tokens and lengths zero through two. |
| jobs | bounded states 22 | Single transaction and two leases. Eventual authoritative recovery and worker progress. |
| lifecycle | bounded states 21 | Two providers acquired in order. One caller, one inherited deadline, one retry opportunity before a single-use payload is consumed. Fair progress during graceful drain. |
| pipeline | bounded states 417 | Two abstract heads with 0–2 body bytes each, all input partitions, one pending two-byte reply, short writes and abort. Weakly fair progress. Excludes HTTP syntax and OS behavior. |
| readiness | bounded states 48, histories 48 | One open slot at epoch 42, two response bytes, at most one stale epoch 41 event and one EAGAIN. Fair progress. Projection covers current and WriteProgress.advance only. |
| request | bounded states 278, mojo fixture histories 278 | One admitted request at generation 41 with one pending write, one pending job, one reuse and fair completion. Release follows write. Job owner 0 denotes independently retained data. A request generation identifies a borrow. |
| ring | bounded states 9841, capacity 2, depth 8, publication states 137, sequential histories 9841 | Capacity two. Sequential depth eight. Publication is modeled separately under sequential consistency and fair release. |
| router | 4 audited goals | Inductive uncompressed trie on byte paths. Count node visits only. Child projection costs one abstract step. No dictionary, compression, route parameters or target timing assumptions. |
| smt | reference bits 128 | Unsigned 64-bit offset, capacity and count. Aligned base, stride eight and alignment sixteen. |
| timer | bounded states 98 | One timer due at tick 1, 3 or 5. Fair advance and dispatch with at most one three-tick stall. |
