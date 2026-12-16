"""Inert plugin contributions. Only canonical digests cross the config boundary."""

from std.collections import Array


struct Route(Copyable, Movable):
    var method: String
    var path: String
    var op_id: String
    var errors: List[String]
    var mappers: Dict[String, String]

    def __init__(
        out self,
        var method: String,
        var path: String,
        var op_id: String,
        var errors: List[String] = [],
        var mappers: Dict[String, String] = {},
    ):
        self.method = method^
        self.path = path^
        self.op_id = op_id^
        self.errors = errors^
        self.mappers = mappers^


struct PluginManifest(Copyable, Movable):
    var name: String
    var scope: String
    var major_version: Int
    var idempotent: Bool
    var config_digest: Array[UInt64, 4]
    var has_service: Bool
    var requires_ports: List[String]
    var optional_requires_ports: List[String]
    var provides_ports: List[String]
    var depends_on: List[String]
    var exports_middleware: Bool
    var exports_error_mappers: Bool
    var exports_defer_hooks: Bool
    var exports_perimeter: Bool
    var middleware: List[String]
    var mappers: Dict[String, String]
    var defer_hooks: List[String]
    var guards: List[String]
    var guard_mode: String
    var public_unauthenticated: Bool
    var routes: List[Route]

    def __init__(
        out self,
        var name: String,
        var scope: String = "Encapsulated",
        var major_version: Int = 1,
        var idempotent: Bool = False,
        var config_digest: Array[UInt64, 4] = Array[UInt64, 4](fill=0),
        var has_service: Bool = False,
        var requires_ports: List[String] = [],
        var optional_requires_ports: List[String] = [],
        var provides_ports: List[String] = [],
        var depends_on: List[String] = [],
        var exports_middleware: Bool = False,
        var exports_error_mappers: Bool = False,
        var exports_defer_hooks: Bool = False,
        var exports_perimeter: Bool = False,
        var middleware: List[String] = [],
        var mappers: Dict[String, String] = {},
        var defer_hooks: List[String] = [],
        var guards: List[String] = [],
        var guard_mode: String = "Override",
        var public_unauthenticated: Bool = False,
        var routes: List[Route] = [],
    ):
        self.name = name^
        self.scope = scope^
        self.major_version = major_version
        self.idempotent = idempotent
        self.config_digest = config_digest^
        self.has_service = has_service
        self.requires_ports = requires_ports^
        self.optional_requires_ports = optional_requires_ports^
        self.provides_ports = provides_ports^
        self.depends_on = depends_on^
        self.exports_middleware = exports_middleware
        self.exports_error_mappers = exports_error_mappers
        self.exports_defer_hooks = exports_defer_hooks
        self.exports_perimeter = exports_perimeter
        self.middleware = middleware^
        self.mappers = mappers^
        self.defer_hooks = defer_hooks^
        self.guards = guards^
        self.guard_mode = guard_mode^
        self.public_unauthenticated = public_unauthenticated
        self.routes = routes^


struct ScopeNode(Copyable, Movable):
    var parent: Int
    var prefix: String
    var namespace: String
    var ports: Dict[String, Int]
    var middleware: List[String]
    var mappers: Dict[String, String]
    var hooks: List[String]
    var guards: List[String]

    def __init__(
        out self,
        var parent: Int,
        var prefix: String,
        var namespace: String,
        var ports: Dict[String, Int] = {},
        var middleware: List[String] = [],
        var mappers: Dict[String, String] = {},
        var hooks: List[String] = [],
        var guards: List[String] = [],
    ):
        self.parent = parent
        self.prefix = prefix^
        self.namespace = namespace^
        self.ports = ports^
        self.middleware = middleware^
        self.mappers = mappers^
        self.hooks = hooks^
        self.guards = guards^


@fieldwise_init
struct PluginOperation(Copyable, Movable):
    var method: String
    var path: String
    var op_id: String
    var middleware: List[String]
    var mappers: Dict[String, String]
    var hooks: List[String]
    var guards: List[String]
    var ports: Dict[String, Int]


@fieldwise_init
struct Registration(Copyable, Movable):
    var manifest: PluginManifest
    var scope_id: Int
    var mounted: Bool
    var allow_override: List[String]


struct PluginNode(Copyable, Movable):
    var name: String
    var scope_id: Int
    var edges: List[Int]
    var wave: Int
    var service_ord: Int

    def __init__(
        out self,
        var name: String,
        var scope_id: Int,
        var edges: List[Int] = [],
        var wave: Int = -1,
        var service_ord: Int = -1,
    ):
        self.name = name^
        self.scope_id = scope_id
        self.edges = edges^
        self.wave = wave
        self.service_ord = service_ord
