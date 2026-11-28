# R1 — Mojo Toolchain & Language Capability Verification

**Research task:** R1 of the sweet project research series
**Date of research:** 2026-11-28 (all web citations accessed this date)
**Method:** Primary sources only — github.com/modular/modular (releases API + tags), mojolang.org (release notes, roadmap, manual, reference, stdlib API docs, install docs, llms.txt indexes), conda.modular.com channel repodata, pypi.org registry, github.com/ehsanmok/flare (repo API, README, pixi.toml), mojo-lang.com/miji. Local corpus `/home/harmeet/Desktop/Projects/sweet/.firecrawl/mojo-official-docs.json` and `mojo-best-practices.json` used only as historical context (crawl dated 2026-05-31 — **stale by ~6 months**; treated as a snapshot, not ground truth).
**Grok transcript claims treated as leads, verified claim-by-claim below.**

---

## 1. Lead findings

### 1.1 Correction to the task's stated toolchain facts

The task brief says mojoproject.toml pins the nightly. **That is misattributed.** On disk:

| File | Content | Status |
|---|---|---|
| `/home/harmeet/Desktop/Projects/sweet/pixi.toml` (line 11) | `mojo = ">=0.26.3.0.dev2026031505,<0.27"`, channel `https://conda.modular.com/max-nightly` + conda-forge | **The nightly pin lives here.** Stale pre-1.0 nightly (build dated 2026-03-15) |
| `/home/harmeet/Desktop/Projects/sweet/mojoproject.toml` | A single comment line: `# Mojo project configuration` (29 bytes) | **Comment-only stub; contains no pin at all.** Delete or populate it — it invites exactly the confusion the brief exhibited |
| `/home/harmeet/Desktop/Projects/sweet/pyproject.toml` (line 11) | `dependencies = ["mojo>=1.2.0"]` (uv build backend) | **Valid and current.** PyPI `mojo` latest release is exactly 1.2.0 (2026-10-22) |
| `/home/harmeet/Desktop/Projects/sweet/README.md` (line 163) | `**Mojo**: 0.26.3+` | **Stale and subtly wrong**: 0.26.3 never shipped as a stable release — 0.26.2 (≈2026-03-19) was the last stable of the 0.26 line; 0.26.3.0 existed only as dev nightlies up to 1.0.0b1 |

So the "conflict" resolves cleanly: pixi.toml pins a March-2026 pre-1.0 nightly; pyproject.toml pins the current stable; README references a version that never existed as stable.

### 1.2 Verified version timeline (primary sources)

Mojo's own version line (from github.com/modular/modular releases API and mojolang.org/releases pages; dates = GitHub `published_at`):

| Release | Date | Notes |
|---|---|---|
| Mojo v0.26.1 / v0.26.2 | ≤ 2026-03-19 (Modular 26.2 platform release 2026-03-19) | Last stable releases of the 0.26 series; 0.26.2 notes announced "Official Modular AI agent skills" |
| Mojo 0.26.3.0.dev2026031505 (nightly, the current sweet pin) | 2026-03-15 build | Pre-1.0 nightly, four days before Modular 26.2 stable |
| Mojo **1.0.0b1** | **2026-05-07** (with MAX 26.3) | `fn` deprecated → `def`; collections no longer require `Copyable` elements. Local corpus (crawled 2026-05-31) independently confirms docs reported "Version: 1.0.0b1" |
| Mojo **1.0.0b2** | 2026-06-18 (MAX 26.4) | |
| Mojo **1.0.0** | **2026-08-11** (MAX 26.5) | Stability policy begins: "During the 1.x timeframe, changes should mostly be additive" |
| Mojo **1.1.0** | 2026-09-17 (MAX 26.6) | "Contextually inferred member references" (leading-dot form) |
| Mojo **1.2.0** | **2026-10-22** (MAX 26.7) | **Current stable** (docs version selector on mojolang.org = 1.2.0; PyPI latest = 1.2.0) |
| Mojo nightly | 1.3.0.dev2026112805 (today's build) | Verified in conda.modular.com/max-nightly repodata |

Version-scheme history for the record: year-based versions (24.x, 25.x, 26.x) ran through 0.26.2; from 1.0.0b1 (May 2026) Mojo follows semantic versioning on the 1.x line, paired with MAX platform releases (MAX 26.3 … 26.7). The v0.25.6 release notes flagged the scheme change.

### 1.3 Pin recommendation for sweet

**Adopt one version line across all three files, based on the stable channel:**

1. `pixi.toml`: switch channels from `conda.modular.com/max-nightly` to **`https://conda.modular.com/max/`** + `conda-forge` (this is exactly what the official install page prescribes: `pixi init … -c https://conda.modular.com/max/ -c conda-forge`) and pin:
   ```toml
   mojo = ">=1.2.0,<1.3.0"
   ```
   Rationale: sweet is an application, not a library; a `<1.3.0` ceiling makes builds reproducible and forces a conscious review of each minor release — appropriate because the stability page itself is marked "early and preliminary" and stdlib APIs are unstable unless `@stable`-marked. Alternative, if you prefer ecosystem-convention over tightness: `>=1.2.0,<2.0.0` — this is exactly what Flare (the de-facto reference Mojo networking project) ships in its pixi.toml with the comment "Lower bound only, deliberately", and 1.x minors are promised "mostly additive". **Either is defensible; the `<1.3.0` bound is the conservative default for a project about to undergo a large migration.**
2. `pyproject.toml`: keep `mojo>=1.2.0` (matches PyPI latest); optionally tighten to `>=1.2.0,<2.0.0` for consistency. Decide whether uv or pixi is the single source of truth — currently both declare mojo, which is how the drift started.
3. `README.md`: change line 163 to `**Mojo**: 1.2.0+` (and update the `fn main() raises:` quick-start example to `def` — `fn` has been deprecated since 1.0.0b1).
4. `mojoproject.toml`: delete the comment-only stub or replace it with a real pin. Do not leave it ambiguous.

**Migration-risk assessment (0.26.3-dev nightly → 1.2.0 stable).** This span includes 1.0.0b1/1.0.0, which shipped more breaking changes than usual *by design* ("you'll find more breaking changes than usual in this release", with deprecated aliases + compiler fix-its to make migration mechanical):

- **Language**: `fn` deprecated → `def` (b1); `var` required for declarations; `self` must be typed `Self`; bare `**kwargs` must be `var **kwargs`; import system overhauled. Sweet's entire `fn`-based codebase/docs need a mechanical but sweeping pass.
- **Ownership model**: `read` → `imm`; conventions are now `(imm)`-default / `mut` / `var` / `out` / `deinit` / `ref`; `^` transfer sigil unchanged; **`-> T^` is no longer valid** (write `return x^`). The `borrowed`/`inout` keywords sweet's specs reference were deprecated back in v0.25.1.
- **Library renames (1.0)**: `size` → `length`; `InlineArray` → `Array`; `StringSlice` → `StringSpan`; `ImplicitlyDestructible` → `Deinitable`; `Int` = `Scalar[DType.int]` alias; list expressions now build `Array`, not `List`.
- **std.memory**: `Pointer`/`UnsafePointer` unified into one `Pointer[type, MutUntrackedOrigin]` (1.0); **`alloc(count: Int)` is deprecated in 1.2.0** — use the `Layout`-based `alloc(Layout[T](count=…)) -> Allocation[T]` with `dealloc(allocation^)`.
- **Strings**: `StringSpan` became fully immutable in 1.2.0 (`MutStringSpan`/`MutStringSlice` removed) — affects sweet's zero-copy parser/serializer specs.
- **Collections**: no longer require `Copyable` elements (b2) — helps sweet's non-copyable request/response values.
- **Effort estimate (labelled estimate, not measured)**: the compiler fix-its make much of this mechanical; the non-mechanical parts are the parser/serializer (StringSpan immutability), the memory-arena code (alloc/Layout), and closure/lambda callables in the router. Budget the migration as a dedicated spike rather than assuming `pixi upgrade` works.

### 1.4 Claim-by-claim verdict table (Grok transcript)

| # | Claim (condensed) | Verdict | Citation |
|---|---|---|---|
| 1 | 1.0 shipped Aug 2026 as stability commitment (mostly additive in 1.x); current stable 1.2.0 (Oct 2026); nightlies ~1.3 | **CONFIRMED** | GitHub releases `max/v26.5.0 "MAX 26.5 / Mojo 1.0.0"` published 2026-08-11; `max/v26.7.0 "MAX 26.7 / Mojo 1.2.0"` 2026-10-22; v1.0.0 notes: "During the 1.x timeframe, changes should mostly be additive"; max-nightly repodata today ships `mojo 1.3.0.dev2026112805` |
| 2 | Not a full Python superset (deprioritized); Python interop via CPython runtime | **CONFIRMED** (with wording caveat) | Roadmap Phase 3: "Mojo may or may not evolve into a full superset of Python, and it's okay if it doesn't" — superset is not a committed goal, though the roadmap does not literally say "deprioritized". Manual: "The Python code runs in a standard Python interpreter (CPython)"; "Mojo doesn't include a CPython interpreter—it uses the CPython interpreter provided by your environment" |
| 3 | Key 1.x features: ownership/moves/copies/references + value model; traits + conditional conformance + where clauses; parametric/metaprogramming/comptime; structs/collections/strings/SIMD; raises; closures/lambdas landed in 1.0; match/case added in 1.2; C FFI; memory-safety diagnostics (reference invalidation) | **PARTIAL** (all items confirmed except two nuances) | Roadmap Phase 1 checklist marks all of these ✅ (traits, trait compositions, where clauses, conditional conformance, comptime, lambdas, collections, SIMD); v1.0.0 notes: "Mojo gained `lambda` expressions"; v1.2.0 notes: "Added `match` / `case` pattern matching"; manual/c-ffi exists; v1.0.0 notes describe experimental *interior origins* ("code that holds an element reference across a mutation is rejected"). Nuances: (a) closures as nested-capturing functions predate 1.0 — what landed in 1.0 is the lambda syntax + new capture-list closure syntax + removal of legacy closures; (b) reference-invalidation diagnostics are **experimental** in 1.0 and roadmap item "Finalizing internal origins" is still ⬜ not-started in Phase 2 |
| 4 | Roadmap Phase 2 (current): first-class async (in progress), ADTs, existentials/dynamic traits, struct extensions, richer metatypes, access control, distributed programming, finalizing internal origins/mutable aliasing, tooling (testing/benchmarking, debugger, profiler, package management); Phase 3 later: dynamic features | **CONFIRMED** | mojolang.org/docs/roadmap (version 1.2.0): Phase 2 "🚧 IN PROGRESS" with exactly these items (async 🚧, "Algebraic data types & pattern matching" 🚧, existentials ⬜, richer metatypes ⬜, struct extensions ⬜, access control ⬜, distributed programming ⬜, "Finalizing internal origins" ⬜, "Supporting mutable aliasing" ⬜, packaging ⬜, "Stable and robust toolchain" 🚧 incl. debugger 🚧 / profiler ⬜ / testing 🚧 / benchmarking 🚧); Phase 3 "⏰ NOT STARTED" = dynamic object-oriented programming |
| 5 | std.memory API names: alloc / Layout / Allocation / ThinAllocation / OwnedPointer / Pointer / MaybeUninit | **CONFIRMED** (with one deprecation caveat) | mojolang.org/docs/std/memory/ index at 1.2.0 lists: `alloc`, `dealloc`, `unsafe_alloc` (std/memory/alloc/), `Allocation`, `Layout`, `ThinAllocation`, `ManagedAllocation`, `Alignment`; `OwnedPointer` (std/memory/owned_pointer/OwnedPointer/), `Pointer` (std/memory/pointer/Pointer/), `MaybeUninit` (std/memory/maybe_uninit/MaybeUninit/). The `alloc` page confirms signature `alloc[T](layout: Layout[T, alignment]) -> Allocation[T]`; caveat: **`alloc(count: Int)` without a `Layout` is deprecated** in 1.2.0 ("use the Layout-based alloc instead") |
| 6 | "Mojo Miji" at mojo-lang.com/miji; `npx skills add modular/skills`; pixi is the practical packaging path | **CONFIRMED** | mojo-lang.com/miji resolves (VitePress site, title "Mojo Miji – A Guide to Mojo Programming Language from A Pythonista's Perspective"); `npx skills add modular/skills` appears verbatim on both mojolang.org/install/ and mojolang.org/docs/tools/skills/ (links github.com/modular/skills); pixi is officially recommended: install page prescribes `pixi init -c https://conda.modular.com/max/ -c conda-forge`, dedicated docs page mojolang.org/docs/pixi/ ("Magic is now deprecated… Pixi can do everything we need"), and Flare + all official examples are pixi-managed |
| 7 | Flare (github.com/ehsanmok/flare) exists with HTTP/1.1+2+3/QUIC, WebSocket, TLS/mTLS, gRPC, DNS, ComptimeRouter/ComptimeRoute, thread-per-core reactor, Lean 4 formal verification, "Requires Mojo ≥ 1.2"; MIT; actively maintained | **CONFIRMED** (one precision: the ≥1.2 requirement is in pixi.toml, not README prose) | GitHub API: repo exists, MIT, 83 stars/14 forks, pushed 2026-11-18, latest release v0.13.1 (2026-11-02), ~monthly releases since v0.6.0 (2026-04-30). README verbatim quotes in §2.7 below. pixi.toml: `mojo = ">=1.2.0,<2.0.0"`. README itself says "Requires [pixi](https://pixi.sh) (pulls Mojo automatically)" |

**Tally: 6 CONFIRMED, 1 PARTIAL (claim 3), 0 REFUTED, 0 UNVERIFIABLE.**

### 1.5 Flare headline check (deep evaluation out of scope)

- **Exists**: yes — github.com/ehsanmok/flare, "Full Networking Stack for Mojo🔥", default branch `main`, not archived.
- **License**: MIT (LICENSE file + badge + GitHub API `spdx_id: MIT`).
- **Recency/maintenance**: last push 2026-11-18 (10 days before access date); latest release v0.13.1 on 2026-11-02; release cadence roughly monthly from v0.6.0 (2026-04-30) through v0.13.1 (2026-11-02); 83 stars, 14 forks, 2 open issues. Actively maintained by that measure. Still pre-1.0 (v0.x) — expect breaking changes between tags.
- **Mojo requirement**: pixi.toml `mojo = ">=1.2.0,<2.0.0"` on the **stable** channel `conda.modular.com/max` (not nightly).

Verbatim README claims (fetched raw from `raw.githubusercontent.com/ehsanmok/flare/main/README.md`, 2026-11-28):

> "**Full networking stack for Mojo** 🔥 HTTP/1.1, HTTP/2, and HTTP/3 server and client (HTTP/3 over QUIC), WebSocket, TLS, TCP, UDP, Unix sockets, DNS, all in one library on top of one non-blocking reactor. … The codecs and protocol state machines are [proved against the RFCs in Lean 4](#formal-verification)."

> "**Batteries included:** HTTP/1.1, HTTP/2 and HTTP/3 (server and client), WebSocket (also over HTTP/2 and HTTP/3), gRPC, TLS and mTLS with SNI certificates, streaming, sessions, compression, CORS, static files, SSE, templates, caching and an OpenAPI emitter."

> "**Fast, with a tight tail:** thread-per-core reactor (`kqueue` / `epoll`, opt-in `io_uring`). At 4 workers the handler path reaches `0.96-1.00x` of `actix_web` and the static path `1.08-1.16x`, with p99 about 3 ms at the peak"

> "**Fuzzed and formally modelled:** 63 fuzz harnesses (9M+ runs, zero known crashes) and Lean 4 models of the codecs, state machines and scheduler, proved against the RFCs"

> "Requires [pixi](https://pixi.sh) (pulls Mojo automatically). Pin to a [released tag](https://github.com/ehsanmok/flare/releases) for reproducible builds."

ComptimeRouter API, verbatim from the README's code block:

```mojo
comptime ROUTES: List[ComptimeRoute] = [
    ComptimeRoute(Method.GET, "/",          home),
    ComptimeRoute(Method.GET, "/users/:id", get_user),
    ComptimeRoute(Method.GET, "/files/*",   files),
]
var r = ComptimeRouter[ROUTES]()
```

(Relevance to sweet is noted but deliberately not evaluated here — that is another agent's task.)

---

## 2. Evidence with citations (all accessed 2026-11-28)

### 2.1 Release timeline
- GitHub releases API `https://api.github.com/repos/modular/modular/releases?per_page=15` — tags/dates: `max/v26.5.0 "MAX 26.5 / Mojo 1.0.0"` (2026-08-11), `max/v26.6.0 "MAX 26.6 / Mojo 1.1.0"` (2026-09-17), `max/v26.7.0 "MAX 26.7 / Mojo 1.2.0"` (2026-10-22), `max/v26.4.0 "MAX 26.4 / Mojo 1.0.0b2"` (2026-06-18), `max/v26.3.0 "MAX 26.3 / Mojo 1.0.0b1"` (2026-05-07), `modular/v26.2.0` (2026-03-19).
- Tags API: `mojo/v1.2.0`, `mojo/v1.1.0`, `mojo/v1.0.0`, `mojo/v1.0.0b2`, `mojo/v1.0.0b1` present; no 1.3 tag.
- Release notes: `https://mojolang.org/releases/v1.0.0` (+`.md`), `https://mojolang.org/releases/v1.1.0`, `https://mojolang.org/releases/v1.2.0`, `https://mojolang.org/releases/nightly/` (index `https://mojolang.org/releases-llms.txt`).
- PyPI: `https://pypi.org/pypi/mojo/json` — latest 1.2.0, uploaded 2026-10-22; prior: 1.1.0 (2026-09-17), 1.0.0b2 (2026-06-18), 1.0.0b1 (2026-05-07), 0.26.2.0/0.26.1.0.
- Nightly channel: `https://conda.modular.com/max-nightly/linux-64/repodata.json` — latest `mojo` builds `1.3.0.dev2026112805` (today's date-stamped build).

### 2.2 Stability policy
- `https://mojolang.org/docs/api-docs/stability/` — SemVer for stable-marked APIs; "Stability guarantees apply to source code only; the Mojo ABI is currently not stable"; "We consider standard library APIs unstable unless specifically marked stable" (`@stable(since="version")`); page itself carries a caution: "an early and preliminary version of our stability discussion".
- v1.0.0 release notes: "With Mojo 1.0 we're beginning to define the stability policies… During the 1.x timeframe, changes should mostly be additive. We may still make breaking changes, but they'll be managed with care."

### 2.3 Roadmap
- `https://mojolang.org/docs/roadmap/` — Phase 0 ✅, Phase 1 ✅ (traits, trait compositions, where clauses, conditional conformance, parametric comptime values, comptime interpreter, lambdas, collections incl. List/Dict/SIMD/String, unsafe programming/Pointer refinement), Phase 2 🚧 (items listed in §1.4), Phase 3 ⏰ (dynamic OOP; superset-of-Python non-commitment).

### 2.4 std.memory
- Stdlib index `https://mojolang.org/llms-stdlib.txt` (docs version 1.2.0) lists: `std/memory/alloc/{alloc, dealloc, unsafe_alloc, Layout, Allocation, ThinAllocation, ManagedAllocation, Alignment}`, `std/memory/owned_pointer/OwnedPointer/`, `std/memory/pointer/Pointer/`, `std/memory/maybe_uninit/MaybeUninit/`, `std/memory/arc_pointer/{ArcPointer, WeakPointer}`, `std/memory/memory/{memmove, unsafe_memcpy, unsafe_memset, is_trivially_copyable, …}`, `std/memory/address_space/AddressSpace`.
- `https://mojolang.org/docs/std/memory/alloc/alloc/` — Layout-based `alloc` signature + example (`from std.memory.alloc import alloc, dealloc, Layout`; `dealloc(allocation^)`); deprecation notice on the count-based overload.
- v1.0.0 notes: "`Pointer` and `UnsafePointer` are unified into a single `Pointer` type".

### 2.5 Ownership / argument conventions (current spelling)
- `https://mojolang.org/docs/reference/cheat-sheets/ownership/` — conventions `(imm)` default / `mut` / `var` / `out` / `deinit` / `ref`; capture lists `{imm n}` `{mut n}` `{var s}` `{var t^}`; `var` owns / `ref` refers; `^` transfer; "No `-> T^`" — `return x^`.
- Releases index v0.25.1: "The legacy `borrowed`/`inout` keywords and `-> T as foo` syntax are deprecated". v1.0.0: "`read` becomes `imm`".

### 2.6 Pattern matching, comptime, closures
- v1.2.0 notes: "**Pattern matching**… A `match` statement compares one value against a series of patterns… Patterns include literals, tuples, structs"; docs pages now cover "`match`, `comptime match`, patterns, `if case`, `while case`, list destructuring"; also "`StringSpan` is now immutable".
- v1.0.0 notes: lambda expressions gained; legacy closures + `@parameter`/`@__copy_capture` deprecated/removed.
- Manual index (llms.txt): comptime-evaluation, constraints, materialization, reflection pages; trait-declarations reference ("associated types, trait refinement, trait composition, conformance rules").

### 2.7 Flare
- Repo API `https://api.github.com/repos/ehsanmok/flare` (existence, description, license MIT, pushed_at 2026-11-18, 83 stars).
- Releases API: v0.13.1 (2026-11-02) … v0.6.0 (2026-04-30). Commits API: latest 2026-11-18 ("formal(ws): model the client's subprotocol offer").
- README raw + pixi.toml raw (quotes in §1.5; pixi.toml: `mojo = ">=1.2.0,<2.0.0"`, channels `conda.modular.com/max` + conda-forge, `preview = ["pixi-build"]`, rattler-build recipe).

### 2.8 Packaging / resources
- `https://mojolang.org/install/` — uv path (`uv pip install mojo`) and pixi path with stable channel; "Get Mojo skills: `npx skills add modular/skills`".
- `https://mojolang.org/docs/pixi/` — "Pixi is a CLI tool from Prefix.dev that we recommend you use… Magic is now deprecated because Pixi can do everything we need."
- `https://mojolang.com`-adjacent resource: `https://mojo-lang.com/miji/` — resolves; VitePress; title "Mojo Miji – A Guide to Mojo Programming Language from A Pythonista's Perspective | Mojo Miji"; description "From Pythonic to Magician". (Community resource — not a Modular property.)
- `https://mojolang.org/docs/tools/skills/` — official AI skills, links github.com/modular/skills.

### 2.9 Local corpus (historical context only)
- `/home/harmeet/Desktop/Projects/sweet/.firecrawl/mojo-official-docs.json` — crawl dated 2026-05-31; captured mojolang.org pages reporting "Version: 1.0.0b1" — independently corroborates that 1.0 was in beta in late May 2026.
- `/home/harmeet/Desktop/Projects/sweet/.firecrawl/mojo-best-practices.json` — **contains no Mojo content** (crawled generic code-review anti-pattern articles from coderabbit.ai, dev.to, Microsoft, Medium, Reddit). It is misnamed and useless for Mojo work; disregard it.

---

## 3. Spec-refinement: what sweet's specs/docs must change if the pins move (0.26-dev nightly → stable 1.x)

Spec assumptions at risk, in order of impact:

1. **Argument conventions (`borrowed`/`inout`/`owned`/`^`)** — specs referencing these keywords are stale twice over: `borrowed`/`inout` were deprecated in v0.25.1 and the 1.0 model is `(imm)`-default / `mut` / `var` / `out` / `deinit` / `ref` + `^` transfer sigil; `-> T^` is gone. Rewrite the ownership sections of design.md/requirements.md against the 1.2.0 ownership cheat sheet vocabulary. Sweet's "explicit ownership" philosophy survives intact — the vocabulary changed.
2. **`fn` vs `def`** — `fn` deprecated since 1.0.0b1. README quick-start (`fn main() raises:`), getting-started.md, and presumably all `src/` use `fn`. Mechanical but sweeping.
3. **Zero/near-zero heap allocation via std.memory** — the intent is fully supported (alloc/Layout/Allocation/ThinAllocation/OwnedPointer/Pointer/MaybeUninit all exist), but: `alloc(count)` is deprecated in favor of `alloc(Layout[T](count=…)) -> Allocation[T]` with explicit `dealloc(allocation^)`; `Pointer`/`UnsafePointer` unified (spec text mentioning `UnsafePointer` must change); unmarked (non-`@stable`) APIs may still churn within 1.x — verify `@stable` badges per API before freezing the memory arena design.
4. **Zero-copy text handling** — `StringSlice` → `StringSpan` (1.0) and `StringSpan` is now immutable (1.2: `MutStringSpan` removed). Sweet's SIMD HTTP parser and JSON serializer specs must express mutation through `Span`/owned buffers, not mutable spans. `size` → `length`, `InlineArray` → `Array` renames propagate through specs.
5. **Comptime route tables / compile-time log-level stripping** — well supported: comptime if/for, `comptime match` (documented in 1.2), comptime constraints/assertions, reflection module, feature toggles (`/docs/tools/feature-toggles/`). No known blocker; the route-table-as-`comptime`-value pattern is demonstrated in production by Flare's `ComptimeRouter[ROUTES]`/`ComptimeRoute`. Note sweet's spec says "List" for routes — list literals now build `Array` by default (1.0), so pin the intended type explicitly.
6. **Traits + conditional conformance + where clauses** — confirmed shipped (Phase 1 complete). No spec change needed beyond current syntax references.
7. **Memory-safety diagnostics (reference invalidation)** — supported only experimentally via *interior origins* since 1.0 ("code that holds an element reference across a mutation is rejected"); roadmap finalization (Phase 2) not started. Specs must not promise this as a stable guarantee.
8. **Async/reactor** — first-class async is Phase 2 🚧, i.e. in progress, not finished. Sweet's thread-per-core io_uring/epoll reactor should assume FFI (vendored liburing/libuv, as planned) rather than stdlib async; note Flare's recent commit "serving loops run on OS threads, not on the AsyncRT pool" as a data point that stdlib AsyncRT is not the final answer yet.
9. **Python interop** — only via the environment's CPython; if sweet ever adds interop, pixi must also pin `python`. Also reinforces that "not a Python superset" is settled direction (Phase 3 non-commitment).
10. **Packaging** — move off `max-nightly` to `conda.modular.com/max`; drop the 0.26 nightly pin; reconcile pixi.toml vs pyproject.toml vs README to one version story. If sweet later wants a git-dependency build path, Flare demonstrates `preview = ["pixi-build"]` + rattler-build recipe; sweet's current `[dependencies]` in pixi.toml has no build backend — fine for conda packages like `mojo`, insufficient for building sweet itself as a package.
11. **README "Mojo: 0.26.3+"** — factually wrong (0.26.3 never shipped stable). Change to "Mojo 1.2.0+".
12. **Closures/lambdas in router/handler callables** — new lambda syntax + capture lists landed with 1.0; legacy closures removed. Specs referencing `@parameter` closures must be updated.

## 4. Risk register

| ID | Risk | Severity | Mitigation |
|---|---|---|---|
| R1.1 | Pin drift recurs (three files, three stories) — already caused the 0.26/1.2 conflict | High | Single source of truth: pixi.toml for the conda env; pyproject.toml mirrors it; README states it. Add a CI check that greps the three files for agreement |
| R1.2 | Stability policy is preliminary; stdlib APIs unstable unless `@stable`-marked; ABI not stable | High | Pin `>=1.2.0,<1.3.0`; grep std.memory/alloc API docs for `@stable` badges before freezing arena design; review each minor release's notes before bumping |
| R1.3 | 1.x "mostly additive" is a policy, not an absolute ("We may still make breaking changes, but they'll be managed with care") | Medium | Treat minor bumps as reviewed upgrades; keep the deprecated-alias/fix-it migration path in mind (compiler fix-its make most breaks mechanical) |
| R1.4 | Migration volume: `fn`→`def`, renames (`size`→`length`, `InlineArray`→`Array`, `StringSlice`→`StringSpan`), `var`-required, import overhaul | Medium | Run `pixi run mojo build` sweep to collect fix-its; dedicate a migration spike; update docs in the same pass |
| R1.5 | StringSpan immutability breaks mutable parsing paths (parser writes into buffers) | Medium | Use `Span[UInt8]` over owned buffers for parser mutation; reserve `StringSpan` for read-only views |
| R1.6 | `alloc(count)` deprecation + Pointer unification touch the hot path directly | Medium | Adopt Layout-based `alloc`/`Allocation`/`dealloc(^)` pattern from day one of the migration |
| R1.7 | Nightly-channel dependence historically produced non-reproducible builds and stale pins | High (if kept) / removed | Switch to stable `max` channel; delete the nightly pin |
| R1.8 | First-class async unfinished; stdlib AsyncRT may shift (Flare already moved serving loops off it) | Medium | Keep reactor behind the vendored-FFI boundary (liburing/libuv) as spec'd; revisit when Phase 2 async lands |
| R1.9 | Flare is v0.x with breaking changes between tags (if sweet ever adopts it) | Low (informational) | Pin released tags only (`tag = "v0.13.1"` style), as its README advises |
| R1.10 | Local crawled corpus misnamed/irrelevant (mojo-best-practices.json is not about Mojo) — could mislead future agents | Low | Note recorded in §2.9; re-crawl mojolang.org llms-* indexes if a corpus is needed again |

## 5. Open questions & experiments

1. **Resolution experiment (post-change):** after switching pixi.toml to the `max` stable channel with `>=1.2.0,<1.3.0`, run `pixi lock` and `pixi run mojo --version` to confirm 1.2.0 resolves on linux-64. Also test whether the old `0.26.3.0.dev2026031505` still resolves on max-nightly today (likely yes — old packages persist — but irrelevant once the pin moves).
2. **Single package manager:** decide pixi vs uv ownership of the mojo dep. Both are officially supported (install page shows both paths; PyPI `mojo` 1.2.0 is real). Keeping both declarations invites a repeat of the drift.
3. **@stable audit:** fetch `https://mojolang.org/docs/std/memory/alloc/{Layout,Allocation,ThinAllocation,OwnedPointer}/` individually and record which carry "Stable since" badges at 1.2.0; feed the list into the memory-arena spec freeze.
4. **Comptime route-table spike:** prototype `comptime`-evaluated route table → radix trie on 1.2.0 (comptime for/if, comptime match, materialization). Flare's `ComptimeRouter[ROUTES]` proves the pattern is implementable on 1.2; a 30-line spike in sweet will confirm the exact constraints (e.g., whether comptime lists of function values work or a parametric tuple is needed).
5. **Interior origins depth:** measure whether 1.2.0's experimental interior-origin diagnostics catch the reference-invalidation cases sweet cares about (element refs held across `List` mutation); decide whether the spec may cite them as a guarantee (it should not, yet).
6. **Watch items for 1.3:** roadmap Phase 2 items — finalizing internal origins, ADTs (partially shipped via pattern matching in 1.2), first-class async, debugger/profiler maturity. Re-check `https://mojolang.org/releases/nightly/` notes at pin-bump time.
7. **mojoproject.toml stub:** decide delete-vs-populate (out of scope for R1 to change; recommendation recorded in §1.3).

---

*Report ends. All external citations accessed 2026-11-28. No files outside `docs/research/01-mojo-toolchain-verification.md` were modified; nothing under `.kiro/`, `src/`, or other `docs/` content was touched.*
