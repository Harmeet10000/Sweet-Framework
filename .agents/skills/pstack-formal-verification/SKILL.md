---
name: pstack-formal-verification
description: Sweet formal-verification P-stack — TLA+/TLC, Lean 4, Z3, Mojo replay, differential/property testing. Use for any Sweet correctness claim: specify the property, state bounds/assumptions, falsify with a mutation, and never conflate model-checked, theorem-proved, implementation-validated, and implementation-proved.
---

# Sweet P-stack formal verification

## Installed stack (pinned, cached)

Cache: `${XDG_CACHE_HOME:-$HOME/.cache}/sweet-formal` (no sudo, no global toolchain changes).

| Tool | Version | Use |
|---|---|---|
| TLA+ tools / TLC | 1.7.4 (TLC 2.19) | Interleavings, temporal obligations, crash boundaries, protocol state machines, fairness/liveness under stated bounds |
| Lean 4 + Lake | 4.22.0 | Arithmetic over arbitrary sizes, inductive structures, preservation, explicit cost functions, axiom-audited theorems |
| Z3 | 4.15.4 | Fixed-width arithmetic/allocation/layout witnesses and counterexamples |
| Mojo (pixi) | the release `pixi.lock` selects (`pixi run --locked mojo --version`; 1.3.0 `421b1046` when checked on 2026-12-19) | Native replay fixtures: compiler/API/implementation-specific behavior |
| Python harness | 3.11+ | `verification/check.py`, `.kiro/specs/formal/check.py`, simulation, mutation controls |

Provision or repair with:

```bash
bash .kiro/specs/formal/setup.sh tlc     # TLA+ jar (SHA-256 checked)
bash .kiro/specs/formal/setup.sh lean    # Lean 4.22.0 (~394 MB archive)
bash .kiro/specs/formal/setup.sh z3      # Z3 4.15.4
bash .kiro/specs/formal/setup.sh all
python3 .kiro/specs/formal/check.py doctor
```

`doctor` passing means tools exist — nothing more. Never commit the cache.

## Canonical entry points (read these first)

- `.kiro/specs/formal/README.md` — smallest relevant command per target, failure triage, agent handoff.
- `.kiro/specs/formal/verification-status.md` — what is specified / model-checked / proved / replayed today, per target, with bounds.
- `.kiro/specs/formal-verification-methodology/design.md` — evidence contract and method selection.
- `.kiro/specs/formal-verification-methodology/requirements.md` — component → method assignment matrix.
- `.kiro/specs/sweet-verification/requirements.md` — gate rules (reject skipped/stale/admitted).
- `verification/` (top-level) — runner, registry, differential, replay, simulation, SMT.

## Evidence contract (non-negotiable)

The unit of evidence is **one named property under stated assumptions**. Keep these independent; a component can be model-checked, unimplemented, and unrefined simultaneously:

1. **Specified** — source, property ID, scope, owner, assumptions, expected observation.
2. **Model checked** — finite configuration, explored states, non-vacuity witness, rejected mutation. Counts only for that configuration.
3. **Theorem proved** — definition + named theorem + complete build + permitted axioms only. No `sorry`, `admit`, `axiom`, `native_decide` in release claims.
4. **Implementation validated** — exact model/implementation inputs, observations, first mismatch or complete comparison over the tested set only.
5. **Implementation proved** — checked simulation (init, steps, stuttering, observables, fairness). Today: **0 components**. Never imply refinement from a bounded pass.

Every claim records: configuration/bounds, state count, assumptions, non-vacuity witness, deliberate-mutation control, input SHA-256, tool versions, first counterexample trace (minimized, secret-free).

## Method selection

- **TLA+/TLC**: concurrency, protocol state, crash/retry/drain boundaries, ordering/publication, liveness under fairness. Small finite alphabets; two distinct values catch reordering one value misses. Every added dimension eats exploration budget — reduce alphabet before loosening oracles. Never suppress deadlock checking to pass.
- **Lean 4**: unbounded arithmetic, inductive encodings (tries, arenas), preservation lemmas, explicit cost. Start with a definition a reviewer can falsify on paper. Dependency-free pilots; audit axioms.
- **Z3**: fixed-width overflow/layout/allocation formulas. Require a real padded success + a wrapping witness. Says nothing about compiler correspondence.
- **Mojo replay**: anything compiler/API-specific. Observer lives outside `src/`; fixtures recompute observations independently. Isolated fixture ≠ production evidence.
- **Differential / Bun-style port testing** (for ecosystem ports — llhttp, yyjson, c-ares, libuv, liburing): keep the reference implementation as oracle over a seeded corpus; compare byte-for-byte outputs, error codes, and state transitions; minimize failures automatically; pin corpus + tool versions; a port is “behavior-identical” only over the corpus actually compared, with bounds stated.

## Bug-class prevention (design rules formalization must enforce)

Formalize the classes Sweet keeps re-discovering; do not merely test instances:

1. **Lifetime/ABA**: generational handles (one canonical packing), no borrowed view across park/reset, retired storage never reused while a pin/lease is live, sequence validation after copy.
2. **Split snapshots**: one snapshot per request; commit-visible tokens only; collections require one transactional snapshot; never order MVCC visibility by allocated sequence.
3. **Effect ordering**: commit point defined (stage → commit → publish); finalizers never suspend on I/O; fallible effects cannot leave a committed-but-not-armed state.
4. **Budget honesty**: every bounded loop/CTE/recursion has a data budget, deadline, and fail-closed overflow; AST caps do not bound data.
5. **Idempotency fencing**: claim generation required on completion; ambiguous external outcomes are `Indeterminate`, never auto-released; replay re-runs current authorization or binds to its version.
6. **Order determinism**: iteration order must be a specified function (document/depth rank), never raw ID/hash order; memoization only after fixed-point convergence.
7. **Null/unknown semantics**: three-valued logic identical in interpreter, partial evaluator, and SQL; `Exact` claims require a NULL-corpus differential.
8. **Namespace/identity uniqueness**: one registry for diagnostics/invariants; IDs belong to their owning rule; CI scan that every used token resolves to exactly one row.
9. **Counter monotonicity**: no single global floor that one bad sample poisons forever; clocks need epochs/resets and jump markers.
10. **No silent drop**: overflow policies are explicit per queue (reject only where loss is safe and counted); absorbers must surface `unconsumed`/drop metrics.

## Workflow per property

1. Pick one row from `verification-status.md`. Reproduce the nearest existing check.
2. Write the failing witness/mutation **before** changing property or implementation.
3. Add a control that fails for the right reason (broken counterpart must fail; fixed version must pass).
4. Run focused check, then `all`. Attach exact command, input hash, trace/witness, changed assumption, remaining gap.
5. On failure: save failing logs before rerunning; minimize; store as test data (no secrets). Tool errors never satisfy negative tests.
6. On timeout (>60 s): preserve input, reduce one bound to diagnose, record original bound as inconclusive — never loosen the oracle silently.
7. Publish evidence only from a single coherent run (`summarize.py`); update the status index when evidence changes.

## Anti-patterns (reject on sight)

- “Proved” without bounds, state count, or axiom audit.
- `sorry`/`admit`/hidden axioms; vacuous truths (no non-vacuity witness).
- Suppressing deadlock checks, shrinking alphabets silently, or “fixing” the oracle to pass.
- Claiming refinement, production behavior, or timing from a fixture/model pass.
- Allocating a proof to a component whose production symbol was never located.
- Port claims (“identical behavior”) without oracle, corpus, bounds, and first-mismatch reporting.
