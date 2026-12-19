# Implementation Plan: Formal Verification Methodology

[Architectural review](requirements.md#architectural-review)

**[S1](../sweet-api-framework/mojo-stability.md) · implementation held.** Only design,
external verification and observation of existing artifacts are active. All Mojo work
below, including spikes, waits for per-API stable evidence.

## Start here

Read the [runbook](../../../verification/README.md), locate the task in the [12-target index](../../../verification/verification-status.md)
and apply the [evidence contract](design.md). Paths are repository-relative. Run
`python3 verification/check.py doctor` after setup. A checked subtask denotes
only the stated artifact. CI, deeper proofs and implementation mappings remain separate.

**Start with ownership.** Follow the [normative execution order](requirements.md#component-verification-assignment). Task numbers below preserve references to the original backlog. Task 20 starts in phase 1 and spans several targets.

- [x] Check 278 request prefixes and replay seven observations on an isolated Mojo state machine. Mutate generation and retirement independently.
- [x] Add body and suffix framing to the delimiter model. Reject the stop-at-head mutation and check the bounded conflicting-header model.
- [x] Audit eleven Lean theorems, check fixed-width allocation, and exercise deadline and lease controls.
- [ ] Map worker events to request outcomes and outstanding operations. Include partial writes, peer closure, slot reuse, deadline and shutdown. Reject missing histories.
- [ ] Bind actual provider acquisition, transaction and durable acknowledgement to the same observer.

| Tasks | Files to create or extend | Completion check |
|---|---|---|
| 1–5 | `verification/{setup.sh,check.py,verification-status.md}`, `.github/workflows/verification.yml` | Run setup, doctor and all and require failing CI fixtures before enabling merge gates |
| 6 | [Ring](../../../verification/tla/Ring.tla), [Publication](../../../verification/tla/Publication.tla), their configs and [adapter](../../../verification/replay/queue.mojo) | `python3 verification/check.py ring` plus separate future concurrent implementation evidence |
| 7 | [HttpBoundary](../../../verification/tla/HttpBoundary.tla), [config](../../../verification/tla/HttpBoundary.cfg) and [native projection](../../../verification/replay/http.mojo) | `python3 verification/check.py http` plus the framing cases above |
| 8 | [Arena](../../../verification/lean/Sweet/Arena.lean) and [audit](../../../verification/lean/Audit.lean) | `python3 verification/check.py arena` with each new theorem inventoried and a failing mutation |
| 10–20 | Exact paths in the [target index](../../../verification/verification-status.md) | Register each new command in `check.py` with a required success and a specific expected failure. Run it and `all`. A command missing its target must fail |
| 22–24 | [Runbook](../../../verification/README.md), [design](design.md), [index](../../../verification/verification-status.md) | Follow documented commands in a clean checkout and compare observations |

## Additional bounded evidence

- [x] Model startup, partial acquisition, drain, one-shot consumption and deadline inheritance. Require four distinct failing controls.
- [x] Project the stale generation and write progress decisions onto the exact helpers used by the epoll worker.
- [x] Compare the native request decoder at each exposed framing boundary and for every bounded L/T field sequence.
- [ ] Complete worker capture, kernel concurrency, all protocol modes, typed schema parity and checked implementation refinement. Keep these separate from the bounded results.

## Tasks

### Phase 0: Infrastructure Setup

- [x] 1. Set up verification repository structure
  - [x] 1.1 Create `verification/{tla,lean,replay}`. Generate ignored reports at runtime. Keep guides beside the pilots.
    - _Requirements: 8.1, 8.2, 8.3, 8.4_
  - [x] 1.2 Record all 12 targets with evidence and missing implementation work in `verification-status.md`
    - _Requirements: 8.7_
  - [x] 1.3 Document scoped commands, tool pins and failure triage in `README.md`
    - _Requirements: 8.5_

- [ ] 2. Set up TLA+ tooling and CI integration
  - [x] 2.1 Create GitHub Actions workflow for TLA+ model checking
    - Provision the pinned tools via setup.sh and run the same local driver
    - Configure model check execution for all specs
    - Set a 60-second timeout per specification. Require a counterexample for each enabled mutation
    - _Requirements: 7.1, 7.3_

  - [ ] 2.2 Evaluate TLA+ caching after the uncached gate works
    - Invalidate on all Req 7.6 inputs. Change just the config or negative control and demand a miss
    - Log cached result hashes for audit
    - _Requirements: 7.6, 7.8_

  - [x] 2.3 Create [TLA+ error report template](../../../verification/failure-report.md)
    - Include execution trace format
    - Add state space reduction guidance for timeouts
    - _Requirements: 13.1, 13.3_

- [ ] 3. Set up Lean 4 tooling and CI integration
  - [x] 3.1 Initialize Lean 4 project structure
    - Create `lakefile.toml` with dependencies
    - Create `lean-toolchain` file
    - Use Sweet/, Sweet.lean and Audit.lean for the pilot
    - _Requirements: 8.3_

  - [x] 3.2 Create GitHub Actions workflow for Lean 4 proof checking
    - Use the same pinned distribution and axiom audit as setup.sh and check.py
    - Run `lake build` for proof compilation
    - Report failing theorems with proof state
    - _Requirements: 7.2, 7.4_

  - [ ] 3.3 Implement Lean 4 build caching
    - Bind any cache to Req 7.7 inputs and prove invalidation with changed imports and audit goals
    - _Requirements: 7.7_

- [ ] 4. Create coverage tracking infrastructure
  - [x] 4.1 Implement [coverage tracker](../../../verification/summarize.py)
    - Calculate specification, proof, and mapping coverage percentages
    - Generate Markdown coverage report
    - Update `verification-status.md` automatically
    - _Requirements: 10.1, 10.2, 10.3, 10.5, 10.6_

  - [x] 4.2 Add coverage warning for implementation proof gaps
    - Warn when Implementation_Proved components fall below 100%
    - _Requirements: 10.4_

  - [ ] 4.3 Create CI job for coverage report generation
    - Run after TLA+ and Lean 4 checks pass
    - Upload report as CI artifact
    - _Requirements: 7.5_

- [ ] 5. Checkpoint - Verify infrastructure setup
  - Pass the proposed workflow on a fresh checkout. Inject deadlock, stale cache, absent target, admitted theorem, missing mapping and timeout. Require nonzero exits and preserved diagnostics.

---

### Foundation references

- [ ] 6. Implement SPSC_Ring_Buffer TLA+ specification
  - [x] 6.1 Create sequential and publication TLA+ models
    - Model producer/consumer index advancement
    - Model wraparound semantics with modular arithmetic
    - Represent slots, phase-aware cursors, pending write, observed item and independent FIFO
    - _Requirements: 2.4, 2.5_

  - [ ] 6.2 Define invariants and properties
    - Check Agreement, CorrectEffect, Published and HeadRetires. Current bounded pilots cover drop mode and ordered visibility
    - Extend to off-reactor bounded waits, cancellation and finite-width rollover assumptions
    - Check a rejected put preserves contents and returns the correct disposition
    - _Requirements: 2.5, 2.6_

  - [x] 6.3 Create model check configuration
    - Use two slots, two data values and depth eight for replay. Check the publication graph to exhaustion
    - Configure deadlock checking
    - Set 60-second timeout
    - _Requirements: 7.1, 7.3_

  - [ ] 6.4 Create specification-to-implementation mapping
    - Keep the existing [sequential mapping](design.md#queue-replay). Map actual SPSC fields after implementation
    - Document atomic access requirements
    - Map `Produce` and `Consume` operations
    - _Requirements: 6.1, 6.5_

- [ ] 7. Implement HTTP_Parser_State_Machine TLA+ specification
  - [ ] 7.1 Create TLA+ specification module
    - Model scalar parser states through chunking, trailers, completion, EOF and failure
    - Define transitions for the N1 HTTP/1.1 profile under RFC 9112
    - Model epoll readiness, short reads, stale events and receive slot leases
    - _Requirements: 3.1, 3.2_

  - [ ] 7.2 Define parsing invariants
    - Check live views, bounded copies and unread suffixes across arbitrary modeled splits
    - For optional SIMD replay delimiter splits and tail cases against scalar Mojo
    - Define type constraint for valid parser states
    - _Requirements: 3.3, 3.4_

  - [ ] 7.3 Create model check configuration
    - Start with two headers, body sizes 0–2 and two messages. Record reachable states before increasing bounds
    - Exercise strict rejection paths and two messages sharing one slot
    - _Requirements: 7.1_

  - [ ] 7.4 Create specification-to-implementation mapping
    - Map TLA+ states to Mojo parser struct states
    - Replay model traces on Mojo and compare consumption, output, lease release and errors
    - _Requirements: 6.1_

- [ ] 8. Implement Memory_Arena Lean 4 proofs
  - [x] 8.1 Create single-block Lean 4 specification module
    - Define Arena with cursor, capacity and epoch and a range-based View
    - Define capacity invariant
    - _Requirements: 4.1_

  - [ ] 8.2 Bound the cost of arena reset
    - Define complexity measure
    - Count cursor changes, callbacks and returned blocks separately
    - _Requirements: 4.1_

  - [ ] 8.3 Prove memory safety invariants
    - Extend reserve_live to checked alignment, non-overlap, failed reservations and preservation of previous views
    - Extend reset_invalidates and reuse_invalidates to finite epoch quarantine and real view access
    - _Requirements: 4.2, 4.3_

  - [ ] 8.4 Create specification-to-implementation mapping
    - Map Lean `Arena` structure to Mojo implementation
    - Document allocation/deallocation functions
    - _Requirements: 6.2_

- [ ] 9. Checkpoint - Verify Phase 1 specifications
  - Replay all three pilots. Require the additional cases and mappings in 6–8. Missing implementation evidence leaves this checkpoint open.

---

### Core component references

- [ ] 10. Implement WebSocket_Manager TLA+ specification
  - [ ] 10.1 Create TLA+ specification module
    - Model connection lifecycle states: HANDSHAKE_WAITING, HANDSHAKE_SENT, HANDSHAKE_COMPLETE, ACTIVE, CLOSING, CLOSED
    - Model handshake protocol per RFC 6455
    - Define state variables for connection management
    - _Requirements: 2.1, 2.2_

  - [ ] 10.2 Define WebSocket invariants
    - Prove absence of deadlock in connection state machine
    - Verify Sec-WebSocket-Key handling
    - Verify Sec-WebSocket-Accept generation
    - _Requirements: 2.3, 2.2_

  - [ ] 10.3 Create model check configuration
    - Start with two connections. Exercise cross-connection isolation before increasing the bound
    - Configure deadlock checking
    - _Requirements: 7.1_

  - [ ] 10.4 Create specification-to-implementation mapping
    - Map TLA+ states to Mojo WebSocket manager states
    - Document handshake validation functions
    - _Requirements: 6.1_

- [ ] 11. Implement Radix_Trie_Router Lean 4 proofs
  - [x] Prove exact registration, sibling preservation and bounded node visits for the [uncompressed byte trie](../../../verification/lean/Sweet/Router.lean). Run `python3 verification/check.py router`. The compressed router, route precedence and target implementation cost remain open.
  - [ ] 11.1 Create Lean 4 specification module
    - Define `RadixTrie` structure with route nodes
    - Define route registration and lookup operations
    - _Requirements: 4.4_

  - [ ] 11.2 Prove O(path_length) lookup complexity
    - Define path length complexity measure
    - Prove lookup complexity bound
    - _Requirements: 4.4_

  - [ ] 11.3 Prove route reachability invariants
    - Prove all registered routes are reachable
    - Prove no route shadowing unless intended
    - _Requirements: 4.5, 4.6_

  - [ ] 11.4 Create specification-to-implementation mapping
    - Map Lean `RadixTrie` to Mojo router implementation
    - Document route registration functions
    - _Requirements: 6.2_

- [ ] 12. Implement Timing_Wheel_Scheduler Lean 4 proofs
  - [ ] 12.1 Create Lean 4 specification module
    - Define `TimingWheel` structure with tick buckets
    - Define timer insertion, removal, and tick operations
    - _Requirements: 4.7_

  - [ ] 12.2 Bound work for the chosen timer representation
    - Count insertion and cascades, including overflow
    - Count handle lookup, unlink and already-fired cancellation
    - _Requirements: 4.7_

  - [ ] 12.3 Prove timing correctness invariants
    - Separate due-time rounding from callback latency under stalls
    - State the progress assumptions for eligible, uncancelled timers
    - _Requirements: 4.8, 4.9_

  - [ ] 12.4 Create specification-to-implementation mapping
    - Map Lean `TimingWheel` to Mojo scheduler implementation
    - Document timer callback handling
    - _Requirements: 6.2_

- [ ] 13. Checkpoint - Verify Phase 2 specifications
  - Require targets 10–12 to have passing checks, falsifying controls, reviewed bounds and mapped evidence.

---

### Advanced verification references

- [ ] 14. Implement SSE_Broadcaster TLA+ specification
  - [ ] 14.1 Create TLA+ specification module
    - Model hashed timing wheel for keep-alive scheduling
    - Model event delivery to multiple clients
    - Define client connection state
    - _Requirements: 2.7_

  - [ ] 14.2 Define broadcasting invariants
    - Prove correct firing order for scheduled events
    - Prove event delivery to active clients
    - _Requirements: 2.8_

  - [ ] 14.3 Create model check configuration
    - Configure timing wheel parameters
    - Set client count bounds
    - _Requirements: 7.1_

  - [ ] 14.4 Create specification-to-implementation mapping
    - Map TLA+ timing wheel to Mojo SSE broadcaster
    - Document event formatting and delivery
    - _Requirements: 6.1_

- [ ] 15. Model the optional direct io_uring backend before enabling it
  - [ ] 15.1 Create TLA+ specification module
    - Model submission queue (SQ) and completion queue (CQ)
    - Model SQ and CQ index advancement
    - Model operations and flags enabled by startup probes
    - _Requirements: 3.10, 3.12_

  - [ ] 15.2 Define io_uring invariants
    - Check retirement by operation identity across cancellation, multiple completions and buffer release
    - Exercise unsupported operations and verify startup fallback
    - _Requirements: 3.11, 3.12_

  - [ ] 15.3 Create model check configuration
    - Use two slots and two generations first. Force reuse and record reached states before expanding the domain
    - Configure opcode coverage
    - _Requirements: 7.1_

  - [ ] 15.4 Create specification-to-implementation mapping
    - Map TLA+ queues, generations and release events to the private Mojo OS adapter
    - Document SQE/CQE handling
    - _Requirements: 6.1_

- [ ] 16. Implement Linearizability_Proofs TLA+ specification
  - [ ] 16.1 Create TLA+ specification module
    - Model concurrent operations on shared state
    - Define linearization points for each operation
    - Model operation invocation and response
    - _Requirements: 5.7, 5.8_

  - [ ] 16.2 Prove linearizability properties
    - Prove operations appear atomic
    - Prove linearization points exist
    - _Requirements: 5.7, 5.8_

  - [ ] 16.3 Create model check configuration
    - Configure concurrent operation bounds
    - Set operation count limits
    - _Requirements: 7.1_

  - [ ] 16.4 Create specification-to-implementation mapping
    - Map TLA+ operations to Mojo concurrent primitives
    - Document atomic operations
    - _Requirements: 6.1_

- [ ] 17. Checkpoint - Verify Phase 3 specifications
  - Verify targets 14–16 independently and document any deferred backend.

---

### System integration references

- [ ] 18. Implement Redis_PubSub TLA+ specification
  - [ ] 18.1 Create TLA+ specification module
    - Model message delivery across instances
    - Model at-most-once delivery and possible loss
    - Model reconnection handling
    - _Requirements: 2.9_

  - [ ] 18.2 Define delivery invariants
    - Produce a disconnect witness with a lost publication
    - Check order within the subscribed interval and require explicit resynchronization on reconnect
    - _Requirements: 2.9_

  - [ ] 18.3 Create model check configuration
    - Configure instance count bounds
    - Set message count limits
    - _Requirements: 7.1_

  - [ ] 18.4 Create specification-to-implementation mapping
    - Map TLA+ model to Mojo Redis pub/sub client
    - Document message handling
    - _Requirements: 6.1_

- [ ] 19. Implement Background_Task_Queue TLA+ specification
  - [ ] 19.1 Create TLA+ specification module
    - Model retry logic with exponential backoff
    - Model acceptance, uncertain commit, durable confirmation, crash, lease reuse and stale acknowledgements
    - Model task completion states
    - _Requirements: 2.10_

  - [ ] 19.2 Define task queue invariants
    - Check progress for confirmed jobs under explicit storage, worker and clock assumptions
    - Prove retry logic correctness
    - _Requirements: 2.11_

  - [ ] 19.3 Create model check configuration
    - Set `MaxRetries = 3`
    - Configure task count bounds
    - _Requirements: 7.1_

  - [ ] 19.4 Create specification-to-implementation mapping
    - Map TLA+ model to Mojo task queue
    - Document retry handler
    - _Requirements: 6.1_

- [ ] 20. Implement End_to_End_Properties (TLA+ + Lean 4)
  - [ ] 20.1 Create Request_Response_Invariant TLA+ specification
    - Check one terminal outcome and at most one final commit per admitted request, including disconnect
    - Prove response ordering
    - Prove timeout safety
    - _Requirements: 5.1, 5.2, 5.3_

  - [ ] 20.2 Create ROP_Error_Handling Lean 4 proofs
    - Prove all error paths are explicitly handled
    - Prove no error value is silently discarded
    - Check composed provider order, recovery, unhandled tags and cleanup on partial failure
    - _Requirements: 5.4, 5.5, 5.6_

  - [ ] 20.3 Create System_Liveness TLA+ specification
    - Check eventual termination under explicit fairness and environment assumptions
    - Check release after the last borrower and required kernel notifications, including late completions
    - _Requirements: 5.9, 5.10_

  - [ ] 20.4 Create specification-to-implementation mappings
    - Map request-response model to Sweet HTTP handler
    - Map ROP tracks to Mojo Result types
    - _Requirements: 6.1, 6.2_

- [ ] 21. Final checkpoint - Verify all specifications
  - Audit the 12 target rows against Req 15. Every missing simulation remains an explicit gap.

---

### Documentation and Learning Materials

- [ ] 22. Create learning-oriented documentation
  - [x] 22.1 Create "Getting Started with TLA+ for Sweet" guide
    - Include Sweet-specific examples
    - Cover state machine and ring buffer patterns
    - _Requirements: 9.1_

  - [x] 22.2 Create "Getting Started with Lean 4 for Sweet" guide
    - Include Sweet-specific examples
    - Explain the Live predicate, reset witness and outstanding cost proof
    - _Requirements: 9.2_

  - [ ] 22.3 Create worked examples for each verification target
    - Complete SPSC ring buffer example with spec, config, README
    - Complete HTTP parser example with spec, config, README
    - Complete memory arena example with Lean proof, README
    - _Requirements: 9.3_

  - [x] 22.4 Create troubleshooting guide
    - Document common TLA+ specification errors
    - Document common Lean 4 proof errors
    - Document state space reduction techniques
    - _Requirements: 9.4_

- [ ] 23. Create specification templates and patterns
  - [ ] 23.1 Create TLA+ templates
    - State machine template with @mapsTo annotations
    - Ring buffer template with wraparound semantics
    - Protocol parser template
    - _Requirements: 9.5_

  - [ ] 23.2 Create Lean 4 templates
    - Memory safety proof template
    - Complexity proof template
    - Data structure invariant template
    - _Requirements: 9.5_

  - [ ] 23.3 Extend tool selection documentation
    - Document rationale for TLA+ vs Lean 4 selection
    - Provide decision flowchart
    - _Requirements: 11.1, 11.2, 11.3, 11.4_

- [ ] 24. Create reference documentation
  - [ ] 24.1 Create verification glossary
    - Link verification terms to Sweet implementation concepts
    - _Requirements: 9.7_

  - [ ] 24.2 Create temporal property registry
    - Document all temporal properties per component
    - Document proof strategies used
    - _Requirements: 14.4, 14.5_

---

## Execution order

Follow the [target sequence](requirements.md#component-verification-assignment). Treat legacy phase checkpoints as review groups only. The release gate requires reviewed evidence for each enabled target. Never delay request ownership behind optional transports or treat a passing fixture as proof of production behavior.
