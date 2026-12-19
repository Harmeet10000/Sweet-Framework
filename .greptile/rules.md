# Sweet review standards

Use `sweet/.specify/memory/constitution.md` for the binding principles and
`.kiro/specs/README.md` to locate each contract's owner. Check the decision
register and stress-test amendments against later owner decisions. Distinguish
a historical observation, a proposed design, a tested behavior and a release claim.

## Runtime and admission

- Apply [N1](../.kiro/specs/sweet-api-framework/native-migration.md) to shipped
  runtime and libraries. Require Mojo throughout, including fallback paths.
  Inspect static links, loaders, generated objects and helper processes.
  Allow the audited system ABI, private OS calls and isolated verification tools.
  Flare is a design reference. The old FFI migration grants no defect exemptions.
- Apply [S1](../.kiro/specs/sweet-api-framework/mojo-stability.md) independently.
  Hold implementation and release until the target and upstream stability
  marker are documented for every required API, including implicit operations,
  overloads, generated calls and OS bindings. A passing build is insufficient.
  Design, formal work and observation of existing artifacts may continue.
- Compare active compiler claims with `pixi.toml` and the resolution in
  `pixi.lock`. Check derived claims in the README and the
  [environment matrix](../docs/supported-environments.md) for drift.
  Separate the Linux x86-64 epoll bootstrap from optional io_uring requirements.
  Preserve explicitly dated compiler observations.
- Apply [STY-06 and STY-12](../.kiro/specs/sweet-style/requirements.md) to
  changed Mojo and normative examples. Check tokens in context. Do not flag
  `^` or `StringSlice` solely because they appear in older material.

## Specifications and evidence

- Apply [SPEC-REF-01…05](../.kiro/specs/sweet-static-analysis/requirements.md#specification-references).
  Treat governing requirements, evidence, provenance and navigation separately.
  Flag delegated obligations, dangling owners and unsupported release claims.
  Keep legitimate evidence links. Include affected inbound references on moves.
- Check evidence against the actual failure mode. Require local and integration
  cases where applicable. A policy decision can have no formal claim.
  Keep unexecuted controls and missing results visible.

- Treat the external OKF bundle as a secondary lead, never as proof. For every
  OKF-derived claim use the `OKF-T0…T4` tiers and mandatory `okf_usage` record
  defined in `docs/research/README.md`. T1 requires opening and citing the
  primary URL with access date; T2 is attributed synthesis; T3 is reported,
  not reproduced; T4 is stale or unqualified pending re-verification; T0 is
  quarantined. Never put OKF material into specs as evidence or design input.
- Check OKF-based reports against the correction register, expiry metadata,
  version scope, and the pinned external bundle hash. A successful structural
  validator is not factual verification. Do not invent URLs, hashes, access
  dates, or resolved primary sources. Review any mirror or copied excerpt for
  hash, provenance, license, and drift before use.
- Compare the merge base with the reviewed head. Cite the changed lines
  and confirm each issue still exists at that head. Resolve linked contracts
  at that head before reporting a contradiction. For local edits use the
  reviewed working copy. When a dependency is missing from the review input,
  identify the coverage gap and avoid inferring a deletion from an older copy.
- For migrations, try two changes on one table and a pair of mutually
  referencing tables. Each change must survive planning exactly once.
  Check availability of the referenced key when the constraint is installed.
- Trace owners, view lifetimes and release cores to sweet-memory requirements
  2–5 and their properties. Include cleanups, returned blocks and secret
  wiping when evaluating reset cost.
- Check the shared shutdown deadline from scheduler drain through pool closure and
  confirm a saturated scheduler never publishes work in its skip branch.
- Use the scoped context in `files.json`. Report unavailable sources explicitly.

- Trace each testable EARS criterion through design, invariants, properties
  and tests. Resolve IDs in their owning package. Flag undefined, unused or
  repurposed IDs and give both locations when contracts disagree.
- For DR-19, the [logger design ledger §12](../.kiro/specs/sweet-logger/design.md)
  defines each defect and [R5 §3.1.3](../docs/research/05-observability.md) records
  their origin. Compare both with
  [logger tasks](../.kiro/specs/sweet-logger/tasks.md). After admission,
  fix D4 (file sink data loss on rewrite) and D5 (UDP socket reuse, teardown and datagram cap) first.
  Keep the historical combined client/logger spec for provenance.
- Check allocation and free on the same core, timeout and cancellation paths,
  V1 multi-instance cron leadership via PostgreSQL advisory lock (scheduler
  Req 11), and versioned NDJSON evolution (observability T11, Principle XIII).
  Check the agent workflow and verification evidence under Principle XIV.
- Cite evidence for substantive claims. Require a workload and measurement
  method for performance budgets. Label estimates with assumptions and mark
  unverified leads, including claims from the Grok transcript. Cite primary
  sources for verification and flag missing or contradictory evidence.
