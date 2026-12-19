# Retired Sweet drafts

Use this archive to interpret older citations. The [specification index](../../.kiro/specs/README.md)
identifies the current owners. Statements about performance, implementation status,
release scope and test policy below reflect the drafts at the time.

| Historical material | Current owner or reference |
|---|---|
| [Framework design](sweet-api-framework/design.md), [timeline](sweet-api-framework/implementation-roadmap.md) and [task IDs](sweet-api-framework/tasks.md) | [Framework](../../.kiro/specs/sweet-api-framework/design.md) and [active tasks](../../.kiro/specs/sweet-api-framework/tasks.md) |
| [Formal methodology](formal-verification-methodology/design.md) | [Evidence contract](../../.kiro/specs/formal-verification-methodology/design.md) and [command guide](../../verification/README.md) |
| [Combined client and logger requirements](http-client-and-logger-enhancement/requirements.md), [design](http-client-and-logger-enhancement/design.md) and [tasks](http-client-and-logger-enhancement/tasks.md) | [HTTP client](../../.kiro/specs/sweet-http-client/requirements.md), [logger](../../.kiro/specs/sweet-logger/requirements.md) and [DR-19 ledger](../../.kiro/specs/sweet-logger/design.md#12-dr-19-regression-ledger) |
| [Grok transcript](../research/grok-session-transcript.md) | [Research provenance](../research/README.md) |

## Recovering original citations

Commit `ba1a10888f8c4bc95925a4bb431a01e45050a958` preserves the original
paths, line numbers and link destinations. Read a cited file without switching
branches or overwriting the working tree.

```sh
git show ba1a108:.kiro/specs/session-audit.md
git show ba1a108:docs/research/okf-swarm/drafts/sweet-events.md
```

The session audit records a dated assessment. For current work selection use
the [framework tasks](../../.kiro/specs/sweet-api-framework/tasks.md) and
[evidence requirements](../../.kiro/specs/sweet-verification/requirements.md).
The old `.kiro/specs/formal/` command aliases pointed to the same files under
[`verification/`](../../verification/README.md).

The three candidate documents survive in Git under
`docs/research/okf-swarm/drafts/`. Use the matching filename for
[sweet-events](../../.kiro/specs/sweet-events/requirements.md),
[sweet-tenancy](../../.kiro/specs/sweet-tenancy/requirements.md) or
[sweet-webhooks](../../.kiro/specs/sweet-webhooks/requirements.md), followed by
`.md`. The linked packages contain the current drafts.
