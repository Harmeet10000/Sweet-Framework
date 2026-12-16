"""Canonical schema nodes, field metadata and width-bucketed presence bitsets.

Every validation decision lowers from a `SchemaNode` plus `FieldSpec` metadata.
Presence is tracked in a width-bucketed bitset (`BitSet64` for `N <= 64`,
`BitSet256` for `N <= 256`) so a field ordinal never shifts a `UInt64` by 64.
"""

from std.collections import Optional, List
from std.bit import pop_count
from std.utils import Variant


struct SchemaKind:
    comptime Bool = 0
    comptime Int = 1
    comptime Float = 2
    comptime String = 3
    comptime Decimal = 4
    comptime Object = 5


@fieldwise_init
struct SchemaNode(ImplicitlyCopyable, Movable):
    """A frozen constraint record. `max_length < 0` means unbounded."""

    var kind: Int
    var min_length: Int
    var max_length: Int
    var ge: Int
    var le: Int
    var has_ge: Bool
    var has_le: Bool
    var multiple_of_coef: Int128
    var multiple_of_scale: Int8
    var has_multiple_of: Bool
    var max_digits: Int
    var decimal_places: Int
    var has_decimal_places: Bool

    def __init__(out self, kind: Int):
        self.kind = kind
        self.min_length = 0
        self.max_length = -1
        self.ge = 0
        self.le = 0
        self.has_ge = False
        self.has_le = False
        self.multiple_of_coef = 0
        self.multiple_of_scale = 0
        self.has_multiple_of = False
        self.max_digits = 38
        self.decimal_places = 0
        self.has_decimal_places = False

    @staticmethod
    def boolean() -> SchemaNode:
        return SchemaNode(SchemaKind.Bool)

    @staticmethod
    def integer(
        ge: Int = 0,
        le: Int = 0,
        has_ge: Bool = False,
        has_le: Bool = False,
        multiple_of: Int = 0,
    ) -> SchemaNode:
        var node = SchemaNode(SchemaKind.Int)
        node.ge = ge
        node.le = le
        node.has_ge = has_ge
        node.has_le = has_le
        if multiple_of != 0:
            node.has_multiple_of = True
            node.multiple_of_coef = Int128(multiple_of)
            node.multiple_of_scale = 0
        return node

    @staticmethod
    def floating(allow_inf_nan: Bool = False) -> SchemaNode:
        var node = SchemaNode(SchemaKind.Float)
        node.has_ge = allow_inf_nan
        return node

    @staticmethod
    def text(min_length: Int = 0, max_length: Int = -1) -> SchemaNode:
        var node = SchemaNode(SchemaKind.String)
        node.min_length = min_length
        node.max_length = max_length
        return node

    @staticmethod
    def decimal(
        max_digits: Int = 38,
        decimal_places: Int = -1,
        multiple_of_coef: Int128 = 0,
        multiple_of_scale: Int8 = 0,
    ) -> SchemaNode:
        var node = SchemaNode(SchemaKind.Decimal)
        node.max_digits = max_digits
        if decimal_places >= 0:
            node.has_decimal_places = True
            node.decimal_places = decimal_places
        if multiple_of_coef != 0:
            node.has_multiple_of = True
            node.multiple_of_coef = multiple_of_coef
            node.multiple_of_scale = multiple_of_scale
        return node

    @staticmethod
    def object() -> SchemaNode:
        return SchemaNode(SchemaKind.Object)


@fieldwise_init
struct FieldSpec(Movable):
    """Wire name, alias choices and the frozen node for one field."""

    var name: String
    var alias: String
    var validation_aliases: List[String]
    var required: Bool
    var nullable: Bool
    var has_default: Bool
    var default_int: Int
    var has_default_string: Bool
    var default_string: String
    var nested: Bool
    var node: SchemaNode

    def __init__(
        out self,
        name: String,
        node: SchemaNode,
        alias: String = "",
        required: Bool = True,
        nullable: Bool = False,
        has_default: Bool = False,
        default_int: Int = 0,
        nested: Bool = False,
    ):
        self.name = name
        self.alias = alias
        self.validation_aliases = List[String]()
        self.required = required
        self.nullable = nullable
        self.has_default = has_default
        self.default_int = default_int
        self.has_default_string = False
        self.default_string = ""
        self.nested = nested
        self.node = node

    def add_validation_alias(mut self, alias: String):
        self.validation_aliases.append(alias)


struct ModelSchema(Movable):
    """A flat model schema plus the knobs that change decode behavior."""

    var fields: List[FieldSpec]
    var populate_by_name: Bool
    var strict: Bool
    var max_errors: Int
    var max_depth: Int
    var allow_nul: Bool
    var check_bidi: Bool
    var extra_forbid: Bool

    def __init__(
        out self,
        populate_by_name: Bool = False,
        strict: Bool = True,
        max_errors: Int = 32,
        max_depth: Int = 32,
        allow_nul: Bool = False,
        check_bidi: Bool = True,
        extra_forbid: Bool = False,
    ):
        self.fields = List[FieldSpec]()
        self.populate_by_name = populate_by_name
        self.strict = strict
        self.max_errors = max_errors
        self.max_depth = max_depth
        self.allow_nul = allow_nul
        self.check_bidi = check_bidi
        self.extra_forbid = extra_forbid

    def add(mut self, var field: FieldSpec):
        self.fields.append(field^)

    def field_count(self) -> Int:
        return len(self.fields)

    def resolve_ordinal(self, raw_key: String) -> Int:
        """Map a wire key (after `\\uXXXX` unescaping) to a dense field ordinal.

        Priority is `validation_alias` (left to right), then `alias`, then the
        declared name when `populate_by_name` is set. Returns -1 when unknown.
        """
        var key = unescape_json_key(raw_key)
        for i in range(len(self.fields)):
            ref field = self.fields[i]
            for j in range(len(field.validation_aliases)):
                if field.validation_aliases[j] == key:
                    return i
            if field.alias.byte_length() > 0:
                if field.alias == key:
                    return i
            elif field.name == key:
                return i
        if self.populate_by_name:
            for i in range(len(self.fields)):
                if self.fields[i].name == key:
                    return i
        return -1


@fieldwise_init
struct BitSet64(ImplicitlyCopyable, Movable):
    """One register of presence bits. Ordinals are masked to `0..63`."""

    var bits: UInt64

    def __init__(out self):
        self.bits = 0

    def test(self, ordinal: Int) -> Bool:
        if ordinal < 0:
            return False
        return ((self.bits >> UInt64(ordinal & 63)) & UInt64(1)) != 0

    def set(mut self, ordinal: Int):
        if ordinal < 0:
            return
        self.bits |= UInt64(1) << UInt64(ordinal & 63)

    def test_and_set(mut self, ordinal: Int) -> Bool:
        """True when the bit was already set (a duplicate hit)."""
        if ordinal < 0:
            return True
        var mask = UInt64(1) << UInt64(ordinal & 63)
        var was_set = (self.bits & mask) != 0
        self.bits |= mask
        return was_set

    def count(self) -> Int:
        return Int(pop_count(self.bits))

    def clear(mut self):
        self.bits = 0


struct BitSet256(Movable):
    """Four registers of presence bits for `65..256` fields."""

    var w0: UInt64
    var w1: UInt64
    var w2: UInt64
    var w3: UInt64

    def __init__(out self):
        self.w0 = 0
        self.w1 = 0
        self.w2 = 0
        self.w3 = 0

    def test(self, ordinal: Int) -> Bool:
        if ordinal < 0 or ordinal >= 256:
            return False
        var word = ordinal >> 6
        var mask = UInt64(1) << UInt64(ordinal & 63)
        if word == 0:
            return (self.w0 & mask) != 0
        if word == 1:
            return (self.w1 & mask) != 0
        if word == 2:
            return (self.w2 & mask) != 0
        return (self.w3 & mask) != 0

    def test_and_set(mut self, ordinal: Int) -> Bool:
        if ordinal < 0 or ordinal >= 256:
            return True
        var word = ordinal >> 6
        var mask = UInt64(1) << UInt64(ordinal & 63)
        var was_set: Bool
        if word == 0:
            was_set = (self.w0 & mask) != 0
            self.w0 |= mask
        elif word == 1:
            was_set = (self.w1 & mask) != 0
            self.w1 |= mask
        elif word == 2:
            was_set = (self.w2 & mask) != 0
            self.w2 |= mask
        else:
            was_set = (self.w3 & mask) != 0
            self.w3 |= mask
        return was_set

    def count(self) -> Int:
        return (
            Int(pop_count(self.w0))
            + Int(pop_count(self.w1))
            + Int(pop_count(self.w2))
            + Int(pop_count(self.w3))
        )

    def clear(mut self):
        self.w0 = 0
        self.w1 = 0
        self.w2 = 0
        self.w3 = 0


struct FieldBits(Movable):
    """Width-bucketed presence set selected from the field count."""

    comptime _Storage = Variant[BitSet64, BitSet256]
    var _storage: Self._Storage
    var width: Int

    def __init__(out self, field_count: Int):
        self.width = field_count
        if field_count <= 64:
            self._storage = Self._Storage(BitSet64())
        else:
            self._storage = Self._Storage(BitSet256())

    def test(self, ordinal: Int) -> Bool:
        if self.width <= 64:
            return self._storage[BitSet64].test(ordinal)
        return self._storage[BitSet256].test(ordinal)

    def test_and_set(mut self, ordinal: Int) -> Bool:
        if self.width <= 64:
            return self._storage[BitSet64].test_and_set(ordinal)
        return self._storage[BitSet256].test_and_set(ordinal)

    def count(self) -> Int:
        if self.width <= 64:
            return self._storage[BitSet64].count()
        return self._storage[BitSet256].count()


def _hex_digit(byte: UInt8) -> Int:
    var b = Int(byte)
    if b >= 48 and b <= 57:
        return b - 48
    if b >= 65 and b <= 70:
        return b - 55
    if b >= 97 and b <= 102:
        return b - 87
    return -1


def _hex4(bytes: Span[UInt8, _], start: Int) -> Int:
    if start + 4 > len(bytes):
        return -1
    var value = 0
    for k in range(4):
        var digit = _hex_digit(bytes[start + k])
        if digit < 0:
            return -1
        value = value * 16 + digit
    return value


def _needs_unescape(raw: String) -> Bool:
    for b in raw.as_bytes():
        if b == 92:
            return True
    return False


def unescape_json_key(raw: String) -> String:
    """Decode RFC 8259 string escapes in a wire key.

    Lone surrogates are dropped rather than materialized, so the function never
    panics on hostile keys. Invalid escapes are preserved verbatim.
    """
    if not _needs_unescape(raw):
        return raw
    var bytes = raw.as_bytes()
    var out = String()
    var i = 0
    var n = len(bytes)
    while i < n:
        var b = bytes[i]
        if b != 92:
            out += String(chr(Int(b)))
            i += 1
            continue
        i += 1
        if i >= n:
            out += String("\\")
            break
        var esc = bytes[i]
        if esc == 117:
            var cp = _hex4(bytes, i + 1)
            if cp < 0:
                out += String("\\u")
                i += 1
                continue
            i += 5
            if cp >= 0xD800 and cp <= 0xDBFF:
                if (
                    i + 5 < n
                    and bytes[i] == 92
                    and bytes[i + 1] == 117
                ):
                    var low = _hex4(bytes, i + 2)
                    if low >= 0xDC00 and low <= 0xDFFF:
                        cp = 0x10000 + (cp - 0xD800) * 1024 + low - 0xDC00
                        i += 6
                    else:
                        cp = 0xFFFD
                else:
                    cp = 0xFFFD
            elif cp >= 0xDC00 and cp <= 0xDFFF:
                cp = 0xFFFD
            out += String(chr(cp))
            continue
        if esc == 34:
            out += String('"')
        elif esc == 47:
            out += String("/")
        elif esc == 92:
            out += String("\\")
        elif esc == 98:
            out += String(chr(8))
        elif esc == 102:
            out += String(chr(12))
        elif esc == 110:
            out += String(chr(10))
        elif esc == 114:
            out += String(chr(13))
        elif esc == 116:
            out += String(chr(9))
        else:
            out += String("\\")
            out += String(chr(Int(esc)))
        i += 1
    return out
