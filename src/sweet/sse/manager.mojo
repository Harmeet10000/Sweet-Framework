"""One shared replay window and heartbeat timer per topic."""
from sweet.sse.connection import SseConnection
from sweet.sse.event import ReplayRing, SseEvent, ReplayPushResult
from sweet.sse.timing_wheel import TimerWheel, TimerPriority
from sweet.http.request import HttpRequest


struct SseTopicManager(Movable):
    var ring: ReplayRing
    var peers: List[SseConnection]
    var capacity: Int
    var wheel: TimerWheel
    var interval: Int

    def __init__(
        out self,
        capacity: Int,
        history: Int = 64,
        max_bytes: Int = 1048576,
        interval: Int = 15000,
        start: Int = 0,
    ):
        self.ring = ReplayRing(history, max_bytes)
        self.peers = []
        self.capacity = capacity
        self.interval = max(1, min(interval, (1 << 44) - 1))
        self.wheel = TimerWheel(1, start)
        _ = self.wheel.add_timer(start + self.interval, 0, TimerPriority.System)

    def tick(mut self, now: Int):
        if self.wheel.advance(now) is not None:
            for i in range(len(self.peers)):
                self.peers[i].heartbeat()
            _ = self.wheel.advance(now)
            _ = self.wheel.add_timer(
                now + self.interval, 0, TimerPriority.System
            )

    def subscribe(mut self, request: HttpRequest) -> Int:
        var i = 0
        while i < len(self.peers) and self.peers[i].active:
            i += 1
        if i >= self.capacity:
            return -1
        var peer = SseConnection()
        var last = request.get_header("last-event-id")
        if last is not None and last.value() != "":
            var suffix = self.ring.replay_after(last.value())
            for k in range(len(suffix.events)):
                ref event = suffix.events[k]
                peer.leases.append(self.ring.acquire(event.seq))
        if i == len(self.peers):
            self.peers.append(peer^)
        else:
            self.peers[i] = peer^
        return i

    def publish(mut self, event: SseEvent) -> ReplayPushResult:
        var result = self.ring.push(event)
        if result.ok():
            for i in range(len(self.peers)):
                if self.peers[i].active:
                    self.peers[i].leases.append(self.ring.acquire(result.seq))
        return result^

    def disconnect(mut self, i: Int):
        self.peers[i].disconnect(self.ring)
