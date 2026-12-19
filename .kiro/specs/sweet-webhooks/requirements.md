# sweet-webhooks requirements

> **Finalized · 2026-12-19 · Decision 8 — package boundary**
>
> Sweet Webhooks is a standalone package. It owns provider signature profiles,
> durable inbound acceptance and outbound delivery. A successful acknowledgement
> confirms recoverable inbox acceptance. It carries no promise of business completion.
>
> For WH-03–06, the [crash matrix](tasks.md#required-acceptance-scenarios)
> still needs to show that losing the reply after commit permits a fresh
> acknowledgement without repeating the business effect.

Draft for Mojo 1.3.0. [N1](../sweet-api-framework/native-migration.md) applies.
All implementation work waits for [S1](../sweet-api-framework/mojo-stability.md)
admission of the entire dependency closure, including generated operations.
Unavailable crypto, transport or durable-store capabilities fail closed.

Owning ID space: `WH-*`. Depends on: `sweet-validator`
(raw body + bounded `SchemaNode` decode), `sweet-auth` (`ct_eq`, `SecretBytes`),
`sweet-guard` (idempotency scope), `sweet-memory` (`INV-M1..M8`, `256 B` `PendingSlot`),
`sweet-tasks` (generation-fenced leases/DLQ), `sweet-events` (outbox/inbox),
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

## Requirements

- **WH-01 (stable identity & tenant binding).** Every provider event SHALL
  carry a producer-scoped stable `event_id` (`operation_id`), `event_type`,
  `schema_version`, `occurred_at` (business occurrence timestamp), `sig_timestamp`
  (signature timestamp), and a verified `tenant_scope` bound from the endpoint/secret
  configuration (never trusted from unauthenticated payload claims). Retries and
  redeliveries SHALL reuse the identical `event_id` while minting a fresh per-delivery
  `attempt_id`; minting a new `event_id` per attempt is a defect.
- **WH-02 (bounded raw-byte HMAC verification, `ct_eq`, replay window &
  inbound secret rotation).** Inbound verification SHALL enforce strict pre-parse
  resource caps (`INV-M1..M8`): `max_webhook_header_bytes` (within `SW209`),
  `max_signature_candidates` (e.g. `<= 4` header tags × `<= 4` active/retiring keys,
  bounding worst-case MAC CPU work), and streaming `max_webhook_body_bytes` (rejecting
  oversize payloads with `413` before opening any DB transaction). Verification SHALL
  run over the exact raw wire body bytes **before** JSON parsing, schema validation,
  or canonicalisation, following the
  provider's exact signing-input construction binding `sig_timestamp` (plus provider
  message ID where defined) and raw body bytes — never an unsigned timestamp header
  or re-serialised JSON. Candidate digests SHALL be compared exclusively via
  compiler-fenced constant-time `ct_eq` (`SW205`) against the expected MACs computed with `SecretBytes` keys (`AUTH-07`,
  supporting `1` active + `<= 3` retiring secrets with explicit `retires_at_utc`
  overlap during rotation without leaking which key slot failed). Replay protection
  SHALL enforce both maximum past age (`now_utc - sig_timestamp <= past_tolerance_s`)
  and future clock-skew ceiling (`sig_timestamp - now_utc <= future_skew_s`); inbox
  retention (`WH-03`) SHALL exceed `past_tolerance_s` plus the provider's retry horizon.
- **WH-03 (single-write durable inbox & post-commit ack-loss recovery).**
  After signature, freshness, tenant and schema checks, acceptance SHALL persist **one** durable inbox row (`UNIQUE (provider,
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
- **WH-04 (ack boundary & lease-fenced worker separation).** HTTP `2xx` ack
  SHALL be sent only after `WH-03` commits (if the DB/inbox store is unavailable, fail
  before `2xx` so the provider retries). Business effects run only in workers after durable acceptance, independently
  of when the peer receives the ack. Claim due `accepted` rows or expired
  `processing` rows (`lease_until <= clock_timestamp()`) only, never terminal
  inbox rows via `FOR UPDATE SKIP LOCKED` + monotonic `lease_gen` (`sweet-tasks`
  Req 6.3, rejecting stale completions per `SW501`).
- **WH-05 (atomic effect + dedupe vs external idempotency).** For same-DB
  domain mutations (`mojo-orm`), the business write, any emitted outbox rows
  (`sweet-events` `OBX-01`), the consumer dedupe record `(provider, event_id,
  tenant_scope, consumer_id)`, and the inbox transition `status = 'completed'`
  (`WHERE id = $1 AND lease_gen = $2 AND status = 'processing' AND lease_until > clock_timestamp()`) SHALL commit in **one SQL transaction** —
  preventing cross-producer ID `42` collisions, cross-tenant collisions, and
  worker-crash double execution. Where the handler must call an external
  non-transactional API, it SHALL persist/derive a deterministic downstream
  `idempotency_key` from `(provider, tenant_scope, event_id, consumer_id, effect_id)` *before*
  releasing `DbTxHandle` (`SW404`), and reconcile ambiguous timeouts via that stable
  key rather than minting per-attempt keys.
- **WH-06 (out-of-order & monotonic version guard).** Provider events
  carrying a monotonic version/sequence SHALL apply per `(tenant_scope, aggregate_id)`
  under a conditional version guard (`WHERE version < $incoming_version`); stale
  versions SHALL be recorded (`ignored_stale`) and acknowledged, never rolling state
  backward. `sig_timestamp` (transport replay guard) and `occurred_at` (domain time)
  remain distinct. A timestamp cannot establish causal order. Version skipping
  is safe only for superseding snapshots. For deltas hold gaps for bounded
  reconciliation. Without trustworthy sequencing reconcile with the provider.
- **WH-07 (outbound transactional intent, `EgressPolicy.PublicOnly` SSRF
  confinement, zero redirects & bounded response drain).** Outbound webhook intents
  SHALL commit in the **same SQL transaction** as the originating state change
  (eliminating the outbound state-vs-dispatch two-write trap) and dispatch
  asynchronously outside any DB transaction (`SW404`) with bounded exponential
  backoff and full jitter within RES-05 and RES-14. Never shorten `Retry-After` on
  `429`/`503`. If the required wait exceeds the deadline, expire. End in `delivered | quarantined | expired`. Outbound requests via
  `sweet-http-client` SHALL require `HTTPS` in `EnvMode.Prod` and enforce
  `EgressPolicy.PublicOnly` (`SW323` `EgressPolicyDenied` — canonicalising IPv4-mapped
  `::ffff:0:0/96`, NAT64, 6to4, and Teredo IPv6 addresses, validating the exact binary
  peer `sockaddr` immediately before every `connect()`/QUIC dial, and pinning that
  socket tuple so TTL-0 DNS-rebinding TOCTOU and private/loopback/CGNAT/IMDS
  `169.254.169.254` / `fd00:ec2::254` targets fail pre-`connect()`. The generic client’s `AllowInternal` override is unavailable for public webhook delivery). Outbound webhook delivery SHALL
  disallow HTTP redirects (`follow_redirects = False`, `max_redirects = 0`; any `3xx`
  is recorded as a non-2xx delivery failure without chasing `Location`, and signing,
  `Authorization`, or secret headers SHALL NEVER be forwarded across origins; `SW320`).
  Delivery SHALL enforce `max_outbound_payload_bytes`, header caps, and a bounded
  `max_response_capture_bytes` (e.g. `<= 4 KiB` with decompression disabled or
  `SW318`/`SW319`-bounded and immediate `BodyLease` discard, `INV-M1..M8`) so a hostile
  receiver cannot OOM workers via response bodies.
- **WH-08 (outbound raw-byte signing & dual-secret rotation).** Every
  outbound payload SHALL be signed over its exact raw wire bytes with a bound timestamp
  and `kid` header using `SecretBytes` (`AUTH-07`), storing the exact wire bytes or
  reproducible payload record for support verification. Signing secrets SHALL support
  rotation with a bounded overlap window (signing with current active `kid` while
  verifiers accept active + retiring keys within `retires_at_utc`). Secrets SHALL NOT
  appear in logs, errors, `WideEvent`s, or `SWPD` crash dumps (`SW205`); `WideEvent`s
  record `kid` + verification/delivery outcome only.
- **WH-09 · Finalized scope · 2026-12-19 · Decision 10.** Applications own
  billing and entitlement policy. Sweet provides versioned durable state, event
  recovery and reconciliation primitives.
  [Scenario 5](tasks.md#required-acceptance-scenarios) still needs to show
  that an older renewal cannot undo a newer revocation in the application.
  In this draft application example, entitlement lifecycles
  (`pending_payment | active | past_due | grace_period | suspended | revoked |
  expired | pending_reconciliation`) SHALL execute as a pure, freeze-verified
  `sweet-state` `MachineSpec` (`ST-01`, `ST-04`, `ST-05`) persisted via version- and
  `lease_epoch`-fenced `@durable` snapshots (`ST-08` `@state_id(0..63)`,
  `outbox_effects`, `ST-11` `@secret` hygiene) fed through `WH-03..WH-06`: transition
  guards SHALL use authoritative provider version with `occurred_at` as audit metadata only, and enforce
  revocation/chargeback precedence so a delayed `renew` or `grant` NEVER undoes a
  newer `revoke`, and ambiguous payment timeouts transition into
  `pending_reconciliation` rather than guessing paid or unpaid.
- **WH-10 (bounded, redacted observability).** Delivery and inbox attempts
  SHALL record status class, stage latency, bounded truncated response digest (`WH-07`),
  `attempt_id`, attempt count, stable `operation_id`, safe key reference and terminal
  reason on restricted `WideEventSlot` records. Only bounded status, stage and
  reason classes feed `CoreMetrics`. Never expose secrets, raw payloads, digests
  or per-delivery IDs as labels.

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

Not a message broker; not a scheduler replacement; does not own business event
schemas (see `sweet-events`); does not reimplement HTTP transport or retry policy
(`sweet-http-client`, `sweet-resilience`).

## Architectural review

| Question | Acceptance and processing (WH-01–WH-06) |
|---|---|
| Identity | Provider, verified tenant scope and event ID survive ack loss. Each delivery gets a new attempt ID. Consumer and effect IDs further scope external keys. |
| Authority | Check raw signature, key window, freshness and endpoint mapping on every delivery. Reauthorize before effects and require the current unexpired processing generation at completion. |
| Ownership | One committed inbox row owns payload and queue state before ack. The worker commits SQL effects, dedupe and completion together. |
| Lifetime | Key retirement ends verification eligibility. Keep inbox evidence longer than past tolerance plus provider retry horizon and through active processing or reconciliation. A lost lease bars completion even while a call drains. |
| Evidence (hypothetical) | Lose the ack after commit and redeliver with a fresh valid signature and changed payload. A second job or overwritten digest would violate WH-03. |

| Question | Outbound delivery (WH-07, WH-08, WH-10) |
|---|---|
| Identity | The committed intent preserves operation ID and reproducible payload across separately identified attempts. |
| Authority | Reauthorize each send, select a currently permitted signing key and check the exact peer immediately before each dial. Never follow redirects. |
| Ownership | Domain commit hands the intent to the dispatcher. The client owns in-flight buffers and bounded response draining. Diagnostics receive safe references. |
| Lifetime | Expire if Retry-After exceeds the deadline. Release attempt buffers after drain or completed close and wipe signing material after final use. Preserve unresolved delivery evidence until reconciliation and applicable retention end. |
| Evidence (hypothetical) | After a 503, resolve the same hostname to loopback. Opening the second connection would demonstrate reuse of a stale egress decision. |
