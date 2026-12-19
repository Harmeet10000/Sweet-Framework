# Design: Sweet Plugin System (`sweet-plugins`)

[Architectural review](requirements.md#architectural-review)

**Status:** Normative architecture target; implementation is held by [S1](../sweet-api-framework/mojo-stability.md) and [N1](../sweet-api-framework/native-migration.md).
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`.
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md), [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Sweet Lifecycle](../sweet-lifecycle/design.md), [Sweet Guard](../sweet-guard/design.md), [Sweet Auth](../sweet-auth/design.md), [Sweet Memory](../sweet-memory/design.md), [Diagnostic Catalog](../sweet-agent-experience/diagnostic-catalog.md), and [requirements](requirements.md).

---

## 1. Architecture at a Glance: Freeze-Time Tree -> `CanonicalOpIR` -> `.rodata`

Fastify achieves encapsulation via runtime JS prototype chains (`Object.create(this)`), while `fastify-plugin` (`skip-override`) accidentally leaks internal hooks and error handlers into the parent scope. VS Code achieves offline discoverability via declarative `package.json` `contributes`. **Sweet fuses declarative manifests with strict subtree isolation at `AppPlan.freeze()`, lowers everything into `CanonicalOpIR` (`SSOT-1`), and erases the plugin layer completely before the first packet arrives:**

```text
  Authoring Layer (Pure Mojo — Parametric Static Composition, Zero Trait Objects)
    app.use(PgPlugin(cfg.pg))               # Exported: promotes PG_POOL_PORT only
    app.use(AuthPlugin(cfg.auth))           # Exported: promotes sealed AUTH_PORT
    app.use(ApiPerimeterPlugin(cfg.guard))  # Exported: explicit exports_perimeter=True
    app.mount("/billing", BillingPlugin())  # Encapsulated ScopeNode (/billing/** only)
    app.mount("/admin", AdminPlugin())      # Encapsulated ScopeNode (0 bleed to /billing)
           │
           ▼  AppPlan.freeze() (Build / Boot — Inert, Zero Sockets, Zero Live DB)
  ┌──────────────────────────────────────────────────────────────────────────────────┐
  │ 1. Build static ScopeNode tree + PluginManifest table (dense plugin_id: UInt16)  │
  │ 2. Enforce mount/use kind & Exported surface gates (0 routes on use) [SW105]     │
  │ 3. Coalesce idempotent diamonds by (name, major, ct_eq(cfg_digest)) & resolve    │
  │    declarative ScopeNode ports + sealed security port protection [SW101..105]    │
  │ 4. Validate segment-confined prefixes (reject "."/".."/"//"/%2f), qualified      │
  │    op_id namespaces, nested capture names & UInt16 radix bounds [SW203, SW209]   │
  │ 5. Enforce root-only Stage-1 TrustedProxy/IP shield, inherited guards [SW206],   │
  │    AuthPolicy.Strict [SW507], AuthzContract [SW504..507, SW510..512], OUT-6      │
  │    SyncFast defer_hooks & total stage port closure [SW106, SW208, SW210]         │
  │ 6. Bind route -> ScopeNode* -> root error mappers [SW201], redact @secret        │
  │    PluginConfig [SW205], sum INV-M8 budgets & sort (wave_idx, plugin_id) waves   │
  │ 7. ERASE ScopeNode tree -> CanonicalOpIR -> flat .rodata MPH/16B-Radix +         │
  │    8-phase OperationSpecs (+ cold semantic-graph.v1.json provenance only)        │
  └──────────────────────────────────────────────────────────────────────────────────┘
           │
           ▼  Runtime.start() (Per-Core !Send Materialization & Two-Level LIFO Unwind)
    Worker Core 0..N-1:
      - Zero plugin objects or scope trees on the request path (0 B, 0 ns overhead)
      - Each core materializes !Send WorkerService instances post-sched_setaffinity
      - Core-c boot failure unwinds cores c-1..0 on owning cores (INV-M3) + waves k..0
```

---

## 2. End-User Experience (DX) — Honest S1-Held Authoring Surface

Under [S1](../sweet-api-framework/mojo-stability.md) and `STY-12`, plugins NEVER rely on un-admitted runtime trait existentials (`List[dyn Plugin]`), heap-boxed closures, or runtime reflection. `AppPlan.use[P]` and `AppPlan.mount[P]` are **parametric compile-time builder methods** that extract each concrete plugin's `MANIFEST` and record value descriptors (`OperationSpec`, `MiddlewareId`, `ErrorMapperId`, `ServiceFactoryId`) into dense index-addressed tables, lowering `Service` lifecycle calls into a closed static comptime switch per wave.

### 2.1 Feature / Domain Plugin (Encapsulated by Default — Fastify Pattern)
```mojo
# Illustrative pseudocode (S1-held; not admitted Mojo 1.3)
struct BillingPlugin:
    comptime MANIFEST = PluginManifest(
        name="billing",
        version="1.0.0",
        scope=PluginScopeKind.Encapsulated,
        requires_ports=[PG_POOL_PORT, AUTH_PORT],
        provides_ports=[],
    )

    def register(self, mut scope: PluginScope):
        # Confined strictly to /billing/**; never leaks to siblings.
        scope.add_error_mapper(billing_error_mapper)
        scope.add_middleware(BillingAuditMiddleware)
        scope.route(POST, "/charges", create_charge)
        scope.route(GET, "/invoices/{invoice_id}", get_invoice)
```

### 2.2 Capability / Service Plugin (Port-Only Export — Safe `fastify-plugin` Replacement)
```mojo
# Illustrative pseudocode (S1-held; not admitted Mojo 1.3)
struct PgPlugin:
    var cfg: PgConfig  # DSN/password fields carry @secret taint

    comptime MANIFEST = PluginManifest(
        name="sweet.pg",
        version="1.0.0",
        scope=PluginScopeKind.Exported,  # exports provides_ports ONLY
        requires_ports=[SETTINGS_PORT],
        provides_ports=[PG_POOL_PORT],
        depends_on_plugins=[],
        idempotent=True,
        has_service=True,
    )

    def register(self, mut scope: PluginScope):
        scope.provide_service[PG_POOL_PORT, PgPoolService](self.cfg)
```

### 2.3 Composing an Application (Multi-Version Namespaces & Root Test Doubles)
```mojo
# Illustrative pseudocode (S1-held; not admitted Mojo 1.3)
def build_app(cfg: AppConfig, testing: Bool = False) -> FrozenAppPlan:
    var app = AppPlan(cfg)
    app.use(PgPlugin(cfg.pg))
    if testing:
        app.use(InMemoryPgPlugin(), allow_override=[PG_POOL_PORT])
    app.use(AuthPlugin(cfg.auth))
    app.use(ApiPerimeterPlugin(cfg.guard))
    app.mount("/v1/billing", BillingPlugin(), namespace="v1.billing")
    app.mount("/v2/billing", BillingPlugin(), namespace="v2.billing")
    app.mount("/admin", AdminPlugin())
    return app.freeze()  # offline DAG/guard/budget check (SW101..SW512)
```

---

## 3. Core Data Structures (Freeze-Time Only — Zero Hot-Path Footprint)

### 3.1 `PluginManifest` (VS Code `contributes` Equivalent)
Inert metadata lowered into `CanonicalOpIR` (`SSOT-1`) and inspected by `AppPlan.freeze()`, `sweet plugins graph --json`, and OpenAPI 3.1 without running `Service.init()` or `start_worker()`:
- `plugin_id: UInt16` — dense monotonic registration ordinal (`0..P-1`), used as the deterministic within-wave tie-breaker.
- `name: String`, `version: SemVer` — canonical package identity.
- `scope: PluginScopeKind` — `Encapsulated` (required by `mount`) | `Exported` (required by `use`).
- `requires_ports: List[PortId]`, `optional_requires_ports: List[PortId]`, `provides_ports: List[PortId]` — typed capability edges; each `PortDescriptor` carries `sealed: Bool` (`True` for `AUTH_PORT`, `AUTHORIZER_PORT`, `REVOCATION_PORT`, `CSRF_PORT`, `RATE_LIMITER_PORT`).
- `depends_on_plugins: List[String]` — mandatory explicit list on `Service` plugins (`sweet-lifecycle` Req 2.6; `[]` when leaf) for non-port ordering constraints.
- `idempotent: Bool` (default `False`) — permits diamond deduplication when registered multiple times in the same scope with identical `(name, major_version, config_digest)`.
- **Explicit `Exported` Parent-Mutation Gates (all default `False`):** `exports_middleware: Bool`, `exports_error_mappers: Bool`, `exports_defer_hooks: Bool`, `exports_perimeter: Bool`. An `Exported` plugin **never** exports routes (`SW105`).
- `config_schema_id: Optional[SchemaNodeId]` — `Ref:Rain`-interned schema validated at boot via `sweet-validator`; `@secret` fields decode into handle-backed `Secret[T]` / `MADV_DONTDUMP` `KeySlab` storage (`SW205`).
- `memory_budget: PluginMemoryBudget` — `(process_static_bytes, per_core_bytes, shared_bytes, off_reactor_bytes)` summed into `INV-M8` pre-socket budget verification.
- `has_service: Bool` — reserves one dense `service_ord: UInt8` (`0..S-1`, `S <= 256`) only when `True` (pure route/schema plugins consume `0` readiness bits).

### 3.2 `ScopeNode` (Static Encapsulation Tree — Erased at Freeze)
- `scope_id: UInt16`, `parent_scope_id: UInt16` (`0xFFFF` for root).
- `op_namespace: String` — defaults to `manifest.name` (or parent namespace + `manifest.name`); overridden via `mount(..., namespace=...)` so mounting multiple instances of a plugin (`/v1/billing`, `/v2/billing`) produces distinct `OperationSpec.op_id`s for `CardinalityGuard` and OpenAPI without `SW203` collisions.
- `prefix_segments: List[String]` — validated raw path segments (empty for root and `app.use`).
- `guard_mode: Override | Standalone` — `SW206` forbids stripping inherited security guards without `public_unauthenticated = True`.
- `inherited_guards: GuardSet` & `route_perimeter: ScopePerimeterSet` — merged downward from parent for route-bound perimeter stages (CORS, SecurityHeaders, CSRF, Principal/Route GCRA, Idempotency); Stage-1 `TrustedProxy`/`PROXY v2` and Stage-2 listener IP shields reside exclusively on the root `ScopeNode`.
- `inner_middleware_ids: List[MiddlewareId]` — Phase-7 app middleware appended to parent's list in exact lexical registration order; never leaks upward or sideways.
- `scoped_defer_hooks: List[DeferHookId]` — Phase-8 `OUT-6` infallible, non-parking (`SyncFast`), abort-preserving cleanup/audit hooks executed in reverse registration order.
- `scoped_error_mappers: List[ErrorMapperId]` — searched innermost-to-outermost at freeze (`SW201`).
- `visible_ports: Map[PortId, ProviderId]` — declarative union of `parent.visible_ports`, `provides_ports` of all `Exported` plugins registered directly in this `ScopeNode` (order-independent across siblings), and this `ScopeNode`'s own private `Encapsulated` `provides_ports`.

### 3.3 `Service` Lifecycle Contract, Two-Level Unwind & 256-Slot Readiness
Aligns with `sweet-lifecycle`'s three-level state machine (`Runtime`, `Service` including `draining`, and `Plugin` subset `registered -> init -> started -> stopping -> stopped`), `MAX_BOOTSTRAP_ATTEMPTS = 5`, Seastar `sharded` whole-service all-core restart (`503` + `restart_window_503_total`), `SIGHUP` clean teardown-and-rebuild, and `GracefulShutdownBudgets { drain_ms, services_ms, flush_ms }`:
- `init(process_cfg) -> Outcome[ProcessHandle, BootError]` — runs once per wave before worker core activation; reserves process-static/shared slabs. Immediately pushes a `stop_process` entry onto the boot unwind ledger.
- `start_worker(core_id, mut ctx: WorkerInitCtx) -> Outcome[WorkerService, BootError]` — runs on each pinned worker core *after* `sched_setaffinity`, materializing core-private `!Send` pools/rings with local NUMA first-touch (`sweet-memory`). Immediately pushes `(service_ord, core_id)` onto the boot unwind ledger.
- `poll_ready(core_id, ref svc: WorkerService) -> Bool` — runs **exclusively on owning `core_id`** on its local `TimerWheel` health tick (respecting `grace_period_ms` and hysteresis; **zero** cross-core `!Send` access). Updates bit `service_ord` (`0..255`) in that core's `Array[Atomic[UInt64], 4]` readiness words (`32 B`/core; fast 1-word check when `S <= 64`). `/readyz` performs pure `< 50 ns` `[design]` `Acquire` atomic word loads + `!sigterm_draining` (`INV-GRD-9`, `0` per-request I/O).
- `stop_worker(core_id, mut svc: WorkerService, abs_deadline_ns: UInt64)` & `stop_process(mut handle: ProcessHandle, abs_deadline_ns: UInt64)` — infallible (never `raises`), sharing `GracefulShutdownBudgets.services_ms` (`CLOCK_MONOTONIC`). **`stop_worker(core_id, ...)` always executes on owning `core_id`** (`INV-M3` `allocation core == free core`). On budget expiry, lifecycle triggers force-abort, records a timeout metric, and never destroys a resource still in use.
- **Two-Level Atomic LIFO Partial-Start Unwind:** If `Service` `S_j` in wave `k` fails `start_worker` on core `c` (`0 <= c < N_cores`), `sweet-lifecycle` unwinds in strict LIFO acquisition order:
  1. `S_j.stop_worker` on already-started cores `c - 1 .. 0` (dispatched on each owning core `i`), followed by `S_j.stop_process()`;
  2. earlier started services `S_{j-1} .. S_1` in wave `k` (`plugin_id DESC`: `stop_worker` on all `N_cores` -> `stop_process`);
  3. completed waves `k - 1 .. 0` (`wave_index DESC, plugin_id DESC`), before exiting non-zero pre-socket (`Lifecycle.tla` `Order` + per-core refinement).

---

## 4. Static Soundness Rules & Scope Visibility Semantics

1. **Port Visibility, Export Confinement & Sealed Security Ports (`SW101`, `SW103`, `SW105`, `SW303`):**
   - An `Encapsulated` (`mount`) plugin's `provides_ports` are visible **only** inside its own `ScopeNode` and descendants; out-of-scope consumers fail `AppPlan.freeze()` with `SW101` naming the encapsulating plugin boundary.
   - An `Exported` (`use`) plugin promotes **only** its `provides_ports` into its **immediate enclosing `ScopeNode`** (never leaking past an outer `Encapsulated` boundary unless explicitly re-exported). Any `PluginScope` call to register routes on an `Exported` plugin, or to export middleware/error-mappers/`defer_hooks`/perimeter policies without the matching `PluginManifest.exports_* = True` flag, fails freeze with `SW105`.
   - **No Self-Granted Overrides & Sealed Security Ports:** Plugins cannot unilaterally declare port overrides in `PluginManifest`. Replacing a provider requires explicit call-site authorization on the **root `AppPlan`** (`app.use(FakePlugin(), allow_override=[PORT])`); duplicate un-authorized providers fail with `SW103`. `sealed` security ports (`AUTH_PORT`, `AUTHORIZER_PORT`, `REVOCATION_PORT`, `CSRF_PORT`, `RATE_LIMITER_PORT`) **can never be shadowed in child `ScopeNode`s** (`SW103`), preventing a child plugin from keeping an inherited `Auth` guard (`SW206`) while swapping `AUTH_PORT` to a permissive dummy verifier. Cross-plugin internal module imports bypassing `PortId`s fail with `SW303`.
2. **Diamond Plugin Deduplication vs. Config-Conflict Rejection (`SW103`, `SW205`):**
   - Feature plugins SHOULD depend on abstract `PortId`s (`requires_ports`). When transitive plugin bundles register the same `idempotent = True` utility/service plugin multiple times in the same `ScopeNode`, `AppPlan.freeze()` coalesces them into one `ProviderId` **if and only if** `(name, major_version)` match AND their validated canonical `PluginConfig` digests compare equal (using compiler-fenced `ct_eq` over keyed BLAKE2b digests for `@secret` fields, `SW205`). Differing config values, mismatched major versions, or `idempotent == False` fail closed with `SW103` naming both call sites and the differing config field paths (`@secret` values redacted).
3. **Declarative Visibility vs. Deterministic Execution & Wave Order (`SW102`):**
   - **Sibling Port Visibility:** Declarative and order-independent within a `ScopeNode` (`app.use(AuthPlugin)` before `app.use(PgPlugin)` resolves `PG_POOL_PORT` cleanly without Fastify `after()` callback gymnastics).
   - **Request Pipeline Order:** Phase-7 `inner_middleware_ids` execute in exact lexical registration order (`parent -> child`); Phase-8 `scoped_defer_hooks` unwind in exact reverse lexical order.
   - **Service Wave Order:** Computed via comptime topological sort over `(requires_ports -> provider) ∪ depends_on_plugins` (cycles rejected with `SW102`; `optional_requires_ports` lowered as two static waves with `0` runtime waits), **tie-broken deterministically by `(wave_index ASC, plugin_id ASC)`** on boot and **`(wave_index DESC, plugin_id DESC)`** on shutdown — guaranteeing bit-identical `.rodata` layout and boot logs across platforms.
4. **Segment-Confined Prefix Join & `UInt16` Router Bounds (`SW203`, `SW209`):**
   - Every `mount(prefix, ...)` and `scope.route(method, sub_path, ...)` pattern is split on raw `/` *before* percent-decoding (`operation-ir.md` §3.4). `mount` prefixes MUST begin with `"/"`; `sub_path` MUST be `""` (denoting the mount root) or begin with `"/"`.
   - Patterns containing `"."` or `".."` segments, empty interior segments (`"//"`), query (`?`), fragment (`#`), backslash (`\`), NUL/control bytes, or percent-encoded separators/NULs (`%2f`, `%5c`, `%00`, case-insensitive) **fail `AppPlan.freeze()` unconditionally** — making route escape outside a `ScopeNode`'s prefix mathematically impossible:
     - `mount("/", P)` + `sub_path` `""` or `"/"` -> `"/"`; `mount("/", P)` + `"/charges"` -> `"/charges"`.
     - `mount("/v1/", ...)` + `mount("/billing/", ...)` + `""` or `"/"` -> `"/v1/billing"`; + `"/charges/"` -> `"/v1/billing/charges"`.
   - Duplicate normalized `(method_overlap, path_shape)`, duplicate capture names across nested mounts (e.g., `mount("/orgs/{id}", ...)` + `route(GET, "/users/{id}", ...)`), or duplicate qualified `op_id`s fail freeze with `SW203` linking both plugins. Total merged `.rodata` flat-radix `CompactNode`s `> 65,535` or `max_head_bytes > 65,535` fail freeze with `SW209`.
5. **Canonical 8-Phase Pipeline, Guard Inheritance & `AuthzContract` Integrity (`SW206`, `SW504`–`SW507`, `SW510`–`SW512`):**
   - Every plugin route lowers into the fixed **8-phase** `CanonicalOpIR` pipeline ([operation-ir.md](../sweet-api-framework/operation-ir.md) §3.3.1 / [sweet-guard](../sweet-guard/design.md) §1): `(1) Pre-Router TrustedProxy/IP/OPTIONS -> (2) Route Match -> (3) Phase-1 Parts -> (4) Auth/Revocation/CSRF/GCRA -> (5) Phase-2 Body -> (6) AuthzContract & Idempotency -> (7) App Middleware & Handler -> (8) Response & OUT-6 Unwind`.
   - Pre-router Stage-1 `TrustedProxy`/`PROXY v2` and Stage-2 listener IP shields are **root-only** (child `ScopeNode` overrides fail freeze because peer IP canonicalization executes prior to Stage-2 route matching). Route-bound perimeter policies (CORS, SecurityHeaders, CSRF, Principal/Route GCRA, Idempotency) permit at most one policy per concern per `ScopeNode`, and any Phase-7 `inner_middleware_ids` duplicating a perimeter stage fails freeze.
   - Child scopes cannot strip inherited security guards without `public_unauthenticated = True` (`SW206`), must satisfy `AuthPolicy.Strict` (`SW507`), and cannot substitute route-level auth middleware for Stage-6 object-level `AuthzScope.Protected(AuthzContract)` on any operation touching a protected resource `TypeId` (`SW510`–`SW512`).
6. **Scoped Error-Mapper Binding, `OUT-6` `defer_hooks` & Total Port Closure (`SW106`, `SW201`, `SW208`, `SW210`):**
   - For each `OperationSpec` in `ScopeNode S` and each tag `t` in `error_union_id` (including plugin middleware and extractor failures), freeze resolves the first mapper along `route -> S -> S.parent -> ... -> root` into a direct `.rodata` table index (`0` runtime scope walk; missing coverage -> `SW201`; `Outcome::Abort` is never mapped).
   - Plugin `defer_hooks` MUST be infallible, `SyncFast` non-parking, and abort-preserving (`OUT-6`; async audit plugins enqueue nonblockingly to a bounded ring/broker port rather than parking). Parked plugin middleware continuations must satisfy `ParkSafe` (`SW106`) and `<= 256 B` `PendingSlot` (`SW210`).
   - Capability auto-derivation and `replay_safe` (`SW208`) walk the **total stage closure** (`OperationSpec.required_ports ∪ inner_middleware_ids[*].required_ports ∪ extractors[*].required_ports ∪ scoped_defer_hooks[*].required_ports`), preventing plugin middleware or `defer_hooks` from smuggling untracked `DbTx`/`DurableEnqueue` effects past `Retry`/`Hedge`/`allow_0rtt` gates.
7. **`PluginConfig` `@secret` Redaction & `CanonicalOpIR` Offline Projection (`SSOT-1`, `SW205`):**
   - `@secret` fields in `config_schema_id` reside in non-`Copyable` `MADV_DONTDUMP` `KeySlab` handles (never raw `.rodata` strings), reject non-`ct_eq` `==` (`SW205`), and render `"[REDACTED]"` across `sweet plugins graph --json`, `/status`, logs, RFC 9457 errors, and `SWPD` crash dumps.
   - `sweet plugins graph --json` is a deterministic cold projection of `CanonicalOpIR` (`semantic-graph.v1.json` `origin_plugin_id` / `origin_scope_id` provenance — `0` shadow manifests, `0` bytes in `.text.sweet.hot`) and runs offline without requiring live production secret environment variables.

---

## 5. Memory Ownership, Allocation & Performance Budgets

| Artifact / Object | Owner | Tier & Alignment | Lifetime & Reclamation | Hot-Path Cost |
|---|---|---|---|---|
| `ScopeNode` tree & builder tables | `AppPlan` builder | Build/freeze scratch | Dropped once `AppPlan.freeze()` emits `.rodata` / `CanonicalOpIR` | `0 B`, `0` instructions |
| Lowered routes, error-mapper indices, Tier-A descriptors | Process | `.rodata` (`PROT_READ`) | Process lifetime (`SIGHUP` clean teardown rebuilds) | Shared L1d/L2 `.rodata` (`0` plugin indirection) |
| `PluginConfig` `@secret` values | Process `KeySlab` | Pinned `MADV_DONTDUMP` (`SWKY`) | Volatile-zeroed on `stop_process` / reload (`INV-AUTH-4`) | Handle-referenced (`0` stack key copies) |
| `WorkerService` instances (`!Send`) | Owning worker core | Post-`sched_setaffinity` local NUMA slab (`INV-M8`) | `stop_worker` **on owning core** (`INV-M3`) in reverse `(wave, plugin_id)` | Core-local capability-masked `FromRef` (`0` `Arc`/locks) |
| `core_service_ready_words` (`<= 256` services) | Owning worker core | `32 B` (`Array[Atomic[UInt64], 4]`) | Process lifetime; updated locally by core `TimerWheel` tick | `/readyz` `< 50 ns` `[design]` (`0` per-request I/O) |
| `semantic-graph.v1.json` plugin projection | CLI / AX tooling | Offline artifact | Never loaded into request workers | `0 B` in `.text.sweet.hot` |

**Hot-Path Equivalence Target:** An application composed across `10` nested `Encapsulated` and `Exported` plugins MUST produce **zero** plugin dispatch frames and `<= 0%` measurable throughput/p99 regression (within the Constitution Principle IV `3%` `wrk2` variance gate) compared to registering the identical flattened `OperationSpec`s directly on root `AppPlan` `[design target]`. Freeze graph compilation runs in deterministic `O(P + E + R)` time (`P` plugins, `E` port edges, `R` routes).

---

## 6. Invariants (`INV-PLG-1..8`)

| ID | Invariant | Verification / Falsifier |
|---|---|---|
| `INV-PLG-1` | **Zero Hot-Path Presence:** No plugin struct, `ScopeNode` tree, vtable, or string-keyed plugin registry exists or executes on the request hot path after `AppPlan.freeze()`. | `.text.sweet.hot` symbol/disassembly audit + `0`-alloc request counter |
| `INV-PLG-2` | **Strict Subtree & Export Confinement:** `Encapsulated` plugins cannot register routes outside their segment-validated prefix (`"."`/`".."`/`%2f` rejected) or bleed middleware/mappers/ports to siblings; `Exported` plugins register `0` routes and export **only** `provides_ports` unless `exports_*` is declared (`SW105`). | Sibling isolation property test + prefix-traversal & undeclared-export freeze falsifiers |
| `INV-PLG-3` | **Guard, Sealed-Port & `AuthzContract` Integrity:** Child scopes cannot strip inherited security guards without `public_unauthenticated = True` (`SW206`), shadow `sealed` security ports (`SW103`), violate `AuthPolicy.Strict` (`SW507`), override root Stage-1 `TrustedProxy`, or omit `AuthzScope.Protected(AuthzContract)` (`SW510`). | Freeze falsifiers: `Standalone` strip, child `AUTH_PORT` shadow, child `TrustedProxy`, missing `AuthzContract` |
| `INV-PLG-4` | **Deterministic Diamond-Safe Acyclic Port DAG:** Sibling port visibility is order-independent; `(requires_ports, depends_on_plugins)` is acyclic (`SW102`); `idempotent` diamonds coalesce iff `(name, major, ct_eq(cfg_digest))` match (`SW103`); waves tie-break by `(wave_index, plugin_id)`. | Permuted-registration determinism test + conflicting-config diamond `SW103` falsifier |
| `INV-PLG-5` | **Total Error-Mapper & `OUT-6` Closure:** Every `Fail(E)` tag binds statically along `route -> ScopeNode* -> root` (`SW201`); `Abort` is never mapped; `defer_hooks` are `SyncFast` infallible (`OUT-6`); total stage+middleware+`defer_hook` ports feed `replay_safe` (`SW208`). | Unmapped-tag `SW201` falsifier + `DbTx`/`DurableEnqueue` `defer_hook` + `allow_0rtt` `SW208` falsifier |
| `INV-PLG-6` | **Two-Level Reverse-Wave & Owning-Core Partial-Start Unwind:** Services start in `(wave ASC, plugin_id ASC)` and stop in `(wave DESC, plugin_id DESC)` within `services_ms`; failure on core `c` in wave `k` unwinds cores `c-1..0` **on owning cores** (`INV-M3`), `stop_process`, same-wave `S_{j-1}..S_1`, and waves `k-1..0`. | Fault-injected core-`c` `start_worker` failure test + `Lifecycle.tla` refinement check |
| `INV-PLG-7` | **Pre-Bind `INV-M8` & 256-Slot Readiness Closure:** Sum of all `PluginMemoryBudget` terms fits process/core limits pre-socket, and `<= 256` stateful services map densely into core-local `Array[Atomic[UInt64], 4]` words (`0` cross-core `!Send` reads on `/readyz`). | Over-budget plugin freeze rejection + `> 64`-service readiness bitset test (`65..256` & `257` overflow) |
| `INV-PLG-8` | **Inert `@secret`-Clean `CanonicalOpIR` Discovery:** `sweet plugins graph --json` projects directly from `CanonicalOpIR` (`SSOT-1`) without invoking `init`/`start_worker`, requiring live secrets, or emitting raw `@secret` bytes (`SW205`). | Offline discovery syscall trap + canary-secret redaction assertion |
