# Connection pool foundations for the HTTP client slice.

from sweet.core.error import Error
from sweet.client.config import PoolConfig
from sweet.client.types import ConnectionState

struct HostPort(Copyable):
    """Unique identifier for host-port combination.
    
    Used for connection pool isolation per Requirement 1.1.
    Each unique host-port gets its own HostPool.
    """
    var host: String
    var port: Int

    def __init__(out self, host: String, port: Int):
        self.host = host
        self.port = port

    def key(self) -> String:
        """Generate string key for dictionary lookups."""
        return self.host + ":" + String(self.port)


struct ConnectionMetrics(Copyable):
    """Connection pool metrics tracking.
    
    Tracks lifecycle metrics per Requirement 1.7:
    - created: Total connections created
    - reused: Times connections were reused from pool
    - closed: Connections closed (idle timeout or explicit)
    - errors: Connection errors encountered
    """
    var created: Int
    var reused: Int
    var closed: Int
    var errors: Int

    def __init__(out self):
        self.created = 0
        self.reused = 0
        self.closed = 0
        self.errors = 0


struct Connection(Copyable):
    """Represents a pooled HTTP connection with lifecycle tracking.
    
    Validates Requirements: 1.1, 1.2, 1.7
    """
    var id: Int
    var target: HostPort
    var protocol: String
    var is_active: Bool
    var request_count: Int
    var created_at_ms: Int
    var last_used_at_ms: Int
    var is_healthy: Bool
    var accepts_pipelining: Bool
    var max_pipelined_requests: Int
    var state: ConnectionState

    def __init__(out self, id: Int, target: HostPort, protocol: String = "HTTP/1.1", now_ms: Int = 0):
        self.id = id
        self.target = target.copy()
        self.protocol = protocol
        self.is_active = False
        self.request_count = 0
        self.created_at_ms = now_ms
        self.last_used_at_ms = now_ms
        self.is_healthy = True
        self.accepts_pipelining = protocol == "HTTP/1.1"
        self.max_pipelined_requests = 1
        self.state = ConnectionState(0)  # IDLE

    def mark_active(mut self):
        """Mark connection as active for request processing."""
        self.is_active = True
        self.state = ConnectionState(1)  # ACTIVE
        self.request_count += 1

    def mark_idle(mut self, now_ms: Int = 0):
        """Mark connection as idle and available for reuse."""
        self.is_active = False
        self.state = ConnectionState(0)  # IDLE
        self.last_used_at_ms = now_ms

    def mark_failed(mut self):
        """Mark connection as unhealthy due to error."""
        self.is_healthy = False
        self.state = ConnectionState(3)  # CLOSED

    def configure_pipelining(mut self, enabled: Bool, max_requests: Int):
        self.accepts_pipelining = enabled
        if enabled and max_requests > 1:
            self.max_pipelined_requests = max_requests
        else:
            self.max_pipelined_requests = 1

    def is_idle_expired(self, now_ms: Int, idle_timeout_ms: Int) -> Bool:
        """Check if connection has been idle longer than timeout.
        
        Used for cleanup of stale connections per Requirement 1.5.
        """
        if self.is_active:
            return False
        return now_ms - self.last_used_at_ms > idle_timeout_ms


struct HostPool(Copyable):
    """Per-host connection pool with lifecycle management.
    
    Implements per-host isolation (Requirement 1.1) and connection reuse (Requirement 1.2).
    Enforces max connection limit (Requirement 1.3) and queues requests when at capacity (Requirement 1.4).
    """
    var target: HostPort
    var idle_connections: List[Connection]
    var active_connections: List[Connection]
    var max_connections: Int
    var pending_requests: Int
    var max_pending_requests: Int

    def __init__(out self, target: HostPort, max_connections: Int = 8, max_pending_requests: Int = 64):
        self.target = target.copy()
        self.idle_connections = List[Connection]()
        self.active_connections = List[Connection]()
        self.max_connections = max_connections
        self.pending_requests = 0
        self.max_pending_requests = max_pending_requests

    def total_connections(self) -> Int:
        return len(self.idle_connections) + len(self.active_connections)

    def has_capacity(self) -> Bool:
        return self.total_connections() < self.max_connections

    def pop_idle(mut self, now_ms: Int = 0) -> Optional[Connection]:
        """Pop idle connection and mark as active (implements Requirement 1.2: connection reuse)."""
        if len(self.idle_connections) == 0:
            return None
        var conn = self.idle_connections.pop()
        conn.mark_active()
        conn.last_used_at_ms = now_ms
        self.active_connections.append(conn.copy())
        return conn^

    def add_new_connection(mut self, conn: Connection):
        self.active_connections.append(conn.copy())

    def release_connection(mut self, connection_id: Int, now_ms: Int = 0) -> Bool:
        for i in range(len(self.active_connections)):
            if self.active_connections[i].id == connection_id:
                var conn = self.active_connections.pop(i)
                conn.mark_idle(now_ms)
                self.idle_connections.append(conn.copy())
                return True
        return False

    def enqueue_request(mut self) -> Bool:
        """Queue request when pool is at capacity (Requirement 1.4)."""
        if self.pending_requests >= self.max_pending_requests:
            return False
        self.pending_requests += 1
        return True

    def consume_pending_request(mut self):
        if self.pending_requests > 0:
            self.pending_requests -= 1

    def cleanup_idle(mut self, now_ms: Int, idle_timeout_ms: Int) -> Int:
        """Remove idle connections exceeding timeout (Requirement 1.5)."""
        var removed = 0
        var kept = List[Connection]()
        for i in range(len(self.idle_connections)):
            if self.idle_connections[i].is_idle_expired(now_ms, idle_timeout_ms):
                removed += 1
            else:
                kept.append(self.idle_connections[i].copy())
        self.idle_connections = kept^
        return removed

    def remove_connection(mut self, connection_id: Int) -> Bool:
        """Remove connection from pool (used for error handling per Requirement 1.6)."""
        for i in range(len(self.active_connections)):
            if self.active_connections[i].id == connection_id:
                _ = self.active_connections.pop(i)
                return True
        for i in range(len(self.idle_connections)):
            if self.idle_connections[i].id == connection_id:
                _ = self.idle_connections.pop(i)
                return True
        return False


struct ConnectionPool:
    """Protocol-agnostic connection pool with per-host isolation.
    
    Implements the connection pooling requirements:
    - Requirement 1.1: Separate pools per host-port
    - Requirement 1.2: Connection reuse
    - Requirement 1.3: Max pool size enforcement
    - Requirement 1.4: Request queueing when at capacity
    - Requirement 1.5: Idle connection cleanup
    - Requirement 1.6: Error-based connection removal
    - Requirement 1.7: Metrics tracking
    """
    var pools: List[HostPool]
    var metrics: ConnectionMetrics
    var next_connection_id: Int
    var config: PoolConfig

    def __init__(out self, config: PoolConfig = PoolConfig()):
        self.pools = List[HostPool]()
        self.metrics = ConnectionMetrics()
        self.next_connection_id = 1
        self.config = config.copy()

    def find_pool_index(self, host: String, port: Int) -> Int:
        for i in range(len(self.pools)):
            if self.pools[i].target.host == host and self.pools[i].target.port == port:
                return i
        return -1

    def get_or_create_pool_index(mut self, host: String, port: Int) -> Int:
        var target = HostPort(host, port)
        var existing_index = self.find_pool_index(host, port)
        if existing_index >= 0:
            return existing_index
        self.pools.append(HostPool(target, self.config.max_connections_per_host, self.config.max_pending_requests))
        return len(self.pools) - 1

    def register_created(mut self) -> Int:
        var id = self.next_connection_id
        self.next_connection_id += 1
        self.metrics.created += 1
        return id

    def acquire(mut self, host: String, port: Int, protocol: String = "HTTP/1.1", now_ms: Int = 0, pipeline_depth: Int = 1) raises Error -> Connection:
        """Acquire connection from pool or create new one.
        
        Implements:
        - Requirement 1.2: Reuse idle connection if available
        - Requirement 1.3: Create new connection up to max size
        - Requirement 1.4: Queue requests when at capacity
        """
        var target = HostPort(host, port)
        var key = target.key()
        var pool_index = self.get_or_create_pool_index(host, port)
        var pool = self.pools[pool_index].copy()
        var reused = pool.pop_idle(now_ms)
        if reused is not None:
            self.metrics.reused += 1
            pool.consume_pending_request()
            self.pools[pool_index] = pool.copy()
            return reused.value().copy()

        if not pool.has_capacity():
            if not pool.enqueue_request():
                self.metrics.errors += 1
                self.pools[pool_index] = pool.copy()
                raise Error("Connection pool queue exhausted for " + key)
            self.metrics.errors += 1
            self.pools[pool_index] = pool.copy()
            raise Error("Connection pool exhausted for " + key)

        var connection_id = self.register_created()
        var conn = Connection(connection_id, target, protocol, now_ms)
        conn.configure_pipelining(protocol == "HTTP/1.1" and pipeline_depth > 1, pipeline_depth)
        conn.mark_active()
        pool.add_new_connection(conn)
        pool.consume_pending_request()
        self.pools[pool_index] = pool.copy()
        return conn^

    def release(mut self, conn: Connection, now_ms: Int = 0):
        """Return connection to pool for reuse (Requirement 1.2)."""
        var pool_index = self.find_pool_index(conn.target.host, conn.target.port)
        if pool_index < 0:
            return
        var pool = self.pools[pool_index].copy()
        _ = pool.release_connection(conn.id, now_ms)
        self.pools[pool_index] = pool.copy()

    def remove(mut self, conn: Connection):
        """Remove connection from pool on error (Requirement 1.6)."""
        var pool_index = self.find_pool_index(conn.target.host, conn.target.port)
        if pool_index < 0:
            return
        var pool = self.pools[pool_index].copy()
        if pool.remove_connection(conn.id):
            self.metrics.closed += 1
        else:
            self.metrics.errors += 1
        self.pools[pool_index] = pool.copy()

    def cleanup_idle(mut self, now_ms: Int) -> Int:
        """Remove idle connections exceeding timeout (Requirement 1.5)."""
        var removed = 0
        for i in range(len(self.pools)):
            var pool = self.pools[i].copy()
            var pool_removed = pool.cleanup_idle(now_ms, self.config.idle_timeout_ms)
            removed += pool_removed
            self.metrics.closed += pool_removed
            self.pools[i] = pool.copy()
        return removed

    def stats(self) -> ConnectionMetrics:
        """Get connection pool metrics (Requirement 1.7)."""
        return self.metrics.copy()

    def shutdown(mut self):
        """Gracefully close all connections and clear all pools."""
        for i in range(len(self.pools)):
            var pool = self.pools[i].copy()
            # Close all idle connections
            for _ in range(len(pool.idle_connections)):
                self.metrics.closed += 1
            # Close all active connections
            for _ in range(len(pool.active_connections)):
                self.metrics.closed += 1
        # Clear all pools
        self.pools = List[HostPool]()


from std.bit import count_trailing_zeros
from std.collections import Array
from sweet.client.types import GenerationalHandle


struct SingleFlight(Movable):
    var deadlines: Array[UInt64, 64]
    var waiters: UInt64

    def __init__(out self):
        self.deadlines = Array[UInt64, 64](fill=0)
        self.waiters = 0

    def join(mut self, waiter: Int, deadline: UInt64) -> Bool:
        if not 0 <= waiter < 64 or deadline == 0 or self.deadlines[waiter] != 0:
            return False
        self.deadlines[waiter] = deadline
        self.waiters |= UInt64(1) << UInt64(waiter)
        return True

    def cancel(mut self, waiter: Int) -> Bool:
        """Only a transition to empty aborts the shared operation."""
        if not 0 <= waiter < 64 or self.deadlines[waiter] == 0:
            return False
        self.deadlines[waiter] = 0
        self.waiters &= ~(UInt64(1) << UInt64(waiter))
        return self.waiters == 0

    def deadline(self) -> UInt64:
        var pending = self.waiters
        var result = ~UInt64(0)
        while pending != 0:
            result = min(result, self.deadlines[Int(count_trailing_zeros(pending))])
            pending &= pending - 1
        return result


comptime PendingDial = SingleFlight


struct OriginPool(Movable):
    var idle_bitmask: UInt64
    var available_bitmask: UInt64
    var limit: Int
    var outstanding: Array[UInt32, 64]
    var capacity: Array[UInt32, 64]
    var generation: Array[UInt32, 64]
    var dial: PendingDial

    def __init__(out self, limit: Int = 20):
        self.idle_bitmask = 0
        self.available_bitmask = 0
        self.limit = limit if 1 <= limit <= 64 else 0
        self.outstanding = Array[UInt32, 64](fill=0)
        self.capacity = Array[UInt32, 64](fill=0)
        self.generation = Array[UInt32, 64](fill=1)
        self.dial = PendingDial()

    def install(mut self, i: Int, streams: UInt32 = 1) -> Bool:
        if (not 0 <= i < self.limit or streams == 0 or self.capacity[i] != 0
            or self.generation[i] == 0xFFFFFFFF):
            return False
        self.capacity[i] = streams
        self.idle_bitmask |= UInt64(1) << UInt64(i)
        self.available_bitmask |= UInt64(1) << UInt64(i)
        return True

    def acquire(mut self, op: UInt8) -> GenerationalHandle:
        var i = -1
        if self.idle_bitmask != 0:
            i = Int(count_trailing_zeros(self.idle_bitmask))
        else:
            var bits = self.available_bitmask
            while bits != 0:
                var j = Int(count_trailing_zeros(bits))
                if i < 0 or self.outstanding[j] < self.outstanding[i]:
                    i = j
                bits &= bits - 1
        if i < 0:
            return GenerationalHandle(0)
        var bit = UInt64(1) << UInt64(i)
        self.idle_bitmask &= ~bit
        self.outstanding[i] += 1
        if self.outstanding[i] == self.capacity[i]:
            self.available_bitmask &= ~bit
        return GenerationalHandle.pack(op, self.generation[i], UInt32(i))

    def release(mut self, handle: GenerationalHandle, retire: Bool = False) -> Bool:
        var i = Int(handle.slab_index())
        if (i >= self.limit or self.generation[i] != handle.generation()
            or self.outstanding[i] == 0):
            return False
        var bit = UInt64(1) << UInt64(i)
        if retire:
            self.available_bitmask &= ~bit
            self.idle_bitmask &= ~bit
            self.capacity[i] = 0
            self.outstanding[i] = 0
            self.generation[i] += 1
        else:
            self.outstanding[i] -= 1
            self.available_bitmask |= bit
            if self.outstanding[i] == 0:
                self.idle_bitmask |= bit
        return True
