# Formal verification requirements

Start with the [agent guide](../../../verification/README.md) and [implementation plan](tasks.md).

## Introduction

This document defines the requirements for a formal verification methodology integrated into the Sweet high-performance API framework development lifecycle. Sweet targets sub-millisecond latency, million+ RPS throughput, and employs advanced patterns including thread-per-core architecture, incremental scalar parsing with bounded borrowing, and Railway Oriented Programming. Given these ambitious performance and correctness targets, formal verification provides machine-checked proofs of correctness properties that cannot be achieved through testing alone.

The methodology establishes verification approaches across four domains: concurrent/distributed components, protocol correctness, performance guarantees, and end-to-end system properties. It leverages TLA+/TLC for protocol state machines and concurrent algorithms, and Lean 4 for verified data structures and mathematical correctness proofs.

[N1](../sweet-api-framework/native-migration.md) keeps verification tools outside the
Sweet runtime. Replay model traces against Mojo implementations using data fixtures.
Record bounds, model version and implementation revision with each result. A bounded
model check alone cannot establish correctness of compiled code.

## Glossary

- **Formal_Verification**: The use of mathematical methods to prove or disprove the correctness of a system with respect to a formal specification.
- **TLA+**: Temporal Logic of Actions, a formal specification language for describing and reasoning about concurrent and distributed systems.
- **TLC**: TLA+ Model Checker, a tool for checking TLA+ specifications.
- **Lean_4**: A dependently typed programming language and theorem prover.
- **Safety_Property**: A property stating that "bad things never happen" (e.g., no deadlocks, no invalid states).
- **Liveness_Property**: A property stating that "good things eventually happen" (e.g., requests complete, messages deliver).
- **Invariant**: A condition that must always hold true throughout system execution.
- **Linearizability**: A correctness condition for concurrent objects where operations appear to execute atomically at some point between their invocation and response.
- **Railway_Oriented_Programming (ROP)**: A functional programming pattern for handling errors as explicit tracks in the control flow.
- **SPSC_Ring_Buffer**: Single-Producer Single-Consumer lock-free ring buffer for inter-thread communication.
- **SIMD**: Single Instruction Multiple Data, a parallel processing approach.
- **Zero_Copy**: A technique where data is not copied between memory regions, instead passing references.
- **io_uring**: Linux asynchronous I/O interface using ring buffers for submission and completion queues.
- **WebSocket_Manager**: Component managing WebSocket connections per RFC 6455.
- **SSE_Broadcaster**: Server-Sent Events broadcasting component.
- **Timing_Wheel**: A data structure for efficient timer management using hashed buckets.
- **Memory_Arena**: A memory allocation strategy where all allocations in an arena are freed together.
- **Radix_Trie_Router**: HTTP route matching using radix trie data structure.
- **Verification_Artifact**: A formal specification, proof, or model checking result that provides evidence of correctness.
- **CI_Verification_Gateway**: Automated verification step in the CI/CD pipeline that blocks merging if verification fails.

## Requirements

### Requirement 1: Verification Methodology Foundation

**User Story:** As a framework developer, I want a structured verification methodology, so that I can systematically prove correctness properties of critical Sweet components.

#### Acceptance Criteria

1. THE Formal_Verification_Methodology SHALL define four verification domains: Concurrent_Distributed, Protocol_Correctness, Performance_Guarantees, and End_To_End_System_Properties
2. THE Formal_Verification_Methodology SHALL assign TLA+/TLC to Concurrent_Distributed and Protocol_Correctness domains where state machine reasoning is primary
3. THE Formal_Verification_Methodology SHALL assign Lean_4 to Performance_Guarantees domain for verified data structures and complexity proofs
4. THE Formal_Verification_Methodology SHALL record the five independent evidence categories below for each named claim
5. THE Formal_Verification_Methodology SHALL require Implementation_Proved evidence for all safety-critical components identified in the verification targets

---

### Requirement 2: Concurrent/Distributed Component Specifications

**User Story:** As a framework developer, I want formal specifications for concurrent components, so that I can verify absence of deadlocks, race conditions, and consistency violations.

#### Acceptance Criteria

1. WHEN the WebSocket_Manager specification is created, THE TLA+_Specification SHALL model connection lifecycle states including: HANDSHAKE_WAITING, HANDSHAKE_SENT, HANDSHAKE_COMPLETE, ACTIVE, CLOSING, CLOSED
2. Check handshake state ordering in TLC. Use independent RFC 6455 vectors to test the implementation's header, key and accept bytes.
3. Require no unintended deadlocks under the declared environment. Mark legitimate terminal states explicitly. Demonstrate a successful handshake and an interrupted close.
4. Model SPSC slot reuse, publication, observation and reclamation separately. State the memory ordering and finite cursor assumptions. Treat the [atomic queue pilot](../../../verification/tla/Ring.tla) as the sequential contract.
5. Check occupancy against an independent sequence of accepted values. Verify FIFO contents and dequeue results, full and empty distinction, no silent overwrite and repeated wrap. A modulo-capacity-only cursor mutation must fail.
6. For drop-on-full, reject exactly once, count the rejection and preserve queued values. For blocking mode require off-reactor use, bounded waiting and explicit cancellation. Check each mode independently.
7. WHEN the SSE_Broadcaster specification is created, THE TLA+_Specification SHALL model the hashed timing wheel for keep-alive scheduling
8. WHEN the SSE_Broadcaster specification is created, THE TLA+_Specification SHALL prove the timing wheel maintains correct firing order for scheduled events
9. Model [Redis Pub/Sub](https://redis.io/docs/latest/develop/pubsub/) with at-most-once delivery and possible loss during disconnect. Require a durable transport for replay commitments.
10. Separate local acceptance, uncertain commit and confirmed durable enqueue. Model retry limits, crash recovery, lease generations, stale acknowledgements and duplicate effects.
11. For confirmed jobs, state clock, storage, worker and fairness assumptions under which they eventually finish or exhaust retries. Check safety without assuming eventual availability.

---

### Requirement 3: Protocol Correctness Specifications

**User Story:** As a framework developer, I want formal specifications for protocol implementations, so that I can verify compliance with HTTP, WebSocket, and SSE RFCs.

#### Acceptance Criteria

1. Model the scalar Mojo HTTP/1.1 parser, including start lines, headers, body framing, chunk boundaries, trailers, incomplete input, completion and errors.
2. Check the supported RFC 9112 profile under bounded input splits. Require identical boundaries, failures and unread suffix for the same wire bytes. Exercise Sweet's strict framing rejections.
3. Check that every live view has a live lease and every retained or fragmented copy fits its budget. Include two messages sharing a receive slot.
4. Gate optional SIMD on equivalence to scalar parsing at vector tails and split delimiters. Replay the same fixtures against both Mojo paths per G-PARSE.
5. WHEN the WebSocket_Frame_Parser specification is created, THE TLA+_Specification SHALL model frame parsing states including: OPCODE, LENGTH_SHORT, LENGTH_EXTENDED, MASK_KEY, PAYLOAD, COMPLETE
6. WHEN the WebSocket_Frame_Parser specification is created, THE TLA+_Specification SHALL prove correct unmasking of client-originated frames per RFC_6455
7. WHEN the WebSocket_Frame_Parser specification is created, THE TLA+_Specification SHALL prove the frame boundary invariant: partial frames are correctly buffered and reassembled
8. WHEN the SSE_Event_Formatter specification is created, THE TLA+_Specification SHALL model chunked encoding state transitions
9. WHEN the SSE_Event_Formatter specification is created, THE TLA+_Specification SHALL prove zero-copy formatting preserves event data integrity
10. Model baseline epoll readiness, partial transfers, stale generations, cancellation and buffer retirement. Separately model submission and completion queues for optional direct io_uring.
11. For io_uring track each operation by slot and generation. Retire its storage exactly once after its terminal event and any required buffer release. A separate cancellation completion cannot free original storage.
12. Cover the probed operations and flags Sweet enables, including multiple events per operation when applicable. Replay unsupported-feature selection before startup.

---

### Requirement 4: Performance Guarantee Specifications

**User Story:** As a framework developer, I want formal proofs of performance complexity, so that I can verify that implementations meet latency and throughput targets.

#### Acceptance Criteria

1. Prove a cost bound from the actual reset algorithm. Distinguish the fixed cursor update from cleanup callbacks and block returns. Include the cost of each callback.
2. Prove successful allocations are aligned, disjoint and in bounds, including checked arithmetic for the target word size. Failure preserves live allocations and state.
3. Prove stale views cannot become live through reset and reuse. State how finite epochs are quarantined at wrap. Connect abstract view validity to Mojo access checks before making a memory safety claim.
4. Count path bytes, branch comparisons and fallback exploration. Prove a linear bound only for the supported route grammar and representation under explicit fan-out and backtracking limits.
5. WHEN the Radix_Trie_Router specification is created, THE Lean_4_Proof SHALL prove all registered routes are reachable via correct path matching
6. WHEN the Radix_Trie_Router specification is created, THE Lean_4_Proof SHALL prove the trie invariant: no route is shadowed by a more general route unless explicitly intended
7. Bound insertion and cancellation for a named representation. Include lookup, cascade, overflow and re-bucketing costs. Distinguish worst case from amortized work.
8. Prove no early firing and model tick rounding separately from callback dispatch latency. Include stalls and an explicit per-turn service budget.
9. Check eventual dispatch for eligible, uncancelled timers under clock progress, finite work and fair service. State cancellation ordering at the deadline.

---

### Requirement 5: End-to-End System Properties

**User Story:** As a framework developer, I want formal specifications for system-wide properties, so that I can verify request-response integrity and error handling completeness.

#### Acceptance Criteria

1. Per admitted request, require at most one final response commit, one terminal outcome and one cleanup under the stated progress assumptions. Peer loss can prevent delivery. Permit interim responses.
2. Associate responses with request identities and preserve pipelined ordering. Require a valid header decision before an interim response. Never dispatch a rejected request to a handler.
3. A timeout detaches its waiter. After final commit close or end the stream safely. Retire pending I/O independently before reusing storage.
4. Check declared failures across composed operations. Only earlier successful stages supply capabilities. A failed acquisition unwinds previous acquisitions once in reverse order.
5. Reject unmapped failures at composition time. Explicit recovery may handle a tag. Check error mapping and cancellation separately.
6. Unrecovered tags propagate to the declared boundary. Match middleware, validation and handler failure paths to operation metadata and generated fixtures.
7. WHEN the Linearizability specification is created, THE TLA+_Specification SHALL prove concurrent operations on shared state appear atomic
8. WHEN the Linearizability specification is created, THE TLA+_Specification SHALL prove linearization points exist for each concurrent operation
9. Check eventual termination of admitted work under named scheduler, clock, peer and I/O progress assumptions. Include refusal, cancellation and shutdown traces.
10. Check eventual retirement after all borrowers and kernel operations finish. Reject early reuse and stale delivery unconditionally.

---

### Requirement 6: Specification-to-Implementation Mapping

**User Story:** As a framework developer, I want clear traceability from specifications to implementations, so that I can verify that proofs correspond to actual code.

#### Acceptance Criteria

1. WHEN a TLA+_Specification is completed, THE Verification_Artifact SHALL include explicit mappings from specification variables to implementation types
2. WHEN a Lean_4_Proof is completed, THE Verification_Artifact SHALL include docstrings linking proved theorems to implementation functions
3. WHEN a specification is updated, THE Verification_Artifact SHALL require implementation mapping review before merge
4. WHEN Implementation_Proved evidence is required, THE Verification_Artifact SHALL prove correspondence between specification and implementation using refinement relations
5. THE Specification_Registry SHALL maintain a bidirectional index between specification elements and implementation modules
6. WHEN a specification is modified, THE CI_Verification_Gateway SHALL identify all affected implementation files for review

---

### Requirement 7: CI/CD Integration

**User Story:** As a framework developer, I want automated verification in the CI/CD pipeline, so that I can catch specification violations before they reach production.

#### Acceptance Criteria

1. The proposed CI gate SHALL run the registered bounded TLC targets with deadlock checks enabled. Prove the runner detects intentional deadlock and each target-specific mutation.
2. Require clean Lean builds, an explicit theorem inventory and an axiom audit. Fail on missing goals, unfinished proofs, unexpected axioms or empty targets.
3. WHEN model checking exceeds 60 seconds, THE CI_Verification_Gateway SHALL report timeout with guidance on state space reduction
4. WHEN a proof fails, THE CI_Verification_Gateway SHALL report the failing theorem and counterexample if available
5. Publish diagnostics on success and failure. Missing tools, exceeded bounds and timeouts are inconclusive and cannot satisfy a gate.
6. Begin with uncached checks. Any future TLC result cache SHALL include all modules, config, models, flags, tool digests, controls, mapping and relevant implementation inputs.
7. Any future Lean cache SHALL include toolchain, Lake inputs, imported modules, audit and theorems. Recheck cached evidence against the required goals.
8. Record cache provenance on every reuse. Reject missing or stale evidence. Changes to a negative control or bound must cause a miss.

---

### Requirement 8: Verification Artifact Storage

**User Story:** As a framework developer, I want a structured repository for verification artifacts, so that I can maintain and evolve specifications alongside implementations.

#### Acceptance Criteria

1. THE Verification_Repository SHALL be located at `verification/` within the Sweet repository
2. THE Verification_Repository SHALL organize TLA+ specifications in `verification/tla/` subdirectory
3. THE Verification_Repository SHALL organize Lean 4 proofs in `verification/lean/` subdirectory
4. THE Verification_Repository SHALL organize verification reports in `verification/reports/` subdirectory
5. WHEN a verification artifact is created, THE Verification_Repository SHALL include a README.md documenting the artifact's purpose and status
6. WHEN a verification artifact is updated, THE Verification_Repository SHALL update the README.md with modification date and summary
7. Track each component's evidence and next missing obligation in [verification-status.md](../../../verification/verification-status.md). A checked model, theorem, mapping, replay and checked refinement are distinct records.

---

### Requirement 9: Learning-Oriented Documentation

**User Story:** As a solo developer, I want learning-oriented documentation for verification techniques, so that I can build expertise while implementing the methodology.

#### Acceptance Criteria

1. THE Verification_Documentation SHALL include a "Getting Started with TLA+ for Sweet" guide with Sweet-specific examples
2. THE Verification_Documentation SHALL include a "Getting Started with Lean 4 for Sweet" guide with Sweet-specific examples
3. THE Verification_Documentation SHALL include worked examples for each verification target component
4. THE Verification_Documentation SHALL include a troubleshooting guide for common specification errors
5. THE Verification_Documentation SHALL include patterns for common Sweet verification scenarios: state machines, ring buffers, protocol parsers
6. WHEN a new verification pattern is discovered, THE Verification_Documentation SHALL be updated with the pattern description
7. THE Verification_Documentation SHALL include a glossary linking verification terms to Sweet implementation concepts

---

### Requirement 10: Verification Coverage Metrics

**User Story:** As a framework developer, I want verification coverage metrics, so that I can track progress and identify gaps in the verification effort.

#### Acceptance Criteria

1. Report completed specifications over all registered obligations, including blocked and deferred rows in the denominator.
2. Report bounded model checks and Lean theorem coverage separately with their bounds, assumptions and target counts.
3. Report mapping, implementation replay and checked refinement independently. A missing implementation can never count as mapped or refined.
4. WHEN coverage falls below 100% for Implementation_Proved components, THE Coverage_Tracker SHALL report a warning
5. THE Coverage_Tracker SHALL generate a coverage report in Markdown format for documentation
6. Generate status from matching evidence once the coverage tracker exists. Until then maintain a dated hand-reviewed snapshot and attach the fresh run report separately.

---

### Requirement 11: Tool Selection Rationale Documentation

**User Story:** As a framework developer, I want documented rationale for tool selections, so that I can understand why specific verification approaches are appropriate for each domain.

#### Acceptance Criteria

1. WHEN TLA+ is selected for a component, THE Tool_Rationale_Document SHALL document the state machine complexity and temporal property requirements
2. WHEN Lean 4 is selected for a component, THE Tool_Rationale_Document SHALL document the mathematical proof requirements and complexity guarantees
3. THE Tool_Rationale_Document SHALL include comparison criteria: expressiveness, learning curve, CI integration, community support
4. THE Tool_Rationale_Document SHALL include guidance for choosing between TLA+ and Lean 4 for boundary cases
5. WHEN a tool selection changes, THE Tool_Rationale_Document SHALL document the reason for the change

---

### Requirement 12: Incremental Verification Strategy

**User Story:** As a solo developer, I want an incremental verification strategy, so that I can start with high-impact specifications and expand coverage over time.

#### Acceptance Criteria

1. Phase 1 starts with request lifecycle, cancellation and retirement. Follow with arena, queue, HTTP and effect composition.
2. Phase 2 covers routing, timer deadlines, transactions, leases and shutdown.
3. Phase 3 covers optional completion backends only after readiness conformance. Check linearizability with each concurrent primitive.
4. Phase 4 covers WebSocket, SSE and optional distributed adapters when selected. Redis requires a concrete use case.
5. WHEN a Phase_N specification is completed, THE Incremental_Strategy SHALL enable verification of dependent Phase_N+1 specifications
6. THE Incremental_Strategy SHALL allow parallel development of independent specifications within the same phase

---

### Requirement 13: Error Handling in Verification

**User Story:** As a framework developer, I want clear handling of verification failures, so that I can diagnose and fix specification or implementation bugs.

#### Acceptance Criteria

1. WHEN model checking finds a counterexample, THE Verification_Report SHALL include the complete execution trace leading to the violation
2. WHEN a proof fails, THE Verification_Report SHALL include the proof state at the point of failure
3. WHEN a verification timeout occurs, THE Verification_Report SHALL suggest state space reduction techniques
4. WHEN a specification inconsistency is detected, THE Verification_Report SHALL identify the conflicting constraints
5. WHEN an implementation diverges from specification, THE Verification_Report SHALL identify the specific operations that violate the specification
6. THE Verification_Report SHALL categorize failures as: specification_bug, implementation_bug, tool_limitation, or resource_exhaustion

---

### Requirement 14: Temporal Property Specifications

**User Story:** As a framework developer, I want to express temporal properties, so that I can verify liveness and fairness conditions.

#### Acceptance Criteria

1. WHEN specifying liveness properties, THE TLA+_Specification SHALL use the `<>` (eventually) operator to express eventual completion
2. WHEN specifying safety properties, THE TLA+_Specification SHALL use the `[]` (always) operator to express invariants
3. WHEN specifying fairness conditions, THE TLA+_Specification SHALL use weak_fairness or strong_fairness as appropriate
4. THE Temporal_Property_Registry SHALL document all temporal properties for each component
5. WHEN a temporal property is proved, THE Verification_Artifact SHALL include the proof strategy used

---

### Requirement 15: Refinement Verification

**User Story:** As a framework developer, I want to verify implementation refinement of specifications, so that I can trust that implementations correctly realize the abstract specifications.

#### Acceptance Criteria

1. For Implementation_Proved provide a machine-checked simulation relation over a specified implementation semantics with initialization, step preservation, stuttering, observable outputs and any required progress transfer. Record the trusted link to the compiled program and its limits.
2. WHEN a specification is refined, THE Refinement_Proof SHALL prove all specification invariants are preserved by implementation
3. WHEN a specification is refined, THE Refinement_Proof SHALL prove all specification operations are implemented with correct behavior
4. THE Refinement_Proof SHALL use stepwise refinement where intermediate specifications bridge abstract and concrete levels
5. WHEN implementation changes, THE CI_Verification_Gateway SHALL re-validate refinement proofs

---

### Requirement 16: Integration with Sweet Development Workflow

**User Story:** As a framework developer, I want verification integrated with my development workflow, so that specifications evolve alongside implementations naturally.

#### Acceptance Criteria

1. WHEN a new component is designed, THE Development_Workflow SHALL require a verification plan before implementation
2. WHEN implementation begins, THE Development_Workflow SHALL suggest specification templates for the component type
3. WHEN a bug is discovered, THE Development_Workflow SHALL require specification update or proof of specification coverage before fix
4. WHEN a feature is complete, THE Development_Workflow SHALL require verification status update in `verification-status.md`
5. THE Development_Workflow SHALL support specification-first development: write specification, verify, then implement
6. THE Development_Workflow SHALL support implementation-first discovery: implement, extract specification, then verify

---

## Evidence categories

| Evidence | Minimum record |
|---|---|
| Specified | ID, owner, English claim, executable predicate, assumptions, revision, dependencies and implementation mapping or explicit gap |
| Model checked | Configuration, finite bounds, fairness, complete exploration, positive witness and rejected control |
| Theorem proved | Definitions, statement, domain, replayable proof or decidable query, trusted checker, axiom audit where applicable |
| Implementation validated | Named build, actual symbol, reference and observed histories or differential inputs including a failing control |
| Implementation proved | Checked correspondence under Req 15, stated implementation semantics and trusted boundary |

A mapping is metadata. A replay validates only the compared histories and code. Count fixtures separately from implementation evidence. Preserve a minimal counterexample, witness, exact verification command and machine-readable status per claim. Require implementation proof for safety-critical claims before marking them proved.

## Component verification assignment

Use the following order even where older task numbers differ. The [index](../../../verification/verification-status.md) describes current evidence. These methods specify work still required.

| Order | Target | Methods and release obligation |
|---|---|---|
| 1 | Request lifecycle, cancellation and resource retirement | TLC, controlled scheduler and real worker histories |
| 2 | Arena | Lean, fixed-width SMT and concrete allocator differential |
| 3 | SPSC queue | TLC, FIFO replay, atomic ordering and linearizability |
| 4 | HTTP and epoll | Framing model, fragmentation, reuse and protocol differential |
| 5 | Effect composition | Graph oracle, negative compilation and actual dispatch |
| 6 | Router | Reference matcher, generated cases and counted work |
| 7 | Timers | TLC, heap differential and dispatch theorem |
| 8 | PostgreSQL transaction | Commit uncertainty model and integration faults |
| 9 | Durable queue | TLC, lease reuse and crash recovery |
| 10 | Startup and shutdown | Provider order, partial acquisition, drain and process simulation |
| 11 | Optional io_uring | Operation retirement model and kernel tests |
| 12 | WebSocket, SSE and optional distributed adapters | Protocol-specific models and differential fixtures |

## Release enforcement and provenance (draft)

- **EV-ASSERT-1.** Gates on access, integrity and untrusted lengths must survive release
  optimization. A removable assertion may duplicate a check, never replace it.
- **EV-ASSERT-2.** Reject invalid input with an explicit typed failure. An impossible
  internal state follows the defect path, preserving any outstanding Abort and cleanup.
- **EV-ASSERT-3.** Record the surviving enforcement point and release profile per rule.
  A release build without debug checks must still reject an unauthorized request.
- **EV-IND-1…5.** Count independent observations by original experiment lineage.
  Three citations of one run count once. Digests establish byte identity only. Record the
  observed binary, backend, kernel, limits and workload. Name a counterexample or
  controlled intervention for each critical claim. Attribute reviews to actual people
  or tools with time and scope, leaving missing reviews explicitly absent.

## Architectural review

### Model, refinement and evidence class (requirements 1–6, 10, 12, 14–16)

- **Identity** — A claim binds a property to a model, assumptions, bounds and refinement target. A proof of a model and a check of one implementation carry distinct scopes.
- **Authority** — A checker supports only the stated property within the explored domain. Extending it to concrete behavior requires an explicit mapping and corresponding evidence.
- **Ownership** — The component owner identifies production transitions and failure semantics. The model author maintains abstractions, witnesses and refinement obligations.
- **Lifetime** — Revisit the mapping when a concrete transition changes. Retain the previous result for its original model and scope.
- **Evidence (hypothetical)** — A model retires storage at write completion while the concrete backend still owes a release. A model pass reported as proof of safe reuse would expose a missing refinement step.

### Release enforcement and provenance (requirements 7–9, 11, 13, EV-ASSERT-1–3, EV-IND-1–5)

- **Identity** — Track the original run, binary, profile, checker, inputs and workload. Multiple citations can share a single observation.
- **Authority** — Only surviving release checks can support a release enforcement claim. Missing or failed tooling leaves an explicit gap.
- **Ownership** — The runner records artifacts and errors. The reviewer attributes sources and bounds conclusions to the observed configuration.
- **Lifetime** — Preserve the trace and assumptions with the original report. Reassess applicability on a profile, binary or enforcement change.
- **Evidence (hypothetical)** — Remove debug assertions and submit an unauthorized request. Acceptance would refute the release claim even if three reports cite the same passing debug run.
