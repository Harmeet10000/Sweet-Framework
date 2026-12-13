"""Linux TCP bootstrap. A raw handler replies to the first nonempty read."""
from std.memory import Pointer
from sweet.core.error import Error
from sweet.http.parser import RequestParser
from sweet.reactor.epoll import Protocol, serve

comptime ConnectionHandler = def(
    Pointer[UInt8, MutUntrackedOrigin], Int
) raises Error thin -> String


def default_handler(
    data: Pointer[UInt8, MutUntrackedOrigin], length: Int
) raises Error -> String:
    return "Sweet TCP server received data\n"


@fieldwise_init
struct Raw(Protocol):
    var handler: ConnectionHandler

    def consume(
        self, mut parser: RequestParser, mut buf: List[UInt8], start: Int, n: Int
    ) raises Error -> String:
        return self.handler(
            buf.unsafe_ptr().unsafe_offset(start).unsafe_origin_cast[MutUntrackedOrigin](), n - start
        )


struct TcpServer:
    var host: String
    var port: Int
    var backlog: Int
    var handler: ConnectionHandler
    var running: Bool

    def __init__(out self, host: String, port: Int):
        self.host = host
        self.port = port
        self.backlog = 128
        self.handler = default_handler
        self.running = False

    def listen(mut self, handler: ConnectionHandler, backlog: Int = 128):
        self.handler = handler
        self.backlog = backlog

    def run_with[P: Protocol](mut self, protocol: P) raises Error:
        self.running = True
        try:
            serve(
                self.host,
                self.port,
                self.backlog,
                protocol,
                Pointer(to=self.running).unsafe_origin_cast[
                    MutUntrackedOrigin
                ](),
            )
        finally:
            self.running = False

    def run(mut self) raises Error:
        var handler = Raw(self.handler)
        self.run_with(handler)

    def stop(mut self):
        self.running = False


def create_echo_server(host: String, port: Int) raises Error -> TcpServer:
    return TcpServer(host, port)
