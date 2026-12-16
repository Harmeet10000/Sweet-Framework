"""Integer, float and fixed-width decimal validation.

Numeric coercion distinguishes strict from lax mode: strict accepts only the
exact wire type, lax additionally accepts lossless strings and integral
floats. Non-finite floats and exponent bombs are rejected before conversion.
"""

from std.collections import Optional

from sweet.validation.schema import SchemaNode
from sweet.validation.validator import (
    WireValue,
    WireKind,
    ValidationCode,
    ValidationReport,
    wire_kind,
)


comptime _MAX_SCALE = 1024
comptime _MAX_DIGITS = 38


def is_nan_value(value: Float64) -> Bool:
    return value != value


def is_infinite_value(value: Float64) -> Bool:
    if value != value:
        return False
    return value > 1.0e308 or value < -1.0e308


def parse_int_text(text: String) -> Optional[Int]:
    """Strict base-10 integer grammar with overflow rejection."""
    var bytes = text.as_bytes()
    var n = len(bytes)
    if n == 0:
        return None
    var i = 0
    var negative = False
    if bytes[0] == 45 or bytes[0] == 43:
        negative = bytes[0] == 45
        i += 1
    if i == n:
        return None
    var acc: Int128 = 0
    var limit: Int128 = Int128(Int.MAX)
    if negative:
        limit = Int128(Int.MAX) + 1
    var any_digit = False
    while i < n:
        var b = Int(bytes[i])
        if b < 48 or b > 57:
            return None
        any_digit = True
        acc = acc * 10 + Int128(b - 48)
        if acc > limit:
            return None
        i += 1
    if not any_digit:
        return None
    if negative:
        acc = -acc
    return Int(acc)


def coerce_int(value: WireValue, strict: Bool) -> Optional[Int]:
    if value.isa[Int]():
        return value[Int]
    if value.isa[Float64]():
        if strict:
            return None
        var f = value[Float64]
        if is_nan_value(f) or is_infinite_value(f):
            return None
        var i = Int(f)
        if Float64(i) != f:
            return None
        return i
    if value.isa[String]():
        if strict:
            return None
        return parse_int_text(value[String])
    return None


def coerce_bool(value: WireValue, strict: Bool) -> Optional[Bool]:
    if value.isa[Bool]():
        return value[Bool]
    if strict:
        return None
    if value.isa[Int]():
        var i = value[Int]
        if i == 1:
            return True
        if i == 0:
            return False
        return None
    if value.isa[String]():
        var s = value[String]
        if s == "true" or s == "1" or s == "yes" or s == "on":
            return True
        if s == "false" or s == "0" or s == "no" or s == "off":
            return False
        return None
    return None


def check_int_constraints(
    value: Int,
    node: SchemaNode,
    pointer: String,
    mut report: ValidationReport,
) -> Bool:
    var ok = True
    if node.has_ge and value < node.ge:
        ok = False
        _ = report.add_error(
            pointer,
            ValidationCode.OutOfRange,
            WireKind.Int,
            ">= " + String(node.ge),
        )
    if node.has_le and value > node.le:
        ok = False
        _ = report.add_error(
            pointer,
            ValidationCode.OutOfRange,
            WireKind.Int,
            "<= " + String(node.le),
        )
    if node.has_multiple_of and node.multiple_of_coef != 0:
        if Int128(value) % node.multiple_of_coef != 0:
            ok = False
            _ = report.add_error(
                pointer,
                ValidationCode.MultipleOf,
                WireKind.Int,
                "multiple_of",
            )
    return ok


def _valid_float_grammar(text: String) -> Bool:
    var bytes = text.as_bytes()
    var n = len(bytes)
    if n == 0:
        return False
    var i = 0
    if bytes[0] == 45 or bytes[0] == 43:
        i += 1
    var digits = 0
    var dot = False
    while i < n:
        var b = Int(bytes[i])
        if b >= 48 and b <= 57:
            digits += 1
            i += 1
        elif b == 46 and not dot:
            dot = True
            i += 1
        else:
            break
    if digits == 0:
        return False
    if i < n and (bytes[i] == 101 or bytes[i] == 69):
        i += 1
        if i < n and (bytes[i] == 45 or bytes[i] == 43):
            i += 1
        var exp_digits = 0
        while i < n:
            var b = Int(bytes[i])
            if b < 48 or b > 57:
                return False
            exp_digits += 1
            i += 1
        if exp_digits == 0:
            return False
    return i == n


def parse_float_text(text: String) -> Optional[Float64]:
    """Reject bare NaN/Infinity tokens and overflow to a non-finite float."""
    if text == "NaN" or text == "Infinity" or text == "-Infinity":
        return None
    if not _valid_float_grammar(text):
        return None
    try:
        var value = Float64(text)
        if is_nan_value(value) or is_infinite_value(value):
            return None
        return value
    except:
        return None


def check_float(
    value: WireValue,
    pointer: String,
    mut report: ValidationReport,
) -> Bool:
    if value.isa[Float64]():
        var f = value[Float64]
        if is_nan_value(f) or is_infinite_value(f):
            _ = report.add_error(
                pointer, ValidationCode.NonFinite, WireKind.Float, "finite"
            )
            return False
        return True
    if value.isa[Int]():
        return True
    if value.isa[String]():
        if parse_float_text(value[String]):
            return True
        var text = value[String]
        if (
            text == "NaN"
            or text == "Infinity"
            or text == "-Infinity"
            or _valid_float_grammar(text)
        ):
            _ = report.add_error(
                pointer, ValidationCode.NonFinite, WireKind.String, "finite"
            )
        else:
            _ = report.add_error(
                pointer, ValidationCode.Type, WireKind.String, "float"
            )
        return False
    _ = report.add_error(pointer, ValidationCode.Type, wire_kind(value), "float")
    return False


@fieldwise_init
struct Decimal128(ImplicitlyCopyable, Movable):
    """Fixed 128-bit decimal: `coefficient * 10^-scale`.

    The scale is a small signed integer; `abs(scale) <= 1024` is enforced by the
    parser so a hostile exponent can never trigger big-number expansion.
    """

    var coefficient: Int128
    var scale: Int32

    def is_zero(self) -> Bool:
        return self.coefficient == 0

    def digit_count(self) -> Int:
        var value = self.coefficient
        if value < 0:
            value = -value
        if value == 0:
            return 1
        var digits = 0
        while value > 0:
            value = value // 10
            digits += 1
        return digits

    def multiple_of(self, other: Decimal128) -> Bool:
        if other.coefficient == 0:
            return False
        var a = self.coefficient
        var b = other.coefficient
        var diff = Int(self.scale) - Int(other.scale)
        if diff > 0:
            b = _scale_up(b, diff)
            if b == 0:
                return False
        elif diff < 0:
            a = _scale_up(a, -diff)
            if a == 0:
                return False
        return a % b == 0


def _scale_up(value: Int128, power: Int) -> Int128:
    """Multiply by `10^power`, returning 0 on overflow (never wraps)."""
    var result = value
    for _ in range(power):
        if result > Int128(Int128.MAX) // 10:
            return 0
        result = result * 10
    return result


@fieldwise_init
struct DecimalParse(ImplicitlyCopyable, Movable):
    var ok: Bool
    var value: Decimal128
    var code: Int


def parse_decimal128(text: String) -> DecimalParse:
    """Parse a JSON numeric token into a bounded `Decimal128`."""
    var bytes = text.as_bytes()
    var n = len(bytes)
    var fail = DecimalParse(False, Decimal128(0, 0), ValidationCode.Type)
    if n == 0:
        return fail

    var i = 0
    var negative = False
    if bytes[0] == 45 or bytes[0] == 43:
        negative = bytes[0] == 45
        i += 1

    var coefficient: Int128 = 0
    var digit_count = 0
    var fraction_digits = 0
    var seen_dot = False
    var seen_digit = False
    while i < n:
        var b = Int(bytes[i])
        if b >= 48 and b <= 57:
            seen_digit = True
            if digit_count < _MAX_DIGITS:
                coefficient = coefficient * 10 + Int128(b - 48)
            digit_count += 1
            if seen_dot:
                fraction_digits += 1
            i += 1
        elif b == 46 and not seen_dot:
            seen_dot = True
            i += 1
        else:
            break

    if not seen_digit:
        return fail

    var exponent = 0
    if i < n and (bytes[i] == 101 or bytes[i] == 69):
        i += 1
        var exp_negative = False
        if i < n and (bytes[i] == 45 or bytes[i] == 43):
            exp_negative = bytes[i] == 45
            i += 1
        var exp_digits = 0
        var exp_value = 0
        while i < n:
            var b = Int(bytes[i])
            if b < 48 or b > 57:
                return fail
            if exp_digits < 9:
                exp_value = exp_value * 10 + (b - 48)
            exp_digits += 1
            i += 1
        if exp_digits == 0:
            return fail
        if exp_digits > 9:
            return DecimalParse(
                False, Decimal128(0, 0), ValidationCode.ExponentBomb
            )
        if exp_negative:
            exp_value = -exp_value
        exponent = exp_value

    if i != n:
        return fail

    if digit_count > _MAX_DIGITS:
        return DecimalParse(
            False, Decimal128(0, 0), ValidationCode.ExponentBomb
        )

    var scale = fraction_digits - exponent
    if scale > _MAX_SCALE or scale < -_MAX_SCALE:
        return DecimalParse(
            False, Decimal128(0, 0), ValidationCode.ExponentBomb
        )

    if negative:
        coefficient = -coefficient
    return DecimalParse(True, Decimal128(coefficient, Int32(scale)), 0)


def _check_decimal_constraints(
    parsed: Decimal128,
    node: SchemaNode,
    pointer: String,
    mut report: ValidationReport,
) -> Bool:
    if parsed.digit_count() > node.max_digits:
        _ = report.add_error(
            pointer,
            ValidationCode.ExponentBomb,
            WireKind.String,
            "max_digits",
        )
        return False
    if node.has_decimal_places and Int(parsed.scale) > node.decimal_places:
        _ = report.add_error(
            pointer,
            ValidationCode.DecimalPlaces,
            WireKind.String,
            "decimal_places",
        )
        return False
    if node.has_multiple_of:
        var step = Decimal128(
            node.multiple_of_coef, Int32(node.multiple_of_scale)
        )
        if not parsed.multiple_of(step):
            _ = report.add_error(
                pointer,
                ValidationCode.MultipleOf,
                WireKind.String,
                "multiple_of",
            )
            return False
    return True


def check_decimal(
    value: WireValue,
    node: SchemaNode,
    pointer: String,
    mut report: ValidationReport,
) -> Bool:
    if value.isa[String]():
        var result = parse_decimal128(value[String])
        if not result.ok:
            _ = report.add_error(
                pointer, result.code, WireKind.String, "decimal128"
            )
            return False
        return _check_decimal_constraints(result.value, node, pointer, report)
    if value.isa[Int]():
        return _check_decimal_constraints(
            Decimal128(Int128(value[Int]), 0), node, pointer, report
        )
    if value.isa[Float64]():
        var f = value[Float64]
        if is_nan_value(f) or is_infinite_value(f):
            _ = report.add_error(
                pointer, ValidationCode.NonFinite, WireKind.Float, "finite"
            )
            return False
        var result = parse_decimal128(String(f))
        if not result.ok:
            _ = report.add_error(
                pointer, result.code, WireKind.Float, "decimal128"
            )
            return False
        return _check_decimal_constraints(result.value, node, pointer, report)
    _ = report.add_error(
        pointer, ValidationCode.Type, wire_kind(value), "decimal128"
    )
    return False
