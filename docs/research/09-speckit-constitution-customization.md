# R9 — Spec Kit Constitution & Template Customization

**Research task:** R9 of the sweet research series — the one task with WRITE access, limited strictly to the existing Spec Kit scaffolding (`sweet/.specify/**`) plus this report.
**Date:** 2026-11-28.
**Binding input:** Owner charter Part 4 (`docs/research/00-owner-directives-platformatic-speckit.md`): customize constitution, templates, and quality gates to sweet's conventions **before** generating artifacts; evolve, never discard; `.kiro/` remains source of truth; research + project conventions take precedence over generic Spec Kit defaults.
**Method:** Read the full existing scaffolding (constitution v1.0.0, all five core templates, all eleven `.pi/prompts` speckit prompts, `scripts/bash/` template-resolution code, extensions/workflows config) and all evidence reports R1–R8b; then evolved the constitution in place and added template overrides using the scaffolding's own override mechanism. No `specify init` was run. Nothing outside `sweet/.specify/**` and this report was modified; `.kiro/`, `src/`, `.pi/`, and root config files are untouched (verified via `git status` before/after — pre-existing dirt only: modified `vendor/llhttp` submodule and untracked `.agents/`, `docs/research/`, `pyproject.toml`, etc., all predating this task).

---

## 1. Environment check (charter Part 4, Setup step 1–2)

| Check | Result |
|---|---|
| `command -v specify` / `specify-cli` | Not on PATH. A **dangling symlink** `~/.local/bin/specify → ~/.local/share/uv/tools/specify-cli/bin/specify` existed from the original 2026-06-29 scaffolding session (the uv tool env no longer existed). |
| `uv tool list` | graphifyy, parallel-web-tools, ruff, ty — no specify-cli. |
| Repair | `uv tool install specify-cli --from git+https://github.com/github/spec-kit.git --force` (charter's preferred method, per https://github.com/github/spec-kit). First attempt without `--force` failed with "Executable already exists: specify" (the dangling symlink); `--force` succeeded. |
| Result | **`specify 1.4.6.dev0` installed and working.** No `specify init` or any scaffolding-touching command was run. |

The customization itself was file editing and did not depend on the CLI, but the CLI is now available for the owner's first `/speckit.constitution` / `/speckit.specify` cycle.

## 2. How the scaffolding consumes templates (contract analysis — done FIRST, per task)

The template-resolution stack in `sweet/.specify/scripts/bash/common.sh` (`resolve_template`, lines 316–397) resolves, in priority order:

1. **`.specify/templates/overrides/<name>.md`** ← highest priority
2. `.specify/presets/<id>/templates/` (none installed)
3. `.specify/extensions/<id>/templates/` (only `agent-context`, no templates)
4. `.specify/templates/` (core)

Per-prompt consumption (verified by reading each prompt in `sweet/.pi/prompts/`):

| Template | Resolved by | Mechanism | Override-compatible? |
|---|---|---|---|
| `spec-template` | `create-new-feature.sh` (via `/speckit.specify` flow) | `resolve_template "spec-template"` → copied to `specs/<dir>/spec.md` as the starting point; prompt fills it preserving section order/headings | **Yes** — full-file override wins |
| `plan-template` | `setup-plan.sh --json` (via `/speckit.plan`) | `resolve_template "plan-template"` → copied to `IMPL_PLAN`; prompt follows its structure, fills Technical Context + Constitution Check, gates on constitution | **Yes** |
| `tasks-template` | `setup-tasks.sh --json` (via `/speckit.tasks`) | `resolve_template "tasks-template"`; setup-tasks.sh's own error message explicitly recommends "Add an override at `.specify/templates/overrides/tasks-template.md`" | **Yes** (and format validated: `- [ ] T### [P?] [US?] Desc with file path`; phases Setup → Foundational → per-story → Polish) |
| `checklist-template` | `/speckit.checklist` prompt **hardcodes** `.specify/templates/checklist-template.md` ("Structure Reference … canonical template") | Not resolved through the overrides stack | **No** — edited **in place** instead (minimal prompt-relevant adaptation, noted in §5) |
| constitution | `/speckit.constitution` prompt operates directly on `.specify/memory/constitution.md` | Placeholder-driven flow; expects Sync Impact Report comment; semver bump rules; `/speckit.analyze` treats constitution MUSTs as CRITICAL gates and extracts "principle names and MUST/SHOULD normative statements" | Edited in place (that is the intended file) |

Decision: **overrides for spec/plan/tasks** (preserves upstream core templates — "evolve, never discard" — and survives future spec-kit core-template updates; the override layer is visible as a deliberate project customization), **in-place edit for the checklist template** (forced by the prompt's hardcoded path) and for the constitution.

## 3. Constitution v1.0.0 → v2.0.0 (what changed and why)

File: `sweet/.specify/memory/constitution.md`. The v1.0.0 (2026-06-29) constitution was generic quality/testing/perf boilerplate (Core Web Vitals, package.json dependency rules) with no sweet content. It was **rewritten to v2.0.0 (MAJOR bump — principle redefinitions/removals require MAJOR under the constitution's own semver rule and the speckit.constitution prompt's versioning rules)**, with:

- **Amendment history preserved**: a new Amendment History table records v1.0.0 and v2.0.0 with dates and change summaries; the footer keeps Ratified 2026-06-29, Last Amended 2026-11-28.
- **Sync Impact Report** prepended as the HTML comment the `/speckit.constitution` prompt requires, mapping every old principle to its v2 disposition and listing template updates and follow-up TODOs (the two pending ratifications).
- **Generic principles evolved, not discarded**: v1's I (Code Quality) → X (Code Quality & Debuggability); II (Testing/evidence-before-assertions) → XI (Verification & Testing Standards, extended with property tests, fault injection, allocation-counting CI gate); III (UX Consistency — Core-Web-Vitals language wrong for a Mojo backend framework) → folded into XII (Simplicity, YAGNI & Interface Consistency); IV (Performance) → absorbed by the far stronger III; V (YAGNI) → merged into XII.

### The 12 principles (v2.0.0)

| # | Principle | Encoded content (source) |
|---|---|---|
| I | Verified Toolchain & Current Vocabulary | Mojo 1.2.0 stable verified (R1); current 1.x spellings (`def`, `(imm)/mut/var/out/deinit/ref`, `Pointer`, immutable `StringSpan`, `alloc(Layout)`, `Array`, `length`); stale 0.26-era spellings banned; experimental guarantees labeled version-dependent; pin migration labeled pending |
| II | Explicit Memory Ownership (NON-NEGOTIABLE) | The memory law: ownership/lifetime contracts mandatory in every artifact; INV-M1..M8 verbatim (allocation core == free core; one resetter = reactor request runner; no cross-core pointers; SQE liveness; view scoping; no hidden heap; reset completeness; bounded memory); Arena tiers + per-core pools; LSA and SMP-destructor non-goals (R2) |
| III | Performance & Allocation Budgets (NON-NEGOTIABLE) | Hot-path allocation budget (0 heap/request target), latency median+p99 under sustained load, worst-case RSS via the budget formula `cores × (C×conn_state + ring_depth×slot + block_pool×block + W×request_cap)`, measurement method mandatory; claim-without-number = defect (R2 §1.2, §2.7) |
| IV | Variance-First Measurement Discipline | A8b-8 rules: per-op timing with delivery semantics, ≥10^5 ops or calibrated-peak wrk2, median AND variance AND p99.999, **3% stdev publication gate**, one-variable isolation, no cross-machine ratios, **hello-world microbenchmarks banned as decision inputs** (R8b §3.4, R7 harness; R8b F-L4 variance story; F-L5 two-point growth ratio) |
| V | Observability by Default (NON-NEGOTIABLE) | INV-L1..L6 (R5 §3.1), metrics M1–M10 with per-core cells + CardinalityGuard + instance-ids-as-merge-keys (R5 §3.2; R8a T9 counter-example), tracing T1–T9 with explicit `RequestContext` propagation and log↔trace correlation; subscriber-gated heavy tiers (R8b F-L6) |
| VI | Explicit Control Over Runtime Magic | Every automatic behavior = named knob + standing metric; no ambient per-request state; no string-keyed runtime DI on the request path (comptime mandatory, boot registry drained); systems-level debuggable over framework magic (R8a T2/T6, §3.3; R8b principle 9) |
| VII | Near-Zero Dependencies for Core Clients | Honest "near-zero" bar: stdlib-only architecture, exceptions only per measured hot spot behind one seam (R8b principle-4 verdict — kafka CRC32C precedent); vendored-C list pinned + auditable |
| VIII | Protocol-Level Performance First; Borrow Behind Traits | Wire protocol before abstraction; pipelining = bounded-in-flight queue discipline with per-unit error boundaries; write coalescing = scheduled flush with coalescing-ratio metric; V1 llhttp behind `trait HttpParser`, V2 SIMD gated on differential fuzz + ≥10% measured win; HTTP/1.1 pipelining opt-in default-off; defensive correlation checks (R8b F-L1/F-L2/F-L8; R4 F1/F2) |
| IX | Evidence-Anchored Decisions & Research Precedence | Every claim cites `.kiro/specs/` or `docs/research/` (number + section); `[measured]/[est.]/[design]` labels; research + `.kiro` supersede generic Spec Kit defaults; artifacts are DRAFTS pending review; pending ratifications must stay labeled; charter Part 4 encoded |
| X | Code Quality & Debuggability | Evolved v1-I + explicit seams for unsafe constructs (`sweet.memory` single import point), named invariants, admin-surface diagnosability |
| XI | Verification & Testing Standards | Evolved v1-II + property tests, fault injection on error/cancel paths, allocation-counting CI gate, variance-gated benchmarks, debug canary/poison/epoch checks with zero release cost (R2 §2.6/§3.4) |
| XII | Simplicity, YAGNI & Interface Consistency | Evolved v1-III/V + one-metadata-source generated surfaces, established handler-signature and Result-error conventions |

New sections: **Technology & Dependency Standards** (single-source-of-truth pins, vendored-C list, pixi/uv packaging, kernel-version gates), **Spec Kit Integration & Artifact Governance** (mandated artifact sections, precedence rule, drafts-not-deliverables, workflow order, preserve-existing-work), **Ratification Status of Foundation Decisions** (table: pin migration PENDING, Flare Option C PENDING, memory + M/T specs encoded as binding design input with formal `.kiro` merge pending), and **Amendment History**.

### Mapping table — constitution principle → supporting research report

| Constitution principle | Primary evidence | Supporting |
|---|---|---|
| I. Verified Toolchain | `docs/research/01-mojo-toolchain-verification.md` (§1.2 timeline, §1.3 pin rec, §3 spec-refinement) | R3 F7 (stale vocabulary in specs makes agents write deprecated code) |
| II. Memory Ownership | `docs/research/02-memory-architecture.md` (§1.2 five decisions, §3.2 ownership table, §3.3 INV-M1..M8, §2.4–2.5 LSA/SMP verdicts) | R3 A1/A2 (hydration/identity-map lifetimes), R7 §1.2 (memory law decisive vs Flare), R5 F3 (arena-dies-before-drain) |
| III. Perf & Allocation Budgets | `docs/research/02` (§1.2 hot-path budget, §2.7 budget equation) | R8a A1/A2/A4 (allocation anti-patterns), R5 F1 |
| IV. Variance-First Measurement | `docs/research/08b` (§3.4 A8b-8, F-L4, F-L5, §4 principles 3/5) | `docs/research/07` (calibrated-peak harness verdict) |
| V. Observability | `docs/research/05` (§3.1 INV-L1..L6, §3.2 M1–M10/T1–T9, CardinalityGuard) | R8a T9/T10, §3.6; R8b F-L6 (subscriber-gated) |
| VI. Explicit Control | `docs/research/08a` (T2/T6, §3.3 DI, §1.2 anti-patterns A1–A5) | R8b §4 principle 9; R5 F7 (explicit trace context) |
| VII. Near-Zero Dependencies | `docs/research/08b` (§4 principle 4 verdict) | R4 F1 (borrow llhttp/pico precedents); roadmap borrow list |
| VIII. Protocol-First / Borrow-Behind-Traits | `docs/research/08b` (F-L1, F-L2, F-L8, §4 principles 1–2) | `docs/research/04` (F1 parser verdict, F2 pipelining, F8 io_uring gates) |
| IX. Evidence & Precedence | `docs/research/00` Part 4 (binding charter) | R7 (pending-ratification discipline), R1 §1.1 (claim verification method) |
| X–XII. Quality / Verification / Simplicity | v1.0.0 constitution (evolved) | R2 §2.6 (debug canaries), R3 (property-test tagging), R8b §3.4.7 (committed reproducible harness) |

## 4. Template changes (what each forces)

All three overrides are complete standalone templates (the resolution mechanism is full-file replacement by path priority), structurally compatible with the prompts (section order/heading preservation, phase structure, checklist task format all kept).

**`sweet/.specify/templates/overrides/spec-template.md`** (new) — spec artifacts now force:
- **Memory Ownership & Lifetime Requirements** (mandatory for runtime-touching features): ownership table with owner/tier/freed-when/error-cancel-path columns + view-discipline statement (INV-M5). Framed at the requirement level ("who owns what, when freed, what happens on cancel"), keeping the prompt's WHAT-not-HOW contract intact — ownership semantics are behavioral contracts, not implementation choices.
- **Allocation & Zero-Copy Requirements** (mandatory): hot-path allocation budget, zero-copy points and scopes, budget-formula deltas.
- **Component Interaction Requirements** (mandatory when spanning subsystems): ORM × HTTP × logger × allocators boundaries with ownership per hop (modeled on R2 §2.3).
- **Performance Targets & Measurement** (mandatory): PT-numbered targets tied to a workload + A8b-8 measurement method.
- **Evidence Citations** (mandatory): claim → evidence table, reports-consulted list, pending-ratification references.
- Replaced the generic UX/Core-Web-Vitals NFR block with sweet NFR-001..005 (memory, allocation, latency/memory-under-load, observability, testing) aligned to constitution principles; added a sweet-specific edge-case hint (arena exhaustion, cancellation, cross-core handoff).

**`sweet/.specify/templates/overrides/plan-template.md`** (new) — plans now force:
- Technical Context pre-anchored to the verified toolchain (Principle I wording) and sweet's actual dependency/seam structure.
- **Constitution Check gate rewritten** from 5 generic boxes to the 12 sweet principles (NON-NEGOTIABLE ones marked; `/speckit.analyze` consumes this as CRITICAL gate material).
- **Memory Ownership & Lifetime Plan** (design-level ownership table in R2 §3.2 shape + lifetime diagram), **Allocation & Zero-Copy Strategy** (budget, tier placement, zero-copy scopes, budget-formula delta, debug checks), **Component Interactions** (boundary/ownership table incl. the logger boundary), **Performance Targets & Measurement Method** (A8b-8 harness + regression gates), **Evidence Citations** (decision → evidence → alternatives table).
- Project Structure defaults switched from generic web/mobile options to sweet's `src/sweet/` module layout (kept the replace-with-real-paths contract).

**`sweet/.specify/templates/overrides/tasks-template.md`** (new) — task lists now force:
- Foundational phase includes memory-infrastructure wiring (arenas/pools/budget constants per plan) and observability infrastructure (INV-L/M/T) tasks.
- Each runtime-touching user-story phase includes: fault-injection/property test tasks on error/cancellation paths, an observability task (ring-slot logging, per-core metrics, trace fields), and **Memory & Ownership Verification tasks** (ownership-table conformance, INV-M2/M7, INV-M3/M5 checks).
- Polish phase includes the sweet regression gates: allocation-counting harness run, variance-gated benchmark validation, evidence-citation verification.
- Notes' Constitution Alignment block rewritten to the sweet principles. Format and phase structure unchanged (validated by the tasks prompt).

**`sweet/.specify/templates/checklist-template.md`** (edited in place) — kept the canonical title/meta/`##` category/`CHK###` format the checklist prompt requires, and added six sweet scaffolding categories the prompt's focus-mapping can select: Memory Ownership & Lifetime (II), Allocation & Zero-Copy (III), Performance Targets & Measurement (III/IV), Observability Coverage (V), Evidence & Citation Integrity (IX), Toolchain Vocabulary Currency (I). A header comment documents why this file (and not an override) is the customization point.

## 5. Prompt-contract compatibility notes (constraint: "adapt minimally and note it")

1. **Checklist override limitation**: `/speckit.checklist` hardcodes the core template path, so the checklist changes had to be in-place rather than under `overrides/`. Risk: a future spec-kit update that rewrites the core checklist template would need the sweet categories re-applied. Flagged in the file's header comment and here.
2. **Spec "no implementation details" tension**: the `/speckit.specify` prompt's embedded quality checklist includes "No implementation details (languages, frameworks, APIs)". The new spec sections are framed as requirement-level behavioral contracts (owner, tier, freed-when, budget numbers, measurement method) — these are WHAT-level guarantees for a systems framework — while types/structures/algorithms remain plan-level. The template carries an explicit framing note so a future `/speckit.specify` run interprets the sections correctly. Residual risk is low; `/speckit.analyze` treats *missing* mandated sections as the CRITICAL failure mode (per the constitution), which dominates the generic quality item.
3. **Constitution placeholder flow**: the `/speckit.constitution` prompt assumes a placeholder-driven template; our v2.0.0 is fully concrete (no bracket tokens). This is the intended end-state of that flow (step 3 of the prompt: "Replace every placeholder with concrete text"); a future amendment run will operate on the concrete text with the Sync Impact Report flow intact.
4. **`AGENTS.md` plan-reference markers**: untouched (the `<!-- SPECKIT START/END -->` block is written by the plan-time agent-context hook, not by this task).

## 6. Open questions / items needing the owner

| # | Item | Status | Pointer |
|---|---|---|---|
| 1 | **Pin migration ratification** — pixi.toml nightly → stable `conda.modular.com/max`, `mojo = ">=1.2.0,<1.3.0"`; pixi.toml as single source of truth | Constitution encodes it as RECOMMENDED / PENDING RATIFICATION; artifacts must reflect pending state. **Observation (2026-11-28, during this task's session):** the working tree now contains an uncommitted diff applying exactly this migration to `pixi.toml`, `README.md`, and `pixi.lock` — made by the owner or a concurrent agent, NOT by R9 (outside R9's write scope; R9 verified it touched neither file). The files being edited is not ratification; the owner should confirm (and commit) formally. | R1 §1.3, §5.1–5.2; constitution Ratification Status table; Sync Impact TODO(PIN-MIGRATION) |
| 2 | **Flare verdict ratification** — Option C (do-not-adopt for V1; design-study reference + re-evaluation trigger for V2) | Encoded as PENDING RATIFICATION, not settled policy | R7 §1; constitution Ratification Status table; Sync Impact TODO(FLARE-VERDICT) |
| 3 | Formal `.kiro` merges — sweet-memory spec (R2 §3) and sweet-observability spec (R5 §3.2) exist only as merge-ready drafts in docs/research | Constitution marks them binding design inputs; actual `.kiro` spec creation is outside R9's write scope (R9 may write only under `sweet/.specify/**` + this report) | Constitution Ratification Status table |
| 4 | Checklist-override gap — if the owner ever re-runs `specify init`/upgrades spec-kit, verify the core checklist template still carries the sweet categories (or move the categories into a customized checklist prompt if the project later forks `.pi/prompts/`, which R9 deliberately did not touch) | Monitoring item | §5 note 1 |
| 5 | CLI provenance — `specify` 1.4.6.dev0 installed via `uv tool install --from git+...`; pin/exact-version policy for the CLI is the owner's call (the repo's `init-options.json` records `speckit_version 0.11.10.dev0` from scaffolding time) | Informational | §1 |

## 7. Suggested next Spec Kit commands (once the owner approves the pending items)

1. **`/speckit.constitution`** — a no-op verification pass: run it with "no changes" input to let the prompt's validation loop (no bracket tokens, version/date format, Sync Impact Report consistency) confirm v2.0.0 round-trips through its own tooling. Any diff it proposes should be reviewed against this report.
2. **Toolchain spike first** (charter workflow rule): land the ratified pin migration (pixi.toml + pyproject.toml + README in one pass, R1 §1.3), run `pixi lock && pixi run mojo --version`, then R1 §5.3's `@stable` audit and R2 E2's misuse-program probe. **Do not** start `/speckit.specify` on complex systems features before this.
3. **First supervised cycle on a bounded feature** (proves the templates without risking a complex-systems feature): `/speckit.specify` on a small runtime-touching feature (e.g., a config-exposed knob with a standing metric — Principle VI-shaped), review the generated spec for the five mandated sections, then `/speckit.clarify` if needed, `/speckit.plan`, deep review against the research reports, `/speckit.tasks`, `/speckit.analyze` (expect the constitution gate to check the new mandated sections), and only then `/speckit.implement`.
4. **Then the heavy systems features** (reactor, arena, ORM amendments) via the same pipeline, with `/speckit.plan` Phase 0 research dispatches explicitly pointed at `docs/research/01–08b` so Phase 0 consolidates instead of re-deriving.
5. **Ratification follow-through**: after owner decisions on items 1–2, a PATCH/MINOR constitution amendment flips the two PENDING labels to ratified (and the Sync Impact Report TODOs are cleared).

## 8. Files written by this task (complete list)

| File | Action |
|---|---|
| `sweet/.specify/memory/constitution.md` | Rewritten v1.0.0 → v2.0.0 (history preserved, Sync Impact Report prepended) |
| `sweet/.specify/templates/overrides/spec-template.md` | Created (override; full-file) |
| `sweet/.specify/templates/overrides/plan-template.md` | Created (override; full-file) |
| `sweet/.specify/templates/overrides/tasks-template.md` | Created (override; full-file) |
| `sweet/.specify/templates/checklist-template.md` | Edited in place (sweet categories + provenance comment) |
| `docs/research/09-speckit-constitution-customization.md` | Created (this report) |

Nothing else was created or modified. Core templates under `sweet/.specify/templates/` (other than the checklist), all scripts, all `.pi/` prompts, `extensions.yml`, workflows, `.kiro/`, and `src/` are untouched.

---

*Report ends. External access this date: github.com/github/spec-kit (CLI install only). No files outside the six listed above were touched.*
