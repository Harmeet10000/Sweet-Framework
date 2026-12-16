from std.sys import size_of, align_of
from std.testing import assert_true, assert_false, assert_equal
from std.collections import Array
from sweet.core.outcome import Outcome, AbortCause, PeerClosed
from sweet.client.retry import *
from sweet.middleware.builtin.rate_limit import *


def schedules() raises:
    var s = RetryState(0, 10_000_000_000)
    var rng = TestRng(71)
    var wait = WaitDecorrelatedJitter(100, 1099)
    for _ in range(100):
        var d = wait.next_delay_ms(s, rng)
        assert_true(d >= 100 and d <= 300)
    var bins = Array[Int, 10](fill=0)
    var hits = 0
    s.last_sleep_ms = 1099
    for _ in range(1000):
        var d = wait.next_delay_ms(s, rng)
        assert_true(d >= 100 and d <= 1099)
        bins[Int(d - 100) // 100] += 1
        hits += Int(d == 1099)
    for i in range(10):
        assert_true(bins[i] >= 65 and bins[i] <= 135)
    assert_true(hits < 10)
    s.last_sleep_ms = UInt64.MAX // 2
    var wide = WaitDecorrelatedJitter(1, UInt64.MAX)
    var above = 0
    for _ in range(100):
        above += Int(wide.next_delay_ms(s, rng) > s.last_sleep_ms)
    assert_true(above > 30)
    var chain = WaitChain(WaitFixed(10), WaitExponential(UInt64.MAX, 500), 1)
    assert_equal(chain.next_delay_ms(s, rng), UInt64(10))
    s.attempt = 2
    assert_equal(chain.next_delay_ms(s, rng), UInt64(500))
    var combo = WaitCombine(chain^, WaitFixed(UInt64.MAX), 600)
    assert_equal(combo.next_delay_ms(s, rng), UInt64(600))
    assert_true(WaitFullJitter(10, 200).next_delay_ms(s, rng) <= 40)
    var a = StopAfterDelay(20)
    var b = StopAfterAttempt(3)
    assert_true(StopAny(a.copy(), b.copy()).should_stop(s, 20))
    assert_false(StopAll(a^, b^).should_stop(s, 20))


def decisions() raises:
    comptime R = Outcome[Int, Int]
    var s = RetryState(0, 2_000_000_000)
    var budget = RetryBudgetSlot()
    budget.record_original(0)
    var stop = StopAfterAttempt(4)
    var wait = WaitFixed(10)
    var abort = R.abort(AbortCause(PeerClosed()))
    var aborted = evaluate_retry(abort, s, 0, stop, wait, budget, True)
    _ = abort^.unwrap_abort()
    assert_equal(aborted.action, RetryDecision.GiveUp)
    var ok = R.ok(200)
    var success = evaluate_retry(ok, s, 0, stop, wait, budget, True)
    assert_equal(ok^.unwrap(), 200)
    assert_equal(success.action, RetryDecision.GiveUp)
    var unavailable = R.fail(503)
    var blocked = evaluate_retry(
        unavailable, s, 0, stop, wait, budget, True, True
    )
    assert_equal(unavailable^.unwrap_err(), 503)
    assert_equal(blocked.action, RetryDecision.GiveUp)
    var throttled = R.fail(429)
    s.retry_after_ms = 15000
    var late = evaluate_retry(throttled, s, 0, stop, wait, budget, True)
    s.abs_deadline_ns = 60_000_000_000
    s.retry_after_ms = 30001
    var tarpit = evaluate_retry(throttled, s, 0, stop, wait, budget, True)
    var intact = (
        budget.admitted_total == 0
        and budget.denied_total == 0
        and s.attempt == 1
    )
    s.retry_after_ms = 15000
    s.abs_deadline_ns = 15_001_000_000
    var decision = evaluate_retry(throttled, s, 0, stop, wait, budget, True)
    assert_equal(throttled^.unwrap_err(), 429)
    assert_true(
        intact
        and late.action == RetryDecision.GiveUp
        and tarpit.action == RetryDecision.GiveUp
    )
    assert_true(
        decision.action == RetryDecision.Retry and decision.delay_ms == 15000
    )
    assert_true(s.attempt == 2 and s.total_sleep_ms == 15000)
    assert_false(budget.try_acquire_retry(0))
    for _ in range(9):
        budget.record_original(0)
    assert_true(budget.try_acquire_retry(0))
    assert_false(budget.try_acquire_retry(0))
    var w = budget.window.roll(15_000_000_000, budget.window_ns)
    assert_true(budget.window.requests(w) == 5 and budget.window.events(w) == 1)
    budget.record_original(15_000_000_000)
    assert_true(budget.try_acquire_retry(35_000_000_000))
    assert_true(
        budget.window.reqs_prev == 0
        and budget.window.events_prev == 0
        and budget.window.reqs_curr == 0
    )
    var pool = BulkheadSlot(1)
    assert_true(pool.try_acquire())
    assert_false(pool.try_acquire())
    assert_true(pool.release())
    assert_false(pool.release())
    assert_true(pool.try_acquire())


def breaker() raises:
    comptime C = CircuitBreakerSlot
    var c = C()
    var spec = CircuitBreakerSpec(window_ns=100, cooldown_ns=1000, min_reqs=2)
    var rng = TestRng(3)
    var clock = TestClock(0)
    var call = c.before_call(0, spec)
    c.complete(call, C.ProbeFail, 0, spec, rng)
    clock.advance(200)
    call = c.before_call(clock.now_ns, spec)
    c.complete(call, C.ProbeFail, 200, spec, rng)
    assert_equal(c.state, C.Closed)
    call = c.before_call(201, spec)
    c.complete(call, C.ProbeFail, 201, spec, rng)
    assert_true(
        c.state == C.Open
        and c.open_until_ns >= 1101
        and c.open_until_ns <= 1301
    )
    assert_false(c.before_call(c.open_until_ns - 1, spec).allowed)
    var now = c.open_until_ns
    var old = c.before_call(now, spec)
    assert_true(old.allowed)
    assert_false(c.before_call(now, spec).allowed)
    c.complete(old, C.ProbeAbort, now, spec, rng)
    assert_true(c.state == C.Open and c.open_until_ns > now)
    now = c.open_until_ns
    var first = c.before_call(now, spec)
    c.complete(old, C.ProbeOk, now, spec, rng)
    assert_true(c.half_open_inflight == 1 and c.half_open_successes == 0)
    c.complete(first, C.ProbeOk, now, spec, rng)
    assert_true(c.half_open_inflight == 0 and c.half_open_successes == 1)
    var second = c.before_call(now, spec)
    assert_true(second.allowed and first.probe_id != second.probe_id)
    c.complete(first, C.ProbeFail, now, spec, rng)
    assert_true(c.state == C.HalfOpen and c.half_open_inflight == 1)
    c.complete(second, C.ProbeOk, now, spec, rng)
    assert_true(c.state == C.Closed and c.window.reqs_curr == 0)
    var a = C()
    var b = C()
    a.merge(C.Closed, 10, 0)
    a.merge(C.Open, 10, 90)
    a.merge(C.Open, 10, 100)
    b.merge(C.Open, 10, 100)
    b.merge(C.Open, 10, 90)
    b.merge(C.Closed, 10, 0)
    b.merge(C.Open, 9, 999)
    assert_true(
        a.state == C.Open
        and b.state == C.Open
        and a.open_until_ns == 100
        and b.open_until_ns == 100
    )
    b.merge(C.Closed, 11, 0)
    assert_true(b.state == C.Closed and b.open_until_ns == 0)


def flood() raises:
    comptime assert size_of[RateLimitEntry]() == 16
    comptime assert size_of[CoreLocalBucket]() == 64
    comptime assert align_of[CoreLocalBucket]() == 64
    comptime assert size_of[RetryState]() == 64
    comptime assert size_of[RetryBudgetSlot]() == 64
    comptime assert size_of[CircuitBreakerSlot]() == 64
    comptime assert size_of[BulkheadSlot]() == 64
    var table = RateLimitTable[8]()
    # CPython siphash13 hash(bytes(range(9))) with PYTHONHASHSEED=0.
    assert_equal(
        key_hash(0x0706050403020100, 0, 0, 8), UInt64(0x75927F9D95124362)
    )
    var key = ipv4_key(0xC0000201, 42)
    assert_equal(key, ipv6_key(0, 0x0000FFFFC0000201, 42))
    assert_true(key != ipv4_key(0xC0000202, 42))
    var prefix = ipv6_key(0x20010DB8ABCD1234, 1, 42)
    assert_equal(prefix, ipv6_key(0x20010DB8ABCD1234, 0xFFFF9999, 42))
    assert_true(prefix != ipv6_key(0x20010DB8ABCD1235, 1, 42))
    var idx = Int(key & 7)
    var unit = UInt64(1_500_000_000)
    var burst = unit * 4
    for i in range(4):
        var d = table.check(key, 100, unit, burst)
        assert_true(d.allowed and d.remaining == UInt64(3 - i))
    var reject = table.check(key, 100, unit, burst)
    assert_true(
        reject.status() == 429
        and reject.retry_after_s == 2
        and reject.reset_after_ms == 6000
    )
    assert_equal(table.buckets[idx].slots[0].tat_ns, 100 + burst)
    var rng = TestRng(123)
    var floor = UInt64(0)
    var accepted = 0
    var sent = 0
    while sent < 10000:
        var chaff = key_hash(rng.next_u64(0, UInt64.MAX), 42)
        if Int(chaff & 7) != idx or chaff == key:
            continue
        sent += 1
        accepted += Int(table.check(chaff, 100, unit, burst).allowed)
        var low = UInt64.MAX
        for i in range(4):
            low = min(low, table.buckets[idx].slots[i].tat_ns)
        assert_true(low >= floor)
        floor = low
    assert_true(accepted == 12 and floor == 100 + burst)
    assert_equal(table.check(key, 100, unit, burst).status(), 429)
    assert_equal(
        table.check(key, 99 + unit, unit, burst).retry_after_s, UInt64(1)
    )
    assert_true(table.check(key, 100 + unit, unit, burst).allowed)
    # At debt 3 a cost-2 request fails, but a cost-1 collision can
    # evict the attacker. A fresh TAT on replacement would let it back in.
    var weighted = CoreLocalBucket()
    for i in range(1, 5):
        assert_true(weighted.check(UInt64(i), 0, unit, burst, 3, 4).allowed)
    assert_false(weighted.check(1, 0, unit, burst, 2, 4).allowed)
    assert_true(weighted.check(5, 0, unit, burst).allowed)
    assert_true(
        weighted.slots[0].key_hash == 5 and weighted.slots[0].tat_ns == burst
    )
    assert_false(weighted.check(1, 0, unit, burst, 2, 4).allowed)
    var bucket = CoreLocalBucket()
    assert_false(bucket.check(1, 0, UInt64.MAX // 2 + 1, 10, 2, 2).allowed)
    assert_equal(bucket.slots[0].key_hash, UInt64(0))


def main() raises:
    schedules()
    decisions()
    breaker()
    flood()
    print("PASS resilience and guard")
