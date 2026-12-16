"""Pure-Mojo RFC 6455 HTTP/1.1 upgrade handshake helpers.

Private FIPS 180-4 SHA-1 and Base64 are used solely for Sec-WebSocket-Accept.
The validator rejects upgrade requests carrying request bodies (Content-Length
> 0 or Transfer-Encoding) and enforces an exact-match CSWSH Origin allowlist.
"""

from std.collections import Dict, List, Span
from std.collections import Optional


comptime _WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


def _rotl32(x: UInt32, n: UInt32) -> UInt32:
    return (x << n) | (x >> (UInt32(32) - n))


def sha1(data: Span[UInt8, _]) -> List[UInt8]:
    var msg = List[UInt8]()
    for b in data:
        msg.append(b)
    var bit_len = UInt64(len(msg)) * 8
    msg.append(0x80)
    while (len(msg) % 64) != 56:
        msg.append(0)
    for shift in range(7, -1, -1):
        msg.append(UInt8((bit_len >> UInt64(shift * 8)) & 0xFF))

    var h0: UInt32 = 0x67452301
    var h1: UInt32 = 0xEFCDAB89
    var h2: UInt32 = 0x98BADCFE
    var h3: UInt32 = 0x10325476
    var h4: UInt32 = 0xC3D2E1F0

    var w = List[UInt32](length=80, fill=0)
    var block = 0
    while block < len(msg):
        for i in range(16):
            var base = block + i * 4
            w[i] = (
                (UInt32(msg[base]) << 24)
                | (UInt32(msg[base + 1]) << 16)
                | (UInt32(msg[base + 2]) << 8)
                | UInt32(msg[base + 3])
            )
        for i in range(16, 80):
            w[i] = _rotl32(
                w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1
            )
        var a = h0
        var b = h1
        var c = h2
        var d = h3
        var e = h4
        for i in range(80):
            var f: UInt32
            var k: UInt32
            if i < 20:
                f = (b & c) | ((b ^ UInt32(0xFFFFFFFF)) & d)
                k = 0x5A827999
            elif i < 40:
                f = b ^ c ^ d
                k = 0x6ED9EBA1
            elif i < 60:
                f = (b & c) | (b & d) | (c & d)
                k = 0x8F1BBCDC
            else:
                f = b ^ c ^ d
                k = 0xCA62C1D6
            var temp = _rotl32(a, 5) + f + e + k + w[i]
            e = d
            d = c
            c = _rotl32(b, 30)
            b = a
            a = temp
        h0 += a
        h1 += b
        h2 += c
        h3 += d
        h4 += e
        block += 64

    var digest = List[UInt8]()
    var hs: List[UInt32] = [h0, h1, h2, h3, h4]
    for h in hs:
        digest.append(UInt8((h >> 24) & 0xFF))
        digest.append(UInt8((h >> 16) & 0xFF))
        digest.append(UInt8((h >> 8) & 0xFF))
        digest.append(UInt8(h & 0xFF))
    return digest^


def _bytes_to_ascii(data: List[UInt8], count: Int) -> String:
    var out = String()
    for i in range(count):
        out += String(chr(Int(data[i])))
    return out^


def _byte_span_to_ascii(data: Span[UInt8, _], count: Int) -> String:
    var out = String()
    for i in range(count):
        out += String(chr(Int(data[i])))
    return out^


def base64_encode(data: Span[UInt8, _]) -> String:
    var alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    var alpha = alphabet.as_bytes()
    var out = List[UInt8]()
    var n = len(data)
    var i = 0
    while i < n:
        var b0 = UInt32(data[i])
        var b1: UInt32 = 0
        var b2: UInt32 = 0
        var have1 = i + 1 < n
        var have2 = i + 2 < n
        if have1:
            b1 = UInt32(data[i + 1])
        if have2:
            b2 = UInt32(data[i + 2])
        var triple = (b0 << 16) | (b1 << 8) | b2
        out.append(alpha[Int((triple >> 18) & 63)])
        out.append(alpha[Int((triple >> 12) & 63)])
        if have1:
            out.append(alpha[Int((triple >> 6) & 63)])
        else:
            out.append(UInt8(61))
        if have2:
            out.append(alpha[Int(triple & 63)])
        else:
            out.append(UInt8(61))
        i += 3
    return _bytes_to_ascii(out, len(out))


def compute_websocket_accept(key: String) -> String:
    var material = List[UInt8]()
    material.extend(key.as_bytes())
    material.extend(_WS_GUID.as_bytes())
    var digest = sha1(Span(material))
    return base64_encode(Span(digest))


struct WsHandshakePolicy(Movable):
    var allowed_origins: List[String]
    var allow_missing_origin: Bool
    var allow_wildcard: Bool

    def __init__(
        out self,
        allowed_origins: List[String] = List[String](),
        allow_missing_origin: Bool = False,
        allow_wildcard: Bool = False,
    ):
        self.allowed_origins = allowed_origins.copy()
        self.allow_missing_origin = allow_missing_origin
        self.allow_wildcard = allow_wildcard


struct WsHandshakeDecision(Movable):
    var status: Int
    var accept: String
    var reason: String

    def __init__(
        out self,
        status: Int,
        accept: String = "",
        reason: String = "",
    ):
        self.status = status
        self.accept = accept
        self.reason = reason

    def accepted(self) -> Bool:
        return self.status == 101


def _span_starts_with(data: Span[UInt8, _], text: String) -> Bool:
    var t = text.as_bytes()
    if len(data) < len(t):
        return False
    for i in range(len(t)):
        if data[i] != t[i]:
            return False
    return True


def _span_ends_with(data: Span[UInt8, _], text: String) -> Bool:
    var t = text.as_bytes()
    var n = len(data)
    var m = len(t)
    if n < m:
        return False
    for i in range(m):
        if data[n - m + i] != t[i]:
            return False
    return True


def normalize_origin(origin: String) -> String:
    var s = String(origin.strip()).lower()
    var b = s.as_bytes()
    var n = len(b)
    var cut = 0
    if _span_starts_with(b, "http://") and _span_ends_with(b, ":80"):
        if n > 10:
            cut = 3
    elif _span_starts_with(b, "https://") and _span_ends_with(b, ":443"):
        if n > 12:
            cut = 4
    if cut > 0:
        return _byte_span_to_ascii(b, n - cut)
    return s


def _header_value(
    headers: Dict[String, String], name: String
) -> Optional[String]:
    var target = name.lower()
    for item in headers.items():
        if String(item.key).lower() == target:
            return Optional(String(item.value))
    return None


def _has_header(headers: Dict[String, String], name: String) -> Bool:
    var target = name.lower()
    for item in headers.items():
        if String(item.key).lower() == target:
            return True
    return False


def _all_headers(
    headers: Dict[String, String], name: String
) -> List[String]:
    var target = name.lower()
    var out = List[String]()
    for item in headers.items():
        if String(item.key).lower() == target:
            out.append(String(item.value))
    return out^


def _header_has_token(value: String, token: String) -> Bool:
    var wanted = token.lower()
    for part in value.split(","):
        if String(part.strip()).lower() == wanted:
            return True
    return False


def _valid_content_length(value: String) -> Bool:
    var s = String(value.strip())
    if s.byte_length() == 0:
        return False
    var b = s.as_bytes()
    for c in b:
        if c < UInt8(48) or c > UInt8(57):
            return False
    return True


def validate_h1_upgrade(
    method: String,
    headers: Dict[String, String],
    policy: WsHandshakePolicy,
) -> WsHandshakeDecision:
    # Upgrade-body smuggling guard: RFC 6455 §4.2.1 forbids a request body on
    # an H1 upgrade. Any nonzero Content-Length or Transfer-Encoding is 400.
    if _has_header(headers, "transfer-encoding"):
        return WsHandshakeDecision(400, "", "upgrade_body_smuggling")
    var lengths = _all_headers(headers, "content-length")
    for value in lengths:
        if not _valid_content_length(value):
            return WsHandshakeDecision(400, "", "invalid_content_length")
        var trimmed = String(value.strip())
        var nonzero = False
        for c in trimmed.as_bytes():
            if c != UInt8(48):
                nonzero = True
                break
        if nonzero:
            return WsHandshakeDecision(400, "", "upgrade_body_smuggling")

    if String(method).upper() != "GET":
        return WsHandshakeDecision(400, "", "method_not_get")

    var upgrade_opt = _header_value(headers, "upgrade")
    if upgrade_opt is None or not _header_has_token(
        upgrade_opt.value(), "websocket"
    ):
        return WsHandshakeDecision(400, "", "missing_upgrade_websocket")

    var connection_opt = _header_value(headers, "connection")
    if connection_opt is None or not _header_has_token(
        connection_opt.value(), "upgrade"
    ):
        return WsHandshakeDecision(400, "", "missing_connection_upgrade")

    var version_opt = _header_value(headers, "sec-websocket-version")
    if version_opt is None or String(version_opt.value().strip()) != "13":
        return WsHandshakeDecision(400, "", "unsupported_websocket_version")

    var key_opt = _header_value(headers, "sec-websocket-key")
    if key_opt is None or key_opt.value().strip().byte_length() == 0:
        return WsHandshakeDecision(400, "", "missing_websocket_key")
    var key = String(key_opt.value().strip())

    # CSWSH defense: exact normalized Origin allowlist, fail closed.
    var origin_opt = _header_value(headers, "origin")
    if origin_opt is None:
        if not policy.allow_missing_origin:
            return WsHandshakeDecision(403, "", "origin_missing")
    else:
        var origin = String(origin_opt.value().strip())
        if origin.lower() == "null":
            return WsHandshakeDecision(403, "", "origin_null")
        var allowed = policy.allow_wildcard
        if not allowed:
            var norm = normalize_origin(origin)
            for candidate in policy.allowed_origins:
                if normalize_origin(candidate) == norm:
                    allowed = True
                    break
        if not allowed:
            return WsHandshakeDecision(403, "", "origin_denied")

    return WsHandshakeDecision(101, compute_websocket_accept(key), "ok")
