# Drafting Sweet specifications

The [constitution](memory/constitution.md) governs the project. Start at the
[spec index](../../.kiro/specs/README.md) and edit the owning package directly.
Spec Kit generation, prompts and extension updates were retired on 2026-12-19.
There is no second feature tree under `sweet/specs/`.

| Destination in `.kiro/specs/<package>/` | Working template |
|---|---|
| requirements.md | [Specification](templates/overrides/spec-template.md) |
| design.md | [Design plan](templates/overrides/plan-template.md) |
| tasks.md | [Tasks](templates/overrides/tasks-template.md) |
| Review against the same criteria | [Checklist](templates/checklist-template.md) |

Update existing sections in place. Preserve the five architectural questions,
the choice of EARS and RFC language, and stable IDs. A scope decision can
leave design details open. Record those gaps alongside the decision.

When the compiler changes, update the Pixi manifest and lock together. Review
affected APIs, record the target and migration impact and reopen S1 admission.
Historical evidence keeps its original compiler and scope.

## Threat model template

For security-relevant features, add a threat-model section to the specification
with these prompts:

- **Assets and security goals:** data, credentials, service availability, and
  integrity properties that need protection.
- **Trust boundaries and data flows:** callers, network edges, parsers, storage,
  plugins, workers, and transitions between privilege or ownership domains.
- **Adversaries and capabilities:** anonymous or authenticated clients, malicious
  dependencies or extensions, and the inputs or resources each can control.
- **Threats and abuse cases:** spoofing, tampering, information disclosure,
  denial of service, privilege escalation, parser differentials, and lifetime or
  concurrency failures as applicable.
- **Mitigations and residual risk:** concrete requirements, enforcement point,
  failure behavior, and known gaps. Distinguish planned controls from implemented
  and verified controls.
- **Verification evidence:** tests or analysis tied to each security requirement,
  including boundary, malformed-input, resource-exhaustion, and negative cases.

Scope the model to the changed feature and its dependencies. Mark irrelevant
categories with a reason; do not treat an empty checklist as evidence of safety.
