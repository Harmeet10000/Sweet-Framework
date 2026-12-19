# Sweet tenancy requirements

Draft for owner review. S1 and N1 remain in force. Target Mojo 1.3.0.
This contract owns isolation across layers and the negative acceptance matrix.
Auth owns identity, Guard owns admission and claims, and mojo-orm owns SQL enforcement.

- **TEN-01 — Verified origin.** Each authenticated request, multiplexed stream, WebSocket/SSE session, message, event, webhook and tenant job SHALL bind one immutable nonempty tenant from a verified credential, authenticated endpoint mapping or declared service identity. Pin external issuers to a tenant except explicitly trusted first-party multi-tenant issuers. Host, path, query, headers, body and trace metadata cannot establish authority. Reject conflicting tenant selectors before scoped I/O with 403 or quarantine. Reject unclassified routes at freeze.
- **TEN-02 — Propagation.** Carry TenantContext per stream, request, message and firing through every suspension and handoff. Partition fan-out, cache, rate buckets, claims, queues and inboxes by tenant using TenantScope. Never inherit context from a worker, logger, batch or pooled connection.
- **TEN-03 — Deferred work.** Enforce [AUTH-20/21](../sweet-auth/requirements.md) for every attempt. Require current credential and tuple proofs independently. System work iterates with an explicit least-privilege service identity and separate transaction per tenant.
- **TEN-04 — Disclosure.** Apply AUTH-19 to every protected cache and replay. Mismatched scope, unproven revisions or unchecked Superset data SHALL never reach the caller.
- **TEN-05 — Data isolation.** Require application predicates plus PostgreSQL RLS on tenant tables in the isolated deployment profile. Enforce tenant-inclusive uniqueness, source-bound foreign keys, transaction-local binding, policy and application role checks and verified reset per [design](design.md) and mojo-orm Req 8.
- **TEN-06 — Concealment.** Cross-tenant attempts SHALL emit a redacted WARNING or higher security WideEvent. Conceal foreign object existence across reads, writes and constraints. Match absent-object status, body and timing behavior including configured 404 concealment. Never expose SQLSTATE 23503/23505 or conflicting key details.
- **TEN-07 — Diagnostics.** Redact secrets and unauthorized tenant identifiers from logs, spans, events, dumps and RFC 9457 responses. Wipe secret storage on release. Forbid raw tenant metrics labels. Use bounded static cohorts admitted by CardinalityGuard or access-controlled event fields.

## Architectural review

| Question | Stream and SQL binding (TEN-01, TEN-02, TEN-05–TEN-07) |
|---|---|
| Identity | The verified tenant follows one stream through suspension. Neither socket nor database connection identifies that tenant. |
| Authority | Reject selector conflicts before scoped I/O. Bind the verified tenant in each transaction under the checked application role and enforce predicates and RLS together. |
| Ownership | The stream owns its context. The ORM borrows a pooled connection for transaction-local binding. Diagnostics receive only authorized, redacted fields. |
| Lifetime | End SQL scope at transaction end. Require verified reset before reuse. Release stream storage after the final continuation detaches and wipe secret storage on release. |
| Evidence (hypothetical) | Suspend A, run B on the same worker, then resume A. A foreign-key failure revealing B’s row to A would violate concealment even if no row was returned. |

| Question | Deferred effects and replay (TEN-02–TEN-04) |
|---|---|
| Identity | Keep the tenant partition of a claim stable through retries and permission changes. |
| Authority | Check both credential freshness and current tuple authority on every attempt. Check protected output separately at release, including Superset candidates. |
| Ownership | Hand off verified context with the message. System fan-out uses an explicit service identity and separate transaction per tenant. |
| Lifetime | Revocation blocks protected work and disclosure. Keep the claim through its owning store’s replay window and outstanding reconciliation. Release per-attempt context once all callbacks finish. |
| Evidence (hypothetical) | Remove membership between completion and replay. Returning the old response or creating a fresh effect because the revision changed would violate isolation. |
