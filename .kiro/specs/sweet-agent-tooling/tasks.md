# Verification tooling for agents acceptance

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) · implementation held.** Only design,
external verification and observation of existing artifacts are active. All Mojo work
below, including spikes, waits for per-API stable evidence.

- [x] Exercise the external pilot with `verification/sweet effects CreateUser`.
- [x] Resolve users.get from the AX declaration and expose forward dependency paths.
- [ ] Replace fixture effects with signed-off snapshots. Explain reverse dependency paths for removal, rename and stale snapshots.
- [ ] Guarantee identical CLI and editor results, error envelopes and authority checks on real applications. Measure the eight agent tasks.
- [ ] Add both a positive witness and a failing control to the PR profile. Attach the changed input digest, exact observation, command and remaining release gaps.
