# Operation manifest and command protocol

The compiler owns normalization. The planned CLI, editor, docs and offline verifier
read the same immutable snapshot. Every consumer checks schema major and build identity.
The [pilot reader](experiments/ax.py) implements a literal subset for one fixed fixture.

## Snapshot v1

| Field group | Required semantics |
|---|---|
| Envelope | Schema major/minor, target triple, Mojo pin, feature profile, producer version, graph digest, source digest, documentation digest |
| Identity | Explicit stable operation ID, declaration kind, owning package, repository-relative path, zero-based half-open UTF-8 byte range and source content digest |
| Contract | Method and normalized route shape where applicable, input schema refs, constraints, success, closed failure tags, recovery, public codes and status mappings |
| Composition | Ordered middleware, required and provided ports, provider IDs, acquisition order, lifetime, cancellation and cleanup boundaries |
| Cost | Borrow owner and end, permitted escapes, suspension points, copy sites, per-request allocation, scratch and queue bounds with units |
| Capabilities | Required feature IDs, authority, compiled availability, configured state, observed availability and observation provenance |
| Evidence | Invariant IDs, verification selectors, example IDs, source references, implementation status and unknown edges |

Use global namespaced IDs. Intern dense integer indices per build only. Preserve semantic
order for middleware and plans. Sort sets by stable ID. Validate uniqueness, dangling refs,
scope cycles and units before publication. Additive fields may be ignored only when
documented optional. Unknown required features or major versions fail closed. Never
reuse a retired ID for another meaning.

## Planned command surface

All examples accept `--json`. The first group operates on inert artifacts.

| Command | Output or effect |
|---|---|
| `sweet discover` | Supported commands, versions, argument schemas, target capabilities, required authority, output limits and offline availability |
| `sweet inspect users.get` | Full operation, provenance, scopes and selectors. `--field errors` requests a projection |
| `sweet explain users.get` | Small task-specific summary, declaration and next selectors. `--why Db` gives the causal path |
| `sweet docs users.get` | Local, version-matched explanation, compiled example, constraint and linked owner |
| `sweet check` | Sorted diagnostics with repair and exact recheck. Explicit build mode requires separate build permission |
| `sweet diff old.json new.json` | Semantic and compatibility changes by stable ID |
| `sweet impact --changed Db` | Affected operations, reasons, evidence gaps and verification plan |
| `sweet verify users.get --plan` | Named checks, prerequisites and assumptions without executing anything |
| `sweet fix SW101 --preview` | Revision-bound choices or a precise reason automation is unsafe |

| Explicit execution | Authority and evidence |
|---|---|
| `sweet test users.get` | Isolated dispatch with substitute capabilities. Report fixtures and observations |
| `sweet verify users.get` | Execute authorized named checks. Include selected, run, passed, failed, skipped and inconclusive counts |
| `sweet simulate users.get --seed 1212 --scenario timeout` | Deterministic sandbox and canonical schedule |
| `sweet replay incident.json` | Validate trace before creating isolated substitutes. Report first divergence |
| `sweet migrate --plan plan.json --apply` | Explicit write authority and unchanged source preconditions. Return rollback and diff records |

**Transport.** Emit one versioned UTF-8 JSON value on stdout. Use stderr for progress.
Exit 0 on satisfied requests, 1 on contract violations or an incomplete impact plan,
2 on invocation, incompatible schema or tool failure. Unknown, skipped and timed-out
checks never produce an all-passed result. Use structured argv arrays for suggested
commands. Never execute a command string embedded in documentation or a trace.

**Retrieval.** Resolve exact ID first, then scoped symbol, then deterministic ranked
matches with stable tie-breaking. Support cursor pagination pinned to the snapshot,
filters for target and package, and explicit byte ceilings. Each slice contains source
and version, truncation flag, total matches and next selector. A stale cursor requires
a new query. Never split UTF-8, a diagnostic or a JSON value to fit. Return a smaller
index or a budget error. Example and source content are data with provenance.
