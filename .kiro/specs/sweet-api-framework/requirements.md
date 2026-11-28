# Requirements Document: Sweet API Framework

## Introduction

Sweet is a high-performance API server framework written in Mojo that targets sub-millisecond latency and 1M+ requests per second throughput. The framework combines AOT compilation, thread-per-core architecture, SIMD acceleration, and Railway Oriented Programming to deliver extreme performance while maintaining type safety and excellent developer ergonomics. This document specifies the functional and non-functional requirements for developers building high-performance APIs with Sweet.

## Glossary

- **Sweet**: The high-performance API framework being specified
- **Handler**: A function that processes HTTP requests and returns responses
- **Middleware**: A component that intercepts and processes requests/responses in the pipeline
- **Router**: The component that matches incoming request paths to handlers
- **Reactor**: The async I/O event loop managing network operations
- **Parser**: The HTTP protocol parser that converts raw bytes to structured requests
- **Arena**: A memory allocator that provides O(1) bulk deallocation
- **ROP**: Railway Oriented Programming, an error handling pattern using Result types
- **SIMD**: Single Instruction Multiple Data, vectorized CPU instructions
- **AOT**: Ahead-of-Time compilation
- **SPSC**: Single Producer Single Consumer queue
- **DFA**: Deterministic Finite Automaton
- **StringRef**: A zero-copy reference to a string in a buffer
- **Plugin**: An encapsulated, reusable component that extends framework functionality
- **Task_Queue**: The background task processing system
- **Cron_Scheduler**: The time-based job scheduling system
- **Validator**: A component that checks data against schema constraints
- **Serializer**: A component that converts data structures to/from JSON

## Requirements

### Requirement 1: HTTP Request Processing

**User Story:** As an API developer, I want to handle HTTP requests efficiently, so that my API can serve high traffic with low latency.

#### Acceptance Criteria

1. WHEN a valid HTTP/1.1 request is received, THE Parser SHALL parse it into an HttpRequest structure
2. WHEN parsing HTTP requests, THE Parser SHALL use zero-copy StringRef to avoid allocations
3. WHEN parsing HTTP requests, THE Parser SHALL use SIMD instructions for delimiter detection
4. WHEN an HTTP request is malformed, THE Parser SHALL return a descriptive ParseError
5. THE Parser SHALL support GET, POST, PUT, DELETE, and PATCH methods
6. WHEN parsing headers, THE Parser SHALL validate that all header names and values are valid UTF-8
7. WHEN parsing is complete, THE Parser SHALL extract query parameters from the path

### Requirement 2: Route Matching and Dispatching

**User Story:** As an API developer, I want to define routes with path parameters, so that I can build RESTful APIs with clean URLs.

#### Acceptance Criteria

1. WHEN a route is registered, THE Router SHALL compile it into a radix trie at build time
2. WHEN an incoming request path matches a registered route, THE Router SHALL return the corresponding handler and extracted parameters
3. WHEN a request path does not match any route, THE Router SHALL return a RouteError
4. THE Router SHALL support static routes (e.g., /users, /posts)
5. THE Router SHALL support parameterized routes (e.g., /users/:id, /posts/:slug)
6. THE Router SHALL support wildcard routes (e.g., /static/*)
7. WHEN extracting path parameters, THE Router SHALL populate the RouteParams dictionary with parameter names and values
8. THE Router SHALL perform route matching in O(path_length) time complexity

### Requirement 3: Request Validation

**User Story:** As an API developer, I want to validate request data against schemas, so that invalid data is rejected before reaching my business logic.

#### Acceptance Criteria

1. WHEN a validation schema is defined, THE Validator SHALL compile it at build time
2. WHEN validating a request, THE Validator SHALL check all fields against their constraints
3. WHEN validation fails, THE Validator SHALL return a ValidationError with field-level details
4. WHEN validation succeeds, THE Validator SHALL return the validated data structure
5. THE Validator SHALL support string constraints (min_length, max_length, pattern)
6. THE Validator SHALL support integer constraints (min_value, max_value)
7. THE Validator SHALL support nested object validation
8. THE Validator SHALL support array validation
9. THE Validator SHALL generate validation code at compile time for zero runtime cost

### Requirement 4: JSON Serialization

**User Story:** As an API developer, I want to serialize and deserialize JSON efficiently, so that my API can handle JSON payloads with minimal overhead.

#### Acceptance Criteria

1. WHEN serializing a data structure, THE Serializer SHALL produce valid JSON
2. WHEN deserializing JSON, THE Serializer SHALL parse it into the target data structure
3. WHEN serializing strings, THE Serializer SHALL properly escape special characters
4. THE Serializer SHALL use SIMD instructions for delimiter detection during parsing
5. THE Serializer SHALL use SIMD instructions for string escaping during serialization
6. FOR ALL valid data structures, THE Serializer SHALL satisfy the round-trip property: deserialize(serialize(obj)) equals obj
7. WHEN JSON is invalid, THE Serializer SHALL return a descriptive JsonError

### Requirement 5: Middleware Pipeline

**User Story:** As an API developer, I want to use middleware for cross-cutting concerns, so that I can implement logging, authentication, and CORS without duplicating code.

#### Acceptance Criteria

1. WHEN middleware is registered, THE Middleware_Chain SHALL execute it in registration order
2. WHEN processing a request, THE Middleware_Chain SHALL invoke on_request hooks before routing
3. WHEN processing a request, THE Middleware_Chain SHALL invoke pre_handler hooks before the handler
4. WHEN processing a response, THE Middleware_Chain SHALL invoke on_response hooks in reverse order
5. WHEN an error occurs, THE Middleware_Chain SHALL invoke on_error hooks to handle the error
6. WHEN middleware returns an error, THE Middleware_Chain SHALL short-circuit and skip remaining middleware
7. THE Middleware_Chain SHALL allow middleware to transform requests and responses
8. THE Middleware_Chain SHALL allow middleware to share state via the request context
9. Middleware SHALL be the request pipeline ONLY: signature `fn(*mut RequestContext) -> Result[void, Response]` (or a short-circuit directive), ordered and comptime-registered; middleware SHALL carry no lifecycle (no init/start/stop) and SHALL cause no registration side effects — **Amended:** 08a §3.2 MP-1 / DR-13 (middleware vs plugins split; middleware never runs outside the request pipeline)

**Amended:** 08a §3.2 MP-1 / DR-13 — lifecycle moved to Req 14 (plugins); per-route/global attach retained; compile-time auditable ordering.

### Requirement 6: Error Handling

**User Story:** As an API developer, I want explicit error handling with Railway Oriented Programming, so that errors are handled consistently and safely.

#### Acceptance Criteria

1. THE Sweet SHALL use Result types for all operations that can fail
2. WHEN a Result is Ok, THE Sweet SHALL contain a valid success value
3. WHEN a Result is Err, THE Sweet SHALL contain an error with a descriptive message
4. THE Result type SHALL support map operations for transforming success values
5. THE Result type SHALL support and_then operations for chaining fallible operations
6. WHEN an error occurs in a handler, THE Sweet SHALL propagate it through the middleware chain
7. WHEN an error reaches the top level, THE Sweet SHALL convert it to an appropriate HTTP error response
8. THE Sweet SHALL map ErrorKind.NotFound to HTTP 404
9. THE Sweet SHALL map ErrorKind.BadRequest to HTTP 400
10. THE Sweet SHALL map ErrorKind.Unauthorized to HTTP 401
11. THE Sweet SHALL map ErrorKind.InternalError to HTTP 500

### Requirement 7: Memory Management

**User Story:** As an API developer, I want efficient memory management, so that my API doesn't waste resources on allocation overhead.

#### Acceptance Criteria

1. WHEN processing a request, THE Arena SHALL allocate memory from a pre-allocated buffer
2. WHEN an allocation exceeds arena capacity, THE Arena SHALL return an error
3. WHEN request processing completes, THE Arena SHALL reset in O(1) time
4. THE Arena SHALL prevent buffer overflows by bounds-checking all allocations
5. WHEN the arena is reset, THE Arena SHALL set its offset to zero
6. THE Sweet SHALL allocate ≤1KB of **non-arena heap** per typical request (target 0); the request arena SHALL default to an 8KB soft budget / 64KB hard cap — **Amended:** 02-memory-architecture §3.6 MEM-1 / DR-07 (restated budget; cross-link: `.kiro/specs/sweet-memory/`)

### Requirement 8: Async I/O Operations

**User Story:** As an API developer, I want non-blocking I/O, so that my API can handle many concurrent connections efficiently.

#### Acceptance Criteria

1. WHERE io_uring is available, THE Reactor SHALL use io_uring for async I/O operations
2. WHERE io_uring is not available, THE Reactor SHALL fall back to epoll
3. WHEN a socket is ready for reading, THE Reactor SHALL invoke the registered read handler
4. WHEN a socket is ready for writing, THE Reactor SHALL invoke the registered write handler
5. WHEN a connection is closed, THE Reactor SHALL invoke the close handler and clean up resources
6. THE Reactor SHALL submit multiple I/O operations in batches to reduce syscall overhead
7. THE Reactor SHALL configure sockets with TCP_NODELAY to minimize latency
8. THE Reactor SHALL configure sockets with TCP_QUICKACK to minimize latency
9. THE Reactor's multi-core accept strategy: SO_REUSEPORT is the initial V1.3 mechanism (one listener socket per core), and the accept strategy SHALL be decided by a measured A/B on sweet's own workloads (SO_REUSEPORT vs shared-listener EPOLLEXCLUSIVE) during V1.3, with **EPOLLEXCLUSIVE as the post-measurement default** (R7's measured evidence: Flare measured SO_REUSEPORT p99 collapse to ≈1.7 s under bursty arrival and deliberately redesigned to shared-listener EPOLLEXCLUSIVE — docs/research/07 §2.1 #8, §4.3; docs/research/04 F9) — **DEFERRED-UNTIL-MEASURED, DR-29; trigger: V1.3 accept-strategy freeze (docs/research/11 §8 T-1)** — **Amended:** 07-flare-evaluation / DR-29

### Requirement 9: Thread-Per-Core Architecture

**User Story:** As an API developer, I want predictable performance under load, so that my API doesn't suffer from lock contention or cache coherency issues.

#### Acceptance Criteria

1. WHEN the server starts, THE Sweet SHALL create one worker thread per configured core
2. WHEN a connection arrives, THE Kernel SHALL distribute it to a worker core via the configured accept strategy (initially SO_REUSEPORT; measured A/B decides the frozen default — Req 8.9 / DR-29)
3. WHILE processing a request, THE Worker SHALL use only its own memory and resources
4. THE Sweet SHALL ensure no cross-core synchronization is required for request processing
5. WHEN multiple cores are active, THE Sweet SHALL scale linearly with core count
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

1. WHEN making an HTTP request, THE Http_Client SHALL reuse connections from the connection pool
2. WHEN no idle connection exists, THE Http_Client SHALL create a new connection
3. WHEN a connection is idle beyond the timeout, THE Http_Client SHALL close it
4. THE Http_Client SHALL limit connections per host to max_connections_per_host
5. THE Http_Client SHALL support GET, POST, PUT, and DELETE methods
6. WHEN a request times out, THE Http_Client SHALL return a timeout error
7. THE Http_Client SHALL perform DNS resolution asynchronously using a thread pool
8. THE Http_Client SHALL cache DNS results to avoid repeated lookups

### Requirement 13: Structured Logging

**User Story:** As an API developer, I want structured logging with key-value fields, so that I can easily search and analyze logs.

#### Acceptance Criteria

1. WHEN logging a message, THE Logger SHALL include a timestamp
2. WHEN logging a message, THE Logger SHALL include the log level
3. WHEN logging a message, THE Logger SHALL include the source location
4. WHEN logging a message, THE Logger SHALL include any provided key-value fields
5. THE Logger SHALL support log levels: TRACE, DEBUG, INFO, WARN, ERROR, FATAL
6. WHEN the log level is below the configured threshold, THE Logger SHALL skip logging
7. THE Logger SHALL use a memory arena for zero-allocation logging
8. THE Logger SHALL buffer log writes for performance
9. THE Logger SHALL support multiple log sinks (stdout, file, network)

### Requirement 14: Plugin System

**User Story:** As an API developer, I want to use plugins for common functionality, so that I don't have to implement features like CORS and authentication from scratch.

#### Acceptance Criteria

1. WHEN a plugin is registered, THE Plugin_Registry SHALL invoke its register method
2. WHEN the server starts, THE Plugin_Registry SHALL invoke on_startup for all plugins
3. WHEN the server stops, THE Plugin_Registry SHALL invoke on_shutdown for all plugins
4. THE Plugin SHALL be able to register routes during registration (via comptime registration into route tables)
5. THE Plugin SHALL be able to register middleware into named middleware slots (Req 5) during registration
6. THE Plugin SHALL be able to provide services through the DI layer (Req 15) and declare comptime `depends_on` dependencies
7. THE Sweet SHALL provide built-in plugins for CORS, JWT authentication, and rate limiting
8. Plugins SHALL be **build/init-phase composition units**: a plugin SHALL NOT run code inside the request path except through middleware it registered; a plugin's request-path behavior SHALL be fully described by (and auditable at compile time from) its registered middleware — **Amended:** 08a §3.2 MP-1 / DR-13
9. Fastify-style runtime encapsulation contexts SHALL **not** be ported: a plugin's routes/middleware/services are namespaced at compile time (module system isolation) — **Amended:** 08a §3.2 MP-1 / DR-13
10. Error-mapper inheritance: a global error mapper SHALL run at pipeline end; a plugin MAY install a scoped error mapper for the comptime-known route subtree it registered (Fastify's root-error-handler inheritance behavior, expressed as comptime route-subtree scoping instead of runtime encapsulation) — **Amended:** 08a §3.2 MP-1 / DR-13
11. A long-lived resource-providing plugin (pool, cache, scheduler) SHALL conform to the service-shaped capability contract: one `Service` trait (lifecycle: init/start/stop) + one `Plugin` trait (composition) + DI wiring between them, with metadata for the admin surface; no `inject` parameter, no subprocess build — **Amended:** 08a §3.7 / DR-13

**Amended:** 08a §3.2 MP-1 / DR-13 — the middleware/plugins split: middleware = request pipeline (Req 5, no lifecycle); plugins = init/build-phase composition (routes, middleware slots, services, `depends_on`, init/start/stop).

### Requirement 15: Dependency Injection

**User Story:** As an API developer, I want dependency injection for services, so that my handlers can access databases and caches without manual wiring.

#### Acceptance Criteria

1. WHEN a service is registered, THE framework SHALL materialize it once per core during the init waves and freeze it into the per-core `RuntimeContext` (singleton lifecycle; Seastar `sharded` shape — not a process-global) — **Amended:** 06-runtime-services DI-A1 / DR-14
2. WHEN a dependency declares a factory, THE factory SHALL execute during `init()` of the providing service, and its result SHALL be frozen like a singleton; no factory SHALL execute on the request path — **Amended:** 06-runtime-services DI-A2 / DR-14
3. WHEN a handler declares a port (directly or via `@inject`), THE compiler SHALL resolve it against the composed `RuntimeContext`; THE build SHALL fail naming the missing port (criterion upgraded: **always**, not "where possible"; Google Wire/shaku precedent) — **Amended:** 06-runtime-services DI-A3 / DR-14
4. THE framework SHALL support functional composition (`Dependencies` struct / explicit `Env` parameter) and decorator codegen (`@inject`) producing the same call graph; `@inject` SHALL be build-failing codegen (comptime currying over `RuntimeContext` fields), not a runtime wrapper
5. WHEN a dependency graph contains a cycle, THE compiler SHALL fail naming the cycle path (comptime dependency waves are incomputable for cycles) — **Amended:** 06-runtime-services DI-A5 / DR-14
6. WHEN resolution would otherwise be dynamic (plugin-registered factories), THE boot registry SHALL be consulted only during init waves and SHALL be drained and asserted empty at `started`; any post-boot dynamic (string-keyed) resolution SHALL be a framework error — **Amended:** 06-runtime-services DI-A1 / DR-14
7. Request-scoped values SHALL be allocated in the request arena and SHALL NOT pass through any container (the arena reset is the scope's destructor) — **Amended:** 06-runtime-services DI-A4 / DR-14
8. WHEN a test constructs an `Env` with mock adapters, THE framework SHALL require no container configuration (handlers are plain functions)
9. THE admin socket SHALL expose the resolved dependency graph and per-service lifecycle state
10. The comptime and zero-metaprogramming fallback implementations SHALL present the identical user-facing API shape; the spike outcome swaps the constructor only — user code SHALL NOT change between outcomes (SP-1 constructor-swap invariant) **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28

**Amended:** 06-runtime-services §E.3 DI-A1..A5 / DR-14 — comptime-only on the request path; the `Dict[String, Any]` runtime container is superseded by the drained boot registry (build phase only); spike SP-1 gates `@inject` codegen feasibility with the explicit-`Env` fallback (zero-metaprogramming path) if codegen spikes fail (DR-20).
**Amended:** stress-test risk-mitigation / owner-approved 2026-11-28 — added criterion 10 (constructor-swap invariant). Proven patterns: Google Wire (build-failing codegen DI, Go) with Go's explicit-`Env` passing as the equally-proven fallback — R6 §E already specifies the fallback; this adds the shape-invariant rule.

### Requirement 16: OpenAPI Documentation

**User Story:** As an API developer, I want automatic OpenAPI documentation, so that API consumers can understand my endpoints without manual documentation.

#### Acceptance Criteria

1. WHEN routes are registered, THE OpenAPI_Generator SHALL extract route metadata
2. WHEN generating OpenAPI spec, THE OpenAPI_Generator SHALL include all registered routes
3. WHEN generating OpenAPI spec, THE OpenAPI_Generator SHALL include path parameters
4. WHEN generating OpenAPI spec, THE OpenAPI_Generator SHALL include request body schemas
5. WHEN generating OpenAPI spec, THE OpenAPI_Generator SHALL include response schemas
6. THE Sweet SHALL serve the OpenAPI specification at /openapi.json
7. THE OpenAPI_Generator SHALL produce valid OpenAPI 3.0 JSON
8. THE OpenAPI generator, JSON-Schema generator, and validator SHALL derive from **ONE comptime metadata source** (route tables + ORM field metadata); a gateway/composition feature is a no-go for V1 (an optional V2 reverse-proxy capability must fail fast on path collisions, naming both owners) — **Amended:** 08a §3.4 / DR-03 (owner-ratified gateway verdict)

### Requirement 17: Configuration Management

**User Story:** As an API developer, I want to configure server settings, so that I can tune performance and behavior for my deployment environment.

#### Acceptance Criteria

1. WHEN creating a server configuration, THE Sweet SHALL validate all settings
2. IF the port is outside the range 1-65535, THEN THE Sweet SHALL return a validation error
3. IF num_workers is less than 1, THEN THE Sweet SHALL return a validation error
4. IF TLS is enabled but cert/key paths are missing, THEN THE Sweet SHALL return a validation error
5. THE Sweet SHALL support configuration of host, port, and num_workers
6. THE Sweet SHALL support configuration of io_uring_entries, tcp_nodelay, tcp_quickack, so_reuseport, and backlog
7. THE Sweet SHALL support configuration of TLS certificate and key paths
8. THE configuration cascade SHALL resolve `comptime defaults < .env file < OS environment < CLI args`, merged exactly once at boot; an `env_precedence = "env_wins" | "dotenv_wins"` escape hatch SHALL exist (default `env_wins`) with a loud boot warning in `dotenv_wins` mode — **Amended:** 06-runtime-services C-A1 / DR-08 (verified re-statement of the owner's written cascade — documentation clarity, zero behavior change; docs/research/11 §4)
9. THE developer SHALL declare a `@config` struct whose fields are the schema; parsing SHALL write values directly into the struct's memory (SIMD `.env` key split; prefix-matched OS env with `SWEET_` prefix and nested `__` delimiter); unknown `.env` keys SHALL produce a boot warning; unknown OS env keys SHALL be ignored (namespaced by prefix) — **Amended:** 06-runtime-services C-A2 / DR-08
10. WHEN validation fails (type mismatch, range, missing `@required`, criteria 2-4), THE engine SHALL return `Err(ConfigError{domain, hint})` and the entrypoint SHALL print the diagnostic and `exit(1)` **before binding any socket** — **Amended:** 06-runtime-services C-A3 / DR-08
11. WHEN the cascade completes, THE engine SHALL relocate the struct to a page-aligned buffer and `mprotect(PROT_READ)` it; every core SHALL receive a pointer into the frozen page (process-lifetime, never freed); mutation SHALL be a compile-time error against the frozen view — **Amended:** 06-runtime-services C-A4 / DR-08
12. THE engine SHALL NOT mutate the frozen page after boot; reload (`SIGHUP`/admin `reload`) SHALL run the drain-and-restart path (validate → rollback-or-drain → rebuild) — hot reload by in-place mutation SHALL NOT exist; the no-hot-reload list SHALL be normative documentation (`num_workers`/core count, arena/block-pool sizes, `io_uring_entries`, connection-pool sizes, TLS cert/key paths, scheduler job table, metric label schemas) — **Amended:** 06-runtime-services C-A5 / DR-08
13. Fields marked `@secret` SHALL be redacted in: `/config` admin output, validation diagnostics (name only), logger slot-writes (logger sensitive-field serializer), and OpenAPI/debug dumps; `.env` permission guidance (0600) SHALL be documented — **Amended:** 06-runtime-services C-A6 / DR-08
14. Validation knobs SHALL extend criteria 1-7 with: `io_uring_entries` power-of-two check, arena budgets within sweet-memory limits, task/scheduler table consistency — **Amended:** 06-runtime-services C-A7 / DR-08

**Amended:** 06-runtime-services §C.3 C-A1..A6 / DR-08 — layered config engine design in master design.md "Component 17"; config cross-links to sweet-validator Req 33 (V-4).

### Requirement 18: Performance Targets

**User Story:** As an API developer, I want sub-millisecond latency, so that my API can meet strict SLA requirements.

#### Acceptance Criteria

1. THE Sweet SHALL achieve p99 latency under 1 millisecond for simple API operations
2. THE Sweet SHALL achieve throughput of 60,000-100,000 requests per second per core
3. THE Sweet SHALL scale linearly with core count up to 16+ cores
4. THE Sweet SHALL use less than 1KB of memory per typical request
5. THE Sweet SHALL parse HTTP requests in 10-20 microseconds using SIMD
6. THE Sweet SHALL match routes in 5-10 microseconds using radix trie
7. THE Sweet SHALL serialize JSON responses in 20-50 microseconds using SIMD

### Requirement 19: Security

**User Story:** As an API developer, I want secure input handling, so that my API is protected against common attacks.

#### Acceptance Criteria

1. WHEN validating input, THE Sweet SHALL enforce maximum header size of 8KB
2. WHEN validating input, THE Sweet SHALL enforce maximum body size of 10MB (configurable)
3. WHEN validating input, THE Sweet SHALL enforce maximum path length of 2KB
4. WHEN validating input, THE Sweet SHALL enforce maximum query string length of 4KB
5. WHEN validating input, THE Sweet SHALL enforce maximum number of headers of 100
6. THE Sweet SHALL validate all string inputs are valid UTF-8
7. THE Sweet SHALL bounds-check all buffer accesses to prevent overflows
8. WHEN serializing JSON, THE Sweet SHALL escape special characters to prevent injection
9. THE Sweet SHALL provide middleware hooks for authentication and authorization
10. THE Sweet SHALL support rate limiting via middleware

### Requirement 20: Error Recovery

**User Story:** As an API developer, I want graceful error handling, so that my API continues serving requests even when errors occur.

#### Acceptance Criteria

1. WHEN an HTTP parse error occurs, THE Sweet SHALL return HTTP 400 and continue processing
2. WHEN a route is not found, THE Sweet SHALL return HTTP 404 and continue processing
3. WHEN validation fails, THE Sweet SHALL return HTTP 422 with field-level errors
4. WHEN a handler raises an error, THE Sweet SHALL return HTTP 500 and log the error
5. WHEN an I/O error occurs, THE Sweet SHALL close the connection and clean up resources
6. WHEN arena exhaustion occurs, THE Sweet SHALL return HTTP 500 and reset the arena
7. WHEN a background task fails, THE Sweet SHALL retry it with exponential backoff — superseded by the sweet-tasks retry policy (full jitter, cap 600 s, max_attempts 5; `.kiro/specs/sweet-tasks/` req 4) — **Amended:** 06-runtime-services §A.3 TQ-1 / DR-10
8. WHEN a cron job fails, THE Sweet SHALL log the error and continue with the schedule
9. WHEN any error occurs, THE Sweet SHALL reset the memory arena to prevent leaks

### Requirement 21: Testing Support

**User Story:** As an API developer, I want comprehensive testing capabilities, so that I can ensure my API works correctly.

#### Acceptance Criteria

1. THE Sweet SHALL provide unit testing support for all components
2. THE Sweet SHALL provide property-based testing for parsers, routers, and serializers
3. THE Sweet SHALL provide integration testing support for full request-response cycles
4. THE Sweet SHALL provide benchmarking tools for performance testing
5. THE Sweet SHALL achieve greater than 90% line coverage in tests
6. THE Sweet SHALL achieve greater than 85% branch coverage in tests
7. THE Sweet SHALL test all error paths and recovery scenarios

### Requirement 22: Developer Experience

**User Story:** As an API developer, I want intuitive APIs and helpful error messages, so that I can be productive quickly.

#### Acceptance Criteria

1. WHEN a route is registered with an invalid pattern, THE Sweet SHALL provide a descriptive compile-time error
2. WHEN validation fails, THE Sweet SHALL provide field-level error messages
3. WHEN a handler returns an error, THE Sweet SHALL include the error message in logs
4. THE Sweet SHALL provide clear examples for common use cases
5. THE Sweet SHALL provide comprehensive API documentation
6. THE Sweet SHALL use type-safe APIs to prevent runtime errors
7. THE Sweet SHALL provide helpful compiler errors for misuse

### Requirement 23: Deployment Support

**User Story:** As an API developer, I want easy deployment options, so that I can run my API in various environments.

#### Acceptance Criteria

1. THE Sweet SHALL compile to a single native binary with no runtime dependencies
2. THE Sweet SHALL support running behind a reverse proxy for TLS termination
3. THE Sweet SHALL support containerized deployment with Docker
4. THE Sweet SHALL support orchestration with Kubernetes
5. THE Sweet SHALL provide health check endpoints for load balancers
6. THE Sweet SHALL support graceful shutdown as a **three-phase drain**: Phase 1 stop accepting (all listeners closed, multishot accept disarmed) → Phase 2 drain (in-flight requests complete with normal responses; h1 responses carry `Connection: close`; h2 sends graceful GOAWAY) → Phase 3 deadline (`drain_deadline`, default 30 s [est., Envoy-class]; remaining connections force-aborted; hijacked/WS/SSE connections receive a notification frame/message then force-close after their own shorter grace); after Phase 3 the shutdown sequence SHALL wait for the logger Flusher drain before process exit — **Amended:** 04-http-transport S5 / DR-12 (full state machine, budgets, supervision, and admin health endpoints specified in `.kiro/specs/sweet-lifecycle/`)
7. THE Sweet SHALL support configuration via environment variables

### Requirement 24: Monitoring and Observability

**User Story:** As an API developer, I want built-in metrics and tracing, so that I can monitor my API's health and performance.

#### Acceptance Criteria

1. Metrics and tracing are specified by the dedicated package spec: **`.kiro/specs/sweet-observability/`** — metrics M1–M10 (per-core metric cells written only by the owning core, merged at scrape with declared aggregation; CardinalityGuard; admin `/metrics`) and tracing T1–T9 (W3C traceparent parsed zero-alloc into the explicit `RequestContext`; span rings; head sampling; NDJSON V1 export). Sweet-observability refinements also apply: sampler-name enum with fail-loud on unknown; OPTIONS/HEAD excluded from noise filters by default; instance/core identity at scrape-merge keys, never hot-path labels; label-schema changes require restart; no client spans for loopback/admin calls; heavy tracing tiers are subscriber-gated.
2. Every "always-on" observability feature SHALL have a measured per-operation cost at or near zero allocations (constitution Principle V).

**Amended:** 05-observability §3.2 OBS-1 / DR-09 — this requirement's former eight inline bullets are superseded by the sweet-observability spec (M1–M10 + T1–T9 + INV-M/T sets + CardinalityGuard).

### Requirement 25: Cross-Platform Support

**User Story:** As an API developer, I want to develop on macOS and deploy on Linux, so that I can use my preferred development environment.

#### Acceptance Criteria

1. THE Sweet SHALL run on Linux with full feature support
2. THE Sweet SHALL run on macOS with epoll fallback for development
3. THE Sweet SHALL require x86_64 CPU with AVX2 support for SIMD operations
4. THE Sweet SHALL require Linux kernel 5.1+ for io_uring support
5. THE Sweet SHALL fall back to epoll on kernels without io_uring
6. THE Sweet SHALL require the verified Mojo toolchain, 1.2.0+ (stable channel; pixi pin `>=1.2.0,<1.3.0`) — **Amended:** owner-ratified toolchain pin DR-01 / docs/research/01 §1.3 (was "0.26.3 or later", stale pre-1.0 nightly-era wording)
