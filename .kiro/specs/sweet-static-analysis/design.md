# Architecture checks design

[Architectural review](requirements.md#architectural-review)

[Source tripwires](../../../verification/tooling/architecture.py) recognize selected spellings and verify [reviewed hashes](../../../verification/registry/bounds.json). Review any assumption or bound change with the diff, state counts and control outcomes. Update the disclosure before accepting a new baseline. Restrict direct OS calls to the private Linux adapter.

The lexical graph follows named local imports, aliases and re-exports from request modules to reactor internals. The first offending path is reported. Add compiler-resolved import edges, effect propagation, lifetime checking and measured logging thunks. Preserve a public API until external consumers are accounted for. The source scanner can miss indirect aliases and flag harmless text.

From the repository root run `verification/sweet verify --quick`. See the [runner](../../../verification/README.md) for setup and limitations.
