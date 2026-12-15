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

Owning ID space: `WH-*` once promoted (reconcile against `sweet-guard` GRD-* and
`sweet-tasks` Req 3 before freezing). Depends on: `sweet-validator` (raw body),
`sweet-guard` (idempotency scope), `sweet-tasks` (leases/DLQ), `sweet-events` (outbox
publication), `sweet-http-client` (outbound transport), `sweet-observability`
(WideEvent fields).

## Glossary

- **Provider event**: one externally delivered notification (payment, entitlement,
  fulfilment) identified by a producer-scoped event ID.
- **Inbox record**: the single durable row created on verified acceptance.
- **Ack**: the HTTP 200 response. Ack means *durable acceptance*, never *effect applied*.

## Requirements (PROPOSED)

- **WH-01 (stable identity).** Every provider event SHALL carry a producer-scoped
  stable event ID, event type, schema version, occurrence timestamp, and signature
  timestamp. Retries and redeliveries SHALL reuse the identical event ID; minting a
  new ID per attempt is a defect. (Attempt-vs-operation split per 05 F-OBS-01.)
- **WH-02 (raw-byte verification order).** Inbound verification SHALL run over the raw
  request bytes **before** any parsing or canonicalisation: signature check and
  tolerance-window check on raw body, then parse. Reordered or re-serialised bytes
  SHALL NOT be signature-checked. (06 F-03; OKF `webhook-delivery.md:36`.)
- **WH-03 (atomic inbox accept).** Verification success and inbox-record creation
  SHALL be one durable transaction. The two-write trap (SETNX-then-enqueue crash
  window) SHALL NOT exist: either the record exists and the ack is sent, or neither.
- **WH-04 (ack semantics).** Ack (200) SHALL be sent only after WH-03 commits.
  Effects SHALL be applied asynchronously by a lease-claimed worker; the handler
  SHALL NOT apply business effects inline before ack.
- **WH-05 (idempotent effect).** Effect application SHALL be idempotent under
  duplicate delivery: the effect and its dedupe record (producer namespace +
  event ID + tenant scope + consumer identity) commit in one transaction — event
  IDs are producer-scoped (WH-01), so two producers sending ID `42` must never
  collide. Same complete identity with a *different* payload SHALL be recorded
  as an anomaly, never silently applied.
- **WH-06 (out-of-order and version guard).** Provider events carrying monotonic
  version/sequence SHALL apply in version order per aggregate; stale versions SHALL
  be acknowledged-and-ignored (recorded), never applied. Signed timestamp and
  business-effective timestamp are distinct fields; ordering uses the business one.
- **WH-07 (outbound delivery).** Outbound webhooks SHALL use at-least-once delivery
  with bounded exponential backoff + jitter and a terminal disposition
  (delivered | quarantined | expired). Redirects SHALL NOT be followed by default;
  destination allowlist/SSRF policy applies to configured endpoints. (07 WH-02/WH-07.)
- **WH-08 (signing + rotation).** Every outbound payload SHALL be signed with a
  timestamp and replay window; signing secrets SHALL support rotation with an
  overlap window and a key identifier in delivery headers. Secrets SHALL NOT be
  logged; WideEvents record key id + outcome only. (07 WH-03/WH-04.)
- **WH-09 (entitlements, if in scope).** Entitlement lifecycle events (grant,
  renew, revoke) SHALL follow the same inbox machinery with monotonic versioned
  transitions: an old renewal SHALL NOT undo a later revocation. Whether Sweet
  ships entitlements at all is owner decision (05 OPEN-D4); WH-09 is inert until then.
- **WH-10 (observability).** Delivery/processing attempts SHALL record status class,
  latency, response digest, attempt count vs `operation_id` (05 T12), and terminal
  reason — without secrets or full sensitive payloads.

## Acceptance tests (PROPOSED)

1. Kill process between signature verification and ack: redelivery produces exactly
   one inbox record and one effect (WH-03/WH-05 fault injection).
2. Duplicate delivery concurrent with effect application: one visible effect.
3. Expired timestamp, invalid signature, rotated-secret overlap window: reject/accept
   per WH-02/WH-08; no effect recorded for rejects.
4. Out-of-order versions (v3 before v2): v2 recorded-ignored, v3 applied once.
5. Same event ID, mutated payload: anomaly recorded, second payload not applied.
6. Replay/tooling path: live dispatch disabled unless an explicit test sink is set
   (07 WH-08).

## Boundaries / non-goals

Not a message broker; not a scheduler replacement; does not own business event
schemas (see `sweet-events`); does not reimplement HTTP transport or retry policy
(`sweet-http-client`, `sweet-resilience`).
