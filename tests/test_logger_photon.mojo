from std.testing import assert_equal, assert_true
from std.atomic import Ordering
from sweet.logging.photon import *
from sweet.logging.serializer import *


def empty_frame(t: Int) raises -> List[UInt8]:
    return CallsiteDescriptor(List[String](), 0).encode(
        0, UInt64(t), BoundContext(), List[String]()
    )


def test_wrap() raises:
    var sites: List[CallsiteDescriptor] = [
        CallsiteDescriptor(List[String](), 0),
        CallsiteDescriptor(["v"], 0),
    ]
    var ring = CoreLogRing(128, 0)
    var collision = empty_frame(0x1FFFFFFFF)
    assert_true(ring.push(collision, 2))
    for cycle in range(12):
        var tail = (cycle % 3 + 1) * 8
        var s = String("x") * (46 - tail)
        var filler = sites[1].encode(1, 7, BoundContext(), [s])
        ring.refresh()
        var old = ring.read_pos.load[ordering=Ordering.ACQUIRE]()
        var failed = False
        try:
            _ = ring.format_next(List[CallsiteDescriptor]())
        except:
            failed = True
        assert_true(failed)
        assert_equal(
            ring.format_next(sites), String('{"tsc_raw":8589934591}\n')
        )
        assert_equal(ring.read_pos.load[ordering=Ordering.ACQUIRE](), old)
        ring.publish()
        assert_true(ring.push(filler, 2))
        ring.refresh()
        old = ring.read_pos.load[ordering=Ordering.ACQUIRE]()
        assert_equal(
            ring.format_next(sites), String('{"tsc_raw":7,"v":"') + s + '"}\n'
        )
        assert_equal(ring.read_pos.load[ordering=Ordering.ACQUIRE](), old)
        assert_true(not ring.push(filler, 2))
        ring.publish()
        assert_true(ring.push(collision, 2))
        assert_equal(word(ring.buffer, 128 - tail, 4), UInt64(0xFFFFFFFF))
        assert_equal(word(ring.buffer, 0, 4), UInt64(40))
        assert_equal(word(ring.buffer, 8, 8), UInt64(0x1FFFFFFFF))
    ring.refresh()
    assert_equal(ring.format_next(sites), String('{"tsc_raw":8589934591}\n'))
    ring.publish()


def test_pressure() raises:
    var ring = CoreLogRing(256, 56)
    var frame = empty_frame(1)
    var emitted = 0
    for _ in range(100):
        if ring.push(frame, 2):
            emitted += 1
    assert_equal(emitted, 5)
    assert_equal(
        emitted + Int(ring.drop_count_low.load[ordering=Ordering.RELAXED]()),
        100,
    )
    assert_true(ring.push(empty_frame(2), 4))
    assert_true(not ring.push(frame, 4))
    assert_equal(
        ring.drop_count_error.load[ordering=Ordering.RELAXED](), UInt64(1)
    )


def has_canary(data: List[UInt8]) -> Bool:
    var needle = String("SUPER_SECRET_CANARY")
    for i in range(len(data) - needle.byte_length() + 1):
        var j = 0
        while j < needle.byte_length() and data[i + j] == needle.as_bytes()[j]:
            j += 1
        if j == needle.byte_length():
            return True
    return False


def test_secrets() raises:
    var token = String("SUPER_SECRET_CANARY_999") + String("x") * 277
    assert_equal(token.byte_length(), 300)
    assert_true(has_canary(List[UInt8](token.as_bytes())))

    var ctx = BoundContext()
    assert_true(ctx.bind("authorization", token))
    assert_true(ctx.bind("password", token))
    var sites: List[CallsiteDescriptor] = [
        CallsiteDescriptor(["a", "hidden", "z"], 2)
    ]
    var frame = sites[0].encode(0, 9, ctx, ["before", token, "after"])
    assert_equal(len(frame), 80)
    var bt = BacktraceRing(2)
    var ring = CoreLogRing(512, 96)
    bt.stage(frame)
    assert_equal(ring.write_pos.load[ordering=Ordering.ACQUIRE](), UInt64(0))
    assert_true(bt.on_error(ring, frame, 10, 42))
    assert_equal(word(ring.buffer, 36, 4), UInt64(42))
    assert_equal(Int(ring.buffer[3]), 2)
    bt.stage(frame)
    assert_true(bt.on_error(ring, frame, 109, 43))
    assert_equal(bt.count, 1)
    assert_true(bt.on_error(ring, frame, 110, 44))
    assert_equal(bt.count, 0)
    assert_true(not has_canary(ring.buffer))
    for slot in bt.slots:
        assert_true(not has_canary(slot))
    ring.refresh()
    for _ in range(5):
        var line = ring.format_next(sites)
        assert_true("SUPER_SECRET_CANARY" not in line)
        assert_equal(
            line,
            String(
                '{"tsc_raw":9,"authorization":"[REDACTED]","password":"[REDACTED]","a":"before","hidden":"[REDACTED]","z":"after"}\n'
            ),
        )
    assert_equal(ring.peek(), -1)


def test_strings() raises:
    var controls = List[UInt8]()
    var expected = String()
    for i in range(32):
        controls.append(UInt8(i))
        expected += String("\\u000") if i < 16 else String("\\u001")
        expected += String(
            chr(Int(String("0123456789abcdef").as_bytes()[i % 16]))
        )
    assert_equal(escape_bytes(controls), expected)
    var prefix = String("a") * 63
    assert_equal(
        escape_json(prefix + '"\\\x1b]52;abc\x07  ‮'),
        prefix + '\\"\\\\\\u001b]52;abc\\u0007\\u2028\\u2029\\u202e',
    )
    assert_equal(
        escape_bytes([255, 192, 237, 160, 128, 240, 159]), String("\\ufffd") * 4
    )
    var chars: List[String] = ["é", "€", "🚀"]
    for ch in chars:
        var s = prefix + ch
        for cut in range(63, s.byte_length()):
            assert_equal(truncate_utf8(s, cut), prefix)
        assert_equal(escape_json(truncate_utf8(s, s.byte_length())), s)
    var payload = List[UInt8]()
    payload.extend(String("123456789").as_bytes())
    assert_equal(crc32c(payload), UInt32(0xE3069283))
    var header = sweetbin_header(123, List[UInt8](), List[UInt8]())
    assert_equal(word(header, 0, 8), UInt64(0x24E425753))
    assert_equal(word(header, 8, 8), UInt64(123))
    assert_equal(word(header, 24, 4), UInt64(0xC514CFAD))
    assert_equal(word(header, 28, 4), UInt64(2))


def test_order() raises:
    var sampler = SamplerSlot(3, 4, -1, 0)
    for i in range(1, 15):
        assert_equal(sampler.allow(8), i <= 3 or i == 7 or i == 11)
    assert_true(sampler.allow(9))
    var rings = List[CoreLogRing]()
    for i in range(3):
        rings.append(CoreLogRing(256, 40))
        for j in range(4):
            assert_true(rings[i].push(empty_frame(3 * j + 3 - i), 2))
    var sites: List[CallsiteDescriptor] = [
        CallsiteDescriptor(List[String](), 0)
    ]
    var expected = String()
    for i in range(1, 10):
        expected += String('{"tsc_raw":') + String(i) + "}\n"
    assert_equal(flush_tick(rings, sites, 9), expected)
    assert_equal(
        flush_tick(rings, sites, 0, True),
        String('{"tsc_raw":10}\n{"tsc_raw":11}\n{"tsc_raw":12}\n'),
    )
    var floor = UtcFloor(50, -1, 0)
    assert_equal(floor.apply(100), 100)
    assert_equal(floor.apply(51), 100)
    assert_equal(floor.apply(10000), 10000)
    assert_equal(floor.apply(101), 101)
    assert_equal(floor.jump, -9899)
    assert_equal(floor.apply(99, True), 99)


def main() raises:
    test_wrap()
    test_pressure()
    test_secrets()
    test_strings()
    test_order()
    print("Photon v2 tests passed")
