"""Incremental HTTP/1.1 framing. An empty response_method selects request mode."""
from sweet.http.request import HttpRequest

comptime NEED_INPUT = 0
comptime COMPLETE = 1
comptime MALFORMED = 400
comptime TOO_LARGE = 413
comptime UNSUPPORTED = 501
comptime MAX_HEAD = 8192
comptime MAX_BODY = 10 * 1024 * 1024
comptime MAX_PATH = 2048
comptime MAX_QUERY = 4096
comptime FIRST = 0
comptime HEADERS = 1
comptime FIXED = 2
comptime CHUNK_SIZE = 3
comptime CHUNK_DATA = 4
comptime CHUNK_END = 5
comptime TRAILERS = 6
comptime UNTIL_EOF = 7


def token_byte(c: Int) -> Bool:
    return (
        48 <= c <= 57
        or 65 <= c <= 90
        or 97 <= c <= 122
        or (33 <= c <= 126 and String(chr(c)) in "!#$%&'*+-.^_`|~")
    )


def token(text: String) -> Bool:
    for byte in text.as_bytes():
        if not token_byte(Int(byte)):
            return False
    return text.byte_length() > 0


def valid_field(value: String) -> Bool:
    for c in value.as_bytes():
        if (c < 32 and c != 9) or c == 127:
            return False
    return True


def extensions(text: String, start: Int) -> Bool:
    # Consume complete extension names and token or quoted values, including
    # escaped delimiters. Never interpret extension data as header fields.
    var b = text.as_bytes()
    var i = start
    var n = len(b)
    while i < n:
        while i < n and (b[i] == 32 or b[i] == 9):
            i += 1
        if i == n or b[i] != 59:
            return False
        i += 1
        while i < n and (b[i] == 32 or b[i] == 9):
            i += 1
        var first = i
        while i < n and token_byte(Int(b[i])):
            i += 1
        if first == i:
            return False
        var after = i
        while i < n and (b[i] == 32 or b[i] == 9):
            i += 1
        if i == n or b[i] != 61:
            i = after
            continue
        i += 1
        while i < n and (b[i] == 32 or b[i] == 9):
            i += 1
        if i < n and b[i] == 34:
            i += 1
            while i < n and b[i] != 34:
                if b[i] == 92:
                    i += 1
                i += 1
            if i >= n:
                return False
            i += 1
        else:
            first = i
            while i < n and token_byte(Int(b[i])):
                i += 1
            if i == first:
                return False
    return True


@fieldwise_init
struct ParseStep(Copyable):
    var consumed: Int
    var status: Int


struct RequestParser(Movable):
    var request: HttpRequest
    var line: List[UInt8]
    var response_method: String
    var code: Int
    var interim: Int
    var persistent: Bool
    var limit: Int
    var header_bytes: Int
    var cr: Bool
    var stage: Int
    var remaining: Int
    var status: Int
    var overhead: Int
    var consumed: Int

    def __init__(out self, limit: Int = MAX_BODY, response_method: String = ""):
        self.request = HttpRequest()
        self.line = List[UInt8]()
        self.limit = limit
        self.response_method = response_method
        self.code = 0
        self.interim = 0
        self.header_bytes = 0
        self.persistent = False
        self.cr = False
        self.stage = FIRST
        self.remaining = 0
        self.status = NEED_INPUT if 0 <= limit <= 2147483647 else TOO_LARGE
        self.overhead = 0
        self.consumed = 0

    def finish(mut self):
        self.status = COMPLETE
        self.persistent = self.response_method == ""
        var connection = self.request.headers.get("connection")
        if connection is not None:
            for option in connection.value().split(","):
                if String(option.strip()).lower() == "close":
                    self.persistent = False

    def size(mut self, text: String, base: Int):
        if text.byte_length() == 0:
            self.status = MALFORMED
            return
        var n = 0
        var digits = 0
        for byte in text.as_bytes():
            if base == 16 and (byte == 59 or byte == 32 or byte == 9):
                if digits == 0 or not extensions(text, digits):
                    self.status = MALFORMED
                break
            digits += 1
            var digit = Int(byte) - 48
            if base == 16 and 65 <= Int(byte) <= 70:
                digit = Int(byte) - 55
            elif base == 16 and 97 <= Int(byte) <= 102:
                digit = Int(byte) - 87
            elif digit < 0 or digit > 9:
                self.status = MALFORMED
                return
            n = n * base + digit
            if n > self.limit - len(self.request.body):
                self.status = TOO_LARGE
                return
        self.remaining = n

    def start_line(mut self, text: String):
        if self.response_method != "":
            var status = text.split(" ", maxsplit=2)
            if (
                len(status) != 3
                or String(status[0]) != "HTTP/1.1"
                or status[1].byte_length() != 3
            ):
                self.status = MALFORMED
                return
            for c in status[1].as_bytes():
                if c < 48 or c > 57:
                    self.status = MALFORMED
                    return
                self.code = self.code * 10 + Int(c) - 48
            if self.code < 100 or self.code > 599:
                self.status = MALFORMED
            elif self.code == 101 or (
                self.response_method == "CONNECT" and 200 <= self.code < 300
            ):
                self.status = UNSUPPORTED
        else:
            var parts = text.split(" ", maxsplit=2)
            if (
                len(parts) != 3
                or String(parts[2]) != "HTTP/1.1"
                or not token(String(parts[0]))
                or not parts[1].startswith("/")
                or "#" in String(parts[1])
                or "\t" in text
            ):
                self.status = MALFORMED
                return
            var target = parts[1].split("?", maxsplit=1)
            if target[0].byte_length() > MAX_PATH or (
                len(target) == 2 and target[1].byte_length() > MAX_QUERY
            ):
                self.status = 414
                return
            self.request.method = String(parts[0])
            self.request.path = String(target[0])
            if len(target) == 2:
                self.request.query = String(target[1])
        self.stage = HEADERS

    def end_headers(mut self):
        var chunked = "transfer-encoding" in self.request.headers
        var fixed = "content-length" in self.request.headers
        if chunked and fixed:
            self.status = MALFORMED
        elif self.code == 0 and "host" not in self.request.headers:
            self.status = MALFORMED
        elif self.code != 0 and (self.code < 200 or self.code == 204):
            if chunked or fixed:
                self.status = MALFORMED
            elif self.code == 204:
                self.finish()
            else:
                self.interim += 1
                if self.interim > 8:
                    self.status = TOO_LARGE
                    return
                self.code = 0
                self.request.headers.clear()
                self.stage = FIRST
        elif self.response_method == "HEAD" or self.code == 304:
            self.finish()
        elif chunked:
            self.stage = CHUNK_SIZE
        elif fixed and self.remaining > 0:
            self.stage = FIXED
        elif self.code != 0 and not fixed:
            self.stage = UNTIL_EOF
        else:
            self.finish()

    def field(mut self, text: String):
        var kv = text.split(":", maxsplit=1)
        if (
            len(kv) != 2
            or not token(String(kv[0]))
            or len(self.request.headers) + len(self.request.trailers) >= 100
        ):
            self.status = MALFORMED
            return
        var name = String(kv[0]).lower()
        var value = String(kv[1].strip())
        if name in self.request.headers or name in self.request.trailers:
            self.status = MALFORMED
            return
        if self.stage == TRAILERS:
            # Trailers stay separate and cannot change routing or framing.
            if (
                name == "host"
                or name == "content-length"
                or name == "transfer-encoding"
                or name == "connection"
                or name == "trailer"
                or name == "upgrade"
                or name == "authorization"
                or name == "cookie"
                or name == "expect"
                or name == "te"
                or name.startswith("content-")
            ):
                self.status = MALFORMED
                return
            self.request.trailers[name] = value
            return
        if name == "host" and (
            value == "" or " " in value or "\t" in value or "," in value
        ):
            self.status = MALFORMED
        elif name == "content-length":
            if self.response_method == "HEAD" or self.code == 304:
                if value == "":
                    self.status = MALFORMED
                for c in value.as_bytes():
                    if c < 48 or c > 57:
                        self.status = MALFORMED
            else:
                self.size(value, 10)
        elif name == "transfer-encoding" and value.lower() != "chunked":
            self.status = UNSUPPORTED
        elif name == "expect" or name == "upgrade":
            self.status = UNSUPPORTED
        self.request.headers[name] = value

    def on_line(mut self, text: String):
        if self.stage == FIRST:
            self.start_line(text)
        elif self.stage == HEADERS or self.stage == TRAILERS:
            if text != "":
                self.field(text)
            elif self.stage == TRAILERS:
                self.finish()
            else:
                self.end_headers()
        elif self.stage == CHUNK_SIZE:
            self.size(text, 16)
            self.stage = TRAILERS if self.remaining == 0 else CHUNK_DATA
        elif text != "":
            self.status = MALFORMED
        else:
            self.stage = CHUNK_SIZE

    def feed(mut self, byte: UInt8):
        if self.status != NEED_INPUT:
            return
        self.consumed += 1
        if self.stage == UNTIL_EOF:
            if len(self.request.body) == self.limit:
                self.status = TOO_LARGE
            else:
                self.request.body.append(byte)
            return
        if self.stage == FIXED or self.stage == CHUNK_DATA:
            self.request.body.append(byte)
            self.remaining -= 1
            if self.remaining == 0:
                if self.stage == FIXED:
                    self.finish()
                else:
                    self.stage = CHUNK_END
            return
        self.overhead += 1
        if self.stage == HEADERS or self.stage == TRAILERS:
            self.header_bytes += 1
        if self.header_bytes > MAX_HEAD:
            self.status = 431
        elif self.overhead > 65536 or len(self.line) > MAX_HEAD:
            self.status = TOO_LARGE
        elif self.cr:
            self.cr = False
            if byte != 10:
                self.status = MALFORMED
                return
            try:
                var line = String(from_utf8=self.line)
                self.line.clear()
                self.on_line(line)
            except:
                self.status = MALFORMED
        elif byte == 13:
            self.cr = True
        elif (byte < 32 and byte != 9) or byte > 126:
            self.status = MALFORMED
        else:
            self.line.append(byte)

    def consume(mut self, chunk: Span[UInt8, _]) -> ParseStep:
        var start = self.consumed
        for byte in chunk:
            if self.status != NEED_INPUT:
                break
            self.feed(byte)
        return ParseStep(self.consumed - start, self.status)

    def eof(mut self):
        if self.stage == UNTIL_EOF and self.status == NEED_INPUT:
            self.finish()
        elif self.status == NEED_INPUT:
            self.status = MALFORMED
