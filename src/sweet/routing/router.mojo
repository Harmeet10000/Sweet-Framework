from sweet.routing.route import Route
from sweet.routing.params import segments


@fieldwise_init
struct RouteMatch(Movable):
    var status: Int
    var index: Int
    var params: Dict[String, String]
    var allow: String


struct Router(Copyable, Movable):
    var routes: List[Route]

    def __init__(out self):
        self.routes = List[Route]()

    def add(mut self, method: String, path: String) raises:
        var route = Route(method, path)
        for old in self.routes:
            if old.method == method and old.shape == route.shape:
                raise Error("SW203")
        self.routes.append(route^)

    def resolve(self, method: String, path: String) -> RouteMatch:
        var result = RouteMatch(404, -1, Dict[String, String](), "")
        var parts: List[String]
        try:
            parts = segments(path)
        except:
            result.status = 400
            return result^
        var rank = String()
        var allow = List[String]()
        for i in range(len(self.routes)):
            ref route = self.routes[i]
            if route.rank < rank or not route.matches(parts):
                continue
            if route.rank > rank:
                rank = route.rank
                allow.clear()
                result.index = -1
            allow.append(route.method)
            if route.method == method or (
                result.index < 0 and method == "HEAD" and route.method == "GET"
            ):
                result.index = i
        if result.index >= 0:
            result.status = 200
            ref pattern = self.routes[result.index].parts
            for i in range(len(parts)):
                if pattern[i].startswith(":"):
                    result.params[String(pattern[i][byte=1:])] = parts[i]
        elif len(allow):
            result.status = 405
            if "GET" in allow and "HEAD" not in allow:
                allow.append("HEAD")
            result.allow = ", ".join(allow)
        return result^
