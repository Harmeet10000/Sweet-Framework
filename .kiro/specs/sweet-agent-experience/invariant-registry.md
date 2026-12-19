# Invariants and verification evidence

[Architectural review](requirements.md#architectural-review)

[The machine-readable seed registry](invariants.json) binds four pilot properties to
their owners and reproducing commands. The [external verification index](../../../verification/registry/invariants.json) joins these IDs to check targets and assumptions. The product shall derive a bidirectional index
from package-owned definitions. Preserve existing identifiers such as INV-M5 and INV-L2.
An operation references an ID. Only its owner defines the rule.

## Production entry

Include stable ID and aliases, package and owner, statement, scope and source range,
assumptions and counterexamples, affected operation and resource IDs, diagnostic codes,
trusted check IDs, dependencies, implementation mapping, positive witness and negative
controls. A retired ID resolves to its migration. Reject duplicate or dangling IDs.

Evidence is an append-only record keyed by property, graph/profile, source and toolchain
digests, command, flags, bounds and control version. Include checker status, duration,
coverage, first differing event, redacted artifact references, assumptions and expiry.
Use five evidence categories. Treat mapping as metadata and distinguish fixture replay from implementation validation per the [formal evidence contract](../formal-verification-methodology/design.md).
The seed's display commands are for human reproduction. Execution resolves only
locally trusted check definitions. Do not evaluate shell strings from a repository.

## Mutation campaign

| Fault | Required signal | Status |
|---|---|---|
| Alias full with empty or publish before writing | FIFO agreement or publication failure | [Ring pilots](../../../verification/README.md) |
| Drop release fairness | Conditional progress counterexample | [Publication model](../../../verification/tla/Publication.tla) |
| Forget a delimiter prefix | Wrong first boundary | [HTTP pilot](../../../verification/tla/HttpBoundary.tla) |
| Preserve the epoch through reset | Stale view theorem fails | [Lean pilot](../../../verification/lean/Sweet/Arena.lean) |
| Ignore waiter generation | OriginalOnly failure and wrong Mojo delivery | [AX replay](experiments/README.md) |
| Release on cancellation acknowledgement | Premature release | [Lifetime experiment](../experiments/verify.py) |
| Drop a dependency, mapping or capability check | Missing provider or unmapped failure diagnostic, or failed forbidden-dependency control | Graph fixtures partial, N1 product gate pending |
| Accept an old lease acknowledgement, skip commit confirmation or double-run cleanup | Duplicate effect, false durable receipt or second cleanup | [Lease and double cleanup controls](../../../verification/check.py) run on bounded models. Receipt mutation remains open |

Run mutations only in isolated copies. Require a passing unmutated baseline.
A killed mutant must fail the expected property. Crashes, timeouts and compile errors
are inconclusive unless that exact diagnostic is the tested property. Review equivalent
mutants separately. Report killed, survived, invalid, equivalent and inconclusive counts.
Use killed / (killed + survived) only with counts and exclusions. A surviving critical
mutation blocks its property. A missing or inconclusive critical check also blocks it.
Record every survivor as an actionable task.
