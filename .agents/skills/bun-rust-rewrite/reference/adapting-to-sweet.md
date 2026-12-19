# Adapting the Bun loop to Sweet

Sweet is **not** Bun: it is a pure-Mojo 1.2 framework whose implementation is held by
S1, verified by a formal P-stack, and spec-first. This file maps each Bun tactic to its
Sweet equivalent or explicit non-equivalent. Ground truth:
`.kiro/specs/sweet-api-framework/mojo-stability.md`, `.kiro/specs/sweet-verification/requirements.md`,
skill `pstack-formal-verification`, and `.opencode/AGENTS.md`.

## Hard gates that override the Bun playbook

1. **S1 hold — no blind code generation.** "No Mojo implementation slice is currently
   cleared" (mojo-stability.md:4-8). Design, protocol analysis, proof work, and isolated
   verification tools may proceed; implementation waits for `@stable` admission per exact
   symbol, checked by `python3 verification/tooling/stability.py`. Therefore in Sweet the
   Bun loop runs **spec → verification artifact** first (models, properties, replay
   fixtures, differential corpora). Bulk Mojo generation before admission is prohibited,
   not merely risky — there is no `cargo check` equivalent that grants clearance (a silent
   scan means "review required", mojo-stability.md:44-50).
2. **Allowlists over vibes.** Only admitted symbols (marker + released version + target,
   transitive closure incl. implicit ops/generics) may enter generated or hand-written
   code. The Bun analogue of `PORTING.md` must therefore carry an admission column:
   every Mojo API pattern mapped is tagged held/unknown/verified. Missing evidence
   defaults to held (mojo-stability.md:80-82).
3. **N1 purity.** Pure-Mojo runtime/libraries; `vendor/{llhttp,yyjson,c-ares}` are
   out-of-tree differential oracles only, never runtime dependencies (AGENTS.md stack
   snapshot). Any Bun-style "embed the C++ library" step is rejected on sight.
4. **Pinned Mojo vocabulary only** (the syntax current since Mojo 1.2; the pin is in `pixi.toml`). `def`, `(imm)`/`mut`/`var`/`out`/`deinit`/`ref`,
   `StringSpan`, `Array`, `alloc(Layout)`. No `fn`, `borrowed`/`inout`/`^`/`StringSlice`/
   `InlineArray` in new text (BRIEF rule 5).
5. **No scope-exit RAII assumption.** Mojo 1.2 ASAP destruction drops locals after last
   lexical mention, not at lexical scope exit (AGENTS.md audit finding). Bun's central
   lesson — "cleanup the compiler guarantees" — does **not** transfer literally: Sweet
   cleanup must be explicit (`deinit`, detach rules, epoch/retirement protocols in
   `sweet-memory`), never "trust the drop at block end." The lifetime map (below) exists
   precisely because neither language lets you assume this.

## Tactic mapping

| Bun tactic | Sweet equivalent | Guardrail |
|---|---|---|
| Language-independent TS test suite as oracle | Registered properties + differential oracles: `vendor/llhttp|yyjson|c-ares` reference impls over seeded corpora (pstack skill), spec conformance under `.kiro/specs/` | Oracle must be independent of the artifact under test; corpus + tool versions pinned; claim covers only the compared corpus (pstack anti-patterns) |
| `PORTING.md` (pattern map) | Per-slice porting/spec map: source pattern → pinned-vocabulary Mojo pattern + stability admission + owning spec | Held/unknown patterns block their consumers; no `fn`/pre-1.2 vocabulary |
| `LIFETIMES.tsv` (field lifetimes) | Ownership map in `sweet-memory` terms: arena/`PendingSlot` parking, generational handles, epochs, escape/copy-out rules | Formalize lifetime class, don't just test instances (pstack bug-class #1: lifetime/ABA) |
| 3-file trial | Smallest admitted slice or isolated replay fixture; observer outside `src/` (pstack: "Isolated fixture ≠ production evidence") | Trial success authorizes scaling the *loop*, not shipping the slice |
| 1 implementer + 2 adversarial reviewers (diff-only) | Split-context review of specs/proofs/fixtures; reviewer assumes the claim is wrong | Reviewer gets the artifact + oracle, not the author's rationale; implementer ≠ reviewer |
| Compiler-error queue by crate | Verification queue: failing properties grouped by owner spec/property ID (`verification-status.md` rows) | Each claim: bounds, state count, non-vacuity witness, mutation control, input SHA-256 (pstack evidence contract) |
| `cargo check` once, no slow commands in loops | Focused checks only inside loops (`python3 .kiro/specs/formal/check.py doctor` ≠ evidence); full `all` at gates | `doctor` passing means tools exist — nothing more |
| Ban `git stash`/worktree stomping | Same: agents commit only owned files; no destructive VCS in parallel loops; sharding by spec/topic | Sweet tree is huge; prefer sequential small slices while S1-held |
| Anti-stub rule; paragraph-comment rejection | Anti-stub: no `sorry`/`admit`/hidden axioms in release claims; no oracle-loosening to pass; vacuous truths rejected (pstack anti-patterns) | A proof that needs a paragraph of excuse is withdrawn and re-specified |
| cgroup isolation for hog tests | Bounded models: finite alphabets, state budgets, >60 s timeout = inconclusive with bound recorded, never silently loosened (pstack workflow #6) | Shrinking alphabet/bounds requires reviewed change (sweet-verification req. 3) |
| CI-green per platform, verify nothing skipped | `sweet-verification`: reject skipped required checks, stale mappings, admitted proofs, unexpected failures (requirements.md:4) | Skipped/stale = red, even if the run "passed" |
| Merge ≠ release | Admitted ≠ shipped: S1 reopening needs zero unstable warnings on the full instantiated surface + recorded decision (mojo-stability.md:78-92) | Clearance revoked on drift |
| 19 semantic regressions | Sweet regression sweep mapped to pstack bug classes: lifetime/ABA, split snapshots, effect ordering, budget honesty, idempotency fencing, order determinism, null semantics, counter monotonicity, silent drop | Write the failing witness/mutation **before** changing property or implementation |
| Token/cost accounting ($165k, 64 agents) | Record per-loop: tokens (uncached/cached/output separately), wall time, checks run/skipped, state counts | Never import Bun's numbers as Sweet expectations; S1-held design work is human-paced by necessity |

## The Sweet spec-to-implementation loop (safe order)

1. **Specify** — property ID, owner spec, predicate, assumptions, expected observation
   (sweet-verification req. 1). No ID invention without reconciling the owning spec's
   ID space (BRIEF rule 4).
2. **Falsify first** — deliberate mutation/control that must fail for the right reason;
   non-vacuity witness. Broken counterpart fails, fixed version passes.
3. **Prove/check within bounds** — TLA+/TLC (interleavings), Lean 4 (unbounded
   arithmetic/induction), Z3 (fixed-width witnesses), Mojo replay (compiler-specific).
   Keep the five evidence levels separate: specified / model-checked / theorem-proved /
   implementation-validated / implementation-proved (0 components today).
4. **Admit** — stability audit per symbol; only then implementation slices reopen, in
   dependency order (mojo-stability.md work-order table).
5. **Validate against oracle** — differential corpus byte-for-byte over stated bounds;
   first-mismatch/minimized regression preserved as test data.
6. **Gate** — single coherent run (`summarize.py`), status index updated, no skipped
   required checks. Only now does "green" mean anything.

## What does *not* transfer

- **Throughput framing.** 1,300 lines/minute and 64 concurrent agents are anti-goals
  under S1: the scarce resource is admitted, verified surface, not generated text.
- **All-at-once.** Sweet's work order is layered (runtime/memory → protocol engine →
  framework core → interfaces → later protocols); each layer's evidence precedes the next.
- **`Drop` guarantees.** See gate 5: explicit ownership protocols, proved — not assumed.
- **Post-merge confidence.** Bun could merge-then-canary a shipped product; Sweet's
  equivalent confidence must be earned pre-implementation because there is no shipped
  baseline to fall back to.
