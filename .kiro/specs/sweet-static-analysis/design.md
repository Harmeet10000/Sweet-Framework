# Architecture checks design

[Architectural review](requirements.md#architectural-review)

[Source tripwires](../../../verification/tooling/architecture.py) recognize selected spellings and verify [reviewed hashes](../../../verification/registry/bounds.json). Review any assumption or bound change with the diff, state counts and control outcomes. Update the disclosure before accepting a new baseline. Restrict direct OS calls to the private Linux adapter.

The lexical graph follows named local imports, aliases and re-exports from request modules to reactor internals. The first offending path is reported. Add compiler-resolved import edges, effect propagation, lifetime checking and measured logging thunks. Preserve a public API until external consumers are accounted for. The source scanner can miss indirect aliases and flag harmless text.

From the repository root run `verification/sweet verify --quick`. See the [runner](../../../verification/README.md) for setup and limitations.

## Proposed reference analysis

Start from changed Markdown and the reverse references to changed owners.
Resolve inline and reference-style links, local fragments and package aliases
against one revision. Ignore literal examples in code fences. Retain the
surrounding sentence, heading or table row for interpretation. Use the index
and live criterion anchors to resolve owners. Do not infer authority from a
directory alone. A package can contain both experiments and contracts.

Evaluate each use independently. A paragraph may cite a binding criterion
and its experimental evidence together. Resolve chains of binding references
to an owner and surface cycles with no definition. Classify indeterminate
prose as a review question. A missing review dependency produces a coverage gap.

For each finding report the rule, source and target locations, role, revision,
expected owner and minimal correction. For finalized decisions reuse the
[V-SPEC trace](../sweet-verification/requirements.md#contract-trace). Avoid
a parallel registry. Any later blocking mode requires the control cases in
[the acceptance plan](tasks.md#reference-analysis).
