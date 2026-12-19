# Archived formal verification draft

Historical reference only. The old ring and state machine examples, proof sketches and
CI commands are superseded. Start with the [current design](../../../.kiro/specs/formal-verification-methodology/design.md).

# Design Document: Formal Verification Methodology

## Overview

This document defines the technical design for integrating formal verification into the Sweet high-performance API framework development lifecycle. The methodology provides machine-checked proofs of correctness properties for critical components including concurrent data structures, protocol implementations, and performance-critical algorithms.

### Design Goals

1. **Verification Pipeline Architecture**: Establish a structured approach for creating, verifying, and maintaining formal specifications
2. **Tool Selection Clarity**: Define clear criteria for choosing between TLA+ and Lean 4 for each verification domain
3. **Incremental Adoption**: Enable a solo developer to build verification coverage progressively
4. **CI/CD Integration**: Automate verification checks to catch violations before merge
5. **Learning Enablement**: Provide documentation and templates for building verification expertise

### Scope

This methodology covers:
- TLA+/TLC specifications for concurrent/distributed systems and protocol state machines
- Lean 4 proofs for verified data structures and complexity guarantees
- CI/CD integration with GitHub Actions
- Artifact storage and organization under `.kiro/specs/formal/`
- Specification-to-implementation traceability

---

## Architecture

### High-Level Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                         Sweet Development Workflow                          │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ┌──────────────┐     ┌──────────────┐     ┌──────────────┐               │
│  │   Design     │────▶│   Verify     │────▶│  Implement   │               │
│  │   Phase      │     │   Phase      │     │   Phase      │               │
│  └──────────────┘     └──────────────┘     └──────────────┘               │
│         │                    │                    │                        │
│         ▼                    ▼                    ▼                        │
│  ┌──────────────────────────────────────────────────────────────────────┐  │
│  │                    Verification Artifact Repository                   │  │
│  │                      (.kiro/specs/formal/)                            │  │
│  │  ┌────────────┐ ┌────────────┐ ┌────────────┐ ┌────────────────────┐ │  │
│  │  │    tla/    │ │   lean/    │ │  reports/  │ │ verification-      │ │  │
│  │  │            │ │            │ │            │ │ status.md          │ │  │
│  │  └────────────┘ └────────────┘ └────────────┘ └────────────────────┘ │  │
│  └──────────────────────────────────────────────────────────────────────┘  │
│                                    │                                        │
│                                    ▼                                        │
│  ┌──────────────────────────────────────────────────────────────────────┐  │
│  │                        CI/CD Pipeline                                 │  │
│  │  ┌─────────────────────────────────────────────────────────────────┐ │  │
│  │  │                    Verification Gateway                          │ │  │
│  │  │  ┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐  │ │  │
│  │  │  │  TLA+ Model     │  │  Lean 4 Proof   │  │  Coverage       │  │ │  │
│  │  │  │  Checker (TLC)  │  │  Compiler       │  │  Tracker        │  │ │  │
│  │  │  └─────────────────┘  └─────────────────┘  └─────────────────┘  │ │  │
│  │  └─────────────────────────────────────────────────────────────────┘ │  │
│  └──────────────────────────────────────────────────────────────────────┘  │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Verification Domain Architecture

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                        Verification Domains                                 │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ┌─────────────────────────────────┐  ┌─────────────────────────────────┐  │
│  │  Concurrent/Distributed         │  │  Protocol Correctness           │  │
│  │  ─────────────────────────      │  │  ─────────────────────────      │  │
│  │  Tool: TLA+/TLC                 │  │  Tool: TLA+/TLC                 │  │
│  │                                 │  │                                 │  │
│  │  • SPSC_Ring_Buffer             │  │  • HTTP_Parser_State_Machine    │  │
│  │  • WebSocket_Manager            │  │  • WebSocket_Frame_Parser       │  │
│  │  • SSE_Broadcaster              │  │  • SSE_Event_Formatter          │  │
│  │  • Redis_PubSub                 │  │  • io_uring_State_Machine       │  │
│  │  • Background_Task_Queue        │  │                                 │  │
│  │                                 │  │                                 │  │
│  │  Properties:                    │  │  Properties:                    │  │
│  │  • Deadlock freedom             │  │  • RFC compliance               │  │
│  │  • Race condition absence       │  │  • State transition correctness │  │
│  │  • Linearizability              │  │  • Parsing invariants           │  │
│  └─────────────────────────────────┘  └─────────────────────────────────┘  │
│                                                                             │
│  ┌─────────────────────────────────┐  ┌─────────────────────────────────┐  │
│  │  Performance Guarantees         │  │  End-to-End System Properties   │  │
│  │  ─────────────────────────      │  │  ─────────────────────────      │  │
│  │  Tool: Lean 4                   │  │  Tool: TLA+ + Lean 4            │  │
│  │                                 │  │                                 │  │
│  │  • Memory_Arena                 │  │  • Request_Response_Invariant   │  │
│  │  • Radix_Trie_Router            │  │  • ROP_Error_Handling           │  │
│  │  • Timing_Wheel_Scheduler       │  │  • Linearizability_Proofs       │  │
│  │                                 │  │  • System_Liveness              │  │
│  │                                 │  │                                 │  │
│  │  Properties:                    │  │  Properties:                    │  │
│  │  • Complexity proofs (O(1))     │  │  • End-to-end invariants        │  │
│  │  • Memory safety invariants     │  │  • Error handling completeness  │  │
│  │  • Correctness of algorithms    │  │  • System-wide liveness         │  │
│  └─────────────────────────────────┘  └─────────────────────────────────┘  │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Incremental Verification Phases

```
Phase 1 (Foundation)
├── SPSC_Ring_Buffer (TLA+)
│   └── Producer/consumer index advancement, wraparound semantics
├── HTTP_Parser_State_Machine (TLA+)
│   └── RFC 9112 framing, epoll readiness and receive leases
└── Memory_Arena (Lean 4)
    └── O(1) deallocation, memory safety

Phase 2 (Core Components)
├── WebSocket_Manager (TLA+)
│   └── Connection lifecycle, RFC 6455 compliance
├── Radix_Trie_Router (Lean 4)
│   └── O(path_length) lookup, route reachability
└── Timing_Wheel_Scheduler (Lean 4)
    └── O(1) operations, timing correctness

Phase 3 (Advanced Verification)
├── SSE_Broadcaster (TLA+)
│   └── Timing wheel integration, event delivery
├── io_uring_State_Machine (TLA+)
│   └── Optional direct backend, operation retirement and buffer release
└── Linearizability_Proofs (TLA+)
    └── Concurrent operation atomicity

Phase 4 (System Integration)
├── Redis_PubSub (TLA+)
│   └── At-least-once delivery, reconnection
├── Background_Task_Queue (TLA+)
│   └── Retry logic, eventual completion
└── End_to_End_Properties (TLA+ + Lean 4)
    └── Request-response integrity, resource cleanup
```

---

## Components and Interfaces

### Component Overview

| Component | Responsibility | Technology |
|-----------|---------------|------------|
| TLA+ Specification Registry | Store and version TLA+ specifications | TLA+, Markdown |
| Lean 4 Proof Registry | Store and version Lean 4 proofs | Lean 4, Lake |
| Verification Gateway | CI/CD verification orchestration | GitHub Actions |
| Coverage Tracker | Track verification progress | Python/Bash scripts |
| Specification Templates | Reusable patterns for common components | TLA+, Lean 4 |
| Mapping Registry | Link specifications to implementations | YAML/Markdown |

### TLA+ Specification Component

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                      TLA+ Specification Structure                          │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │                         Specification File                           │   │
│  │  ┌─────────────────────────────────────────────────────────────┐   │   │
│  │  │  ---- MODULE ComponentName ----                              │   │   │
│  │  │                                                              │   │   │
│  │  │  EXTENDS Naturals, Sequences, TLC                           │   │   │
│  │  │                                                              │   │   │
│  │  │  (* --- CONSTANTS --- *)                                     │   │   │
│  │  │  CONSTANTS Capacity, MaxRetries                             │   │   │
│  │  │                                                              │   │   │
│  │  │  (* --- VARIABLES --- *)                                     │   │   │
│  │  │  VARIABLES state, buffer, head, tail                        │   │   │
│  │  │                                                              │   │   │
│  │  │  (* --- TYPE CONSTRAINTS --- *)                              │   │   │
│  │  │  TypeConstraint == ...                                       │   │   │
│  │  │                                                              │   │   │
│  │  │  (* --- STATE PREDICATES --- *)                              │   │   │
│  │  │  Init == ...                                                 │   │   │
│  │  │  Next == ...                                                 │   │   │
│  │  │                                                              │   │   │
│  │  │  (* --- INVARIANTS --- *)                                    │   │   │
│  │  │  Invariant == ...                                            │   │   │
│  │  │                                                              │   │   │
│  │  │  (* --- TEMPORAL PROPERTIES --- *)                           │   │   │
│  │  │  Spec == Init /\ [][Next]_vars                              │   │   │
│  │  │  Liveness == <>[]...                                        │   │   │
│  │  │                                                              │   │   │
│  │  │  ====                                                        │   │   │
│  │  └─────────────────────────────────────────────────────────────┘   │   │
│  └─────────────────────────────────────────────────────────────────────┘   │
│                                                                             │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │                           Model Check Config                        │   │
│  │  ┌─────────────────────────────────────────────────────────────┐   │   │
│  │  │  SPECIFICATION Spec                                         │   │   │
│  │  │  CONSTANT Capacity = 16                                     │   │   │
│  │  │  CONSTANT MaxRetries = 3                                    │   │   │
│  │  │  INVARIANTS Invariant                                       │   │   │
│  │  │  PROPERTIES Liveness                                        │   │   │
│  │  │  CHECK_DEADLOCK TRUE                                        │   │   │
│  │  │  TIME_LIMIT 60                                              │   │   │
│  │  └─────────────────────────────────────────────────────────────┘   │   │
│  └─────────────────────────────────────────────────────────────────────┘   │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Lean 4 Proof Project Structure

```
.kiro/specs/formal/lean/
├── lakefile.toml              # Lake build configuration
├── lean-toolchain             # Lean version specification
├── Sweet.lean                 # Main module file
├── Sweet/
│   ├── MemoryArena.lean       # Memory arena proofs
│   ├── RadixTrie.lean         # Radix trie router proofs
│   ├── TimingWheel.lean       # Timing wheel scheduler proofs
│   └── ROP.lean               # Railway Oriented Programming proofs
├── proofs/
│   ├── Complexity.lean        # Complexity proofs
│   ├── Safety.lean            # Memory safety proofs
│   └── Liveness.lean          # Liveness proofs
├── lib/
│   ├── Utils.lean             # Shared utilities
│   └── Tactics.lean           # Custom tactics
└── test/
    └── Tests.lean             # Proof verification tests
```

### CI/CD Verification Gateway Interface

```yaml
# .github/workflows/verification.yml
name: Formal Verification

on:
  pull_request:
    paths:
      - '.kiro/specs/formal/**'
      - 'src/**'
  push:
    branches: [main]

jobs:
  tla-model-check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Setup TLA+
        uses: tlaplus/action@v1
      - name: Run Model Checks
        run: |
          for spec in .kiro/specs/formal/tla/*/; do
            tlc2.TLC -config "${spec}MC.cfg" "${spec}Spec.tla" \
              -deadlock -depth 100 -maxSetSize 1000
          done
      - name: Cache Results
        uses: actions/cache@v4
        with:
          path: .kiro/specs/formal/.cache/tla
          key: tla-${{ hashFiles('.kiro/specs/formal/tla/**/*.tla') }}

  lean-proof-check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Setup Lean 4
        uses: leanprover/lean-action@v1
      - name: Build Proofs
        run: |
          cd .kiro/specs/formal/lean
          lake build
      - name: Cache Build
        uses: actions/cache@v4
        with:
          path: .kiro/specs/formal/lean/.lake
          key: lean-${{ hashFiles('.kiro/specs/formal/lean/**/*.lean') }}

  coverage-report:
    needs: [tla-model-check, lean-proof-check]
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Generate Coverage Report
        run: |
          python scripts/verification_coverage.py \
            --tla-dir .kiro/specs/formal/tla \
            --lean-dir .kiro/specs/formal/lean \
            --output .kiro/specs/formal/reports/coverage.md
      - name: Upload Report
        uses: actions/upload-artifact@v4
        with:
          name: verification-report
          path: .kiro/specs/formal/reports/
```

### Coverage Tracker Interface

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                          Coverage Tracker                                   │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  Input:                                                                     │
│  ├── tla_dir: Path to TLA+ specifications                                   │
│  ├── lean_dir: Path to Lean 4 proofs                                        │
│  └── status_file: Path to verification-status.md                            │
│                                                                             │
│  Output:                                                                    │
│  ├── coverage.md: Markdown coverage report                                  │
│  └── verification-status.md: Updated status file                            │
│                                                                             │
│  Metrics:                                                                   │
│  ├── specification_coverage: % components with specifications               │
│  ├── proof_coverage: % specifications with completed proofs                 │
│  ├── mapping_coverage: % proofs with implementation mappings                │
│  └── deep_verification_coverage: % Deep_Verification components verified    │
│                                                                             │
│  Commands:                                                                  │
│  ├── coverage_report() -> Markdown                                          │
│  ├── update_status() -> void                                                │
│  ├── check_deep_verification() -> Warning | None                            │
│  └── validate_mappings() -> List[ValidationError]                           │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Data Models

### Verification Status Model

```typescript
interface VerificationStatus {
  component: string;
  domain: VerificationDomain;
  tool: VerificationTool;
  level: VerificationLevel;
  phase: number;
  status: VerificationState;
  lastUpdated: Date;
  specFile: string | null;
  proofFile: string | null;
  mappingFile: string | null;
  ciStatus: CIStatus | null;
}

type VerificationDomain = 
  | 'Concurrent_Distributed'
  | 'Protocol_Correctness'
  | 'Performance_Guarantees'
  | 'End_To_End_System';

type VerificationTool = 'TLA+' | 'Lean_4' | 'TLA+_Lean_4';

type VerificationLevel = 
  | 'Specification_Only'
  | 'Implementation_Mapping'
  | 'Deep_Verification';

type VerificationState = 
  | 'pending'
  | 'in_progress'
  | 'verified'
  | 'failed'
  | 'timeout';

interface CIStatus {
  lastRun: Date;
  result: 'passed' | 'failed' | 'timeout' | 'skipped';
  duration: number;
  errorDetails?: string;
}
```

### Specification Mapping Model

```typescript
interface SpecificationMapping {
  specId: string;
  specFile: string;
  specElement: string;  // Variable, operator, theorem name
  implementationModule: string;
  implementationType: string;
  implementationFunction: string;
  refinementRelation?: string;
  lastValidated: Date;
  validatedBy: string;  // CI run ID or manual verification
}

interface RefinementProof {
  abstractSpec: string;
  concreteImpl: string;
  simulationRelation: string;
  invariantsPreserved: string[];
  operationsImplemented: string[];
  proofStrategy: string;
  status: 'proved' | 'in_progress' | 'pending';
}
```

### Verification Artifact Model

```typescript
interface VerificationArtifact {
  id: string;
  type: 'tla_spec' | 'lean_proof' | 'model_check' | 'coverage_report';
  path: string;
  component: string;
  createdAt: Date;
  updatedAt: Date;
  status: VerificationState;
  dependencies: string[];
  metadata: ArtifactMetadata;
}

interface ArtifactMetadata {
  toolVersion: string;
  runDuration?: number;
  statesExplored?: number;
  proofGoals?: number;
  errorTrace?: string;
}
```

### Temporal Property Model

```typescript
interface TemporalProperty {
  id: string;
  component: string;
  name: string;
  type: 'safety' | 'liveness' | 'fairness';
  formula: string;  // TLA+ temporal formula
  description: string;
  proofStrategy?: string;
  validatedBy: 'model_check' | 'proof' | 'pending';
  requirementsTrace: string[];  // References to requirements
}
```

---

## Error Handling

### Verification Error Categories

| Category | Description | Recovery Strategy |
|----------|-------------|-------------------|
| `specification_bug` | Specification contradicts intended behavior | Update specification, re-verify |
| `implementation_bug` | Implementation violates specification | Fix implementation, re-run CI |
| `tool_limitation` | Tool cannot handle specification complexity | Simplify spec or use alternative tool |
| `resource_exhaustion` | Timeout or memory limit exceeded | Reduce state space, increase resources |
| `mapping_inconsistency` | Specification-to-implementation mapping outdated | Update mapping, verify refinement |

### Error Report Structure

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                          Error Report Format                                │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ## Error Report: [Component Name]                                          │
│                                                                             │
│  **Category**: specification_bug | implementation_bug | ...                 │
│  **Severity**: critical | high | medium | low                              │
│  **Timestamp**: ISO-8601 timestamp                                          │
│                                                                             │
│  ### Summary                                                                │
│  [Brief description of the error]                                           │
│                                                                             │
│  ### Details                                                                │
│  [Full error message or counterexample]                                     │
│                                                                             │
│  ### Execution Trace (if applicable)                                        │
│  [State sequence leading to violation]                                      │
│                                                                             │
│  ### Proof State (for Lean 4 failures)                                      │
│  [Current proof state at point of failure]                                  │
│                                                                             │
│  ### Recommendations                                                        │
│  [Suggested actions to resolve]                                             │
│                                                                             │
│  ### Related Files                                                          │
│  - Specification: [path to spec file]                                       │
│  - Implementation: [path to implementation file]                            │
│  - Mapping: [path to mapping file]                                          │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

### CI Error Handling Flow

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                       CI Error Handling Flow                                │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  ┌──────────────┐                                                           │
│  │  PR Submitted│                                                           │
│  └──────┬───────┘                                                           │
│         │                                                                   │
│         ▼                                                                   │
│  ┌──────────────────┐     ┌──────────────────┐                            │
│  │  Run TLA+ Checks │────▶│  Run Lean Checks │                            │
│  └────────┬─────────┘     └────────┬─────────┘                            │
│           │                        │                                        │
│           ▼                        ▼                                        │
│  ┌──────────────────────────────────────────────────────────────────┐      │
│  │                        Check Results                              │      │
│  └────────────────────────────┬─────────────────────────────────────┘      │
│                               │                                             │
│           ┌───────────────────┼───────────────────┐                        │
│           │                   │                   │                        │
│           ▼                   ▼                   ▼                        │
│    ┌────────────┐      ┌────────────┐      ┌────────────┐                 │
│    │   PASS     │      │   FAIL     │      │  TIMEOUT   │                 │
│    └─────┬──────┘      └─────┬──────┘      └─────┬──────┘                 │
│          │                   │                   │                        │
│          ▼                   ▼                   ▼                        │
│    ┌────────────┐      ┌────────────────────────────────────┐             │
│    │  Generate  │      │           Error Report              │             │
│    │  Coverage  │      │  • Categorize error                 │             │
│    │  Report    │      │  • Include execution trace          │             │
│    └─────┬──────┘      │  • Provide recommendations         │             │
│          │             │  • Block PR merge                   │             │
│          ▼             └────────────────────────────────────┘             │
│    ┌────────────┐                                                        │
│    │  Allow     │                                                        │
│    │  Merge     │                                                        │
│    └────────────┘                                                        │
│                                                                           │
└─────────────────────────────────────────────────────────────────────────────┘
```

---

## Testing Strategy

### Testing Approach Overview

This methodology specification defines patterns and processes rather than executable code. Traditional property-based testing is not applicable. Instead, verification is achieved through:

1. **TLA+ Model Checking**: Automated exploration of state space to verify temporal properties
2. **Lean 4 Proof Checking**: Machine-verified mathematical proofs compiled by Lake
3. **Integration Testing**: CI/CD pipeline verification that all tools execute correctly
4. **Coverage Validation**: Automated checks that verification coverage meets thresholds

### TLA+ Model Checking Tests

Each TLA+ specification includes a model check configuration that serves as the test:

| Specification | Model Check Parameters | Expected Outcome |
|---------------|----------------------|------------------|
| SPSC_Ring_Buffer | Capacity=16, depth=100 | No deadlock, invariant holds |
| HTTP_Parser | MaxHeaders=32, MaxBody=1024 | Bounded split equivalence, view lifetime and stale readiness |
| WebSocket_Manager | MaxConnections=10 | RFC 6455 compliance verified |
| io_uring_State_Machine | QueueSize=256 | Each submitted operation retires its storage once |

### Lean 4 Proof Verification

Lean 4 proofs are verified through compilation:

```bash
# Verify all proofs compile successfully
cd .kiro/specs/formal/lean
lake build

# Expected: Exit code 0, no errors
# Failure: Proof state shows failed goals
```

### CI/CD Integration Tests

The CI pipeline itself is tested through:

1. **Smoke Test**: Verify TLA+ and Lean 4 tools are correctly installed
2. **Cache Test**: Verify caching works for unchanged specifications
3. **Timeout Test**: Verify graceful handling of long-running checks
4. **Report Test**: Verify coverage reports generate correctly

### Verification Coverage Thresholds

| Metric | Minimum Threshold | Warning Threshold |
|--------|-------------------|-------------------|
| Specification Coverage | 100% for Phase N components | < 100% for Phase N+1 |
| Proof Coverage | 100% for Deep_Verification | < 80% for other levels |
| Mapping Coverage | 100% for Deep_Verification | < 70% for other levels |
| Deep Verification | 100% for critical components | N/A |

---

## Implementation Patterns

### TLA+ Specification Pattern: State Machine

```tla
---- MODULE StateMachineTemplate ----
EXTENDS Naturals, Sequences

CONSTANTS 
    \* @param InitialState - Starting state of the machine
    InitialState,
    \* @param States - Set of all valid states
    States,
    \* @param Events - Set of possible events
    Events

VARIABLES 
    \* @mapsTo implementation.current_state
    current_state,
    \* @mapsTo implementation.event_queue
    event_queue

(* State machine is always in a valid state *)
TypeInvariant == current_state \in States

(* Initial state predicate *)
Init == 
    /\ current_state = InitialState
    /\ event_queue = <<>>

(* Transition relation - override in extending modules *)
Transition(e) == 
    /\ e \in Events
    /\ current_state' \in States
    /\ event_queue' = Tail(event_queue)

(* Next-state relation *)
Next == \E e \in Events : Transition(e)

(* Full specification *)
Spec == Init /\ [][Next]_<<current_state, event_queue>>

(* Safety: Always in valid state *)
Safety == []TypeInvariant

(* Liveness: Eventually processes all events *)
Liveness == <>(event_queue = <<>>)

====
```

### TLA+ Specification Pattern: Ring Buffer

```tla
---- MODULE RingBufferTemplate ----
EXTENDS Naturals, Sequences, TLC

CONSTANTS
    \* @param Capacity - Buffer capacity (must be power of 2)
    Capacity,
    \* @param Element - Set of possible elements
    Element

VARIABLES
    \* @mapsTo implementation.buffer
    buffer,
    \* @mapsTo implementation.write_index
    write_index,
    \* @mapsTo implementation.read_index
    read_index

(* Valid indices *)
ValidIndex(i) == i \in 0..Capacity-1

(* Buffer slot at physical index *)
Slot(i) == i % Capacity

(* Number of elements in buffer *)
Count == (write_index - read_index) % Capacity

(* Buffer not full *)
NotFull == Count < Capacity

(* Buffer not empty *)
NotEmpty == Count > 0

(* Invariant: count never exceeds capacity *)
CapacityInvariant == Count <= Capacity

(* Producer advances write index *)
Produce(e) ==
    /\ NotFull
    /\ buffer' = [buffer EXCEPT ![Slot(write_index)] = e]
    /\ write_index' = (write_index + 1) % Capacity
    /\ read_index' = read_index

(* Consumer advances read index *)
Consume ==
    /\ NotEmpty
    /\ buffer' = buffer
    /\ read_index' = (read_index + 1) % Capacity
    /\ write_index' = write_index

(* Next-state relation *)
Next == \/ \E e \in Element : Produce(e)
        \/ Consume

(* Initial state *)
Init ==
    /\ buffer = [i \in 0..Capacity-1 |-> None]  \* None defined elsewhere
    /\ write_index = 0
    /\ read_index = 0

(* Full specification *)
Spec == Init /\ [][Next]_<<buffer, write_index, read_index>>

(* No data loss: producer blocks when full *)
NoDataLoss == []NotFull => <>(write_index # write_index') 

====
```

### Lean 4 Proof Pattern: Memory Safety

```lean
/- Memory Arena Specification and Safety Proof Template -/

namespace Sweet.Verification

/- Arena allocation invariant -/
structure Arena (α : Type) where
  data : Array α
  capacity : Nat
  h_capacity : data.size ≤ capacity

/- O(1) deallocation complexity -/
theorem deallocate_complexity (arena : Arena α) :
    ∃ (f : Arena α → Unit),
      Complexity f = O(1) ∧
      f arena = () := by
  sorry  /- Proof to be completed -/

/- Memory safety: all valid indices remain valid during arena lifetime -/
theorem arena_memory_safety (arena : Arena α) (idx : Fin arena.data.size) :
    arena.data[idx.val]'(idx.isLt) = arena.data[idx.val] := by
  rfl

/- No use-after-free within arena lifetime -/
theorem no_use_after_free (arena : Arena α) (ptr : Fin arena.data.size) :
    arena.data[ptr.val]'(ptr.isLt) ∈ arena.data.toList := by
  have h := ptr.isLt
  simp [Array.toList, List.Mem]
  constructor <;> assumption

end Sweet.Verification
```

### Lean 4 Proof Pattern: Complexity

```lean
/- O(1) Timer Operations Proof Template -/

namespace Sweet.Verification.TimingWheel

/- Timer representation -/
structure Timer where
  id : Nat
  fireTime : Nat
  callback : String  /- Simplified callback representation -/

/- Timing wheel structure -/
structure TimingWheel where
  ticks : Nat
  resolution : Nat
  buckets : Array (List Timer)
  h_bounded : buckets.size = ticks

/- O(1) insertion -/
theorem insert_complexity (wheel : TimingWheel) (timer : Timer) :
    Complexity (TimingWheel.insert wheel timer) = O(1) := by
  sorry  /- Proof to be completed -/

/- O(1) removal -/
theorem remove_complexity (wheel : TimingWheel) (timerId : Nat) :
    Complexity (TimingWheel.remove wheel timerId) = O(1) := by
  sorry  /- Proof to be completed -/

/- Timing correctness: timers fire within resolution -/
theorem timing_correctness (wheel : TimingWheel) (timer : Timer) :
    timer ∈ wheel.buckets.getD (timer.fireTime / wheel.resolution) [] →
    ∃ t ≥ timer.fireTime, t ≤ timer.fireTime + wheel.resolution := by
  sorry  /- Proof to be completed -/

end Sweet.Verification.TimingWheel
```

---

## Documentation Structure

### Learning Documentation Layout

```
.kiro/specs/formal/docs/
├── README.md                          # Overview and quick start
├── getting-started/
│   ├── tla-plus-for-sweet.md          # TLA+ guide with Sweet examples
│   ├── lean4-for-sweet.md             # Lean 4 guide with Sweet examples
│   └── first-verification.md          # Step-by-step first verification
├── patterns/
│   ├── state-machines.md              # TLA+ state machine patterns
│   ├── ring-buffers.md                # TLA+ ring buffer patterns
│   ├── protocol-parsers.md            # TLA+ protocol parser patterns
│   ├── memory-safety.md               # Lean 4 memory safety proofs
│   └── complexity-proofs.md           # Lean 4 complexity proofs
├── examples/
│   ├── spsc-ring-buffer/              # Complete SPSC example
│   │   ├── Spec.tla
│   │   ├── MC.cfg
│   │   └── README.md
│   ├── http-parser/                   # Complete HTTP parser example
│   │   ├── Spec.tla
│   │   ├── MC.cfg
│   │   └── README.md
│   └── memory-arena/                  # Complete arena example
│       ├── Arena.lean
│       └── README.md
├── troubleshooting/
│   ├── tla-errors.md                  # Common TLA+ errors
│   ├── lean-errors.md                 # Common Lean 4 errors
│   └── state-space-reduction.md       # Reducing state explosion
├── reference/
│   ├── glossary.md                    # Verification terms → Sweet concepts
│   ├── tool-selection.md              # When to use TLA+ vs Lean 4
│   └── ci-integration.md              # CI/CD setup guide
└── templates/
    ├── tla-state-machine.tla          # State machine template
    ├── tla-ring-buffer.tla            # Ring buffer template
    └── lean-complexity.lean           # Complexity proof template
```

### Verification Status Document

```markdown
# Verification Status

Last Updated: [DATE]

## Summary

| Metric | Current | Target | Status |
|--------|---------|--------|--------|
| Specification Coverage | X% | 100% Phase N | ✅/⚠️ |
| Proof Coverage | X% | 100% Deep_Ver | ✅/⚠️ |
| Mapping Coverage | X% | 100% Deep_Ver | ✅/⚠️ |

## Phase 1 Components

| Component | Domain | Tool | Level | Status | Last Verified |
|-----------|--------|------|-------|--------|---------------|
| SPSC_Ring_Buffer | Concurrent | TLA+ | Deep | ✅ | [DATE] |
| HTTP_Parser | Protocol | TLA+ | Deep | 🔄 | [DATE] |
| Memory_Arena | Performance | Lean 4 | Deep | ⏳ | - |

## Phase 2 Components

| Component | Domain | Tool | Level | Status | Last Verified |
|-----------|--------|------|-------|--------|---------------|
| WebSocket_Manager | Concurrent | TLA+ | Deep | ⏳ | - |
| Radix_Trie_Router | Performance | Lean 4 | Deep | ⏳ | - |
| Timing_Wheel_Scheduler | Performance | Lean 4 | Deep | ⏳ | - |

## Phase 3 Components

| Component | Domain | Tool | Level | Status | Last Verified |
|-----------|--------|------|-------|--------|---------------|
| SSE_Broadcaster | Concurrent | TLA+ | Deep | ⏳ | - |
| io_uring_State_Machine | Protocol | TLA+ | Deep | ⏳ | - |
| Linearizability_Proofs | End-to-End | TLA+ | Deep | ⏳ | - |

## Phase 4 Components

| Component | Domain | Tool | Level | Status | Last Verified |
|-----------|--------|------|-------|--------|---------------|
| Redis_PubSub | Concurrent | TLA+ | Deep | ⏳ | - |
| Background_Task_Queue | Concurrent | TLA+ | Deep | ⏳ | - |
| End_to_End_Properties | End-to-End | TLA+ + Lean | Deep | ⏳ | - |

## Legend

- ✅ Verified
- 🔄 In Progress
- ⏳ Pending
- ❌ Failed
- ⚠️ Warning (coverage below threshold)
```

---

## Tool Selection Criteria

### Decision Matrix

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                     Tool Selection Decision Matrix                          │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  Question                      │ TLA+           │ Lean 4                    │
│  ─────────────────────────────────────────────────────────────────────────  │
│  Is state machine modeling     │ Yes            │ No (use TLA+)             │
│  primary concern?              │                │                           │
│                                │                │                           │
│  Are temporal properties       │ Yes            │ Limited support           │
│  (always/eventually) needed?   │                │                           │
│                                │                │                           │
│  Is concurrency/parallelism    │ Yes            │ Limited (need iris)       │
│  central to verification?      │                │                           │
│                                │                │                           │
│  Is mathematical proof of      │ Limited        │ Yes                       │
│  complexity needed?            │                │                           │
│                                │                │                           │
│  Are data structure            │ No             │ Yes                       │
│  invariants primary?           │                │                           │
│                                │                │                           │
│  Is proof of algorithmic       │ Limited        │ Yes                       │
│  correctness needed?           │                │                           │
│                                │                │                           │
│  Is RFC/protocol compliance    │ Yes            │ Limited                   │
│  verification needed?          │                │                           │
│                                │                │                           │
│  Is refinement proof needed?   │ Yes            │ Yes                       │
│                                │                │                           │
│  Learning curve                │ Moderate       │ Steep                     │
│  CI integration complexity     │ Low            │ Moderate                  │
│  Community support             │ Strong         │ Growing                   │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Selection Flowchart

```
                    ┌─────────────────────┐
                    │ Start: Component    │
                    │ to Verify           │
                    └──────────┬──────────┘
                               │
                               ▼
                    ┌─────────────────────┐
                    │ Does it involve     │
                    │ concurrent state?   │
                    └──────────┬──────────┘
                               │
              ┌────────────────┴────────────────┐
              │                                 │
              ▼ Yes                             ▼ No
    ┌─────────────────────┐          ┌─────────────────────┐
    │ Is it a protocol    │          │ Is complexity proof │
    │ or state machine?   │          │ the primary goal?   │
    └──────────┬──────────┘          └──────────┬──────────┘
               │                                │
         ┌─────┴─────┐                 ┌────────┴────────┐
         │           │                 │                 │
         ▼ Yes       ▼ No              ▼ Yes             ▼ No
    ┌─────────┐ ┌──────────┐     ┌──────────┐     ┌──────────┐
    │  TLA+   │ │ Consider │     │  Lean 4  │ │ Consider │
    │         │ │  Both    │     │          │ │  Both    │
    └─────────┘ └──────────┘     └──────────┘     └──────────┘
```

---

## Refinement Verification Approach

### Refinement Strategy

```
┌─────────────────────────────────────────────────────────────────────────────┐
│                     Refinement Verification Strategy                        │
├─────────────────────────────────────────────────────────────────────────────┤
│                                                                             │
│  Abstract Specification (TLA+)                                              │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │  VARIABLES: abstract_state, abstract_queue                          │   │
│  │  INVARIANTS: SafetyProperty, LivenessProperty                       │   │
│  │  OPERATIONS: AbstractOp1, AbstractOp2, ...                          │   │
│  └───────────────────────────────┬─────────────────────────────────────┘   │
│                                  │                                          │
│                                  │ Simulation Relation (ABS)                │
│                                  │                                          │
│                                  ▼                                          │
│  Intermediate Specification (TLA+)                                          │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │  VARIABLES: intermediate_state, intermediate_buffer                 │   │
│  │  INVARIANTS: IntermediateInvariants                                 │   │
│  │  OPERATIONS: IntermediateOp1, IntermediateOp2, ...                  │   │
│  └───────────────────────────────┬─────────────────────────────────────┘   │
│                                  │                                          │
│                                  │ Simulation Relation (CON)                │
│                                  │                                          │
│                                  ▼                                          │
│  Implementation (Mojo)                                                      │
│  ┌─────────────────────────────────────────────────────────────────────┐   │
│  │  struct Component:                                                   │   │
│  │      var state: State                                               │   │
│  │      var buffer: Array[Element]                                     │   │
│  │      fn operation1() -> Result                                      │   │
│  │      fn operation2() -> Result                                      │   │
│  └─────────────────────────────────────────────────────────────────────┘   │
│                                                                             │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Refinement Proof Steps

1. **Define Simulation Relation**: Map concrete states to abstract states
2. **Prove Initialization**: Concrete initial states map to abstract initial states
3. **Prove Step Simulation**: Each concrete step simulates abstract steps
4. **Prove Invariant Preservation**: Abstract invariants hold in concrete system
5. **Prove Liveness Preservation**: Abstract liveness properties hold in concrete

### Mapping Document Template

```markdown
# Specification-Implementation Mapping: [Component Name]

## Metadata
- Specification: [path to .tla or .lean file]
- Implementation: [path to Mojo source]
- Last Updated: [DATE]
- Verified By: [CI run ID or manual]

## Variable Mappings

| Specification Variable | Implementation Type | Notes |
|-----------------------|--------------------| ----- |
| `write_index` | `UInt64` in `RingBuffer.widx` | Atomic access required |
| `read_index` | `UInt64` in `RingBuffer.ridx` | Atomic access required |
| `buffer` | `Pointer[Element]` in `RingBuffer.data` | Fixed capacity |

## Operation Mappings

| Specification Operation | Implementation Function | Behavior Match |
|------------------------|------------------------|----------------|
| `Produce(e)` | `RingBuffer.write(elem)` | ✅ Verified |
| `Consume` | `RingBuffer.read()` | ✅ Verified |

## Invariant Verification

| Specification Invariant | Implementation Check | Status |
|------------------------|---------------------|--------|
| `CapacityInvariant` | `assert(count <= capacity)` | ✅ |
| `TypeInvariant` | Type system enforced | ✅ |

## Refinement Relation

```
SimulationRelation(concrete, abstract) ==
    /\ abstract.write_index = concrete.widx % Capacity
    /\ abstract.read_index = concrete.ridx % Capacity
    /\ abstract.buffer = [i \in 0..Capacity-1 |-> concrete.data[i]]
```

## Outstanding Issues
- [None / List any gaps]
```

---

## Appendix: Verification Targets Summary

### Phase 1 Verification Targets

| Component | Domain | Tool | Key Properties |
|-----------|--------|------|----------------|
| SPSC_Ring_Buffer | Concurrent | TLA+ | Deadlock-free, no data loss, index wraparound |
| HTTP_Parser_State_Machine | Protocol | TLA+ | RFC 9112 profile, epoll input and bounded copies |
| Memory_Arena | Performance | Lean 4 | O(1) deallocation, memory safety |

### Phase 2 Verification Targets

| Component | Domain | Tool | Key Properties |
|-----------|--------|------|----------------|
| WebSocket_Manager | Concurrent | TLA+ | RFC 6455 compliance, deadlock-free lifecycle |
| Radix_Trie_Router | Performance | Lean 4 | O(path_length) lookup, route reachability |
| Timing_Wheel_Scheduler | Performance | Lean 4 | O(1) operations, timing correctness |

### Phase 3 Verification Targets

| Component | Domain | Tool | Key Properties |
|-----------|--------|------|----------------|
| SSE_Broadcaster | Concurrent | TLA+ | Event delivery, timing wheel integration |
| io_uring_State_Machine | Protocol | TLA+ | Optional direct backend, operation retirement and release notifications |
| Linearizability_Proofs | End-to-End | TLA+ | Atomic operation appearance |

### Phase 4 Verification Targets

| Component | Domain | Tool | Key Properties |
|-----------|--------|------|----------------|
| Redis_PubSub | Concurrent | TLA+ | At-least-once delivery, reconnection handling |
| Background_Task_Queue | Concurrent | TLA+ | Eventual completion, retry correctness |
| End_to_End_Properties | End-to-End | TLA+ + Lean | Request-response integrity, resource cleanup |

---

## References

- TLA+ Specification Language: https://lamport.azurewebsites.net/tla/tla.html
- TLA+ Examples Repository: https://github.com/tlaplus/Examples
- Lean 4 Documentation: https://lean-lang.org
- Lake Build System: https://github.com/leanprover/lean4/blob/master/src/lake/README.md
- [RFC 9112 (HTTP/1.1)](https://www.rfc-editor.org/rfc/rfc9112.html)
- RFC 6455 (WebSocket): https://tools.ietf.org/html/rfc6455
