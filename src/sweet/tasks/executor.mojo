"""Map only a remaining duration across clock domains."""


@fieldwise_init
struct ClockSample(ImplicitlyCopyable):
    var store_utc: Int
    var worker_mono: Int

    def duration(self, expires_at_utc: Int, lease_ms: Int) raises -> Int:
        if self.store_utc < 0 or self.worker_mono < 0 or lease_ms <= 0:
            raise Error("InvalidClockOrLease")
        if expires_at_utc <= self.store_utc:
            raise Error("Expired")
        var remaining = min(lease_ms, expires_at_utc - self.store_utc)
        if self.worker_mono > Int.MAX - remaining:
            raise Error("DeadlineOverflow")
        return remaining
