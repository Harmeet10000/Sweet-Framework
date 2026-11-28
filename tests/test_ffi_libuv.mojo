# Test libuv FFI wrapper

from sweet.ffi.libuv import LibUV, UVLoop, UVTcp

def test_libuv_load() raises Error:
    """Test that libuv library loads successfully."""
    print("Testing libuv library loading...")
    var lib = LibUV()
    print("✓ libuv loaded successfully")

def test_event_loop_creation() raises Error:
    """Test event loop creation and cleanup."""
    print("Testing event loop creation...")
    var loop = UVLoop()
    print("✓ Event loop created successfully")
    # Loop will be cleaned up automatically by RAII

def test_tcp_creation() raises Error:
    """Test TCP handle creation."""
    print("Testing TCP handle creation...")
    var loop = UVLoop()
    var tcp = UVTcp(loop)
    print("✓ TCP handle created successfully")

def run_ffi_tests() raises Error:
    print("=== libuv FFI Tests ===\n")
    
    test_libuv_load()
    print()
    
    test_event_loop_creation()
    print()
    
    test_tcp_creation()
    print()
    
    print("=== All tests passed! ===")


def main() raises:
    # Mojo 1.2: main() may only raise the builtin Error, so the sweet
    # Error raised by the framework is converted to its message here.
    try:
        run_ffi_tests()
    except e:
        raise String(e)
