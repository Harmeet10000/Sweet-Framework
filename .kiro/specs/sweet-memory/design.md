# Design Document: Sweet Memory

## Overview

### Purpose and Scope

Sweet Memory is the memory-ownership and allocation substrate for the sweet framework: one arena primitive at four lifetime tiers, per-core Block/Slot pools, explicit epoll and optional io_uring buffer lifetimes, view discipline, and budget-based backpressure. It consolidates the four previously scattered memory treatments (master-spec Model 3, rough-plan server/blitz memory prose, mojo-orm ArenaAllocator) into a single law: **allocation core == free core** (R2 §1.2).

The design follows PostgreSQL's context shape (multiple lifetime tiers, wholesale reclamation), nginx's pool shape (bump + cleanup handlers + large-allocation escape), and Seastar's shard-local ownership law (cross-core access is owned transfer or copy, never pointers). Two blitz-era mechanisms are recorded as non-goals with evidence: the Log-Structured Allocator (LSA) and the "SMP Destructor" compiler feature (R2 D7/D8).

### Key Design Principles

1. **One arena primitive, four tiers.** A single block-list `Arena` instantiated at connection and request tiers; process-static and long-lived-cache tiers are NOT arenas (R2 §1.2 decision 1)
2. **Pools beside arenas.** Fixed-shape, high-reuse objects (Connection structs, arena blocks, ring slots, header buffers) live in per-core free-list pools; variable-shape request data lives in arenas; both draw from a shared per-core block pool (decision 2)
3. **One ownership law.** No pointer to per-core-pool memory crosses a core boundary; cross-core messages carry owned values or copied bytes (decision 3; INV-M3)
4. **Kernel-buffer lifetimes are explicit.** Provided-ring buffers are pool-owned for the ring's life; no SQE ever references the request arena (decision 4; INV-M4)
5. **Views never outlive buffers.** Escaping data is copied at tier boundaries; debug builds poison, canary, and epoch-check (decision 5; INV-M5)
6. **Memory is an SLO.** Framework memory reservations follow a config formula; every allocation site is budgeted (INV-M6/M8)

### Target Performance Characteristics

- Bump alloc: **2–5 ns** [est.]
- Single-block reset: **~10 ns** [est.]
- Block return to pool: **20–50 ns** [est., steady state]
- Heap allocations per request (fit-in-arena): **0** (target); ≤ 2 amortized (block acquisition) worst case
- Debug instrumentation cost in release: **0** [design, checks compiled out]
- Release per-allocation overhead: **one bounds compare (~1 ns [est.])**

All numbers are labeled per the research convention ([measured]/[est.]/[design]); none are invented. Experiments E1–E7 of R2 §5 are the measurement plan that converts [est.] anchors into repo-owned numbers.

## Architecture

### System Architecture Diagram

```mermaid
graph TB
    subgraph "Per Core (× N cores, shared nothing)"
        BP[Block_Pool<br/>64 KiB Blocks, free list]
        SP[Slot_Pool<br/>fixed-shape object cache]
        CA[Connection_Arena<br/>block-list, survives pending writes]
        RA[Request_Arena<br/>base block common case]
        PBR[Receive slots<br/>optional provided ring]
        LGR[Log/Span Rings<br/>fixed slots, byte-copied]
    end
    subgraph "Process-Static (comptime/static)"
        CST[Callsite / Config / Route Tables<br/>never freed]
    end
    subgraph "Kernel"
        IOU[Socket I/O<br/>epoll or direct io_uring]
    end
    subgraph "Consumers"
        REACT[Reactor Request Runner<br/>the ONE arena resetter]
        HTTP[HTTP Parser/Router/Handler]
        ORM[ORM Session/Hydration]
        FLUSH[Logger Flusher]
    end

    BP --> CA
    BP --> RA
    SP --> REACT
    CA --> HTTP
    RA --> HTTP
    RA --> ORM
    PBR --> HTTP
    REACT --> RA
    REACT --> CA
    HTTP --> PBR
    LGR --> FLUSH
    IOU --> PBR
```

### Lifetime and Completion Flow

```mermaid
sequenceDiagram
    participant Core as Owning Core
    participant Runner as Request Runner (owner)
    participant Arena as Request_Arena
    participant Pool as Block_Pool
    participant Ring as Provided_Buffer_Ring

    Core->>Runner: request accepted
    Runner->>Arena: create (acquire base block from Pool)
    Runner->>Runner: run pipeline (parse → route → handler → serialize)
    alt success / error / cancel
        Runner->>Arena: completion path (identical for all three)
        Arena->>Arena: run Cleanup_Handlers in reverse order
        Arena->>Arena: epoch += 1
        Arena->>Pool: release surplus blocks
        Arena->>Arena: offset = 0
    end
    Runner->>Ring: return consumed buffers (buf_ring_add + advance)
    Note over Ring: ring buffers are never freed while the ring exists
```

Cancellation mid-handler reuses the identical completion path: partially submitted io_uring writes use pool/connection-tier buffers and complete safely; response buffers return only after the original terminal completion and any buffer-release notifications. The cancel acknowledgement may arrive first. See [the completion model](../experiments/README.md) and master Req 20.9.

## Components and Interfaces

### Block Pool

Per-core, fixed-shape, free-list object cache (Bonwick slab / mimalloc theap precedent). Not `Copyable`; not movable across cores.

```mojo
struct BlockPool:
    # owns a pre-reserved slab of 64 KiB Blocks + free list
    def pop(mut self) -> Result[Pointer[UInt8], ArenaError]: ...
    def push(mut self, block: Block) -> None:
        # block ownership moves into the pool; same-core only (INV-M3)
    def stats(mut self) -> PoolStats: ...
        # hit rate, high-water mark, capacity (observability spec M5 gauges)
```

### Arena (block-list bump allocator)

Supersedes master-spec Model 3 and the mojo-orm ArenaAllocator (R2 §3.6). Lives in the connection (connection tier) or request state (request tier).

```mojo
struct Arena:
    var pool: Pointer[BlockPool]            # owning core's pool (origin core)
    var blocks: Array[Pointer[UInt8]]       # retained blocks; block 0 is base
    var offset: Int                         # bump offset within current block
    var block: Int                          # current block index
    var handlers: Array[CleanupHandler]     # reverse-order run at reset
    var epoch: UInt64                       # bumped on every reset; debug view checks
    var peak: Int                           # high-water mark (metrics)

    def __init__(out self, pool: Pointer[BlockPool], max_blocks: Int) raises: ...

    def alloc[T: AnyType](mut self, count: Int, alignment: Int = align_of[T]()) \
        -> Result[Span[T], ArenaError]:
        # 1) round offset to alignment
        # 2) check overflow and capacity, including alignment padding
        # 3) acquire a block only if the validated size fits and budget permits
        # 4) bump; 5) debug: write canary

    def as_span[T](mut self, ptr: Pointer[T], count: Int) -> Span[T]:
        # named view producer — the ONLY public way to obtain arena views (Req 5.5)

    def on_reset(mut self, handler: CleanupHandler) -> None:
        # nginx ngx_pool_cleanup_add precedent; handlers cannot raise

    def reset(mut self) -> None:
        # run handlers reversed -> release surplus blocks to pool -> offset = 0
        # epoch += 1

    def __deinit__(deinit self):
        # final: ALL blocks return to pool
```

Error policy: exhaustion on the request arena returns `ArenaError(.out_of_memory)` as a `Result` (Requirement 2.4). The `raises` path is reserved for programmer error (construction failure), matching R2 D1.

### CorePool Trait and Slot Pool

```mojo
trait CorePool:
    def capacity(self) -> Int
    def in_use(self) -> Int           # feeds observability gauges (M5)
    def clear(mut self) -> None       # teardown only

struct SlotPool[T: AnyType](CorePool):
    # free list of T slots; optional pre-construction (slab object caching)
    def acquire(mut self) -> Result[Pointer[T], ArenaError]: ...
    def release(mut self, slot: SlotRef[T]) -> None:
        # same-core only; debug: canary check + poison
```

A general size-class allocator inside sweet (re-implementing mimalloc) is explicitly rejected: mimalloc is ~12K lines C [measured, MSR blog], solving a problem sweet's architecture already avoids — most allocations are core-local and arena-bounded; the residue goes to the system allocator (R2 §2.2).

### Baseline readiness and optional io_uring buffer rules

On epoll, read directly into reserved slots and pause at the high-water mark. A slot can
contain several messages. Release it after consuming the unread suffix and retiring all
views. Keep outbound slots until their final successful write or explicit disposal on
close. Check event generations even in release builds. The following submission and
completion rules apply to the optional direct io_uring backend.

Receive side: provided buffer rings sized `ring_depth = C × expected_concurrency_per_conn`; buffers never freed at runtime; `-ENOBUFS` is a counted signal feeding admission control, never a hidden retry (R2 §2.7). Submit side: SQE target buffers come from the Connection_Arena or pools, never the request arena (INV-M4). Registered buffers (fixed set) for SQPOLL steady state have ring-lifetime, making the `useful_info.md` io_uring memory-lifetime trap structurally impossible. The epoll fallback keeps downstream lifetimes identical by copying kernel reads into the same ring discipline (R2 §3.5).

### View Discipline and Debug Layer

Views are produced only by named APIs (`Arena.as_span`, scoped cursors, parse-scoped accessors) so the debug layer intercepts every view access. Debug mode: poison-on-reset (0xA5), per-allocation canaries verified at reset, epoch stamped into long-lived handles and checked by view APIs. Release mode keeps checked bounds and generation checks for pending operations. Debug view checks compile out. Precedents: ASAN redzones, slab poisoning, PostgreSQL's optional valgrind instrumentation, Zig's debug arena fill (R2 §2.6). The honest statement: Mojo 1.2.0 cannot prove use-after-reset for `Pointer`-rooted arena views (interior origins experimental); the design therefore (a) prefers origin-tracked views, (b) makes violations fail loudly in debug, (c) narrows the surface to named APIs. Experiment E2 publishes the per-misuse-program honest guarantee table; experimental interior-origin guarantees remain held under [S1](../sweet-api-framework/mojo-stability.md) even if E2 succeeds (R-M7).

Generation stamps (Risk-2 mitigation; **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28): arena-backed views carry `(arena_id, epoch)` stamps in the view type, validated on use in debug builds and compiled out / branchless in release (zero overhead); a stale view fails deterministically with a diagnostic naming the arena and the view's epoch vs the arena's current epoch. The slotmap generational-handle pattern is the canonical proven mechanism (R2 §2.6 debug epoch/canary rules); sqlx's `Decode<'r>` trait is the compile-time ideal; Rust's bumpalo/typed-arena ecosystems are the destination once Mojo interior origins stabilize (Phase-2 roadmap item, verified in docs/research/01 §1 — "Finalizing internal origins" not started at 1.2.0).

## Data Models

### Ownership Table (normative)

| Object | Owner | Allocated from | Freed when | Error/cancel path |
|---|---|---|---|---|
| Process-static tables (callsites, config, routes) | Process | comptime/static | Never | n/a |
| Block_Pool reservation | Core (per core) | Startup reservation | Core teardown | Startup failure fatal |
| Block | Arena holding it | Block_Pool | Arena reset (surplus) / arena deinit / connection close | Reset path identical on cancel |
| Request_Arena | Reactor's request runner (the ONE owner) | Its own base Block from pool | Reset at completion: success, error, or cancel — same code path | Same |
| Connection_Arena | Reactor (connection owner) | Block_Pool | After close and retirement of outstanding operations | Same as close |
| Connection struct | Slot_Pool slot | Slot_Pool | Released after last reference retires | Same |
| Receive slot | Worker → parsing and live consumers | Worker pool or provided ring | Return after last borrower and kernel use | Same on cancellation |
| SQE target buffer (write) | Connection tier | Connection_Arena/pool | After write CQE reaped | After original terminal completion |
| HTTP parse views (`StringSpan`) | Borrow read buffer | n/a (views) | Die at request-arena reset / buffer return | Request runner owns reset |
| Route match result, params storage | Request_Arena | Request_Arena | Reset | Same |
| Request body | Owned by handler (`var`-owned) | Request_Arena or streamed | With request arena unless copied out by handler | Same |
| ORM wire buffer | Connection | Connection tier | Cursor close and protocol drain | After recovery or disposal |
| ORM entities (retained) | Identity map slots | Request/Connection arena | Session end / arena reset | Session teardown |
| Response buffer | Request, then worker write queue | Slot_Pool or connection-owned blocks | After final write and release notification | Same completion path |
| Log record slot | Ring | Ring allocation | Slot reused after flusher consumes | n/a (drop-counted) |
| Background-task message | Receiver's queue slot | Receiver-owned | Consumed by worker | Queue teardown |
| Cross-core message payload | Receiver (copied) or owned transfer | Receiver-owned storage | Receiver's rules | Never sender-arena pointers |
| Foreign_Box (opt-in) | Home core | Home core pool | Home core drains return ring, runs `deinit` there | Home-core drain at teardown |

### Handler Signature Convention (Mojo 1.2.0)

```mojo
def handler(imm req: Request, mut ctx: Context, var body: Body) -> Result[Response, HttpError]
```

Request viewed `(imm)`, context mutated `mut`, body owned `var` — the rough-plan ownership prose remapped to 1.2.0 conventions (R2 D6).

### Budget example

For 128 active requests with one reserved 64 KiB block each, a 128-block pool has
8 MiB of backing storage. The 8 KiB soft scratch goal describes occupancy. It does
not reduce the physical reservation to 1 MiB. Counting another 8 MiB for active
requests would charge the same pages twice. If connection buffers or task overflow
draw from that pool, reserve their shares before setting the admission cap. The
10 MiB body limit is a framing policy. Stream large bodies through bounded chunks
or reject them at the endpoint limit before buffering.

### Worker admission before body growth

Under [S1](../sweet-api-framework/mojo-stability.md) this is design work.
The [observed worker](../../../src/sweet/reactor/epoll.mojo) retains its parser
until the reply drains. With all slots occupied by large requests and slow readers,
three logical byte limits alone yield the following envelope.

| Concurrent contents | Per slot | 128 slots |
|---|---:|---:|
| [Decoded request body](../../../src/sweet/http/parser.mojo) | 10 MiB default | 1,280 MiB |
| [Pending wire response](../../../src/sweet/http/response.mojo) | 2 MiB cap | 256 MiB |
| Receive window including unread suffix | 8 KiB | 1 MiB |
| Total | 12 MiB + 8 KiB | **1,537 MiB** |

This sum describes potential payload capacity. Actual RSS depends on allocation,
spare capacity, headers, temporaries, handler copies, scratch, kernel buffers and
queue storage. No 1,537 MiB allocation is implied at startup. The current bootstrap
does not enforce a shared byte budget.

For the target design, account in backing blocks. Subtract fixed reservations and
an emergency refusal reserve once. Maintain the invariant
`live + promised + retiring <= usable worker capacity` with disjoint categories.
An issued block moves from promised to live. A retained block with no active caller
moves to retiring until the final release. Moving a buffer transfers its charge.
A copy needs a second charge before it starts. The unread suffix already occupies
the receive window.

At the head boundary reserve the remaining fixed body and the route's bounded
reply before dispatch. For chunked input reserve each bounded increment before
consumption. Never let multiple partial bodies hold the last blocks while all wait
for growth. Stream to a draining consumer or refuse and close from the emergency
reserve. Count overload separately from a body that exceeds the protocol limit.
On a slow reader keep the reply charge through the last send. The [transition
contract](../sweet-api-framework/execution-model.md) governs disconnect and reuse.

## Invariants (normative)

- **INV-M1 (single owner):** every arena, pool, and ring has exactly one owning core; its memory is allocated and freed on that core.
- **INV-M2 (one resetter):** an arena is reset by its registered owner only — never concurrently, never re-entrantly.
- **INV-M3 (no cross-core pointers):** pointers into core-owned memory never cross cores; cross-core payloads are owned transfers or copies (Seastar law).
- **INV-M4 (SQE liveness):** every buffer referenced by an in-flight SQE outlives that SQE's CQE; request arenas are never SQE targets.
- **INV-M5 (view scoping):** every view's lifetime is contained in its buffer's epoch; tier escapes copy.
- **INV-M6 (no hidden heap):** every hot-path allocation site draws from a budgeted pool/arena; unaccounted allocation is a spec violation (measured in R2 E1).
- **INV-M7 (reset completeness):** the completion path (success/error/cancel) runs all cleanup handlers exactly once, then resets; reset is idempotent.
- **INV-M8 (bounded memory):** framework reservations are derivable from configuration constants (Requirement 6.2); every counter in the formula is enforced.

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.* (House preamble.)

### Property 1: No Leak Across Reset Boundaries (P-M1)

*For any* sequence of requests including failures and cancellations, the owning core's Block_Pool high-water mark converges to its steady-state value — property test with fault injection.

**Validates:** Requirements 1.3, 2.5, 8.4 (INV-M7)

### Property 2: Reset Completeness and Idempotence (P-M2)

*For any* arena reset, after `reset()` returns: `offset == 0`, the handler list is empty, surplus blocks are returned, and `epoch` has incremented exactly once per reset.

**Validates:** Requirements 2.5, 1.3 (INV-M2, INV-M7)

### Property 3: Deterministic Use-After-Reset Fault (P-M3, debug)

*For any* view whose epoch mismatches its buffer's arena epoch, access through the view APIs faults deterministically in debug builds.

**Validates:** Requirements 5.3, 8.1 (INV-M5)

### Property 4: Canary Overflow Detection (P-M4, debug)

*For any* randomized allocation/order fuzz sequence, canary corruption between adjacent allocations is detected at reset.

**Validates:** Requirements 8.1, 8.3

### Property 5: Zero Heap Allocations on the Reference Workload (P-M5)

*For any* reference workload (1 KB JSON request/response, keep-alive, 10^6 requests) where requests fit the arena, the allocation-counting harness measures 0 heap allocations per request.

**Validates:** Requirement 6.5 (INV-M6; NFP Performance 5)

### Property 6: RSS Within Budget Under Saturating Load (P-M6)

*For any* 30-minute saturating load with shedding enabled, all reservations stay within the hard caps. Report peak RSS, baseline and unexplained excess separately. Investigate deviations over 10% of the ledger [design tolerance].

**Validates:** Requirements 6.1, 6.2, 6.3 (INV-M8)

### Property 7: Ring Buffer State Machine (P-M7)

*For any* CQE, its buffer is either still unreturned-and-owned by its request, or returned exactly once (no double-return) — ring state-machine property test.

**Validates:** Requirements 4.2, 4.5 (INV-M4)

### Property 8: Rings Never Hold Arena Pointers (P-M8)

*For any* log/span ring slot, a debug scan of slot bytes finds no addresses inside any request-arena range (verification harness for the observability spec's INV-L1/L2).

**Validates:** Requirement 5.2 (INV-M5, INV-M3)

### Property 9: Reset-vs-Use Detection (P-M9, debug)

*For any* randomized schedule of arena resets timed against outstanding views (hammering the reset-vs-use race), every use of a stale view after reset is detected in debug builds — zero false negatives across N randomized runs (generation-stamp validation `(arena_id, epoch)`; extends P-M3 from single instances to the randomized race).

**Validates:** Requirements 5.3, 8.6–8.8 (INV-M5; **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28)

## Per-Component Guidance

**Reactor.** The runner resets each request arena once on success, error or cancellation. Both [N1 adapters](../sweet-api-framework/native-migration.md) keep input leases and pending output storage separate from request lifetime. Budget provided rings and registered buffers only when the direct backend uses them.

**HTTP (parser/router/handler).** Parser views (`StringSpan`) borrow the current read buffer; parse metadata (offsets, header table) lives in the Request_Arena. Split-packet resumption accumulates into the Connection_Arena buffer (NOT the request arena); request-arena creation happens at header-complete. Body: `var`-owned by the handler; ≤ arena cap buffered; larger bodies stream via the pool path (nginx large-list analog); 100-Continue evaluated before arena growth (R2 §3.5).

**ORM (consistency with mojo-orm amendments A1/A2).** Wire buffer: connection tier. Hydration: scalars in-register into arena entities; variable-size values copied into the arena; zero-copy only inside the scoped cursor. Identity map owns arena slots via write-barrier accessors. Session arena uses the same primitive (R2 §3.5).

**Logger (consistency with INV-L1..L6).** Log slots from a per-core ring; dynamic values copied at slot-write; only callsite-static bytes borrowed; slots cross cores as bytes — INV-M3 satisfied by construction. The old "bump log payloads into the request arena" idea is superseded: the request arena is gone before the flusher drains (R5 F3; R2 §3.5).

**Per-core pools and NUMA.** Startup reserves per-core memory (amount = Budget formula). NUMA binding through a private Mojo OS adapter (`mbind`) is **V2** (DR-28, trigger: after INV-M3 is proven by the E6 audit); V1 gets correctness — per-core pools — which captures the dominant win (mimalloc/tcmalloc evidence: thread-locality first, NUMA second). 64-byte-align only per-core pool/ring/metric hot words; never request allocations (R2 D9).

## Non-Goals

1. **Log-Structured Allocator (LSA)** — killed for V1 (R2 §2.5): sweet's caches are slot-pool scale; `LsaRef` degenerates to a slot table. Revisit trigger: an in-memory cache component whose working set exceeds 25% of the reservation [est.] (DR-28)
2. **"SMP Destructor" compiler-rewritten destructors** — unimplementable in Mojo 1.2.0 and unnecessary: the ownership law (INV-M3) plus the optional Foreign_Box library type replicate the proven semantics (R2 D8)
3. **General size-class allocator** — rejected; the residue outside arenas goes to the system allocator (R2 §2.2)
4. **Foreign_Box as a V1 default** — do not ship; transfer owned values or copy bytes (R2 R-M8)
5. **NUMA binding in V1** — V2 after the INV-M3 audit is green (DR-28)
6. **Compile-time use-after-reset proofs** — version-dependent; runtime debug guarantees only until E2 proves otherwise (R-M7)

## Evidence & Traceability

- **Primary source:** `docs/research/02-memory-architecture.md` §3 (spec draft), §1.2 (five decisions), §2.3 (hop table), §2.6 (defense-in-depth), §2.7 (budget equation), §4 (risks R-M1..M10), §5 (experiments E1–E7). Source requirement IDs R2 §3.1 Requirements 1–7 are preserved as Requirements 1–7; Requirement 8 consolidates R2 §2.6/§3.1 Req 5.3 debug rules.
- **Synthesis decisions:** DR-07 (new spec, SIGN-OFF batch), DR-28 (NUMA V2 + LSA revisit trigger), DR-01 (toolchain pin), R10 §7 risks 1, 2, 9 (this spec is the named mitigation owner), R10 §6 Step 1/Step 5 (implementation ordering: post-migration `@stable` audit and E2 probe feed this spec's freeze).
- **Consistency obligations:** mojo-orm amendments A1/A2 (hydration/identity-map); observability INV-L1..L6 (rings copy dynamic values); reactor INV-R1 (SQE buffer lifetime — subsumed by INV-M4 here); R10 §8 T-2 (task payload placement — resolved in the sweet-tasks spec, never points here).
- **Standing gates adopted:** R2 E1 (allocation-counting CI gate), R2 E6 (cross-core-free audit), R2 E2 (honest-guarantee table at freeze; rerun at pin bumps).
- **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28 — added P-M9 as a standing debug-build property test: randomized reset-vs-use hammering (arena reset timing randomized against outstanding views; every use-after-reset detected; zero false negatives across N randomized runs).
