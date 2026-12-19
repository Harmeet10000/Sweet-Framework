# How Sweet checks a verification claim

[Architectural review](requirements.md#architectural-review)

[Run a pilot](../../../verification/README.md) · [Find a target](../../../verification/verification-status.md) ·
[Read the requirements](requirements.md) · [Choose a task](tasks.md)

The unit of evidence is **one named property under stated assumptions**. A component
can have passing model checks, an incomplete implementation and no refinement proof
simultaneously. Preserve all three facts. The [archived draft](../../../docs/history/formal-verification-methodology/design.md)
contains superseded CI flags and illustrative proofs that can give false positives.
Use the runnable files linked below as templates.

## Evidence contract

| Claim | Evidence required | What is still open |
|---|---|---|
| Specified | Source, property ID, scope, owner, assumptions and expected observation | Whether the model admits the intended events |
| Model checked | Finite configuration, explored states, non-vacuity witness and a rejected mutation | Other bounds, hidden state, actual code and compiler behavior |
| Theorem proved | Definition, named theorem, complete build, statement review and permitted axioms | Whether the definitions describe Sweet |
| Implementation validated | Exact model and implementation inputs, observations and first mismatch or complete comparison | All histories beyond the tested set |
| Implementation proved | Checked simulation covering initialization, steps, stuttering and observables. For progress also map fairness | Trust boundary between the implementation semantics, compiled code and hardware |

Keep these facts independent. A bounded TLC pass counts for that configuration only.
The [requirements matrix](requirements.md#component-verification-assignment) describes
the required methods. The [status index](../../../verification/verification-status.md) reports
what is available today.

Store source mappings with each claim. Pin model assumptions, finite bounds, named implementation revision, dependency digest and command. Distinguish isolated fixture replay from production observations. Require non-vacuity and a deliberately broken counterpart.

## Select a method

* **Z3** checks [fixed-width allocation](../../../verification/smt/allocation.smt2) for an aligned base, 16-byte alignment and eight-byte elements. Compare with widened arithmetic, require a real padded success and a wrapping witness. This is a solver result about a formula. It establishes no compiler correspondence.
* **Request ownership first.** [Request](../../../verification/tla/Request.tla) checks a single generation change. Actions 1–4 are finish, disconnect, timeout and shutdown. Actions 5–8 are write, release, broker confirmation and cancellation acknowledgement. The [fixture](../../../verification/replay/request.mojo) independently computes seven observations after every reachable prefix. Logical cleanup ends the waiter. Buffer retirement has a distinct guard.
* **Jobs and timers.** [Jobs](../../../verification/tla/Jobs.tla) assumes eventual authoritative transaction recovery and a live worker. Confirm stale acknowledgement after a discarded session. [Timer](../../../verification/tla/Timer.tla) requires dispatch under fairness and a bounded stall. Change that assumption before generalizing lateness.


* **TLA+ and TLC** for interleavings, temporal obligations, crash boundaries and
  protocol state. A small finite alphabet with two distinct values can catch reordering
  that a one-value test misses. Every added dimension consumes exploration budget.
* **Lean** for arithmetic over arbitrary sizes, inductive structures, preservation and
  explicit cost functions. Start with a definition and a theorem a reviewer can falsify
  on paper. Keep the pilot dependency-free. The learning cost is in specifying the
  representation, operation semantics and lemmas precisely.
* **Mojo replay** for behavior specific to the compiler, API and implementation. Keep
  the observer outside `src/`. Use the [N1 boundary](../sweet-api-framework/native-migration.md)
  for shipped dependencies. Measure latency, RSS, allocator calls and throughput with
  the [benchmark profiles](../sweet-api-framework/implementation-roadmap.md#performance-gate).
  A proof of counted work does not predict wall-clock time.
* **Combined example.** Check lease interleavings with TLC, prove an epoch lemma in
  Lean and replay delayed completion events on Mojo. Require that each part uses the
  same meaning of owner, event identity, retirement and reuse.

## Integration with Sweet AX

Publish property IDs, owners, assumptions, status, command and controls through the
[AX invariant registry](../sweet-agent-experience/invariant-registry.md). Translate
supported counterexamples to the [shared replay format](../sweet-agent-experience/deterministic-replay.md).
Keep unsupported or incomplete traces as evidence gaps. The [waiter pilot](../sweet-agent-experience/experiments/README.md)
connects TLC to an isolated Mojo fixture. Its result cannot promote the production worker.

## Queue replay

**Task 6 · Req 2.4–6.** [Ring.tla](../../../verification/tla/Ring.tla) and
[Ring.cfg](../../../verification/tla/Ring.cfg) are the executable sequential specification.
Each attempt is put(1), put(2) or take. Explore all prefixes of length zero through
eight. There are 1 + 3 + … + 3⁸ = 9,841 histories. The terminal self-loop is allowed
only when the history budget is exhausted. An intentional [deadlock](../../../verification/tla/Deadlock.tla)
in a separate model must still fail.

| Abstract observable | [Mojo adapter](../../../verification/replay/queue.mojo) over [LogQueue](../../../src/sweet/logging/queue.mojo) |
|---|---|
| `fifo` | Contents of `slots[(read + i) % capacity]` in order, values "1" and "2", plus `size()` |
| Accepted put / rejected put | `enqueue` returns true / false, encoded 3 / 0 |
| Successful take / empty take | `dequeue` returns the value / None, encoded 1 or 2 / 0 |
| Rejected count | `dropped_count` after each attempt |
| Model-only fields | Publication and reclamation remain abstract. Worker-local cursors use period 2C |

The logical sequence updates from the attempted operation and its own length. It never
enables a ring action. `Agreement` checks occupancy and every occupied slot.
`CorrectEffect` checks outputs and drop accounting. Cursor arithmetic uses period 2C,
slot arithmetic period C. Reverting both to C loses the full/empty distinction.
History 4, two puts of 1, exposes this even though occupancy modulo C remains below C.

TLC emits the post-state of each history. The driver decodes the history ID in Mojo
and replays from an empty queue. Child ID = 3 × parent ID + operation number, with
take numbered 3. Require all IDs exactly once. A missing suffix fails the comparison.
Use history 13 for a full-queue rejection, 5 for distinct contents, 18 for FIFO order
and put/take repeated four times for cursor wrap. Only drop-on-full at capacity two is
covered. The existing false branch evicts an entry. It cannot serve as evidence for
blocking mode. The worker also copies the queue at construction. Worker integration
and shared storage require their own evidence.

### Publication and progress

[Publication.tla](../../../verification/tla/Publication.tla) removes the bounded history and
explores a cyclic graph for two slots and two values. The producer writes before
publishing. The consumer observes before releasing. An unread or observed slot stays
owned until release. The model assumes atomic, ordered state transitions. Demonstrate
the actual release/acquire edges and counter widths once a Mojo SPSC ring exists.

| Property | Assumptions and witness | Falsification |
|---|---|---|
| Ring.Agreement, CorrectEffect | Atomic attempts, a full queue and an empty take | Alias the cursor periods |
| Publication.Published | No fairness needed for safety. A published slot holds its logical value | Publish before initialization |
| Publication.HeadRetires | A continuously enabled consumer eventually observes and releases. Every nonempty head eventually advances | Remove release fairness and inspect the stuttering trace |
| HttpBoundary.FirstBoundary | Ordered reads over the six fixtures, including an incomplete prefix | Forget a partial match on a new read |
| Arena.reset_invalidates, reuse_invalidates | Natural epochs, initially live view and new epoch | Keep the old epoch |

This registry covers the pilots. For a new temporal goal show that its premise is
reachable. Disable its progress mechanism and retain the resulting execution. Avoid
proving progress by assuming the very response or cleanup being checked.

## HTTP boundary

**Task 7 · Req 3.1–4.** [HttpBoundary.tla](../../../verification/tla/HttpBoundary.tla) chooses
a wire fixture and nondeterministically exposes more bytes. `cursor` advances through
available bytes only. A four-state prefix length plus a terminal match is compared
with direct subsequence search. A split immediately after CR exercises the lost-prefix
control. The model stops at the first terminator. This covers delimiter preservation,
leaving start lines, lengths, chunking, trailers, EOF policy, pipelining and buffer
leases open. The [header model](../../../verification/tla/Headers.tla) separately explores pairs of framing tokens. The [projection](../../../verification/replay/http.mojo) expands L into Content-Length and T into chunked transfer coding. Seven field sequences and eighteen fixed-body read boundaries are compared to the native decoder. A header is one atomic model token. Compare only at suspension and completion, since feed steps inside a single read are unobservable to the caller.
Check full input against arbitrary splits and compare the precise unread suffix.

## Arena theorems

**Task 8 · Req 4.1–3.** [Sweet.Arena](../../../verification/lean/Sweet/Arena.lean) models
successful reservation and reset of one abstract block. `reserve_live` relates the
returned range to the new cursor and capacity. `reset_invalidates` and
`reuse_invalidates` rule out stale views even if identical offsets are allocated again.
Review the signatures and [axiom inventory](../../../verification/lean/Audit.lean). Quantification
over natural numbers excludes machine overflow. No raw pointers or deinitializers occur
in this model. Add a reset cost recurrence over returned blocks and cleanup actions
before claiming a complexity bound. The [Mojo cursor](../../../src/sweet/memory/arena.mojo) checks arithmetic, owner, arena identity and epoch. The owning pool must supply distinct identities. It has no backing allocator.

## Readiness and lifecycle

[Readiness](../../../verification/tla/Readiness.tla) models two pending bytes at epoch 42. One stale epoch 41 event and one transient refusal can occur in either order. [The projection](../../../verification/replay/readiness.mojo) calls the same generation predicate and write cursor as [epoll](../../../src/sweet/reactor/epoll.mojo). Each prefix must have the same offset and pending, closed or completed state. Stale acceptance and premature completion must each fail their own invariant. This correspondence excludes kernel scheduling, socket creation, real cancellation and allocation.

[Lifecycle](../../../verification/tla/Lifecycle.tla) checks two providers, a possible interruption during boot, one dependent caller, an inherited deadline and a one-shot payload. Its four controls independently break release order, drain safety, deadline propagation and retry eligibility. A weak fairness assumption enables progress. Matching implementation transitions are still required.

## Route lookup

[Sweet.Router](../../../verification/lean/Sweet/Router.lean) models an uncompressed trie keyed by bytes. `registered` covers any byte list, `sibling_preserved` protects other branches and `lookup_bound` bounds node visits by path length plus one. Each child access costs one abstract edge traversal. The theorem excludes the cost of implementing a child map, allocating the trie and decoding paths. The [audit](../../../verification/lean/RouterAudit.lean) rejects any reported axiom dependency. Reversing the chosen branch invalidates the registered handler theorem. Counting two visits per edge invalidates the bound. Apply the proofs to a concrete router only after establishing the corresponding representation and cost relation.

## Evidence record

Copy this block to `verification/mappings/<task>.md` for each new mapping.
Use one row per property if the implementation has several independent obligations.

```md
# Task number and stable property name
- Requirement and observable behavior
- Formal file, configuration or theorem, domain and bounds
- Source file and symbol, or missing implementation and blocking task
- State relation, initial state and observable step correspondence
- Internal steps, clock, environment, memory-order and fairness assumptions
- Positive witness, failing mutation, expected diagnostic and minimized trace
- Exact replay command, tool versions and input hash
- Evidence obtained, open gaps and change that invalidates this result
```

## CI contract

The [workflow](../../../.github/workflows/verification.yml) runs the local PR profile. Hosted execution remains unverified. Run the same
commands from a clean checkout. Publish failure traces even on timeout. TLC invocations
use an isolated directory, one worker and a 60-second process limit. Keep deadlock
detection on. The [TLC options](https://docs.tlapl.us/using:tlc:start) describe why
`-deadlock` would suppress this check. For Lean build in a fresh Lake directory and
inspect [axiom dependencies](https://lean-lang.org/doc/reference/latest/ValidatingProofs/).
A green build with an admitted theorem is insufficient.

Invalidate evidence on changes to code, transitive imports, assumptions, bounds, tools,
flags, controls or mappings. The pilot fingerprint identifies inputs for reproduction.
It is not a CI cache key. Never promote a missing, timed-out, stale or skipped check.
Require a clean rerun of every negative control before trusting any future cache.
