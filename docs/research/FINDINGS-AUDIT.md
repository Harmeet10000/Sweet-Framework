# Research findings — acted-on audit

**Date:** 2026-12-19 · **Tree:** commit `1109985` plus the `docs/` cleanup in the working tree.
**Status:** historical audit. The 714 rows and their line numbers describe the
baseline above. Use `git show 1109985:<path>` to read a cited revision, including
a document later removed from the checkout.

> **Drafting follow-up · 2026-12-19 (Asia/Kolkata).** The
> [specification index](../../.kiro/specs/README.md#finalized-design-decisions)
> records which decisions have since been finalized. The review instructions,
> compiler references, logger ledger, retry rules and transport drafts have
> changed since this count. The original totals remain a snapshot. No runtime
> defect, experiment or S1 admission is claimed closed by these edits.
> The [current disposition](FINDINGS-DISPOSITION.md) accounts for all 283 original NO rows.
> As of 2026-12-19, 192 have a disposition and 91 still need evidence or action.

## What this answers

For every finding in `docs/research/**`: **has it been acted on — yes or no?**
The two research documents kept in `docs/sweet-api-framework/` are assessed in
[the last section](#kept-research-outside-docsresearch--review-notes).

**Rule.** A finding is **YES** only when its specific rule is present in the tree: a
requirement, design or tasks passage in `.kiro/specs/**`, or applied text in the
constitution, Spec Kit templates, review-tool configs, code or tests. The evidence
column gives `path:line` and a short quote. A topic-level mention without the
specific rule does not count. A finding that asked for a spec amendment is YES when
the amendment is in the spec, even with no code behind it (`spec only`).

**NO carries a reason:**

| Reason | Meaning |
|---|---|
| `open` | nothing matching exists |
| `partial` | part of the finding landed; the note says what is missing |
| `deferred (DR-xx)` | a ratified decision postponed it with a trigger |
| `superseded (N1)` | a later decision replaced the mechanism (N1 = pure-Mojo runtime, `.kiro/specs/sweet-api-framework/native-migration.md`) |

**How it was produced.** Each report was read in full and every numbered item was
checked against the tree. Reports 04 and 05 were audited in a separate pass whose
evidence was spot-checked; both sections end with a "least certain rows" list.
Every section's `TOTAL` line was recounted from its rows after the last edit. Two
mechanical baselines cross-check the rows: every
`DR-01`…`DR-29` identifier is cited somewhere in `.kiro/specs/**` (except `DR-24`,
whose home is the constitution), and none of the okf-swarm identifiers (`INV-M9`,
`P-S11`, `AUTH-19/20/21`, `SW215`, `V-SPEC-*`, `RES-C1`, `OBX-02`, `OKF-T0…T4`)
appears in any spec or review config.

## Summary

**714 rows. YES 431 (60%). NO 283 (40%).**

| Report | Items | YES | NO |
|---|---:|---:|---:|
| 00 owner directives | 17 | 17 | 0 |
| 01 Mojo toolchain (R1) | 33 | 16 | 17 |
| 02 memory (R2) | 31 | 20 | 11 |
| 03 ORM (R3) | 32 | 23 | 9 |
| 04 HTTP transport (R4) | 90 | 70 | 20 |
| 05 observability and logger (R5) | 100 | 79 | 21 |
| 06 runtime services (R6) | 44 | 37 | 7 |
| 07 Flare (R7) | 24 | 17 | 7 |
| 08a Platformatic runtime and data (R8a) | 22 | 22 | 0 |
| 08b Platformatic performance (R8b) | 21 | 14 | 7 |
| 09 constitution and templates (R9) | 19 | 14 | 5 |
| 10 migration notes (R10) | 18 | 17 | 1 |
| 11 decision register DR-01…DR-29 | 60 | 51 | 9 |
| 12 Greptile (R12) | 20 | 3 | 17 |
| 13 CodeRabbit (R13) | 10 | 6 | 4 |
| okf-swarm (reports, synthesis, drafts, loop, skill) | 173 | 25 | 148 |
| **Total** | **714** | **431** | **283** |

The table is the sum of the `TOTAL` line at the end of each section.

**How to read YES.** Almost every YES is `spec only`. The research programme of
2026-11-28 was merged into `.kiro/specs/**` (commit `f13db04`), the constitution
and the templates, and implementation is held by S1. YES means "the rule is
written where the finding asked", not "the system behaves that way". Rows that
are also in code say `also implemented`.

**Where the 283 NO rows come from.** Each NO row is counted once, by what it is.

| Kind of NO row | Rows | Make-up |
|---|---:|---|
| okf-swarm proposal, not adopted | 148 | 14 P0 amendments, 6 candidate specs, 12 owner decisions, 1 deliverable row and 115 finding rows |
| Experiment or spike without a result | 54 | R2 7, R3 8, R4 8, R5 8, R6 7, R7 6, R8b 7 and the four DR-20 and R4 spike rows; 45 open, 3 deferred, 4 moot under DR-02, 2 superseded |
| Logger defect row (R5 `D1–D12`, DR-19 fix waves) | 14 | 10 deferred under DR-19, 2 partly fixed, 2 fix waves open |
| Every other row | 67 | 38 open, 16 partial, 8 superseded, 2 deferred, 2 moot, 1 stale |
| **Total** | **283** | |

The 38 open rows that are neither experiments nor defects are the Greptile plan
and dashboard questions (16), R1's toolchain leftovers (7: the `mojoproject.toml`
stub twice, the unreviewed 1.3 bump and its missing re-check, two measurements
never made, the route-table type), Spec Kit cycle and constitution checks (5),
two client rules amended in the spec but not in the code plus the AF_XDP horizon
row (3), CodeRabbit account and usage questions (3), and one each in R2, R7, R10
and DR-29.

**Five facts worth acting on first.**

1. **Nothing proposed by the okf-swarm has been adopted.** No swarm identifier and
   no `OKF` text is in a live spec. `sweet-webhooks`, `sweet-events` and
   `sweet-tenancy` exist only as drafts in `docs/research/okf-swarm/drafts/`, and
   `IMPLEMENTATION-ORDER.md:125` lists them as candidates to promote. Since the
   swarm's last commit (`a2a8170`, 2026-12-16) the only change under
   `.kiro/specs/` is an 11-line edit to `.kiro/specs/README.md`.
2. **The research has not become evidence.** None of the 54 experiment and spike
   rows has a result; the three DR-20 spikes were answered by a written baseline
   choice (`sweet-api-framework/implementation-roadmap.md:35`), not by a spike.
   DR-23's benchmark method (at least 10^5 operations or a calibrated wrk2 run, a
   3% standard-deviation gate, provenance directories) has no harness:
   `benchmarks/` holds four comment-only placeholder files, a one-line
   `README.md`, and one 25-line script that makes ten requests to `localhost:8000`.
   Where measurements were planned, the specs under `.kiro/specs/` (outside
   `history/`) carry 193 `[design]` targets and 76 `[est.]` figures (for example
   `sweet-observability/requirements.md:428`, "`[est., R5 E6]`").
3. **The Mojo pin moved to 1.3 without its paperwork.** `pixi.toml:13`,
   `pyproject.toml:11` and `pixi.lock:37` say 1.3 (commit `1109985`). Still on 1.2:
   the constitution, which ratifies `>=1.2.0,<1.3.0` as DR-01
   (`sweet/.specify/memory/constitution.md:19,153`); 51 files under
   `.kiro/specs/` (31 lines carry the exact old pin); 15 files under
   `verification/`; `README.md:38,41,83`; `docs/supported-environments.md:18,20`;
   `docs/getting-started.md:3`; `.greptile/config.json:8,24`;
   `.greptile/rules.md:3,10,24`. The README therefore disagrees with both pin
   files, which `constitution.md:132` calls "a defect". The only migration notes
   cover 0.26 → 1.2 (report 10).
4. **Review-tool ground truth contradicts current decisions.**
   `.greptile/config.json:8` and `.greptile/rules.md:21` list a "vendored-C
   foundation" among the ratified decisions reviewers must treat as ground truth.
   `.greptile/config.json:8`, `.greptile/rules.md:23` and `.coderabbit.yaml:33-35`
   name four FFI-era defects as intentionally preserved; commit `b766df3`
   (2026-12-13) then deleted the three FFI bindings they lived in and changed the
   pool comparison (`src/sweet/client/pool.mojo:107`). `.coderabbit.yaml:31`
   treats DR-01…DR-29 as ground truth, although `constitution.md:149` records that
   the owner superseded their foreign-dependency choices.
5. **Two active specs disagree with each other.** `sweet-logger/requirements.md:16`
   says the package preserves "all twelve DR-19 defect closures (`D1–D12`)", but
   `sweet-logger/design.md:355-370` defines D1–D12 as a different set from the
   ledger in `http-client-and-logger-enhancement/tasks.md:740-755` (D1 is "invalid
   JSON / UTF-8 escaping" in the matrix and "multi-alloc per call" in the ledger).
   `sweet-observability/design.md:410` orders records by `(core_id, seq)` and "not
   timestamps"; `sweet-logger/requirements.md:142` orders them across cores by
   calibrated TSC.

---

## 00 — Owner directives

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| 00 P3-1 | Protocol-level performance before abstraction | YES | `sweet/.specify/memory/constitution.md:91` — "VIII. Protocol-Level Performance and Mojo Fallbacks" | principle VIII, redefined by N1 in v3.0.0 |
| 00 P3-2 | Full request pipelining on one connection | YES | `.kiro/specs/sweet-http-client/requirements.md:14` — "default-off trusted HTTP/1.1 pipelining" | modified by DR-05: opt-in per protocol; PG pipelining kept |
| 00 P3-3 | Minimize allocations and scheduler pressure; measure variance | YES | `constitution.md:74` — "III. Performance & Allocation Budgets (NON-NEGOTIABLE)"; `:77` — "IV. Variance-First Measurement Discipline" | |
| 00 P3-4 | Zero (or near-zero) runtime dependencies for core clients | YES | `constitution.md:86` — "VII. Mojo Runtime and Libraries (NON-NEGOTIABLE)" | strengthened by N1 to zero Python/C runtime dependencies |
| 00 P3-5 | Measure under realistic concurrency; median and variance | YES | `constitution.md:78` — 3% stdev gate; hello-world results banned as decisions | |
| 00 P3-6 | NFR abstraction (logging/metrics/tracing) as a first-class goal | YES | `constitution.md:80` — "V. Observability by Default (NON-NEGOTIABLE)"; `.kiro/specs/sweet-observability/` | |
| 00 P3-7 | Capability / lifecycle contracts (`init`/`start`/`stop`) | YES | `.kiro/specs/sweet-lifecycle/requirements.md` (indexed at `.kiro/specs/README.md:37`) | spec only |
| 00 P3-8 | Sub-linear memory growth in streaming and replication paths | YES | `constitution.md:78` — two-point memory-growth proof | spec only |
| 00 P3-9 | Explicit control and observability over magic | YES | `constitution.md:83` — "VI. Explicit Control Over Runtime Magic" | |
| 00 P4 setup | Reuse the existing Spec Kit scaffolding; no fresh `specify init` | YES | `sweet/.specify/` kept; `.kiro/specs/README.md:53-67` keeps `.kiro` as the authority | |
| 00 P4 custom-1 | Constitution captures memory, budgets, observability, explicit control | YES | `constitution.md:62,74,80,83` — principles II, III, V, VI | |
| 00 P4 custom-2 | Templates force ownership, allocation/zero-copy, interactions, targets + method | YES | `sweet/.specify/templates/overrides/spec-template.md:137,155,161,178`; `plan-template.md:103,122,134,148` | |
| 00 P4 custom-3 | Generated artifacts are drafts reviewed against the research | YES | `constitution.md:95` — "Generated artifacts are DRAFTS until reviewed against the research findings" | |
| 00 P4 precedence | Research and `.kiro` specs beat generic Spec Kit defaults | YES | `constitution.md:95` — "research findings and `.kiro` conventions supersede generic Spec Kit defaults" | |
| 00 P4 workflow | Research → synthesis → constitution/templates → specify → review → tasks | YES | commits `4ab8449` (research) → `f37a640` (constitution v2) → `f13db04` (spec merges) | followed in order |
| 00 P4 outputs | Artifacts note customizations, cite research, list open questions | YES | `constitution.md:95` — "MUST cite its evidence"; `docs/research/09` §6 and §8 | |
| 00 P4 sequence | Constitution first; preserve `.kiro` as the source of truth | YES | `constitution.md:167` Amendment History (v2.0.0, 2026-11-28); `.kiro/specs/sweet-api-framework/history/` | |

TOTAL 17 | YES 17 | NO 0

---

## 01 — Mojo toolchain verification (R1)

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R1 §1.3.1 | Stable channel and a bounded-minor pin in `pixi.toml` | YES | `pixi.toml:4,13` — channel `conda.modular.com/max`; `mojo = ">=1.3.0,<1.4.0"` | pattern kept; version moved to 1.3 in `1109985` with no decision record |
| R1 §1.3.2 | `pyproject.toml` mirrors the pin; one owner for the dependency | YES | `pyproject.toml:11` — `"mojo>=1.3.0,<1.4.0"`; `constitution.md:132` — "pixi.toml is the conda environment source" | |
| R1 §1.3.3 | README states the pin; quick-start uses `def` | NO | `README.md:38,41,83` — "on Mojo 1.2.0", "locked Mojo 1.2" | partial: `def` example done (`README.md:52`); version stale against the 1.3 pin |
| R1 §1.3.4 | Delete or populate the `mojoproject.toml` stub | NO | `mojoproject.toml` — a single comment line | open; `constitution.md:19` still lists it |
| R1 §3.1 | Rewrite ownership vocabulary in specs (`borrowed`/`inout` → `imm`/`mut`/…) | NO | live specs: `inout` 49 hits in 5 files; `UnsafePointer` 24 hits in 7 files | partial: rule exists (`constitution.md:48`); audit of old prose is deferred |
| R1 §3.2 | `fn` → `def` sweep in code, README and docs | YES | 0 `fn` definitions under `src/`, `tests/`, `examples/`; `README.md:52` — `def hello_handler` | |
| R1 §3.3 | `Layout`-based `alloc`; no `UnsafePointer` in spec text | NO | `src/sweet/memory/shared.mojo:8` — `alloc(Layout[T](count=1))`; specs still carry 24 `UnsafePointer` hits | partial: code done, spec text not |
| R1 §3.4 | Immutable `StringSpan`; `InlineArray` → `Array` and `size` → `length` in specs | NO | live specs: `MutStringSpan` 0 hits; `InlineArray` 21 hits in 13 files; `StringSlice` 2 hits | partial |
| R1 §3.5 | Pin the route-table collection type explicitly | NO | searched `sweet-api-framework/design.md` and `operation-ir.md`: no pinned type | open (minor) |
| R1 §3.6 | Traits and conditional conformance need no spec change | YES | confirmation item; vocabulary listed at `constitution.md:48` | no action required |
| R1 §3.7 | Do not promise interior-origin diagnostics as stable | YES | `constitution.md:48` — "MUST be labeled version-dependent and MUST NOT be claimed as stable guarantees" | |
| R1 §3.8 | Keep the reactor behind vendored FFI (`liburing`/`libuv`) until async lands | NO | `.kiro/specs/sweet-api-framework/native-migration.md` (N1); `src/sweet/platform/linux.mojo:15-74` calls libc directly | superseded by N1 |
| R1 §3.9 | Pin `python` if interop is ever added | YES | `constitution.md:86` — VII forbids Python runtime dependencies | not applicable under N1 |
| R1 §3.10 | Leave the nightly channel; reconcile pixi, pyproject and README | NO | `pixi.lock:37-39` stable only; `README.md:38,83` still say 1.2 | partial: two of the three files agree |
| R1 §3.11 | Fix the README line "Mojo: 0.26.3+" | NO | `README.md:38` — "on Mojo 1.2.0" | partial: corrected once, stale again after the 1.3 move |
| R1 §3.12 | Update `@parameter`-closure references in specs | NO | live specs: `@parameter` 5 hits in 3 files | partial |
| R1.1 | Single source of truth plus a CI check that the pin files agree | NO | no file under `.github/workflows/` references `pixi.toml` or `pyproject.toml` | partial: rule at `constitution.md:132`; no automated check; drift present today |
| R1.2 | Pin ceiling; `@stable` audit before freezing the arena design | YES | `.kiro/specs/sweet-api-framework/mojo-stability.md:14,87` — "marker inventory"; `verification/tooling/stability.py:1,40` — "use of unstable API" | policy and negative-evidence tool exist; admission still held |
| R1.3 | Treat each minor bump as a reviewed upgrade | NO | commit `1109985` changes only the two pin files; no 1.3 migration notes exist | open |
| R1.4 | Dedicated migration spike driven by compiler fix-its | YES | `docs/research/10-toolchain-migration-notes.md`; commit `52d90e8` | done for 0.26 → 1.2 |
| R1.5 | Mutate through `Span[UInt8]`/owned buffers, not mutable string spans | YES | `src/sweet/server/tcp.mojo:23` — `mut buf: List[UInt8]` | |
| R1.6 | Adopt `Layout`-based `alloc`/`dealloc` from day one | YES | `src/sweet/memory/shared.mojo:8` — `alloc(Layout[T](count=1))` | |
| R1.7 | Drop the nightly channel | YES | `pixi.lock:37-39,357-376` — only `conda.modular.com/max` artifacts | |
| R1.8 | Reactor stays behind the FFI boundary | NO | same evidence as R1 §3.8 | superseded by N1 |
| R1.9 | Pin released Flare tags only if Flare is adopted | YES | Flare is a design study only (DR-02; `philosophy.md:100`) | not applicable |
| R1.10 | Record that the local corpus is unreliable | YES | `docs/research/01` §2.9 records it | no further action |
| R1 §5.1 | Confirm the stable pin resolves | YES | `pixi.lock:37` — `mojo-1.3.0-release.conda` | |
| R1 §5.2 | Decide pixi versus uv ownership | YES | `constitution.md:132` — "pyproject.toml mirrors it; README states it" | |
| R1 §5.3 | `@stable` audit feeding the memory-arena freeze | YES | `mojo-stability.md:87` — "marker inventory"; `verification/tooling/stability.py:40` — `--warn-on-unstable-apis` | gate exists; the freeze itself is still held by S1 |
| R1 §5.4 | Comptime route-table spike on the stable toolchain | NO | searched specs, `src/`, `verification/`: design text only; `src/sweet/server/http.mojo` dispatches on an exact-path dictionary | open |
| R1 §5.5 | Measure how deep interior-origin diagnostics reach | NO | searched specs, `verification/`, `tests/`: only the version-dependent label in `sweet-memory` | open |
| R1 §5.6 | Re-check the roadmap watch items when the pin moves | NO | pin moved to 1.3 in `1109985`; no re-check recorded | open |
| R1 §5.7 | `mojoproject.toml`: delete or populate | NO | same evidence as R1 §1.3.4 | open |

TOTAL 33 | YES 16 | NO 17

---

## 02 — Memory ownership and allocation (R2)

`.kiro/specs/sweet-memory/requirements.md:9` calls itself "the house-format
encoding of `docs/research/02-memory-architecture.md` §3 (R2)". Paths in this
table are relative to `.kiro/specs/`.

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R2 D1 | One arena that grows by block list; exhaustion is an error, not a raise | YES | `sweet-memory/requirements.md:61` — "Reject …" with `ArenaError` | |
| R2 D2 | Reset has one owner and one completion path | YES | `sweet-memory/requirements.md:46` — "reset by the reactor's request runner" | INV-M2, INV-M7 |
| R2 D3 | Restate the request budget: heap ≤ 1 KB (target 0), arena 8 KB soft / 64 KB hard | YES | `sweet-memory/design.md:25` — "Heap allocations per request (fit-in-arena): 0 (target)"; `requirements.md:14` — Block "default 64 KiB" | modified: one 64 KiB request arena (L6); the 8 KB soft limit was not adopted |
| R2 D4 | Per-core block pools with per-request arenas carved from them | YES | `sweet-api-framework/requirements.md:167` — "per-core Block/Slot pools with per-request arenas carved from them" | |
| R2 D5 | Reset runs cleanup handlers and cannot raise | YES | `sweet-memory/requirements.md:64-66` — reset verifies borrowers, then cleans up | |
| R2 D6 | Ownership prose mapped to 1.2 vocabulary | NO | the master `design.md` no longer contains "Model 3"; the old transcripts were never edited and are now deleted | partial: stale text removed from the specs, source documents never amended |
| R2 D7 | LSA is a non-goal with a revisit trigger | YES | `sweet-memory/requirements.md:140` — "LSA SHALL be a non-goal; re-evaluation trigger … 25%" | |
| R2 D8 | No "SMP Destructor": INV-M3 plus an optional `Foreign_Box` | YES | `sweet-memory/requirements.md:29` — "Foreign_Box: optional wrapper" | |
| R2 D9 | 64-byte alignment for pool hot fields, not for every request object | YES | `sweet-memory/requirements.md:14` — Block "64-byte base-aligned" | |
| R2 §1.2-1 | One arena primitive, four tiers | YES | `sweet-memory/requirements.md:9` (encoding of R2 §3) | |
| R2 §1.2-2 | Size-class pools beside arenas | YES | `sweet-memory/requirements.md:15` — "Block_Pool: per-core free-list pool of Blocks" | |
| R2 §1.2-3 | Allocation core == free core | YES | INV-M1, four citations in `sweet-memory/` | |
| R2 §1.2-4 | Kernel-buffer lifetimes explicit; no SQE targets the request arena | YES | `sweet-memory/requirements.md:22` — "Retiring_Quarantine … inflight_sqes > 0"; INV-M4 | |
| R2 §1.2-5 | Escaping data is copied out at tier boundaries; views never outlive their buffer | YES | INV-M5, eight citations; `sweet-memory/requirements.md:28` — debug "Canary" | |
| R2 INV-M1…M8 | Eight invariants | YES | INV-M1…M8 each cited 4–12 times in `sweet-memory/` | spec only; `verification/registry/invariants.json` holds rows for M2, M3, M4, M5, M7 only |
| R2 §3.4 P-M1…P-M12 | Twelve correctness properties | YES | `P-M1`…`P-M12` each present in `sweet-memory/` | spec only |
| R2 ledger: `design.md` Model 3 | Replace with a pointer; `Result` errors; an owner per arena | YES | `sweet-api-framework/requirements.md:167` — "Amended: 02-memory-architecture §3.6 MEM-1 / DR-07"; "Model 3" absent from `design.md` | |
| R2 ledger: Req 7.6 and 9.6 | Restate budgets and the pool shape | YES | `sweet-api-framework/requirements.md:133,167` — pointers to `sweet-memory` | |
| R2 ledger: Req 222/323/326 | Name the reset owner | YES | `sweet-memory/requirements.md:135` — "The request runner SHALL execute cleanup exactly once" | |
| R2 ledger: `docs/rough_plan_server.md` | Rewrite ownership prose and budget constants | NO | file unchanged from 2026-04-30 until its deletion | never applied; moot — `git show 1109985:docs/rough_plan_server.md` |
| R2 ledger: `docs/rough_plan_blitz.md` | Re-scope NUMA; make LSA and the SMP destructor non-goals | NO | same | never applied; moot |
| R2 ledger: `mojo-orm` ArenaAllocator | Adopt the sweet-memory Arena | YES | `mojo-orm/design.md:231` — "now the sweet-memory Arena" | |
| R2 R-M1…R-M10 | Ten risks, each mapped to an invariant or an experiment | YES | mitigations are the INV-M and P-M rows above | the experiments behind R-M3, R-M5, R-M7 and R-M10 are open (rows below) |
| R2 E1 | Allocation-counting baseline | NO | searched `verification/`, `tests/`, `benchmarks/`, `tools/`: no counting shim or recorded baseline | open |
| R2 E2 | Six misuse programs against the arena and view APIs | NO | searched: no record | open |
| R2 E3 | Arena sizing study per route | NO | searched: no record | open |
| R2 E4 | Reset-cost microbenchmark | NO | `benchmarks/` holds HTTP, JSON, router and full-stack benchmarks only | open |
| R2 E5 | Overload drill | NO | searched: no record | open |
| R2 E6 | Cross-core-free audit tooling | NO | searched: no such tooling | open |
| R2 E7 | Provided-ring versus per-connection buffers bake-off | NO | searched: no record | open |
| R2 §5.8 | Does origin tracking reject a view held across a reset? | NO | only the version-dependent label exists (same gap as R1 §5.5) | open |

TOTAL 31 | YES 20 | NO 11

---

## 03 — ORM deep-dive (R3)

Paths are relative to `.kiro/specs/`. Each amendment is cited by identifier in the
ORM spec; the findings F1–F12 are the reasons for those amendments.

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R3 F1 | Zero-copy views over wire buffers conflict with arena reset | YES | `mojo-orm/requirements.md:89` — "A1 / DR-15 — two-tier hydration: copy-on-retain" | spec only (A1) |
| R3 F2 | Identity map and dirty tracking assume reference semantics | YES | `mojo-orm/requirements.md:132` — "A2 / DR-15 — identity map with value semantics" | spec only (A2) |
| R3 F3 | The statement cache conflates two caches | YES | `mojo-orm/requirements.md:174-178` — per-connection cache; "A3 / DR-15 — statement cache split" | spec only (A3) |
| R3 F4 | DBAPI driver requirements inside a Mojo ORM | YES | `mojo-orm/requirements.md:639-646` — "A5 / DR-15" | modified by N1: pure-Mojo PostgreSQL wire |
| R3 F5 | Checkout target contradicted by the checkout flow | YES | `mojo-orm/requirements.md:147,866` — "A8 / DR-15" | spec only (A8) |
| R3 F6 | Multi-tenancy is application-level only | YES | `mojo-orm/requirements.md:197,213` — "Requirement 8: Multi-Tenant Row Level Security"; "A4 / DR-15 — defense-in-depth" | spec only (A4) |
| R3 F7 | 0.26-era vocabulary in the spec | NO | tagged "A7 / DR-15" at `mojo-orm/requirements.md:12,1177`; the spec still carries 81 `fn (` and 14 `UnsafePointer` spellings | partial (A7): declared, not applied |
| R3 F8 | Two-phase commit fails on stock PostgreSQL | YES | `mojo-orm/requirements.md:195` — "A6 / DR-15 — 2PC operability on stock PostgreSQL" | spec only (A6) |
| R3 F9 | N+1 requirements contradict each other | YES | `mojo-orm/requirements.md:901-909` — "A9 / DR-15" | spec only (A9) |
| R3 F10 | Pool sizing formula misapplied | YES | `mojo-orm/requirements.md:150,862,991` — "A10 / DR-15" | spec only (A10) |
| R3 F11.1 | SCRAM authentication requirement | YES | `mojo-orm/requirements.md:1066` — "Requirement 61: Wire-Level Authentication (SCRAM)" | spec only |
| R3 F11.2 | Driver-level cancel plumbing | YES | `mojo-orm/requirements.md:924-935` — "A11 / DR-15 — server-side timeout composition + can[cel]" | spec only (A11) |
| R3 F11.3 | Reset-on-return connection hygiene | YES | `mojo-orm/requirements.md:1092` — "Requirement 62: Connection Reset-on-Return Hygiene" | spec only |
| R3 F11.4 | Migration safety: advisory lock, drift, dry run, checksums | YES | `mojo-orm/requirements.md:1105` — "Requirement 63: Migration Safety" | spec only |
| R3 F11.5 | Unknown-OID policy | YES | `mojo-orm/requirements.md:1117` — "Requirement 64: Unknown Type/OID Policy" | spec only |
| R3 F11.6 | Read-your-writes on replicas | YES | `mojo-orm/requirements.md:1129` — "Requirement 65: Read-Your-Writes Consistency" | spec only |
| R3 F11.7 | Statement-timeout composition | YES | `mojo-orm/requirements.md:924-935` — "A11 / DR-15" | spec only |
| R3 F11.8 | Pool fairness policy | YES | `mojo-orm/requirements.md:994,997` — "A8 / DR-15" | spec only |
| R3 F11.9 | Pipelining error semantics | YES | `mojo-orm/requirements.md:933` — "pipelined-error semantics SHALL be per-statement" | spec only |
| R3 F12 | `tasks.md` requirement references point at the wrong requirements | YES | `mojo-orm/tasks.md:667` — "Traceability Regeneration Directive" | |
| R3 A12 | Five new requirements (61–65) | YES | `mojo-orm/requirements.md:1078-1127` — each tagged "A12 / DR-15" | spec only |
| R3 A13 | Regenerate traceability | YES | `mojo-orm/tasks.md:667` | |
| R3 A14 | Dialect pluggability wording | YES | `mojo-orm/requirements.md:508,791` — "A14 / DR-15" | spec only |
| R3 R1–R14 | Fourteen risks, each mapped to an amendment | YES | amendments above | the experiments behind them are open (rows below) |
| R3 X1 | Hydration microbenchmark | NO | `benchmarks/`: no such benchmark | open |
| R3 X2 | Checkout latency measurement | NO | searched: no record | open |
| R3 X3 | Identity-map bake-off | NO | searched: no record | open |
| R3 X4 | Statement-cache sizing replay | NO | searched: no record | open |
| R3 X5 | RLS enforcement test | NO | searched `tests/`, `verification/`: none; the okf swarm asks for the same matrix (07 F-15) | open |
| R3 X6 | PgBouncer compatibility run | NO | searched: no record | open |
| R3 X7 | SCRAM feasibility prototype | NO | `src/sweet/postgres/wire.mojo`; no `SCRAM` in `src/` or `tests/` | open |
| R3 X8 | Comptime query-depth bound | NO | searched: no record | open |

TOTAL 32 | YES 23 | NO 9

**What R2 and R3 show together:** every design decision was encoded, and none of
the fifteen experiments that were meant to turn the specs into evidence has been
run.


## 04 — HTTP client and server transport (R4)

Paths are relative to the repository root. "Superseded library by N1; rule kept"
means the finding chose a foreign library (llhttp, c-ares, nghttp2) that N1 later
replaced with pure Mojo, while the behavioural rule itself was encoded.

### Lead findings (§1)

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R4 F1 | Borrow parser for V1; native parser V2 only behind fuzz+bench gate | YES | `.kiro/specs/sweet-api-framework/implementation-roadmap.md:45` — "G-PARSE. Ship the scalar Mojo parser after framing verification" ; `src/sweet/http/parser.mojo:98` — "struct RequestParser(Movable)" | superseded library by N1 (llhttp, trait seam dropped); rule kept; V1 parser implemented |
| R4 F2 | Pipelining opt-in, default-off, deferred, trusted remotes only | YES | `.kiro/specs/sweet-http-client/requirements.md:159` — "require explicit origin trust attestation and SHALL default `enable_pipelining = false`" | spec only; default present at `src/sweet/client/config.mojo:24`, use refused at `client.mojo:385` (SW302) |
| R4 F3 | Pool keyed by origin, not host-port; add global ceiling | YES | `.kiro/specs/sweet-http-client/requirements.md:144` — "keyed by the complete origin identity including proxy and TLS profile" | spec only; live key is still `host:port` (`src/sweet/client/client.mojo:405`) |
| R4 F4 | Deadline ladder; total covers redirects and body reads | YES | `.kiro/specs/sweet-http-client/requirements.md:194` — "total timeout SHALL cover all redirects and the complete response-body disposition" | spec only; one absolute deadline implemented at `src/sweet/client/client.mojo:380`, TLS/response-header/pool-acquire knobs absent |
| R4 F5 | Async DNS plus Happy Eyeballs, negative-TTL cap, stale-while-revalidate | YES | `.kiro/specs/sweet-http-client/requirements.md:198` — "apply RFC 8305 Happy Eyeballs delays: 50 ms resolution delay, 250 ms" | superseded library by N1 (c-ares to Mojo DNS); rule kept; client dials `addresses[0]` of A only (`client.mojo:396-399`) |
| R4 F6 | RFC 9110 retry semantics, retry budget, real full jitter | YES | `.kiro/specs/sweet-resilience/design.md:76` — "Full Jitter (default)" … "returns `rng.next_u64(0, cap)`" | spec only for the live path; jitter/budget cores exist but are unwired (see I3) |
| R4 F7 | Sync API must never block a reactor core; completion-slot parking | YES | `.kiro/specs/sweet-http-client/requirements.md:239` — "`block_in_place`-style in-core blocking is forbidden" | spec only; code refuses async on a worker (`client.mojo:365`); sync driver is documented off-loop |
| R4 F8 | io_uring multishot target, version-gated, probed, epoll fallback | YES | `.kiro/specs/sweet-api-framework/requirements.md:147` — "Probe required operations and flags at startup" | spec only; SQPOLL half deferred (DR-29); sub-items in Table 5 |
| R4 F9 | SO_REUSEPORT for V1.3; CPU/eBPF refinements; XDP/kTLS as horizons | YES | `.kiro/specs/sweet-api-framework/requirements.md:154` — "Start with SO_REUSEPORT. Record fairness and tails before freezing the default (DR-29)" | spec only; partial: SO_INCOMING_CPU and XDP not carried (Table 5) |
| R4 F10 | h2 borrow, h3 at V3, push is a no-op, MB-range windows | YES | `.kiro/specs/sweet-http2/requirements.md:67` — "client SHALL send `RST_STREAM(REFUSED_STREAM)`, increment `h2_push_promise_rejected_total`" | superseded library by N1 (nghttp2, ngtcp2 rejected); rules kept; spec only |
| R4 F11 | Three-phase drain with explicit WS/SSE carve-outs | YES | `.kiro/specs/sweet-api-framework/requirements.md:378` — "support graceful shutdown as a **three-phase drain**" | spec only; no drain in code (`src/sweet/reactor/epoll.mojo:164-168` closes all slots) |

TOTAL 11 | YES 11 | NO 0

### §3.1 client amendments (A1–A9)

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R4 §3.1 A1 (Req 1) | Origin key (scheme, host, port, proxy); global max_connections | YES | `.kiro/specs/sweet-http-client/requirements.md:144` — "a connection SHALL NOT be reused across origin keys" | spec only (also old Req 1.1/1.5/1.8, `.kiro/specs/http-client-and-logger-enhancement/requirements.md:42,46,49`); code not |
| R4 §3.1 A2 (Req 2.1–2.4) | Pipelining default-off, trust, RFC 9112 guards | YES | `.kiro/specs/sweet-http-client/requirements.md:161` — "SHALL NOT pipeline after a non-idempotent request until its final status is received" | spec only (also old Req 2.1–2.4, lines 58–61) |
| R4 §3.1 A2.5 (tasks 3.3–3.7) | Move pipelining tasks behind basic client | YES | `.kiro/specs/http-client-and-logger-enhancement/tasks.md:87` — "DEFERRED behind task 12 (basic client) per 04-http-transport A2.5 / DR-05" | spec only |
| R4 §3.1 A3.1 (Req 3) | ALPN-lazy h2 with negotiated-protocol routing | YES | `.kiro/specs/sweet-http-client/requirements.md:168` — "offer ALPN in the order `["h2", "http/1.1"]` and route exclusively through the negotiated protocol" | spec only |
| R4 §3.1 A3.2 (Req 3.4) | PUSH_PROMISE becomes reset plus metric | YES | `.kiro/specs/sweet-http-client/requirements.md:170` — "increment a push-rejection metric, and never surface the pushed response" | spec only; skeleton still sets `supports_server_push` true (`src/sweet/client/protocol.mojo:148`) |
| R4 §3.1 A3.3 (Req 3.5) | Default stream and connection windows of at least 4 MB | YES | `.kiro/specs/sweet-http-client/requirements.md:169` — "design default of at least 4 MiB where the peer and memory ledger permit" | spec only; code default is 65535 (`protocol.mojo:99`) |
| R4 §3.1 A3.4 (Req 3) | Borrow h2 unless native path passes G-H2 | YES | `.kiro/specs/http-client-and-logger-enhancement/requirements.md:78` — "G-H2 SHALL require a Mojo implementation with independent interoperability and differential fuzz tests" | superseded library by N1; rule kept (differential-fuzz gate) |
| R4 §3.1 A3.5 (Req 3.6) | GOAWAY retries unprocessed streams on another connection | YES | `.kiro/specs/sweet-http-client/requirements.md:171` — "retry only streams known to be unprocessed above `last_stream_id`" | spec only; code only blocks new streams (`protocol.mojo:75-91`) |
| R4 §3.1 A4 (Req 5.1–5.4) | Full timeout ladder; single absolute deadline | YES | `.kiro/specs/sweet-http-client/requirements.md:192` — "`dns`, `pool_acquire`, `connect`, `tls_handshake`, `response_header`, `read_stall`, and `total` timeout settings" | spec only; 5.4 rewritten (H2 resets the stream, not the connection); deadline ladder absent in code |
| R4 §3.1 A5.1 (Req 6) | RFC 8305 Happy Eyeballs constants | YES | `.kiro/specs/sweet-http-client/requirements.md:198` — "no subsequent attempt within 10 ms, 100 ms minimum, and 2 s maximum" | spec only; family racing "remains open" (`.kiro/specs/sweet-api-framework/native-migration.md:19`) |
| R4 §3.1 A5.2 (Req 6) | Negative TTL capped at 5 minutes | YES | `.kiro/specs/sweet-http-client/requirements.md:199` — "negative TTL SHALL be the minimum of SOA TTL, SOA MINIMUM, and five minutes" | spec only; code uses a fixed 10 s config value, no SOA parse |
| R4 §3.1 A5.3 (Req 6) | Stale-while-revalidate promoted into client spec | YES | `.kiro/specs/sweet-http-client/requirements.md:200` — "optional stale-while-revalidate SHALL be positive-answer-only, bounded, and single-flight per key" | spec only (refined to optional, positive-only); not in code |
| R4 §3.1 A5.4 (Req 6) | Async socket-driven resolver backend; document NSS limitation | YES | `.kiro/specs/sweet-http-client/requirements.md:197` — "resolver SHALL be implemented entirely in Mojo over nonblocking UDP with TCP retry on truncation" | superseded library by N1; rule kept; also implemented (`src/sweet/client/dns_wire.mojo:182`) |
| R4 §3.1 A5.5 (Req 6) | Component 12 resolver superseded by client spec | YES | `.kiro/specs/sweet-api-framework/native-migration.md:99` — "distinguish negative answers from transport failures per [client Req 6]" | spec only; master no longer defines a client (Component 12 retired to `history/`) |
| R4 §3.1 A6.1 (Req 7) | Full jitter; deterministic offset is a bug | YES | `.kiro/specs/sweet-http-client/requirements.md:217` — "THE client SHALL use full jitter: `random(0, min(max_delay, base_delay * 2^attempt))`" | spec only; real jitter exists but is unwired (see I3) |
| R4 §3.1 A6.2 (Req 7) | Per-origin retry budget of 20 percent with floor | YES | `.kiro/specs/sweet-http-client/requirements.md:218` — "per-origin retry budget of at most 20% of original requests" | spec only; floor changed from 3 to 1 per core; budget core unwired |
| R4 §3.1 A6.3 (Req 7) | Retry idempotent methods only before response bytes | YES | `.kiro/specs/sweet-http-client/requirements.md:219` — "by default it SHALL NOT replay after response bytes have been delivered" | spec only; code retries only on a complete-response status (`client.mojo:456-458`) |
| R4 §3.1 A6.4 (Req 7) | Idempotency-Key opt-in retry for POST/PATCH | YES | `.kiro/specs/sweet-http-client/requirements.md:220` — "retry POST/PATCH only when a caller-supplied `Idempotency-Key` is covered by a declared server deduplication contract" | spec only; code has a blanket `allow_non_idempotent_retry` flag (`client.mojo:97`) |
| R4 §3.1 A6.5 (Req 7) | Retries count against the new attempt's budget | YES | `.kiro/specs/sweet-http-client/requirements.md:218` — "a retry SHALL consume budget at the origin of its next attempt" | spec only |
| R4 §3.1 A7 (Req 8.1) | Interceptors get request-scoped metadata context | YES | `.kiro/specs/sweet-http-client/requirements.md:228` — "ordered chain of request and response interceptors with request-scoped metadata" | also implemented (`src/sweet/client/interceptor.mojo:64`) |
| R4 §3.1 A8 (Req 9.1–9.4) | Completion-slot sync bridge; no in-core blocking shim | YES | `.kiro/specs/sweet-http-client/requirements.md:238` — "park that caller on a futex completion slot until completion or deadline" | spec only; no SW310 guard in code; sync driver is off-loop standalone |
| R4 §3.1 A9 (Req 16) | Reference-client targets, parser microbench, 0-alloc assertion | YES | `.kiro/specs/http-client-and-logger-enhancement/requirements.md:258` — "benchmark suite SHALL include reqwest and Go `net/http` as reference client targets" | spec only; benchmarks are stubs (`benchmarks/http_parser_bench.mojo` is one line) |

TOTAL 22 | YES 22 | NO 0

### §3.2 master design/requirements amendments (S1–S5)

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R4 §3.2 S1.1 | Feature-probe io_uring at startup with kernel gates | YES | `.kiro/specs/sweet-api-framework/requirements.md:147` — "In automatic mode select epoll if io_uring is unavailable" | spec only; 10-row kernel table replaced by a feature-test rule (line 401) plus per-feature floors |
| R4 §3.2 S1.2 | Multishot accept and multishot recv with buffer rings as default path | YES | `.kiro/specs/sweet-server/requirements.md:195` — "probe and enable `io_uring` multishot accept, provided-buffer receive, and submission batching" | spec only; `src/sweet/reactor/io_uring.mojo:1` is a one-line placeholder |
| R4 §3.2 S1.3 | INV-R1: SQE buffers live until CQE, never request arena | YES | `.kiro/specs/sweet-memory/requirements.md:90` — "Consolidates reactor INV-R1 for buffer lifetime" | spec only |
| R4 §3.2 S1.4 (SQPOLL) | SQPOLL opt-in, default off | NO | searched: `SQPOLL\|sq_poll\|NEED_WAKEUP` with `git grep` on 1109985 in `.kiro/specs/**`; only `history/design.md:90`, `history/implementation-roadmap.md:1095` | deferred (DR-29): reactor config defaults fixed at V1.3; no current-spec home |
| R4 §3.2 S1.4 (TASKRUN) | DEFER_TASKRUN recommended default when available | YES | `.kiro/specs/sweet-api-framework/execution-model.md:16` — "Probe and enable `IORING_SETUP_SINGLE_ISSUER`" (same line names DEFER/COOP_TASKRUN) | spec only |
| R4 §3.2 S1.5 (reuseport) | One listener per core with SO_REUSEPORT; A/B before freeze | YES | `.kiro/specs/sweet-server/design.md:163` — "each worker binds its own socket to the same address with `SO_REUSEPORT`" | spec only; no `setsockopt` anywhere in `src/` |
| R4 §3.2 S1.5 (SO_INCOMING_CPU) | Optional SO_INCOMING_CPU pinning behind config flag | NO | searched: `INCOMING_CPU` with `git grep` on 1109985 in `.kiro/specs/**`; only `history/design.md:91`, `history/implementation-roadmap.md:1104` | superseded (dropped in the 2026-12-13 spec rewrite; no deferral recorded) |
| R4 §3.2 S1.5 (eBPF) | Optional SO_ATTACH_REUSEPORT_EBPF steering | YES | `.kiro/specs/sweet-api-framework/request-lifecycle-perf.md:34` — "Symmetric RSS + `SO_ATTACH_REUSEPORT_EBPF`: Pin NIC RX queue `i` → Core `i`" | spec only (Tier-1, evidence-gated) |
| R4 §3.2 S1.6 | Mojo vocabulary: StringSpan, Span[UInt8], def, alloc(Layout) | YES | `.kiro/specs/sweet-api-framework/design.md:142` — "Request borrows input views (`StringSpan`)" | spec only; Components 1–2 retired to `history/`; pin text (`>=1.2.0,<1.3.0`) is stale versus `pixi.toml:13` |
| R4 §3.2 S2.1 | V1 parser behind the seam; native deferred | YES | `.kiro/specs/sweet-api-framework/native-migration.md:59` — "Incremental scalar `HttpParser` with separate request and response modes" | superseded library by N1 (llhttp and trait seam); rule kept (scalar first); also implemented |
| R4 §3.2 S2.2 | G-PARSE: 10M differential fuzz, 10 percent p50, zero crashes | YES | `.kiro/specs/sweet-api-framework/implementation-roadmap.md:47` — "Require ≥10% lower end-to-end p50 on profile A, no tail regression" | superseded library by N1 (baseline is scalar Mojo, not llhttp); rule kept; spec only, not run |
| R4 §3.2 S2.3 | Parser contract: chunked, Content-Length, trailers, obs-fold, limits, smuggling | YES | `.kiro/specs/sweet-api-framework/execution-model.md:70` — "Sweet rejects mixed `Transfer-Encoding` and `Content-Length`, duplicate singleton framing/security headers" ; `src/sweet/http/parser.mojo:213` — "if chunked and fixed:" | also implemented |
| R4 §3.2 S2.4 | Smuggling properties P-S1 to P-S4 | YES | `.kiro/specs/sweet-api-framework/tasks.md:87` — "P-S1–4 reject CL+TE, duplicate CL, crashes/out-of-bounds and invalid folding/line endings" | also implemented (`parser.mojo:213-214, 252-254, 337-351`) |
| R4 §3.2 S2.5 | FFI-crossing budget of about 5 per request, measured in E1 | NO | searched: `FFI crossing\|crossings per request\|callback count` in `.kiro/specs/**`; only `history/design.md:145` | superseded (N1): no callback-based C parser remains; E1 not run |
| R4 §3.2 S3.1 | Component 12 defers to client resolver, origin pool, richer models | YES | `.kiro/specs/sweet-api-framework/native-migration.md:61` — "Mojo DNS client querying configured recursive servers over the reactor" | spec only; applied text sits in retired `history/design.md:736-740` |
| R4 §3.2 S3.2 | Component 12 sync API uses completion-slot mechanism | YES | `.kiro/specs/sweet-http-client/requirements.md:238` — "submit through a bounded SPSC inbox to the target worker shard" | spec only |
| R4 §3.2 S4.1 | Add nghttp2 to the roadmap library table | NO | searched: `nghttp2` in `.kiro/specs/**` (non-history); only prohibitions, e.g. `.kiro/specs/sweet-api-framework/native-migration.md:166` — "No nghttp2 or foreign QUIC provider" | superseded (N1): the action was reversed; h2 must be Mojo behind G-H2 |
| R4 §3.2 S4.2 | h3 stays V3, gated on G-QUIC spike | YES | `.kiro/specs/sweet-api-framework/implementation-roadmap.md:53` — "gated on `G-QUIC` + pure-Mojo TLS 1.3/AEAD Wycheproof/CAVP audit" | superseded library by N1 (ngtcp2, nghttp3, MsQuic); rule kept; deferred (DR-28) |
| R4 §3.2 S4.3 | Push is a no-op; server never sends push | YES | `.kiro/specs/sweet-http2/requirements.md:93` — "THE server SHALL NOT advertise, construct, or send `PUSH_PROMISE`" | spec only |
| R4 §3.2 S5.1 | Phase 1: close listeners, disarm multishot accept | YES | `.kiro/specs/sweet-server/requirements.md:147` — "Phase 1 stop accepting on all listeners and disarm multishot accept" | spec only |
| R4 §3.2 S5.2 | Phase 2: stop reading; Connection: close and GOAWAY | YES | `.kiro/specs/sweet-server/requirements.md:148` — "HTTP/1.1 responses carry `Connection: close`, HTTP/2 and HTTP/3 send graceful GOAWAY" | spec only |
| R4 §3.2 S5.3 | Phase 3: 30 s deadline, abort stragglers, WS/SSE notified with shorter grace | YES | `.kiro/specs/sweet-server/requirements.md:149` — "notified with their protocol-appropriate shutdown message before force-close at their configured shorter grace" | spec only (also WS Req 11 at `.kiro/specs/sweet-websocket/requirements.md:244-252`, SSE Req 9 at `.kiro/specs/sweet-sse/requirements.md:193-205`) |
| R4 §3.2 S5.4 | Wait for logger Flusher drain before exit | YES | `.kiro/specs/sweet-lifecycle/requirements.md:78` — "(7) logger/OTLP flush within the `flush` budget" | spec only |
| R4 §3.2 S5.5 | Drain properties: no unanswered request, no post-abort writes, idempotent shutdown | NO | searched: `idempotent\|double\|twice\|unanswered` in `sweet-server`, `sweet-lifecycle`; nearest are `.kiro/specs/sweet-lifecycle/design.md:212` — "every accepted request reaches one terminal outcome" | partial: missing a server-wide idempotent double-shutdown property and "zero writes after Phase 3"; idempotence exists only per protocol (WS Req 11.5, two-phase GOAWAY) |

TOTAL 24 | YES 19 | NO 5

### §3.3 implementation-status corrections

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R4 §3.3 I1 | Pool keyed by HostPort with no scheme or proxy | NO | searched: `scheme\|proxy` in pool key types under `src/sweet/client/`; key unchanged at `client.mojo:405` — "var key = target.host + ":" + String(target.port)" | open: spec amended, code not; `tests/test_http_client_foundation.mojo:37` still asserts `"example.com:80"`; mitigated today by http-only targets |
| R4 §3.3 I2 | DNS cache has no resolver backend; fallback appended unconditionally | YES | `src/sweet/client/dns.mojo:77` — "var answer = lookup(self.peer, self.port, name, kind," | also implemented (Mojo wire resolver per N1); fallback now only localhost and IPv4 literals (`dns.mojo:123-130`) |
| R4 §3.3 I3 | Jitter deterministic; no retry budget | NO | searched: `jittered_delay_ms\|WaitFullJitter\|RetryBudgetSlot` in `src/`, `tests/`; live path `client.mojo:458` calls `jittered_delay_ms` — "return base + (attempt % (jitter + 1))" (`src/sweet/client/retry.mojo:81`) | partial: real full jitter (`retry.mojo:226-234`) and budget (`retry.mojo:317-355`) exist but only `tests/test_resilience_guard.mojo:39,49-99` exercise them |
| R4 §3.3 I4 | No pipelining trust flag; no TLS or response-header timeout knobs | NO | searched: `trust\|tls_handshake_timeout\|response_header_timeout\|pool_acquire_timeout` in `src/sweet/client/` | open: `ClientConfig` (config.mojo:3-37) and `ClientTimeouts` (client.mojo:23-33) still expose connect/request/idle/dns only |
| R4 §3.3 I5 | Protocol handlers are skeletons; A2/A3 gate their sequencing | YES | `.kiro/specs/sweet-http-client/tasks.md:34` — "4.1 Write coalescing & opt-in H1 pipelining" (Phase 4, after the bounded client) | spec only; skeleton unchanged and stale versus spec (`protocol.mojo:99`, `:148`), unreachable behind SW302 |
| R4 §3.3 I6 | Server parses only method and version; path hardcoded | YES | `src/sweet/server/http.mojo:40` — "var path = parser.request.path" | also implemented; llhttp replaced by the Mojo parser under N1 |
| R4 §3.3 I7 | libuv server, one client, per-read allocation; target shape S1.2/S1.3 | YES | `src/sweet/reactor/epoll.mojo:118` — "comptime SLOTS = 128" | bootstrap half implemented (128 slots, slot-owned 8 KiB buffer at `epoll.mojo:54`); arena and multishot remain spec only, held (S1) |
| R4 §3.3 I8 | parser.mojo is a stub meant to become the HttpParser trait home | YES | `src/sweet/http/parser.mojo:98` — "struct RequestParser(Movable)" | also implemented; superseded shape by N1 (concrete struct with request and response modes, no trait) |

**Is jitter now real?** Partly. A real implementation exists (`src/sweet/client/retry.mojo:226-234`, SplitMix64 `TestRng`, uniform in `[0, min(max, base·2^attempt)]`) and is bound-tested, but the client's live retry loop still uses the deterministic `base + (attempt % (jitter + 1))` via `src/sweet/client/client.mojo:458`. The retry budget is likewise implemented but unwired.

TOTAL 8 | YES 5 | NO 3

### F8 and F9 sub-items

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R4 F8 multishot accept | io_uring multishot accept | YES | `.kiro/specs/sweet-server/requirements.md:70` — "Tier-1 SHALL use `io_uring` multishot accept with fixed-file indices when probed and enabled" | spec only |
| R4 F8 multishot recv | Multishot recv per connection | YES | `.kiro/specs/sweet-api-framework/design.md:137` — "multishot `recv` with provided buffer rings (`RECVSEND_BUNDLE`)" | spec only |
| R4 F8 provided buffer rings | Per-core provided buffer rings recycled on completion | YES | `.kiro/specs/sweet-memory/requirements.md:94` — "SHALL use Provided_Buffer_Rings when supported for receive-side buffering" | spec only (ledger `return_buf == has_buf` at line 95) |
| R4 F8 SQPOLL opt-in | SQPOLL opt-in, never on by default | NO | searched: `SQPOLL` with `git grep` on 1109985 in `.kiro/specs/**`; only retired `history/` drafts | deferred (DR-29) |
| R4 F8 version gating | Every io_uring feature version-gated | YES | `.kiro/specs/sweet-memory/requirements.md:197` — "Provided buffer rings and multishot recv SHALL require Linux kernel ≥ 5.19" | spec only; partial: only the 5.19, 6.1+ and 6.10+ floors survive; rest replaced by "Feature-test io_uring instead of relying on a kernel version" |
| R4 F8 epoll fallback | Epoll remains the final fallback | YES | `.kiro/specs/sweet-api-framework/requirements.md:147` — "In automatic mode select epoll if io_uring is unavailable" | spec only; epoll is the only implemented reactor |
| R4 F8 runtime feature probe | Probe features at runtime, degrade gracefully | YES | `.kiro/specs/sweet-api-framework/requirements.md:153` — "Feature-probe optional transport hints and keep defaults measurable" | spec only |
| R4 F8 registered files / scatter-gather | Registered files; linked SQEs for writev-style output | YES | `.kiro/specs/sweet-api-framework/design.md:137` — "direct-to-fixed-file multishot accept (`IORING_FILE_INDEX_ALLOC`)" | spec only |
| R4 F9 SO_REUSEPORT | SO_REUSEPORT as the V1.3 accept mechanism | YES | `.kiro/specs/sweet-server/requirements.md:69` — "reuseport distribution across workers (default where supported)" | spec only; no `setsockopt` in `src/` |
| R4 F9 SO_INCOMING_CPU | SO_INCOMING_CPU pinning as a config flag | NO | searched: `INCOMING_CPU` with `git grep` on 1109985 in `.kiro/specs/**`; only `history/design.md:91` | superseded (dropped in the spec rewrite) |
| R4 F9 eBPF reuseport steering | SO_ATTACH_REUSEPORT_EBPF steering behind config | YES | `.kiro/specs/sweet-http3/requirements.md:140` — "Tier-1 server SHALL use `SO_ATTACH_REUSEPORT_EBPF` for ingress worker selection when supported" | spec only |
| R4 F9 XDP / AF_XDP | XDP early drop and AF_XDP kept as horizons | NO | searched: `\bXDP\b\|AF_XDP` with `git grep` on 1109985 in `.kiro/specs/**`; no hits | open: horizon status recorded only in HEAD-only research docs and `rough_plan_blitz.md` |
| R4 F9 kTLS | kTLS noted as V2-plus, not designed around now | YES | `.kiro/specs/sweet-http2/requirements.md:153` — "SHOULD use Linux `kTLS` for eligible bulk record processing only after runtime capability probing" | spec only (Tier-1 optional) |

TOTAL 13 | YES 10 | NO 3

### Experiments (§5) and spikes

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R4 E1 | llhttp versus native SIMD parser | NO | searched: `llhttp\|SIMD\|differential` in `benchmarks/`, `verification/`, `.kiro/specs/**` | deferred (DR-27): gate redefined as SIMD versus scalar, pending; only bounded framing TLA/replay models exist |
| R4 E2 | Multishot recv plus buffer rings versus per-connection recv | NO | searched: `io_uring` in `src/`, `benchmarks/`, `verification/`; `src/sweet/reactor/io_uring.mojo:1` — "# io_uring implementation" | superseded (S1): implementation held, no io_uring code, no result |
| R4 E3 | SQPOLL on/off at realistic load | NO | searched: `SQPOLL` in `benchmarks/`, `verification/`, `tests/`; no hits | deferred (DR-29), held (S1); no result |
| R4 E4 | Sync-API bridging cost | NO | searched: `futex\|park\|bridging` in `benchmarks/`, `tests/`; no hits | open: no completion-slot bridge exists; sync driver is off-loop (`src/sweet/reactor/outbound.mojo:122-124`) |
| R4 E5 | QUIC stack spike | NO | searched: `G-QUIC\|ngtcp2\|MsQuic` in `.kiro/specs/**` (non-history); only the gate name at `implementation-roadmap.md:53` | deferred (DR-28); superseded library by N1; no result |
| R4 E6 (extra) | Drain soak under 5k connections | NO | searched: `drain` in `benchmarks/`, `tests/`, `verification/`; only an abstract 2-provider model at `verification/tla/Lifecycle.tla:34` — "Progress == <>Done" | open: no drain implementation to soak |
| R4 E7 (extra) | Happy Eyeballs versus sequential connect | NO | searched: `8305\|family rac` in `benchmarks/`, `tests/`; no hits | open: "family racing ... remain open" (`native-migration.md:19`) |
| R4 §4/§5 "S1–S4" | R4 defines no spikes named S1–S4 | NO | searched: `S[1-4]` headings in `docs/research/04-http-transport.md`; S1–S5 are the §3.2 amendments (Table 3) | nearest spikes SP-1..SP-4 belong to `docs/research/11` §5: "Implementation and all three spikes remain held under S1" (`.kiro/specs/sweet-api-framework/implementation-roadmap.md:36`) |

TOTAL 8 | YES 0 | NO 8

### §4 risk-register rows naming an action not already covered

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R4 R-T1 | Keep a fallback parser behind the seam even after V2 | YES | `.kiro/specs/sweet-api-framework/implementation-roadmap.md:48` — "Keep scalar available." | superseded library by N1; rule kept; spec only |
| R4 R-T3 | Test with 2 or more concurrent sync calls per core | NO | searched: `concurrent sync\|sync calls per core\|SyncCall` in `.kiro/specs/**`, `tests/` | partial: guard rule exists (CLI-09.4) and "Prove blocking calls are excluded from reactor workers" (`.kiro/specs/sweet-api-framework/tasks.md:96`), but no such test is required or written |
| R4 R-T6 | Probe, degrade, epoll fallback; document minimum supported kernel | YES | `.kiro/specs/sweet-memory/requirements.md:197` — "SHALL require Linux kernel ≥ 5.19" | spec only; partial: floors are per-feature (5.19, 6.1+, 6.10+); no single Tier-0 minimum stated |
| R4 R-T13 | Disable 0-RTT by default for non-idempotent requests | YES | `.kiro/specs/sweet-http-client/requirements.md:177` — "permit early data only for operations whose frozen effect contract is replay-safe" | spec only (in the client spec; no TLS spec exists yet) |

TOTAL 4 | YES 3 | NO 1

R-T2, R-T4, R-T5, R-T7 to R-T12 and R-T14 name no action beyond the amendment rows: A2, S1.3, S1.4 (SQPOLL), A3.4/S4.1, A6.2, A5.2, A1, S5.3, S1.6 and S2.3/S2.4 respectively.

**Method.** `.kiro`, `src`, `tests`, `benchmarks` and `verification` are identical to 1109985. All negative searches were re-run with `git grep` on the commit. The untracked `docs/research/FINDINGS-AUDIT.md` was not used.

TOTAL 90 | YES 70 | NO 20

**What R4 shows.**

1. **Specified is not wired.** Origin-keyed pools, the deadline ladder, Happy
   Eyeballs, real jitter and the retry budget are all in `sweet-http-client`, but
   the live client still keys its pool on `host:port` (`src/sweet/client/client.mojo:405`)
   and still calls the deterministic `base + (attempt % (jitter + 1))`
   (`src/sweet/client/retry.mojo:81`) from `client.mojo:458`, although a real
   full-jitter implementation sits unwired at `retry.mojo:226-234`.
2. **Three applied rules were dropped by the spec split of 2026-12-13** — SQPOLL
   opt-in, `SO_INCOMING_CPU` pinning and the kernel version table. They survive only
   in `.kiro/specs/sweet-api-framework/history/design.md:87-91`, which the current
   design retires. `history/` is evidence of past application, never of a current rule.
3. **All seven transport experiments are open**, and `src/sweet/reactor/io_uring.mojo`
   is a one-line placeholder.

**Least certain rows** (as reported by the audit pass): SQPOLL opt-in and
`SO_INCOMING_CPU` flip to YES if `history/` counts as a current spec passage; S5.5
is partial (per-protocol idempotence exists, a server-wide double-shutdown property
does not); A3.4 is YES as a conditional rule while S4.1 is NO as an unconditional
library add; I5, I7 and I8 read "bootstrap defect fixed, Tier-1 shape held".

## 05 — Observability and the logger (R5)

R5 is absorbed into the specs almost completely, and almost nothing behind it is
implemented or verified: none of the 12 logger defects is fixed, none of its 8
experiments has been run, and none of its 20 invariants is in
`verification/registry/invariants.json`.


**Path aliases used in the evidence column**

All paths are relative to the repository root.

- HC-REQ: `.kiro/specs/http-client-and-logger-enhancement/requirements.md`
- HC-DES: `.kiro/specs/http-client-and-logger-enhancement/design.md`
- HC-TASKS: `.kiro/specs/http-client-and-logger-enhancement/tasks.md`
- LOG-REQ: `.kiro/specs/sweet-logger/requirements.md`
- LOG-DES: `.kiro/specs/sweet-logger/design.md`
- LOG-TASKS: `.kiro/specs/sweet-logger/tasks.md`
- OBS-REQ: `.kiro/specs/sweet-observability/requirements.md`
- OBS-DES: `.kiro/specs/sweet-observability/design.md`
- AF-REQ: `.kiro/specs/sweet-api-framework/requirements.md`
- SYN: `docs/research/11-synthesis-spec-merge-proposal.md`
- REG: `verification/registry/invariants.json`
- PIXI: `pixi.toml`
- LOG/: `src/sweet/logging/`
- OBS/: `src/sweet/observability/`
- LINUX: `src/sweet/platform/linux.mojo`
- TESTS/: `tests/`
- BENCH/: `benchmarks/`

### §1 Lead findings

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R5 F1 | Two-tier level stripping; purity contract; verify by E2 | YES | HC-DES:325 — "begin with `comptime if CALLSITE_LEVEL < COMPILE_TIME_FLOOR: return`" | spec only; also LOG-REQ:51. No code: runtime guard only (LOG/logger.mojo:113) |
| R5 F2 | Legacy logger is a skeleton with 11 defects | YES | HC-TASKS:736 — "Logger Defect-Fix Phase (Amended: 05-observability §3.1.3 ledger / DR-19)" | spec only (HC-REQ:172–396); 0/12 fixed in legacy code, see D table |
| R5 F3 | Pointer-based `.bind()` context must become copy-into-slot | YES | HC-DES:298 — "Pointer-based `.bind()` context is superseded" | also implemented in staging (LOG/photon.mojo:20–49). Rough plan at HEAD still uncorrected (docs/rough_plan_server.md:754) |
| R5 F4 | Coarse per-tick clock; order by `(core_id, seq)`; no sub-ms guarantee | YES | OBS-DES:410 — "Cross-core ordering is defined by `(core_id, seq)`, not timestamps" | spec only; logger side since replaced by per-record `tsc_raw` (LOG-REQ:142) |
| R5 F5 | UDP sink needs 2048 guard, persistent socket, escalation trigger | YES | HC-REQ:382 — "datagrams SHALL be capped at 2048 bytes (RFC 5426)" | spec only, in the superseded package; sweet-logger has no cap (searched "2048"); code still opens a socket per message |
| R5 F6 | Per-core owner-written metric cells merged at scrape; Prometheus text | YES | OBS-REQ:48 — "each cell SHALL be written only by its owning core" | also implemented in part (OBS/wide_event.mojo:59–110); no registry, guard or endpoint in code |
| R5 F7 | Zero-alloc W3C context in `RequestContext`; head sampling on trace-id bits | YES | OBS-REQ:234 — "sampled = (trace_id low bits mod 10000) < rate_basis_points" | also implemented in part (OBS/wide_event.mojo:120–136); no parser, span ring or export in code |
| R5 F8 | Req 24 becomes Metrics + Tracing specs with ownership contract | YES | AF-REQ:387 — "Metrics and tracing are specified by the dedicated package spec" | spec only; ownership table at OBS-DES:392–406; implementation held (OBS-REQ:11) |

TOTAL 8 | YES 8 | NO 0

### §3.1 Logging amendments

All 28 are encoded in `http-client-and-logger-enhancement`, which that file's own header marks "Retain this file for historical traceability" (HC-REQ:3–8).

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R5 §11.1 | Wire slot and callsite table replace `LogRecord` | YES | HC-DES:300 — "The runtime hot path never constructs a `Dict`, `LogEntry`, or `String`" | spec only + staging (LOG/photon.mojo:60–89); legacy path unchanged |
| R5 §11.3 | Cache coarse timestamp per tick; monotonic span durations | YES | OBS-DES:410 — "Each core refreshes `cached_timestamp_ms` once per event-loop tick"; also HC-DES:323 | spec only; sweet-logger captures `tsc_raw` per record instead (LOG-REQ:47, 142); see closing note 4 |
| R5 §11.4 | Two-tier stripping plus argument purity contract | YES | HC-REQ:175 — "arguments SHALL be pure per the documented purity contract" | spec only; purity wording absent from sweet-logger (searched "purity"); lazy thunk instead (LOG-REQ:168) |
| R5 §11.5 | Sink policies: append fd, rename rotation, UDP cap, isolation | YES | HC-DES:327 — "persistent socket, 2048-byte cap, `dropped_oversized` counter" | spec only; throttled-stderr internal-error line not carried (searched); legacy sinks unchanged |
| R5 §11.6 | Source location per callsite, zero runtime cost | YES | HC-DES:329 — "captured per callsite in `CallsiteTable` (zero runtime cost)" | spec only; also LOG-REQ:138; `CallsiteDescriptor` has keys and mask only (photon.mojo:53–55) |
| R5 Req 10.1 | Write NDJSON into fixed slots; no Dict/LogEntry/String | YES | HC-REQ:172 — "SHALL NOT construct Dict, LogEntry, or intermediate String objects" | spec only; LOG/logger.mojo:118–127 still allocates per call |
| R5 Req 10.2 | Benchmark allocations; target 0 per call | YES | HC-REQ:173 — "THE target SHALL be 0 heap allocations per call" | spec only; no benchmark counts allocations (BENCH/http_client_logger_enhancement.mojo:9–16) |
| R5 Req 10.3 | Six levels including TRACE | YES | HC-REQ:174 — "six levels (TRACE, DEBUG, INFO, WARN, ERROR, FATAL)" | spec only; code has five (LOG/logger.mojo:19–36) |
| R5 Req 10.4 | Compile-time strip of the formatting body | YES | HC-REQ:175 — "eliminate the formatting body of stripped calls (`comptime if`)" | spec only; no `comptime if` under src/sweet/logging (searched) |
| R5 Req 10.5 | Entry carries coarse timestamp, fields, source location | YES | HC-REQ:176 — "timestamp (coarse cached clock), level, message, structured fields, and source location" | spec only; code has logical clock and no source location |
| R5 Req 11.1 | Fixed-slot SPSC ring per producer core | YES | HC-REQ:187 — "fixed-slot SPSC ring buffer per producer core; slots SHALL be pre-allocated" | spec only + unwired `CoreLogRing` (photon.mojo:96–152); legacy queue is a worker-local String ring (queue.mojo:26–43) |
| R5 Req 11.2 | Dedicated Flusher thread; Phase-3 flush single-core | YES | HC-REQ:188 — "dedicated Mojo Flusher pinned to a flusher core" | spec only (text amended for N1); `start()` sets a bool (LOG/worker.mojo:22–23) |
| R5 Req 11.3 | Drop when full plus per-core counter; opt-in block mode | YES | HC-REQ:189 — "drop the record and increment a per-core `dropped` counter" | spec only + partly in code (queue.mojo:27–30; photon.mojo:136–144) |
| R5 Req 11.4 | Dropped counts and queue depth as self-metrics | YES | HC-REQ:190 — "expose dropped counts and queue depth as self-metrics" | spec only; names at LOG-DES:345–347 |
| R5 Req 11.5 | Shutdown drain with bounded deadline and lifetime guard | YES | HC-REQ:191 — "the flusher drains rings within a bounded deadline" | spec only; also LOG-REQ:144 |
| R5 Req 11.6 | Parent/child flush drains shared pipeline, never raises | YES | HC-REQ:192 — "flush() on parent or child SHALL drain the same shared pipeline" | already in legacy code: shared `LoggerCore` (logger.mojo:103; core.mojo:29–32) |
| R5 Req 13.1 | Match serializer keys via static callsite table | YES | HC-REQ:218 — "match on field keys via the static callsite table" | spec only; sweet-logger uses a comptime `@secret` mask (LOG-REQ:149); legacy compares strings (serializer.mojo:44–48) |
| R5 Req 13.2 | Honor `preserve_suffix` | YES | HC-REQ:219 — "SHALL honor `preserve_suffix`" | spec only; tracked open (HC-TASKS:753); code still broken (serializer.mojo:19–25); absent from sweet-logger |
| R5 Req 13.3 | Mask slot bytes in place, not copies | YES | HC-REQ:220 — "operate on slot bytes in place (masking during serialization)" | spec only; staging omits hidden fields at encode (photon.mojo:76–78) |
| R5 Req 15.1 | Deterministic sampler hashes callsite id, not length | YES | HC-REQ:244 — "stable hash of the callsite id (template identity), not message length" | spec only; tracked open (HC-TASKS:754); code hashes length (sampler.mojo:21) |
| R5 Req 15.2 | Random sampler uses per-core CSPRNG | YES | HC-REQ:244 — "the random sampler SHALL use the per-core CSPRNG, not level arithmetic" | spec only; code still adds `level.value * 13` (sampler.mojo:23) |
| R5 Req 15.3–15.4 | Keep Error/Fatal bypass and sample metadata | YES | HC-REQ:243 — "always log messages at Error and Fatal levels regardless of sampling rate" | already implemented (sampler.mojo:15–16; logger.mojo:124–126) |
| R5 Req 27.1 | File sink appends via persistent fd, no re-read | YES | HC-REQ:381 — "SHALL NOT re-read the file to write" | spec only; tracked open (HC-TASKS:741); sink.mojo:85–90 re-reads and rewrites |
| R5 Req 27.2 | One persistent UDP socket; 2048-byte cap | YES | HC-REQ:382 — "one persistent UDP socket for its lifetime" | spec only; tracked open (HC-TASKS:742); socket now closed but still per message |
| R5 Req 27.3 | Rotation renames and reopens, never truncates | YES | HC-REQ:383 — "SHALL never truncate the active file in place" | spec only; tracked open (HC-TASKS:752); sink.mojo:88–89 still truncates |
| R5 Req 27.4 | Memory-accounting sink is test-only | YES | HC-REQ:384 — "SHALL NOT retain entries in production configurations" | spec only; tracked open (HC-TASKS:750); sink.mojo:94 unbounded; absent from sweet-logger |
| R5 Req 28.1 | Logger self-metrics: dropped, depth, sink errors, lag | YES | HC-REQ:394 — "`dropped_total` (per core and sum), `queue_depth`, `sink_error_total{sink}`" | spec only; also OBS-REQ:143, LOG-DES:342–351 |
| R5 Req 28.2 | Auto-attach `trace_id`/`span_id` to request-path lines | YES | HC-REQ:395 — "attach `trace_id` and `span_id` to every request-path log line" | spec only; also OBS-REQ:260, LOG-REQ:156; legacy `LogEntry` has no trace fields |

TOTAL 28 | YES 28 | NO 0

### INV-L1..L6

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R5 INV-L1 | Borrow only process-static bytes; copy dynamic values | YES | HC-DES:316 — "Every dynamic value is **copied** into the slot" | spec only + staging copy (photon.mojo:44–48). Not in REG |
| R5 INV-L2 | No arena, stack or field-dict pointer stored in a slot | YES | HC-DES:317 — "no pointer into a request arena, stack frame, or child-logger field dict" | spec only. Not in REG. Closest successor is `INV-W2` (OBS-DES:430) |
| R5 INV-L3 | Slot owned by ring until consumed; sink owns during write | YES | HC-DES:318 — "owned by the ring from publish until the Flusher consumes it" | also in staging: `publish()` after `format_next` (photon.mojo:216–219), asserted TESTS/test_logger_photon.mojo:36 |
| R5 INV-L4 | Callsite table process-lifetime, read-only after startup | YES | HC-DES:319 — "process-lifetime, read-only after startup, never freed" | spec only; consistent with immutable descriptors plus a separate Interest array (LOG-REQ:100) |
| R5 INV-L5 | Child loggers hold only static pointers; copy dynamic values | YES | HC-DES:320 — "copies any dynamic bound values at slot-write time" | spec only + legacy code shares `LoggerCore` and copies fields (logger.mojo:101–110) |
| R5 INV-L6 | Flusher owns per-batch buffer; sinks own transport state | YES | HC-DES:321 — "The Flusher thread owns the drain batch buffer per batch" | spec only; no counterpart among `INV-LOG-1..10`; no flusher thread in code |

TOTAL 6 | YES 6 | NO 0

- **Registry:** searched "INV-L" in `verification/registry/invariants.json`; not found for any of the six.
- **Successor set:** OBS-REQ:9 says these are superseded by `sweet-logger` `INV-LOG-1..10`. That set is not a one-to-one map (L3 maps to `INV-LOG-2`; L6 has no counterpart).
- **Successors unregistered too:** LOG-DES:181 says `INV-LOG-1..10` are "not yet populated in the active S1 registry".

### Defect ledger D1..D12 (code status)

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R5 D1 | Multi-alloc per call (`LogEntry`, Dict, `to_json`) | NO | searched: wire slot in src/sweet/logging — only unwired photon.mojo; logger.mojo:118–127 still allocates | deferred (DR-19): tracked open HC-TASKS:744 |
| R5 D2 | O(n) `pop(0)` queue; not lock-free or thread-safe | NO | searched: lock-free SPSC on the legacy path — queue.mojo:1 "Worker-local bounded FIFO" | partial: O(1) ring landed 2026-12-13 (queue.mojo:26–43); SPSC ring exists only unwired (photon.mojo:96–152). Tracked HC-TASKS:745 |
| R5 D3 | No background worker; `start()` sets a bool | NO | searched: thread spawn in src/sweet/logging — none; worker.mojo:22–23 `self.running = True` | deferred (DR-19): tracked open HC-TASKS:746 |
| R5 D4 | File sink re-reads and rewrites whole file | NO | searched: append mode in src/sweet/logging — none; sink.mojo:87–90 `read_text` + `write_text` | deferred (DR-19): first in wave 1, HC-TASKS:741 unchecked |
| R5 D5 | UDP socket per message; fd leak; no size cap | NO | searched: persistent socket or 2048 cap in src/sweet/logging and src/sweet/platform — none; LINUX:69 `socket` per send | partial: fd now closed (LINUX:82, a side effect of the N1 adapter move, not a DR-19 fix); still one socket per message, no cap. Tracked HC-TASKS:742 |
| R5 D6 | Rotation truncates in place | NO | searched: rename/reopen in src/sweet/logging — none; sink.mojo:89 `existing = ""` | deferred (DR-19): tracked open HC-TASKS:752 |
| R5 D7 | `preserve_suffix` ignored | NO | searched: suffix handling in src/sweet/logging — serializer.mojo:19–25 returns `self.replacement_prefix` from both branches | deferred (DR-19): tracked open HC-TASKS:753; no test covers it |
| R5 D8 | Sampler hashes message length; adds level arithmetic | NO | searched: callsite hash or CSPRNG in sampler.mojo — none; sampler.mojo:21–23 | deferred (DR-19): tracked open HC-TASKS:754; unwired `SamplerSlot` (photon.mojo:222–237) is a different sampler |
| R5 D9 | Timestamps from logical `tick()` counter | NO | searched: real clock read in logger.mojo — none; logger.mojo:88–89 `clock_ms += delta_ms` | deferred (DR-19): tracked open HC-TASKS:747 |
| R5 D10 | `LogSink.entries` grows without bound | NO | searched: trim or test-only guard in src/sweet/logging — none; sink.mojo:94 `self.entries.append(entry)` | deferred (DR-19): tracked open HC-TASKS:750; rule absent from sweet-logger |
| R5 D11 | Only five levels; TRACE missing | NO | searched: TRACE in src/sweet/logging — not found; logger.mojo:19–36 | deferred (DR-19): tracked open HC-TASKS:748 |
| R5 D12 | No source location captured | NO | searched: source location and `__source_location` in src/sweet/logging — not found | deferred (DR-19): tracked open HC-TASKS:749 |

TOTAL 12 | YES 0 | NO 12

**The D1–D12 labels describe a different defect set in the two specs.** R5's ledger is kept correctly in HC-TASKS:740–755. The authoritative sweet-logger package claims to preserve "all twelve DR-19 defect closures (`D1–D12`)" (LOG-REQ:16) but redefines the labels (LOG-DES:359–370; LOG-TASKS:13–27):

| # | R5 §3.1.3 ledger | sweet-logger design §12 |
|---|---|---|
| D1 | multi-alloc per call | invalid JSON / UTF-8 escaping |
| D2 | O(n) `pop(0)` queue | split UTF-8 on truncation |
| D3 | no background worker | missing `\n` / line corruption |
| D4 | file sink O(n²) rewrite | SPSC data race / consumer UAF |
| D5 | UDP socket-per-message fd leak | wraparound sentinel collision |
| D6 | rotation truncates in place | non-atomic / symlink-unsafe rotation |
| D7 | `preserve_suffix` ignored | unbounded disk growth |
| D8 | sampler semantics wrong | slow network sink stalls stdout |
| D9 | logical `tick()` clock | silent drop loss |
| D10 | `entries.append` unbounded | shutdown log loss |
| D11 | missing TRACE level | secret leakage across rings |
| D12 | no source location | clock skew / idle-core stall |

By content, the authoritative package covers most R5 defects through its R-LOG requirements. It does not carry the 2048-byte cap, `preserve_suffix`, or the memory-accounting sink rule.

### Metrics M1..M10 and tracing T1..T9

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R5 M1 | Comptime metric registry; per-core cells; no alloc or locks | YES | OBS-REQ:45 — "SHALL declare every metric at compile time: name, help text, type" | spec only; no `MetricRegistry` in code (searched src/, tests/) |
| R5 M2 | Non-atomic counter add; merge by sum; P-M1 | YES | OBS-REQ:58 — "SHALL perform a local (non-atomic when the cell is core-private) integer add" | also implemented in part (OBS/wide_event.mojo:81–91) |
| R5 M3 | Fixed log-linear histogram buckets; `_sum` and `_count` | YES | OBS-REQ:70 — "fixed log-linear buckets pre-allocated at startup (HdrHistogram-style, constant footprint)" | also implemented in part: 65 power-of-two buckets (wide_event.mojo:69–71); no exposition |
| R5 M4 | Per-core request counters; optional `sweet_core` series | YES | OBS-REQ:82 — "total requests per core as counters merged by sum" | spec only |
| R5 M5 | Arena, pool and queue-depth gauges read at scrape | YES | OBS-REQ:94 — "gauges read at scrape time from owning-core state" | spec only |
| R5 M6 | Errors counted under bounded enum; `other` fallback | YES | OBS-REQ:106 — "count errors by a bounded, comptime-declared error-type enum" | spec only |
| R5 M7 | Admin `/metrics` text endpoint; seqlock merge; bounded retry | YES | OBS-REQ:117 — "admin `/metrics` endpoint serving Prometheus text format" | also implemented in part: bounded snapshot retry (wide_event.mojo:106–110); no endpoint |
| R5 M8 | CardinalityGuard: comptime labels, 512 cap, rejection counter | YES | OBS-REQ:131 — "cap series per metric (default 512)" | spec only; no `CardinalityGuard` in code (searched) |
| R5 M9 | Framework self-metrics | YES | OBS-REQ:143 — "log dropped totals, log queue depth, sink error totals" | spec only |
| R5 M10 | Benchmarks plus property tests P-M1..P-M3 | YES | OBS-REQ:154 — "P-M1 ... P-M2 ... P-M3 (0 heap allocations in record paths, measured)" | spec only; no committed metric benchmark (searched benchmarks/) |
| R5 T1 | Fixed-size `Trace_Context` carried explicitly | YES | OBS-REQ:179 — "fixed-size value type (16-byte trace id, 8-byte span id, 1-byte flags)" | also implemented in part: header id arrays (wide_event.mojo:156–158) |
| R5 T2 | Strict total `traceparent` parse over ≤55 bytes | YES | OBS-REQ:190 — "exact lengths (32/16 hex chars), lowercase hex, non-zero ids" | spec only; no parser in code (searched "traceparent" in src/, tests/) |
| R5 T3 | Bounded raw `tracestate` passthrough | YES | OBS-REQ:201 — "bounded (≤ 512-byte) raw `tracestate` value for pass-through" | spec only; oversize-as-absent added at OBS-REQ:202 |
| R5 T4 | Root trace id from per-core CSPRNG; never all-zero | YES | OBS-REQ:212 — "128-bit trace id from per-core CSPRNG state seeded from OS entropy" | spec only |
| R5 T5 | Fixed arena-owned span record copied into `Span_Ring` | YES | OBS-REQ:223 — "fixed-size struct owned by the request arena" | spec only; no `SpanRecord` in code (searched) |
| R5 T6 | Head sampling on trace-id low bits; consistent across services | YES | OBS-REQ:234 — "sampled = (trace_id low bits mod 10000) < rate_basis_points" | also implemented: OBS/wide_event.mojo:132; tested TESTS/test_obs_debug_core.mojo:62–66 |
| R5 T7 | NDJSON span export V1; OTLP V2; no request-thread alloc | YES | OBS-REQ:247 — "render them as NDJSON log events through the existing sink pipeline" | spec only; OTLP V2 deferred (DR-28) behind E7 (OBS-REQ:250) |
| R5 T8 | Logger attaches `trace_id`/`span_id`; `request_id` equals trace id | YES | OBS-REQ:260 — "attach `trace_id` and `span_id` to every request-path log line" | spec only |
| R5 T9 | Tail sampling out of process | YES | OBS-REQ:274 — "Cross-service distributed tail sampling SHALL be out of scope in-process" | spec only; W3 later adds local single-hop exit promotion (OBS-REQ:275) |

TOTAL 19 | YES 19 | NO 0

### Draft invariants and other §3.2 rules

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R5 INV-M1 | No heap allocation or locks on metric record path | YES | OBS-DES:418 — "no heap allocation and no locks on any metric record path" | spec only, renamed `INV-OBS-M1`; not in REG (its `INV-M*` entries are owned by `sweet-memory`) |
| R5 INV-M2 | Cell written only by owning core; seqlock guards reads | YES | OBS-DES:419 — "written only by its owning core" | also implemented in part: odd/even `seq` (wide_event.mojo:73–91) |
| R5 INV-M3 | Metric names and labels comptime-declared | YES | OBS-DES:420 — "metric names/labels are comptime-declared" | spec only |
| R5 INV-M4 | Series per metric ≤ 512; rejections counted | YES | OBS-DES:421 — "series count per metric ≤ cap (512 default)" | spec only |
| R5 INV-T1 | One trace id per request, set at edge | YES | OBS-DES:423 — "a request carries exactly one trace id for its lifetime" | spec only |
| R5 INV-T2 | `traceparent` parse total on any input | YES | OBS-DES:424 — "traceparent parsing is total (no alloc/raise/panic) on any input" | spec only |
| R5 INV-T3 | Export copies fixed bytes; ring never borrows arena | YES | OBS-DES:425 — "the ring never borrows arena memory" | spec only |
| R5 INV-T4 | Unsampled traces emit no span bytes | YES | OBS-DES:426 — "unsampled traces emit no span bytes except the root access-log line" | spec only |
| R5 INV-T5 | Export never blocks or allocates on request thread | YES | OBS-DES:427 — "overflow is dropped-and-counted" | also implemented in part: non-blocking ring drop counters (wide_event.mojo:486–494) |
| R5 §3.2 sampling rule | Same algorithm everywhere; dev default 10% | YES | OBS-DES:163 — "decision on trace-id low bits" | spec only; code matches (`ingress`, wide_event.mojo:120–136) |
| R5 §3.2 slot rules | Slot bytes owned; static keys borrowed; arena pointer forbidden | YES | OBS-DES:398 — "Reused after Flusher consumes" | spec only. R5 names `LogSlot` and `Span_Ring` slot, not `WideEventSlot`; that is a later W1 term (OBS-REQ:29) |
| R5 §3.2 ownership table | Owner and freed-when per object | YES | OBS-DES:403 — "Never (process lifetime)" | spec only; table at OBS-DES:392–406 |
| R5 §3.2 non-goals | OTLP V2, tail sampling out, no push, no TLS on /metrics | YES | OBS-DES:538 — "OTLP export — V2, gated on R5 E7" | spec only |
| R5 §3.2 Component M | Aggregation mapping and exposition names | YES | OBS-DES:130 — "Aggregation mapping (Seastar model): counters sum" | spec only; names at OBS-DES:132 |
| R5 §3.2 P-M1..M4, P-T1..T5 | Testable correctness properties | YES | OBS-DES:442 — "sum over cores of a counter's delta equals the number of recorded events" | spec only; OBS-DES:440–492 |

TOTAL 15 | YES 15 | NO 0

### §5 Experiments

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R5 E1 | Allocation count: legacy path vs slot writer | NO | searched: allocation harness or "E1" in benchmarks/, tests/, verification/ — none | open: planned gate only (HC-TASKS:755) |
| R5 E2 | Does comptime stripping remove call and argument evaluation | NO | searched: binary diff or side-effect counter in tests/, benchmarks/, verification/ — none | open: "verified by experiment E2" is asserted but never run (HC-DES:325); no recorded source-location probe |
| R5 E3 | SPSC ring throughput and correctness across cores | NO | searched: "E3", SPSC throughput in benchmarks/, verification/, .kiro/specs — none | open: only planned falsifiers (LOG-TASKS:16) |
| R5 E4 | Clock costs and cross-core skew | NO | searched: "E4", skew measurement in benchmarks/, verification/, .kiro/specs — none | open |
| R5 E5 | Counter and histogram record cost | NO | searched: "E5", counter increment ns in benchmarks/, verification/ — none | open |
| R5 E6 | Exposition cost | NO | searched: exposition or render benchmark in benchmarks/, verification/ — none | open: figure carried only as an estimate (OBS-REQ:428 "[est., R5 E6]") |
| R5 E7 | `traceparent` parse cost; OTLP encode allocations | NO | searched: parse benchmark or OTLP prototype in benchmarks/, verification/ — none | open (OTLP half deferred, DR-28); kept as a gate (OBS-REQ:250) |
| R5 E8 | Overload drill on the log ring | NO | searched: overload or saturation drill in tests/, verification/ — none | open: planned gate only (HC-TASKS:755) |

TOTAL 8 | YES 0 | NO 8

### §4 Risk register (rows naming an action not already covered)

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R5 R-01 | Pin toolchain; comptime feature probe; keep runtime fallback | YES | PIXI:13 — `mojo = ">=1.3.0,<1.4.0"`; HC-DES:325 — "gate on a comptime feature check or pin the toolchain" | pin applied; probe and fallback spec only; LOG-TASKS:3 still cites `<1.3.0` |
| R5 R-03 | Start conservative; cross-core SPSC only after E3; seqlock metrics | NO | searched: "after E3", "conservative variant" in .kiro/specs — not found | partial: seqlock metrics are encoded (OBS-DES:419) and in code; the E3 gate was dropped, SPSC rings are specified directly (LOG-REQ:141) |
| R5 R-05 | Adopt amendments; fix D4/D5 first | YES | LOG-TASKS:5 — "DR-19 defect-closure order (`D4/D5 -> D1-D3/D9-D12 -> D6-D8`)" | spec only / tracked open; the LOG-TASKS D-labels denote a different defect set |
| R5 R-08 | CI test on registry series count | YES | OBS-REQ:156 — "A CI test SHALL assert the registry's total series count stays within the M8 caps" | spec only; no registry exists to test |

TOTAL 4 | YES 3 | NO 1

R-02, R-04, R-06, R-07 and R-09 through R-14 name no action beyond rows above:
- R-02: §11.4 and E2
- R-04: INV-L1 and INV-L2
- R-06: §11.3 and E4
- R-07: §11.5 and Req 27.2
- R-09: M7
- R-10: T9
- R-11: T7.4 and E7
- R-12: Req 11.4 and 11.5
- R-13: T3
- R-14: M7.1, M8.2 and E6

TOTAL 100 | YES 79 | NO 21


**What R5 shows, and four caveats that limit the YES count.**

1. **Twelve defects, zero fixes.** Every defect in the ledger is still in the
   legacy logger (`src/sweet/logging/`): the file sink re-reads and rewrites the
   whole file, the UDP sink opens a socket per message, rotation truncates in
   place, `preserve_suffix` is ignored, the sampler hashes message length, the
   clock is a logical `tick()` counter, there is no TRACE level and no source
   location. The fix tasks exist and are all unchecked.
2. **The D1–D12 labels mean two different things.** The
   `http-client-and-logger-enhancement` tasks keep R5's ledger. The authoritative
   `sweet-logger` package says it preserves "all twelve DR-19 defect closures"
   (`requirements.md:16`) but redefines D1–D12 in its design §12 (D1 is "invalid
   JSON / UTF-8 escaping", D4 is "SPSC data race", and so on). By content it
   covers most of R5; by identifier it points elsewhere.
3. **Four rules live only in the package marked historical.** The 2048-byte UDP
   cap, `preserve_suffix`, the test-only memory sink and the purity contract are
   in `http-client-and-logger-enhancement` (whose own header says "Retain this file
   for historical traceability"), in no authoritative package, and absent from
   `sweet-logger`. If that package is ever retired, they disappear. The per-tick
   coarse clock (§11.3) is also absent from `sweet-logger`, but it does have an
   authoritative home: `sweet-observability/design.md:410`.
4. **Two active specs disagree on timestamps**: `sweet-observability/design.md:410`
   orders by `(core_id, seq)` and never by timestamp, while
   `sweet-logger/requirements.md:47,142` captures `tsc_raw` per record and orders
   by calibrated TSC.

Least certain rows: D1–D12 are NO on the reading that an unchecked task is a plan;
INV-L1…L6 are YES on verbatim text that `sweet-observability/requirements.md:9`
calls superseded by `INV-LOG-1..10`; T9 is YES although the observability spec
later adds in-process exit promotion.

---

## 06 — Runtime services (R6)

Five services, each now with its own spec package: `sweet-tasks` (A),
`sweet-scheduler` (B), the config requirements in the master spec (C),
`sweet-lifecycle` (D) and the DI requirements in the master spec (E). Paths are
relative to `.kiro/specs/`; `requirements.md` alone means
`sweet-api-framework/requirements.md`.

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R6 A.1-1 | Delivery is at-least-once; "exactly-once" is idempotency | YES | `sweet-tasks/requirements.md:10` — two-tier durability; `:46` — intent ring "documented at-most-once" | |
| R6 A.1-2 | Do not hard-couple to Redis | YES | `sweet-tasks/requirements.md:21` — "Broker: trait over queue backends; V1 impls: MemoryBroker (ring), PostgresBroker" | Redis and NATS adapters deferred (DR-28) |
| R6 A.1-3 | Rate limits are per worker | YES | `sweet-tasks/requirements.md:139` — "the queue layer SHALL own fairness … `rate_limit` is per-worker" | |
| R6 A.1-4 | Retries, backoff and a dead set | YES | `sweet-tasks/requirements.md:44,83` — "move to the dead set"; "full jitter and a dead-set escape" | |
| R6 A.1-5 | Poison pills and time limits | YES | `sweet-tasks/requirements.md:27,105` — "Soft_Deadline: cooperative deadline token … no force-kill exists"; Requirement 6 | modified: cooperative deadlines only |
| R6 A.1-6 | Length-prefixed binary envelope | YES | `sweet-tasks/requirements.md:20` — "TaskHeader: fixed 40-byte wire header … [magic u16][version u16]" | |
| R6 A.1-7 | Separate worker process with a drain | YES | `sweet-tasks/tasks.md:103` — "Implement `sweet worker` (separate process, dedicated cores)" | task unchecked |
| R6 A.1-8 | No result backend in V1 | YES | `sweet-tasks/requirements.md:12` | deferred (DR-28) |
| R6 B.1-1 | Hashed timing wheel as the shared timer substrate | YES | `sweet-scheduler/requirements.md:10,18,41` | |
| R6 B.1-2 | Cron: wall clock, time zone and DST are documented | YES | `sweet-scheduler/requirements.md:10` — Vixie cron with civil-time handling; `.kiro/specs/README.md:49` — "monotonic waits & civil cron" | |
| R6 B.1-3 | Multi-instance coordination through leases | YES | `sweet-scheduler/requirements.md:12` — lease-based leader | |
| R6 B.1-4 | Misfire policy with a persistent job store | YES | `sweet-scheduler/requirements.md:10` — misfire enum | modified: a database job store is V2 (DR-28) |
| R6 C.1-1 | Environment above file; `dotenv_wins` escape hatch | YES | `requirements.md:275` (C-A1) | |
| R6 C.1-2 | Parse once, freeze, share read-only pages | YES | `requirements.md:278-279` | |
| R6 C.1-3 | Fail-fast validation at boot | YES | `requirements.md:277` (C-A3) — "before binding any socket" | |
| R6 C.1-4 | No in-place hot reload; drain and replace | YES | `requirements.md:279` (C-A5) | |
| R6 C.1-5 | Secret redaction is a config and logger contract | YES | `requirements.md:280` (C-A6) | |
| R6 D.1-1 | Three-level state machine with budgets | YES | `sweet-lifecycle/requirements.md:5` | |
| R6 D.1-2 | Topological boot waves; dependents-first shutdown | YES | `sweet-lifecycle/requirements.md:5,68` | |
| R6 D.1-3 | Three-budget drain extended to services | YES | `sweet-lifecycle/design.md:7` | |
| R6 D.1-4 | Liveness is not readiness | YES | `sweet-lifecycle/requirements.md:21` | |
| R6 D.1-5 | Restart and supervision budget | YES | `sweet-lifecycle/design.md:18` — "MAX_BOOTSTRAP_ATTEMPTS = 5" | |
| R6 E.1-1 | Compile-time DI has production precedents | YES | confirmation; direction encoded in Requirement 15 | no action |
| R6 E.1-2 | `@inject` and Ports & Adapters are one graph and one codegen | YES | `requirements.md:240-245` (Requirement 15) | the codegen spike is SP-1, not run |
| R6 E.1-3 | Three provider lifecycles under the arena law | YES | `requirements.md:242` — "Request-local values SHALL remain scoped" | |
| R6 E.1-4 | The handler signature is the injection contract | YES | `requirements.md:241` — "No runtime string resolution or ambient current request is permitted" | |
| R6 E.1-5 | Boot registry drained once serving starts | YES | `sweet/.specify/memory/constitution.md:84` — "boot registry drained" | |
| R6 C-A1…C-A6 | Six config amendments | YES | `requirements.md:275-280` — one "Amended: 06-runtime-services C-A…" line each | |
| R6 DI-A1 | Comptime resolution is the only request-path mechanism ("where possible" becomes "always") | YES | `requirements.md:241` | |
| R6 DI-A2…A5 | Remaining DI amendments (codegen, cycles, registry, lifetimes) | YES | `requirements.md:240-245`; `constitution.md:84` | `@inject` codegen waits on SP-1 |
| R6 A.4 | V1 task scope; Redis/NATS, priorities, result backend cut to V2 | YES | `sweet-tasks/design.md:12,275-279` | |
| R6 B.4 | V1 scheduler scope | YES | `sweet-scheduler/requirements.md:14,90,150,194-196` — "§B.4" citations | |
| R6 C.4 | V1 config scope | YES | `requirements.md:275-280` | |
| R6 D.4 | V1 lifecycle scope | YES | `sweet-lifecycle/requirements.md:7` — R8a §3.1 is the adopted skeleton | |
| R6 E.4 | V1 DI scope | YES | `requirements.md:240-245` | |
| R6 E1 | Timing wheel versus heap | NO | searched `benchmarks/`, `tests/`, `verification/`: no comparison; `tests/test_scheduler_wheel.mojo` exercises the wheel only | open |
| R6 E2 | Database queue throughput gate | NO | searched: no recorded measurement | open |
| R6 E3 | Comptime `@inject` spike | NO | a written baseline was selected instead (`implementation-roadmap.md:35`) | open (SP-1) |
| R6 E4 | Comptime cron materialization | NO | same | open (SP-2) |
| R6 E5 | Enqueue-to-commit durability window | NO | searched: no measurement | open |
| R6 E6 | `mprotect` freeze cost and semantics | NO | searched: no measurement | open |
| R6 E7 | Health-check cost | NO | searched: no measurement | open |
| R6 E8 | Reconcile with R8b once it lands | YES | `implementation-roadmap.md:53` — Temporal stays behind a later gate; `sweet-tasks/design.md:230` | |
| R6 §6 | Combined cross-service risk register | YES | each risk is owned by the package specs above | the experiments behind them are open |

TOTAL 44 | YES 37 | NO 7

---

## 07 — Flare foundation evaluation (R7)

Paths are relative to `.kiro/specs/`; `requirements.md` alone means
`sweet-api-framework/requirements.md`.

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R7 §1 | Option C: do not adopt Flare; design study; scheduled re-evaluation | YES | `sweet-api-framework/philosophy.md:100` — "Design-study reference (DR-02)"; `sweet/.specify/memory/constitution.md:154` | the "vendored-C path" half was superseded by N1 |
| R7 §1-1 | Flare is real; every audited headline claim checks out | YES | observation, recorded in report 07 §2.1 | no action |
| R7 §1-2 | The memory law is the decisive conflict | YES | `philosophy.md:100` — rejected column: "Heap-owned `String`/`List[UInt8]` in `Request`" | |
| R7 §1-3 | Supply-chain risk: one maintainer, own dependency closure | YES | DR-02; `philosophy.md:100` — reference, not dependency | |
| R7 §1-4 | Overlap waste is asymmetric | YES | same decision | |
| R7 §1-5 | Take the design-study list regardless | YES | annex rows below | |
| R7 F-A1…F-A6 | Six architecture-fit findings against the memory law | YES | `philosophy.md:100` — Flare row, rejected column | observations behind DR-02 |
| R7 §4.3-1 | Accept strategy: compare shared listener and `SO_REUSEPORT` | YES | `requirements.md:154` — compare both at V1.3; start with `SO_REUSEPORT` | modified: no default is fixed until the A/B |
| R7 §4.3-2 | Provided-ring lifecycle as the buffer-lifetime reference | YES | `sweet-memory/requirements.md:94` — "SHALL use Provided_Buffer_Rings when supported" | spec only |
| R7 §4.3-3 | Per-worker size-class pools as a transitional mitigation | YES | not needed: the Arena was adopted and pools sit beside it (`sweet-memory/requirements.md:15`) | |
| R7 §4.3-4 | Method and common-value interning in the static tier | YES | interning required in `sweet-websocket/requirements.md`, `sweet-auth/requirements.md`, `sweet-agent-experience/operation-manifest.md` | |
| R7 §4.3-5 | Benchmark harness methodology: calibrated peak, gates, provenance | YES | `implementation-roadmap.md:85,93` — `wrk2`, 3% gate | the harness itself is not built: `benchmarks/` holds five ad-hoc benchmarks |
| R7 §4.3-6 | Formal layering: model buffer lifetimes and H1 framing first | YES | `verification/tla/HttpFraming.tla`, `Headers.tla`, `Request.tla`, `Ring.tla` | |
| R7 §4.3-7 | Port the bare-CR/LF/NUL and obs-fold policy decisions | YES | `sweet-api-framework/execution-model.md:70`; `src/sweet/http/parser.mojo:213` | also implemented |
| R7 §4.3-8 | Security document and threat-model template | NO | `SECURITY.md` is the GitHub template; "threat model" appears only in `sweet-http3/design.md` | open |
| R7 §4.2 | Licence and attribution | YES | not applicable: Flare is not vendored (DR-02) | |
| R7 §4.4 | Re-evaluation trigger: four conditions, at least three of four | YES | `implementation-roadmap.md:53` — "Revisit Flare at H2/H3 planning" | short form: the four conditions are not enumerated |
| R7 §6 E-F1 | Clone-and-run bake-off | NO | not run; Flare was not adopted | moot under DR-02 |
| R7 §6 E-F2 | Flare allocation profile under realistic headers | NO | not run | moot |
| R7 §6 E-F3 | SQPOLL and DEFER_TASKRUN defaults in Flare | NO | not run | moot |
| R7 §6 E-F4 | HttpArena league verification | NO | not run | moot |
| R7 §6 E-F5 | Upstream memory-law probe | NO | not run | open (post-V1) |
| R7 §6 E-F6 | llhttp versus Flare-H1 parser parity | NO | no llhttp in the tree | superseded by N1 |
| R7 §6 OQ | Accept-strategy default | YES | `requirements.md:154` — A/B before freezing the default | |

TOTAL 24 | YES 17 | NO 7

---

## 08a — Platformatic runtime, data layer and capability model (R8a)

Paths are relative to `.kiro/specs/`; `requirements.md` alone means
`sweet-api-framework/requirements.md`; `constitution.md` is
`sweet/.specify/memory/constitution.md`.

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R8a T1 | Versioned, request-correlated message envelope | YES | `sweet-tasks/requirements.md:20` — "TaskHeader: fixed 40-byte wire header" | |
| R8a T2 | Supervision as a small state machine with restart budgets | YES | `sweet-lifecycle/requirements.md:5`; `design.md:18` | |
| R8a T3 | Typed registry with fail-fast accessors | YES | `constitution.md:84` — no ambient per-request state; frozen context and explicit parameters | |
| R8a T4 | One narrow capability interface | YES | `sweet-plugins/requirements.md:4` — "capability-isolated plugin composition"; DR-13 | |
| R8a T5 | Dependency-ordered startup, dependents-aware shutdown | YES | `sweet-lifecycle/requirements.md:5,68` | |
| R8a T6 | Health as budgeted signals | YES | `sweet-lifecycle/requirements.md:21` | |
| R8a T7 | Introspection to entity table, no ORM magic | YES | DR-16: `mojo-orm/requirements.md:158,459,498,1138` | "no contradictions found" with R3 |
| R8a T8 | Generated APIs derive mechanically from the schema | YES | `requirements.md:121,260` — `AppPlan.freeze()`; one metadata source (DR-03) | CRUD generation itself is not adopted |
| R8a T9 | Per-worker metric registries aggregated centrally | YES | `sweet-observability/requirements.md:5`; `constitution.md:81` — CardinalityGuard | |
| R8a T10 | Portable telemetry configuration surface | YES | `sweet-observability/requirements.md:7` — the package that superseded Requirement 24 | |
| R8a A1 | Per-request context object churn | YES | `constitution.md:62,84` — principles II and VI | avoided |
| R8a A2 | Per-row object rebuilding | YES | `mojo-orm/requirements.md:89` — two-tier hydration, copy-on-retain | |
| R8a A3 | Structured clone as the cross-thread transport | YES | INV-M3 in `sweet-memory/requirements.md` | |
| R8a A4 | Timer and listener allocation on the messaging path | YES | `sweet-resilience/requirements.md:4` — "zero-allocation retry, backoff, jitter, budget" | |
| R8a A5 | Ambient per-request state | YES | `constitution.md:84` — "ambient per-request" banned | |
| R8a §3.1 | New lifecycle spec | YES | `.kiro/specs/sweet-lifecycle/` (DR-12) | spec only |
| R8a §3.2 | Middleware versus plugins | YES | `requirements.md:105,107,223` (DR-13) | spec only |
| R8a §3.3 | DI adjustments | YES | `requirements.md:240-245` (DR-14) | spec only |
| R8a §3.4 | Gateway go/no-go | YES | `requirements.md:260` (DR-03) | |
| R8a §3.5 | ORM notes: upsert, operator enum, keyset pagination, pool knobs | YES | `mojo-orm/requirements.md:1138,459,498,158` (DR-16) | spec only |
| R8a §3.6 | Observability configuration notes | YES | `.kiro/specs/sweet-observability/` (DR-09); `constitution.md:156-157` | |
| R8a §3.7 | Capability contract extract | YES | `sweet-plugins/requirements.md:4`; `requirements.md:223` — plugin behaviour describable by its registered middleware | spec only |

TOTAL 22 | YES 22 | NO 0

---


## 08b — Platformatic performance engineering (R8b)

Paths are relative to `.kiro/specs/`; `philosophy.md` is
`sweet-api-framework/philosophy.md`; `constitution.md` is
`sweet/.specify/memory/constitution.md`; "enhancement" is
`http-client-and-logger-enhancement`.

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R8b F-L1 | Pipelining is a bounded in-flight discipline, not a flag | YES | `sweet-http-client/requirements.md:161`; `mojo-orm/requirements.md:933` | HTTP/1.1 is opt-in and default-off (DR-05) |
| R8b F-L2 | Write coalescing as a scheduled flush with a self-metric | YES | `philosophy.md:101` — "Tick-coalesced write flushing with self-measuring `writes/flushes` ratio" | |
| R8b F-L3 | In-flight-aware linger batching | YES | `sweet-tasks/requirements.md:59` — "the Commit_Batcher SHALL commit batches" | |
| R8b F-L4 | Variance-first measurement | YES | `constitution.md:77` — principle IV | |
| R8b F-L5 | Sub-linear memory growth shown by a two-point test | YES | `constitution.md:78` — two-point proof | spec only |
| R8b F-L6 | Subscriber-gated observability | YES | `sweet-observability/design.md:9` | |
| R8b F-L7 | Worker sizing measured on a busy host; admission control | YES | `sweet-server/requirements.md:89` — "Requirement 5: Connection Admission, Capacity, and Backpressure" | |
| R8b F-L8 | Defensive protocol checks in fast clients | YES | `philosophy.md:101` — "Defensive opaque/correlation-ID checks" | |
| R8b A8b-1…3 | Client coalescing and bounded in-flight pipelining machinery | YES | `enhancement/requirements.md:64,63,50`; `enhancement/tasks.md:87` | spec only |
| R8b A8b-4…7 | PostgreSQL wire pipelining; durable broker patterns | YES | `mojo-orm/requirements.md:933` (gate G-PG-PIPE); `sweet-tasks/requirements.md:14` — "A8b-5/6/7" | spec only |
| R8b A8b-8 | Measurement harness specification | YES | `enhancement/requirements.md:260`; `implementation-roadmap.md:85,93` | spec only; no harness in `benchmarks/` |
| R8b A8b-9 | Development-mode profile surface | YES | `sweet-observability/design.md:347` | spec only |
| R8b §3.5 | Reactor and runtime notes (confirming alignments) | YES | confirmation; no new spec required | |
| R8b §4 P1…P9 | Nine owner principles validated | YES | `constitution.md:74-91` — principles III to VIII | principle 2 scoped down by DR-05; principle 4 strengthened by N1 |
| R8b E8b-1 | Write-coalescing A/B | NO | searched `benchmarks/`, `verification/`: no record | open |
| R8b E8b-2 | PostgreSQL pipelining prototype | NO | searched: no record | open (feeds G-PG-PIPE) |
| R8b E8b-3 | Hardware CRC32C in Mojo | NO | searched `src/`, `benchmarks/`: no record | open |
| R8b E8b-4 | Journal growth-ratio drill | NO | searched: no record | open |
| R8b E8b-5 | Least-outstanding pool dispatch versus round robin | NO | searched: no record | open |
| R8b E8b-6 | Variance gate enforced in CI | NO | `benchmarks/` has no gate; `.github/workflows/benchmarks.yml` holds no 3% check | open |
| R8b E8b-7 | pprof output spike | NO | searched: no record | open |

TOTAL 21 | YES 14 | NO 7

**What R6, R7, R8a and R8b show together.** The design content of all four
reports is encoded — 27 runtime findings, the Flare verdict and its annex, the
ten Platformatic decisions, the nine principles. None of their 20 experiments has
been run, and the benchmark harness that DR-23 depends on does not exist.

---


## 09 — Spec Kit constitution and templates (R9)

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R9 §3 principles | The twelve v2.0.0 principles encoded | YES | `sweet/.specify/memory/constitution.md:47-103` — headings I … XII | all present in v3.2.0; VII and VIII redefined by N1 (v3.0.0); XIII and XIV added later |
| R9 §3 sections | Technology & Dependency Standards; Artifact Governance; Ratification Status; Amendment History | YES | `constitution.md:130,137,147,167` | |
| R9 §3 history | Sync Impact Report and amendment history preserved | YES | `constitution.md:3-35` — version changes 1.0.0 → 3.2.0 | |
| R9 §4 spec | Mandatory ownership, allocation/zero-copy, interaction, performance and evidence sections; NFR-001…005 | YES | `sweet/.specify/templates/overrides/spec-template.md:131-135,137,155,161,178` | |
| R9 §4 plan | Constitution Check gate; ownership plan; zero-copy strategy; interactions; measurement method | YES | `sweet/.specify/templates/overrides/plan-template.md:52,103,122,134,148` | |
| R9 §4 tasks | Foundational wiring; fault-injection, observability and ownership-verification tasks; regression gates | YES | `sweet/.specify/templates/overrides/tasks-template.md:83,105,119,196,198` | later relaxed: "Tests are OPTIONAL" (`:12`, 2026-12-13) |
| R9 §4 checklist | Six sweet categories added to the core checklist | YES | `sweet/.specify/templates/checklist-template.md:41,47,52,57,69` | |
| R9 §5.1 | Checklist override gap stays a monitoring item | YES | `checklist-template.md:41-69` still carries the categories | standing watch |
| R9 §5.2–5.4 | Compatibility notes (requirement-level framing; concrete constitution; AGENTS markers) | YES | `overrides/spec-template.md:137` — "*(mandatory for runtime-touching features)*" | nothing pending |
| R9 §6.1 | Ratify the pin migration | YES | `constitution.md:19,153` — "RATIFIED by the owner 2026-11-28 (DR-01…)" | DR-24 applied |
| R9 §6.2 | Ratify the Flare verdict | YES | `constitution.md:20,154` — "RATIFIED by the owner 2026-11-28 (DR-02)" | |
| R9 §6.3 | Formal `.kiro` merges for sweet-memory and sweet-observability | YES | `constitution.md:156-157` — "RATIFIED as spec … (formal merge 2026-11-28)" | |
| R9 §6.4 | Re-verify the checklist after a spec-kit upgrade | NO | `checklist-template.md` was edited 2026-12-13; no re-verification record | open (monitoring) |
| R9 §6.5 | Decide a `specify` CLI version policy | NO | `sweet/.specify/init-options.json`; no policy recorded | open (informational) |
| R9 §7.1 | `/speckit.constitution` no-op verification pass | NO | searched the repo: no record of the pass | open |
| R9 §7.2 | Toolchain spike before any `/speckit.specify` | YES | `docs/research/10`; commit `52d90e8` | |
| R9 §7.3 | First supervised Spec Kit cycle on a bounded feature | NO | searched the repo: no `spec.md` or `plan.md` artifact exists | open |
| R9 §7.4 | Heavy systems features through the same pipeline | NO | same search: no Spec Kit artifact exists | open |
| R9 §7.5 | Flip the two PENDING labels after ratification | YES | `constitution.md:19-20` — "RESOLVED (PIN-MIGRATION) … RATIFIED" | |

TOTAL 19 | YES 14 | NO 5

---

## 10 — Toolchain migration notes (R10)

R10 records the 0.26-nightly → 1.2.0 migration. Its decisions were applied in
commit `52d90e8`; several then became moot when N1 removed the FFI layer.

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R10 D1 | One-byte `Layout[UInt8]` allocation for opaque FFI handles | YES | `src/sweet/ffi/` is empty; `tests/test_ffi_*` removed | applied in `52d90e8`; code since removed by N1 |
| R10 D2 | Typed `raises Error` across the framework; `main()` converts | YES | 75 `raises Error` sites under `src/`; `examples/week2-tcp-server/main.mojo:18-24` — `raise String(e)` | |
| R10 D3 | Local conversion of builtin parse and `DictKeyError` raises | YES | commit `52d90e8` (R10 §7 file list); the original sites were rewritten later | applied at migration |
| R10 D4 | Per-call `get_function` instead of cached FFI pointers | YES | `src/sweet/ffi/` is empty | applied; since removed by N1 |
| R10 D5 | Null checks through the raw address | YES | `src/sweet/ffi/` is empty (yyjson wrapper removed) | applied; since removed by N1 |
| R10 D6 | Closure rewrite: handler no longer stored in a field | YES | `src/sweet/server/tcp.mojo:20,34,41,45` — `var handler: ConnectionHandler`, stored again | applied; the limitation is gone after the native rewrite |
| R10 D7 | Concrete origins in function-type fields (compiler-crash workaround) | YES | `src/sweet/server/tcp.mojo:7-9` — `Pointer[UInt8, MutUntrackedOrigin]` | applied; re-try on 1.3 not recorded (see §8.1) |
| R10 D8 | Test-harness repairs (local asserts, corrected field, `.get()`) | YES | `tests/test_http_client_foundation.mojo:63-65` — `assert_equal(…)` | |
| R10 D9 | `unwrap`/`unwrap_err` consume via `take()` | YES | `src/sweet/core/result.mojo:38-46` — `deinit self … .take()` | |
| R10 §4 a | Preserve the one-byte opaque allocations | YES | `src/sweet/ffi/` is empty | moot: code removed by N1; still named in `.coderabbit.yaml` and `.greptile/config.json` |
| R10 §4 b | Preserve the week2 C-ABI closure flaw | YES | `src/sweet/server/tcp.mojo:1` — "Linux TCP bootstrap" (no libuv) | moot: libuv callbacks removed by N1; review configs still name it |
| R10 §4 c | Preserve the twelve logger defects | YES | `src/sweet/logging/serializer.mojo:24-25` — both branches `return self.replacement_prefix` | preserved as mandated; the defects remain open (see R5) |
| R10 §4 d | Preserve the pool `>`/`>=` test discrepancy | YES | `src/sweet/client/pool.mojo:107` — `> idle_timeout_ms` (changed in `b766df3`); `tests/test_http_client_foundation.mojo:64` | discrepancy is gone: the implementation now matches the test; review configs still name it |
| R10 §6 | Build and test table (14 entry points, 3 known failures) | YES | `tests/` — FFI tests removed; `tests/test_live_*.mojo` added in `1109985` | superseded by the N1 cutover and the 1.3 work |
| R10 §8.1 | Re-try `_`-unbound origins in function-type fields | NO | `src/sweet/server/tcp.mojo:7-9` still uses the concrete origin; `src/sweet/server/http.mojo:112` uses `_` only as a parameter | open: the 1.3 bump happened without a recorded re-try |
| R10 §8.2 | Re-try closure → named function-type conversions | YES | `src/sweet/server/tcp.mojo:20,41,45` — handler stored in a field | resolved by the native rewrite |
| R10 §8.3 | Return to typed cached pointers if vendor libs link at build time | YES | `src/sweet/platform/linux.mojo:15-74` — `external_call` to libc only | superseded by N1: the vendor libraries are gone |
| R10 §8.4 | Never allocate `Layout[NoneType]` for an opaque handle | YES | `src/sweet/memory/shared.mojo:8` — `alloc(Layout[T](count=1))`; 0 `Layout[NoneType]` uses | standing guidance, still valid |

TOTAL 18 | YES 17 | NO 1

---

## 11 — Synthesis: decision register DR-01…DR-29

The constitution records the outcome: "The owner approved the 2026-11-28 synthesis
including DR-04 through DR-23", and "On 2026-12-12 the owner superseded its foreign
dependency choices" (`sweet/.specify/memory/constitution.md:149`).
`.kiro/specs/sweet-api-framework/native-migration.md:8` names the affected decisions:
DR-04, 06, 15, 17, 27 and 28.

Paths in this table are relative to `.kiro/specs/`; `requirements.md` alone means
`sweet-api-framework/requirements.md`.

| ID | Decision | Acted on | Evidence | Note |
|---|---|---|---|---|
| DR-01 | Stable channel, pinned toolchain, `pixi.toml` as the source of truth | YES | `sweet-tasks/requirements.md:253` — "ratified pin (constitution Principle I; DR-01)"; `constitution.md:153` | encoded; the pin itself moved to `>=1.3.0,<1.4.0` in `1109985` and the decision text was not updated |
| DR-02 | Flare: do not adopt; design study; re-evaluation trigger | YES | `sweet-api-framework/philosophy.md:100` — "Design-study reference (DR-02)"; `constitution.md:154` | |
| DR-03 | No V1 gateway; OpenAPI and JSON Schema from one metadata source | YES | `requirements.md:260` — "Amended: 08a §3.4 / DR-03"; `.kiro/specs/README.md:66` | |
| DR-04 | V1 transport on vendored C behind `trait HttpParser`; native parser in V2 behind G-PARSE | NO | `native-migration.md:8` — N1 "superseded … the dependency choices in DR-04"; `constitution.md:149` | superseded by N1: the native Mojo parser is the baseline (`.kiro/specs/README.md:74`); `G-PARSE` survives only as a name (`sweet-websocket/requirements.md:108`) |
| DR-05 | HTTP/1.1 pipelining opt-in, default-off | YES | `http-client-and-logger-enhancement/requirements.md:58-59` — "Amended: 04-http-transport A2 / DR-05"; `sweet-http-client/requirements.md:14` | spec only |
| DR-06 | h2 through nghttp2; h3 in V3 behind G-QUIC; server push is a no-op | YES | `http-client-and-logger-enhancement/requirements.md:75-76` — "Amended: 04-http-transport A3 / DR-06"; `implementation-roadmap.md:53` — "gated on `G-QUIC`" | modified by N1: H2 is pure-Mojo (`sweet-http2/`); nghttp2 dropped (`native-migration.md:166`) |
| DR-07 | Memory law as the `sweet-memory` spec (INV-M1…M8; LSA a non-goal) | YES | `sweet-memory/requirements.md:9` — "decision DR-07 … INV-M1..M8"; `requirements.md:167` | spec only |
| DR-08 | Config amendments C-A1…C-A6 | YES | `requirements.md:275-280` — one "Amended: 06-runtime-services C-A… / DR-08" line each | sub-rows follow |
| DR-08 C-A1 | Layer order, `dotenv_wins` escape hatch with a loud warning | YES | `requirements.md:275` — "merged exactly once at boot" | verified re-statement of the owner's cascade |
| DR-08 C-A2 | AOT config struct | YES | `requirements.md:276` | |
| DR-08 C-A3 | Fail fast before binding a socket | YES | `requirements.md:277` — "before binding any socket" | |
| DR-08 C-A4…C-A6 | Freeze, no hot-reload, `@secret` redaction | YES | `requirements.md:278-280`; `sweet-lifecycle/design.md:271` — "C-A5 no-hot-reload" | |
| DR-09 | `sweet-observability` spec (M1–M10, T1–T9); Req 24 becomes a pointer | YES | `sweet-observability/requirements.md:9` — "decision DR-09"; headings for M1…M10 and T1…T9 each present; `requirements.md:390` | the pointer edit landed; `sweet-observability/design.md:555` still says "deferred to MERGE-B" (stale note) |
| DR-10 | `sweet-tasks`: two-tier durability, at-most-once caveat, `Broker` trait, no result backend | YES | `sweet-tasks/requirements.md:10,12,14`; `sweet-tasks/design.md:12,145` | spec only |
| DR-11 | `sweet-scheduler`: per-core timing wheel, comptime cron, misfire enum, `max_instances=1` | YES | `sweet-scheduler/requirements.md:10,14,37`; `sweet-scheduler/tasks.md:62`; `requirements.md:190` | spec only |
| DR-12 | `sweet-lifecycle` as the fifth package; Req 23 becomes a pointer | YES | `sweet-lifecycle/requirements.md:7` — "fifth new package (R10 §3.0 N5 / DR-12)"; `requirements.md:378` | spec only |
| DR-13 | Middleware and plugins split | YES | `requirements.md:105,107,223` — "Amended: 08a §3.2 MP-1 / DR-13" | spec only |
| DR-14 | DI rework: comptime-only on the request path; cycles are build errors | YES | `requirements.md:240-247` — "Report cycles at build time"; "Freeze bindings before serving" | the `@inject` codegen itself waits on SP-1 (written baseline) |
| DR-15 | ORM amendments A1…A14 | YES | `.kiro/specs/mojo-orm/requirements.md` and `design.md` cite "03-orm-deep-dive A… / DR-15" for every amendment (lines below) | 13 of 14 applied; A7 is tagged but not applied; A5 modified by N1 (pure-Mojo PostgreSQL wire) |
| DR-15 A1 | Hydration ownership model | YES | `mojo-orm/requirements.md:89` — "two-tier hydration: copy-on-retain" | spec only |
| DR-15 A2 | Identity map with value semantics | YES | `mojo-orm/requirements.md:132` — "identity map with value semantics" | spec only |
| DR-15 A3 | Statement cache split | YES | `mojo-orm/requirements.md:178` — "statement cache split" | spec only |
| DR-15 A4 | Multi-tenancy defense in depth (RLS) | YES | `mojo-orm/requirements.md:213` — "defense-in-depth multi-tenancy" | spec only |
| DR-15 A5 | Transports replace DBAPI drivers | YES | `mojo-orm/requirements.md:639-646` | superseded in mechanism by N1 |
| DR-15 A6 | Two-phase commit operability | YES | `mojo-orm/requirements.md:195` — "2PC operability on stock PostgreSQL" | spec only |
| DR-15 A7 | Mojo 1.2 vocabulary pass | NO | tagged at `mojo-orm/requirements.md:12,1177`; the spec still carries 81 `fn (` and 14 `UnsafePointer` spellings | partial: declared, not applied |
| DR-15 A8 | Checkout fast path and pool fairness | YES | `mojo-orm/requirements.md:147,866,994` | spec only |
| DR-15 A9 | N+1 resolution | YES | `mojo-orm/requirements.md:901-909` | spec only |
| DR-15 A10 | Pool sizing | YES | `mojo-orm/requirements.md:150,862,991` | spec only |
| DR-15 A11 | Timeouts and cancellation | YES | `mojo-orm/requirements.md:924-935` — "server-side timeout composition" | spec only |
| DR-15 A12 | New requirements (61–65) | YES | `mojo-orm/requirements.md:1066-1129` — Requirements 61…65 | spec only |
| DR-15 A13 | Traceability regeneration | YES | `mojo-orm/tasks.md:667` — "Traceability Regeneration Directive" | |
| DR-15 A14 | Dialect pluggability wording | YES | `mojo-orm/requirements.md:508,791` | spec only |
| DR-16 | ORM additions A15 upsert, A16 operator enum, A17 keyset pagination, A18 pool knobs | YES | `mojo-orm/requirements.md:1138` (A15), `:459` (A16), `:498` (A17), `:158` (A18) — "… / DR-16" | spec only |
| DR-17 | HTTP client amendments A1…A9 and A8b-1…3 | YES | `http-client-and-logger-enhancement/requirements.md` — A1 `:42`, A2 `:58`, A3 `:75`, A4 `:98`, A5 `:115`, A6 `:129`, A7 `:146`, A8 `:160`, A9 `:258`, A8b-1 `:64`, A8b-2 `:63`, A8b-3 `:50`; carried into `sweet-http-client/requirements.md:14` | spec only |
| DR-18 | Logger amendments, Req 27, Req 28, INV-L1…L6, Component 11 | YES | `http-client-and-logger-enhancement/requirements.md:179,194,222` — "Amended: 05-observability L-1 … L-3 / DR-18" | sub-rows follow |
| DR-18 L-1…L-6 | Six logging amendments | YES | `http-client-and-logger-enhancement/requirements.md` — L-1 `:179`, L-2 `:194`, L-3 `:222`, L-4 `:244`, L-5 `:386`, L-6 `:398` | spec only |
| DR-18 Req 27 | Sink transport | YES | 9 hits in 7 files | spec only |
| DR-18 Req 28 | Logger self-observability | YES | 6 hits in 5 files | spec only |
| DR-18 INV-L1…L6 | Logger invariants | YES | 25 hits in 10 files | spec only |
| DR-19 | Logger fix order: D4/D5 first; none inside the migration window | YES | `http-client-and-logger-enhancement/tasks.md:3,736` — "Logger Defect-Fix Phase … / DR-19" | policy encoded; no fix has landed |
| DR-19 wave 1 | Fix D4 (file-sink rewrite) and D5 (UDP fd leak) | NO | `http-client-and-logger-enhancement/tasks.md:739-740` — both `[ ]` | open |
| DR-19 wave 2 | Fix D1–D3 and D9–D12 | NO | `http-client-and-logger-enhancement/tasks.md:742-748` — all `[ ]`; `src/sweet/logging/serializer.mojo:24-25` still returns the replacement prefix | open |
| DR-20 | Spike gate SP-1…SP-3 before the spec freezes; keep a zero-metaprogramming fallback | YES | `sweet-tasks/tasks.md:17` — "SP-3 passes — or its documented fallback is selected in writing"; `implementation-roadmap.md:35` | gate encoded |
| DR-20 SP-1 | `@inject` codegen feasibility | NO | `implementation-roadmap.md:35` — "written baseline choices … satisfy the design selection for SP-1, SP-2" | open: fallback selected in writing; spike not run |
| DR-20 SP-2 | Comptime cron bitset | NO | same evidence | open: spike not run |
| DR-20 SP-3 | Task-table registry | NO | `sweet-tasks/tasks.md:9,30` — "Deferred optimization SP-3" `[ ]` | open: spike not run |
| DR-21 | Validator cross-links | YES | `sweet-validator/requirements.md:549,567,585` — "Amended: 08a T8 … / DR-21" | spec only |
| DR-22 | Dev-mode profile surface; allocation counter as a CI gate; subscriber-gated tracing | YES | `sweet-observability/design.md:347,349,350` — "merged per DR-22" | spec only |
| DR-23 | Benchmark methodology as normative gates | YES | `implementation-roadmap.md:85,93` — `wrk2`, "3%"; `sweet-http-client/design.md:258,334`; `mojo-orm/requirements.md:1144` | partial wording: the "no cross-machine ratios" rule is not found verbatim |
| DR-24 | Constitution: flip the two PENDING labels to ratified | YES | `constitution.md:19-20,153-154` — "RATIFIED by the owner 2026-11-28" | |
| DR-25 | Report 10 recorded, then authored | YES | `docs/research/10-toolchain-migration-notes.md` exists | done |
| DR-26 | Deferred: Flare re-evaluation at the V2 H2/H3 gate | YES | `implementation-roadmap.md:53` — "Revisit Flare at H2/H3 planning"; `constitution.md:154` | trigger recorded in short form; the four conditions from report 07 §4.4 are not enumerated |
| DR-27 | Deferred: native SIMD parser only after G-PARSE, llhttp kept as fallback | NO | `native-migration.md:8` — N1 superseded "the dependency choices in … DR-27"; `constitution.md:149` | superseded by N1: the native parser is the baseline and there is no llhttp fallback |
| DR-28 | Deferred V2/V3 items with triggers | YES | `implementation-roadmap.md:53` — "New dialects, alternate brokers, distributed job stores, OTLP, native async, SIMD, NUMA placement, eBPF steering, and compiler passes each need th[eir gate]"; `sweet-tasks/design.md:275` | recorded; the nghttp2 sub-item is void under N1 |
| DR-29 | Deferred: SQPOLL opt-in; DEFER_TASKRUN default; accept-strategy A/B by V1.3 | YES | `request-lifecycle-perf.md:31,43` — "frozen by V1.3 A/B, DR-29", `DEFER_TASKRUN`; `requirements.md:154,163` | partial, see the SQPOLL row |
| DR-29 SQPOLL | io_uring SQPOLL default-off, opt-in config | NO | searched live specs for `SQPOLL` / `sq_poll`: 0 hits outside `history/` | open: present only in `.kiro/specs/sweet-api-framework/history/` |
| §8 T-1 | Accept strategy: SO_REUSEPORT versus EPOLLEXCLUSIVE | YES | `requirements.md:154` — "Compare SO_REUSEPORT and shared-listener EPOLLEXCLUSIVE at V1.3" | resolved as a measured A/B obligation |
| §8 T-2 | Task-intent payload placement | YES | `sweet-tasks/design.md:119,140` — "The intent struct is an owned copy by construction" | |
| §4 | Config layer order is a verified re-statement | YES | `requirements.md:275` — "(verified re-statement" | |

TOTAL 60 | YES 51 | NO 9 — of the 29 decisions: 27 YES, 2 superseded by N1 (DR-04, DR-27).

**Read the nine NO rows as the real open list of the register:** two decisions
that N1 replaced and seven sub-items that are unapplied, gated, deferred or
dropped (the ORM vocabulary pass, the logger defect fixes, three spikes, SQPOLL).


## 12 — Greptile customisation (R12)

Most of R12 is product research (tiers, CLI surface, plans). Only its "ready-to-apply
setup" and the findings behind it are auditable in the tree.

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R12 F.1 | Confirm the plan identity (Open Source Program or Starter) | NO | no record in the repository | open (owner action) |
| R12 F.2 | Set `"effort": "auto"` in `.greptile/config.json` | YES | `.greptile/config.json:4` — `"effort": "auto"` | |
| R12 F.3 | Re-review the skipped 145-file PR at a higher tier | NO | no record | open (owner action) |
| R12 F.4 | Add `.greptile/rules.md` for prose standards | YES | `.greptile/rules.md` exists (spec format, evidence, ID consistency, research labels) | |
| R12 F.5 | Extend `files.json`: report 09, `docs/supported-environments.md`, memory and scheduler specs | NO | `.greptile/files.json:12` has the environments guide and three package specs; `docs/research/09-…` is not listed | partial |
| R12 F.6 | Do not ignore `*.md` | YES | `.greptile/config.json` has no `ignorePatterns` | |
| R12 F.7 | Dashboard homework: memory rules, cross-repo context, auto-approve, knowledge base | NO | not recorded in the repository | open (owner action) |
| R12 F.8 | Train the memory on spec reviews | NO | not recorded | open |
| R12 F.10 | Install the Greptile agent skills | NO | `skills-lock.json`: 0 mentions; `.agents/skills/` has no Greptile skill | open (optional) |
| R12 K10 | Apply to the Open Source Program | NO | no record | open; same as F.1 |
| R12 K12 | Learning and suggested rules | NO | no record | open; same as F.8 |
| R12 K13 | Auto-approve at the Low risk ceiling | NO | no record | open; same as F.7 |
| R12 K14 | Cross-repo context clusters | NO | no record | open; same as F.7 |
| R12 K15 | Knowledge base generation | NO | no record | open; same as F.7 |
| R12 OQ1 | Does the Open Source Program include CLI reviews? | NO | unresolved in the repository | open |
| R12 OQ2 | Is the organisation enrolled at all? | NO | unresolved | open |
| R12 OQ3 | What cap skipped the 145-file PR? | NO | unresolved | open |
| R12 OQ4 | Does knowledge base generation cover this repository? | NO | unresolved | open |
| R12 OQ5 | Does the 50-star criterion still apply? | NO | unresolved | open |
| R12 OQ6 | What happens when credits run out mid-review? | NO | unresolved | open |

TOTAL 20 | YES 3 | NO 17

**The live Greptile configuration contradicts current decisions.** R12 read the
configuration on 2026-11-29. Since then N1 replaced the vendored-C foundation and the
toolchain moved to 1.3; the configuration was not updated:

| Where | What it still says | Why it is stale |
|---|---|---|
| `.greptile/config.json:8` | "Ratified decisions you must treat as ground truth: vendored-C foundation" | N1 (`native-migration.md`, 2026-12-12) requires a pure-Mojo runtime |
| `.greptile/config.json:8` | do not flag "llhttp 1-byte opaque allocation segfault … missing yyjson vendor build, and week2 C-ABI callback flaw" | that code was deleted in `b766df3` (2026-12-13); the pool `>=`/`>` disagreement was changed in the same commit |
| `.greptile/config.json:8` | "verified stable toolchain is Mojo 1.2.0" | `pixi.toml:13` pins `>=1.3.0,<1.4.0` |
| `.greptile/rules.md:3`, `:24` | "a Mojo 1.2.0 codebase"; `pixi.toml` pins `mojo >=1.2.0,<1.3.0` | same |
| `.greptile/rules.md:21` | "Foundation: vendored C via FFI" | superseded by N1 |
| `.greptile/rules.md:23` | four "intentionally preserved defects" owned by the DR-19 fix phase | three of the four no longer exist in code |
| `.greptile/files.json:5` | "Project constitution v2.1.0 — 13 binding principles" | the constitution is v3.2.0 with 14 principles |

---


## 13 — CodeRabbit CLI and document review (R13)

| ID | Finding | Acted on | Evidence | Note |
|---|---|---|---|---|
| R13 ES-1 | Use CodeRabbit for Markdown prose review | YES | `.coderabbit.yaml:13` — path instruction for `"**/*.md"` | |
| R13 ES-2 | Connect the actual repository to the organisation | NO | no record in the repository | open (owner action) |
| R13 ES-3 | Check `coderabbit usage` before repeated agent loops | NO | `docs/research/okf-swarm/LOOP.md` records token cost but no CodeRabbit allowance check | open |
| R13 ES-4 | Use valid names: `chat`, `chill`/`quiet`/`assertive` | YES | `.coderabbit.yaml:7` — `profile: chill`; `chat: auto_reply: true` | |
| R13 ES-6 | Choose on-demand credits and set a spending cap | NO | no record | open (owner action) |
| R13 §6 | One V2 `.coderabbit.yaml`: local learnings, Markdown lint, focused instructions, warning-level checks | YES | `.coderabbit.yaml` — no `version` key; `:66` — `scope: local`; `:48` — `mode: warning`; `:57` — `markdownlint` enabled | |
| R13 rec-1 | Three path instructions (Markdown, specs, research) | YES | `.coderabbit.yaml` — present nearly verbatim | |
| R13 rec-2 | Pre-merge check "Documentation evidence and consistency" | YES | `.coderabbit.yaml` — present verbatim | |
| R13 rec-3 | CLI recipes with `--context .kiro/specs --context docs/research` | YES | both directories exist after the `docs/` cleanup | |
| R13 added | The file's added ground-truth clause names defects that no longer exist | NO | `.coderabbit.yaml:34` — "preserved pre-existing defects (llhttp 1-byte opaque alloc, …)" | stale since N1; same defect list as the Greptile configuration |

TOTAL 10 | YES 6 | NO 4

---


## okf-swarm — reports 01–09, synthesis, drafts, loop, skill

**The answer for this set is uniform: nothing has been promoted.** Three facts fix
it:

- The swarm wrote no spec (`docs/research/okf-swarm/SYNTHESIS.md:20` — "No existing
  Sweet spec was edited by the swarm").
- Since the swarm's commit `a2a8170` (2026-12-16) the only changes under `.kiro/`,
  `sweet/.specify/`, `.coderabbit.yaml`, `.greptile/`, `IMPLEMENTATION-ORDER.md` and
  `TODO.md` are an 11-line reading-order edit in `.kiro/specs/README.md` and the
  scheduling additions in `IMPLEMENTATION-ORDER.md`. Every gap the swarm reported is
  therefore still open. (Commit `a2a8170` itself also changed the `sweet-auth`
  watermark-bucket eviction rule, in five lines; it cites no swarm finding, and the
  15 other rows of report 04 are still NO.)
- No swarm identifier and no `OKF` text appears in any live spec.

So each row below is classified by what the finding *is*: a proposal (NO — open), a
confirmation that the design already behaves that way (YES), or a rejection the specs
already honour (YES). Paths are relative to `docs/research/okf-swarm/`.

### Synthesis — the 14 ranked P0 amendments (`SYNTHESIS.md:62-113`)

| # | Amendment (source) | Acted on | Evidence | Note |
|---|---|---|---|---|
| P0-1 | Criteria digest + requirement-to-test trace, `V-SPEC-01…03` (01 P2) | NO | searched live specs for `V-SPEC`, `criteria digest`, `criteria wording`: 0 hits | open |
| P0-2 | Requirement 21 contract-gated, not coverage-gated (01 P3) | NO | searched `21.8`, `distinguishing test`: 0 hits | open; blocked on owner decision 1 |
| P0-3 | Zero-copy boundary contract: per-mechanism rules, outstanding-byte caps (02 T01/T02) | NO | searched `boundary matrix`, `outstanding … cap`: 0 hits | open |
| P0-4 | Tier-1 io_uring mediation gate: `io_uring_disabled`, seccomp facts (02 T05) | NO | searched `seccomp`, `io_uring_disabled`: 0 hits | open |
| P0-5 | Prove the THP/dTLB claim with `smaps` sampling or restate as 4 KiB (03 P5) | NO | the only `/proc/pid/smaps` mentions are benchmark commands (`sweet-websocket/design.md:658`, `sweet-sse/design.md:471`) | open; blocks the `sweet-memory/design.md` freeze |
| P0-6 | Zero-is-invalid invariant `INV-M9` + zero-state fuzz `P-M13` (03 P1) | NO | searched `INV-M9`, `P-M13`: 0 hits | open |
| P0-7 | Cancellation completeness `P-S11` + `*_oldest_age_ms` on every bounded queue (03 P7/P8) | NO | searched `P-S11`, `oldest_age`: 0 hits | open |
| P0-8 | Background execution identity `AUTH-21`, re-authorized at fire time (04 P-03) | NO | searched `AUTH-21`: 0 hits | open |
| P0-9 | Cache authorization binding `AUTH-19` / `INV-AUTH-19` (04 P-01) | NO | searched `AUTH-19`, `INV-AUTH-19`: 0 hits | open |
| P0-10 | Role/scope watermark `AUTH-20` / `INV-AUTH-20` (04 P-02) | NO | searched `AUTH-20`, `INV-AUTH-20`: 0 hits | open |
| P0-11 | GOAWAY uncertainty handoff + failover admission ramp: `RES-C1`, `RES-C2`, `LC-C3` (05) | NO | searched `RES-C1`, `RES-C2`, `LC-C3`, `UncertainOutcome`: 0 hits | open |
| P0-12 | Outbox relay commit-order rule `OBX-02`, producer-namespaced inbox (06) | NO | searched `OBX-02`: 0 hits | open; lives only in `drafts/sweet-events.md` |
| P0-13 | Wire-compat freeze gate `SW215` + expand-contract Requirement 67 (06 F-04/F-06) | NO | searched `SW215`, `Requirement 67`, `expand…contract`: 0 hits | open |
| P0-14 | OKF citation convention `OKF-T0…T4` + no-OKF-in-specs rule (09 P-1/P-3) | NO | searched `OKF` in `.kiro/specs/`, `.greptile/rules.md`, `.coderabbit.yaml`: 0 hits | partial: the "no OKF in specs" half already holds; the convention is not written |

TOTAL 14 | YES 0 | NO 14

### Synthesis — candidate specs and drafts (`SYNTHESIS.md:114-128`)

| Candidate | Acted on | Evidence | Note |
|---|---|---|---|
| `drafts/sweet-webhooks.md` → `sweet-webhooks` | NO | `.kiro/specs/sweet-webhooks` does not exist | scheduled only: `IMPLEMENTATION-ORDER.md:125` |
| `drafts/sweet-events.md` → `sweet-events` | NO | `.kiro/specs/sweet-events` does not exist | scheduled only: `IMPLEMENTATION-ORDER.md:125` |
| `drafts/sweet-tenancy.md` → `sweet-tenancy` | NO | `.kiro/specs/sweet-tenancy` does not exist | scheduled only: `IMPLEMENTATION-ORDER.md:125` |
| `sweet-loaded-latency` (outline in 02 T03) | NO | `.kiro/specs/sweet-loaded-latency` does not exist; `sojourn` 0 hits | needs the owner's package decision |
| `sweet-compat` (07 CMP-*) | NO | `.kiro/specs/sweet-compat` does not exist | folded into amendments that are also open |
| `sweet-experiments`, `sweet-notify` | NO | neither directory exists | deferred; scope undecided |

TOTAL 6 | YES 0 | NO 6

### Synthesis — the 12 open owner decisions (`SYNTHESIS.md:147-163`)

| # | Decision | Acted on | Evidence | Note |
|---|---|---|---|---|
| 1 | Demote the Requirement 21 coverage gates to reporting | NO | Requirement 21 unchanged | open |
| 2 | Requirement ID policy: positional or stable `REQ-*` | NO | `REQ-` 0 hits in live specs | open |
| 3 | Registry home: extend `invariants.json` or add `requirements.json` | NO | no new registry file | open |
| 4 | Owner of static-asset / `sendfile` serving | NO | no owner recorded | open; blocks P0-3's sendfile clause |
| 5 | Fund the THP proof or restate the claim now | NO | claim still asserted in `sweet-memory/design.md` | open |
| 6 | Cache ownership: new `sweet-cache` or extend `sweet-state` | NO | `.kiro/specs/sweet-cache` does not exist | open |
| 7 | Product scope: DBSC, WebAuthn, MCP tool gateway | NO | `DBSC` 0 hits, `webauthn` 0 hits in live specs | open |
| 8 | Webhook package home | NO | no spec either way | open |
| 9 | Events package home; compat-catalog storage | NO | no spec either way | open |
| 10 | Experiments / entitlements scope | NO | no feature-flag or entitlement requirement | open |
| 11 | OKF vendoring: external with pinned hash, or vendored | NO | no `assets/` directory; no hash recorded | de facto external, undecided |
| 12 | Register the Bun skill in `skills-lock.json` | NO | `skills-lock.json`: 0 mentions of `bun-rust-rewrite` | open |

TOTAL 12 | YES 0 | NO 12

### Deliverables (`SYNTHESIS.md:165-177`, `LOOP.md`, `08-bun-rust-skill.md`)

| Item | Acted on | Evidence | Note |
|---|---|---|---|
| Reusable loop `tools/scripts/spec_loop.py` + `LOOP.md` | YES | `tools/scripts/spec_loop.py` exists | behaviour not re-verified line by line |
| Bun skill at `.agents/skills/bun-rust-rewrite/` | YES | `SKILL.md`, `reference/source-notes.md`, `reference/adapting-to-sweet.md` exist | local only |
| Skill registration | NO | `skills-lock.json`: 0 mentions | same as decision 12 |

TOTAL 3 | YES 2 | NO 1

### Report 01 — contracts, tests, constraints (`01-contracts-and-tests-deepseek.md`)

| ID | Finding | Swarm verdict | Acted on | Note |
|---|---|---|---|---|
| F01 | Authoring rule for negative, preservation and timing criteria | ADOPT | NO | open |
| F02 | A criterion-wording change must invalidate earlier evidence | ADOPT | NO | open (P0-1) |
| F03 | Requirement 21: contract-gated, not coverage-gated | OPEN | NO | open (decision 1) |
| F04 | Semantic contract for fakes; boundary injection classes | AMEND | NO | open |
| F05 | Every bound names its response (`ARCH-009`) | AMEND | NO | open |
| F06 | Release-mode assertion policy `EV-ASSERT-1…3` | OPEN | NO | open |
| F07 | Rule-ledger fields and a benign must-pass control | AMEND | NO | open |
| F08 | Architecture tests `ARCH-010…012` | AMEND | NO | open |
| F09 | Correlated citations are not independent evidence | ADOPT | NO | open |
| F10 | Measurement-contract header for AX-09 and Requirement 18.8 | AMEND | NO | open |
| F11 | Behavioural-compatibility test classes `AX-04.4` | AMEND | NO | open |
| F12 | OpenAPI AND/OR security exactness; validate the generated document | AMEND | NO | open |
| F13 | Tri-state config rule and caller-obligation review | AMEND | NO | open |
| F14 | "Fast/quick" claims need workload, percentile and timeout | AMEND | NO | open |
| F15 | Stable addresses for spec sections plus a registry artifact | NEW-SPEC | NO | open (decision 3) |
| F16 | A property must state an independent invariant | AMEND | NO | open |
| F17 | Schema validity is not truth or authorization | AMEND | NO | open |
| F18 | Five evidence classes kept on separate surfaces | ADOPT | YES | confirmation: already the design |
| F19 | Determinism captured at the boundary; substitutes and replay | ADOPT | YES | confirmation |
| F20 | Stable error tags with RFC 9457 problem details | ADOPT | YES | confirmation |

TOTAL 20 | YES 3 | NO 17

### Report 02 — transport and kernel (`02-transport-kernel-ember.md`)

| ID | Finding | Swarm verdict | Acted on | Note |
|---|---|---|---|---|
| T01 | Zero-copy boundary matrix per mechanism | AMEND P0 | NO | open (P0-3) |
| T02 | Outstanding zero-copy byte caps; completion is not reuse | AMEND P0 | NO | open |
| T03 | `sweet-loaded-latency`: sojourn target, seven-queue identification | NEW-SPEC P0 | NO | open |
| T04 | BDP budget: verify the negotiated shape, autotuning | AMEND P0 | NO | open |
| T05 | Tier-1 io_uring mediation gate | AMEND P0 | NO | open (P0-4) |
| T06 | Receive-steering audit: RSS, effective affinity, irqbalance | AMEND P1 | NO | open |
| T07 | Per-direction kTLS capability reporting | AMEND P1 | NO | open |
| T08 | mmap and wire-view rules: alignment, size, truncation | AMEND P1 | NO | open |
| T08b | Owner of static-asset serving | OPEN | NO | open (decision 4) |
| T09 | Ghost-latency triage order: quota, steal, frequency | AMEND P1 | NO | open |
| T10 | Owner-versus-waiter evidence for bridge and SPSC stalls | AMEND P2 | NO | open |
| T11 | Evidence gate before code-packing and monomorphization claims | OPEN P1 | NO | open |
| T12 | Falsify the THP/dTLB claim with counter deltas | AMEND P2 | NO | open (P0-5) |
| T13 | Requeue on a turn-budget stop without waiting for an edge | AMEND P1 | NO | open |
| T14 | Device-memory receive, Devmem TCP, AF_XDP receive | REJECT P1 | YES | absent from live specs, as recommended |

TOTAL 15 | YES 1 | NO 14

### Report 03 — memory, state, pipelines (`03-memory-state-pipelines-mimo.md`)

| ID | Finding | Swarm verdict | Acted on | Note |
|---|---|---|---|---|
| F-03-01 | Generation-counter wraparound budget | AMEND | NO | open |
| F-03-02 | Declared overload mode per bounded pool | AMEND | NO | open |
| F-03-03 | O(1) arena mark/restore for scoped scratch | AMEND | NO | open |
| F-03-04 | Zero-is-invalid as an invariant plus zero-state fuzz | ADOPT | NO | proposal (P0-6) |
| F-03-05 | State "no per-request return of pages to the OS" as a non-goal | ADOPT | NO | practice exists, rationale unstated |
| F-03-06 | Prove the THP/dTLB claim or restate it as 4 KiB | OPEN | NO | open (decision 5) |
| F-03-07 | Gauge for quarantined slots; RSS retention policy | AMEND | NO | open |
| F-03-08 | Semantic contract tests per sealed or port class (`PLG-11`) | AMEND | NO | open |
| F-03-09 | Tri-state defaults: inherit versus explicitly disable | OPEN | NO | open |
| F-03-10 | Oldest-item age on every bounded queue | ADOPT | NO | proposal (P0-7) |
| F-03-11 | Cancellation reaches every wait site | AMEND | NO | open (P0-7) |
| F-03-12 | Snapshot integrity checksum; replay-twice tests | AMEND | NO | open |
| F-03-13 | Persistence-integrity wording aligned with ST-08 | AMEND | NO | open |
| F-03-14 | Branchless weekday computation guidance | AMEND | NO | open |
| F-03-15 | Consistent-snapshot protocol for `/status` dumps | OPEN | NO | open |
| F-03-16 | Reserved-never-published cancellation fuzz | ADOPT | NO | proposal |
| F-03-17 | Measurement discipline written into the budget section | AMEND | NO | open |
| F-03-18 | Borrowed-span fields carry alignment and lifetime proof at freeze | OPEN | NO | open |
| F-03-19 | DRAM hardware taxonomy | REJECT | YES | absent |
| F-03-20 | Memory decay and purge machinery | REJECT | YES | absent |

TOTAL 20 | YES 2 | NO 18

### Report 04 — auth and security (`04-auth-security-deepseek.md`)

| ID | Finding | Swarm verdict | Acted on | Note |
|---|---|---|---|---|
| F-01 | Cache hits bound to authorization scope | AMEND | NO | open (P0-9; decision 6) |
| F-02 | Role and scope changes advance the watermark | AMEND | NO | open (P0-10) |
| F-03 | Background execution identity, re-checked at fire time | AMEND | NO | open (P0-8) |
| F-04 | Tenant-scoped foreign-key rule at freeze | ADOPT | NO | proposal |
| F-05 | Row-level security as defense in depth | ADOPT | YES | already specified (`mojo-orm` Req 8.7–8.8); its test matrix is not |
| F-06 | Device-bound session credentials | NEW-SPEC | NO | open (decision 7) |
| F-07 | WebAuthn / passkey assertion verification | NEW-SPEC | NO | open (decision 7) |
| F-08 | Argon2id parameter-upgrade rehash; no calendar rotation | AMEND | NO | open |
| F-09 | Stable session id distinct from `jti` | AMEND | NO | open |
| F-10 | Explicit wildcard for "all actions", lowered at freeze | AMEND | NO | open |
| F-11 | Security audit events at security severity | AMEND | NO | open |
| F-12 | Tool / MCP executor contract | NEW-SPEC | NO | open (decision 7) |
| F-13 | Approval token binds immutable action, arguments, expiry | AMEND | NO | open |
| F-14 | Grade refusal and did-not-act as first-class | AMEND | NO | open |
| F-15 | Authorized handle freezes its opener context | ADOPT | NO | design confirmed present; the invariant is not added |
| F-16 | Tenant-scoped fair queuing for background work | OPEN | NO | open |

TOTAL 16 | YES 1 | NO 15

### Report 05 — observability and failures (`05-observability-failures-ember.md`)

| ID | Finding | Swarm verdict | Acted on | Note |
|---|---|---|---|---|
| F-OBS-01 | Attempt-versus-operation identity across queues | AMEND | NO | open |
| F-OBS-02 | Stage-budget decomposition of latency | AMEND | NO | open |
| F-OBS-03 | cgroup-quota / PSI detector; observability cost budget | AMEND | NO | open |
| F-OBS-04 | Deployment-skew window; expand, observe, contract | AMEND | NO | open |
| F-OBS-05 | GOAWAY uncertainty handoff; failover admission ramp | AMEND | NO | open (P0-11) |
| F-OBS-06 | `sweet-webhooks`: durable inbox, raw verification, signing, retries | NEW-SPEC | NO | open; draft only |
| F-OBS-07 | Failover stampede: warm-up, drill, single flight | AMEND | NO | open |
| F-OBS-08 | Hazard: automatic `EXPLAIN ANALYZE` on slow queries (`mojo-orm` Req 60.1) | AMEND | NO | open; the hazard is still in the spec |
| F-OBS-09 | `sweet-experiments`: exposure, assignment, sample-ratio checks | NEW-SPEC | NO | open (decision 10) |
| F-OBS-10 | Entitlement durable state machine | OPEN | NO | open |
| F-OBS-11 | Notification aging, TTL at dispatch, AIMD outbound limiter | AMEND | NO | open |

TOTAL 11 | YES 0 | NO 11

### Report 06 — data, events, migrations (`06-data-events-migrations-mimo.md`)

| ID | Finding | Swarm verdict | Acted on | Note |
|---|---|---|---|---|
| F-01 | `sweet-events`: domain versus integration events, versioned types | NEW-SPEC | NO | open; draft only |
| F-02 | Transactional outbox, relay and inbox | NEW-SPEC | NO | open; draft only |
| F-03 | `sweet-webhooks`: inbound signature, outbound delivery | NEW-SPEC | NO | open; draft only |
| F-04 | Freeze gate `SW215` for published event schemas | AMEND | NO | open (P0-13) |
| F-05 | Wire compatibility: unknown fields, defaults | AMEND | NO | open |
| F-06 | Expand, backfill, verify, contract migrations (Requirement 67) | AMEND | NO | open (P0-13) |
| F-07 | Sparse-attribute shape guidance (Requirement 68) | AMEND | NO | open |
| F-08 | External side-effect idempotency keys; lag-rate and dead-letter alarms | AMEND | NO | open |
| F-09 | Write down the four delivery boundaries | ADOPT | NO | proposal |
| F-10 | Priority fields versus distinct queues | OPEN | NO | open |
| F-11 | Claim-check for large payloads | OPEN | NO | open |
| F-12 | Event sourcing: replay tests and upcasters only | OPEN | NO | open |
| F-13 | A sharded 118M QPS estate as a target | REJECT | YES | absent |
| F-14 | OLAP / DuckDB package | REJECT | YES | absent (0 hits) |
| F-15 | "Choose Kafka or RabbitMQ" as spec content | REJECT | YES | no broker-selection requirement; Kafka appears only as a timing-wheel precedent |
| R-1 | The 118M QPS numbers as evidence for any bound | REJECT | YES | absent |
| R-2 | DuckDB morsel ideas for this corpus | REJECT | YES | absent |
| R-3 | Broker-selection guidance | REJECT | YES | absent |
| R-4…R-7 | Facilitation method; PostgreSQL ops tuning; schema-change mitigation; S3/KMS claim-check blueprint | REJECT / QUARANTINE | YES | no OKF text in live specs; `aws-s3` 0 hits |

TOTAL 19 | YES 7 | NO 12

### Report 07 — gap map and new specs (`07-gap-map-new-specs-deepseek.md`)

| ID | Finding | Swarm verdict | Acted on | Note |
|---|---|---|---|---|
| F-01 | `sweet-webhooks`: delivery, signing, replay defence | NEW-SPEC | NO | open |
| F-02 | `sweet-events`: outbox, inbox dedupe, relay ownership | NEW-SPEC | NO | open |
| F-03 | `sweet-tenancy`: tenant context carrier, fail-closed propagation | NEW-SPEC | NO | open |
| F-04 | `sweet-notify` | NEW-SPEC | NO | open |
| F-05 | `sweet-compat`: rolling skew, schema evolution | NEW-SPEC | NO | open |
| F-06 | Readiness and admission mapped to dependency state | AMEND | NO | open |
| F-07 | Drain ordering across HTTP/2 and HTTP/3 streams as one invariant | AMEND | NO | open |
| F-08 | Expand/contract rule with an N-1 compatibility gate | AMEND | NO | open |
| F-09 | Shared idempotency-key contract across producer, relay, consumer | AMEND | NO | open |
| F-10 | Read-only versus side-effecting tool contract | AMEND | NO | open |
| F-11 | Test-contract obligations for new candidates | AMEND | NO | open |
| F-12 | Behavioural compatibility check for error and event schemas | AMEND | NO | open |
| F-13 | Reconnect / failover jitter acceptance test | ADOPT | NO | proposal |
| F-14 | Admission coupled to readiness state | ADOPT | NO | proposal |
| F-15 | Row-level-security negative test matrix | ADOPT | NO | design present; the tests are not required |
| F-16 | Asset compression pipeline | REJECT | YES | absent (only HTTP gzip/brotli tests exist) |
| F-17 | Broker operations guidance | REJECT | YES | absent |
| F-18 | V8 hidden-class and JIT advice | REJECT | YES | absent |
| F-19 | Claim-check: framework primitive or application pattern | OPEN | NO | open |
| F-20 | Feature flags and experiments scope | OPEN | NO | open (decision 10) |
| F-21 | Owner of webhook signature verification | OPEN | NO | open (decision 8) |

TOTAL 21 | YES 3 | NO 18

### Report 09 — evidence quarantine (`09-evidence-quarantine-mimo.md`)

| ID | Finding | Swarm verdict | Acted on | Note |
|---|---|---|---|---|
| F-01 | OKF lead/verified rule mirroring the Grok-transcript rule | ADOPT | NO | `.greptile/rules.md` has no OKF rule (P0-14) |
| F-02 | Verbatim-plus-provenance pattern for historical notes | ADOPT | NO | proposal |
| F-03 | Tier convention `OKF-T0…T4` and front matter | AMEND | NO | open (P0-14) |
| F-04 | "3× duplication" and "mmap is the only way" | REJECT | YES | absent (0 hits) |
| F-05 | The supplied THP summary | REJECT | YES | absent (`khugepaged` 0 hits) |
| F-06 | Microarchitectural error-handling prescriptions | REJECT | YES | absent |
| F-07 | Cite mechanisms at G1; the 14× demonstration is not | OPEN | NO | open |
| F-08 | Reported numbers are never targets | REJECT | YES | DR-23 gates exist; no OKF number in specs |
| F-09 | Branchless bitmasks, in-band sentinels, NaN-boxing as design input | REJECT | YES | absent |
| F-10 | Expired OKF documents re-verified before use | OPEN | NO | open |
| F-11 | List of documents needing re-verification | OPEN | NO | open |
| F-12 | Annotate each kernel claim with its introduction version | AMEND | NO | open |
| F-13 | `hidden-info/*` and verbatim original blocks | REJECT | YES | never cited (0 `OKF` hits) |
| F-14 | State the bundle trust status in every OKF-using document | AMEND | NO | open |
| F-15 | Correction-register audit reconciled into specs | OPEN | NO | open |
| F-16 | Vendor, pin by hash, or keep OKF external | OPEN | NO | open (decision 11) |

TOTAL 16 | YES 6 | NO 10

**okf-swarm totals.** The eight reports hold 134 findings plus four reject and
quarantine rows: 138 rows, **YES 23, NO 115**. With the synthesis items (P0
amendments, candidate specs, owner decisions, deliverables): 173 rows, **YES 25,
NO 148**. The 25 YES are 4 confirmations that the design already behaves as
recommended (01 F18–F20, 04 F-05), 19 rejections or quarantines the specs already
honour, and 2 delivered tools. Nothing proposed by the swarm has been adopted.

## Kept research outside `docs/research/` — review notes

Two documents, both written 2026-12-15 by an agent session. Neither is referenced
by a spec. They are worth reading for the part that is new; no number or code
snippet in them should be promoted without re-derivation.

### `docs/sweet-api-framework/KERNEL_NETWORK_DRIVER_RESEARCH.md`

**Already in the specs — no action needed.** Sans-I/O cores (L3), `AppPlan.freeze()`
(L4), arena laws (L5/L6), the syscall/kernel boundary (L8), standing metrics (L11),
adversarial crypto verification (L12), and the Tier-0/Tier-1 table in
`.kiro/specs/sweet-api-framework/philosophy.md` §4: multishot accept with
`IORING_FILE_INDEX_ALLOC`, provided buffer rings, `SEND_ZC`, `RECVSEND_BUNDLE`,
`DEFER_TASKRUN`, kTLS, eBPF reuseport steering, `SO_TXTIME`, UDP GSO.

**New — in no spec.** A named `DriverPort` contract (0 hits for "driver port"),
`SteeringProbe`, an `AfXdpDriver` tier with a go/no-go rule (0 hits for AF_XDP),
fail-closed probe logging, a per-profile syscall budget with numeric targets, and the
`sweet doctor` driver report.

**Problems a reviewer must know.**

- The benchmark tables say "from December 2026 research" or "from the research"
  with no adjacent URL. The io_uring table traces to a HackerNoon post
  (2026-12-03) labelled AI-assisted that cites a paper hosted on Academia.edu; the
  AF_XDP numbers come from a vendor page (VPNRice, 2026-11-11). Nothing is
  reproduced. Under the project's own rules (DR-23; okf `OKF-T3` "reported, not
  reproduced") none of these can be a target.
- Code snippets contain errors. Multishot accept is shown with `IOSQE_IO_LINK` and
  a `IOSQE_MULTISHOT` flag that does not exist for accept (the kernel uses
  `IORING_ACCEPT_MULTISHOT` in the accept flags, since 5.19 — not "6.7+").
  `RECVSEND_BUNDLE` is described as a linked recv+send chain (it lets one
  send/recv operation cover several buffers in a single syscall, 6.10). UDP GSO is
  shown as `setsockopt(UDP_SEGMENT)` (it is a control message).
- The kTLS NIC list (X710/i40e, ConnectX-5) is unverified; kernel kTLS offload is
  implemented for mlx5 (ConnectX-6 Dx and newer) and bnxt.
- Mojo samples are pseudo-code (`fn`, `U64`, `variant`, `protocol`), vocabulary
  that constitution Principle I bans.
- Floor mismatch: the probe code starts at kernel 5.1 / 4.19 / 4.13; the project
  floor is 6.1 (`docs/supported-environments.md`).

### `docs/sweet-api-framework/HIGH_PERFORMANCE_DATA_STRUCTURES_RESEARCH.md`

**Already in the specs.** Per-request arena with detach-before-park (L5/L6), SPSC
rings (`philosophy.md` §2.1, `sweet-memory`), radix routing (the `.rodata` radix
array), intrusive pools and the timer wheel, fixed-size slots, property and
differential testing.

**New — in no spec.** Swiss tables, Eytzinger layout, loser-tree k-way merge, an
LSM forest for logs, Bloom/Cuckoo filters, CRDTs for configuration and metrics
(`sweet-resilience` already uses a CRDT for circuit breakers,
`.kiro/specs/sweet-resilience/design.md:86,103`), and TigerBeetle-style swarm and
model-based testing. The TigerBeetle swarm-testing citation resolves (matklad,
2025-04-23).

**Problems a reviewer must know.** The Mojo is pseudo-code throughout. Numbers
("112M items/second", "14× faster allocation", "5–12×") have no adjacent source;
the arena claim cites a personal GitHub repository; the LSM level table and the
"expected gain" lines are unsourced. The citations of Sweet's own L5/L6 laws are
accurate.

---

## Staleness found outside the audit's scope

Found while auditing. None of it is fixed by this audit. Each item names the lines
to change.

1. **Mojo pin drift** (summary fact 3). The 1.2 text is in the constitution
   (`sweet/.specify/memory/constitution.md:19,48,132,153`), `README.md:38,41,83`,
   `docs/supported-environments.md:18,20`, `docs/getting-started.md:3`, the
   vocabulary and pin rules of `.greptile/config.json:8,24` and
   `.greptile/rules.md:3,10,24`, then 51 files under `.kiro/specs/` and 15 under
   `verification/`.
2. **Review-tool ground truth** (summary fact 4). Also `.greptile/files.json:5`,
   which calls the constitution "v2.1.0 — 13 binding principles"; it is v3.2.0
   with fourteen. The working rules — cited evidence, consistent identifiers,
   current vocabulary on changed lines — should stay; only the ground-truth lists
   are stale. The table at the end of the report 12 section has the rest.
3. **Identifier collisions.**
   - `D1–D12` name two different defect sets (summary fact 5; the side-by-side
     table is in the report 05 section).
   - Timestamps: `sweet-observability/design.md:410` against `:412-414` of the same
     file and `sweet-logger/requirements.md:142`.
   - R5's draft metric invariants are labelled `INV-M1..M4`
     (`docs/research/05-observability.md:422-425`), the labels the memory law gives
     its arena invariants `INV-M1..M8` (`constitution.md:156`). The live spec
     resolved this by renaming them `INV-OBS-M1..M4`
     (`sweet-observability/design.md:418-421`); the report was not annotated.
4. **Rules whose only home is a historical file.** Four logger rules — the
   2048-byte UDP cap, `preserve_suffix`, the test-only memory sink and the
   argument purity contract — exist in `http-client-and-logger-enhancement` only
   (`requirements.md:175`, `tasks.md:742,750,753`), a package whose header says
   "Retain this file for historical traceability" (`requirements.md:8`). Three
   transport rules — SQPOLL opt-in, `SO_INCOMING_CPU` and the kernel version table
   — exist in `.kiro/specs/sweet-api-framework/history/design.md:87-91` only, and
   `.kiro/specs/README.md:62-64` says not to implement that file's checklists.
5. **Dangling provenance pointers.** Nine reports cite the files removed in this
   cleanup 34 times by file name: report 02 (10), report 04 (10), report 06 (4),
   report 08b (3, to `docs/guides/`), `okf-swarm/09` (3), and one each in reports
   01, 05, 07 and 11. Recounted at 13:30 on 2026-12-19 with a plain file-name
   search; the first figure, 65 in eight reports, is not reproducible and is
   withdrawn. The reports are immutable and keep their citations. The
   [research README](README.md) now says how to read a removed file. Two specs
   credit those files in prose, `.kiro/specs/sweet-tasks/requirements.md` and
   `.kiro/specs/sweet-validator/requirements.md`; both lines are now annotated
   with the `1109985` revision. Any removed file can be read with
   `git show 1109985:docs/<file>`.

## Appendix — `docs/` cleanup record

`docs/` went from 60 files to 34; this audit file makes 35. The deletions are
unstaged working-tree changes — nothing has been staged or committed. Everything
removed is tracked at commit `1109985`, so `git checkout 1109985 -- <path>`
restores any file.

**Deleted (26 files).**

| Files | Why |
|---|---|
| `docs/architecture/` (4), `docs/guides/` (9) | heading-only placeholders, unchanged since 2026-04-15 |
| `docs/rough_plan_blitz.md`, `docs/rough_plan_server.md`, `docs/useful_info.md` | April 2026 chat transcripts from the pre-1.0 era (SeaStar port plan, first server brainstorm, SO_REUSEPORT notes); superseded by `.kiro/specs/sweet-api-framework/{philosophy,design}.md` and reports 02, 04 and 06, which quote the passages that matter |
| `docs/Here is a comprehensive.txt` | August 2026 ORM chat dump in pre-1.0 `fn` syntax; superseded by `.kiro/specs/mojo-orm/` and report 03 |
| `docs/todo.md` | May 2026 decision list ("V1: Use libuv via FFI") that N1 reversed; the live backlog is the root `TODO.md` |
| `docs/week-1-4-tasks.md`, `docs/WEEK-1-COMPLETE.md`, `docs/WEEK-2-STARTED.md` | May 2026 FFI and libuv setup notes for wrappers the N1 cutover removed |
| `docs/sweet-api-framework/LIGHTBUG_HTTP_FRAMEWORK.md` | third-party README snapshot (github.com/snyata/mojo_http) in pre-1.0 syntax; contains no analysis |
| `docs/sweet-api-framework/MOJO_V13_COMPLETE_DOCUMENTATION.md`, `docs/sweet-api-framework/artifacts/` (3 files) | a generic Mojo 1.3 tutorial, one byte-identical copy of it, an older tutorial it supersedes, and a Kiro `manifest.json` holding machine-local Windows paths |

**Kept outside `docs/research/` (4 files).**

| File | Why | Caveat |
|---|---|---|
| `docs/getting-started.md` | live user doc linked from `README.md` and `native-migration.md` | line 3 says the lockfile supplies Mojo 1.2 |
| `docs/supported-environments.md` | linked from `README.md`, three specs, `.coderabbit.yaml:33` and `.greptile/*` as ground truth | line 18 states the 1.2 pin |
| `docs/sweet-api-framework/KERNEL_NETWORK_DRIVER_RESEARCH.md` | kept for review — see the review notes above | unsourced; snippets contain errors |
| `docs/sweet-api-framework/HIGH_PERFORMANCE_DATA_STRUCTURES_RESEARCH.md` | kept for review — see the review notes above | unsourced numbers; pseudo-code |
