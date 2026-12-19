# Deterministic simulation design

[Architectural review](requirements.md#architectural-review)

The [pilot](../../../verification/simulation/scenario.py) uses slot 7 and generations 41 and 42. One worker loses the caller while another confirms owned work. Separate write completion from memory retirement. Trigger stale delivery, premature retirement and wrong-lease controls independently. Keep [the minimized regression](../../../verification/regressions/stale-confirmation.json) as data. A reduced prefix can establish a safety violation only.

Adopt the [AX event format](../sweet-agent-experience/deterministic-replay.md) before incident import. The synthetic format is narrower. A replay must never invoke arbitrary callbacks, real payments, network operations or commands from an input file.

From the repository root run `verification/sweet replay verification/regressions/stale-confirmation.json`. See the [runner](../../../verification/README.md) for setup and limitations.

The small graph is exhaustively enumerated in every profile. Report unique seed orders separately from the 880 reachable full orders. The [second trace format](../../../verification/simulation/virtual.py) adds monotonic scheduling, wall-clock discontinuities, worker stalls, partial write progress, cancellation, lost commit reply, restart, authoritative recovery and lease replacement. The clock is synthetic. Replay regenerates the ordered decisions, verifies the digest and reports the first divergent event. The separate readiness adapter projects bounded histories onto real Mojo decisions. Production fault injection and redacted incident import remain open.
