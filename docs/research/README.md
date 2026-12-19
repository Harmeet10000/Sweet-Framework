# Research reports

Research reports are leads and decision support. They do not amend contracts; the constitution and owning specs remain authoritative. Label observations, inferences, proposals, and open decisions distinctly. Keep historic reports immutable; record corrections in the audit or a dated addendum.

For the current status of the 283 historical NO rows, see the
[disposition](FINDINGS-DISPOSITION.md). Use the
[audit](FINDINGS-AUDIT.md) for the original observations and source lines.

## External OKF evidence convention

[Decision 11](../../.kiro/specs/README.md#research-and-tooling) governs bundle use.

### Snapshot recorded 2026-12-19

| Field | Observed value |
|---|---|
| External bundle | `OKF/knowledge` · `okf_version: "0.2"` in its root index |
| Files | 1,022 regular files including assets and maintenance records |
| SHA-256 | `405c01e844e9f265cceec681df5b15c9d81c7fc5c3f79d55040179322201756a` |
| Scope | Content identity only. Validator trust and primary claims were not assessed. |

To reproduce this directory digest, enumerate all regular files recursively
beneath the bundle root. Sort by the UTF-8 bytes of their relative paths using
`/` as the separator. For each file concatenate the path bytes, one NUL byte
and the raw 32-byte SHA-256 of the file contents. Hash the concatenated records
with SHA-256 and encode in lowercase hex. Exclude timestamps and permissions.
The snapshot contained no symlinks or special files. Reject either when
reproducing this digest.

This pin cannot establish which bytes the December 16 reports used. Record a
new dated pin on drift and revisit affected citations before reuse.

### Reporting convention

The OKF knowledge bundle is an external, read-only secondary source. Pin its identity only with a verified SHA-256 recorded from the actual bundle or a trusted manifest. Do not invent a digest, URL, access date, or verification. Until a real digest is recorded, say `hash: unpinned` and treat the bundle as discovery material only. Do not vendor copies as evidence. Any mirror requires an owner-reviewed provenance record (upstream path, source URL, retrieval date, digest, license, and drift check) and remains secondary.

When a report uses OKF, include this front matter and populate it from observed facts; use `unknown` or `unpinned` where necessary:

```yaml
okf_usage:
  bundle: <external bundle identifier>
  version: <observed version>
  sha256: <observed digest or unpinned>
  accessed: YYYY-MM-DD
  role: secondary lead
  validator_trust: unknown
  files: []  # relative source paths and sections
  tiers: {OKF-T0: 0, OKF-T1: 0, OKF-T2: 0, OKF-T3: 0, OKF-T4: 0}
  primary_urls_checked: []
  corrections_checked: []
  staleness_checked: YYYY-MM-DD
```

**OKF-T1** primary source opened and confirms the claim (cite the primary URL and access date); **OKF-T2** attributed OKF synthesis, never sole support for a requirement; **OKF-T3** reported number, explicitly not reproduced and never a Sweet target or budget; **OKF-T4** stale or unqualified, lead only pending primary re-verification; **OKF-T0** quarantined, including verbatim originals, superseded corrections, hidden claims, and rejected prescriptions. T0 may appear only in a clearly labeled quarantine or rejected-alternative note. None of these tiers substitutes for Principle IV's measurement bar or permits OKF evidence in specs.

OKF validator success means structural checks passed, not factual truth. Report the observed validator trust status alongside any use; never describe `unverified` material as verified. Re-check correction-register entries 7, 8, and 11 explicitly before relying on related claims. Expired `stale_after` documents and files missing `evidence_scope`/`review_scope` stay T4 until re-verified. For kernel claims, record the minimum version and compare it with the project's supported-environment floor.

Use G0 for navigation, G1 for directly confirmed mechanisms and G2 for
independently checked, locally restated design reasoning. Quarantine withdrawn
or verbatim material at G3 and block conflicts with governing decisions at G4.
Preserve workload, exclusions and cache ratio with every T3 number where known.
Record missing context explicitly.

### Historical bundle use · 2026-12-19 addendum

This notice covers the December 16 [swarm reports and drafts](okf-swarm/SYNTHESIS.md),
including reports that lack their own trust field. Their snapshot is unpinned.
[Report 09, F-14](okf-swarm/09-evidence-quarantine-mimo.md) recorded 624 unverified
entries among 687 structurally checked documents. That observation does not
transfer to the December 19 pin. Neither snapshot supplies factual validation.

For new reports, include the trust field even when the tool did not run. Keep
original excerpts with their source, revision, location and correction in the
research record only. Reject a bare bundle path as support for a specification.
For kernel behavior, record the introduction version of the specific behavior,
the [deployment floor](../supported-environments.md), the primary source and
the fallback below that version. An API's introduction can predate a change
in its semantics. Unknown versions remain leads.

## Correction and review context

For the 145-file Greptile review, see the [14 thread dispositions](FINDINGS-DISPOSITION.md#greptile-review-recovered-from-github).
The R2 D9 alignment estimate there assumes tightly packed 8, 16 or 32 byte
payloads compared with a 64-byte stride. Recompute the ratio for the actual
size distribution before using it in a budget.

Use [the inventory](okf-swarm/09-evidence-quarantine-mimo.md#appendix-a--complete-stale-and-unqualified-inventories-audit-basis-for-f-10f-11)
as a dated denylist for promotion until checked anew. Section 4A maps the fourteen
corrections. In particular, row 7 distinguishes allowing traffic on breaker-store
failure from denying it (RES-07), row 8 separates parsing from authority (validator
50 and AX-08), and row 11 rules out blanket calendar rotation (AUTH-01).
The other correction rows have these dispositions. Rows 1–2 and 5 concern
foreign runtimes. Row 3 maps to ORM plan-memory accounting and row 4 to task
expiry independent of physical deletion. Row 6 requires feature discovery to
distinguish planned and available capabilities. Row 9 requires checking what
a cited source actually establishes. Row 10 supplies no theorem. For rows
12–14, check the exact version and document content before citing. Quarantine
all fourteen original claims. The branch-prediction demonstration in F-07
has no Sweet performance authority.

A reported number carries `[reported, not reproduced]`. A mechanism needs an
independent primary source before adoption as fact. Quoted historical text keeps
its original attribution, revision and correction beside it outside the live specs.

R12 F.5 context includes the Spec Kit report 09, environment guidance and memory and
scheduler requirements. Before repeated CodeRabbit review passes inspect
`coderabbit usage` and the selected scope. Stay within included reviews unless
separate spending authority exists. A review of a diff cannot establish coverage
of files the tool did not receive.

### Removed `docs/` files · 2026-12-19

Placeholder and superseded files were removed from `docs/` on 2026-12-19; the
[audit's cleanup record](FINDINGS-AUDIT.md) lists them. The reports are not edited,
so their citations stay as written. Nine reports still name a removed file 34
times, twenty of them in reports 02 and 04. Read a removed file at its last
revision with `git show 1109985:docs/<path>`, for example
`git show 1109985:docs/rough_plan_blitz.md`. Such a citation records where a lead
came from. It is not support for a specification. For report 06, recover the original backlog
with `git show 1109985:docs/todo.md`. The former redirect and root plan are
retired. Use the [unscheduled backlog](../../.kiro/specs/porting-backlog.md).
The [archive index](../history/README.md) maps older specifications and
preserves the revision for the three original OKF package proposals.
