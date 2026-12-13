---

description: "Task list template for feature implementation"
---

# Tasks: [FEATURE NAME]

**Input**: Design documents from `/specs/[###-feature-name]/`

**Prerequisites**: plan.md (required), spec.md (required for user stories), research.md, data-model.md, contracts/

**Tests**: The examples below include test tasks. Tests are OPTIONAL - only include them if explicitly requested in the feature specification. EXCEPTION (sweet constitution XI): allocation-counting, fault-injection, and property tests on error/cancellation paths are part of verification standards, not optional extras, for runtime-touching features.

**S1 work selection** — Generate active tasks for design, external verification and
explicitly admitted implementation only. Put every other proposal in a separate
held table without task checkboxes. Include the blocking API, upstream marker
required, affected tasks and link to the admission review. No nightly spikes.

**Organization**: Tasks are grouped by user story to enable independent implementation and testing of each story.

<!--
  SWEET OVERRIDE (constitution v2.0.0): extends the core tasks-template.
  Format and phase structure are UNCHANGED (the /speckit.tasks command
  validates the `- [ ] T### [P?] [US?] Description with file path` format and
  the Setup → Foundational → User Stories → Polish phase order). What is added:
  - Foundational phase includes memory-infrastructure tasks when the plan's
    allocation strategy requires them (arenas/pools/budget constants).
  - Each user-story phase includes an observability task (INV-L/M/T conformance)
    and a memory-ownership verification task (INV-M conformance) when the
    story touches runtime behavior.
  - Polish phase includes the sweet regression gates: allocation counting,
    variance-gated benchmarks, evidence-citation check.
-->

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (e.g., US1, US2, US3)
- Include exact file paths in descriptions

## Path Conventions

- **Sweet (single Mojo project)**: modules under `src/sweet/` (reactor/, http/, server/, client/, orm/, memory/, logging/), tests per plan.md structure
- Paths shown below use sweet's layout - adjust based on plan.md structure

<!--
  ============================================================================
  IMPORTANT: The tasks below are SAMPLE TASKS for illustration purposes only.

  The /speckit.tasks command MUST replace these with actual tasks based on:
  - User stories from spec.md (with their priorities P1, P2, P3...)
  - Feature requirements from plan.md
  - Entities from data-model.md
  - Endpoints from contracts/

  Tasks MUST be organized by user story so each story can be:
  - Implemented independently
  - Tested independently
  - Delivered as an MVP increment

  DO NOT keep these sample tasks in the generated tasks.md file.
  ============================================================================
-->

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Project initialization and basic structure

- [ ] T001 Create project structure per implementation plan
- [ ] T002 [P] Verify toolchain vocabulary conformance in new files (Mojo 1.x: def, (imm)/mut/var/out/deinit/ref — constitution Principle I)
- [ ] T003 [P] Configure linting/formatting per constitution Principle X

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Core infrastructure that MUST be complete before ANY user story can be implemented

**⚠️ CRITICAL**: No user story work can begin until this phase is complete

Examples of foundational tasks (adjust based on your project):

- [ ] T004 Implement/extend allocation tier wiring per plan.md Allocation & Zero-Copy Strategy (arena/pool/budget constants — constitution Principle II)
- [ ] T005 [P] Implement error handling and logging infrastructure conforming to INV-L1..L6 (constitution Principle V)
- [ ] T006 [P] Setup metric registration with CardinalityGuard-valid label schema (constitution Principle V)
- [ ] T007 Create base entities/models that all stories depend on (with ownership table rows from plan.md)
- [ ] T008 Setup environment/configuration management with declared defaults (constitution Principle VI)

**Checkpoint**: Foundation ready - user story implementation can now begin in parallel

---

## Phase 3: User Story 1 - [Title] (Priority: P1) 🎯 MVP

**Goal**: [Brief description of what this story delivers]

**Independent Test**: [How to verify this story works on its own]

### Tests for User Story 1 (OPTIONAL - only if tests requested) ⚠️

> **NOTE: Write these tests FIRST, ensure they FAIL before implementation**

- [ ] T010 [P] [US1] Contract test for [endpoint] in tests/[path]
- [ ] T011 [P] [US1] Integration test for [user journey] in tests/[path]
- [ ] T012 [P] [US1] Property/fault-injection test for error and cancellation paths in tests/[path] (constitution XI: completion path identical for success/error/cancel — INV-M7)

### Implementation for User Story 1

- [ ] T013 [P] [US1] Create [Entity1] in src/sweet/[area]/[file].mojo (add ownership-table rows to data-model.md)
- [ ] T014 [P] [US1] Create [Entity2] in src/sweet/[area]/[file].mojo
- [ ] T015 [US1] Implement [Service/component] in src/sweet/[area]/[file].mojo (depends on T013, T014)
- [ ] T016 [US1] Implement [endpoint/feature] in src/sweet/[location]/[file].mojo
- [ ] T017 [US1] Add validation and error handling (Result errors per constitution X; no raise on budgeted paths)
- [ ] T018 [US1] Add observability for user story 1 operations: log records via ring slots (dynamic values copied — INV-L1/L2), metrics via per-core cells (0 alloc record path, M-contract), trace fields on request-path lines (T-contract)

**Memory & Ownership Verification for User Story 1** (constitution Principle II — required for runtime-touching stories):

- [ ] T019 [US1] Verify every new value's owner/tier/free point matches plan.md ownership table; confirm error/cancellation paths reclaim identically (INV-M2/M7)
- [ ] T020 [P] [US1] Verify zero-copy views stay within documented scope (INV-M5) and no pointer crosses a core boundary (INV-M3)

**Checkpoint**: At this point, User Story 1 should be fully functional and testable independently

---

## Phase 4: User Story 2 - [Title] (Priority: P2)

**Goal**: [Brief description of what this story delivers]

**Independent Test**: [How to verify this story works on its own]

### Tests for User Story 2 (OPTIONAL - only if tests requested) ⚠️

- [ ] T021 [P] [US2] Contract test for [endpoint] in tests/[path]
- [ ] T022 [P] [US2] Integration test for [user journey] in tests/[path]

### Implementation for User Story 2

- [ ] T023 [P] [US2] Create [Entity] in src/sweet/[area]/[file].mojo
- [ ] T024 [US2] Implement [Service] in src/sweet/[area]/[file].mojo
- [ ] T025 [US2] Implement [endpoint/feature] in src/sweet/[location]/[file].mojo
- [ ] T026 [US2] Integrate with User Story 1 components (if needed — note boundary ownership in data-model.md)
- [ ] T027 [US2] Add observability for user story 2 operations (INV-L/M/T conformance)

**Memory & Ownership Verification for User Story 2**:

- [ ] T028 [US2] Verify ownership table conformance and error/cancellation reclamation paths (INV-M2/M7)

**Checkpoint**: At this point, User Stories 1 AND 2 should both work independently

---

## Phase 5: User Story 3 - [Title] (Priority: P3)

**Goal**: [Brief description of what this story delivers]

**Independent Test**: [How to verify this story works on its own]

### Tests for User Story 3 (OPTIONAL - only if tests requested) ⚠️

- [ ] T029 [P] [US3] Contract test for [endpoint] in tests/[path]
- [ ] T030 [P] [US3] Integration test for [user journey] in tests/[path]

### Implementation for User Story 3

- [ ] T031 [P] [US3] Create [Entity] in src/sweet/[area]/[file].mojo
- [ ] T032 [US3] Implement [Service] in src/sweet/[area]/[file].mojo
- [ ] T033 [US3] Implement [endpoint/feature] in src/sweet/[location]/[file].mojo
- [ ] T034 [US3] Add observability for user story 3 operations (INV-L/M/T conformance)

**Memory & Ownership Verification for User Story 3**:

- [ ] T035 [US3] Verify ownership table conformance and error/cancellation reclamation paths (INV-M2/M7)

**Checkpoint**: All user stories should now be independently functional

---

[Add more user story phases as needed, following the same pattern]

---

## Agent experience *(Principle XIV)*

See `.kiro/specs/sweet-agent-experience/requirements.md`.

- [ ] [AX1] Identify affected operations and invariant owners. Add a failing fixture and a runnable check with exact paths.
- [ ] [AX2] Exercise offline discovery, stale data handling and repair. Attach the semantic diff and verification result.
- [ ] [AX3] Measure workflow correctness, context cost, edit count and time. Document unchanged surfaces and remaining gaps.

## Phase N: Polish & Cross-Cutting Concerns

**Purpose**: Improvements that affect multiple user stories

- [ ] TXXX [P] Documentation updates in docs/ (with evidence citations per constitution IX)
- [ ] TXXX Code cleanup and refactoring
- [ ] TXXX Run allocation-counting harness on reference workload — confirm budget claims (constitution III; regression gate)
- [ ] TXXX Run variance-gated benchmark validation — median AND variance (stdev %) AND p99.999 reported; 3% stdev publication gate; no hello-world results (constitution IV)
- [ ] TXXX Verify evidence citations: every plan decision traces to .kiro specs or docs/research (constitution IX)
- [ ] TXXX [P] Additional unit tests (if requested) in tests/
- [ ] TXXX Security hardening
- [ ] TXXX Run quickstart.md validation

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)**: No dependencies - can start immediately
- **Foundational (Phase 2)**: Depends on Setup completion - BLOCKS all user stories
- **User Stories (Phase 3+)**: All depend on Foundational phase completion
  - User stories can then proceed in parallel (if staffed)
  - Or sequentially in priority order (P1 → P2 → P3)
- **Polish (Final Phase)**: Depends on all desired user stories being complete

### User Story Dependencies

- **User Story 1 (P1)**: Can start after Foundational (Phase 2) - No dependencies on other stories
- **User Story 2 (P2)**: Can start after Foundational (Phase 2) - May integrate with US1 but should be independently testable
- **User Story 3 (P3)**: Can start after Foundational (Phase 2) - May integrate with US1/US2 but should be independently testable

### Within Each User Story

- Tests (if included) MUST be written and FAIL before implementation
- Models before services
- Services before endpoints
- Core implementation before integration
- Observability tasks after the operations they instrument
- Memory/ownership verification tasks after all state-creating tasks of the story
- Story complete before moving to next priority

### Parallel Opportunities

- All Setup tasks marked [P] can run in parallel
- All Foundational tasks marked [P] can run in parallel (within Phase 2)
- Once Foundational phase completes, all user stories can start in parallel (if team capacity allows)
- All tests for a user story marked [P] can run in parallel
- Models within a story marked [P] can run in parallel
- Different user stories can be worked on in parallel by different team members

---

## Parallel Example: User Story 1

```bash
# Launch all tests for User Story 1 together (if tests requested):
Task: "Contract test for [endpoint] in tests/[path]"
Task: "Property/fault-injection test for error and cancellation paths in tests/[path]"

# Launch all models for User Story 1 together:
Task: "Create [Entity1] in src/sweet/[area]/[file].mojo"
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Complete Phase 1: Setup
2. Complete Phase 2: Foundational (CRITICAL - blocks all stories; includes memory-infrastructure wiring)
3. Complete Phase 3: User Story 1 (including ownership verification and observability tasks)
4. **STOP and VALIDATE**: Test User Story 1 independently
5. Deploy/demo if ready

### Incremental Delivery

1. Complete Setup + Foundational → Foundation ready
2. Add User Story 1 → Test independently → Deploy/Demo (MVP!)
3. Add User Story 2 → Test independently → Deploy/Demo
4. Add User Story 3 → Test independently → Deploy/Demo
5. Each story adds value without breaking previous stories

### Parallel Team Strategy

With multiple developers:

1. Team completes Setup + Foundational together
2. Once Foundational is done:
   - Developer A: User Story 1
   - Developer B: User Story 2
   - Developer C: User Story 3
3. Stories complete and integrate independently

---

## Notes

- [P] tasks = different files, no dependencies
- [Story] label maps task to specific user story for traceability
- **Constitution Alignment** (sweet constitution v2.0.0):
  - Every new value MUST have an owner, tier, free point, and error/cancellation path matching plan.md's ownership table (Principle II — NON-NEGOTIABLE).
  - Hot-path tasks MUST respect the plan's allocation budget; the allocation-counting harness is the regression gate (Principle III).
  - Observability tasks MUST conform to INV-L1..L6 / M1–M10 / T1–T9; heavy tiers subscriber-gated (Principle V).
  - New automatic behaviors MUST land with their named knob + standing metric (Principle VI).
  - All code uses verified Mojo 1.x vocabulary (Principle I).
  - Tests MUST be proven to pass before task completion (Principle XI).
  - Claims in task descriptions referencing behavior/budgets MUST be traceable to plan.md evidence citations (Principle IX).
- Each user story should be independently completable and testable
- Verify tests fail before implementing
- Commit after each task or logical group
- Stop at any checkpoint to validate story independently
- Avoid: vague tasks, same file conflicts, cross-story dependencies that break independence, unowned allocations, undocumented view scopes
