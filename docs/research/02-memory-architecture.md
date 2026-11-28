# R2 — Memory Ownership & Allocation Architecture

**Research task:** R2 of the sweet project research series (the project's #1 stated gap)
**Date of research:** 2026-11-28 (all web citations accessed this date)
**Inputs reconciled (the four scattered memory treatments):**
1. `.kiro/specs/sweet-api-framework/design.md` Model 3 (~1350–1381) — single-buffer bump `Arena`, `allocate()` raises "Arena out of memory", `reset()` sets offset=0, invariant "reset() called after each request completes"; `requirements.md` Req 7 (~122–133, "<1KB per typical request") and Req 9.6 ("separate memory arenas per core").
2. `docs/rough_plan_server.md` (~20–26, 71–76) — "Request is borrowed / Context is inout / Body is owned"; per-request 8KB bump arena; 64-byte cache-line alignment.
3. `docs/rough_plan_blitz.md` (~31–37, 124–128, 162–167) — NUMA-local per-core bump arenas; V5 Log-Structured Allocator (LSA) with `LsaRef` relocation-stable pointer; "Cross-Core Memory Return (SMP Destructor)" — compiler-rewritten destructors pushing freed pointers to the allocating core.
4. `.kiro/specs/mojo-orm/design.md` (~1059–1124) — block-list arena (64KB blocks, type-aligned `alloc[T]`, multi-block growth, `reset()` keeps blocks), query-lifecycle scope; plus Req 2 zero-copy hydration, Req 10 SIMD parsing.

**Consistency obligations honored:** R1 (`01-mojo-toolchain-verification.md`) — Mojo 1.2.0 stable; argument conventions `(imm)/mut/var/out/deinit/ref`; `def` not `fn`; `alloc(Layout) -> Allocation[T]` (count-alloc deprecated); unified `Pointer`; immutable `StringSpan`; interior origins experimental. R3 (`03-orm-deep-dive.md`) — Amendments A1 (two-tier hydration, copy-on-retain) and A2 (identity map owns arena slots + write barrier). R5 (`05-observability.md`) — INV-L1..L6 (log slots copy dynamic values, borrow only comptime-static bytes).

**Number labeling:** [measured] = from a cited source's own benchmark; [est.] = engineering estimate with basis; [design] = property of the proposed design.
**Method:** primary sources — vendor design docs, source trees by path, kernel man pages, peer-reviewed papers. Code on disk was read read-only; nothing outside this report was modified.

---

## 1. Lead findings & recommended architecture

### 1.1 The four treatments disagree on nine specific points

| # | Disagreement | Where | Resolution (this report) |
|---|---|---|---|
| D1 | Single fixed buffer that **raises** on exhaustion vs block-list arena that **grows** | design.md Model 3 vs mojo-orm design ~1063–1104 | One arena implementation: block-list over a per-core block pool. Fixed single block is the degenerate case. Exhaustion is a `Result` error, not a raise, on the request arena (raise path reserved for programmer error). |
| D2 | "reset() called after each request completes" has **no owner and no error-path definition** | design.md Model 3 validation rules | Reset is executed by exactly one owner — the reactor's request runner — in a completion path that runs identically for success, error, and cancellation (§3.4). Invariant restated with an owner. |
| D3 | `<1KB per typical request` vs an 8KB request arena vs 64KB blocks | Req 7.6 vs rough_plan_server vs mojo-orm | These measure different things. Restate: **≤1KB of heap (non-arena) allocations per typical request — target 0**; request-arena budget default 8KB soft / 64KB hard; 64KB is the *block* size, not the request budget. |
| D4 | "separate arena per core" (Req 9.6) vs per-request reset | Req 9.6 vs Model 3 | A single shared per-core arena is wrong: one long-lived request would block reclamation for every request on that core. PostgreSQL learned this — per-transaction contexts, not one context per server. Refine to: **per-core block pools; per-request arenas carved from them**. |
| D5 | Bump-arena `reset()` with **no destructor story** (Mojo structs may own heap resources) | all four treatments | Rule: arena allocations must be trivially destructible OR registered via `on_reset(handler)` (nginx cleanup-handler precedent). `reset()` runs handlers (reverse registration), then bumps offset. Handlers cannot raise (Mojo: "Copy, move, and destructors can't raise" — ownership cheat sheet). |
| D6 | "Request borrowed / Context inout / Body owned" | rough_plan_server (~22–26) | Correct intent, stale 0.26 vocabulary. Mapped to 1.2.0: request viewed `(imm)`, context `mut`, body `var`-owned with `^` transfer (§3.6). |
| D7 | LSA + `LsaRef` for long-lived caches | rough_plan_blitz V5 | **Kill for V1** (§2.5): ScyllaDB's LSA exists because its entire memory budget is cache/memtable data and it needs compaction under uniform pressure; sweet's caches are far smaller and slot-pool object caches suffice. `LsaRef` in Mojo = handle/index into a slot table, which *is* a slot pool. Revisit only if sweet ships an in-memory DB component. |
| D8 | "SMP Destructor" — compiler-rewritten destructors for cross-core free | rough_plan_blitz (~162–167) | **Unnecessary and unimplementable as described** — Mojo has no user-defined compiler-rewriting of destructors. Every real system solves this in a library: Seastar allows cross-thread free but discourages it and destroys on the home shard via `foreign_ptr`; mimalloc pushes to a page's atomic `thread_free` list; tcmalloc's transfer cache "allows memory to rapidly flow between two different CPUs". Sweet rule: **do not free cross-core at all**; optional `ForeignBox[T]` library type replicates `foreign_ptr` semantics with a normal `deinit` (§3.7). |
| D9 | 64-byte alignment "to avoid false sharing" applied to request objects | rough_plan_server (~75) | False sharing applies to *frequently written, shared-across-cores* words (metric cells, connection-table heads), not to request-private data. 64B alignment is mandatory for per-core pools' hot fields only (§3.8); aligning every request allocation to 64 wastes 2–8× memory [est.]. |

### 1.2 Recommended architecture — five decisions

1. **One arena primitive, four tiers.** A single block-list `Arena` (mojo-orm design, upgraded to Mojo 1.2.0 `Layout`-based block acquisition) instantiated at four lifetimes: *connection* arena (block-list, grows to cap, reset per request keeps blocks) and *request* arena (one pooled block common case; reset returns blocks to the per-core pool). Process-static and long-lived-cache tiers are NOT arenas (§3.2). This is exactly PostgreSQL's shape (contexts at differing lifetimes; "Destroying a context releases all the memory that was allocated in it") and nginx's shape (connection pool + per-request pool; large allocations escape the bump).
2. **Size-class pools BESIDE arenas for fixed-shape objects.** Connection structs, arena blocks, response header buffers, io_uring provided-ring buffers, log-ring slots: free-list pools (slab/Bonwick object-caching + mimalloc sharding evidence), per-core, never cross-core. Arenas for variable-shape request-scoped data. Both over a shared per-core block pool.
3. **One ownership law: allocation core == free core.** No pointer to per-core-pool memory crosses a core boundary; cross-core messages carry owned values (`^`) or copied bytes into receiver-owned slots. This single rule (Seastar's law, stated verbatim in its docs) eliminates the entire cross-core-free problem class — making blitz's compiler machinery unnecessary.
4. **Kernel-buffer lifetimes are explicit and app-controlled.** io_uring provided-ring buffers are pool-owned for the ring's life; a consumed buffer is owned by the request between its CQE and its return-to-ring; no SQE ever references the request arena. This subsumes the `useful_info.md` "io_uring Memory Lifetime Trap" (§2.3).
5. **Escaping data is copied out at tier boundaries; views never outlive their buffer.** HTTP `StringSpan` views die with the request arena reset (or the ring-buffer return). ORM: scalars in-register, variable-size values copied into the arena, zero-copy only via scoped cursor (R3/A1). Logger: dynamic bytes copied into fixed ring slots, only comptime-static bytes borrowed (R5/INV-L1/L2). Debug builds poison reset arenas and validate per-allocation canaries (ASAN/slab-poisoning precedent) to catch violations in test.

**The hot-path allocation budget [design]:** 0 heap allocations for requests that fit the arena (target case); ≤2 amortized (block acquisition) worst case; bump alloc 2–5 ns [est.]; single-block reset ~10 ns [est.] (offset store + handler-list check); block return to pool ~20–50 ns [est.] under steady state.

---

## 2. Evidence tables with citations

### 2.1 Axis (a) — Per-request arenas: who does it, and what does it teach

| System | Mechanism | Key facts (quotes/details) | Lesson for sweet |
|---|---|---|---|
| **PostgreSQL** (palloc/memory contexts) | Hierarchical named contexts; `palloc` allocates in current context | "The memory allocated by palloc will be freed automatically at the end of each transaction, preventing memory leaks" (xfunc-c.html). "Destroying a context releases all the memory that was allocated in it. Thus, it is not necessary to keep track of individual objects to avoid memory leaks; instead only a relatively small number of contexts have to be managed" (spi-memory.html). Contexts at multiple lifetimes: transient (cleared between SRF calls) vs `multi_call_memory_ctx` (survives across calls) — and the detoast caveat: values kept across cycles "must either copy them into the multi_call_memory_ctx … or ensure that you detoast the values only in that context" | (i) Arena reset is the *error-recovery* mechanism too (transaction abort = wholesale context reset). (ii) Multiple lifetime *tiers* beat one arena-per-core. (iii) PG documents exactly the view-vs-copy rule sweet needs: references into a transient buffer must be copied out to survive it — the wire-buffer analog (R3/A1) |
| **nginx** (`ngx_pool_t`) | Pool per connection and per request; bump for small; large-list escape hatch; cleanup handlers | Small allocations bump within pool data blocks; allocations > `NGX_MAX_ALLOC_FROM_POOL` (typically `ngx_pagesize - 1` = 4095) are individually malloc'd and linked via `pool->large`; `ngx_destroy_pool` runs registered cleanup handlers, frees large blocks, then frees the data blocks. Development guide: "Memory allocated in an nginx pool is freed automatically when the pool is destroyed" | (i) A hard size threshold on bump allocation with an explicit escape hatch — the direct precedent for sweet's arena-cap escalation. (ii) Cleanup handlers registered on the pool = the answer to Mojo's "destructors at reset" problem (D5). (iii) Pools are per-request AND per-connection — two tiers |
| **Seastar** (thread-per-core, sweet's closest relative) | Does NOT use per-request arenas for small allocations; shard-local general allocator with `foreign_ptr` for cross-shard | "Seastar takes over a given amount of memory … and divides it equally between the different threads" (docs.seastar.io split/24.html); its allocator serves small allocs from per-shard pools directly — the allocator *itself* is already thread-local, so a request arena would be redundant for small objects | Sweet should ask why it needs the arena at all: because sweet wants *bounded, zero-fault* request memory and O(1) reclamation with no allocator state updates (free-list writes). That justification holds; Seastar's evidence shows the alternative (general per-core allocator) is also viable if arenas misbehave |
| **Bun** (Zig) | Zig arenas around parse/request lifetimes; explicit scoped-arena proposal | oven-sh/bun issue #40332 "Introduce Bun.Region — Scoped arena allocation" explicitly references per-HTTP-request lifetimes; crash traces show `src/arena_allocator.zig`/`src/Allocator.zig` in the hot server path (issues #13039, #16602) | Even a GC-backed runtime chooses arenas at exactly sweet's boundary (parse/request), supporting the same cut |
| **Games/HFT** (common practice) | Frame/turn arenas + slot pools | Standard pattern: per-frame bump + object pools; cited here as class consensus rather than single source | Confirms the two-primitive split (bump for transient, pools for reused fixed shapes) |

**When a bump arena is the wrong tool** (all four treatments understate this): (i) long-lived objects — nothing can be reclaimed individually (PG solves with *multiple contexts*; nginx with the large list); (ii) large allocations — an 8MB body in a 64KB arena cannot fit; must escalate to the pool/`malloc` path with explicit accounting (nginx threshold precedent); (iii) objects whose type owns resources — reset would leak unless handlers registered (D5); (iv) when order of reclamation matters (rare; handlers solve it).

### 2.2 Axis (b) — Size-class/pool allocators, and whether they belong in sweet

| System | Size-class/pool design | Cross-thread/cross-core handling | Source |
|---|---|---|---|
| **mimalloc** (ASPLOS 2019 / MSR-TR-2019-073) | Thread-local heaps ("theaps") owning 64KiB pages; pages hold fixed-size blocks in size classes; **three sharded free lists per page** (alloc, `local_free`, atomic `thread_free`) | Same-thread free → `local_free` (no atomics); cross-thread free → lock-free CAS push to `page->thread_free`; page stealing for load balance. Fresh MSR blog (2026-05): ~12K lines C; used in NoGIL CPython 3.13+ | MSR TR + MSR blog |
| **tcmalloc** (design doc) | 60–80 size classes; small/large/huge; per-thread (or per-CPU via rseq) front-end caches, min 512KiB; spans tracked in a pagemap; hugepage-aware backend | "The transfer cache allows memory to rapidly flow between two different CPUs (or threads)" — one per size class; overflow goes to central free list which returns objects to their owning span | google.github.io/tcmalloc/design.html |
| **jemalloc** | Multi-arena (per-CPU) design; per-thread cache (tcache) of size-class bins | Cross-thread free works but is measurably worse: a controlled experiment (same workload) measured ~1.97× memory retained when freeing cross-thread vs same-thread (include.gr fragmentation analysis); jemalloc issue #2757 documents cross-thread-dealloc growth pathologies | jemalloc docs/issues |
| **Linux SLAB→SLUB / Bonwick** | Slab = object caching: "freed objects retain their constructed state on free lists" (1994 paper); per-CPU magazines added 2001 (Bonwick & Adams) to remove global-lock bottlenecks | Object caching is the intellectual ancestor of every pool above: allocation becomes list-pop of an already-constructed object | USENIX 1994 + USENIX 2001 papers |

**Do sweet's connection objects/response buffers want size-class pools or arenas? — Besides, not instead.** [design, grounded]: fixed-shape, high-reuse objects (Connection ~hundreds of bytes, arena blocks, ring slots, response header buffers) get object-cache pools (Bonwick/mimalloc evidence: pop/push a constructed object beats bump+init for reused shapes and enables reuse without reset). Variable-shape, request-scoped data (headers, params, decoded values) gets the arena. A general size-class allocator *inside* sweet (re-implementing mimalloc) is explicitly rejected: it is a ~10–50 KLOC subsystem (mimalloc ≈ 12K lines C [measured, MSR blog]) solving a problem sweet's architecture already avoids — most allocations are core-local and arena-bounded; the residue goes to the system allocator. **SoA layouts:** the owner's brief mentions them; the repo never does. Honest evaluation: SoA is a *layout* choice, not an allocator. It belongs where bulk, uniform, SIMD-scanned records live: the FD-indexed connection table (rough_plan_server already specifies a flat array indexed by fd), ORM row batches during hydration (feeds R3/Req 10 SIMD parsing), and per-core metric cells (R5). It does not belong on request/response objects (heterogeneous, pointer-rich — AoS is natural). Include SoA as guidance in three components, not as an architecture pillar.

### 2.3 Axis (c) — Cross-component lifetime rules and the io_uring trap

| Hop | What flows | Who owns it | Freed when | Precedent |
|---|---|---|---|---|
| Kernel → app | Provided-ring buffer consumed on CQE | Pool (for ring lifetime) → **request** between CQE and return-to-ring | Returned to ring by the owning core when the request is done parsing/consuming (app-controlled); `-ENOBUFS` if ring exhausted; multishot stays armed until error/exhaustion/cancel (`IORING_CQE_F_MORE` unset) | io_uring_provided_buffers(7), io_uring_prep_recv_multishot(3) |
| SQE target buffers (read/write/discard) | Pointer + len handed to kernel | Connection arena or pool — **never the request arena** | After the CQE for that SQE is reaped (and for registered buffers: never, until ring teardown) | `useful_info.md` "io_uring Memory Lifetime Trap": "any pointer handed to the ring buffer remains alive until the Completion Queue Event (CQE) fires"; kernel docs |
| Read buffer → HTTP parse | `StringSpan` views (method/path/headers) | Borrow the read/ring buffer; parse metadata structs live in the request arena | Views die at request-arena reset; buffer returned to ring only after views are dead or values copied | nginx zero-copy precedent; PG detoast-copy rule |
| Parse → router | Params as views + route match result | Request arena (match result), views borrow read buffer | Request end | rough_plan_server "String View Router" |
| Router → handler | Request `(imm)`, context `mut`, body `var` (owned, `^` transfer) | Body owned by handler; arena owned by reactor | Body freed with request arena; handler may copy-out anything it retains | rough_plan_server ownership prose, remapped to 1.2.0 |
| Handler → ORM | Query + params | Wire buffer owned by **connection**; entities own copies of variable-size fields in the arena; identity map owns slots (R3/A2) | Wire buffer recycled at cursor close; entities die at session/arena reset | R3 Amendment A1/A2 |
| ORM → response | Hydrated entities → serialization | Serialize into response buffer (pooled); if response references entity data, it is serialized (copied) at write time | Response buffer returned to pool after CQE | R3; io_uring write rule |
| Anywhere → logger | Fixed wire slot per record | Ring slot owns copied dynamic bytes; only comptime-static callsite bytes are borrowed | Slot reused after flusher consumes | R5 INV-L1..L6 (NanoLog/Disruptor/Seastar) |
| Request → background task | Task intent struct | **Owned copy** into SPSC slot — never a pointer into the request arena | Consumed by worker/flusher; slot reused | Seastar message passing; rough_plan_server background-task design |

**Cancellation mid-handler:** the arena does not care. Cancellation = the reactor's request runner stops the pipeline and runs the identical completion path (handlers reversed, arena reset, buffers returned). Partial writes already submitted to io_uring use pool buffers, so they complete safely; response buffers are returned only after their write CQE or cancellation of the SQE. This is the PG abort story ("freed automatically at the end of each transaction") applied to HTTP: success and cancellation share one reclamation path — the property Req 326 ("WHEN any error occurs, THE Sweet SHALL reset the memory arena to prevent leaks") demands but never assigned an owner.

### 2.4 Axis (d) — Cross-core deallocation: the evidence, and what to do in Mojo

| System | Mechanism | Verbatim evidence | Sweet translation |
|---|---|---|---|
| Seastar | Shard-local ownership; `foreign_ptr` destroys on home shard; cross-thread free technically supported but slow | "An object allocated on one thread will be owned by this thread, and eventually should be freed by the same thread." "Freeing memory on the wrong thread is strongly discouraged, but is currently supported (albeit slowly)." `foreign_ptr` — "when it destroys this wrapper, it will go back to the original thread to destroy the object… the object is not only freed on the original shard - it is also destroyed (i.e., its destructor is run) there." | The law sweet should adopt, stated better than blitz states it |
| mimalloc | Cross-thread free = CAS push onto destination page's atomic `thread_free` list | "block->next = tfree" then CAS; three-list sharding keeps pushes mostly uncontended | If sweet ever *did* free cross-core, this is the proven primitive — a per-destination return ring — not a compiler feature |
| tcmalloc | Per-size-class transfer cache between CPUs; central free list returns objects to owning spans | "The transfer cache allows memory to rapidly flow between two different CPUs (or threads)" | Ditto — library-level |
| jemalloc | tcache flush to owning arena | Cross-thread free measurably retains ~1.97× memory vs same-thread in a controlled test | Quantifies the cost blitz's design tries to avoid — and shows the cure is locality discipline, not destructors |

**Verdict on blitz's "SMP Destructor" (compiler-rewritten destructors):** (i) Mojo at 1.2.0 provides no mechanism for the compiler to rewrite a destructor when a value "crosses a core" — no such detection exists (thread identity is not a type-system concept; R1 confirms no such roadmap item); (ii) the feature it wants already exists as a *library type* in every cited system. **Pragmatic alternative [design]:** rule one (free on owning core) plus, for the rare large-object-with-home-core case, a `ForeignBox[T]` struct whose `deinit` enqueues the owned pointer onto the home core's return SPSC ring — implementable today with a normal Mojo struct destructor and a per-core MPSC/SPSC return ring (mimalloc `thread_free` + Seastar `foreign_ptr` semantics). V1 recommendation: don't even ship `ForeignBox`; transfer owned values wholesale (`^`) or copy bytes. The request arena always dies on its owning core.

### 2.5 Axis (e) — LSA for long-lived caches: keep, defer, or kill?

| Evidence | Facts | Weight |
|---|---|---|
| ScyllaDB "Watching ScyllaDB serve 1M ops/s" (2015) | "ScyllaDB uses two memory allocators. One is the Seastar allocator, which is used for general purpose allocations. The other one is the log-structured allocator (LSA) which is used to allocate objects belonging to both memtable and cache." Per-shard LSA counters: `bytes-total_space`, `bytes-used_space`, `bytes-non_lsa_used_space` | LSA is real and production-hardened — *for a database* |
| Seastar issue #193 (move LSA into Seastar) | Justification: "any Seastar application needing to fill its entire memory budget (e.g., caches)"; also enables caches that evict under memory pressure | The trigger condition is *memory-budget-filling* workloads |
| "Database Performance at Scale" ch.3 (ScyllaDB, 2024) | LSA "handles fragmentation of small sub-pools in a more efficient way"; but "Pool allocators … generate less background load on the CPU because of the lack of compacting activity"; "Choice heavily depends upon the usage scenario" | LSA trades background CPU for fragmentation resistance |
| Moving-objects cost | Compaction invalidates addresses — Seastar/Scylla solve it with region-relative refs updated on move (their `logalloc`); naive pointers break | In Mojo there is no moving-GC or indirect-pointer primitive; an `LsaRef` must be an index/handle into a slot table |

**Recommendation: KILL for V1; re-evaluate only if sweet ships an in-memory database/cache engine that fills a significant fraction of RAM.** Reasons: (1) sweet's stated cache scale (session cache, LRU) is satisfied by per-core slot pools with object caching (Bonwick) — no compaction, no moving pointers, no background CPU; (2) blitz's `LsaRef` as specified ("logical pointer stays valid across relocation") is not implementable as a plain Mojo pointer — it must be a handle into a table, at which point it *is* a slot pool; (3) ScyllaDB's own design keeps LSA for memtable/cache only, general allocations on the standard allocator — mirroring sweet's split; (4) complexity budget: LSA needs region management, flush/reclaim scheduling, and per-shard accounting — multi-month engineering [est.] with zero benefit until cache memory is the binding constraint. The spec should record this as a non-goal with the revisit trigger.

### 2.6 Axis (f) — Making use-after-reset hard in Mojo

What Mojo 1.2.0 actually guarantees (ownership cheat sheet, verbatim): "Every value has exactly one owner"; "A ref return carries an origin so the compiler tracks where it points"; "the compiler keeps the source alive and tracks whether the view stays valid"; "Values are destroyed at last use; a live ref keeps the value it refers to alive"; `not Movable` "pins a value in place"; `not Deinitable` "makes it linear: the compiler rejects any path that drops it". R1 adds: interior origins / reference-invalidation diagnostics are **experimental** since 1.0; "Finalizing internal origins" is a Phase-2 roadmap item not started.

| Layer | Mechanism | Catches | Status at 1.2.0 |
|---|---|---|---|
| Compile time (preferred) | Return views as `ref`/`Span` with origins tied to the arena's value; hold views only via functions taking the arena `(imm)` | Views escaping their scope — *if* the origin chain is tracked end-to-end | Works for stack/value-based origins; **not guaranteed** across `Pointer`-based arena internals (origins experimental — R1). Design the API as if it works; verify per toolchain (Experiment E2) |
| Compile time (type-level) | Arena handles are `not Deinitable` / `not Copyable` value types; `Arena` itself not `Copyable` | Double-reset, arena copies, silent drops | Supported today (lifecycle constraints in cheat sheet) |
| Runtime (debug) | Per-allocation canary: write a magic word after each allocation; on `reset`, verify canaries and `unpoison`-fill freed bytes (0xA5); per-arena **epoch/generation counter** stamped into long-lived handles; view APIs assert epoch match | Use-after-reset, overflow between allocations, stale handles — deterministic test failures instead of silent corruption | Precedents: ASAN redzones; slab poisoning; PostgreSQL's optional valgrind instrumentation; Zig's `ArenaAllocator` debug fill pattern. Cost in release: zero [design] (checks compiled out) |
| Runtime (release, cheap) | Arena cap + bounds check on bump (one compare per alloc — retained from Model 3); canary on *last* allocation only | Overflow of the arena itself | One branch, ~1ns [est.] |

Honest statement for the spec: **Mojo at 1.2.0 cannot prove use-after-reset for `Pointer`-rooted arena views**; the architecture therefore (a) prefers origin-tracked views where possible, (b) makes violations fail loudly in debug builds, (c) narrows the surface: views are produced by named APIs (`arena.as_span[T](ptr,count)`) rather than raw pointers, so the debug layer can intercept all of them.

### 2.7 Axis (g) — Backpressure: memory budget ⇒ concurrency limit

| System | Mechanism | Fact | Sweet rule |
|---|---|---|---|
| nginx | `worker_connections` caps simultaneous connections per worker | Default **512**; "Sets the maximum number of simultaneous connections that can be opened by a worker process"; total = `worker_processes × worker_connections`, bounded by `worker_rlimit_nofile` | Per-core connection cap C; total = cores × C; enforced at accept (close or reject), not queued |
| io_uring | Provided-buffer ring exhaustion | "If no buffer was available when the operation completed, the operation fails with -ENOBUFS"; multishot ends when "the buffer ring is exhausted" | Ring depth = the receive-side admission control: sized from C × bytes-per-connection watermark; ENOBUFS is a *signal*, count it, don't hide it |
| rough_plan_server | Watermark buffers + hashed timing wheel | Slow-loris defense already specified | Keep; tie watermarks to the same budget constants |
| PostgreSQL/HikariCP (R3/A10) | Bound the *pool*, not the workload | "the question is not how big but how small" | Bound arena budget, not just connections |

**The budget equation [design]:** `RSS_budget ≥ cores × (C × conn_state + ring_depth × slot + block_pool × block + W × request_cap)` where W = requests in flight per core. Admission control: soft watermark (shed with 429/503 + counter) at W_soft, hard close at W_hard; arena cap breach mid-request ⇒ 413/500 + reset (already Req 323/326). Requirement: every buffer category is *counted* — no allocation path may exist outside a budgeted pool. This is what turns "zero-allocation" from a slogan into an SLO: worst-case memory becomes a config function, like nginx's `worker_connections`.

---

## 3. Spec-refinement — merge-ready standalone "Memory Management" spec draft

**Proposed placement:** `.kiro/specs/sweet-memory/requirements.md` + `design.md` (new spec; supersedes design.md Model 3, Req 7/9.6 wording below, mojo-orm arena section, and the memory portions of rough_plan_server/rough_plan_blitz — those become pointers). Written in the repo's EARS idiom. All code in Mojo 1.2.0 spelling (R1): `def`, `(imm)/mut/var/out/deinit`, `^` transfer, `Pointer`, `Layout`, `Span`, `StringSpan`.

### 3.1 requirements.md draft

> **Glossary:** Block (fixed-size chunk, default 64KiB), Block_Pool (per-core free-list pool of Blocks), Arena (block-list allocator over Blocks), Request_Arena / Connection_Arena (arena instances at request/connection lifetime), Slot_Pool (per-core free-list pool of fixed-size, optionally pre-constructed objects), Ring_Buffer (fixed-slot SPSC ring: log slots, span slots, io_uring provided buffers), Cleanup_Handler (registered callback run at arena reset), Foreign_Box (optional wrapper destroying values on their home core), Budget (declared per-core memory accounting).
>
> **Requirement 1 — Allocation tiers and owners**
> 1. THE framework SHALL provide exactly four allocation tiers: process-static, per-core pooled, connection-lifetime, request-lifetime.
> 2. THE tiers SHALL be the only permitted allocation sites on the request hot path; any other heap allocation in framework code SHALL be counted and reported (Req 7/26 reconciliation).
> 3. WHEN a request completes, fails, or is cancelled, THE Request_Arena SHALL be reset by the reactor's request runner — the single owner of that arena — via one shared completion path.
> 4. WHEN a connection closes, THE Connection_Arena SHALL be reset; its Blocks SHALL return to the owning core's Block_Pool.
>
> **Requirement 2 — Arena primitive**
> 1. THE Arena SHALL be a block-list allocator: aligned bump allocation within Blocks, acquiring new Blocks from the owning core's Block_Pool when the current Block is exhausted.
> 2. THE Arena SHALL serve type-aligned `alloc[T](count, alignment)` with alignment defaulting to `align_of[T]()` and SHALL bounds-check every allocation (one compare).
> 3. WHEN an allocation exceeds the remaining Block space, THE Arena SHALL open a new Block; WHEN the arena's Block budget is exhausted, THE Request_Arena SHALL return `ArenaError(.out_of_memory)` (Result, not raise) and the request SHALL map it to 413/500 per existing Req 323.
> 4. WHEN the arena is reset, THE Arena SHALL (a) run registered Cleanup_Handlers in reverse registration order, (b) release surplus Blocks to the Block_Pool, (c) set the offset of the retained Block to zero. Single-Block steady state SHALL complete in O(1).
> 5. THE Arena SHALL NOT run destructors of arena-stored values at reset; WHEN a stored type owns resources outside the arena, THE code SHALL register a Cleanup_Handler at allocation time (nginx precedent).
> 6. THE reset cost SHALL be bounded and independent of the number of allocations performed.
>
> **Requirement 3 — Per-core pools and the ownership law**
> 1. THE framework SHALL maintain per-core Block_Pools and Slot_Pools, allocated from a per-core memory reservation at startup.
> 2. Memory from a per-core pool SHALL be freed on the core that allocated it; THE framework SHALL NOT free pooled memory on a foreign core.
> 3. WHEN data crosses cores, it SHALL be transferred as an owned value (`^`) or copied into receiver-owned storage; no pointer into sender-owned pools SHALL cross a core boundary.
> 4. WHEN a component must destroy a value on its home core, THE framework MAY provide Foreign_Box whose `deinit` enqueues the owned pointer onto the home core's return ring (Seastar foreign_ptr semantics; V1 optional, default unused).
>
> **Requirement 4 — io_uring buffer lifetimes**
> 1. THE reactor SHALL use provided buffer rings for receive-side buffering; ring buffers SHALL be allocated at ring creation and SHALL NOT be freed while the ring exists.
> 2. WHEN a CQE consumes a provided buffer, THE buffer SHALL be owned by the request being parsed until the owning core returns it to the ring (buf_ring_add + advance) or the request completes.
> 3. WHEN an SQE references an application buffer, THE buffer SHALL be allocated from the Connection_Arena or a pool — never the Request_Arena — and SHALL remain valid until the SQE's CQE is reaped.
> 4. WHEN the buffer ring is exhausted, THE reactor SHALL count the -ENOBUFS completion and apply the admission policy (Req 6), not silently retry.
>
> **Requirement 5 — View discipline (no use-after-reset)**
> 1. Views into arena or ring memory (`Span`, `StringSpan`) SHALL be produced only by named APIs that stamp (or can check) the owning buffer's epoch.
> 2. WHEN a tier boundary is crossed (retain past request end, retain past cursor close, cross a core), variable-size data SHALL be copied; zero-copy views SHALL exist only inside a documented scope (scoped cursor for ORM rows — R3/A1; parse scope for HTTP headers).
> 3. WHEN debug checks are enabled, THE Arena SHALL poison reset memory (fill 0xA5), validate per-allocation canaries, and verify view epochs; WHEN release checks are enabled, THE Arena SHALL retain only the single bounds compare per allocation.
>
> **Requirement 6 — Backpressure and budgeting**
> 1. THE framework SHALL cap simultaneous connections per core (default 512, nginx precedent) and requests in flight per core; both SHALL be configuration with declared defaults.
> 2. THE framework SHALL derive worst-case memory from configuration: `cores × (C×conn_state + ring_depth×slot + block_pool×block + W×request_cap)` and SHALL document the formula and constants.
> 3. WHEN a soft watermark is exceeded, THE framework SHALL shed load (429/503) with a counter; WHEN a hard limit is exceeded, THE framework SHALL close the connection.
> 4. THE framework SHALL expose pool/arena gauges (utilization, high-water marks, pool hit rate, ENOBUFS count, shed counters) per R5/M5.
>
> **Requirement 7 — Long-lived caches**
> 1. Long-lived caches SHALL use per-core Slot_Pools with explicit capacity and eviction; THE framework SHALL NOT compact or relocate cached objects (LSA is a non-goal — revisit trigger: an in-memory cache component whose working set exceeds 25% of the reservation [est.]).
> 2. Cache values handed to requests SHALL be either immutable-and-shared-by-epoch or copied into the Request_Arena.

### 3.2 design.md draft — API surface (Mojo 1.2.0)

```mojo
# ---- Block pool: per-core, fixed-shape, free-list object cache (Bonwick/mimalloc) ----
struct BlockPool:
    # owns a pre-reserved slab of 64KiB Blocks + free list; not Copyable, not Movable across cores
    def pop(mut self) -> Result[Pointer[UInt8], ArenaError]: ...
    def push(mut self, block^) -> None: ...
    def stats(mut self) -> PoolStats: ...          # hit rate, high-water, capacity

# ---- Arena: block-list bump allocator (supersedes design.md Model 3 and mojo-orm ArenaAllocator) ----
struct Arena:                    # lives in Connection (connection tier) or request state (request tier)
    var pool: Pointer[BlockPool]          # owning core's pool (origin core)
    var blocks: InlineList[Pointer[UInt8]]  # retained blocks, block 0 is base
    var offset: Int                        # bump offset within current block
    var block: Int                         # current block index
    var handlers: InlineList[CleanupHandler]  # reverse-order run at reset
    var epoch: UInt32                      # bumped on every reset; debug-view checks
    var peak: Int                          # high-water mark (metrics)

    def __init__(out self, pool: Pointer[BlockPool], max_blocks: Int) raises: ...

    def alloc[T: AnyType](mut self, count: Int, alignment: Int = align_of[T]()) \
        -> Result[Span[T, **_], ArenaError]:
        # 1) round offset to alignment; 2) bounds compare vs block capacity
        # 3) open next block from pool on overflow; 4) bump; 5) debug: write canary
        ...

    def as_bytes(mut self, ptr: Span[UInt8, **_]) -> Span[UInt8, **_]: ...   # view producer

    def on_reset(mut self, handler: CleanupHandler) -> None:
        # nginx ngx_pool_cleanup_add precedent; handlers cannot raise (Mojo lifecycle rule)

    def reset(mut self) -> None:
        # run handlers reversed -> release surplus blocks to pool -> offset=0; epoch+=1

    def deinit(mut self, owned self):      # final: ALL blocks return to pool
        ...
```

> **Pool trait** (so components can slot in specialized pools without a general allocator):

```mojo
trait CorePool:
    fn capacity(self) -> Int
    fn in_use(self) -> Int            # for gauges (R5/M5)
    fn clear(mut self) -> None        # teardown only

struct SlotPool[T: AnyType](CorePool):   # fixed-shape objects: Connection, ring slots, header bufs
    # free list of T slots; optional pre-construction (slab object caching)
    def acquire(mut self) -> Result[Pointer[T], ArenaError]: ...
    def release(mut self, slot^) -> None: ...   # same-core only; debug: canary check + poison
```

> **Ownership table (normative):**

| Object | Owner | Allocated from | Freed when | Error/cancel path |
|---|---|---|---|---|
| Process-static tables (callsites, config, routes) | Process | comptime/static | Never | n/a |
| Block_Pool reservation | Core (per core) | Startup reservation | Core teardown | Startup failure fatal |
| Block | Arena holding it | Block_Pool | Arena reset (surplus) / arena deinit / connection close | Reset path identical on cancel |
| Request_Arena | Reactor's request runner (the ONE owner) | Connection_Arena? no — its own base Block from pool | Reset at completion: success, error, or cancel — same code path | Same |
| Connection_Arena | Reactor (connection owner) | Block_Pool | Connection close; blocks → pool | Same as close |
| Connection struct | Slot_Pool slot | Slot_Pool | Released to pool at close | Release at close |
| Read/ring buffer (provided) | Ring → current request between CQE and return | Ring allocation | Returned to ring at parse-complete/request end; never freed while ring lives | Returned on cancel |
| SQE target buffer (write) | Connection tier | Connection_Arena/pool | After write CQE reaped | After CQE or SQE cancel |
| HTTP parse views (`StringSpan`) | Borrow read buffer | n/a (views) | Die at request-arena reset / buffer return | Request runner owns reset |
| Route match result, params storage | Request_Arena | Request_Arena | Reset | Same |
| Request body | Owned by handler (`var`, `^`-transferred) | Request_Arena or streamed | With request arena unless copied out by handler | Same |
| ORM wire buffer | Connection | Connection tier | Cursor close / connection recycle (R3 A1) | On query error |
| ORM entities (retained) | Identity map slots | Request/Connection arena | Session end / arena reset (R3 A2) | Session teardown |
| Response buffer | Request, then io_uring | Slot_Pool (fixed-size) or arena for large | After write CQE / cancel | Same completion path |
| Log record slot | Ring | Ring allocation | Slot reused after flusher consumes (R5 INV-L3) | n/a (drop-counted) |
| Background-task message | Receiver's queue slot | Receiver-owned | Consumed by worker | Queue teardown |
| Cross-core message payload | Receiver (copied) or transferred `^` | Receiver-owned storage | Receiver's rules | Never sender-arena pointers |
| Foreign_Box (opt-in) | Home core | Home core pool | Home core drains return ring, runs `deinit` there | Home-core drain at teardown |

### 3.3 Invariants (normative)

> - **INV-M1 (single owner):** every arena, pool, and ring has exactly one owning core; its memory is allocated and freed on that core.
> - **INV-M2 (one resetter):** an arena is reset by its registered owner only — never concurrently, never re-entrantly.
> - **INV-M3 (no cross-core pointers):** pointers into core-owned memory never cross cores; cross-core payloads are owned transfers or copies (Seastar law).
> - **INV-M4 (SQE liveness):** every buffer referenced by an in-flight SQE outlives that SQE's CQE; request arenas are never SQE targets.
> - **INV-M5 (view scoping):** every view's lifetime is contained in its buffer's epoch; tier escapes copy.
> - **INV-M6 (no hidden heap):** every hot-path allocation site draws from a budgeted pool/arena; unaccounted allocation is a spec violation (measured in E1).
> - **INV-M7 (reset completeness):** the completion path (success/error/cancel) runs all cleanup handlers exactly once, then resets; reset is idempotent.
> - **INV-M8 (bounded memory):** worst-case RSS is derivable from configuration constants (Req 6.2); every counter in the formula is enforced.

### 3.4 Correctness properties (testable)

> - **P-M1:** For any sequence of requests including failures and cancellations, the owning core's Block_Pool high-water mark converges to its steady-state value (no leak across reset boundaries) — property test with fault injection.
> - **P-M2:** After `reset()`, `offset == 0`, handlers list empty, surplus blocks returned; `epoch` incremented exactly once per reset.
> - **P-M3 (debug):** any view whose epoch mismatches its buffer's arena epoch faults deterministically when accessed through view APIs.
> - **P-M4 (debug):** canary corruption between adjacent allocations is detected at reset (randomized allocation/order fuzz).
> - **P-M5:** 0 heap allocations per request on the reference workload (fit-in-arena); measured via allocation-counting harness (E1).
> - **P-M6:** under saturating load with shed enabled, RSS stays within `Budget` formula bounds ±10% [design tolerance] for 30 minutes.
> - **P-M7:** every CQE's buffer is either still unreturned-and-owned by its request, or returned exactly once (no double-return; ring state machine property test).
> - **P-M8:** log/span ring slots never contain pointers into request arenas (R5 INV-L1/L2 verification harness — scan slot bytes for arena-range addresses in debug).

### 3.5 Per-component guidance

**Reactor (Components 1–2):**
- Provided buffer rings sized `ring_depth = C × expected_concurrency_per_conn`; buffers never freed at runtime.
- Request runner owns the Request_Arena end-to-end: create (acquire base block) → run pipeline → completion path (success/error/cancel) resets and returns.
- Registered buffers (fixed set) for SQPOLL steady state: their lifetime is ring-lifetime — the trap from `useful_info.md` becomes structurally impossible.
- epoll fallback path: the drain loop copies kernel socket reads into the same ring-buffer discipline (read-into-ring-buffer via `read()`), keeping downstream lifetimes identical.

**HTTP (parser/router/handler):**
- Parser views (`StringSpan`) borrow the current read buffer; parse metadata (offsets, header table) lives in the Request_Arena. Split-packet resumption: accumulate into the Connection_Arena buffer (NOT the request arena) until headers complete — request arena creation happens at header-complete, per-request.
- Body: `var`-owned by the handler; ≤ arena cap buffered; larger bodies stream via the pool path (nginx large-list analog). 100-Continue evaluated before arena growth (rough_plan_server already specifies this).
- Handler signature (1.2.0 spelling): `def handler(imm req: Request, mut ctx: Context, body: var Body) -> Result[Response, HttpError]` — request viewed, context mutated in place, body owned.

**ORM (consistency with R3/A1+A2):**
- Wire buffer: connection tier. Hydration: scalars in-register into arena entities; variable-size values copied into the arena; zero-copy only inside the scoped cursor. Identity map owns arena slots via write-barrier accessors (R3/A2). Session arena = Connection_Arena-adjacent tier or its own arena instance — same primitive.

**Logger (consistency with R5/INV-L1..L6):**
- Log slots from a per-core ring (Slot_Pool-managed); dynamic values copied at slot-write; only callsite-static bytes borrowed; slots cross cores as bytes — INV-M3 satisfied by construction. The arena design must NOT be used for log payload storage (the old "Photon bumps the request arena" idea in rough_plan_server §7.3 is **superseded** — the request arena is gone before the flusher drains; this was R5's F3).

**Per-core pools & NUMA:**
- Startup: reserve per-core memory (amount = Budget formula), bind each reservation to its core's NUMA node via FFI (`mbind`/`numa_alloc_onnode`) — **V2**; V1 gets correctness (per-core pools, INV-M3) which captures the dominant win (mimalloc/tcmalloc evidence: thread-locality first, NUMA second).
- False sharing: 64-byte-align only per-core pool/ring/metric hot words (heads, tails, counters) — `@register_passable` structs plus explicit padding attributes; do not 64-align request allocations (D9).

### 3.6 Reconciliation ledger (what changes in existing docs when this spec merges)

| Document | Change |
|---|---|
| `.kiro/specs/sweet-api-framework/design.md` Model 3 | Replace with pointer to sweet-memory; Model 3's `raises` alloc → `Result[Span, ArenaError]`; add owner-per-arena invariant; Mojo 1.2.0 vocabulary |
| `.kiro/specs/sweet-api-framework/requirements.md` Req 7.6 | Restate: "≤1KB non-arena heap per typical request (target 0); request arena default 8KB soft / 64KB hard" |
| Req 9.6 | Restate: "per-core block/slot pools; per-request arenas carved from them" |
| Req 222/323/326 (logger arena / 500-on-exhaustion / reset-on-error) | Logger arena clause superseded by R5 slot model; 323/326 retained, owner named (request runner) |
| `docs/rough_plan_server.md` | Borrowed/inout/owned prose → 1.2.0 conventions; 8KB arena → budget constants; Photon arena-bump logging superseded by R5 |
| `docs/rough_plan_blitz.md` | V1 NUMA ambition re-scoped (V2); V5 LSA → non-goal with revisit trigger; SMP Destructor → INV-M3 + optional Foreign_Box |
| `.kiro/specs/mojo-orm/design.md` ArenaAllocator | Adopt sweet-memory Arena (Layout-based blocks, Result errors, handlers); A1/A2 remain as-is |

---

## 4. Risk register

| ID | Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|---|
| R-M1 | Views escape an arena reset (use-after-reset) — Mojo 1.2.0 cannot prove it for Pointer-rooted views | Medium (the #1 correctness risk) | Critical (silent corruption) | INV-M5 copy-out rules; named view APIs; debug epoch checks + poisoning (P-M3/M4); narrow the surface (§2.6) |
| R-M2 | SQE references a reset/reused buffer (io_uring trap) | Medium before INV-M4 is enforced | Critical (kernel writes into freed memory) | Buffers never from request arena; registered buffers ring-lifetime; P-M7 ring state-machine test |
| R-M3 | Arena exhaustion under burst (cap too small) degrades to 500s | Medium | Medium (latency/availability) | Budget formula + admission watermarks (Req 6); arena cap per route profile; E3 measurement |
| R-M4 | Cleanup-handler leaks: developers store resource-owning structs in arenas without registering handlers | Medium | High (leaks under load) | Type-level: arena alloc requires `AnyType` trivial OR documented; debug leak-check at connection close (pool high-water convergence P-M1) |
| R-M5 | Single fixed ring/buffer ring sized wrong → ENOBUFS storms or memory over-commit | Medium | Medium | Sizing from C × watermark; ENOBUFS counters + shed policy; load drill E5 |
| R-M6 | Mojo std.memory API churn (`alloc(Layout)` deprecation path, `@stable` gaps) breaks the arena implementation | Medium | Medium (migration tax) | Pin `>=1.2.0,<1.3.0` (R1); wrap std.memory behind sweet.memory (single import point); audit `@stable` badges (R1 §5.3) |
| R-M7 | Origins/interior-mutation diagnostics insufficient today → compile-time safety claims over-promise | High (documented experimental) | Low (if spec is honest) | Spec claims only runtime guarantees; compile-time tier marked version-dependent (Experiment E2) |
| R-M8 | Foreign_Box (if adopted) misused to smuggle arena pointers cross-core | Low (opt-in, default unused) | High | V1 default: do not ship; if shipped, deinit asserts home-core ownership; debug scan P-M8 |
| R-M9 | Reconciling Req 7 "<1KB" marketing claim with real budgets creates stakeholder friction | Low | Low | Restated budgets with measurement plan (E1); label estimates |
| R-M10 | NUMA work (V2) lands before per-core discipline is proven, hiding INV-M3 violations | Low | Medium | Order: INV-M3 correctness first (V1), NUMA binding second (V2); eBPF/perf cross-core-free audit (E6) |

---

## 5. Open questions & experiments

1. **E1 — Allocation-counting baseline (feeds P-M5/Req 26).** Method: build a counting shim over the hot path (interpose via sweet.memory single import point; or `perf` malloc probes / heaptrack on the reference binary): count and total bytes for (a) current `src/sweet/server/tcp.mojo` path (fresh `UnsafePointer.alloc` per read — already known to violate), (b) arena-based pipeline. Reference workload: 1KB JSON request/response, keep-alive, 10^6 requests. Expected [est.]: (a) ≥3 allocs + ~2–4KB heap per request; (b) 0 heap, ≤8KB arena bump, reset <50ns. Acceptance: (b) = 0 heap allocs.
2. **E2 — Compile-time safety depth at 1.2.0.** Method: write the arena + view APIs; attempt six misuse programs (view escapes scope; view held across reset; arena copied; handle dropped; alloc without bounds use; cross-core pointer via closure capture). Record which are compile errors (origins/linear types) vs runtime-detected vs silent. Output: the honest guarantee table for the spec (feeds R-M7) and a feature-probe note for the 1.3 pin bump.
3. **E3 — Arena sizing/profile study.** Method: instrument peak-offset distribution per route across synthetic workload mixes (tiny JSON, large JSON, file upload, streaming); derive per-route budget classes; verify the 8KB soft/64KB hard defaults. Expected [est.]: 80%+ of typical API requests ≤8KB.
4. **E4 — Reset cost microbenchmark.** Method: bump-alloc N objects, reset, × 10^7, vs malloc/free baseline vs tcmalloc via FFI (control). Expected [est.]: reset ~10ns single-block; block return ~20–50ns; malloc/free 20–100ns each. Output: numbers for Req 7 restatement.
5. **E5 — Overload drill.** Method: saturate with slow clients (slowloris profile) and bursty clients beyond C and W; assert shed counters increment, RSS within Budget ±10%, ENOBUFS handled, no 500-spam from arena exhaustion. Validates Req 6 and P-M6.
6. **E6 — Cross-core-free audit tooling.** Method: perf/eBPF watch for `free()`-family calls attributed to a different CPU than the allocation site (mimalloc-style instrumentation or pool-local asserts); run the full test suite + load. Exit criterion: zero cross-core frees (INV-M3). This is the standing regression gate for the ownership law.
7. **E7 — Provided-ring vs per-connection buffers bake-off.** Method: implement both receive paths behind the reactor trait; measure p50/p99 and CPU at 10^5 conn-scale on loopback; multishot recv vs single-shot per connection. Decision feeds reactor Components 1–2; the ownership rules (Req 4) are identical in both.
8. **Open question for the toolchain (mirror R1 §5):** does `Span`/`ref` origin tracking reject holding a view across a mutation of the arena struct (reset) in practice at 1.2.0, given experimental interior origins? E2 answers it; if yes, promote INV-M5 partially to compile-time in the spec.

---

## Appendix — Source index

**Local (read, not modified):**
- `.kiro/specs/sweet-api-framework/design.md` (Model 3 ~1350–1381; main pipeline pseudocode ~1415+), `requirements.md` (Req 7 ~122–133; Req 9.6 ~162; Req 323/326; arena metrics ~378)
- `docs/rough_plan_server.md` (ownership prose ~20–26; arena/false-sharing ~68–76; String View Router ~295–299; FD-indexed state ~341–343; watermarks/timing wheel ~281–287; Photon arena bump ~729–736)
- `docs/rough_plan_blitz.md` (NUMA arenas ~31–37, 76; LSA ~124–128, 360–364; SMP Destructor ~162–167; foreign_ptr discussion ~111, 122)
- `.kiro/specs/mojo-orm/design.md` (ArenaAllocator ~1059–1124)
- `docs/useful_info.md` (io_uring Memory Lifetime Trap ~171)
- `src/sweet/memory/arena.mojo` (stub, 1 line); `src/sweet/server/tcp.mojo` (libuv skeleton; per-read heap alloc at alloc_callback ~53–56); `src/sweet/logging/{queue,worker,logger}.mojo` (per R5 defect ledger); `src/sweet/http/parser.mojo` (stub); `src/sweet/reactor/io_uring.mojo` (stub); `src/sweet/client/pool.mojo`
- Sibling reports (binding): `docs/research/01-mojo-toolchain-verification.md`, `docs/research/03-orm-deep-dive.md`, `docs/research/05-observability.md`

**Web primary sources (accessed 2026-11-28):**
- PostgreSQL: [Extending SQL: C functions (palloc freed at transaction end)](https://www.postgresql.org/docs/current/xfunc-c.html) · [SPI memory management (context destroy releases all)](https://www.postgresql.org/docs/current/spi-memory.html)
- nginx: [ngx_palloc.c](https://github.com/nginx/nginx/blob/master/src/core/ngx_palloc.c) · [Development guide (pool-freed-on-destroy)](https://nginx.org/en/docs/dev/development_guide.html) · [core module: worker_connections 512 default](https://nginx.org/en/docs/ngx_core_module.html)
- Seastar: [Memory allocation (per-thread division; free-on-owning-thread; foreign_ptr destroys on home shard)](https://docs.seastar.io/master/split/24.html) · [seastar::memory namespace](https://docs.seastar.io/master/namespaceseastar_1_1memory.html)
- ScyllaDB: [1M ops/s (two allocators: Seastar + LSA for memtable/cache; lsa counters)](https://www.scylladb.com/2015/09/22/watching_scylla_serve_1m) · [Seastar issue #193 (LSA for caches filling memory budget)](https://github.com/scylladb/seastar/issues/193) · [Database Performance at Scale excerpt (LSA vs pool trade-off)](https://www.scylladb.com/2024/11/04/database-internals-optimizing-memory-management)
- mimalloc: [MSR-TR-2019-073 (ASPLOS 2019)](https://www.microsoft.com/en-us/research/wp-content/uploads/2019/06/mimalloc-tr-v1.pdf) · [MSR blog 2026-05 (theaps, 64KiB pages, 3 free lists, cross-thread CAS, ~12K LoC, NoGIL CPython)](https://www.microsoft.com/en-us/research/blog/mimalloc-a-high-performance-scalable-memory-allocator-for-the-modern-era/) · [mimalloc repo](https://github.com/microsoft/mimalloc)
- tcmalloc: [Design doc (60–80 size classes; transfer cache "rapidly flow between two different CPUs"; per-CPU rseq caches)](https://google.github.io/tcmalloc/design.html)
- jemalloc: [issue #2757 (cross-thread dealloc growth)](https://github.com/jemalloc/jemalloc/issues/2757) · [cross-thread free ~1.97× retention experiment](http://www.include.gr/writing/rust-heap-fragmentation.html)
- Slab: Bonwick, [The Slab Allocator (USENIX 1994)](https://www.usenix.org/legacy/publications/library/proceedings/bos98/full_papers/bonwick/bonwick.pdf) · Bonwick & Adams, [Magazines and Vmem (USENIX 2001)](https://www.usenix.org/events/usenix01/full_papers/bonwick/bonwick_html/bonwick_html/index.html)
- io_uring: [io_uring_provided_buffers(7) (kernel consumes on arrival; return via buf_ring_add/advance; -ENOBUFS)](https://manpages.ubuntu.com/manpages/resolute/man7/io_uring_provided_buffers.7.html) · [io_uring_prep_recv_multishot(3) (IOSQE_BUFFER_SELECT; CQE takes a buffer; IORING_CQE_F_MORE)](https://man.archlinux.org/man/io_uring_prep_recv_multishot.3.en)
- Bun: [oven-sh/bun issue #40332 (Bun.Region scoped arenas; per-HTTP-request lifetimes)](https://github.com/oven-sh/bun/issues/40332) · [bun repo](https://github.com/oven-sh/bun)
- Mojo: [Ownership cheat sheet (one owner; ref origins; ^ transfer; lifecycle constraints)](https://mojolang.org/docs/reference/cheat-sheets/ownership) · via R1: 1.2.0 std.memory (`alloc(Layout)`/`Allocation`/`Pointer`), stability policy, roadmap (origins ⬜)

*Report ends. All external citations accessed 2026-11-28. No files outside `docs/research/02-memory-architecture.md` were created or modified; nothing under `.kiro/`, `src/`, or other `docs/` content was touched.*
