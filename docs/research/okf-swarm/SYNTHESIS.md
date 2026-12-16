---
type: Research findings
title: OKF -> Sweet synthesis — consolidated spec deltas, candidate specs, and adoption gates
description: "Synthesis of the 9-agent OKF swarm (01-09): reconciled overlaps, ranked P0 amendments, draft candidate specs (sweet-webhooks, sweet-events, sweet-tenancy), evidence gates, and the master open-decision list. All IDs PROPOSED."
tags: [okf-swarm, synthesis, spec-deltas, sweet-webhooks, sweet-events, sweet-tenancy]
generated:
  by: "opencode/muse-ember-1.1-free (parent synthesis)"
  at: "2026-12-16"
status: draft-for-owner-review
okf_usage:
  bundle: /home/harmeet/Desktop/OKF/knowledge   # OKF v0.2, read-only, accessed 2026-12-16
  role: secondary curated source — discovery and navigation, not proof
  tiers: {OKF-T1: 0, OKF-T2: majority of swarm citations, OKF-T3: Bun/Neki numbers only, OKF-T4: stale/no-evidence_scope docs flagged per report, OKF-T0: quarantined verbatim originals}
  corrections_checked: [systems/research-and-corrections.md, revisions/cfs-quota-throttling-2026-11-05.md, revisions/llm-weight-loading-2026-11-15.md]
  bundle_status: "OKF v0.2 bundle, accessed 2026-12-16; validator trust tier: unverified (624 unverified across all 624 front-matter-tiered docs, 687 total validated documents; structural validation only — /home/harmeet/Desktop/OKF/AGENTS.md:24)"
---

# Synthesis — OKF swarm → Sweet spec deltas and candidate specs

> Research synthesis only. No existing Sweet spec was edited by the swarm. Every ID
> below is **PROPOSED** and must be reconciled with its owning spec before adoption.
> Promotion rule (per 09): OKF is a lead, not proof — a claim enters a `.kiro/specs/`
> file only after [OKF-T1/T2](09-evidence-quarantine-mimo.md) write-up in `docs/research/`
> with the primary source resolved. S1 hold applies throughout: spec text, not licence
> to implement.

## Swarm inventory and verdict totals

| Agent | File | Findings | ADOPT | AMEND | NEW-SPEC | REJECT | OPEN |
|---|---|---:|---:|---:|---:|---:|---:|
| 01 contracts/tests | `01-contracts-and-tests-deepseek.md` | 20 | 6 | 11 | 1 | – | 2 |
| 02 transport/kernel | `02-transport-kernel-ember.md` | 15 | 0 | 11 | 1 | 1 | 2 |
| 03 memory/state | `03-memory-state-pipelines-mimo.md` | 20 | 4 | 10 | 0 | 2 | 4 |
| 04 auth/security | `04-auth-security-deepseek.md` | 16 | 3 | 9 | 3 | – | 1 |
| 05 observability/failures | `05-observability-failures-ember.md` | 11 | 0 | 8 | 2 | – | 1 |
| 06 data/events | `06-data-events-migrations-mimo.md` | 15 | 1 | 5 | 3 | 3 | 3 |
| 07 gap map | `07-gap-map-new-specs-deepseek.md` | 21 | 3 | 7 | 5 | 3 | 3 |
| 09 evidence quarantine | `09-evidence-quarantine-mimo.md` | 16 | 2 | 3 | 0 | 6 | 5 |
| **Total (excl. 08 Bun skill)** | | **134** | **19** | **64** | **15** | **15** | **21** |

Quarantine items (separate from REJECT counts): 01×8, 02×14, 03×7, 04×7, 05×12,
06×4 (plus 3 REJECT rows = R-1…R-7), 07×3 (plus 3 REJECT rows), 09 Q-01…Q-16. Agent 08 delivered the reusable skill
at `.agents/skills/bun-rust-rewrite/` (+ enriched loop/verification specifics after
the parent's audit). The reusable loop itself is implemented at
`tools/scripts/spec_loop.py` (see `LOOP.md`).

## Overlap reconciliation (where agents collided, what survives)

| Topic | Agents | Reconciled disposition |
|---|---|---|
| Provider webhooks: durable inbox, raw-verify, signing, retries | 05 F-OBS-06 (WH-01…07), 06 F-03, 07 F-01/F-21 (WH-01…08) | **One candidate spec `sweet-webhooks`** (draft in `drafts/sweet-webhooks.md`, WH-01…10). 05 owns inbox/ack atomicity + two-write trap; 07 owns outbound delivery/signing/rotation; 06 owns failure sequences. ID collision resolved there (entitlement state machine = WH-09, observability = WH-10, after 07's redirect/signing rules WH-07/08). |
| Integration events + transactional outbox + relay + inbox | 06 F-01/F-02 (EVT-*, OBX-*), 07 F-02 (EV-*) | **One candidate spec `sweet-events`** (draft in `drafts/sweet-events.md`), keeping 06's EVT/OBX namespaces. 07's EV-* folded in (relay lease/fencing = OBX-03). |
| Tenant isolation cross-cutting | 04 F-03/F-16, 07 F-03 (TEN-*) | **One candidate `sweet-tenancy`** (draft in `drafts/sweet-tenancy.md`) + AUTH-21 background-identity amendment in `sweet-auth`/`sweet-tasks`. |
| Deployment skew / rollouts / wire compat | 05 F-OBS-04, 06 F-04/F-06 (SW215, Req 67), 07 F-05/F-08 (CMP-*) | **No new package initially**: amendments to `sweet-lifecycle` (skew window, expand→observe→contract), `sweet-api-framework` Req 23, `mojo-orm` Req 67 (expand-contract phasing), freeze gate SW215. Standalone `sweet-compat` only if owner wants policy+fixtures homed separately (07's CMP-* kept as the fallback shape). |
| Loaded latency / standing queues | 02 T03 (`sweet-loaded-latency`) | Candidate spec, P0 measurement obligation; interim home `sweet-server` Req 13. No draft yet — needs owner decision on package vs Req-13 extension (02 OPEN). |
| Experiments / flags | 05 F-OBS-09 (FX-*), 07 F-20 | Deferred P3. Telemetry-only slice possible in `sweet-observability`; scope decision OPEN-D3 (05). |
| Notifications | 05 F-OBS-11, 07 F-04/F-19 | Deferred P1/P2. Requirements belong atop `sweet-tasks`/`sweet-resilience` first (aging, TTL-at-dispatch, AIMD outbound limiter); `sweet-notify` package only if primitives prove insufficient. |
| DBSC / WebAuthn / MCP tool gateway | 04 F-06/F-07/F-12 | OPEN product-scope decisions (owner). No drafts until scope is settled (04 open decisions 3). |
| THP / dTLB claim | 02 T12, 03 F-03-06 | One obligation: prove slab backing (E8) or restate the design claim. Blocks freezing `sweet-memory/design.md` dTLB paragraph. |
| Cancellation completeness + oldest-age | 03 P7/P8 | Amendments (scheduler/tasks/state metrics + properties). No overlap. |

## Ranked P0 amendments (exact insertion targets; all PROPOSED)

Ordered by leverage × blast radius. Full requirement text lives in the cited agent file.

1. **Criteria digest + requirement→test trace** (01 P2): `sweet-verification` V-SPEC-01…03 —
   a criterion-wording change must invalidate prior evidence even if code bytes are
   unchanged. Cheapest rigor upgrade with widest reach.
2. **Req 21 contract-gated, not coverage-gated** (01 P3): `sweet-api-framework`
   Req 21.8–21.12; demote 21.5/21.6 coverage % to reporting (owner decision O3).
3. **Zero-copy boundary contract** (02 T01/T02): `sweet-memory` Req 4 criteria 7–9 +
   boundary matrix; per-mechanism owner/reuse-event/fallback/loopback rules;
   outstanding-byte caps. Replaces the bare ≥4 KiB `[design]` threshold.
4. **Tier-1 io_uring mediation gate** (02 T05): `sweet-server` Req 13.2 + execution-model —
   probe must record policy visibility (`io_uring_disabled`, seccomp/LSM facts; note
   inherited per-task cBPF filters are 2026 mainline post-6.19, not on Sweet's 6.1+ floor),
   not only kernel features.
5. **THP/dTLB claim proof** (03 P5/E8): `sweet-memory/design.md` — E8 per-VMA
   `AnonHugePages` sampling in `/proc/<pid>/smaps` across warmup+load windows (with
   `/proc/vmstat` deltas as supporting evidence) or restate as 4 KiB coverage. Also 02 T11
   evidence gate on `.text.sweet.hot` packing claims.
6. **ZII invariant INV-M9 + zero-state fuzz P-M13** (03 P1): `sweet-memory/design.md`
   invariants/properties (after INV-M1…M8 and P-M1…M12). Zero = invalid, already practiced,
   never stated.
7. **Cancellation completeness P-S11 + `*_oldest_age_ms`** (03 P7/P8): `sweet-scheduler`
   Property 11 (after Property 10); metrics in scheduler Req 10.3 / tasks / state. Makes
   unreachable Abort routes visible.
8. **Background execution identity AUTH-21** (04 P-03): `sweet-auth` + scheduler/tasks —
   typed `(tenant, principal, auth_scheme, auth_ver, correlation_id)` envelope, re-authorize
   at fire time against a fresh snapshot + current revocation watermark within `max_stale`
   (`AtLeast(enqueue_ver)` alone can resurrect post-enqueue revocations), fail closed.
9. **Cache authorization binding AUTH-19 / INV-AUTH-19** (04 P-01): `sweet-auth` new §8.8
   (after §8.7) — cached artifacts keyed by decision inputs; permission change fails the hit.
10. **Role/scope watermark AUTH-20 / INV-AUTH-20** (04 P-02): role/membership change advances
    `auth_ver` so Phase-1 bitsets fail closed within the revocation bound, not at token `exp`.
11. **GOAWAY uncertainty handoff + failover admission ramping** (05 F-OBS-05/07):
    `sweet-resilience` RES-03-G (`RES-C1`, extending existing `sweet-http2` Req 9.5 and
    `sweet-http-client` CLI-03.4 `> last_stream_id` retry) + RES-13 (`RES-C2`) +
    `sweet-lifecycle` Req 8.13 (`LC-C3`) readiness. Close without usable GOAWAY and
    `<= last_stream_id` return typed `UncertainOutcome(operation_id)` (never auto-retried
    unless `OperationSpec.replay_safe == True`); promotable ≠ ready writer.
12. **Outbox relay commit-order rule OBX-02 + producer-namespaced inbox** (06):
    `sweet-events` draft — forbid `WHERE id > last_seen` cursors; `SKIP LOCKED` claim or
    NOTIFY+poll (noting `SKIP LOCKED` does not preserve global commit order; dedupe by
    `(source, event_id, consumer)` never `seq`); CDC deferred with slot-lag obligations.
13. **Wire-compat freeze gate SW215 + expand-contract Req 67** (06 F-04/F-06):
    `diagnostic-catalog.md` / `operation-ir.md` freeze list + `mojo-orm` Req 67 (with
    post-drain backfill+verify parity before read cutover).
14. **OKF citation convention (OKF-T0…T4) + no-OKF-in-specs rule** (09 P-1/P-3):
    `docs/research/` front-matter convention (`OKF-T3` strictly `[reported, not reproduced]`,
    never `[measured]`); mirrors into `.greptile/rules.md` and `.coderabbit.yaml`.
    Prerequisite for all of the above entering specs cleanly.

## Candidate specs (drafts written)

| Draft | Source agents | Status |
|---|---|---|
| `drafts/sweet-webhooks.md` | 05, 06, 07 | Requirements-shaped draft (WH-01…10). P0. |
| `drafts/sweet-events.md` | 06, 07 | Requirements-shaped draft (EVT-*, OBX-*). P0. |
| `drafts/sweet-tenancy.md` | 04, 07 | Requirements-shaped draft (TEN-*). P0/P1. |
| `sweet-loaded-latency` (02 T03) | 02 | Outline only in 02; needs owner package decision. |
| `sweet-compat` (07 CMP-*) | 05, 06, 07 | Folded into amendments above; fallback shape kept. |
| `sweet-experiments`, `sweet-notify` | 05, 07 | Deferred; scope decisions open. |

Promotion path per draft: owner reconciles ID namespaces → copy into
`.kiro/specs/<pkg>/{requirements,design,tasks}.md` in house format → register in
`.kiro/specs/README.md` authority index → evidence obligations (falsifying fixtures)
before any implementation slice (S1).

## Evidence gates and quarantine (from 09, binding on all promotions)

- **Gates G0–G4** and tiers **OKF-T0…T4** (09 §1, §3 P-1). Default: mechanisms with
  `evidence_scope` = G1/T1–T2; synthesis = G2; reported numbers = T3 `[reported, not
  reproduced]`, never a Sweet target (DR-23); no-`evidence_scope`/stale docs = T4.
- **Quarantined wholesale (T0/G3):** OKF verbatim `okf:original` blocks and
  `hidden-info/*`; the `microarchitectural-error-handling-branch-prediction-simd.md`
  prescriptive layer (branchless bitmasks, NaN-boxing, in-band sentinels — also G4 vs
  ratified `Outcome[A,E]`); withdrawn mmap "3× duplication" / "mmap is the only way"
  claims (superseded by `revisions/llm-weight-loading-2026-11-15.md`); supplied THP
  summary refuted by OKF's own corrections; Bun/Neki performance numbers as targets.
- **Kernel-version annotation:** every OKF kernel claim must carry its introduction
  version vs Sweet's 6.1+ floor (09 F-12) — e.g. `FADV_NOREUSE` needs 6.3+, so 6.1–6.2
  fall back to `FADV_DONTNEED`.
- **Correction register audit:** 09 §4A maps all 14 correction rows to Sweet specs;
  rows 7/8/11 need owner-visible decisions at promotion time.

## Master open decisions for the owner

Consolidated from agents 01–09 (each file keeps its own list; this is the short list
that blocks promotion):

1. **Coverage gates** (01 O3): demote Req 21.5/21.6 to reporting? Changes release contract.
2. **Requirement ID policy** (01 O2): positional append-only vs stable `REQ-*` IDs.
3. **Registry home** (01 O4): extend `invariants.json` vs new `requirements.json`/`rules.json` (zero-shadow-manifest rule).
4. **Static-asset owner** (02 T08b): where does `sendfile` serving live? Blocks T01 sendfile clause.
5. **THP claim** (03 #1): fund E8 proof or restate as 4 KiB now. Blocks `sweet-memory/design.md` freeze.
6. **Cache ownership** (04 #1): new `sweet-cache` vs `sweet-state`+auth §8.8 extension.
7. **Product scope** (04 #3): DBSC, WebAuthn, MCP tool gateway — in or out of Sweet?
8. **Webhook package home** (05/07): standalone `sweet-webhooks` (drafted) vs folding into guard/tasks.
9. **Events package home** (06): `sweet-events` vs queued `sweet-stream`; compat-catalog storage for SW215.
10. **Experiments/entitlements scope** (05 OPEN-D3/D4): does Sweet ship flags/experiments or entitlements at all?
11. **OKF vendoring** (09 F-16): external+pinned-hash (recommended) vs vendored copy.
12. **Skill registration** (08): add `bun-rust-rewrite` to `skills-lock.json` or leave local?

## Loop and skill deliverables

- **Reusable loop:** `tools/scripts/spec_loop.py` + `LOOP.md` — resumable
  author → deterministic checks → ≥2 split-context adversarial reviewers → fixer,
  with scope lock, baseline diffs, verdict parsing, and token/cost accounting from
  opencode JSON events. Validated end-to-end on a smoke artifact (author + 2 reviewers;
  reviewer-0 APPROVE during smoke validation; full log retained out-of-tree).
- **Bun skill:** `.agents/skills/bun-rust-rewrite/` — SKILL.md with the exact
  implementer/reviewer context split, all 3 compile-clean transcript catches, the six
  workflow types, phase-D counts, and layered verification (before/during/after),
  plus `reference/source-notes.md` and `reference/adapting-to-sweet.md` mapping every
  tactic to Sweet's S1/P-stack gates. Numbers cross-checked live-post vs Firecrawl
  capture; the 6,502-vs-6,778 commit-count tension is flagged, not resolved.

## Appendix — chosen-ones (synthesis-level)

- **The swarm's P0s are all boundary laws, not features.** Commit-to-publish atomicity,
  cache-hit-as-read-path, enqueue-time permission staleness, GOAWAY retry classification,
  relay commit-order gaps: every top finding is "a right decision evaluated against the
  wrong subject/time/scope" (04's `f_cred` insight generalizes to the whole corpus).
- **Sweet's recording side is ahead of its failure-boundary side** (05): WideEvent,
  cardinality guards, sample weighting, zero-I/O probes are strong; what a GOAWAY
  permits, what an HTTP 200 ack promises, and how fast a promoted writer may admit
  traffic are not yet contracts. Duplicate/lost effects are born at those seams.
- **Compile-green is near-zero evidence** (08/Bun): all three published Bun catches and
  most of the 19 regressions compiled cleanly. The durable mechanism is queue
  decomposition + split-context falsification + an oracle check that the tests *ran*.
- **An OKF path is a lead, not a citation** (09): all 624 front-matter-tiered documents
  (of 687 total validated documents) sit at trust tier `unverified` under structural
  validation. The moment a bundle path masquerades as a
  source URL, provenance collapses — hence OKF-T0…T4 before any promotion.
- **Alignment is not mapping; depth is not age; coverage is not correctness** (02/03/01):
  three instances of one shape — a healthy-looking local metric hiding the aggregate
  property (dTLB vs backing, queue depth vs head age, leaf counter vs ancestor throttle).
  Every P0 above names its aggregate explicitly.
