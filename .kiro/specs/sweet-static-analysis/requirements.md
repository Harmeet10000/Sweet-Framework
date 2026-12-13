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
| SW301 | Keep foreign libraries out of shipped code |

Read the [design](design.md) and [acceptance tasks](tasks.md). The [evidence contract](../formal-verification-methodology/design.md) applies to each claim.
