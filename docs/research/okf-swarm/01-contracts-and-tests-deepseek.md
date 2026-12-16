---
type: Research findings
title: OKF -> Sweet 01 — observable contracts, test contracts, engineering constraints, spec rigor
description: Evidence-grounded spec deltas mined from the OKF v0.2 enhanced/concepts/revisions bundle for Sweet's requirement, test, and verification contracts. All proposed IDs are PROPOSED.
tags: [okf-swarm, requirements, test-contracts, engineering-constraints, verification, spec-rigor]
generated:
  by: opencode/deepseek-v4.1-flash-free (swarm agent 01)
  at: '2026-12-16'
status: draft-for-synthesis
---

# 01 — Contracts, tests, constraints, and specification rigor

## Scope and sources inspected

OKF (read-only, `/home/harmeet/Desktop/OKF/knowledge/`):

- `enhanced/requirements-as-observable-contracts.md` (core 37–63; originals 73–1526)
- `enhanced/test-contracts.md` (core 31–61; originals 68–522)
- `enhanced/engineering-constraints.md` (core 28–63; originals 66–850)
- `enhanced/evaluation-contracts.md` (core 40–69; originals 72–984)
- `enhanced/knowledge-contracts.md` (core 27–56; originals 59–428)
- `enhanced/deep-module-lifetimes.md` (core 30–74; originals 76–948)
- `enhanced/pattern-boundaries.md` (core 28–60; originals 62–1570)
- `concepts/specification.md`, `concepts/testing.md`, `concepts/architecture.md`
- `systems/research-and-corrections.md`
- `revisions/index.md`, `revisions/cfs-quota-throttling-2026-11-05.md`,
  `revisions/llm-weight-loading-2026-11-15.md` (inspected; the two revision bodies are
  about cgroup quota measurement and weight-loading memory accounting, not contracts per se.
  Only their *evidence-discipline* lessons are used, and they are cited as such.)

Sweet (read-only):

- `.kiro/specs/README.md`
- `.kiro/specs/sweet-api-framework/requirements.md` (Req 5, 6, 7, 8, 15, 16, 17, 18, 20, 21, 22, 26, 27)
- `.kiro/specs/sweet-api-framework/design.md` (183–217, "Agent and developer interface")
- `.kiro/specs/sweet-verification/{requirements,design,tasks}.md`
- `.kiro/specs/sweet-simulation/{requirements,design}.md`
- `.kiro/specs/sweet-static-analysis/{requirements,design}.md`
- `.kiro/specs/formal-verification-methodology/{requirements,design}.md`
- `.kiro/specs/sweet-agent-experience/{requirements,invariant-registry,diagnostic-catalog,agent-evaluations}.md`
- `.kiro/specs/sweet-style/{requirements,design}.md`
- `.kiro/specs/formal/verification-status.md`, `verification/README.md`, `verification/check.py`,
  `verification/registry/invariants.json`
- `docs/research/11-synthesis-spec-merge-proposal.md`

Evidence labels used below: **(a)** verified/primary-source fact, **(b)** inference,
**(c)** proposal, **(d)** open decision.

## Executive verdict

Counts over the 20 findings in the table: **ADOPT 6 · AMEND 11 · NEW-SPEC 1 · OPEN 2**
(ADOPT = 3 existing-design confirmations `F18–F20` + 3 standalone contract adoptions `F01, F02, F09`; OPEN = `F03` gated on O3 and `F06` gated on O1; quarantine items `Q1–Q8` are separate and not counted). Highest-leverage:

1. **Sweet has no requirement→distinguishing-test trace and no criteria digest.**
   `sweet-verification/requirements.md:1-5` binds evidence to a *revision*, and the run
   digest covers sources/specs/lockfiles (`sweet-verification/design.md:2-4`), but nothing
   invalidates a passing result when the *acceptance criterion wording* changes. OKF states
   this failure mode directly: "A change in acceptance criteria can invalidate an earlier
   test result even when the implementation has not changed"
   (`concepts/specification.md:32`). This is the cheapest rigor upgrade with the widest reach.
2. **Req 21 is coverage-metric-driven, not contract-driven.** Criteria 21.5/21.6 gate on
   >90% line and >85% branch coverage, and 21.7 says "test all error paths" (unfalsifiable).
   OKF: "Coverage is a search signal, not a correctness score" (`test-contracts.md:57`) and
   "trace each important requirement to a distinguishing test"
   (`requirements-as-observable-contracts.md:63`). Sweet's simulation spec already has the
   *machinery* (substitute ports, crash/recovery, duplicate execution,
   `sweet-simulation/requirements.md:1-3`); Req 21 just fails to point at it.
3. **Every declared bound needs a named boundary response.** OKF: "A queue length limit
   without rejection or backpressure moves failure elsewhere; a loop limit without a
   partial-result contract can silently corrupt an operation" (`engineering-constraints.md:34`).
   Sweet has many bounds (8 KiB headers / 10 MiB body / 2 KiB path / 4 KiB query / 100
   headers, Req 19.1-19.5; 8/64 KiB arena, Req 7.6; pending bytes, Req 8.4; error count,
   Req 3.9) and most map to 413/431/414/503 (Req 20.1, 20.6) — but there is no rule that
   *every* bound has a response, and `sweet-static-analysis` ARCH-001..008 has no such check.

## Findings table

| ID | Verdict | OKF source(s) | Sweet target(s) | Current coverage | Gap / contradiction | Proposed change | Evidence | Prio |
|---|---|---|---|---|---|---|---|---|
| F01 | ADOPT | `requirements-as-observable-contracts.md:37-43`; `concepts/specification.md:25-32` | `.kiro/specs/README.md`; all requirements | Most Sweet criteria already use WHEN/IF/WHILE + SHALL (Req 1-28) | No authoring rule for negative conditions, preservation ("shall continue to"), or observable timing scope; "test all error paths" (Req 21.7) is unfalsifiable | Add SPEC-RULE-1..5 (P1) | a | P1 |
| F02 | ADOPT | `concepts/specification.md:29,32`; `knowledge-contracts.md:33-35` | `sweet-verification/*`; `formal-verification-methodology/*` | Evidence keyed by revision + source hash (`sweet-verification/design.md:2-4`) | Criterion wording change does not invalidate evidence; requirement IDs renumber when amended (see "Amended:" annotations, Req 5/10/11/14) | V-SPEC-01..03 + criteria digest (P2) | a | P1 |
| F03 | OPEN (O3) | `test-contracts.md:53-57`; `requirements-as-observable-contracts.md:63` | `sweet-api-framework/requirements.md` Req 21 | 21.1-21.7 generic unit/property/integration/benchmark + coverage % | Coverage % is a gate; no requirement→distinguishing-test link; no test matrix | Amend Req 21, add 21.8-21.12; demote 21.5/21.6 per O3 (P3) | a | P1 |
| F04 | AMEND | `test-contracts.md:55`; `deep-module-lifetimes.md:65-69` | Req 15.8, Req 21 | Req 15.8 substitutes adapters at composition | No semantic contract required for fakes; no durable-boundary injection classes | Amend Req 15.8 + Req 21.8 (P4) | a | P2 |
| F05 | AMEND | `engineering-constraints.md:32-36` | Req 7/8/19/20; `sweet-static-analysis` | Bounds exist; most have HTTP responses | No rule that *each* bound names its response; budgets may be reused for convenience | ARCH-009 (P5) | a | P1 |
| F06 | OPEN (O1) | `engineering-constraints.md:38-42`; `concepts/architecture.md:36` | `formal-verification-methodology`; `sweet-verification` | Defect vs expected failure separated (Req 6.1, 6.11, 20.4) | No release-mode assertion policy; access/integrity gates could sit behind removable asserts | Requirement 17 EV-ASSERT-1..3, gated on S1 probe O1 (P6) | a/b | P1 |
| F07 | AMEND | `engineering-constraints.md:56,60`; `sweet-style/design.md:70-78,114-121` | `sweet-static-analysis`; `sweet-style` | Rule IDs + negative (must-fail) controls exist | No "example that must remain valid" (benign must-pass) or "defect it prevents" field; no near-miss | Rule-ledger fields + benign control (P7) | a | P1 |
| F08 | AMEND | `pattern-boundaries.md:50-52`; `concepts/architecture.md:31-35` | `sweet-static-analysis` ARCH-001..008 | Boundary import rules + lifecycle checks exist | No architecture test for "invalid transition runs no side effect", "retry shares one operation identity", "context change cannot alter a pure helper" | ARCH-010..012 (P8) | a | P1 |
| F09 | ADOPT | `knowledge-contracts.md:37-41`; `systems/research-and-corrections.md:20-41`; `revisions/cfs-quota-throttling-2026-11-05.md:36,44,73` | `formal-verification-methodology`; `sweet-verification` | Evidence classes + independence of mapping/replay (`formal-verification-methodology/requirements.md:299-309`) | No rule that correlated citations are not independent evidence; digest ≠ truth; observed config ≠ declared manifest; no mandatory falsifying observation | Requirement 18 EV-IND-1..5 (P9) | a | P1 |
| F10 | AMEND | `evaluation-contracts.md:42-62`; `agent-evaluations.md:20-63` | `sweet-agent-experience` AX-09; Req 18 | Strong trial design, held-out oracles, sample counts, offline/live split | No explicit measurement-contract header; no segment/risk stratification; scoring-function change does not invalidate prior comparisons | AX-09.x + Req 18.8 (P10) | a | P2 |
| F11 | AMEND | `requirements-as-observable-contracts.md:59-63` | AX-04 (`sweet-agent-experience/requirements.md:29-33`) | Impact selection + compatibility findings | No behavioral-compat test classes (older client fixture, transition table, durable-boundary injection); schema diff treated as a signal only implicitly | AX-04.4 (P11) | a | P2 |
| F12 | AMEND | `requirements-as-observable-contracts.md:53-55` | Req 16 | OpenAPI 3.1 from one AppPlan; `/openapi.json` | No AND/OR security-requirement exactness; no "validate the generated doc as data" | Req 16.9-16.10 (P12) | a | P2 |
| F13 | AMEND | `deep-module-lifetimes.md:61-69`; `pattern-boundaries.md:38-42` | Req 17; `design.md:183-217` | Config cascade + `@secret`; explicit typed args | No tri-state (inherit/disable/value) rule; no caller-obligation review | Req 17.15 + design review (P13) | a/b | P2 |
| F14 | AMEND | `requirements-as-observable-contracts.md:43`; `engineering-constraints.md:48` | Req 18; roadmap DR-23 | Profiles + percentiles + 3% variance gate (Req 18.1-18.7) | "fast/quick" adjectives can appear without workload/boundary/percentile/timeout treatment; some targets are `[design]` | Req 18.9 (P14) | a | P1 |
| F15 | NEW-SPEC | `knowledge-contracts.md:31-53` | AX invariant registry; diagnostic catalog | Stable IDs, retirement→migration, one catalog row per code (`sweet-agent-experience/invariant-registry.md:1-10`) | Spec *sections* have no stable address/forwarding rule; requirement IDs are positional | SPEC-RULE-4 + registry artifact (P1/P15) | a | P3 |
| F16 | AMEND | `test-contracts.md:35-39`; `concepts/testing.md:23-33` | Req 21; `sweet-simulation` | Property tests for parsers/router/serializer (21.2); stateful simulation | No rule that a property must express an *independent* invariant; mock call-count can freeze implementation detail | Amend 21.11; cite simulation | a | P2 |
| F17 | AMEND | `knowledge-contracts.md:39`; `evaluation-contracts.md:48` | `sweet-verification/design.md`; formal methodology | Evidence hashes + replay commands | No "schema validity ≠ truth/authorization" rule for generated docs and read-only projections | Fold into P9/P12 | a | P2 |
| F18 | ADOPT | `formal-verification-methodology/requirements.md:299-309`; `evaluation-contracts.md:44-48` | both | Five evidence classes already separate surfaces | **ADOPT** — keep; only add independence/provenance (P9) | none beyond P9 | a | — |
| F19 | ADOPT | `sweet-simulation/requirements.md:1-3`; `engineering-constraints.md:44-48` | simulation + replay | Substitute ports, record choices, replay, fail-closed | **ADOPT** — determinism captured at the boundary is already the design | none | a | — |
| F20 | ADOPT | `requirements-as-observable-contracts.md:57`; Req 6.3/20 | error model | Stable tags + RFC 9457 Problem Details | **ADOPT** — errors are already stable client decisions | none | a | — |

Additional ADOPT-only rows (no delta): stable IDs + retirement→migration
(`invariant-registry.md:1-10`); report-only→failing-control→replay evidence ladder
(`sweet-style/design.md:114-121`); benchmark variance/provenance gate (Req 18.7, DR-23);
offline-vs-live separation in evaluations (`agent-evaluations.md:3-5`).

## Detailed proposals (all PROPOSED)

### P1 — Requirement authoring rules (SPEC-RULE-1..5)

**Target:** `.kiro/specs/README.md`, new section inserted after line 51 (before
"Reading order when documents disagree"). **Owner of ID space:** none today; this is
governance prose, so no code/ID collision — but if IDs are used, reserve a `SPEC-RULE-*`
namespace here and do not reuse `STY-*`, `ARCH-*`, `AX-*`, `V-*`, or `SW*`.

**Proposed language:**

- **SPEC-RULE-1 (observable response).** Every behavior-changing requirement SHALL name
  its trigger or precondition, the boundary (router, validator, provider, reactor,
  scheduler, client), and an externally verifiable response. An adjective such as
  "fast", "robust", or "safe" SHALL NOT stand alone; it SHALL carry the measurement
  contract of P14 or be labelled `[design]`.
- **SPEC-RULE-2 (negative condition).** Each event-driven requirement SHALL name its
  negative condition — duplicate event, unavailable dependency, timeout, invalid state —
  or link to the requirement that owns it. (OKF `concepts/specification.md:28`.)
- **SPEC-RULE-3 (preservation).** A bugfix or regression requirement SHALL include at
  least one "the system SHALL continue to …" criterion when adjacent behavior could
  regress. (OKF `requirements-as-observable-contracts.md:279-282`.)
- **SPEC-RULE-4 (stable identity).** A requirement identifier SHALL remain stable when its
  wording improves. Criteria are appended, not renumbered; each amendment SHALL name the
  prior identity and the evidence that must be re-run. (OKF `concepts/specification.md:29`.)
- **SPEC-RULE-5 (evidence, not generation).** A requirement SHALL NOT be marked satisfied
  because code was generated or a design record was archived; only evidence under the
  formal contract counts. (OKF `requirements-as-observable-contracts.md:47,63`.)

**Acceptance test (PROPOSED):** `verification/tooling/spec_rules.py` scans
`.kiro/specs/**/requirements.md`; it fails a fixture containing "responds quickly" without
a metric, a `WHEN` clause with no negative condition or owner link, and a renumbered
criterion detected against `git diff`. Negative control: the fixture must fail for the
named reason; a benign fixture must pass (see P7). Risk: prose lint can become a style
tyranny — keep it report-only until a benign must-pass fixture exists.

### P2 — Requirement→evidence trace and criteria digest (V-SPEC-01..03)

**Target:** `.kiro/specs/sweet-verification/requirements.md`, append after item 3 (line 5);
and `sweet-verification/design.md` sentence at line 2 ("The run digest covers…").
**ID space:** `sweet-verification` currently uses an unnumbered list; allocate a new
`V-SPEC-*` prefix (PROPOSED) and do not reuse `INV-*`, `AX-*`, `ARCH-*`, `STY-*`, `SW*`.

**Proposed language:**

- **V-SPEC-01.** Every normative requirement SHALL map to at least one distinguishing
  test or formal obligation, in a machine-readable registry keyed by requirement ID,
  evidence IDs, owner, and an explicit gap marker. (OKF
  `requirements-as-observable-contracts.md:63`.)
- **V-SPEC-02.** An evidence record SHALL include a digest of the acceptance-criteria /
  spec text it validates. Changing the criterion SHALL invalidate prior results even when
  implementation bytes are unchanged. (OKF `concepts/specification.md:32`.)
- **V-SPEC-03.** A requirement with no distinguishing test SHALL be reported as
  "specified, unvalidated," never as passing. (OKF `requirements-as-observable-contracts.md:63`;
  consistent with `sweet-verification/requirements.md:2`.)

**Design insertion:** extend the run digest to include the requirement/criteria text and
the registry mapping, so `verification/sweet verify --pr` reports `specified-unvalidated`
counts beside the existing evidence classes. **Acceptance:** a test that edits one
acceptance criterion without touching code must flip its evidence row to stale; a test
that edits a comment must not. **Risk:** digest scope creep — hash only the normative
blocks, not the whole spec prose.

### P3 — Amend Req 21 (Testing Support) from coverage to contracts

**Target:** `.kiro/specs/sweet-api-framework/requirements.md`, Req 21 (lines 332-344).
Append criteria 21.8-21.12; demote 21.5/21.6 from gates to reporting (owner decision O3).

**Proposed language (EARS):**

- **21.8.** For each high-risk workflow, THE test suite SHALL include one pure contract
  suite, one adapter integration suite, and one end-to-end path. A substitute SHALL be
  used only with a documented semantic contract. (OKF `test-contracts.md:53-57`.)
- **21.9.** THE suite SHALL inject failures at durable boundaries: process kill between
  durable writes, delayed dependency, malformed response, repeated command, and
  cancellation while a resource is held. (OKF `test-contracts.md:55`; Sweet already
  models these in `sweet-simulation/requirements.md:3`.)
- **21.10.** Coverage SHALL be reported as a search signal, not a correctness score; the
  distinguishing test of a requirement SHALL be the gate. (OKF `test-contracts.md:57`.)
- **21.11.** Tests SHALL observe behavior at the narrowest useful boundary and SHALL NOT
  assert a private call sequence unless call count is part of the contract. A property
  test SHALL express an independent invariant (e.g. serialize→parse preserves declared
  meaning; replaying an accepted operation does not duplicate its effect). (OKF
  `test-contracts.md:39,49`; `concepts/testing.md:28-33`.)
- **21.12.** A change to acceptance criteria SHALL invalidate the prior result and require
  re-run under V-SPEC-02.

**Verification:** a meta-test removes each 21.9 injection from the suite and must detect
the missing coverage; the `sweet test` selector (`design.md:194`) names the contract
suite. **Risk:** 21.8 could be read as mandating three copies of every test; scope it to
"high-risk workflows" and keep the pure suite dominant.

### P4 — Fakes require a semantic contract

**Target:** Req 15 criterion 8 (line 243) and Req 21.8. **Proposed addition to 15.8:**
"A substitute adapter SHALL implement a documented semantic contract for the operations
the module promises. An exactly-once fake queue SHALL NOT be used to claim consumer
idempotency; a fake database that commits immediately SHALL NOT be used to claim
transaction rollback." (OKF `deep-module-lifetimes.md:65-69`; `test-contracts.md:55`.)
**Acceptance:** each registered fake carries a contract fixture covering cancellation,
rollback, duplicate delivery, version conflict, and cleanup after partial iteration.
**Risk:** over-documenting fakes; require contracts only for fakes used in release-gating
claims.

### P5 — Every bound names a boundary response (ARCH-009)

**Target:** `.kiro/specs/sweet-static-analysis/requirements.md`, add row after ARCH-008
(line 14, before the `SW301` row at line 15). **ID space:** ARCH-009 is the next free number; no `SW` code is added (avoid
the `SW1xx/SW3xx` owner partitions in `diagnostic-catalog.md:11-19`). If a diagnostic is
required, request one from `sweet-api-framework` (`SW1xx`) or `native-migration` (`SW3xx`).

**Proposed rule:** "Every declared numeric bound (header bytes, body bytes, path/query
bytes, header count, arena soft/hard, pending bytes, error count, retry count, timeout)
SHALL name its boundary response — reject, backpressure, partial result, or abort — and
its owning budget. Reusing one numeric limit for a different budget without a stated
reason is a violation." (OKF `engineering-constraints.md:32-36`.)
**Acceptance:** a registry joins each bound constant to a response path; a negative
control declares a queue limit with no rejection and must be flagged; a benign control
declares a bound with a documented partial-result contract and must pass. **Risk:** some
bounds are internal invariants (not client-facing); allow "abort as defect" as a valid
response but require it be named.

### P6 — Assertions are not input validation; release-mode policy (EV-ASSERT-1..3)

**Target:** `.kiro/specs/formal-verification-methodology/requirements.md`, new
Requirement 17 (next free number; currently ends at 16) or a criterion under Req 1.
**ID space:** Requirement 17 is PROPOSED; confirm no reserved future number in the
master plan before merging.

**Proposed language:**

- **EV-ASSERT-1.** A security, integrity, or access-control gate SHALL NOT be enforced
  solely by a construct the release build may remove. (OKF `engineering-constraints.md:40`.)
- **EV-ASSERT-2.** An internal invariant violation SHALL map to a defect or `Abort` exit,
  never an ordinary domain error; untrusted input SHALL use an explicit runtime check with
  a typed failure. (OKF `engineering-constraints.md:40`; consistent with Req 6.1, 6.11.)
- **EV-ASSERT-3.** Each rule SHALL record the enforcement mechanism that survives the
  deployed mode; a debug-only assertion is not an enforcement mechanism for a release
  claim. (OKF `engineering-constraints.md:42,60`.)

**Open dependency:** whether Mojo 1.2.0 `assert`/`debug_assert` is stripped in release
builds must be probed under S1 (O1). **Acceptance:** a probe compiles a guard behind the
candidate assertion and inspects release codegen/behavior; a check that disappears in
release fails the requirement. **Risk:** if the probe is inconclusive, keep the rule
report-only and record the uncertainty (never claim enforcement).

### P7 — Rule ledger: defect, scope, mechanism, benign must-pass, near-miss

**Targets:** `sweet-static-analysis/requirements.md` after the preamble paragraph (line 3, before the rule table at line 5); `sweet-style/design.md`
§6 after line 116.

**Proposed language:** "Each rule SHALL record the defect it prevents, its scope, the
enforcing mechanism, an example that must remain valid, and a near-miss that must not
match. A rule SHALL be exercised against the actual tool version on both the intended
match and the near-miss before it becomes a gate." (OKF `engineering-constraints.md:56,60`.)
Sweet style already has must-fail negative controls (`INV-STY-1..7`,
`sweet-style/design.md:70-78`); the missing half is the **benign must-pass** example.
**Acceptance:** `verification/tooling/architecture.py` grows a `benign/` fixture directory
per rule; promotion requires both a failing mutant and a passing benign fixture.
**Risk:** benign fixtures rot as the language changes; pin them to the toolchain digest
already recorded in style evidence (`sweet-style/design.md:120-121`).

### P8 — Architecture tests for lifecycle semantics (ARCH-010..012)

**Target:** `sweet-static-analysis/requirements.md` table, after ARCH-009.

- **ARCH-010.** An invalid state transition SHALL NOT run side effects. (OKF
  `pattern-boundaries.md:46,52`; `concepts/architecture.md:35`.)
- **ARCH-011.** A retry or hedge SHALL carry exactly one operation identity; replaying an
  accepted operation SHALL NOT duplicate its business effect. (OKF
  `pattern-boundaries.md:52`; `deep-module-lifetimes.md:38`.)
- **ARCH-012.** A change to a request/context object SHALL NOT alter the result of a
  low-level pure helper. (OKF `pattern-boundaries.md:40-42,52`.)

**Acceptance:** fake-protocol test exercises the core without the framework; a dependency
override runs the same use case through the real adapter; each rule has a must-fail mutant
and a benign must-pass (P7). **Risk:** ARCH-010 needs a state machine to observe; apply it
to `sweet-state` transitions and `sweet-tasks`/`sweet-scheduler` job states, not to every
branch.

### P9 — Evidence independence, provenance, and falsification (EV-IND-1..5)

**Target:** `formal-verification-methodology/requirements.md`, new Requirement 18 (after P6's proposed Requirement 17, or
criteria under Req 1 / the "Evidence categories" section at 299-309). **ID space:**
`EV-IND-*` is PROPOSED; do not collide with `INV-*`, `AX-*`, `V-*`.

**Proposed language:**

- **EV-IND-1.** Independent evidence SHALL count unique experiments or artifacts, not
  citations. Re-citing one artifact is repetition, not replication; follow lineage to the
  actual experiment and preserve its workload and version. (OKF `knowledge-contracts.md:39`.)
- **EV-IND-2.** A digest establishes byte identity, not truth; it SHALL NOT upgrade an
  unverified claim. (OKF `knowledge-contracts.md:39`.)
- **EV-IND-3.** Evidence SHALL name the *observed* artifact and configuration (build,
  backend, kernel, cgroup) rather than the declared manifest. (OKF
  `revisions/cfs-quota-throttling-2026-11-05.md:36`; consistent with AX-02.2.)
- **EV-IND-4.** Each critical claim SHALL name a falsifying observation or a controlled
  change that would overturn it. (OKF `revisions/cfs-quota-throttling-2026-11-05.md:73`.)
- **EV-IND-5.** A verification event SHALL identify the reviewer and time; a generated
  document SHALL NOT fabricate one. (OKF `knowledge-contracts.md:41`.)

**Acceptance:** the release denominator counts unique experiments; a fixture that cites
one artifact three times must report independence = 1; a fixture with a missing falsifier
is flagged. **Risk:** "falsifying observation" is hard to automate — start report-only.

### P10 — Measurement-contract header for evaluations and benchmarks

**Target:** `sweet-agent-experience/agent-evaluations.md` new section after line 5; and
Req 18 add criterion 18.8 (line 297).

**Proposed language:** "Every evaluation or benchmark SHALL declare a measurement
contract: unit under test, data population, allowed tools and prompt, scoring function,
decision rule, environment, and version. Results SHALL be reported per risk/segment
stratum; an aggregate average alone SHALL NOT pass. A change to the scoring function or
population SHALL invalidate prior comparisons. Offline (answer key/rubric) and online
(distribution shift, refusal rate, latency, citation failure) results SHALL be reported
separately." (OKF `evaluation-contracts.md:42-62`.)
**Acceptance:** the protocol file names the contract fields; a fixture with a changed
scoring function must show "not comparable" rather than a delta. **Risk:** benchmark
bureaucracy — reuse the existing `agent-evaluations.md` trial design rather than a new
process.

### P11 — Behavioral compatibility test classes (AX-04.4)

**Target:** `sweet-agent-experience/requirements.md` AX-04, after criterion 3 (line 33).

**Proposed language:** "A compatibility check SHALL combine positive and negative contract
examples, a transition table, an older-client fixture, and injected failures at durable
boundaries. A schema diff is a signal; it SHALL NOT be treated as proof of behavioral
compatibility." (OKF `requirements-as-observable-contracts.md:59-63`.) **Acceptance:** the
E4 task family (`agent-evaluations.md:14`) gains an older-client fixture and a durable
failure injection. **Risk:** older-client fixtures need a version policy; tie to OpenAPI
3.1 projections (P12).

### P12 — OpenAPI security-requirement exactness and doc-as-data (Req 16.9-16.10)

**Target:** Req 16 after 16.8 (line 260).

- **16.9.** THE OpenAPI generator SHALL preserve security-requirement semantics: multiple
  schemes inside one requirement object mean AND; alternative requirement objects mean OR.
  (OKF `requirements-as-observable-contracts.md:55`.)
- **16.10.** THE generated document SHALL be validated as data against the OpenAPI 3.1
  schema and the security grouping asserted, not only rendered. (OKF
  `requirements-as-observable-contracts.md:55`.)

**Acceptance:** a fixture with an AND-vs-OR swap must fail; the `/openapi.json` output is
schema-validated in `--pr`. **Risk:** OpenAPI 3.1 tooling in CI is an external verifier;
keep it outside the application build under N1.

### P13 — Deep-module interface review and tri-state configuration

**Targets:** `sweet-api-framework/design.md` §"Agent and developer interface" after line
201; Req 17 new criterion 17.15.

- **Design (PROPOSED):** "Correct use of a public module SHALL NOT depend on an
  undocumented call order, a hidden global, or remembering to close a returned object.
  Where a returned value carries future work or resource ownership, the interface SHALL
  make cleanup explicit." (OKF `deep-module-lifetimes.md:40-53,69`.)
- **17.15 (PROPOSED):** "A configuration option with inherit/disable/value semantics SHALL
  use a tagged type or distinct sentinel, not a single null; the resolved configuration
  SHALL be validated once at the boundary and inspectable without exposing credentials."
  (OKF `deep-module-lifetimes.md:61-63`.)

**Acceptance:** a config fixture with one null that means both "inherit" and "disable"
must be rejected; a returned stream/iterator fixture must have an explicit early-exit
cleanup test. **Risk:** Sweet's `Pull` streams and `BodyLease` already encode ownership;
apply the review to new public modules, not retroactively.

### P14 — Observable timing scope for performance requirements (Req 18.9)

**Target:** Req 18 after P10's proposed 18.8 (currently ends at 18.7, line 297). **Proposed language:** "Every latency,
throughput, or allocation requirement SHALL name the workload, the measurement boundary,
the percentile or bound, the offered rate, and the treatment of timeouts. A target without
these fields SHALL be labelled `[design]` and excluded from release gates." (OKF
`requirements-as-observable-contracts.md:43`; consistent with DR-23 and Req 18.7's 3%
variance gate.) **Acceptance:** the roadmap performance gate rejects a row missing any
field; the existing `[design]` targets are explicitly labelled. **Risk:** none material;
this codifies DR-23.

### P15 — Requirement/rule registries (NEW-SPEC artifact)

**Target:** new files `verification/registry/requirements.json` and
`verification/registry/rules.json` (not a new spec package). **Why NEW-SPEC:** it adds a
machine-readable spec artifact with its own ID namespace and owner, which must be
reconciled with `invariants.json`, `targets.json`, `assumptions.json`, and
`diagnostic-catalog.md`.

**Proposed shape:** `requirements.json` rows = {requirement_id, owner_spec, criteria_digest,
evidence_ids[], distinguishing_test, gap_marker}. `rules.json` rows = {rule_id, defect,
scope, mechanism, benign_example, near_miss, negative_control, toolchain_digest}.
**Acceptance:** `verification/sweet verify --pr` joins both and reports unvalidated
requirements and rules missing a benign control. **Risk:** duplicate sources of truth —
either derive from the specs or make the registries authoritative; do not maintain both by
hand (Sweet's "zero shadow manifests" rule, `.kiro/specs/README.md` line 25).

## Rejection / quarantine list

| ID | OKF claim | Why not copied |
|---|---|---|
| Q1 | pytest `monkeypatch`, fixtures, Hypothesis, Testcontainers mechanics (`test-contracts.md:39-49`) | Python/tooling-specific; Sweet is pure-Mojo under N1. Import the *principle* (separate decisions from effects; fakes need contracts), not the tools. |
| Q2 | "One assertion per unit test" (`test-contracts.md:268`) | OKF itself qualifies it: "One logical assertion can require several checks… Do not split a coherent behavior" (`concepts/testing.md:33`). Reject as a hard rule. |
| Q3 | Coverage percentage as a correctness gate (Sweet Req 21.5/21.6; OKF's "100% coverage" critique at `test-contracts.md:206`) | OKF: coverage is a search signal, not a score (`test-contracts.md:57`). Demote to reporting (P3); do not import 100% coverage dogma. |
| Q4 | Kiro/OpenSpec command names and phase-locked workflow (`requirements-as-observable-contracts.md:96-120,817-851`) | Version-sensitive operational instructions; conflicts with Sweet's S1 design/formal-first hold (`.kiro/specs/README.md:10-13,52-66`). Keep only EARS *wording* rigor. |
| Q5 | FastAPI DI, Pydantic, `typing.Protocol`, OWL, Postgres legal-graph schema (`pattern-boundaries.md:34-36`; `knowledge-contracts.md:70-180`) | Not Mojo, not Sweet's domain. Keep the structural principle (dependency inversion at the edge; closed-world validation ≠ inference) only. |
| Q6 | SDLC "vibe coding" productivity stats, GEPA/LLM-judge prompt tuning (`requirements-as-observable-contracts.md:1360-1526`; `evaluation-contracts.md:145-180`) | Evaluator internals and vendor claims, not framework spec; OKF itself records the METR 19%-slower caveat (`requirements-as-observable-contracts.md:1479-1483`). |
| Q7 | TigerStyle/MISRA/JSF as a universal standard (`engineering-constraints.md:42`; originals 375-419) | OKF explicitly warns against merging incompatible policies into a pretend universal standard. Adopt the *practice* (bounds have responses, assertions ≠ validation), never a compliance claim. |
| Q8 | OKF `revisions/` as operational instructions | Both revisions are dated correction records (`revisions/index.md`); use only their evidence-discipline lessons (observed config, falsifying observation, counters ≠ cause), never their Linux/PyTorch specifics. |

## Open decisions for the owner

1. **O1 — Mojo release-assertion semantics (blocks P6).** Does `assert`/`debug_assert`
   compile out on the pinned 1.2.0 release profile? Requires an S1-gated probe; until
   resolved, EV-ASSERT-* stays report-only.
2. **O2 — Requirement ID policy (blocks P1/P2/P15).** Keep positional "Requirement N /
   criterion N.M" with append-only rules, or introduce stable `REQ-*` IDs? If stable IDs,
   reserve the namespace and define the retirement→migration rule.
3. **O3 — Coverage gates (blocks P3).** Keep Req 21.5/21.6 as release gates, or demote to
   reporting and gate on distinguishing tests (recommended)? Changing a gate changes the
   release contract.
4. **O4 — Registry location (P15).** New `requirements.json`/`rules.json`, or extend
   `invariants.json`/`targets.json`? Sweet forbids shadow manifests (`.kiro/specs/README.md` line 25).
5. **O5 — Benign-control scope (P7).** Require a benign must-pass example for every rule,
   or only for rules promoted to blocking tiers?
6. **O6 — Evidence independence accounting (P9).** How should one experiment that feeds
   several claims be counted — once, or once per claim with shared lineage? Owner policy.

## Appendix — chosen-ones (systems insights for the spec rationale)

- **The best test seam is temporal, not structural.** Ask what must remain true after an
  interruption; if the answer needs a private call sequence, the abstraction is too shallow
  (`test-contracts.md:59-61`). Sweet's simulation regressions are the durable explanation;
  the generated trace is evidence *for the bug*, the minimized fixture is the explanation
  (`test-contracts.md:51`). This is why `sweet-simulation` should own the contract-test
  vehicle and Req 21 should point at it.
- **A green leaf test cannot prove the aggregate.** In cgroups, leaf `cpu.stat` hides
  ancestor throttling (`revisions/cfs-quota-throttling-2026-11-05.md:44`). The same shape
  appears in Sweet: a per-core metric cell can be healthy while the merged scrape-merge
  key exposes a tail (Req 24.1, sweet-observability M1-M10). Never let a per-core pass
  stand in for a process-level claim.
- **Declared configuration is not observed configuration.** Read the running artifact, not
  the manifest (`revisions/cfs-quota-throttling-2026-11-05.md:36`). Sweet already encodes
  this as "compiled support vs configuration vs live availability" (AX-02.2) and "never
  imply an offline kernel probe succeeded." The same rule must apply to evidence rows:
  name the build/backend/kernel actually observed (EV-IND-3).
- **A digest proves bytes, not truth; correlated citations are one experiment.**
  `knowledge-contracts.md:39` is the anti-confidence-inflation rule. Sweet's release
  denominator must count unique experiments, or three reports citing one pilot will read
  as three confirmations (EV-IND-1/2).
- **The dangerous bound is the silent one.** A bound that returns 413 is safe; a bound
  whose overflow becomes a partial result or a tail-latency spike is the one that corrupts
  (`engineering-constraints.md:34`). ARCH-009 should rank bounds by "does overflow have a
  named response," not by whether the number is documented.
- **Defaults encode three states, not two.** A single null meaning both "inherit" and
  "disable" is a latent ambiguity (`deep-module-lifetimes.md:61-63`). Sweet's
  `env_precedence` escape hatch (Req 17.8) is the same shape; P13 generalizes it before a
  second config surface invents a second null.
- **Retry identity is the retry contract.** A timeout can mean the effect completed but
  the reply was lost (`deep-module-lifetimes.md:38`); that is why `Outcome::Abort` must be
  structurally un-retryable and why an idempotency key — not a boolean `retryable` flag —
  is the contract (ARCH-011).
- **A rule without a benign must-pass example is an unexamined obstacle.** The most
  expensive rules are the ones that block correct code (`engineering-constraints.md:56,60`).
  Sweet's style ratchet already demands a failing control; adding the benign twin is the
  difference between "the tool fired" and "the rule is true."
