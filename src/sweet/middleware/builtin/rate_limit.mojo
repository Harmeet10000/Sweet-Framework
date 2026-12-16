"""Core-private GCRA. Supply network-order address words and a per-boot seed."""
from std.collections import Array

comptime _MAX = UInt64.MAX


def _rot(x: UInt64, n: UInt64) -> UInt64:
    return (x << n) | (x >> (64 - n))


@fieldwise_init
struct _SipState(Copyable):
    var a: UInt64
    var b: UInt64
    var c: UInt64
    var d: UInt64

    def mix(mut self):
        self.a += self.b
        self.b = _rot(self.b, 13) ^ self.a
        self.a = _rot(self.a, 32)
        self.c += self.d
        self.d = _rot(self.d, 16) ^ self.c
        self.a += self.d
        self.d = _rot(self.d, 21) ^ self.a
        self.c += self.b
        self.b = _rot(self.b, 17) ^ self.c
        self.c = _rot(self.c, 32)

    def absorb(mut self, word: UInt64):
        self.d ^= word
        self.mix()
        self.a ^= word


def key_hash(
    word: UInt64, seed: UInt64, seed_hi: UInt64 = 0, domain: UInt8 = 0
) -> UInt64:
    # SipHash-1-3 of a little-endian word followed by a family tag.
    # Production callers should supply both halves of a fresh boot key.
    var v = _SipState(
        seed ^ 0x736F6D6570736575,
        seed_hi ^ 0x646F72616E646F6D,
        seed ^ 0x6C7967656E657261,
        seed_hi ^ 0x7465646279746573,
    )
    v.absorb(word)
    v.absorb(UInt64(domain) | 0x0900000000000000)
    v.c ^= 0xFF
    for _ in range(3):
        v.mix()
    return max(UInt64(1), v.a ^ v.b ^ v.c ^ v.d)


def ipv4_key(address: UInt32, seed: UInt64, seed_hi: UInt64 = 0) -> UInt64:
    return key_hash(UInt64(address), seed, seed_hi, 4)


def ipv6_key(
    high: UInt64, low: UInt64, seed: UInt64, seed_hi: UInt64 = 0
) -> UInt64:
    if high == 0 and low >> 32 == 0xFFFF:
        return ipv4_key(UInt32(low), seed, seed_hi)
    return key_hash(high, seed, seed_hi, 6)


def _ceil(n: UInt64, unit: UInt64) -> UInt64:
    return n // unit + UInt64(n % unit != 0)


@fieldwise_init
struct RateLimitDecision(Copyable):
    var allowed: Bool
    var remaining: UInt64
    var retry_after_s: UInt64
    var reset_after_ms: UInt64

    def status(self) -> Int:
        return 200 if self.allowed else 429


@fieldwise_init
struct RateLimitEntry(Copyable):
    var key_hash: UInt64
    var tat_ns: UInt64


@align(64)
struct CoreLocalBucket(Copyable):
    var slots: Array[RateLimitEntry, 4]

    def __init__(out self):
        self.slots = Array[RateLimitEntry, 4](fill=RateLimitEntry(0, 0))

    def check(
        mut self,
        key: UInt64,
        now_ns: UInt64,
        interval_ns: UInt64,
        burst_tolerance_ns: UInt64,
        cost: UInt64 = 1,
        max_cost: UInt64 = 1,
    ) -> RateLimitDecision:
        var tag = max(key, UInt64(1))
        var victim = 0
        for i in range(4):
            if self.slots[i].key_hash == tag:
                victim = i
                break
            if self.slots[i].tat_ns < self.slots[victim].tat_ns:
                victim = i
        # Minimum TAT also selects empty/expired slots first. Never clear
        # the victim on a miss until the candidate has passed admission.
        var base = max(now_ns, self.slots[victim].tat_ns)
        var unit = max(interval_ns, UInt64(1))
        var weight = max(UInt64(1), min(cost, max_cost))
        var inc = _MAX if weight > _MAX // unit else unit * weight
        var tat = base + min(_MAX - base, inc)
        var allow_at = tat - min(tat, burst_tolerance_ns)
        if now_ns < allow_at:
            return RateLimitDecision(
                False,
                0,
                _ceil(allow_at - now_ns, 1_000_000_000),
                _ceil(base - now_ns, 1_000_000),
            )
        self.slots[victim] = RateLimitEntry(tag, tat)
        var debt = tat - now_ns
        return RateLimitDecision(
            True, (burst_tolerance_ns - debt) // unit, 0, _ceil(debt, 1_000_000)
        )


struct RateLimitTable[sets: Int](Movable):
    var buckets: Array[CoreLocalBucket, Self.sets]

    def __init__(out self):
        comptime assert Self.sets > 0 and (Self.sets & (Self.sets - 1)) == 0
        self.buckets = Array[CoreLocalBucket, Self.sets](fill=CoreLocalBucket())

    def check(
        mut self,
        key: UInt64,
        now_ns: UInt64,
        interval_ns: UInt64,
        burst_tolerance_ns: UInt64,
        cost: UInt64 = 1,
        max_cost: UInt64 = 1,
    ) -> RateLimitDecision:
        return self.buckets[Int(key & UInt64(Self.sets - 1))].check(
            key, now_ns, interval_ns, burst_tolerance_ns, cost, max_cost
        )
