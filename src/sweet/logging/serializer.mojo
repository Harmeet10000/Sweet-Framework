# Log serializer and sensitive field masking.


struct FieldSerializer(Copyable):
    var field_name: String
    var replacement_prefix: String
    var preserve_suffix: Int

    def __init__(
        out self,
        field_name: String,
        replacement_prefix: String,
        preserve_suffix: Int = 0,
    ):
        self.field_name = field_name
        self.replacement_prefix = replacement_prefix
        self.preserve_suffix = preserve_suffix

    def serialize(self, value: String) -> String:
        if (
            self.preserve_suffix <= 0
            or value.byte_length() <= self.preserve_suffix
        ):
            return self.replacement_prefix
        return self.replacement_prefix


struct LogSerializer(Copyable):
    var serializers: List[FieldSerializer]

    def __init__(out self):
        self.serializers = List[FieldSerializer]()

    def register_serializer(mut self, serializer: FieldSerializer):
        self.serializers.append(serializer.copy())

    def register_builtin_sensitive_serializers(mut self):
        self.register_serializer(FieldSerializer("password", "[REDACTED]"))
        self.register_serializer(FieldSerializer("token", "tok_***", 4))
        self.register_serializer(
            FieldSerializer("credit_card", "****-****-****-", 4)
        )

    def serialize_field(self, key: String, value: String) -> String:
        for i in range(len(self.serializers)):
            if self.serializers[i].field_name == key:
                return self.serializers[i].serialize(value)
        return value

    def apply(mut self, fields: Dict[String, String]) -> Dict[String, String]:
        var result = Dict[String, String]()
        for item in fields.items():
            result[item.key] = self.serialize_field(item.key, item.value)
        return result^


def utf8_end(value: String, limit: Int) -> Int:
    var n = min(max(0, limit), value.byte_length())
    while (
        n > 0 and n < value.byte_length() and (value.as_bytes()[n] & 192) == 128
    ):
        n -= 1
    return n


def truncate_utf8(value: String, limit: Int) raises -> String:
    return String(from_utf8=value.as_bytes()[: utf8_end(value, limit)])


def escape_bytes(data: List[UInt8]) raises -> String:
    """JSON string contents. Use the same visible control escapes on TTY."""
    var result = List[UInt8]()
    var i = 0
    var digits = String("0123456789abcdef")
    while i < len(data):
        if i + 32 <= len(data):
            var v: SIMD[DType.uint8, 32] = (
                data.unsafe_ptr().unsafe_offset(i).unsafe_load[width=32]()
            )
            if not ((v.lt(32) | v.eq(34) | v.eq(92) | v.ge(127)).reduce_or()):
                result.extend(data[i : i + 32])
                i += 32
                continue
        var c = Int(data[i])
        var start = i
        i += 1
        if c >= 128:
            var count = 1 if c < 224 else (2 if c < 240 else 3)
            var valid = 194 <= c <= 244
            c &= 63 >> count
            for _ in range(count):
                if not valid or i >= len(data) or data[i] & 192 != 128:
                    valid = False
                    break
                c = (c << 6) | Int(data[i] & 63)
                i += 1
            if (
                not valid
                or (count == 2 and c < 2048)
                or (count == 3 and c < 65536)
                or 55296 <= c <= 57343
                or c > 1114111
            ):
                result.extend(String("\\ufffd").as_bytes())
                continue
        if (
            c < 32
            or 127 <= c <= 159
            or 0x2028 <= c <= 0x202E
            or 0x2066 <= c <= 0x2069
            or c == 0x61C
            or 0x200E <= c <= 0x200F
        ):
            result.extend(String("\\u").as_bytes())
            for k in range(4):
                result.append(digits.as_bytes()[(c >> (12 - 4 * k)) & 15])
        else:
            if c == 34 or c == 92:
                result.append(92)
            for j in range(start, i):
                result.append(data[j])
    return String(from_utf8=result)


def escape_json(value: String) raises -> String:
    var data = List[UInt8]()
    data.extend(value.as_bytes())
    return escape_bytes(data)


def append_le(mut buf: List[UInt8], value: UInt64, width: Int):
    for i in range(width):
        buf.append(UInt8(value >> UInt64(8 * i)))


def crc32c(data: List[UInt8]) -> UInt32:
    var crc = UInt32(0xFFFFFFFF)
    for byte in data:
        crc ^= UInt32(byte)
        for _ in range(8):
            crc = (crc >> 1) ^ (UInt32(0x82F63B78) if crc & 1 else UInt32(0))
    return ~crc


def sweetbin_chunk(kind: Int, payload: List[UInt8]) raises -> List[UInt8]:
    if kind < 1 or kind > 4 or len(payload) > 1048576:
        raise Error("invalid SweetBin chunk")
    var buf = List[UInt8]()
    append_le(buf, UInt64(kind), 4)
    append_le(buf, UInt64(len(payload)), 4)
    buf.extend(payload[:])
    var checksum = crc32c(buf)
    append_le(buf, UInt64(checksum), 4)
    return buf^


def sweetbin_header(
    boot: UInt64, sites: List[UInt8], contexts: List[UInt8]
) raises -> List[UInt8]:
    var buf = List[UInt8]()
    append_le(buf, 0x000000024E425753, 8)
    append_le(buf, boot, 8)
    buf.extend(sweetbin_chunk(1, sites))
    buf.extend(sweetbin_chunk(2, contexts))
    return buf^
