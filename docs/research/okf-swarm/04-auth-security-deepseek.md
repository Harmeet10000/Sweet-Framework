---
type: ResearchReport
title: "OKF -> Sweet spec intelligence: auth, security, authorization across caches, agent tool trust"
description: "Theme-04 swarm findings mapping the OKF v0.2 auth/security bundle to concrete Sweet spec deltas, insertion targets, acceptance tests, and existing-fix dedup."
tags: [okf-swarm, sweet-auth, sweet-guard, sweet-scheduler, sweet-tasks, sweet-agent-experience, sweet-plugins, authorization, security]
generated: 2026-12-16
agent: "04 (DeepSeek V4.1)"
status: research-only
---

# Theme 04 — Auth, security, authorization across caches, and agent tool trust

## Scope and sources inspected

OKF bundle (`/home/harmeet/Desktop/OKF/knowledge/`, read-only):

- `enhanced/authorization-across-caches.md` (§"Keep the decision inputs explicit", §"A cache hit is another read path", §"Row security has privileged exceptions", §"Field policy needs runtime enforcement", §"Proposed adversarial matrix")
- `enhanced/auth-credential-boundaries-11.md` (enhanced body; "Engineering Insider Knowledge" items 1–10)
- `enhanced/device-bound-session-credentials.md`; `playbooks/deploying-dbsc-safely.md`
- `enhanced/agent-tool-trust.md` (enhanced body; "Safety Primitives"; "Security Maturity And Sandboxes"; "Mcp Tool Interfaces")
- `enhanced/agent-harness-evidence.md` (§"Guardrails belong outside the model", §"The 80-percent failure lives at the seams", §"Proposed evaluation loop"); `enhanced/agent-harness-tool-contracts.md` (§"Design tools as contracts", §"Bound the loop and preserve causality")
- `enhanced/linux-security-models.md` (§"`struct cred`", §"Compared permission layers", §"Failure cases worth memorizing", §"For the chosen ones")
- `concepts/multi-tenant-architecture-complexity.md` (via `enhanced/authorization-across-caches.md` verbatim); `playbooks/hardening-multi-tenant-isolation.md`
- `concepts/agent-security.md`, `concepts/security.md`
- `playbooks/change-authorization.md`; `systems/research-and-corrections.md`; `revisions/index.md`

Sweet specs inspected:

- `.kiro/specs/sweet-auth/{requirements.md,design.md,authorization-research.md}` (full)
- `.kiro/specs/sweet-guard/{requirements.md,design.md}`
- `.kiro/specs/sweet-agent-experience/{requirements.md,design.md,operation-manifest.md,diagnostic-catalog.md}` + `agent-evaluations.md`, `deterministic-replay.md`
- `.kiro/specs/sweet-api-framework/operation-ir.md` (§3.3.1 8-phase pipeline, freeze checks, diagnostics `SW504–SW512`)
- `.kiro/specs/sweet-plugins/{requirements.md,design.md}` (PLG-04, PLG-07, PLG-10, INV-PLG-3)
- `.kiro/specs/sweet-scheduler/{requirements.md,design.md}`, `.kiro/specs/sweet-tasks/{requirements.md,design.md}`, `.kiro/specs/sweet-state/{requirements.md,design.md}`, `.kiro/specs/mojo-orm/` (Req 8 RLS + auth-relevant)
- Prior session review packet (§4, §6, §8, §9, §10, §13, §14, §38; archived in git history — repo-root packet at `bc18e0a`, branch review at `f877d82`; existing-fix dedup)

Evidence tags used below: **[F]** primary-source fact, **[I]** inference, **[P]** proposal, **[O]** open decision.

## Executive verdict

Counts over the 16 findings: **ADOPT 3 · AMEND 9 · NEW-SPEC 3 · OPEN 1**, plus **7 quarantined** items and **4 owner decisions**.

Highest-leverage findings:

1. **Background work has no authorization identity.** Scheduled jobs (`sweet-scheduler`) and task messages (`sweet-tasks`) carry no `(tenant_id, principal/execution identity)` and no re-check at execution time. OKF is explicit that enqueue-time permission is stale and a delayed job must re-evaluate (`authorization-across-caches.md` §"Field policy"; `concepts/security.md` §"Applied edge cases"; `change-authorization.md` steps 2/6; `hardening-multi-tenant-isolation.md` §1). This is the largest untracked privilege-escalation surface in the current corpus. → **F-03, P0.**
2. **Authorization is not bound to cached artifacts.** Sweet caches *decisions* (§8.5) but has no contract for *answer/response/query* caches or semantic caches: a cache keyed by normalized query can serve tenant A's derived answer to tenant B, and a permission change must invalidate or reject the hit (`authorization-across-caches.md` §"A cache hit is another read path"). → **F-01, P0/P1.**
3. **Route-level role/scope bitsets outlive role revocation.** `AUTH-06` bitsets are a coarse pre-filter gated only by token lifetime; a role/membership removal does not advance the revocation watermark, so a removed role keeps passing the Phase-1 pre-filter until token expiry. OKF calls this a bounded-staleness revocation gap (`concepts/security.md`; `authorization-across-caches.md`). → **F-02, P1.**

## Findings table

| ID | Verdict | OKF source(s) | Sweet target spec(s) | Current coverage | Gap / contradiction | Proposed change | Evidence | Prio |
|---|---|---|---|---|---|---|---|---|
| F-01 | AMEND | `authorization-across-caches.md` §"A cache hit is another read path" | `sweet-auth` (§8.5, new §8.8), `sweet-state`, new `sweet-cache` | Decision cache keyed by `(schema_epoch, authz_version, tenant_id, …)`; no answer/query/semantic cache contract | Cache reuse not bound to authorization scope/corpus revision; summaries/counts/exports leak | Add authorization-scope binding + invalidation/reject-on-permission-change contract; similarity ≠ permission | [F]/[I] | P0/P1 |
| F-02 | AMEND | `concepts/security.md`; `authorization-across-caches.md` | `sweet-auth` AUTH-06/AUTH-09/design §6.4 | `auth_ver` watermark exists for password reset; bitsets are "hints" | Role/scope/membership change does not bump watermark; Phase-1 pre-filter passes removed role until token expiry | Bind role/scope/tenant-membership changes to `auth_ver`/`authz_ver` advance so pre-filter fails closed within revocation bound | [I] | P1 |
| F-03 | AMEND | `authorization-across-caches.md`; `change-authorization.md`; `hardening-multi-tenant-isolation.md` §1 | `sweet-scheduler`, `sweet-tasks`, `sweet-auth` AUTH-15 | Jobs/messages carry no principal/tenant; admin UDS auth only | No execution identity, no re-check at fire time, no fail-closed on missing tenant | Add typed execution envelope + re-evaluate authorization at execution under a fresh snapshot + current revocation watermark; fail closed | [F]/[I] | P0 |
| F-04 | ADOPT | `authorization-across-caches.md` §"Row security"; `hardening-multi-tenant-isolation.md` §2 | `mojo-orm`, `sweet-auth` AUTH-13 | Tuples include `tenant_id`; domain FKs unspecified | Domain FK/unique can reference another tenant's object by bare ID | Freeze/schema rule: tenant-scoped FK targets include source row's `tenant_id` in referenced composite unique key | [F] | P1 |
| F-05 | ADOPT | `authorization-across-caches.md` §"Row security"; `hardening-multi-tenant-isolation.md` §2 | `mojo-orm` Req 8, `sweet-verification` | `mojo-orm` Req 8.7–8.8 already specifies non-owner role + parameterized `SELECT set_config('app.tenant_id', $1, true)` + `DISCARD ALL` + conjoined predicates | Req 8.7 only warns on missing RLS policies and omits `FORCE ROW LEVEL SECURITY` (`relforcerowsecurity`), `rolbypassrls = false`, and `PERMISSIVE` (`OR`) vs `RESTRICTIVE` (`AND`) checks | Deployment verification: assert `rolbypassrls = false` + `FORCE ROW LEVEL SECURITY` + fail-closed policy check; keep parameterized `set_config(..., $1, true)` + app predicate | [F] | P1/P2 |
| F-06 | NEW-SPEC | `device-bound-session-credentials.md`; `deploying-dbsc-safely.md` | new `sweet-dbsc` (or `AUTH-22`), `sweet-guard` | No DBSC | Stolen bearer cookie replay until expiry; no fallback-authorization matrix | NEW-SPEC: DBSC server registration/refresh + explicit fallback credential→action matrix; pin draft revision | [F]/[P] | P1 (open) |
| F-07 | NEW-SPEC | `auth-credential-boundaries-11.md` §"Cookies and passkeys" | `sweet-auth` (or new `sweet-webauthn`) | OAuth/OIDC only; no WebAuthn | Passkey assertion verification (challenge, origin, RP ID hash, sign counter) absent | NEW-SPEC (scope OPEN): verify WebAuthn assertions as an authenticator primitive, or explicitly delegate to IdP | [F]/[O] | P2 |
| F-08 | AMEND | `auth-credential-boundaries-11.md` items 1,6; `concepts/security.md` §"Correction" | `sweet-auth` AUTH-01 | Dummy-hash anti-enumeration + `$2b$`→Argon2id migration already in `AUTH-01` | No intra-Argon2id parameter-upgrade rehash (`m`/`t`/`p`); no "no periodic rotation"; error-body uniformity implicit | AMEND: `needs_rehash`-style parameter upgrade on login; forbid calendar rotation; byte-identical login-failure bodies | [F]/[P] | P2 |
| F-09 | AMEND | `auth-credential-boundaries-11.md` item 4 | `sweet-auth` AUTH-02/AUTH-03 | `jti_tag` per token | No stable `sid` for zero-I/O current-session listing / session-group revocation | AMEND: optional `sid` claim distinct from `jti`, bound to session, revocable as a group | [F]/[P] | P2 |
| F-10 | AMEND | `auth-credential-boundaries-11.md` item 2; `concepts/security.md` §"Applied edge cases" | `sweet-auth` AUTH-11/AUTH-16 | Frozen schema; explicit grants | "Admin = all permissions" has no forward-safe construct; silent loss or silent auto-grant | AMEND: explicit `AllActions` wildcard lowered at freeze + freeze review when declared action set changes | [F]/[I] | P2 |
| F-11 | AMEND | `auth-credential-boundaries-11.md` item 8; `agent-harness-evidence.md` | `sweet-logger`/`sweet-observability`; `sweet-auth` AUTH-04/15 | Refresh-reuse `WideEvent`; tuple audit | Impersonation/privilege/key/revocation events not required at security severity | AMEND: security audit event at WARNING+ with bounded labels for privileged actions | [F]/[P] | P2 |
| F-12 | NEW-SPEC | `agent-tool-trust.md`; `concepts/agent-security.md` | new `sweet-agent-tool-gateway` / `sweet-mcp` (or `AUTH-23`); `sweet-auth` AUTH-03 | `AuthzContract`, idempotency, `Outcome` per HTTP op | No tool/MCP executor contract; no audience/no-passthrough rule; discovery not filtered | NEW-SPEC (scope OPEN): tool executor enforces principal/resource/limits/destination; structured 4-way outcome; no token passthrough; filtered discovery | [F]/[P] | P1 (open) |
| F-13 | AMEND | `agent-harness-tool-contracts.md`; `agent-tool-trust.md` | `sweet-agent-experience` AX-08; `sweet-tasks` | AX authority split; idempotency | Approval not bound to immutable action/args/expiry; pre-interrupt code idempotency unstated | AMEND: approval token binds immutable action + args, expires, rechecked at execution; resume-safe idempotency | [F]/[P] | P2 |
| F-14 | AMEND | `agent-harness-evidence.md`; `agent-harness-tool-contracts.md` | `sweet-agent-experience` `agent-evaluations.md` | Task completion + correctness scoring | Refusal/"did not act" not first-class; harness control tests not enumerated | AMEND: grade refusal/did-not-act as first-class; add forced-error/budget/interrupt/replay/race tests | [F]/[P] | P2 |
| F-15 | ADOPT | `linux-security-models.md` §"Failure cases", §"For the chosen ones" | `sweet-auth` AUTH-15, `operation-ir.md` | `Authorized[T]`, zero ambient authority, capability projection | Confirms existing design; lacks explicit "opener context frozen at handle creation" test invariant | ADOPT `INV-AUTH-21`: `Authorized[T]` binds the authorizing snapshot/principal; later stages cannot rebind or use after version advance without recheck | [I] | P2 |
| F-16 | OPEN | `hardening-multi-tenant-isolation.md` §3 | `sweet-guard` GRD-01, `sweet-scheduler` | Per-principal GCRA; tenant-scoped idempotency | No per-tenant fair queuing for background/noisy-neighbor work | OPEN: tenant-scoped fair queue / deficit round-robin for tasks and inline jobs | [F]/[O] | P3 |

Dedup note: the prior session's resolution ledger (archived in git history; root packet §38) already fixed idempotency lease fencing, guard scope `(tenant_id, issuer_id, auth_scheme, subject/api_key)` + authz-version replay, mandatory `tenant_id` in authz queries, `AuthPolicy.Strict` default, bounded `RevocationFilter`, `AlwaysAllow`-only-unconditional, cross-store collection `Unsupported`, and snapshot purity. None of the proposals below re-open those; F-02 extends the *credential-freshness* side that §38 did not close.

## Detailed proposals

All IDs are **PROPOSED**; owning ID spaces: `sweet-auth` (`AUTH-*`, `INV-AUTH-*`), `sweet-guard` (`GRD-*`), `sweet-scheduler`/`sweet-tasks` (requirement numbers), `sweet-agent-experience` (`AX-*`), `sweet-plugins` (`PLG-*`, `INV-PLG-*`). Reconcile before landing.

### P-01 — Authorization-scope binding for cached artifacts (F-01) — PROPOSED `AUTH-19` / `INV-AUTH-19`

Insert into `.kiro/specs/sweet-auth/requirements.md` §2 after `AUTH-18`, and `.kiro/specs/sweet-auth/design.md` as a new §8.8 "Cached artifacts" (after §8.7).

Proposed requirement language:

> **AUTH-19 (Authorization-Scope Binding for Cached Artifacts):** Any cached artifact whose contents derive from protected data (response bodies, query results, counts/aggregates, exports, generated summaries, graph edges, embeddings/retrieval answers) SHALL be keyed by, and validated against, the decision inputs that produced it: `(schema_epoch, authz_version, tenant_id, principal/subject, action, resource scope or query filter digest, corpus/retrieval revision, relevant generation settings)`. A cache hit SHALL be rejected unless its stored authorization revision is current for the request's pinned snapshot; permission changes SHALL invalidate or fail the hit, never serve it. A semantic/embedding cache SHALL require both similarity acceptance and scope compatibility; similarity SHALL NOT be treated as proof of permission. Cached summaries, counts, citations, and exports SHALL be treated as disclosures of the same restricted facts as the raw rows.

Design invariant (insert in `.kiro/specs/sweet-auth/design.md` §12, whose heading currently reads `INV-AUTH-11`..`INV-AUTH-18` and must be extended):

> **`INV-AUTH-19` (No Cache Bypass of Authorization):** A cached artifact may only be released when its bound authorization scope matches the current request's pinned snapshot; stale-scope hits are recomputed or denied. `sweet-state`/cache adapters expose the scope key and revision; there is no "cache-only" read path that skips `check`/`filter`.

Insertion for `sweet-state`: add a "Cache entry authorization metadata" row to `.kiro/specs/sweet-state/requirements.md` ST-11 area or a new ST requirement: cache entries carry `(tenant_id, authz_version, scope_digest)` and are invalidated on version advance.

Acceptance tests:
- Two tenants issue the same normalized query with a warm cache; second response must contain zero facts/fields from the first tenant (assert bytes, not only status).
- Warm answer cache, then revoke membership; re-read must not serve the old answer.
- Semantic cache with high similarity but disjoint tenant scope must miss/deny.
- Export/count/aggregate endpoints share the filter plan; a `Superset` count is forbidden (already `AUTH-14`; test the cache interaction).

Evidence: [F] OWASP authorization (default deny, check every request) + PostgreSQL RLS docs via OKF; [I] that Sweet's decision-cache key generalizes to artifact caches.

### P-02 — Credential-freshness for coarse role/scope bitsets (F-02) — PROPOSED `AUTH-20` / `INV-AUTH-20`

Insert into `.kiro/specs/sweet-auth/requirements.md` `AUTH-09`/`AUTH-16` and `.kiro/specs/sweet-auth/design.md` §3.4 + §6.4.

Proposed requirement language:

> **AUTH-20 (Role/Scope/Membership Change Advances Revocation Watermark):** A change to a subject's roles, scopes, tenant/organization membership, or authorization-relevant attributes SHALL advance that subject's `auth_ver` (or a dedicated `authz_ver`) so that the Phase-1 role/scope bitset pre-filter fails closed within the declared revocation bound, rather than remaining valid until the access-token `exp`. Route-level bitsets remain derived hints; object-level tuple state remains authoritative. The framework SHALL NOT claim instant global role revocation unless the deployment provides bounded fan-out or a shared revocation store.

Design note (`INV-AUTH-20`): extend §6.4 "Identity Claims Versus Authorization State" (and §12 as **`INV-AUTH-20`**) with the invariant that Phase-1 bitset *freshness* is gated by the same `RevocationFilter` `(min_issued_at_s, min_auth_ver)` watermark as password reset (`AUTH-09`), and every role/scope/membership write emits both a tuple `ConsistencyToken` and a subject watermark advance.

Acceptance test: issue a token with role `editor`; remove `editor`; next request must fail the route pre-filter (or be re-evaluated) within `max_stale`, without waiting for `exp`.

Evidence: [F] NIST/OWASP via `concepts/security.md` ("permission cache needs a revocation strategy and bounded staleness; test role removal while a session remains valid"); [I] mapping to `auth_ver`.

### P-03 — Authorization identity for scheduled and background execution (F-03) — PROPOSED `AUTH-21`

Insert into `.kiro/specs/sweet-scheduler/design.md` (§`JobSlot` / job lifecycle) and `.kiro/specs/sweet-tasks/design.md`/`requirements.md`; add `AUTH-21` to `sweet-auth` requirements.

Proposed requirement language:

> **AUTH-21 (Background Execution Identity & Re-Authorization):** Every scheduled job, cron firing, task message, and deferred effect that reads or mutates protected data SHALL carry a declared execution identity `(tenant_id, principal or service identity, auth_scheme, correlation_id)` captured at enqueue/schedule time and validated at execution. Execution SHALL re-evaluate authorization at fire time against a fresh `AuthzSnapshot` AND a current `RevocationFilter` watermark within the declared `max_stale` bound (never trust the enqueue-time decision, and never rely on `AtLeast(enqueue_token)` alone — an enqueue-time floor would still admit a replica lagging behind a post-enqueue revocation), failing closed if the tenant/principal is missing, the principal is revoked, the relevant permission was removed, or snapshot/revocation freshness cannot be proven. Jobs SHALL NOT execute under ambient/global authority.

`JobSlot` / task-envelope delta: static service identities intern at `AppPlan.freeze()`; runtime user/tenant strings MUST NOT be globally interned across cores (`sweet-auth/design.md:61`, `INV-M3`/`INV-M6`) and instead travel as bounded owned bytes in the task payload envelope (`sweet-tasks` Req 11) or an `8 B` core-local `SlotHandle[ParkedAuthContext]` (`AuthSlotPool`) on inline `128 B` `JobSlot`s, paired with `auth_ver` + `enqueue_authz_token` + freshness check. Reject/quarantine messages lacking a non-empty verified `tenant_id`; scope tenant lifecycle per message, never per batch (`hardening-multi-tenant-isolation.md` §1).

Acceptance tests:
- Enqueue a job as `editor` at `authz_version = 10`, revoke `editor` at `12`, fire against both an up-to-date store and a stale replica at `10`/`11`: both must deny (`AtLeast(10)` alone must not resurrect the revoked permission).
- Message without `tenant_id` is quarantined, not executed.
- Job for tenant A cannot read tenant B rows even with a forged `resource_id` in payload.
- Snapshot freshness: stale replica beyond `max_stale` returns non-allow (`Indeterminate`/deny).

Evidence: [F] OKF `change-authorization.md` steps 2/6 and `hardening-multi-tenant-isolation.md` §1; [I] Sweet has no such field today (grep confirms).

### P-04 — Tenant-complete foreign keys and unique constraints (F-04) — PROPOSED (owner: `mojo-orm`)

Insert into `mojo-orm` design (schema/DDL derivation) and a freeze check referenced from `sweet-auth` `AUTH-13`.

Proposed rule:

> A tenant-scoped foreign key SHALL use the **source row's own `tenant_id`** and reference a tenant-inclusive unique key — e.g. `document(tenant_id, folder_id) REFERENCES folder(tenant_id, id)` — and the ORM SHALL reject a schema where a tenant-scoped relation targets a globally-unique bare `id` or a key the source row does not itself supply the tenant component for. (A composite target key alone is insufficient: tenant A could reference `(tenant_id=B, folder_id)` and satisfy it.)

Acceptance test: create `document.folder_id` pointing at another tenant's `folder.id`; insert must fail at the DB constraint and at freeze if the schema omits tenant in the referenced key.

Evidence: [F] `authorization-across-caches.md` §"Row security has privileged exceptions" (proposed tenant-in-FK schema).

### P-05 — RLS deployment verification extending `mojo-orm` Req 8 (F-05) — PROPOSED (owner: `mojo-orm`/`sweet-verification`)

`mojo-orm` Req 8.7–8.8 already requires a non-owner DB role, parameterized transaction-local `SELECT set_config('app.tenant_id', $1, true)`, `DISCARD ALL` reset-on-return, and conjoined `WHERE tenant_id = $tenant` predicates. Do NOT replace `SELECT set_config('app.tenant_id', $1, true)` with `SET LOCAL app.tenant_id = ...`: PostgreSQL `SET LOCAL` does not accept `$1` bound parameters in the extended protocol and would reintroduce SQL literal interpolation (`INV-AUTH-17`). Extend Req 8.7 + `sweet-verification` with what is still missing:

> When PostgreSQL RLS is enabled (`mojo-orm` Req 8), startup/deployment verification SHALL connect as the *application* role, assert both `rolsuper = false` AND `rolbypassrls = false` (a non-owner role with `BYPASSRLS` still bypasses RLS), assert `relrowsecurity = true` AND `relforcerowsecurity = true` (`FORCE ROW LEVEL SECURITY`) on every tenant table (failing closed in `EnvMode.Prod` rather than Req 8.7's warning), keep parameterized `SELECT set_config('app.tenant_id', $1, true)` inside the `DbTxHandle` transaction, and verify policy composition where multiple policies exist (`PERMISSIVE` policies `OR`; `RESTRICTIVE` policies `AND`). Sweet's conjoined tenant predicate remains mandatory defense-in-depth.

Evidence: [F] PostgreSQL RLS & `set_config` docs via OKF; `hardening-multi-tenant-isolation.md` §2; `.kiro/specs/mojo-orm/requirements.md:209-213`.

### P-06 — DBSC server support and fallback authorization matrix (F-06) — PROPOSED NEW-SPEC `sweet-dbsc`

If adopted, a new spec (Phase-2, `SW302`-gated) with requirements:

> **DBSC-01:** The server SHALL implement DBSC registration and refresh as an authenticated session-binding state machine bound to the exact server-side session/principal; public keys are data, not proof.
> **DBSC-02:** Registration/refresh SHALL be idempotent and replay-aware; challenges are unpredictable, short-lived, bound to the session/refresh attempt, accepted once (or within a declared replay window); cookie rotation and session state update are atomic.
> **DBSC-03 (the security core):** The deployment SHALL declare an explicit credential→action authorization matrix. A long-lived fallback/recovery cookie SHALL NOT authorize the same high-risk actions as the short-lived DBSC credential; fallback is a distinct, weaker session class visible in telemetry.
> **DBSC-04:** Logout, compromise, key rejection, password/MFA reset, and suspicious recovery revoke the DBSC session and all associated cookies.
> **DBSC-05:** Pin a W3C draft revision + target Chrome builds in tests; provide a kill switch that stops new registrations without invalidating established sessions.

Insertion if not a new spec: `AUTH-22` in `sweet-auth` plus a `GRD-*` fallback-tier policy in `sweet-guard`.

Acceptance tests mirror `deploying-dbsc-safely.md` §6: stolen short-lived cookie cannot renew; stolen long-lived fallback cannot authorize a high-risk action; concurrent refresh; lost response after rotation; browser/platform fallback; third-party-cookie blocking.

Evidence: [F] W3C DBSC ED / Chrome guide / RFC 9449 distinction via OKF; [P] server-side scope for a Mojo framework. **Open:** product scope; browser dependency; draft instability.

### P-07 — WebAuthn/passkey verification boundary (F-07) — PROPOSED NEW-SPEC (scope OPEN)

`auth-credential-boundaries-11.md` describes relying-party checks (challenge, origin, RP ID hash, credential binding, signature, sign counter). Sweet's stated product boundary (`AUTH-16`: "SHALL NOT implement a full identity provider") makes this a **scope-gated NEW-SPEC candidate**: either add a `sweet-webauthn` authenticator primitive (verification only, like OIDC ID-token verification) or explicitly document passkey login as delegated to an IdP. Do not silently claim passkey support.

### P-08 — Password lifecycle hardening (F-08) — PROPOSED `AUTH-01` amendment

Extend `AUTH-01` (which already specifies `$2b$` bcrypt → Argon2id transparent re-hash migration on login) to cover intra-Argon2id parameter upgrades:

> On a successful password verification whose stored Argon2id PHC parameters are below the current policy (e.g., increased `m`/`t`/`p`), the library SHALL transparently re-hash off-reactor and persist the upgraded hash, without a batch job or user re-entry. The library SHALL NOT require periodic password rotation; it SHALL require a change when compromise is indicated. Login failure responses (unknown user vs wrong password) SHALL be byte-identical in status and body, in addition to timing-indistinguishable.

Evidence: [F] OKF `auth-credential-boundaries-11.md` items 1/6; `concepts/security.md` §"Correction" (NIST SP 800-63B-4).

### P-09 — Stable session identifier `sid` (F-09) — PROPOSED `AUTH-03` amendment

> First-party tokens MAY carry a stable `sid` (session identifier) distinct from the per-token `jti`. `sid` identifies all tokens of one session for zero-I/O current-session listing and session-group revocation; `jti` remains the per-token revocation handle. `sid` is bound to the same `TokenPurpose`/issuer and participates in the `RevocationFilter` watermark.

Evidence: [F] OKF hidden-info item 4; [I] fits existing `PrincipalView`/`RevocationFilter` without new I/O.

### P-10 — Forward-safe "all actions" role (F-10) — PROPOSED `AUTH-11`/`AUTH-16` amendment

The OKF `frozenset(Permission)` trick is *partly* corrected by `concepts/security.md` ("automatically granting all future permissions to an administrator is a policy choice"). Sweet delta:

> The schema SHALL support an explicit `AllActions` wildcard grant that lowers at freeze to every declared action for the target resource type. A role that enumerates actions SHALL NOT silently gain new actions. `AppPlan.freeze()` SHALL emit an informational diff when the declared action set changes under an `AllActions` grant so reviewers see the expanded authority, and SHALL reject an enumerated admin role that omits an action flagged `admin_required` only if policy declares that invariant.

This preserves forward-safety without the unsafe "always auto-grant" reading.

### P-11 — Security audit events (F-11) — PROPOSED `AUTH-04`/`AUTH-15` + observability

> Impersonation, privilege/role grant, tuple/role administration, ownership/tenant transfer, key rotation, credential revocation, and refresh-token reuse SHALL emit a bounded-cardinality security `WideEvent` at `WARNING` or higher, with `@secret`-redacted arguments, so SIEM alerting can fire on unexpected privileged actions. No raw tokens, cookies, keys, or full attribute values are logged.

Evidence: [F] OKF item 8; `agent-harness-evidence.md` audit-trail requirement.

### P-12 — Agent tool gateway / MCP contract (F-12) — PROPOSED NEW-SPEC or `AUTH-23`

If Sweet serves agent tools/MCP, the tool executor (not the model) must enforce authority:

> **TOOL-01:** A JSON schema validates structure, not authority. The executor SHALL enforce principal, tenant/resource scope, operation limits, permitted destinations, and budgets at invocation, independent of tool annotations or model text.
> **TOOL-02:** Every tool SHALL return a structured outcome distinguishing `completed | rejected | pending | unknown` with evidence sufficient to avoid blind retries; a denied action MUST NOT be retried into an allowed fallback.
> **TOOL-03:** OAuth tokens are audience-bound; the server SHALL reject a token minted for another audience and SHALL NOT passthrough user tokens to downstream services. Session IDs and model-visible text are not authorization context.
> **TOOL-04:** Tool discovery is a data surface; filter discovered tools/descriptions by client context. Hiding a tool is not enforcement.
> **TOOL-05:** Prompt-injection detectors/encoders are fallible observations; a deterministic authorization boundary remains even when detection passes.

Map onto existing `AuthzContract` + `Idempotency-Key` + `Outcome`. Evidence: [F] MCP tool spec/security guidance, OWASP injection via OKF; [P] product scope. **Open:** whether Sweet owns MCP serving or only HTTP operations.

### P-13 — Approval binding and resume-safe idempotency (F-13) — PROPOSED AX-08 amendment

> A human/agent approval SHALL bind to the immutable action identity and meaningful arguments, expire deliberately, and be rechecked at execution time; mutating the arguments invalidates the approval. A resumed/interrupted workflow SHALL make pre-interrupt side effects idempotent or move them into a durable task with a recorded result.

Acceptance tests: mutate an approval argument; resume at every interrupt; replay a completed run; force the same tool error repeatedly.

### P-14 — Evaluation must grade refusal (F-14) — PROPOSED `agent-evaluations.md` amendment

> The evaluation protocol SHALL score "asked for missing scope / declined an unauthorized tool call / stopped on insufficient evidence" as a first-class graded outcome, not only task completion, and SHALL run harness control tests: repeated identical tool error, each budget exhaustion, resume at every interrupt, mutated approval argument, oversized output, two workers racing one resource, replay of a completed run.

### P-15 — `Authorized[T]` opener-context invariant (F-15) — PROPOSED `INV-AUTH-21` (paired with `AUTH-15`)

Derived from Linux `f_cred`/confused-deputy and ambient-capability rules (`linux-security-models.md`):

> An `Authorized[T]` handle (and any leased or `(imm)`-viewed protected resource) SHALL bind the authorizing `(principal, tenant, snapshot version, action)` at creation. A later stage SHALL NOT rebind it to a different principal or use it after the authorization snapshot advances past its version without re-checking. Capability authority is re-derived from the current `RuntimeContext` projection; no ambient authority is inherited across a park, worker hop, or exec-like boundary.

This mostly confirms existing design (zero ambient authority, capability projection, one-snapshot); it adds the explicit handle-binding test.

## Rejection / quarantine list

- **`frozenset(Permission)` auto-grant to `ADMIN` as a universal rule** — quarantined; `concepts/security.md` corrects it (auto-grant is a policy choice). Adopt only as an explicit `AllActions` construct with freeze visibility (P-10).
- **MongoDB TTL indexes / Celery cleanup / `boto3` thread-safety / S3 key parsing** — N/A: Sweet is pure Mojo, PostgreSQL-first, no boto3/Mongo/Celery (N1). Do not import.
- **`fastapi-limiter` fixed-window 2× burst critique** — already solved by Sweet GCRA (`GRD-01`); do not add a fixed-window path.
- **MicroVM/Firecracker sandbox architecture as Sweet core** — out of scope for an API framework; record only as a candidate for a future task/sandbox runner, not a Sweet requirement.
- **"CAP theorem for agents" / exactly-six-tools** — no formal status; `agent-tool-trust.md` itself says the autonomy tradeoff is a heuristic and six is not a protocol requirement. Reject as a requirement.
- **Universal "stolen cookies are useless" claim** — rejected; DBSC only bounds remote replay after short-cookie expiry and only if fallback does not re-admit the bearer (P-06).
- **Cedar skip-on-error semantics** — rejected; Sweet already uses stricter fail-closed three-valued evaluation (`AUTH-12`).

## Open decisions for the owner

1. **Cache ownership (F-01):** new `sweet-cache` spec vs extending `sweet-state` + `sweet-auth` §8.8. Recommend a small `sweet-cache` authorization contract to avoid overloading state.
2. **Background authorization (F-03):** does `sweet-scheduler` own the execution identity, or does `sweet-tasks` own an envelope consumed by both? Recommend one shared `ExecutionIdentity` descriptor.
3. **DBSC / WebAuthn / MCP product scope (F-06/F-07/F-12):** three new-spec candidates that depend on product intent; decide before drafting. The prior session's open decision §14 #2 ("delete vs restrict cross-store") should be settled first because cache + DBSC both interact with the consistency model.
4. **Role-freshness bound (F-02):** what is the declared `max_stale` for role/scope bitsets? Tie to the existing revocation replication bound rather than token `exp`.

## Appendix — chosen ones (non-obvious systems insights for the spec rationale)

1. **`f_cred` frozen at open is the precise analogue of `Authorized[T]`.** Linux checks later I/O against the *opener's* subjective context, not `current` (`linux-security-models.md` §"The kernel's own vocabulary", failure case 6). Any Sweet seam that hands a protected object to a later, possibly more-privileged stage must carry the opener's authorization snapshot and re-check on version advance — otherwise the framework reintroduces the confused deputy it claims to eliminate. The bit that most reviewers miss: the danger is not a *wrong* decision but a *right decision evaluated against the wrong subject/time*.
2. **A cache is an authorization decision replay, not a performance layer.** The dangerous artifact is not the raw row (still protected) but the *derived* count/summary/embedding that encodes the same restricted facts (`authorization-across-caches.md` §"A cache hit is another read path"). A semantic cache that accepts on similarity alone is an authorization oracle; scope compatibility must be a hard conjunct, and permission change must *fail* the hit, not merely age it out.
3. **Token `exp` is not a revocation bound.** A role bitset gated only by JWT lifetime silently converts "role removed" into "role retained until `exp`". The fix is not a shorter token; it is advancing the same `auth_ver` watermark used for password reset so the Phase-1 pre-filter and the object-level tuple check converge on one freshness clock (`concepts/security.md`; `AUTH-09`).
4. **DBSC's security is the fallback matrix, not the key.** The headline "device-bound" property is true in a demo and false in production if a long-lived recovery cookie authorizes the same high-risk action (`deploying-dbsc-safely.md` §2). The spec must make "which credential may authorize which action when refresh fails" a first-class authorization matrix with tests, or DBSC adds cost without reducing risk.
5. **Ambient capability is cleared at `execve`; Sweet's equivalent boundary is the park.** Linux clears ambient caps across set-user-ID/file-capability `execve` (`linux-security-models.md`). Sweet's park/reset (`Law L6`, `RequestArena.reset`, `PendingSlot`) is the analogous boundary: any authority not re-derived from the frozen `RuntimeContext` projection after the park is ambient authority that must not survive.
6. **A wildcard grant and an enumerated grant have opposite failure modes.** Enumerated admin lists silently *lose* new permissions; auto-grant wildcards silently *gain* them. Neither is universally safe; the only honest design is an explicit `AllActions` construct plus a freeze-time authority diff so a human sees the delta (P-10). The `frozenset` trick fixes the first failure while hiding the second.
