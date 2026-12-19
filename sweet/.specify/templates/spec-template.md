# Feature Specification: [FEATURE NAME]

**Feature Branch**: `[###-feature-name]`

**Created**: [DATE]

**Status**: Draft

**Input**: User description: "$ARGUMENTS"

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
  Fill them out with the right edge cases.
-->

- What happens when [boundary condition]?
- How does system handle [error scenario]?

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

- **NFR-001** (Testing): All new functionality MUST be independently testable with explicit acceptance criteria.
- **NFR-002** (UX): The user interface MUST conform to established design system guidelines and responsiveness targets.
- **NFR-003** (Performance): Core Web Vitals (LCP, INP) MUST remain within acceptable ranges, and backend services MUST manage resources efficiently without regressions.

### Key Entities *(include if feature involves data)*

- **[Entity 1]**: [What it represents, key attributes without implementation]
- **[Entity 2]**: [What it represents, relationships to other entities]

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
