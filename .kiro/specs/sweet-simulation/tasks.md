# Deterministic simulation acceptance

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) · implementation held.** Only design,
external verification and observation of existing artifacts are active. All Mojo work
below, including spikes, waits for per-API stable evidence.

- [x] Exercise the external pilot with `verification/sweet replay verification/regressions/stale-confirmation.json`.
- [x] Enumerate the complete 880-order bounded scenario and minimize the three mutant failures. Exercise synthetic wall jumps, stalls and recovery with `verification/sweet simulate --seed 847291 --workers 2 --virtual-time 60s`.
- [ ] Run identical worker state transitions under real and simulated ports. Compare per-step effects with the TLC request observer.
- [ ] Exercise real worker ports under starvation, fragmented reads, partial sends, exhaustion, backpressure, sink failures and partial startup. Compare recovery with real transaction observations.
- [ ] Reject incomplete captures, diagnose the first divergent resource and benchmark disabled capture overhead.
- [x] Add both a positive witness and a failing control to the PR profile. Attach the changed input digest, exact observation, command and remaining release gaps.
