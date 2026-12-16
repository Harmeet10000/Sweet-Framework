"""Bounded PostgreSQL v3 exchange for a trusted loopback peer.

The legacy loopback adapter owns a new connection. Require AuthenticationOk without a password.
Use unnamed statements and text parameters. Never retry an uncertain write.
"""
from std.bit import count_trailing_zeros
from std.collections import Array, Optional, Span
from sweet.core.error import Error
from sweet.reactor.outbound import Channel
from sweet.platform.linux import now_ms

comptime LIMIT = 1048576


def put(mut buf: List[UInt8], n: Int, width: Int = 4):
    for i in range(width):
        buf.append(UInt8((n >> (8 * (width - i - 1))) & 255))


def number(buf: List[UInt8], offset: Int, width: Int = 4) raises Error -> Int:
    if offset < 0 or offset + width > len(buf):
        raise Error("Incomplete PostgreSQL integer")
    var result = 0
    for i in range(width):
        result = (result << 8) | Int(buf[offset + i])
    return result


def text(
    mut buf: List[UInt8], value: StringSlice, terminated: Bool = True
) raises Error:
    if value.byte_length() + len(buf) + 1 > LIMIT:
        raise Error("PostgreSQL payload budget exceeded")
    for byte in value.as_bytes():
        if byte == 0:
            raise Error("Embedded NUL in PostgreSQL text")
        buf.append(byte)
    if terminated:
        buf.append(0)


def _begin_msg(mut buf: List[UInt8], tag: Int) -> Int:
    if tag:
        buf.append(UInt8(tag))
    var offset = len(buf)
    put(buf, 0)
    return offset


def _patch32(mut buf: List[UInt8], offset: Int):
    var size = len(buf) - offset
    for i in range(4):
        buf[offset + i] = UInt8((size >> (24 - 8 * i)) & 255)


def _room(buf: List[UInt8], size: Int) raises Error:
    if size > min(LIMIT, buf.capacity()) - len(buf):
        raise Error("PostgreSQL message budget exceeded")


def write_startup(
    mut buf: List[UInt8], user: StringSlice, database: StringSlice
) raises Error:
    if (
        not 1 <= user.byte_length() <= 63
        or not 1 <= database.byte_length() <= 63
    ):
        raise Error("Invalid user or database name")
    _room(buf, 46 + user.byte_length() + database.byte_length())
    var start = _begin_msg(buf, 0)
    put(buf, 196608)
    text(buf, "user")
    text(buf, user)
    text(buf, "database")
    text(buf, database)
    text(buf, "client_encoding")
    text(buf, "UTF8")
    buf.append(0)
    _patch32(buf, start)


def startup(
    user: StringSlice, database: StringSlice
) raises Error -> List[UInt8]:
    var buf = List[UInt8](capacity=192)
    write_startup(buf, user, database)
    return buf^


def write_parse(
    mut buf: List[UInt8], name: StringSlice, sql: StringSlice
) raises Error:
    if sql == "":
        raise Error("Empty statement")
    _room(buf, 9 + name.byte_length() + sql.byte_length())
    var start = _begin_msg(buf, 80)
    text(buf, name)
    text(buf, sql)
    put(buf, 0, 2)  # Infer OIDs from SQL.
    _patch32(buf, start)


def write_bind(
    mut buf: List[UInt8],
    portal: StringSlice,
    name: StringSlice,
    params: List[List[UInt8]],
) raises Error:
    """Each value is already in its PostgreSQL type's network representation."""
    if len(params) > 256:
        raise Error("Too many PostgreSQL parameters")
    _room(buf, 17 + portal.byte_length() + name.byte_length())
    var start = _begin_msg(buf, 66)
    text(buf, portal)
    text(buf, name)
    put(buf, 1, 2)
    put(buf, 1, 2)
    put(buf, len(params), 2)
    for value in params:
        _room(buf, 4 + len(value) + 4)
        put(buf, len(value))
        for byte in value:
            buf.append(byte)
    put(buf, 1, 2)
    put(buf, 1, 2)
    _patch32(buf, start)


def _target(
    mut buf: List[UInt8], tag: Int, name: StringSlice, portal: Bool
) raises Error:
    _room(buf, 7 + name.byte_length())
    var start = _begin_msg(buf, tag)
    buf.append(UInt8(80 if portal else 83))
    text(buf, name)
    _patch32(buf, start)


def write_describe(
    mut buf: List[UInt8], name: StringSlice, portal: Bool = True
) raises Error:
    _target(buf, 68, name, portal)


def write_close(
    mut buf: List[UInt8], name: StringSlice, portal: Bool = True
) raises Error:
    _target(buf, 67, name, portal)


def write_execute(
    mut buf: List[UInt8], portal: StringSlice, rows: Int = 0
) raises Error:
    if not 0 <= rows <= 0x7FFFFFFF:
        raise Error("Invalid row limit")
    _room(buf, 10 + portal.byte_length())
    var start = _begin_msg(buf, 69)
    text(buf, portal)
    put(buf, rows)
    _patch32(buf, start)


def write_sync(mut buf: List[UInt8]) raises Error:
    _room(buf, 5)
    var start = _begin_msg(buf, 83)
    _patch32(buf, start)


def encode(sql: String, params: List[String]) raises Error -> List[UInt8]:
    """Preserve the trusted loopback client's text formats and response phases.
    """
    if len(params) > 256:
        raise Error("Too many parameters")
    var size = 37 + sql.byte_length()
    for value in params:
        size += 4 + value.byte_length()
    var packet = List[UInt8](capacity=min(size, LIMIT))
    _room(packet, size)
    write_parse(packet, "", sql)
    var start = _begin_msg(packet, 66)
    put(packet, 0)
    put(packet, len(params), 2)
    for value in params:
        put(packet, value.byte_length())
        text(packet, value, False)
    put(packet, 0, 2)
    _patch32(packet, start)
    write_execute(packet, "")
    write_sync(packet)
    return packet^


comptime Row = List[Optional[String]]


def decode_row(buf: List[UInt8]) raises Error -> Row:
    var fields = number(buf, 0, 2)
    if fields > 256:
        raise Error("Too many columns")
    var pos = 2
    var row = Row()
    for _ in range(fields):
        var n = number(buf, pos)
        pos += 4
        if n == 0xFFFFFFFF:
            row.append(None)
            continue
        if pos + n > len(buf):
            raise Error("Invalid PostgreSQL column length")
        var bytes = List[UInt8](capacity=n)
        for j in range(n):
            bytes.append(buf[pos + j])
        try:
            row.append(Optional(String(from_utf8=bytes)))
        except:
            raise Error("Invalid PostgreSQL text")
        pos += n
    if pos != len(buf):
        raise Error("Unexpected bytes after row")
    return row^


def query_trusted_loopback(
    port: Int,
    user: String,
    database: String,
    sql: String,
    params: List[String],
    timeout_ms: Int = 5000,
) raises Error -> List[Row]:
    """Execute one parameterized statement. An I/O error may leave commit unknown.
    """
    if not 1 <= timeout_ms <= 2147483647 or not 1 <= port <= 65535:
        raise Error("Invalid PostgreSQL timeout or port")
    var deadline = now_ms() + timeout_ms
    var hello = startup(user, database)
    var request = encode(sql, params)
    var socket = Channel("127.0.0.1", port, deadline)
    socket.write(Span(hello), deadline)
    var remaining = LIMIT
    var rows = List[Row]()
    var phase = 0
    for _ in range(4096):
        var header = socket.exact(5, deadline)
        var tag = Int(header[0])
        var size = number(header, 1) - 4
        remaining -= size + 5
        if size < 0 or remaining < 0:
            raise Error("PostgreSQL result budget exceeded")
        var data = socket.exact(size, deadline)
        if tag == 69:
            raise Error("PostgreSQL returned ErrorResponse")
        if tag == 78 or tag == 83 or (tag == 75 and phase == 1):
            continue  # Notice, ParameterStatus, BackendKeyData
        if tag == 82 and phase == 0:
            if size != 4 or number(data, 0) != 0:
                raise Error(
                    "SW302 unsupported_capability postgres.authentication on"
                    " linux-64. No credentials sent"
                )
            phase = 1
        elif tag == 90 and size == 1 and data[0] == 73:
            if phase == 1:
                socket.write(Span(request), deadline)
                phase = 2
            elif phase == 5:
                return rows^
            else:
                raise Error("Unexpected ReadyForQuery")
        elif tag == 49 and phase == 2 and size == 0:
            phase = 3
        elif tag == 50 and phase == 3 and size == 0:
            phase = 4
        elif tag == 68 and phase == 4 and len(rows) < 1024:
            rows.append(decode_row(data))
        elif tag == 67 and phase == 4 and size > 0 and data[size - 1] == 0:
            phase = 5
        else:
            raise Error("Unsupported PostgreSQL response or sequence")
    raise Error("PostgreSQL frame count exceeded")


struct IdRing:
    """Positive request IDs. Zero denotes empty."""

    var slots: List[Int]
    var head: Int
    var count: Int

    def __init__(out self, capacity: Int):
        self.slots = List[Int](length=max(0, capacity), fill=0)
        self.head = 0
        self.count = 0

    def push(mut self, request: Int) -> Bool:
        if request <= 0 or self.count == len(self.slots):
            return False
        self.slots[(self.head + self.count) % len(self.slots)] = request
        self.count += 1
        return True

    def front(self) -> Int:
        return self.slots[self.head] if self.count else 0

    def pop(mut self) -> Int:
        var request = self.front()
        if request:
            self.head = (self.head + 1) % len(self.slots)
            self.count -= 1
        return request


struct PgPipeline:
    """One connection. Discard this state with the socket on transport failure.
    """

    var pending: IdRing
    var sent: IdRing
    var active: IdRing
    var submittedNamedStatements: Dict[String, String]
    var owners: Dict[Int, String]
    var last_id: Int

    def __init__(out self, capacity: Int):
        self.pending = IdRing(capacity)
        self.sent = IdRing(capacity)
        self.active = IdRing(capacity)
        self.submittedNamedStatements = Dict[String, String]()
        self.owners = Dict[Int, String]()
        self.last_id = 0

    def submit(
        mut self,
        mut buf: List[UInt8],
        request: Int,
        name: String,
        sql: String,
        params: List[List[UInt8]],
    ) raises Error:
        """Append one atomic Sync unit. Request IDs increase per connection."""
        if request <= self.last_id or self.pending.count == len(
            self.pending.slots
        ):
            raise Error("Invalid or full PostgreSQL pipeline")
        var parse = name == "" or name not in self.submittedNamedStatements
        if not parse and self.submittedNamedStatements.get(name, "") != sql:
            raise Error("Statement name reused for different SQL")
        if (
            parse
            and name != ""
            and len(self.submittedNamedStatements) >= len(self.pending.slots)
        ):
            raise Error("Named statement capacity reached")
        var offset = len(buf)
        try:
            if parse:
                write_parse(buf, name, sql)
            write_bind(buf, "", name, params)
            write_describe(buf, "")
            write_execute(buf, "")
            write_sync(buf)
        except e:
            buf.resize(offset, 0)
            raise e^
        if parse and name != "":
            self.submittedNamedStatements[name] = sql
            self.owners[request] = name
        self.last_id = request
        _ = self.pending.push(request)

    def statement_closed(mut self, name: String) raises -> Bool:
        """Invalidate after CloseComplete at a drained pipeline boundary."""
        if self.pending.count or self.sent.count or self.active.count:
            return False
        if name not in self.submittedNamedStatements:
            return False
        _ = self.submittedNamedStatements.pop(name)
        return True

    def sent_unit(mut self) -> Bool:
        """Advance only after writing through Sync."""
        if not self.sent.push(self.pending.front()):
            return False
        _ = self.pending.pop()
        return True

    def activate(mut self) -> Bool:
        if not self.active.push(self.sent.front()):
            return False
        _ = self.sent.pop()
        return True

    def ready(mut self, parsed: Bool) raises -> Int:
        """Consume one ReadyForQuery. ParseComplete survives later Bind errors.
        """
        var request = self.active.pop()
        if request in self.owners:
            var name = self.owners.pop(request)
            if not parsed:
                _ = self.submittedNamedStatements.pop(name)
        return request


@fieldwise_init
struct PgLease(Copyable, Movable):
    var slot: Int
    var lease_id: Int


struct PgPoolLedger:
    """Core-local. Caller closes retired sockets and injects monotonic milliseconds.
    """

    var limit: Int
    var open: Int
    var idle: Int
    var leased: Int
    var idle_bitmask: UInt64
    var lease_ids: Array[Int, 64]
    var born: Array[Int, 64]
    var returned: Array[Int, 64]
    var slot_broken: Array[Bool, 64]
    var last_id: Int
    var idle_timeout_ms: Int
    var max_lifetime_ms: Int
    var retry_at: Int
    var backoff_ms: Int
    var waiters: IdRing

    def __init__(
        out self,
        limit: Int,
        waiter_capacity: Int,
        idle_timeout_ms: Int = 0,
        max_lifetime_ms: Int = 0,
    ):
        self.limit = min(64, max(0, limit))
        self.open = 0
        self.idle = 0
        self.leased = 0
        self.idle_bitmask = 0
        self.lease_ids = Array[Int, 64](fill=0)
        self.born = Array[Int, 64](fill=0)
        self.returned = Array[Int, 64](fill=0)
        self.slot_broken = Array[Bool, 64](fill=False)
        self.last_id = 0
        self.idle_timeout_ms = idle_timeout_ms
        self.max_lifetime_ms = max_lifetime_ms
        self.retry_at = 0
        self.backoff_ms = 50
        self.waiters = IdRing(waiter_capacity)

    def connect_failed(mut self, now: Int):
        self.retry_at = now + self.backoff_ms
        self.backoff_ms = min(1000, self.backoff_ms * 2)

    def connected(mut self, slot: Int, now: Int) -> Bool:
        if not 0 <= slot < self.limit or now < self.retry_at:
            return False
        var bit = UInt64(1) << UInt64(slot)
        if self.lease_ids[slot] or (self.idle_bitmask & bit) != 0:
            return False
        self.backoff_ms = 50
        self.born[slot] = now
        self.returned[slot] = now
        self.slot_broken[slot] = False
        self.open += 1
        self.idle += 1
        self.idle_bitmask |= bit
        return True

    def _expired(self, slot: Int, now: Int) -> Bool:
        return (
            self.max_lifetime_ms > 0
            and now - self.born[slot] >= self.max_lifetime_ms
        )

    def retire(mut self, now: Int) -> UInt64:
        """Run before dispatch or on timer. Return the mask of sockets to close.
        """
        var remaining = self.idle_bitmask
        var retired = UInt64(0)
        while remaining != 0:
            var slot = Int(count_trailing_zeros(remaining))
            remaining &= remaining - 1
            if self._expired(slot, now) or (
                self.idle_timeout_ms > 0
                and now - self.returned[slot] >= self.idle_timeout_ms
            ):
                retired |= UInt64(1) << UInt64(slot)
                self.idle -= 1
                self.open -= 1
        self.idle_bitmask &= ~retired
        return retired

    def checkout(mut self) -> PgLease:
        if self.idle_bitmask == 0 or self.last_id == 0x7FFFFFFFFFFFFFFF:
            return PgLease(-1, 0)
        var slot = Int(count_trailing_zeros(self.idle_bitmask))
        self.idle_bitmask &= self.idle_bitmask - 1
        self.idle -= 1
        self.leased += 1
        self.last_id += 1
        self.lease_ids[slot] = self.last_id
        return PgLease(slot, self.last_id)

    def _owns(self, lease: PgLease) -> Bool:
        return (
            0 <= lease.slot < self.limit
            and lease.lease_id > 0
            and self.lease_ids[lease.slot] == lease.lease_id
        )

    def poison(mut self, lease: PgLease) -> Bool:
        """Latch cleanup failure (including EAGAIN) until socket replacement."""
        if not self._owns(lease):
            return False
        self.slot_broken[lease.slot] = True
        return True

    def release(mut self, lease: PgLease, now: Int, drained: Bool) -> Bool:
        """False rejects stale leases. On success close if the slot is no longer idle.
        """
        if not self._owns(lease):
            return False
        var slot = lease.slot
        self.lease_ids[slot] = 0
        self.leased -= 1
        if not drained:
            self.slot_broken[slot] = True
        if self.slot_broken[slot] or self._expired(slot, now):
            self.open -= 1
        else:
            self.idle += 1
            self.returned[slot] = now
            self.idle_bitmask |= UInt64(1) << UInt64(slot)
        return True
