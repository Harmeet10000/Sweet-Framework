# R3 — ORM/Data-Layer Deep-Dive: Adversarial Review of the mojo-orm Spec

**Research task:** R3 of the sweet project research series
**Date:** 2026-11-28
**Subject:** `.kiro/specs/mojo-orm/` — requirements.md (60 requirements — *not* 56 as commonly cited; the numbered requirements run 1–60), design.md (2,315 lines, 48 numbered correctness properties), tasks.md (651 lines, 0/11 phases done).
**Method:** Spec read in full; adversarial comparison against primary-source evidence from real data layers (libpq, pgx, sqlx, rust-postgres, Npgsql/HikariCP patterns, SQLAlchemy 2.0, Diesel, Prisma, asyncpg, PgBouncer, PostgreSQL docs). Local SQLAlchemy 2.0 corpus mined with citations (`.firecrawl/sqlalchemy/`). Cross-checked against R1 toolchain findings (`docs/research/01-mojo-toolchain-verification.md`) for Mojo 1.2.0 language reality. All numbers are either cited or labelled as estimates/assumptions.

---

## 1. Lead findings (top risks and what to change)

Ordered by (likelihood the issue bites in production) × (impact on correctness/performance). Each maps to a merge-ready amendment in §3.

### F1. Zero-copy `UnsafePointer` views over wire buffers conflict with arena reset and entity lifetime — the spec's flagship optimization is unsafe as designed (CRITICAL)

design.md's Hydration Engine (~lines 305–345) stores string fields as `StringView(self.wire_buffer + offset + 8, field_len)` **into the connection's wire buffer**, while entities are arena-allocated and live in the identity map until session end. Nothing ties wire-buffer lifetime to entity lifetime. Every production driver solved this exact problem, and none solved it with "silent zero-copy into owned entity storage":

- **libpq** documents that `PQgetvalue` pointers are valid *only until `PQclear`* on the `PGresult` — lifetime is explicit and documented, not hidden (postgresql.org/docs/current/libpq-exec.html).
- **pgx (Go)** reuses scratch buffers between `Rows.Next()` calls; values are invalidated after `Close()` or the next `Next()`, so its own `CollectRows`/`RowToStructByName` helpers *copy* into fresh allocations (github.com/jackc/pgx v5 docs; issue #1707 documents how easy the misuse is).
- **sqlx (Rust)** encodes the constraint in the type system: `Decode<'r, DB>` ties `&'r str`/`&'r [u8]` decodes to the row's buffer lifetime; escaping requires an owned `String` (sqlx `Decode` trait docs). The borrow checker *forbids* the bug sweet's design permits.
- **SQLAlchemy/DBAPI land**: drivers copy by default; text protocol returns fully materialized strings.

Sweet has no borrow checker linkage here: `UnsafePointer` (in Mojo 1.2.0, unified into `Pointer[type, MutUntrackedOrigin]` — R1 report §migration-risk) bypasses Mojo's origin/reference-invalidation machinery, which is *experimental* anyway (1.0 notes; roadmap "Finalizing internal origins" ⬜). Additionally, `IdentityMap.clear()` calls `arena.reset()` (design ~lines 830–833) while wire buffers are typically freed/recycled when the query closes — a use-after-free window the spec doesn't even discuss.

**TOAST makes it worse:** over the binary protocol PostgreSQL **detoasts before transmission** (storage-toast.html), so a single TEXT/BYTEA/JSONB field can arrive as a multi-hundred-MB fully-materialized value. A "view" over it is not free — it pins the entire wire buffer (up to the value's size) for as long as any entity holds a view of it, silently defeating the 64KB-block arena model and blowing memory bounds under concurrent load. Medium-size (~2KB) values already cause disproportionate detoast cost server-side (hakibenita.com/sql-medium-text-performance) — the spec's SIMD numbers (design ~lines 370–373) measure parse-stage throughput and ignore this.

**Change (Amendment A1):** two-tier hydration. Scalars decode in-register into the arena entity (that part is sound). Variable-size values **copy into the arena** for entities entering the identity map; zero-copy `StringSpan` views are offered only via an explicit scoped cursor API (rows must be consumed before the next fetch — sqlx's lifetime rule made visible in the API). Document buffer ownership: the wire buffer is owned by the connection, views borrow it, entities own copies.

### F2. Identity map + dirty tracking assume reference semantics; Mojo structs are values (CRITICAL)

design.md's `IdentityMap.get` returns `ptr.load[T]()` — a **copy** of the entity (design ~lines 813–817). Property 24 ("Identity Map Uniqueness: ... should return the same object instance for all accesses") and Property 20 (dirty tracking from value A to B) are unimplementable with value semantics: mutating a returned copy can never reach the tracked entity, and `__setattr__` interception (tasks 9.2) does not exist for Mojo structs. Python/SQLAlchemy's identity map works because objects are heap references; Diesel avoids the problem entirely by not having an identity map.

**Change (Amendment A2):** make the identity map the *owner* of mutable entity storage (arena-allocated `OwnedPointer`-style slots), and make all entity access go through session-mediated accessors that record field diffs at write time (write-barrier API, not attribute interception). Alternatively drop transparent identity mapping in V1 and provide `session.get(T, pk)`-keyed caching explicitly. The spec must pick one; today's text quietly assumes both.

### F3. The statement cache spec conflates two different caches; a shared pool-wide LRU of server prepared statements cannot work (HIGH)

Req 6 + 52 + design (~lines 530–565) describe one shared `LRUCache[String, PreparedStatement]` keyed by SQL text + isolation level, with `invalidate_for_connection` scanning by `connection_id`. But a named prepared statement is **per-connection server state** (PostgreSQL session state; SQLAlchemy PG dialect docs list prepared-statement handles among state requiring `DISCARD`/`DEALLOCATE` reset-on-return). Production drivers all cache per connection: pgx v5 default cache is **512 entries per connection** (github.com/jackc/pgx wiki "Automatic Prepared Statement Caching"); the SQLAlchemy **asyncpg** dialect documents a per-DBAPI-connection cache, default **100 statements/connection**, worth "10% or more performance improvement" (`.firecrawl/sqlalchemy/dialects/sqlalchemy-dialect-postgresql.json`, asyncpg section). pgx's own guide notes the multiplication hazard: 200 query patterns × 20 pooled connections ≈ 4,000 server-side statements.

What *can* be pool-wide is the **compiled-SQL cache** — SQLAlchemy's compilation cache (`.firecrawl/sqlalchemy/core/sqlalchemy-core-connections.json`, "SQL Compilation Caching", `Dialect.supports_statement_cache`) caches the SQL *string* keyed by query-AST + dialect, which is connection-independent. The spec's design (~line 544: `cache_key = sql + ":" + isolation_level`) also has it backwards — prepared statements on PG do not depend on the client isolation level; the connection's session state does.

Also missing: statement-name collisions across connections (pgx generates unique names per connection), `DEALLOCATE` on LRU eviction (req 52.11 says "properly deallocated" without defining it), and **PgBouncer transaction-mode** compatibility (PgBouncer 1.21, Oct 2023, added protocol-level named prepared statements but `max_prepared_statements` must be configured; older/statement-pooling setups need an unnamed-statement fallback — pgx's five `QueryExecMode`s exist precisely for this).

**Change (Amendment A3):** split into (a) per-connection bounded prepared-statement cache (default 256–512, configurable, DEALLOCATE on evict, unique statement names `st_<conn>_<n>`), and (b) pool-wide compiled-SQL cache keyed by AST+dialect+server-version-class. Add an explicit `QueryExecMode`-style fallback chain for poolers.

### F4. Req 37.4–37.6 specify Python DBAPI drivers in a Mojo ORM — spec section is incoherent (HIGH, cheap fix)

Requirements 37.4–37.6 read: "SHALL support psycopg3 and asyncpg driver backends", "mysqlclient and aiomysql", "sqlite3 and aiosqlite". These are Python packages; a Mojo ORM cannot use them (except via Mojo's Python interop, which would inject the GIL/allocations into the zero-alloc request path). This section was evidently transplanted from SQLAlchemy's dialect+DBAPI layering (the corpus confirms the pattern: `postgresql+asyncpg://`, driver-per-dialect URL, `.firecrawl/sqlalchemy/core/sqlalchemy-core-engines.json`).

**Change (Amendment A5):** redefine "driver backends" as *transports*: PostgreSQL = native Mojo implementation of the Extended Query protocol (parse/bind/execute, SCRAM-SHA-256 auth, TLS); SQLite = FFI to `libsqlite3` (stable C API, embedded, no wire protocol to implement — the pragmatic exception to sweet's avoid-FFI rule); MySQL = deferred to V2. This also answers the "PG wire parsing in Mojo vs FFI to libpq" trade-off: libpq FFI would bring an event-loop-hostile blocking socket layer (libpq's own async API is a single blocking-fd model that doesn't compose with thread-per-core reactors without its own thread), while the PG wire protocol is well-documented (~100 message types, binary format for results), and asyncpg/psycopg3/pgx prove independent implementations are routine. Authentication (SCRAM-SHA-256, SASL) and TLS are missing requirements — see F11.

### F5. Connection checkout target (<500ns) is contradicted by the spec's own checkout flow (HIGH)

Req 57.4 demands sub-500ns warm checkout; design.md's `checkout()` (~lines 443–479) runs `validate_connection(conn)` — "Health check (1–3ms)" per its own comment — **on the fast path**. A 1–3ms round trip is 2,000–6,000× over budget. HikariCP's sub-microsecond claim (its README/wiki) applies to pool-internal handoff; its borrow-time validation uses JDBC4 `isValid` and its wiki explicitly pairs `pool_use_lifo` with recycle/pre-ping strategies handled off the hot path (`.firecrawl/sqlalchemy/core/sqlalchemy-core-engines.json`: `pool_pre_ping` = "tests connections for liveness upon each checkout" — an option, not a default; `pool_use_lifo` docs say "ensure that a recycle or pre-ping strategy is in use to gracefully handle stale connections").

**Change (Amendment A8):** fast path = lock-free `try_pop` + cheap local state check only; liveness via background sweep on idle connections (invalidate on sweep failure), or post-idle-threshold validation; connection age/idle recycling (SQLAlchemy `pool_recycle` precedent) instead of per-checkout `SELECT 1`. Req 57.7's "1–3ms health checks before reuse" must move off the borrow path explicitly.

### F6. Multi-tenant isolation (Req 8) is app-level only — weaker than the production RLS pattern (HIGH security)

Req 8 injects `WHERE tenant_id = $t` at the query engine. This fails for raw SQL (req 8.6 gates it but doesn't eliminate it), any query the builder miscompiles, and DB-side writes by other tools. The production pattern (2024–2026 consensus across Encore, Road-to-Enterprise, EF Core writeups, and the well-documented pooled-connection leak class): **database-enforced RLS policies reading a transaction-local GUC** — `SELECT set_config('app.tenant_id', $1, true)` (the `true` = transaction-local, auto-reset on commit/rollback) executed at transaction start, connecting as a **non-owner, non-superuser role** (owners bypass RLS), wrapped in an explicit transaction per request. Session-level `SET` with pooled connections leaks across tenants (stackoverflow.com/questions/80003232). SQLAlchemy's PostgreSQL docs corroborate the underlying hazard class: pooled connections carry session state (search_path, temp tables, statement handles) and need reset-on-return (`DISCARD`/`RESET`/`DEALLOCATE`/`UNLISTEN`, `.firecrawl/sqlalchemy/dialects/sqlalchemy-dialect-postgresql.json`).

**Change (Amendment A4):** keep query-injection as the DX layer; add DB-enforced RLS as the enforcement layer: session setup = `BEGIN; set_config('app.tenant_id', $1, true)`; require non-owner role config; add a new requirement for **reset-on-return** connection hygiene; keep the Provenance.UserInput→tenant_id guard (design ~1164–1169) as a third layer. Defense in depth the spec already claims as principle 4.

### F7. Arena `alloc[T]`/`UnsafePointer`/`fn`/`StringView` language is 0.26-era; Mojo 1.2.0 changed the vocabulary underneath the spec (HIGH, mechanical)

Per R1 (`docs/research/01-mojo-toolchain-verification.md`): current stable is **Mojo 1.2.0 (2026-10-22)**; `fn` is deprecated → `def` (since 1.0.0b1); ownership vocabulary is `(imm)`-default/`mut`/`var`/`out`/`deinit`/`ref` (`borrowed`/`inout` deprecated v0.25.1); `UnsafePointer` unified into `Pointer[type, MutUntrackedOrigin]` (1.0); **count-based `alloc(count)` is deprecated in 1.2.0** in favor of `alloc(Layout[T](count=…)) -> Allocation[T]` + `dealloc(allocation^)`; `StringSlice`→`StringSpan`, **fully immutable in 1.2.0**; `InlineArray`→`Array`; `size`→`length`. Requirements.md line 5 and line 1043 pin "Mojo 0.26+". The ArenaAllocator code (design ~1063–1104) uses `UnsafePointer[UInt8].alloc(self.block_size)` — deprecated API — and `StringView` (not a Mojo 1.x type at all). Concretely: the wire-view design becomes *simpler* under 1.2.0 (immutable `StringSpan` is exactly the right type for row-field views), and the arena must switch to `Layout`-based block allocation. Also: req 19's async integration must be re-evaluated — first-class async is roadmap Phase 2 "in progress", not stable; the ORM should bind to sweet's existing event loop (libuv FFI) and be prepared to port.

**Change (Amendments A7, A14):** mechanical vocabulary pass over requirements.md/design.md/tasks.md (the spec is the only place some of these APIs are "specified", so agents implementing tasks will write deprecated code); retarget compatibility NFP to Mojo 1.2.0+.

### F8. 2PC (Req 7) will fail by default on every stock PostgreSQL (MEDIUM)

`max_prepared_transactions` defaults to **0** (since PG 8.4) and the PostgreSQL docs recommend keeping it 0 unless 2PC is deliberately used; enabling it requires a server restart; orphaned prepared transactions hold locks and block VACUUM (postgresql.org/docs/current/sql-prepare-transaction.html; Cybertec "Prepared transactions and their dangers"). SQLAlchemy exposes explicit `TwoPhaseTransaction.prepare()` (corpus: connections doc) — prepare is a separate, deliberate step. The spec's Session treats 2PC as a Session-level facility without a feature-detection, opt-in, or recovery-monitoring story (req 7.5/7.7 gesture at logging/recovery but not at detection of a server that cannot prepare).

**Change (Amendment A6):** connect-time `SHOW max_prepared_transactions`; clear error if 0; 2PC opt-in at session-factory level; diagnostics endpoint listing `pg_prepared_xacts`; document the "in-doubt" resolution flow against real Postgres semantics.

### F9. N+1 requirements contradict each other and promise an impossible compile-time guarantee (MEDIUM)

Req 53.7 says the ORM shall "auto-upgrade to joinedload() after second access"; req 53.11 says optimization is "opt-in fix". These conflict, and auto-upgrading is semantically dangerous: joinedload fan-out duplicates parent rows and changes aggregate semantics (SQLAlchemy docs treat `joinedload` vs `selectinload` as a deliberate choice; corpus connections doc + PG dialect). Req 53.4 ("static analysis API that detects lazy relationship access within loops at compile-time") over-promises: Mojo comptime can validate fully-quantified query construction but cannot in general see loop bodies at call sites; even SQLAlchemy's `selectinload` docs frame N+1 avoidance as API-level strategy selection, not compiler proof.

Runtime detection, however, is easy to make allocation-free: per-request fixed-capacity open-addressed map (SQL-text-hash → count) in the request arena + a 32-entry ring buffer of recent query hashes (req 59.3 already specifies the ring buffer); warn at >10 same-hash queries (53.2). Bullet detects via runtime instrumentation (github.com/flyerhzm/bullet), Prosopite via `sql.active_record` notifications + call-stack analysis with "zero false positives" — the analogous sweet hook is the session's own execute path. GraphQL DataLoader supplies the batching half (per-request memoization + batch dispatch; per-request scoping is mandatory to avoid cross-user leakage — graphql-rust/juniper docs, Apollo pitfalls) and maps cleanly onto req 11's dedup + the identity map.

**Change (Amendment A9):** make auto-upgrade opt-in (align 53.7 with 53.11), demote 53.4 to "best-effort lint API", specify the zero-alloc detection structure, and reference DataLoader-style batched relationship loading as the *prevention* counterpart.

### F10. Pool sizing formula is misapplied; dynamic growth fights the evidence (MEDIUM)

Req 57.1's formula `(cpu_cores * 2) + disk_count` uses **app** CPU cores; HikariCP's wiki (github.com/brettwooldrique/HikariCP/wiki/About-Pool-Sizing) derives it from PostgreSQL benchmarking and applies it to the **database server's** cores, with the central message "the question is not how big but how small". Dynamic grow-on-wait (reqs 5.11, 57.8) contradicts this and PostgreSQL's per-connection cost (each connection is a server process; thousands of small connections are exactly what PgBouncer exists to prevent). The C10M ambitions in the intro should also be tempered: C10K *application* connections is fine, but the pool cap math (req 51.5 `Tn*(Cm-1)+1` — another formula variant, inconsistent with 57.1) needs a single, cited source of truth.

**Change (Amendment A10):** one sizing algorithm, parameterized by DB-server cores; hard max caps; growth bounded and hysteresis-damped; document PgBouncer/pooler interplay.

### F11. Missing requirements hunt — the spec omits what drivers get paged for (MEDIUM)

Present and adequate: streaming (30), COPY (23.3/56.4), LISTEN/NOTIFY (32.5), optimistic locking (25), soft delete (24), statement timeouts (54), TLS params (37.8–9). Missing or underspecified:

1. **Authentication**: PG wire = SCRAM-SHA-256 (SASL, channel binding) + `NegotiateProtocolVersion`; nothing in the spec. Implementing PG protocol *is* implementing SCRAM. (New requirement, Amendment A12.)
2. **Query cancellation plumbing**: PG `CancelRequest` requires a *separate* connection carrying the backend PID + cancel key from startup; req 54.3/54.6 mention `pg_cancel_backend` but the driver-level cancel path is unspecified.
3. **Reset-on-return connection hygiene** (F6 above): temp tables, session GUCs, LISTEN registrations, aborted transactions (`READYFORQUERY` idle check) — the SQLAlchemy PG-dialect DISCARD pattern. Without it, pooled connections leak tenant state and aborted-transaction errors surface on unrelated requests.
4. **Migration safety**: advisory-lock guard (concurrent deployers), drift detection (code schema vs live schema without applying — Prisma `migrate diff` precedent), dry-run mode, checksummed migration history (Alembic/golang-migrate precedent). Req 3 has none of these; live-diffing migrations (req 3.1) without drift detection is how schema surprises ship.
5. **Unknown-OID policy**: PG can return type OIDs the client never saw (custom enums, domains); pgx requires explicit type registration and errors otherwise. Spec needs: registry + "ignore unknown columns" behavior for `SELECT *` (new, Amendment A12).
6. **Read-your-writes on replicas** is a stub (26.4 force-primary): add LSN-based fencing (`pg_last_wal_replay_lsn` wait) as the modern pattern, sticky-window as the cheap default.
7. **Statement-timeout composition**: req 54 lacks idle-in-transaction timeout and the cheaper server-side composition (`SET LOCAL statement_timeout` per transaction vs client-side cancel timers); MySQL `max_execution_time` only covers SELECT (req 54.10 overstates it).
8. **Pool fairness**: MPMC queue fairness/starvation unspecified — req 51.9's queue-then-reject needs an explicit FIFO-or-documented-unfair policy and per-attempt deadline accounting.
9. **Pipelining semantics** (req 19.3): PG extended protocol supports out-of-order request streaming but errors must be handled per-statement (each statement gets its own completion/error before `Sync`); with an error mid-pipeline the rest of the batch is discarded unless savepoints or per-statement `Sync` are used — this interacts with req 15 and is unaddressed.

### F12. Traceability drift: tasks.md requirement references point at the wrong requirements (LOW cost, do it now)

tasks.md cites requirement numbers that don't match requirements.md — e.g., task 5.1 (MPMC queue) cites "Requirements 8.1, 8.2, 9.3, 9.4" (req 8 = multi-tenant RLS; req 9 = arena), and task 8.1 (binary parser) cites "Requirements 5.1, 5.2, 5.3" (req 5 = connection pool). The wave list was written against an older numbering. Any implementation agent following tasks.md will implement against the wrong acceptance criteria.

**Change (Amendment A13):** regenerate all task→requirement references; add the property-test tags ("Feature: mojo-orm, Property N") per design's Testing Strategy, which currently reference old numbers too (tasks 5.4–5.5 cite Properties 2–3 = parameterized-query-safety/stmt-cache in the current design).

---

## 2. Evidence tables

Legend: 📁 = local corpus file; 🌐 = web primary source. Implications are for sweet's spec specifically.

### Axis 1 — Zero-copy wire hydration vs safety

| System | Behavior | Evidence | Implication for sweet |
|---|---|---|---|
| libpq | `PQgetvalue` returns pointer into `PGresult`; valid until `PQclear`; copies are the caller's job | 🌐 postgresql.org/docs/current/libpq-exec.html | Lifetime must be documented per-result; sweet's views have no documented lifetime at all |
| pgx (Go) | Scratch buffer reuse between `Next()` calls; values invalid after `Close()`/next `Next()`; `CollectRows` copies | 🌐 pkg.go.dev/github.com/jackc/pgx/v5; github.com/jackc/pgx issue #1707 | Sweet needs the "copy out to keep" path as default for retained entities |
| sqlx (Rust) | `Decode<'r, DB>` ties `&str`/`&[u8]` to row buffer lifetime; owned types escape | 🌐 sqlx Decode trait docs; users.rust-lang.org threads | Language-enforced scoping is the gold standard; Mojo 1.2 can emulate with scoped-cursor API (no origins over raw pointers) |
| SQLAlchemy + psycopg/asyncpg | DBAPIs copy; asyncpg decodes binary on its own records | 📁 core/sqlalchemy-core-connections.json | Copy-by-default is compatible with high throughput; asyncpg hit 1M rows/s *in Python* while copying |
| PostgreSQL server | Binary protocol detoasts values before transmission; up to 1GB per field possible | 🌐 storage-toast.html; tigerdata.com large-objects | "Zero-copy view" of a big TEXT/BYTEA is really a buffer-pinning hazard; need size thresholds |

**Verdict:** Req 2.2's unconditional UnsafePointer views are unsafe; two-tier hydration (A1) keeps the performance claim honest. `StringSpan` immutability in Mojo 1.2.0 actually helps: views can be safely shared *within* a scope.

### Axis 2 — Prepared-statement caches

| System | Design | Evidence | Implication |
|---|---|---|---|
| pgx v5 | Automatic per-connection cache, 512 default; 5 `QueryExecMode`s incl. unnamed-statement fallback for poolers | 🌐 pgx wiki "Automatic Prepared Statement Caching"; issue #791 | Per-connection cache + explicit pooler mode beats spec's shared LRU |
| SQLAlchemy asyncpg dialect | Per-DBAPI-connection cache, 100 default, "10%+ improvement"; disable knob exists because of pgbouncer | 📁 dialects/sqlalchemy-dialect-postgresql.json | Cite the 10% figure as the realistic win from statement caching (not 15x) |
| PgBouncer | 1.21 (2023) supports protocol-level named prepared statements in transaction/statement mode; `max_prepared_statements` | 🌐 pganalyze.com; crunchydata.com; stateless.co | Spec must define behavior under poolers, not just direct connections |
| SQLAlchemy Core | Pool-wide compiled-SQL cache, dialect opt-in (`supports_statement_cache`), clearable | 📁 core/sqlalchemy-core-connections.json | The legitimate pool-wide cache is the *compiled SQL string* cache |
| HikariCP/JDBC | Statement cache deliberately deprecated/removed from pool (driver responsibility) | 🌐 HikariCP wiki/config docs | Don't manage statements in the pool; manage per connection |
| MySQL | Text vs binary per `COM_STMT_EXECUTE`; server prepared stmts are per-session | 🌐 MySQL docs (protocol) | Req 55.5 fine, but req 6.7 "preserve statements when connection released" only makes sense per-connection |

**Verdict:** Amend req 6 + 52 (A3): per-connection prepared cache + pool-wide compiled cache; DEALLOCATE on eviction; unique naming; pooler mode.

### Axis 3 — Session / identity map / Unit-of-Work lifetime vs arena-per-request

| System | Model | Evidence | Implication |
|---|---|---|---|
| SQLAlchemy | transient → pending → persistent → detached; weak-referenced identity map; `expire_on_commit`; `merge()` re-attaches detached | 🌐 docs.sqlalchemy.org orm/session_state_management.html; github discussion #7246 | Sweet's state machine omits *pending* and makes detached un-implementable under arenas (F2) |
| sweet design | Arena `reset()` on `IdentityMap.clear()`; entities are structs (values) | design.md ~799–890 | Detached entities cannot survive arena reset; property 24 needs reference semantics or explicit handles |
| Diesel | No identity map, no session; explicit composable queries | 🌐 diesel.rs docs / encore.dev sqlx-vs-diesel | The V1-lean alternative: drop transparent dirty tracking, keep Core+typed queries |
| sweet tasks | Session-per-request via `@db_session` (16.1) | tasks.md | Consistent with arenas; detached-escape hatch must be a deep copy or forbidden |

**Verdict:** Session-per-request + arena is coherent; detached entities and 2PC-style long transactions are the edge that needs explicit rules (A2, A6-ish): detached = copied out of arena (and provenance-stripped), or disallowed past response boundary in V1.

### Axis 4 — Query compilation

| System | Mechanism | Evidence | Implication |
|---|---|---|---|
| SQLAlchemy | Runtime AST → compiled SQL, cached pool-wide keyed by AST+dialect; per-dialect opt-in | 📁 core/sqlalchemy-core-connections.json ("SQL Compilation Caching") | Even Python keeps compilation ~µs-scale with caching; sweet's comptime can beat it |
| Diesel | Compile-time type-checked DSL (`Backend` as type parameter); prepared statements cached per connection at runtime | 🌐 encore.dev/articles/sqlx-vs-diesel; diesel docs | Diesel is the closest precedent to req 1's comptime checking — and it still uses runtime prepare |
| sqlx | Compile-time checked *literal SQL* via macros (query_str! validated against live schema at build time); runtime strings checked at runtime | 🌐 sqlx FAQ/docs | Two tiers: comptime templates for fixed queries; runtime AST for dynamic — spec should name both (req 1 conflates) |
| sweet design | `@parameter` struct QueryBuilder + `constrained[...]` | design.md ~227–282 | Sound for static queries; runtime `where_clauses` in the same struct (DynamicVector) shows the split is muddled |

**Verdict:** Keep req 1 but split "static comptime queries" (zero-allocation StaticString generation — genuinely achievable) from "dynamic runtime queries" (arena-allocated AST; still parameterized). Cache: comptime SQL needs no runtime cache; runtime AST output should use the pool-wide compiled cache.

### Axis 5 — Dialect abstraction & V1 protocol choice

| System | Structure | Evidence | Implication |
|---|---|---|---|
| SQLAlchemy | Dialect registry + DBAPI driver layering; URL `dialect+driver://`; third-party dialects must opt into caching | 📁 core/sqlalchemy-core-engines.json; connections doc | Layering: *dialect* (SQL gen, types) vs *transport* (wire). Sweet's req 31/37 conflates them |
| Diesel | `Backend`/`Connection` traits, backend as type param; cross-backend = explicit generics, not runtime polymorphism | 🌐 encore.dev; reddit r/rust comparisons | Matches Mojo: make Dialect a comptime trait, not a runtime registry (req 31.3 "compile-time registry" already says so — resolve the contradiction in 31.2) |
| sqlx `Any` driver | Deprecated/maintenance-burdened: papering over type mappings, placeholders, protocol behaviors | 🌐 sqlx FAQ; changelogs | Direct evidence that "three dialects, one interface, lowest-common-denominator" rots. Postgres-first is the right call |
| Prisma | Query engine + schema engine as separate Rust binaries *per platform+DB*; deployment pain (M1 "engine not found"); v7 abandoned Rust binaries for TS/WASM query compiler | 🌐 prisma-engines repo; prisma.io engines docs; v7 blog | Per-dialect binary/maintenance cost is real even for a well-funded team; supports PG-first |
| SQLite | Single stable C API; `sqlite3` is the only sane path for a Mojo client | 🌐 sqlite.org C API (implied; well-known) | Pragmatic FFI exception; no wire protocol to implement |
| libpq (FFI option) | Blocking fd-based async; would need its own thread to avoid blocking thread-per-core reactor | 🌐 libpq async docs | Native Mojo PG transport > libpq FFI for sweet's concurrency model |

**Verdict:** V1 = PostgreSQL extended protocol in pure Mojo + SQLite via C FFI; MySQL = V2 (behind dialect trait). Fix req 37's DBAPI list (A5). Dialect trait = compile-time (`@parameter if is_postgres()` code paths + trait impls), with the capabilities object (req 31.5) kept for runtime version gating.

### Axis 6 — N+1 detection

| System | Mechanism | Evidence | Implication |
|---|---|---|---|
| Bullet (Rails) | Runtime instrumentation of query stream + association accessors; N+1 & unused-eager-load alerts | 🌐 github.com/flyerhzm/bullet; AppSignal blog | Detection needs only the query stream + relationship-access events; runtime is enough |
| Prosopite | ActiveSupport `sql.active_record` notifications + call-stack analysis; claims zero false positives | 🌐 labs.factorialhr.com bullet-vs-prosopite | Stack/context capture at detection time, not per-query — matches sweet's budget-on-in-dev approach |
| GraphQL DataLoader | Batch + per-request memoization; instance MUST be per-request (cross-user leak otherwise) | 🌐 graphql-rust/juniper docs; apollo pitfalls (SO) | Sweet's req 11 dedup + identity map ≈ memoization; add explicit batch-load API for relationships |
| sweet req 53 | Threshold warnings + budget + static analysis + auto-upgrade | requirements.md | Keep thresholds (10), fix 53.7-vs-53.11 conflict, demote 53.4, specify zero-alloc structure |

**Verdict:** Detection = fixed-capacity hash-count map + ring buffer in request arena (zero-alloc, dev/staging default-on, prod off — req 13.4 already half-says this). Prevention = DataLoader-style batched relationship loading; auto-joinedload only opt-in (A9).

### Axis 7 — 2PC, savepoints, RLS

| Topic | Reality | Evidence | Implication |
|---|---|---|---|
| 2PC | `max_prepared_transactions` default 0; restart to enable; orphans hold locks, block VACUUM; docs say keep off unless deliberately used | 🌐 postgresql.org sql-prepare-transaction.html; Cybertec; HighGo; PgDog 2PC docs | Req 7 needs feature-detect + opt-in + orphan diagnostics (A6) |
| 2PC API shape | SQLAlchemy: explicit `TwoPhaseTransaction.prepare()` step | 📁 core/sqlalchemy-core-connections.json | Keep req 7.3's explicit prepare; add "no implicit prepare" |
| Savepoints | Standard; PG `SAVEPOINT`/`ROLLBACK TO`/`RELEASE`; nested via `begin_nested()` | 📁 connections doc (`begin_nested`, SAVEPOINT hits) | Req 15 fine; add interaction with pipelined errors (F11.9) |
| RLS | `set_config('app.tenant_id', $1, true)` per transaction; `SET LOCAL`; non-owner role; session SET leaks across pooled connections; `RESET ALL`/`DISCARD` on return | 🌐 encore.dev RLS guide; SO 80003232; devya.dev; rorixtech incident | Req 8 becomes defense layer 2 of 3 (A4); pool reset-on-return requirement (new) |

### Axis 8 — Performance target sanity

| Target (design ~20–28, NFPs) | Comparable evidence | Verdict |
|---|---|---|
| Query gen p99 < 1ms | SQLAlchemy compiles queries in ~tens of µs in Python; compiled-cache makes it cheaper (corpus) | **Trivially plausible** — restate as p99 < 50µs (estimate: string assembly is µs-scale in Mojo); the 1ms figure signals a missing measurement culture |
| Identity map lookup < 100µs | Hash lookup ~100ns–1µs (estimate, hardware-dependent) | **Plausible but loose**; tighten to < 1µs or justify (map is per-session, small) |
| Checkout < 500ns warm | HikariCP claims sub-µs `getConnection` (README); lock-free handoff ~50–100ns (estimate) | **Plausible only with validation off the fast path** (F5) — spec currently self-contradicts |
| Hydration 1M+ rows/sec | asyncpg hit "1M rows/s Postgres→Python" (2016, localhost, binary protocol, simple numeric rows); criticized for network/concurrency (psycopg #448) | **Plausible for numeric-heavy localhost** — but define row shape (e.g., 8 numeric columns) or the number is unfalsifiable. 1µs/row budget must cover arena alloc + identity-map insert |
| 100K+ queries/sec/core | Localhost TCP RTT ~30–60µs + server time → single connection ~10–20K qps (estimate); 100K qps/core requires deep pipelining × multiple connections on loopback | **Aspirational**; restate as "≥100K qps/core aggregate, pipelined, loopback" or drop. Remote DB: network-bound, unreachable |
| Binary 15x numeric parsing (req 55.7) | Design's own numbers (~lines 370–373): 10M scalar → 150M/s AVX2 = 15x for *SIMD vs scalar parse stage*; asyncpg-era "binary vs text" claims are workload-specific and contested (psycopg #448; psycopg3 closed much of the gap — varrazzo.com) | **Mislabelled**; amend to parse-stage SIMD speedup; end-to-end 15x is not supportable |
| C10K | App-level fine; pool must stay small (HikariCP sizing on DB-server cores) | **Plausible** as connection *requests*; not as pool size |

### Axis 9 — Missing requirements (summary; detail in F11)

Missing entirely: SCRAM auth; query-cancel plumbing (backend key); reset-on-return hygiene; migration advisory locks/drift detection/dry-run; unknown-OID policy; LSN-based read-your-writes; idle-in-transaction timeout; pool fairness policy; pipelined-error semantics. Underspecified: req 30 streaming (no cursor/pool interaction, no partial-read buffering), req 55.8 ("negotiate binary protocol" — PG has no negotiation; format is chosen per Bind/Describe), req 8.6/54 (see above).

---

## 3. Spec-refinement: merge-ready amendments

Each amendment is a self-contained block keyed to the spec's requirement/design numbering, written to paste into the spec with minimal rework.

### Amendment A1 — Hydration ownership model (Req 2.1–2.2, 2.8; design "Hydration Engine", "Wire Protocol Data")

> **2.x (new)** Wire-buffer ownership: THE wire buffer SHALL be owned by the connection and recycled only when the result cursor is closed. WHEN an entity is stored in the Identity_Map, all variable-size field values (TEXT, VARCHAR, JSONB, BYTEA) SHALL be copied into the Session arena; zero-copy StringSpan views SHALL be available only through a scoped row-cursor API whose values are invalid after the next fetch, cursor close, or arena reset. WHEN a single field exceeds a configurable threshold (default 1 MiB), THE Hydration_Engine SHALL copy it out-of-band to avoid pinning the wire buffer.
> **2.y (new)** The Hydration_Engine SHALL handle values larger than the current receive buffer (detoasted values are delivered in full by the server; partial socket reads) by accumulating before parse, and SHALL reject parse on buffer overrun with a BufferOverrunError (existing 2.8) including row/field index context.
> Design changes: replace `StringView` with immutable `StringSpan` (Mojo 1.2.0); mark `parse_row`'s zero-copy branch as scoped-cursor-only; document the copy-on-retain path as the identity-map default. Property 4/40 unchanged (round-trips); add Property 49: "For any retained entity, no field storage aliases the wire buffer."

### Amendment A2 — Identity map with value semantics (Req 4.7, 12.1–12.6, 18; design "Session", "Identity Map", "Dirty Tracker")

> **4.7a** THE Identity_Map SHALL own entity storage as arena-allocated mutable slots; entity access SHALL return a mediated handle; mutation SHALL occur through accessors that record field diffs (write barrier). WHEN a struct entity is returned by value, THE Session SHALL document that it is a snapshot and SHALL NOT participate in dirty tracking unless re-attached via `apply_changes()`.
> **12.x (new)** Dirty tracking SHALL be diff-at-write (record old value at first write per field per flush cycle), not diff-at-read (full scan against originals).
> Design changes: replace `ptr.load[T]()` return-by-copy in `IdentityMap.get`; delete `__setattr__` interception (tasks 9.2) in favor of explicit `entity.field = v` through generated setters or `session.modify(entity, .field, value)`; state machine gains **pending** (added, pre-flush) between transient and persistent.

### Amendment A3 — Statement cache split (Req 6.1–6.8, 52.1–52.11; design "Statement Cache")

> **6.x** THE Core_Layer SHALL maintain (a) a per-connection prepared-statement cache (LRU, default 512 entries, unique statement names) whose entries SHALL be DEALLOCATEd on eviction, connection error, or connection close; and (b) a pool-wide compiled-SQL cache keyed by query AST identity, dialect, and server-version class. THE per-connection cache SHALL be bypassable via an execution mode (unnamed-statement describe/exec) for compatibility with transaction-pooling proxies.
> **52.x** Prepared-statement cache capacity SHALL be documented as per-connection (memory ≈ capacity × pool size × per-statement cost; cite pgx 512/conn and asyncpg 100/conn defaults). Req 52.3's isolation-level key component SHALL be removed from the *prepared-statement* key (PG plans are independent of client isolation level) and retained only for the compiled-SQL cache where session state matters.
> Design changes: delete `invalidate_for_connection` scan-by-connection_id from the shared-cache sketch; per-connection map on each Connection struct.

### Amendment A4 — Defense-in-depth multi-tenancy (Req 8.1–8.6; design "Mass Assignment"/security)

> **8.x (new)** WHEN multi-tenant mode is enabled, THE Session SHALL open each transaction with `SELECT set_config('app.tenant_id', $1, true)` (transaction-local), SHALL require connections to authenticate as a non-owner role (RLS enforcement), and SHALL verify at connect time that RLS policies exist on tenant tables (warn if absent). THE connection pool SHALL reset session state on return (DISCARD ALL or targeted RESET/UNLISTEN/DEALLOCATE).
> Keep req 8.2–8.5 as the query-engine DX layer; keep provenance guard (UserInput→tenant_id) as layer 3. Property 17/18 unchanged.

### Amendment A5 — Transports replace DBAPI drivers (Req 37.4–37.6, 37.11–37.12; design "Dialect System")

> **37.4a** THE PostgreSQL transport SHALL be implemented natively in Mojo: Extended Query protocol, SCRAM-SHA-256 authentication, TLS, CancelRequest on a separate connection. **37.6a** THE SQLite transport SHALL bind libsqlite3 via C FFI (pragmatic exception to the no-FFI preference; embedded, stable ABI). **37.5a** MySQL support is deferred to V2; the Dialect trait SHALL be designed so MySQL's text/binary protocol fits without Core changes. Delete "psycopg3/asyncpg/mysqlclient/aiomysql/sqlite3/aiosqlite driver backends" — these are Python DBAPIs, not available to Mojo.
> Req 37.11 (server version detection) stays; implement as `SELECT version()` + parsing, plus PG startup-parameter reporting.

### Amendment A6 — 2PC operability (Req 7.1–7.7)

> **7.x (new)** THE Connection_Pool SHALL detect `max_prepared_transactions` at connect; WHEN it is 0, two-phase commit SHALL fail fast with an actionable error. Two-phase commit SHALL be opt-in per session factory. THE Session SHALL expose diagnostics for in-doubt transactions (`pg_prepared_xacts`) and SHALL document recovery via `COMMIT PREPARED`/`ROLLBACK PREPARED` with the logged identifiers (req 7.5).

### Amendment A7 — Mojo 1.2.0 vocabulary pass (global; per R1 report)

> All `fn` → `def`; `UnsafePointer` → `Pointer` (unified 1.0); arena block allocation via `alloc(Layout(...)) -> Allocation[T]` + `dealloc(allocation^)` (count-alloc deprecated 1.2.0); `StringView` → `StringSpan` (immutable); `InlineArray` → `Array`; `size` → `length`; argument conventions `(imm)/mut/var/out/ref` (no `borrowed`/`inout`); no `-> T^` (use `return x^`). Compatibility NFP (requirements.md line 1043) and line 5: "Mojo 1.2.0+". Req 19: annotate that first-class Mojo async is roadmap-in-progress; bind to sweet's event loop abstraction; plan a port.

### Amendment A8 — Checkout fast path & pool fairness (Req 5.8, 57.4, 57.7, 51.9)

> **57.4a** The sub-500ns checkout budget applies to the uncontended try-pop path only; liveness validation SHALL NOT execute on that path. Idle connections SHALL be validated by a background sweep (interval configurable) or after an idle threshold, and recycled by age (SQLAlchemy `pool_recycle` precedent). **57.7a** Replace "health checks on idle connections before reuse" with background-sweep validation; per-checkout `SELECT 1` is an opt-in strict mode. **51.9a** The wait queue SHALL document its fairness policy (FIFO recommended; MPMC ring buffers are not inherently fair) and per-waiter deadline accounting.

### Amendment A9 — N+1 resolution (Req 53.4, 53.7, 53.11)

> **53.7a** Auto-upgrade to joinedload SHALL be opt-in (aligning with 53.11); default behavior is warn-only, because joinedload changes result shape (row fan-out). **53.4a** Recast compile-time N+1 analysis as a best-effort lint API (comptime validation of fully-static query paths); not a compiler guarantee. **53.x (new)** Detection structure: fixed-capacity open-addressed map of query-text-hash → count per request (arena-allocated), thresholds per 53.9; zero allocation on the hot path when budgets are disabled (prod default).

### Amendment A10 — Pool sizing truth (Req 57.1, 5.11, 51.5)

> **57.1a** Auto-tune formula SHALL use the database server's core count (HikariCP wiki origin: `connections = (db_core_count * 2) + effective_spindle_count`) and SHALL default to a small pool with hard `max_pool_size`; growth (5.11) SHALL be bounded, hysteresis-damped, and never exceed the hard cap. Reconcile 51.5's `Tn*(Cm-1)+1` variant with 57.1 into one algorithm with one citation.

### Amendment A11 — Timeouts & cancellation composition (Req 54.2–54.8, 54.10)

> **54.x (new)** THE Session SHALL set server-side `SET LOCAL statement_timeout`, `lock_timeout`, and `idle_in_transaction_session_timeout` per transaction (PG), so enforcement holds even if the client dies; client-side cancellation (54.3) remains the fast path. **54.10a** Correct MySQL scope: `max_execution_time` applies to top-level SELECT only. **54.y (new)** Cancellation SHALL use the PG CancelRequest protocol on a separate connection using the backend PID + cancel key captured at startup; `pg_cancel_backend` fallback requires superuser/`pg_signal_backend` — document.

### Amendment A12 — New requirements (add to requirements.md)

> **Req 61 — Authentication**: SCRAM-SHA-256 (+SCRAM-SHA-256-PLUS channel binding over TLS), cleartext-over-TLS only, MD5 legacy fallback; MySQL caching_sha2_password for V2.
> **Req 62 — Reset-on-return**: connection state reset (transactions, temp tables, session GUCs, LISTEN, prepared-statement leak prevention) per SQLAlchemy PG-dialect DISCARD pattern.
> **Req 63 — Migration safety**: advisory lock around migration runs; drift detection command (code-schema vs live diff, no writes); `--dry-run` DDL print; checksummed migration history with tamper detection.
> **Req 64 — Unknown types**: type-OID registry; unknown OID columns in `SELECT *` ignored with warning; custom enum/domain registration API.
> **Req 65 — Read-your-writes**: sticky-primary window after write (default N seconds) + optional LSN fencing (`pg_last_wal_replay_lsn`) before replica reads.

### Amendment A13 — Regenerate traceability (tasks.md)

> Re-map every task's `_Requirements: x.y_` to the current numbering (task 5.x → reqs 5/6/52; task 8.x → reqs 2/10/55; etc.), and regenerate property-test tags to design's Properties 1–48. Add a CI check that grep-able requirement references resolve.

### Amendment A14 — Dialect pluggability wording (Req 31.2–31.3, 47.5)

> Resolve the registry contradiction: dialect selection is compile-time (trait impls + `@parameter if` on capabilities); "third-party dialects" extend via comptime trait conformance in their own package and explicit registration at engine build time (Mojo has no runtime dynamic loading). Req 47.5's "third-party dialects register custom compilation logic" follows the same mechanism.

---

## 4. Risk register

| # | Risk (spec decision) | Likelihood | Impact | Mitigation (→ amendment) |
|---|---|---|---|---|
| R1 | Zero-copy views alias freed/recycled wire buffers (UAF) | High (any retained entity) | Critical (memory corruption, wrong data) | Two-tier hydration; copy-on-retain; scoped cursor (A1) |
| R2 | Identity-map/dirty tracking broken by value semantics | High (guaranteed, first dirty-tracking test) | Critical (silent data loss: updates not persisted) | Handle-based identity map + write barrier (A2) |
| R3 | Shared prepared-statement cache fails cross-connection | High (first cache reuse on different conn) | High (runtime errors "prepared statement does not exist") | Per-connection cache + compiled-SQL cache (A3) |
| R4 | Python DBAPI driver reqs carried into implementation | Medium (agent-driven impl follows text) | High (architectural dead end / GIL land) | Transports rewrite (A5) |
| R5 | Checkout budget violated by per-checkout validation | High (design's own flow) | Medium (latency targets unreachable) | Background-sweep validation (A8) |
| R6 | Tenant leakage via pooled session state | Medium | Critical (security incident) | set_config-per-transaction + reset-on-return + non-owner role (A4, A12-62) |
| R7 | Deprecated 0.26 Mojo APIs specified → implementation writes deprecated/uncompilable code | High (already: fn/UnsafePointer/alloc everywhere) | Medium (migration tax at build time) | 1.2.0 vocabulary pass (A7) |
| R8 | 2PC fails on stock servers; in-doubt txns block VACUUM | Medium (only when used) | High (ops incident) | Feature-detect, opt-in, orphan diagnostics (A6) |
| R9 | Migration conflicts/drift on multi-operator teams | Medium | High (schema divergence) | Advisory locks + drift + dry-run (A12-63) |
| R10 | Targets unfalsifiable (no row shapes, no methodology) | High | Medium (no honest benchmarking) | Define row shapes, loopback vs remote, parse-stage vs end-to-end (§5 experiments) |
| R11 | Auto-joinedload changes query semantics silently | Medium | Medium (duplicated rows, wrong aggregates) | Warn-only default (A9) |
| R12 | Pipelined errors abort batch unexpectedly | Medium (only when pipelining used) | Medium (partial writes misreported) | Per-statement error handling + savepoint interaction (A11/F11.9) |
| R13 | Detached entities escape arena → UAF | Medium | High | Detach = deep copy-out or V1 prohibition (A2) |
| R14 | Pool grows unbounded under burst (formula misapplied) | Medium | Medium (DB overload, conn storms) | DB-server-core sizing + hard caps (A10) |

---

## 5. Open questions & experiments

1. **Hydration microbenchmark (before building the engine):** one Mojo prototype function that parses N=10^6 fixed-shape rows (8 numeric + 1 short text) from a synthetic wire buffer, three variants: (a) full copy, (b) zero-copy views + retained entities, (c) two-tier (A1). Measure rows/s and RSS. Acceptance: (c) within 1.5x of (b) and ≥1M rows/s on a laptop core (estimate; validates the target honestly). This also yields the "row shape" definition the spec lacks.
2. **Checkout latency:** measure lock-free MPMC try_pop + bookkeeping on the target thread-per-core loop; compare with a sharded idler list. Acceptance for the 500ns claim: p99 < 500ns uncontended, validation provably off-path.
3. **Identity-map semantics bake-off:** prototype handle-based map (A2) vs snapshot-with-explicit-`apply_changes`; pick by writing the spec's Properties 20/24/25 as tests against each; the variant that passes all three becomes the design.
4. **Statement-cache sizing:** replay a real workload log (or 200 distinct queries × 20 conns) and measure server-side statement count and memory against pgx's 512/conn default; verify DEALLOCATE-on-evict correctness under concurrent checkout.
5. **RLS enforcement test:** prove the three-layer story — app filter suppressed, RLS policy on, `set_config` transaction-local, non-owner role; attempt cross-tenant read via raw SQL; expected: blocked by RLS even though app layer bypassed (this is the property req 8 lacks).
6. **PgBouncer compatibility:** run the transport prototype against PgBouncer transaction mode with `max_prepared_statements` unset and set; define sweet's fallback mode by observation.
7. **SCRAM feasibility:** implement SCRAM-SHA-256 client side against stock PG 15+ before committing to the wire-native transport (F11.1) — it is the only hard crypto dependency in the pure-Mojo path; if Mojo's crypto primitives are immature, an FFI to libsodium is the fallback and changes the no-FFI calculus.
8. **Comptime query depth:** establish how deep the `@parameter` query builder can go before compile times blow up (Diesel users report slow builds at high nesting; sqlx macros too). Quantify: nested joins/where-or combinations vs compile seconds; this bounds req 1's ambitions.

---

## Appendix — Source index

**Local corpus (SQLAlchemy 2.0 docs, crawled 2026-05-31 — used as primary for SQLAlchemy claims):**
- 📁 `.firecrawl/sqlalchemy/core/sqlalchemy-core-connections.json` — SQL compilation caching (`Dialect.supports_statement_cache`, `Engine.clear_compiled_cache`); server-side cursors (`stream_results`, `yield_per`); `TwoPhaseTransaction.prepare()`; insertmanyvalues (RETURNING bulk INSERT, sentinel columns, page size, MySQL exception); `pool_pre_ping` exception context.
- 📁 `.firecrawl/sqlalchemy/core/sqlalchemy-core-engines.json` — `pool_size=5` / `max_overflow=10` defaults; `pool_pre_ping` ("tests connections for liveness upon each checkout"); `pool_recycle`; `pool_use_lifo` (LIFO + recycle/pre-ping pairing); URL `dialect+driver` layering.
- 📁 `.firecrawl/sqlalchemy/dialects/sqlalchemy-dialect-postgresql.json` — asyncpg per-connection prepared-statement cache (100 default, "10% or more" improvement, `prepared_statement_cache_size`); reset-on-return with `DISCARD`/`RESET`/`DEALLOCATE`/`UNLISTEN`; isolation/read-only/deferrable; JSONB/ARRAY support surface.
- 📁 `.firecrawl/sqlalchemy/dialects/sqlalchemy-dialect-mysql.json`, `-sqlite.json` — MySQL/SQLite feature surfaces cross-checked against reqs 33/34.

**Web primary sources (accessed 2026-11-28):**
- PostgreSQL: [PREPARE TRANSACTION / max_prepared_transactions](https://www.postgresql.org/docs/current/sql-prepare-transaction.html), [TOAST](https://www.postgresql.org/docs/current/storage-toast.html), [libpq exec](https://www.postgresql.org/docs/current/libpq-exec.html).
- pgx: [wiki: Automatic Prepared Statement Caching](https://github.com/jackc/pgx/wiki/Automatic-Prepared-Statement-Caching), [v5 docs](https://pkg.go.dev/github.com/jackc/pgx/v5), [issue #1707](https://github.com/jackc/pgx/issues/1707), [issue #791](https://github.com/jackc/pgx/issues/791).
- PgBouncer: [pganalyze](https://pganalyze.com/blog/5mins-postgres-pgbouncer-prepared-statements-transaction-mode), [Crunchy Data](https://www.crunchydata.com/blog/prepared-statements-in-transaction-mode-for-pgbouncer), [stateless.co](https://stateless.co/pgbouncer-prepared-statement-already-exists).
- sqlx: [Decode trait](https://hirofa.github.io/GreenCopperRuntime/sqlx_core/decode/trait.Decode.html), [FAQ](https://github.com/launchbadge/sqlx/blob/main/FAQ.md); forum threads on lifetime errors ([1](https://users.rust-lang.org/t/meaning-of-lifetime-errors-with-generic-sqlx-function/123859), [2](https://users.rust-lang.org/t/trying-to-be-generic-over-the-database/114672)).
- Diesel/ORM comparisons: [encore.dev sqlx-vs-diesel](https://encore.dev/articles/sqlx-vs-diesel).
- Prisma: [prisma-engines](https://github.com/prisma/prisma-engines), [engines internals](https://www.prisma.io/docs/orm/v6/more/internals/engines), [From Rust to TypeScript (v7)](https://www.prisma.io/blog/from-rust-to-typescript-a-new-chapter-for-prisma-orm), [discussion #22623](https://github.com/prisma/prisma/discussions/22623).
- HikariCP: [About Pool Sizing wiki](https://github.com/brettwooldridge/HikariCP/wiki/About-Pool-Sizing).
- asyncpg: [1M rows/s from Postgres to Python](https://www.geldata.com/blog/m-rows-s-from-postgres-to-python), [psycopg issue #448 (methodology critique)](https://github.com/psycopg/psycopg/issues/448), [Varrazzo optimization post](https://www.varrazzo.com/blog/2020/05/19/a-trip-into-optimisation).
- SQLAlchemy Session: [session_state_management](http://docs.sqlalchemy.org/en/latest/orm/session_state_management.html), [session_basics](http://docs.sqlalchemy.org/en/latest/orm/session_basics.html), [identity-map discussion #7246](https://github.com/sqlalchemy/sqlalchemy/discussions/7246).
- RLS: [Encore RLS guide](https://encore.dev/articles/postgres-row-level-security-multi-tenant), [RLS pooled-connection leak (SO)](https://stackoverflow.com/questions/80003232/postgres-row-level-security-leaks-across-tenants-when-using-a-pooled-connection), [Road to Enterprise pattern](https://theroadtoenterprise.com/blog/postgres-rls-multi-tenant-saas), [devya field notes](https://www.devya.dev/blogs/postgres-row-level-security-multi-tenant-nodejs-field-notes).
- N+1: [bullet](https://github.com/flyerhzm/bullet), [AppSignal on Bullet](https://blog.appsignal.com/2021/08/11/ruby-hidden-gems-bullet-and-how-it-integrates-with-appsignal.html), [Bullet vs Prosopite](https://labs.factorialhr.com/posts/bullet-or-prosopite-for-nplus1), [juniper DataLoader](https://graphql-rust.github.io/juniper/advanced/dataloader.html), [DataLoader per-request cache (SO)](https://stackoverflow.com/questions/60171725/dataloader-caches-across-context-creations-graphql-apolloserver), [graphql-ruby Dataloader](https://rmosolgo.github.io/ruby/graphql/2021/02/13/graphql-dataloader.html).
- Toolchain: 📁 `docs/research/01-mojo-toolchain-verification.md` (Mojo 1.2.0, ownership vocabulary, `alloc(Layout)`, `StringSpan` immutability, async roadmap status).
