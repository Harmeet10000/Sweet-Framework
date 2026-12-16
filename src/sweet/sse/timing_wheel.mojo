"""Core-local millisecond wheel. Each advance returns at most one detached event."""
from std.collections import Optional
from std.bit import count_trailing_zeros


struct TimerPriority:
    comptime Normal = 0
    comptime System = 1


struct TimerError:
    comptime OK = 0
    comptime StaleHandle = 1
    comptime Full = 2
    comptime DeadlineExceedsHorizon = 3


@fieldwise_init
struct TimerHandle(ImplicitlyCopyable):
    var index: Int
    var gen: UInt32
    var error: Int


@fieldwise_init
struct TimerNode(ImplicitlyCopyable):
    var deadline_ms: Int
    var owner: Int
    var prev: Int32
    var next: Int32
    var bucket: Int32
    var gen: UInt32


struct TimerWheel(Movable):
    var nodes: List[TimerNode]
    var heads: List[Int32]
    var bits: List[UInt64]
    var free: Int
    var remaining: Int
    var reserve: Int
    var cursor_ms: Int

    def __init__(out self, capacity: Int, start: Int = 0):
        self.nodes = List[TimerNode](capacity=capacity)
        self.heads = List[Int32](length=8192, fill=-1)
        self.bits = List[UInt64](length=128, fill=0)
        self.remaining = capacity
        self.reserve = (capacity + 19) // 20
        self.cursor_ms = start
        self.free = -1
        for i in range(capacity):
            self.nodes.append(TimerNode(0, 0, -1, Int32(self.free), -1, 1))
            self.free = i

    def _link(mut self, i: Int, deadline: Int):
        var t = max(deadline, self.cursor_ms)
        var level = 0
        while level < 3 and t - self.cursor_ms >= (1 << (11 * (level + 1))):
            level += 1
        var b = level * 2048 + ((t >> (11 * level)) & 2047)
        var head = self.heads[b]
        self.nodes[i].deadline_ms = t
        self.nodes[i].bucket = Int32(b)
        self.nodes[i].prev = -1
        self.nodes[i].next = head
        if head >= 0:
            self.nodes[Int(head)].prev = Int32(i)
        self.heads[b] = Int32(i)
        self.bits[b >> 6] |= UInt64(1) << UInt64(b & 63)

    def _unlink(mut self, i: Int):
        var n = self.nodes[i]
        var b = Int(n.bucket)
        if n.prev < 0:
            self.heads[b] = n.next
            if n.next < 0:
                self.bits[b >> 6] &= ~(UInt64(1) << UInt64(b & 63))
        else:
            self.nodes[Int(n.prev)].next = n.next
        if n.next >= 0:
            self.nodes[Int(n.next)].prev = n.prev
        self.nodes[i].bucket = -1

    def add_timer(
        mut self,
        deadline: Int,
        owner: Int,
        priority: Int = TimerPriority.Normal,
    ) -> TimerHandle:
        if deadline - self.cursor_ms >= 1 << 44:
            return TimerHandle(-1, 0, TimerError.DeadlineExceedsHorizon)
        if self.free < 0 or (
            priority != TimerPriority.System and self.remaining <= self.reserve
        ):
            return TimerHandle(-1, 0, TimerError.Full)
        var i = self.free
        self.free = Int(self.nodes[i].next)
        self.remaining -= 1
        self.nodes[i].owner = owner
        self._link(i, deadline)
        return TimerHandle(i, self.nodes[i].gen, 0)

    def valid(self, h: TimerHandle) -> Bool:
        return (
            h.index >= 0
            and h.index < len(self.nodes)
            and self.nodes[h.index].bucket >= 0
            and self.nodes[h.index].gen == h.gen
        )

    def rearm(mut self, h: TimerHandle, deadline: Int) -> Int:
        if not self.valid(h):
            return TimerError.StaleHandle
        if deadline - self.cursor_ms >= 1 << 44:
            return TimerError.DeadlineExceedsHorizon
        self._unlink(h.index)
        self._link(h.index, deadline)
        return 0

    def stop_timer(mut self, h: TimerHandle) -> Int:
        if not self.valid(h):
            return TimerError.StaleHandle
        var i = h.index
        self._unlink(i)
        self.nodes[i].gen = max(UInt32(1), h.gen + 1)
        self.nodes[i].next = Int32(self.free)
        self.free = i
        self.remaining += 1
        return 0

    def _next(self, level: Int) -> Int:
        # Overflow buckets represent the next boundary, including a full
        # rotation when the bucket number equals the current coarse tick.
        var shift = level * 11
        var first = (self.cursor_ms >> shift) + Int(level != 0)
        var word = first >> 6
        for k in range(33):
            var mask = self.bits[level * 32 + ((word + k) & 31)]
            if k == 0:
                mask &= ~UInt64(0) << UInt64(first & 63)
            if mask != 0:
                return (
                    ((word + k) << 6) + Int(count_trailing_zeros(mask))
                ) << shift
        return Int.MAX

    def advance(mut self, now: Int) -> Optional[TimerNode]:
        while now >= self.cursor_ms:
            var when = Int.MAX
            var due = 0
            for level in range(4):
                var t = self._next(level)
                if t < when:
                    when = t
                    due = 0
                if t == when:
                    due |= 1 << level
            if when > now or when == Int.MAX:
                self.cursor_ms = now
                break
            self.cursor_ms = when
            # Snapshot ties before moving the cursor. A second _next call
            # would otherwise skip the coincident lower-level boundary.
            for level in range(3, 0, -1):
                if due & (1 << level):
                    var b = level * 2048 + ((when >> (11 * level)) & 2047)
                    while self.heads[b] >= 0:
                        var i = Int(self.heads[b])
                        var deadline = self.nodes[i].deadline_ms
                        self._unlink(i)
                        self._link(i, deadline)
            var head = Int(self.heads[when & 2047])
            if head >= 0:
                var event = self.nodes[head]
                _ = self.stop_timer(TimerHandle(head, event.gen, 0))
                return event
        return None
