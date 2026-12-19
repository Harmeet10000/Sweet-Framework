# Requirements: Sweet Plugin System (`sweet-plugins`)

**Status:** Normative design target; implementation is held by [S1](../sweet-api-framework/mojo-stability.md) and [N1](../sweet-api-framework/native-migration.md).
**Scope:** Freeze-time, capability-isolated plugin composition combining Fastify's scoped encapsulation & `avvio` boot DAG with VS Code's declarative contribution manifest & narrow API facade, lowered into `CanonicalOpIR` and erased into zero-overhead `.rodata` tables at `AppPlan.freeze()`.
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md); [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md); [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Master Requirements Req 14 / DR-13](../sweet-api-framework/requirements.md); [Sweet Lifecycle](../sweet-lifecycle/requirements.md); [Sweet Guard](../sweet-guard/design.md); [Sweet Auth](../sweet-auth/design.md); [Diagnostic Catalog](../sweet-agent-experience/diagnostic-catalog.md).
**Design-study anchors:** Fastify (`avvio` DAG, `override` encapsulation, `fastify-plugin` `skip-override`, scoped error handlers) and VS Code (`package.json` `contributes` declarative manifest, narrow capability facade, `Disposable` structured teardown).

---

## 1. Purpose, Decisions & What the Plugin System Is Used For

Sweet's plugin system turns every reusable framework battery, infrastructure client, and application domain vertical slice into a **build/init-phase composition unit** (DR-13) that lowers directly into `CanonicalOpIR` (`SSOT-1`) with **zero runtime plugin overhead**.

### 1.1 Adopt vs. Reject Decisions (Fastify + VS Code -> Sweet)

| Mechanism | Source | Decision | Rationale |
|---|---|---|---|
| **Declarative `PluginManifest` (data before code)** | VS Code (`contributes`) | **ADOPT** | Routes, schemas, provided/required ports, `@secret`-redacted config schemas, and error mappers lower into inert `CanonicalOpIR` data (`SSOT-1`) — enabling offline `sweet plugins graph`, OpenAPI 3.1, and `AppPlan.freeze()` without executing plugin runtime code or booting a server. |
| **Static Subtree Scoping + Narrow Port Export** | Fastify (`override` + `fastify-plugin`) | **ADOPT (freeze-time tree, WITHOUT `fastify-plugin` accidental hook bleed)** | `AppPlan.freeze()` models scopes as a static `ScopeNode` tree: `app.mount(prefix, plugin)` (`Encapsulated`) confines routes, prefix, middleware, `defer_hooks`, error mappers, and private ports strictly to its subtree; `app.use(plugin)` (`Exported`) exports **only** declared `provides_ports` by default, rejecting undeclared parent middleware, error-mapper, `defer_hook`, or perimeter mutations (`SW105`) and forbidding routes on `Exported` plugins. |
| **Deterministic Topological Waves & Per-Core LIFO Unwind** | Fastify (`avvio`) + VS Code (`Disposable`) + Seastar `sharded` | **ADOPT** | Lowers into `sweet-lifecycle` startup waves tie-broken by `(wave_index ASC, plugin_id ASC)` and reverse teardown `(wave_index DESC, plugin_id DESC)` within `GracefulShutdownBudgets.services_ms`, including intra-wave per-core `0..c-1` unwind on owning worker cores (`INV-M3`) if core `c` fails during boot. |
| **Capability-Masked Registration Builder (`PluginScope`)** | VS Code (`vscode` facade) | **ADOPT** | Plugins register through a narrow `PluginScope` restricted to their declared manifest; they cannot mutate global router state, escape their mount prefix via `"."`/`".."`, strip inherited security guards (`SW206`), shadow `sealed` security ports (`SW103`), omit `AuthzContract` (`SW510`), or read undeclared ports (`SW105`). |
| **Runtime Encapsulation Contexts (`Object.create`)** | Fastify | **REJECT (DR-13)** | Runtime prototype chains and per-request context cloning violate zero-overhead `.rodata` dispatch. |
| **Runtime `register()` / Dynamic Hot-Loading** | Fastify / VS Code | **REJECT** | Violates `AppPlan.freeze()`, `.rodata` immutability, and `INV-M8` startup memory budgeting. `SIGHUP` reload runs full clean `stopping -> stopped` teardown followed by a fresh `AppPlan.freeze()` boot path. |
| **Out-of-Process RPC `ExtensionHost`** | VS Code | **REJECT for V1 Core (Optional V2 for Untrusted Plugins)** | IPC serialization breaks the 10 µs/req `[design]` hot-path budget; V1 plugins compile statically into pure Mojo (`0 ns` overhead, zero dynamic trait existentials under S1). |

### 1.2 What End Users Can Build With `sweet-plugins`
1. **Domain / Feature Vertical Slices (`app.mount("/billing", BillingPlugin())`):** Self-contained feature modules owning their confined route prefix, typed schemas, domain error mapper, and private middleware without leaking into `/users` or `/public`.
2. **Infrastructure & Stateful Capabilities (`app.use(PgPlugin(cfg))`):** Reusable DB pools, Redis/HTTP clients, schedulers, and auth providers that export typed `PortId`s (`PG_POOL_PORT`, `AUTH_PORT`) and materialize core-private `!Send` instances on each worker core via `sweet-lifecycle`.
3. **Cross-Cutting Perimeter Bundles (`app.use(ApiPerimeterPlugin(cfg))`):** Composable security presets (CORS, GCRA rate limiting, CSRF, security headers, idempotency) explicitly declaring `exports_perimeter = True` and lowered into the fixed **8-phase** [operation-ir.md](../sweet-api-framework/operation-ir.md) (§3.3.1) / [sweet-guard](../sweet-guard/design.md) (§1) pipeline.
4. **Multi-Version & Multi-Tenant APIs:** Mount `/v1` and `/v2` (or reusable vertical slices with explicit `namespace="v1.billing"` / `namespace="v2.billing"` `op_id` qualification) side-by-side with independent schemas, deprecations, and error mappers and zero cross-subtree interference or `SW203` `op_id` collision.
5. **Admin, Observability & Audit Surfaces:** Mount internal-only `/_sweet/admin` (`INV-GRD-9`) or attach `AuditPlugin` (`exports_defer_hooks = True`) contributing `OUT-6` infallible, non-parking `defer_hooks` whose `required_ports` participate in the total capability and `replay_safe` (`SW208`) closure.
6. **Swappable Test Doubles:** Swap `app.use(PgPlugin(prod_cfg))` for `app.use(InMemoryPgPlugin(), allow_override=[PG_POOL_PORT])` at the composition root with zero handler changes because handlers depend strictly on `PG_POOL_PORT`.

---

## 2. Cockburn Use Cases

### UC-PLG-01 — Mounting an Encapsulated Feature Plugin (`app.mount`)
- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Application developer
- **Preconditions:** Parent `AppPlan` has inherited security guards (`Auth`, `TenantScope`, `Csrf`), `AuthPolicy.Strict`, and a global error mapper; `AdminPlugin` (`scope = Encapsulated`) declares routes, `AdminOnlyGuard`, `AuthzScope.Protected(AuthzContract)`, and `AdminErrorMapper`.
- **Minimal Guarantees:** `AdminPlugin`'s routes are strictly confined under `/admin` (relative `"."`/`".."` segments and encoded-slash escapes fail freeze); its guards, middleware, `defer_hooks`, private ports, and `AdminErrorMapper` apply **only** to `/admin/**` and never leak to sibling `/public/**`; `AdminPlugin` cannot silently strip parent security guards (`SW206`), shadow sealed `AUTH_PORT`/`AUTHORIZER_PORT` (`SW103`), or omit `AuthzContract` on protected resource types (`SW510`); normalized route, capture-name, or `op_id` collisions fail `AppPlan.freeze()` (`SW203`).
- **Success End Condition:** `AppPlan.freeze()` flattens `/admin/**` into the `.rodata` MPH/flat-radix router with pre-bound 8-phase `OperationSpec` descriptors and `0 ns` runtime plugin indirection.

### UC-PLG-02 — Registering a Shared Capability / Service Plugin (`app.use`)
- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Application or library author
- **Preconditions:** `PgPlugin` declares `scope = Exported`, `provides_ports = [PG_POOL_PORT]`, `requires_ports = [SETTINGS_PORT]`, `has_service = True`, `idempotent = True`, and `config_schema_id` (with DSN/password marked `@secret`).
- **Minimal Guarantees:** `PgPlugin` exports **only** `PG_POOL_PORT` to the enclosing `ScopeNode` and is rejected with `SW105` if it attempts to register routes or undeclared middleware/error mappers; `AppPlan.freeze()` rejects missing `SETTINGS_PORT` (`SW101`), dependency cycles (`SW102`), or conflicting duplicate `PG_POOL_PORT` / diamond registrations with differing config digests (`SW103`) before opening any socket; `sweet-lifecycle` starts `SETTINGS_PORT` before `PgPlugin`, stops them in reverse `(wave_index DESC, plugin_id DESC)` order within `services_ms`, and if `start_worker` fails on core `c`, unwinds already-started cores `c-1..0` on their owning cores (`INV-M3`) plus `stop_process` and prior waves `k-1..0`.
- **Success End Condition:** Sibling and descendant plugins in the enclosing `ScopeNode` declare `PG_POOL_PORT` in `requires_ports` (regardless of lexical `app.use` order within that scope) and receive a core-private `!Send` handle at `Runtime.start()`.

### UC-PLG-03 — Offline Plugin Graph Inspection (AX & Human DX)
- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Developer or coding agent running `sweet plugins graph --json` / `--format mermaid`
- **Preconditions:** Application declares its plugins via `AppPlan`.
- **Minimal Guarantees:** Zero plugin `Service.init` / `start_worker` code executes; zero sockets bind; zero DB/network connections open; zero live `@secret` environment values are required or emitted (`"[REDACTED]"`, `SW205`).
- **Success End Condition:** Projects deterministic plugin DAG, `ScopeNode` tree, exported/imported ports, normalized route prefixes, error-mapper resolution chain, `INV-M8` memory budget breakdown, and `(wave_index, plugin_id)` startup/teardown order directly from `CanonicalOpIR` (`SSOT-1`).

### UC-PLG-04 — Swapping a Production Plugin for a Test Double
- **Goal Level:** User-Goal, Sea-Level
- **Primary Actor:** Developer running deterministic tests
- **Preconditions:** Application routes depend on non-sealed `PAYMENT_PORT` provided by `StripePlugin`.
- **Minimal Guarantees:** Replacing `StripePlugin` (or calling `app.use(FakePaymentPlugin(), allow_override=[PAYMENT_PORT])` at the root `AppPlan`) satisfies identical `CanonicalOpIR` port contracts without modifying a single route or middleware, while child/third-party plugins cannot unilaterally self-authorize port overrides in their own manifests (`SW103`).
- **Success End Condition:** Full `AppPlan.freeze()` and test execution run deterministically with `TestClock` and `TestRandom`.

---

## 3. EARS Requirements (`PLG-01`..`PLG-10`)

1. **PLG-01 (Build/Init-Phase Only & `SSOT-1` — DR-13):** A plugin SHALL execute registration logic exclusively during `AppPlan` construction / `AppPlan.freeze()` and service lifecycle logic exclusively via `sweet-lifecycle` (`init`/`start_worker`/`stop_worker`/`stop_process`). All plugin contributions SHALL lower into `CanonicalOpIR` (`SSOT-1`), and no plugin object or scope tree SHALL exist or execute on the request hot path.
2. **PLG-02 (Two Explicit Registration Shapes & Export Confinement):** THE framework SHALL expose `app.mount(prefix, plugin, namespace=...)` (requiring `PluginScopeKind.Encapsulated` in a child `ScopeNode`) and `app.use(plugin, allow_override=...)` (requiring `PluginScopeKind.Exported` in the current `ScopeNode`). An `Exported` plugin SHALL export **only** its declared `provides_ports` unless its `PluginManifest` explicitly sets `exports_middleware`, `exports_error_mappers`, `exports_defer_hooks`, or `exports_perimeter`; `Exported` plugins SHALL NOT register routes, and any undeclared registration or `mount`/`use` kind mismatch SHALL fail `AppPlan.freeze()` with `SW105`.
3. **PLG-03 (Strict Prefix Confinement & Zero Sibling Bleed):** Every `mount(prefix, ...)` and `scope.route(method, sub_path, ...)` pattern SHALL undergo strict segment validation forbidding `"."`, `".."`, empty interior segments (`"//"`), query/fragment bytes, NUL/control/backslash bytes, and percent-encoded path separators (`%2f`/`%5c`/`%00`), making route registration outside the owning `ScopeNode`'s normalized prefix unrepresentable. Trailing-slash normalization, duplicate route shapes, duplicate capture parameter names across nested mounts, and duplicate qualified `op_id`s SHALL fail `AppPlan.freeze()` with `SW203`; merged flat-radix node counts `> 65,535` or `max_head_bytes > 65,535` SHALL fail with `SW209`. Routes, `inner_middleware_ids`, `defer_hooks`, private ports, and scoped error mappers in an `Encapsulated` `ScopeNode` SHALL NEVER leak upward to parents or sideways to siblings.
4. **PLG-04 (Inherited Security Guard, Sealed Security Ports & `AuthzContract` Protection):** Child `ScopeNode`s SHALL inherit all parent security guards (`Auth`, `TenantScope`, `Csrf`, route-bound `Guard` policies) and `AuthPolicy.Strict` (`SW507`). Stripping an inherited security guard via `guard_mode = Standalone` without explicit `public_unauthenticated = True` SHALL fail `AppPlan.freeze()` with `SW206`. Inherited `sealed` security ports (`AUTH_PORT`, `AUTHORIZER_PORT`, `REVOCATION_PORT`, `CSRF_PORT`, `RATE_LIMITER_PORT`) SHALL NEVER be shadowed or overridden in child `ScopeNode`s (`SW103`). Every plugin route touching a protected resource type SHALL satisfy `sweet-auth` freeze checks (`SW504`–`SW507`, `SW510`–`SW512`).
5. **PLG-05 (Scoped Error-Mapper Inheritance & `OUT-6` `defer_hooks` Closure):** Error-mapper resolution for any declared `Fail(E)` tag (including plugin middleware and extractor failures) SHALL walk strictly innermost-to-outermost (`route-local -> enclosing plugin ScopeNode(s) -> root global mapper`). Unmapped tags SHALL fail `AppPlan.freeze()` with `SW201`, and `Outcome::Abort` SHALL never be intercepted by plugin error mappers. Plugin-contributed `defer_hooks` SHALL obey `OUT-6` (infallible, non-parking `SyncFast`, abort-preserving), and both plugin middleware and `defer_hooks` SHALL contribute their `required_ports` to the operation's total capability and `replay_safe` (`SW208`) freeze closure.
6. **PLG-06 (Deterministic Port DAG, Diamond Deduplication & Lifetime Isolation):** Within any `ScopeNode`, exported sibling ports SHALL be visible declaratively regardless of lexical `app.use` order. `AppPlan.freeze()` SHALL validate all `requires_ports` / `provides_ports` / `depends_on_plugins` edges and emit `SW101` (missing or encapsulated out-of-scope port), `SW102` (cycle), `SW103` (duplicate port without root call-site `allow_override`, or diamond registration of an `idempotent` plugin with differing `(major_version, config_digest)`), `SW104` (worker `Service` capturing request/session borrow), `SW105` (undeclared port or ambient authority), `SW106`/`SW210` (non-`ParkSafe` or unbudgeted `> 256 B` parked plugin middleware state), and `SW303` (unauthorized cross-plugin internal import).
7. **PLG-07 (Canonical 8-Phase Pipeline & Root-Only Pre-Router Perimeter):** Plugins registering perimeter policies (`sweet-guard`) or Phase-7 `inner_middleware_ids` SHALL compose strictly into the canonical **8-phase** request pipeline defined in [operation-ir.md](../sweet-api-framework/operation-ir.md) (§3.3.1) and [sweet-guard](../sweet-guard/design.md) (§1). Pre-router listener concerns (Stage 1 `TrustedProxy` / `PROXY v2` and Stage 2 IP CIDR/volumetric shields) SHALL be configurable **only** on the root `AppPlan` (rejecting child `ScopeNode` overrides at freeze); route-bound perimeter policies (CORS, SecurityHeaders, CSRF, Principal/Route GCRA, Idempotency) SHALL allow at most one policy per concern per `ScopeNode`, and Phase-7 `inner_middleware_ids` duplicating perimeter stages SHALL fail `AppPlan.freeze()`.
8. **PLG-08 (Per-Core `!Send` Materialization, `INV-M8` Accounting & Bounded Readiness Bitset):** Every stateful `Service` plugin SHALL declare its `PluginMemoryBudget` (`process_static_bytes`, `per_core_bytes`, `shared_bytes`, `off_reactor_bytes`) so `AppPlan.freeze()` enforces `INV-M8` before binding any socket, assigns dense `service_ord` indices (`<= 256` stateful services per `AppPlan`, backed by a 4-word `Array[Atomic[UInt64], 4]` readiness bitset updated core-locally without cross-core `!Send` reads), and materializes core-private `!Send` worker instances post-`sched_setaffinity`.
9. **PLG-09 (Deterministic Reverse-Wave Lifecycle & Per-Core Partial-Start Unwind):** `Service` plugins SHALL start in deterministic `(wave_index ASC, plugin_id ASC)` order (capped by `MAX_BOOTSTRAP_ATTEMPTS = 5`) and stop in strict reverse `(wave_index DESC, plugin_id DESC)` order within `GracefulShutdownBudgets.services_ms` (infallible force-abort + metric on budget expiry; never `raises`). If `Service` `S_j` in wave `k` fails `start_worker` on core `c`, lifecycle SHALL unwind `S_j.stop_worker` on already-started cores `c-1..0` **on their owning worker cores** (`INV-M3`), then `S_j.stop_process()`, then earlier started services `S_{j-1}..S_1` in wave `k`, and finally waves `k-1..0` before exiting non-zero pre-socket.
10. **PLG-10 (Offline `CanonicalOpIR` Introspection, `@secret` Redaction & Pure-Mojo S1/N1):** Every plugin SHALL expose an inert `PluginManifest` and optional `config_schema_id` whose `@secret` fields obey `Secret[T]` / `MADV_DONTDUMP` constant-time and redaction rules (`SW205`, unconditionally emitting `"[REDACTED]"` in `sweet plugins graph --json`, `/status`, logs, errors, and crash dumps), and SHALL obey `SW301`/`SW302` (pure-Mojo runtime under N1 and S1 feature-admission hold).

## PLG-11 · Substitutes used for release claims

At composition, name the port, promised semantics and deviations of each substitute.
Exercise the same observable cases on the substitute and production adapter in isolation.
Cover cancellation, partial iteration cleanup, rollback, duplicate delivery and version
conflicts where the port exposes them. A sealed platform boundary needs recorded fault
inputs or an isolated real integration, never a production override. A queue that cannot
redeliver cannot establish consumer deduplication. A substitute that commits immediately
cannot establish rollback. Scope every claim to the semantics actually shared.

## Architectural review

### Frozen scope (PLG-01–PLG-07, PLG-10)

- **Identity** — The scope path and declared exports determine route and port resolution across inspection and execution.
- **Authority** — Registration ends at freeze. Check inherited guards, sealed ports and export visibility when resolving each child.
- **Ownership** — The builder owns mutable declarations. The frozen plan retains resolved bindings and redacted inspection metadata.
- **Lifetime** — Discard builder scratch after the plan owns its data. Keep plan bindings through the last dependent request and deferred hook.
- **Evidence (hypothetical counterexample)** — After a sibling registers a mapper, a deferred error hook resolves that sibling's private mapper.

### Service instances (PLG-08, PLG-09)

- **Identity** — Plugin ID and wave fix service order. Each successful worker start belongs to a particular core.
- **Authority** — Lifecycle records successful starts and checks that set before unwinding a partial boot.
- **Ownership** — Each worker owns its local instance. Process state supports all started workers.
- **Lifetime** — On failure at core c stop cores c−1 through 0 on their owners before process stop. Finish or force-abort outstanding work before releasing dependencies in reverse order.
- **Evidence (hypothetical counterexample)** — A failure on core 2 closes process state while core 1 still uses it in stop_worker.
