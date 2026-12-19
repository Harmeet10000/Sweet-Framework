<!--
Sync Impact Report:
- Version change: 1.0.0 → 2.0.0
- Modified principles:
  - I. Code Quality & Maintainability → X. Code Quality & Debuggability (evolved: adds systems-level debuggability, explicit seams, no hidden runtime state)
  - II. Testing Standards & Reliability → XI. Verification & Testing Standards (evolved: adds property tests, fault injection, allocation-counting and variance-gated benchmarks)
  - III. User Experience Consistency → XII. Simplicity, YAGNI & Interface Consistency (evolved: Core-Web-Vitals/UX language replaced by API/CLI/config-surface consistency for a backend framework)
  - IV. Performance Requirements → III. Performance & Allocation Budgets (redefined: measurable allocation/latency/memory budgets under load, budget-formula derivable)
  - V. Simplicity & YAGNI → merged into XII
- Added principles: I (Verified Toolchain & Current Vocabulary), II (Explicit Memory Ownership, NON-NEGOTIABLE), IV (Variance-First Measurement Discipline), V (Observability by Default, NON-NEGOTIABLE), VI (Explicit Control Over Runtime Magic), VII (Near-Zero Dependencies for Core Clients), VIII (Protocol-Level Performance First; Borrow Behind Traits), IX (Evidence-Anchored Decisions & Research Precedence)
- Added sections: Technology & Dependency Standards; Spec Kit Integration & Artifact Governance (mandated artifact sections); Ratification Status of Foundation Decisions; Amendment History
- Removed sections: Technology Standards (generic package.json rule — replaced by Technology & Dependency Standards with pixi/uv + vendored-C rules)
- Templates requiring updates:
  - ✅ sweet/.specify/templates/overrides/spec-template.md (new override; forces memory-ownership, allocation/zero-copy, interactions, performance-targets, evidence-citation sections)
  - ✅ sweet/.specify/templates/overrides/plan-template.md (new override; sweet Constitution Check gate + Memory Ownership & Lifetime Plan + Allocation Strategy + Interactions + Performance Measurement Plan + Evidence Citations)
  - ✅ sweet/.specify/templates/overrides/tasks-template.md (new override; memory/observability/benchmark tasks per phase, sweet Constitution Alignment)
  - ✅ sweet/.specify/templates/checklist-template.md (edited in place — the /speckit.checklist prompt hardcodes this path and does not consult the overrides stack; sweet checklist categories added)
- Follow-up TODOs:
  - RESOLVED (PIN-MIGRATION): pixi.toml stable-channel pin `conda.modular.com/max`, mojo `>=1.2.0,<1.3.0` **RATIFIED by the owner 2026-11-28** (DR-01; applied on disk [verified]). This was the original range. See Principle I for the current checkout. The mojoproject.toml stub delete-or-populate (R1 §1.3.4) remains open.
  - RESOLVED (FLARE-VERDICT): Flare Option C verdict (do-not-adopt for V1, design-study reference + re-evaluation trigger at V2 H2/H3/QUIC, docs/research/07 §1) **RATIFIED by the owner 2026-11-28** (DR-02); encoded below as settled policy. Gateway no-go for V1 also RATIFIED (DR-03).
- Version change: 2.0.0 → 2.1.0 (2026-11-28)
- Added principles:
  - XIII (Release & Compatibility Policy) — **Amended:** stress-test D6 / owner-ratified 2026-11-28. 0.x allows breaking changes but mandates per-release changelog + migration notes + upgrade guide; the sweet↔Mojo pin matrix is part of every release (pointer: docs/supported-environments.md §2); the 1.0 contract is pre-declared (SemVer, additive-only public API, deprecation windows before removal).
- Modified principles: none. Removed principles: none.
- Templates requiring updates: none (release governance, not artifact-mandated sections; the spec/plan/tasks/checklist overrides are unaffected).
- Follow-up TODOs: none new.
- Version change: 2.1.0 → 3.0.0 (2026-12-12). Redefines VII and the fallback rule in VIII.
- N1 requires a Mojo runtime and libraries. OS interfaces and isolated verification tools remain allowed.
- Updated dependency standards, decision precedence and the plan override. Reviewed spec, tasks
  and checklist templates. They contain no incompatible dependency defaults.
- Follow-up remains open in .kiro/specs/sweet-api-framework/native-migration.md.
- Version change: 3.0.0 → 3.1.0 (2026-12-12). Added Principle XIV, Agentic Experience.
- Updated the specification, plan, tasks and checklist templates and master Req 22.
- AX experiments demonstrate feasibility. Shipping tools and agent evaluations remain open.
- Version change: 3.1.0 → 3.2.0 (2026-12-13). Expanded Principle I under S1.
- Propagated marker review and held work to all four templates and master Req 27.
- The bootstrap remains available for study. Its unmarked dependencies block release.
- 3.2.1 (2026-12-19). Clarify the current observation toolchain after 1109985.
  The plan template now reads the lock. The spec, tasks and checklist templates
  already defer to Principle I. No change to N1, S1 or the original DR-01 vote.
-->

# Sweet Constitution

**Project:** sweet — a systems-level, batteries-included HTTP API framework in Mojo (thread-per-core, Mojo reactor, arena-based memory architecture).
**Supremacy:** This constitution governs all Spec Kit artifacts generated for sweet (`/speckit.specify`, `/speckit.plan`, `/speckit.tasks`, `/speckit.checklist`, `/speckit.analyze`, `/speckit.implement`). Sweet's research program (`docs/research/`) and its established specs (`.kiro/specs/`) take precedence over any generic Spec Kit default whenever the two conflict (Principle IX).

## Core Principles

### I. Verified Toolchain & Current Vocabulary
All artifacts MUST target the verified Mojo toolchain — the stable compiler selected by [Pixi](../../../pixi.toml) and [its lock](../../../pixi.lock) — and MUST use current 1.x vocabulary: `def` (`fn` is deprecated since 1.0.0b1); argument conventions `(imm)` default / `mut` / `var` / `out` / `deinit` / `ref` with the `^` transfer sigil (`borrowed`/`inout` and `-> T^` are invalid); unified `Pointer` (no `UnsafePointer`); immutable `StringSpan` (`MutStringSpan` removed in 1.2.0); `alloc(Layout[T](length=...)) -> Allocation[T]` with `dealloc(allocation^)` (count-based `alloc(count)` is deprecated); `Array` (not `InlineArray`); `length` (not `size`). Artifacts MUST NOT resurrect stale 0.26-era spellings found in older specs or plans. Compile-time guarantees that are experimental in the verified toolchain (e.g., interior-origin reference-invalidation diagnostics) MUST be labeled version-dependent and MUST NOT be claimed as stable guarantees. The repo's pixi pin migration (nightly → stable channel) was **RATIFIED by the owner on 2026-11-28** (DR-01) with the original 1.2 range. Commit `1109985` moved the checkout to `>=1.3.0,<1.4.0` (Mojo 1.3.0, `421b1046`). Use this lock for observation. The original [toolchain report](../../../docs/research/01-mojo-toolchain-verification.md) describes 1.2. Its evidence does not transfer to a different compiler. Record migration review and S1 clearance separately. Rationale: specs are the only place some APIs are "specified"; stale vocabulary makes implementation agents write deprecated code (docs/research/01 §3, docs/research/03 F7).

**S1 · Stable feature admission (NON-NEGOTIABLE).** The stable channel alone cannot
establish API stability. [Modular](https://mojolang.org/docs/api-docs/stability/)
marks individual members independently. Require stable released language semantics
and an upstream stable marker for every required Modular API, including implicit and
transitive uses, basic operations, tooling, generated code and OS bindings. Hold
implementation, spikes and promotion if evidence is absent. No exceptions for
existing dependencies. Preserve existing artifacts for observation. Continue design
and isolated formal work under [Req 27 and S1](../../../.kiro/specs/sweet-api-framework/mojo-stability.md).
A stable release permits review. Only a compatible reviewed pin and full marker
inventory permit implementation. This rule supersedes label-only treatment of
experimental guarantees and applies to every fallback.

### II. Explicit Memory Ownership (NON-NEGOTIABLE)
Memory management is a first-class design concern, never an afterthought. Every artifact that touches data lifetimes MUST state an ownership contract: **who owns each value, which allocation tier it comes from, when it is freed, and what happens on error and cancellation paths.** The memory law (docs/research/02-memory-architecture.md, INV-M1..M8) is binding on all designs:
- INV-M1 single owner: every arena, pool, and ring has exactly one owning core; its memory is allocated and freed on that core (**allocation core == free core**).
- INV-M2 one resetter: an arena is reset only by its registered owner — for request arenas, the reactor's request runner — via one shared completion path covering success, error, and cancellation identically.
- INV-M3 no cross-core pointers: cross-core payloads are owned transfers (`^`) or copies into receiver-owned storage; no pointer into sender-owned pools crosses a core boundary.
- INV-M4 SQE liveness: every buffer referenced by an in-flight io_uring SQE outlives that SQE's CQE; request arenas are never SQE targets.
- INV-M5 view scoping: views (`Span`, `StringSpan`) never outlive their buffer's epoch; crossing a tier boundary means copy-out; zero-copy views exist only inside a documented scope.
- INV-M6 no hidden heap: every hot-path allocation site draws from a budgeted pool/arena; unaccounted allocation is a spec violation.
- INV-M7 reset completeness: the completion path runs all cleanup handlers exactly once, then resets; reset is idempotent.
- INV-M8 bounded memory: worst-case RSS is derivable from configuration constants (the budget formula), and every counter in the formula is enforced.
Designs MUST use the one block-list `Arena` primitive at the connection/request tiers with per-core block/slot pools beneath it; per-core pooled memory MUST NOT be freed cross-core; the Log-Structured Allocator (LSA) and compiler-rewritten "SMP destructors" are non-goals (documented, with revisit triggers, in docs/research/02 §2.4–2.5). A `deinit`-based destructor story (cleanup handlers for resource-owning types stored in arenas) MUST accompany any arena design.

### III. Performance & Allocation Budgets (NON-NEGOTIABLE)
Performance characteristics MUST be measurable and justified, not asserted. Every Spec Kit artifact that touches the request hot path MUST state: (a) a **hot-path allocation budget** — the reference target is 0 heap (non-arena) allocations per request, ≤2 amortized (block acquisition) worst case, per docs/research/02 §1.2; (b) concrete **latency targets** (median and p99 under sustained load, against the roadmap reference workload); (c) a **memory-under-load budget** — worst-case RSS derived from configuration via the budget formula `cores × (C×conn_state + ring_depth×slot + block_pool×block + W×request_cap)`, with every term counted; and (d) a **measurement method** naming the harness and workload (Principle IV). A performance claim without a number, a workload, and a measurement method is a spec defect. Regressions against an established budget MUST be justified in writing and re-measured.

### IV. Variance-First Measurement Discipline
Measurement follows the benchmark methodology rules (docs/research/08b §3.4 A8b-8; docs/research/07 calibrated-peak harness): time per operation with full delivery/ack semantics (never wall-clock sampling); run ≥10^5 timed operations per point or a calibrated-peak wrk2 round (settle → probe → binary-search peak → five 30 s rounds at 90% of peak); report median AND variance (stdev %) AND tail percentiles to p99.999; **a result MUST NOT be published or used for decisions when its variance exceeds the 3% stdev gate**; isolate one variable per comparison and refuse cross-machine ratio claims; include at least one realistic mixed workload. **Hello-world and pure-micro benchmarks are banned as decision inputs** (measured evidence: naive hello-world results showed misleading 56% overhead — docs/research/08b). Streaming/replication/caching paths MUST publish a two-point memory-growth ratio as the acceptance test for sub-linear growth (docs/research/08b F-L5). Variance is a first-class metric: "consistent performance is often more valuable than peak throughput."

### V. Observability by Default (NON-NEGOTIABLE)
Observability never breaks the zero-alloc hot path and is never optional. Every artifact touching logging, metrics, or tracing MUST conform to the verified contracts: **logging INV-L1..L6** (docs/research/05 §3.1) — ring slots own copied dynamic bytes; only process-lifetime comptime-static callsite bytes may be borrowed; no pointer into a request arena, stack frame, or field dict may enter a slot; the Flusher owns drain batches; **metrics M1–M10** — per-core metric cells written only by the owning core and merged at scrape with declared aggregation; no heap allocation and no locks on any metric record path; the comptime **CardinalityGuard** restricts label values to bounded allowlists with an overflow rejection counter, and instance identifiers are scrape-time merge keys, not per-series labels; **tracing T1–T9** — W3C Trace Context parsed zero-alloc into the explicit `RequestContext` (no ambient context in a thread-per-core runtime); every request-path log line carries `trace_id`/`span_id`; heavier tracing tiers are subscriber-gated so production pays zero for what nobody consumes (docs/research/08b F-L6). Every "always-on" observability feature MUST have a measured per-operation cost at or near zero allocations.

### VI. Explicit Control Over Runtime Magic
Hard parts MUST be visible and tunable, not hidden. Every automatic behavior (pipelining depth, write coalescing/flush points, batching linger, sampling, restart behavior, admission control) MUST be exposed as a named configuration knob with declared defaults AND a standing metric that makes its effect observable (docs/research/08a T2/T6; docs/research/08b principle-9 validation). Designs MUST be systems-level, debuggable, and maintainable over "framework magic": no ambient per-request state (TraceContext lives in `RequestContext`; no AsyncLocalStorage-equivalent), no runtime type patching, no string-keyed runtime resolution on the request path (comptime DI resolution is mandatory; boot-time registries are drained at `init` completion — docs/research/08a §3.3), and no hidden allocation paths. The corollary of the Platformatic/Watt evidence: every "magic" becomes a named knob with a metric attached.

### VII. Mojo Runtime and Libraries (NON-NEGOTIABLE)
All shipped Sweet runtime code, libraries, adapters and fallbacks MUST use Mojo. Prefer native APIs on the verified pin and implement missing functionality fully in Mojo. Only reviewed OS interfaces behind private platform modules and the pinned toolchain's required runtime support are allowed. This applies transitively to generated code, static and dynamic links, optional features and helper processes. A benchmark cannot waive this requirement.

The owner selected this boundary on 2026-12-12. The existing server imports and dynamic loaders make a link-only check insufficient. Each release MUST pass the source, build, package and runtime checks in [decision N1](../../../.kiro/specs/sweet-api-framework/native-migration.md#release-audit). Build and verification tools may use other languages in isolation. Applications MUST build and run without separate verification tools.

### VIII. Protocol-Level Performance and Mojo Fallbacks
Optimize the wire protocol before adding abstraction layers (docs/research/08b §4 principle 1 — the strongest-supported principle in the corpus). Full pipelining is a **bounded-in-flight queue discipline, not a flag**: depth is bounded (per-protocol), responses are correlated, and per-unit error boundaries (Sync-terminated units) isolate mid-batch failures (docs/research/08b F-L1). Write coalescing is a scheduled flush with a tunable flush point and a self-measuring coalescing ratio (`writes/flushes`). Use a scalar Mojo HTTP/1.1 parser behind HttpParser after the N1 correctness gate. Keep scalar as the reference and fallback for optional Mojo SIMD. Apply [G-PARSE](../../../.kiro/specs/sweet-api-framework/implementation-roadmap.md#freeze-gates-and-choices) before promoting an optimization. HTTP/1.1 pipelining is opt-in and default-off (docs/research/04 F2); the PG native wire protocol implements pipelining with per-query Sync error boundaries (docs/research/08b §3.2). Every wire-protocol client carries defensive correlation checks (opaque token / correlation ID / epoch) that convert silent desync into loud failure (docs/research/08b F-L8).

### IX. Evidence-Anchored Decisions & Research Precedence
Every non-trivial design claim in a Spec Kit artifact MUST cite its evidence: a `.kiro/specs/` requirement/design section, a `docs/research/` report (by number and section, e.g. `docs/research/02 §3.2`), or a labeled primary source. Numbers MUST be labeled `[measured]`, `[est.]`, or `[design]` with their basis. **Research findings and `.kiro` conventions supersede generic Spec Kit defaults** and this constitution's own defaults only via its amendment procedure. Foundation-level decisions cite the research program's verdicts; decisions that are PENDING owner ratification MUST be labeled "pending ratification" wherever referenced (see Ratification Status below) and MUST NOT be restated as settled policy by downstream artifacts. Generated artifacts are DRAFTS until reviewed against the research findings; generic or under-specified sections MUST be rejected and rewritten, not merged silently.

### X. Code Quality & Debuggability
All code MUST prioritize readability, explicit typing, and single-responsibility functions over cleverness. In a systems framework, debuggability is part of quality: failure paths are explicit (`Result`, not raises, on the request hot path where budgets demand it), invariants are named (INV-*/P-* numbering carried from research into design docs), and every component exposes enough state to diagnose it from the admin surface (lifecycle state, queue depths, pool gauges). Unsafe constructs (`Pointer` derefs, OS ABI boundaries) MUST be isolated behind named, documented seams (e.g., `sweet.memory` as the single std.memory import point). Linting and formatting MUST run before completion.

### XI. Verification & Testing Standards
Tests MUST be written for all critical business logic and new features prior to merging; verification MUST precede implementation ("evidence before assertions" — carried from v1). Beyond unit/integration coverage, sweet adds: **property tests** for memory and protocol state machines (pool high-water convergence, no-double-return ring discipline, mid-pipeline failure isolation), **fault injection** on error/cancellation paths (the completion path must be proven identical for success, error, and cancellation), an **allocation-counting harness** as the CI regression gate (0 new allocations on the reference workload), and **variance-gated benchmarks** (Principle IV). Debug-build memory checks (canaries, poisoning, epoch checks) MUST exist for arena discipline and MUST compile out to zero cost in release.

### XII. Simplicity, YAGNI & Interface Consistency
Features MUST start with the simplest solution that meets the requirement; speculative engineering, unnecessary abstractions, and over-architecting are rejected (YAGNI — carried from v1). Interfaces MUST be consistent across the framework surface: handler signatures follow the established convention (`def handler(imm req: Request, mut ctx: Context, body: var Body) -> Result[Response, HttpError]` shape), error taxonomies follow the `Result`/ArenaError model, configuration uses declared defaults with documented constants, and generated surfaces (OpenAPI, JSON schema, validation) derive from one metadata source. User-facing behavior (HTTP semantics, status mapping, error payloads) MUST be tested for consistency across the framework.

### XIII. Release & Compatibility Policy
**Amended:** stress-test D6 / owner-ratified 2026-11-28. During 0.x, breaking changes are allowed, BUT every release that contains one MUST ship, in the same release: a changelog entry, migration notes, and an upgrade guide covering every breaking change — "we changed it, read the diff" is not a migration note. The **sweet↔Mojo pin matrix** (docs/supported-environments.md §2 — the authoritative coupling table) is part of every release: each release publishes the refreshed coupling row and MUST NOT ship with a stale pin claim (single-source-of-truth rule of the Technology & Dependency Standards applies to the pin itself). The **1.0 contract is pre-declared now**: at 1.0, sweet adopts SemVer with an additive-only public API and deprecation windows before removal — a public API removal is announced in release notes and honored for at least one minor cycle before it ships. Wire-format contracts exposed to adopters (the NDJSON telemetry records, observability spec Requirement T11) follow the same additive-only + release-noted discipline from their introduction. Rationale: releases are the unit of trust for adopters — the reference external user builds ingest pipelines against the NDJSON stream and installs against the published pin matrix, so release discipline is a compatibility interface, not documentation hygiene.

### XIV. Agentic Experience as a First-Class Product Feature

Sweet MUST make public capabilities discoverable, inspectable, diagnosable and testable
through deterministic machine-readable interfaces. Each package MUST identify its public
operations, declared effects, required capabilities, error mappings, resource lifetimes,
budgets and verification obligations. Derive the [AX projections](../../../.kiro/specs/sweet-agent-experience/design.md)
from authoritative declarations. Unknown behavior MUST be explicit. Offline inspection
MUST remain inert. Proposed repairs require a reviewable, revision-bound preview.

Each architectural invariant MUST have a stable ID, owner, actionable failure, check and
falsifying example. Link a change to affected obligations. Incomplete evidence MUST widen
verification. Separate a selected check, a passing test and a proved property. An incident
replay MUST isolate external effects and exclude secrets. Apply Principle VII to shipped
tools. Keep metadata processing off the request path and account for opt-in recording.

For each public change measure representative correctness, context consumed, commands,
edits, diagnosis and verification time under the [AX evaluation protocol](../../../.kiro/specs/sweet-agent-experience/agent-evaluations.md).
Report unmeasured claims and unsupported surfaces. The [compiled pilot](../../../.kiro/specs/sweet-agent-experience/experiments/README.md)
shows why keeping one declaration and separate runtime and tooling outputs is feasible.
A description-only edit preserved the fixture's executable instructions.

## Technology & Dependency Standards

- **Language/toolchain:** Mojo on the stable channel, using the [current coupling matrix](../../../docs/supported-environments.md) and Principle I. The single-source-of-truth rule for pins: pixi.toml is the conda environment source; pyproject.toml mirrors it; README states it — drift among the three is a defect (docs/research/01 R1.1). The nightly-channel pin migration is RATIFIED (owner, 2026-11-28, DR-01) and applied.
- **Runtime dependencies.** Apply [Req 26](../../../.kiro/specs/sweet-api-framework/requirements.md#requirement-26-runtime-dependencies) to all libraries and optional backends. The old borrow list is retired. Every unsupported feature must report its absence before use.
- **Packaging:** pixi is the practical packaging path (officially recommended); uv builds the Python-side metadata. Dependencies are added via the package manager manifests, never by hand-editing derived lock files.
- **Platform targets.** Linux first. Use Mojo with nonblocking sockets and epoll as the baseline. Gate direct io_uring on runtime probes, resource retirement and measured workload results.

## Spec Kit Integration & Artifact Governance

Spec Kit is a structured writer, not an oracle. The following rules govern every generated artifact:

1. **Mandated artifact sections.** Specs, plans, tasks, and checklists MUST carry the sweet-mandated sections defined in the templates under `sweet/.specify/templates/overrides/` (spec/plan/tasks) and `sweet/.specify/templates/checklist-template.md` (checklist categories): memory-ownership contracts, allocation & zero-copy strategy, component interactions (ORM × HTTP × logger × allocators), concrete performance targets with measurement method, and evidence citations. Include the Principle XIV agent workflow, invariant links, verification command and evaluation for each public change. For internal work state its impact on consumers. A generated artifact missing a mandated section is incomplete; `/speckit.analyze` MUST treat it as a constitution violation.
2. **Precedence.** When Spec Kit defaults, generic templates, or upstream spec-kit updates conflict with sweet's research findings or `.kiro` conventions, research + project conventions win (charter: docs/research/00 Part 4).
3. **Drafts, not deliverables.** Generated artifacts are drafts pending review against research findings; generic or under-specified sections MUST be rejected/rewritten (charter usage rule).
4. **Workflow order.** Research → evidence synthesis → customized constitution + templates → specify/plan → deep review → tasks. Complex systems features MUST NOT jump to `/speckit.specify` or `/speckit.plan` before the relevant technical analysis (memory model, ORM lifetimes, logger allocation) is done.
5. **Preserve existing work.** `.kiro/` is the source of truth; Spec Kit artifacts reference and refine it — they never silently replace or contradict it.

## Ratification Status of Foundation Decisions

The owner approved the 2026-11-28 synthesis including DR-04 through DR-23 (docs/research/11 §2). On 2026-12-12 the owner superseded its foreign dependency choices. [N1](../../../.kiro/specs/sweet-api-framework/native-migration.md) identifies the affected decisions and lists the remaining implementation work.

| Decision | Recommendation (evidence) | Status |
|---|---|---|
| Original toolchain pin migration (see Principle I for the current lock) | Switch pixi.toml from max-nightly `0.26.3.0.dev...` to stable `conda.modular.com/max`, `mojo = ">=1.2.0,<1.3.0"`; make pixi.toml the single source of truth (docs/research/01 §1.3, §5.2) | **RATIFIED (owner, 2026-11-28 — DR-01)** |
| Flare foundation | Option C — do NOT adopt Flare as sweet's V1 foundation; formalize Flare as design-study reference + scheduled re-evaluation trigger for V2 H2/H3/QUIC (docs/research/07 §1) | **RATIFIED (owner, 2026-11-28 — DR-02)** |
| Gateway / composition | No-go for V1; go-items = comptime OpenAPI/JSON-Schema from ONE metadata source + optional V2 reverse-proxy capability (docs/research/08a §3.4) | **RATIFIED (owner, 2026-11-28 — DR-03)** |
| Memory architecture | sweet-memory spec: one Arena primitive, four tiers, INV-M1..M8, LSA non-goal (docs/research/02 §3) | **RATIFIED as spec** — `.kiro/specs/sweet-memory/` (formal merge 2026-11-28) |
| Observability M/T spec | sweet-observability spec: M1–M10 + T1–T9 supersede master Req 24 (docs/research/05 §3.2) | **RATIFIED as spec** — `.kiro/specs/sweet-observability/` (formal merge 2026-11-28) |

## Development Workflow

All changes follow systematic debugging when issues arise. Features are validated through the testing strategies of Principle XI before completion. Significant feature additions undergo an explicit planning phase (research → evidence → plan) before implementation code is written — the charter's workflow preference (research first; never `/speckit.plan` on complex systems features before the technical analysis is done). Spec Kit artifacts for a feature MUST cite which research reports were consulted; a feature plan that names no evidence sources is incomplete.

## Governance

This constitution supersedes all other process documentation for Spec Kit artifact generation; sweet's research findings and `.kiro` specs supersede generic Spec Kit defaults per Principle IX. Amendments require: (a) written rationale anchored in evidence, (b) a version bump following semantic versioning — MAJOR for principle removals/redefinitions or incompatible governance changes, MINOR for new principles or materially expanded guidance, PATCH for clarifications, (c) an updated Sync Impact Report comment, and (d) propagation to the dependent templates (spec/plan/tasks/checklist). Compliance is verified through `/speckit.analyze` (constitution conflicts are CRITICAL), code review, and the CI gates of Principles III/IV/XI. Any exception MUST be explicitly documented in the artifact that claims it, with its evidence.

## Amendment History

| Version | Date | Change |
|---|---|---|
| 1.0.0 | 2026-06-29 | Initial ratification. Five generic principles (Code Quality, Testing Standards, UX Consistency, Performance, Simplicity/YAGNI); generic Technology Standards; Development Workflow; Governance. |
| 2.0.0 | 2026-11-28 | Sweet-specific rewrite per owner charter (docs/research/00 Part 4) and research program R1–R8b: 12 principles encoding the memory law (INV-M), variance-first measurement (3% stdev gate), observability contracts (INV-L, M/T, CardinalityGuard), verified-toolchain vocabulary, near-zero dependency bar, protocol-first/borrow-behind-traits, evidence-anchored precedence over generic Spec Kit defaults. Added Technology & Dependency Standards, Spec Kit Integration & Artifact Governance (mandated artifact sections), Ratification Status (pin migration, Flare verdict pending). Templates overridden under `sweet/.specify/templates/overrides/`; checklist template edited in place. Generic v1 principles evolved (not discarded) into X–XII. |
| 2.1.0 | 2026-11-28 | Added principle XIII (Release & Compatibility Policy) per stress-test D6, owner-ratified 2026-11-28: 0.x breaking changes allowed but mandatory per-release changelog + migration notes + upgrade guide; sweet↔Mojo pin matrix part of every release (pointer: docs/supported-environments.md §2); 1.0 contract pre-declared (SemVer, additive-only public API, deprecation windows before removal). MINOR bump per Governance rule (new principle, no principle redefined or removed); no template propagation required. |
| 3.0.0 | 2026-12-12 | Owner decision N1 replaces the dependency exceptions in VII and the foreign fallback rule in VIII. The plan template now requires a dependency audit. |
| 3.1.0 | 2026-12-12 | Added Principle XIV under the owner's AX decision. Integrated agent experience gates in all four artifact templates and the framework architecture. |
| 3.2.0 | 2026-12-13 | Expanded Principle I with the owner's per-API marker requirement. Separated active design and formal work from held implementation in all four templates. |
| 3.2.1 | 2026-12-19 | Clarify which compiler to observe after the lock changed in `1109985`. Keep historical evidence tied to its compiler and retain the per-API hold. |

**Version**: 3.2.1 | **Ratified**: 2026-06-29 | **Last Amended**: 2026-12-19
