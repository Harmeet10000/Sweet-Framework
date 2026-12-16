"""Adversarial tests for the sweet-validator core.

Each case targets a real failure mode: value leakage into diagnostics, duplicate
key smuggling, bitset shift UB at 64/70, strict-vs-lax coercion, exact decimal
arithmetic, RFC 3629 / NUL / BiDi hardening and iterative depth limits.
"""

from std.collections import List, Optional
from std.testing import assert_equal, assert_true, assert_false

from sweet.validation.schema import (
    ModelSchema,
    FieldSpec,
    SchemaNode,
    SchemaKind,
    BitSet64,
    BitSet256,
    FieldBits,
    unescape_json_key,
)
from sweet.validation.validator import (
    ObjectInput,
    RawEntry,
    ValidationCode,
    ValidationReport,
    wire_bool,
    wire_float,
    wire_int,
    wire_nested,
    wire_null,
    wire_string,
)
from sweet.validation.validators.int import (
    Decimal128,
    coerce_int,
    is_infinite_value,
    is_nan_value,
    parse_decimal128,
    parse_float_text,
    parse_int_text,
    check_decimal,
)
from sweet.validation.validators.string import (
    codepoint_count,
    contains_bidi,
    contains_nul,
    utf8_valid,
)
from sweet.validation.validators.nested import validate_object


comptime CANARY = "TOP_SECRET_PW_999"


def present(value: Optional[Int]) -> Bool:
    if value:
        return True
    return False


def bytes_of(text: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in text.as_bytes():
        out.append(b)
    return out^


def failure_schema() -> ModelSchema:
    var schema = ModelSchema(strict=True, max_errors=32)
    schema.add(FieldSpec("email", SchemaNode.text(), required=True))
    schema.add(FieldSpec("age", SchemaNode.integer(0, 120, True, True)))
    schema.add(FieldSpec("name", SchemaNode.text(3, 20)))
    schema.add(FieldSpec("bio", SchemaNode.text()))
    schema.add(FieldSpec("flag", SchemaNode.boolean()))
    schema.add(FieldSpec("password", SchemaNode.text()))
    return schema^


def test_value_blind_accumulation() raises:
    var input = ObjectInput()
    input.put("age", wire_int(999))
    input.put("name", wire_string("ab"))
    input.put(
        "bio", wire_string(String("abc") + String(chr(0)) + String("def"))
    )
    input.put("flag", wire_string("maybe"))
    input.put("password", wire_string(CANARY))

    var result = validate_object(failure_schema(), input)
    assert_false(result.ok)
    assert_equal(result.error_count, 5)

    var json = result.report.to_problem_json()
    assert_true('"status":422' in json)
    assert_true('"code":"missing"' in json)
    assert_true('"code":"out_of_range"' in json)
    assert_true('"code":"too_short"' in json)
    assert_true('"code":"embedded_nul"' in json)
    assert_true('"code":"invalid_bool"' in json)
    # The canary was supplied and processed, yet no diagnostic may echo it.
    assert_false(CANARY in json)
    assert_false("999" in json)
    assert_false("maybe" in json)


def test_failing_secret_never_leaks() raises:
    var schema = ModelSchema()
    schema.add(FieldSpec("secret", SchemaNode.text(0, 3)))
    var input = ObjectInput()
    input.put("secret", wire_string(CANARY))
    var result = validate_object(schema, input)
    assert_false(result.ok)
    assert_equal(result.error_count, 1)
    var json = result.report.to_problem_json()
    assert_true('"code":"too_long"' in json)
    assert_false(CANARY in json)


def test_max_errors_cap() raises:
    var schema = ModelSchema(strict=True, max_errors=32)
    for i in range(40):
        schema.add(FieldSpec("f" + String(i), SchemaNode.integer()))
    var input = ObjectInput()
    for i in range(40):
        input.put("f" + String(i), wire_string("x"))
    var result = validate_object(schema, input)
    assert_false(result.ok)
    assert_equal(result.error_count, 32)
    assert_true(result.report.truncated)
    assert_equal(len(result.report.errors), 32)


def duplicate_schema() -> ModelSchema:
    var schema = ModelSchema(populate_by_name=True)
    schema.add(FieldSpec("age", SchemaNode.integer()))
    schema.add(
        FieldSpec("user_id", SchemaNode.integer(), alias="userId")
    )
    return schema^


def has_duplicate_error(report: ValidationReport) -> Bool:
    for i in range(len(report.errors)):
        if report.errors[i].code == ValidationCode.DuplicateKey:
            return True
    return False


def test_duplicate_keys_and_aliases() raises:
    # 1. raw duplicate key
    var raw = ObjectInput()
    raw.put("age", wire_int(1))
    raw.put("age", wire_int(2))
    var raw_result = validate_object(duplicate_schema(), raw)
    assert_true(has_duplicate_error(raw_result.report))
    assert_equal(raw_result.fields_set.count(), 1)

    # 2. escaped duplicate: "\u0061ge" resolves to the same ordinal as "age"
    assert_equal(unescape_json_key("\\u0061ge"), "age")
    var escaped = ObjectInput()
    escaped.put("age", wire_int(1))
    escaped.put("\\u0061ge", wire_int(2))
    var escaped_result = validate_object(duplicate_schema(), escaped)
    assert_true(has_duplicate_error(escaped_result.report))

    # 3. canonical + alias collision when populate_by_name = True
    var collision = ObjectInput()
    collision.put("user_id", wire_int(1))
    collision.put("userId", wire_int(2))
    var collision_result = validate_object(duplicate_schema(), collision)
    assert_true(has_duplicate_error(collision_result.report))
    assert_equal(collision_result.fields_set.count(), 1)


def test_bitset_width_buckets() raises:
    var b64 = BitSet64()
    assert_false(b64.test_and_set(0))
    assert_true(b64.test_and_set(0))
    assert_false(b64.test_and_set(63))
    assert_true(b64.test_and_set(63))
    assert_true(b64.test(63))
    assert_equal(b64.count(), 2)

    var b256 = BitSet256()
    # 63 -> word 0 shift 63, 64 -> word 1 shift 0, 70 -> word 1 shift 6,
    # 255 -> word 3 shift 63: every word boundary without shift UB.
    assert_false(b256.test_and_set(63))
    assert_false(b256.test_and_set(64))
    assert_false(b256.test_and_set(70))
    assert_true(b256.test_and_set(70))
    assert_false(b256.test_and_set(255))
    assert_true(b256.test_and_set(255))
    assert_true(b256.test(64))
    assert_true(b256.test(70))
    assert_equal(b256.count(), 4)

    var narrow = FieldBits(64)
    assert_false(narrow.test_and_set(63))
    assert_true(narrow.test_and_set(63))

    var wide = FieldBits(256)
    assert_false(wide.test_and_set(255))
    assert_true(wide.test_and_set(255))


def test_field_ordinal_70() raises:
    var schema = ModelSchema()
    for i in range(71):
        schema.add(
            FieldSpec("f" + String(i), SchemaNode.integer(), required=False)
        )
    var input = ObjectInput()
    input.put("f64", wire_int(64))
    input.put("f70", wire_int(70))
    var result = validate_object(schema, input)
    assert_true(result.ok)
    assert_true(result.fields_set.test(64))
    assert_true(result.fields_set.test(70))
    assert_false(result.fields_set.test(65))
    assert_equal(result.fields_set.count(), 2)


def test_null_vs_missing_matrix() raises:
    var schema = ModelSchema()
    schema.add(
        FieldSpec("opt", SchemaNode.integer(), required=False, nullable=True)
    )
    schema.add(
        FieldSpec(
            "with_default",
            SchemaNode.integer(),
            required=False,
            has_default=True,
            default_int=42,
        )
    )

    var empty = ObjectInput()
    var empty_result = validate_object(schema, empty)
    assert_true(empty_result.ok)
    assert_equal(empty_result.fields_set.count(), 0)

    var explicit_null = ObjectInput()
    explicit_null.put("opt", wire_null())
    var null_result = validate_object(schema, explicit_null)
    assert_true(null_result.ok)
    assert_true(null_result.fields_set.test(0))
    assert_equal(null_result.fields_set.count(), 1)

    # Explicit null on a non-null field must NOT fall back to the default.
    var bad_null = ObjectInput()
    bad_null.put("with_default", wire_null())
    var bad_result = validate_object(schema, bad_null)
    assert_false(bad_result.ok)
    assert_equal(bad_result.error_count, 1)
    assert_true(
        '"code":"null_not_allowed"' in bad_result.report.to_problem_json()
    )


def test_strict_vs_lax_coercion() raises:
    var schema = ModelSchema(strict=True)
    schema.add(FieldSpec("n", SchemaNode.integer()))

    var text_input = ObjectInput()
    text_input.put("n", wire_string("42"))
    assert_false(validate_object(schema, text_input).ok)
    var lax_text = validate_object(schema, text_input, 0)
    assert_true(lax_text.ok)

    var whole_float = ObjectInput()
    whole_float.put("n", wire_float(1.0))
    assert_true(validate_object(schema, whole_float, 0).ok)
    assert_false(validate_object(schema, whole_float).ok)

    var fractional = ObjectInput()
    fractional.put("n", wire_float(1.5))
    assert_false(validate_object(schema, fractional, 0).ok)

    var nan_input = ObjectInput()
    nan_input.put("n", wire_float(Float64("nan")))
    assert_false(validate_object(schema, nan_input, 0).ok)

    assert_true(present(coerce_int(wire_string("42"), False)))
    assert_false(present(coerce_int(wire_string("42"), True)))
    var coerced = coerce_int(wire_string("42"), False)
    assert_equal(coerced.value(), 42)
    assert_false(parse_int_text("4x"))
    assert_false(parse_int_text(""))


def test_float_and_decimal_hardening() raises:
    assert_false(parse_float_text("NaN"))
    assert_false(parse_float_text("Infinity"))
    assert_false(parse_float_text("-Infinity"))
    assert_false(parse_float_text("1e9999999"))
    assert_true(parse_float_text("3.25"))
    assert_true(is_nan_value(Float64("nan")))
    assert_true(is_infinite_value(Float64("1e9999999")))

    var exact = parse_decimal128("19.95")
    assert_true(exact.ok)
    assert_true(exact.value.coefficient == Int128(1995))
    assert_equal(Int(exact.value.scale), 2)
    assert_true(exact.value.multiple_of(Decimal128(Int128(5), 2)))

    var off = parse_decimal128("19.97")
    assert_true(off.ok)
    assert_false(off.value.multiple_of(Decimal128(Int128(5), 2)))

    var bomb = parse_decimal128("1e9999999")
    assert_false(bomb.ok)
    assert_equal(bomb.code, ValidationCode.ExponentBomb)

    # 38 significant digits parse exactly; 39 are rejected.
    var wide = parse_decimal128("12345678901234567890123456789012345678")
    assert_true(wide.ok)
    assert_equal(wide.value.digit_count(), 38)
    assert_false(parse_decimal128("123456789012345678901234567890123456789").ok)

    # Constraint path: exact scaled multiple_of.
    var node = SchemaNode.decimal(
        max_digits=38, decimal_places=2, multiple_of_coef=Int128(5), multiple_of_scale=2
    )
    var report = ValidationReport()
    assert_true(
        check_decimal(wire_string("19.95"), node, "/amount", report)
    )
    assert_true(report.is_empty())
    var bad_report = ValidationReport()
    assert_false(
        check_decimal(wire_string("19.97"), node, "/amount", bad_report)
    )
    assert_true('"code":"multiple_of"' in bad_report.to_problem_json())


def test_utf8_nul_and_bidi() raises:
    var hello = bytes_of("hello")
    assert_true(utf8_valid(hello))
    var eacute = [UInt8(0xC3), UInt8(0xA9)]
    assert_true(utf8_valid(eacute))
    var emoji = [UInt8(0xF0), UInt8(0x9F), UInt8(0x98), UInt8(0x80)]
    assert_true(utf8_valid(emoji))
    # UTF-8 encoding of a lone surrogate U+D800.
    assert_false(
        utf8_valid([UInt8(0xED), UInt8(0xA0), UInt8(0x80)])
    )
    # Overlong '/' (C0 AF) and a truncated 3-byte sequence.
    assert_false(utf8_valid([UInt8(0xC0), UInt8(0xAF)]))
    assert_false(utf8_valid([UInt8(0xE2), UInt8(0x82)]))
    # Above U+10FFFF.
    assert_false(
        utf8_valid([UInt8(0xF4), UInt8(0x90), UInt8(0x80), UInt8(0x80)])
    )

    assert_true(contains_nul(String("ab") + String(chr(0))))
    assert_false(contains_nul(String("abc")))
    assert_true(contains_bidi(String("id") + String(chr(0x202E))))
    assert_false(contains_bidi(String("safe_id")))
    assert_equal(codepoint_count(String("h\u00e9llo")), 5)


def test_string_field_hardening() raises:
    var schema = ModelSchema()
    schema.add(FieldSpec("id", SchemaNode.text()))
    schema.add(FieldSpec("name", SchemaNode.text()))

    var nul_input = ObjectInput()
    nul_input.put("name", wire_string(String("a") + String(chr(0))))
    var nul_result = validate_object(schema, nul_input)
    assert_true(
        '"code":"embedded_nul"' in nul_result.report.to_problem_json()
    )

    var bidi_input = ObjectInput()
    bidi_input.put("id", wire_string(String("user") + String(chr(0x202E))))
    var bidi_result = validate_object(schema, bidi_input)
    assert_true(
        '"code":"bidi_control"' in bidi_result.report.to_problem_json()
    )


def test_nested_depth_cap() raises:
    var schema = ModelSchema(max_depth=32)
    schema.add(
        FieldSpec(
            "child",
            SchemaNode.object(),
            required=False,
            nullable=True,
            nested=True,
        )
    )

    # A 33-deep chain is rejected at depth 33 without growing the call stack.
    var deep = ObjectInput()
    var slot = -1
    for _ in range(33):
        var parent = List[RawEntry]()
        if slot >= 0:
            parent.append(RawEntry("child", wire_nested(slot)))
        slot = deep.add_nested(parent^)
    deep.put("child", wire_nested(slot))
    var deep_result = validate_object(schema, deep)
    assert_false(deep_result.ok)
    assert_equal(deep_result.error_count, 1)
    assert_true(
        '"code":"depth_exceeded"' in deep_result.report.to_problem_json()
    )

    # A 32-deep chain sits exactly at the cap and passes.
    var fit = ObjectInput()
    var fit_slot = -1
    for _ in range(32):
        var parent = List[RawEntry]()
        if fit_slot >= 0:
            parent.append(RawEntry("child", wire_nested(fit_slot)))
        fit_slot = fit.add_nested(parent^)
    fit.put("child", wire_nested(fit_slot))
    var fit_result = validate_object(schema, fit)
    assert_true(fit_result.ok)


def test_extra_forbid() raises:
    var schema = ModelSchema(extra_forbid=True)
    schema.add(FieldSpec("known", SchemaNode.integer()))
    var input = ObjectInput()
    input.put("known", wire_int(1))
    input.put("smuggled", wire_bool(True))
    var result = validate_object(schema, input)
    assert_false(result.ok)
    assert_equal(result.error_count, 1)
    assert_true(
        '"code":"extra_forbidden"' in result.report.to_problem_json()
    )


def main() raises:
    test_value_blind_accumulation()
    test_failing_secret_never_leaks()
    test_max_errors_cap()
    test_duplicate_keys_and_aliases()
    test_bitset_width_buckets()
    test_field_ordinal_70()
    test_null_vs_missing_matrix()
    test_strict_vs_lax_coercion()
    test_float_and_decimal_hardening()
    test_utf8_nul_and_bidi()
    test_string_field_hardening()
    test_nested_depth_cap()
    test_extra_forbid()
    print("validator core tests passed")
