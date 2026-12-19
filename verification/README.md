# Sweet verification

Run from the repository root on Linux x86-64. Use the Python interpreter in [the locked Pixi environment](../pixi.toml) for these commands. Also provide a JDK, curl, unzip, GNU tar, zstd, GNU binutils, sha256sum and a C compiler for independent experiment harnesses. These tools are separate from application builds. Allow the initial downloads and compiler setup to finish before measuring feedback time.

```sh
pixi install --locked
bash verification/setup.sh all
pixi run --locked python verification/check.py doctor
pixi run --locked python verification/sweet verify --quick
pixi run --locked python verification/sweet verify --pr
```

The installer checks SHA-256 before using [TLC 1.7.4](https://github.com/tlaplus/tlaplus/releases/tag/v1.7.4),
[Lean 4.22.0](https://github.com/leanprover/lean4/releases/tag/v4.22.0) and Z3 4.15.4.
The Linux Z3 build needs glibc 2.39. The tool cache lives at
`${XDG_CACHE_HOME:-$HOME/.cache}/sweet-formal`. Allow about 2.3 GiB for Lean including
the 394 MB archive. The installer leaves the global toolchain unchanged. Run one
command at a time per checkout to avoid overwriting the same reports. See
[single targets](#inspect-a-single-claim) for narrower setups.

## Mojo stability and protocol design

Run `pixi run --locked python verification/check.py pipeline` with TLC alone after setup. The
[execution model](../.kiro/specs/sweet-api-framework/execution-model.md) explains its bounds.
Run `pixi run --locked python verification/tooling/stability.py` for compiler diagnostics from six concrete
targets. Exit 1 indicates blocked or awaiting marker review, 2 indicates an incomplete
audit. The release profile includes this report and retains the [S1 hold](../.kiro/specs/sweet-api-framework/mojo-stability.md).
Passing formal and PR checks grant no API clearance.

## Choose a profile

| Flag | What runs | Feedback goal |
|---|---|---|
| `--quick` | Registry, source rules, bounds disclosure, 880 legal orders, 96 virtual-clock recoveries, timer differential and compilation of the Mojo CLI | 10 s |
| `--changed` | Quick checks and affected targets for changes from HEAD including staged, deleted and untracked files. Unknown paths trigger the full suite | 60 s |
| `--pr` | Local checks, formal suite, Mojo builds, ELF audit, effect experiments and AX pilots | 600 s |
| `--extended` | PR suite with 10,000 virtual recovery and timer seeds. Formal bounds stay unchanged | 7,200 s |
| `--release` | Extended plus the blocking evidence register in [targets](registry/targets.json) | Evidence dependent |

Goals report elapsed time. Actual tool timeouts produce inconclusive results. Never reduce the state space automatically. The CLI prints JSON. Exit 0 means the requested scope passed, 1 means failed, blocked or incomplete and 2 means invalid invocation or inconclusive. Inspect `verification/reports/<profile>.json`, the sibling coverage Markdown and the named logs. Reports bind HEAD and a working-input fingerprint. The tool never reuses results. A successful row additionally requires its registered observations and control. JSON records include artifact hashes, replay commands, source mappings and the subset of validated symbols. Several IDs share a target and can fail together. Release stays blocked independently of the gap list while refinement is absent. No claim here proves compiled implementation refinement.

## Reproduce and minimize

```sh
pixi run --locked python verification/sweet effects users.get
pixi run --locked python verification/sweet effects CreateUser
pixi run --locked python verification/sweet simulate --scenario task-commit-after-disconnect --seed 847291 > /tmp/sweet-trace.json
pixi run --locked python verification/sweet replay /tmp/sweet-trace.json
pixi run --locked python verification/sweet simulate --seed 847291 --minimal
pixi run --locked python verification/sweet replay verification/regressions/stale-confirmation.json
pixi run --locked python verification/sweet simulate --seed 847291 --workers 2 --virtual-time 60s > /tmp/sweet-recovery.json
pixi run --locked python verification/sweet replay /tmp/sweet-recovery.json
```

The users.get command reads the shared Mojo declaration and follows its ports through the AX snapshot. It includes dependency paths and the declaration revision. CreateUser is an explicit example. Unknown operations expand to all obligations with an incomplete status. The simulator accepts synthetic data only. The minimized prefix isolates a stale confirmation after slot reuse. Full replay checks exactly one current-lease acknowledgement and eventual buffer release. The timer comparison uses a small test wheel. The production scheduler, distributed providers and incident recorder remain open.

The native driver compares direct ELF objects, GNU link maps and recursively resolved object paths and hashes for the HTTP and TCP examples, CLI and transport utility with a minimal Mojo build. It also observes glibc loading while the CLI scans sources. It copies only the required sources and never starts a server. These profiles cover formal checks and observations with the locked compiler. Record any required unit and integration results separately under the [evidence policy](../.kiro/specs/sweet-verification/requirements.md). Review compiler archive contents and dynamic loading during live requests and failures separately. See [the migration contract](../.kiro/specs/sweet-api-framework/native-migration.md). The [optional Pydantic oracle](../.kiro/specs/sweet-validator/tasks.md) runs in an isolated environment outside these profiles.

## Change the checks

Read the [invariant registry](registry/invariants.json), [assumptions](registry/assumptions.json), [evidence contract](../.kiro/specs/formal-verification-methodology/design.md) and [active work](../.kiro/specs/sweet-api-framework/tasks.md#active-design-and-formal-work). Add a reachable state, an independently failing control and named implementation evidence when available. For ARCH-008 review each changed property, bound and assumption. Compare the hashes returned by `tooling.architecture.fingerprint()` from this directory with [bounds.json](registry/bounds.json). Record why the evidence changed. Preserve the prior counterexample. Never accept a timeout, syntax error or build failure as a killed mutant.

## Inspect a single claim

For a single target, use `pixi run --locked python verification/check.py TARGET`
from the root. For example, with Pixi installed, start the HTTP projection with
`bash verification/setup.sh tlc` and `pixi run --locked python verification/check.py http`.
The queue, readiness, request and HTTP projections need Java and the locked
Mojo compiler. For the Lean targets alone use `bash verification/setup.sh lean`.
For the SMT target use `bash verification/setup.sh z3`.

The [target inventory](verification-status.md) links claims to sources and remaining
work. Counts below describe prior scopes. Only the command output for the chosen
inputs establishes an observation.

| Target | Scope in the original runbook | Required failures caught by that command |
|---|---|---|
| `ring` | 9,841 histories match Sweet's queue. 137 publication states checked with conditional head progress | Full aliases empty, early publication, missing release fairness, deadlock |
| `http` | 147 states check the first CRLFCRLF boundary over six abstract inputs and 48 states check body and suffix. Seven states check header pairs. Twenty-five request observations agree with the native decoder | Framing conflict, early completion, lost prefix on read, deadlock |
| `arena` | Eleven Lean goals checked in a clean Lake project and audited for axioms | Removing epoch advancement or the borrower guard breaks the proof |
| `request` | 278 prefixes agree with the Mojo fixture | Early release and stale delivery |
| `jobs` | 22 transaction and lease states including failure and retry | Reuse after uncertain commit and stale acknowledgement |
| `pipeline` | 417 states for two requests, all partitions, partial writes and abort. Requires TLC only | Dropped suffix and overwritten response |
| `readiness` | 48 histories agree with the epoll generation and write decisions | Stale readiness and skipped unsent bytes |
| `lifecycle` | 21 states include partial startup, retry and drain | Forward cleanup, destruction under load, deadline extension and one-shot body replay |
| `router` | Four axiom-audited Lean goals for a byte trie including registration and a node visit bound | Reversed branch and double counting |
| `timer` | 98 states with late dispatch | Missing dispatch |
| `smt` | Guarded allocation agrees with 128-bit reference | Overflow witness |
| `all` | All eleven targets and their controls | Any unexpected success, wrong failure or missing evidence blocks the run |

Each target prints JSON. Exit 0 indicates expected outcomes, 1 a mismatch,
and 2 a setup, invocation or timeout problem. Check `target`, `results`, `tools`,
`inputs_sha256`, `refinement_proved` and `replay`. A successful `doctor` establishes
tool availability only. [Runner controls](test_check.py) are separate from
the profiles above.

For the complete evidence ledger, inspect `verification/reports/pr.json` from
the PR profile. The source hash records the file at evaluation time. Each mapped
symbol needs a witness, a rejected control and a model configuration. The
command log digest identifies the run. Archive logs together before the next
profile replaces them.

The HTTP projection treats an entire head as one token. The readiness projection covers two response bytes. Queue histories cover sequential drop-on-full at capacity two. The timer wheel and provider graph are independent pilots. Release still requires concurrent and production evidence, protocol corpora, native dependency provenance and measurements.

## Resolve a failure

1. Read the current command's JSON in `verification/reports/<target>.json`.
   Logs are ignored by Git. Copy the failing logs before rerunning. Save minimized cases
   as test data, excluding secrets. Never commit the tool cache.
2. For a queue mismatch the first failing history is in breadth-first order. Compare
   `Ring.log` and `queue.log`. For example history 5 is put(1), put(2). History 18 adds
   take and must return 1 with 2 remaining. See [the mapping](../.kiro/specs/formal-verification-methodology/design.md#queue-replay).
3. For a TLC failure inspect the first state that violates the named invariant. Compare
   `Ring-AliasFull.log`, `Publication-EarlyPublish.log`, `Publication-Unfair.log`,
   `HttpBoundary-LosePrefix.log` and `Deadlock.log` for examples of expected failures.
   A parse error, unexpected exit or empty trace is a failed check.
4. For Lean read `lake.log`, then `audit.log` and `stale-epoch.log`. A new axiom, a
   missing goal or an admitted proof invalidates the result. Reproduce in a clean
   temporary build with `check.py arena`.
5. On a timeout preserve the original failing input. Reduce one independent
   bound locally to diagnose growth. Record both bounds. A smaller pass leaves the
   original check inconclusive. Do not suppress deadlock checking or loosen the oracle.

## Publish matching evidence

Use the [failure report template](failure-report.md) for unexpected failures,
missing observations and incomplete runs. Attach the input digest, changed
assumption, witness or failing trace, exact command and remaining gap to the
[owning task](../.kiro/specs/formal-verification-methodology/tasks.md). Keep
model controls separate from application failures.

After a full profile, use `pixi run --locked python verification/summarize.py pr`,
substituting `extended` or `release` for the profile actually run. Append `--publish`
to refresh the generated section of [verification status](verification-status.md)
before another command replaces the logs. The [summary tool](summarize.py)
requires matching inputs, logs, witnesses, controls, source hashes and claim
mappings. Publishing leaves the hand-maintained inventory in the input digest
and excludes its own generated section. A complete observation set can still
report a blocked release.
