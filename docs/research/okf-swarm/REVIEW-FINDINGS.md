---
type: ReviewFindings
title: "CodeRabbit + Greptile review of the OKF swarm branch (all findings, with fix log)"
description: "Both CodeRabbit passes in full — the wide pass (1 critical, pre-existing checkpoint scope) and the session-scoped pass (18 majors) — plus the Greptile CLI plan block. Every finding triaged; all 19 fixed in the follow-up commit."
tags: [okf-swarm, coderabbit, greptile, review]
generated: "2026-12-16"
status: addressed
branch: okf-spec-swarm
head_at_review: 0564d76
---

# Review findings — OKF swarm branch

Two CodeRabbit passes were run and **both are used in full** (per owner instruction),
including the wider-than-intended pass. Greptile CLI review is plan-blocked (below).

## Greptile — blocked by plan (not run)

```
$ greptile review --agent --branch main --json
error: The free plan includes PR reviews only. Upgrade to run CLI reviews.
Upgrade at https://app.greptile.com/-/switch-tenant?tenant=hellspace&next=%2Fsettings%2Fbilling.
```

Exit 1. To get Greptile coverage: open a PR from `okf-spec-swarm` (PR reviews are on
the free plan) or upgrade the tenant. `.greptile/` rules were applied manually as the
triage checklist for the fixes below (evidence citations, ID consistency, Mojo 1.2
vocabulary in new lines, cross-spec contradictions).

## CodeRabbit pass A — wide (`--committed --base main`, 1 finding)

Scope note: this pass resolved its base wider than intended and reviewed the
checkpoint commit (`bc18e0a`) together with the session commit. Its single finding
lands in pre-existing (checkpoint) scope and is **used and fixed anyway**, per owner
instruction.

| # | Severity | Title | File:line |
|---|---|---|---|
| A1 | **critical** | Preserve the authentication-version watermark on eviction | `.kiro/specs/sweet-auth/design.md:108` (+ AUTH-09 in `requirements.md`) |

**Finding (verbatim substance):** A token can have `issued_at_s = 101` and
`auth_ver = 4` while its subject watermark is `(100, 5)`. The watermark rejects it,
but eviction promotes only timestamp `100`; the promoted floor drops the version-5
restriction, so the token can become valid again. Preserve both dimensions or fail
closed when the watermark cannot be retained.

**Fix applied:** `sweet-auth/design.md` §3.4.2 and AUTH-09 now require eviction to
promote BOTH floors (`tenant_floor_issued_at_s` and `tenant_floor_auth_ver`, global
likewise); if either dimension cannot be retained losslessly, fail closed for that
tenant/scope. AUTH-09 carries the testable form: a token above the timestamp floor
but below the evicted `min_auth_ver` remains rejected after eviction.

## CodeRabbit pass B — session-scoped (`--committed --base-commit bc18e0a --fresh`, 18 findings)

All severity **major**. Every finding was verified against the current text and
fixed; none were dismissed.

| # | Title | File | Fix |
|---|---|---|---|
| B1 | Include the query leader in the memory budget | `05…:574` | Formula now `× (parallel_workers + 1)`; states leader budget + exclusions (planning/non-operator memory). |
| B2 | Do not claim MADV_COLLAPSE/NOHUGEPAGE freeze huge-page backing | `03…:125,285` | E8 + appendix rewritten: best-effort attempt + observed-backing requirement; NOHUGEPAGE does not preserve backing; fallback = 4 KiB claim. |
| B3 | Define a portable deadline for durable tasks | `05…:675` | Persist portable wall-clock expiry + claim counter; derive worker-local monotonic deadline at claim. |
| B4 | Measure huge-page backing for the slab range | `03…:121` | E8 acceptance now measures the slab mapping itself (`AnonHugePages` over the range across windows); vmstat = supporting evidence only. |
| B5 | Bind the source tenant in the foreign key | `04…:136` | FK must use the source row's own `tenant_id`, e.g. `document(tenant_id, folder_id) REFERENCES folder(tenant_id, id)`. |
| B6 | Do not require commit order from the polling relay | `06…:285` | Acceptance test now asserts both rows publish, none dropped; global order explicitly NOT guaranteed by `SKIP LOCKED` (per-aggregate `seq` only). |
| B7 | Include payload and envelope version in the envelope contract | `drafts/sweet-events.md:34` | EVT-02 field list now includes `data`, `data_schema_version`, `envelope_version`. |
| B8 | Specify fencing at the publication boundary | `drafts/sweet-events.md:57` | OBX-03: token checked at publication boundary where supported; otherwise concurrent duplicates permitted, OBX-04 dedupe is the correctness mechanism. |
| B9 | Do not treat every sequence regression as a duplicate | `drafts/sweet-events.md:38` | EVT-03: dedupe by event ID never seq; out-of-order distinct events parked/retried per declared ordering. |
| B10 | Require complete parity before dropping the old representation | `06…:497` | Verify = complete-population proof (counts + checksums); sampling alone cannot authorise contract. |
| B11 | Preserve writes from old application versions | `06…:486` | Old representation stays authoritative until old writers drain; `COALESCE` reads only after cutover gate (stale-A-over-fresh-B hazard named). |
| B12 | Check paths that disappear from the dirty set | `tools/scripts/spec_loop.py:349` | Scope check compares union of baseline+current; a baseline path leaving the dirty set is compared against its saved hash (restored-to-HEAD user work can no longer pass silently). |
| B13 | Do not run external tools when `external` is `none` | `tools/scripts/spec_loop.py:650` | `"none"` removed from both enabled-mode lists in `maybe_external`. |
| B14 | Support external state directories when recording review output | `tools/scripts/spec_loop.py:681,721` | Both external result dicts use `relpath(out)` instead of `out.relative_to(ROOT)`. |
| B15 | Include the producer namespace in the dedupe identity | `drafts/sweet-webhooks.md:43` | WH-05 dedupe key = (producer namespace, event ID, tenant, consumer); `42` from two producers cannot collide. |
| B16 | `AtLeast(10)` can resurrect a revoked permission (question) | `drafts/sweet-tenancy.md:28` | TEN-03 now requires snapshot freshness: revocation watermark current within bound (or fail closed); a floor alone cannot select a pre-revocation snapshot. |
| B17 | Bind cached review results to the reviewed target contents | `tools/scripts/spec_loop.py:522` | `targets_digest()` recorded on each review step; stale-digest cached approvals invalidated before reuse/done. |
| B18 | Acquire the state lock before running manual checks | `tools/scripts/spec_loop.py:852` (+ init) | `cmd_checks` and forced `cmd_init` take the same exclusive `.lock` flock as `cmd_run`/`cmd_external`. |

## Disposition summary

- Findings total: **19** (1 critical + 18 major). Fixed: **19**. Dismissed: **0**.
- Files touched by fixes: `.kiro/specs/sweet-auth/{design,requirements}.md` (A1),
  `docs/research/okf-swarm/03-…`, `04-…`, `05-…`, `06-…`,
  `docs/research/okf-swarm/drafts/sweet-{events,tenancy,webhooks}.md`,
  `tools/scripts/spec_loop.py`.
- Post-fix validation: `python3 -m py_compile tools/scripts/spec_loop.py` OK;
  loop `init`+`checks` smoke on a temp state dir — all four deterministic checks PASS;
  `verification/sweet verify --quick` PASS (see parent session report);
  `git diff --check` clean after fixes.
- Greptile: **not run** (free-plan CLI block, above). Recommended next step: PR-review
  on `okf-spec-swarm` when pushing for review.
