# R5 — Observability: Zero/Low-Allocation Logging ("Photon") + The Missing Metrics & Tracing Spec

**Research report** — 2026-11-28
**Project:** sweet (Mojo, thread-per-core, io_uring, zero/near-zero heap allocations on the request hot path)
**Binding constraint:** Observability must never break the zero-alloc hot path.
**Companion material read:** `.kiro/specs/sweet-api-framework/design.md` (Component 11, RequestContext Model 1), `.kiro/specs/http-client-and-logger-enhancement/requirements.md` (Reqs 10–15, 17, 20, 22, 24, 26), `docs/rough_plan_server.md` ("Photon" section), implemented `src/sweet/logging/**` (read-only), slice specs `docs/superpowers/specs/2026-06-01-logger-core-shared-worker-design.md` and `2026-06-01-logger-udp-network-sink-design.md`, master `.kiro/specs/sweet-api-framework/requirements.md` Req 24, `.kiro/specs/mojo-orm/design.md` Infrastructure Layer telemetry prose.

Numbers below are labeled **[measured]** (from a cited source's own benchmark), **[est.]** (engineering estimate with basis), or **[design]** (property of the proposed design).

---

## 1. Lead findings

**F1. Compile-time level stripping has strong three-language precedent; Mojo supports it, but the *what gets stripped* tier differs, and that difference is the whole game.**
Zig's `std.log` takes the message level as a `comptime` parameter, with root-file `std_options` and per-scope levels: calls below the configured level "compile to nothing" — the formatting body is eliminated (`lib/std/log.zig`; [Zig std.log guide](https://www.ziglang.in/learn/standard-library/logging), [UEFI bootloader writeup confirming removal at compile time](https://hv.smallkirby.com/en/bootloader/uefi_log)). spdlog's `SPDLOG_ACTIVE_LEVEL` expands macros to empty statements **at the call site**, so arguments are never evaluated — with the operational caveat that it must be defined before the first include and does not touch runtime levels ([spdlog issues #1268](https://github.com/gabime/spdlog/issues/1268), [#1267](https://github.com/gabime/spdlog/issues/1267), [#3156](https://github.com/gabime/spdlog/issues/3156)). The Rust `log` crate's `max_level_*` / `release_max_level_*` Cargo features set a static `STATIC_MAX_LEVEL` that the macros test at the call site, again skipping argument evaluation ([rust-lang/log issue #348](https://github.com/rust-lang/log/issues/348), [log 0.4 source](https://crates.io/crates/log/0.4.34/code)).
Mojo **does** have the needed primitive: `comptime if` "keeps only the live branch" and comptime code cannot depend on runtime input ([Mojo compile-time cheat sheet, v1.2.0](https://mojolang.static.modular.com/docs/reference/cheat-sheets/compile-time), [feature toggles](https://mojolang.static.modular.com/docs/tools/feature-toggles)). **Version-dependent:** `comptime if`/`comptime for` are the current spellings of the older `@parameter if`/`@parameter for` + `alias` (unification discussed in [RFC #190](https://github.com/modular/modular/discussions/190)); older toolchains in this repo's history may only have `@parameter if`.
**The critical nuance:** Zig strips the *callee body* (dead formatting; caller arguments are still semantically evaluated unless the optimizer deletes a trivially-empty inlined callee and the args are pure), whereas spdlog/Rust strip *at the call site* (arguments never evaluated). Mojo today has no user AST macros, so a comptime-if inside an `@inline` log method yields the Zig tier: formatting/serialization/I-O gone, but a side-effectful argument expression could still run. The spec below therefore defines a **purity contract** for log arguments and treats "arguments never evaluated" as an *experiment to verify* (E2), not a guarantee. Fallback: a runtime level check costs one predictable branch **[est.] ~0.5–1 ns** and stays allocation-free — acceptable for INFO+; reserve comptime stripping for DEBUG/TRACE.

**F2. The implemented logger (`src/sweet/logging/**`, ~580 lines) is a spec-faithful skeleton, not a hot-path logger. Concrete defects (all verified by reading the code):**
- Every log call allocates: `LogEntry` + `Dict[String,String]` fields + repeated `String` concatenation in `LogEntry.to_json()` (`logger.mojo`). Violates enhancement Req 10.1 (arena zero-alloc) and Req 26 (alloc profiling).
- The queue is `List[String]` with `entries.pop(0)` — O(n) dequeue, **not** lock-free, **not** thread-safe (`queue.mojo`). Reqs 11.1–11.2 (lock-free queue, background worker) are unimplemented: `LogWorker.start()` only sets a bool (`worker.mojo`); there is no thread.
- The file sink re-reads the **entire file** and rewrites it on every line: `existing = path.read_text(); path.write_text(existing + entry)` (`sink.mojo`) — O(n²) I/O, no append mode, no buffering.
- The UDP sink creates a **new socket per message and never closes it** (fd leak) and re-parses the destination string per write (`sink.mojo`, `send_udp_payload`).
- Rotation truncates in place (`existing = ""`) — data loss, unlike the nginx rename+reopen pattern (§Axis 5).
- `FieldSerializer.serialize` computes a suffix-preserving path but **always returns `replacement_prefix`** (`serializer.mojo`) — Req 13.2 behavior is broken.
- Sampling "deterministic" mode hashes `len(message)`; "random" mode adds `level.value * 13` (`sampler.mojo`) — neither is deterministic-on-content nor random.
- Timestamps come from a logical `tick()` counter (`clock_ms += delta_ms`, default 1 ms per log), not from any clock (`logger.mojo`).
- `LogSink.entries` appends **every** written line and is never trimmed — unbounded memory growth.
- Only 5 levels (DEBUG..FATAL); Component 11 specifies 6 (TRACE..FATAL).
- No source location is captured anywhere (Component 11 requires it).
The merge-ready amendments in §3.1 fix each of these at spec level with named invariants.

**F3. The single most dangerous design risk in the Photon plan is pointer-based `.bind()` context.** The rough plan says `.bind()` "creates a lightweight Span struct that holds a pointer to the parent logger's static context" and that the serializer "traverses the pointers backward" at flush time. On a thread-per-core server with a dedicated Flusher core, **the request arena is freed before the flusher drains the ring** — arena-pointed context strings would be read after free. Seastar's ownership law is the exact precedent: data is owned by one shard, cross-shard access is message passing, and `foreign_ptr<>` exists specifically to return ownership *to the owning shard* for destruction ([Seastar memory allocation docs](https://docs.seastar.io/master/split/24.html), [SMP module](https://docs.seastar.io/master/group__smp-module.html)). LMAX Disruptor's law is the other half: ring entries are **pre-allocated and reused forever** ("immortal as far as garbage collector is concerned", [Disruptor paper](https://lmax-exchange.github.io/disruptor/disruptor.html)). The corrected contract (§3.1 INV-L1..L6, §Axis 3 ownership table): the hot path **pre-serializes NDJSON bytes into fixed ring slots**; dynamic string *values* are **copied** into the slot; only compile-time-static keys/templates (a Nanolog-style callsite metadata table) are *borrowed* by reference. NanoLog (USENIX ATC '18) is the production proof that runtime recording can touch only dynamic args while static metadata lives in a one-time sidecar ([NanoLog paper](https://www.usenix.org/system/files/conference/atc18/atc18-yang.pdf), [platformlab/nanolog](https://github.com/platformlab/nanolog)).

**F4. Coarse time caching is production-validated — pick the OS facility, not just a per-tick `clock_gettime`.** vDSO `clock_gettime(CLOCK_MONOTONIC)` costs **~20 ns / ~60 cycles** [measured, widely reproduced; HN/berthub/systutorials in §Axis 4]. `CLOCK_REALTIME_COARSE`/`CLOCK_MONOTONIC_COARSE` are **pure userspace memory reads** (kernel updates values per jiffy; 1–4 ms granularity depending on HZ) and Red Hat's tuning guide explicitly recommends them for application timestamping/logging. Seastar's `lowres_clock` (10 ms, timer-refreshed cached time; `include/seastar/core/timer.hh`) is the thread-per-core precedent. Photon's "one clock read per event-loop tick" maps directly onto `CLOCK_REALTIME_COARSE` per tick. Cross-core skew is bounded by the tick interval; log *ordering* across cores must be defined by `(core_id, per-core sequence)` rather than timestamp precision — declare "sub-millisecond cross-core ordering not guaranteed" as a documented property (§3.1).

**F5. The UDP sink is legitimate for V1 — syslog-over-UDP is the exact precedent — but needs framing, a size guard, and a persistent socket.** RFC 5426 (syslog over UDP) caps datagrams at 2048 octets and openly accepts loss; RFC 5424 defines the message format; RFC 6587 (TCP) is the documented escalation when delivery guarantees are needed; RFC 8085 governs UDP usage. The current sweet sink sends one raw line per datagram with a per-message socket and no size cap; amendments in §3.1 fix this. TCP/TLS/OTLP stay **non-goals** for the sink (consistent with the UDP slice spec) with a documented escalation trigger.

**F6. Metrics: adopt the Seastar/ScyllaDB model wholesale — per-core metric cells written only by the owning core, merged at scrape with declared aggregation.** This is a *direct* fit for thread-per-core: no atomics on the record path **[est.] ~1–2 ns/op** for a plain add vs ~5–30 ns for contended atomics. Seastar registers metrics per shard and lets the exporter apply `sum/avg/min/max` aggregation ([seastar::metrics namespace](https://docs.seastar.io/master/namespaceseastar_1_1metrics.html)); ScyllaDB exposes both per-shard and aggregated series. Expose Prometheus **text** format: gzip-compressed scrapes erase the protobuf size advantage, and OpenMetrics text is a regular grammar designed for cheap parsing ([OpenMetrics protobuf-vs-text analysis](https://github.com/OpenObservability/OpenMetrics/blob/main/legacy/markdown/protobuf_vs_text.md)). Histograms: pre-allocated log-linear buckets — HdrHistogram's guarantee is "constant memory footprint, no allocation involved in recording" ([HdrHistogram](https://hdrhistogram.github.io/HdrHistogram/), Gil Tene); DDSketch (VLDB 2019) is the mergeable fixed-size alternative with relative-error guarantees ([DDSketch paper](https://www.vldb.org/pvldb/vol12/p2195-masson.pdf)). Cardinality discipline per [Prometheus naming practices](https://prometheus.io/docs/practices/naming): labels only for bounded sets — encoded in the spec as a comptime **CardinalityGuard**.

**F7. Tracing: W3C Trace Context parses zero-alloc into a fixed struct carried explicitly in the existing `RequestContext`.** `traceparent: 00-<32 lowercase hex>-<16 hex>-<2 hex>`, with MUST-validate rules (all-zero ids invalid, `ff` version invalid) ([W3C Trace Context](https://www.w3.org/TR/trace-context), [Level 2](https://www.w3.org/TR/trace-context-2), [2019 CR validation text](https://www.w3.org/TR/2019/CR-trace-context-20190509)). In a thread-per-core runtime with no async preemption there is **no ambient context problem**: the context travels in the request context (design.md Model 1 already has the carrier). Head sampling in-process, deterministic on trace-id low bits (consistent across services, same contract as OTel's probability samplers — [OTel sampling concepts](https://opentelemetry.io/docs/concepts/sampling)); tail sampling stays **out of process** because it requires all spans of a trace on one collector instance ([tailsamplingprocessor README](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/main/processor/tailsamplingprocessor/README.md)) and memory-buffers whole traces ([Elastic tail-sampling memory analysis](https://www.elastic.co/observability-labs/blog/tail-sampling-memory-opentelemetry)). V1 exports sampled spans as NDJSON **through the existing Photon pipeline** — this simultaneously satisfies log↔trace correlation, which the OTel log data model defines via `trace_id`/`span_id` fields on log records ([OTel log data model appendix](https://github.com/open-telemetry/opentelemetry-specification/blob/main/specification/logs/data-model-appendix.md)). OTLP protobuf export is V2 with collector-style batch + drop-on-full semantics ([batch processor README](https://github.com/open-telemetry/opentelemetry-collector/blob/main/processor/batchprocessor/README.md), [exporterhelper sending_queue migration](https://opentelemetry.io/blog/2026/collector-batching-migration)).

**F8. Req 24 becomes two merge-ready specs** (§3.2) — a Metrics spec (registry, per-core cells, CardinalityGuard, `/metrics` admin endpoint, aggregated exposition, self-metrics) and a Tracing spec (TraceContext, parse, sampling, span rings, correlation, export tiers) — intended for placement at `.kiro/specs/sweet-observability/{requirements,design}.md`. Every mechanism carries an explicit owner/freed-when contract (§3.2 "Ownership & lifetimes").

---

## 2. Evidence tables

### Axis 1 — Compile-time level stripping

| System | Mechanism | What is stripped | Strip point | Source |
|---|---|---|---|---|
| Zig `std.log` | `message_level` is a `comptime` param; root `std_options.log_level` + per-scope | Untaken branch's body: formatting + I/O compiled out ("compile to nothing") | Callee body (comptime-if inside `log`); caller args semantically evaluated unless optimizer deletes empty callee + pure args | `lib/std/log.zig`; [Zig logging guide](https://www.ziglang.in/learn/standard-library/logging); [UEFI log writeup](https://hv.smallkirby.com/en/bootloader/uefi_log); [CLI-change caveat SO](https://stackoverflow.com/questions/79582375/how-can-i-change-std-log-log-level-from-the-command-line-in-zig) |
| C++ spdlog | `SPDLOG_ACTIVE_LEVEL` → macros expand to empty statements | Whole statement incl. argument evaluation | **Call-site macro** | [spdlog docs](https://spdlog.readthedocs.io/en/latest); issues [#1268](https://github.com/gabime/spdlog/issues/1268), [#1267](https://github.com/gabime/spdlog/issues/1267), [#3156](https://github.com/gabime/spdlog/issues/3156) (define-before-include pitfall) |
| Rust `log` | Cargo features `max_level_*` / `release_max_level_*` set `STATIC_MAX_LEVEL`; macros guard at expansion | Whole statement incl. args when feature disables level | **Call-site macro** | [rust-lang/log #348](https://github.com/rust-lang/log/issues/348); [log 0.4.34 source (max_level_off/release_log)](https://crates.io/crates/log/0.4.34/code); [SO summary](https://stackoverflow.com/questions/34538397/is-it-possible-to-change-the-log-level-for-an-application-at-compile-time) |
| Mojo | `comptime if` keeps only live branch; `comptime` values; `[]` parameters; comptime code cannot use runtime input, file I/O, foreign calls, or raising functions | Untaken branch eliminated (callee-body tier) | Callee body (`@inline` method + comptime-if); call-site tier needs future AST macros or user-side comptime-if wrappers | [Mojo compile-time cheat sheet v1.2.0](https://mojolang.static.modular.com/docs/reference/cheat-sheets/compile-time) ("comptime if keeps only the live branch"; "Everything used in compile-time code must be known at compile time"); [feature toggles](https://mojolang.static.modular.com/docs/tools/feature-toggles); [RFC #190 alias/@parameter→comptime](https://github.com/modular/modular/discussions/190) |
| Tokio `tracing` (adjacent) | Static `Metadata`/`Callsite` registered once; fields via `FieldSet`/visitor; filtered events expand to ~zero cost | Formatting and recording | Runtime filter on static callsite (not compile-time) | [tracing-core docs](https://docs.rs/tracing-core); [Tokio tracing design blog](https://tokio.rs/blog/2019-08-tracing) |

**Design conclusion:** three tiers — T0 runtime guard (1 branch), T1 callee-body comptime strip (dead formatting/IO; arg evaluation may remain), T2 call-site strip (args never evaluated). Zig=T1(+optimizer), spdlog/Rust=T2, Mojo=T1 native today. Photon spec: T1 via `comptime if` inside parametric `@inline` methods + **purity contract** on args; T2 pattern documented as `comptime if` at call site for ultra-hot debug calls; version dependence flagged.

### Axis 2 — Zero-alloc formatting

| System / artifact | Evidence | Numbers (labeled) | Source |
|---|---|---|---|
| Rust `core::fmt` | `format_args!` builds a stack `Arguments` referencing static string pieces; `write!` writes pieces into any `Write` sink — formatting itself allocates nothing; allocations come only from the sink (e.g., `String` growth) | 0 allocs inherent to formatting **[design, from semantics]** | `library/core/src/fmt/mod.rs`; [std::fmt docs](https://doc.rust-lang.org/std/fmt/); [io::Write::write_fmt](https://doc.rust-lang.org/std/io/trait.Write.html#method.write_fmt) |
| Ryū (float→decimal) | Shortest round-trip double formatting using only fixed-size integer ops; complete correctness proof; "simpler and approximately 3× faster than the previously fastest implementation" (Grisu-era) **[measured in paper]** | ~20–60 ns/double **[est., modern x86; Lemire 2026 shows Ryū still near fastest]** | [PLDI 2018 page](https://pldi18.sigplan.org/details/pldi-2018-papers/20/Ry-Fast-Float-to-String-Conversion); [dtolnay/ryu](https://github.com/dtolnay/ryu); [ulfjack/ryu](https://github.com/ulfjack/ryu); [Lemire, "Converting floats to strings quickly" (2026)](https://lemire.me/blog/2026/02/01/converting-floats-to-strings-quickly) |
| itoa / simdjson `to_chars` | Integer path formats into a caller-supplied **40-byte stack buffer**, no heap; simdjson doubles use Grisu2 shortest output | Integers: 10–30 ns **[est.]**; specialized itoa work reports <2 ns **[measured, cited paper]** | [simdjson `src/to_chars.cpp`](https://github.com/simdjson/simdjson/blob/master/src/to_chars.cpp) (integer path credits dtolnay/itoa-style approach); [dtolnay/itoa](https://github.com/dtolnay/itoa); [arXiv: integer→decimal under two nanoseconds](https://arxiv.org/pdf/2604.26019) |
| Go `log/slog` vs zap/zerolog | Field-list APIs allocate per call unless keys precompiled; zerolog/HaloLog reach 0 allocs/op by writing straight into a byte buffer | slog: several allocs/call **[est., Better Stack tables]**; HaloLog claims 0 allocs/op at 22.6 ns/line **[measured, project's committed benchmarks]** | [Go blog: Structured Logging with slog](https://go.dev/blog/slog); [Better Stack Go logging benchmarks](https://betterstack-community.github.io/go-logging-benchmarks); [HaloLog](https://github.com/go-gen-ecosystem/halolog); [Encore 2026 logging article](https://encore.dev/articles/go-logging) |
| Pino (engine) | Main thread serializes NDJSON into a SharedArrayBuffer (`thread-stream`); `sonic-boom` buffers and writes large chunks; heavy transports in worker thread | Justifies Photon's "raw NDJSON + async sink" split | [Pino transports.md](https://github.com/pinojs/pino/blob/main/docs/transports.md); [asynchronous.md](https://github.com/pinojs/pino/blob/main/docs/asynchronous.md); [sonic-boom README](https://github.com/mcollina/sonic-boom/blob/master/README.md); [getpino.io](https://getpino.io) |
| Loguru (DX) | `logger.bind(key=value)` contextual logging without repeating fields; interpreter context means DX-first, engine cost irrelevant to Photon — but the *API shape* is the precedent for `.bind()` | n/a | [Loguru docs](https://loguru.readthedocs.io) (`logger.bind`) |
| Tokio `tracing` fields | Static field names (callsite metadata) + visitor writes values → no allocation when fields are static | 0 allocs for static fields **[design]** | [tracing-core docs](https://docs.rs/tracing-core) |

**Design conclusion:** Photon's "write JSON bytes directly into the slot with comptime-known keys" is the zerolog/HaloLog/tracing pattern expressed in Mojo; number formatting should use Ryū-style (floats) and itoa-style 40-byte stack buffers (ints) algorithms implemented natively (Mojo FFI-averse constraint); current `String(...)`/`+=` paths must be replaced (see §3.1 A2).

### Axis 3 — Handoff across threads (SPSC ring → flusher core)

| System | Mechanism relevant to Photon | Source |
|---|---|---|
| Seastar (thread-per-core, same runtime class as sweet) | Data owned by one shard; cross-shard access by message passing; `foreign_ptr<>` wraps data owned by another shard and **destroys it on the native shard**; "alien" (non-seastar) threads can't use the shard allocator and must malloc | [Memory allocation in Seastar](https://docs.seastar.io/master/split/24.html); [SMP module docs](https://docs.seastar.io/master/group__smp-module.html); [memory.hh](https://github.com/scylladb/seastar/blob/master/include/seastar/core/memory.hh); [foreign_ptr patch discussion](https://groups.google.com/g/seastar-dev/c/WmphaZW2__8); [ScyllaDB memory-barriers blog](https://www.scylladb.com/2018/02/15/memory-barriers-seastar-linux) |
| LMAX Disruptor | Pre-allocated ring entries reused via claimed sequences; 2-phase publish (claim slot → publish sequence); entries "immortal as far as GC is concerned" | [Disruptor paper](https://lmax-exchange.github.io/disruptor/disruptor.html); [Trisha Gee, Dissecting the Disruptor](https://trishagee.com/2011/06/22/dissecting_the_disruptor_whats_so_special_about_a_ring_buffer); [user guide (2-phase publish)](https://github.com/lmax-exchange/disruptor/blob/master/src/docs/asciidoc/en/user-guide/10_using_the_disruptor.adoc) |
| NanoLog | Runtime records only **dynamic args** in compact non-delimited binary format; static metadata (fmt string, level, file:line) written once to sidecar; human-readable output produced post-hoc by a separate extractor; ~nanosecond-level record latency **[measured in paper]** | [USENIX ATC '18 PDF](https://www.usenix.org/system/files/conference/atc18/atc18-yang.pdf); [platformlab/nanolog](https://github.com/platformlab/nanolog) |
| Rust `tracing-appender` `non_blocking` | Dedicated writer thread + bounded channel; **lossy**: buffered events dropped when full with a lossy drop counter; `WorkerGuard` must live for program lifetime or logs are lost; documented flush-guarantee bug | [non_blocking module docs](https://docs.rs/tracing-appender/latest/tracing_appender/non_blocking/index.html); [WorkerGuard docs](https://docs.rs/tracing-appender/latest/tracing_appender/non_blocking/struct.WorkerGuard.html); [issue #1120](https://github.com/tokio-rs/tracing/issues/1120) |
| Rust `ringbuf` / crossbeam SPSC (context) | Widely used SPSC primitives; sweet must implement its own fixed-slot ring in Mojo (FFI-averse) | crate docs; treat as design context, not dependency |

**Ownership table — what a log record owns vs borrows when it crosses cores (the request arena is gone):**

| Payload element | Own/Borrow | Lifetime owner | Freed when |
|---|---|---|---|
| Slot header (len, level, callsite_id, ts_ms, core_id, seq) | Owned copy | Ring slot | Slot reused after flusher consumes |
| NDJSON body bytes (incl. copied dynamic field values) | **Owned copy** | Ring slot | Slot reused |
| Message template / static field keys / level labels | **Borrow** of process-static comptime table | Callsite metadata table (process lifetime) | Never (process lifetime) |
| Pointer into request arena (current plan's `.bind()` context) | **FORBIDDEN** — replaced by copied values | — | — |
| Sink-owned buffers (stdout/file/UDP) | Owned by sink | LoggerCore worker | Core teardown |

This table is normative: it is restated as INV-L1..L6 in §3.1.

### Axis 4 — Timestamps (coarse caching per tick)

| Mechanism | Cost / behavior | Suitability | Source |
|---|---|---|---|
| vDSO `clock_gettime(CLOCK_MONOTONIC)` | **~20 ns / ~60 cycles** [measured, widely reproduced]; TSC + mult/shift arithmetic | Fine-grained spans | [Bert Hubert vDSO internals](https://berthub.eu/articles/posts/on-linux-vdso-and-clockgettime); [systutorials clock comparison](https://www.systutorials.com/measuring-time-accurately-in-programs); [HN discussion](https://news.ycombinator.com/item?id=18519735) |
| `CLOCK_REALTIME_COARSE` / `CLOCK_MONOTONIC_COARSE` | Pure userspace memory lookup; values updated per jiffy (1–4 ms); no TSC math, no calibration; Red Hat **recommends for application timestamping/logging** | Log timestamps | [Red Hat real-time tuning guide, coarse clocks](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux_for_real_time/7/html/tuning_guide/using_coarse_posix_clocks_for_application_timestamping) |
| TSC (`rdtsc`) | Few ns [est.]; needs invariant-TSC + calibration | Span durations (monotonic) | [systutorials](https://www.systutorials.com/measuring-time-accurately-in-programs) |
| Seastar `lowres_clock` | Cached time refreshed by a timer; 10 ms resolution; documented as "suitable for most timeouts"; shard-local | Production thread-per-core precedent for cached time | [seastar timer.hh](https://github.com/scylladb/seastar/blob/master/include/seastar/core/timer.hh); [timer class docs](https://docs.seastar.io/master/classseastar_1_1timer.html); [timers module](https://docs.seastar.io/master/group__timers.html) |
| Seastar `manual_clock` | Deterministic clock for tests | Testing Photon/scheduler | [Seastar docs/tutorials](https://docs.seastar.io/master/tutorial.html) |

**Design conclusion:** per-event-loop-tick `CLOCK_REALTIME_COARSE` read into a per-core `cached_timestamp_ms` **[cost: ~2–10 ns/read, est.]**; Photon claims in the rough plan ("0.5 ms stale") match coarse granularity. Cross-core skew ≤ tick interval; ordering = `(core_id, seq)`. Span *durations* may use monotonic TSC math only in the request timer, not per log line.

### Axis 5 — Sinks & delivery

| System / standard | Evidence | Implication for sweet |
|---|---|---|
| nginx log rotation | Rotation delegated to external `logrotate` + rename + `USR1`/`nginx -s reopen` reopens fds in master and workers | Sweet V1: prefer external rotation (SIGHUP/USR1 reopen handler in Flusher); in-process size-based rotation = rename current + reopen, **never truncate in place** (current bug) | [nginx control docs (log rotation)](https://nginx.org/en/docs/control.html); [ServerFault pattern](https://serverfault.com/questions/336276/nginx-host-server-log-rotation-all-sites) |
| RFC 5426 (syslog over UDP) | Datagram max **2048 octets**; explicitly accepts loss (UDP); message format in RFC 5424; UDP usage updated by RFC 8085 | Sweet UDP sink: one NDJSON line per datagram, 2048-byte guard, drop+counter, persistent socket | [RFC 5424 entry](https://standards.globalspec.com/std/1414652/ietf-rfc-5424); [RFC 6587 (TCP transport)](http://pike.lysator.liu.se/docs/ietf/rfc/65/rfc6587.xml); Siemens RFC 5424/5426 reference |
| RFC 6587 (syslog over TCP) | Octet-counting / non-transparent framing | Documented escalation when delivery guarantees needed (stays non-goal in V1 per UDP slice spec) | [RFC 6587](http://pike.lysator.liu.se/docs/ietf/rfc/65/rfc6587.xml) |
| Uber zap (multi-sink isolation) | `zapcore.NewTee` fans out to cores; logger writes *its own internal errors* to `ErrorOutput` (stderr) rather than panicking or failing the app | Matches sweet Req 14.4 (continue to other sinks) + per-sink `error_count`; adds: never propagate sink errors to caller, throttled internal error line | [pkg.go.dev go.uber.org/zap](https://pkg.go.dev/go.uber.org/zap); [zap example_test.go (NewTee)](https://github.com/uber-go/zap/blob/master/example_test.go) |
| `tracing-appender` | Drop counter on full channel; WorkerGuard shutdown semantics | Sweet flush()/shutdown design + dropped counter surfaced as self-metric | [non_blocking docs](https://docs.rs/tracing-appender/latest/tracing_appender/non_blocking/index.html) |

### Axis 6 — Metrics design

| Mechanism | Evidence | Source |
|---|---|---|
| Per-shard metrics + scrape-time aggregation | Seastar registers metrics per shard; exporter applies declared `aggregation` (sum/avg/min/max) to merge shards into one logical series; ScyllaDB ships shard-level and aggregated series | [seastar::metrics namespace](https://docs.seastar.io/master/namespaceseastar_1_1metrics.html); [Seastar metrics overview slides](https://www.slideshare.net/slideshow/seastar-metrics/229036236) |
| Cardinality discipline | "Do not use labels to store dimensions with high cardinality (user IDs, emails…)"; each unique label combination = a new time series; naming: base units, `_total`, `_count`, `_sum` | [Prometheus metric & label naming](https://prometheus.io/docs/practices/naming); [cardinality explosion explainers](https://grafana.com/blog/how-to-manage-high-cardinality-metrics-in-prometheus-and-kubernetes) |
| Histogram memory | HdrHistogram: "memory footprint is constant, with no allocation operations involved in recording data values"; log-linear bucket layout | [HdrHistogram site](https://hdrhistogram.github.io/HdrHistogram/); [HdrHistogram repo (variants/footprint)](https://github.com/HdrHistogram/HdrHistogram) |
| Mergeable quantiles | DDSketch (VLDB 2019): fully mergeable, fixed-size variants, relative-error guarantee; add/merge ~10–100 ns **[measured in paper]** | [DDSketch paper](https://www.vldb.org/pvldb/vol12/p2195-masson.pdf); [Datadog engineering blog](https://www.datadoghq.com/blog/engineering/computing-accurate-percentiles-with-ddsketch) |
| Exposition format cost | gzip-compressed scrapes ⇒ "no noticeable size difference" text vs protobuf; OpenMetrics text defined as regular grammar for small fast parsers; OpenMetrics since merged back into Prometheus | [OpenMetrics protobuf_vs_text.md](https://github.com/OpenObservability/OpenMetrics/blob/main/legacy/markdown/protobuf_vs_text.md); [OpenMetrics 1.0 spec](https://prometheus.io/docs/specs/om/open_metrics_spec) |
| Pull vs push | Prometheus pull: server-initiated scrape, app does zero work between scrapes; collectd push keeps an agent shipping constantly | [Prometheus overview/comparison docs](https://prometheus.io/docs/introduction/overview/) |
| Sweet-specific gap | Req 24 bullets only (histograms p50–p999, per-core RPS, arena utilization, pool stats, queue depth, error rates, Prometheus export, trace IDs); ORM design has `AtomicInt` counters + a `Histogram` in the pool struct (`.kiro/specs/mojo-orm/design.md` Infrastructure Layer) | §3.2 specifies registry, per-core cells, guard, endpoint, self-metrics |

### Axis 7 — Tracing design

| Mechanism | Evidence | Source |
|---|---|---|
| `traceparent` format + strict validation | `00-<32 lowercase hex trace-id>-<16 hex span-id>-<2 hex flags>`; MUST check 32/16 hex; all-zero ids invalid; `ff` version invalid | [W3C Trace Context](https://www.w3.org/TR/trace-context); [Level 2](https://www.w3.org/TR/trace-context-2); [2019 CR text](https://www.w3.org/TR/2019/CR-trace-context-20190509) |
| Head vs tail sampling | Head: decided up front (probability), deterministic, but can't keep slow/failed traces by policy; Tail: full-context policies, but all spans must reach one collector instance; memory cost of buffering traces | [OTel sampling concepts](https://opentelemetry.io/docs/concepts/sampling); [tailsamplingprocessor README](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/main/processor/tailsamplingprocessor/README.md); [OTel blog: tail sampling](https://opentelemetry.io/blog/2022/tail-sampling); [Elastic memory analysis](https://www.elastic.co/observability-labs/blog/tail-sampling-memory-opentelemetry) |
| Log↔trace correlation | OTel LogRecord data model defines `trace_id`, `span_id`, `trace_flags` fields populated from active span context | [OTel log data model appendix](https://github.com/open-telemetry/opentelemetry-specification/blob/main/specification/logs/data-model-appendix.md) |
| Export batching/drop | Batch processor groups spans before export (fewer, larger requests); exporterhelper `sending_queue` + `retry_on_failure`; queue-full ⇒ drop unless persistence configured; batching migrating into exporters | [batchprocessor README](https://github.com/open-telemetry/opentelemetry-collector/blob/main/processor/batchprocessor/README.md); [collector batching migration blog](https://opentelemetry.io/blog/2026/collector-batching-migration); [exporterhelper discussion #14177](https://github.com/open-telemetry/opentelemetry-collector/discussions/14177) |
| Context propagation in a non-async runtime | Thread-per-core ⇒ no task preemption between request start/end on one core; explicit context field (sweet design.md Model 1 `RequestContext`) replaces ambient/task-local propagation | design.md Model 1; Seastar shard-local ownership docs (§Axis 3) |
| Allocation-free span lifecycle | NanoLog precedent (runtime writes dynamic args only); HdrHistogram-style fixed records; Photon slot machinery reusable | §Axis 2/3 sources |

### Axis 8 — Integration (what Req 24 becomes)

| Concern | Decision | Basis |
|---|---|---|
| Naming | `sweet_<subsystem>_<unit>` snake_case, base units (seconds, bytes), `_total` for counters; per-core series only where skew matters | [Prometheus naming practices](https://prometheus.io/docs/practices/naming) |
| CardinalityGuard | Comptime-declared label schema; runtime label values only from bounded allowlists (route-id table, method enum, status class); overflow → rejection counter | Prometheus practices; Seastar aggregation model |
| `/metrics` endpoint | Admin port (separate from data plane); Prometheus text; per-core merge at scrape; scrape work uses a scrape arena; no locks on hot path | Seastar metrics; OpenMetrics grammar; zero-alloc constraint |
| Correlation | `request_id` = trace_id hex (32 chars) unless an external request id must be preserved (then both logged); every request-path log line carries `trace_id`,`span_id` | OTel log data model; W3C trace-id as the single correlation key |
| Req 24 rewrite | Req 24's 8 bullets map onto OM-Req M1–M10 and T-Req T1–T9 in §3.2 | — |

---

## 3. Spec refinement

### 3.1 Merge-ready "Logging" amendments (Photon hardening)

These are edit-ready. 3.1.1 amends `.kiro/specs/sweet-api-framework/design.md` Component 11; 3.1.2 amends `.kiro/specs/http-client-and-logger-enhancement/requirements.md` (Reqs 10–15) and adds shutdown/self-metrics requirements.

#### 3.1.1 Amendments to Component 11 (design.md)

Replace the `LogRecord`/`Logger.log` model with the wire-slot model, and add the following subsections (text to paste):

> **11.1 Log wire slot and callsite metadata (replaces `LogRecord`)**
>
> A log statement is identified at compile time by a **callsite id**: a row in a process-static, comptime-built `CallsiteTable` holding the message template bytes, the static field keys, the level, and the source location string (`file:line:col` captured via Mojo source-location facilities; if the compiler does not yet expose them, capture `file`/`line` via comptime constants — **version-dependent, verify**).
>
> The runtime hot path never constructs a `Dict`, `LogEntry`, or `String`. It writes one fixed-layout **wire slot** into the per-core SPSC ring:
>
> ```mojo
> struct LogSlot:              # fixed size, e.g. 256 B default
>     var len: UInt16          # bytes used
>     var level: UInt8
>     var callsite_id: UInt32  # index into CallsiteTable
>     var ts_ms: Int64         # from per-core cached_timestamp (coarse clock)
>     var core_id: UInt8
>     var seq: UInt64          # per-core monotonic sequence
>     var payload: [N]UInt8    # pre-serialized NDJSON field values / msg bytes
> ```
>
> Serialization is direct byte writing into `payload` with comptime-known key bytes (struct reflection per the rough plan). Integers use an itoa-style algorithm into a stack scratch buffer; floats use a Ryū-style shortest-round-trip algorithm (native Mojo implementations; no FFI).
>
> **11.2 Ownership and handoff invariants**
>
> - **INV-L1 (static borrow only):** the ring payload may borrow only process-lifetime static bytes (callsite table, level labels). Every dynamic value is **copied** into the slot.
> - **INV-L2 (no arena escape):** no pointer into a request arena, stack frame, or child-logger field dict may be stored in a slot. The request arena is freed before the Flusher drains.
> - **INV-L3 (slot ownership):** a slot is owned by the ring from publish until the Flusher consumes it; during sink `write()` it is owned by the sink call; the slot is reusable immediately after consume.
> - **INV-L4 (callsite table):** process-lifetime, read-only after startup, never freed.
> - **INV-L5 (child loggers):** a child logger holds pointers **only** to static context bytes and copies any dynamic bound values at slot-write time; adding a sink on the parent affects the child (shared `LoggerCore`, per 2026-06-01 slice spec); `flush()` on parent or child drains the same queue.
> - **INV-L6 (flusher ownership):** the Flusher thread owns the drain batch buffer per batch; freed per batch. Sinks own their transport state (stdout buffer, append fd, UDP socket) for the core's lifetime.
>
> **11.3 Timestamps**
>
> Each core refreshes `cached_timestamp_ms` **once per event loop tick** using `CLOCK_REALTIME_COARSE` (vDSO, userspace memory read). Log lines never read the clock directly. Cross-core ordering is defined by `(core_id, seq)`, not timestamps; sub-millisecond cross-core ordering is explicitly not guaranteed. Span durations use a monotonic source (TSC-derived request timer), never per-log clock reads.
>
> **11.4 Compile-time level stripping**
>
> Levels are cut at **two points**: (a) *runtime* threshold per logger (always available, one branch); (b) *compile-time* `LOG_LEVEL` constant (`comptime value` / config parameter) — hot-path methods are `@inline` and begin with `comptime if CALLSITE_LEVEL < COMPILE_TIME_FLOOR: return`, which keeps only the live branch ("comptime if keeps only the live branch" — Mojo compile-time cheat sheet v1.2.0). Because Mojo (today) has no call-site macros, **argument expressions passed to a stripped call may still be evaluated** unless the optimizer eliminates the empty inlined callee and arguments are pure; therefore:
> - **Purity contract:** arguments to `logger.trace/debug` must be pure (no side effects, no raising). Documented; enforced by review; cheap `comptime assert`-able in tests.
> - The compile-time floor is version-dependent: `comptime if` (current) vs `@parameter if` (older toolchains) — gate on a `comptime` feature check or pin the toolchain.
> - Stripping is verified by experiment E2 (binary diff), not assumed.
>
> **11.5 Sinks**
>
> - **stdout:** buffered NDJSON to fd 1, flushed per tick phase-3 (single-core) or by Flusher batch (multi-core). NDJSON only; pretty-printing is out-of-process (pipe to `pino-pretty`-style tool).
> - **file:** long-lived append-mode fd; buffer in Flusher; rotation = external tool + reopen signal **preferred** (nginx pattern); built-in size rotation = rename `app.log → app.log.1` then reopen, never truncate in place.
> - **network:** UDP datagram per line; **persistent socket** created once; datagram capped at 2048 bytes (RFC 5426); oversized lines are dropped with a counter (`dropped_oversized`); loss is expected and documented. TCP/TLS/retries/OTLP remain non-goals (UDP slice spec) with the documented escalation trigger: durable delivery, TLS/auth, or an OTLP backend requirement.
> - **isolation:** per-sink `error_count`; a failing sink is tripped to `unavailable` (fail-fast, skip writes, retry health probe periodically) and must never propagate an error to the logging caller or panic (zap `ErrorOutput` precedent). Internal logger errors go to a throttled stderr line.
>
> **11.6 Source location** — captured per callsite in `CallsiteTable` (zero runtime cost), not per record.

#### 3.1.2 Amendments to http-client-and-logger-enhancement/requirements.md (Reqs 10–15) + additions

Edit-ready requirement text (replacements and additions):

> **Req 10 (amend) — High-Performance Structured Logging**
> 1. THE Logger SHALL write log messages as NDJSON bytes directly into fixed wire slots (Component 11 §11.1) and SHALL NOT construct Dict, LogEntry, or intermediate String objects on the hot path.
> 2. THE Logger SHALL measure allocations per log call in committed benchmarks; THE target SHALL be 0 heap allocations per call for enabled levels (Req 26.1 becomes an assertion, not a study).
> 3. THE Logger SHALL support six levels (TRACE, DEBUG, INFO, WARN, ERROR, FATAL) matching Component 11.
> 4. WHEN compile-time stripping is enabled, THE Logger SHALL eliminate the formatting body of stripped calls (comptime if), and arguments SHALL be pure per the documented purity contract.
> 5. THE Logger SHALL include timestamp (coarse cached clock), level, message, structured fields, and source location (via callsite metadata) in each entry.
>
> **Req 11 (amend) — Asynchronous Logging**
> 1. THE Log_Queue SHALL be a fixed-slot SPSC ring buffer per producer core; slots SHALL be pre-allocated at startup and reused (Disruptor model).
> 2. THE Log_Worker SHALL be a dedicated Flusher thread pinned to a flusher core in multi-core mode, draining per-core rings and writing batched blocks via io_uring; in single-core mode it SHALL be the event loop's Phase-3 flush.
> 3. WHEN the ring is full, THE Logger SHALL drop the record and increment a per-core `dropped` counter (drop mode, default) or apply bounded backpressure (block mode, opt-in per app).
> 4. THE Logger SHALL expose dropped counts and queue depth as self-metrics (Observability spec M9) in addition to the existing accessor.
> 5. THE framework SHALL provide a shutdown drain: on exit, flusher drains rings within a bounded deadline; any residual records are counted as dropped; a shutdown guard SHALL be held for program lifetime (WorkerGuard precedent, tracing-appender issue #1120).
> 6. WHEN flushing, THE flush() on parent or child SHALL drain the same shared pipeline (existing slice-spec invariant) and SHALL be best-effort, never raising.
>
> **Req 13 (amend) — Custom Serializers**
> 1. THE serializer chain SHALL match on field keys via the static callsite table (no per-call string compares against registered names where comptime matching suffices).
> 2. THE built-in serializers SHALL honor `preserve_suffix` (current implementation returns the replacement prefix unconditionally — fix).
> 3. THE serializer SHALL operate on slot bytes in place (masking during serialization), not on copies.
>
> **Req 15 (amend) — Log Sampling**
> 1. THE deterministic sampler SHALL derive its basis from a stable hash of the callsite id (template identity), not message length.
> 2. THE random sampler SHALL use the per-core CSPRNG, not level arithmetic.
> 3. Error/Fatal bypass SHALL be preserved (already implemented).
> 4. Sampled records SHALL carry `sample_rate` and `sampled=true` fields (already implemented).
>
> **New Req 27 — Sink transport correctness**
> 1. THE file sink SHALL append via a persistent fd; it SHALL NOT re-read the file to write.
> 2. THE network sink SHALL hold one socket for its lifetime and SHALL close it at core teardown.
> 3. WHEN rotation is in-process, rotation SHALL rename and reopen; it SHALL never truncate the active file in place.
> 4. THE memory-accounting sink (test-only) SHALL NOT retain entries in production configurations.
>
> **New Req 28 — Logger self-observability**
> 1. THE Logger SHALL expose: `dropped_total` (per core and sum), `queue_depth`, `sink_error_total{sink}`, `dropped_oversized_total`, `flush_lag_ms` (last drain age) — as metrics per the Observability spec M9.
> 2. THE correlation requirement: WHEN a request context carries trace context, THE Logger SHALL attach `trace_id` and `span_id` to every request-path log line automatically (Tracing spec T8).

#### 3.1.3 Current-implementation defect ledger (for the implementer; maps to amendments)

| # | File | Defect | Amendment |
|---|---|---|---|
| D1 | `logger.mojo` (`LogEntry`, `to_json`, Dict fields) | multi-alloc per call | 10.1, 11.1 |
| D2 | `queue.mojo` (`List[String]`, `pop(0)`) | O(n), not lock-free/thread-safe | 11.1 |
| D3 | `worker.mojo` (`start()` sets bool) | no background worker | 11.2 |
| D4 | `sink.mojo` file path (`read_text`+`write_text`) | O(n²) I/O, no append | 27.1 |
| D5 | `sink.mojo` UDP (`send_udp_payload` per message) | socket per msg, fd leak, no cap | 27.2, 11.5 |
| D6 | `sink.mojo` rotation (truncate in place) | data loss | 27.3 |
| D7 | `serializer.mojo` (`preserve_suffix` ignored) | masking broken | 13.2 |
| D8 | `sampler.mojo` (len-based "hash", level arithmetic) | sampling semantics wrong | 15.1–15.2 |
| D9 | `logger.mojo` (`tick()` logical clock) | timestamps not real time | 11.3 |
| D10 | `sink.mojo` (`entries.append` unbounded) | memory leak | 27.4 |
| D11 | `logger.mojo` (5 levels) | missing TRACE | 10.3 |
| D12 | all files | no source location | 11.6 / 10.5 |

### 3.2 New spec draft: "Observability: Metrics & Tracing"

Intended placement: `.kiro/specs/sweet-observability/requirements.md` + `design.md`. Written below in the repo's spec idiom (EARS-style acceptance criteria + design + invariants + correctness properties + tests + non-goals). This is the merge-ready draft; Req 24 of the master spec is superseded by M1–M10 + T1–T9 (keep Req 24 as a pointer).

#### requirements.md draft

> **Glossary:** Metric_Registry (static comptime table of metric descriptors), Core_Metrics (per-core metric cell owned by one core), Scrape (Prometheus pull over the admin `/metrics` endpoint), CardinalityGuard (comptime label-schema enforcement), Trace_Context (W3C traceparent-derived fixed struct), Span_Record (fixed-size arena-owned span), Span_Ring (per-core SPSC ring of span records), Head_Sampling (deterministic decision at trace start on trace_id bits).
>
> **Requirement M1 — Metric registry**
> 1. THE Metric_Registry SHALL declare every metric at compile time: name, help text, type (counter/gauge/histogram), unit, and label schema.
> 2. THE Metric_Registry SHALL reject undeclared metric names and label keys at compile time (comptime tables) where possible and at startup otherwise.
> 3. THE record path of any metric SHALL NOT allocate heap memory and SHALL NOT take locks.
> 4. THE Metric_Registry SHALL store per-core metric cells; each cell SHALL be written only by its owning core.
>
> **Requirement M2 — Counters**
> 1. WHEN a counter is incremented on a core, THE Core_Metrics cell SHALL perform a local (non-atomic when the cell is core-private) integer add.
> 2. THE Scrape SHALL merge per-core counters using the descriptor's aggregation (default sum).
> 3. THE merged counter series SHALL equal the total events recorded within one scrape interval (property P-M1).
>
> **Requirement M3 — Latency histograms**
> 1. THE framework SHALL record request latency into fixed log-linear buckets pre-allocated at startup (HdrHistogram-style, constant footprint).
> 2. THE /metrics endpoint SHALL expose cumulative buckets plus `_sum` and `_count` so quantiles (p50, p95, p99, p999) are computed by Prometheus; a DDSketch-style fixed sketch MAY be exposed as an alternative series for exact-ish p999.
> 3. THE histogram record path SHALL NOT allocate and SHALL complete in a bounded number of instructions (one bucket index computation + one add).
>
> **Requirement M4 — Per-core RPS**
> 1. THE framework SHALL expose total requests per core as counters merged by sum.
> 2. THE Scrape MAY additionally expose per-core series (`sweet_core` label) for skew debugging; per-core series count SHALL be bounded by core count.
>
> **Requirement M5 — Infrastructure gauges**
> 1. THE framework SHALL expose memory arena utilization, connection-pool statistics (created/reused/in-flight/idle/leaked), and background-task queue depth as gauges read at scrape time from owning-core state.
> 2. THE gauges SHALL NOT be sampled on the hot path.
>
> **Requirement M6 — Error rates**
> 1. THE framework SHALL count errors by a bounded, comptime-declared error-type enum (HTTP status class, timeout, decode failure, upstream failure, internal).
> 2. WHEN an error does not map to the enum, THE framework SHALL count it under `other` (never a new label value).
>
> **Requirement M7 — Prometheus exposition**
> 1. THE framework SHALL expose the admin `/metrics` endpoint serving Prometheus text format (OpenMetrics-compatible), on a port separate from the data plane.
> 2. THE Scrape SHALL merge per-core cells at scrape time per declared aggregations; merging SHALL be lock-tolerant (seqlock snapshot or per-core snapshot via the existing message channel).
> 3. THE scrape rendering SHALL write into a scrape-scoped arena buffer and SHALL NOT allocate from the global heap.
> 4. WHEN a scrape overlaps a hot-path write, THE reader SHALL retry the snapshot a bounded number of times and SHALL otherwise skip that core's delta (stale-read-avoidance), counting skips.
>
> **Requirement M8 — CardinalityGuard**
> 1. THE CardinalityGuard SHALL enforce comptime-declared label schemas; runtime label values SHALL only come from bounded allowlists (registered route ids, HTTP method enum, status class enum).
> 2. THE CardinalityGuard SHALL cap series per metric (default 512); WHEN the cap is exceeded, THE guard SHALL reject the label combination and increment `sweet_metrics_label_rejected_total`.
> 3. THE CardinalityGuard SHALL never accept raw request paths, user ids, emails, or trace ids as metric labels (Prometheus naming practices).
>
> **Requirement M9 — Self-metrics**
> 1. THE framework SHALL expose its own health metrics: log dropped totals, log queue depth, sink error totals, oversized-datagram drops, span-ring drops, metric scrape counts, label rejections, registry size (series count).
>
> **Requirement M10 — Performance and correctness tests**
> 1. THE committed benchmarks SHALL measure: counter increment ns, histogram record ns, gauge read ns at scrape, exposition bytes and render time for the full registry.
> 2. THE property tests SHALL verify P-M1 (sum of per-core counters equals recorded events), P-M2 (histogram bucket counts sum to `_count`), and P-M3 (0 heap allocations in record paths, measured).
>
> **Requirement T1 — Trace context struct**
> 1. THE Trace_Context SHALL be a fixed-size value type (16-byte trace id, 8-byte span id, 1-byte flags) carried explicitly in RequestContext (design.md Model 1); no ambient/global propagation state.
> 2. THE Trace_Context SHALL be copyable without heap allocation.
>
> **Requirement T2 — traceparent parsing**
> 1. WHEN a `traceparent` header is present, THE parser SHALL validate strictly per W3C Trace Context: exact lengths (32/16 hex chars), lowercase hex, non-zero ids, version not `ff`; invalid ⇒ treated as absent.
> 2. THE parser SHALL be a total function: no allocation, no raising, no panic, single pass over ≤ 55 bytes.
>
> **Requirement T3 — tracestate**
> 1. THE framework SHALL preserve a bounded (≤512-byte) raw `tracestate` value for pass-through; parsing vendor keys is out of scope for V1.
>
> **Requirement T4 — Root trace generation**
> 1. WHEN no valid traceparent exists, THE framework SHALL generate a 128-bit trace id from per-core CSPRNG state seeded from OS entropy at boot, without per-request syscalls or allocations.
> 2. THE generated trace id SHALL satisfy W3C global-uniqueness expectations (≥96 random bits) and SHALL NOT be all zeros.
>
> **Requirement T5 — Span records**
> 1. THE Span_Record SHALL be a fixed-size struct owned by the request arena: callsite span-name id (comptime table), trace/span/parent ids, start/end from the monotonic request timer, status enum, head-sampling decision.
> 2. THE span lifecycle SHALL NOT allocate: creation writes into the arena; completion copies fixed bytes into the per-core Span_Ring (INV-T3).
>
> **Requirement T6 — Head sampling**
> 1. THE framework SHALL decide sampling deterministically at trace start: `sampled = (trace_id low bits mod 10000) < rate_basis_points`, with the decision stored in flags and propagated.
> 2. THE same trace id SHALL receive the same decision in every service using this rule (cross-service consistency property P-T5).
> 3. WHEN sampling is disabled (rate=10000), all traces SHALL be recorded.
>
> **Requirement T7 — Span export**
> 1. V1: THE Span_Ring SHALL deliver sampled span records to the Flusher, which SHALL render them as NDJSON log events through the existing sink pipeline with fields `trace_id`, `span_id`, `parent_span_id`, `name`, `duration_ms`, `status`.
> 2. V2 (explicit later slice): an OTLP/protobuf exporter in the Flusher thread with batching and drop-on-full queue semantics; when the export queue is full, THE exporter SHALL drop and increment a dropped-spans counter (collector exporterhelper semantics).
> 3. THE span export path SHALL NOT allocate on the request thread.
>
> **Requirement T8 — Correlation**
> 1. WHEN trace context exists in RequestContext, THE Logger SHALL attach `trace_id` and `span_id` to every request-path log line (single source of truth: RequestContext).
> 2. THE access-log record SHALL include `request_id`; WHEN no external request id was supplied, `request_id` SHALL equal the trace id hex.
>
> **Requirement T9 — Tail sampling boundary**
> 1. Tail sampling SHALL be out of scope in-process (requires all spans of a trace on one collector instance; buffers whole traces in memory) and SHALL be delegated to an external collector in V2 deployments.

#### design.md draft (components, ownership, invariants, correctness properties, data flow)

> **Component M: Metrics**
>
> ```mojo
> @value struct MetricDesc: name/help/type/agg/labels(comptime table)
> struct CoreMetrics:                  # one per core, cache-line padded
>     var counters: StaticArray[UInt64, K]
>     var hist_buckets: StaticArray[UInt64, B]   # log-linear, pre-allocated
>     var gauge_slots: StaticArray[UInt64, G]    # written by owner at natural points
>     var seq: UInt64                            # seqlock word for scrape
> struct MetricRegistry:
>     var cells: StaticArray[CoreMetrics, num_cores]   # StaticArray of cells — NOT per-core heap
> ```
>
> **Record path (hot):** `counters[i] += 1` and `hist[bucket(lat)] += 1` on the owning core's cell — plain adds, no atomics, no locks **[est.] 1–2 ns**. Bucket index: log-linear clamp math, one multiply + clz.
>
> **Scrape path (cold):** for each core: seqlock snapshot (read seq, read cells, re-read seq; retry bounded per M7.4) → merge per descriptor aggregation → render text into scrape arena → socket write. Gauge semantics: pool/arena/queue gauges are read from owning-core state during snapshot (owner publishes them at natural checkpoints — request end, pool ops — into `gauge_slots`).
>
> **Aggregation mapping (Seastar model):** counters sum; latency histograms sum bucket-wise (`_sum` sums, `_count` sums); gauges: per descriptor sum or avg; per-core RPS: sum + optional per-core series.
>
> **Exposition:** Prometheus text, names `sweet_http_requests_total`, `sweet_http_request_duration_seconds_bucket/_sum/_count`, `sweet_arena_bytes_used`, `sweet_pool_*`, `sweet_task_queue_depth`, `sweet_errors_total{error_class}`, `sweet_core_requests_total{core}`, self-metrics under `sweet_self_*`. Base units seconds/bytes per Prometheus naming practices.
>
> **Component T: Tracing**
>
> ```mojo
> @value struct TraceContext:
>     var trace_id: [16]UInt8    # W3C trace-id
>     var span_id: [8]UInt8      # current span
>     var flags: UInt8           # bit0 = sampled
> # lives in RequestContext (explicit field), copied by value through middleware
>
> struct SpanRecord:                   # arena-owned, fixed size (~64 B)
>     var trace_id: [16]UInt8
>     var span_id: [8]UInt8
>     var parent_span_id: [8]UInt8
>     var name_id: UInt32              # comptime span-name table
>     var start_ns_rel: UInt64         # from monotonic request timer
>     var end_ns_rel: UInt64
>     var status: UInt8                # ok/error enum
> ```
>
> **Parse (T2):** one pass, fixed offsets (`00-` + 32 + `-` + 16 + `-` + 2 = 55 bytes); nibble table decode into two u64 halves; strict W3C validation; invalid ⇒ `TraceContext.absent` (no partial adoption).
>
> **Sampling (T6):** decision on trace_id bits — same algorithm everywhere ⇒ consistent cross-service decisions (head sampling contract from OTel concepts doc). Rate from config (runtime), default e.g. 10% in dev profiles.
>
> **Export (T7):** completed sampled spans → per-core Span_Ring (SPSC, same machinery as log ring, 128 B slots) → Flusher renders NDJSON through sink pipeline (V1) or OTLP batches (V2, batch+drop per exporterhelper semantics).
>
> **Data flow (one request):** accept → parse headers → parse traceparent (T2) or generate root (T4) → `RequestContext.trace_context` set once (INV-T1) → middleware/handlers write arena span records on span close (T5) → request end: root span record + access-log line (with trace fields, T8) → per-core rings drained by Flusher → NDJSON out; `/metrics` served from admin port independently.
>
> **Ownership & lifetimes (who owns what, freed when):**
>
> | Object | Owner | Freed when |
> |---|---|---|
> | `TraceContext` (in RequestContext) | Request arena / stack | Request end |
> | `SpanRecord` | Request arena | Request end (after copy to ring) |
> | Span_Ring slot | Ring | Reused after Flusher consumes |
> | Span NDJSON bytes / export batch | Flusher (per batch) | Per batch |
> | MetricRegistry + CoreMetrics cells | Process (static) | Never (process lifetime) |
> | Scrape render buffer | Scrape arena (per scrape) | End of scrape |
> | Callsite/span-name tables | Comptime/static | Never |
>
> **Invariants**
> - **INV-M1:** No heap allocation and no locks on any metric record path.
> - **INV-M2:** A `CoreMetrics` cell is written only by its owning core; scrape reads may be concurrent (seqlock guards torn reads).
> - **INV-M3:** Metric names/labels are comptime-declared; the runtime can only select from declared enums (CardinalityGuard).
> - **INV-M4:** Series count per metric ≤ cap (512 default); rejections are counted, never silently dropped.
> - **INV-T1:** A request carries exactly one trace id for its lifetime, set once at the edge.
> - **INV-T2:** traceparent parsing is total (no alloc/raise/panic) on any input.
> - **INV-T3:** A `SpanRecord`'s lifetime is within the request arena's; export copies fixed bytes into the ring — the ring never borrows arena memory.
> - **INV-T4:** Unsampled traces emit no span bytes except the root access-log line.
> - **INV-T5:** Span export never blocks or allocates on the request thread; overflow is dropped-and-counted.
>
> **Correctness properties (testable)**
> - **P-M1:** For any window between two scrapes, sum over cores of a counter delta equals the number of recorded events in that window (property test with injected event counts).
> - **P-M2:** Σ histogram bucket counts == `_count` for every exposed histogram.
> - **P-M3:** Record paths show 0 heap allocations (allocation-tracked test harness, Req M10.2).
> - **P-M4:** Snapshot retry never blocks the hot path longer than the bounded retry budget; skipped cores are counted.
> - **P-T1:** Parsing accepts the full valid W3C grammar and rejects every malformed case in the W3C test corpus.
> - **P-T2:** Root generation never yields all-zero trace/span ids; unique across 10^7 generated ids in a test window.
> - **P-T3:** For a fixed trace id, the sampling decision is stable across repeated invocations and across cores.
> - **P-T4:** Every request-path log line of a sampled request contains matching `trace_id`/`span_id` (correlation completeness for logged requests).
> - **P-T5:** Cross-service consistency: same decision function ⇒ same sampled flag for the same trace id (documented property of deterministic head sampling).
>
> **Non-goals (V1):** OTLP export (V2), tail sampling in-process (out-of-process forever), metric push (agentless pull only), histograms with unbounded cardinality, per-user/per-path metrics, TLS on /metrics (admin network segregation assumed), client-side span buffering beyond the ring.

---

## 4. Risk register

| ID | Risk | Severity | Evidence / basis | Mitigation |
|---|---|---|---|---|
| R-01 | Mojo comptime API drift: `comptime if` vs older `@parameter if`/`alias` naming; feature availability varies by toolchain | Medium | [Mojo cheat sheet v1.2.0](https://mojolang.static.modular.com/docs/reference/cheat-sheets/compile-time); [RFC #190](https://github.com/modular/modular/discussions/190); nightly release notes | Pin toolchain; comptime feature probe; keep runtime-threshold fallback (T0) always compiled in |
| R-02 | Stripped calls may still evaluate argument expressions (T1 vs T2 gap) | Medium-High | Zig callee-body semantics vs spdlog/Rust call-site macros (§Axis 1) | Purity contract; `@inline` + comptime-if pattern; verify with E2; document that side-effectful args are user error |
| R-03 | SPSC ring correctness in Mojo: atomics/memory-ordering maturity unproven in repo (current queue is not thread-safe) | High | `queue.mojo` is a plain `List[String]`; no atomics usage in src/sweet/logging | Start with the conservative variant: per-core ring drained by the *same core* in Phase-3 (single-core semantics) or via Seastar-style smp message to flusher; move to cross-core SPSC after E3 passes; seqlock for metrics |
| R-04 | Arena/stack pointers crossing cores → use-after-free at flush time (the `.bind()`-pointer risk in the rough plan) | Critical | Seastar `foreign_ptr` rationale (shard-local ownership, destruction on native shard); request arena freed pre-drain | INV-L1/L2 (copy rule): only static bytes borrowed; dynamic values copied into slots |
| R-05 | Twelve concrete defects in current implementation (D1–D12) shipped as "spec-complete" | High | §3.1.3 ledger, each verified in code | Adopt 3.1 amendments as slice specs; fix D4/D5 (data loss + fd leak) first |
| R-06 | Cross-core timestamp skew (≤ tick interval) misread as ordering | Low | Coarse clock granularity (Red Hat guide); Seastar 10 ms precedent | `(core_id, seq)` ordering; document bound; E4 to measure actual skew |
| R-07 | UDP sink loss + oversized datagrams; no framing | Medium | RFC 5426 (2048-octet cap, lossy) | 2048 guard + drop counters + persistent socket; documented TCP/OTLP escalation trigger |
| R-08 | Cardinality explosion from route/user labels as sweet grows | High | [Prometheus naming practices](https://prometheus.io/docs/practices/naming); cardinality postmortems | CardinalityGuard (M8) with comptime schemas + hard cap + rejection counter; CI test on registry series count |
| R-09 | Scrape reads racing hot-path writes (torn values) | Medium | shared cells read while owner writes | Seqlock snapshot + bounded retries (M7.4/P-M4); scrape on admin port only |
| R-10 | In-process tail sampling would buffer whole traces (memory blowup under load) | High (if attempted) | [tailsamplingprocessor constraint](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/main/processor/tailsamplingprocessor/README.md); [Elastic memory analysis](https://www.elastic.co/observability-labs/blog/tail-sampling-memory-opentelemetry) | Keep tail sampling out-of-process (T9 non-goal); head sampling only in V1 |
| R-11 | OTLP protobuf encoding allocations on Mojo unquantified | Medium | deferred design; no Mojo protobuf evidence | V2 only after E7; NDJSON V1 export keeps hot path clean |
| R-12 | Shutdown flush guarantee lost (logs vanish on exit) | Medium | [tracing-appender WorkerGuard bug #1120](https://github.com/tokio-rs/tracing/issues/1120) | Shutdown drain with deadline (Req 11.5); guard held for program lifetime; dropped totals surfaced |
| R-13 | Tracestate/other header passthrough unbounded → header-size abuse | Low | W3C tracestate is vendor key-value list | Bound raw value ≤512 B (T3.1), reject oversize as absent |
| R-14 | Metrics endpoint on data plane becomes a DoS vector | Medium | scrape cost scales with registry size | Admin port separation (M7.1), series cap (M8.2), E6 cost budget |

---

## 5. Open questions & experiments

**E1 — Allocations per log call: current serializer vs arena/slot writer.**
Method: build an allocation-counting harness (interposed allocator shim in the logging test binary, or `perf` malloc probes / valgrind massif-style counting) around (a) current `Logger.log` path (`LogEntry` + Dict + `to_json` concat) and (b) the proposed slot writer with 2 static + 2 dynamic fields. Run 10^6 calls, warm arena. **Expected [est.]:** (a) ~6–14 allocs/call (dict init, field inserts, ≥4 string concats, entry copies); (b) 0. Success criterion: (b) = 0; record (a) as the baseline in the logger benchmark suite (Req 26).

**E2 — Does comptime stripping remove the call *and* argument evaluation?**
Method: compile two binaries with `COMPILE_TIME_FLOOR = INFO` vs `DEBUG`, containing `logger.debug("x", hash(user))` with a side-effect counter in the argument. Check: (1) `nm`/objdump — no callsite symbol/branch in the INFO binary; (2) side-effect counter unchanged at runtime; (3) benchmark delta for a hot loop containing stripped calls. **Expected [est.]:** body eliminated (comptime if documented "keeps only the live branch"); arg evaluation eliminated only if the empty `@inline` callee is fully deleted — verify per toolchain version; if args still evaluate, adopt the lazy-closure variant (pass a comptime closure invoked inside the live branch) or call-site `comptime if` for critical debug logs.

**E3 — SPSC ring throughput and correctness across cores.**
Method: producer core publishes N fixed slots, flusher core drains; measure ops/s and lost/duplicate sequence numbers under saturation, at ring sizes 1k/8k/64k. **Expected [est.]:** >100M slot-ops/s (Disruptor/ringbuf ballpark), 0 lost/dupe with correct seq handling. Gate for replacing the conservative Phase-3/message drain (R-03).

**E4 — Clock costs and skew.**
Method: microbench vDSO `CLOCK_MONOTONIC`, `CLOCK_REALTIME_COARSE`, and a per-tick cached read; then run 2+ cores logging with per-tick caching and measure max pairwise skew of `cached_timestamp_ms` over 10 min. **Expected [est.]:** coarse/cached ≈ 2–10 ns vs monotonic ≈ 20–60 ns [measured anchors in §Axis 4]; skew ≤ tick interval. Success: skew ≤ 2 ticks; document in spec.

**E5 — Counter/histogram record cost.**
Method: bench `counters[i] += 1` (core-private) vs `AtomicAdd` contended by 8 cores; histogram record with log-linear bucket math. **Expected [est.]:** 1–2 ns private vs 5–30 ns contended; hist record < 20 ns; 0 allocations. Feeds Req M10.1 targets.

**E6 — Exposition cost.**
Method: full registry (~200–2000 series incl. 128-bucket histograms), render to text from per-core snapshots at scrape; measure bytes (raw + gzip) and render ns. **Expected [est.]:** < 1 ms render for 10k series; gzip closes the protobuf gap per OpenMetrics analysis. Success: scrape < 5 ms at target registry size; wire into admin-port load tests.

**E7 — traceparent parse cost + OTLP encode allocations (V2 gate).**
Method: bench strict parse over 10^6 random valid/invalid headers (**expected [est.] 20–40 ns**); for V2, prototype minimal OTLP span protobuf encoding and count allocations/slot — gate OTLP adoption on ≤1 alloc/span at the Flusher (never on request threads).

**E8 — Overload behavior drill.**
Method: saturate the log ring at 10× drain capacity for 60 s; assert: request-path latency unchanged (p99), dropped counter == dropped records, flush() drains within deadline after load stops, no unbounded memory (D10 regression test). Validates Req 11.3–11.5 and the WorkerGuard-style shutdown semantics.

**Open question for the language team:** does Mojo expose `__source_location()`-equivalent (file/line/col) at comptime today? If not, Component 11 §11.6 falls back to explicit `file=`/`line=` comptime constants at each callsite — uglier but still zero-cost. (Version-dependent; treat as feature-probe alongside E2.)

---

## Appendix — Primary-source index

- Mojo: [compile-time cheat sheet v1.2.0](https://mojolang.static.modular.com/docs/reference/cheat-sheets/compile-time) · [feature toggles](https://mojolang.static.modular.com/docs/tools/feature-toggles) · [RFC #190 (alias/@parameter→comptime)](https://github.com/modular/modular/discussions/190) · [Modular forum: metaprogramming](https://forum.modular.com/t/exploring-metaprogramming-in-mojo/1531)
- Zig: [std.log guide](https://www.ziglang.in/learn/standard-library/logging) · [Zig language reference](https://ziglang.org/documentation/master) · [UEFI bootloader log stripping](https://hv.smallkirby.com/en/bootloader/uefi_log) · [SO: CLI level change](https://stackoverflow.com/questions/79582375/how-can-i-change-std-log-log-level-from-the-command-line-in-zig)
- spdlog: [docs](https://spdlog.readthedocs.io/en/latest) · issues [#1268](https://github.com/gabime/spdlog/issues/1268) [#1267](https://github.com/gabime/spdlog/issues/1267) [#3156](https://github.com/gabime/spdlog/issues/3156) [#2975](https://github.com/gabime/spdlog/issues/2975)
- Rust log: [issue #348](https://github.com/rust-lang/log/issues/348) · [log 0.4.34 source](https://crates.io/crates/log/0.4.34/code) · [SO compile-time level](https://stackoverflow.com/questions/34538397/is-it-possible-to-change-the-log-level-for-an-application-at-compile-time)
- Formatting: [Ryū PLDI 2018](https://pldi18.sigplan.org/details/pldi-2018-papers/20/Ry-Fast-Float-to-String-Conversion) · [dtolnay/ryu](https://github.com/dtolnay/ryu) · [ulfjack/ryu](https://github.com/ulfjack/ryu) · [Lemire 2026](https://lemire.me/blog/2026/02/01/converting-floats-to-strings-quickly) · [arXiv itoa <2 ns](https://arxiv.org/pdf/2604.26019) · [simdjson src/to_chars.cpp](https://github.com/simdjson/simdjson/blob/master/src/to_chars.cpp) · [simdjson issue #1692](https://github.com/simdjson/simdjson/issues/1692) · [Go slog blog](https://go.dev/blog/slog) · [Better Stack Go benchmarks](https://betterstack-community.github.io/go-logging-benchmarks) · [HaloLog](https://github.com/go-gen-ecosystem/halolog) · [Encore 2026](https://encore.dev/articles/go-logging) · [tracing-core](https://docs.rs/tracing-core) · [Tokio tracing design](https://tokio.rs/blog/2019-08-tracing) · [Pino transports](https://github.com/pinojs/pino/blob/main/docs/transports.md) · [Pino async](https://github.com/pinojs/pino/blob/main/docs/asynchronous.md) · [sonic-boom](https://github.com/mcollina/sonic-boom/blob/master/README.md) · [Loguru](https://loguru.readthedocs.io)
- Handoff: [Seastar memory/alien docs](https://docs.seastar.io/master/split/24.html) · [SMP module](https://docs.seastar.io/master/group__smp-module.html) · [memory.hh](https://github.com/scylladb/seastar/blob/master/include/seastar/core/memory.hh) · [foreign_ptr discussion](https://groups.google.com/g/seastar-dev/c/WmphaZW2__8) · [ScyllaDB barriers blog](https://www.scylladb.com/2018/02/15/memory-barriers-seastar-linux) · [Disruptor paper](https://lmax-exchange.github.io/disruptor/disruptor.html) · [Trisha Gee ring buffer](https://trishagee.com/2011/06/22/dissecting_the_disruptor_whats_so_special_about_a_ring_buffer) · [Disruptor 2-phase publish](https://github.com/lmax-exchange/disruptor/blob/master/src/docs/asciidoc/en/user-guide/10_using_the_disruptor.adoc) · [NanoLog ATC'18](https://www.usenix.org/system/files/conference/atc18/atc18-yang.pdf) · [platformlab/nanolog](https://github.com/platformlab/nanolog) · [tracing-appender non_blocking](https://docs.rs/tracing-appender/latest/tracing_appender/non_blocking/index.html) · [WorkerGuard](https://docs.rs/tracing-appender/latest/tracing_appender/non_blocking/struct.WorkerGuard.html) · [tracing issue #1120](https://github.com/tokio-rs/tracing/issues/1120)
- Time: [Red Hat coarse clocks](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux_for_real_time/7/html/tuning_guide/using_coarse_posix_clocks_for_application_timestamping) · [systutorials](https://www.systutorials.com/measuring-time-accurately-in-programs) · [berthub vDSO](https://berthub.eu/articles/posts/on-linux-vdso-and-clockgettime) · [HN ~20 ns](https://news.ycombinator.com/item?id=18519735) · [Seastar timer.hh](https://github.com/scylladb/seastar/blob/master/include/seastar/core/timer.hh) · [Seastar timer docs](https://docs.seastar.io/master/classseastar_1_1timer.html)
- Sinks: [nginx control/log rotation](https://nginx.org/en/docs/control.html) · [RFC 5424 entry](https://standards.globalspec.com/std/1414652/ietf-rfc-5424) · [RFC 6587](http://pike.lysator.liu.se/docs/ietf/rfc/65/rfc6587.xml) · [zap pkg docs](https://pkg.go.dev/go.uber.org/zap) · [zap example NewTee](https://github.com/uber-go/zap/blob/master/example_test.go)
- Metrics: [seastar::metrics](https://docs.seastar.io/master/namespaceseastar_1_1metrics.html) · [Seastar metrics overview](https://www.slideshare.net/slideshow/seastar-metrics/229036236) · [Prometheus naming](https://prometheus.io/docs/practices/naming) · [Grafana cardinality](https://grafana.com/blog/how-to-manage-high-cardinality-metrics-in-prometheus-and-kubernetes) · [HdrHistogram](https://hdrhistogram.github.io/HdrHistogram/) · [HdrHistogram repo](https://github.com/HdrHistogram/HdrHistogram) · [DDSketch VLDB 2019](https://www.vldb.org/pvldb/vol12/p2195-masson.pdf) · [Datadog DDSketch blog](https://www.datadoghq.com/blog/engineering/computing-accurate-percentiles-with-ddsketch) · [OpenMetrics protobuf-vs-text](https://github.com/OpenObservability/OpenMetrics/blob/main/legacy/markdown/protobuf_vs_text.md) · [OpenMetrics spec](https://prometheus.io/docs/specs/om/open_metrics_spec) · [Prometheus overview](https://prometheus.io/docs/introduction/overview/)
- Tracing: [W3C Trace Context](https://www.w3.org/TR/trace-context) · [Level 2](https://www.w3.org/TR/trace-context-2) · [2019 CR validation](https://www.w3.org/TR/2019/CR-trace-context-20190509) · [OTel sampling](https://opentelemetry.io/docs/concepts/sampling) · [tailsamplingprocessor](https://github.com/open-telemetry/opentelemetry-collector-contrib/blob/main/processor/tailsamplingprocessor/README.md) · [OTel tail blog](https://opentelemetry.io/blog/2022/tail-sampling) · [Elastic tail memory](https://www.elastic.co/observability-labs/blog/tail-sampling-memory-opentelemetry) · [OTel log data model](https://github.com/open-telemetry/opentelemetry-specification/blob/main/specification/logs/data-model-appendix.md) · [batch processor](https://github.com/open-telemetry/opentelemetry-collector/blob/main/processor/batchprocessor/README.md) · [exporterhelper migration](https://opentelemetry.io/blog/2026/collector-batching-migration) · [collector discussion #14177](https://github.com/open-telemetry/opentelemetry-collector/discussions/14177)
