# llhttp FFI Wrapper
# Provides safe Mojo bindings to llhttp HTTP parser
#
# llhttp documentation: https://github.com/nodejs/llhttp

from sweet.core.error import Error
from std.ffi import OwnedDLHandle
from std.memory import Pointer, alloc, Layout

# ============================================================================
# llhttp Types
# ============================================================================

comptime llhttp_t = Pointer[NoneType, MutUntrackedOrigin]
comptime llhttp_settings_t = Pointer[NoneType, MutUntrackedOrigin]

# HTTP Methods
comptime HTTP_GET = 1
comptime HTTP_POST = 3
comptime HTTP_PUT = 4
comptime HTTP_DELETE = 5
comptime HTTP_PATCH = 28

# Parser Types
comptime HTTP_REQUEST = 0
comptime HTTP_RESPONSE = 1
comptime HTTP_BOTH = 2

# ============================================================================
# llhttp FFI Functions
# ============================================================================

struct LLHttp:
    """Safe wrapper around llhttp library."""

    # Mojo 1.2: C-ABI function-pointer types (def(...) abi("C") -> T) are
    # traits and cannot be stored in struct fields, and get_function returns an
    # origin-bound _DLCallable that borrows from the handle. Symbols are
    # therefore resolved per call through the owned handle.
    var handle: OwnedDLHandle

    def __init__(out self) raises Error:
        """Load llhttp shared library."""
        try:
            self.handle = OwnedDLHandle("vendor/llhttp/build/libllhttp.so")
        except:
            try:
                self.handle = OwnedDLHandle("vendor/llhttp/build/libllhttp.dylib")
            except:
                raise Error("Failed to load llhttp library")

    def init(self, parser: llhttp_t, type: Int, settings: llhttp_settings_t) raises Error -> None:
        """Initialize HTTP parser."""
        try:
            var f = self.handle.get_function[NoneType]("llhttp_init")
            f(parser, type, settings)
        except:
            raise Error("symbol not found: llhttp_init")

    def execute(self, parser: llhttp_t, data: Pointer[UInt8, _], len: Int) raises Error -> Int:
        """Execute HTTP parser on data."""
        try:
            var f = self.handle.get_function[Int]("llhttp_execute")
            return f(parser, data, len)
        except:
            raise Error("symbol not found: llhttp_execute")

    def get_errno(self, parser: llhttp_t) raises Error -> Int:
        """Get parser error code."""
        try:
            var f = self.handle.get_function[Int]("llhttp_get_errno")
            return f(parser)
        except:
            raise Error("symbol not found: llhttp_get_errno")

    def get_error_reason(self, parser: llhttp_t) raises Error -> Pointer[UInt8, MutUntrackedOrigin]:
        """Get parser error reason."""
        try:
            var f = self.handle.get_function[Pointer[UInt8, MutUntrackedOrigin]]("llhttp_get_error_reason")
            return f(parser)
        except:
            raise Error("symbol not found: llhttp_get_error_reason")

    def get_method(self, parser: llhttp_t) raises Error -> Int:
        """Get HTTP method."""
        try:
            var f = self.handle.get_function[Int]("llhttp_get_method")
            return f(parser)
        except:
            raise Error("symbol not found: llhttp_get_method")

    def get_status_code(self, parser: llhttp_t) raises Error -> Int:
        """Get HTTP status code."""
        try:
            var f = self.handle.get_function[Int]("llhttp_get_status_code")
            return f(parser)
        except:
            raise Error("symbol not found: llhttp_get_status_code")

    def get_http_major(self, parser: llhttp_t) raises Error -> Int:
        """Get HTTP major version."""
        try:
            var f = self.handle.get_function[Int]("llhttp_get_http_major")
            return f(parser)
        except:
            raise Error("symbol not found: llhttp_get_http_major")

    def get_http_minor(self, parser: llhttp_t) raises Error -> Int:
        """Get HTTP minor version."""
        try:
            var f = self.handle.get_function[Int]("llhttp_get_http_minor")
            return f(parser)
        except:
            raise Error("symbol not found: llhttp_get_http_minor")

    def reset(self, parser: llhttp_t) raises Error -> None:
        """Reset parser."""
        try:
            var f = self.handle.get_function[NoneType]("llhttp_reset")
            f(parser)
        except:
            raise Error("symbol not found: llhttp_reset")

    def settings_init(self, settings: llhttp_settings_t) raises Error -> None:
        """Initialize parser settings."""
        try:
            var f = self.handle.get_function[NoneType]("llhttp_settings_init")
            f(settings)
        except:
            raise Error("symbol not found: llhttp_settings_init")


# ============================================================================
# RAII Wrapper
# ============================================================================

struct HttpParser:
    """RAII wrapper for llhttp parser."""

    var parser: llhttp_t
    var settings: llhttp_settings_t
    var lib: LLHttp
    var initialized: Bool

    def __init__(out self, type: Int = HTTP_REQUEST) raises Error:
        """Create and initialize HTTP parser."""
        self.lib = LLHttp()
        # Opaque llhttp parser/settings storage: allocate one byte and
        # reinterpret as a NoneType pointer (opaque-handle pattern).
        var parser_allocation = alloc(Layout[UInt8](count=1))
        self.parser = parser_allocation^.unsafe_leak().unsafe_bitcast[NoneType]()
        var settings_allocation = alloc(Layout[UInt8](count=1))
        self.settings = settings_allocation^.unsafe_leak().unsafe_bitcast[NoneType]()

        self.lib.settings_init(self.settings)
        self.lib.init(self.parser, type, self.settings)
        self.initialized = True

    def parse(self, data: Pointer[UInt8, _], length: Int) raises Error -> Int:
        """Parse HTTP data."""
        var result = self.lib.execute(self.parser, data, length)

        if result != length:
            var errno = self.lib.get_errno(self.parser)
            if errno != 0:
                var reason_ptr = self.lib.get_error_reason(self.parser)
                # Convert C string to Mojo String
                _ = reason_ptr
                raise Error("HTTP parse error")

        return result

    def get_method(self) raises Error -> Int:
        """Get parsed HTTP method."""
        return self.lib.get_method(self.parser)

    def get_version_major(self) raises Error -> Int:
        """Get parsed HTTP major version."""
        return self.lib.get_http_major(self.parser)

    def get_version_minor(self) raises Error -> Int:
        """Get parsed HTTP minor version."""
        return self.lib.get_http_minor(self.parser)

    def reset(self) raises Error:
        """Reset parser for reuse."""
        self.lib.reset(self.parser)

    def __deinit__(deinit self):
        """Clean up parser."""
        if self.initialized:
            self.parser.unsafe_free()
            self.settings.unsafe_free()
