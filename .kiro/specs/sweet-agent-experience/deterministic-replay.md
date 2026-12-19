# One event history for simulation, counterexamples and incidents

[Architectural review](requirements.md#architectural-review)

A history describes external choices and observed transitions for one declared scenario.
The same handler and state machine run with substitute ports and a manual clock.
Never grant a recording authority to open a connection or select an executable.

## Format and validation

| Record | Required fields |
|---|---|
| Header | Schema, scenario and initial state, operation ID, graph and model digests, build profile, scheduler algorithm and seed, clock units, redaction policy, completeness |
| Event | Sequence, logical tick, worker, typed kind, originating operation and resource identity, slot and generation, predecessor IDs, bounded synthetic input or fixture reference and observable result |
| Footer | Event count, dropped or omitted fields, final observation, expected property and content digest |

Use canonical UTF-8 JSON with explicit lengths and bounded nesting for interchange.
Reject unknown required fields, unknown effects, duplicate keys, gaps, replayed IDs,
invalid transitions, unexpected epochs, unsupported clocks, corrupted data and excess
bytes before execution. Verify compatibility at the original revision before replaying
on a change. Report model or code drift explicitly. A digest detects accidental change.
Authenticity requires a separately trusted source. Never trust a digest as permission.

## Simulation and replay

1. Pin the operation, compiler profile, scenario, substitute graph and initial resource
   ledger. Virtualize monotonic and civil time, entropy, scheduling, socket readiness,
   partial reads and writes, DNS, database transactions, job acknowledgements, memory
   exhaustion and shutdown. Forbid uncontrolled clock, randomness, filesystem or network.
2. Generate a legal schedule from a seed, or consume exact events. Resolve equal-time
   choices by a recorded tie-break. Include per-worker order and synchronization edges.
   A seed alone cannot reconstruct events after scheduler changes.
3. Assert invariants after each step. Compare the first observable divergence by sequence
   and owner. Check single terminal outcome, cleanup, refusal, resource retirement,
   publication and commit semantics separately. Report incomplete and unsupported cases.
4. Translate a model counterexample by an explicit mapping from actions to events.
   Preserve the original checker output. Reject unmapped steps. Minimize by removing
   causally independent subsequences while maintaining legality, initial state and
   the same failure ID. Commit minimized data, a failing control and the repaired replay.
5. For a production incident, resolve only allowlisted fixture references. Automatically
   create an isolated local replay job only under an explicit capture policy with resource
   and retention limits. Never retry real writes, payments, jobs or external calls.
   If redaction removed a required decision, classify the recording as partial and
   request a synthetic reproducer. No automatic upload or source patching.

## Recording budget

Default off. Record fixed-size owned events per worker into a bounded ring. Drop and
count overflow, mark the affected history incomplete and preserve application progress.
No request pointers, tokens, headers, bodies, SQL parameters, raw identifiers or stack
addresses. Use local surrogate IDs. Apply size, TTL, access and deletion policy to the
artifact. Measure enabled capture independently at normal load and overload.

## Reproduced witness

[Waiter.tla](experiments/Waiter.tla) initializes a pending generation-1 write. TLC's
mutant times out the waiter, reassigns it to generation 2 and delivers the late write to
generation 2. The [translator](experiments/traces.py) emits a restricted two-event
format with the slot and original generation in the header. The [Mojo adapter](experiments/replay.mojo)
detects the same error and still retires the write on the corrected path. Reversing the
order delivers to generation 1. This is a fixture with fixed initial state, no payload
and no external I/O. Full incident capture and general trace minimization remain open.
