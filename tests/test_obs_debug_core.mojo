from sweet.observability import FlightRecorder, EVENT_FR_GAP_MARKER
from sweet.observability import (
    ClockCalibration,
    CoreMetrics,
    MetricsSnapshot,
    WideEventHeader,
    WideEventSampler,
    WideEventSlot,
    ingress,
    FLAG_DEFECT,
    FLAG_PROMOTED,
    splitmix64,
)
from sweet.observability import WideEventRing, CausalSlice
from std.testing import assert_equal, assert_true, assert_false


def test_recorder() raises:
    var fr = FlightRecorder()
    for i in range(100):
        fr.record(3, UInt16(i), UInt32(i * 3))
    var short = fr.causal_slice(0, 100)
    assert_equal(short.count, 64)
    assert_equal(short.fr_omitted_count, 37)
    assert_equal(short.entries[8].event_kind, EVENT_FR_GAP_MARKER)
    for i in range(64):
        if i != 8:
            assert_equal(Int(short.entries[i].resource), i if i < 8 else i + 36)
    var stable, wrong = fr.begin_copy(98)
    var invalid = fr.causal_slice(99, 99)
    invalid.fr_omitted_count = 1
    assert_false(fr.finish_copy(invalid, 99, stable, wrong))
    assert_true(invalid.incomplete)
    var pre, entry = fr.begin_copy(99)
    var pending = fr.causal_slice(99, 99)
    pending.fr_omitted_count = 1
    for i in range(100, 5000):
        fr.record(3, UInt16(i), UInt32(i * 3))
    assert_false(fr.finish_copy(pending, 99, pre, entry))
    assert_true(pending.incomplete)
    assert_equal(pending.effective_start, 904)
    assert_equal(pending.count, 0)
    var slow = fr.causal_slice(100, 5000)
    assert_true(slow.fr_wrapped)
    assert_equal(slow.effective_start, 904)
    assert_equal(slow.fr_omitted_count, 4836)
    assert_equal(slow.count, 64)
    for i in range(64):
        assert_equal(Int(slow.entries[i].slot_seq), 4936 + i)
        assert_equal(Int(slow.entries[i].delta_ns), 3 * (4936 + i))


def test_sampling() raises:
    var clock = ClockCalibration()
    clock.refresh(3 << 31, 32, 99)
    assert_equal(clock.elapsed_us(1000, 3000), 3)
    var h = WideEventHeader()
    h.http_status = 200
    h.total_duration_us = clock.elapsed_us(1040, 1000)
    assert_equal(h.total_duration_us, 0)
    assert_equal(clock.skew_total.load(), 1)
    var edge = ingress(False, True, 4294967295, 10, 9999, 100)
    assert_false(edge.sampled)
    assert_equal(edge.upstream_rate, 0)
    var trusted = ingress(True, True, 4294967295, 10, 9999, 100)
    assert_equal(trusted.upstream_rate, 10)
    var off = WideEventSampler[4](0, 0, False)
    h.sample_rate = 0
    assert_false(off.decide_on_exit(h, 1, 10, edge, 0))
    assert_equal(h.sample_rate, 1)
    h.http_status = 503
    assert_false(off.decide_on_exit(h, 1, 10, trusted, 0))
    h.http_status = 400
    h.outcome_exit = 1
    h.flags |= FLAG_DEFECT
    assert_true(off.decide_on_exit(h, 1, 10, trusted, 1))
    assert_equal(h.sample_rate, 1)
    assert_true(h.flags & FLAG_PROMOTED != 0)
    h.classify(False, True, True, 10)
    assert_equal(h.flags & 6, 0)
    h.classify(True, True, True, 0)
    assert_equal(h.flags & 6, 6)
    h.outcome_exit = 2
    h.classify(True, True, True, 10)
    assert_equal(h.flags & 6, 2)
    h = WideEventHeader()
    h.http_status = 200
    var s = WideEventSampler[4](1000, 1)
    var kept = 0
    assert_equal(splitmix64(0), UInt64(0xE220A8397B1DCDAF))
    for i in range(2000):
        var t = ingress(False, False, 0, 10, UInt64(i * 10000), 1)
        assert_true(t.sampled)
        if s.decide_on_exit(h, 0, 10, t, UInt64(i)):
            kept += 1
        assert_equal(Int(h.sample_rate), 1 if i < 1000 else 2)
    assert_true(kept > 1400 and kept < 1600)
    _ = s.decide_on_exit(h, 1, 10, trusted, 0)
    assert_equal(h.sample_rate, 30)
    assert_true(s.decide_on_exit(h, 4, 10, trusted, 0))
    assert_equal(h.sample_rate, 10)


def test_fields() raises:
    var slot = WideEventSlot()
    assert_false(slot.append_kv("sample_rate", "0"))
    assert_false(slot.append_kv("sli_good", "true"))
    assert_true(slot.append_kv("Authorization", "!"))
    assert_true(slot.append_kv("password", "!"))
    assert_true(slot.append_kv("email", "!", True))
    assert_equal(slot.header.kv_length, 38)
    assert_equal(slot.kv_buf[1], 1)
    for c in slot.kv_buf:
        assert_true(c != 33)
    var long_value = String("a") * 255 + "€"
    assert_true(slot.append_kv("x", long_value))
    assert_equal(slot.header.kv_length, 38 + 5 + 255)
    assert_equal(slot.truncated_total, 1)
    assert_true(slot.release(1))
    assert_equal(slot.lease(), 3)
    assert_false(slot.release(1))
    for _ in range(32):
        assert_true(slot.append_kv("x", "ok"))
    assert_false(slot.append_kv("x", "overflow"))
    assert_equal(slot.header.flags & 8, 8)


def test_metrics() raises:
    var metrics = CoreMetrics()
    var dest = MetricsSnapshot()
    var pre = metrics.seq.load()
    metrics.record(8)
    assert_false(metrics.try_snapshot(pre, dest))
    assert_equal(dest.count, 0)
    assert_equal(metrics.seq.load(), 2)
    var epoch = metrics._begin_update()
    assert_equal(metrics.seq.load(), 3)
    assert_false(metrics.snapshot(dest))
    metrics._end_update(epoch)
    metrics.record(0)
    assert_true(metrics.snapshot(dest))
    assert_equal(dest.count, 2)
    assert_equal(dest.sum_us, 8)
    assert_equal(dest.buckets[4], 1)
    assert_equal(dest.buckets[0], 1)


def test_ring() raises:
    var slot = WideEventSlot()
    slot.header.http_status = 200
    var fr = CausalSlice()
    var s = WideEventSampler[4]()
    var trace = ingress(False, True, 20, 10, 9999, 1)
    var ring = WideEventRing(1608)
    for _ in range(8):
        assert_true(ring.push(slot, fr))
    assert_false(ring.push(slot, fr))
    assert_equal(ring.baseline_shed_total, 1)
    slot.header.http_status = 503
    assert_true(s.decide_on_exit(slot.header, 0, 10, trace, 1))
    assert_true(ring.push(slot, fr))
    slot.header.http_status = 200
    slot.header.outcome_exit = 2
    assert_true(s.decide_on_exit(slot.header, 0, 10, trace, 1))
    assert_true(ring.push(slot, fr))
    assert_false(ring.push(slot, fr))
    for _ in range(8):
        assert_true(ring.consume())
    assert_equal(ring.cached_read_pos, 0)
    slot.header = WideEventHeader()
    slot.header.http_status = 201
    assert_true(ring.push(slot, fr))
    assert_equal(ring.cached_read_pos, ring.read_pos.load())
    assert_equal(ring.data[ring.peek() + 12], 247)
    assert_true(ring.consume())
    assert_equal(ring.data[ring.peek() + 11], 2)
    assert_true(ring.consume())
    assert_equal(ring.peek(), 0)
    assert_equal(ring.data[12], 201)
    assert_true(ring.consume())
    assert_false(ring.consume())


def main() raises:
    test_recorder()
    test_sampling()
    test_fields()
    test_metrics()
    test_ring()
