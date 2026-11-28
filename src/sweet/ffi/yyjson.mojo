# yyjson FFI Wrapper
# Provides safe Mojo bindings to yyjson JSON parser
#
# yyjson documentation: https://github.com/ibireme/yyjson

from sweet.core.error import Error
from std.ffi import OwnedDLHandle
from std.memory import Pointer

# ============================================================================
# yyjson Types
# ============================================================================

comptime yyjson_doc = Pointer[NoneType, MutUntrackedOrigin]
comptime yyjson_val = Pointer[NoneType, MutUntrackedOrigin]
comptime yyjson_mut_doc = Pointer[NoneType, MutUntrackedOrigin]
comptime yyjson_mut_val = Pointer[NoneType, MutUntrackedOrigin]

# Read flags
comptime YYJSON_READ_NOFLAG = 0
comptime YYJSON_READ_INSITU = 1 << 0
comptime YYJSON_READ_STOP_WHEN_DONE = 1 << 1
comptime YYJSON_READ_ALLOW_TRAILING_COMMAS = 1 << 2
comptime YYJSON_READ_ALLOW_COMMENTS = 1 << 3
comptime YYJSON_READ_ALLOW_INF_AND_NAN = 1 << 4

# Write flags
comptime YYJSON_WRITE_NOFLAG = 0
comptime YYJSON_WRITE_PRETTY = 1 << 0
comptime YYJSON_WRITE_ESCAPE_UNICODE = 1 << 1
comptime YYJSON_WRITE_ESCAPE_SLASHES = 1 << 2
comptime YYJSON_WRITE_ALLOW_INF_AND_NAN = 1 << 3

# ============================================================================
# yyjson FFI Functions
# ============================================================================

struct YYJson:
    """Safe wrapper around yyjson library."""

    # Mojo 1.2: C-ABI function-pointer types (def(...) abi("C") -> T) are
    # traits and cannot be stored in struct fields, and get_function returns an
    # origin-bound _DLCallable that borrows from the handle. Symbols are
    # therefore resolved per call through the owned handle.
    var handle: OwnedDLHandle

    def __init__(out self) raises Error:
        """Load yyjson shared library."""
        try:
            self.handle = OwnedDLHandle("vendor/yyjson/build/libyyjson.so")
        except:
            try:
                self.handle = OwnedDLHandle("vendor/yyjson/build/libyyjson.dylib")
            except:
                raise Error("Failed to load yyjson library")

    # ========================================================================
    # Read Functions
    # ========================================================================

    def read(self, dat: Pointer[UInt8, _], len: Int, flg: Int) raises Error -> yyjson_doc:
        """Read JSON from string."""
        try:
            var f = self.handle.get_function[yyjson_doc]("yyjson_read")
            return f(dat, len, flg)
        except:
            raise Error("symbol not found: yyjson_read")

    def doc_get_root(self, doc: yyjson_doc) raises Error -> yyjson_val:
        """Get root value from document."""
        try:
            var f = self.handle.get_function[yyjson_val]("yyjson_doc_get_root")
            return f(doc)
        except:
            raise Error("symbol not found: yyjson_doc_get_root")

    def doc_free(self, doc: yyjson_doc) raises Error -> None:
        """Free JSON document."""
        try:
            var f = self.handle.get_function[NoneType]("yyjson_doc_free")
            f(doc)
        except:
            raise Error("symbol not found: yyjson_doc_free")

    # ========================================================================
    # Value Type Checking
    # ========================================================================

    def is_null(self, val: yyjson_val) raises Error -> Bool:
        """Check if value is null."""
        try:
            var f = self.handle.get_function[Bool]("yyjson_is_null")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_is_null")

    def is_bool(self, val: yyjson_val) raises Error -> Bool:
        """Check if value is boolean."""
        try:
            var f = self.handle.get_function[Bool]("yyjson_is_bool")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_is_bool")

    def is_num(self, val: yyjson_val) raises Error -> Bool:
        """Check if value is number."""
        try:
            var f = self.handle.get_function[Bool]("yyjson_is_num")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_is_num")

    def is_str(self, val: yyjson_val) raises Error -> Bool:
        """Check if value is string."""
        try:
            var f = self.handle.get_function[Bool]("yyjson_is_str")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_is_str")

    def is_arr(self, val: yyjson_val) raises Error -> Bool:
        """Check if value is array."""
        try:
            var f = self.handle.get_function[Bool]("yyjson_is_arr")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_is_arr")

    def is_obj(self, val: yyjson_val) raises Error -> Bool:
        """Check if value is object."""
        try:
            var f = self.handle.get_function[Bool]("yyjson_is_obj")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_is_obj")

    # ========================================================================
    # Value Getters
    # ========================================================================

    def get_bool(self, val: yyjson_val) raises Error -> Bool:
        """Get boolean value."""
        try:
            var f = self.handle.get_function[Bool]("yyjson_get_bool")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_get_bool")

    def get_int(self, val: yyjson_val) raises Error -> Int64:
        """Get integer value."""
        try:
            var f = self.handle.get_function[Int64]("yyjson_get_int")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_get_int")

    def get_real(self, val: yyjson_val) raises Error -> Float64:
        """Get float value."""
        try:
            var f = self.handle.get_function[Float64]("yyjson_get_real")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_get_real")

    def get_str(self, val: yyjson_val) raises Error -> Pointer[UInt8, MutUntrackedOrigin]:
        """Get string value."""
        try:
            var f = self.handle.get_function[Pointer[UInt8, MutUntrackedOrigin]]("yyjson_get_str")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_get_str")

    def get_len(self, val: yyjson_val) raises Error -> Int:
        """Get string/array/object length."""
        try:
            var f = self.handle.get_function[Int]("yyjson_get_len")
            return f(val)
        except:
            raise Error("symbol not found: yyjson_get_len")

    # ========================================================================
    # Object Functions
    # ========================================================================

    def obj_get(self, obj: yyjson_val, key: Pointer[UInt8, _]) raises Error -> yyjson_val:
        """Get value from object by key."""
        try:
            var f = self.handle.get_function[yyjson_val]("yyjson_obj_get")
            return f(obj, key)
        except:
            raise Error("symbol not found: yyjson_obj_get")

    # ========================================================================
    # Write Functions
    # ========================================================================

    def write(self, val: yyjson_val, flg: Int, len: Pointer[Int, MutUntrackedOrigin]) raises Error -> Pointer[UInt8, MutUntrackedOrigin]:
        """Write JSON to string."""
        try:
            var f = self.handle.get_function[Pointer[UInt8, MutUntrackedOrigin]]("yyjson_write")
            return f(val, flg, len)
        except:
            raise Error("symbol not found: yyjson_write")

    def free(self, str: Pointer[UInt8, MutUntrackedOrigin]) raises Error -> None:
        """Free JSON string."""
        try:
            var f = self.handle.get_function[NoneType]("yyjson_free")
            f(str)
        except:
            raise Error("symbol not found: yyjson_free")


# ============================================================================
# RAII Wrapper
# ============================================================================

struct JsonDocument:
    """RAII wrapper for yyjson document."""

    var doc: yyjson_doc
    var lib: YYJson
    var valid: Bool

    def __init__(out self, json_str: String, flags: Int = YYJSON_READ_NOFLAG) raises Error:
        """Parse JSON string."""
        self.lib = YYJson()
        var data = json_str.unsafe_ptr()
        var length = json_str.byte_length()

        self.doc = self.lib.read(data, length, flags)

        # Pointer is non-nullable in Mojo 1.2; a failed parse returns a null
        # C pointer, checked here by raw address.
        if Int(self.doc) == 0:
            self.valid = False
            raise Error("Failed to parse JSON")

        self.valid = True

    def get_root(self) raises Error -> yyjson_val:
        """Get root value."""
        return self.lib.doc_get_root(self.doc)

    def __deinit__(deinit self):
        """Clean up document."""
        if self.valid:
            # deinit cannot raise; a missing symbol here is ignored.
            try:
                self.lib.doc_free(self.doc)
            except:
                pass
