# OKF -> Sweet spec intelligence swarm brief

Date: 2026-12-16
Owner: parent session (opencode/deepseek-v4.1-flash-free)
Workspace: `/home/harmeet/Desktop/Projects/sweet`
OKF bundle: `/home/harmeet/Desktop/OKF/knowledge` (read-only; do not modify)
Swarm output directory: `/home/harmeet/Desktop/Projects/sweet/docs/research/okf-swarm/`

## Goal

Mine the external OKF v0.2 bundle for engineering knowledge that can improve or create Sweet specifications. Produce evidence-grounded, implementable spec deltas and spec candidates. Also create a reusable skill from the Bun "Rewriting Bun in Rust" blog post and implement a repeatable review loop.

Sweet is a pure-Mojo API framework (Mojo `>=1.2.0,<1.3.0`) held from implementation by S1, with a large existing spec corpus under `.kiro/specs/`. Do not propose Python/C runtime dependencies (N1). Do not turn OKF historical notes into current operational instructions.

## Non-negotiable rules for every agent

1. Read your assigned OKF files and the relevant Sweet specs. Cite exact file paths (and section headings or line ranges where practical) for every substantive claim.
2. Distinguish: (a) verified/primary-source fact, (b) inference, (c) proposal, (d) open decision. Never present a proposal as an existing Sweet requirement.
3. Do not edit any existing Sweet spec, source file, or OKF file. Write only your own assigned output file under `docs/research/okf-swarm/` (the Bun skill agent may create only `.agents/skills/bun-rust-rewrite/` plus its own output note).
4. Do not invent IDs in a way that collides silently. If you propose requirement IDs, invariant IDs, or diagnostic codes, mark them as PROPOSED and note the owning spec whose ID space must be reconciled.
5. Respect Sweet ground truth:
   - Mojo 1.2 vocabulary: `def`, argument conventions `(imm)`/`mut`/`var`/`out`/`deinit`/`ref`, `StringSpan`, `Array`, `alloc(Layout)`. No `fn`, no `borrowed`/`inout`/`^`/`StringSlice`/`InlineArray` in new or amended text.
   - Pure-Mojo runtime/libraries (N1). Flare is design-study reference only (DR-02). Kernel 6.1+ only. S1 holds implementation pending `@stable` markers.
   - Existing owner specs: `sweet-api-framework` (master requirements/design/operation IR), `sweet-memory` (allocator/ownership), `sweet-server`, `sweet-http2`, `sweet-http3`, `sweet-http-client`, `sweet-websocket`, `sweet-sse`, `sweet-validator`, `sweet-auth`, `sweet-guard`, `sweet-state`, `sweet-resilience`, `sweet-scheduler`, `sweet-tasks`, `sweet-logger`, `sweet-observability`, `sweet-debugging`, `sweet-lifecycle`, `sweet-plugins`, `sweet-verification`, `sweet-simulation`, `sweet-static-analysis`, `sweet-agent-experience`, `sweet-agent-tooling`, `mojo-orm`.
6. Treat OKF `knowledge/revisions/` as superseding older notes when they conflict, and check `knowledge/systems/research-and-corrections.md`. Do not blindly import claims that OKF itself qualifies or corrects.
7. Findings must be actionable for spec drafting: current coverage -> gap/contradiction -> proposed delta/candidate spec -> acceptance tests/verification -> risk/decision.

## Required output shape (markdown)

- YAML front matter (type, title, description, tags, generated) or a short header with the same fields.
- Scope and sources inspected (path list).
- Executive verdict: `ADOPT | AMEND | NEW-SPEC | REJECT | OPEN` counts and the 3 highest-leverage findings.
- Findings table: ID, OKF source(s), Sweet target spec(s), current coverage, gap/contradiction, proposed change, evidence strength, priority.
- Detailed proposals: each with proposed requirement/invariant/test language and exact insertion target (file + section), marked PROPOSED.
- Rejection/quarantine list: OKF claims that should NOT be copied and why.
- Open decisions for the owner.
- An appendix "chosen-ones" with non-obvious systems insights a senior engineer would want hidden in the spec rationale (still cite sources).

Keep the output dense and useful; no filler. Aim for 250-500 lines unless the material genuinely needs more.

## Swarm themes and output files

| ID | Theme | Model | Output |
|---|---|---|---|
| 01 | Observable contracts, test contracts, engineering constraints, spec rigor | DeepSeek V4.1 | `01-contracts-and-tests-deepseek.md` |
| 02 | Transport, kernel boundary, zero-copy, latency under load | Muse Ember 1.1 | `02-transport-kernel-ember.md` |
| 03 | Ownership, memory lifetimes, pipelines, state | MiMo V2.6 | `03-memory-state-pipelines-mimo.md` |
| 04 | Auth, security, authorization across caches, agent tool trust | DeepSeek V4.1 | `04-auth-security-deepseek.md` |
| 05 | Observability, failure semantics, deployment skew, probes, durable effects | Muse Ember 1.1 | `05-observability-failures-ember.md` |
| 06 | Data, wire formats, events, queues, migrations, webhooks | MiMo V2.6 | `06-data-events-migrations-mimo.md` |
| 07 | Gap map + new spec candidates across the whole OKF bundle | DeepSeek V4.1 | `07-gap-map-new-specs-deepseek.md` |
| 08 | Bun "Rewriting Bun in Rust" blog scrape + reusable skill | Muse Ember 1.1 | `.agents/skills/bun-rust-rewrite/` + `08-bun-rust-skill.md` |
| 09 | Evidence quarantine, correction audit, adoption gates | MiMo V2.6 | `09-evidence-quarantine-mimo.md` |

A later synthesis pass will consolidate findings into spec drafts and run CodeRabbit + Greptile review. Do not do that synthesis inside your own file unless your brief explicitly says so.
