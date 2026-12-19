# Architecture checks

Require stable IDs, owner, source location, repair and recheck for each boundary. Reject direct and aliased violations. Unknown ownership or reachability prevents automated removal. Treat generated code and test-only adapters as distinct targets.

| ID | Rule |
|---|---|
| ARCH-001 | Handlers depend on ports, never reactor internals |
| ARCH-002 | No blocking calls on the request path |
| ARCH-003 | Raw allocation belongs in designated memory modules |
| ARCH-004 | No request borrows in background queues |
| ARCH-005 | Resolve dependencies before serving |
| ARCH-006 | Declare a closed failure set per operation |
| ARCH-007 | Disabled logging avoids expensive arguments |
| ARCH-008 | Disclose assumption and verification bound changes |
| ARCH-009 | Each bound names its budget owner and observable exhaustion response. Reject, backpressure, explicitly partial output or abort as a defect. Justify sharing a limit between budgets. |
| ARCH-010 | Rejected state, task and scheduler transitions perform no business effects. Cleanup and bounded diagnostics remain permitted. |
| ARCH-011 | Retries and hedges preserve one logical identity and distinct attempt IDs. Duplicate acceptance cannot commit a second effect. |
| ARCH-012 | With explicit inputs fixed, varying ambient request context cannot change a pure helper's result. |
| SW301 | Keep foreign libraries out of shipped code |

Read the [design](design.md) and [acceptance tasks](tasks.md). The [evidence contract](../formal-verification-methodology/design.md) applies to each claim.

For each architecture or style rule record owner, rationale, scope, trigger, diagnostic,
repair, enforcing mechanism and pinned tool version. Require a failing example for the
intended reason, a benign near miss that passes and a normal passing case before making
it a gate. An ownerless queue limit fails ARCH-009. A documented bounded partial page
with continuation passes. Behavioral rules need boundary observations when static
analysis cannot establish them. Keep uncalibrated heuristics advisory.

## Specification references

**Draft enforcement contract.** The [specification index](../README.md#authority-and-evidence)
defines the four roles. These checks remain advisory until calibrated. The current
source scanner does not establish compliance.

| ID | Trigger and required behavior | Distinguishing example |
|---|---|---|
| SPEC-REF-01 | For a local Markdown reference, resolve the target relative to the declaring file at the reviewed revision. Report missing files, anchors or owners. | A link to the retired combined package needs a live owner. A Git revision cited as history is not a working-tree path. |
| SPEC-REF-02 | For binding language, require a live owning criterion or constitutional principle. Flag rules delegated to research, examples, tooling or status reports. | R5 can explain the origin of D4. The logger ledger defines D4. |
| SPEC-REF-03 | Keep evidence, provenance and navigation distinct. If prose is ambiguous, ask for classification in review and show both locations. | A link to a parser is legitimate evidence of an observation. “Accept whatever this parser accepts” delegates the contract. |
| SPEC-REF-04 | For each finalized behavior identify its stable criterion or owning section, scope, applicable evidence and remaining obligations. Resolve referenced IDs in their owning namespaces. | A release policy may have no model. A reference to a missing formal claim must surface even if a different package uses a similar ID. |
| SPEC-REF-05 | Compare current environment claims to the Pixi manifest and lock. Require release and implementation claims to cite matching evidence and admission. | Preserve a dated compiler diagnostic. Flag a current release assertion inferred from a model, checked box or successful review. |

### Architectural review of SPEC-REF-01…05

- **Identity** — Key the relationship by the source criterion, target, role and reviewed revision. Identical titles alone establish no equivalence.
- **Authority** — Only the owning criterion changes behavior. A retained template cannot amend it.
- **Ownership** — The source package owns the reference. The target owner resolves ambiguity about the guarantee.
- **Lifetime** — Reconsider both inbound references and inherited obligations when a target changes, moves or retires.
- **Evidence** — A moved contract must invalidate its old live link while preserving a revision-pinned citation. Report unresolved context separately from a confirmed contradiction.

## Architectural review

### Dependency and ownership checks (ARCH-001–007, SW301)

- **Identity** — A diagnostic identifies the rule, build target and resolved dependency path. Renaming an alias preserves the underlying edge.
- **Authority** — Only a resolved, in-scope violation supports that finding. Unknown reachability blocks automatic removal. Distinguish a test adapter from a shipped dependency.
- **Ownership** — The analyzer owns the target graph and diagnostic path. The module owner supplies the repair and identifies permitted boundaries.
- **Lifetime** — Invalidate the affected graph on import, re-export or target changes. Re-evaluate consumers before retiring a finding.
- **Evidence (hypothetical)** — Hide a reactor import behind a re-export. A clean handler report alongside a resolved forbidden path would defeat ARCH-001.

### Gate promotion (ARCH-008–012)

- **Identity** — Each rule revision binds a predicate to its enforcement tier, scope, tool version and control cases.
- **Authority** — A calibrated check may gate its demonstrated scope. A heuristic stays advisory where behavior requires an observation.
- **Ownership** — The rule owner maintains the rationale, adverse case, benign near miss and reviewed bounds. The checker reports what it actually observed.
- **Lifetime** — A changed bound or predicate ends reliance on the old calibration. Preserve the earlier rationale with its revision.
- **Evidence (hypothetical)** — A rejected transition emits cleanup telemetry only. Blocking it as a business effect would expose a false positive in ARCH-010.
