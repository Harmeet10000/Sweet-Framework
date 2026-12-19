# Architecture checks acceptance

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) · implementation held.** Only design,
external verification and observation of existing artifacts are active. All Mojo work
below, including spikes, waits for per-API stable evidence.

- [x] Exercise the external pilot with `verification/sweet verify --quick`.
- [ ] Use resolved Mojo syntax for generated imports and multi-line aliases. Test wrapper and re-export bypasses.
- [ ] Test request borrows with negative builds, disabled logging with counted work and public removals against external consumers.
- [ ] Add both a positive witness and a failing control to the PR profile. Attach the changed input digest, exact observation, command and remaining release gaps.
