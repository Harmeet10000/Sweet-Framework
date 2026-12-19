# Sweet Style — formatting, linting, and coding rules

**Status: normative design target; implementation held by S1/N1.** Earlier
checkmarks cover measurement artifacts only. Evidence classes follow
`../formal-verification-methodology/design.md`: specified, model-checked,
theorem-proved, implementation-validated, implementation-proved are never
conflated. This spec defines what "well-formed" means and the ratchet by
which it becomes mandatory. It does not define architecture rules
(`sweet-static-analysis`), semantic diagnostics (`sweet-agent-experience`
AX-03/AX-04, `lint.mojo` tool), or verification evidence
(`formal-verification-methodology`, `sweet-verification`).

## 1. Purpose & Style Contract

Make well-formed code the path of least resistance for humans and agents.
The ratchet boundary is the **new or amended line**: pre-existing text is
grandfathered under recorded baselines (Section 4); changed lines are held
to current rules from day one. Every rule names its enforcement tier;
a rule without a machine is a review convention and says so.

## 2. Glossary

- **Canonical layout** — output of `mojo format --line-length=80` on the
  [locked Mojo toolchain](../../../pixi.lock) (currently 1.3.0). Recheck
  the 1.2.0 formatter observations before enforcing them on the new lock.
- **Enforcement tier** — T0 formatter, T1 CI grep tripwire, T2 freeze-style
  gate, T3 `lint.mojo` AST rules, T4 review-only convention.
- **Ratchet** — per-rule baseline counts that may only shrink.
- **Negative control** — a persisted mutant/fixture that must fail for the
  named reason; a check without one is vacuous.
- **Exemption directive** — in-file, scoped, reason-carrying opt-out with
  an owner; silent suppressions are forbidden.

## 3. EARS Requirements (`STY-01`..`STY-13`)

1. **STY-01 (Canonical formatter baseline).** THE repository SHALL treat
   `mojo format --line-length=80` output as the sole canonical layout for
   tracked `.mojo` files under `src/`, `tests/`, `examples/`. WHEN a
   changed path differs from canonical layout, THE gate SHALL emit
    `SW600` with the path and exactly one reformat command.
   The formatter SHALL be idempotent (`INV-STY-1`), and the gate SHALL
   use the stdin primitive (`mojo format -`) with exit-code **and**
   stdout comparison — `mojo format` has no `--check` mode.
   *Precondition:* the two closure-type files the formatter cannot parse
   (`server/http.mojo`, `server/tcp.mojo`) SHALL be resolved or carry a
   scoped exemption before this gate blocks.

2. **STY-02 (Whitespace and encoding invariants).** WHILE a `.mojo` or
   spec-markdown file is tracked, THE gate SHALL reject trailing
   whitespace, tab indentation in Mojo, missing final newline, and CRLF
   line endings (CRLF confined to a documented exemption), emitting
    `SW601` with file and line. Mixed tabs/spaces is a parse
   error in the formatter itself and SHALL NOT be attributed to style.

3. **STY-03 (Line budget 80).** THE repository SHALL cap new and amended
   Mojo lines at **80 columns** — the formatter's own default and the
   only line number with any repo authority. IF a new or amended line
   exceeds 80 and no scoped exemption directive naming its reason is
   present, THEN THE gate SHALL emit `SW602` with line
   number and actual length. The width SHALL change only by disclosed
   bound review together with the format invocation — never silently
   (raising `-l` rewraps existing code; it does not merely permit more).

4. **STY-04 (Import grouping).** THE repository SHALL group Mojo imports
   `std.*`, then Sweet-internal, then test/example, lexicographically
   within each group. WHEN a changed file's import block is misordered
   or duplicated, THE gate SHALL emit `SW603` with the
   canonical ordering. Scope is ordering only; import *permissibility*
   remains `SW301` / `sweet-static-analysis`.

5. **STY-05 (Naming conventions).** THE repository SHALL use `PascalCase`
   for structs and traits, `snake_case` for functions and locals,
   `SCREAMING_SNAKE_CASE` for module constants, vendor-exact spellings
   only at wire boundaries, and SHALL NOT shadow builtins in new
   declarations. WHEN a newly declared symbol violates its convention,
   THE gate SHALL emit `SW604` with symbol and expected form.

6. **STY-06 (Vocabulary ratchet, corrected).** WHERE a line is newly
   added or amended, THE gate SHALL reject deprecated spellings that the
   pinned compiler hard-errors: `fn`, `alias`, `let`, `inout`,
   `borrowed`, `owned`/`read` as parameters, `@value`,
   `@register_passable`, `Stringable`, `DynamicVector`,
   `InlinedFixedVector`, `MutUnsafePointer`, bare
   `from memory/sys/os/pathlib import`, `s[i]`, `len(s)`,
   `__copyinit__`/`__moveinit__`/`__del__`, emitting `SW605`.
   Include removals from the [Mojo 1.3 release notes](https://mojolang.org/releases/v1.3.0/).
   For example, flag `isspace()` on a known `String` or `StringSpan` and
   suggest `is_ascii_whitespace()` for ASCII semantics. Do not flag an
   unrelated method by name alone. Prefer `Layout[T](length=n)` in new
   examples. Deprecation alone is insufficient for a hard-error diagnostic.
   The tripwire SHALL allow `^` transfer and `StringSlice`. Both compiled
   on 1.2.0. Check the locked compiler and S1 separately for each use.
   Pre-existing lines remain a documented deferred audit.
   The tripwire SHALL be token-aware (`alias_generator` the Pydantic
   field name is not the `alias` keyword).

7. **STY-07 (Receivers, lifecycle, declarations).** THE repository SHALL
   spell lifecycle canonically: `__init__(out self)` (plus
   `*, copy: Self` / `*, deinit move: Self` forms), `mut self` for
   mutating methods, `deinit self` consuming, `__deinit__`; every new
   declaration SHALL use `var` (predeclared with a type when assigned
   only in branches); struct bodies SHALL use `Self.ParamName`; raising
   functions SHALL be marked `raises`. Violations are compile errors on
   the pinned toolchain and SHALL be caught by the compile gate
   (STY-11), not by prose review.

8. **STY-08 (Stringification and docstrings).** New public structs that
   need textual form SHALL conform to `Writable`/`write_to` (`__str__`
   alone is not printability). Every newly declared public struct,
   trait, and function SHALL carry a one-line docstring stating contract
   and owner; a docstring asserting an unbounded/global property
   without a stated bound SHALL be downgraded or evidence-linked,
   emitting `SW607`.

9. **STY-09 (Marker hygiene).** THE repository SHALL NOT introduce
   `TODO`, `FIXME`, or `XXX` markers without `OWNER:<id>` and a stable
   follow-up task reference. IF a changed line introduces such a marker
   without an owner, THEN THE gate SHALL emit `SW608` and
   the change's tasks SHALL carry the follow-up entry. Comments state
   *why* in a line or two, never *what*.

10. **STY-10 (Ratchet evidence and regression gate).** THE repository
    SHALL record, per enforced rule, baseline count, current count,
    tier, and promoting revision. WHEN an enforced rule's count
    increases on tracked paths without a reviewed bound/exemption
    change, THEN THE gate SHALL fail with `SW609`, attach
    the exact observation and replay command, and require a positive
    witness plus a failing control for the new bound. Counts are
    per-file **plus** global — a global cap alone is gameable.

11. **STY-11 (Compile-and-format gate).** Formatter-green SHALL never be
    treated as compiles, nor format-failure as broken code: on 1.2.0 the
    formatter glues `owned x` into `ownedx` (exit 0) while the compiler
    errors, blesses bare assignment the compiler rejects, and rejects
    valid closure types it cannot parse. THE gate SHALL therefore run
    format-diff **and** build/run on changed files, always, with
    persisted negative fixtures (`ownedx`, bare-assign) as must-fail
    twins. A tool error is never a rejection and never a pass.

12. **STY-12 (Admitted-subset freeze for spec fences).** Normative Mojo
    in specs SHALL use only probe-verified constructs on the pinned
    toolchain. Falsified idioms (`defer`, `InlineArray`, `cttz`,
    `count_trailing_zeros`, `StringRef`, recursive-ADT-by-value,
    trait-by-value) SHALL be labelled pseudocode/S1-held at the fence.
    Freeze SHALL extract ```` ```mojo ```` fences from normative specs
    and compile-probe each on the pin; failures block promotion, not
    prose. Earlier pre-1.2 examples are pseudocode (specs README rule);
    compiled fixtures are the only working syntax.

13. **STY-13 (String access discipline).** THE repository SHALL use
    `s[byte=i]`, `s[codepoint=i]`, `s[byte=a:b]`, `byte_length()`,
    `count_codepoints()`, and `codepoint_slices()` iteration; `s[i]`,
    `s[a:b]`, `len(s)`, and `for c in s` on `String` are hard compiler
    errors and SHALL NOT appear in new code. (Slicing *is* supported
    in `byte=`/`codepoint=` form; "no slice syntax" is falsified.)

## 4. Non-functional requirements

- **Baselines (measured 2026-12-15, 149 files / 5,146 lines).** Hard-zero
  gates, already satisfied: `fn`=0, deprecated vocab=0, tabs=0,
  TODO/FIXME/stub markers=0, files >500 lines=0. Grandfathered ceilings
  (no-worse-than-today, per-file + global): files >300 lines ≤4; lines
  >120 ≤19 (≤8/file); >100 ≤49 (≤14/file); >80 ≤130 (≤26/file);
  trailing whitespace ≤59 (≤39/file; one-time strip then gate at 0);
  single-line files ≤91; missing module docstring ≤125 (new files MUST
  open with `"""…"""`). Spec-markdown: freeze `INV-M1` at 79 occurrences
  in requirements/design; new invariants owner-prefixed only.
- **Cost budgets per tier** are defined in design.md §6. Style tooling
  adds no runtime cost and no new evidence class; evidence language
  defers to the formal evidence contract.
- **Catalog-registered diagnostic range (`SW600..SW609`).** Registered in
  `../sweet-agent-experience/diagnostic-catalog.md` and covered by the
  widened `DBG-I10` comptime uniqueness gate (`SW101..SW699`) in
  `../sweet-debugging/design.md` §6.1 so every `SW\d{3}` token resolves
  to exactly one canonical row (`INV-STY-4`, `SW606`).

## 5. Non-goals and deferrals

No architecture/boundary/lifetime rules (`sweet-static-analysis`); no
catalog or `DBG-I10` enum edits from this spec; no evidence categories
or proof claims; no autofix/codemod/language-service implementation; no
retroactive enforcement on pre-existing lines; no config/CI edits inside
this spec (normative only — wiring is an S1 implementation task); no
runtime/performance claims for style tooling; no re-specification of
conventional commits or PR checklist (cite `CONTRIBUTING.md` as T4).
`CONTRIBUTING.md` contradictions (ROP-vs-`Outcome`, `StringRef`
recommendation, unenforced "no linting errors") are recorded defects
for its owner, not silently overridden here.

## Architectural review

### Changed lines and baselines (STY-01–10, STY-13)

- **Identity** — A finding belongs to a rule and location in a particular diff. Counts apply per file and globally.
- **Authority** — Enforce the declared tier on changed lines. Check the scope, reason and owner before applying an exemption. A review convention alone cannot fail the build.
- **Ownership** — The rule owner maintains controls and baseline changes. The gate reports the offending revision, location and repair.
- **Lifetime** — Grandfathering ends when the line changes. Retain the reviewed baseline until a disclosed replacement is accepted.
- **Evidence (hypothetical)** — Remove one violation in file A and add one in file B. A pass based only on the unchanged total would bypass STY-10.

### Formatter and compiler evidence (STY-11–12)

- **Identity** — Bind each observation to exact source or fence bytes, toolchain pin, invocation and check kind.
- **Authority** — The formatter judges layout. The compiler judges accepted syntax. S1 governs library admission even after successful compilation.
- **Ownership** — The checking tool keeps separate output and failure controls. The spec author marks pseudocode and held constructs.
- **Lifetime** — Reconsider the relevant result when source, tooling or pin changes. A tool error leaves the question unresolved.
- **Evidence (hypothetical)** — A canonical line contains an unsupported construct. Allowing formatter success to erase the compiler failure would violate STY-11.
