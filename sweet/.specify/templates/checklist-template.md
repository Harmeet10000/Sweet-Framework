# [CHECKLIST TYPE] Checklist: [FEATURE NAME]

**Purpose**: [Brief description of what this checklist covers]
**Created**: [DATE]
**Feature** — [Package and stable criterion anchor in requirements.md]

## Scope and evidence

- [ ] CHK001 Does each finalized decision identify its owner, affected behavior, applicable evidence and outstanding gaps?
- [ ] CHK002 Does each binding reference resolve to a live specification or governance principle? Label evidence, provenance and navigation separately.
- [ ] CHK003 Can each proposed check detect a specific failure? Cover local behavior and integration boundaries where applicable, including a negative case and a behavior to preserve.

## Memory Ownership & Lifetime *(sweet constitution II)*

- [ ] CHK004 Does every new value in the spec/plan have a stated owner, allocation tier, and free point?
- [ ] CHK005 Are error and cancellation paths defined and identical to the success path for reclamation (INV-M7)?
- [ ] CHK006 Is any zero-copy view's scope documented, with copy-out at tier boundaries (INV-M5)?

## Allocation & Zero-Copy *(sweet constitution III)*

- [ ] CHK007 Is the hot-path allocation budget stated with a number (target 0 heap allocations per request)?
- [ ] CHK008 Does every hot-path allocation site draw from a budgeted pool/arena (INV-M6)?

## Performance Targets & Measurement *(sweet constitution III/IV)*

- [ ] CHK009 Are latency/throughput/memory targets concrete numbers tied to a named workload?
- [ ] CHK010 Does the measurement method satisfy the variance-first rules (per-op timing, median AND variance, 3% stdev gate, no hello-world benchmarks)?

## Observability Coverage *(sweet constitution V)*

- [ ] CHK011 Do new operations emit conforming log records (sweet-logger INV-LOG-1..10 — dynamic values copied, no arena pointers in slots)?
- [ ] CHK012 Are metric labels CardinalityGuard-valid and record paths allocation-free?
- [ ] CHK013 Are request-path records correlated via trace_id/span_id where applicable?

## Evidence & Citation Integrity *(sweet constitution IX)*

- [ ] CHK014 Does every non-trivial claim cite .kiro/specs/ or docs/research/ (number + section)?
- [ ] CHK015 Are numbers labeled [measured] / [est.] / [design] with basis?
- [ ] CHK016 Do the plan and dependency record preserve the ratified pin and Flare study scope?

## Toolchain Vocabulary Currency *(sweet constitution I)*

- [ ] CHK017 Do artifacts use verified Mojo 1.x vocabulary (def; (imm)/mut/var/out/deinit/ref; Pointer; StringSpan; alloc(Layout)) with no stale 0.26-era spellings?
- [ ] CHK018 Does each required Modular API, including every member and indirect use, have a stable marker on the reviewed pin? Is all work without evidence held under S1?

## Agent experience *(sweet constitution XIV)*

- [ ] CHK019 Does the change identify affected operations, invariant owners and conservative fallback for unknown impact?
- [ ] CHK020 Do CLI, documentation and editor facts agree with the declaration, including failures, ownership and unsupported capabilities?
- [ ] CHK021 Are checks reproducible offline, proposed edits revision-bound and traces redacted with external effects isolated?
- [ ] CHK022 Are correctness, context, time, edits, runtime cost and missing evidence reported per `.kiro/specs/sweet-agent-experience/agent-evaluations.md`?

## Architectural review

- [ ] CHK023 Does each significant contract answer identity, authority, ownership, lifetime and evidence, with a reason for any inapplicable dimension?
- [ ] CHK024 Does each contract identify an observable counterexample and separate planned checks from actual results?

## Requirement language

- [ ] CHK025 Is the EARS+ or RFC-style choice clear for each section, with one authoritative statement per obligation?
- [ ] CHK026 Do EARS+ criteria name a responsible actor and observable response under the relevant conditions? Do RFC-style sections define uppercase BCP 14 keywords and explain exceptions and optional behavior?

## Notes

- Check items off as completed: `[x]`
- Add comments or findings inline
- Link to relevant resources or documentation
- Items are numbered sequentially for easy reference
