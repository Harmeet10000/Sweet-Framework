from std.testing import assert_equal, assert_true, assert_false
from sweet.state import (
    MachineBuilder,
    MachineTable,
    StateActor,
    StateKind,
    StateDescriptor,
    ScopeSlot,
    Effects,
    step,
    bit,
    ALWAYS,
    SHALLOW,
    DEEP,
)


struct Recorder(Effects):
    var log: String
    var fail: Int

    def __init__(out self):
        self.log = ""
        self.fail = -1

    def action(mut self, id: UInt16, live: UInt8):
        self.log += String("A", id, "/", live, " ")

    def stage(mut self, state: StateDescriptor, token: ScopeSlot) -> Bool:
        self.log += String("+", state.state_id, " ")
        return Int(state.state_id) != self.fail

    def cancel(mut self, token: ScopeSlot):
        self.log += String(
            "-", token.owner, "/", Int(token.timer), Int(token.invoke), " "
        )


def fire(
    mut a: StateActor, t: MachineTable, mut f: Recorder, event: UInt16
) raises:
    a.send(event)
    a.drain(t, f)


def chart() raises -> MachineTable:
    var b = MachineBuilder()
    b.state(63, kind=StateKind.Compound, entry=1)
    b.state(51, 63, StateKind.Compound, after_ms=900, entry=2, exit=12)
    b.state(3, 63, StateKind.Compound, entry=8, exit=18)
    b.state(32, 51, StateKind.Parallel, entry=3, exit=13)
    b.state(17, 32, StateKind.Compound, entry=4, exit=14)
    b.state(6, 32, StateKind.Compound, entry=6, exit=16)
    b.state(42, 17, after_ms=0, invoke=4, entry=5, exit=15)
    b.state(2, 17, invoke=5, entry=25, exit=35)
    b.state(1, 6, invoke=6, entry=7, exit=17)
    b.state(50, 6, invoke=7, entry=27, exit=37)
    b.state(4, 3, entry=9, exit=19)
    b.transition(42, 1, 2, priority=7, action=101)
    b.transition(1, 1, 50, priority=2, action=102)
    b.transition(42, 2, 2, priority=5, action=103)
    b.transition(1, 2, 3, priority=1, action=104)
    b.transition(42, 3, 2)
    b.transition(51, 4, 3)
    b.transition(3, 5, 51, flags=DEEP)
    b.transition(3, 6, 32, flags=SHALLOW)
    b.transition(3, 7, 32, flags=DEEP)
    b.transition(42, 8, 42, reenter=False, action=105)
    b.transition(42, 9, 42, action=106)
    return b.freeze()


def test_order_and_preemption() raises:
    var t = chart()
    var a = StateActor()
    var f = Recorder()
    a.drain(t, f)
    assert_equal(
        f.log, String("+51 +42 +1 A1/7 A2/7 A3/7 A4/7 A5/7 A6/7 A7/7 ")
    )
    var result = step(t, a.active_mask, a.history, 2)
    assert_equal(Int(result.matched_rows[0]), 3)
    assert_equal(Int(result.matched_rows[1]), 65535)
    f.log = ""
    fire(a, t, f, 2)
    assert_equal(
        f.log,
        String(
            "A17/7 A16/7 A15/7 A14/7 A13/7 A12/7 -1/10 -4/11 -7/01 A104/0 A8/0"
            " A9/0 "
        ),
    )
    assert_equal(a.active_mask, bit(0) | bit(9) | bit(10))
    fire(a, t, f, 5)
    f.log = ""
    fire(a, t, f, 1)
    assert_equal(
        f.log,
        String("A17/7 A15/7 -4/11 -7/01 +2 +50 A102/7 A101/7 A25/7 A27/7 "),
    )
    assert_equal(
        a.active_mask,
        bit(0) | bit(1) | bit(2) | bit(3) | bit(5) | bit(6) | bit(8),
    )


def test_history() raises:
    var t = chart()
    var a = StateActor()
    var f = Recorder()
    a.drain(t, f)
    var initial = a.active_mask
    fire(a, t, f, 1)
    var changed = a.active_mask
    fire(a, t, f, 4)
    assert_equal(a.history[0], changed & ~UInt64(3))
    assert_equal(a.history[1], changed & ~UInt64(7))
    fire(a, t, f, 5)
    assert_equal(a.active_mask, changed)
    fire(a, t, f, 4)
    fire(a, t, f, 7)
    assert_equal(a.active_mask, changed)
    fire(a, t, f, 4)
    fire(a, t, f, 6)
    assert_equal(a.active_mask, initial)
    assert_equal(a.history[0], changed & ~UInt64(3))


def test_independent_history() raises:
    var b = MachineBuilder()
    b.state(0, kind=StateKind.Compound)
    b.state(1, 0)
    b.state(2, 0, StateKind.Compound)
    b.state(3, 2, StateKind.Compound)
    b.state(4, 3)
    b.state(5, 3)
    b.state(6, 2)
    b.transition(1, 1, 2, flags=DEEP)
    b.transition(4, 2, 5)
    b.transition(2, 3, 1)
    b.transition(3, 4, 6)
    b.transition(6, 5, 3, flags=SHALLOW)
    b.transition(6, 6, 3, flags=DEEP)
    b.transition(5, 7, 4)
    var t = b.freeze()
    var a = StateActor()
    var f = Recorder()
    fire(a, t, f, 1)
    assert_equal(Int(a.active_mask), 29)
    fire(a, t, f, 2)
    fire(a, t, f, 3)
    fire(a, t, f, 1)
    assert_equal(Int(a.active_mask), 45)
    fire(a, t, f, 4)
    assert_equal(Int(a.active_mask), 69)
    assert_equal(Int(a.history[0]), 40)
    assert_equal(Int(a.history[1]), 32)
    fire(a, t, f, 6)
    fire(a, t, f, 7)
    fire(a, t, f, 4)
    assert_equal(Int(a.history[1]), 16)
    fire(a, t, f, 5)
    assert_equal(Int(a.active_mask), 29)
    assert_equal(Int(a.history[0]), 40)


def test_scopes() raises:
    var t = chart()
    var a = StateActor()
    var f = Recorder()
    a.drain(t, f)
    var parent = a.scopes[0].scope_epoch
    var old = a.scopes[1].scope_epoch
    var sibling = a.scopes[2].scope_epoch
    f.log = ""
    fire(a, t, f, 8)
    assert_equal(f.log, String("A105/7 "))
    assert_equal(a.scopes[1].scope_epoch, old)
    f.log = ""
    fire(a, t, f, 9)
    assert_equal(f.log, String("A15/7 -4/11 +42 A106/7 A5/7 "))
    var fresh = a.scopes[1].scope_epoch
    assert_true(fresh > old)
    assert_false(a.complete(1, 1, 4, old, 4))
    fire(a, t, f, 3)
    assert_equal(a.scopes[0].scope_epoch, parent)
    assert_equal(a.scopes[2].scope_epoch, sibling)
    assert_equal(Int(a.scopes[1].owner), 5)
    assert_false(a.complete(1, 1, 4, fresh, 4))
    assert_false(a.complete(1, 1, 5, fresh, 4))
    assert_false(a.complete(2, 2, 7, sibling, 4))
    assert_true(a.complete(1, 2, 7, sibling, 4))
    a.drain(t, f)
    assert_equal(a.active_mask, bit(0) | bit(9) | bit(10))
    assert_equal(Int(a.stale_events), 4)


def test_full() raises:
    var t = chart()
    var a = StateActor()
    var f = Recorder()
    a.drain(t, f)
    for _ in range(16):
        a.send(4)
    var error = String()
    try:
        a.send(9)
    except e:
        error = String(e)
    assert_equal(error, String("MailboxFull"))
    var epoch = a.scopes[1].scope_epoch
    assert_true(a.complete(1, 1, 4, epoch, 3))
    assert_true(a.complete(1, 1, 4, epoch, 8, True))
    f.log = ""
    a.drain(t, f)
    assert_true("A105/7 A15/7 -4/00 +2 A25/7 " in f.log)
    assert_equal(a.queued, 0)
    assert_true(Bool(a.history[0] & bit(5)))


def test_faults() raises:
    var t = chart()
    var a = StateActor()
    var f = Recorder()
    a.drain(t, f)
    var before = a.active_mask
    f.fail = 50
    f.log = ""
    var error = String()
    try:
        fire(a, t, f, 1)
    except e:
        error = String(e)
    assert_equal(error, String("StageFailed"))
    assert_equal(f.log, String("A17/7 A15/7 -4/11 -7/01 +2 +50 -5/01 -1/10 "))
    assert_equal(a.active_mask, before)
    assert_equal(Int(a.active_scope_mask), 0)
    assert_true(a.faulted)
    var b = MachineBuilder()
    b.state(1, after_ms=0)
    b.transition(1, 0, 1, flags=ALWAYS)
    var loop = b.freeze()
    var runner = StateActor()
    try:
        runner.drain(loop, f)
    except e:
        error = String(e)
    assert_equal(error, String("MicrostepLimitExceeded"))
    assert_equal(Int(runner.actor_epoch), 33)
    assert_true(runner.faulted)


def rejected(b: MachineBuilder) -> String:
    try:
        _ = b.freeze()
    except e:
        return String(e)
    return ""


def test_analysis() raises:
    var b = MachineBuilder()
    b.state(9, kind=StateKind.Compound)
    b.state(8, 9)
    b.state(1, 9)
    assert_equal(rejected(b), String("SW304 UnreachableState"))
    b.transition(8, 12, 1)
    assert_equal(rejected(b), String("NonFinalDeadlock"))
    b.transition(1, 13, 8)
    var t = b.freeze()
    assert_equal(
        t.mermaid(),
        String(
            'stateDiagram-v2\nstate "9" as S0\nstate "8" as S1\nstate "1" as'
            " S2\nS1 --> S2 : 12\nS2 --> S1 : 13\n"
        ),
    )
    assert_true(
        '{"from":1,"to":2,"event":12,"priority":0,"flags":0,"guard":0,"action":0,"raise":0,"lca":0,"exit":6,"entry":4,"reserved":0}'
        in t.json()
    )
    b.rows[0].guard_idx = 1
    var guarded = b.freeze()
    assert_true(guarded.machine_digest != t.machine_digest)
    var a = StateActor()
    var f = Recorder()
    fire(a, guarded, f, 12)
    assert_equal(Int(a.active_mask), 3)
    a.send(12)
    a.drain(guarded, f, 1)
    assert_equal(Int(a.active_mask), 5)
    var overflow = MachineBuilder()
    overflow.state(0, kind=StateKind.Parallel)
    for i in range(1, 6):
        overflow.state(UInt8(i), 0, invoke=1)
    assert_equal(rejected(overflow), String("ScopeLimit"))


def main() raises:
    test_order_and_preemption()
    test_history()
    test_independent_history()
    test_scopes()
    test_full()
    test_faults()
    test_analysis()
    print("statechart tests passed")
