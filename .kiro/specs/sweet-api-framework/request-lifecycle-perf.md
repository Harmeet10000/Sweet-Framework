# Request Lifecycle Performance Architecture & Flare Adoption Blueprint

[Architectural review](requirements.md#architectural-review)

**Status:** Normative performance specification · **Toolchain:** Mojo `>=1.3.0,<1.4.0` ([S1](mojo-stability.md) holds Mojo implementation; [N1](native-migration.md) requires pure-Mojo runtime and libraries).
**Authority:** Operationalizes **Laws L5–L9, L11** of [philosophy.md](philosophy.md), [operation-ir.md](operation-ir.md), [execution-model.md](execution-model.md), and [Sweet Memory](../sweet-memory/design.md) across every nanosecond of a request's 10 µs CPU budget (100,000 req/s/core stretch target in [implementation-roadmap.md](implementation-roadmap.md)).

---

## 1. The 10 µs Budget Breakdown

At 100,000 completed requests/s on one pinned physical core, the **entire on-core CPU budget is 10,000 ns**. Every L3/DRAM miss (~80 ns), unnecessary syscall (~400–800 ns), `memset` zero-fill, or heap allocation (~50–100 ns) directly taxes goodput and p99.9 tail latency (Bakhvalov, *Modern CPUs*; Sites, *Understanding Software Dynamics*; Enberg, *Latency*).

```text
NIC RX Queue ──► [S1] Accept / eBPF Steering / PROXY v2
             ──► [S2] Reactor Batch + 4-Slot Software Prefetch Lookahead + Tick Submit
             ──► [S3] 64B SoA HotConnMeta + Lazy IdleDeadline + Intrusive TimerWheel
             ──► [S4] LUT + SIMD Framing + Framing-Only Hot Header Bitmask (Zero Dict)
             ──► [S5] Hybrid .rodata Static MPH + Flat 16B DFS Radix + Stack Captures
             ──► [S6] L1i-Resident (<4 KiB) Fused Validate-While-Parse + Applicative Errors
             ──► [S7] Detached-Arena 256B PendingSlot + Generational Waker + _FIRING Watchdog
             ──► [S8] Direct-to-Wire PG Binary->JSON + Sync-Delimited Pipelining + PgPoolLedger
             ──► [S9] 128B Headroom TX Slabs + 2-Entry iovec + DateCache + Jeaiii/Ryu + .rodata Errors
             ──► [S10] 2 MiB HugePage .text.sweet.hot + Cold Outlining + Wide Events + Flight Recorder
```

---

## 2. All Ten Request-Lifecycle Performance Stages (Normative Specification)

### Stage 1 — Ingress, Accept, eBPF Steering & Edge PROXY Protocol
- **Problem Solved:** Default `SO_REUSEPORT` hashes by 4-tuple, causing cross-core `sk_buff` cache-line bounces (NIC IRQ core ≠ worker core), bursty p99 fairness collapses (Flare measured ~1.7 s p99 spikes), and process-global `files_struct` spinlock contention under high connection churn.
- **Tier-0 Baseline:** Nonblocking `accept4` with shared-listener `EPOLLEXCLUSIVE` vs per-worker `SO_REUSEPORT` (frozen by V1.3 A/B, DR-29) + optional cache-line-padded **Accept Balancer** (adapted from Flare `flare/runtime/_balance.mojo`: `_W_LOAD` and `_W_PENDING` separated by 64 bytes to prevent false sharing, `_FLOOR = 4` + `mine - best_load <= 1` hysteresis, fixed with `pause` backoff and `Ordering.RELEASE` unlock).
- **Tier-1 Hardware Fast Path:**
  1. **Direct-to-Fixed-File Multishot Accept (`IORING_OP_ACCEPT` + `IORING_FILE_INDEX_ALLOC`)**: Accepted sockets enter the worker's private `io_uring` fixed-file table directly, bypassing the global Linux POSIX fd table and `files_struct` locks completely.
  2. **Symmetric RSS + `SO_ATTACH_REUSEPORT_EBPF`**: Pin NIC RX queue `i` → Core `i`; eBPF `SK_REUSEPORT` steers via `bpf_get_smp_processor_id()` so packets stay in one core's L1/L2 from NIC DMA to TX.
  3. **Unlinkable QUIC-LB SCID Steering ([sweet-http3](../sweet-http3/design.md))**: Encrypt `worker_id` inside server-chosen QUIC Connection IDs via 4-round Feistel / SipHash-2-4 (eliminating Flare's rejection-sampling loop and non-power-of-two `hmac[0] % workers` modulo bias); eBPF `SK_REUSEPORT` decrypts DCIDs in ~15 ns before socket enqueue, preserving zero cross-core forwarding across Wi-Fi/5G client IP migrations.
  4. **Zero-Alloc PROXY Protocol v1/v2 Edge Ingress**: When deployed behind trusted edge TLS terminators (Envoy/HAProxy/Cloudflare), parse PROXY v2 binary headers directly into `UInt32`/`UInt128` IPv4/IPv6 addresses with **zero string formatting or allocation** (eliminating Flare `proxy_protocol.mojo:488–538`'s binary→string→reparse bug).

### Stage 2 — Reactor Loop, Syscall Batching & 4-Slot CQE Software Prefetch Pipeline
- **Problem Solved:** Naive `epoll` loops pay 4 syscalls/request (`epoll_wait` → `recv` → `epoll_ctl(OUT)` → `epoll_wait` → `send` → `epoll_ctl(IN)`), and CQE batch loops stall 300–400 ns/packet on L3/DRAM pointer chases (`HotConnMeta` → `recv_slab` → `SchemaDesc`).
- **Tier-0 Baseline (`epoll`):**
  - Level-triggered `epoll` with **optimistic inline `send()`** immediately after serialization + **3-cycle inline keep-alive drain** (adapted from Flare). Arm `EPOLLOUT` *only* on `EAGAIN` (partial write / slow reader) and disarm immediately once drained (zero idle spin for SSE/WS). Drops steady-state syscalls from **4 → ~1** per keep-alive request.
- **Tier-1 Hardware Fast Path (`io_uring`, Linux 6.1+ / 6.10+):**
  - Enable `IORING_SETUP_SINGLE_ISSUER | IORING_SETUP_DEFER_TASKRUN | IORING_SETUP_COOP_TASKRUN` (eliminates ring locks and cross-CPU IPI storms).
  - **Provided Buffer Rings + Multishot `recv` + `IORING_RECVSEND_BUNDLE` (6.10+)**: Batch buffer returns via `_pbuf_ring_add` (using aligned `UInt64`/`UInt32`/`UInt16` stores) + one `Atomic[UInt16].store[Ordering.RELEASE]` tail publish (adapted from Flare `_pbuf_ring.mojo:124–135`), governed by a pure sans-I/O `_bufring_ledger` conservation law (`return_buf == has_buf` across ALL completion arms so stale CQEs can never leak buffers into `-ENOBUFS`).
  - **Canonical 64-Bit Bit-Packed `user_data` (owned by [operation-ir.md](operation-ir.md) & [sweet-memory](../sweet-memory/design.md)):** `(op_kind: 8b | generation: 32b | slab_index: 24b)` with `generation != 0` (`generation == 0xFFFF_FFFF` quarantines the slot permanently; 16-bit generations are forbidden due to 655 ms LIFO wraparound). Eliminates secondary lookup tables, prevents ABA slot reuse, and stays safe under 5-level paging (LA57).
  - **Two-Stage CQE Software-Prefetched Pipeline (Chosen Ones Frontier):** Over every CQE batch (or `recvmmsg` datagram batch) of size `B` (default cap 64):
    - *Stage 2a (Lookahead `i + 4`):* While framing/dispatching item `i`, issue hardware prefetches (`prefetcht0`) for `HotConnMeta[slot_{i+4}]` and `recv_slab[i+4]` — hiding ~80 ns DRAM fetch latency underneath ALU/SIMD work. (Optional `SchemaDesc` lookahead applies only in two-pass batch mode where framing+routing runs before dispatch, and is gated by end-to-end measurement.)
    - *Stage 2b (Write-Combine Tick Flush):* Never interleave `io_uring_enter` or `sendmmsg` per request inside the batch; accumulate response SQEs and submit the entire batch in **one kernel transition at tick end**, exporting `sweet_io_sqes_submitted / sweet_io_submits` (Platformatic F-L2).
  - **`IORING_OP_SEND_ZC` (≥ 4 KiB / Broadcast Slabs):** Track both subscriber `refcount` AND `pending_zc_notifs` until `IORING_CQE_F_NOTIF` arrives (`INV-M4`).

### Stage 3 — SoA Connection Layout, Lazy `IdleDeadline` & Intrusive `TimerWheel`
- **Problem Solved:** Mixed hot/cold connection structs pollute L1d; per-request timer cancel/re-insert churns timer buckets; Flare's `timer_wheel.mojo` copies `List[UInt64]` on every millisecond tick even when empty.
- **Specification:**
  - **Structure-of-Arrays (SoA) Connection Table:**
    - `HotConnMeta[slot]` — **strictly 64 bytes (1 cache line)**: `fd_or_fixed_idx`, `generation`, `proto_tag`, `flags`, `IdleDeadline(deadline_ms, armed_ms)`, `rx_off`, `rx_end`, `tx_off`, `tx_end`, `active_pending_slot`.
    - `ColdConnState[slot]` — separate slab: peer address, TLS context, H2/H3 `StreamSlab`, diagnostic metadata.
  - **Lazy `IdleDeadline` (16 B inline value, adapted from Flare `idle_deadline.mojo`):** Keep-alive activity updates `deadline_ms` with one L1d store and touches the timer wheel **zero times** while `armed_ms <= deadline_ms`.
  - **Zero-Alloc Intrusive `TimerWheel`:** Fixed-capacity core-local arena slots linked by `UInt32` intrusive next/prev indices (1 ms tick, 2048 slots + overflow wheels) — **0 allocations per schedule, cancel, or empty tick** (eliminating Flare `timer_wheel.mojo:219`'s per-tick `.copy()`).

### Stage 4 — Branchless LUT + SIMD Framing & The "HeaderMap PHF Paradox" Correction
- **Problem Solved:** Byte-by-byte parsing with `Dict[String, String]` header allocation destroys the 10 µs budget. **Crucial empirical finding from auditing Flare (`flare/http/header_phf.mojo:119–125`):** pre-hashing all ~70 standard HTTP headers into a side-channel `List[Int]` *regressed* throughput by `-2.8%` to `-6.8%` because 90% of requests only ever read 1–2 headers!
- **Specification:**
  - **Single 256-Byte `.rodata` Byte-Class LUT + Parametric SIMD-32/64 Scan:** Use Flare's `pack_bits` + `count_trailing_zeros` + `bits &= bits - 1` (Kernighan bit-clear) over `Span[UInt8]` (`_scan.mojo`), anchored on LF (`p[pos-1] == 10`) with `_CONTENT_LENGTH_MAX_DIGITS = 18` anti-smuggling bounds. Reject malformed/smuggling frames before touching any arena.
  - **1-Instruction Method Decode:** Load first 4–8 bytes as `UInt64` → 1-byte `Method` enum.
  - **Framing-Only Hot Header Bitmask (Replacing Full-PHF & `Dict`):** During the single framing pass, capture ONLY the framing-critical & core-middleware headers (`Host`, `Content-Length`, `Transfer-Encoding`, `Connection`, `Authorization`, `Content-Type`, `Traceparent`, `Cookie`, `Upgrade`, `Last-Event-ID`) via SWAR lowercase masks into a fixed compact index array + `UInt16` presence bitmask (1-cycle L1 read). All other headers remain as raw 8-byte `(name_off: UInt16, name_len: UInt16, val_off: UInt16, val_len: UInt16)` descriptors referencing the receive slab (`Single-Span RequestView[origin]` idiom from Flare `request_view.mojo:112–203`) — zero `Dict`, zero eager string allocation!
  - **H2/H3 Static Table Fast Path:** HPACK indices 1–61 and QPACK indices 0–98 map straight to `KnownHeaderId` with zero hashing; H2/H3 Huffman uses `.rodata` root/canonical tables (NO per-call `materialize` stack copy!) with 64-bit bulk accumulator refill.

### Stage 5 — Hybrid `.rodata` Router (Static MPH + Flat 16B DFS Radix) & Stack Captures
- **Problem Solved:** Pointer-chasing radix trees cause 4–8 cache misses; unrolled `comptime for` routers blow up L1i at 500–1,000 routes.
- **Specification:**
  - **Tier 1 (Exact Static Routes):** `.rodata` Minimal Perfect Hash (or length-bucketed SWAR switch) → 1 hash + 1 SIMD `memcmp` → O(1).
  - **Tier 2 (Parameterized & Wildcard Routes):** Pointer-free, DFS-ordered flat `Array[CompactNode]` (**16 bytes/node = 4 nodes per cache line**, `UInt16` child offsets), partitioned by `(method_bitmask, first_static_segment)` with strict literal > nonempty-param > terminal-wildcard precedence (`SW203` on conflict).
  - **Zero-Dict Captures + Sucrose Usage Mask:** Populate stack `StaticTuple[CaptureSpan, MAX_PARAMS]` (`(off: UInt16, len: UInt16)`); decode integer captures via SWAR straight into registers; skip query/cookie/body work completely when `OperationSpec.usage_mask` marks them unread.

### Stage 6 — L1i-Resident Fused Validate-While-Parse JSON & Applicative Error Accumulation
- **Problem Solved:** 2-pass DOM-then-validate wastes RAM/CPU; full per-route monomorphization explodes L1i; monadic validation stops at the first error (forcing clients/agents into N round-trips!).
- **Specification:**
  - **Profile-Stratified Hybrid Lowering ([operation-ir.md](operation-ir.md) §5):** Default Tier-A compiles `Ref:Rain`-interned `SchemaNode`s into compact `.rodata` descriptor bytecode executed by **ONE permanently L1i-resident (`< 4 KiB`) SIMD/SWAR engine**; selective Tier-B specializes top-K `@hot`/PGO routes within `.text.sweet.hot`'s hard cap.
  - **Single-Pass Validate-While-Parse:** SIMD-64 Stage-1 structural bitmasks (`quotes`, `escapes`, `delimiters`, `utf8_valid`) → direct field-jump into Mojo struct memory offsets with inline constraint checks; unescaped strings bind as zero-copy `StringSpan` (`INV-M5`).
  - **Applicative Error Accumulation (FP in Scala 2e Ch. 12 `Validated`):** Independent field/parameter constraints accumulate ALL violations (up to `max_errors = 32`, zero raw input echo; rendered `{pointer, code, expected}` RFC 9457 `errors[]` capped at `<= 4 KiB`) in ONE single pass rather than failing on the first invalid field, while dependent sequential stages (`Auth -> Handler`) remain monadic short-circuiting.
  - **Exact Mirror Output Projection:** Response schemas emit only declared non-`@secret` fields via compiled projection masks (< 2% overhead target).

### Stage 7 — Detached-Arena 256B `PendingSlot`, Generational `Waker` & 3-State `_FIRING` Watchdog
- **Problem Solved:** Pinning 64 KiB `RequestArena`s across 10,000 parked DB/HTTP waits burns 640 MiB/core; naive 2-state cancel watchdogs suffer cancel-after-reuse races.
- **Specification:**
  - **Detach Before Park (Law L6):** Compact ONLY surviving owned `ParkSafe` continuation state (`user_id`, `TraceContext`, `conn_slot + gen`, `deadline_ms`) into a **256-byte `PendingSlot`** from the worker's `SlotPool` (silent overflow > 256 B into `BlockPool` is forbidden by `SW210`; larger continuations must declare explicit `BudgetedPark(blocks)`), and **reset the 64 KiB `RequestArena` immediately before parking** (`~2.5 MiB` vs `640 MiB` at 10k concurrent waits/core).
  - **Sans-I/O Park Ledger + Generational `Waker(slot_idx: UInt32, gen: UInt32)` (adapted from Flare `_park_ledger.mojo`):** Fixed-capacity slab arrays (no `Dict`/`List` churn), 1-bit `queued` wake coalescing, zero-alloc `swap()` ready-queue handoff, and `SeqCst` `sleeping`-flag-gated `eventfd` for cross-core wakes.
  - **3-State Lock-Free Watchdog (`_FIRING = -1`, adapted from Flare `watchdog.mojo`):** Cooperative timeout watchdogs use `deadline -> _FIRING (-1) -> 0` CAS with `_settle()` and saturated `_deadline_after` arithmetic so a preempted watchdog can NEVER cancel a reused slot.
  - **Stack-Safe Trampolined State Machines (FP in Scala 2e Ch. 13):** Multi-step async effect chains (`Auth -> Cache -> DB -> Enqueue`) step via an explicit tag-dispatched state loop inside `PendingSlot.poll()` — zero stack growth across arbitrarily long chains.

### Stage 8 — Direct-to-Wire DB→JSON Transcoding, Sync-Delimited PG Pipelining & `PgPoolLedger`
- **Problem Solved:** `PG wire -> Entity struct -> Identity Map -> JSON String -> HTTP buffer` executes 3–4 redundant copies; single-query round trips cap loopback throughput.
- **Specification (detailed in [mojo-orm/design.md](../mojo-orm/design.md)):**
  - **Direct-to-Wire Read Projection (`read_only_projection`):** Operations declared read-only with a direct schema projection stream PostgreSQL **binary wire columns** directly into the outbound HTTP `HeadroomSlab`'s JSON writer — skipping both entity hydration and the Identity Map.
  - **Sync-Delimited Extended-Protocol Pipelining:** 3 fixed per-connection queues (`pending / sent / active`) with per-unit `Sync` error isolation + `submittedNamedStatements` in-flight `Parse` dedup, flushed once per reactor tick.
  - **Pure Sans-I/O `PgPoolLedger` (adapted from Flare `pg/_pool_ledger.mojo`):** Clock-injected accounting kernel (`open == idle + leased`, monotonic non-reused call IDs preventing double-return, exponential reconnect backoff `50 ms -> 1,000 ms`, combined `idle_timeout_ms` + `max_lifetime_ms` retirement), elevated in Sweet with `UInt64` idle bitmasks and circular ring waiter queues (replacing Flare's `List.pop(0)` O(W) shift) + single-pass `_begin_msg`/`_patch32` binary wire encoding directly into TX slabs.
  - **Resource-Safe Pull Streams (`Pull[Row, SessionScope]`, FP in Scala 2e Ch. 15):** Streaming DB cursors automatically issue `PortalClose` / return the connection on early HTTP client disconnect or `Abort`.

### Stage 9 — 128B Headroom TX Slabs, 2-Entry `iovec`, `DateCache`, Jeaiii/Ryū & `.rodata` Error Slabs
- **Problem Solved:** String concatenation in response serialization (`response.mojo`) allocates 10+ times and enforces size limits only *after* allocating; multi-wire WS/SSE fan-out copies frames per subscriber; `List.resize(n, 0)` triggers redundant `__memset_avx2`.
- **Specification:**
  - **128-Byte `sk_buff`-Style Headroom Write Slabs:** Serialize response payload directly into `tx_slab[128 .. budget_end]` (enforcing `reply_cap_bytes` *during* write — overshoot is structurally impossible), then prepend framing backwards into `tx_slab[128 - hdr_len .. 128]`:
    - *HTTP/1.1:* Pre-baked per-operation `.rodata` status+headers prefix + 29-byte inline `DateCache` (`Array[UInt8, 32]`, Hinnant branch-free civil date refreshed 1×/sec per core, adapted from Flare `date_cache.mojo`) + `Content-Length` via backwards cursor `_put_int`.
    - *HTTP/2:* 9-byte `DATA` frame header (+ `HEADERS` ahead).
    - *HTTP/3:* QUIC varint `DATA` header (`emit_response_split` pattern).
    - *WebSocket:* 2/4/10-byte RFC 6455 header.
  - **Immutable Multi-Wire Shared Broadcast Slabs + 2-Entry `iovec`:** For WS/SSE fan-out across H1+H2+H3, frame payload ONCE into an immutable slab and submit `[stack_header, shared_payload]` via `writev` / `SEND_ZC` (never mutating shared headroom for per-connection H2 `stream_id`s).
  - **Fast Scalar Formatting & Unescaped SIMD `memcpy`:** Pre-baked `.rodata` JSON key fragments + Jeaiii (integers) / Ryū (floats) + SIMD quote/control-char check (zero escaping → single `memcpy`).
  - **Zero-Alloc `.rodata` Emergency Error Slabs:** Pre-encoded wire responses for `400/404/405/413/414/429/431/500/503`.

### Stage 10 — CPU Frontend Packing (2 MiB HugePage), Cold Outlining, Wide Events & Flight Recorder
- **Problem Solved:** Monolith `.text` growth thrashes L1i/iTLB; traditional scattered logs + high-cardinality Prometheus labels fail at debugging unknown-unknowns; production crashes/hangs leave engineers blind.
- **Specification:**
  - **2 MiB HugePage `.text.sweet.hot` Packing:** Contiguous linker ordering for Stages 1–9 + `< 4 KiB` L1i-resident descriptor codec = **1 iTLB entry** across 1,000 routes; all error formatting, Retry/handshake, and diagnostic builders marked `@noinline` in `.text.sweet.cold`.
  - **Canonical Wide Structured Events ([sweet-observability](../sweet-observability/design.md)):** Assemble ONE rich wide event per request inside a core-local fixed slot (carrying arbitrary high-cardinality debugging dimensions like `user_id`, `tenant_id`, `op_id`, `park_count`, `db_ms`, `outcome_tag`), flushed once on exit with consistent dynamic tail-biased target-rate sampling (100% of errors/aborts/p99+ slow promoted!).
  - **Always-On `< 1%` Flight Recorder & Core Timeline ([sweet-debugging](../sweet-debugging/design.md)):** Fixed-width 16-byte binary ring per core (Sites KUtrace + Vostokov proactive dump model) capturing the last N transitions for instant live/postmortem hang and crash inspection.

---

## 3. Source-Audited Flare Code Adoption Matrix (Pinned Audit of `ehsanmok/flare`)

Every item below was verified directly against Flare's Mojo 1.2 source code (design-study reference only per ratified **DR-02**; zero code copying, provenance recorded per R7 §4.2):

| Flare Source Module | Brilliant Pattern to Adopt & Elevate in Sweet | Flare Anti-Pattern Explicitly Left Behind |
|---|---|---|
| `flare/http/_bufring_ledger.mojo` | Pure sans-I/O `classify_recv(conn_live, res, has_buf)` enforcing `return_buf == has_buf` across all arms (prevents `-ENOBUFS` ring leaks). | None — adopt invariant verbatim. |
| `flare/http/_park_ledger.mojo` & `_park.mojo` | Pure sans-I/O slot/gen/coalesce ledger (`queued` bit, `swap()` zero-alloc ready queue). | `_park.mojo`'s 11 parallel `List`s, 2 `Dict`s, and per-tick `List[UInt64]` allocation → replace with fixed `SlotPool` arrays. |
| `flare/http/_reactor/idle_deadline.mojo` | 16-byte `IdleDeadline(deadline_ms, armed_ms)` eliminating per-request timer-wheel churn. | Embed directly inside 64B `HotConnMeta`. |
| `flare/runtime/_uring_optag.mojo` & `tagged_dispatch.mojo` | Single-word bit-packed CQE dispatch tags. | Raw 47-bit heap VA pointer tagging → replace with `(op:8b \| gen:16b \| slab_idx:40b)` (ABA- & LA57-safe). |
| `flare/runtime/_pbuf_ring.mojo` | Batched ring adds + single `Atomic[UInt16].store[Ordering.RELEASE]` tail publish. | Byte-by-byte LE loops → aligned `UInt64`/`UInt32`/`UInt16` stores. |
| `flare/http/_scan.mojo` | Parametric `W=32/64` SIMD scan with `pack_bits` + `count_trailing_zeros` + `bits &= bits - 1`, LF-anchored `Content-Length`, 18-digit wraparound cap. | `find_crlfcrlf` taking `List[UInt8]` → standardize on `Span[UInt8]`. |
| `flare/http/header_phf.mojo` | Empirical proof of the **PHF Paradox** (hashing 70 headers regressed -2.8% to -6.8%). | 210-line inlined `if`-chain bloating L1i → parse only ~10 framing/hot headers during framing; leave rest as `(off, len)` spans. |
| `flare/http/_reactor/write_path.mojo` | 2-pass exact-size + backwards ASCII `_put_int` + avoiding `resize(n, 0)` `__memset_avx2` zero-fill. | Chunked path still on slow `_append_str` → apply headroom slabs uniformly across all wires. |
| `flare/runtime/date_cache.mojo` | Per-worker lock-free Hinnant civil-date math + 4-byte SIMD weekday/month tables + zeroed `stack_allocation[16]` safety. | Heap `List[UInt8]` for 29-byte date → inline `Array[UInt8, 32]`. |
| `flare/runtime/_balance.mojo` & `watchdog.mojo` | 64B cache-line padding separating `_W_LOAD`/`_W_PENDING`; 3-state `_FIRING = -1` CAS watchdog closing reuse races. | Bare spinlock without `pause` backoff; `spawn_leaked_watchdog` thread leak. |
| `flare/http/request_view.mojo` | **Single-Span `RequestView[origin]`** + integer `(start, len)` accessors avoiding Mojo multi-origin borrow restrictions. | Owned `method`/`version` `String`s & copying `header_offsets` on `.headers()`. |
| `flare/http2/stream_slab.mojo` | Parity-shifted ring index `(sid >> 1) & (CAP - 1)` (generalize to `sid >> 2` for QUIC 4-family streams!) + parallel `fast_sid` tag array (beats `Optional[LargeStruct]`) + lazy `_settle()`. | Unbounded `overflow: Dict[Int, S]` (breaks `INV-M8`), O(N) `ready` list shifts (replace with `SIMD[UInt64, 4]` bitmask + `cttz`), `unsafe_origin_cast` UAF hazard. |
| `flare/http/hpack_huffman_simd.mojo` | Comptime 8-bit root fan-out (`Array[UInt16, 256]`) + left-aligned canonical limit search for 9–30 bit codes. | Per-call `materialize[...]` copying ~1.5 KiB onto stack per header (~30 KiB/req!) → anchor in process-static `.rodata` spans + 64-bit bulk bit refill. |
| `flare/http/proto/ascii.mojo` & `utf8.mojo` | Zero-alloc inline `ascii_eq_ignore_case`; Unicode 15 §3.9 maximal-subpart UTF-8 decoder; **critical Mojo 1.2 discovery** (`String(unsafe_from_utf8=...)` still validates + aborts!). | Double UTF-8 validation on happy path; `String` creation where `StringSpan` suffices. |
| `flare/quic/_worker_route.mojo`, `_pmtud.mojo`, `_ecn.mojo`, `frame.mojo` | Unlinkable CID worker routing; 72B `PmtuDiscovery` & 24B `EcnValidator`; parametric `FrameHandler` `parse_frame_into[H]`. | Mutex-locked cross-core `DatagramInbox` (breaks `INV-M1`/`M3` + leaks pthread mutex), `OwnedDLHandle` per-packet `hmac_sha256`, `hmac[0] % workers` bias, heap `List[UInt8]` per frame & quadruple-copy `split_frames`. |
| `flare/udp/batch.mojo` | Pre-wired `BatchReceiver` `recvmmsg` + inline 8-byte aligned CMSG ECN extraction + `UDP_SEGMENT` GSO + runtime `ENOSYS` latch. | Per-call 4× `malloc`/`free` in `send_batch`/`send_segmented` (pre-wire `BatchSender`/`GsoSender` in `BlockPool`!), re-arming all `capacity` instead of `0..prev_count`, untracked `MutUntrackedOrigin` spans. |
| `flare/pg/_pool_ledger.mojo` & `wire.mojo` | Pure sans-I/O `PgPoolLedger` (monotonic call IDs, poisoning, backoff, idle+lifetime retirement); single-pass `_begin_msg`/`_patch32` PG wire framing. | O(W) `wait_call.pop(0)` shifts (use circular ring + `UInt64` idle bitmask), heap `String(int)` in `PgParams`, text-only PG format codes. |
| `flare/http/proxy_protocol.mojo` | PROXY protocol v1/v2 support for edge TLS terminators. | Formatting binary IPv4/IPv6 bytes into `String`s just to re-parse with `IpAddr.parse` → decode directly into `UInt32`/`UInt128`. |

---

## 4. Mojo 1.2 Compiler & Standard-Library Performance Landmines (Normative Rules)

These rules come from a review of networking code on Mojo 1.2. Recheck the compiler behavior and costs on the current lock. The original observations do not establish performance on 1.3.0. Every future S1-cleared Sweet module MUST enforce these rules:

1. **Never use `String(unsafe_from_utf8=span)` on validated hot paths:** Mojo 1.2 still invokes `_is_valid_utf8_runtime` (~5% CPU) and aborts under `-D ASSERT=all`. Keep views as `StringSpan`; when an owned `String` is genuinely required at a tier escape after upstream validation, use `String(unsafe_uninit_length=n)` + `unsafe_memcpy`.
2. **Never use `List.resize(n, 0)` before overwriting a buffer:** It triggers `__memset_avx2` zero-fill right before `memcpy` overwrites the exact same L1d lines. Write directly into pre-allocated `HeadroomSlab` / `Arena` pointers or use `resize(unsafe_uninit_length=...)`.
3. **Never index a `comptime Array` inside a hot loop OR `materialize` large tables per call:** Anchor immutable lookup tables (byte-class LUTs, Huffman root/canonical tables, pre-baked HTTP/JSON fragments) in process-static `.rodata` spans or long-lived per-core codec structs initialized once at worker startup.
4. **Never construct `OwnedDLHandle` in a hot path or rely on borrowed FFI handles across ASAP destruction** (and under N1, zero third-party foreign `.so`s may ship regardless).

---

## 5. Evidence, Measurement & S1 Hold

- **S1 Hold:** All Mojo implementation of Stages 1–10 remains held under [mojo-stability.md](mojo-stability.md).
- **Measurement Gate (Constitution Principle IV):** Every Tier-1 stage must pass open-loop calibrated-peak `wrk2` (≥ 100k samples/point, p50–p99.999, **≤ 3% stdev gate**, exact allocation counter, `perf stat` TMA breakdown) against Tier-0 on Profile A–D (10–1,000 routes).
- **Primary Sources:** `/tmp/opencode/flare` source audit (30 Mojo modules), Bakhvalov (*Modern CPUs*), Sites (*Understanding Software Dynamics*), Enberg (*Latency*), Ghosh (*Low-Latency C++*), Kerrisk (*TLPI*), Grigorik (*High Performance Browser Networking*), Frasure (*Effect-Oriented Programming*), Pilquist (*FP in Scala 2e*), Sharvit (*Data-Oriented Programming*), Majors (*Observability Engineering*), Agans, Vostokov, Nasser.
