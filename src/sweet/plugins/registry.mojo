"""Offline plugin composition. Registration never executes service code."""

from std.collections import Array, Set
from .`trait` import (
    PluginManifest,
    Registration,
    PluginNode,
    ScopeNode,
    PluginOperation,
)


def _join(base: String, path: String, mount: Bool) raises -> String:
    if not path and not mount:
        return base.copy()
    var raw = path.lower()
    if (
        not path.startswith("/")
        or "//" in path
        or "?" in path
        or "#" in path
        or "\\" in path
        or "%2f" in raw
        or "%5c" in raw
        or "%00" in raw
    ):
        raise Error("SW203 invalid route")
    for byte in path.as_bytes():
        if byte < 32 or byte == 127:
            raise Error("SW203 control byte")
    var result = base.copy()
    for part in path.split("/"):
        if not part:
            continue
        var segment = String(part).lower().replace("%2e", ".")
        if segment == "." or segment == "..":
            raise Error("SW203 traversal")
        result += "/" + String(part)
    return result^


def _shape(path: String) raises -> String:
    var captures = List[String]()
    var shape = String()
    for part in path.split("/"):
        var s = String(part)
        if s.startswith(":") or (s.startswith("{") and s.endswith("}")):
            var key = s.replace(":", "").replace("{", "").replace("}", "")
            if not key or key in captures:
                raise Error("SW203 capture")
            captures.append(key^)
            shape += "/:"
        elif s:
            shape += "/" + s
    return shape^


def _check(m: PluginManifest, mounted: Bool) raises:
    if mounted:
        if m.scope != "Encapsulated":
            raise Error("SW105 mount")
    elif (
        m.scope != "Exported"
        or m.routes
        or (m.middleware and not m.exports_middleware)
        or (m.mappers and not m.exports_error_mappers)
        or (m.defer_hooks and not m.exports_defer_hooks)
        or (m.guards and not m.exports_perimeter)
        or m.guard_mode != "Override"
    ):
        raise Error("SW105 export")


def _same(a: PluginManifest, b: PluginManifest) -> Bool:
    var diff = UInt64(0)
    for i in range(4):
        diff |= a.config_digest[i] ^ b.config_digest[i]
    return (
        a.idempotent
        and b.idempotent
        and a.major_version == b.major_version
        and diff == 0
    )


struct Readiness:
    var words: Array[UInt64, 4]

    def __init__(out self):
        self.words = Array[UInt64, 4](fill=0)

    def update(mut self, ordinal: Int, ready: Bool) raises:
        if not 0 <= ordinal < 256:
            raise Error("service ordinal out of range")
        var mask = UInt64(1) << UInt64(ordinal % 64)
        if ready:
            self.words[ordinal // 64] |= mask
        else:
            self.words[ordinal // 64] &= ~mask


@fieldwise_init
struct Stop(Copyable, Movable):
    var plugin_id: Int
    var owner: Int  # -1 denotes the process handle


struct FrozenPlan(Movable):
    var nodes: List[PluginNode]
    var operations: List[PluginOperation]
    var services: List[Int]

    def __init__(out self):
        self.nodes = []
        self.operations = []
        self.services = []

    def _schedule(mut self, manifests: List[PluginManifest]) raises:
        var remaining = len(self.nodes)
        var wave = 0
        while remaining:
            var before = remaining
            for i in range(len(self.nodes)):
                if self.nodes[i].wave >= 0:
                    continue
                var ready = True
                for dep in self.nodes[i].edges:
                    if not 0 <= self.nodes[dep].wave < wave:
                        ready = False
                        break
                if ready:
                    self.nodes[i].wave = wave
                    remaining -= 1
                    if manifests[i].has_service:
                        if len(self.services) == 256:
                            raise Error("service capacity exceeded")
                        self.nodes[i].service_ord = len(self.services)
                        self.services.append(i)
            if remaining == before:
                raise Error("SW102 dependency cycle")
            wave += 1

    def start[T: ServiceDriver](self, cores: Int, mut driver: T) -> Bool:
        var ledger = List[Stop]()
        for i in self.services:
            if not driver.init_process(i):
                _unwind(ledger, driver)
                return False
            ledger.append(Stop(i, -1))
            for c in range(cores):
                if not driver.start_worker(i, c):
                    _unwind(ledger, driver)
                    return False
                ledger.append(Stop(i, c))
        return True

    def graph_json(self) -> String:
        var s = String('{"plugins":[')
        for i in range(len(self.nodes)):
            ref n = self.nodes[i]
            if i:
                s += ","
            s += String(
                '{"id":',
                i,
                ',"name":"',
                n.name,
                '","scope":',
                n.scope_id,
                ',"wave":',
                n.wave,
                ',"config":"[REDACTED]","dependencies":[',
            )
            for j in range(len(n.edges)):
                if j:
                    s += ","
                s += String(n.edges[j])
            s += "]}"
        return s + "]}"

    def mermaid(self) -> String:
        var s = String("flowchart TD\n")
        for i in range(len(self.nodes)):
            s += String("p", i, '["', self.nodes[i].name, '"]\n')
            for dep in self.nodes[i].edges:
                s += String("p", dep, " --> p", i, "\n")
        return s^


trait ServiceDriver:
    def init_process(mut self, plugin: Int) -> Bool:
        ...

    def start_worker(mut self, plugin: Int, core: Int) -> Bool:
        ...

    def stop_worker(mut self, plugin: Int, owner: Int):
        ...

    def stop_process(mut self, plugin: Int):
        ...


def _unwind[T: ServiceDriver](ledger: List[Stop], mut driver: T):
    for i in range(len(ledger) - 1, -1, -1):
        ref entry = ledger[i]
        if entry.owner < 0:
            driver.stop_process(entry.plugin_id)
        else:
            driver.stop_worker(entry.plugin_id, entry.owner)


def _sealed(port: String) -> Bool:
    return (
        port == "AUTH_PORT"
        or port == "AUTHORIZER_PORT"
        or port == "REVOCATION_PORT"
        or port == "CSRF_PORT"
        or port == "RATE_LIMITER_PORT"
    )


def _contribute(mut scope: ScopeNode, m: PluginManifest) raises:
    scope.middleware.extend(m.middleware.copy())
    scope.guards.extend(m.guards.copy())
    for tag in m.mappers:
        scope.mappers[tag.copy()] = m.mappers[tag].copy()
    for hook in m.defer_hooks:
        scope.hooks.insert(0, hook.copy())


struct AppPlan:
    var scopes: List[ScopeNode]
    var registrations: List[Registration]

    def __init__(out self, var guards: List[String] = []):
        self.scopes = [ScopeNode(-1, "", "", guards=guards^)]
        self.registrations = []

    def mount(
        mut self,
        var prefix: String,
        var plugin: PluginManifest,
        var namespace: String = "",
        parent: Int = 0,
    ) -> Int:
        var idx = len(self.scopes)
        self.scopes.append(ScopeNode(parent, prefix^, namespace^))
        self.registrations.append(Registration(plugin^, idx, True, []))
        return idx

    def use(
        mut self,
        var plugin: PluginManifest,
        var allow_override: List[String] = [],
        parent: Int = 0,
    ):
        self.registrations.append(
            Registration(plugin^, parent, False, allow_override^)
        )

    def freeze(self) raises -> FrozenPlan:
        var plan = FrozenPlan()
        var scopes = self.scopes.copy()
        var manifests = List[PluginManifest]()
        var names = List[Dict[String, Int]]()
        for _ in scopes:
            names.append(Dict[String, Int]())
        for r in self.registrations:
            ref m = r.manifest
            _check(m, r.mounted)
            if not m.name:
                raise Error("SW105 empty name")
            for byte in m.name.as_bytes():
                var b = Int(byte)
                if not (
                    48 <= b <= 57
                    or 65 <= b <= 90
                    or 97 <= b <= 122
                    or b == 45
                    or b == 46
                    or b == 95
                ):
                    raise Error("SW105 invalid plugin name")
            var sid = r.scope_id
            if not 0 <= sid < len(scopes):
                raise Error("SW105 invalid scope")
            if sid and r.allow_override:
                raise Error("SW103 child override")
            var prior = names[sid].get(m.name, -1)
            if prior >= 0:
                if not _same(manifests[prior], m):
                    raise Error("SW103 conflicting plugin [REDACTED]")
                continue
            var idx = len(plan.nodes)
            names[sid][m.name.copy()] = idx
            plan.nodes.append(PluginNode(m.name.copy(), sid))
            manifests.append(m.copy())
            for port in m.provides_ports:
                if port in scopes[sid].ports and (
                    _sealed(port) or port not in r.allow_override
                ):
                    raise Error("SW103 duplicate provider")
                scopes[sid].ports[port.copy()] = idx

        # Parents precede children. All direct exports are known before inheritance.
        for sid in range(len(scopes)):
            var parent = scopes[sid].parent
            if sid:
                if not 0 <= parent < sid:
                    raise Error("SW105 invalid parent")
                var base = scopes[parent].copy()
                var local = scopes[sid].copy()
                base.parent = parent
                base.prefix = _join(base.prefix, local.prefix, True)
                _ = _shape(base.prefix)
                for port in local.ports:
                    if port in base.ports:
                        raise Error("SW103 inherited port")
                    base.ports[port.copy()] = local.ports[port]
                scopes[sid] = base^
            for i in range(len(plan.nodes)):
                if plan.nodes[i].scope_id != sid:
                    continue
                ref m = manifests[i]
                if m.scope == "Encapsulated":
                    if self.scopes[sid].namespace:
                        scopes[sid].namespace = self.scopes[
                            sid
                        ].namespace.copy()
                    else:
                        if scopes[sid].namespace:
                            scopes[sid].namespace += "."
                        scopes[sid].namespace += m.name
                    if m.guard_mode == "Standalone":
                        if scopes[sid].guards and not m.public_unauthenticated:
                            raise Error("SW206 inherited guards")
                        scopes[sid].guards.clear()
                _contribute(scopes[sid], m)

        var ids = Set[String]()
        var shapes = Set[String]()
        for i in range(len(plan.nodes)):
            ref m = manifests[i]
            var sid = plan.nodes[i].scope_id
            ref scope = scopes[sid]
            for port in m.requires_ports:
                if port not in scope.ports:
                    raise Error("SW101 missing port")
                plan.nodes[i].edges.append(scope.ports[port])
            for port in m.optional_requires_ports:
                if port in scope.ports:
                    plan.nodes[i].edges.append(scope.ports[port])
            for name in m.depends_on:
                var current = sid
                while current >= 0 and name not in names[current]:
                    current = scopes[current].parent
                if current < 0:
                    raise Error("SW101 missing dependency")
                plan.nodes[i].edges.append(names[current][name])
            for route in m.routes:
                var path = _join(scope.prefix, route.path, False)
                if not path:
                    path = "/"
                var key = route.method.upper() + " " + _shape(path)
                var op = scope.namespace + "." + route.op_id
                if op in ids or key in shapes:
                    raise Error("SW203 duplicate operation")
                ids.add(op.copy())
                shapes.add(key^)
                var bound = Dict[String, String]()
                for tag in route.errors:
                    if tag == "Abort":
                        continue
                    if tag in route.mappers:
                        bound[tag.copy()] = route.mappers[tag].copy()
                    elif tag in scope.mappers:
                        bound[tag.copy()] = scope.mappers[tag].copy()
                    else:
                        raise Error("SW201 unmapped failure")
                plan.operations.append(
                    PluginOperation(
                        route.method.copy(),
                        path^,
                        op^,
                        scope.middleware.copy(),
                        bound^,
                        scope.hooks.copy(),
                        scope.guards.copy(),
                        scope.ports.copy(),
                    )
                )
        # A fully replaced root provider must not open production connections
        # in tests. An explicit dependency by plugin name still needs its service.
        for i in range(len(manifests)):
            if plan.nodes[i].scope_id or not manifests[i].provides_ports:
                continue
            var needed = False
            for port in manifests[i].provides_ports:
                if scopes[0].ports[port] == i:
                    needed = True
                    break
            if not needed:
                for node in plan.nodes:
                    if i in node.edges:
                        needed = True
                        break
            if not needed:
                manifests[i].has_service = False
        plan._schedule(manifests)
        return plan^
