# sweet-webhooks design

[Architectural review](requirements.md#architectural-review)

Draft for Mojo 1.3.0. [N1](../sweet-api-framework/native-migration.md) applies.
All implementation work waits for [S1](../sweet-api-framework/mojo-stability.md)
admission of the entire dependency closure, including generated operations.
Unavailable crypto, transport or durable-store capabilities fail closed.

## Ownership and ingress

sweet-webhooks owns provider signature profiles, timestamp policy, replay
defence and ack mapping. sweet-auth supplies admitted primitives, sweet-guard
supplies scoping and sweet-tasks owns scheduling. Freeze requires an exact
signing input, digest encoding, timestamp unit, finite tolerances and key
retirement schedule. Reject ambiguous duplicate singleton headers and
unsupported content encodings. Authenticate entity bytes after transfer
framing and before decoding. Require the dedupe ID to be signed or extracted
from authenticated bytes. Ignore unsigned routing claims. Compare all allowed
candidates without early key-dependent exit. Fail closed on unavailable
clock, unknown profile or expired keys.

Stream into capped owning-core blocks while computing the MAC. Wipe rejected
buffers and release after durable transfer. Across waits retain only checked
handles and scalar state in the pending slot. Scope inbox access by tenant,
protect payloads at rest and reap raw bytes when processing permits while
keeping digests through the full retry window. Reject admission on exhausted
storage. Return generic authentication failure for invalid signatures,
a client error for invalid authenticated schemas and retryable unavailability
on unknown commit. Never synthesize success from a cache hit.

## Dispatch and failure recovery

Use one logical consumer per inbox job. Additional consumers receive distinct
transactional intents. Check affected rows on fenced completion and roll
back all writes if the generation changed or lease expired. Without a
trusted order use authoritative reconciliation for conflicting updates.
Use TEN-02 domain-separated length-prefixed keys with an effect discriminator.
If a receiver lacks dedupe and lookup, quarantine unknown sends for manual
reconciliation. Never infer failure from an absent response.

Snapshot destination identity and payload before commit. Resolve current
authorization and egress restrictions again on each attempt, including socket
reuse. Sign immutable bytes with a fresh timestamp and active key. Bound
response time, decoded bytes and retries by the remaining deadline. A 2xx
confirms delivery only. Retry transient transport errors, 408, 429 and 5xx
within budget where safe. Quarantine permanent failures, expire before dial
when out of time, and preserve uncertainty in terminal records. Restrict
redrive to authorized operators with an audit trail. Offline replay has no
network capability except an explicitly configured local test sink.

Measure verification CPU at maximum candidate count, inbox commit latency,
queue age, dispatch latency and peak pool occupancy under duplicate bursts
and slow receivers. Keep identifiers out of metric labels. Alert on sustained
lag growth, terminal failures and storage pressure.
