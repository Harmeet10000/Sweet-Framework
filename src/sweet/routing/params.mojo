def _hex(c: Int) raises -> Int:
    if 48 <= c <= 57:
        return c - 48
    if 97 <= (c | 32) <= 102:
        return (c | 32) - 87
    raise Error("invalid escape")


def segments(path: String) raises -> List[String]:
    if not path.startswith("/"):
        raise Error("expected absolute path")
    var parts = List[String]()
    for raw in path.split("/"):
        var data = List[UInt8]()
        var b = raw.as_bytes()
        var i = 0
        while i < len(b):
            var c = Int(b[i])
            i += 1
            if c == 37:
                if i + 2 > len(b):
                    raise Error("short escape")
                c = 16 * _hex(Int(b[i])) + _hex(Int(b[i + 1]))
                i += 2
            if c == 0 or c == 47 or c == 92:
                raise Error("unsafe path")
            data.append(UInt8(c))
        parts.append(String(from_utf8=data))
    return parts^
