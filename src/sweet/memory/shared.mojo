"""Storage for one explicitly reference-counted, worker-local owner."""
from std.memory import Pointer, alloc, Layout


def new_cell[
    T: Movable & Deinitable
](var value: T) -> Pointer[T, MutUntrackedOrigin]:
    var allocation = alloc(Layout[T](count=1))
    var ptr = allocation^.unsafe_leak()
    ptr.unsafe_write(value^)
    return ptr


def drop_cell[T: Movable & Deinitable](ptr: Pointer[T, MutUntrackedOrigin]):
    ptr.unsafe_deinit_pointee()
    ptr.unsafe_free()
