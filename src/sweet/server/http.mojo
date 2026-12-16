"""HTTP/1.1 server with ordered responses and owned request bytes."""
from sweet.app import FrozenPlan, Auth
from sweet.server.tcp import TcpServer
from sweet.http.parser import RequestParser, COMPLETE, NEED_INPUT, MAX_BODY, token
from sweet.http.request import HttpRequest
from sweet.http.response import HttpResponse, FAILED
from sweet.core.result import Result, Ok
from sweet.core.error import Error
from sweet.reactor.epoll import Protocol
from std.memory import Pointer

comptime RouteHandler = def(HttpRequest) raises Error thin -> Result[
    HttpResponse, Error
]


comptime Authenticate = def(HttpRequest) thin -> Auth


def deny(request: HttpRequest) -> Auth:
    return Auth(False)


struct Routes(Protocol):
    var plan: Optional[FrozenPlan]
    var authenticate: Authenticate
    var table: Dict[String, RouteHandler]

    var limit: Int

    def __init__(out self, limit: Int = MAX_BODY):
        self.plan = None
        self.authenticate = deny
        self.limit = limit
        self.table = Dict[String, RouteHandler]()

    def dispatch(self, parser: RequestParser) -> HttpResponse:
        if parser.status != COMPLETE:
            return HttpResponse.error(parser.status, "Request rejected")
        var path = parser.request.path
        var method = parser.request.method
        var handler = self.table.get(method + " " + path)
        if handler is None and method == "HEAD":
            handler = self.table.get("GET " + path)
        if handler is None:
            handler = self.table.get(path)
        if handler is None:
            var allow = List[String]()
            for key in self.table.keys():
                var parts = key.split(" ", maxsplit=1)
                if len(parts) == 2 and String(parts[1]) == path:
                    allow.append(String(parts[0]))
            if len(allow):
                if "GET" in allow and "HEAD" not in allow:
                    allow.append("HEAD")
                var denied = HttpResponse.error(405, "Method Not Allowed")
                denied.set_header("Allow", ", ".join(allow))
                return denied^
        if handler is None and self.plan is not None:
            try:
                ref plan = self.plan.value()
                return plan.dispatch(method, path, self.authenticate(parser.request), plan.users)
            except:
                return HttpResponse.error(500, "Internal Server Error")
        if handler is None:
            return HttpResponse.error(404, "Not Found")
        try:
            var result = handler.value()(parser.request)
            if result.is_ok():
                return result^.unwrap()
        except:
            pass
        return HttpResponse.error(500, "Internal Server Error")

    def consume(
        self, mut parser: RequestParser, mut buf: List[UInt8], start: Int, n: Int
    ) raises Error -> String:
        if parser.consumed == 0:
            parser.limit = self.limit
        var step = parser.consume(Span(buf)[start:n])
        if step.status != NEED_INPUT:
            var wire = self.dispatch(parser).to_bytes(parser.request.method == "HEAD", parser.persistent)
            if wire == FAILED:
                parser.persistent = False
            return wire^
        return ""


struct HttpServer:
    var tcp_server: TcpServer
    var routes: Routes

    def __init__(out self, host: String, port: Int, body_limit: Int = MAX_BODY) raises Error:
        if not 0 <= body_limit <= 2147483647:
            raise Error("Invalid HTTP body limit")
        self.tcp_server = TcpServer(host, port)
        self.routes = Routes(body_limit)

    def mount(mut self, var plan: FrozenPlan, authenticate: Authenticate = deny):
        self.routes.plan = plan^
        self.routes.authenticate = authenticate

    def route(mut self, path: String, handler: RouteHandler, method: String = "") raises Error:
        if not path.startswith("/") or " " in path or (method != "" and not token(method)):
            raise Error("Invalid route")
        var key = path if method == "" else method + " " + path
        if key in self.routes.table:
            raise Error("Duplicate route")
        self.routes.table[key] = handler

    def handle_request(
        self, data: Pointer[UInt8, _], length: Int
    ) -> HttpResponse:
        var parser = RequestParser(self.routes.limit)
        for i in range(length):
            parser.feed(data[unsafe_offset=i])
            if parser.status != NEED_INPUT:
                break
        parser.eof()
        return self.routes.dispatch(parser)

    def run(mut self) raises Error:
        self.tcp_server.run_with(self.routes)

    def stop(mut self):
        self.tcp_server.stop()


def create_simple_server(host: String, port: Int) raises Error -> HttpServer:
    var server = HttpServer(host, port)

    def hello_handler(
        request: HttpRequest,
    ) raises Error -> Result[HttpResponse, Error]:
        return Ok[HttpResponse, Error](HttpResponse.ok("Hello from Sweet!"))

    server.route("/", hello_handler, "GET")
    return server^
