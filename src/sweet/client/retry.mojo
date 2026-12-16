from sweet.core.outcome import Outcome

# Retry policy with exponential backoff foundations.


struct RetryPolicy(Copyable):
    var max_attempts: Int
    var base_delay_ms: Int
    var max_delay_ms: Int
    var jitter_percent: Int
    var retry_non_idempotent: Bool
    var retry_status_codes: List[Int]

    def __init__(
        out self,
        max_attempts: Int = 3,
        base_delay_ms: Int = 100,
        max_delay_ms: Int = 2_000,
        jitter_percent: Int = 10,
        retry_non_idempotent: Bool = False,
    ):
        self.max_attempts = max_attempts
        self.base_delay_ms = base_delay_ms
        self.max_delay_ms = max_delay_ms
        self.jitter_percent = jitter_percent
        self.retry_non_idempotent = retry_non_idempotent
        self.retry_status_codes = List[Int]()
        self.retry_status_codes.append(408)
        self.retry_status_codes.append(425)
        self.retry_status_codes.append(429)
        self.retry_status_codes.append(500)
        self.retry_status_codes.append(502)
        self.retry_status_codes.append(503)
        self.retry_status_codes.append(504)

    def add_retry_status(mut self, status: Int):
        self.retry_status_codes.append(status)

    def is_idempotent_method(self, method: String) -> Bool:
        return (
            method == "GET"
            or method == "HEAD"
            or method == "PUT"
            or method == "DELETE"
            or method == "OPTIONS"
        )

    def should_retry(
        self,
        method: String,
        attempt: Int,
        status: Int = 0,
        had_connection_error: Bool = False,
    ) -> Bool:
        if attempt >= self.max_attempts:
            return False
        if not self.retry_non_idempotent and not self.is_idempotent_method(
            method
        ):
            return False
        if had_connection_error:
            return True
        for i in range(len(self.retry_status_codes)):
            if self.retry_status_codes[i] == status:
                return True
        return False

    def backoff_delay_ms(self, attempt: Int) -> Int:
        var delay = self.base_delay_ms
        for _ in range(attempt):
            delay *= 2
            if delay >= self.max_delay_ms:
                return self.max_delay_ms
        if delay > self.max_delay_ms:
            return self.max_delay_ms
        return delay

    def jittered_delay_ms(self, attempt: Int) -> Int:
        var base = self.backoff_delay_ms(attempt)
        var jitter = (base * self.jitter_percent) // 100
        return base + (attempt % (jitter + 1))


def _add(a: UInt64, b: UInt64) -> UInt64:
    return a + min(b, UInt64.MAX - a)


def _mul(a: UInt64, b: UInt64) -> UInt64:
    return UInt64.MAX if b and a > UInt64.MAX // b else a * b


@fieldwise_init
struct TestClock(Copyable):
    var now_ns: UInt64

    def advance(mut self, ns: UInt64):
        self.now_ns = _add(self.now_ns, ns)


@fieldwise_init
struct TestRng(Copyable):
    var state: UInt64

    def next_u64(mut self, lo: UInt64, hi: UInt64) -> UInt64:
        # SplitMix64 with rejection sampling, including the full-width case.
        var width = hi - lo + 1
        while True:
            self.state += 0x9E3779B97F4A7C15
            var x = self.state
            x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9
            x = (x ^ (x >> 27)) * 0x94D049BB133111EB
            x ^= x >> 31
            if width == 0:
                return x
            if x >= (UInt64(0) - width) % width:
                return lo + x % width


@align(64)
struct RetryState(Copyable):
    var attempt: UInt16
    var flags: UInt16
    var last_error_code: UInt32
    var start_ns: UInt64
    var abs_deadline_ns: UInt64
    var last_sleep_ms: UInt64
    var total_sleep_ms: UInt64
    var rng_state: UInt64
    var policy_id: UInt32
    var budget_id: UInt32
    var retry_after_ms: UInt32
    var min_attempt_ms: UInt32

    def __init__(
        out self, start_ns: UInt64, abs_deadline_ns: UInt64, seed: UInt64 = 1
    ):
        self.attempt = 1
        self.flags = 0
        self.last_error_code = 0
        self.start_ns = start_ns
        self.abs_deadline_ns = abs_deadline_ns
        self.last_sleep_ms = 0
        self.total_sleep_ms = 0
        self.rng_state = seed
        self.policy_id = 0
        self.budget_id = 0
        self.retry_after_ms = 0
        self.min_attempt_ms = 1


trait Stop(Copyable, Deinitable, Movable):
    def should_stop(self, state: RetryState, now_ns: UInt64) -> Bool:
        ...


trait Wait(Copyable, Deinitable, Movable):
    def next_delay_ms(self, state: RetryState, mut rng: TestRng) -> UInt64:
        ...


@fieldwise_init
struct StopAfterAttempt(Stop):
    var max_attempts: UInt16

    def should_stop(self, state: RetryState, now_ns: UInt64) -> Bool:
        return state.attempt >= self.max_attempts


@fieldwise_init
struct StopAfterDelay(Stop):
    var max_delay_ns: UInt64

    def should_stop(self, state: RetryState, now_ns: UInt64) -> Bool:
        return (
            now_ns >= state.start_ns
            and now_ns - state.start_ns >= self.max_delay_ns
        )


@fieldwise_init
struct StopAny[A: Stop, B: Stop](Stop):
    var a: Self.A
    var b: Self.B

    def should_stop(self, state: RetryState, now_ns: UInt64) -> Bool:
        return self.a.should_stop(state, now_ns) or self.b.should_stop(
            state, now_ns
        )


@fieldwise_init
struct StopAll[A: Stop, B: Stop](Stop):
    var a: Self.A
    var b: Self.B

    def should_stop(self, state: RetryState, now_ns: UInt64) -> Bool:
        return self.a.should_stop(state, now_ns) and self.b.should_stop(
            state, now_ns
        )


@fieldwise_init
struct WaitFixed(Wait):
    var delay_ms: UInt64

    def next_delay_ms(self, state: RetryState, mut rng: TestRng) -> UInt64:
        return self.delay_ms


@fieldwise_init
struct WaitExponential(Wait):
    var base_ms: UInt64
    var max_ms: UInt64

    def next_delay_ms(self, state: RetryState, mut rng: TestRng) -> UInt64:
        return min(
            self.max_ms,
            _mul(
                self.base_ms,
                UInt64(1) << min(UInt64(state.attempt), UInt64(30)),
            ),
        )


@fieldwise_init
struct WaitFullJitter(Wait):
    var base_ms: UInt64
    var max_ms: UInt64

    def next_delay_ms(self, state: RetryState, mut rng: TestRng) -> UInt64:
        var cap = WaitExponential(self.base_ms, self.max_ms).next_delay_ms(
            state, rng
        )
        return rng.next_u64(0, cap)


@fieldwise_init
struct WaitDecorrelatedJitter(Wait):
    var base_ms: UInt64
    var max_ms: UInt64

    def next_delay_ms(self, state: RetryState, mut rng: TestRng) -> UInt64:
        var hi = min(
            self.max_ms, _mul(max(self.base_ms, state.last_sleep_ms), 3)
        )
        return rng.next_u64(min(hi, self.base_ms), hi)


@fieldwise_init
struct WaitChain[A: Wait, B: Wait](Wait):
    var a: Self.A
    var b: Self.B
    var first: UInt16

    def next_delay_ms(self, state: RetryState, mut rng: TestRng) -> UInt64:
        if state.attempt <= self.first:
            return self.a.next_delay_ms(state, rng)
        return self.b.next_delay_ms(state, rng)


@fieldwise_init
struct WaitCombine[A: Wait, B: Wait](Wait):
    var a: Self.A
    var b: Self.B
    var max_ms: UInt64

    def next_delay_ms(self, state: RetryState, mut rng: TestRng) -> UInt64:
        var left = self.a.next_delay_ms(state, rng)
        return min(self.max_ms, _add(left, self.b.next_delay_ms(state, rng)))


struct DualBucketWindow(Copyable):
    var window_idx: UInt64
    var reqs_curr: UInt32
    var events_curr: UInt32
    var reqs_prev: UInt32
    var events_prev: UInt32

    def __init__(out self):
        self.window_idx = 0
        self.reqs_curr = 0
        self.events_curr = 0
        self.reqs_prev = 0
        self.events_prev = 0

    def roll(mut self, now_ns: UInt64, window_ns: UInt64) -> UInt64:
        var span = max(window_ns, UInt64(1))
        var idx = now_ns // span
        if idx > self.window_idx:
            var adjacent = idx - self.window_idx == 1
            self.reqs_prev = self.reqs_curr if adjacent else 0
            self.events_prev = self.events_curr if adjacent else 0
            self.reqs_curr = 0
            self.events_curr = 0
            self.window_idx = idx
        var left = span - now_ns % span
        return UInt64((UInt128(left) << 16) // UInt128(span))

    def record(mut self, event: Bool):
        if event:
            self.events_curr += UInt32(self.events_curr < UInt32.MAX)
        else:
            self.reqs_curr += UInt32(self.reqs_curr < UInt32.MAX)

    def requests(self, weight: UInt64) -> UInt64:
        return UInt64(self.reqs_curr) + (
            (UInt64(self.reqs_prev) * weight) >> 16
        )

    def events(self, weight: UInt64) -> UInt64:
        return UInt64(self.events_curr) + (
            (UInt64(self.events_prev) * weight) >> 16
        )


@align(64)
struct RetryBudgetSlot(Copyable):
    var window: DualBucketWindow
    var window_ns: UInt64
    var denied_total: UInt64
    var admitted_total: UInt64
    var ratio_bps: UInt16
    var min_floor_per_core: UInt16
    var budget_id: UInt32

    def __init__(
        out self,
        window_ns: UInt64 = 10_000_000_000,
        ratio_bps: UInt16 = 2000,
        floor: UInt16 = 1,
    ):
        self.window = DualBucketWindow()
        self.window_ns = window_ns
        self.denied_total = 0
        self.admitted_total = 0
        self.ratio_bps = ratio_bps
        self.min_floor_per_core = floor
        self.budget_id = 0

    def record_original(mut self, now_ns: UInt64):
        _ = self.window.roll(now_ns, self.window_ns)
        self.window.record(False)

    def try_acquire_retry(mut self, now_ns: UInt64) -> Bool:
        var w = self.window.roll(now_ns, self.window_ns)
        var allowed = max(
            UInt64(self.min_floor_per_core),
            self.window.requests(w) * UInt64(self.ratio_bps) // 10_000,
        )
        if self.window.events(w) >= allowed:
            self.denied_total = _add(self.denied_total, 1)
            return False
        self.window.record(True)
        self.admitted_total = _add(self.admitted_total, 1)
        return True


@fieldwise_init
struct RetryDecision(Copyable):
    comptime GiveUp = UInt8(0)
    comptime Retry = UInt8(1)
    var action: UInt8
    var delay_ms: UInt64


def evaluate_retry[
    A: Movable & Deinitable, E: Movable & Deinitable, S: Stop, W: Wait
](
    result: Outcome[A, E],
    mut state: RetryState,
    now_ns: UInt64,
    stop: S,
    wait: W,
    mut budget: RetryBudgetSlot,
    retryable: Bool,
    circuit_open: Bool = False,
    max_retry_after_ms: UInt32 = 30_000,
) -> RetryDecision:
    # Call budget.record_original once before attempt 1, including successful calls.
    var done = RetryDecision(RetryDecision.GiveUp, 0)
    if not result.is_fail() or circuit_open:
        return done^
    if (
        state.attempt == UInt16.MAX
        or not retryable
        or stop.should_stop(state, now_ns)
        or now_ns >= state.abs_deadline_ns
        or state.retry_after_ms > max_retry_after_ms
    ):
        return done^
    var rng = TestRng(state.rng_state)
    var delay = max(
        wait.next_delay_ms(state, rng), UInt64(state.retry_after_ms)
    )
    var remaining_ms = (state.abs_deadline_ns - now_ns) // 1_000_000
    if _add(
        delay, UInt64(state.min_attempt_ms)
    ) > remaining_ms or not budget.try_acquire_retry(now_ns):
        return done^
    state.rng_state = rng.state
    state.last_sleep_ms = delay
    state.total_sleep_ms = _add(state.total_sleep_ms, delay)
    state.retry_after_ms = 0
    state.attempt += 1
    return RetryDecision(RetryDecision.Retry, delay)


struct CircuitBreakerSpec(Copyable):
    var window_ns: UInt64
    var cooldown_ns: UInt64
    var failure_rate_bps: UInt16
    var min_reqs: UInt32
    var max_probes: UInt8
    var close_threshold: UInt8

    def __init__(
        out self,
        window_ns: UInt64 = 10_000_000_000,
        cooldown_ns: UInt64 = 15_000_000_000,
        failure_rate_bps: UInt16 = 5000,
        min_reqs: UInt32 = 20,
        max_probes: UInt8 = 1,
        close_threshold: UInt8 = 2,
    ):
        self.window_ns = window_ns
        self.cooldown_ns = cooldown_ns
        self.failure_rate_bps = failure_rate_bps
        self.min_reqs = min_reqs
        self.max_probes = max_probes
        self.close_threshold = close_threshold


@fieldwise_init
struct CallTicket(Copyable):
    var allowed: Bool
    var epoch: UInt64
    var probe_id: UInt16


@align(64)
struct CircuitBreakerSlot(Copyable):
    comptime Closed = UInt8(0)
    comptime Open = UInt8(1)
    comptime HalfOpen = UInt8(2)
    comptime ProbeOk = UInt8(0)
    comptime ProbeFail = UInt8(1)
    comptime ProbeAbort = UInt8(2)

    var window: DualBucketWindow
    var open_until_ns: UInt64
    var state_epoch_ns: UInt64
    var trips_total: UInt32
    var rejects_total: UInt32
    var active: UInt64
    var state: UInt8
    var half_open_inflight: UInt8
    var half_open_successes: UInt8
    var issued: UInt8

    def __init__(out self):
        self.window = DualBucketWindow()
        self.open_until_ns = 0
        self.state_epoch_ns = 0
        self.trips_total = 0
        self.rejects_total = 0
        self.active = 0
        self.state = 0
        self.half_open_inflight = 0
        self.half_open_successes = 0
        self.issued = 0

    def _reset_probes(mut self):
        self.active = 0
        self.issued = 0
        self.half_open_inflight = 0
        self.half_open_successes = 0

    def merge(mut self, target: UInt8, epoch: UInt64, until: UInt64):
        # HalfOpen is local progress on an Open announcement. A duplicate
        # announcement cannot revoke an outstanding probe.
        if epoch < self.state_epoch_ns or target == Self.HalfOpen:
            return
        if epoch == self.state_epoch_ns:
            if target != Self.Open:
                return
            if self.state != Self.Closed and until <= self.open_until_ns:
                return
        self._reset_probes()
        self.window = DualBucketWindow()
        self.state_epoch_ns = epoch
        self.state = target
        self.open_until_ns = until if target == Self.Open else 0

    def _trip(
        mut self, now: UInt64, spec: CircuitBreakerSpec, mut rng: TestRng
    ):
        var spread = spec.cooldown_ns // 10
        var cooldown = rng.next_u64(
            spec.cooldown_ns - spread, _add(spec.cooldown_ns, spread)
        )
        self.trips_total += UInt32(self.trips_total < UInt32.MAX)
        self.merge(
            Self.Open,
            max(now, _add(self.state_epoch_ns, 1)),
            _add(now, cooldown),
        )

    def before_call(
        mut self, now: UInt64, spec: CircuitBreakerSpec
    ) -> CallTicket:
        if self.state == Self.Closed:
            return CallTicket(True, self.state_epoch_ns, 0)
        if self.state == Self.Open and now >= self.open_until_ns:
            self.state = Self.HalfOpen
        if (
            self.state == Self.HalfOpen
            and self.half_open_inflight < spec.max_probes
            and self.issued < 64
        ):
            self.active |= UInt64(1) << UInt64(self.issued)
            self.issued += 1
            self.half_open_inflight += 1
            return CallTicket(True, self.state_epoch_ns, UInt16(self.issued))
        self.rejects_total += UInt32(self.rejects_total < UInt32.MAX)
        return CallTicket(False, self.state_epoch_ns, 0)

    def complete(
        mut self,
        ticket: CallTicket,
        event: UInt8,
        now: UInt64,
        spec: CircuitBreakerSpec,
        mut rng: TestRng,
    ):
        if not ticket.allowed or ticket.epoch != self.state_epoch_ns:
            return
        if self.state == Self.Closed and ticket.probe_id == 0:
            if event == Self.ProbeAbort:
                return
            var w = self.window.roll(now, spec.window_ns)
            self.window.record(False)
            if event == Self.ProbeFail:
                self.window.record(True)
                var count = self.window.requests(w)
                if count >= UInt64(spec.min_reqs) and self.window.events(
                    w
                ) * 10_000 >= count * UInt64(spec.failure_rate_bps):
                    self._trip(now, spec, rng)
            return
        if (
            self.state != Self.HalfOpen
            or ticket.probe_id == 0
            or ticket.probe_id > 64
        ):
            return
        var bit = UInt64(1) << UInt64(ticket.probe_id - 1)
        if not (self.active & bit):
            return
        self.active &= ~bit
        self.half_open_inflight -= 1
        if event != Self.ProbeOk:
            self._trip(now, spec, rng)
            return
        self.half_open_successes += 1
        if self.half_open_successes >= spec.close_threshold:
            self.merge(Self.Closed, max(now, _add(self.state_epoch_ns, 1)), 0)
        elif self.issued == 64 and self.half_open_inflight == 0:
            # Renew the ticket namespace only after all outstanding IDs drain.
            self.state_epoch_ns = max(now, _add(self.state_epoch_ns, 1))
            self.issued = 0


@align(64)
struct BulkheadSlot(Copyable):
    var inflight: UInt16
    var max_inflight: UInt16
    var waiter_count: UInt16
    var max_waiters: UInt16
    var waiter_head_slot: UInt32
    var waiter_tail_slot: UInt32
    var bulkhead_id: UInt32
    var acquired_total: UInt64
    var rejected_total: UInt64
    var wait_timeouts_total: UInt64
    var aborted_waiters_total: UInt64

    def __init__(out self, max_inflight: UInt16, max_waiters: UInt16 = 0):
        self.inflight = 0
        self.max_inflight = max_inflight
        self.waiter_count = 0
        self.max_waiters = max_waiters
        self.waiter_head_slot = UInt32.MAX
        self.waiter_tail_slot = UInt32.MAX
        self.bulkhead_id = 0
        self.acquired_total = 0
        self.rejected_total = 0
        self.wait_timeouts_total = 0
        self.aborted_waiters_total = 0

    def try_acquire(mut self) -> Bool:
        if self.inflight >= self.max_inflight:
            self.rejected_total = _add(self.rejected_total, 1)
            return False
        self.inflight += 1
        self.acquired_total = _add(self.acquired_total, 1)
        return True

    def release(mut self) -> Bool:
        if self.inflight == 0:
            return False
        self.inflight -= 1
        return True
