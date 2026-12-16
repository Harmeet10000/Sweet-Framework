---
type: SpecDraft
title: "PROPOSED sweet-webhooks — provider webhook inbox and outbound delivery"
description: "Draft requirements reconciling swarm reports 05 (F-OBS-06), 06 (F-03), 07 (F-01/F-21). All IDs PROPOSED; promote into .kiro/specs/sweet-webhooks/ only after owner ID reconciliation."
tags: [okf-swarm, draft, webhooks, idempotency, durable-inbox]
generated: "2026-12-16"
status: draft
sources: [../05-observability-failures-ember.md, ../06-data-events-migrations-mimo.md, ../07-gap-map-new-specs-deepseek.md]
---

# PROPOSED `sweet-webhooks` — requirements (draft)

Owning ID space: `WH-*` (all IDs below **PROPOSED**; reconcile against `sweet-guard`
`GRD-*` and `sweet-tasks` Req 3 before freezing). Depends on: `sweet-validator`
(raw body + bounded `SchemaNode` decode), `sweet-auth` (`ct_eq`, `SecretBytes`),
`sweet-guard` (idempotency scope), `sweet-memory` (`INV-M1..M8`, `256 B` `PendingSlot`),
`sweet-tasks` (generation-fenced leases/DLQ), `sweet-events` (PROPOSED outbox/inbox),
`sweet-http-client` (`EgressPolicy.PublicOnly`, `SW323`), `sweet-resilience` (backoff,
jitter, retry budget), `sweet-state` (`MachineSpec`, `ST-08` `@durable` workflows),
`mojo-orm` (transactions), `sweet-observability` (`WideEventSlot`, `CoreMetrics`).

## Glossary

- **Provider event**: one externally delivered notification (payment, entitlement,
  fulfilment) identified by a producer-scoped event ID.
- **Inbox record**: the single durable row created on verified inbound acceptance,
  combining deduplication and worker queue state in one store write.
- **Outbound intent**: the durable outbox/task row written in the same SQL transaction
  as the originating domain state change before any outbound HTTP attempt.
- **Ack**: the HTTP `2xx` response. Ack means *durable inbox commit*, never *business
  effect applied*; if the socket drops after commit before the provider reads `2xx`,
  redelivery re-acks from the existing inbox row without duplicating effects.

## Requirements (PROPOSED)

- **WH-01 (PROPOSED — stable identity & tenant binding).** Every provider event SHALL
  carry a producer-scoped stable `event_id` (`operation_id`), `event_type`,
  `schema_version`, `occurred_at` (business occurrence timestamp), `sig_timestamp`
  (signature timestamp), and a verified `tenant_scope` bound from the endpoint/secret
  configuration (never trusted from unauthenticated payload claims). Retries and
  redeliveries SHALL reuse the identical `event_id` while minting a fresh per-delivery
  `attempt_id`; minting a new `event_id` per attempt is a defect. (05 F-OBS-01.)
- **WH-02 (PROPOSED — bounded raw-byte HMAC verification, `ct_eq`, replay window &
  inbound secret rotation).** Inbound verification SHALL enforce strict pre-parse
  resource caps (`INV-M1..M8`): `max_webhook_header_bytes` (within `SW209`),
  `max_signature_candidates` (e.g. `<= 4` header tags × `<= 4` active/retiring keys,
  bounding worst-case MAC CPU work), and streaming `max_webhook_body_bytes` (rejecting
  oversize payloads with `413` before opening any DB transaction). Verification SHALL
  run over the exact raw wire body bytes **before** JSON parsing, schema validation,
  or canonicalisation (`06` F-03; OKF `webhook-delivery.md:36`), following the
  provider's exact signing-input construction binding `sig_timestamp` (plus provider
  message ID where defined) and raw body bytes — never an unsigned timestamp header
  or re-serialised JSON. Candidate digests SHALL be compared exclusively via
  compiler-fenced constant-time `ct_eq` (`SW205`) against `SecretBytes` (`AUTH-07`,
  supporting `1` active + `<= 3` retiring secrets with explicit `retires_at_utc`
  overlap during rotation without leaking which key slot failed). Replay protection
  SHALL enforce both maximum past age (`now_utc - sig_timestamp <= past_tolerance_s`)
  and future clock-skew ceiling (`sig_timestamp - now_utc <= future_skew_s`); inbox
  retention (`WH-03`) SHALL exceed `past_tolerance_s` plus the provider's retry horizon.
- **WH-03 (PROPOSED — single-write durable inbox & post-commit ack-loss recovery).**
  Verification success SHALL persist **one** durable inbox row (`UNIQUE (provider,
  tenant_scope, event_id)`, storing `payload_sha256`, `status = 'accepted'`,
  generation-fenced lease columns, and bounded payload bytes) in a single short SQL
  transaction — eliminating the `SETNX`-then-enqueue two-write crash trap while never
  holding a DB transaction across network waits (`SW404`) or pinning a `64 KiB`
  `RequestArena` across I/O (`256 B` `PendingSlot`, `SW106`/`SW210`, `@secret` wipe
  per `INV-M7`). Because TCP/HTTP cannot form an atomic transaction with the DB commit,
  a crash *after* `WH-03` commits and *before* HTTP `2xx` reaches the provider leaves
  the committed inbox row without a delivered ack: on redelivery, conflict resolution
  on `(provider, tenant_scope, event_id)` SHALL check `ct_eq(stored_payload_sha256,
  incoming_payload_sha256)` — returning `2xx` idempotently if equal (without creating
  a second job or re-running a `completed` effect), or preserving the original record,
  emitting a `WARNING+` security `WideEvent`, and rejecting (`409`/`422`) if mutated.
- **WH-04 (PROPOSED — ack boundary & lease-fenced worker separation).** HTTP `2xx` ack
  SHALL be sent only after `WH-03` commits (if the DB/inbox store is unavailable, fail
  before `2xx` so the provider retries). Business effects SHALL NEVER run inline before
  ack; workers claim `accepted` or lease-expired (`lease_until <= clock_timestamp()`)
  inbox rows via `FOR UPDATE SKIP LOCKED` + monotonic `lease_gen` (`sweet-tasks`
  Req 6.3, rejecting stale completions per `SW501`).
- **WH-05 (PROPOSED — atomic effect + dedupe vs external idempotency).** For same-DB
  domain mutations (`mojo-orm`), the business write, any emitted outbox rows
  (`sweet-events` PROPOSED `OBX-01`), the consumer dedupe record `(provider, event_id,
  tenant_scope, consumer_id)`, and the inbox transition `status = 'completed'`
  (`WHERE id = $1 AND lease_gen = $2`) SHALL commit in **one SQL transaction** —
  preventing cross-producer ID `42` collisions, cross-tenant collisions, and
  worker-crash double execution. Where the handler must call an external
  non-transactional API, it SHALL persist/derive a deterministic downstream
  `idempotency_key` from `(provider, tenant_scope, event_id, consumer_id)` *before*
  releasing `DbTxHandle` (`SW404`), and reconcile ambiguous timeouts via that stable
  key rather than minting per-attempt keys.
- **WH-06 (PROPOSED — out-of-order & monotonic version guard).** Provider events
  carrying a monotonic version/sequence SHALL apply per `(tenant_scope, aggregate_id)`
  under a conditional version guard (`WHERE version < $incoming_version`); stale
  versions SHALL be recorded (`ignored_stale`) and acknowledged, never rolling state
  backward. `sig_timestamp` (transport replay guard) and `occurred_at` (domain time)
  remain distinct; domain ordering uses provider version / `occurred_at`.
- **WH-07 (PROPOSED — outbound transactional intent, `EgressPolicy.PublicOnly` SSRF
  confinement, zero redirects & bounded response drain).** Outbound webhook intents
  SHALL commit in the **same SQL transaction** as the originating state change
  (eliminating the outbound state-vs-dispatch two-write trap) and dispatch
  asynchronously outside any DB transaction (`SW404`) with bounded exponential
  backoff + full jitter (`sweet-resilience`), honoring bounded `Retry-After` on
  `429`/`503`, ending in `delivered | quarantined | expired`. Outbound requests via
  `sweet-http-client` SHALL require `HTTPS` in `EnvMode.Prod` and enforce
  `EgressPolicy.PublicOnly` (`SW323` `EgressPolicyDenied` — canonicalising IPv4-mapped
  `::ffff:0:0/96`, NAT64, 6to4, and Teredo IPv6 addresses, validating the exact binary
  peer `sockaddr` immediately before every `connect()`/QUIC dial, and pinning that
  socket tuple so TTL-0 DNS-rebinding TOCTOU and private/loopback/CGNAT/IMDS
  `169.254.169.254` / `fd00:ec2::254` targets fail pre-`connect()` unless matched by an
  explicit frozen `AllowInternal(cidr_allowlist)`). Outbound webhook delivery SHALL
  disallow HTTP redirects (`follow_redirects = False`, `max_redirects = 0`; any `3xx`
  is recorded as a non-2xx delivery failure without chasing `Location`, and signing,
  `Authorization`, or secret headers SHALL NEVER be forwarded across origins; `SW320`).
  Delivery SHALL enforce `max_outbound_payload_bytes`, header caps, and a bounded
  `max_response_capture_bytes` (e.g. `<= 4 KiB` with decompression disabled or
  `SW318`/`SW319`-bounded and immediate `BodyLease` discard, `INV-M1..M8`) so a hostile
  receiver cannot OOM workers via response bodies. (07 WH-02/WH-07.)
- **WH-08 (PROPOSED — outbound raw-byte signing & dual-secret rotation).** Every
  outbound payload SHALL be signed over its exact raw wire bytes with a bound timestamp
  and `kid` header using `SecretBytes` (`AUTH-07`), storing the exact wire bytes or
  reproducible payload record for support verification. Signing secrets SHALL support
  rotation with a bounded overlap window (signing with current active `kid` while
  verifiers accept active + retiring keys within `retires_at_utc`). Secrets SHALL NOT
  appear in logs, errors, `WideEvent`s, or `SWPD` crash dumps (`SW205`); `WideEvent`s
  record `kid` + verification/delivery outcome only. (07 WH-03/WH-04.)
- **WH-09 (PROPOSED — entitlements via `sweet-state`, if in scope).** If owner scope
  admits entitlements (`05` OPEN-D4; inert until then), entitlement lifecycles
  (`pending_payment | active | past_due | grace_period | suspended | revoked |
  expired | pending_reconciliation`) SHALL execute as a pure, freeze-verified
  `sweet-state` `MachineSpec` (`ST-01`, `ST-04`, `ST-05`) persisted via version- and
  `lease_epoch`-fenced `@durable` snapshots (`ST-08` `@state_id(0..63)`,
  `outbox_effects`, `ST-11` `@secret` hygiene) fed through `WH-03..WH-06`: transition
  guards SHALL enforce monotonic `(provider_version, occurred_at)` and absorptive
  revocation/chargeback precedence so a delayed `renew` or `grant` NEVER undoes a
  newer `revoke`, and ambiguous payment timeouts transition into
  `pending_reconciliation` rather than guessing paid or unpaid.
- **WH-10 (PROPOSED — bounded, redacted observability).** Delivery and inbox attempts
  SHALL record status class, stage latency, bounded truncated response digest (`WH-07`),
  `attempt_id` + attempt count vs stable `operation_id` (`05` PROPOSED `T12`), `kid`,
  and terminal reason on `WideEventSlot` (`INV-W1`, `INV-W2`) and bounded `CoreMetrics`
  (`CardinalityGuard`) — with zero secrets or sensitive payload bodies (`SW205`).

## Acceptance tests (PROPOSED)

1. **Post-commit / pre-ack & worker crash matrix:** Kill process (a) after `WH-03` DB
   commit before HTTP `2xx` write, (b) during `WH-04` worker lease before effect commit,
   and (c) between outbound domain commit and worker HTTP send: redelivery/recovery
   yields `2xx` re-ack, exactly one inbox row, and **exactly one** business effect.
2. **Concurrent duplicate delivery:** Parallel identical `(provider, tenant_scope,
   event_id)` deliveries during active processing produce one visible effect and `2xx`.
3. **Crypto, bounds & rotation:** Reject expired past timestamps, future-skewed
   timestamps (`> now + future_skew_s`), unsigned-timestamp tampering, invalid MACs
   (`ct_eq` constant-time check), `> max_signature_candidates` headers, and
   `> max_webhook_body_bytes` (`413` pre-DB); accept valid active and non-expired
   retiring secrets during overlap (`WH-02`/`WH-08`).
4. **SSRF, DNS-rebinding & redirect refusal:** Outbound endpoint resolving publicly at
   registration then rebinding to `127.0.0.1`, `169.254.169.254`, `::ffff:169.254.169.254`,
   `64:ff9b::a9fe:a9fe`, or `fd00:ec2::254` at dial time fails pre-`connect()` with
   `SW323`; `301`/`302`/`307`/`308` responses are never followed and leak zero
   signature/`Authorization` headers; `10 MiB` / gzip-bomb receiver responses abort
   within `max_response_capture_bytes` (`SW318`/`SW319`) with bounded RSS (`INV-M8`).
5. **Out-of-order & entitlement statechart (`sweet-state`):** Deliver `v3` (`revoke`)
   before `v2` (`renew`): `v2` recorded `ignored_stale`, entitlement remains `revoked`.
6. **Payload tampering on duplicate ID:** Same `(provider, tenant_scope, event_id)`
   with mutated body bytes preserves original inbox row, emits `WARNING+` security
   `WideEvent`, rejects (`409`/`422`), and never applies the second payload.
7. **Replay/tooling safety:** Offline/AX replay disables live outbound webhook dispatch
   unless an explicit local test sink is configured (07 WH-08).

## Boundaries / non-goals

Not a message broker; not a scheduler replacement; does not own business event
schemas (see `sweet-events`); does not reimplement HTTP transport or retry policy
(`sweet-http-client`, `sweet-resilience`).
