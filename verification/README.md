# Sweet verification

Run from the repository root on Linux x86-64. Use Python 3.11+, Pixi, a JDK, curl, unzip, tar, zstd, GNU binutils, sha256sum and a C compiler for independent experiment harnesses. These tools are separate from application builds. Allow the initial downloads and compiler setup to finish before measuring feedback time.

```sh
pixi install --locked
bash verification/setup.sh all
python3 verification/check.py doctor
verification/sweet verify --quick
verification/sweet verify --pr
```

The installer checks downloaded archives for TLC 1.7.4, Lean 4.22.0 and Z3 4.15.4. The Linux Z3 build needs glibc 2.39. Use [the runbook](../.kiro/specs/formal/README.md) to run a single proof or model. The old Kiro paths are symlinks. Do one run at a time per checkout. Each run replaces reports of the same name.

## Mojo stability and protocol design

Run `python3 verification/check.py pipeline` with TLC alone after setup. The
[execution model](../.kiro/specs/sweet-api-framework/execution-model.md) explains its bounds.
Run `python3 verification/tooling/stability.py` for compiler diagnostics from six concrete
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
verification/sweet effects users.get
verification/sweet effects CreateUser
verification/sweet simulate --scenario task-commit-after-disconnect --seed 847291 > /tmp/sweet-trace.json
verification/sweet replay /tmp/sweet-trace.json
verification/sweet simulate --seed 847291 --minimal
verification/sweet replay verification/regressions/stale-confirmation.json
verification/sweet simulate --seed 847291 --workers 2 --virtual-time 60s > /tmp/sweet-recovery.json
verification/sweet replay /tmp/sweet-recovery.json
```

The users.get command reads the shared Mojo declaration and follows its ports through the AX snapshot. It includes dependency paths and the declaration revision. CreateUser is an explicit example. Unknown operations expand to all obligations with an incomplete status. The simulator accepts synthetic data only. The minimized prefix isolates a stale confirmation after slot reuse. Full replay checks exactly one current-lease acknowledgement and eventual buffer release. The timer comparison uses a small test wheel. The production scheduler, distributed providers and incident recorder remain open.

The native driver compares direct ELF objects, GNU link maps and recursively resolved object paths and hashes for the HTTP and TCP examples, CLI and transport utility with a minimal Mojo build. It also observes glibc loading while the CLI scans sources. It copies only the required sources and never starts a server. The verification profiles exclude unit and integration suites. It still uses the repository's locked compiler. Review compiler archive contents and dynamic loading during live requests and failures separately. See [the migration contract](../.kiro/specs/sweet-api-framework/native-migration.md). The [optional Pydantic oracle](../.kiro/specs/sweet-validator/tasks.md) runs in an isolated environment outside these profiles.

## Change the checks

Read the [invariant registry](registry/invariants.json), [assumptions](registry/assumptions.json), [evidence contract](../.kiro/specs/formal-verification-methodology/design.md) and [gap audit](../.kiro/specs/session-audit.md). Add a reachable state, an independently failing control and named implementation evidence when available. For ARCH-008 review each changed property, bound and assumption. Compare the hashes returned by `tooling.architecture.fingerprint()` from this directory with [bounds.json](registry/bounds.json). Record why the evidence changed. Preserve the prior counterexample. Never accept a timeout, syntax error or build failure as a killed mutant.

## Inspect a single claim

Run `python3 verification/check.py readiness` for the slot and write decisions, `python3 verification/check.py lifecycle` for startup and drain or `python3 verification/check.py router` for abstract trie lookup. For the complete evidence ledger run the PR profile and inspect `verification/reports/pr.json`. The source hash records the file at evaluation time. Only the five validated mappings have an implementation observation. A missing symbol, witness, rejected mutation or model configuration blocks a pass. The command log digest identifies the exact run. Reports share log filenames, so archive them as a set before running another profile.

The HTTP projection treats an entire head as one token. The readiness projection covers two response bytes. Queue histories cover sequential drop-on-full at capacity two. The timer wheel and provider graph are independent pilots. Release still requires concurrent and production evidence, protocol corpora, native dependency provenance and measurements.
