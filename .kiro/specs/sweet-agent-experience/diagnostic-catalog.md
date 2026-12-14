# Diagnostic catalog v1

Stable IDs belong to the rule. Wording and location may evolve. The producer emits
one record reused by JSON, terminal and editor. Include severity, operation ID, rule ID,
source digest and range, causal edges, expected and actual facts, related locations,
owner, safe repair or available alternatives, recheck argv and evidence status.

| Code | Condition | First useful action |
|---|---|---|
| SW101 | Missing required port | Show shortest missing path. Choose a provider at the composition root |
| SW102 | Provider cycle | Show the closed cycle and the edge to separate |
| SW103 | Multiple providers | List viable candidates and explicit override scopes |
| SW104 | Lifetime or borrowed-view escape | Show both owners and required transfer or shorter scope |
| SW105 | Stage reads a later output | Show ordered stages and where the port first exists |
| SW106 | Duplicate route shape or operation ID | Link both declarations and normalized key |
| SW201 | Failure lacks public mapping | Name originating stage and add a mapper or typed recovery |
| SW202 | Implementation returns undeclared failure | Link result declaration and incompatible branch |
| SW301 | Forbidden dependency under N1 | Show introducing import, link input, loader or subprocess |
| SW302 | Unsupported capability | Show target and missing compiled or configured feature. Preserve unknown live state |
| SW303 | Module boundary violation | Show import path, owner and allowed public port |
| SW304 | Unreachable or deprecated export | Warn with reachability scope. Require independent confirmation before removal |
| SW401 | Snapshot or edit is stale | Rebuild or refresh from the specified revision and preview again |
| SW402 | Impact incomplete | Widen to the safe suite and identify the unknown edge |
| SW403 | Ambiguous or unsupported edit | Leave files intact and return candidate declarations |
| SW501 | Stale completion delivery | Inspect operation, waiter generation and original resource owner |
| SW502 | Trace incomplete, unsupported or corrupt | Reject replay. Identify first invalid record without exposing its payload |
| SW503 | Verification lacks matching evidence | Re-run the named check on the current inputs |
| SW510 | Missing or invalid authorization contract | Name the operation, protected resource type, required check/filter mode, and canonical binding; show the `AuthzContract` location |
| SW511 | Invalid authorization policy reference | Show the unknown action/resource/relation/subject type or predicate field/operator and the nearest declared schema ID |
| SW512 | Unsound authorization filter plan | Show the missing field-catalog entry, unsupported operator/relation expansion, or unbounded post-check; offer an exact plan or fail closed |

For the missing-provider fixture the causal path is `users.get → Users → Db`. Selecting a
live pool or an in-memory provider changes semantics. Offer both where compatible and
never guess the deployment choice. Include the introducing declaration and exact root.

Sort by severity, stable operation, normalized path, range and code. Coalesce duplicate
root causes with related locations. Bound huge cycles and provide continuation selectors.
Use redacted type facts in place of values. Retire codes with a documented replacement.
The [existing graph checks](../experiments/contract.py) and [AX pilot](experiments/README.md)
cover a subset. The table defines product requirements.
