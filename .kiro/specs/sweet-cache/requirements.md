# Sweet Cache requirements

> **Finalized · 2026-12-19 · Decision 6 — package boundary**
>
> `sweet-cache` owns bounded, core-local reuse of application read results,
> including admission, storage policy, expiry, eviction, invalidation and
> concurrent load coalescing. Distributed adapters are deferred. [Memory](../sweet-memory/requirements.md)
> owns allocation and capacity. [State](../sweet-state/design.md#protected-cached-projections)
> can model transitions. [Auth](../sweet-auth/design.md#88-protected-artifact-release-auth-19)
> controls disclosure. [Observability](../sweet-observability/requirements.md)
> owns instrumentation conventions. [HTTP Client](../sweet-http-client/requirements.md)
> retains HTTP caching semantics.
>
> The [read contract](#read-contract) still needs the
> [CACHE-01/02 and CACHE-03/06 cases](tasks.md) for a revoked reader on a
> shared load and retired bytes held by a lease after eviction.

The contracts below are a draft. [N1](../sweet-api-framework/native-migration.md)
and [S1](../sweet-api-framework/mojo-stability.md) apply. No uncached operation
depends on this package. Cache loss may increase read work but must preserve
business outcomes. Register the optional cache provider through
[framework Req 14.11](../sweet-api-framework/requirements.md) with explicit
lifecycle and memory dependencies. Authorization decision caches remain subject
to AUTH-13 even when they share storage machinery.

## Read contract

- **CACHE-01 · Identity.** Partition by deployment, namespace, schema, tenant,
  operation, canonical input, representation and all result-affecting context.
  For protected data include every applicable AUTH-19 dimension. Use
  [TEN-02](../sweet-tenancy/requirements.md) framing. Compare canonical bytes
  after digest lookup, including when joining a load. Bypass reuse when a
  required dimension is unavailable.
- **CACHE-02 · Authority.** Recheck each reader at disclosure, including
  followers, negative hits, stale reads and retries. A changed scope, revoked
  grant or unknown revision blocks release. Recompute only through an authorized
  read or deny. A deferred refresh needs its own
  [AUTH-21 execution identity](../sweet-auth/requirements.md#3-draft-extensions-for-protected-data-and-deferred-work).
  Never replay an effect to recover missing bytes.
- **CACHE-03 · Capacity.** Declare per-core byte, entry, in-flight load and
  waiter limits. Charge keys, values, metadata, retired leases, loads and
  waiters against the memory plan. Reserve before retaining bytes. Copy out
  request-scoped data or transfer an explicit lease. Evict eligible entries
  or decline insertion under pressure. A full wait queue returns bounded
  overload without creating another load.
- **CACHE-04 · Freshness.** Use a monotonic expiry deadline. At the deadline
  the entry is expired. Default to a miss. An explicitly allowed stale read
  requires a separate finite grace deadline, unchanged dependencies and
  CACHE-02. Serve no stale value at or after that deadline. Negative caching
  requires a scoped authoritative absence and an explicit finite TTL. Exclude
  denials, timeouts, transport failures and unresolved results.
- **CACHE-05 · Coalescing.** Share at most one active load per core, canonical
  scope and generation. Bound load lifetime independently of each caller.
  Cancellation detaches that caller only. Resolve every remaining waiter
  with its own authorization and deadline, including when the first caller
  leaves or the load fails. Never retry in a loop on admission failure.
- **CACHE-06 · Retirement.** Invalidation immediately bars new reads and
  publication by an older generation. A late completion cannot overwrite a
  replacement or satisfy a waiting reader from the old generation. Retain
  storage until the final reader and outstanding operation release it.
  Shutdown closes admission, retires entries and drains those references.
- **CACHE-07 · Durable effects.** Keep claims, inbox records, checkpoints
  and reconciliation state in their owning durable stores. Eviction, expiry,
  process restart or a changed authorization revision cannot reset an effect
  identity. Apply [TEN-02](../sweet-tenancy/design.md) to the durable key and
  AUTH-19 separately to a replayed response.
- **CACHE-08 · Observability.** Report hit, miss, bypass, stale, eviction,
  saturation, coalescing and discarded completion counts plus entry age,
  outstanding leases and byte pressure. Use bounded outcome classes. Exclude
  keys, values, credentials, tenant IDs and principal IDs from metric labels.

## Architectural review

| Question | Answer for a protected read |
|---|---|
| Identity | CACHE-01 scopes the reusable result. CACHE-07 preserves the underlying effect through permission changes. |
| Authority | CACHE-02 requires a current decision per recipient immediately before release. |
| Ownership | CACHE-03 charges the owning core until all retained bytes and waiter records are released. |
| Lifetime | CACHE-04 and CACHE-06 close eligibility before reclaiming storage. The last reference determines reclamation. |
| Evidence (hypothetical) | A delayed refresh that restores a revoked value, or a second payment after cache eviction, would falsify the contract. See the [planned cases](tasks.md). |

| Question | Shared loads (CACHE-01–CACHE-06, CACHE-08) |
|---|---|
| Identity | Only matching canonical bytes in the same core, scope and generation share a load. Each waiter keeps its deadline. |
| Authority | Check deferred refresh authority independently. Check generation before publishing and each remaining reader before delivery. |
| Ownership | The core reserves load and waiter capacity independently of the initiating caller. Copy request bytes or take a lease before detaching. |
| Lifetime | Caller cancellation removes one waiter. Invalidation bars the old completion immediately. Charge retired bytes through the last operation and reader release, including during shutdown. |
| Evidence (hypothetical) | Cancel the leader, invalidate, publish a replacement and resume the old load. A follower receiving the old bytes or a lease charge disappearing before completion would violate retirement. |
