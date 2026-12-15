---
type: SpecDraft
title: "PROPOSED sweet-events — integration events, transactional outbox, relay, inbox"
description: "Draft requirements reconciling swarm reports 06 (F-01/F-02/F-04) and 07 (F-02). All IDs PROPOSED; promote into .kiro/specs/sweet-events/ only after owner ID reconciliation. Supersedes/folds queued sweet-stream per owner decision."
tags: [okf-swarm, draft, events, outbox, inbox, relay]
generated: "2026-12-16"
status: draft
sources: [../06-data-events-migrations-mimo.md, ../07-gap-map-new-specs-deepseek.md]
---

# PROPOSED `sweet-events` — requirements (draft)

Owning ID spaces: `EVT-*` (envelope), `OBX-*` (outbox/relay/inbox). Depends on:
`sweet-tasks` Req 2.1 transactional enqueue (build on, do not duplicate),
`sweet-state` ST-08 (durable workflows/outbox_effects), `mojo-orm` (transactions),
`sweet-guard` (idempotency scope), `sweet-observability` (lag metrics).

## Glossary

- **Domain event**: internal to one bounded context; never leaves the service.
- **Integration event**: deliberately constructed, versioned projection that crosses
  the boundary (`orders.shipped.v1`).
- **Outbox / inbox**: durable tables written in the same transaction as the state
  change / the effect, respectively.

## Requirements (PROPOSED)

- **EVT-01 (domain/integration split).** A domain event SHALL NOT leave the owning
  service. An integration event SHALL be a deliberately constructed projection with a
  stable versioned `type` (`<aggregate>.<past-tense-action>.v<n>`). Internal field
  names, internal IDs, and internal error codes SHALL NOT appear in an integration
  event. The simple shape (handler writes outbox directly, no domain-event layer)
  SHALL be allowed. (06 PROPOSED-01.)
- **EVT-02 (envelope carries infrastructure only).** The envelope SHALL carry only
  `id`, `source`, `type`, `data` (business payload), `data_schema_version` (payload
  major, mirroring the `.v<n>` suffix in `type`), `envelope_version`, `time`,
  `subject`, `traceparent` (existing `TraceContext`), and `seq`. Envelope fields
  SHALL NOT be user-settable per request.
- **EVT-03 (per-entity monotonic seq).** Events for one aggregate SHALL carry a
  producer-assigned monotonic `seq`. Deduplication is by event ID (EVT-02), never
  by seq: a seq regression is NOT a duplicate — an out-of-order distinct event
  (e.g. seq 2 arriving after 1 and 3) SHALL be parked/retried per the stream's
  declared ordering, not discarded. Gaps are observables (metrics), not corruption.
- **EVT-04 (independent versioning).** `type` major version bumps on breaking payload
  change; envelope version bumps only on envelope change. Consumers SHALL accept
  v1 and v2 of the same type simultaneously during a compatibility window.
- **EVT-05 (no ambient authority).** An integration event SHALL NOT carry credentials,
  tokens, or `@secret`-tagged values. Freeze SHALL fail if a published event schema
  contains a `Secret[T]` field.
- **OBX-01 (single-transaction write).** An outbox row SHALL be written in the same
  transaction as the state change it represents. Broker publication SHALL NOT be in
  that transaction.
- **OBX-02 (no high-water-mark cursor).** A polling relay SHALL NOT use
  `WHERE id > last_seen` as its only mechanism: id order ≠ commit order, and a
  late-committing lower-id row would be skipped permanently. V1 mechanisms, in
  order: (1) publication flag + `FOR UPDATE SKIP LOCKED` claim over
  `WHERE published_at IS NULL` with a partial index; (2) LISTEN/NOTIFY wake-up with
  polling fallback and heartbeat. CDC/logical decoding is deferred (replication-slot
  WAL retention hazard; N1 tooling) and requires a slot-lag policy if ever adopted.
- **OBX-03 (lease + fencing at the publication boundary).** Relay claims SHALL
  carry lease + fencing token; the token SHALL be checked at the publication
  boundary (by the publish endpoint/adapter against the current claim before
  sending) where the endpoint supports it. Where it cannot, concurrent duplicate
  publishes are explicitly permitted and OBX-04 consumer dedupe is the correctness
  mechanism — a store-side check alone does not prevent a paused relay's in-flight
  request landing after lease expiry. At-least-once publish is explicit;
  exactly-once *effect* is the consumer's job (OBX-04).
- **OBX-04 (inbox dedupe atomic with effect).** Consumers SHALL maintain an inbox
  record keyed by (event ID, consumer identity); dedupe and side effect commit in
  one transaction.
- **OBX-05 (poison handling).** Events exceeding the attempt budget SHALL move to
  quarantine/DLQ with attempt history and a declared redrive policy. Ordering
  guarantees are per-stream and declared, never assumed global.
- **OBX-06 (schema evolution).** Event schema evolution follows an explicit
  compatibility policy: additive-only within a major version; breaking changes
  require new type/version. Enforced at `AppPlan.freeze()` by a checked-in
  compatibility catalog gate (06 SW215 direction) — offline and pure-Mojo, no
  runtime schema registry.
- **OBX-07 (ambiguous outcomes stay ambiguous).** A publish timeout after send SHALL
  be recorded as *unknown*, never as delivered or failed; downstream reconciliation
  (inbox dedupe) resolves it. (Mirrors `sweet-tasks` Req 2.4 commit outcomes.)
- **OBX-08 (observability).** Outbox/relay SHALL export lag, oldest-unpublished age,
  retry count, quarantine depth, and lag-*rate* alarms (06 F-08).

## Acceptance tests (PROPOSED)

1. Kill after commit, before publish: event still published exactly-once-effect.
2. Relay lease expiry with two relays racing: no concurrent duplicate publish.
3. Publish succeeds, ack lost (ambiguous): consumer dedupes; no duplicate effect.
4. Commit-order gap injection (low-id row commits late): relay does not skip it.
5. Poison event: quarantined after N attempts with history; redrive works.
6. Freeze rejects: secret-bearing schema, breaking change without version bump.
7. Schema-version mismatch between producer and consumer: explicit rejection, no
   silent field drop (unknown required version → stable error, cf. CMP-07 in 07).

## Boundaries / non-goals

Not a broker implementation (no Kafka/RabbitMQ dependency by default, N1); does not
replace `sweet-tasks` for ordinary background work; does not own transport-specific
pub/sub. Large-payload claim-check is deferred (06 F-11 OPEN) — envelope shape SHALL
leave a `data`-local extension point without committing to an object store.
