# Verification and release evidence

1. Register stable property IDs, owner, precise predicate, human claim, scope, preconditions, witnesses, mutation and source mapping. Record revision, dependency fingerprint, command and observed result on each run.
2. Separate specified, model checked, theorem proved, implementation validated and implementation proved. A result applies only to its stated bounds. Reject skipped required checks, stale mappings, admitted proofs and unexpected failures.
3. Preserve minimized regressions. Each optimized implementation needs an independent reference and named policy deviations. Require a reviewed change when assumptions, bounds or the denominator change.

Read the [design](design.md) and [acceptance tasks](tasks.md). The [evidence contract](../formal-verification-methodology/design.md) applies to each claim.

## Contract trace

> **Finalized · 2026-12-19 · Decision 3.** Start with the full set of criteria in
> the owning specifications. Join them to the [existing invariant index](../../../verification/registry/invariants.json)
> and derive the trace, including criteria without links. A criterion can require
> several kinds of evidence without having a formal invariant.
> V-SPEC-01…03 still require a complete trace and an observation that editing
> one criterion invalidates its dependent results while preserving unrelated ones.

- **V-SPEC-01.** For each normative criterion expose a stable package-qualified ID,
  source anchor, owner, distinguishing obligation IDs, scope and explicit gap reason
  where uncovered. Specifications remain authoritative. Derive this view from the
  owning specs and existing invariant index. Extend that index for relationship fields.
  Never maintain a second copy of the criteria or a shadow manifest.
- **V-SPEC-02.** Bind each result to the normative text and mappings it exercised,
  including applicable inherited clauses. A changed digest makes that result stale even
  when the executable has identical bytes. Reuse unaffected results only within their
  original bounds.
- **V-SPEC-03.** Report unmapped, stale and unsupported requirements as
  `specified-unvalidated` with cause. A suite name, archival note or generated test
  alone supplies no result. Preserve the five evidence classes and report gaps beside
  them, including the missing fraction of the denominator. Each claim may link to
  multiple evidence records and each record may support multiple claims.

## Evidence by failure mode

> **Finalized · 2026-12-19 · Evidence selection only**
> [Principle XI](../../../sweet/.specify/memory/constitution.md) and
> [framework 21.7–12](../sweet-api-framework/requirements.md#requirement-21-testing-support)
> govern this choice. V-SPEC-01…03 record scope and gaps. This decision
> supplies no missing result or checked refinement.

**V-EVID-01.** For each changed criterion, identify a failure, an observation
that distinguishes it and a nearby case that must keep working. Combine rows
when a feature crosses boundaries. Record the reason for any exclusion.

| Failure | Evidence required before claiming the relevant behavior |
|---|---|
| Wrong local decision, limit or error | Targeted unit cases at the boundary, including equality and the adjacent case |
| Mismatch between modules or external systems | Integration against the actual adapter and an observed interaction across the boundary |
| Authorization, durable effect, scarce lease or irreversible loss | The independent contract, real integration and end-to-end paths required by framework 21.8–9 |
| Illegal transition, reordered completion, stale owner | State property or model, adversarial traces and a control that violates the property. Bind production observations separately to claim correspondence |
| Cancellation or partial failure | Inject the failure while a resource is held. Observe cleanup count, delivered effects and the surviving owner |
| Allocation, throughput or latency regression | Specified workload, counters or distribution, target, comparison and the applicable variance gate |
| Documentation or policy drift | Trace a representative decision to its live criterion. Demonstrate which conflicting interpretation review would reject |

**V-EVID-02.** Drafting records planned evidence and pending obligations. On
execution, record the revision, assumptions, scope and actual outcome for each
obligation. An unexecuted plan, green review check or aggregate coverage value
cannot discharge a missing case. Observe pre-admission artifacts separately.
Only a checked refinement establishes the implementation proof class.

For the [first candidate](../sweet-api-framework/mojo-stability.md#first-slice-candidate)
trace framing and readiness independently. A correct parser cannot establish
safe slot reuse. An old readiness notification must leave the replacement
connection's write offset unchanged.

## New candidate test obligations

For each new candidate, pair a negative case with a preservation test for the
neighboring behavior that must survive. For durable effects require an independent
state model and a property test comparing committed state and observable effects
after each step. Include failure before commit, lost acknowledgement after commit,
restart and duplicate delivery. Preserve the original committed result and check
effect multiplicity against the declared delivery contract.

## Architectural review

### Contract trace (V-SPEC-01–03)

- **Identity** — The stable criterion ID survives a move. The digest of its normative clauses, inherited obligations and mappings identifies what was examined.
- **Authority** — A result supports only its declared evidence class and bounds. A required gap, skipped check or stale mapping blocks promotion.
- **Ownership** — The package owns the criterion. The registry owns links to obligations. The reporting tool derives the denominator from all applicable criteria and exposes missing links.
- **Lifetime** — A changed predicate invalidates affected results at that revision, even if all executable bytes match. Preserve unaffected evidence within its original scope.
- **Evidence (hypothetical)** — Change a limit from strictly below 4096 to inclusive. Reusing the prior result as fresh without accounting for the new boundary would violate V-SPEC-02.

### Regression preservation (requirements 1–3)

- **Identity** — Preserve the property ID, minimal witness, negative control and input fingerprint together.
- **Authority** — Only a reviewed change can replace assumptions or bounds. An optimized implementation cannot serve as its own independent oracle.
- **Ownership** — The property owner specifies the predicate and deviations. The runner records the observed outcome, invocation and revision.
- **Lifetime** — Keep the failing witness after a repair. A later run supersedes the current status for its inputs without erasing the historical failure.
- **Evidence (hypothetical)** — Reduce the explored bound and present the smaller run as covering the old state space. An unchanged green status would conceal lost coverage.
