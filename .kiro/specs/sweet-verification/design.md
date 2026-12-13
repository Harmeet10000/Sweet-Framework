# Verification and release evidence design

The [invariant index](../../../verification/registry/invariants.json) joins [assumptions](../../../verification/registry/assumptions.json) by target. [Targets](../../../verification/registry/targets.json) map declared effects to obligations. The run digest covers selected runtime sources, examples, tooling, packaging manifests, workflow files, architecture specs and lockfiles. Unit and integration suites are excluded. Reports include per-claim evidence hashes, assumptions and replay commands. A descriptor is a claim to check. A passing tool invocation alone cannot promote an implementation.

Use TLC for temporal behavior, Lean for inductive claims, Z3 for machine arithmetic and Mojo differential fixtures for observable behavior. Keep the sequence oracle for queues, scalar decoder for SIMD, linear route matcher for compiled dispatch, heap for timers, checked arithmetic for arenas, schema interpreter for validation and independent wire fixtures for PostgreSQL. Report mismatches by first differing observation.

From the repository root run `verification/sweet verify --quick`. See the [runner](../../../verification/README.md) for setup and limitations.
