# Requirements Document: Mojo ORM

## Introduction

This document specifies the functional and non-functional requirements for a high-performance Object-Relational Mapper (ORM) for Mojo 0.26, designed to integrate with the Sweet web framework. The ORM follows a SQLAlchemy-inspired architecture with a low-level Core layer and high-level ORM layer, leveraging Mojo's systems programming capabilities for zero-allocation query generation, SIMD-accelerated wire parsing, and compile-time type safety.

The ORM targets C10K-C1M concurrent operations through lock-free connection pooling, arena memory allocation, and binary protocol optimization, while maintaining developer ergonomics through compile-time query safety, automatic migration generation, and explicit state tracking.

## Glossary

- **ORM**: Object-Relational Mapper - the complete system including Core and ORM layers
- **Core_Layer**: Low-level SQL abstraction providing schema definition, expression builder, and connection management
- **ORM_Layer**: High-level abstraction providing models, sessions, Unit of Work, and identity mapping
- **Query_Engine**: Component responsible for type-safe SQL generation from compile-time AST macros
- **Hydration_Engine**: Zero-copy binary row parser that constructs model instances from wire protocol buffers
- **Migration_Engine**: Schema diffing and DDL generation system for database migrations
- **Session**: Unit of Work coordinator tracking entity state and managing database transactions
- **Identity_Map**: In-memory cache mapping primary keys to entity instances within a session
- **Connection_Pool**: Thread-safe connection manager with auto-tuning and health monitoring
- **Statement_Cache**: LRU cache for prepared statements to avoid repeated compilation
- **Wire_Protocol**: Binary database communication protocol (PostgreSQL Extended Query Protocol)
- **Arena_Allocator**: Stack-based memory allocator for query lifecycle with O(1) deallocation
- **2PC**: Two-Phase Commit protocol for distributed transactions
- **RLS**: Row Level Security for multi-tenant data isolation
- **DDL**: Data Definition Language (CREATE, ALTER, DROP statements)
- **DML**: Data Manipulation Language (SELECT, INSERT, UPDATE, DELETE statements)
- **SIMD**: Single Instruction Multiple Data - vectorized operations for parsing acceleration
- **Savepoint**: Named transaction checkpoint for nested transaction rollback
- **Dirty_Tracking**: Mechanism to detect modified entity fields for minimal UPDATE generation
- **Query_Budget**: Developer-facing limit on query count per request for performance monitoring
- **MPMC_Queue**: Multi-Producer Multi-Consumer lock-free queue for connection requests
- **Parametric_Type**: Compile-time type preserving column names and SQL types
- **UnsafePointer**: Raw memory pointer for zero-copy string views over buffers
- **Dialect**: Database-specific adapter implementing SQL compilation, type mapping, and feature capabilities
- **Dialect_Registry**: Central registry for discovering and loading dialect implementations
- **Type_System**: Generic type mapping layer that translates between Mojo types and dialect-specific SQL types
- **TypeDecorator**: Custom type implementation pattern for application-specific type conversions
- **Schema_Parser**: Component for introspecting live database schemas into ORM metadata
- **PostgreSQL_Dialect**: Dialect implementation for PostgreSQL with support for RETURNING, arrays, JSONB, CTEs, and advanced types
- **MySQL_Dialect**: Dialect implementation for MySQL with support for ON DUPLICATE KEY UPDATE, storage engines, and GIS types
- **SQLite_Dialect**: Dialect implementation for SQLite with type affinity system and FTS5 full-text search
- **Reflection_Cache**: In-memory cache for database schema introspection results
- **Pretty_Printer**: Component for formatting SQL/DDL statements with proper indentation for human readability

## Requirements

### Requirement 1: Compile-Time Type-Safe Query Engine

**User Story:** As a developer, I want compile-time verified SQL queries, so that type errors are caught before runtime and I get IDE auto-complete for columns and tables.

#### Acceptance Criteria

1. THE Query_Engine SHALL generate SQL statements at compile-time using AST macros
2. THE Query_Engine SHALL preserve column names and SQL types in parametric types
3. WHEN a query references a non-existent column, THE Query_Engine SHALL produce a compile-time error
4. WHEN a query applies an invalid operation to a column type, THE Query_Engine SHALL produce a compile-time error
5. THE Query_Engine SHALL provide zero-allocation static SQL string generation
6. THE Query_Engine SHALL support SELECT, INSERT, UPDATE, DELETE, and JOIN operations
7. THE Query_Engine SHALL support WHERE clauses with AND, OR, NOT, comparison operators
8. THE Query_Engine SHALL support ORDER BY, GROUP BY, HAVING, LIMIT, and OFFSET clauses
9. THE Query_Engine SHALL generate parameterized queries using placeholders ($1, $2, etc.)
10. FOR ALL valid query objects, the generated SQL SHALL be syntactically correct

### Requirement 2: Zero-Copy Binary Row Hydration

**User Story:** As a developer, I want minimal memory allocation during query results parsing, so that my application achieves high throughput under load.

#### Acceptance Criteria

1. THE Hydration_Engine SHALL parse PostgreSQL binary wire protocol without intermediate allocations
2. THE Hydration_Engine SHALL use UnsafePointer-based views over wire buffers for string columns
3. THE Hydration_Engine SHALL use SIMD instructions for accelerated field extraction when available
4. WHEN parsing a result row, THE Hydration_Engine SHALL construct model instances with zero copies of numeric types
5. THE Hydration_Engine SHALL support INTEGER, BIGINT, REAL, DOUBLE, TEXT, VARCHAR, BOOLEAN, TIMESTAMP, DATE, NUMERIC, and BYTEA types
6. WHEN a wire protocol field type mismatches the model field type, THE Hydration_Engine SHALL return an error
7. THE Hydration_Engine SHALL handle NULL values by setting optional fields to None
8. THE Hydration_Engine SHALL validate wire buffer bounds before reading to prevent buffer overruns
9. FOR ALL result sets, hydration time SHALL scale linearly with row count

### Requirement 3: Live Migration Engine

**User Story:** As a developer, I want automatic database migration generation from model changes, so that I don't manually write DDL scripts.

#### Acceptance Criteria

1. THE Migration_Engine SHALL compare code-defined schemas against live database schemas
2. THE Migration_Engine SHALL detect added tables, dropped tables, renamed tables
3. THE Migration_Engine SHALL detect added columns, dropped columns, renamed columns, and column type changes
4. THE Migration_Engine SHALL detect added indexes, dropped indexes, and index definition changes
5. THE Migration_Engine SHALL detect added foreign keys, dropped foreign keys, and constraint changes
6. THE Migration_Engine SHALL generate DDL statements ordered by dependency using topological sorting
7. WHEN a circular foreign key dependency exists, THE Migration_Engine SHALL use deferred constraints
8. THE Migration_Engine SHALL generate reversible DOWN migrations for each UP migration
9. THE Migration_Engine SHALL support PostgreSQL, MySQL, and SQLite dialects
10. THE Migration_Engine SHALL store applied migration history in a schema_migrations table
11. WHEN an irreversible operation is detected (e.g., DROP COLUMN without backup), THE Migration_Engine SHALL warn the developer
12. THE Pretty_Printer SHALL format DDL statements with proper indentation and readability
13. FOR ALL schema pairs, running the generated migration then comparing schemas SHALL show equivalence (round-trip property)

### Requirement 4: Core and ORM Layer Separation

**User Story:** As a developer, I want access to both low-level SQL control and high-level ORM convenience, so that I can optimize performance-critical queries while using ORM for standard CRUD operations.

#### Acceptance Criteria

1. THE Core_Layer SHALL provide schema definition primitives (Table, Column, Index, ForeignKey)
2. THE Core_Layer SHALL provide SQL expression AST builders (Select, Insert, Update, Delete, Join)
3. THE Core_Layer SHALL provide connection pool management
4. THE Core_Layer SHALL execute raw SQL statements with parameter binding
5. THE ORM_Layer SHALL provide declarative model definitions with inheritance support
6. THE ORM_Layer SHALL provide Session-based Unit of Work pattern
7. THE ORM_Layer SHALL provide Identity_Map for entity caching within a session
8. THE ORM_Layer SHALL track entity state (transient, persistent, dirty, detached, deleted)
9. THE ORM_Layer SHALL generate DML statements from entity state changes
10. THE ORM_Layer SHALL support relationships (one-to-many, many-to-one, many-to-many)
11. THE ORM_Layer SHALL support lazy loading, eager loading, and explicit loading strategies
12. WHEN using Core_Layer, developers SHALL have explicit control over all SQL generation
13. WHEN using ORM_Layer, developers SHALL interact with entities without writing SQL

### Requirement 5: Production-Grade Connection Pool

**User Story:** As a developer, I want a robust connection pool with health monitoring and auto-tuning, so that my application gracefully handles database failures and load spikes.

#### Acceptance Criteria

1. THE Connection_Pool SHALL maintain separate pools per database host-port combination
2. THE Connection_Pool SHALL reuse idle connections when available
3. THE Connection_Pool SHALL enforce a configurable maximum pool size per host
4. WHEN the pool is at capacity, THE Connection_Pool SHALL queue connection requests using MPMC_Queue
5. THE Connection_Pool SHALL remove idle connections after a configurable timeout
6. WHEN a connection experiences an error, THE Connection_Pool SHALL remove it from the pool
7. THE Connection_Pool SHALL track connection lifecycle metrics (created, reused, closed, errors)
8. THE Connection_Pool SHALL perform periodic health checks on idle connections
9. THE Connection_Pool SHALL detect connection leaks by tracking checkout duration
10. WHEN checkout duration exceeds a threshold, THE Connection_Pool SHALL log a warning with stack trace
11. THE Connection_Pool SHALL dynamically adjust pool size based on wait queue depth
12. THE Connection_Pool SHALL support graceful shutdown with connection draining
13. THE Connection_Pool SHALL integrate with Prometheus for metrics export

### Requirement 6: Prepared Statement Cache

**User Story:** As a developer, I want frequently executed queries to avoid repeated compilation, so that my application achieves consistent low latency.

#### Acceptance Criteria

1. THE Statement_Cache SHALL store prepared statements in an LRU cache
2. THE Statement_Cache SHALL use SQL text as cache key
3. WHEN a cache hit occurs, THE Statement_Cache SHALL reuse the prepared statement
4. WHEN the cache is full, THE Statement_Cache SHALL evict the least recently used statement
5. THE Statement_Cache SHALL enforce a configurable maximum cache size
6. THE Statement_Cache SHALL track cache hit rate and eviction count
7. WHEN a connection is released, THE Statement_Cache SHALL preserve prepared statements
8. WHEN a connection is removed due to error, THE Statement_Cache SHALL invalidate associated statements

### Requirement 7: Two-Phase Commit for Distributed Transactions

**User Story:** As a developer, I want to coordinate transactions across multiple databases, so that I can maintain data consistency in distributed systems.

#### Acceptance Criteria

1. THE Session SHALL support Two-Phase Commit protocol (PREPARE TRANSACTION, COMMIT PREPARED, ROLLBACK PREPARED)
2. WHEN coordinating multiple databases, THE Session SHALL track transaction state for each participant
3. THE Session SHALL execute PREPARE on all participants before COMMIT PREPARED
4. IF any participant fails PREPARE, THEN THE Session SHALL execute ROLLBACK on all participants
5. THE Session SHALL log 2PC transaction identifiers for recovery
6. THE Session SHALL support timeout-based transaction abortion
7. WHEN a 2PC transaction is in doubt, THE Session SHALL provide manual recovery operations

### Requirement 8: Multi-Tenant Row Level Security

**User Story:** As a developer, I want automatic tenant isolation in queries, so that users cannot access other tenants' data.

#### Acceptance Criteria

1. THE Session SHALL accept a tenant_id parameter for multi-tenant mode
2. WHEN tenant_id is set, THE Query_Engine SHALL automatically inject WHERE tenant_id = $tenant clauses
3. THE Query_Engine SHALL apply tenant filters to SELECT, UPDATE, and DELETE statements
4. THE Query_Engine SHALL validate INSERT statements include the correct tenant_id
5. WHEN a query manually specifies a different tenant_id, THE Query_Engine SHALL raise an error
6. THE Session SHALL prevent raw SQL execution in multi-tenant mode unless explicitly allowed

### Requirement 9: Arena Memory Allocator for Query Lifecycle

**User Story:** As a developer, I want minimal memory management overhead during query execution, so that my application minimizes GC pressure and allocation latency.

#### Acceptance Criteria

1. THE Query_Engine SHALL allocate query AST nodes from an Arena_Allocator
2. THE Session SHALL allocate entity tracking structures from an Arena_Allocator
3. WHEN a query completes, THE ORM SHALL deallocate the entire arena in O(1) time
4. THE Arena_Allocator SHALL pre-allocate memory blocks to avoid repeated system calls
5. THE Arena_Allocator SHALL support configurable block size for different workload patterns
6. WHEN arena memory is exhausted, THE Arena_Allocator SHALL allocate additional blocks
7. THE ORM SHALL reuse arenas across requests in thread-local storage

### Requirement 10: SIMD-Accelerated Wire Protocol Parsing

**User Story:** As a developer, I want fast parsing of database wire protocol messages, so that my application achieves high throughput on large result sets.

#### Acceptance Criteria

1. THE Hydration_Engine SHALL detect SIMD support (AVX2, AVX-512) at compile-time
2. WHEN SIMD is available, THE Hydration_Engine SHALL use vectorized operations for delimiter detection
3. THE Hydration_Engine SHALL use SIMD for length-prefixed string extraction
4. THE Hydration_Engine SHALL use SIMD for numeric type conversion when alignment allows
5. WHEN SIMD is unavailable, THE Hydration_Engine SHALL fall back to scalar parsing
6. FOR ALL wire protocol messages, SIMD and scalar parsing SHALL produce identical results

### Requirement 11: Query Deduplication Within Request Context

**User Story:** As a developer, I want duplicate queries within a request to be coalesced, so that my application avoids redundant database round-trips.

#### Acceptance Criteria

1. THE Session SHALL track in-flight queries by SQL text and parameters
2. WHEN an identical query is issued while another is pending, THE Session SHALL wait for the first query to complete
3. THE Session SHALL share the result of the first query with all waiting callers
4. THE Session SHALL clear the deduplication cache at transaction boundaries
5. WHEN queries have different isolation levels, THE Session SHALL NOT deduplicate them

### Requirement 12: Explicit Dirty State Inspection

**User Story:** As a developer, I want to inspect which entity fields have changed, so that I can understand what will be persisted before committing.

#### Acceptance Criteria

1. THE Session SHALL track original and current values for all loaded entities
2. THE Session SHALL provide a method to retrieve dirty entities
3. THE Session SHALL provide a method to retrieve dirty fields for a specific entity
4. THE Session SHALL provide a method to inspect pending INSERT, UPDATE, DELETE operations
5. THE Session SHALL allow developers to manually mark entities as clean or dirty
6. WHEN an entity field is modified, THE Session SHALL automatically mark it as dirty

### Requirement 13: Query Budget for Development and Staging

**User Story:** As a developer, I want to limit the number of queries per request in non-production environments, so that I detect N+1 query problems early.

#### Acceptance Criteria

1. THE Session SHALL accept a query_budget parameter
2. WHEN query_budget is set, THE Session SHALL count all executed queries
3. WHEN query count exceeds the budget, THE Session SHALL raise an error with query details
4. THE Session SHALL exclude budget enforcement in production mode by default
5. THE Session SHALL log queries that contribute to budget exhaustion

### Requirement 14: Built-in Metrics and Observability

**User Story:** As a developer, I want the ORM to expose performance metrics, so that I can monitor database performance in production.

#### Acceptance Criteria

1. THE ORM SHALL expose query execution time (min, max, mean, p50, p95, p99)
2. THE ORM SHALL expose connection pool metrics (active, idle, wait queue depth)
3. THE ORM SHALL expose statement cache metrics (hit rate, evictions)
4. THE ORM SHALL expose transaction metrics (commits, rollbacks, duration)
5. THE ORM SHALL support Prometheus metric export format
6. THE ORM SHALL support OpenTelemetry span creation for distributed tracing
7. THE ORM SHALL tag metrics with query type (SELECT, INSERT, UPDATE, DELETE)

### Requirement 15: Nested Transactions with Savepoints

**User Story:** As a developer, I want to roll back part of a transaction without aborting the entire transaction, so that I can implement error recovery within complex workflows.

#### Acceptance Criteria

1. THE Session SHALL support creating named savepoints within a transaction
2. THE Session SHALL support rolling back to a specific savepoint
3. THE Session SHALL support releasing a savepoint to free resources
4. WHEN rolling back to a savepoint, THE Session SHALL discard changes after that savepoint
5. WHEN a nested transaction fails, THE Session SHALL roll back to the parent savepoint
6. THE Session SHALL enforce savepoint naming uniqueness within a transaction

### Requirement 16: Precision Handling for NUMERIC and DECIMAL Types

**User Story:** As a developer, I want accurate representation of financial and scientific data, so that my application avoids floating-point rounding errors.

#### Acceptance Criteria

1. THE ORM SHALL represent NUMERIC and DECIMAL columns using arbitrary-precision arithmetic
2. THE ORM SHALL preserve exact decimal values during round-trip (database → model → database)
3. THE ORM SHALL raise an error when precision loss would occur during type conversion
4. THE ORM SHALL support configurable precision and scale for NUMERIC columns
5. FOR ALL NUMERIC values, parse(format(x)) SHALL equal x (round-trip property)

### Requirement 17: Circular Foreign Key Dependency Resolution

**User Story:** As a developer, I want to define models with circular references, so that I can represent complex domain relationships.

#### Acceptance Criteria

1. THE Migration_Engine SHALL detect circular foreign key dependencies using graph analysis
2. WHEN circular dependencies exist, THE Migration_Engine SHALL use DEFERRABLE INITIALLY DEFERRED constraints
3. THE Migration_Engine SHALL generate DDL that creates tables in dependency order
4. THE ORM_Layer SHALL support forward declarations for circular model references
5. THE Session SHALL flush entities in dependency order to satisfy foreign key constraints

### Requirement 18: Identity Map Invalidation on Bulk Updates

**User Story:** As a developer, I want the identity map to remain consistent when bulk operations bypass entity loading, so that I don't see stale data.

#### Acceptance Criteria

1. WHEN a bulk UPDATE or DELETE is executed, THE Session SHALL invalidate affected entities in the Identity_Map
2. THE Session SHALL provide a method to manually invalidate specific entities
3. THE Session SHALL provide a method to clear the entire Identity_Map
4. WHEN an invalidated entity is accessed, THE Session SHALL reload it from the database
5. THE Session SHALL warn when bulk operations are detected that may cause staleness

### Requirement 19: Integration with Sweet Framework Async I/O

**User Story:** As a developer, I want the ORM to integrate seamlessly with Sweet's async event loop, so that database queries don't block the server.

#### Acceptance Criteria

1. THE ORM SHALL provide async methods for all query operations (execute_async, fetch_all_async, fetch_one_async)
2. THE ORM SHALL integrate with Sweet's libuv event loop for non-blocking I/O
3. THE ORM SHALL support pipelining multiple queries on a single connection
4. WHEN a query is executing, THE ORM SHALL yield control to the event loop
5. THE ORM SHALL support async context managers for transaction management
6. THE ORM SHALL propagate cancellation signals to abort in-flight queries

### Requirement 20: Connection Leak Detection and Prevention

**User Story:** As a developer, I want automatic detection of connection leaks, so that my application doesn't exhaust the connection pool.

#### Acceptance Criteria

1. THE Connection_Pool SHALL track the time each connection is checked out
2. WHEN checkout duration exceeds a configurable threshold, THE Connection_Pool SHALL log a warning
3. THE Connection_Pool SHALL capture stack traces at checkout for leak diagnosis
4. THE Connection_Pool SHALL forcibly reclaim connections after a maximum checkout duration
5. THE Connection_Pool SHALL expose metrics on checkout duration distribution

### Requirement 21: Schema Parser for Database Introspection

**User Story:** As a developer, I want to inspect existing database schemas, so that I can generate models from legacy databases or validate migrations.

#### Acceptance Criteria

1. THE Migration_Engine SHALL parse live database schemas into schema objects
2. THE Schema_Parser SHALL detect tables, columns, data types, constraints, and indexes
3. THE Schema_Parser SHALL support PostgreSQL, MySQL, and SQLite information schema queries
4. THE Schema_Parser SHALL handle dialect-specific type mappings
5. THE Pretty_Printer SHALL format schema objects back into CREATE TABLE DDL
6. FOR ALL databases, parsing the schema then generating DDL then parsing again SHALL produce equivalent schema objects (round-trip property)

### Requirement 22: Query Logging with Parameter Sanitization

**User Story:** As a developer, I want to log all database queries for debugging, so that I can trace application behavior, but sensitive parameters should be redacted.

#### Acceptance Criteria

1. THE Session SHALL log all executed queries with parameters
2. THE Session SHALL redact parameters matching sensitive patterns (password, token, secret, ssn, credit_card)
3. THE Session SHALL provide configurable log levels (DEBUG, INFO, WARN, ERROR)
4. THE Session SHALL include query execution time in log entries
5. THE Session SHALL support structured logging with key-value fields

### Requirement 23: Batch Insert Optimization

**User Story:** As a developer, I want to insert multiple rows efficiently, so that bulk data loading achieves high throughput.

#### Acceptance Criteria

1. THE Session SHALL detect multiple pending INSERT operations for the same table
2. THE Session SHALL batch INSERT operations into multi-row INSERT statements
3. THE Session SHALL support PostgreSQL COPY protocol for maximum throughput
4. THE Session SHALL preserve entity identity map after batch inserts
5. THE Session SHALL enforce batch size limits to avoid exceeding protocol limits

### Requirement 24: Soft Delete Support

**User Story:** As a developer, I want to mark rows as deleted without physical removal, so that I can implement audit trails and data recovery.

#### Acceptance Criteria

1. THE ORM_Layer SHALL support a deleted_at timestamp column for soft delete
2. WHEN soft delete is enabled, THE Session SHALL exclude deleted rows from queries by default
3. THE Session SHALL provide a method to include deleted rows in queries explicitly
4. THE Session SHALL update deleted_at instead of executing DELETE statements
5. THE Session SHALL support permanent delete (hard delete) as an explicit operation

### Requirement 25: Optimistic Locking with Version Column

**User Story:** As a developer, I want to detect concurrent modifications, so that my application prevents lost updates.

#### Acceptance Criteria

1. THE ORM_Layer SHALL support a version column (integer or timestamp) for optimistic locking
2. WHEN updating an entity, THE Session SHALL include WHERE version = $old_version
3. IF the UPDATE affects zero rows, THEN THE Session SHALL raise a concurrency error
4. THE Session SHALL automatically increment the version column on each update
5. THE Session SHALL provide the old and new version in the concurrency error for retry logic

### Requirement 26: Read Replica Support with Automatic Routing

**User Story:** As a developer, I want read queries to use read replicas, so that I can scale read throughput without overloading the primary database.

#### Acceptance Criteria

1. THE Connection_Pool SHALL accept separate configuration for primary and replica connection strings
2. THE Session SHALL route SELECT queries to replicas by default
3. THE Session SHALL route INSERT, UPDATE, DELETE queries to the primary database
4. THE Session SHALL provide a method to force a query to use the primary (read-after-write consistency)
5. WHEN in a transaction, THE Session SHALL route all queries to the primary

### Requirement 27: Database-Agnostic Expression Language

**User Story:** As a developer, I want to write queries that work across PostgreSQL, MySQL, and SQLite, so that I can support multiple deployment targets.

#### Acceptance Criteria

1. THE Query_Engine SHALL provide database-agnostic expression builders (eq, ne, lt, gt, le, ge, like, in_, not_in)
2. THE Query_Engine SHALL compile expressions to dialect-specific SQL
3. THE Query_Engine SHALL handle dialect-specific syntax (LIMIT/OFFSET vs FETCH/OFFSET, CONCAT operator)
4. THE Query_Engine SHALL map Mojo types to dialect-specific SQL types
5. THE Query_Engine SHALL handle dialect-specific date/time functions

### Requirement 28: Relationship Loading Strategy Configuration

**User Story:** As a developer, I want explicit control over when related entities are loaded, so that I can optimize query performance.

#### Acceptance Criteria

1. THE ORM_Layer SHALL support lazy loading (load on access), eager loading (JOIN), and explicit loading (separate query)
2. THE ORM_Layer SHALL provide a joinedload() method to eagerly load relationships with JOIN
3. THE ORM_Layer SHALL provide a selectinload() method to load relationships with a separate IN query
4. THE ORM_Layer SHALL detect N+1 query patterns and log warnings
5. THE ORM_Layer SHALL provide a subqueryload() method to load relationships with a correlated subquery

### Requirement 29: Custom SQL Function Registration

**User Story:** As a developer, I want to register custom database functions, so that I can use database-specific features in queries.

#### Acceptance Criteria

1. THE Query_Engine SHALL provide a mechanism to register custom SQL functions
2. THE Query_Engine SHALL validate custom function argument count and types at compile-time
3. THE Query_Engine SHALL generate correct SQL function calls with proper escaping
4. THE Query_Engine SHALL support aggregate functions (SUM, COUNT, AVG, MIN, MAX)
5. THE Query_Engine SHALL support window functions (ROW_NUMBER, RANK, LEAD, LAG)

### Requirement 30: Query Result Streaming for Large Result Sets

**User Story:** As a developer, I want to process large result sets without loading everything into memory, so that my application handles large queries efficiently.

#### Acceptance Criteria

1. THE Session SHALL provide a streaming query method that returns an iterator
2. THE Session SHALL fetch rows in configurable batch sizes during iteration
3. THE Session SHALL hold a database cursor open during streaming
4. WHEN iteration is abandoned, THE Session SHALL close the cursor and release the connection
5. THE Session SHALL support async iteration for streaming queries

### Requirement 31: Pluggable Dialect System Architecture

**User Story:** As a developer, I want database-specific behavior isolated in dialect modules, so that I can extend the ORM with new database backends without modifying core code.

#### Acceptance Criteria

1. THE ORM SHALL define a Dialect interface specifying type mapping, SQL compilation, and feature capabilities
2. THE ORM SHALL provide built-in dialects for PostgreSQL, MySQL, and SQLite
3. THE Dialect_Registry SHALL discover and register dialects at compile-time
4. WHEN connecting to a database, THE Connection_Pool SHALL select the appropriate dialect based on connection string scheme
5. THE Dialect SHALL expose a capabilities object indicating supported features (RETURNING, CTEs, window functions, JSON operators)
6. THE Dialect SHALL provide server version detection methods to enable/disable version-specific features
7. THE Dialect SHALL implement feature negotiation to gracefully degrade when features are unavailable
8. THE Dialect SHALL define parameter placeholder style (positional $1/$2, named :param, question mark ?)
9. THE Dialect SHALL define identifier quoting rules (double quotes, backticks, square brackets)
10. THE Dialect SHALL provide error code mapping to ORM exception types

### Requirement 32: PostgreSQL-Specific Features

**User Story:** As a developer, I want to leverage PostgreSQL's advanced features, so that I can build applications that fully utilize PostgreSQL's capabilities.

#### Acceptance Criteria

1. WHEN using PostgreSQL dialect, THE Query_Engine SHALL support RETURNING clause for INSERT, UPDATE, and DELETE statements
2. THE PostgreSQL_Dialect SHALL support array types (INTEGER[], TEXT[], etc.) with compile-time element type checking
3. THE PostgreSQL_Dialect SHALL support JSONB and JSON column types with operators (->>, ->, @>, ?, ?&, ?|, #-, #>)
4. THE PostgreSQL_Dialect SHALL support composite types defined in the database schema
5. THE PostgreSQL_Dialect SHALL support LISTEN and NOTIFY for pub/sub messaging patterns
6. THE PostgreSQL_Dialect SHALL support DISTINCT ON for row deduplication with ordering
7. THE PostgreSQL_Dialect SHALL support Common Table Expressions (WITH ... AS) for recursive and non-recursive queries
8. THE PostgreSQL_Dialect SHALL support window functions with PostgreSQL-specific frame clauses (RANGE, ROWS, GROUPS)
9. THE PostgreSQL_Dialect SHALL support full-text search with tsvector and tsquery types and operators (@@, @@, to_tsvector, to_tsquery)
10. THE PostgreSQL_Dialect SHALL support range types (int4range, int8range, numrange, tsrange, tstzrange, daterange) with operators (@>, <@, &&, <<, >>)
11. THE PostgreSQL_Dialect SHALL support COPY protocol for bulk INSERT and COPY TO for bulk export
12. THE PostgreSQL_Dialect SHALL support advisory locks (pg_advisory_lock, pg_try_advisory_lock, pg_advisory_unlock)
13. THE PostgreSQL_Dialect SHALL support ON CONFLICT DO UPDATE and ON CONFLICT DO NOTHING for upsert operations
14. THE PostgreSQL_Dialect SHALL support partitioned tables (PARTITION BY RANGE, LIST, HASH)
15. THE PostgreSQL_Dialect SHALL support generated columns with GENERATED ALWAYS AS (expression) STORED
16. THE PostgreSQL_Dialect SHALL map Mojo types to PostgreSQL types (Int16→INT2, Int32→INT4, Int64→INT8, String→TEXT)

### Requirement 33: MySQL-Specific Features

**User Story:** As a developer, I want to leverage MySQL's specific features, so that I can build applications that fully utilize MySQL's capabilities.

#### Acceptance Criteria

1. WHEN using MySQL dialect, THE Query_Engine SHALL support ON DUPLICATE KEY UPDATE for upsert operations
2. THE MySQL_Dialect SHALL support REPLACE INTO statement for atomic delete-then-insert
3. THE MySQL_Dialect SHALL support MySQL-specific string functions (CONCAT_WS, GROUP_CONCAT with separator)
4. THE MySQL_Dialect SHALL support full-text search with MATCH ... AGAINST syntax and boolean mode
5. THE MySQL_Dialect SHALL support spatial and GIS types (POINT, LINESTRING, POLYGON, GEOMETRY) with spatial functions
6. THE MySQL_Dialect SHALL support JSON column type with path expressions (JSON_EXTRACT, JSON_SET, JSON_REPLACE, JSON_ARRAY_APPEND)
7. THE MySQL_Dialect SHALL support AUTO_INCREMENT column attribute and retrieve generated IDs via LAST_INSERT_ID()
8. THE MySQL_Dialect SHALL support storage engine selection (ENGINE=InnoDB, ENGINE=MyISAM) in CREATE TABLE statements
9. THE MySQL_Dialect SHALL support per-column character set and collation specification (CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci)
10. THE MySQL_Dialect SHALL support ENUM and SET column types with validation
11. THE MySQL_Dialect SHALL support unsigned integer types (TINYINT UNSIGNED, INT UNSIGNED, BIGINT UNSIGNED)
12. THE MySQL_Dialect SHALL support ZEROFILL and display width attributes for numeric types
13. THE MySQL_Dialect SHALL support INSERT IGNORE to silently skip duplicate key errors
14. THE MySQL_Dialect SHALL support multi-table UPDATE and DELETE statements with JOIN syntax
15. THE MySQL_Dialect SHALL map Mojo types to MySQL types (Int8→TINYINT, Int16→SMALLINT, Int32→INT, Int64→BIGINT, String→VARCHAR or TEXT)

### Requirement 34: SQLite-Specific Features

**User Story:** As a developer, I want to leverage SQLite's features and handle its limitations, so that I can build embedded database applications efficiently.

#### Acceptance Criteria

1. WHEN using SQLite dialect, THE Query_Engine SHALL distinguish AUTOINCREMENT from simple INTEGER PRIMARY KEY
2. THE SQLite_Dialect SHALL provide workarounds for limited ALTER TABLE support using table recreation (CREATE temp, INSERT SELECT, DROP, RENAME)
3. THE SQLite_Dialect SHALL implement SQLite's type affinity system mapping Mojo types to affinities (INTEGER, TEXT, BLOB, REAL, NUMERIC)
4. THE SQLite_Dialect SHALL support date/time storage strategies (TEXT in ISO 8601, INTEGER as Unix timestamp, REAL as Julian day)
5. THE SQLite_Dialect SHALL support PRAGMA statements for database configuration (foreign_keys, journal_mode, synchronous)
6. THE SQLite_Dialect SHALL support ATTACH DATABASE for multi-database queries within a single connection
7. THE SQLite_Dialect SHALL support WITHOUT ROWID table optimization for tables with appropriate primary keys
8. THE SQLite_Dialect SHALL support FTS5 full-text search extension with create virtual table syntax
9. THE SQLite_Dialect SHALL support JSON1 extension functions (json_extract, json_object, json_array, json_each)
10. THE SQLite_Dialect SHALL support Common Table Expressions for recursive queries
11. THE SQLite_Dialect SHALL support window functions (available in SQLite 3.25+)
12. THE SQLite_Dialect SHALL support UPSERT with ON CONFLICT clause (available in SQLite 3.24+)
13. THE SQLite_Dialect SHALL support generated columns with GENERATED ALWAYS AS (expression) STORED/VIRTUAL (available in SQLite 3.31+)
14. THE SQLite_Dialect SHALL support STRICT tables for enforced type checking (available in SQLite 3.37+)
15. THE SQLite_Dialect SHALL detect SQLite version and disable features unavailable in older versions

### Requirement 35: Cross-Dialect Generic Type System

**User Story:** As a developer, I want to define models using generic types that map appropriately to each database dialect, so that my models work across different databases without modification.

#### Acceptance Criteria

1. THE Type_System SHALL provide generic types (String, Integer, SmallInt, BigInt, Numeric, Float, Boolean, Date, Time, DateTime, Interval, Binary, Text, LargeBinary, Unicode, UnicodeText)
2. THE Type_System SHALL map String to VARCHAR(255) for MySQL, VARCHAR for PostgreSQL, TEXT for SQLite
3. THE Type_System SHALL map Integer to INT for MySQL, INTEGER for PostgreSQL and SQLite
4. THE Type_System SHALL map SmallInt to SMALLINT for MySQL/PostgreSQL, INTEGER for SQLite
5. THE Type_System SHALL map BigInt to BIGINT for MySQL/PostgreSQL, INTEGER for SQLite
6. THE Type_System SHALL map Numeric to DECIMAL for MySQL, NUMERIC for PostgreSQL, REAL for SQLite
7. THE Type_System SHALL map Float to FLOAT for MySQL, REAL for PostgreSQL, REAL for SQLite
8. THE Type_System SHALL map Boolean to TINYINT(1) for MySQL, BOOLEAN for PostgreSQL, INTEGER for SQLite
9. THE Type_System SHALL map Date to DATE for MySQL/PostgreSQL, TEXT for SQLite
10. THE Type_System SHALL map DateTime to DATETIME for MySQL, TIMESTAMP for PostgreSQL, TEXT for SQLite
11. THE Type_System SHALL map Binary to VARBINARY for MySQL, BYTEA for PostgreSQL, BLOB for SQLite
12. THE Type_System SHALL map Text to LONGTEXT for MySQL, TEXT for PostgreSQL, TEXT for SQLite
13. THE Type_System SHALL handle UUID as native UUID for PostgreSQL, CHAR(36) for MySQL, TEXT for SQLite
14. THE Type_System SHALL emulate ENUM types using CHECK constraints for databases without native ENUM support
15. THE Type_System SHALL preserve precision and scale for NUMERIC/DECIMAL types across dialects
16. FOR ALL generic types, round-trip conversion (Mojo type → SQL type → Mojo type) SHALL preserve values

### Requirement 36: Dialect-Specific SQL Compilation

**User Story:** As a developer, I want the query engine to generate syntactically correct SQL for each database dialect, so that my queries work without manual adjustment.

#### Acceptance Criteria

1. THE Query_Engine SHALL compile LIMIT/OFFSET clauses as LIMIT/OFFSET for PostgreSQL and SQLite
2. THE Query_Engine SHALL compile LIMIT/OFFSET clauses as LIMIT/OFFSET for MySQL
3. THE Query_Engine SHALL support FETCH FIRST n ROWS ONLY as an alternative for PostgreSQL
4. THE Query_Engine SHALL quote identifiers using double quotes for PostgreSQL and SQLite
5. THE Query_Engine SHALL quote identifiers using backticks for MySQL
6. THE Query_Engine SHALL compile string concatenation using || for PostgreSQL and SQLite
7. THE Query_Engine SHALL compile string concatenation using CONCAT() for MySQL
8. THE Query_Engine SHALL generate CAST(expr AS type) syntax with dialect-specific type names
9. THE Query_Engine SHALL compile date arithmetic using INTERVAL syntax for PostgreSQL
10. THE Query_Engine SHALL compile date arithmetic using DATE_ADD/DATE_SUB for MySQL
11. THE Query_Engine SHALL compile date arithmetic using datetime functions for SQLite
12. THE Query_Engine SHALL handle case sensitivity in identifiers according to dialect rules
13. THE Query_Engine SHALL escape reserved keywords using dialect-specific quoting
14. THE Query_Engine SHALL use positional parameters ($1, $2) for PostgreSQL
15. THE Query_Engine SHALL use question mark placeholders (?) for MySQL and SQLite
16. THE Query_Engine SHALL handle schema qualification as schema.table for PostgreSQL, database.table for MySQL

### Requirement 37: Connection String and Driver Management per Dialect

**User Story:** As a developer, I want the ORM to parse dialect-specific connection strings and select appropriate drivers, so that I don't manually configure low-level database drivers.

#### Acceptance Criteria

1. THE Connection_Pool SHALL parse postgresql:// and postgres:// schemes for PostgreSQL connections
2. THE Connection_Pool SHALL parse mysql:// schemes for MySQL connections
3. THE Connection_Pool SHALL parse sqlite:// and file: schemes for SQLite connections
4. THE PostgreSQL_Dialect SHALL support psycopg3 and asyncpg driver backends
5. THE MySQL_Dialect SHALL support mysqlclient and aiomysql driver backends
6. THE SQLite_Dialect SHALL support sqlite3 (synchronous) and aiosqlite (asynchronous) driver backends
7. THE Connection_Pool SHALL validate connection parameters specific to each dialect
8. THE PostgreSQL_Dialect SHALL support SSL/TLS configuration parameters (sslmode, sslcert, sslkey, sslrootcert)
9. THE MySQL_Dialect SHALL support SSL configuration parameters (ssl-ca, ssl-cert, ssl-key)
10. THE Connection_Pool SHALL configure connection character set/encoding per dialect requirements
11. THE Connection_Pool SHALL detect server version during connection establishment
12. THE Connection_Pool SHALL enable dialect-specific connection options (application_name for PostgreSQL, init_command for MySQL)

### Requirement 38: Migration Dialect Support

**User Story:** As a developer, I want migrations to generate DDL appropriate for each database dialect, so that I can deploy to different databases without rewriting migrations.

#### Acceptance Criteria

1. THE Migration_Engine SHALL detect transactional DDL support (PostgreSQL full support, MySQL InnoDB partial, SQLite limited)
2. WHEN transactional DDL is unsupported, THE Migration_Engine SHALL warn about non-atomic migration execution
3. THE PostgreSQL_Dialect SHALL support CREATE INDEX CONCURRENTLY for non-blocking index creation
4. THE MySQL_Dialect SHALL support index creation with ALGORITHM clause (INPLACE, COPY)
5. THE Migration_Engine SHALL generate ALTER COLUMN syntax for PostgreSQL column modifications
6. THE Migration_Engine SHALL generate MODIFY COLUMN syntax for MySQL column modifications
7. THE Migration_Engine SHALL use table recreation strategy for SQLite column modifications
8. THE Migration_Engine SHALL generate foreign key constraints with dialect-specific syntax
9. THE PostgreSQL_Dialect SHALL support specialized index types (BTREE, HASH, GIN, GIST, SP-GIST, BRIN)
10. THE MySQL_Dialect SHALL support index types (BTREE, HASH, FULLTEXT, SPATIAL)
11. THE Migration_Engine SHALL support tablespace assignment where available (PostgreSQL, MySQL with InnoDB)
12. THE PostgreSQL_Dialect SHALL generate partition management commands (CREATE TABLE ... PARTITION BY, CREATE TABLE ... PARTITION OF)

### Requirement 39: Reflection and Introspection per Dialect

**User Story:** As a developer, I want to introspect existing database schemas regardless of dialect, so that I can generate models from legacy databases or validate schema state.

#### Acceptance Criteria

1. THE Schema_Parser SHALL query pg_catalog system views for PostgreSQL schema introspection
2. THE Schema_Parser SHALL query information_schema for MySQL schema introspection
3. THE Schema_Parser SHALL query sqlite_master for SQLite schema introspection
4. THE Schema_Parser SHALL extract table definitions with all columns, types, and attributes
5. THE Schema_Parser SHALL extract index definitions including unique and partial indexes
6. THE Schema_Parser SHALL extract foreign key constraints with ON DELETE and ON UPDATE actions
7. THE Schema_Parser SHALL extract unique constraints and check constraints
8. THE Schema_Parser SHALL detect sequences and auto-increment configurations per dialect
9. THE Schema_Parser SHALL extract default value expressions and normalize them across dialects
10. THE PostgreSQL_Dialect SHALL extract column comments using pg_description
11. THE MySQL_Dialect SHALL extract column comments from information_schema.COLUMNS
12. THE Schema_Parser SHALL build a normalized schema representation independent of dialect

### Requirement 40: Performance Optimization per Dialect

**User Story:** As a developer, I want to analyze and optimize query performance using dialect-specific tools, so that I can identify bottlenecks and improve application performance.

#### Acceptance Criteria

1. THE Query_Engine SHALL support EXPLAIN and EXPLAIN ANALYZE for all dialects
2. THE PostgreSQL_Dialect SHALL parse EXPLAIN output in JSON format for structured analysis
3. THE MySQL_Dialect SHALL parse EXPLAIN output in traditional and JSON formats
4. THE SQLite_Dialect SHALL parse QUERY PLAN output from EXPLAIN QUERY PLAN
5. THE MySQL_Dialect SHALL support query hints (USE INDEX, FORCE INDEX, IGNORE INDEX)
6. THE PostgreSQL_Dialect SHALL support query planner hints via pg_hint_plan extension
7. THE PostgreSQL_Dialect SHALL generate VACUUM and ANALYZE commands for maintenance
8. THE MySQL_Dialect SHALL generate OPTIMIZE TABLE and ANALYZE TABLE commands
9. THE SQLite_Dialect SHALL generate VACUUM and ANALYZE commands with SQLite-specific options
10. THE ORM SHALL track per-dialect query statistics for performance monitoring

### Requirement 41: TypeDecorator Pattern for Custom Type Conversions

**User Story:** As a developer, I want to define custom types with dialect-specific conversion logic, so that I can map complex application types to database types seamlessly.

#### Acceptance Criteria

1. THE Type_System SHALL provide a TypeDecorator base class for custom type implementations
2. THE TypeDecorator SHALL define process_bind_param for converting Mojo values to database values
3. THE TypeDecorator SHALL define process_result_value for converting database values to Mojo values
4. THE TypeDecorator SHALL define load_dialect_impl for selecting dialect-specific underlying types
5. THE TypeDecorator SHALL support dialect-specific customization of conversion logic
6. THE ORM SHALL apply TypeDecorator conversions during query parameter binding and result hydration
7. FOR ALL TypeDecorator implementations, process_result_value(process_bind_param(x)) SHALL equal x (round-trip property)

### Requirement 42: Dialect Reflection Caching

**User Story:** As a developer, I want schema reflection to be cached, so that application startup is fast when using schema introspection features.

#### Acceptance Criteria

1. THE Schema_Parser SHALL cache reflected table metadata in memory
2. THE Schema_Parser SHALL provide a method to explicitly invalidate reflection cache
3. THE Schema_Parser SHALL support persistent cache storage for reflection results
4. THE Schema_Parser SHALL validate cached reflection data against database version and schema checksum
5. WHEN cached reflection is stale, THE Schema_Parser SHALL re-reflect the schema automatically

### Requirement 43: Server-Side vs Client-Side Defaults

**User Story:** As a developer, I want to distinguish between database-generated defaults and application-generated defaults, so that I understand when roundtrips are needed to fetch generated values.

#### Acceptance Criteria

1. THE ORM_Layer SHALL distinguish server-side defaults (DEFAULT clause in DDL) from client-side defaults (Python/Mojo default values)
2. WHEN a column has a server-side default, THE ORM SHALL omit it from INSERT statements to allow database generation
3. WHEN a column has a client-side default, THE ORM SHALL include the computed value in INSERT statements
4. THE PostgreSQL_Dialect SHALL use RETURNING clause to fetch server-side defaults without additional queries
5. THE MySQL_Dialect SHALL execute a follow-up SELECT to fetch server-side defaults after INSERT
6. THE SQLite_Dialect SHALL execute a follow-up SELECT to fetch server-side defaults after INSERT

### Requirement 44: Sequence Support Abstraction

**User Story:** As a developer, I want to use database sequences in a dialect-agnostic way, so that I can generate unique identifiers consistently across databases.

#### Acceptance Criteria

1. THE PostgreSQL_Dialect SHALL support native SEQUENCE objects with CREATE SEQUENCE and nextval()
2. THE MySQL_Dialect SHALL emulate sequences using AUTO_INCREMENT on a dedicated table
3. THE SQLite_Dialect SHALL emulate sequences using INTEGER PRIMARY KEY AUTOINCREMENT or a counter table
4. THE ORM SHALL provide a sequence() helper for portable sequence definition
5. THE ORM SHALL fetch next sequence value using dialect-specific methods
6. THE Migration_Engine SHALL generate appropriate DDL for sequences per dialect

### Requirement 45: Implicit RETURNING for MySQL and SQLite

**User Story:** As a developer, I want the ORM to automatically fetch generated values after INSERT, so that I don't write dialect-specific code for retrieving auto-generated IDs.

#### Acceptance Criteria

1. WHEN PostgreSQL dialect is used, THE ORM SHALL use RETURNING clause to fetch generated values in a single query
2. WHEN MySQL dialect is used, THE ORM SHALL use LAST_INSERT_ID() to fetch AUTO_INCREMENT values after INSERT
3. WHEN SQLite dialect is used, THE ORM SHALL use last_insert_rowid() to fetch ROWID after INSERT
4. THE ORM SHALL populate entity primary keys with fetched values immediately after INSERT
5. THE ORM SHALL fetch all server-side generated columns (defaults, generated columns) using dialect-appropriate methods

### Requirement 46: Connection Pool Recycling Strategies per Dialect

**User Story:** As a developer, I want connections to be recycled appropriately based on dialect-specific timeouts and behaviors, so that I avoid stale connection errors.

#### Acceptance Criteria

1. THE Connection_Pool SHALL support configurable connection recycling based on age and idle time
2. THE PostgreSQL_Dialect SHALL respect statement_timeout and idle_in_transaction_session_timeout
3. THE MySQL_Dialect SHALL respect wait_timeout and interactive_timeout server variables
4. THE SQLite_Dialect SHALL close connections when database file lock is held too long
5. THE Connection_Pool SHALL proactively test connections before reuse using dialect-specific health checks (SELECT 1, SELECT 1 FROM DUAL, SELECT 1)
6. THE Connection_Pool SHALL remove connections that fail health checks and create new ones

### Requirement 47: Dialect-Specific Compilation Visitors

**User Story:** As a developer extending the ORM, I want to hook into the SQL compilation process per dialect, so that I can customize generated SQL for specific use cases.

#### Acceptance Criteria

1. THE Query_Engine SHALL use visitor pattern for SQL AST traversal during compilation
2. THE Dialect SHALL provide compilation visitor methods for each SQL construct (SELECT, INSERT, UPDATE, DELETE, JOIN, WHERE, etc.)
3. THE Dialect SHALL allow custom visitors to override default compilation behavior
4. THE ORM SHALL invoke dialect-specific visitors during SQL generation
5. THE ORM SHALL provide extension points for third-party dialects to register custom compilation logic

### Requirement 48: Operator Injection Prevention

**User Story:** As a developer, I want protection against operator injection attacks, so that attackers cannot bypass authentication by injecting query operators through user input.

**Reference:** Prisma + PostgreSQL operator injection vulnerability, authentication bypass via `{ "not": "" }` input

#### Acceptance Criteria

1. THE Query_Engine SHALL reject object-typed values in user-provided query parameters
2. THE Query_Engine SHALL validate that all WHERE clause values are primitive types (string, number, boolean, null)
3. WHEN user input contains nested objects, THE Query_Engine SHALL raise a security error before query execution
4. THE Query_Engine SHALL provide a safe type coercion API that casts user input to expected primitive types
5. THE Query_Engine SHALL disable string-based operator aliases (e.g., "not", "gt", "lt") by default for user-facing parameters
6. THE Query_Engine SHALL provide an explicit allowlist mechanism for trusted operator expressions in developer code
7. THE Session SHALL log operator injection attempts with request context for security monitoring
8. THE ORM SHALL validate JSON-deserialized filter objects against expected schema before applying to queries
9. FOR ALL user-provided parameters, the type SHALL be validated as primitive before SQL generation
10. THE Query_Engine SHALL document operator injection risks and mitigation patterns in security guidelines

### Requirement 49: Second-Order SQL Injection Protection

**User Story:** As a developer, I want protection against second-order SQL injection, so that stored payloads cannot exploit vulnerable query patterns in different code paths.

**Reference:** CVE-2026-0603 in Hibernate UPDATE/DELETE operations, delayed execution attacks

#### Acceptance Criteria

1. THE Query_Engine SHALL use parameterized queries exclusively for all stored values retrieved from database
2. WHEN constructing dynamic table or column names from stored data, THE Query_Engine SHALL validate against a strict allowlist
3. THE Query_Engine SHALL provide an identifier validation API that rejects SQL metacharacters in table/column names
4. THE ORM SHALL never concatenate stored string values directly into SQL statements
5. THE Session SHALL track data provenance (user input vs database-loaded vs developer constant) at runtime
6. WHEN high-risk operations (raw SQL execution, dynamic identifier usage) use database-loaded values, THE Session SHALL require explicit developer opt-in
7. THE Query_Engine SHALL provide a safe_identifier() method that validates and quotes identifiers using dialect rules
8. THE Migration_Engine SHALL scan stored procedures and triggers for second-order injection patterns during schema analysis
9. FOR ALL stored string values used in query construction, parameterization or identifier validation SHALL be enforced
10. THE ORM SHALL log warnings when database-loaded values are used in query building without explicit safety annotation

### Requirement 50: Mass Assignment Protection with Field Whitelisting

**User Story:** As a developer, I want automatic protection against mass assignment vulnerabilities, so that attackers cannot escalate privileges by injecting unauthorized fields in JSON payloads.

**Reference:** GitHub 2012 mass assignment, AdonisJS Lucid CVE (GHSA-g5gc-h5hp-555f), `isAdmin: true` injection

#### Acceptance Criteria

1. THE ORM_Layer SHALL require explicit field whitelisting for bulk assignment operations
2. THE ORM_Layer SHALL reject updates to fields not in the explicit allowlist by default
3. WHEN defining models, THE ORM_Layer SHALL provide @fillable() and @guarded() decorators for field access control
4. THE Session SHALL never bind HTTP request bodies directly to model instances without explicit field selection
5. THE ORM_Layer SHALL provide an update_only() method that accepts an explicit list of field names
6. WHEN mass assignment includes protected fields (is_admin, role, permissions), THE Session SHALL raise a security error
7. THE ORM_Layer SHALL maintain a default denylist of sensitive fields (id, created_at, updated_at, deleted_at, version, tenant_id)
8. THE Session SHALL log mass assignment attempts on protected fields with stack trace for security auditing
9. THE ORM_Layer SHALL provide strict_mode configuration that disables all mass assignment by default
10. FOR ALL model updates from external sources, explicit field whitelisting SHALL be enforced before database writes

### Requirement 51: Connection Pool Exhaustion Attack Mitigation

**User Story:** As a developer, I want protection against connection pool exhaustion attacks, so that malicious actors or bugs cannot cause denial of service by leaking database connections.

**Reference:** Hibernate Reactive CVE-2025-14969 (premature HTTP disconnect leak), serverless Lambda pool amplification

#### Acceptance Criteria

1. THE Connection_Pool SHALL track HTTP request lifecycle and forcibly reclaim connections when requests abort prematurely
2. THE Connection_Pool SHALL enforce a maximum checkout duration (default 30 seconds) and forcibly terminate connections exceeding this threshold
3. WHEN checkout duration exceeds 80% of max threshold, THE Connection_Pool SHALL log a warning with stack trace capturing checkout location
4. THE Connection_Pool SHALL implement per-tenant connection limits in multi-tenant mode to prevent cross-tenant denial of service
5. THE Connection_Pool SHALL provide dynamic pool sizing using the formula: `min(Tn * (Cm - 1) + 1, max_pool_size)` where Tn = thread count, Cm = concurrent multiplier
6. THE Connection_Pool SHALL implement connection eviction policy: remove idle connections after 10 minutes, never evict below min_pool_size
7. THE Connection_Pool SHALL execute health checks (`SELECT 1`) on idle connections before reuse to detect stale connections
8. WHEN wait queue depth exceeds 2x active connections, THE Connection_Pool SHALL emit high-severity alert for pool exhaustion
9. THE Connection_Pool SHALL provide graceful degradation: queue connection requests up to configured timeout, then reject with informative error
10. THE Connection_Pool SHALL track connection state transitions (created→active→idle→leaked→errored→closed) with timestamps for forensic analysis
11. FOR ALL connection checkouts exceeding max_checkout_duration, forceful reclamation SHALL be executed automatically

### Requirement 52: Prepared Statement Cache Memory Management

**User Story:** As a developer, I want prepared statement caching that avoids memory exhaustion, so that my application remains stable under diverse query workloads.

**Reference:** PostgreSQL generic plan memory explosion, MySQL PreparedStatement leaks, SQL Server plan cache bloat

#### Acceptance Criteria

1. THE Statement_Cache SHALL enforce a configurable maximum cache size (default 10,000 statements)
2. THE Statement_Cache SHALL implement LRU eviction when cache reaches capacity
3. THE Statement_Cache SHALL include query isolation level in cache key to prevent plan reuse across incompatible isolation levels
4. WHEN a connection experiences an error, THE Statement_Cache SHALL invalidate all prepared statements associated with that connection
5. THE Statement_Cache SHALL provide a disable_cache flag for one-off adhoc queries to prevent cache pollution
6. THE PostgreSQL_Dialect SHALL detect generic plan usage and invalidate cached plans that include excessive partitions
7. THE Statement_Cache SHALL track memory usage per cached statement and enforce a per-statement memory limit
8. THE Statement_Cache SHALL provide cache warming API for precompiling frequently-used queries at startup
9. WHEN cache eviction rate exceeds 20%, THE Statement_Cache SHALL log a warning suggesting cache size increase
10. THE Statement_Cache SHALL expose metrics: cache_size, hit_rate, eviction_count, memory_usage_bytes
11. FOR ALL cache evictions, statements SHALL be properly deallocated to prevent memory leaks

### Requirement 53: Automatic N+1 Query Detection and Prevention

**User Story:** As a developer, I want automatic detection of N+1 query patterns, so that performance regressions are caught before reaching production.

**Reference:** N+1 queries are a primary cause of ORM performance problems in production systems

#### Acceptance Criteria

1. THE Session SHALL track queries per request context and detect repeated similar queries with different parameters
2. WHEN more than 10 queries with identical SQL text but different parameters are executed within a single request, THE Session SHALL log an N+1 warning
3. THE Session SHALL provide runtime N+1 detection by analyzing query patterns: "query A followed by N instances of query B with parameters from A's results"
4. THE ORM_Layer SHALL provide static analysis API that detects lazy relationship access within loops at compile-time where possible
5. THE Session SHALL enforce query count budget in development/staging environments (default 50 queries per request)
6. WHEN query budget is exceeded, THE Session SHALL raise an error with full query log and stack traces
7. THE ORM_Layer SHALL provide automatic join hints: when accessing a relationship multiple times, auto-upgrade to joinedload() after second access
8. THE Session SHALL implement query result prefetching: after detecting N+1 pattern, batch-load remaining related entities automatically
9. THE Session SHALL log N+1 detections with severity levels: INFO (< 10 queries), WARN (10-50 queries), ERROR (> 50 queries)
10. THE Session SHALL provide developer-facing API to inspect detected N+1 patterns with query text, execution times, and relationship paths
11. FOR ALL N+1 patterns detected in staging, automatic batch loading optimization SHALL be available as opt-in fix

### Requirement 54: Query Timeout Enforcement and Slow Query Termination

**User Story:** As a developer, I want automatic termination of slow queries, so that runaway queries don't exhaust resources and cause cascading failures.

**Reference:** Statement timeout must be less than function timeout to prevent dangling transactions in serverless environments

#### Acceptance Criteria

1. THE Session SHALL enforce configurable statement timeout (default 10 seconds) for all query executions
2. THE Session SHALL enforce statement timeout < function/request timeout to prevent orphaned transactions
3. WHEN a query exceeds statement timeout, THE Session SHALL send query cancellation to database and raise TimeoutError
4. THE Session SHALL provide separate timeout thresholds: slow_query_log_threshold (500ms), slow_query_kill_threshold (5s)
5. THE Session SHALL log slow queries exceeding log threshold with query text, parameters (redacted), execution time, and stack trace
6. THE Session SHALL automatically cancel queries exceeding kill threshold using dialect-specific cancellation (pg_cancel_backend for PostgreSQL)
7. THE Session SHALL configure lock timeout to prevent indefinite lock waits (default 5 seconds, dialect-permitting)
8. THE Session SHALL propagate HTTP request cancellation to database: when request is aborted, cancel in-flight queries immediately
9. THE PostgreSQL_Dialect SHALL use statement_timeout and lock_timeout settings
10. THE MySQL_Dialect SHALL use max_execution_time query hint for timeout enforcement
11. THE SQLite_Dialect SHALL use interrupt mechanism for query cancellation
12. THE Session SHALL track slow query distribution: p50, p95, p99 execution times per query type
13. FOR ALL queries exceeding slow_query_kill_threshold, automatic cancellation SHALL be executed without manual intervention

### Requirement 55: Binary Protocol Optimization

**User Story:** As a developer, I want binary wire protocol usage, so that my application achieves maximum throughput for data transfer between application and database.

**Reference:** Binary protocol is 15x faster than text protocol for numeric parsing; PostgreSQL Extended Query Protocol

#### Acceptance Criteria

1. THE PostgreSQL_Dialect SHALL use Extended Query Protocol (Parse, Bind, Execute) by default instead of Simple Query Protocol
2. THE Hydration_Engine SHALL parse binary format result rows using native endianness conversion without string parsing
3. THE Hydration_Engine SHALL use SIMD instructions for numeric deserialization when data is properly aligned
4. THE Query_Engine SHALL send parameters in binary format for INTEGER, BIGINT, REAL, DOUBLE, BOOLEAN, DATE, TIMESTAMP types
5. THE MySQL_Dialect SHALL use binary protocol (COM_STMT_PREPARE, COM_STMT_EXECUTE) for prepared statements
6. THE SQLite_Dialect SHALL use native C API without text conversion for numeric types
7. THE Hydration_Engine SHALL achieve 15x performance improvement for numeric-heavy queries compared to text protocol
8. THE Connection_Pool SHALL negotiate binary protocol support during connection establishment
9. THE Hydration_Engine SHALL fall back to text protocol only when binary format is unavailable or data type is unsupported
10. FOR ALL supported numeric types, binary protocol SHALL be used by default without developer configuration

### Requirement 56: Batch Operation Performance Optimization

**User Story:** As a developer, I want high-performance batch operations, so that bulk data loading and updates achieve maximum throughput.

**Reference:** Multi-row INSERT vs N roundtrips, RETURNING clause to avoid follow-up SELECT, cursor pagination vs OFFSET

#### Acceptance Criteria

1. THE Session SHALL detect multiple pending INSERT operations for the same table and batch them into a single multi-row INSERT statement
2. THE PostgreSQL_Dialect SHALL use RETURNING clause to fetch generated primary keys and default values in a single roundtrip
3. THE Session SHALL enforce configurable batch size limits (default 1000 rows per INSERT) to avoid exceeding protocol limits
4. THE PostgreSQL_Dialect SHALL use COPY protocol for batch inserts exceeding 10,000 rows for maximum throughput
5. THE Query_Engine SHALL provide cursor-based pagination using `WHERE id > last_id ORDER BY id LIMIT n` instead of OFFSET for large offsets
6. THE Query_Engine SHALL select only requested columns instead of using `SELECT *` to minimize data transfer
7. THE MySQL_Dialect SHALL use INSERT ... VALUES ..., ..., ... syntax for batched inserts
8. THE Query_Engine SHALL provide index hints for queries with suboptimal query plans (USE INDEX for MySQL, hints for PostgreSQL via pg_hint_plan)
9. THE Connection_Pool SHALL set connection charset once at establishment, not per-query, to avoid repeated negotiation
10. THE Session SHALL preserve identity map entries after batch inserts with correct primary key values from RETURNING clause
11. FOR ALL batch operations exceeding 1000 rows, throughput SHALL be at least 10x higher than individual INSERT operations

### Requirement 57: Connection Pool Sweet Spot Auto-Tuning

**User Story:** As a developer, I want automatic connection pool sizing, so that my application achieves optimal throughput without manual tuning.

**Reference:** HikariCP formula `Tn * (Cm - 1) + 1`, sweet spot is `(CPU cores × 2) + disk_count`, sub-500ns checkout latency

#### Acceptance Criteria

1. THE Connection_Pool SHALL implement auto-tuning using formula: `pool_size = min((cpu_cores * 2) + disk_count, max_pool_size)`
2. THE Connection_Pool SHALL detect CPU core count at runtime using system introspection
3. THE Connection_Pool SHALL provide disk_count configuration for storage backend parallelism (default 1 for network databases)
4. THE Connection_Pool SHALL achieve sub-500 nanosecond connection checkout latency for idle connections (HikariCP benchmark target)
5. THE Connection_Pool SHALL pre-warm connections at startup: create min_pool_size connections before accepting requests
6. THE Connection_Pool SHALL validate pre-warmed connections to avoid 10-300ms establishment cost on first request
7. THE Connection_Pool SHALL execute 1-3ms health checks on idle connections before reuse vs 50-200ms for new connection creation
8. THE Connection_Pool SHALL monitor average wait queue depth and increase pool size dynamically when wait time exceeds 10ms
9. THE Connection_Pool SHALL monitor connection utilization and decrease pool size when idle connection ratio exceeds 50% for 5 minutes
10. THE Connection_Pool SHALL expose tuning metrics: checkout_latency_p99, wait_queue_depth_avg, connection_utilization_pct, pool_size_current
11. FOR ALL connection checkouts from warm pool, latency SHALL be sub-microsecond excluding network roundtrip

### Requirement 58: Circuit Breaker for Database Failures

**User Story:** As a developer, I want automatic circuit breaking for database failures, so that my application fails fast and recovers gracefully instead of cascading failures.

**Reference:** Stop queries after N consecutive failures, exponential backoff for transient errors

#### Acceptance Criteria

1. THE Connection_Pool SHALL implement circuit breaker pattern with states: CLOSED (normal), OPEN (failing), HALF_OPEN (recovery)
2. WHEN N consecutive connection attempts fail (default 5), THE Connection_Pool SHALL transition to OPEN state
3. WHEN in OPEN state, THE Connection_Pool SHALL reject connection requests immediately with CircuitBreakerOpenError
4. THE Connection_Pool SHALL transition from OPEN to HALF_OPEN after a configurable recovery timeout (default 30 seconds)
5. WHEN in HALF_OPEN state, THE Connection_Pool SHALL allow one probe connection attempt
6. IF probe connection succeeds, THEN THE Connection_Pool SHALL transition to CLOSED state and resume normal operation
7. IF probe connection fails, THEN THE Connection_Pool SHALL return to OPEN state and reset recovery timeout with exponential backoff
8. THE Session SHALL implement automatic retry with exponential backoff for transient errors (connection timeout, connection refused, network errors)
9. THE Session SHALL provide configurable retry policy: max_retries (default 3), initial_backoff (default 100ms), max_backoff (default 10s), backoff_multiplier (default 2)
10. THE Session SHALL NOT retry non-transient errors (syntax errors, constraint violations, authentication failures)
11. THE Connection_Pool SHALL expose circuit breaker metrics: state, failure_count, last_failure_time, recovery_attempt_count
12. FOR ALL database failures, circuit breaker SHALL prevent resource exhaustion by failing fast after failure threshold

### Requirement 59: Query Execution Telemetry and Diagnostics

**User Story:** As a developer, I want comprehensive query execution telemetry, so that I can diagnose performance issues and monitor database health in production.

**Reference:** Query latency percentiles, statement execution history, connection state tracking

#### Acceptance Criteria

1. THE Session SHALL track query execution metrics: count, total_duration, min, max, mean, p50, p95, p99, p999 latency
2. THE Session SHALL tag metrics by query type (SELECT, INSERT, UPDATE, DELETE), table name, and operation context
3. THE Session SHALL maintain a ring buffer of the last 100 executed queries with timestamps, duration, parameters (redacted), and result row count
4. THE Session SHALL provide query execution history API for runtime inspection and debugging
5. THE Connection_Pool SHALL track connection lifecycle metrics: total_created, total_reused, total_closed, total_errors, total_leaked
6. THE Connection_Pool SHALL track connection state distribution: created_count, active_count, idle_count, leaked_count, errored_count
7. THE Session SHALL emit OpenTelemetry spans for all database operations with attributes: query_type, table_name, row_count, duration_ms
8. THE Session SHALL integrate with Prometheus for metrics export with labels: operation, table, status (success/error)
9. THE Session SHALL provide diagnostic API to dump current connection pool state, active queries, and identity map contents
10. THE ORM SHALL log anomalous patterns: sudden query latency spikes (> 2σ from baseline), high error rates (> 5%), connection pool exhaustion
11. FOR ALL query executions, telemetry data SHALL be collected with minimal overhead (< 1% performance impact)

### Requirement 60: Automatic Query Plan Analysis

**User Story:** As a developer, I want automatic analysis of slow query execution plans, so that I can identify missing indexes and suboptimal query patterns without manual investigation.

**Reference:** Built-in EXPLAIN, query plan caching for problematic queries, automatic indexing recommendations

#### Acceptance Criteria

1. THE Session SHALL automatically execute EXPLAIN ANALYZE for queries exceeding slow_query_threshold (default 500ms)
2. THE Query_Engine SHALL parse EXPLAIN output into structured format: estimated_cost, actual_cost, rows_estimated, rows_actual, execution_time_ms
3. THE Session SHALL cache query plans for problematic queries (execution time > 1s) in persistent storage for historical analysis
4. THE Query_Engine SHALL detect sequential scans on tables with > 1000 rows and log index recommendations
5. THE Query_Engine SHALL detect high-cost join operations and suggest missing foreign key indexes
6. THE Query_Engine SHALL detect queries with actual_rows >> estimated_rows and suggest ANALYZE or updated statistics
7. THE PostgreSQL_Dialect SHALL parse EXPLAIN JSON output to extract: node_type, relation_name, index_name, filter_conditions, join_type, sort_methods
8. THE MySQL_Dialect SHALL parse EXPLAIN JSON output to extract: select_type, table, type, possible_keys, key, rows, filtered, Extra
9. THE SQLite_Dialect SHALL parse QUERY PLAN output to extract: scan_type (SCAN TABLE, SEARCH TABLE USING INDEX), index_name
10. THE Session SHALL provide developer API to retrieve recommended indexes with DDL statements ready for execution
11. THE Migration_Engine SHALL integrate with query plan analysis to suggest indexes during migration generation
12. THE Session SHALL store query plan history with timestamps to track query performance degradation over time
13. FOR ALL slow queries, automatic EXPLAIN analysis SHALL provide actionable optimization recommendations

## Non-Functional Requirements

### Performance

1. THE ORM SHALL achieve sub-millisecond query generation latency (p99 < 1ms)
2. THE ORM SHALL achieve sub-100μs identity map lookup latency
3. THE ORM SHALL support 10K concurrent database connections across connection pools
4. THE ORM SHALL achieve 100K+ queries per second per core for simple SELECT operations
5. THE Hydration_Engine SHALL parse result rows at 1M+ rows per second for numeric-heavy queries

### Scalability

1. THE ORM SHALL scale linearly with core count in multi-threaded environments
2. THE Connection_Pool SHALL handle C10K concurrent connection requests without blocking
3. THE Statement_Cache SHALL handle 10K+ unique queries with LRU eviction
4. THE ORM SHALL support databases with 1000+ tables and 10K+ columns

### Reliability

1. THE Connection_Pool SHALL recover gracefully from transient network failures
2. THE Session SHALL provide automatic retry with exponential backoff for retryable errors
3. THE ORM SHALL validate all user-provided SQL parameters to prevent SQL injection
4. THE ORM SHALL handle all database error codes and map them to typed exceptions

### Security

1. THE ORM SHALL use parameterized queries exclusively (no string interpolation)
2. THE ORM SHALL redact sensitive parameters in logs and error messages
3. THE ORM SHALL validate column and table names to prevent identifier injection
4. THE ORM SHALL support SSL/TLS for encrypted database connections

### Compatibility

1. THE ORM SHALL support PostgreSQL 12+, MySQL 8+, SQLite 3.35+
2. THE ORM SHALL compile with Mojo 0.26+
3. THE ORM SHALL integrate with Sweet framework's libuv event loop
4. THE ORM SHALL support x86_64 and ARM64 architectures

### Maintainability

1. THE ORM SHALL provide comprehensive API documentation with examples
2. THE ORM SHALL include property-based tests for core correctness properties
3. THE ORM SHALL maintain 80%+ code coverage with unit and integration tests
4. THE ORM SHALL follow semantic versioning for releases
