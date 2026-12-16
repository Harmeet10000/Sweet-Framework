from std.testing import assert_equal, assert_true, assert_false
from sweet.plugins.`trait` import PluginManifest, Route
from sweet.plugins.registry import AppPlan, ServiceDriver, Readiness


def rejects(app: AppPlan, code: String) raises:
    try:
        _ = app.freeze()
    except e:
        assert_true(String(e).startswith(code))
        assert_false("987654321" in String(e))
        return
    raise Error("unexpected freeze success " + code)


def isolation() raises:
    var app = AppPlan(["Auth", "Csrf"])
    var cases: List[String] = ["billing", "admin"]
    for name in cases:
        _ = app.mount(
            "/" + name,
            PluginManifest(
                name.copy(),
                provides_ports=[name + "_port"],
                middleware=[name + "_mw"],
                mappers={"Denied": name + "_mapper"},
                defer_hooks=[name + "_stop"],
                routes=[
                    Route(
                        "GET", "/items", "items", ["Denied", "Other", "Abort"]
                    )
                ],
            ),
        )
    app.use(
        PluginManifest(
            "shared",
            "Exported",
            middleware=["audit"],
            exports_middleware=True,
            mappers={"Other": "fallback", "Denied": "root"},
            exports_error_mappers=True,
            exports_defer_hooks=True,
            defer_hooks=["cleanup"],
        )
    )
    var frozen = app.freeze()
    assert_equal(len(frozen.operations), 2)
    for i in range(2):
        var name = String("billing") if i == 0 else String("admin")
        ref op = frozen.operations[i]
        assert_equal(op.path, "/" + name + "/items")
        assert_equal(op.middleware, ["audit", name + "_mw"])
        assert_equal(op.hooks, [name + "_stop", "cleanup"])
        assert_equal(op.mappers["Denied"], name + "_mapper")
        assert_equal(op.mappers["Other"], "fallback")
        assert_false("Abort" in op.mappers)
        assert_equal(len(op.ports), 1)
        assert_equal(op.ports[name + "_port"], i)
        assert_equal(op.guards, ["Auth", "Csrf"])
    app.use(
        PluginManifest("spy", "Exported", requires_ports=["billing_port"]),
        parent=2,
    )
    rejects(app, "SW101")


def confinement() raises:
    var routes = AppPlan()
    routes.use(
        PluginManifest(
            "bad",
            "Exported",
            exports_middleware=True,
            routes=[Route("GET", "/escape", "escape")],
        )
    )
    rejects(routes, "SW105")
    var mw = AppPlan()
    mw.use(PluginManifest("bad", "Exported", middleware=["rogue"]))
    rejects(mw, "SW105")
    var auth = AppPlan()
    _ = auth.mount(
        "/admin", PluginManifest("child", provides_ports=["AUTH_PORT"])
    )
    auth.use(PluginManifest("auth", "Exported", provides_ports=["AUTH_PORT"]))
    rejects(auth, "SW103")
    var db = AppPlan()
    _ = db.mount(
        "/db",
        PluginManifest(
            "client",
            requires_ports=["PG_PORT"],
            routes=[Route("GET", "", "fetch")],
        ),
    )
    db.use(
        PluginManifest(
            "pg", "Exported", provides_ports=["PG_PORT"], has_service=True
        )
    )
    var fake = PluginManifest(
        "InMemoryPgPlugin",
        "Exported",
        provides_ports=["PG_PORT"],
        has_service=True,
    )
    db.use(fake.copy(), allow_override=["PG_PORT"])
    var frozen = db.freeze()
    assert_equal(frozen.operations[0].ports["PG_PORT"], 2)
    assert_equal(frozen.nodes[0].edges, [2])
    assert_equal(frozen.services, [2])
    var unauthorized = AppPlan()
    unauthorized.use(
        PluginManifest("pg", "Exported", provides_ports=["PG_PORT"])
    )
    unauthorized.use(fake^)
    rejects(unauthorized, "SW103")


def paths() raises:
    var cases: List[String] = [
        "/../admin",
        "/%2f",
        "//",
        "/%5C",
        "/%00",
        "/./x",
        "/?q",
        "/a#b",
        "/%2e%2e",
    ]
    for bad in cases:
        var app = AppPlan()
        _ = app.mount(bad.copy(), PluginManifest("unsafe"))
        rejects(app, "SW203")
        var inner = AppPlan()
        _ = inner.mount(
            "/safe",
            PluginManifest("safe", routes=[Route("GET", bad.copy(), "bad")]),
        )
        rejects(inner, "SW203")
    var captures = AppPlan()
    _ = captures.mount(
        "/orgs/:id",
        PluginManifest("org", routes=[Route("GET", "/users/:id", "user")]),
    )
    rejects(captures, "SW203")
    var collision = AppPlan()
    var feature = PluginManifest(
        "billing", routes=[Route("GET", "/charges/", "list")]
    )
    _ = collision.mount("/v1", feature.copy())
    _ = collision.mount("/v2", feature.copy())
    rejects(collision, "SW203")
    var versioned = AppPlan()
    _ = versioned.mount("/v1/", feature.copy(), namespace="v1.billing")
    _ = versioned.mount("/v2/", feature^, namespace="v2.billing")
    var plan = versioned.freeze()
    assert_equal(plan.operations[0].op_id, "v1.billing.list")
    assert_equal(plan.operations[1].op_id, "v2.billing.list")
    assert_equal(plan.operations[1].path, "/v2/charges")
    var guards = AppPlan(["Auth", "Csrf"])
    _ = guards.mount("/admin", PluginManifest("admin", guard_mode="Standalone"))
    rejects(guards, "SW206")


def dependencies() raises:
    var app = AppPlan()
    var pg = PluginManifest(
        "pg",
        "Exported",
        idempotent=True,
        provides_ports=["PG_PORT"],
        has_service=True,
    )
    pg.config_digest[3] = 987654321
    app.use(PluginManifest("left", "Exported", requires_ports=["PG_PORT"]))
    app.use(pg.copy())
    app.use(PluginManifest("right", "Exported", depends_on=["pg"]))
    app.use(pg.copy())
    var plan = app.freeze()
    assert_equal(len(plan.nodes), 3)
    assert_equal(plan.services, [1])
    assert_equal(plan.nodes[0].wave, 1)
    assert_equal(plan.nodes[2].wave, 1)
    var graph = plan.graph_json()
    assert_true('"dependencies":[1]' in graph)
    assert_true('"config":"[REDACTED]"' in graph)
    assert_false("987654321" in graph)
    assert_equal(
        plan.mermaid(),
        String(
            'flowchart TD\np0["left"]\np1 --> p0\np1["pg"]\np2["right"]\np1 -->'
            " p2\n"
        ),
    )
    pg.config_digest[3] += 1
    app.use(pg^)
    rejects(app, "SW103")
    var cycle = AppPlan()
    cycle.use(PluginManifest("a", "Exported", depends_on=["b"]))
    cycle.use(PluginManifest("b", "Exported", depends_on=["a"]))
    rejects(cycle, "SW102")
    var missing = AppPlan()
    missing.use(
        PluginManifest("consumer", "Exported", requires_ports=["PG_PORT"])
    )
    rejects(missing, "SW101")


@fieldwise_init
struct FaultDriver(ServiceDriver):
    var trace: String

    def init_process(mut self, plugin: Int) -> Bool:
        return True

    def start_worker(mut self, plugin: Int, core: Int) -> Bool:
        return plugin != 1 or core != 2

    def stop_worker(mut self, plugin: Int, owner: Int):
        self.trace += String(plugin, ".", owner, " ")

    def stop_process(mut self, plugin: Int):
        self.trace += String(plugin, ".P ")


def unwind() raises:
    var app = AppPlan()
    app.use(
        PluginManifest("S1", "Exported", has_service=True, depends_on=["base"])
    )
    app.use(
        PluginManifest("S2", "Exported", has_service=True, depends_on=["base"])
    )
    app.use(PluginManifest("base", "Exported", has_service=True))
    app.use(PluginManifest("peer", "Exported", has_service=True))
    var plan = app.freeze()
    var driver = FaultDriver("")
    assert_false(plan.start(4, driver))
    assert_equal(
        driver.trace,
        String(
            "1.1 1.0 1.P 0.3 0.2 0.1 0.0 0.P 3.3 3.2 3.1 3.0 3.P 2.3 2.2 2.1"
            " 2.0 2.P "
        ),
    )


def readiness() raises:
    var app = AppPlan()
    app.use(PluginManifest("schema", "Exported"))
    for i in range(256):
        app.use(PluginManifest(String("svc", i), "Exported", has_service=True))
    var plan = app.freeze()
    assert_equal(plan.nodes[0].service_ord, -1)
    assert_equal(plan.nodes[66].service_ord, 65)
    var bits = Readiness()
    bits.update(plan.nodes[66].service_ord, True)
    bits.update(plan.nodes[256].service_ord, True)
    assert_equal(bits.words[0], UInt64(0))
    assert_equal(bits.words[1], UInt64(2))
    assert_equal(bits.words[3], UInt64(1) << 63)
    bits.update(65, False)
    assert_equal(bits.words[1], UInt64(0))
    assert_equal(bits.words[3], UInt64(1) << 63)
    app.use(PluginManifest("overflow", "Exported", has_service=True))
    rejects(app, "service capacity exceeded")


def main() raises:
    isolation()
    confinement()
    paths()
    dependencies()
    unwind()
    readiness()
    print("sweet-plugins: 6 suites passed")
