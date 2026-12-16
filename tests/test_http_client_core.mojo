from std.testing import assert_equal, assert_true, assert_false
from sweet.client.config import BinaryIP, CIDR, EgressPolicy, validate_egress_ip
from sweet.client.types import GenerationalHandle, BodyLease
from sweet.client.pool import OriginPool, SingleFlight
from sweet.client.protocol import ResponseFraming, redirect_headers


def test_egress() raises:
    var policy = EgressPolicy.PublicOnly()
    var blocked: List[UInt32] = [
        0,
        0x7F000001,
        0x0A000001,
        0xAC100001,
        0xC0A80101,
        0xA9FEA9FE,
        0x64400000,
        0x647FFFFF,
        0xE0000001,
        0xFFFFFFFF,
    ]
    for ip in blocked:
        assert_false(validate_egress_ip(BinaryIP.ipv4(ip), policy))
        assert_false(
            validate_egress_ip(
                BinaryIP(0, 0xFFFF00000000 | UInt64(ip), True), policy
            )
        )
        assert_false(
            validate_egress_ip(
                BinaryIP(0x0064FF9B00000000, UInt64(ip), True), policy
            )
        )
    var v6: List[BinaryIP] = [
        BinaryIP(0, 1, True),
        BinaryIP(0xFD000EC200000000, 0x254, True),
        BinaryIP(0x2002A9FEA9FE0000, 1, True),
        BinaryIP(0x2001000001020304, 0x807FFFFE, True),
        BinaryIP(0xFE80000000000000, 2, True),
    ]
    for ip in v6:
        assert_false(validate_egress_ip(ip, policy))
    assert_true(validate_egress_ip(BinaryIP.ipv4(0x5DB8D822), policy))
    assert_true(
        validate_egress_ip(BinaryIP(0x2606280002200001, 1, True), policy)
    )
    var internal = EgressPolicy.AllowInternal(
        [CIDR(BinaryIP.ipv4(0x0A010000), 16), CIDR(v6[1], 128)]
    )
    assert_true(validate_egress_ip(BinaryIP.ipv4(0x0A01FFFF), internal))
    assert_false(validate_egress_ip(BinaryIP.ipv4(0x0A020000), internal))
    assert_true(validate_egress_ip(v6[1], internal))
    assert_false(validate_egress_ip(v6[0], internal))


def test_pool() raises:
    var h = GenerationalHandle.pack(0xAB, 0x12345678, 0xFEDCBA)
    assert_equal(h.bits, UInt64(0xAB12345678FEDCBA))
    assert_equal(h.operation(), UInt8(0xAB))
    assert_equal(GenerationalHandle.pack(1, 0, 2).bits, UInt64(0))
    assert_equal(GenerationalHandle.pack(1, 1, 0x1000000).bits, UInt64(0))
    var p = OriginPool(64)
    assert_false(p.install(64))
    assert_true(p.install(63, 3))
    assert_true(p.install(2))
    var first = p.acquire(1)
    assert_equal(first.slab_index(), UInt32(2))
    assert_equal(p.available_bitmask, UInt64(1) << 63)
    var second = p.acquire(2)
    assert_equal(p.idle_bitmask, UInt64(0))
    assert_equal(p.acquire(3).slab_index(), UInt32(63))
    assert_true(p.install(4, 2))
    assert_equal(p.acquire(4).slab_index(), UInt32(4))
    assert_equal(p.acquire(5).slab_index(), UInt32(4))
    assert_equal(p.acquire(6).slab_index(), UInt32(63))
    assert_equal(p.acquire(7).bits, UInt64(0))
    assert_true(p.release(second))
    assert_equal(p.available_bitmask, UInt64(1) << 63)
    assert_true(p.release(first, True))
    assert_true(p.install(2))
    _ = p.acquire(1)
    assert_false(p.release(first))
    p.generation[1] = 0xFFFFFFFE
    assert_true(p.install(1))
    var last = p.acquire(1)
    assert_true(p.release(last, True))
    assert_false(p.install(1))
    assert_true(p.dial.join(1, 40))
    assert_true(p.dial.join(2, 80))
    assert_false(p.dial.join(1, 30))
    assert_false(p.dial.cancel(1))
    assert_equal(p.dial.deadline(), UInt64(80))
    assert_true(p.dial.cancel(2))
    assert_false(p.dial.cancel(2))
    var flight = SingleFlight()
    assert_true(flight.join(0, 200))
    assert_true(flight.join(63, 50))
    assert_equal(flight.deadline(), UInt64(50))


def test_lease() raises:
    var handle = GenerationalHandle.pack(1, 2, 3)
    var lease = BodyLease.open(
        handle, 2, 3, 4, 5, 0, max_decompressed_bytes=1024
    )
    var exact = BodyLease.open(handle, 2, 3, 4, 5, 0)
    assert_equal(exact.discard(65536), UInt32(BodyLease.DRAIN))
    assert_equal(exact.read(handle.bits, 2, 3, 4, 5, 0, 1), 316)
    assert_equal(lease.read(handle.bits, 2, 3, 5, 5, 0, 1), 316)
    assert_equal(lease.read(handle.bits, 2, 3, 4, 6, 0, 1), 316)
    assert_equal(lease.read(handle.bits, 2, 3, 4, 5, 0, 1024), 0)
    assert_equal(lease.read(handle.bits, 2, 3, 4, 5, 0, 1), 319)
    assert_equal(lease.decompressed_bytes, UInt64(1024))
    var h1 = BodyLease(1, 2, 3, 4, 5, 0, 0, 0, 1024, 0)
    assert_equal(h1.discard(65537), UInt32(BodyLease.RETIRE))
    assert_equal(h1.discard(0), UInt32(BodyLease.RETIRE))
    var h2 = BodyLease(1, 2, 3, 4, 5, 1, 0, 0, 1024, 0)
    assert_equal(h2.discard(65537), UInt32(BodyLease.RESET_STREAM))


def test_framing() raises:
    var ok = String("HTTP/1.1 200 OK\r\n")
    var no_body: List[String] = ["200 OK", "204 No Content", "304 Not Modified"]
    for status in no_body:
        var parser = ResponseFraming("HEAD" if status == "200 OK" else "GET")
        var wire = (
            "HTTP/1.1 " + status + "\r\nContent-Length: 123456789\r\n\r\n"
        )
        for i in range(wire.byte_length()):
            _ = parser.feed(wire.as_bytes()[i : i + 1])
        assert_true(parser.complete)
        assert_equal(parser.body_length, 0)
    var interim = String("HTTP/1.1 103 Early Hints\r\n\r\n")
    var valid = interim * 4 + ok + "Content-Length: 3\r\n\r\nabc"
    var p = ResponseFraming()
    assert_equal(p.feed(valid.as_bytes()), valid.byte_length() - 3)
    assert_equal(p.body_length, 3)
    assert_true(p.complete)
    var invalid: List[String] = [
        "HTTP/1.1 101 Switching Protocols\r\n\r\n",
        interim * 5 + ok + "\r\n",
        "HTTP/1.1 200 OK\n\n",
        ok + "X: one\r\n two\r\n\r\n",
        ok + "X : one\r\n\r\n",
        ok + "Content-Length: 1\r\nTransfer-Encoding: chunked\r\n\r\n",
        ok + "Content-Length: +1\r\n\r\n",
        ok + "Content-Length: 1\r\nContent-Length: 1\r\n\r\n",
        ok + "Transfer-Encoding: chunked, gzip\r\n\r\n",
    ]
    for bad in invalid:
        var parser = ResponseFraming()
        _ = parser.feed(bad.as_bytes())
        assert_equal(parser.error, 316)
    var large = (
        ok + "X: " + String("a") * (16384 - ok.byte_length() - 7) + "\r\n\r\n"
    )
    var exact = ResponseFraming()
    _ = exact.feed(large.as_bytes())
    assert_true(exact.complete)
    var cumulative = ResponseFraming()
    _ = cumulative.feed(interim.as_bytes())
    _ = cumulative.feed(large.as_bytes())
    assert_equal(cumulative.error, 316)
    var tunnel = String("HTTP/1.1 200 Connection Established\r\n")
    var proxy = ResponseFraming("CONNECT")
    _ = proxy.feed((tunnel + "\r\n").as_bytes())
    assert_true(proxy.complete)
    var attacks: List[String] = [
        tunnel + "Content-Length: 0\r\n\r\n",
        tunnel + "\r\nx",
        tunnel + "Transfer-Encoding: chunked\r\n\r\n",
        "HTTP/1.1 407 Failed\r\n\r\n",
    ]
    for attack in attacks:
        var parser = ResponseFraming("CONNECT")
        _ = parser.feed(attack.as_bytes())
        assert_equal(parser.error, 324)
        assert_false(parser.complete)
    var headers = Dict[String, String]()
    headers["Authorization"] = "secret"
    headers["COOKIE"] = "secret"
    headers["proxy-Authorization"] = "secret"
    headers["Accept"] = "text/plain"
    assert_equal(redirect_headers(headers, False, True, True), 0)
    assert_equal(len(headers), 4)
    assert_equal(redirect_headers(headers, True, True, True), 0)
    assert_equal(len(headers), 1)
    assert_true("Accept" in headers)
    assert_equal(redirect_headers(headers, True, True, False), 320)


def main() raises:
    test_egress()
    test_pool()
    test_lease()
    test_framing()
    print("HTTP client core passed")
