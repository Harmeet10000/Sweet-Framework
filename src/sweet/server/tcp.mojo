# TCP Server Implementation
# Uses libuv for async I/O

from sweet.core.error import Error
from sweet.ffi.libuv import UVLoop, UVTcp, uv_buf_t, uv_stream_t, uv_handle_t, uv_write_t
from std.memory import Pointer, alloc, Layout

# Connection handler callback type.
# Mojo 1.2 split callable values into thin functions (assignable to named
# function-type fields) and capturing closures (only usable through inferred
# types or generic bounds). The field type is the thin spelling; listen() is
# generic over the closure-compatible spelling below.
comptime ConnectionHandler = def(Pointer[UInt8, MutUntrackedOrigin], Int) raises Error thin -> String
comptime ConnectionHandlerCallable = def(Pointer[UInt8, MutUntrackedOrigin], Int) raises Error -> String

struct TcpServer:
    """
    Async TCP server using libuv.

    Example:
        var server = TcpServer("0.0.0.0", 8000)
        server.listen(handle_connection)
        server.run()
    """

    var loop: UVLoop
    var tcp: UVTcp
    var host: String
    var port: Int
    var handler: ConnectionHandler
    var active_client: Optional[UVTcp]

    def __init__(out self, host: String, port: Int) raises Error:
        """Create TCP server bound to host:port."""
        self.host = host
        self.port = port
        self.loop = UVLoop()
        self.tcp = UVTcp(self.loop)

        def default_handler(data: Pointer[UInt8, MutUntrackedOrigin], length: Int) raises Error -> String:
            return "Sweet TCP server received data\n"

        self.handler = default_handler
        self.active_client = None

        # Bind to address
        self.tcp.bind(host, port)

    def listen[H: ConnectionHandlerCallable](mut self, handler: H, backlog: Int = 128) raises Error:
        """
        Start listening for connections.

        Args:
            handler: Function to call for each new connection
            backlog: Maximum pending connections
        """
        # Mojo 1.2 aliasing rules reject passing a mut-self-capturing closure
        # alongside a receiver derived from the same object in one call. The
        # callbacks therefore reach the server state through a raw pointer
        # captured by value, matching the reference semantics of the original
        # implicit-capture design.
        var self_ptr = Pointer(to=self).unsafe_origin_cast[MutUntrackedOrigin]()

        def alloc_callback(handle: uv_handle_t, suggested_size: Int, buf: uv_buf_t):
            _ = handle
            var read_allocation = alloc(Layout[UInt8](count=suggested_size))
            buf[].base = read_allocation^.unsafe_leak()
            buf[].len = suggested_size

        def write_callback(req: uv_write_t, status: Int) {imm self_ptr}:
            if status < 0:
                print("Write error:", status)
            if self_ptr[].active_client is not None:
                self_ptr[].active_client.value().finish_write()
                self_ptr[].active_client = None
            req.unsafe_free()

        def read_callback(stream: uv_stream_t, nread: Int, buf: uv_buf_t) {imm self_ptr, imm handler, imm write_callback}:
            _ = stream
            if nread <= 0:
                if Int(buf) != 0:
                    buf[].base.unsafe_free()
                    buf.unsafe_free()
                self_ptr[].active_client = None
                return

            try:
                var response = handler(buf[].base, nread)
                if self_ptr[].active_client is not None:
                    self_ptr[].active_client.value().read_stop()
                    self_ptr[].active_client.value().write_string(response, write_callback)
            except:
                print("Read handler error")

            buf[].base.unsafe_free()
            buf.unsafe_free()

        def connection_callback(server: uv_stream_t, status: Int) {imm self_ptr, imm read_callback}:
            _ = server
            if status < 0:
                print("Connection error:", status)
                return

            if self_ptr[].active_client is not None:
                print("Connection rejected: Week 2 server supports one active client at a time")
                return

            try:
                var client = UVTcp(self_ptr[].loop)
                client.accept_from(self_ptr[].tcp)
                self_ptr[].active_client = client^
                self_ptr[].active_client.value().read_start(alloc_callback, read_callback)
            except:
                print("Accept error")

        self.tcp.listen(backlog, connection_callback)

    def run(self) raises Error:
        """Run the event loop (blocking)."""
        print("🚀 TCP Server listening on", self.host + ":" + String(self.port))
        _ = self.loop.run()

    def stop(self) raises Error:
        """Stop the event loop."""
        self.loop.stop()


# Helper function to create a simple echo server
def create_echo_server(host: String, port: Int) raises Error -> TcpServer:
    """
    Create a simple echo server for testing.

    Example:
        var server = create_echo_server("0.0.0.0", 8000)
        server.run()
    """
    var server = TcpServer(host, port)

    # Mojo 1.2: a capture-free nested function is a thin value, which does not
    # satisfy the closure-compatible ConnectionHandlerCallable bound that
    # listen() is generic over. Capturing an enclosing value (behaviorally
    # unused) makes echo_handler a conforming closure.
    def echo_handler(data: Pointer[UInt8, MutUntrackedOrigin], length: Int) raises Error {var port} -> String:
        _ = data
        _ = length
        _ = port
        return "Sweet TCP server received data\n"

    server.listen(echo_handler)
    return server^
