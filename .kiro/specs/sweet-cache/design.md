# Sweet Cache design

[Architectural review](requirements.md#architectural-review)

Draft for the [CACHE contracts](requirements.md). The unit of reuse is a
read result on one core. Two cores may independently load the same key.
Cross-core visibility of a revocation comes from the authoritative revision
check. A local invalidation message can accelerate removal but cannot establish
freshness.

## Lookup and publication

1. Resolve scope before lookup. For a protected projection, obtain the current
   dependency and authority revisions. If they are unavailable, bypass the
   cache and require independent authorization on the normal read path.
2. Compare canonical identity, acquire a lease, and examine the monotonic
   deadlines. A stale read within its grace window may start one refresh.
   Classify a stale result as eligible only when its dependency versions still
   match. Grace never extends an authorization snapshot.
   Readers that require fresh data wait within their own deadlines or fail.
3. For a miss, reserve a bounded load record before dispatch. Attach matching
   followers to that record. The cache owns the operation and copies or leases
   its inputs independently of the first request. Its deadline cannot be
   extended by new arrivals.
4. Serialize publication and invalidation on the owner core. Compare the exact
   load token, slot generation, scope and dependency revisions before publishing.
   A timed-out or superseded token loses publication rights. Never reuse a token
   while a late completion can still refer to it. Discard a losing result and
   wake its waiters with a bounded failure.
5. Check eligibility and AUTH-19 for each recipient at handoff. A successful
   fill is insufficient authority to release a result. Transfer a lease to
   the consumer until its final use, including pending transport writes.
   Unlink on eviction and keep retired bytes charged through the last release.

## Failure boundaries

| Interleaving | Required outcome |
|---|---|
| Caller A starts a load, B joins, A disconnects | B can still receive an authorized result. A retains no waiter or borrowed input. |
| A refresh starts, the key is invalidated, a replacement publishes, the refresh completes | Discard the old completion and preserve the replacement. |
| All values have active leases and the byte cap is reached | Decline retention. A bounded uncached read may finish within its own budget. |
| A payment commits, its reply is lost, the cache empties and the caller loses access | The durable claim survives. Deny the protected reply and never submit a second payment. |

## Open design choices

Choose the eviction algorithm, default budgets and supported stale policies
when workloads are available. No policy may extend TTL on a hit, depend on
unbounded cleanup, or count retired bytes as free. HTTP freshness, validators
and protocol-specific variation remain with the HTTP client.
