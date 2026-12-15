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

Owning ID space: `TEN-*`. Layer owners keep their own rules (`sweet-auth` AUTH-*,
`mojo-orm` Req 8 RLS, `sweet-guard` GRD-*); this spec owns only the cross-cutting
invariants and the negative test matrix.

## Requirements (PROPOSED)

- **TEN-01 (fail-closed context).** Every authenticated request, task message, event,
  and scheduled firing SHALL carry an immutable tenant identity obtained from
  verified credentials. Missing or ambiguous tenant context SHALL fail closed
  before any tenancy-scoped I/O. Messages lacking a verified tenant SHALL be
  quarantined, never executed. (04 F-03.)
- **TEN-02 (propagation).** Tenant identity SHALL propagate explicitly through
  request context, task envelopes, event/webhook payloads, cache keys, rate-limit
  buckets, and idempotency scopes. Tenant lifecycle is scoped per message, never
  per batch/process.
- **TEN-03 (background re-authorization).** Deferred/background execution SHALL
  re-evaluate authorization at fire time against a pinned `AuthzSnapshot`.
  A floor alone is insufficient: `AtLeast(enqueue_revision)` must not resurrect
  a permission revoked after enqueue, so snapshot selection SHALL also require
  the subject/tenant revocation watermark to be current within the declared
  freshness bound (or fail closed when freshness cannot be proven). Enqueue-time
  permission is stale by definition. Jobs
  SHALL NOT execute under ambient/global authority. Execution identity descriptor:
  `(tenant_id, principal/service identity, auth_scheme, auth_ver floor,
  correlation_id)` — owner to decide scheduler-vs-tasks home (04 open decision 2;
  recommend one shared descriptor).
- **TEN-04 (cache scope binding).** Any cached artifact derived from protected data
  (responses, query results, counts, exports, summaries, embeddings) SHALL be keyed
  by its decision inputs `(schema_epoch, authz_version, tenant_id, principal,
  action, scope/filter digest, corpus revision)`. A hit whose stored authorization
  revision is stale SHALL be recomputed or denied, never served. Similarity is
  never permission. (04 AUTH-19 / INV-AUTH-19, homed here or in `sweet-auth`.)
- **TEN-05 (defense in depth at the data layer).** Application predicates and
  database enforcement (RLS with `FORCE ROW LEVEL SECURITY`, transaction-local
  `SET LOCAL` tenant GUC, non-owner app role) SHALL both hold; neither removes the
  other. Tenant-scoped foreign keys SHALL reference unique keys including the
  tenant component. (04 F-04/F-05.)
- **TEN-06 (no existence oracle).** Cross-tenant access attempts SHALL emit a
  security WideEvent (WARNING+, bounded labels, `@secret`-redacted) and SHALL NOT
  reveal another tenant's data or existence.
- **TEN-07 (telemetry redaction).** Logs, traces, metric labels, and error payloads
  SHALL redact or bound tenant-identifying fields per observability policy;
  tenant id in metrics only as a bounded label where cardinality permits.

## Acceptance tests (PROPOSED) — negative matrix

1. Same normalised query, two tenants, warm cache: zero facts from tenant A in B's
   response (byte assertion, not status only).
2. Job enqueued as editor, role revoked, then fires: denied, deny reason recorded.
3. Message without tenant_id: quarantined, not executed.
4. Forged `resource_id` of tenant B in tenant A's payload: denied at every layer.
5. Direct ORM query omitting the tenant filter: RLS still confines the read.
6. Pooled connection reused across tenants: no GUC/context leakage (`DISCARD ALL`
   + transaction-local settings verified).
7. Job resumed after park with prior tenant context: re-derived, never inherited.
8. Revocation-bounded staleness: role removal advances the watermark so route
   pre-filters fail closed within the declared bound (04 AUTH-20).

## Boundaries / non-goals

Not an identity provider (OIDC/token verification stays `sweet-auth`); not the ORM
RLS implementation (`mojo-orm` Req 8); not an organisation-hierarchy/product
authorisation model. Fair-queuing per tenant for background work is an OPEN
follow-up (04 F-16), not a TEN requirement yet.
