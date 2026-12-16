---
type: research
title: "OKF v0.2 gap map and new Sweet spec candidates"
description: "Whole-bundle OKF gap analysis, ranked new spec candidates, amendment targets, and evidence quarantine for Sweet."
tags:
  - okf-swarm
  - gap-map
  - spec-candidates
  - sweet
  - deepseek
generated: "2026-12-16"
agent: "07-gap-map-new-specs-deepseek"
status: draft
---

# OKF v0.2 gap map and new Sweet spec candidates

## Scope and sources inspected

Citation roots used below:

- **OKF**: `/home/harmeet/Desktop/OKF/knowledge`
- **Sweet**: `/home/harmeet/Desktop/Projects/sweet`
- **Swarm**: `docs/research/okf-swarm`

Sources inspected:

- **Swarm**: sibling agent reports `01`–`09` in this directory (the session brief is archived in git history).
- **Sweet corpus/config**: `.kiro/specs/README.md`, `TODO.md`.
- **Sweet requirements**: `.kiro/specs/sweet-api-framework/requirements.md`, `.kiro/specs/sweet-server/requirements.md`, `.kiro/specs/sweet-lifecycle/requirements.md`, `.kiro/specs/sweet-guard/requirements.md`, `.kiro/specs/sweet-auth/requirements.md`, `.kiro/specs/sweet-tasks/requirements.md`, `.kiro/specs/sweet-resilience/requirements.md`, `.kiro/specs/sweet-scheduler/requirements.md`, `.kiro/specs/sweet-http-client/requirements.md`, `.kiro/specs/sweet-websocket/requirements.md`, `.kiro/specs/sweet-sse/requirements.md`, `.kiro/specs/sweet-validator/requirements.md`, `.kiro/specs/sweet-verification/requirements.md`, `.kiro/specs/sweet-agent-experience/requirements.md`, `.kiro/specs/sweet-agent-tooling/requirements.md`, `.kiro/specs/sweet-observability/requirements.md`, `.kiro/specs/mojo-orm/requirements.md`.
- **OKF indexes/maps**: `enhanced/index.md`, `concepts/index.md`, `playbooks/index.md`, `systems/standalone-map.md`, `systems/navigation.md`, `systems/research-and-corrections.md`.
- **OKF enhanced**: `enhanced/webhook-delivery.md`, `enhanced/deployment-skew.md`, `enhanced/database-failover-stampede.md`, `enhanced/http2-probe-recovery-11.md`, `enhanced/wire-format-boundaries-11.md`, `enhanced/notification-systems-architecture.md`, `enhanced/claim-check-pattern-large-payloads.md`, `enhanced/flag-experiment-11.md`, `enhanced/kafka-rabbitmq-system-design-tradeoffs.md`, `enhanced/event-modeling-anti-patterns.md`, `enhanced/agent-tool-trust.md`, `enhanced/agent-harness-tool-contracts.md`, `enhanced/asset-compression-pipeline.md`, `enhanced/pipeline-lifecycle.md`, `enhanced/test-contracts.md`, `enhanced/requirements-as-observable-contracts.md`.
- **OKF concepts/playbooks**: `concepts/multi-tenant-architecture-complexity.md`, `concepts/webhook-delivery-anatomy-and-verification.md`, `concepts/webhooks-at-scale.md`, `concepts/domain-vs-integration-events.md`, `concepts/zero-downtime-migrations-expand-contract.md`, `playbooks/hardening-multi-tenant-isolation.md`, `playbooks/rollout-compatible-version.md`, `playbooks/receive-webhook.md`, `playbooks/implementing-event-driven-messaging-outbox.md`, `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`, `playbooks/transactional-outbox-pg-relay.md`.

Verified coverage method: keyword/spec search across `.kiro/specs/**/requirements.md` for webhook, outbox, inbox, integration event, tenant, rollout/compat/version, notify, failover/readiness, migration. Results showed no dedicated owner spec for webhook delivery, durable event outbox/inbox, cross-cutting tenancy, notification delivery, or deployment/wire compatibility; only the partial owners cited below.

## Executive verdict

Disposition counts across the 21 findings in this report:

| Disposition | Count |
|---|---:|
| ADOPT | 3 |
| AMEND | 7 |
| NEW-SPEC | 5 |
| REJECT | 3 |
| OPEN | 3 |

Highest-leverage findings:

1. **Sweet has no owner for externally delivered durable effects.** Webhook delivery and transactional outbox/inbox semantics span `sweet-tasks` (jobs/leases/DLQ), `sweet-guard` (idempotency), `sweet-resilience` (retry), and `sweet-http-client` (outbound HTTP), but none owns event identity, at-least-once delivery, replay safety, signature verification, or the commit-to-publish boundary. (`enhanced/webhook-delivery.md`, `concepts/webhook-delivery-anatomy-and-verification.md`, `concepts/webhooks-at-scale.md`, `playbooks/transactional-outbox-pg-relay.md`, `playbooks/receive-webhook.md`; verified absence in `.kiro/specs/`.)
2. **Deployment compatibility is assumed, not specified as a behavioral contract.** `sweet-api-framework` Req 23 covers deployment support and `sweet-lifecycle` Req 8 owns probe endpoints, but no spec defines rollout skew windows, wire-format compatibility boundaries, or when a node is safe to drain. (`enhanced/deployment-skew.md`, `enhanced/wire-format-boundaries-11.md`, `playbooks/rollout-compatible-version.md`, `enhanced/http2-probe-recovery-11.md`; Sweet `.kiro/specs/sweet-lifecycle/requirements.md` Req 8, `.kiro/specs/sweet-api-framework/requirements.md` Req 22-23.)
3. **Tenant isolation exists inside individual layers but not as a cross-cutting request invariant.** `sweet-auth` AUTH-06 isolates issuers, `mojo-orm` Req 8 requires DB-enforced RLS, and `sweet-guard` hashes tenant+principal into idempotency scope, yet no owner defines tenant-context propagation, cache/queue partition keys, failure when context is absent, or log/span redaction rules. (`concepts/multi-tenant-architecture-complexity.md`, `playbooks/hardening-multi-tenant-isolation.md`; `.kiro/specs/sweet-auth/requirements.md` AUTH-06, `.kiro/specs/mojo-orm/requirements.md` Req 8, `.kiro/specs/sweet-guard/requirements.md` idempotency.)

## Findings table

| ID | Verdict | OKF source(s) | Sweet target spec(s) | Current coverage | Gap/contradiction | Proposed change | Evidence strength | Priority |
|---|---|---|---|---|---|---|---|---|
| F-01 | NEW-SPEC | `concepts/webhook-delivery-anatomy-and-verification.md`; `concepts/webhooks-at-scale.md`; `playbooks/receive-webhook.md`; `enhanced/webhook-delivery.md` | New `sweet-webhook` (`sweet-webhooks` in synthesis, PROPOSED) | None dedicated; `sweet-http-client` has SPSC/inbox primitives only | No event ID, retry schedule, signing/verification, replay defense, secret rotation, receiver contract | New spec candidate 1 | verified fact + inference | P0 |
| F-02 | NEW-SPEC | `playbooks/transactional-outbox-pg-relay.md`; `playbooks/implementing-event-driven-messaging-outbox.md`; `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`; `concepts/domain-vs-integration-events.md`; `enhanced/event-modeling-anti-patterns.md` | New `sweet-events` (PROPOSED) | `TODO.md` queues `sweet-stream`; no spec. `sweet-tasks` jobs ≠ domain events | No transactional outbox, inbox dedupe, relay ownership, or integration-event envelope | New spec candidate 2 | verified fact + inference | P0 |
| F-03 | NEW-SPEC | `concepts/multi-tenant-architecture-complexity.md`; `playbooks/hardening-multi-tenant-isolation.md` | New `sweet-tenancy` (PROPOSED); amend auth/orm/guard | Partial in `sweet-auth` AUTH-06, `mojo-orm` Req 8, `sweet-guard` idempotency scope | No tenant context carrier, fail-closed propagation rule, cache/queue namespace, leak audit | New spec candidate 3 | verified fact + inference | P0 |
| F-04 | NEW-SPEC | `enhanced/notification-systems-architecture.md`; `enhanced/claim-check-pattern-large-payloads.md` | New `sweet-notify` (PROPOSED) | Partial primitives in `sweet-tasks`, `sweet-scheduler`, `sweet-resilience`, `sweet-guard` | No channel adapters, preference/fanout model, delivery receipts, digest/rate policy | New spec candidate 5 | inference | P1 |
| F-05 | NEW-SPEC | `enhanced/deployment-skew.md`; `enhanced/wire-format-boundaries-11.md`; `playbooks/rollout-compatible-version.md` | New `sweet-compat` (PROPOSED); amend `sweet-api-framework` Req 23 | Req 23 deployment support; `sweet-lifecycle` Req 8 probes | No compatibility policy for rolling deploy skew, schema evolution, or protocol version boundaries | New spec candidate 4 | verified fact + inference | P0 |
| F-06 | AMEND | `enhanced/http2-probe-recovery-11.md`; `enhanced/database-failover-stampede.md` | `sweet-lifecycle` Req 8; `sweet-server` Req 5; `sweet-guard` GRD-08 | `/readyz` flips true at boot step 7, false at shutdown Phase 1; zero-I/O probes in guard | No explicit mapping from dependency/failover state to readiness and admission | AMEND Req 8 + Req 5: fail-closed readiness mapping | verified fact + proposal | P0 |
| F-07 | AMEND | `enhanced/deployment-skew.md`; `enhanced/http2-probe-recovery-11.md` | `sweet-lifecycle` Req 8; `sweet-websocket`; `sweet-http2`; `sweet-http3` | Shutdown budget < terminationGracePeriodSeconds; WS rolling upgrade CLOSE(1001) | Drain ordering across HTTP/2/3 streams and in-flight admission not stated as one invariant | AMEND: drain-before-exit invariant and connection-age close | verified fact + proposal | P0 |
| F-08 | AMEND | `concepts/zero-downtime-migrations-expand-contract.md` | `mojo-orm` Req 3 migrations; `sweet-api-framework` Req 23 | Migration engine, reversible DOWN, warns irreversible | No expand/contract phase rule tying app deploy order to schema compatibility window | AMEND Req 3: expand/contract + N-1 compatibility gate | verified fact + proposal | P1 |
| F-09 | AMEND | `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`; `concepts/webhook-delivery-anatomy-and-verification.md` | `sweet-guard` idempotency; new `sweet-events`/`sweet-webhooks` | Idempotency scoped by principal/tenant hash | No shared idempotency key contract across producer, relay, and consumer | AMEND: cross-spec idempotency key derivation + TTL rules | inference | P1 |
| F-10 | AMEND | `enhanced/agent-tool-trust.md`; `enhanced/agent-harness-tool-contracts.md` | `sweet-agent-experience` AX-01..10; `sweet-agent-tooling`; `sweet-guard` | AX replay must not dispatch webhooks; guard perimeter exists | No explicit tool-effect classification / trust boundary for side-effecting tools | AMEND: read-only vs side-effecting tool contract | inference | P1 |
| F-11 | AMEND | `enhanced/test-contracts.md`; `enhanced/requirements-as-observable-contracts.md` | `sweet-verification`; `.kiro/specs/README.md` | Verification gates exist | No property/state-model obligation for durable effects, no explicit preservation test rule | AMEND: test-contract obligations for new candidates | verified fact + proposal | P1 |
| F-12 | AMEND | `enhanced/requirements-as-observable-contracts.md` | `sweet-api-framework` Req 20; Req 22 AX criteria | Structured error/recovery requirements exist | No explicit compatibility/contract-diff gate for error and event schemas | AMEND Req 20/22: behavioral compatibility check | inference | P1 |
| F-13 | ADOPT | `enhanced/http2-probe-recovery-11.md`; `enhanced/database-failover-stampede.md`; `sweet-resilience/requirements.md` | `sweet-resilience` | Backoff, jitter, retry budget, circuit breaker, bulkhead, hedge | OKF reconnect-stampede insight should be adopted as reconnect jitter test | ADOPT: reconnect/failover jitter acceptance test | verified fact | P1 |
| F-14 | ADOPT | `enhanced/deployment-skew.md`; `enhanced/database-failover-stampede.md` | `sweet-server` Req 5 | Admission control and overload semantics exist | No explicit load-shedding behavior during dependency failover/readiness flap | ADOPT: admission coupling to readiness state | inference | P1 |
| F-15 | ADOPT | `concepts/multi-tenant-architecture-complexity.md`; `playbooks/hardening-multi-tenant-isolation.md` | `mojo-orm` Req 8 | RLS provenance guard, transaction-local `set_config`, non-owner role, pool `DISCARD ALL` | Confirms existing design; needs explicit negative tests for cross-tenant reads/writes | ADOPT: RLS negative test matrix | verified fact + proposal | P0 |
| F-16 | REJECT | `enhanced/asset-compression-pipeline.md` | None | Sweet is an API framework; no static asset pipeline | Domain-mismatched (game asset compression/DirectStorage GPU tradeoffs) | REJECT | verified fact | P3 |
| F-17 | REJECT | `enhanced/kafka-rabbitmq-system-design-tradeoffs.md` | None / `sweet-events` background only | No broker dependency; N1 pure Mojo runtime | Broker operations are deployment-specific and out of scope for a framework spec | REJECT (keep as background citation only) | verified fact | P3 |
| F-18 | REJECT | `enhanced/pipeline-lifecycle.md` §"Fastify Shapes And Lifecycle" (verbatim original) | None | Sweet uses compiled Mojo, no JS hidden classes | V8 hidden-class/JIT advice is runtime-specific and would be cargo-culted | REJECT | verified fact | P3 |
| F-19 | OPEN | `enhanced/claim-check-pattern-large-payloads.md` | `sweet-http-client`, `sweet-events` (candidate) | No payload-pointer/claim-check abstraction | Is claim-check a framework primitive or app pattern? | OPEN | inference | P2 |
| F-20 | OPEN | `enhanced/flag-experiment-11.md` | `sweet-api-framework`, `sweet-observability` | No feature-flag/experiment spec; logging only | Flag evaluation could be app-level; exposure/attribution needs decision | OPEN | inference | P2 |
| F-21 | OPEN | `concepts/webhooks-at-scale.md`; `playbooks/receive-webhook.md` | `sweet-webhooks` (candidate) vs `sweet-auth`/`sweet-guard` | Webhook signing/secret verification not owned | Decide whether signature verification is transport primitive or auth plugin | OPEN | inference | P2 |

## OKF topics with no Sweet owner spec

Verified by absence of dedicated sections in `.kiro/specs/**/requirements.md`; partial owners are named.

1. **Webhook delivery and reception** (`concepts/webhook-delivery-anatomy-and-verification.md`, `concepts/webhooks-at-scale.md`, `playbooks/receive-webhook.md`, `enhanced/webhook-delivery.md`): no owner for event identity, at-least-once retry schedule, signature generation/verification, replay protection, secret rotation, or delivery observability. `sweet-http-client` provides outbound request primitives; `sweet-agent-experience` merely states replay must not dispatch webhooks.
2. **Transactional outbox / inbox / integration events** (`playbooks/transactional-outbox-pg-relay.md`, `playbooks/implementing-event-driven-messaging-outbox.md`, `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`, `concepts/domain-vs-integration-events.md`, `enhanced/event-modeling-anti-patterns.md`): no owner for commit-to-publish atomicity, relay leasing, inbox dedupe, poison-message quarantine, or schema-versioned integration-event envelopes. `TODO.md` lists `sweet-stream` as a queued package; `sweet-tasks` owns background jobs/leases/DLQ, not domain event contracts.
3. **Cross-cutting tenant context** (`concepts/multi-tenant-architecture-complexity.md`, `playbooks/hardening-multi-tenant-isolation.md`): `sweet-auth` AUTH-06 isolates issuer/tenant identity, `mojo-orm` Req 8 enforces RLS, and `sweet-guard` scopes idempotency by tenant+principal, but no owner defines the carried tenant context, fail-closed behavior when missing, cache/queue namespacing, or leak-audit requirements.
4. **Deployment/skew compatibility policy** (`enhanced/deployment-skew.md`, `enhanced/wire-format-boundaries-11.md`, `playbooks/rollout-compatible-version.md`): `sweet-api-framework` Req 23 states deployment support; `sweet-lifecycle` Req 8 maps probes; `mojo-orm` Req 3 covers migrations. No spec defines the rolling-deploy skew window, N/N-1 wire compatibility, or app-vs-schema deploy ordering.
5. **Durable notification fanout** (`enhanced/notification-systems-architecture.md`): primitives exist across tasks/scheduler/resilience/guard, but no owner defines channels, preferences, receipts, digests, or suppression policy.

## Existing specs needing explicit coverage

- `.kiro/specs/sweet-lifecycle/requirements.md` Req 8: add dependency-failover/readiness mapping and drain-before-exit ordering for HTTP/2, HTTP/3, and WebSocket streams. (`enhanced/http2-probe-recovery-11.md`, `enhanced/deployment-skew.md`)
- `.kiro/specs/mojo-orm/requirements.md` Req 3: add expand/contract migration phase rules and N-1 application compatibility gate. (`concepts/zero-downtime-migrations-expand-contract.md`)
- `.kiro/specs/mojo-orm/requirements.md` Req 8: add explicit negative RLS test matrix; existing provenance guard is the right mechanism. (`playbooks/hardening-multi-tenant-isolation.md`)
- `.kiro/specs/sweet-guard/requirements.md` idempotency section: cross-reference shared idempotency-key derivation for outbox relay and webhook receiver. (`playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`)
- `.kiro/specs/sweet-agent-experience/requirements.md` AX criteria: classify side-effecting tools and prohibit replay dispatch for them. (`enhanced/agent-tool-trust.md`, `enhanced/agent-harness-tool-contracts.md`)
- `.kiro/specs/sweet-api-framework/requirements.md` Req 20/22/23: add behavioral compatibility and error-envelope versioning rules. (`enhanced/requirements-as-observable-contracts.md`, `enhanced/wire-format-boundaries-11.md`)
- `.kiro/specs/sweet-server/requirements.md` Req 5: couple admission shedding to readiness/failover state. (`enhanced/database-failover-stampede.md`)
- `.kiro/specs/sweet-verification/requirements.md`: require contract/property tests at durable boundaries, not mock-only coverage. (`enhanced/test-contracts.md`, `enhanced/requirements-as-observable-contracts.md`)

## Ranked top 5 new spec candidates (all package names and IDs PROPOSED)

### 1. `sweet-webhook` (reconciled to `sweet-webhooks` in `SYNTHESIS.md` / `drafts/sweet-webhooks.md`) — PROPOSED

**Problem.** Sweet can make outbound HTTP requests, but it has no owner spec for reliable webhook delivery or receiver verification. The OKF material specifies a distinct delivery contract: stable event IDs, signed payloads with timestamp/replay window, at-least-once retries with jittered backoff, receiver idempotency, and delivery observability (`concepts/webhook-delivery-anatomy-and-verification.md`, `concepts/webhooks-at-scale.md`, `playbooks/receive-webhook.md`, `enhanced/webhook-delivery.md`).

**Proposed requirements (PROPOSED IDs; reconciled to `WH-01…10` in `drafts/sweet-webhooks.md`):**

- `WH-01`: Every webhook event carries a stable producer-scoped event ID, event type, schema version, occurrence timestamp, and attempt metadata; retries reuse the same event ID.
- `WH-02`: Outbound delivery uses at-least-once semantics with bounded exponential backoff + jitter and a terminal disposition (delivered, quarantined, expired).
- `WH-03`: Every outbound payload is signed; receiver verification checks signature over exact raw bytes, timestamp tolerance, and replay window before parsing or side effects.
- `WH-04`: Signing secrets support rotation with an overlap window and key identifier in the delivery headers.
- `WH-05`: Receiver-side dedupe keys on `(producer namespace, event ID, tenant scope, consumer identity)` — producer-scoped event IDs (e.g. `42`) from distinct providers must never collide — and commits atomically with the side effect or durable inbox accept under concurrent duplicate delivery.
- `WH-06`: Delivery attempts record status class, latency, response digest, and terminal reason without logging secrets or full sensitive payloads.
- `WH-07`: Redirects are not followed by default; destination allowlist/SSRF policy applies to configured endpoints.
- `WH-08`: Replay/tooling paths must not dispatch live webhooks unless explicitly enabled by a test sink.

**Boundaries/non-goals.** Not a general message broker; not a scheduler replacement; not own business event schemas; not prescribe a specific external queue. Must integrate with `sweet-http-client`, `sweet-resilience`, `sweet-tasks`, `sweet-guard`, `sweet-logger`.

**Minimal design skeleton.** Sans-I/O `WebhookEvent` envelope + `DeliveryPlan` (attempt/backoff/sign headers) + `DeliveryRecord`; adapter trait for outbound HTTP; verification routine as pure function over headers/body/secret/time; replay window state supplied by caller.

**Verification obligations.** Duplicate delivery while receiver holds transaction; crash between attempt and ack; expired timestamp; rotated secret overlap; invalid signature; redirect destination; destination timeout; concurrent duplicate receiver requests. Use stateful/property tests per `enhanced/test-contracts.md` (duplicate operation creates one effect).

**Ownership/overlap.** Overlaps `sweet-http-client` (transport), `sweet-resilience` (retry policy), `sweet-tasks` (deferred attempts), `sweet-guard` (idempotency), `sweet-api-framework` (error envelopes). `sweet-webhook` should own the end-to-end delivery contract and signature format, not reimplement retry or HTTP.

### 2. `sweet-events` — PROPOSED

**Problem.** Durable domain side effects need an atomic commit-to-publish boundary and an idempotent consumer contract. OKF playbooks describe transactional outbox, relay leasing, inbox dedupe, and poison handling; Sweet's queued `sweet-stream` in `TODO.md` is not specified and `sweet-tasks` is job-oriented, not an integration-event contract (`playbooks/transactional-outbox-pg-relay.md`, `playbooks/implementing-event-driven-messaging-outbox.md`, `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`, `concepts/domain-vs-integration-events.md`, `enhanced/event-modeling-anti-patterns.md`).

**Proposed requirements (PROPOSED):**

- `EV-01`: Domain state change and its outbox record commit in the same durable transaction.
- `EV-02`: Integration events have a versioned envelope (event ID, type, schema version, tenant scope, correlation/causation, occurred-at, payload).
- `EV-03`: Relay claims due outbox rows with lease + fencing token validated at the publication boundary where the target supports fencing; where the target cannot check fencing tokens, a paused relay's in-flight request can still land after lease expiry, so at-least-once publish is explicit and `EV-04` consumer inbox dedupe is the correctness boundary.
- `EV-04`: Consumers maintain an inbox/dedupe record keyed by `(producer/source, event ID, tenant scope, consumer identity)`; side effects and dedupe commit atomically.
- `EV-05`: Poison events move to quarantine/DLQ with attempt history and redrive policy; ordering guarantees are declared per stream, not assumed.
- `EV-06`: Event schema evolution follows an explicit compatibility policy (additive-only within a major version; breaking changes require new type/version).
- `EV-07`: Outbox/relay observability exposes lag, oldest unpublished age, retry count, and quarantine depth.
- `EV-08`: Events are emitted for domain commitments; large payloads use a claim-check pointer only if that decision is accepted (see OPEN F-19).

**Boundaries/non-goals.** Not a broker implementation; no Kafka/RabbitMQ dependency by default; not replace `sweet-tasks` for ordinary background work; does not own transport-specific pub/sub.

**Minimal design skeleton.** `OutboxStore` trait (insert-in-tx, claim-with-lease, mark-delivered/quarantine), pure `EventEnvelope`/schema-version validator, `InboxStore` trait for atomic dedupe+effect, `Relay` policy object; pluggable adapters (`mojo-orm` Postgres is first expected adapter).

**Verification obligations.** Kill process after commit before publish; relay lease expiry with two relays; publish succeeds but ack lost; duplicate consumer delivery concurrent with effect; poison after N attempts; schema-version mismatch; crash during inbox write. Assert no lost committed event and no duplicate visible effect.

**Ownership/overlap.** Overlaps `mojo-orm` (transactions/adapters), `sweet-guard` (idempotency semantics), `sweet-tasks` (leasing/DLQ primitives could be reused), `sweet-webhook` (external delivery adapter). Decision needed whether `sweet-stream` in `TODO.md` is superseded by or folded into `sweet-events`.

### 3. `sweet-compat` — PROPOSED

**Problem.** Rolling deployments inevitably run mixed versions. OKF states compatibility is behavioral, not just schema-diff-level, and that skew windows/probe state must be explicit (`enhanced/deployment-skew.md`, `enhanced/wire-format-boundaries-11.md`, `playbooks/rollout-compatible-version.md`, `enhanced/requirements-as-observable-contracts.md`). Sweet has deployment support in `sweet-api-framework` Req 23 and probe mapping in `sweet-lifecycle` Req 8, but no compatibility contract.

**Proposed requirements (PROPOSED):**

- `CMP-01`: Every wire format (HTTP request/response, error envelope, event envelope, admin/probe response, persisted format) declares a version and compatibility window.
- `CMP-02`: Rolling deploy invariant: version N must interoperate with N-1 for one full deploy window unless a documented breaking-release procedure is used.
- `CMP-03`: Additive changes are allowed; removing/renaming fields, tightening enums, changing null semantics, or changing emission timing is classified breaking.
- `CMP-04`: Error envelopes expose stable machine-readable codes and retryability/conflict semantics independent of human prose.
- `CMP-05`: Drain/readiness contract: a node leaves readiness before refusing/redirecting new work and completes bounded in-flight work before exit; connection upgrade/drain behavior is defined per protocol.
- `CMP-06`: Compatibility is verified by contract tests with an older-client/older-server fixture and behavior-diff checks, not schema diff alone.
- `CMP-07`: Unknown-but-optional fields are ignored safely; unknown required versions reject explicitly with a stable error code.

**Boundaries/non-goals.** Not a release-management tool; not own migration DDL (owner `mojo-orm` Req 3); not promise infinite backward compatibility; not prescribe orchestrator.

**Minimal design skeleton.** `CompatibilityClass` enum + per-format policy table + `ContractFixture` test harness adapter; protocol-specific drain hooks referenced from `sweet-lifecycle` and HTTP/2/3/WebSocket specs.

**Verification obligations.** Old client fixture against new server; new client against old server; mixed node cluster during deploy; probe flap; in-flight stream interrupted by drain; schema diff that tightens enum; unknown version rejection. Gate on behavioral test evidence rather than generated code.

**Ownership/overlap.** Strong overlap with `sweet-api-framework` Req 20/22/23, `sweet-lifecycle` Req 8, `sweet-verification`, and `mojo-orm` Req 3. Could be a standalone spec owning policy/fixtures while requirements are inserted into those owners; avoid duplicating requirement IDs.

### 4. `sweet-tenancy` — PROPOSED

**Problem.** OKF's multi-tenant material emphasizes that isolation failures occur across caches, queues, logs, and background work — not only SQL filters — and that tenant context must be explicit and fail-closed (`concepts/multi-tenant-architecture-complexity.md`, `playbooks/hardening-multi-tenant-isolation.md`). Sweet has strong per-layer pieces (`sweet-auth` AUTH-06, `mojo-orm` Req 8, `sweet-guard`) but no cross-cutting contract.

**Proposed requirements (PROPOSED):**

- `TEN-01`: Every authenticated request/background job carries an immutable tenant identity obtained from verified credentials; missing/ambiguous tenant context fails closed before tenancy-scoped I/O.
- `TEN-02`: Tenant identity is propagated through request context, tasks, events/webhooks, cache keys, rate-limit buckets, and idempotency scopes.
- `TEN-03`: Data-layer isolation is defense-in-depth: RLS/database policy must enforce tenant scope even if application code omits a filter; pool/transaction reset requirements apply.
- `TEN-04`: Cross-tenant access attempts emit a security event and never return another tenant's data or existence oracle.
- `TEN-05`: Logs, traces, metrics labels, and error payloads redact or bound tenant-identifying/sensitive fields per policy.
- `TEN-06`: Background jobs, relays, and scheduled work re-establish tenant context explicitly and may not inherit stale context across tenant boundaries.
- `TEN-07`: Isolation tests include negative cross-tenant read/write attempts across HTTP, ORM/RLS, cache, queue/event, and job paths.

**Boundaries/non-goals.** Not an identity provider; not own OIDC/token verification (owner `sweet-auth`); not replace ORM RLS (owner `mojo-orm` Req 8); not define organization hierarchy/product authorization model.

**Minimal design skeleton.** `TenantContext` value type + propagation slot in request/job/event context + `TenantScope` key derivation helpers + fail-closed guard; test harness for cross-tenant negative matrix. Reuse `sweet-guard` principal-scope hashing rather than inventing a second scheme.

**Verification obligations.** Missing header/claims; forged or mismatched tenant; direct ORM query without filter; pooled connection reused across tenants; job resumed with prior tenant context; cache collision; log redaction; cross-tenant existence oracle. `mojo-orm` Req 8's transaction-local `set_config` + non-owner role + `DISCARD ALL` are already aligned and need explicit negative tests.

**Ownership/overlap.** Needs amendments to `sweet-auth`, `sweet-guard`, `mojo-orm`, `sweet-tasks`, `sweet-observability`; `sweet-tenancy` should own cross-cutting invariants and test matrix, not duplicate layer-specific requirements.

### 5. `sweet-notify` — PROPOSED

**Problem.** Notification systems combine fanout, channel adaptation, preferences, suppression, retries, and delivery receipts (`enhanced/notification-systems-architecture.md`). Sweet has reusable primitives but no user-notification contract. This is lower priority than durable effects because it can be built atop tasks/resilience/webhook APIs.

**Proposed requirements (PROPOSED):**

- `NTF-01`: Notification intent is separated from channel delivery; one event may fan out to multiple channels.
- `NTF-02`: Per-recipient/channel preferences and suppression rules are evaluated before delivery; policy decisions are observable.
- `NTF-03`: Delivery attempts use bounded retry with backoff/jitter and terminal statuses (delivered, failed, suppressed, expired).
- `NTF-04`: Channel adapters (e.g., webhook/email) have explicit capability and payload-size limits; secrets are not logged.
- `NTF-05`: Duplicate notification requests are deduped by notification key within a defined window.
- `NTF-06`: Rate limits/digests prevent notification storms; overflow behavior is defined.
- `NTF-07`: Delivery receipts/status transitions are auditable without storing unnecessary sensitive content.

**Boundaries/non-goals.** Not own `sweet-webhook` transport; not own scheduler/tasks; not prescribe email vendor; no marketing-campaign engine.

**Minimal design skeleton.** `NotificationIntent`, `ChannelPolicy`, `PreferenceResolver` (pure), `NotificationStore` for dedupe/status, adapter trait over webhook/task primitives.

**Verification obligations.** Preference suppression; duplicate intent; provider timeout; partial fanout failure; rate-limit/digest boundary; secret redaction; delivery receipt transition. Must reuse `sweet-guard` dedupe and `sweet-resilience` retry semantics rather than fork them.

**Ownership/overlap.** Overlaps `sweet-tasks`, `sweet-scheduler`, `sweet-resilience`, `sweet-guard`, `sweet-webhook`. If resources are constrained, keep only notification requirements that cannot be expressed as an application pattern.

## Detailed amendment proposals (all requirement text PROPOSED)

1. **Amend `.kiro/specs/sweet-lifecycle/requirements.md` §Requirement 8 (health/probe mapping).** Add: "When a required dependency is unavailable or the node is draining, `/readyz` shall report not-ready before the node refuses new work; probe endpoints themselves shall perform strictly zero per-request external I/O (reading only pre-baked state and asynchronously refreshed readiness bitmasks per `sweet-guard` GRD-08 and `sweet-lifecycle` Req 8.2/8.6)." Rationale: `enhanced/http2-probe-recovery-11.md`, `enhanced/database-failover-stampede.md`, existing `sweet-guard` GRD-08 and current boot-step/shutdown-phase semantics in `sweet-lifecycle` Req 8.
2. **Amend `.kiro/specs/sweet-lifecycle/requirements.md` §Requirement 8 (shutdown budget).** Add: "While shutting down, the lifecycle shall stop accepting new admissions, signal connections to drain per protocol (HTTP/1.1 close, HTTP/2 GOAWAY, HTTP/3 GOAWAY, WebSocket CLOSE 1001), complete or cancel bounded in-flight work, and exit within the configured budget; the budget sum shall remain below the orchestrator termination grace period." Rationale: `enhanced/deployment-skew.md`, existing WS CLOSE(1001) semantics, and current shutdown-budget requirement.
3. **Amend `.kiro/specs/mojo-orm/requirements.md` §Requirement 3 (migrations).** Add: "Schema changes that accompany rolling deployment shall follow expand/contract phases such that N and N-1 application versions can both operate during the skew window; destructive steps require an explicit compatibility gate after old-version drain." Rationale: `concepts/zero-downtime-migrations-expand-contract.md`.
4. **Amend `.kiro/specs/mojo-orm/requirements.md` §Requirement 8 (RLS).** Add negative test obligations for cross-tenant reads/writes, missing tenant setting, pooled-connection reset, and non-owner role enforcement; keep existing DB-enforced criteria 7-9. Rationale: `playbooks/hardening-multi-tenant-isolation.md`.
5. **Amend `.kiro/specs/sweet-guard/requirements.md` §Idempotency.** Add: "Producers, relays, and consumers shall derive idempotency keys from one documented scheme and include tenant scope; duplicate suppression shall be atomic with the protected effect where durable storage is available." Rationale: `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`, current `principal_scope_hash`; reconcile with `sweet-events`.
6. **Amend `.kiro/specs/sweet-agent-experience/requirements.md` §AX criteria.** Add: "Side-effecting tool actions shall be classified and must be idempotency-keyed or blocked during replay/record mode; replay must not dispatch webhooks or external writes." Rationale: `enhanced/agent-tool-trust.md`, existing AX replay constraint.
7. **Amend `.kiro/specs/sweet-api-framework/requirements.md` §Requirement 20 and §Requirement 22.** Add stable machine-readable error-code compatibility rules and behavioral contract tests (older client fixture); do not treat OpenAPI/schema diff as sufficient. Rationale: `enhanced/requirements-as-observable-contracts.md`, `enhanced/wire-format-boundaries-11.md`.
8. **Amend `.kiro/specs/sweet-server/requirements.md` §Requirement 5 (admission).** Add: "Admission shall reduce or reject load according to readiness/dependency state without creating reconnect/retry stampedes; retry advice shall carry jitter/backoff guidance." Rationale: `enhanced/database-failover-stampede.md`, `enhanced/http2-probe-recovery-11.md`.
9. **Amend `.kiro/specs/sweet-resilience/requirements.md` §retry/backoff.** Adopt an acceptance test: "On dependency failover, reconnect/retry attempts across N clients shall be jittered and bounded such that no synchronized retry wave occurs." Rationale: `enhanced/database-failover-stampede.md`.
10. **Amend `.kiro/specs/sweet-verification/requirements.md`.** Add: "High-risk durable-effect workflows require one pure contract suite, one adapter integration suite, one small end-to-end path, and property/stateful tests asserting interruption invariants; a passing mock-only suite is not evidence at a durable boundary." Rationale: `enhanced/test-contracts.md`, `enhanced/requirements-as-observable-contracts.md`.

## Rejection / quarantine list

- **Asset compression pipeline** (`enhanced/asset-compression-pipeline.md`): DirectStorage/GPU decompression/game asset chunking is irrelevant to Sweet's pure-Mojo API runtime; do not import as framework requirements.
- **Kafka/RabbitMQ operational tradeoffs** (`enhanced/kafka-rabbitmq-system-design-tradeoffs.md`): useful background for `sweet-events` adapter rationale, but Sweet must not require external broker dependencies (N1) or turn deployment choices into framework mandates.
- **JS/V8 Fastify hidden-class guidance** (`enhanced/pipeline-lifecycle.md` §"Fastify Shapes And Lifecycle" original text): runtime-specific to V8; do not cargo-cult into Mojo specs.
- **Redis circuit-breaker "default ALLOW" note** (`enhanced/pipeline-lifecycle.md` §"Circuit Breaker Fallback Policy" original text): tempting but unbounded fail-open can violate Sweet safety/permission semantics; if ever considered, it must be an explicit open decision, not copied as a default.
- **Historical/uncurated original blocks** (`<!-- okf:original:start -->` sections in enhanced pages): treat as historical/quarantined unless the curated top section independently supports the claim. In particular, unsourced performance numbers and LLM/agent claims in verbatim blocks are not Sweet evidence.
- **OpenAPI-generated code as enforcement** (`enhanced/requirements-as-observable-contracts.md` §"OpenAPI describes an interface; enforcement still needs code"): use for compatibility-test design, but do not adopt code generation as a requirement; Sweet validation/authorization must execute at runtime.

## Open decisions for the owner

1. **Spec granularity:** keep `sweet-webhook` and `sweet-events` separate, or merge external webhook delivery into a single `sweet-events` owner? Separation gives clear transport vs event-contract boundaries; merging reduces spec count but couples external delivery to internal outbox.
2. **`TODO.md` `sweet-stream`:** is `sweet-stream` superseded by/renamed to `sweet-events`, or does it remain a separate streaming transport package while `sweet-events` owns event contracts/outbox?
3. **Tenancy ownership style:** new `sweet-tenancy` cross-cutting spec, or amendments only to `sweet-auth`/`mojo-orm`/`sweet-guard`/`sweet-tasks`? Recommendation: a small cross-cutting spec + amendments, because per-layer coverage already exists but propagation/fail-closed rules have no owner.
4. **Claim-check payload pointers (F-19):** framework primitive or documented application pattern? Decide before `sweet-events`/`sweet-webhook` payload-size limits are finalized.
5. **Feature flags/experiments (F-20):** in-scope API-framework capability or out-of-scope application concern? Avoid adding a config/flag system without a concrete requirement.
6. **Webhook signature ownership (F-21):** should `sweet-webhook` define signing headers/format as a protocol contract, with `sweet-auth`/`sweet-guard` supplying verification/secret stores? Recommendation: `sweet-webhook` owns the wire contract; `sweet-auth`/`sweet-guard` own credential storage/verification policy.
7. **Compatibility gate placement:** make `sweet-compat` a new spec, or insert its requirements into `sweet-api-framework` Req 23/`sweet-lifecycle` Req 8 and test obligations into `sweet-verification`? Recommendation: standalone policy spec only if it can own cross-protocol fixtures without duplicating owner requirement IDs.

## Mapping table: OKF topic -> owner

| OKF topic | Existing owner or PROPOSED owner | Verdict |
|---|---|---|
| Webhook delivery/receiving (`concepts/webhook-delivery-anatomy-and-verification.md`, `concepts/webhooks-at-scale.md`, `playbooks/receive-webhook.md`, `enhanced/webhook-delivery.md`) | New `sweet-webhook` (PROPOSED); primitives in `sweet-http-client`, `sweet-resilience`, `sweet-tasks`, `sweet-guard` | NEW-SPEC |
| Transactional outbox / idempotent consumers / integration events (`playbooks/transactional-outbox-pg-relay.md`, related playbooks/concepts) | New `sweet-events` (PROPOSED); `mojo-orm`, `sweet-tasks`, `sweet-guard` partial | NEW-SPEC |
| Multi-tenant architecture/isolation (`concepts/multi-tenant-architecture-complexity.md`, `playbooks/hardening-multi-tenant-isolation.md`) | New `sweet-tenancy` (PROPOSED); `sweet-auth` AUTH-06, `mojo-orm` Req 8, `sweet-guard` partial | NEW-SPEC + AMEND |
| Notification systems (`enhanced/notification-systems-architecture.md`) | New `sweet-notify` (PROPOSED); primitives across tasks/scheduler/resilience | NEW-SPEC (priority 5) |
| Deployment skew/compat/wire boundaries/rollout (`enhanced/deployment-skew.md`, `enhanced/wire-format-boundaries-11.md`, `playbooks/rollout-compatible-version.md`) | New `sweet-compat` (PROPOSED) + amend `sweet-api-framework` Req 20/22/23, `sweet-lifecycle` Req 8 | NEW-SPEC + AMEND |
| Probes/health/failover stampede (`enhanced/http2-probe-recovery-11.md`, `enhanced/database-failover-stampede.md`) | `sweet-lifecycle` Req 8, `sweet-server` Req 5, `sweet-resilience`, `sweet-guard` GRD-08 | AMEND + ADOPT |
| Zero-downtime migrations (`concepts/zero-downtime-migrations-expand-contract.md`) | `mojo-orm` Req 3 | AMEND |
| Idempotency across outbox/webhook/receiver | `sweet-guard` + `sweet-events`/`sweet-webhook` (PROPOSED) | AMEND |
| Agent tool trust/harness (`enhanced/agent-tool-trust.md`, `enhanced/agent-harness-tool-contracts.md`) | `sweet-agent-experience`, `sweet-agent-tooling`, `sweet-guard` | AMEND |
| Test contracts/requirements as observable contracts (`enhanced/test-contracts.md`, `enhanced/requirements-as-observable-contracts.md`) | `sweet-verification`, `.kiro/specs/README.md`, `sweet-api-framework` Req 22 | AMEND |
| Flags/experiments (`enhanced/flag-experiment-11.md`) | `sweet-observability`/`sweet-api-framework` decision | OPEN |
| Claim-check large payloads (`enhanced/claim-check-pattern-large-payloads.md`) | `sweet-events`/`sweet-webhook` decision | OPEN |
| Asset compression (`enhanced/asset-compression-pipeline.md`) | None | REJECT |
| Kafka/RabbitMQ tradeoffs (`enhanced/kafka-rabbitmq-system-design-tradeoffs.md`) | `sweet-events` background only | REJECT as requirement |
| JS/V8 Fastify hidden-class notes (`enhanced/pipeline-lifecycle.md` verbatim) | None | REJECT |
| Generic pipeline lifecycle backpressure/cancellation (`enhanced/pipeline-lifecycle.md` curated section) | `sweet-tasks`/`sweet-http-client`/`sweet-sse`/`sweet-http2` partial; future `sweet-events` relay | OPEN/AMEND later |

## Appendix: chosen-ones (non-obvious systems insights for spec rationale)

- **Durable-effect specs fail at the commit boundary, not the happy-path call.** The distinguishing test is "kill between durable write and side effect, restart, retry the same operation" — not "mock HTTP and assert called once" (`enhanced/test-contracts.md` §"Propose failure tests"; `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`). This is why `sweet-events`/`sweet-webhook` must own idempotency/identity end-to-end rather than delegating to generic retry.
- **Compatibility is behavioral, not a schema diff.** Adding a required field, tightening an enum, changing null handling, pagination order, or event emission timing breaks consumers even when paths/schemas look compatible (`enhanced/requirements-as-observable-contracts.md` §"Compatibility is behavioral"). The practical test is an older-client fixture plus injected durable-boundary failures, not generated-type equality.
- **Readiness must be a state transition, not a boolean check.** Failover/reconnect tests expose whether `/readyz` and admission flap together or produce retry storms; reconnecting clients need jittered backoff to avoid synchronized thundering herds (`enhanced/database-failover-stampede.md`, `enhanced/http2-probe-recovery-11.md`). Probe endpoints that do external I/O can themselves become the outage amplifier (`sweet-guard` GRD-08).
- **Tenant isolation is a propagation property, not a query filter.** The highest-risk leaks occur at cache-key collisions, background jobs resuming stale context, pooled connections, logs/traces, and queue/event boundaries (`concepts/multi-tenant-architecture-complexity.md`, `playbooks/hardening-multi-tenant-isolation.md`). Existing per-layer controls (`mojo-orm` Req 8, `sweet-auth` AUTH-06) are necessary but only defense-in-depth; fail-closed context propagation is the missing invariant.
- **The outbox relay's hard bug is double-publish after lease expiry, not retry count.** Leasing without fencing, or ack loss after publish, makes at-least-once explicit; consumers must commit dedupe atomically with effects, and relay observability must surface oldest-unpublished age rather than throughput alone (`playbooks/transactional-outbox-pg-relay.md`, `playbooks/implementing-resilient-outbox-and-idempotent-consumers.md`).
- **Webhook receiver correctness is a replay-window + dedupe problem, not HMAC alone.** Signature verification without timestamp tolerance/replay window or concurrent idempotent dedupe still permits duplicate side effects (`concepts/webhook-delivery-anatomy-and-verification.md`, `concepts/webhooks-at-scale.md`). The delivery spec should make replay window and dedupe atomicity first-class acceptance tests.
- **Quarantine OKF uncurated blocks aggressively.** Enhanced pages append historical verbatim material (`<!-- okf:original:start -->`); claims there are not independently verified and sometimes contradict the curated top section (for example, generic agent/LLM performance claims in `enhanced/pipeline-lifecycle.md` original blocks). Use curated top sections with explicit sources; treat verbatim blocks as research history only.
