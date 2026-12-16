---
type: SpecDraft
title: "PROPOSED sweet-tenancy — cross-cutting tenant context and isolation invariants"
description: "Draft requirements reconciling swarm reports 04 (F-01/F-03/F-04/F-16) and 07 (F-03). All IDs PROPOSED; promote into .kiro/specs/sweet-tenancy/ only after owner ID reconciliation."
tags: [okf-swarm, draft, tenancy, isolation, authorization]
generated: "2026-12-16"
status: draft
sources: [../04-auth-security-deepseek.md, ../07-gap-map-new-specs-deepseek.md]
---

# PROPOSED `sweet-tenancy` — requirements (draft)

Owning ID space: `TEN-*` (all IDs below **PROPOSED**; reconcile before freezing).
Layer owners keep their own mechanisms (`sweet-auth` `AUTH-06`/`AUTH-09`/`AUTH-12`..`15`
and PROPOSED `AUTH-19`..`21`, `mojo-orm` Req 8 RLS + `PgPoolLedger`, `sweet-guard`
`GRD-01`/`GRD-05`/`GRD-07`, `sweet-memory` `INV-M1..M8` + `PendingSlot`, `sweet-logger`
`INV-LOG-1..10`, `sweet-observability` `WideEventSlot` `INV-W1`/`INV-W2` +
`CardinalityGuard`); this spec owns the cross-cutting tenant isolation invariants and
the adversarial negative test matrix.

## Requirements (PROPOSED)

- **TEN-01 (PROPOSED — fail-closed verified tenant & anti-spoofing perimeter).** Every
  authenticated HTTP request, multiplexed H2/H3 stream, WebSocket/SSE session
  (`WsSlot`/`SseSlot`), task message, integration event, webhook inbox record, and
  tenant-scoped scheduled firing SHALL carry a non-empty immutable `tenant_id`
  (`tenant_id <> ''`) derived strictly from verified credentials (`TenantAuthUser`,
  pinned webhook endpoint secret, or freeze-declared service identity). External OIDC/JWT
  issuers SHALL pin a static `tenant_id` (`AUTH-06`, `SW506`) unless explicitly
  configured as a trusted first-party multi-tenant issuer. Client-supplied route path,
  query, body, `Host`/subdomain, `X-Tenant-*` headers, or W3C `traceparent` /
  `tracestate` / `baggage` SHALL NEVER establish tenant authority and MUST match the
  verified credential's `tenant_id` (`AUTH-15` `SW510`) or fail closed (`403` / message
  quarantine) before any tenancy-scoped DB, cache, or queue I/O (`SW507` at freeze for
  unannotated routes; missing-tenant async messages quarantined, never executed; 04 F-03).
- **TEN-02 (PROPOSED — explicit propagation & zero `PendingSlot` / arena / SPSC / log
  smuggling).** Because one worker core multiplexes thousands of concurrent requests
  across I/O suspensions, tenant context SHALL NEVER reside in worker-global or
  thread-local ambient variables (`SW105`), connection-global fields shared across
  multiplexed streams, or shared singleton logger prefixes (`logger.with(...)` on
  long-lived providers). Before any operation parks on DB, HTTP, DNS, or `TimerWheel`
  I/O, `RequestArena` SHALL reset immediately (`INV-M2`, `@secret` wipe `INV-M7`) while
  principal/tenant state detaches into core-local `AuthSlotPool` via an `8 B` `ParkSafe`
  generational `SlotHandle[ParkedAuthContext]` inside the `256 B` `PendingSlot`
  (`AUTH-12`, `SW106`/`SW210`), retaining **zero** `StringSpan`/`Pointer` borrows into
  `RequestArena` (`INV-M5`) and verifying `(slot_idx, expected_gen)` on every wake
  (`SW501`). `WideEventHandle` SHALL move linearly across `PendingSlot` parks (`INV-W2`)
  so two requests never alias one `WideEventSlot`; cross-core SPSC task/event hops SHALL
  copy owned `tenant_id` bytes (`sweet-tasks` Req 11, `INV-M3`); WS/SSE fan-out topics
  SHALL partition by `tenant_id`; and rate-limit buckets (`GRD-01`), idempotency scopes
  (`GRD-05`), cache keys (`TEN-04`), and event/webhook inbox keys SHALL frame
  `tenant_id` and peer components with **injective length-prefixed encoding** (defeating
  delimiter-shift collisions). Tenant lifecycle is scoped strictly per request / per
  message, never per batch or per pooled connection.
- **TEN-03 (PROPOSED — background re-authorization: dual snapshot + revocation
  watermark freshness).** Enqueue-time permission is stale by definition; deferred
  tasks, relays, and scheduled firings SHALL NOT execute under ambient/global authority.
  Shared execution identity descriptor (PROPOSED `AUTH-21`, owner to settle
  scheduler-vs-tasks home per 04 open decision 2): `(tenant_id, issuer_id,
  principal_or_service_id, auth_scheme, enqueue_auth_ver, enqueue_authz_token,
  correlation_id)` (tenant-scoped system cron jobs bind an explicit freeze-declared
  least-privilege `ServicePrincipal` per single-tenant iteration, never a multi-tenant
  batch transaction). At fire time, execution SHALL re-evaluate authorization (`AUTH-12`
  ..`AUTH-15`) requiring **BOTH**: (1) **`RevocationFilter` watermark freshness**
  (`AUTH-09` / PROPOSED `AUTH-20`: `(min_issued_at_s, min_auth_ver)` — including
  monotonically promoted tenant/global eviction floors — current within
  `max_revocation_stale_ms`, catching session, password, role, and membership
  revocations), **AND** (2) **`AuthzSnapshot` tuple-store freshness** (`AUTH-13`:
  `AtLeast(enqueue_authz_token)` **plus** snapshot/replica lag `<= max_authz_stale_ms`,
  or a primary `REPEATABLE READ` `DbTxHandle` for mutating/high-risk work — because an
  `AtLeast(enqueue_authz_token)` floor alone on a lagging replica would resurrect an
  **object-level ReBAC tuple** revoked after enqueue without bumping subject `auth_ver`).
  When either freshness bound cannot be proven, or the check returns `Deny` /
  `Indeterminate`, execution SHALL fail closed without retrying `Deny` as transient
  infra errors.
- **TEN-04 (PROPOSED — cache scope binding).** Any cached artifact derived from
  protected data (responses, query results, counts/aggregates, exports, summaries,
  graph edges, embeddings/retrieval answers) SHALL be keyed with injective
  length-prefixed encoding over `(schema_epoch, authz_version, tenant_id, issuer_id,
  principal, action, scope_or_filter_digest, corpus_revision, generation_config)` and
  validated against the caller's pinned `AuthzSnapshot` + `RevocationFilter` bounds
  (`AUTH-14`: `Superset` plans SHALL NEVER cache pre-post-check counts/rows; `SW214`
  forbids `@secret`/impure memoization). Stale-revision hits SHALL be recomputed or
  denied, never served; vector/semantic similarity is never proof of permission.
  (04 PROPOSED `AUTH-19` / `INV-AUTH-19`.)
- **TEN-05 (PROPOSED — PostgreSQL RLS defense-in-depth: parameterized `set_config`,
  `rolbypassrls = false`, `RESTRICTIVE` policy, `DISCARD ALL` & composite FKs).**
  Application predicates (`mojo-orm` Req 8.2–8.5 + `AUTH-14` `FilterExpr` + Req 8.9
  provenance guard) and PostgreSQL RLS enforcement SHALL **both** hold; neither removes
  the other. Each tenant-scoped transaction (`DbTxHandle`) SHALL bind the tenant GUC via
  **parameterized `SELECT set_config('app.tenant_id', $1, true)`** (`mojo-orm` Req 8.7)
  — **NEVER** `SET LOCAL app.tenant_id = ...` string interpolation (PostgreSQL's
  extended protocol rejects `$1` parameters on `SET LOCAL`, which would create a SQL
  injection vector). RLS policies SHALL fail closed on unset/empty session state
  (`tenant_id = NULLIF(current_setting('app.tenant_id', true), '')` paired with
  `tenant_id NOT NULL CHECK (tenant_id <> '')`) and enforce the tenant boundary
  **`AS RESTRICTIVE`** (so an additional `PERMISSIVE` feature policy cannot `OR`-widen
  access across tenants). In `EnvMode.Prod`, startup/connect verification SHALL **fail
  closed** (tightening `mojo-orm` Req 8.7's warning) unless the connected DB role is a
  non-owner with **`rolsuper = false` AND `rolbypassrls = false`** and every tenant
  table has **`relrowsecurity = true` AND `relforcerowsecurity = true` (`FORCE ROW
  LEVEL SECURITY`)**. On pool return, `PgPoolLedger` SHALL roll back uncommitted tx
  state and execute **`DISCARD ALL`** (or verified `RESET ALL` + `UNLISTEN *` +
  `DEALLOCATE ALL`, `mojo-orm` Req 8.8), poisoning and closing the socket on any reset
  error. Every tenant-scoped foreign key SHALL bind **the source (child) row's own
  `tenant_id`** to a composite unique key on the target — e.g. `FOREIGN KEY (tenant_id,
  folder_id) REFERENCES folder(tenant_id, id)` — and tenant-scoped unique constraints
  SHALL include `tenant_id` (`mojo-orm` freeze rejects bare-`id` cross-tenant FKs;
  04 F-04/F-05).
- **TEN-06 (PROPOSED — zero existence oracles across read, write, and DB constraints).**
  Cross-tenant access or mutation attempts SHALL emit a `WARNING+` security `WideEvent`
  (bounded `CoreMetrics` counters, `@secret`-redacted) and SHALL NOT reveal another
  tenant's data or object existence via status/body divergence (`AUTH-15` `404`
  concealment where configured), response timing, or raw PostgreSQL `23503` (FK) /
  `23505` (unique) constraint error leakage (`SW201` uniform error mapping).
- **TEN-07 (PROPOSED — telemetry redaction & cardinality discipline).** Logs
  (`INV-LOG-1..10`), spans, `WideEventSlot` records (`INV-W1`/`INV-W2`), admin dumps
  (`SWPD`), and RFC 9457 error payloads SHALL redact `@secret` and cross-tenant
  identifying fields per policy (`SW205`) and wipe `@secret`-tainted arenas/slots on
  release (`INV-M7`). Raw `tenant_id` SHALL NOT be emitted as an unbounded Prometheus
  `CoreMetrics` label; per-tenant slicing uses `WideEventSlot` fields (with access
  control/redaction) or bounded static tier/cohort labels admitted by
  `CardinalityGuard`.

## Acceptance tests (PROPOSED) — negative matrix

1. **Cache & delimiter-collision isolation (`TEN-02`/`TEN-04`):** Same normalised query
   (and high-cosine semantic query) across two tenants with a warm cache, plus
   adversarial `(tenant_id="ab", key="c")` vs `(tenant_id="a", key="bc")` tuples: zero
   bytes/facts/counts from Tenant A appear in Tenant B's response.
2. **Background dual-freshness revocation (`TEN-03`):** Enqueue job at
   `authz_version = 10`; (a) revoke role/session (`auth_ver` advances), and (b) revoke
   only an **object-level ReBAC tuple** at `authz_version = 12` (leaving `auth_ver`
   unchanged) and fire against both primary and a stale replica at `10`/`11`: both cases
   deny closed without resurrecting permission via `AtLeast(10)`.
3. **Missing, mismatched, or IdP-spoofed tenant (`TEN-01`):** Task/event lacking
   `tenant_id` is quarantined without execution; external IdP pinned to Tenant B minting
   a valid JWT claiming `tenant_id = "tenant_a"`, or forged `X-Tenant-Id` / `tracestate`
   / path tenant mismatching credential `tenant_id`, fails closed (`403`, zero DB I/O).
4. **Source-bound composite FK & oracle check (`TEN-05`/`TEN-06`):** Forged `folder_id`
   belonging to Tenant B in Tenant A's `INSERT`/`UPDATE` fails at `AuthzContract` and
   composite `FOREIGN KEY (tenant_id, folder_id) REFERENCES folder(tenant_id, id)` with
   uniform error responses (zero `23503` vs `404` existence oracle); schema with bare
   `REFERENCES folder(id)` fails ORM freeze.
5. **PostgreSQL RLS & role/policy gates (`TEN-05`):** Direct ORM query omitting the
   app-level `WHERE tenant_id` filter returns zero cross-tenant rows; adversarial
   `tenant_id` containing `'; RESET ROLE; --` binds safely via parameterized
   `SELECT set_config('app.tenant_id', $1, true)`; `EnvMode.Prod` boot fails closed if
   `rolbypassrls = true`, `rolsuper = true`, `relforcerowsecurity = false`, or an
   unrestricted `PERMISSIVE` policy widens tenant visibility.
6. **Pooled connection & broken-reset hygiene (`TEN-05`):** `PgPoolLedger` connection
   reused across Tenant A -> Tenant B runs `ROLLBACK` + `DISCARD ALL` (unset/empty GUC
   returns `0` rows under `NULLIF(current_setting('app.tenant_id', true), '')`);
   simulated `DISCARD ALL` failure poisons and closes the connection slot.
7. **`PendingSlot` park/resume & `WideEvent` non-aliasing (`TEN-02`):** Interleave
   1,000 parked `PendingSlot` continuations from Tenant A and Tenant B on one worker
   core with immediate `RequestArena` poison/reuse between parks: zero cross-tenant
   bytes or `WideEventSlot` fields leak (`P-M8` / `INV-W2`) and stale-generation wakes
   drop (`SW501`).
8. **Revocation-bounded Phase-1 bitsets & watermark eviction (`TEN-03`):** Role removal
   advances the watermark so coarse route pre-filters fail closed within
   `max_revocation_stale_ms` (`04` PROPOSED `AUTH-20`), and bucket eviction promoting
   both `(tenant_floor_issued_at_s, tenant_floor_auth_ver)` (`AUTH-09`) never re-admits
   an evicted lower-`auth_ver` token.

## Boundaries / non-goals

Not an identity provider (OIDC/token verification stays `sweet-auth`); not the ORM
RLS implementation (`mojo-orm` Req 8); not an organisation-hierarchy/product
authorisation model. Fair-queuing per tenant for background work is an OPEN
follow-up (04 F-16), not a TEN requirement yet.
