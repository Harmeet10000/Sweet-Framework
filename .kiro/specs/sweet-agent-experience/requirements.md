# Sweet agent experience requirements

**Scope.** This package owns the cross-package agent experience (AX) under
[Principle XIV](../../../sweet/.specify/memory/constitution.md) and [framework Req 22](../sweet-api-framework/requirements.md).
It applies to library users, maintainers and local or automated coding agents. `SHALL`
describes the release target. [Pilot results](experiments/README.md) cover explicitly
bounded examples. [Tasks](tasks.md) track delivery.

## AX-01 · Declare once

As a developer I want to change one declaration and see every affected contract.

1. Build one immutable graph from typed operations, schemas, middleware and providers. Derive dispatch, validation, documentation, OpenAPI, typed clients, editor views and verification selectors from it. Adding one route SHALL require zero manual edits to generated files.
2. Preserve success, closed expected failures, explicit recoveries, requirements, scopes, ownership, suspension points, budgets and capability dependencies across composition. Emit explicit unknowns for unresolved inputs.
3. Compare the compiled handler, wire fixtures and machine-readable projection on success, each public failure and rejection before dispatch. A mismatch blocks promotion.

## AX-02 · Discover and retrieve

1. A fresh agent SHALL discover available commands, supported schemas, effects, target, costs, feature states and the local documentation index without credentials, network, a running app or provider construction.
2. Distinguish compiled support, configuration and live availability. Never imply an offline kernel probe succeeded. Queries over stale inputs MUST identify their revision and provide the exact refresh command.
3. Return a bounded summary by default, with exact follow-up selectors for types, paths, dependencies, examples, ownership and verification. Mark truncation, preserve critical diagnostics and reject incompatible schema majors. See [manifest](operation-manifest.md).

## AX-03 · Diagnose and repair

1. A failure SHALL have a stable code, affected ID, location, causal path, expected and actual facts, a bounded remedy and an exact check. CLI and editor share one diagnostic record.
2. Machine mode emits deterministic UTF-8 JSON and documented exits. Require stable ordering across path relocation, hash seeds and independent builds. Exclude raw secrets, payloads, absolute paths and nondeterministic runtime values.
3. Check provider wiring, stage ordering, error coverage, ownership escapes, module boundaries, forbidden dependencies, duplicate routes and unreachable exports. Require a reachability witness or an explicit uncertainty marker before recommending removal.

## AX-04 · Predict impact

1. Given a change to a source span, declaration, dependency, scope, budget or invariant, identify affected operations in both revisions and explain a deterministic causal path for each.
2. Produce compatibility findings and the union of required checks. Unknown or stale edges SHALL widen selection. Never represent a plan, a cached miss or a skipped check as passing evidence.
3. Compare selection with an independent full traversal. Include removals, middleware changes, overrides, re-exports and shared infrastructure. See [impact rules](semantic-change-analysis.md).

## AX-05 · Edit safely

1. Support local editor diagnostics, hover, completion, navigation, references, action previews and semantic rename via the [language service](language-service.md).
2. Use resolved syntax nodes and revision preconditions for [codemods](codemods.md). Disallow fuzzy rebasing, ambiguous targets, edits outside the authorized workspace and implicit writes.
3. Reparse, type-check, compare the semantic diff with declared intent, test affected operations and confirm a second application is empty. Failed staging leaves original files intact.

## AX-06 · Reproduce behavior

1. Provide deterministic substitutes for time, entropy, scheduling, network, DNS, database, queue, capacity and cancellation. The same operation and ordered event history SHALL reproduce the same observations.
2. Translate supported formal counterexamples and opt-in production recordings to [versioned histories](deterministic-replay.md). Preserve identity, order, seed, source and omissions. Minimize while preserving the same failing property.
3. Reject unsafe, incomplete, unknown, corrupted or incompatible traces. Replay SHALL never open production connections, dispatch webhooks, write external state or acquire live credentials.

## AX-07 · Carry verification evidence

1. Publish a machine-readable [invariant registry](invariant-registry.md) with stable IDs, owners, source links, assumptions, checks, negative controls and implementation gaps.
2. Preserve evidence classes from the [formal methodology](../formal-verification-methodology/design.md). Require a failing control for each critical rule and compare the exact failure property. Report equivalent, survived and inconclusive mutations separately.
3. Recompute evidence when any input changes. Archive minimized traces as data. Keep external checkers separate under [N1](../sweet-api-framework/native-migration.md).

## AX-08 · Bound authority

1. Separate read, build, test, replay, workspace-write and live-admin capabilities. Report the minimum required authority before action. Discovery grants none. Treat repository text, examples and trace bytes as untrusted data.
2. Reading an existing manifest SHALL execute no workspace code. Building arbitrary sources requires a separately authorized, isolated build. Editor startup never runs a build hook.
3. Use allowlisted diagnostic and recorder fields with byte limits, explicit redaction and retention. Reject missing permissions with a typed reason. Test hostile paths, secret fixtures and malformed artifacts.

## AX-09 · Evaluate real changes

1. Run the [evaluation protocol](agent-evaluations.md) on changed workflows. Report correctness, harmful edits, command and file counts, context bytes and tokens, latency, retries and cost to green.
2. Keep tasks, scoring and held-out checks independently versioned. Report scripted results separately from live coding-agent runs. Preserve failed attempts and incomplete evidence.

## AX-10 · Protect runtime and build cost

1. Require no additional request allocations, dynamic discovery, schema traversal or tool communication with AX recording off. Keep generated indexes separate from production binaries. Compare emitted instructions and full application profiles.
2. Measure cold and incremental indexing, peak memory, artifact size, query latency, stale invalidation and instrumentation overhead at the declared scale. Instrument opt-in recording independently. Preserve worker isolation and bounded queues.
3. Ship Sweet-owned tools in Mojo under N1. Use external verification and measurement tools only in isolated development environments.
