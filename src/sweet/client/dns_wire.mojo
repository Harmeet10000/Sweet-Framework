"""Bounded DNS exchanges with one configured recursive IPv4 peer."""
from sweet.core.error import Error
from sweet.platform.linux import query_id
from sweet.reactor.outbound import Channel


def put16(mut data: List[UInt8], n: Int):
    data.append(UInt8(n >> 8))
    data.append(UInt8(n & 255))


def u16(data: List[UInt8], pos: Int) raises Error -> Int:
    if pos < 0 or pos + 2 > len(data):
        raise Error("Incomplete DNS field")
    return (Int(data[pos]) << 8) | Int(data[pos + 1])


def label_char(c: Int) -> Bool:
    return c == 45 or 48 <= c <= 57 or 65 <= c <= 90 or 97 <= c <= 122


def question(name: String, id: Int, kind: Int) raises Error -> List[UInt8]:
    if name.byte_length() > 253 or (kind != 1 and kind != 28):
        raise Error("Invalid DNS question")
    var data = List[UInt8]()
    put16(data, id)
    put16(data, 256)
    put16(data, 1)
    for _ in range(3):
        put16(data, 0)
    for label in name.split("."):
        if (
            not 1 <= label.byte_length() <= 63
            or label.startswith("-")
            or label.endswith("-")
        ):
            raise Error("Invalid hostname")
        data.append(UInt8(label.byte_length()))
        for c in label.as_bytes():
            if not label_char(Int(c)):
                raise Error("Non-ASCII hostname or invalid character")
            data.append(c)
    data.append(0)
    put16(data, kind)
    put16(data, 1)
    return data^


def read_name(data: List[UInt8], mut pos: Int) raises Error -> String:
    var cursor = pos
    var resume = -1
    var hops = 0
    var result = List[UInt8]()
    while cursor < len(data):
        var size = Int(data[cursor])
        if size == 0:
            pos = cursor + 1 if resume < 0 else resume
            try:
                return String(from_utf8=result).lower()
            except:
                raise Error("Invalid DNS name")
        if size >= 192:
            var target = u16(data, cursor) & 16383
            if target < 12 or target >= cursor or hops >= 16:
                raise Error("Invalid DNS pointer")
            if resume < 0:
                resume = cursor + 2
            hops += 1
            cursor = target
            continue
        cursor += 1
        if len(result):
            result.append(46)
        if size > 63 or cursor + size > len(data) or len(result) + size > 253:
            raise Error("Invalid DNS label")
        for i in range(size):
            var c = data[cursor + i]
            if not label_char(Int(c)):
                raise Error("Invalid DNS label character")
            result.append(c)
        cursor += size
    raise Error("Truncated DNS name")


@fieldwise_init
struct Answer(Movable):
    var addresses: List[String]
    var ttl: Int
    var negative: Bool


def check_question(
    data: List[UInt8], name: String, id: Int, kind: Int
) raises Error -> Int:
    var flags = u16(data, 2)
    if u16(data, 0) != id or (flags & 0xF840) != 0x8000 or u16(data, 4) != 1:
        raise Error("Unrelated DNS packet")
    var pos = 12
    var echoed = read_name(data, pos)
    if echoed != name or u16(data, pos) != kind or u16(data, pos + 2) != 1:
        raise Error("DNS question mismatch")
    return pos + 4


def parse_answers(
    data: List[UInt8], name: String, id: Int, kind: Int
) raises Error -> Answer:
    var pos = check_question(data, name, id, kind)
    var flags = u16(data, 2)
    var count = u16(data, 6)
    if (flags & 512) != 0 or count > 128:
        raise Error("Truncated or oversized DNS answer")
    if (flags & 15) == 3:
        return Answer(List[String](), 0, True)
    if (flags & 15) != 0:
        raise Error("Recursive resolver failed")
    var ttl = 2147483647
    var aliases = Dict[String, String]()
    var owners = List[String]()
    var values = List[String]()
    for _ in range(count):
        var owner = read_name(data, pos)
        var tag = u16(data, pos)
        var cls = u16(data, pos + 2)
        var lifetime = (u16(data, pos + 4) << 16) | u16(data, pos + 6)
        var size = u16(data, pos + 8)
        pos += 10
        if pos + size > len(data):
            raise Error("Incomplete DNS record")
        if cls == 1 and (tag == 5 or tag == kind):
            ttl = min(ttl, lifetime if lifetime <= 2147483647 else 0)
            if tag == 5:
                var next = pos
                var alias = read_name(data, next)
                if next != pos + size or owner in aliases:
                    raise Error("Invalid CNAME")
                aliases[owner] = alias
            elif kind == 1 and size == 4:
                owners.append(owner)
                values.append(
                    String(data[pos])
                    + "."
                    + String(data[pos + 1])
                    + "."
                    + String(data[pos + 2])
                    + "."
                    + String(data[pos + 3])
                )
            elif kind == 28 and size == 16:
                var groups = List[String]()
                comptime HEX = "0123456789abcdef"
                for j in range(8):
                    var word = u16(data, pos + 2 * j)
                    var group = ""
                    for k in range(4):
                        group += String(
                            chr(
                                Int(HEX.as_bytes()[(word >> (12 - 4 * k)) & 15])
                            )
                        )
                    groups.append(group)
                owners.append(owner)
                values.append(":".join(groups))
            else:
                raise Error("Invalid address length")
        pos += size
    var canonical = name
    for _ in range(8):
        var alias = aliases.get(canonical)
        if alias is None:
            break
        canonical = alias.value()
    if canonical in aliases:
        raise Error("CNAME traversal limit")
    var result = List[String]()
    for i in range(len(owners)):
        if owners[i] == canonical:
            result.append(values[i])
    return Answer(result^, ttl, False)


def lookup(
    peer: String, port: Int, name: String, kind: Int, deadline: Int
) raises Error -> Answer:
    var id = query_id()
    var query = question(name, id, kind)
    # A connected UDP socket restricts incoming datagrams to the chosen peer.
    var udp = Channel(peer, port, deadline, True)
    udp.write(Span(query), deadline)
    for _ in range(8):
        var packet = List[UInt8](length=4097, fill=0)
        var n = udp.read(packet, deadline)
        if n < 12 or n > 4096 or u16(packet, 0) != id:
            continue
        var data = List[UInt8](capacity=n)
        for j in range(n):
            data.append(packet[j])
        try:
            _ = check_question(data, name, id, kind)
        except:
            continue
        if (u16(data, 2) & 512) != 0:
            var tcp = Channel(peer, port, deadline)
            var prefix = List[UInt8]()
            put16(prefix, len(query))
            tcp.write(Span(prefix), deadline)
            tcp.write(Span(query), deadline)
            var length = u16(tcp.exact(2, deadline), 0)
            if length > 16384:
                raise Error("DNS TCP budget exceeded")
            data = tcp.exact(length, deadline)
        return parse_answers(data, name, id, kind)
    raise Error("No matching DNS response")
