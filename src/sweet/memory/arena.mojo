"""Checked offsets for one 64-byte-aligned block. Storage lives in the pool."""

from std.math import max
from sweet.core.outcome import Outcome

comptime BLOCK_BASE_ALIGN = UInt64(64)
comptime SIMD_TAIL_PAD = UInt64(64)
comptime DEBUG_CANARY_BYTES = UInt64(8)
comptime _MAX_ARENA_SEQ = UInt64(0x0000_FFFF_FFFF_FFFF)


def color_offset_for(slab_block_idx: UInt32) -> UInt64:
    """Deterministic L1d cache-set color offset ((block_idx & 7) * 64)."""
    return (UInt64(slab_block_idx) & 7) * BLOCK_BASE_ALIGN


def mint_arena_id(core_id: UInt16, seq: UInt64) -> UInt64:
    """Pack non-zero (core_id << 48) | seq; returns 0 on invalid/exhausted seq."""
    if seq == 0 or seq > _MAX_ARENA_SEQ:
        return 0
    return (UInt64(core_id) << 48) | seq


@fieldwise_init
struct ArenaError(Copyable, Equatable, Movable):
    var code: Int
    comptime exhausted = 1
    comptime out_of_memory = 1
    comptime invalid_layout = 2
    comptime unavailable = 3

    def __eq__(self, other: Self) -> Bool:
        return self.code == other.code


@fieldwise_init
struct Reservation(Copyable, Equatable, Movable):
    var block_idx: UInt16
    var start: UInt64
    var end: UInt64
    var epoch: UInt64
    var arena_id: UInt64

    def __eq__(self, other: Self) -> Bool:
        return (
            self.block_idx == other.block_idx
            and self.start == other.start
            and self.end == other.end
            and self.epoch == other.epoch
            and self.arena_id == other.arena_id
        )


comptime ReserveResult = Outcome[Reservation, ArenaError]


struct BlockCursor(Movable):
    var capacity: UInt64
    var color_offset: UInt64
    var used: UInt64
    var epoch: UInt64
    var arena_id: UInt64
    var owner: Int
    var borrowers: UInt32
    var block_idx: UInt16
    var secret_dirty_end: UInt64
    var last_canary_end: UInt64
    var has_canary: Bool
    var resetting: Bool
    var quarantined: Bool
    var checked: Bool

    def __init__(
        out self,
        capacity: UInt64,
        owner: Int,
        arena_id: UInt64,
        block_idx: UInt16 = 0,
        checked: Bool = True,
        color_offset: UInt64 = 0,
    ):
        # Non-zero arena_id and 64-byte-aligned color_offset are required (INV-M1/M5).
        var invalid_color = (color_offset & (BLOCK_BASE_ALIGN - 1)) != 0 or (
            color_offset != 0
            and (
                capacity < SIMD_TAIL_PAD
                or color_offset > capacity - SIMD_TAIL_PAD
            )
        )
        self.arena_id = arena_id
        self.capacity = capacity
        self.color_offset = color_offset
        self.used = color_offset
        self.owner = owner
        self.epoch = 1
        self.borrowers = 0
        self.block_idx = block_idx
        self.secret_dirty_end = 0
        self.last_canary_end = 0
        self.has_canary = False
        self.resetting = False
        self.quarantined = arena_id == 0 or owner < 0 or invalid_color
        self.checked = checked

    def reserve(
        mut self,
        count: UInt64,
        stride: UInt64,
        alignment: UInt64,
        is_secret: Bool = False,
    ) -> ReserveResult:
        if self.resetting or self.quarantined or self.arena_id == 0:
            return ReserveResult.fail(ArenaError(ArenaError.unavailable))
        if (
            stride == 0
            or alignment == 0
            or alignment > BLOCK_BASE_ALIGN
            or (alignment & (alignment - 1)) != 0
        ):
            return ReserveResult.fail(ArenaError(ArenaError.invalid_layout))
        if self.capacity < SIMD_TAIL_PAD:
            return ReserveResult.fail(ArenaError(ArenaError.exhausted))
        var cap = self.capacity - SIMD_TAIL_PAD
        if (
            self.color_offset > cap
            or self.used < self.color_offset
            or self.used > cap
        ):
            return ReserveResult.fail(ArenaError(ArenaError.exhausted))
        if count == 0:
            # color_offset is 64-byte aligned, satisfying every alignment <= 64
            # while consuming 0 capacity and keeping 64 B of SIMD_TAIL_PAD live.
            return ReserveResult.ok(
                Reservation(
                    self.block_idx,
                    self.color_offset,
                    self.color_offset,
                    self.epoch,
                    self.arena_id,
                )
            )
        if count > cap:
            return ReserveResult.fail(ArenaError(ArenaError.exhausted))
        # SIMD_TAIL_PAD (>= 64) bounds self.used <= UInt64.MAX - 64 so + mask cannot wrap.
        var mask = alignment - 1
        var start = (self.used + mask) & ~mask
        var canary_bytes = DEBUG_CANARY_BYTES if self.checked else UInt64(0)
        var size = UInt128(count) * UInt128(stride)
        if (
            start > cap
            or canary_bytes > cap - start
            or size > UInt128(cap - start - canary_bytes)
        ):
            return ReserveResult.fail(ArenaError(ArenaError.exhausted))
        var end = start + UInt64(size)
        self.used = end + canary_bytes
        if self.checked:
            self.last_canary_end = end
            self.has_canary = True
        if is_secret:
            self.secret_dirty_end = max(self.secret_dirty_end, end)
        return ReserveResult.ok(
            Reservation(self.block_idx, start, end, self.epoch, self.arena_id)
        )

    def live(self, r: Reservation) -> Bool:
        if (
            self.resetting
            or self.quarantined
            or self.arena_id == 0
            or self.capacity < SIMD_TAIL_PAD
        ):
            return False
        var cap = self.capacity - SIMD_TAIL_PAD
        if (
            r.arena_id != self.arena_id
            or r.block_idx != self.block_idx
            or r.epoch == 0
            or r.epoch != self.epoch
            or r.start < self.color_offset
            or r.start > r.end
            or self.used < self.color_offset
            or self.used > cap
        ):
            return False
        if r.start == r.end:
            return r.end <= self.used
        var canary_bytes = DEBUG_CANARY_BYTES if self.checked else UInt64(0)
        return r.end <= self.used and canary_bytes <= self.used - r.end

    def borrow(mut self) -> Bool:
        if (
            self.resetting
            or self.quarantined
            or self.arena_id == 0
            or self.borrowers == UInt32.MAX
        ):
            return False
        self.borrowers += 1
        return True

    def release_borrow(mut self) -> Bool:
        if self.borrowers == 0:
            return False
        self.borrowers -= 1
        return True

    def _can_reset(mut self, worker: Int, expected: UInt64) -> Bool:
        if (
            self.resetting
            or self.quarantined
            or self.arena_id == 0
            or worker != self.owner
            or self.borrowers != 0
            or self.epoch != expected
        ):
            return False
        if self.epoch == UInt64.MAX:
            self.quarantined = True
            return False
        return True

    def reset(mut self, worker: Int, expected: UInt64) -> Bool:
        """Reset an untainted cursor. Refuses if @secret bytes require wiping."""
        if self.secret_dirty_end != 0:
            return False
        if not self._can_reset(worker, expected):
            return False
        self.resetting = True
        self.epoch += 1
        self.has_canary = False
        self.last_canary_end = 0
        self.used = self.color_offset
        self.resetting = False
        return True

    def reset[
        WipeFn: def(UInt64) -> None
    ](mut self, worker: Int, expected: UInt64, wipe: WipeFn) -> Bool:
        if not self._can_reset(worker, expected):
            return False
        self.resetting = True
        self.epoch += 1
        if self.secret_dirty_end != 0:
            wipe(self.secret_dirty_end)
            self.secret_dirty_end = 0
        self.has_canary = False
        self.last_canary_end = 0
        self.used = self.color_offset
        self.resetting = False
        return True

    def reset[
        WipeFn: def(UInt64) -> None,
        CanaryFn: def(UInt64) -> Bool,
    ](
        mut self,
        worker: Int,
        expected: UInt64,
        wipe: WipeFn,
        verify_canaries: CanaryFn,
    ) -> Bool:
        if not self._can_reset(worker, expected):
            return False
        self.resetting = True
        self.epoch += 1
        if self.secret_dirty_end != 0:
            wipe(self.secret_dirty_end)
            self.secret_dirty_end = 0
        var canary_ok = True
        if self.checked and self.has_canary:
            canary_ok = verify_canaries(self.last_canary_end)
        self.has_canary = False
        self.last_canary_end = 0
        self.used = self.color_offset
        self.resetting = False
        if not canary_ok:
            self.quarantined = True
            return False
        return True
