# Verification and release evidence acceptance

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) · implementation held.** Only design,
external verification and observation of existing artifacts are active. All Mojo work
below, including spikes, waits for per-API stable evidence.

- [x] Register the bounded [pipeline](../../../verification/tla/Pipeline.tla) and both fault controls. Run `python3 verification/check.py pipeline` without Mojo.
- [ ] Review all direct and transitive API markers under S1. The [compiler audit](../../../verification/tooling/stability.py) collects reasons to hold work. No silent build grants clearance.
- [x] Exercise the external pilot with `verification/sweet verify --quick`.
- [x] Require per-claim positive observations and controls and retain replay paths, evidence digests and source hashes. Validate the symbol names of the five implementation mappings.
- [ ] Bind every registered claim to exact symbols, freshness, per-claim observations and non-vacuity evidence. Fail on a surviving mutation.
- [ ] Exercise the CI workflow on a clean runner. Add cross-platform, static archive, late-load and benchmark gates before enabling release.
- [x] Add both a positive witness and a failing control to the PR profile. Attach the changed input digest, exact observation, command and remaining release gaps.

## Evidence selection and coverage

- [ ] For [V-EVID-01…02](requirements.md#evidence-by-failure-mode) map a local boundary, a cross-adapter failure and a durable effect to the required forms of evidence. Preserve planned, unavailable, stale and observed outcomes separately.
- [ ] For V-SPEC-01…03 show that removing an integration case leaves a visible gap even when local coverage stays constant. Include a policy criterion without a formal invariant in the denominator.
