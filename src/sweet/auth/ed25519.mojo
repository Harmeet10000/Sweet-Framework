"""Pure-Mojo Ed25519 (RFC 8032 section 5.1) with strict verification.

Field elements use radix-51 limbs modulo p = 2^255 - 19; points use
extended twisted-Edwards coordinates for -x^2 + y^2 = 1 + d x^2 y^2.
Verification is the strict cofactored equation from RFC 8032 section
5.1.7 with the hardening in AUTH-03:

- canonical point encodings only (y < p, and x = 0 with sign bit 1 is
  rejected),
- S must satisfy S < L (non-malleable),
- small-order A or R points are rejected ([8]P == identity),
- [8][S]B == [8]R + [8][k]A is checked projectively.

Failures return False / empty lists; no exceptions cross the verify path.
"""

from std.collections import Span

from .crypto import ct_eq
from .sha256 import sha512


def _hex_bytes(text: String) -> List[UInt8]:
    var raw = text.as_bytes()
    var out = List[UInt8](capacity=len(raw) // 2)
    var i = 0
    while i + 1 < len(raw):
        var hi = Int(raw[i])
        var lo = Int(raw[i + 1])
        var hv = hi - 48 if hi <= 57 else (hi - 87 if hi >= 97 else hi - 55)
        var lv = lo - 48 if lo <= 57 else (lo - 87 if lo >= 97 else lo - 55)
        out.append(UInt8((hv << 4) | lv))
        i += 2
    return out^


def _slice(data: Span[UInt8, ...], lo: Int, hi: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=hi - lo)
    for i in range(lo, hi):
        out.append(data[i])
    return out^


def _cat2(a: Span[UInt8, ...], b: Span[UInt8, ...]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(a) + len(b))
    for i in range(len(a)):
        out.append(a[i])
    for i in range(len(b)):
        out.append(b[i])
    return out^


def _cat3(
    a: Span[UInt8, ...], b: Span[UInt8, ...], c: Span[UInt8, ...]
) -> List[UInt8]:
    var out = List[UInt8](capacity=len(a) + len(b) + len(c))
    for i in range(len(a)):
        out.append(a[i])
    for i in range(len(b)):
        out.append(b[i])
    for i in range(len(c)):
        out.append(c[i])
    return out^


struct Fe(Movable):
    var v: List[UInt64]

    def __init__(out self, a0: UInt64, a1: UInt64, a2: UInt64, a3: UInt64, a4: UInt64):
        self.v = [a0, a1, a2, a3, a4]

    def __init__(out self, var limbs: List[UInt64]):
        self.v = limbs^


def _fe_finish(mut s: List[UInt128]) -> Fe:
    var mask = UInt128(0x7FFFFFFFFFFFF)
    for _ in range(3):
        for i in range(4):
            var carry = s[i] >> UInt128(51)
            s[i] = s[i] & mask
            s[i + 1] = s[i + 1] + carry
        var top = s[4] >> UInt128(51)
        s[4] = s[4] & mask
        s[0] = s[0] + top * UInt128(19)
    var limbs = List[UInt64](capacity=5)
    for i in range(5):
        limbs.append(UInt64(s[i]))
    var out = Fe(limbs^)
    return out^


def _fe_norm(f: Fe) -> Fe:
    var s = List[UInt128](capacity=5)
    for i in range(5):
        s.append(UInt128(f.v[i]))
    return _fe_finish(s)


def _fe_zero() -> Fe:
    var out = Fe(UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0))
    return out^


def _fe_one() -> Fe:
    var out = Fe(UInt64(1), UInt64(0), UInt64(0), UInt64(0), UInt64(0))
    return out^


def _fe_from_bytes(data: Span[UInt8, ...]) -> Fe:
    var w0 = UInt64(0)
    var w1 = UInt64(0)
    var w2 = UInt64(0)
    var w3 = UInt64(0)
    for i in range(8):
        w0 |= UInt64(data[i]) << UInt64(8 * i)
        w1 |= UInt64(data[8 + i]) << UInt64(8 * i)
        w2 |= UInt64(data[16 + i]) << UInt64(8 * i)
        w3 |= UInt64(data[24 + i]) << UInt64(8 * i)
    var mask = UInt64(0x7FFFFFFFFFFFF)
    var l0 = w0 & mask
    var l1 = ((w0 >> UInt64(51)) | (w1 << UInt64(13))) & mask
    var l2 = ((w1 >> UInt64(38)) | (w2 << UInt64(26))) & mask
    var l3 = ((w2 >> UInt64(25)) | (w3 << UInt64(39))) & mask
    var l4 = (w3 >> UInt64(12)) & mask
    var out = Fe(l0, l1, l2, l3, l4)
    return out^


def _fe_d() -> Fe:
    var b = _hex_bytes("a3785913ca4deb75abd841414d0a700098e879777940c78c73fe6f2bee6c0352")
    return _fe_from_bytes(b)


# Extended addition uses C = T1 * d * T2 (validated against the
# plain (x, y) addition law); doubling uses its own formula set.


def _fe_i() -> Fe:
    var b = _hex_bytes("b0a00e4a271beec478e42fad0618432fa7d7fb3d99004d2b0bdfc14f8024832b")
    return _fe_from_bytes(b)


def _fe_add(a: Fe, b: Fe) -> Fe:
    var s = List[UInt128](capacity=5)
    for i in range(5):
        s.append(UInt128(a.v[i]) + UInt128(b.v[i]))
    return _fe_finish(s)


def _fe_neg(a: Fe) -> Fe:
    # 2p in radix-51 limbs: p limbs are mask-18, mask, mask, mask, mask.
    var mask = UInt64(0x7FFFFFFFFFFFF)
    var p0 = mask - UInt64(18)
    var s = List[UInt128](capacity=5)
    s.append(UInt128(UInt64(2) * p0 - a.v[0]))
    for i in range(1, 5):
        s.append(UInt128(UInt64(2) * mask - a.v[i]))
    return _fe_finish(s)


def _fe_sub(a: Fe, b: Fe) -> Fe:
    var nb = _fe_neg(b)
    return _fe_add(a, nb)


def _fe_mul(a: Fe, b: Fe) -> Fe:
    var a0 = UInt128(a.v[0])
    var a1 = UInt128(a.v[1])
    var a2 = UInt128(a.v[2])
    var a3 = UInt128(a.v[3])
    var a4 = UInt128(a.v[4])
    var b0 = UInt128(b.v[0])
    var b1 = UInt128(b.v[1])
    var b2 = UInt128(b.v[2])
    var b3 = UInt128(b.v[3])
    var b4 = UInt128(b.v[4])
    var n19 = UInt128(19)
    var s = List[UInt128](capacity=5)
    s.append(a0 * b0 + n19 * (a1 * b4 + a2 * b3 + a3 * b2 + a4 * b1))
    s.append(a0 * b1 + a1 * b0 + n19 * (a2 * b4 + a3 * b3 + a4 * b2))
    s.append(a0 * b2 + a1 * b1 + a2 * b0 + n19 * (a3 * b4 + a4 * b3))
    s.append(a0 * b3 + a1 * b2 + a2 * b1 + a3 * b0 + n19 * (a4 * b4))
    s.append(a0 * b4 + a1 * b3 + a2 * b2 + a3 * b1 + a4 * b0)
    return _fe_finish(s)


def _fe_sq(a: Fe) -> Fe:
    return _fe_mul(a, a)


def _exp_bit(exp: Span[UInt8, ...], i: Int) -> Int:
    return Int((exp[i // 8] >> UInt8(i % 8)) & UInt8(1))


def _fe_pow(base: Fe, exp: Span[UInt8, ...]) -> Fe:
    var result = _fe_one()
    var bit = 254
    while bit >= 0:
        result = _fe_sq(result)
        if _exp_bit(exp, bit) == 1:
            result = _fe_mul(result, base)
        bit -= 1
    return result^


def _fe_inv(a: Fe) -> Fe:
    # Exponent p - 2 = 2^255 - 21, little-endian bytes.
    var exp = List[UInt8](capacity=32)
    exp.append(UInt8(0xEB))
    for _ in range(30):
        exp.append(UInt8(0xFF))
    exp.append(UInt8(0x7F))
    return _fe_pow(a, exp)


def _fe_to_words(f: Fe) -> List[UInt64]:
    var n = _fe_norm(f)
    var l0 = n.v[0]
    var l1 = n.v[1]
    var l2 = n.v[2]
    var l3 = n.v[3]
    var l4 = n.v[4]
    # Carry any residual limb excess into the next limb before packing.
    var carry = l0 >> UInt64(51)
    l0 = l0 & UInt64(0x7FFFFFFFFFFFF)
    l1 = l1 + carry
    carry = l1 >> UInt64(51)
    l1 = l1 & UInt64(0x7FFFFFFFFFFFF)
    l2 = l2 + carry
    carry = l2 >> UInt64(51)
    l2 = l2 & UInt64(0x7FFFFFFFFFFFF)
    l3 = l3 + carry
    carry = l3 >> UInt64(51)
    l3 = l3 & UInt64(0x7FFFFFFFFFFFF)
    l4 = l4 + carry
    var w = List[UInt64](capacity=4)
    w.append(l0 | (l1 << UInt64(51)))
    w.append((l1 >> UInt64(13)) | (l2 << UInt64(38)))
    w.append((l2 >> UInt64(26)) | (l3 << UInt64(25)))
    w.append((l3 >> UInt64(39)) | (l4 << UInt64(12)))
    return w^


def _words_ge_p(w: List[UInt64]) -> Bool:
    # p words little-endian: 2^64-19, 2^64-1, 2^64-1, 2^63-1.
    if w[3] != UInt64(0x7FFFFFFFFFFFFFFF):
        return w[3] > UInt64(0x7FFFFFFFFFFFFFFF)
    if w[2] != UInt64(0xFFFFFFFFFFFFFFFF):
        return w[2] > UInt64(0xFFFFFFFFFFFFFFFF)
    if w[1] != UInt64(0xFFFFFFFFFFFFFFFF):
        return w[1] > UInt64(0xFFFFFFFFFFFFFFFF)
    return w[0] >= UInt64(0xFFFFFFFFFFFFFFED)


def _words_sub_p(mut w: List[UInt64]):
    var p = List[UInt64](capacity=4)
    p.append(UInt64(0xFFFFFFFFFFFFFFED))
    p.append(UInt64(0xFFFFFFFFFFFFFFFF))
    p.append(UInt64(0xFFFFFFFFFFFFFFFF))
    p.append(UInt64(0x7FFFFFFFFFFFFFFF))
    var borrow = UInt64(0)
    for i in range(4):
        var sub = UInt128(p[i]) + UInt128(borrow)
        var cur = UInt128(w[i])
        if cur >= sub:
            w[i] = UInt64(cur - sub)
            borrow = UInt64(0)
        else:
            w[i] = UInt64(cur + (UInt128(1) << UInt128(64)) - sub)
            borrow = UInt64(1)


def _fe_to_bytes(f: Fe) -> List[UInt8]:
    var w = _fe_to_words(f)
    # Normalized values sit below 2^255 + small excess, so at most a
    # couple of subtractions are needed; the bound keeps this total.
    for _ in range(4):
        if not _words_ge_p(w):
            break
        _words_sub_p(w)
    var out = List[UInt8](capacity=32)
    for i in range(4):
        for j in range(8):
            out.append(UInt8((w[i] >> UInt64(8 * j)) & UInt64(0xFF)))
    return out^


def _fe_eq(a: Fe, b: Fe) -> Bool:
    return ct_eq(_fe_to_bytes(a), _fe_to_bytes(b))


def _fe_is_zero(a: Fe) -> Bool:
    var zeros = List[UInt8](capacity=32)
    for _ in range(32):
        zeros.append(UInt8(0))
    return ct_eq(_fe_to_bytes(a), zeros)


def _fe_lsb(a: Fe) -> Int:
    var b = _fe_to_bytes(a)
    return Int(b[0] & UInt8(1))


struct Pt(Movable):
    var x: Fe
    var y: Fe
    var z: Fe
    var t: Fe

    def __init__(out self, var x: Fe, var y: Fe, var z: Fe, var t: Fe):
        self.x = x^
        self.y = y^
        self.z = z^
        self.t = t^


# Point decode writes into a caller-owned point and returns a Bool:
# whole-value assignment through a mut parameter avoids partial-move
# restrictions on nested field storage in Mojo 1.2.


def _pt_identity() -> Pt:
    var out = Pt(_fe_zero(), _fe_one(), _fe_one(), _fe_zero())
    return out^


def _pt_double(p: Pt) -> Pt:
    var a = _fe_sq(p.x)
    var b = _fe_sq(p.y)
    var c = _fe_add(_fe_sq(p.z), _fe_sq(p.z))
    var dneg = _fe_neg(a)
    var xy = _fe_add(p.x, p.y)
    var e = _fe_sub(_fe_sub(_fe_sq(xy), a), b)
    var g = _fe_add(dneg, b)
    var f = _fe_sub(g, c)
    var h = _fe_sub(dneg, b)
    var out = Pt(
        _fe_mul(e, f),
        _fe_mul(g, h),
        _fe_mul(f, g),
        _fe_mul(e, h),
    )
    return out^


def _pt_add(p: Pt, q: Pt) -> Pt:
    var a = _fe_mul(p.x, q.x)
    var b = _fe_mul(p.y, q.y)
    var c = _fe_mul(p.t, _fe_mul(_fe_d(), q.t))
    var d = _fe_mul(p.z, q.z)
    var xy = _fe_mul(_fe_add(p.x, p.y), _fe_add(q.x, q.y))
    var e = _fe_sub(_fe_sub(xy, a), b)
    var f = _fe_sub(d, c)
    var g = _fe_add(d, c)
    var h = _fe_add(b, a)
    var out = Pt(
        _fe_mul(e, f),
        _fe_mul(g, h),
        _fe_mul(f, g),
        _fe_mul(e, h),
    )
    return out^


def _pt_mul(p: Pt, scalar: Span[UInt8, ...]) -> Pt:
    var result = _pt_identity()
    var bit = 254
    while bit >= 0:
        result = _pt_double(result)
        if _exp_bit(scalar, bit) == 1:
            result = _pt_add(result, p)
        bit -= 1
    return result^


def _pt_times8(p: Pt) -> Pt:
    var out = _pt_double(p)
    out = _pt_double(out)
    out = _pt_double(out)
    return out^


def _pt_eq_projective(p: Pt, q: Pt) -> Bool:
    var left_x = _fe_mul(p.x, q.z)
    var right_x = _fe_mul(q.x, p.z)
    var left_y = _fe_mul(p.y, q.z)
    var right_y = _fe_mul(q.y, p.z)
    var x_ok = _fe_eq(left_x, right_x)
    var y_ok = _fe_eq(left_y, right_y)
    return x_ok and y_ok


def _pt_is_identity(p: Pt) -> Bool:
    var ident = _pt_identity()
    return _pt_eq_projective(p, ident)


def _pt_encode(p: Pt) -> List[UInt8]:
    var zinv = _fe_inv(p.z)
    var x = _fe_mul(p.x, zinv)
    var y = _fe_mul(p.y, zinv)
    var out = _fe_to_bytes(y)
    if _fe_lsb(x) == 1:
        out[31] = out[31] | UInt8(0x80)
    return out^


def _y_below_p(yb: Span[UInt8, ...]) -> Bool:
    # p little-endian bytes: ED FF..FF 7F. Compare most-significant first.
    var i = 31
    while i >= 0:
        var pb: UInt8 = UInt8(0xFF)
        if i == 0:
            pb = UInt8(0xED)
        elif i == 31:
            pb = UInt8(0x7F)
        if yb[i] != pb:
            return yb[i] < pb
        i -= 1
    return False


def _pt_decode_into(enc: Span[UInt8, ...], mut pt: Pt) -> Bool:
    if len(enc) != 32:
        pt = _pt_identity()
        return False
    var sign = Int(enc[31] >> UInt8(7))
    var yb = List[UInt8](capacity=32)
    for i in range(32):
        yb.append(enc[i])
    yb[31] = yb[31] & UInt8(0x7F)
    if not _y_below_p(yb):
        pt = _pt_identity()
        return False
    var y = _fe_from_bytes(yb)
    var yy = _fe_sq(y)
    var u = _fe_sub(yy, _fe_one())
    var v = _fe_add(_fe_mul(_fe_d(), yy), _fe_one())
    var v3 = _fe_mul(_fe_sq(v), v)
    var v7 = _fe_mul(_fe_sq(v3), v)
    # Exponent (p - 5) / 8 = 2^252 - 3, little-endian bytes.
    var exp = List[UInt8](capacity=32)
    exp.append(UInt8(0xFD))
    for _ in range(30):
        exp.append(UInt8(0xFF))
    exp.append(UInt8(0x0F))
    var uv7_pow = _fe_pow(_fe_mul(u, v7), exp)
    var x = _fe_mul(_fe_mul(u, v3), uv7_pow)
    var vx2 = _fe_mul(v, _fe_sq(x))
    if _fe_eq(vx2, _fe_neg(u)):
        x = _fe_mul(x, _fe_i())
    elif not _fe_eq(vx2, u):
        pt = _pt_identity()
        return False
    if _fe_is_zero(x) and sign == 1:
        pt = _pt_identity()
        return False
    if _fe_lsb(x) != sign:
        x = _fe_neg(x)
    var xy = _fe_mul(x, y)
    pt = Pt(x^, y^, _fe_one(), xy^)
    return True


def _base_pt() -> Pt:
    var enc = List[UInt8](capacity=32)
    enc.append(UInt8(0x58))
    for _ in range(31):
        enc.append(UInt8(0x66))
    var pt = _pt_identity()
    _ = _pt_decode_into(enc, pt)
    return pt^


def _l_bytes() -> List[UInt8]:
    return _hex_bytes("edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010")


def _le_cmp(a: Span[UInt8, ...], b: Span[UInt8, ...]) -> Int:
    var i = 31
    while i >= 0:
        if a[i] != b[i]:
            return 1 if a[i] > b[i] else -1
        i -= 1
    return 0


def _scalar_ge_l(s: Span[UInt8, ...]) -> Bool:
    if len(s) != 32:
        return True
    var l = _l_bytes()
    return _le_cmp(s, l) >= 0


def _scalar_mod_l(data: Span[UInt8, ...]) -> List[UInt8]:
    var l = _l_bytes()
    var rem = List[UInt8](capacity=32)
    for _ in range(32):
        rem.append(UInt8(0))
    var bit = len(data) * 8 - 1
    while bit >= 0:
        var carry = UInt8(0)
        for i in range(32):
            var next_carry = rem[i] >> UInt8(7)
            rem[i] = (rem[i] << UInt8(1)) | carry
            carry = next_carry
        if _exp_bit(data, bit) == 1:
            rem[0] = rem[0] | UInt8(1)
        if _le_cmp(rem, l) >= 0:
            var borrow = 0
            for i in range(32):
                var cur = Int(rem[i]) - borrow
                var sub = Int(l[i])
                if cur >= sub:
                    rem[i] = UInt8(cur - sub)
                    borrow = 0
                else:
                    rem[i] = UInt8(cur + 256 - sub)
                    borrow = 1
        bit -= 1
    return rem^


def _load32_le(data: Span[UInt8, ...], off: Int) -> UInt32:
    var v = UInt32(0)
    for i in range(4):
        v |= UInt32(data[off + i]) << UInt32(8 * i)
    return v


def _scalar_mul_mod_l(a: Span[UInt8, ...], b: Span[UInt8, ...]) -> List[UInt8]:
    # 32-bit limbs: each product is below 2^64 and each accumulator sums
    # at most 8 of them, so UInt128 accumulation cannot overflow (the
    # 64-bit-limb version could wrap when several limb products neared
    # 2^128 at once).
    var acc = List[UInt128](capacity=17)
    for _ in range(17):
        acc.append(UInt128(0))
    for i in range(8):
        var ai = UInt128(_load32_le(a, i * 4))
        for j in range(8):
            acc[i + j] = acc[i + j] + ai * UInt128(_load32_le(b, j * 4))
    for i in range(16):
        var carry = acc[i] >> UInt128(32)
        acc[i] = acc[i] & UInt128(0xFFFFFFFF)
        acc[i + 1] = acc[i + 1] + carry
    var prod = List[UInt8](capacity=64)
    for i in range(16):
        var limb = UInt32(acc[i])
        for j in range(4):
            prod.append(UInt8((limb >> UInt32(8 * j)) & UInt32(0xFF)))
    return _scalar_mod_l(prod)


def _scalar_add_mod_l(a: Span[UInt8, ...], b: Span[UInt8, ...]) -> List[UInt8]:
    var out = List[UInt8](capacity=32)
    var carry = 0
    for i in range(32):
        var t = Int(a[i]) + Int(b[i]) + carry
        out.append(UInt8(t & 0xFF))
        carry = t >> 8
    return _scalar_mod_l(out)


def _clamped_seed_hash(seed: Span[UInt8, ...]) -> List[UInt8]:
    var h = sha512(seed)
    h[0] = h[0] & UInt8(248)
    h[31] = h[31] & UInt8(63)
    h[31] = h[31] | UInt8(64)
    return h^


def ed25519_public_key(seed32: Span[UInt8, ...]) -> List[UInt8]:
    if len(seed32) != 32:
        return List[UInt8]()
    var h = _clamped_seed_hash(seed32)
    var a = _slice(h, 0, 32)
    var pt = _pt_mul(_base_pt(), a)
    return _pt_encode(pt)


def ed25519_keygen(seed32: Span[UInt8, ...]) -> List[UInt8]:
    return ed25519_public_key(seed32)


def ed25519_sign(seed32: Span[UInt8, ...], msg: Span[UInt8, ...]) -> List[UInt8]:
    if len(seed32) != 32:
        return List[UInt8]()
    var h = _clamped_seed_hash(seed32)
    var a = _slice(h, 0, 32)
    var prefix = _slice(h, 32, 64)
    var pub = _pt_encode(_pt_mul(_base_pt(), a))
    var r = _scalar_mod_l(sha512(_cat2(prefix, msg)))
    var r_enc = _pt_encode(_pt_mul(_base_pt(), r))
    var k = _scalar_mod_l(sha512(_cat3(r_enc, pub, msg)))
    var a_mod = _scalar_mod_l(a)
    var s = _scalar_add_mod_l(r, _scalar_mul_mod_l(k, a_mod))
    return _cat2(r_enc, s)


def ed25519_verify(
    pub: Span[UInt8, ...], msg: Span[UInt8, ...], sig: Span[UInt8, ...]
) -> Bool:
    if len(pub) != 32 or len(sig) != 64:
        return False
    var s_bytes = _slice(sig, 32, 64)
    if _scalar_ge_l(s_bytes):
        return False
    var dec_a = _pt_identity()
    if not _pt_decode_into(pub, dec_a):
        return False
    var r_enc = _slice(sig, 0, 32)
    var dec_r = _pt_identity()
    if not _pt_decode_into(r_enc, dec_r):
        return False
    if _pt_is_identity(_pt_times8(dec_a)):
        return False
    if _pt_is_identity(_pt_times8(dec_r)):
        return False
    var k = _scalar_mod_l(sha512(_cat3(r_enc, pub, msg)))
    var left = _pt_times8(_pt_mul(_base_pt(), s_bytes))
    var right = _pt_add(
        _pt_times8(dec_r), _pt_times8(_pt_mul(dec_a, k))
    )
    return _pt_eq_projective(left, right)
