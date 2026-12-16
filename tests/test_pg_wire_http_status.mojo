from std.testing import assert_equal, assert_true, assert_false
from sweet.http.response import HttpResponse
from sweet.postgres.wire import (
    PgPipeline,
    PgPoolLedger,
    write_parse,
    write_bind,
    write_execute,
    write_describe,
    write_sync,
    write_close,
    startup,
    encode,
    number,
)


def check_status(code: Int, phrase: String) raises:
    var response = HttpResponse(code)
    assert_true(
        response.to_bytes().startswith(
            "HTTP/1.1 " + String(code) + " " + phrase + "\r\n"
        )
    )


def test_wire() raises:
    var b = List[UInt8](capacity=512)
    write_parse(b, "s", "$1")
    write_bind(b, "p", "s", [[0, 255]])
    write_describe(b, "p")
    write_execute(b, "p", 258)
    write_sync(b)
    write_close(b, "p")
    write_close(b, "s", False)
    write_sync(b)
    var expected: List[UInt8] = [
        80,
        0,
        0,
        0,
        11,
        115,
        0,
        36,
        49,
        0,
        0,
        0,
        66,
        0,
        0,
        0,
        24,
        112,
        0,
        115,
        0,
        0,
        1,
        0,
        1,
        0,
        1,
        0,
        0,
        0,
        2,
        0,
        255,
        0,
        1,
        0,
        1,
        68,
        0,
        0,
        0,
        7,
        80,
        112,
        0,
        69,
        0,
        0,
        0,
        10,
        112,
        0,
        0,
        0,
        1,
        2,
        83,
        0,
        0,
        0,
        4,
        67,
        0,
        0,
        0,
        7,
        80,
        112,
        0,
        67,
        0,
        0,
        0,
        7,
        83,
        115,
        0,
        83,
        0,
        0,
        0,
        4,
    ]
    assert_equal(b, expected)
    var offset = 0
    var tags: List[Int] = [80, 66, 68, 69, 83, 67, 67, 83]
    for tag in tags:
        assert_equal(Int(b[offset]), tag)
        offset += 1 + number(b, offset + 1)
    assert_equal(offset, len(b))
    var hello = startup("u", "d")
    assert_equal(number(hello, 0), 48)
    assert_equal(number(hello, 4), 196608)
    var fields = String("user\0u\0database\0d\0client_encoding\0UTF8\0\0")
    assert_equal(len(hello), 8 + fields.byte_length())
    for i in range(fields.byte_length()):
        assert_equal(hello[8 + i], fields.as_bytes()[i])
    assert_equal(len(encode("SELECT 1", [])), 45)
    b.clear()
    write_bind(b, "", "", [List[UInt8](length=256, fill=42)])
    assert_equal(number(b, 1), 276)
    assert_equal(number(b, 13), 256)


def test_pipeline() raises:
    var pipe = PgPipeline(2)
    var b = List[UInt8](capacity=512)
    var tiny = List[UInt8](capacity=24)
    write_sync(tiny)
    var failed = False
    try:
        pipe.submit(tiny, 1, "s", "SELECT 1", [])
    except:
        failed = True
    assert_true(failed)
    assert_equal(len(tiny), 5)
    assert_equal(pipe.pending.count, 0)
    assert_equal(len(pipe.submittedNamedStatements), 0)
    pipe.submit(b, 1, "s", "SELECT 1", [])
    assert_equal(Int(b[0]), 80)
    var second = len(b)
    assert_true(pipe.sent_unit())
    pipe.submit(b, 2, "s", "SELECT 1", [])
    assert_equal(Int(b[second]), 66)
    assert_equal(len(b) - second, second - 1 - number(b, 1))
    assert_equal(number(b, second - 4), 4)
    assert_equal(Int(b[second - 5]), 83)
    assert_true(pipe.sent_unit())
    assert_false(pipe.sent_unit())
    assert_true(pipe.activate())
    assert_true(pipe.activate())
    assert_equal(pipe.ready(False), 1)
    assert_equal(pipe.active.front(), 2)
    assert_equal(pipe.ready(False), 2)
    var retry = len(b)
    pipe.submit(b, 3, "s", "SELECT 1", [])
    assert_equal(Int(b[retry]), 80)
    assert_true(pipe.sent_unit())
    assert_true(pipe.activate())
    assert_equal(pipe.ready(True), 3)
    var cached = len(b)
    pipe.submit(b, 4, "s", "SELECT 1", [])
    assert_equal(Int(b[cached]), 66)
    assert_false(pipe.statement_closed("s"))
    assert_true(pipe.sent_unit())
    assert_true(pipe.activate())
    assert_equal(pipe.ready(False), 4)
    assert_true(pipe.statement_closed("s"))
    var reopened = len(b)
    pipe.submit(b, 5, "s", "SELECT 2", [])
    assert_equal(Int(b[reopened]), 80)


def check_pool(pool: PgPoolLedger) raises:
    var idle = 0
    var leased = 0
    for i in range(64):
        if pool.idle_bitmask & (UInt64(1) << UInt64(i)) != 0:
            assert_false(pool.slot_broken[i])
            assert_equal(pool.lease_ids[i], 0)
            idle += 1
        if pool.lease_ids[i] != 0:
            leased += 1
    assert_equal(pool.idle, idle)
    assert_equal(pool.leased, leased)
    assert_equal(pool.open, idle + leased)


def test_pool() raises:
    var pool = PgPoolLedger(64, 3, 5, 12)
    assert_true(pool.connected(63, 0))
    assert_true(pool.connected(0, 0))
    var first = pool.checkout()
    assert_equal(first.slot, 0)
    var high = pool.checkout()
    assert_equal(high.slot, 63)
    assert_equal(pool.checkout().slot, -1)
    assert_true(pool.release(first, 1, True))
    assert_false(pool.release(first, 1, True))
    assert_equal(pool.idle_bitmask, UInt64(1))
    var next = pool.checkout()
    assert_false(pool.release(first, 2, True))
    assert_false(pool.poison(first))
    assert_true(pool.poison(next))  # PortalClose write hit EAGAIN.
    assert_true(pool.release(next, 2, True))
    assert_true(pool.slot_broken[0])
    assert_equal(pool.idle_bitmask, UInt64(0))
    assert_equal(pool.retire(12), UInt64(0))
    assert_true(pool.release(high, 12, True))
    assert_equal(pool.open, 0)
    check_pool(pool)
    var previous = next.lease_id
    for i in range(500):
        var now = 20 + i * 20
        assert_true(pool.connected(i % 64, now))
        check_pool(pool)
        var lease = pool.checkout()
        assert_true(lease.lease_id > previous)
        previous = lease.lease_id
        check_pool(pool)
        assert_true(pool.release(lease, now + 1, i % 2 == 0))
        check_pool(pool)
        assert_equal(pool.retire(now + 5), UInt64(0))
        var mask = UInt64(1) << UInt64(i % 64)
        assert_equal(pool.retire(now + 6), mask if i % 2 == 0 else UInt64(0))
        assert_equal(pool.open, 0)
        check_pool(pool)
    for i in range(1, 4):
        assert_true(pool.waiters.push(i))
    assert_false(pool.waiters.push(4))
    assert_equal(pool.waiters.pop(), 1)
    assert_true(pool.waiters.push(4))
    for i in range(2, 5):
        assert_equal(pool.waiters.pop(), i)
    assert_equal(pool.waiters.pop(), 0)
    var delays: List[Int] = [50, 100, 200, 400, 800, 1000, 1000]
    var clock = 11000
    for delay in delays:
        pool.connect_failed(clock)
        clock += delay
        assert_equal(pool.retry_at, clock)
        assert_false(pool.connected(0, clock - 1))
    assert_true(pool.connected(0, clock))
    assert_equal(pool.backoff_ms, 50)


def main() raises:
    check_status(401, "Unauthorized")
    check_status(403, "Forbidden")
    check_status(405, "Method Not Allowed")
    check_status(409, "Conflict")
    check_status(413, "Payload Too Large")
    check_status(422, "Unprocessable Content")
    check_status(429, "Too Many Requests")
    check_status(503, "Service Unavailable")
    check_status(504, "Gateway Timeout")
    test_wire()
    test_pipeline()
    test_pool()
    print("PG wire, pipeline, pool and HTTP status passed")
