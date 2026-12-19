# Design Document: Mojo ORM

[Architectural review](requirements.md#architectural-review)

[S1](../sweet-api-framework/mojo-stability.md) holds implementation. In the sketches,
`Variant` means an abstract closed SQL value with one payload and provenance. No
library representation is approved. Derive query plans from declared schema fields.
Database catalog inspection is independent of Mojo runtime reflection.

**Transport scope.** Apply [N1](../sweet-api-framework/native-migration.md) to all
dialects. Implement PostgreSQL wire I/O first. Keep SQL generation and offline dialect
tests independent from live execution. MySQL and embedded SQLite execution, introspection
and integration tests are deferred until compatible Mojo implementations pass their
gates. Gate authentication and TLS separately. Reject unavailable capabilities before
opening a session, including through connection strings.

**Draft examples.** A7 uses Mojo 1.3 vocabulary per [STY-06](../sweet-style/requirements.md).
Sketches describe algorithms only. No syntax, pointer operation or library API
is cleared for implementation by these examples.

## Overview

### Purpose and Scope

The Mojo ORM is a high-performance Object-Relational Mapper designed for production workloads at C10K-C1M scale. It provides two distinct layers: a low-level **Core Layer** for explicit SQL control and a high-level **ORM Layer** for declarative model-based programming. The system leverages Mojo's unique capabilities—compile-time metaprogramming, zero-cost abstractions, SIMD acceleration, and systems-level control—to achieve performance characteristics typically associated with hand-written database drivers while maintaining developer ergonomics comparable to Python SQLAlchemy or TypeScript Prisma.

The design follows a SQLAlchemy-inspired architecture with clear separation between schema definition, query building, connection management, and entity lifecycle tracking. Security is embedded at the architecture level with operator injection prevention, second-order SQL injection protection, and mass assignment guards.

### Key Design Principles

1. **Compile-Time Safety**: Type errors, missing columns, and invalid operations are caught at compile-time using AST macros and parametric types
2. **Zero-Copy Architecture**: String and binary data remain in wire protocol buffers only for scoped cursor views, eliminating intermediate allocations
3. **Explicit Over Implicit**: All state transitions, query executions, and side effects are explicit and inspectable
4. **Defense in Depth**: Multiple layers of security validation (type checking, parameter validation, identifier whitelisting, provenance tracking)
5. **Performance by Default**: Binary protocols, SIMD parsing, arena allocation, and connection pooling optimized for sub-millisecond latency
6. **Graceful Degradation**: Circuit breakers, automatic retries, health checks, and query budgets prevent cascading failures

### Target Performance Characteristics

**Amended (03-orm-deep-dive Axis 8 / DR-15 + DR-23):** restated with falsifiable shapes; authoritative definitions live in the requirements NFP section (which now carries row shapes, the loopback/remote split, and the A8b-8 measurement-method rule).

- Query generation: **p99 < 50μs** [est.] (restated from p99 < 1ms)
- Identity map lookup: **< 1μs** [est.] (restated from < 100μs)
- Connection checkout: **< 500ns** on the uncontended try-pop path only, validation off the fast path (A8)
- Row hydration: **≥1M rows/second** for the defined row shape (8 numeric + 1 short text column, binary protocol, localhost)
- Throughput: **≥100K queries/second/core aggregate — ASPIRATIONAL, pipelining enabled, loopback only** (single-connection ≈10–20K qps [est.]; remote is network-bound)
- Concurrency: **C10K** concurrent connection *requests* (not pool size)


## Architecture

### System Architecture Diagram

```mermaid
graph TB
    subgraph "Application Layer"
        APP[Application Code]
        SWEET[Sweet Framework<br/>HTTP/WebSocket/SSE]
    end
    
    subgraph "ORM Layer"
        SESSION[Session<br/>Unit of Work]
        IMAP[Identity Map<br/>Arena Allocated]
        DIRTY[Dirty Tracking<br/>Field-Level]
        REL[Relationship Loader<br/>Lazy/Eager/Explicit]
        MODEL[Model Registry<br/>Metadata]
    end
    
    subgraph "Core Layer"
        QENGINE[Query Engine<br/>Compile-Time AST]
        HYDRA[Hydration Engine<br/>SIMD Binary Parser]
        POOL[Connection Pool<br/>MPMC Queue]
        CACHE[Statement Cache<br/>LRU]
        DIALECT[Dialect System<br/>PostgreSQL/MySQL/SQLite]
    end
    
    subgraph "Infrastructure"
        ARENA[Arena Allocator<br/>Bounded cleanup]
        METRICS[Telemetry<br/>OpenTelemetry/Prometheus]
        CIRCUIT[Circuit Breaker<br/>Failure Detection]
        LOGGER[Query Logger<br/>Parameter Redaction]
    end
    
    subgraph "Database Layer"
        PG[(PostgreSQL)]
        MY[(MySQL)]
        SQ[(SQLite)]
    end
    
    APP --> SESSION
    SWEET --> SESSION
    SESSION --> IMAP
    SESSION --> DIRTY
    SESSION --> REL
    SESSION --> QENGINE
    SESSION --> MODEL
    
    QENGINE --> DIALECT
    QENGINE --> CACHE
    QENGINE --> POOL
    QENGINE --> ARENA
    
    POOL --> CIRCUIT
    POOL --> METRICS
    
    HYDRA --> ARENA
    HYDRA --> METRICS
    
    SESSION --> LOGGER
    QENGINE --> LOGGER
    
    DIALECT --> PG
    DIALECT --> MY
    DIALECT --> SQ
    
    POOL --> PG
    POOL --> MY
    POOL --> SQ
    
    HYDRA --> PG
    HYDRA --> MY
    HYDRA --> SQ
```


### Query Execution Flow

```mermaid
sequenceDiagram
    participant App as Application
    participant Sess as Session
    participant QE as Query Engine
    participant Cache as Statement Cache
    participant Pool as Connection Pool
    participant DB as Database
    participant Hydra as Hydration Engine
    participant IMap as Identity Map
    
    App->>Sess: session.query(User).filter(age > 18)
    Sess->>QE: Build query AST
    QE->>QE: Compile-time type checking
    QE->>Dialect: Generate SQL (dialect-specific)
    QE->>Cache: Lookup prepared statement
    alt Cache Hit
        Cache-->>QE: Return statement
    else Cache Miss
        QE->>DB: Prepare statement
        DB-->>Cache: Store in LRU cache
    end
    
    Sess->>Pool: Checkout connection
    Pool->>Pool: Check health, validate
    Pool-->>Sess: Return connection
    
    Sess->>DB: Execute(statement, params)
    DB-->>Sess: Binary wire protocol response
    
    Sess->>Hydra: Parse result rows
    Hydra->>Hydra: SIMD-accelerated parsing
    Hydra->>Arena: Allocate entities
    Hydra->>IMap: Check for existing entities
    alt Entity Exists
        IMap-->>Hydra: Return cached entity
    else New Entity
        Hydra->>IMap: Store new entity
    end
    
    Hydra-->>Sess: List of entities
    Sess-->>App: Query results
    
    App->>Sess: session.commit()
    Sess->>Pool: Return connection

```

### Entity Lifecycle State Machine

```mermaid
stateDiagram-v2
    [*] --> Transient: new()
    Transient --> Persistent: session.add()
    Transient --> Deleted: [not tracked]
    
    Persistent --> Dirty: field modified
    Persistent --> Deleted: session.delete()
    Persistent --> Detached: session.expunge()
    
    Dirty --> Persistent: session.flush()
    Dirty --> Deleted: session.delete()
    Dirty --> Detached: session.expunge()
    
    Deleted --> [*]: session.flush()
    Detached --> Persistent: session.merge()
    Detached --> [*]: GC
    
    note right of Transient
        New instance, not tracked by session
    end note
    
    note right of Persistent
        Tracked, matches database state
    end note
    
    note right of Dirty
        Tracked, modified fields
    end note
    
    note right of Deleted
        Marked for deletion, pending flush
    end note
    
    note right of Detached
        Was tracked, session closed
    end note
```

### Layer Responsibilities

**ORM Layer** (High-Level):
- Declarative model definitions with relationships
- Session management and Unit of Work pattern
- Identity Map for entity uniqueness within session
- Automatic dirty tracking and change detection
- Relationship loading strategies (lazy, eager, explicit)
- Entity lifecycle state management
- Mass assignment protection with field whitelisting

**Core Layer** (Low-Level):
- Schema definition primitives (Table, Column, Index, ForeignKey)
- SQL expression AST with compile-time type checking
- Connection pool with auto-tuning and health monitoring
- Statement caching with LRU eviction
- Raw SQL execution with parameter binding
- Dialect-specific SQL compilation and type mapping

**Infrastructure Layer**:
- Arena allocators for query lifecycle memory (now the sweet-memory Arena — see Arena Allocator amendment)
- Telemetry collection (OpenTelemetry/Prometheus) — **Amended (R5 §3.2 / DR-09):** metric counters/gauges migrate to the sweet-observability per-core metric cells (M1–M7, merged at scrape); mojo-orm stops owning its own exposition (`.kiro/specs/sweet-observability/`)
- Circuit breaker for database failure handling
- Query logging with parameter sanitization
- Connection leak detection and prevention



## Components and Interfaces

### Query Engine

The Query Engine generates type-safe SQL at compile-time using Mojo's metaprogramming capabilities.

#### Compile-Time AST Generation

```mojo
struct QueryBuilder[T: Model]:
    comptime _table_name = T.__table_name__
    comptime _columns = T.__columns__
    
    var where_clauses: DynamicVector[WhereClause]
    var select_cols: StaticTuple[_columns.size, ColumnRef]
    
    def filter[C: Column](self, column: C, op: Operator, value: C.ValueType) -> Self:
        # Compile-time validation: column exists in model
        constrained[C in self._columns, "Column not in model"]()
        
        # Compile-time validation: operator is valid for column type
        constrained[op.valid_for(C.SqlType), "Invalid operator for type"]()
        
        self.where_clauses.append(WhereClause(column, op, value))
        return self
    
    def compile(self) -> StaticString:
        # Generate SQL at compile-time
        var sql = "SELECT "
        for col in self.select_cols:
            sql += col.name + ", "
        sql += "FROM " + self._table_name + " WHERE "
        for clause in self.where_clauses:
            sql += clause.to_sql() + " AND "
        return sql
```

#### Parametric Type Preservation

The Query Engine uses parametric types to preserve column names and SQL types through the query pipeline:

```mojo
struct Column[name: StringLiteral, T: SqlType]:
    comptime Name = name
    comptime ValueType = T.MojoType
    comptime SqlTypeName = T.SqlName
```

This enables IDE auto-complete and compile-time error detection:

```mojo
# Compile-time error: 'ageee' is not a column
query.filter(User.ageee > 18)  # Error: Column 'ageee' not found in User

# Compile-time error: cannot compare Int column with String
query.filter(User.age == "eighteen")  # Error: Type mismatch
```



#### Operator Injection Prevention

The Query Engine implements defense-in-depth against operator injection attacks (CVE reference: Prisma PostgreSQL authentication bypass):

```mojo
def validate_parameter_type(value: Variant) raises:
    """Reject object-typed values that could inject operators."""
    if value.is_dict() or value.is_object():
        raise SecurityError(
            "Object-typed parameters rejected for operator injection prevention. "
            "User input must be primitive types only."
        )
    
    # Additional validation for provenance tracking
    if value.provenance == Provenance.UserInput:
        if not value.type in [Int, Float, String, Bool, None]:
            raise SecurityError("Non-primitive user input rejected")
```

### Hydration Engine

The Hydration Engine parses binary wire protocol responses with zero-copy string views and SIMD acceleration.

> **Amended (03-orm-deep-dive A1 / DR-15):** Use immutable `StringSpan`. The zero-copy branch below is **scoped-cursor-only**: the copy-on-retain path is the identity-map default — variable-size values (TEXT/VARCHAR/JSONB/BYTEA) are copied into the Session arena when an entity is retained (Req 2.10); the wire buffer is owned by the connection and recycled only at cursor close. Fields >1 MiB are copied out-of-band.

#### Zero-Copy Binary Parsing

```mojo
struct HydrationEngine:
    var wire_buffer: Span[UInt8]
    var buffer_len: Int
    var arena: Arena
    
    def parse_row[T: Model](self) -> T:
        var entity = self.arena.alloc[T]()
        var offset = 0
        
        for field in T.__fields__:
            var field_type = self.read_type_oid(offset)
            var field_len = self.read_int32(offset + 4)
            
            if field_len == -1:  # NULL value
                entity[field.name] = None
            else:
                comptime if field.type == String:
                    # Zero-copy string view over wire buffer
                    entity[field.name] = StringSpan(
                        self.wire_buffer[offset + 8:offset + 8 + field_len],
                        field_len
                    )
                elif field.type == Int64:
                    # Direct binary read, no allocation
                    entity[field.name] = self.read_int64_be(offset + 8)
                elif field.type == Float64:
                    entity[field.name] = self.read_float64_be(offset + 8)
            
            offset += 8 + field_len
        
        return entity
```



#### SIMD-Accelerated Parsing

For numeric-heavy workloads, the Hydration Engine uses SIMD instructions:

```mojo
def parse_int64_batch[simd_width: Int = 4](
    self, 
    buffer: Span[UInt8],
    count: Int
) -> SIMD[DType.int64, simd_width]:
    """Parse 4 int64 values in parallel using AVX2/AVX-512."""
    
    # Load 32 bytes (4x int64) in big-endian
    var raw = buffer.load[width=simd_width * 8]()
    
    # Byte swap for endianness (single shuffle instruction)
    var swapped = raw.shuffle[7,6,5,4,3,2,1,0, 15,14,13,12,11,10,9,8, ...]()
    
    return swapped.cast[DType.int64]()
```

#### Numeric decoding measurement

Use the same immutable network-order Int64 buffers for the scalar baseline
and each supported SIMD variant. Check identical decoded values before timing.
Cover short tails, aligned and unaligned starts, cache-resident batches and
streaming input larger than the last-level cache. Keep compiler settings,
core placement and input order matched. Report values per second, uncertainty
and paired ratios per case under DR-23. Exclude I/O and row hydration from
this stage. For the 15× design target use contiguous batches of 4,096 network-order
Int64 values with warmed input and output, resident in private cache. Record
cache size and code generation for the scalar control. This target has no
measured baseline yet.

### Connection Pool

The Connection Pool implements MPMC (Multi-Producer Multi-Consumer) lock-free queuing with auto-tuning.

#### Pool Architecture

```mojo
struct ConnectionPool:
    var idle_connections: MPMCQueue[Connection]
    var active_connections: AtomicInt
    var max_pool_size: Int
    var min_pool_size: Int
    var checkout_timeout: Duration
    var health_check_interval: Duration
    
    # Metrics
    var total_created: AtomicInt
    var total_reused: AtomicInt
    var total_leaked: AtomicInt
    var checkout_latency_histogram: Histogram
    
    # Circuit breaker
    var circuit_state: Atomic[CircuitState]
    var consecutive_failures: AtomicInt
    var last_failure_time: AtomicInt
```



#### Auto-Tuning Algorithm

The connection pool automatically adjusts size based on the HikariCP formula:

```mojo
def calculate_optimal_pool_size(self) -> Int:
    """
    Formula: Connections = Tn * (Cm - 1) + 1
    Where:
        Tn = Number of threads (CPU cores * 2 for I/O bound)
        Cm = Connection multiplier (2-4 for typical workloads)
    
    Sweet spot: (CPU cores × 2) + disk_count
    """
    var cpu_cores = self.config.db_server_cores
    var disk_count = self.config.effective_spindles
    
    var optimal = (cpu_cores * 2) + disk_count
    return min(optimal, self.max_pool_size)

def adjust_pool_size_dynamically(self):
    """Adjust pool size based on wait queue depth."""
    var avg_wait_depth = self.wait_queue_depth_avg()
    var avg_wait_time = self.wait_time_avg()
    
    if avg_wait_time > Duration.milliseconds(10):
        # Waiting too long, grow pool
        var new_size = min(self.current_size + 1, self.max_pool_size)
        self.grow_pool_to(new_size)
    
    elif self.idle_ratio() > 0.5 and self.idle_duration() > Duration.minutes(5):
        # Too many idle connections, shrink pool
        var new_size = max(self.current_size - 1, self.min_pool_size)
        self.shrink_pool_to(new_size)
```

#### Connection Checkout Flow

```mojo
def checkout(self) raises -> Connection:
    """
    Sub-500ns latency target for warm pool checkout.
    """
    var start = time.now()
    
    # Check circuit breaker
    if self.circuit_state.load() == CircuitState.Open:
        raise CircuitBreakerOpenError()
    
    # Fast path: idle connection available
    var candidate = self.idle_connections.try_pop()
    if candidate:
        var conn = candidate.value()
        # Health check (1-3ms)
        if self.validate_connection(conn):
            self.checkout_latency_histogram.record(time.now() - start)
            return conn
        else:
            # Connection stale, discard and retry
            self.total_errors.add(1)
            conn.close()
    
    # Slow path: create new connection if under limit
    if self.active_connections.load() < self.max_pool_size:
        var conn = self.create_connection()  # 10-300ms
        self.total_created.add(1)
        self.active_connections.add(1)
        return conn
    
    # Wait path: pool exhausted, wait for return
    var deadline = time.now() + self.checkout_timeout
    while time.now() < deadline:
        var candidate = self.idle_connections.pop_wait(Duration.milliseconds(100))
        if candidate:
            var conn = candidate.value()
            if self.validate_connection(conn):
                return conn
    
    raise PoolExhaustedError("No connections available within timeout")
```



#### Connection Leak Detection

```mojo
struct CheckoutInfo:
    var connection_id: Int
    var checkout_time: Int64
    var stack_trace: String
    var request_id: String

def track_checkout(self, conn: Connection) -> CheckoutInfo:
    """Capture diagnostic info at checkout time."""
    return CheckoutInfo(
        connection_id=conn.id,
        checkout_time=time.now_nanos(),
        stack_trace=capture_stack_trace(),
        request_id=current_request_id()
    )

def detect_leaks(self):
    """Background task detecting leaked connections."""
    var now = time.now_nanos()
    var max_checkout_duration = Duration.seconds(30).as_nanos()
    
    for info in self.active_checkouts:
        var duration = now - info.checkout_time
        
        if duration > max_checkout_duration * 0.8:
            # 80% threshold: log warning
            log.warn(
                "Connection checkout duration exceeds 80% of limit",
                connection_id=info.connection_id,
                duration_ms=duration / 1_000_000,
                stack_trace=info.stack_trace,
                request_id=info.request_id
            )
        
        if duration > max_checkout_duration:
            # 100% threshold: forcibly reclaim
            log.error(
                "Forcibly reclaiming leaked connection",
                connection_id=info.connection_id,
                duration_ms=duration / 1_000_000
            )
            self.force_reclaim(info.connection_id)
            self.total_leaked.add(1)
```

### Statement Cache

The Statement Cache uses LRU eviction to avoid repeated statement compilation.

> **Amended (03-orm-deep-dive A3 / DR-15):** the sketch below is superseded. A shared pool-wide LRU of server prepared statements cannot work (a prepared statement is bound to one connection/session). The design splits into: (a) a **per-connection** prepared-statement cache — LRU, default 512 entries, unique names `st_<conn>_<n>`, DEALLOCATE on evict/error/close, carried as a map on each `Connection` struct; and (b) a **pool-wide compiled-SQL cache** keyed by query AST identity + dialect + server-version class. The `invalidate_for_connection` scan is deleted (per-connection maps die with their connection); the isolation level is removed from the prepared-statement key and retained in the compiled-SQL cache key only.

```mojo
struct StatementCache:
    var cache: LRUCache[String, PreparedStatement]
    var max_size: Int = 10_000
    var hit_count: AtomicInt
    var miss_count: AtomicInt
    var eviction_count: AtomicInt
    
    def get_or_prepare(self, sql: String, conn: Connection) raises -> PreparedStatement:
        # Include isolation level in cache key
        var cache_key = sql + ":" + conn.isolation_level.to_string()
        
        var candidate = self.cache.get(cache_key)
        if candidate:
            var stmt = candidate.value()
            self.hit_count.add(1)
            return stmt
        
        # Cache miss: prepare new statement
        self.miss_count.add(1)
        var stmt = conn.prepare(sql)
        
        if self.cache.size() >= self.max_size:
            # Evict LRU entry
            self.cache.evict_lru()
            self.eviction_count.add(1)
        
        self.cache.put(cache_key, stmt)
        return stmt
    
    def invalidate_for_connection(self, conn: Connection):
        """Invalidate all statements for a connection on error."""
        self.cache.remove_if(lambda k, v: v.connection_id == conn.id)
```



### Dialect System

The Dialect System provides pluggable database-specific behavior.

#### Dialect Interface

```mojo
trait Dialect:
    """Base interface all database dialects must implement."""
    
    # Type mapping
    def map_type(self, generic_type: GenericType) -> String
    def map_to_mojo_type(self, sql_type: String) -> Type
    
    # SQL compilation
    def compile_select(self, query: SelectAST) -> String
    def compile_insert(self, query: InsertAST) -> String
    def compile_update(self, query: UpdateAST) -> String
    def compile_delete(self, query: DeleteAST) -> String
    
    # Identifier handling
    def quote_identifier(self, name: String) -> String
    def escape_string(self, value: String) -> String
    
    # Parameter placeholders
    def parameter_placeholder(self, index: Int) -> String
    
    # Feature capabilities
    def supports_returning(self) -> Bool
    def supports_cte(self) -> Bool
    def supports_window_functions(self) -> Bool
    def supports_json_operators(self) -> Bool
    
    # DDL generation
    def create_table_ddl(self, table: Table) -> String
    def alter_table_ddl(self, changes: List[SchemaChange]) -> String
    def create_index_ddl(self, index: Index) -> String
    
    # Connection management
    def health_check_query(self) -> String
    def version_query(self) -> String
```

#### PostgreSQL Dialect Implementation

```mojo
struct PostgreSQLDialect(Dialect):
    var version: Version
    
    def map_type(self, generic_type: GenericType) -> String:
        return switch generic_type:
            case GenericType.String: "TEXT"
            case GenericType.Integer: "INTEGER"
            case GenericType.BigInt: "BIGINT"
            case GenericType.SmallInt: "SMALLINT"
            case GenericType.Float: "REAL"
            case GenericType.Double: "DOUBLE PRECISION"
            case GenericType.Boolean: "BOOLEAN"
            case GenericType.Date: "DATE"
            case GenericType.DateTime: "TIMESTAMP"
            case GenericType.Binary: "BYTEA"
            case GenericType.UUID: "UUID"
    
    def quote_identifier(self, name: String) -> String:
        return '"' + name.replace('"', '""') + '"'
    
    def parameter_placeholder(self, index: Int) -> String:
        return "$" + str(index)
    
    def supports_returning(self) -> Bool:
        return True  # All PostgreSQL versions
    
    def compile_insert(self, query: InsertAST) -> String:
        var sql = "INSERT INTO " + self.quote_identifier(query.table)
        sql += " (" + query.columns.map(self.quote_identifier).join(", ") + ")"
        sql += " VALUES (" + query.placeholders.join(", ") + ")"
        
        if query.returning:
            sql += " RETURNING " + query.returning.map(self.quote_identifier).join(", ")
        
        return sql
```



#### MySQL Dialect Implementation

```mojo
struct MySQLDialect(Dialect):
    var version: Version
    
    def map_type(self, generic_type: GenericType) -> String:
        return switch generic_type:
            case GenericType.String: "VARCHAR(255)"
            case GenericType.Integer: "INT"
            case GenericType.BigInt: "BIGINT"
            case GenericType.SmallInt: "SMALLINT"
            case GenericType.Float: "FLOAT"
            case GenericType.Double: "DOUBLE"
            case GenericType.Boolean: "TINYINT(1)"
            case GenericType.Date: "DATE"
            case GenericType.DateTime: "DATETIME"
            case GenericType.Binary: "VARBINARY(255)"
            case GenericType.UUID: "CHAR(36)"
    
    def quote_identifier(self, name: String) -> String:
        return "`" + name.replace("`", "``") + "`"
    
    def parameter_placeholder(self, index: Int) -> String:
        return "?"  # MySQL uses positional ?
    
    def supports_returning(self) -> Bool:
        return False  # Must use LAST_INSERT_ID()
    
    def compile_insert(self, query: InsertAST) -> String:
        var sql = "INSERT INTO " + self.quote_identifier(query.table)
        sql += " (" + query.columns.map(self.quote_identifier).join(", ") + ")"
        sql += " VALUES (" + query.placeholders.join(", ") + ")"
        
        if query.on_duplicate_key_update:
            sql += " ON DUPLICATE KEY UPDATE "
            sql += query.update_columns.map(
                lambda col: self.quote_identifier(col) + " = VALUES(" + self.quote_identifier(col) + ")"
            ).join(", ")
        
        return sql
```

#### SQLite Dialect Implementation

```mojo
struct SQLiteDialect(Dialect):
    var version: Version
    
    def map_type(self, generic_type: GenericType) -> String:
        # SQLite type affinity system
        return switch generic_type:
            case GenericType.String: "TEXT"
            case GenericType.Integer, GenericType.BigInt, GenericType.SmallInt: "INTEGER"
            case GenericType.Float, GenericType.Double: "REAL"
            case GenericType.Boolean: "INTEGER"  # 0/1
            case GenericType.Date, GenericType.DateTime: "TEXT"  # ISO 8601
            case GenericType.Binary: "BLOB"
            case GenericType.UUID: "TEXT"
    
    def quote_identifier(self, name: String) -> String:
        return '"' + name.replace('"', '""') + '"'
    
    def parameter_placeholder(self, index: Int) -> String:
        return "?"
    
    def supports_returning(self) -> Bool:
        return self.version >= Version(3, 35, 0)
    
    def alter_table_ddl(self, changes: List[SchemaChange]) -> String:
        # SQLite has limited ALTER TABLE support, use table recreation
        return self.recreate_table_with_changes(changes)
```



### Session and Unit of Work

The Session coordinates entity lifecycle, transaction boundaries, and change tracking.

#### Session Structure

```mojo
struct Session:
    var identity_map: IdentityMap
    var dirty_tracker: DirtyTracker
    var connection: Connection
    var transaction: Optional[Transaction]
    var query_budget: Optional[Int]
    var query_count: Int
    var tenant_id: Optional[String]
    var arena: Arena
    
    # Security tracking
    var enable_mass_assignment_protection: Bool = True
    var protected_fields: Set[String] = {"id", "created_at", "updated_at", "deleted_at", "version", "tenant_id"}
    
    def add[T: Model](mut self, entity: T):
        """Track a new entity for insertion."""
        self.identity_map.add(entity)
        self.dirty_tracker.mark_new(entity)
    
    def delete[T: Model](mut self, entity: T):
        """Mark an entity for deletion."""
        self.dirty_tracker.mark_deleted(entity)
    
    def flush(mut self) raises:
        """Execute pending INSERT, UPDATE, DELETE operations."""
        self.check_query_budget()
        
        # Topologically sort entities by foreign key dependencies
        var operations = self.dirty_tracker.generate_operations()
        
        for op in operations:
            match op:
                case InsertOp(entity):
                    var sql = self.query_engine.compile_insert(entity)
                    self.execute(sql)
                case UpdateOp(entity, changes):
                    var sql = self.query_engine.compile_update(entity, changes)
                    self.execute(sql)
                case DeleteOp(entity):
                    var sql = self.query_engine.compile_delete(entity)
                    self.execute(sql)
        
        self.dirty_tracker.clear()
    
    def commit(mut self) raises:
        """Flush changes and commit transaction."""
        self.flush()
        if self.transaction:
            self.transaction.value().commit()
    
    def rollback(mut self):
        """Discard pending changes and rollback transaction."""
        self.dirty_tracker.clear()
        self.identity_map.clear()
        if self.transaction:
            self.transaction.value().rollback()
```



#### Identity Map

The Identity Map ensures entity uniqueness within a session using arena allocation.

> **Amended (03-orm-deep-dive A2 / DR-15):** the `get` path below (`ptr.load[T]()` return-by-copy) is deleted — a returned copy is a snapshot that silently drops out of dirty tracking. Entity access returns a **mediated handle** into the arena-owned mutable slot; mutation flows through generated setters or `session.modify(entity, .field, value)` (write barrier, Req 4.14), which records diffs and exposes an optional change-event sink slot (08a §3.5.1). The entity state machine gains a **pending** state (added, pre-flush) between transient and persistent.

Index by tenant, model and primary key. Retain fields into the session Arena
before publishing a slot. Lookups yield a checked session and slot generation
handle. Invalidate on removal, rollback and teardown before recycling storage.
Only detached snapshots copy out of the map.


#### Dirty Tracker

The Dirty Tracker detects field modifications for minimal UPDATE generation.

```mojo
struct DirtyTracker:
    var original_values: Dict[IdentityKey, Dict[String, Variant]]
    var current_values: Dict[IdentityKey, Dict[String, Variant]]
    var new_entities: Set[IdentityKey]
    var deleted_entities: Set[IdentityKey]
    
    def mark_new[T: Model](mut self, entity: T):
        var key = IdentityKey(T, entity.primary_key())
        self.new_entities.add(key)
    
    def mark_deleted[T: Model](mut self, entity: T):
        var key = IdentityKey(T, entity.primary_key())
        self.deleted_entities.add(key)
    
    def track_change[T: Model](mut self, entity: T, field: String, old_value: Variant, new_value: Variant):
        var key = IdentityKey(T, entity.primary_key())
        
        if key not in self.original_values:
            self.original_values[key] = {}
        
        if field not in self.original_values[key]:
            # First modification, store original value
            self.original_values[key][field] = old_value
        
        self.current_values[key][field] = new_value
    
    def get_dirty_fields[T: Model](self, entity: T) -> Dict[String, Variant]:
        """Return modified fields and their new values."""
        var key = IdentityKey(T, entity.primary_key())
        return self.current_values.get(key, {})
    
    def generate_operations(self) -> List[Operation]:
        """Generate INSERT, UPDATE, DELETE operations in dependency order."""
        var ops: List[Operation] = []
        
        # Inserts first
        for key in self.new_entities:
            ops.append(InsertOp(key))
        
        # Updates
        for key, changes in self.current_values:
            if key not in self.new_entities and key not in self.deleted_entities:
                ops.append(UpdateOp(key, changes))
        
        # Deletes last
        for key in self.deleted_entities:
            ops.append(DeleteOp(key))
        
        return ops
```



### Migration Engine

The Migration Engine generates DDL by comparing code-defined schemas with live database schemas.

#### Schema Diffing Algorithm

```mojo
struct MigrationEngine:
    var dialect: Dialect
    var schema_parser: SchemaParser
    
    def generate_migration(self, code_schema: Schema, db_schema: Schema) -> Migration:
        """Diff schemas and generate DDL operations."""
        var operations: List[Operation] = []
        
        # Detect table additions/removals
        for table in code_schema.tables:
            if table.name not in db_schema.table_names():
                operations.append(CreateTableOp(table))
        
        for table in db_schema.tables:
            if table.name not in code_schema.table_names():
                operations.append(DropTableOp(table))
        
        # Detect column changes
        for table in code_schema.tables:
            if db_table := db_schema.get_table(table.name):
                operations.extend(self.diff_table(table, db_table))
        
        # Topologically sort by dependencies
        var sorted_ops = self.plan_dependencies(operations, db_schema)  # fail before emission on an incomplete plan
        
        # Generate DDL
        var up_sql: List[String] = []
        var down_sql: List[String] = []
        
        for op in sorted_ops:
            up_sql.append(self.dialect.generate_ddl(op))
            down_sql.append(self.dialect.generate_reverse_ddl(op))
        
        return Migration(up_sql, down_sql.reverse())
    
    def diff_table(self, code_table: Table, db_table: Table) -> List[Operation]:
        var ops: List[Operation] = []
        
        # Column additions
        for col in code_table.columns:
            if col.name not in db_table.column_names():
                ops.append(AddColumnOp(code_table.name, col))
        
        # Column removals
        for col in db_table.columns:
            if col.name not in code_table.column_names():
                ops.append(DropColumnOp(code_table.name, col))
        
        # Column modifications
        for col in code_table.columns:
            if db_col := db_table.get_column(col.name):
                if col.type != db_col.type or col.nullable != db_col.nullable:
                    ops.append(AlterColumnOp(code_table.name, col, db_col))
        
        # Index changes
        ops.extend(self.diff_indexes(code_table, db_table))
        
        # Foreign key changes
        ops.extend(self.diff_foreign_keys(code_table, db_table))
        
        return ops
```



#### Circular Dependency Resolution

`plan_dependencies` operates on schema changes, not table names. Apply
Requirements 3, 17, 63 and 67 before emitting either direction of a migration.

1. Give each input operation a distinct ID. Index a qualified object to **all**
   changes affecting it. Keep the original ordinal as a stable tie-breaker.
   Resolve an existing prerequisite against the catalog only if it survives
   until use. A missing or ambiguous prerequisite is a planning error.
2. Add each prerequisite → consumer edge once. Create a referenced table and
   its unique key before an inline referencing table. Create columns before
   their indexes. Remove dependent constraints before dropping referenced
   objects. Preserve declared sequencing between conflicting edits.
3. Find strongly connected components including self-edges. For cyclic
   references, remove the participating inline foreign keys from the table
   definitions and emit one named add-constraint operation per removed key.
   Each depends on both endpoint tables, local columns and the referenced
   key. Keep all other prerequisites. Preserve the original operation ID
   on each expansion with a distinct child ordinal.
4. Rebuild the graph. Use a stable ready queue and decrease indegrees only
   for outgoing edges of emitted operations. Reject an unresolved cycle
   with the remaining operation IDs and blocking edges. Require the emitted
   IDs to equal the expanded input exactly once and account for every original
   change. Never return a sorted prefix as a complete migration.
5. For reversible plans, remove split constraints before dropping either
   endpoint. Reject unsupported dialect operations before applying any DDL.
   Follow the restore policy for destructive steps.

In PostgreSQL, [constraint timing](https://www.postgresql.org/docs/current/sql-createtable.html)
controls when data is checked. [Adding a foreign key after table creation](https://www.postgresql.org/docs/current/sql-altertable.html)
resolves the schema dependency. Neither step substitutes for the other.

#### Pretty Printer for DDL

```mojo
struct PrettyPrinter:
    var indent: Int = 2
    var current_depth: Int = 0
    
    def format_create_table(self, op: CreateTableOp) -> String:
        var sql = "CREATE TABLE " + self.quote(op.table.name) + " (\n"
        
        for i, col in enumerate(op.table.columns):
            sql += self.indent_str()
            sql += self.quote(col.name) + " " + col.type
            
            if not col.nullable:
                sql += " NOT NULL"
            
            if col.default:
                sql += " DEFAULT " + col.default
            
            if i < len(op.table.columns) - 1 or op.table.constraints:
                sql += ","
            
            sql += "\n"
        
        for constraint in op.table.constraints:
            sql += self.indent_str()
            sql += self.format_constraint(constraint)
            sql += "\n"
        
        sql += ")"
        return sql
```



### Arena Allocator

Use separate query and session lifetimes. Cleanup cost follows sweet-memory Req 2.

> **Amended (03-orm-deep-dive A7 / DR-15; R2 §3.6 / DR-07):** the ORM no longer defines its own arena primitive. It adopts the **sweet-memory Arena** (`.kiro/specs/sweet-memory/` — one block-list Arena, four allocation tiers, INV-M1..M8, `Layout`-based `alloc`/`dealloc(allocation^)`, `Result`-returning errors, cleanup handlers) at the connection/request tiers, carved from the per-core Block/Slot pools. Use the shared bounded allocation interface and propagate exhaustion before publishing a handle.

Memory Layout Visualization:

```
┌─────────────────────────────────────────────┐
│ Arena Block (64KB)                          │
├─────────────────────────────────────────────┤
│ Entity 1 (User)       [24 bytes]           │
│ Entity 2 (Post)       [32 bytes]           │
│ Entity 3 (Comment)    [28 bytes]           │
│ Query AST Node        [16 bytes]           │
│ ...                                         │
│ [Free space]                                │
└─────────────────────────────────────────────┘

On session.close():
  - offset = 0 (O(1) operation)
  - All entities deallocated instantly
  - No individual free() calls
```



### Security Architecture

#### Mass Assignment Protection

```mojo
struct MassAssignmentGuard:
    var protected_fields: Set[String]
    var fillable_fields: Set[String]
    var strict_mode: Bool
    
    def validate_update[T: Model](
        self, 
        entity: T, 
        updates: Dict[String, Variant]
    ) raises:
        """Validate field updates against protection rules."""
        
        for field, value in updates:
            # Check protected fields
            if field in self.protected_fields:
                raise SecurityError(
                    f"Attempt to mass-assign protected field: {field}",
                    field=field,
                    model=T.__name__,
                    stack_trace=capture_stack_trace()
                )
            
            # Check fillable whitelist (strict mode)
            if self.strict_mode and field not in self.fillable_fields:
                raise SecurityError(
                    f"Field not in fillable whitelist: {field}",
                    field=field,
                    model=T.__name__
                )
            
            # Validate value provenance
            if value.provenance == Provenance.UserInput:
                if field in ["is_admin", "role", "permissions", "tenant_id"]:
                    raise SecurityError(
                        f"User input cannot modify privilege field: {field}",
                        field=field
                    )

@model
struct User:
    var id: Int
    var email: String
    var password_hash: String
    var is_admin: Bool
    var created_at: DateTime
    
    # Mass assignment configuration
    @fillable("email")  # Only email can be mass-assigned
    @guarded("id", "is_admin", "password_hash", "created_at")

# Usage with protection
def update_user_from_request(session: Session, user_id: Int, request: HttpRequest) raises:
    var user = session.query(User).filter(User.id == user_id).one()
    
    # SAFE: Only fillable fields accepted
    session.update_only(user, request.json(), fields=["email"])
    
    # UNSAFE: Would raise SecurityError
    # session.update(user, request.json())  # ERROR: 'is_admin' not fillable
```



#### Second-Order SQL Injection Protection

```mojo
struct ProvenanceTracker:
    """Track data origin to prevent second-order injection."""
    
    enum Provenance:
        UserInput
        DatabaseLoaded
        DeveloperConstant
    
    struct TrackedValue:
        var value: Variant
        var provenance: Provenance
        var source_location: String

def safe_identifier(name: String, provenance: Provenance) raises -> String:
    """Validate identifiers from untrusted sources."""
    
    if provenance != Provenance.DeveloperConstant:
        # Whitelist validation for table/column names
        if not name.matches(r"^[a-zA-Z_][a-zA-Z0-9_]*$"):
            raise SecurityError(
                "Invalid identifier: contains SQL metacharacters",
                identifier=name,
                provenance=provenance
            )
        
        # Check against known table/column names
        if name not in session.metadata.all_identifiers():
            raise SecurityError(
                "Unknown identifier from untrusted source",
                identifier=name
            )
    
    return dialect.quote_identifier(name)

def build_dynamic_query(session: Session, table_name: String, filter_col: String):
    """Safe dynamic query building."""
    
    # Track provenance
    var table_prov = get_provenance(table_name)
    var col_prov = get_provenance(filter_col)
    
    # Validate identifiers
    var safe_table = safe_identifier(table_name, table_prov)
    var safe_col = safe_identifier(filter_col, col_prov)
    
    # Use parameterized values, not concatenation
    var query = f"SELECT * FROM {safe_table} WHERE {safe_col} = $1"
    
    return session.execute(query, [filter_value])
```

#### Parameter Sanitization

```mojo
def sanitize_parameter(value: Variant, context: QueryContext) raises -> Variant:
    """Sanitize parameters before SQL generation."""
    
    # Type validation
    if not isinstance(value, [String, Int, Float, Bool, None, bytes]):
        raise SecurityError("Invalid parameter type", type=type(value))
    
    # Length validation
    if isinstance(value, String) and len(value) > 10_000:
        raise SecurityError("Parameter exceeds maximum length")
    
    # NULL byte injection prevention
    if isinstance(value, String) and "\x00" in value:
        raise SecurityError("NULL byte in string parameter")
    
    # Encoding validation
    if isinstance(value, String):
        try:
            value.encode("utf-8")
        except:
            raise SecurityError("Invalid UTF-8 encoding in parameter")
    
    return value
```



## Data Models

### Core Schema Definitions

#### Table Definition

```mojo
struct Table:
    var name: String
    var columns: List[Column]
    var indexes: List[Index]
    var foreign_keys: List[ForeignKey]
    var constraints: List[Constraint]
    
    def primary_key(self) -> Optional[Column]:
        for col in self.columns:
            if col.is_primary_key:
                return col
        return None

struct Column:
    var name: String
    var type: SqlType
    var nullable: Bool = True
    var default: Optional[String] = None
    var is_primary_key: Bool = False
    var is_unique: Bool = False
    var auto_increment: Bool = False

struct Index:
    var name: String
    var table: String
    var columns: List[String]
    var unique: Bool = False
    var index_type: Optional[String] = None  # BTREE, HASH, GIN, etc.

struct ForeignKey:
    var name: String
    var table: String
    var columns: List[String]
    var referenced_table: String
    var referenced_columns: List[String]
    var on_delete: ReferentialAction = ReferentialAction.NoAction
    var on_update: ReferentialAction = ReferentialAction.NoAction
    var deferrable: Bool = False

enum ReferentialAction:
    NoAction
    Cascade
    SetNull
    SetDefault
    Restrict
```

### ORM Model Definition

```mojo
@model
struct User:
    """Declarative model with compile-time metadata generation."""
    
    # Primary key
    var id: Int = Field(primary_key=True, auto_increment=True)
    
    # Regular fields
    var email: String = Field(unique=True, nullable=False)
    var username: String = Field(nullable=False)
    var password_hash: String = Field(nullable=False)
    var is_admin: Bool = Field(default=False)
    
    # Timestamps
    var created_at: DateTime = Field(default=now, server_default=True)
    var updated_at: DateTime = Field(default=now, on_update=now)
    
    # Soft delete
    var deleted_at: Optional[DateTime] = Field(nullable=True)
    
    # Optimistic locking
    var version: Int = Field(default=1)
    
    # Relationships
    var posts: List[Post] = Relationship(back_populates="author", lazy=True)
    var profile: Optional[Profile] = Relationship(back_populates="user", uselist=False)
    
    # Mass assignment protection
    __fillable__ = ["email", "username"]
    __guarded__ = ["id", "is_admin", "password_hash", "created_at", "version"]
    
    # Table configuration
    __tablename__ = "users"
    __table_args__ = {
        "indexes": [Index("idx_email", columns=["email"])],
        "constraints": [UniqueConstraint("email")]
    }
```



### Query AST

```mojo
struct SelectAST:
    var table: String
    var columns: List[ColumnRef]
    var where: Optional[WhereClause]
    var joins: List[Join]
    var order_by: List[OrderBy]
    var group_by: List[String]
    var having: Optional[HavingClause]
    var limit: Optional[Int]
    var offset: Optional[Int]

struct WhereClause:
    var conditions: List[Condition]
    var combinator: Combinator = Combinator.And
    
    enum Combinator:
        And
        Or

struct Condition:
    var column: ColumnRef
    var operator: Operator
    var value: Variant
    
    enum Operator:
        Eq, Ne, Lt, Le, Gt, Ge
        Like, NotLike
        In, NotIn
        IsNull, IsNotNull
        Between

struct Join:
    var table: String
    var join_type: JoinType
    var on_clause: WhereClause
    
    enum JoinType:
        Inner
        Left
        Right
        Full

struct InsertAST:
    var table: String
    var columns: List[String]
    var values: List[List[Variant]]
    var returning: List[String]
    var on_conflict: Optional[OnConflict]

struct UpdateAST:
    var table: String
    var updates: Dict[String, Variant]
    var where: Optional[WhereClause]
    var returning: List[String]

struct DeleteAST:
    var table: String
    var where: Optional[WhereClause]
    var returning: List[String]
```

### Wire Protocol Data

```mojo
struct BinaryRow:
    """Zero-copy view over PostgreSQL binary result row."""
    var buffer: Span[UInt8]
    var field_count: Int16
    var field_offsets: Span[Int32]
    
    def get_field(self, index: Int) -> BinaryField:
        var offset = self.field_offsets[index]
        return BinaryField(self.buffer[offset:])

struct BinaryField:
    var data: Span[UInt8]
    
    def as_int64(self) -> Int64:
        # Read big-endian int64
        return (
            (self.data[0].cast[Int64]() << 56) |
            (self.data[1].cast[Int64]() << 48) |
            (self.data[2].cast[Int64]() << 40) |
            (self.data[3].cast[Int64]() << 32) |
            (self.data[4].cast[Int64]() << 24) |
            (self.data[5].cast[Int64]() << 16) |
            (self.data[6].cast[Int64]() << 8) |
            self.data[7].cast[Int64]()
        )
    
    def as_string_view(self, length: Int) -> StringSpan:
        # Zero-copy string view
        return StringSpan(self.data, length)
```



## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system—essentially, a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

### Property Reflection and Consolidation

After analyzing all acceptance criteria, several properties can be consolidated to avoid redundancy:

**Round-Trip Properties** (highest value tests):
- Migration schema round-trip (3.13) - Applying UP then comparing = original schema
- Numeric precision round-trip (16.5) - parse(format(decimal)) = decimal
- Schema reflection round-trip (21.6) - parse DDL, generate DDL, parse again = same schema
- Type system round-trip (35.16) - Mojo type → SQL type → Mojo type preserves values
- TypeDecorator round-trip (41.7) - process_result(process_bind(x)) = x

**Security Properties** (defense in depth):
- Operator injection (48.1-48.9) - Reject object-typed user parameters
- Second-order injection (49.1-49.9) - Validate identifiers, enforce parameterization
- Mass assignment (50.1-50.9) - Field whitelist enforcement

**Connection Pool Properties** (can be consolidated):
- Pool sizing (5.3, 5.11, 51.5, 57.1-57.2) → Single property about pool size constraints
- Connection reuse (5.2, 5.6, 46.1-46.6) → Single property about connection lifecycle
- Leak detection (5.9-5.10, 20.1-20.5, 51.2-51.3) → Single property about leak detection and reclamation

**Query Generation Properties** (can be consolidated):
- Clause support (1.6-1.8) → Single property: all query constructs generate valid SQL
- Dialect compilation (27.1-27.5, 36.1-36.16) → Per-dialect SQL correctness
- Multi-tenant filtering (8.2-8.5) → Single property: tenant_id injection

**Caching Properties** (similar patterns):
- Statement cache (6.1-6.8) → LRU behavior and invalidation
- Reflection cache (42.1-42.5) → Cache staleness detection
- Identity map (18.1-18.5) → Invalidation on bulk operations

After consolidation, we focus on the highest-value, non-redundant properties:



### Property 1: Query Generation Produces Syntactically Valid SQL

*For any* valid query object (SELECT, INSERT, UPDATE, DELETE) constructed through the Query Engine API, the generated SQL statement should be syntactically correct according to the target dialect's grammar rules.

**Validates: Requirements 1.10, 1.6, 1.7, 1.8**

### Property 2: Parameterized Query Safety

*For any* query with user-provided values, the generated SQL should use parameter placeholders (not inline values), and the parameter count in the SQL should match the parameter array length.

**Validates: Requirements 1.9, 48.1, 48.2**

### Property 3: Column Type Preservation Through Query Pipeline

*For any* model with typed columns, when constructing queries referencing those columns, the Query Engine should preserve column names and SQL types in the parametric type system such that type mismatches are caught at compile-time.

**Validates: Requirements 1.2**

### Property 4: Binary Protocol Round-Trip for Supported Types

*For any* value of a supported SQL type (INTEGER, BIGINT, REAL, DOUBLE, TEXT, BOOLEAN, TIMESTAMP, DATE, NUMERIC, BYTEA), serializing to binary wire format then deserializing should produce an equivalent value.

**Validates: Requirements 2.5, 2.7, 16.5, 35.16**

### Property 5: Type Mismatch Detection During Hydration

*For any* wire protocol field with type OID T1 being parsed into a model field expecting type T2, if T1 ≠ T2 and no coercion rule exists, the Hydration Engine should return a type error.

**Validates: Requirements 2.6**

### Property 6: Migration Schema Round-Trip Equivalence

*For any* pair of schemas (code_schema, db_schema), generating a migration from code_schema to db_schema, applying that migration, then introspecting the resulting schema should produce a schema equivalent to code_schema (modulo dialect-specific normalization).

**Validates: Requirements 3.13, 21.6**



### Property 7: Migration Dependency Ordering

For every accepted plan, each expanded operation occurs once and every
prerequisite precedes its consumer. Applying the plan yields the target
schema. For two mutually referencing tables both exist before either cyclic
constraint is added. Reversing a reversible plan removes those constraints
first. Unsupported cycles produce a diagnostic and zero statements.

**Validates: Requirements 3.6–8, 3.13, 17.1–3**

### Property 8: Schema Change Detection Completeness

*For any* two schemas S1 and S2, the Migration Engine should detect all differences in tables, columns, indexes, and foreign keys between S1 and S2.

**Validates: Requirements 3.2, 3.3, 3.4, 3.5**

### Property 9: Migration Reversibility

*For any* UP migration M, a corresponding DOWN migration should exist such that applying UP then DOWN returns the schema to its original state.

**Validates: Requirements 3.8**

### Property 10: Connection Pool Size Constraints

*For any* connection pool configured with max_pool_size=N, the number of simultaneously checked-out connections should never exceed N.

**Validates: Requirements 5.3, 51.5, 57.1**

### Property 11: Connection Reuse After Return

*For any* connection checked out from the pool then returned, if the pool has no waiting requests and the connection passes health checks, the next checkout request should reuse that same connection instance.

**Validates: Requirements 5.2, 5.8**

### Property 12: Connection Removal on Error

*For any* connection that experiences a database error, that connection should be removed from the pool and not reused for subsequent requests.

**Validates: Requirements 5.6, 46.6**

### Property 13: Connection Leak Detection and Reclamation

*For any* connection checked out for longer than max_checkout_duration, the pool should log a warning and forcibly reclaim the connection.

**Validates: Requirements 5.9, 5.10, 20.1, 20.4, 51.2**



### Property 14: LRU Cache Eviction Ordering

*For any* LRU cache (statement cache or reflection cache) at capacity, when inserting a new entry, the evicted entry should be the least recently accessed entry among all cached items.

**Validates: Requirements 6.1, 6.4, 52.2**

### Property 15: Statement Cache Key Isolation

*For any* two queries with identical SQL text but different isolation levels, they should map to different cache keys and not share prepared statements.

**Validates: Requirements 6.2, 52.3**

### Property 16: Statement Cache Invalidation on Connection Error

*For any* connection that experiences an error, all prepared statements associated with that connection should be invalidated from the cache.

**Validates: Requirements 6.8, 52.4**

### Property 17: Multi-Tenant Query Isolation

*For any* session with tenant_id=T, all generated SELECT, UPDATE, and DELETE queries should automatically include WHERE tenant_id = T, and INSERT queries should include tenant_id = T in the column list.

**Validates: Requirements 8.2, 8.3, 8.4**

### Property 18: Multi-Tenant Cross-Tenant Protection

*For any* session with tenant_id=T, if a query manually specifies a different tenant_id value T', the Query Engine should raise a security error before execution.

**Validates: Requirements 8.5**

### Property 19: Query Deduplication Within Request

*For any* two identical queries (same SQL, same parameters) issued within a single request context while the first is in-flight, the Session should wait for the first query's result and share it with both callers.

**Validates: Requirements 11.2, 11.3**

### Property 20: Dirty Field Tracking Accuracy

*For any* entity field modified from value A to value B, the dirty tracker should record the original value A and current value B, and generate an UPDATE statement for only the modified fields.

**Validates: Requirements 12.1, 12.3, 12.4**



### Property 21: Query Budget Enforcement

*For any* session with query_budget=N, if more than N queries are executed within a single request, the Session should raise a budget exceeded error with query details.

**Validates: Requirements 13.2, 13.3**

### Property 22: Savepoint Rollback Isolation

*For any* transaction with savepoint S created before operations O1, when rolling back to savepoint S, operations O1 should be discarded while earlier operations remain committed to the transaction.

**Validates: Requirements 15.2, 15.4, 15.5**

### Property 23: Decimal Precision Round-Trip

*For any* NUMERIC or DECIMAL value with precision P and scale S, storing the value in the database then retrieving it should produce a value equal to the original (no precision loss).

**Validates: Requirements 16.2, 16.5**

### Property 24: Identity Map Uniqueness

*For any* entity with primary key PK loaded multiple times within a single session, the Identity Map should return the same object instance for all accesses.

**Validates: Requirements 4.7, 18.1**

### Property 25: Identity Map Invalidation on Bulk Updates

*For any* bulk UPDATE or DELETE operation, all affected entities in the Identity Map should be invalidated, forcing reloads on next access.

**Validates: Requirements 18.1, 18.4**

### Property 26: Soft Delete Query Filtering

*For any* model with soft delete enabled, all SELECT queries should automatically exclude rows where deleted_at IS NOT NULL, unless explicitly requested.

**Validates: Requirements 24.2, 24.3**

### Property 27: Optimistic Lock Version Increment

*For any* entity with a version column, each UPDATE should include WHERE version = old_version in the SQL, and if zero rows are affected, a concurrency error should be raised.

**Validates: Requirements 25.2, 25.3, 25.4**



### Property 28: Read Replica Routing for SELECT

*For any* session configured with read replicas, SELECT queries should route to replica connections by default, while INSERT/UPDATE/DELETE should route to the primary connection.

**Validates: Requirements 26.2, 26.3**

### Property 29: Transaction Forces Primary Routing

*For any* session within an active transaction, all queries (including SELECT) should route to the primary database connection to ensure consistency.

**Validates: Requirements 26.5**

### Property 30: Cross-Dialect Type Mapping Round-Trip

*For any* generic type T mapped to dialect-specific SQL type S for dialect D, converting a Mojo value of type T to S then back to T should preserve the value.

**Validates: Requirements 35.16, 41.7**

### Property 31: Dialect-Specific Parameter Placeholders

*For any* query with N parameters compiled for dialect D, the generated SQL should use D's parameter placeholder style (PostgreSQL: $1,$2,...; MySQL/SQLite: ?,?,...) exactly N times.

**Validates: Requirements 36.14, 36.15**

### Property 32: Dialect Identifier Quoting

*For any* table or column identifier I compiled for dialect D, the generated SQL should quote I using D's quoting rules (PostgreSQL/SQLite: "I"; MySQL: `I`).

**Validates: Requirements 36.4, 36.5**

### Property 33: PostgreSQL RETURNING Clause Usage

*For any* INSERT, UPDATE, or DELETE query compiled for PostgreSQL dialect, if columns are requested to be returned, the SQL should include a RETURNING clause.

**Validates: Requirements 32.1, 43.4, 45.1**

### Property 34: MySQL LAST_INSERT_ID Fetching

*For any* INSERT query compiled for MySQL dialect with auto-increment primary key, the ORM should fetch the generated ID using LAST_INSERT_ID() after execution.

**Validates: Requirements 33.7, 43.5, 45.2**



### Property 35: SQLite Type Affinity Mapping

*For any* generic type T compiled for SQLite dialect, the generated SQL should use one of SQLite's type affinities (INTEGER, TEXT, BLOB, REAL, NUMERIC) according to the affinity rules.

**Validates: Requirements 34.3, 35.3-35.12**

### Property 36: Operator Injection Rejection

*For any* user-provided query parameter that is an object or dictionary type, the Query Engine should reject it with a security error before SQL generation.

**Validates: Requirements 48.1, 48.2, 48.3, 48.9**

### Property 37: Second-Order Injection Identifier Validation

*For any* database-loaded string value used as a table or column identifier, the Query Engine should validate it against a whitelist of known identifiers or raise a security error.

**Validates: Requirements 49.2, 49.3, 49.4, 49.9**

### Property 38: Mass Assignment Field Whitelist Enforcement

*For any* bulk update operation on a model with fillable fields F, attempting to set a field not in F should raise a security error.

**Validates: Requirements 50.2, 50.3, 50.6, 50.10**

### Property 39: Mass Assignment Protected Field Rejection

*For any* bulk update operation attempting to set a protected field (id, is_admin, role, permissions, tenant_id, created_at), the ORM should raise a security error.

**Validates: Requirements 50.6, 50.7**

### Property 40: SIMD and Scalar Parsing Equivalence

*For any* wire protocol buffer parsed using SIMD-accelerated parsing, parsing the same buffer using scalar parsing should produce identical entity values.

**Validates: Requirements 10.6**

### Property 41: Batch Insert Identity Map Consistency

*For any* batch INSERT of N entities, after execution all N entities should exist in the Identity Map with correct primary key values fetched from database.

**Validates: Requirements 23.4, 56.10**



### Property 42: N+1 Query Pattern Detection

*For any* request context that executes more than 10 queries with identical SQL but different parameter values, the Session should log an N+1 warning with query details.

**Validates: Requirements 53.2, 53.9**

### Property 43: Query Timeout Enforcement

*For any* query execution exceeding the configured statement_timeout, the Session should return a typed timeout and quarantine the connection until recovery per Req 54.

**Validates: Requirements 54.1, 54.3, 54.13**

### Property 44: Circuit Breaker State Transitions

*For any* connection pool experiencing N consecutive connection failures (N = failure threshold), the circuit breaker should transition from CLOSED → OPEN, reject requests with CircuitBreakerOpenError, then transition to HALF_OPEN after recovery timeout.

**Validates: Requirements 58.2, 58.3, 58.4, 58.5**

### Property 45: Binary Protocol for Numeric Types

*For any* query returning numeric types (INTEGER, BIGINT, REAL, DOUBLE) on PostgreSQL or MySQL, the ORM should use binary protocol by default (not text protocol).

**Validates: Requirements 55.1, 55.4, 55.10**

### Property 46: Connection Pool Auto-Tuning Bounds

*For any* connection pool with auto-tuning enabled, the current pool size should always satisfy: min_pool_size ≤ current_size ≤ max_pool_size.

**Validates: Requirements 57.1, 57.9**

### Property 47: Schema Reflection Cache Staleness Detection

*For any* cached schema reflection, if the database version or schema checksum changes, the cache should be invalidated and schema re-reflected automatically.

**Validates: Requirements 42.4, 42.5**

### Property 48: Savepoint Naming Uniqueness

*For any* transaction, creating two savepoints with the same name should raise an error.

**Validates: Requirements 15.6**

### Property 49: No Wire-Buffer Aliasing on Retained Entities

*For any* entity stored in the Identity Map, no field storage aliases the connection-owned wire buffer; all variable-size field values are copied into the Session arena at retain time.

**Validates: Requirements 2.10** (Amended: 03-orm-deep-dive A1 / DR-15)



## Error Handling

### Error Hierarchy

```mojo
trait ORMError(Error):
    """Base error for all ORM operations."""
    var message: String
    var context: ErrorContext

struct ErrorContext:
    var sql: Optional[String]
    var parameters: Optional[List[Variant]]
    var stack_trace: String
    var model_type: Optional[Type]
    var connection_id: Optional[Int]

# Query Errors
struct QueryError(ORMError):
    """Base for query-related errors."""

struct CompileError(QueryError):
    """Compile-time query generation error."""
    var query_ast: QueryAST

struct TypeMismatchError(QueryError):
    """Type mismatch during hydration."""
    var expected_type: Type
    var actual_type: Type
    var column_name: String

struct SyntaxError(QueryError):
    """Invalid SQL syntax generated."""

# Connection Errors
struct ConnectionError(ORMError):
    """Base for connection-related errors."""

struct PoolExhaustedError(ConnectionError):
    """Connection pool at capacity."""
    var wait_time: Duration
    var pool_size: Int
    var active_connections: Int

struct CircuitBreakerOpenError(ConnectionError):
    """Circuit breaker in open state."""
    var failure_count: Int
    var last_failure_time: Int64

struct ConnectionTimeoutError(ConnectionError):
    """Connection checkout timeout."""

# Transaction Errors
struct TransactionError(ORMError):
    """Base for transaction errors."""

struct ConcurrencyError(TransactionError):
    """Optimistic lock conflict."""
    var entity_type: Type
    var primary_key: Variant
    var expected_version: Int
    var actual_version: Int

struct SavepointError(TransactionError):
    """Savepoint operation error."""
    var savepoint_name: String

# Security Errors
struct SecurityError(ORMError):
    """Security violation detected."""
    var violation_type: String
    var field_name: Optional[String]

struct OperatorInjectionError(SecurityError):
    """Operator injection attempt detected."""

struct SecondOrderInjectionError(SecurityError):
    """Second-order SQL injection detected."""
    var unsafe_identifier: String
    var provenance: Provenance

struct MassAssignmentError(SecurityError):
    """Mass assignment protection violation."""
    var attempted_fields: List[String]
    var fillable_fields: List[String]

# Budget Errors
struct QueryBudgetExceededError(ORMError):
    """Query budget limit exceeded."""
    var budget: Int
    var executed_count: Int
    var query_log: List[QueryLogEntry]

# Migration Errors
struct MigrationError(ORMError):
    """Base for migration errors."""

struct IrreversibleMigrationError(MigrationError):
    """Migration cannot be reversed."""
    var operation: Operation

struct CircularDependencyError(MigrationError):
    """Circular foreign key dependency."""
    var cycle: List[String]

# Timeout Errors
struct TimeoutError(ORMError):
    """Query execution timeout."""
    var timeout_ms: Int
    var elapsed_ms: Int
```



### Error Handling Strategy

#### Query Errors

**Compile-Time Detection**:
- Column reference errors: caught at compile-time via parametric types
- Type mismatch errors: caught at compile-time via type constraints
- Invalid operator errors: caught at compile-time via trait bounds

**Runtime Detection**:
- Syntax errors: detected during statement preparation, wrapped in `SyntaxError`
- Type mismatches during hydration: detected during wire protocol parsing
- Parameter validation: detected before SQL generation

#### Connection Errors

**Transient vs Permanent**:
```mojo
def classify_error(error: DatabaseError) -> ErrorClass:
    match error.code:
        # Transient errors (retry eligible)
        case "08000": return ErrorClass.Transient  # Connection exception
        case "08003": return ErrorClass.Transient  # Connection does not exist
        case "08006": return ErrorClass.Transient  # Connection failure
        case "57P01": return ErrorClass.Transient  # Admin shutdown
        
        # Permanent errors (do not retry)
        case "28000": return ErrorClass.Permanent  # Invalid authorization
        case "3D000": return ErrorClass.Permanent  # Invalid catalog name
        case "42P01": return ErrorClass.Permanent  # Undefined table
        case "23505": return ErrorClass.Permanent  # Unique violation
        
        default: return ErrorClass.Unknown

def should_retry(error: ORMError, attempt: Int) -> Bool:
    if attempt >= max_retries:
        return False
    
    if isinstance(error, ConnectionError):
        var classification = classify_error(error.original)
        return classification == ErrorClass.Transient
    
    return False
```

**Retry Strategy**:
```mojo
def execute_with_retry[T](operation: def() raises -> T) raises -> T:
    var attempt = 0
    var backoff = initial_backoff  # 100ms
    
    while attempt < max_retries:
        try:
            return operation()
        except e as ORMError:
            if not should_retry(e, attempt):
                raise e
            
            attempt += 1
            sleep(backoff)
            backoff = min(backoff * backoff_multiplier, max_backoff)
            
            log.warn(
                "Retrying operation after transient error",
                attempt=attempt,
                backoff_ms=backoff.as_milliseconds(),
                error=str(e)
            )
    
    raise MaxRetriesExceededError()
```

#### Security Errors

**Fail-Fast Philosophy**:
- Security errors are never retried
- Security errors are logged with full context for forensic analysis
- Security errors include stack traces to identify code location

```mojo
def raise_security_error(violation: String, context: Dict[String, Variant]) raises:
    var error = SecurityError(
        message=violation,
        context=ErrorContext(
            stack_trace=capture_stack_trace(),
            **context
        )
    )
    
    # Log to security audit log
    security_log.error(
        violation,
        stack_trace=error.context.stack_trace,
        **context
    )
    
    # Raise immediately, no retry
    raise error
```

#### Transaction Errors

**Rollback on Error**:
```mojo
def execute_in_transaction[T](session: Session, operation: def(Session) raises -> T) raises -> T:
    try:
        session.begin()
        var result = operation(session)
        session.commit()
        return result
    except e:
        session.rollback()
        log.error("Transaction rolled back due to error", error=str(e))
        raise e
```

**Concurrency Error Recovery**:
```mojo
def handle_concurrency_error(error: ConcurrencyError):
    """Provide context for optimistic lock conflicts."""
    log.warn(
        "Optimistic lock conflict detected",
        entity_type=error.entity_type,
        primary_key=error.primary_key,
        expected_version=error.expected_version,
        actual_version=error.actual_version
    )
    
    # Application should reload entity and retry
    # This is explicit: no automatic retry for data conflicts
```



## Testing Strategy

### Dual Testing Approach

The ORM requires both **unit tests** for specific examples and edge cases, and **property-based tests** for universal correctness properties. These approaches are complementary:

**Unit Tests**: Focus on specific scenarios, edge cases, and integration points
**Property Tests**: Verify universal properties across randomized inputs (100+ iterations)

Together they provide comprehensive coverage: unit tests catch concrete bugs, property tests verify general correctness.

### Property-Based Testing Framework

For Mojo, we'll use a QuickCheck-inspired property testing library with the following architecture:

```mojo
trait Arbitrary[T]:
    """Generate random instances of type T for property testing."""
    def arbitrary(rng: Random) -> T
    def shrink(value: T) -> List[T]

struct PropertyTest[T]:
    var property: def(T) -> Bool
    var iterations: Int = 100
    var name: String
    var feature: String
    var property_number: Int
    
    def run(self) raises:
        var rng = Random(seed=42)
        var failures: List[T] = []
        
        for i in range(self.iterations):
            var value = T.arbitrary(rng)
            
            if not self.property(value):
                # Shrink to minimal failing case
                var minimal = self.shrink_to_minimal(value)
                failures.append(minimal)
        
        if failures:
            raise PropertyTestFailure(
                f"Property '{self.name}' failed on {len(failures)} cases",
                examples=failures
            )
```

### Property Test Configuration

Each property test must:
- Run minimum **100 iterations** (due to randomization)
- Be tagged with `Feature: mojo-orm, Property N: [property text]`
- Reference the design document property number
- Generate diverse inputs covering edge cases

Example property test:

```mojo
@property_test(
    feature="mojo-orm",
    property_number=4,
    property_text="Binary Protocol Round-Trip for Supported Types",
    iterations=100
)
def test_binary_round_trip[T: SqlType](value: T):
    """For any value of supported type, serialize then deserialize = identity."""
    var wire_buffer = serialize_to_binary(value)
    var parsed_value = deserialize_from_binary[T](wire_buffer)
    assert_eq(parsed_value, value)
```



### Unit Testing Strategy

Unit tests focus on:

**1. Specific Examples**:
```mojo
def test_select_with_where_clause():
    """Example: SELECT with single WHERE condition."""
    var query = User.query().filter(User.age > 18)
    var sql = query.to_sql()
    assert_eq(sql, 'SELECT * FROM users WHERE age > $1')

def test_postgresql_returning_clause():
    """Example: PostgreSQL INSERT with RETURNING."""
    var dialect = PostgreSQLDialect()
    var query = InsertAST(table="users", columns=["email"], returning=["id"])
    var sql = dialect.compile_insert(query)
    assert_contains(sql, "RETURNING")
```

**2. Edge Cases**:
```mojo
def test_null_value_hydration():
    """Edge case: NULL value in wire protocol."""
    var wire_buffer = create_null_field_buffer()
    var field = parse_binary_field(wire_buffer)
    assert_true(field.is_none())

def test_empty_result_set():
    """Edge case: Query returns zero rows."""
    var results = session.query(User).filter(User.id == -1).all()
    assert_eq(len(results), 0)

def test_buffer_overrun_protection():
    """Edge case: Truncated wire buffer."""
    var truncated_buffer = create_truncated_buffer()
    assert_raises[BufferOverrunError]:
        parse_binary_row(truncated_buffer)
```

**3. Integration Points**:
```mojo
def test_connection_pool_integration():
    """Integration: Connection pool with real database."""
    var pool = ConnectionPool(config)
    var conn1 = pool.checkout()
    conn1.execute("SELECT 1")
    pool.return_connection(conn1)
    
    var conn2 = pool.checkout()
    assert_eq(conn1.id, conn2.id)  # Connection reused

def test_session_transaction_commit():
    """Integration: Session commit persists to database."""
    var session = Session(pool)
    var user = User(email="test@example.com")
    session.add(user)
    session.commit()
    
    # Verify in new session
    var session2 = Session(pool)
    var loaded = session2.query(User).filter(User.email == "test@example.com").one()
    assert_eq(loaded.email, user.email)
```

**4. Error Conditions**:
```mojo
def test_operator_injection_rejection():
    """Security: Reject object-typed parameters."""
    var malicious_input = {"not": {"email": "admin@example.com"}}
    
    assert_raises[OperatorInjectionError]:
        session.query(User).filter(User.email == malicious_input)

def test_query_timeout_enforcement():
    """Timeout: Long-running query is cancelled."""
    session.config.statement_timeout = Duration.milliseconds(100)
    
    assert_raises[TimeoutError]:
        session.execute("SELECT pg_sleep(10)")
```



### Property Test Generators

Define generators for complex types:

```mojo
struct QueryASTGenerator(Arbitrary[SelectAST]):
    def arbitrary(rng: Random) -> SelectAST:
        var table = random_table_name(rng)
        var columns = random_column_list(rng, min=1, max=10)
        var where = random_where_clause(rng) if rng.bool() else None
        var limit = rng.int_range(1, 1000) if rng.bool() else None
        
        return SelectAST(
            table=table,
            columns=columns,
            where=where,
            limit=limit
        )
    
    def shrink(query: SelectAST) -> List[SelectAST]:
        # Shrink by reducing query complexity
        var smaller: List[SelectAST] = []
        
        # Remove WHERE clause
        if query.where:
            smaller.append(SelectAST(..., where=None))
        
        # Remove LIMIT
        if query.limit:
            smaller.append(SelectAST(..., limit=None))
        
        # Reduce column count
        if len(query.columns) > 1:
            smaller.append(SelectAST(..., columns=query.columns[:-1]))
        
        return smaller

struct SqlValueGenerator(Arbitrary[Variant]):
    def arbitrary(rng: Random) -> Variant:
        var type_choice = rng.int_range(0, 7)
        
        return match type_choice:
            case 0: rng.int64()
            case 1: rng.float64()
            case 2: rng.string(min=0, max=100)
            case 3: rng.bool()
            case 4: None
            case 5: rng.timestamp()
            case 6: rng.bytes(min=0, max=100)
            default: rng.int64()
```

### Test Coverage Goals

**Code Coverage**: 80%+ line coverage
- Core Layer: 85%+
- ORM Layer: 80%+
- Dialect System: 75%+ per dialect
- Security Layer: 95%+ (critical path)

**Property Coverage**: 100% of identified properties
- All 48 correctness properties must have corresponding property tests
- Each property test runs 100+ iterations
- Property tests must generate diverse inputs including edge cases

**Integration Coverage**: Key workflows
- Query execution end-to-end (AST → SQL → execution → hydration)
- Transaction lifecycle (begin → operations → commit/rollback)
- Migration generation and application
- Connection pool lifecycle
- Security violation detection

### Continuous Integration

CI pipeline must:
1. Run all unit tests (< 10 seconds)
2. Run all property tests (< 60 seconds)
3. Run integration tests against enabled Mojo transports (< 120 seconds)
4. Generate coverage report
5. Run security-focused tests in isolation
6. Fail build on any property test failure

### Performance Regression Testing

Benchmark suite for:
- Query generation latency (target: p99 < 1ms)
- Connection checkout latency (target: < 500ns)
- Row hydration throughput (target: 1M+ rows/sec)
- Identity map lookup (target: < 100μs)

Performance tests should detect > 10% regression in any metric.

---

## Stage 8 Addendum — Canonical IR Integration, Direct-to-Wire Projection & Sans-I/O `PgPoolLedger` (2026-12-13)

*Aligns `mojo-orm` with [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Request Lifecycle Performance Architecture](../sweet-api-framework/request-lifecycle-perf.md) (Stage 8), [Sweet Memory](../sweet-memory/design.md), and the source audit of Flare's pure-Mojo PostgreSQL internals (`flare/pg/_pool_ledger.mojo`, `flare/pg/wire.mojo`). All Mojo implementation remains held under [S1](../sweet-api-framework/mojo-stability.md).*

1. **Single-Source `SchemaNode` Field Metadata:** ORM model column types, constraints, `@secret` redaction bits, and operator allowlists derive from the same `CanonicalOpIR` `SchemaNode` table used by `sweet-validator` and OpenAPI 3.1. Queries projecting columns absent from the operation's `Exact Mirror` response schema trigger diagnostic **`SW405`** (preventing `SELECT *` over-hydration waste per Nasser, *Root Cause*).
2. **Direct-to-Wire Read Projection (`read_only_projection`):** When an `OperationSpec` declares a read-only direct projection from a prepared query, the PG wire decoder streams PostgreSQL **binary-format column bytes** straight into the outbound HTTP `HeadroomSlab`'s JSON encoder (`Jeaiii`/Ryū + SIMD escape check + `.rodata` key fragments) — bypassing intermediate entity hydration, `Session` arena copies, and the Identity Map (`0` intermediate copies on read-only endpoints).
3. **Pure Sans-I/O `PgPoolLedger` Per Core (`INV-M1`, `INV-M6`, `INV-M8`):** Each worker core owns a clock-injected, syscall-free `PgPoolLedger` sub-pool (adapted from Flare `flare/pg/_pool_ledger.mojo` with `open == idle + leased`, monotonic non-reused call IDs preventing double-release, `slot_broken` poisoning, exponential reconnect backoff `50 ms -> 1,000 ms`, and combined `idle_timeout_ms` + `max_lifetime_ms` retirement), upgraded in Sweet with **`UInt64` idle bitmasks** (`cttz` O(1) checkout) and **fixed circular ring waiter queues** (eliminating Flare's O(W) `List.pop(0)` shifts).
4. **Single-Pass Patch-Length Binary PG Wire & Sync-Delimited Pipelining:** Encode extended-query frames (`Parse/Bind/Describe/Execute/Sync`) directly into connection-tier `HeadroomSlab`s using Flare's single-pass `_begin_msg` / `_patch32` back-patching (replacing text-only `0` format codes and heap `String(int)` parameters with binary format codes and stack itoa), queued across 3 fixed per-connection rings (`pending / sent / active`) with per-unit `Sync` error isolation and `submittedNamedStatements` in-flight `Parse` deduplication (R8b A8b-4).
5. **Resource-Safe `Pull[Row, SessionScope]` Cursors (FP in Scala 2e Ch. 15):** Streaming result cursors execute as pull-based continuations inside `PendingSlot` whose guaranteed `release(reason)` finalizer issues `PortalClose` / `Sync` and returns or poisons the PG connection on early HTTP disconnect, timeout, or `Outcome::Abort`, enforcing `SW404` long-running transaction alerts.
6. **Cross-Spec Reconciliation — Per-Core Pool Authority & `BudgetedPark` Direct-to-Wire Lifetime (Swarm P0 #6–#7 Closure):**
   - **Supersedes Legacy Global `MPMCQueue` Pool Sketch:** The older shared `MPMCQueue` + blocking checkout + unguarded `force_reclaim` pool sketch earlier in this document is **superseded** by per-core `PgPoolLedger` (`INV-M1`). Checkout is strictly nonblocking on the owning core under `min(http_total_deadline, statement_timeout_ms)` with zero `block_in_place`; connection reclamation requires generation-checked quarantine until `PortalClose` + kernel TX/RX drain complete (`INV-M4`).
   - **Pointer-Free `BudgetedPark` Cursor Handle:** Direct-to-Wire streaming holds a pointer-free generational `CursorHandle(conn_slot, conn_gen, portal_id)` charged as explicit `BudgetedPark` (`SW210`), never a raw `Session` pointer or `RequestArena` borrow across a park. Oversize rows exceeding the configured TX slab budget spill into a bounded per-cursor scratch cap or fail closed (`RowTooLarge`) before `PortalClose` + socket poison/return.
   - **Honest Benchmark Gates:** Superseded loose regression thresholds and `[est.]` throughput targets earlier in this document are non-normative `[design]` hypotheses until measured under Constitution Principle IV.


## Tenant enforcement and plan capture (8, 60, 62)

For text tenant IDs require NOT NULL and nonempty values. Compare against
`NULLIF(current_setting('app.tenant_id', true), '')` in the restrictive
policy on reads and writes. Bind from authenticated TEN-05 context only.
Use both tenant and ID in lookups and identity caches. Check effective role,
policy coverage and FORCE at startup and connection admission. After rollback
run DISCARD ALL outside a transaction and invalidate local statement handles.
Only a demonstrably equivalent targeted reset may substitute. Close on doubt.

Fingerprint the original operation without parameters. Bound history by age
and bytes. Omit filters, literals and sensitive identifiers from persisted
plans. A SELECT can invoke a volatile function, and rollback cannot undo an
external effect. Neither verb classification nor a rollback wrapper permits
automatic replay.

## Live migration protocol (67)

Hold the migration advisory lock on a pinned session. Record concurrent
index creation outside transaction blocks and detect invalid indexes on
restart. Commit each keyset checkpoint with its updates. Re-sweep from the
start after draining old writers, selecting every row where
`new_col IS DISTINCT FROM transform(old_col)` under row lock. An empty
SKIP LOCKED batch cannot prove completion. Verify without skipping under a
consistent snapshot while all concurrent writes maintain parity. Invalidate
proof on drift, synchronization failure or reappearance of an incompatible
writer. Fence incompatible deployments through the final DDL decision.
Rollback before contract switches reads back. After destructive DDL follow
the recorded restore plan with reconciliation of intervening writes.

## PostgreSQL access paths (68)

| Predicate or use | Candidate index | Constraint |
|---|---|---|
| Stable few keys, extracted equality or range | Expression B-tree matching the exact extraction and cast | Text ordering differs from numeric ordering |
| Varied containment and key existence | GIN jsonb_ops | Supports @>, ?, ?\| and ?& on the indexed expression |
| Containment only | GIN jsonb_path_ops | No key existence operators |
| JSONPath @? or @@ | Either GIN class for indexable clauses | Check extractable conditions and rechecks in the plan |
| Retrieval only | None | Avoid write amplification |

A whole-document GIN does not index scalar ->> comparisons. Compare plans
and write cost on representative isolated fixtures before selecting an index.
