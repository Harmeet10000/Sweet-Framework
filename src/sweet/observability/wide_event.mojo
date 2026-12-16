"""Owner-core observability primitives. Transport and peer authentication live upstream."""

from std.atomic import Atomic, Ordering
from std.collections import Array
from .flight_recorder import CausalSlice

comptime FLAG_PROMOTED = UInt16(32)
comptime FLAG_DEFECT = UInt16(512)


struct ClockCalibration:
    var seq: Atomic[UInt64]
    var mult_q32: Atomic[UInt64]
    var shift: Atomic[UInt64]
    var mono_anchor_ns: Atomic[UInt64]
    var skew_total: Atomic[UInt64]

    def __init__(out self):
        self.seq = Atomic[UInt64](0)
        self.mult_q32 = Atomic[UInt64](1 << 32)
        self.shift = Atomic[UInt64](32)
        self.mono_anchor_ns = Atomic[UInt64](0)
        self.skew_total = Atomic[UInt64](0)

    def refresh(mut self, mult: UInt64, shift: UInt64, anchor: UInt64):
        var epoch = self.seq.load()
        self.seq.store(epoch + 1)
        self.mult_q32.store(mult)
        self.shift.store(min(shift, UInt64(127)))
        self.mono_anchor_ns.store(anchor)
        self.seq.store(epoch + 2)

    def elapsed_us(mut self, start_tsc: UInt64, end_tsc: UInt64) -> UInt64:
        if end_tsc < start_tsc:
            _ = self.skew_total.fetch_add(1)
            return 0
        while True:
            var pre = self.seq.load()
            var mult = self.mult_q32.load()
            var shift = self.shift.load()
            if pre & 1 == 0 and pre == self.seq.load():
                var ns = (
                    UInt128(end_tsc - start_tsc) * UInt128(mult)
                ) >> UInt128(shift)
                return UInt64(min(ns // 1000, UInt128(0xFFFFFFFFFFFFFFFF)))


struct MetricsSnapshot:
    var count: UInt64
    var sum_us: UInt64
    var buckets: Array[UInt64, 65]

    def __init__(out self):
        self.count = 0
        self.sum_us = 0
        self.buckets = Array[UInt64, 65](fill=0)


struct CoreMetrics:
    var seq: Atomic[UInt64]
    var count: Atomic[UInt64]
    var sum_us: Atomic[UInt64]
    var hist_buckets: List[Atomic[UInt64]]

    def __init__(out self):
        self.seq = Atomic[UInt64](0)
        self.count = Atomic[UInt64](0)
        self.sum_us = Atomic[UInt64](0)
        self.hist_buckets = List[Atomic[UInt64]](capacity=65)
        for _ in range(65):
            self.hist_buckets.append(Atomic[UInt64](0))

    def _begin_update(mut self) -> UInt64:
        var epoch = self.seq.load()
        self.seq.store(epoch + 1)
        return epoch

    def _end_update(mut self, epoch: UInt64):
        self.seq.store(epoch + 2)

    def record(mut self, duration_us: UInt64):
        var bucket = 0
        var value = duration_us
        while value != 0:
            value >>= 1
            bucket += 1
        var epoch = self._begin_update()
        self.count.store(self.count.load() + 1)
        self.sum_us.store(self.sum_us.load() + duration_us)
        self.hist_buckets[bucket].store(self.hist_buckets[bucket].load() + 1)
        self._end_update(epoch)

    def try_snapshot(self, pre: UInt64, mut dest: MetricsSnapshot) -> Bool:
        if pre & 1:
            return False
        var tmp = MetricsSnapshot()
        tmp.count = self.count.load()
        tmp.sum_us = self.sum_us.load()
        for i in range(65):
            tmp.buckets[i] = self.hist_buckets[i].load()
        if pre != self.seq.load():
            return False
        dest = tmp^
        return True

    def snapshot(self, mut dest: MetricsSnapshot) -> Bool:
        for _ in range(8):
            if self.try_snapshot(self.seq.load(), dest):
                return True
        return False


@fieldwise_init
struct TraceDecision(ImplicitlyCopyable, Movable):
    var sampled: Bool
    var upstream_rate: UInt32
    var sanitized: Bool


def ingress(
    trusted_peer: Bool,
    sampled: Bool,
    upstream_rate: UInt32,
    max_upstream_sample_rate: UInt32,
    local_trace_low: UInt64,
    basis_points: UInt16,
) -> TraceDecision:
    # Caller resolves trusted_trace_peers and supplies freshly minted low bits
    # for an untrusted peer (or validated low bits for recompute_sample).
    if not trusted_peer:
        return TraceDecision(
            local_trace_low % 10000 < UInt64(basis_points), 0, True
        )
    return TraceDecision(
        sampled, min(upstream_rate, max_upstream_sample_rate), False
    )


def splitmix64(x: UInt64) -> UInt64:
    var z = x + 0x9E3779B97F4A7C15
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB
    return z ^ (z >> 31)


struct WideEventHeader(Copyable, Movable):
    var schema_version: UInt16
    var transport: UInt8
    var outcome_exit: UInt8
    var http_status: UInt16
    var op_id_idx: UInt16
    var error_tag_id: UInt16
    var core_id: UInt16
    var conn_slot: UInt32
    var stream_id: UInt32
    var trace_id: Array[UInt8, 16]
    var span_id: Array[UInt8, 8]
    var parent_span_id: Array[UInt8, 8]
    var start_ns_mono: UInt64
    var total_duration_us: UInt64
    var db_total_us: UInt64
    var pool_wait_us: UInt64
    var bytes_in: UInt64
    var bytes_out: UInt64
    var fr_start_seq: UInt64
    var fr_end_seq: UInt64
    var arena_peak_bytes: UInt32
    var park_count: UInt16
    var db_query_count: UInt16
    var retry_count: UInt16
    var custom_field_count: UInt8
    var reserved_pad: UInt8
    var flags: UInt16
    var sample_rate: UInt32
    var kv_length: UInt16
    var fr_omitted_count: UInt64

    def __init__(out self):
        self.schema_version = 1
        self.transport = 0
        self.outcome_exit = 0
        self.http_status = 0
        self.op_id_idx = 0
        self.error_tag_id = 0
        self.core_id = 0
        self.conn_slot = 0
        self.stream_id = 0
        self.trace_id = Array[UInt8, 16](fill=0)
        self.span_id = Array[UInt8, 8](fill=0)
        self.parent_span_id = Array[UInt8, 8](fill=0)
        self.start_ns_mono = 0
        self.total_duration_us = 0
        self.db_total_us = 0
        self.pool_wait_us = 0
        self.bytes_in = 0
        self.bytes_out = 0
        self.fr_start_seq = 0
        self.fr_end_seq = 0
        self.arena_peak_bytes = 0
        self.park_count = 0
        self.db_query_count = 0
        self.retry_count = 0
        self.custom_field_count = 0
        self.reserved_pad = 0
        self.flags = 0
        self.sample_rate = 1
        self.kv_length = 0
        self.fr_omitted_count = 0

    def classify(
        mut self,
        eligible_status: Bool,
        good_status: Bool,
        method_eligible: Bool,
        slo_latency_us: UInt64,
    ):
        self.flags &= 0xFFF9
        if eligible_status and method_eligible:
            self.flags |= 2
            if (
                good_status
                and self.outcome_exit != 2
                and self.total_duration_us <= slo_latency_us
            ):
                self.flags |= 4


struct SamplingWindowCell(ImplicitlyCopyable, Movable):
    var start: UInt64
    var prev: UInt64
    var curr: UInt64

    def __init__(out self):
        self.start = 0
        self.prev = 0
        self.curr = 0

    def rate(mut self, now: UInt64, width: UInt64, target: UInt32) -> UInt32:
        var elapsed = max(now, self.start) - self.start
        if elapsed >= width:
            self.prev = self.curr if elapsed // width == 1 else 0
            elapsed %= width
            self.start = now - elapsed
            self.curr = 0
        self.curr = min(self.curr + 1, UInt64(0xFFFFFFFF))
        var weighted = self.curr * width + self.prev * (width - elapsed)
        var budget = UInt64(target) * width * width
        return UInt32(1 + (weighted - 1) // budget)


struct WideEventSampler[N: Int]:
    var cells: Array[SamplingWindowCell, Self.N]
    var core_window: SamplingWindowCell
    var target: UInt32
    var window_sec: UInt16
    var promote_on_5xx: Bool
    var promote_on_abort: Bool

    def __init__(
        out self,
        target: UInt32 = 50,
        window_sec: UInt16 = 10,
        promote_on_5xx: Bool = True,
        promote_on_abort: Bool = True,
    ):
        self.cells = Array[SamplingWindowCell, Self.N](
            fill=SamplingWindowCell()
        )
        self.core_window = SamplingWindowCell()
        self.target = target
        self.window_sec = max(window_sec, UInt16(1))
        self.promote_on_5xx = promote_on_5xx
        self.promote_on_abort = promote_on_abort

    def decide_on_exit(
        mut self,
        mut h: WideEventHeader,
        now: UInt64,
        slow_us: UInt64,
        trace: TraceDecision,
        high: UInt64,
    ) -> Bool:
        h.sample_rate = 1
        h.flags &= 0xFEDF
        if trace.sanitized:
            h.flags |= 256
        if (
            (self.promote_on_5xx and h.http_status >= 500)
            or (self.promote_on_abort and h.outcome_exit == 2)
            or h.flags & (FLAG_DEFECT | 16) != 0
            or h.total_duration_us > slow_us
        ):
            h.flags |= FLAG_PROMOTED
            return True
        if self.target == 0:
            return False
        var head = UInt64(
            max(trace.upstream_rate, UInt32(1))
        ) if trace.sampled and not trace.sanitized else UInt64(1)
        var bucket = 4 * Int(h.op_id_idx) + min(
            3, max(0, Int(h.http_status) // 100 - 2)
        )
        if bucket >= Self.N:
            return False
        var width = UInt64(self.window_sec)
        var rate = max(
            self.cells[bucket].rate(now, width, self.target),
            self.core_window.rate(now, width, self.target),
        )
        h.sample_rate = UInt32(min(UInt64(0xFFFFFFFF), head * UInt64(rate)))
        return splitmix64(high ^ UInt64(bucket)) % UInt64(rate) == 0


def _matches(key: StringSpan, patterns: StringSpan, partial: Bool) -> Bool:
    var data = key.as_bytes()
    var words = patterns.as_bytes()
    var start = 0
    for i in range(len(words)):
        if words[i] != 32:
            continue
        var n = i - start
        if partial or n == len(data):
            for j in range(len(data) - n + 1):
                var matched = True
                for k in range(n):
                    var c = data[j + k]
                    if c >= 65 and c <= 90:
                        c += 32
                    if c != words[start + k]:
                        matched = False
                        break
                if matched:
                    return True
        start = i + 1
    return False


struct WideEventSlot:
    var header: WideEventHeader
    var kv_buf: Array[UInt8, 2048]
    var slot_generation: UInt32
    var truncated_total: UInt64

    def __init__(out self):
        self.header = WideEventHeader()
        self.kv_buf = Array[UInt8, 2048](fill=0)
        self.slot_generation = 1
        self.truncated_total = 0

    def release(mut self, generation: UInt32) -> Bool:
        if generation != self.slot_generation or generation & 1 == 0:
            return False
        self.slot_generation = max(UInt32(2), generation + 1)
        self.header = WideEventHeader()
        return True

    def lease(mut self) -> UInt32:
        if self.slot_generation & 1:
            return 0
        self.slot_generation += 1
        return self.slot_generation

    def append_kv(
        mut self, key: StringSpan, value: StringSpan, is_secret: Bool = False
    ) -> Bool:
        var data = key.as_bytes()
        if self.slot_generation & 1 == 0 or len(data) == 0 or len(data) > 64:
            return False
        for c in data:
            if not (
                (c >= 48 and c <= 57)
                or (c >= 65 and c <= 90)
                or (c >= 97 and c <= 122)
                or c == 45
                or c == 46
                or c == 95
            ):
                return False
        if _matches(
            key,
            (
                "schema_version transport outcome_exit http_status op_id"
                " op_id_idx error_tag_id core_id conn_slot stream_id trace_id"
                " span_id parent_span_id start_ns_mono total_duration_us"
                " db_total_us pool_wait_us bytes_in bytes_out fr_start_seq"
                " fr_end_seq arena_peak_bytes park_count db_query_count"
                " retry_count custom_field_count reserved_pad flags sample_rate"
                " kv_length fr_omitted_count sli_good sli_eligible cache_hit"
                " reactor_stall tail_promoted fr_slice_attached"
                " fr_slice_wrapped untrusted_trace_sanitized build_fingerprint"
                " code_digest binary_sha256 config_sha256 flag_set_digest "
            ),
            False,
        ):
            return False
        var redacted = is_secret or _matches(
            key,
            (
                "authorization cookie password passwd secret token api_key"
                " private_key api-key private-key "
            ),
            True,
        )
        var raw = value.as_bytes()
        var n = 0 if redacted else min(256, len(raw))
        if not redacted and n < len(raw):
            while n > 0 and raw[n] & 192 == 128:
                n -= 1
            self.header.flags |= 8
            self.truncated_total += 1
        var p = Int(self.header.kv_length)
        if self.header.custom_field_count >= 32 or p + 4 + len(data) + n > 2048:
            self.header.flags |= 8
            self.truncated_total += 1
            return False
        self.kv_buf[p] = UInt8(len(data))
        self.kv_buf[p + 1] = UInt8(redacted)
        self.kv_buf[p + 2] = UInt8(n)
        self.kv_buf[p + 3] = UInt8(n >> 8)
        p += 4
        for c in data:
            self.kv_buf[p] = c
            p += 1
        for i in range(n):
            self.kv_buf[p + i] = raw[i]
        self.header.kv_length = UInt16(p + n)
        self.header.custom_field_count += 1
        return True


comptime HEADER_BYTES = 144


struct WideEventRing:
    """SPSC byte ring. Prefix is aligned frame length and slice count, both u32.
    A zero length skips the remaining physical bytes. Consumer calls consume
    only after finishing all reads from the frame returned by peek.
    """

    var data: List[UInt8]
    var read_pos: Atomic[UInt64]
    var write_pos: Atomic[UInt64]
    var cached_read_pos: UInt64
    var baseline_shed_total: UInt64
    var dropped_total: UInt64

    def __init__(out self, capacity: Int = 524288):
        self.data = List[UInt8](length=max(8, capacity // 8 * 8), fill=0)
        self.read_pos = Atomic[UInt64](0)
        self.write_pos = Atomic[UInt64](0)
        self.cached_read_pos = 0
        self.baseline_shed_total = 0
        self.dropped_total = 0

    def _put(mut self, mut pos: Int, value: UInt64, width: Int):
        for i in range(width):
            self.data[pos] = UInt8(value >> UInt64(i * 8))
            pos += 1

    def push(mut self, slot: WideEventSlot, fr: CausalSlice) -> Bool:
        var h = slot.header.copy()
        if (
            slot.slot_generation & 1 == 0
            or h.kv_length > 2048
            or fr.count < 0
            or fr.count > 64
        ):
            return False
        h.fr_omitted_count = fr.fr_omitted_count
        h.flags &= 0xFB3F
        if fr.count:
            h.flags |= 64
        if fr.fr_wrapped:
            h.flags |= 128
        if fr.incomplete:
            h.flags |= 1024
        var size = UInt64(
            (8 + HEADER_BYTES + Int(h.kv_length) + fr.count * 16 + 7) & ~7
        )
        var cap = UInt64(len(self.data))
        var write = self.write_pos.load[ordering=Ordering.RELAXED]()
        var offset = write % cap
        var pad = cap - offset if offset + size > cap else UInt64(0)
        var promoted = h.flags & FLAG_PROMOTED != 0 and h.sample_rate == 1
        var limit = cap if promoted else cap * 4 // 5
        if write - self.cached_read_pos + pad + size > limit:
            self.cached_read_pos = self.read_pos.load[
                ordering=Ordering.ACQUIRE
            ]()
            if write - self.cached_read_pos + pad + size > limit:
                if not promoted:
                    self.baseline_shed_total += 1
                self.dropped_total += 1
                return False
        var p = Int(offset)
        if pad:
            self._put(p, 0, 4)
            p = 0
        var end = p + Int(size)
        self._put(p, size, 4)
        self._put(p, UInt64(fr.count), 4)
        self._put(p, UInt64(h.schema_version), 2)
        self._put(p, UInt64(h.transport), 1)
        self._put(p, UInt64(h.outcome_exit), 1)
        self._put(p, UInt64(h.http_status), 2)
        self._put(p, UInt64(h.op_id_idx), 2)
        self._put(p, UInt64(h.error_tag_id), 2)
        self._put(p, UInt64(h.core_id), 2)
        self._put(p, UInt64(h.conn_slot), 4)
        self._put(p, UInt64(h.stream_id), 4)
        for byte in h.trace_id:
            self._put(p, UInt64(byte), 1)
        for byte in h.span_id:
            self._put(p, UInt64(byte), 1)
        for byte in h.parent_span_id:
            self._put(p, UInt64(byte), 1)
        self._put(p, UInt64(h.start_ns_mono), 8)
        self._put(p, UInt64(h.total_duration_us), 8)
        self._put(p, UInt64(h.db_total_us), 8)
        self._put(p, UInt64(h.pool_wait_us), 8)
        self._put(p, UInt64(h.bytes_in), 8)
        self._put(p, UInt64(h.bytes_out), 8)
        self._put(p, UInt64(h.fr_start_seq), 8)
        self._put(p, UInt64(h.fr_end_seq), 8)
        self._put(p, UInt64(h.arena_peak_bytes), 4)
        self._put(p, UInt64(h.park_count), 2)
        self._put(p, UInt64(h.db_query_count), 2)
        self._put(p, UInt64(h.retry_count), 2)
        self._put(p, UInt64(h.custom_field_count), 1)
        self._put(p, UInt64(h.reserved_pad), 1)
        self._put(p, UInt64(h.flags), 2)
        self._put(p, UInt64(h.sample_rate), 4)
        self._put(p, UInt64(h.kv_length), 2)
        self._put(p, UInt64(h.fr_omitted_count), 8)
        for i in range(Int(h.kv_length)):
            self.data[p] = slot.kv_buf[i]
            p += 1
        for i in range(fr.count):
            var e = fr.entries[i]
            self._put(p, e.slot_seq, 8)
            self._put(p, UInt64(e.delta_ns), 4)
            self._put(p, UInt64(e.event_kind), 2)
            self._put(p, UInt64(e.resource), 2)
        while p < end:
            self.data[p] = 0
            p += 1
        self.write_pos.store[ordering=Ordering.RELEASE](write + pad + size)
        return True

    def _length(self, p: Int) -> Int:
        var n = 0
        for i in range(4):
            n |= Int(self.data[p + i]) << (8 * i)
        return n

    def peek(self) -> Int:
        var read = self.read_pos.load[ordering=Ordering.RELAXED]()
        if read == self.write_pos.load[ordering=Ordering.ACQUIRE]():
            return -1
        var p = Int(read % UInt64(len(self.data)))
        return p if self._length(p) else 0

    def consume(mut self) -> Bool:
        var p = self.peek()
        if p < 0:
            return False
        var read = self.read_pos.load[ordering=Ordering.RELAXED]()
        var offset = Int(read % UInt64(len(self.data)))
        var pad = len(self.data) - offset if offset != p else 0
        self.read_pos.store[ordering=Ordering.RELEASE](
            read + UInt64(pad + self._length(p))
        )
        return True
