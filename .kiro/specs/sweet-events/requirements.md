# sweet-events requirements

> **Finalized · 2026-12-19 · Decision 9 — package boundary**
>
> Sweet Events is a standalone package. It owns integration envelopes, outbox
> and inbox semantics, and consumer deduplication. Future stream adapters own
> transport. [SW215](../sweet-api-framework/operation-ir.md#41-published-wire-compatibility--sw215)
> governs published schemas.
>
> [Scenarios 3 and 7](tasks.md#required-acceptance-scenarios) still need
> to exercise acknowledgement loss under OBX-04/07 and the EVT wire checks
> independently of any stream adapter.

Draft for Mojo 1.3.0. [N1](../sweet-api-framework/native-migration.md) applies.
All implementation work waits for [S1](../sweet-api-framework/mojo-stability.md)
admission of the entire dependency closure, including generated operations.
Unavailable crypto, transport or durable-store capabilities fail closed.

Owning ID spaces: `EVT-*` (envelope), `OBX-*` (outbox/relay/inbox) — draft namespace. Depends on: `sweet-tasks` Req 2.1/4/5/6
(transactional enqueue, full-jitter retries, dead set, generation-fenced leases —
build on, do not duplicate), `sweet-state` `ST-08` (durable workflows/`outbox_effects`),
`sweet-memory` (`INV-M1..M8`, `256 B` `PendingSlot`), `sweet-validator` (`SchemaNode`,
`@secret` `SW205`/`SW214`), `sweet-tenancy` (`TEN-*` tenant binding),
`mojo-orm` (transactions), `sweet-guard` (idempotency scope), `sweet-observability`
(lag metrics, `WideEventSlot`).

## Glossary

- **Domain event**: internal to one bounded context; never leaves the service.
- **Integration event**: deliberately constructed, versioned projection that crosses
  the boundary (`orders.shipped.v1`).
- **Outbox / inbox**: durable tables written in the same SQL transaction as the
  domain state change / the consumer side effect, respectively.
- **Ordering mode**: per-stream declaration (`Unordered | VersionGuard | CausalSeq`);
  global cross-aggregate ordering is never assumed.

## Requirements

- **EVT-01 (domain/integration split).** A domain event SHALL NOT leave the
  owning service. An integration event SHALL be a deliberately constructed projection
  with a stable versioned `type` (`<aggregate>.<past-tense-action>.v<n>`). Internal
  field names, internal row IDs/handles, and internal error codes SHALL NOT appear in
  an integration event. The simple shape (handler writes outbox directly, no
  domain-event layer) SHALL be allowed.
- **EVT-02 (immutable infrastructure envelope with mandatory tenant scope).**
  The envelope SHALL separate application `data` from framework-stamped metadata: `id`
  (producer-scoped event ID), `source` (producer service/namespace), `tenant_id`
  (immutable verified tenant identity per `TEN-01`, or explicit `system`
  sentinel only on freeze-declared non-tenant platform streams), `type`, `data`
  (business payload), `data_schema_version` (integer payload major, validated to match
  the `.v<n>` suffix in `type`; mismatches fail closed with a typed version error), `envelope_version`,
  `time` (`occurred_at_utc`), `subject` (aggregate identifier), `correlation_id` /
  `causation_id`, `traceparent` (`TraceContext`, correlation-only — never trusted for
  authz or tenancy), and `seq`. Application data comes from the declared projection. Callers cannot override infrastructure fields.
- **EVT-03 (aggregate-locked monotonic `seq` vs 4-tuple dedupe).** Events
  for one `(tenant_id, source, subject)` stream SHALL carry a producer-assigned
  monotonic `seq` allocated atomically under the aggregate row lock inside the `OBX-01`
  transaction (`UNIQUE (tenant_id, source, subject, seq)` — never an unlocked
  `SELECT MAX(seq) + 1` race). Deduplication keys strictly on `(source, id, tenant_id,
  consumer)` (`OBX-04`), NEVER on `seq`: an unseen event arriving with a `seq` gap or
  regression (e.g. `seq = 2` arriving after `1` and `3`) is an out-of-order distinct
  event handled per the stream's declared ordering mode (`OBX-05`), never discarded as
  a duplicate. Sequence gaps are observable metrics, not silent drops.
- **EVT-04 (independent `envelope_version` & `data_schema_version`
  evolution).** `type` major (`data_schema_version`) bumps on breaking payload changes;
  `envelope_version` bumps only on envelope-structure changes. Consumers SHALL accept
  `v<n>` and `v<n+1>` of the same `type` concurrently during rolling-deploy
  compatibility windows, ignore unknown optional fields within the same major version
  (bounded by `sweet-validator` field/depth/byte caps), and fail closed with a
  deterministic non-retryable version error on unknown `envelope_version` or
  unsupported required `data_schema_version` (never silently dropping required fields).
- **EVT-05 (zero `@secret` taint & redaction across payload, DLQ, and
  telemetry).** An integration event SHALL NOT carry credentials, bearer/session
  tokens, or `@secret`-tagged values. `AppPlan.freeze()` SHALL fail if any published
  event `SchemaNode` contains a `Secret[T]` field (`SW205`) or an untyped/unbounded
  `extra = "allow"` map (`SW214`). Consumer validation errors, quarantined DLQ
  snapshots, admin UDS inspection, `CoreLogRing`, `WideEventSlot`, and `SWPD` crash
  dumps SHALL redact `@secret` metadata and UTF-8-truncate diagnostic excerpts without
  logging raw secrets or unvalidated wire blobs.
- **OBX-01 (single-transaction state + outbox write).** An outbox row SHALL
  commit in the exact same `mojo-orm` SQL transaction as the domain state change it
  represents. Broker/HTTP network publication SHALL NEVER execute inside that SQL
  transaction (`SW404`).
- **OBX-02 (commit-order-safe claim, crash-recovery lease expiry & `NOTIFY`
  wake cap).** A polling relay SHALL NOT use `WHERE id > last_seen` as its sweep
  predicate: sequence/serial allocation order ≠ commit order, so a lower-`id`
  transaction committing later is skipped permanently. V1 relay mechanisms, in order:
  (1) short, immediately-committed claim transactions (`FOR UPDATE SKIP LOCKED`, never
  held open across network publish per `SW404`) over `WHERE published_at IS NULL AND
  status IN ('pending', 'ambiguous') AND (lease_until IS NULL OR lease_until <=
  clock_timestamp()) AND next_attempt_at <= clock_timestamp()` backed by a partial
  index (`WHERE published_at IS NULL AND status <> 'quarantined'`), evaluating lease
  expiry strictly on the database clock (`clock_timestamp()`, never skewed worker wall
  clocks) so crashed relays recover deterministically on lease lapse; (2)
  `LISTEN`/`NOTIFY` wake-up over a pinned connection with mandatory polling fallback
  and heartbeat, where `pg_notify` sends only a compact wake hint (`<= 64 B`, NEVER
  event `data`, respecting PostgreSQL's `8,000 B` `NOTIFY` ceiling so large payloads
  cannot abort the business transaction). Logical-decoding CDC remains deferred
  (replication-slot WAL-retention disk-full hazard on low-write tables + N1) and
  requires a slot-lag and retained-WAL cap, disk-pressure alarm, stop policy and
  documented resnapshot procedure before adoption. Claim order alone never
  establishes a global commit order.
- **OBX-03 (monotonic `lease_epoch` fencing at store & publication
  boundaries).** Every relay claim SHALL increment `lease_epoch: UInt64` and stamp
  `lease_until`. Store transitions (`published`, `ambiguous`, retry backoff,
  `quarantined`) SHALL fence on `WHERE id = $1 AND lease_epoch = $2 AND lease_until > clock_timestamp() AND published_at IS NULL` (stale relays
  rejected per `SW501`). Where the publish target/adapter supports fencing tokens,
  `lease_epoch` SHALL also be verified at the publication boundary before accepting the
  send; where the target cannot fence an in-flight network send from a paused relay
  whose lease expired mid-flight, concurrent duplicate publishes are explicitly
  possible. OBX-04 protects transactional effects only. An external send
  needs its own enforcing idempotency contract or reconciliation.
- **OBX-04 (4-tuple transactional inbox dedupe & payload-tamper detection).**
  Consumers SHALL commit business side effects and an inbox record keyed by
  `UNIQUE (source, event_id, tenant_id, consumer)` (storing `payload_sha256` and
  `status`) in **one SQL transaction** — preventing cross-producer ID collisions (two
  services emitting `42`), cross-tenant collisions, and worker-crash double effects
  (for external non-SQL effects, persist a deterministic downstream idempotency key
  from that 4-tuple and a stable effect discriminator before releasing `DbTxHandle`, `SW404`). Duplicate delivery with
  `ct_eq(stored_payload_sha256, incoming_payload_sha256)` is an idempotent no-op; the
  same 4-tuple arriving with a different `payload_sha256` SHALL be recorded as a
  `WARNING+` security anomaly and NEVER silently applied or overwritten.
- **OBX-05 (poison-pill quarantine & per-aggregate HoL isolation).** Events
  exceeding the full-jitter attempt budget (`sweet-tasks` Req 4) SHALL move to
  `quarantined`/DLQ (`sweet-tasks` Req 5) with attempt history and an explicit redrive
  contract. Ordering is declared per stream (`Unordered | VersionGuard | CausalSeq`),
  never global: a poison event in one `(tenant_id, source, subject)` stream SHALL NEVER
  head-of-line block other subjects or other tenants. Under `CausalSeq`, relay claims
  serialize per `(tenant_id, source, subject)` (only the lowest unpublished `seq` is
  eligible, preventing self-inflicted `SKIP LOCKED` reordering), and when `seq = k` is
  quarantined, subsequent `seq > k` for **that same `(tenant_id, source, subject)`**
  SHALL pause behind a per-subject quarantine barrier (without burning their own retry
  attempts!) until operator redrive or explicit skip-advance; under `VersionGuard`,
  higher `seq` supersedes stale/poisoned lower `seq` without blocking.
- **OBX-06 (offline compatibility catalog freeze gate).** Event schema
  evolution follows additive-only rules within a major version; breaking changes
  require a new `.v<n+1>` `type` lineage. Enforced offline at `AppPlan.freeze()`
  against immutable digest-pinned exports for all supported releases keyed by (producer namespace, stable type, major). SW215 rejects incompatible changes or missing required history. Use pure Mojo with zero runtime schema registry.
- **OBX-07 (ambiguous outcomes stay ambiguous).** A publish timeout or
  connection drop after bytes left the socket SHALL be recorded as `ambiguous`
  (*unknown*), never as `published` or deterministically `failed`; redrive reuses the
  identical scoped envelope. Reconcile ambiguous effects before resending.
  A new at-least-once delivery attempt needs an enforced consumer contract
  spanning the entire replay window. Disable independent client retries and
  apply RES-03-G to uncertain transport outcomes.
  (Mirrors `sweet-tasks` Req 2.4 commit outcomes.)
- **OBX-08 (observability).** Outbox, relay, and inbox SHALL export pending
  count, `outbox_oldest_age_ms`, `outbox_relay_lag_ms`, retry count, `inbox_dup_total`,
  quarantine depth, and lag-*rate* (`λ - μ`) alarms on bounded per-core
  `CoreMetrics` cells.
- **OBX-09 (memory & storage boundedness, `INV-M1..M8`).** Producer, relay,
  and consumer paths SHALL enforce finite `max_envelope_bytes`, `max_event_data_bytes`
  (default `64 KiB`, hard cap `256 KiB` pre-claim-check), `claim_batch_rows`, and
  `claim_batch_bytes` (`<= 256 KiB`) carved from owning-core `BlockPool`/`SlotPool`
  (`INV-M1..M8`: single-core alloc/free, zero cross-core pointers, zero hidden heap
  growth). Relay and consumer continuations SHALL compact `ParkSafe` scalars/handles
  into `256 B` `PendingSlot`s (`SW106`, `SW210`) and reset `RequestArena` before every
  DB, network, or `TimerWheel` wait (zero borrowed `StringSpan`/`Span` views across
  parks, `INV-M5`). Published outbox rows, inbox dedupe rows (retained past replay
  horizon), and quarantined DLQ rows (`max_dead = 10_000` default) SHALL enforce
  bounded retention. Reap a partition only when all rows are eligible, including
  replay windows, unresolved outcomes and causal barriers. At capacity backpressure
  producers instead of erasing live deduplication evidence. Monitor retained WAL
  separately because table cleanup alone cannot bound it.

## Durable authority

For deferred work persist the trusted sweet-tenancy
`ExecutionIdentity(tenant_id, issuer_id, principal_or_service_id, auth_scheme,
enqueue_auth_ver, enqueue_authz_token, correlation_id)` plus authenticated
credential issuance/session evidence for watermark checks, separately from
public bytes. Never persist raw credentials in this record. Distinguish the
authenticated sending service from the originating subject. Recheck current
tenant, scope, watermark and authorization at dispatch and immediately before
each effect including retries and redrive. Denial or missing evidence blocks
the effect. Dependency failure leaves work pending within its deadline.
A provider endpoint uses its configured service identity. A receiving service
authenticates the peer and maps it to allowed namespaces and tenants before
trusting any envelope. Trace metadata conveys no authority.

## Boundaries / non-goals

Not a broker implementation (no Kafka/RabbitMQ dependency by default, N1); does not
replace `sweet-tasks` for ordinary background work; does not own transport-specific
pub/sub. Large-payload references belong to the application. Within `data` carry a
versioned immutable reference with tenant scope, digest, length, media type
and retention covering replay. Authorize each retrieval and bound the read.
Quarantine missing, expired or mismatched objects. Never auto-fetch arbitrary
URLs. No framework object store or event-sourcing engine is implied.

## Architectural review

| Question | Production and relay (EVT-01–EVT-04, OBX-01–OBX-03, OBX-07, OBX-09) |
|---|---|
| Identity | Redrive preserves the scoped envelope. The aggregate lock assigns sequence within tenant, source and subject. Each claim advances lease_epoch. |
| Authority | Reauthorize the captured actor at dispatch and before each send. Fence supported targets and guard every store transition by live epoch, database time and unpublished state. |
| Ownership | Domain commit transfers the projection to the outbox. End the claim transaction before sending. Park only compact handles after releasing arena views. |
| Lifetime | Expiry removes write authority even if a send remains in flight. Release buffers after transport completion. Keep ambiguous rows until reconciled and retain replay and barrier evidence before partition cleanup. |
| Evidence (hypothetical) | Pause a relay past expiry and reclaim the row. An old acknowledgement marking the new claim published would violate fencing even if the target accepted both sends. |

| Question | Consumer effects (EVT-03, EVT-05, OBX-04, OBX-05, OBX-09) |
|---|---|
| Identity | Deduplicate by source, event ID, tenant and consumer. Compare the payload digest on collision. Sequence controls ordering separately. |
| Authority | Authenticate the sending peer for namespace and tenant. Recheck originating authority before each effect including redrive. |
| Ownership | Commit inbox and SQL mutation together. Persist a stable key per external effect before releasing the transaction. |
| Lifetime | Keep dedupe past the replay horizon and unresolved effects through reconciliation. Under CausalSeq keep the subject barrier until redrive resolves the gap or an operator explicitly advances it. |
| Evidence (hypothetical) | Quarantine sequence 2 and enqueue 3 for the same causal stream. Burning attempts on 3 or stalling another tenant would violate isolation. |
