# Run the Sweet AX experiments

**Evidence only.** These pilots illustrate the [owning requirements](../requirements.md). Their results apply only to the exercised inputs and build.

Use Python 3.11+, the locked Linux x86-64 Pixi environment, GNU binutils and the
[formal TLC setup](../../../../verification/README.md). Run from the repository root. No vendor
build, database, production service, API keys, model calls or application startup.
Python orchestrates test fixtures only. No product CLI has been installed.

```sh
pixi install --locked
bash verification/setup.sh tlc
python3 .kiro/specs/sweet-agent-experience/experiments/verify.py
```

Expect exit 0 and a JSON report. A mismatch fails the run. The runner builds
temporary copies, executes pinned local tools and writes ignored TLC logs and a
history under `experiments/reports/`. Keep failed logs before the next run.

## Try individual commands

```sh
AX=.kiro/specs/sweet-agent-experience/experiments
python3 "$AX/ax.py" discover
python3 "$AX/ax.py" inspect
python3 "$AX/ax.py" explain
python3 "$AX/ax.py" impact --changed Db
python3 "$AX/ax.py" verify --changed Arena
python3 "$AX/ax.py" fix --max-id 7
python3 "$AX/ax.py" diff --max-id 7
python3 "$AX/traces.py" counterexample
python3 "$AX/traces.py" replay
python3 "$AX/traces.py" simulate --seed 1212
```

`ax.py verify` **only selects checks**. The top-level `verify.py` actually runs the
experiments. `fix` returns a preview only. Use these negative controls individually.
The first two should exit 1. The third should exit 2.

```sh
python3 "$AX/ax.py" check --missing-db
python3 "$AX/ax.py" impact --changed unknown
python3 "$AX/ax.py" fix --max-id -1
```

## Observations from 2026-12-12

| Question | Measured result on Mojo 1.2.0 (2016d0cd) | Limits |
|---|---|---|
| Can one declaration drive behavior and tooling? | Three compiled variants, 24 observations each. All three rejected a projection falsely mapping Denied to 200. Tightening the bound changed 8 outcomes. Description-only change left the 47-byte optimized `.text` identical | Status decision only. No wire server, allocation or throughput claim |
| Can we preview a semantic edit? | Reapplication empty. Rejected stale, ambiguous, overlapping and misdirected edits, and refused an unsupported major | One literal field in a restricted Mojo grammar |
| Can the graph safely narrow checks? | 600 selections on 100 seeded DAGs matched independent forward expansion. A cycle, missing provider and unknown target widened to the full set | Synthetic provider edges. A removed Db edge still selects both former consumers through the old snapshot |
| Can editor and CLI share a result? | Same missing-provider record, hover text and proposed edit. Two stale actions refused. Three position cases covered an emoji, a combining mark after CRLF and a split code point | In-memory editor adapter. No production LSP process |
| Can we limit exploration? | 11 CLI scenarios reproduced byte-for-byte across hash seeds. Six requested fields preserved in 263 bytes vs 2,171 for the complete fixture bundle | Canonical data payload only. The complete bundle includes the graph and four invariant entries |
| Can a model failure reproduce in Mojo? | TLC violated OriginalOnly on timeout then write completion. Faulty Mojo reported stale delivery at event 2. Corrected Mojo retired without delivery. Both delivered to generation 1 in reverse order. Six invalid histories rejected | Fixed single-slot fixture, no production capture or checked refinement |

### Optional token measurement

Use a disposable verification environment. The first run fetches the tokenizer's
encoding table. Only the fixed fixture data is counted locally. No source is sent to
a model. The default test run has no tokenizer dependency.

```sh
ENV_DIR=$(mktemp -d)
pixi run --locked python -m venv "$ENV_DIR/ax"
"$ENV_DIR/ax/bin/python" -m pip install tiktoken==0.12.0
"$ENV_DIR/ax/bin/python" .kiro/specs/sweet-agent-experience/experiments/verify.py --tokens
```

With o200k_base, canonical `explain` data used 72 tokens and the full bundle used 558.
The preserved facts were ID, summary, source, requirements, input and responses.
This measures the selected answer, excluding transport, prompts, reasoning and commands.
There were zero live coding-agent trials. See the [evaluation design](../agent-evaluations.md).

## How to extend a pilot

* [declarations.mojo](declarations.mojo) supplies literals to both [compiled projection](inspect_route.mojo)
  and [dispatch export](runtime.mojo). The [host reader](ax.py) must agree with the
  compiled projection. Add a malformed variant and a compiled behavior oracle for each change.
* [graph.json](graph.json) supplies synthetic edges. Change the graph generator and the
  independent oracle separately. [editor.py](editor.py) maps shared facts to editor ranges.
* [Waiter.tla](Waiter.tla) and [Waiter.cfg](Waiter.cfg) describe a pending write.
  [traces.py](traces.py) requires TLC exit 12 and the named invariant on the mutant.
  [replay.mojo](replay.mojo) consumes validated event names only. Expand the allowed
  event vocabulary explicitly and add an unsupported, stale and truncated example.
* [verify.py](verify.py) checks the measurements and controls. Counts are fixtures,
  never targets to hard-code into product behavior. Confirm the underlying cause
  before updating a baseline.
