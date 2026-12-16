# Core types for HTTP client

struct Protocol(Copyable):
    """HTTP protocol version."""
    var value: String
    
    def __init__(out self, value: String):
        self.value = value
    
    def __eq__(self, other: Protocol) -> Bool:
        return self.value == other.value
    
    def __ne__(self, other: Protocol) -> Bool:
        return self.value != other.value
    
    def __str__(self) -> String:
        return self.value

# Protocol constants
comptime HTTP_1_1 = Protocol("HTTP/1.1")
comptime HTTP_2 = Protocol("HTTP/2")


struct HTTPMethod(Copyable):
    """HTTP request methods."""
    var value: String
    
    def __init__(out self, value: String):
        self.value = value
    
    def __eq__(self, other: HTTPMethod) -> Bool:
        return self.value == other.value
    
    def __ne__(self, other: HTTPMethod) -> Bool:
        return self.value != other.value
    
    def __str__(self) -> String:
        return self.value
    
    def is_idempotent(self) -> Bool:
        """Check if this HTTP method is idempotent."""
        return self.value == "GET" or self.value == "PUT" or self.value == "DELETE" or self.value == "HEAD" or self.value == "OPTIONS"

# HTTP Method constants
comptime GET = HTTPMethod("GET")
comptime POST = HTTPMethod("POST")
comptime PUT = HTTPMethod("PUT")
comptime DELETE = HTTPMethod("DELETE")
comptime PATCH = HTTPMethod("PATCH")
comptime HEAD = HTTPMethod("HEAD")
comptime OPTIONS = HTTPMethod("OPTIONS")


struct ConnectionState(Copyable):
    """Connection lifecycle state."""
    var value: Int
    
    def __init__(out self, value: Int):
        self.value = value
    
    def __eq__(self, other: ConnectionState) -> Bool:
        return self.value == other.value
    
    def __ne__(self, other: ConnectionState) -> Bool:
        return self.value != other.value
    
    def __str__(self) -> String:
        if self.value == 0:
            return "IDLE"
        elif self.value == 1:
            return "ACTIVE"
        elif self.value == 2:
            return "CLOSING"
        else:
            return "CLOSED"

# Constants for ConnectionState
comptime IDLE_STATE = ConnectionState(0)
comptime ACTIVE_STATE = ConnectionState(1)
comptime CLOSING_STATE = ConnectionState(2)
comptime CLOSED_STATE = ConnectionState(3)


@fieldwise_init
struct GenerationalHandle(Copyable, ImplicitlyCopyable):
    var bits: UInt64

    @staticmethod
    def pack(op: UInt8, gen: UInt32, slab: UInt32) -> Self:
        if gen == 0 or gen == 0xFFFFFFFF or slab > 0xFFFFFF:
            return Self(0)
        return Self((UInt64(op) << 56) | (UInt64(gen) << 24) | UInt64(slab))

    def generation(self) -> UInt32:
        return UInt32(self.bits >> 24)

    def operation(self) -> UInt8:
        return UInt8(self.bits >> 56)

    def slab_index(self) -> UInt32:
        return UInt32(self.bits & 0xFFFFFF)


@fieldwise_init
struct BodyLease(Movable):
    """Single-consumer token. The owner supplies current RX identity on read."""
    var conn_handle: UInt64
    var rx_slot: UInt32
    var rx_gen: UInt32
    var slab_epoch: UInt64
    var consumer_gen: UInt32
    var stream_id: UInt32
    var flags: UInt32
    var pad: UInt32
    var remaining_budget_bytes: UInt64
    var decompressed_bytes: UInt64

    comptime OPEN = 0
    comptime DRAIN = 1
    comptime RETIRE = 2
    comptime RESET_STREAM = 3

    @staticmethod
    def open(conn: GenerationalHandle, rx_slot: UInt32, rx_gen: UInt32,
             slab_epoch: UInt64, consumer_gen: UInt32, stream_id: UInt32,
             max_decompressed_bytes: UInt64 = 16777216) -> Self:
        return Self(conn.bits, rx_slot, rx_gen, slab_epoch, consumer_gen,
                    stream_id, 0, 0, max_decompressed_bytes, 0)

    def read(mut self, conn: UInt64, slot: UInt32, gen: UInt32, epoch: UInt64,
             consumer: UInt32, stream: UInt32, count: UInt64) -> Int:
        if (self.flags != Self.OPEN or self.conn_handle != conn or self.rx_slot != slot
            or self.rx_gen != gen or self.slab_epoch != epoch
            or self.consumer_gen != consumer or self.stream_id != stream):
            return 316
        if count > self.remaining_budget_bytes or count > ~self.decompressed_bytes:
            self.flags = Self.RETIRE if stream == 0 else Self.RESET_STREAM
            return 319
        self.remaining_budget_bytes -= count
        self.decompressed_bytes += count
        return 0

    def discard(mut self, remaining: UInt64, discard_drain_max_bytes: UInt64 = 65536) -> UInt32:
        if self.flags == Self.OPEN:
            self.flags = Self.DRAIN
            if remaining > discard_drain_max_bytes:
                self.flags = Self.RETIRE if self.stream_id == 0 else Self.RESET_STREAM
        return self.flags
