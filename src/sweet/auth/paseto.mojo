"""Pure-Mojo PASETO v4: v4.local (XChaCha20 + BLAKE2b) and v4.public
(Ed25519), with LE64 PAE and strict unpadded canonical Base64URL.

Wire rules enforced here (AUTH-04A / design section 2.3):

- token length at most 4096 bytes, footer segment at most 512 bytes;
- exact header literals: "v4.local." (9 bytes) / "v4.public." (10 bytes);
- decoded payload at least 64 bytes checked before any slicing;
- Base64URL rejects padding, whitespace, foreign alphabets, segment
  counts other than 2 or 3 dot-separated parts after the header, and
  non-zero trailing pad bits;
- the decoded footer bytes (empty when absent) enter PAE; the MAC or
  signature is checked before plaintext or message bytes are released.

v4.local sealing takes the 32-byte nonce from the caller: production
callers draw it from the OS CSPRNG in the platform layer, and fixed
nonces keep published test vectors reproducible here. Keys are passed
as raw byte lists; custody and zeroization belong to SecretBytes at the
call site.

PAE piece layouts:

- v4.local:  header, nonce(32), ciphertext, footer, implicit_assertion
- v4.public: header, payload, footer, implicit_assertion
"""

from std.collections import Span

from .blake2b import blake2b_keyed
from .crypto import ct_eq
from .ed25519 import ed25519_sign, ed25519_verify
from .xchacha20 import xchacha20_xor


struct PasetoResult(Movable):
    var ok: Bool
    var message: List[UInt8]

    def __init__(out self, ok: Bool, var message: List[UInt8]):
        self.ok = ok
        self.message = message^


struct B64DecodeResult(Movable):
    var ok: Bool
    var data: List[UInt8]

    def __init__(out self, ok: Bool, var data: List[UInt8]):
        self.ok = ok
        self.data = data^


# Token parsing writes payload/footer into caller-owned lists and
# returns a Bool (see _parse_token_into below).


def _bytes_of(text: String) -> List[UInt8]:
    var raw = text.as_bytes()
    var out = List[UInt8](capacity=len(raw))
    for i in range(len(raw)):
        out.append(raw[i])
    return out^


def _str_of(data: Span[UInt8, ...]) -> String:
    var out = String()
    for i in range(len(data)):
        out += String(chr(Int(data[i])))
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


def _append_le64(mut out: List[UInt8], value: UInt64):
    for i in range(8):
        out.append(UInt8((value >> UInt64(8 * i)) & UInt64(0xFF)))


def _pae_append(mut out: List[UInt8], piece: Span[UInt8, ...]):
    _append_le64(out, UInt64(len(piece)))
    for i in range(len(piece)):
        out.append(piece[i])


def paseto_pae2(a: Span[UInt8, ...], b: Span[UInt8, ...]) -> List[UInt8]:
    var out = List[UInt8]()
    _append_le64(out, UInt64(2))
    _pae_append(out, a)
    _pae_append(out, b)
    return out^


def paseto_pae4(
    a: Span[UInt8, ...],
    b: Span[UInt8, ...],
    c: Span[UInt8, ...],
    d: Span[UInt8, ...],
) -> List[UInt8]:
    var out = List[UInt8]()
    _append_le64(out, UInt64(4))
    _pae_append(out, a)
    _pae_append(out, b)
    _pae_append(out, c)
    _pae_append(out, d)
    return out^


def paseto_pae5(
    a: Span[UInt8, ...],
    b: Span[UInt8, ...],
    c: Span[UInt8, ...],
    d: Span[UInt8, ...],
    e: Span[UInt8, ...],
) -> List[UInt8]:
    var out = List[UInt8]()
    _append_le64(out, UInt64(5))
    _pae_append(out, a)
    _pae_append(out, b)
    _pae_append(out, c)
    _pae_append(out, d)
    _pae_append(out, e)
    return out^


def _b64_val(byte: UInt8) -> Int:
    var c = Int(byte)
    if c >= 65 and c <= 90:
        return c - 65
    if c >= 97 and c <= 122:
        return c - 71
    if c >= 48 and c <= 57:
        return c + 4
    if c == 45:
        return 62
    if c == 95:
        return 63
    return -1


def b64url_encode(data: Span[UInt8, ...]) -> String:
    var alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    var alpha = alphabet.as_bytes()
    var out = String()
    var i = 0
    while i < len(data):
        var rem = len(data) - i
        var b0 = UInt32(data[i])
        var b1 = UInt32(0)
        var b2 = UInt32(0)
        if rem > 1:
            b1 = UInt32(data[i + 1])
        if rem > 2:
            b2 = UInt32(data[i + 2])
        out += String(chr(Int(alpha[Int((b0 >> UInt32(2)) & UInt32(0x3F))])))
        out += String(chr(Int(alpha[Int(((b0 << UInt32(4)) | (b1 >> UInt32(4))) & UInt32(0x3F))])))
        if rem > 1:
            out += String(chr(Int(alpha[Int(((b1 << UInt32(2)) | (b2 >> UInt32(6))) & UInt32(0x3F))])))
        if rem > 2:
            out += String(chr(Int(alpha[Int(b2 & UInt32(0x3F))])))
        i += 3
    return out^


def _b64url_decode_into(text: String, mut data: List[UInt8]) -> Bool:
    var raw = _bytes_of(text)
    var n = len(raw)
    if n % 4 == 1:
        data = List[UInt8]()
        return False
    var vals = List[Int](capacity=n)
    for i in range(n):
        var v = _b64_val(raw[i])
        if v < 0:
            data = List[UInt8]()
            return False
        vals.append(v)
    if n % 4 == 2 and vals[n - 1] & 0x0F != 0:
        data = List[UInt8]()
        return False
    if n % 4 == 3 and vals[n - 1] & 0x03 != 0:
        data = List[UInt8]()
        return False
    var out = List[UInt8](capacity=(n * 6) // 8)
    var acc = UInt32(0)
    var bits = 0
    for i in range(n):
        acc = (acc << UInt32(6)) | UInt32(vals[i])
        bits += 6
        if bits >= 8:
            bits -= 8
            out.append(UInt8((acc >> UInt32(bits)) & UInt32(0xFF)))
            if bits > 0:
                acc = acc & ((UInt32(1) << UInt32(bits)) - UInt32(1))
            else:
                acc = UInt32(0)
    # Canonical re-encode equality also rules out pad-bit variants that
    # slip past the mask checks above.
    if b64url_encode(out) != text:
        data = List[UInt8]()
        return False
    data = out^
    return True


def b64url_decode_strict(text: String) -> B64DecodeResult:
    var data = List[UInt8]()
    var ok = _b64url_decode_into(text, data)
    var res = B64DecodeResult(ok, data^)
    return res^


def _header_local() -> List[UInt8]:
    return _bytes_of("v4.local.")


def _header_public() -> List[UInt8]:
    return _bytes_of("v4.public.")


def _has_prefix(token_bytes: Span[UInt8, ...], header: Span[UInt8, ...]) -> Bool:
    if len(token_bytes) < len(header):
        return False
    for i in range(len(header)):
        if token_bytes[i] != header[i]:
            return False
    return True


def _parse_token_into(
    token: String,
    header: Span[UInt8, ...],
    mut payload: List[UInt8],
    mut footer: List[UInt8],
) -> Bool:
    payload = List[UInt8]()
    footer = List[UInt8]()
    var tb = _bytes_of(token)
    if len(tb) > 4096 or len(tb) <= len(header):
        return False
    if not _has_prefix(tb, header):
        return False
    var dots = List[Int]()
    for i in range(len(header), len(tb)):
        if tb[i] == UInt8(46):
            dots.append(i)
    if len(dots) > 1:
        return False
    var payload_end = len(tb) if len(dots) == 0 else dots[0]
    if payload_end <= len(header):
        return False
    var payload_text = _str_of(_slice(tb, len(header), payload_end))
    if not _b64url_decode_into(payload_text, payload):
        payload = List[UInt8]()
        return False
    if len(dots) == 1:
        var footer_start = dots[0] + 1
        var footer_len = len(tb) - footer_start
        if footer_len <= 0 or footer_len > 512:
            payload = List[UInt8]()
            return False
        var footer_text = _str_of(_slice(tb, footer_start, len(tb)))
        if not _b64url_decode_into(footer_text, footer):
            payload = List[UInt8]()
            footer = List[UInt8]()
            return False
    return True


def _fail_result() -> PasetoResult:
    var out = PasetoResult(False, List[UInt8]())
    return out^


def paseto_v4_local_seal(
    key: Span[UInt8, ...],
    plaintext: Span[UInt8, ...],
    footer: Span[UInt8, ...],
    implicit_assertion: Span[UInt8, ...],
    nonce32: Span[UInt8, ...],
) -> String:
    if len(key) != 32 or len(nonce32) != 32:
        return String()
    var header = _header_local()
    var ek_n2 = blake2b_keyed(
        key, _cat2(_bytes_of("paseto-encryption-key"), nonce32), 56
    )
    var ek = _slice(ek_n2, 0, 32)
    var n2 = _slice(ek_n2, 32, 56)
    var ak = blake2b_keyed(
        key, _cat2(_bytes_of("paseto-auth-key-for-aead"), nonce32), 32
    )
    var ciphertext = xchacha20_xor(ek, n2, UInt32(0), plaintext)
    var pae = paseto_pae5(header, nonce32, ciphertext, footer, implicit_assertion)
    var tag = blake2b_keyed(ak, pae, 32)
    var payload = _cat3(nonce32, ciphertext, tag)
    var token = String("v4.local.") + b64url_encode(payload)
    if len(footer) > 0:
        token += "." + b64url_encode(footer)
    if len(_bytes_of(token)) > 4096:
        return String()
    return token^


def paseto_v4_local_encrypt(
    key: Span[UInt8, ...],
    plaintext: Span[UInt8, ...],
    footer: Span[UInt8, ...],
    implicit_assertion: Span[UInt8, ...],
    nonce32: Span[UInt8, ...],
) -> String:
    return paseto_v4_local_seal(key, plaintext, footer, implicit_assertion, nonce32)


def _paseto_v4_local_open_into(
    key: Span[UInt8, ...],
    token: String,
    implicit_assertion: Span[UInt8, ...],
    mut message: List[UInt8],
) -> Bool:
    message = List[UInt8]()
    if len(key) != 32:
        return False
    var header = _header_local()
    var payload = List[UInt8]()
    var footer = List[UInt8]()
    if not _parse_token_into(token, header, payload, footer):
        return False
    if len(payload) < 64:
        return False
    var nonce = _slice(payload, 0, 32)
    var tag = _slice(payload, len(payload) - 32, len(payload))
    var ciphertext = _slice(payload, 32, len(payload) - 32)
    var ek_n2 = blake2b_keyed(
        key, _cat2(_bytes_of("paseto-encryption-key"), nonce), 56
    )
    var ek = _slice(ek_n2, 0, 32)
    var n2 = _slice(ek_n2, 32, 56)
    var ak = blake2b_keyed(
        key, _cat2(_bytes_of("paseto-auth-key-for-aead"), nonce), 32
    )
    var pae = paseto_pae5(header, nonce, ciphertext, footer, implicit_assertion)
    var expected_tag = blake2b_keyed(ak, pae, 32)
    if not ct_eq(tag, expected_tag):
        return False
    message = xchacha20_xor(ek, n2, UInt32(0), ciphertext)
    return True


def paseto_v4_local_open_ex(
    key: Span[UInt8, ...],
    token: String,
    implicit_assertion: Span[UInt8, ...],
) -> PasetoResult:
    var message = List[UInt8]()
    var ok = _paseto_v4_local_open_into(key, token, implicit_assertion, message)
    if not ok:
        return _fail_result()
    var out = PasetoResult(True, message^)
    return out^


def paseto_v4_local_open(
    key: Span[UInt8, ...],
    token: String,
    implicit_assertion: Span[UInt8, ...],
) -> List[UInt8]:
    var message = List[UInt8]()
    _ = _paseto_v4_local_open_into(key, token, implicit_assertion, message)
    return message^


def paseto_v4_public_sign(
    seed32: Span[UInt8, ...],
    message: Span[UInt8, ...],
    footer: Span[UInt8, ...],
    implicit_assertion: Span[UInt8, ...],
) -> String:
    if len(seed32) != 32:
        return String()
    var header = _header_public()
    var pae = paseto_pae4(header, message, footer, implicit_assertion)
    var sig = ed25519_sign(seed32, pae)
    if len(sig) != 64:
        return String()
    var payload = _cat2(message, sig)
    var token = String("v4.public.") + b64url_encode(payload)
    if len(footer) > 0:
        token += "." + b64url_encode(footer)
    if len(_bytes_of(token)) > 4096:
        return String()
    return token^


def _paseto_v4_public_open_into(
    pub: Span[UInt8, ...],
    token: String,
    implicit_assertion: Span[UInt8, ...],
    mut message: List[UInt8],
) -> Bool:
    message = List[UInt8]()
    if len(pub) != 32:
        return False
    var header = _header_public()
    var payload = List[UInt8]()
    var footer = List[UInt8]()
    if not _parse_token_into(token, header, payload, footer):
        return False
    if len(payload) < 64:
        return False
    var sig = _slice(payload, len(payload) - 64, len(payload))
    var msg = _slice(payload, 0, len(payload) - 64)
    var pae = paseto_pae4(header, msg, footer, implicit_assertion)
    if not ed25519_verify(pub, pae, sig):
        return False
    message = msg^
    return True


def paseto_v4_public_open_ex(
    pub: Span[UInt8, ...],
    token: String,
    implicit_assertion: Span[UInt8, ...],
) -> PasetoResult:
    var message = List[UInt8]()
    var ok = _paseto_v4_public_open_into(pub, token, implicit_assertion, message)
    if not ok:
        return _fail_result()
    var out = PasetoResult(True, message^)
    return out^


def paseto_v4_public_open(
    pub: Span[UInt8, ...],
    token: String,
    implicit_assertion: Span[UInt8, ...],
) -> List[UInt8]:
    var message = List[UInt8]()
    _ = _paseto_v4_public_open_into(pub, token, implicit_assertion, message)
    return message^


def paseto_v4_public_verify(
    pub: Span[UInt8, ...],
    token: String,
    implicit_assertion: Span[UInt8, ...],
) -> Bool:
    var res = paseto_v4_public_open_ex(pub, token, implicit_assertion)
    return res.ok
