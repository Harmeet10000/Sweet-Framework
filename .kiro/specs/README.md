# Sweet specification guide

Sweet is a Mojo backend framework. Small applications should read like ordinary functions.
An agent changing one endpoint should be able to determine its inputs, possible failures,
required capabilities and ownership costs without booting a server. An operator should be
able to bound its memory use even when clients stop reading.

## Finalized design decisions

A **Finalized** block fixes only the named behavior. The rest of the specifications
remain drafts. A change to a finalized decision must also update the dependent
requirements, diagnostic text and acceptance cases that rely on it. No block
authorizes implementation or certifies a working release.

| Decision | What a reader can rely on |
|---|---|
| [N1](sweet-api-framework/native-migration.md) | The boundary between shipped Mojo, platform operations and external tools |
| [S1](sweet-api-framework/mojo-stability.md) | How a dependency is admitted and when admission must be revisited |
| [AX-01 through AX-10](sweet-agent-experience/requirements.md) | What a tool must expose, preserve and refuse on behalf of an agent |
| [RES-05](sweet-resilience/requirements.md) | Which operations may retry sequentially or issue concurrent requests |
| [DR-19](sweet-logger/tasks.md) | What each logger defect ID means and which fixes come first |

### Owner decisions from the research synthesis

> **Finalized · 2026-12-19** — The owner approved the following twelve decisions
> in [synthesis order](../../docs/research/okf-swarm/SYNTHESIS.md#master-open-decisions-for-the-owner).
> For 6, 7 and 10 the approval fixes scope only. The linked contracts own the details.

| No. | Approved decision | Owning section |
|---|---|---|
| 1 | Require evidence that detects contract violations. Use coverage to guide investigation. | [Framework Req 21](sweet-api-framework/requirements.md#requirement-21-testing-support) |
| 2 | Retain permanent package-qualified identities through edits and moves. | [SPEC-RULE-4](#drafting-rules) |
| 3 | Author criteria once in specs. Derive the trace from those criteria and existing registry relationships. | [V-SPEC-01…03](sweet-verification/requirements.md#contract-trace) |
| 4 | Server owns authorized file transfer and bounded fallback. | [Static assets](sweet-server/design.md#static-assets) |
| 5 | Budget for 4 KiB pages. Require E8 evidence for huge-page claims. | [Capacity and evidence](sweet-memory/design.md#capacity-and-evidence-plan) |
| 6 | Give bounded core-local reuse its own package. Defer distributed adapters. | [Sweet Cache](sweet-cache/requirements.md) |
| 7 | Delegate passkeys in V1. Defer native WebAuthn, DBSC and the MCP gateway. | [AUTH-16](sweet-auth/requirements.md) and [AX-08](sweet-agent-experience/requirements.md#ax-08--bound-authority) |
| 8 | Keep provider-specific webhook acceptance and delivery in a standalone package. | [Webhooks](sweet-webhooks/requirements.md) |
| 9 | Separate event semantics from stream transport. Check compatibility offline across supported releases. | [Events](sweet-events/requirements.md) and [SW215](sweet-api-framework/operation-ir.md#41-published-wire-compatibility--sw215) |
| 10 | Applications own flags, experiments, entitlements, billing and notification policy. Sweet supplies reusable primitives. | [Application boundaries](#application-boundaries) |
| 11 | Keep OKF external. Require a verified content digest before relying on the bundle. | [Research and tooling](#research-and-tooling) |
| 12 | Keep the Bun rewrite skill in Git as a local skill. | [Research and tooling](#research-and-tooling) |

## Authority and evidence

> **Finalized · 2026-12-19 · Governance and workflow only**
> The [constitution](../../sweet/.specify/memory/constitution.md) governs principles.
> Edit product contracts here, in the package that owns the behavior. Use
> [the templates](../../sweet/.specify/README.md) directly. Pixi owns the environment.
> Select [evidence by failure mode](sweet-verification/requirements.md#evidence-by-failure-mode).
> The bootstrap remains an observation under [S1](sweet-api-framework/mojo-stability.md).
> Automated enforcement and the first slice's admission remain open.

Classify a reference by its role. **Authority** identifies the live criterion
or principle that can change behavior. **Evidence** identifies an observation,
model, implementation or result and its limits. **Provenance** records the
history of a decision. **Navigation** helps find a guide, example or tool.
Only the first role can supply a binding Sweet requirement. When a protocol
standard applies, specify the adopted behavior, version and scope in its owner.

For a finalized decision link its stable criterion or owning section, the
applicable evidence and the obligations still open. A registry ID is useful
where a formal claim exists. Do not invent one to fill a field. Compare the
[proposed checks](sweet-static-analysis/requirements.md#specification-references)
with [the trace contract](sweet-verification/requirements.md#contract-trace).
Use [the archive index](../../docs/history/README.md) for historical material.

## Start here

**Toolchain.** Use [Pixi](../../pixi.toml) alone. The manifest declares the Mojo
range and [the lock](../../pixi.lock) selects the build. Check the actual build
with `pixi run --locked mojo --version`. Measurements and compiler observations
from 1.2.0 describe that build only. Reproduce them on the lock before relying on them.

**Current priority · design and formal verification.** Apply [S1](sweet-api-framework/mojo-stability.md)
first. All Mojo implementation is held pending per-API stable markers. Start with the
[execution model](sweet-api-framework/execution-model.md) and [active work](sweet-api-framework/tasks.md#active-design-and-formal-work).
The [verification guide](../../verification/README.md) owns setup and run instructions.

1. Consult [Build order](sweet-api-framework/tasks.md#build-order) for prerequisites. Existing code is an observation while S1 holds. Use the owning task list for progress.
2. Read Sweet's [engineering philosophy](sweet-api-framework/philosophy.md) (anchored in the systems literature canon + Axum, Actix-web, Elysia v2, EffectTS, Seastar, Flare, and Platformatic), the [10-stage request-lifecycle performance & Flare adoption blueprint](sweet-api-framework/request-lifecycle-perf.md), and the [Mojo-only runtime decision and migration plan](sweet-api-framework/native-migration.md).
3. Read the [Canonical Operation IR](sweet-api-framework/operation-ir.md) — **the single source of truth** uniting routes, schemas, `Outcome[A, E]`, Applicative validation, `Pull` streams, providers, Profile-Stratified Hybrid Lowering, OpenAPI 3.1, AX graphs, and derived obligations — alongside the [worked operation and runtime design](sweet-api-framework/design.md).
4. Read the [agent experience contract](sweet-agent-experience/design.md) for the shared semantic graph, offline tools and [runnable AX experiments](sweet-agent-experience/experiments/README.md).
5. Treat [the experiments](experiments/README.md) as scoped evidence. Inspect their limits before citing them.
6. After S1 admission, pick a cleared item from the [implementation sequence](sweet-api-framework/tasks.md). Check the [master requirements](sweet-api-framework/requirements.md) and the relevant owner below. Use the [roadmap](sweet-api-framework/implementation-roadmap.md) for performance gates and deferrals.

| Question | Owning spec | First invariant to check |
|---|---|---|
| Why is Sweet architected this way? | [Philosophy](sweet-api-framework/philosophy.md) | The Twelve Laws, Tier-0 vs Tier-1 hardware fast paths, instruction-cache budget and optional hot text placement |
| What is the 10 µs/req `[design]` lifecycle budget & what comes from Flare? | [Request Lifecycle Perf & Flare Adoption](sweet-api-framework/request-lifecycle-perf.md) | 10-stage pipeline, 4-slot CQE `prefetcht0`, Flare PHF Paradox, stdlib risks identified on Mojo 1.2 |
| What is the single source of truth for an operation? | [Canonical Operation IR](sweet-api-framework/operation-ir.md) | One `OperationSpec` + `SchemaNode` + closed 3-exit `Outcome[A, E]`, zero shadow manifests |
| How do engineers & agents debug production hangs, crashes, and tail spikes? | [Debugging & Diagnostics](sweet-debugging/requirements.md) and [design](sweet-debugging/design.md) | Cockburn use cases, Agans 9 rules, Vostokov tagged dumps/flight recorder, Sites `<1%` timeline, Nasser detectors (`SW401..SW411`) |
| How can an agent understand, change and verify this operation? | [Agent experience](sweet-agent-experience/requirements.md) | One source of facts, versioned diagnostics, conservative impact analysis and replay |
| What has actually been verified? | [Verification pilots](../../verification/README.md) and [target index](../../verification/verification-status.md) | Match evidence to the exact property, bounds and implementation |
| What may this operation do? | [Framework](sweet-api-framework/design.md) | Declared success, failures and required ports agree with the implementation |
| How do HTTP/2 streams, HPACK and flow control work? | [HTTP/2](sweet-http2/requirements.md) and [design](sweet-http2/design.md) | Pure-Mojo sans-I/O, ring-buffered HPACK, parity-shifted `StreamSlab`, coalesced `WINDOW_UPDATE(0)`, Rapid-Reset defense |
| How do QUIC v1, QPACK and HTTP/3 work? | [HTTP/3](sweet-http3/requirements.md) and [design](sweet-http3/design.md) | Sans-I/O QUIC/H3, eBPF SCID steering, `recvmmsg`/GSO/`SO_TXTIME`, zero-blocked QPACK default |
| How are listeners, connections, limits, and shutdown owned? | [Server runtime shell](sweet-server/requirements.md), [design](sweet-server/design.md), and [research](sweet-server/research.md) | Thread-per-core slots + generation safety, split absolute deadlines, typed admission, three-phase drain, tracked upgraded connections |
| How do WebSockets work across H1, H2 and H3? | [WebSocket](sweet-websocket/requirements.md) and [design](sweet-websocket/design.md) | Unified `DuplexOp`, pre-buffer length reject (`1009`), fused SIMD unmask+UTF-8, shared broadcast slabs |
| How does zero-spin SSE work across H1, H2 and H3? | [SSE](sweet-sse/requirements.md) and [design](sweet-sse/design.md) | Unified `ServerStream`, idle `EPOLLOUT` disarm + `TimerWheel` keep-alive, lone-CR hardening |
| When can this storage be reused? | [Memory](sweet-memory/requirements.md) | A timeout ends a wait; detach 64 KiB `RequestArena` into 256 B `PendingSlot` before parking |
| Who starts and stops each provider? | [Lifecycle](sweet-lifecycle/requirements.md) | Start dependencies before dependents and unwind partial starts |
| How do plugins compose features & services with zero runtime overhead? | [Plugin System (Fastify + VS Code)](sweet-plugins/requirements.md) and [design](sweet-plugins/design.md) | Declarative `PluginManifest`, freeze-time `ScopeNode` encapsulation (`app.mount` / `app.use`), zero hot-path plugin layer, `INV-PLG-1..8` |
| What crossed the wire? | [Validator](sweet-validator/requirements.md) | One `SchemaNode`, L1i-resident descriptor engine, Applicative error accumulation, bounded diagnostics |
| Can this call retry or race H3/H2 with zero heap allocs? | [HTTP Client](sweet-http-client/requirements.md) and [design](sweet-http-client/design.md) | Pooled `ClientReqSlot`/`ClientRespSlot`, interned `OriginId`, nonblocking H3/H2 race, 20% retry budget, replayable deadline |
| What is the ~8–20 ns `[design]` hot-core logging target? | [Structured Logger (Photon v2)](sweet-logger/requirements.md) and [design](sweet-logger/design.md) | Deferred binary SPSC frontend → off-core TSC-merged Flusher, Zap `With(...)` prefix & tick sampler, Loguru DX/AX layer, `INV-LOG-1..10` |
| How do retries, budgets, circuits, and hedges stay deterministic? | [Resilience (Tenacity + EffectTS)](sweet-resilience/requirements.md) and [design](sweet-resilience/design.md) | Composable `Stop`/`Wait`/`RetryIf`, `Abort` immunity, 20% retry budget, `TestClock`/`TestRandom`, 0-alloc `PendingSlot` wait |
| How are protocol & domain state machines made explicit (`<15 ns` `[design]`)? | [Statecharts (XState v5 + EffectTS)](sweet-state/requirements.md) and [design](sweet-state/design.md) | `.rodata` bitmask LCA statecharts, `invoke`/`after` structured cancellation, `ScopeSlot[4]`, offline Mermaid/SCXML/AX export |
| What formatting, linting, and coding rules must code follow for DX/AX? | [Style (`mojo format` + STY ratchet)](sweet-style/requirements.md) and [design](sweet-style/design.md) | mblack `-l 80` canonical layout, vocabulary ratchet on changed lines, compile+format conjunction gate, measured baselines with per-file/global ceilings (`SW600..SW609`) |
| How do auth, passwords, JWT/JWKS, OAuth2, and authorization work? | [Auth (`argon2`/`bcrypt`/`itsdangerous`/`authlib` + authorization core)](sweet-auth/requirements.md), [design](sweet-auth/design.md), and [authorization research](sweet-auth/authorization-research.md) | Pure-Mojo crypto, off-reactor Argon2id/bcrypt pool, zero-alloc JWT verify, `SecretBytes` zeroization, Axum-style extractors; compiled relation/predicate checks, snapshot consistency, conservative SQL filter plans, freeze-verified object-level enforcement |
| How do rate limiting, security headers, CORS, and idempotency work? | [Guard (`slowapi` + `fastapi-guard` + GCRA)](sweet-guard/requirements.md) and [design](sweet-guard/design.md) | 16 B SipHash GCRA table, CIDR radix trie, server-side `Idempotency-Key` FSM, `sweet-health` & `sweet-openapi` |
| Can I retain this row? | [ORM](mojo-orm/requirements.md) | Cursor view or owned copy, Direct-to-Wire read projection, sans-I/O `PgPoolLedger` |
| Was this job committed? | [Tasks](sweet-tasks/requirements.md) | Local acceptance and confirmed commit have different receipts |
| What time is it? | [Scheduler (APScheduler parity)](sweet-scheduler/requirements.md) and [design](sweet-scheduler/design.md) | Intrusive `TimerWheel` + bitmask bucket skipping, full APScheduler trigger algebra, monotonic waits & civil cron |
| What libraries are queued for 1-to-1 Mojo porting? | [Porting backlog](porting-backlog.md) | `msgspec`, `asyncpg`, `alembic`, `celery`, `faststream`, `flower`, `crawl4ai`, `docling` |
| What can we explain after cancellation or unknown-unknown failures? | [Observability](sweet-observability/requirements.md) and [design](sweet-observability/design.md) | Low-cardinality `CoreMetrics` + high-cardinality `WideEventSlot`, local tail-biased sampling, `sweet analyze` BubbleUp |
| Which tenant may see this object or execute this job? | [Tenancy](sweet-tenancy/requirements.md) · [design](sweet-tenancy/design.md) · [tasks](sweet-tenancy/tasks.md) | Derive identity from verified input, preserve scope and reauthorize before effects |
| Can a caller reuse a read result? | [Cache](sweet-cache/requirements.md) · [design](sweet-cache/design.md) · [tasks](sweet-cache/tasks.md) | Recheck disclosure per reader. Evicting a result preserves the durable effect claim. |
| Can a committed change be published twice or missed? | [Events](sweet-events/requirements.md) · [design](sweet-events/design.md) · [tasks](sweet-events/tasks.md) | Atomic outbox intent, lease-fenced relay and scoped consumer inbox |
| What does a successful webhook response promise? | [Webhooks](sweet-webhooks/requirements.md) · [design](sweet-webhooks/design.md) · [tasks](sweet-webhooks/tasks.md) | Authenticate exact bytes and commit recoverable work before acknowledgement |
| What happens during a mixed-version rollout? | [Lifecycle Req 11](sweet-lifecycle/requirements.md) · [SW215](sweet-api-framework/operation-ir.md) · [ORM Req 67](mojo-orm/requirements.md) | Retain both readers until old traffic and durable work drain |
| Which queue added latency under load? | [Server transport profiles](sweet-server/design.md#loaded-latency) · [Telemetry M12](sweet-observability/requirements.md) | Report missing observations, backlog and admitted load alongside latency |

## Drafting rules

1. **SPEC-RULE-1.** Name the trigger, responsible boundary and observable response.
   Timing claims use [Req 18](sweet-api-framework/requirements.md) or remain design targets.
2. **SPEC-RULE-2.** Name the invalid, duplicate, late or unavailable case and who
   handles it. Link to the owner where a shared policy already applies.
3. **SPEC-RULE-3.** For a regression, also state the neighboring behavior that must
   survive. For example, rejecting a changed webhook payload must preserve the first
   committed event and still acknowledge an identical redelivery.
4. **SPEC-RULE-4 · Finalized 2026-12-19.** Qualify every published ID with its
   package. Use `package/requirement/criterion` for individual criteria, for example
   `sweet-api-framework/21/5`. Retain labels such as `sweet-auth/AUTH-19`.
   A move preserves identity, including its original namespace. Append new criteria,
   tombstone removals, never reuse or renumber IDs, and map split criteria to their
   predecessor. Give anonymous list items explicit local anchors before reuse.
   A normative change invalidates linked evidence under V-SPEC-02. Trace coverage and invalidation controls remain open in the [evidence tasks](sweet-verification/tasks.md#evidence-selection-and-coverage).
5. **SPEC-RULE-5.** Distinguish a proposal, an adopted draft, a finalized decision,
   implementation and evidence. A checked task or generated document cannot promote a
   claim. [V-SPEC-01…03](sweet-verification/requirements.md) defines the trace contract.
   A newly proposed lint rule stays advisory until benign and adverse controls exist.
6. **SPEC-RULE-6 · Finalized 2026-12-19.** Include an architectural review for each
   significant new or revised contract using the [five mandatory questions](../../sweet/.specify/templates/overrides/spec-template.md).
   Identify what stays the same, who can act, who owns resources, when retirement
   is safe and what observation would disprove the contract. Link shared answers,
   explain inapplicable dimensions and resolve open answers before finalization.
   See [the cache example](sweet-cache/requirements.md#architectural-review). Review answers against CHK023–024 of the [checklist](../../sweet/.specify/templates/checklist-template.md) for each change.
7. **SPEC-RULE-7.** Choose the [requirement language](../../sweet/.specify/templates/overrides/spec-template.md#requirement-language-mandatory)
   that fits the obligation. Use EARS+ for behavior under a trigger or condition.
   Use RFC-style BCP 14 for conformance and interoperability. Declare the choice
   per section when both apply. Keep each obligation under one ID.

## Finding an architectural review

Each active package keeps the five answers in its requirements document under
**Architectural review**. Follow the references there for contract-specific
exceptions. Design and task documents link back to the same answers. A proposed
counterexample describes what would disprove a claim. It supplies no run result.
Within a package review, local IDs inherit the package namespace unless
another owner is explicitly named.

| Area | Architectural reviews |
|---|---|
| Framework and extensions | [Framework](sweet-api-framework/requirements.md#architectural-review) · [Plugins](sweet-plugins/requirements.md#architectural-review) · [Lifecycle](sweet-lifecycle/requirements.md#architectural-review) · [State](sweet-state/requirements.md#architectural-review) |
| Connections and streaming | [Server](sweet-server/requirements.md#architectural-review) · [HTTP client](sweet-http-client/requirements.md#architectural-review) · [HTTP/2](sweet-http2/requirements.md#architectural-review) · [HTTP/3](sweet-http3/requirements.md#architectural-review) · [WebSocket](sweet-websocket/requirements.md#architectural-review) · [SSE](sweet-sse/requirements.md#architectural-review) |
| Resources and execution | [Memory](sweet-memory/requirements.md#architectural-review) · [Scheduler](sweet-scheduler/requirements.md#architectural-review) · [Tasks](sweet-tasks/requirements.md#architectural-review) · [Resilience](sweet-resilience/requirements.md#architectural-review) · [Cache](sweet-cache/requirements.md#architectural-review) |
| Access and data | [Guard](sweet-guard/requirements.md#architectural-review) · [Auth](sweet-auth/requirements.md#architectural-review) · [Tenancy](sweet-tenancy/requirements.md#architectural-review) · [Validator](sweet-validator/requirements.md#architectural-review) · [ORM](mojo-orm/requirements.md#architectural-review) |
| Delivery and diagnostics | [Events](sweet-events/requirements.md#architectural-review) · [Webhooks](sweet-webhooks/requirements.md#architectural-review) · [Logger](sweet-logger/requirements.md#architectural-review) · [Observability](sweet-observability/requirements.md#architectural-review) · [Debugging](sweet-debugging/requirements.md#architectural-review) |
| Tooling and developer experience | [Agent experience](sweet-agent-experience/requirements.md#architectural-review) · [Agent tooling](sweet-agent-tooling/requirements.md#architectural-review) · [Static analysis](sweet-static-analysis/requirements.md#architectural-review) · [Style](sweet-style/requirements.md#architectural-review) |
| Evidence and simulation | [Formal methodology](formal-verification-methodology/requirements.md#architectural-review) · [Verification](sweet-verification/requirements.md#architectural-review) · [Simulation](sweet-simulation/requirements.md#architectural-review) |

The [superseded combined spec](../../docs/history/http-client-and-logger-enhancement/requirements.md)
remains historical. Use the HTTP client and logger reviews above for live obligations.

<a id="ownership-of-draft-extensions"></a>

## Application boundaries

Apply tenancy wherever a tenant boundary is introduced. Events owns publication semantics independently of
any future stream adapter. Webhooks owns provider-specific signing and acceptance.
Loaded latency belongs to the server. Compatibility spans lifecycle, the Operation
IR, validator and ORM. None requires a second policy catalog.

| Application decision | Framework support |
|---|---|
| Flag rules, rollout policy and experiment statistics | [Deterministic evaluation and exposure telemetry](sweet-observability/requirements.md#optional-application-experiment-telemetry) |
| Billing and subscription policy | [Durable transitions and reconciliation](sweet-webhooks/requirements.md) in the WH-09 application example |
| Notification recipients, preferences and content | [Scheduling, deduplication and quotas](sweet-tasks/requirements.md#application-delivery-profiles-draft) |
| Identity provider and approved tool exposure | [Credential eligibility](sweet-auth/requirements.md) and [executor authority](sweet-agent-experience/requirements.md#ax-08--bound-authority) |

## Research and tooling

Skills, agent prompts and reviewer instructions are tooling. If a suggestion
conflicts with a live contract, follow its owning package and flag the
disagreement. A cached crawl, an example or a successful tool invocation
cannot amend a requirement or waive S1.

> **Finalized · 2026-12-19 · Decisions 11 and 12**
>
> Use OKF as an external secondary source. An unpinned bundle serves discovery
> only. For reliance, record its version, verified SHA-256, access date, source
> document, tier, corrections and primary evidence under the [research convention](../../docs/research/README.md).
> Keep copies out of the repository. A content pin identifies the material and
> cannot establish a claim or a measurement.
>
> Git versions the [Bun rewrite skill](../../.agents/skills/bun-rust-rewrite/SKILL.md)
> and its references. Reserve [the skills lockfile](../../skills-lock.json) for
> external imports. Revisit registration if the skill gains an independently
> published upstream that Sweet consumes.

## Reading order when documents disagree

The master requirements and design own cross-package behavior. Each package's requirements
own its internal guarantees. Agent experience governs how every package exposes those
guarantees. [AX tasks](sweet-agent-experience/tasks.md) distinguish tested prototypes from
planned product capabilities. [Formal verification](formal-verification-methodology/design.md)
owns the meaning of evidence. Use the master roadmap for release scope, then the active task
lists. A sketch, a benchmark goal or a checked box is insufficient evidence of shipped behavior.
Earlier package examples using pre-1.2 syntax are pseudocode. For working syntax use compiled
fixtures. The [prior master drafts](../../docs/history/sweet-api-framework/design.md), [Grok transcript](../../docs/research/grok-session-transcript.md)
and [research synthesis](../../docs/research/11-synthesis-spec-merge-proposal.md) preserve reasoning and alternatives.
Do not implement their superseded checklists. The [constitution](../../sweet/.specify/memory/constitution.md)
still governs project work. This revision retains DR-01 (pinned Mojo), DR-02 (Flare as a study),
DR-03 (one schema source and no V1 gateway), and the measurement gates. Decision N1 supersedes foreign-library choices in older
research and checklists. All runtime fallbacks must also be Mojo.

## Execution guides

- [Verification and gates](sweet-verification/requirements.md) · [Simulation](sweet-simulation/requirements.md) · [Architecture checks](sweet-static-analysis/requirements.md) · [Agent tooling](sweet-agent-tooling/requirements.md)
- [Validator and Settings port](sweet-validator/design.md) · [Active obligations](sweet-api-framework/tasks.md#active-design-and-formal-work)

**Bootstrap observation under S1.** The Linux bootstrap uses a [Mojo request parser](../../src/sweet/http/parser.mojo), [epoll worker](../../src/sweet/reactor/epoll.mojo) and exact path dictionary. The response owns its bytes. One response can be pending per connection. Persistent connections retain unread input across writes. See [the native migration](sweet-api-framework/native-migration.md) for the remaining protocol and release work.
