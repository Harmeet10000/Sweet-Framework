"""Pure-Mojo SHA-256 and SHA-512 (FIPS 180-4) plus RFC 2104 HMAC.

SHA-512 lives here because Ed25519 (RFC 8032) hashes with SHA-512 and
both functions share the same padding/schedule shape; keeping one home
module avoids a duplicate implementation under the auth package.
"""

from std.collections import Span


def _rotr32(x: UInt32, n: UInt32) -> UInt32:
    return (x >> n) | (x << (UInt32(32) - n))


def _rotr64(x: UInt64, n: UInt64) -> UInt64:
    return (x >> n) | (x << (UInt64(64) - n))


def _cat(a: Span[UInt8, ...], b: Span[UInt8, ...]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(a) + len(b))
    for i in range(len(a)):
        out.append(a[i])
    for i in range(len(b)):
        out.append(b[i])
    return out^


def _k256() -> List[UInt32]:
    return [
        0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
        0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
        0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
        0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
        0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
        0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
        0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
        0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
    ]


def sha256(data: Span[UInt8, ...]) -> List[UInt8]:
    var h: List[UInt32] = [
        0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
        0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
    ]
    var msg = List[UInt8](capacity=len(data) + 72)
    for i in range(len(data)):
        msg.append(data[i])
    var bit_len = UInt64(len(data)) * UInt64(8)
    msg.append(UInt8(0x80))
    while len(msg) % 64 != 56:
        msg.append(UInt8(0))
    for i in range(7, -1, -1):
        msg.append(UInt8((bit_len >> UInt64(8 * i)) & UInt64(0xFF)))
    var k = _k256()
    var blocks = len(msg) // 64
    for blk in range(blocks):
        var w = List[UInt32](capacity=64)
        for i in range(16):
            var off = blk * 64 + i * 4
            var v = UInt32(0)
            for j in range(4):
                v = (v << UInt32(8)) | UInt32(msg[off + j])
            w.append(v)
        for i in range(16, 64):
            var s0 = _rotr32(w[i - 15], UInt32(7)) ^ _rotr32(w[i - 15], UInt32(18)) ^ (w[i - 15] >> UInt32(3))
            var s1 = _rotr32(w[i - 2], UInt32(17)) ^ _rotr32(w[i - 2], UInt32(19)) ^ (w[i - 2] >> UInt32(10))
            w.append(w[i - 16] + s0 + w[i - 7] + s1)
        var a = h[0]
        var b = h[1]
        var c = h[2]
        var d = h[3]
        var e = h[4]
        var f = h[5]
        var g = h[6]
        var hh = h[7]
        for i in range(64):
            var big_s1 = _rotr32(e, UInt32(6)) ^ _rotr32(e, UInt32(11)) ^ _rotr32(e, UInt32(25))
            var ch = (e & f) ^ (~e & g)
            var t1 = hh + big_s1 + ch + k[i] + w[i]
            var big_s0 = _rotr32(a, UInt32(2)) ^ _rotr32(a, UInt32(13)) ^ _rotr32(a, UInt32(22))
            var maj = (a & b) ^ (a & c) ^ (b & c)
            var t2 = big_s0 + maj
            hh = g
            g = f
            f = e
            e = d + t1
            d = c
            c = b
            b = a
            a = t1 + t2
        h[0] = h[0] + a
        h[1] = h[1] + b
        h[2] = h[2] + c
        h[3] = h[3] + d
        h[4] = h[4] + e
        h[5] = h[5] + f
        h[6] = h[6] + g
        h[7] = h[7] + hh
    var out = List[UInt8](capacity=32)
    for i in range(8):
        for j in range(3, -1, -1):
            out.append(UInt8((h[i] >> UInt32(8 * j)) & UInt32(0xFF)))
    return out^


def _k512() -> List[UInt64]:
    return [
        0x428A2F98D728AE22, 0x7137449123EF65CD, 0xB5C0FBCFEC4D3B2F, 0xE9B5DBA58189DBBC,
        0x3956C25BF348B538, 0x59F111F1B605D019, 0x923F82A4AF194F9B, 0xAB1C5ED5DA6D8118,
        0xD807AA98A3030242, 0x12835B0145706FBE, 0x243185BE4EE4B28C, 0x550C7DC3D5FFB4E2,
        0x72BE5D74F27B896F, 0x80DEB1FE3B1696B1, 0x9BDC06A725C71235, 0xC19BF174CF692694,
        0xE49B69C19EF14AD2, 0xEFBE4786384F25E3, 0x0FC19DC68B8CD5B5, 0x240CA1CC77AC9C65,
        0x2DE92C6F592B0275, 0x4A7484AA6EA6E483, 0x5CB0A9DCBD41FBD4, 0x76F988DA831153B5,
        0x983E5152EE66DFAB, 0xA831C66D2DB43210, 0xB00327C898FB213F, 0xBF597FC7BEEF0EE4,
        0xC6E00BF33DA88FC2, 0xD5A79147930AA725, 0x06CA6351E003826F, 0x142929670A0E6E70,
        0x27B70A8546D22FFC, 0x2E1B21385C26C926, 0x4D2C6DFC5AC42AED, 0x53380D139D95B3DF,
        0x650A73548BAF63DE, 0x766A0ABB3C77B2A8, 0x81C2C92E47EDAEE6, 0x92722C851482353B,
        0xA2BFE8A14CF10364, 0xA81A664BBC423001, 0xC24B8B70D0F89791, 0xC76C51A30654BE30,
        0xD192E819D6EF5218, 0xD69906245565A910, 0xF40E35855771202A, 0x106AA07032BBD1B8,
        0x19A4C116B8D2D0C8, 0x1E376C085141AB53, 0x2748774CDF8EEB99, 0x34B0BCB5E19B48A8,
        0x391C0CB3C5C95A63, 0x4ED8AA4AE3418ACB, 0x5B9CCA4F7763E373, 0x682E6FF3D6B2B8A3,
        0x748F82EE5DEFB2FC, 0x78A5636F43172F60, 0x84C87814A1F0AB72, 0x8CC702081A6439EC,
        0x90BEFFFA23631E28, 0xA4506CEBDE82BDE9, 0xBEF9A3F7B2C67915, 0xC67178F2E372532B,
        0xCA273ECEEA26619C, 0xD186B8C721C0C207, 0xEADA7DD6CDE0EB1E, 0xF57D4F7FEE6ED178,
        0x06F067AA72176FBA, 0x0A637DC5A2C898A6, 0x113F9804BEF90DAE, 0x1B710B35131C471B,
        0x28DB77F523047D84, 0x32CAAB7B40C72493, 0x3C9EBE0A15C9BEBC, 0x431D67C49C100D4C,
        0x4CC5D4BECB3E42B6, 0x597F299CFC657E2A, 0x5FCB6FAB3AD6FAEC, 0x6C44198C4A475817,
    ]


def sha512(data: Span[UInt8, ...]) -> List[UInt8]:
    var h: List[UInt64] = [
        0x6A09E667F3BCC908, 0xBB67AE8584CAA73B, 0x3C6EF372FE94F82B, 0xA54FF53A5F1D36F1,
        0x510E527FADE682D1, 0x9B05688C2B3E6C1F, 0x1F83D9ABFB41BD6B, 0x5BE0CD19137E2179,
    ]
    var msg = List[UInt8](capacity=len(data) + 144)
    for i in range(len(data)):
        msg.append(data[i])
    var bit_len = UInt64(len(data)) * UInt64(8)
    msg.append(UInt8(0x80))
    while len(msg) % 128 != 112:
        msg.append(UInt8(0))
    for _ in range(8):
        msg.append(UInt8(0))
    for i in range(7, -1, -1):
        msg.append(UInt8((bit_len >> UInt64(8 * i)) & UInt64(0xFF)))
    var k = _k512()
    var blocks = len(msg) // 128
    for blk in range(blocks):
        var w = List[UInt64](capacity=80)
        for i in range(16):
            var off = blk * 128 + i * 8
            var v = UInt64(0)
            for j in range(8):
                v = (v << UInt64(8)) | UInt64(msg[off + j])
            w.append(v)
        for i in range(16, 80):
            var s0 = _rotr64(w[i - 15], UInt64(1)) ^ _rotr64(w[i - 15], UInt64(8)) ^ (w[i - 15] >> UInt64(7))
            var s1 = _rotr64(w[i - 2], UInt64(19)) ^ _rotr64(w[i - 2], UInt64(61)) ^ (w[i - 2] >> UInt64(6))
            w.append(w[i - 16] + s0 + w[i - 7] + s1)
        var a = h[0]
        var b = h[1]
        var c = h[2]
        var d = h[3]
        var e = h[4]
        var f = h[5]
        var g = h[6]
        var hh = h[7]
        for i in range(80):
            var big_s1 = _rotr64(e, UInt64(14)) ^ _rotr64(e, UInt64(18)) ^ _rotr64(e, UInt64(41))
            var ch = (e & f) ^ (~e & g)
            var t1 = hh + big_s1 + ch + k[i] + w[i]
            var big_s0 = _rotr64(a, UInt64(28)) ^ _rotr64(a, UInt64(34)) ^ _rotr64(a, UInt64(39))
            var maj = (a & b) ^ (a & c) ^ (b & c)
            var t2 = big_s0 + maj
            hh = g
            g = f
            f = e
            e = d + t1
            d = c
            c = b
            b = a
            a = t1 + t2
        h[0] = h[0] + a
        h[1] = h[1] + b
        h[2] = h[2] + c
        h[3] = h[3] + d
        h[4] = h[4] + e
        h[5] = h[5] + f
        h[6] = h[6] + g
        h[7] = h[7] + hh
    var out = List[UInt8](capacity=64)
    for i in range(8):
        for j in range(7, -1, -1):
            out.append(UInt8((h[i] >> UInt64(8 * j)) & UInt64(0xFF)))
    return out^


def _hmac_key_block(key: Span[UInt8, ...], block_size: Int, use512: Bool) -> List[UInt8]:
    var kb = List[UInt8](capacity=block_size)
    if len(key) > block_size:
        var hashed = sha512(key) if use512 else sha256(key)
        for i in range(len(hashed)):
            kb.append(hashed[i])
        for _ in range(block_size - len(hashed)):
            kb.append(UInt8(0))
    else:
        for i in range(len(key)):
            kb.append(key[i])
        for _ in range(block_size - len(key)):
            kb.append(UInt8(0))
    return kb^


def hmac_sha256(key: Span[UInt8, ...], data: Span[UInt8, ...]) -> List[UInt8]:
    var kb = _hmac_key_block(key, 64, False)
    var inner_pad = List[UInt8](capacity=64)
    var outer_pad = List[UInt8](capacity=64)
    for i in range(64):
        inner_pad.append(kb[i] ^ UInt8(0x36))
        outer_pad.append(kb[i] ^ UInt8(0x5C))
    var inner = sha256(_cat(inner_pad, data))
    return sha256(_cat(outer_pad, inner))


def hmac_sha512(key: Span[UInt8, ...], data: Span[UInt8, ...]) -> List[UInt8]:
    var kb = _hmac_key_block(key, 128, True)
    var inner_pad = List[UInt8](capacity=128)
    var outer_pad = List[UInt8](capacity=128)
    for i in range(128):
        inner_pad.append(kb[i] ^ UInt8(0x36))
        outer_pad.append(kb[i] ^ UInt8(0x5C))
    var inner = sha512(_cat(inner_pad, data))
    return sha512(_cat(outer_pad, inner))
