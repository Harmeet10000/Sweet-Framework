---
type: Research findings
title: OKF -> Sweet 06 — data, wire formats, events, queues, migrations, webhooks
description: Evidence-grounded spec deltas and new-spec requirements mined from the OKF v0.2 bundle for Sweet's queued packages (sweet-codec, sweet-pg, sweet-migrate, sweet-celery, sweet-stream, sweet-flower, sweet-crawl, sweet-docling) and for event/webhook/migration contracts. All proposed IDs are PROPOSED.
tags: [okf-swarm, data, wire-formats, events, queues, migrations, webhooks, outbox, codec, spec-candidates]
generated:
  by: opencode/mimo-v2.6-flash-free (swarm agent 06)
  at: '2026-12-16'
status: draft-for-synthesis
---

# 06 — Data, wire formats, events, queues, migrations, webhooks

## Scope and sources inspected

OKF (read-only, `/home/harmeet/Desktop/OKF/knowledge/`):

**Mined for claims below (content read):**

- `enhanced/wire-format-boundaries-11.md` (core 27–41: retained-view hazard 35,
  proposed checks 39–41)
- `enhanced/event-modeling-anti-patterns.md`
- `enhanced/eventstorming-collaborative-domain-modeling.md`
- `enhanced/webhook-delivery.md` (raw-body verification 36; "The two-write trap" 40)
- `enhanced/kafka-rabbitmq-system-design-tradeoffs.md`
  (four delivery boundaries 92–101; idempotency-key reuse 103)
- `enhanced/claim-check-pattern-large-payloads.md`
  (§2 dual-write atomicity gap 144; §11 CloudEvents blueprint 315)
- `enhanced/notification-systems-architecture.md` (architectural decision matrix, line 392)
- `enhanced/neki-118m-qps.md`, `enhanced/neki-sharded-postgres-lifecycle.md`
- `enhanced/postgres-vacuum-full-index-only.md` (§6–7), `enhanced/postgres-fsm.md`
- `enhanced/duckdb-embedded-vectorized-execution.md` (front matter + intro only)
- `concepts/domain-vs-integration-events.md` (line 34 type distinction; line 44
  boundary table; line 54 per-producer sequence numbers)
- `concepts/event-driven-architecture-cqrs-messaging-patterns.md`
- `concepts/event-driven-architecture-veteran-internals.md`
  (commit-order gap 77; permanent loss via high-water mark 91; CDC commit-order
  note 94; replication-slot WAL hazard 106–109)
- `concepts/eda-pitfalls-logical-vs-physical.md`
- `concepts/event-sourcing-fundamentals.md` (line 68 versioned types/upcasters/replay
  tests; lines 79–90 decision and verification)
- `concepts/zero-downtime-migrations-expand-contract.md`
  (phases 36–38; compatibility windows 40; asymmetry + contract-on-measured-parity 54;
  reversibility map 56)
- `concepts/eav-vs-normalized-vs-jsonb.md` (working model 32; operator↔index matrix 34;
  decision procedure 36–39; hybrid default 53; `@>` vs `->>` 57; GIN write tax 59)
- `concepts/data-engineering/end-to-end-exactly-once-2pc-idempotence.md` (head)
- `concepts/data-engineering/stream-reprocessing-replay-pitfalls.md` (head)
- `concepts/data-engineering/index.md` (full listing; the ten sibling files were
  **index-level only** — no claim below is sourced from them)
- `playbooks/transactional-outbox-pg-relay.md`
  (NOTIFY relay with polling fallback 77; `WHERE published_at IS NULL` 111;
  partial index 173)
- `playbooks/implementing-event-driven-messaging-outbox.md`
  (consumer-lag `λ − μ` alerting 429)
- `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md` (selected sections)
- `systems/research-and-corrections.md`

**Listed but not mined (no claims drawn):** `concepts/data-engineering/*.md` beyond
the two heads above, `enhanced/postgres-17-subscription-stats-observability.md`,
`revisions/*`, remaining `playbooks/*`, `checklists/*`.

Sweet (read-only):

- `TODO.md` (full) — queue status for sweet-codec / sweet-pg / sweet-migrate /
  sweet-celery / sweet-stream / sweet-flower / sweet-crawl / sweet-docling
- `.kiro/specs/sweet-tasks/requirements.md` (Requirements 1–14, full)
- `.kiro/specs/mojo-orm/requirements.md` (Requirement inventory 1–66; Req 3, 63 read)
- `.kiro/specs/sweet-scheduler/requirements.md` (Req 9, 11, 12)
- `.kiro/specs/sweet-state/requirements.md` (ST-01..ST-12 inventory; ST-08)
- `.kiro/specs/sweet-validator/requirements.md` (Req 30, 50–54)
- `.kiro/specs/sweet-guard/requirements.md` (GRD-01..GRD-10 inventory)
- `.kiro/specs/sweet-api-framework/operation-ir.md` (`DurableEnqueue`, `SW201`–`SW210`
  freeze-check list at line 281, `IdempotencyKey`/dedup ledger, `SW208`)
- `.kiro/specs/sweet-api-framework/requirements.md` (Req 4 JSON Serialization)
- `.kiro/specs/sweet-agent-experience/diagnostic-catalog.md` (`SW210`–`SW214` rows)
- `docs/research/03-orm-deep-dive.md` (F1 zero-copy lifetime finding, Amendment A1)

Evidence labels: **(a)** verified/primary-source fact, **(b)** inference,
**(c)** proposal, **(d)** open decision.

---

## Executive verdict

Counts over the 15 findings below: **ADOPT 1 · AMEND 5 · NEW-SPEC 3 · REJECT 3 · OPEN 3**
(quarantine items are listed separately and are not counted). Highest-leverage:

1. **Sweet has transactional enqueue for *tasks* but no outbox/inbox contract for
   *integration events*, and no relay.** `sweet-tasks` Req 2.1 already does the hard
   half correctly — "insert the task row in the caller's transaction (River semantics:
   visible only on commit, removed on rollback)" (`sweet-tasks/requirements.md:58`) —
   but nothing generalizes that to cross-service event publication, and nothing
   specifies the consumer side (`inbox` dedup) at all. OKF's outbox playbook is explicit
   that the relay, not the outbox row, is where correctness is decided, and that
   `WHERE id > last_seen` polling is broken. This is a whole missing spec, not a delta.
2. **Sweet has no integration-event envelope and no wire-compatibility gate.**
   `sweet-validator` Req 50 covers *model* migration (v1→v2→v3 forward/backward
   functions) but says nothing about *wire* compatibility — unknown-field policy,
   default preservation, or a freeze-time compatibility check against a recorded
   schema history. `sweet-stream` (AsyncAPI 3.0 generation, `TODO.md`) and
   `sweet-celery` are both queued but unbuilt, so this is the cheapest moment to
   fix the contract.
3. **`mojo-orm` Req 3 (Live Migration Engine) + Req 63 (Migration Safety) are strong
   on *safety* and silent on *phasing*.** Advisory locks, drift detection, dry-run and
   checksums are all present; expand-contract ordering, compatibility windows,
   backfill throttling with lag halt-conditions, and "contract only after measured
   parity" are absent. OKF's `zero-downtime-migrations-expand-contract.md` is the
   missing half.

---

## Findings table

| ID | Verdict | OKF source(s) | Sweet target(s) | Current coverage | Gap / contradiction | Proposed change | Evidence | Prio |
|---|---|---|---|---|---|---|---|---|
| F-01 | NEW-SPEC | `concepts/domain-vs-integration-events.md:34,44,54`; `enhanced/event-modeling-anti-patterns.md` | **NEW-SPEC `sweet-events`** (queued gap; `TODO.md` has no events package) | None. `sweet-tasks` Req 12 has a *task* wire parser; `operation-ir` has `WideEvent`/`TraceContext` for *telemetry* | No domain/integration event split, no versioned event type (`orders.shipped.v1`), no envelope vs payload separation, no per-entity `seq` | New spec `sweet-events` with envelope + taxonomy + versioning rules | (a) gap, (c) proposal | H |
| F-02 | NEW-SPEC | `concepts/event-driven-architecture-veteran-internals.md:77,91,106-109`; `playbooks/transactional-outbox-pg-relay.md:77,111,173`; `playbooks/implementing-event-driven-messaging-outbox.md:429`; `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md` | **NEW-SPEC `sweet-outbox`** (folded into `sweet-events` in `drafts/sweet-events.md`); touches `sweet-tasks`, `sweet-state` ST-08, `mojo-orm` | Partial: task-side transactional enqueue (Req 2.1); `sweet-state` ST-08 `outbox_effects` with deterministic idempotency keys | No outbox table/relay spec, no consumer `inbox`, no commit-order gap handling, no poll-vs-NOTIFY-vs-CDC decision | New spec covering outbox row, relay, inbox, ordering, DLQ hooks | (a) gap, (c) proposal | H |
| F-03 | NEW-SPEC | `enhanced/webhook-delivery.md:36,40`; `enhanced/claim-check-pattern-large-payloads.md:144` | **NEW-SPEC `sweet-webhooks`** | None. `sweet-auth` has `ct_eq` + `IdempotencyContract`; `sweet-guard` GRD-05 has a crash-safe `Idempotency-Key` store | No inbound raw-body signature verification, no outbound delivery/retry/signing, no durable inbox for provider callbacks | New spec `sweet-webhooks` (inbound verify + outbound deliver) | (a) gap, (c) proposal | H |
| F-04 | AMEND | `concepts/domain-vs-integration-events.md`; `concepts/event-driven-architecture-veteran-internals.md` | `operation-ir.md` freeze-check list (line 281) + `sweet-agent-experience/diagnostic-catalog.md` | `SW201`–`SW214` are all allocated (211–214 owned by `sweet-validator`) | No freeze-time gate that a published event schema is backward-compatible with its recorded history | **PROPOSED `SW215`** schema-compatibility catalog gate | (a) fact, (c) proposal | H |
| F-05 | AMEND | `enhanced/wire-format-boundaries-11.md:31,35,39-41`; `enhanced/claim-check-pattern-large-payloads.md:315` | `sweet-validator` Req 50; **PROPOSED `sweet-codec` requirements** (`TODO.md`) | Req 50 covers model versioning + round-trip semantic preservation; `03-orm-deep-dive.md` F1/A1 covers DB wire-buffer ownership | Wire *compatibility* (unknown fields, defaults, forward/backward) unstated for cross-process payloads; retained-view hazard not inherited by codec | AMEND Req 50 with wire-compat clauses; bind codec to `ParkSafe`/copy-on-retain | (a) fact, (c) proposal | H |
| F-06 | AMEND | `concepts/zero-downtime-migrations-expand-contract.md:36-40,54,56` | `mojo-orm` Req 3 + Req 63 → **PROPOSED Req 67** (owns `sweet-migrate`) | Req 63: advisory lock, drift, dry-run, checksums. Req 3: live migration engine | No phase ordering (expand→backfill→verify→contract), no compatibility window, no backfill throttle/halt, no parity gate before contract | **PROPOSED Req 67: Expand-Contract Phasing** | (a) fact, (c) proposal | H |
| F-07 | AMEND | `concepts/eav-vs-normalized-vs-jsonb.md:32,34,36-39,57,59` | `mojo-orm` design/requirements → **PROPOSED Req 68** | No schema-shape guidance for sparse/dynamic attributes | EAV vs JSONB vs normalized is an unowned decision that will be re-litigated per app | **PROPOSED Req 68: sparse-attribute shape + GIN operator matrix** | (a) fact, (c) proposal | M |
| F-08 | AMEND | `enhanced/kafka-rabbitmq-system-design-tradeoffs.md:103`; `concepts/event-driven-architecture-veteran-internals.md:141` | `sweet-tasks` → **PROPOSED Requirement 15** | Req 3 idempotency (unique partial index), Req 5 dead letter, Req 9 metrics (depth/lease/dead/lag) | External side-effect idempotency key derivation only gestured at ("downstream APIs"); no lag-*rate* alarm, no DLQ alarm threshold | **PROPOSED Requirement 15: consumer-side idempotency + alarm thresholds** | (a) fact, (c) proposal | M |
| F-09 | ADOPT | `enhanced/kafka-rabbitmq-system-design-tradeoffs.md:92-101` (four delivery boundaries) | `sweet-tasks` docs/design narrative | Req 1 states at-least-once/at-most-once honestly; Req 2.5 publishes the at-most-once window as a caveat | The *four-boundary* framing (producer→broker, broker→consumer, consumer→DB, consumer→external API) is not written down, so readers assume one guarantee covers all four | **ADOPT** the boundary-naming rule as normative documentation discipline | (a) fact, (c) proposal | M |
| F-10 | OPEN | `enhanced/notification-systems-architecture.md:73-95,396-397` | `sweet-tasks` V2 priorities (`DR-28`) | Req 8 fairness is V1; priorities explicitly deferred to V2 | OKF says priority *fields in one queue* cause worker starvation; it wants **distinct queues per class with dedicated fleets**, and Kafka priority requires dedicated topics (offset reordering impossible) | Record as a V2 design constraint on `DR-28`, not a V1 requirement | (a) fact, (d) open | M |
| F-11 | OPEN | `enhanced/claim-check-pattern-large-payloads.md` | `sweet-tasks` Req 11 (payload placement) | Req 11 governs in-queue payload memory discipline | No claim-check (object-store indirection) for payloads beyond a threshold; needs an object store Sweet does not have | **OPEN** — defer; record the threshold+hook shape only | (a) fact, (d) open | L |
| F-12 | OPEN | `concepts/event-sourcing-fundamentals.md:68,73,79-90` | `sweet-state` ST-08; backlog | ST-08 already has durable workflow history, `history_mask`, upcasters, deterministic outbox keys | No event-sourcing *package* exists and none is in `TODO.md` | **OPEN** — adopt replay-test + upcaster discipline only; do not create an ES package | (a) fact, (d) open | L |
| F-13 | REJECT | `enhanced/neki-sharded-postgres-lifecycle.md`; `enhanced/neki-118m-qps.md` | none | n/a | OKF's Neki numbers are for a sharded, 118M QPS PG estate; Sweet V1 is a single-store durable tier | **REJECT** as a Sweet target/scale claim | (a) fact | L |
| F-14 | REJECT | `enhanced/duckdb-embedded-vectorized-execution.md` | none | n/a | No OLAP/analytical package in `TODO.md`; DuckDB is a C++ dependency (violates N1) | **REJECT** | (a) fact | L |
| F-15 | REJECT | `enhanced/kafka-rabbitmq-system-design-tradeoffs.md` | none in V1 | V1 brokers are `MemoryBroker` + `PostgresBroker` (`sweet-tasks` Req 1/2); no external broker exists | "Choose Kafka vs RabbitMQ" is not a Sweet decision to make | **REJECT** as spec content; keep only the boundary/semantics lessons (F-08/F-09) | (a) fact | L |

---

## Detailed proposals

### PROPOSED-01 · New spec `sweet-events` — integration event envelope (F-01)

**Insertion target:** new `.kiro/specs/sweet-events/{requirements,design}.md`
(marked PROPOSED; no existing ID space to collide with — namespace `EVT-01..` is
PROPOSED and must be reconciled at synthesis time).

**Why now:** `sweet-stream` and `sweet-celery` are both in `TODO.md` and both will need
an envelope. Defining it after the first consumer exists guarantees two envelopes.

Proposed requirements (PROPOSED language):

- **`EVT-01` (Domain vs integration separation).** A *domain* event SHALL NOT leave
  the owning service. An *integration* event SHALL be a deliberately constructed
  projection with a stable, versioned `type` of the form
  `<aggregate>.<past-tense-action>.v<n>` (e.g. `orders.shipped.v1`). Internal field
  names, internal IDs and internal error codes SHALL NOT appear in an integration event.
  *Test:* a freeze-time linter rejects any published schema whose field names appear in
  the emitting module's private namespace list.
  *Source:* `concepts/domain-vs-integration-events.md:34` — "Domain events stay inside
  one bounded context … **Integration events cross** — and crossing changes everything:
  separate type, separate schema, separate lifecycle … versioned from day one
  (`orders.shipped.v1`), with additive-only evolution." The translation "belongs at the
  boundary — a deliberately boring handler that maps, flattens, sequence-numbers, and
  hands off — never inside the aggregate." Note line 49 also permits the *shortcut*:
  "Simple service, no rich model → Skip domain events; write to outbox directly from the
  handler" — Sweet SHALL allow that shape rather than mandating a two-layer pipeline.
- **`EVT-02` (Envelope, not payload, carries infrastructure).** The envelope SHALL carry
  only: `id`, `source`, `type`, `data` (business payload), `data_schema_version`
  (payload major, mirroring the `.v<n>` suffix in `type`), `envelope_version`, `time`,
  `subject`, `traceparent` (reusing the existing `TraceContext`), and `seq`. Business
  fields SHALL live inside `data` only, and envelope metadata SHALL NOT be user-settable
  per request. *Rationale:* the claim-check blueprint
  (`enhanced/claim-check-pattern-large-payloads.md:315`, "Production Architecture
  Blueprint: CloudEvents Claim-Check Specification") shows the same split with a
  CloudEvents 1.0 envelope plus an in-`data` claim-check block — the envelope stays
  boring, the payload carries meaning.
- **`EVT-03` (Per-entity monotonic `seq`, never a dedupe substitute).** Events for one
  aggregate SHALL carry a producer-assigned monotonic `seq`. Deduplication SHALL key on
  `(source, id, consumer)` (see `OBX-03`), NEVER on `seq`: because `SKIP LOCKED` relays
  and network retries can deliver `seq=3` before `seq=2`, a `seq` regression for an
  *unseen* `(source, id)` is an **out-of-order arrival**, NOT a duplicate — consumers
  SHALL either park/retry it (when causal order is required, `OBX-04`) or apply a
  monotonic version guard, never silently discard an unseen event as a duplicate. Gaps
  are observables (metrics), not corruption. *Source:*
  `concepts/domain-vs-integration-events.md:54` — "A producer-assigned counter per
  entity ID lets consumers distinguish redelivery (seen ID) from loss (skipped counter)
  without broker support — cheap exactly-once *effect* over at-least-once transport."
- **`EVT-04` (Envelope vs payload versioning are independent).** `type` major version
  bumps on breaking change; the envelope version bumps only on envelope change. A
  consumer SHALL be able to accept `v1` and `v2` of the same `type` simultaneously
  during a compatibility window.
- **`EVT-05` (No ambient authority in events).** An integration event SHALL NOT carry
  credentials, tokens, or `@secret`-tagged values. Freezing SHALL fail if a published
  event schema contains a field whose Sweet type is `Secret[T]` — this mirrors the
  existing `@secret` redaction discipline (`sweet-validator` Req 54.5) into the event
  path.

**Acceptance tests:** envelope round-trip property test; `seq` monotonicity under
duplicate publish; freeze-time rejection of a secret-bearing event schema; dual-version
consumer acceptance during a simulated compatibility window.

---

### PROPOSED-02 · New spec `sweet-outbox` — transactional outbox, relay, inbox (F-02)

**Insertion target:** new `.kiro/specs/sweet-outbox/{requirements,design}.md`
(namespace `OBX-01..` PROPOSED).

**Existing coverage to build on (do not duplicate):**
- `sweet-tasks` Req 2.1 — transactional enqueue in the caller's transaction.
- `sweet-tasks` Req 2.3 — `enqueue_commit_lag_ms` published; lag histogram cannot
  contain lost jobs.
- `sweet-state` ST-08 — durable workflows with `outbox_effects` and deterministic
  outbox idempotency keys.
- `sweet-scheduler` Req 11 — PostgreSQL advisory-lock leadership riding the durable
  tier's pool (the same "one leader, no extra lease infra" posture the relay should
  reuse).

Proposed requirements (PROPOSED language):

- **`OBX-01` (Single-transaction write).** An outbox row SHALL be written in the same
  transaction as the state change it represents. Publishing to a broker SHALL NOT be in
  that transaction. *This is the two-write problem; it is solved by ordering, not by
  hoping.*
- **`OBX-02` (Relay must not use a high-water-mark cursor).** A polling relay SHALL NOT
  use `WHERE id > last_seen AND published_at IS NULL` ordered by `id` as its only
  mechanism, because `id` order ≠ commit order: a lower-`id` row can commit after a
  higher-`id` row and be skipped forever by a cursor that has already advanced past it.
  *Source:* `concepts/event-driven-architecture-veteran-internals.md:77` names this the
  **commit-order gap**, and `:91` gives the exact failure: "If the relay worker uses a
  cursor filter (`WHERE id > last_seen_id`) rather than tracking publication flags, the
  poller records `last_seen_id = 102`. When row 101 commits later, **it is skipped
  permanently**." Permitted V1 mechanisms, in order of preference:
  1. `publication` flag + `FOR UPDATE SKIP LOCKED` claim (no cursor, no gap). The
     unpublished sweep predicate is `WHERE published_at IS NULL`
     (`playbooks/transactional-outbox-pg-relay.md:111`) backed by the partial index
     `CREATE INDEX idx_outbox_unpublished ON outbox_events (created_at)
     WHERE published_at IS NULL` (`:173`) so the sweep stays sub-millisecond;
  2. `LISTEN`/`NOTIFY` wake-up over an existing pinned session, with polling as the
     fallback (`playbooks/transactional-outbox-pg-relay.md:77` — "Runs as an independent
     service monitoring `outbox_channel` with polling fallbacks"). `NOTIFY` is lost on
     disconnect, so a heartbeat is mandatory;
  3. logical decoding / CDC — **deferred**. `concepts/event-driven-architecture-veteran-internals.md:94`
     is correct that "The WAL strictly records transactions in **commit order**,
     eliminating the gap", but `:106-109` records the cost: a replication slot pins WAL
     at its LSN, and on a low-traffic database where outbox inserts are infrequent the
     LSN never advances while background transactions keep writing — "PostgreSQL retains
     all WAL segments indefinitely, filling the filesystem until PostgreSQL shuts down
     into read-only mode." Debezium-class CDC is also an external Java/C tool and is
     forbidden by N1. A pure-Mojo logical-replication client is a large build and is an
     explicit (d) open decision.
- **`OBX-03` (Consumer inbox; producer-namespaced).** Every consumer of an integration
  event SHALL record `(source, event_id, tenant_id, consumer, consumed_at)` under a
  unique constraint and SHALL treat a duplicate insert with matching payload digest as a
  successful no-op (event IDs in `EVT-02` are producer-scoped, so omitting `source`
  would collide `id = "42"` across two producers; note in `drafts/sweet-events.md`
  `OBX-03` is relay lease/fencing and inbox is `OBX-04`). Deduplication SHALL be scoped
  per consumer, not globally, and relay lease/fencing tokens MUST be validated at the
  publication boundary where supported — otherwise `OBX-03` consumer inbox dedupe is the
  sole protection against a paused relay's in-flight duplicate publish. *Sources:*
  - `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md:109` "Idempotent
    Consumer with Transactional Inbox", `:131` `INSERT INTO inbox (consumer, event_id,
    received_at)`, `:147` "including the inbox insert, allowing safe broker retries",
    and the checklist `:277` "**Idempotent Inbox**: Deduplication checks occur within
    the same database transaction as the business mutation." — the dedup and the effect
    MUST be one transaction, or the crash between them reopens the two-write trap.
  - `enhanced/webhook-delivery.md:44` — a durable inbox record carries "provider,
    account scope, event identity, payload digest, processing status, and retry
    information", and "processing status distinguishes 'accepted' from 'completed'."
    Sweet SHALL model `accepted` vs `completed` as distinct states; a single boolean
    cannot express the crash between them.
- **`OBX-04` (Ordering is per-entity, not global).** The relay SHALL NOT promise global
  order. It SHALL promise per-`subject`/per-aggregate order only where the producer
  serialized on `seq` (see `EVT-03`), and the spec SHALL state plainly that a consumer
  seeing `seq` regression emits a metric rather than silently reordering. WHEN a
  message arrives before its preceding aggregate version, THE consumer SHALL **park**
  it and raise a retry signal rather than apply it or drop it — *Sources:*
  `concepts/event-driven-architecture-veteran-internals.md:100` "If zero rows are
  updated, the consumer parks the out-of-order message and raises a retry signal";
  `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md:154,165`
  "Conditional update enforcing per-aggregate causal ordering" / "Preceding event has
  not been processed yet; park or retry".
  And on the producer side, `enhanced/webhook-delivery.md:52`: "**Event B arrives before
  A.** … a later arrival of A must not roll the resource backward. Stripe does not
  guarantee event ordering."
- **`OBX-05` (Poison and lag alarms).** The relay SHALL expose `outbox_pending`,
  `outbox_oldest_age_ms`, `outbox_relay_lag_ms`, and `inbox_dup_total`. An alarm SHALL
  be defined on *lag rate* (`λ − μ`) and on DLQ growth, not on raw queue depth —
  `playbooks/implementing-event-driven-messaging-outbox.md:429` is explicit: "Alert on
  **Consumer Lag** ($\lambda - \mu$) rather than raw queue depth to detect queueing
  cliffs before Kingman's formula degrades wait times exponentially."
- **`OBX-06` (DLQ reuse).** Failed event deliveries SHALL reuse the `sweet-tasks` dead
  set semantics (Req 5) rather than inventing a second dead-letter mechanism.
- **`OBX-07` (Ambiguous outcomes are reconciled, not guessed).** WHEN a relay attempt
  ends in a timeout after the request left the process, THE relay SHALL NOT assume
  non-delivery. It SHALL record the attempt as ambiguous, re-drive idempotently, and
  reconcile. *Source:* `enhanced/kafka-rabbitmq-system-design-tradeoffs.md:103` —
  "`request timed out` does not mean `charge did not happen`."

**Acceptance tests:** commit-order gap test (insert row A with lower id, delay its
commit past row B, assert the relay publishes BOTH and never drops A; with
`SKIP LOCKED` claiming, B may publish before A — global commit order is NOT
guaranteed by polling relays, only per-aggregate `seq` ordering is, so ordering
assertions apply only where a stream declares them);
crash-between-state-and-outbox test (no outbox row ⇒ no publish, transaction rolled
back); duplicate-delivery test (inbox absorbs it, side effect runs once); NOTIFY
disconnect test (polling fallback picks up within one heartbeat).

---

### PROPOSED-03 · New spec `sweet-webhooks` — inbound verification + outbound delivery (F-03)

**Insertion target:** new `.kiro/specs/sweet-webhooks/{requirements,design}.md`
(namespace `WHK-01..` PROPOSED).

**Existing coverage:** `sweet-auth` `ct_eq` (constant-time compare) and
`IdempotencyContract`; `sweet-guard` GRD-05 (crash-safe, principal-scoped
`Idempotency-Key` store). Neither covers webhooks.

Proposed requirements (PROPOSED language):

- **`WHK-01` (Inbound: raw bytes, then verify, then parse).** Signature verification
  SHALL operate on the **raw request body bytes**, before JSON parsing, before any
  mutation, and before any authz side effect. The verifier SHALL bind a timestamp and
  SHALL reject outside a bounded tolerance window (replay window). Comparison SHALL use
  `ct_eq` (already `SW205`-gated). Order is mandatory: **verify → dedup → parse →
  handle**; a webhook that parses first has already spent the attack surface.
  *Source:* `enhanced/webhook-delivery.md:36` — "Signature schemes authenticate the
  provider's exact payload representation. Parsing JSON and serializing it again can
  change whitespace, field ordering, or escaping. Verify the raw body using the
  provider's documented library and header scheme … its verifier also checks timestamp
  tolerance. … These protocols should not be merged into one invented universal header
  contract." Sweet SHALL support named provider verifiers, not a Sweet-invented header.
- **`WHK-02` (Inbound: durable dedup before effect).** Provider event IDs SHALL be
  recorded durably before the handler runs, so a provider retry after a crash cannot
  double-apply. This is the same inbox discipline as `OBX-03`, scoped to the webhook
  endpoint.
- **`WHK-03` (Outbound: retry with bounded policy + `Retry-After`).** Outbound delivery
  SHALL use the `sweet-tasks` retry envelope semantics (Req 4) — full jitter, bounded
  attempts — and SHALL honor a provider `Retry-After` on 429/503 instead of sleeping a
  fixed interval. *Source:* `enhanced/notification-systems-architecture.md:403` — naive
  "Static `sleep()` on HTTP 429" vs "Bounded retry delay that honors `Retry-After` and
  adds policy-controlled jitter"; the failure mode is "Synchronized retries and repeated
  throttling". Also `:404`: blind rate ramp-up on success causes "Oscillation or
  sustained provider throttling" — Sweet's outbound webhook/rate policy SHALL be a
  tested rate-control policy constrained by configured provider limits, not a ramp.
- **`WHK-04` (Outbound: sign what you send).** Outbound webhook bodies SHALL be signed
  over the raw bytes with a timestamp bound in the signature, and the delivery record
  SHALL store the exact bytes sent so a signature can be reproduced for support.
- **`WHK-05` (No two-write trap).** The delivery intent SHALL be written durably
  (outbox/`sweet-tasks` enqueue) *before* the HTTP attempt; the attempt SHALL NOT be
  inlined in the request transaction that created the intent. *Source:*
  `enhanced/webhook-delivery.md:40` heads a section "The two-write trap" and `:42`
  gives both orderings and why both are wrong: "A crash between those operations can
  leave the event marked as seen without any job to finish it. Reversing the operations
  produces a different window: the job exists but the marker does not, so a retry can
  enqueue another job." `enhanced/claim-check-pattern-large-payloads.md:144` names the
  same structure as "The Dual-Write Atomicity Gap: Object Write vs Message Publish".
- **`WHK-06` (The four failure sequences are acceptance tests, not anecdotes.)**
  `enhanced/webhook-delivery.md:46-56` enumerates exactly the cases a webhook spec must
  state, and each SHALL become a named acceptance test in `sweet-webhooks`:
  1. *Commit succeeds; HTTP response is lost* → find the existing inbox record and
     acknowledge durable acceptance **without repeating the business effect**.
  2. *External effect succeeds; worker crashes before success is stored* → reuse a
     stable downstream idempotency key or reconcile with the provider. "A local mutex
     cannot resolve this uncertainty."
  3. *Event B arrives before A* → apply a domain transition/version rule; a later A
     must not roll the resource backward.
  4. *A duplicate ID carries a different payload* → treat it as an observable anomaly;
     **do not overwrite the original acceptance record silently.**
- **`WHK-07` (Idempotency-key design rules).** `enhanced/webhook-delivery.md:56`:
  "An idempotency key should identify one intended operation within its tenant/provider
  scope. A randomly regenerated key on every retry defeats the design. A permanent key
  derived only from a customer ID can suppress legitimate later purchases. Expiration
  should cover the actual replay horizon; a short Redis TTL is not a universal business
  guarantee." Sweet SHALL derive the key from (tenant, provider, intended operation),
  SHALL NOT regenerate it per attempt, and SHALL NOT scope it to the customer alone.
- **`WHK-08` (Integration events are public semantics).** Payload shape SHALL be chosen
  from *consumer* requirements and the message SHALL declare whether it is a historical
  fact, a change notification, or a replaceable state snapshot
  (`enhanced/webhook-delivery.md:58`). An ID-only event "can force a synchronous
  callback and expose current state rather than event-time state"; a larger event cuts
  that temporal coupling at the cost of payload-evolution and privacy obligations.
  Sweet SHALL make this a declared enum on the event, not an implicit convention.

**Acceptance tests:** signature mismatch rejected before parse; replayed signature
outside the window rejected; duplicate provider event ID absorbed; crash between
intent-write and send ⇒ retried exactly once more, not lost; 429 with `Retry-After`
honored with jitter; plus the four failure sequences of `WHK-06` as named crash-point
tests. *The acceptance criterion, verbatim from `enhanced/webhook-delivery.md:60`:*
"**one intended business effect with observable recoverable states**, not merely one
queue message." Test crash points "around durable acceptance, lease renewal, downstream
execution, and completion storage."

---

### PROPOSED-04 · `SW215` — freeze-time schema-compatibility catalog gate (F-04)

**Insertion targets:**
- `.kiro/specs/sweet-api-framework/operation-ir.md` — the "Deterministic Offline
  Diagnostics" list at line 281 (currently lists `SW101`–`SW210`, `SW301`–`SW302`,
  `SW504`–`SW512`; append `SW215` after `SW210` or synchronize `SW211`–`SW215` with the
  canonical catalog).
- `.kiro/specs/sweet-agent-experience/diagnostic-catalog.md` — new row after `SW214`
  (line 40).

**ID-space note:** `SW211`–`SW214` are already allocated to `sweet-validator`
(`diagnostic-catalog.md:38-40`). Next free code in this block is **`SW215`** —
PROPOSED, must be reconciled by the owner of the `SW2xx` block.

Proposed language (PROPOSED):

> **`SW215` (Published-schema compatibility regression).** When a package publishes an
> integration event, a webhook payload, or a `sweet-codec` message schema, `AppPlan.freeze()`
> SHALL compare the new schema against the recorded compatibility catalog for that `type`
> and SHALL fail on a backward-incompatible change that lacks an explicit major-version
> bump. Incompatible-by-design changes MUST bump the version component of `type`
> (`orders.shipped.v1` → `v2`), after which the catalog records a *new* lineage and the
> old lineage remains acceptable during its compatibility window.

**Why this and not a schema registry:** a runtime registry is an external service
(probably violating N1) and a runtime dependency Sweet does not want. A *checked-in
compatibility catalog* compared at freeze time is pure-Mojo, offline, and runs in CI
with no infrastructure. *Inference:* OKF recommends a registry with
`BACKWARD_TRANSITIVE` enforcement in CI; the CI-gate intent is what matters, not the
registry process.

**Acceptance test:** add a required field to a published `v1` schema without a version
bump ⇒ freeze fails `SW215`; bump to `v2` ⇒ freeze passes and both lineages are listed.

---

### PROPOSED-05 · AMEND `sweet-validator` Req 50 + bind `sweet-codec` to the view-lifetime rules (F-05)

**Insertion targets:**
- `.kiro/specs/sweet-validator/requirements.md` — extend **Requirement 50** ("Model
  Migration and Versioning") with criteria 11–14 (PROPOSED).
- New `.kiro/specs/sweet-codec/requirements.md` (queued in `TODO.md`) — inherit
  explicitly.

Proposed additions to Req 50 (PROPOSED language):

11. THE Validator SHALL distinguish **model** migration (Req 50.1–50.10, semantic
    transformation between schema versions) from **wire** compatibility (whether a
    producer and consumer can interoperate across versions without transformation).
12. Wire compatibility SHALL be declared per schema as one of
    `backward | forward | full | none`, and the compatibility declaration SHALL be
    checked against a recorded schema history at freeze time (`SW215`).
13. Unknown-field policy SHALL be explicit per schema (`reject | ignore | preserve`).
    `preserve` SHALL round-trip unknown fields byte-for-byte through a decode/encode
    cycle; `reject` SHALL fail with a value-blind `422`. There SHALL be no implicit
    default.
14. Defaults SHALL be applied *after* compatibility checking so that a consumer's
    default cannot mask a producer's omission.

**`sweet-codec` inheritance (PROPOSED):** `TODO.md` describes codec as a msgspec port
with "direct receive-slab hydration with 0 intermediate DOM allocations". That is the
exact hazard `03-orm-deep-dive.md` F1 found for DB rows (zero-copy views into a buffer
whose lifetime is shorter than the entity's), already amended there as **A1** (two-tier
hydration: copy for owned entities, scoped-cursor views only). `sweet-codec` SHALL
inherit it rather than rediscover it. *Source:* `enhanced/wire-format-boundaries-11.md:35`
states the same hazard in the wire-format domain: "**The hidden edge case is a retained
view.** If a request handler stores a FlatBuffers view after its input buffer is
returned to a pool, later reuse can make the view read another request's bytes. Copy the
needed values or transfer buffer ownership explicitly."

- Decoded structs that outlive the receive slab SHALL own copies.
- Views SHALL be offered only through an explicit scoped cursor valid for the current
  input epoch (`INV-M5` semantics).
- Anything crossing an I/O suspension SHALL satisfy `ParkSafe` (`SW106`) — codec
  outputs parked in a `PendingSlot` are bounded owned bytes, never slab views.

*Verification (PROPOSED, shaped from `enhanced/wire-format-boundaries-11.md:39-41`):*
hold a decoded view past slab release in a debug harness and assert the ownership rule
rejects it or preserves the bytes; feed old readers new messages, new readers old
messages, truncated buffers and corrupted offsets; benchmark selected-field reads vs
full materialization with cold and warm buffers, different payload sizes and realistic
concurrency.

---

### PROPOSED-06 · AMEND `mojo-orm` → **PROPOSED Requirement 67: Expand-Contract Phasing** (F-06)

**Insertion target:** `.kiro/specs/mojo-orm/requirements.md`, appended after
**Requirement 66 (Single-Round-Trip Upsert)** at line 1129.
**ID-space note:** the numbered space runs 1–66; Req 67 is PROPOSED and must be
reconciled with the owner of that space (and it is the requirement that *owns*
`sweet-migrate` in `TODO.md`).

Proposed language (PROPOSED), sourced from
`concepts/zero-downtime-migrations-expand-contract.md:36-40,54,56`:

> **Requirement 67: Expand-Contract Phasing for Live Migrations**
>
> **User Story:** As an operator, I want migrations phased so that old and new
> application versions run against the same database simultaneously, so a rollback is
> a deploy, not a restore.
>
> 1. Every migration SHALL be classed `expand | migrate | backfill | verify | contract`.
>    **Contract** steps SHALL be forbidden while any application instance still runs a
>    version that reads the dropped/renamed object.
> 2. **Expand** steps SHALL be additive only: new nullable columns, new tables, indexes
>    created `CONCURRENTLY`, check constraints landing `NOT VALID` first. No rename, no
>    drop, no NOT NULL without a default, in an expand step. *OKF:* "Old code keeps
>    running untouched — new structures are simply unused" (`:36`).
> 3. **Migrate** steps SHALL keep the OLD representation authoritative for reads
>    throughout the mixed-version rollout. If new instances dual-write without a DB-level
>    synchronization trigger, an old instance can still overwrite ONLY `old_col` after a
>    new instance wrote `(old_col, new_col)` — leaving `new_col` **non-null AND stale**!
>    Therefore, reads SHALL NOT switch to `new_col` (nor `COALESCE(new_col, old_expr)`,
>    which would return the stale non-null `new_col`!) immediately when old writers
>    drain; read cutover is safe ONLY after (a) a database trigger kept both
>    representations synchronized on every write, OR (b) all old-only writers have
>    drained AND **Backfill + Verify** (`67.4`–`67.5`) has reconciled every row where
>    `new_col IS DISTINCT FROM transform(old_col)` (not merely `WHERE new_col IS NULL`).
>    The two overlapping **compatibility windows** — backward (new schema
>    still serves old code) and forward (old column still present under new code) —
>    are what make a fleet roll one instance at a time instead of atomically (`:40`).
> 4. **Backfill** SHALL be performed in throttled keyset batches
>    (`ORDER BY id LIMIT n FOR UPDATE SKIP LOCKED`, `:37`) with a configurable rate and
>    SHALL halt (not fail) when replication lag exceeds a configured threshold — the
>    migration is paused, the operator is told, nothing is corrupted. "This is won or
>    lost on observability: backfill progress, replication lag, per-version error
>    rates" (`:37`).
> 5. **Verify** SHALL be a COMPLETE parity proof over the full remaining population
>    (row counts + checksums/digests per representation) with the acceptance
>    threshold stated in the migration — sampling may guide debugging but SHALL NOT
>    by itself authorise contract, since a sample can miss the one unbackfilled row
>    whose old value contract would destroy. Contract SHALL NOT run on "looks fine" or on the calendar; it SHALL
>    run on measured parity — "contract on measured parity (zero gap sustained,
>    fallback-free serving, clean deploy manifest) — never on the calendar" (`:54`).
> 6. **Contract** steps SHALL be a separate, separately-reviewable migration applied
>    only after verify passes, and SHALL be individually revertible. The pattern is
>    deliberately asymmetric: "Expand and migrate reverse cleanly … contract destroys
>    data and has no in-place reversal, only point-in-time restore plus re-backfill"
>    (`:54`). A per-phase reversibility map SHALL be written before the first deploy,
>    not during the incident (`:56`).
> 7. Each phase SHALL record its own start/end and the app-version range it was valid
>    for, so an operator can answer "which app versions are safe against this schema?"
>    from the migration ledger alone.
>
> **Relationship to Req 3 / Req 63:** Req 3 (Live Migration Engine) supplies the
> engine; Req 63 (Migration Safety) supplies advisory lock, drift detection, dry-run
> and checksums; Requirement 67 supplies the *phasing discipline* those two do not
> currently impose. All three SHALL compose.

**Acceptance tests:** a contract step attempted while a registered old app version is
alive ⇒ rejected; backfill under artificial lag ⇒ halts and reports, resumes when lag
clears; a migration missing a parity threshold ⇒ cannot transition to contract; the
reversibility map is present for every phase before expand runs.

---

### PROPOSED-07 · AMEND `mojo-orm` → **PROPOSED Requirement 68: Sparse-attribute shape guidance** (F-07)

**Insertion target:** `.kiro/specs/mojo-orm/requirements.md`, after Requirement 67.
**ID-space note:** PROPOSED, same reconciliation as Req 67.

Proposed language (PROPOSED), sourced from `concepts/eav-vs-normalized-vs-jsonb.md:32,34,36-39,53,57,59`:

> **Requirement 68: Sparse and Dynamic Attribute Storage**
>
> 1. THE ORM SHALL document three supported shapes and the workload each is for:
>    **normalized columns** (queryable, constrained, relational), **JSONB document**
>    (flexible, partial-queryable, GIN-indexable), **EAV** (last resort — schemaless
>    entity/attribute/value). *OKF working model (`:32`):* "each option relocates the
>    cost rather than removing it" — EAV's `N` attributes means `N` self-joins with all
>    values cast as text (`12,555 vs 1,249` in Coussement's four-attribute fetch
>    `[reported, not reproduced, OKF-T3]`); normalized wins for *known, stable*
>    attributes but every new attribute is a migration; JSONB was `~3×` smaller on disk
>    (`2.08 GB vs 6.43 GB` `[reported, not reproduced, OKF-T3]`) in that migration.
> 2. EAV SHALL be explicitly discouraged as a default and SHALL require a stated
>    justification in the migration. The permitted narrow case is "per-attribute audit
>    trails, 10K+ distinct attributes" (`:51`), where JSONB GIN over 10K keys bloats
>    and audit needs row history anyway.
> 3. JSONB attribute access paths SHALL declare the operator class they need, and the
>    spec SHALL ship the **operator↔index matrix**: a GIN index accelerates **only**
>    `@>`/`?`/`?|`/`?&` (plus JSONPath with the right opclass) — "a `->>` extraction
>    query over a GIN-indexed column still seq-scans" (`:34`). OKF `:57` cites SitePoint's
>    illustration (`@>` `~1 ms` — or `~0.08 ms` on expression B-tree — vs `->>` `285 ms`
>    seq-scan `[reported, not reproduced, OKF-T3]`; note `:57`'s prose writes "3,500×",
>    which matches `285 / 0.08`, whereas `285 / 1` is `285×` — quote the physical
>    mechanism, not the ratio, invisible in code review without `EXPLAIN (ANALYZE, BUFFERS)`).
> 4. THE ORM SHALL ship the index-selection decision procedure (`:36-39`): same 1–3
>    keys always → expression B-tree on `(attributes ->> 'key')` (`~6×` smaller than GIN,
>    `0.08 ms` equality `[reported, not reproduced, OKF-T3]`, range-capable,
>    partializable); varied keys with containment → default GIN `jsonb_ops` (every
>    INSERT/UPDATE pays per-key indexing, `~+38%` write cost at 1M rows
>    `[reported, not reproduced, OKF-T3]`); containment only → GIN `jsonb_path_ops`
>    (`~37%` smaller `[reported, not reproduced, OKF-T3]`, no existence operators).
> 5. **The promotion rule that prevents swamp:** a key filtered in *most* queries is not
>    a JSONB key at all — extract it to a real column where planner statistics,
>    foreign keys and constraints can see it (`:39`). Mixed shapes SHALL be the default
>    recommendation: "typed columns for the stable core, JSONB for the flexible
>    remainder" (`:53`).
> 6. JSONB SHALL NOT be used where referential integrity is required (`:50`) — JSONB
>    cannot enforce foreign keys.
> 7. GIN write amplification SHALL be budgeted, not discovered: "ten GIN-indexed JSONB
>    columns can double or triple write latency, and `gin_pending_list_limit`/VACUUM
>    becomes load-bearing" (`:59`). Index-free JSONB columns SHALL be an allowed and
>    documented choice for job-only data.

**Acceptance test:** a query using `@>` against a JSONB path without the matching
operator class emits a diagnostic at plan/registration time; a schema with a
most-queries key left inside JSONB emits a promotion hint.

---

### PROPOSED-08 · AMEND `sweet-tasks` → **PROPOSED Requirement 15: consumer-side idempotency and alarm thresholds** (F-08)

**Insertion target:** `.kiro/specs/sweet-tasks/requirements.md`, appended after
**Requirement 14 (Durable Tier Throughput Gate)**.
**ID-space note:** Requirements run 1–14; Req 15 is PROPOSED.

Proposed language (PROPOSED):

> **Requirement 15: Consumer-Side Idempotency and Alarm Thresholds**
>
> 1. THE framework SHALL derive a **downstream side-effect idempotency key** from the
>    task's `idempotency_key` (Req 3) plus the effect name, so that "call provider X
>    for task T" is one logical effect across retries. The key SHALL NOT be derived from
>    attempt count or wall-clock time.
> 2. WHEN a task calls an external HTTP API, the task SHALL record the provider's
>    idempotency token if the provider returns one, and SHALL reuse it on retry.
> 3. THE metrics contract (Req 9.1) SHALL add alarm *thresholds*, not just series:
>    `enqueue_commit_lag_ms` p99 over a configured budget; dead-letter count strictly
>    increasing over a window; lease-expired count rate. Depth alone SHALL NOT be an
>    alarm (see F-09/`OBX-05`).
> 4. WHEN the dead-letter set grows while queue depth is flat, THE system SHALL
>    surface this as a distinct condition — a stuck poison task and a healthy backlog
>    are different failures and SHALL NOT share an alert.

**Acceptance test:** a task retried three times against a recording fake provider
issues exactly one provider-side effect; a growing dead set with flat depth raises the
distinct condition.

---

### ADOPT-09 · The four delivery boundaries (F-09)

**Insertion target:** `sweet-tasks` design/docs narrative (documentation discipline,
not a new numbered requirement).

Proposed normative sentence (PROPOSED):

> THE `sweet-tasks` documentation SHALL state, for every documented guarantee, **which
> of the four boundaries it covers**, per
> `enhanced/kafka-rabbitmq-system-design-tradeoffs.md:94-99`:
> 1. **Producer → broker** — did the broker accept a publication, and was it
>    replicated/persisted under the configured policy?
> 2. **Broker → consumer** — can a failure cause loss, redelivery, or duplicate
>    observation?
> 3. **Consumer state update** (the DB write) — were business state and the broker
>    offset/ack committed atomically?
> 4. **External side effect** (email, payment, webhook, another service) — did it
>    execute exactly once?
>
> A single word such as "exactly-once" SHALL NOT be used without naming its boundary.
> `:101` adds the corollary Sweet must state for its own tiers: publisher confirms
> address (1), consumer acks address (2), and "both leave duplicate/effect handling at
> the application boundary."

*Source:* `enhanced/kafka-rabbitmq-system-design-tradeoffs.md:92` — "Avoid saying
either product provides 'exactly-once delivery' without naming what is atomic." Sweet
already has the raw material to be honest (Req 1 semantics, Req 2 durability window,
Req 3 idempotency); this makes the honesty structural.

---

## Rejection / quarantine list

| # | OKF item | Verdict | Why it must not be copied into Sweet |
|---|---|---|---|
| R-1 | `enhanced/neki-sharded-postgres-lifecycle.md` + `neki-118m-qps.md` scale figures | **REJECT** | A sharded, multi-TB, 118M QPS estate. Sweet V1's durable tier is a single PostgreSQL with an advisory-lock leader (`sweet-scheduler` Req 11). Importing these numbers as targets or as evidence for any Sweet bound would be false precision. Cite only as "a larger system needed X", never as a Sweet requirement. |
| R-2 | `enhanced/duckdb-embedded-vectorized-execution.md` | **REJECT** | No OLAP package in `TODO.md`; DuckDB is a C++ extension host and conflicts with N1 (pure-Mojo runtime). Its morsel/vector ideas are interesting for a future analytics story, not for this corpus. |
| R-3 | "Choose Kafka vs RabbitMQ" broker-selection guidance | **REJECT as spec content** | Sweet V1 brokers are `MemoryBroker` and `PostgresBroker` (`sweet-tasks` Req 1/2); no external broker exists. Only the *semantics* lessons (per-boundary guarantees, priority-queue starvation) are carried forward (F-09, F-10). |
| R-4 | EventStorming workshop process (`enhanced/eventstorming-collaborative-domain-modeling.md`) | **REJECT as spec delta** | It is a facilitation method, not a Sweet requirement. If the owner wants it, it belongs in `sweet-agent-experience` process docs, not in a requirements file. |
| R-5 | `enhanced/postgres-vacuum-full-index-only.md` / `postgres-fsm.md` internals | **QUARANTINE** | Real PostgreSQL internals, but they are operational tuning guidance for `sweet-pg` ops docs — not requirement language. Any adoption must be re-derived from the PostgreSQL version Sweet actually pins, not from OKF's prose. |
| R-6 | Event sourcing as a default persistence model (`concepts/event-sourcing-fundamentals.md`) | **QUARANTINE** | The file is sound and its line 68 is exactly what Sweet *should* take: the mitigation column for "Old streams cannot be rehydrated after a schema change" is "**Versioned event types, upcasters, and replay tests**" — and `sweet-state` ST-08 already carries durable history, `history_mask` and upcasters. What must NOT be imported is the *package*: no event-store exists in `TODO.md`, and line 73 warns "an event store should not be confused with a message broker." Adopt the discipline, not the store. |
| R-7 | Claim-check object-store blueprint (CloudEvents + S3/KMS envelope) | **QUARANTINE (F-11)** | Requires object storage and KMS that Sweet does not have. Record the shape only; do not spec an `aws-s3` field into a Sweet envelope. |

---

## Open decisions for the owner

1. **Relay mechanism for V1 outbox:** polling with `publication` flag + `SKIP LOCKED`
   (simplest, pure-Mojo, works with `sweet-pg`'s existing pool) vs `LISTEN`/`NOTIFY`
   with polling fallback (lower latency, needs a pinned session and a heartbeat) vs
   logical decoding (best latency, but see the replication-slot WAL hazard at
   `concepts/event-driven-architecture-veteran-internals.md:106-109`, and Debezium
   itself is N1-forbidden). **Recommendation (c):** ship polling + `SKIP LOCKED` in V1,
   design the interface so `NOTIFY` can be added without an API break, defer CDC. If
   CDC is ever adopted it MUST ship slot-lag monitoring and an advance/eviction policy
   in the same change.
2. **Where does the outbox live?** Fold `sweet-outbox` into `sweet-stream` (the
   faststream port), into `sweet-tasks` (it already owns transactional enqueue), or as
   its own package. **Recommendation (c):** its own package — the relay and inbox are
   consumed by `sweet-stream`, `sweet-celery`, `sweet-webhooks` and `sweet-state` alike;
   folding it into any one of them makes the others depend on a sibling's API.
3. **Does `sweet-events` exist, or is the envelope a section of `sweet-stream`?**
   **Recommendation (c):** a thin `sweet-events` spec (envelope + versioning only) with
   `sweet-stream` as its first implementation, so `sweet-celery`/webhooks can share it
   without pulling in a broker.
4. **Compatibility catalog storage:** checked-in JSON/JSONL per `type` vs a database
   table in the `sweet-pg` store. **Recommendation (c):** checked-in — it must be
   diffable in code review, and freeze-time checks must not need a live database.
5. **Req 67/68 numbering:** whether expand-contract lands in `mojo-orm` (as proposed)
   or in a new `sweet-migrate` spec that `mojo-orm` references. `TODO.md` lists
   `sweet-migrate` (alembic port) separately, so the owner must pick one home for the
   requirement text to avoid two specs claiming migration phasing.
6. **Priority lanes (F-10):** confirm the V2 `DR-28` priorities design uses *distinct
   queues per class*, not priority fields in one queue, before any V2 work starts.
   OKF gives the arithmetic and the three acceptable techniques
   (`enhanced/notification-systems-architecture.md:79-95`): under strict priority,
   $\mu_{\text{low}} = \max(0, \mu - \lambda_{\text{high}})$, so sustained high-priority
   load drives lower-class service to *zero*. The three production answers are
   (1) **weighted scheduling** (e.g. 70/20/10 shares — reserves opportunity but does
   not guarantee latency when demand exceeds capacity), (2) **dynamic priority aging**
   ($P_{\text{effective}} = P_{\text{base}} + \alpha \cdot t_{\text{wait}}$, needs
   explicit units/bounds/tie-breaks), (3) **capacity isolation via dedicated worker
   fleets** (P0 critical / P1 transactional / P2 bulk). Decision (d): which of the
   three is in scope for V2, and whether P2 bulk is throttled against a downstream
   provider capacity rather than a local CPU budget.

---

## Appendix — "chosen ones": non-obvious systems insights

Things a senior engineer would want written into the spec rationale, with sources.

1. **`ORDER BY id` is not commit order.** A polling relay with `WHERE id > last_seen`
   ordered by `id` silently loses rows whose transaction commits out of sequence —
   the cursor has already advanced past them. This is why the outbox relay must claim
   rows (`SKIP LOCKED` over `WHERE published_at IS NULL`) or be woken (`NOTIFY` + poll),
   never chase a numeric watermark.
   (`concepts/event-driven-architecture-veteran-internals.md:77,91`;
   `playbooks/transactional-outbox-pg-relay.md:77,111`.)

2. **A deep queue is not an alarm; a growing one is.** Raw depth is high whenever
   throughput is healthy. The alarm that matters is the *rate* difference between
   arrival and drain (`λ − μ`), and a dead-letter set growing while depth is flat is a
   different failure (poison) from a backlog (slow consumer). They must not share an
   alert. (`playbooks/implementing-event-driven-messaging-outbox.md:429` lag alerting;
   `sweet-tasks` Req 9.1 already exposes the series but not the threshold.)

3. **Priority fields inside one queue starve the fleet — and the arithmetic is one
   line.** Under strict priority, $\mu_{\text{low}} = \max(0, \mu - \lambda_{\text{high}})$:
   if high-priority arrivals match or exceed service capacity, lower-class service is
   exactly zero, and the messages then blow their TTL. Production engines answer with
   weighted scheduling, priority aging, or dedicated fleets — and the decision matrix
   adds the hardware-level version: "Distinct broker queues per class with dedicated
   worker fleets" vs "Single shared queue with priority fields", whose risk is
   "Worker starvation and memory prefetch inversion". Kafka makes in-partition priority
   architecturally impossible (offset reordering is forbidden) — priority there means
   dedicated topics. If Sweet's V2 `DR-28` priorities are built as a priority column on
   one table, they will rediscover this.
   (`enhanced/notification-systems-architecture.md:73-95,396-397`.)

4. **Verify the webhook on the raw bytes, before parsing.** Any parse-then-verify
   ordering spends the entire attack surface on unauthenticated input. Bind a timestamp
   into the signature so a captured request cannot be replayed forever. The same
   discipline applies outbound: sign the exact bytes you stored, so you can reproduce a
   signature during support. (`enhanced/webhook-delivery.md`.)

5. **The two-write trap is structural, not a bug.** Writing an intent and then acting
   on it always has a window where one succeeded and the other did not. The fix is
   never "retry harder" — it is to write the intent durably first and make the action
   idempotent against the intent's key. This is the same shape as `sweet-tasks` Req 2.1
   (state + task row in one transaction) and as ST-08's deterministic outbox keys.
   (`playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`;
   `enhanced/webhook-delivery.md`.)

6. **Model migration and wire compatibility are different problems.** Req 50 solves
   "how do I transform v1 data into v2". It does not solve "can a v1 producer talk to
   a v2 consumer". The second is answered by an explicit compatibility declaration
   (`backward | forward | full | none`) checked against history at freeze time —
   and by refusing to let a consumer's default mask a producer's omission.
   (`enhanced/wire-format-boundaries-11.md` + `sweet-validator` Req 50.)

7. **Contract only on measured parity.** The single most common zero-downtime migration
   failure is dropping the old column after a backfill that was never verified against
   the old representation. Making *verify* a named phase with a stated acceptance
   threshold, and *contract* a separately-reviewable migration, converts a hope into a
   gate. (`concepts/zero-downtime-migrations-expand-contract.md`.)

8. **Zero-copy into a shorter-lived buffer is a use-after-free with a friendly name.**
   `03-orm-deep-dive.md` F1 already found this for DB rows (and Amendment A1 fixed it).
   `sweet-codec`'s planned "direct receive-slab hydration with 0 intermediate DOM
   allocations" (`TODO.md`) is the same trap on the message path: a struct view into a
   receive slab that is recycled at the next read. Copy on retain; view only inside a
   scoped cursor. (`docs/research/03-orm-deep-dive.md`; `enhanced/wire-format-boundaries-11.md`.)

9. **A schema registry is optional; a compatibility gate is not.** OKF recommends a
   registry enforcing `BACKWARD_TRANSITIVE` in CI. What Sweet actually needs is the
   *gate* — a checked-in compatibility catalog compared at `AppPlan.freeze()`. That is
   pure-Mojo, offline, reviewable in a diff, and needs no runtime service (N1).
   (`concepts/domain-vs-integration-events.md`; inference (b) from the CI-gate intent.)

10. **Per-entity sequence numbers turn ordering bugs into metrics (once IDs handle dedupe).**
    Without a `seq` per aggregate, a gap and an in-order stream look identical; without
    `(source, event_id)` inbox deduplication, a redelivery and an out-of-order `seq`
    regression get confused. Pairing `(source, event_id)` dedupe with per-aggregate `seq`
    makes a redelivery a no-op, a gap a counter, and a late lower-`seq` event parkable
    rather than dropped.
    (`concepts/domain-vs-integration-events.md:54`.)

11. **A logical replication slot can fill the disk while the database is idle.** CDC
    "eliminates the commit-order gap" because the WAL is in commit order
    (`concepts/event-driven-architecture-veteran-internals.md:94`) — but the same
    document's `:106-109` is the part nobody reads before adopting it: a slot pins WAL
    at its LSN; if outbox inserts are infrequent the LSN never advances; background
    transactions (sessions, audits, health checks) keep writing; PostgreSQL "retains
    all WAL segments indefinitely, filling the filesystem until PostgreSQL shuts down
    into read-only mode." Any future Sweet CDC story MUST ship slot-lag monitoring and
    an eviction/advance policy in the same change, or it is a production outage with a
    green dashboard.

12. **An ID-only event is a time-travel bug.** `enhanced/webhook-delivery.md:58`: "An
    ID-only event can force a synchronous callback and expose *current* state rather
    than *event-time* state." Every consumer that resolves an ID at handling time has
    silently coupled to the producer's present, not to the moment the fact occurred.
    The fix is not a bigger payload by default — it is declaring the message a
    historical fact, a change notification, or a replaceable state snapshot, so the
    consumer knows which of those three contracts it bought.

13. **Codec budgets are already decided; the spec just has to inherit them.**
    `sweet-tasks` Req 2.7 already says "V1 uses identity encoding. Reject unavailable
    codecs at configuration time per [N1]" — so `sweet-codec` starts from *no* wire
    codec on the task path, and every added codec is a freeze-time capability decision,
    not a runtime plugin. Combined with `SW215` (compatibility gate) and `A1`
    (copy-on-retain), the codec spec is three inherited rules plus the format table —
    it does not need a new architecture.
