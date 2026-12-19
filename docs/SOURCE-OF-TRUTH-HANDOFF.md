# Source-of-truth handoff · historical assessment

**2026-12-19 · Superseded instructions.** The original inventory describes a
moving checkout before `ba1a108`. Keep it as evidence of the conflicts.
Do not execute the old checklist as a current plan.

- The [constitution](../sweet/.specify/memory/constitution.md) records the five
  approved decisions. The [spec index](../.kiro/specs/README.md) owns reading order.
  Use [the retained templates](../sweet/.specify/README.md) and Pixi.
- Use [the archive](history/README.md) to recover old locations, and the
  [framework tasks](../.kiro/specs/sweet-api-framework/tasks.md#build-order)
  for sequencing. Existing artifacts remain observations.
- The [reference contract](../.kiro/specs/sweet-static-analysis/requirements.md#specification-references)
  replaces the proposed path allow-list and mandatory claim ID for every
  decision. Implementation and calibration are pending.
- [The first slice](../.kiro/specs/sweet-api-framework/mojo-stability.md#first-slice-candidate)
  is a design candidate. No implementation, verification or admission follows
  from this cleanup.
- E1–E7 are addressed. Local crawler and session data are ignored. The
  [pull request template](../.github/PULL_REQUEST_TEMPLATE.md) asks for scoped
  evidence, the [examples](../examples/README.md) have descriptive paths, and
  [benchmarks](../benchmarks/README.md) documents the remaining script. The
  comment-only workflow and benchmark files are retired.
- A8 preserves [both invokable agent versions](../.agents/versions/README.md)
  for comparison. The old text paths are links to the v1 definitions.
  C3 and C4 retain the audit and the two reviewed research reports as evidence.
  The [disposition](research/FINDINGS-DISPOSITION.md) tracks outstanding work
  and records which ideas were adopted or deferred.

## Original inventory · written 02:35 Asia/Kolkata

## 1. The rule

Owner's rule (2026-12-19): the only authoritative specifications are in `.kiro/specs/`.
Everything else is derived from them, evidence about them, or tooling.

| Layer | Files | May state requirements | Notes |
|---|---|---|---|
| 1 Governance | `sweet/.specify/memory/constitution.md` | principles and amendment rules only | see decision A (§7) |
| 2 Specifications | `.kiro/specs/**` | yes | a file is a draft unless it carries a **Finalized** block |
| 3 Derived | `README.md`, `pixi.lock`, generated reports | no; restate with a link | regenerated, never hand-edited where generated |
| 4 Evidence | `docs/research/**`, `docs/sweet-api-framework/**` | no | dated observations, never edited |
| 5 Tooling and config | `pixi.toml`, CI, `.coderabbit.yaml`, `.greptile/**`, agent configs | no | may restate the toolchain by quoting `pixi.toml` |

A file outside layers 1 and 2 is a problem if any of these is true:

1. it states a requirement, a status, a version or a decision that no spec states;
2. a spec cites it as if it were binding;
3. a second file states the same fact.

One fact needs a decision rather than a cleanup: the constitution is outside `.kiro/specs/`,
28 spec files name it as their authority, and `.kiro/specs/README.md` says it "still governs
project work". This report treats it as layer 1 (decision A).

### End state

```text
.kiro/specs/
  README.md                      index, reading order, table of finalized decisions
  <package>/requirements.md      spec (draft, or finalized for the behaviors its block names)
  <package>/design.md            spec
  <package>/tasks.md             work status — the only place work status is written
  <package>/*.md                 research and catalogues, each with a "Status: evidence" line
  formal/verification-status.md  evidence status (its generated section is refreshed by tool)
  formal/{failure-report.md, summarize.py, test_check.py}
  formal-verification-methodology/   the evidence contract
  porting-backlog.md             unscheduled items, all held by S1

repo root:  AGENTS.md  CONTRIBUTING.md  LICENSE  README.md  pixi.toml  pixi.lock
```

Nothing else lives under `.kiro/specs/`. `history/` directories and retired packages go to
`docs/history/`; transcripts and inputs go to `docs/research/`.

---

## 2. Already fixed by the 02:18–02:31 pass — do not redo

All of it is uncommitted.

- Both review tools were rewritten to point at `.kiro/specs/README.md`, the constitution,
  N1 and S1. The "vendored-C foundation" ground truth and the four "preserved defects" are
  gone from `.coderabbit.yaml`, `.greptile/config.json`, `.greptile/rules.md` and
  `.greptile/files.json`.
- The toolchain text moved to Mojo 1.3.0 in `README.md`, `CONTRIBUTING.md`,
  `IMPLEMENTATION-ORDER.md`, both docs under `docs/`, the constitution (now v3.2.1) and most
  specs. 16 spec files still mention the 1.2 toolchain; there were 51.
- DR-19 was re-keyed to the R5 ledger in `sweet-logger/tasks.md`.
- `.kiro/specs/README.md` gained a "Finalized design decisions" section. Five decisions carry
  a Finalized block: N1, S1, AX-01…AX-10, RES-05, DR-19.
- `docs/research/FINDINGS-AUDIT.md` was marked historical with a follow-up note.
- Around 02:32 the three okf-swarm candidate specs were promoted into draft packages:
  `.kiro/specs/sweet-events/`, `sweet-tenancy/` and `sweet-webhooks/` (untracked). The research
  drafts they came from are still in place; see C2.
- Earlier today, 26 stale files were deleted from `docs/` (list in that audit's appendix).

### Also done on 2026-12-19, 11:50–13:45 — do not redo

All of it is uncommitted. Line numbers moved; re-locate with `grep`.

By the concurrent session, 11:50–12:43:

- Both review tools now send reviewers to R5 §3.1.3 in `docs/research/05-observability.md`
  for DR-19 meanings and to `.kiro/specs/README.md` for the architecture.
- The four logger rules that lived only in the retired package are in `sweet-logger`:
  the 2048-byte UDP cap (design §12, `D5`), `preserve_suffix`, the test-only memory
  sink, and the argument purity contract (`requirements.md`, "Eager arguments SHALL be pure").
- SQPOLL opt-in, `SO_INCOMING_CPU` and the kernel version table are in live specs.
- The timestamp conflict is settled: the logger follows observability's `(core_id, seq)` ordering.
- The two spec lines that credit deleted documents carry an `1109985:` revision
  (`sweet-tasks/requirements.md`, `sweet-validator/requirements.md`).
- The "1.2" mentions left in the specs are dated observations, not rules.
- `mojo-stability.md` gained a "1.2 to 1.3 change review · 2026-12-19".
- `docs/research/README.md` and `docs/research/FINDINGS-DISPOSITION.md` exist (C1.2).

By the audit follow-up session, 13:00–13:45:

- `verification/check.py` reads the expected compiler from `pixi.lock`
  (`locked_mojo_version()`); `python3 verification/check.py doctor` exits 0 again.
- `tools/scripts/spec_loop.py`: the check is `mojo-vocabulary` and its prompts say
  "pinned Mojo vocabulary". The pstack skill row and the bun-rust reference no longer
  state a version literal.
- `verification/registry/invariants.json`: `INV-DEADLINE` and `INV-REPLAY` are owned by
  `sweet-http-client`, where the rules are written (CLI-06 item 2, CLI-I3, CLI-I4).
- No live spec makes the retired package binding any more:
  `sweet-api-framework/requirements.md` Requirements 12 and 13 follow `sweet-http-client`
  and `sweet-logger`; `native-migration.md` cites CLI-06 item 9;
  `sweet-logger/requirements.md` names the live DR-19 sequence and ledger, and
  `sweet-logger/design.md` §12 says it defines the defects. Remaining mentions are
  labelled historical.
- `docs/research/README.md` explains the citations into removed files (the rest of C1.2).
- `mojo-stability.md` records the reproduction on the 1.3.0 lock: 11,768 warnings under
  96 names, `blocked`. The per-symbol marker inventory is still open.
- The same file records a same-revision comparison of `87280e2` under 1.2.0 and 1.3.0:
  the compilers agree within 3 warnings on five consumers, so the rise comes from new
  code; `Pointer.unsafe_offset` is verified stable since 1.3.0 on the reference page;
  the pre-bump CLI fails on 1.3.0 at `src/sweet/json/serializer.mojo:216` (interior
  origins), fixed in `1109985`. The local audit records are
  `verification/reports/mojo_stability_*.json`.
- The root `TODO.md` now holds the merged backlog and `docs/todo.md` is a redirect (A3).

---

## 3. Inventory

Sizes and citations were counted in the working tree. "Cited by" counts files that link to or
name the file.

### A. Plans, status and handoff documents outside the specs

| # | File | Size | What it claims | Cited by | Conflict with the specs | Disposition |
|---|---|---|---|---|---|---|
| A1 | `IMPLEMENTATION-ORDER.md` | 157 lines | "**Authority:** Synthesizes all 29 specs"; "one unambiguous topological build order"; a "Current Status" column | `.kiro/specs/README.md` step 1 ("Read … first") | Says "Built & Passing" in 19 rows while `mojo-stability.md` says "**No Mojo implementation slice is currently cleared**". Counts 29 specs; 34 directories exist, 30 of them package specs. Names a `sweet-settings` package that does not exist. Line 124 still plans C differential oracles for `llhttp`/`yyjson`/`c-ares`, which N1 removed. Restates syntax rules owned by `sweet-style` and `sweet-static-analysis`. Treats `TODO.md` and the okf-swarm drafts as authority inputs. | **Dissolve into the specs, then delete** |
| A2 | `.kiro/specs/session-audit.md` | 92 lines | Review of 2026-12-13, status tables, "Recommended closure order" | `README.md` ("Verification and open work"), `.kiro/specs/README.md`, `operation-ir.md` (lines 4 and 293), `verification/README.md` ("gap audit") | Records an owner instruction that exists nowhere else: "The latest instruction excludes writing unit and integration tests" (lines 29 and 80). `CONTRIBUTING.md` and A1 require test suites, and commit `87280e2` added 15. Stale counts ("locked Mojo 1.2 line", "16 rows", "eight … release gaps"). Its closure order competes with `sweet-api-framework/tasks.md`. | **Dissolve** |
| A3 | `TODO.md` | 459 lines | The porting backlog, plus every item of the former `docs/todo.md` since the merge of 2026-12-19, each with a dated status. `docs/todo.md` is now a five-line redirect to it | `.kiro/specs/README.md` lists it as the owning document for the porting queue | A plan and a record outside the authority | **Move to `.kiro/specs/porting-backlog.md`** |
| A4 | `CONTRIBUTING.md` | 271 lines | Contribution rules | `README.md` does not link it | Requires unit, property and integration tests (lines 49–56, 122, 134–135). Documents running benchmark files that are comment-only placeholders (lines 24–27, 203–209). Does not mention S1 or `.kiro/specs`. | **Rewrite to at most 60 lines of pointers** |
| A5 | `README.md` | 107 lines | Project front page and status | — | "License: To be determined" (`LICENSE` exists). "Contributing guidelines to be added" (A4 exists). "Implementation status ✅" contradicts S1 and A1. Links A2. | **Thin entry page** |
| A6 | `.opencode/AGENTS.md` | 74 lines | "Use the repository docs as the source of truth" (which docs is unstated); a "Stack Snapshot" | `opencode.json` | Gives agents a different rulebook from the root `AGENTS.md`. The snapshot lists HTTP/2, HTTP/3 and an io_uring thread-per-core server as the current stack; none is built. | **Replace with a three-line pointer** to `AGENTS.md` and `.kiro/specs/README.md` |
| A7 | `sweet/AGENTS.md` | 5 lines | Spec Kit marker block ("read the current plan") | nothing | Produced by tooling that targets the wrong directory (B6). | **Delete** with B6 |
| A8 | `.agents/{grumpy,mumbo,drunken-self,aha}.md`, `.agents/versions/*` (5), `.codex/agents/*.toml` (8), `.agents/taste-glossary.md` | 18 files | Reviewer personas | nothing outside `.agents/` and `.codex/` | The same persona is stored three times. `taste-glossary.md` is an empty table. | **One copy**: `.agents/<name>.md`; generate or delete the Codex TOML; delete `.agents/versions/` and `taste-glossary.md` |

Actions.

- **A1.1** Add a "Build order" section of about 25 lines to
  `.kiro/specs/sweet-api-framework/tasks.md`: the wave rule ("Never start Wave k+1 until …")
  and one table of wave → packages → prerequisite gate. Status lives only in each package's
  `tasks.md`.
- **A1.2** Move any syntax rule in A1's handoff block that `sweet-style` and
  `sweet-static-analysis` do not already state; delete the block.
- **A1.3** Delete the root file. Change `.kiro/specs/README.md` step 1 to point at
  `sweet-api-framework/tasks.md`.
- **A2.1** Owner decision C (tests). Write the result into the constitution and
  `sweet-verification/requirements.md`.
- **A2.2** Merge "Recommended closure order" into `sweet-api-framework/tasks.md`; it is the
  same milestone 1 → 4 sequence.
- **A2.3** Delete the file. Repoint four inbound links to `formal/verification-status.md` and
  the tasks file. In `operation-ir.md` keep the sentence about resolving a multi-source
  fracture, drop the link.
- **A3.1** Move; header line: "Backlog. Unscheduled. Every item is held by S1." Repoint links,
  including the redirect `docs/todo.md`; delete that redirect once report 06's citation of it
  is annotated. The merge of 2026-12-19 already removed the header's version literal.
- **A4.1** Sections: toolchain (quote `pixi.toml`), the S1 hold in one sentence, verification
  commands (link `verification/README.md`), style (link `sweet-style`), PR requirements.
  Remove benchmark commands until benchmarks exist.
- **A5.1** Keep: what Sweet is, quick start, links to the spec index, the verification guide
  and `CONTRIBUTING.md`. Remove status lines and duplicate spec links.
- **A6.1** Delete the stack snapshot and reading list. Permissions stay in `opencode.json`.

### B. Files inside `.kiro/specs/` that are not specifications

| # | File | Size | What it is | Cited by | Conflict | Disposition |
|---|---|---|---|---|---|---|
| B1 | `sweet-api-framework/history/` (3 files), `formal-verification-methodology/history/design.md` | about 8,100 lines, a quarter of all spec markdown | Self-labelled historical drafts | 9 spec files | Three rules exist nowhere else: SQPOLL opt-in, `SO_INCOMING_CPU` and the kernel version table (`history/design.md`, block "AMENDED (04-http-transport S1 …)"). DR-29's SQPOLL row has no live home. | **Move to `docs/history/`** after rescuing the three rules |
| B2 | `http-client-and-logger-enhancement/` | 4 files, 2,528 lines | Header: "Retain this file for historical traceability" | 9 spec files, 4 docs, 1 config | Still load-bearing. `verification/registry/invariants.json` names it owner of `INV-DEADLINE` and `INV-REPLAY`. The argument purity contract is in no other package. | **Retire to `docs/history/`** after the two rescues below |
| B3 | `grok-session-transcript.md` | 413 lines | "leads, not facts … Not a spec itself" | `.kiro/specs/README.md`, `.greptile/files.json`, 3 research reports | Input material stored in the authority directory. | **Move to `docs/research/`** |
| B4 | `formal/` | 6 symlinks into `verification/`, a 92-line command guide | Second guide beside `verification/README.md` (61 lines) | 7 spec files link `formal/README.md`; 3 name `formal/check.py` | Two guides with different tables. The per-target table exists only in the spec-side guide. | **One guide** |
| B5 | `sweet-server/research.md`, `sweet-auth/authorization-research.md`, `sweet-validator/port-matrix.md`, `sweet-agent-experience/*.md` beside its requirements, `experiments/**` (4), `sweet-agent-experience/experiments/**` (13) | — | Research and experiments beside requirements | package specs | None found. They sit in the authority directory without saying they are not requirements. | **Keep and label** |
| B6 | `sweet/.specify/**` (28 files), `sweet/.pi/prompts/` (11) | 39 files | Constitution (layer 1), templates, Spec Kit scripts, prompts, extensions, manifests | templates are the spec structure; scripts are cited by nothing | Spec Kit was initialised inside `sweet/`, so `create-new-feature.sh` writes to `sweet/specs/`, which has never existed. The research audit found no Spec Kit artifact has ever been produced. | **Decision B** (§7) |

Actions.

- **B1.1** Write one deferral line each for SQPOLL opt-in, `SO_INCOMING_CPU` and the kernel
  version table into `sweet-api-framework/implementation-roadmap.md`, citing DR-29.
- **B1.2** `git mv` both `history/` directories to `docs/history/` with the same package
  names. Repoint 9 links.
- **B2.1** Re-assign `INV-DEADLINE` and `INV-REPLAY` in `invariants.json` to live owners
  (`sweet-http-client` for the deadline; `sweet-resilience` for replay).
- **B2.2** Add the argument purity contract to `sweet-logger/requirements.md`, or record its
  removal as a decision.
- **B2.3** Retire the package to `docs/history/http-client-and-logger-enhancement/`. Keep one
  provenance link in the header of `sweet-logger/requirements.md`. Repoint the rest.
- **B3.1** `git mv` to `docs/research/`; repoint `.kiro/specs/README.md` and
  `.greptile/files.json`.
- **B4.1** Move the "Choose the smallest relevant command" table into `verification/README.md`.
  Delete the six symlinks. Reduce `formal/README.md` to a pointer. Repoint 10 links.
- **B5.1** Add one line under each title: "**Status:** research evidence for this package.
  The requirements govern."
- **B6.1** Recommended: keep the constitution and `templates/` where they are; delete
  `scripts/`, `sweet/.pi/`, `extensions/`, `workflows/`, `integration*.json`, `extensions.yml`
  and A7 (30 files).

### C. Review, audit and research records

| # | File | Size | What it is | Conflict | Disposition |
|---|---|---|---|---|---|
| C1 | `docs/research/**` | 31 files, including `okf-swarm/` | Evidence | New since 02:18: line 7 of `sweet-logger/tasks.md` says the R5 §3.1.3 ledger in `docs/research/05-observability.md` and the retired package's tasks 30–32 "govern this sequence", and `.coderabbit.yaml`, `.greptile/config.json`, `.greptile/rules.md` and `.greptile/files.json` send reviewers to the report for the defect definitions. No file in `sweet-logger` defines D1–D12 itself. A research report is now the binding definition. 65 citations in eight reports point at files deleted today. | **Inline, then repoint** (below); add `docs/research/README.md` |
| C2 | `docs/research/okf-swarm/drafts/` and `.kiro/specs/sweet-{events,tenancy,webhooks}/` | 3 + 9 files | The three candidate specs, now in two places with different content | Two copies of one specification. The index in `.kiro/specs/README.md` does not list the new packages yet. | **Keep the packages, delete the research drafts**, list the packages |
| C3 | `docs/research/FINDINGS-AUDIT.md` | 1,530 lines, untracked | Acted-on audit of the research | None; already marked historical | Keep until its open rows are triaged, then delete. No spec may cite it. |
| C4 | `docs/sweet-api-framework/*.md` | 2 files, 2,671 lines | Agent research kept for review | Cited by nothing | Review once. Adopt into a spec what holds, then delete. |
| C5 | `docs/getting-started.md`, `docs/supported-environments.md` | 45 and 30 lines | Live user docs | Restate the pin in prose; cited by 3 specs and both review tools | Keep. Replace version literals with a link to `pixi.toml`. |

Actions.

- **C1.1** Copy the twelve DR-19 definitions into `sweet-logger/tasks.md`, one line each.
  Change "governs" in both `.coderabbit.yaml` and `.greptile/*` to point at the spec.
- **C1.2** Create `docs/research/README.md`: "Evidence, never normative. A spec may cite a
  report as provenance. Reports are not edited; a later dated report supersedes. Files under
  `docs/` removed on 2026-12-19 are readable with `git show 1109985:docs/<file>`."

### D. Toolchain manifests

See §4. Files: `pixi.toml`, `pixi.lock`, `pyproject.toml`, `uv.lock`, `.python-version`,
`src/sweet/__init__.py`, `magic.toml`, `mojoproject.toml`, `verification/check.py`,
`tools/scripts/spec_loop.py`, `verification/tooling/gate.py`.

### E. Tooling, caches and placeholders

| # | File | Size | What it is | Conflict | Disposition |
|---|---|---|---|---|---|
| E1 | `.firecrawl/**` | 19 files, 2.4 MB | Crawled documentation | `mojo-official-docs.json` and `mojo-best-practices.json` date from 2026-06-01, before Mojo 1.0. Six files are empty or under 200 bytes. Produced by two scripts with a hard-coded absolute path. | **Delete from git and ignore.** Parameterise `scripts/*crawl*` |
| E2 | `.github/workflows/{benchmarks,ci,release}.yml`, `.github/PULL_REQUEST_TEMPLATE.md` | 1 line each | Placeholders named like real workflows and a template | Reads as if CI existed; only `verification.yml` is real | Delete the three workflows until they exist. Write a PR template that requires `verification/sweet verify --pr`. |
| E3 | `benchmarks/` | 5 `.mojo` files | Four comment-only files, one 25-line script, a one-line README | A4 documents running them. DR-23 has no harness. | Delete the placeholders. |
| E4 | `examples/` | 10 examples | README lists 2; two carry "week2" names; `docs/getting-started.md` runs one | S1 forbids promoting examples under the hold | Rename by feature, list all, mark "bootstrap observations, not the V1 surface". |
| E5 | `.omo/run-continuation/*.json` | 1 file | A tool's session state | Transient state in git | Untrack. |
| E6 | `.agents/skills/**` | 85 upstream files (pinned by `skills-lock.json`) plus 4 project skills | Agent skills | Upstream text is not project truth and can contradict the specs | Keep. State in `.kiro/specs/README.md` that skills are tooling, never authority. |
| E7 | `.coderabbit.yaml`, `.greptile/**` | 4 files | Review-tool configs, rewritten at 02:18 | `.greptile/config.json` still contains a literal version ("Mojo >=1.3.0,<1.4.0"). DR-19 is defined by reference to research (C1). | Two small edits. |

---

## 4. Package manager: pixi

**Decision: pixi is the package manager and `pixi.toml` is the only manifest. uv is removed.**

| Factor | pixi | uv |
|---|---|---|
| Where Mojo comes from | `conda.modular.com/max`; `pixi.lock` records `mojo-1.3.0-release.conda` and its SHA-256 | PyPI wheels; `uv.lock` records `mojo 1.3.0`, `mojo-compiler 1.3.0`, `mblack 26.8.0` |
| Who uses it | every documented command in `README.md`, `CONTRIBUTING.md`, `IMPLEMENTATION-ORDER.md`, `docs/`, 7 spec files; `scripts/install-deps.sh`; CI (`.github/workflows/verification.yml`, setup-pixi v0.65.0, `pixi install --locked`) | no command anywhere in the project |
| What it can lock | Mojo, `pkg-config`, the Python interpreter, PyPI packages — one lockfile | Python packages; `pkg-config` is not on PyPI |
| Second copy of the pin | is the source (`pixi.toml`) | `pyproject.toml` repeats `mojo>=1.3.0,<1.4.0`; a second place to update |
| What it builds | the Mojo CLI (`pixi run build-sweet`) | a Python package whose only content is the docstring in `src/sweet/__init__.py` |
| Ratified position | DR-01 and the constitution: "`pixi.toml` is the conda environment source" | "uv builds the Python-side metadata". Under N1 there is no Python side. |

Both install the same compiler today, so the decision rests on what the project runs on, not
on capability. Three facts decide it: everything already runs on pixi; uv's only product here
is an empty Python package; and restated pins have already caused two drifts (report 01,
R1.1: "currently both declare mojo, which is how the drift started"; and the 1.3 bump, which
left 51 spec files and the README on 1.2). No Python file imports `sweet` as a module.

Changes.

1. Delete `pyproject.toml`, `uv.lock`, `.python-version`, `src/sweet/__init__.py`.
   If a Python linter config is needed, use `ruff.toml`.
2. Pin the interpreter in `pixi.toml` (`python = ">=3.11,<3.14"`). Both verification guides
   require Python 3.11+; `.python-version` said 3.10. Change documented `python3 …` commands
   to `pixi run --locked python …`, or state that system Python 3.11+ is required.
3. **Fix `verification/check.py`.** Line 104 passes `marker="Mojo 1.2."`. The freshly
   regenerated `verification/reports/doctor.json` therefore reports `"status": "fail"` with
   "expected 0 with 'Mojo 1.2.'" on the current lock. Read the expected marker from
   `pixi.lock` instead of a literal. Apply the same change to the rule names and prompt text
   in `tools/scripts/spec_loop.py` ("mojo-1.2-vocabulary").
4. Remove `uv.lock` from the fingerprint list in `verification/tooling/gate.py`
   (the list holding `pixi.lock`, `pixi.toml`, `pyproject.toml`, `uv.lock`,
   `scripts/install-deps.sh`).
5. Constitution, "Technology & Dependency Standards": replace the three-file agreement rule
   with: "`pixi.toml` states the range, `pixi.lock` selects the build, no other file states
   either except by quotation with a link, and tools read the lock." Add the amendment row.
6. `.kiro/specs/README.md`, "Toolchain": drop "and uv". Remove `pyproject.toml` from the
   scope list of the `native-runtime-admission` rule in `.greptile/config.json`.
7. Rule for later: uv may return only by a ratified decision that names the Python artifact
   being distributed.

Delete `magic.toml` (a comment; the research report records Magic as deprecated) and
`mojoproject.toml` (a comment; research finding R1 §1.3.4 is still open).

---

## 5. Execution order

Each phase ends with `verification/sweet verify --quick` exiting 0 and the link check of §6
coming back clean. Do not merge phases.

| Phase | Work | Why this order |
|---|---|---|
| 0 | Wait for a quiet tree. Commit or stash the in-flight pass. Record `git status`. | Nothing below is safe while another session edits the same files |
| 1 | Rescues that must precede any move: B1.1, B2.1, B2.2, C1.1 | A move before the rescue loses the only copy of a rule |
| 2 | Decisions A, B, C, D from the owner (§7) | A2, A4 and B6 depend on them |
| 3 | Dissolve the plans: A1, A2, A3 | Removes the three documents that compete with package tasks |
| 4 | Move history and transcripts out: B1.2, B2.3, B3.1 | Reference counts are lowest after phase 3 |
| 5 | One verification guide: B4 | Touches 10 spec links; do it alone |
| 6 | Toolchain: the seven changes of §4 | Makes `doctor` pass again |
| 7 | Thin documents: A4, A5, A6, C5, B5 | Prose only |
| 8 | Delete placeholders and caches: E1–E5, A7, A8 | Nothing depends on them |
| 9 | Add the checks of §6 to the quick profile; run `verification/sweet verify --pr` | Keeps the tree in this shape |

---

## 6. Checks to add

Put these in `verification/tooling/` and register them in the quick profile, next to the
existing source rules (ARCH-001…ARCH-008, SW301). Each one turns a row above into a failure
instead of a convention.

1. **Toolchain agreement.** One function reads the range from `pixi.toml` and the build from
   `pixi.lock`. `check.py` uses it. No other tracked file outside an allow-list (`pixi.toml`,
   `pixi.lock`, `docs/`) contains a Mojo version literal.
2. **Links.** Every relative Markdown link under `.kiro/specs`, the root `*.md` and
   `docs/*.md` resolves.
3. **Owners.** Every `owner` in `verification/registry/invariants.json` is a directory under
   `.kiro/specs/` that is not retired.
4. **Finalized ⇄ registry.** Every Finalized block names at least one claim ID registered in
   `invariants.json`, and that ID resolves.
5. **No binding reference to research.** A spec may mention `docs/research/` only as
   provenance. "governs", "defined in" or "see for definitions" next to a research path fails.
6. **Status vocabulary.** "built & passing", "implemented" and "✅" are allowed only in a
   package `tasks.md`, on a line that also links evidence.
7. **Single copy.** No two tracked Markdown files share a first heading.
8. **Specs point outward only at layers 1 and 2.** List every link from `.kiro/specs` to a
   file outside layers 1 and 2, and fail on any target not in an allow-list: `pixi.toml`,
   `pixi.lock`, `verification/**`, `docs/supported-environments.md`, `sweet/.specify/**`
   and files under `.kiro/specs/`.

---

## 7. Decisions only the owner can make

- **A. Constitution.** Keep it at `sweet/.specify/memory/constitution.md` as layer 1 and trim
  it to principles and amendment rules (recommended; 32 inbound links stay valid), or move it
  under `.kiro/specs/`.
- **B. Spec Kit.** Retire its scripts and prompts and keep the constitution plus templates
  (recommended; the pipeline has never produced an artifact and targets a directory that does
  not exist), or re-point it at `.kiro/specs/` and start using it.
- **C. Tests.** `session-audit.md` says unit and integration tests are excluded;
  `sweet/.specify/templates/overrides/tasks-template.md` says "Tests are OPTIONAL"; A1, A4
  and commit `87280e2` assume they are required. Pick one and write it into the constitution
  and `sweet-verification/requirements.md`.
- **D. Package manager.** Ratify §4 as a constitution amendment.
- **E. Status of the code written under the hold.** S1 calls it observation; A1 calls it
  built and passing. Until the S1 inventory on the 1.3.0 lock exists, every status line should
  say "observation".

---

## 8. Closure checklist

| Row | Done when |
|---|---|
| A1 | No `IMPLEMENTATION-ORDER.md` at the root; `sweet-api-framework/tasks.md` has a "Build order" section; `git grep -n "IMPLEMENTATION-ORDER"` returns nothing |
| A2 | No `session-audit.md`; the test policy is stated in the constitution and `sweet-verification/requirements.md`; `git grep -n "session-audit.md"` returns nothing |
| A3 | `.kiro/specs/porting-backlog.md` exists; no root `TODO.md` and no `docs/todo.md` redirect |
| A4 | `CONTRIBUTING.md` is at most 60 lines and contains no version literal |
| A5 | `README.md` has no status lines and no "to be determined" |
| A6 | `.opencode/AGENTS.md` is a pointer |
| A7, B6 | Decision B applied |
| A8 | One copy of each persona |
| B1 | No `history/` directory under `.kiro/specs`; three deferral lines in `implementation-roadmap.md` |
| B2 | No `http-client-and-logger-enhancement/` under `.kiro/specs`; `invariants.json` has no retired owner; purity contract decided |
| B3 | Transcript under `docs/research/` |
| B4 | Six symlinks gone; one command table |
| B5 | Every research file in a package carries a "Status: evidence" line |
| C1 | `sweet-logger/tasks.md` holds the twelve definitions; `docs/research/README.md` exists |
| C2 | No `docs/research/okf-swarm/drafts/`; the three packages appear in the index |
| C3, C4 | Both reviewed; C3 deleted after triage |
| D | The seven changes of §4; `python3 verification/check.py doctor` exits 0 |
| E1 | `.firecrawl/` untracked and ignored |
| E2 | Three placeholder workflows gone; PR template written |
| E3, E4 | Placeholders deleted; examples renamed and listed |
| E5, E7 | `.omo/` untracked; no version literal in review configs |
| §6 | Eight checks run in `verification/sweet verify --quick` and pass |

---

## 9. Path forward: drafting → finalizing → models → implementation

Where the project is, from its own records:

| Area | State | Source |
|---|---|---|
| Specifications | 34 directories (30 package specs), about 33,600 lines of Markdown; every package a draft except five finalized decisions | `.kiro/specs/README.md` |
| Code | 129 Mojo source files, 42 test files; S1 admits none of it | `mojo-stability.md` |
| Formal claims | 26 registered: 18 model-checked, 4 proved in Lean, 1 in Z3, 5 bound to an implementation symbol, **0 with checked refinement** | `formal/verification-status.md` |
| Release | blocked; 9 open gaps, the first is "implementation refinement for safety-critical claims" | `verification/registry/targets.json` |
| Models on disk | 20 TLA+ models, 3 Lean modules with audits, 5 SMT files, 4 Mojo replay fixtures | `verification/` |
| Experiments | none of the 54 in the research has been run; benchmarks are placeholders | research audit; `benchmarks/` |

The models exist and the code exists. What is almost missing is the link between them. That
link is what makes a model a reference for an implementing agent.

**Stage A — admit one slice.** Run `python3 verification/tooling/stability.py` on the 1.3.0
lock for the smallest closure (HTTP framing and readiness: `src/sweet/http/parser.mojo`,
`src/sweet/reactor/progress.mojo`, `src/sweet/platform/linux.mojo`). Record each required API
as held, unknown or verified with its marker, in the table of `mojo-stability.md`. The result
is either the first admitted slice or a concrete list of blocking APIs to design around.
Do this first: it decides whether the specified result and error types are buildable, and
finalizing specs on unavailable capabilities wastes the pass.

**Stage B — finalize by behavior, not by package.** Keep the Finalized-block convention. Add
two rules so it can be checked: a Finalized block names the registry claim or claims it
settles, and it is written in the same change as the dependent requirements and diagnostics.
Work in the order of the "Work order while implementation waits" table in
`mojo-stability.md`, restricted to what one in-process operation and one worker need. A
package without a Finalized block is not ready for implementation, and that is acceptable.

**Stage C — bind and refine.** For each finalized behavior: name the production symbol in
`invariants.json`; extend a Mojo replay fixture in `verification/replay/` so the real
transition function is driven by model traces; add a positive witness and a control that
fails for the right reason; write the mapping record. Use TLC for temporal claims, Lean for
inductive ones, Z3 for arithmetic and Mojo differential fixtures for observable behavior, as
`sweet-verification/design.md` already assigns.

**Stage D — implement against the oracle.** Each task handed to an agent carries four things:
the Finalized block (the contract), the model and claim IDs (the oracle), the replay command,
and the evidence level required. The five levels are already defined in
`sweet-verification/requirements.md`: specified, model checked, theorem proved,
implementation validated, implementation proved. Done means
`verification/sweet verify --changed` passes and the control still fails. `formal/README.md`
("Agent handoff") already prescribes writing a failing witness before changing a property or
an implementation; adopt it as the task protocol.

Measurement comes after the first operation is correct: DR-23's harness, then the
performance profiles.
