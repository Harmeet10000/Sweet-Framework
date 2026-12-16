# Sweet spec/research loop

`tools/scripts/spec_loop.py` is a resumable, fail-closed loop for drafting or amending
Sweet artifacts with split-context adversarial review. It adapts the Bun rewrite-loop
mechanics in `.agents/skills/bun-rust-rewrite/reference/adapting-to-sweet.md` to
Sweet's spec-first, S1-held workflow.

## What it enforces

- **Scope lock.** Only the repo-relative `--target` files may change. The loop snapshots
  pre-existing dirty files (the Sweet checkout usually has user work in flight) and
  blocks if anything outside targets or the state directory changes.
- **Authorship / review separation.** The author and fixer edit files. Two or more
  review sessions receive only the task brief, target files, diff against the loop
  baseline, and deterministic check results — never the author's or fixer's reasoning.
- **Deterministic gates before review.** Markdown H1/structure, trailing whitespace,
  local link resolution, added-line Mojo 1.2 vocabulary (for `.kiro/specs/**`),
  scope lock, optional `--check-cmd`, and optional `verification/sweet verify`.
- **Falsification verdict.** Reviewers must end with `VERDICT: APPROVE` or
  `VERDICT: CHANGES_REQUIRED`. Missing verdicts block rather than pass.
- **Check/fix and review/fix budgets.** Failed checks are handed to a fixer with a
  bounded retry count; review findings trigger a fixer and another review iteration up
  to `--max-iterations`. Exhaustion ends `blocked`, never `done`.
- **Resumability and accounting.** `state.json` records every step, output path,
  verdict, wall time, opencode token counts (input/output/reasoning/cache), and cost.
  Completed steps are reused on resume; output logs stay under the state directory.
- **External-review handoff.** CodeRabbit can run locally on uncommitted target
  changes; Greptile reviews committed branch diffs only, so it is skipped (not failed)
  when no commits are ahead of the configured base. The loop never commits on its own.

## State directory layout

```
<state>/
  state.json                 resumable config, phase, steps, verdicts, totals
  baseline/<target paths>    copies captured at init; diff/vocab compare against these
  logs/<step>.jsonl          raw opencode JSON events (and checker logs)
  logs/<step>.md             extracted model text, including reviewer findings
  logs/<check>-*.log         deterministic check output
  external/coderabbit.md     captured external review, when requested
  external/greptile.md       captured external review, when requested
```

Because diffs and vocabulary checks compare against `baseline/`, pre-existing dirty
spec files do not trigger false failures; only the loop's own edits are reviewed.

## Usage

New loops default to `openai/gpt-6.3-astra` for the author. Override it with
`--author-model`. The fixer inherits that choice unless you supply `--fixer-model`.
Resuming a loop keeps its saved model choices.

Connect OpenAI in OpenCode or set `OPENAI_API_KEY` in your environment, then check
that `opencode models openai --pure --refresh` lists `openai/gpt-6.3-astra`.
API usage may incur charges.

The example runs two separate Astra reviews. To get reviews from different models,
pass different `--reviewer` values. Create the task file before running `init`.

```sh
# 1. Initialize with a task file and one or more editable target files.
python3 tools/scripts/spec_loop.py init \
  --task docs/research/okf-swarm/SYNTHESIS_TASK.md \
  --target docs/research/okf-swarm/SYNTHESIS.md \
  --state docs/research/okf-swarm/loop-state \
  --reviewer openai/gpt-6.3-astra \
  --reviewer openai/gpt-6.3-astra \
  --max-iterations 3 \
  --external none

# 2. Run (or resume). Exit 0 = done, 1 = blocked/failed.
python3 tools/scripts/spec_loop.py run --state docs/research/okf-swarm/loop-state

# 3. Inspect state, verdicts, token totals, and cost.
python3 tools/scripts/spec_loop.py status --state docs/research/okf-swarm/loop-state

# 4. Re-run deterministic checks without calling a model.
python3 tools/scripts/spec_loop.py checks --state docs/research/okf-swarm/loop-state

# 5. External review after convergence. For CodeRabbit, commit nothing first if you
#    want local uncommitted review; for Greptile, commit the loop's owned files on a
#    branch first, then:
python3 tools/scripts/spec_loop.py external --state docs/research/okf-swarm/loop-state --tool both
```

Optional deterministic commands and verification profiles:

```sh
--check-cmd "python3 verification/tooling/stability.py"
--verify quick          # uses verification/sweet verify --quick
--vocab-warn-only       # report vocabulary issues without failing (not default)
--external both         # run CodeRabbit after convergence; Greptile only if ahead of base
--greptile-base main
```

## Phases

1. `author` — author reads task and sources, writes only targets.
2. `author-check-*` — deterministic checks; failed checks go to `author-fix-*`.
3. `review` — each reviewer sees task + target + baseline diff + checks only.
4. `iter-N-fixer` — fixer addresses blocking review findings; checks run again.
5. Repeat review until all reviewers return `APPROVE` or `--max-iterations` is hit.
6. Optional external CodeRabbit/Greptile capture.

## Known boundaries

- The loop does not implement Sweet code under the S1 hold; use `verification/sweet`
  and `verification/tooling/stability.py` as the implementation gates.
- `opencode` models can still edit out of scope if permissions permit; the scope check
  detects and blocks the run after the edit, but prevention still relies on the checkout
  being dedicated to the loop or on opencode permissions. Do not run concurrent agents
  in the same checkout while a loop is active.
- Token/cost figures come from opencode's JSON events and include cached input; free
  models report cost 0. Treat them as accounting telemetry, not a quality score.
- Greptile requires committed changes; the loop is intentionally read-only with respect
  to git history. Commit only owned files on a branch before invoking the Greptile step.
- Reviewer agreement is not proof: the deterministic checks and later human/owner review
  remain the authority for promotion into `.kiro/specs/`.
