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

Owning ID spaces: `EVT-*` (envelope), `OBX-*` (outbox/relay/inbox) — all IDs below
**PROPOSED**; reconcile before freezing. Depends on: `sweet-tasks` Req 2.1/4/5/6
(transactional enqueue, full-jitter retries, dead set, generation-fenced leases —
build on, do not duplicate), `sweet-state` `ST-08` (durable workflows/`outbox_effects`),
`sweet-memory` (`INV-M1..M8`, `256 B` `PendingSlot`), `sweet-validator` (`SchemaNode`,
`@secret` `SW205`/`SW214`), `sweet-tenancy` (PROPOSED `TEN-*` tenant binding),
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

## Requirements (PROPOSED)

- **EVT-01 (PROPOSED — domain/integration split).** A domain event SHALL NOT leave the
  owning service. An integration event SHALL be a deliberately constructed projection
  with a stable versioned `type` (`<aggregate>.<past-tense-action>.v<n>`). Internal
  field names, internal row IDs/handles, and internal error codes SHALL NOT appear in
  an integration event. The simple shape (handler writes outbox directly, no
  domain-event layer) SHALL be allowed. (06 PROPOSED-01.)
- **EVT-02 (PROPOSED — immutable infrastructure envelope with mandatory tenant scope).**
  The envelope SHALL carry framework-stamped infrastructure metadata only: `id`
  (producer-scoped event ID), `source` (producer service/namespace), `tenant_id`
  (immutable verified tenant identity per PROPOSED `TEN-01`, or explicit `system`
  sentinel only on freeze-declared non-tenant platform streams), `type`, `data`
  (business payload), `data_schema_version` (integer payload major, validated to match
  the `.v<n>` suffix in `type`; mismatches fail closed per `SW502`), `envelope_version`,
  `time` (`occurred_at_utc`), `subject` (aggregate identifier), `correlation_id` /
  `causation_id`, `traceparent` (`TraceContext`, correlation-only — never trusted for
  authz or tenancy), and `seq`. Envelope fields SHALL NOT be user-settable per request.
- **EVT-03 (PROPOSED — aggregate-locked monotonic `seq` vs 4-tuple dedupe).** Events
  for one `(tenant_id, source, subject)` stream SHALL carry a producer-assigned
  monotonic `seq` allocated atomically under the aggregate row lock inside the `OBX-01`
  transaction (`UNIQUE (tenant_id, source, subject, seq)` — never an unlocked
  `SELECT MAX(seq) + 1` race). Deduplication keys strictly on `(source, id, tenant_id,
  consumer)` (`OBX-04`), NEVER on `seq`: an unseen event arriving with a `seq` gap or
  regression (e.g. `seq = 2` arriving after `1` and `3`) is an out-of-order distinct
  event handled per the stream's declared ordering mode (`OBX-05`), never discarded as
  a duplicate. Sequence gaps are observable metrics, not silent drops.
- **EVT-04 (PROPOSED — independent `envelope_version` & `data_schema_version`
  evolution).** `type` major (`data_schema_version`) bumps on breaking payload changes;
  `envelope_version` bumps only on envelope-structure changes. Consumers SHALL accept
  `v<n>` and `v<n+1>` of the same `type` concurrently during rolling-deploy
  compatibility windows, ignore unknown optional fields within the same major version
  (bounded by `sweet-validator` field/depth/byte caps), and fail closed with a
  deterministic non-retryable version error on unknown `envelope_version` or
  unsupported required `data_schema_version` (never silently dropping required fields).
- **EVT-05 (PROPOSED — zero `@secret` taint & redaction across payload, DLQ, and
  telemetry).** An integration event SHALL NOT carry credentials, bearer/session
  tokens, or `@secret`-tagged values. `AppPlan.freeze()` SHALL fail if any published
  event `SchemaNode` contains a `Secret[T]` field (`SW205`) or an untyped/unbounded
  `extra = "allow"` map (`SW214`). Consumer validation errors, quarantined DLQ
  snapshots, admin UDS inspection, `CoreLogRing`, `WideEventSlot`, and `SWPD` crash
  dumps SHALL redact `@secret` metadata and UTF-8-truncate diagnostic excerpts without
  logging raw secrets or unvalidated wire blobs.
- **OBX-01 (PROPOSED — single-transaction state + outbox write).** An outbox row SHALL
  commit in the exact same `mojo-orm` SQL transaction as the domain state change it
  represents. Broker/HTTP network publication SHALL NEVER execute inside that SQL
  transaction (`SW404`).
- **OBX-02 (PROPOSED — commit-order-safe claim, crash-recovery lease expiry & `NOTIFY`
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
  requires an explicit slot-lag circuit breaker if ever adopted.
- **OBX-03 (PROPOSED — monotonic `lease_epoch` fencing at store & publication
  boundaries).** Every relay claim SHALL increment `lease_epoch: UInt64` and stamp
  `lease_until`. Store transitions (`published`, `ambiguous`, retry backoff,
  `quarantined`) SHALL fence on `WHERE id = $1 AND lease_epoch = $2` (stale relays
  rejected per `SW501`). Where the publish target/adapter supports fencing tokens,
  `lease_epoch` SHALL also be verified at the publication boundary before accepting the
  send; where the target cannot fence an in-flight network send from a paused relay
  whose lease expired mid-flight, concurrent duplicate publishes are explicitly
  permitted and `OBX-04` consumer inbox dedupe is the sole exactly-once-effect
  guarantee.
- **OBX-04 (PROPOSED — 4-tuple transactional inbox dedupe & payload-tamper detection).**
  Consumers SHALL commit business side effects and an inbox record keyed by
  `UNIQUE (source, event_id, tenant_id, consumer)` (storing `payload_sha256` and
  `status`) in **one SQL transaction** — preventing cross-producer ID collisions (two
  services emitting `42`), cross-tenant collisions, and worker-crash double effects
  (for external non-SQL effects, persist a deterministic downstream idempotency key
  from that 4-tuple before releasing `DbTxHandle`, `SW404`). Duplicate delivery with
  `ct_eq(stored_payload_sha256, incoming_payload_sha256)` is an idempotent no-op; the
  same 4-tuple arriving with a different `payload_sha256` SHALL be recorded as a
  `WARNING+` security anomaly and NEVER silently applied or overwritten.
- **OBX-05 (PROPOSED — poison-pill quarantine & per-aggregate HoL isolation).** Events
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
- **OBX-06 (PROPOSED — offline compatibility catalog freeze gate).** Event schema
  evolution follows additive-only rules within a major version; breaking changes
  require a new `.v<n+1>` `type` lineage. Enforced offline at `AppPlan.freeze()`
  against a checked-in compatibility catalog (`06` F-04 PROPOSED schema-compatibility
  freeze diagnostic — `SW2xx` code to be allocated in `diagnostic-catalog.md` on
  promotion), pure-Mojo with zero runtime schema registry.
- **OBX-07 (PROPOSED — ambiguous outcomes stay ambiguous).** A publish timeout or
  connection drop after bytes left the socket SHALL be recorded as `ambiguous`
  (*unknown*), never as `published` or deterministically `failed`; redrive reuses the
  identical `(source, id)` envelope so `OBX-04` consumer inbox dedupe reconciles it.
  (Mirrors `sweet-tasks` Req 2.4 commit outcomes.)
- **OBX-08 (PROPOSED — observability).** Outbox, relay, and inbox SHALL export pending
  count, `outbox_oldest_age_ms`, `outbox_relay_lag_ms`, retry count, `inbox_dup_total`,
  quarantine depth, and lag-*rate* (`λ - μ`) alarms (`06` F-08) on bounded per-core
  `CoreMetrics` cells.
- **OBX-09 (PROPOSED — memory & storage boundedness, `INV-M1..M8`).** Producer, relay,
  and consumer paths SHALL enforce finite `max_envelope_bytes`, `max_event_data_bytes`
  (default `64 KiB`, hard cap `256 KiB` pre-claim-check), `claim_batch_rows`, and
  `claim_batch_bytes` (`<= 256 KiB`) carved from owning-core `BlockPool`/`SlotPool`
  (`INV-M1..M8`: single-core alloc/free, zero cross-core pointers, zero hidden heap
  growth). Relay and consumer continuations SHALL compact `ParkSafe` scalars/handles
  into `256 B` `PendingSlot`s (`SW106`, `SW210`) and reset `RequestArena` before every
  DB, network, or `TimerWheel` wait (zero borrowed `StringSpan`/`Span` views across
  parks, `INV-M5`). Published outbox rows, inbox dedupe rows (retained past replay
  horizon), and quarantined DLQ rows (`max_dead = 10_000` default) SHALL enforce
  bounded retention / time-partitioned `DROP TABLE` reaping so tables and WAL remain
  bounded.

## Acceptance tests (PROPOSED)

1. **Crash recovery across boundaries:** Kill worker (a) after `OBX-01` commit before
   relay claim, and (b) mid-lease before publish completion: store-clock lease lapse
   recovers the row and consumer applies **exactly one** effect.
2. **Relay lease expiry + split-brain race (`OBX-03`/`OBX-04`):** Pause Relay 1 past
   `lease_until` while Relay 2 claims `lease_epoch + 1`: (a) against a fencing-capable
   target, Relay 1's stale `lease_epoch` send is rejected (`0` duplicate publishes);
   (b) against an unfenced target, Relay 1's late DB update fails `WHERE lease_epoch`
   CAS (`SW501`) and duplicate delivery produces **exactly one** consumer effect via
   `OBX-04`.
3. **Ambiguous ack loss (`OBX-07`):** Publish succeeds, ack lost -> row marked
   `ambiguous`, redriven with identical `(source, id)`, deduplicated by `OBX-04` with
   one effect.
4. **Commit-order gap (`OBX-02`):** Tx A allocates `id = 101` and commits *after* Tx B
   (`id = 102`) has already been claimed and published: relay still claims and
   publishes `101` (never skipped).
5. **Cross-producer / cross-tenant dedupe & tamper anomaly (`OBX-04`):** Services `A`
   and `B` both emit `id = "42"` (and Tenants `T1` and `T2` emit matching local IDs):
   all four apply without collision; re-sending `(A, "42", T1, C)` with mutated
   `data` bytes logs `WARNING+` anomaly without overwriting or applying.
6. **Poison-pill HoL isolation (`OBX-05`):** In `CausalSeq` mode, poisoning `order_1`
   `seq = 2` quarantines `seq = 2` after `N` full-jitter attempts, pauses `order_1`
   `seq = 3` without burning `seq = 3`'s attempt counter, and leaves `order_2`
   `seq = 1..M` and other tenants flowing at full throughput; redriving fixed `seq = 2`
   unblocks `seq = 3` in order.
7. **Freeze & wire gates (`EVT-02`/`EVT-04`/`EVT-05`/`OBX-06`/`OBX-09`):** Freeze
   rejects `Secret[T]` or `extra = "allow"` in published event schemas and breaking
   field changes without a `.v<n+1>` bump; runtime rejects mismatched `type` suffix vs
   `data_schema_version`, unknown `envelope_version`, and `> max_event_data_bytes`
   payloads; `> 8 KiB` outbox payloads still commit cleanly under `NOTIFY` wake hints;
   `PendingSlot` park byte-scan (`P-M8`) finds zero `RequestArena` views.

## Boundaries / non-goals

Not a broker implementation (no Kafka/RabbitMQ dependency by default, N1); does not
replace `sweet-tasks` for ordinary background work; does not own transport-specific
pub/sub. Large-payload claim-check is deferred (06 F-11 OPEN) — envelope shape SHALL
leave a `data`-local extension point without committing to an object store.
