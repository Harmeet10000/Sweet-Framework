"""Builder IDs are durable. Frozen row references are DFS positions."""
from std.collections import Array
from std.bit import count_trailing_zeros


struct StateKind:
    comptime Atomic = 0
    comptime Compound = 1
    comptime Parallel = 2
    comptime Final = 3


comptime HAS_AFTER = 16
comptime INTERNAL = 1
comptime ALWAYS = 2
comptime SHALLOW = 4
comptime DEEP = 8


def bit(i: Int) -> UInt64:
    return UInt64(1) << UInt64(i)


@fieldwise_init
struct StateDescriptor(ImplicitlyCopyable):
    var descendants_mask: UInt64
    var default_entry_mask: UInt64
    var after_ms: UInt32
    var invoke_op_id: UInt32
    var entry_action_idx: UInt16
    var exit_action_idx: UInt16
    var state_id: UInt8
    var parent_id: UInt8
    var kind_and_flags: UInt8
    var scope_slot: UInt8

    def kind(self) -> Int:
        return Int(self.kind_and_flags & 15)


@fieldwise_init
struct TransitionRow(ImplicitlyCopyable):
    var exit_domain_mask: UInt64
    var entry_mask: UInt64
    var guard_idx: UInt16
    var action_idx: UInt16
    var flags: UInt16
    var raised_event_tag: UInt8
    var from_state: UInt8
    var event_tag: UInt16
    var target_state: UInt8
    var lca_state: UInt8
    var priority_order: UInt16
    var _reserved: UInt16


@fieldwise_init
struct HistoryDescriptor(ImplicitlyCopyable):
    var direct_children_mask: UInt64
    var fallback_entry_mask: UInt64


@fieldwise_init
struct MachineTable(Movable):
    var states: List[StateDescriptor]
    var rows: List[TransitionRow]
    var lut: Array[UInt8, 64]
    var history: List[HistoryDescriptor]
    var owners: UInt64
    var machine_digest: UInt64

    def index(self, id: UInt8) raises -> Int:
        if id >= 64 or self.lut[Int(id)] == 255:
            raise Error("UnknownState")
        return Int(self.lut[Int(id)])

    def children(self, p: Int) -> UInt64:
        var m = UInt64(0)
        for i in range(len(self.states)):
            if Int(self.states[i].parent_id) == p:
                m |= bit(i)
        return m

    def lca(self, var a: Int, b: Int) -> Int:
        while a != b and not (self.states[a].descendants_mask & bit(b)):
            a = Int(self.states[a].parent_id)
        return a

    def mermaid(self) -> String:
        var s = String("stateDiagram-v2\n")
        for i in range(len(self.states)):
            s += String('state "', self.states[i].state_id, '" as S', i, "\n")
        for r in self.rows:
            s += String(
                "S",
                r.from_state,
                " --> S",
                r.target_state,
                " : ",
                r.event_tag,
                "\n",
            )
        return s^

    def json(self) -> String:
        var s = String('{"states":[')
        for i in range(len(self.states)):
            var d = self.states[i]
            if i:
                s += ","
            s += String(
                '{"id":',
                d.state_id,
                ',"parent":',
                d.parent_id,
                ',"flags":',
                d.kind_and_flags,
                ',"scope":',
                d.scope_slot,
                ',"descendants":',
                d.descendants_mask,
                ',"default":',
                d.default_entry_mask,
                ',"after":',
                d.after_ms,
                ',"invoke":',
                d.invoke_op_id,
                ',"entry":',
                d.entry_action_idx,
                ',"exit":',
                d.exit_action_idx,
                "}",
            )
        s += '],"rows":['
        for i in range(len(self.rows)):
            var r = self.rows[i]
            if i:
                s += ","
            s += String(
                '{"from":',
                r.from_state,
                ',"to":',
                r.target_state,
                ',"event":',
                r.event_tag,
                ',"priority":',
                r.priority_order,
                ',"flags":',
                r.flags,
                ',"guard":',
                r.guard_idx,
                ',"action":',
                r.action_idx,
                ',"raise":',
                r.raised_event_tag,
                ',"lca":',
                r.lca_state,
                ',"exit":',
                r.exit_domain_mask,
                ',"entry":',
                r.entry_mask,
                ',"reserved":',
                r._reserved,
                "}",
            )
        s += String('],"owners":', self.owners, ',"history":[')
        for i in range(len(self.history)):
            if i:
                s += ","
            s += String(
                "[",
                self.history[i].direct_children_mask,
                ",",
                self.history[i].fallback_entry_mask,
                "]",
            )
        s += '],"lut":['
        for i in range(64):
            if i:
                s += ","
            s += String(self.lut[i])
        return s + "]}"

    def _compile(mut self, var r: TransitionRow) raises:
        var a = self.index(r.from_state)
        var b = self.index(r.target_state)
        var p = self.lca(a, b)
        r.from_state = UInt8(a)
        r.target_state = UInt8(b)
        r.lca_state = UInt8(p)
        if r.flags & INTERNAL:
            if a != b or r.flags & (SHALLOW | DEEP):
                raise Error("InvalidInternal")
        else:
            var include = p == a or p == b
            r.exit_domain_mask = self.states[p].descendants_mask
            if include:
                r.exit_domain_mask |= bit(p)
            r.entry_mask = self.states[b].default_entry_mask
            if r.flags & (SHALLOW | DEEP):
                if not self.states[b].descendants_mask or r.flags & (
                    SHALLOW | DEEP
                ) == (SHALLOW | DEEP):
                    raise Error("InvalidHistory")
                if not (self.owners & bit(b)):
                    if len(self.history) == 8:
                        raise Error("HistoryLimit")
                    self.owners |= bit(b)
                    self.states[b].kind_and_flags |= UInt8(
                        len(self.history) << 5
                    )
                    var children = self.children(b)
                    self.history.append(
                        HistoryDescriptor(children, r.entry_mask ^ bit(b))
                    )
                r.entry_mask = bit(b)
            var child = b
            while child != p:
                var parent = Int(self.states[child].parent_id)
                if parent != p or include:
                    r.entry_mask |= bit(parent)
                if self.states[parent].kind() == StateKind.Parallel:
                    var others = self.children(parent) ^ bit(child)
                    while others:
                        r.entry_mask |= self.states[
                            Int(count_trailing_zeros(others))
                        ].default_entry_mask
                        others &= others - 1
                child = parent
        self.rows.append(r)

    def _verify(self) raises:
        # Structural closure assumes each opaque guard may pass.
        var reachable = self.states[0].default_entry_mask
        var live = UInt64(0)
        for _ in range(len(self.states)):
            var before = reachable
            for r in self.rows:
                var a = Int(r.from_state)
                if reachable & bit(a):
                    reachable |= r.entry_mask
                    if r.flags & (SHALLOW | DEEP):
                        reachable |= self.states[
                            Int(r.target_state)
                        ].default_entry_mask
                    live |= bit(a) | self.states[a].descendants_mask
            if before == reachable:
                break
        if reachable != (self.states[0].descendants_mask | 1):
            raise Error("SW304 UnreachableState")
        for i in range(len(self.states)):
            if self.states[i].kind() == StateKind.Atomic and not (
                live & bit(i)
            ):
                raise Error("NonFinalDeadlock")


struct MachineBuilder(Movable):
    var states: List[StateDescriptor]
    var rows: List[TransitionRow]

    def __init__(out self):
        self.states = []
        self.rows = []

    def state(
        mut self,
        id: UInt8,
        parent: UInt8 = 255,
        kind: Int = 0,
        after_ms: Int = -1,
        invoke: UInt32 = 0,
        entry: UInt16 = 0,
        exit: UInt16 = 0,
    ) raises:
        if (
            id >= 64
            or kind < 0
            or kind > 3
            or after_ms < -1
            or after_ms > 4294967295
        ):
            raise Error("InvalidState")
        for d in self.states:
            if d.state_id == id:
                raise Error("DuplicateState")
        var flags = UInt8(kind)
        if after_ms >= 0:
            flags |= HAS_AFTER
        self.states.append(
            StateDescriptor(
                0,
                0,
                UInt32(max(0, after_ms)),
                invoke,
                entry,
                exit,
                id,
                parent,
                flags,
                255,
            )
        )

    def transition(
        mut self,
        source: UInt8,
        event: UInt16,
        target: UInt8,
        priority: UInt16 = 0,
        flags: UInt16 = 0,
        action: UInt16 = 0,
        `guard`: UInt16 = 0,
        reenter: Bool = True,
    ) raises:
        if `guard` > 64 or len(self.rows) >= 65535:
            raise Error("InvalidTransition")
        self.rows.append(
            TransitionRow(
                0,
                0,
                `guard`,
                action,
                flags | UInt16(not reenter),
                0,
                source,
                event,
                target,
                255,
                priority,
                0,
            )
        )

    def _visit(
        self,
        mut t: MachineTable,
        var d: StateDescriptor,
        parent: Int,
        depth: Int,
    ) raises -> Int:
        if depth > 8:
            raise Error("DepthLimit")
        var i = len(t.states)
        t.lut[Int(d.state_id)] = UInt8(i)
        d.parent_id = UInt8(parent)
        d.default_entry_mask = bit(i)
        t.states.append(d)
        var width = 0
        for c in self.states:
            if c.parent_id == d.state_id:
                var child = len(t.states)
                var w = self._visit(t, c, i, depth + 1)
                if not width or d.kind() == StateKind.Parallel:
                    d.default_entry_mask |= t.states[child].default_entry_mask
                if d.kind() == StateKind.Parallel:
                    width += w
                else:
                    width = max(width, w)
                d.descendants_mask |= (
                    bit(child) | t.states[child].descendants_mask
                )
        if width > 8 or Bool(width) != (
            d.kind() == StateKind.Compound or d.kind() == StateKind.Parallel
        ):
            raise Error("InvalidHierarchy")
        t.states[i] = d
        return max(width, 1)

    def freeze(self) raises -> MachineTable:
        var t = MachineTable([], [], Array[UInt8, 64](fill=255), [], 0, 0)
        for d in self.states:
            if d.parent_id == 255:
                if len(t.states):
                    raise Error("MultipleRoots")
                _ = self._visit(t, d, 255, 1)
        if not len(t.states) or len(t.states) != len(self.states):
            raise Error("DisconnectedHierarchy")
        # Earlier co-active nodes are ancestors or across a parallel split.
        for i in range(len(t.states)):
            if (
                t.states[i].invoke_op_id
                or t.states[i].kind_and_flags & HAS_AFTER
            ):
                var used = UInt64(0)
                for j in range(i):
                    var slot = Int(t.states[j].scope_slot)
                    var p = t.lca(i, j)
                    if slot < 4 and (
                        p == j or t.states[p].kind() == StateKind.Parallel
                    ):
                        used |= bit(slot)
                var color = Int(count_trailing_zeros(~used))
                if color >= 4:
                    raise Error("ScopeLimit")
                t.states[i].scope_slot = UInt8(color)
        for r in self.rows:
            t._compile(r)
        t._verify()
        # FNV-1a over canonical fields, independent of addresses/padding.
        var encoded = t.json()
        t.machine_digest = 14695981039346656037
        for byte in encoded.as_bytes():
            t.machine_digest = (t.machine_digest ^ UInt64(byte)) * 1099511628211
        return t^
