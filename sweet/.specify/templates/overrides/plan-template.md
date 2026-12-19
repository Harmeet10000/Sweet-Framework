# Implementation Plan: [FEATURE]

**Branch**: `[###-feature-name]` | **Date**: [DATE] | **Spec**: [link]

**Input**: Feature specification from `/specs/[###-feature-name]/spec.md`

**Note**: This template is filled in by the `/speckit.plan` command. See `.specify/templates/overrides/plan-template.md` for the execution workflow.

<!--
  SWEET OVERRIDE (constitution v2.0.0): extends the core plan-template with
  sweet-mandated design sections. The plan is where implementation reality is
  decided — memory ownership, allocation strategy, interactions, and
  measurement are MANDATORY here (constitution Principles II–IV, IX). All code
  sketches MUST use verified Mojo 1.x vocabulary (Principle I).
-->

## Summary

[Extract from feature spec: primary requirement + technical approach from research]

## Technical Context

<!--
  ACTION REQUIRED: Replace the content in this section with the technical details
  for the project. The structure here is presented in advisory capacity to guide
  the iteration process.
-->

**Language/Version**: [State the range from pixi.toml and the locked compiler version and build. Identify evidence collected on another compiler and record S1 status separately under Principle I.]

**S1 admission** — [For every required Modular API including members, implicit
operations and transitive dependencies, list target, marker URL, version and lock
compatibility. Include language evidence and warning scan. Missing evidence holds
implementation. Specify independent design and formal work.]

**Primary Dependencies**: [Mojo modules, pinned standard APIs, required toolchain support and private OS calls by target. List verification tools separately. Cite N1 in .kiro/specs/sweet-api-framework/native-migration.md.]

**Storage**: [if applicable, e.g., PostgreSQL via native Mojo wire protocol (docs/research/03 A5) or N/A]

**Testing**: [e.g., property tests + fault injection + allocation-counting harness + variance-gated benchmarks (Principle XI) or NEEDS CLARIFICATION]

**Target Platform**: [e.g., Linux epoll baseline and any optional direct io_uring operations with their feature probes]

**Project Type**: [e.g., Mojo library/framework module within src/sweet/]

**Performance Goals**: [domain-specific with numbers — e.g., 0 heap allocs/request, p99 ≤ X µs on the reference workload; constitution Principle III]

**Constraints**: [domain-specific — e.g., RSS within budget formula ±10% under saturating load; 3% stdev gate on any published number]

**Scale/Scope**: [domain-specific, e.g., C connections/core, W requests in flight/core]

## Architectural review handoff

Link the specification’s five answers for each affected contract. Resolve open
questions before finalizing that contract. If a design choice changes an answer,
update the owning specification and identify affected evidence.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design. `/speckit.analyze` treats violations of NON-NEGOTIABLE principles as CRITICAL.*

- [ ] **I. Verified Toolchain**: Does the plan target the verified Mojo version and use current 1.x vocabulary (def, (imm)/mut/var/out/deinit/ref, Pointer, StringSpan, alloc(Layout))? Does every implementation task have complete S1 evidence? Are blocked tasks excluded from active work?
- [ ] **II. Memory Ownership (NON-NEGOTIABLE)**: Does every new value have an owner, tier, free point, and error/cancellation path? Are INV-M1..M8 respected (allocation core == free core; no cross-core pointers; SQE liveness; view scoping)?
- [ ] **III. Performance & Allocation Budgets (NON-NEGOTIABLE)**: Are allocation/latency/memory budgets stated with numbers, workload, and measurement method?
- [ ] **IV. Variance-First Measurement**: Does the measurement plan meet A8b-8 rules (per-op timing, ≥10^5 ops or calibrated-peak rounds, median + variance + p99.999, 3% stdev gate)? Are hello-world benchmarks absent?
- [ ] **V. Observability (NON-NEGOTIABLE)**: Do new operations conform to INV-L1..L6 / M1–M10 / T1–T9 contracts? CardinalityGuard-valid labels? Subscriber-gated heavy tiers?
- [ ] **VI. Explicit Control**: Are new automatic behaviors exposed as named knobs with standing metrics? Any hidden allocation path or ambient state?
- [ ] **VII. Mojo Runtime and Libraries (NON-NEGOTIABLE)**: Are all features and fallbacks Mojo? Enumerate OS calls and show how the N1 clean build, static link, dynamic load and subprocess checks detect forbidden dependencies.
- [ ] **VIII. Protocol-Level Performance and Mojo Fallbacks**: Which Mojo baseline defines correctness? Which tests and measured gates admit an optimization?
- [ ] **IX. Evidence-Anchored**: Does every non-trivial decision cite .kiro specs or docs/research? Are pending ratifications labeled?
- [ ] **X–XII. Quality / Verification / Simplicity**: Explicit typing and seams? Property/fault-injection tests on error and cancellation paths? Simplest solution that meets the requirement?

- [ ] **XIV. Agentic Experience** Does the plan identify offline queries, safe repairs,
  affected verification, measured context cost and runtime isolation for each changed public workflow?

## Project Structure

### Documentation (this feature)

```text
specs/[###-feature]/
├── plan.md              # This file (/speckit.plan command output)
├── research.md          # Phase 0 output (/speckit.plan command)
├── data-model.md        # Phase 1 output (/speckit.plan command)
├── quickstart.md        # Phase 1 output (/speckit.plan command)
├── contracts/           # Phase 1 output (/speckit.plan command)
└── tasks.md             # Phase 2 output (/speckit.tasks command - NOT created by /speckit.plan)
```

### Source Code (repository root)
<!--
  ACTION REQUIRED: Replace the placeholder tree below with the concrete layout
  for this feature. Sweet is a pixi-managed Mojo project: modules live under
  src/sweet/ (reactor, http, server, client, orm, memory, logging, ...).
-->

```text
src/sweet/
├── platform/            # private Mojo OS adapters where needed
└── [module-area]/       # e.g., reactor/ http/ server/ client/ orm/ memory/ logging/
    └── [new files for this feature]
tests/                   # or sweet's established test layout
└── [property tests, fault-injection tests, allocation-counting harness, dependency audit]
```

**Structure Decision**: [Document the selected structure and reference the real
directories captured above]

## Memory Ownership & Lifetime Plan *(mandatory)*

<!--
  ACTION REQUIRED (constitution Principle II): the design-level ownership table.
  Reuse the shape of docs/research/02 §3.2 (normative ownership table). Include
  a diagram (ASCII) of lifetime tiers when the feature introduces new lifetime
  boundaries. Every row MUST define the error/cancellation path — identical
  completion path (INV-M7) or explicit justification.
-->

| Object / value | Owner | Allocated from | Freed when | Error / cancel path | INV |
|---|---|---|---|---|---|
| [...] | [component + core] | [tier/pool] | [event] | [path] | [M1..M8] |

**Lifetime diagram** (when new tiers/boundaries are introduced):
```text
[core] → [pool] → [arena tier] → [views/copies out]  # with reset/return arrows
```

## Allocation & Zero-Copy Strategy *(mandatory)*

<!--
  ACTION REQUIRED (constitution Principle III): the hot-path allocation plan.
-->

- **Hot-path allocation budget**: [number + justification; target 0 heap per request; exceptions measured]
- **Tier placement**: [which tier each allocation site uses; any new pool/ring sized from which constants]
- **Zero-copy points and their scopes**: [where views are produced, their epoch/scope, where copy-out happens — INV-M5]
- **Budget formula delta**: [how worst-case RSS changes; every new counter named]
- **Debug-build checks**: [canaries / poisoning / epoch checks this feature relies on; release cost = zero]

## Component Interactions *(mandatory when the feature spans subsystems)*

<!--
  ACTION REQUIRED: ORM × HTTP transport × logger × allocators × reactor.
  State the data flow across each boundary with ownership (model:
  docs/research/02 §2.3 hop table). Include the logger boundary whenever the
  feature emits records — slots own copied dynamic bytes, INV-L1/L2 apply.
-->

| Boundary | What flows | Ownership semantics | Freed when | Invariant |
|---|---|---|---|---|
| [e.g., HTTP parse → router] | [views + match result] | [views borrow read buffer; match result in request arena] | [request end] | [INV-M5] |
| [e.g., any component → logger] | [NDJSON record] | [slot owns copied dynamic bytes] | [slot reused after flusher consumes] | [INV-L1/L2/L3] |

## Performance Targets & Measurement Method *(mandatory)*

<!--
  ACTION REQUIRED (constitution Principles III/IV): concrete targets + method.
-->

- **Targets**: [latency p50/p99, throughput, memory-under-load — numbers tied to the spec's PT-* items]
- **Workload**: [reference workload definition; realistic mixed workload included — hello-world results are non-decisional]
- **Harness**: [per A8b-8: per-op timing with full delivery semantics; ≥10^5 ops or calibrated-peak wrk2 rounds; report median AND variance (stdev %) AND percentiles to p99.999; 3% stdev publication gate; provenance isolated, one variable per comparison]
- **Regression gates**: [allocation-counting harness; variance gate; two-point memory-growth ratio for streaming paths]

## Agent experience *(Principle XIV)*

See `.kiro/specs/sweet-agent-experience/requirements.md`.

Trace declaration to runtime and offline outputs. Name graph invalidation and conservative
fallback, editor parity, diagnostics, proposed edits and replay boundaries as applicable.
Define the no-added-runtime-work test and evaluation controls. Link the impacted obligations.

## Evidence Citations *(mandatory)*

<!--
  ACTION REQUIRED (constitution Principle IX): decisions trace to evidence.
-->

| Decision | Evidence | Alternatives considered (with citations) |
|---|---|---|
| [...] | [.kiro/specs/... §N or docs/research/NN §N] | [...] |

**Pending ratifications referenced**: [list with PENDING RATIFICATION label, or "none"]

## Complexity Tracking

> **Fill ONLY if Constitution Check has violations that must be justified**

| Violation | Why Needed | Simpler Alternative Rejected Because |
|-----------|------------|-------------------------------------|
| [e.g., extra allocation tier] | [current need] | [why existing tiers insufficient] |
