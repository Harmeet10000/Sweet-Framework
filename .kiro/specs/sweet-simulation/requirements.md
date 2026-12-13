# Deterministic simulation

1. Drive real state transitions through substitute ports for time, entropy, network, storage, leases, scheduler, memory, sinks and shutdown. Record choices and causal predecessors.
2. Preserve the first violating invariant while removing independent events. Replay data in isolation. Fail closed on missing, corrupted, unrecognized or redacted decisions.
3. Include crash and recovery, deadline inheritance, cancellation after submission, lost confirmation, duplicate execution, stale leases and release notifications.

Read the [design](design.md) and [acceptance tasks](tasks.md). The [evidence contract](../formal-verification-methodology/design.md) applies to each claim.
