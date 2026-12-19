# Mojo HTTP Server Specification: Formal Verification Review

*Saved 2026-12-19, 12:25 (Asia/Kolkata). An external review of the two drafts in this
folder, [Volume 1](<Mojo HTTP Server Specification v0.1 (Draft).md>) and
[Volume 2](<Mojo HTTP Server Specification Volume 2 (Draft).md>). The owner pasted it from an
assistant outside this repository. Everything after the rule below is kept verbatim,
including its closing offer and its one `[VERIFY …]` marker. It is advice about drafts, not a
specification: nothing in it amends `.kiro/specs/**`, and the two drafts it reviews are not
specifications of record either ([source-of-truth handoff](SOURCE-OF-TRUTH-HANDOFF.md), §1).*

## Checked when saving

Observations by the saving session. They are not part of the review.

**1. What the review refers to.** `INT-Q-03` and `INT-URING-07` are in Volume 2, part D.
`I-1` to `I-11` and section 14 are in Volume 1. `Appendix E` is the 90-day plan in Volume 2.
None of these identifiers appears under `.kiro/specs/` or in any other tracked file.

**2. The sample model does not run as written.** In `Recheck` the `UNCHANGED` clause omits
`q`, so the action leaves it unassigned. TLC (TLA+ tools 1.7.4) stops with "Successor state
is not completely specified by action Recheck … The following variable is not assigned: q"
after 23 states. Adding `q` to that one clause is the only change needed:

```tla
Recheck == /\ cpc = "recheck"
           /\ IF q > 0 THEN cpc' = "drain" ELSE cpc' = "sleep"
           /\ UNCHANGED <<q, pending, sig, ppc, produced>>
```

With that change the review's claims about the model hold. Each run used
`CONSTANT MaxItems = 3`, `SPECIFICATION Spec` and `INVARIANT NoLostWakeup`.

| Run | TLC result |
|---|---|
| Corrected model, deadlock checking off (`-deadlock`) | "No error has been found"; 73 distinct states |
| Corrected model, deadlock checking on | "Deadlock reached", as the review says |
| Consumer drains before clearing the flag, no re-check | "Invariant NoLostWakeup is violated"; an 8-state trace: Push, Flag, Wake, Drain, Push, Flag, Clear |
| Same broken order, re-check kept | "No error has been found"; 100 distinct states |
| Corrected model at `MaxItems` 1, 2 and 6 | "No error has been found"; 7, 30 and 262 distinct states |

The counterexample is the lost wakeup. The second `Flag` sees the flag still set and sends no
signal, then `Clear` puts the consumer to sleep with one item in the ring.

**3. What this repository already has** for each of the review's five recommendations.

| Review's recommendation | In this repository today |
|---|---|
| 1. Deterministic simulation with invariant checkers | `verification/simulation/` (`scenario.py`, `virtual.py`), run through `verification/sweet simulate`; one minimized trace in `verification/regressions/` |
| 2. Differential fuzzing of the parser | `verification/replay/http.mojo` compares 25 bounded observations with the native decoder; the ten-million-input differential gate is an open release gap in `verification/registry/targets.json`. `llhttp` is no longer in the tree (N1); `vendor/llhttp` is an ignored local checkout. |
| 3. TLA+ models of concurrent protocols | 20 modules in `verification/tla/`, including `ParkSafety`, `IdempotencyFence`, `Lifecycle`, `Seqlock` and `Pipeline` |
| 4. Trace validation | `verification/replay/*.mojo` fixtures and `verification/sweet replay`; `.kiro/specs/formal/verification-status.md` (2026-12-13) records 5 of 26 registered claims bound to an implementation symbol and none with a checked refinement |
| 5. Proofs for small kernels | Lean 4 and Z3 (`verification/lean/`, `verification/smt/`). Dafny, Quint and Apalache appear nowhere in the repository. |

The run commands are in `verification/README.md`.

---

## Short answer

Formal verification is worth it here, but only for specific pieces of this system. It does not prove your Mojo code correct. No verifier I know of targets Mojo, so you would verify models of your design and then check that your code matches those models. Used that way, it finds bugs that testing rarely does.

My recommendation, in order of payoff:

1. Deterministic simulation with invariant checkers (already in V1 section 14). It finds most bugs.
2. Differential fuzzing of the parser, with a property that parsing split input gives the same result as parsing it whole.
3. TLA+ models of a few concurrent and distributed protocols.
4. Trace validation, which connects the models to the real code.
5. Full proofs for tiny kernels, only if you want them.

## Where it catches real bugs in this system

| Bug class in your design | Technique | Why it fits |
|---|---|---|
| Parser disagreement and smuggling | Differential fuzzing against llhttp and httparse; split-point property; exhaustive enumeration of all short inputs over a small alphabet | The parser is a pure function with a spec. Cheap and very high payoff |
| Lost wakeups and queue races (INT-Q-03) | TLA+ model, then randomized interleavings in the simulator | Races hide from tests and are small enough to model |
| Slot reuse while io_uring operations are in flight (INT-URING-07) | TLA+ or simulation with in-flight counters | The same hazard as epoll's stale fd events, but worse |
| Refresh-token rotation, idempotency keys, rate-limit leases, leader election | TLA+ with crashes, timeouts and an adversary | These are distributed protocols with crash windows |
| Shutdown and drain (listener close, in-flight writes, LB deregistration) | TLA+ or simulation | Orderings across several actors |
| Liveness: a connection that never closes, a timer lost during cascade | TLA+ liveness with fairness; a simulator invariant 'every connection closes within T of last activity' | Testing rarely catches 'never happens' |
| Overflow and bounds in length parsing | Boundary property tests; SMT or bounded model checking on a reference port | Small functions, very high stakes |
| Memory safety in unsafe code | Sanitizers, fuzzing, keeping unsafe code tiny | Not formal verification, but the right tool |
| Algorithmic DoS (input that makes you burn CPU or memory) | Fuzzing with a cost oracle: input bytes versus work done | A property of the whole parser, not one input |

Three concrete bugs a model would likely expose in your spec:

- **Full-duplex backpressure deadlock.** A client uploads a large body while the server writes a large response. Both stop reading because their output queues are full, and neither makes progress. Only timeouts break it, so the model shows you need a rule for this case.
- **Idempotency lock expiry.** The lock TTL expires while the handler is still running, a retry takes the lock, and the side effect happens twice. A model with a clock forces you to add fencing.
- **The refresh-token grace window.** Returning the same successor to anyone who presents the old token within 10 to 30 seconds also hands new tokens to a thief who stole it. A model with an attacker role shows this is a deliberate trade-off, and you can then decide the window size on purpose.

## How to do it on a system that already exists

1. **Write the invariants down as checkable statements.** V1 I-1 to I-11 and the connection state table are most of this already. Examples: no write after close; every accepted connection reaches Closed; exactly one response or close per request; queues never exceed their bounds.
2. **Model the protocol, not the code.** Use TLA+ (the TLC model checker, or Apalache for symbolic checking). The Quint language is a more approachable syntax on the same ideas. Model the connection lifecycle first (states, events, timers, hang-up, shutdown), then the distributed protocols. Models are 100 to 300 lines. Always include crashes, restarts, message loss or delay, and where relevant an adversary.
3. **Connect the model to the code with trace validation.** Make the simulator and real runs emit JSON event traces (state transitions, queue operations). Write a small checker that replays each trace against the model's transition rules. A mismatch means either a bug in the code or a wrong model, and both are worth finding. This is the step that keeps a model from drifting into fiction.
4. **Keep an executable oracle.** Port the framing decision function and the ring-buffer index math to Dafny, which compiles to Go and which you already know. Prove those small kernels there, then differential-test the Mojo versions against the generated Go. This is practical code-level verification without verifier support for Mojo.
5. **Make every bug permanent.** Each bug becomes a regression test and, where it fits, a new invariant in the model.

## A model you can run today: the wake protocol (INT-Q-03)

```
---------------- MODULE WakeProtocol ----------------
EXTENDS Naturals
CONSTANT MaxItems
VARIABLES q, pending, sig, cpc, ppc, produced
vars == <<q, pending, sig, cpc, ppc, produced>>

Init == /\ q = 0 /\ pending = FALSE /\ sig = FALSE
        /\ cpc = "sleep" /\ ppc = "idle" /\ produced = 0

\* Producer: push to the ring, then separately test-and-set the flag and signal
Push == /\ ppc = "idle" /\ produced < MaxItems
        /\ q' = q + 1 /\ produced' = produced + 1 /\ ppc' = "flag"
        /\ UNCHANGED <<pending, sig, cpc>>
Flag == /\ ppc = "flag" /\ ppc' = "idle"
        /\ IF pending THEN UNCHANGED <<pending, sig>>
           ELSE (pending' = TRUE /\ sig' = TRUE)
        /\ UNCHANGED <<q, cpc, produced>>

\* Consumer, correct order: wake, clear flag, drain, re-check
Wake    == /\ cpc = "sleep" /\ sig /\ sig' = FALSE /\ cpc' = "clear"
           /\ UNCHANGED <<q, pending, ppc, produced>>
Clear   == /\ cpc = "clear" /\ pending' = FALSE /\ cpc' = "drain"
           /\ UNCHANGED <<q, sig, ppc, produced>>
Drain   == /\ cpc = "drain" /\ q' = 0 /\ cpc' = "recheck"
           /\ UNCHANGED <<pending, sig, ppc, produced>>
Recheck == /\ cpc = "recheck"
           /\ IF q > 0 THEN cpc' = "drain" ELSE cpc' = "sleep"
           /\ UNCHANGED <<pending, sig, ppc, produced>>

Next == Push \/ Flag \/ Wake \/ Clear \/ Drain \/ Recheck
Spec == Init /\ [][Next]_vars

\* A sleeping consumer with no signal must never leave work in the ring
NoLostWakeup == (cpc = "sleep" /\ ppc = "idle" /\ ~sig) => q = 0
=======================================================
```

Run it in TLC with `MaxItems = 3`, `NoLostWakeup` as an invariant, and deadlock checking off (the system legitimately stops after the last item). It should pass. Then break it: swap the order so the consumer drains before clearing `pending`, and delete `Recheck`. TLC prints a short counterexample, which is the lost-wakeup interleaving. Note that `Recheck` alone also rescues the buggy order, so the two defenses overlap. A model can tell you which one is load-bearing, and the code comment can then say so.

## Other things worth your focus

- **A one-page threat model** (STRIDE-style) for the server and the auth service before you build. It decides which of the verification targets above matter most.
- **Run the runbooks.** Hold a game day where you actually kill Redis, roll back a deploy, and send SIGTERM under load. Untested runbooks are fiction.
- **Get real traffic early.** A thin slice behind Caddy with shadow or canary traffic (V2 Appendix E) finds more bugs per week than any proof.
- **Have someone else read the parser and auth code.** Fresh eyes on those two areas beat self-review.
- **Keep a bug ledger.** For each bug record its class, how it was found, and what invariant or test now covers it. After a few months it tells you where to invest next.
- **Resist scope.** The specs describe far more than one person should build at once. Depth on a small core beats breadth.

## Non-obvious details

- **Model the environment more carefully than the code.** Most protocol bugs live in assumptions about the world: clocks that jump, messages that arrive twice, a crashed process that restarts mid-operation. Give the model those behaviors first.
- **Liveness is where models earn their keep.** Safety ('nothing bad happens') is also testable. 'Something good eventually happens' needs a fairness assumption in the model, and forcing yourself to state which fairness you rely on often exposes a missing timeout.
- **Small scope finds most bugs.** Models with 2 to 3 connections, 2 to 3 items and 2 crashes catch the large majority of design bugs. Do not model production scale.
- **A proof is only as good as its spec.** If your RFC reading is wrong, the proof proves the wrong thing. That is why differential testing against independent parsers (llhttp, httparse) is valuable even next to a verified kernel: independence catches your misreadings.
- **Check how Mojo's compiler checks fit.** Its ownership rules are real guarantees about aliasing and lifetimes, but they say nothing about your protocol invariants. Treat them as one extra layer, not as verification of your design. [VERIFY exactly which guarantees hold with unsafe pointers]

I can write TLA+ models for the connection lifecycle or the refresh-token rotation protocol next, with the specific invariants and an adversary, if you want to start there.
