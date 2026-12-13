# Sweet session audit · 13 December 2026

## Current work selection

[Stable API admission](sweet-api-framework/mojo-stability.md) supersedes earlier
implementation priorities. Continue design and formal work. The [execution model](sweet-api-framework/execution-model.md)
and [pipeline model](../../verification/tla/Pipeline.tla) cover the first transport obligations.
The 24-claim count below predates the two pipeline claims. See the live ledger for current scope.

## Follow-up after the audit

The original audit below records the pre-migration snapshot. For current behavior use [N1](sweet-api-framework/native-migration.md#observed-bootstrap-on-2026-12-13), [the verification ledger](formal/verification-status.md) and [the runnable commands](../../verification/README.md).

| Previous finding | Subsequent implementation | Still outside the evidence |
|---|---|---|
| Python greeting, compiler constraint drift | Native `build/sweet`, locked Pixi tasks, matching uv upper bound | Distribution outside a checkout |
| One text request per connection | 128 slots, persistent replies, strict framing, retained suffixes, method routing, body bytes, bounded wire output | Full HTTP profile, global memory limits and performance |
| Simulated outbound 200 | Standalone DNS, HTTP and trusted-loopback PostgreSQL exchanges | Shared worker scheduling, family racing, credentials and transactions |
| No arena identity | Required pool-issued identity in reservations and a Lean rejection theorem | A pool that issues globally distinct identities, storage and cleanup |
| Sequential list and abstract worker | Phase-aware circular queue, actual request decoder and epoll decision projections | Concurrent publication, whole worker and end-to-end refinement |
| Shared green check rows | 24 claims with individually required observations, controls and replay commands. Five mappings compare native behavior | No implementation refinement proof. External CI and release remain open |
| Random sampling missed 232 legal orders | All 880 orders enumerated. Separate seeded virtual-time recovery records wall jumps, stalls and acknowledgements | Other causal graphs and real incident capture |
| Hand-written operation effects | The verifier reads the shared users.get descriptor and follows the AX provider graph | The graph is a snapshot. The HTTP server still lacks the canonical typed operation |

## Original audit snapshot

**The first open milestone is one useful route.** The [roadmap](sweet-api-framework/implementation-roadmap.md) has substantial baseline evidence. None of milestones 1–4 meets all its exit criteria. The largest gap is that three different implementations describe what happens when a user is looked up.

I compared the visible requests, decisions, progress updates and seven substantive replies from 12–13 December against the working tree. The three pasted reviews repeat earlier proposals. I counted each commitment once. The Grok conversation and historical plans provide context. The accepted decisions are the locked Mojo 1.2 line, Flare as a reference, Mojo runtime and libraries, enumerated OS calls, and separate verification tools. Later approval expanded the documentation pass. The validator request specifically required a complete port specification. The latest instruction excludes writing unit and integration tests.

## Where the first milestone breaks

| Path | What actually runs | What can drift |
|---|---|---|
| [Typed endpoint experiment](experiments/endpoint.mojo) | A closed result type and a Users port with two substitutes. The effects pilot reports 7,752 cases. | The [framework Result](../../src/sweet/core/result.mojo) accepts a boolean and two independent optional payloads. Its constructor permits an empty success and taking a value leaves the original tag in place. The experiment cannot rule these states out of framework code. |
| [AX descriptor](../../src/sweet/ax/manifest.mojo) and [Mojo CLI](../../tools/sweet/cli.mojo) | The compiled example shares its descriptor with the AX pilot. The CLI decodes a JSON ID and passes true for both authorization and presence. | Inspection exposes denial and absence, but the CLI invocation cannot select them. There is no provider acquisition or cancellation on this path. The [effect obligations](../../verification/registry/targets.json) are hand-maintained separately. |
| [HTTP dispatch](../../src/sweet/server/http.mojo) | A dictionary keyed by literal path. The example registers only `/`. | Registering another handler at the same path replaces the first. There is no method-specific dispatch, typed path capture or link to the users.get declaration. |

The [AX experiment](sweet-agent-experience/experiments/README.md) reports 72 compiled comparisons, 600 impact queries over 100 generated graphs and **zero coding-agent trials**. Changing documentation left a 47-byte code sample unchanged. This bounds one example. Application-wide overhead, impact accuracy on real changes and task success across [E1–E8](sweet-agent-experience/agent-evaluations.md) remain unmeasured.

## Corrections to earlier evidence claims

I checked the saved local reports against the current [runner fingerprint](../../verification/tooling/gate.py). Quick passed in 4.514 s, PR passed in 94.221 s and release was blocked in 94.616 s. All three match the selected inputs beginning `a2e5c4aa3214`. The digest excludes the packaging manifest, CI workflow and most specs. The PR report has no Git revision. These are local observations from the earlier runs. This audit did not rerun the full profiles.

| Earlier shorthand | What the evidence supports |
|---|---|
| 16 invariant checks passed | The [registry](../../verification/registry/invariants.json) has 16 rows. The runner assigns shared check outcomes to them. Nine rows are model-checked, three theorem-backed, three specified and one implementation-validated. **Zero have a refinement proof.** The one validated row, INV-FIFO, covers 9,841 sequential histories of a [list-backed queue](../../src/sweet/logging/queue.mojo). Concurrent publication and reclamation have separate model evidence. |
| 278 request states replayed | The [Mojo replay fixture](../../verification/replay/request.mojo) processes model prefixes. The report names no production implementation. Likewise INV-DB1 points at a [queue stub](../../src/sweet/tasks/queue.mojo), and the [timer comparison](../../verification/differential/timer.py) runs two Python algorithms. |
| 10,000 simulation seeds | I counted unique event tuples from seeds 0–9,999 and counted legal orders by recursively choosing each enabled event, caching by completed event set. The [12-event scenario](../../verification/simulation/scenario.py) sampled **648 of 880** complete orders. It missed 232 and sampled one order 651 times. The 96-seed PR run covers 57 orders. All orders force confirmation after slot reuse and old acknowledgement after expiry. Tick is the sequence position. This covers one synthetic scenario. |
| Release protection | The [formal runner](../../verification/check.py) checks specific witnesses and failing controls. The outer gate validates registry fields and paths, then relies on eight manually maintained [release gaps](../../verification/registry/targets.json). Clearing the list while checks stay green would allow release with refinement still false. Timing budgets are reported only. The [workflow](../../.github/workflows/verification.yml) runs the PR profile. Hosted execution remains unverified. |
| Change-aware verification | The actual selector matches current source paths, expands task changes specially and falls back to the full suite on unknown paths. This working tree selects the full suite. Missing registered files can fail registry loading first. The synthetic graph pilot does not establish dependency tracking across deletions and renames or a 60-second changed-file loop. |

## Delivery and implementation gaps

* **Packaging.** [Project metadata](../../pyproject.toml) installs `sweet` as [a Python greeting](../../src/sweet/__init__.py). The compiled Mojo query tool is separate. The Python manifest omits the upper bound in [Pixi](../../pixi.toml) despite the [environment guide](../../docs/supported-environments.md). This concerns the installed command and packaging. The compiled server's direct dependencies were measured separately.
* **Migration order.** The old wrappers and installer paths were retired before [N1 phases 1–3](sweet-api-framework/native-migration.md#cutover-sequence) met parity and performance gates. The direct shared objects of three binaries match a minimal Mojo build. Static archives, recursive dependencies, late loading and feature combinations remain unaudited. At review time only the three vendor Git link deletions were staged. Committing that index alone would omit the replacement code, specs and workflow. Local vendor directories and the modified llhttp lockfile remain present.
* **Input and load limits.** [Requirement 19](sweet-api-framework/requirements.md) calls for 8 KB headers, configurable 10 MB bodies, independent 2 KB path and 4 KB query limits, 100 headers and binary preservation. The [parser](../../src/sweet/http/parser.mojo) caps the framing buffer at 16 KiB and UTF-8 bodies at 1 MiB, enforces 100 headers and discards the query without those independent bounds. The [worker](../../src/sweet/reactor/epoll.mojo) has 64 slots, closes after one response and checks encoded size after construction. [Profile A](sweet-api-framework/implementation-roadmap.md#performance-gate) calls for 128 persistent connections and 100 routes. No A–D throughput, latency, allocation or scaling claim is established.
* **Ownership.** A [reservation](../../src/sweet/memory/arena.mojo) carries offsets and epoch. Two cursors can both accept the same reservation when epochs and used ranges match. The [memory contract](sweet-memory/requirements.md) requires arena identity as well. No application allocation depends on this cursor yet.
* **Application and validation.** The [client protocol](../../src/sweet/client/protocol.mojo) can synthesize a 200 response with the supplied payload. It cannot establish network success. Of 106 Mojo files under `src/sweet`, 65 lack a nonblank, non-comment line, including all six validation and two config files. This measures scaffolding only. The [port ledger](sweet-validator/port-matrix.md) inventories 151 Pydantic and 30 Settings exports, all pending. Even at the specification level, the [remaining mapping work](sweet-validator/tasks.md) includes public submodules, signatures, interacting options, native equivalents and explicit divergences. Eleven upstream observations describe reference behavior only.

## Commitment ledger

| Commitment | Evidence | Where the evidence stops |
|---|---|---|
| Effect-oriented Sweet architecture | [Master design](sweet-api-framework/design.md), [requirements](sweet-api-framework/requirements.md), [package guide](README.md) and [experiments](experiments/README.md) | A specialized endpoint, seven graph fixtures, negative compilation and 60 lifetime schedules. General composition, typed provider acquisition, router and compiler integration are open. |
| AX as a product requirement | [Constitution XIV](../../sweet/.specify/memory/constitution.md), updated templates, [AX requirements](sweet-agent-experience/requirements.md), [architecture gates](sweet-api-framework/implementation-roadmap.md#agent-experience-gates) | Governance and ten requirement groups are present. [Compiled example](../../tools/sweet/cli.mojo) covers discover, inspect and test for one operation. |
| AX experiments | [Pilot suite](sweet-agent-experience/experiments/README.md) and [compiled query](../../src/sweet/ax/query.mojo) | Three declaration variants, 72 status comparisons, 600 impact queries, wait replay and edit controls. No production language service, general migrations, whole-app diff, production capture or real agent trials. A token sample cannot establish task success. |
| Formal review and Kiro handoff | [Methodology](formal-verification-methodology/design.md), [target index](formal/verification-status.md), [first-class runner](../../verification/README.md), [CI workflow](../../.github/workflows/verification.yml) | Bounded TLC, seven Lean theorems and one fixed layout SMT query. Coverage reports group checks by target. No machine-checked production refinement or remote CI result. |
| Ownership and scheduling | [Request replay](../../verification/replay/request.mojo), [job and timer models](formal/README.md), [simulator](sweet-simulation/design.md) | One request with one slot reuse, two leases and bounded stalls. Full scheduler, real durable workers, database recovery, shutdown and production fault replay remain open. |
| Memory | [Cursor](../../src/sweet/memory/arena.mojo), [arithmetic model](../../verification/smt/allocation.smt2), [Lean](formal/lean/Sweet/Lifetime.lean) | The model covers one 64-bit layout. The cursor implements a reset guard and epoch checks. This primitive does not back application allocations. Block pools, cleanup and actual lifetime instrumentation remain open. |
| Mojo dependency cutover | [N1 status](sweet-api-framework/native-migration.md), [platform](../../src/sweet/platform/linux.mojo), [build audit](../../verification/differential/native.py) | Removed three loader modules, old wrapper tests, dependency installer steps and Git links. Existing local checkouts were retained. Direct ELF dependency comparison covers the example CLI, TCP and HTTP binaries only. |
| HTTP and JSON | [parser](../../src/sweet/http/parser.mojo), [JSON reader](../../src/sweet/json/serializer.mojo) | Bounded request and UTF-8 JSON subsets. Complete client response parsing, binary bodies, connection persistence, writer budgets, generic typed codecs, full differential corpus and performance profiles remain open. |
| Outbound transport | [DNS cache](../../src/sweet/client/dns.mojo), [client](../../src/sweet/client/client.mojo) | Literals, localhost and cached entries. Unknown hosts fail acquisition. Actual DNS queries, native HTTP requests, PostgreSQL and authenticated transports remain open. Current client responses are simulated. |
| Validator and Settings parity | [Requirements 51–53](sweet-validator/requirements.md), [port contract](sweet-validator/design.md), [oracle](../../verification/differential/pydantic/oracle.py) | Pinned inventory and 11 upstream reference entries. No complete Mojo port. Public submodules, option interactions, parity tests and native providers remain mandatory. |

## Six layers from the review

1. **Code shape.** Closed results and explicit ports work in the typed example. Enforce this across operation declarations and providers.
2. **Static analysis.** [Source checks](sweet-static-analysis/requirements.md) recognize selected spellings and property changes. Resolve aliases, generated code, liveness and escape analysis with compiler data.
3. **Verification scope.** The latest direction excludes new unit and integration tests. The active workflow uses model replay, formal counterexamples, build audits and deterministic simulation. Earlier temporary socket and codec checks are excluded from repeatable coverage.
4. **Formal methods.** Check each claim under [named assumptions](../../verification/registry/assumptions.json). Require step correspondence before promoting it to implementation proof.
5. **Runtime.** The [simulator](../../verification/simulation/scenario.py) records synthetic choices. Production assertions, safe bounded capture, staged rollout and canary evaluation are still missing.
6. **Feedback.** The [external verifier](../../verification/sweet) reports diagnostics, scope, timing and gaps. The application-scale agent loop, hermetic runners and independent agent evaluations remain open.

## Recommended closure order

1. **Make the baseline deliverable.** Align the installed command and compiler bounds. Reproduce the vendor-free build from the proposed Git snapshot including replacement sources. Preserve local vendor edits. Bind reports to the snapshot, toolchain and shipped package.
2. **Close milestone 1.** Use one typed declaration for dispatch, inspection, diagnostics, OpenAPI, diff and effect obligations. Demonstrate success, absence, denial, invalid input, cancellation and two providers in process. Changing the ID limit must change behavior and schema together. Removing Users must produce a named failure before binding a socket. Finish the validator behavior mappings alongside this work.
3. **Close milestone 2.** Connect that operation to the worker. Record admission, terminal outcome, partial writes, release and retirement. Compare against the [request model](../../verification/tla/Request.tla) using a readiness-specific mapping. Distinguish a synchronous byte count from a future backend retaining a buffer. Identify the first divergent generation or duplicate cleanup. Bind each release claim to an observed predicate, witness, control and input digest. Require missing evidence to block automatically.
4. **Close milestones 3–4.** Demonstrate real DNS, HTTP, PostgreSQL and atomic job enqueue with recovery. Publish application and load profiles, agent evaluations and failures. Keep SIMD, io_uring, alternative protocols and compiler passes behind the explicit roadmap gates. These were deliberate deferrals.

Use `verification/sweet verify --pr` to reproduce the local selection and `verification/sweet verify --release` to inspect the blocking register. Preserve generated reports before rerunning because the runner reuses log paths.
