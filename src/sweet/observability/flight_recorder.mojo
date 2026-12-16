"""Single-writer recorder. All shared words use sequentially consistent atomics."""

from std.atomic import Atomic
from std.collections import Array

comptime EVENT_FR_GAP_MARKER = UInt16(65535)


@fieldwise_init
struct Transition(ImplicitlyCopyable, Movable):
    var slot_seq: UInt64
    var delta_ns: UInt32
    var event_kind: UInt16
    var resource: UInt16


struct CausalSlice:
    var entries: Array[Transition, 64]
    var count: Int
    var effective_start: UInt64
    var fr_wrapped: Bool
    var fr_omitted_count: UInt64
    var incomplete: Bool

    def __init__(out self):
        self.entries = Array[Transition, 64](fill=Transition(0, 0, 0, 0))
        self.count = 0
        self.effective_start = 0
        self.fr_wrapped = False
        self.fr_omitted_count = 0
        self.incomplete = False


struct FlightRecorder:
    # The first word doubles as the gap marker's omitted-count payload.
    var words: List[Atomic[UInt64]]
    var head_seq_pre: Atomic[UInt64]
    var write_seq: Atomic[UInt64]
    var seq: Atomic[UInt64]

    def __init__(out self):
        self.words = List[Atomic[UInt64]](capacity=8192)
        for _ in range(8192):
            self.words.append(Atomic[UInt64](0))
        self.head_seq_pre = Atomic[UInt64](0)
        self.write_seq = Atomic[UInt64](0)
        self.seq = Atomic[UInt64](0)

    def record(mut self, kind: UInt16, resource: UInt16, delta_ns: UInt32):
        var n = self.write_seq.load()
        var i = 2 * Int(n & 4095)
        self.seq.store(2 * n + 1)
        self.head_seq_pre.store(n + 1)
        self.words[i].store(n)
        self.words[i + 1].store(
            UInt64(delta_ns) | (UInt64(kind) << 32) | (UInt64(resource) << 48)
        )
        self.write_seq.store(n + 1)
        self.seq.store(2 * n + 2)

    def oldest_valid_seq(self) -> UInt64:
        var end = self.write_seq.load()
        return max(end, UInt64(4096)) - 4096

    def begin_copy(self, expected: UInt64) -> Tuple[UInt64, Transition]:
        var pre = self.seq.load()
        var i = 2 * Int(expected & 4095)
        var stamp = self.words[i].load()
        var data = self.words[i + 1].load()
        return pre, Transition(
            stamp, UInt32(data), UInt16(data >> 32), UInt16(data >> 48)
        )

    def finish_copy(
        self,
        mut result: CausalSlice,
        expected: UInt64,
        pre: UInt64,
        entry: Transition,
    ) -> Bool:
        var head = self.head_seq_pre.load()
        var end = self.write_seq.load()
        var post = self.seq.load()
        if (
            pre != post
            or pre & 1 != 0
            or entry.slot_seq != expected
            or expected >= end
            or (head != end and (head - 1) & 4095 == expected & 4095)
        ):
            result.incomplete = True
            var floor = self.oldest_valid_seq()
            if floor > result.effective_start:
                result.fr_wrapped = True
                result.effective_start = floor
            return False
        result.entries[result.count] = entry
        result.count += 1
        result.fr_omitted_count -= 1
        return True

    def causal_slice(self, start: UInt64, end: UInt64) -> CausalSlice:
        var result = CausalSlice()
        result.effective_start = max(start, self.oldest_valid_seq())
        result.fr_wrapped = result.effective_start > start
        result.fr_omitted_count = max(end, start) - start
        if end < start or end > self.write_seq.load():
            result.incomplete = True
            return result^
        var n = result.effective_start
        if result.fr_wrapped and end > 64:
            n = max(n, end - 64)
        while n < end:
            if not result.fr_wrapped and result.count == 8 and end - start > 64:
                result.entries[8] = Transition(
                    end - start - 63, 0, EVENT_FR_GAP_MARKER, 0
                )
                result.count += 1
                n = end - 55
            var pre, entry = self.begin_copy(n)
            if not self.finish_copy(result, n, pre, entry):
                break
            n += 1
        return result^
