# Design: Sweet Debugging & Diagnostics Experience

[Architectural review](requirements.md#architectural-review)

**Status:** Normative design target; implementation held under S1/N1.
**Toolchain vocabulary:** Mojo 1.3.0 stable. This document specifies contracts, not code.
**Authority:** [Requirements](requirements.md), Sweet Constitution, [Canonical Operation IR](../sweet-api-framework/operation-ir.md), [Request Lifecycle Performance](../sweet-api-framework/request-lifecycle-perf.md), [Sweet Memory](../sweet-memory/design.md), [Deterministic Replay](../sweet-agent-experience/deterministic-replay.md), and [Sweet Observability](../sweet-observability/design.md).

## 1. Overview

Sweet Debugging is a deep module: its narrow interface is a set of bounded commands, a versioned diagnostic record, and read-only Admin UDS snapshots. It hides event validation, revision matching, deterministic replay, ring decoding, redaction, and backend classification. Callers do not assemble diagnostics from runtime reflection or open-coded probes.

The system has three trust zones:

1. **Request/runtime zone:** a fixed, core-owned Flight Recorder and pre-existing observability cells. It records compact transitions and never blocks on a diagnostic consumer.
2. **Admin snapshot zone:** authorized, read-only UDS operations copy bounded state; they do not alter request state, configuration, or lifecycle.
3. **Offline zone:** the CLI inspects CanonicalOpIR, validates histories, replays pure sans-I/O state machines, decodes core files, bisects snapshots, and exports incident bundles. It has no production credentials or implicit provider construction.

The split follows Sweet's description/execution rule. Frozen declarations and explicit event bytes remain data; the engine that interprets them is an implementation behind a narrow seam. This permits testing through the same command/snapshot interface used by developers and coding agents.

### Gold-Standard Diagnostic Output (`rustc` / `miette` Format)

Every `SW101–SW699` diagnostic emitted by `AppPlan.freeze()`, validators, style gates, or runtime guards SHALL follow this exact structure so human developers and coding agents can diagnose and fix issues in one read:

```text
error[SW208]: Retry policy attached to non-replay-safe operation `orders.create`
  ┌─ src/orders/routes.mojo:42:18
  │
42│     @retry(max_attempts=3, wait=WaitExponentialJitter(50ms, 2s))
  │     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ retries non-idempotent POST
  │
  = cause: `orders.create` performs effect `DbWrite + StripeCharge` and declares `replay_safe = False`.
  = help: Either declare an `IdempotencyContract(header="Idempotency-Key", ttl=24h)`
          or remove `@retry` from this operation.
  = docs: `sweet explain SW208`
```

> **Phasing Note:** Post-mortem CLI tools (`sweet doctor`, `sweet analyze`, `sweet replay --seed <S>`) are formally specified here and tracked in [the unscheduled porting backlog](../porting-backlog.md) for a later implementation phase.

## 2. Architecture and Module Interfaces

```text
 CanonicalOpIR + frozen descriptors
             |
       Offline CLI ------------------------------+
       inspect / explain / graph                 |
       inspect-state / diff                      |
       replay / simulate / bisect                 |
       doctor / dump / bundle export              |
             |                                    |
    Versioned Diagnostic Schema                   |
       /          |             \                 |
      v           v              v                |
 Replayer     Snapshot Decoder   Bundle Verifier  |
 sans-I/O     Core file / UDS     redaction/hash  |
       ^           ^              ^                |
       |           |              |                |
 TestClock     Admin UDS       Offline file        |
 TestRandom    read-only copy  explicit authority  |
       |                                            |
       +---- explicit substitute ports             |
                                                    |
 Runtime Core i                                      |
  Flight Recorder (64 KiB, 4,096 transitions)       |
  CoreMetrics + Wide Request Events                  |
  optional Core Timeline (16-byte records)            |
  tagged pool/arena/slot state                       |
       |                                             |
       +---- Core dump segment / bounded snapshot ---+
```

### 2.1 Seams

| Seam | Interface contract | Adapter(s) |
|---|---|---|
| Frozen descriptor seam | Immutable CanonicalOpIR and schema identified by code/build digests | Build output, offline snapshot |
| State-transition seam | Pure `step(state, bytes, eof)`-style sans-I/O transition and explicit output | H1/H2/H3/WS/SSE codecs, request pipeline ledger |
| Event-source seam | Validated ordered events or versioned seeded scheduler | Bundle reader, synthetic scenario |
| Time/random seam | Explicit deterministic clock and random sources | `TestClock`, `TestRandom`, test scheduler |
| Snapshot seam | Bounded copied bytes plus schema, identity, sequence and completeness | Admin UDS, core-dump reader |
| Host-probe seam | Explicit capability, bounded result, no mutation | Private platform adapter for kernel/config probes |
| Export seam | Allowlisted fields, redaction bitmap, size/retention bounds, integrity metadata | Local offline exporter |

No seam authorizes live I/O by default. A caller must supply an adapter and authority explicitly. An adapter failure is typed and visible; no success-shaped fallback or implicit retry is permitted.

### 2.1.1 Admin UDS Transport & Peer-Credential Hardening (`DBG-I09`)

Live diagnostic commands (`sweet dump --live`, `sweet trace --core`, live `sweet doctor`, and `/metrics`) traverse a single hardened local boundary:

1. **Filesystem Confinement (`0700` / `0600` Pre-Bind):** The runtime opens or creates the Admin UDS parent directory with `O_DIRECTORY | O_NOFOLLOW` and mode `0700` (refusing boot if the parent path is a symlink or group/world-writable), applies `fchmod(sock_fd, 0600)` (or `0660` only when an explicit `admin_allowed_gid` is configured) **before** `bind()`/`listen()` so no `umask` race window exists, and unlinks stale socket nodes safely via `unlinkat(dir_fd, ...)`.
2. **Kernel Peer-Credential Verification (`SO_PEERCRED`):** On every accepted connection, the Admin plane queries `getsockopt(SOL_SOCKET, SO_PEERCRED)` on Linux (`LOCAL_PEERCRED` on BSD/macOS) and rejects peers unless `peer_uid == geteuid() || peer_uid == 0` (or `peer_gid == admin_allowed_gid`), closing unauthorized peers before reading request bytes and incrementing `sweet_admin_auth_rejected_total`.
3. **Read-Only Concurrency & Singleflight Bounds:** Admin UDS enforces `max_admin_req_bytes = 4 KiB`, `max_concurrent_admin_conns = 4`, read-only verb allowlisting (zero runtime config mutation on diagnostic endpoints), a singleflight snapshot guard so concurrent `sweet dump --live` or `sweet trace` calls coalesce rather than spinning worker seqlocks, and structured audit counters (`sweet_admin_requests_total{endpoint, status}`).

### 2.2 Command Surface

| Command | Source / effect | Output |
|---|---|---|
| `sweet inspect <selector>` | Frozen CanonicalOpIR | Operation, ordered middleware, ports, budgets, error and wire mappings |
| `sweet explain <selector>` | Frozen CanonicalOpIR | Bounded causal explanation with source provenance |
| `sweet graph <selector>` | Frozen CanonicalOpIR | Deterministic graph/table projection |
| `sweet inspect-state <snapshot>` | Validated state data | Structured state without runtime reflection |
| `sweet replay <bundle>` | Validated history and fake ports | First divergence, final observation, completeness |
| `sweet simulate --seed <seed>` | Versioned scenario/scheduler | Reproducible generated history and observations |
| `sweet bisect <bundle>` | Ordered sans-I/O snapshots | Earliest known divergent boundary or inconclusive interval |
| `sweet diff --runtime <a> <b>` | Revision-bound snapshots | Structural/config/schema diff; optional isolated replay/benchmark |
| `sweet doctor` | Offline declarations or explicitly authorized probes | Pass/fail/unknown/not-applicable with source and remediation |
| `sweet trace --core <id> --duration <duration>` | Authorized live Admin UDS | Bounded timeline snapshot and five-category classification |
| `sweet dump --live` | Authorized Admin UDS | Non-blocking tagged state snapshot |
| `sweet dump --core <corefile>` | Local core file | Validated postmortem diagnostic report |
| `sweet bundle export <session>` | Validated local capture | Self-contained redacted Incident Bundle |
| `sweet replay --assert-fixed <bundle>` | Baseline and candidate revisions | Reproduction-before/fix-after evidence or explicit failure |

Human output is a view of the same stable record schema as machine JSON. Default responses are bounded summaries with selectors for detail. Output includes schema version, revision identity, completeness, redaction status, uncertainty, selected capabilities, and truncation when applicable.

## 3. Diagnostic Record and Capture Model

### 3.1 Stable Event Envelope

Each versioned record carries only fields needed to identify and order the observation:

| Field | Contract |
|---|---|
| Schema and record kind | Versioned enum; unknown required kinds reject |
| `build_fingerprint`, `code_digest`, operation ID | Exact revision provenance; stable IDs from frozen descriptors |
| Core, sequence, logical tick, event kind | Core-local ordering; no claim of cross-core wall-clock total order |
| Resource identity | Local slot/index plus epoch/generation; no raw address |
| Predecessor IDs | Bounded causality references; missing references mark incomplete |
| Values | Allowlisted bounded numeric/enumerated values; secret fields represented only as redaction markers |
| Completeness | Captures drops, omissions, truncation, unknown events and source coverage |
| Integrity | Content digest/hash chain to detect accidental modification, not to establish authenticity |

Canonical interchange is deterministic UTF-8 JSON with explicit lengths and bounded nesting as specified by `deterministic-replay.md`. The fixed-width core timeline is a separate binary record stream. Both formats are validated before execution or rendering. Duplicate keys, gaps, re-used identities, invalid transitions, unknown required effects, unsupported clock units, invalid epochs, corrupted digests, excess bytes, and unsupported schema versions fail closed.

A digest detects accidental changes only; authenticity requires a separately trusted source. Neither a digest nor a replay artifact authorizes execution.

### 3.2 Flight Recorder

Each worker core owns one 64 KiB ring allocated during startup and containing 4,096 fixed 16-byte transition records. The ring stores compact typed transitions, a core-local sequence, resource indices/generations, and time deltas; meanings that change across builds resolve through versioned process-static descriptors keyed by build fingerprint. It contains no pointers, raw user input, raw payload, credentials, or unbounded strings. Because a core's Flight Recorder multiplexes all tenants served on that core, `aux_u64` is strictly restricted to internal structural metadata (`op_id_idx`, `slot_idx`, `generation`, `error_tag_id`, `duration_bucket`) and **SHALL NEVER encode raw `tenant_id`, `user_id`, domain primary keys, peer IP addresses, or wire values**.

The write path is a bounded core-local update. It does not allocate, lock, format strings, serialize JSON, communicate with an exporter, or retain request-arena memory. Each core header maintains a two-phase 64-bit monotonic sequence pair (`head_seq_pre` incremented before writing `ring[seq & 4095]`, `write_seq` release-stored to match `head_seq_pre` after the 16-byte store completes), and every slot carries its monotonic `slot_seq` stamp. An Admin UDS seqlock snapshot or postmortem crash reader treats `oldest_valid_seq = write_seq > 4096 ? write_seq - 4096 : 0` as the exact retention floor, skips slot `(head_seq_pre - 1) & 4095` whenever `head_seq_pre != write_seq` (torn write in flight), and validates `seq_pre == seq_post && even && slot_seq == expected_seq` **after** copying each slot (marking the snapshot incomplete and recomputing the per-core retention floor if the ring wrapped mid-copy, `DBG-I06`).

The fixed reservation and record count are exact design requirements, but the per-record CPU cost remains a measurement obligation. The ring is always on by request. “Disabled = zero overhead” applies to optional diagnostic tiers excluded from the build profile: they contribute no code or storage. A runtime-disabled, live-toggleable tier must perform no event writes, but its gating cost is measured separately; it is not called zero overhead. No requirement claims that the always-on Flight Recorder has zero instructions or zero CPU cost.

### 3.3 Core Timeline & Unified Clock Calibration

When enabled, Core Timeline records use the required 16-byte shape:

`(tsc_delta_ns: UInt32, event_kind: UInt16, slot_or_op: UInt16, aux_u64: UInt64)`

Records classify runtime work and waits with stable bounded event IDs. The `aux_u64` interpretation is event-specific and revision-bound.

To eliminate timestamp drift, wrap, and calibration skew across `CoreTimeline`, `FlightRecorder`, `sweet-logger` (`tsc_raw`), and `sweet-observability` (`WideEvent`), all four consumers share **one runtime seqlock `ClockCalibration` table** (`mult_q32`, `shift`, `mono_anchor_ns`, refreshed off-core every 100 ms by the `Flusher` with startup `InvariantTSC` / `cntvct_el0` verification and vDSO `CLOCK_MONOTONIC` fallback):
1. **3-Instruction Fixed-Point Delta & Backwards-Skew Clamp:** On each timeline write, the worker computes `d_cycles = now_raw >= last_raw ? now_raw - last_raw : 0` (incrementing `sweet_timeline_clock_skew_total` if `now_raw < last_raw` so minor multi-socket/BIOS TSC jitter never underflows `UInt64` into a fake 4.29 s wrap) and converts `delta_ns = (UInt128(d_cycles) * mult_q32) >> shift` in 3 integer instructions (preserving the `<= 10` instruction budget).
2. **Explicit `EVENT_ANCHOR_MONO_NS` Wrap/Epoch Marker:** At capture start, on any `ClockCalibration` epoch change, and whenever `delta_ns >= 0xFFFF_FFFF` (`~4.294967295 s`), the core first emits a 16-byte anchor record `(tsc_delta_ns = 0xFFFF_FFFF, event_kind = EVENT_ANCHOR_MONO_NS, slot_or_op = calibration_epoch_u16, aux_u64 = full_mono_ns)` before writing the event record with `tsc_delta_ns = 0`. The offline decoder rejects impossible ordering or unanchored `0xFFFF_FFFF` deltas rather than converting overflow into an apparently short interval.

Core Timeline storage is preallocated, capacity-configured at startup, core-local, and included in `INV-M8`; capture duration and the number of records are capped. Runtime activation changes event writes only. A capture that reaches capacity drops/overwrites by declared ring policy, increments the relevant counter, and marks the result incomplete. A build profile that excludes the timeline has no timeline code or storage. The runtime-disabled gate and the enabled path are measured independently. The `<1%` overhead and `<=10` instructions per record requirements are acceptance targets only. Perf TMA counters can classify executing-slowly causes only when the measurement tool and host expose them; absence is reported.

### 3.4 Wide Request Events & Wrap-Safe Causally-Linked Flight-Recorder Anchoring

`sweet-observability` remains the owner of canonical wide events (`WideEventSlot`, Component W), event rings, trace context, and logging rules (with deferred binary log transport specified in [sweet-logger](../sweet-logger/design.md)). In live observability pipelines, a `WideEvent` explicitly carries bounded high-cardinality operational dimensions (such as `op_id`, `trace_id`, `span_id`, `stream_id`, `sql_plan_hash`, and non-`@secret` application context like `tenant_id`/`user_id` for `sweet analyze` BubbleUp cohort diffing) while always excluding `@secret` fields, credentials, raw bodies, and raw SQL parameters.

**Wrap-Safe Causally-Linked Microsecond Anchoring (`DBG-I06`, `DBG-I10`):** At request entry and exit, the request runner stamps two 8-byte monotonic Flight Recorder sequence numbers (`fr_start_seq`, `fr_end_seq` — 2 instructions, ~0.5 ns, 0 allocs) into `WideEventHeader` (`sweet-observability` §W.1). At 100,000 req/s/core (~600,000 transitions/s/core), a 4,096-slot Flight Recorder wraps every **`~6.8 ms`**, meaning a `p99.9` slow outlier (`>= 50 ms`) will routinely outlive multiple ring revolutions. Naive modulo indexing (`ring[seq & 4095]`) from `fr_start_seq` would silently attach overwritten future transitions! To eliminate wraparound corruption by construction:
1. **Exact Retention-Floor Clamp:** On promoted anomaly exit (`5xx`, `Abort`, stall, or `total_duration_us > op_slow_threshold_us`), the worker computes `oldest_valid_seq = write_seq > 4096 ? write_seq - 4096 : 0` and clamps `effective_start = max(fr_start_seq, oldest_valid_seq)`. If `effective_start > fr_start_seq`, the worker sets `WideEventHeader.flags |= FLAG_FR_SLICE_WRAPPED` (`bit7`) and records exact `fr_omitted_count = fr_end_seq - fr_start_seq - copied_count` (`DBG-I06` Honest Completeness).
2. **Head+Tail Split Window (`max_attached_fr_entries = 64`, 1,024 B):**
   - If `fr_wrapped == False` and `fr_end_seq - fr_start_seq <= 64`: copy the exact contiguous slice `[fr_start_seq .. fr_end_seq)`.
   - If `fr_wrapped == False` and `fr_end_seq - fr_start_seq > 64`: copy the **first 8 entries** `[fr_start_seq .. fr_start_seq + 8)` (preserving ingress and initial park cause), insert one explicit `EVENT_FR_GAP_MARKER` (`aux_u64 = skipped_count`), and copy the **most recent 55 entries** `[fr_end_seq - 55 .. fr_end_seq)` (preserving the exact wakeup, DB stall, timeout, or turn spike that terminated the request).
   - If `fr_wrapped == True` (`fr_start_seq` already overwritten): copy only the validated retained tail `[max(effective_start, fr_end_seq - 64) .. fr_end_seq)` and stamp `fr_omitted_count`.

When wide events (including attached Flight Recorder slices) are copied into a portable **Incident Bundle** (`sweet bundle export`), any Flight Recorder entry whose `(conn_slot, generation)` belongs to a neighbor connection rather than the promoted request has its `op_id_idx` scrubbed to `NEIGHBOR_ACTIVITY` (preserving exact microsecond CPU/pool/timer contention evidence without disclosing neighbor tenants' route sequences), and configured user/tenant/peer identifiers are pseudonymized via an ephemeral per-bundle key (§7.2) alongside the `@secret` redaction bitmap before writing bytes.

Event sampling and slow/error promotion obey the observability configuration and ring budget; errors, aborts and slow-path promotions must not bypass byte caps or privacy rules. An event record is copied into ring-owned bytes. The event flusher owns drain batches and cannot delay request completion. Overflow is visible as a drop counter and incomplete history.

### 3.5 Proactive Dump Segregation (`MADV_DONTDUMP`) and Signal Safety

An unfiltered OS core dump of a high-throughput server captures gigabytes of `BlockPool` arenas, wire RX/TX buffers, and TLS state — stalling process restart for seconds while writing plaintext `Authorization` headers, request bodies, and cross-tenant PII to disk. Sweet eliminates this failure mode at startup (`DBG-I09`):

1. **Explicit `MADV_DONTDUMP` Payload Exclusion:** During `sweet-memory` pool initialization, all `BlockPool` 64 KiB data slabs, socket RX/TX provided-buffer rings, `PendingSlot` continuation payload arrays, and TLS/secret key regions are marked `madvise(..., MADV_DONTDUMP)` on Linux (`VM_FLAGS_CORE_DUMP_EXCLUDE` where supported).
2. **Compact `SweetProactiveDumpSegment`:** Only the dedicated `mmap`-backed proactive diagnostic segment — containing per-core 64 KiB `FlightRecorder` rings, `CoreMetrics`, `CoreTimeline`, build/schema digests, and out-of-band `SW*` forensic slot headers (`~4–16 MiB` total, zero payload bytes) — remains eligible for OS core-dump inclusion (`0600` corefile policy verified by `sweet doctor`).
3. **Signal Confinement:** Fatal crash handlers (`SIGSEGV`, `SIGABRT`, `SIGBUS`) execute on a preallocated `sigaltstack` under an atomic `crash_latch`, committing only a fixed crash marker (`signal`, `core_id`, `write_seq`) via async-signal-safe stores before re-raising default termination — zero allocation, formatting, locking, or unwinding. Non-fatal `SIGUSR1` snapshot triggers are blocked before worker threads start and consumed deterministically via `signalfd` (`sweet-lifecycle` E7a), never via an asynchronous signal handler racing per-core state.

The record can survive in a core dump only when host limits and dump policy include `SweetProactiveDumpSegment`. `sweet doctor` reports both `RLIMIT_CORE`/`coredump_filter` and `MADV_DONTDUMP` enforcement; absent dump support or unsegregated full-heap dumping is reported explicitly, never silently passed. Postmortem tooling retains committed entries (`head_seq_pre == write_seq`) and reports any missing or torn interval.

## 4. Rule-to-Primitive Design

| Agans rule | Sweet primitive | Contract and evidence |
|---|---|---|
| 1. Understand the system | `inspect`, `explain`, `graph` from CanonicalOpIR | Exact ordered middleware, ports, budgets and wire mappings, offline and inert |
| 2. Make it fail | Seeded `simulate`, `replay`, `TestClock`, `TestRandom` | Deterministic substitutes and validated immutable event history; no production effects |
| 3. Quit thinking and look | Flight Recorder, Core Timeline, Wide Request Events | Core-local evidence, bounded live/postmortem snapshots, explicit uncertainty |
| 4. Divide and conquer | `sweet bisect` | Binary search across exact ordered request stages using pure boundary snapshots |
| 5. Change one thing at a time | `diff --runtime` and isolated comparisons | Revision-bound config/schema diff; one variable per replay/benchmark |
| 6. Keep an audit trail | Debug Session Bundle | Immutable hash chain of build/code/config/CoreMetrics/recorder/reproducer metadata |
| 7. Check the plug | `sweet doctor` | Bounded, read-only preflight and authorized live sanity probes |
| 8. Get a fresh view | `sweet bundle export` | Self-contained redacted incident artifact for offline recipient |
| 9. If you didn't fix it, it ain't fixed | `replay --assert-fixed` | Baseline must fail first; exact witness must pass on candidate |

### 4.1 Deterministic Reproduction

The runner pins operation, scenario, profile, graph/model digest, scheduler algorithm/version, seed, initial resource ledger, and event schema. It replaces clock, entropy, scheduling, socket readiness, partial reads/writes, DNS, DB transactions, queue acknowledgements, memory exhaustion and shutdown with explicit deterministic ports. Equal-time choices use a recorded tie-break; per-worker order and synchronization edges remain part of the history.

The same immutable event sequence is the strongest reproduction input. A seed is reproducible only with its scenario, scheduler implementation/version, and relevant configuration. Replay checks invariants at every transition, compares the first observable divergence, and reports cleanup, refusal, resource retirement, publication, and commit behavior separately. Minimization removes only causally independent event subsequences while preserving initial state, legal ordering, and the same failure ID. No minimized data is interpreted as proof beyond the tested behavior.

### 4.2 Request Pipeline Bisector

The canonical pipeline stage list is fixed as:

`Ingress -> Framing -> Parts -> Body -> Auth -> Middleware -> Handler -> DB -> Serializer -> TX`

Each boundary snapshot is a versioned explicit data object containing stable state IDs, stage index, operation/revision identity, selected bounded values, and redaction metadata. It contains no live references. The bisector first confirms monotonic comparability: the same failure signature must be false before and true at/after one boundary, or the boundary result must be directly comparable by a deterministic state digest. It then narrows the candidate interval by replaying the selected midpoint and preserves all required predecessor events. If outcomes are non-monotonic, stage snapshots are absent, or the trace is incompatible, the tool returns a smallest defensible interval or inconclusive status.

### 4.3 Revision Diff and Isolation

The runtime snapshot includes code/build fingerprints and structural/doc digests from the same authoritative IR. `sweet diff --runtime` compares schema, middleware order, ports, budgets, wire mappings, runtime configuration, capability and capture policy. Documentation-only digest changes are distinct from behavior-affecting structural changes. Redacted secrets appear as a changed marker only.

An isolated comparison names one independent variable (for example one config knob or one code revision), pins the scenario, workload, scheduler and measurement host, and emits a machine-readable input manifest. Multiple changing variables invalidate the isolation claim. Benchmark evidence fails the publication gate if stdev exceeds 3%.

## 5. Tagged Memory Forensics

### 5.1 Header and Tag Contract

Every specified diagnostic object has a deterministic 4-byte ASCII type tag and includes `core_id` plus `epoch` or `generation`:

| Object | Tag | Required identity |
|---|---|---|
| `HotConnMeta` | `SWCN` | Core ID, connection slot, generation |
| `PendingSlot` | `SWPD` | Core ID, slot, generation, creation/park tick |
| `WsSlot` | `SWWS` | Core ID, slot, generation |
| `SseSlot` | `SWSE` | Core ID, slot, generation |
| `BlockPool` header | `SWBK` | Core ID, pool epoch, capacity/usage counters |
| `Arena` header | `SWAR` | Core ID, arena identity, epoch, bounded block indices |
| `TimerWheel` node | `SWTW` | Core ID, node index, generation, deadline/tick |

Header data is fixed-size and counted in each owning slab's memory budget. Debug builds may add canary and poison validation; poison byte `0xA5` is evidence of a poisoned region, not proof by itself of the cause. Release-path generation checks remain mandatory where defined by the memory/protocol specs. Snapshot/export encoding uses indices and validated offsets, never raw pointers.

### 5.2 Crash Versus Hang Classification

The offline reader combines positive observations without overclaiming:

| Evidence | Classification support |
|---|---|
| Fatal crash marker, signal number, last committed transitions | Crash likely; marker and core-dump completeness still required |
| Advancing process/core heartbeat and aged `PendingSlot` | Request wait or stalled dependency, not necessarily a reactor hang |
| Stalled per-core heartbeat with no advancing transition | Reactor stall/hang hypothesis |
| Exhausted `BlockPool`/`SlotPool` and refusal counters | Capacity exhaustion |
| Alien-thread heartbeat absent while reactor is progressing | Blocking/deadlocked alien-thread hypothesis |
| Generation mismatch or poisoned canary | Invalid/stale memory state; do not traverse the affected object |
| Timer expiry skew or high SPSC backlog | Timer/queue pressure hypothesis |

The report states evidence, time window, confidence limitations, counter age, and missing data. Correlation is not causal proof. When several explanations fit, return them as alternatives.

### 5.3 Dump Commands, Header-Only Projection, and Decoder Safety (`DBG-I02`, `DBG-I09`)

- **Header-Only Projection (Zero Raw Continuation or Payload Dump):** Neither `sweet dump --live` nor `sweet dump --core` ever copies or emits raw `PendingSlot` 256-byte continuation payloads (which may temporarily hold parked `Secret[T]` values or tenant-scoped state prior to `release()` zeroization), `ColdConnState` peer-address/TLS slabs, or `BlockPool` data pages. Both commands project **strictly** the fixed forensic header + `.rodata`-indexed structural fields (`tag`, `core_id`, `slot_idx`, `generation`, `op_id_idx`, `state_tag`, `park_tick`, `deadline_tick`, `wait_resource_kind`), scrubbing any schema-mapped field through `.rodata` `RedactionMetadata` before bytes leave the worker snapshot or offline decoder.
- `sweet dump --live` asks the `0600` + `SO_PEERCRED`-verified Admin UDS (§2.1.1) for a consistent copied header snapshot under a singleflight guard with a bounded retry count (`<= 3`) and maximum byte size (`max_live_dump_bytes`, default `4 MiB`). The reactor is never paused for formatting or export.
- `sweet dump --core <corefile>` opens `<corefile>` with `O_RDONLY | O_NOFOLLOW`, validates regular-file ownership/bounds, checks ELF `PT_LOAD`/`PT_NOTE` offsets with overflow-checked 64-bit arithmetic (`offset <= file_size && length <= file_size - offset`), enforces `max_core_decode_bytes` and `max_objects_per_pool`, and verifies build fingerprint, diagnostic schema, tags, counts, epochs, and canaries before decoding.
- **Zero Code Execution in Postmortem Tools:** `sweet dump --core` parses binary structures directly in pure Mojo and **NEVER** loads or executes embedded `.debug_gdb_scripts`, Python auto-load hooks, or DWARF expressions from an untrusted core file. A developer-invoked GDB/LLDB script is optional external tooling, never executed by `sweet`.
- Unknown tag, layout, generation, or record kind is reported as unknown and terminates traversal at that object. The decoder never treats arbitrary bytes as a pointer or length.

## 6. Backend Detector Registry (`SW401`–`SW411`)

Detectors consume existing transition events, CoreMetrics, frozen IR, and bounded host probes. They do not perform per-request table scans or construct dynamic messages. The baseline path uses bounded counters or static metadata; a richer explanation is assembled only in the cold diagnostic path.

| Code | Signal and correlation | Guardrail |
|---|---|---|
| `SW401` | Outbound connect failures, ephemeral-port range and `TIME_WAIT` saturation | Use existing connect/error counters and authorized host snapshot; no raw peer address |
| `SW402` | Idle age, keep-alive probe state, peer-close/readiness mismatch | Report detection window and transport; do not claim all silent drops are detectable |
| `SW403` | HTTP/2 stream/connection window exhaustion, stalled stream or TCP queue evidence | Separate stream flow-control from connection/TCP stall; cap emitted stream IDs |
| `SW404` | Transaction duration, session pin time, arena occupancy and pool wait | Thresholds are config/revision bound; never emit DB parameter values |
| `SW405` | Declared query projection/hydration width compared to CanonicalOpIR `Exact Mirror` response projection | Prefer compile-time/static metadata; do not inspect secret output values |
| `SW406` | Attempt kind, effect classification, response progress, coverage verdict and reason code under RES-05 and RES-03-G | Never log raw keys or fingerprints. Report the violation without initiating repair or replay |
| `SW407` | Per-core accept/request/pending counts and skew window | Use bounded core dimension; a measured 27–32% reuse-port hotspot is a supported signature, not a universal baseline |
| `SW408` | 40 ms delayed-ACK/Nagle latency signature plus socket setting evidence | Report signature, not root-cause certainty; no live setting mutation |
| `SW409` | Per-turn elapsed time exceeds configured threshold (default 500 µs `[design]`) | Record operation/stage IDs and duration; no call-stack capture on hot path |
| `SW410` | Align cgroup and ancestor quota settings, CPU throttling deltas, PSI, runnable count, affinity and request tails over the same interval | Report correlation until a controlled quota or concurrency change improves both without neighbor harm. Throttled periods do not measure CPU time lost. |
| `SW411` | Compare producer p99, bytes per second, ring depth, drops and sink lag at equal offered load | Vary one logging control. If only sink lag changes, do not diagnose producer saturation. |

Each finding is a stable diagnostic record with code, affected operation/transport when known, observed and threshold classes, time window, source, confidence, limitations, and bounded remediation selector. No detector emits a user-controlled string as a metric label. Rules are allowlisted and versioned; unknown detector data cannot crash the runtime.

### 6.1 Canonical `SW101`–`SW699` Namespace Partition & Collision Gate (`DBG-I10`)

To prevent diagnostic code collisions across sibling specifications (such as early AX pilot codemod drafts reusing `SW401`–`SW403`), all `SW101`–`SW699` codes live in **one process-static `.rodata` `DiagnosticCode` enum** compiled into `CanonicalOpIR` and `sweet explain` (with [diagnostic-catalog.md](../sweet-agent-experience/diagnostic-catalog.md) as the sole canonical registry), partitioned into non-overlapping sub-ranges where any duplicate numeric value fails compilation:

| Range | Canonical Owner & Domain | Assigned Codes & Disambiguation |
|---|---|---|
| `SW101`–`SW199` | Provider DAG, capability scope & `ParkSafe` wiring (`operation-ir.md`) | `SW101` missing port, `SW102` cycle, `SW103` duplicate provider, `SW104` scope escape, `SW105` undeclared ambient capability, `SW106` non-`ParkSafe` `PendingSlot` capture |
| `SW201`–`SW299` | Route, wire schema, `Outcome`, `@secret` & static contract freeze (`operation-ir.md`, `sweet-validator`) | `SW201` unmapped `Fail(E)`, `SW202` undeclared failure branch, `SW203` route conflict, `SW204` unconsumed `Outcome` / `Abort`-erasing helper, `SW205` non-`ct_eq` `Secret[T]`, `SW206` stripped guard, `SW207` `read_only_projection` violation, `SW208` policy-specific replay eligibility (RES-05), `SW209` `UInt16` head/radix cap, `SW210` unbudgeted `> 256 B` park, `SW211`–`SW214` validator regex/delimiter/field/cache gates, `SW215` published schema incompatibility |
| `SW301`–`SW399` | `N1`/`S1` holds, module boundaries, transport framing & client egress (`sweet-http2/3`, `sweet-http-client`, `sweet-state`) | `SW301` forbidden foreign dependency, `SW302` held/unsupported capability, `SW303` module boundary violation, `SW304` unreachable export/dead state, `SW305` invalid H2 configuration, `SW306` H2 memory-ledger/stream-admission refusal, `SW310`–`SW324` client sync-on-reactor, protocol/pipeline, bomb, redirect, circuit, & `EgressPolicy` blocks |
| `SW401`–`SW449` | Runtime & production backend root-cause detectors (`sweet-debugging` §6) | `SW401`–`SW411` Nasser production runtime detectors above (`SW406` covers runtime retry telemetry without `Idempotency-Key`, mirroring static freeze-time `SW208`) |
| `SW451`–`SW499` | Offline AX semantic-change, impact & codemod diagnostics (`sweet-agent-experience`) | `SW451` stale snapshot/edit, `SW452` incomplete impact graph, `SW453` ambiguous/unsupported codemod (relocated from pilot `SW401`–`SW403` to eliminate overlap with §6 runtime detectors) |
| `SW501`–`SW599` | Generational epoch, deterministic replay, verification & auth/authz freeze gates (`sweet-state`, `sweet-debugging`, `sweet-auth`) | `SW501` stale `PendingSlot`/`scope_epoch` delivery, `SW502` corrupt/incompatible trace or `machine_digest`, `SW503` missing verification evidence, `SW504`–`SW507` auth crypto/CSRF/OIDC/`AuthPolicy.Strict` freeze gates, `SW510`–`SW512` `AuthzContract`/policy/filter freeze gates |
| `SW600`–`SW699` | Canonical `mojo format -l 80`, vocabulary ratchet & style baselines (`sweet-style`) | `SW600`–`SW609` canonical formatting drift, whitespace/encoding, 80-col line budget, import grouping, naming, pre-1.2 vocabulary ratchet, catalog discipline, docstring/claim bounds, marker hygiene, and ratchet regressions |

## 7. Debug Session and Incident Bundle Formats

### 7.1 Debug Session Bundle

The finalized bundle contains:

1. Header: bundle/schema versions, scenario/initial state, operation ID, build fingerprint, code digest, graph/model digests, compiler/profile identity, scheduler/version/seed, clock units, capture/redaction policy, and completeness.
2. Ordered event records: sequence, logical tick, worker/core, typed event kind, stable operation/resource identity, slot/generation, bounded predecessor IDs, synthetic input or allowlisted fixture reference, and observable result.
3. Diagnostic snapshots: frozen redacted Config snapshot, CoreMetrics delta, Flight Recorder slices, selected Wide Request Events, detector findings, and minimized reproducer seed or explicit absence.
4. Footer: counts, drops/omissions, final observation, expected failure/property ID, redaction summary, content digest, and hash-chain verification data.

Canonical UTF-8 JSON is the interchange format. The fixed-width core timeline may be embedded as a bounded binary attachment with its own schema digest. Bundles are immutable after finalization. A digest detects accidental mutation; signature/authenticity is outside this design unless separately established by a trusted key-management specification.

### 7.2 Redaction, Ephemeral-Key Pseudonymization, and Incident Export

Redaction is applied before bytes enter a durable bundle or leave Admin UDS. The frozen schema's `@secret` bitmap is authoritative for schema-backed values. Additional deny-by-default rules cover authorization/cookie headers, keys/tokens, bodies, SQL parameters, raw paths where they may contain identifiers, raw IP/peer identity, stack addresses, neighbor-tenant Flight Recorder `op_id`s (§3.4), and arbitrary dynamic fields.

**Rainbow-Table-Resistant Bundle Surrogates (`DBG-I02`, `DBG-I09`):** Unkeyed hashing (`SHA-256(user_id)` or `BLAKE3(ipv4)`) is **forbidden** for pseudonymization because sequential integer IDs, emails, and `2^32` IPv4 addresses are trivially reversible offline. During `sweet bundle export`, the CLI generates a fresh 256-bit OS CSPRNG key `K_bundle` in process memory, maps `(domain_tag || raw_identifier)` via `BLAKE3_keyed(K_bundle, ...)` to deterministic bundle-local sequential tokens (`tenant_0001`, `user_0001`, `peer_0001`) preserving exact intra-bundle cohort joins, writes the bundle with `openat(..., O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600)`, and **compiler-fence zeroizes `K_bundle` before exit without ever persisting `K_bundle` in the artifact**.

An export or offline bundle load (`sweet replay`, `sweet bisect`, `sweet inspect-state`) fails closed if the `@secret` bitmap is absent, schema identity mismatches, the bitmap does not cover all secret fields, or parser-bomb bounds are exceeded (`max_bundle_bytes = 64 MiB`, `max_events = 1_000_000`, `max_json_depth = 32`, `max_replay_wall_ms = 10_000`, flat single-file container with zero archive symlink extraction). Dropped fields are described by type/count, not by their values. No automatic upload or fetch from production is permitted. Retention and deletion limits travel with the artifact.

### 7.3 Hash Chain and Audit Semantics

Each serialized record binds the prior record digest and canonical current bytes. The final digest binds the header, all records, and footer metadata. This detects accidental edits/reordering and supports exact audit replay, but does not establish author identity, trusted timestamps, or authenticity. Hash algorithm and canonicalization version are part of the bundle schema. Any verification failure rejects the bundle.

## 8. `sweet doctor` Design

`sweet doctor` has separate modes:

- **Offline configuration check:** verifies declared kernel/runtime feature needs, known limits, `io_uring` selection/configuration, PROXY trust declaration, DB auth/TLS mode declaration, DNS config shape, socket tuning requirements, and S1/N1 markers. It does not claim actual host or service status.
- **Authorized live sanity probe:** executes only selected bounded read-only probes behind a private platform seam. Probe list includes kernel version and `io_uring` operations, `RLIMIT_NOFILE`, `somaxconn`, FQ qdisc when `SO_TXTIME` is used, DNS resolver, DB auth/TLS mode, ephemeral-port range, and trusted PROXY peers.
- **Capability report:** differentiates compile-time support, configuration selection, live host availability, and runtime health. S1 API marker status is evidence metadata; N1 dependency audit status is a build/package/runtime check, not a guessed host probe.

Every probe has a max duration, response size, retry count, and redaction policy. It never writes sysctls, qdisc rules, DB state, DNS config, or peer trust configuration. If access would reveal a secret or trigger an external effect, the doctor refuses that probe.

## 9. Memory Ownership & Lifetime

The requirements ownership table is normative. Diagnostic storage is included in the memory ledger once, never charged twice, and cannot bypass existing shared ownership rules.

| Object | Owner | Allocation and lifetime | Failure path |
|---|---|---|---|
| Flight Recorder ring | One worker core | 64 KiB fixed startup reservation, process lifetime | Wrap and count; snapshot copied out |
| Core Timeline ring | One worker core | Fixed startup reservation when admitted; optional writes | Drop/overwrite per declared policy and mark incomplete |
| Core recorder descriptor table | Process-static | Frozen build lifetime | Fingerprint mismatch rejects interpretation |
| Diagnostic event slot | Owning request/core | Existing observability fixed slot, request terminal | Drop and count without changing outcome |
| Admin snapshot | Admin UDS request owner | Bounded copy buffer for one request | Bounded retries; return stale/incomplete marker |
| Pool/arena tags | Existing owning pool/arena | Header overhead included in the owning allocation | Generation/canary failure prevents traversal |
| Replay event data | Offline job | Bounded owned memory | Refuse on limit; no runtime pool mutation |
| Bundle/export buffers | Offline exporter | Caller-owned bounded storage | Typed export failure; no partial success unless explicitly marked partial |

The model preserves:

- **INV-M1:** every ring/pool/arena has one owning core.
- **INV-M2:** only its registered owner resets an arena.
- **INV-M3:** cross-core messages transfer owned data or copy it; pointers never cross.
- **INV-M4:** all SQE-target memory outlives completion; diagnostic data is not an SQE target.
- **INV-M5:** `StringSpan` and `Span[UInt8]` remain within source-buffer epochs; durable output is copied.
- **INV-M6:** every allocation is budgeted; diagnostic records do not create hidden heap paths.
- **INV-M7:** common completion cleanup runs once on success, failure, cancellation, and diagnostic abort.
- **INV-M8:** worst-case diagnostic memory is derivable and enforced from startup capacities.

All ownership-facing vocabulary is Mojo 1.3.0: `def`, `mut`, `var`, `out`, `deinit`, `^`, `Pointer`, `StringSpan`, `Span[UInt8]`, `Array`, `length`, and `alloc(Layout[...])`. This is a specification vocabulary contract, not implementation authorization.

## 10. Allocation & Zero-Copy Strategy

1. Flight Recorder ring memory is allocated once per core. Each transition writes a fixed record into its own ring; no string formatting, dynamic memory, request buffer retention, or cross-core atomic traffic is part of the design.
2. Core Timeline has fixed configured capacity reserved before serving in profiles that admit the feature. It is not allocated when a live trace is toggled. A profile that excludes it adds zero instructions/storage; runtime-off means no timeline records are written and its gate cost is measured.
3. Wide Request Events reuse observability's preallocated fixed slots. The only permitted dynamic bytes are bounded copies owned by the destination ring; implementation must demonstrate zero request heap allocations.
4. Admin and offline reads copy selected fixed bytes into capped buffers. `StringSpan`/`Span[UInt8]` views are local to the source buffer epoch; they do not cross a component seam.
5. Bundle serialization and hashing occur in the offline/export context, never on a request thread. Secret redaction precedes serialization and persistence.
6. Overrun, timeout, or storage exhaustion drops evidence and increments a counter; it never grows capacity, blocks the reactor, or pins a request arena.
7. `INV-M8` formula includes per-core recorder memory, timeline reservation, event slots, snapshot max size, bundle staging, event ring depth, emergency refusal reserve, and all existing runtime terms. Each byte range has one owner and one accounting charge.
8. Diagnostics add 0 general heap allocations per request. The overall hot-path target remains 0 general heap allocations and at most 2 amortized block acquisitions in the documented worst case, as specified by `sweet-memory`.

The diagnostic increment is explicitly bounded as `RSS_diag_max = cores × (64 KiB + timeline_bytes_per_core + wide_event_slots_per_core × slot_bytes + snapshot_reserve_per_core) + bundle_stage_cap + diagnostic_emergency_reserve`. The full runtime bound is the existing Sweet Memory formula plus this increment; shared pages and buffers are charged once to their owning pool. No configuration is valid until every term is known and enforced.

## 11. Component Interactions

| Module | Reads / writes | Prohibited interaction |
|---|---|---|
| `sweet-observability` | Supplies `CoreMetrics`, trace context, fixed event rings, Wide Request Event schema, sampling/drop counters | No raw IDs in metric labels; no request-lifetime data views in ring slots |
| `sweet-memory` | Supplies per-core ownership, pool/arena ledger, tags, epochs, canaries and reset discipline | No independent debugging allocator; no cross-core pointer |
| `sweet-lifecycle` | Reserves diagnostic memory before serving; reports startup/capability failures; flushes on bounded shutdown | No unbounded shutdown flush; no diagnostic-owned lifecycle bypass |
| `sweet-agent-experience` | Provides frozen semantic graph, stable selectors, invariant registry and replay schema linkage | No duplicate hand-maintained operation/effect map |
| `sweet-http2/3/ws/sse` | Reports bounded state transition and flow-control IDs | No frame/body capture or dynamic protocol reflection |
| `mojo-orm` | Reports transaction/session/pool durations and static projection metadata | No SQL values, transaction content or session pointers in records |
| Admin UDS | Serves authenticated snapshots, trace control and live doctor results | No data-plane exposure, config mutation, or blocking core pause |
| Offline CLI | Inspects IR, replays fixtures, diffs snapshots, decodes dumps and exports bundles | No implicit runtime/provider boot or live network access |
| Platform seam | Provides explicitly reviewed host/coredump/signal/perf probes | No third-party runtime dependency or ambient OS operation |

## 12. Performance Targets and Measurement

### 12.1 Targets

| Measure | Target | Status |
|---|---:|---|
| Flight Recorder capacity | 64 KiB/core, exactly 4,096 transitions/core | `[design]` |
| Flight Recorder allocation | 0 allocations after startup | `[design]` |
| Flight Recorder request latency | p50 and p99 delta each <= 1% under Profile A–D mixed load | `[design]` |
| Core Timeline record width | 16 bytes | `[design]` |
| Core Timeline record work | <= 10 instructions/record | `[design]` |
| Core Timeline overhead | < 1% throughput/latency impact under representative mixed load, including p50 and p99 | `[design]` |
| Optional diagnostics excluded from build profile | zero added instructions and zero storage | `[design]` |
| Runtime-disabled live-toggleable diagnostics | zero event writes and zero added heap allocations; gate cost separately measured | `[design]` |
| Runtime memory | Exact reservation derivable from configuration, all counters enforced | `[design]` |
| Snapshot interference | Bounded retries; no reactor blocking | `[design]` |
| Serialization/replay limits | Configured max bytes, records, duration and nesting, all fail closed | `[design]` |

No `[measured]` number is asserted here. Measurement SHALL use Constitution Principle IV: `wrk2` open-loop calibrated peak, at least `10^5` timed operations/point or five 30-second rounds at 90% of calibrated peak, p50–p99.999, standard deviation, exact allocation counter, realistic mixed Profile A–D load, one-variable comparisons, and a <=3% stdev publication gate. Include feature-excluded baseline, runtime-disabled gate, always-on Flight Recorder, and optional Core Timeline comparisons separately. Report core count, CPU/kernel, compiler/toolchain, configuration, ring wrap/drop rate, exact event volume, RSS, and hardware counter availability. Do not decide based on hello-world results or cross-machine ratios.

## 13. AX Surface and Operational Semantics

The CLI command registry is static/frozen and queryable without app startup. Each command descriptor declares accepted schemas, required authority, memory/time/output caps, possible exits, and whether it can observe a live host. Machine output has stable ordering and deterministic UTF-8 JSON. Human output is a projection; it never has stronger data or authority.

All findings use a stable common shape: diagnostic code, affected stable ID, location/source span where safe, evidence and causal path, expected/observed class, remedy selector, revision identity, confidence/limitations, and completeness. Secrets, absolute paths and nondeterministic runtime values are excluded unless an explicitly reviewed offline context authorizes a path and redaction. Selectors link each finding to the exact operation, event, stage, or invariant.

Authority is separated into read, build, test/replay, workspace-write, export, and live-admin capabilities. Discovery grants none. Regression pinning may invoke only an explicitly approved local test/build adapter and never writes files automatically. A selected check, a passing test, and a proved property remain distinct status values.

For each public change, the change record names `sweet verify --plan <selector>`, the affected stable invariant IDs, selected and completed checks, and any held checks. The Principle XIV evaluation reports correctness, harmful edits, command/file counts, diagnosis and verification time, context consumed, retries, and cost using the established AX evaluation protocol. Scripted replay outcomes are kept distinct from coding-agent evaluation.

### Stable Debugging Invariants

| ID | Owner | Actionable failure | Check | Falsifying example |
|---|---|---|---|---|
| `DBG-I01` Bounded Capture | Flight Recorder / Timeline | Stop or shed diagnostic writes; preserve request progress; increment drops | Saturation test proves bounded memory, no blocking, and explicit incompleteness | A full ring stalls a reactor transition or grows its allocation |
| `DBG-I02` Secret Exclusion | Bundle exporter / redactor | Reject export and report the missing redaction class | Secret-canary fixture across JSON, binary attachment and dump output | Any `@secret` canary or credential appears in an exported byte stream |
| `DBG-I03` Replay Isolation | Replay runner | Abort before effect dispatch with typed unsupported/denied result | Fake ports fail on any real socket, DB, filesystem, queue or webhook attempt | A missing fake selects a live adapter or sends a real write |
| `DBG-I04` Source-Epoch Ownership | `sweet-memory` adapter | Reject stale generation/view and do not traverse it | Cross-core ownership, epoch, SQE lifetime, and cancellation matrix | A request view survives reset or a sender-core pointer is decoded on another core |
| `DBG-I05` Revision & Deployment Identity Integrity | Offline CLI / startup attestor / bundle verifier | Reject comparison, replay, decode, or release-mode boot when `(binary_sha256, config_sha256, flag_set_digest)` or schema fingerprints differ (`§35`) | Change code/config/flag digest after capture and assert fail-closed result | A stale history is labeled a valid reproduction on an incompatible revision, or a stale binary passes release boot without attestation mismatch |
| `DBG-I06` Honest Completeness | Recorder / snapshot reader | Mark partial or inconclusive and expose gaps; live `FlightRecorder` copies MUST perform double-read post-copy sequence validation (`seq_pre == seq_post && even && slot_seq == expected_seq`), marking incomplete and recomputing per-core retention floor on mismatch (`§19 #3`, `§21 #3`) | Force ring wrap, dropped fields, torn records, mid-copy wrap race, and bounded retry exhaustion | A dropped event, mid-copy wrapped record `N+4096`, or missing stage is reported as a complete successful trace |
| `DBG-I07` Inert Discovery | Offline CLI | Deny runtime/provider access and report required authority | Instrument all discovery adapters with traps for network, code execution, and provider construction | A help/inspect command starts a server, executes project code, or contacts a provider |
| `DBG-I08` Auditable Detector | Detector registry | Return bounded evidence or explicit unknown | Feed positive, negative, threshold-boundary, and missing-source fixtures for `SW401`–`SW411` | A detector reports a root cause without supporting evidence or on unavailable inputs |
| `DBG-I09` Admin UDS & Dump Confinement | Admin UDS / `sweet-memory` / Exporter | Reject unauthorized peers, omit payload slabs via `MADV_DONTDUMP`, project headers only, and zeroize `K_bundle` | Unprivileged UID `SO_PEERCRED` rejection test; crash-dump scan for `Authorization`/`PendingSlot` `Secret[T]` canaries; rainbow-table reversal check on `tenant_id`/IPv4 | Non-owner UID reads `sweet dump --live`, raw `PendingSlot` or `BlockPool` secret bytes appear in a core/live dump, or unkeyed hashes leak `user_id` |
| `DBG-I10` Unified Code & Causal Clock Integrity | `.rodata` `DiagnosticCode` / Recorder / Timeline | Fail build on duplicate `SW*` code; clamp wrapped `FlightRecorder` slices and backwards TSC skew | Comptime uniqueness gate across `SW101`–`SW699`; `> 4,096`-transition slow-request wrap test + negative TSC delta injection | Two subsystems emit colliding `SW401` meanings, a wrapped `[fr_start_seq..fr_end_seq]` attaches overwritten future records as contiguous, or TSC jitter underflows `tsc_delta_ns` |

## 14. S1/N1 Hold and Failure Semantics

All runtime, CLI implementation, Mojo host bindings, signal hooks, memory mapping/coredump integration, `io_uring` probing, hardware counter access, and package dependencies are on hold until:

1. Each direct and transitive Mojo/API requirement has an upstream stable marker and compatible verified pin under S1.
2. The runtime and shipped diagnostics tools use Mojo under N1; private OS seams are reviewed, minimal, and fully auditable.
3. Failure and cancellation use the existing typed outcome and common cleanup model. A diagnostics failure never masks a request outcome.
4. Release build instrumentation that is explicitly debug-only compiles out where promised, while release generation/correlation safety checks remain.

Missing platform features yield typed unsupported states. No feature silently falls back to an unreviewed foreign runtime or dependency. This spec permits design and isolated measurement planning only.

## 15. Non-Goals

- Implementing a debugger, shell, dynamic reflection engine, source patcher, or automatic code repair.
- Running production requests or external side effects during replay.
- Capturing request bodies, secrets, credentials, raw SQL values, stack addresses, unrestricted raw identifiers, or all process memory.
- Guaranteeing core-file inclusion when OS policy disables core dumps.
- Treating a recorder digest as authenticity or a causal diagnosis as proof.
- Unbounded retries, rings, history, uploads, labels, dump traversal or report generation.
- Adding formal TLA+/Lean proofs or modifying other specification files as part of this package.

## 16. Evidence & Traceability

### 16.1 Primary Literature

| Source | Adopted design idea | Requirements / design |
|---|---|---|
| David J. Agans, *Debugging: The 9 Indispensable Rules* | Each rule is a first-class command or runtime primitive, not generic operator advice | Requirements UC-DBG-01..09; design §4 |
| Dmitry Vostokov, *Memory Dump Analysis Anthology (Vol. 1)*, Ch. 1 | Proactive dump region; distinguish crash/hang; tagged-memory and generation/canary forensics | Requirements DBG-03/08; design §§3.2, 3.5, 5 |
| Richard L. Sites, *Understanding Software Dynamics* | Fixed-width core timeline; tail-latency categories and distinction between compute and wait | Requirements DBG-03; design §§3.3, 12 |
| Yehonathan Sharvit, *Data-Oriented Programming*, Ch. 6 and Ch. 11 | Inspect explicit data without reflection; replay sans-I/O state without attaching a debugger | Requirements DBG-01..04; design §§2–4 |
| Hussein Nasser, *Root Cause* | Built-in bounded detector set for common backend production failures | Requirements DBG-10; design §6 |

### 16.2 Repository Contracts

| Repository source | Binding constraint | Design trace |
|---|---|---|
| `sweet/.specify/memory/constitution.md`, Principles I–XIV | Mojo 1.3 vocabulary; S1/N1; memory, allocation, performance, observability, evidence and AX | §§9–14 |
| `.kiro/specs/sweet-api-framework/philosophy.md` L1–L12 | Single source of truth, sans-I/O seams, bounded memory, measurement discipline | §§1–4, 12 |
| `.kiro/specs/sweet-api-framework/operation-ir.md` | Frozen CanonicalOpIR, structural/doc digests, `@secret`, exact projections | §§2–4, 7 |
| `.kiro/specs/sweet-api-framework/request-lifecycle-perf.md` | Ordered stages and Flight Recorder/observability interaction | §§3–6 |
| `.kiro/specs/sweet-memory/design.md` | `INV-M1..M8`, pool/arena ownership, view scoping, failure cleanup | §§9–10 |
| `.kiro/specs/sweet-agent-experience/deterministic-replay.md` | Versioned event histories, virtualized effects, incomplete traces, no live production replay | §§3–4, 7 |
| `.kiro/specs/sweet-observability/requirements.md` and `design.md` | Core-local metrics, ring ownership, trace correlation and bounded capture | §§3.4, 9–11 |

### 16.3 Traceability Summary

| Requirement | Primary design |
|---|---|
| DBG-01: CanonicalOpIR inspection | §§2, 2.2 |
| DBG-02: deterministic replay/simulation | §§3.1, 4.1 |
| DBG-03: recorder/timeline/wide events | §§3.2–3.5, 12 |
| DBG-04: pipeline bisector | §4.2 |
| DBG-05: revision diff/isolation | §4.3 |
| DBG-06: Debug Session Bundle | §§3.1, 7 |
| DBG-07: doctor | §8 |
| DBG-08: tagged dump/incident export | §§5, 7.2 |
| DBG-09: regression pinning | §§2.2, 4.1 |
| DBG-10: `SW401`–`SW411` | §6 |
| DBG-11: memory/ownership | §§9–10 |
| DBG-12: AX | §13 |

The signal-safe crash marker, coredump inclusion, host probes, TMA details, timeline instruction count, and all performance targets remain explicit validation gates. Their presence in this design is not evidence that a platform or Mojo API has passed S1/N1 review.

- **Amended (2026-12-15):** Phase 0 Wisdom Engineer security & production-hardening review — added §2.1.1 Admin UDS `0700`/`0600` pre-bind + `SO_PEERCRED` verification + singleflight snapshot guard (`DBG-I09`); §3.2 two-phase `head_seq_pre`/`write_seq` seqlock commit and zero-PII `aux_u64` law; §3.3 unified `ClockCalibration` (`<= 3`-instruction `mulhi` + shift, backwards-skew clamp, explicit `EVENT_ANCHOR_MONO_NS`); §3.4 wrap-safe `[fr_start_seq..fr_end_seq]` retention-floor clamping, `8 head + GAP_MARKER + 55 tail` split window, and `NEIGHBOR_ACTIVITY` bundle scrubbing; §3.5 `MADV_DONTDUMP` payload-slab exclusion (`SweetProactiveDumpSegment` isolation) and `signalfd`-routed `SIGUSR1`; §5.3 header-only `SW*` forensic projection, checked 64-bit ELF bounds, and zero `.debug_gdb_scripts` execution; §6.1 canonical `SW100`–`SW599` namespace partition (`SW451`–`SW453` AX relocation, single `.rodata` `DiagnosticCode` enum, `DBG-I10`); and §7.2 ephemeral per-bundle `K_bundle` `BLAKE3_keyed` pseudonymization + parser-bomb bounds.
