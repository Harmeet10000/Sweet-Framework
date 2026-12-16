"""Owner-local statechart kernel and synchronous reservation protocol."""
from std.collections import Array
from std.bit import count_trailing_zeros, count_leading_zeros
from .machine import (
    MachineTable,
    StateDescriptor,
    bit,
    SHALLOW,
    DEEP,
    ALWAYS,
    HAS_AFTER,
)

comptime IN_DISPATCH = 1
comptime max_microsteps = 32
comptime HistorySlot = UInt64


@fieldwise_init
struct StepOutput(Copyable):
    var exited_mask: UInt64
    var entered_mask: UInt64
    var matched_rows: Array[UInt16, 8]


def step(
    t: MachineTable,
    active: UInt64,
    history: Array[HistorySlot, 8],
    event: UInt16,
    guards: UInt64 = 0,
    always: Bool = False,
) -> StepOutput:
    """Guard bit n-1 supplies the pure predicate result for guard n."""
    var result = StepOutput(0, 0, Array[UInt16, 8](fill=65535))
    var candidates = Array[UInt16, 8](fill=65535)
    var count = 0
    var remaining = active
    while remaining:
        var leaf = Int(count_trailing_zeros(remaining))
        remaining &= remaining - 1
        if t.states[leaf].descendants_mask:
            continue
        var best = 65535
        while leaf != 255 and best == 65535:
            for i in range(len(t.rows)):
                var r = t.rows[i]
                if (
                    Int(r.from_state) != leaf
                    or Bool(r.flags & ALWAYS) != always
                ):
                    continue
                if not always and r.event_tag != event:
                    continue
                if r.guard_idx and not (guards & bit(Int(r.guard_idx) - 1)):
                    continue
                if (
                    best == 65535
                    or r.priority_order < t.rows[best].priority_order
                ):
                    best = i
            leaf = Int(t.states[leaf].parent_id)
        if best == 65535:
            continue
        # Stable document-order insertion, deduplicating inherited rows.
        var pos = 0
        while pos < count:
            var old = Int(candidates[pos])
            if old == best or (t.rows[old].priority_order, old) > (
                t.rows[best].priority_order,
                best,
            ):
                break
            pos += 1
        if pos < count and Int(candidates[pos]) == best:
            continue
        for j in range(count, pos, -1):
            candidates[j] = candidates[j - 1]
        candidates[pos] = UInt16(best)
        count += 1
    var wins = 0
    for i in range(count):
        var r = t.rows[Int(candidates[i])]
        var exits = active & r.exit_domain_mask
        if result.exited_mask & exits:
            continue
        result.exited_mask |= exits
        result.entered_mask |= r.entry_mask
        result.matched_rows[wins] = candidates[i]
        wins += 1
    for i in range(wins):
        var r = t.rows[Int(result.matched_rows[i])]
        if r.flags & (SHALLOW | DEEP):
            var b = Int(r.target_state)
            var d = t.states[b]
            var h = Int(d.kind_and_flags >> 5)
            var saved = history[h] & d.descendants_mask
            if result.exited_mask & bit(b):
                saved = active & d.descendants_mask
            if not saved:
                result.entered_mask |= t.history[h].fallback_entry_mask
            elif r.flags & DEEP:
                result.entered_mask |= saved
            else:
                saved &= t.history[h].direct_children_mask
                while saved:
                    result.entered_mask |= t.states[
                        Int(count_trailing_zeros(saved))
                    ].default_entry_mask
                    saved &= saved - 1
    return result^


@fieldwise_init
struct ScopeSlot(ImplicitlyCopyable):
    var scope_epoch: UInt64
    var owner: UInt8
    var timer: Bool
    var invoke: Bool
    var pending: UInt8
    var after_event: UInt16
    var invoke_event: UInt16


def _empty() -> ScopeSlot:
    return ScopeSlot(0, 255, False, False, 0, 0, 0)


trait Effects:
    """stage reserves both handles atomically. cancel also releases reservations.
    """

    def stage(mut self, state: StateDescriptor, token: ScopeSlot) -> Bool:
        ...

    def cancel(mut self, token: ScopeSlot):
        ...

    def action(mut self, id: UInt16, live: UInt8):
        ...


struct StateActor(Movable):
    var active_mask: UInt64
    var history: Array[HistorySlot, 8]
    var scopes: Array[ScopeSlot, 4]
    var actor_epoch: UInt64
    var gen: UInt32
    var active_scope_mask: UInt8
    var flags: UInt8
    var faulted: Bool
    var mailbox: Array[UInt16, 16]
    var head: Int
    var queued: Int
    var stale_events: UInt64
    var overflows: UInt64

    def __init__(out self, gen: UInt32 = 1):
        self.active_mask = 0
        self.history = Array[HistorySlot, 8](fill=0)
        self.scopes = Array[ScopeSlot, 4](fill=_empty())
        self.actor_epoch = 0
        self.gen = gen
        self.active_scope_mask = 0
        self.flags = 0
        self.faulted = False
        self.mailbox = Array[UInt16, 16](fill=0)
        self.head = 0
        self.queued = 0
        self.stale_events = 0
        self.overflows = 0

    def send(mut self, event: UInt16) raises:
        if self.faulted:
            raise Error("Faulted")
        if self.queued == 16:
            self.overflows += 1
            raise Error("MailboxFull")
        self.mailbox[(self.head + self.queued) % 16] = event
        self.queued += 1

    def complete(
        mut self,
        gen: UInt32,
        slot: Int,
        owner: UInt8,
        epoch: UInt64,
        event: UInt16,
        timer: Bool = False,
    ) -> Bool:
        if (
            gen == self.gen
            and 0 <= slot < 4
            and epoch
            and owner < 64
            and self.active_mask & bit(Int(owner))
        ):
            var s = self.scopes[slot]
            if s.owner == owner and s.scope_epoch == epoch:
                if timer and s.timer:
                    self.scopes[slot].after_event = event
                    self.scopes[slot].pending |= 1
                    self.scopes[slot].timer = False
                    return True
                if not timer and s.invoke:
                    self.scopes[slot].invoke_event = event
                    self.scopes[slot].pending |= 2
                    self.scopes[slot].invoke = False
                    return True
        self.stale_events += 1
        return False

    def _cancel[F: Effects](mut self, slot: Int, mut fx: F):
        if self.scopes[slot].scope_epoch:
            fx.cancel(self.scopes[slot])
            self.scopes[slot] = _empty()
            self.active_scope_mask &= ~UInt8(bit(slot))

    def _apply[
        F: Effects
    ](mut self, t: MachineTable, result: StepOutput, mut fx: F) raises:
        var m = result.exited_mask
        while m:
            var i = 63 - Int(count_leading_zeros(m))
            var id = t.states[i].exit_action_idx
            if id:
                fx.action(id, self.active_scope_mask)
            m ^= bit(i)
        m = result.exited_mask
        while m:
            var slot = Int(t.states[Int(count_trailing_zeros(m))].scope_slot)
            if slot < 4:
                self._cancel(slot, fx)
            m &= m - 1
        var staged = Array[ScopeSlot, 4](fill=_empty())
        var epoch = self.actor_epoch
        m = result.entered_mask
        while m:
            var i = Int(count_trailing_zeros(m))
            m &= m - 1
            var d = t.states[i]
            var slot = Int(d.scope_slot)
            if slot < 4:
                epoch += 1
                var token = ScopeSlot(
                    epoch,
                    UInt8(i),
                    Bool(d.kind_and_flags & HAS_AFTER),
                    Bool(d.invoke_op_id),
                    0,
                    0,
                    0,
                )
                if not epoch or not fx.stage(d, token):
                    for j in range(4):
                        if staged[j].scope_epoch:
                            fx.cancel(staged[j])
                    raise Error("StageFailed")
                staged[slot] = token
        m = result.exited_mask & t.owners
        while m:
            var d = t.states[Int(count_trailing_zeros(m))]
            self.history[Int(d.kind_and_flags >> 5)] = (
                self.active_mask & d.descendants_mask
            )
            m &= m - 1
        self.active_mask = (
            self.active_mask & ~result.exited_mask
        ) | result.entered_mask
        self.actor_epoch = epoch
        for j in range(4):
            if staged[j].scope_epoch:
                self.scopes[j] = staged[j]
                self.active_scope_mask |= UInt8(bit(j))
        for row in result.matched_rows:
            if row == 65535:
                break
            var id = t.rows[Int(row)].action_idx
            if id:
                fx.action(id, self.active_scope_mask)
        m = result.entered_mask
        while m:
            var id = t.states[Int(count_trailing_zeros(m))].entry_action_idx
            if id:
                fx.action(id, self.active_scope_mask)
            m &= m - 1

    def _drain[
        F: Effects
    ](mut self, t: MachineTable, mut fx: F, guards: UInt64) raises:
        if not self.active_mask:
            self._apply(
                t,
                StepOutput(
                    0,
                    t.states[0].default_entry_mask,
                    Array[UInt16, 8](fill=65535),
                ),
                fx,
            )
        var steps = 0
        while True:
            var result = step(
                t, self.active_mask, self.history, 0, guards, True
            )
            if result.matched_rows[0] == 65535:
                var event = UInt16(0)
                var found = False
                for i in range(4):
                    var s = self.scopes[i]
                    if s.pending:
                        if s.pending & 1:
                            event = s.after_event
                            self.scopes[i].pending ^= 1
                        else:
                            event = s.invoke_event
                            self.scopes[i].pending ^= 2
                        found = True
                        break
                if not found:
                    if not self.queued:
                        return
                    steps = 0
                    event = self.mailbox[self.head]
                    self.head = (self.head + 1) % 16
                    self.queued -= 1
                result = step(t, self.active_mask, self.history, event, guards)
                if result.matched_rows[0] == 65535:
                    continue
            if steps == max_microsteps:
                raise Error("MicrostepLimitExceeded")
            steps += 1
            self._apply(t, result, fx)

    def drain[
        F: Effects
    ](mut self, t: MachineTable, mut fx: F, guards: UInt64 = 0) raises:
        """Start on first drain. Faults preserve the last snapshot for inspection.
        """
        if self.faulted:
            raise Error("Faulted")
        if self.flags & IN_DISPATCH:
            return
        self.flags |= IN_DISPATCH
        try:
            self._drain(t, fx, guards)
        except e:
            self.faulted = True
            for i in range(4):
                self._cancel(i, fx)
            self.flags = 0
            raise e^
        self.flags = 0
