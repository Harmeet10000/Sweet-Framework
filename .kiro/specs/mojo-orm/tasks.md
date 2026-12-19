# Implementation Plan: Mojo ORM

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) · implementation held.** Only design,
external verification and observation of existing artifacts are active. All Mojo work
below, including spikes, waits for per-API stable evidence.

**Transport scope.** Apply [N1](../sweet-api-framework/native-migration.md) to all
dialects. Implement PostgreSQL wire I/O first. Keep SQL generation and offline dialect
tests independent from live execution. MySQL and embedded SQLite execution, introspection
and integration tests are deferred until compatible Mojo implementations pass their
gates. Gate authentication and TLS separately. Reject unavailable capabilities before
opening a session, including through connection strings.

## Overview

This implementation plan breaks down the Mojo ORM into 11 major phases, progressing from foundational infrastructure through core functionality to advanced features. The ORM targets C10K-C1M concurrent operations with sub-millisecond query generation, zero-copy hydration, and compile-time type safety.

The implementation follows a bottom-up approach: infrastructure → core layer → ORM layer → dialect system → advanced features. Each phase includes property-based tests for correctness validation and unit tests for specific scenarios.

## Implementation Strategy

**Key Principles:**
- Build incrementally with validation at each step
- Property tests validate universal correctness
- Unit tests validate specific examples and edge cases
- Each checkpoint ensures system stability before proceeding
- Security features are integrated from the start, not bolted on

**Performance Targets:**
- Query generation: p99 < 1ms
- Connection checkout target (R3 X2) — p99 < 500 ns for uncontended warm try-pop and bookkeeping only
- Row hydration: 1M+ rows/second
- Throughput: 100K+ queries/second/core

## Tasks


- [ ] 1. Foundation: Core Types and Memory Management
  - [ ] 1.1 Create ORM module structure and package hierarchy
    - Create `src/sweet/orm/` directory with `__init__.mojo`
    - Create subdirectories: `core/`, `engine/`, `pool/`, `dialect/`, `migration/`, `security/`
    - Set up module exports and public API surface
    - _Requirements: 4.1, 4.2_
  
  - [ ] 1.2 Implement Arena Allocator for query lifecycle memory
    - Use the sweet-memory allocator with separate query and session scopes
    - Use the shared Layout-based allocation and alignment contract
    - Test bounded cleanup after cursor retirement
    - Enforce the worker block cap and propagate exhaustion
    - _Requirements: 9.1, 9.2, 9.3, 9.4, 9.5, 9.6_
  
  - [ ]* 1.3 Write property tests for Arena Allocator
    - **Property: Query reset preserves tracked entities and invalidates query-local views**
    - **Validates: Requirements 9.3**
  
  - [ ] 1.4 Implement core error hierarchy and types
    - Define `ORMError` base trait with error context
    - Implement error types: `QueryError`, `ConnectionError`, `TransactionError`, `SecurityError`
    - Implement error classification (transient vs permanent)
    - Write `ErrorContext` struct for diagnostic information
    - _Requirements: Design Error Handling section_
  
  - [ ] 1.5 Define the closed SQL value contract
    - Specify one active payload among Int, Float, String, Bool, None, bytes
    - Implement type checking and casting methods
    - Add provenance tracking (UserInput, DatabaseLoaded, DeveloperConstant)
    - _Requirements: 48.1, 49.5_

- [ ] 2. SQL Type System and Schema Primitives
  - [ ] 2.1 Define SQL type system and generic types
    - Create `SqlType` trait for dialect-agnostic types
    - Implement generic types: String, Integer, BigInt, SmallInt, Numeric, Float, Boolean, Date, DateTime, Binary
    - Define type affinity rules for cross-dialect compatibility
    - _Requirements: 35.1, 35.2-35.16_
  
  - [ ] 2.2 Implement core schema definition primitives
    - Write `Table` struct with columns, indexes, foreign keys, constraints
    - Write `Column` struct with name, type, nullability, defaults, constraints
    - Write `Index` struct for index definitions
    - Write `ForeignKey` struct with referential actions
    - _Requirements: 4.1, 21.2_
  
  - [ ] 2.3 Create compile-time parametric Column type
    - Implement `Column[name: StringLiteral, T: SqlType]` with compile-time metadata
    - Preserve column names and types through query pipeline
    - Enable IDE auto-complete for model fields
    - _Requirements: 1.2_
  
  - [ ]* 2.4 Write property test for type system round-trip
    - **Property 30: Cross-Dialect Type Mapping Round-Trip**
    - **Validates: Requirements 35.16**



- [ ] 3. Query Engine and AST
  - [ ] 3.1 Implement SQL AST node types
    - Create `ASTNode` base trait with `to_sql()` method
    - Implement node types: `SelectNode`, `WhereNode`, `JoinNode`, `OrderByNode`, `LimitNode`, `InsertNode`, `UpdateNode`, `DeleteNode`
    - Add `ExpressionNode` for SQL expressions (BinaryOp, UnaryOp, FunctionCall, Literal, ColumnRef)
    - _Requirements: 1.1, 1.2_
  
  - [ ] 3.2 Build expression builder for type-safe query construction
    - Implement `Expression[T]` with operator overloading (`==`, `!=`, `>`, `<`, `>=`, `<=`, `&`, `|`, `~`)
    - Add method chaining for filters: `where()`, `and_()`, `or_()`, `not_()`
    - Implement `in_()`, `like()`, `ilike()`, `between()`, `is_null()`, `is_not_null()`
    - _Requirements: 1.1, 1.2, 47.1_
  
  - [ ] 3.3 Define typed query construction
    - Bind declared fields and operators to a schema
    - Keep raw SQL outside the typed query path
    - Construct query nodes explicitly
    - Validate table and column references against schema
    - _Requirements: 1.2, 1.3_
  
  - [ ]* 3.4 Write property tests for query builder
    - **Property 1: Query Builder Type Safety**
    - **Validates: Requirements 1.2**
  
  - [ ]* 3.5 Write unit tests for SQL expression operators
    - Test comparison operators with various types
    - Test logical operators (AND, OR, NOT)
    - Test LIKE, IN, BETWEEN with edge cases
    - _Requirements: 1.1_

- [ ] 4. Checkpoint - Ensure core types and query AST work correctly
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 5. Connection Pool and Statement Cache
  - [ ] 5.1 Implement MPMC lock-free connection queue
    - Write `MPMCQueue[T]` using atomic operations for contention-free checkout
    - Implement `try_pop()` with CAS loop
    - Implement `push()` with ring buffer semantics
    - Add metrics tracking (checkouts, waits, pool saturation)
    - _Requirements: 8.1, 8.2, 9.3, 9.4_
  
  - [ ] 5.2 Build connection pool with HikariCP-inspired auto-tuning
    - Write `ConnectionPool` with min/max size configuration
    - Implement `get_connection()` with timeout and backoff
    - Add background thread for connection health checks and eviction
    - Implement leak detection (checked-out connection timeout)
    - Add auto-tuning for pool size based on latency percentiles
    - _Requirements: 8.3, 8.4, 8.5, 8.6, 8.7, 8.8_
  
  - [ ] 5.3 Create prepared statement LRU cache
    - Implement `LRUCache[K, V]` with O(1) get/put using hash map + doubly-linked list
    - Write `StatementCache` wrapping LRUCache with prepared statements
    - Add cache hit/miss metrics
    - Implement cache eviction callbacks for statement cleanup
    - _Requirements: 10.1, 10.2, 10.3_
  
  - [ ]* 5.4 Write property tests for connection pool
    - **Property 2: Connection Pool Resource Cleanup**
    - **Validates: Requirements 8.3**
  
  - [ ]* 5.5 Write property test for statement cache LRU
    - **Property 3: Statement Cache LRU Ordering**
    - **Validates: Requirements 10.2**
  
  - [ ]* 5.6 Write unit tests for connection leak detection
    - Exercise Req 54 with a one-slot pool. Time out A and request checkout B. Delay completion of the cancel channel until after A reaches ReadyForQuery, then reverse the two completions. B must never receive that connection before both retire, any rollback completes and reset succeeds. On cleanup timeout or failed reset discard the connection. A late cancel must never affect B.
    - Test automatic connection recovery
    - Test pool saturation scenarios
    - _Requirements: 8.7_

- [ ] 6. Dialect System - Core
  - [ ] 6.1 Define Dialect trait and SQL compilation interface
    - Create `Dialect` trait with methods: `compile_select()`, `compile_insert()`, `compile_update()`, `compile_delete()`
    - Add type mapping methods: `map_type()`, `cast_expression()`
    - Add identifier quoting: `quote_identifier()`, `quote_string()`
    - _Requirements: 35.1_
  
  - [ ] 6.2 Implement PostgreSQL dialect
    - Write `PostgreSQLDialect` implementing `Dialect`
    - Map Mojo types to PostgreSQL types (TEXT, INTEGER, BIGINT, NUMERIC, TIMESTAMP, BYTEA)
    - Implement PostgreSQL-specific features: `RETURNING`, `ON CONFLICT`, `JSONB`
    - Support PostgreSQL binary protocol for parameter binding
    - _Requirements: 36.1-36.5_
  
  - [ ] 6.3 Implement MySQL dialect
    - Write `MySQLDialect` implementing `Dialect`
    - Map Mojo types to MySQL types (VARCHAR, INT, BIGINT, DECIMAL, DATETIME, BLOB)
    - Implement MySQL-specific features: `ON DUPLICATE KEY UPDATE`, backtick quoting
    - Support MySQL character set handling (utf8mb4)
    - _Requirements: 37.1-37.5_
  
  - [ ] 6.4 Implement SQLite dialect
    - Write `SQLiteDialect` implementing `Dialect`
    - Map Mojo types to SQLite types using type affinity (TEXT, INTEGER, REAL, BLOB)
    - Implement SQLite-specific features: `AUTOINCREMENT`, `WITHOUT ROWID`
    - Support SQLite type coercion rules
    - _Requirements: 38.1-38.5_
  
  - [ ]* 6.5 Write property test for dialect type mapping round-trip
    - **Property 30: Cross-Dialect Type Mapping Round-Trip**
    - **Validates: Requirements 35.16**
  
  - [ ]* 6.6 Write unit tests for dialect-specific SQL generation
    - Test PostgreSQL RETURNING clause
    - Test MySQL ON DUPLICATE KEY UPDATE
    - Test SQLite WITHOUT ROWID tables
    - _Requirements: 36.1-38.5_

- [ ] 7. Checkpoint - Ensure connection pooling and dialect system work correctly
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 8. Hydration Engine - Zero-Copy Result Processing
  - [ ] 8.1 Implement binary protocol parser for result sets
    - Write `BinaryParser` for PostgreSQL wire protocol (Parse/Bind/Execute/Sync)
    - Implement zero-copy field extraction without intermediate allocations
    - Add type-specific parsers for int2, int4, int8, float4, float8, text, bytea
    - _Requirements: 5.1, 5.2, 5.3_
  
  - [ ] 8.2 Build SIMD-accelerated string parsing
    - Implement SIMD-based UTF-8 validation using `simd_load` and `simd_cmp`
    - Add SIMD string scanning for delimiter detection (null terminators, quotes)
    - Optimize decimal string to number conversion using SIMD
    - _Requirements: 9.2_
  
  - [ ] 8.3 Create zero-copy row iterator with streaming
    - Write `RowIterator[T]` that yields rows without copying the entire result set
    - Implement lazy deserialization (parse fields on-demand)
    - Add batch fetching for large result sets (cursor-based streaming)
    - Support `__iter__()` and `__next__()` for Mojo iteration protocol
    - _Requirements: 5.4, 5.5_
  
  - [ ] 8.4 Implement type-safe hydration from rows to model instances
    - Write `hydrate[T: Model](row: Row) -> T` using compile-time field mapping
    - Map database columns to Mojo struct fields by name
    - Handle nullable columns with `Optional[T]` types
    - Add conversion for common types (timestamp strings to DateTime)
    - _Requirements: 1.2, 5.1_
  
  - [ ]* 8.5 Write property test for hydration round-trip
    - **Property 4: Hydration Round-Trip Preserves Values**
    - **Validates: Requirements 5.1**
  
  - [ ]* 8.6 Write unit tests for SIMD string parsing edge cases
    - Test invalid UTF-8 sequences
    - Test very long strings exceeding SIMD register width
    - Test strings with embedded nulls
    - _Requirements: 9.2_

- [ ] 9. ORM Layer - Session and Unit of Work
  - [ ] 9.1 Implement Session with identity map
    - Write `Session` with identity map (Dict[type + id, instance])
    - Implement `add()`, `get()`, `query()`, `delete()` methods
    - Add transaction management: `begin()`, `commit()`, `rollback()`
    - Track session state (clean, dirty, deleted entities)
    - _Requirements: 2.1, 2.2, 2.3, 3.1_
  
  - [ ] 9.2 Build change tracking and dirty detection
    - Implement diff-at-write dirty tracking via generated setters or `session.modify(entity, .field, value)` (write barrier); `__setattr__` interception is **removed** by amendment (Mojo value semantics — no interception possible)
    - Track field-level changes (old value → new value)
    - Support manual dirty state control: `mark_dirty()`, `mark_clean()`
    - _Requirements: 12.7, 4.14_
    - **Amended:** 03-orm-deep-dive A2 / DR-15
  
  - [ ] 9.3 Create Unit of Work pattern for flush logic
    - Write `UnitOfWork` to accumulate changes during a session
    - Implement topological sort for dependency-ordered writes (foreign keys)
    - Build flush pipeline: compute changes → sort → generate SQL → execute batch
    - Add cycle detection for circular foreign key references
    - _Requirements: 3.3, 3.4_
  
  - [ ] 9.4 Implement cascade operations
    - Add `cascade` parameter to relationship definitions (save, delete, update, merge, refresh)
    - Implement cascading save (persist child entities)
    - Implement cascading delete (remove related entities)
    - Handle cascade depth limits to prevent infinite recursion
    - _Requirements: 19.1-19.5_
  
  - [ ]* 9.5 Write property test for identity map uniqueness
    - **Property 5: Identity Map Ensures Object Uniqueness**
    - **Validates: Requirements 2.3**
  
  - [ ]* 9.6 Write property test for change detection
    - **Property 6: Change Tracking Detects All Modifications**
    - **Validates: Requirements 3.2**
  
  - [ ]* 9.7 Write unit tests for cascade operations
    - Test cascading save with nested objects
    - Test cascading delete with multiple levels
    - Test cascade depth limits
    - _Requirements: 19.1-19.5_

- [ ] 10. ORM Layer - Query Interface and Relationships
  - [ ] 10.1 Build fluent query API with method chaining
    - Write `Query[T]` class with methods: `filter()`, `order_by()`, `limit()`, `offset()`, `join()`
    - Implement query execution: `all()`, `first()`, `one()`, `count()`, `exists()`
    - Add lazy execution (queries build AST, only execute on terminal operation)
    - Support query composition (combine filters, add joins incrementally)
    - _Requirements: 1.1, 1.2, 1.3, 6.1, 6.2, 6.3_
  
  - [ ] 10.2 Implement join operations and relationship traversal
    - Add `join()` method with automatic foreign key detection
    - Implement `left_join()`, `right_join()`, `outer_join()`
    - Support chained joins through multiple relationships
    - Add `select_related()` for eager loading via JOIN
    - _Requirements: 16.1, 16.2, 16.3, 16.4, 18.1_
  
  - [ ] 10.3 Create lazy-loading and eager-loading strategies
    - Implement `prefetch_related()` for N+1 prevention using separate queries
    - Add `joinedload()` for eager loading via SQL JOIN
    - Implement `subqueryload()` for eager loading via subquery
    - Track loaded relationships to avoid redundant queries
    - _Requirements: 18.2, 18.3, 18.4, 18.5_
  
  - [ ] 10.4 Define relationship types (one-to-many, many-to-one, many-to-many)
    - Declare relationship metadata with `back_populates` for bidirectional relationships
    - Add `foreign_key` parameter for explicit FK specification
    - Support many-to-many with association tables
    - Implement relationship loading strategies (lazy, eager, joined, subquery)
    - _Requirements: 17.1, 17.2, 17.3, 17.4, 17.5_
  
  - [ ]* 10.5 Write property test for query composition
    - **Property 7: Query Filters Compose Associatively**
    - **Validates: Requirements 1.1**
  
  - [ ]* 10.6 Write property test for eager loading correctness
    - **Property 8: Eager Loading Produces Same Results as Lazy Loading**
    - **Validates: Requirements 18.5**
  
  - [ ]* 10.7 Write unit tests for relationship loading
    - Test one-to-many bidirectional relationships
    - Test many-to-many with association table
    - Test circular relationships
    - _Requirements: 17.1-17.5_

- [ ] 11. Checkpoint - Ensure ORM core functionality works correctly
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 12. Migration Engine - Schema Evolution
  - [ ] 12.1 Implement schema introspection for existing databases
    - Write `introspect_schema()` to query database metadata (information_schema, pg_catalog, sqlite_master)
    - Extract tables, columns, indexes, foreign keys, constraints
    - Build internal `Schema` representation from database metadata
    - _Requirements: 39.1_
  
  - [ ] 12.2 Build schema differ for detecting changes
    - Implement `SchemaDiff` to compare two `Schema` objects
    - Detect added/removed tables, columns, indexes, foreign keys
    - Detect modified columns (type, nullability, default value changes)
    - Generate diff report with operation types (ADD, DROP, ALTER)
    - _Requirements: 3.1–5_
  
  - [ ] 12.3 Create DDL generator for migration scripts
    - Write `DDLGenerator` to convert schema diffs to SQL DDL
    - Generate dialect-specific DDL (CREATE TABLE, ALTER TABLE, DROP TABLE, CREATE INDEX, etc.)
    - Support reversible migrations (up and down operations)
    - Add transaction wrapping for atomic schema changes
    - _Requirements: 3.6–9, 3.11–12, 63_
  
  - [ ] 12.4 Plan dependencies by operation ID, including catalog objects, drop ordering and stable tie-breaking. Split cyclic foreign keys before sorting. Require complete coverage or a pre-emission error.
    - _Requirements: 3.6–8, 17.1–3, 63, 67_

  - [ ] 12.5 Add migration versioning and tracking
    - Create `migrations` table to track applied migrations
    - Implement `apply_migration()` to execute and record migrations
    - Add `rollback_migration()` for reverting migrations
    - Support migration history and status queries
    - _Requirements: 3.10, 63_
  
  - [ ]* 12.6 Write property test for schema diff symmetry
    - **Property 9: Schema Diff Applied Then Reversed Is Identity**
    - **Validates: Requirements 3.8, 3.13**
  
  - [ ]* 12.7 Exercise [Property 7](design.md#property-7-migration-dependency-ordering). Add two columns and an index to one table. Supply child before parent in the input. Require every operation exactly once, referenced key before use, and reverse drop order. Repeat with the parent already present and then missing.
    - **Validates: Requirements 3.6–8, 17.1–3**

  - [ ]* 12.8 Plan self-references and two mutually referencing tables. Check that all split constraints appear exactly once after both endpoints exist, disappear first on rollback and retain declared timing. Reject unsupported changes and residual cycles with no emitted SQL.
    - _Requirements: 3.6–8, 3.13, 17.1–3_

- [ ] 13. Security Layer - SQL Injection Prevention
  - [ ] 13.1 Implement parameterized query system with provenance tracking
    - Extend SQL value metadata with provenance: UserInput, DatabaseLoaded, DeveloperConstant
    - Tag all user inputs as UserInput automatically
    - Implement compile-time enforcement: UserInput values must use placeholders
    - _Requirements: 48.1, 48.2, 48.3_
  
  - [ ] 13.2 Build second-order SQL injection protection
    - Track provenance through database round-trips
    - Re-tag database-loaded values that originated from user input as UserInput
    - Add `sanitize()` function for explicit provenance removal (with security review requirement)
    - _Requirements: 48.4_
  
  - [ ] 13.3 Create table/column name validation whitelist
    - Implement `IdentifierWhitelist` with allowed table/column/schema names
    - Validate dynamic identifiers against whitelist before SQL generation
    - Reject queries with unrecognized identifiers
    - _Requirements: 48.5_
  
  - [ ] 13.4 Implement operator injection prevention
    - Validate operator tokens against allowed list (<, >, =, !=, LIKE, IN, etc.)
    - Reject queries with string-concatenated operators
    - Add compile-time operator validation in query builder
    - _Requirements: 48.6_
  
  - [ ]* 13.5 Write property test for parameterization enforcement
    - **Property 11: User Input Always Uses Placeholders**
    - **Validates: Requirements 48.3**
  
  - [ ]* 13.6 Write unit tests for SQL injection attack patterns
    - Test classic SQL injection attempts (1=1, UNION, comment injection)
    - Test second-order injection scenarios
    - Test operator injection attempts
    - Test identifier injection attempts
    - _Requirements: 48.1-48.6_

- [ ] 14. Security Layer - Additional Protections
  - [ ] 14.1 Implement mass assignment protection
    - Record protected fields in schema metadata
    - Implement whitelist/blacklist for bulk updates
    - Validate field access in `update()` and `merge()` methods
    - _Requirements: 49.1_
  
  - [ ] 14.2 Build connection pool exhaustion mitigation
    - Add per-IP/per-user connection limits
    - Implement connection request rate limiting
    - Add queuing with timeout for high-load scenarios
    - Track connection usage metrics per client
    - _Requirements: 49.2_
  
  - [ ] 14.3 Create audit logging for security events
    - Log failed security checks (injection attempts, invalid identifiers)
    - Log mass assignment violations
    - Log connection pool exhaustion events
    - Include context: IP, user, query, timestamp
    - _Requirements: 49.3_
  
  - [ ] 14.4 Implement rate limiting for query execution
    - Add query rate limiter with token bucket algorithm
    - Support per-user and global rate limits
    - Return 429 status or custom error on limit exceeded
    - _Requirements: 49.4_
  
  - [ ]* 14.5 Write property test for mass assignment protection
    - **Property 12: Protected Fields Reject Mass Assignment**
    - **Validates: Requirements 49.1**
  
  - [ ]* 14.6 Write unit tests for rate limiting
    - Test token bucket algorithm with burst allowance
    - Test per-user rate limit enforcement
    - Test rate limit reset after time window
    - _Requirements: 49.4_

- [ ] 15. Checkpoint - Ensure security and migration features work correctly
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 16. Advanced Features - Framework Integration
  - [ ] 16.1 Integrate with Sweet framework request/response lifecycle
    - Define explicit scoped session acquisition and release
    - Implement session-per-request pattern (open on request, close on response)
    - Add automatic transaction commit on success, rollback on error
    - Integrate with Sweet's middleware pipeline
    - _Requirements: 7.1, 7.2, 7.3_
  
  - [ ] 16.2 Add connection pool lifecycle hooks
    - Implement `on_startup()` for pool initialization
    - Implement `on_shutdown()` for graceful connection cleanup
    - Add health check endpoint for pool status
    - _Requirements: 8.3_
  
  - [ ] 16.3 Create ORM query API for Sweet controllers
    - Add `request.orm` property for session access in handlers
    - Implement pagination helpers for REST APIs
    - Add result serialization for JSON responses
    - _Requirements: 7.1_
  
  - [ ]* 16.4 Write integration tests with Sweet framework
    - Test session lifecycle in HTTP request handlers
    - Test transaction rollback on handler exceptions
    - Test pagination with large result sets
    - _Requirements: 7.1-7.3_

- [ ] 17. Advanced Features - Performance Monitoring
  - [ ] 17.1 Implement N+1 query detection
    - Track queries executed per request/session
    - Detect repeated queries with similar structure (varying only in WHERE clause)
    - Emit warnings when N+1 pattern detected
    - Suggest eager loading strategies in warnings
    - _Requirements: 20.1, 20.2_
  
  - [ ] 17.2 Build query plan analyzer
    - Consume passive redacted evidence only. Assert zero automatic query replays for DML and side-effecting SELECTs
    - Parse query plan output (PostgreSQL, MySQL, SQLite formats)
    - Detect missing indexes (sequential scans on large tables)
    - Emit warnings with optimization suggestions
    - _Requirements: 60.1–60.13_
  
  - [ ] 17.3 Create telemetry and metrics collection
    - Instrument query execution with timing (start, end, duration)
    - Track connection pool metrics (size, checkouts, wait time)
    - Track query cache hit/miss rates
    - Expose metrics via Prometheus-compatible endpoint
    - _Requirements: Performance targets in design_
  
  - [ ]* 17.4 Write integration tests for N+1 detection
    - Test detection with one-to-many relationships
    - Test detection with nested relationships
    - Test suppression of false positives with eager loading
    - _Requirements: 20.1, 20.2_

- [ ] 18. Advanced Features - Resilience and Reliability
  - [ ] 18.1 Implement circuit breaker for database failures
    - Write `CircuitBreaker` with states: Closed, Open, Half-Open
    - Track failure rate and error thresholds
    - Open circuit after consecutive failures, prevent request flood
    - Implement exponential backoff for reconnection attempts
    - _Requirements: 11.1, 11.2_
  
  - [ ] 18.2 Build automatic retry with exponential backoff
    - Implement retry logic for transient errors (connection timeouts, deadlocks)
    - Use exponential backoff with jitter
    - Add max retry limit and per-query retry budget
    - Log retry attempts and eventual failures
    - _Requirements: 11.3, 11.4_
  
  - [ ] 18.3 Create read replica routing
    - Add an explicit read replica option for read-only queries
    - Route SELECT queries to replicas, writes to primary
    - Implement replica health checks and failover
    - Support sticky sessions for read-after-write consistency
    - _Requirements: 12.1, 12.2, 12.3_
  
  - [ ]* 18.4 Write property test for circuit breaker state transitions
    - **Property 13: Circuit Breaker State Transitions Are Correct**
    - **Validates: Requirements 11.1**
  
  - [ ]* 18.5 Write unit tests for retry logic
    - Test retry on transient errors
    - Test max retry limit enforcement
    - Test exponential backoff timing
    - _Requirements: 11.3, 11.4_

- [ ] 19. Advanced Features - Optimizations
  - [ ] 19.1 Implement bulk insert optimization
    - Batch multiple INSERTs into single multi-value statement
    - Use database-specific bulk insert features (COPY for PostgreSQL, LOAD DATA for MySQL)
    - Add streaming bulk insert for large datasets
    - _Requirements: 13.1_
  
  - [ ] 19.2 Build query result caching
    - Implement LRU cache for query results with TTL
    - Use query SQL + parameters as cache key
    - Invalidate cache on writes to relevant tables
    - Support manual cache invalidation
    - _Requirements: 14.1, 14.2, 14.3_
  
  - [ ] 19.3 Create lazy attribute loading
    - Defer loading of large columns (BLOB, TEXT) until accessed
    - Implement `__getattr__` for on-demand loading
    - Track loaded attributes to avoid redundant queries
    - _Requirements: 15.1, 15.2_
  
  - [ ]* 19.4 Write property test for bulk insert correctness
    - **Property 14: Bulk Insert Produces Same Result as Individual Inserts**
    - **Validates: Requirements 13.1**
  
  - [ ]* 19.5 Write unit tests for query result cache invalidation
    - Test cache invalidation on INSERT, UPDATE, DELETE
    - Test TTL expiration
    - Test cache key generation with different parameters
    - _Requirements: 14.1-14.3_

- [ ] 20. Final Checkpoint - Ensure all advanced features work correctly
  - Ensure all tests pass, ask the user if questions arise.

- [ ] 21. Integration and Documentation
  - [ ] 21.1 Write comprehensive examples
    - Create example: Simple CRUD application
    - Create example: REST API with pagination
    - Create example: Many-to-many relationships
    - Create example: Migration workflow
    - Create example: Sweet framework integration
    - _Requirements: All requirements_
  
  - [ ] 21.2 Create API documentation
    - Document all public APIs with docstrings
    - Generate API reference documentation
    - Add usage examples to docstrings
    - Document configuration options
    - _Requirements: All requirements_
  
  - [ ] 21.3 Write benchmarking suite
    - Benchmark query generation (target: p99 < 1ms)
    - For [R3 X2](../../../docs/research/03-orm-deep-dive.md), compare MPMC try-pop plus bookkeeping with a sharded idle list on the same worker. Record p99 and show that the warm uncontended path performs no liveness I/O. Report waiting, validation and quarantine latency separately. Exclude ineligible connections from both candidate pools before timing.
    - Benchmark row hydration (target: 1M+ rows/second)
    - Benchmark throughput (target: 100K+ queries/second/core)
    - Compare against baseline (SQLAlchemy, Diesel, TypeORM)
    - _Requirements: Performance targets in design_
  
  - [ ] 21.4 Final integration testing
    - Test full CRUD lifecycle with Sweet framework
    - Test concurrent operations under load
    - Test generated SQL for every dialect. Run live tests only for enabled Mojo transports and assert unsupported_capability for the rest.
    - Test migration workflow end-to-end
    - Test security features under attack scenarios
    - _Requirements: All requirements_

## Notes

- Tasks marked with `*` are optional and can be skipped for faster MVP
- Each task references specific requirements for traceability
- Checkpoints ensure incremental validation at major phase boundaries
- Property tests validate universal correctness properties across generated inputs
- Unit tests validate specific examples, edge cases, and integration scenarios
- Security features are integrated throughout, not treated as afterthoughts
- Performance benchmarks validate achievement of design targets (sub-ms query gen, 1M+ rows/sec hydration)

## Task Dependency Graph

```json
{
  "waves": [
    { "id": 0, "tasks": ["1.1"] },
    { "id": 1, "tasks": ["1.2", "1.4", "1.5"] },
    { "id": 2, "tasks": ["1.3", "2.1"] },
    { "id": 3, "tasks": ["2.2", "2.3"] },
    { "id": 4, "tasks": ["2.4", "3.1"] },
    { "id": 5, "tasks": ["3.2", "3.3"] },
    { "id": 6, "tasks": ["3.4", "3.5"] },
    { "id": 7, "tasks": ["5.1"] },
    { "id": 8, "tasks": ["5.2", "5.3"] },
    { "id": 9, "tasks": ["5.4", "5.5", "5.6", "6.1"] },
    { "id": 10, "tasks": ["6.2", "6.3", "6.4"] },
    { "id": 11, "tasks": ["6.5", "6.6"] },
    { "id": 12, "tasks": ["8.1", "8.2"] },
    { "id": 13, "tasks": ["8.3", "8.4"] },
    { "id": 14, "tasks": ["8.5", "8.6", "9.1"] },
    { "id": 15, "tasks": ["9.2", "9.3", "9.4"] },
    { "id": 16, "tasks": ["9.5", "9.6", "9.7"] },
    { "id": 17, "tasks": ["10.1", "10.2"] },
    { "id": 18, "tasks": ["10.3", "10.4"] },
    { "id": 19, "tasks": ["10.5", "10.6", "10.7"] },
    { "id": 20, "tasks": ["12.1"] },
    { "id": 21, "tasks": ["12.2", "12.3"] },
    { "id": 22, "tasks": ["12.4", "12.5"] },
    { "id": 23, "tasks": ["12.6", "12.7", "12.8", "13.1"] },
    { "id": 24, "tasks": ["13.2", "13.3", "13.4"] },
    { "id": 25, "tasks": ["13.5", "13.6", "14.1", "14.2"] },
    { "id": 26, "tasks": ["14.3", "14.4"] },
    { "id": 27, "tasks": ["14.5", "14.6"] },
    { "id": 28, "tasks": ["16.1", "16.2"] },
    { "id": 29, "tasks": ["16.3", "16.4", "17.1"] },
    { "id": 30, "tasks": ["17.2", "17.3"] },
    { "id": 31, "tasks": ["17.4", "18.1"] },
    { "id": 32, "tasks": ["18.2", "18.3"] },
    { "id": 33, "tasks": ["18.4", "18.5", "19.1"] },
    { "id": 34, "tasks": ["19.2", "19.3"] },
    { "id": 35, "tasks": ["19.4", "19.5"] },
    { "id": 36, "tasks": ["21.1", "21.2"] },
    { "id": 37, "tasks": ["21.3", "21.4"] }
  ]
}
```

---

## Traceability Regeneration Directive (Amended: 03-orm-deep-dive A13 / DR-15)

The amendment set (A1–A18) renumbered and added requirements (Req 5/6/52 expanded; Reqs 61–66 added; Req 2/4/8/12/18/27/30/31/37/47/51/53/54/55/57 amended). Before implementation begins:

1. Regenerate every task's `_Requirements: x.y_` reference against the amended requirements.md. Known remappings from the research: task 5.x → reqs 5/6/52; task 8.x → reqs 2/10/55. Property-test tags regenerate against design.md Properties 1–49 (Property 49 added by A1).
2. Add implementation/verification tasks covering the new requirements: Req 61 (SCRAM auth), Req 62 (reset-on-return), Req 63 (migration safety), Req 64 (unknown-OID policy), Req 65 (read-your-writes), Req 66 (single-round-trip upsert).
3. Add a CI check that every grep-able `_Requirements: …` reference in this file resolves to an existing requirement/criterion in requirements.md.

This directive is normative; the mechanical re-reference pass happens at task-execution time, not at merge time.

## Additional acceptance obligations (held under S1)

- [ ] Req 8.7–13 and 62. Run the negative matrix with two tenants sharing local IDs, bare and substitute-tenant FK attempts, missing FORCE, owner, superuser and BYPASSRLS roles, and injected reset failure. Compare absent and forbidden status, body, timing distribution and redaction for reads and writes.
- [ ] Req 3, 63, 67. Roll N and N-1 concurrently. Overwrite an already populated target through an old writer, skip a locked low key, interrupt a batch and inject lag. Require pause, deterministic resume and repair before cutover. Reject incomplete parity, missing thresholds, stale manifests and live old workers. Exercise rollback and destructive restore separately.
- [ ] Req 68. Document each matrix path with generated DDL, representative predicates, plan fixtures and write-budget measurements. Reject unjustified EAV migrations and JSONB-only relationship constraints.
