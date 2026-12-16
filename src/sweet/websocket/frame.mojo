"""Pure-Mojo sans-I/O RFC 6455 WebSocket frame codec.

The parser is incremental and byte-oriented so arbitrary receive-slab splits
(including one byte at a time) are protocol-identical. Header validation and
length caps run before any payload buffer growth.
"""

from std.collections import List, Span


struct WsOpcode:
    comptime CONTINUATION: UInt8 = 0x0
    comptime TEXT: UInt8 = 0x1
    comptime BINARY: UInt8 = 0x2
    comptime CLOSE: UInt8 = 0x8
    comptime PING: UInt8 = 0x9
    comptime PONG: UInt8 = 0xA


struct WsCloseCode:
    comptime NORMAL: UInt16 = 1000
    comptime GOING_AWAY: UInt16 = 1001
    comptime PROTOCOL_ERROR: UInt16 = 1002
    comptime UNSUPPORTED_DATA: UInt16 = 1003
    comptime INVALID_PAYLOAD: UInt16 = 1007
    comptime POLICY_VIOLATION: UInt16 = 1008
    comptime MESSAGE_TOO_BIG: UInt16 = 1009
    comptime MANDATORY_EXT: UInt16 = 1010
    comptime INTERNAL_ERROR: UInt16 = 1011


comptime WS_EVENT_MESSAGE = UInt8(0)
comptime WS_EVENT_PING = UInt8(1)
comptime WS_EVENT_PONG = UInt8(2)
comptime WS_EVENT_CLOSE = UInt8(3)
comptime WS_EVENT_ERROR = UInt8(4)

comptime _PHASE_HEADER0 = UInt8(0)
comptime _PHASE_HEADER1 = UInt8(1)
comptime _PHASE_EXT16 = UInt8(2)
comptime _PHASE_EXT64 = UInt8(3)
comptime _PHASE_MASK = UInt8(4)
comptime _PHASE_PAYLOAD = UInt8(5)
comptime _PHASE_REJECTED = UInt8(6)


struct WsCodecConfig(Copyable, Movable):
    var max_frame_bytes: UInt64
    var max_message_bytes: UInt64
    var is_server: Bool
    var allow_rsv1: Bool

    def __init__(
        out self,
        max_frame_bytes: UInt64 = 1_048_576,
        max_message_bytes: UInt64 = 10_485_760,
        is_server: Bool = True,
        allow_rsv1: Bool = False,
    ):
        self.max_frame_bytes = max_frame_bytes
        self.max_message_bytes = max_message_bytes
        self.is_server = is_server
        self.allow_rsv1 = allow_rsv1


struct WsEvent(Movable):
    var kind: UInt8
    var opcode: UInt8
    var payload: List[UInt8]
    var close_code: UInt16

    def __init__(
        out self,
        kind: UInt8,
        opcode: UInt8 = 0,
        var payload: List[UInt8] = List[UInt8](),
        close_code: UInt16 = 0,
    ):
        self.kind = kind
        self.opcode = opcode
        self.payload = payload^
        self.close_code = close_code

    def __init__(out self, *, deinit move: Self):
        self.kind = move.kind
        self.opcode = move.opcode
        self.payload = move.payload^
        self.close_code = move.close_code


struct WsFrameCodec(Movable):
    var config: WsCodecConfig
    var phase: UInt8
    var frame_fin: Bool
    var frame_is_ctrl: Bool
    var frame_masked: Bool
    var frame_has_rsv1: Bool
    var frame_opcode: UInt8
    var msg_opcode: UInt8
    var frame_remaining: UInt64
    var msg_bytes_accum: UInt64
    var mask_key: List[UInt8]
    var mask_bytes_read: UInt8
    var mask_offset: UInt8
    var ext_bytes: List[UInt8]
    var ext_bytes_read: UInt8
    var message_buf: List[UInt8]
    var control_buf: List[UInt8]
    var utf8_need: UInt8
    var utf8_cp: UInt32
    var utf8_min: UInt32
    var rejected_code: UInt16

    def __init__(
        out self,
        config: WsCodecConfig = WsCodecConfig(),
    ):
        self.config = config.copy()
        self.phase = _PHASE_HEADER0
        self.frame_fin = False
        self.frame_is_ctrl = False
        self.frame_masked = False
        self.frame_has_rsv1 = False
        self.frame_opcode = 0
        self.msg_opcode = 0
        self.frame_remaining = 0
        self.msg_bytes_accum = 0
        self.mask_key = List[UInt8](length=4, fill=0)
        self.mask_bytes_read = 0
        self.mask_offset = 0
        self.ext_bytes = List[UInt8](length=8, fill=0)
        self.ext_bytes_read = 0
        self.message_buf = List[UInt8]()
        self.control_buf = List[UInt8]()
        self.utf8_need = 0
        self.utf8_cp = 0
        self.utf8_min = 0
        self.rejected_code = 0

    def is_rejected(self) -> Bool:
        return self.phase == _PHASE_REJECTED

    def buffered_payload_bytes(self) -> Int:
        return len(self.message_buf)

    def reset_utf8(mut self):
        self.utf8_need = 0
        self.utf8_cp = 0
        self.utf8_min = 0

    def _feed_utf8(mut self, b: UInt8) -> Bool:
        var v = UInt32(b)
        if self.utf8_need > 0:
            if (b & UInt8(0xC0)) != UInt8(0x80):
                return False
            self.utf8_cp = (self.utf8_cp << 6) | (v & UInt32(0x3F))
            self.utf8_need -= 1
            if self.utf8_need == 0:
                if self.utf8_cp < self.utf8_min:
                    return False
                if self.utf8_cp > UInt32(0x10FFFF):
                    return False
                if self.utf8_cp >= UInt32(0xD800) and self.utf8_cp <= UInt32(0xDFFF):
                    return False
            return True
        if b < UInt8(0x80):
            return True
        if b >= UInt8(0xC2) and b <= UInt8(0xDF):
            self.utf8_cp = v & UInt32(0x1F)
            self.utf8_need = 1
            self.utf8_min = UInt32(0x80)
            return True
        if b >= UInt8(0xE0) and b <= UInt8(0xEF):
            self.utf8_cp = v & UInt32(0x0F)
            self.utf8_need = 2
            self.utf8_min = UInt32(0x800)
            return True
        if b >= UInt8(0xF0) and b <= UInt8(0xF4):
            self.utf8_cp = v & UInt32(0x07)
            self.utf8_need = 3
            self.utf8_min = UInt32(0x10000)
            return True
        return False

    def _reject(mut self, code: UInt16, mut events: List[WsEvent]):
        self.phase = _PHASE_REJECTED
        self.rejected_code = code
        events.append(WsEvent(WS_EVENT_ERROR, 0, List[UInt8](), code))

    def _check_sizes(mut self, length: UInt64, mut events: List[WsEvent]) -> Bool:
        if length > self.config.max_frame_bytes:
            self._reject(WsCloseCode.MESSAGE_TOO_BIG, events)
            return False
        if not self.frame_is_ctrl:
            if self.msg_bytes_accum > self.config.max_message_bytes:
                self._reject(WsCloseCode.MESSAGE_TOO_BIG, events)
                return False
            if length > self.config.max_message_bytes - self.msg_bytes_accum:
                self._reject(WsCloseCode.MESSAGE_TOO_BIG, events)
                return False
        return True

    def _valid_utf8_bytes(self, data: List[UInt8], start: Int) -> Bool:
        var need: UInt8 = 0
        var cp: UInt32 = 0
        var min_cp: UInt32 = 0
        var i = start
        while i < len(data):
            var b = data[i]
            var v = UInt32(b)
            if need > 0:
                if (b & UInt8(0xC0)) != UInt8(0x80):
                    return False
                cp = (cp << 6) | (v & UInt32(0x3F))
                need -= 1
                if need == 0:
                    if cp < min_cp or cp > UInt32(0x10FFFF):
                        return False
                    if cp >= UInt32(0xD800) and cp <= UInt32(0xDFFF):
                        return False
            elif b < UInt8(0x80):
                pass
            elif b >= UInt8(0xC2) and b <= UInt8(0xDF):
                cp = v & UInt32(0x1F)
                need = 1
                min_cp = UInt32(0x80)
            elif b >= UInt8(0xE0) and b <= UInt8(0xEF):
                cp = v & UInt32(0x0F)
                need = 2
                min_cp = UInt32(0x800)
            elif b >= UInt8(0xF0) and b <= UInt8(0xF4):
                cp = v & UInt32(0x07)
                need = 3
                min_cp = UInt32(0x10000)
            else:
                return False
            i += 1
        return need == 0

    def _valid_close_code(self, code: UInt16) -> Bool:
        if code >= 1000 and code <= 1003:
            return True
        if code >= 1007 and code <= 1014:
            return True
        if code >= 3000 and code <= 4999:
            return True
        return False

    def _finish_frame(mut self, mut events: List[WsEvent]):
        if self.frame_is_ctrl:
            if self.frame_opcode == WsOpcode.PING:
                events.append(
                    WsEvent(WS_EVENT_PING, self.frame_opcode, List[UInt8](self.control_buf))
                )
            elif self.frame_opcode == WsOpcode.PONG:
                events.append(
                    WsEvent(WS_EVENT_PONG, self.frame_opcode, List[UInt8](self.control_buf))
                )
            else:
                var n = len(self.control_buf)
                if n == 1:
                    self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                    return
                var close_code: UInt16 = 0
                if n >= 2:
                    close_code = (UInt16(self.control_buf[0]) << 8) | UInt16(
                        self.control_buf[1]
                    )
                    if not self._valid_close_code(close_code):
                        self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                        return
                    if not self._valid_utf8_bytes(self.control_buf, 2):
                        self._reject(WsCloseCode.INVALID_PAYLOAD, events)
                        return
                var reason = List[UInt8]()
                if n > 2:
                    reason.extend(self.control_buf[2:n])
                events.append(
                    WsEvent(WS_EVENT_CLOSE, self.frame_opcode, reason^, close_code)
                )
            self.control_buf.clear()
            self.phase = _PHASE_HEADER0
            return

        if self.frame_fin:
            if self.msg_opcode == WsOpcode.TEXT:
                if self.utf8_need != 0:
                    self._reject(WsCloseCode.INVALID_PAYLOAD, events)
                    return
            var payload = List[UInt8](self.message_buf)
            events.append(
                WsEvent(WS_EVENT_MESSAGE, self.msg_opcode, payload^)
            )
            self.message_buf.clear()
            self.msg_opcode = 0
            self.msg_bytes_accum = 0
            self.reset_utf8()
        self.phase = _PHASE_HEADER0

    def _enter_payload_or_finish(mut self, mut events: List[WsEvent]):
        if self.frame_remaining == 0:
            self._finish_frame(events)
        else:
            self.phase = _PHASE_PAYLOAD

    def _feed_byte(mut self, byte: UInt8, mut events: List[WsEvent]):
        if self.phase == _PHASE_HEADER0:
            var fin = (byte & UInt8(0x80)) != 0
            var rsv = byte & UInt8(0x70)
            var opcode = byte & UInt8(0x0F)
            if rsv != 0:
                if not (
                    self.config.allow_rsv1
                    and (rsv == UInt8(0x40))
                    and (opcode == WsOpcode.TEXT or opcode == WsOpcode.BINARY)
                ):
                    self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                    return
                self.frame_has_rsv1 = True
            else:
                self.frame_has_rsv1 = False
            var valid_opcode = (
                opcode == WsOpcode.CONTINUATION
                or opcode == WsOpcode.TEXT
                or opcode == WsOpcode.BINARY
                or opcode == WsOpcode.CLOSE
                or opcode == WsOpcode.PING
                or opcode == WsOpcode.PONG
            )
            if not valid_opcode:
                self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                return
            self.frame_fin = fin
            self.frame_opcode = opcode
            self.frame_is_ctrl = opcode >= UInt8(0x8)
            if self.frame_is_ctrl:
                if not fin:
                    self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                    return
                self.control_buf.clear()
            elif opcode == WsOpcode.CONTINUATION:
                if self.msg_opcode == 0:
                    self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                    return
            else:
                if self.msg_opcode != 0:
                    self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                    return
                self.msg_opcode = opcode
                self.msg_bytes_accum = 0
                self.reset_utf8()
                self.message_buf.clear()
            self.phase = _PHASE_HEADER1
            return

        if self.phase == _PHASE_HEADER1:
            var masked = (byte & UInt8(0x80)) != 0
            var len7 = byte & UInt8(0x7F)
            if self.config.is_server:
                if not masked:
                    self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                    return
            else:
                if masked:
                    self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                    return
            self.frame_masked = masked
            if self.frame_is_ctrl and len7 > 125:
                self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                return
            if len7 <= 125:
                self.frame_remaining = UInt64(len7)
                if not self._check_sizes(self.frame_remaining, events):
                    return
                if masked:
                    self.mask_bytes_read = 0
                    self.phase = _PHASE_MASK
                else:
                    self._enter_payload_or_finish(events)
            elif len7 == 126:
                self.ext_bytes_read = 0
                self.phase = _PHASE_EXT16
            else:
                self.ext_bytes_read = 0
                self.phase = _PHASE_EXT64
            return

        if self.phase == _PHASE_EXT16:
            self.ext_bytes[Int(self.ext_bytes_read)] = byte
            self.ext_bytes_read += 1
            if self.ext_bytes_read == 2:
                var length = (UInt64(self.ext_bytes[0]) << 8) | UInt64(
                    self.ext_bytes[1]
                )
                if length < 126:
                    self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                    return
                self.frame_remaining = length
                if not self._check_sizes(length, events):
                    return
                if self.frame_masked:
                    self.mask_bytes_read = 0
                    self.phase = _PHASE_MASK
                else:
                    self._enter_payload_or_finish(events)
            return

        if self.phase == _PHASE_EXT64:
            self.ext_bytes[Int(self.ext_bytes_read)] = byte
            self.ext_bytes_read += 1
            if self.ext_bytes_read == 8:
                if (self.ext_bytes[0] & UInt8(0x80)) != 0:
                    self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                    return
                var length: UInt64 = 0
                for i in range(8):
                    length = (length << 8) | UInt64(self.ext_bytes[i])
                if length < 65536:
                    self._reject(WsCloseCode.PROTOCOL_ERROR, events)
                    return
                self.frame_remaining = length
                if not self._check_sizes(length, events):
                    return
                if self.frame_masked:
                    self.mask_bytes_read = 0
                    self.phase = _PHASE_MASK
                else:
                    self._enter_payload_or_finish(events)
            return

        if self.phase == _PHASE_MASK:
            self.mask_key[Int(self.mask_bytes_read)] = byte
            self.mask_bytes_read += 1
            if self.mask_bytes_read == 4:
                self.mask_offset = 0
                self._enter_payload_or_finish(events)
            return

        if self.phase == _PHASE_PAYLOAD:
            var plain = byte
            if self.frame_masked:
                plain = byte ^ self.mask_key[Int(self.mask_offset)]
                self.mask_offset = (self.mask_offset + 1) & UInt8(3)
            self.frame_remaining -= 1
            if self.frame_is_ctrl:
                self.control_buf.append(plain)
            else:
                self.message_buf.append(plain)
                self.msg_bytes_accum += 1
                if self.msg_opcode == WsOpcode.TEXT:
                    if not self._feed_utf8(plain):
                        self._reject(WsCloseCode.INVALID_PAYLOAD, events)
                        return
            if self.frame_remaining == 0:
                self._finish_frame(events)
            return

    def feed(mut self, bytes: Span[UInt8, _]) -> List[WsEvent]:
        var events = List[WsEvent]()
        if self.phase == _PHASE_REJECTED:
            return events^
        for byte in bytes:
            if self.phase == _PHASE_REJECTED:
                break
            self._feed_byte(byte, events)
        return events^

    def eof(mut self) -> List[WsEvent]:
        var events = List[WsEvent]()
        if self.phase == _PHASE_REJECTED:
            return events^
        if self.phase != _PHASE_HEADER0 or self.msg_opcode != 0:
            self._reject(UInt16(1006), events)
        return events^


def encode_ws_frame(
    opcode: UInt8,
    payload: Span[UInt8, _],
    masked: Bool,
    mask: UInt32 = 0,
    fin: Bool = True,
) -> List[UInt8]:
    var out = List[UInt8]()
    var b0 = opcode
    if fin:
        b0 |= UInt8(0x80)
    out.append(b0)
    var n = len(payload)
    var len_field: UInt8 = 0
    if masked:
        len_field |= UInt8(0x80)
    if n <= 125:
        len_field |= UInt8(n)
        out.append(len_field)
    elif n <= 65535:
        len_field |= UInt8(126)
        out.append(len_field)
        out.append(UInt8((n >> 8) & 0xFF))
        out.append(UInt8(n & 0xFF))
    else:
        len_field |= UInt8(127)
        out.append(len_field)
        var len64 = UInt64(n)
        for shift in range(7, -1, -1):
            out.append(UInt8((len64 >> UInt64(shift * 8)) & 0xFF))
    var key_bytes = List[UInt8](length=4, fill=0)
    if masked:
        for i in range(4):
            key_bytes[i] = UInt8((mask >> UInt32(i * 8)) & 0xFF)
            out.append(key_bytes[i])
    for i in range(n):
        var b = payload[i]
        if masked:
            b = b ^ key_bytes[i & 3]
        out.append(b)
    return out^


def encode_masked_frame(
    opcode: UInt8,
    payload: Span[UInt8, _],
    mask: UInt32,
    fin: Bool = True,
) -> List[UInt8]:
    return encode_ws_frame(opcode, payload, True, mask, fin)


def encode_server_frame(
    opcode: UInt8,
    payload: Span[UInt8, _],
    fin: Bool = True,
) -> List[UInt8]:
    return encode_ws_frame(opcode, payload, False, 0, fin)
