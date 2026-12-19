# Verification tooling for agents design

[Architectural review](requirements.md#architectural-review)

[The developer driver](../../../verification/tooling/gate.py) is an external pilot. It reads the literal users.get declaration, follows the AX provider snapshot and reports dependency paths, a source digest and required invariant IDs. CreateUser remains a declared fixture. Unsupported operations fall back to all obligations. Use the [Mojo command](../../../tools/sweet/cli.mojo) for the compiled example only. Production must derive effects directly from the operation declaration and evaluate both graph revisions. The [AX plan](../sweet-agent-experience/tasks.md) owns editor, codemod, documentation, evaluation and performance work.

From the repository root run `verification/sweet effects CreateUser`. See the [runner](../../../verification/README.md) for setup and limitations.
