---
type: Research findings
title: OKF -> Sweet 09 — evidence quarantine, correction audit, and adoption gates
description: Claim-type taxonomy, adoption gates, a concrete quarantine/correction list, a proposed OKF citation/evidence-strength convention, rules for hidden and extraordinary claims, and the conflicts between OKF guidance and Sweet ground truth. Conventions are PROPOSED.
tags: [okf-swarm, evidence, quarantine, provenance, corrections, citation-convention, review-standards]
generated:
  by: opencode/mimo-v2.6-flash-free (swarm agent 09)
  at: '2026-12-16'
status: draft-for-synthesis
---

# 09 — Evidence quarantine, correction audit, adoption gates

## Scope and sources inspected

OKF (read-only, `/home/harmeet/Desktop/OKF/`):

- `knowledge/systems/research-and-corrections.md` (whole; 14-row correction register, preserved uncertainties, scope statement)
- `knowledge/systems/bundle-contract.md` (whole; document-role table, preservation model, synthesis precedence)
- `AGENTS.md` (whole; workspace rules, validator scope, freshness policy, archived-notes warning)
- `knowledge/maintenance/validation-report.json` (trust tiers + inherited link issues), `final-validation.json`, `completion-audit.json`, `verbatim-completion.json`, `index-ownership.json`
- `knowledge/maintenance/enrichment-coverage.json` (47 articles → 91 `enhanced/` docs mapping; structure only, no bulk dump)
- `knowledge/maintenance/source-revisions.json` (Rust.md, Misc.md appended; `initial_is_exact_prefix: true`)
- `knowledge/revisions/index.md`, `revisions/llm-weight-loading-2026-11-15.md` (10 corrections), `revisions/cfs-quota-throttling-2026-11-05.md` (front matter + mechanism section)
- `knowledge/enhanced/mmap-zero-copy-deserialization.md`, `branch-prediction.md`, `microarchitectural-error-handling-branch-prediction-simd.md`, `transparent-huge-pages-latency.md`, `rust-invariants.md`, `bun-in-rust.md`, `neki-118m-qps.md`
- Front-matter sweep of all 91 `knowledge/enhanced/*.md` for `evidence_scope` / `review_scope` / `stale_after` presence (23 lack `evidence_scope`; 47 carry `stale_after: 2026-12-11`)
- `knowledge/references/branch-prediction-veteran-rewrite.md`, `references/error-handling-cpu-branch-prediction-simd-masks.md` (provenance records)
- `knowledge/references/notes/hidden-info/index.md` + `hidden-info/circuit-breaker-fallback-policy.md` (`status: draft`, verbatim)
- `knowledge/concepts/distributed-systems.md:43` (breaker fail-open correction)
- `knowledge/enhanced/index.md` (navigation only)

Sweet (read-only):

- `.coderabbit.yaml` (docs/research path instructions, pre-merge evidence check, ground-truth list)
- `.greptile/rules.md`, `.greptile/config.json` (evidence-citation and research-claims-labeled rules, ground truth)
- `sweet/.specify/memory/constitution.md` v3.2.0 (Principles I + S1, II, III, IV, VII + N1, IX, X, XII, XIII)
- `docs/research/11-synthesis-spec-merge-proposal.md` §2 decision register (DR-01..DR-29)
- `docs/research/02-memory-architecture.md` header (number-labeling convention), `docs/supported-environments.md`
- `.kiro/specs/sweet-api-framework/operation-ir.md` §3.1 (Outcome), `philosophy.md:111`, `request-lifecycle-perf.md:42`
- `.kiro/specs/sweet-resilience/{requirements,design}.md` (RES-07, CircuitBreaker FSM)

Evidence labels used below: **(a)** verified/primary-source fact, **(b)** inference, **(c)** proposal, **(d)** open decision.

## Executive verdict

| Verdict | Count |
|---|---|
| ADOPT | 2 |
| AMEND | 3 |
| NEW-SPEC | 0 |
| REJECT | 6 |
| OPEN | 5 |
| **Total findings** | **16** |

**Three highest-leverage findings**

1. **F-03 (AMEND, (c)):** Sweet has no citation convention for OKF at all. Principle IX's `[measured]/[est.]/[design]` labels and CodeRabbit's "source URLs beside factual claims" rule were written before the OKF bundle existed. Without a tiered OKF convention, every swarm report will cite `OKF/knowledge/...` as if a bundle path were a source URL — which is exactly what `.coderabbit.yaml:38-43` forbids.
2. **F-06 + F-09 (REJECT, (a)):** the single most quotable OKF document for Sweet (`enhanced/microarchitectural-error-handling-branch-prediction-simd.md`) is the least safe: no `evidence_scope`/`review_scope` front matter, absolute claims, and cycle counts attributed to a source that does not publish cycle counts. Its prescription (branchless bitmasks, in-band sentinels) contradicts Sweet's ratified closed `Outcome[A, E]` and the INV-M memory law. It must be quarantined wholesale, not mined.
3. **F-14 (AMEND, (a)):** OKF's own validator reports `trust_tiers: { "unverified": 624 }` across 687 validated documents (all 624 front-matter-tiered documents are `unverified`; the remaining 63 are generated indexes/maps) alongside `ok: true` — and `/home/harmeet/Desktop/OKF/AGENTS.md:24` states plainly that static validation "never … verifies the truth of every claim." Any Sweet document that cites OKF must say so, or a reader will mistake structural validation for factual verification.

---

## 1. Taxonomy of OKF claim types and adoption gates

### 1.1 Two independent axes

OKF's own contract (`bundle-contract.md:24-31`) grades **document roles**, not truth. Separately, each document may carry `evidence_scope` / `review_scope` / `stale_after`, and the validator grades **structure** (`validation-report.json`: `ok: true`) while reporting `trust_tiers.unverified: 624`. Bundle-contract.md:35 is explicit: *"The bundle does not mark every note verified just because its bytes or links pass a check. Trust and staleness describe different questions."*

So claim type = document role × scope metadata × correction status. Gates:

| Gate | Meaning |
|---|---|
| **G0 — Cite as secondary** | Navigation/discovery citation only. `OKF <path>` never appears as the sole support for a factual claim. |
| **G1 — Cite with primary** | OKF's `sources[].resource` URL is resolved, opened, and cited beside the OKF path; access date recorded. |
| **G2 — Verify before cite** | Primary source checked *and* the claim re-stated inside Sweet's own vocabulary/budgets; OKF wording not reused. |
| **G3 — Quarantine** | Never copied into a Sweet spec or research claim. May exist as a labelled hypothesis or a "rejected alternative" note. |
| **G4 — Forbidden** | Conflicts with Sweet ground truth (N1, S1, DR-*, constitution). Blocked regardless of evidence quality. |

### 1.2 Claim types (`CT-1..CT-8`) and default gates

*(Claim types use `CT-*` to avoid colliding with both `sweet-observability` tracing requirements `T1..T11` and the 5-tier citation scale `OKF-T0..T4` in §3 P-1.)*

| # | Claim type | Where it lives in OKF | Default gate | Citation tier (§3 P-1) |
|---|---|---|---|---|
| CT-1 | **Primary-source mechanism** — man-page flags, kernel doc statements, ABI rules, with `evidence_scope` naming the exact source | `enhanced/*.md` with `evidence_scope` (68 of 91) | **G1** | `OKF-T1` |
| CT-2 | **Curated synthesis** — OKF's own reasoning, `[Engineering inference]` labels, decision rules, playbooks, "veteran notes" | same docs, `evidence_scope` paragraph + in-body labels | **G2** | `OKF-T2` |
| CT-3 | **Reported number** — publisher/community benchmark, explicitly "not independently reproduced" | `neki-118m-qps.md:25`, `bun-in-rust.md:22`, `branch-prediction.md:57` | **G2**, and never a Sweet target (DR-23) | `OKF-T3` |
| CT-4 | **Unqualified** — no `evidence_scope`/`review_scope`, or past `stale_after` | 23 docs lack `evidence_scope`; 47 past `stale_after` (2026-12-11 < today 2026-12-16) | **G2** with an explicit re-verification step; no silent promotion to G1 | `OKF-T4` |
| CT-5 | **Verbatim preserved original** — `<!-- okf:original:start -->` blocks, `references/notes/**`, `hidden-info/*` (`status: draft`) | every enhanced doc's tail; `hidden-info/` 15 parts | **G3** | `OKF-T0` |
| CT-6 | **Superseded / corrected claim** — the left column of the correction register, or anything a `revisions/*.md` entry withdraws | `research-and-corrections.md:20-37`; `revisions/llm-weight-loading-2026-11-15.md:59-70` | **G3** (the *correction* is CT-1/CT-2; the *original* is CT-6) | `OKF-T0` |
| CT-7 | **Prescriptive coding rule** — "S-tier engines do X", "always/never do Y" | `microarchitectural-error-handling-...md`, `engineering-constraints.md`, `deep-module-lifetimes.md` | **G2** at best; language-specific forms are **G4** | `OKF-T2` (if mechanism-verified) else `OKF-T0` |
| CT-8 | **Extraordinary / "hidden" claim** — single-source, high-signal, no reproduction | `hidden-info/*`, "For the chosen ones" sections, the original `hidden_info.md` asset | **G3** until independently reproduced | `OKF-T0` |

### 1.3 Gate procedures (what G1/G2 actually require)

- **G1:** open `sources[].resource`; confirm it says what OKF says; cite the URL, not the bundle path, as evidence; keep the OKF path as a navigation aid. Record the access date (CodeRabbit: "require dates for time-sensitive claims", `.coderabbit.yaml:39`).
- **G2:** restate the claim in Sweet's vocabulary and budget system (Principle III numbers, Principle IV method) and cite *that* restatement. OKF wording is never copied into `.kiro/specs/**`.
- **G3:** allowed only in a labelled quarantine/rejected-alternative section, with the OKF path, the reason, and a safer formulation (§4 below).
- **G4:** no citation, no adoption; record in §6 conflicts instead.

### 1.4 OKF's own machinery is trustworthy; its contents are not automatically so

This distinction is the whole report. OKF's *curation process* is high quality and worth adopting (F-01): dated correction records, `revision_of` front matter, `initial_is_exact_prefix` preservation, provenance footnotes with SHA-256, explicit `evidence_scope`/`review_scope`, and `AGENTS.md:49` — *"Do not treat archived notes as current operational instructions."* OKF's *claim contents* still sit at `trust_tiers.unverified: 624` and require the gates above.

---

## 2. Findings table

| ID | Verdict | OKF source(s) | Sweet target spec(s) | Current coverage | Gap / contradiction | Proposed change | Evidence | Priority |
|---|---|---|---|---|---|---|---|---|
| F-01 | ADOPT | `systems/bundle-contract.md:24-31,64-72`; `systems/research-and-corrections.md`; `/home/harmeet/Desktop/OKF/AGENTS.md:24,49` | `docs/research/` conventions; `.greptile/rules.md` | Sweet has a lead/verified rule for the Grok transcript (`.greptile/rules.md:16`) but no rule for OKF | No equivalent "OKF is a lead, not a verification" rule | Add an OKF lead/verified rule mirroring the Grok-transcript rule | (a) | High |
| F-02 | ADOPT | `enhanced/*.md` "Original source, preserved verbatim"; `references/notes/hidden-info/*` | `docs/research/**` | None | OKF's quarantine mechanism has no Sweet counterpart | Adopt the verbatim-plus-provenance pattern for Sweet's own historical notes | (a) | High |
| F-03 | AMEND | `bundle-contract.md:35`; `revisions/llm-weight-loading-2026-11-15.md:76-80` | Constitution Principle IX; `docs/research/**` template | Principle IX has `[measured]/[est.]/[design]`; CodeRabbit wants source URLs | No OKF tier mapping → bundle paths will be cited as sources | PROPOSED tier convention `OKF-T0..T4` + front-matter block (§3) | (c) | High |
| F-04 | REJECT | `enhanced/mmap-zero-copy-deserialization.md:33-41,66,118`; `revisions/llm-weight-loading-2026-11-15.md:61-70` | `sweet-memory`, `sweet-server` | No OKF text in Sweet yet | "3× duplication crisis" and "mmap is the only way to scale" are withdrawn/rebutted by OKF itself | Quarantine both; use the corrected two-copy statement | (a) | High |
| F-05 | REJECT | `enhanced/transparent-huge-pages-latency.md:52,66-75,111-188` | `sweet-memory` NFPs, `docs/supported-environments.md` | None | OKF's own corrections refute 6 supplied claims; "khugepaged competes for memory locks" called "not a safe causal model" | Quarantine the supplied summary; adopt only the read-first counter sequence | (a) | Med |
| F-06 | REJECT | `enhanced/microarchitectural-error-handling-branch-prediction-simd.md` (whole) | `sweet-api-framework/operation-ir.md` §3.1; `sweet-resilience` | `Outcome[A, E]` (Ok\|Fail\|Abort) ratified | Absolute claims + cycle counts cited to a source that publishes none; no `evidence_scope` | Quarantine the document as evidence; salvage nothing without primary re-verification | (a) | High |
| F-07 | OPEN | `enhanced/branch-prediction.md:57-58,75,97-105,356` | any Sweet perf section | DR-23 benchmark gates exist | Mechanisms are citable; the 14× demo and fixed penalty are not | Cite mechanisms at G1 with OKF's own caveats attached; numbers at G2 only | (a)/(b) | Med |
| F-08 | REJECT | `enhanced/neki-118m-qps.md:25,45,64-70`; `enhanced/bun-in-rust.md:22,112-149` | Constitution Principle IV; DR-23 | Gates exist (`≥10^5` ops, ≤3% stdev, no hello-world, no cross-machine ratios) | Reported numbers would be decision inputs if copied | Never as targets or budgets; illustrative-only with workload exclusions stated | (a) | High |
| F-09 | REJECT | `enhanced/microarchitectural-error-handling-...md:156-411` | `operation-ir.md`, `sweet-memory` INV-M1..M8 | Ratified error model + memory law | Prescribes branchless bitmasks, in-band sentinels, NaN-boxing, pointer bit-stealing, 64B-alignment | G4 — forbidden as design input; may appear only as a rejected alternative | (a) | High |
| F-10 | OPEN (O-3) | 47 × `stale_after: 2026-12-11` in `enhanced/` | n/a (adoption hygiene) | OKF treats freshness as advisory (`/home/harmeet/Desktop/OKF/AGENTS.md:55`) | Sweet-relevant docs are past their own expiry: `rust-invariants`, `engineering-constraints`, `test-contracts`, `requirements-as-observable-contracts`, `deep-module-lifetimes`, `latency-debugging`, `wire-format-boundaries-11`, `memory-interface`, `memory-as-projections` | Re-verify at G2 or drop; record the re-verification date | (a) | Med |
| F-11 | OPEN (O-4) | 23 of 91 `enhanced/*.md` lack `evidence_scope`/`review_scope` | n/a | — | Includes `microarchitectural-error-handling-...`, `transparent-huge-pages-latency`, `bufferbloat-latency-under-load`, `network-receive-path-scaling`, `ghost-latency-cache-pollution`, `futex-contention`, `instruction-cache-tax`, `llm-weight-loading-mmap-safetensors` *(note: `io-uring-security-and-identity` DOES carry both `evidence_scope` and `review_scope`)* | Cap at `OKF-T4`; never auto-promote to G1 | (a) | Med |
| F-12 | AMEND | `enhanced/mmap-zero-copy-deserialization.md:80` (FADV_NOREUSE = Linux 6.3+); man-pages 6.17 citations | `request-lifecycle-perf.md:42`; `supported-environments.md` | Sweet Tier-1 floor is 6.1+/6.10+ | OKF reads 6.17 man pages and `docs.kernel.org` `latest`; several behaviors postdate Sweet's floor | Annotate every OKF kernel claim with its introduction version vs the 6.1 floor | (a) | High |
| F-13 | REJECT | `references/notes/hidden-info/*` (`status: draft`); every `okf:original` block | n/a | None | Preserved as source history, explicitly "not all independently verified" | `OKF-T0` quarantine — never cited as support | (a) | High |
| F-14 | AMEND | `maintenance/validation-report.json` `trust_tiers.unverified: 624` (of 687 docs); `/home/harmeet/Desktop/OKF/AGENTS.md:24` | citation convention (F-03) | None | `ok: true` will be misread as factual verification | Every OKF-using Sweet doc states the bundle trust status and validator scope | (a) | High |
| F-15 | OPEN (O-6) | `systems/research-and-corrections.md:20-37` (14 corrections); `concepts/distributed-systems.md:43` | `sweet-resilience` RES-07, `sweet-validator`, `sweet-guard` | Partial: RES-07 breaker is an in-process CRDT, not an external store | Correction register had never been audited against Sweet specs — audit executed in §4A of this file | Synthesis reconciles §4A mappings against the sibling reports; rows 7/8/11 need owner-visible decisions | (b) | Med |
| F-16 | OPEN (O-2) | `assets/OKF-LICENSE.txt`; `assets/originals/**` | repo policy | OKF is an external read-only path | No decision on whether to vendor, pin by hash, or keep external | Owner decides: external+pinned-hash (recommended) vs vendored | (d) | Med |

---

## 3. Detailed proposals

### P-1 — PROPOSED: OKF citation and evidence-strength convention

**Insertion target:** `docs/research/` front matter convention (new subsection in the research-report header convention as used by `docs/research/02-memory-architecture.md` "Number labeling" block); propagate to `.greptile/rules.md` "Research reports" and, if ratified, Constitution Principle IX via its amendment procedure (`constitution.md:163-165` — MINOR bump + Sync Impact Report).

**Proposed language:**

> **OKF evidence tiers (PROPOSED).** The OKF v0.2 bundle at `/home/harmeet/Desktop/OKF/knowledge` is a **secondary curated source**: it is used for claim discovery and navigation, never as proof. Every claim derived from OKF carries a tier:
>
> - `OKF-T1` — primary source named in the OKF document's `sources[]` was opened and confirms the claim. Cite the primary URL; the OKF path is a navigation aid only. Requires an access date.
> - `OKF-T2` — OKF engineering synthesis (its own `[Engineering inference]`, decision rules, playbooks). Cite as `OKF <path> §<section> [curated-secondary]`; never as the sole basis for a requirement.
> - `OKF-T3` — a number OKF itself labels publisher- or community-reported. Must render as `[reported, not reproduced]` with workload, exclusions, and cache ratio; **never** a Sweet target or budget (Principle IV, DR-23).
> - `OKF-T4` — no `evidence_scope`/`review_scope`, or past `stale_after`, or otherwise unqualified. Lead/hypothesis only; requires G2 re-verification before entering any claim.
> - `OKF-T0` — quarantined: verbatim `okf:original` blocks, `references/notes/**`, `hidden_info` material, superseded claims from the correction register, and absolute prescriptive rules. Citable only inside a labelled rejected-alternative/quarantine note.
>
> `OKF-Tn` maps onto Sweet's Principle IV / IX labels without relaxing `[measured]`: `OKF-T1` → primary-source mechanism fact (or `[design]` when used to choose a Sweet parameter; `[measured]` stays reserved strictly for reproducible repository runs passing Constitution Principle IV); `OKF-T2` → `[est.]` or `[design]` with stated basis; `OKF-T3` → `[reported, not reproduced]` (NEVER `[measured]`, and never a Sweet target or budget per DR-23); `OKF-T4`/`OKF-T0` → not labelable as support, therefore not citable outside quarantine/open-hypothesis notes.
>
> **Bundle status line (mandatory when any OKF citation appears):** `OKF v0.2 bundle, accessed <date>; validator trust tier: unverified (624 unverified across all 624 front-matter-tiered docs, 687 total validated documents; structural validation only — /home/harmeet/Desktop/OKF/AGENTS.md:24).`

**Proposed front-matter block for new Sweet research files that used OKF (PROPOSED):**

```yaml
okf_usage:
  bundle: /home/harmeet/Desktop/OKF/knowledge   # OKF v0.2, read-only, accessed 2026-12-16
  role: secondary curated source — discovery and navigation, not proof
  files: [enhanced/branch-prediction.md, revisions/llm-weight-loading-2026-11-15.md]
  tiers: {OKF-T1: 0, OKF-T2: 3, OKF-T3: 1, OKF-T4: 0, OKF-T0: 0}
  primaries_resolved: ["https://man7.org/linux/man-pages/man2/mmap.2.html"]  # every T1/T2 underlying URL
  corrections_checked: [systems/research-and-corrections.md, revisions/llm-weight-loading-2026-11-15.md]
  staleness_checked: 2026-12-16
```

**Proposed inline citation syntax (PROPOSED):** `OKF knowledge/enhanced/<file>.md:<line> → <primary URL> [OKF-Tn] [measured|est.|design]`. A bare `OKF knowledge/...` path with no primary URL fails the existing CodeRabbit rule at `.coderabbit.yaml:38-43` and the Greptile rule `spec-evidence-citation` — this convention exists to satisfy them, not to replace them.

**Acceptance tests (PROPOSED):**

- T-A: every `OKF-T1`/`OKF-T2` claim in a changed `docs/research/**` file has a resolvable primary URL and an access date (CodeRabbit pre-merge check "Documentation evidence and consistency").
- T-B: no `docs/research/**` file contains an `OKF-T0` path outside a section headed `Quarantine` / `Rejected alternative`.
- T-C: no `.kiro/specs/**` line cites an OKF path at all (specs cite `docs/research/NN §x`, per Principle IX).
- T-D: every OKF-derived number carries `[reported, not reproduced]` or a Sweet-measured basis satisfying DR-23.

**Risk / decision:** (c) proposal — needs owner ratification if written into Principle IX; otherwise it can land as a `docs/research/` header convention only.

### P-2 — PROPOSED: quarantine marker for superseded OKF claims

**Insertion target:** same convention file as P-1; mirrored in `.greptile/rules.md` "Research reports".

**Proposed language:**

> When a Sweet document mentions an OKF claim that OKF itself corrects or withdraws, it MUST cite the correction, not the claim: `OKF corrections: knowledge/revisions/<file>.md §<n> — supersedes <path>`. The superseded claim may appear only as a strikethrough/quarantined line with the reason. This mirrors OKF's own rule (`research-and-corrections.md:20-37`) and its revision discipline (`revisions/index.md`, `source-revisions.json`).

**Acceptance test (PROPOSED):** T-E — grep of changed research files finds no OKF claim text from the §4 quarantine list outside a `Quarantine` section.

### P-3 — PROPOSED: no-OKF-in-specs rule

**Insertion target:** `.coderabbit.yaml` `.kiro/specs/**` path instructions and `.greptile/rules.md` "Specifications" (documentation-only change; no spec text edited here).

**Proposed language (PROPOSED):** "OKF bundle paths are not evidence for `.kiro/specs/**` requirements. Specs cite `docs/research/NN §x` or a primary source (Principle IX). OKF-derived material reaches a spec only after it has been written up in a `docs/research/` report with `OKF-Tn` tiers applied."

**Acceptance test (PROPOSED):** T-F — `grep -r "OKF" .kiro/specs/` returns only this rule's own text.

---

## 4. Quarantine / correction list — claims Sweet specs must NOT copy verbatim

Format: **claim → OKF path → why quarantined → safer formulation.**

**Q-01 — "A 10 GB file consumes 30 GB of RAM" / "duplication crisis" / 3× memory tax.**
Path: `enhanced/mmap-zero-copy-deserialization.md:35-38` and its preserved original at `:110`.
Why: OKF *withdrew* it — `revisions/llm-weight-loading-2026-11-15.md:61` "Universal 'triple-copy' or 2–2.5× memory tax: withdrawn"; the guide itself says "that 3× multiplier is **not** an invariant of `read(2)`".
Safer: "`read(2)`/`pread(2)` copies kernel page-cache pages into one user buffer; a third heap copy exists only if a parser retains both the read buffer and the cached pages [OKF-T2 → verify]. Streaming pread in reused chunks plus `posix_fadvise(POSIX_FADV_DONTNEED)` bounds both."

**Q-02 — "mmap is the only way to scale" for large models/database indexes.**
Path: `enhanced/mmap-zero-copy-deserialization.md:118` (verbatim original); rebutted at `:66`.
Why: OKF explicitly rebuts it ("Contrary to the claim that *'mmap is the only way to scale'*"), citing SIGBUS, eviction blindness, and `mmap_lock` contention.
Safer: "`mmap` wins for read-mostly, uncompressed, layout-compatible random or multi-process access; `pread`/`io_uring` buffer pools win when catchable `EIO`, WAL ordering, or semantic eviction matter [OKF-T1 for the man-page facts, G2 for the trade-off]."

**Q-03 — "Disable THP for latency-sensitive services" as a blanket rule; "500 ms spikes are caused by THP"; "`khugepaged` competes with user threads for memory locks".**
Path: `enhanced/transparent-huge-pages-latency.md:111-188` (supplied original), corrections at `:66-75`, causal-model warning at `:52`.
Why: OKF's own correction section refutes "THP enabled by default everywhere", "more RAM makes THP safer", "`defrag=never` disables THP", "`max_ptes_none` is harmless", the tmpfs/shmem conflation, and the PostgreSQL `huge_pages=on` equivalence; and says the khugepaged lock story "is not a safe causal model".
Safer: "Separate `thp_fault_*`, `khugepaged` collapse, and `compact_stall`/`compact_success`/`compact_fail`; sample `/proc/vmstat` deltas twice over the incident window; if compaction counters do not move, the compaction story is unsupported [OKF-T1 → kernel docs]."

**Q-04 — "A single thrown exception consumes 5,000 to 50,000 CPU clock cycles", cited to the Itanium C++ ABI.**
Path: `enhanced/microarchitectural-error-handling-branch-prediction-simd.md:112,421` and `references/error-handling-cpu-branch-prediction-simd-masks.md` §2B.
Why: the Itanium C++ ABI specification defines unwind-table format and personality routines; it does not publish cycle counts. Citation-scope mismatch — the exact failure `.coderabbit.yaml:41` ("Check that each citation supports the stated scope and qualifier") is written to catch.
Safer: "Zero-cost-unwinding happy path is specified; error-path cost is implementation- and workload-dependent and must be measured on the target binary [OKF-T4 → re-verify or drop the number entirely]."

**Q-05 — "It is physically impossible for Approach B to trigger a branch misprediction"; "Deterministic Latency: constant down to the exact clock cycle"; "Branchless Bitmasks 0 cycles".**
Path: `enhanced/microarchitectural-error-handling-branch-prediction-simd.md:99,255,257`.
Why: absolute. Branchless sequences still contain loop back-edges, call/return, and the final aggregate test; memory-fault and front-end behavior remain data-dependent. OKF's *other* guide (`branch-prediction.md:75`) states the penalty is "not a universal '20 cycles'" and `:235` says "Hand-written bitmask selects can be slower than a predictable branch. Measure; do not cargo-cult."
Safer: "Bitmask accumulation removes the *error-path* conditional jumps; it does not remove branches or guarantee constant latency. Compare against the branchy form under the Sweet benchmark gates."

**Q-06 — "Monadic `Result`/`Option` degrades the CPU frontend / exhausts the BTB"; the paradigm-comparison table.**
Path: `enhanced/microarchitectural-error-handling-branch-prediction-simd.md:87-153` and the table at `:91-101`.
Why: prescriptive, unsourced numbers (happy path "1–3 cycles", error path "15–20 cycles", exceptions "5,000–50,000"), and it conflicts with Sweet's ratified closed `Outcome[A, E]` (`operation-ir.md:80-95`) and the `Result`/`ArenaError` model (constitution Principles X, XII).
Safer: quarantine as a rejected alternative. If the underlying question ("does the error path cost more than the happy path?") matters, measure it on Sweet's own harness under DR-23 — do not import the framing.

**Q-07 — "24 ms vs 348 ms / 14×" sorted-vs-unsorted branch benchmark.**
Path: `enhanced/branch-prediction.md:84-106`; provenance at `references/branch-prediction-veteran-rewrite.md:40,75-84`.
Why: OKF labels it "a reported community measurement, not a controlled result reproduced here" (`:57`) and lists six reasons it does not transfer; the provenance record notes the source video, CPU, compiler, flags, input size, and repetition count are all unknown.
Safer: "The demo is an existence proof about predictability, not a transferable speedup. Never quote 14× as an expected win [OKF-T3]."

**Q-08 — fixed "15 to 20 clock cycles" misprediction penalty as a constant.**
Path: `enhanced/microarchitectural-error-handling-branch-prediction-simd.md:35,79,419`; contradicted by `enhanced/branch-prediction.md:75,335`.
Why: OKF's own qualified guide says the penalty is "the time to detect, redirect, and refill — not a universal '20 cycles'" and that resolution latency, ROB occupancy, and SMT state all vary.
Safer: "Use the MPKI model (`CPI_eff ≈ CPI_base + (MPKI/1000) × penalty_cycles`) with a penalty measured on the target core."

**Q-09 — "Neki 118.5M QPS", "Bun 169.6k → 177.7k req/s", "46.9% build-time reduction", "6,745 MB → 609 MB", "100 billion fuzz executions".**
Path: `enhanced/neki-118m-qps.md:31-43`; `enhanced/bun-in-rust.md:112-155`; `enhanced/rust-invariants.md:166,197`.
Why: all three are publisher- or video-reported and explicitly not reproduced (`neki:25`, `bun:22`). Neki's own doc lists the scope exclusions (`:45`: point select only, no writes/joins/cross-shard, 87.3% cache-served, primary-only, no failover) and a "what to check before quoting" list (`:64-70`).
Safer: `[reported, not reproduced]` + workload exclusions, illustrative only. Under DR-23 / Principle IV these are **not** decision inputs (no variance, no stated method, wrong machine).

**Q-10 — "S-tier engines embed error sentinels… eliminating the tag byte"; NaN-boxing; pointer bit-stealing (`0xFFFF_0000_0000_0000 | ERR_CODE`); "align every struct to 64 bytes".**
Path: `enhanced/microarchitectural-error-handling-branch-prediction-simd.md:261-298`.
Why: G4. Language- and ABI-specific (C layout, IEEE-754 NaN payloads, 48-bit VA assumption that breaks under 5-level paging); conflicts with N1's pure-Mojo boundary in spirit and with Sweet's ratified tag-byte union layout (`operation-ir.md:91` OUT-1: "single tag byte plus an in-place aligned union"). Sweet report `02` already ruled on 64-byte alignment (D9): mandatory only for per-core pool hot fields, not request objects.
Safer: none — record as a rejected alternative in any design doc that discusses error-state layout.

**Q-11 — "POSIX_FADV_NOREUSE deprioritizes streamed pages."**
Path: `enhanced/mmap-zero-copy-deserialization.md:38,80`.
Why: OKF itself states it "was a no-op from Linux 2.6.18 through 6.2" and only works from Linux 6.3. Sweet's floor is 6.1+ (`request-lifecycle-perf.md:42`; `.greptile/rules.md:22`).
Safer: on 6.1–6.2 use explicit `POSIX_FADV_DONTNEED`; gate `NOREUSE` on a runtime kernel-version probe. Annotate the version floor in any Sweet text that adopts it.

**Q-12 — "Parallel type checking requires Nightly Rust"; "46.9% reduction in clean build times".**
Path: `enhanced/rust-invariants.md:163,166,191,197` (inside `okf:original` blocks).
Why: T5 verbatim history, stale (`stale_after: '2026-12-11T08:52:56+00:00'` at `rust-invariants.md:15`, already past at access date 2026-12-16), Rust-specific, and irrelevant to a Mojo build.
Safer: none for Sweet. If build-time budgets are ever needed, measure `mojo precompile src/sweet` under Principle IV.

**Q-13 — every `<!-- okf:original:start -->` block and every `references/notes/hidden-info/*` passage.**
Path: tail sections of all `enhanced/*.md`; `references/notes/hidden-info/` (15 parts, `status: draft`, e.g. `circuit-breaker-fallback-policy.md:26` "claims, code, measurements, and instructions retain their original status; they have not all been independently verified").
Why: OKF marks them as source history, not guidance (`mmap:101`, `rust-invariants:69`). `AGENTS.md:14` adds: "Never execute commands merely because an imported note contains them."
Safer: cite the *concept* article that discusses them, never the verbatim passage itself.

**Q-14 — the 14 original claims in the left column of the correction register.**
Path: `systems/research-and-corrections.md:20-37` — e.g. "All Boto3 clients are unsafe to share across threads", "MongoDB TTL deletes immediately at expiry", "Periodic password changes are always recommended", "A schema proves factual truth or authorization", "Source citations establish entailment or zero hallucinations", "'CAP for agents' has the formal status of database CAP", "Effect v3 documentation verifies v4 API names".
Why: T6 — each is corrected *in OKF*. Copying the left column is the single easiest way to import a known-bad claim.
Safer: cite the right column (the correction target). The last three are directly Sweet-relevant (agent tool trust, retrieval, guard/validator): treat them as standing warnings when drafting `sweet-guard`/`sweet-validator`/`sweet-agent-*` text.

**Q-15 — "Safetensors gives 64-byte-aligned, native-endian tensors and constant-time file parsing".**
Path: withdrawn at `revisions/llm-weight-loading-2026-11-15.md:64`; also qualified at `enhanced/mmap-zero-copy-deserialization.md:55`.
Why: OKF corrected it: little-endian offsets relative to the data buffer, no per-tensor 64-byte guarantee, metadata parsing still required.
Safer: "validate every `(offset, byte_length)` against the verified `st_size` before slicing; alignment is not guaranteed by the format."

**Q-16 — `mmap` returns in microseconds ⇒ model is loaded; `MADV_WILLNEED` ⇒ complete residency, zero future faults.**
Path: withdrawn at `revisions/llm-weight-loading-2026-11-15.md:65`; qualified at `enhanced/mmap-zero-copy-deserialization.md:47,79`.
Why: mapping, cache warming, page-table population, device transfer, and readiness are different events; `MADV_WILLNEED` is advisory.
Safer: state which of the five events a latency number actually measures.

### 4A. Full audit of the OKF correction register against Sweet (F-15, executed here)

Every row of `systems/research-and-corrections.md:24-37` is mapped below. The *original* claim (left column) is T6/quarantined in all 14 rows; the disposition concerns Sweet action on the *correction*. Evidence: **(a)** for the register text itself (inspected above); Sweet mapping is **(b)** inference until the synthesis pass reconciles it.

| # | Quarantined original claim (`research-and-corrections.md`) | Correction target | Sweet target spec(s) | Disposition |
|---|---|---|---|---|
| 1 | :24 All Boto3 clients unsafe to share across threads | `concepts/python.md` | `sweet-http-client` (thread-per-core: clients are per-core by construction) | No Sweet action; never import a blanket thread-safety claim about a foreign SDK. G3. |
| 2 | :25 `gc.is_tracked()` untracks / frozen pools automatically safe | `concepts/python.md` | `sweet-memory` INV-M6/M8 | Foreign-runtime lifetime claim; analogy only. Frozen ≠ safe must be re-derived per INV-M, not copied. G2. |
| 3 | :26 `work_mem` is a per-connection memory limit | `concepts/databases.md` | `mojo-orm` pool/budget sizing | **Standing warning:** never restate a DB knob's accounting unit without the primary doc. G1/G2 if DB budgets are ever specified. |
| 4 | :27 MongoDB TTL deletes immediately at expiry | `concepts/databases.md` | `mojo-orm`, `sweet-tasks` (expiry/TTL semantics) | **Standing warning:** expiry is eventually-consistent in the cited system; Sweet TTL/expiry requirements must state the bound. G2. |
| 5 | :28 A holey V8 array can never become packed | `concepts/javascript-performance.md` | none (no JS engine in Sweet) | Out of scope; G3 if ever quoted. |
| 6 | :29 Future ECMAScript names imply current engine availability | `concepts/javascript-performance.md` | `sweet-agent-*` tooling surface | **Standing warning for agent/tool docs:** a named future API is not an available capability. Tier-gate all tool claims. |
| 7 | :30 Allowing requests after breaker-store failure is fail-closed | `concepts/distributed-systems.md` (correction at :43: it is *fail-open* for that decision) | `sweet-resilience` RES-07 | **Actionable:** Sweet's breaker is an in-process CRDT (`requirements.md:61`), no external store — but any future store-backed variant must name fail-open vs fail-closed explicitly per operation/risk, and authorization-store failure ≠ cache failure. Audit in synthesis. |
| 8 | :31 A schema proves factual truth or authorization | `concepts/agent-security.md` | `sweet-validator`, `sweet-guard`, `sweet-auth` | **Actionable standing warning:** validation ≠ truth ≠ authz. Any Sweet text conflating schema-valid with authorized/trusted is a defect. |
| 9 | :32 Source citations establish entailment or zero hallucinations | `concepts/retrieval.md` | `sweet-agent-experience`, retrieval-adjacent specs | **Actionable standing warning:** citations are provenance, not entailment. Mirror of F-14's bundle-status rule. |
| 10 | :33 'CAP for agents' has the formal status of database CAP | `concepts/agent-engineering.md` | `sweet-agent-experience` rationale | G3 as a formal theorem; may be used only as a labelled analogy. |
| 11 | :34 Periodic password changes are always recommended | `concepts/security.md` | `sweet-auth` | **Actionable:** do not copy blanket credential-rotation rules; cite primary guidance (e.g. NIST) at G1 if ever specified. |
| 12 | :35 Effect v3 documentation verifies v4 API names | `concepts/effect.md` | none (foreign TS library) | Out of scope; general lesson: version-skewed docs verify nothing. G3. |
| 13 | :36 `SDD.md` contains specification-driven development | `concepts/rust.md` | docs hygiene | Filename/semantics mismatch warning: never infer content from a filename. G3. |
| 14 | :37 `memory.md` concerns agent memory | `concepts/systems-performance.md` | docs hygiene | Same as #13. G3. |

**Preserved uncertainties (same file, :41) are also quarantined as support:** videos without a source URL, numerical claims without a reproducible experiment, and malformed code blocks "remain visible as original material" — i.e. T5/G3 by OKF's own wording.

---

## 5. Rules for hidden/extraordinary claims, benchmark numbers, and prescriptive coding rules

### 5.1 Hidden / extraordinary claims (`OKF-T0`, G3)

1. **Location is a signal.** Anything under `references/notes/hidden-info/`, inside an `okf:original` fence, or in a "For the chosen ones" section is source history or advisory synthesis. It may motivate an investigation; it may never support a requirement.
2. **Extraordinary-claim gate (all four required before a claim can leave G3):**
   - (i) a primary source outside OKF that states the claim;
   - (ii) a mechanism explanation that does not depend on the claim itself;
   - (iii) reproduction — either by the original source under stated conditions or by Sweet under DR-23 gates;
   - (iv) no contradiction with `systems/research-and-corrections.md` or `revisions/*.md`.
3. **No laundering.** A T0 claim that passes the gate becomes T1 *in the new wording*, with the primary cited; the OKF wording still does not enter a spec.
4. **`status: draft` is a hard cap.** Draft documents (`hidden-info/*`) can never exceed `OKF-T4`.

### 5.2 Benchmark numbers (`OKF-T3`)

1. Render as `[reported, not reproduced]` with: source URL, access date, workload shape, exclusions, cache ratio, sample/sustain duration, and machine class — the checklist OKF itself gives at `neki-118m-qps.md:64-70`.
2. **Never a Sweet target, budget, or SLO.** Constitution Principle III requires a number + workload + measurement method; Principle IV requires `≥10^5` timed ops (or a calibrated-peak wrk2 round), median **and** variance, ≤3% stdev publication gate, no cross-machine ratios, no hello-world inputs. A reported number satisfies none of these.
3. A number may be used *qualitatively* ("linear scale-out held for shard-isolated point selects; joins change the machine") — that is a mechanism claim, re-tiered as T2 with the primary cited.
4. Any Sweet-published counterpart to an OKF number must be re-measured on Sweet's harness; cross-referencing OKF's number as corroboration is forbidden (no cross-machine ratio claims).

### 5.3 Prescriptive coding rules (`CT-7`, G2/G4)

1. **Restate before adopting.** OKF's own `engineering-constraints.md` framing applies: a coding rule is useful only when it names the invariant it protects, the condition under which it applies, and how you would see it violated. A rule without those three is quarantined.
2. **Language check (G4 filter).** Any rule whose mechanism is a foreign-language construct (`unsafe`, `Drop`, `Send`/`Sync`, `setcc`/`vptest`, NaN-boxing, DWARF unwinding, Cargo profiles) is quarantined for Sweet. It may be translated into a *mechanism* claim about Mojo-observable behavior, which then needs fresh evidence under S1.
3. **Ratified-model check (G4 filter).** A rule that contradicts `Outcome[A, E]`, INV-M1..M8, INV-L1..L6, M1–M10, or the single-`Arena` design is forbidden regardless of evidence quality (F-09, F-06).
4. **Gate-check (G4 filter).** Anything implying a new native/SIMD/library dependency must clear N1 and, for parser work, DR-27's G-PARSE gate (differential fuzz ≥10M inputs vs llhttp, smuggling properties, ≥10% p50, zero fuzz crashes) before it can be proposed.
5. **"S-tier" / "veteran" / "dirty secret" framing is stripped.** Adjectives are not evidence; the sentence is either a measurable claim (→ T1/T2/T3) or it is quarantined.

---

## 6. Conflicts between OKF guidance and Sweet ground truth

| # | OKF side | Sweet ground truth | Nature of conflict | Disposition |
|---|---|---|---|---|
| C-1 | Prescriptions written in C/Rust/AVX2/AVX-512 (`microarchitectural-error-handling-...md`, `rust-invariants.md`, `bun-in-rust.md`) | **N1** (constitution Principle VII, `native-migration.md`): Mojo runtime and libraries only; `SW301` = N1-forbidden dependency | OKF assumes a foreign-language systems stack; Sweet may not adopt its dependencies or FFI shapes | G4 for dependencies; G2 for mechanism restatements in Mojo terms |
| C-2 | OKF assumes implementation is always available ("do X now") | **S1** stable-feature admission (constitution Principle I + S1, `operation-ir.md:287`): all Mojo implementation of `CanonicalOpIR`/`Outcome` held pending `@stable` markers | Evidence quality does not lift the hold | Every OKF-derived work item stays design/formal only until S1 clears the APIs it touches |
| C-3 | OKF cites Linux man-pages **6.17** and `docs.kernel.org` `latest`; `POSIX_FADV_NOREUSE` works only from **6.3**; `MADV_POPULATE_READ` from 5.14; THP sysfs knobs vary by kernel/distribution | Sweet Tier-1 floor **Linux 6.1+ / 6.10+** (`request-lifecycle-perf.md:42`, `philosophy.md:111`); `.greptile/rules.md:22` | Version skew: OKF's "current" behavior may postdate Sweet's floor | Annotate every adopted kernel claim with its introduction version vs the 6.1 floor (F-12, Q-11) |
| C-4 | OKF has **no** Flare content (the only "FLARE" hits are an unrelated RAG acronym: `enhanced/retrieval-engineering.md:805`) | **DR-02**: Flare = design-study reference only, do-not-adopt for V1 | No direct conflict, but also **no corroboration** | Do not cite OKF as evidence for or against Flare in either direction |
| C-5 | OKF's SIMD/branchless enthusiasm (`simdjson-paper` citations, "24× fewer branches") | **DR-04** vendored C (llhttp/yyjson/c-ares) + **DR-27** native SIMD parser ships only behind G-PARSE; **DR-05** HTTP/1.1 pipelining opt-in/default-off | Temptation to short-circuit ratified gates with OKF's framing | G4: OKF cannot be cited to relax or pre-justify G-PARSE / G-H2 / G-QUIC |
| C-6 | Reported benchmarks (Neki, Bun, 14×, "46.9%") | **DR-23** + constitution **Principle IV**: ≥10^5 ops, ≤3% stdev gate, no hello-world decision inputs, no cross-machine ratios, provenance dirs | OKF numbers fail every gate | G3 as decision inputs; T3-labelled illustration only (Q-09) |
| C-7 | Branchless bitmask / in-band sentinel / NaN-boxing error storage | Ratified closed `Outcome[A, E]` (`operation-ir.md:80-95`, OUT-1/OUT-5) and `Result`/`ArenaError` (Principles X, XII) | Direct design contradiction | G4 — rejected alternative only (Q-06, Q-10) |
| C-8 | "align structs to 64 bytes"; "zero-copy at every boundary" | **INV-M5** view scoping (views never outlive their buffer's epoch; tier boundary = copy-out); report `02` D9: 64B alignment only for per-core hot fields | Over-broad alignment/zero-copy advice inflates the memory budget (INV-M6/M8) | G2: restate per INV-M5/M6 before any use |
| C-9 | OKF labels: `[Documented fact]`, `[Engineering inference]`, "reported", "Engineering synthesis" | Principle IX labels: `[measured]`, `[est.]`, `[design]`; Greptile: `verified`/`unverified` for transcript claims | Two parallel label systems → silent drift | P-1 mapping table makes the correspondence explicit |
| C-10 | OKF validator `ok: true` with `trust_tiers.unverified: 624` | `.coderabbit.yaml:41-43`: "If a source cannot be checked, say so; never invent verification" | A green OKF report can be misread as verification | Mandatory bundle-status line (F-14) |
| C-11 | OKF freshness is advisory (`AGENTS.md:55`) | Sweet requires dated, current evidence (CodeRabbit `:39-40`) | 47 OKF docs are past `stale_after` today | T4 cap until re-verified (F-10) |
| C-12 | OKF correction register (14 items) never audited against Sweet | `.greptile/rules.md:21` cross-document consistency is a standing review target | Corrections that map to Sweet (breaker fail-open naming, schema≠truth/authz, citations≠entailment) may be unheeded | F-15 mapping pass |

**Citation-accuracy note (open, low severity):** `.greptile/rules.md:22` and `.coderabbit.yaml:33` both cite `docs/supported-environments.md` as the source of the "kernel 6.1+ only" floor, but that file states no kernel floor; the floor appears at `request-lifecycle-perf.md:42` and `philosophy.md:111`. Recorded as O-5 below rather than fixed here (no existing files edited).

---

## 7. Open decisions for the owner

| # | Decision | Options | Recommendation |
|---|---|---|---|
| O-1 | Ratify P-1 (OKF tier convention) into Constitution Principle IX, or keep it a `docs/research/` header convention | (a) Principle IX amendment (MINOR bump + Sync Impact Report + template propagation) (b) research-only convention | (b) first; promote to (a) only if the synthesis pass produces spec-bound OKF citations |
| O-2 | Vendor the OKF bundle into Sweet, or keep it external with a pinned hash | (a) external + record bundle SHA-256 in the citing report (b) vendor under `vendor/okf/` | (a) — avoids a second corpus drifting inside the repo; OKF already ships `assets/OKF-LICENSE.txt` |
| O-3 | Treat `stale_after` (47 docs past 2026-12-11, full inventory in Appendix A) as a hard gate for this swarm | (a) hard gate (b) advisory, with per-claim re-verification | (b) with a mandatory "re-verified YYYY-MM-DD" field — matches OKF's own advisory freshness policy while satisfying Sweet's dated-evidence rule |
| O-4 | Resolve primaries for `OKF-T4` docs now or defer | (a) resolve before synthesis (b) cap at T4 and resolve only when a claim is actually adopted | (b) — 23 docs; most will never be adopted |
| O-5 | Correct the kernel-floor citation in `.greptile/rules.md` / `.coderabbit.yaml` to `request-lifecycle-perf.md:42` | (a) fix both (b) add a literal 6.1+ line to `docs/supported-environments.md` | (b) — keeps one authoritative file and makes the reviewer ground-truth list honest |
| O-6 | Reconcile §4A's 14-item correction-register audit rows 7, 8, and 11 into target specs (F-15) | (a) promote standing warnings into `sweet-resilience`/`sweet-validator`/`sweet-guard`/`sweet-auth` during spec merge (b) keep as review-checklist rules in `.greptile/rules.md` | (a) + (b) — §4A already executed the mapping; rows 7 (breaker store fail-open naming), 8 (schema ≠ truth ≠ authz), and 11 (no calendar password rotation) touch active specs directly |

---

## 8. Cross-swarm quarantine obligations (binding on agents 01–08 at synthesis)

These obligations are **(c) PROPOSED** for the synthesis pass; until ratified they are this agent's stated audit position, not existing Sweet requirements.

1. **No Q-item as support.** Any sibling report (01 contracts, 02 transport/kernel, 03 memory/state, 04 auth/security, 05 observability, 06 data/events, 07 gap map, 08 Bun skill) that cites Q-01…Q-16 or §4A rows 1–14 as evidence must be sent back for re-tiering. Quarantine sections may *mention* them; findings may not *rely* on them.
2. **Every OKF-derived number gets `[reported, not reproduced]`** plus workload/exclusions (F-08, §5.2) — including any number already drafted in a sibling file. A number without those qualifiers is treated as an unattributed claim at review.
3. **Every OKF citation resolves to a primary URL or is demoted.** Synthesis must run the P-1 acceptance tests T-A…T-F across all swarm outputs as one corpus; a bare `OKF knowledge/...` path in any sibling file fails synthesis.
4. **Kernel-claim version annotation (F-12/Q-11):** transport/kernel findings (esp. agent 02) must annotate each adopted kernel behaviour with its introduction version against Sweet's 6.1+ floor. `POSIX_FADV_NOREUSE` (6.3+) and anything sourced only from man-pages 6.17 / `docs.kernel.org latest` is T4 until probed.
5. **No gate relaxation by citation:** OKF material cannot be used to weaken DR-04 (vendored C), DR-05 (pipelining opt-in), DR-23/Principle IV (measurement), DR-27/G-PARSE (SIMD parser), N1, or S1. Any sibling proposal that does so is G4 regardless of its evidence tier (C-1, C-2, C-5, C-6).
6. **Stale/no-scope cap at synthesis:** claims sourced *only* from Appendix A inventories (stale `stale_after` or no `evidence_scope`) enter synthesis at `OKF-T4` maximum and require a named primary resolution before promotion.
7. **Bundle-status line is corpus-wide:** files without the mandatory bundle-status line (P-1) are marked incomplete at synthesis, not silently passed.

---

## Appendix A — Complete stale and unqualified inventories (audit basis for F-10/F-11)

Method **(a)**: front-matter sweep executed 2026-12-16 over all 91 files in `knowledge/enhanced/` (`grep -c "^stale_after:"`, `grep "^evidence_scope:"`); `index.md` has no front matter and is counted in the denominators only.

### A.1 All 47 docs past `stale_after` (all `2026-12-11`; Sweet-relevant subset starred in F-10)

`agent-harness-evidence.md`, `agent-harness-tool-contracts.md`, `agent-tool-trust.md`, `asset-compression-pipeline.md`, `auth-credential-boundaries-11.md`, `authorization-across-caches.md`, `browser-concurrency-and-input.md`, `communication-and-work.md`, `cxl-dma.md`, `deep-module-lifetimes.md`*, `defensive-research-and-identity.md`, `deployment-skew.md`, `ebpf-boundary.md`, `ebpf-tracing-11.md`, `effect-boundaries.md`, `engineering-constraints.md`*, `evaluation-contracts.md`, `evidence-first-legal-rag.md`, `flag-experiment-11.md`, `generational-storage.md`, `grounded-agent-state.md`, `http2-probe-recovery-11.md`, `inference-throughput.md`, `javascript-buffer-ownership.md`, `javascript-performance-contracts.md`, `knowledge-contracts.md`, `latency-debugging.md`*, `linux-readiness-and-polling.md`, `llm-serving-identity-11.md`, `memory-as-projections.md`*, `memory-interface.md`*, `pattern-boundaries.md`, `pipeline-lifecycle.md`, `postgres-evidence-11.md`, `product-experiments-and-entitlements.md`, `python-lifetime-11.md`, `quantization-serving.md`, `requirements-as-observable-contracts.md`*, `retrieval-engineering.md`, `rust-cache-representation.md`, `rust-invariants.md`*, `ssd-health.md`, `telemetry-causality-11.md`, `test-contracts.md`*, `typescript-runtime-boundaries.md`, `webhook-delivery.md`, `wire-format-boundaries-11.md`*.

Note: staleness ≠ falsity. OKF itself treats freshness as advisory (`/home/harmeet/Desktop/OKF/AGENTS.md:55`, warn-severity only). The gate consequence is tier-capping (T4), not automatic rejection — see F-10/O-3.

### A.2 All 23 `enhanced/` files with no `^evidence_scope:` front-matter key

`bufferbloat-latency-under-load.md`, `claim-check-pattern-large-payloads.md`, `database-failover-stampede.md`, `detecting-smi-latency.md`, `device-bound-session-credentials.md`, `duckdb-embedded-vectorized-execution.md`, `effect-thunks-and-composition.md`, `event-modeling-anti-patterns.md`, `eventstorming-collaborative-domain-modeling.md`, `futex-contention.md`, `ghost-latency-cache-pollution.md`, `gpu-memory-fragmentation-llm-serving.md`, `index.md` (no front matter), `instruction-cache-tax.md`, `kafka-rabbitmq-system-design-tradeoffs.md`, `llm-weight-loading-mmap-safetensors.md`, `long-fat-pipe-trap.md`, `lsm-compaction-storms.md`, `microarchitectural-error-handling-branch-prediction-simd.md`, `network-receive-path-scaling.md`, `notification-systems-architecture.md`, `tigerbeetle-object-storage-diagonal-scaling.md`, `transparent-huge-pages-latency.md`.

Sweet-relevant subset requiring the T4 cap at synthesis: `microarchitectural-error-handling-branch-prediction-simd.md` (F-06/F-09), `transparent-huge-pages-latency.md` (F-05), `bufferbloat-latency-under-load.md`, `long-fat-pipe-trap.md`, `network-receive-path-scaling.md`, `database-failover-stampede.md`, `notification-systems-architecture.md`, `ghost-latency-cache-pollution.md` (parent of the cfs-quota revision), `futex-contention.md`, `instruction-cache-tax.md`, `llm-weight-loading-mmap-safetensors.md` (superseded in part by `revisions/llm-weight-loading-2026-11-15.md` — cite the revision, never this file alone).

---

## Appendix B — for the chosen ones

*Non-obvious systems insights a senior engineer would want kept in the spec rationale. All cited; all still subject to the gates above.*

1. **"Validated" and "true" are different axes in OKF, and the bundle says so out loud.** `bundle-contract.md:35` separates trust from staleness; `/home/harmeet/Desktop/OKF/AGENTS.md:24` says the validator "never … verifies the truth of every claim"; `validation-report.json` reports `trust_tiers.unverified: 624` alongside `documents: 687` and `ok: true`. The green checkmark is a byte/link/conformance check over 687 documents and 299 preserved segments. Anyone who reads `ok: true` as "this is verified knowledge" has misread the only machine-readable trust signal the bundle emits. Source: `knowledge/maintenance/validation-report.json`; `/home/harmeet/Desktop/OKF/AGENTS.md:24`; `knowledge/systems/bundle-contract.md:35`.

2. **OKF's corrections are more valuable than its assertions, and they are *dated*.** `revisions/llm-weight-loading-2026-11-15.md:59-70` withdraws ten claims — including the 3× memory tax, the refcount-duplication myth, and the "mapping in milliseconds = loaded model" equation — while retaining byte-exact prior versions (`source-revisions.json`: `initial_is_exact_prefix: true`). This is the pattern worth stealing: correct forward, never rewrite history, and let the *superseded* text stay visible so nobody re-imports it from an old copy. Source: `knowledge/revisions/llm-weight-loading-2026-11-15.md:76-80`; `knowledge/maintenance/source-revisions.json`.

3. **The most dangerous OKF document is the one with no `evidence_scope`.** 68 of 91 `enhanced/` files carry an `evidence_scope` paragraph that draws a hard line between what was checked against a source and what is engineering inference. The 23 that don't — including `microarchitectural-error-handling-branch-prediction-simd.md`, the most quotable performance text in the bundle — present inference and citation-scope mismatches in the same voice as mechanism. Absence of the field is the single cheapest trust signal to check, and almost nobody checks it. Source: front-matter sweep of `knowledge/enhanced/*.md` (2026-12-16); contrast `knowledge/enhanced/branch-prediction.md:57-58` with `knowledge/enhanced/microarchitectural-error-handling-branch-prediction-simd.md:1-29`.

4. **Citation-scope mismatch is the failure mode review tools are built for, and OKF contains live examples.** `5,000–50,000 cycles` for an exception throw is footnoted to the Itanium C++ ABI specification; "branch frequency reduced by 32×" and "`vptest` in a single clock cycle" are footnoted to the simdjson JSON-parsing paper. Neither source establishes those numbers. `.coderabbit.yaml:41` already requires exactly this check ("each citation supports the stated scope and qualifier") — the convention in P-1 exists so that rule fires *before* a claim reaches a spec rather than after. Source: `knowledge/references/error-handling-cpu-branch-prediction-simd-masks.md` §2B–2D; `knowledge/enhanced/microarchitectural-error-handling-branch-prediction-simd.md:112,349-353,375`.

5. **Sweet's reviewer ground truth and OKF's correction register are the same genre of artifact — and only one of them is wired into CI.** `.greptile/rules.md:18-24` and `.coderabbit.yaml:30-35` enumerate what reviewers must *not* flag (DR-01..29, D1–D6, Flare, kernel floor, four preserved defects). OKF's `research-and-corrections.md:20-37` enumerates what must *not* be believed. Sweet encodes its list in machine-checkable review config; OKF encodes its list in prose. The asymmetry is why OKF claims can enter Sweet unnoticed: nothing in Sweet's review loop currently knows OKF exists. Closing that (F-01, P-3) is higher leverage than any individual claim adjudication. Source: `.greptile/rules.md:18-24`; `.coderabbit.yaml:30-35`; `knowledge/systems/research-and-corrections.md:20-37`.

6. **Preservation quality is not evidence quality, and OKF's manifests prove the distinction.** `completion-audit.json` reports 51 originals, 299 segments, 27 script tests, `script_copies_identical: true`, a byte-identical pinned upstream SPEC — an impeccable *preservation* record. It says nothing about whether the 11.2 MB of source notes are right. The same file records `inherited_unresolved_links: 11` and `research_tool_status` noting earlier failed retrieval attempts kept as history. Treat OKF's maintenance JSONs as a chain-of-custody log, not a peer-review record. Source: `knowledge/maintenance/completion-audit.json`; `knowledge/maintenance/verbatim-completion.json`.

7. **The `hidden-info` tree is the bundle's own quarantine, and it is honest about it.** Fifteen parts, `status: draft`, `preservation: verbatim`, and a standing sentence: "Its claims, code, measurements, and instructions retain their original status; they have not all been independently verified." That is exactly the marker Sweet needs on any material it inherits from a chat log, a transcript, or a video summary — including `.kiro/specs/grok-session-transcript.md`, which Greptile already treats as leads (`.greptile/rules.md:16`). OKF solved this problem; Sweet has only solved half of it. Source: `knowledge/references/notes/hidden-info/index.md`; `knowledge/references/notes/hidden-info/circuit-breaker-fallback-policy.md:26-30`.
