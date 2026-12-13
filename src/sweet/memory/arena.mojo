"""Checked single-block offset calculations. No storage or raw pointer escapes."""
from sweet.core.result import Result, Ok, Err


@fieldwise_init
struct ArenaError(Copyable, Movable):
    var code: Int
    comptime exhausted = 1
    comptime invalid_layout = 2


@fieldwise_init
struct Reservation(Copyable, Movable):
    var start: UInt64
    var end: UInt64
    var epoch: UInt64
    var arena_id: UInt64


struct BlockCursor(Movable):
    var capacity: UInt64
    var used: UInt64
    var epoch: UInt64
    var arena_id: UInt64
    var owner: Int
    var borrowers: UInt64

    def __init__(out self, capacity: UInt64, owner: Int, arena_id: UInt64):
        # The owning pool must issue distinct IDs across live and retired blocks.
        self.arena_id = arena_id
        self.capacity = capacity
        self.used = 0
        self.owner = owner
        self.epoch = 1
        self.borrowers = 0

    def reserve(
        mut self, count: UInt64, stride: UInt64, alignment: UInt64
    ) -> Result[Reservation, ArenaError]:
        # The backing block's base must already satisfy alignment.
        if stride == 0 or alignment == 0 or (alignment & (alignment - 1)) != 0:
            return Err[Reservation, ArenaError](
                ArenaError(ArenaError.invalid_layout)
            )
        var mask = alignment - 1
        if (
            self.used > self.capacity
            or mask > UInt64(0xFFFFFFFFFFFFFFFF) - self.used
        ):
            return Err[Reservation, ArenaError](
                ArenaError(ArenaError.exhausted)
            )
        var start = (self.used + mask) & ~mask
        if start > self.capacity or count > (self.capacity - start) // stride:
            return Err[Reservation, ArenaError](
                ArenaError(ArenaError.exhausted)
            )
        self.used = start + count * stride
        return Ok[Reservation, ArenaError](
            Reservation(start, self.used, self.epoch, self.arena_id)
        )

    def live(self, r: Reservation) -> Bool:
        return (
            r.arena_id == self.arena_id
            and r.epoch == self.epoch
            and r.start <= r.end
            and r.end <= self.used
            and self.used <= self.capacity
        )

    def reset(mut self, worker: Int, expected: UInt64) -> Bool:
        if (
            worker != self.owner
            or self.borrowers != 0
            or self.epoch != expected
            or self.epoch == UInt64(0xFFFFFFFFFFFFFFFF)
        ):
            return False
        self.epoch += 1
        self.used = 0
        return True
