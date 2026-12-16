from std.memory import ArcPointer
from std.sys.info import size_of
from std.testing import assert_equal, assert_false, assert_true
from sweet.core.error import Error as SweetError
from sweet.core.outcome import (
    AbortCause,
    CapacityShed,
    DeadlineExceeded,
    Defect,
    Outcome,
    PeerClosed,
    ShutdownDrain,
)
from sweet.core.result import Err, Ok, Result
from sweet.memory.arena import (
    ArenaError,
    BlockCursor,
    Reservation,
    ReserveResult,
    color_offset_for,
    mint_arena_id,
)


@fieldwise_init
struct Token(Movable):
    var n: Int


@fieldwise_init
struct DomainErr(Movable):
    var code: Int


@fieldwise_init
struct WireErr(Movable):
    var status: Int


struct Tracked(Movable):
    var tag: Int
    var drops: ArcPointer[Int]

    def __init__(out self, tag: Int, drops: ArcPointer[Int]):
        self.tag = tag
        self.drops = drops

    def __init__(out self, *, deinit move: Self):
        self.tag = move.tag
        self.drops = move.drops^

    def __deinit__(deinit self):
        self.drops[] += 1


def increment(var x: Token) -> Token:
    return Token(x.n + 1)


def to_wire(var e: DomainErr) -> WireErr:
    return WireErr(e.code + 400)


def recover_wire(var e: WireErr) -> Token:
    return Token(e.status * 10)


def expect_sweet_raise_unwrap[
    A: Movable & Deinitable, E: Movable & Deinitable
](var out: Outcome[A, E]) raises:
    var raised = False
    try:
        var _unused = out^.unwrap()
    except _:
        raised = True
    assert_true(raised)


def expect_sweet_raise_err[
    A: Movable & Deinitable, E: Movable & Deinitable
](var out: Outcome[A, E]) raises:
    var raised = False
    try:
        var _unused = out^.unwrap_err()
    except _:
        raised = True
    assert_true(raised)


def expect_sweet_raise_abort[
    A: Movable & Deinitable, E: Movable & Deinitable
](var out: Outcome[A, E]) raises:
    var raised = False
    try:
        var _unused = out^.unwrap_abort()
    except _:
        raised = True
    assert_true(raised)


def assert_reserve_err(var res: ReserveResult, expected_code: Int) raises:
    var ok = res.is_ok()
    var fail = res.is_fail()
    var abort = res.is_abort()
    var code = res^.unwrap_err().code
    assert_false(ok)
    assert_true(fail)
    assert_false(abort)
    assert_equal(code, expected_code)


def main() raises:
    test_outcome()
    test_result()
    test_drop_accounting()
    test_cursor()
    test_layout_and_coloring()
    print("PASS slice1 core")


def test_outcome() raises:
    # OUT-1: flat 7-arm Variant stores one discriminant byte (24 B, not 32 B).
    assert_equal(size_of[Outcome[UInt64, UInt64]](), 24)

    comptime TypedExit = Outcome[Token, DomainErr]

    # Ok path: disjoint predicates + pass-through across map_err / recover.
    var ok1 = TypedExit.ok(Token(7))
    var ok1_flags = (ok1.is_ok(), ok1.is_fail(), ok1.is_abort())
    var handler_calls = 0

    def fail_mapper(var e: DomainErr) {mut handler_calls} -> WireErr:
        handler_calls += 1
        return WireErr(e.code)

    def fail_recover(var e: WireErr) {mut handler_calls} -> Token:
        handler_calls += 1
        return Token(e.status)

    var ok2_val = ok1^.map_err[WireErr](fail_mapper).recover(fail_recover).unwrap().n
    assert_true(ok1_flags[0])
    assert_false(ok1_flags[1])
    assert_false(ok1_flags[2])
    assert_equal(handler_calls, 0)
    assert_equal(ok2_val, 7)

    # Distinct A != E != F non-commutative map_err -> recover pipeline.
    var f1 = TypedExit.fail(DomainErr(4))
    var f1_flags = (f1.is_ok(), f1.is_fail(), f1.is_abort())
    var f1_val = (
        f1^.map_err[WireErr, to_wire]().recover[recover_wire]().unwrap().n
    )
    assert_false(f1_flags[0])
    assert_true(f1_flags[1])
    assert_false(f1_flags[2])
    assert_equal(f1_val, 4040)

    # Monadic map + and_then + recover_with + total fold.
    def double_tok(var t: Token) -> Token:
        return Token(t.n * 2)

    def step_check(var t: Token) -> TypedExit:
        if t.n > 10:
            return TypedExit.fail(DomainErr(22))
        return TypedExit.ok(Token(t.n + 3))

    def partial_recover(
        var e: DomainErr,
    ) -> Outcome[Token, WireErr]:
        if e.code == 22:
            return Outcome[Token, WireErr].fail(WireErr(422))
        return Outcome[Token, WireErr].ok(Token(0))

    var chained = (
        TypedExit.ok(Token(6))
        .map[Token, double_tok]()
        .and_then[Token](step_check)
        .recover_with[WireErr](partial_recover)
    )
    assert_equal(chained^.unwrap_err().status, 422)

    # OUT-4: Abort bypasses map, and_then, map_err, recover, recover_with.
    var ab = TypedExit.abort(AbortCause(Defect(3, 4)))
    var ab_flags = (ab.is_ok(), ab.is_fail(), ab.is_abort())
    var ab_after = (
        ab^.map[Token, double_tok]()
        .and_then[Token](step_check)
        .map_err[WireErr](fail_mapper)
        .recover(fail_recover)
    )
    var ab_after_is_abort = ab_after.is_abort()
    var defect = ab_after^.unwrap_abort().unwrap[Defect]()
    assert_false(ab_flags[0])
    assert_false(ab_flags[1])
    assert_true(ab_flags[2])
    assert_equal(handler_calls, 0)
    assert_true(ab_after_is_abort)
    assert_equal(defect.code, 3)
    assert_equal(defect.callsite_id, 4)

    # All 5 AbortCause variants round-trip through flat storage and fold.
    var fold_score = 0

    def on_ok(var t: Token) -> Int:
        return t.n

    def on_fail(var e: DomainErr) -> Int:
        return -e.code

    def on_abort(var c: AbortCause) -> Int:
        if c.isa[PeerClosed]():
            return 100
        if c.isa[DeadlineExceeded]():
            return 200
        if c.isa[CapacityShed]():
            return 300
        if c.isa[ShutdownDrain]():
            return 400
        return 500

    fold_score += TypedExit.abort(AbortCause(PeerClosed())).fold[Int](
        on_ok, on_fail, on_abort
    )
    fold_score += TypedExit.abort(AbortCause(DeadlineExceeded())).fold[Int](
        on_ok, on_fail, on_abort
    )
    fold_score += TypedExit.abort(AbortCause(CapacityShed())).fold[Int](
        on_ok, on_fail, on_abort
    )
    fold_score += TypedExit.abort(AbortCause(ShutdownDrain())).fold[Int](
        on_ok, on_fail, on_abort
    )
    assert_equal(fold_score, 1000)

    var reported_aborts = 0

    def see_ok(var t: Token):
        pass

    def see_fail(var e: DomainErr):
        pass

    def see_abort(var c: AbortCause) {mut reported_aborts}:
        if c.isa[PeerClosed]():
            reported_aborts += 1

    TypedExit.abort(AbortCause(PeerClosed())).consume_or_report(
        see_ok, see_fail, see_abort
    )
    assert_equal(reported_aborts, 1)

    # Negative unwrap* checks: catchable SweetError, never SIGILL process abort.
    expect_sweet_raise_unwrap(TypedExit.fail(DomainErr(1)))
    expect_sweet_raise_unwrap(TypedExit.abort(AbortCause(PeerClosed())))
    expect_sweet_raise_err(TypedExit.ok(Token(1)))
    expect_sweet_raise_err(TypedExit.abort(AbortCause(PeerClosed())))
    expect_sweet_raise_abort(TypedExit.ok(Token(1)))
    expect_sweet_raise_abort(TypedExit.fail(DomainErr(1)))


def test_result() raises:
    var r_ok = Ok[Token, Token](Token(1))
    assert_true(r_ok.is_ok())
    assert_false(r_ok.is_err())
    assert_equal(r_ok^.unwrap().n, 1)

    var r_err = Err[Token, Token](Token(2))
    assert_false(r_err.is_ok())
    assert_true(r_err.is_err())
    assert_equal(r_err^.unwrap_err().n, 2)

    var bad_unwrap = False
    try:
        var _v = Err[Token, Token](Token(9)).unwrap()
    except _:
        bad_unwrap = True
    assert_true(bad_unwrap)

    var bad_unwrap_err = False
    try:
        var _e = Ok[Token, Token](Token(9)).unwrap_err()
    except _:
        bad_unwrap_err = True
    assert_true(bad_unwrap_err)


def test_drop_accounting() raises:
    var drops = ArcPointer(0)

    # Exact 1 drop on consumed Ok, Fail->recover, and mismatched unwrap error path.
    var o1 = Outcome[Tracked, Tracked].ok(Tracked(10, drops))
    var t1 = o1^.unwrap()
    assert_equal(t1.tag, 10)
    assert_equal(drops[], 1)

    def flip_tracked(var e: Tracked) -> Tracked:
        var next_drops = e.drops
        return Tracked(e.tag + 1, next_drops)

    var o2 = Outcome[Tracked, Tracked].fail(Tracked(20, drops)).recover[
        flip_tracked
    ]()
    var t2 = o2^.unwrap()
    assert_equal(t2.tag, 21)
    assert_equal(drops[], 3)

    expect_sweet_raise_err(Outcome[Tracked, Tracked].ok(Tracked(30, drops)))
    assert_equal(drops[], 4)

    var r1 = Err[Tracked, Tracked](Tracked(40, drops))
    var r_raised = False
    try:
        var _x = r1^.unwrap()
    except _:
        r_raised = True
    assert_true(r_raised)
    assert_equal(drops[], 5)


def test_cursor() raises:
    # INV-M1/M5: mint_arena_id and zero-arena_id / negative-owner quarantine.
    var aid1 = mint_arena_id(2, 7)
    var aid2 = mint_arena_id(2, 8)
    assert_equal(aid1, (UInt64(2) << 48) | 7)
    assert_equal(mint_arena_id(2, 0), 0)
    assert_equal(mint_arena_id(2, UInt64(1) << 48), 0)

    var zero_id = BlockCursor(256, 1, 0)
    assert_true(zero_id.quarantined)
    assert_false(zero_id.borrow())
    assert_false(zero_id.reset(1, 1))
    assert_reserve_err(zero_id.reserve(1, 1, 1), ArenaError.unavailable)

    var neg_owner = BlockCursor(256, -1, aid1)
    assert_true(neg_owner.quarantined)
    assert_reserve_err(neg_owner.reserve(1, 1, 1), ArenaError.unavailable)

    var cur = BlockCursor(256, 1, aid1, 2)
    var other = BlockCursor(256, 1, aid2, 2)
    var r = cur.reserve(4, 2, 1, is_secret=True).unwrap()
    assert_true(cur.live(r))
    assert_equal(r.block_idx, 2)
    var other_r = other.reserve(4, 2, 1).unwrap()
    assert_true(other.live(other_r))
    assert_false(other.live(r))

    # Forged block_idx, epoch=0, reversed bounds, and 1-byte canary intrusion fail live().
    var forged = r.copy()
    forged.block_idx = 1
    assert_false(cur.live(forged))
    forged = r.copy()
    forged.epoch = 0
    assert_false(cur.live(forged))
    forged = r.copy()
    forged.start = 5
    forged.end = 4
    assert_false(cur.live(forged))
    forged = r.copy()
    forged.end = r.end + 1  # Intrudes 1 byte into 8-byte canary [8..16)!
    assert_false(cur.live(forged))

    assert_equal(cur.secret_dirty_end, 8)
    assert_equal(cur.reserve(2, 1, 32).unwrap().start, 32)
    assert_equal(cur.secret_dirty_end, 8)
    var r_last = cur.reserve(1, 2, 64, True).unwrap()
    assert_equal(r_last.end, 66)
    assert_equal(cur.secret_dirty_end, 66)

    # Failure atomicity when used > 0 and secret_dirty_end > 0.
    var prev_used = cur.used
    assert_reserve_err(cur.reserve(500, 1, 1, True), ArenaError.exhausted)
    assert_equal(cur.used, prev_used)
    assert_equal(cur.secret_dirty_end, 66)
    assert_true(cur.live(r))
    assert_true(cur.live(r_last))

    # Borrowers, wrong owner, wrong epoch, and untainted-only reset refusal on @secret taint.
    assert_false(cur.release_borrow())
    assert_true(cur.borrow())
    assert_false(cur.reset(1, 1))
    assert_true(cur.release_borrow())
    assert_false(cur.reset(2, 1))
    assert_false(cur.reset(1, 2))
    # Untainted 2-arg reset MUST refuse while secret_dirty_end != 0!
    assert_false(cur.reset(1, 1))
    assert_equal(cur.secret_dirty_end, 66)
    assert_equal(cur.epoch, 1)
    assert_true(cur.live(r))

    var wiped_bytes = UInt64(0)
    var wipe_calls = 0

    def wipe(end: UInt64) {mut wiped_bytes, mut wipe_calls}:
        wiped_bytes += end
        wipe_calls += 1

    assert_true(cur.reset(1, 1, wipe))
    assert_equal(wiped_bytes, 66)
    assert_equal(wipe_calls, 1)
    assert_equal(cur.secret_dirty_end, 0)
    assert_equal(cur.used, 0)
    assert_equal(cur.epoch, 2)
    assert_false(cur.live(r))

    # Untainted reset MUST NOT invoke wipe(0) (non-vacuous wipe_calls check).
    var r_epoch2 = cur.reserve(8, 1, 1).unwrap()
    assert_true(cur.live(r_epoch2))
    assert_false(cur.reset(1, 1, wipe))
    assert_true(cur.reset(1, 2, wipe))
    assert_equal(wiped_bytes, 66)
    assert_equal(wipe_calls, 1)

    # Untainted 2-arg reset succeeds when secret_dirty_end == 0.
    var r_epoch3 = cur.reserve(4, 1, 1).unwrap()
    assert_true(cur.live(r_epoch3))
    assert_true(cur.reset(1, 3))
    assert_equal(cur.epoch, 4)

    # live() rejects while resetting == True or borrowers == MAX.
    var r_epoch4 = cur.reserve(4, 1, 1).unwrap()
    cur.borrowers = UInt32.MAX
    assert_false(cur.borrow())
    assert_equal(cur.borrowers, UInt32.MAX)
    cur.borrowers = 0
    cur.resetting = True
    assert_false(cur.live(r_epoch4))
    assert_false(cur.borrow())
    assert_false(cur.reset(1, 4))
    assert_reserve_err(cur.reserve(1, 1, 1), ArenaError.unavailable)
    cur.resetting = False
    assert_true(cur.live(r_epoch4))

    # Canary corruption on reset wipes @secret taint first, then quarantines!
    var _secret_r = cur.reserve(4, 1, 1, is_secret=True).unwrap()
    var checked_canary_offset = UInt64(0)

    def bad_canary(last_end: UInt64) {mut checked_canary_offset} -> Bool:
        checked_canary_offset = last_end
        return False

    assert_false(cur.reset(1, 4, wipe, bad_canary))
    assert_equal(wipe_calls, 2)
    assert_equal(checked_canary_offset, 16)
    assert_equal(cur.secret_dirty_end, 0)
    assert_true(cur.quarantined)
    assert_false(cur.live(r_epoch4))
    assert_false(cur.borrow())
    assert_reserve_err(cur.reserve(1, 1, 1), ArenaError.unavailable)

    # Epoch saturation at UInt64.MAX quarantines permanently.
    var sat = BlockCursor(256, 1, aid1)
    sat.epoch = UInt64.MAX
    assert_false(sat.reset(1, UInt64.MAX))
    assert_true(sat.quarantined)
    assert_false(sat.borrow())
    assert_reserve_err(sat.reserve(1, 1, 1), ArenaError.unavailable)


def test_layout_and_coloring() raises:
    var aid = mint_arena_id(0, 7)
    var cur = BlockCursor(128, 1, aid)
    assert_reserve_err(cur.reserve(1, 0, 1), ArenaError.invalid_layout)
    assert_reserve_err(cur.reserve(1, 1, 0), ArenaError.invalid_layout)
    assert_reserve_err(cur.reserve(1, 1, 3), ArenaError.invalid_layout)
    assert_reserve_err(cur.reserve(1, 1, 128), ArenaError.invalid_layout)
    assert_reserve_err(cur.reserve(0, 0, 1), ArenaError.invalid_layout)
    assert_reserve_err(cur.reserve(0, 1, 3), ArenaError.invalid_layout)
    assert_reserve_err(cur.reserve(UInt64.MAX, 2, 1), ArenaError.exhausted)
    assert_reserve_err(
        cur.reserve(2, UInt64(1) << 63, 1), ArenaError.exhausted
    )
    assert_reserve_err(
        cur.reserve(57, 1, 1, True), ArenaError.out_of_memory
    )
    assert_equal(cur.secret_dirty_end, 0)
    assert_equal(cur.used, 0)

    # count == 0 when self.used is unaligned (9) MUST still return 64B-aligned start
    # without consuming capacity or tainting secret_dirty_end, and pass live().
    assert_equal(cur.reserve(1, 1, 1).unwrap().end, 1)
    assert_equal(cur.used, 9)
    var empty64 = cur.reserve(0, 8, 64, is_secret=True).unwrap()
    assert_equal(empty64.start % 64, 0)
    assert_equal(empty64.start, empty64.end)
    assert_equal(cur.used, 9)
    assert_equal(cur.secret_dirty_end, 0)
    assert_true(cur.live(empty64))

    # Remaining capacity in 128B checked block: 128 - 64 (tail) = 64; 64 - 9 - 8 (canary) = 47.
    assert_reserve_err(cur.reserve(48, 1, 1), ArenaError.exhausted)
    assert_equal(cur.reserve(47, 1, 1).unwrap().end, 56)
    assert_equal(cur.used, 64)
    assert_reserve_err(cur.reserve(1, 1, 1), ArenaError.exhausted)
    var empty_at_cap = cur.reserve(0, 1, 64, True).unwrap()
    assert_equal(empty_at_cap.start % 64, 0)
    assert_true(cur.live(empty_at_cap))
    assert_equal(cur.used, 64)
    assert_equal(cur.secret_dirty_end, 0)

    var plain = BlockCursor(128, 1, mint_arena_id(0, 8), checked=False)
    assert_reserve_err(plain.reserve(65, 1, 1), ArenaError.exhausted)
    assert_equal(plain.reserve(64, 1, 1).unwrap().end, 64)

    # Blocks smaller than 64B SIMD_TAIL_PAD reject BOTH non-empty and empty reserves.
    var tiny = BlockCursor(63, 1, mint_arena_id(0, 9))
    assert_reserve_err(tiny.reserve(1, 1, 1), ArenaError.exhausted)
    assert_reserve_err(tiny.reserve(0, 1, 1), ArenaError.exhausted)

    # L1d set-coloring: color_offset = (3 & 7) * 64 = 192.
    var color = color_offset_for(3)
    assert_equal(color, 192)
    var colored = BlockCursor(
        512, 1, mint_arena_id(1, 1), block_idx=0, color_offset=color
    )
    assert_equal(colored.used, 192)
    var cz = colored.reserve(0, 8, 64).unwrap()
    assert_equal(cz.start, 192)
    assert_true(colored.live(cz))
    var c1 = colored.reserve(16, 1, 1).unwrap()
    assert_equal(c1.start, 192)
    assert_equal(c1.end, 208)
    assert_true(colored.live(c1))
    var before_color = c1.copy()
    before_color.start = 128
    before_color.end = 128
    assert_false(colored.live(before_color))
    assert_true(colored.reset(1, 1))
    assert_equal(colored.used, 192)

    # Misaligned color_offset quarantines immediately.
    var bad_color = BlockCursor(
        512, 1, mint_arena_id(1, 2), color_offset=32
    )
    assert_true(bad_color.quarantined)
    assert_reserve_err(bad_color.reserve(1, 1, 1), ArenaError.unavailable)
