# R10/Synthesis — Cross-Report Integration & Spec-Merge Proposal

**Research task:** R10 (final) of the sweet research series — integrate reports 00–09 + ratified owner decisions into one decision-ready package: consolidated spec-merge proposal, decision register, risk register, and updated implementation ordering.
**Date:** 2026-11-28.
**Status of inputs:** R1–R9 complete (docs/research/00–09). **R10-toolchain-migration-notes.md does NOT exist as of this writing** — the toolchain migration (ratified decision DR-01) is running under the M1 migration agent; report 10 is marked **IN PROGRESS** in this synthesis and must be appended/linked when it lands.
**Constraint honored:** no files under `.kiro/**`, `src/**`, or `sweet/.specify/**` were modified by this synthesis except the optional one-line ratification-status touch to the constitution described in §2/DR-24 (not applied here — see DR-24 note; the merge pass that applies approved items should make it).
**Evidence convention:** every proposal item cites `docs/research/<NN> §<section>` (report + section). Verified-on-disk facts are marked `[verified 2026-11-28]`.

---

## 1. Executive summary

**What the union research program (R1–R9) verified.** The toolchain facts are settled: Mojo 1.2.0 stable (2026-10-22) is current; the repo's pre-1.0 nightly pin was the root of the version conflict; the ratified pin `mojo = ">=1.2.0,<1.3.0"` on the stable `conda.modular.com/max` channel **is already applied on disk** [verified: `pixi.toml` channels + `mojo = ">=1.2.0,<1.3.0"`; `pyproject.toml` `mojo>=1.2.0`; `README.md` line 163 `**Mojo**: 1.2.0+`; `mojoproject.toml` remains a comment-only stub — R1 §1.3 item 4 still open]. R1's claim-by-claim audit of the Grok transcript: **6 confirmed, 1 partial, 0 refuted** (§Appendix A).

**What changed vs. the transcript and the old plans.** Four verdicts reshape the plan: (1) **Flare is a design study, not a foundation** (R7 Option C — ratified; its memory model is structurally opposed to sweet's arena law, R7 §2.2 F-A1..A4); (2) **the HTTP parser is llhttp behind a trait for V1**, native SIMD parser deferred behind gate G-PARSE (R4 F1/S2); (3) **HTTP/1.1 pipelining is opt-in, default-off** (R4 A2; R8b scopes the owner's "full pipelining" principle per-protocol, R8b §4); (4) **the memory law is now a single spec** (R2 §3: one block-list Arena, four tiers, INV-M1..M8), superseding the four scattered memory treatments and killing LSA and the "SMP Destructor" (R2 D7/D8).

**What the research added that didn't exist in any spec.** Four new package specs are drafted verbatim-ready: **sweet-memory** (R2 §3), **sweet-observability** (metrics M1–M10 + tracing T1–T9, R5 §3.2), **sweet-tasks** (two-tier durable queue, R6 §A.3), **sweet-scheduler** (per-core timing-wheel substrate + cron, R6 §B.3) — plus a **sweet-lifecycle** spec (R8a §3.1 + R6 §D.3) recommended as a fifth new package (§3.0, one structural decision for the owner). The ORM gained 14 merge-ready amendments (R3 A1–A14) plus R8a-derived additions (§3.2.2); the HTTP client gained 9 (R4 A1–A9) plus R8b's coalescing/pipelining machinery (A8b-1..4); the logger gained hardening invariants INV-L1..L6 and a 12-defect ledger (R5 §3.1.3, D1–D12); config gained C-A1..A6 (R6 §C.3) — with the layer-order question **resolved by verification as a re-statement, not an amendment** (§4).

**What the owner must still decide.** 24 decisions are packaged for item-by-item approval in §2: 4 already ratified (encode as settled policy), 17 need sign-off (each is a discrete approve/reject), 3+ are deferred-with-trigger (auto-revisit conditions, no action now). The single highest-leverage sign-off batch is the spec-merge package itself (§3): once approved, a later pass applies it to `.kiro/` mechanically. The spike plan (§5) gates the sweet-tasks/sweet-scheduler/DI spec freeze on three Mojo 1.2.0 metaprogramming probes (~3–4 days total).

**Residual unresolved tensions: two.** The accept-strategy default (SO_REUSEPORT per roadmap/R4 vs EPOLLEXCLUSIVE per Flare's measured fairness failure, R7 §4.3) and the task-intent payload placement (R6 §A.3 sketch vs R2's arena law, R2 §2.3) — both with recommended resolutions in §8; nothing else survived the cross-report check unresolved.

---

## 2. Decision register

Status key: **RATIFIED** = settled owner policy (encode as such; no further approval). **SIGN-OFF NEEDED** = presented for item-by-item approve/reject. **DEFERRED-WITH-TRIGGER** = explicit revisit condition; no action until the trigger fires.

| ID | Decision | Status | Evidence | Consequence if approved |
|---|---|---|---|---|
| DR-01 | Toolchain pin: stable channel, `mojo = ">=1.2.0,<1.3.0"`; pixi.toml single source of truth | **RATIFIED** (applied on disk [verified]; migration M1 in progress) | R1 §1.3; owner decision 1; R9 §6 item 1 | Report 10 (migration notes) lands; mojoproject.toml stub still to delete-or-populate (R1 §1.3.4) |
| DR-02 | Flare: Option C — do NOT adopt; design-study annex; re-evaluation trigger at V2 H2/H3/QUIC tier | **RATIFIED** | R7 §1, §4.3–4.4; owner decision 2 | Roadmap library table gains Flare "reference, not dependency" row; §4.3 annex is the port whitelist; re-eval trigger DR-26 |
| DR-03 | Gateway: no-go for V1; go-items = comptime OpenAPI/JSON-Schema from ONE metadata source + optional V2 reverse-proxy capability | **RATIFIED** | R8a §3.4; owner decision 3 | Req 16 wording gains single-metadata-source rule; V2 proxy capability noted (fail-fast path-collision precedent) |
| DR-24 | Constitution ratification-status line: flip "PENDING RATIFICATION" → ratified for pin migration + Flare verdict (minimal one-line/two-row edit, keep Sync Impact Report consistent) | **RATIFIED** (action authorized; to be executed by the merge pass, not this synthesis) | R9 §3, §6 items 1–2; `sweet/.specify/memory/constitution.md` Ratification Status table rows 1–2 | Constitution no longer forces "pending" labeling on these two items; TODO(PIN-MIGRATION)/TODO(FLARE-VERDICT) cleared |
| DR-25 | Report 10 status: IN PROGRESS (does not exist 2026-11-28); M1 migration agent to author | **RATIFIED** (recorded) | ls docs/research [verified]; owner decision 1 | §6 step 0 blocks spec-freeze items on migration completion evidence |
| DR-04 | V1 transport basis: vendored C (llhttp/yyjson/c-ares) + liburing/libuv; `trait HttpParser` seam; native parser is V2 behind gate G-PARSE | **SIGN-OFF NEEDED** | R4 F1/S1/S2; roadmap "What NOT to Build" ~L642–668 | Component 2 re-labeled V1=llhttp/V2=SIMD; G-PARSE criteria (§3.4.2) become normative |
| DR-05 | HTTP/1.1 client pipelining: opt-in, default-off, deferred behind basic client; trust flag; RFC 9112 guards; bounded-in-flight machinery per R8b | **SIGN-OFF NEEDED** | R4 A2/F2; R8b F-L1, A8b-2, §4 principle-2 carve-out | Req 2 of enhancement spec downgraded; tasks 3.3–3.7 move behind task 12 |
| DR-06 | h2 = borrow nghttp2 (V2); h3 = V3 behind G-QUIC spike; server push = no-op (RST_STREAM) | **SIGN-OFF NEEDED** | R4 F10/A3/S4 | Req 3.4 downgraded; nghttp2 added to roadmap V2 library table |
| DR-07 | Memory law as new spec: sweet-memory (one Arena, four tiers, INV-M1..M8; LSA + SMP-Destructor non-goals) | **SIGN-OFF NEEDED** | R2 §1.2, §3; §3.6 reconciliation ledger | New spec dir; Model 3/Req 7.6/Req 9.6 reworded to pointers + restated budgets |
| DR-08 | Config amendments C-A1..C-A6 (layer order, AOT struct, fail-fast, mprotect freeze, no hot-reload, @secret redaction) | **SIGN-OFF NEEDED** (layer order is verified re-statement — §4; remainder is new policy) | R6 §C.1–C.3 | Req 17 expanded in place; design gains "Component 17" |
| DR-09 | sweet-observability spec (M1–M10, T1–T9, INV-M/T sets, CardinalityGuard); Req 24 → pointer | **SIGN-OFF NEEDED** | R5 §3.2; R8a §3.6; R8b F-L6 subscriber-gated refinement | New spec dir; Req 24 becomes pointer (mirrors Req 24 pattern) |
| DR-10 | sweet-tasks spec: two-tier durability (in-proc ring at-most-once + PG-backed lease/ack queue); Broker trait; no result backend V1 | **SIGN-OFF NEEDED** — includes the **at-most-once caveat** (§3.1.3 item d) | R6 §A.1–A.4; R8b A8b-5/6 | New spec dir; Component 9 + Req 20.7 superseded by pointer |
| DR-11 | sweet-scheduler spec: per-core hashed timing wheel as shared substrate; comptime cron (0=Sunday); misfire enum; `max_instances=1` | **SIGN-OFF NEEDED** | R6 §B.1–B.4; Varghese-Lauck/Kafka evidence | New spec dir; Component 10 superseded by pointer; timer wheel feeds R4 timeouts/SSE too |
| DR-12 | sweet-lifecycle spec (3-level state machine, comptime waves, dependents-first shutdown, 3-budget drain, admin UDS health) — **recommended as a 5th new package**; Req 23 becomes pointer | **SIGN-OFF NEEDED** (structural choice: 5th package vs fold into Req 23) | R8a §3.1, §3.7; R6 §D.3 | New spec dir OR Req 23 expansion in place; either way the R8a §3.1 skeleton is the base text |
| DR-13 | Middleware/plugins split (Req 5 + Req 14): middleware = request pipeline only (no lifecycle); plugins = build-phase composition units; capability = service-shaped plugin; no Fastify runtime encapsulation | **SIGN-OFF NEEDED** (ratified-candidate per tasking) | R8a §3.2; todo item 5 | Req 5/14 restructured; plugin request-path behavior fully describable by its registered middleware (compile-time auditable) |
| DR-14 | DI rework (Req 15 + Component 8): comptime-only on request path; `@inject` = codegen w/ compile error on missing port; boot registry drained at `started`; cycles = compile error | **SIGN-OFF NEEDED** | R6 §E.1–E.3 (DI-A1..A5); R8a §3.3 | Req 15.3 "where possible" → "always"; Component 8 replaced |
| DR-15 | mojo-orm amendment set A1–A14 (hydration ownership, identity-map write barrier, statement-cache split, RLS defense-in-depth, transports-not-DBAPI, 2PC operability, 1.2.0 vocabulary pass, checkout fast path, N+1 fixes, pool sizing truth, timeouts/cancel, new Reqs 61–65, traceability regen, dialect pluggability) | **SIGN-OFF NEEDED** (largest single batch; approve as a set or per-amendment) | R3 §3 (A1–A14), §1 F1–F12 | mojo-orm requirements/design/tasks edited per §3.2.1 map |
| DR-16 | mojo-orm R8a additions: single-round-trip upsert (A15), operator enum (A16), keyset pagination default (A17), pool config knobs + write-barrier event sink (A18) | **SIGN-OFF NEEDED** | R8a §3.5 | Extends DR-15 |
| DR-17 | HTTP client amendments A1–A9 (origin-keyed pools, timeout ladder, Happy Eyeballs, retry budget + full jitter, completion-slot sync API) + R8b A8b-1..3 | **SIGN-OFF NEEDED** | R4 §3.1; R8b §3.1 | enhancement requirements amended per §3.2.2 map |
| DR-18 | Logger amendments: Req 10/11/13/15 rewrites, new Req 27 (sink transport) + Req 28 (self-observability), INV-L1..L6, Component 11 wire-slot model | **SIGN-OFF NEEDED** | R5 §3.1 | Enhancement reqs + master Component 11 edited per §3.2.2 map |
| DR-19 | Logger defect-fix sequencing: M1 preserves behavior; D4/D5 first (data loss + fd leak), then slot-model D1–D3/D9–D12; **no defect fixes inside the migration window** | **SIGN-OFF NEEDED** (ordering policy, item e) | R5 §3.1.3 ledger + §1 F2; R9 §7.2 | tasks.md of enhancement spec gains sequenced fix phase |
| DR-20 | Spike gate: SP-1/SP-2/SP-3 (§5) must pass before sweet-tasks/sweet-scheduler/Req-15 spec freeze; every draft keeps its zero-metaprogramming fallback | **SIGN-OFF NEEDED** (item b) | R6 X3; §5 below | Freeze gate added to §6 ordering |
| DR-21 | sweet-validator cross-links (Req 30/31/32/33 ↔ ORM field metadata, route metadata, @config struct) | **SIGN-OFF NEEDED** (minor) | R8a T8, §3.5.5; R6 C-A2 | One-source-of-truth metadata rule wired into validator spec |
| DR-22 | Observability/profile surface in dev mode (pprof output, exact allocation counter as CI gate, subscriber-gated heavy tracing) | **SIGN-OFF NEEDED** | R8b A8b-8/A8b-9, F-L6; R7 harness | Appends to sweet-observability design + roadmap benchmark rules |
| DR-23 | Benchmark methodology as normative gates (per-op timing w/ delivery semantics, ≥10^5 ops or calibrated-peak wrk2, 3% stdev publication gate, provenance dirs, no cross-machine ratios, no hello-world decisions) | **SIGN-OFF NEEDED** | R8b §3.4 A8b-8; R7 §2.4; R3 Axis 8 (unfalsifiable-target fix) | Roadmap Target-Performance sections restated w/ methods; mojo-orm perf NFPs get row shapes + loopback/remote split |
| DR-26 | DEFERRED — Flare re-evaluation at V2 H2/H3/QUIC planning gate: re-run R7 §3 matrix if ≥3 of 4 trigger conditions hold (Flare 1.0 w/ ≤1 breaking-release window; allocator hooks/view-based requests; 2nd maintainer; sweet's tier scheduled + make/adopt estimate favors adoption) | **DEFERRED-WITH-TRIGGER** | R7 §4.4 | Re-score, don't re-research |
| DR-27 | DEFERRED — Native SIMD parser V2: ships only after gate G-PARSE (differential fuzz ≥10M inputs vs llhttp, smuggling properties P-S1..S4, ≥10% p50 end-to-end win, zero fuzz crashes); llhttp stays as fallback impl behind the trait | **DEFERRED-WITH-TRIGGER** | R4 S2.2, R-T1 | V2 milestone item |
| DR-28 | DEFERRED — V2/V3 tier items: nghttp2 h2 (V2, behind G-H2 for native), h3/QUIC V3 behind G-QUIC, NUMA binding (V2, after INV-M3 proven), OTLP export (V2), MySQL dialect (V2), Redis/NATS broker adapters (V2 — promoted to V1 only if R6 E2 PG-throughput gate fails), DB JobStore + multi-node lease (V2), result backend (V2), LSA (non-goal; revisit only if a cache component's working set >25% of reservation), Temporal durable execution (V3+ study), reverse-proxy capability (V2) | **DEFERRED-WITH-TRIGGER** | R2 D7/§3.5; R3 A5; R4 S4/E5; R5 T7.2; R6 §A.4/§B.4/E2, §A.1.1; R8a §3.4; R8b §3.3 | Roadmap V2/V3 tables carry these with trigger conditions |
| DR-29 | DEFERRED — io_uring SQPOLL default-off (opt-in config); DEFER_TASKRUN default when available; accept-strategy A/B before V1.3 freeze (§8 T-1) | **DEFERRED-WITH-TRIGGER** | R4 S1.4, F8; R7 §2.1 #8, §6 open question | Reactor config defaults fixed at V1.3 |

Counts: **RATIFIED 5** (DR-01, 02, 03, 24, 25) · **SIGN-OFF NEEDED 19** (DR-04..23) · **DEFERRED-WITH-TRIGGER 4** (DR-26..29, which bundle ~15 sub-items).

---

## 3. Spec-merge proposal

Everything below is **PROPOSAL form**: merge-ready content exists verbatim in the cited report sections; the applying pass copies/amends mechanically. Per item: exact file, exact section, one-line change, evidence link.

### 3.0 NEW spec packages

| # | Target | Source (verbatim-ready) | Content summary |
|---|---|---|---|
| N1 | `.kiro/specs/sweet-memory/requirements.md` + `design.md` | R2 §3.1 (Requirements 1–7, EARS form), §3.2 (API surface + ownership table), §3.3 (INV-M1..M8), §3.4 (P-M1..M8), §3.5 (per-component guidance) | One block-list Arena primitive at connection/request tiers; per-core Block/Slot pools; ownership law (allocation core == free core); io_uring buffer lifetimes; view discipline; budget/backpressure formula; LSA non-goal w/ trigger |
| N2 | `.kiro/specs/sweet-observability/requirements.md` + `design.md` | R5 §3.2 (M1–M10, T1–T9, Component M + T, invariants INV-M1..M4/INV-T1..T5, P-M1..M3/P-T1..T5, non-goals); plus three refinements below | Per-core metric cells merged at scrape; CardinalityGuard; admin `/metrics`; W3C traceparent zero-alloc parsing; head sampling; span rings; NDJSON V1 export |
| N3 | `.kiro/specs/sweet-tasks/requirements.md` + `design.md` | R6 §A.3 (TaskHeader/TaskIntent envelope, Broker trait, 10 requirements), §A.4 (V1 slice); R8b A8b-5 (produce path), A8b-6 (journal & recovery), A8b-7.2 (parser discipline) | Two-tier durability; transactional enqueue; lease/ack; retries w/ full jitter; dead set; cooperative deadlines; `sweet worker` drain mode. **At-most-once caveat on the intent ring is normative (see item d)** |
| N4 | `.kiro/specs/sweet-scheduler/requirements.md` + `design.md` | R6 §B.3 (TimerWheel, CronExpr, Job structs; 10 requirements), §B.4 (V1 slice) | Per-core hashed timing wheel (tick 1 ms, 2048 buckets, overflow wheels); comptime cron (Vixie numbering); UTC default + DST policy; misfire enum; MemoryJobStore V1 |
| N5 (recommended) | `.kiro/specs/sweet-lifecycle/requirements.md` + `design.md` | R8a §3.1 (states, waves, shutdown ordering, budgets, restart semantics, property list) + R6 §D.3 (integration: boot order steps 1–7, shutdown steps 1–8, health endpoints, supervision, timeouts) | Three-level state machine; comptime dependency waves; dependents-first shutdown; `graceful_shutdown {drain, services, flush}`; admin UDS `/healthz /readyz /status /metrics`. **Owner choice:** if exactly 4 new packages are preferred, fold this into Req 23 (see §8 T-3); both R8a and R6 drafted for a separate spec, so the 5th package is the evidence-aligned default |

**sweet-observability refinements to paste with N2** (do not merge N2 without them):
1. R8a §3.6.1–.5: sampler-name enum (OTEL names) with fail-loud on unknown; noise filters (OPTIONS/HEAD excluded by default); instance/core identity at scrape-merge keys, never hot-path labels; label-schema changes = restart not runtime relabel; no client spans for loopback/admin calls.
2. R8b F-L6 / §4 principle 6: heavy tracing tiers are subscriber-gated (zero cost when nobody consumes); R5 span rings remain the always-on tier.
3. R8b A8b-9: dev-mode profiling surface (pprof-protobuf output, exact allocation counter as CI gate, SIGUSR2 toggle) — append to design.md as a "Profiling" component.

### 3.1 AMENDMENTS — `.kiro/specs/mojo-orm/` (requirements.md 60 reqs; design.md 2,315 lines/48 properties; tasks.md)

*All amendment texts are verbatim-ready in R3 §3; R8a additions in R8a §3.5.*

**3.1.1 R3 amendments A1–A14 (evidence: R3 §3, keyed to req numbers):**

| ID | File | Section | One-line change |
|---|---|---|---|
| A1 | requirements.md | Req 2 (Zero-Copy Binary Row Hydration): add 2.x/2.y | Two-tier hydration: variable-size values copied into Session arena on identity-map retain; zero-copy views only via scoped cursor; >1 MiB fields copied out-of-band; wire buffer owned by connection |
| A1 | design.md | "Hydration Engine" (~305–345) + "Wire Protocol Data" | `StringView` → immutable `StringSpan`; scoped-cursor-only zero-copy branch; copy-on-retain default; add Property 49 (no retained-entity field aliases wire buffer) |
| A2 | requirements.md | Req 4.7, 12.1–12.6, 18 | Identity map owns arena-allocated mutable slots; mediated handles + write-barrier mutation; snapshots documented as non-tracked; diff-at-write dirty tracking |
| A2 | design.md | "Session"/"Identity Map"/"Dirty Tracker" (~799–890) | Delete `ptr.load[T]()` return-by-copy; delete `__setattr__` interception; state machine gains **pending**; R8a A18: write barrier gains optional event-sink slot (single interception point for dirty-tracking + future change events) |
| A2 | tasks.md | task 9.2 | Remove `__setattr__` interception task (replaced by generated setters / `session.modify`) |
| A3 | requirements.md | Req 6 + 52 | Per-connection prepared-statement cache (LRU, default 512, unique names `st_<conn>_<n>`, DEALLOCATE on evict) + pool-wide compiled-SQL cache (AST+dialect+version-class); unnamed-statement bypass mode for poolers; drop isolation-level from prepared key |
| A3 | design.md | "Statement Cache" (~530–565) | Delete shared-LRU + `invalidate_for_connection` scan; per-connection map on Connection struct |
| A4 | requirements.md | Req 8 (Multi-Tenant RLS) | Add DB-enforced layer: `set_config('app.tenant_id', $1, true)` per transaction, non-owner role, RLS-policy verification, reset-on-return; keep query-injection as DX layer; provenance guard as layer 3 |
| A5 | requirements.md | Req 37.4–37.6, 37.11–37.12 | Replace Python DBAPI driver list with transports: native Mojo PG extended protocol + SCRAM-SHA-256 + TLS + CancelRequest; SQLite via libsqlite3 FFI; MySQL deferred V2 |
| A6 | requirements.md | Req 7 (2PC) | Connect-time `SHOW max_prepared_transactions` detection, fail-fast if 0; opt-in per session factory; `pg_prepared_xacts` diagnostics + recovery docs |
| A7 | requirements.md + design.md + tasks.md | global; requirements.md line 5 + line 1043 (NFP) | Mojo 1.2.0 vocabulary pass (`fn`→`def`, `UnsafePointer`→`Pointer`, `alloc(Layout)`, `StringSpan`, `Array`, `length`, `(imm)/mut/var/out/ref`); NFP → "Mojo 1.2.0+"; Req 19 annotated async-roadmap-in-progress, bind to sweet event-loop abstraction |
| A8 | requirements.md | Req 5.8, 57.4, 57.7, 51.9 | Sub-500ns budget = uncontended try-pop only; background-sweep validation replaces per-checkout health check; wait-queue fairness policy documented (FIFO) + deadline accounting |
| A9 | requirements.md | Req 53.4, 53.7, 53.11 + new 53.x | Auto-joinedload opt-in (align 53.7 w/ 53.11); 53.4 demoted to best-effort lint; zero-alloc detection structure (fixed hash-count map + ring in request arena) |
| A10 | requirements.md | Req 57.1, 5.11, 51.5 | One sizing algorithm on DB-server cores (HikariCP); hard max caps; bounded hysteresis growth; reconcile the two formula variants |
| A11 | requirements.md | Req 54.2–54.8, 54.10 + new | Server-side `SET LOCAL` timeout composition (incl. idle-in-transaction); MySQL `max_execution_time` scope corrected; CancelRequest on separate connection w/ backend PID + cancel key; pipelined-error semantics per-statement (R8b A8b-4.2 pointer) |
| A12 | requirements.md | new Reqs 61–65 (after Req 60) | 61 SCRAM authentication; 62 reset-on-return hygiene; 63 migration safety (advisory lock, drift detection, dry-run, checksummed history); 64 unknown-OID policy; 65 read-your-writes (sticky window + LSN fencing) |
| A13 | tasks.md | all `_Requirements: x.y_` refs + property-test tags | Regenerate task→requirement traceability (task 5.x → reqs 5/6/52; task 8.x → reqs 2/10/55; etc.); add CI grep check that references resolve |
| A14 | requirements.md | Req 31.2–31.3, 47.5 | Dialect selection is compile-time (trait impls + `@parameter if`); third-party dialects via comptime trait conformance + engine-build registration |
| A7+R2 | design.md | ArenaAllocator (~1059–1124) | Adopt sweet-memory Arena (Layout-based blocks, Result errors, cleanup handlers); Req 9 (Arena Memory Allocator) cross-links N1 |

**3.1.2 R8a-derived additions (evidence: R8a §3.5):**

| ID | File | Section | One-line change |
|---|---|---|---|
| A15 | requirements.md | new Req 66 (or acceptance criteria under Req 4) | `Session.upsert` SHALL be single-round-trip (`INSERT … ON CONFLICT (pk) DO UPDATE … RETURNING`); two-query save() pattern forbidden |
| A16 | requirements.md | Req 27 (Expression Language) | Closed operator enum w/ comptime validation (sql-mapper whereMap set); array/non-array operator distinction as compile-time field-type check; dialect capability flags consulted at comptime |
| A17 | requirements.md | Req 30 (Streaming) + Query.list API | Keyset pagination `(sort_keys, pk)` composite cursors as default list API; offset pagination behind explicit opt-in |
| A18 | requirements.md | Req 5/57 config surface | Copy proven knobs: poolSize default 10, idle/queue/acquire timeouts, autoTimestamp mapping, limit caps {default 10, max 100}, table include/ignore w/ did-you-mean warnings |
| — | requirements.md | NFP section | Performance targets restated with falsifiable shapes: p99 < 50µs query gen; identity-map < 1µs; hydration 1M rows/s w/ defined row shape (8 numeric + 1 short text); "≥100K qps/core aggregate, pipelined, loopback" (R3 Axis 8; R8b §2.4 band 1.5–2.4× pipelining cited); 15x → parse-stage SIMD speedup only (Req 55.7) |
| — | design.md | Infrastructure Layer (AtomicInt counters, Histogram) | Counters/gauges migrate to R5 per-core metric cells (N2) — mojo-orm stops owning its own exposition |

### 3.2 AMENDMENTS — `.kiro/specs/http-client-and-logger-enhancement/` (requirements.md R1–R26; design.md; tasks.md)

**3.2.1 R4 client amendments (evidence: R4 §3.1, verbatim-ready):**

| ID | File | Section | One-line change |
|---|---|---|---|
| A1 | requirements.md | Req 1 (Connection Pooling) 1.1–1.3 | Pool key = origin (scheme, host, port, proxy); global `max_connections` ceiling; scheme/protocol recorded on Connection |
| A2 | requirements.md | Req 2 (Pipelining) 2.1–2.5 | Opt-in default-off; trust attestation; RFC 9112 §9.3.2 guards (no pipeline after non-idempotent / after reconnect); tasks 3.3–3.7 move behind task 12 |
| A3 | requirements.md | Req 3 (HTTP/2) 3.1–3.5 | ALPN-lazy h2 kept; PUSH_PROMISE → RST_STREAM + counter; ≥4 MB stream/connection windows; nghttp2 borrow for V1 of h2 (native behind G-H2); GOAWAY retries non-started streams |
| A4 | requirements.md | Req 5 (Timeouts) 5.1–5.4 | Full ladder (connect/TLS/response-header/DNS/stall/pool-acquire/total); total covers redirects + body read (Go semantics); single absolute deadline propagated |
| A5 | requirements.md | Req 6 (DNS) 6.1–6.5 | Happy Eyeballs RFC 8305 constants; negative TTL cap 5 min; stale-while-revalidate; c-ares V1 backend w/ documented nsswitch limitation; Component 12 superseded (see §3.3 S3) |
| A6 | requirements.md | Req 7 (Retry) 7.1–7.5 | Full jitter (deterministic `attempt % (jitter+1)` in `retry.mojo` is a bug); 20% retry budget/origin w/ floor 3; retry-on-connection-failure-before-response-bytes; Idempotency-Key opt-in; retries count against budget |
| A7 | requirements.md | Req 8 (Interceptors) 8.1 | Request-scoped context for tracing fields without mutating Request body |
| A8 | requirements.md | Req 9 (Sync+Async) 9.1–9.4 | Completion-slot parking (futex/condvar), never block a reactor core; `block_in_place`-style shim forbidden; shared per-core-sharded pool |
| A9 | requirements.md | Req 16 (Benchmarks) | Add reqwest/Go reference targets, parser microbench, per-request 0-alloc assertion |
| A8b-1..3 | requirements.md + design.md | Req 1/2 + client design | Write coalescing w/ configurable flush point ('immediate'/'loop_tick') + writes/flushes ratio metric; bounded-in-flight pipelining machinery (max_inflight default 5, desync ⇒ destroy); least-outstanding pool dispatch + dial-join (R8b §3.1) |
| — | tasks.md | task sequence | Sequencing per §6 (DR-05/DR-19): basic client → defect fixes → pipelining machinery |

**3.2.2 R5 logger amendments (evidence: R5 §3.1, verbatim-ready):**

| ID | File | Section | One-line change |
|---|---|---|---|
| L-1 | requirements.md | Req 10 (amend) | NDJSON bytes directly into fixed wire slots; no Dict/LogEntry/String on hot path; 0-alloc assertion; six levels incl. TRACE; purity contract for stripped args |
| L-2 | requirements.md | Req 11 (amend) | Fixed-slot SPSC ring per producer core; dedicated Flusher (io_uring batched writes multi-core, Phase-3 flush single-core); drop mode default + counters; shutdown drain w/ deadline + WorkerGuard-style guard |
| L-3 | requirements.md | Req 13 (amend) | Callsite-table matching; `preserve_suffix` honored (D7 fix); in-place slot-byte masking |
| L-4 | requirements.md | Req 15 (amend) | Deterministic sampler on callsite-id hash (not message length); random sampler on per-core CSPRNG (not level arithmetic) |
| L-5 | requirements.md | new Req 27 | Sink transport correctness: persistent append fd (no re-read+rewrite — D4); persistent UDP socket (D5); rename+reopen rotation, never truncate (D6); test-only accounting sink not retained in prod (D10) |
| L-6 | requirements.md | new Req 28 | Logger self-observability: dropped_total/queue_depth/sink_error_total/dropped_oversized/flush_lag_ms; trace_id+span_id auto-attach (T8) |
| L-7 | design.md (master, §3.3) | Component 11 | Replace `LogRecord`/`Logger.log` with wire-slot + CallsiteTable model (R5 §3.1.1 §11.1–11.6: INV-L1..L6, coarse cached timestamps, `(core_id, seq)` ordering, two-tier stripping, sink policies, callsite source location) |

### 3.3 AMENDMENTS — `.kiro/specs/sweet-api-framework/` (requirements.md Req 1–25; design.md Components 1–16 + Models 1–4; implementation-roadmap.md)

**3.3.1 R4 server-side amendments (evidence: R4 §3.2, verbatim-ready):**

| ID | File | Section | One-line change |
|---|---|---|---|
| S1 | design.md | Component 1 (Network Reactor, L80–121) | Feature-probe at startup (multishot accept 5.19+, multishot recv 6.0+, provided buffer rings 5.19+, SUBMIT_ALL 5.18+, COOP/DEFER_TASKRUN); multishot + provided rings as default read path; **INV-R1** (SQE buffer lifetime; never request arena); SQPOLL opt-in off; reuseport V1.3 + optional SO_INCOMING_CPU/eBPF flags (accept-strategy A/B per §8 T-1); Mojo 1.2.0 vocabulary (`StringRef`→`StringSpan`, mutation via `Span[UInt8]`) |
| S2 | design.md | Component 2 (HTTP Parser, L122–179 + L1490–1643) | V1 = `LlhttpParser` behind `trait HttpParser` (roadmap normative); SIMD section re-labeled V2 behind **G-PARSE**; parser contract additions (chunked incremental, Content-Length, trailers, obs-fold reject, header limits, strict grammar, case-insensitive names, RFC 9112 §11.2 smuggling defenses); new properties P-S1..P-S4; FFI-crossing budget ≤5/req |
| S3 | design.md | Component 12 (HTTP Client, L673–743) | DnsResolver superseded by client-spec resolver (c-ares + TTL/LRU/negative/SWR + multi-address); ConnectionPool gains origin key; sync API upgraded to completion-slot mechanism |
| S4 | implementation-roadmap.md | library tables (~L616–650) + "What NOT to Build" (~L642–656) | Add **nghttp2 (MIT)** to V2 table; add zstd/lz4 vendored candidates (R8b A8b-5.5); add Flare row: "design-study reference only — NOT a dependency (R7 §1, DR-02)"; "use llhttp" stays normative for V1 with trait-seam V2 note |
| S5 | requirements.md | Req 23 (Deployment), criterion 23.6 | Replace one-line drain with three-phase drain (listeners → drain w/ `Connection: close`/GOAWAY + deadline → force-abort + WS/SSE notification) + Flusher-wait before exit; pointer to sweet-lifecycle (DR-12) |

**3.3.2 R6 amendments (evidence: R6 §C.3, §E.3; verbatim-ready):**

| ID | File | Section | One-line change |
|---|---|---|---|
| C-A1..A6 | requirements.md | Req 17 (Configuration Management) | Expand in place: verified layer order `defaults < .env < OS env < CLI` merged once at boot (§4 of this synthesis); `@config` struct + SIMD .env parse + prefix-matched env; fail-fast `exit(1)` pre-socket w/ ROP diagnostics; mprotect(PROT_READ) frozen page; no hot-reload (drain-and-restart via lifecycle; normative no-hot-reload list); `@secret` redaction at config+logger+admin boundaries; validation knobs extended |
| C-7 | design.md | new "Component 17: Layered Config Engine" (append after Component 16) | AOT struct + cascade + freeze design per R6 §C.3 draft |
| DI-A1..A5 | requirements.md | Req 15 (Dependency Injection) | Rewrite acceptance criteria per R6 §E.3 (9 criteria): per-core frozen `RuntimeContext`; init-phase factories; compile error on missing port/cycle; boot registry drained+asserted at `started`; request-scoped = arena, no container; test `Env` builder; admin graph dump |
| DI-8 | design.md | Component 8 (Dependency Injection, L431–473) | Replace runtime `DIContainer`/`Dict[String,Any]`/`resolve[T](name)` with comptime `RuntimeContext` + `@inject` codegen design (R6 §E.3 sketch); string-keyed resolution confined to drained boot registry |
| MP-1 | requirements.md | Req 5 (Middleware Pipeline) + Req 14 (Plugin System) | Split per R8a §3.2: middleware = ordered comptime request pipeline `fn(*mut RequestContext) -> Result[void, Response]`, no lifecycle, no registration side effects; plugins = build-phase composition units (routes via comptime registration, middleware slot registration, service provision via DI, `depends_on`, init/start/stop); plugin request-path behavior fully described by registered middleware (compile-time auditable); global error mapper + comptime-scoped per-plugin error mapper (Fastify root-inheritance behavior without runtime encapsulation) |
| MP-2 | design.md | Component 6 (Middleware System, L334–382) + Component 7 (Plugin System, L383–430) | Conform to MP-1; no Fastify-style runtime encapsulation contexts; capability = service-shaped plugin (R8a §3.7 contract: init/start/stop + comptime depends_on + metadata; no `inject`, no subprocess build) |
| TQ-1 | requirements.md | Req 10 (Background Task) + Req 20.7 | Req 10 becomes pointer to sweet-tasks (N3); Req 20.7 (retry w/ backoff) absorbed into N3 req 4 (full jitter, cap 600 s, max_attempts 5) |
| SJ-1 | requirements.md | Req 11 (Scheduled Job Execution) | Pointer to sweet-scheduler (N4) |
| MEM-1 | requirements.md | Req 7 (Memory Management) criterion 7.6 + Req 9.6 | Restate per R2 §3.6: "≤1KB non-arena heap per typical request (target 0); request arena default 8KB soft / 64KB hard"; "per-core block/slot pools; per-request arenas carved from them" |
| MEM-2 | design.md | Model 3 (Memory Arena, L1350–1381) | Replace with pointer to sweet-memory (N1); Model 3's raises-alloc → `Result[Span, ArenaError]`; owner-per-arena invariant (request runner) noted |
| OBS-1 | requirements.md | Req 24 (Monitoring and Observability) | Req 24's 8 bullets superseded by M1–M10 + T1–T9; Req 24 becomes pointer to sweet-observability (N2) — keep as one paragraph + link (R5 §3.2 preamble) |
| TC-1 | design.md | Model 1 (Request Context, L1280–1306) | Add explicit `TraceContext` field (16+8+1 bytes; R5 T1) — carrier for tracing, no ambient state |

### 3.4 AMENDMENTS — `.kiro/specs/sweet-validator/requirements.md`

| ID | File | Section | One-line change |
|---|---|---|---|
| V-1 | requirements.md | Req 30 (JSON Schema Generation) | Cross-link: JSON schema and OpenAPI components derive from the SAME metadata source as comptime route tables + ORM field metadata (R8a T8/§3.4 go-item 1; DR-03) |
| V-2 | requirements.md | Req 31 (Sweet API Framework Integration) | Wire to comptime route metadata + pipeline error mapper conventions (MP-1); validation failures map to ROP `ValidationError` taxonomy (rough_plan_blitz Phase 2/3) |
| V-3 | requirements.md | Req 32 (Mojo ORM Field Validation Integration) | Cross-link A1/A16: validated field metadata feeds ORM operator enum + hydration type map; unknown-type/unknown-OID policy (A12-64) shared |
| V-4 | requirements.md | Req 33 (Config File Validation) | Cross-link C-A2/C-A3: `@config` struct validation, unknown-key boot warnings, `@required` fail-fast — same engine, one taxonomy |

### 3.5 Transcript annotations (input hygiene)

`.kiro/specs/grok-session-transcript.md` remains input material (not a spec). Research verdicts to record when the merge pass touches it (annotation only, no content edits required): Turn 1 toolchain claims — 6 confirmed / 1 partial / 0 refuted (R1 §1.4); Flare-as-foundation advice (Turns 1–2, lines 56–85) — **superseded by ratified DR-02** (factual Flare claims confirmed; adoption advice rejected, R7 §1, §3.3); zero-alloc concept inventory (Turn 2) — confirmed feasible and encoded via N1/N2 (R2, R5, R1 §1.4 claim 5); fluent/builder API (Turn 3) — design-compatible, no contradiction (R7 comptime-router alignment score); comptime route tables (Turn 4) — confirmed real but weaker than implied (linear unroll, raises-based, lazy params — R7 §2.1 #10); comptime-function-table constraint feeds SP-3 (R1 §5.4).

---

## 4. Verified config-order answer (item a)

**Question:** R6 §C.1.1 (C-A1) "amended" the blitz cascade to `CLI > OS env > .env > defaults`. Real amendment or re-statement?

**Verified truth [evidence: `docs/rough_plan_blitz.md` L253–262 (Phase 3, "The Layered Merge Strategy")]** — the blitz text reads, verbatim:

> "Sweet processes these in a strict, deterministic hierarchy. … Sweet executes the **Resolution Cascade**: 1. **Static Defaults:** Applied first at compile time. 2. **The `.env` File:** Overwrites defaults if present. 3. **OS Environment Variables:** Overwrites both defaults and `.env` (crucial for Kubernetes ConfigMaps). 4. **CLI Arguments:** The highest priority. Overwrites everything else."

Two readings were possible: (i) *merge-order reading* — layers are processed in the listed order, each successive layer overwriting the accumulated result; (ii) *priority-direction reading* — the list enumerates layers lowest-priority-first. **In this text both readings yield the same total order.** "Applied first" + "overwrites defaults" fixes `.env > defaults`; "overwrites **both** defaults and `.env`" explicitly fixes `OS env > .env`; "highest priority, overwrites everything else" fixes `CLI` at the top. There is no layer pair in the blitz text whose relative order is ambiguous, and the prose's motivating parenthetical ("crucial for Kubernetes ConfigMaps") matches the ecosystem evidence R6 assembled (Viper precedence "flags > env > config > defaults"; pydantic-settings "CLI > init > env > dotenv > secrets > defaults"; k8s env-as-deployment-intent — R6 §C.1.1 table).

**Verdict: C-A1 is a RE-STATEMENT (disambiguation + rationale), not a behavioral amendment.** R6 itself hedged correctly ("the blitz text's ambiguity … actually already reads OS-env-above-.env in its step list while the prose summary can be misread; this amendment just nails it" — R6 §C.1.1). No behavior changes relative to the owner's own written plan; what C-A1 adds is (a) the normative one-line statement of the priority direction, (b) the cited ecosystem rationale, (c) an optional `env_precedence = "env_wins" | "dotenv_wins"` escape hatch with a boot warning in `dotenv_wins` mode.

**Recommendation:** Approve C-A1 as a documentation-clarity amendment with **no behavior change** (status DR-08). Keep the `env_precedence` escape hatch as specified (default `env_wins`) — it is cheap insurance for the one scenario the blitz prose worried about (a dev-machine `.env` baked into an image silently beating orchestrator intent is *prevented* by the verified order; the hatch covers the inverse preference loudly). X2 in R6's risk register ("contradicts the owner's written cascade") is **closed by this verification** — the risk is reclassified as resolved.

---

## 5. Spike plan (item b) — comptime feasibility cluster (R6 X3)

**Gate rule (DR-20):** all three spikes run on the migrated stable toolchain (post-M1, Mojo 1.2.0). A spike passes when its acceptance criteria are met **or** its documented fallback is selected by written note — either outcome unblocks the spec freeze; silence does not. Every draft (sweet-tasks, sweet-scheduler, Req 15) already carries its zero-metaprogramming fallback (R6 X3 mitigation).

### SP-1 — `@inject` codegen feasibility (feeds Req 15 / DR-14; R6 §E.5 E3, §6 E3)
- **Question:** can a comptime macro rewrite a handler into a curried closure over `RuntimeContext` fields, with a **compile error naming the missing port**, on Mojo 1.2.0? (Flare's `ComptimeRouter[ROUTES]` proves comptime tables of functions work; codegen *into callables* is the unknown.)
- **Method:** 30-line spike per R6 §6 E3: declare `RuntimeContext` with 2 fields; `@inject`-decorated handler referencing one present + one absent port; attempt build.
- **Acceptance criteria:** (1) present-port case compiles and dispatches to the correct field; (2) missing-port case fails compilation with the port name in the diagnostic; (3) cycle case (2 mutually-referencing services) fails with the cycle path named; (4) generated call graph shows zero runtime resolution (inspect via `--debug-level` output or a counting harness). **Fallback if any fail:** explicit `Env` parameter only; `@inject` deferred one milestone (R6 §E.4 item 2 — the functional path carries V1 alone).
- **Effort:** 0.5–1 day.

### SP-2 — comptime cron bitset materialization (feeds sweet-scheduler / DR-11; R6 §B.5 E4, §6 E4)
- **Question:** can `"0 9 * * 1-5"` be parsed **at comptime** into five `Bitset` constants with an inline `next_fire`, within comptime-interpreter constraints (R1 §1.4 claim 3 confirms the comptime interpreter exists; R5 F1 confirms `comptime if`/`for` semantics)?
- **Method:** implement comptime parser + `next_fire` for a fixed literal; run a 100-job boot comparison against runtime parsing.
- **Acceptance criteria:** (1) comptime parse of ≥10 representative literals (wildcards, ranges, lists, steps) succeeds; (2) `next_fire` matches a reference set of ≥50 test vectors incl. DST gap/repeat cases (UTC default) — correctness is the gate, not speed; (3) boot parse cost measured for 100 jobs both modes (comptime expected ≈ 0; record anyway); (4) malformed cron at comptime = compile error. **Fallback:** boot-time parse (trivial; already the non-literal path).
- **Effort:** 1–2 days.

### SP-3 — task-table registry (feeds sweet-tasks / DR-10; R6 §A.5 risk 5, §6 open; R1 §5.4)
- **Question:** can a **comptime table of task handlers** (name-hash → function) dispatch at runtime by `name_hash` with **zero heap allocation** — and does a comptime `List` of function values work, or is a parametric tuple required (R1 §5.4 flagged exactly this constraint)?
- **Method:** build a 100-entry comptime table both ways (comptime list vs parametric tuple); dispatch 10^6 lookups through the allocation-counting harness (R5 E1 shim pattern).
- **Acceptance criteria:** (1) both table encodings compile (or the failing one is documented with the compiler diagnostic — itself the answer to R1 §5.4); (2) dispatch = 0 heap allocations, hash-lookup cost recorded (expect O(1)–O(log n) [design]); (3) 404-unknown-task returns `Err(TaskError::UnknownTask)` without allocation; (4) handler signature survives R2 spelling (`Result[None, TaskError]`, no raises). **Fallback:** boot-time registration (same mechanism as plugins, R6 §A.5).
- **Effort:** 1 day.

**Adjacent probes already spec'd (not part of this gate; run before their own spec freezes):** R2 E2 misuse-program probe (arena view safety at 1.2.0 — feeds the honest-guarantee table in N1); R5 E2 comptime-stripping binary-diff experiment (feeds the logger purity contract); R1 §5.3 `@stable` audit of std.memory (feeds N1 freeze). Recommended sequencing: SP-1..3 first (they gate the most spec text), then the adjacent probes.

**Total estimated effort: 3–4 days** (one engineer, post-M1 toolchain).

---

## 6. Implementation ordering (updated roadmap sequence)

The roadmap (`implementation-roadmap.md` V1.0→V1.3→V2.x phases) stays structurally valid; the ordering below is the constraint overlay the merge pass should encode. Hard rule: **later items must not invalidate earlier ratified decisions** (memory law before NUMA; behavior-preserving migration before defect fixes; spikes before freeze).

```
Step 0  M1 toolchain migration COMPLETES (report 10 lands)
        - pixi.toml pin already applied [verified]; pyproject/README aligned [verified]
        - outstanding: mojoproject.toml stub delete-or-populate (R1 §1.3.4);
          `pixi lock && pixi run mojo --version` resolution proof (R1 §5.1)
        - gate: all subsequent steps
Step 1  Post-migration verification (no spec changes)
        - @stable audit of std.memory (R1 §5.3) -> feeds N1 freeze
        - R2 E2 misuse probe (optional but recommended) -> N1 honest-guarantee table
Step 2  Spikes SP-1..SP-3 (§5)  -> gate for sweet-tasks / sweet-scheduler / Req 15 freeze
Step 3  SPEC-MERGE PASS (applies §3 of this document to .kiro/ after owner approval)
        - N1 sweet-memory, N2 sweet-observability, N3 sweet-tasks, N4 sweet-scheduler
          (+ N5 sweet-lifecycle if DR-12 approved)
        - amendments: mojo-orm A1–A18; enhancement A1–A9 + A8b-1..3 + L-1..L-6;
          master S1–S5 + C-A + DI + MP + TQ/SJ/MEM/OBS/TC + roadmap S4;
          validator V-1..V-4; constitution ratification-status touch (DR-24)
Step 4  Logger defect fixes — sequenced AFTER migration, behavior-preserving first (DR-19)
        4a. D4 (O(n²) file sink) + D5 (UDP fd leak) — data loss / resource leak, smallest blast radius
        4b. D1–D3 + D9–D12 — slot model, queue, worker, clock, levels, source location (implements L-1/L-2)
        4c. D6–D8 — rotation, serializer, sampler (implements L-3/L-4/L-5)
        - gate: R5 E1 allocation harness (0 allocs/call on enabled levels)
Step 5  sweet-memory implementation (R2 §3.2 API; N1)
        - Block/Slot pools -> Arena -> INV-M3 audit tooling (R2 E6) as standing regression gate
        - request-runner completion path (success/error/cancel identical; INV-M2/M7)
Step 6  Parser trait V1 (S2): trait HttpParser + LlhttpParser + contract P-S1..S4
        - vendor audit: llhttp version/CVEs + both modes + static-link build (R4 §6 open q. 2–3)
Step 7  io_uring reactor (S1): feature probe, multishot accept/recv, provided buffer rings,
        INV-R1, DEFER_TASKRUN default, SQPOLL opt-in; write coalescing A8b-1 (E8b-1 A/B)
Step 8  ORM implementation wave (post DR-15/16 merge): transports (A5) -> hydration (A1)
        -> identity map (A2) -> pool (A8/A10) -> statement cache (A3) -> RLS (A4)
        - PG pipelining behind G-PG-PIPE gate (R8b A8b-4; E8b-2: ≥1.5× parameterized, variance ≤3%)
Step 9  sweet-tasks + sweet-scheduler + sweet-lifecycle implementation (post-Step-2 freeze)
        - timer wheel first (shared substrate, R6 X4 property tests), then broker, then lifecycle waves
Step 10 sweet-observability implementation: per-core cells (M1–M7), CardinalityGuard,
        traceparent parse (T1–T4), span rings + NDJSON export (T5–T8)
        - CI gates live here: allocation counting (P-M3/P-M5), variance gate (A8b-8.3),
          cross-core-free audit (R2 E6), registry series-count test (R5 R-08)
Step 11 Client completion: origin pools (A1), timeout ladder (A4), DNS c-ares (A5),
        retry budget (A6), sync completion slots (A8)
Step 12 V1.3 multi-core: accept-strategy A/B (§8 T-1) -> freeze accept default (DR-29);
        SO_REUSEPORT / SO_INCOMING_CPU / eBPF flags per S1.5
V2     Native parser G-PARSE (DR-27); nghttp2 h2 (DR-06); NUMA binding (after INV-M3 proven);
        OTLP export; MySQL dialect; Redis/NATS adapters (only if R6 E2 gate fails -> promote);
        DB JobStore + leases; result backend; reverse-proxy capability (DR-03);
        FLARE RE-EVALUATION TRIGGER fires at the H2/H3/QUIC tier planning gate (DR-26)
V3     h3/QUIC behind G-QUIC (DR-28); Temporal study item
```

Sequencing rationales (traceability): migration-before-defect-fixes = tasking item (e) + R5 §1 F2 ("spec-faithful skeleton"); spikes-before-freeze = R6 X3; arena-before-parser = R2 §3.5 (parser views borrow arena discipline) and R7 §4.1 module table; parser-trait-V1 before io_uring depth = R4 §6 I6/I7 (finish llhttp slice before V2 talk); observability implementation late-but-specs-early = R5 §3.2 (contracts bind all components; per R9 tasks-template foundational-phase rule).

---

## 7. Consolidated risk register (top 15, deduplicated across R1–R8b)

| # | Risk (merged from) | Severity | Owner | Mitigation | Trigger |
|---|---|---|---|---|---|
| 1 | **Use-after-reset / views escaping arenas** (R2 R-M1 + R3 R1 + R5 R-04): Pointer-rooted views outliving arena reset — silent corruption; Mojo 1.2.0 cannot prove it at compile time | Critical | sweet-memory + reactor implementers | INV-M5 copy-out rules; named view APIs; debug epoch checks + canaries + poison (P-M3/M4); INV-L1/L2 for logger slots | Any debug epoch/canary fault in CI; R2 E2 result downgrades compile-time claims |
| 2 | **io_uring SQE buffer lifetime violation** (R2 R-M2 + R4 R-T4; INV-R1): kernel writes into freed/reused memory under load | Critical | reactor implementer | Buffers never from request arena; provided buffer rings (kernel-managed); P-M7 ring state-machine property test | Any ENOBUFS-handling or multishot regression; R4 E2 bake-off |
| 3 | **Sync API blocks a reactor core** (R4 R-T3): one blocking call stalls every connection on that core | Critical (if shipped) | client implementer | A8 completion-slot parking; forbidden-shim rule; test with concurrent sync callers per core (E4) | Any `block_in_place`-style shim appearing in review |
| 4 | **Stale-vocabulary specs produce deprecated code** (R1 R1.4 + R3 R7 + R4 R-T12): agents implement `fn`/`UnsafePointer`/count-`alloc` from unamended spec text | High (until Step 3 lands) | spec-merge pass (owner-approved) | Apply A7 + S1.6 + MEM amendments in Step 3; constitution Principle I already bans stale spellings | Step 3 merge delayed past the first implementation milestone |
| 5 | **Comptime feasibility cluster fails** (R6 X3): `@inject` codegen, comptime cron, task-table registries unproven on 1.2.0; failure cascades across A/B/E | High (gates freeze) | spike runner (§5) | SP-1..3 with documented fallbacks (explicit Env; boot-time parse; boot-time registration) | Any spike fails both primary and fallback acceptance |
| 6 | **Logger defects D1–D12 shipped as spec-complete** (R5 R-05): O(n²) file sink (data loss), UDP fd leak, logical clock, broken masking/sampling | High | logger owner | DR-19 sequencing (D4/D5 first); L-1..L-6 amendments; E1 harness + E8 overload drill | Defect fixes not started by end of Step 4 window |
| 7 | **Task durability window + at-most-once surprise** (R6 X1/X5): intent-ring enqueues lost on crash before flusher commit; lease-lapse duplicates burn non-idempotent work | High | sweet-tasks owner | Two-tier design w/ published `enqueue_commit_lag_ms` + `enqueue_sync()`; idempotency-key unique index; Sidekiq-grade docs wording; E5 quantifies window | Any "sweet lost my task" report; R8b E8b-4 growth-ratio failure |
| 8 | **Pipelined error poisoning batches** (R3 R12 + R8b R-P1): one bad unit aborts or misreports the rest | High (when enabled) | ORM/PG wire owner | A8b-4.2 Sync-terminated units w/ per-unit Result; property tests for mid-batch isolation; default off until G-PG-PIPE | Pipelining enabled without the unit discipline |
| 9 | **Ownership-law violation / cross-core free** (R2 INV-M3 + R8a A3 anti-pattern): pointers into core-owned pools crossing cores; structured-clone-style copying reintroduced | High | all component owners | Owned transfer `^` or copy at every boundary; R8a T1 envelope; R2 E6 eBPF cross-core-free audit as standing gate | Any cross-core free in E6 audit; ForeignBox misuse (R2 R-M8 — default: don't ship) |
| 10 | **Tenant leakage via pooled session state** (R3 R6 + A4/A12-62): session GUCs/temp tables/aborted txns leak across pooled connections | Critical (security) | mojo-orm owner | set_config-per-transaction + non-owner role + reset-on-return; R3 E5 three-layer enforcement test | Any multi-tenant deployment pre-A4/A12 merge |
| 11 | **Metric cardinality explosion** (R5 R-08 + R8a T9/§3.6): route/user/instance labels as unbounded series | High (grows silently) | sweet-observability owner | CardinalityGuard (M8) comptime schemas + 512-series cap + rejection counter; instance ids as scrape-merge keys; CI registry-size test | Series count exceeding cap in any environment |
| 12 | **Benchmark methodology failure** (R8b R-P3 + R7 R-F7 + R3 Axis 8): sampled timing, missing ack semantics, hello-world decisions, cross-machine ratios → wrong optimizations compound | High | benchmarks owner | A8b-8 rules as CI gates (per-op timing, ≥10^5 ops / calibrated-peak, 3% stdev publication gate, provenance dirs); R7 harness adopted | Any published number with variance >3% or missing method |
| 13 | **Timer substrate is a shared single point** (R6 X4): a wheel bug or blocking job handler stalls cron, retries, timeouts, SSE keep-alives on that core | High | scheduler owner | Wheel = property-tested library code; handlers default to durable-task dispatch; stall-detection metric; R6 E1 wheel-vs-heap measurement | Any handler >tick budget on the scheduler core |
| 14 | **Flare design-study leakage / V2 feature-gap regret** (R7 R-F8 + R-F9): ported ideas drag Flare's owned-String assumptions into sweet's arena design; or V2 arrives needing H2/H3 the vendored path hasn't built | Medium | reactor/parser owners + owner (gate) | §4.3 annex whitelist + provenance docstrings + INV-M conformance check per port; DR-26 re-evaluation at V2 tier | Any ported module failing the INV-M check; V2 tier planning gate |
| 15 | **Toolchain/kernel churn within 1.x** (R1 R1.2/R1.3 + R4 R-T6 + R-M6): stdlib APIs unstable unless `@stable`; ABI not stable; kernel feature drift across 5.15–7.0 deployments | Medium-High | owner (pin bumps) + reactor | Pin `>=1.2.0,<1.3.0` w/ reviewed minor bumps; single-import-point wrappers (sweet.memory); runtime feature probe + epoll fallback; documented minimum kernel | Any 1.3 release notes touching std.memory/origins; deployment below kernel 5.19 |

Just-missed (recorded, not top-15): shutdown-budget wedge (R6 D.5 — mitigated by force-abort + leases), readiness flapping → k8s restart loops (R6 D.5 — hysteresis rule), DNS negative-cache pinning (R4 R-T9 — A5.2 cap), pool origin-key weakness (R4 R-T10 — A1), unbounded queue growth (R8b threads post — fixed-slot rule already normative), 0-RTT replay (R4 R-T13 — V2 TLS note).

---

## 8. Unresolved tensions (item f) — post-ratification cross-report check

Method: every pairwise claim across R1–R9 was checked against the ratified decisions. Most tensions are already resolved *inside* the reports (each cites its siblings' obligations). The following are the ones that survived; two need a decision, the rest carry recommended resolutions that the merge pass should encode verbatim.

**T-1 (needs a decision at V1.3) — Accept strategy: SO_REUSEPORT (R4 F9/roadmap) vs EPOLLEXCLUSIVE (R7).** R4 endorses SO_REUSEPORT as the V1.3 multi-core mechanism (roadmap-consistent, LWN 542629), with SO_INCOMING_CPU/eBPF steering as refinements. R7 reports Flare's *measured* evidence that a shared listener with EPOLLEXCLUSIVE was adopted precisely because SO_REUSEPORT collapsed p99 to ≈1.7 s under bursty arrival (R7 §2.1 #8, §4.3), and recommends shared-listener EPOLLEXCLUSIVE as sweet's default with reuseport behind a measured A/B. These are not logically contradictory (R4's evidence is about the mechanism's availability; R7's is about its fairness under burst) but the defaults point in opposite directions. **Recommended resolution:** keep both behind config; run the A/B on sweet's own workloads during V1.3 (R4 E5 drill + R7 open question); default to **shared-listener EPOLLEXCLUSIVE** unless sweet's measurements disagree; amend roadmap wording from "Use SO_REUSEPORT" to "accept strategy decided by measured A/B (R4 F9 vs R7 §4.3); default EPOLLEXCLUSIVE per R7 evidence". Encoded as DR-29.
**T-2 (needs a decision at N3 freeze) — Task-intent payload placement: R6 §A.3 sketch vs R2's law.** R6's `TaskIntent` sketch carries `payload_off: UInt32  # offset into the request arena's payload block`, while R2's hop table mandates "Request → background task: **Owned copy** into SPSC slot — never a pointer into the request arena" (R2 §2.3) and INV-M3 forbids any post-request reference to request-arena memory. The intent struct itself is an owned copy, but a payload offset into an arena that dies at request end is a use-after-reset by construction if the consumer drains later. **Recommended resolution:** amend the N3 design at merge: the intent ring slot carries the fixed header **plus the payload bytes** (copied at enqueue, small-task default), with an overflow path allocating from the producing core's Block_Pool (receiver copies/frees per INV-M3) for large payloads; `payload_off` references the ring slot/pool block, never the request arena. This is a two-line design-draft fix; R6's own prose ("owned copy into SPSC slot (R2 law)") shows intent agreement — the sketch line is the artifact.
**T-3 (structural, owner choice) — sweet-lifecycle as 5th package vs fold into Req 23.** Both R8a §3.1 and R6 §D.3 drafted for `.kiro/specs/sweet-lifecycle/`; the synthesis package (§3.0) lists four new packages. **Recommended resolution:** create the 5th package (evidence-aligned; Req 23 then becomes a pointer, mirroring Req 24 → sweet-observability) — but if the owner prefers exactly four, fold R8a §3.1 + R6 §D.3 into Req 23 and Component 13-adjacent design text without content loss. Encoded as DR-12's structural option.
**T-4 (resolved at synthesis) — R4 pipelining default-off vs R8b principle 2 ("full request pipelining").** R8b §4 itself resolves it: pipelining is **per-protocol** — validated for memcached (350K ops/s single connection), PG (2.35×), kafka (bounded maxInflights=5); R4's removal evidence is HTTP/1.1-specific. Encode: DR-05 + DR-17 keep HTTP opt-in/off; A8b-4 gives PG its bounded discipline; constitution Principle VIII already carries the carve-out (R9 §3). No further action.
**T-5 (resolved at synthesis) — R2 memory law vs R6 timer/task design.** R6 §B.3 req 1 makes the wheel core-local with cross-core dispatch only via A's durable broker (owned transfers) — INV-M3-conformant. Residual T-2 above is the only mechanical conflict. R5's Flusher vs R6's task "flusher" are distinct components sharing only a name — rename the task-queue one `commit batcher` in N3 design to prevent implementer confusion (cosmetic).
**T-6 (resolved at synthesis) — R5 flusher io_uring writes vs INV-R1.** R4 F8 explicitly extends INV-R1 to the Flusher batch buffer ("this report adds nothing there except the buffer-lifetime rule"); R5 INV-L6 assigns the batch buffer to the Flusher per batch. Consistent; no action.
**T-7 (resolved at synthesis) — R5 per-core series (M4.2) vs R8a instance-label caution.** R5 already bounds per-core series by core count and R8a §3.6.2 puts instance identity at scrape-merge, not hot-path labels. Both adopted in N2 refinements (§3.0). No action.
**T-8 (resolved by verification) — Config order R6 C-A1 vs blitz.** §4 of this document: re-statement, not amendment; X2 closed.
**T-9 (resolved at synthesis) — R6 X8 "R8b may shift broker techniques".** R8b landed: no contradiction; A8b-5/6/7 refine N3 (produce linger batching, journal discipline, wire-parser discipline) and are included in the N3 source list (§3.0). X8 closed.
**T-10 (resolved at synthesis) — R3 "100K qps/core" aspiration vs measured pipelining band.** R3 Axis 8 flagged it aspirational; R8b §2.4 supplies the honest band (1.5–2.4× pipelining gains; 2.22–2.35× simple/named, 1.50× parameterized). Encode the restated NFP in the mojo-orm merge (§3.1.2 NFP row). Closed.
**T-11 (minor, folded into SP-3) — Grok Turn 4 comptime-route-table claims vs R1 §5.4 constraint.** Transcript implies comptime `List` of handlers is straightforward; R1 flags the open question (list-of-function-values vs parametric tuple). SP-3 answers it empirically (§5); no spec text depends on the answer until N3/N4 freeze.
**T-12 (resolved at synthesis) — mprotect freeze (R6 C-A4) vs R2 "no hidden heap" (INV-M6).** The frozen config page is process-lifetime, allocated once at boot from the process-static tier, and every allocation site on the request path remains budgeted; R6 §C.1.2 records the mechanism precedent (V8 read-only space) and R2 §3.2 ownership table lists "Process-static tables (callsites, config, routes)" as a tier. Consistent; R6 E6 verifies the semantics on Mojo 1.2.0.

---

## Appendix A — Grok transcript verdict roll-up

| Transcript claim area | Research verdict | Where |
|---|---|---|
| Mojo 1.0 Aug 2026 / stable 1.2.0 Oct 2026 / nightlies ~1.3; roadmap Phase 2 items; std.memory API; pixi path; Miji; Flare existence/license/recency/pin | 6 CONFIRMED, 1 PARTIAL (1.x-feature list nuances), 0 REFUTED | R1 §1.4 |
| "Build on Flare" foundation advice | Superseded — Option C ratified (DR-02); memory law decisive (R7 §2.2 F-A1..A4) | R7 §1, §3.3 |
| Zero/low-alloc building-block inventory (arenas, pools, rings, comptime tables) | Confirmed feasible; encoded in N1/N2/N3 designs | R2 §3; R5 §3; R1 §1.4 claim 5 |
| Fluent builder API compatibility | Design-compatible (monomorphization evidence); no dedicated experiment | R7 §3.1 criterion; transcript Turn 3 |
| ComptimeRouter claims | Confirmed real, weaker than implied (linear unroll, raises, lazy params); sweet's design ahead; constraint probed by SP-3 | R7 §2.1 #10; R1 §5.4; §5 SP-3 |

## Appendix B — Merge-package shape (for the applying pass)

- **New packages:** 4 mandatory (sweet-memory, sweet-observability, sweet-tasks, sweet-scheduler) + 1 recommended (sweet-lifecycle) = **N = 4–5**.
- **Amendment sets:** 6 — (1) mojo-orm (A1–A18 incl. R8a additions + NFP restatement), (2) http-client-and-logger-enhancement (R4 A1–A9 + R8b A8b-1..3 + R5 L-1..L-6 + task sequencing), (3) sweet-api-framework (S1–S5, C-A1..A6+Component 17, DI-A1..A5, MP-1/2, TQ/SJ/MEM/OBS/TC pointers), (4) sweet-validator (V-1..V-4), (5) implementation-roadmap.md (library table S4 + ordering overlay §6), (6) constitution ratification-status touch (DR-24, minimal).
- **Verification artifacts produced by this synthesis:** §4 (config-order verification), §5 (spike plan), §7 (risk register), §8 (tensions) — no `.kiro/` content changed.

*Report ends. Files written by this task: `docs/research/11-synthesis-spec-merge-proposal.md` only. Nothing under `.kiro/`, `src/`, or `sweet/.specify/**` was modified (the DR-24 constitution touch is deferred to the applying pass per the tasking constraint).*
