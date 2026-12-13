# Requirements Document: Sweet Memory

## Introduction

This document specifies the functional and non-functional requirements for sweet's memory ownership and allocation architecture. It defines one arena primitive instantiated at four allocation tiers (process-static, per-core pooled, connection-lifetime, request-lifetime), per-core Block/Slot pools, the ownership law (**allocation core == free core**), io_uring buffer lifetime rules, view discipline, and budget-based backpressure. The spec supersedes the scattered memory treatments in the master spec (Model 3, Req 7/9.6), the mojo-orm ArenaAllocator section, and the memory portions of the rough plans; those become pointers at the amendment pass (R2 §3.6).

The architecture targets a zero-allocation request hot path as an SLO, not a slogan: every hot-path allocation site draws from a budgeted pool or arena, framework reservations are derivable from configuration constants, and use-after-reset violations fail loudly in debug builds. All code vocabulary targets Mojo 1.2.0 stable (constitution Principle I; ratified pin `mojo = ">=1.2.0,<1.3.0"`, DR-01, applied on disk per R10 §1).

**Source precedence:** this document is the house-format encoding of `docs/research/02-memory-architecture.md` §3 (R2), approved for merge by R10 §3.0 item N1 / decision DR-07. Source requirement and invariant IDs (INV-M1..M8, P-M1..P-M8) are preserved for traceability.

## Glossary

- **Tier**: one of the four permitted allocation lifetimes: process-static, per-core pooled, connection-lifetime, request-lifetime
- **Block**: fixed-size chunk of memory (default 64 KiB) acquired from a Block_Pool
- **Block_Pool**: per-core free-list pool of Blocks (Bonwick/mimalloc object-caching precedent)
- **Arena**: block-list bump allocator over Blocks with bounded reset
- **Request_Arena**: arena instance at request lifetime; reset after every request completion
- **Connection_Arena**: arena instance at connection lifetime; retained through outstanding connection I/O, including across request boundaries
- **Slot_Pool**: per-core free-list pool of fixed-size, optionally pre-constructed objects (Connection structs, ring slots, header buffers)
- **Ring_Buffer**: fixed-slot ring (log slots, span slots, io_uring provided buffers) whose slots are pre-allocated and reused
- **Cleanup_Handler**: registered callback run at arena reset (nginx `ngx_pool_cleanup_add` precedent); handlers cannot raise
- **Epoch**: per-arena generation counter incremented on every reset; stamped/checked by debug view APIs
- **Canary**: magic word written after each allocation in debug builds, verified at reset (ASAN redzone / slab-poisoning precedent)
- **Foreign_Box**: optional wrapper whose `deinit` returns a value to its home core for destruction (Seastar `foreign_ptr` semantics; V1 optional, default unused)
- **Budget**: declared per-core memory accounting with a separately measured RSS envelope
- **Provided_Buffer_Ring**: kernel-managed io_uring buffer ring (kernel ≥ 5.19) used for receive-side buffering
- **SQE / CQE**: io_uring submission queue event / completion queue event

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

### Requirement 2: Arena Primitive

**User Story:** As a framework developer, I want one block-list arena primitive with bounded reset and typed allocation, so that request-scoped memory is bounded, fast, and reclaimed wholesale without per-object frees.

**Source:** R2 §3.1 Requirement 2 (supersedes master-spec Model 3 and mojo-orm ArenaAllocator).

#### Acceptance Criteria

1. THE Arena SHALL be a block-list allocator: aligned bump allocation within Blocks, acquiring new Blocks from the owning core's Block_Pool when the current Block is exhausted
2. THE Arena SHALL serve type-aligned `alloc(Layout)` requests with alignment defaulting to `align_of[T]()`. Check count, multiplication, padding, overflow, alignment and remaining capacity before advancing
3. WHEN an allocation exceeds the remaining Block space, THE Arena SHALL open a new Block only within budget. Reject requests too large for a contiguous Block before consuming any capacity
4. WHEN the arena's Block budget is exhausted, THE Request_Arena SHALL return `ArenaError(.out_of_memory)` as a `Result` — not a raise — and the request SHALL map it to 413/500 per the master spec's exhaustion rules
5. WHEN the arena is reset, THE Arena SHALL (a) run registered Cleanup_Handlers in reverse registration order, (b) release surplus Blocks to the Block_Pool, and (c) set the offset of the retained Block to zero; single-Block rewind with no cleanup or debug instrumentation SHALL complete in O(1)
6. THE Arena SHALL NOT run destructors of arena-stored values at reset; WHEN a stored type owns resources outside the arena, THE allocation site SHALL register a Cleanup_Handler at allocation time (nginx precedent)
7. Release reset cost SHALL be O(1 + registered cleanups + returned Blocks). Cap both counts. Debug scans additionally scale with checked allocations and poisoned bytes
8. THE Arena SHALL be `not Copyable` and the owner SHALL guard against duplicate reset for a given generation. Claim compile-time enforcement only where a negative compilation fixture proves it

### Requirement 3: Per-Core Pools and the Ownership Law

**User Story:** As a framework developer, I want per-core pools and a single ownership law — allocation core == free core — so that the entire cross-core-free problem class is eliminated by construction.

**Source:** R2 §3.1 Requirement 3 (Seastar law; supersedes the blitz "SMP Destructor" — D8).

#### Acceptance Criteria

1. THE framework SHALL maintain per-core Block_Pools and Slot_Pools, allocated from a per-core memory reservation at startup
2. Memory from a per-core pool SHALL be freed on the core that allocated it; THE framework SHALL NOT free pooled memory on a foreign core (INV-M1, INV-M3)
3. WHEN data crosses cores, it SHALL be transferred as an owned value or copied into receiver-owned storage; no pointer into sender-owned pools SHALL cross a core boundary
4. WHEN a component must destroy a value on its home core, THE framework MAY provide Foreign_Box whose `deinit` enqueues the owned pointer onto the home core's return ring; V1 default SHALL be unused (transfer owned values or copy bytes instead)
5. 64-byte alignment SHALL be mandatory only for per-core pool/ring/metric hot fields (heads, tails, counters); THE framework SHALL NOT 64-byte-align individual request allocations

### Requirement 4: Reactor Buffer Lifetimes

**User Story:** As a framework developer, I want explicit, application-controlled kernel-buffer lifetimes, so that the kernel never writes into freed or reused memory under load (the io_uring memory lifetime trap).

**Source:** R2 §3.1 Requirement 4; R2 §2.3 hop table; INV-M4. Consolidates reactor INV-R1 for buffer lifetime.

#### Acceptance Criteria

1. The optional direct Mojo io_uring adapter SHALL use Provided_Buffer_Rings when supported for receive-side buffering; ring buffers SHALL be allocated at ring creation and SHALL NOT be freed while the ring exists
2. WHEN a CQE consumes a provided buffer, the owning core SHALL retain the buffer until the last borrower and kernel user retire, including unread pipelined bytes
3. WHEN an SQE references an application buffer, THE buffer SHALL be allocated from the Connection_Arena or a pool — never the Request_Arena — and SHALL remain valid until that SQE's CQE is reaped (INV-M4)
4. WHEN the buffer ring is exhausted, THE reactor SHALL count the `-ENOBUFS` completion and apply the admission policy of Requirement 6 — THE reactor SHALL NOT silently retry
5. Each operation SHALL retain storage through its terminal completion and required release notifications. An acknowledgement of a separate cancel operation never releases the original buffer. Check slot generation on delivery in every build and quarantine slots before unsafe generation wrap (P-M7)
6. The baseline Mojo epoll reactor SHALL read directly into bounded worker-owned receive slots. Retain unread suffixes and live borrows. Advance cursors only by bytes actually transferred. Keep unsent bytes across short writes and ignore readiness for recycled generations.

### Requirement 5: View Discipline

**User Story:** As a framework developer, I want views (`Span`, `StringSpan`) that provably never outlive their buffers, so that use-after-reset cannot silently corrupt memory.

**Source:** R2 §3.1 Requirement 5; R2 §2.6; INV-M5.

#### Acceptance Criteria

1. Views into arena or ring memory (`Span`, `StringSpan`) SHALL be produced only by named APIs that stamp — or can check — the owning buffer's epoch
2. WHEN a tier boundary is crossed (retain past request end, retain past cursor close, cross a core), variable-size data SHALL be copied; zero-copy views SHALL exist only inside a documented scope (scoped cursor for ORM rows; parse scope for HTTP headers)
3. WHEN a view's epoch mismatches its buffer's arena epoch in a debug build, THE view API SHALL fault deterministically on access (P-M3)
4. THE spec SHALL make only runtime guarantees for `Pointer`-rooted views; defer dependence on experimental interior origins until [S1](../sweet-api-framework/mojo-stability.md) clears them. E2 records observations only
5. THE framework SHALL NOT expose raw arena pointers as public view types; all views SHALL flow through the named view APIs so the debug layer can intercept every access

### Requirement 6: Backpressure and Budgeting

**User Story:** As an operator, I want worst-case memory to be a function of configuration, so that capacity planning is arithmetic and overload degrades by shedding instead of thrashing.

**Source:** R2 §3.1 Requirement 6; R2 §2.7 budget equation; INV-M8.

#### Acceptance Criteria

1. THE framework SHALL cap simultaneous connections per core (default 512, nginx precedent) and requests in flight per core; both SHALL be configuration with declared defaults
2. THE framework SHALL budget disjoint reservations as `process_fixed + sum_per_worker(connection_slots + ring_bytes + pool_bytes + independent_request_bytes + worker_fixed)`. Include stacks, metadata, alignment and external allocations in the ledger. Set independent request bytes to zero when funded by the counted pool. Validate peak active requests against available blocks separately. Report measured RSS and any unbudgeted runtime overhead separately
3. WHEN a soft watermark is exceeded, THE framework SHALL shed load (429/503) with a counter; WHEN a hard limit prevents safe progress, THE framework SHALL close the connection
4. THE framework SHALL expose pool/arena gauges (utilization, high-water marks, pool hit rate, ENOBUFS count, shed counters) per the observability spec's M5 gauge set
5. FOR ALL allocation sites on the hot path, a budgeted pool or arena SHALL exist (INV-M6); an unaccounted allocation site is a spec violation
6. WHEN the arena cap is breached mid-request, THE framework SHALL map the error to 413/500, reset via the shared path after all borrowers retire, and count the event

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
5. THE spec's guarantee table SHALL distinguish compile-time-detected misuse from runtime-detected misuse per Experiment E2 results; claims not proven at 1.2.0 SHALL be labeled version-dependent
6. Arena-backed views SHALL carry generation stamps `(arena_id, epoch)` validated on use in debug builds (slotmap generational-handle pattern) **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28
7. Debug view stamp validation (distinct from mandatory asynchronous delivery generations) SHALL be compiled out / branchless in release builds (zero overhead) **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28
8. IF a stale view is used after reset THEN debug builds SHALL fail deterministically with an actionable diagnostic naming the arena and the view's epoch vs the arena's current epoch **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28

## Non-Functional Requirements

### Performance

1. THE Arena SHALL serve a bump allocation in 2–5 ns [est., R2 §1.2]
2. THE single-Block arena reset SHALL complete in ~10 ns [est., R2 §1.2: offset store + handler-list check]
3. THE Block return to pool SHALL complete in 20–50 ns [est., steady state]
4. THE hot-path allocation budget SHALL be 0 heap allocations for requests that fit the arena (target case) and ≤ 2 amortized (block acquisition) worst case
5. FOR ALL reference-workload requests that fit the arena, the allocation-counting harness (R2 E1) SHALL measure 0 heap allocations (P-M5)

### Scalability

1. THE memory design SHALL scale linearly with core count via per-core pools (no shared allocator state)
2. The total reservation SHALL count shared memory once and include all per-worker reservations. Compare actual RSS against that ledger under load

### Reliability

1. THE completion path (success, error, cancel) SHALL reclaim all request-tier memory identically (INV-M7)
2. WHEN any kernel-buffer discipline rule is violated, THE violation SHALL be detectable in debug builds (P-M3/P-M4/P-M7)
3. THE ownership law SHALL be auditable: a standing cross-core-free audit (R2 E6, perf/eBPF based) SHALL report zero cross-core frees on the full test suite and load

### Compatibility

1. THE implementation SHALL compile with Mojo 1.2.0 stable under the ratified pin `>=1.2.0,<1.3.0` (DR-01; constitution Principle I: `def`, `(imm)/mut/var/out/deinit/ref`, `Pointer`, `StringSpan`, `alloc(Layout)`, `Array`, `length`)
2. Provided buffer rings and multishot recv SHALL require Linux kernel ≥ 5.19 (R10 §3.3 S1 feature-probe list); the reactor's feature probe SHALL degrade to the epoll fallback path below that
3. THE arena implementation SHALL wrap `std.memory` behind a single import point (`sweet.memory`) so pin bumps are one-file reviews (R2 R-M6)

### Maintainability

1. THE allocation-counting harness (R2 E1) SHALL be a committed, standing CI gate for P-M5
2. THE cross-core-free audit (R2 E6) SHALL be a committed, standing regression gate for INV-M3
3. THE arena misuse probe (R2 E2) results SHALL be recorded in this spec's honest-guarantee table and revisited at every pin bump
