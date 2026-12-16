"""Photon staging and single-consumer batch formatting."""
from std.atomic import Atomic, Ordering
from .serializer import append_le, escape_bytes, escape_json, utf8_end

comptime SKIP_TO_ZERO = 0xFFFFFFFF


def word(b: List[UInt8], p: Int, n: Int) -> UInt64:
    var v = UInt64(0)
    for i in range(n):
        v |= UInt64(b[p + i]) << UInt64(8 * i)
    return v


def put(mut b: List[UInt8], p: Int, v: UInt64, n: Int):
    for i in range(n):
        b[p + i] = UInt8(v >> UInt64(8 * i))


struct BoundContext:
    var data: List[UInt8]

    def __init__(out self):
        self.data = List[UInt8](capacity=256)

    def bind(
        mut self, key: String, value: String, secret: Bool = False
    ) -> Bool:
        var k = key.lower()
        var hide = (
            secret
            or k == "password"
            or k == "token"
            or k == "secret"
            or k == "authorization"
            or k == "cookie"
            or k == "api_key"
            or k == "credential"
            or k == "private_key"
        )
        var n = 0 if hide else value.byte_length()
        if len(self.data) + key.byte_length() + n + 2 > 256:
            return False
        self.data.append(UInt8(key.byte_length()))
        self.data.extend(key.as_bytes())
        self.data.append(UInt8(255 if hide else n))
        if not hide:
            self.data.extend(value.as_bytes())
        return True


@fieldwise_init
struct CallsiteDescriptor(Copyable):
    var keys: List[String]
    var secret_mask: UInt64

    def hidden(self, i: Int) -> Bool:
        return (self.secret_mask & (UInt64(1) << UInt64(i))) != 0

    def encode(
        self,
        site: UInt32,
        tsc: UInt64,
        ctx: BoundContext,
        fields: List[String],
        limit: Int = 4096,
    ) raises -> List[UInt8]:
        if len(fields) != len(self.keys) or len(fields) > 64:
            raise Error("invalid schema")
        var b = List[UInt8](length=40, fill=0)
        put(b, 4, UInt64(site), 4)
        put(b, 8, tsc, 8)
        put(b, 34, UInt64(len(ctx.data)), 2)
        b.extend(ctx.data[:])
        var flags = 0
        for i in range(len(fields)):
            if self.hidden(i):
                continue
            var n = utf8_end(fields[i], limit)
            if len(b) + 2 + n > 65536:
                raise Error("oversized record")
            if n < fields[i].byte_length():
                flags |= 1 << 24
            append_le(b, UInt64(n), 2)
            b.extend(fields[i].as_bytes()[:n])
        while len(b) % 8:
            b.append(0)
        put(b, 0, UInt64(flags | len(b)), 4)
        return b^


def quoted(b: List[UInt8], p: Int, n: Int) raises -> String:
    return String('"') + escape_bytes(List[UInt8](b[p : p + n])) + '"'


struct CoreLogRing(Movable):
    var write_pos: Atomic[UInt64]
    var cached_read_pos: Int
    var drop_count_low: Atomic[UInt64]
    var drop_count_error: Atomic[UInt64]
    var error_reserve_bytes: Int
    var padding: SIMD[DType.uint64, 4]
    var read_pos: Atomic[UInt64]
    var cached_write_pos: Int
    var local_peek_pos: Int
    var buffer: List[UInt8]

    def __init__(out self, cap: Int = 524288, reserve: Int = 4096) raises:
        if cap < 64 or cap & (cap - 1) != 0 or reserve < 0 or reserve >= cap:
            raise Error("invalid capacity")
        self.buffer = List[UInt8](length=cap, fill=0)
        self.error_reserve_bytes = reserve
        self.padding = 0
        self.read_pos = Atomic[UInt64](0)
        self.write_pos = Atomic[UInt64](0)
        self.drop_count_low = Atomic[UInt64](0)
        self.drop_count_error = Atomic[UInt64](0)
        self.cached_read_pos = 0
        self.cached_write_pos = 0
        self.local_peek_pos = 0

    def push(mut self, frame: List[UInt8], level: Int) raises -> Bool:
        var n = len(frame)
        if n < 40 or n > 65536 or n % 8 != 0 or Int(word(frame, 0, 3)) != n:
            raise Error("invalid frame")
        var cap = len(self.buffer)
        var w = Int(self.write_pos.load[ordering=Ordering.RELAXED]())
        var tail = cap - (w & (cap - 1))
        var end = w + n + (tail if tail < n else 0)
        var required = end + (self.error_reserve_bytes if level < 4 else 0)
        if required - self.cached_read_pos > cap:
            self.cached_read_pos = Int(
                self.read_pos.load[ordering=Ordering.ACQUIRE]()
            )
            if required - self.cached_read_pos > cap:
                if level < 4:
                    _ = self.drop_count_low.fetch_add[
                        ordering=Ordering.RELAXED
                    ](1)
                else:
                    _ = self.drop_count_error.fetch_add[
                        ordering=Ordering.RELAXED
                    ](1)
                return False
        if tail < n:
            put(self.buffer, cap - tail, SKIP_TO_ZERO, 4)
            w += tail
        var p = w & (cap - 1)
        for i in range(n):
            self.buffer[p + i] = frame[i]
        self.write_pos.store[ordering=Ordering.RELEASE](UInt64(end))
        return True

    def refresh(mut self):
        self.cached_write_pos = Int(
            self.write_pos.load[ordering=Ordering.ACQUIRE]()
        )

    def peek(mut self) -> Int:
        var cap = len(self.buffer)
        if self.local_peek_pos >= self.cached_write_pos:
            return -1
        var p = self.local_peek_pos & (cap - 1)
        if word(self.buffer, p, 4) == SKIP_TO_ZERO:
            self.local_peek_pos += cap - p
            return 0
        return p

    def format_next(mut self, sites: List[CallsiteDescriptor]) raises -> String:
        var p = self.peek()
        if p < 0:
            raise Error("empty")
        ref b = self.buffer
        var end = p + Int(word(b, p, 3))
        var id = Int(word(b, p + 4, 4))
        if id >= len(sites):
            raise Error("unknown callsite")
        var line = String('{"tsc_raw":') + String(word(b, p + 8, 8))
        var q = p + 40
        var stop = q + Int(word(b, p + 34, 2))
        if stop > end:
            raise Error("invalid context")
        while q < stop:
            var size = Int(b[q])
            q += 1
            if q + size >= stop:
                raise Error("invalid key")
            line += "," + quoted(b, q, size) + ":"
            q += size
            var n = Int(b[q])
            q += 1
            if n == 255:
                line += '"[REDACTED]"'
            else:
                if q + n > stop:
                    raise Error("invalid context value")
                line += quoted(b, q, n)
                q += n
        for i in range(len(sites[id].keys)):
            line += ',"' + escape_json(sites[id].keys[i]) + '":'
            if sites[id].hidden(i):
                line += '"[REDACTED]"'
            else:
                if q + 2 > end:
                    raise Error("missing field")
                var n = Int(word(b, q, 2))
                q += 2
                if q + n > end:
                    raise Error("invalid field")
                line += quoted(b, q, n)
                q += n
        line += "}\n"
        self.local_peek_pos += end - p
        return line^

    def publish(mut self):
        self.read_pos.store[ordering=Ordering.RELEASE](
            UInt64(self.local_peek_pos)
        )


@fieldwise_init
struct SamplerSlot:
    var first_n: Int
    var thereafter_m: Int
    var tick_epoch: Int
    var count_in_tick: Int

    def allow(mut self, tick: Int) -> Bool:
        if tick != self.tick_epoch:
            self.tick_epoch = tick
            self.count_in_tick = 0
        self.count_in_tick += 1
        var excess = self.count_in_tick - self.first_n
        return excess <= 0 or (
            self.thereafter_m > 0 and excess % self.thereafter_m == 0
        )


struct BacktraceRing:
    var slots: List[List[UInt8]]
    var committed_seq: List[Atomic[UInt64]]
    var seq: Int
    var count: Int
    var last: Int

    def __init__(out self, depth: Int = 16) raises:
        if depth <= 0:
            raise Error("invalid depth")
        self.slots = List[List[UInt8]]()
        self.committed_seq = List[Atomic[UInt64]]()
        for _ in range(depth):
            self.slots.append(List[UInt8]())
            self.committed_seq.append(Atomic[UInt64](0))
        self.seq = 0
        self.count = 0
        self.last = -1

    def stage(mut self, frame: List[UInt8]) raises:
        if len(frame) < 40 or len(frame) > 65536:
            raise Error("invalid backtrace")
        var i = self.seq % len(self.slots)
        self.committed_seq[i].store[ordering=Ordering.RELEASE](0)
        self.slots[i] = frame.copy()
        self.seq += 1
        self.count = min(self.count + 1, len(self.slots))
        self.committed_seq[i].store[ordering=Ordering.RELEASE](UInt64(self.seq))

    def on_error(
        mut self,
        mut ring: CoreLogRing,
        frame: List[UInt8],
        now: Int,
        seq: UInt32,
        cooldown: Int = 100,
    ) raises -> Bool:
        if self.count and (self.last < 0 or now - self.last >= cooldown):
            for j in range(self.seq - self.count, self.seq):
                var i = j % len(self.slots)
                if self.committed_seq[i].load[
                    ordering=Ordering.ACQUIRE
                ]() == UInt64(j + 1):
                    var tagged = self.slots[i].copy()
                    tagged[3] |= 2
                    put(tagged, 36, UInt64(seq), 4)
                    _ = ring.push(tagged, 1)
            self.last = now
            self.count = 0
        return ring.push(frame, 4)


@fieldwise_init
struct UtcFloor:
    var grace: Int
    var last: Int
    var jump: Int

    def apply(mut self, calibrated: Int, reanchor: Bool = False) -> Int:
        self.jump = 0
        if self.last >= 0 and (
            reanchor or abs(calibrated - self.last) > self.grace
        ):
            self.jump = calibrated - self.last
        elif self.last >= 0:
            return self._clamp(calibrated)
        self.last = calibrated
        return calibrated

    def _clamp(mut self, value: Int) -> Int:
        self.last = max(self.last, value)
        return self.last


def flush_tick(
    mut rings: List[CoreLogRing],
    sites: List[CallsiteDescriptor],
    safe_tsc: UInt64,
    draining: Bool = False,
) raises -> String:
    var heap = List[Int]()
    var times = List[UInt64](length=len(rings), fill=0)
    var output = String()
    for i in range(len(rings)):
        rings[i].refresh()
        var p = rings[i].peek()
        if p < 0:
            continue
        times[i] = word(rings[i].buffer, p + 8, 8)
        if draining or times[i] <= safe_tsc:
            var child = len(heap)
            heap.append(i)
            while child > 0:
                var parent = (child - 1) // 2
                if times[heap[parent]] <= times[i]:
                    break
                heap[child] = heap[parent]
                child = parent
            heap[child] = i
    while len(heap):
        var i = heap[0]
        output += rings[i].format_next(sites)
        var p = rings[i].peek()
        if p >= 0:
            times[i] = word(rings[i].buffer, p + 8, 8)
        if p < 0 or (not draining and times[i] > safe_tsc):
            i = heap.pop()
            if not len(heap):
                break
        var root = 0
        while 2 * root + 1 < len(heap):
            var c = 2 * root + 1
            if c + 1 < len(heap) and times[heap[c + 1]] < times[heap[c]]:
                c += 1
            if times[i] <= times[heap[c]]:
                break
            heap[root] = heap[c]
            root = c
        heap[root] = i
    for i in range(len(rings)):
        rings[i].publish()
    return output^
