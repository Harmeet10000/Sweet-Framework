# Sweet specification guide

Sweet is a Mojo backend framework. Small applications should read like ordinary functions.
An agent changing one endpoint should be able to determine its inputs, possible failures,
required capabilities and ownership costs without booting a server. An operator should be
able to bound its memory use even when clients stop reading.

## Start here

**Current priority · design and formal verification.** Apply [S1](sweet-api-framework/mojo-stability.md)
first. All Mojo implementation is held pending per-API stable markers. Start with the
[execution model](sweet-api-framework/execution-model.md) and [active work](sweet-api-framework/tasks.md#active-design-and-formal-work).
Run `python3 verification/check.py pipeline` for a socket-free model.

1. Check the [Mojo-only runtime decision and migration plan](sweet-api-framework/native-migration.md). It records the removed loaders, permitted OS calls and separate verification tools.
2. Read the [worked operation and runtime design](sweet-api-framework/design.md). The same operation contract drives dispatch, validation, documentation and dependency checks.
3. Read the [agent experience contract](sweet-agent-experience/design.md) for the shared semantic graph, offline tools and [runnable AX experiments](sweet-agent-experience/experiments/README.md).
4. Run `pixi run python .kiro/specs/experiments/verify.py` from the repository root. See [what this proves](experiments/README.md).
5. After S1 admission, pick a cleared item from the [implementation sequence](sweet-api-framework/tasks.md). Check the [master requirements](sweet-api-framework/requirements.md) and the relevant owner below. Use the [roadmap](sweet-api-framework/implementation-roadmap.md) for performance gates and deferrals.

| Question | Owning spec | First invariant to check |
|---|---|---|
| How can an agent understand, change and verify this operation? | [Agent experience](sweet-agent-experience/requirements.md) | One source of facts, versioned diagnostics, conservative impact analysis and replay |
| What has actually been verified? | [Verification pilots](formal/README.md) and [target index](formal/verification-status.md) | Match evidence to the exact property, bounds and implementation |
| What may this operation do? | [Framework](sweet-api-framework/design.md) | Declared success, failures and required ports agree with the implementation |
| When can this storage be reused? | [Memory](sweet-memory/requirements.md) | A timeout ends a wait. In-flight I/O keeps its own storage |
| Who starts and stops each provider? | [Lifecycle](sweet-lifecycle/requirements.md) | Start dependencies before dependents and unwind partial starts |
| What crossed the wire? | [Validator](sweet-validator/requirements.md) | One schema, bounded diagnostics, field-level paths |
| Can this call retry? | [Client and logger](http-client-and-logger-enhancement/requirements.md) | Replayable payload, allowed operation and remaining deadline |
| Can I retain this row? | [ORM](mojo-orm/requirements.md) | Cursor view or owned copy, with an explicit session lifetime |
| Was this job committed? | [Tasks](sweet-tasks/requirements.md) | Local acceptance and confirmed commit have different receipts |
| What time is it? | [Scheduler](sweet-scheduler/requirements.md) | Absolute monotonic deadlines, civil time for cron |
| What can we explain after cancellation? | [Observability](sweet-observability/requirements.md) | Stable operation IDs, bounded dimensions and owned export records |

## Reading order when documents disagree

The master requirements and design own cross-package behavior. Each package's requirements
own its internal guarantees. Agent experience governs how every package exposes those
guarantees. [AX tasks](sweet-agent-experience/tasks.md) distinguish tested prototypes from
planned product capabilities. [Formal verification](formal-verification-methodology/design.md)
owns the meaning of evidence. Use the master roadmap for release scope, then the active task
lists. A sketch, a benchmark goal or a checked box is insufficient evidence of shipped behavior.
Earlier package examples using pre-1.2 syntax are pseudocode. For working syntax use compiled
fixtures. The [prior master drafts](sweet-api-framework/history/design.md), [Grok transcript](grok-session-transcript.md)
and [research synthesis](../../docs/research/11-synthesis-spec-merge-proposal.md) preserve reasoning and alternatives.
Do not implement their superseded checklists. The [constitution](../../sweet/.specify/memory/constitution.md)
still governs project work. This revision retains DR-01 (pinned Mojo), DR-02 (Flare as a study),
DR-03 (one schema source and no V1 gateway), and the measurement gates. Decision N1 supersedes foreign-library choices in older
research and checklists. All runtime fallbacks must also be Mojo.

## Execution guides

- [Verification and gates](sweet-verification/requirements.md) · [Simulation](sweet-simulation/requirements.md) · [Architecture checks](sweet-static-analysis/requirements.md) · [Agent tooling](sweet-agent-tooling/requirements.md)
- [Validator and Settings port](sweet-validator/design.md) · [Session audit](session-audit.md)

**Current evidence.** The Linux bootstrap uses a [Mojo request parser](../../src/sweet/http/parser.mojo), [epoll worker](../../src/sweet/reactor/epoll.mojo) and exact path dictionary. The response owns its bytes. One response can be pending per connection. Persistent connections retain unread input across writes. See [the native migration](sweet-api-framework/native-migration.md) for the remaining protocol and release work.
