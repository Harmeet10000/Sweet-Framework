# Agent experience implementation plan

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) · implementation held.** Only design,
external verification and observation of existing artifacts are active. All Mojo work
below, including spikes, waits for per-API stable evidence.

Read [the architecture](design.md), then run [the pilots](experiments/README.md).
All proposed paths below are repository-relative. Earlier checkmarks cover fixtures only.
The [master roadmap](../sweet-api-framework/implementation-roadmap.md#agent-experience-gates)
owns release order. Each product task ends with a negative fixture, observed evidence,
remaining limitations and a clean replay command. Keep new shipped code Mojo-only.

## 0. Tested decisions

- [x] Compile three descriptor variants and compare projected fields, status behavior and object code. Reject a deliberately corrupted Denied mapping in every variant.
- [x] Reject stale, ambiguous, overlapping and misdirected edits. Require idempotent preview and compatible schema versions.
- [x] Compare 600 selection queries against an independent oracle and force conservative fallback for incomplete inputs.
- [x] Preserve former consumers across a removed graph edge. Confirm editor and CLI parity, reject two stale actions and test position translation.
- [x] Convert a real TLC counterexample into bounded data and replay two schedules against a faulty and corrected Mojo fixture.
- [x] Measure one focused context projection and deterministic CLI responses. Keep live evaluations open.

## Milestone 1 · One operation

- [ ] **1. AX-01, AX-10.** Extend `src/sweet/ax/manifest.mojo`. Join actual typed users.get declaration, dispatch, schemas and source map. Prove metadata-only edits preserve code and equality of wire responses with inspection. Include compiler and memory profiles.
- [ ] **2. AX-02, AX-03, AX-08.** Add `src/sweet/ax/query.mojo`, `diagnostics.mojo` and `tools/sweet/cli.mojo`. Implement discover, inspect, explain, docs, check, test and diff per [manifest](operation-manifest.md). Snapshot human and machine output. Test malformed input, mixed versions, no network, no provider acquisition and canary secret exclusion.
- [ ] **3. AX-04, AX-07.** Add `src/sweet/ax/impact.mojo` and `registry.mojo`. Import package obligations into two immutable snapshots. Implement verified check selection. Delete and rename a shared dependency, invalidate a capability and test an unknown edge against full recomputation.

## Milestone 2 · One worker

- [ ] **4. AX-03, AX-04.** Implement `tools/sweet/lint.mojo` with boundary, lifetime and unused API checks. Prove aliases, generated imports and external consumers cannot cause unsafe removal. Connect SW301 to the N1 release audit.
- [ ] **5. AX-06, AX-07.** Add `src/sweet/testing/simulation.mojo`, `history.mojo` and `tests/ax/replay.mojo`. Replace the isolated waiter with real worker dispatch, controlled time, cancellation, partial I/O and overload. Translate a checked model trace. Require the same failure ID, exact retirement and negative controls.

## Milestone 3 · Application workflow

- [ ] **6. AX-05, AX-08.** Implement `tools/sweet/language_service.mojo` and `migrate.mojo`. Verify editor parity, version races and multibyte ranges. Scope edits to unambiguous descriptor fields. Hold general semantic renames for stable symbol and syntax APIs. Inject a conflicting edit and a mid-apply failure, then verify safe recovery.
- [ ] **7. AX-06, AX-08, AX-10.** Add bounded opt-in capture in `src/sweet/observability/recorder.mojo`. Complete substitutes for DNS, transactions, uncertain commits, receipts and shutdown. Refuse partial, sensitive or malformed traces. Measure saturation and off/on runtime costs.

## Milestone 4 · Evaluation and release

- [ ] **8. AX-09, AX-10.** Build isolated task variants in `tests/ax/evals/`, an independent scorer and the mutation campaign. Run [E1–E8](agent-evaluations.md), archive anonymized evidence and publish failures and survivors. Re-run scale profiles and reject regressions before promotion.

## Compiled slice on 2026-12-13

- [x] Share [the descriptor](../../../src/sweet/ax/manifest.mojo) with the existing AX experiments. Project the compiled example through [the CLI](../../../tools/sweet/cli.mojo).
- [ ] Join this example to an application operation with typed providers, source digest, route capture and wire responses. Include malformed invocation envelopes, real graph edges and editor parity. Keep tasks 1–3 open until all their acceptance cases pass.

Run `pixi run --locked mojo run -I src tools/sweet/cli.mojo inspect users.get --json` and `verification/sweet verify --pr`. The [developer runner](../../../verification/README.md) covers simulation and proof commands separately from the offline Mojo CLI.
