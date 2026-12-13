# Verify one Sweet change

Use the [top-level verification runner](../../../verification/README.md) from the repository root. Local links preserve older commands. The [target index](verification-status.md)
maps all 12 verification tasks to their actual Mojo sources and next missing evidence.
The [methodology](../formal-verification-methodology/design.md) defines what each result
means. These tools are separate from the [Mojo runtime](../sweet-api-framework/native-migration.md).

## First run

On Linux x86-64 use Python 3.11+, Java, curl, GNU tar, unzip, zstd, sha256sum and Pixi.
The queue, readiness, request and HTTP projections use the locked Mojo environment in addition to Java and Python. The arena proof requires only Python and the Lean
distribution after setup. To check the parser pilot first, use these two commands.

```sh
bash .kiro/specs/formal/setup.sh tlc
python3 .kiro/specs/formal/check.py http
```

For the complete pilot suite, including the queue adapter and Lean, run the following.

```sh
pixi install --locked
bash .kiro/specs/formal/setup.sh all
python3 .kiro/specs/formal/check.py doctor
python3 .kiro/specs/formal/check.py all
```

The setup script checks SHA-256 before using [TLA+ tools 1.7.4](https://github.com/tlaplus/tlaplus/releases/tag/v1.7.4)
and extracting [Lean 4.22.0](https://github.com/leanprover/lean4/releases/tag/v4.22.0).
The Lean archive is about 394 MB. Allow roughly 2.3 GiB for the extracted cache and archive. Cache location
is `${XDG_CACHE_HOME:-$HOME/.cache}/sweet-formal`. No sudo, global toolchain selection
or vendor build. Once provisioned, checks need no external service. Run one check at a
time per checkout because commands reuse report names.

## Choose the smallest relevant command

| Command from root | Passing evidence | Required failures caught by that command |
|---|---|---|
| `python3 .kiro/specs/formal/check.py ring` | 9,841 histories match Sweet's queue. 137 publication states checked with conditional head progress | Full aliases empty, early publication, missing release fairness, deadlock |
| `python3 .kiro/specs/formal/check.py http` | 147 states check the first CRLFCRLF boundary over six abstract inputs and 48 states check body and suffix. Seven states check header pairs. Twenty-five request observations agree with the native decoder | Framing conflict, early completion, lost prefix on read, deadlock |
| `python3 .kiro/specs/formal/check.py arena` | Eleven Lean goals checked in a clean Lake project and audited for axioms | Removing epoch advancement or the borrower guard breaks the proof |
| `python3 verification/check.py request` | 278 prefixes agree with the Mojo fixture | Early release and stale delivery |
| `python3 verification/check.py jobs` | 22 transaction and lease states including failure and retry | Reuse after uncertain commit and stale acknowledgement |
| `python3 verification/check.py pipeline` | 417 states for two requests, all partitions, partial writes and abort. Requires TLC only | Dropped suffix and overwritten response |
| `python3 verification/check.py readiness` | 48 histories agree with the epoll generation and write decisions | Stale readiness and skipped unsent bytes |
| `python3 verification/check.py lifecycle` | 21 states include partial startup, retry and drain | Forward cleanup, destruction under load, deadline extension and one-shot body replay |
| `python3 verification/check.py router` | Four axiom-audited Lean goals for a byte trie including registration and a node visit bound | Reversed branch and double counting |
| `python3 verification/check.py timer` | 98 states with late dispatch | Missing dispatch |
| `python3 verification/check.py smt` | Guarded allocation agrees with 128-bit reference | Overflow witness |
| `python3 .kiro/specs/formal/check.py all` | All eleven targets and their controls | Any unexpected success, wrong failure or missing evidence blocks the run |

The active profiles exclude unit and integration suites. Use the model mutations, counterexamples, Lean axiom audit and SMT witnesses for formal evidence. The [pre-existing runner checks](test_check.py) are separate from these profiles.

Each `check.py` command prints one JSON document. Exit 0 means the requested checks matched their
expected outcomes. Exit 1 signals a mismatch. Exit 2 covers setup, invocation or timeout
problems. A tool error cannot satisfy a negative test. Review `target`, `results`,
`tools`, `inputs_sha256`, `refinement_proved` and `replay`. A passing `doctor` only checks
tool availability. An earlier report does not establish the state of a changed checkout.

## Resolve a failure

1. Read the current command's JSON in `.kiro/specs/formal/reports/<target>.json`.
   Logs are ignored by Git. Copy the failing logs before rerunning. Save minimized cases
   as test data, excluding secrets. Never commit the tool cache.
2. For a queue mismatch the first failing history is in breadth-first order. Compare
   `Ring.log` and `queue.log`. For example history 5 is put(1), put(2). History 18 adds
   take and must return 1 with 2 remaining. See [the mapping](../formal-verification-methodology/design.md#queue-replay).
3. For a TLC failure inspect the first state that violates the named invariant. Compare
   `Ring-AliasFull.log`, `Publication-EarlyPublish.log`, `Publication-Unfair.log`,
   `HttpBoundary-LosePrefix.log` and `Deadlock.log` for examples of expected failures.
   A parse error, unexpected exit or empty trace is a failed check.
4. For Lean read `lake.log`, then `audit.log` and `stale-epoch.log`. A new axiom, a
   missing goal or an admitted proof invalidates the result. Reproduce in a clean
   temporary build with `check.py arena`.
5. On a 60-second timeout preserve the original failing input. Reduce one independent
   bound locally to diagnose growth. Record both bounds. A smaller pass leaves the
   original check inconclusive. Do not suppress deadlock checking or loosen the oracle.

## Agent handoff

Pick one row. Reproduce the nearest existing check. Write a failing witness before
changing the property or implementation. Add a control that fails for the right reason.
Run the focused check, then `all`. Attach the exact command, input hash, failing trace
or positive witness, changed assumption and remaining gap to the [task](../formal-verification-methodology/tasks.md).
Update the index when evidence changes. A stub blocks implementation evidence only.
Continue model work and explicitly identify what remains untested.

## Publish matching evidence

After a full run use `python3 .kiro/specs/formal/summarize.py pr` or substitute `release` after the release profile. Append `--publish` to refresh the generated section of [verification status](verification-status.md). The [summary tool](summarize.py) checks the current inputs, named commands, logs, witness and control artifacts, source hashes, claim denominator and implementation symbols. It refuses to publish a mix of results from different runs. Publish before running any command that replaces the logs. A blocked release can have a complete observation set. The snapshot still reports the block.

Use the [failure report template](failure-report.md) for missing observations, unexpected counterexamples and incomplete runs. Keep model controls separate from application failures.
