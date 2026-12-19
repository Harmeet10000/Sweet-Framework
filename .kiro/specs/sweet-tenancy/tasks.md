# Sweet tenancy acceptance plan

[Architectural review](requirements.md#architectural-review)

Draft backlog only. S1 and N1 apply. Target Mojo 1.3.0.

- [ ] TEN-01 — Exercise a valid foreign issuer asserting another tenant, conflicting Host/path/header/baggage and missing message tenant. Assert rejection before scoped I/O and quarantine without dispatch.
- [ ] TEN-02/07 — Interleave tenants on one core and multiplexed connection. Poison arenas between parks, cancel one stream, reuse its slot and deliver its stale wake. Check event ownership, WS/SSE fan-out, queue handoff and secret wiping across all exits. Inspect logs, dumps, metrics, traces and error bytes.
- [ ] TEN-02/04 — Try component splits (ab,c) and (a,bc), malformed lengths and forced digest collisions. Warm identical and semantically similar queries across tenants. Revoke membership before replay. Compare actual bodies, citations, counts and exports for leaked facts, including Superset post-filtering.
- [ ] TEN-03 — Independently revoke a role, session and object-only tuple after enqueue. Fire on primary and on a replica satisfying only the enqueue floor. Require no effects in every case, including retries and forged foreign resource IDs. Drop each freshness proof independently.
- [ ] TEN-03 — Remove a role with a live token. Check route rejection within the revocation bound. Saturate subject and tenant watermark buckets with skewed timestamps. Require strict timestamp floors, rejection of previously stale tokens and successful fresh login for unrelated lower-counter users after the floor.
- [ ] TEN-05/06 — Reject bare and alternate-tenant foreign keys at freeze. Attempt foreign inserts and updates through HTTP and directly in SQL. Compare absent and foreign responses and timing distributions, including unique conflicts and redacted warning events.
- [ ] TEN-05 — Remove application predicates in an isolated fixture. Verify RLS alone blocks reads and writes across tenants, including extra permissive policies, empty GUC and SQL metacharacters in bound IDs. Fail production startup for owner, superuser, bypass role, missing FORCE or incomplete restrictive checks.
- [ ] TEN-05 — Return a connection mid-transaction, then reuse for another tenant. Assert rollback, reset and no inherited visibility. Inject reset failure and require socket disposal.
- [ ] Capacity review — Saturate one shared queue lane with costly work. Compare unrelated tenant progress, bounded memory and retry admission against the Tasks Req 8 share and shedding bound.
