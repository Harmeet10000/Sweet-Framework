"""Object validation: alias resolution, duplicate rejection and depth limits.

Every object is processed from an explicit work stack instead of recursion, so
a hostile 33-level (or 10,000-level) document cannot grow the call stack. Field
presence is recorded in a width-bucketed `FieldBits`; a repeated ordinal is a
`duplicate_key` regardless of whether the repeat came from a raw key, a
`\\uXXXX` escape or an alias-vs-name collision.
"""

from std.collections import Optional, List

from sweet.validation.schema import (
    ModelSchema,
    FieldSpec,
    SchemaNode,
    SchemaKind,
    FieldBits,
)
from sweet.validation.validator import (
    ObjectInput,
    RawEntry,
    WireValue,
    WireKind,
    ValidationCode,
    ValidationReport,
    NullValue,
    NestedRef,
    wire_kind,
)
from sweet.validation.validators.int import (
    coerce_int,
    coerce_bool,
    check_int_constraints,
    check_float,
    check_decimal,
)
from sweet.validation.validators.string import check_string_value


@fieldwise_init
struct ObjectResult(Movable):
    var ok: Bool
    var fields_set: FieldBits
    var error_count: Int
    var report: ValidationReport


@fieldwise_init
struct _Work(Movable):
    var slot: Int
    var depth: Int
    var pointer: String


def expected_hint(node: SchemaNode) -> String:
    if node.kind == SchemaKind.Int:
        return "int"
    if node.kind == SchemaKind.Bool:
        return "bool"
    if node.kind == SchemaKind.Float:
        return "float"
    if node.kind == SchemaKind.String:
        return "string"
    if node.kind == SchemaKind.Decimal:
        return "decimal128"
    return "object"


def validate_object(
    schema: ModelSchema,
    input: ObjectInput,
    strict_override: Int = -1,
) -> ObjectResult:
    var strict = schema.strict
    if strict_override >= 0:
        strict = strict_override == 1

    var report = ValidationReport(schema.max_errors)
    var top_seen = FieldBits(schema.field_count())
    var stack = List[_Work]()
    stack.append(_Work(0, 0, ""))

    while len(stack) > 0:
        var work = stack.pop()
        var seen = FieldBits(schema.field_count())
        ref entries = input.objects[work.slot]

        for e in range(len(entries)):
            ref entry = entries[e]
            var ordinal = schema.resolve_ordinal(entry.key)
            if ordinal < 0:
                if schema.extra_forbid:
                    _ = report.add_error(
                        work.pointer + "/<extra>",
                        ValidationCode.ExtraForbidden,
                        wire_kind(entry.value),
                        "no extra fields",
                    )
                continue

            var pointer = work.pointer + "/" + schema.fields[ordinal].name
            if seen.test_and_set(ordinal):
                _ = report.add_error(
                    pointer,
                    ValidationCode.DuplicateKey,
                    wire_kind(entry.value),
                    "unique key",
                )
                continue

            if entry.value.isa[NullValue]():
                if schema.fields[ordinal].nullable:
                    continue
                _ = report.add_error(
                    pointer,
                    ValidationCode.NullNotAllowed,
                    WireKind.Null,
                    expected_hint(schema.fields[ordinal].node),
                )
                continue

            var kind = schema.fields[ordinal].node.kind
            if kind == SchemaKind.Int:
                var parsed = coerce_int(entry.value, strict)
                if parsed:
                    _ = check_int_constraints(
                        parsed.value(),
                        schema.fields[ordinal].node,
                        pointer,
                        report,
                    )
                else:
                    _ = report.add_error(
                        pointer,
                        ValidationCode.Type,
                        wire_kind(entry.value),
                        "int",
                    )
            elif kind == SchemaKind.Bool:
                var parsed_bool = coerce_bool(entry.value, strict)
                if not parsed_bool:
                    _ = report.add_error(
                        pointer,
                        ValidationCode.InvalidBool,
                        wire_kind(entry.value),
                        "bool",
                    )
            elif kind == SchemaKind.Float:
                _ = check_float(entry.value, pointer, report)
            elif kind == SchemaKind.String:
                _ = check_string_value(
                    entry.value,
                    schema.fields[ordinal].node,
                    schema.allow_nul,
                    schema.check_bidi,
                    pointer,
                    report,
                )
            elif kind == SchemaKind.Decimal:
                _ = check_decimal(
                    entry.value,
                    schema.fields[ordinal].node,
                    pointer,
                    report,
                )
            else:
                if entry.value.isa[NestedRef]():
                    if work.depth + 1 > schema.max_depth:
                        _ = report.add_error(
                            pointer,
                            ValidationCode.DepthExceeded,
                            WireKind.Object,
                            "max_depth " + String(schema.max_depth),
                        )
                    else:
                        stack.append(
                            _Work(
                                entry.value[NestedRef].index,
                                work.depth + 1,
                                pointer,
                            )
                        )
                else:
                    _ = report.add_error(
                        pointer,
                        ValidationCode.Type,
                        wire_kind(entry.value),
                        "object",
                    )

        for f in range(len(schema.fields)):
            ref field = schema.fields[f]
            if field.required and not seen.test(f):
                _ = report.add_error(
                    work.pointer + "/" + field.name,
                    ValidationCode.Missing,
                    WireKind.Missing,
                    expected_hint(field.node),
                )

        if work.slot == 0:
            top_seen = seen^

    var ok = report.is_empty()
    var error_count = report.count()
    return ObjectResult(ok, top_seen^, error_count, report^)
