# Feature Specification: [FEATURE NAME]

**Feature Branch**: `[###-feature-name]`

**Created**: [DATE]

**Status**: Draft

**Owner** — [Package, stable criterion ID and anchor]

**Finalized · [date] · [criterion, only after approval]** — [Scope and exclusions.
Link the contract, evidence needed for each failure mode, applicable registry
claims and remaining work. Distinguish observation, S1 admission and release.
Omit this block while approval is pending.]

**Input**: User description: "$ARGUMENTS"

<!--
  SWEET OVERRIDE (constitution Principle IX): this template extends the
  core spec-template with sweet-mandated sections. Framing rule: these sections
  capture REQUIREMENT-LEVEL contracts (who owns what, when it is freed, what the
  budgets are, how components interact) — behavioral guarantees, not
  implementation choices. Concrete types, data structures, and algorithms belong
  in the package design. Removal rule: the memory/allocation/interaction/
  performance sections MAY be removed ONLY for features that provably touch no
  runtime behavior (docs/tooling-only); the Completion Report MUST state the
  removal justification. Evidence rule: every non-trivial claim MUST cite
  .kiro/specs/ or docs/research/ (Principle IX).
-->

## Mojo stability (Principle I, S1)

[Identify the behaviors that can be designed and modeled now. List held capabilities,
affected stories and exact upstream conditions for review. Default unknowns to held.
Use .kiro/specs/sweet-api-framework/mojo-stability.md.]

## User Scenarios & Testing *(mandatory)*

<!--
  IMPORTANT: User stories should be PRIORITIZED as user journeys ordered by importance.
  Each user story/journey must be INDEPENDENTLY TESTABLE - meaning if you implement just ONE of them,
  you should still have a viable MVP (Minimum Viable Product) that delivers value.

  Assign priorities (P1, P2, P3, etc.) to each story, where P1 is the most critical.
  Think of each story as a standalone slice of functionality that can be:
  - Developed independently
  - Tested independently
  - Deployed independently
  - Demonstrated to users independently
-->

### User Story 1 - [Brief Title] (Priority: P1)

[Describe this user journey in plain language]

**Why this priority**: [Explain the value and why it has this priority level]

**Independent Test**: [Describe how this can be tested independently - e.g., "Can be fully tested by [specific action] and delivers [specific value]"]

**Acceptance Scenarios**:

1. **Given** [initial state], **When** [action], **Then** [expected outcome]
2. **Given** [initial state], **When** [action], **Then** [expected outcome]

---

### User Story 2 - [Brief Title] (Priority: P2)

[Describe this user journey in plain language]

**Why this priority**: [Explain the value and why it has this priority level]

**Independent Test**: [Describe how this can be tested independently]

**Acceptance Scenarios**:

1. **Given** [initial state], **When** [action], **Then** [expected outcome]

---

### User Story 3 - [Brief Title] (Priority: P3)

[Describe this user journey in plain language]

**Why this priority**: [Explain the value and why it has this priority level]

**Independent Test**: [Describe how this can be tested independently]

**Acceptance Scenarios**:

1. **Given** [initial state], **When** [action], **Then** [expected outcome]

---

[Add more user stories as needed, each with an assigned priority]

### Edge Cases

<!--
  ACTION REQUIRED: The content in this section represents placeholders.
  Fill them out with the right edge cases. For sweet, edge cases MUST include:
  arena-cap exhaustion, mid-request cancellation, and cross-core data handoff
  whenever the feature touches request lifetimes (constitution Principle II).
-->

- What happens when [boundary condition]?
- How does system handle [error scenario]?
- [MANDATORY when the feature touches request lifetimes] What happens when the request is cancelled mid-flight — does data still get reclaimed identically to the success path (INV-M7)?

## Architectural review *(mandatory)*

Answer all five questions for each significant contract. Cite its permanent
package-qualified requirement ID. Reuse an answer by linking to the owning
section. Explain any inapplicable dimension and leave unresolved answers open
until the contract can be finalized.

| Question | Answer for this contract |
|---|---|
| **Identity** — What makes this the same logical thing? | [Stable key, scope and what survives retries, moves or version changes.] |
| **Authority** — Who is permitted to act on it right now? | [Actor, authority source, recheck point and behavior on revocation or missing proof.] |
| **Ownership** — Who is responsible for its resources? | [Owner, budget and handoff on success, failure or cancellation.] |
| **Lifetime** — What exact event makes retirement safe? | [Separate loss of eligibility, loss of permission and final resource release. Account for outstanding readers and delayed work.] |
| **Evidence** — What observation would demonstrate that the contract is wrong? | [One concrete sequence and observable violation. Distinguish planned evidence from results.] |

<!-- Keep logical identity independent of authority changes. Example: after a
lost acknowledgement and a role change, the original payment still exists.
A second charge or disclosure to the revoked caller would violate the contract. -->

## Requirements *(mandatory)*

### Requirement language *(mandatory)*

**Selected notation** — [EARS+ or RFC-style BCP 14. If both apply, name the
sections that use each and explain the choice in one sentence.]

| Use | Best fit | Writing pattern |
|---|---|---|
| EARS+ | Behavior under specific conditions | [WHERE feature] [WHILE state] [WHEN event], the component SHALL produce an observable response. |
| EARS+ for unwanted behavior | Rejection, recovery or a safety boundary | IF the unwanted condition occurs, THEN the component SHALL take the specified action. |
| RFC-style BCP 14 | Protocols, interfaces and compatibility across implementations | The named participant MUST, SHOULD or MAY perform the stated action under the given constraints. |

<!-- Keep the chosen declaration and replace these instructions and examples.
Use one authoritative statement per obligation. Cross-reference its ID elsewhere.

For EARS+, omit irrelevant clauses. Use at most one trigger. Choose WHEN for
an event or IF … THEN for an unwanted condition. Express an invalid event in
one IF clause. An unconditional guarantee needs neither. Refine the stakeholder,
action, object, scope and timing when these affect the outcome.

For RFC-style sections, identify peers, scope and versions. Define the contract,
error handling, compatibility and security implications where applicable.
MUST and MUST NOT are absolute. Explain permissible exceptions and consequences
for SHOULD and SHOULD NOT. For MAY, specify peer behavior if the option is absent.
Cite the relevant protocol section when claiming conformance. Keep the following
declaration only for sections using RFC-style language.
-->

In RFC-style sections, requirement keywords carry their BCP 14 meanings only
when written in uppercase, as defined by [RFC 2119](https://www.rfc-editor.org/rfc/rfc2119)
and [RFC 8174](https://www.rfc-editor.org/rfc/rfc8174).

### Functional Requirements

Keep each published ID stable within its package. Append new criteria, retain
tombstones for retired IDs and map splits to their predecessor. Record which
evidence a changed criterion invalidates.

<!-- Choose examples that fit the contract and remove the rest.
EARS+ examples
- FR-001 — WHEN the inbox commits a verified event, the receiver SHALL acknowledge acceptance.
- FR-002 — IF the inbox commit fails, THEN the receiver SHALL withhold a success response.
- FR-003 — WHERE shared reads are enabled, WHILE another reader is waiting, WHEN one reader cancels, the cache SHALL detach only that reader.

RFC-style examples
- FR-004 — A publisher MUST preserve the event ID across delivery attempts.
- FR-005 — A consumer MAY ignore an unknown optional field. The producer MUST support consumers that omit it.

The [EARS+ tutorial abstract](https://crisys.cs.umn.edu/re2012/tutorialprogram.shtml)
describes progressive refinement. The [EARS pattern guide](https://www.jamasoftware.com/media/2023/12/adopting-the-ears-notation-to-improve-requirements-engineering.pdf#page=5)
shows clause order. Keep rationale and examples separate from obligations.
-->

- **FR-001** — [One obligation in the selected notation, including its observable result.]
- **FR-002** — [Failure or boundary behavior, including what must remain unchanged.]
- **Open question** — [NEEDS CLARIFICATION — identify the unresolved choice and affected criterion, or remove this line.]

### Non-Functional Requirements (Constitution Alignment)

<!--
  SWEET OVERRIDE: the generic UX/Core-Web-Vitals NFRs are replaced by sweet's
  binding NFR families (constitution Principles II–V). Every runtime-touching
  feature MUST state where it stands on each; "must not regress" is the floor.
-->

- **NFR-001** (Memory, Principle II): All new request-path state MUST have an explicit owner, allocation tier, and free point; the request hot path MUST draw only from budgeted pools/arenas (INV-M6). No regression against INV-M1..M8 is acceptable.
- **NFR-002** (Allocation budget, Principle III): The reference hot path MUST NOT exceed the stated allocation budget (target: 0 heap allocations per request; stated exceptions require measurement).
- **NFR-003** (Latency & memory under load, Principle III): Median and p99 latency under sustained load and worst-case memory MUST stay within the declared budgets; the budget formula MUST remain derivable from configuration.
- **NFR-004** (Observability, Principle V): Every new operation MUST be observable without breaking the zero-alloc hot path — log records conform to sweet-logger INV-LOG-1..10, metric record paths are allocation-free with CardinalityGuard-valid labels, and request-path correlation fields (`trace_id`/`span_id`) are carried where applicable.
- **NFR-005** (Testing, Principle XI): The feature MUST be verifiable via property tests / fault injection on its error and cancellation paths, and MUST NOT introduce allocations that the allocation-counting CI gate would catch.

### Memory Ownership & Lifetime Requirements *(mandatory for runtime-touching features)*

<!--
  ACTION REQUIRED: State the ownership contract at the requirement level, per
  constitution Principle II / docs/research/02 §3.2 (ownership-table shape).
  "Implementation" here means naming the owning component and the lifetime —
  NOT choosing data structures (that is plan-level).
-->

For each kind of data the feature introduces or touches, state: **who owns it, which allocation tier it lives in (process-static / per-core pooled / connection / request), when it is freed, and what happens on error and cancellation paths.**

| Data / value | Owner (component + core) | Tier | Freed when | Error / cancellation path |
|---|---|---|---|---|
| [e.g., parsed request views] | [reactor request runner] | [request arena] | [request completion — success, error, or cancel via one shared path (INV-M2/M7)] | [identical completion path] |
| [e.g., long-lived cache entry] | [per-core slot pool] | [per-core pooled] | [explicit eviction] | [never crosses cores; INV-M3] |

**View discipline**: any zero-copy view (`Span`/`StringSpan`) MUST have a documented scope; crossing a tier boundary (retain past request end, cross a core) MUST copy (INV-M5). State which views the feature exposes and their exact scope.

### Allocation & Zero-Copy Requirements *(mandatory for runtime-touching features)*

- **Hot-path allocation budget**: [state the budget, e.g., "0 heap allocations per request on the reference workload; ≤2 amortized for block acquisition"]
- **Zero-copy strategy**: [state where zero-copy views are used and their scope; where data is copied at tier boundaries; justification per docs/research/02 §1.2 decision 5]
- **Budget deltas**: [state how the feature changes the worst-case memory budget formula terms, if at all]

### Component Interaction Requirements *(mandatory when the feature spans components)*

<!--
  ACTION REQUIRED: Describe how the feature changes or depends on the
  interactions between the framework's subsystems — ORM × HTTP transport ×
  logger × allocators × reactor. State the data flowing across each boundary
  and its ownership (docs/research/02 §2.3 hop table is the model).
-->

- **[Component A] → [Component B]**: [what flows; owned or borrowed; freed when; INV satisfied]
- **[Component B] → [Component C]**: [...]

### Key Entities *(include if feature involves data)*

- **[Entity 1]**: [What it represents, key attributes without implementation]
- **[Entity 2]**: [What it represents, relationships to other entities]

## Performance Targets & Measurement *(mandatory for runtime-touching features)*

<!--
  ACTION REQUIRED: Concrete numbers + method, per constitution Principles
  III/IV. "Fast" without a number, workload, and method is a spec defect.
-->

- **PT-001 (latency)**: [e.g., p50 ≤ X µs, p99 ≤ Y µs] under [workload: e.g., 1KB JSON request/response, keep-alive, sustained load at 90% of calibrated peak]
- **PT-002 (throughput)**: [e.g., ≥ N req/s per core] under [same workload]
- **PT-003 (memory)**: [e.g., RSS within budget formula bounds ±10% for 30 min under saturating load]
- **Measurement method**: [harness per A8b-8: per-op timing, ≥10^5 ops or calibrated-peak wrk2 rounds, median AND variance (stdev %) AND percentiles to p99.999; 3% stdev gate; no hello-world benchmarks]
- **Regression gate**: [e.g., allocation-counting harness shows 0 new allocations on the reference workload]

## Agent experience *(Principle XIV)*

See `.kiro/specs/sweet-agent-experience/requirements.md`.

Describe the smallest realistic agent task. List stable operation and invariant IDs,
effects, ownership, capability gaps, offline answers, failing witness and exact recheck.
Specify the correctness and context budget. For internal changes identify affected consumers.

## Success Criteria *(mandatory)*

<!--
  ACTION REQUIRED: Define measurable success criteria.
  These must be technology-agnostic and measurable.
-->

### Measurable Outcomes

- **SC-001**: [Measurable metric, e.g., "Users can complete account creation in under 2 minutes"]
- **SC-002**: [Measurable metric, e.g., "System handles 1000 concurrent users without degradation"]
- **SC-003**: [User satisfaction metric, e.g., "90% of users successfully complete primary task on first attempt"]
- **SC-004**: [Business metric, e.g., "Reduce support tickets related to [X] by 50%"]

## Evidence Citations *(mandatory)*

<!--
  ACTION REQUIRED (constitution Principle IX): every non-trivial claim in this
  spec MUST trace to evidence. List the sources consulted and anchor claims to
  them. Numbers MUST be labeled [measured] / [est.] / [design].
-->

| Claim / requirement | Evidence source | Notes |
|---|---|---|
| [e.g., arena reset owned by request runner] | [docs/research/02-memory-architecture.md §3.2, INV-M2] | [binding] |
| [e.g., current Mojo vocabulary] | [docs/research/01-mojo-toolchain-verification.md §2.5] | [verified toolchain] |

**Research reports consulted**: [e.g., docs/research/01, 02, 05 — list ALL that informed this spec]
**Pending ratifications referenced**: [e.g., "pin migration (docs/research/01 §1.3) — PENDING RATIFICATION"] or "none"

## Assumptions

<!--
  ACTION REQUIRED: The content in this section represents placeholders.
  Fill them out with the right assumptions based on reasonable defaults
  chosen when the feature description did not specify certain details.
-->

- [Assumption about target users, e.g., "Users have stable internet connectivity"]
- [Assumption about scope boundaries, e.g., "Mobile support is out of scope for v1"]
- [Assumption about data/environment, e.g., "Existing authentication system will be reused"]
- [Dependency on existing system/service, e.g., "Requires access to the existing user profile API"]
