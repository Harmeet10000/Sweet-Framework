# Spec Kit lifecycle and version policy

## Version and upgrade policy

The constitution is the binding source for language and dependency policy. A
compiler or dependency upgrade is a reviewed change: update the declared pin and
lock data together, record the target and compatibility impact, and review
release notes and affected APIs before relying on the new version. Do not infer a
supported version range from an old draft or an audit snapshot. Record unresolved
compatibility questions as explicit blockers rather than claiming migration
success.

### Spec Kit CLI

Use the exact reviewed `specify` release and source revision recorded in the feature
plan. Where no baseline is recorded, select and record it in a supervised cycle
before regenerating shared files. Do not track a floating latest version. On upgrade,
compare generated output in isolation, preserve all three overrides, check the
checklist sections against the constitution and require a no-change constitution
pass before adoption. Record any changed defaults, review and rollback version.
Start with a bounded feature before applying the cycle to a systems change.

## Spec Kit cycle

Use the repository's configured Spec Kit templates and workflow registry for
feature work. The cycle is specification, plan, task breakdown, implementation,
and review against the constitution. Keep generated artifacts with the feature
and cite evidence for decisions. A template is guidance for producing a reviewable
artifact; it does not itself ratify a policy, approve a change, or prove that a
cycle has passed. Do not claim a supervised cycle or successful gate without a
recorded artifact and evidence.

## Architectural review

Use the [Sweet spec override](templates/overrides/spec-template.md) for the five
mandatory questions. Preserve them on template upgrades. The plan links to the
answers and the [checklist](templates/checklist-template.md) reviews them under
CHK023–024. The same [drafting rules](../../.kiro/specs/README.md#drafting-rules)
apply to package specifications written directly in Kiro.

## Requirement language

Use the [template guidance](templates/overrides/spec-template.md#requirement-language-mandatory)
to select EARS+ for behaviors, RFC-style BCP 14 for conformance rules, or
both for distinct sections. Preserve the choice and CHK025–026 on upgrades.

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
