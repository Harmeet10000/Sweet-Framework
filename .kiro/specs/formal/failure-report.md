# Verification failure record

Copy one record per unexpected failure. Keep the failing artifacts before replay replaces the logs. A negative control that fails on its named predicate is expected evidence.

| Field | Record |
|---|---|
| Claim | Stable ID, predicate, owner, model or theorem and mapped symbol if present |
| Inputs | Revision, dirty input digest, target, configuration, tool versions and command |
| Outcome | Failed, inconclusive, blocked or unexpected control success |
| Bounds | Domain sizes, initial conditions, fairness, deadlock setting and steps explored |
| Evidence | Report path, log SHA-256, first failing action or proof goal and raw diagnostic |
| Impact | Smallest affected operation, release gate and confidence in the mapping |
| Reproduction | Exact command, required local tools, minimized data path and original data digest |

## First divergence

| Step | Event and worker | Resource and generation | Before | Expected | Observed |
|---|---|---|---|---|---|
| 0 | Admission | Slot and generation | Unallocated | Owned | Record actual state |
| 1 | First divergent action | Same resource key | Last matching observation | Predicate consequence | Value from trace |

Preserve the initial state, each causal predecessor and the first divergent state. Include the closing edge for a temporal loop. For a model-only counterexample label the trace abstract. Never attach request payloads, credentials, unredacted addresses or raw memory. A control record names the deliberately changed constant, expected checker exit and exact violation. Syntax failures, missing tools and timeouts cannot satisfy a control.

## Timeout triage

Keep the original check inconclusive. Retain its elapsed time, distinct states, queue depth and memory ceiling. On a local copy reduce one dimension such as history length or number of workers. Report both configurations and counts. Restore the original domain and rerun it before promotion. Keep fairness, deadlock detection and the checked predicates intact. A smaller successful exploration cannot discharge the original obligation.
