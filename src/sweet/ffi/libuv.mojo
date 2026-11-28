# libuv FFI Wrapper
# Provides safe Mojo bindings to libuv event loop and TCP sockets
#
# libuv documentation: https://docs.libuv.org/en/v1.x/

from sweet.core.error import Error
from std.ffi import OwnedDLHandle, external_call
from std.memory import Pointer, alloc, Layout

# ============================================================================
# libuv Types
# ============================================================================

struct UVBuf:
    var base: Pointer[UInt8, MutUntrackedOrigin]
    var len: Int

comptime uv_loop_t = Pointer[NoneType, MutUntrackedOrigin]
comptime uv_tcp_t = Pointer[NoneType, MutUntrackedOrigin]
comptime uv_stream_t = Pointer[NoneType, MutUntrackedOrigin]
comptime uv_handle_t = Pointer[NoneType, MutUntrackedOrigin]
comptime uv_buf_t = Pointer[UVBuf, MutUntrackedOrigin]
comptime uv_write_t = Pointer[NoneType, MutUntrackedOrigin]

# Callback types
comptime uv_alloc_cb = def(uv_handle_t, Int, uv_buf_t) -> None
comptime uv_read_cb = def(uv_stream_t, Int, uv_buf_t) -> None
comptime uv_connection_cb = def(uv_stream_t, Int) -> None
comptime uv_write_cb = def(uv_write_t, Int) -> None
comptime uv_close_cb = def(uv_handle_t) -> None

# ============================================================================
# libuv Constants
# ============================================================================

comptime UV_RUN_DEFAULT = 0
comptime UV_RUN_ONCE = 1
comptime UV_RUN_NOWAIT = 2

# ============================================================================
# libuv FFI Functions
# ============================================================================

struct LibUV:
    """Safe wrapper around libuv library."""

    # Mojo 1.2: external_call resolves symbols at link time, which is not
    # possible for a dlopened runtime library, and get_function returns an
    # origin-bound _DLCallable that cannot be cached in a struct field.
    # Symbols are therefore resolved per call through the owned handle.
    var handle: OwnedDLHandle

    def __init__(out self) raises Error:
        """Load libuv shared library."""
        # Try different library names based on platform
        try:
            self.handle = OwnedDLHandle("libuv.so.1")  # Linux
        except:
            try:
                self.handle = OwnedDLHandle("libuv.1.dylib")  # macOS
            except:
                try:
                    self.handle = OwnedDLHandle("libuv.dll")  # Windows
                except:
                    raise Error("Failed to load libuv library")

    # ========================================================================
    # Event Loop Functions
    # ========================================================================

    def loop_init(self, loop: uv_loop_t) raises Error -> Int:
        """Initialize event loop."""
        try:
            var f = self.handle.get_function[Int]("uv_loop_init")
            return f(loop)
        except:
            raise Error("symbol not found: uv_loop_init")

    def loop_close(self, loop: uv_loop_t) raises Error -> Int:
        """Close event loop."""
        try:
            var f = self.handle.get_function[Int]("uv_loop_close")
            return f(loop)
        except:
            raise Error("symbol not found: uv_loop_close")

    def run(self, loop: uv_loop_t, mode: Int) raises Error -> Int:
        """Run event loop."""
        try:
            var f = self.handle.get_function[Int]("uv_run")
            return f(loop, mode)
        except:
            raise Error("symbol not found: uv_run")

    def stop(self, loop: uv_loop_t) raises Error -> None:
        """Stop event loop."""
        try:
            var f = self.handle.get_function[NoneType]("uv_stop")
            f(loop)
        except:
            raise Error("symbol not found: uv_stop")

    # ========================================================================
    # TCP Functions
    # ========================================================================

    def tcp_init(self, loop: uv_loop_t, tcp: uv_tcp_t) raises Error -> Int:
        """Initialize TCP handle."""
        try:
            var f = self.handle.get_function[Int]("uv_tcp_init")
            return f(loop, tcp)
        except:
            raise Error("symbol not found: uv_tcp_init")

    def tcp_bind(self, tcp: uv_tcp_t, addr: Pointer[NoneType, MutUntrackedOrigin], flags: Int) raises Error -> Int:
        """Bind TCP socket to address."""
        try:
            var f = self.handle.get_function[Int]("uv_tcp_bind")
            return f(tcp, addr, flags)
        except:
            raise Error("symbol not found: uv_tcp_bind")

    # Mojo 1.2 closures cannot convert to named non-thin function types, so the
    # callback-taking wrappers are generic over the callable instead of taking
    # the alias type directly. The aliases document the required C signature.
    def listen[CB: uv_connection_cb](self, stream: uv_stream_t, backlog: Int, cb: CB) raises Error -> Int:
        """Listen for connections."""
        try:
            var f = self.handle.get_function[Int]("uv_listen")
            return f(stream, backlog, cb)
        except:
            raise Error("symbol not found: uv_listen")

    def accept(self, server: uv_stream_t, client: uv_stream_t) raises Error -> Int:
        """Accept connection."""
        try:
            var f = self.handle.get_function[Int]("uv_accept")
            return f(server, client)
        except:
            raise Error("symbol not found: uv_accept")

    def read_start[ACB: uv_alloc_cb, RCB: uv_read_cb](self, stream: uv_stream_t, alloc_cb: ACB, read_cb: RCB) raises Error -> Int:
        """Start reading from stream."""
        try:
            var f = self.handle.get_function[Int]("uv_read_start")
            return f(stream, alloc_cb, read_cb)
        except:
            raise Error("symbol not found: uv_read_start")

    def read_stop(self, stream: uv_stream_t) raises Error -> Int:
        """Stop reading from stream."""
        try:
            var f = self.handle.get_function[Int]("uv_read_stop")
            return f(stream)
        except:
            raise Error("symbol not found: uv_read_stop")

    def write[WCB: uv_write_cb](self, req: uv_write_t, stream: uv_stream_t, bufs: uv_buf_t, nbufs: Int, cb: WCB) raises Error -> Int:
        """Write to stream."""
        try:
            var f = self.handle.get_function[Int]("uv_write")
            return f(req, stream, bufs, nbufs, cb)
        except:
            raise Error("symbol not found: uv_write")

    def close[C: uv_close_cb](self, handle: uv_handle_t, close_cb: C) raises Error -> None:
        """Close handle."""
        try:
            var f = self.handle.get_function[NoneType]("uv_close")
            f(handle, close_cb)
        except:
            raise Error("symbol not found: uv_close")

    # ========================================================================
    # Address Functions
    # ========================================================================

    def ip4_addr(self, ip: Pointer[UInt8, _], port: Int, addr: Pointer[NoneType, MutUntrackedOrigin]) raises Error -> Int:
        """Create IPv4 address."""
        try:
            var f = self.handle.get_function[Int]("uv_ip4_addr")
            return f(ip, port, addr)
        except:
            raise Error("symbol not found: uv_ip4_addr")

    def ip6_addr(self, ip: Pointer[UInt8, _], port: Int, addr: Pointer[NoneType, MutUntrackedOrigin]) raises Error -> Int:
        """Create IPv6 address."""
        try:
            var f = self.handle.get_function[Int]("uv_ip6_addr")
            return f(ip, port, addr)
        except:
            raise Error("symbol not found: uv_ip6_addr")

    # ========================================================================
    # Error Handling
    # ========================================================================

    def strerror(self, err: Int) raises Error -> Pointer[UInt8, MutUntrackedOrigin]:
        """Get error string."""
        try:
            var f = self.handle.get_function[Pointer[UInt8, MutUntrackedOrigin]]("uv_strerror")
            return f(err)
        except:
            raise Error("symbol not found: uv_strerror")

    def err_name(self, err: Int) raises Error -> Pointer[UInt8, MutUntrackedOrigin]:
        """Get error name."""
        try:
            var f = self.handle.get_function[Pointer[UInt8, MutUntrackedOrigin]]("uv_err_name")
            return f(err)
        except:
            raise Error("symbol not found: uv_err_name")


# ============================================================================
# RAII Wrappers for Safety
# ============================================================================

struct UVLoop:
    """RAII wrapper for uv_loop_t."""
    
    var loop: uv_loop_t
    var lib: LibUV
    var initialized: Bool
    
    def __init__(out self) raises Error:
        """Create and initialize event loop."""
        self.lib = LibUV()
        # Opaque uv_loop_t storage: allocate one byte (malloc(1) equivalent for
        # an opaque handle) and reinterpret as a NoneType pointer.
        var loop_allocation = alloc(Layout[UInt8](count=1))
        self.loop = loop_allocation^.unsafe_leak().unsafe_bitcast[NoneType]()
        var result = self.lib.loop_init(self.loop)
        if result < 0:
            raise Error("Failed to initialize libuv loop")
        self.initialized = True
    
    def run(self, mode: Int = UV_RUN_DEFAULT) raises Error -> Int:
        """Run event loop."""
        return self.lib.run(self.loop, mode)

    def stop(self) raises Error:
        """Stop event loop."""
        self.lib.stop(self.loop)

    def __deinit__(deinit self):
        """Clean up event loop."""
        if self.initialized:
            # deinit cannot raise; a symbol-resolution failure here is ignored.
            try:
                _ = self.lib.loop_close(self.loop)
            except:
                pass
            self.loop.unsafe_free()


struct UVTcp:
    """RAII wrapper for uv_tcp_t."""
    
    var tcp: uv_tcp_t
    var lib: LibUV
    var initialized: Bool
    var write_buffer: Optional[uv_buf_t]
    var write_response: Optional[String]
    
    def __init__(out self, loop: UVLoop) raises Error:
        """Create and initialize TCP handle."""
        self.lib = LibUV()
        # Opaque uv_tcp_t storage: allocate one byte and reinterpret as a
        # NoneType pointer (same opaque-handle pattern as UVLoop).
        var tcp_allocation = alloc(Layout[UInt8](count=1))
        self.tcp = tcp_allocation^.unsafe_leak().unsafe_bitcast[NoneType]()
        self.write_buffer = None
        self.write_response = None
        var result = self.lib.tcp_init(loop.loop, self.tcp)
        if result < 0:
            raise Error("Failed to initialize TCP handle")
        self.initialized = True
    
    def bind(self, ip: String, port: Int) raises Error:
        """Bind TCP socket to address."""
        var addr_allocation = alloc(Layout[UInt8](count=1))
        var addr = addr_allocation^.unsafe_leak().unsafe_bitcast[NoneType]()
        var ip_ptr = ip.unsafe_ptr()
        var result = self.lib.ip4_addr(ip_ptr, port, addr)
        if result < 0:
            addr.unsafe_free()
            raise Error("Failed to create address")

        var bind_result = self.lib.tcp_bind(self.tcp, addr, 0)
        addr.unsafe_free()

        if bind_result < 0:
            raise Error("Failed to bind TCP socket")
    
    def listen[CB: uv_connection_cb](self, backlog: Int, callback: CB) raises Error:
        """Listen for connections."""
        var result = self.lib.listen(self.tcp, backlog, callback)
        if result < 0:
            raise Error("Failed to listen on TCP socket")

    def accept_from(self, server: UVTcp) raises Error:
        """Accept a new connection from a listening server."""
        var result = self.lib.accept(server.tcp, self.tcp)
        if result < 0:
            raise Error("Failed to accept TCP connection")

    def read_start[ACB: uv_alloc_cb, RCB: uv_read_cb](self, alloc_cb: ACB, read_cb: RCB) raises Error:
        """Start reading from this TCP stream."""
        var result = self.lib.read_start(self.tcp, alloc_cb, read_cb)
        if result < 0:
            raise Error("Failed to start reading from TCP stream")

    def read_stop(self) raises Error:
        """Stop reading from this TCP stream."""
        var result = self.lib.read_stop(self.tcp)
        if result < 0:
            raise Error("Failed to stop reading from TCP stream")

    def write_string[WCB: uv_write_cb](mut self, response: String, callback: WCB) raises Error:
        """Write a string response to this TCP stream."""
        var req_allocation = alloc(Layout[UInt8](count=1))
        var req = req_allocation^.unsafe_leak().unsafe_bitcast[NoneType]()
        var buf_allocation = alloc(Layout[UVBuf](count=1))
        var buf = buf_allocation^.unsafe_leak()
        self.write_response = response
        # Rebuild the borrowed string pointer as a MutUntrackedOrigin pointer
        # so it can be stored in the mutable UVBuf.base field.
        buf[].base = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=Int(self.write_response.value().unsafe_ptr()))
        buf[].len = self.write_response.value().byte_length()
        self.write_buffer = buf

        var result = self.lib.write(req, self.tcp, buf, 1, callback)
        if result < 0:
            self.finish_write()
            req.unsafe_free()
            raise Error("Failed to write to TCP stream")

    def finish_write(mut self):
        """Release retained state for the current write."""
        if self.write_buffer is not None:
            self.write_buffer.value().unsafe_free()
            self.write_buffer = None
        self.write_response = None

    def __deinit__(deinit self):
        """Clean up TCP handle."""
        if self.write_buffer is not None:
            self.write_buffer.value().unsafe_free()
        if self.initialized:
            self.tcp.unsafe_free()
