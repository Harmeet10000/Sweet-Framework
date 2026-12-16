"""Value-blind diagnostics, applicative reports and wire input records.

`ValidationError` structurally cannot hold input bytes: it carries only a
JSON pointer, a stable code, the received wire kind and an expected hint. The
`ValidationReport` accumulates independent failures (up to `max_errors`) in one
pass and renders RFC 9457 problem details without ever echoing a supplied value.
"""

from std.collections import Optional, List
from std.utils import Variant


struct WireKind:
    comptime Missing = 0
    comptime Null = 1
    comptime Bool = 2
    comptime Int = 3
    comptime Float = 4
    comptime String = 5
    comptime Array = 6
    comptime Object = 7

    @staticmethod
    def name(kind: Int) -> String:
        if kind == WireKind.Null:
            return "null"
        if kind == WireKind.Bool:
            return "bool"
        if kind == WireKind.Int:
            return "int"
        if kind == WireKind.Float:
            return "float"
        if kind == WireKind.String:
            return "string"
        if kind == WireKind.Array:
            return "array"
        if kind == WireKind.Object:
            return "object"
        return "missing"


struct ValidationCode:
    comptime Missing = 0
    comptime Type = 1
    comptime TooShort = 2
    comptime TooLong = 3
    comptime OutOfRange = 4
    comptime MultipleOf = 5
    comptime DuplicateKey = 6
    comptime NullNotAllowed = 7
    comptime EmbeddedNul = 8
    comptime InvalidUtf8 = 9
    comptime BidiControl = 10
    comptime NonFinite = 11
    comptime ExponentBomb = 12
    comptime DepthExceeded = 13
    comptime DecimalPlaces = 14
    comptime Pattern = 15
    comptime ExtraForbidden = 16
    comptime InvalidBool = 17

    @staticmethod
    def name(code: Int) -> String:
        if code == ValidationCode.Missing:
            return "missing"
        if code == ValidationCode.Type:
            return "type"
        if code == ValidationCode.TooShort:
            return "too_short"
        if code == ValidationCode.TooLong:
            return "too_long"
        if code == ValidationCode.OutOfRange:
            return "out_of_range"
        if code == ValidationCode.MultipleOf:
            return "multiple_of"
        if code == ValidationCode.DuplicateKey:
            return "duplicate_key"
        if code == ValidationCode.NullNotAllowed:
            return "null_not_allowed"
        if code == ValidationCode.EmbeddedNul:
            return "embedded_nul"
        if code == ValidationCode.InvalidUtf8:
            return "invalid_utf8"
        if code == ValidationCode.BidiControl:
            return "bidi_control"
        if code == ValidationCode.NonFinite:
            return "non_finite"
        if code == ValidationCode.ExponentBomb:
            return "exponent_bomb"
        if code == ValidationCode.DepthExceeded:
            return "depth_exceeded"
        if code == ValidationCode.DecimalPlaces:
            return "decimal_places"
        if code == ValidationCode.Pattern:
            return "pattern"
        if code == ValidationCode.ExtraForbidden:
            return "extra_forbidden"
        if code == ValidationCode.InvalidBool:
            return "invalid_bool"
        return "unknown"


def json_quote(value: String) -> String:
    """Escape a string for JSON output without trusting its contents."""
    var result = String('"')
    comptime HEX = "0123456789abcdef"
    for c in value.as_bytes():
        var n = Int(c)
        if n == 34 or n == 92:
            result += String("\\") + String(chr(n))
        elif n < 32:
            result += (
                "\\u00"
                + String(chr(Int(HEX.as_bytes()[n // 16])))
                + String(chr(Int(HEX.as_bytes()[n % 16])))
            )
        else:
            result += String(chr(n))
    return result + '"'


struct ValidationError(Movable):
    """Value-blind by construction: no field can hold raw input bytes."""

    var pointer: String
    var code: Int
    var received_kind: Int
    var expected_hint: String

    def __init__(
        out self,
        pointer: String,
        code: Int,
        received_kind: Int,
        expected_hint: String,
    ):
        self.pointer = pointer
        self.code = code
        self.received_kind = received_kind
        self.expected_hint = expected_hint

    def to_json(self) -> String:
        return (
            '{"pointer":'
            + json_quote(self.pointer)
            + ',"code":"'
            + ValidationCode.name(self.code)
            + '","received":"'
            + WireKind.name(self.received_kind)
            + '","expected":'
            + json_quote(self.expected_hint)
            + "}"
        )


struct ValidationReport(Movable):
    """Applicative accumulator bounded by `max_errors`."""

    var errors: List[ValidationError]
    var max_errors: Int
    var truncated: Bool

    def __init__(out self, max_errors: Int = 32):
        self.errors = List[ValidationError]()
        self.max_errors = max_errors
        self.truncated = False

    def add(mut self, var error: ValidationError):
        if len(self.errors) >= self.max_errors:
            self.truncated = True
            return
        self.errors.append(error^)

    def add_error(
        mut self,
        pointer: String,
        code: Int,
        received_kind: Int,
        expected_hint: String,
    ) -> Bool:
        var before = len(self.errors)
        self.add(
            ValidationError(pointer, code, received_kind, expected_hint)
        )
        return len(self.errors) > before

    def absorb(mut self, var other: ValidationReport):
        while len(other.errors) > 0:
            self.add(other.errors.pop())

    def is_empty(self) -> Bool:
        return len(self.errors) == 0

    def count(self) -> Int:
        return len(self.errors)

    def to_errors_json(self) -> String:
        var parts = List[String]()
        for i in range(len(self.errors)):
            parts.append(self.errors[i].to_json())
        return "[" + String(",").join(parts) + "]"

    def to_problem_json(self, title: String = "Validation failed") -> String:
        var body = (
            '{"type":"about:blank","title":'
            + json_quote(title)
            + ',"status":422,"errors":'
            + self.to_errors_json()
        )
        if self.truncated:
            body += ',"truncated":true'
        return body + "}"


@fieldwise_init
struct NullValue(Movable):
    pass


@fieldwise_init
struct NestedRef(Movable):
    var index: Int


comptime WireValue = Variant[NullValue, Bool, Int, Float64, String, NestedRef]


def wire_null() -> WireValue:
    return WireValue(NullValue())


def wire_bool(value: Bool) -> WireValue:
    return WireValue(value)


def wire_int(value: Int) -> WireValue:
    return WireValue(value)


def wire_float(value: Float64) -> WireValue:
    return WireValue(value)


def wire_string(var value: String) -> WireValue:
    return WireValue(value^)


def wire_nested(index: Int) -> WireValue:
    return WireValue(NestedRef(index))


def wire_kind(value: WireValue) -> Int:
    if value.isa[NullValue]():
        return WireKind.Null
    if value.isa[Bool]():
        return WireKind.Bool
    if value.isa[Int]():
        return WireKind.Int
    if value.isa[Float64]():
        return WireKind.Float
    if value.isa[String]():
        return WireKind.String
    return WireKind.Object


@fieldwise_init
struct RawEntry(Movable):
    var key: String
    var value: WireValue


struct ObjectInput(Movable):
    """Object slots plus an arena of nested child objects.

    Slot 0 is the top-level object. Nested objects are addressed by slot index
    (`NestedRef`) instead of a recursive field type, so arbitrary nesting is
    represented without a recursive struct and can be walked iteratively
    (no call-stack growth).
    """

    var objects: List[List[RawEntry]]

    def __init__(out self):
        self.objects = List[List[RawEntry]]()
        self.objects.append(List[RawEntry]())

    def put(mut self, key: String, var value: WireValue):
        self.objects[0].append(RawEntry(key, value^))

    def add_nested(mut self, var entries: List[RawEntry]) -> Int:
        self.objects.append(entries^)
        return len(self.objects) - 1

    def top(self) -> Int:
        return 0
