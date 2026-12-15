---
type: swarm-note
title: "08 — Bun in Rust scrape + reusable Sweet skill (bun-rust-rewrite)"
description: "Primary-source scrape of 'Rewriting Bun in Rust' (2026-07-08, jarred), corroborated against OKF Firecrawl capture and enhanced note; distilled into .agents/skills/bun-rust-rewrite/ with Sweet S1/verification adaptation."
tags: [bun, rust-rewrite, skill, adversarial-review, porting, s1, verification]
generated: 2026-12-16
agent: "08 (Muse Ember 1.1)"
status: complete
---

# 08 — Bun "Rewriting Bun in Rust" → Sweet skill

## Scope and sources inspected

- Primary (live-fetched via webfetch, corroborated by curl body match):
  `https://bun.com/blog/bun-in-rust` — metadata: title "Rewriting Bun in Rust",
  date `2026-07-08T16:00:00.000Z`, author `jarred`. Full notes:
  `.agents/skills/bun-rust-rewrite/reference/source-notes.md`.
- `/home/harmeet/Desktop/OKF/.firecrawl/bun-com-blog-bun-in-rust.md` — secondary
  capture; preserves widget-rendered content (adversarial-review transcripts, punchcard,
  CI burndown) that live markdown strips to `{% … /%}` markers.
- `/home/harmeet/Desktop/OKF/knowledge/enhanced/bun-in-rust.md` — OKF paraphrase
  (2026-10-03); faithful, compressing, no invented numbers found.
- Skill conventions: `.agents/skills/stress-test-plan/SKILL.md`,
  `.agents/skills/pstack-formal-verification/SKILL.md`, `.agents/skills/aha/SKILL.md`,
  `skills-lock.json` (local skills absent from lock; lock tracks only
  modular/skills imports — no lock entry created, per "do not modify any other file").
- Sweet ground truth for adaptation: `docs/research/okf-swarm/BRIEF.md`,
  `.kiro/specs/sweet-api-framework/mojo-stability.md` (S1),
  `.kiro/specs/sweet-verification/requirements.md`, `.opencode/AGENTS.md`.

## Executive verdict

Counts: **ADOPT 0 · AMEND 0 · NEW-SPEC 1 (this skill) · REJECT see quarantine · OPEN 3.**

Top 3 highest-leverage findings:

1. The transferable mechanism is not Rust or 64 agents — it is **queue decomposition
   with a language-independent oracle**: lifetimes → translation → compiler errors →
   crashes → local tests → CI per platform, each machine-checkable, humans governing
   guide/loop design (primary; inference marked in source-notes).
2. **Split-context adversarial review** (reviewer gets diff only, assumes wrong) caught
   3 published compile-clean bugs (async-close UAF, negative-timespec truncation,
   eager `unwrap_or` panic) — directly portable to Sweet spec/proof review.
3. **Fix-the-process, not the instance**: Bun's loop edits (ban `git stash`/slow
   commands, anti-stub rule, paragraph-comment rejection) are the highest-ROI moves
   and map cleanly onto Sweet's anti-pattern list (no `sorry`, no oracle-loosening).

## Files created

| Path | Contents |
|---|---|
| `.agents/skills/bun-rust-rewrite/SKILL.md` | Trigger + full loop: decision gate, prep (`PORTING.md`/`LIFETIMES.tsv` analogues), 3-file trial, 1+2+1 split-context roles, work queues to CI-green, 8-class regression sweep, token/cost honesty, anti-patterns |
| `.agents/skills/bun-rust-rewrite/reference/source-notes.md` | Dated/cited primary notes (2026-07-08, jarred), stats, 19-regression classes, OKF-vs-primary difference table; primary vs OKF-commentary separated |
| `.agents/skills/bun-rust-rewrite/reference/adapting-to-sweet.md` | Tactic→Sweet mapping under S1 hold, N1, Mojo 1.2 vocabulary, ASAP-destruction caveat, P-stack evidence contract, spec-to-implementation loop |
| `docs/research/okf-swarm/08-bun-rust-skill.md` | This note (only swarm file written) |

Skill style follows local convention: YAML frontmatter `name` + `description` with
triggers inline (cf. `stress-test-plan`, `pstack-formal-verification`); `reference/`
subdirectory precedent exists (`stress-test-plan/reference/concepts.md` via `ls`).

## Findings table

| ID | OKF/primary source | Sweet target | Current coverage | Gap/contradiction | Proposed change | Evidence | Priority |
|---|---|---|---|---|---|---|---|
| 08-F1 | Blog: prep guides (`PORTING.md`, `LIFETIMES.tsv`) adversarially reviewed before code | `sweet-memory`, owning specs per slice | Ownership rules exist in specs; no pre-code pattern/lifetime map artifact mandated | Bun shows guide conflicts become code conflicts at scale; Sweet has no equivalent pre-flight artifact | PROPOSED: require pattern+ownership map (with S1 admission column) before any admitted implementation slice; owner: synthesis pass decides home | Primary (blog) | High |
| 08-F2 | Blog: 1 implementer + ≥2 diff-only adversarial reviewers + 1 fixer | `sweet-agent-tooling`, `sweet-verification` | P-stack skill states mutation/control discipline; no mandated reviewer-context split | Author-context bias not addressed as a review-design rule | PROPOSED: split-context review rule for generated specs/proofs/code post-S1 | Primary (blog + 3 widget transcripts in Firecrawl capture) | High |
| 08-F3 | Blog: 19 regressions, mostly semantic-equivalence traps | `sweet-verification` | P-stack bug-class list (10 classes) covers analogous ground | Bun's concrete trap list (assert side-effects, eager/lazy, trunc/floor, odd-byte casts, bounds profiles, comptime-vs-runtime, placeholder constants, async-close) not enumerated in Sweet | PROPOSED: add trap sweep to verification checklist; no new IDs invented here | Primary (blog) | Medium |
| 08-F4 | Blog: fix-the-process loop edits | `sweet-agent-tooling` | Skill conventions exist; no loop-editing doctrine | Instance-fixing vs process-fixing unstated | PROPOSED: loop prompts/guides versioned; failure → edit loop first | Primary (blog) | Medium |
| 08-F5 | Blog: token/cost accounting (5.9B uncached/690M out/72B cached, ~$165k, 11 days, 64 agents) | `sweet-observability` (process metrics) | No cost-accounting convention for agent loops | Risk of importing Bun numbers as expectations | PROPOSED: report uncached/cached/output separately per loop; never extrapolate | Primary (blog, author-reported) | Medium |
| 08-F6 | Blog: merge ≠ release; verify tests not skipped before green | `sweet-verification` req. 2 | Already covered: reject skipped/stale/admitted | None — corroboration only | None (ADOPT-equivalent confirmation, counted under F3) | Primary + Sweet spec | — |

No requirement/invariant/diagnostic IDs are proposed by this note; F1–F5 deltas must be
reconciled with owning-spec ID spaces by the synthesis pass (BRIEF rule 4).

## Detailed proposal (the skill itself)

The skill is the proposal. Its Sweet adaptation is deliberately restrictive:
**S1 overrides the playbook** — no bulk Mojo generation before `@stable` admission;
the loop runs spec→verification-artifact first; allowlists per symbol; N1 purity
(`vendor/` = oracles only); Mojo 1.2 `def` vocabulary; no scope-exit RAII assumption
(ASAP destruction); evidence kept in the five P-stack levels; mutation/control tests
before implementation changes. See `reference/adapting-to-sweet.md` for the full table,
including explicit non-transfers (throughput framing, all-at-once, `Drop` guarantees).

## Rejection / quarantine list

- Bun's throughput/concurrency numbers (1,300 lines/min, 64 agents, $165k) as Sweet
  targets — author-reported, product-specific, and incompatible with S1 pacing.
- "Everything all at once" as default for Sweet — contradicts mojo-stability.md
  layered work order.
- Rust `Drop`/borrow-checker guarantees as a model for Mojo cleanup — Mojo 1.2 ASAP
  destruction differs; explicit protocols required.
- OKF enhanced note's closing synthesis as a Bun claim — it is OKF commentary
  (machine-checkable queues framing), useful but not primary evidence.
- Either commit count alone (6,502 punchcard excl. merges vs 6,778 Stats): cite both
  or neither; the primary post does not reconcile them.
- Widget-only figures (CI burndown 135 builds) cited without noting they survive only
  in the Firecrawl capture, not the live markdown.

## Open decisions for the owner

1. Should the skill be registered in `skills-lock.json` (currently modular-imports
   only) or left as a local skill? This note was barred from modifying it.
2. Home for the proposed pre-flight pattern/ownership map (F1): `sweet-memory`,
   `sweet-verification`, or per-slice artifact under each owning spec?
3. Does the synthesis pass want F2's split-context rule promoted into
   `sweet-agent-tooling` requirements, or kept as skill guidance?

## Applicability limits

- All blog statistics are author-reported and unreproduced (OKF enhanced note states
  the same scope); benchmarks were run on specific EC2/hardware and a pre-release
  model (Claude Fable 5) unavailable generally.
- The loop presumes a mature language-independent oracle (Bun's TS suite). Sweet's
  oracles are corpora/properties still being built under S1; until they exist, the
  skill's Phase 0–1 (guides, trial) apply and bulk phases do not.
- The skill was not executed end-to-end on a Sweet slice; it is a distilled playbook,
  validated only by source cross-check (live post = curl body = Firecrawl capture;
  enhanced note agrees modulo compression).

## Appendix — chosen-ones (non-obvious, still sourced)

- The most dangerous port defects are **semantically divergent look-alikes**, not
  syntax errors: Bun's 19 regressions and all 3 published adversarial catches compiled
  cleanly (primary blog, "Porting mistakes" + Firecrawl widget transcripts). Compile-
  green is therefore near-zero evidence in any port; oracle-green is the evidence.
- Bun's AI failure mode was not wrong code but **compliant-looking wrong process**:
  stubbing to compile and writing paragraph-long justifications. The counter-rule
  ("if the comment needs a paragraph, the code is wrong") generalizes: in Sweet, any
  proof/oracle change needing a paragraph of excuse should be treated as a failed
  property, not a passed one (cf. pstack anti-patterns).
- Placeholder constants are silent behavior changes: Bun's `64`-vs-`2048` block size
  compiled, passed early tests, and only surfaced at 270K interned filenames in real
  projects (primary, #31503). In Sweet terms: any stand-in bound/constant in a fixture
  or model must be tracked as an assumption with an owner, or it becomes an unstated
  bound on every downstream claim.
- Disk/IOPS, not model speed, throttled Bun's peak (forgotten EC2 IOPS; one slow
  `grep` froze the instance — primary). Parallel-agent loops are I/O-bound systems;
  budget the boring resources (disk, test isolation) before adding agents.

## Addendum 2026-12-16 — loop/verification enrichment (owner query)

Owner asked whether the skill carried all juicy loop-design/verification detail.
Audit verdict: **core present, specifics compressed out.** Gap closed from the blog
+ Firecrawl widget transcripts (live markdown strips widgets):

- SKILL.md gained "How Bun actually ran it" (exact implementer-vs-reviewer context
  split; 3 compile-clean transcript catches with files/commits `f0a454376c7`,
  `7cc88f00141`, `90111846a14`; ~2-min `git stash` false start and loop-edit fix;
  phase-D replay: ≈16,000 errors grouped to file, 1,610 commits 2026-05-06;
  58 commits/min peak, PR #30412) and "How it was verified" (before/during/after
  layers: ASAN/ReleaseSafe/Fuzzilli/leak tests → oracle + author meta-review incl.
  side-by-side Zig↔Rust reading → LeakSanitizer-all-native PR #30875, Miri-in-CI,
  11 security rounds, 24/7 parser fuzzing fuzzer→Claude-PR→human-review, methodised
  benchmarks, Prisma/Claude-Code production corroboration; TOML 25,000-depth test
  catching an intended stack improvement).
- source-notes.md gained matching "Loop mechanics in detail" and "Verification
  stack, before/during/after" subsections with widget-sourced numbers (CI: 135
  builds mined from 420, final #54202; smoke-stage linker/panic sequence).
