# Requirements Document: Sweet API Framework

## Introduction

Sweet is a batteries-included Mojo framework built around typed operations governed by [Sweet Engineering Philosophy](philosophy.md) and ONE [Canonical Operation IR](operation-ir.md). A developer or agent should see each operation's inputs, success, closed expected failures, required ports, transport kind (`Unary | ServerStream | Duplex`), and ownership costs before running it. The [design](design.md) defines how these compose. The [roadmap](implementation-roadmap.md) defines workloads and release gates. Targets here describe intended behavior.
[S1](mojo-stability.md) and Req 27 take precedence over implementation instructions.
[Decision N1](native-migration.md) and Req 26 govern every package, optional feature and fallback.

## Glossary

- **Sweet**: The high-performance API framework being specified
- **Handler**: A function that processes HTTP requests and returns responses
- **Middleware**: A component that intercepts and processes requests/responses in the pipeline
- **Router**: The component that matches incoming request paths to handlers
- **Reactor**: The async I/O event loop managing network operations
- **Parser**: The HTTP protocol parser that converts raw bytes to structured requests
- **Arena**: A bounded bump allocator with scoped cleanup
- **ROP**: Railway Oriented Programming, an error handling pattern using Result types
- **SIMD**: Single Instruction Multiple Data, vectorized CPU instructions
- **AOT**: Ahead-of-Time compilation
- **SPSC**: Single Producer Single Consumer queue
- **DFA**: Deterministic Finite Automaton
- **StringSpan**: An immutable text view tied to a live buffer epoch
- **Plugin**: An encapsulated, reusable component that extends framework functionality
- **Task_Queue**: The background task processing system
- **Cron_Scheduler**: The time-based job scheduling system
- **Validator**: A component that checks data against schema constraints
- **Serializer**: A component that converts data structures to/from JSON

## Requirements

### Requirement 1: HTTP Request Processing

**User Story:** As an API developer, I want to handle HTTP requests efficiently, so that my API can serve high traffic with low latency.

#### Acceptance Criteria

1. Each connection SHALL own incremental HTTP/1.1 parser state. A read may yield zero, one or many messages. Retain the unconsumed suffix.
2. THE parser SHALL expose bounded byte views into live receive storage and copy only fragmented or retained fields into budgeted storage.
3. V1 SHALL use a scalar incremental Mojo implementation of HttpParser. Apply the N1 framing gate before release and G-PARSE before enabling SIMD.
4. WHEN framing is malformed, return a typed parse failure, reject ambiguous lengths and close the connection. Exercise P-S1–4 in [tasks](tasks.md).
5. Support GET, POST, PUT, DELETE and PATCH. Preserve the actual method and target through dispatch.
6. Validate field names and values against HTTP grammar before text decoding. Match names case-insensitively. Enforce byte limits during parsing, including chunked bodies and trailers.
7. Separate path and query before decoding. Parse requested fields lazily. Keep response order on persistent connections and never reinterpret unread body bytes as a new request. Follow [RFC 9112](https://www.rfc-editor.org/rfc/rfc9112.html).

### Requirement 2: Route Matching and Dispatching

**User Story:** As an API developer, I want to define routes with path parameters, so that I can build RESTful APIs with clean URLs.

#### Acceptance Criteria

1. THE builder SHALL freeze an immutable method and path index before serving. Static inputs support specialization. Boot values use the same matching rules.
2. Match complete paths by literal, parameter, then terminal wildcard precedence independent of registration order.
3. Return 404 on a path miss and 405 with Allow on a known but disallowed method for the winning path.
4. Support literal routes including the root.
5. Support named, nonempty, single-segment parameters such as `/users/:id`.
6. Support a terminal wildcard such as `/static/*` matching the remaining suffix. Reject conflicting normalized shapes for a method with both source locations.
7. Store captures as bounded offsets into a live buffer. Decode typed fields on demand without a per-request dictionary.
8. Bound segment count, captures and search work for each accepted table. Benchmark shared prefixes, worst-case misses and build cost per the roadmap.

### Requirement 3: Request Validation

**User Story:** As an API developer, I want to validate request data against schemas, so that invalid data is rejected before reaching my business logic.

#### Acceptance Criteria

1. WHEN a validation schema is defined, THE Validator SHALL compile it at build time
2. WHEN validating a request, THE Validator SHALL check declared fields within input and error limits
3. WHEN validation fails, THE Validator SHALL return a ValidationError with field-level details
4. WHEN validation succeeds, THE Validator SHALL return the validated data structure
5. THE Validator SHALL support string constraints (min_length, max_length, pattern)
6. THE Validator SHALL support integer constraints (min_value, max_value)
7. THE Validator SHALL support nested object validation
8. THE Validator SHALL support array validation
9. THE Validator SHALL precompute schema decisions and measure remaining runtime work. Bound error count, depth and rendered bytes per [validator](../sweet-validator/requirements.md)

### Requirement 4: JSON Serialization

**User Story:** As an API developer, I want to serialize and deserialize JSON efficiently, so that my API can handle JSON payloads with minimal overhead.

#### Acceptance Criteria

1. WHEN serializing a data structure, THE Serializer SHALL produce valid JSON
2. WHEN deserializing JSON, THE Serializer SHALL parse it into the target data structure
3. WHEN serializing strings, THE Serializer SHALL properly escape special characters
4. V1 SHALL use a Mojo reader and writer with explicit input lifetime, bounded scratch and the [N1 JSON profile](native-migration.md#http-and-json).
5. THE Serializer SHALL write into bounded owned buffers and handle overflow explicitly. SIMD is optional
6. FOR ALL values in a declared round-trippable schema, THE Serializer SHALL satisfy the round-trip property: deserialize(serialize(obj)) equals obj
7. WHEN JSON is invalid, THE Serializer SHALL return a descriptive JsonError

### Requirement 5: Middleware Pipeline

**User Story:** As an API developer, I want to use middleware for cross-cutting concerns, so that I can implement logging, authentication, and CORS without duplicating code.

#### Acceptance Criteria

1. WHEN middleware is registered, THE Middleware_Chain SHALL execute it in registration order
2. WHEN processing a request, THE frozen `sweet-guard` pre-router perimeter SHALL execute before routing, while per-operation `middleware_ids` execute post-routing in the single 7-phase pipeline ([operation-ir.md](operation-ir.md) §3.3.1)
3. WHEN processing a request, THE Middleware_Chain SHALL invoke pre_handler hooks before the handler
4. WHEN processing a response, THE Middleware_Chain SHALL invoke on_response hooks in reverse order
5. WHEN an error occurs, THE Middleware_Chain SHALL unwind entered stages in reverse order and select at most one error response
6. WHEN middleware returns an error, THE Middleware_Chain SHALL short-circuit and skip remaining middleware
7. THE Middleware_Chain SHALL allow middleware to transform requests and responses
8. THE Middleware_Chain SHALL allow middleware to share state via the request context
9. Middleware SHALL be the request pipeline ONLY: typed continue or short-circuit result, ordered and comptime-registered; middleware SHALL carry no lifecycle (no init/start/stop) and SHALL cause no registration side effects — **Amended:** 08a §3.2 MP-1 / DR-13 (middleware vs plugins split; middleware never runs outside the request pipeline)

**Amended:** 08a §3.2 MP-1 / DR-13 — lifecycle moved to Req 14 (plugins); per-route/global attach retained; compile-time auditable ordering.

### Requirement 6: Error Handling

**User Story:** As an API developer, I want explicit error handling with Railway Oriented Programming, so that errors are handled consistently and safely.

#### Acceptance Criteria

1. Each operation SHALL declare its success type `A`, closed set of expected error tags `E`, and required ports `R` in ONE `OperationSpec` ([operation-ir.md](operation-ir.md)). The hot path uses a closed three-exit `Outcome[A, E]` (`Ok(A) | Fail(E) | Abort(AbortCause)`). Legacy raises convert at the adapter.
2. `Outcome[A, E]` SHALL store a single tag and in-place active alternative, including for move-only values (`OUT-1`, `OUT-2`). Dual-`Optional` `Result` layouts permitting empty or simultaneous payloads are prohibited.
3. Each expected failure SHALL carry a stable tag, RFC 9457 Problem Details mapping (`application/problem+json`), and bounded value-blind typed details (rendered `{pointer, code, expected}` `errors[]` capped at `<= 4 KiB` with zero raw input value echo). Do not expose arbitrary exception text, stack traces, or `cause` in production.
4. Map transforms only `Ok(A)`. Preserve the identity and composition laws.
5. `and_then` skips its callback on `Fail(E)` or `Abort` and preserves all unhandled error tags and port requirements.
6. Middleware SHALL add its own possible failures. Recovery (`.recover()`) removes only the `Fail(E)` tags it actually handles and SHALL NEVER swallow `Abort` (cancellation, timeout, shedding, or defect; `OUT-4`).
7. `AppPlan.freeze()` SHALL reject any public failure tag without a mapper (`SW201`) and any implementation returning an undeclared failure (`SW202`); single-consumer `FromRequest` body extraction is enforced structurally by `OperationSpec.body_mode` (`<= 1`). Apply the closest scoped mapping once, then global fallback for unmatched failures.
8. NotFound maps to HTTP 404.
9. BadRequest maps to HTTP 400.
10. Unauthorized maps to HTTP 401 with the configured challenge.
11. Internal defects map to a sanitized 500 if still writable. Interruption is a separate exit, never an ordinary domain error. See Req 20.

### Requirement 7: Memory Management

**User Story:** As an API developer, I want efficient memory management, so that my API doesn't waste resources on allocation overhead.

#### Acceptance Criteria

1. Use [sweet-memory](../sweet-memory/requirements.md) as the single allocator and ownership law for all packages.
2. Allocation beyond an enforced cap SHALL fail explicitly. Reserve a bounded error response outside request scratch.
3. The request runner SHALL execute cleanup exactly once on success, error or cancellation. Only the empty single-block rewind is constant time.
4. Bounds-check alignment, addition and remaining capacity before advancing.
5. Detach or finish all borrowers before reset. Outstanding I/O and queued messages own independent storage.
6. Default request scratch is 8 KiB soft and 64 KiB hard. Count used bytes separately from reserved backing blocks. Reference requests SHALL incur zero non-arena framework heap calls after warm-up, including enabled telemetry.

### Requirement 8: Async I/O Operations

**User Story:** As an API developer, I want non-blocking I/O, so that my API can handle many concurrent connections efficiently.

#### Acceptance Criteria

1. Each worker SHALL run one reactor. Use Mojo over nonblocking Linux sockets and epoll as the baseline. Gate the direct io_uring adapter separately.
2. Probe required operations and flags at startup. In automatic mode select epoll if io_uring is unavailable. Reject an explicitly required but unavailable backend. Expose the selected backend and reason.
3. Keep per-connection read state and backpressure independent.
4. Handle partial writes, completion errors and slow readers with bounded per-connection pending bytes.
5. On close, detach request waiters and retire outstanding resources per the original operation's terminal completion.
6. Bound batches and work per turn so a busy socket cannot starve deadlines.
7. Expose TCP_NODELAY as a configuration option.
8. Probe optional transport features independently under the [server selection rules](../sweet-server/design.md#42-accept-strategies). Keep SQPOLL off unless explicitly requested. Gate `SO_INCOMING_CPU` separately from listener selection. Preserve the V1.3 measurement decision in DR-29.
9. Compare SO_REUSEPORT and shared-listener EPOLLEXCLUSIVE at V1.3 on compatible backends. Start with SO_REUSEPORT. Record fairness and tails before freezing the default (DR-29).

### Requirement 9: Thread-Per-Core Architecture

**User Story:** As an API developer, I want predictable performance under load, so that my API doesn't suffer from lock contention or cache coherency issues.

#### Acceptance Criteria

1. WHEN the server starts, THE Sweet SHALL create one worker thread per configured core
2. WHEN a connection arrives, THE Kernel SHALL distribute it to a worker core via the configured accept strategy (initially SO_REUSEPORT; measured A/B decides the frozen default — Req 8.9 / DR-29)
3. WHILE processing a request, THE Worker SHALL use only its own memory and resources
4. ordinary local dispatch SHALL require no cross-core lock. Bound and account for explicit messages
5. WHEN multiple cores are active, THE framework SHALL report scaling efficiency against one worker under profile D
6. THE Sweet SHALL maintain per-core Block/Slot pools with per-request arenas carved from them (allocation core == free core; INV-M1..M8 of the memory law bind — `.kiro/specs/sweet-memory/`) — **Amended:** 02-memory-architecture §3.6 MEM-1 / DR-07
7. THE Sweet SHALL maintain separate connection pools per core

### Requirement 10: Background Task Processing

**User Story:** As an API developer, I want to offload long-running work to background tasks, so that my API responses remain fast.

#### Acceptance Criteria

1. WHEN a task is enqueued from a request, the enqueue SHALL be non-blocking for the request path
2. Task storage, delivery semantics, retries, dead-lettering, and durability are specified by the dedicated package spec: **`.kiro/specs/sweet-tasks/`** (two-tier durability: in-process intent ring at-most-once + PG-backed lease/ack queue at-least-once; Broker trait; no result backend in V1)

**Amended:** 06-runtime-services §A.3 TQ-1 / DR-10 — this requirement's former inline criteria (local deque, SPSC+Redis fallback, max_retries, dead letter queue, exponential backoff, at-least-once guarantee) are superseded by the sweet-tasks spec (which also absorbs former Req 20.7's retry-with-backoff wording: full jitter, cap 600 s, max_attempts 5). The in-process intent ring is **at-most-once** until the flusher commit — that caveat is normative in sweet-tasks.

### Requirement 11: Scheduled Job Execution

**User Story:** As an API developer, I want to schedule recurring jobs with cron expressions, so that I can automate periodic tasks.

#### Acceptance Criteria

1. Cron parsing, scheduling, persistence, and job-store behavior are specified by the dedicated package spec: **`.kiro/specs/sweet-scheduler/`** (per-core hashed timing wheel as shared substrate; comptime cron with Vixie numbering, 0=Sunday; misfire enum; `max_instances=1`; MemoryJobStore V1)
2. The timer wheel substrate SHALL be shared: request timeouts, SSE keep-alives, and retry timers dispatch through the same wheel (no per-component timers)

**Amended:** 06-runtime-services §B.3 SJ-1 / DR-11 — the former inline criteria (min-heap, cron parse/reschedule, job-store persistence) are superseded by the sweet-scheduler spec.

### Requirement 12: HTTP Client

**User Story:** As an API developer, I want to make HTTP requests to external services, so that my API can integrate with other systems.

#### Acceptance Criteria

1. Follow [the HTTP client requirements](../sweet-http-client/requirements.md) for origin isolation, asynchronous DNS, connection limits, backpressure and streaming.
2. The typed client port SHALL expose expected failures, replay policy and absolute deadline to callers. Blocking calls on the reactor are prohibited.

### Requirement 13: Structured Logging

**User Story:** As an API developer, I want structured logging with key-value fields, so that I can easily search and analyze logs.

#### Acceptance Criteria

1. Follow [the logger contract](../sweet-logger/requirements.md) for levels, source, timestamps, redaction, sinks and overload behavior.
2. The producer SHALL copy dynamic fields to owned slots before request reset. Include trace and operation identity in request logs.

### Requirement 14: Plugin System

**User Story:** As an API developer, I want to use plugins for common functionality, so that I don't have to implement features like CORS and authentication from scratch.

#### Acceptance Criteria

1. WHEN a plugin is registered, THE Plugin_Registry SHALL invoke its register method
2. WHEN the server starts, THE Plugin_Registry SHALL invoke on_startup for all plugins
3. WHEN the server stops, THE Plugin_Registry SHALL invoke on_shutdown for all plugins
4. THE Plugin SHALL be able to register routes during registration (via comptime registration into route tables)
5. THE Plugin SHALL be able to register middleware into named middleware slots (Req 5) during registration
6. THE Plugin SHALL be able to provide services through the DI layer (Req 15) and declare comptime `depends_on` dependencies
7. Sweet SHALL provide CORS and rate limiting. Enable JWT authentication only with reviewed Mojo signature verification per N1. Reject unsupported configurations before startup.
8. Plugins SHALL be **build/init-phase composition units**: a plugin SHALL NOT run code inside the request path except through middleware it registered; a plugin's request-path behavior SHALL be fully described by (and auditable at compile time from) its registered middleware — **Amended:** 08a §3.2 MP-1 / DR-13
9. Fastify-style runtime encapsulation contexts SHALL **not** be ported: a plugin's routes/middleware/services are namespaced at compile time (module system isolation) — **Amended:** 08a §3.2 MP-1 / DR-13
10. Error-mapper inheritance: a global error mapper SHALL handle only failures left unmapped at pipeline end; a plugin MAY install a scoped error mapper for the comptime-known route subtree it registered (Fastify's root-error-handler inheritance behavior, expressed as comptime route-subtree scoping instead of runtime encapsulation) — **Amended:** 08a §3.2 MP-1 / DR-13
11. A long-lived resource-providing plugin (pool, cache, scheduler) SHALL conform to the service-shaped capability contract: one `Service` trait (lifecycle: init/start/stop) + one `Plugin` trait (composition) + DI wiring between them, with metadata for the admin surface; no `inject` parameter, no subprocess build — **Amended:** 08a §3.7 / DR-13

**Amended:** 08a §3.2 MP-1 / DR-13 — the middleware/plugins split: middleware = request pipeline (Req 5, no lifecycle); plugins = init/build-phase composition (routes, middleware slots, services, `depends_on`, init/start/stop).

### Requirement 15: Dependency Injection

**User Story:** As an API developer, I want dependency injection for services, so that my handlers can access databases and caches without manual wiring.

#### Acceptance Criteria

1. Providers SHALL declare output port, inputs, startup failures and lifetime. Build a checked graph. Initialize worker instances once per worker.
2. Construct worker providers in dependency order. No worker factory runs per request.
3. A missing port SHALL fail the build with the operation ID and full dependency path. Reject conflicting providers unless an explicit override selects one.
4. Use explicit typed arguments or a narrow Env as the baseline. Defer @inject until S1 and SP-1 pass in that order.
5. Report cycles at build time with every edge in the cycle.
6. Freeze bindings before serving. No runtime string resolution or ambient current request is permitted.
7. Request-local values SHALL remain scoped. Reject a longer-lived provider retaining a shorter-lived value. Finalize external resources before arena reset.
8. Tests SHALL substitute adapters at composition without editing the handler or acquiring production resources.
   Claims based on a substitute require the shared semantic cases in [PLG-11](../sweet-plugins/requirements.md).
9. Inspect and admin status SHALL expose the same resolved port graph. Only live status adds runtime state.
10. Constructor changes for SP-1 SHALL preserve the public operation and provider interface (DR-14 and the owner-approved constructor-swap invariant).

### Requirement 16: OpenAPI Documentation

**User Story:** As an API developer, I want automatic OpenAPI documentation, so that API consumers can understand my endpoints without manual documentation.

#### Acceptance Criteria

1. THE OpenAPI_Generator SHALL use the stable operation ID and the same route metadata as dispatch and inspect
2. WHEN generating OpenAPI spec, THE OpenAPI_Generator SHALL include all registered routes
3. WHEN generating OpenAPI spec, THE OpenAPI_Generator SHALL include path parameters
4. WHEN generating OpenAPI spec, THE OpenAPI_Generator SHALL include request body schemas
5. WHEN generating OpenAPI spec, THE OpenAPI_Generator SHALL include success and public failure schemas, including middleware and validation failures
6. THE Sweet SHALL serve the OpenAPI specification at /openapi.json
7. THE OpenAPI_Generator SHALL produce valid **OpenAPI 3.1** JSON (an explicit lossy OpenAPI 3.0 projection may be requested via CLI flag only)
8. THE OpenAPI generator, JSON-Schema generator, and validator SHALL derive from **ONE frozen `AppPlan`** (`OperationSpec` + `SchemaNode` in `CanonicalOpIR`); a gateway/composition feature is a no-go for V1 (an optional V2 reverse-proxy capability must fail fast on path collisions, naming both owners) — **Amended:** 08a §3.4 / DR-03 (owner-ratified gateway verdict)

9. Preserve security grouping. Require all schemes in one security requirement object and accept any one complete alternative in the array. An anonymous alternative must be deliberate. Preserve operation overrides separately from inherited policy.
10. Validate the emitted document as OpenAPI 3.1 data offline and compare authorization outcomes to the frozen policy. A document that splits two mandatory credentials into alternatives must fail even when schema-valid. Keep the checker outside the application build.

### Requirement 17: Configuration Management

**User Story:** As an API developer, I want to configure server settings, so that I can tune performance and behavior for my deployment environment.

#### Acceptance Criteria

1. WHEN creating a server configuration, THE Sweet SHALL validate all settings
2. IF the port is outside the range 1-65535, THEN THE Sweet SHALL return a validation error
3. IF num_workers is less than 1, THEN THE Sweet SHALL return a validation error
4. Reject TLS configuration without a reviewed Mojo provider or required certificates and keys. Never downgrade to cleartext.
5. THE Sweet SHALL support configuration of host, port, and num_workers
6. THE Sweet SHALL support configuration of io_uring_entries, tcp_nodelay, tcp_quickack, so_reuseport, and backlog
7. When the TLS capability is present, support certificate and key paths.
8. THE configuration cascade SHALL resolve `comptime defaults < .env file < OS environment < CLI args`, merged exactly once at boot; an `env_precedence = "env_wins" | "dotenv_wins"` escape hatch SHALL exist (default `env_wins`) with a loud boot warning in `dotenv_wins` mode — **Amended:** 06-runtime-services C-A1 / DR-08 (verified re-statement of the owner's written cascade — documentation clarity, zero behavior change; docs/research/11 §4)
9. THE developer SHALL declare a typed configuration schema. Parse once at boot (prefix-matched OS env with `SWEET_` prefix and nested `__` delimiter); unknown `.env` keys SHALL produce a boot warning; unknown OS env keys SHALL be ignored (namespaced by prefix) — **Amended:** 06-runtime-services C-A2 / DR-08
10. WHEN validation fails (type mismatch, range, missing `@required`, criteria 2-4), THE engine SHALL return `Err(ConfigError{domain, hint})` and the entrypoint SHALL print the diagnostic and `exit(1)` **before binding any socket** — **Amended:** 06-runtime-services C-A3 / DR-08
11. When the cascade completes, publish an immutable process-lifetime configuration view. If using `mprotect(PROT_READ)`, isolate dedicated pages including referenced data. Never protect a shared allocator page. Verify typed immutability separately — **Amended:** 06-runtime-services C-A4 / DR-08
12. THE engine SHALL NOT mutate the frozen configuration after boot; reload (`SIGHUP`/admin `reload`) SHALL run the drain-and-restart path (validate → rollback-or-drain → rebuild) — hot reload by in-place mutation SHALL NOT exist; the no-hot-reload list SHALL be normative documentation (`num_workers`/core count, arena/block-pool sizes, `io_uring_entries`, connection-pool sizes, TLS cert/key paths, scheduler job table, metric label schemas) — **Amended:** 06-runtime-services C-A5 / DR-08
13. Fields marked `@secret` SHALL be redacted in: `/config` admin output, validation diagnostics (name only), logger slot-writes (logger sensitive-field serializer), and OpenAPI/debug dumps; `.env` permission guidance (0600) SHALL be documented — **Amended:** 06-runtime-services C-A6 / DR-08
14. Validation knobs SHALL extend criteria 1-7 with: `io_uring_entries` power-of-two check, arena budgets within sweet-memory limits, task/scheduler table consistency — **Amended:** 06-runtime-services C-A7 / DR-08
15. For layered options with three meanings use explicit `Inherit | Disabled | Value(T)`. Inherit continues lookup, Disabled stops it and Value retains valid zero/false. Reject ambiguous null or disabling a required protection before bind. Inspect reports the resolved tag and winning source with secrets redacted.

**Amended:** 06-runtime-services §C.3 C-A1..A6 / DR-08 — configuration contract in Req 17; config cross-links to sweet-validator Req 33 (V-4).

### Requirement 18: Performance Targets

**User Story:** As an API developer, I want sub-millisecond latency, so that my API can meet strict SLA requirements.

#### Acceptance Criteria

1. Run [profiles A–D](implementation-roadmap.md) at recorded offered rates. Profile A first target is p50 ≤ 1 ms and p99 < 5 ms. Stretch p50 ≤ 250 µs and p99 < 1 ms.
2. First target is 30k correct completions/s/core on profile A. Stretch is 60–100k/core. Report rejects and timeouts separately.
3. Measure scaling to 16 physical cores where available. One million aggregate completions/s remains a stretch goal.
4. Report framework heap calls, pool borrows, arena high-water, bytes copied and process RSS separately per Req 7.
5. Measure parser CPU cost inside the total core budget. Use G-PARSE before selecting an optimized path over the scalar Mojo parser.
6. Measure route hit/miss cost, compiler time and binary size together before specializing.
7. Measure serialization and instrumentation in the same end-to-end workload. Apply the 3% variance gate before accepting performance comparisons.
8. Declare the unit, population and strata, allowed tools and inputs, scoring rule, acceptance decision, measured environment and versions before comparison. Changing the population or scoring invalidates the comparison. Report each risk stratum separately.
9. State the workload, start and end events, percentile or bound, offered load and treatment of timeouts for every performance claim. Incomplete targets are `[design]` only. A fast success percentile cannot offset missing completions.

### Requirement 19: Security

**User Story:** As an API developer, I want secure input handling, so that my API is protected against common attacks.

#### Acceptance Criteria

1. WHEN validating input, THE Sweet SHALL enforce maximum header size of 8KB
2. WHEN validating input, THE Sweet SHALL enforce maximum body size of 10MB (configurable)
3. WHEN validating input, THE Sweet SHALL enforce maximum path length of 2KB
4. WHEN validating input, THE Sweet SHALL enforce maximum query string length of 4KB
5. WHEN validating input, THE Sweet SHALL enforce maximum number of headers of 100
6. THE Sweet SHALL validate UTF-8 for schema-declared text fields and preserve binary data as bytes
7. THE Sweet SHALL bounds-check all buffer accesses to prevent overflows
8. WHEN serializing JSON, THE Sweet SHALL escape special characters to prevent injection
9. THE Sweet SHALL provide middleware hooks for authentication and authorization
10. THE Sweet SHALL support rate limiting via middleware
11. Before making a new trust boundary public, document its [threat model](../../../SECURITY.md), including tenant isolation, exhaustion, credential lifetime, failure responses and residual risk.

### Requirement 20: Error Recovery

**User Story:** As an API developer, I want graceful error handling, so that my API continues serving requests even when errors occur.

#### Acceptance Criteria

1. Reject malformed framing with 400 and close. Use 413 for body limits, 431 for header limits and 414 for an oversized request target.
2. Use the path and method behavior in Req 2.
3. Return 422 with bounded field errors for well-formed input failing schema validation.
4. Separate expected failures, defects and interruptions per Req 6. Log only safe structured details.
5. When a response is committed, abort the stream on subsequent failure. Never emit a second response.
6. Use 503 for unavailable capacity and sanitized 500 for internal scratch exhaustion when writable. Close safely if the fallback cannot be sent.
7. Retry durable tasks only under [task Req 4](../sweet-tasks/requirements.md). Never replay a handler implicitly.
8. Record cron failures and follow the job misfire and retry policy.
9. All terminal paths converge on the owner's cleanup. Cancellation detaches only the waiter. Retire pending resources and suppress stale delivery using generation checks.

### Requirement 21: Testing Support

**User Story:** As an API developer, I want comprehensive testing capabilities, so that I can ensure my API works correctly.

#### Acceptance Criteria

1. THE Sweet SHALL provide unit testing support for all components
2. THE Sweet SHALL provide property-based testing for parsers, routers, and serializers
3. THE Sweet SHALL provide integration testing support for full request-response cycles
4. THE Sweet SHALL provide benchmarking tools for performance testing
5. Report line coverage and uncovered changes against a >90% investigation target.
6. Report branch coverage and missed branches against a >85% investigation target.
7. THE Sweet SHALL test all error paths and recovery scenarios
8. For workflows involving authorization, durable state, external effects, scarce leases or irreversible loss, require a pure contract suite, a real adapter integration suite and an end-to-end path. Share cases under PLG-11.
9. Inject failure between durable writes and between commit and acknowledgement. Include delay, malformed replies, duplicate commands and cancellation with a resource held. Record any inapplicable class and why.
10. **Finalized · 2026-12-19 · Decision 1.** Release requires evidence that would detect a violation of each applicable contract. Cover ownership failures, authorization bypass, duplicate effects and resource leaks on cancellation. Missing critical evidence blocks release. Coverage in 21.5–6 guides investigation only. Removing a required failure injection must leave a visible gap even if coverage stays constant. Follow [V-EVID-01…02](../sweet-verification/requirements.md#evidence-by-failure-mode). Execution and the evidence for each release remain separate obligations.
11. Observe the smallest public boundary that distinguishes a regression. Require independent properties such as unchanged committed balance after duplicate delivery. Only constrain internal call counts when observable (e.g. billable sends).
12. A criterion change invalidates the evidence linked to it under [V-SPEC-02](../sweet-verification/requirements.md). An unsupported, stale or unmapped required claim blocks promotion.

### Requirement 22: Developer and Agent Experience

**User Story:** As an API developer, I want intuitive APIs and helpful error messages, so that I can be productive quickly.

#### Acceptance Criteria

1. Invalid literal routes SHALL fail the build. Invalid boot inputs SHALL fail before binding a listener. Both diagnostics identify the route
2. WHEN validation fails, THE Sweet SHALL provide field-level error messages
3. WHEN a handler returns an error, THE Sweet SHALL log its stable tag and redacted details
4. THE Sweet SHALL provide clear examples for common use cases
5. THE Sweet SHALL provide comprehensive API documentation
6. THE Sweet SHALL use type-safe APIs to prevent runtime errors
7. THE Sweet SHALL provide helpful compiler errors for misuse
8. Offline inspect, check, test and diff SHALL satisfy the [agent and developer contract](design.md#agent-and-developer-interface), including source locations, versioned JSON, stable IDs and recheck commands.
9. Adding one route SHALL require one declaration and no manual edits to generated documentation or agent metadata. Verify this with the roadmap DX/AX exercise.
10. The in-process test runner SHALL use production dispatch with substitute ports, controlled completions and clocks. Contract inspection SHALL acquire no providers.
11. Each public package SHALL implement the [AX requirements](../sweet-agent-experience/requirements.md) applicable to its release slice. AX-01–04 govern declarations, offline discovery, diagnostics and impact. AX-05–08 govern editor integration, migrations, simulation and evidence. AX-09–10 govern evaluation and cost.
12. The operation table SHALL generate both runtime behavior and versioned tooling projections. Require parity on success, errors and declared effects. Preserve uncertainty for dynamic behavior. Metadata-only changes SHALL introduce no work or allocations on the request path.
13. A change to a shared port, middleware, schema, capability, budget or invariant SHALL identify affected operations and required checks across old and new graphs. Incomplete knowledge SHALL widen verification. Report selected, executed and passed checks separately.
14. A release SHALL include an [AX evaluation](../sweet-agent-experience/agent-evaluations.md) for changed public workflows, with correctness, replayability, context, edit and time budgets. Preserve the N1 boundary for shipped tools.

### Requirement 23: Deployment Support

**User Story:** As an API developer, I want easy deployment options, so that I can run my API in various environments.

#### Acceptance Criteria

1. THE build SHALL emit a native application and list any required shared libraries. Verify static linking separately before claiming standalone deployment
2. THE Sweet SHALL support running behind a reverse proxy for TLS termination
3. THE Sweet SHALL support containerized deployment with Docker
4. THE Sweet SHALL support orchestration with Kubernetes
5. THE Sweet SHALL provide health check endpoints for load balancers
6. THE Sweet SHALL support graceful shutdown as a **three-phase drain**: Phase 1 stop accepting (all listeners closed, multishot accept disarmed) → Phase 2 drain (in-flight requests complete with normal responses; h1 responses carry `Connection: close`; H2 and H3 send their respective graceful GOAWAY signals) → Phase 3 deadline (`drain_deadline`, default 30 s [est., Envoy-class]; remaining connections force-aborted; hijacked/WS/SSE connections receive a notification frame/message then force-close after their own shorter grace); after Phase 3 the shutdown sequence SHALL wait for the logger Flusher drain before process exit — **Amended:** 04-http-transport S5 / DR-12 (full state machine, budgets, supervision, and admin health endpoints specified in `.kiro/specs/sweet-lifecycle/`)
7. THE Sweet SHALL support configuration via environment variables
8. Publish the supported version window, request classes pinned to a deployment, expand/migrate/observe/contract sequence and data rollback plan under [lifecycle Req 11](../sweet-lifecycle/requirements.md). A new default build does not migrate existing sessions.

### Requirement 24: Monitoring and Observability

**User Story:** As an API developer, I want built-in metrics and tracing, so that I can monitor my API's health and performance.

#### Acceptance Criteria

1. Metrics and tracing are specified by the dedicated package spec: **`.kiro/specs/sweet-observability/`** — metrics M1–M10 (per-core metric cells written only by the owning core, merged at scrape with declared aggregation; CardinalityGuard; admin `/metrics`) and tracing T1–T9 (W3C traceparent parsed zero-alloc into the explicit `RequestContext`; span rings; head sampling; NDJSON V1 export). Sweet-observability refinements also apply: sampler-name enum with fail-loud on unknown; OPTIONS/HEAD excluded from HTTP RED aggregation by default; instance/core identity at scrape-merge keys, never hot-path labels; label-schema changes require restart; no client spans for loopback/admin calls; heavy tracing tiers are subscriber-gated.
2. Every "always-on" observability feature SHALL have a measured per-operation cost at or near zero allocations (constitution Principle V).

**Amended:** 05-observability §3.2 OBS-1 / DR-09 — this requirement's former eight inline bullets are superseded by the sweet-observability spec (M1–M10 + T1–T9 + INV-M/T sets + CardinalityGuard).

### Requirement 25: Cross-Platform Support

**User Story:** As an API developer, I want to develop on macOS and deploy on Linux, so that I can use my preferred development environment.

#### Acceptance Criteria

1. The reference build SHALL use Linux x86-64 as pinned by pixi.toml.
2. macOS development requires a supported toolchain and tested Mojo platform backend before claiming support.
3. CPU-specific optimizations need a tested scalar fallback.
4. Feature-test io_uring instead of relying on a kernel version alone.
5. Expose the active reactor and fallback reason in admin status.
6. Follow DR-01 by using the stable Mojo channel and the current `pixi.toml` range `>=1.3.0,<1.4.0`.

### Requirement 26: Runtime dependencies

**User Story:** As an application developer, I want to build and deploy Sweet with the pinned Mojo toolchain and supported OS alone.

#### Acceptance Criteria

1. All Sweet runtime code, libraries, adapters, generated code and fallbacks SHALL use Mojo. Prefer native features and implement missing behavior fully in Mojo.
2. Limit platform calls to reviewed OS operations in private Mojo modules. Inventory compiler runtime support separately. No third-party foreign code via direct, transitive, static, dynamic or subprocess dependencies.
3. Keep verification tools outside the application build and runtime. A release SHALL pass the [N1 clean-build and dependency audit](native-migration.md#release-audit) for every supported configuration.
4. Expose supported capabilities offline. Reject unavailable features with a stable diagnostic before use. A failed gate defers the feature.

### Requirement 27: Stable Mojo dependencies

A contributor must be able to tell which tasks may start without relying on a release prediction.

1. Apply [S1](mojo-stability.md) to design choices, experiments, generated code, libraries, tools and all deployment profiles. Require released stable language behavior and Modular markers for each required API and member, including transitive uses.
2. Hold implementation on any missing marker or unknown edge. Keep the existing bootstrap available for observation. Continue independent specification and external formal work.
3. Record the affected tasks, exact upstream evidence and compatible locked build before resuming. A successful compile or clean warning scan alone SHALL NOT reopen work.
4. Keep the [protocol transition](execution-model.md) independent of sockets, framework handlers and any future coroutine integration.

### Requirement 28: Unified Multi-Protocol Transports & Single-Source Lowering

**User Story:** As a backend architect, I want one typed operation declaration to serve HTTP/1.1, HTTP/2, HTTP/3, WebSocket, and SSE without duplicated schemas, shadow manifests, or L1i cache blowups at 500+ routes.

#### Acceptance Criteria

1. ALL routes, schemas, error mappings, provider edges, OpenAPI 3.1 projections, AX semantic graphs, and derived verification obligations SHALL lower from ONE `CanonicalOpIR` frozen by `AppPlan.freeze()` ([operation-ir.md](operation-ir.md)).
2. `Unary` operations SHALL dispatch identically across HTTP/1.1, [HTTP/2](../sweet-http2/requirements.md), and [HTTP/3](../sweet-http3/requirements.md) with zero handler changes.
3. `ServerStream` operations SHALL stream wire-agnostically as [SSE](../sweet-sse/requirements.md) over HTTP/1.1 chunked, HTTP/2 `DATA`, and HTTP/3 `DATA` with zero idle-connection CPU spin (`EPOLLOUT` disarm + `TimerWheel` keep-alive).
4. `Duplex` operations SHALL serve [WebSocket](../sweet-websocket/requirements.md) over HTTP/1.1 Upgrade (RFC 6455), HTTP/2 Extended CONNECT (RFC 8441), and HTTP/3 Extended CONNECT (RFC 9220) with pre-buffer size rejection (`1009`), fused SIMD unmask+UTF-8 validation, and format-once shared broadcast slabs.
5. Lowering SHALL apply **Profile-Stratified Hybrid Lowering** (compact `.rodata` descriptor tables + permanently L1i-resident `< 4 KiB` SIMD codec core + selective `@hot`/PGO specialization within a hard `.text.sweet.hot` 2 MiB HugePage budget) and **Detached-Arena `PendingSlot` Compaction** (resetting the 64 KiB `RequestArena` before parking on any I/O wait).

## Architectural review

The five answers below cover boundaries between packages. A linked package
owns the detailed rules at its end of the handoff. Each example describes
a possible failure, without claiming a test result.

### Public operations and transport projections (Req 1–6, 16, 19, 22, 28)

- **Identity** — A typed operation and its versioned schema survive projection into a route, schema export, diagnostic or tool. A connection or stream identifies an invocation within its transport.
- **Authority** — Freeze rejects inconsistent provider and failure mappings. At dispatch, [Guard](../sweet-guard/requirements.md#architectural-review) and [Auth](../sweet-auth/requirements.md#architectural-review) evaluate the actual request. Exposure in an API description grants no permission to invoke it.
- **Ownership** — The [Operation IR](operation-ir.md) owns declared capabilities and exits. The adapter owns framing, [Validator](../sweet-validator/requirements.md#architectural-review) owns decoding, and the request runner owns cleanup across success, expected failure and interruption.
- **Lifetime** — A plan remains immutable while invocations use it. Retain published schema history across process retirement for the supported compatibility window (SW215).
- **Evidence** — Add a required field to a retained event version. If documentation updates but an older supported producer can no longer publish and freeze still accepts the change, compatibility was lost.

### Parking, cancellation and release (Req 7–9, 20, 28)

- **Identity** — A pending operation binds a worker, slot and generation. A reused descriptor number alone cannot identify a request.
- **Authority** — Check generation and live continuation before resuming. A cancelled waiter loses permission to resume business work. Its terminal notification still belongs to the original operation.
- **Ownership** — The runner detaches all live borrowers before resetting scratch. The [server](../sweet-server/requirements.md#architectural-review) retains pending transport resources under [memory release rules](../sweet-memory/requirements.md#architectural-review).
- **Lifetime** — Release scratch after detachment. Release submitted bytes only after the backend’s final use. A timeout can precede both events.
- **Evidence** — Cancel a partial write, reuse the slot and deliver the old completion. Waking the replacement or releasing its buffer would violate isolation.

### Deferred work and outbound effects (Req 10–12, 19–20)

- **Identity** — A scheduled firing, its durable effect and individual delivery attempts have distinct identities. Preserve the effect key across retry, eviction and authorization changes.
- **Authority** — [Scheduler](../sweet-scheduler/requirements.md#architectural-review) admits the firing. [Tasks](../sweet-tasks/requirements.md#architectural-review) checks the lease and current execution authority at dispatch. Check authorization again before disclosing a stored result.
- **Ownership** — The store retains the claim and outcome. The worker owns the attempt and the [client](../sweet-http-client/requirements.md#architectural-review) accounts for transport resources. A [cached response](../sweet-cache/requirements.md#architectural-review) is disposable.
- **Lifetime** — An expired lease ends an attempt’s authority. Preserve unresolved claims for reconciliation and retain deduplication through the replay window.
- **Evidence** — Lose the acknowledgement after commit, evict the cached reply and revoke the caller. A retry that repeats the effect or returns protected bytes would violate separate guarantees.

### Configuration and deployment (Req 14–15, 17, 23)

- **Identity** — One boot resolves a scoped provider graph and immutable configuration snapshot. A reload creates a candidate generation.
- **Authority** — Validate the complete candidate before admitting traffic. Reject missing required providers and unusable TLS configuration. Retain the last usable generation on candidate failure.
- **Ownership** — [Plugins](../sweet-plugins/requirements.md#architectural-review) declare dependencies. [Lifecycle](../sweet-lifecycle/requirements.md#architectural-review) owns partial startup rollback and reverse-order stop.
- **Lifetime** — Closing admission prevents new users. Drain dependent requests, outstanding work and leases before releasing their providers.
- **Evidence** — Reject a reload with missing keys while an old request is active. Losing its provider or serving the replacement over cleartext would violate the handoff.

### Telemetry and release claims (Req 13, 18, 21–22, 24)

- **Identity** — A measurement binds a workload, build, environment, offered load, observation interval and population. A contract result binds its criterion and scope.
- **Authority** — Only comparable measurements support performance claims. [Release evidence](../sweet-verification/requirements.md#architectural-review) must distinguish violations even at unchanged line coverage.
- **Ownership** — [Logger](../sweet-logger/requirements.md#architectural-review) and [Observability](../sweet-observability/requirements.md#architectural-review) own bounded records. The reporting owner accounts separately for timeouts, rejects and missing observations.
- **Lifetime** — Copied records can outlive the request. A changed population ends comparability with the previous aggregate. Preserve the previous run with its original denominator.
- **Evidence** — Saturate admission and drop slow requests from the latency calculation. Reporting a faster tail without disclosing the missing population would mask overload.

### Platform and dependency admission (Req 25–27, N1, S1)

- **Identity** — Scope admission to the exact feature, target, locked toolchain, profile and complete instantiated dependencies, including fallbacks.
- **Authority** — [N1](native-migration.md) governs what may ship. [S1](mojo-stability.md) requires positive admission evidence for each dependency. A successful build or installed library cannot grant clearance.
- **Ownership** — The feature owner records the closure and platform probes. Private adapters own permitted OS operations. Independent development oracles stay outside the shipped graph.
- **Lifetime** — Reopen admission on pin, profile or dependency drift. Retain prior observations only for the configuration examined.
- **Evidence** — A newly instantiated fallback pulls in an unmarked member. Inheriting clearance from the unchanged public signature would bypass S1.
