# Sweet TODO: porting backlog and carried-over items (`TODO.md`)

> **Policy:** All libraries below are queued for **direct 1-to-1 pure-Mojo porting** under Sweet's [the constitution](sweet/.specify/memory/constitution.md), [N1 native migration](.kiro/specs/sweet-api-framework/native-migration.md) (zero Python/C runtime dependencies), and [S1 Mojo stability](.kiro/specs/sweet-api-framework/mojo-stability.md).
>
> **Already specified (not in this backlog):**
> - `apscheduler>=3.11.2` → [.kiro/specs/sweet-scheduler/](.kiro/specs/sweet-scheduler/design.md)
> - `tenacity>=9.1.2` → [.kiro/specs/sweet-resilience/](.kiro/specs/sweet-resilience/design.md)
> - `xstate` (+ EffectTS) → [.kiro/specs/sweet-state/](.kiro/specs/sweet-state/design.md)
> - `loguru==0.7.3` (DX/AX idioms) → [.kiro/specs/sweet-logger/](.kiro/specs/sweet-logger/design.md)
> - Server runtime shell (Kestrel/uvicorn/Go `net/http`/hyper-class) → [.kiro/specs/sweet-server/](.kiro/specs/sweet-server/requirements.md)
>
> **Merged on 2026-12-19.** This file also carries everything from the former `docs/todo.md`
> (252 lines, titled "# TODO List", last changed in commit `b766df3`), under "Carried over from
> `docs/todo.md`" below. The old text is kept as written, with headings one level lower and a
> dated status under each item. Nothing from either file was dropped. To read the old file as it
> was: `git show 1109985:docs/todo.md`. This file is a backlog and a record, not a specification:
> where a status names a spec, the spec governs.

## Tier 1 — Core Data & Serialization Foundations

### 1. `msgspec>=0.21.1` → `sweet-codec` / `sweet-validator`
- **Target Parity:** Zero-copy struct decoding/encoding for JSON, MessagePack, YAML, and TOML; schema validation (`Meta`, `Struct`, tagged unions, `kw_only`, `omit_defaults`, `rename`, `gc=False` semantics); JSON Schema generation.
- **Sweet Integration:** Unifies with `CanonicalOpIR` `SchemaNode` and [sweet-validator](.kiro/specs/sweet-validator/design.md) L1i-resident descriptor engine; direct receive-slab hydration with 0 intermediate DOM allocations.
- **Key Mojo Advantage:** Compile-time struct field reflection + SIMD JSON/MsgPack scanning directly into `HeadroomTxSlab` and `RequestArena`.

### 2. `asyncpg==0.29.0` → `sweet-pg` (under `mojo-orm`)
- **Target Parity:** Pure-Mojo PostgreSQL wire protocol v3 binary driver: prepared statement cache, pipelining, COPY IN/OUT streaming, LISTEN/NOTIFY, custom binary codecs (UUID, JSONB, Numeric, Arrays, Composites, Timestamptz, Ranges), SCRAM-SHA-256 + TLS, connection pooling with health checks and statement reset.
- **Sweet Integration:** Pairs directly with [mojo-orm Stage 8](.kiro/specs/mojo-orm/design.md) (Direct-to-Wire PG binary → TX JSON transcoding, sans-I/O `PgPoolLedger`, Sync-delimited 3-queue pipelining, resource-safe `Pull[Row, SessionScope]` cursors).

### 3. `alembic==1.16.5` → `sweet-migrate`
- **Target Parity:** Versioned schema migration graph (linear + branch/merge DAGs), `autogenerate` diffing against `CanonicalOpIR`/`mojo-orm` models, transactional DDL (`upgrade`/`downgrade`), offline SQL script generation, batch table alterations, and multi-DB `env` contexts.
- **Sweet Integration:** Uses `sweet-pg` (`asyncpg` port) + `sweet-state` migration FSM; emits deterministic migration diffs for AX inspection (`sweet migrate diff --json`).

---

## Tier 2 — Distributed Messaging, Queues & Operations

### 4. `celery>=5.6.2` → `sweet-celery` (extends `sweet-tasks`)
- **Target Parity:** Distributed task execution, Canvas workflow primitives (`chain`, `group`, `chord`, `chunks`, `map`, `starmap`), routing queues/exchanges, ETA/countdown scheduling, rate limits, task revokes, result backends, retries/acks_late/reject_on_worker_lost, and beat scheduler integration.
- **Sweet Integration:** Built on [sweet-tasks](.kiro/specs/sweet-tasks/requirements.md), [sweet-scheduler](.kiro/specs/sweet-scheduler/design.md), [sweet-resilience](.kiro/specs/sweet-resilience/design.md), and [sweet-state](.kiro/specs/sweet-state/design.md) (for explicit Canvas chord/chain state machines).

### 5. `faststream>=0.6.2` → `sweet-stream`
- **Target Parity:** Declarative typed event-driven broker abstraction over Kafka, RabbitMQ (AMQP 0-9-1), NATS (JetStream), and Redis Streams; typed subscriber/publisher decorators, AsyncAPI 3.0 schema generation, middleware, dependency injection, ack/nack/reject semantics, and in-memory `TestBroker` for deterministic testing.
- **Sweet Integration:** Lowers every subscriber/publisher into `CanonicalOpIR` (same typed `Outcome[A, E]`, `SchemaNode`, and AX graph as HTTP routes); zero-copy framing over Sweet's per-core reactor.

### 6. `flower>=2.0.1` → `sweet-flower`
- **Target Parity:** Real-time monitoring UI & REST/WebSocket/SSE control plane for `sweet-celery` workers and queues: live task state stream, worker pool inspection, rate-limit/concurrency control, revoke/terminate, broker queue lengths, Prometheus metrics export, and task history search.
- **Sweet Integration:** Built natively on Sweet's own HTTP server, [sweet-sse](.kiro/specs/sweet-sse/design.md), [sweet-websocket](.kiro/specs/sweet-websocket/design.md), and [sweet-observability](.kiro/specs/sweet-observability/design.md) `WideEvent` / `CoreMetrics`.

---

## Tier 3 — AI Web & Document Ingestion Pipelines

### 7. `crawl4ai>=0.8.0,<1.0.0` → `sweet-crawl`
- **Target Parity:** High-throughput AI-ready web crawler: async multi-URL dispatcher with domain politeness/rate-limiting, robots.txt compliance, sitemap/deep-crawl BFS/DFS/BestFirst strategies, HTML-to-clean-Markdown generator (fit-markdown / pruning / BM25 content filter), CSS/XPath/JSON structured extraction, caching, session/cookie persistence, and optional headless-browser CDP transport adapter (isolated out-of-process boundary).
- **Sweet Integration:** Powered by [sweet-http-client](.kiro/specs/sweet-http-client/design.md) (HTTP/1.1–3, DNS, RFC 9111 cache, cookie jars), [sweet-resilience](.kiro/specs/sweet-resilience/design.md), and [sweet-state](.kiro/specs/sweet-state/design.md) (crawl frontier FSM).

### 8. `docling>=2.72.0` → `sweet-docling`
- **Target Parity:** Unified document conversion pipeline ingesting PDF, DOCX, PPTX, XLSX, HTML, Markdown, AsciiDoc, and images into a canonical structured `DoclingDocument` IR (reading order, sections, tables with cell spans, figures, formulas, metadata), exporting to Markdown, JSON, HTML, and RAG-ready semantic chunks.
- **Sweet Integration:** Pure-Mojo streaming binary parsers + SIMD layout/text extraction, bounded `sweet-memory` arenas (no OOM on 500-page PDFs), and optional MAX/Mojo-GPU acceleration hooks for OCR and table-structure vision models.

---

## Tier 4 — Future Framework Superpowers & Post-Mortem CLI Tools

> **Status:** Approved for a later phase after core runtime & batteries-included packages ship.

### 9. Future Post-Mortem & Diagnostic CLI Tools (`sweet-debugging`)
- **`sweet doctor`:** One-command host/runtime probe checking `ulimit -n`, TCP `TIME_WAIT`/ephemeral ports, kernel `io_uring`/qdisc, DB pool health, and TLS/PROXY config.
- **`sweet analyze`:** Offline BubbleUp over `SweetBin`/`WideEvent` logs pinpointing p99.9 outlier cohorts alongside the exact microsecond `FlightRecorder` timeline.
- **`sweet replay --seed <S>`:** Deterministic local reproduction of production incidents using `TestClock` and `TestRandom`.

### 10. Future Framework Superpowers
- **Zero-Config Deterministic Time-Travel Debugging (`.sweetbundle`):** Export any production incident as a compact redacted bundle and replay exact timer firings, jittered retries, and `sweet-state` transitions offline.
- **Automatic Effect-Derived Verification & Chaos Injection:** Adding a capability port `R` (e.g., `PgTransaction + DurableEnqueue`) automatically registers its chaos tests (rollback on cancel, uncertain commit, stale ack).
- **Zero-Boilerplate End-to-End Typed SDK & Mock Server Generation (`sweet codegen`):** Emit strictly-typed TypeScript/Python/Mojo clients, OpenAPI 3.1, and a stateful mock server directly from `CanonicalOpIR`.
- **Live Cost-per-Operation Attribution:** Native per-endpoint and per-tenant CPU, allocation, DB query, and outbound-call attribution derived directly from `WideEvent` at `< 1%` overhead.

---

## Core Runtime — New Spec

### 11. `sweet-server` — runtime shell (inspired by Kestrel, uvicorn, Go `net/http`, hyper/axum)
- **Target Parity:** Typed `ServerConfig`/`EndpointConfig` with pre-bind validation; TCP/Unix/UDP/QUIC listeners with `reuseport`/shared-fd/inherited-fd accept strategies, accept backoff and degraded states; bounded connection admission (total, upgraded, active-request) with typed refusal (`PauseAccept | Reject503 | Close`); split absolute deadlines (handshake, header-receive, idle keep-alive, write-progress, min data-rate, lifetime, drain) on the shared `TimerWheel`; ordered connection-feature pipeline (trusted PROXY, TLS/QUIC handshake, logging, limits, observability); neutral protocol handoff across H1/H2/H3/WS/SSE; three-phase drain with lame-duck and protocol go-away/notification; multi-worker supervisor with readiness, crash restart, jittered `max_requests` rotation, and inherited-socket reload.
- **Sweet Integration:** Sits between the Linux reactor and the sans-I/O engines; owns connection slots/arenas/deadlines but delegates all framing, routing, schemas, middleware, and serialization to [sweet-http2](.kiro/specs/sweet-http2/design.md), [sweet-http3](.kiro/specs/sweet-http3/design.md), [sweet-websocket](.kiro/specs/sweet-websocket/design.md), [sweet-sse](.kiro/specs/sweet-sse/design.md), and [sweet-api-framework](.kiro/specs/sweet-api-framework/design.md); boot/shutdown sequencing stays with [sweet-lifecycle](.kiro/specs/sweet-lifecycle/requirements.md). Explicit gaps found in Kestrel/uvicorn/Go/hyper (hyper's missing default header timeout, Go's untracked hijacked connections, synchronized `max_requests` restarts, upgraded-connection admission) are closed structurally.
- **Key Mojo Advantage:** Thread-per-core connection slots with generation safety and zero-alloc O(1) admission/deadline checks; `io_uring` multishot accept/fixed-file indices preserving Tier-0 epoll semantics; compile-time `ProtocolSet` dispatch through the neutral `sweet.http.wire` seam with no import cycles; deterministic test-clock/drain verification. See [research](.kiro/specs/sweet-server/research.md), [requirements](.kiro/specs/sweet-server/requirements.md), [design](.kiro/specs/sweet-server/design.md), and [tasks](.kiro/specs/sweet-server/tasks.md).

---

## Carried over from `docs/todo.md`

The old file had five parts. Each keeps its original order and wording. Headings sit one level
lower than in the original, and each item ends with a status line dated 2026-12-19.

**Status values.** **open**: nothing in the tree addresses it. **specified**: a package under
`.kiro/specs/` owns it; implementation is held by S1 unless a Finalized block says otherwise.
**observed**: code exists as a bootstrap or pilot and is not admitted by S1. **superseded**: a
later decision replaced it. **done**: what the item asked for exists.

**Still open, with no owner in the tree:**

| Where | Items |
|---|---|
| Deferred list | 12 (written edge-case analysis), 13 (how AI providers' needs align with the framework), 16 (the "Returns" package; the name appears nowhere), 20 (ergonomics of Echo, Spring Boot, Laravel, Rails, Nest and .NET), 21 and 40 (Windows, macOS, other CPU architectures), 26 (standard library), 28 (RPC over Protocol Buffers and JSON-RPC), 30 (opinionated folder structure), 32 (framework versus library), 45 (project scaffolding command) |
| Deferred list, partly open | 6 (`RLIMIT_MEMLOCK` is in no live spec), 14 (threat model: the requirement exists, `SECURITY.md` is still GitHub's template), 31 (no finalized pagination, limit or sort API), 42 (SO_REUSEPORT is specified; its accept path has no TLA+ model) |
| Formal-methods plan | Goals 2 and 3 and definition-of-done rows 2, 4 and 5 wait on the test-policy decision and on binding claims to code; see part C |

### A. DECISIONS MADE (2026-05-31)

✅ 1. rename it to Sweet from Axiom - DONE
✅ 2. V1: Use libuv (epoll/kqueue fallback), V2: Add Seastar
✅ 3. V1: Use libuv via FFI, V2: Migrate to Mojo native async + Seastar
✅ 4. V1: Scalar implementations, V2: Add SIMD + MLIR optimizations
✅ 5. See implementation-roadmap.md for detailed plan


| # | Status (2026-12-19) |
|---|---|
| 1 | **done.** |
| 2 | **superseded.** [N1](.kiro/specs/sweet-api-framework/native-migration.md) makes the runtime pure Mojo. There is no libuv, and Seastar is a design study only (DR-02). |
| 3 | **superseded.** Same decision. The FFI bindings were deleted in commit `b766df3`. The "native Mojo async" half waits on S1: async is an unmarked capability. |
| 4 | **kept.** Tier 0 is the scalar parser on epoll. SIMD and io_uring are Tier 1 behind the roadmap's measurement gates. The MLIR half has no live spec; see items 34 to 39. |
| 5 | **kept.** The roadmap is [implementation-roadmap.md](.kiro/specs/sweet-api-framework/implementation-roadmap.md). |

### B. ACTIVE TODO (V1.0 - Current Week)

#### Week 1: Environment Setup ✅ COMPLETE
- [x] Install Mojo compiler (latest stable)
- [x] Install C libraries (libuv, llhttp, yyjson, liburing, c-ares)
- [x] Set up project structure
- [x] Create FFI wrappers
- [x] Create test files
- [x] Documentation

**Status (2026-12-19).** Completed in May 2026 for the tree as it was then. **Superseded by
N1** for two of its lines: commit `b766df3` deleted `src/sweet/ffi/` and the vendored libraries,
so the C libraries and the FFI wrappers are gone. Setup today is `./scripts/install-deps.sh` with
Pixi; see `docs/getting-started.md`.

### C. EXPANDED SCOPE — FORMAL-METHODS-DRIVEN SIMPLIFICATION (target: 100x faster)

**Status on 2026-12-19.** This part was added in commit `b766df3` on 2026-12-13. Most of the
machinery it asks for now exists under `verification/` and in two specs,
[formal-verification-methodology](.kiro/specs/formal-verification-methodology/design.md) and
[sweet-verification](.kiro/specs/sweet-verification/requirements.md). What is still missing is
the binding between models and code, and one owner decision.

| Part of the plan | Status (2026-12-19) |
|---|---|
| Lean 4 for protocol codecs and state machines | **partly.** Lean proofs exist for the arena and the byte-trie router (`verification/lean/`). No codec has a Lean proof; HTTP framing is modelled in TLA+ (`HttpBoundary`, `HttpFraming`, `Headers`). "llhttp-facing" is superseded: the parser is native Mojo. |
| TLA+/PlusCal for the reactor, queues, lifecycle, cancellation and drain | **partly.** 20 modules in `verification/tla/` cover parking, lifecycle and drain, leases, readiness, the request, the pipeline and the seqlock. None covers the SO_REUSEPORT accept path or the rule that no two workers own one connection. |
| Property tests | **partly, and contested.** Five suites exist under `tests/property/`. The verification profiles exclude them (`formal/README.md`), and the specs disagree about tests; see the last row. |
| Trace validation | **partly.** Four replay fixtures in `verification/replay/`, `verification/sweet replay` and one minimized regression exist. The 2026-12-13 snapshot in `formal/verification-status.md` records 5 of 26 claims bound to an implementation symbol and 0 with checked refinement. |
| Invariant register | **exists.** `verification/registry/invariants.json` holds 26 claims, each with a witness and a control that must fail. |
| "Every invariant gets a property test" (the default rule) | **open; owner decision.** `session-audit.md` (lines 29 and 80) says unit and integration tests are excluded. `mojo-orm/requirements.md` (line 1205) requires 80%+ coverage with unit and integration tests, and `sweet-observability/requirements.md` (line 396) assumes them. |

**The three headline goals and the definition of done:**

| Goal or done-criterion | Status (2026-12-19) |
|---|---|
| Goal 1: delete half the codebase | **moot as written.** The FFI-era codebase was replaced by the N1 rewrite. No line-count baseline was recorded. |
| Goal 2: every fixed bug becomes a property test | **open.** Depends on the test decision. One regression is recorded: `verification/regressions/stale-confirmation.json`. |
| Goal 3: find all implicit invariants | **in progress.** 26 are registered. By the 2026-12-13 snapshot 18 are model-checked, 4 are proved in Lean and 1 in Z3. |
| Done 1: half the LOC removed | **not measurable.** See goal 1. |
| Done 2: every historical fix has a named property test | **open.** |
| Done 3: each invariant proved, tested or explicitly open | **partly.** The register records a status for every claim. Checked refinement is 0 of 26. |
| Done 4: every invariant has a property test with recorded seeds | **open.** |
| Done 5: baseline versus current benchmark recorded | **open.** `benchmarks/` holds four comment-only files and one 25-line script. |

The scope map in the original text uses numbers from an earlier list. Its "item 77"
(SO_REUSEPORT) is item 42 in part D.

---

**Original text, as added on 2026-12-13.**

**Rationale (Flare as reference).** A Mojo networking/API framework has four layers where formal methods pay: protocol state machines and codecs (Lean 4 — prove RFC conformance, rule out invalid transitions and abstract buffer overruns), concurrency and reactor design (TLA+/PlusCal — TLC finds interleaving bugs tests never hit), higher-level API semantics (request lifecycle, router/middleware composition, streaming, error handling — "every request eventually gets a response or clean cancellation"), and ownership/lifetime contracts (Lean, especially at FFI boundaries). Start with small TLA+/PlusCal models for the concurrent core, Lean for protocol codecs, implement in Mojo only after the design stabilises, then validate real traces against the model. Formal methods will not write high-performance Mojo or a complete FastAPI-style surface; they buy confidence in the hardest parts. The investment pays under high load and reliability requirements.

#### Three headline goals

- [ ] **Delete half the codebase without breaking anything** — every deletion must be covered by an invariant or property test that survives it.
- [ ] **Turn every bug we've ever fixed into a property test** — no bugfix closes until a regression property exists; `git log --oneline --grep=fix` is the source list.
- [ ] **Find all implicit invariants, formally prove them or find counterexamples** — then turn every invariant into a property test; an invariant that is neither proved nor tested stays explicitly open with its counterexample.

#### Where each tool applies here

- **Lean 4**: llhttp-facing HTTP/1.1 parser contract, header/body/path/query limits, WebSocket framing, future HPACK/QPACK, QUIC and TLS handshakes. Model the state machine, prove the RFC property, keep the proof next to the design.
- **TLA+/PlusCal**: thread-per-core reactor, task queue, connection lifecycle, cancellation, graceful drain, SO_REUSEPORT accept path. Check: no two workers own one connection; cancellation always respected; no lost requests or double responses; graceful drain terminates; no starvation under load.
- **Property tests**: request lifecycle, middleware ordering, router/extractor contracts, cache invalidation, error paths, every historical bug, and every invariant in the register — the executable bridge between the proved model and the Mojo code.
- **Trace validation**: after implementation, check real execution traces are allowed by the TLA+ model. Re-run models whenever concurrency or protocol handling changes.

#### Invariants → property tests (default rule)

- Every invariant gets a property test. The proof covers all states of the model; the property test samples the implementation and catches drift from that model.
- Generators are derived from the invariant's domain, never from the implementation's output. Shrinking enabled, seed recorded, failing case reproducible.
- A property is not done until it fails on at least one known bad implementation or historical bug — otherwise it may be tautological.
- Proof alone is enough only for invariants enforced by Mojo's type/ownership system or compile-time constants; add a property anyway if the contract crosses an FFI boundary.
- Invariants that cannot be fuzzed cheaply (kernel states, resource exhaustion) get a debug-build assertion plus a model-checking result, and are marked as such in the register.

#### Workflow

1. Write the smallest model for the subsystem before touching Mojo.
2. Run TLC or the Lean checker; fix the design on counterexample, not the code.
3. Make the minimal Mojo change and delete the code it replaces.
4. Add the property test that would have caught the original bug or enforced the invariant.
5. Delete until the properties still pass — deletion is the performance lever: every removed branch, allocation, and indirect call is hot-path headroom toward the 100x target.
6. Benchmark against a recorded baseline (`wrk -t4 -c100 -d30s http://localhost:8000/`), recording throughput and p50/p99. 100x is a target to measure, not a claim.

#### Scope map to existing deferred items

- item 12 (edge cases / where things fail) → customer edge categories plus counterexample search
- items 26–33 (standard library, security) → prove security invariants before widening the surface
- item 43 (zero-cost FFI) → prove ownership/lifetime contracts at each FFI boundary first
- item 77 (SO_REUSEPORT) → TLA+ model of the accept path before implementation
- items 34–39 (MLIR preemption / reductions / scheduling) → model scheduling invariants before injecting passes

#### Definition of done

- [ ] Half the current LOC removed, all property tests green
- [ ] Every historical fix has a named property test
- [ ] Invariant register: each invariant proved, tested, or explicitly open with a counterexample
- [ ] Every invariant in the register has a property test with recorded generators and seeds (or an explicit reason it cannot be fuzzed)
- [ ] Baseline vs current benchmark recorded, 100x status stated honestly

---

### D. DEFERRED TO LATER VERSIONS

Numbers are those of the source, which numbers two items 34 (the second with a comma).

4. add future support for pattern matching when it comes to mojo (V2+)
     - **Status (2026-12-19):** **held by S1.** The 1.2 release notes document pattern matching (`mojo-stability.md`), which says that proves nothing about an exhaustive result representation. Result types are designed as explicit closed cases meanwhile.
5. middlewares and plugins should be separate(research first), also search how deugging should be done for async task(make a clean hexgonal like interface if possible)
     - **Status (2026-12-19):** **specified.** Plugins are `sweet-plugins`. The middleware pipeline and the ports are in `operation-ir.md`. Debugging is `sweet-debugging`.
6. see the implementation of SeaStar/Glommio/tokio-uring in the plan and check if it works with proposed plan of Task_Queue implementation of single and multicore, RLIMIT_MEMLOCK ≥ 512 KiB (for io_uring), tokio vs Node.js event loop/uvloop
     - **Status (2026-12-19):** **partly.** The queue is `sweet-tasks`. Kernel requirements for io_uring are tabulated in `sweet-server/design.md`. `RLIMIT_MEMLOCK` is in no live spec. Seastar and tokio are design studies only (DR-02, N1).
7. check if photon(logger) and http client is in plan or not
     - **Status (2026-12-19):** **yes, both.** `sweet-logger` ("Photon v2") and `sweet-http-client`.
8. add plan for WebSockets & SSE, also check for UDP(research with gemini first)
     - **Status (2026-12-19):** **specified.** `sweet-websocket` and `sweet-sse`. UDP is covered by `sweet-http3` (QUIC over UDP) and by the unreviewed `docs/sweet-api-framework/KERNEL_NETWORK_DRIVER_RESEARCH.md`.
9. add complete support for Auth and OAuth inpired from on in Agent_saul and use paseto tokens
     - **Status (2026-12-19):** **specified; partly observed.** `sweet-auth`. `src/sweet/auth/paseto.mojo` exists but is not admitted by S1.
10. what things so i need to keep i mind for proper use of SeaStar and efficiently squeesing the performance without crashes, any kind of thrashing(GC), memory burst, how threads model work if make more threads internally in the server
     - **Status (2026-12-19):** **superseded as asked.** There is no Seastar under N1. The concerns are owned by `sweet-memory` (arenas with budgets, no garbage collector) and `sweet-server` (one worker per core).
11. evaluate seastar and Glommio and others
     - **Status (2026-12-19):** **done.** Report 07 (`docs/research/07-flare-foundation-evaluation.md`) evaluated the Seastar-style design through Flare and was ratified as DR-02: a design study, not the foundation.
12. analyse where are the edges cases of all these things lie and where they fail
     - **Status (2026-12-19):** **open as a written analysis.** No failure matrix exists. Commit `87280e2` added 15 adversarial test suites, and `tests/property/` holds five property suites.
13. check how big companies like Modal, Modular etc and small/mid comapnies need to scale AI offerings with mojo and how can this framework align with there goals
     - **Status (2026-12-19):** **open.** No research report answers it.
14. make a complete list if security concerns that that should be included in Design before implementation
     - **Status (2026-12-19):** **partly.** Rules are in `sweet-guard` and `sweet-auth`. `sweet-api-framework/requirements.md` (line 322) requires a threat model before a trust boundary becomes public. `SECURITY.md` is still GitHub's template.
15. carefully analyse platformatic's watt and new features in Linux Kernel for other optimisations
     - **Status (2026-12-19):** **done (research).** Reports 08a and 08b cover Platformatic. Kernel features are in the Tier 0 and Tier 1 table of `philosophy.md` and in `sweet-server/design.md`.
16. check if Returns package is properly adopted
     - **Status (2026-12-19):** **open; the name is unclear.** Nothing in the tree mentions a "Returns" package. If this is the Python `returns` library, its counterpart is `Outcome[A, E]` and `Result[T, E]` (`operation-ir.md`, `src/sweet/core/`).
17. SIMDJSON, apscheduler, seaStar, celery, faststream, tenacity, all major plugins of fastify, FastAPI and others needs to be ported or reused check
     - **Status (2026-12-19):** **covered.** Specified: APScheduler (`sweet-scheduler`), Tenacity (`sweet-resilience`), Fastify plugins (`sweet-plugins`) and FastAPI dependencies (the provider graph in `operation-ir.md`). In the backlog above: Celery (4) and FastStream (5). SIMD JSON parsing is Tier 1 (`request-lifecycle-perf.md`). Seastar: see item 11.
18. OpenAPI Docs should have a modern look along with the old one
     - **Status (2026-12-19):** **specified.** `/_sweet/openapi.json` with Scalar or Swagger UI, internal by default (`sweet-guard/requirements.md`, line 72).
19. FastAPI depends needs to be same here too
     - **Status (2026-12-19):** **specified.** Declared providers and the freeze-time provider graph (`operation-ir.md`; reconciled in report 06).
20. check what developer ergonomics from Echo, FastAPI, spring Boot, laravel, rails, ruby, effectTS, Nest, .NET
     - **Status (2026-12-19):** **partly.** `philosophy.md` is anchored in Axum, Actix-web, Elysia, EffectTS, Seastar, Flare and Platformatic. The frameworks named here have not been studied.
21. also think about this working in cross platform like windows, macOS
     - **Status (2026-12-19):** **open.** Linux x86-64 only (`docs/supported-environments.md`; diagnostic `SW302`).
22. check for feasibility of this with implementation from popular frameworks
  - Enforce max header size (8KB)
  - Enforce max body size (10MB, configurable)
  - Enforce max path length (2KB)
  - Enforce max query string length (4KB)
  - Enforce max header count (100)
     - **Status (2026-12-19):** **specified; the code lags.** `Requirement 19: Security` in `sweet-api-framework/requirements.md`. `session-audit.md` records that the current parser caps the framing buffer at 16 KiB and bodies at 1 MiB and discards the query.
23. verify of all the metaprogramming features used
     - **Status (2026-12-19):** **tracked, held.** Spikes SP-1 to SP-3 (`implementation-roadmap.md`, `sweet-tasks/tasks.md`). Metaprogramming is in the deferred-capabilities table of `mojo-stability.md`.
24. should i have a ctx object like in koa and go framwworks and have all the things available in it
     - **Status (2026-12-19):** **specified.** The request context is in `sweet-api-framework/design.md` and `execution-model.md`.
25. from the orginal plan check whether all the hacks where inlcuded in the design or not
     - **Status (2026-12-19):** **done by research.** Reports 02, 04 and 06 map the two `rough_plan_*.md` files into the specs. Those files were removed on 2026-12-19; read them with `git show 1109985:docs/rough_plan_server.md` and `git show 1109985:docs/rough_plan_blitz.md`.
26. make a standard library inspired from go, python, rust, Effect.ts
     - **Status (2026-12-19):** **open.** No spec proposes a Sweet standard library.
27. One plugin could take down the entire app, while plugins can work, they require way more engineering effort to get the second sarchitecture right. They will cause endless support woes and costs and in the end not even cover all of the features that your customers want. so understand what makes a good plugin arch from fastify, salesforce, retools
     - **Status (2026-12-19):** **specified.** `sweet-plugins` follows the Fastify and VS Code model.
28. also implement RPC with Proto-Bufs and JSON-RPC
     - **Status (2026-12-19):** **open.** No spec. Protocol Buffers appear only as the V2 OTLP export format (`sweet-observability/requirements.md`).
29. plan and add receive side scaling (RSS), NUMA Topologies, SO_INCOMING_CPU
     - **Status (2026-12-19):** **specified in part.** `request-lifecycle-perf.md` and `sweet-tasks` cover receive-side scaling and NUMA placement; `sweet-server` lists `SO_INCOMING_CPU`. The accept strategy waits on the A/B that DR-29 defers.
30. add grouping of routes, add opinionated folder structure
     - **Status (2026-12-19):** **partly.** Route grouping is `app.mount` in `sweet-plugins`. No spec defines a folder structure.
31. do i need a Global Error handler? will it need diff error as values, if yes which ones? add APIFeatures for standard pagination, cursor, limit, sort.
     - **Status (2026-12-19):** **specified in part.** Errors are values (`Outcome[A, E]`), and each operation declares a closed failure set and an error mapper (`operation-ir.md`, ARCH-006). Pagination is one ORM task (`mojo-orm/tasks.md`, line 467) and a cursor rule in `sweet-agent-experience/operation-manifest.md`; no API is finalized.
32. what makes a framework and library
     - **Status (2026-12-19):** **no owner.** `philosophy.md` is the nearest text.
33. use appropriate design patterns like Context Object pattern and others as necessary
     - **Status (2026-12-19):** **partly.** The context object is specified (item 24). No document lists the design patterns in use.
34. use MLIR to emit Coroutines so to bypass OS context switches entirely.
34, see what is index and arith dialects which are hardware agnostic for writing code.
     - **Status (2026-12-19):** **deferred by S1; both lines are numbered 34.** Compiler hooks and native coroutines are in the deferred-capabilities table of `mojo-stability.md`, and the roadmap gates compiler work. `MLIR` appears in no live spec.
35.  use MLIR to solve the "Abstraction Penalty." In the BEAM, if you want to use AVX-512 instructions, you have to write a NIF, which breaks your portability. In MLIR, you use the vector dialect. The vector dialect is the ultimate "hack": it represents virtual vectors of arbitrary size. During the lowering phase, the MLIR vector-to-llvm pass detects if the CPU supports AVX-512, NEON, or SVE and generates the specific machine instructions. You get the portability of a VM with the bare-metal performance of hand-tuned assembly.
     - **Status (2026-12-19):** **deferred.** SIMD is Tier 1 in the roadmap. How it is written, intrinsics or dialects, is not specified.
36.  The BEAM is stable because it handles preemption and fault isolation (Let It Crash) at the VM level. In Mojo, you are working on bare metal, so you have to build these guards yourself.
Preemption via MLIR: Standard Mojo async is cooperative (like Python or Rust), meaning a "greedy" function can block the thread. To get BEAM-like preemption, you can use an MLIR transformation pass to inject check-points into your code loops.
Reliability (Isolation): BEAM processes share nothing. In Mojo, you can achieve this by using the Memory and Pointer APIs to ensure that "Tasks" (Mojo's version of processes) operate in strictly partitioned memory segments, essentially building a "Software-Defined Sandbox."
     - **Status (2026-12-19):** **deferred.** The scope map in part C requires scheduling invariants to be modelled before any compiler pass exists.
37.  Yes, and it is a powerful combination. Seastar is a C++ framework designed for "shared-nothing" high-performance asynchronous tasks (used in ScyllaDB). Since Mojo has top-tier C++ Interop, you can use Seastar as your underlying "Engine."
The Strategy: Use Seastar to manage the Core-per-Thread architecture and high-performance I/O (using io_uring), while using Mojo/MLIR to write your actual business logic (like legal document parsing).
The Integration: You would import the Seastar headers into Mojo. Since Seastar relies heavily on C++ Futures, you would write a small Mojo wrapper that translates seastar::future into Mojo’s async tasks.
     - **Status (2026-12-19):** **superseded by N1.** There is no C++ runtime. Seastar is a design study (DR-02).
38.  No. Rewriting the BEAM in Mojo would be a massive, redundant undertaking. Instead, you should port the abstractions.  BEAM Concept     Mojo/MLIR Equivalent
Process          asyncrt.Task (Isolated via MLIR Dialects)
Scheduler        Seastar's Core-per-core Reactor
Preemption       Loop Instrumentation (The "Hack")
Distribution     Mojo's built-in support for cross-node GPU/CPU clusters
     - **Status (2026-12-19):** **superseded in part.** The reactor and scheduler rows assume Seastar. Isolation is `sweet-memory`; preemption is deferred (item 36).
39.  The Hidden Layer: To truly mimic the BEAM’s stability look into MLIR's Control Flow (cf) dialect.
The BEAM's "Reduction Counter" works by counting function calls. You can replicate this by writing a custom MLIR Pass that targets cf.br (branch) and cf.cond_br (conditional branch) operations. For every branch, you decrement a register-based counter. If it hits zero, the pass forces a yield to the Seastar reactor.
This is how the "chosen ones" achieve hard preemption without an OS kernel. By doing this at the MLIR level, you get the performance of C++ but the "unkillable" nature of Erlang. If a massive OCR task on a complex legal brief starts hogging the CPU, your MLIR-injected counter will pause it every 4000 "reductions," keeping the rest of your IDE perfectly responsive. This is something the JVM simply cannot do because its bytecode is sealed away from this level of manipulation.
     - **Status (2026-12-19):** **deferred.** See item 36.
40.   will it run on diff CPU archs maybe due to LLVM?
     - **Status (2026-12-19):** **open.** Same as item 21.
41. should be flexible enough like FastAPI/express while also supporting framework like rules and battery included approach
     - **Status (2026-12-19):** **specified.** The laws in `philosophy.md` and the requirements in `sweet-api-framework/requirements.md`.
42. add SO_REUSEPORT and others for better performace, Utilizing SO_REUSEPORT and Mojo's concurrency primitives to create a lock-free, thread-per-core listener architecture.
     - **Status (2026-12-19):** **specified; its model is missing.** The roadmap keeps SO_REUSEPORT as the initial accept strategy behind the DR-29 A/B. No TLA+ module covers the accept path.
43. does mojo offers 0 cost FFIs? and how good is the support for C, C++, Rust
     - **Status (2026-12-19):** **superseded by N1.** The runtime must be Mojo. Only enumerated OS calls cross private platform bindings (`native-migration.md`).
44. how will SO_REUSEPORT incorporate with Seastar
     - **Status (2026-12-19):** **superseded by N1.** There is no Seastar.
45. add a script like the ones in bunx which sets up/scaafolds a project.
     - **Status (2026-12-19):** **open.** No scaffold command exists. The CLI has `discover`, `inspect`, `test`, `check` and `openapi` (`tools/sweet/cli.mojo`).

### E. Reference notes on Kiro (not backlog items)

The text below followed item 45 in the old file. It describes Kiro's spec workflow and compares
Kiro with GitHub Spec Kit. It is carried unchanged and is not a backlog item.

````markdown
Kiro’s big differentiator is its "Requirements Analysis" feature, which uses formal logic solvers to catch contradictions in your code before it prints.
What are specs?
Specs or specifications are structured artifacts that formalize the development process for features and bug fixes in your application. They provide a systematic approach to transform high-level ideas into detailed implementation plans with clear tracking and accountability.

With Kiro's specs, you can:

Break down requirements into user stories with acceptance criteria
Build design docs with sequence diagrams and architecture plans
Track implementation progress across discrete tasks
Collaborate effectively between product and engineering teams
Core Structure
Every spec generates three key files that form the foundation of your specification:

requirements.md (or bugfix.md) - Captures user stories, acceptance criteria, or bug analysis in structured notation
design.md - Documents technical architecture, sequence diagrams, and implementation considerations
tasks.md - Provides a detailed implementation plan with discrete, trackable tasks
Idea for feature 'foo'

Open spec session in chat

Click '+' in spec pane

.kiro/specs/foo

requirements.md / bugfix.md

design.md

tasks.md

Three-Phase Workflow
All specs follow a three-phase workflow that transforms your idea into executable implementation:

Requirements or Bug Analysis - Define what needs to be built or fixed

Feature Specs: User stories and acceptance criteria in requirements.md
Bugfix Specs: Bug analysis with current/expected/unchanged behavior in bugfix.md
Design - Create technical architecture and implementation approach in design.md

System architecture and component design
Sequence diagrams and data flow
Error handling and testing strategy
Tasks - Generate discrete, executable implementation tasks in tasks.md

Trackable tasks with clear outcomes
Real-time status updates as you implement
Run tasks individually or all at once
Task Execution
Kiro provides a task execution interface for tasks.md files that displays real-time status updates. Tasks are updated as in-progress or completed, allowing you to efficiently track implementation progress and maintain an up-to-date view of your development status.


Running tasks in parallel
When you click Run all Tasks on a spec, Kiro analyzes your task list, figures out which tasks depend on each other, and runs independent tasks concurrently. For most feature specs, this cuts execution time significantly without any setup.

Kiro builds a dependency graph of the tasks in your tasks.md and groups independent tasks into waves:

Wave 1 — all tasks with no dependencies. These run concurrently.
Wave 2 — all tasks whose dependencies were satisfied by Wave 1. These run concurrently.
Wave N — continues until all tasks are complete.
Waves execute sequentially; tasks within a wave execute concurrently.

Types of Specs
Kiro supports two types of specs to match your development needs:

Feature Specs
For building new features and capabilities in your application. Feature Specs guide you through requirements gathering, technical design, and implementation planning with two workflow variants: Requirements-First and Design-First. For well-understood features, you can also use Quick Plan to auto-generate all three artifacts without approval gates.

Learn more about Feature Specs →

Bugfix Specs
For systematically diagnosing and fixing bugs with surgical precision while preventing regressions. Bugfix Specs help you identify root causes, design fixes, and validate that nothing else breaks.

While open-source tools like **GitHub Spec Kit** and community frameworks like **k-sdd** successfully replicate the *workflow* of Spec-Driven Development (SDD) (the structural handoff of `requirements.md` $\$rightarrow `design.md` $\$rightarrow `tasks.md`), **Amazon Kiro** maintains a massive architectural edge.

The primary differences lie in **where the intelligence lives** and **how correctness is verified**. Open-source frameworks act as thin orchestration scripts around a text editor, whereas Kiro is a fundamentally re-engineered development environment.

---

## 1. What Differentiates Kiro from OpenSource Alternatives

The key differences across the SDD lifecycle are organized below:

| Feature Layer | GitHub Spec Kit / Open-Source Frameworks | Amazon Kiro |
| --- | --- | --- |
| **Verification Strategy** | **Syntax Checking & Unit Tests:** Relies on basic code execution or standard unit tests written by the user (or the LLM). | **Mathematical Invariant & Property-Based Testing:** Automatically analyzes the design for logical contradictions and generates fuzz/property tests. |
| **Architecture Execution** | **Sequential Automation:** Spawns a linear chain of command line operations or sequential agent calls. | **Parallel Swarm Execution:** Uses a cluster of dedicated asynchronous agents working simultaneously across the repository map. |
| **Context Integration** | **Static Text Flattening:** Uses tools like file flatteners to feed raw codebases into the LLM context contextually. | **Deep OS & Multimodal Binding:** Natively binds live terminal states, repository graph maps, git diffs, images, and live AWS environments. |
| **Automation Flow** | **Rigid CLI Pipelines:** Requires manual steps, slash commands, or static approvals via Markdown file edits. | **Autopilot vs. Supervised State Machine:** Toggles natively between a fluid chat UI/supervised mode and a completely autonomous loop. |

---

## 2. Why Kiro Has the Edge: The Underlying Implementation

Kiro does not simply ask an LLM to "write a specification". It wraps the agentic lifecycle inside deep systems engineering and advanced validation logic.

### A. Mathematical Invariant Verification (Property-Based Fuzzing)

* **The Edge:** Open-source spec kits use the LLM to write code, and then use the same LLM to generate basic example-driven unit tests (e.g., "assert $2+2 == 4$"). If the LLM misunderstands an edge case, it misses it in both the code and the test.
* **Implementation:** Kiro implements automated **Property-Based Testing** (inspired by formal methods like QuickCheck or formal logic constraints). It analyzes the `design.md` file to deduce systemic invariants—rules that must *always* remain true across all inputs (e.g., "An order total can never be negative", or "An ID generation algorithm must be strictly idempotent"). It then programmatically subjects the generated code to high-velocity property fuzzing to break the implementation mathematically before it ever hits a human reviewer.

### B. Forked Native Environment vs. Wrapper Extensions

* **The Edge:** Open-source alternatives are usually terminal tools, CLI utilities (`specify`), or VS Code extensions that have to pass data through API bottlenecks.
* **Implementation:** Kiro is an independent, **fully-forked Code-OSS (VS Code core) desktop application**. Because it controls the underlying editor engine, its agents don't just paste text; they have semantic control over the IDE's internal state. They listen directly to file-system change loops through native **Agent Hooks** (triggering automated validation scripts on a file save) without locking up the user interface.

### C. Live Cloud & Ecosystem Virtualization

* **The Edge:** Local spec kits have zero visibility into your real-world infrastructure; they can only generate text based on local files.
* **Implementation:** Kiro features a deep, bidirectional integration with **AWS services and Model Context Protocol (MCP) servers**. For example, when connected to a SageMaker Studio Space or generating Terraform infrastructure, Kiro spins up secure SSH tunnels and live runtime bridges. Its parallel agents actively run diagnostic `bash` commands, look at your live database catalogs, query actual API schemas, and cross-reference cloud realities with your structural documents in real time.

---

## The Verdict

Open-source spec engines are excellent for structuring your thoughts and preventing unstructured "vibe-coding". However, Kiro has the edge because it treats the specification as an **executable contract**. It pairs advanced LLM models (like Claude 3.7 Sonnet) with local static code analysis, property-based verification engines, and native IDE hooks to turn those markdown files into living, self-correcting codebases.

---

[Spec Driven Development with Kiro](https://www.youtube.com/watch?v=YRbFUi7l3MA)

To see this system working in practice, this live breakdown by the AWS engineering team highlights exactly how they use Kiro's spec-driven pipeline over ad-hoc coding methods to build secure prototypes.
````
