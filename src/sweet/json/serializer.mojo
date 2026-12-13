"""Bounded UTF-8 JSON syntax reader. Callers choose typed projections."""


def quoted_size(value: String, budget: Int) raises -> Int:
    var size = 2 + value.byte_length()
    if size > budget:
        raise Error("JSON byte budget")
    for c in value.as_bytes():
        if c < 32:
            size += 5
        elif c == 34 or c == 92:
            size += 1
        if size > budget:
            raise Error("JSON escape budget")
    return size


def quote(value: String, budget: Int = 1048576) raises -> String:
    _ = quoted_size(value, budget)
    var result = String('"')
    comptime HEX = "0123456789abcdef"
    for c in value.codepoints():
        var n = Int(c)
        if n == 34 or n == 92:
            result += "\\" + String(c)
        elif n < 32:
            result += (
                "\\u00"
                + String(chr(Int(HEX.as_bytes()[n // 16])))
                + String(chr(Int(HEX.as_bytes()[n % 16])))
            )
        else:
            result += String(c)
    return result + '"'


struct Reader[origin: Origin[mut=False]]:
    var text: StringSpan[Self.origin]
    var pos: Int
    var nodes: Int

    def __init__(out self, text: StringSpan[Self.origin]) raises:
        if text.byte_length() > 1048576:
            raise Error("JSON byte budget")
        self.text = text
        self.pos = 0
        self.nodes = 0

    def peek(self) -> Int:
        if self.pos == self.text.byte_length():
            return -1
        return Int(self.text.as_bytes()[self.pos])

    def skip(mut self):
        while (
            self.peek() == 32
            or self.peek() == 10
            or self.peek() == 13
            or self.peek() == 9
        ):
            self.pos += 1

    def take(mut self, c: Int) -> Bool:
        if self.peek() == c:
            self.pos += 1
            return True
        return False

    def expect(mut self, c: Int) raises:
        if not self.take(c):
            raise Error("unexpected JSON token at " + String(self.pos))

    def hex4(mut self) raises -> Int:
        var n = 0
        for _ in range(4):
            var b = self.peek()
            if 48 <= b <= 57:
                n = n * 16 + b - 48
            elif 65 <= b <= 70:
                n = n * 16 + b - 55
            elif 97 <= b <= 102:
                n = n * 16 + b - 87
            else:
                raise Error("invalid JSON escape")
            self.pos += 1
        return n

    def string(mut self) raises -> String:
        self.expect(34)
        var out_bytes = List[UInt8]()
        var start = self.pos
        while not self.take(34):
            if self.pos - start >= 65536 or self.peek() < 32:
                raise Error("invalid or oversized string")
            var b = self.peek()
            self.pos += 1
            if b != 92:
                out_bytes.append(UInt8(b))
                continue
            var e = self.peek()
            if e < 0:
                raise Error("unfinished escape")
            self.pos += 1
            if e == 117:
                var cp = self.hex4()
                if 0xD800 <= cp <= 0xDBFF:
                    self.expect(92)
                    self.expect(117)
                    var low = self.hex4()
                    if low < 0xDC00 or low > 0xDFFF:
                        raise Error("invalid low surrogate")
                    cp = 0x10000 + (cp - 0xD800) * 1024 + low - 0xDC00
                elif 0xDC00 <= cp <= 0xDFFF:
                    raise Error("unpaired surrogate")
                var scalar = String(chr(cp))
                for b2 in scalar.as_bytes():
                    out_bytes.append(b2)
            elif e == 92 or e == 34 or e == 47:
                out_bytes.append(UInt8(e))
            elif e == 98 or e == 102 or e == 110 or e == 114 or e == 116:
                out_bytes.append(
                    UInt8(
                        8 if e
                        == 98 else 12 if e
                        == 102 else 10 if e
                        == 110 else 13 if e
                        == 114 else 9
                    )
                )
            else:
                raise Error("unknown escape")
        if self.pos - start > 65537:
            raise Error("oversized string")
        return String(from_utf8=out_bytes)

    def digits(mut self) raises:
        var start = self.pos
        while 48 <= self.peek() <= 57:
            self.pos += 1
        if start == self.pos or self.pos - start > 1024:
            raise Error("invalid digit sequence")

    def unsigned(mut self) raises -> Int:
        self.skip()
        if self.take(48):
            return 0
        var start = self.pos
        self.digits()
        var n = 0
        for i in range(start, self.pos):
            var d = Int(self.text.as_bytes()[i]) - 48
            if n > (9223372036854775807 - d) // 10:
                raise Error("integer overflow")
            n = n * 10 + d
        return n

    def value(mut self, depth: Int = 0) raises:
        self.skip()
        self.nodes += 1
        if self.nodes > 65536 or depth > 64:
            raise Error("JSON complexity limit")
        var b = self.peek()
        if b == 34:
            _ = self.string()
        elif b == 123 or b == 91:
            self.pos += 1
            var keys = Dict[String, Bool]()
            var end = b + 2
            self.skip()
            if self.take(end):
                return
            while True:
                if b == 123:
                    self.skip()
                    var key = self.string()
                    if key in keys:
                        raise Error("duplicate key")
                    keys[key] = True
                    self.skip()
                    self.expect(58)
                self.value(depth + 1)
                self.skip()
                if self.take(end):
                    return
                self.expect(44)
        elif b == 116 or b == 102 or b == 110:
            var literal = (
                "true" if b == 116 else "false" if b == 102 else "null"
            )
            for byte in literal.as_bytes():
                self.expect(Int(byte))
        else:
            _ = self.take(45)
            if not self.take(48):
                self.digits()
            if self.take(46):
                self.digits()
            if self.take(101) or self.take(69):
                if not self.take(43):
                    _ = self.take(45)
                self.digits()

    def finish(mut self) raises:
        self.skip()
        if self.peek() != -1:
            raise Error("trailing data")


def validate_json(text: String) raises:
    var r = Reader[origin_of(text)](StringSpan(text))
    r.value()
    r.finish()


def decode_id(text: String) raises -> Int:
    var r = Reader[origin_of(text)](StringSpan(text))
    r.skip()
    r.expect(123)
    r.skip()
    if r.string() != "id":
        raise Error("expected id")
    r.skip()
    r.expect(58)
    var value = r.unsigned()
    r.skip()
    r.expect(125)
    r.finish()
    return value


struct ObjectWriter(Movable):
    """Append typed members atomically. Reserve the closing brace up front."""

    var data: String
    var keys: Dict[String, Bool]
    var limit: Int

    def __init__(out self, limit: Int = 1048576) raises:
        if limit < 2 or limit > 1048576:
            raise Error("JSON object budget")
        self.data = "{"
        self.keys = Dict[String, Bool]()
        self.limit = limit

    def _append(mut self, key: String, encoded: String) raises:
        var left = (
            self.limit - self.data.byte_length() - encoded.byte_length() - 2
        )
        if len(self.keys):
            left -= 1
        if (
            len(self.keys) >= 65535
            or key in self.keys
            or quoted_size(key, left) > 65538
        ):
            raise Error("Duplicate or excessive JSON member")
        var name = quote(key, left)
        if len(self.keys):
            self.data += ","
        self.keys[key] = True
        self.data += name
        self.data += ":"
        self.data += encoded

    def string(mut self, key: String, value: String) raises:
        var left = self.limit - self.data.byte_length() - 2
        self._append(key, quote(value, min(65538, left)))

    def integer(mut self, key: String, value: Int) raises:
        self._append(key, String(value))

    def boolean(mut self, key: String, value: Bool) raises:
        self._append(key, "true" if value else "false")

    def finish(deinit self) -> String:
        return self.data + "}"
