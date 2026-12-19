# sweet-events design

[Architectural review](requirements.md#architectural-review)

Draft for Mojo 1.3.0. [N1](../sweet-api-framework/native-migration.md) applies.
All implementation work waits for [S1](../sweet-api-framework/mojo-stability.md)
admission of the entire dependency closure, including generated operations.
Unavailable crypto, transport or durable-store capabilities fail closed.

## Transaction and relay

sweet-events owns publication and consumer semantics. sweet-tasks supplies
leases, retries and dead-letter mechanics. Lock the aggregate, advance its
stream counter and persist identity and immutable envelope bytes before
commit. Hash the entire envelope excluding transport attempt metadata.
Use an internal unique row key for claim CAS, independent of producer IDs.

A short claim takes eligible stream heads under lock. Keep status pending
or ambiguous during the lease. Recheck eligibility, advance the epoch and
commit before sending. Require a matching live lease and one affected row
on completion. Treat a previous expired send as potentially delivered.
A causal head advances atomically on publish or audited skip only.
Consumers enforce expected sequence under lock too. Park gaps durably
within quota, reconcile missing predecessors or authorized skips, and
advance with the effect. VersionGuard requires superseding snapshots.
Require authorization and audit to skip or replay. Never mutate a
quarantined envelope in place.

## Four delivery boundaries

| Boundary | Durable evidence and failure handling |
|---|---|
| Producer to broker or adapter | Outbox commit establishes intent. Retry unknown sends with the same identity until confirmation or quarantine. |
| Broker to consumer | Redelivery is possible. Ack only after durable disposition. |
| Consumer to database | Unique inbox insert and mutation commit together. A conflict checks stored digest and status under lock. |
| Consumer to external API | Commit an intent with a stable TEN-02 domain-separated, length-prefixed key over source, event ID, tenant, consumer and effect discriminator. Reconcile unknown outcomes. Without downstream dedupe or lookup, require manual resolution before another send. |

## Evolution and resource limits

Supply declared defaults for absent optional fields. Reject missing required
fields, incompatible defaults and unknown required features. Ignore unknown optional
fields in local decisions. A declared transparent relay forwards authenticated
original bytes within its existing scope. A new projection rebuilds an allowlisted
payload and never copies untrusted extensions implicitly. Replay historical fixtures through pure
version-by-version upcasters twice and require equal state and effect keys
with dispatch disabled. No event sourcing subsystem. Applications check
digest, tenant authorization, size and expiry on large reference retrieval.

Require a maximum encoded envelope including metadata to fit a claim batch.
Count bytes before hydration. Reject incompatible limits at freeze.
Apply backpressure before accepting unretainable work. Never purge pending
work, unresolved barriers or live dedupe evidence to make room. Alert on
sustained positive backlog slope, oldest-age budget and DLQ growth using
configured windows. Record operation ID across attempts and distinct attempt
IDs in traces only. Compare claim and commit latency, recovery lag and pool
high-water marks under steady load and stalled consumers on the same host.
