# Sweet Style — design

[Architectural review](requirements.md#architectural-review)

Normative design target; implementation held by S1/N1. Evidence labels
follow `../formal-verification-methodology/design.md` and are never
upgraded here.

## 1. Architecture — five-tier enforcement pipeline

Each requirement maps to **one authoritative primary tier**
(`INV-STY-5`); promotion removes the looser tier's blocking copy so one
cause never yields two diagnostics. T0 always on; T4 never blocks.

| Tier | Mechanism | Carries | Cost / FP risk | Owner |
|---|---|---|---|---|
| T0 Formatter | `mojo format -l 80` (mblack 0.2.dev2) | STY-01 layout; STY-02/03 code-side | Seconds, whole tree; ~0 FP by construction; compiler binary only | Rule: this spec; tool: pinned Mojo |
| T1 CI grep tripwire | Lexical scanner in `verification/tooling/` + PR job | STY-02/03/04/05/09/10 single-line decidable facts | Low (text scan, no build); medium FP (aliases, literals, generated) — needs allowlist upkeep; **runnable today under S1** | Rule: this spec; wiring: CI owner |
| T2 Freeze-style gate | Pre-freeze conformance adjacent to `AppPlan.freeze()` | STY-10 monotonic counts, exemption validation, catalog link check | Medium; needs stable freeze APIs — **held** | Rule: this spec; host: operation-ir owner |
| T3 `lint.mojo` AST | `tools/sweet/lint.mojo` (AX-03/04) | STY-04/05/08 where AST context helps | High; **held** — tool owned by agent-experience | Payload only from this spec |
| T4 Review convention | `.coderabbit.yaml`, `.greptile/rules.md`, `CONTRIBUTING.md` checklist | STY-08 narrative quality, unbounded-claim detection | Zero build cost; reviewer attention; nondeterministic | Norm: this spec; configs already exist — cite, don't fork |

Formatter facts that shape the design (probed on 1.2.0 `2016d0cd`):
no `--check`/`--diff`/stdin-file mode — **`mojo format -` (stdin→stdout)
is the check primitive**, and it echoes input unchanged with exit 123 on
parse failure, so checks MUST test exit code *and* diff stdout (temp
file + `cmp`, never `$(...)` — trailing newlines matter). Exit 0 means
success *including* rewrites; 123 parse/IO; 1 bad arg. Config files are
ignored (`[tool.black]` did nothing) — the invocation line is the
configuration. `-l` is a **reflow target, not a maximum**: mblack
actively unwraps at higher settings (repo copy: 80→23 files changed,
100→31, 120→27 — raising the limit *increases* churn). The formatter is
idempotent on re-run. It does not sort imports, wrap long comments,
check naming/docstrings/TODOs, or validate semantics (`InlineArray`
formats fine, compiler rejects; `owned x` glues to `ownedx`, exit 0).
Honored pragmas `# fmt: off/on`, `# fmt: skip`, `# yapf: disable/enable`
— an unbalanced `off` silently suppresses to EOF, so pragma balance is
itself a T1 rule (STY-09 family). CRLF/BOM/UTF-8 are preserved
byte-for-byte by the formatter; STY-02 tripwires carry those checks.

**Formatter ≠ compiler (STY-11 is load-bearing).** Three-way divergence
witnessed: format-clean/compile-fail (`ownedx`, bare-assign),
compile-clean/format-fail (closure types `def(...) raises Error thin ->
…` in `server/http.mojo:11`, `server/tcp.mojo:9` — the only two files
blocking a whole-tree format gate today), both-fail (`fn`, `read`).
Any single-signal gate ships broken code or chases phantoms.

## 2. Ratchet state

Baseline (2026-12-15 measurement, 149 files / 5,146 lines; replay code
under `verification/replay/` + agent-experience experiments is clean):
hard-zero — `fn` 0, deprecated vocab 0, tabs 0, TODO/FIXME/stub 0,
files >500 lines 0. Ceilings — files >300 ≤4 (`parser.mojo` 367,
`client.mojo` 355, `pool.mojo` 322, foundation test 313); lines
>80/>100/>120 = 130/49/19 (per-file caps 26/14/8); trailing whitespace
59 lines/3 files (one-time mechanical strip → gate 0); single-line
files 91 (69 src stubs — no new placeholders); missing module
docstring 125/149 (new files must open with `"""…"""`). Spec-markdown:
`INV-M1` frozen at 79 occurrences in requirements/design (86 all
specs); `sweet-http2` config/admission codes are disambiguated as
`SW305`/`SW306` in the canonical 69-code catalog (`SW303`/`SW304` remain
owned by `operation-ir`).
Promotion criteria per rule: baseline recorded → negative fixture
failing for the named reason → positive witness passing → tier raising
only with disjoint diagnostic removal at the looser tier.

## 3. Invariants (`INV-STY-1..7`)

Owner-prefixed deliberately; bare `INV-S*`/`INV-1` repeat the §33
collision disease and are forbidden for new invariants.

| ID | Statement | Tier | Negative control |
|---|---|---|---|
| INV-STY-1 | Formatter idempotence: format(format(x)) = format(x) on every gateable file | T0 | Second-run diff fixture must be empty; first-run diff on unformatted input must be non-empty |
| INV-STY-2 | Monotonic counts: no enforced rule's violation count rises without reviewed bound/exemption change | T1→T2 | Seeded regression fixture (add one long line) must fail SW609 |
| INV-STY-3 | Exemptions are explicit, scoped, owned: every suppression names rule, scope, reason, owner, expiry/task | T1 | Unbalanced `# fmt: off` fixture must fail balance check |
| INV-STY-4 | Catalog resolution: every emitted/planned `SW\d{3}` resolves to exactly one catalog meaning | T1/T2 | Second-row `SW401`-style duplicate fixture must fail `DBG-I10` scan |
| INV-STY-5 | One authoritative tier per rule; promotion removes looser blocking copy | T1 | Dual-tier fixture must produce exactly one diagnostic |
| INV-STY-6 | No promotion without a failing control: missing/inconclusive mutant ⇒ rule stays report-only | T1 | Survivor mutant blocks tier raise (exit 2 inconclusive, never pass) |
| INV-STY-7 | New-lines boundary: ratchet applies to new/amended lines; pre-existing text is baseline, never retro-blocked | T1/T2 | Legacy-spelling fixture on untouched line passes; same line amended fails |

## 4. Diagnostic mapping (`SW600..SW609` — registered in canonical catalog)

`SW600..SW609` are registered in `../sweet-agent-experience/diagnostic-catalog.md`
under the `SW600..SW699` (`sweet-style`) partition, and `sweet-debugging`
`DBG-I10` enforces uniqueness across `SW101..SW699`:

| Code | Rule | Tier |
|---|---|---|
| SW600 | Canonical-format drift | T0/CI |
| SW601 | Whitespace, tabs, final newline, CRLF | T1 |
| SW602 | Line budget (80) exceeded | T1 |
| SW603 | Import grouping/order violation | T1→T3 |
| SW604 | Naming convention violation | T1/T4 |
| SW605 | Compiler-rejected spelling (new/amended line) | T1 for unambiguous tokens, require type context for methods |
| SW606 | Identifier/catalog discipline breach | spec-link |
| SW607 | Missing public docstring / unbounded claim | T4→T3 |
| SW608 | Unowned TODO/FIXME marker | T1 |
| SW609 | Ratchet regression | T1→T2 |

## 5. Correctness properties (`P-STY-*`)

- **P-STY-1 (format soundness):** gate-accepted ⇒ format-stable under
  pinned mblack at `-l 80`, checked via stdin primitive with
  exit-code-and-diff (never diff alone).
- **P-STY-2 (tier isolation):** one violation ⇒ exactly one diagnostic
  from the authoritative tier.
- **P-STY-3 (monotonicity):** recorded counts never rise without a
  reviewed bound change carrying disclosure + regenerated evidence.
- **P-STY-4 (boundary):** untouched legacy lines never block; the same
  line amended is held to current rules.
- **P-STY-5 (compile conjunction):** format-pass ∧ compile-pass are
  independent requirements (STY-11); neither implies the other on
  1.2.0 — witnessed in both directions.

## 6. Evidence

Report-only baseline → failing control → replay command, per rule.
Evidence classes are those of the formal contract; this spec invents
none. A style pass is at most *implementation-validated over the
compared tree at the recorded revision* — never "proved", never a
timing/performance claim. Toolchain pin for every evidence row:
Mojo/mblack version string + `pixi.lock` digest.

## 7. Cross-spec reconciliation

Owns: canonical layout/width/whitespace/import-ordering, naming,
docstring contract, marker hygiene, vocabulary ratchet, ratchet
baselines. Does not own: architecture boundary rules
(`sweet-static-analysis` ARCH-001..008), `lint.mojo` tool and AX-03/04
semantics (`sweet-agent-experience`), diagnostic catalog/invariant
registry (`sweet-agent-experience`), evidence contract
(`formal-verification-methodology`, `sweet-verification`),
changed-path selection (`sweet-agent-tooling`). Enforcement configs
(`.coderabbit.yaml`, `.greptile/rules.md`, `CONTRIBUTING.md`) are
cited as T4 homes, never forked. Known prose contradictions recorded
for owners (not silently overridden): `StringRef` recommendation
(CONTRIBUTING:195, removed in 1.2), ROP/`Result` vs `Outcome`
(CONTRIBUTING/README vs AGENTS/operation-ir), version line
(0.26.3 stale), `read`-is-warning understatement (SKILL:45,143 —
compiler hard-errors), `len(s)` fixit incompleteness (SKILL:558),
"no linting errors" with no linter configured (CONTRIBUTING:114).
