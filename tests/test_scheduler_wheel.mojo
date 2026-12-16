from sweet.cron.scheduler import JobScheduler, TestClock, TestRandom
from sweet.cron.job_store import Misfire, JobState
from sweet.cron.expression import (
    CronExpr,
    CalendarIntervalTrigger,
    IntervalTrigger,
    AndTrigger,
    OrTrigger,
    DateTrigger,
    civil_ms,
)
from sweet.sse.timing_wheel import (
    TimerWheel,
    TimerPriority,
    TimerError,
    TimerHandle,
)
from std.testing import assert_equal, assert_true


def test_triggers() raises:
    var w = TimerWheel(100)
    var h = w.add_timer(2048, 7)
    assert_equal(w.rearm(h, 2049), 0)
    assert_equal(w.advance(2049).value().owner, 7)
    assert_equal(w.stop_timer(h), TimerError.StaleHandle)
    var leap = CronExpr.parse("0 0 29 2 *")
    assert_equal(leap.next_fire(civil_ms(2096, 2, 29)), civil_ms(2104, 2, 29))
    var cal = CalendarIntervalTrigger(2023, 1, 31, 1)
    assert_equal(cal.next_fire(civil_ms(2023, 2, 28)), civil_ms(2023, 3, 31))
    var both = AndTrigger[IntervalTrigger, IntervalTrigger](
        IntervalTrigger(1, 3), IntervalTrigger(2, 5)
    )
    assert_equal(both.next_fire(0), 7)
    var either = OrTrigger[DateTrigger, IntervalTrigger](
        DateTrigger(1), IntervalTrigger(2, 5)
    )
    assert_equal(either.next_fire(1), 2)
    var s = JobScheduler(2, TestClock(0, 0, 0), TestRandom(3))
    s.leadership.publish(1, 100)
    var job = s.add_interval(10)
    s.adjust(TestClock(10, 10, 0))
    assert_equal(s.poll().value().index, job.index)
    assert_true(not s.run_finished(job))


def test_wheel() raises:
    var w = TimerWheel(3000, 1983)
    var ids = List[TimerHandle]()
    var deadlines = List[Int]()
    var seen = List[Bool](length=2600, fill=False)
    for i in range(2600):
        var d = 1983 + ((i * 7919) % 2048)
        if i % 4:
            d += 1 << (11 * (i % 4))
        var h = w.add_timer(d, i)
        assert_equal(h.error, 0)
        assert_equal(Int(w.nodes[h.index].bucket) // 2048, i % 4)
        ids.append(h)
        deadlines.append(d)
    for i in range(0, 2600, 7):
        assert_equal(w.stop_timer(ids[i]), 0)
        assert_equal(w.stop_timer(ids[i]), TimerError.StaleHandle)
    for i in range(1, 2600, 14):
        assert_equal(w.rearm(ids[i], 2047 + i % 2), 0)
        deadlines[i] = 2047 + i % 2
    var last = 1983
    while True:
        var event = w.advance(1 << 44)
        if not event:
            break
        var i = event.value().owner
        assert_true(not seen[i] and i % 7 != 0)
        assert_equal(w.cursor_ms, deadlines[i])
        assert_true(w.cursor_ms >= last)
        last = w.cursor_ms
        seen[i] = True
    for i in range(2600):
        assert_equal(seen[i], i % 7 != 0)
    assert_equal(w.remaining, 3000)

    var tie = TimerWheel(20)
    var boundary = 1 << 33
    _ = tie.add_timer(boundary + 3, 3)
    assert_true(not tie.advance(boundary - (1 << 22)))
    _ = tie.add_timer(boundary + 2, 2)
    assert_true(not tie.advance(boundary - 2048))
    _ = tie.add_timer(boundary + 1, 1)
    _ = tie.add_timer(boundary, 0)
    for i in range(4):
        assert_equal(tie.advance(boundary + i).value().owner, i)

    var wrap = TimerWheel(20, 2046)
    for i in range(19):
        assert_equal(wrap.add_timer(2047 + i, i).error, 0)
    assert_equal(wrap.add_timer(2046, 99).error, TimerError.Full)
    wrap.nodes[wrap.free].gen = UInt32.MAX
    var old = wrap.add_timer(1, 42, TimerPriority.System)
    assert_equal(wrap.advance(2046).value().owner, 42)
    assert_equal(wrap.nodes[old.index].gen, UInt32(1))
    var fresh = wrap.add_timer(2046, 43, TimerPriority.System)
    assert_equal(fresh.index, old.index)
    assert_equal(wrap.stop_timer(old), TimerError.StaleHandle)
    assert_equal(wrap.advance(2046).value().owner, 43)
    for i in range(19):
        assert_equal(wrap.advance(2047 + i).value().owner, i)
    assert_equal(
        wrap.add_timer(wrap.cursor_ms + (1 << 44), 1).error,
        TimerError.DeadlineExceedsHorizon,
    )


def test_parser() raises:
    var invalid: List[String] = [
        "0 0 31 2 *",
        "0 0 31 4,6,9,11 *",
        "*/0 * * * *",
        "0 0 * * 8",
        "0 0 1 * *\n",
        "0 0 1 *",
        "0 0 1 * 1,",
        "0 0 1 * 2-1",
    ]
    for s in invalid:
        var rejected = False
        try:
            _ = CronExpr.parse(s)
        except:
            rejected = True
        assert_true(rejected)
    var mondays = CronExpr.parse("0 0 30 2 1")
    assert_equal(mondays.next_fire(civil_ms(2024, 2, 1)), civil_ms(2024, 2, 5))
    var sun = CronExpr.parse("5,15-45/10 2-4 * * 7")
    assert_equal(
        sun.next_fire(civil_ms(2024, 2, 4) + 135 * 60000),
        civil_ms(2024, 2, 4) + 145 * 60000,
    )
    var all = CronExpr.parse("0 0 1-31 * 0")
    assert_equal(all.next_fire(civil_ms(2024, 2, 4)), civil_ms(2024, 2, 5))
    var cal = CalendarIntervalTrigger(2023, 1, 31, 1)
    assert_equal(cal.occurrence(1), civil_ms(2023, 2, 28))
    assert_equal(cal.occurrence(2), civil_ms(2023, 3, 31))
    var rejected = False
    try:
        _ = AndTrigger[IntervalTrigger, IntervalTrigger](
            IntervalTrigger(0, 2), IntervalTrigger(1, 2)
        )
    except:
        rejected = True
    assert_true(rejected)


def abort_handler() raises:
    raise Error("abort")


def test_jobs() raises:
    for p in range(4):
        var s = JobScheduler(1, TestClock(0, 0, 0), TestRandom(42))
        s.leadership.publish(1, 1000)
        var h = s.add_interval(10, 2, p % 3, 3)
        for tick in range(1, 5):
            s.adjust(TestClock(tick * 10, tick * 10, 0))
            assert_equal(Bool(s.poll()), tick <= 2)
        assert_equal(s.pool.slots[0].in_flight, 2)
        assert_equal(s.pool.slots[0].overruns, 2)
        assert_equal(s.pool.slots[0].misfires, 2)
        s.adjust(TestClock(43 if p == 0 else 44, 44, 0))
        var deferred = s.run_finished(h)
        assert_equal(deferred, p == 0 or p == 2)
        if deferred:
            assert_true(not s.run_finished(h))
        s.pause(h)
        assert_true(not s.run_finished(h))
        assert_equal(s.pool.slots[0].state, JobState.Paused)
        assert_equal(s.pool.slots[0].in_flight, 0)
        s.resume(h)
        for tick in range(5, 7):
            s.adjust(TestClock(tick * 10, tick * 10, 0))
            assert_true(Bool(s.poll()))
        s.remove(h)
        assert_true(not s.run_finished(h))
        assert_equal(s.pool.slots[0].state, JobState.Removing)
        assert_equal(s.pool.free, -1)
        assert_true(not s.run_finished(h))
        assert_equal(s.pool.slots[0].state, JobState.Idle)
        var new_job = s.add_interval(10)
        s.remove(h)
        assert_true(s.pool.valid(new_job))
        s.adjust(TestClock(70, 70, 0))
        var aborted = False
        try:
            _ = s.inline_run[abort_handler]()
        except:
            aborted = True
        assert_true(aborted)
        assert_equal(s.pool.slots[0].in_flight, 0)


def test_clock() raises:
    var s = JobScheduler(3, TestClock(0, 0, 0), TestRandom(1))
    s.leadership.publish(65535, 100)
    var h = s.add_cron(CronExpr.parse("* * * * *"), 1, Misfire.coalesce)
    var id = s.add_interval(100)
    s.adjust(TestClock(1, 60000, 0))
    assert_equal(s.poll().value().index, h.index)
    _ = s.run_finished(h)
    s.adjust(TestClock(2, 0, 0))
    assert_true(not s.poll())
    s.adjust(TestClock(3, 60000, 0))
    assert_true(not s.poll())
    s.adjust(TestClock(4, 120000, 1))
    assert_true(not s.poll())
    assert_equal(s.pool.slots[h.index].last_fired_civil_ms, 60000)
    s.adjust(TestClock(99, 600000, 0))
    assert_equal(s.poll().value().index, h.index)
    assert_equal(s.pool.slots[h.index].misfires, 1)
    _ = s.run_finished(h)
    assert_true(not s.poll())
    s.adjust(TestClock(100, 660000, 0))
    assert_true(not s.poll())
    assert_equal(s.pool.slots[id.index].next_ms, 200)
    assert_equal(s.pool.slots[h.index].misfires, 1)
    s.leadership.publish(2, 300)
    s.adjust(TestClock(200, 660100, 0))
    assert_equal(s.poll().value().index, id.index)
    s.freeze_dispatch()
    assert_true(not s.leadership.verified(200))
    _ = s.run_finished(id)


def main() raises:
    test_wheel()
    test_triggers()
    test_parser()
    test_jobs()
    test_clock()
    test_nested()
    test_gap_and_jitter()
    print(
        "PASS scheduler wheel, cron, calendar, composites, permits, clocks and"
        " lease"
    )


def test_nested() raises:
    var m = CronExpr.parse("0 0 * * 1")
    var t = CronExpr.parse("0 0 * * 2")
    var failed = False
    try:
        _ = AndTrigger[CronExpr, CronExpr](m, t)
    except:
        failed = True
    assert_true(failed)
    var combo = OrTrigger[CronExpr, CronExpr](m, t)
    var after = civil_ms(2024, 2, 4)
    var exact = AndTrigger[OrTrigger[CronExpr, CronExpr], DateTrigger](
        combo, DateTrigger(civil_ms(2024, 2, 6)), after
    )
    assert_equal(exact.next_fire(after), civil_ms(2024, 2, 6))


def test_gap_and_jitter() raises:
    var s = JobScheduler(2, TestClock(0, 0, 0), TestRandom(13))
    s.leadership.publish(4, 10000)
    var cron = s.add_cron(CronExpr.parse("30 2 * * *"), 1, Misfire.coalesce)
    var grid = s.add_interval(1000, jitter=True)
    var anchor = s.pool.slots[grid.index].next_ms
    assert_true(0 < anchor < 1000)
    s.adjust(TestClock(0, 3 * 3600000, 0), 2 * 3600000)
    assert_true(not s.poll())
    assert_equal(s.pool.slots[cron.index].next_ms, 86400000 + 150 * 60000)
    s.adjust(TestClock(anchor + 3145, 3 * 3600000 + anchor + 3145, 0))
    assert_equal(s.poll().value().index, grid.index)
    assert_equal(s.pool.slots[grid.index].next_ms, anchor + 4000)
    assert_true(not s.run_finished(grid))
    assert_true(not s.poll())
