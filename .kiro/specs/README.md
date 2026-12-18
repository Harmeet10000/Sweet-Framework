# Sweet specification guide

Sweet is a Mojo backend framework. Small applications should read like ordinary functions.
An agent changing one endpoint should be able to determine its inputs, possible failures,
required capabilities and ownership costs without booting a server. An operator should be
able to bound its memory use even when clients stop reading.

## Start here

**Current priority · design and formal verification.** Apply [S1](sweet-api-framework/mojo-stability.md)
first. All Mojo implementation is held pending per-API stable markers. Start with the
[execution model](sweet-api-framework/execution-model.md) and [active work](sweet-api-framework/tasks.md#active-design-and-formal-work).
Run `bash verification/setup.sh tlc && python3 verification/check.py pipeline` for a socket-free model.

1. Read the **[Master Implementation Order & Agent Handoff Guide](../../IMPLEMENTATION-ORDER.md)** first if you are choosing what to build next or delegating work to coding agents (Waves 0 → 7, placing `sweet-state` at Wave 1 below every protocol/lifecycle/workflow subsystem).
2. Read Sweet's [engineering philosophy](sweet-api-framework/philosophy.md) (anchored in the systems literature canon + Axum, Actix-web, Elysia v2, EffectTS, Seastar, Flare, and Platformatic), the [10-stage request-lifecycle performance & Flare adoption blueprint](sweet-api-framework/request-lifecycle-perf.md), and the [Mojo-only runtime decision and migration plan](sweet-api-framework/native-migration.md).
3. Read the [Canonical Operation IR](sweet-api-framework/operation-ir.md) — **the single source of truth** uniting routes, schemas, `Outcome[A, E]`, Applicative validation, `Pull` streams, providers, Profile-Stratified Hybrid Lowering, OpenAPI 3.1, AX graphs, and derived obligations — alongside the [worked operation and runtime design](sweet-api-framework/design.md).
4. Read the [agent experience contract](sweet-agent-experience/design.md) for the shared semantic graph, offline tools and [runnable AX experiments](sweet-agent-experience/experiments/README.md).
5. Run `pixi run python .kiro/specs/experiments/verify.py` from the repository root. See [what this proves](experiments/README.md).
6. After S1 admission, pick a cleared item from the [implementation sequence](sweet-api-framework/tasks.md). Check the [master requirements](sweet-api-framework/requirements.md) and the relevant owner below. Use the [roadmap](sweet-api-framework/implementation-roadmap.md) for performance gates and deferrals.

| Question | Owning spec | First invariant to check |
|---|---|---|
| Why is Sweet architected this way? | [Philosophy](sweet-api-framework/philosophy.md) | The Twelve Laws, Tier-0 vs Tier-1 hardware fast paths, L1i/HugePage frontend budget |
| What is the 10 µs/req `[design]` lifecycle budget & what comes from Flare? | [Request Lifecycle Perf & Flare Adoption](sweet-api-framework/request-lifecycle-perf.md) | 10-stage pipeline, 4-slot CQE `prefetcht0`, Flare PHF Paradox, Mojo 1.2 stdlib landmines |
| What is the single source of truth for an operation? | [Canonical Operation IR](sweet-api-framework/operation-ir.md) | One `OperationSpec` + `SchemaNode` + closed 3-exit `Outcome[A, E]`, zero shadow manifests |
| How do engineers & agents debug production hangs, crashes, and tail spikes? | [Debugging & Diagnostics](sweet-debugging/requirements.md) and [design](sweet-debugging/design.md) | Cockburn use cases, Agans 9 rules, Vostokov tagged dumps/flight recorder, Sites `<1%` timeline, Nasser detectors (`SW401..SW409`) |
| How can an agent understand, change and verify this operation? | [Agent experience](sweet-agent-experience/requirements.md) | One source of facts, versioned diagnostics, conservative impact analysis and replay |
| What has actually been verified? | [Verification pilots](formal/README.md) and [target index](formal/verification-status.md) | Match evidence to the exact property, bounds and implementation |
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
| What libraries are queued for 1-to-1 Mojo porting? | [Porting Backlog (`TODO.md`)](../../TODO.md) | `msgspec`, `asyncpg`, `alembic`, `celery`, `faststream`, `flower`, `crawl4ai`, `docling` |
| What can we explain after cancellation or unknown-unknown failures? | [Observability](sweet-observability/requirements.md) and [design](sweet-observability/design.md) | Low-cardinality `CoreMetrics` + high-cardinality `WideEventSlot`, local tail-biased sampling, `sweet analyze` BubbleUp |

## Reading order when documents disagree

The master requirements and design own cross-package behavior. Each package's requirements
own its internal guarantees. Agent experience governs how every package exposes those
guarantees. [AX tasks](sweet-agent-experience/tasks.md) distinguish tested prototypes from
planned product capabilities. [Formal verification](formal-verification-methodology/design.md)
owns the meaning of evidence. Use the master roadmap for release scope, then the active task
lists. A sketch, a benchmark goal or a checked box is insufficient evidence of shipped behavior.
Earlier package examples using pre-1.2 syntax are pseudocode. For working syntax use compiled
fixtures. The [prior master drafts](sweet-api-framework/history/design.md), [Grok transcript](grok-session-transcript.md)
and [research synthesis](../../docs/research/11-synthesis-spec-merge-proposal.md) preserve reasoning and alternatives.
Do not implement their superseded checklists. The [constitution](../../sweet/.specify/memory/constitution.md)
still governs project work. This revision retains DR-01 (pinned Mojo), DR-02 (Flare as a study),
DR-03 (one schema source and no V1 gateway), and the measurement gates. Decision N1 supersedes foreign-library choices in older
research and checklists. All runtime fallbacks must also be Mojo.

## Execution guides

- [Verification and gates](sweet-verification/requirements.md) · [Simulation](sweet-simulation/requirements.md) · [Architecture checks](sweet-static-analysis/requirements.md) · [Agent tooling](sweet-agent-tooling/requirements.md)
- [Validator and Settings port](sweet-validator/design.md) · [Session audit](session-audit.md)

**Current evidence.** The Linux bootstrap uses a [Mojo request parser](../../src/sweet/http/parser.mojo), [epoll worker](../../src/sweet/reactor/epoll.mojo) and exact path dictionary. The response owns its bytes. One response can be pending per connection. Persistent connections retain unread input across writes. See [the native migration](sweet-api-framework/native-migration.md) for the remaining protocol and release work.
