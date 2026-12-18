"""Each queued event owns a lease until its final byte is sent or cancelled."""
from sweet.sse.event import ReplayLease, ReplayRing


struct SseConnection(Movable):
    var active: Bool
    var prefix: List[UInt8]
    var leases: List[ReplayLease]
    var sent: Int

    def __init__(out self):
        self.active = True
        self.prefix = List[UInt8](
            "HTTP/1.1 200 OK\r\nContent-Type:"
            " text/event-stream\r\nCache-Control: no-cache\r\nConnection:"
            " close\r\n\r\n".as_bytes()
        )
        self.leases = []
        self.sent = 0

    def want_write(self) -> Bool:
        return len(self.prefix) > 0 or len(self.leases) > 0

    def heartbeat(mut self):
        if self.active and not self.want_write():
            self.prefix.extend(": keepalive\n\n".as_bytes())

    def advance(mut self, mut ring: ReplayRing, count: Int):
        self.sent += count
        var size = len(self.prefix)
        if size == 0:
            size = len(ring.slots[self.leases[0].slot].payload)
        if self.sent == size:
            self.sent = 0
            if len(self.prefix):
                self.prefix.clear()
            else:
                _ = ring.release(self.leases.pop(0))

    def disconnect(mut self, mut ring: ReplayRing):
        while len(self.leases):
            _ = ring.release(self.leases.pop())
        self.active = False
        self.prefix.clear()
        self.sent = 0
