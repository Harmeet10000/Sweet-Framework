# Sweet Style — tasks

[Architectural review](requirements.md#architectural-review)

> S1 banner: normative design target; implementation held by S1/N1.
> Earlier checkmarks cover measurement artifacts only. Each task ends
> with a negative fixture, observed count, exact command, and remaining
> limits. Status key: `[ ]` todo, `[x]` done with evidence, `[!]` blocked.

## Phase 0 — Measure (runnable today; no Mojo API dependency)

- [x] **0.1 Cross-spec catalog registration.** Registered `SW600..SW609`
  in `diagnostic-catalog.md` (under `SW600..SW699`) and widened `DBG-I10`
  in `sweet-debugging/design.md` §6.1 to `SW101..SW699` (STY-07 / INV-STY-4).
- [ ] **0.2 Report-only lexical scanner (T1).** Implement read-only
  scanning in `verification/tooling/` emitting per-rule counts, source
  digest, changed-path vs whole-tree split; no exit failure. Rules:
  STY-02 whitespace/tabs/newline/CRLF, STY-03 length>80, STY-04 import
  grouping, STY-05 decl naming, STY-06 deprecated tokens (token-aware,
  `alias_generator` excluded), STY-09 unowned markers, pragma balance.
  Negative fixture per rule + positive witness. Publish baseline
  (expected: fn=0, vocab=0, tabs=0, trailing-ws 59, >80 lines 130,
  docstring-missing 125 in code scope).
- [x] **0.3 Fix residual spec-code conflicts.** Reconciled `sweet-http2`
  config/admission codes to `SW305`/`SW306` in `diagnostic-catalog.md` and
  `sweet-http2/{requirements,design}.md` (preserving `SW303`/`SW304` for
  `operation-ir`); froze `INV-M1` count and required `INV-MEM-M*`/`INV-OBS-M*`
  forms for new invariants.
- [ ] **0.4 Resolve unformattable closure files.** Either rewrite
  `server/http.mojo:11` / `server/tcp.mojo:9` closure types into a
  formatter-parseable equivalent or record a scoped exemption
  (INV-STY-3: rule, scope, reason, owner). Completion: whole-tree
  stdin-format probe exits 0 on all 143+ files, or exemption filed.

## Phase 1 — Enforce (T0 + T1 blocking on changed paths)

- [ ] **1.1 Formatter gate (T0).** Wire stdin-primitive check
  (exit-code **and** `cmp` diff; never `$(...)`) into CI for
  `src/ tests/ examples/` at `-l 80` explicit. Failure output carries
  path + the one reformat command (STY-01). Negative fixtures:
  `ownedx` glue case and bare-assign case must fail the *compile* half
  (STY-11), proving both signals are checked.
- [ ] **1.2 Tripwire gate (T1, changed lines only).** Promote
  STY-02/03/05/09 scanner rules to blocking on changed lines
  (INV-STY-7 boundary). One-time mechanical trailing-whitespace strip,
  then gate at 0. Per-file + global ratchet ceilings from requirements
  §4 enforced (INV-STY-2); seeded-regression fixture must emit `SW609`.
- [x] **1.3 Catalog rows.** Registered `SW600..SW609` rows in
  `diagnostic-catalog.md`, replaced draft placeholders, and widened
  `DBG-I10` to `SW101..SW699`.
- [ ] **1.4 Vocabulary ratchet live (STY-06/13).** Token-aware grep on
  changed `.mojo` lines; compile backstop via STY-11. Explicit
  non-ban recorded for `^` transfer and `StringSlice` (compile fine
  on 1.2.0); spec-fence probe per STY-12 wired as report-only first.

## Phase 2 — Tighten (T2 + T3, S1-gated)

- [ ] **2.1 Freeze-style gate (T2).** Monotonic-count enforcement,
  exemption-registry validation, catalog-link check adjacent to
  `AppPlan.freeze()` (STY-10). Promotion removes T1 blocking copies
  (INV-STY-5); dual-tier fixture must yield exactly one diagnostic.
- [ ] **2.2 lint.mojo AST rules (T3).** Import grouping, naming, and
  docstring rules move to compiler-resolved AST in
  `tools/sweet/lint.mojo` (AX-03/04 tool owned by agent-experience;
  this spec supplies payloads only). Wrapper/alias bypass fixtures
  required (resolved imports, not spellings).
- [ ] **2.3 Whole-tree tightening.** Remove allowlists incrementally;
  extend gates from changed-lines to whole tree per rule as counts
  reach zero; close the deferred legacy-spelling audit by mutation
  campaign. Never promote a rule whose negative control is missing or
  inconclusive (INV-STY-6) — survivor ⇒ exit 2, claim suspended.
- [ ] **2.4 Spec-fence admission (STY-12 full).** Freeze compile-probes
  every normative ```` ```mojo ```` fence on the pin; falsified idioms
  (`defer`, `InlineArray`, `cttz`, `StringRef`, recursive-ADT and
  trait-by-value) blocked from promotion until labelled
  pseudocode/S1-held at the fence. Re-run scale/cost profile; reject
  regressions against recorded baselines.

## Completion evidence template (every task)

Per task: exact command(s), exit codes, observed counts (per-file +
global), failing-control name and violated invariant, input/toolchain
digests, remaining gaps. A timeout or tool error is `inconclusive`,
never a pass and never a killed mutant.
