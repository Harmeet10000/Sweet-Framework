# Semantic diffs, architecture lint and verification selection

[Architectural review](requirements.md#architectural-review)

Build typed directed edges from consumers to dependencies. Distinguish declaration,
middleware order, schema, provider, scope, ownership, capability, import, evidence and
test edges. Each edge carries a source range, target profile and derivation. Name each
profile explicitly. Test overrides never erase production edges.

## Change algorithm

1. Validate both snapshots. Normalize source spans to stable IDs. Classify additions,
   removals, renames with explicit aliases, public changes, implementation-only edits
   and documentation-only edits. Preserve unknowns.
2. Seed both graphs with changed and removed nodes. Walk reverse edges to a fixed point
   in each. Union the operation sets. A new graph alone loses former consumers.
3. For each affected operation walk forward to its obligations and prerequisites.
   Include changed owners' own unit checks even if an operation disappeared. Deduplicate
   by check ID, parameters, revision and profile. Use a deterministic shortest path for
   explanation. Retain alternate paths for expansion.
4. On missing metadata, dynamic edges, stale caches, inconsistent builds or unsound
   reachability, select the enclosing package suite or entire workspace. Report SW452
   and a reason. A valid empty result needs a complete graph and an explicit explanation.
5. Return the plan as data. Resolve check IDs against a trusted local registry only at
   authorized execution time. Preserve skipped, missing and failed obligations.

Bound graph indexing by vertices and edges. Cache per snapshot and profile. Traverse
shared subgraphs once per selection where possible. Report nodes visited, memory and
latency for high-fan-out edits. Cross-check incremental answers against a clean rebuild.

## Compatibility

| Change | Default classification |
|---|---|
| Remove an operation, tighten accepted input, alter method/path or remove a response | Breaking |
| Add required port, error tag, capability, narrower lifetime or increased budget | Consumer review required, breaking where callers rely on the old contract |
| New optional input with compatible default | Additive after collision and serialization checks |
| Reorder middleware or retries | Behavioral review even when schemas are unchanged |
| Change text or file location only | Refresh docs or source index. Keep wire contract unchanged |

## Architecture and dead code

Use resolved imports including aliases, re-exports, generated dependencies and target
conditions. Reject direct access to private OS adapters outside their owning module,
unapproved cross-package internals and N1 violations. Check the built artifact separately
for static and dynamic dependencies. Seed reachability with public APIs, CLI, entrypoints,
exports, declarations, configuration and tests. Unknown reflection, optional features or
external consumers block an automatic deletion. Prefer deprecation with a reviewed
migration. A successful text search cannot establish reachability.

The [graph pilot](experiments/verify.py) cross-checks 600 selections against forward
expansion. A separate two-snapshot case removes the Users → Db edge. The new graph
alone finds no Db consumers. Unioning the two snapshots preserves both former consumers
and their checks. Production source invalidation and resolved import analysis remain open.
