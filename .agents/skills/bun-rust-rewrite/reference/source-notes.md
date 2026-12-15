# Source notes — "Rewriting Bun in Rust"

Fetched 2026-12-16. Primary source fetched live via webfetch, corroborated by curl
(HTTP body contains the same title/date/author) and by the OKF Firecrawl capture.

## Bibliographic record (primary)

- Title: **Rewriting Bun in Rust** — "Why & how we rewrote Bun from Zig to Rust"
- URL: https://bun.com/blog/bun-in-rust
- Publication date: **2026-07-08** (`2026-07-08T16:00:00.000Z` in page metadata)
- Author: **jarred** (Jarred Sumner)
- Disclosure (paraphrase): Bun was acquired by Anthropic in December 2025; the author
  used a pre-release version of Claude Fable 5 for much of the rewrite.

## Primary claims (blog, paraphrased unless quoted)

### Why rewrite

- Bun began as a line-for-line Go→Zig port of esbuild's transpiler; the author wrote
  the first Zig line 2021-04-16 and the initial Bun in ~1 year, pre-LLM.
- Scope: JS/TS/CSS transpiler/minifier/bundler, npm-compatible package manager,
  Jest-like test runner, Node/TS module resolution, HTTP/1.1 & WebSocket client,
  Node APIs (`fs`, `net`, `tls`, …). CLI then had 22M+ monthly downloads.
- Motivation was stability, not features: the v1.3.14 bug sample is dominated by
  use-after-free, double-free, and leaks — many involving re-entrant JS callbacks
  (`valueOf`/`toString` detaching an `ArrayBuffer`, `onerror` issuing re-entrant
  `write()`+`close()`, getters/timeout listeners triggering hashmap rehash that
  invalidates stream pointers), plus error-path leaks (`crypto.scrypt`,
  `SSLWrapper.init`, `tlsSocket.setSession()` ≈6.5 KB/call, `fs.watch()` refcount
  underflow pinning watchers as GC roots).
- Already in place before the rewrite: ASAN-patched Zig compiler run on every commit,
  ReleaseSafe on Windows, 24/7 Fuzzilli fuzzing, many end-to-end leak tests.
  Author's framing: mixing GC with manually managed memory is the hard case; Zig's
  explicit `defer`/`errdefer` must be written at every call site, so cleanup is
  forgettable/duplicable. C++ (constructors/destructors) was considered reasonable
  (~20% of Bun was already C++: JavaScriptCore, uWebSockets/usockets, lshpack/lsquic,
  BoringSSL, SQLite) but still style-guide-enforced. Rust chosen because in safe Rust
  the dominant bug classes are compiler errors plus `Drop`:
  > "Compiler errors are a better feedback loop than a style guide."

### Rewrite shape

- 535,496 non-comment Zig lines. All-at-once mechanical port over incremental
  migration (author's prior Go→Zig experience: incremental adds temporary code "you
  hope gets deleted eventually"). Target: same architecture/performance/features,
  minimal behavioral change, idiomatic refactor deferred until after v1.4.
- Counterfactual stated by author: ~3 engineers with full context for ~a year, during
  which Node compat/security/feature work freezes — "We never would've done that."

### Process / loops (the transferable part)

- ~50 dynamic workflows in Claude Code over 11 days; human monitored outputs and
  edited the loop prompts when things went wrong: "fixing the process that generates
  the code instead of hand-fixing the code."
- Adversarial review: 1 implementer, ≥2 adversarial reviewers, 1 fixer. Reviewers in a
  separate context window, given only the diff, told to assume the code is wrong
  because an author's context biases toward acceptance. Three published catches, all
  compiled cleanly:
  1. Async `uv_close` UAF/double-free: `Box<uv::Pipe>` dropped at arm end while libuv
     held the raw pointer → fix `Box::leak(pipe).close(...)`.
  2. Negative timestamp: `trunc` gave `{sec: -1, nsec: -500_000_000}` (invalid
     timespec) → `floor()` keeps nsec in [0, 1e9).
  3. Eager `unwrap_or(1.0 - second.percentage.unwrap())` panics even when the first
     value is `Some` → lazy `unwrap_or_else`.
- Prep: ~3 hours discussing the Zig→Rust mapping, serialized to `PORTING.md`; a
  workflow traced every struct field's control flow to propose lifetimes, reviewed by
  2 adversarial agents, serialized to `LIFETIMES.tsv`; then adversarial review of both
  guides together; author read them manually.
- Trial: 3 files (of 1,448 `.zig`) end-to-end (1 implementer, 2 reviewers, 1 fixer)
  before bulk port.
- False starts, each fixed by editing the loop: agents running `git stash` /
  `reset --hard` on each other (→ ban all VCS except committing owned files, ban slow
  commands, `cargo check` only at controlled points); worktree/disk limits (→ 4
  workflow shards × 16 agents); agents stubbing functions to "compile" + long
  workaround-justifying comments (→ reviewer rejection rule, quoted in SKILL.md).
- Peak throughput claimed: ~1,300 lines/minute, every line double-reviewed, "Absolutely
  none of it worked yet" (no compiled artifact at that stage).
- Compiler errors as work queue: grouped by crate (~100 crates split from one Zig
  compilation unit; PR #30224 pre-split was insufficient; cyclical-dependency placement
  classified in a written map first). Fixing cycles revealed ~16,000 compiler errors;
  replay widget reports 1,610 phase-D fix commits on 2026-05-06.
- Progression: `cargo check` → link + `bun --version` (linker errors, immediate panic)
  → `bun test <file>` → per-subcommand stack-trace files → ~100 random test files
  sharded across 4 worktrees → CI. Resource-hog tests (leak tests, socket exhaustion,
  GB disk writes, ~10k processes, minute-long HMR tests timing out in debug) required
  `systemd-run` cgroup isolation; the machine still ran out of disk and crashed
  several times.
- CI burndown: first CI run 972 failing test files → 23 two days later → Linux fully
  green ~1.5 days after that → all 6 platforms green (final build #54202; widget:
  135 test-running builds mined of 420). Merge gate: 100% suite green on all platforms
  **and** manual verification tests were not being skipped. Merge ≠ release (canary next).

### Loop mechanics in detail (widget transcripts preserved in Firecrawl capture)

The live markdown collapses embedded interactive widgets to `{% … /%}` markers; the
Firecrawl capture renders their text. Extracts below are from that capture (same blog
URL), paraphrased with short exact quotes.

- **The six workflow types:** generate porting guide → mechanically port every
  `.zig`→`.rs` per `PORTING.md`+`LIFETIMES.tsv` → fix every crate's compiler errors →
  make subcommands (`bun test`/`bun build`) work → make the full suite pass → refactor/
  cleanup passes. Human monitored "for most of those 11 days (and after), manually
  reading outputs… prompting Claude to edit the loop."
- **Lifetime prompt (author's, near-verbatim):** *"Let's kick off a dynamic workflow
  to analyze the proper lifetimes of every struct field… read every struct field
  within every single file and trace the control flow. First, look for struct fields
  with complex lifetimes… then propose a lifetime… then use 2 adversarial review
  agents… then apply any feedback and serialize into a LIFETIMES.tsv."* Guides then
  adversarially reviewed together; author read them manually. Prep discussion ~3h;
  PORTING.md ended up on Hacker News (item 48016880).
- **Context split (widget):** implementer context = "the .zig original, the port
  plan, its own reasoning"; reviewer context = "only the diff. told to assume the
  code is wrong." Caption: every cited commit carries its review attribution;
  "All three compiled; all three looked plausible."
  1. `src/runtime/api/bun/js_bun_spawn_bindings.rs` — async `uv_close` keeps raw
     `Box<uv::Pipe>` pointer past arm-end drop → UAF then double-free on
     `on_pipe_close`; fix `Box::leak(pipe).close(...)`, commit `f0a454376c7`.
  2. `src/runtime/node/node_fs.rs` — `trunc` of −1.5 → `{sec:-1, nsec:-500_000_000}`
     invalid timespec; fix `floor()` + round, commit `7cc88f00141`.
  3. `src/css/values/color.rs` — eager `unwrap_or(…second.percentage.unwrap())`
     panics for `color-mix(in srgb, red 40%, blue)`; fix `unwrap_or_else(closure)`,
     commit `90111846a14`.
- **First false start (~2 min in):** one Claude `git stash`, another `stash pop`,
  another `git reset HEAD --hard`. Author had Claude edit the workflow: never
  `git stash`/`git reset`, no git except committing a specific file, no `cargo`,
  no slow commands. Per-agent worktrees rejected: repo too big for disk and changes
  must eventually compile together → 4 shards × 16 Claudes, each committing/pushing.
- **Throughput widgets:** peak ~1,300 lines/min with every line double-reviewed
  ("Absolutely none of it worked yet"); punchcard = 6,502 non-merge commits bucketed
  by hour, peak hour 695 commits, peak minute 58 commits (`claude/phase-a-port`),
  first 100-file draft batch → PR #30412, landed diff +1,009,272, writers counted
  rewrites. EC2 IOPS forgotten: one slow `grep` froze disk I/O for minutes.
- **Compiler queue (phase D replay):** `cargo check` → ≈16,000 errors written to a
  file grouped by crate/file; 64 Claudes in 16 loops × 4 worktrees, "1 fixes / 2
  review / 1 applies," commits landing per crate (`bun_runtime` 270, `bun_bundler`
  252, `bun_sql` 67, `bun_js_parser` 39, …). Mid-run widget snapshot: ≈8,894 errors
  left, 715 fix commits, replay Wed 2026-05-06 9:45 AM PDT; phase D total 1,610
  commits that day. Cyclical deps: pre-split PR #30224 insufficient → workflow to
  classify placement in writing → workflow to refactor. Guards: `cargo check` only
  at loop start; no git until the end.
- **Smoke stage:** *"Models love saying 'smoke tests'"* — `cargo check` green still
  meant linker errors, then immediate panic on `bun --version`; next milestone
  `bun test <file>`; then per-subcommand failing stack-traces saved to files.
- **Local stage:** ~100 random test files, sharded by folder to 4 worktrees; per
  failure save stacktrace+errors to a file → 1 implementer → 2 reviewers → 1 fixer.
  Hog tests (leak tests, minute-long `next dev` HMR×100, socket exhaustion, GB-scale
  disk writes, ~10k spawned processes; debug-build timeouts) forced `systemd-run`
  cgroup limits (memory/CPU/pid namespace); machine still disk-crashed several times.
- **CI stage (widget caption):** 135 test-running builds mined from 420 Buildkite
  builds; 6 platform lanes (Linux x64/arm64 60 shards each, macOS x64, macOS arm64,
  Windows x64/arm64); "Linux's 60 shards were green almost a full day before
  Windows"; final all-green build #54202. Text: 972 failing files → 23 in two days
  → Linux green ~1.5 days later → all platforms. Pre-merge also: author "ran a bunch
  of commands locally." Merge ≠ release; canary follows.
- **Author's own PR review method:** verify adversarial agents catch Zig↔Rust
  discrepancies and guide violations, and manually read "a lot of the code myself
  side-by-side with the Zig vs Rust" (near-verbatim).

### Verification stack, before/during/after (primary)

- **Before:** ASAN-patched Zig compiler, suite under ASAN every commit;
  `ReleaseSafe` on Windows; 24/7 Fuzzilli on runtime APIs; extensive e2e leak tests.
  Oracle independence: suite written in TypeScript, not tied to Zig.
- **During:** borrow-checker/compiler errors as work queue; adversarial review
  (≥2/context); full-suite local then CI runs; 0 skipped/deleted at merge
  (per-platform counts in Stats); manual not-skipped check; TOML stack test
  (depth 25,000 expect `RangeError`) *failed* pre-merge because LLVM lifetime
  intrinsics legitimately reduced stack use — an intended-behavior-change adjudication.
- **After:** LeakSanitizer extended to all native allocations (PR #30875), proven by
  60-module `Bun.build()`×2,000 loop (6,745→609 MB; prior Zig attempt PR #24741
  unmerged for confidence reasons); Miri on a growing CI chunk; 11 Claude Code
  Security rounds; 24/7 coverage-guided fuzzing of 13 parser families (JS/TS/JSX/
  CSS/JSON5/JSONC/TOML/YAML/Markdown/INI/Bun Shell/semver/.patch/CSS colors) with
  fuzzer→Claude-PR→human-review pipeline (~100B executions, ~15 PRs); ~4% `unsafe`
  (~13K keywords/27K of ~780K lines, 78% single-line), tracked at bun.com/bun-unsafe-audit.
- **Measurement hygiene (primary):** benchmarks Linux x64 EC2 Xeon Platinum 8488C,
  `oha` avg-of-3 hello-world rounds, `hyperfine` app builds; binary-size deltas
  attributed separately (rewrite-only −3.8/−5.5/−6.8 MB Win/macOS/Linux attributed
  to excess Zig `comptime`; ~20% combined incl. ICU pruning + Identical Code Folding
  + on-demand zstd-dictionary decompression of libicu parts); production =
  Prisma Compute beta re-running its leak/VM-pause-resume-pool failure modes, and
  Claude Code telemetry (Linux p50 startup 517→464 ms, v2.1.179→v2.1.181).

### Stats (primary, as reported — not independently reproduced)

- 11 days, 2026-05-03 → merged 2026-05-14; 6,778 commits (Stats heading). Note: the
  embedded punchcard widget says 6,502 commits excluding merges, +1,009,272 landed
  lines, peak hour 695 commits. The two counts coexist in the primary post; neither is
  reconciled there. Cite both when precision matters.
- Peak concurrency: 4 workflows × 16 agents ≈ 64 Claudes at a time.
- 0 tests skipped or deleted. Per platform (expect() calls / tests / files):
  Debian 13 x64 1,386,826 / 60,624 / 4,174; macOS 14 arm64 1,259,953 / 58,850 / 4,175;
  Windows 2019 x64 1,007,544 / 57,337 / 4,173.
- Tokens/cost pre-merge: 5.9B uncached input, 690M output, 72B cached input reads,
  ~$165,000 at API pricing. Model: pre-release Claude Fable 5 (Mythos-class).
- Post-merge: 11 rounds of Claude Code Security review; 24/7 coverage-guided parser
  fuzzing (`100 billion` executions, ~15 PRs); ~4% of Rust in `unsafe` (~13,000
  keywords, ~27,000 of ~780,000 lines, 78% single-line C/C++ boundaries).
- Outcomes claimed for v1.4.0 vs v1.3.14: 128 bugs fixed; `Bun.build()` ×2,000 leak
  6,745 MB → 609 MB (500-build row: 1,914 → 526 MB); binary −3.8 MB Windows /
  −5.5 MB macOS / −6.8 MB Linux from the rewrite, ~20% combined with ICU/ICF work
  (94→76 MB Windows, 88→70 MB Linux); HTTP throughput +2.8%…+4.8% across
  Bun.serve/node:http/Elysia/express/fastify (oha, Linux x64 EC2); next/vite/tsc
  builds +4.5%/+2.2%/+4.7% (hyperfine); Claude Code Linux startup 517→464 ms p50.

### Regressions introduced (19 known, all fixed)

Author: "Most of the regressions came from code that's syntactically identical in both
languages but semantically different."

1. **Side effect in `debug_assert!`** (#30678): Zig `assert` is a function (arg always
   runs); Rust `debug_assert!` macro erases the `insert_stale` call in release → HMR
   broke in HTML+React cases; debug builds worked.
2. **Odd-length slices** (#31188): Zig `@divTrunc` ignored a trailing odd byte;
   `bytemuck::cast_slice` panics → UTF-16 BOM + odd bytes panicked `Blob.text()`.
   Fix: `&buf[..buf.len() & !1]`.
3. **Bounds checks** (#31503): Zig `ReleaseFast` on macOS/Linux removed checks; Rust
   release keeps them. Ported placeholder `BSS_OVERFLOW_BLOCK_SIZE = 64` (vs source
   `count/4` = 2048) dropped interned-filename ceiling 8.4M → 270,272 and exposed a
   ported `ptrs[4095]` off-by-one as a panic instead of memory corruption.
4. **`comptime` format strings** (#30693): Zig `comptime fmt` substitutes markers
   before args; Rust runtime fn rewrote markers inside already-substituted args
   (OSC-8 hyperlink `ESC \` + `<r>` → stray `r`). Fix: macro `pretty!`.

## OKF secondary sources — agreement and differences

| Source | Role | Differences from primary |
|---|---|---|
| `/home/harmeet/Desktop/OKF/.firecrawl/bun-com-blog-bun-in-rust.md` | Firecrawl capture of the same page | Body matches the live post. Adds value the live markdown strips: the embedded interactive widgets render as text — the 3 adversarial-review bug transcripts, commit punchcard (6,502 commits, peak 695/hr), compiler-error replay (~16,000 errors, 1,610 commits), CI burndown (135 builds, final #54202). Live webfetch reduces these to `{% … /%}` markers. **Use the capture for widget-sourced numbers; cite the blog URL.** |
| `/home/harmeet/Desktop/OKF/knowledge/enhanced/bun-in-rust.md` | OKF enhanced note (generated 2026-10-03, status stable) | Faithful paraphrase; no invented numbers found on cross-check. Compresses rather than contradicts: omits the token/cost breakdown, the git-stash false-start narrative (keeps only the resulting ban), the EC2-IOPS anecdote, 6,502-vs-6,778 commit-count tension, and most per-platform detail. Its closing "For the chosen ones" section is OKF synthesis (machine-checkable queues), **not** a blog claim — do not cite it as Bun's. Metadata title "Bun in Rust" vs primary title "Rewriting Bun in Rust". |

No contradictions between OKF sources and the primary post were found. All quantitative
claims remain *author-reported*; nothing here independently reproduces benchmarks,
token counts, or production telemetry (the enhanced note states this scope itself).

## Lessons (inference from primary, marked as such)

- [inference] The durable mechanism is queue decomposition (lifetimes → translation →
  compiler errors → crashes → local tests → CI per platform), each machine-checkable,
  with humans governing guide/loop design. Language choice (Rust) and agent count (64)
  are the replaceable parts.
- [inference] A language-independent oracle is the precondition that made the loop
  safe; Bun's TypeScript test suite qualified. Without one, the same loop manufactures
  plausible wrong code faster.
