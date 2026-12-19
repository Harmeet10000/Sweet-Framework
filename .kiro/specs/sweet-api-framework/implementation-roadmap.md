# Sweet implementation roadmap

[Architectural review](requirements.md#architectural-review)

[S1](mojo-stability.md) controls current work across every milestone. **Design and
external verification only** until an individual slice is admitted. Start with runtime
ownership and the [socket-free protocol](execution-model.md), then framework contracts
and finally application ergonomics. No milestone depends on experimental syntax.
Use the [build order](tasks.md#build-order) to identify dependencies within each milestone.
The [older timeline](../../../docs/history/sweet-api-framework/implementation-roadmap.md)
and [research synthesis](../../../docs/research/11-synthesis-spec-merge-proposal.md)
record the original estimates and rationale. The owning specifications and
[N1 cutover checklist](native-migration.md) govern promotion.
The clean-build audit gates release. Keep old libraries out of every fallback.

## Milestones

| Order | Deliverable | Exit evidence |
|---|---|---|
| 0. Baseline | Pinned Linux build, reproducible handler fixture, deterministic graph checks, current server characterized | [Experiment runner](../experiments/README.md) plus a baseline separating known limitations from regressions |
| 1. One useful route | In-process users.get with success, missing user, auth rejection, validation failure, cancellation and two providers | Same declaration drives check, inspect, dispatch, tests and OpenAPI. Broken examples fail before startup |
| 2. One correct worker | Bounded pools, incremental HTTP/1.1, typed operation adapter, write ownership, timers, logs and metrics | Same fixtures over real sockets, including fragmented reads, pipelined input, concurrent clients and slow readers |
| 3. One real application | Outbound client, scoped PostgreSQL, transactional enqueue, local tasks, cron, graceful startup and drain | Create a user and enqueue a welcome job atomically. Test rollback, uncertain commit, redelivery and a cancelled waiter |
| 4. Scale on evidence | Per-core ownership and bounded queues, independent io_uring adapter, accept and dispatch comparisons | Mixed-load gate below, no cross-core frees, no missed completions, recorded overload recovery |
| Later | Alternative protocols, backends and compiler work | Each proposal names a current bottleneck, compatibility test, fallback and measurable win |

**Dependencies.** After S1 admission, migration and a working basic client,
follow [DR-19](../sweet-logger/tasks.md) starting with D4 file append and D5
UDP socket lifetime and size limits. Finish memory ownership
before enabling borrowed parser views. Start with minimal lifecycle, clocks and telemetry
in the first slice, then finish the package contracts as their consumers land. Use
nonblocking sockets with level-triggered epoll as the first Mojo reactor. Direct Linux
io_uring requires operation and flag probes, buffer discipline, epoll fallback and load evidence. Do not run a second polling loop
on the same worker. The V1.3 accept comparison includes SO_REUSEPORT and shared-listener
EPOLLEXCLUSIVE on a compatible backend. Record per-core imbalance and burst tails before
choosing. A result from a different server cannot determine Sweet's winner.

### Deferred listener options

- DR-29 defers SQPOLL to explicit opt-in under [server requirement 3.11](../sweet-server/requirements.md#requirement-3-listener-binding-accept-strategies-and-accept-failure-handling).
- DR-29 keeps `SO_INCOMING_CPU` outside the baseline. Measure it independently of accept strategy under [server requirement 3.10](../sweet-server/requirements.md#requirement-3-listener-binding-accept-strategies-and-accept-failure-handling).
- DR-29 defers selecting optional kernel features until runtime probes succeed. Use the [server kernel version table](../sweet-server/design.md#42-accept-strategies) to plan probes.

### Freeze gates and choices

The written baseline choices below satisfy the design selection for SP-1, SP-2
and SP-3. Implementation and all three spikes remain held under S1. No experiment
is recorded as passing by this choice.

* **SP-1.** Design explicit typed ports. The [Mojo probe](../experiments/endpoint.mojo)
  demonstrates the functional path. Decorator generation remains optional until it passes
  all four SP-1 criteria, including named cycles and equivalent generated calls.
* **SP-2 and SP-3.** Retain boot-time cron parsing and validated task registration as the
  baseline. After admission run the [scheduler](../sweet-scheduler/tasks.md) and [task](../sweet-tasks/tasks.md)
  trials separately. Neither is proved by the route probe. Keep the constructor-swap invariant.
* **G-PARSE.** Ship the scalar Mojo parser after [framing verification](native-migration.md#http-and-json).
  For SIMD, repeat the differential gate against scalar and independent fixtures, including
  P-S1–4. Require ≥10% lower end-to-end p50 on profile A, no tail regression and identical
  accepted boundaries and errors. Keep scalar available. No speedup requirement applies
  to removing foreign dependencies.
* **G-PG-PIPE and SP-4.** Honor the ORM pipeline and task journal gates before batching
  across failure boundaries or narrowing the durability window. Client HTTP/1.1 pipelining
  follows a working bounded client and stays opt-in.
* Revisit Flare at H2/H3 planning (design-study reference per DR-02). Dedicated protocol specifications now govern [HTTP/2](../sweet-http2/design.md) (gated on `G-H2` + `TlsProvider` / `h2c`), [HTTP/3](../sweet-http3/design.md) (gated on `G-QUIC` + pure-Mojo TLS 1.3/AEAD Wycheproof/CAVP audit), [WebSocket](../sweet-websocket/design.md), and [SSE](../sweet-sse/design.md). New dialects, alternate brokers, distributed job stores, OTLP, native async, SIMD, NUMA placement, eBPF steering, and compiler passes each need their own evidence under [philosophy.md](philosophy.md) Tier-0 vs Tier-1 gates. No scheduled rewrite or mandatory Seastar dependency. Honor the broker promotion trigger in tasks Req 14 and DR-03's V1 gateway exclusion.

## Agent experience gates

Follow the [AX task sequence](../sweet-agent-experience/tasks.md). Require the matching
[workflow evaluation](../sweet-agent-experience/agent-evaluations.md) before promoting
each capability. Pilot evidence informs these gates and leaves product work open.

| Milestone | Required AX evidence |
|---|---|
| 0 | Reproduce the compiled descriptor, graph, semantic edit and TLC replay pilots. Record missing implementation links |
| 1 | One real declaration drives dispatch, manifest, docs, diagnostic, isolated test and diff. Validate offline discovery, capability states, deterministic output and no residual runtime metadata cost |
| 2 | Conservative impact analysis, architecture lint, invariant ownership, virtual clock and completion scheduling. Replay fragmented I/O, timeout and generation reuse on a real worker adapter |
| 3 | Editor and CLI parity, revision-checked migrations, redacted opt-in incident capture and replay. Exercise transaction and job boundaries with deterministic substitutes |
| 4 | Run isolated coding-agent evaluations, incremental graph and context scaling, mutation effectiveness and enabled recorder cost. Publish failures and toolchain identity |

## Performance gate

These are design targets. Measure the fast path and real application separately.
At 100,000 completed requests/s on one fully occupied core the **whole CPU budget is
10 µs per completion**. At 60,000 it is 16.7 µs. The former minimum stage targets
summed to 35 µs. If those were serial on-core costs, the ceiling would be about
28,600/s before any network, middleware or logging cost. Waiting off-core affects
latency and concurrency but consumes a different budget.

| Profile | Repeatable workload | Acceptance |
|---|---|---|
| A. Local mixed | One pinned worker, HTTP/1.1 keep-alive, 128 connections, 100 routes, 50% user hit, 15% domain miss, 15% valid JSON POST, 10% invalid field, 5% unknown path, 5% wrong method. Fixed seed 1212, 256-byte JSON bodies, fixture users, normal counters and logging enabled | First target 30k completed/s, p50 ≤ 1 ms and p99 < 5 ms. Stretch 60–100k/core, p50 ≤ 250 µs and p99 < 1 ms. Zero framework heap calls after warm-up within the reference budget |
| B. Application | Same client schedule, replace fixtures with PostgreSQL and add transactional job enqueue on successful POST | Report commit-inclusive latency, pool wait, query count, commit lag and retries separately. Establish baseline before setting an SLO |
| C. Stress | 2× calibrated offered rate for 30 s, slow readers, cancelled requests, burst accepts, downstream stalls, then 60 s at half peak | No unbounded growth, each refusal counted, no stuck waiters or reuse violations. Occupancy returns to pre-burst steady range |
| D. Scale | Repeat A at 1, 2, 4, 8 and 16 physical cores where available, client capacity verified | Report actual efficiency versus single-core and per-worker distribution. 1M aggregate/s is a stretch target on a named machine |

Use an open-loop generator with scheduled-send latency such as [wrk2](https://github.com/giltene/wrk2).
Pin and record host, CPU topology, frequency policy, kernel, compiler, flags, revision,
client placement, payloads, enabled features, route mix and seed. Check response status
and bytes against the case including expected 4xx. Report offered and correct completed
rates, unexpected errors, refusals and timeouts. Do not count overload shedding toward
goodput. Settle, probe and binary-search sustainable peak, then run five 30 s rounds at
90% of peak. Compare alternatives at the same offered rate, below both peaks, as well.
Require at least 100k samples per point. Publish p50/p95/p99/p99.9 through p99.999
with sample counts and flag undersampled tails. Reject decisions above 3% relative
standard deviation across rounds per [constitution IV](../../../sweet/.specify/memory/constitution.md).
Preserve raw histograms and failed runs. A microbenchmark only identifies candidates.

**Allocation accounting.** Instrument Mojo and underlying runtime allocator calls with a positive control.
Count calls, allocated bytes, copies, pool borrows, scratch high-water and live slots
separately for success, malformed input, cancellation and saturation. Include parser,
serialization, enabled telemetry and framework error paths. Track application and toolchain
runtime use separately and report end-to-end totals. Compare process RSS with the memory
ledger. Pooled reservation and active slices of that same pool count once.

**Dispatch, L1i frontend & parked-I/O cost.** Compare a direct handwritten route, hybrid `.rodata` MPH + flat-radix index, Profile-Stratified Hybrid Lowering (Tier-A L1i-resident `< 4 KiB` descriptor core + Tier-B selective `@hot` specialization in `.text.sweet.hot` on base pages and separately with confirmed large-page backing where available), and full monomorphization at **1, 10, 100, 500, and 1,000 routes** (each with a 5-field schema + auth). Include late hits, shared prefixes, misses, method mismatch and uniform versus skewed traffic. Record clean build time, one-handler edit time, peak compiler RSS, `.text.sweet.hot` size, L1i/µop-cache/BTB/iTLB misses via `perf stat`, and 10,000-concurrent parked `PendingSlot` worker RSS (`B-IR-1..B-IR-4` in [operation-ir.md](operation-ir.md)). Keep the simplest implementation meeting the target. Reject a faster microbenchmark if full-load p99, 500-route L1i behavior, or compile/edit cost regresses without an explicit measured tradeoff.

**DX and AX.** From a clean checkout add one route, replace its repository in a test,
then remove a provider and introduce an unmapped error. Require one declaration, zero
hand-edited generated files, deterministic offline reports, both failures localized
to the right edge and a passing rerun after repair. Measure files touched, commands,
time to first diagnostic, output bytes and time to green alongside runtime results.
