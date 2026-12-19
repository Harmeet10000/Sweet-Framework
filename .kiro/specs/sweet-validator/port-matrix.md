# Pinned API coverage ledger

[Architectural review](requirements.md#architectural-review)

The [validator requirements](requirements.md) own behavior. This ledger records inventory and mapping evidence. Every entry starts **pending**. This is a port specification. No entry represents a completed Mojo API. Use the [behavior contract](design.md) for semantics and the [reference inventory](../../../verification/differential/pydantic/surface.json) for exact names. Count shared names under each export path. An exported name and an option with the same spelling carry separate obligations.

The stable identifier of an entry is the pinned package, namespace and member. Record the Mojo symbol and its public import path, input and output profiles, effect requirements, ownership, diagnostic mapping, known divergence and evidence on promotion. V7 needs a migration rule even where Python semantics have no native analogue.

## Top-level exports

| Namespace | Contract | Count | Members |
|---|---|---:|---|
| `pydantic` | V1 | 8 | `BaseModel`, `ConfigDict`, `InstanceOf`, `RootModel`, `TypeAdapter`, `create_model`, `dataclasses`, `with_config` |
| `pydantic` | V2 | 6 | `AliasChoices`, `AliasGenerator`, `AliasPath`, `Field`, `PrivateAttr`, `computed_field` |
| `pydantic` | V3 | 83 | `AllowInfNan`, `AmqpDsn`, `AnyHttpUrl`, `AnyUrl`, `AnyWebsocketUrl`, `AwareDatetime`, `Base64Bytes`, `Base64Encoder`, `Base64Str`, `Base64UrlBytes`, `Base64UrlStr`, `ByteSize`, `ClickHouseDsn`, `CockroachDsn`, `DirectoryPath`, `EmailStr`, `EncodedBytes`, `EncodedStr`, `EncoderProtocol`, `FilePath`, `FileUrl`, `FiniteFloat`, `FtpUrl`, `FutureDate`, `FutureDatetime`, `HttpUrl`, `IPvAnyAddress`, `IPvAnyInterface`, `IPvAnyNetwork`, `Json`, `JsonValue`, `KafkaDsn`, `MariaDBDsn`, `MongoDsn`, `MySQLDsn`, `NaiveDatetime`, `NameEmail`, `NatsDsn`, `NegativeFloat`, `NegativeInt`, `NewPath`, `NonNegativeFloat`, `NonNegativeInt`, `NonPositiveFloat`, `NonPositiveInt`, `PastDate`, `PastDatetime`, `PaymentCardNumber`, `PositiveFloat`, `PositiveInt`, `PostgresDsn`, `RedisDsn`, `Secret`, `SecretBytes`, `SecretStr`, `SnowflakeDsn`, `SocketPath`, `Strict`, `StrictBool`, `StrictBytes`, `StrictFloat`, `StrictInt`, `StrictStr`, `StringConstraints`, `UUID1`, `UUID3`, `UUID4`, `UUID5`, `UUID6`, `UUID7`, `UUID8`, `UrlConstraints`, `WebsocketUrl`, `conbytes`, `condate`, `condecimal`, `confloat`, `confrozenset`, `conint`, `conlist`, `conset`, `constr`, `validate_email` |
| `pydantic` | V4 | 18 | `AfterValidator`, `BeforeValidator`, `Discriminator`, `FailFast`, `GetCoreSchemaHandler`, `GetPydanticSchema`, `ModelWrapValidatorHandler`, `OnErrorOmit`, `PlainValidator`, `SkipValidation`, `Tag`, `ValidateAs`, `ValidationInfo`, `ValidatorFunctionWrapHandler`, `WrapValidator`, `field_validator`, `model_validator`, `validate_call` |
| `pydantic` | V5 | 8 | `FieldSerializationInfo`, `PlainSerializer`, `SerializationInfo`, `SerializeAsAny`, `SerializerFunctionWrapHandler`, `WrapSerializer`, `field_serializer`, `model_serializer` |
| `pydantic` | V6 | 10 | `GetJsonSchemaHandler`, `PydanticErrorCodes`, `PydanticForbiddenQualifier`, `PydanticImportError`, `PydanticInvalidForJsonSchema`, `PydanticSchemaGenerationError`, `PydanticUndefinedAnnotation`, `PydanticUserError`, `ValidationError`, `WithJsonSchema` |
| `pydantic` | V7 | 18 | `BaseConfig`, `Extra`, `ImportString`, `PydanticDeprecatedSince20`, `PydanticDeprecatedSince210`, `PydanticDeprecatedSince211`, `PydanticDeprecatedSince212`, `PydanticDeprecatedSince26`, `PydanticDeprecatedSince29`, `PydanticDeprecationWarning`, `PydanticExperimentalWarning`, `VERSION`, `__version__`, `parse_obj_as`, `root_validator`, `schema_json_of`, `schema_of`, `validator` |
| `pydantic_settings` | S1 | 4 | `BaseSettings`, `InitSettingsSource`, `PydanticBaseSettingsSource`, `SettingsConfigDict` |
| `pydantic_settings` | S2 | 3 | `EnvSettingsSource`, `ForceDecode`, `NoDecode` |
| `pydantic_settings` | S3 | 10 | `AWSSecretsManagerSettingsSource`, `AzureKeyVaultSettingsSource`, `DotEnvSettingsSource`, `GoogleSecretManagerSettingsSource`, `JsonConfigSettingsSource`, `NestedSecretsSettingsSource`, `PyprojectTomlConfigSettingsSource`, `SecretsSettingsSource`, `TomlConfigSettingsSource`, `YamlConfigSettingsSource` |
| `pydantic_settings` | S4 | 11 | `CLI_SUPPRESS`, `CliApp`, `CliExplicitFlag`, `CliImplicitFlag`, `CliMutuallyExclusiveGroup`, `CliPositionalArg`, `CliSettingsSource`, `CliSubCommand`, `CliSuppress`, `CliUnknownArgs`, `get_subcommand` |
| `pydantic_settings` | S5 | 1 | `SettingsError` |
| `pydantic_settings` | V7 | 1 | `__version__` |

## Class surface and configuration

Apply all inherited controls under the receiving class defaults. The same field can have different default validation behavior in a model and in settings. Preserve the difference between omitted arguments, explicit null and a supplied value. For each configuration key record scope, default, override order, invalid combinations and its impact on validation, serialization and inspection.

### BaseModel · 28 names

`construct`, `copy`, `dict`, `from_orm`, `json`, `model_computed_fields`, `model_config`, `model_construct`, `model_copy`, `model_dump`, `model_dump_json`, `model_extra`, `model_fields`, `model_fields_set`, `model_json_schema`, `model_parametrized_name`, `model_post_init`, `model_rebuild`, `model_validate`, `model_validate_json`, `model_validate_strings`, `parse_file`, `parse_obj`, `parse_raw`, `schema`, `schema_json`, `update_forward_refs`, `validate`

### TypeAdapter · 9 names

`dump_json`, `dump_python`, `get_default_value`, `json_schema`, `json_schemas`, `rebuild`, `validate_json`, `validate_python`, `validate_strings`

### BaseSettings · 29 names

Includes every listed `BaseModel` member plus the following additions.

`settings_customise_sources`

### PydanticBaseSettingsSource · 6 names

`current_state`, `decode_complex_value`, `field_is_complex`, `get_field_value`, `prepare_field_value`, `settings_sources_data`

### CliApp · 3 names

`run`, `run_subcommand`, `serialize`

### ConfigDict · 47 names

`alias_generator`, `allow_inf_nan`, `arbitrary_types_allowed`, `cache_strings`, `coerce_numbers_to_str`, `defer_build`, `extra`, `field_title_generator`, `from_attributes`, `frozen`, `hide_input_in_errors`, `ignored_types`, `json_encoders`, `json_schema_extra`, `json_schema_mode_override`, `json_schema_serialization_defaults_required`, `loc_by_alias`, `model_title_generator`, `plugin_settings`, `populate_by_name`, `protected_namespaces`, `regex_engine`, `revalidate_instances`, `schema_generator`, `ser_json_bytes`, `ser_json_inf_nan`, `ser_json_temporal`, `ser_json_timedelta`, `serialize_by_alias`, `str_max_length`, `str_min_length`, `str_strip_whitespace`, `str_to_lower`, `str_to_upper`, `strict`, `title`, `url_preserve_empty_path`, `use_attribute_docstrings`, `use_enum_values`, `val_json_bytes`, `val_temporal_unit`, `validate_assignment`, `validate_by_alias`, `validate_by_name`, `validate_default`, `validate_return`, `validation_error_cause`

### SettingsConfigDict · 81 names

Includes every listed `ConfigDict` member plus the following additions.

`case_sensitive`, `cli_avoid_json`, `cli_enforce_required`, `cli_exit_on_error`, `cli_flag_prefix_char`, `cli_hide_none_type`, `cli_ignore_unknown_args`, `cli_implicit_flags`, `cli_kebab_case`, `cli_parse_args`, `cli_parse_none_str`, `cli_prefix`, `cli_prog_name`, `cli_shortcuts`, `cli_use_class_docs_for_groups`, `enable_decoding`, `env_file`, `env_file_encoding`, `env_ignore_empty`, `env_nested_delimiter`, `env_nested_max_split`, `env_parse_enums`, `env_parse_none_str`, `env_prefix`, `json_file`, `json_file_encoding`, `nested_model_default_partial_update`, `pyproject_toml_depth`, `pyproject_toml_table_header`, `secrets_dir`, `toml_file`, `yaml_config_section`, `yaml_file`, `yaml_file_encoding`

## Additional submodule candidates

The following names are candidates for behavior or import paths beyond the root inventory. Ignore internal type variables when establishing public coverage. Keep shared exports bound to the same implementation. For modules without an explicit export list the records below cover locally declared public symbols. They require documentation review before freezing the final public surface.

| Submodule | Additional names |
|---|---|
| `pydantic.alias_generators` | `to_camel`, `to_pascal`, `to_snake` |
| `pydantic.dataclasses` | `dataclass`, `rebuild_dataclass` |
| `pydantic.fields` | `FieldInfo` |
| `pydantic.functional_serializers` | `AnyType` |
| `pydantic.functional_validators` | `AnyType`, `FreeModelBeforeValidator`, `FreeModelBeforeValidatorWithoutInfo`, `ModelBeforeValidator`, `ModelBeforeValidatorWithoutInfo`, `ModelWrapValidator`, `ModelWrapValidatorWithoutInfo` |
| `pydantic.json_schema` | `AnyType`, `CoreRef`, `DefsRef`, `Examples`, `GenerateJsonSchema`, `JsonRef`, `JsonSchemaKeyT`, `PydanticJsonSchemaWarning`, `SkipJsonSchema`, `model_json_schema`, `models_json_schema` |
| `pydantic.version` | `version_info` |
| `pydantic.warnings` | `ArbitraryTypeWarning`, `TypedDictExtraConfigWarning`, `UnsupportedFieldAttributeWarning` |
| `pydantic_settings.sources` | `ConfigFileSourceMixin`, `DEFAULT_PATH`, `DefaultSettingsSource`, `DotenvType`, `ENV_FILE_SENTINEL`, `PathType`, `PydanticBaseEnvSettingsSource`, `PydanticModel`, `read_env_file` |

## Upgrade and completion rules

- Pin the two package versions together. Treat an added, removed or moved symbol, changed default or changed signature as a reviewed compatibility decision.
- Include inherited behavior, documented generic parameters, configuration combinations, serialization mode and validation path. An export count alone cannot demonstrate compatibility.
- Separate unsupported host semantics from missing portable features. Keep remote secret sources unavailable until the native transport and authentication gates pass. Surface their capability status before reading secrets.
- Report counts per contract for pending, matched, incompatible and host-specific entries. Preserve unresolved differences when computing totals.
