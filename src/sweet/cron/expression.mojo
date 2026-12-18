"""Civil timestamps are local Gregorian milliseconds from 1970-01-01."""
from std.bit import count_trailing_zeros

comptime DAY_MS = 86400000
comptime MAX_COMPOSITE_SEARCH_ITERATIONS = 1024
comptime HORIZON = 2922 * DAY_MS


def month_days(y: Int, m: Int) -> Int:
    if m == 2:
        return 28 + Int(y % 4 == 0 and (y % 100 != 0 or y % 400 == 0))
    return 31 - Int(m == 4 or m == 6 or m == 9 or m == 11)


def _jan(y: Int) -> Int:
    var p = y - 1
    return 365 * p + p // 4 - p // 100 + p // 400 - 719162


def civil_ms(y: Int, m: Int, d: Int) -> Int:
    var days = _jan(y) + d - 1
    for i in range(1, m):
        days += month_days(y, i)
    return days * DAY_MS


def _number(s: String, mut pos: Int) raises -> Int:
    var start = pos
    var value = 0
    while pos < s.byte_length():
        var d = Int(s.as_bytes()[pos]) - 48
        if d < 0 or d > 9:
            break
        value = value * 10 + d
        if value > 999999:
            raise Error("cron number too large")
        pos += 1
    if pos == start:
        raise Error("missing cron number")
    return value


def _eat(s: String, mut pos: Int, c: Int) -> Bool:
    if pos < s.byte_length() and Int(s.as_bytes()[pos]) == c:
        pos += 1
        return True
    return False


def _field(s: String, mut pos: Int, lo: Int, hi: Int) raises -> UInt64:
    var mask = UInt64(0)
    while True:
        var a = lo
        var b = hi
        if not _eat(s, pos, 42):
            a = _number(s, pos)
            b = a
            if _eat(s, pos, 45):
                b = _number(s, pos)
        var step = 1
        if _eat(s, pos, 47):
            step = _number(s, pos)
        if a < lo or b > hi or b < a or step == 0:
            raise Error("invalid cron range or step")
        while a <= b:
            mask |= UInt64(1) << UInt64(a)
            a += step
        if not _eat(s, pos, 44):
            break
    if pos < s.byte_length() and not _eat(s, pos, 32):
        raise Error("invalid cron separator")
    while _eat(s, pos, 32):
        pass
    return mask


def _bare(s: String, pos: Int) -> Bool:
    return (
        pos < s.byte_length()
        and s.as_bytes()[pos] == 42
        and (pos + 1 == s.byte_length() or s.as_bytes()[pos + 1] == 32)
    )


def _has(bits: UInt64, i: Int) -> Bool:
    return bits & (UInt64(1) << UInt64(i)) != 0


trait Trigger(Copyable, Deinitable, Movable):
    def next_fire(self, after: Int) raises -> Int:
        ...

    def depth(self) -> Int:
        ...

    def search(self, after: Int, mut budget: Int) raises -> Int:
        ...


@fieldwise_init
struct CronExpr(Trigger):
    var minutes: UInt64
    var hours: UInt64
    var dom: UInt64
    var months: UInt64
    var dow: UInt64
    var DOM_STAR: Bool
    var DOW_STAR: Bool
    var day_or: Bool

    @staticmethod
    def parse(s: String, day_or: Bool = True) raises -> Self:
        if s.byte_length() > 256:
            raise Error("cron too long")
        var p = 0
        while _eat(s, p, 32):
            pass
        var minute = _field(s, p, 0, 59)
        var hour = _field(s, p, 0, 23)
        var ds = _bare(s, p)
        var dom = _field(s, p, 1, 31)
        var months = _field(s, p, 1, 12)
        var ws = _bare(s, p)
        var dow = _field(s, p, 0, 7)
        if p != s.byte_length():
            raise Error("extra cron field")
        dow = (dow & 127) | (dow >> 7)
        # Every valid month/day occurs on every weekday over 400 years.
        var possible = day_or and not ds and not ws
        for m in range(1, 13):
            if _has(months, m) and Int(count_trailing_zeros(dom)) <= month_days(
                2000, m
            ):
                possible = True
        if not possible:
            raise Error("impossible Gregorian date")
        return Self(minute, hour, dom, months, dow, ds, ws, day_or)

    def search(self, after: Int, mut budget: Int) raises -> Int:
        return self.next_fire(after)

    def depth(self) -> Int:
        return 1

    def next_fire(self, after: Int) raises -> Int:
        var start = after // 60000 + 1
        var day = start // 1440
        var y = 1970 + day * 400 // 146097
        while _jan(y) > day:
            y -= 1
        while _jan(y + 1) <= day:
            y += 1
        var m = 1
        var d = day - _jan(y) + 1
        while d > month_days(y, m):
            d -= month_days(y, m)
            m += 1
        var match_either = self.day_or and not self.DOM_STAR and not self.DOW_STAR
        while day <= (after + HORIZON) // DAY_MS:
            var dm = _has(self.dom, d)
            var dw = _has(self.dow, (day + 4) % 7)
            if _has(self.months, m) and ((dm or dw) if match_either else (dm and dw)):
                var floor = max(0, start - day * 1440)
                var hours = self.hours & (~UInt64(0) << UInt64(floor // 60))
                while hours != 0:
                    var h = Int(count_trailing_zeros(hours))
                    var mins = self.minutes & (
                        ~UInt64(0) << UInt64(max(0, floor - h * 60))
                    )
                    if mins != 0:
                        var t = (
                            day * 1440
                            + h * 60
                            + Int(count_trailing_zeros(mins))
                        ) * 60000
                        if t <= after + HORIZON:
                            return t
                    hours &= hours - 1
            var step = 1 if _has(self.months, m) else month_days(y, m) - d + 1
            day += step
            d += step
            if d > month_days(y, m):
                d = 1
                m += 1
                if m > 12:
                    m = 1
                    y += 1
        raise Error("no cron occurrence in eight years")


struct CalendarIntervalTrigger(Trigger):
    var anchor_ymd: Tuple[Int, Int, Int]
    var months: Int
    var days: Int

    def __init__(
        out self,
        y: Int,
        m: Int,
        d: Int,
        months: Int = 0,
        years: Int = 0,
        weeks: Int = 0,
        days: Int = 0,
    ) raises:
        if (
            m < 1
            or m > 12
            or d < 1
            or d > month_days(y, m)
            or min(min(months, years), min(weeks, days)) < 0
            or months + years + weeks + days == 0
        ):
            raise Error("invalid calendar interval")
        self.anchor_ymd = (y, m, d)
        self.months = years * 12 + months
        self.days = weeks * 7 + days

    def search(self, after: Int, mut budget: Int) raises -> Int:
        return self.next_fire(after)

    def depth(self) -> Int:
        return 1

    def occurrence(self, k: Int) -> Int:
        var month = self.anchor_ymd[1] - 1 + k * self.months
        var y = self.anchor_ymd[0] + month // 12
        var m = month % 12 + 1
        return (
            civil_ms(y, m, min(self.anchor_ymd[2], month_days(y, m)))
            + k * self.days * DAY_MS
        )

    def next_fire(self, after: Int) raises -> Int:
        var lo = 0
        var hi = max(0, (after - self.occurrence(0)) // DAY_MS) + 1
        while lo < hi:
            var mid = (lo + hi) // 2
            if self.occurrence(mid) <= after:
                lo = mid + 1
            else:
                hi = mid
        return self.occurrence(lo)


struct IntervalTrigger(Trigger):
    var anchor_mono_ms: Int
    var every_ms: Int

    def __init__(out self, anchor: Int, every_ms: Int) raises:
        if every_ms < 1:
            raise Error("invalid interval")
        self.anchor_mono_ms = anchor
        self.every_ms = every_ms

    def search(self, after: Int, mut budget: Int) raises -> Int:
        return self.next_fire(after)

    def depth(self) -> Int:
        return 1

    def next_fire(self, after: Int) raises -> Int:
        return (
            self.anchor_mono_ms
            + max(0, (after - self.anchor_mono_ms) // self.every_ms + 1)
            * self.every_ms
        )


@fieldwise_init
struct DateTrigger(Trigger):
    var at: Int

    def search(self, after: Int, mut budget: Int) raises -> Int:
        return self.next_fire(after)

    def depth(self) -> Int:
        return 1

    def next_fire(self, after: Int) raises -> Int:
        if self.at <= after:
            raise Error("date exhausted")
        return self.at


struct AndTrigger[A: Trigger, B: Trigger](Trigger):
    var left: Self.A
    var right: Self.B

    def __init__(out self, a: Self.A, b: Self.B, after: Int = -1) raises:
        if max(a.depth(), b.depth()) >= 4:
            raise Error("composite depth")
        self.left = a.copy()
        self.right = b.copy()
        _ = self.next_fire(after)

    def depth(self) -> Int:
        return 1 + max(self.left.depth(), self.right.depth())

    def next_fire(self, after: Int) raises -> Int:
        var budget = MAX_COMPOSITE_SEARCH_ITERATIONS
        return self.search(after, budget)

    def search(self, after: Int, mut budget: Int) raises -> Int:
        var cursor = after
        while budget > 0:
            budget -= 1
            var a = self.left.search(cursor, budget)
            var b = self.right.search(cursor, budget)
            if max(a, b) > after + HORIZON:
                break
            if a == b:
                return a
            cursor = max(a, b) - 1
        if budget <= 0:
            budget = -1
        raise Error("no bounded intersection")


struct OrTrigger[A: Trigger, B: Trigger](Trigger):
    var left: Self.A
    var right: Self.B

    def __init__(out self, a: Self.A, b: Self.B) raises:
        if max(a.depth(), b.depth()) >= 4:
            raise Error("composite depth")
        self.left = a.copy()
        self.right = b.copy()

    def depth(self) -> Int:
        return 1 + max(self.left.depth(), self.right.depth())

    def next_fire(self, after: Int) raises -> Int:
        var budget = MAX_COMPOSITE_SEARCH_ITERATIONS
        return self.search(after, budget)

    def search(self, after: Int, mut budget: Int) raises -> Int:
        var first: Int
        try:
            first = self.left.search(after, budget)
        except:
            if budget < 0:
                raise Error("composite search exhausted")
            return self.right.search(after, budget)
        try:
            return min(first, self.right.search(after, budget))
        except:
            if budget < 0:
                raise Error("composite search exhausted")
            return first
