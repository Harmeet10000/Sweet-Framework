"""Single-owner scheduling. The driver supplies local wall time, fold and lease."""
from std.atomic import Atomic, Ordering
from std.collections import Optional
from sweet.sse.timing_wheel import TimerWheel
from .job_store import JobHandle, JobSlotPool, JobState, Misfire
from .expression import CronExpr, IntervalTrigger

comptime TTL_MASK = (1 << 48) - 1


struct LeadershipCell(Movable):
    var word: Atomic[UInt64]

    def __init__(out self):
        self.word = Atomic[UInt64](0)

    def publish(mut self, epoch: UInt16, until: Int):
        var ttl = until if 0 < until <= TTL_MASK else 0
        self.word.store[ordering=Ordering.RELEASE](
            (UInt64(epoch) << 48) | UInt64(ttl)
        )

    def verified(self, mono: Int) -> Bool:
        return mono >= 0 and mono < Int(
            self.word.load[ordering=Ordering.ACQUIRE]() & UInt64(TTL_MASK)
        )


@fieldwise_init
struct TestClock(ImplicitlyCopyable):
    var mono: Int
    var wall: Int
    var fold: Int


@fieldwise_init
struct TestRandom(ImplicitlyCopyable):
    var seed: UInt64

    def offset(mut self, period: Int) -> Int:
        self.seed = self.seed * 6364136223846793005 + 1
        return Int((self.seed >> 1) % UInt64(period))


struct JobScheduler(Movable):
    var pool: JobSlotPool
    var wheel: TimerWheel
    var clock: TestClock
    var random: TestRandom
    var leadership: LeadershipCell
    var frozen: Bool

    def __init__(out self, capacity: Int, clock: TestClock, random: TestRandom):
        self.pool = JobSlotPool(capacity)
        self.wheel = TimerWheel(capacity + (capacity + 18) // 19, clock.mono)
        self.clock = clock
        self.random = random
        self.leadership = LeadershipCell()
        self.frozen = False

    def _arm(mut self, i: Int) raises:
        var t = self.pool.slots[i].next_ms
        if self.pool.slots[i].cron:
            t = self.clock.mono + max(0, t - self.clock.wall)
        var timer = self.wheel.add_timer(t, i)
        if timer.error:
            raise Error("unable to arm job")
        self.pool.slots[i].timer = timer

    def add_interval(
        mut self,
        every: Int,
        limit: Int = 1,
        policy: Int = Misfire.fire_now,
        grace: Int = 60000,
        jitter: Bool = False,
    ) raises -> JobHandle:
        if every < 1 or every >= 1 << 44:
            raise Error("invalid interval")
        var h = self.pool.allocate(limit, policy, grace)
        self.pool.slots[h.index].period = every
        self.pool.slots[h.index].next_ms = self.clock.mono + (
            self.random.offset(every) if jitter else every
        )
        self._arm(h.index)
        return h

    def add_cron(
        mut self,
        expr: CronExpr,
        limit: Int = 1,
        policy: Int = Misfire.fire_now,
        grace: Int = 60000,
    ) raises -> JobHandle:
        var t = expr.next_fire(self.clock.wall)
        var h = self.pool.allocate(limit, policy, grace)
        self.pool.slots[h.index].cron = expr.copy()
        self.pool.slots[h.index].next_ms = t
        self._arm(h.index)
        return h

    def adjust(mut self, clock: TestClock, gap_start: Int = -1) raises:
        """For a DST gap the driver marks [gap_start, clock.wall) nonexistent.
        """
        if clock.mono < self.clock.mono:
            raise Error("monotonic clock regressed")
        var skew = clock.wall - self.clock.wall != clock.mono - self.clock.mono
        self.clock = clock
        if skew or gap_start >= 0:
            for i in range(len(self.pool.slots)):
                ref job = self.pool.slots[i]
                if job.state == JobState.Active and job.cron:
                    if gap_start >= 0 and gap_start <= job.next_ms < clock.wall:
                        var next_time = job.cron.value().next_fire(
                            clock.wall - 1
                        )
                        self.pool.slots[i].next_ms = next_time
                    var t = clock.mono + max(
                        0, self.pool.slots[i].next_ms - clock.wall
                    )
                    if self.wheel.rearm(self.pool.slots[i].timer, t):
                        raise Error("clock adjustment outside wheel")

    def pause(mut self, h: JobHandle):
        if (
            self.pool.valid(h)
            and self.pool.slots[h.index].state == JobState.Active
        ):
            _ = self.wheel.stop_timer(self.pool.slots[h.index].timer)
            self.pool.slots[h.index].state = JobState.Paused
            self.pool.slots[h.index].pending = -1

    def resume(mut self, h: JobHandle) raises:
        if (
            self.pool.valid(h)
            and self.pool.slots[h.index].state == JobState.Paused
        ):
            self._arm(h.index)
            self.pool.slots[h.index].state = JobState.Active

    def remove(mut self, h: JobHandle):
        if not self.pool.valid(h):
            return
        self.pause(h)
        if self.pool.slots[h.index].in_flight:
            self.pool.slots[h.index].state = JobState.Removing
        else:
            self.pool.retire(h.index)

    def freeze_dispatch(mut self):
        self.frozen = True
        self.leadership.publish(0, 0)

    def poll(mut self) raises -> Optional[JobHandle]:
        while not self.frozen:
            var event = self.wheel.advance(self.clock.mono)
            if not event:
                break
            var i = event.value().owner
            var due = self.pool.slots[i].next_ms
            var civil = Bool(self.pool.slots[i].cron)
            var now = self.clock.wall if civil else self.clock.mono
            if now < due:
                self._arm(i)
                continue
            if civil:
                self.pool.slots[i].next_ms = (
                    self.pool.slots[i].cron.value().next_fire(now)
                )
            else:
                var grid = IntervalTrigger(due, self.pool.slots[i].period)
                self.pool.slots[i].next_ms = grid.next_fire(now)
            self._arm(i)
            if due <= self.pool.slots[i].watermark:
                continue
            self.pool.slots[i].watermark = due
            if (civil and self.clock.fold != 0) or not self.leadership.verified(
                self.clock.mono
            ):
                continue
            if self.pool.slots[i].accept(due, now, now > due):
                return JobHandle(i, self.pool.slots[i].gen)
        return None

    def run_finished(mut self, h: JobHandle) -> Bool:
        """True transfers one already-counted deferred run to the caller."""
        var i = h.index
        if not self.pool.valid(h) or self.pool.slots[i].in_flight == 0:
            return False
        self.pool.slots[i].in_flight -= 1
        if (
            self.pool.slots[i].state == JobState.Removing
            and self.pool.slots[i].in_flight == 0
        ):
            self.pool.retire(i)
            return False
        var due = self.pool.slots[i].pending
        self.pool.slots[i].pending = -1
        if (
            due < 0
            or self.frozen
            or self.pool.slots[i].state != JobState.Active
            or not self.leadership.verified(self.clock.mono)
        ):
            return False
        var now = self.clock.mono
        if self.pool.slots[i].cron:
            now = self.clock.wall
            if self.clock.fold or now < due:
                return False
        if (
            self.pool.slots[i].policy == Misfire.fire_now
            and now - due > self.pool.slots[i].grace_ms
        ):
            return False
        return self.pool.slots[i].accept(due, now, False)

    def inline_run[handler: def() raises thin -> None](mut self) raises -> Bool:
        var run = self.poll()
        if not run:
            return False
        # A synchronous handler cannot poll this same mutably borrowed
        # scheduler. No new pending occurrence can arrive during the call.
        try:
            handler()
        finally:
            _ = self.run_finished(run.value())
        return True
