# Validator implementation sequence

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) · implementation held.** Only design,
external verification and observation of existing artifacts are active. All Mojo work
below, including spikes, waits for per-API stable evidence.

- [x] Freeze two reference versions and generate the [surface and cases](../../../verification/differential/pydantic/oracle.py). These records describe upstream behavior only.
- [x] Assign the [pinned top-level exports](port-matrix.md) to contract groups and list class members, configuration keys and additional submodule entry points.
- [ ] Review submodule scope, signatures and interactions. Map every record to V1–V7 or S1–S5 with a Mojo symbol, evidence and an owner. Fail on a new unmapped export or changed option.
- [ ] Implement V1–V2 in `src/sweet/validation/{schema,validator}.mojo`. Compare the five record cases including missing and explicit null. Mutate allow into ignore.
- [ ] Implement V3–V4 against the shared JSON codec. Compare smart and left-to-right union selection, strict conversion pairs and hook order. Mutate tie breaking.
- [ ] Implement V5–V7 in `src/sweet/validation/{serialize,json_schema,adapter}.mojo`. Snapshot both schemas, status diagnostics and unsupported capabilities. Force subclass leakage and invalid references.
- [ ] Implement S1–S2 in `src/sweet/config/settings.mojo`. Compare the six precedence steps and nested overlays with the reference. Mutate deep merge into replacement.
- [ ] Implement S3–S5 in `src/sweet/config/{sources,cli,snapshot}.mojo`. Run isolated provider failure, CLI, stale reload and redaction tests. Block remote providers until N1 review.
- [ ] Differential test each public feature and supported intersection. Publish unresolved differences and performance by profile. Require independent review before parity claims.

Run from the root with an isolated reference environment. Use `--record` only for an intentional baseline change and review both JSON diffs.

```sh
ref=$(mktemp -d)
pixi run --locked python -m venv "$ref"
"$ref/bin/pip" install -r verification/differential/pydantic/requirements.txt
"$ref/bin/python" verification/differential/pydantic/oracle.py
```
