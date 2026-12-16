"""Mojo 1.2.0 candidate primitive probe. S1 @stable marker audit remains in verification/tooling/stability.py."""

from std.atomic import Atomic
from std.bit import count_leading_zeros, count_trailing_zeros
from std.collections import Array, Optional, Span
from std.memory import Pointer
from std.testing import assert_equal
from std.utils import Variant


@fieldwise_init
struct Token(Movable):
    var n: Int


@explicit_destroy("LinearToken must be explicitly consumed")
struct LinearToken(Movable, not Deinitable):
    var n: Int

    def __init__(out self, n: Int):
        self.n = n

    def __init__(out self, *, deinit move: Self):
        self.n = move.n

    def consume(deinit self) -> Int:
        return self.n


def main() raises:
    var v = Variant[Token, Int](Token(7))
    assert_equal(v.isa[Token](), True)
    assert_equal(v^.unwrap[Token]().n, 7)
    var lin = LinearToken(9)
    assert_equal(lin^.consume(), 9)
    var opt = Optional(Token(8))
    assert_equal(opt.take().n, 8)
    var a = Array[UInt8, 32](fill=1)
    var s = Span(a)
    var p = Pointer(to=s[0])
    var lanes: SIMD[DType.uint8, 32] = p.unsafe_load[width=32]()
    assert_equal(lanes[31], 1)
    assert_equal(len(s), 32)
    var x = Atomic[Int32](1)
    assert_equal(x.load(), 1)
    assert_equal(count_trailing_zeros(UInt32(8)), 3)
    assert_equal(count_leading_zeros(UInt32(8)), 28)
    var buf = String(unsafe_uninit_length=1)
    buf.unsafe_ptr_mut()[unsafe_offset=0] = 65
    assert_equal(buf, "A")
    print(
        "PASS Variant Linear Optional Array Span Pointer SIMD32 Atomic bit"
        " String Movable"
    )
