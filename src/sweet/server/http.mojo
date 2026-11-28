# HTTP Server Implementation
# Combines TCP server with HTTP parser

from sweet.server.tcp import TcpServer
from sweet.ffi.llhttp import HttpParser, HTTP_REQUEST, HTTP_GET, HTTP_POST
from sweet.http.request import HttpRequest
from sweet.http.response import HttpResponse
from sweet.core.result import Result, Ok
from sweet.core.error import Error
from std.memory import Pointer

# Route handler type. The thin spelling is required because Mojo 1.2 thin
# functions only assign to thin function-type fields (Dict values here).
comptime RouteHandler = def(HttpRequest) raises Error thin -> Result[HttpResponse, Error]

struct HttpServer:
    """
    HTTP/1.1 server built on TCP server and llhttp parser.
    
    Example:
        var server = HttpServer("0.0.0.0", 8000)
        server.route("/", hello_handler)
        server.run()
    """
    
    var tcp_server: TcpServer
    var parser: HttpParser
    var routes: Dict[String, RouteHandler]
    
    def __init__(out self, host: String, port: Int) raises Error:
        """Create HTTP server bound to host:port."""
        self.tcp_server = TcpServer(host, port)
        self.parser = HttpParser(HTTP_REQUEST)
        self.routes = Dict[String, RouteHandler]()

    def route(mut self, path: String, handler: RouteHandler) raises Error:
        """
        Register a route handler.
        
        Args:
            path: URL path (e.g., "/", "/users")
            handler: Function to handle requests to this path
        """
        self.routes[path] = handler

    def handle_request(mut self, data: Pointer[UInt8, _], length: Int) raises Error -> HttpResponse:
        """
        Parse HTTP request and route to handler.
        
        Args:
            data: Raw HTTP request bytes
            length: Number of bytes
            
        Returns:
            HTTP response to send back
        """
        _ = self.parser.parse(data, length)

        var method_code = self.parser.get_method()
        var version_major = self.parser.get_version_major()
        var version_minor = self.parser.get_version_minor()

        var method = "UNKNOWN"
        if method_code == HTTP_GET:
            method = "GET"
        elif method_code == HTTP_POST:
            method = "POST"

        # Keep the path explicit until llhttp path extraction is added in a later slice.
        var request = HttpRequest(method, "/")
        request.version = (version_major, version_minor)

        # Dict.get + Optional check avoids DictKeyError, which is a different
        # error type than the sweet Error this function is declared to raise.
        var route_handler = self.routes.get(request.path)
        if route_handler is not None:
            var result = route_handler.value()(request)
            if result.is_ok():
                return result.unwrap()

            var route_error = result.unwrap_err()
            return HttpResponse.error(500, route_error.describe())

        return HttpResponse.error(404, "Not Found")

    def run(mut self) raises Error:
        """Start the HTTP server (blocking)."""
        print("🌐 HTTP Server starting...")

        # Mojo 1.2: passing a mut-self-capturing closure alongside a receiver
        # derived from the same object is rejected by the aliasing checker, so
        # the handler reaches the server through a raw pointer captured by
        # value (same reference semantics as the original implicit capture).
        var self_ptr = Pointer(to=self).unsafe_origin_cast[MutUntrackedOrigin]()

        def connection_handler(data: Pointer[UInt8, MutUntrackedOrigin], length: Int) raises Error {imm self_ptr} -> String:
            self_ptr[].parser.reset()
            var response = self_ptr[].handle_request(data, length)
            return response.to_bytes()

        self.tcp_server.listen(connection_handler)
        self.tcp_server.run()

    def stop(self) raises Error:
        """Stop the HTTP server."""
        self.tcp_server.stop()


# Helper function to create a simple HTTP server
def create_simple_server(host: String, port: Int) raises Error -> HttpServer:
    """
    Create a simple HTTP server with a hello world handler.
    
    Example:
        var server = create_simple_server("0.0.0.0", 8000)
        server.run()
    """
    var server = HttpServer(host, port)
    
    def hello_handler(request: HttpRequest) raises Error -> Result[HttpResponse, Error]:
        var response = HttpResponse(200)
        response.body = "Hello from Sweet!"
        return Ok[HttpResponse, Error](response^)
    
    server.route("/", hello_handler)
    return server^
