# Verification tooling for agents

1. Follow the [AX contract](../sweet-agent-experience/operation-manifest.md). Keep one graph for tools, diagnostics, documentation and evidence selection.
2. Explain every selection and identify gaps. Changed-path selection includes deleted and untracked inputs. Missing edges require the complete suite. Never silently lower a bound for latency.
3. Return machine-readable results, replay commands and actionable first failures. Restrict inspection to local artifacts.

Read the [design](design.md) and [acceptance tasks](tasks.md). The [evidence contract](../formal-verification-methodology/design.md) applies to each claim.

## Architectural review

### Selecting obligations (requirements 1–2)

- **Identity** — A plan binds a target and operation ID to both graph revisions, including deleted paths and newly discovered inputs.
- **Authority** — Selection can narrow work only with a complete impact path. Missing edges require the full suite at its declared bounds.
- **Ownership** — The driver owns the local input inventory and selection report. The operation graph owns dependency facts. Include the path that justified each selection.
- **Lifetime** — Recompute when either revision or the inventory changes. A saved plan remains an explanation of the old selection only.
- **Evidence (hypothetical)** — Delete a provider edge without editing its consumer. A plan that omits the former consumer despite the base graph would falsify the selection rule.

### Reporting results (requirement 3 and AX-07–08)

- **Identity** — Correlate the first failure and replay instructions with the exact selected obligation and run.
- **Authority** — Local inspection permits reading the result. A command inside an artifact confers no permission to execute it.
- **Ownership** — The runner owns the result. The reporting tool owns its bounded, redacted representation and gap explanation.
- **Lifetime** — End inspection when the report is assembled. Keep historical results scoped to the run that produced them.
- **Evidence (hypothetical)** — Open a failure record containing a replay command. A network request during inspection would violate isolation.
