"""Transport-neutral WebSocket state. Advance output only by bytes actually sent."""
from sweet.http.parser import (
    RequestParser,
    COMPLETE,
    NEED_INPUT,
    UNSUPPORTED,
    HEADERS,
)
from sweet.websocket.handshake import WsHandshakePolicy, validate_h1_upgrade
from sweet.websocket.frame import (
    WsFrameCodec,
    WsOpcode,
    WsEvent,
    WS_EVENT_MESSAGE,
    WS_EVENT_PING,
    WS_EVENT_CLOSE,
    WS_EVENT_ERROR,
    encode_server_frame,
)


struct WsConnection(Movable):
    var parser: RequestParser
    var codec: WsFrameCodec
    var upgraded: Bool
    var closing: Bool
    var queue: List[List[UInt8]]
    var sent: Int
    var pending: Int
    var cap: Int
    var drop_oldest: Bool

    def __init__(out self, cap: Int = 11_000_000, drop_oldest: Bool = False):
        self.parser = RequestParser()
        self.codec = WsFrameCodec()
        self.upgraded = False
        self.closing = False
        self.queue = []
        self.sent = 0
        self.pending = 0
        self.cap = cap
        self.drop_oldest = drop_oldest

    def want_write(self) -> Bool:
        return len(self.queue) > 0

    def advance(mut self, count: Int):
        self.sent += count
        self.pending -= count
        if self.sent == len(self.queue[0]):
            _ = self.queue.pop(0)
            self.sent = 0

    def enqueue(mut self, var wire: List[UInt8]):
        if self.closing:
            return
        while self.pending + len(wire) > self.cap:
            # Never tear a partial frame or discard handshake/control bytes.
            var i = Int(self.sent > 0)
            while (
                i < len(self.queue)
                and self.queue[i][0] != 0x81
                and self.queue[i][0] != 0x82
            ):
                i += 1
            if not self.drop_oldest or i == len(self.queue):
                self.closing = True
                self.queue.clear()
                self.pending = 0
                self.sent = 0
                return
            self.pending -= len(self.queue[i])
            _ = self.queue.pop(i)
        self.pending += len(wire)
        self.queue.append(wire^)

    def reject(mut self, status: Int):
        var reason = "403 Forbidden" if status == 403 else "400 Bad Request"
        var response = (
            String("HTTP/1.1 ")
            + reason
            + "\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
        )
        self.enqueue(List[UInt8](response.as_bytes()))
        self.closing = True

    def feed(
        mut self, mut buf: List[UInt8], policy: WsHandshakePolicy
    ) -> List[WsEvent]:
        var pos = 0
        while not self.upgraded and not self.closing and pos < len(buf):
            var before = len(self.parser.request.headers)
            self.parser.feed(buf[pos])
            pos += 1
            # Ordinary HTTP rejects Upgrade. Resume only on its first insertion.
            if (
                self.parser.status == UNSUPPORTED
                and len(self.parser.request.headers) > before
                and "upgrade" in self.parser.request.headers
                and "expect" not in self.parser.request.headers
                and "transfer-encoding" not in self.parser.request.headers
            ):
                self.parser.status = NEED_INPUT
            if (
                self.parser.status == NEED_INPUT
                and self.parser.stage <= HEADERS
            ):
                continue
            if (
                self.parser.status != COMPLETE
                and self.parser.status != NEED_INPUT
            ):
                self.reject(400)
                break
            var decision = validate_h1_upgrade(
                self.parser.request.method, self.parser.request.headers, policy
            )
            if not decision.accepted() or self.parser.status != COMPLETE:
                self.reject(decision.status)
                break
            var response = (
                String(
                    "HTTP/1.1 101 Switching Protocols\r\nUpgrade:"
                    " websocket\r\nConnection:"
                    " Upgrade\r\nSec-WebSocket-Accept: "
                )
                + decision.accept
                + "\r\n\r\n"
            )
            self.enqueue(List[UInt8](response.as_bytes()))
            self.upgraded = True

        var messages = List[WsEvent]()
        if self.upgraded and not self.closing:
            var events = self.codec.feed(Span(buf)[pos:])
            for k in range(len(events)):
                ref event = events[k]
                if self.closing:
                    break
                if event.kind == WS_EVENT_MESSAGE:
                    self.enqueue(
                        encode_server_frame(event.opcode, Span(event.payload))
                    )
                    messages.append(
                        WsEvent(event.kind, event.opcode, event.payload.copy())
                    )
                elif event.kind == WS_EVENT_PING:
                    self.enqueue(
                        encode_server_frame(WsOpcode.PONG, Span(event.payload))
                    )
                elif (
                    event.kind == WS_EVENT_CLOSE or event.kind == WS_EVENT_ERROR
                ):
                    var body = List[UInt8]()
                    if event.close_code:
                        body.append(UInt8(event.close_code >> 8))
                        body.append(UInt8(event.close_code & 255))
                        body.extend(Span(event.payload))
                    self.enqueue(
                        encode_server_frame(WsOpcode.CLOSE, Span(body))
                    )
                    self.closing = True
        buf.clear()
        return messages^
