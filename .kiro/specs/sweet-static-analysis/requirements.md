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
