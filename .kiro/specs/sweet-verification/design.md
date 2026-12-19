# Verification and release evidence design

[Architectural review](requirements.md#architectural-review)

The [invariant index](../../../verification/registry/invariants.json) joins [assumptions](../../../verification/registry/assumptions.json) by target. [Targets](../../../verification/registry/targets.json) map declared effects to obligations. The run digest covers selected runtime sources, examples, tooling, packaging manifests, workflow files, architecture specs and lockfiles. Unit and integration suites are excluded. Reports include per-claim evidence hashes, assumptions and replay commands. A descriptor is a claim to check. A passing tool invocation alone cannot promote an implementation.

Use TLC for temporal behavior, Lean for inductive claims, Z3 for machine arithmetic and Mojo differential fixtures for observable behavior. Keep the sequence oracle for queues, scalar decoder for SIMD, linear route matcher for compiled dispatch, heap for timers, checked arithmetic for arenas, schema interpreter for validation and independent wire fixtures for PostgreSQL. Report mismatches by first differing observation.

From the repository root run `verification/sweet verify --quick`. See the [runner](../../../verification/README.md) for setup and limitations.

## Criterion identity and invalidation

The draft trace joins a requirement to many obligations and an obligation to many
requirements. Resolve each anchor against both revisions. Hash the ordered, length-framed
UTF-8 records of ID, normative block (LF line endings), applicable linked clauses and
sorted obligation mappings. Include the oracle and fixture digests for the selected
claim alongside the run digest. Exclude navigation, comments outside the block and
unrelated examples. Missing, duplicate or cyclically unresolved references block reuse.

A change from `<` to `≤` must invalidate a result even with identical sources and fixtures.
Changing an unrelated caption must preserve it. Removing an edge leaves a gap on the
old criterion, even if the remaining suite passes. Renaming a path preserves the ID.
