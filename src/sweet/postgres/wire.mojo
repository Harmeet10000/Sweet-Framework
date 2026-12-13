"""Bounded PostgreSQL v3 exchange for a trusted loopback peer.

Each call owns a new connection. Require AuthenticationOk without a password.
Use unnamed statements and text parameters. Never retry an uncertain write.
"""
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
    mut buf: List[UInt8], value: String, terminated: Bool = True
) raises Error:
    if value.byte_length() + len(buf) + 1 > LIMIT:
        raise Error("PostgreSQL payload budget exceeded")
    for byte in value.as_bytes():
        if byte == 0:
            raise Error("Embedded NUL in PostgreSQL text")
        buf.append(byte)
    if terminated:
        buf.append(0)


def frame(mut buf: List[UInt8], tag: Int, data: List[UInt8]) raises Error:
    if len(buf) + 5 + len(data) > LIMIT:
        raise Error("PostgreSQL message budget exceeded")
    if tag:
        buf.append(UInt8(tag))
    put(buf, len(data) + 4)
    for c in data:
        buf.append(c)


def startup(user: String, database: String) raises Error -> List[UInt8]:
    if (
        user == ""
        or database == ""
        or user.byte_length() > 63
        or database.byte_length() > 63
    ):
        raise Error("Invalid user or database name")
    var body = List[UInt8]()
    put(body, 196608)
    text(body, "user")
    text(body, user)
    text(body, "database")
    text(body, database)
    text(body, "client_encoding")
    text(body, "UTF8")
    body.append(0)
    var packet = List[UInt8]()
    frame(packet, 0, body)
    return packet^


def encode(sql: String, params: List[String]) raises Error -> List[UInt8]:
    if sql == "" or len(params) > 256:
        raise Error("Expected one statement and at most 256 parameters")
    var packet = List[UInt8]()
    var body = List[UInt8]()
    body.append(0)
    text(body, sql)
    put(body, 0, 2)
    frame(packet, 80, body)  # Parse
    body.clear()
    put(body, 0)  # unnamed portal, unnamed statement, default text format
    put(body, len(params), 2)
    for value in params:
        put(body, value.byte_length())
        text(body, value, False)
    put(body, 0, 2)
    frame(packet, 66, body)  # Bind
    body.clear()
    body.append(0)
    put(body, 0)
    frame(packet, 69, body)  # Execute
    body.clear()
    frame(packet, 83, body)  # Sync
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
