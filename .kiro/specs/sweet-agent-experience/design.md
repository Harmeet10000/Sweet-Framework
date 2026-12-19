# Sweet agent experience architecture

[Architectural review](requirements.md#architectural-review)

Start with the [requirements](requirements.md), [implementation sequence](tasks.md) or
[reproducible experiments](experiments/README.md). This is a product design. Commands
beginning with `sweet` describe intended behavior. Only commands in the experiment
runbook are available today.

## The decision

Use the [framework operation](../sweet-api-framework/design.md#what-sweet-takes-from-effect)
as the unit of discovery, repair and testing. A human and a coding agent should answer
the same question from the same facts. Given a changed operation, identify its possible
failures, effects, owners and smallest safe verification set without starting a server.

```text
Typed declarations + provider composition + build capabilities
                         │
                  frozen operation table
                  ┌──────┴──────┐
              hot dispatch     semantic graph + source map
              codecs, slots       ├── CLI, diagnostics, local docs, editor
              worker ports        ├── semantic diff, impact, migrations
                                  └── check selectors and evidence references

TLC counterexample ─┐
Simulator schedule ─┼── versioned event history ── isolated Mojo replay
Opt-in recording ───┘                                  │
                               minimized regression + invariant ID
```

The graph captures the declared contract. Compiler facts, conservative analysis,
configured capabilities and runtime observations have separate provenance. Never infer
that an arbitrary Mojo function has no hidden effects from its return type alone.

## Build and query

1. Design a typed builder for explicit IDs, types, error tags, scope and source
   ranges. Defer compiler extraction and arbitrary source rewriting until the
   exact public interfaces pass [S1](../sweet-api-framework/mojo-stability.md). Reject an ambiguous or partial binding. Never require
   users to maintain a second hand-written manifest.
2. Compose in declaration order. Subtract only successfully provided ports downstream.
   Retain middleware failures and provider input edges. Remove an error only at explicit
   recovery and include recovery dependencies. Model cancellation and defects separately.
3. Validate graph and module policy. Emit specialized calls and compact tables for the
   worker. Generate tooling artifacts in a separate build step with no runtime registry.
   A code digest and separate documentation digest allow a spelling correction to
   invalidate docs without claiming a contract change.
4. Publish the versioned graph, reverse index, documentation slices and source map
   atomically under a build identity. Read-only clients pin one snapshot. Concurrent
   writers publish a new generation after validation. Retire old mapped storage after
   the last reader. A query cannot carry a borrowed span across snapshot release.
5. Query one operation first. Expand along explicit edges on demand. Return identifiers,
   source evidence, uncertainty and bounded follow-up selectors. Never load a runtime
   plug-in, execute the application or scan an external service to answer a query.

## Interfaces and ownership

| Owner | Facts supplied to AX | Consumer and strong check |
|---|---|---|
| Framework and validator | Stable operation ID, input constraints, success and wire failures | [Manifest](operation-manifest.md), compiled parity including field paths |
| Lifecycle and middleware | Ordered providers, scope, acquisition failure and cleanup | [Diagnostics](diagnostic-catalog.md), reject later-stage requirements and shorter-lived captures |
| Memory and observability | Borrow origin, epoch, transfer, redaction and allocation cap | [Registry](invariant-registry.md), reject stale view and telemetry arena escape |
| Client and ORM | Required transports, deadlines, cursor leases, transaction and retry boundaries | [Impact](semantic-change-analysis.md), include transitive consumers and recovery paths |
| Scheduler and tasks | Clock domain, job identity, lease generation, delivery and commit semantics | [Replay](deterministic-replay.md), distinguish uncertain commit and confirmed delivery |
| Editor and CLI | Source revision, selection and requested authority | [Language service](language-service.md) and [codemods](codemods.md), compare diagnostics and dry-run reapplication |
| Verification | Evidence kind, assumption, bounds, tool digest and failing control | [Evaluations](agent-evaluations.md), refuse stale results and record gaps |

## Worked change

An agent tightens `users.get` from an ID maximum of 2,147,483,647 to 7.
Discovery identifies the active contract version. Inspect shows the bound, auth middleware,
`Users → Db` and the validation mapper. Preview resolves the literal at the pinned source
revision. The diff classifies an input restriction. Validate ID 7 and 8, the denied case
and absent-user case. The experiment exercises all four auth and presence combinations.
A description-only change refreshes the search index and preserves executable behavior.

For a change to `Db`, take both old and new reverse closures. Include `users.list` even if
the author only inspected `users.get`. A fixture replacing `Users` may remove the database
edge in that test graph. Keep the production graph intact. If a provider is unresolved,
return the wider plan and a diagnostic.

## Cost and failure boundaries

Inspection and editing run outside workers. Production keeps only fields required for
execution and ordinary telemetry. Unused recorder code and metadata must be absent
from a recording-disabled specialization. Opt-in capture gets owned fixed-size records
and a per-worker budget. Saturation increments a bounded counter and marks a trace
incomplete. It never stalls application work. Tool errors never change application
semantics. A release without required evidence remains blocked for the affected claim.

The [AX gate](../sweet-api-framework/implementation-roadmap.md#agent-experience-gates)
controls rollout. The [prototype](experiments/README.md) demonstrates limited feasibility.
The production compiler integration, complete graph, editor service and recorder are open.
