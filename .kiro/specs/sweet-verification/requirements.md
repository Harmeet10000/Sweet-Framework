# Verification and release evidence

1. Register stable property IDs, owner, precise predicate, human claim, scope, preconditions, witnesses, mutation and source mapping. Record revision, dependency fingerprint, command and observed result on each run.
2. Separate specified, model checked, theorem proved, implementation validated and implementation proved. A result applies only to its stated bounds. Reject skipped required checks, stale mappings, admitted proofs and unexpected failures.
3. Preserve minimized regressions. Each optimized implementation needs an independent reference and named policy deviations. Require a reviewed change when assumptions, bounds or the denominator change.

Read the [design](design.md) and [acceptance tasks](tasks.md). The [evidence contract](../formal-verification-methodology/design.md) applies to each claim.
