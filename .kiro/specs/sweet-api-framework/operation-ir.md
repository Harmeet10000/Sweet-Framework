# Canonical Operation IR · Single Source of Truth

[Architectural review](requirements.md#architectural-review)

**Status:** Normative architecture specification · **Toolchain:** Mojo `>=1.3.0,<1.4.0` ([S1](mojo-stability.md) holds Mojo implementation; [N1](native-migration.md) requires pure-Mojo runtime and tooling).
**Authority:** Gives route, schema and agent metadata a shared operation declaration and implements **Law 1, Law 2, Law 4, Law 6, and Law 7** of [philosophy.md](philosophy.md).

---

## 1. The Problem This Specification Permanently Eliminates

Prior to this contract, Sweet carried **seven disconnected descriptions** of the same API operation:

1. Typed endpoint feasibility probe ([endpoint.mojo](../experiments/endpoint.mojo))
2. Hardcoded AX fixture manifest ([manifest.mojo](../../../src/sweet/ax/manifest.mojo))
3. Literal-path HTTP dispatch table ([http.mojo](../../../src/sweet/server/http.mojo))
4. Hand-maintained verification effect map ([targets.json](../../../verification/registry/targets.json))
5. Validation & Settings schemas ([sweet-validator](../sweet-validator/design.md))
6. ORM field & hydration metadata ([mojo-orm](../mojo-orm/design.md))
7. OpenAPI 3.1 / JSON Schema generators ([Req 16](requirements.md))

Each could drift independently (for example, tightening `users.get`'s `id` bound in one place without updating dispatch, OpenAPI, AX inspection, or verification obligations). Furthermore, [result.mojo](../../../src/sweet/core/result.mojo) modeled `Result` with three independent fields (`_is_ok: Bool`, `_value: Optional[T]`, `_error: Optional[E]`), permitting empty successes, empty errors, dual payloads, and stale flags after `.unwrap()`.

**Normative Rule (SSOT-1):** Every runtime route, wire validator, response serializer, error mapper, provider graph, ORM field contract, Settings cascade, OpenAPI 3.1 document, AX semantic graph, and capability-derived verification obligation **SHALL lower from ONE immutable `CanonicalOpIR`** produced by `AppPlan.freeze()`. Hand-written shadow manifests, parallel dispatch fixtures, and manual operation-to-effect maps are **prohibited** outside isolated conformance tests.

---

## 2. Architecture Overview: One IR, Three Projections, Zero Drift

```text
           ┌──────────────────────────────────────────────────────────┐
           │              AUTHORITATIVE SOURCE DECLARATIONS           │
           │  • SchemaNode   (fields, constraints, aliases, @secret)  │
           │  • OperationSpec (id, transport, parts, body, A, E, R)   │
           │  • ProviderGraph (ports, inputs, scope, init/stop)       │
           └────────────────────────────┬─────────────────────────────┘
                                        │
                                        ▼
                           ┌─────────────────────────┐
                           │    AppPlan.freeze()     │
                           │  Deterministic Pass:    │
                           │  1. Ref:Rain Schema     │
                           │     Deduplication       │
                           │  2. Route & Conflict    │
                           │     Normalization       │
                           │  3. Provider DAG, Cycle │
                           │     & Scope Escape Check│
                           │  4. Exhaustive E -> Wire│
                           │     Mapper Verification │
                           │  5. Sucrose Usage Mask  │
                           │  6. Memory Budget Proof │
                           │  7. Capability -> Oblig │
                           │     Auto-Derivation     │
                           └────────────┬────────────┘
                                        │
           ┌────────────────────────────┼────────────────────────────┐
           ▼                            ▼                            ▼
┌─────────────────────┐      ┌─────────────────────┐      ┌─────────────────────┐
│ HOT EXECUTION IMAGE │      │  COLD WIRE TABLES   │      │ OFFLINE AX & DOCS   │
│ (.text.sweet.hot +  │      │ (.rodata, shared    │      │ (semantic-graph.v1  │
│  .rodata, 2 MiB     │      │  process-static)    │      │  + OpenAPI 3.1)     │
│  optional packing)  │      │                     │      │                     │
│ • Static MPH + flat │      │ • ErrorTag -> RFC   │      │ • Stable IDs + byte │
│   16B DFS radix     │      │   9457 / H2 / H3 /  │      │   source spans      │
│ • L1i-resident      │      │   WS close mapping  │      │ • code_digest vs    │
│   (<4 KiB) SIMD     │      │ • Pre-baked 4xx/5xx │      │   doc_digest split  │
│   codec/validator   │      │   emergency slabs   │      │ • Exact diff/impact │
│ • Selective top-K   │      │ • Secret redaction  │      │ • Auto-derived      │
│   @hot specialized  │      │   bitmaps           │      │   verification      │
│   handlers          │      │ • Exact Mirror      │      │   obligations       │
│ • ZERO docstrings,  │      │   field-strip masks │      │ • Build fingerprint │
│   ZERO AX metadata  │      │                     │      │   pinning binary    │
└─────────────────────┘      └─────────────────────┘      └─────────────────────┘
```

---

## 3. Core Data Model of `CanonicalOpIR`

All representations below are syntax-independent semantic contracts under [S1](mojo-stability.md). Concrete Mojo container encodings wait for per-API `@stable` admission, while their memory layout, invariants, and external JSON projections are normative now.

### 3.1 Closed Three-Exit `Outcome[A, E]` (Superseding `src/sweet/core/result.mojo`)

Inspired by EffectTS's `Exit<A, E>` and *Real World OCaml*'s "make illegal states unrepresentable":

| Exit Tag | Payload | Meaning | Intercepted by `.recover()` / Error Mappers? |
|---|---|---|---|
| `0 · Ok` | Exactly one value of type `A` (in-place union) | Operation succeeded within its declared contract | No (passes through to response encoder) |
| `1 · Fail` | Exactly one value of closed union `E` (discriminant + bounded detail) | Expected, declared domain, middleware, or validation failure | **Yes** — every tag in `E` MUST map to a wire response before `AppPlan.freeze()` succeeds |
| `2 · Abort` | `AbortCause`: `PeerClosed \| DeadlineExceeded \| CapacityShed \| ShutdownDrain \| Defect(code, callsite_id)` | Interruption, cancellation, resource shedding, or unrecoverable internal defect | **Never by domain recovery** — skips remaining stages, unwinds entered scopes in reverse, emits at most one sanitized fallback if uncommitted |

**Invariants (OUT-1..OUT-6):**
- **OUT-1 (Single Active Alternative):** `Outcome[A, E]` SHALL store a single tag byte plus an in-place aligned union for `max(sizeof(A), sizeof(E), sizeof(AbortCause))`. Independent `Optional` fields (`_is_ok`, `_value`, `_error`) are **forbidden**.
- **OUT-2 (Move-Only Consumption):** Extracting `A` or `E` consumes `Outcome` by move (`deinit` / `^`), making post-consumption tag inspection or double-unwrap impossible.
- **OUT-3 (Total Error Coverage):** `AppPlan.freeze()` SHALL reject any `OperationSpec` whose closed `E` union contains a tag with no route-local, plugin-subtree, or global mapper (`SW201`). Catch-all wildcard branches do not satisfy static coverage for declared tags.
- **OUT-4 (Non-Swallowable Interruption):** Domain `.map_err()` / `.recover()` combinators operate exclusively on `Fail(E)`. An `Abort` exit always unwinds the scope stack unconditionally.
- **OUT-5 (No Silent `Outcome` Loss):** `Outcome[A, E]` SHALL NOT implement implicit copy; helpers that erase `Abort` into `Bool` or `Optional[A]` are forbidden (`SW204`). To enforce consumption independently of compiler lifetime checks, use the framework-owned `consume_or_report()` carrier seam (recording `sweet_outcome_unhandled_drop_total` + `Abort(Defect)` if an unconsumed handle exits scope) plus the decidable freeze-time `SW201` wire-mapper coverage check.
- **OUT-6 (Infallible, Non-Parking, Cause-Preserving Finalizers):** `defer_hooks`, `Arena.on_reset` callbacks, and `Pull[O, R].release(reason)` finalizers MUST be infallible (never `raises`), **non-parking** (synchronous state transition + nonblocking `Close+Sync` or bounded fire-and-forget SQE return only; if a PG `PortalClose` socket write returns `EAGAIN`, `release()` returns a bounded retire action that poisons and closes the socket rather than parking or returning an unsynced connection to the pool), and **abort-preserving**: if an active exit is `Abort(primary)` and a finalizer records `Defect(secondary)`, `Abort(primary)` remains the controlling lifecycle exit while `secondary` attaches to the `WideEvent` suppression list. A finalizer can **never** overwrite `Abort` with `Ok` or `Fail`.

### 3.2 `SchemaNode` & `Ref:Rain` Structural Deduplication

Unifies [sweet-validator](../sweet-validator/design.md), [mojo-orm](../mojo-orm/design.md), Settings ([Req 17](requirements.md)), OpenAPI 3.1 ([Req 16](requirements.md)), and wire codecs:

- **Two Independent Digests (Elysia v2 `Ref:Rain` + AX Zero-Overhead Law):**
  - `structural_digest`: hash of canonical type kind, wire/alias names, constraints (`min`, `max`, `pattern`, `enum`, `nullable`, `required`, `strict`), coercion rules, default literal, ownership mode (`borrowed_span | arena_owned | heap_owned`), and `@secret` sensitivity bit.
  - `doc_digest`: hash of `title`, `description`, `examples`, `deprecated_reason`, and OpenAPI tags.
- **Structural Interning:** Identical `SchemaNode`s (same `structural_digest`) share **one** canonical descriptor ID in the frozen `SchemaTable` regardless of differing docstrings or OpenAPI descriptions. Editing a docstring changes `doc_digest` only — **zero recompilation of validation/serialization tables, zero change to `.text.sweet.hot`** (eliminating the Elysia 1.4 100k-route schema explosion where memory dropped 5× and compile time dropped 560× after structural dedup).
- **Exact Mirror Output Projection (Elysia v2):** Every response `SchemaNode` compiles a bitmask/field-list defining the exact permitted outbound fields. Extra or internal fields (e.g., ORM columns or `@secret` fields) are structurally unemittable by the encoder, at zero extra runtime pass.
- **Contagious `@secret` Taint & Constant-Time Equality:** Any `SchemaNode` field marked `@secret` (plus built-in `Authorization` and `Cookie` credentials) decodes into an opaque `Secret[T]` wrapper whose debug, `CoreLogRing`, `WideEventSlot`, OpenAPI example, RFC 9457 error, and crash-dump (`SWPD`) projections unconditionally emit `"[REDACTED]"`. Byte comparisons on `Secret` values, HMAC tags, and bearer tokens MUST use constant-time `ct_eq`; direct short-circuit `==` on `Secret[T]` is rejected at compile/freeze time (`SW205`). If a `Secret` is copied into a `PendingSlot`, `release(reason)` zeroes its bytes via a compiler-fenced wipe before returning the slot.
- **Immutable Defaults (Elysia 2.0 Hardening):** Precomputed default values live in `.rodata` (read-only) and are copied on write into the `RequestArena`; a handler can never mutate a shared default object across requests.
- **Collision-Proof MPH & Duplicate-Key Rejection:** Every `.rodata` Minimal Perfect Hash (for route paths or JSON object keys) is treated strictly as a 1-candidate hint verified by exact byte length + SIMD `memcmp` against the `.rodata` literal. Single-pass JSON object decoding maintains a stack `seen_fields` bitmask and rejects duplicate keys (`400/422 DuplicateKey`) to prevent RFC 8259 parser-differential smuggling against upstream proxies or WAFs.

### 3.3 `OperationSpec` (Unified Across All Five Transports)

One declaration specifies every operation in the application:

| Field Group | Fields | Consumers |
|---|---|---|
| **Identity** | `op_id` (explicit stable string, e.g. `"users.get"`), `source_span` (repo-relative file + UTF-8 byte range), `doc_digest`, `hot_hint` (`auto \| hot \| cold`) | AX, OpenAPI, Telemetry (`CardinalityGuard` enum), Profile-Stratified Lowering |
| **Transport & Route** | `transport: TransportKind` (`Unary \| ServerStream[EventSchema] \| Duplex[InSchema, OutSchema]`), `method_mask: UInt16`, `normalized_path`, `capture_specs: Array[CaptureSpec]` | Router, H1/H2/H3/SSE/WS adapters, OpenAPI, AX |
| **Phase-1 Parts (`FromRequestParts`)** | `path_schema_id`, `query_schema_id`, `header_schema_id`, `cookie_schema_id`, `usage_mask: UInt32` (Sucrose mask of actually-accessed parts) | Parts extractors, lazy decoders, lazy HMAC cookie verifier |
| **Phase-2 Body (`FromRequest`, ≤ 1)** | `body_mode: None \| Buffered(schema_id, max_bytes) \| Streamed(chunk_budget)` | Single-consumer body admission, fused SIMD validate-while-parse, streaming proxy |
| **Outputs & Errors** | `success_schema_id`, `success_status`, `error_union_id` (closed set of `ErrorTag` + status + RFC 9457 type URI), `exact_mirror: Bool`, `read_only_projection: Optional[QueryId]` | Headroom serializer, RFC 9457 error emitter, Direct-to-Wire DB→JSON fast path, OpenAPI |
| **Effects & Composition** | `middleware_ids` (ordered inner app-middleware list), `authz_scope: AuthzScope` (`Public \| SelfPrincipal \| Protected(AuthzContract)`), `required_ports` (narrow `FromRef`-style traits), `provided_ports` (from auth/derive stages), `guard_mode: Override \| Standalone`, `public_unauthenticated: Bool`, `replay_safe: Bool`, `idempotency_contract: Optional[IdempotencyContract]`, `allow_0rtt: Bool`, `defer_hooks` | `AppPlan.freeze()` DAG, auth/authz (`SW504–SW507`, `SW510–SW512`) & guard checker, per-worker `RuntimeContext` capability projection, AX `inspect` |
| **Budgets & Execution** | `scratch_cap_bytes`, `reply_cap_bytes`, `deadline_ms`, `park_mode: SyncFast \| PendingSlot(size_bytes <= 256) \| BudgetedPark(blocks: UInt8)`, `stream_limits` (for SSE/WS) | `sweet-memory` block reservation (`INV-M8`), `PendingSlot` pool (`ParkSafe`), `TimerWheel` |
| **Derived Obligations** | `capabilities: BitSet` (derived exclusively from total stage port closure + `TransportKind`; manual declaration acts only as a freeze equality assertion), `derived_obligations` | Offline AX `impact`, `verify --plan`, future formal-verification selectors |

### 3.3.1 Canonical Unified Request Pipeline (Single Effective Order)

To eliminate middleware-ordering CVEs between `sweet-guard` and per-operation `middleware_ids`, `AppPlan.freeze()` lowers every HTTP/WS/SSE request into **one fixed phase sequence** and rejects any `middleware_ids` entry duplicating a perimeter responsibility:

```text
1. Pre-Router Perimeter (sweet-guard): TrustedProxy -> IP Shield / CORS Preflight (OPTIONS) -> CORS & Security Headers
2. Route Match (.rodata MPH / 16B Flat Radix on raw segments)
3. Phase-1 Parts (FromRequestParts: path/query/header/cookie extractors per usage_mask; 0 body bytes read)
4. Auth & Transport Guards (AuthUser/ApiKey + RevocationFilter -> CSRF [incl. credentialed WS/SSE upgrade] -> GCRA Rate Limit -> coarse role/scope bitset pre-filter; 0 body bytes read)
5. Phase-2 Body (Single-consumer bounded FromRequest + streaming BLAKE2b-256 request_hash; 0 DB locks held during socket read)
6. AuthzContract & Idempotency (Canonical ID mismatch check -> ObjectCheck / CreateCheck / ListFilter inside pinned DbTxHandle -> principal-scoped Idempotency-Key claim/replay)
7. App Middleware & Handler (middleware_ids in declared order -> Handler receiving Authorized[T] / BoundFilter -> Same-Tx Commit -> Outcome[A, E])
8. Response & Unwind (Exact Mirror serializer -> defer_hooks / Pull.release -> WideEvent -> RequestArena reset)
```

**Canonical Failure Precedence & Applicative `Fail(E)`:** Independent validation errors accumulate into a bounded `ValidationReport` payload inside `Fail(E)` (`max_errors = 32`, rendered RFC 9457 `errors[]` `<= 4 KiB`, zero raw value echo). When multiple phases fail concurrently, terminal status precedence is strictly **`Abort > 401/403 > 429 > 422 > 400`** (`AbortCause` maps to `PeerClosed -> none`, `DeadlineExceeded -> 504`, `CapacityShed -> 503`, `ShutdownDrain -> 503`, `Defect -> sanitized 500`).

**Canonical `io_uring` `user_data` & Handle Packing (Single Owner):** Across all Sweet specs (`execution-model.md`, `request-lifecycle-perf.md`, `sweet-memory`, `sweet-http-client`), the sole 64-bit kernel `user_data` packing is **`(op: 8b | gen: 32b | slab_idx: 24b)`** with `gen != 0` and `gen == 0xFFFF_FFFF => permanent slot quarantine`. In-core handles may use unpacked structs; single encode/decode occurs at the kernel boundary.

### 3.4 Two-Phase Request Extraction & Sucrose Static Usage Mask

Combining **Axum's ownership-enforced extraction split** with **Elysia v2's Sucrose static analysis**:

1. **Phase 1 — `FromRequestParts` (Read-Only, Borrowed, Zero Body Buffering):**
   - Runs in declared order: route captures → path/query/header/cookie extractors → auth/derive middleware.
   - Controlled by `usage_mask`: if an operation does not reference `query`, the query string is never split; if it does not reference `cookies`, `Cookie:` is never parsed and signed-cookie HMACs are never computed (`verify: lazy`); if a `GET`/`HEAD` route declares `body_mode = None`, body parsers are completely omitted from the execution path.
   - **Path Smuggling & Percent-Decode Ordering:** Routing matches on raw `/` segment boundaries *before* percent-decoding so `%2F`/`%2f` can never forge a path segment; raw NUL (`0x00`), `%00`, backslash `\`, `%5C`/`%5c`, and control bytes reject immediately (`400 Bad Request`). Individual `CaptureSpan`s percent-decode + UTF-8-validate into `RequestArena` only when `usage_mask` consumes `path`, with zero dynamic decoded-path caches.
   - Any failure (401 `Denied`, 422 `InvalidPath`, 403 `Forbidden`, 429 `RateLimited`) short-circuits **before a single body byte is decoded or buffered** (subject to the RFC 9112 §9.6 early-response unread-body `Connection: close` rule in [execution-model.md](execution-model.md)).
2. **Phase 2 — `FromRequest` (Single-Consumer Body Phase, At Most One):**
   - Enforced at `AppPlan.freeze()` time: an operation may attach **at most one** body-consuming extractor (`Json[T]`, `Bytes`, `Multipart`, or `BodyStream`).
   - Prevents double-consumption bugs statically, guarantees streaming compatibility, and enables **fused single-pass validate-while-parsing** straight from the receive buffer into the target Mojo struct.
3. **Applicative Error Accumulation vs. Monadic Sequencing (FP in Scala 2e Ch. 12):**
   - Independent field constraints inside Phase-1 `FromRequestParts` and Phase-2 `FromRequest` compose **applicatively (`Validated`)**: all independent violations accumulate in a single SIMD/SWAR pass up to `max_errors` (default 32) so clients and coding agents fix every invalid field in one round-trip.
   - Dependent causal stages (`Auth -> Handler -> DB Commit -> Task Enqueue`) compose **monadically (`and_then`)**: first `Fail(E)` or `Abort` short-circuits remaining stages immediately.
4. **Framing-Only Hot Header Bitmask & Duplicate-Header Smuggling Defense (Flare PHF Paradox Correction):**
   - Source auditing of `flare/http/header_phf.mojo` showed pre-hashing all ~70 headers regressed throughput by `-2.8%` to `-6.8%` because 90% of requests read only 1–2 headers. `RequestParts` therefore indexes ONLY ~10 framing/core-middleware headers (`Host`, `Content-Length`, `Transfer-Encoding`, `Connection`, `Authorization`, `Content-Type`, `Traceparent`, `Cookie`, `Upgrade`, `Last-Event-ID`) during framing and leaves all remaining headers as zero-copy `(off: UInt16, len: UInt16)` spans in the receive buffer (`Single-Span RequestView[origin]`).
    - **Singleton Header & Unified Nested Header Budget (`UInt16` Span Invariants):** This spec owns the single nested non-body header budget: default `max_head_bytes = 8 KiB` (configurable up to hard `UInt16` ceiling `65,535 B`, checked by `SW209`), `max_trailer_bytes = 4 KiB`, within `max_non_body_framing_bytes = 16 KiB` (default, `<= 64 KiB`). Duplicate singleton security/framing headers (`Host`, `Authorization`, `Content-Length`, `Content-Type`, `Upgrade`) and `:authority != Host` mismatches are rejected with `400 Bad Request` during framing so middleware and downstream consumers can never observe split header views; `Cookie` supports multi-field chaining per RFC 9113 §8.2.3. Hot-index header capture is fixed at the exact 10 headers above (`UInt16` bitmask).
5. **Opt-In Rejection Handling (Axum Pattern):**
   - By default, extractor failures transition immediately to `Fail(ValidationError | ParseError)` and render RFC 9457 Problem Details.
   - A handler may opt in to receive `Outcome[T, ExtractorError]` directly to customize recovery while still keeping the failure tag visible in `OperationSpec.error_union_id`.
6. **Mojo ASAP-Destruction & `ParkSafe` Boundary Discipline (`INV-M2`, `INV-M5`):**
   - Because [Mojo lifetimes](https://mojolang.org/docs/manual/values/) extend through the last use, including uses through live references, but can end before scope exit, generated glue MUST NOT rely on lexical RAII guards for `RequestArena` or `ReceiveSlab` liveness; `RequestRunner` pins both across extraction, handler execution, and serialization before invoking `reset()` / `release()` explicitly.
   - Every continuation schema stored in a `PendingSlot` MUST satisfy `ParkSafe` (`SW106`): flat value scalars, generational handles, or detached inline byte arrays only — **zero `Span`, `Pointer`, or `RequestView` fields** may cross an I/O suspension point.

### 3.4.1 Effect Resilience Superpowers & Resource-Safe Pull Streams
Grounded in Frasure (*Effect-Oriented Programming* Ch. 3, 9) and Pilquist (*FP in Scala 2e* Ch. 13, 15):
- **Declared Resilience Combinators (on Outbound/Port Ops):** `Timeout(ms)` (monotonic `TimerWheel`), `Retry(full_jitter, 20% budget, idempotency-gated)`, `Bulkhead(max_concurrent)` (per-core counter), `SingleFlight(key)` (coalesces thundering-herd cache misses onto one leader + generational `Waker` followers), `CircuitBreaker` (per-core trip + SPSC broadcast), and opt-in **`Hedge(delay_ms)`** (issues a secondary request on a different healthy backend ONLY for operations whose `CanonicalOpIR` declares `replay_safe = True`, cancelling the loser on first winner response).
- **Static Replay-Safety Gate (`SW208`):** Operations reaching `DbTx` or `DurableEnqueue` default to `replay_safe = False`. Keep the deduplication contract separate from that flag. Apply [RES-05](../sweet-resilience/requirements.md) at freeze. Sequential retry needs replay safety or an explicit deduplication contract covering the effect, all eligible destinations and the retry window. Bind the original scoped key and request fingerprint to the same enforcing ledger across attempts. Stop if that binding is lost. Concurrent hedging and [0-RTT](../sweet-http3/requirements.md#requirement-7-0-rtt-replay-safety) require replay safety even with a contract. Reject a non-replayable body for any replay path. Transport policy can further restrict admission.
- **Resource-Safe `Pull[O, R]` Streams:** `ServerStream` (SSE/HTTP chunked/H2/H3) and ORM streaming cursors execute as pull-based state machines whose infallible, non-parking `release(reason)` finalizer (`OUT-6`) is guaranteed to run on normal EOF, consumer drop, peer reset, timeout, or drain — preventing leaked DB portals or socket buffers.
- **SLO & Wide-Event Metadata:** Each `OperationSpec` may declare `sli_latency_ms` and `sli_error_classes` so `sweet-observability` evaluates `sli_eligible`/`sli_good` and local tail-biased wide-event promotion directly from the frozen `AppPlan` with zero duplicate config.

### 3.5 RFC 9457 Problem Details & Hardened Wire Error Contract

Adopted from Elysia v2 and Constitution Principle XII:

- Default error content-type: `application/problem+json` with bounded canonical fields `{ "type", "title", "status", "detail", "instance", "errors"? }`.
- **Zero-Echo 422 Diagnostics (Anti-Reflection & `@secret` Hardening):** Validation diagnostics emit structured `{ "pointer", "code", "expected" }` entries (e.g., `/path/id`, `/body/items/0/email`) up to `max_errors` (default 32) and **never echo raw request bodies or rejected input values** onto the wire — eliminating credential/token reflection on small payloads (e.g., 128-byte login bodies), reflected XSS vectors, and 4 KiB buffer copies in one stroke.
- **Production Sanitization:** Any `Abort(Defect)` or unmapped `5xx` renders a pre-baked `.rodata` sanitized `500 Internal Server Error` with **zero** internal `message`, stack trace, SQLSTATE, or `cause` leakage on the wire. Full structured diagnostics emit exclusively to the core-local NDJSON log ring correlated by `trace_id`/`span_id` (with all `@secret` fields redacted).

---

## 4. `AppPlan.freeze()` — The Single Validation & Lowering Pipeline

`AppPlan.freeze()` runs **once** at build/boot time (and in inert dry-run mode for offline CLI/LSP tools without binding sockets or acquiring live DB/network providers):

1. **Schema Interning (`Ref:Rain`):** Canonicalize every `SchemaNode`, compute `(structural_digest, doc_digest)`, deduplicate identical structures, generate `Exact Mirror` projection masks and `@secret` redaction bitmaps, and verify constant-time equality rules on `Secret[T]` (`SW205`).
   - For each `borrowed_span` carry source owner, input epoch, bounds, representation alignment and last permitted use in the structural contract. Require alignment proof or a checked copy before typed access. Reject escape beyond release or park (`SW106`), even for equal-sized representations.
   - Run the published compatibility check (`SW215`) before materialization. Failure leaves no partially usable plan.
2. **Route Normalization, Width Bounds & Guard Inheritance Check:** Partition routes into:
   - **Static Exact Table** (compiled into a `.rodata` Minimal Perfect Hash + exact length/SIMD `memcmp` guard, or length-bucketed SWAR switch).
   - **Dynamic Flat Radix Table** (pointer-free, DFS-ordered, 16-byte `CompactNode` array = 4 nodes/cache line, `UInt16` child offsets, strict literal > nonempty-param > terminal-wildcard precedence).
   - Reject duplicate normalized shapes, duplicate capture names, non-terminal wildcards, and ambiguous overlapping methods (`SW203`), radix node counts `> 65,535` or `max_head_bytes > 65,535` (`SW209`), and any `guard_mode = Standalone` subtree that strips an inherited security guard (`Auth`, `TenantScope`, `Csrf`) without explicit `public_unauthenticated = True` (`SW206`).
3. **Provider DAG, Capability Projection & Scope Escape Validation:** Compute comptime topological startup waves (`sweet-lifecycle`). Reject missing ports (`SW101` with full dependency path), cycles (`SW102`), duplicate providers without explicit override (`SW103`), longer-lived worker providers capturing shorter-lived request/session borrows (`SW104`), and undeclared ambient OS/network/DB authority bypassing `RuntimeContext`'s capability-masked `FromRef` projection (`SW105`).
4. **Exhaustive Failure, Auth/Authorization, Direct-to-Wire & Replay-Safety Check:** Verify every tag in every `OperationSpec.error_union_id` (including middleware and extractor failures) resolves to an explicit wire status and serializer (`SW201`); verify auth key/cookie/OIDC/`AuthPolicy.Strict` invariants (`SW504`–`SW507`); verify every operation touching a protected resource type declares `AuthzScope.Protected(AuthzContract)` (`ObjectCheck`, `CreateCheck`, or `ListFilter`) with canonical resource binding (`SW510`, while pure self-session routes declare `AuthzScope.SelfPrincipal`), valid stratified policy references (`SW511`), and sound filter plan (`SW512`); verify `read_only_projection` queries bind 1:1 to `success_schema_id`'s non-`@secret` `Exact Mirror` columns under `READ ONLY` execution with `AlwaysAllow` or `Exact` SQL-pushed filter plans only (`SW207`); apply the static replay-safety gate above to each enabled policy independently (`SW208`).
5. **Memory Budget & `ParkSafe` Verification (`INV-M8`):** Verify every parked continuation satisfies `ParkSafe` (`SW106`) and fits within fixed 256-byte `PendingSlot` storage unless explicitly declared as `BudgetedPark(blocks)` (`SW210` — silent runtime overflow into 64 KiB `BlockPool` blocks is forbidden). Sum per-worker fixed pools, `PendingSlot` tables, `BudgetedPark` blocks, connection slots, emergency refusal slabs, and worst-case route reply budgets against worker capacity; fail boot before binding any socket if overcommitted.
6. **Total Capability-to-Obligation Auto-Derivation:** Walk the **total stage closure** (`OperationSpec.required_ports ∪ middleware_ids[*].required_ports ∪ extractors[*].required_ports ∪ defer_hooks[*].required_ports`) + `TransportKind` so extractors and `defer_hooks` can never smuggle untracked side effects:

| Transitive Capability | Auto-Derived Obligations (No Manual `targets.json`) |
|---|---|
| `DbRead` | Connection checkout budget, cursor borrow scope, timeout cancellation |
| `DbTx` | Rollback on `Fail`/`Abort`, uncertain commit handling, non-pipelined serial tx boundary |
| `DurableEnqueue` | `LocalReceipt` vs `CommittedReceipt` distinction, payload copy-out (`INV-M3`), stale-ack fencing |
| `OutboundHttp` | Origin-keyed pool isolation, absolute deadline propagation, idempotency-gated retry budget |
| `ServerStream` (SSE) | Zero-spin idle disarm, `TimerWheel` heartbeat, bounded slow-consumer drop/disconnect, lone-CR sanitization |
| `Duplex` (WS) | Pre-buffer frame length rejection (`1009`), CSWSH `Origin` check, in-place unmask + UTF-8 check, backpressure watermark |
| `Http2` / `Http3` | Multiplexed stream/conn flow-control bounds, Rapid-Reset / flood caps, stream-isolated `Cancel` propagation |

7. **Per-Worker `!Send` Materialization & Capability Projection (Actix-web + Zero-Ambient-Authority Model):** On `Runtime.start()`, each pinned worker core receives a read-only pointer to the frozen `.rodata` `AppPlan` and materializes its own core-private `RuntimeContext` (DB sub-pool, HTTP client sub-pool, `BlockPool`, `SlotPool`, `TimerWheel`, `CoreMetrics`, cached `Date:` slab). Handlers, extractors, middleware, and `defer_hooks` never receive the raw `RuntimeContext`; each stage receives a zero-cost capability-masked `FromRef` projection exposing strictly its declared `required_ports`. **Zero `Arc`, zero cross-core locks, zero ambient authority on any request.**

---

### 4.1 Published wire compatibility · SW215

> **Finalized · 2026-12-19 · Decision 9.** Gate publication on an offline comparison against immutable schema
> exports from every supported release. SW215 still needs paired observations of
> a compatible addition and an incompatible removal against the same baseline.
> Publication remains blocked when required comparison evidence is missing.

Freeze compares every exported event, webhook, error, admin, HTTP and codec schema
against the immutable, digest-pinned schema exports of supported releases. Key the
history by (producer namespace, stable type, major). Derive candidates from the same
frozen descriptors used for emission. A missing baseline is allowed only for a declared
first publication confirmed absent from the release inventory. Missing history,
ambiguous lineage, incompatible removal or an unknown comparison blocks publication.
No mutable second manifest or network lookup is required at runtime.

Apply [validator Req 50](../sweet-validator/requirements.md) to **each** retained
version. Require both directions wherever mixed deployments can read and write.
Treat renamed fields, newly mandatory values, narrowed ranges, changed nullability,
unknown enum variants and changed defaults as breaking unless the declared direction
can still read every permitted message with the same semantics. Adding an optional
field also breaks a strict old reader. Check the actual wire layout before defaults.
Compare deletions using the previous export as well as additions using the new one.

For example, making `currency` required in `invoice.paid.v1` fails with the field
path, producer, reader version, direction and repair. Publish `v2` alongside `v1`
and keep both routes and readers until [lifecycle Req 11](../sweet-lifecycle/requirements.md)
allows retirement. A major bump alone cannot retire the old route. Changes to error
retryability, conflict meaning, authorization or event timing also require behavioral
review under AX-04, even with an identical byte layout.

## 5. Profile-Stratified Hybrid Lowering & CPU Frontend Packing (The Chosen Ones Architecture)

Naive AOT frameworks hit a severe hardware cliff at 300–1,000 endpoints: monomorphizing every route's middleware, validator, JSON parser, and serializer inflates hot `.text` to 4–12 MiB, thrashing the **32 KiB L1i cache**, **Decoded Stream Buffer (µop cache)**, **Branch Target Buffer (BTB)**, and **iTLB (64–128 4 KiB entries)**.

Sweet eliminates this cliff structurally via **three coupled lowering rules**:

### 5.1 Tier-A Default: Compact `.rodata` Tables + One L1i-Resident SIMD Core
- By default, `SchemaNode` validation, fused JSON decoding, `Exact Mirror` filtering, and JSON serialization lower into **compact, flat `.rodata` descriptor bytecode/tables** (typical route descriptor: **64–256 bytes** in `.rodata`, never touching L1i!).
- **One single shared SIMD/SWAR engine (`< 4 KiB` total machine code)** executes those descriptors for all routes, staying permanently resident in L1i and the µop cache even at **10,000 routes**.
- Cold paths (RFC 9457 error formatting, schema mismatch path construction, overflow shedding, slow-path unescaping) are explicitly marked `@noinline` / `.text.sweet.cold` so they never pollute hot cache lines.

### 5.2 Tier-B Selective Specialization: Top-K `@hot` / PGO-Guided Monomorphization
- Operations explicitly annotated `@hot` or identified by LLVM PGO / BOLT profiles as carrying the top traffic share (e.g., top 16–32 endpoints covering 80–95% of RPS) lower into **fully specialized, zero-table direct machine code** with pre-baked `.rodata` HTTP status+header prefixes and inline JSON fragment writers.
- **Hard Code-Size Guard:** Total specialized + framework hot code placed in `.text.sweet.hot` is capped by a configurable build budget (default **≤ 1.5 MiB**, target active hot core **≤ 24 KiB**). Exceeding the cap emits a build diagnostic and demotes lower-weight routes back to Tier-A table execution.

### 5.3 Hot text placement and mapping evidence
Group hot code as an optional linker optimization. Alignment and section size alone
prove neither huge-page backing nor the number of TLB entries used. Budget for base
pages. Record the final link map, live executable mapping and page sizes during load
before claiming huge-page coverage. Missing or mixed evidence leaves the optimization
unconfirmed. Keep ordinary executable mappings as the fallback. Do not relocate live
code by copying arbitrary instructions or weakening write/execute protections.

---

## 6. Memory Ownership, Allocation Strategy & Component Interactions

### 6.1 Ownership Contract (`INV-M1..M8`)

| Artifact / Object | Owner | Allocation Tier | Lifetime & Reclamation | Error / Cancel Path |
|---|---|---|---|---|
| `AppPlan`, `SchemaTable`, MPH/Radix tables, `.rodata` prefixes & emergency slabs | Process | Process-static (`.rodata` / `mprotect(PROT_READ)`) | Never freed (rebuilt on full reload only) | n/a |
| `RuntimeContext` (worker ports, sub-pools, cached `Date:`) | Worker core | Startup core-local reservation (`!Send`) | Core teardown (`sweet-lifecycle` reverse waves) | Fatal pre-socket on init failure |
| `RequestParts` views (`StringSpan` captures, known-header index) | Receive buffer / `RequestArena` | Borrowed views (`INV-M5`) | Pinned by `RequestRunner` across call; die at explicit `RequestArena` reset or receive-buffer return | Identical single completion path |
| `RequestArena` (scratch, decoded struct, unescaped strings) | Reactor request runner (`INV-M2`) | Core `BlockPool` (64 KiB base block) | Reset immediately on sync completion **OR before parking in `PendingSlot`** (Law 6; never via Mojo ASAP drop) | Identical reverse-cleanup + reset |
| `PendingSlot` (`ParkSafe` continuation, owned args, `TraceContext`, deadline) | Worker `SlotPool[PendingSlot]` | Core `SlotPool` (`<= 256 B` fixed; explicit `BudgetedPark` blocks if declared) | Unwinds immediately on completion, peer reset, timeout, or drain; quarantined off free list while `inflight_io_refs > 0` (`INV-M4`) | 32-bit non-zero generation (`Waker(slot, gen)`) + `@secret` wipe on release |
| Outbound TX write slab (128 B headroom + body) | Connection / worker TX pool | Core `BlockPool` / `SlotPool` | Returned after final `send` or `io_uring` `CQE_F_NOTIF` (`INV-M4`) | Quarantined in `retiring` ledger until kernel retirement |
| `semantic-graph.v1.json` & OpenAPI 3.1 snapshot | Offline build output / CLI / LSP | Build artifact (outside worker memory) | Atomic snapshot swap; never loaded into request workers | Never affects runtime behavior |

### 6.2 Allocation & Zero-Copy Budget
- **Sync fast path (Profile A hit/miss/4xx/valid JSON POST ≤ 64 KiB):** **0 general heap allocations/request** `[design target]`; ≤ 2 amortized `BlockPool` refills worst case.
- **Parked I/O path (10,000 concurrent slow DB/HTTP requests/core):** **256 B/request** (`~2.5 MiB` total/core vs `640 MiB` if 64 KiB arenas were pinned across waits) `[design]`.
- **Metadata/AX overhead on request path:** **0 bytes, 0 instructions** `[design]`, verified by binary-equality test on `doc_digest`-only edits.

### 6.3 Cross-Package Interactions
- **`sweet-http2`, `sweet-http3`, `sweet-websocket`, `sweet-sse`:** All four consume `OperationSpec.transport` (`Unary | ServerStream | Duplex`), `AppPlan` routing/auth/extraction, `PendingSlot` cancellation, and 128-byte headroom TX slabs — **zero duplicate routers or handlers**.
- **`sweet-validator`:** Compiles every `SchemaNode` into the shared `.rodata` descriptor table (Tier-A) or specialized codec (Tier-B) and owns Pydantic/Settings parity ([sweet-validator/design.md](../sweet-validator/design.md)).
- **`mojo-orm`:** Consumes `SchemaNode` field metadata for typed queries, operator validation, `@secret` redaction, and `read_only_projection` direct-to-wire PG→JSON transcoding.
- **`sweet-observability`:** Derives its `CardinalityGuard` operation-ID allowlist directly from `AppPlan`'s stable `op_id` list at freeze time.
- **`sweet-agent-experience`:** Reads the frozen `semantic-graph.v1.json` projection directly; `manifest.mojo` and manual `targets.json` are superseded.

---

## 7. Performance Targets & Measurement Method

All benchmarks obey **Constitution Principle IV** (open-loop `wrk2`, ≥ 100k samples/point, p50–p99.999, **≤ 3% stdev gate**, allocation counter enabled):

| Benchmark | Workload | Acceptance Target |
|---|---|---|
| **B-IR-1 (Route Scale & L1i Cliff)** | Profile A mixed workload at **1, 10, 100, 500, and 1,000 distinct routes** (each with 5-field schema + auth + JSON response) | Throughput drop from 10 → 1,000 routes **≤ 15%** `[design target]`; L1i miss rate and iTLB misses published via `perf stat`; Profile-Stratified Hybrid Lowering MUST beat naive full monomorphization at 500+ routes before Tier-B auto-promotion widens |
| **B-IR-2 (Detached `PendingSlot` Scale)** | 10,000 concurrent parked requests/core (25 ms simulated DB delay) | Worker RSS stays within `SlotPool` formula (**< 64 MiB/core** for parked state) `[design target]`; 0 heap allocations after warm-up |
| **B-IR-3 (Metadata Zero-Overhead)** | Edit `summary`/`description`/`examples` on 100 operations; rebuild | Identical `.text.sweet.hot` hash; 0% throughput/latency delta `[design]` |
| **B-IR-4 (Exact Mirror Overhead)** | 5-field JSON response with `exact_mirror = true` vs unchecked | Overhead **≤ 2%** on Profile A p50 `[design target]` (matching Elysia 1.3 Exact Mirror bar) |

---

## 8. Agentic Experience (AX) Contract

- **One Edit, Global Coherence:** Tightening a field bound (e.g., `users.get` `id <= 7`) in the single `OperationSpec` atomically updates dispatch, validation, OpenAPI 3.1, `sweet inspect users.get --json`, `sweet diff`, and `sweet impact`.
- **Zero-Drift Build Fingerprint:** Both the compiled binary (`/status` admin endpoint) and `semantic-graph.v1.json` embed `(code_digest, doc_digest, toolchain_pin, target_triple)`. Any mismatch fails `sweet check` and `sweet replay` closed.
- **Deterministic Offline Diagnostics:** `SW101` (missing port + full edge path), `SW102` (cycle path), `SW103` (duplicate provider), `SW104` (scope escape), `SW105` (undeclared capability / ambient authority bypass), `SW106` (non-`ParkSafe` view/pointer crossing into `PendingSlot`), `SW201` (unmapped `Fail(E)` tag), `SW202` (duplicate body consumer), `SW203` (route shape conflict), `SW204` (discarded linear `Outcome[A, E]`), `SW205` (non-constant-time `Secret[T]` comparison), `SW206` (security guard stripped by `Standalone` without `public_unauthenticated = True`), `SW207` (`read_only_projection` Direct-to-Wire schema/mutation/`Superset`-authz violation), `SW208` (failed replay-safety gate for retry, hedge or early data), `SW209` (`UInt16` radix-node or `max_head_bytes` overflow), `SW210` (unbudgeted `> 256 B` `PendingSlot`), `SW215` (incompatible or missing published schema history), `SW301` (N1 forbidden dependency), `SW302` (unsupported capability), `SW504`–`SW507` (`sweet-auth` crypto/CSRF/OIDC/`AuthPolicy.Strict` freeze checks), `SW510`–`SW512` (`sweet-auth` `AuthzContract`/policy/filter freeze checks).

---

## 9. S1 Stability & Implementation Hold

Under [S1](mojo-stability.md), **all Mojo implementation of `CanonicalOpIR` and `Outcome[A, E]` is held** pending Modular `@stable` markers for sum-type/union storage, pointer layout, and metaprogramming primitives. Every invariant, JSON snapshot schema, lowering contract, and diagnostic code in this specification is syntax-independent and ready to drive both external tooling and future S1-cleared Mojo slices.

---

## 10. Evidence & Traceability

- **Bootstrap observations:** [src/sweet/core/result.mojo](../../../src/sweet/core/result.mojo), [src/sweet/ax/manifest.mojo](../../../src/sweet/ax/manifest.mojo), [src/sweet/server/http.mojo](../../../src/sweet/server/http.mojo), [experiments/endpoint.mojo](../experiments/endpoint.mojo).
- **Philosophy & framework basis:** [philosophy.md](philosophy.md) (Laws L1, L2, L4, L6, L7), Axum `0.8.9` (`FromRequestParts`/`FromRequest`/`FromRef`), Actix-web `4.x` (per-worker `!Send` factories), Elysia v2 `2.0.0-rc.4` (`Ref:Rain`, `Exact Mirror`, Sucrose, RFC 9457, AOT dry-run), EffectTS (`<A, E, R>`, `Exit`, `Layer`, `Scope`), Bakhvalov (*Performance Analysis and Tuning on Modern CPUs* — TMA L1i/µop-cache/iTLB/HugePages).
- **Cross-linked package owners:** [sweet-memory](../sweet-memory/design.md), [sweet-validator](../sweet-validator/design.md), [sweet-lifecycle](../sweet-lifecycle/design.md), [sweet-observability](../sweet-observability/design.md), [sweet-agent-experience](../sweet-agent-experience/operation-manifest.md), [sweet-http2](../sweet-http2/design.md), [sweet-http3](../sweet-http3/design.md), [sweet-websocket](../sweet-websocket/design.md), [sweet-sse](../sweet-sse/design.md).
