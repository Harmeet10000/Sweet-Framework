"""Constant-time primitives and zeroizing secret storage (AUTH-07, INV-AUTH-1/4).

Honest bounds for this pure-Mojo core:

- Mojo 1.2.0's stdlib exposes no inline-asm intrinsic (probed across
  ``std.runtime`` and ``std.sys``), so the spec's
  ``asm volatile("" : "+r"(w))`` register barrier is approximated by
  ``@inline(.never)`` opaque call boundaries (``value_barrier`` /
  ``_barrier_ptr``). The accumulator therefore crosses a real call/return
  edge each iteration and cannot be recognized as a ``memcmp``-shaped loop
  by the optimizer at this layer. Closing INV-AUTH-10 (dudect + LLVM
  machine-code verification of zero secret-dependent branches) remains the
  S1/N1 release gate; this module does not claim asm-level proof.
- ``SecretBytes`` is non-``Copyable`` and owns a byte buffer; moving
  it transfers the handle, never inline copies of the secret. Zeroization
  writes through the buffer pointer and crosses ``_barrier_ptr`` before
  deallocation so the stores are not provably dead at this layer.
  ``MADV_DONTDUMP`` slab pinning is a ``sweet.platform`` concern deferred
  to that module.
"""

from std.collections import Span


@inline(.never)
def value_barrier(w: UInt32) -> UInt32:
    return w


@inline(.never)
def _barrier_ptr(ptr: Pointer[UInt8, MutUntrackedOrigin]):
    _ = ptr.unsafe_load()


def volatile_zero_span(mut data: Span[UInt8, MutAnyOrigin]):
    """Zero every byte through the span's backing store, then barrier.

    Writes go through the allocation pointer and the pointer is handed to
    an opaque non-inlined callee, so the stores cannot be eliminated as
    provably-dead at this layer (see module bounds).
    """
    var n = len(data)
    if n == 0:
        return
    var ptr = data.unsafe_ptr().unsafe_origin_cast[MutUntrackedOrigin]()
    for i in range(n):
        ptr.unsafe_offset(i).unsafe_store(UInt8(0))
    _barrier_ptr(ptr.unsafe_origin_cast[MutUntrackedOrigin]())


def ct_eq(a: Span[UInt8, ...], b: Span[UInt8, ...]) -> Bool:
    """Constant-time equality over secret bytes.

    Single accumulator loop over ``max(len(a), len(b))`` with zero padding
    past the shorter input; length difference is folded into the
    accumulator up front. The only branch on secret-derived data is the
    final ``acc == 0`` test, which reveals nothing about where (or whether)
    inputs differ.
    """
    var la = len(a)
    var lb = len(b)
    var n = la if la > lb else lb
    var acc: UInt32 = value_barrier(UInt32(la ^ lb))
    for i in range(n):
        var x: UInt32 = UInt32(a[i]) if i < la else UInt32(0)
        var y: UInt32 = UInt32(b[i]) if i < lb else UInt32(0)
        acc = value_barrier(acc | (x ^ y))
    return acc == 0


def ct_eq_str(a: String, b: String) -> Bool:
    return ct_eq(a.as_bytes(), b.as_bytes())


@inline(.never)
def ct_select(mask: UInt8, x: UInt8, y: UInt8) -> UInt8:
    """Branchless select: mask 0xFF picks x, mask 0x00 picks y."""
    var m = UInt32(value_barrier(UInt32(mask)))
    return UInt8((UInt32(y) ^ ((UInt32(x) ^ UInt32(y)) & m)))


struct SecretBytes(Movable, Writable, Sized):
    """Non-copyable secret bytes in an owned byte buffer.

    ``zeroize()`` wipes the backing buffer in place (length retained so
    callers/tests can observe the wipe); ``__deinit__`` zeroizes again
    before freeing. Formatting always yields ``"[REDACTED]"``.
    """

    var _buf: List[UInt8]
    var _n: Int

    def __init__(out self, text: String):
        self._n = text.byte_length()
        self._buf = List[UInt8](capacity=self._n if self._n > 0 else 1)
        var bytes = text.as_bytes()
        for i in range(self._n):
            self._buf.append(bytes[i])

    def __init__(out self, var data: List[UInt8]):
        self._n = len(data)
        self._buf = data^

    def __init__(out self, *, deinit move: Self):
        self._buf = move._buf^
        self._n = move._n

    def __deinit__(deinit self):
        if self._n > 0:
            var ptr = self._buf.unsafe_ptr()
            for i in range(self._n):
                ptr.unsafe_offset(i).unsafe_store(UInt8(0))
            _barrier_ptr(ptr.unsafe_origin_cast[MutUntrackedOrigin]())

    def __len__(self) -> Int:
        return self._n

    def byte_at(self, i: Int) -> UInt8:
        """Raw byte read. Debug/test aid; production secret compares use
        ``ct_eq`` over byte lists/strings without branching on the
        returned value's position."""
        return self._buf[i]

    def zeroize(mut self):
        """Wipe the backing buffer to 0x00 in place. Idempotent."""
        if self._n > 0:
            var ptr = self._buf.unsafe_ptr()
            for i in range(self._n):
                ptr.unsafe_offset(i).unsafe_store(UInt8(0))
            _barrier_ptr(ptr.unsafe_origin_cast[MutUntrackedOrigin]())

    def is_zeroized(self) -> Bool:
        """True iff every backing byte is 0x00 (vacuously true when empty).

        Test/diagnostic aid only; makes no constant-time claim.
        """
        for i in range(self._n):
            if self._buf[i] != UInt8(0):
                return False
        return True

    def redacted(self) -> String:
        return "[REDACTED]"

    def write_to(self, mut writer: Some[Writer]):
        writer.write("[REDACTED]")
