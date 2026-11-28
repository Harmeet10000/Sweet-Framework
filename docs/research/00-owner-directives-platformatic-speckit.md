# Owner Research Directives — Platformatic Deep-Dive & Spec Kit Rules

> **Provenance:** Owner-provided research directives, pasted 2026-11-28 (from the Grok project session).
> Status: **binding research backlog input** for the sweet research program. Feeds agents R8a, R8b, R9 and
> the synthesis pass. Claims inside are leads — verify against primary sources (github.com/platformatic/platformatic,
> blog.platformatic.dev) before relying on them in specs.

---

## Part 1 — Platformatic package inventory (priority order for sweet)

### Priority 1. Runtime model — wattpm + runtime + globals + itc
Goal: extract the thread-per-application model, supervision, lifecycle, inter-thread messaging, and how NFRs
(logging, metrics, tracing) stay orthogonal. Mojo equivalents: threads / explicit memory ownership.
- `@platformatic/wattpm` — Node.js Application Server (Watt); runs multiple apps as worker threads in one process; lifecycle, multi-core utilization, inter-thread messaging.
- `@platformatic/runtime` — lower-level runtime orchestrating microservices as one unit; programmatic start, monorepo support, private messaging.
- `@platformatic/globals` — typed accessors for runtime context (logger, messaging, application ID, base path, metrics, health) — pattern for a typed explicit runtime-context API instead of global state.
- `@platformatic/itc` — Inter-Thread Communication primitives — study for zero-copy/low-overhead messaging with manual memory control.
- `@platformatic/foundation`, `@platformatic/basic`, `@platformatic/control` — shared utilities, minimal scaffolding, control plane surfaces.

### Priority 2. Service & gateway layer — service + gateway
Goal: plugin model, composition, OpenAPI/GraphQL generation strategy.
- `@platformatic/service` — Fastify-based HTTP service with OpenAPI + GraphQL, plugins, sensible defaults.
- `@platformatic/gateway` (formerly composer) — API gateway composing services into one public API (OpenAPI composition, GraphQL federation, conflict resolution).
- `@platformatic/node` — "bring your own server" adapter pattern (runs plain Node/Express/Fastify/Koa in Watt).

### Priority 3. Data / ORM layer — sql-mapper family
Goal: schema → entities → APIs mapping, connection/entity lifetimes, allocation-conscious design.
- `@platformatic/sql-mapper` (HIGH priority for sweet ORM design), `@platformatic/db` + `@platformatic/db-core`,
- `@platformatic/sql-openapi` (SQL schema → REST/OpenAPI), `@platformatic/sql-graphql` (→ GraphQL),
- `@platformatic/sql-json-schema-mapper` (SQL → JSON Schema — validation/OpenAPI),
- `@platformatic/sql-events` (CDC-style change events — event-sourcing ideas), `@platformatic/db-authorization` (authz at the data layer).

### Priority 4. Observability — telemetry + metrics + globals logger
Goal: zero/low-allocation structured logging + metrics that still feel first-class.
- `@platformatic/telemetry` (OpenTelemetry integration), `@platformatic/metrics` (Prometheus-style design),
- `@platformatic/http-metrics` (request-level HTTP metrics without heavy allocation).

### Priority 5. High-performance messaging client — @platformatic/kafka (VERY high priority as case study)
Goal: concrete techniques for high-throughput clients under controlled memory.
- `@platformatic/kafka` — pure TypeScript/JS, no native deps; low event-loop overhead; streaming + callback + promise APIs; pluggable serializers; Schema Registry (Avro/Protobuf/JSON); connection pooling; batching.
- `@platformatic/kafka-opentelemetry` — OTEL instrumentation pattern.
- `@platformatic/kafka-hooks` — Kafka-as-HTTP-webhooks / request-response abstraction.
- Smaller utilities worth a quick look: `@platformatic/dynamic-buffer`, `@platformatic/wasm-utils` (buffer & low-level perf techniques).

### Priority 6. Capability / adapter pattern
Goal: clean lifecycle contract (init / start / stop / build) letting heterogeneous applications plug into one runtime — study `@platformatic/next`, `astro`, `vite`, `remix`, `react-router`, `tanstack`, `nest`, `nitro`, `nuxt` for the CONTRACT, not the frameworks.

### Also study (CLI/tooling): `@platformatic/cli`, `create-platformatic`/`create-wattpm`, `@platformatic/generators`, `wattpm-utils`, `wattpm-pprof-capture` (profiling support).

## Part 2 — Platformatic blog deep-dives (2025–2026), backend-filtered priority

| # | Post | Date | Extract for sweet |
|---|------|------|-------------------|
| 1 | "How We Made @platformatic/kafka 223% Faster" | Nov 2025 (upd. 2026) | Allocation reduction, pipelining, back-pressure, variance control, beating native clients without C++ — transferable to HTTP client / messaging layer. |
| 2 | "Introducing @platformatic/memcached" | Sep 2026 | Meta protocol, full request pipelining, incremental parsing, `writev`, zero runtime deps — reference design for high-performance clients in Mojo. |
| 3 | "Query Pipelining in node-postgres" | Aug 2026 | Protocol-level pipelining → 2–3× throughput — relevant to ORM/DB driver design. |
| 4 | "sqlite-js-stream: Litestream, rewritten for Node" | Oct 2026 | Streaming SQLite replication; WAL handling; sub-linear memory growth discipline. |
| 5 | "node:vfs: what actually landed" | Oct 2026 | Virtual FS in Node core — packaging / single-binary / embedded deployment thinking. |
| 6 | "We cut Node.js' Memory in half" (V8 pointer compression) | ~2025/2026 | Aggressive memory-reduction mindset; measuring real latency impact. |
| 7 | "More threads on an already busy machine" | Sep 2026 | Critique of scaling thread pools with CPU count — worker-model design input. |
| 8 | "State Without a Landlord: Durable Workflows…" | Sep 2026 | State ownership, recovery, versioning for durable components. |
| 9 | "Introducing secure-eval-worker" | Sep 2026 | Least-privilege execution, isolation, capability dropping — if sweet ever exposes scripting/plugins. |
| 10 | "Heap Profiling in @platformatic/flame & Watt" | Oct 2025 | CPU + heap profiling integration — bake observability/profiling in early. |
| (low) | Watt 3 intro, multi-threading / SO_REUSEPORT benchmarks; inter-thread messaging; NFR abstraction posts | — | Architecture context for runtime model. |

Secondary (skip unless needed): Next.js/TanStack SSR benchmarks, PHP/Python bridges, ICC Planner, agent orchestration.

## Part 3 — Engineering principles to adopt (recurring Platformatic themes)

1. **Protocol-level performance first** — optimize the wire protocol (Kafka, memcached meta, Postgres pipelining) before adding abstraction layers.
2. **Full request pipelining on a single connection** — multiple outstanding requests, responses matched correctly; avoid request→wait→next patterns.
3. **Minimize allocations and scheduler pressure** — incremental buffer parsing, combined writes (writev), no promise/future churn, SoA thinking where it helps; measure VARIANCE as carefully as mean.
4. **Zero (or near-zero) runtime dependencies for core clients.**
5. **Measure under realistic concurrency; report median AND variance under sustained load.**
6. **NFR abstraction as a first-class design goal** — logging/metrics/tracing/limits orthogonal to business logic; runtime injects, apps consume via clean typed API (`@platformatic/globals` pattern).
7. **Capability / lifecycle contracts** — clean `init` / `start` / `stop` (sometimes `build`) boundaries.
8. **Sub-linear memory growth** in streaming/replication/caching paths.
9. **Explicit control and observability over magic** — hard parts visible and tunable, not hidden.

## Part 4 — Spec Kit integration rules (Mandatory)

GitHub Spec Kit scaffolding ALREADY EXISTS in the repo at `sweet/` (`.specify/` templates/scripts, constitution v1.0.0 ratified 2026-06-29 — currently GENERIC, not sweet-specific; speckit prompts in `.pi/prompts/`).

### Setup
1. Check whether `specify` / `specify-cli` is available (`uv tool list`, `command -v specify`).
2. If missing: `uv tool install specify-cli` (or current recommended one-liner from https://github.com/github/spec-kit). Prefer `uv`.
3. Prefer working with the existing project structure and `.kiro` specs; do NOT force a fresh `specify init` that overwrites conventions.

### Usage rules (do NOT use Spec Kit naively)
- Spec Kit is a structured process tool, NOT a replacement for engineering judgment.
- Customize templates, constitution, and quality gates to sweet's conventions before generating artifacts.
- Every Spec Kit artifact must reflect:
  - Explicit / controlled memory management as first-class concern (ownership, arenas, pooling, lifetime rules).
  - Performance characteristics measurable and justified (allocations, latency, memory footprint under load).
  - Bun-inspired (allocators, SoA where appropriate, cold/hot path separation) and Platformatic/Watt-inspired (NFR abstraction, worker model, observability defaults) principles in the technical plan and constitution.
  - Systems-level, debuggable, maintainable designs over "framework magic".
  - Existing research/specs (`.kiro/`, docs/) take precedence over generic Spec Kit defaults.

### Required customization before heavy use
1. Run/update `/speckit.constitution` so project principles explicitly capture: controlled memory ownership model; performance & allocation budgets; observability as non-negotiable; explicit control over hidden runtime magic.
2. Override/extend default templates (spec, plan, tasks, checklist) to force: memory ownership diagrams/lifetime rules; allocation & zero-copy strategy; ORM/HTTP/logger/allocator interactions; concrete performance targets + measurement method.
3. Treat generated artifacts as DRAFTS; review against research findings; reject/rewrite generic or under-specified sections.

### Workflow preference
Research → Evidence synthesis → Customized constitution + templates → Specify / Plan → Deep review → Tasks.
Do NOT jump to `/speckit.specify` or `/speckit.plan` on complex systems features before the technical analysis (memory model, ORM lifetime, logger allocation) is done. When Spec Kit and deep research conflict, research + project conventions win.

### Output expectations for any Spec Kit artifact
- Note on what was customized and why; pointers to supporting research; explicit open questions / risky areas.

### Practical sequencing advice (owner-endorsed)
- Constitution FIRST — single highest-leverage step.
- Treat Spec Kit as a structured writer, not an oracle.
- Preserve existing work: `.kiro` is source of truth; evolve, never discard.
- Optional: project-local template presets so future features inherit memory/performance requirements.
