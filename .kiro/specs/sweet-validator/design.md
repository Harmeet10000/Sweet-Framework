# Sweet Validator and Settings port contract

[S1](../sweet-api-framework/mojo-stability.md) holds implementation. Model Pydantic
behavior with explicit records, hook order and field metadata. Preserve host differences.
Dynamic class creation, runtime reflection and decorator syntax remain deferred.

The reference pair is [Pydantic 2.12.5](https://pypi.org/project/pydantic/2.12.5/) with [Pydantic Settings 2.12.0](https://pypi.org/project/pydantic-settings/2.12.0/). Freeze behavior per version. The [public inventory](../../../verification/differential/pydantic/surface.json) starts with 151 and 30 top-level exports, both config dictionaries and five classes. Public submodule APIs and feature interactions require additional coverage. No upstream package may ship, generate runtime code, or run on application startup.

See the [member-by-member coverage ledger](port-matrix.md) for the pending export, class and configuration obligations.

## One schema (`CanonicalOpIR` `SchemaNode`)

All validation, Settings, ORM field schemas, OpenAPI 3.1, and wire codecs lower from ONE `SchemaNode` inside [Canonical Operation IR](../sweet-api-framework/operation-ir.md) compiled in `src/sweet/validation/schema.mojo`:

- **`Ref:Rain` Structural Deduplication:** Pin every node by `(structural_digest, doc_digest)`. Identical field constraints share one canonical descriptor ID regardless of OpenAPI `description`/`examples`/`tags` so metadata edits produce zero runtime code churn.
- **Profile-Stratified Hybrid Execution (L1i Defense & Two-Tier Hot/Cold Split):** Lower `SchemaNode` into compact `.rodata` descriptor bytecode split strictly between:
  1. **Pass-0 Bounded Structural Tape (`TapeSlot`, 8 B/token):** A single SIMD lexical/structural scan over the input span into fixed `RequestArena` scratch (`tag_and_len: UInt32, buf_offset: UInt32`, capped at `max_visited_nodes = 4096` = `32 KiB`, zero heap DOM). Pass 0 enforces RFC 3629 scalar UTF-8 (rejecting lone surrogates and overlong sequences), rejects embedded NUL (`\x00`/`\u0000`) on text fields, enforces RFC 8259 numeric grammar (rejecting bare `NaN`/`Infinity`/`-Infinity`, capping raw numeric tokens at `<= 64 B` scalar / `<= 128 B` `Decimal128`), bounds nesting (`max_depth = 32` default, `64` max), and records O(1) `next_sibling` offsets so out-of-order discriminated union tags (`{"payload": {...}, "kind": "invoice"}`) resolve without backtracking or DOM allocation.
  2. **Hot Nucleus (`< 4 KiB` `.text.sweet.hot`, CI ELF-Symbol-Gated):** Permanently L1i-resident engine handling ONLY the 99% wire fast path—flat/nested structs, `Optional`, `List`, scalars, fixed 128-bit `Decimal128`, unescaped zero-copy `StringSpan` (`INV-M5`), O(1) tagged unions, numeric/byte/code-point bounds, and dense field-ordinal bitsets (`InlineBitSet[ceildiv(N, 64)]`, `max_schema_fields = 4096`, `SW213`). Promote top-K `@hot`/PGO schemas to specialized machine code within `.text.sweet.hot`'s size cap (Tier-B).
  3. **Cold Slow-Path Trampoline (`.text.sweet.cold`):** Entered only when a descriptor sets `HAS_COLD_OP` or an error fires. Houses `\uXXXX` string unescaping, linear-time $O(n)$ Thompson NFA / lazy DFA `pattern` matching (`SW211`), Smart Union 2-pass scoring, `wrap` continuations, format validators, and RFC 9457 error serialization. Heavy domain validators (YAML/TOML, HTML/XSS, SQL identifiers, E.164 phone tables, CLDR locale tables) live in separate sub-modules dead-stripped by `Sucrose` when unreferenced in `CanonicalOpIR` (`SW301` forbids `libicu`/`libpcre2` linkage under `N1`).
- **Exact Mirror & Immutable Defaults:** Response schemas compile a field-projection mask (`Exact Mirror`, Elysia v2) stripping undeclared or `@secret` fields at zero extra pass. Precomputed defaults live in `.rodata` (read-only) and copy-on-write into `RequestArena` (eliminating cross-request mutable-default aliasing).
- **Applicative Error Accumulation & Value-Blind Diagnostics (`Validated` + `Outcome[T, ValidationReport]`):** Independent field, header, query, and array-element constraints evaluate **applicatively** rather than short-circuiting on the first failure, collecting up to `max_errors` (default `32` or `4 KiB` rendered Problem Details) in a single pass and returning linear `Outcome[T, ValidationReport]` (`OUT-1..OUT-5`, `SW204`). Sequential dependent hooks (`before -> parse -> after`) short-circuit monadically. `ValidationError` is **structurally value-blind**: it stores `(loc_ordinals, error_code, constraint_meta, received_wire_kind)` with **zero fields capable of holding raw input bytes**, and `422` Problem Details **never** echoes raw request bodies or supplied values. If any variant of a `Union` carries `@secret`, contagious taint suppresses candidate length/type-refinement details across all sibling branch errors.
- **Presence, Bitsets & Work Budgets:** Track presence via compile-time-sized `InlineBitSet[ceildiv(N, 64)]` (`InlineArray[UInt64, W]`, single register for `N <= 64`, stack-inline up to `4096` fields—eliminating 64-field bitmask overflow with zero heap allocation). During decoding, `seen_fields` tracks canonical `field_ordinal: UInt16` hits and becomes `model.fields_set` directly upon completion. Enforce unified per-request budgets (`max_bytes`, `max_depth = 32`, `max_visited_nodes = 4096` shared across nested structs, collections, Smart Union branches, and `AliasChoices` probes, and `max_errors = 32`) before running hooks. Keep owned `ParkSafe` values across I/O (`PendingSlot` compaction per `SW106`/`SW210` + volatile `@secret` wipe on release) and borrow unchanged `StringSpan` bytes strictly within the current input epoch (`INV-M5`). Report budget exhaustion (`413`/`422`) separately from malformed wire syntax (`400`). Never run hooks during discovery.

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

---

## Behavioral Interaction Matrix (Production Day-One Semantics)

An export inventory is not enough; production bugs live in **feature interactions**. The table below fixes exact precedence and execution order for every high-risk interaction across Pydantic 2.12.5 and Pydantic Settings 2.12.0:

### 1. Validator Execution Order (Strict Pipeline)
1. **Model `before` validators** (outermost class -> base classes; runs only after Pass-0 structural/UTF-8/budget preflight succeeds).
2. **Field lookup, Alias resolution & Duplicate-Key Rejection:**
   - Priority: `validation_alias` (`AliasPath` / `AliasChoices` left-to-right, charged against `max_visited_nodes`) > `alias` > `alias_generator` > field name.
   - `populate_by_name = True` (or `validate_by_name = True`) allows fallback to field name only if alias is absent.
   - **Canonical Field-Ordinal Bitset (`seen_fields == fields_set`):** Every matched wire key (after `\uXXXX` unescaping) resolves to a dense `field_ordinal: UInt16` (`0..N-1`) and sets its bit in `InlineBitSet[ceildiv(N, 64)]`. In the Sweet wire profile (default), if `seen_fields.test_and_set(field_ordinal)` finds the bit already set—whether from duplicate raw keys (`"role"`, `"role"`), escaped duplicates (`"role"`, `"\u0072ole"`), or alias-vs-name / multi-`AliasChoices` collisions (`"userId"` + `"user_id"`)—decoding rejects immediately with `422 duplicate_key` (preventing RFC 8259 parser-differential smuggling). Legacy last-wins behavior is gated behind offline `allow_duplicate_keys = True` compatibility fixtures only.
   - `extra = "forbid" | "ignore" | "allow"` evaluated *after* alias resolution (wire default: `"ignore"`; auth/settings recommended default: `"forbid"`). When `extra = "allow"` is explicitly enabled, storage is capped at `max_extra_fields` (default `32`), keyed with a per-process seeded hash, rejects poison/internal keys (`"__proto__"`, `"constructor"`, `"prototype"`, leading `"_"`, or names shadowing `@computed_field`s), checks duplicate extra keys, and deep-copies any retained values upon `PendingSlot` compaction (`INV-M5`, `SW106`).
3. **Field `before` / `wrap` / `plain` validators** (in declaration order; `plain` short-circuits core parsing; `wrap` enters via `.text.sweet.cold` trampoline).
4. **Core type coercion, numeric bounds & strictness:**
   - Field-level `Strict` overrides model-level `ConfigDict(strict=...)`, which overrides call-level default; explicit `strict=True|False` call arg overrides both.
   - Coercion table: in lax mode, `"42"` -> `Int`, `1.0` -> `Int` (lossless finite only; `1.5`, `NaN`, `Inf` fail), `"true"/"false"/"1"/"0"/"yes"/"no"/"on"/"off"` -> `Bool`; in strict mode (and YAML 1.2 Core Schema config files, where bare `NO`/`off`/`on`/`yes` are never implicitly coerced to `Bool`), only exact wire types pass.
   - **Floats & `Decimal128`:** `allow_inf_nan = False` is the default (`finite` enforced); wire JSON unconditionally rejects bare `NaN`/`Infinity`/`-Infinity` tokens per RFC 8259. Hot-path `Decimal` uses fixed 128-bit `Decimal128` (`Int128` coefficient + `Int8` scale, `<= 38` digits, zero heap allocation, `abs(exponent) <= 1024`, raw token `<= 128 B`); cold `BigDecimal` in compatibility mode hard-caps `max_digits <= 1024` pre-parse to eliminate quadratic conversion DoS. `multiple_of` executes in exact scaled integer/`Decimal128` arithmetic rather than lossy IEEE-754 `fmod`.
5. **Constrained metadata (`gt`, `ge`, `lt`, `le`, `multiple_of`, `min_length`, `max_length`, `pattern`, `max_digits`, `decimal_places`)** evaluated applicatively (collecting up to `max_errors = 32`):
   - **Strings & Unicode:** Reject overlong UTF-8, unpaired UTF-16 surrogates, and embedded NUL (`\x00`/`\u0000`) in text fields by default (`Bytes` or explicit `allow_nul = True` required). Reject Trojan-Source bidirectional control characters (`U+202A..U+202E`, `U+2066..U+2069`) in identifiers, keys, emails, and URLs. Enforce `max_bytes` preflight first; default `min_length`/`max_length` counts Unicode scalar values (code points, $O(1)$ on ASCII, table-free SWAR continuation mask on UTF-8), while `min_graphemes`/`max_graphemes` (UAX #29) and `unicode_norm = "NFC"` are explicit opt-in cold constraints.
   - **Linear-Time Regex (`SW211`):** `pattern` compiles at `AppPlan.freeze()` to a Thompson NFA / bounded lazy DFA (`max_dfa_bytes = 64 KiB`) guaranteeing $O(n)$ matching with zero backtracking; lookaround (`(?=...)`, `(?<=...)`) and backreferences (`\1`) fail `AppPlan.freeze()` (`SW211`, or `SW302` in compatibility ledger). `max_length` is always checked *before* `pattern`.
6. **Field `after` validators** (only if core parsing succeeded for that field).
7. **Model `after` validators** (only if all required fields parsed cleanly; runs in inheritance order).
8. **Post-init & `frozen = True` enforcement:** Frozen structs reject field mutation at compile time (immutable `let`/non-`mut` accessors) rather than runtime `ValidationError`.

### 2. Default, Nullable, Optional & `validate_default` Matrix

| Input State | Field Type | `default` / `default_factory` | `validate_default` | Resulting Value & `fields_set` |
|---|---|---|---|---|
| Key missing | `T` (required) | None | N/A | `ValidationError(missing)` |
| Key missing | `Optional[T]` | `None` | `False` | `None`; NOT in `fields_set` |
| Key present as `null` | `Optional[T]` | `None` | N/A | `None`; **IN** `fields_set` |
| Key present as `null` | `T` (non-null) | `default=X` | N/A | `ValidationError(type)` (explicit `null` does NOT fall back to default!) |
| Key missing | `T` | `default=X` | `True` | Runs full field validator on `X`; NOT in `fields_set` |
| Key missing | `T` | `default_factory=f` | `True` | Invokes `f()` per instance (never shared mutable state); validates result |

### 3. Discriminated vs. Smart Union Resolution
- **Tagged / Discriminated Union (`Field(discriminator="kind")`)**: O(1) tag lookup over Pass-0 `TapeSlot` object siblings (handling both leading `"kind"` and RFC 8259 out-of-order trailing `"kind"` with zero DOM allocation and zero re-parsing); missing/unknown tag returns single `union_tag_invalid` error.
- **Smart Union (undiscriminated)**: Executed in `.text.sweet.cold`. Pass 1 tries **strict** match across variants in declaration order; Pass 2 tries **lax** match selecting the variant with the highest matched-field score (tie broken by declaration order). Every candidate branch evaluation decrements the request's shared `max_visited_nodes` budget (default `4096`), preventing $O(2^d)$ nested-union amplification DoS. If **any** variant in a union contains `@secret` (or `CreditCard`), contagious taint suppresses value/length hints across all failed sibling branch errors.

### 4. Serialization Precedence Matrix
- `serialization_alias` > `alias` > `alias_generator` > field name (when `by_alias=True`).
- Filter order: `include` / `exclude` -> `exclude_unset` -> `exclude_defaults` -> `exclude_none` -> `@secret` mask (`"[REDACTED]"` unless explicit `reveal_secrets=True` audited capability).
- `@computed_field` included in serialization unless explicitly excluded; never accepted as input.

### 5. Settings Precedence & Nested Env-Var Resolution (`sweet-settings`)
1. **Source Precedence (highest wins):** `CLI args` > `Explicit init kwargs` > `OS Environment` > `Dotenv files (later overrides earlier)` > `Secrets directory` > `Custom sources` > `Model defaults`.
2. **Schema-Guided Nested Delimiter (`env_nested_delimiter="__"`, `env_nested_max_split`, `SW212`):**
   - Resolve environment keys **top-down against the compiled `SchemaNode` tree** (matching declared field/alias names at each level before splitting on `env_nested_delimiter`) rather than blind `split("__")` into untyped dicts.
   - `AppPlan.freeze()` rejects any Settings schema where a declared field or alias contains `env_nested_delimiter` and creates a prefix ambiguity with a nested sub-model path (`SW212`), requiring either a distinct delimiter or an explicit `validation_alias`.
   - If both a top-level JSON env var (`APP_DB='{"host":"a","port":5432}'`) and an exploded nested key (`APP_DB__PORT=5433`) exist, the exploded key **deep-merges** over the JSON dict key (`port=5433`, `host="a"`).
   - Config `${VAR}` interpolation (when enabled on YAML/TOML/JSON files) is **single-pass non-recursive** (expanded values are never re-scanned for `${...}`), never executes on `.env` or `secrets_dir` values, and propagates `@secret` taint from referenced secret sources. YAML config parsing enforces YAML 1.2 Core Schema (`true`/`false` only) and bounds anchor/alias expansion (`<= 8×` input bytes, `<= 10,000` nodes, zero cycles).
3. **Secrets Directory (`secrets_dir`) TOCTOU & File-Type Hardening:** Open `secrets_dir` once as a pinned directory descriptor (`openat2` with `RESOLVE_BENEATH` on Linux, or `O_DIRECTORY | O_CLOEXEC` + `O_NOFOLLOW | O_NONBLOCK`; bounded mount-internal symlink resolution is permitted solely for read-only container projections such as Kubernetes `..data` atomic mounts confined inside the root). Verify `fstat` `S_ISREG` before reading (rejecting FIFOs, sockets, and device nodes so boot can never block on a named pipe), enforce `max_secret_file_bytes` (default `64 KiB`), strip at most one trailing `\r?\n`, and warn or fail (`strict_secret_perms = True`) on world-readable (`mode & 0o004 != 0`) host files.
4. **Atomic Snapshot & `@secret` Provenance:** Settings are read once into an immutable `SettingsSnapshot` before provider startup; every leaf tracks `(source_kind, key_name)` for diagnostics while unconditionally redacting `@secret` values across `Debug`, JSON/YAML dumps, CLI `--help` defaults, crash dumps (`SWPD`), and boot error reports (`ConfigError`).

### 6. Gold-Standard Diagnostic Output (`miette` / `rustc` Style)
Every freeze-time schema error (`SW211..SW214`) and runtime `422` validation failure emits structured, **value-blind** diagnostics with stable `SW2xx` codes, compact ordinal-derived JSON pointer / source span, received wire type tag, safe constraint bounds, and actionable `help:`—never raw internal parser traces, echoed request bodies, or supplied input values.

### 7. Phase 0 Security & Technical-Debt Hardening Summary

| Threat / Debt Vector | Structural Defense | Freeze / Wire Gate |
|---|---|---|
| ReDoS catastrophic backtracking in `pattern` | Thompson NFA / bounded lazy DFA (`<= 64 KiB`), `max_length` checked first | `SW211` rejects lookaround / backreferences / oversized DFA |
| Duplicate JSON keys & alias-collision smuggling | Post-unescape `field_ordinal` bit-test in `seen_fields` (`InlineBitSet[ceildiv(N, 64)]`) | `422 duplicate_key` on raw, `\uXXXX`, or alias+name collision |
| Non-standard floats & `Decimal` exponent DoS | RFC 8259 rejects `NaN`/`Inf`; fixed 128-bit `Decimal128` (`<= 38` digits, zero heap alloc), token `<= 64/128 B` | `400/422` preflight before numeric conversion |
| Nested Smart-Union / `AliasChoices` / YAML bomb | Shared `max_visited_nodes = 4096` & `max_depth = 32`; YAML 1.2 + `<= 8×` alias cap | `422/413 budget_exceeded` aborts amplification in $O(\text{input})$ |
| Embedded NUL, lone surrogates & Trojan-Source bidi | Pass-0 RFC 3629 UTF-8 scan; ban `\x00` in text & bidi controls in keys/IDs/URLs | `400/422` lexical rejection before FFI / SQL / FS boundaries |
| Prototype / mass-assignment via `extra="allow"` | Wire default `ignore`; cap `max_extra_fields = 32`, seeded hash, ban `__proto__`/`_`/computed collisions | `422 extra_forbidden` / `extra_limit_exceeded` + `SW106` copy |
| `secrets_dir` symlink TOCTOU & FIFO boot hang | Pinned dirfd + `RESOLVE_BENEATH` + `O_NONBLOCK` + `fstat(S_ISREG)` + `64 KiB` cap | Rejects escape symlinks, FIFOs, sockets, and oversized files |
| `@secret` leakage in `422`, unions, or memo cache | Value-blind `ValidationError` struct; contagious union `@secret` taint; ban impure/secret caches | Zero input-value fields; `SW205` `ct_eq`; `SW214` cache gate |
| `< 4 KiB` L1i engine bloat & `> 64`-field cliff | Pass-0 `8 B TapeSlot` + `< 4 KiB` `.text.sweet.hot` nucleus + `.text.sweet.cold` trampoline + `InlineBitSet` | CI ELF size gate + `SW213` (`max_schema_fields = 4096`) + `SW212` |

- **Amended:** Phase 0 security & production-hardening review (2026-12-13) — introduced Pass-0 `8 B TapeSlot` pre-index + `< 4 KiB` `.text.sweet.hot` / `.text.sweet.cold` split, `InlineBitSet[ceildiv(N, 64)]` (`seen_fields == fields_set`, `SW213`), post-unescape & alias-collision duplicate-key rejection, linear-time regex DFA gate (`SW211`), fixed `Decimal128` & RFC 8259 float bounds, unified `max_visited_nodes` union/alias DoS budget, RFC 3629 scalar UTF-8 / NUL / bidi hardening, bounded `extra="allow"`, `secrets_dir` `RESOLVE_BENEATH` + `S_ISREG` TOCTOU defense, schema-guided `env_nested_delimiter` resolution (`SW212`), value-blind `ValidationError` layout (removing `<= 4 KiB` raw body echoes), and secret/impure cache prohibition (`SW214`).
