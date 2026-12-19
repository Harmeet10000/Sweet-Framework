# Sweet language service

[Architectural review](requirements.md#architectural-review)

A Mojo service owns an immutable graph snapshot and versioned editor overlays. The CLI
and editor use the same query library and diagnostic catalog. Start with standard editor
requests. A future protocol adapter may expose the identical schemas to other clients.
Discovery describes the supported subset and minimum authority with no ambient access.

| Editor operation | AX query | Acceptance fixture |
|---|---|---|
| Hover | Explain the identified operation or port | Show success, failures, requirements and current borrow lifetime within budget |
| Completion | List compatible providers, errors or scopes | Exclude a request-scoped candidate for a worker holder |
| Definition and references | Resolve symbol identity and reverse edges | Follow renamed imports and disambiguate same-spelling locals |
| Diagnostics | Incremental check with related locations | Same code, facts and causal path as CLI on the same revision |
| Code action and rename | Preview a revision-bound change | Reject a concurrent edit and return a refreshed preview |
| Workspace symbols and docs | Query a versioned local index | Source-linked results without network or project execution |

Each request carries a snapshot and document version. Cancel obsolete computations.
Overlay edits invalidate related references, cached docs and diagnostics. Discard late
responses for older versions. Never apply a request to disk implicitly. Translate
zero-based UTF-8 byte ranges to the negotiated editor position encoding, including
surrogate pairs, combining characters and CRLF. Test round-trip positions before edits.

The [in-memory adapter](experiments/editor.py) reuses the pilot CLI's facts, converts
fixture ranges to UTF-16 and rejects stale actions. The experiment includes an emoji,
a combining mark and an invalid byte offset. The actual protocol server is pending.

If the pinned compiler cannot expose a required semantic relation, serve a clearly
labeled last-known snapshot for read-only navigation and disable affected edits.
Do not guess symbol identity. Every new editor feature ships with a CLI parity fixture,
a stale-document race and an unsupported-target case.
