# Requirements Document: Sweet Memory

## Introduction

This document specifies the functional and non-functional requirements for sweet's memory ownership and allocation architecture. It defines one arena primitive instantiated at four allocation tiers (process-static, per-core pooled, connection-lifetime, request-lifetime), per-core Block/Slot pools, the ownership law (**allocation core == free core**), io_uring buffer lifetime rules, view discipline, and budget-based backpressure. The spec supersedes the scattered memory treatments in the master spec (Model 3, Req 7/9.6), the mojo-orm ArenaAllocator section, and the memory portions of the rough plans; those become pointers at the amendment pass (R2 §3.6).

The architecture targets a zero-allocation request hot path as an SLO, not a slogan: every hot-path allocation site draws from a budgeted pool or arena, framework reservations are derivable from configuration constants, and use-after-reset violations fail loudly in debug builds. All code vocabulary targets Mojo 1.3.0 stable (constitution Principle I; current pin `mojo = ">=1.3.0,<1.4.0"`, stable channel per DR-01, superseding the R10 §1 version).

**Source precedence:** this document is the house-format encoding of `docs/research/02-memory-architecture.md` §3 (R2), approved for merge by R10 §3.0 item N1 / decision DR-07. Source requirement and invariant IDs (INV-M1..M8, P-M1..P-M8) are preserved for traceability.

## Glossary

- **Tier**: one of the four permitted allocation lifetimes: process-static, per-core pooled, connection-lifetime, request-lifetime
- **Block**: fixed-size chunk of memory (default 64 KiB, 64-byte base-aligned, ending with a 64-byte zeroed `SIMD_Tail_Pad`) acquired from a Block_Pool
- **Block_Pool**: per-core free-list pool of Blocks backed by an out-of-band `UInt32` index stack over a worker-prefaulted contiguous slab flanked by `PROT_NONE` guard pages (Bonwick/mimalloc object-caching precedent)
- **Arena**: block-list bump allocator over Blocks with lazy base-block acquisition, pre-cleanup epoch fencing, and bounded reset
- **Request_Arena**: arena instance at request lifetime; pinned across active on-core pipeline stages and reset immediately at completion or before any `Pending_Slot` async I/O park
- **Connection_Arena**: arena instance at connection lifetime; retained through outstanding connection I/O across request boundaries and shrunk to zero Blocks when idle-drained
- **Reservation**: pointer-free, value-typed allocation ticket `(block_idx, start, end, epoch, arena_id)` returned by arena reservation and validated before materializing any span
- **Slot_Pool**: per-core out-of-band `UInt32` free-list pool of fixed-size, generation-stamped (`UInt32`, `0` invalid) objects (Connection structs, `Pending_Slot`s, ring slots, header buffers)
- **Pending_Slot**: fixed 256-byte `ParkSafe` continuation slot (`SW106`/`SW210`) holding surviving owned state across async I/O waits after `Request_Arena` resets (Law L6)
- **Retiring_Quarantine**: off-free-list holding state for any pooled slot or Block while `inflight_sqes > 0`, `pending_zc_notifs > 0`, or generation wraparound is unsafe (`INV-M4`)
- **Secret_Taint**: per-arena/per-slab high-water watermark (`secret_dirty_end`) set whenever `@secret` / `SecretBytes` or credential bytes enter storage, triggering a compiler-fenced volatile wipe before reuse
- **SIMD_Tail_Pad**: mandatory 64-byte zeroed trailing pad reserved at the end of every readable Block and receive slab so 32/64-byte vectorized loads never overread into adjacent memory or fault on a guard page
- **Ring_Buffer**: fixed-slot ring (log slots, span slots, io_uring provided buffers) whose slots are pre-allocated and reused
- **Cleanup_Handler**: registered infallible callback run at arena reset (nginx `ngx_pool_cleanup_add` precedent); handlers cannot raise or re-enter the resetting arena
- **Epoch**: per-arena 64-bit monotonic generation counter (`1..UInt64.MAX`) incremented before cleanup at every reset; paired with `arena_id = (core_id << 48) | seq` on every `Reservation` and view
- **Canary**: magic word written after each allocation (within checked capacity) in debug builds, verified at reset (ASAN redzone / slab-poisoning precedent)
- **Foreign_Box**: optional wrapper whose `deinit` returns a value to its home core for destruction (Seastar `foreign_ptr` semantics; V1 optional, default unused)
- **Budget**: declared per-core memory accounting with a separately measured RSS envelope
- **Provided_Buffer_Ring**: kernel-managed io_uring buffer ring (kernel ≥ 5.19) used for receive-side buffering under a strict `return_buf == has_buf` conservation ledger
- **SQE / CQE**: io_uring submission queue event / completion queue event (including two-phase `IORING_CQE_F_NOTIF` zero-copy completion notifications)

## Requirements

### Requirement 1: Allocation Tiers and Owners

**User Story:** As a framework developer, I want exactly four allocation tiers with named owners, so that every byte on the hot path has a defined lifetime and a single reclamation path.

**Source:** R2 §3.1 Requirement 1.

#### Acceptance Criteria

1. THE framework SHALL provide exactly four allocation tiers: process-static, per-core pooled, connection-lifetime, and request-lifetime
2. THE four tiers SHALL be the only permitted allocation sites on the request hot path; any other heap allocation in framework code SHALL be counted and reported
3. WHEN a request completes, fails, or is cancelled, THE Request_Arena SHALL be reset by the reactor's request runner — the single owner of that arena — via one shared completion path
4. After connection close and retirement of all operations using its storage, THE Connection_Arena SHALL be reset and its Blocks SHALL return to the owning core's Block_Pool
5. THE framework SHALL NOT permit a request arena to be reset by any component other than its registered owner (INV-M2)
6. Because [Mojo lifetimes](https://mojolang.org/docs/manual/values/) extend through the last use, including uses through live references, but can end before scope exit, THE request runner SHALL explicitly pin `Request_Arena` and receive-slab leases across extraction, handler execution, and serialization, and SHALL detach `ParkSafe` state (`<= 256 B`, `SW106`) into a `Pending_Slot` and reset `Request_Arena` immediately before any async I/O wait (Law L6, INV-M2, INV-M5)
7. `Request_Arena` and `Connection_Arena` SHALL initialize with zero backing Blocks (acquiring Block 0 lazily on first allocation so stack-only `GET`/auth-reject/error paths consume zero Blocks), and `Connection_Arena` SHALL release all retained Blocks to `Block_Pool` when an idle keep-alive connection has zero unread bytes, zero active borrows, and zero in-flight kernel operations (INV-M6)

### Requirement 2: Arena Primitive

**User Story:** As a framework developer, I want one block-list arena primitive with bounded reset and typed allocation, so that request-scoped memory is bounded, fast, and reclaimed wholesale without per-object frees.

**Source:** R2 §3.1 Requirement 2 (supersedes master-spec Model 3 and mojo-orm ArenaAllocator).

#### Acceptance Criteria

1. THE Arena SHALL be a block-list allocator: aligned bump allocation within Blocks, acquiring new Blocks from the owning core's Block_Pool when the current Block is exhausted
2. THE Arena SHALL serve type-aligned `alloc(Layout)` / `reserve` requests with alignment defaulting to `align_of[T]()`. Reject negative counts, zero strides, non-power-of-two alignments, or `alignment > BLOCK_BASE_ALIGNMENT` (`64 B`) with `ArenaError(.invalid_layout)`; handle zero-count (`count == 0`) requests deterministically without consuming capacity or dereferencing null; and check unsigned multiplication overflow, alignment padding, debug canary trailer (`8 B` in debug builds), and trailing `64 B` `SIMD_Tail_Pad` against usable Block capacity BEFORE advancing the cursor
3. WHEN an allocation exceeds the remaining Block space, THE Arena SHALL open a new Block only within budget. Reject requests too large for a contiguous Block's usable payload capacity before consuming any capacity
4. WHEN the arena's Block budget is exhausted, THE Request_Arena SHALL return `ArenaError(.out_of_memory)` as a `Result` — not a raise — and the request SHALL map it to 413/500 per the master spec's exhaustion rules
5. WHEN the arena is reset, THE Arena SHALL first verify `borrowers == 0` (faulting in debug / refusing and quarantining in release if nonzero), latch `Resetting` state, and advance `epoch` (`UInt64`, saturating/quarantining at `UInt64.MAX`) *before* (a) running registered Cleanup_Handlers in reverse registration order (rejecting any re-entrant `alloc`, `on_reset`, or `reset`), (b) volatile-wiping `[0 .. secret_dirty_end)` if `Secret_Taint` is set, (c) releasing surplus Blocks to the Block_Pool, and (d) resetting the retained Block offset to its cache-color start; single-Block untainted rewind with no cleanups SHALL complete in O(1)
6. THE Arena SHALL NOT run destructors of arena-stored values at reset; WHEN a stored type owns resources outside the arena, THE allocation site SHALL register a Cleanup_Handler at allocation time via `on_reset(...) -> Result[None, ArenaError]` (nginx precedent)
7. Release reset cost SHALL be O(1 + registered cleanups + returned Blocks + tainted secret bytes). Both `max_blocks` and `max_cleanups` SHALL be bounded inline or arena-intrusive with zero heap-growing dynamic arrays (INV-M6). Debug scans additionally scale with checked allocations and poisoned bytes
8. THE Arena SHALL be `not Copyable` and the owner SHALL guard against duplicate reset for a given generation. Claim compile-time enforcement only where a negative compilation fixture proves it
9. EVERY Arena instance SHALL be stamped at creation with a non-zero 64-bit `arena_id = (UInt64(core_id) << 48) | monotonic_seq` never reused across live or retired arenas on that core, and EVERY `Reservation` SHALL carry `(block_idx, start, end, epoch, arena_id)` so cross-arena and cross-core spoofing or aliasing is rejected in O(1) (P-M10)

### Requirement 3: Per-Core Pools and the Ownership Law

**User Story:** As a framework developer, I want per-core pools and a single ownership law — allocation core == free core — so that the entire cross-core-free problem class is eliminated by construction.

**Source:** R2 §3.1 Requirement 3 (Seastar law; supersedes the blitz "SMP Destructor" — D8).

#### Acceptance Criteria

1. THE framework SHALL maintain per-core Block_Pools and Slot_Pools, allocated from a per-core memory reservation at startup
2. Memory from a per-core pool SHALL be freed on the core that allocated it; THE framework SHALL NOT free pooled memory on a foreign core (INV-M1, INV-M3)
3. WHEN data crosses cores, it SHALL be transferred as an owned value or copied into receiver-owned storage; no pointer into sender-owned pools SHALL cross a core boundary
4. WHEN a component must destroy a value on its home core, THE framework MAY provide Foreign_Box whose `deinit` enqueues the owned pointer onto the home core's return ring; V1 default SHALL be unused (transfer owned values or copy bytes instead)
5. 64-byte alignment SHALL be mandatory only for per-core pool/ring/metric hot fields (heads, tails, counters), `HotConnMeta`, and Block base addresses; THE framework SHALL NOT 64-byte-align individual request allocations, and Block start offsets SHALL apply a deterministic 64-byte L1d cache-set color offset `((block_idx & 7) * 64)` to prevent set-0 conflict-miss storms across concurrent arenas
6. Each worker thread SHALL `mmap` (2 MiB-aligned) and physically pre-fault its own per-core slab reservation *after* `sched_setaffinity` pins the worker to its target CPU core, flanked on both ends by `PROT_NONE` guard pages. Budget for 4 KiB pages on the reference host. Verify actual placement, backing and fault rates.
7. `Block_Pool` and `Slot_Pool` free lists SHALL be stored out-of-band as dense `UInt32` index stacks — NEVER as raw intrusive `next` pointers inside reusable payload memory — so buffer overflows or stale writes cannot corrupt allocator control flow or forge arbitrary pointers

### Requirement 4: Reactor Buffer Lifetimes

**User Story:** As a framework developer, I want explicit, application-controlled kernel-buffer lifetimes, so that the kernel never writes into or DMA-reads from freed or reused memory under load (the io_uring and `SEND_ZC` memory lifetime traps).

**Source:** R2 §3.1 Requirement 4; R2 §2.3 hop table; INV-M4. Consolidates reactor INV-R1 for buffer lifetime.

#### Acceptance Criteria

1. The optional direct Mojo io_uring adapter SHALL use Provided_Buffer_Rings when supported for receive-side buffering; ring buffers SHALL be allocated at ring creation and SHALL NOT be freed while the ring exists
2. WHEN a CQE consumes a provided buffer (`IORING_CQE_F_BUFFER`), a sans-I/O conservation ledger (`return_buf == has_buf`) SHALL govern every completion arm — including error, cancelled, and stale-generation CQEs — retaining the buffer only while live borrowers or unread pipelined bytes exist and returning it to the ring exactly once so leaked buffers never cause `-ENOBUFS` wedges
3. WHEN an SQE references an application buffer, THE buffer SHALL be allocated from the Connection_Arena or a pool — never the Request_Arena — and SHALL track both `inflight_sqes` and `pending_zc_notifs`. For `IORING_OP_SEND_ZC` / `SENDMSG_ZC`, THE buffer SHALL NOT be retired on the primary bytes-sent CQE (`IORING_CQE_F_MORE`) and SHALL remain pinned until the kernel's `IORING_CQE_F_NOTIF` DMA-unmap notification CQE arrives (`inflight_sqes == 0 and pending_zc_notifs == 0`, INV-M4, P-M11)
4. WHEN the buffer ring is exhausted, THE reactor SHALL count the `-ENOBUFS` completion and apply the admission policy of Requirement 6 — THE reactor SHALL NOT silently retry
5. Each operation SHALL retain storage in `Retiring_Quarantine` (off the pool free list) through its terminal completion and all required `IORING_CQE_F_NOTIF` release notifications; an acknowledgement of a separate `IORING_OP_ASYNC_CANCEL` SQE NEVER releases the target operation's buffer. Every pooled reactor handle and 64-bit `io_uring` `user_data` (`(op:8b | gen:32b | slab_idx:24b)`) SHALL carry a non-zero **32-bit** `UInt32` generation (`0` reserved as invalid, eliminating the 655 ms 16-bit LIFO ABA wraparound at 100k req/s) checked in every build, and slots reaching `0xFFFFFFFF` SHALL quarantine before wrap if any reference remains in flight (P-M7, P-M11)
6. The baseline Mojo epoll reactor SHALL read directly into bounded worker-owned receive slots (ending with a 64-byte zeroed `SIMD_Tail_Pad`). Retain unread suffixes and live borrows. Advance cursors only by bytes actually transferred. Keep unsent bytes across short writes and ignore readiness for recycled generations.

### Requirement 5: View Discipline

**User Story:** As a framework developer, I want views (`Span`, `StringSpan`) that provably never outlive their buffers or alias across arenas, so that use-after-reset and confused-deputy bugs cannot silently corrupt memory.

**Source:** R2 §3.1 Requirement 5; R2 §2.6; INV-M5.

#### Acceptance Criteria

1. Views into arena or ring memory (`ArenaSpan`, `Span`, `StringSpan`) SHALL be produced only by named APIs from validated `Reservation` tickets carrying `(block_idx, start, end, epoch, arena_id)` — never constructed by passing caller-supplied raw `Pointer[T]` addresses
2. WHEN a tier boundary or async suspension point is crossed (retain past request end, park into `Pending_Slot`, retain past cursor close, write to log/wide-event rings, or cross a core), variable-size data SHALL be copied into destination-owned budgeted storage; every `Pending_Slot` continuation SHALL satisfy `ParkSafe` (`SW106`: zero `Span`, `StringSpan`, `Pointer`, `Reservation`, or `RequestView` fields)
3. WHEN a view's `(arena_id, epoch)` mismatches the target arena's `(arena_id, epoch)` or the arena is in `Resetting` state in a debug build, THE view API SHALL fault deterministically on access (P-M3, P-M10)
4. THE spec SHALL make only runtime guarantees for `Pointer`-rooted views; defer dependence on experimental interior origins until [S1](../sweet-api-framework/mojo-stability.md) clears them. E2 records observations only
5. THE framework SHALL NOT expose raw arena pointers as public view types, and every readable Block and receive slab SHALL maintain a 64-byte zeroed `SIMD_Tail_Pad` past usable payload bytes so 32/64-byte SIMD framing and JSON scanners never read past slab bounds

### Requirement 6: Backpressure and Budgeting

**User Story:** As an operator, I want worst-case memory to be a function of configuration, so that capacity planning is arithmetic and overload degrades by shedding instead of thrashing.

**Source:** R2 §3.1 Requirement 6; R2 §2.7 budget equation; INV-M8.

#### Acceptance Criteria

1. THE framework SHALL cap simultaneous connections per core (default 512, nginx precedent) and requests in flight per core; both SHALL be configuration with declared defaults
2. THE framework SHALL budget disjoint reservations as `process_fixed + sum_per_worker(connection_slots + pending_slots + budgeted_park_blocks + ring_bytes + pool_bytes + independent_request_bytes + worker_fixed)`. Include stacks, out-of-band free-list arrays, forensic slab headers, alignment/tail padding, and external allocations in the ledger. Set independent request bytes to zero when funded by the counted pool. Enforce `live + promised + retiring <= usable` and fail startup before binding any socket if overcommitted
3. WHEN a soft watermark is exceeded, THE framework SHALL shed load (429/503) using pre-baked `.rodata` responses (0 allocations) with a counter; WHEN a hard limit prevents safe progress, THE framework SHALL close the connection
4. THE framework SHALL expose pool/arena gauges (utilization, retiring-quarantine count, high-water marks, pool hit rate, ENOBUFS count, shed counters) per the observability spec's M5 gauge set
5. FOR ALL allocation sites on the hot path, a budgeted pool or arena SHALL exist (INV-M6); an unaccounted allocation site is a spec violation
6. WHEN the arena cap is breached mid-request, THE framework SHALL map the error to 413/500, reset via the shared path after all borrowers retire, and count the event
7. Parked continuations exceeding 256 bytes SHALL fail `AppPlan.freeze()` (`SW210`) unless explicitly declared as `BudgetedPark(blocks: UInt8)` and pre-charged in the boot ledger; silent runtime overflow from `Pending_Slot` into 64 KiB `Block_Pool` blocks is forbidden (INV-M8)

### Requirement 7: Long-Lived Caches

**User Story:** As a framework developer, I want long-lived caches on per-core slot pools with explicit eviction, so that caches never compact, relocate objects, or pay background CPU (LSA is a non-goal).

**Source:** R2 §3.1 Requirement 7; R2 §2.5 (LSA verdict D7); DR-28 revisit trigger.

#### Acceptance Criteria

1. Long-lived caches SHALL use per-core Slot_Pools with explicit capacity and eviction; THE framework SHALL NOT compact or relocate cached objects
2. THE Log-Structured Allocator (LSA) SHALL be a non-goal; re-evaluation trigger: an in-memory cache component whose working set exceeds 25% of the memory reservation [est.] (DR-28)
3. Cache values handed to requests SHALL be either immutable-and-shared-by-epoch or copied into the Request_Arena
4. THE framework SHALL NOT return cache-slot pointers across cores; cross-core cache reads follow the Requirement 3 ownership law

### Requirement 8: Debug Instrumentation and Honest Guarantees

**User Story:** As a framework developer, I want use-after-reset and overflow violations to fail deterministically in test builds, so that memory bugs surface as reproducible faults instead of silent corruption.

**Source:** R2 §2.6 (defense-in-depth table), R2 §3.1 Requirement 5 criterion 3, P-M3/P-M4, R-M7 honesty rule. **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28 — criteria 6–8 extend the R2 §2.6 debug epoch/canary rules with slotmap-style generation stamps.

#### Acceptance Criteria

1. WHEN debug checks are enabled, THE Arena SHALL poison reset memory (fill 0xA5), validate per-allocation canaries at reset, and verify view epochs
2. WHEN release checks are enabled, THE Arena SHALL retain checked allocation arithmetic and bounds checks; debug instrumentation SHALL compile to zero cost in release builds
3. WHEN canary corruption is detected between adjacent allocations at reset, THE Arena SHALL report the fault with both allocation sites
4. WHEN debug leak-check runs at connection close, THE pool high-water mark SHALL be compared against its steady-state value to detect handler leaks (P-M1)
5. THE spec's guarantee table SHALL distinguish compile-time-detected misuse from runtime-detected misuse per Experiment E2 results; claims not proven on the locked compiler SHALL be labeled version-dependent
6. Arena-backed views SHALL carry generation stamps `(arena_id, epoch)` validated on use in debug builds (slotmap generational-handle pattern) **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28
7. Debug view stamp validation (distinct from mandatory asynchronous delivery generations) SHALL be compiled out / branchless in release builds (zero overhead) **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28
8. IF a stale view is used after reset THEN debug builds SHALL fail deterministically with an actionable diagnostic naming the arena and the view's epoch vs the arena's current epoch **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28

### Requirement 9: Secret Zeroization and Forensic Slab Hygiene

**User Story:** As a security engineer, I want secret credentials in reused arenas, receive slabs, and continuation slots wiped before reuse without taxing untainted requests, so that cross-tenant uninitialized-read leaks and unredacted crash dumps cannot occur.

**Source:** Cross-spec alignment with `sweet-auth` (`INV-AUTH-4`), `sweet-api-framework/operation-ir.md` (`@secret` taint), and `sweet-debugging` (`SWBK`/`SWAR`/`SWPD` tagged forensics).

#### Acceptance Criteria

1. WHEN an `Arena` or receive slab stores `@secret`-tagged fields, `SecretBytes`, or credential headers (`Authorization`, `Cookie`), THE owner SHALL advance a high-water `secret_dirty_end` offset (`Secret_Taint`) and execute a compiler-fenced volatile zeroize (`[0 .. secret_dirty_end)`) BEFORE releasing Blocks to `Block_Pool`, rewinding `offset`, or returning the receive slab to its ring/pool; untainted `Arena` resets (`secret_dirty_end == 0`) SHALL pay only a single branch check (`O(1)`, ~0.3 ns [est.]) (INV-M7, P-M12)
2. WHEN a `Pending_Slot` containing `@secret` fields is released on any exit path (`Ok`, `Fail`, `Abort`, timeout, peer reset, or drain), `release()` SHALL execute a compiler-fenced volatile wipe over its secret regions before returning the slot to `Slot_Pool` (P-M12)
3. Long-lived cryptographic key pages (process-static / `sweet-auth` key rings) SHALL apply `madvise(MADV_DONTDUMP)` where supported by the OS, and live/core diagnostic readers (`sweet dump`) SHALL validate 4-byte ASCII forensic tags (`SWBK`, `SWAR`, `SWPD`, `SWCN`) and unconditionally redact `@secret`-tainted regions rather than emitting raw slab bytes

## Non-Functional Requirements

### Performance

1. THE Arena SHALL serve a bump allocation in 2–5 ns [est., R2 §1.2]
2. THE single-Block untainted arena reset SHALL complete in ~10 ns [est., R2 §1.2: pre-cleanup epoch store + taint/handler check + offset store]
3. THE Block return to pool SHALL complete in 20–50 ns [est., steady state]
4. THE hot-path allocation budget SHALL be 0 heap allocations for requests that fit the arena (target case; 0 Blocks acquired for stack-only `GET`/reject paths via lazy Block 0) and ≤ 2 amortized (block acquisition) worst case
5. FOR ALL reference-workload requests that fit the arena, the allocation-counting harness (R2 E1) SHALL measure 0 heap allocations (P-M5)

### Scalability

1. THE memory design SHALL scale linearly with core count via per-core pools first-touched on each pinned worker thread (no shared allocator state, zero cross-socket first-touch page placement)
2. The total reservation SHALL count shared memory once and include all per-worker reservations. Compare actual RSS against that ledger under load

### Reliability and Security

1. THE completion path (success, error, cancel) SHALL reclaim and zeroize `@secret`-tainted request-tier memory identically (INV-M7, P-M12)
2. WHEN any kernel-buffer, cross-arena spoofing, or `SEND_ZC` two-phase notification discipline rule is violated, THE violation SHALL be rejected or fault deterministically (P-M3/P-M4/P-M7/P-M10/P-M11)
3. THE ownership law SHALL be auditable: a standing cross-core-free audit (R2 E6, perf/eBPF based) SHALL report zero cross-core frees on the full test suite and load

### Compatibility

1. THE implementation SHALL compile with Mojo 1.3.0 stable under the current pin `>=1.3.0,<1.4.0` (stable channel per DR-01, constitution Principle I: `def`, `(imm)/mut/var/out/deinit/ref`, `Pointer`, `StringSpan`, `alloc(Layout)`, `Array`, `length`)
2. Follow the [server feature matrix](../sweet-server/design.md#42-accept-strategies). Probe provided buffer rings and multishot receive separately. Before accepting work, select epoll in automatic mode or reject a required unsupported combination. Keep the same buffer-retirement guarantees on every backend.
3. THE arena implementation SHALL wrap `std.memory` behind a single import point (`sweet.memory`) so pin bumps are one-file reviews (R2 R-M6)

### Maintainability

1. THE allocation-counting harness (R2 E1) SHALL be a committed, standing CI gate for P-M5
2. THE cross-core-free audit (R2 E6) SHALL be a committed, standing regression gate for INV-M3
3. THE arena misuse probe (R2 E2) results SHALL be recorded in this spec's honest-guarantee table and revisited at every pin bump

### Lifetime and capacity safeguards (Requirements 3–6)

1. Apply the [zero-copy boundary matrix](design.md#zero-copy-boundary-matrix) across every protocol. Before submission reserve retained storage against both connection and worker byte caps derived from the boot pool ledger, locked-memory and socket metadata limits. If either reservation fails, use bounded copying, pause or shed per pool policy. Refund only on definitive release, including after cancel or close. Never count a send return, CQE or release as peer receipt.
2. Per worker report submitted calls and bytes, notified bytes, copied and unknown outcomes, pinned bytes, notification backlog and oldest age. Count stuck notifications as potential leaks, stop new pins and retain quarantine until safe retirement.
3. For each reusable handle document usable generations, maximum same-slot recycle rate, maximum stale-reference lifetime and reuse fence. Reserve zero for invalid internal handles and inactive leases. Reject all-zero inputs before indexing or freeing. Wire ID zero follows its protocol. Before wrap quarantine until every reference including queued work is fenced, otherwise retire permanently and count capacity loss.
4. Each bounded pool SHALL declare its full behavior at freeze (fail, shed, pause with deadline or explicitly budgeted spill), recovery watermark, owner and counter. Count quarantined slots and bytes by reason, oldest age, reserved, committed and resident bytes per worker. Keep free pages within the boot reservation for reuse until teardown. Per-request return to the OS is a non-goal. At sustained RSS pressure reduce admission and report the cause.
5. Scoped scratch MAY use O(1) mark/restore within one block. Bind a LIFO mark to owner, arena, epoch, block and cursor. Reject cross-block growth, new cleanup obligations, secret writes, double restore and escaping borrows. Invalidate rewound views independently of earlier live views. Reset invalidates every mark. Use ordinary arena cleanup for general allocations.
6. At freeze require a lifetime, alignment and bounds proof or checked decoding plan for each borrowed field. Before view creation check the backing lease, actual address alignment and offset ≤ verified length, size ≤ length − offset including checked element multiplication. Copy unaligned values into aligned storage or reject. Debug access after release or restore SHALL fail even after address reuse.
7. Map only immutable, size-verified sources through a lease covering every reader. Prohibit in-place truncation or overwrite (including private mappings, which can fault with SIGBUS). Account for page tables, VMA limits and splits, and unmap shootdowns. Mapping, cache hints and initial page population do not establish residency or serving readiness.

## Architectural review

### Borrowed views (Requirements 2, 5, 9)

- **Identity** — A view names bytes within one arena and epoch. An address can recur across requests.
- **Authority** — Check provenance, epoch and bounds before access. Reset invalidates all old views.
- **Ownership** — The request owns arena bytes. A delayed consumer takes an owned copy before reset.
- **Lifetime** — Finish borrowers or copy out before reset. Wipe secret storage before reuse on every exit.
- **Evidence (hypothetical counterexample)** — After timeout and address reuse, a delayed view reads the next request's header.

### Reactor storage (Requirement 4.2–4.6)

- **Identity** — The operation, slab index and generation identify a submission across cancellation.
- **Authority** — Reject stale completions for application dispatch while still accounting for each consumed buffer.
- **Ownership** — The reactor returns a provided buffer exactly once after borrowers and unread bytes clear. The connection or pool backs submitted sends.
- **Lifetime** — Keep cancelled storage quarantined through terminal completion and every required notification. Both in-flight and pending notification counts must reach zero.
- **Evidence (hypothetical counterexample)** — A cancel acknowledgement puts a send buffer back on the free list while its DMA notification is pending.
