# Requirements: Sweet Debugging & Diagnostics Experience

**Status:** Normative design target; implementation is held by S1 and N1.
**Scope:** Sweet Runtime, Offline CLI, and Admin UDS.
**Authority:** Sweet Constitution; [Canonical Operation IR](../sweet-api-framework/operation-ir.md); [Request Lifecycle Performance](../sweet-api-framework/request-lifecycle-perf.md); [Sweet Memory](../sweet-memory/design.md); [Deterministic Replay](../sweet-agent-experience/deterministic-replay.md).
**Evidence precedence:** Sweet research and established `.kiro` specifications take precedence over generic defaults. The five primary books named in Evidence & Traceability ground design choices; the book citations are not claims of independent benchmark results.

## 1. Purpose, Scope, and Normative Language

Sweet debugging provides deterministic, bounded, privacy-preserving ways to understand, reproduce, localize, and pin runtime failures. It does not add dynamic reflection, unbounded telemetry, request-path heap allocation, debugger attachment requirements, or live external effects. `SHALL` states a requirement. A stated `[design]` target is not measured evidence.

The design covers nine first-class debugging primitives derived from David J. Agans's *Debugging: The 9 Indispensable Rules*: offline system understanding; seeded failure reproduction; live and postmortem observation; pipeline bisection; one-variable isolation; immutable audit trails; environment sanity checks; safe fresh-view incident export; and regression pinning. They are framework interfaces, not advice for individual users.

### 1.1 Vocabulary

- **CanonicalOpIR:** the immutable, authoritative operation and schema description frozen by `AppPlan.freeze()`.
- **Flight Recorder:** the always-on, per-core, fixed-capacity record of the most recent runtime transitions.
- **Core Timeline:** the opt-in, fixed-width event stream that classifies CPU and wait behavior.
- **Wide Request Event:** the bounded, structured per-request observation assembled through `sweet-observability`.
- **Debug Session Bundle:** the immutable, revision-bound, hash-chained record of a debugging session.
- **Incident Bundle:** a self-contained, redacted export for offline analysis.
- **Sans-I/O snapshot:** explicit protocol or pipeline state captured at a stage seam, with no live socket or provider access.
- **Coding Agent:** a local or automated agent operating only with explicitly granted capabilities.
- **S1 / N1:** the stable API marker admission gate and pure-Mojo runtime/tooling boundary, respectively, in the Constitution and [native migration decision](../sweet-api-framework/native-migration.md).

## 2. Cockburn Use Cases

Each workflow uses Alistair Cockburn's formal template. Main success scenarios describe the normal path; numbered extensions describe alternate or failure paths. Every use case includes guarantees that remain in force on failure, abort, timeout, or overflow.

### UC-DBG-01 — Inspecting a Frozen Operation

- **Goal Level:** User-Goal 🌊 Sea-Level
- **Primary Actor:** Developer; Coding Agent
- **Scope (System under Design):** Offline CLI
- **Stakeholders & Interests:** Developer and Coding Agent need exact, revision-pinned behavior without booting the application; application users need no runtime effect; maintainers need one source of truth; security owners require that inspection reveal no secret values.
- **Preconditions:** The selected frozen IR snapshot is available and passes schema/version validation; no runtime or provider is required.
- **Minimal Guarantees:** No socket, DB, provider, or application code is started; output is bounded and deterministic; `@secret` values are never rendered; unavailable or stale IR is reported as unavailable, not inferred.
- **Success End Condition:** The caller receives the selected operation's ordered middleware, required/provided ports, budgets, error-to-wire mappings, and transport projections, each tied to the input revision.
- **Trigger:** A caller runs `sweet inspect`, `sweet explain`, `sweet graph`, or `sweet inspect-state`.
- **Main Success Scenario:**
  1. The caller selects an operation, graph, or captured state and an output mode.
  2. The CLI resolves the matching immutable IR or snapshot and verifies its revision and digest.
  3. The CLI derives the requested projection from CanonicalOpIR and the declared snapshot schema.
  4. The CLI emits stable, bounded JSON or a human-readable table with provenance and truncation markers.
  5. The CLI returns an exit status that distinguishes success, stale input, unsupported data, and invalid selection.
- **Extensions:**
  - **2a.** No matching IR exists: report the exact generation/refresh command and stop without booting the runtime.
  - **2b.** A digest or schema is incompatible: reject the snapshot and identify the mismatch.
  - **3a.** A requested state field is redacted or absent: show its redaction/absence marker without substituting a value.
  - **4a.** Output exceeds the configured byte or item limit: preserve critical diagnostics, mark truncation, and provide a narrower selector.

### UC-DBG-02 — Reproducing a Failure Deterministically

- **Goal Level:** User-Goal 🌊 Sea-Level
- **Primary Actor:** Developer; Coding Agent
- **Scope (System under Design):** Offline CLI
- **Stakeholders & Interests:** The reporter needs the same failure and first divergence; application owners require zero production side effects; maintainers need a legal and complete event history; security owners require synthetic or allowlisted inputs and no secret-bearing traces.
- **Preconditions:** A supported scenario or validated bundle identifies the operation, initial state, model/profile digests, and substitute ports; replay has explicit local authority.
- **Minimal Guarantees:** Replay cannot connect to production or execute live external writes; uncontrolled time, randomness, network, filesystem, and provider access are unavailable; capacity, time, and event counts are bounded; partial or incompatible histories are not presented as reproductions.
- **Success End Condition:** The caller receives deterministic observations, the first divergent event or invariant, completeness status, and a minimized legal reproducer when minimization is supported.
- **Trigger:** A caller runs `sweet replay <bundle>` or `sweet simulate --seed`.
- **Main Success Scenario:**
  1. The caller selects an operation, scenario, and either a complete event history or a seed and scheduler version.
  2. The CLI validates schema, event sequence, identities, generations, redaction status, digests, limits, and required local permissions before execution.
  3. The runner binds `TestClock`, `TestRandom`, deterministic scheduling, and explicit fake ports.
  4. The sans-I/O state machines consume the immutable event sequence or generated legal schedule.
  5. The runner checks declared invariants after each transition and records bounded observations.
  6. The CLI reports the first divergence, final outcome, and any omitted or unsupported behavior.
- **Extensions:**
  - **2a.** The trace has gaps, unknown required fields, invalid transitions, or an incompatible revision: reject before execution.
  - **2b.** A field required for a decision was redacted: mark the case partial and request a synthetic reproducer.
  - **3a.** A requested effect has no fake adapter: stop with an unsupported-effect diagnostic; never fall back to a live adapter.
  - **4a.** A seed is replayed under a different scheduler version: report that the seed alone is not equivalent to the original event sequence.
  - **5a.** Replay exceeds a limit or encounters an invariant failure: stop at a safe transition and preserve the bounded failure record.

### UC-DBG-03 — Observing a Live or Postmortem Core

- **Goal Level:** User-Goal 🌊 Sea-Level
- **Primary Actor:** On-Call Operator; Developer
- **Scope (System under Design):** Sweet Runtime / Admin UDS
- **Stakeholders & Interests:** Operators need crash and hang evidence without blocking service; application users require uninterrupted request progress; maintainers need per-core causal ordering; privacy owners require redaction and bounded retention.
- **Preconditions:** The runtime reserves fixed per-core recorder memory before serving; Admin UDS access is authorized for live snapshots; postmortem input is an identified core file or recorder image.
- **Minimal Guarantees:** Snapshot reads do not pause a reactor, acquire request-path locks, allocate on the request path, or return raw secret values; recorder overflow is counted and marks evidence incomplete; diagnostics are best-effort and cannot delay failure handling.
- **Success End Condition:** The caller receives a consistent bounded snapshot of recent transitions, selected core timeline events, wide request events, heartbeat and resource indicators, with revision and completeness metadata.
- **Trigger:** The operator requests `sweet trace --core <id> --duration <duration>`, a live Admin UDS snapshot, or postmortem analysis.
- **Main Success Scenario:**
  1. The caller authenticates to Admin UDS or supplies a local core file and selects a core/time window.
  2. The system verifies access, byte limits, recorder sequence markers, core identity, and build fingerprint.
  3. The runtime or offline reader copies a bounded snapshot without mutating application state.
  4. The reader correlates recorder entries with stable operation IDs, slot generations, and the matching diagnostic schema.
  5. The reader classifies available evidence as crash, hang, capacity pressure, queue backlog, or insufficient evidence.
  6. The caller receives structured output with all omissions, stale fields, and uncertainty explicit.
- **Extensions:**
  - **2a.** The core or schema is unavailable: report unavailable capability and do not claim a healthy result.
  - **3a.** A snapshot races with writes: retry only within the fixed bounded retry count; otherwise return the last valid marked snapshot.
  - **3b.** A ring wrapped or dropped entries: return retained entries and mark the range incomplete.
  - **4a.** A generation or canary is invalid: report the exact slot and evidence class; do not follow an untrusted pointer.
  - **5a.** A signal or crash interrupted capture: retain the last committed records and identify the crash marker as best-effort.

### UC-DBG-04 — Bisecting a Request Pipeline

- **Goal Level:** User-Goal 🌊 Sea-Level
- **Primary Actor:** Developer; Coding Agent
- **Scope (System under Design):** Offline CLI
- **Stakeholders & Interests:** A debugger needs the earliest stage that changes expected behavior; application owners require no replayed external effects; maintainers require stage ordering to match the frozen runtime pipeline; users require bounded and sanitized diagnostic output.
- **Preconditions:** A versioned trace or synthetic input is valid; the selected operation's ordered stages are available; stage-boundary snapshots are supported for the operation.
- **Minimal Guarantees:** Bisect uses pure sans-I/O snapshots only; it performs no production I/O; no stage can allocate outside the declared replay budget; missing snapshots are reported as inconclusive rather than as a pass.
- **Success End Condition:** The CLI identifies the earliest stage boundary at which observed state diverges, or explicitly reports that available evidence cannot locate it.
- **Trigger:** A caller runs `sweet bisect <bundle>`.
- **Main Success Scenario:**
  1. The CLI validates the trace and obtains its exact pipeline revision.
  2. The CLI enumerates ordered stages: `Ingress -> Framing -> Parts -> Body -> Auth -> Middleware -> Handler -> DB -> Serializer -> TX`.
  3. The CLI checks that each required boundary has a pure snapshot and comparable expected/actual observations.
  4. The bisector selects a midpoint boundary and evaluates it through the deterministic replay seam.
  5. The bisector narrows the ordered interval while preserving the same failure identity.
  6. The CLI returns the earliest identified divergent boundary and the evidence used.
- **Extensions:**
  - **3a.** A stage lacks a snapshot or has an unknown schema: return the narrowest known interval as inconclusive.
  - **4a.** The failure is nondeterministic under the supplied history: stop; do not claim a binary-search result.
  - **5a.** A changed revision alters stage ordering: require revision-bound comparison or report incompatibility.

### UC-DBG-05 — Isolating One Revision-Bound Change

- **Goal Level:** User-Goal 🌊 Sea-Level
- **Primary Actor:** Developer; Coding Agent
- **Scope (System under Design):** Offline CLI
- **Stakeholders & Interests:** Developers need to isolate config/schema changes; operators need reproducible evidence for runtime drift; maintainers require diff provenance; users and privacy owners require frozen secrets to remain redacted.
- **Preconditions:** Both runtime snapshots are valid and identify their code/build/config/schema revisions; values marked `@secret` are represented only by redaction metadata.
- **Minimal Guarantees:** Diff does not mutate either revision or apply config; unknown or incomparable data is explicit; no secret values appear; one-variable comparison is the default and is recorded.
- **Success End Condition:** The caller receives a deterministic `sweet diff --runtime` result and an optional replay/benchmark comparison that changes one declared variable.
- **Trigger:** A caller compares two runtime revisions or tests a configuration hypothesis.
- **Main Success Scenario:**
  1. The caller selects the baseline and candidate snapshots and the variable or scope to compare.
  2. The CLI verifies their build fingerprints, code digests, operation IDs, and snapshot schemas.
  3. The CLI computes structural config/schema changes separately from documentation-only changes.
  4. The CLI renders added, removed, changed, and unknown fields in stable order.
  5. If requested, the CLI runs the same deterministic scenario or mixed benchmark with only the selected variable changed.
  6. The CLI reports outcome and performance deltas with measurement quality and revision provenance.
- **Extensions:**
  - **2a.** A revision is stale or incompatible: refuse causal comparison and identify the refresh requirement.
  - **3a.** A secret field differs: report that a redacted value changed, never its contents.
  - **5a.** Multiple independent variables differ: reject the isolation claim or clearly label the run as confounded.
  - **6a.** Measurement variance exceeds the acceptance gate: report the result as inconclusive, not as evidence.

### UC-DBG-06 — Recording an Immutable Debug Session

- **Goal Level:** User-Goal 🌊 Sea-Level
- **Primary Actor:** Developer; On-Call Operator
- **Scope (System under Design):** Sweet Runtime / Offline CLI / Admin UDS
- **Stakeholders & Interests:** Incident responders need an audit trail; operators need minimal and safe capture; application users require no hot-path stall; security and privacy owners require zero secret leakage; maintainers need integrity and version provenance.
- **Preconditions:** A capture policy explicitly enables recording and declares byte, duration, and retention caps; the recorder schema is supported; admin access and disk export are independently authorized.
- **Minimal Guarantees:** No raw `@secret` value, request body, credential, or production identifier is recorded; ring overflow drops and counts records rather than blocking; incomplete data is marked incomplete; bundle creation cannot initiate external effects.
- **Success End Condition:** A content-addressed, hash-chained Debug Session Bundle records the exact build fingerprint, code digest, redacted frozen Config snapshot, CoreMetrics delta, bounded Flight Recorder slices, and minimized reproducer seed or explicit absence.
- **Trigger:** An authorized caller starts or finalizes a debugging capture.
- **Main Success Scenario:**
  1. The caller selects a capture policy, scope, and retention limit.
  2. The system validates the policy and resolves the current build and schema identities.
  3. The runtime copies only allowlisted, bounded, redacted diagnostic fields into preallocated per-core storage.
  4. The session records ordered events, metric deltas, omissions, and sequence/hash links.
  5. The caller stops or reaches the declared duration/size cap.
  6. The exporter validates the chain and writes a self-contained bundle with a final completeness and redaction report.
- **Extensions:**
  - **2a.** Policy is absent, invalid, or exceeds configured caps: refuse capture without changing application behavior.
  - **3a.** A field is not allowlisted or is marked secret: omit it and record only the omission class.
  - **4a.** A ring is full: drop the new record, increment the drop counter, and mark the corresponding history incomplete.
  - **5a.** Capture is aborted or process termination occurs: retain only already committed records and mark the bundle partial.
  - **6a.** Hash verification fails: reject export as corrupt; do not emit a success-shaped bundle.

### UC-DBG-07 — Checking Runtime and Host Preconditions

- **Goal Level:** User-Goal 🌊 Sea-Level
- **Primary Actor:** On-Call Operator; Developer
- **Scope (System under Design):** Offline CLI / Admin UDS
- **Stakeholders & Interests:** Operators need actionable environmental evidence; application owners require checks not to mutate kernel or service state; security owners require peer/auth details to be redacted; maintainers need stale offline facts distinguished from live probes.
- **Preconditions:** The caller chooses offline configuration validation or an authorized live sanity probe; required probe capabilities are declared; secrets are redacted before rendering.
- **Minimal Guarantees:** `sweet doctor` does not change host settings, create external connections beyond explicitly authorized bounded probes, or expose credentials; unavailable probes are reported as unknown, not passed.
- **Success End Condition:** The caller receives per-check pass/fail/unknown results, observed value class, source, timestamp/revision, and remediation command.
- **Trigger:** A caller runs `sweet doctor` locally or requests an Admin UDS sanity probe.
- **Main Success Scenario:**
  1. The caller selects offline or live checks and authorizes any required probe class.
  2. The doctor selects checks relevant to the frozen configuration and capability set.
  3. The doctor tests kernel version and `io_uring` capability, `RLIMIT_NOFILE`, `somaxconn`, required FQ qdisc for `SO_TXTIME`, DNS resolver health, DB auth/TLS mode, ephemeral-port range, trusted PROXY peers, and S1/N1 capability state as applicable.
  4. Each result records its source, freshness, and limitations; credentials and peer secrets are excluded.
  5. The CLI returns a stable summary and exact remediation selectors without applying changes.
- **Extensions:**
  - **1a.** The caller has not authorized a live probe: perform configuration-only checks and mark all live facts unknown.
  - **2a.** A check is irrelevant or unsupported on the current platform: mark it not applicable or unsupported, never passed.
  - **3a.** A probe times out or returns ambiguous evidence: report unknown and a bounded retry suggestion.
  - **4a.** The DB or DNS probe would require a production credential or external side effect: refuse that probe and identify the required explicit adapter.

### UC-DBG-08 — Dumping Tagged Memory and Exporting an Incident View

- **Goal Level:** User-Goal 🌊 Sea-Level
- **Primary Actor:** On-Call Operator; Developer; Coding Agent
- **Scope (System under Design):** Sweet Runtime / Admin UDS / Offline CLI
- **Stakeholders & Interests:** Operators need crash/hang forensics; maintainers need ownership and generation evidence; privacy owners require no secrets; application users require a non-blocking snapshot; a receiving engineer or agent must diagnose offline without production access.
- **Preconditions:** Live dump access is authorized or an offline core file is supplied; diagnostic layouts and tag decoders match the build; the selected export policy is bounded and validated.
- **Minimal Guarantees:** Live dump is a non-blocking copied snapshot; no untrusted pointer is followed; no `@secret` values are exported; unsupported layouts and absent data are explicit; production access is not needed by the recipient.
- **Success End Condition:** `sweet dump --live`, `sweet dump --core <corefile>`, or `sweet bundle export` produces a bounded report of recognized state and/or a self-contained redacted Incident Bundle.
- **Trigger:** An operator requests tagged-memory inspection or incident export.
- **Main Success Scenario:**
  1. The caller supplies the authorized live target or core file and selects diagnostic categories.
  2. The reader verifies fingerprint, layout version, segment bounds, tags, core IDs, generations, and canaries.
  3. The reader decodes `HotConnMeta`, `PendingSlot`, `WsSlot`, `SseSlot`, `BlockPool`, `Arena`, and `TimerWheel` state using stable IDs and indices.
  4. The reader classifies stalled heartbeats, aged pending slots, exhausted pools, deadlocked alien-thread indicators, poison `0xA5`, timer skew, and SPSC backlog where evidence is present.
  5. The exporter applies the `@secret` bitmap and allowlist, packages the requested events and metadata, and validates all size and integrity limits.
  6. The receiver opens and analyzes the bundle offline with no production credentials or source symbols required for hot-path recording.
- **Extensions:**
  - **2a.** A segment is absent, corrupted, or from an unknown layout: preserve the valid portions and mark the report partial; never guess offsets.
  - **3a.** A generation/canary mismatch is found: classify the slot as invalid and do not traverse its contents as a valid object.
  - **4a.** Evidence cannot distinguish a crash from a hang: report the competing hypotheses and missing evidence.
  - **5a.** A redaction bitmap is missing or inconsistent: fail closed and refuse export.
  - **6a.** A recipient requests a field not in the bundle: return unavailable; do not fetch it from production.

### UC-DBG-09 — Pinning a Regression

- **Goal Level:** User-Goal 🌊 Sea-Level
- **Primary Actor:** Developer; Coding Agent
- **Scope (System under Design):** Offline CLI
- **Stakeholders & Interests:** Developers need proof a regression existed and is fixed; maintainers need a stable failing control and revision provenance; users require no production effects; reviewers need honest separation of replay evidence from a passing test.
- **Preconditions:** A validated bundle or synthetic scenario reproduces a named failure on the baseline revision; local execution/build capability is explicit; before/after inputs and limits are fixed.
- **Minimal Guarantees:** No patch is written automatically; no live effects occur; a baseline that does not reproduce is a failed regression-pin operation, not a pass; all execution is bounded and revision-bound.
- **Success End Condition:** `sweet replay --assert-fixed` records a baseline failure witness, confirms the candidate revision removes that same failure under the same scenario, and emits reproducible evidence and a failing control.
- **Trigger:** A caller requests a regression pin before or after a candidate fix.
- **Main Success Scenario:**
  1. The caller identifies the baseline revision, candidate revision, failure ID, and validated scenario.
  2. The CLI confirms the baseline revision reproduces the specified failure and stores its minimized witness.
  3. The CLI runs the exact witness against the candidate revision using the same deterministic substitutes.
  4. The CLI confirms the failure is absent and all required invariants and terminal cleanup checks pass.
  5. The CLI records both results, revisions, command inputs, evidence class, and artifact digests.
- **Extensions:**
  - **2a.** The baseline does not reproduce: fail with `baseline_not_reproduced`; do not test for a fix.
  - **3a.** The candidate result differs for an unrelated reason or is incomplete: report inconclusive, not fixed.
  - **4a.** The original failure remains or a new invariant fails: fail the assertion and preserve the witness.
  - **5a.** The code or model digest changes during execution: invalidate the run and require a clean rerun.

## 3. EARS Requirements

### DBG-01 — Offline Understanding from CanonicalOpIR

1. WHEN a caller requests `sweet inspect`, `sweet explain`, or `sweet graph`, THE Offline CLI SHALL derive the exact middleware order, ports, resource budgets, declared effects, and wire mappings from the selected CanonicalOpIR revision without booting the Sweet Runtime.
2. WHEN a caller requests `sweet inspect-state`, THE Offline CLI SHALL render a validated captured request, protocol state, or pool ledger as structured JSON or a table without runtime reflection or live providers.
3. IF an IR projection is unavailable, stale, or incompatible, THE Offline CLI SHALL return a typed diagnostic and SHALL NOT infer missing runtime facts.
4. THE Offline CLI SHALL provide deterministic, bounded machine-readable output, stable selectors, explicit truncation, and distinct exit classes for invalid, unavailable, stale, and successful results.

### DBG-02 — Seeded Fault Injection, Simulation, and Replay

1. WHEN `sweet simulate --seed` is invoked, THE runner SHALL bind deterministic `TestClock` and `TestRandom` implementations and a versioned scheduler before executing the scenario.
2. WHEN `sweet replay <bundle>` is invoked, THE runner SHALL validate schema, digests, ordering, generations, effects, byte limits, and completeness before execution.
3. THE replay seam SHALL virtualize clock, entropy, scheduling, readiness, partial reads/writes, DNS, DB, queue acknowledgements, capacity, cancellation, and shutdown using explicit substitute ports.
4. THE replay seam SHALL deny network, filesystem, database, queue, webhook, and other live external effects; no missing fake may silently select a live adapter.
5. THE runner SHALL report the first divergence, owner, event sequence, final observation, and unsupported or omitted behavior.
6. WHEN a seed is used without its recorded scheduler and event choices, THE CLI SHALL NOT claim equivalence to a previous run.
7. WHEN a trace is incomplete, incompatible, malformed, or requires a redacted decision, THE CLI SHALL reject it or label the result partial before execution.

### DBG-03 — Flight Recorder, Core Timeline, and Wide Events

1. THE Sweet Runtime SHALL reserve a fixed circular Flight Recorder region of **64 KiB per core**, allocated once at startup, retaining the most recent **4,096 fixed-size transitions** per core.
2. THE Flight Recorder SHALL be core-local, allocation-free after startup, bounded, sequence-verifiable, and independent of request-owned memory; overflow SHALL increment a bounded counter and mark affected slices incomplete.
3. WHEN the host and core-dump policy support the capability, THE runtime SHALL expose the preallocated region to a dedicated dump segment and preserve committed records across fatal `SIGSEGV`/`SIGABRT` capture and authorized `SIGUSR1` snapshot. The report SHALL state when OS core-dump configuration prevents this guarantee.
4. WHEN `sweet trace --core <id> --duration <duration>` is enabled, THE Core Timeline SHALL emit fixed-width 16-byte records containing `(tsc_delta_ns: UInt32, event_kind: UInt16, slot_or_op: UInt16, aux_u64: UInt64)` into a preallocated core-local ring with no heap allocation and no more than 10 instructions per record as a `[design]` target.
5. THE Core Timeline SHALL encode an explicit wrap/anchor indication when `tsc_delta_ns` cannot represent the elapsed interval; the decoder SHALL never silently interpret a wrapped delta as a valid short interval.
6. THE Core Timeline SHALL classify available evidence under the five Sites categories: executing too much; executing slowly; waiting for CPU; waiting for memory; waiting for network/disk/queue. Hardware TMA detail SHALL be labeled unavailable unless collected by an authorized external measurement tool.
7. THE sweet-observability integration SHALL expose bounded Wide Request Events correlated by stable operation ID, trace/span IDs where permitted, outcome, duration, stage and queue/pool timing, and capture completeness; raw credentials, request bodies, raw identifiers, and `@secret` values SHALL NOT be included.
8. THE recorder and event paths SHALL not block the reactor, allocate on request transitions, or retain request-arena pointers; enabled overhead SHALL be separately measured. Optional tiers excluded from the build profile SHALL add zero instructions and storage; a runtime-disabled but live-toggleable tier SHALL perform no event writes, and its gating cost SHALL be measured separately.

### DBG-04 — Pipeline Bisector

1. WHEN `sweet bisect <bundle>` is run, THE CLI SHALL use the frozen ordered stages `Ingress -> Framing -> Parts -> Body -> Auth -> Middleware -> Handler -> DB -> Serializer -> TX`.
2. THE bisector SHALL compare pure sans-I/O snapshots only and SHALL locate the earliest divergent boundary using deterministic replay while preserving the same failure identity.
3. IF a required snapshot is missing, incompatible, or nondeterministic, THE CLI SHALL report a bounded inconclusive interval and SHALL NOT claim a successful localization.
4. THE bisector SHALL respect event, time, and memory caps and SHALL never invoke a live provider or external effect.

### DBG-05 — Revision-Bound Diff and Single-Variable Isolation

1. WHEN `sweet diff --runtime` compares two snapshots, THE CLI SHALL report config/schema/runtime changes and bind all output to both build fingerprints and code digests.
2. THE diff SHALL separate structural changes from documentation-only `doc_digest` changes and SHALL render `@secret` differences as redacted change indicators.
3. WHEN a replay or benchmark comparison is requested, THE harness SHALL hold workload, operation, scheduler, and all but one declared variable constant.
4. WHEN required measurements exceed the 3% standard-deviation gate, THE CLI SHALL report the comparison as inconclusive and SHALL NOT promote it as evidence.

### DBG-06 — Debug Session Bundle

1. WHEN a capture policy explicitly enables a Debug Session Bundle, THE runtime SHALL record the exact `build_fingerprint`, `code_digest`, frozen redacted `Config` snapshot, `CoreMetrics` delta, bounded Flight Recorder slices, and minimized reproducer seed or its explicit absence.
2. THE bundle SHALL be immutable after finalization and SHALL include ordered records, schema/version, completeness, dropped/omitted fields, provenance, and a verifiable hash chain.
3. THE capture SHALL use fixed-size owned records and bounded rings; overflow SHALL drop and count records, mark completeness false, and preserve application progress.
4. THE bundle SHALL contain no raw secrets, request body, credentials, raw SQL parameters, raw network payload, stack addresses, or unapproved production identifiers.
5. WHEN capture is disabled, THE request path SHALL incur zero diagnostic event writes, zero additional heap allocations, and no dynamic discovery.

### DBG-07 — `sweet doctor`

1. WHEN `sweet doctor` runs in offline mode, THE CLI SHALL validate declared configuration and capability requirements without implying a live probe succeeded.
2. WHEN an authorized live probe is requested, THE doctor SHALL report kernel version, `io_uring` probes, `RLIMIT_NOFILE`, `somaxconn`, FQ qdisc where `SO_TXTIME` is required, DNS resolver result, DB auth/TLS mode, ephemeral-port range, trusted PROXY peers, and S1/N1 capability state where applicable.
3. THE doctor SHALL make no host configuration changes, SHALL bound probe count/time/bytes, SHALL redact credentials and sensitive peer data, and SHALL report unsupported/unavailable/unknown separately from pass.
4. WHEN a probe would require unauthorized credentials or cause an external side effect, THE doctor SHALL refuse that probe with a typed reason.

### DBG-08 — Tagged Memory Dump and Incident Export

1. THE memory layout SHALL tag each applicable `HotConnMeta`, `PendingSlot`, `WsSlot`, `SseSlot`, `BlockPool` header, `Arena` header, and `TimerWheel` node with a deterministic 4-byte ASCII magic and `(core_id, epoch/generation)`: `SWCN`, `SWPD`, `SWWS`, `SWSE`, `SWBK`, `SWAR`, and `SWTW`, respectively.
2. THE live `sweet dump --live` path SHALL copy a bounded snapshot through Admin UDS without stopping a reactor; `sweet dump --core <corefile>` SHALL decode only validated segment bounds and known layouts.
3. THE offline decoder SHALL identify stale heartbeat, aged `PendingSlot`, pool exhaustion, alien-thread deadlock indicators, invalid generation, canary poison `0xA5`, `TimerWheel` expiry skew, and SPSC backlog when recorded evidence supports those conclusions.
4. THE decoder SHALL reconstruct active connections and pending wait chains using validated indices, identities, and generations; it SHALL never follow an unvalidated pointer and SHALL not require production symbols on the recording hot path.
5. WHEN `sweet bundle export` is requested, THE exporter SHALL emit a self-contained, offline-consumable Incident Bundle with build/schema provenance, size and retention metadata, redaction bitmap, and integrity digest.
6. IF a redaction bitmap is missing, invalid, or does not cover every secret field, THE exporter SHALL fail closed.
7. THE Incident Bundle SHALL be analyzable without production access, live credentials, or automatic upload.

### DBG-09 — Regression Pinning

1. WHEN `sweet replay --assert-fixed` runs, THE CLI SHALL first demonstrate the named failure on the baseline revision before testing the candidate revision.
2. THE candidate replay SHALL use the same validated minimized reproducer, deterministic substitutes, and invariant set as the baseline.
3. WHEN the baseline failure is absent, the candidate run is incomplete, or a different failure occurs, THE command SHALL fail or report inconclusive; it SHALL NOT report fixed.
4. WHEN the same failure reproduces on baseline and disappears on candidate, THE CLI SHALL emit revision-bound evidence and retain a failing control for future regression checks.
5. THE command SHALL not patch files, use production credentials, or trigger real external writes.

### DBG-10 — Nasser Diagnostic Detectors

THE detector registry SHALL assign stable codes and bounded evidence to the following conditions. A detector SHALL use existing counters, static metadata, or bounded transition checks; it SHALL not introduce unbounded scans, labels, or allocations on the request path. “Zero-cost when not triggered” is a `[design]` goal to verify, not an asserted measurement.

| Code | Required detector |
|---|---|
| `SW401` | Outbound ephemeral-port exhaustion or `TIME_WAIT` saturation |
| `SW402` | Zombie idle connection / silent TCP drop or keep-alive probe mismatch |
| `SW403` | HTTP/2 stream or connection flow-control starvation, or TCP head-of-line stall |
| `SW404` | Long-running DB transaction pinning a session arena, MVCC growth, or DB pool |
| `SW405` | Over-wide `SELECT *` / hydration relative to the operation's `Exact Mirror` response projection |
| `SW406` | Retry, hedge or early data outside the frozen replay policy, including a present key with an expired or mismatched claim |
| `SW407` | Worker imbalance or sticky-connection skew across cores, including measured 27–32% `SO_REUSEPORT` hotspot evidence where it occurs; this range is a diagnostic signature, not an assumed universal baseline |
| `SW408` | Delayed-ACK plus Nagle 40 ms ping-pong signature / `TCP_NODELAY` or `TCP_QUICKACK` mismatch |
| `SW409` | Reactor single-turn stall above configured threshold; default threshold **500 µs** `[design]` |
| `SW410` | CPU quota pressure correlated with latency. Distinguish ancestor-only throttling and unknown evidence. |
| `SW411` | Producer saturation versus off-core sink backlog under a fixed offered load. |

1. WHEN a detector fires, THE diagnostic record SHALL include stable code, operation/transport where known, evidence, threshold, confidence/limitations, and bounded remediation; it SHALL exclude secret values.
2. THE detector thresholds, enablement, and evidence source SHALL be explicit and revision-bound.
3. THE `SW405` detector SHALL derive its projection from CanonicalOpIR and SHALL not inspect or serialize secret response fields.

### DBG-11 — Memory, Ownership, and Failure Invariants

1. THE implementation SHALL preserve Sweet Memory `INV-M1..INV-M8`, including single-core ownership, one resetter, no cross-core pointers, SQE liveness, view scoping, budgeted allocations, complete cleanup, and derivable bounded memory.
2. WHEN capture, dump, replay, or export fails, aborts, or overflows, THE application completion path SHALL remain unchanged; cleanup SHALL run exactly once and an arena SHALL reset only through its registered owner.
3. THE request path SHALL retain no pointer into diagnostic rings, bundles, core snapshots, or long-lived outputs; view lifetimes SHALL remain within their source epoch.
4. THE diagnostic memory budget SHALL be included in the enforced per-core/process `INV-M8` formula, including recorder rings, optional timeline buffers, snapshot buffers, and emergency refusal storage.
5. A diagnostic allocation or format failure SHALL return a typed failure on the diagnostic interface and SHALL NOT be converted to an empty successful result.

### DBG-12 — Agentic Experience Surface

1. THE CLI SHALL expose command discovery, supported artifact schemas, capabilities, required authority, limits, costs, and exact follow-up selectors without requiring credentials, network, runtime startup, or code execution.
2. THE machine-readable interface SHALL use deterministic UTF-8 JSON, stable ordering, versioned schemas, documented exits, bounded output, and explicit unknown/stale/truncated markers.
3. THE CLI and Admin UDS SHALL share stable diagnostic IDs, causal evidence shape, redaction rules, and error semantics.
4. THE tooling SHALL separate read, build, replay, workspace-write, and live-admin authority; discovery SHALL grant no additional authority.
5. THE diagnostic workflow SHALL report selected checks, completed checks, and proved properties as distinct evidence classes.
6. FOR each public diagnostic surface change, THE package SHALL declare a `sweet verify --plan <selector>` verification command, link the affected invariant IDs, and evaluate correctness, harmful edits, command/file counts, diagnosis and verification time, context consumed, retries, and cost using the Principle XIV AX evaluation protocol.

## 4. Memory Ownership & Lifetime Table

| Object | Owner / allocation tier | Reclamation | Failure, abort, or overflow contract |
|---|---|---|---|
| CanonicalOpIR, schema, code and diagnostic descriptor tables | Process-static / frozen build artifact | Process end or artifact replacement | Immutable; mismatched digests reject use |
| Flight Recorder region (64 KiB/core) | Owning worker core; fixed startup reservation | Core teardown | Never grows; wrap/overflow is counted; snapshots copy out |
| Core Timeline ring | Owning core; fixed startup reservation when feature is admitted | Core teardown | Disabled mode does not write; bounded overwrite is marked |
| Wide Request Event staging slot | Request runner/core-owned fixed slot | Single request completion | Uses existing event lifecycle; drop-and-count, no request stall |
| `CoreMetrics` snapshot and Admin UDS response | Admin snapshot owner; bounded snapshot buffer | End of request | Bounded retries; stale/incomplete marker instead of blocking |
| `PendingSlot`, connection, `WsSlot`, `SseSlot`, pool, arena and timer diagnostic headers | Existing owning core pools and arenas | Existing subsystem lifecycle; no diagnostics-owned reclamation | Stable tag and generation; invalid generation/canary is not traversed |
| Debug Session Bundle and Incident Bundle | Offline exporter / caller-owned destination | Explicit retention/deletion policy | Immutable once finalized; partial/corrupt states remain explicit |
| Replay events and test substitutes | Offline replay job | Job completion | No live provider access; owned bounded inputs only |
| `StringSpan` and `Span[UInt8]` diagnostic views | Source buffer owner and epoch | Source buffer return/reset | Never escape the source epoch; copy-out before durable storage |

Every allocation is on its owning core or in an offline tool process; no diagnostic pointer crosses cores. All resource-owning values follow the established Mojo 1.3.0 ownership conventions (`def`, `mut`, `var`, `out`, `deinit`, `^`, `Pointer`, `StringSpan`, `Span[UInt8]`, `Array`, `length`, and `alloc(Layout[...])`). No request arena is an SQE target.

## 5. Allocation & Zero-Copy Strategy

- **Always-on fixed recorder:** 64 KiB/core reserved once at startup for 4,096 fixed-size transitions. No runtime growth, no heap activity on transition, no lock, and no pointer retention. The always-on write cost is a `[design]` target and must be measured.
- **Optional Core Timeline:** preallocated bounded storage with startup-time size accounted in `INV-M8`; runtime enable/disable changes writes only, not allocation. Default off unless the user config explicitly enables capture.
- **Disabled optional diagnostics:** zero event writes, zero request-path heap allocations, zero dynamic schema discovery, and no external exporter communication. The required Flight Recorder remains always on.
- **Request allocation:** diagnostics SHALL add 0 general heap allocations per request; the overall hot-path target remains 0 general heap allocations and at most 2 amortized block acquisitions in the documented worst case, per `sweet-memory`.
- **Wide events:** reuse `sweet-observability` owned fixed slots and rings; static descriptors identify fields. Dynamic bytes are copied into bounded ring-owned storage; request views and arena pointers never escape.
- **Snapshots and exports:** copy only selected bounded records to an Admin UDS or offline buffer. Do not retain or serialize live pointers. `@secret` redaction is applied before materializing output.
- **Overflow:** saturating/drop counters, explicit incomplete marker, and continued application progress. Do not block, expand a buffer, retry indefinitely, or conceal lost evidence.
- **Fixed-width trace:** 16-byte record target as specified in DBG-03. Record count, timestamp anchor semantics, and all side tables are included in configured memory accounting.
- **Budget equation:** add diagnostic reservations exactly once to the existing `INV-M8` runtime formula: `RSS_diag_max = cores × (64 KiB + timeline_bytes_per_core + wide_event_slots_per_core × slot_bytes + snapshot_reserve_per_core) + bundle_stage_cap + diagnostic_emergency_reserve`. Shared storage must be charged to one owner only.

## 6. Component Interactions

| Module | Contract with Sweet Debugging |
|---|---|
| `sweet-observability` | Supplies per-core metrics, trace/span correlation, bounded wide request events, log/event ring ownership and drop counters. Diagnostic dimensions use bounded IDs, not user-controlled metric labels. |
| `sweet-memory` | Owns `BlockPool`, `SlotPool`, `Arena`, epoch/canary discipline and the normative `INV-M1..M8` ledger. Debug headers annotate existing storage; they do not create an alternate allocator. |
| `sweet-lifecycle` | Reserves startup storage before serving, orders shutdown and flush budgets, and exposes lifecycle/heartbeat state through Admin UDS. Diagnostic cleanup never bypasses the common completion path. |
| `sweet-agent-experience` | Derives offline inspection, stable selectors, invariant provenance, diagnostic registry and replay metadata from CanonicalOpIR and versioned event schemas. No hand-maintained shadow operation map. |
| `sweet-http2`, `sweet-http3`, `sweet-websocket`, `sweet-sse` | Emit bounded protocol transition IDs, flow-control/backpressure state, and generation-checked slot references to the recorder; payload bytes and secrets are excluded. |
| `mojo-orm` | Exposes bounded pool/transaction timing and operation projection metadata for `SW404`/`SW405`; it never exports parameter values or live session pointers. |
| Admin UDS | Provides authenticated, bounded, read-only snapshot and doctor interfaces, separated from the data plane. It cannot change runtime configuration through diagnostic reads. |
| Offline CLI | Parses frozen IR, event histories, snapshots, and core-dump segments without booting Sweet or acquiring providers. |
| Platform seam | Private, minimal OS-specific implementation for core-dump mapping, signal-safe crash marker, host probes, and hardware performance counters; subject to S1/N1 admission. |

## 7. Performance Targets & Measurement Method

All entries are `[design]` targets until measured. `[est.]` is reserved for an estimate with an identified basis; `[measured]` requires a committed reproducible result. A claim is not evidence merely because it meets a target in one run.

| Target | Workload and method | Acceptance |
|---|---|---|
| Flight Recorder memory | Startup ledger across configured core counts | Exactly 64 KiB/core plus explicitly counted metadata; 4,096 records/core; included once in `INV-M8` |
| Flight Recorder write | Representative mixed Profile A–D requests and transition classes; compare instrumented and baseline at calibrated peak | No heap allocation, no lock, bounded fixed write; report p50–p99.999 and overhead |
| Flight Recorder request latency | Same open-loop mixed Profile A–D workload, baseline versus always-on recorder | p50 and p99 latency change each <= 1% `[design]`; report p50–p99.999 and stdev |
| Core Timeline | `sweet trace --core <id> --duration 100ms`, one core under realistic mixed load, exact event-count and instruction/perf-counter validation | `< 1%` throughput/latency overhead and `<= 10` instructions/record; report event loss and memory |
| Runtime-wide cost | `wrk2` open-loop mixed workload, warm and sustained; exact allocation counter | Disabled optional diagnostics: zero event writes and zero added heap allocations; always-on recorder cost reported separately |
| Replay | Fixed versioned traces at 10^3, 10^5, and configured maximum events | Deterministic output digest, bounded RSS/time, no live external effects |
| Snapshot/dump | Live Admin UDS under concurrent load and representative core files | Non-blocking to reactor; fixed retry/byte limits; no unexplained memory growth |
| Doctor | Offline and authorized live probe suites | Bounded duration/bytes; no host mutation; every result carries status and source |

Measurement SHALL follow Constitution Principle IV: open-loop `wrk2` or an equivalent calibrated harness, at least `10^5` timed operations per point or a calibrated-peak run, settle/probe/peak search followed by five 30-second rounds at 90% peak, p50 through p99.999, standard deviation, exact allocation counts, a realistic mixed workload, and isolation of one variable. Do not publish or use results when stdev exceeds 3%; do not use hello-world microbenchmarks or cross-machine ratios as evidence. Verify optional hardware counters separately and state when unavailable. No measurement in this spec is represented as already performed.

## 8. AX Surface (Principle XIV)

The public diagnostic surface SHALL disclose command, schema version, supported inputs, required capability/authority, resource caps, output schema, exit classes, redaction behavior, and exact refresh or verification selectors. `inspect`, `explain`, `graph`, `inspect-state`, `replay`, `simulate`, `bisect`, `diff --runtime`, `doctor`, `trace`, `dump`, and `bundle export` SHALL be locally discoverable without a running app. Results SHALL identify stale evidence and unknowns. An action requiring build, replay execution, live admin access, or disk export SHALL request that capability explicitly. This specification adds no repository artifact beyond this requirements document and its paired design document.

## 9. S1, N1, Non-Goals, and Evidence

### S1 and N1 Hold

This package specifies behavior and data contracts only. It authorizes no Mojo implementation. Implementation, toolchain APIs, generated code, signal/OS bindings, performance counters, and any transitive dependency remain held until every required API has a verified stable marker under Constitution Principle I/S1, and all shipped runtime/tooling paths satisfy the pure-Mojo boundary under Principle VII/N1. OS probes and signal handling must be isolated behind private reviewed platform seams. Capability absence SHALL be reported explicitly.

### Non-Goals

- A live interactive debugger, remote shell, automatic source patcher, or automatic production upload.
- Production replay of real database writes, payments, webhooks, jobs, or other external effects.
- Raw request/response body capture, credentials, SQL parameters, stack addresses, or unrestricted user/tenant identifiers.
- An unbounded event store, exporter queue, trace buffer, per-request dynamic schema walk, or reflection system.
- Claiming all hangs/crashes are diagnosable without complete evidence, OS core dumps, supported symbols/layout metadata, or hardware counters.
- TLA+/Lean proofs or any formal proof artifact in this package.

### Evidence & Traceability

| Evidence | Design use | Trace |
|---|---|---|
| David J. Agans, *Debugging: The 9 Indispensable Rules* | First-class command primitives for understand, fail, observe, bisect, isolate, audit, check prerequisites, fresh view, and regression pinning | UC-DBG-01..09; DBG-01..09 |
| Dmitry Vostokov, *Memory Dump Analysis Anthology (Vol. 1)*, Ch. 1 | Proactive dump region, crash/hang distinctions, tagged slots, generations and canary evidence | DBG-03, DBG-08, design §§3–4 |
| Richard L. Sites, *Understanding Software Dynamics* | Fixed-width core timeline, queueing/tail analysis and five root categories | DBG-03, design §§3, 7 |
| Yehonathan Sharvit, *Data-Oriented Programming*, Ch. 6 and Ch. 11 | Explicit data projections and deterministic debugging without reflection or attached debugger | DBG-01..04, design §§2–3 |
| Hussein Nasser, *Root Cause* | Stable backend detector registry for classic connection, transaction, projection, retry, balance and latency failures | DBG-10, design §5 |
| Sweet Constitution | Mojo 1.3.0 vocabulary, INV-M1..M8, variance, observability, S1/N1, AX and evidence standards | §§4–9 |
| `.kiro/specs/sweet-api-framework/operation-ir.md` | Single frozen source for middleware, ports, budgets and wire mappings | DBG-01, DBG-05 |
| `.kiro/specs/sweet-api-framework/request-lifecycle-perf.md` | Ordered pipeline, event and Flight Recorder integration | DBG-03..04 |
| `.kiro/specs/sweet-memory/design.md` | Ownership table, pool/arena lifetimes, budgets and diagnostics safety | DBG-11 |
| `.kiro/specs/sweet-agent-experience/deterministic-replay.md` | Event schema, substitutes, replay validation, no live effects, and incomplete-history semantics | DBG-02, DBG-06, DBG-09 |
| `.kiro/specs/sweet-observability/requirements.md` and `design.md` | Core-local records, event correlation, bounded dimensions and no-allocation constraints | DBG-03, DBG-06 |

All thresholds in this package are explicitly labeled `[design]` unless an authoritative cited spec already defines them. The 64 KiB recorder, 4,096 records, 16-byte trace record, `<1%` timeline cost, 10-instruction record, and 500 µs stall threshold are requested design targets, not measured claims.

### DBG-05 measurement extension

Drive an open-loop offered rate and compare against an A/A control under M12. Flag
closed-loop spike measurements for coordinated omission. Align admission, pool wait
and service windows with waiters, oldest wait, distinct completions and timeouts.
Attribute stalls only to the affected operation. Distinguish cancellation while waiting
from cancellation while holding a permit. Missing detector sources yield unknown.

## Architectural review

### Live inspection (DBG-03, DBG-08, DBG-11)

- **Identity** — Core, slot and generation distinguish successive occupants in a wait chain.
- **Authority** — Validate every reference before following it. Mark incomplete evidence when a consistent snapshot cannot be obtained.
- **Ownership** — The subsystem owns live slots. Admin owns bounded snapshot copies.
- **Lifetime** — Copy allowed fields before the source epoch ends. Release response storage after its last reader. Offline decoders can use only captured data.
- **Evidence (hypothetical counterexample)** — Slot reuse during inspection links a pending operation to an unrelated new connection.

### Session evidence (DBG-02, DBG-05, DBG-06)

- **Identity** — Build fingerprint, code digest and seed provenance bind a reproduction to a revision.
- **Authority** — Check capture policy before recording and revision compatibility before attributing a replay result.
- **Ownership** — The recorder supplies bounded redacted copies. The finalized bundle owns immutable ordered evidence.
- **Lifetime** — Recycle source records after copy or counted omission. Finalization closes mutation, so late records cannot repair an incomplete bundle in place.
- **Evidence (hypothetical counterexample)** — After overflow, a delayed append changes the finalized hash chain and the bundle reports complete.
