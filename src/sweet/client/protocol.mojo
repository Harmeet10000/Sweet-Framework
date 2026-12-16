# Protocol handler abstractions for the HTTP client roadmap.

from sweet.core.error import Error
from sweet.http.parser import (
    RequestParser,
    COMPLETE,
    NEED_INPUT,
    token,
    valid_field,
    MAX_BODY,
)
from sweet.reactor.outbound import Channel
from sweet.platform.linux import now_ms
from sweet.client.dns import DNSResolver


struct ProtocolFeatures(Copyable):
    var protocol_name: String
    var supports_pipelining: Bool
    var supports_multiplexing: Bool
    var max_concurrent_requests: Int
    var supports_server_push: Bool
    var supports_flow_control: Bool

    def __init__(
        out self,
        protocol_name: String,
        supports_pipelining: Bool = False,
        supports_multiplexing: Bool = False,
        max_concurrent_requests: Int = 1,
        supports_server_push: Bool = False,
        supports_flow_control: Bool = False,
    ):
        self.protocol_name = protocol_name
        self.supports_pipelining = supports_pipelining
        self.supports_multiplexing = supports_multiplexing
        self.max_concurrent_requests = max_concurrent_requests
        self.supports_server_push = supports_server_push
        self.supports_flow_control = supports_flow_control


struct HTTP1Pipeline(Copyable):
    var max_depth: Int
    var queued_paths: List[String]
    var response_order: List[String]

    def __init__(out self, max_depth: Int = 1):
        self.max_depth = max_depth
        self.queued_paths = List[String]()
        self.response_order = List[String]()

    def can_accept(self) -> Bool:
        return len(self.queued_paths) < self.max_depth

    def enqueue(mut self, path: String) -> Bool:
        if not self.can_accept():
            return False
        self.queued_paths.append(path)
        return True

    def complete(mut self, path: String):
        self.response_order.append(path)


struct HTTP2Multiplexer(Copyable):
    var max_streams: Int
    var active_streams: Int
    var goaway_received: Bool

    def __init__(out self, max_streams: Int = 100):
        self.max_streams = max_streams
        self.active_streams = 0
        self.goaway_received = False

    def can_open_stream(self) -> Bool:
        return (
            not self.goaway_received and self.active_streams < self.max_streams
        )

    def open_stream(mut self) -> Bool:
        if not self.can_open_stream():
            return False
        self.active_streams += 1
        return True

    def close_stream(mut self):
        if self.active_streams > 0:
            self.active_streams -= 1

    def receive_goaway(mut self):
        self.goaway_received = True


struct HTTP2FlowControl(Copyable):
    var connection_window: Int
    var stream_window: Int

    def __init__(
        out self, connection_window: Int = 65535, stream_window: Int = 65535
    ):
        self.connection_window = connection_window
        self.stream_window = stream_window

    def can_send(self, bytes: Int) -> Bool:
        return bytes <= self.connection_window and bytes <= self.stream_window

    def consume(mut self, bytes: Int):
        self.connection_window -= bytes
        self.stream_window -= bytes
        if self.connection_window < 0:
            self.connection_window = 0
        if self.stream_window < 0:
            self.stream_window = 0

    def update(mut self, bytes: Int):
        self.connection_window += bytes
        self.stream_window += bytes


struct ProtocolHandler(Copyable):
    var features: ProtocolFeatures
    var pipeline: HTTP1Pipeline
    var multiplexer: HTTP2Multiplexer
    var flow_control: HTTP2FlowControl

    def __init__(out self, features: ProtocolFeatures):
        self.features = features.copy()
        self.pipeline = HTTP1Pipeline(features.max_concurrent_requests)
        self.multiplexer = HTTP2Multiplexer(features.max_concurrent_requests)
        self.flow_control = HTTP2FlowControl()


def create_http1_handler(max_pipeline_depth: Int = 1) -> ProtocolHandler:
    return ProtocolHandler(
        ProtocolFeatures(
            "HTTP/1.1",
            max_pipeline_depth > 1,
            False,
            max_pipeline_depth,
            False,
            False,
        )
    )


def create_http2_handler(max_streams: Int = 100) -> ProtocolHandler:
    return ProtocolHandler(
        ProtocolFeatures("HTTP/2", False, True, max_streams, True, True)
    )


@fieldwise_init
struct Target(Movable):
    var host: String
    var port: Int
    var authority: String
    var path: String


def parse_target(url: String) raises Error -> Target:
    if not url.startswith("http://"):
        raise Error(
            "SW302 unsupported_capability client.scheme on linux-64. Only"
            " explicit http:// is enabled"
        )
    if url.byte_length() > 8192 or "#" in url:
        raise Error("Invalid request URL")
    for c in url.as_bytes():
        if c <= 32 or c >= 127 or c == 92:
            raise Error("Invalid URL character")
    var scheme = url.split("://", maxsplit=1)
    var resource = scheme[1].split("?", maxsplit=1)
    var parts = resource[0].split("/", maxsplit=1)
    var authority = String(parts[0])
    var path = String("/")
    if len(parts) == 2:
        path += String(parts[1])
    if len(resource) == 2:
        path += "?" + String(resource[1])
    var pair = authority.split(":", maxsplit=1)
    var host = String(pair[0]).lower()
    if host == "" or "@" in authority or host.byte_length() > 253:
        raise Error("Invalid HTTP authority")
    var port = 80
    if len(pair) == 2:
        port = 0
        for c in pair[1].as_bytes():
            if c < 48 or c > 57:
                raise Error("Invalid port")
            port = port * 10 + Int(c) - 48
            if port > 65535:
                raise Error("Invalid port")
        if port == 0:
            raise Error("Invalid port")
    return Target(host, port, authority, path)


def exchange(
    mut dns: DNSResolver,
    method: String,
    url: String,
    headers: Dict[String, String],
    body: String,
    deadline: Int,
    connect_ms: Int,
) raises Error -> RequestParser:
    var target = parse_target(url)
    if (
        not token(method)
        or len(headers) > 97
        or method.byte_length() > 64
        or method == "CONNECT"
    ):
        raise Error("Invalid HTTP method or header count")
    if body.byte_length() > MAX_BODY:
        raise Error("Request exceeds body budget")
    var wire = (
        method + " " + target.path + " HTTP/1.1\r\nHost: " + target.authority
    )
    wire += (
        "\r\nConnection: close\r\nContent-Length: "
        + String(body.byte_length())
        + "\r\n"
    )
    var names = Dict[String, Bool]()
    for entry in headers.items():
        if (
            wire.byte_length()
            + entry.key.byte_length()
            + entry.value.byte_length()
            + 6
            > 8192
        ):
            raise Error("Request header budget exceeded")
        var key = entry.key.lower()
        if (
            key in names
            or not token(entry.key)
            or not valid_field(entry.value)
            or key == "connection"
            or key == "host"
            or key == "transfer-encoding"
            or key == "content-length"
            or key == "upgrade"
            or key == "expect"
            or key == "trailer"
        ):
            raise Error("Invalid or transport-owned HTTP field")
        names[key] = True
        wire += entry.key + ": " + entry.value + "\r\n"
    wire += "\r\n"
    var addresses = dns.resolve_until(target.host, deadline)
    if len(addresses) == 0:
        raise Error("No IPv4 answer")
    var channel = Channel(
        addresses[0], target.port, min(deadline, now_ms() + connect_ms)
    )
    channel.write(wire.as_bytes(), deadline)
    channel.write(body.as_bytes(), deadline)
    var parser = RequestParser(MAX_BODY, method)
    var buf = List[UInt8](length=8192, fill=0)
    while parser.status == NEED_INPUT:
        var n = channel.read(buf, deadline)
        if n == 0:
            parser.eof()
            break
        var step = parser.consume(Span(buf)[:n])
        if step.consumed != n:
            raise Error("Unsolicited bytes after response")
    if parser.status != COMPLETE:
        raise Error("HTTP response framing failed " + String(parser.status))
    return parser^


def redirect_headers(mut headers: Dict[String, String], cross_origin: Bool,
                     source_https: Bool, target_https: Bool) -> Int:
    if source_https and not target_https:
        return 320
    if cross_origin:
        var remove = List[String]()
        for entry in headers.items():
            var name = entry.key.lower()
            if name == "authorization" or name == "cookie" or name == "proxy-authorization":
                remove.append(entry.key.copy())
        for key in remove:
            _ = headers.pop(key, String())
    return 0


struct ResponseFraming(Movable):
    """Incremental H1 head decoder. Stop exactly at the body boundary."""
    var method: String
    var status: Int
    var error: Int
    var complete: Bool
    var header_bytes: Int
    var fields: Int
    var interim: Int
    var body_length: Int
    var chunked: Bool
    var cr: Bool
    var line: List[UInt8]

    def __init__(out self, var method: String = "GET"):
        self.method = method^
        self.status = 0
        self.error = 0
        self.complete = False
        self.header_bytes = 0
        self.fields = 0
        self.interim = 0
        self.body_length = -1
        self.chunked = False
        self.cr = False
        self.line = []

    def _line(mut self, text: String) -> Int:
        if self.status == 0:
            var parts = text.split(" ", maxsplit=2)
            if len(parts) != 3 or String(parts[0]) != "HTTP/1.1" or parts[1].byte_length() != 3:
                return 316
            for c in parts[1].as_bytes():
                if c < 48 or c > 57:
                    return 316
                self.status = self.status * 10 + Int(c) - 48
            if not 100 <= self.status <= 599 or self.status == 101:
                return 316
            return 0
        if text == "":
            if self.status < 200:
                self.interim += 1
                if self.interim > 4 or self.body_length >= 0 or self.chunked:
                    return 316
                self.status = 0
                return 0
            if self.method == "CONNECT":
                if not 200 <= self.status < 300 or self.body_length >= 0 or self.chunked:
                    return 324
                self.body_length = 0
            elif self.method == "HEAD" or self.status == 204 or self.status == 304:
                self.body_length = 0
                self.chunked = False
            elif self.body_length > 16777216:
                return 318
            self.complete = True
            return 0
        self.fields += 1
        var pair = text.split(":", maxsplit=1)
        if self.fields > 128 or len(pair) != 2 or not token(String(pair[0])):
            return 316
        var name = String(pair[0]).lower()
        var value = String(pair[1].strip())
        if name == "content-length":
            if self.chunked or self.body_length >= 0 or value == "":
                return 316
            self.body_length = 0
            for c in value.as_bytes():
                if c < 48 or c > 57:
                    return 316
                # Saturate above the cap so even huge HEAD metadata stays safe.
                self.body_length = min(16777217, self.body_length * 10 + Int(c) - 48)
        elif name == "transfer-encoding":
            if self.chunked or self.body_length >= 0 or value.lower() != "chunked":
                return 316
            self.chunked = True
        return 0

    def feed(mut self, data: Span[UInt8, _], eof: Bool = False) -> Int:
        var used = 0
        for byte in data:
            if self.error != 0 or self.complete:
                break
            used += 1
            self.header_bytes += 1
            if self.header_bytes > 16384:
                self.error = 316
            elif self.cr:
                self.cr = False
                if byte != 10:
                    self.error = 316
                    break
                try:
                    var text = String(from_utf8=self.line)
                    self.line.clear()
                    self.error = self._line(text)
                except:
                    self.error = 316
            elif byte == 13:
                self.cr = True
            elif (byte < 32 and byte != 9) or byte > 126:
                self.error = 316
            else:
                self.line.append(byte)
        if eof and not self.complete and self.error == 0:
            self.error = 316
        if self.method == "CONNECT" and (used < len(data) or self.error != 0):
            self.error = 324
            self.complete = False
        return used
