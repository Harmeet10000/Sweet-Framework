# Requirements Document

## Introduction

Sweet Validator is a high-performance validation library for Mojo that enables safe parsing of untrusted external data (HTTP requests, JSON/YAML config files, database inputs) into typed Mojo structs with constraint validation. Inspired by Pydantic's developer experience and Rust validation libraries' compile-time safety, Sweet Validator focuses on features that complement Mojo's native type system rather than duplicating it. Typed schema descriptors drive validation and the framework operation contract. Precompute schema decisions, then measure the cost of checking actual bytes. Start with explicit schemas, bounded JSON and field errors. Specialized formats, SIMD and decorator syntax are later candidates subject to parity and benchmark gates.

Sweet Validator serves as a critical security and data integrity layer for both the Sweet API framework (HTTP request validation) and Mojo ORM (database field validation), solving the fundamental problem: "How do I safely transform untyped external data into typed Mojo structs while enforcing business rules and security constraints?"

## Glossary

- **Validator**: The complete validation library system
- **Validation_Schema**: Compile-time definition of constraints for a struct or field
- **Constraint**: A rule that data must satisfy (e.g., min_length, max_value, pattern)
- **Validator_Function**: A custom validation function provided by developers
- **Type_Coercion**: Safe conversion between types with validation (e.g., string "123" → Int)
- **Strict_Mode**: Validation mode that rejects type coercion and requires exact type matches
- **Validation_Error**: Structured error containing field path, constraint name, and descriptive message
- **Error_Accumulator**: Component that collects all validation errors rather than failing on first error
- **Field_Validator**: Validation logic applied to individual fields
- **Model_Validator**: Validation logic applied to entire struct after field validation
- **Root_Validator**: Validation logic that can access and validate multiple fields together
- **Nested_Validation**: Recursive validation of structs containing other structs
- **Union_Validation**: Validation of fields that can be one of multiple types
- **Discriminated_Union**: Union type where a specific field determines the variant
- **Format_Validator**: Specialized validator for string formats (email, URL, UUID, date, etc.)
- **Security_Validator**: Validator focused on preventing injection attacks and sanitizing input
- **Default_Factory**: Function that generates default values when field is missing
- **Optional_Field**: Field that may be missing or None
- **Required_Field**: Field that must be present and non-None
- **Compile_Time_Generator**: Static schema specialization from typed descriptors
- **Validation_Context**: Runtime data passed to validators for context-dependent validation
- **Serializer**: Component that converts validated structs back to JSON/YAML/dict
- **Parser**: Component that converts external data formats to internal representation
- **Pretty_Printer**: Component that formats validation errors for human readability
- **SIMD_Validator**: Validation implementation using SIMD instructions for performance
- **Constraint_Metadata**: Compile-time information about constraints for introspection

## Requirements

### Requirement 1: Compile-Time Validation Schema Generation

**User Story:** As a developer, I want validation schemas compiled at build time, so that schema construction stays outside request processing and I get IDE autocomplete for constraints.

#### Acceptance Criteria

1. THE Validator SHALL specialize static schema descriptors with typed functions
2. THE Validator SHALL preserve field names and constraint metadata in parametric types
3. WHEN a struct has a validation schema, THE Validator SHALL expose validation through the typed schema
4. THE Validator SHALL defer @validate and other custom decorators under [S1](../sweet-api-framework/mojo-stability.md)
5. THE Validator SHALL support explicit schema definition using typed schema values
6. WHEN validation code is generated, THE Validator SHALL enforce a two-tier code-size gate (`< 4 KiB` `.text.sweet.hot` fast-path nucleus verified by CI ELF symbol inspection, spilling cold validators and RFC 9457 error formatting to `.text.sweet.cold`) and bound `max_schema_fields` at `4096` (`SW213`)
7. THE Validator SHALL eliminate dead code and unreferenced domain tables (YAML/TOML, HTML/XSS, SQL, E.164 phone, CLDR locale) for unused validation paths
8. THE Validator SHALL provide compile-time errors for invalid constraint combinations
9. THE Validator SHALL support validation schema composition and inheritance
10. Invalid field combinations SHALL fail before serving. Each codec SHALL expose the same accepted input types and constraints to the generated schema

### Requirement 2: String Constraint Validation

**User Story:** As a developer, I want to validate string fields with length and pattern constraints, so that invalid text data is rejected.

#### Acceptance Criteria

1. THE Validator SHALL support min_length constraint for minimum string length
2. THE Validator SHALL support max_length constraint for maximum string length
3. THE Validator SHALL support pattern constraint for regex matching
4. THE Validator SHALL support strip_whitespace option to remove leading/trailing whitespace before validation
5. THE Validator SHALL support to_lower and to_upper transformations applied before validation
6. THE Validator SHALL reuse known byte length on ASCII strings
7. THE Validator SHALL compile `pattern` constraints at `AppPlan.freeze()` into linear-time $O(n)$ Thompson NFA / bounded lazy DFA state machines (`max_dfa_bytes = 64 KiB`), rejecting backtracking constructs (lookaround, backreferences) with `SW211` and checking `max_bytes` / `max_length` before regex execution
8. WHEN pattern validation fails, THE Validator SHALL include the declared schema pattern (never the rejected input string) in the error metadata
9. THE Validator SHALL enforce `max_bytes` preflight, reject embedded NUL (`\x00`/`\u0000`) and unpaired UTF-16 surrogates in text fields by default, reject Trojan-Source bidirectional control characters (`U+202A..U+202E`, `U+2066..U+2069`) in identifiers/keys/emails/URLs, count Unicode scalar values (code points) by default for `min_length`/`max_length`, and provide opt-in `min_graphemes`/`max_graphemes` (UAX #29) and `unicode_norm="NFC"` constraints
10. THE Validator SHALL provide predefined patterns for common formats (alphanumeric, slug, identifier)

### Requirement 3: Numeric Constraint Validation

**User Story:** As a developer, I want to validate numeric fields with range constraints, so that out-of-range values are rejected.

#### Acceptance Criteria

1. THE Validator SHALL support gt (greater than) constraint for numeric fields
2. THE Validator SHALL support ge (greater than or equal) constraint for numeric fields
3. THE Validator SHALL support lt (less than) constraint for numeric fields
4. THE Validator SHALL support le (less than or equal) constraint for numeric fields
5. THE Validator SHALL support multiple_of constraint to validate divisibility using exact integer or scaled `Decimal128` arithmetic rather than lossy IEEE-754 `fmod`
6. THE Validator SHALL enforce `finite` (`allow_inf_nan = False`) by default to reject infinity and NaN for floating-point types, and wire JSON parsing SHALL unconditionally reject non-RFC 8259 bare `NaN`, `Infinity`, and `-Infinity` tokens
7. THE Validator SHALL support `allow_inf_nan` option on non-JSON native/string inputs to explicitly permit infinity and NaN when required by compatibility mode
8. THE Validator SHALL validate numeric constraints for Int8, Int16, Int32, Int64, Float32, Float64, and fixed 128-bit `Decimal128` (`<= 38` digits, zero heap allocation, `abs(exponent) <= 1024`), capping raw numeric token length (`<= 64` bytes scalar, `<= 128` bytes decimal) prior to conversion and isolating cold `BigDecimal` (`max_digits <= 1024`) to explicit compatibility schemas
9. WHEN multiple numeric constraints conflict, THE Compile_Time_Generator SHALL produce an error
10. THE Validator SHALL optimize range checks using branchless comparison when possible

### Requirement 4: Email Format Validation

**User Story:** As a developer, I want to validate email addresses according to standards, so that invalid emails are rejected.

#### Acceptance Criteria

1. THE Validator SHALL support email format validation using RFC 5322 grammar
2. THE Validator SHALL validate local part length (maximum 64 characters)
3. THE Validator SHALL validate domain part length (maximum 255 characters)
4. THE Validator SHALL validate total email length (maximum 320 characters)
5. THE Validator SHALL reject emails with consecutive dots in local part
6. THE Validator SHALL reject emails with leading/trailing dots in local part
7. THE Validator SHALL isolate optional DNS domain-existence verification strictly as an explicit nonblocking external port under Requirement 37 (disabled by default; never executed during synchronous structural validation)
8. THE Validator SHALL support strict mode that rejects IP address literals in domain part
9. WHEN email validation fails, THE Validator SHALL provide specific reason (invalid local part, invalid domain, DNS lookup failed)
10. THE Validator SHALL use SIMD-accelerated parsing for email validation when available

### Requirement 5: URL Format Validation

**User Story:** As a developer, I want to validate URLs and ensure they are well-formed, so that malformed URLs are rejected.

#### Acceptance Criteria

1. THE Validator SHALL support URL format validation using RFC 3986 grammar
2. THE Validator SHALL validate URL components: scheme, authority, path, query, fragment
3. THE Validator SHALL support allowed_schemes constraint to restrict URL schemes (e.g., only http and https)
4. THE Validator SHALL support max_length constraint for total URL length
5. THE Validator SHALL validate percent-encoding correctness in URLs
6. THE Validator SHALL support host_required option to reject URLs without authority
7. THE Validator SHALL support tld_required option to require top-level domain in host
8. THE Validator SHALL parse and validate IPv4 and IPv6 address literals in URLs and support an `ssrf_safe` option rejecting loopback, link-local (`169.254.0.0/16`), RFC 1918 private, CGNAT (`100.64.0.0/10`), IPv6 ULA (`fc00::/7`), IPv4-mapped IPv6 (`::ffff:0:0/96`), and embedded userinfo (`user:pass@host`) credentials
9. WHEN URL validation fails, THE Validator SHALL provide specific component that failed validation
10. THE Validator SHALL normalize URLs by removing default ports (80 for http, 443 for https) before validation

### Requirement 6: UUID Format Validation

**User Story:** As a developer, I want to validate UUID strings, so that malformed UUIDs are rejected.

#### Acceptance Criteria

1. THE Validator SHALL support UUID format validation for versions 1, 3, 4, and 5
2. THE Validator SHALL validate UUID string format with hyphens (8-4-4-4-12 pattern)
3. THE Validator SHALL support validation of UUID without hyphens (32 hex characters)
4. THE Validator SHALL validate UUID version field matches expected version
5. THE Validator SHALL validate UUID variant field (RFC 4122 variant)
6. THE Validator SHALL support case-insensitive UUID validation
7. THE Validator SHALL normalize UUIDs to lowercase canonical format after validation
8. WHEN uuid_version constraint is specified, THE Validator SHALL reject UUIDs of other versions
9. THE Validator SHALL use SIMD instructions for hex digit validation when available
10. THE Validator SHALL provide UUID parsing into structured type (time, clock_seq, node for UUIDv1)

### Requirement 7: Date and Time Format Validation

**User Story:** As a developer, I want to parse and validate date/time strings, so that invalid temporal data is rejected.

#### Acceptance Criteria

1. THE Validator SHALL support ISO 8601 date format validation (YYYY-MM-DD)
2. THE Validator SHALL support ISO 8601 datetime format validation (YYYY-MM-DDTHH:MM:SS with optional timezone)
3. THE Validator SHALL support time format validation (HH:MM:SS with optional fractional seconds)
4. THE Validator SHALL validate date components (year, month, day) for calendar correctness
5. THE Validator SHALL validate time components (hour, minute, second) for valid ranges
6. THE Validator SHALL support timezone-aware and timezone-naive datetime validation
7. THE Validator SHALL support custom date formats using strptime-style format strings
8. THE Validator SHALL validate leap years and day-of-month correctness
9. THE Validator SHALL support gt_now and lt_now constraints for temporal range validation
10. THE Validator SHALL parse timestamps from Unix epoch integers and ISO 8601 strings

### Requirement 8: Type Coercion with Safety

**User Story:** As a developer, I want safe type coercion from strings to other types, so that valid representations are accepted while invalid ones are rejected.

#### Acceptance Criteria

1. THE Validator SHALL support coercion from string "123" to Int with validation
2. THE Validator SHALL support coercion from string "true"/"false" to Bool
3. THE Validator SHALL support coercion from string "3.14" to Float with validation
4. THE Validator SHALL reject string "abc" when coercing to numeric types
5. THE Validator SHALL reject out-of-range strings when coercing to bounded integer types
6. THE Validator SHALL support coercion from Int to String
7. THE Validator SHALL support coercion from Bool to String ("true"/"false")
8. THE Validator SHALL provide strict mode where type coercion is disabled entirely
9. WHEN coercion fails, THE Validator SHALL provide error message with expected type and received wire type tag (omitting raw supplied values by default)
10. FOR ALL successful coercions, the coerced value SHALL satisfy the target type's constraints

### Requirement 9: Collection Validation

**User Story:** As a developer, I want to validate arrays and dictionaries with element constraints, so that collection data meets requirements.

#### Acceptance Criteria

1. THE Validator SHALL support min_length constraint for minimum collection size
2. THE Validator SHALL support max_length constraint for maximum collection size
3. THE Validator SHALL validate all elements in a collection against element schema
4. THE Validator SHALL support unique_items constraint to reject duplicate elements
5. THE Validator SHALL support contains constraint to require specific elements
6. THE Validator SHALL validate nested collections recursively
7. THE Validator SHALL provide element-level error reporting with index/key in error path
8. THE Validator SHALL validate dictionary keys against key schema
9. THE Validator SHALL validate dictionary values against value schema
10. FOR ALL collection validations, element errors SHALL be accumulated rather than failing on first error

### Requirement 10: Nested Struct Validation

**User Story:** As a developer, I want to validate structs containing other structs, so that complex object hierarchies are validated deeply.

#### Acceptance Criteria

1. THE Validator SHALL recursively validate nested struct fields
2. THE Validator SHALL preserve field paths in nested validation errors (e.g., "user.address.zip_code")
3. THE Validator SHALL support validation of struct fields that are Optional[OtherStruct]
4. THE Validator SHALL validate all nested structs before returning validation result
5. THE Validator SHALL accumulate errors from all nested levels
6. THE Validator SHALL support forward references for circular struct definitions
7. THE Validator SHALL detect infinite recursion in self-referential structs and limit depth
8. THE Validator SHALL enforce `max_depth` (wire default `32`, configurable up to `64`) and a unified per-request `max_visited_nodes` budget (default `4096`) shared across nested structs, collections, Smart Union branches, and `AliasChoices` probes to prevent amplification attacks
9. WHEN nested validation fails at multiple levels, THE Error_Accumulator SHALL collect errors up to the configured limit
10. FOR ALL nested structs, validation SHALL complete in depth-first order

### Requirement 11: Union Type Validation

**User Story:** As a developer, I want to validate fields that can be one of multiple types, so that flexible schemas are supported.

#### Acceptance Criteria

1. THE Validator SHALL try alternatives in order in left_to_right mode
2. WHEN left_to_right validation succeeds for a variant, THE Validator SHALL return the validated value with that type
3. WHEN validation fails for all variants, THE Validator SHALL return errors from all attempted validations
4. THE Validator SHALL support Union[Int, String, None] for multi-type fields
5. THE Validator SHALL support discriminated unions with a type field determining the variant
6. THE Validator SHALL optimize discriminated union validation via Pass-0 `8 B TapeSlot` structural sibling jumps so both leading and RFC 8259 out-of-order discriminator keys resolve in $O(1)$ without DOM allocation or re-parsing
7. THE Validator SHALL support smart union validation in `.text.sweet.cold` using the pinned valid-field count, exactness, and tie rules under the shared `max_visited_nodes` budget. Preserve an exact string in Int | String
8. THE Validator SHALL provide union_mode constraint to control validation strategy (smart, left_to_right)
9. WHEN discriminator field is missing or invalid in discriminated union, THE Validator SHALL reject with specific error
10. FOR ALL union validations, variant selection SHALL be deterministic, and if any union variant carries `@secret` (or `CreditCard`), contagious `@secret` taint SHALL suppress value and length hints across all failed sibling branch errors

### Requirement 12: Custom Validator Functions

**User Story:** As a developer, I want to write custom validation logic, so that domain-specific constraints are enforced.

#### Acceptance Criteria

1. THE Validator SHALL register named field validation functions in the schema
2. THE Validator SHALL register named model functions for multi-field validation
3. THE Validator SHALL invoke field validators after built-in constraint validation
4. THE Validator SHALL invoke root validators after all field validation completes
5. THE Validator SHALL pass field value and validation context to field validators
6. THE Validator SHALL pass entire struct and validation context to root validators
7. THE Validator SHALL support before and after validator modes (run before or after built-in validation)
8. THE Validator SHALL support always mode to run validators even when prior validation failed
9. WHEN custom validator raises ValidationError, THE Validator SHALL include it in accumulated errors
10. THE Validator SHALL inline custom validator code for zero function call overhead

### Requirement 13: Default Values and Factories

**User Story:** As a developer, I want to specify default values for missing fields, so that optional fields have sensible defaults.

#### Acceptance Criteria

1. THE Validator SHALL support default constraint to provide static default values
2. THE Validator SHALL support default_factory constraint to compute default values dynamically
3. THE Validator SHALL apply defaults only when field is missing from input data
4. THE Validator SHALL NOT apply defaults when field is explicitly set to None
5. THE Validator SHALL support const constraint to require a specific constant value
6. THE Validator SHALL check default types at compile time and apply constraints according to validate_default (off for ordinary models, on for settings unless overridden)
7. THE Validator SHALL invoke default_factory functions at validation time with zero arguments or the already validated earlier fields
8. THE Validator SHALL support mutable default factories to avoid shared mutable defaults
9. WHEN a field has both default and required constraint, THE Compile_Time_Generator SHALL produce an error
10. FOR ALL default factories, invocation SHALL occur only when field is absent

### Requirement 14: Optional and Required Field Handling

**User Story:** As a developer, I want explicit control over which fields are required, so that API contracts are clear.

#### Acceptance Criteria

1. THE Validator SHALL interpret Optional[T] as nullable. Absence still requires a default or factory
2. THE Validator SHALL treat every field without a default or factory as required
3. THE Validator SHALL validate required fields are present before type validation
4. WHEN a required field is missing, THE Validator SHALL return RequiredFieldError
5. THE Validator SHALL support exclude_none option to omit None values during serialization
6. THE Validator SHALL support exclude_unset option to omit fields that were not provided in input
7. THE Validator SHALL track `seen_fields` and `fields_set` state via stack/struct-inline `InlineBitSet[ceildiv(N, 64)]` (`0` heap allocations, supporting `> 64` fields seamlessly up to `max_schema_fields = 4096`, `SW213`) to distinguish None from missing
8. THE Validator SHALL support forbid extra fields mode to reject unknown fields
9. THE Validator SHALL default wire schemas to `ignore` (`forbid` recommended for auth/settings) and bound explicit `allow` mode with `max_extra_fields` (default `32`), per-process seeded hash keys, rejection of poison/internal keys (`__proto__`, `constructor`, `prototype`, leading `_`, or names colliding with `@computed_field`s), and mandatory `INV-M5` deep-copy promotion on `PendingSlot` escape (`SW106`)
10. THE Validator SHALL support ignore mode to omit unknown fields. Strip is a Sweet alias

### Requirement 15: Error Accumulation and Reporting

**User Story:** As a developer, I want all validation errors reported at once, so that users can fix all issues without repeated submissions.

#### Acceptance Criteria

1. THE Validator SHALL accumulate errors up to both count and byte limits, then mark the report truncated
2. THE Validator SHALL return a linear `Outcome[T, ValidationReport]` (`OUT-1..OUT-5`, `SW204`) with a validated value or bounded `ValidationReport`
3. THE ValidationError SHALL use a **structurally value-blind** layout containing compact field-ordinal path, stable `SW2xx`/constraint code, `received_wire_kind`, and safe constraint metadata—with zero fields capable of storing raw supplied values or echoing request bodies
4. THE Validator SHALL format error paths lazily on the cold `422` rendering path using dot notation (e.g., "user.address.city")
5. THE Validator SHALL format array index errors (e.g., "items[2].price")
6. THE Validator SHALL support custom error messages for constraints
7. THE Validator SHALL support message templates with safe constraint metadata only
8. THE Validator SHALL limit error accumulation to prevent DoS from excessive errors (default `32` errors or `4 KiB` of rendered Problem Details, whichever comes first)
9. THE Pretty_Printer SHALL format validation errors in human-readable and RFC 9457 JSON formats without echoing raw request payloads
10. FOR ALL validation runs, the error list SHALL be deterministically ordered by canonical field-ordinal / index path

### Requirement 16: JSON Parsing and Validation

**User Story:** As a developer, I want to parse and validate JSON into typed structs, so that HTTP request bodies are safely processed.

#### Acceptance Criteria

1. THE Parser SHALL parse JSON into a scoped, budgeted representation or directly into declared fields
2. THE Validator SHALL validate fields against the declared schema
3. THE Parser SHALL detect and reject malformed JSON, unpaired UTF-16 surrogates, bare `NaN`/`Infinity`, unpermitted `\u0000`, and—in the Sweet wire profile—both post-unescape duplicate object keys (`"a"` and `"\u0061"`) and alias-vs-name / multi-`AliasChoices` canonical-field collisions (`422 duplicate_key`) via `seen_fields`
4. THE Parser SHALL use a Pass-0 bounded `8 B TapeSlot` structural scan in `RequestArena` (`max_visited_nodes = 4096`) and enforce byte, nesting (`max_depth = 32`), number-length, and collection limits before invoking hooks
5. THE Parser SHALL support parsing from String, StringSpan and scoped byte spans
6. THE Parser SHALL handle JSON null values by setting Optional fields to None
7. THE Parser SHALL validate JSON types match expected field types before coercion
8. WHEN JSON contains extra fields and forbid mode is active, THE Validator SHALL reject with specific field names
9. THE Pretty_Printer SHALL format validated structs back to JSON with configurable indentation
10. FOR ALL valid JSON inputs, parse then print then parse SHALL produce equivalent structs (round-trip property)

### Requirement 17: YAML Parsing and Validation

**User Story:** As a developer, I want to parse and validate YAML config files, so that application configuration is type-safe.

#### Acceptance Criteria

1. THE Parser SHALL parse YAML strings into untyped intermediate representation
2. THE Validator SHALL validate YAML data against struct schema using the same logic as JSON
3. THE Parser SHALL support YAML anchors, aliases, and multi-line strings while rejecting cyclic anchors and enforcing `max_alias_expansion_ratio = 8×` input bytes (`max_expanded_nodes = 10,000`) to prevent billion-laughs DoS
4. THE Parser SHALL enforce YAML 1.2 Core Schema typing (`true`/`false` booleans only—never coercing bare YAML 1.1 `yes`/`no`/`on`/`off`/`NO` tokens into booleans)
5. THE Parser SHALL reject ambiguous YAML constructs in strict mode
6. THE Parser SHALL support YAML 1.2 specification
7. THE Parser SHALL detect and reject malformed YAML before validation
8. THE Pretty_Printer SHALL format validated structs back to YAML with configurable indentation
9. WHEN YAML contains duplicate keys, THE Parser SHALL reject with specific key name
10. FOR ALL valid YAML inputs, parse then print then parse SHALL produce equivalent structs (round-trip property)

### Requirement 18: SQL Identifier Validation

**User Story:** As a developer, I want to validate SQL identifiers to prevent SQL injection, so that dynamic table/column names are safe.

#### Acceptance Criteria

1. THE Security_Validator SHALL validate SQL identifiers contain only alphanumeric and underscore characters
2. THE Security_Validator SHALL reject SQL identifiers starting with digits
3. THE Security_Validator SHALL reject SQL reserved keywords as identifiers
4. THE Security_Validator SHALL enforce maximum identifier length (63 characters for PostgreSQL, 64 for MySQL)
5. THE Security_Validator SHALL provide dialect-specific reserved word lists
6. THE Security_Validator SHALL validate schema-qualified identifiers (schema.table format)
7. THE Security_Validator SHALL support quoted identifier validation with dialect-specific rules
8. WHEN an identifier contains SQL metacharacters, THE Security_Validator SHALL reject with injection warning
9. THE Security_Validator SHALL provide safe escaping function for valid identifiers
10. FOR ALL validated identifiers, injection attacks SHALL be prevented

### Requirement 19: HTML/XSS Input Sanitization

**User Story:** As a developer, I want to sanitize HTML input to prevent XSS attacks, so that user-generated content is safe to display.

#### Acceptance Criteria

1. THE Security_Validator SHALL detect and reject script tags in HTML input
2. THE Security_Validator SHALL detect and reject javascript: URLs in href and src attributes
3. THE Security_Validator SHALL detect and reject event handler attributes (onclick, onerror, etc.)
4. THE Security_Validator SHALL provide HTML sanitization mode that removes dangerous tags and attributes
5. THE Security_Validator SHALL support allowlist-based HTML sanitization (only permit specific tags)
6. THE Security_Validator SHALL encode HTML entities to prevent tag injection
7. THE Security_Validator SHALL detect encoded attack vectors (&lt;script&gt;, &#x3C;script&#x3E;)
8. THE Security_Validator SHALL provide markdown-safe mode that validates markdown before rendering
9. WHEN dangerous HTML is detected in strict mode, THE Security_Validator SHALL reject with specific attack pattern
10. FOR ALL sanitized HTML, rendering SHALL not execute scripts or load external resources

### Requirement 20: Path Traversal Prevention

**User Story:** As a developer, I want to validate file paths to prevent directory traversal attacks, so that file operations are confined to safe directories.

#### Acceptance Criteria

1. THE Security_Validator SHALL detect and reject paths containing .. components
2. THE Security_Validator SHALL detect and reject absolute paths when relative paths are expected
3. THE Security_Validator SHALL normalize paths before validation to catch encoded traversal attempts
4. THE Security_Validator SHALL validate paths are within an allowed root directory
5. THE Security_Validator SHALL reject paths with null bytes
6. THE Security_Validator SHALL reject paths with trailing spaces or dots (Windows-specific attacks)
7. THE Security_Validator SHALL validate file extensions against an allowlist
8. THE Security_Validator SHALL confine file access using a pinned root directory descriptor (`openat2` `RESOLVE_BENEATH` on Linux, or `O_DIRECTORY | O_CLOEXEC` + `O_NOFOLLOW | O_NONBLOCK`) and verify `fstat` `S_ISREG` before reading to eliminate symlink TOCTOU races and named-pipe (FIFO) hangs
9. WHEN path traversal is detected, THE Security_Validator SHALL reject with specific component that violated constraints
10. FOR ALL validated paths, access SHALL be confined to intended directory tree

### Requirement 21: Validation Context for Dynamic Constraints

**User Story:** As a developer, I want to pass runtime context to validators, so that constraints can depend on request state (user role, tenant ID, etc.).

#### Acceptance Criteria

1. THE Validator SHALL support passing Validation_Context to validation functions
2. THE Validator SHALL provide context to all custom validators and root validators
3. THE Validator SHALL support typed context with developer-defined fields
4. THE Validator SHALL support context propagation through nested validation
5. THE Validator SHALL support conditional validation based on context (e.g., admin-only fields)
6. THE Validator SHALL support multi-tenant validation using tenant_id from context
7. THE Validator SHALL provide default context when none is provided
8. WHEN context is required but not provided, THE Validator SHALL raise a configuration error
9. THE Validator SHALL pass context by reference to avoid copying overhead
10. FOR ALL context-dependent validations, behavior SHALL be deterministic given the same context

### Requirement 22: Field Aliases and Serialization Names

**User Story:** As a developer, I want to use different names for fields in code vs JSON, so that I can follow Mojo naming conventions while accepting snake_case JSON.

#### Acceptance Criteria

1. THE Validator SHALL support alias constraint to specify alternative field names for parsing
2. THE Validator SHALL support serialization_alias constraint to specify field names for output
3. THE Validator SHALL honor validate_by_name and validate_by_alias independently. Reject both disabled
4. THE Validator SHALL use serialization_alias when by_alias is enabled
5. THE Validator SHALL support case-insensitive field matching as an option
6. THE Validator SHALL support automatic snake_case to camelCase conversion
7. THE Validator SHALL provide populate_by_name mode to accept both alias and canonical name
8. AliasChoices SHALL try ordered input alternatives including nested AliasPath entries
9. THE Validator SHALL accept arbitrary valid wire keys including non-identifier aliases
10. Require round trips for symmetric aliases. Report asymmetric output keys in schema diffs

### Requirement 23: Immutable Validated Models

**User Story:** As a developer, I want validated structs to be immutable, so that validated data cannot be corrupted after validation.

#### Acceptance Criteria

1. THE Validator SHALL generate immutable struct variants for validated data
2. THE Validator SHALL prevent field modification after validation completes
3. THE Validator SHALL provide copy-on-write semantics for updates via with_field() methods
4. THE Validator SHALL re-validate fields when creating modified copies
5. THE Validator SHALL support frozen configuration to enforce immutability
6. THE Validator SHALL provide hash() implementation for immutable validated structs
7. THE Validator SHALL support equality comparison for immutable structs
8. WHEN attempting to modify an immutable field, THE Validator SHALL produce a compile-time error
9. THE Validator SHALL support deriving new validated instances with field updates
10. FOR ALL immutable structs, hash values SHALL remain constant throughout lifetime

### Requirement 24: Schema Composition and Reuse

**User Story:** As a developer, I want to compose validation schemas from reusable components, so that common patterns are not duplicated.

#### Acceptance Criteria

1. THE Validator SHALL support schema inheritance where child schemas extend parent constraints
2. THE Validator SHALL support schema composition using mixins
3. THE Validator SHALL support generic validation schemas with type parameters
4. THE Validator SHALL merge constraints from parent and child schemas
5. THE Validator SHALL allow child schemas to override parent constraints
6. THE Validator SHALL provide validation schema traits for reusable constraint sets
7. THE Validator SHALL support conditional schema application based on discriminator fields
8. THE Validator SHALL validate that composed schemas do not have conflicting constraints
9. THE Validator SHALL optimize away redundant constraint checks in composed schemas
10. FOR ALL composed schemas, validation behavior SHALL match manual expansion

### Requirement 25: Computed and Dependent Fields

**User Story:** As a developer, I want fields whose values depend on other fields, so that derived data is automatically computed.

#### Acceptance Criteria

1. THE Validator SHALL declare computed fields and their inputs in the schema
2. THE Validator SHALL invoke computed field functions after all source fields are validated
3. THE Validator SHALL include computed fields in serialization output
4. THE Validator SHALL exclude computed fields from parsing input
5. THE Validator SHALL support validation of computed field results
6. THE Validator SHALL support dependent field validation where one field's constraints depend on another
7. THE Validator SHALL provide field dependency ordering to ensure dependencies are validated first
8. THE Validator SHALL detect circular dependencies in field computation at compile-time
9. WHEN a computed field's dependencies fail validation, THE Validator SHALL skip computation
10. FOR ALL computed fields, values SHALL be deterministic given the same input fields

### Requirement 26: Recursive Model Validation

**User Story:** As a developer, I want to validate recursive data structures like trees, so that hierarchical data is properly validated.

#### Acceptance Criteria

1. THE Validator SHALL support recursive struct definitions (e.g., TreeNode contains List[TreeNode])
2. THE Validator SHALL validate recursive structures up to a configurable maximum depth
3. THE Validator SHALL provide max_recursion_depth constraint to prevent stack overflow
4. THE Validator SHALL provide max_tree_size constraint to prevent DoS from large structures
5. THE Validator SHALL validate all nodes in a recursive structure before returning
6. THE Validator SHALL accumulate errors from all levels of recursive structure
7. THE Validator SHALL detect cycles in recursive structures when cycle detection is enabled
8. THE Validator SHALL support lazy validation for recursive structures to handle large trees
9. WHEN recursion depth is exceeded, THE Validator SHALL reject with depth information
10. FOR ALL recursive validations, memory usage SHALL be bounded by max_depth × node_size

### Requirement 27: IPv4 and IPv6 Address Validation

**User Story:** As a developer, I want to validate IP addresses, so that network configuration is correct.

#### Acceptance Criteria

1. THE Validator SHALL validate IPv4 addresses in dotted-decimal notation
2. THE Validator SHALL validate IPv6 addresses in colon-hexadecimal notation
3. THE Validator SHALL support IPv6 compressed notation (::) validation
4. THE Validator SHALL validate IPv4-mapped IPv6 addresses (::ffff:192.0.2.1)
5. THE Validator SHALL support CIDR notation validation for network ranges
6. THE Validator SHALL validate IP addresses are not in reserved ranges (when strict mode enabled)
7. THE Validator SHALL support network/broadcast address validation for CIDR blocks
8. THE Validator SHALL normalize IPv6 addresses to canonical form
9. WHEN an IP address is malformed, THE Validator SHALL provide specific component that failed
10. THE Validator SHALL parse IP addresses into structured types (octets for IPv4, segments for IPv6)

### Requirement 28: Phone Number Validation

**User Story:** As a developer, I want to validate phone numbers with international formats, so that contact information is correct.

#### Acceptance Criteria

1. THE Validator SHALL validate phone numbers in E.164 international format
2. THE Validator SHALL support country-specific phone number validation
3. THE Validator SHALL validate phone number length for the specified region
4. THE Validator SHALL support parsing phone numbers with country code prefixes (+1, +44, etc.)
5. THE Validator SHALL normalize phone numbers to E.164 format after validation
6. THE Validator SHALL support region constraint to validate numbers for specific countries
7. THE Validator SHALL detect invalid country codes
8. THE Validator SHALL validate phone numbers have valid structure for their type (mobile, landline)
9. WHEN a phone number is invalid, THE Validator SHALL provide reason (invalid country code, invalid length, invalid structure)
10. THE Validator SHALL parse phone numbers into components (country_code, national_number, extension)

### Requirement 29: Credit Card Number Validation

**User Story:** As a developer, I want to validate credit card numbers, so that payment information meets basic format requirements.

#### Acceptance Criteria

1. THE Validator SHALL validate credit card numbers using Luhn algorithm (checksum validation)
2. THE Validator SHALL detect card type from number prefix (Visa, MasterCard, Amex, Discover, etc.)
3. THE Validator SHALL validate card number length for detected card type
4. THE Validator SHALL support card_types constraint to restrict accepted card types
5. THE Validator SHALL normalize card numbers by removing spaces and hyphens before validation
6. THE Validator SHALL validate CVV length matches card type (3 digits for Visa/MC, 4 for Amex)
7. THE Validator SHALL support expiration date validation (MM/YY or MM/YYYY format)
8. THE Validator SHALL reject expired cards when check_expiry is enabled
9. WHEN Luhn validation fails, THE Validator SHALL reject with checksum error
10. THE Validator SHALL NOT log or store card numbers in error messages for PCI compliance

### Requirement 30: JSON Schema Generation

**User Story:** As a developer, I want to generate JSON Schema from validation schemas, so that API documentation includes validation rules.

#### Acceptance Criteria

1. THE Validator SHALL generate JSON Schema Draft 7 from struct validation schemas
2. THE Validator SHALL include all constraint metadata in generated JSON Schema
3. THE Validator SHALL generate type definitions for nested structs as $ref references
4. THE Validator SHALL generate enum constraints for union types
5. THE Validator SHALL include minimum, maximum, pattern, minLength, maxLength constraints in JSON Schema
6. THE Validator SHALL generate format constraints for email, url, uuid, date-time, ipv4, ipv6
7. THE Validator SHALL include required field lists in JSON Schema
8. THE Validator SHALL generate additionalProperties constraints based on extra fields mode
9. THE Validator SHALL include description and title from schema documentation
10. FOR ALL generated JSON Schemas, validation against the schema SHALL match validator behavior
11. THE JSON-Schema and OpenAPI components SHALL derive from the **SAME comptime metadata source** as the framework's comptime route tables and ORM field metadata (one source of truth; stable component ids, no `def-${i}` naming) — **Amended:** 08a T8/§3.4 V-1 / DR-03+DR-21 (gateway no-go ratified: OpenAPI/JSON-Schema from one metadata source is the go-item)

### Requirement 31: Sweet API Framework Integration

**User Story:** As a Sweet API developer, I want automatic request validation, so that invalid HTTP requests are rejected before reaching handlers.

#### Acceptance Criteria

1. THE Validator SHALL integrate with Sweet's HTTP request parser
2. THE Validator SHALL validate request body JSON against handler schema
3. THE Validator SHALL validate query parameters against handler schema
4. THE Validator SHALL validate path parameters against handler schema
5. THE Validator SHALL validate request headers against handler schema
6. THE Validator SHALL return HTTP 422 with validation errors in response body when validation fails
7. THE Validator SHALL format validation errors as JSON with field paths and messages
8. THE Validator SHALL support automatic OpenAPI schema generation from validation schemas
9. THE Validator SHALL use Sweet's Arena allocator for zero-allocation validation
10. FOR ALL validated requests, invalid requests SHALL be rejected before handler invocation
11. THE Validator SHALL wire to the framework's comptime route metadata and the pipeline error-mapper conventions (master Req 5/Req 14 as amended: middleware pipeline + plugin-scoped error mappers); validation failures SHALL map to the ROP `ValidationError` taxonomy (historical `1109985:docs/rough_plan_blitz.md`, Phases 2–3), not an ad-hoc error shape — **Amended:** 08a T8 V-2 / DR-21

### Requirement 32: Mojo ORM Field Validation Integration

**User Story:** As an ORM developer, I want to validate entity fields before database operations, so that invalid data never reaches the database.

#### Acceptance Criteria

1. THE Validator SHALL validate entity fields before INSERT operations
2. THE Validator SHALL validate entity fields before UPDATE operations
3. THE Validator SHALL support database constraint validation (unique, foreign key, check constraints)
4. THE Validator SHALL validate SQL identifier fields to prevent injection in dynamic queries
5. THE Validator SHALL integrate with ORM's type system for automatic validation schema generation
6. THE Validator SHALL validate field updates only re-validate changed fields in UPDATE operations
7. THE Validator SHALL support database-specific constraints (PostgreSQL JSONB structure, MySQL ENUM values)
8. THE Validator SHALL validate relationship constraints (cascade rules, referential integrity)
9. THE Validator SHALL provide validation hooks for before_insert and before_update lifecycle events
10. FOR ALL database writes, validation SHALL complete successfully before SQL execution
11. Validated field metadata SHALL feed the ORM's closed operator enum (mojo-orm Req 27.6, A16) and hydration type map (mojo-orm A1); the unknown-type policy SHALL be shared with the ORM's unknown-OID policy (mojo-orm Req 64) — one policy, one registry — **Amended:** 08a §3.5 V-3 / DR-21 (cross-link to mojo-orm A1/A16/A12-64)

### Requirement 33: Config File Validation

In the Pydantic Settings profile, use [S1–S5](design.md#settings) for source priority, defaults, unknown fields and decoding. The framework boot policy in item 11 applies to the Sweet profile.

**User Story:** As a developer, I want to validate application config files, so that configuration errors are caught at startup.

#### Acceptance Criteria

1. THE Validator SHALL parse and validate YAML config files
2. THE Validator SHALL parse and validate TOML config files
3. THE Validator SHALL parse and validate JSON config files
4. THE Validator SHALL provide opt-in **single-pass, non-recursive** `${VAR}` environment variable substitution in structural config files (never re-scanning expanded values, never running on `.env` or `secrets_dir` values, and propagating `@secret` taint from referenced secret sources)
5. THE Validator SHALL validate environment variable values match expected types
6. THE Validator SHALL support nested config validation using schema-guided top-down `env_nested_delimiter` resolution and reject schemas at `AppPlan.freeze()` (`SW212`) when a field or alias containing `env_nested_delimiter` creates a prefix collision with a nested sub-model path
7. THE Validator SHALL provide config merging from multiple sources (file, env vars, `secrets_dir` pinned via `RESOLVE_BENEATH` + `S_ISREG` + `64 KiB` cap, CLI args)
8. THE Validator SHALL validate config at application startup before initialization
9. WHEN config validation fails, return a redacted typed failure. Only an explicit command entry point may print it and exit nonzero
10. FOR ALL config files, validation SHALL produce type-safe config structs
11. THE Validator SHALL validate the framework's configuration descriptor (master Req 17.9), producing unknown-key boot warnings and required-field fail-fast — the same engine and one error taxonomy as the config engine's `ConfigError{domain, hint}`; the frozen-config cascade (defaults < .env < OS env < CLI) is validated once at boot before any socket bind — **Amended:** 06-runtime-services §C.3 V-4 / DR-21 (cross-link to C-A2/C-A3)

### Requirement 34: SIMD-Accelerated String Validation

**User Story:** As a developer, I want high-performance string validation, so that request parsing achieves minimal latency.

#### Acceptance Criteria

1. THE SIMD_Validator SHALL reuse known ASCII byte length and measure vectorized non-ASCII scanning
2. THE SIMD_Validator SHALL use AVX2 instructions for delimiter detection in parsing
3. THE SIMD_Validator SHALL use AVX2 instructions for hex digit validation (UUIDs)
4. THE SIMD_Validator SHALL use AVX2 instructions for email @ symbol detection
5. THE SIMD_Validator SHALL detect SIMD support at compile-time
6. WHEN SIMD is unavailable, THE SIMD_Validator SHALL fall back to scalar validation
7. THE SIMD_Validator SHALL handle partial vectors and multibyte code points crossing vector boundaries
8. THE SIMD_Validator SHALL validate tails without over-reading the input span
9. THE SIMD_Validator SHALL accept unaligned inputs without mandatory alignment copies
10. FOR ALL SIMD validations, output SHALL match scalar validation exactly

### Requirement 35: Zero-Copy String Validation

**User Story:** As a developer, I want validation without copying strings, so that memory allocation is minimized.

#### Acceptance Criteria

1. THE Validator SHALL use StringSpan for zero-copy string validation
2. THE Validator SHALL validate strings in-place without copying to temporary buffers
3. THE Validator SHALL obtain views from the scoped buffer owner
4. THE Validator SHALL borrow only within the input epoch. Escape, transformation and retention require a budgeted copy
5. THE Validator SHALL support validation over memory-mapped file buffers
6. THE Validator SHALL bounds-check all buffer accesses to prevent overruns
7. THE Validator SHALL lifetime-track string references to prevent use-after-free
8. THE Validator SHALL provide owned string variants for cases requiring persistence
9. WHEN zero-copy validation completes, THE Validator SHALL have allocated zero bytes for strings
10. Measure borrowed and copied paths separately for escaped, plain and retained values

### Requirement 36: Validation Schema Introspection

**User Story:** As a developer, I want to introspect validation schemas at runtime, so that I can generate documentation and tooling.

#### Acceptance Criteria

1. THE Validator SHALL provide schema introspection API for struct schemas
2. THE Validator SHALL expose constraint metadata for each field at runtime
3. THE Validator SHALL expose field types, default values, and optionality
4. THE Validator SHALL provide schema serialization to JSON for external tools
5. THE Validator SHALL support schema comparison to detect breaking changes
6. THE Validator SHALL provide schema versioning for backward compatibility checks
7. THE Validator SHALL generate schema documentation in markdown format
8. THE Validator SHALL expose validator function signatures for custom validators
9. THE Validator SHALL provide schema evolution tools for migration between versions
10. FOR ALL schemas, introspection SHALL provide complete constraint information

### Requirement 37: Nonblocking validation

**User Story:** As a developer, I want async validators that perform I/O, so that I can validate against external systems without blocking.

#### Acceptance Criteria

1. Keep structural decoding pure. Declare external checks as separate operations with explicit ports. Native await syntax is held under S1.
2. Run field and whole-model checks requiring I/O only after successful local validation.
3. Use bounded pending slots and worker completion events.
4. Treat uniqueness lookups as advisory. The database constraint decides at write time.
5. THE Validator SHALL validate API key existence by calling external auth services
6. THE Validator SHALL support timeout constraints for async validators
7. Detach the waiter on cancellation. Retain operation storage until terminal completion.
8. Bound concurrency and restore declared error order on completion.
9. WHEN async validation fails, THE Validator SHALL include timeout information in errors
10. FOR ALL async validations, timeout SHALL be configurable per-validator

### Requirement 38: Locale-Aware Validation

**User Story:** As a developer, I want validation that respects user locale, so that international data formats are validated correctly.

#### Acceptance Criteria

1. THE Validator SHALL support locale parameter for number format validation
2. THE Validator SHALL validate decimal separators according to locale (. vs ,)
3. THE Validator SHALL validate thousand separators according to locale
4. THE Validator SHALL validate date formats according to locale (MM/DD/YYYY vs DD/MM/YYYY)
5. THE Validator SHALL normalize locale-specific formats to canonical form
6. THE Validator SHALL support currency validation with locale-specific symbols
7. THE Validator SHALL validate postal codes according to country format
8. THE Validator SHALL support locale-aware string comparison for uniqueness checks
9. WHEN locale is not provided, THE Validator SHALL use default locale (en_US)
10. FOR ALL locale-aware validations, behavior SHALL match CLDR locale rules via zero-C++-dependency static tables in an opt-in dead-strippable cold module (`SW301` forbids runtime `libicu` linkage under `N1`)

### Requirement 39: Performance Benchmarking

**User Story:** As a developer, I want to measure validation performance, so that I can identify slow validators.

#### Acceptance Criteria

1. THE Validator SHALL expose timing metrics for each validation run
2. THE Validator SHALL track validation time per field
3. THE Validator SHALL track validation time per constraint type
4. THE Validator SHALL provide benchmarking mode with detailed timing breakdown
5. THE Validator SHALL support performance profiling with flamegraphs
6. THE Validator SHALL track memory allocation per validation run
7. THE Validator SHALL expose metrics for cache hit rates (schema cache, compiled regex)
8. THE Validator SHALL identify slowest validators in a schema
9. THE Validator SHALL provide performance comparison between validation schema versions
10. FOR ALL validations, overhead SHALL be less than 10% of parsing time

### Requirement 40: Validation Schema Testing

**User Story:** As a developer, I want to test validation schemas, so that I can verify they reject invalid data and accept valid data.

#### Acceptance Criteria

1. THE Validator SHALL provide property-based testing support for validation schemas
2. THE Validator SHALL generate valid inputs that satisfy all constraints
3. THE Validator SHALL generate invalid inputs that violate specific constraints
4. THE Validator SHALL verify that valid inputs pass validation
5. THE Validator SHALL verify that invalid inputs fail with expected errors
6. THE Validator SHALL test constraint boundary conditions (min/max values, edge lengths)
7. THE Validator SHALL test union type validation for all variants
8. THE Validator SHALL test nested validation at maximum depth
9. THE Validator SHALL test round-trip property (parse → serialize → parse)
10. FOR ALL validation schemas, property tests SHALL achieve 100% constraint coverage

### Requirement 41: Parser Round-Trip Property Testing

**User Story:** As a developer, I want guarantees that parsing and serialization are inverses, so that data is not corrupted through round-trips.

#### Acceptance Criteria

1. THE Pretty_Printer SHALL format validated structs to JSON
2. THE Pretty_Printer SHALL format validated structs to YAML
3. THE Parser SHALL parse JSON into structs
4. THE Parser SHALL parse YAML into structs
5. FOR ALL valid structs, serializing then parsing SHALL produce an equivalent struct (parse(serialize(x)) == x)
6. FOR ALL valid JSON, parsing then serializing then parsing SHALL produce equivalent result (parse(serialize(parse(json))) == parse(json))
7. THE Validator SHALL provide property-based tests for round-trip correctness
8. THE Validator SHALL test round-trip with all constraint types (min/max, patterns, formats)
9. THE Validator SHALL test round-trip with nested structs and collections
10. THE Validator SHALL test round-trip with union types and optional fields

### Requirement 42: Error Message Localization

**User Story:** As a developer, I want validation error messages in multiple languages, so that international users receive localized feedback.

#### Acceptance Criteria

1. THE Validator SHALL support error message templates with i18n placeholders
2. THE Validator SHALL load error messages from locale-specific resource files
3. THE Validator SHALL interpolate field names, received wire type tags, and safe constraint bounds (never raw supplied input values) into localized messages
4. THE Validator SHALL provide default English error messages when locale is unavailable
5. THE Validator SHALL support developer-provided custom error message translations
6. THE Validator SHALL format numbers and dates in error messages according to locale
7. THE Validator SHALL provide translation keys for all built-in validation errors
8. THE Validator SHALL support fallback locale chain (e.g., pt_BR → pt → en)
9. WHEN a translation is missing, THE Validator SHALL use default English message
10. FOR ALL locales, error messages SHALL provide actionable guidance

### Requirement 43: Constraint Violation Severity Levels

**User Story:** As a developer, I want to classify validation errors by severity, so that critical errors can be distinguished from warnings.

#### Acceptance Criteria

1. THE Validator SHALL support ERROR severity for constraints that must not be violated
2. THE Validator SHALL support WARNING severity for constraints that should not be violated but can be overridden
3. THE Validator SHALL support INFO severity for advisory constraints
4. THE Validator SHALL collect warnings during validation without failing
5. THE Validator SHALL provide warning list in successful validation results
6. THE Validator SHALL support strict mode where warnings are promoted to errors
7. THE Validator SHALL support per-field severity configuration
8. THE Validator SHALL allow developers to mark custom validators with severity
9. WHEN a WARNING constraint fails in strict mode, THE Validator SHALL reject validation
10. FOR ALL validations, ERROR severity failures SHALL always reject validation

### Requirement 44: Conditional Validation Rules

**User Story:** As a developer, I want to apply validation rules conditionally, so that constraints depend on other field values.

#### Acceptance Criteria

1. THE Validator SHALL support when constraint to apply validation conditionally
2. THE Validator SHALL evaluate when conditions before applying constraints
3. THE Validator SHALL support field value predicates in when conditions (field == value, field > threshold)
4. THE Validator SHALL support logical operators in when conditions (AND, OR, NOT)
5. THE Validator SHALL skip validation for fields when condition is false
6. THE Validator SHALL support dependent required fields (field A required when field B is set)
7. THE Validator SHALL support mutually exclusive fields (only one of A or B allowed)
8. THE Validator SHALL evaluate when conditions in dependency order
9. WHEN when condition depends on an invalid field, THE Validator SHALL skip conditional validation
10. FOR ALL conditional validations, evaluation SHALL be deterministic

### Requirement 45: Whitelist-Based Field Filtering

**User Story:** As a developer, I want to validate only specific fields from input, so that sensitive operations only process approved fields.

#### Acceptance Criteria

1. THE Validator SHALL support fields constraint to validate only listed fields
2. THE Validator SHALL support exclude constraint to skip specific fields during validation
3. THE Validator SHALL apply whitelist filtering before validation runs
4. THE Validator SHALL reject input containing non-whitelisted fields in strict mode
5. THE Validator SHALL silently ignore non-whitelisted fields in permissive mode
6. THE Validator SHALL support dynamic whitelist based on validation context (e.g., user role)
7. THE Validator SHALL validate whitelisted fields satisfy all constraints
8. THE Validator SHALL provide audit logging when non-whitelisted fields are present
9. WHEN whitelist is empty, THE Validator SHALL reject all inputs
10. FOR ALL whitelisted validations, only specified fields SHALL be processed

### Requirement 46: Data Anonymization and Redaction

**User Story:** As a developer, I want to redact sensitive fields in logs and errors, so that PII is not leaked in diagnostics.

#### Acceptance Criteria

1. THE Validator SHALL record sensitive fields in schema metadata
2. THE Validator SHALL redact sensitive field values in error messages
3. THE Validator SHALL redact sensitive field values in validation logs
4. THE Validator SHALL redact sensitive field values in JSON Schema generation
5. THE Validator SHALL preserve sensitive field validation behavior while redacting values
6. THE Validator SHALL show [REDACTED] for sensitive fields in errors
7. THE Validator SHALL disable partial redaction by default and forbid prefix/suffix exposure on `@secret` values shorter than `24` bytes (or `4 × visible_chars`)
8. THE Validator SHALL support keyed-HMAC (never unkeyed hash) anonymization for non-secret PII correlation in logs when explicitly configured
9. THE Validator SHALL provide audit trail for when sensitive fields were accessed during validation
10. FOR ALL sensitive fields, actual values SHALL never appear in logs or error messages

### Requirement 47: Validation Caching and Memoization

**User Story:** As a developer, I want to cache validation results for identical inputs, so that repeated validations are skipped.

#### Acceptance Criteria

1. THE Validator SHALL support optional core-local (`INV-M3`) validation result memoization with configurable TTL strictly for pure schemas
2. THE Validator SHALL use a per-process seeded hash (`rapidhash`/`SipHash`) over `(schema_structural_digest, input_bytes)` as cache key
3. THE Validator SHALL return an arena/owned copy of the cached result when both hash and exact input bytes match (never trusting hash equality alone)
4. THE Validator SHALL invalidate cache when validation schema changes
5. THE Validator SHALL enforce fixed bounded slot capacity (`INV-M8`) with O(1) eviction (unbounded `Dict` caches are forbidden)
6. THE Validator SHALL provide cache statistics (hit rate, miss rate, evictions)
7. THE Validator SHALL reject enabling validation caching at `AppPlan.freeze()` (`SW214`) on any schema containing `@secret` / `CreditCard` fields (preventing timing oracles), `Validation_Context` dependencies (preventing cross-tenant auth bypass), temporal constraints (`gt_now`/`lt_now`), mutable `default_factory` hooks, or async validators
8. THE Validator SHALL support per-request deduplication within the owning `RequestArena`
9. THE Validator SHALL never share validation cache lines mutably across reactor cores (`INV-M3`)
10. FOR ALL cached validations, results SHALL be observationally identical to fresh execution

### Requirement 48: Validation Middleware for Sweet

**User Story:** As a Sweet API developer, I want validation middleware that automatically validates requests, so that handlers receive only valid data.

#### Acceptance Criteria

1. THE Validator SHALL provide an explicit route middleware adapter
2. THE Validator SHALL validate request body against handler schema before handler invocation
3. THE Validator SHALL validate query parameters against handler schema
4. THE Validator SHALL validate path parameters against handler schema
5. THE Validator SHALL return HTTP 422 with error details when validation fails
6. THE Validator SHALL pass validated and typed data to handler function
7. THE Validator SHALL support partial validation for PATCH requests
8. THE Validator SHALL integrate with Sweet's error handling middleware
9. THE Validator SHALL include validation timing in request metrics
10. FOR ALL validated routes, invalid requests SHALL never reach handler code

### Requirement 49: Binary Data Validation

**User Story:** As a developer, I want to validate binary data formats, so that file uploads and binary protocols are validated.

#### Acceptance Criteria

1. THE Validator SHALL validate binary data size with min_bytes and max_bytes constraints
2. THE Validator SHALL validate file magic bytes for format detection
3. THE Validator SHALL support MIME type validation for binary data
4. THE Validator SHALL validate image dimensions for image uploads
5. THE Validator SHALL validate audio/video codec for media uploads
6. THE Validator SHALL support binary data checksum validation (MD5, SHA256)
7. THE Validator SHALL validate Base64-encoded binary data
8. THE Validator SHALL support content-based binary validation (virus scanning hooks)
9. WHEN binary data exceeds size limits, THE Validator SHALL reject before loading entire payload
10. FOR ALL binary validations, memory usage SHALL be bounded by max_bytes constraint

### Requirement 50: Model Migration and Versioning

**User Story:** As a developer, I want to validate data against multiple schema versions, so that API versioning is supported.

#### Acceptance Criteria

1. THE Validator SHALL support schema versioning with explicit version numbers
2. THE Validator SHALL validate input against specific schema version
3. THE Validator SHALL support automatic migration between schema versions
4. THE Validator SHALL provide forward migration functions (v1 → v2 → v3)
5. THE Validator SHALL provide backward migration functions (v3 → v2 → v1)
6. THE Validator SHALL validate migrated data satisfies target schema
7. THE Validator SHALL track schema version in validated output
8. THE Validator SHALL detect breaking changes between schema versions
9. WHEN migration fails, THE Validator SHALL provide diff showing incompatibility
10. FOR ALL schema migrations, round-trip migration SHALL preserve semantic meaning (migrate(migrate(x, v1→v2), v2→v1) ~= x)

11. Migration transforms a model. Wire compatibility requires the original bytes to remain readable without that transformation.
12. Published schemas declare `backward` (new reads old), `forward` (old reads new), `full` (both) or `none` (isolated new lineage only). [SW215](../sweet-api-framework/operation-ir.md) checks every supported historical version.
13. Declare `reject | ignore | preserve` for unknown fields. Reject yields a value-blind 422 on HTTP or typed rejection offline. Ignore is limited to optional extensions. Preserve retains unknown encoded fields byte-for-byte within explicit byte and count caps. Fail on ambiguity, duplicate aliases, overflow or unsupported required versions. Never forward unknown fields as trusted input.
14. Check required presence before applying defaults. A successful parse establishes structure only. Resolve references, policy and authority independently before effects.
15. Codec views expire with their cursor and input epoch. Copy retained data into bounded owned storage before release or suspension. At freeze require the alignment and lifetime proof in the Operation IR. A retained unknown field follows the same rule.

### Requirement 51 · Behavioral compatibility

Target the entire stable v2 public behavior of Pydantic 2.12.5 and Pydantic Settings 2.12.0 in Mojo. The [port contract](design.md) governs compatibility mode where 1–50 differ. Each public export, option, method and documented submodule behavior needs a named Mojo equivalent, ownership rule, differential case and status. Count unsupported and missing behavior explicitly. Python import or ABI compatibility is outside the runtime contract. Keep the strict Sweet wire profile selectable and disclose each difference.

### Requirement 52 · Settings as typed effects

Use one schema for settings and application data. Require explicit source authority, deterministic precedence, nested merge and provenance, a validated immutable snapshot, and safe replacement on reload. Diagnostic, help, trace, schema and inspection outputs must omit secret contents including on errors. Require tests for every source and disabled capability in [S1–S5](design.md#settings).

### Requirement 53 · Promotion

Track the [pinned public surface](../../../verification/differential/pydantic/surface.json) and [implementation sequence](tasks.md). Expand the inventory for submodules and documented interactions. Block a complete parity claim on any unreviewed difference, missing negative control or skipped mandatory provider. Upstream upgrades require a separate versioned diff of behavior, diagnostics, defaults and schemas.

### Requirement 54 · Phase 0 Security and Production Hardening

1. **Duplicate-Key & Alias-Collision Defense:** In the Sweet wire profile, `seen_fields` (`InlineBitSet[ceildiv(N, 64)]`) SHALL reject both post-unescape duplicate JSON keys and canonical-field collisions (`alias` + `field_name` or multiple `AliasChoices` targeting the same `field_ordinal`) with `422 duplicate_key`.
2. **Linear-Time Regex Guarantee (`SW211`):** Every `pattern` constraint SHALL compile at `AppPlan.freeze()` to a backtracking-free Thompson NFA / bounded lazy DFA (`max_dfa_bytes = 64 KiB`); lookaround and backreferences SHALL fail freeze (`SW211`), and `max_bytes`/`max_length` SHALL run before regex matching.
3. **Numeric & `Decimal128` Bounds:** Wire JSON SHALL reject bare `NaN`/`Infinity`/`-Infinity` per RFC 8259; `Decimal` SHALL default to fixed 128-bit `Decimal128` (`<= 38` digits, zero heap allocation), with raw numeric tokens bounded (`<= 64 B` scalar, `<= 128 B` decimal) before conversion.
4. **Unified Amplification Budget:** Nested structs, collections, Smart Union branches, and `AliasChoices` probes SHALL share a single monotonic `max_visited_nodes` budget (default `4096`, `max_depth = 32`); YAML config loading SHALL reject cyclic anchors, cap alias expansion at `8×` input bytes, and enforce YAML 1.2 Core Schema booleans.
5. **Value-Blind Diagnostics & Contagious `@secret` Taint:** `ValidationError` and RFC 9457 `422` responses SHALL never store or echo raw supplied values or request bodies; unions containing any `@secret` variant SHALL suppress candidate length/value hints across all sibling branch errors; `SettingsSnapshot` SHALL redact `@secret` leaves across all debug, dump, CLI `--help`, and boot-failure surfaces.
6. **`secrets_dir` & `env_nested_delimiter` Safety (`SW212`):** `secrets_dir` reads SHALL use a pinned directory descriptor (`RESOLVE_BENEATH` / `O_NOFOLLOW | O_NONBLOCK`) verifying `S_ISREG` and `max_secret_file_bytes = 64 KiB`; `AppPlan.freeze()` SHALL reject ambiguous `env_nested_delimiter` field/prefix collisions (`SW212`).

## Non-Functional Requirements

### Performance

These are stretch targets for separate benchmark cases. Measure the input distribution,
schema shape and baseline. Use the [mixed workload](../sweet-api-framework/implementation-roadmap.md)
to decide whether a specialization ships.

1. THE Validator SHALL achieve validation throughput of 1M+ simple validations per second per core
2. THE Validator SHALL add less than 50 microseconds overhead to JSON parsing for typical requests
3. THE Validator SHALL generate validation code with zero runtime allocation for constraint checks and keep the Tier-A fast-path nucleus `< 4 KiB` in `.text.sweet.hot`
4. Report SIMD speedup against the same scalar workload, including short strings and error paths
5. THE Validator SHALL compile validation schemas in less than 100ms per schema
6. THE Validator SHALL support validation of structs up to `max_schema_fields = 4096` (`InlineBitSet[ceildiv(N, 64)]`, `SW213`) with sub-millisecond latency and zero heap bitmask allocation
7. THE Validator SHALL achieve zero-copy validation for 90% of string operations
8. THE Validator SHALL limit memory usage to O(input_size) bounded by `RequestArena` and `max_visited_nodes` for all validation operations

### Scalability

1. THE Validator SHALL validate nested structures up to `max_depth = 32` by default on wire routes (configurable up to `64` / `100` for trusted offline schemas) without stack overflow
2. THE Validator SHALL validate collections within configured `max_bytes` and `max_length` budgets without stack overflow
3. THE Validator SHALL support 10K+ validation schemas loaded simultaneously via `Ref:Rain` structural deduplication
4. THE Validator SHALL scale linearly across shared-nothing reactor cores (`INV-M3`) with zero cross-core mutable state

### Security

1. THE Validator SHALL enforce declared input constraints. Downstream consumers remain responsible for context-specific encoding, parameter binding and authorization
2. THE Validator SHALL validate all external inputs before use in security-critical operations
3. THE Validator SHALL enforce constant-time comparison (`ct_eq`, `SW205`) for `Secret[T]` fields and zeroize secret bytes on `PendingSlot` release
4. THE Validator SHALL use structurally value-blind `ValidationError` records (never echoing supplied values or request bodies) and contagious `@secret` union taint to prevent information leakage
5. THE Validator SHALL enforce preflight byte, depth (`32`), `max_visited_nodes` (`4096`), `max_extra_fields` (`32`), regex DFA (`SW211`), and YAML alias-expansion (`8×`) limits to prevent CPU and memory DoS attacks
6. THE Validator SHALL validate strict RFC 3629 scalar UTF-8 correctness (rejecting lone surrogates and overlong encodings), reject embedded NUL bytes in text fields by default, and block Trojan-Source bidi controls in identifiers and wire keys

### Reliability

1. THE Validator SHALL provide deterministic validation results for identical inputs
2. THE Validator SHALL never crash or panic on invalid input (all validation failures returned via linear `Outcome[T, ValidationReport]`, `OUT-1..OUT-5`)
3. THE Validator SHALL validate error-free through compiler static analysis where possible
4. THE Validator SHALL provide comprehensive error messages for all validation failures
5. THE Validator SHALL maintain backward compatibility for validation schema serialization format

### Usability

1. THE Validator SHALL provide clear compile-time errors for invalid schema definitions
2. THE Validator SHALL generate IDE-friendly type signatures for validated structs
3. THE Validator SHALL provide comprehensive documentation with examples for all constraints
4. THE Validator SHALL provide migration guide from common validation libraries (Pydantic, serde, validator)
5. THE Validator SHALL integrate seamlessly with Sweet and ORM with minimal configuration

### Compatibility

1. THE Validator SHALL use the project Mojo pin in pixi.toml
2. THE Validator SHALL support x86_64 and ARM64 architectures
3. THE Validator SHALL integrate with Sweet API framework's Arena allocator
4. THE Validator SHALL integrate with Mojo ORM's type system
5. THE Validator SHALL support JSON, YAML, TOML parsing libraries
6. THE Validator SHALL provide C-compatible ABI for external language integration

### Maintainability

1. Report line and branch coverage against the investigation targets in [framework Req 21](../sweet-api-framework/requirements.md). Gate releases on distinguishing contract evidence.
2. THE Validator SHALL provide property-based tests for all constraint types
3. THE Validator SHALL include comprehensive API documentation
4. THE Validator SHALL follow semantic versioning for releases
5. THE Validator SHALL maintain compatibility test suite for schema evolution

## Architectural review

| Question | Decoding and reuse (Req 35, 37, 47, 54) |
|---|---|
| Identity | Match schema structural digest and exact input bytes. Resolve aliases to a single field ordinal even when wire spellings differ. |
| Authority | Freeze admits only pure eligible schemas to memoization. Run declared external checks only after successful local validation and independently of any prior request. |
| Ownership | Input storage backs borrowed spans. The core owns bounded cache slots and returns an owned or arena copy. Transfer owned inputs to delayed checks. |
| Lifetime | Expiry or schema replacement ends reuse. Release input after its last borrow, slots after copies finish and delayed inputs after the operation stops accessing them. |
| Evidence (hypothetical) | Force two different inputs into one hash bucket. Returning the first result for the second would violate Req 47.3. |

| Question | Settings reload (Req 52, 54.5–54.6) |
|---|---|
| Identity | Each immutable generation binds validated values to per-leaf source provenance. |
| Authority | Use only permitted source ports and declared precedence on every reload. Publish only a fully validated candidate. |
| Ownership | The loader owns pinned descriptors and candidate bytes. Atomic publication hands the snapshot to readers. Diagnostics retain redacted provenance. |
| Lifetime | On failed reload retain the current generation. Close descriptors after outstanding reads finish and retire superseded secret storage only after the last reader releases it. |
| Evidence (hypothetical) | Interrupt a nested secret read while an old reader is pinned. A mixed generation or raw secret in the failure report would violate the contract. |
