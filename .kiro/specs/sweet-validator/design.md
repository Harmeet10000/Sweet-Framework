# Sweet Validator and Settings port contract

[S1](../sweet-api-framework/mojo-stability.md) holds implementation. Model Pydantic
behavior with explicit records, hook order and field metadata. Preserve host differences.
Dynamic class creation, runtime reflection and decorator syntax remain deferred.

The reference pair is [Pydantic 2.12.5](https://pypi.org/project/pydantic/2.12.5/) with [Pydantic Settings 2.12.0](https://pypi.org/project/pydantic-settings/2.12.0/). Freeze behavior per version. The [public inventory](../../../verification/differential/pydantic/surface.json) starts with 151 and 30 top-level exports, both config dictionaries and five classes. Public submodule APIs and feature interactions require additional coverage. No upstream package may ship, generate runtime code, or run on application startup.

See the [member-by-member coverage ledger](port-matrix.md) for the pending export, class and configuration obligations.

## One schema

Compile a descriptor in `src/sweet/validation/schema.mojo` into a validator, serializer, two schema projections and AX field records. Pin every node by ID. Keep the interpreter as a test oracle for specialization. Maintain presence independently from nullable value, default and provenance. Keep owned values across I/O and borrow unchanged bytes only for the current input epoch. Preflight size, depth, member, path, error and recursion budgets. Report limits separately from malformed inputs. Never run hooks during discovery.

## Model behavior

| Contract | Mojo equivalent and required observations |
|---|---|
| V1 · [Models](https://docs.pydantic.dev/latest/concepts/models/) | Typed struct, generic specialization, root model, dataclass equivalent, tagged dynamic record and reusable TypeAdapter. Cover recursive rebuild, forward references, inherited config, private/class attributes, post-init, frozen, equality, copy/update, explicit trusted construct and instance revalidation. Check data, fields set and extra storage independently. |
| V2 · [Fields](https://docs.pydantic.dev/latest/concepts/fields/) | Preserve required nullable fields, factory dependency order and default validation. Support annotated constraints, alias generator priority, name/alias switches, paths and choices, attribute input, protected names, assignment, computed and deprecated fields. Compare validation and serialization aliases separately. |
| V3 · [Conversion table](https://docs.pydantic.dev/latest/concepts/conversion_table/) | Matrix by native, JSON and string input, strictness and call overrides. Cover constrained scalars, exact decimal, floats, bytes and encodings, Unicode, enums, literals, temporal units and zones, collections, tuples, mappings, patterns, paths, UUID, network types, DSNs, emails, secrets and every specialized export. Test invalid values, boundary overflow and precision loss. Inject clocks and filesystem capabilities. |
| V4 · [Unions](https://docs.pydantic.dev/latest/concepts/unions/) and [hooks](https://docs.pydantic.dev/latest/concepts/validators/) | Compare selected variant, nested valid-field counts, exactness, tie order, discriminator paths, tags and branch errors. Trace before, after, wrap and plain field/model hooks including inheritance, context, defaults, skip, omit, fail-fast, custom core schema and call argument/return validation. Detect recursion by active path. |
| V5 · [Serialization](https://docs.pydantic.dev/latest/concepts/serialization/) | Compare native and JSON dumps, nested include/exclude indices, aliases, unset/default/null/computed filters, context, custom serializers, duck typing, subclass field protection, fallback, warnings, round-trip and bytes. Reject unapproved secret exposure. |
| V6 · [JSON Schema](https://docs.pydantic.dev/latest/concepts/json_schema/) | Compare structural validation and output schemas, required keys, defaults, titles, examples, references, recursive definitions, discriminators, custom generators and OpenAPI projections. Compare ordered errors by type, location, safe context and message policy. Differential tests include config, usage and serialization failures. |
| V7 · Host-specific behavior | Map dynamic model construction to checked descriptors and import strings to a closed registered capability set. Translate legacy aliases, version and deprecation surfaces into migration diagnostics. Record Python metaclasses, arbitrary imports, pickle, interpreter callbacks and third-party plugins individually as host differences. A missing portable equivalent stays open. |

## Settings

Follow [Settings management](https://docs.pydantic.dev/latest/concepts/pydantic_settings/) and retain the exact pinned oracle on upgrades.

| Contract | Required acceptance cases |
|---|---|
| S1 · Resolution | Highest priority first by default is enabled CLI, initializer, environment, dotenv, secret directory, defaults. A higher scalar, explicit null or list replaces a lower value. Recursively fill missing mapping keys. Test nested default partial updates both ways. Distinguish missing, empty, null, decode failure and source failure. Validate once after merging, including defaults. A winning invalid value fails. |
| S2 · Names and decoding | Test prefix and alias interaction, case modes, platform collisions, empty suppression, enum/null tokens, nested delimiter and maximum splits, top-level JSON versus exploded keys, NoDecode, ForceDecode and global decoding. Include malformed nested JSON, complex unions and extra keys. |
| S3 · Sources | Exercise ordered custom sources with previous-state access, multiple dotenv files, quoting, interpolation, encoding and disable overrides. Cover flat/nested secret directories, missing files, priority, size and traversal limits. Test JSON, YAML, TOML and pyproject table/depth options separately. AWS, Azure and Google secret providers each require a reviewed native authenticated transport and redacted fault fixtures. Return SW302 while unavailable. |
| S4 · CLI | Test explicit and implicit flags, positionals, mutually exclusive groups, subcommands, required values, lists, dictionaries, unions, unknown arguments, short names, prefixes, kebab case, help, suppression, null parsing, CliApp run/serialize and custom parsers. Compare exit semantics in a separate process. Library parsing returns values or errors. |
| S5 · Lifecycle | Supply frozen env, files, secrets, args and clock as explicit ports. Read once per snapshot, retain source IDs per leaf, redact raw values, validate before provider acquisition. On reload publish atomically or keep the previous generation. Test source denial, duplicate keys, interrupted reads and canary leakage. |

## Evidence

Record version, public symbol, profile, source order, fixture ID, normalized expected and observed data, selected branch, error paths and source provenance. Compare secret fields by synthetic sentinel checks only. Tag each behavior pending, matched, incompatible or host-specific. Keep unsupported behavior visible in the denominator. Compare a mutated implementation against the same oracle before counting a group. Measure compile time, generated code size, throughput and allocation separately for cold schema construction and hot validation.
