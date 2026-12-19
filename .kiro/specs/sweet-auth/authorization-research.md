# Authorization Research: Porting Ideas, Not Products

**Evidence only.** [Requirements](requirements.md) govern this package. Research synthesis feeding `sweet-auth` requirements `AUTH-11`..`AUTH-18` and design §5..§12.
**Scope:** Authorization models and enforcement mechanisms worth porting into Sweet's pure-Mojo `sweet-auth` package. Authentication primitives (passwords, JWT/JWKS, OAuth2/OIDC, PASETO, sessions, revocation) remain owned by `AUTH-01`..`AUTH-10`.
**Constraint:** Sweet Constitution N1 and `AUTH-10` require a pure-Mojo implementation with no linked foreign runtime. External authorization services are allowed only as optional HTTP adapters behind the `Authorizer` trait.

---

## 1. Method

We compare products with mature authorization designs — Casbin, OpenFGA/Zanzibar, OPA, Cedar, Cerbos, Permify, Oso, and Better Auth — against the actual endpoints Sweet applications expose:

1. **Object-level check:** "May this principal perform this action on this resource now?"
2. **Collection filter:** "Which resources of this type may this principal see?" — the question every list endpoint, count, export, and stream must answer without N+1 checks.
3. **Consistency:** "Was this decision evaluated against the same authorization state as the object data?" — the revoke/grant race known as the *new enemy problem*.
4. **Policy lifecycle:** compile-time policy declarations, runtime relationship tuples, tenant scoping, and safe reload.
5. **Failure semantics:** default deny, explicit deny precedence, evaluation errors, budget exhaustion, and backend outages.

The output is one typed authorization core with compiled policy, swappable storage/PDP adapters, and a framework-enforced object-level seam. No product is embedded or reimplemented wholesale. Casdoor is out of scope; Better Auth is an ergonomics reference, not an IdP to port.

---

## 2. Source Systems

### 2.1 Casbin

- Casbin's PERM model separates request, policy, effect, and matcher definitions; models can combine ACL, RBAC, RBAC with domains, ABAC, ReBAC, and deny-override effects. Role assignments can have domains, and role constraints (separation of duties, cardinality) can reject invalid grouping changes.
- **Add:** declarative schema vocabulary (`request`, `policy`, role hierarchy, domain/tenant scope), explicit effect algebra, and the ability to compose RBAC/ReBAC/ABAC in one model. Role and permission declarations are a convenient authoring sugar.
- **Do not add:** per-request evaluation of matcher source strings, stringly typed subjects without compile-time type restrictions, or a policy language whose operators run arbitrary code. Both make policy errors runtime failures and add parsing/allocation cost to every check.
- **Sweet translation:** roles, domains, and `{ resource: [actions] }` statements lower to typed relations and permissions at `AppPlan.freeze()`. Effect algebra is fixed to **default deny + explicit deny overrides allow**; priority effects and custom effects are deliberately not part of the first core.

### 2.2 OpenFGA and Google Zanzibar

- OpenFGA models types, relations, direct and implied relationships, usersets (for example `team:product#member`), and optional conditional tuples. Its check queries answer whether a relationship exists; list queries enumerate related objects. It also supports request-scoped contextual tuples and per-query consistency modes that trade latency for freshness. OpenFGA's documentation and issue tracker note that Zanzibar-style `zookie` consistency tokens are future work, so an adapter must treat token support as a capability, not an assumption.
- Zanzibar's new-enemy scenario is the key consistency lesson: a principal removed from a group can still see a newly added document if the check uses a stale ACL snapshot while the document read uses a newer state.
- **Add:** relationship tuples, usersets, computed relations, type restrictions, and a consistency token/version model that can express "at least as fresh as this write." Contextual tuples are useful for what-if checks and tests but should not be a hidden per-request tuple injection path.
- **Do not add:** a mandatory remote service in the default path, string-encoded object IDs as the internal key, or `list_objects` as the only collection mechanism. Returning a set of IDs scales poorly for large collections and forces a second query; Sweet prefers an authorization filter pushed into the query.
- **Sweet translation:** the core is a relationship graph with typed IDs and rewrite rules. Snapshot versions are first-class and mandatory for cross-store consistency.

### 2.3 OPA (Rego partial evaluation and SQL filters)

- OPA can partially evaluate policy with unknown inputs: values known from the principal/context are folded away, and residual conditions over unknown resource data are returned. Its SQL filtering flow converts those residual conditions into a `WHERE` clause; unconditional allow and unconditional deny are explicit results.
- **Add:** partial evaluation as the model for `filter()`. Known subject/context values become constants at plan time; resource attributes remain symbolic leaves in a closed AST that a SQL compiler turns into bound parameters.
- **Do not add:** a general-purpose policy language in the hot path, non-deterministic built-ins (`http.send` and equivalents), remote-supplied raw SQL strings, or treating a server's returned SQL text as trusted. Remote PDP filter output is validated against Sweet's canonical typed `FilterExpr` wire schema and `FieldCatalog` (or returns `Unsupported`).
- **Sweet translation:** the filter compiler returns `Exact` or conservative `Superset` plans. It never returns a plan that drops an allowed row; any superset must be post-checked before rows leave the framework.

### 2.4 Cedar

- Cedar expresses a request as principal, action, resource, and context (PARC), validates policies against a schema, and combines policies with three rules: explicit forbid overrides permit, default is deny, and satisfied permits allow. Cedar also exposes determining policies and error diagnostics.
- **Add:** PARC vocabulary, static schema validation, explicit deny as a guardrail separate from grants, deterministic diagnostics, and the discipline of keeping policy structure declarative and bounded.
- **Diverge deliberately:** Cedar skips a policy whose evaluation errors. Sweet cannot let an errored deny rule silently disappear: an indeterminate deny guard blocks, and an indeterminate grant never grants. This is stricter fail-closed behavior than Cedar's skip-on-error and matches `INV-AUTH-5` for authentication. Diagnostics still identify the errored rule for operators, but the client sees only a generic refusal.
- **Sweet translation:** the evaluator uses three-valued truth (`True`, `False`, `Indeterminate`). Deny rules are separate guards, not just negated permissions.

### 2.5 Cerbos

- Cerbos exposes `PlanResources`, returning `ALWAYS_ALLOWED`, `ALWAYS_DENIED`, or `CONDITIONAL` with a condition AST. Conditions that depend only on principal attributes are resolved immediately; resource-dependent conditions remain in the AST for an adapter to translate into a database query. Reference adapters exist for Prisma, Drizzle, SQLAlchemy, and others. Its API also exposes `CheckResources` for individual resources.
- **Add:** the three-outcome filter plan, partial evaluation of principal-only conditions, a typed condition AST with a bounded operator set, and the explicit warning to push filters into the query rather than check each row.
- **Do not add:** one network round trip per checked row, vendor-specific raw query objects in the core, or a requirement that an external PDP be deployed before authorization works.
- **Sweet translation:** `AlwaysAllow`, `AlwaysDeny`, `Conditional { expr, completeness }`, and `Unsupported` are Sweet's `FilterPlan` variants. The same `FilterExpr` can be evaluated in-process or compiled to parameterized SQL.

### 2.6 Better Auth (ergonomics reference only)

- Better Auth's access control is built from a statement object mapping each resource to its actions, roles created from those statements, and `hasPermission` API checks. Organization roles (`owner`, `admin`, `member`), invitations, and membership are first-class, and its docs bound a permission check to at most 64 distinct roles, 64 resources, and 256 actions. Client-side `checkRolePermission` explicitly does not include dynamic roles, so the server API remains authoritative.
- **Add:** friendly `{ resource: [actions] }` declarations that lower to the core, organization/tenant roles as scoped relations, session-first identity flow, and hard per-check resource/action bounds. The client may display capability hints, but no server authorization decision is ever delegated to client code.
- **Do not add:** JavaScript plugin architecture, admin UI, a full identity provider, or JWT role claims as the authoritative source for dynamic object grants. Token role claims may gate coarse route capabilities (existing `AUTH-06`), while versioned relationship tuples remain authoritative for object-level decisions.

### 2.7 Permify

- Permify uses a schema DSL of entities, relations, and actions/permissions expressed as relation expressions (`or`, `and`, `not`), with relationship tuples and optional attributes. `Check` answers object-level questions; `LookupEntity`/streaming answers "which resources can this subject act on?" and returns entity IDs; snap tokens carry consistency; `Watch` broadcasts tuple changes (gRPC/PostgreSQL `track_commit_timestamp`); tenant ID is mandatory on API calls.
- **Add:** the entity/relation/action vocabulary, multi-tenant scoping, snap-token consistency, change-watch as a cache-invalidation signal, and check/lookup as separate operations. Attributes reinforce the ABAC leaf model.
- **Do not add:** lookup-as-ID-list as the only collection path, a mandatory external service, or treating an opaque snap token as SQL-queryable unless the engine exposes a bounded filter plan.
- **Sweet translation:** Permify-style actions lower to the same relations/permissions; `LookupEntity` corresponds to a future remote `filter()` capability, not an in-process row loop. Watch becomes snapshot version advance, never a mutable shared map.

### 2.8 Oso and Polar

- Oso models actors, resources, permissions, and roles in Polar, a declarative logic language. The OSS library's data filtering turns Polar constraints over unknown resources into a `DataFilter` (root, relations, conditions, types) that application adapters translate to ORM/SQL; `authorized_query` returns the query so callers can add filters/sorts before execution. Oso Cloud offers centralized ID-list filtering and local filtering that returns SQL `WHERE` clauses.
- **Add:** permissions and roles as declarative resource blocks; the two list-filtering modes (centralized IDs vs local SQL predicate) as an explicit scaling trade-off; returning a query-shaped object rather than executing per-row checks; and the rule that all variables must be constrained to a searchable domain.
- **Do not add:** embedding a general logic language, arbitrary host-language fact callbacks, or remote-generated SQL executed as raw text in the hot path. Those violate the closed `FilterExpr` and N1 constraints.
- **Sweet translation:** `FilterExpr` is the bounded analogue of Oso's query constraint tree; `authorized_query` maps to a `BoundFilter` the framework composes with tenant/domain predicates. The centralized-ID mode remains an adapter fallback, never the default for large collections.

### 2.9 Python ecosystem observation

Python authorization libraries commonly split into Casbin-style model engines, Oso/Polar policies, OpenFGA/Permify SDKs, and FastAPI dependency guards. Dependency-level checks are ergonomic for route permission checks but become a BOLA/IDOR bug when each handler must remember to re-check the loaded object. Sweet keeps the friendly declaration style but makes the object-level check or list filter a freeze-time obligation in `OperationSpec`.

---

## 3. Decisions

- **D-1 — One authorization model, three styles.** ReBAC relation tuples plus rewrite rules are the primitive. RBAC is one-hop or multi-hop userset relations; ABAC is a compiled predicate evaluated over subject, resource, action, and context attributes. Roles and `{ resource: [actions] }` are authoring sugar lowered at freeze time.
- **D-2 — One compiled policy, no hot-path policy strings.** `AppPlan.freeze()` compiles relations, permissions, deny guards, and attribute predicates into immutable tables and bounded predicate programs. Per-request code never parses a matcher string, compiles a regex, or invokes arbitrary policy code.
- **D-3 — Default deny, deny overrides allow, fail closed.** No matching grant denies. A matching deny blocks. Indeterminate evaluation never grants; an indeterminate deny guard never allows. Backend unavailability blocks and maps to a generic failure; it never returns resource data.
- **D-4 — Check and filter are both first-class.** `Authorizer.check()` answers single-resource and creation questions. `Authorizer.filter()` partially evaluates the same policy into a typed `FilterExpr` (including `FieldCatalog` virtual schema-backed relations) for collection queries. Filter plans are `Exact` or `Superset`; `Superset` rows require a bounded cursor-resumable post-check before release. A subset is always a correctness bug.
- **D-5 — One snapshot per request, with shared-DB MVCC and cross-store read-your-writes token support.** Every check, filter, and post-check in a request is pinned to one authorization snapshot version (sharing one core-pinned `REPEATABLE READ` `DbTxHandle` across async SQL parks in PostgreSQL without requiring extra `authz_token` columns on domain rows). Tuple writes return a commit-visible version token; separate-store single-row checks use `AtLeast(token)` and fail closed if the floor cannot be honored.
- **D-6 — Object-level enforcement is framework infrastructure.** Route-level role/scope bitsets are only coarse Phase-1 pre-filters (`0` body bytes read). Every operation that binds, creates, or returns a protected resource type declares an `AuthzContract` (`ObjectCheck`, `CreateCheck`, or `ListFilter`) evaluated after bounded Phase-2 body parsing; session-self operations declare `AuthzScope.SelfPrincipal`. `AppPlan.freeze()` rejects protected operations that omit a valid contract (`SW510`).
- **D-7 — Pure Mojo core; Phase-2 (`SW302`-gated) HTTP adapters for external PDPs.** The core and default local/SQL engines are pure Mojo. External engines (OpenFGA, Cerbos, OPA-compatible services) are optional Phase-2 HTTP adapters over `sweet-http-client`, with bounded timeouts, circuit breakers, and fail-closed behavior.
- **D-8 — No C FFI to libsodium or OpenSSL under current project rules.** The request to bind those libraries conflicts with N1 and `AUTH-10`, which require pure Mojo with zero foreign runtime dependencies. The authorization core does not need new cryptography; token verification already lives in `AUTH-01`..`AUTH-10`. A linked library would also bypass Sweet's constant-time and zeroization gates. External PDPs are reached over HTTP, never linked into the process. Revisit only if project governance amends N1.
- **D-9 — Typed IDs and closed values.** Object types, relation IDs, action IDs, resource fields, and predicate operators are interned and validated at freeze time. Predicate values come from the closed set used by the schema; there is no general expression evaluator, reflection, or I/O inside a predicate.
- **D-10 — Policy changes are explicit lifecycle events.** Static policy/schema changes require a new frozen plan (and restart/reload). Runtime grants are versioned tuple writes with audit events. Casbin-style watchers become snapshot invalidation/version advance, not mutable shared maps on reactor cores.

---

## 4. Open Questions / Deferred

- Role-assignment invariants inspired by Casbin (separation of duties, role cardinality) are a tuple-write validation layer. Deferred until the core and storage adapters exist; if added, they validate writes and do not run per check.
- Contextual (request-scoped) tuples: useful for tests/what-if, but hidden per-request tuples complicate caching and consistency. Defer, and if added expose as an explicit query-scoped overlay with no persistence.
- Priority effects and custom effect expressions: omitted from the first core to keep the algebra small and compositional. Only default-deny/deny-overrides is normative.
- SQL dialect coverage: the compiler boundary is generic, with PostgreSQL-first implementation. Other dialects must prove soundness against the same `FilterExpr` contract.
- Remote PDP consistency tokens: adapter capability, not a core assumption. Adapters that cannot honor `AtLeast(token)` return `Unavailable`/`Indeterminate` rather than guessing freshness.
- Authorization model storage ownership: local and SQL adapters own tuple schemas; a remote PDP owns its own store. Applications must not dual-write two authoritative stores without an explicit migration/adapter design.

---

## 5. Sources

Accessed 2026-12-15.

- Casbin — How It Works: https://casbin.apache.org/docs/how-it-works/
- Casbin — Model Syntax (effects, RBAC, constraints, matchers): https://casbin.apache.org/docs/syntax-for-models/
- Casbin — Access Control Models index: https://casbin.apache.org/docs/category/access-control-models/
- Casbin — RBAC vs. RBAC96 (domains): https://casbin.apache.org/docs/rbac-96/
- OpenFGA — Concepts (types, tuples, usersets, checks, contextual tuples): https://openfga.dev/docs/concepts
- OpenFGA — Query Consistency Modes: https://openfga.dev/docs/interacting/consistency
- OpenFGA — New-enemy/zookie discussion: https://github.com/openfga/openfga/issues/1777
- Google Zanzibar paper: https://storage.googleapis.com/pub-tools-public-publication-data/pdf/0749e1e54ded70f54e1f646cd440a5a523c69164.pdf
- OPA — Evaluating a Data Filter Policy (partial evaluation): https://www.openpolicyagent.org/docs/filtering/partial-evaluation
- OPA — SQL Data Filtering tutorial: https://www.openpolicyagent.org/docs/filtering/tutorial-sql-filtering
- OPA — REST API Compile/partial evaluation: https://www.openpolicyagent.org/docs/rest-api.md
- Cedar — How Cedar authorization works: https://docs.cedarpolicy.com/auth/authorization.html
- Cerbos — Filtering resources by permission (`PlanResources`): https://docs.cerbos.dev/cerbos/latest/recipes/filtering-resources.html
- Cerbos — API (plan result kinds and AST): https://docs.cerbos.dev/cerbos/latest/api/index.html
- Cerbos — Query plan adapters: https://docs.cerbos.dev/cerbos/latest/recipes/query-plan-adapters/index.html
- Permify — Documentation: https://docs.permify.co/
- Permify — Lookup Entity (data filtering): https://docs.permify.co/api-reference/permission/lookup-entity
- Permify — Multi-tenancy: https://docs.permify.co/use-cases/multi-tenancy
- Permify — Snap tokens: https://docs.permify.co/operations/snap-tokens
- Oso — List filtering (centralized IDs vs local SQL): https://www.osohq.com/docs/develop/enforce/list-filtering
- Oso — Resource blocks (actor/resource, permissions, roles, relations): https://www.osohq.com/docs/reference/polar/resource-blocks
- Oso — Polar policy overview: https://www.osohq.com/docs/develop/policies/overview
- Better Auth — Admin access control: https://better-auth.com/docs/plugins/admin
- Better Auth — Organization roles and permissions: https://better-auth.com/docs/plugins/organization
