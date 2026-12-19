# Sweet porting backlog

**Backlog. Unscheduled. Every item is held by [S1](sweet-api-framework/mojo-stability.md).**

The numbered ports identify parity targets. Versions identify the reference
interfaces, without adding dependencies. Under [N1](sweet-api-framework/native-migration.md)
each port would use native Mojo. Before scheduling one, describe the missing behavior
in its owning package, define limits and failure cases, then apply the framework
[build order](sweet-api-framework/tasks.md#build-order). Existing code and pilots
are observations only. No port here admits a runtime or blocks the baseline.

## Proposed ports

### Data and serialization

1. **`msgspec>=0.21.1` → `sweet-codec` and [validator](sweet-validator/design.md).**
   Compare JSON, MessagePack, YAML and TOML encoding and decoding. Map `Meta`,
   `Struct`, tagged unions, keyword-only fields, default omission, renaming,
   `gc=False` semantics and JSON Schema to `SchemaNode`. Compare reflection,
   scalar and SIMD scanning, direct slab hydration and arena use. Count copies and
   intermediate allocations, including on malformed input.
2. **`asyncpg==0.29.0` → `sweet-pg` within [ORM](mojo-orm/design.md).**
   Compare PostgreSQL v3 binary codecs for UUID, JSONB, Numeric, arrays,
   composites, Timestamptz and ranges. Include prepared statement caching,
   COPY streaming, LISTEN/NOTIFY, SCRAM-SHA-256, TLS, pool health and reset.
   Assess direct JSON transcoding, scoped cursors and Sync-delimited pipelining
   under the existing pool and pipeline gates.
3. **`alembic==1.16.5` → `sweet-migrate`.** Compare versioned linear and
   branching histories, merges, generated ORM diffs, transactional upgrades and
   downgrades, offline SQL, batch alterations and multiple database contexts.
   Use the ORM migration planner and evaluate deterministic `sweet migrate diff --json`
   output across equivalent input orderings.

### Messaging and operations

4. **`celery>=5.6.2` → `sweet-celery`.** Extend [tasks](sweet-tasks/requirements.md)
   with candidate Canvas chains, groups, chords, chunks, map and starmap.
   Cover queue and exchange routing, ETA, countdown, rate limits, revocation,
   result stores, retry, late acknowledgement, worker loss and periodic jobs.
   Coordinate scheduler, resilience and state transitions.
5. **`faststream>=0.6.2` → `sweet-stream`.** Compare typed publishers and
   subscribers over Kafka, RabbitMQ (AMQP 0-9-1), NATS JetStream and Redis Streams.
   Consider AsyncAPI 3.0, middleware, injection, ack/nack/reject and an in-memory
   test broker. Use [events](sweet-events/requirements.md) for semantics and
   `CanonicalOpIR` for schema, outcome and dependency projections. Measure framing
   copies at the reactor boundary.
6. **`flower>=2.0.1` → `sweet-flower`.** Compare a monitoring UI and REST,
   WebSocket and SSE control surfaces for task streams, history, worker pools,
   rate and concurrency controls, revocation, termination, queue depth and
   Prometheus metrics. Separate read access from administrative effects.

### Ingestion

7. **`crawl4ai>=0.8.0,<1.0.0` → `sweet-crawl`.** Compare concurrent dispatch,
   per-domain politeness, robots.txt, sitemaps and breadth-first, depth-first
   and best-first frontiers. Include Markdown conversion, pruning, BM25 filters,
   CSS/XPath/JSON extraction, caching and session persistence. Use the HTTP
   client's egress rules, resilience and bounded frontier state. Evaluate
   browser automation only within permitted external tooling boundaries.
8. **`docling>=2.72.0` → `sweet-docling`.** Compare PDF, Office, HTML,
   Markdown, AsciiDoc and image conversion to a document representation with
   reading order, hierarchy, spanned cells, figures, formulas and metadata.
   Export Markdown, JSON, HTML and semantic chunks. Measure peak arena use
   on 500-page inputs and bounded failure on oversized inputs. Evaluate
   streaming parsing, SIMD and optional OCR or layout acceleration separately.

### Tooling and runtime references

9. **Incident diagnosis.** Consider host probes in `sweet doctor` for descriptor
   and port pressure, kernel features, database pools and TLS/proxy settings.
   Correlate `sweet analyze` outlier cohorts with flight recorder timelines.
   Reproduce selected runs using `sweet replay --seed`, controlled clocks and
   random inputs. See [debugging](sweet-debugging/requirements.md).
10. **Derived tools.** Explore redacted replay bundles for timers, jitter and
    transitions, fault scenarios derived from effects, typed TypeScript, Python
    and Mojo clients plus stateful mocks from the IR. Evaluate per-operation and
    per-tenant CPU, allocation, database and outbound attribution. The proposed
    overhead below 1% needs a matched workload and a measured baseline.
11. **Server shell.** The [server requirements](sweet-server/requirements.md)
    own configuration, transport handoff, listener admission and recovery,
    deadlines, drain and supervision. Kestrel, uvicorn, Go and hyper/axum are
    comparison targets for missing header deadlines, upgraded connections and
    synchronized worker restarts.

## Carried-over questions

The following IDs preserve references from the original deferred list, including
its two different items numbered 34. Read the original wording with
`git show 1109985:docs/todo.md`. The merged snapshot at `ba1a108:TODO.md`
also preserves the early environment checklist, status notes and Kiro comparison.
The old libuv and C++ setup proposals are superseded by N1. The original
line-count and 100× targets lack a comparable pre-migration baseline.

| Original IDs | Question or disposition |
|---|---|
| 4, 16 | Identify which “Returns” package was intended. Compare its composition rules with closed outcomes and evaluate exhaustive matching only after admission. |
| 5, 19, 24, 27, 33 | Review middleware, plugin failure containment, dependency injection, request context and async diagnostics against [plugins](sweet-plugins/requirements.md) and the [operation IR](sweet-api-framework/operation-ir.md). Compare Fastify, FastAPI, Koa, Go, Salesforce and Retool where their lifetimes differ. |
| 6, 10, 11, 37, 38, 43, 44 | Keep Seastar, Glommio, tokio-uring, uvloop and BEAM as design comparisons. Investigate core isolation, worker count, bursts, queue ownership and whether a given backend actually needs locked memory. The old 512 KiB suggestion is an unconfirmed estimate. N1 excludes a foreign runtime. |
| 7–9, 18 | Use the owning contracts for [logging](sweet-logger/requirements.md), [HTTP client](sweet-http-client/requirements.md), [WebSocket](sweet-websocket/requirements.md), [SSE](sweet-sse/requirements.md), [QUIC datagrams](sweet-http3/requirements.md), [OAuth and PASETO](sweet-auth/requirements.md), and [OpenAPI UI exposure](sweet-guard/requirements.md). Assess any general UDP API separately. |
| 12, 14, 22 | Build a failure matrix by trust boundary covering malformed, exhausted, cancelled and ambiguous requests. Include header size and count, body, path and query limits from [framework Req 19](sweet-api-framework/requirements.md). Record the threat model and expected responses before exposure. |
| 13 | Compare scaling and serving requirements at small teams and AI providers such as Modal and Modular. Identify the contracts a backend framework should own. |
| 15, 29, 42 | Study Platformatic and kernel mechanisms. Model exclusive ownership under competing accepts, then compare RSS, NUMA, CPU affinity and shared listeners under [DR-29](sweet-api-framework/implementation-roadmap.md#deferred-listener-options). |
| 17 | See [scheduler](sweet-scheduler/design.md) for APScheduler, [resilience](sweet-resilience/design.md) for Tenacity, [state](sweet-state/design.md) for XState and Effect, and [logger](sweet-logger/design.md) for Loguru. Keep SIMD JSON behind G-PARSE and distributed messaging in ports 4–5. |
| 20, 32, 41 | Compare flexible library use with application conventions across Echo, FastAPI, Express, Spring Boot, Laravel, Rails, Ruby, Effect, Nest and .NET. Identify which policies belong to applications. |
| 21, 40 | Evaluate Windows, macOS and additional CPU targets against the private platform boundary. Compiler targeting alone cannot establish support. |
| 23, 34a, 34b, 35, 36, 39 | Keep metaprogramming under SP-1–3. Defer compiler experiments in coroutine lowering, index, arithmetic and vector dialects, loop checkpoints and reduction counters. Model isolation, progress and cancellation before considering a compiler pass. |
| 25 | Reports 02, 04 and 06 trace earlier optimization ideas. The source plans are recoverable at `1109985:docs/rough_plan_server.md` and `1109985:docs/rough_plan_blitz.md`. |
| 26, 28 | Assess whether Go, Python, Rust and Effect-style standard-library facilities, Protocol Buffers RPC or JSON-RPC warrant new packages. |
| 30, 45 | Compare a scaffold command and conventional directory layout with existing route groups and `app.mount`. |
| 31 | Assess global error rendering against operation-specific failures. Define stable pagination, cursor, limit and sort behavior across ORM, wire schemas and generated clients before proposing an API. |

### Simplification and regression evidence

Use [verification requirements](sweet-verification/requirements.md) to choose
evidence by failure mode. For a proposed simplification, identify the invariant,
search historical fixes for counterexamples and name an observable regression.
For generated cases derive the input domain independently, retain the seed and
minimized failure, and demonstrate a control that fails. For type-enforced,
concurrent or kernel-bound obligations, record the relevant compiler check,
model, assertion or trace and its limits. Include ownership, cancellation, routing,
cache invalidation and shutdown. Leave any untested scope explicit. Measure
changes against the [same workload](sweet-api-framework/implementation-roadmap.md#performance-gate).
