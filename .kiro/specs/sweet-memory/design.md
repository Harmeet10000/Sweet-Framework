# Design Document: Sweet Memory

[Architectural review](requirements.md#architectural-review)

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
    participant Runner as Request Runner (owner, ASAP-pinned)
    participant Arena as Request_Arena (arena_id, epoch)
    participant Pool as Block_Pool (out-of-band UInt32 stack)
    participant Ring as Provided_Buffer_Ring

    Core->>Runner: request accepted (Pin Arena + ReceiveSlab leases)
    Runner->>Arena: init lazy (0 blocks until first alloc; color_off = (idx & 7)*64)
    Runner->>Runner: run pipeline (parse → route → handler → serialize)
    alt park on async DB / HTTP / Timer I/O (Law L6)
        Runner->>Runner: compact ParkSafe state (<= 256 B) into Pending_Slot (SW106/SW210)
        Runner->>Arena: immediate reset BEFORE wait (0 pinned blocks while parked)
    end
    alt success / error / cancel
        Runner->>Arena: completion path (identical for all three; borrowers == 0)
        Arena->>Arena: latch Resetting + epoch += 1 (pre-cleanup fence)
        Arena->>Arena: run Cleanup_Handlers in reverse order (no re-entry)
        Arena->>Arena: if secret_dirty_end > 0, compiler-fenced wipe [0..secret_dirty_end)
        Arena->>Pool: release surplus blocks (out-of-band index push)
        Arena->>Arena: offset = color_off, clear Resetting & Secret_Taint
    end
    Runner->>Ring: return consumed buffers (return_buf == has_buf + RELEASE tail)
    Note over Ring: ring buffers are never freed while the ring exists
```

Cancellation mid-handler reuses the identical completion path: partially submitted io_uring writes use pool/connection-tier buffers and complete safely; response buffers return only after the original terminal completion and all `IORING_CQE_F_NOTIF` zero-copy release notifications (`inflight_sqes == 0 and pending_zc_notifs == 0`). An `IORING_OP_ASYNC_CANCEL` acknowledgement may arrive first and NEVER releases target storage. See [the completion model](../experiments/README.md) and master Req 20.9.

## Components and Interfaces

### Block Pool (Flat Worker-Prefaulted Slab + Out-of-Band Index Free List)

Per-core, fixed-shape, free-list object cache (Bonwick slab / mimalloc theap precedent). Not `Copyable`; not movable across cores.

- **Worker-Local First-Touch & `PROT_NONE` Bookends:** Each worker thread — *after* `sched_setaffinity` pins it to its physical core — `mmap`s one 2 MiB-aligned contiguous slab flanked on both ends by 4 KiB `PROT_NONE` guard pages and pre-faults every page once before socket admission opens. Measure actual NUMA placement after warmup.
- **Out-of-Band `UInt32` Free-List Stack:** Free-list indices live in a separate metadata array (`free_stack: Array/SlabArray[UInt32]`) rather than intrusive `next` pointers inside free 64 KiB data blocks, making free-list pointer corruption exploits structurally impossible.
- **64-Byte Base Alignment, L1d Set-Coloring & `SIMD_Tail_Pad`:** Every 64 KiB `Block` is 64-byte base-aligned, starts usable bump storage at `color_offset(block_idx) = (block_idx & 7) * 64` (preventing 32 KiB L1d cache-set-0 conflict storms across concurrent arenas), and reserves a permanently zeroed 64-byte `SIMD_TAIL_PAD` at `[65_472 .. 65_536)` so 32/64-byte AVX2/AVX-512/NEON framing and JSON loads never overread into adjacent blocks or guard pages.

```mojo
struct BlockHandle(Copyable, Movable):
    var block_idx: UInt32                   # validated index into owning BlockPool slab

struct BlockPool:
    # SWBK forensic header + pre-faulted 64 KiB slab + out-of-band UInt32 free stack
    var core_id: UInt16
    var next_arena_seq: UInt64              # monotonic 48-bit counter; mints non-zero arena_id
    def mint_arena_id(mut self) -> UInt64:
        # (UInt64(self.core_id) << 48) | self.next_arena_seq (never 0, never wraps)
        ...
    def pop(mut self) -> Result[BlockHandle, ArenaError]: ...
    def push(mut self, block: BlockHandle) -> None:
        # validates block_idx < capacity & same-core; out-of-band index push (INV-M3)
    def stats(imm self) -> PoolStats: ...
        # hit rate, retiring count, high-water mark, capacity (observability M5 gauges)
```

### Reservation and Arena (Block-List Bump Allocator)

Supersedes master-spec Model 3 and the mojo-orm ArenaAllocator (R2 §3.6). Lives in the connection (connection tier) or request state (request tier). Both `Request_Arena` and `Connection_Arena` initialize **lazily with zero Blocks** (`blocks_len == 0`) so stack-only `GET`/`HEAD`/auth-reject paths acquire zero Blocks, and `Connection_Arena.reset_and_shrink()` returns even Block 0 when an idle keep-alive connection drains clean.

```mojo
@fieldwise_init
struct Reservation(Copyable, Movable):
    var block_idx: UInt16                   # arena-local block slot (0..MAX_ARENA_BLOCKS-1)
    var start: UInt32                       # validated byte start within block
    var end: UInt32                         # validated byte end (<= USABLE_BLOCK_BYTES)
    var epoch: UInt64                       # arena epoch at reservation time (1..UInt64.MAX)
    var arena_id: UInt64                    # (core_id << 48) | seq — anti-spoofing identity

struct Arena:
    # SWAR forensic header; not Copyable; explicitly pinned by RequestRunner (no ASAP drop)
    comptime BLOCK_BYTES: UInt32 = 65_536
    comptime SIMD_TAIL_PAD: UInt32 = 64
    comptime USABLE_BLOCK_BYTES: UInt32 = 65_472   # 65_536 - 64 B zeroed SIMD tail pad
    comptime BLOCK_BASE_ALIGN: UInt64 = 64
    comptime MAX_INLINE_BLOCKS: Int = 16           # zero heap List reallocations (INV-M6)
    comptime MAX_CLEANUPS: UInt16 = 16

    var pool: Pointer[BlockPool]                   # owning core's pool
    var arena_id: UInt64                           # non-zero (core_id << 48) | monotonic_seq
    var epoch: UInt64                              # starts at 1; bumped BEFORE cleanups on reset
    var blocks: Array[BlockHandle, 16]       # inline bounded block table (lazy: len == 0 at init)
    var blocks_len: UInt16
    var max_blocks: UInt16
    var current_block: UInt16
    var offset: UInt32                             # bump cursor in current block
    var borrowers: UInt32                          # active scoped leases; blocks reset while > 0
    var flags: UInt16                              # bit 0: Resetting, bit 1: Quarantined
    var secret_dirty_end: UInt32                   # > 0 when @secret / SecretBytes touched arena
    var cleanup_head: Reservation                  # intrusive LIFO cleanup chain inside arena
    var cleanup_count: UInt16
    var peak: Int                                  # high-water mark (metrics)

    def __init__(out self, mut pool: BlockPool, max_blocks: UInt16) raises: ...

    def reserve(
        mut self, count: Int, stride: UInt64, alignment: UInt64, is_secret: Bool = False
    ) -> Result[Reservation, ArenaError]:
        # 1) reject if Resetting/Quarantined, count < 0, stride == 0, alignment == 0,
        #    (alignment & (alignment - 1)) != 0, or alignment > BLOCK_BASE_ALIGN -> .invalid_layout
        # 2) if count == 0: return empty Reservation stamped with (arena_id, epoch) (0 capacity used)
        # 3) checked unsigned mul (UInt64(count) * stride) + alignment pad + debug_canary_bytes (8 B)
        #    validated against USABLE_BLOCK_BYTES (65_472 B, preserving 64 B SIMD_TAIL_PAD)
        # 4) lazily acquire Block 0 (or next Block within max_blocks) at color_offset = (idx & 7) * 64
        # 5) bump offset; if is_secret: secret_dirty_end = max(secret_dirty_end, offset); debug: canary

    def alloc[T: AnyType](
        mut self, count: Int, alignment: UInt64 = UInt64(align_of[T]()), is_secret: Bool = False
    ) -> Result[ArenaSpan[T], ArenaError]:
        # reserve(...) -> mint ArenaSpan[T] stamped with (arena_id, epoch); zero raw Pointer input

    def resolve[T: AnyType](imm self, r: Reservation) -> Result[ArenaSpan[T], ArenaError]:
        # O(1) anti-spoofing check: (flags & Resetting) == 0 and r.arena_id == self.arena_id
        # and r.epoch == self.epoch and r.block_idx < self.blocks_len and r.start <= r.end

    def on_reset(mut self, handler: CleanupHandler) -> Result[None, ArenaError]:
        # allocates CleanupNode intrusively in arena (0 heap allocs), capped at MAX_CLEANUPS

    def reset(mut self) -> Bool:
        # 1) fail closed if borrowers != 0 or Resetting or epoch == UInt64.MAX (quarantine)
        # 2) latch Resetting; epoch += 1 BEFORE running handlers (blocks re-entry & invalidates views)
        # 3) walk intrusive cleanup_head in reverse (LIFO) registration order
        # 4) if secret_dirty_end > 0: compiler-fenced volatile zeroize touched bytes; secret_dirty_end = 0
        # 5) push surplus blocks (1..blocks_len-1) back to pool; rewind Block 0 to color_offset; clear Resetting

    def reset_and_shrink(mut self) -> Bool:
        # identical to reset(), plus returns Block 0 to BlockPool (used by idle Connection_Arena)

    def __deinit__(deinit self):
        # runs reset_and_shrink() path so cleanups, @secret wipe, and ALL blocks settle cleanly
```

Error policy: exhaustion on the request arena returns `ArenaError(.out_of_memory)` as a `Result` (Requirement 2.4); invalid layout/alignment returns `ArenaError(.invalid_layout)`. The `raises` path is reserved for startup/construction programmer error, matching R2 D1.

### CorePool Trait and Generational Slot Pool

```mojo
trait CorePool:
    def capacity(imm self) -> Int
    def in_use(imm self) -> Int       # feeds observability gauges (M5)
    def retiring(imm self) -> Int     # quarantined slots awaiting kernel/ZC drain (INV-M4)
    def clear(mut self) -> None       # teardown only

@fieldwise_init
struct SlotHandle[T: AnyType](Copyable, Movable):
    var slot_idx: UInt32              # validated index < capacity
    var generation: UInt32            # non-zero (1..0xFFFFFFFF); 0 == invalid/unallocated

struct SlotPool[T: AnyType](CorePool):
    # Out-of-band UInt32 free-list stack + parallel UInt32 generation array + retiring bitset.
    # Mandatory 32-bit generation eliminates the 655 ms 16-bit LIFO wraparound at 100k ops/s.
    def acquire(mut self) -> Result[SlotHandle[T], ArenaError]: ...
    def release(mut self, handle: SlotHandle[T], inflight_io: UInt32 = 0) -> None:
        # 1) validate same-core, slot_idx < capacity, live generation match
        # 2) compiler-fenced @secret wipe if T carries secret taint; debug: canary + 0xA5 poison
        # 3) if inflight_io > 0 or generation == 0xFFFFFFFF: mark Retiring_Quarantine (off free list)
        #    else: bump generation (skipping 0) and push slot_idx onto out-of-band free stack
```

A general size-class allocator inside sweet (re-implementing mimalloc) is explicitly rejected: mimalloc is ~12K lines C [measured, MSR blog], solving a problem sweet's architecture already avoids — most allocations are core-local and arena-bounded; the residue goes to the system allocator (R2 §2.2).

### Baseline readiness and optional io_uring / `SEND_ZC` buffer rules

On epoll, read directly into reserved slots (ending with a 64-byte zeroed `SIMD_TAIL_PAD`) and pause at the high-water mark. A slot can contain several messages. Release it after consuming the unread suffix, wiping any `@secret` slice (`Authorization`/`Cookie`), and retiring all views. Keep outbound slots until their final successful write or explicit disposal on close. Check non-zero 32-bit event generations even in release builds. The following submission and completion rules apply to the optional direct io_uring backend:

- **Receive side & `_bufring_ledger` Conservation Law:** Provided buffer rings sized `ring_depth = C × expected_concurrency_per_conn`; buffers never freed at runtime; `-ENOBUFS` is a counted signal feeding admission control, never a hidden retry (R2 §2.7). Every CQE arm (including error, cancel, and stale-generation completions) passes through a sans-I/O conservation check (`return_buf == has_buf`) so `IORING_CQE_F_BUFFER` descriptors are returned to the ring via batched RELEASE tail publish with zero leaks.
- **Submit side, Two-Phase `SEND_ZC` & `Retiring_Quarantine` (`INV-M4`):** SQE target buffers come from the `Connection_Arena` or pools, never the `Request_Arena`. Every TX/RX slab tracks `(inflight_sqes: UInt32, pending_zc_notifs: UInt32)`. For `IORING_OP_SEND_ZC` / `SENDMSG_ZC`, the primary CQE (`IORING_CQE_F_MORE`) indicates a further notification is owed; the buffer MUST stay pinned until the kernel's `IORING_CQE_F_NOTIF` CQE decrements `pending_zc_notifs` to `0`. An `IORING_OP_ASYNC_CANCEL` CQE never releases the cancelled SQE's buffer; closing connections transition slabs with `inflight_sqes > 0 || pending_zc_notifs > 0` into `Retiring_Quarantine` off the free list until the final kernel CQE arrives.
- **64-Bit Generation-Checked `user_data` Layout:** Pack `io_uring` `user_data` as `(op: 8b | gen: 32b | slab_idx: 24b)` (`gen != 0`, addressing up to 16.7M slots/core while giving 11.9 hours of continuous single-slot 100k/s LIFO headroom before 32-bit quarantine, vs 655 ms for a 16-bit generation).

### View Discipline, Mojo ASAP Pinning, and Debug/Security Layer

Views are produced only from `Arena.alloc` / `Arena.resolve(Reservation)` (never from caller-supplied raw pointers), scoped cursors, or parse-scoped accessors so the debug layer intercepts every view access:

- **Mojo ASAP-Destruction Pinning:** Because [Mojo lifetimes](https://mojolang.org/docs/manual/values/) extend through the last use, including uses through live references, but can end before scope exit — and `Pointer`-rooted `Span`/`StringSpan` views do not carry compiler-verified interior origins back to `Arena` or `ReceiveSlab` handles under [S1](../sweet-api-framework/mojo-stability.md) — `RequestRunner` explicitly pins `Arena` and `ReceiveSlab` ownership past `serialize` into the single post-pipeline completion call, reinforced by `Arena.borrowers` lease counting (`reset()` fails closed if `borrowers != 0`).
- **Cross-Arena Anti-Spoofing (`arena_id = (core_id << 48) | seq`):** Generation stamps (Risk-2 mitigation; **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28) carry both `arena_id: UInt64` and `epoch: UInt64` on every `Reservation` and debug `ArenaSpan`. Encoding `core_id` in the top 16 bits of a never-reused 64-bit `arena_id` rejects stale-epoch use-after-reset, cross-arena handle spoofing (`Request_Arena` A vs `Request_Arena` B or `Connection_Arena` both at `epoch == 1`), and accidental cross-core smuggling in a single 64-bit comparison (`P-M9`, `P-M10`). Debug view checks compile out in release builds; mandatory 32-bit `SlotHandle` async delivery checks remain active in all builds.
- **Tainted-Watermark `@secret` Zeroization & Forensic Hygiene:** `Arena` tracks `secret_dirty_end: UInt32`. Untainted requests (`secret_dirty_end == 0`) pay one predicted branch on `reset()`; tainted arenas execute a compiler-fenced volatile wipe over `[0 .. secret_dirty_end)` before releasing surplus blocks or rewinding `offset`. `PendingSlot.release()` unconditionally wipes `@secret` bytes, long-lived key pages set `MADV_DONTDUMP`, and `sweet dump` honors `SWBK`/`SWAR`/`SWPD` tags with `@secret` redaction (`P-M12`).
- **Honest Compile-Time Statement:** Assume no compile-time protection against use-after-reset for `Pointer`-rooted arena views. Experiment E2 must record each misuse case on the locked compiler. Experimental interior-origin guarantees remain held under [S1](../sweet-api-framework/mojo-stability.md) even if E2 succeeds (R-M7).

## Data Models

### Ownership Table (normative)

| Object | Owner | Allocated from | Freed when | Error/cancel path |
|---|---|---|---|---|
| Process-static tables (callsites, config, routes) | Process | comptime/static (`MADV_DONTDUMP` on key pages) | Never | n/a |
| Block_Pool reservation | Core (worker first-touch post-`sched_setaffinity`) | 2 MiB-aligned `mmap` + `PROT_NONE` bookends | Core teardown | Startup failure fatal |
| Block | Arena holding it (`BlockHandle`) | Block_Pool (out-of-band `UInt32` stack) | Arena reset (surplus) / idle shrink / deinit | Tainted `@secret` wipe + identical reset path |
| Request_Arena | Reactor's request runner (ASAP-pinned single owner) | Lazy Block 0 from `Block_Pool` on first alloc | Reset at completion (`Ok`/`Fail`/`Abort`) OR before `PendingSlot` park | Pre-cleanup `epoch += 1`, cleanups, `@secret` wipe, reset |
| Connection_Arena | Reactor (connection owner) | Lazy Block 0 from `Block_Pool` | Shrunk to 0 blocks when idle-drained; full release after close + I/O retirement | Quarantined until `inflight_sqes == 0` |
| Connection struct | SoA split: `HotConnMeta` (64 B cache line) + `ColdConnState` | Core `Slot_Pool` (`UInt32` non-zero gen) | Released after last reference & kernel op retires | `Retiring_Quarantine` until kernel CQE |
| `PendingSlot` / `SseSlot` / `WsSlot` | Worker `Slot_Pool` (`<= 256 B` fixed `ParkSafe`; `> 256 B` requires boot-checked `BudgetedPark(blocks)`, `SW106`/`SW210`) | Core `Slot_Pool` (silent runtime `Block_Pool` overflow forbidden) | Released once via `release(reason)` on completion, timeout, peer reset, or drain | 32-bit `Waker(slot, gen)` + `@secret` wipe; **`Request_Arena` resets BEFORE parking** (Law L6) |
| Receive slot | Worker → parsing and live consumers | Worker pool or provided ring | Return after last borrower and kernel use | Same on cancellation |
| SQE target buffer (write) / Headroom TX slab (128 B headroom) | Connection tier | `Connection_Arena` / TX `Slot_Pool` / `Block_Pool` | After final `send` or `io_uring` `CQE` / `CQE_F_NOTIF` (`SEND_ZC`) | After original terminal + release notification (`INV-M4`) |
| Shared Broadcast Slab (WS/SSE fan-out) | Owning core's broadcast pool (immutable once framed; paired with 2-entry `iovec` for H2/H3 per-stream headers) | Core `Block_Pool` | Released when core-local refcount hits 0 after all subscribers' final `send`/`CQE_F_NOTIF` | Never mutated in place across wires; cross-core fan-out sends 1 owned copy per remote core (`O(cores)`) |
| HPACK / QPACK Dynamic Table Ring | Connection | `Connection_Arena` (bounded ring, default 4 KiB H2 / 0 B H3) | Connection close | Never grows beyond negotiated SETTINGS cap |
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

### Handler Signature Convention (Mojo 1.3.0)

```mojo
def handler(imm req: Request, mut ctx: Context, var body: Body) -> Result[Response, HttpError]
```

Request viewed `(imm)`, context mutated `mut`, body owned `var` — the ownership convention from R2 D6.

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

- **INV-M1 (single owner & worker-local first-touch):** every arena, pool, slab, and ring has exactly one owning core; its memory is pre-faulted, allocated, and freed on that core (`arena_id = (core_id << 48) | seq`).
- **INV-M2 (one resetter, ASAP-pinned & pre-cleanup fence):** an arena is explicitly pinned across active pipeline execution (never dropped via Mojo ASAP last-use), refuses reset while `borrowers != 0`, and latches `Resetting` + increments `epoch` *before* running reverse cleanup handlers — never concurrently, never re-entrantly.
- **INV-M3 (no cross-core pointers & out-of-band free lists):** pointers into core-owned memory never cross cores, and pool free lists store out-of-band `UInt32` indices rather than intrusive in-band pointers; cross-core payloads are owned transfers or copies (Seastar law).
- **INV-M4 (kernel DMA & two-phase `SEND_ZC` liveness):** every buffer referenced by an in-flight SQE outlives BOTH its terminal CQE AND all `IORING_CQE_F_NOTIF` zero-copy release notifications (`inflight_sqes == 0 and pending_zc_notifs == 0`; `ASYNC_CANCEL` acknowledgement never releases target storage); retiring slabs quarantine off free lists, provided-ring buffers obey `return_buf == has_buf` conservation across all CQE arms, and request arenas are never SQE targets.
- **INV-M5 (view scoping, `arena_id` anti-spoofing & `ParkSafe` boundary):** every `Reservation` and view carries non-zero `(arena_id, epoch)` (preventing cross-arena/cross-core spoofing), requires a 64-byte zeroed `SIMD_TAIL_PAD` for vectorized loads, and dies before any `PendingSlot` suspension (`ParkSafe` `SW106` — zero `Span`/`Pointer`/`Reservation` fields across I/O waits).
- **INV-M6 (no hidden heap, lazy base block & inline metadata):** every hot-path allocation site draws from a budgeted pool/arena; `Arena` block/cleanup metadata is inline or arena-intrusive (zero hidden heap `List` growth); `Request_Arena` and `Connection_Arena` acquire Block 0 lazily on first allocation and `Connection_Arena` shrinks to zero blocks when idle-drained.
- **INV-M7 (reset completeness & `@secret` zeroization):** the single shared completion path (success/error/cancel) runs all cleanup handlers once in reverse order, compiler-fence-zeroizes any `@secret`-tainted byte range (`[0 .. secret_dirty_end)`) before block return or offset rewind, and resets idempotently.
- **INV-M8 (bounded memory, `PROT_NONE` bookends & `SW210` park cap):** framework reservations follow the startup ledger (`live + promised + retiring <= usable`, Requirement 6.2) flanked by `PROT_NONE` guard pages; `PendingSlot` continuations `> 256 B` fail `AppPlan.freeze()` (`SW210`) unless explicitly pre-budgeted via `BudgetedPark(blocks: UInt8)`.
- **INV-M9 (zero is invalid).** Zero-initialized storage conveys no internal lease or release authority. Require a nonzero issued generation plus matching owner, slot and active state before dereference, publication or release. Internal handles reserve the all-zero encoding. A raw zero-based offset or protocol ID may be valid inside a checked capability.

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.* (House preamble.)

### Property 1: No Leak Across Reset Boundaries (P-M1)

*For any* sequence of requests including failures and cancellations, the owning core's Block_Pool high-water mark converges to its steady-state value — property test with fault injection.

**Validates:** Requirements 1.3, 2.5, 8.4 (INV-M7)

### Property 2: Reset Completeness, Pre-Cleanup Fence, and Idempotence (P-M2)

*For any* arena reset with `borrowers == 0`, `epoch` increments *before* cleanup handlers run (rejecting re-entrant `alloc`/`on_reset`/`reset`), and after `reset()` returns: `offset == color_offset`, the handler list is empty, `secret_dirty_end == 0`, surplus blocks are returned, and `epoch` has incremented exactly once per reset.

**Validates:** Requirements 2.5, 1.3 (INV-M2, INV-M7)

### Property 3: Deterministic Use-After-Reset Fault (P-M3, debug)

*For any* view whose epoch mismatches its buffer's arena epoch, access through the view APIs faults deterministically in debug builds.

**Validates:** Requirements 5.3, 8.1 (INV-M5)

### Property 4: Checked Layout & Canary Overflow Detection (P-M4, debug)

*For any* randomized allocation/order fuzz sequence (including negative counts, non-power-of-two or `> 64 B` alignments, exact block-boundary fills with 8-byte canary + 64-byte `SIMD_TAIL_PAD`, and 1-byte overruns), invalid layouts return `ArenaError(.invalid_layout)` without cursor mutation and canary corruption between adjacent allocations is detected at reset.

**Validates:** Requirements 2.2, 8.1, 8.3

### Property 5: Zero Heap Allocations on the Reference Workload (P-M5)

*For any* reference workload (1 KB JSON request/response, keep-alive, 10^6 requests) where requests fit the arena, the allocation-counting harness measures 0 heap allocations per request.

**Validates:** Requirement 6.5 (INV-M6; NFP Performance 5)

### Property 6: RSS Within Budget Under Saturating Load (P-M6)

*For any* 30-minute saturating load with shedding enabled, all reservations stay within the hard caps. Report peak RSS, baseline and unexplained excess separately. Investigate deviations over 10% of the ledger [design tolerance].

**Validates:** Requirements 6.1, 6.2, 6.3 (INV-M8)

### Property 7: Ring Buffer Conservation & 32-Bit Generation State Machine (P-M7)

*For any* CQE sequence (including errors, cancellations, and stale 32-bit generations), every `IORING_CQE_F_BUFFER` descriptor obeys `return_buf == has_buf` (either still live-owned or returned to the ring exactly once, zero leaks, zero double-returns), and slots reaching `generation == 0xFFFFFFFF` quarantine safely before wrap.

**Validates:** Requirements 4.2, 4.5 (INV-M4)

### Property 7b: Reserved but unpublished (P-M7b)

Cancel at every point between reservation and release publication. The consumer
observes either one published item or none. Return uncommitted capacity once,
including at wrap. A later valid publication remains reachable. Race a late
completion against a recycled generation and require no effect on its new owner.

### Property 8: Rings and `PendingSlot` Never Hold Arena Views or Pointers (P-M8)

*For any* log/span/wide-event ring slot or parked `PendingSlot`, static `ParkSafe` checks (`SW106`) and a debug byte-scan find zero addresses or views referencing any `Request_Arena` range.

**Validates:** Requirement 5.2 (INV-M5, INV-M3)

### Property 9: Reset-vs-Use Detection (P-M9, debug)

*For any* randomized schedule of arena resets timed against outstanding views (hammering the reset-vs-use race), every use of a stale view after reset is detected in debug builds — zero false negatives across N randomized runs (generation-stamp validation `(arena_id, epoch)`; extends P-M3 from single instances to the randomized race).

**Validates:** Requirements 5.3, 8.6–8.8 (INV-M5; **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28)

### Property 10: Cross-Arena and Cross-Core Spoofing Rejection (P-M10)

*For any* `Reservation` or `ArenaSpan` minted by Arena A (including when Arena A and Arena B are both at `epoch == 1`, or after Arena A is destroyed and a new Arena C is constructed in its slot, or across cores), presenting that ticket to Arena B or Arena C is deterministically rejected via `arena_id = (core_id << 48) | seq` mismatch.

**Validates:** Requirements 2.9, 5.1, 5.3 (INV-M1, INV-M3, INV-M5)

### Property 11: Two-Phase `SEND_ZC` and Cancel Quarantine Safety (P-M11)

*For any* interleaved schedule of `IORING_OP_SEND_ZC` primary CQEs (`IORING_CQE_F_MORE`), delayed `IORING_CQE_F_NOTIF` DMA-unmap CQEs, `IORING_OP_ASYNC_CANCEL` acknowledgements, and connection closes, no TX/RX slab or `Connection_Arena` Block re-enters `SlotPool`/`BlockPool` free lists while `inflight_sqes > 0` or `pending_zc_notifs > 0`.

**Validates:** Requirements 4.3, 4.5 (INV-M4)

### Property 12: Tainted `@secret` Zeroization Before Reuse (P-M12)

*For any* `Arena`, `ReceiveSlab`, or `PendingSlot` written with `@secret`-tainted bytes (`SecretBytes`, `Authorization`, `Cookie`) and subsequently reset or released across `Ok`, `Fail`, or `Abort`, inspecting backing memory immediately before next allocation finds all tainted byte ranges (`[0 .. secret_dirty_end)`) zeroed, while untainted resets execute zero `memset` passes.

**Validates:** Requirements 9.1–9.3 (INV-M7)

### Property 13: Zero-state safety (P-M13)

For each handle representation, present zero-filled input to the checked decoder
before issuing a lease and again while slot zero is live. Both attempts fail without
indexing, freeing, decrementing capacity or mutating the valid lease. Include individual
zeroed generation fields and a valid slot-zero control. Never forge an invalid typed
value merely to exercise the check. **Validates** INV-M9.

## Per-Component Guidance

**Reactor.** The runner explicitly pins `Request_Arena` and receive-slab leases across `parse → route → handler → serialize` (defeating premature Mojo ASAP drop) and resets each request arena once on success, error, cancellation, or pre-park detach. Both [N1 adapters](../sweet-api-framework/native-migration.md) keep input leases and pending output storage separate from request lifetime. Budget provided rings and registered buffers only when the direct backend uses them.

**HTTP (parser/router/handler).** Parser views (`StringSpan`) borrow the current read buffer (protected by a 64-byte zeroed `SIMD_TAIL_PAD` for SIMD-32/64 framing); parse metadata lives in the `Request_Arena` (lazily acquiring Block 0 only when needed; stack-only `GET`/`HEAD`/reject routes acquire 0 Blocks). Split-packet resumption accumulates into the `Connection_Arena` buffer (NOT the request arena); `Connection_Arena` shrinks back to 0 Blocks when idle keep-alive connections drain clean. Body: `var`-owned by the handler; ≤ arena cap buffered; larger bodies stream via the pool path (nginx large-list analog); 100-Continue evaluated before arena growth (R2 §3.5).

**ORM (consistency with mojo-orm amendments A1/A2).** Wire buffer: connection tier. Hydration: scalars in-register into arena entities; variable-size values copied into the arena; zero-copy only inside the scoped cursor (`borrowers` lease incremented while cursor is open). Identity map owns arena slots via write-barrier accessors. Session arena uses the same primitive (R2 §3.5).

**Logger (consistency with INV-L1..L6).** Log slots from a per-core ring; dynamic values copied at slot-write; only callsite-static bytes borrowed; slots cross cores as bytes — INV-M3 satisfied by construction. The old "bump log payloads into the request arena" idea is superseded: the request arena is gone before the flusher drains (R5 F3; R2 §3.5).

**Per-core pools, Detached-Arena Parking, Headroom Slabs & HugePages.**
- **Detached-Arena `PendingSlot` Compaction & `SW210` Cliff Guard (Philosophy Law L6):** Before any I/O-bound operation suspends on DB, outbound HTTP, DNS, or timer work, the request runner compacts ONLY `ParkSafe` owned continuation state (`SW106`: zero views/pointers/`Reservation`s) into a fixed **256-byte `PendingSlot`** from the worker's `SlotPool` and **resets the `Request_Arena` immediately**. Continuations exceeding 256 bytes fail `AppPlan.freeze()` (`SW210`) unless explicitly declared as `BudgetedPark(blocks: UInt8)` and pre-charged in the boot ledger — silent runtime overflow into 64 KiB `BlockPool` blocks is forbidden. The same rule applies upon WebSocket (`WsSlot`) and SSE (`SseSlot`) handshake completion. At 10,000 parked requests/core, parked state occupies **~2.5 MiB instead of 640 MiB** (`[design]`).
- **128-Byte Headroom TX Slabs & Immutable Broadcast Slabs:** Every outbound TX slab reserves 128 bytes of leading headroom (`sk_buff` pattern) so HTTP/1.1, HTTP/2 (9 B), HTTP/3 (varint), or WebSocket (2–10 B) headers prepend backwards with zero body copy. Shared WS/SSE broadcast slabs are immutable once payload-framed, paired with 2-entry `iovec` (`[stack_header, shared_payload]`) for per-stream H2/H3 framing, and track BOTH local subscriber `refcount` AND `pending_zc_notifs` (for `IORING_OP_SEND_ZC` `CQE_F_NOTIF`) before returning to `BlockPool` (`INV-M4`, `P-M11`).
- Executable packing remains experimental under the [server measurement gate](../sweet-server/design.md#loaded-latency). Alignment alone establishes neither huge-page backing nor instruction TLB occupancy.
- **NUMA First-Touch & dTLB Pre-Faulting:** Each worker thread `mmap`s (2 MiB-aligned, flanked by `PROT_NONE` guard pages) and physically pre-faults its own per-core slab reservation *after* `sched_setaffinity` pins it to its target CPU core. Budget conservatively for 4 KiB page coverage. Explicit `mbind` strict-policy enforcement remains **V2** (DR-28, trigger: after INV-M3 is proven by the E6 audit). 64-byte-align only per-core pool/ring/metric hot words, `HotConnMeta`, and Block bases (with `((block_idx & 7) * 64)` L1d set-coloring); never 64-byte-align individual request allocations (R2 D9).

## Non-Goals

1. **Log-Structured Allocator (LSA)** — killed for V1 (R2 §2.5): sweet's caches are slot-pool scale; `LsaRef` degenerates to a slot table. Revisit trigger: an in-memory cache component whose working set exceeds 25% of the reservation [est.] (DR-28)
2. **"SMP Destructor" compiler-rewritten destructors** — unimplementable in Mojo 1.2.0 and unnecessary: the ownership law (INV-M3) plus the optional Foreign_Box library type replicate the proven semantics (R2 D8)
3. **General size-class allocator** — rejected; the residue outside arenas goes to the system allocator (R2 §2.2)
4. **Foreign_Box as a V1 default** — do not ship; transfer owned values or copy bytes (R2 R-M8)
5. **Explicit `mbind` NUMA policy syscalls in V1** — V1 relies on post-`sched_setaffinity` worker-local first-touch pre-faulting; explicit `mbind` lands in V2 after the INV-M3 audit is green (DR-28)
6. **Compile-time use-after-reset proofs** — version-dependent; runtime debug guarantees only until E2 proves otherwise (R-M7)

## Evidence & Traceability

- **Primary source:** `docs/research/02-memory-architecture.md` §3 (spec draft), §1.2 (five decisions), §2.3 (hop table), §2.6 (defense-in-depth), §2.7 (budget equation), §4 (risks R-M1..M10), §5 (experiments E1–E7). Source requirement IDs R2 §3.1 Requirements 1–7 are preserved as Requirements 1–7; Requirement 8 consolidates R2 §2.6/§3.1 Req 5.3 debug rules; Requirement 9 consolidates `@secret` zeroization and forensic slab hygiene.
- **Synthesis decisions:** DR-07 (new spec, SIGN-OFF batch), DR-28 (NUMA V2 + LSA revisit trigger), DR-01 (toolchain pin), R10 §7 risks 1, 2, 9 (this spec is the named mitigation owner), R10 §6 Step 1/Step 5 (implementation ordering: post-migration `@stable` audit and E2 probe feed this spec's freeze).
- **Consistency obligations:** mojo-orm amendments A1/A2 (hydration/identity-map); observability INV-L1..L6 & INV-W1..W5 (rings copy dynamic values, `WideEventSlot` survives `PendingSlot` parks); `sweet-auth` `INV-AUTH-4` & `operation-ir.md` (`@secret` taint wipe, `SW106` `ParkSafe`, `SW210` `BudgetedPark`); `sweet-debugging` (`SWBK`/`SWAR`/`SWPD` forensic headers); reactor INV-R1 (SQE & `SEND_ZC` `CQE_F_NOTIF` buffer lifetime — subsumed by INV-M4 here); R10 §8 T-2 (task payload placement — resolved in the sweet-tasks spec, never points here).
- **Standing gates adopted:** R2 E1 (allocation-counting CI gate), R2 E6 (cross-core-free audit), R2 E2 (honest-guarantee table at freeze; rerun at pin bumps).
- **Amended:** stress-test risk-mitigation / owner-approved 2026-11-28 — added P-M9 as a standing debug-build property test: randomized reset-vs-use hammering (arena reset timing randomized against outstanding views; every use-after-reset detected; zero false negatives across N randomized runs).
- **Amended:** Phase 0 security & production-hardening review (2026-12-13) — added `(core_id << 48) | seq` `arena_id` on `Arena`/`Reservation` (`P-M10`), Mojo 1.2 ASAP-destruction pinning + pre-cleanup `epoch` fence, out-of-band `UInt32` free lists + `PROT_NONE` bookends + 64 B `SIMD_TAIL_PAD` + L1d set-coloring, lazy Block-0 acquisition + idle `Connection_Arena` shrink, 32-bit non-zero async `SlotHandle` generations, two-phase `SEND_ZC` `IORING_CQE_F_NOTIF` & `Retiring_Quarantine` rules (`P-M11`), `SW210` ban on silent `PendingSlot` `BlockPool` overflow, post-`sched_setaffinity` worker first-touch pre-faulting, and high-water `@secret` volatile zeroization (`Requirement 9`, `P-M12`).

### Zero-copy boundary matrix

| Mechanism | Copy avoided when successful | Remaining work and owner | Reuse fence |
|---|---|---|---|
| Borrowed receive view | Parser staging | Socket receive, descriptors and parsing remain with worker RX pool | Last borrower and unread suffix gone, kernel lease retired |
| Provided buffer | No inherent payload copy saving | Kernel selects a worker buffer and reports its ID | Return selected ID once after consumption and final borrow |
| Mapped file | Explicit read into user staging | Page faults and page tables remain with mapping owner | Last view and I/O lease retired before unmap |
| sendfile | File staging through userspace | Kernel references pages of an immutable server asset | Retire transfer descriptor after final operation, never modify published inode |
| MSG_ZEROCOPY | User payload into socket storage | TX pool owns pages, socket metadata and error queue tracking | Match inclusive release ID ranges including wrap, retire each submission once |
| SEND_ZC | User payload into socket storage | TX pool owns slab and completion tracking | Primary CQE without MORE or promised NOTIF after MORE, plus all other leases retired |

Track short-send suffixes separately. Count copied fallback via
`SO_EE_CODE_ZEROCOPY_COPIED`, `IORING_SEND_ZC_REPORT_USAGE` when available,
and explicit file fallback. Missing attribution stays unknown. Require a
physical NIC crossover study with representative MTU, offloads, size sweep,
CPU, retained bytes and tails against ordinary writes before enabling either
socket optimization. Loopback and veth runs establish correctness only.

### Capacity and evidence plan

> **Finalized · 2026-12-19 · Decision 5.** Budget for 4 KiB pages. Treat transparent huge pages as an optional
> optimization. [Requirement 6.2](requirements.md#requirement-6-backpressure-and-budgeting)
> owns the capacity ledger. E8 below still needs per-slab backing observations
> and a matched 4 KiB baseline before any stronger performance claim.

At 100,000 reuses/s of one slot, (2³²−1)/100,000 gives about 11.93 hours.
That interval alone cannot prove safety. Exercise reduced-width wrap with
stale timers, late CQEs, cancelled reservations before publication, zeroed
handles and duplicate frees. Require conservation after every transition and
exactly one rollback for an unpublished reservation.

Use matched workloads, pin, hardware, build, warmup, sample counts and
repeated distributions. Record raw results and uncertainty before changing
budgets. Separate reachable payload, transitive retained buffers, free pool capacity,
virtual reservation and resident pages. Account for shared backing once.

For pools and caches report record size × capacity alongside allocator-reported
bytes and the resident working set. At equal live occupancy before and after
churn, separate reusable free slots and quarantine from bytes stranded by
fragmentation. Report unavailable allocator measurements as unknown.

**E8 · Page backing (pending).** Sample `AnonHugePages` per slab VMA in
`/proc/<pid>/smaps` after first touch, after warmup and during sustained load.
Report the covered fraction, not just the requested mapping size. Compare against
the 4 KiB baseline at equal NUMA placement with dTLB misses, minor and major
faults and tail latency. Capture THP
enabled/defrag policy and interval vmstat deltas separating direct compaction,
background collapse and fallback. System-wide counters alone cannot establish the slab’s backing or explain a latency change.
Do not change host policy from the allocator.

Pending studies under the applicable implementation gates

- E1 count heap calls and bytes per route against the fit-in-arena target.
- E2 record compiler rejection versus debug traps per pin for return, storage,
  cross-core transfer, park, use after reset and use after release. Include
  a live origin-tracked view spanning reset and a raw-pointer control.
- E3 size by route high-water distributions, spill and rejection rates.
- E4 measure reset tails by block count, cleanup count and secret bytes.
- E5 exhaust each pool, delay retirement and check bounded RSS and recovery.
- E6 trace allocation/free core pairs, including rejected foreign frees.
- E7 compare provided rings with per-connection receive at matched concurrency,
  reporting RSS, CPU, ENOBUFS, tails and outstanding leases after drain.
