"""Pure-Mojo BLAKE2b (RFC 7693), arbitrary digest length 1..64 bytes.

Keyed mode follows RFC 7693 section 2: the parameter block word carries
``key_len << 8`` and the key padded to one 128-byte block is compressed
first with the byte counter set to 128. Invalid lengths (digest outside
1..64, key longer than 64 bytes) return an empty list rather than raising,
so callers on the verify path stay total; length checks are explicit in
the PASETO layer before slicing.
"""

from std.collections import Span


def _rotr64(x: UInt64, n: UInt64) -> UInt64:
    return (x >> n) | (x << (UInt64(64) - n))


def _load64_le(data: Span[UInt8, ...], off: Int) -> UInt64:
    var v = UInt64(0)
    for i in range(8):
        v |= UInt64(data[off + i]) << UInt64(8 * i)
    return v


def _store64_le(mut buf: List[UInt8], off: Int, v: UInt64):
    for i in range(8):
        buf[off + i] = UInt8((v >> UInt64(8 * i)) & UInt64(0xFF))


def _iv() -> List[UInt64]:
    return [
        0x6A09E667F3BCC908,
        0xBB67AE8584CAA73B,
        0x3C6EF372FE94F82B,
        0xA54FF53A5F1D36F1,
        0x510E527FADE682D1,
        0x9B05688C2B3E6C1F,
        0x1F83D9ABFB41BD6B,
        0x5BE0CD19137E2179,
    ]


def _sigma() -> List[Int]:
    return [
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
        14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3,
        11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4,
        7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8,
        9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13,
        2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9,
        12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11,
        13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10,
        6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5,
        10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0,
    ]


def _g(mut v: List[UInt64], a: Int, b: Int, c: Int, d: Int, x: UInt64, y: UInt64):
    v[a] = v[a] + v[b] + x
    v[d] = _rotr64(v[d] ^ v[a], UInt64(32))
    v[c] = v[c] + v[d]
    v[b] = _rotr64(v[b] ^ v[c], UInt64(24))
    v[a] = v[a] + v[b] + y
    v[d] = _rotr64(v[d] ^ v[a], UInt64(16))
    v[c] = v[c] + v[d]
    v[b] = _rotr64(v[b] ^ v[c], UInt64(63))


def _compress(
    mut h: List[UInt64],
    block: Span[UInt8, ...],
    t0: UInt64,
    t1: UInt64,
    last: Bool,
):
    var m = List[UInt64](capacity=16)
    for i in range(16):
        m.append(_load64_le(block, i * 8))
    var v = List[UInt64](capacity=16)
    for i in range(8):
        v.append(h[i])
    var iv = _iv()
    for i in range(8):
        v.append(iv[i])
    v[12] = v[12] ^ t0
    v[13] = v[13] ^ t1
    if last:
        v[14] = ~v[14]
    var sigma = _sigma()
    for r in range(12):
        var s = sigma[r * 16:(r * 16) + 16] if r < 10 else sigma[((r - 10) * 16):((r - 10) * 16) + 16]
        _g(v, 0, 4, 8, 12, m[s[0]], m[s[1]])
        _g(v, 1, 5, 9, 13, m[s[2]], m[s[3]])
        _g(v, 2, 6, 10, 14, m[s[4]], m[s[5]])
        _g(v, 3, 7, 11, 15, m[s[6]], m[s[7]])
        _g(v, 0, 5, 10, 15, m[s[8]], m[s[9]])
        _g(v, 1, 6, 11, 12, m[s[10]], m[s[11]])
        _g(v, 2, 7, 8, 13, m[s[12]], m[s[13]])
        _g(v, 3, 4, 9, 14, m[s[14]], m[s[15]])
    for i in range(8):
        h[i] = h[i] ^ v[i] ^ v[i + 8]


def _zero_block() -> List[UInt8]:
    var block = List[UInt8](capacity=128)
    for _ in range(128):
        block.append(UInt8(0))
    return block^


def blake2b_keyed(
    key: Span[UInt8, ...], data: Span[UInt8, ...], out_len: Int
) -> List[UInt8]:
    if out_len < 1 or out_len > 64 or len(key) > 64:
        return List[UInt8]()
    var h = _iv()
    h[0] = h[0] ^ (UInt64(0x01010000) ^ (UInt64(len(key)) << UInt64(8)) ^ UInt64(out_len))
    var base: Int = 0
    var finished = False
    if len(key) > 0:
        var kblock = _zero_block()
        for i in range(len(key)):
            kblock[i] = key[i]
        finished = len(data) == 0
        var t = 128 + (len(data) if finished else 0)
        _compress(h, kblock, UInt64(t), UInt64(0), finished)
        base = 128
    if not finished:
        if len(data) == 0:
            var block = _zero_block()
            _compress(h, block, UInt64(0), UInt64(0), True)
        else:
            var pos = 0
            while True:
                var rem = len(data) - pos
                var take = 128 if rem > 128 else rem
                var block = _zero_block()
                for i in range(take):
                    block[i] = data[pos + i]
                var is_last = pos + take == len(data)
                var t = base + pos + take
                _compress(h, block, UInt64(t), UInt64(0), is_last)
                if is_last:
                    break
                pos += take
    var full = List[UInt8](capacity=64)
    for _ in range(64):
        full.append(UInt8(0))
    for i in range(8):
        _store64_le(full, i * 8, h[i])
    var out = List[UInt8](capacity=out_len)
    for i in range(out_len):
        out.append(full[i])
    return out^


def blake2b(data: Span[UInt8, ...], out_len: Int) -> List[UInt8]:
    var empty_key: List[UInt8] = []
    return blake2b_keyed(empty_key, data, out_len)


def blake2b_512(data: Span[UInt8, ...]) -> List[UInt8]:
    return blake2b(data, 64)
