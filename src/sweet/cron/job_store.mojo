"""Fixed core-local job storage. Handles survive pause but never retirement."""
from sweet.sse.timing_wheel import TimerHandle
from .expression import CronExpr
from std.collections import Optional


struct JobState:
    comptime Idle = 0
    comptime Active = 1
    comptime Paused = 2
    comptime Removing = 3


struct Misfire:
    comptime fire_now = 0
    comptime skip = 1
    comptime coalesce = 2


@fieldwise_init
struct JobHandle(ImplicitlyCopyable):
    var index: Int
    var gen: UInt32


struct JobSlot(Movable):
    var gen: UInt32
    var state: Int
    var next_free: Int
    var in_flight: Int
    var max_instances: Int
    var policy: Int
    var grace_ms: Int
    var pending: Int
    var last_fired_civil_ms: Int
    var last_fired_fold: Int
    var watermark: Int
    var misfires: Int
    var overruns: Int
    var timer: TimerHandle
    var next_ms: Int
    var period: Int
    var cron: Optional[CronExpr]

    def __init__(out self, link: Int, gen: UInt32 = 1):
        self.gen = gen
        self.next_free = link
        self.state = JobState.Idle
        self.in_flight = 0
        self.max_instances = 1
        self.policy = Misfire.fire_now
        self.grace_ms = 60000
        self.pending = -1
        self.last_fired_civil_ms = -1
        self.last_fired_fold = 0
        self.watermark = -1
        self.misfires = 0
        self.overruns = 0
        self.timer = TimerHandle(-1, 0, 0)
        self.next_ms = -1
        self.period = 0
        self.cron = None

    def accept(mut self, due: Int, now: Int, missed: Bool) -> Bool:
        var full = self.in_flight >= self.max_instances
        if full or missed:
            self.misfires += 1
            self.overruns += Int(full)
            if self.policy == Misfire.skip or (
                self.policy == Misfire.fire_now and now - due > self.grace_ms
            ):
                return False
            if full:
                self.pending = due
                return False
        self.in_flight += 1
        if self.cron:
            self.last_fired_civil_ms = due
            self.last_fired_fold = 0
        return True


struct JobSlotPool(Movable):
    var slots: List[JobSlot]
    var free: Int

    def __init__(out self, capacity: Int):
        self.slots = List[JobSlot](capacity=capacity)
        self.free = capacity - 1
        for i in range(capacity):
            self.slots.append(JobSlot(i - 1))

    def valid(self, h: JobHandle) -> Bool:
        return (
            0 <= h.index < len(self.slots)
            and self.slots[h.index].gen == h.gen
            and self.slots[h.index].state != JobState.Idle
        )

    def allocate(
        mut self, limit: Int, policy: Int, grace: Int
    ) raises -> JobHandle:
        if (
            self.free < 0
            or limit < 1
            or limit > 255
            or grace < 0
            or policy < 0
            or policy > 2
        ):
            raise Error("invalid job or exhausted pool")
        var i = self.free
        self.free = self.slots[i].next_free
        self.slots[i].state = JobState.Active
        self.slots[i].max_instances = limit
        self.slots[i].policy = policy
        self.slots[i].grace_ms = grace
        return JobHandle(i, self.slots[i].gen)

    def retire(mut self, i: Int):
        var gen = self.slots[i].gen
        self.slots[i] = JobSlot(self.free, max(UInt32(1), gen + 1))
        self.free = i
