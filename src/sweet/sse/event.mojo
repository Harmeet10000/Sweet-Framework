"""Pure-Mojo WHATWG SSE event encoder and refcounted replay ring."""

from std.collections import List, Span


comptime SSE_MAX_ID_BYTES = 128

comptime REPLAY_OK = UInt8(0)
comptime REPLAY_BACKPRESSURE = UInt8(1)
comptime REPLAY_TOO_LARGE = UInt8(2)


struct SseEvent(Movable):
    var id: String
    var event: String
    var data: List[UInt8]
    var retry_ms: UInt32
    var has_id: Bool
    var has_event: Bool
    var has_retry: Bool
    var is_comment: Bool

    def __init__(
        out self,
        data: String = "",
        id: String = "",
        event: String = "",
        retry_ms: UInt32 = 0,
        has_id: Bool = False,
        has_event: Bool = False,
        has_retry: Bool = False,
        is_comment: Bool = False,
    ):
        self.id = id
        self.event = event
        self.data = List[UInt8](data.as_bytes())
        self.retry_ms = retry_ms
        self.has_id = has_id
        self.has_event = has_event
        self.has_retry = has_retry
        self.is_comment = is_comment


struct SanitizedId(Copyable, Movable):
    var value: String
    var present: Bool

    def __init__(out self, value: String = "", present: Bool = False):
        self.value = value
        self.present = present


def _sanitize_single_line(value: String) -> String:
    var out = List[UInt8]()
    for b in value.as_bytes():
        if b != UInt8(13) and b != UInt8(10):
            out.append(b)
    try:
        return String(from_utf8=out)
    except:
        return String()


def _contains_nul(value: String) -> Bool:
    for b in value.as_bytes():
        if b == UInt8(0):
            return True
    return False


def _byte_span_to_string(data: List[UInt8], count: Int) -> String:
    try:
        return String(from_utf8=data[:count])
    except:
        return String()


struct SseEncoder:
    comptime MAX_ID_BYTES: Int = 128

    @staticmethod
    def effective_id(id: String, has_id: Bool) -> SanitizedId:
        if not has_id:
            return SanitizedId("", False)
        if _contains_nul(id):
            return SanitizedId("", False)
        if id.byte_length() > SseEncoder.MAX_ID_BYTES:
            return SanitizedId("", False)
        var clean = _sanitize_single_line(id)
        if clean.byte_length() > SseEncoder.MAX_ID_BYTES:
            return SanitizedId("", False)
        return SanitizedId(clean, True)

    @staticmethod
    def encode(event: SseEvent) -> List[UInt8]:
        var out = List[UInt8]()
        if event.is_comment:
            if len(event.data) == 0:
                out.extend(":\n".as_bytes())
            else:
                var i = 0
                var start = 0
                var n = len(event.data)
                while i < n:
                    var b = event.data[i]
                    if b == UInt8(13) or b == UInt8(10):
                        out.extend(": ".as_bytes())
                        out.extend(event.data[start:i])
                        out.append(UInt8(10))
                        if b == UInt8(13) and i + 1 < n and event.data[
                            i + 1
                        ] == UInt8(10):
                            i += 2
                        else:
                            i += 1
                        start = i
                    else:
                        i += 1
                out.extend(": ".as_bytes())
                out.extend(event.data[start:n])
                out.append(UInt8(10))
            out.append(UInt8(10))
            return out^

        var eid = SseEncoder.effective_id(event.id, event.has_id)
        if eid.present:
            out.extend("id: ".as_bytes())
            out.extend(eid.value.as_bytes())
            out.append(UInt8(10))

        if event.has_event:
            var clean_event = _sanitize_single_line(event.event)
            if clean_event.byte_length() > 0:
                out.extend("event: ".as_bytes())
                out.extend(clean_event.as_bytes())
                out.append(UInt8(10))

        if len(event.data) == 0:
            out.extend("data:\n".as_bytes())
        else:
            var i = 0
            var start = 0
            var n = len(event.data)
            while i < n:
                var b = event.data[i]
                if b == UInt8(13) or b == UInt8(10):
                    out.extend("data: ".as_bytes())
                    out.extend(event.data[start:i])
                    out.append(UInt8(10))
                    if b == UInt8(13) and i + 1 < n and event.data[
                        i + 1
                    ] == UInt8(10):
                        i += 2
                    else:
                        i += 1
                    start = i
                else:
                    i += 1
            out.extend("data: ".as_bytes())
            out.extend(event.data[start:n])
            out.append(UInt8(10))

        if event.has_retry:
            out.extend("retry: ".as_bytes())
            out.extend(String(Int(event.retry_ms)).as_bytes())
            out.append(UInt8(10))

        out.append(UInt8(10))
        return out^


struct ReplayLease(Copyable, Movable):
    var slot: Int
    var seq: UInt64
    var valid: Bool

    def __init__(out self, slot: Int = -1, seq: UInt64 = 0, valid: Bool = False):
        self.slot = slot
        self.seq = seq
        self.valid = valid


struct ReplayPushResult(Copyable, Movable):
    var status: UInt8
    var seq: UInt64
    var evicted: Int

    def __init__(
        out self, status: UInt8 = REPLAY_OK, seq: UInt64 = 0, evicted: Int = 0
    ):
        self.status = status
        self.seq = seq
        self.evicted = evicted

    def ok(self) -> Bool:
        return self.status == REPLAY_OK


struct ReplaySnapshot(Movable):
    var seq: UInt64
    var id: String
    var has_id: Bool
    var payload: List[UInt8]

    def __init__(
        out self,
        seq: UInt64,
        id: String,
        has_id: Bool,
        payload: List[UInt8],
    ):
        self.seq = seq
        self.id = id.copy()
        self.has_id = has_id
        self.payload = List[UInt8](payload)


struct ReplaySuffix(Movable):
    var found: Bool
    var events: List[ReplaySnapshot]

    def __init__(out self):
        self.found = False
        self.events = List[ReplaySnapshot]()


struct ReplaySlot(Movable):
    var valid: Bool
    var refcount: UInt32
    var seq: UInt64
    var has_id: Bool
    var id: String
    var payload: List[UInt8]

    def __init__(out self):
        self.valid = False
        self.refcount = 0
        self.seq = 0
        self.has_id = False
        self.id = String()
        self.payload = List[UInt8]()


struct ReplayRing(Movable):
    var capacity: Int
    var max_bytes: Int
    var slots: List[ReplaySlot]
    var head: Int
    var count: Int
    var total_bytes: Int
    var next_seq: UInt64

    def __init__(
        out self,
        capacity: Int = 64,
        max_bytes: Int = 1_048_576,
    ):
        self.capacity = max(0, capacity)
        self.max_bytes = max(0, max_bytes)
        self.slots = List[ReplaySlot]()
        for _ in range(self.capacity):
            self.slots.append(ReplaySlot())
        self.head = 0
        self.count = 0
        self.total_bytes = 0
        self.next_seq = 0

    def entry_count(self) -> Int:
        return self.count

    def byte_count(self) -> Int:
        return self.total_bytes

    def has_seq(self, seq: UInt64) -> Bool:
        for k in range(self.count):
            var idx = (self.head + k) % self.capacity
            if self.slots[idx].valid and self.slots[idx].seq == seq:
                return True
        return False

    def refcount_for(self, seq: UInt64) -> UInt32:
        for k in range(self.count):
            var idx = (self.head + k) % self.capacity
            if self.slots[idx].valid and self.slots[idx].seq == seq:
                return self.slots[idx].refcount
        return 0

    def push(mut self, event: SseEvent) -> ReplayPushResult:
        if self.capacity <= 0:
            return ReplayPushResult(REPLAY_BACKPRESSURE, 0, 0)
        var eid = SseEncoder.effective_id(event.id, event.has_id)
        var payload = SseEncoder.encode(event)
        var payload_len = len(payload)
        if payload_len > self.max_bytes:
            return ReplayPushResult(REPLAY_TOO_LARGE, 0, 0)

        var evict_n = 0
        var remaining = self.total_bytes
        if self.count == self.capacity:
            evict_n = 1
            var head_idx = self.head
            remaining -= len(self.slots[head_idx].payload)
        while (
            evict_n < self.count
            and remaining + payload_len > self.max_bytes
        ):
            var idx = (self.head + evict_n) % self.capacity
            remaining -= len(self.slots[idx].payload)
            evict_n += 1

        for i in range(evict_n):
            var idx = (self.head + i) % self.capacity
            if self.slots[idx].valid and self.slots[idx].refcount > 0:
                return ReplayPushResult(REPLAY_BACKPRESSURE, 0, 0)

        for _ in range(evict_n):
            var idx = self.head
            self.total_bytes -= len(self.slots[idx].payload)
            self.slots[idx].valid = False
            self.slots[idx].refcount = 0
            self.slots[idx].seq = 0
            self.slots[idx].has_id = False
            self.slots[idx].id = String()
            self.slots[idx].payload.clear()
            self.head = (self.head + 1) % self.capacity
            self.count -= 1

        var idx = (self.head + self.count) % self.capacity
        var seq = self.next_seq
        self.slots[idx].valid = True
        self.slots[idx].refcount = 0
        self.slots[idx].seq = seq
        self.slots[idx].has_id = eid.present
        self.slots[idx].id = eid.value.copy()
        self.slots[idx].payload = payload^
        self.count += 1
        self.total_bytes += payload_len
        self.next_seq += 1
        return ReplayPushResult(REPLAY_OK, seq, evict_n)

    def acquire(mut self, seq: UInt64) -> ReplayLease:
        for k in range(self.count):
            var idx = (self.head + k) % self.capacity
            if self.slots[idx].valid and self.slots[idx].seq == seq:
                self.slots[idx].refcount += 1
                return ReplayLease(idx, seq, True)
        return ReplayLease(-1, 0, False)

    def release(mut self, lease: ReplayLease) -> Bool:
        if not lease.valid:
            return False
        if lease.slot < 0 or lease.slot >= self.capacity:
            return False
        if not self.slots[lease.slot].valid:
            return False
        if self.slots[lease.slot].seq != lease.seq:
            return False
        if self.slots[lease.slot].refcount == 0:
            return False
        self.slots[lease.slot].refcount -= 1
        return True

    def snapshot(self) -> List[ReplaySnapshot]:
        var out = List[ReplaySnapshot]()
        for k in range(self.count):
            var idx = (self.head + k) % self.capacity
            out.append(
                ReplaySnapshot(
                    self.slots[idx].seq,
                    self.slots[idx].id,
                    self.slots[idx].has_id,
                    self.slots[idx].payload,
                )
            )
        return out^

    def replay_after(self, last_id: String) -> ReplaySuffix:
        var result = ReplaySuffix()
        if self.count == 0:
            return result^
        var found_index = -1
        for k in range(self.count):
            var idx = (self.head + k) % self.capacity
            if (
                self.slots[idx].valid
                and self.slots[idx].has_id
                and self.slots[idx].id == last_id
            ):
                found_index = k
        if found_index < 0:
            return result^
        result.found = True
        for k in range(found_index + 1, self.count):
            var idx = (self.head + k) % self.capacity
            result.events.append(
                ReplaySnapshot(
                    self.slots[idx].seq,
                    self.slots[idx].id,
                    self.slots[idx].has_id,
                    self.slots[idx].payload,
                )
            )
        return result^
