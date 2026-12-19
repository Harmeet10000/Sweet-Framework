# Design: Sweet Structured Logger ("Photon v2")

[Architectural review](requirements.md#architectural-review)

**Status:** Draft architecture. Only the [DR-19 defect IDs and order](tasks.md) are finalized. Implementation is held by S1 and N1.
**Toolchain target:** Mojo `>=1.3.0,<1.4.0`; every required API is independently subject to Constitution Principle I stable-marker admission.
**Authority:** [Sweet Constitution](../../../sweet/.specify/memory/constitution.md), [Sweet Engineering Philosophy](../sweet-api-framework/philosophy.md), [Request Lifecycle Performance](../sweet-api-framework/request-lifecycle-perf.md), [Sweet Memory](../sweet-memory/design.md), [Sweet Observability](../sweet-observability/design.md), [Sweet Debugging](../sweet-debugging/design.md), and [requirements](requirements.md).

---

## 1. Overview — How We Achieve a 10×–100× Hot-Path Margin

Traditional structured loggers (even fast ones like Go's Zap or Node's Pino) still format JSON or allocate/copy buffers on the calling thread (`~300–2,000 ns/log`). High-frequency trading C++ loggers (**Quill**, **NanoLog**, **fmtlog**) achieve **`~10–25 ns/log`** by moving *all* formatting, timestamp conversion, escaping, and I/O off the hot core.

**Photon v2** combines the best of both worlds into one Mojo-native, zero-allocation architecture:

| Reference System | Idiom Adopted in Photon v2 | Anti-Pattern Left Behind |
|---|---|---|
| **Quill / NanoLog / fmtlog (C++)** | Deferred binary staging into per-core SPSC rings + compile-time `.rodata` `Callsite` descriptors + raw `rdtsc` on worker core + off-core `Flusher` k-way merge | Unbounded dynamic ring growth (violates `INV-M8`); `std::string` heap copies; C++ template bloat |
| **Uber Zap (Go)** | Pre-baked immutable `With(...)` context fragments + lock-free tick-window sampler (`first N, thereafter 1/M`) + zero-reflection typed field encoders | Formatting JSON on the caller goroutine; `sync.Pool` global contention |
| **Rust `tracing`** | Static `Callsite` + cached `Interest` (`NEVER / SOMETIMES / ALWAYS`) fast-path (`< 1 ns` disabled) + structured `Span`/context propagation | Dynamic `Box<dyn Subscriber>` vtable dispatch on every event |
| **Pino (Node.js)** | Strictly structured NDJSON default + out-of-process / off-thread transport separation | Single-threaded JS JSON serialization blocking the event loop |
| **Loguru 0.7.3 (Python)** | Zero-config TTY pretty dev mode, `bind`/`contextualize` scoped context, `opt(lazy=True)`, custom levels, declarative rotation/retention/compression, structured `FailureChain` + redacted `diagnose` | Runtime Python stack-frame introspection on hot path; global mutex; `diagnose=True` by default in prod (secret-leak risk) |
| **Sweet Native** | Shared `Flusher` with `WideEvent` (`sweet-observability`), `BacktraceRing` + `FlightRecorder` (`sweet-debugging`), and `@secret` redaction from `CanonicalOpIR` | Pre-1.2 `LogEntry` heap structs and synchronous `LogSerializer` on worker cores |

---

## 2. Architecture at a Glance

```text
Worker Core 0..N-1 (Hot Path: < 20 ns, 0 allocs, 0 locks, 0 syscalls)
  log.info("order.filled", order_id=id, price=px, api_key=secret_key)
       │
       ├── 1. Comptime level check (stripped body, argument evaluation per R5 E2)
       ├── 2. Callsite.interest relaxed load (~0.5 ns if NEVER)
       ├── 3. Core-local sampler if SOMETIMES (ERROR and FATAL bypass)
       ├── 4. Stamp tsc_raw (invariant TSC or vDSO CLOCK_MONOTONIC fallback)
       └── 5. Stage permitted values after masking + inline BoundContext -> CoreLogRing
              (0 bytes emitted for @secret fields; worker-private BacktraceRing for DEBUG)
                    │
                    ▼  (Cache-line padded 64 B head/tail, 8 B aligned, release store)
  ┌─────────────────────────────────────────────────────────────────────────┐
  │ Off-Core Flusher Thread (Cold Path: SIMD JSON / TTY / SweetBin + writev)│
  │   1. Refresh cached_write_pos; compute safe_tsc = now_tsc - grace_tsc   │
  │   2. Streaming N-way min-heap merge (1 head cursor/core, non-stalling)  │
  │   3. Resolve CallsiteId (.rodata) + splice Prebaked / inline Context    │
  │   4. SIMD escape + "[REDACTED]" from secret_mask + calibrated UTC       │
  │   5. Release-store read_pos AFTER formatting; writev() 64 KiB to Sinks  │
  └─────────────────────────────────────────────────────────────────────────┘
                    │
        ┌───────────┼───────────────┐
        ▼           ▼               ▼
   StdoutSink  RotatingFileSink  NetworkSink (bounded async)
               (openat/0600)
```

---

## 3. Core Data Structures & Memory Layouts

### 3.1 Compile-Time `CallsiteDescriptor` (`.rodata`, 0 runtime bytes per event)

```mojo
struct CallsiteDescriptor:
    var id: UInt32
    var level: UInt8                # TRACE=0, DEBUG=1, INFO=2, WARN=3, ERROR=4, FATAL=5
    var field_count: UInt8          # compile-time asserted <= 64 (MAX_LOG_FIELDS)
    var module_len: UInt16
    var msg_len: UInt16
    var flags: UInt16               # bit0=backtrace_enabled
    var secret_mask: UInt64         # bit i = 1 => field i omitted by producer & emitted as "[REDACTED]"
    var module_ptr: Pointer[UInt8]
    var msg_ptr: Pointer[UInt8]
    var schema_ptr: Pointer[FieldSchema]  # static field names + primitive type tags
    var source_span: SourceSpan     # static file and line, resolved off-core
```

Each callsite also has a mutable 1-byte `interest: Atomic[UInt8]` (`0=NEVER, 1=SOMETIMES, 2=ALWAYS`) stored in a cache-friendly static table so dynamic level reloads (`R-LOG-10`) require only a single relaxed load on the worker core.

### 3.2 Binary `LogRecordFrame` (Staged in Core-Local SPSC Ring)

```text
+-------------------------------------------------------------------+
| flags_len: UInt32     (4 B)  [flags:8 | total_frame_bytes:24]     |
| callsite_id: UInt32   (4 B)  Index into .rodata CallsiteDescriptor|
| tsc_raw: UInt64       (8 B)  Invariant cycle counter / mono ns    |
| trace_id: UInt64      (8 B)  0 if outside RequestContext          |
| span_id: UInt64       (8 B)  0 if outside RequestContext          |
| static_ctx_id: UInt16 (2 B)  Startup PrebakedContext index (0=∅)  |
| inline_ctx_len: UInt16(2 B)  Dynamic BoundContext byte len (0..256)|
| aux_seq: UInt32       (4 B)  backtrace_for_seq / op_id            |
+-------------------------------------------------------------------+ (40 B header)
| inline_ctx: pre-encoded dynamic bind/contextualize bytes (0..256B)|
| raw_payload: non-secret primitives (8 B) + len-prefixed UTF-8     |
+-------------------------------------------------------------------+ (8 B aligned)
```

**Critical layout & security invariants:**
- **Collision-free `SKIP_TO_ZERO` at `[0..4)`:** Placing `flags_len` (rather than `tsc_raw`) at byte `0` guarantees `0xFFFF_FFFF` (`SKIP_TO_ZERO`) can **never** collide with a real frame header (`total_frame_bytes` is bounded to `[40 .. 65,536]`, whereas `tsc_raw[31:0]` hits `0xFFFF_FFFF` every ~1.34 s on a 3 GHz CPU).
- **Zero-byte `@secret` omission on the worker core:** If bit `i` of `secret_mask` is `1` (or the argument type is `SecretBytes[N]`), the producer writes **0 bytes** for field `i` into `raw_payload`. Plaintext secrets never enter `CoreLogRing`, `BacktraceRing`, `SweetBin`, `SIGSEGV` crash dumps, or core files, while saving hot-path `memcpy` bandwidth.
- **~50×–100× faster than synchronous JSON logging:** A typical 3-field log (`order_id: Int64`, `latency_us: Int64`, `status: UInt16`) writes **64 bytes** total (1 cache line!) via a single sequential copy into an L1-hot SPSC ring—zero `itoa`/`dtoa`, zero escaping, zero `malloc`/`free`, and zero `write()` syscalls on the worker core.

### 3.3 Cache-Line-Padded Per-Core SPSC Ring (`CoreLogRing`)

```text
Cache Line 0 (64 B, Producer-owned):
  write_pos: Atomic[UInt64]          # monotonic 8-byte-aligned offset (Ordering.release store)
  cached_read_pos: UInt64            # producer's local shadow of consumer read_pos
  drop_count_low: Atomic[UInt64]     # Ordering.relaxed store (Flusher reads Ordering.relaxed; zero TSAN race)
  drop_count_error: Atomic[UInt64]   # Ordering.relaxed store
  sampled_out_count: Atomic[UInt64]  # Ordering.relaxed store
  ring_mask: UInt64                  # capacity - 1 (power of 2, default 512 KiB)

Cache Line 1 (64 B, Consumer-owned):
  read_pos: UInt64           # monotonic 8-byte-aligned offset (release-stored AFTER format)
  cached_write_pos: UInt64   # consumer's local shadow of producer write_pos
  local_peek_pos: UInt64     # consumer's current k-way merge head offset
  last_reported_drops: UInt64
  pad: 32 B

Data Region:
  buffer: Pointer[UInt8]  # 64 B aligned, allocated once at worker startup
```

- **Zero false sharing:** Producer and consumer cursors live on separate 64 B cache lines and use shadow copies (`cached_read_pos` / `cached_write_pos`).
- **8-byte alignment & safe `SKIP_TO_ZERO` wraparound:** Because `cap` is a power of 2 (`>= 64 KiB`) and every step advances `write_pos` by an 8-byte multiple (`aligned = (frame_bytes + 7) & ~7` or `tail_space`), `tail_space = cap - (write_pos & ring_mask)` is **structurally guaranteed** to be either `cap` (offset `0`) or `>= 8` bytes—never `1..3` bytes—so storing the 4-byte `SKIP_TO_ZERO` (`0xFFFF_FFFF`) sentinel at `write_pos & ring_mask` can never overrun `buffer + cap`.

### 3.4 Two-Tier Child Context (`PrebakedContext` + Inline `BoundContext`)

A naive global `PrebakedContext` slab fails in production when handlers call `log.bind(request_id=..., user_id=...)` per request: either an immutable slab exhausts `INV-M8` memory within seconds, or freeing slots creates cross-thread UAF / ABA tenant mixups before the `Flusher` drains the ring. Photon v2 eliminates both bugs with a strict two-tier split:
1. **Startup Static Context (`logger.with_static(...)`):** Registered before `AppPlan.freeze()` (e.g., `service="payments", region="us-east"`), pre-encoded once into a bounded static `PrebakedContext` table (`<= 4,096` entries), and referenced by 2-byte `static_ctx_id: UInt16` (0 payload bytes per event, never freed).
2. **Dynamic Request/Entity Context (`log.bind(...)` & `with log.contextualize(...)`):** Applies both compile-time `Secret[T]` detection **and** the canonical credential-key denylist (`password`, `token`, `secret`, `authorization`, `cookie`, `api_key`, `credential`, `private_key`) at bind time, emitting `VAL_KIND_REDACTED` with **zero value bytes** (never truncating an overlong secret to a prefix!) into a stack- or `RequestContext`-inline `BoundContext` buffer (`<= 256 B`) and copying those pre-baked bytes inline into `LogRecordFrame` (`inline_ctx_len`). Cost is a single L1 `memcpy` (`~0.5–1 ns`), requiring **zero** global slab allocations, **zero** atomic refcounting, and **zero** UAF/ABA risk across request lifetimes.

### 3.5 Lock-Free Tick-Window Sampler (Zap Pattern)

Tick-window state per core and `(CallsiteId, level)` is a `SamplerSlot` (16 B, zero atomics):
- `tick_epoch: UInt64` (coarse monotonic millisecond tick from the worker reactor — zero syscalls)
- `count_in_tick: UInt32`
- `first_n: UInt16`, `thereafter_m: UInt16`

For enabled callsites, `ERROR` and `FATAL` bypass every sampler. Other levels may use the tick window, a deterministic rate keyed by the event tuple below, or a random rate using the per-core CSPRNG. In tick-window mode emit the first `first_n` records and then those with `(count_in_tick - first_n) % thereafter_m == 0`. Ring overflow is accounted separately from sampling.

In deterministic mode reserve a separate worker-local `UInt64` counter per
`(CallsiteId, level)`, initially zero. Use its current value as `attempt_seq`
and increment it modulo 2⁶⁴ on every eligible attempt, even a discarded one.
Hash `(CallsiteId, level, core_id, attempt_seq)` with a fixed seed and encoding.
Keep when the unsigned 64-bit hash falls below `floor(rate × 2⁶⁴)`. Handle
rates zero and one directly. The same worker assignment and attempt stream
reproduce the decisions. Message text, clock time and ring pressure never
select the sample. This counter is independent of the publication sequence.

### 3.6 Worker-Private `BacktraceRing` (`!Send`, `!Sync`)

`BacktraceRing` is a fixed-size per-core circular byte buffer (e.g., `16 KiB`) owned **exclusively** by its worker thread:
- **Zero cross-thread reads in steady state or on `ERROR`:** The `Flusher` **never** reads `BacktraceRing` directly. When an `ERROR` or `FATAL` fires on a core (and `now_ms - last_backtrace_ms >= backtrace_cooldown_ms`, default `100 ms`), the **owning worker** copies valid committed frames out of `BacktraceRing` directly into its own `CoreLogRing` (tagged with `FLAG_BACKTRACE` and `backtrace_for_seq`) immediately ahead of the `ERROR` frame, then resets `BacktraceRing`. This eliminates all worker-vs-`Flusher` overwrite races and rate-limits error-storm amplification.
- **Torn-write protection for `SIGSEGV` (`UC-LOG-05`):** Each `BacktraceRing` slot stamps a monotonic `committed_seq` release word *after* payload copy so an asynchronous `SIGSEGV` occurring mid-copy on the same thread detects and skips the uncommitted slot without re-faulting.

---

## 4. Off-Core `Flusher` Pipeline

1. **Streaming `N`-Way Merge Without Idle-Core Starvation or Consumer UAF:**
   - Each ring preserves publication order `(core_id, seq)` per [Observability](../sweet-observability/design.md#cross-core-ordering-and-unified-clock-calibration). The ring identifies the core and FIFO position gives the publication sequence. Replayed backtrace records can carry older capture times. Do not repurpose `aux_seq` or sort a ring by timestamp. The `Flusher` maintains a bounded `N`-element binary min-heap holding **at most one head cursor (`local_peek_pos`) per non-empty core**.
   - At the start of each flush tick, the `Flusher` snapshots `cached_write_pos` across all `N` rings and sets `safe_tsc = now_tsc - reorder_grace_tsc` (`50 µs` default). Pick the smallest `tsc_raw` among eligible heads in the shared clock domain, breaking ties by `(core_id, seq)` (`tsc_raw <= safe_tsc`, or all heads during `flush()` / `Draining`) and format directly into the 64 KiB sink buffer. This is a presentation heuristic without a cross-core chronology guarantee. Idle cores have no head entry and **never** stall active cores.
   - Critically, `atomic_store(ring[i].read_pos, local_peek_pos[i], Ordering.release)` executes **strictly after** records up to `local_peek_pos[i]` have been formatted into the sink buffer, making producer-overwrite UAF structurally impossible.
2. **Invariant-Checked TSC Calibration & NTP / VM-Migration Immunity:**
   - Every event-loop tick the worker refreshes `cached_timestamp_ms` from `CLOCK_REALTIME_COARSE` once for coarse wall time (D9). The per-record `tsc_raw` supports calibrated display. Neither clock is a sequence number.
   - At startup, Sweet probes `CPUID.80000007H:EDX.InvariantTSC` (`x86_64`) or `cntvct_el0`/`cntfrq_el0` (`aarch64`) and verifies cross-core sync; if unavailable or skewed, workers transparently stamp vDSO `CLOCK_MONOTONIC` (`~18 ns`, 0 syscalls).
   - Every 100 ms off-core, the `Flusher` updates the shared seqlock `ClockCalibration` table. It derives the cycle-to-nanosecond **slope** strictly from `CLOCK_MONOTONIC` (immune to backward NTP steps) and anchors the **UTC offset** from `(CLOCK_REALTIME - CLOCK_MONOTONIC)` (re-anchoring immediately if `|delta| > 1 s` after VM live migration or suspend/resume, incrementing `sweet_log_clock_reanchors_total`).
   - Use calibration observations to detect clock changes. On re-anchor, reset the display floor and emit one `clock_jump_ns` for the measured offset change. Within an epoch, clamp small display regressions up to `reorder_grace_ns` (`50 µs`) and increment `sweet_log_clock_clamps_total`. A delayed record outside that window keeps its earlier capture time without changing the floor or producing a clock-jump marker. Backtrace replay never updates calibration. Cache the common UTC date prefix separately.
3. **SIMD JSON / TTY Escaping & Number Formatting:**
   - Strings are scanned 32 bytes at a time via `SIMD[DType.uint8, 32]` for control bytes, `"`, `\`, non-ASCII validation, and (in TTY mode) ANSI/C1/BiDi injection sequences (§9).
   - Integers use a 2-digit-per-step lookup table (`.rodata` `DIGIT_PAIRS[200]`, zero division in hot loop).
   - Follows the four performance rules from [request-lifecycle-perf.md §4](../sweet-api-framework/request-lifecycle-perf.md) (no `List.resize(n, 0)` memset tax, no `String(unsafe_from_utf8=...)` re-validation, `.rodata` spans).
4. **Shared I/O with `WideEvent`:** `WideEvent` slots from [sweet-observability](../sweet-observability/design.md) drain through the same `Flusher` thread and sink pipeline, eliminating redundant background threads and unifying batch `writev()` I/O.

---

## 5. Invariants & Verification Hooks

| Invariant | Guarantee |
|---|---|
| `INV-LOG-1` | Worker hot path performs 0 heap allocations, 0 locks, and 0 blocking syscalls. |
| `INV-LOG-2` | SPSC ring memory is fixed at startup (`INV-M8`), 8-byte aligned, and `read_pos` advances strictly after formatting so producers never overwrite unread consumer bytes. |
| `INV-LOG-3` | Every dropped record is counted monotonically and surfaced via a synthetic `log.dropped` event upon recovery. |
| `INV-LOG-4` | `@secret` fields, `SecretBytes`, and credential-denylist keys in `log.bind`/`contextualize` emit 0 value bytes into worker rings/contexts (`VAL_KIND_REDACTED`) and render as `"[REDACTED]"` across TTY, NDJSON, `SweetBin`, and crash dumps. |
| `INV-LOG-5` | Every NDJSON output line is valid RFC 8259 UTF-8 JSON terminated by `\n` (with `U+2028`/`U+2029` escaped and invalid UTF-8 replaced by `\ufffd`), even under truncation. |
| `INV-LOG-6` | `Flusher` streaming k-way merge never stalls on idle cores and preserves per-core publication order. It clamps `utc_ns` strictly within `reorder_grace_ns` (`50 µs`) per calibration epoch, resetting the floor with a `clock_jump_ns` marker on re-anchor. |
| `INV-LOG-7` | Graceful shutdown drains until empty or `shutdown_drain_timeout_ms` expires and counts any residual records as dropped. |
| `INV-LOG-8` | Dynamic keys/values in TTY dev mode never emit raw ESC, C0/C1 controls, `\r`/`\n`, or Unicode BiDi override sequences (`R-LOG-21`). |
| `INV-LOG-9` | `RotatingFileSink` uses pinned `dir_fd` + `openat(..., O_NOFOLLOW \| O_CLOEXEC, 0600)` + `fstat` regular-file verification, and chunked compression never stalls `Flusher` ticks. |
| `INV-LOG-10` | `SweetBin` deserializers enforce 64-bit bounds + mandatory CRC32C with 0 panics, and `SIGSEGV` handlers enforce `crash_latch` + bounds/commit checks without re-faulting. |

Phase 1 S1-exit registration prerequisite: populate `INV-LOG-1..10` in `verification/registry/invariants.json` (currently held; not yet populated in the active S1 registry) mapped to:
- TLA+ SPSC 8-byte-aligned ring wraparound, post-format `read_pos` release, and drop-accounting model,
- Differential JSON-escaping + invalid-UTF-8 + TTY ANSI/BiDi injection fuzz suite (100k inputs),
- Adversarial `SweetBin` fuzz corpus (integer-overflow `payload_len`, `0`-length frames, bit-flipped CRC32C, OOB `callsite_id`),
- Symlink/FIFO/hardlink rotation attack tests + regression tests for `D1–D12` plus Photon checks `P1–P12`, and
- Benchmark gate comparing synchronous formatting vs. Photon v2 deferred SPSC (`>= 20×`–`100×` worker-core latency reduction `[design]`).

---

## 6. Formal Memory-Ordering Protocol & Shadow-Cursor SPSC Proof

### 6.1 Producer Push Protocol (Worker Core — Zero Locks, Zero Syscalls)

**Freeze checks.** Require power-of-two `cap = ring_mask + 1` of at least
64 KiB, a valid reserve smaller than capacity and an eight-byte-aligned
`max_record_bytes <= (cap - error_reserve_bytes) / 4`.

**Per-record checks.** Sum frame components with checked arithmetic before
narrowing to the length field. Include the 40-byte header. Reject overflow
and lengths above the configured maximum per R-LOG-07 before ring admission.
The following sketch receives a checked length. Aligned writes and capacity
ensure at least eight tail bytes at each cursor position.

```text
function push_frame(ring: CoreLogRing, frame_bytes: UInt32, level: UInt8) -> Bool:
    aligned = (frame_bytes + 7) & ~7               # >= 40, multiple of 8
    w = ring.write_pos                             # producer-private load (w % 8 == 0)
    cap = ring.ring_mask + 1
    reserve = (level < ERROR) ? ring.error_reserve_bytes : 0

    # Fast check against local shadow (ZERO cross-core traffic!)
    if (w - ring.cached_read_pos) + aligned + reserve > cap:
        ring.cached_read_pos = atomic_load(ring.read_pos, Ordering.acquire)
        if (w - ring.cached_read_pos) + aligned + reserve > cap:
            increment_drop_counter(ring, level)
            return False

    # Contiguous wraparound check (Skip-to-Zero; tail_space >= 8 guaranteed)
    tail_space = cap - (w & ring.ring_mask)
    if tail_space < aligned:
        if (w - ring.cached_read_pos) + tail_space + aligned + reserve > cap:
            ring.cached_read_pos = atomic_load(ring.read_pos, Ordering.acquire)
            if (w - ring.cached_read_pos) + tail_space + aligned + reserve > cap:
                increment_drop_counter(ring, level)
                return False
        # Safe: byte [0..4) of valid frames is flags_len (total_len <= 65536 != 0xFFFFFFFF)
        store_u32(ring.buffer + (w & ring.ring_mask), SKIP_TO_ZERO)  # 0xFFFF_FFFF
        w += tail_space                            # w is now an exact multiple of cap (offset 0)

    write_frame_bytes(ring.buffer + (w & ring.ring_mask), ...)       # flags_len written at [0..4)
    atomic_store(ring.write_pos, w + aligned, Ordering.release)
    return True
```

### 6.2 Streaming K-Way Merge Consumer Protocol (Off-Core `Flusher` — Zero UAF)

```text
function flush_tick(rings: Span[CoreLogRing], safe_tsc: UInt64, draining: Bool):
    # 1. Refresh write shadows & seed N-element min-heap with 1 head cursor per ready ring
    for i in 0..len(rings):
        rings[i].cached_write_pos = atomic_load(rings[i].write_pos, Ordering.acquire)
        advance_past_skip_and_seed_heap(i, rings[i], safe_tsc, draining)

    # 2. Pop earliest eligible head, format directly into out_buf, THEN advance local_peek_pos
    while heap.non_empty() and out_buf.len < max_batch_bytes:
        head = heap.pop_min()                      # (tsc_raw, core_i, frame_offset, aligned_len)
        format_frame_into_out_buf(rings[head.core_i].buffer + head.frame_offset)
        rings[head.core_i].local_peek_pos += head.aligned_len
        advance_past_skip_and_seed_heap(head.core_i, rings[head.core_i], safe_tsc, draining)

    # 3. Publish read_pos ONCE per touched ring STRICTLY AFTER formatting completes
    for i in 0..len(rings):
        if rings[i].local_peek_pos != rings[i].read_pos:
            atomic_store(rings[i].read_pos, rings[i].local_peek_pos, Ordering.release)
```

**Why this eliminates both MESI ping-pong and consumer UAF:** No raw ring pointer ever outlives `format_frame_into_out_buf`, `read_pos` is release-stored only after payload bytes are copied/formatted into `out_buf`, and the min-heap holds at most `N` (`<= MAX_CORES`) 24-byte cursors in L1 cache.

---

## 7. Draft `SweetBin` v2 container format

When operators select `format = "sweetbin"` (for `sweet analyze`, `sweet replay`, or binary log shipping), every new file segment (including post-rotation files) and every reconnected stream begins with a self-contained header + dictionary preamble, followed by mandatory-CRC32C chunks:

```text
File / Stream Header (16 B, emitted at start of EVERY rotated file / stream):
  [0..4)   magic:      "SWBN" (0x53 0x57 0x42 0x4E)
  [4..6)   version:    0x0002 (UInt16 LE)
  [6..8)   flags:      bit0=zstd_chunk_compressed (CRC32C is ALWAYS mandatory)
  [8..16)  boot_utc_ns: UInt64 LE (monotonic calibration anchor)

Mandatory Preamble Chunks:
  Chunk 0: chunk_type = 0x01 (CallsiteDict — bounded <= 65,536 descriptors, <= 64 fields each)
  Chunk 1: chunk_type = 0x02 (PrebakedContextDict — bounded <= 4,096 static contexts)

Chunk Frame (repeated):
  [0..1)      chunk_type:  0x01=CallsiteDict, 0x02=PrebakedContextDict, 0x03=RecordBatch, 0x04=DropSummary
  [1..4)      reserved:    0 (must be 0; non-zero rejected)
  [4..8)      payload_len: UInt32 LE (MUST satisfy UInt64(payload_len) <= max_chunk_bytes [1 MiB])
  [8..8+L)    payload:     records padded to 8-byte strides within each batch (@secret fields contain 0 bytes)
  [8+L..12+L) crc32c:      UInt32 LE over [0..8+L) (chunk header + payload; hardware CRC32C)
```

**Total Deserialization Contract (`R-LOG-23`):** Decode unaligned file bytes safely. A padded stride cannot guarantee absolute alignment after a four-byte CRC. Readers widen `payload_len` to `UInt64` before computing `12 + L` (preventing 32-bit wraparound), reject `payload_len > max_chunk_bytes`, verify `crc32c` over `[0..8+L)` *before* parsing `payload`, require `aligned >= 40 && pos + aligned <= L` on every inner record (preventing `0`-length infinite loops), and validate `callsite_id` / `static_ctx_id` + string slice lengths against remaining frame bytes with zero panics.

**Offline ordering (draft).** Keep the 40-byte worker header unchanged. SweetBin v2
preserves batch order only. Readers must report source ordering unavailable for v2,
including ties and rotations. An exporter requesting recoverable source order requires
v3 and must refuse v2. The v3 preamble appends a mandatory 16-byte stream incarnation
ID after the file header, stable across rotation and unique across producer restarts.
Each v3 RecordBatch entry prefixes its existing aligned frame with a 16-byte little-endian
envelope (UInt32 core ID, UInt32 reserved zero, UInt64 publication sequence). Both
prefix and frame are covered by the batch CRC and count toward its payload cap.
The flusher assigns sequence per source ring on consumption before fan-out, preserving
it across sink retries and rotating files. Rotate incarnation before sequence reuse.
Bound the prefix read before parsing the frame and reject unsupported versions or
nonzero reserved bits. Offline identity is (incarnation, core, sequence). Across cores
the merge order is observational, never a causal claim.

---

## 8. Formal State Machines (`Flusher` & `RotatingFileSink`)

### 8.1 Off-Core `Flusher` Lifecycle FSM

| Current State | Event | Guard | Next State | Normative Action |
|---|---|---|---|---|
| `Init` | `Start(rings, sinks)` | `len(rings) > 0 && valid_cfg` | `Running` | Pin optional housekeeping CPU affinity; probe `InvariantTSC` (or select `CLOCK_MONOTONIC` fallback); calibrate slope/offset; write `SweetBin` header + dict preamble if enabled |
| `Running` | `PollTick / Watermark` | `any_ring_nonempty` | `Running` | Streaming `N`-way merge (`tsc_raw <= safe_tsc`), format into 64 KiB buffer, release-store `read_pos` *after* format, emit synthetic `log.dropped` if `drops > last_reported`, step chunked compression (`<= 64 KiB`), `writev()` to sinks |
| `Running` | `ShutdownSignal` | always | `Draining` | Record `drain_deadline = now + shutdown_drain_timeout_ms`; loop draining with `draining=True` (bypassing `safe_tsc` grace) until rings and pending deliveries drain or the deadline expires |
| `Draining` | `AllRingsEmpty` | Pending batches or sink output, before deadline | `Draining` | Finish compression and advance bounded sink writes, retaining record boundaries across short writes |
| `Draining` | `DrainComplete` | Rings empty and all sink deliveries resolved | `Stopped` | Final `fsync` if configured, close sink fds, emit final drop/flush counters |
| `Draining` | `DrainDeadlineExpired` | `now >= drain_deadline` and unfinished work | `Stopped` | Account for ring and sink losses below, write bounded truncation warning to `stderr`, close sink fds |
| **Any** | `FatalSignal (SIGSEGV/ABRT/BUS)` | `crash_latch.cas(0,1)` on `sigaltstack` | `EmergencySignal` | `SA_RESETHAND` active; bypass `Flusher` thread; validate `committed_seq` and `callsite_id < CALLSITE_TABLE_LEN` on faulting core's `BacktraceRing` + `FlightRecorder`, write `<= 16 KiB` via bounded `write(2)`, re-raise default signal for core dump |

Track each batch in bounded flusher-owned storage before releasing its ring
positions. Count unread ring records once as lost before dispatch. For each
selected sink, retain a completion cursor and end offsets for pending records
(or a complete chunk and its record count for compressed output). At expiry
count each unfinished delivery once for that sink, including any partial record
or incomplete chunk. Exclude completed and already failed deliveries. A completed
write records local acceptance only. One stalled destination must never erase
a successful delivery to another sink.

### 8.2 Hardened `RotatingFileSink` FSM (`R-LOG-22`)

| Current State | Event | Guard | Next State | Normative Action |
|---|---|---|---|---|
| `Init` | `OpenDir(path)` | parent valid | `Open` | Open parent `dir_fd` (`O_RDONLY\|O_DIRECTORY\|O_CLOEXEC\|O_NOFOLLOW`, `0700` if created); `openat(dir_fd, name, O_WRONLY\|O_CREAT\|O_APPEND\|O_NOFOLLOW\|O_CLOEXEC, 0o600)`; verify `fstat` (`S_ISREG && st_nlink == 1`) |
| `Open` | `WriteBatch(buf)` | `current_bytes + len <= max_file_bytes` | `Open` | Append to the persistent fd, advancing `current_bytes` only by bytes written. Resume short writes from the unsent offset |
| `Open` | `WriteBatch(buf)` | `current_bytes + len > max_file_bytes` | `Rotating` | Finish current complete NDJSON line (or complete `SweetBin` chunk), `fsync` if configured, close fd, atomic `renameat(dir_fd, ...)` up to `max_files`, `unlinkat` oldest, `openat` fresh `0600` fd + `fstat` verify, emit `SWBN` + `CallsiteDict` preamble if `SweetBin` -> `Open` (queue rotated file for `<= 64 KiB`/tick incremental compression if configured) |
| `Open` | `WriteError(ENOSPC/EIO)` | always | `Degraded` | Increment `sweet_log_sink_errors_total{sink=file}`, emit one rate-limited warning to `stderr`, probe recovery every `retry_interval_ms` without stalling other sinks |

---

## 9. SIMD RFC 8259 Escaping, TTY Sanitization, UTF-8 Truncation & Zero-Byte Redaction

1. **SIMD JSON Escaping & Invalid-UTF-8 Hardening (`32 B/iter`, `P1`):**
   - Load 32 bytes into `SIMD[DType.uint8, 32]`; compute fast-path mask `(v < 0x20) | (v == 0x22) | (v == 0x5C) | (v >= 0x80)`. Pure printable ASCII chunks (common case) copy directly via `unsafe_memcpy`.
   - When non-ASCII or special bytes appear, validate multi-byte UTF-8 sequences: valid codepoints pass through except `U+2028` / `U+2029` (escaped as `\u2028` / `\u2029` for JS/log-shipper line safety), control bytes `0x00..0x1F` / `"` / `\`, and any ill-formed UTF-8 byte sequence (replaced with `\ufffd` so untrusted wire bytes can never violate `INV-LOG-5`).
2. **TTY Dev-Mode Terminal / Log-Forging Sanitizer (`R-LOG-21`):**
   - In TTY pretty mode, only static framework SGR templates emit raw `0x1B`. Every dynamic message, key, and string field escapes `0x00..0x1F` (`\x1b`, `\n`, `\r`, `\t`), `0x7F` (`DEL`), C1 controls (`U+0080..U+009F`), `U+2028`/`U+2029`, and Unicode BiDi overrides (`U+202A..U+202E`, `U+2066..U+2069`) into visible safe escapes, neutralizing OSC 52 clipboard hijacks, CSI terminal title/key rewrites, and `\r`/`\n` fake-line spoofing.
3. **UTF-8 Boundary-Safe Truncation (`P2`):** When a dynamic string exceeds `max_field_bytes`, back up at most 3 bytes while `(buf[end] & 0xC0) == 0x80` (and verify lead-byte sequence completeness) so no multi-byte UTF-8 codepoint is ever split mid-sequence; set `TRUNCATED` flag.
4. **Producer-Side Zero-Byte `@secret` Omission (`P11`, `R-LOG-11`):** `CallsiteDescriptor.secret_mask` (`UInt64`) marks secret field indices at compile time (derived from `CanonicalOpIR` `@secret` annotations and `SecretBytes[N]` types). The worker hot path writes **0 payload bytes** for any masked field, and the `Flusher` (and `SweetBin` decoder) emits `"[REDACTED]"` directly from `secret_mask`—zero secret bytes ever reside in `CoreLogRing`, `BacktraceRing`, `.swbn` files, or crash dumps.
5. **Field masking (`D7`):** Resolve serializer chains from the static field table. Apply omission and denylist rules first. For eligible fields write only the replacement prefix and permitted suffix into the slot, without staging an unmasked copy. When `preserve_suffix <= 0` or the suffix would expose the whole value, write the prefix alone. Preserve valid UTF-8 boundaries.

**D7 suffix units (draft).** Count Unicode scalar values in eligible, bounded UTF-8
text. A suffix of one retains `é` in `Aé`. Zero, negative configuration, oversized
requests and invalid input must not expose the entire field. Reject negative counts
at freeze. For zero, a count at least the field length, invalid UTF-8, binary input
or insufficient output space, use the replacement alone. Apply omission first.
Never copy the original into the worker ring and redact it later.

---

## 10. Normative Production Configuration Schema & Safe Defaults

`AppPlan.freeze()` enforces `max_record_bytes <= (ring_bytes_per_core - error_reserve_bytes) / 4` so wraparound + reserve never starves large valid records.

| Parameter | Default | Hard Allowed Range | Rationale |
|---|---:|---|---|
| `ring_bytes_per_core` | `512 KiB` | `64 KiB..16 MiB` (power of 2) | Fixed `INV-M8` ring memory per worker core |
| `error_reserve_bytes` | `64 KiB` | `8 KiB..ring/4` | Protects `ERROR`/`FATAL` records when `INFO` floods |
| `backtrace_capacity_bytes` | `16 KiB` | `0..128 KiB` | Worker-private `DEBUG`/`TRACE` circular buffer |
| `backtrace_cooldown_ms` | `100` | `0..60,000` | Prevents `ERROR` storms from amplifying ring bandwidth |
| `max_bound_context_bytes` | `256` | `64..1,024` | Inline `log.bind` / `contextualize` cap (0 slab allocs) |
| `max_field_bytes` | `4,096` | `64..32,768` | Prevents single string from blowing ring slot |
| `max_record_bytes` | `8,192` | `512..(ring - reserve)/4` | Bounded 8-B-aligned contiguous frame size |
| `reorder_grace_us` | `50` | `0..5,000` | Non-stalling k-way merge horizon for in-flight writes |
| `flush_interval_us` | `1,000` (1 ms) | `100..100,000` | Balances tail latency vs. `writev` batching |
| `batch_bytes` | `65,536` (64 KiB) | `4,096..1,048,576` | Coalesced sink write & `SweetBin` max chunk ceiling |
| `shutdown_drain_timeout_ms` | `5,000` | `100..30,000` | Bounded graceful shutdown drain |
| `sampler_tick_ms` | `1,000` | `100..60,000` | Zap tick-window interval |
| `sampler_first_n` | `100` | `1..10,000` | Always emit first `N` occurrences per callsite/tick |
| `sampler_thereafter_m` | `100` | `1..10,000` | Emit `1/M` after `first_n` |
| `file_max_bytes` | `100 MiB` | `1 MiB..10 GiB` | Per-file rotation threshold |
| `file_max_files` | `10` | `1..100` | Hard disk ceiling (`file_max_bytes * (max_files + 1)`) |
| `file_mode` | `0600` | `0600` or `0640` | Explicit `openat` mode overriding permissive `umask` |

---

## 11. Production Self-Monitoring Metrics (`sweet_log_*`)

- `sweet_log_emitted_total{level}` (Counter — worker-local)
- `sweet_log_dropped_total{core, level}` (Counter — alerts immediately if `> 0` for `ERROR`)
- `sweet_log_sampled_out_total{level}` (Counter)
- `sweet_log_sink_dropped_total{sink}` (Counter — incomplete deliveries, bounded configured sink IDs)
- `sweet_log_dropped_oversized_total` (Counter — UDP lines exceeding the encoded datagram limit)
- `sweet_log_queue_depth` (Gauge — pending records, Observability M9)
- `sweet_log_flush_lag_ms` (Gauge — elapsed time since last drain)
- `sweet_log_ring_fill_ratio{core}` (Gauge — `0.0..1.0`, alert at `> 0.80`)
- `sweet_log_flusher_lag_us` (Histogram — `now_tsc - frame.tsc_raw` at flush time)
- `sweet_log_clock_clamps_total` & `sweet_log_clock_reanchors_total` (Counters — monotonic floor clamps & VM migration re-anchors)
- `sweet_log_sink_write_bytes_total{sink}` & `sweet_log_sink_errors_total{sink}` (Counters)
- `sweet_log_backtrace_dumps_total{core}` & `sweet_log_corrupt_frames_total` (Counters)

---

## 12. DR-19 regression ledger

This table is the live ledger: it defines each defect, and its rows give the order to execute. The IDs follow the [R5 §3.1.3](../../../docs/research/05-observability.md) defect list, which records their origin. Each row needs evidence on the actual logging path before closure. A separate Photon component test alone cannot establish that the live logger uses it.

| Defect ID | Required change | Regression test |
|---|---|---|
| `D4` | Replace file read/rewrite with persistent append | Seed a file, append twice with rotation off, inject short writes and verify exact bytes, one open, no reread or truncation. |
| `D5` | Reuse the UDP socket, close at teardown and cap datagrams | Count socket opens and closes across sends and failures. For encoded lengths 2047, 2048 and 2049 bytes, receive two whole datagrams and count one oversized drop. |
| `D1` | Remove hot-path object and string allocation | Run E1 on enabled calls, including dynamic fields. Require zero worker allocations. |
| `D2` | Publish bounded slots safely across threads | Run E3 with forced wrap and saturation. Check per-core sequence for duplicates, reordering and losses beyond counted drops. |
| `D3` | Run the dedicated multi-core flusher | Enqueue from a worker, then idle it. Require drain on another thread without a caller-side flush. |
| `D9` | Replace the logical clock | Freeze coarse time for multiple events, advance a tick, then step wall time backwards. Verify cached timing and FIFO across the jump. |
| `D11` | Support TRACE alongside the existing five levels | Exercise all six levels at each filter threshold, including TRACE below DEBUG. |
| `D12` | Resolve source locations from static callsites | Log identical templates on two lines, then check distinct and correct file/line metadata. |
| `D10` | Remove production entry history | Verify production sinks retain no entries during E8. Allow a test-only sink to collect expected output. |
| `D6` | Rename and reopen for rotation | Force rollover and verify the previous file survives, every line appears once and the new segment decodes independently. |
| `D7` | Honor `preserve_suffix` under redaction policy | For eligible fields check zero, short and whole-value suffixes. Repeat with secret and denylisted fields and scan raw rings for leaked bytes. |
| `D8` | Fix deterministic and random sampling | Replay fixed vectors from one callsite at an intermediate rate that yields both keep and skip. Compare decisions twice and test a controlled per-core random stream separately. Vary message length, verify metadata and assert ERROR/FATAL bypass even at zero rate. |

At baseline `1109985`, [the UDP helper](../../../src/sweet/platform/linux.mojo) closes each socket after `sendto`. The historical leak report alone cannot establish a current leak. Count **opens** as well as outstanding fds to detect per-message churn. Likewise, [the worker-local FIFO](../../../src/sweet/logging/queue.mojo) already uses bounded indices. Its constant-time dequeue does not demonstrate safe cross-thread publication.

### Photon and hardening checks

For citations to the old Photon matrix at `1109985` only, translate each former `D<n>` to `P<n>` with the same number. The R5 ledger and DR-19 retain their original D IDs. For example, cite the consumer use-after-free check as `P4` and file append as `D4`. Hardening IDs are unchanged.

| Defect ID | Structural Prevention in Photon v2 | Falsifying Test |
|---|---|---|
| `P1` (Invalid JSON / UTF-8 escaping) | SIMD RFC 8259 escaper (`0x00..0x1F`, `"`, `\`, `U+2028`/`2029`) + `\ufffd` invalid-UTF-8 replacement | Differential fuzz vs. RFC 8259 parser (100k random raw byte slices) |
| `P2` (Split UTF-8 on truncation) | UTF-8 continuation/lead-byte backup (`(b & 0xC0) == 0x80`) | Truncate 2/3/4-byte UTF-8 codepoints at every byte boundary |
| `P3` (Missing `\n` / line corruption) | Single-record framing before `writev`; rotation never splits a line or `SweetBin` chunk | Multi-core stress + rotation verifying every line parses as valid JSON |
| `P4` (SPSC data race / consumer UAF) | Release/Acquire fences + `read_pos` published *strictly after* formatting into `out_buf` (§6.2) | TSAN / stress soak + TLA+ post-format release model |
| `P5` (Wraparound sentinel collision / overrun) | 64 B `CL0`/`CL1` + 8-B cursor alignment (`tail_space >= 8`) + `flags_len` at `[0..4)` (`!= 0xFFFFFFFF`) | Property test forcing `tsc_raw[31:0] == 0xFFFFFFFF` & wrap at `cap - 8` |
| `P6` (Non-atomic / symlink-unsafe rotation) | Pinned `dir_fd` + `openat(O_NOFOLLOW\|O_CLOEXEC, 0600)` + `fstat` regular check + `renameat` | Symlink/FIFO/hardlink attack suite + 100 rapid concurrent rotations |
| `P7` (Unbounded disk growth / compression stall) | Hard `file_max_bytes * (max_files + 1)` cap + `<= 64 KiB`/tick incremental compression | Disk-quota test + 100 MiB Zstd rotation asserting `0` ring drops |
| `P8` (Slow network sink stalls stdout/workers) | Isolated per-sink bounded buffer + `Degraded` FSM state | Blackholed TCP sink while asserting stdout latency `< 2 ms` |
| `P9` (Silent drop loss) | Monotonic `drop_count_*` + synthetic `log.dropped` record | Disable sampling, saturate the ring and check `published + ring_dropped == attempted`. At shutdown check `completed + sink_dropped == routed` independently for each sink |
| `P10` (Shutdown log loss) | `Draining` FSM drains until `all(r == w)` or `shutdown_drain_timeout_ms` | Emit 10,000 logs then immediate `SIGTERM`; assert 10,000 persisted |
| `P11` (Secret leakage across rings/dumps) | Producer-side 0-byte `@secret` omission + `COMPTIME_ALLOW_DIAGNOSE=False` in prod | Scan raw `CoreLogRing`, `BacktraceRing`, `.swbn`, NDJSON, & crash dump for secret bytes |
| `P12` (Clock skew / idle-core stall / NTP jump) | `InvariantTSC` probe + `CLOCK_MONOTONIC` slope + `reorder_grace_us` + `max` monotonic floor | Simulate an idle core, delayed backtrace, normal forward gap, small backward step and VM jump. Check FIFO and clamp counts. A 100 ms delayed backtrace alone emits zero jumps. A simulated calibration step emits one jump |
| `H1` (TTY ANSI / OSC 52 / BiDi injection) | Escape `0x00..0x1F`, `0x7F`, C1, `U+2028/2029`, and BiDi codepoints in TTY user strings | Inject `\x1b]52;...`, `\r`, `\n`, and `U+202E` payloads in TTY mode |
| `H2` (`log.bind` global slab exhaustion / UAF) | Two-tier `static_ctx_id` (`UInt16`) + inline `BoundContext` (`<= 256 B`) in `LogRecordFrame` | 10M per-request `log.bind(req_id=i)` loop asserting 0 heap/slab growth & 0 ABA mixups |
| `H3` (`BacktraceRing` worker vs. Flusher race) | Worker-private `BacktraceRing` (`!Send`) drained by owning worker into `CoreLogRing` on `ERROR` | Concurrent `DEBUG` flood + `ERROR` triggers under TSAN |
| `H4` (`SweetBin` integer overflow / OOM / loop) | 64-bit `payload_len <= 1 MiB` check + mandatory header+payload CRC32C + `aligned >= 40` | Fuzz `sweet analyze` with `payload_len=0xFFFFFFF8`, `aligned=0`, OOB `callsite_id` |
| `H5` (`SIGSEGV` handler recursive fault / hang) | `sigaltstack` + `SA_RESETHAND` + `crash_latch` + `committed_seq` & `.rodata` bounds check | Trigger `SIGSEGV` mid-`BacktraceRing` write with corrupted ring cursor |
| `H6` (Rotated `.swbn` undecodable standalone) | Emit `SWBN` + `CallsiteDict` + `PrebakedContextDict` preamble on every rotated file | Rotate 5 `.swbn` files; decode file #4 standalone with `sweet analyze` |

---

## 13. Chosen-Ones Systems Optimizations (Normative Fast Paths)

1. **Shadow-Cursor Batched SPSC Ring + Collision-Free `flags_len` Skip-to-Zero (§6):** Eliminates cross-core MESI cache-line ping-pong by keeping `cached_read_pos` local to the producer, placing `flags_len` at offset `0` so `SKIP_TO_ZERO` never aliases `tsc_raw`, and publishing `read_pos` strictly after formatting a batch—keeping worker hot-path latency inside L1D (`~15 ns` `[design]`) even at 64 cores.
2. **Producer-Side Zero-Byte `@secret` Omission + Core-Private `BacktraceRing` Drain:** By omitting `@secret` bytes before touching `CoreLogRing` or `BacktraceRing`, and draining `BacktraceRing` on the owning worker into `CoreLogRing` on `ERROR`, Photon v2 makes both secret-in-memory leaks and cross-thread `BacktraceRing` races structurally impossible while doing *less* work on the hot path.
3. **Unified `Flusher` I/O Coalescing with `WideEvent` & Causal `FlightRecorder` Slices:** `sweet-logger` and `sweet-observability` share a single off-core `Flusher` thread and 64 KiB `writev()` buffer, eliminating thread sprawl while allowing `ERROR` logs and promoted `p99.9` `WideEvent`s to attach the exact `[fr_start_seq..fr_end_seq]` microsecond core-timeline slice.

---

## 14. Loguru-Inspired DX & AX Layer (Zero-Cost Lowering)

Loguru's ergonomics are beloved by developers and coding agents alike, but Python's runtime reflection (`inspect.currentframe()`) would destroy hot-path latency. Photon v2 delivers **identical ergonomics at zero hot-path cost** by splitting static metadata into `.rodata` and formatting into the off-core `Flusher`:

| Loguru Feature | Photon v2 Mojo Lowering | Hot-Path Cost | DX / AX Benefit |
|---|---|---|---|
| **Zero-config default** (`from sweet.log import log`) | Default static `Flusher` auto-detects `isatty(2)` once at startup: ANSI/BiDi-sanitized pretty format on TTY, NDJSON on non-TTY | `0 ns` | Instant safe readability in dev; machine-parseable NDJSON in prod without boilerplate |
| **`log.bind(k=v)` & `with_static(k=v)`** | Startup `with_static` interns `static_ctx_id: UInt16`; dynamic `bind` pre-encodes inline `BoundContext` (`<= 256 B`, `@secret` redacted) | `~0.5–1 ns` L1 copy | Unlimited per-request entity loggers with zero slab exhaustion and zero UAF |
| **`with log.contextualize(k=v):`** | Pushes bounded `ContextFrame` onto core-local `RequestContext` stack (max depth 8, 0 allocs); popped on scope exit / park reset | `~1 ns` | Automatic correlation across nested calls without threading logger args everywhere |
| **`log.opt(lazy=True)`** | Short-circuits before evaluating argument closure if `Callsite.interest == NEVER` or sampled out | `~0.5 ns` | Expensive debug summaries cost literally nothing when disabled |
| **`log.catch` / `FailureChain` + `diagnose`** | Captures typed `Outcome::Fail(E)`/`Abort` cause chain + `file:line:op_id`; `diagnose` is compile-time stripped in prod (`COMPTIME_ALLOW_DIAGNOSE=False`) and `@secret` + denylist masked in dev | Only on error path | Gives humans & coding agents structured root-cause state without leaking prod secrets |
| **Custom levels (`log.level(...)`)** | Registered at `AppPlan.freeze()` into `.rodata` level table (`0..255`) using allowlisted ANSI SGR color enums | `0 ns` | Domain levels (`AUDIT`, `SECURITY`, `METRIC`) with full sampler/filter support |
| **Declarative rotation/retention/compression** | Hardened `openat`/`0600` `Size`/`Daily`/`Interval` rotation, `MaxFiles`/`MaxAge` retention, `<= 64 KiB`/tick Zstd/Gzip compression | `0 ns` on worker | Production log lifecycle in 1 line of config without stalling the `Flusher` |
| **AX Callsite Catalog (`sweet logs callsites --json`)** | Dumps `.rodata` `CallsiteDescriptor` table offline: `{callsite_id, level, module, msg, fields, secret_mask, source_span}` | Offline CLI | Agents inspect every log schema, verify 64-bit `@secret` redaction, and write exact `sweet analyze` queries without booting the server |
