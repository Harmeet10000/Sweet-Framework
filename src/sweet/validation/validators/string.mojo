"""String validation: strict RFC 3629 UTF-8, embedded NUL and BiDi controls.

The UTF-8 scanner skips 32-byte ASCII runs with a SIMD high-bit test and falls
back to a scalar state machine that rejects overlong forms, surrogate code
points and values above U+10FFFF.
"""

from std.collections import Span

from sweet.validation.schema import SchemaNode
from sweet.validation.validator import (
    WireValue,
    WireKind,
    ValidationCode,
    ValidationReport,
    wire_kind,
)


def utf8_valid(data: Span[UInt8, _]) -> Bool:
    """Strict RFC 3629: no overlongs, no surrogates, nothing above U+10FFFF."""
    var n = len(data)
    var i = 0
    while i + 32 <= n:
        var block = SIMD[DType.uint8, 32]()
        for k in range(32):
            block[k] = data[i + k]
        if (block & SIMD[DType.uint8, 32](128)).reduce_or() == 0:
            i += 32
        else:
            break
    while i < n:
        var b = Int(data[i])
        if b < 0x80:
            i += 1
            continue
        var need: Int
        var cp: Int
        if b >= 0xC2 and b <= 0xDF:
            need = 1
            cp = b & 0x1F
        elif b >= 0xE0 and b <= 0xEF:
            need = 2
            cp = b & 0x0F
        elif b >= 0xF0 and b <= 0xF4:
            need = 3
            cp = b & 0x07
        else:
            return False
        if i + need >= n:
            return False
        for k in range(1, need + 1):
            var c = Int(data[i + k])
            if c < 0x80 or c > 0xBF:
                return False
            cp = (cp << 6) | (c & 0x3F)
        if need == 1:
            if cp < 0x80:
                return False
        elif need == 2:
            if cp < 0x800 or (cp >= 0xD800 and cp <= 0xDFFF):
                return False
        else:
            if cp < 0x10000 or cp > 0x10FFFF:
                return False
        i += need + 1
    return True


def contains_nul(value: String) -> Bool:
    for b in value.as_bytes():
        if b == 0:
            return True
    return False


def is_bidi_control(codepoint: Int) -> Bool:
    var left = codepoint >= 0x202A and codepoint <= 0x202E
    var right = codepoint >= 0x2066 and codepoint <= 0x2069
    return left or right


def contains_bidi(value: String) -> Bool:
    for c in value.codepoints():
        if is_bidi_control(Int(c)):
            return True
    return False


def codepoint_count(value: String) -> Int:
    var count = 0
    for _ in value.codepoints():
        count += 1
    return count


def check_string(
    value: String,
    node: SchemaNode,
    allow_nul: Bool,
    check_bidi: Bool,
    pointer: String,
    mut report: ValidationReport,
) -> Bool:
    var ok = True
    if not utf8_valid(value.as_bytes()):
        _ = report.add_error(
            pointer, ValidationCode.InvalidUtf8, WireKind.String, "utf8"
        )
        return False
    if not allow_nul and contains_nul(value):
        ok = False
        _ = report.add_error(
            pointer, ValidationCode.EmbeddedNul, WireKind.String, "no NUL"
        )
    if check_bidi and contains_bidi(value):
        ok = False
        _ = report.add_error(
            pointer,
            ValidationCode.BidiControl,
            WireKind.String,
            "no bidi controls",
        )
    var length = codepoint_count(value)
    if length < node.min_length:
        ok = False
        _ = report.add_error(
            pointer,
            ValidationCode.TooShort,
            WireKind.String,
            "min_length " + String(node.min_length),
        )
    if node.max_length >= 0 and length > node.max_length:
        ok = False
        _ = report.add_error(
            pointer,
            ValidationCode.TooLong,
            WireKind.String,
            "max_length " + String(node.max_length),
        )
    return ok


def check_string_value(
    value: WireValue,
    node: SchemaNode,
    allow_nul: Bool,
    check_bidi: Bool,
    pointer: String,
    mut report: ValidationReport,
) -> Bool:
    if not value.isa[String]():
        _ = report.add_error(
            pointer, ValidationCode.Type, wire_kind(value), "string"
        )
        return False
    return check_string(
        value[String], node, allow_nul, check_bidi, pointer, report
    )
