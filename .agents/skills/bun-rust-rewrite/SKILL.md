---
name: bun-rust-rewrite
description: Run a large language port or multi-agent implementation loop the Bun Zig→Rust way — prep guides before code, split-context adversarial review, a 3-file trial, compiler/test/CI work queues, and token/cost honesty. Use when planning or executing a big port/rewrite, a mechanical translation, a spec-to-implementation loop with many agents, or when asked to de-risk a large generated-code change. In Sweet, read reference/adapting-to-sweet.md first (S1 hold, verification gates).
---

# Bun Rust rewrite — large ports without praying

Distilled from Jarred Sumner's "Rewriting Bun in Rust" (2026-07-08).
Sources: `reference/source-notes.md`. Sweet adaptation: `reference/adapting-to-sweet.md`
(read it before applying any of this inside Sweet).

## When this skill applies — and when it doesn't

Applies when **all** of these hold:

1. There is a language-independent oracle: a test suite, differential corpus, or spec
   conformance set that does not depend on the implementation language.
2. The port can be **mechanical**: same architecture, minimal behavioral change,
   idiomatic cleanup deferred to after the port ships.
3. A human owns the loop and will read outputs, not just merge results.

If there is no independent oracle, stop. A rewrite loop without one is unverifiable
generation. Fix the oracle first (or shrink the port to what the oracle covers).

## Decision gate (answer before any code)

- **Incremental or all-at-once?** Bun chose all-at-once: incremental migration leaves
  temporary compatibility code that must be maintained and eventually deleted.
- **Mechanical or idiomatic?** Mechanical first. "Do the rewrite that looks like we
  transpiled" our source; refactor to idiomatic target-language style only after the
  port passes. Every idiomatic deviation is an unreviewed behavior change.
- **Name the alternative honestly.** Bun's counterfactual was not "rewrite by hand in a
  year" — it was "keep fixing lifetime bugs forever." State yours; if doing nothing is
  actually fine, do nothing.

## Phase 0 — Prep work (no code yet)

Spend real time here; it is the cheapest leverage in the whole loop.

1. **Porting guide** (`PORTING.md`-style): map source patterns/types/idioms to target
   patterns/types. Include: naming, error handling, assertion semantics, integer
   division/rounding, bounds-check behavior per build profile, comptime/macro vs
   runtime, evaluation laziness (eager arg vs lazy closure), placeholder constants
   (forbidden — see regression classes).
2. **Lifetime/ownership map** (`LIFETIMES.tsv`-style): every struct field, traced
   through control flow: arena-scoped, refcounted, borrowed-from-GC/FFI, escapes or
   not. Fields with hard lifetimes get explicit proposals. This map is a deliverable,
   not a byproduct.
3. **Adversarially review the guides together** (2 reviewers, split context), resolve
   conflicts, then a human reads them. Guide conflicts become code conflicts at scale.

## Phase 1 — Trial run on 3 files

Before bulk translation, port a tiny representative slice (Bun: 3 of 1,448 files):

- 1 implementer writes the port.
- 2 adversarial reviewers check behavior-match and guide compliance.
- 1 fixer applies accepted fixes.
- Revise the guides from trial findings. Only then scale.

## Phase 2 — The loop (roles are the control)

```
while task = queue.pop():
  result   = implementer(task)            # authorship context
  feedback = reviewers(result, diff_only)  # ≥2, separate contexts, assume wrong
  apply(fixer, feedback, result)
```

Non-negotiables:

- **Split context.** Reviewers get the diff (and oracle), *not* the implementer's
  reasoning. The implementer doesn't review; the reviewer doesn't implement.
  Bun: "1 implementer, 2 or more adversarial reviewers per implementer."
- **Reviewer job is falsification**: exhaustively argue why the change is wrong.
  Compilation success is not correctness — all three of Bun's published caught bugs
  compiled cleanly.
- **Fix the process, not the instance.** When something goes wrong, edit the loop
  prompt/guides, don't hand-fix one output. Bun's examples: banning `git stash`/
  `reset`/slow commands inside parallel loops (agents were destroying each other's
  worktree state); banning stub-outs ("get it to compile" ≠ stub the function);
  rejecting workaround-justifying comment paragraphs:
  > "If you need a paragraph-long comment to justify why the workaround is OK, the code is wrong — fix the code."
- **Human monitors and edits the loop**, reading outputs for issues. The human's job
  moves up a level: guide design, loop rules, merge judgment. Bun ran this for most
  of the 11 days: *"I monitored workflows — manually reading the outputs to check for
  issues and bugs, and prompting Claude to edit the loop to fix things."*

### How Bun actually ran it (the juicy specifics)

The ~50 dynamic workflows were separate loops, one per stage: (1) generate the
porting guide, (2) mechanically port every `.zig` → `.rs` against `PORTING.md` +
`LIFETIMES.tsv`, (3) fix every crate's compiler errors, (4) make subcommands work
(`bun test`, `bun build`), (5) make the whole test suite pass, (6) refactors/cleanup.
The lifetime map itself was a workflow: *"read every struct field within every
single file and trace the control flow… propose a lifetime… then use 2 adversarial
review agents… then apply any feedback and serialize into a LIFETIMES.tsv"* — guides
first, code second, and the guides were adversarially reviewed *together*.

Context split, exactly as published (Firecrawl widget transcript):

- **Implementer context:** the Zig original, the port plan, its own reasoning.
- **Reviewer context:** *"only the diff. told to assume the code is wrong."*

All three published catches **compiled clean** — proof that review, not compilation,
was the correctness gate:

| File | Bug | Fix commit |
|---|---|---|
| `src/runtime/api/bun/js_bun_spawn_bindings.rs` | `Box<uv::Pipe>` dropped at arm end while async `uv_close` still held the raw pointer → UAF, then double-free in `on_pipe_close` | `f0a454376c7` — `Box::leak(pipe).close(...)` |
| `src/runtime/node/node_fs.rs` | `trunc` on −1.5 gave `nsec: -500_000_000` (invalid timespec) | `7cc88f00141` — `floor()` keeps nsec ∈ [0, 1e9) |
| `src/css/values/color.rs` | Eager `unwrap_or(1.0 - second.percentage.unwrap())` panics before the lazy branch is taken | `90111846a14` — `unwrap_or_else` |

Execution wrinkles that shaped the loop (each fixed by editing the loop, not by
hand-repairing output):

- ~2 minutes into bulk porting, one agent ran `git stash`, another `git stash pop`,
  another `git reset HEAD --hard` — agents destroying each other's state. Fix: never
  `git stash`/`reset`; the only permitted git is committing specific owned files.
  No `cargo`, no slow commands inside loops. Per-agent worktrees were rejected because
  the repo was too big (disk) and the port had to compile together eventually →
  4 workflow shards × 16 agents = 64 concurrent, each committing/pushing its files.
- Forgotten EC2 IOPS: one slow `grep` froze disk I/O for minutes and bent the commit
  punchcard. Parallel loops are I/O-bound systems; budget boring resources first.
- Compiler queue (phase D replay, 1,610 real commits on 2026-05-06): `cargo check`
  wrote ≈16,000 errors to a file grouped by crate/file; 64 agents across 16 loops /
  4 worktrees ran 1-fix / 2-review / 1-apply per crate, committing per crate. Widget
  snapshot mid-run: ≈8,894 errors left, 715 fix commits. Heaviest crates:
  `bun_runtime` 270, `bun_bundler` 252, `bun_sql` 67 fix commits.
- Bulk port peak: ~1,300 lines/minute, first 100-file draft batch → PR #30412,
  peak 58 commits/minute and 695 commits/hour; landed diff +1,009,272 lines
  (6,502 non-merge commits on the punchcard; 6,778 in the Stats heading — the post
  never reconciles these, cite both). *"Absolutely none of it worked yet."*

## Phase 3 — Work queues, in order

Turn each stage into a sharded queue; never one giant "make it work" prompt:

1. **Bulk translation** — file-by-file against the guides. Shard into a few worktrees;
   no slow/global commands inside loops (no whole-repo builds, no VCS mutation beyond
   committing owned files).
2. **Compiler errors as a queue** — group errors by file/module, fix per unit,
   2 reviewers + 1 fixer. Cyclical-dependency splits (one unit → many crates/modules)
   are the trickiest class; pre-classify placement in a written map first.
3. **Smoke milestones** — compiles → `--version`/startup → one subcommand/test file →
   per-subcommand stack-traces-as-files queue.
4. **Local tests** — shard by folder, save each failing trace to a file, fix per trace.
   Isolate resource hogs (cgroups/unit limits): leak tests, socket-exhausting stress
   tests, and 10k-process tests will crash an unisolated machine — Bun's did, repeatedly.
5. **CI burndown** — loop per platform until green. Track failing-file count (Bun:
   972 → 23 in two days → Linux green ~1.5 days later).
6. **Verify tests actually ran** — manually confirm nothing was skipped/deleted/disabled
   before claiming green. Bun's merge gate: "100% of the test suite passed in CI on all
   platforms (and I manually verified the tests were in fact running and not being skipped)."
7. **Merge ≠ release.** Landing commits the team; a canary/release step still hunts
   regressions. Keep the two gates named separately.

Smoke-test reality check (Bun): *"Models love saying 'smoke tests'"* — after
`cargo check` passed there were still linker errors, then an immediate panic on
`bun --version`. The working sequence was link → `--version` → `bun test <file>` →
per-subcommand stack-traces-saved-to-files → ~100 random test files sharded by
folder across 4 worktrees. CI widget accounting: 135 test-running builds mined from
420 Buildkite builds, final all-green build #54202, Linux's 60 shards green almost
a day before Windows finished last. Before merging, the author also *"ran a bunch of
commands locally"* — CI-green was necessary, not sufficient.

## How it was verified (layered — never one test run)

Bun's confidence came from stacked, independent layers, before/during/after:

**Before the rewrite (pre-existing harness):** ASAN patched into the Zig compiler
and run on every commit; safety-checked `ReleaseSafe` builds on Windows; 24/7
Fuzzilli fuzzing of runtime APIs; a large end-to-end leak-test suite. The port
inherited this harness unchanged because the test suite is TypeScript — the oracle
never depended on the implementation language.

**During the rewrite:**

- The oracle itself: language-independent suite, ~1.39M `expect()` calls / 60,624
  tests / 4,174 files on Debian x64 at merge — **0 tests skipped or deleted**, on all
  6 platforms, with manual confirmation tests were actually running, not skipped.
- Author review of the mega-PR was meta-review: checking the adversarial agents were
  catching Zig↔Rust discrepancies and guide violations, **plus** manually reading
  *"a lot of the code myself side-by-side"* with the Zig original. Automated review
  was audited by a human, not trusted.
- Tests also caught unintended *improvements* changing behavior: Rust's LLVM
  `llvm.lifetime.start/end` intrinsics shrink parser stack use, so the TOML test
  expecting `RangeError` on 25,000-deep nesting stopped throwing — a pre-merge
  failure that had to be consciously adjudicated, not just "fixed green."

**After merge (verification kept compounding):**

- LeakSanitizer integration extended to track **all native allocations** (PR #30875);
  verified with a 60-module `Bun.build()` ×2,000 loop: 6,745 MB leaked (v1.3.14) vs
  609 MB and levelled off (v1.4.0). A prior Zig attempt (PR #24741) was never merged
  for lack of confidence without `Drop`-equivalent guarantees.
- Miri running for a growing chunk of code in CI; borrow checker as the standing gate.
- 11 rounds of Claude Code Security review, findings addressed.
- 24/7 coverage-guided fuzzing of *every* parser (JS, TS, JSX, CSS, JSON5, JSONC,
  TOML, YAML, Markdown, INI, Bun Shell, semver ranges, .patch, CSS colors): fuzzer
  sends each bug to Claude to open a reproducing/fixing PR, **humans review the PRs**;
  ~100 billion executions → ~15 PRs at writing.
- Benchmark claims were methodised, not vibes: Linux x64 EC2 (Xeon Platinum 8488C),
  `oha` hello-world throughput averaged over 3 rounds, `hyperfine` for next/vite/tsc
  builds; cross-language LTO enabled inlining across the Rust↔C/C++ boundary.
- Production corroboration: Prisma re-ran its original failure modes (leaks, pool
  recovery after VM pause/resume) against the Rust build; Claude Code Linux startup
  telemetry p50 517 ms → 464 ms. *Boring is good* — no user-visible breakage was the
  success criterion.

Copy the layering, not the tools: pre-existing oracle harness → in-loop adversarial
+ compiler as oracle → human meta-review of the reviewers → post-merge sanitizers/
fuzzing/security rounds → production telemetry. Any single layer passing proves little.

## Regression classes (most port bugs are semantic, not syntactic)

Bun shipped 19 known regressions, all fixed; most were from constructs that look
identical in both languages but mean different things. Sweep for these explicitly:

| Class | Trap | Check |
|---|---|---|
| Side effects in assertions | `debug_assert!`-style macros erase args in release; source-language `assert` may be a plain function | Grep asserts for calls with effects; hoist them |
| Eager vs lazy evaluation | Eager arg evaluation panics before the lazy branch (`unwrap_or` vs `unwrap_or_else`) | Audit every `unwrap_or`-like default |
| Rounding direction | Truncation vs floor differ for negatives (timespec nsec < 0) | Negative-input tests for every div/mod/trunc |
| Odd-length reinterpretation | Target cast panics where source ignored trailing byte | Fuzz lengths 0..3, odd/even boundaries |
| Bounds-check profiles | Source `ReleaseFast` (no checks) vs target release (checks) — and vice versa | Port placeholder constants are bugs: Bun's `64` vs `2048` block size lowered a ceiling 8.4M → 270K |
| Comptime/macro vs runtime | Compile-time format/arg substitution lost when ported to a runtime function | Check every string-rewriting/format helper |
| Async close / re-entrancy | Async free keeps a raw pointer alive past the owner drop (UAF → double-free); JS callbacks detach buffers mid-op | Trace every FFI close/callback handoff; leak-before-async-close pattern |
| Placeholder/smuggled constants | "Nonzero stand-in until Phase B" compiles and silently changes limits | Reject stand-ins in review; constants must trace to source |

## Token/cost honesty

Report, don't round into vibes. Bun's pre-merge accounting (primary source, not
reproduced): 11 days (2026-05-03 → merged 2026-05-14), peak 4 workflows × 16 agents
≈ 64 concurrent; 6,778 commits (punchcard widget: 6,502 non-merge — see source notes);
5.9B uncached input + 690M output + 72B cached-input tokens ≈ $165,000 at API pricing;
0 tests skipped or deleted (60,624 tests / 4,174 files Debian x64).

Your loop must record: wall-clock, peak concurrency, commits, uncached vs cached input,
output tokens, priced cost, tests run/skipped per platform. If you can't measure it,
you can't claim the loop was worth it — and you must not extrapolate another project's
numbers to yours.

## Anti-patterns (reject on sight)

- One-shot prompting: "rewrite it, don't make mistakes" with no guides, oracle, or loop.
- Author reviewing own output; reviewers given the author's reasoning as context.
- Hand-fixing generated code without fixing the generating process.
- Stubbing to compile; deleting/skipping tests to go green; paragraph-comment workarounds.
- Idiomatic refactoring mixed into the mechanical port.
- Unbounded parallel agents sharing one worktree with unrestricted VCS/build commands.
- Declaring victory at merge, or at "compiles," instead of oracle-green per platform.
