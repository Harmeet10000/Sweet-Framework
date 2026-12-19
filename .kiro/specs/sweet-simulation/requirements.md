# Deterministic simulation

1. Drive real state transitions through substitute ports for time, entropy, network, storage, leases, scheduler, memory, sinks and shutdown. Record choices and causal predecessors.
2. Preserve the first violating invariant while removing independent events. Replay data in isolation. Fail closed on missing, corrupted, unrecognized or redacted decisions.
3. Include crash and recovery, deadline inheritance, cancellation after submission, lost confirmation, duplicate execution, stale leases and release notifications.

Read the [design](design.md) and [acceptance tasks](tasks.md). The [evidence contract](../formal-verification-methodology/design.md) applies to each claim.

## Bounded adversarial schedules

For stateful owners, generate a reproducible schedule over a declared subset of
faults per run. Rotate subsets across seeds so frequent cancellation cannot mask
rare lease expiry, lost acknowledgements or generation wrap. Compare observable
history with an independent sequential model under the same clock and authorized
inputs. Preserve seed, enabled faults and minimized transition sequence. Include a
no-fault control and keep replay isolated from real providers.

## Architectural review

### Scheduled execution (requirements 1 and 3)

- **Identity** — A run includes its initial state, fault set, seed and ordered decisions. A slot number can recur across distinct generations.
- **Authority** — Only the simulated scheduler advances virtual time. Check the operation generation on delivery, even if the original waiter has vanished.
- **Ownership** — Substitute ports retain submitted buffers and pending completions. Cancellation releases the waiter’s interest while the port still owns cleanup.
- **Lifetime** — Retire each buffer at its matching release event. A write completion alone may leave a release pending.
- **Evidence (hypothetical)** — Reuse slot 7 for generation 42 and deliver generation 41’s confirmation. Waking 42 or abandoning 41’s release would disprove the model.

### Replay and reduction (requirement 2 and bounded adversarial schedules)

- **Identity** — A minimized history preserves the first violated invariant and its causal predecessors. The seed alone cannot identify a reduced schedule.
- **Authority** — Replay consumes recorded decisions through isolated ports. A missing decision stops replay before any live fallback.
- **Ownership** — The reducer owns candidate histories and retains the original witness separately.
- **Lifetime** — Discard a candidate that removes the original violation or exposes a different first failure. Keep the original available through reduction.
- **Evidence (hypothetical)** — Removing a release causes an earlier timeout. Reporting that shorter trace as a witness for the original premature reuse would be wrong.
