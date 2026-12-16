---
type: okf-swarm-finding
title: "03 — Ownership, memory lifetimes, pipelines, and state"
description: "OKF→Sweet spec deltas for arenas, generational handles, pipeline backpressure/cancellation, lifecycle/state persistence. Agent 03 (MiMo), theme: ownership, memory lifetimes, pipelines, state."
tags: [okf-swarm, memory, arenas, generations, pipelines, state, scheduler, tasks, lifecycle, plugins]
generated: 2026-12-16
agent: "03 / MiMo V2.6 (opencode/mimo-v2.6-flash-free)"
status: complete
---

# 03 — Ownership, memory lifetimes, pipelines, and state

## Scope and sources inspected

**OKF (read-only, `/home/harmeet/Desktop/OKF/knowledge/`):**
`enhanced/generational-storage.md`, `enhanced/deep-module-lifetimes.md`, `enhanced/pipeline-lifecycle.md`, `enhanced/rust-invariants.md`, `enhanced/rust-cache-representation.md`, `enhanced/javascript-buffer-ownership.md`, `enhanced/memory-as-projections.md` (enhanced head only; verbatim body = historical agent-memory material), `enhanced/memory-interface.md`, `enhanced/transparent-huge-pages-latency.md`, `concepts/grouped-memory-arenas-and-zii.md`, `concepts/virtual-memory-paging-tlb.md`, `concepts/heap-managers-allocators-internals.md`, `concepts/day-of-week-algorithms-bitwise.md`, `playbooks/implementing-linear-arenas-and-zii.md`, `playbooks/implementing-snapshotable-hash-table-cow.md`, `playbooks/implementing-memento-undo-redo.md`, `systems/research-and-corrections.md`, `revisions/` (both files checked: `cfs-quota-throttling-2026-11-05.md`, `llm-weight-loading-2026-11-15.md` — neither touches this theme).

**Sweet (read-only):** `.kiro/specs/sweet-memory/{requirements,design}.md`, `sweet-state/{requirements,design}.md`, `sweet-tasks/{requirements,design}.md`, `sweet-scheduler/{requirements,design}.md`, `sweet-lifecycle/{requirements,design}.md`, `sweet-plugins/{requirements,design}.md`, `sweet-api-framework/operation-ir.md`, `docs/research/02-memory-architecture.md`.

**Labeling:** (F) verified fact from cited source, (I) inference, (P) proposal, (O) open decision. All new IDs below are **PROPOSED**; owning ID space named for reconciliation. No existing Sweet spec was modified.

---

## Executive verdict

| Verdict | Count |
|---|---:|
| ADOPT | 4 |
| AMEND | 10 |
| NEW-SPEC | 0 |
| REJECT | 2 |
| OPEN | 4 |

**Three highest-leverage findings:**

1. **F-03-06 (OPEN, potential contradiction):** `sweet-memory/design.md` "NUMA First-Touch & dTLB Pre-Faulting" claims "2 MiB dTLB coverage with zero runtime minor page faults or THP compaction stalls" for pre-faulted 2 MiB-aligned anonymous slabs. Per OKF `concepts/virtual-memory-paging-tlb.md` ("Working model": huge pages fall out of the page-table structure only via the `PS` bit) and `enhanced/transparent-huge-pages-latency.md` ("Separate three mechanisms"), alignment + pre-fault alone yields 4 KiB pages; 2 MiB dTLB entries require proven huge backing (`AnonHugePages` on the slab VMA in `/proc/<pid>/smaps`, corroborated by `thp_fault_alloc`) or hugetlb. The claim needs a proof step (PROPOSED E8) or restatement.
2. **F-03-11 + F-03-10 (AMEND/ADOPT):** OKF `enhanced/pipeline-lifecycle.md` ("Cancellation must reach every wait", "For the chosen ones") shows Sweet has all the machinery (Abort unwind, deadlines, bounded rings) but no exhaustive *wait-site completeness property* and no *oldest-item age* metric — the two artifacts that expose a wait with no cancellation route.
3. **F-03-03 + F-03-04 (AMEND/ADOPT):** OKF `concepts/grouped-memory-arenas-and-zii.md` ("Linear Memory Arenas: Mechanics…", "Designing Out Failure", ZII §4) and its playbook §4 checklist give two concrete `sweet-memory` gaps: no `mark()/restore()` scratchpad sub-arena API, and ZII (zero = invalid) is practiced ad hoc (`SlotHandle.generation == 0`, `TimerHandle(0)`) but never stated as an invariant or fuzz-tested.

---

## Findings table

| ID | OKF source(s) | Sweet target | Current coverage | Gap / contradiction | Proposed change | Evidence | Pri | Verdict |
|---|---|---|---|---|---|---|---|---|
| F-03-01 | `enhanced/generational-storage.md` ("Why an address-range check is insufficient", "Proposed stress cases") | `sweet-memory` INV/Req 8 | `SlotHandle` 32-bit gen + quarantine at `0xFFFFFFFF` (`design.md` SlotPool); `Reservation(arena_id, epoch)`; scheduler `TimerHandle` wrap `MAX -> 1` | No stated *wraparound budget*: reuse-rate × stale-retention never quantified; quarantine exposure not gauged | P2: generation-budget clause + `quarantined` gauge | primary | High | AMEND |
| F-03-02 | same ("A bounded pool needs an overload policy") | `sweet-memory` Req 6 | Shed/429 (Req 6.3), `-ENOBUFS` counted (Req 4.4), `ArenaError(.out_of_memory)` | Overload mode not declared per pool class; silent blocking possible on some rings | P12: declared overload mode (reject/shed/quarantine/degrade) per bounded structure | primary | Med | AMEND |
| F-03-03 | `concepts/grouped-memory-arenas-and-zii.md` §2 "Reclamation Mechanics: The Zero-Cost Free" (scratchpad sub-arenas) | `sweet-memory` Req 2 + design Arena API | Reset, cleanup handlers, blocks; no marker/restore | Scoped scratch (router match, SIMD decode temp) must either persist to request end or be re-allocated | P3: `mark()`/`restore(marker)` O(1) scoped scratch with `(arena_id, epoch)` validation | primary | High | AMEND |
| F-03-04 | same §3 "Designing Out Failure", §4 ZII; `playbooks/implementing-linear-arenas-and-zii.md` §4 checklist items 1–3 | `sweet-memory` Invariants + Properties | ZII practiced: gen 0 invalid, `TimerHandle(0)` NONE, `Waker(slot, gen)` | Not an invariant; no zero-state fuzz; failure-collapse boundary not documented (multi-block arena *can* fail mid-request) | P1: `INV-M9` ZII + `P-M13` zero-state test; document reserve-fail / interior-infallible split | primary | High | ADOPT |
| F-03-05 | `concepts/virtual-memory-paging-tlb.md` "Remaps and frees must invalidate *other CPUs*' entries"; "Choosing memory behavior" table row 2 | `sweet-memory` Non-Goals | Implicit: blocks return to pool, never OS (design reset path) | The shootdown rationale is unstated; a future "return idle pages to OS" idea would silently reintroduce IPI storms | P4: non-goal — no per-request `munmap`/`madvise DONTNEED`/`madvise FREE`; kernel unmap only at core teardown | primary | Med | ADOPT |
| F-03-06 | `enhanced/transparent-huge-pages-latency.md` "Separate three mechanisms", "What the counters do and do not say" | `sweet-memory/design.md` dTLB claim + Evidence | Claim: 2 MiB dTLB coverage from aligned+pre-faulted slabs; `.text.sweet.hot` uses `MADV_HUGEPAGE` + fallback metric | Claim lacks a provenance path; OKF: verify huge backing + `compact_stall` deltas before attributing | P5: PROPOSED E8 per-slab `smaps` `AnonHugePages` proof (optional best-effort boot `MADV_COLLAPSE` on 6.1+, re-measured), or restate as 4 KiB | primary | High | OPEN |
| F-03-07 | `concepts/heap-managers-allocators-internals.md` §2 "page pinhole trap", §4 "free() does not shrink RSS" | `sweet-memory` Pool stats / Req 6 | Out-of-band `UInt32` free stacks adopted (design BlockPool — same security story as jemalloc rtree, §5) | Quarantined/retiring slot pinhole (stuck slot pins capacity) has no gauge; RSS retention policy (pool never shrinks pre-teardown) not documented as deliberate | Fold into P2 gauge + one sentence in design budget section | primary | Med | AMEND |
| F-03-08 | `enhanced/deep-module-lifetimes.md` "Fakes need semantic contracts" | `sweet-plugins` PLG ID space | `UC-PLG-04` allows `allow_override` test doubles | No contract suite: a fake that never raises serialization conflicts / delivers exactly-once hides real bugs | P6: **PROPOSED PLG-11** semantic contract tests per sealed/port class | primary | High | AMEND |
| F-03-09 | same "Defaults can encode more than two states" | config/settings owner (C-A3/A4 referenced in `sweet-lifecycle`) | Cascade exists; sentinel semantics unspecified | One `None` cannot mean "inherit" vs "explicitly disable" | Tri-state rule text; owner TBD | primary | Low | OPEN |
| F-03-10 | `enhanced/pipeline-lifecycle.md` "Backpressure is a contract", "For the chosen ones" | `sweet-scheduler` Req 10, `sweet-tasks` metrics, `sweet-state` ST-06 | Depth counters, `enqueue_commit_lag_ms`, `wheel_depth`, overflow totals | No `*_oldest_age_ms`; saturation hides behind healthy-looking depth | P8: oldest-item age on every bounded queue + shutdown-drill assertion | primary | High | ADOPT |
| F-03-11 | same "Cancellation must reach every wait", "Proposed failure tests" | `sweet-scheduler` Properties; `sweet-tasks` Req 2.4; `sweet-state` ST-06 | Abort unwind (OUT-4), deadline tokens, lease lapse, mailbox Reject | No property enumerating *every* wait site and proving an Abort/deadline route | P7: **PROPOSED Property 11 (P-S11)** cancellation completeness | primary | High | AMEND |
| F-03-12 | `enhanced/memory-as-projections.md` "Write facts through a provenance pipeline" (only enhanced head; body quarantined) | `sweet-state` ST-08 (V2) | ST-08: fenced leases, `machine_digest`, `outbox_effects`, upcast migrator (`SW502`) | No snapshot integrity checksum; no explicit replay-twice / conflicting-version tests | P9: checksum + 3 proposed tests | synthesis | Low | AMEND |
| F-03-13 | `playbooks/implementing-memento-undo-redo.md` ("optimistic version checks", "effect ledger") | `sweet-state` ST-08; `operation-ir` OUT-6 | `restore_checked` ≡ fenced lease (ST-08); effect ledger ≡ idempotency/outbox + abort-preserving finalizers | Persistence integrity wording only | Fold into P9; cite alignment (no change) | secondary | Low | AMEND |
| F-03-14 | `concepts/day-of-week-algorithms-bitwise.md` "Choosing a weekday method", "Deep Internals" | `sweet-scheduler` Cron section | Vixie bitsets, field-jumping `next_fire` | Weekday-from-civil computation method unguided; double-modulo = 2 divisions per row/tick | P10: branchless Neri / Mersenne mul-shift guidance + benchmark gate | primary | Low | AMEND |
| F-03-15 | `playbooks/implementing-snapshotable-hash-table-cow.md` (cutoff boundary, COW, tombstones) | admin `/status` surfaces | Per-core state read cross-core is limited by INV-M1 | No consistent-snapshot protocol if `/status` ever needs point-in-time per-core dumps | Defer; technique noted (cutoff word + COW or seqlock) | secondary | Low | OPEN |
| F-03-16 | `enhanced/javascript-buffer-ownership.md` "Shared memory removes transfer, not coordination" (producer-dies-after-reservation) | `sweet-memory` P-M7; `sweet-tasks` Property 7 | Ring conservation `return_buf == has_buf`; PendingSlot release on timeout/reset | Missing fuzz: slot reserved, producer cancelled *before* publish | P11: reserved-never-published cancellation fuzz | primary | Med | ADOPT |
| F-03-17 | `enhanced/rust-cache-representation.md` "Measure `size_of` alongside allocator-reported bytes…" | `sweet-memory` Req 6 measurement | Budget formula exists (INV-M8) | Measurement discipline (struct size vs resident vs churn fragmentation) not written into E-series | One sentence in design budget/example section | primary | Low | AMEND |
| F-03-18 | `enhanced/rust-invariants.md` "Representation is more than size" | `operation-ir.md` §3.2 (`borrowed_span \| arena_owned \| heap_owned`) | Ownership mode hashed into `structural_digest` | No requirement that `borrowed_span` fields carry alignment + lifetime proof at freeze | Open: add freeze check or defer to S1/E2 | primary | Med | OPEN |
| F-03-19 | `enhanced/memory-interface.md` | — | n/a | DRAM hardware taxonomy (DDR5 on-die ECC, GDDR7 PAM3); front matter `stale_after: 2026-12-11` already past (today 2026-12-16) | REJECT (see quarantine) | primary | — | REJECT |
| F-03-20 | `concepts/heap-managers-allocators-internals.md` §4 jemalloc decay curves / background purge thread | — | Sweet never returns memory to OS per-request (deliberate, F-03-05) | Importing decay/purge machinery contradicts the pool-retention + budget model | REJECT as adoption target; evidence use only | primary | — | REJECT |

---

## Detailed proposals

Each is marked **PROPOSED**. Owning ID space noted; a later synthesis pass must reconcile numbering.

### P1 — ZII invariant + zero-state fuzz (F-03-04)

**Evidence (F):** OKF `concepts/grouped-memory-arenas-and-zii.md` §4 "ZII (Zero Is Initialization) vs. RAII": never define an enum where `0` is a dangerous/uninitialized sentinel; playbook §4 item 3 "ZII Invariant Audit". Sweet already practices this (`SlotPool` generation `0 == invalid`, `TimerHandle(0)` reserved, scheduler INV-S7 "non-zero generation handles") — but only scheduler states it.

**Proposed language:**

> **PROPOSED INV-M9 (zero-is-invalid / ZII):** every handle, slot index, generation, flag word, and enum discriminant owned by `Arena`, `BlockPool`, `SlotPool`, `PendingSlot`, and their consumers SHALL satisfy zero-is-initialization: an all-zero bit pattern denotes inactive, disarmed, or invalid and SHALL NEVER denote a live or dangerous state. (Owning space: `sweet-memory` `INV-M*`; reconcile with INV-M1..M8; scheduler INV-S7 and `Waker(slot, gen)` are conforming instances.)
>
> **PROPOSED P-M13 (zero-state safety, debug):** *For any* structure above bit-cleared to all zeros, every public operation (`alloc`/`resolve`/`acquire`/`release`/`reset`/`stop`) behaves as the empty/disarmed state or returns a typed error — zero panics, zero double-frees, zero aliasing. Validated by a memset-zero fuzz harness per structure.

**Insertion:** `.kiro/specs/sweet-memory/design.md` → "Invariants (normative)" after INV-M8; "Correctness Properties" after Property 12. **Tests:** zero-state fuzz per structure; cross-check against playbook checklist item 3.

### P2 — Generation-wrap budget + quarantine gauge (F-03-01, F-03-07)

**Evidence (F):** OKF `enhanced/generational-storage.md` "Why an address-range check is insufficient": generation "is part of the correctness argument"; "estimate the hottest slot's reuse rate and handle retention lifetime… Widening the generation or delaying reuse can make wraparound irrelevant within the deployment's lifetime." `concepts/heap-managers-allocators-internals.md` §2 page-pinhole: one stuck occupant pins its container forever. Sweet quarantines at `generation == 0xFFFFFFFF` (`sweet-memory/design.md` SlotPool.release) and wraps `TimerNode.gen` `MAX -> 1` (INV-S7) — quarantine converts wrap risk into *capacity leak*, which nothing currently counts.

**Proposed language:**

> **PROPOSED Requirement 6.8 (generation budget & quarantine exposure):** THE framework SHALL document, per pool class, the measured slot reuse rate and stale-handle retention horizon; generation width and quarantine thresholds SHALL keep handle wraparound impossible within the retention horizon (or terminate at the quarantine rule with a counted metric). THE framework SHALL expose `quarantined` count and quarantine age per pool alongside existing pool gauges (Req 6.4). A quarantine count that grows monotonically under steady load SHALL fail CI (new gate alongside R2 E1/E6). (Owning space: `sweet-memory` Requirement 6, after existing criteria 6.1–6.7.)

**Insertion:** `.kiro/specs/sweet-memory/requirements.md` → Requirement 6, new criterion 8; `design.md` SlotPool `stats()` bullet + Evidence standing gates. **Tests:** reuse-rate harness on hottest slot; steady-state quarantine-gauge convergence; extend OKF "Proposed stress cases" (hold stale handle while recycling; exhaust pool while paused).

### P3 — Arena `mark()` / `restore()` scoped scratch (F-03-03)

**Evidence (F):** OKF `concepts/grouped-memory-arenas-and-zii.md` §2 "Scratchpad Sub-Arenas": save watermark, restore on exit — stack-like allocation with heap-sized buffers. Sweet's Arena (`sweet-memory/design.md`) has reset/cleanup/blocks but no marker API; callers today either leak scratch to request end or re-alloc.

**Proposed language:**

> **PROPOSED Requirement 2.10 (scoped scratch):** THE Arena SHALL provide `mark() -> Marker` and `restore(marker) -> Bool` where `Marker` carries `(arena_id, epoch, block_idx, offset, cleanup_count, borrowers_at_mark)`. `restore` SHALL O(1) validate stamps (reject stale epoch, foreign arena, `Resetting`, invalid cursor order, or `borrowers != borrowers_at_mark`), run and pop any `Cleanup_Handler`s registered since `cleanup_count` in LIFO order (never leaving intrusive `CleanupNode`s inside rewound storage), compiler-fence volatile-zeroize any `@secret`-tainted bytes allocated above `(block_idx, offset)` (`INV-M7` / `P-M12`), poison the rewound range (`0xA5`) and advance a debug sub-epoch so post-`restore` stale views still fault under `P-M3`/`P-M9`, and then rewind `(current_block, offset)` while retaining already-acquired blocks on the arena (zero `BlockPool` churn). Intended users: route-match scratch, SIMD/JSON decode temporaries, error-report assembly. (Owning space: `sweet-memory` Requirement 2, after existing criteria 2.1–2.9; API lands in design.md Arena block.)

**Insertion:** `.kiro/specs/sweet-memory/requirements.md` → Requirement 2 new criterion 10; `design.md` Arena struct API list after `resolve`. **Tests:** mark/restore across block boundaries; restore-after-reset and live-borrower restore rejected; `@secret` scratch wiped on restore before next untainted alloc; cleanup registered inside scratch runs on restore before overwrite; P-M3/P-M4/P-M9 extended to restored regions.

### P4 — Hot-path zero address-space mutation (F-03-05)

**Evidence (F):** OKF `concepts/virtual-memory-paging-tlb.md` "Remaps and frees must invalidate *other CPUs*' entries… arena allocators that reuse mappings beat eager-returning ones"; "Returning memory hot-loop" decision row. Sweet already never unmaps per request — the rationale is simply not written down.

**Proposed language:**

> **PROPOSED Non-Goal 7:** kernel address-space mutation (`munmap`, `madvise(DONTNEED/FREE)`) on any request/task/timer hot path. Reclamation SHALL be in-pool reuse only; kernel unmap occurs at core teardown. Rationale: every unmap triggers cross-CPU TLB shootdown IPIs (OKF `virtual-memory-paging-tlb.md`); cost scales with thread count. (Owning space: `sweet-memory` Non-Goals list, after item 6.)

**Insertion:** `.kiro/specs/sweet-memory/design.md` → Non-Goals. **Test:** P-M5 allocation harness extended with a syscall counter asserting 0 unmap-class syscalls per one million requests.

### P5 — Slab dTLB backing proof (F-03-06, OPEN)

**Evidence (F):** OKF `enhanced/transparent-huge-pages-latency.md`: three mechanisms must be separated (fault-time alloc / khugepaged collapse / compaction); `compact_stall` is an event counter, not a duration; "A 2 MB page is just a larger 4 KB page" is explicitly corrected as needing proof via `thp_split_page` etc. `concepts/virtual-memory-paging-tlb.md`: huge pages exist only via early page-table termination (`PS` bit). Sweet `design.md` "NUMA First-Touch & dTLB Pre-Faulting" asserts 2 MiB dTLB coverage from aligned + pre-faulted anonymous memory — (I) pre-faulting materializes 4 KiB PTEs unless THP/hugetlb backs the range.

**Exact Sweet anchor (F):** the claim appears twice, verbatim in substance — `.kiro/specs/sweet-memory/design.md:109` ("gets 2 MiB dTLB coverage without runtime THP compaction stalls") and `.kiro/specs/sweet-memory/design.md:435` ("2 MiB dTLB coverage with zero runtime minor page faults or THP compaction stalls — without needing `libnuma`/`mbind`"). Note the careful word in both: pre-faulting *guarantees* zero minor faults; it does *not* by itself guarantee huge backing. The inference in this report is that coverage (2 MiB dTLB entries) is asserted where only fault-freedom is proven by construction.

**Counterexample to test against (I):** on a stock `always` THP host with `defrag=madvise`, an anonymous 2 MiB-aligned `mmap` then touched page-by-page will typically fault in 4 KiB pages (`thp_fault_fallback` increments) because fault-time huge allocation needs `MADV_HUGEPAGE` — alignment alone does not request it. E8 must therefore measure the slab VMA itself: `AnonHugePages` for the exact `[slab_start-slab_end)` VMA entry in `/proc/<pid>/smaps` (NOT `smaps_rollup`, which sums the whole process) sampled across warmup + load windows, with system-wide `/proc/vmstat` deltas (`thp_fault_alloc`, `thp_fault_fallback`, `thp_fault_fallback_charge`, `compact_stall`) and observed `enabled`/`defrag` policy strings as supporting evidence only — host counters or process-wide rollups alone can pass while the slabs use base pages. Acceptance: `sweet_slab_hugepage_active == 1` only if huge backing accounts for at least 90 percent of slab pages over the window with `compact_stall` delta zero; a single `smaps` snapshot is not acceptance evidence (counters over windows, not instants). Otherwise the design sentence must be restated as 4 KiB coverage (option (b)) or the boot-time attempt (option (a)) must land and re-prove backing first.

**Proposed language:**

> **PROPOSED Experiment E8 (slab backing honesty):** sample per-VMA `AnonHugePages` in `/proc/<pid>/smaps` for each worker's `Block_Pool` slab range across warmup + load windows alongside supporting `/proc/vmstat` deltas (`thp_fault_alloc`, `thp_fault_fallback`, `thp_fault_fallback_charge`, `compact_stall`); publish `sweet_slab_hugepage_active` (1 only if `AnonHugePages >= 90%` of slab bytes across the window with `compact_stall` delta zero). If unproven, either (a) at boot, after prefault, attempt `madvise(MADV_COLLAPSE)` (kernel 6.1+, within N1 constraints) and then re-measure observed per-VMA `AnonHugePages` — `MADV_COLLAPSE` is best-effort and `MADV_NOHUGEPAGE` does not preserve or guarantee huge backing, so no claim is made until backing is observed; or (b) restate the claim as 4 KiB dTLB coverage. THP policy for slabs SHALL be recorded explicitly (`enabled`/`defrag` observed, not assumed) per OKF "Read-first decision sequence". (Owning space: `sweet-memory` Evidence & Traceability standing gates; design.md dTLB paragraph amended accordingly.)

**Insertion:** `.kiro/specs/sweet-memory/design.md` → "Per-core pools, Detached-Arena Parking… NUMA First-Touch & dTLB Pre-Faulting" paragraph + Evidence standing gates. **Decision needed before wording is frozen** (see Open decisions #1).

### P6 — Semantic contract tests for test doubles (F-03-08)

**Evidence (F):** OKF `enhanced/deep-module-lifetimes.md` "Fakes need semantic contracts": a fake DB that never raises serialization conflicts lets transaction bugs pass; contract-test the semantics the module promises — cancellation, rollback, duplicate delivery, version conflicts, cleanup after partial iteration. Sweet `UC-PLG-04` (swap production plugin for a test double) exists with no semantic obligations.

**Proposed language:**

> **PROPOSED PLG-11 (test-double semantic contracts):** WHEN a provider is replaced via `allow_override` for testing, THE framework SHALL ship per-port contract suites covering the semantics the real provider promises: rollback on `Fail`/`Abort`, duplicate delivery under redelivery, lease lapse behavior, serialization/commit conflicts, and cleanup after partial iteration. A test double that cannot exhibit a promised semantics SHALL fail its contract suite (or declare reduced semantics explicitly in its manifest). (Owning space: `sweet-plugins` EARS list `PLG-01..PLG-10`; reconcile next free number.)

**Insertion:** `.kiro/specs/sweet-plugins/requirements.md` → §3 numbered list after `PLG-10`. **Tests:** the five contract suites run in CI against `InMemoryPgPlugin` and any shipped doubles.

### P7 — Cancellation completeness property (F-03-11)

**Evidence (F):** OKF `enhanced/pipeline-lifecycle.md` "Cancellation must reach every wait": cancelling a coordinator does not cancel a blocked put/read/send; "Proposed failure tests": fill each queue, cancel during a blocked put/get, kill one worker during shutdown. Sweet wait sites: wheel-armed deadlines, `enqueue_sync` waiter (`sweet-tasks` Req 2.4), state mailbox (ST-06), lease renewal (tasks), leadership TTL (scheduler INV-S6), `PendingSlot` park (Law L6).

**Proposed language:**

> **PROPOSED Property 11 — Cancellation completeness (P-S11):** *For any* wait site in the deferred-time, task, and state paths (timer-armed deadline, `enqueue_sync` waiter, mailbox enqueue, lease renewal wait, leadership freshness wait, `PendingSlot` park), injecting `Abort` (or the governing shutdown step) terminates the wait within its declared budget; no wait site lacks either a deadline or an `Abort` route. Validated by a wait-site registry (enumerated at freeze from `CanonicalOpIR` + consumer tables) with fault-injected `Abort` at each site under a watchdog; shutdown drills assert all waits drain before the owning budget expires. (Owning space: `sweet-scheduler` design.md Correctness Properties after Property 10; cross-refs `sweet-tasks` Req 2.4, `sweet-state` ST-06, `operation-ir` OUT-4.)

**Insertion:** `.kiro/specs/sweet-scheduler/design.md` → Correctness Properties; one-sentence cross-ref in `sweet-tasks/design.md` Properties. **Tests:** per-site Abort injection; randomized stage-delay shutdown (OKF "Proposed failure tests").

**Wait-site registry (P) — the enumeration the property quantifies over.** Each row names the current Sweet guard (F, from assigned specs) and the residual gap this theme found. The freeze-time registry should be generated from `CanonicalOpIR` consumer tables + these hand-audited sites, not maintained by memory:

| # | Wait site | Current guard (F) | Gap |
|---|---|---|---|
| W1 | Timer-armed deadline (scheduler wheel) | Deadline tokens; `Outcome::Abort` permit release (Property 10, `sweet-scheduler/design.md:293`) | Covered — conforming instance |
| W2 | `enqueue_sync()` waiter (tasks) | Receipt only after commit; suspends without busy-wait (`sweet-tasks/requirements.md:61`) | No stated Abort route if commit stalls — P7 target |
| W3 | State mailbox enqueue (ST-06) | Bounded, `OverflowPolicy::Reject`, non-reentrant drain (`sweet-state/requirements.md:78`) | Reject is a route; Abort-during-blocked-enqueue unstated — P7 target |
| W4 | Lease renewal wait (tasks/durable) | Fenced lease lapse semantics (ST-07/ST-08) | Renewal-blocking-vs-Abort unstated — P7 target |
| W5 | Leadership freshness wait (scheduler) | TTL + heartbeat-freshness guard (INV-S6) | Covered for loss; shutdown-drain budget unstated — P7 target |
| W6 | `PendingSlot` park (Law L6) | 256-byte cap, `SW210` cliff, reset-on-park (`sweet-memory/design.md:435` area) | Release-on-cancel exists (F-03-13 alignment); watchdog budget unstated — P7 target |
| W7 | Intent-ring / commit-batch backlog | Bounded rings, lag metric (`enqueue_commit_lag_ms`) | No Abort route stated for backlog producers — P7+P8 target |

Acceptance for P7: a test matrix with one cell per row (W1–W7) x {inject Abort, inject shutdown step, kill worker mid-wait}; every cell terminates within its declared budget under a watchdog; any cell without a deadline or Abort route fails freeze. This is the OKF pipeline "Proposed failure tests" applied row-by-row.

### P8 — Oldest-item age on every bounded queue (F-03-10)

**Evidence (F):** OKF `enhanced/pipeline-lifecycle.md` "For the chosen ones": "The most revealing metric is often 'time waiting for permission to continue'… Export queue depth, oldest-item age, cancellation count, dropped-item count, and shutdown duration." Sweet has depth/overflow counters (`enqueue_commit_lag_ms`, `misfires_total`, `sweet_state_mailbox_overflow_total`) but no age.

**Proposed language:**

> **PROPOSED metric clause (Req 10.3 / ST-06 / tasks NFP):** every bounded queue in the runtime (intent ring, commit-batcher backlog, state mailbox, `SchedulerCmd` ring, TX write queue) SHALL export `*_oldest_age_ms` (age of head item) beside its depth counter; a shutdown drill SHALL assert head age returns to 0 within the governing budget (`drain`/`services`). (Owning spaces: `sweet-scheduler` Requirement 10 after 10.2, `sweet-tasks` metrics/NFP, `sweet-state` ST-06 — three small criteria, same wording.)

**Insertion:** `.kiro/specs/sweet-scheduler/requirements.md` → Requirement 10 new criterion; `.kiro/specs/sweet-tasks/requirements.md` NFP/metrics section; `.kiro/specs/sweet-state/requirements.md` ST-06 bullet. **Test:** saturation + shutdown drill asserting age→0.

### P9 — Durable snapshot integrity + provenance tests (F-03-12, F-03-13)

**Evidence (F/I):** OKF `enhanced/memory-as-projections.md` "Write facts through a provenance pipeline": retain conflicts rather than silently replacing; append-only record + mutable view linked by identity; proposed tests — "replay an event twice", "write conflicting versions concurrently". OKF `playbooks/implementing-memento-undo-redo.md`: JSON persistence with schema version + checksum, no pickle; `restore_checked` rejects stale revision. Sweet ST-08 (V2) already has `schema_version`, fenced leases (`WHERE version = $expected AND lease_epoch = $lease`), `machine_digest` fail-closed (`SW502`), deterministic outbox keys — checksum and replay-twice tests are missing.

**Proposed language:**

> **PROPOSED ST-08 additions:** (a) persisted snapshot records SHALL carry an integrity checksum over canonical bytes; mismatch SHALL fail closed (`SW502`). (b) Property tests: each persisted event applied twice changes state exactly once (outbox-key idempotency); concurrent conflicting writes to one `workflow_id` — exactly one fenced winner; version bump without upcast migrator fails closed. (Owning space: `sweet-state` EARS list ST-08, V2.)

**Insertion:** `.kiro/specs/sweet-state/requirements.md` → ST-08 bullet list. Priority Low (V2-gated).

### P10 — Fast weekday computation in cron (F-03-14)

**Evidence (F):** OKF `concepts/day-of-week-algorithms-bitwise.md` "Choosing a weekday method": double-modulo = 2 hardware divisions; Neri unsigned reinterpretation = 1 division branchless-ish; Mersenne mul-shift = 0 divisions (needs benchmark proof). Sweet cron `next_fire` field-jumps civil dates (scheduler design Cron section) and must derive/compare weekdays.

**Proposed language:**

> **PROPOSED cron implementation guidance:** weekday-from-civil computation in `next_fire` SHALL use the branchless unsigned reinterpretation (Neri) or Mersenne multiply-shift; double-modulo SHALL NOT be used on the per-tick path. Method choice is benchmark-gated (E1-style) before freeze. (Owning space: `sweet-scheduler/design.md` Cron Expressions section — guidance text, not a new ID.)

**Insertion:** `.kiro/specs/sweet-scheduler/design.md` → "Cron Expressions (comptime where literal)". Priority Low.

### P11 — Reserved-never-published slot fuzz (F-03-16)

**Evidence (F):** OKF `enhanced/javascript-buffer-ownership.md` "Shared memory removes transfer, not coordination": "a producer dying after reservation must not leave the consumer waiting forever without a recovery policy" (proposed protocol requirement). Sweet P-M7 covers return/conservation; tasks Property 7 covers payload isolation — neither kills a producer *between reserve and publish*.

**Proposed language:**

> **PROPOSED P-M7b (reserved-never-published):** *For any* slot reserved in a provided-buffer ring, intent ring, mailbox, or completion slot where the producer is cancelled or crashes before publish, the consumer either observes the cancellation within its deadline or the slot is reclaimed exactly once at shutdown; zero permanently wedged slots across N randomized runs. (Owning space: `sweet-memory` Properties, adjacent to P-M7; mirrored in `sweet-tasks` Property 7 note.)

**Insertion:** `.kiro/specs/sweet-memory/design.md` → Correctness Properties after Property 7. **Test:** kill-producer fuzz between reserve and publish.

### P12 — Declared overload mode per bounded structure (F-03-02)

**Evidence (F):** OKF `enhanced/generational-storage.md` "A bounded pool needs an overload policy": "At capacity, a pool must reject, defer, evict, or degrade… Each has different semantics… Separate soft-budget objects from objects whose ownership is externally visible." Sweet has pieces (429 shed, ENOBUFS count, mailbox `OverflowPolicy::Reject`, misfire policies) but no uniform declaration.

**Proposed language:**

> **PROPOSED Requirement 6.9 (declared overload mode):** every bounded pool, ring, and queue SHALL declare its overload mode in configuration — `reject | shed | quarantine | degrade` — with one metric per mode; silent unbounded blocking at capacity SHALL NOT exist. Externally-visible ownership (payments, tasks) SHALL NOT default to `evict`. (Owning space: `sweet-memory` Requirement 6, after P2's proposed 6.8; consumers (tasks/state/scheduler) reference rather than redefine.)

**Insertion:** `.kiro/specs/sweet-memory/requirements.md` → Requirement 6 new criterion 9. **Test:** saturate each structure; assert declared mode fires and the mode counter increments.

### P13 — Retained-graph measurement discipline (F-03-17)

**Evidence (F):** OKF `enhanced/rust-cache-representation.md` "Measure `size_of` alongside allocator-reported bytes, resident working set, fragmentation after churn…". Sweet Req 6.2 formula counts declared capacities.

**Proposed language (guidance, no new ID):** E-series measurement for pools/caches SHALL report struct `size_of` × capacity, allocator-reported bytes, and post-churn fragmentation — not payload bytes alone. (Insertion: `sweet-memory/design.md` "Budget example" section, one sentence.)

---

## Rejection / quarantine list

1. **`enhanced/memory-interface.md` → REJECT (F-03-19).** DRAM hardware taxonomy (DDR5 on-die ECC vs end-to-end ECC, GDDR7 PAM3 controller contract) — no Sweet software surface consumes it; front matter `stale_after: 2026-12-11T08:52:56+00:00` (`memory-interface.md:17`) has passed as of 2026-12-16 per OKF's own metadata. Its one transferable heuristic ("error correction has a location — draw the path") is noted in the appendix only.
2. **jemalloc decay curves + background purge thread (`heap-managers-allocators-internals.md` §4) → REJECT as adoption target (F-03-20).** Sweet's pools deliberately retain memory to core teardown (F-03-05/P4) with a budget formula; importing `dirty_decay_ms`/`muzzy_decay_ms` + a purge thread would add a scheduler consumer, syscalls, and shootdowns to solve a problem Sweet's ledger already prices in. Evidence use only: it *explains why* `free()`-style shrink is not the model.
3. **`memory-as-projections.md` verbatim body (lines ~67–1576) → QUARANTINE.** LangGraph/Graphiti/agent-router material; `systems/research-and-corrections.md` even corrects a sibling claim ("The file `memory.md` concerns agent memory" → Systems performance). Only the enhanced head (§"Write facts through a provenance pipeline") is cited, and only for the transferable projection/provenance pattern (P9).
4. **OKF `okf:original` THP video summary inside `transparent-huge-pages-latency.md` → QUARANTINE as guidance.** OKF itself corrects it: "khugepaged competes with user threads for memory locks… is not a safe causal model"; "THP is enabled by default everywhere" — false; "defrag=never disables THP" — false. Use only the enhanced correction sections.
5. **Playbook code (Python/C++ in `implementing-snapshotable-hash-table-cow.md`, `implementing-memento-undo-redo.md`, `implementing-linear-arenas-and-zii.md`) → technique-only.** N1 forbids Python/C runtime; patterns (cutoff boundary, bounded history, checklist) are cited, code is not portable.
6. **`javascript-buffer-ownership.md` Node-specific slab/transfer behavior → principle-only.** Node worker/slab cloning is not a Sweet runtime fact; only the coordination obligations (publish atomic, generation per slot, producer-death recovery) transfer (P11).
7. **`generational-storage.md` "Query stamps" → QUARANTINE (no consumer).** No spatial-query feature in Sweet's assigned specs; revisit if an ECS-like or bulk-scan feature appears.

---

## Open decisions for the owner

1. **THP/dTLB claim (F-03-06 / P5):** fund E8 (per-VMA `/proc/<pid>/smaps` `AnonHugePages` + `/proc/vmstat` sampling + optional `MADV_COLLAPSE` boot experiment) or restate the design claim as 4 KiB coverage now? Kernel 6.1+ pin makes `MADV_COLLAPSE` in-scope, but it is best-effort and still unproven in-repo. Blocks freezing the "NUMA First-Touch & dTLB" paragraph.
2. **Tri-state config defaults (F-03-09):** which spec owns the inherit / explicit-off / value rule — `sweet-api-framework` settings cascade (C-A3/C-A4) or `sweet-plugins` `PluginManifest` config? Recommend settings cascade (applies beyond plugins), but that spec was not in this agent's assignment.
3. **Consistent snapshots for admin surfaces (F-03-15):** does `/status` (or future `sweet dump`) ever need a point-in-time consistent per-core dump? If yes, adopt the OKF cutoff+COW or seqlock pattern; if no, record a one-line non-goal. No current requirement demands it.
4. **`borrowed_span` representation contract (F-03-18):** add an `AppPlan.freeze()` check that `borrowed_span` schema fields declare alignment + owning-buffer lifetime, or defer to S1/E2 (origins experimental per `sweet-memory` R-M7)? Affects `operation-ir.md` §3.2 `structural_digest` contents — cross-agent coordination with theme 06 (data/wire) advised.

---

## Verification and traceability audit (added on owner check-in)

How each load-bearing Sweet claim in this report was verified (read-only greps over the assigned specs, 2026-12-16):

| Claim | Sweet anchor (F) | Status |
|---|---|---|
| 2 MiB dTLB coverage asserted twice | `sweet-memory/design.md:109`, `:435` | CONFIRMED — basis of F-03-06/P5 |
| Quarantine at max generation; gen 0 == invalid | `sweet-memory/design.md:221`, `:230` (`generation == 0xFFFFFFFF` → Retiring_Quarantine) | CONFIRMED — basis of F-03-01/P2 |
| ZII stated in scheduler only | INV-S7, `sweet-scheduler/design.md:231` (`TimerHandle(0)` reserved disarmed sentinel) | CONFIRMED — basis of F-03-04/P1 |
| `enqueue_sync` suspends, receipt after commit | `sweet-tasks/requirements.md:61` | CONFIRMED — row W2 |
| ST-06 mailbox bounded/reject | `sweet-state/requirements.md:78` (ST-06) | CONFIRMED — row W3 |
| ST-08 fenced durable (V2) | `sweet-state/requirements.md:80` (ST-08) | CONFIRMED — basis of F-03-12/P9 |
| Test-double swap path | `PLG-01..PLG-10` header `sweet-plugins/requirements.md:68`; UC-PLG-04 at `:59` | CONFIRMED — basis of F-03-08/P6 |
| Budget formula / INV-M8 | `sweet-memory/design.md:343` (INV-M8), `:289` (Budget example) | CONFIRMED — basis of F-03-17/P13 |
| Req 6 gauges exist | `sweet-memory/requirements.md:115` (Requirement 6) | CONFIRMED — P2/P12 extend, not duplicate |
| `borrowed_span` in digest | `sweet-api-framework/operation-ir.md:103` (`structural_digest`) | CONFIRMED — basis of F-03-18 (OPEN #4) |
| Scheduler Property 10 is last | `sweet-scheduler/design.md:293` (Property 10) | CONFIRMED — P7 lands as Property 11 |
| Memory P-M7 is Property 7 | `sweet-memory/design.md:385` (Property 7, P-M7) | CONFIRMED — P11 lands adjacent |
| `memory-interface.md` stale | OKF `enhanced/memory-interface.md:17` (`stale_after: 2026-12-11`) | CONFIRMED — basis of F-03-19 REJECT |

**Mojo 1.2 vocabulary check (F):** this file was scanned for removed/pre-1.2 vocabulary tokens (per BRIEF rule 5) — zero hits after fixes (power notation rewritten as words; forbidden tokens not enumerated here). Proposed snippets use `def`, `mut`, `Span`, `Array` only.

**PROPOSED API sketch for P3 (Mojo 1.2 shape, not normative code):**

```mojo
struct Marker:
    var arena_id: UInt64
    var epoch: UInt64
    var block_idx: UInt16
    var cleanups_at_mark: UInt16
    var offset: UInt32
    var borrowers_at_mark: UInt32

def mark(imm self) -> Marker: ...
def restore(mut self, m: Marker) -> Bool: ...  # False: stale epoch / foreign arena / Resetting / active borrowers
```

Acceptance for P3 tests: mark/restore across a block boundary reuses the same block (no `BlockPool.acquire` call — assert via the P-M5 block counter); restore with a pre-`reset()` marker or live borrower returns `False`; `@secret`-tainted bytes inside the restored region are volatile-zeroed before rewind; restored-region canaries (P-M4) and stale-view checks (P-M3/P-M9) still trip.

---

## Appendix — for the chosen ones

Non-obvious systems insights worth hiding in spec rationale (all cited):

1. **Alignment is not mapping (F-03-06).** A 2 MiB-*aligned*, pre-faulted anonymous mapping is 512 ordinary 4 KiB pages until the kernel proves otherwise. The `PS` bit (OKF `virtual-memory-paging-tlb.md`) is the only thing that terminates the walk early; per-VMA `AnonHugePages` in `/proc/<pid>/smaps` (paired with `/proc/vmstat` `thp_fault_alloc`/`compact_stall` deltas per OKF THP "Separate three mechanisms") is the proof. The insider move that aims for both "no compaction stalls" and "2 MiB dTLB": prefault at boot, attempt `madvise(MADV_COLLAPSE)` once (kernel 6.1+, synchronous at boot where latency is free), then *prove* backing by measuring the slab VMA itself — `MADV_COLLAPSE` is best-effort and `MADV_NOHUGEPAGE` neither preserves nor guarantees backing, so the claim stands only on observed per-slab `AnonHugePages`, with the honest fallback being a 4 KiB dTLB statement. That measurement step is what the current design sentence is missing.
2. **Generation width is a time budget, not a bit count (F-03-01).** Wrap risk = hottest-slot reuse rate × stale-handle retention (OKF generational-storage). Sweet's quarantine-at-`0xFFFFFFFF` rule quietly converts wrap risk into *capacity leak* — so the gauge (P2) is the real tripwire, not the width. And quarantine is the same shape as the page-pinhole trap (OKF heap-managers §2): one wedged slot is invisible until a pool of 64 dies by a thousand cuts.
3. **Out-of-band free lists cut both ways (F-03-07).** Sweet's `UInt32` index stacks are jemalloc-rtree-shaped security (payload overflow can't reach metadata) — but once metadata lives in *your* array, index forgery becomes the attack: every `push` bounds-check and every handle's generation check is load-bearing, not hygiene. `arena_id = (core_id << 48) | seq` is precisely the reservation-side forgery defense already in `INV-M5`; the pool side leans on generation equality alone.
4. **Muratori's failure collapse needs a pre-reserved watermark (F-03-04).** "Inner functions cannot fail to allocate" is true only *inside* a region whose acquisition already succeeded. Sweet's multi-block arena can still fail at block acquisition mid-request (`ArenaError(.out_of_memory)`), so the honest contract is two-tier: boundary `reserve` may `Fail`; interior bump/mark/restore is infallible. P3 (marker/restore) is what buys back most of the collapse benefit without lying about the block boundary.
5. **Oldest-age is the cancellation debugger (F-03-10/11).** Depth says "how much"; head age says "how stuck". A wait with no `Abort` route looks perfectly healthy on depth counters during a shutdown drill and only shows up as monotone oldest-age growth (OKF pipeline "time waiting for permission to continue"). If only one new metric lands from this theme, land P8 — it makes P7 failures visible in production, not just in fault injection.
6. **State rollback never retracts effects (F-03-13).** The memento effect ledger's rule — restore changes state, never retracts an email — is already encoded in Sweet as OUT-6 abort-preserving finalizers + idempotency gates. The hidden trap is the *double story*: scheduler coalesce and task retry both re-derive "this didn't happen" after it did. Deterministic occurrence keys `(namespace, job_id, scheduled_utc_ms)` and outbox keys are the ledger substitute; any new deferred-work feature must carry one or the other, or it silently regresses to at-least-once-with-amnesia.
