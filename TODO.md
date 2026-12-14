# Sweet Ecosystem — 1-to-1 Pure-Mojo Porting Backlog (`TODO.md`)

> **Policy:** All libraries below are queued for **direct 1-to-1 pure-Mojo porting** under Sweet's [Constitution v3.2.0](sweet/.specify/memory/constitution.md), [N1 native migration](.kiro/specs/sweet-api-framework/native-migration.md) (zero Python/C runtime dependencies), and [S1 Mojo stability](.kiro/specs/sweet-api-framework/mojo-stability.md).
>
> **Already specified (not in this backlog):**
> - `apscheduler>=3.11.2` → [.kiro/specs/sweet-scheduler/](.kiro/specs/sweet-scheduler/design.md)
> - `tenacity>=9.1.2` → [.kiro/specs/sweet-resilience/](.kiro/specs/sweet-resilience/design.md)
> - `xstate` (+ EffectTS) → [.kiro/specs/sweet-state/](.kiro/specs/sweet-state/design.md)
> - `loguru==0.7.3` (DX/AX idioms) → [.kiro/specs/sweet-logger/](.kiro/specs/sweet-logger/design.md)
> - Server runtime shell (Kestrel/uvicorn/Go `net/http`/hyper-class) → [.kiro/specs/sweet-server/](.kiro/specs/sweet-server/requirements.md)

---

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
