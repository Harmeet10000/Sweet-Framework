"""Pure-Mojo HChaCha20 and XChaCha20 stream cipher.

XChaCha20 follows draft-irtf-cfrg-xchacha section 2: the subkey is
HChaCha20(key, nonce[0..16]); the ChaCha20 core then runs with that
subkey, nonce = 0x00000000 || nonce[16..24], and the caller-chosen
32-bit block counter (PASETO v4.local always uses counter 0 with the
derived 24-byte value n2). Encryption and decryption are the same XOR
with the generated keystream. Wrong key/nonce lengths return an empty
list so callers stay total on the verify path.
"""

from std.collections import Span


def _load32_le(data: Span[UInt8, ...], off: Int) -> UInt32:
    var v = UInt32(0)
    for i in range(4):
        v |= UInt32(data[off + i]) << UInt32(8 * i)
    return v


def _store32_le(mut buf: List[UInt8], off: Int, v: UInt32):
    for i in range(4):
        buf[off + i] = UInt8((v >> UInt32(8 * i)) & UInt32(0xFF))


def _rotl32(x: UInt32, n: UInt32) -> UInt32:
    return (x << n) | (x >> (UInt32(32) - n))


def _quarter(mut s: List[UInt32], a: Int, b: Int, c: Int, d: Int):
    s[a] = s[a] + s[b]
    s[d] = _rotl32(s[d] ^ s[a], UInt32(16))
    s[c] = s[c] + s[d]
    s[b] = _rotl32(s[b] ^ s[c], UInt32(12))
    s[a] = s[a] + s[b]
    s[d] = _rotl32(s[d] ^ s[a], UInt32(8))
    s[c] = s[c] + s[d]
    s[b] = _rotl32(s[b] ^ s[c], UInt32(7))


def _rounds(mut s: List[UInt32]):
    for _ in range(10):
        _quarter(s, 0, 4, 8, 12)
        _quarter(s, 1, 5, 9, 13)
        _quarter(s, 2, 6, 10, 14)
        _quarter(s, 3, 7, 11, 15)
        _quarter(s, 0, 5, 10, 15)
        _quarter(s, 1, 6, 11, 12)
        _quarter(s, 2, 7, 8, 13)
        _quarter(s, 3, 4, 9, 14)


def _initial_state(
    key: Span[UInt8, ...], tail_words: List[UInt32]
) -> List[UInt32]:
    var s = List[UInt32](capacity=16)
    s.append(UInt32(0x61707865))
    s.append(UInt32(0x3320646E))
    s.append(UInt32(0x79622D32))
    s.append(UInt32(0x6B206574))
    for i in range(8):
        s.append(_load32_le(key, i * 4))
    for i in range(4):
        s.append(tail_words[i])
    return s^


def hchacha20(key: Span[UInt8, ...], nonce16: Span[UInt8, ...]) -> List[UInt8]:
    if len(key) != 32 or len(nonce16) != 16:
        return List[UInt8]()
    var nw = List[UInt32](capacity=4)
    for i in range(4):
        nw.append(_load32_le(nonce16, i * 4))
    var s = _initial_state(key, nw)
    _rounds(s)
    var out = List[UInt8](capacity=32)
    for _ in range(32):
        out.append(UInt8(0))
    var pick = [0, 1, 2, 3, 12, 13, 14, 15]
    for j in range(8):
        _store32_le(out, j * 4, s[pick[j]])
    return out^


def _chacha_block(
    key: Span[UInt8, ...], nonce12: Span[UInt8, ...], counter: UInt32
) -> List[UInt8]:
    var nw = List[UInt32](capacity=4)
    for i in range(3):
        nw.append(_load32_le(nonce12, i * 4))
    nw.append(UInt32(0))
    var tail = List[UInt32](capacity=4)
    tail.append(counter)
    tail.append(nw[0])
    tail.append(nw[1])
    tail.append(nw[2])
    var s = _initial_state(key, tail)
    var work = List[UInt32](capacity=16)
    for i in range(16):
        work.append(s[i])
    _rounds(work)
    var out = List[UInt8](capacity=64)
    for _ in range(64):
        out.append(UInt8(0))
    for i in range(16):
        _store32_le(out, i * 4, work[i] + s[i])
    return out^


def chacha20_xor(
    key: Span[UInt8, ...],
    nonce12: Span[UInt8, ...],
    counter: UInt32,
    data: Span[UInt8, ...],
) -> List[UInt8]:
    if len(key) != 32 or len(nonce12) != 12:
        return List[UInt8]()
    var out = List[UInt8](capacity=len(data))
    for _ in range(len(data)):
        out.append(UInt8(0))
    var ctr = counter
    var pos = 0
    while pos < len(data):
        var block = _chacha_block(key, nonce12, ctr)
        ctr = ctr + UInt32(1)
        var take = 64
        if len(data) - pos < 64:
            take = len(data) - pos
        for i in range(take):
            out[pos + i] = data[pos + i] ^ block[i]
        pos += take
    return out^


def xchacha20_xor(
    key: Span[UInt8, ...],
    nonce24: Span[UInt8, ...],
    counter: UInt32,
    data: Span[UInt8, ...],
) -> List[UInt8]:
    if len(key) != 32 or len(nonce24) != 24:
        return List[UInt8]()
    var first16 = List[UInt8](capacity=16)
    for i in range(16):
        first16.append(nonce24[i])
    var subkey = hchacha20(key, first16)
    var nonce12 = List[UInt8](capacity=12)
    for _ in range(4):
        nonce12.append(UInt8(0))
    for i in range(8):
        nonce12.append(nonce24[16 + i])
    return chacha20_xor(subkey, nonce12, counter, data)


def xchacha20_encrypt(
    key: Span[UInt8, ...],
    nonce24: Span[UInt8, ...],
    counter: UInt32,
    data: Span[UInt8, ...],
) -> List[UInt8]:
    return xchacha20_xor(key, nonce24, counter, data)
