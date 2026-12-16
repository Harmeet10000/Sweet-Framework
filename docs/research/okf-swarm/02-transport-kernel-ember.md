---
type: Research
title: "OKF → Sweet (02): Transport, kernel boundary, zero-copy, and latency under load"
description: "Evidence-grounded spec deltas from the OKF bundle for Sweet transport/kernel behaviour: zero-copy boundary accounting, standing-queue (bufferbloat) budgets, BDP/autotuning traps, io_uring mediation, RSS/IRQ steering, kTLS per-direction state, mmap/wire-view lifetime, ghost-latency triage, and honest measurement bounds."
tags: [okf-swarm, transport, kernel, zero-copy, io_uring, bufferbloat, bdp, latency, sweet-server, sweet-http2, sweet-http3, sweet-http-client, sweet-memory]
generated:
  by: "opencode/muse-ember-1.1-free (agent 02)"
  at: "2026-12-16"
status: research-only
evidence_bounds: "OKF mechanisms are cited from kernel man pages / kernel docs / RFCs as recorded in each OKF file's evidence_scope. OKF repeatedly states no benchmark, packet capture, or kernel build was performed for its ingests (e.g. zero-copy-network-paths.md Evidence boundary; io-uring-security-and-identity.md Evidence boundary; ktls-record-offload.md evidence_scope). Every performance crossover below is therefore a measurement obligation for Sweet, never a claimed Sweet result. All proposed requirement/invariant/test IDs are PROPOSED and must be reconciled with the owning spec's ID space before adoption."
---

# 02 — Transport, kernel boundary, zero-copy, and latency under load

## Scope and sources inspected

OKF bundle root: `/home/harmeet/Desktop/OKF/knowledge/` (read-only). Read in full unless noted:

- `enhanced/zero-copy-network-paths.md` (499 lines) — primary source for T01/T02.
- `enhanced/wire-format-boundaries-11.md` (77) — retained-view hazard, T08.
- `enhanced/mmap-zero-copy-deserialization.md` (120) — faults/SIGBUS/alignment, T08.
- `enhanced/bufferbloat-latency-under-load.md` (228) — seven queues, CoDel/FQ-CoDel/CAKE/BBR, T03/T04.
- `enhanced/long-fat-pipe-trap.md` (180) — BDP arithmetic + corrections, T04.
- `enhanced/linux-readiness-and-polling.md` (241; sourced head lines 33-61, verbatim tail treated as history) — readiness ≠ completion, T13.
- `enhanced/io-uring-security-and-identity.md` (468) — identity/filtering/zero-copy roadmap maturity split, T05/T14.
- `enhanced/network-receive-path-scaling.md` (139) — RSS/IRQ/softnet, T06.
- `enhanced/ktls-record-offload.md` (231) — TLS_SW/TLS_HW/TOE split, T07.
- `enhanced/ghost-latency-cache-pollution.md` (359) — six competing ghost mechanisms, T09.
- `enhanced/instruction-cache-tax.md` (124) — front-end evidence discipline, T11.
- `enhanced/futex-contention.md` (142; sourced head lines 25-66, verbatim tail treated as history) — owner-vs-waiter, T10.
- `enhanced/latency-debugging.md` (425; sourced head lines 32-64, verbatim tail treated as history) — quantiles/off-CPU, T09/T13.
- `playbooks/auditing-bufferbloat-linux.md` (336, full), `playbooks/auditing-single-threaded-io-uring-systems.md` (229, full),
  `playbooks/auditing-long-fat-pipe-throughput.md` (161, full), `playbooks/auditing-nic-irq-affinity-and-rss.md` (125, full),
  `playbooks/auditing-thp-compaction-stalls.md` (93, headings + counter/mitigation procedure lines 22-85),
  `playbooks/auditing-mmap-vs-buffered-io.md` (80, headings + phases lines 25-72).
- `systems/research-and-corrections.md` (49) — no transport correction registered there; uncertainties preserved.
- `revisions/llm-weight-loading-2026-11-15.md` (95, full) — supersedes 3×-copy, alignment, MADV_WILLNEED claims; governs T08.
- `revisions/cfs-quota-throttling-2026-11-05.md` (82, full) — governs T09/T10 counter interpretation.
- `revisions/index.md` (4).

Sweet specs inspected (headings/indexed term census for all, close reads for the sections cited below):

- `.kiro/specs/sweet-server/{requirements,design,tasks,research}.md` — Req 5/6/8/11/12/13; design §3.3, §4, §5, §6.
- `.kiro/specs/sweet-http-client/{requirements,design,tasks}.md` — design §3.5-3.7, §4.1-4.2, §5, §6, §8.
- `.kiro/specs/sweet-http2/{requirements,design}.md` — Req 6/7/10; design §8, §9, §10, §13.
- `.kiro/specs/sweet-http3/{requirements,design}.md` — Req 9/10/11/NFR 4.1; design §4.3-4.4, §5, §6, §12.
- `.kiro/specs/sweet-memory/{requirements,design}.md` — Req 4/5/6; design INV-M1..M8, P-M1..P-M12, NUMA/THP passage.
- `.kiro/specs/sweet-api-framework/{execution-model,request-lifecycle-perf,native-migration,operation-ir,philosophy,requirements,implementation-roadmap,mojo-stability}.md` — close reads of execution-model (full), request-lifecycle Stage 10, operation-ir §5-6.
- `docs/research/04-http-transport.md` (394; lead findings F1-F11 + io_uring version-gate table lines 68-96).

Classification used throughout (per BRIEF rule 2): **[fact]** = primary-source fact as cited in OKF; **[inference]** = OKF-labelled engineering inference; **[proposal]** = this file's PROPOSED delta (never presented as an existing Sweet requirement); **[decision]** = owner choice left open.

## Executive verdict

Counts over the findings below (14 numbered findings + 1 sub-decision row T08b): **ADOPT 0 | AMEND 11 | NEW-SPEC 1 | REJECT 1 | OPEN 2** (T11 evidence-gate-vs-current-packing-claim, T08b static-asset owner assignment).

ADOPT is 0 because no OKF claim should be imported wholesale: where Sweet already embodies an OKF-consistent mechanism (two-phase `SEND_ZC` retirement, level-triggered epoll with retained suffix, open-loop calibrated-peak benchmarks, thread-per-core ownership), the honest delta is to make the *missing clauses* normative and testable — hence AMEND, not ADOPT.

Three highest-leverage findings:

1. **T01+T02 (P0) — "Zero copy" in Sweet is currently a threshold (≥4 KiB), not a boundary contract.** Sweet correctly pins buffers until `IORING_CQE_F_NOTIF` (INV-M4/P-M11), but no Sweet spec names, per mechanism, which copy disappears, what still moves (DMA, page refs, completions), who owns the bytes, and which event makes reuse safe; nor does any spec cover `sendfile` immutability/fairness, `MSG_ZEROCOPY` fallback detection, loopback invalidity, or outstanding-byte bounds. OKF's data-lifetime matrix is the missing normative table. Sources: `zero-copy-network-paths.md` lines 71-79, 314-378, 471-473.
2. **T03 (P0, NEW-SPEC) — Sweet bounds queues by bytes and counts, never by sojourn time, and has no loaded-latency/standing-queue audit.** A Sweet server can pass every throughput benchmark while a standing queue adds hundreds of ms to interactive traffic. OKF gives the seven-queue taxonomy, the byte→time target argument (5 ms queue = 625 KB @1 Gbps, 62.5 KB @100 Mbps), and a four-phase measurement protocol (idle/up/down/bidir + recovery) that Sweet's wrk2-only method does not include. Sources: `bufferbloat-latency-under-load.md` lines 63-101, 171-195; `auditing-bufferbloat-linux.md` Phases 0-6.
3. **T05 (P0) — Tier-1 io_uring enablement has no mediation gate.** Seccomp sees `io_uring_enter` once and the whole operation stream never; a Sweet deployment that permits io_uring under a plain seccomp profile permits everything downstream of it. OKF separates "bugs exist / policy can see it / policy is on" and gives the deployment checklist (`/proc/sys/kernel/io_uring_disabled`, `Seccomp:` field, runtime-emitted filters). Sweet's Tier-1 probe checks kernel features, not policy visibility. Sources: `io-uring-security-and-identity.md` lines 77-88, 140-167, 225-244.

Honest measurement bound for the whole file: OKF performed no benchmarks for these ingests. Thresholds quoted from kernel docs (e.g. `MSG_ZEROCOPY` "generally only effective at writes over around 10 KB", `zero-copy-network-paths.md:257`) are documented kernel guidance, not Sweet measurements. Every crossover in §Detailed proposals is therefore written as a *measurement obligation with a decision rule*, consistent with Sweet's existing `[design]`/`[est.]`/`[measured]` labelling (`sweet-http2/design.md:337`, `sweet-http3/design.md:345-356`).

## Findings table

| ID | Verdict/Pri | OKF source(s) | Sweet target spec(s) | Current coverage | Gap / contradiction | Proposed change | Evidence strength |
|---|---|---|---|---|---|---|---|
| T01 | AMEND P0 | `zero-copy-network-paths.md:71-124,153-157,241-251,365-378,420-441` | sweet-memory Req 4; sweet-server Req 13; sweet-http2 §10.2; execution-model Tier-1 | INV-M4 two-phase `SEND_ZC` + `Retiring_Quarantine` (memory design:339, P-M11:409); `SEND_ZC` ≥4 KiB `[design]` (http2 design:257, execution-model:16) | No per-mechanism boundary table; no `sendfile` path at all (static files unowned); 4 KiB threshold unreconciled with kernel ~10 KB `MSG_ZEROCOPY` guidance; no fallback (`SO_EE_CODE_ZEROCOPY_COPIED`) detection; no loopback-invalid rule | PROPOSED boundary matrix + per-mechanism clauses (sendfile immutability/chunk fairness, MSG_ZC/SEND_ZC crossover measurement, loopback prohibition) | [fact] man/kernel-doc mechanics; crossover = measurement obligation |
| T02 | AMEND P0 | `zero-copy-network-paths.md:253-313,342-363` | sweet-memory Req 4.4-4.5, Req 6; sweet-server Req 12.2 | `-ENOBUFS` counted, never hidden-retried (memory design:240, Req 4.4); quarantine off free list | No per-connection/global outstanding-ZC-byte caps; completion explicitly conflated risk unaddressed (`send()` return ≠ reuse ≠ peer receipt); `optmem_max`/locked-page limits unnamed; undrained error queue treated as leak nowhere | PROPOSED outstanding-byte budgets in the ledger + completion-semantics clauses + counters | [fact] kernel doc; caps are [proposal] |
| T03 | NEW-SPEC P0 | `bufferbloat-latency-under-load.md:75-89,171-195`; `auditing-bufferbloat-linux.md` Phases 0-6, matrix:227-238 | NEW candidate (owner: sweet-server until decided); interim sweet-server Req 13 | Byte/count bounds everywhere (server Req 5, memory Req 6); throughput+tail benchmarks under synthetic load only | No sojourn-time target; no seven-queue identification; no idle-vs-loaded added-latency metric; BDP-sized standing queue implicitly legitimate | PROPOSED candidate spec `sweet-loaded-latency` (PROPOSED ID space) + interim Req in sweet-server Req 13 | [fact] RFC 8289/8290/7567 + tc/ss semantics; thresholds workload-set |
| T04 | AMEND P0 | `long-fat-pipe-trap.md:47-118`; `auditing-long-fat-pipe-throughput.md` Steps 1-8 | sweet-http2 Req 6 / design §8.1; sweet-http-client design §8.1; sweet-server design §3.3 | H2 4 MiB windows + PING-based BDP estimator to 16 MiB (http2 design:180-182); client "BDP windows" Tier-1 mention (client design:248) | Estimator upscale ≠ negotiated-window verification; `SO_RCVBUF` disables autotuning + kernel-doubling trap unnamed; `tcp_mem` global-pressure backstop absent; per-flow×concurrency multiplication unpriced for H1/client; CUBIC-vs-BBR probing behaviour (2×BDP startup queue, ProbeRTT notch) unmodelled | PROPOSED BDP-budget clauses: negotiated-shape check, autotuning-disable rule, global `tcp_mem` accounting, time-target-not-BDP-standing-queue rule | [fact] RFC 7323/8312/5681/1191, socket(7), ip-sysctl |
| T05 | AMEND P0 | `io-uring-security-and-identity.md:63-88,140-244,395-418` | sweet-server Req 13.2; execution-model Tier-1; native-migration capability list | Runtime feature probe + Tier-0 fallback (server Req 13.2:195); S1 `@stable` inventory gate | Probe answers "can the kernel?" not "can policy see/enforce?"; seccomp blindness, `io_uring_disabled` states, cBPF-filter emission, and weakest-language law absent; Tier-1 could be silently unmediated in containers | PROPOSED Tier-1 mediation precondition + deployment checklist as admin-status facts | [fact] seccomp semantics + merged cBPF series as cited; emission by runtimes = [decision] |
| T06 | AMEND P1 | `network-receive-path-scaling.md:42-84`; `auditing-nic-irq-affinity-and-rss.md` §§1-6 | sweet-server design §4.2/§5.1; sweet-http3 design §6.2/Req 9 | `SO_REUSEPORT` accept sharding; H3 SCID eBPF steering; NUMA first-touch for memory (memory design:435) | Accept steering ≠ RX steering: no RSS indirection/`effective_affinity`/softnet evidence, no irqbalance governance, no single-flow-ordering rule, no persistence-after-reboot rule; worker↔RX-CPU locality (`SO_INCOMING_CPU`) unused | PROPOSED receive-steering audit clauses + admin facts; tuning remains operator-owned | [fact] kernel scaling/IRQ docs; fixes ranked by layer |
| T07 | AMEND P1 | `ktls-record-offload.md:41-102,104-145,181-195` | sweet-http2 Req 10.4 / design §4.3, §13.1; sweet-server design §5.1 | "SHOULD use Linux kTLS for eligible bulk…only after probing + equivalence measurement" (http2 Req:153); TlsProvider gate held | Single boolean "kTLS on" possible; TLS_SW/TLS_HW/TOE conflation risk; per-direction counters, fallback visibility, `EKEYEXPIRED`, control-record, retransmit/resync, key-exposure clauses absent; QUIC explicitly not kTLS unstated | PROPOSED per-direction capability reporting + fallback-observability clauses; TOE explicitly non-goal | [fact] kernel tls/tls-offload docs; no NIC measured |
| T08 | AMEND P1 | `mmap-zero-copy-deserialization.md:33-69,73-83`; `wire-format-boundaries-11.md:29-41`; `revisions/llm-weight-loading-2026-11-15.md` corrections 1-10; `auditing-mmap-vs-buffered-io.md` Phases 1-4 | sweet-memory Req 5 / design View Discipline; sweet-http-client §5.1/§6 (views) | INV-M5 view scoping, `(arena_id, epoch)`, ParkSafe `SW106` (memory Req 5:109-113) — strong for slab views | No mmap-backed asset/format rules: alignment/offset validation vs `st_size`, SIGBUS-on-truncate, immutable rename-publish, `MADV_POPULATE_READ`≠residency, PTE/VMA tax, `MADV_DONTFORK`; retained-view-past-release negative test not named for wire views | PROPOSED mmap/wire-view clauses extending INV-M5; revise any "zero faults" wording per correction record | [fact] mmap/madvise/fadvise man pages; DB-buffer-pool contrast = [inference] |
| T08b | OPEN P1 | (sub-decision of T08) | sweet-server (static-asset serving has no owner) | server Req 14.1 excludes framing/serializers; no static-file owner found | `sendfile` static serving (T01) needs an owning spec; candidates: sweet-server transport feature vs new static-asset spec | **[decision]** owner assignment required before T01 sendfile clause can land | — |
| T09 | AMEND P1 | `ghost-latency-cache-pollution.md:110-166,194-243,276-303`; `revisions/cfs-quota-throttling-2026-11-05.md:26-56`; `futex-contention.md:40-50` | sweet-server Req 11/13; execution-model measurement passages; (logger internals owned by sweet-logger/observability — cross-ref only) | Open-loop wrk2 method, ≤3% stdev gate (http2 design:335, http3 design:361) | Triage order missing: quota-hierarchy/steal/frequency + log-pipe backpressure must be excluded before cache-pollution claims; producer-side cost before async boundary unbudgeted; `nr_throttled/nr_periods` misreading risk | PROPOSED ghost-triage sequence as a measurement precondition; counter-delta (not ratio) rule | [fact] cgroup v2/PSI/perf semantics; mechanism attribution requires counters |
| T10 | AMEND P2 | `futex-contention.md:27-50,52-66`; `auditing-single-threaded-io-uring-systems.md` §§1-2,6 | sweet-http-client design §4.2; execution-model cross-core SPSC | Sync bridge parks off-reactor caller on futex slot, reactor never parks (client design:168); Dekker wake discipline (execution-model:19) | No owner-vs-waiter evidence rule for bridge/SPSC stalls; spin-vs-park undecided by data; hidden-blocking-call audit (sync DNS/file I/O on worker) not normative for transports | PROPOSED: stall attribution must name owner state; sync-bridge acceptance test with throttled owner | [fact] futex semantics; remedy choice = measured |
| T11 | OPEN P1 | `instruction-cache-tax.md:27-78` (esp. 29-40, 58-78) | operation-ir §5; request-lifecycle-perf Stage 10; sweet-http3 design §12.3; sweet-memory design:434 | Sweet *asserts* `.text.sweet.hot` 2 MiB packing, Top-K monomorphization, cold outlining as design (operation-ir:215-236; memory:434) | **Contradiction risk:** OKF [fact]s — binary size ≠ hot working set, no universal 32 KiB limit, I-fetch miss ≠ branch miss, PMU events host-specific — are not reflected; packing claim currently `[est.]` at best (http3 design:374 admits this) | PROPOSED evidence gate before any packing/monomorphization claim is promoted beyond `[est.]`; **[decision]** whether to demote current wording now | [fact] compiler/perf docs; Sweet claim unmeasured |
| T12 | AMEND P2 | `auditing-thp-compaction-stalls.md:22-85` | sweet-memory design Per-Component Guidance:435; Req 8 diagnostics | First-touch pre-faulting asserted to give "zero runtime minor page faults or THP compaction stalls" (memory design:435) | Assertion without counter evidence; THP direct-compaction vs khugepaged collapse vs fallback undistinguished; host-wide policy change risk | PROPOSED falsification test (vmstat deltas) before the zero-stall claim is normative; `defrag=never`-with-`enabled=always` as the least-disruptive probe | [fact] transhuge docs; stall attribution needs deltas |
| T13 | AMEND P1 | `linux-readiness-and-polling.md:37-55,61`; `latency-debugging.md:36-48` | execution-model Worker transitions + Reactor Liveness; sweet-server Req 13.1 | Level-triggered epoll, retained suffix, 64-completion turn bound (execution-model:24-48,118) | Turn-bound stop while descriptor still ready must requeue in user space, never wait for a new edge; fd-reuse-vs-queued-callback generation rule exists for slots but readiness requeue-on-budget-exhaustion unstated; off-CPU blindness in benchmarks unnamed | PROPOSED requeue-on-budget clause + benchmark on/off-CPU reporting note | [fact] epoll(7) contract |
| T14 | REJECT P1 | `io-uring-security-and-identity.md:246-374,433-445`; `zero-copy-network-paths.md:420-431` (AF_XDP row) | execution-model Tier-1; sweet-http3 §6.2 Tier-1 table | Tier-1 already lists probe-gated optional paths (good pattern) | Device-memory Rx, premap DMA, protocol-aware wakes, full identity handoff, Devmem TCP/AF_XDP receive are announced/RFC/experimental per OKF itself — importing as Tier-1 requirements would falsify the capability model | REJECT as requirements; retain only as horizon notes behind the quarantine wording in T05/T01 proposals | [fact] OKF maturity labels; merges must be re-verified at adoption time |

## Detailed proposals

Conventions: every ID below is **PROPOSED**; owning specs must reconcile numbering (server Req 15+, memory Req 10+/INV-M9 candidate, http2 SW-codes) before landing. Mojo spellings in code-shaped text follow 1.2 (`def`, `mut`, `var`, `out`, `StringSpan`). Thresholds marked `[design]` need Sweet measurements before becoming normative numbers.

### T01 — Zero-copy boundary contract (AMEND, P0)

**Insertion targets (exact):**
1. `.kiro/specs/sweet-memory/design.md`, section "Baseline readiness and optional io_uring / `SEND_ZC` buffer rules" (currently lines 236-242) — append the boundary matrix.
2. `.kiro/specs/sweet-memory/requirements.md`, Requirement 4 (lines 86-99) — add criteria 7-9.
3. `.kiro/specs/sweet-http2/design.md` §10.2 (line 257) — replace the bare "≥4 KiB" rule with a cross-reference to the matrix + measured crossover.
4. `.kiro/specs/sweet-api-framework/execution-model.md`, Tier-1 bullet (line 16) — add loopback/fallback sentences.
5. `.kiro/specs/sweet-server/requirements.md`, Requirement 13 — Tier-1 clause gains the `sendfile` static path **only after** T08b owner assignment.

**PROPOSED requirement language (sweet-memory Req 4, criteria 7-9):**

> 7. EVERY zero-copy claim in a Sweet design, metric name, or benchmark report SHALL name, per mechanism: (a) which copy disappears (page-cache→user, user→socket, kernel→NIC DMA, NIC→user); (b) what still moves (bytes, page references, descriptors, completions); (c) the owner of the shared memory for the whole transfer; and (d) the single event that makes reuse safe. The normative table is design.md "Zero-copy boundary matrix" (PROPOSED). A claim missing any of (a)-(d) SHALL be labelled `[est.]` marketing, not `[design]`.
> 8. `SEND_ZC`/`MSG_ZEROCOPY` eligibility SHALL be set by a measured crossover on the production topology (physical NIC, production MTU/offloads), never by loopback or veth measurement — loopback always defers a copy **[fact]**. The kernel-documented ~10 KB `MSG_ZEROCOPY` guidance (`zero-copy-network-paths.md:257,310`) is the starting hypothesis; Sweet's current ≥4 KiB `[design]` value SHALL be confirmed or revised by that measurement before promotion.
> 9. Every zero-copy send path SHALL detect and count kernel fallback copies (for `MSG_ZEROCOPY`: `SO_EE_CODE_ZEROCOPY_COPIED`; for `SEND_ZC`: `IORING_SEND_ZC_REPORT_USAGE` where available; for `sendfile`: `EINVAL`/`ENOSYS` → counted `read`/`write` fallback). A completion notification SHALL never be reported as peer receipt or transmit completion.

**PROPOSED boundary matrix (sweet-memory design, after line 242)** — columns: API | copy removed | still moves | owner | reuse-safe event | Sweet rule. Rows: `read`+`write`; `sendfile`; `mmap`+`write`; `splice`; `vmsplice`+`SPLICE_F_GIFT` (PROPOSED: forbidden in Sweet runtimes — gifted pages may never be touched again, `zero-copy-network-paths.md:229-239`); `MSG_ZEROCOPY`; io_uring `SEND_ZC` (reuse-safe only at `IORING_CQE_F_NOTIF`, already INV-M4); AF_XDP (quarantined per T14). Source: `zero-copy-network-paths.md:365-378` data-lifetime matrix, adapted — **[fact]** semantics, **[proposal]** Sweet prohibitions.

**PROPOSED `sendfile` clauses (land only with T08b owner):**

> (i) Source files SHALL be immutable for the send lifetime (publish by write-fsync-rename or content-addressed name); `open()` is not a snapshot **[fact]** (`zero-copy-network-paths.md:155-157`). (ii) Sends SHALL loop on short returns, `EAGAIN`, and the ~2 GiB per-call cap (`0x7ffff000`) **[fact]**. (iii) One send call SHALL be chunk-bounded for fairness (nginx `sendfile_max_chunk` pattern, `zero-copy-network-paths.md:185`). (iv) Headers preceding a file body MAY use `TCP_CORK`/`TCP_NOPUSH` coalescing, labelled as packet-shaping (latency-adding), not copy removal. (v) User-space TLS/compression on the path SHALL disable the zero-copy claim unless kTLS device offload with `TLS_TX_ZEROCOPY_RO` is proven (T07).

**Acceptance tests:** (a) tracing test proving the hot path issues the claimed mechanism (`strace -c` pattern, `zero-copy-network-paths.md:384-388`); (b) mutation test — truncating a file under `sendfile` in staging must not produce torn output in the serving design (immutable publish makes this unreachable-by-construction; test asserts the publish protocol); (c) fallback-injection test (disable scatter-gather / force `EINVAL`) asserting counted fallback + byte-identical output; (d) crossover benchmark: CPU/byte + tail latency vs payload size on physical NIC, loopback run reported separately and never used for adoption.

**Measurement bounds:** no Sweet crossover number exists today; ≥4 KiB stays `[design]`. Benchmarks must report `ethtool -k` scatter-gather/TSO/checksum state and warm-vs-cold page-cache separately (`zero-copy-network-paths.md:400-418`).

### T02 — Outstanding zero-copy bounds; completion ≠ ack (AMEND, P0)

**Insertion targets:** sweet-memory Req 4 criteria 10-12 (continuing T01's Req 4.7-4.9 and extending Req 4.4-4.5) + cross-references from Req 6.2/6.4 ledger/gauges (`.kiro/specs/sweet-memory/requirements.md:115-129`); INV-M4 remark (design:339); sweet-server Req 12.2 (`.kiro/specs/sweet-server/requirements.md:184`).

**PROPOSED language:**

> 10. The memory ledger SHALL charge outstanding zero-copy bytes twice-bounded: a per-connection cap and a worker-global cap, both derived from the pool budget (Req 6.2) — pinning is real resource consumption bounded also by `net.core.optmem_max` and the locked-page limit **[fact]** (`zero-copy-network-paths.md:308-312,460`). Exceeding either cap SHALL pause new zero-copy submission (ordinary copy or shed per policy), never grow pins.
> 11. Metrics SHALL expose, per core: submitted ZC bytes/calls, completed-notified bytes, fallback-copied bytes (T01.9), currently pinned bytes, error-queue/notif backlog depth, and stuck-notification timeouts. An undrained completion queue SHALL be classified as a leak, not backpressure.
> 12. No Sweet code, metric, or log SHALL treat `send()` return, primary CQE, or ZC notification as peer receipt; peer-receipt timing, where measured, is a separate span.

**Acceptance tests:** slow-receiver soak asserting pinned bytes never exceed caps and slots return to baseline after drain; killed-peer test asserting quarantine releases via terminal CQE path (extends P-M11); `ENOBUFS` injection asserting counted admission response, no silent retry (extends Req 4.4).

### T03 — Loaded-latency / standing-queue audit (NEW-SPEC, P0)

**[proposal]** Candidate spec: `.kiro/specs/sweet-loaded-latency/` (PROPOSED; owner **[decision]** — recommended: sweet-server owns the normative method, sweet-observability owns metric plumbing, to avoid a third registry per server Req 14.5). Interim landing spot: new Requirement 15 in `.kiro/specs/sweet-server/requirements.md` after Req 14 (lines 200-209).

**PROPOSED Requirement 15 (interim language):**

> 1. Transport performance claims SHALL report **added latency under load**: idle-baseline p50/p95/p99 (same protocol/packet size), then upload-only, download-only, and bidirectional saturation phases, then recovery-to-baseline — the four-phase protocol of `bufferbloat-latency-under-load.md:171-182`. The headline number is added p95 over idle; absolute RTT alone is not evidence.
> 2. Every queue on the path SHALL be identifiable in diagnostics by class (application send buffer / TSQ / qdisc / driver ring+BQL / NIC-PHY / upstream / receiver socket — the seven-queue table, `bufferbloat-latency-under-load.md:79-87`). A tuning recommendation SHALL name the queue it changes and the counter that proves it moved (`tc -s qdisc`, `ss -ti` `notsent`/`rwnd_limited`, `ethtool -S`, `/proc/net/softnet_stat`, `nstat` — four distinct drop domains, never collapsed into "packet loss").
> 3. Buffer/window targets SHALL be justified in **time** (sojourn/queueing delay = queued bytes ÷ drain rate), not bytes alone; "size to one BDP" SHALL be documented only as burst absorption, never as a standing-queue target **[fact]** (`bufferbloat-latency-under-load.md:95-101`). Sweet-local defaults MAY adopt a CoDel-style 5 ms target / 100 ms interval hypothesis (RFC 8289) as `[design]`, to be measured per deployment class.
> 4. Sweet SHALL NOT ship host qdisc/AQM mutations as library behaviour. AQM/shaping (`fq_codel`, CAKE with `bandwidth` < measured access rate, `sch_fq` pacing) is operator/deployment configuration; Sweet's contract is to (a) not pre-load the path (bounded `notsent`-equivalent via existing write-progress bounds), (b) expose the counters above, and (c) document that `fq_codel` does not pace and `default_qdisc` is not retroactive **[fact]** (`bufferbloat-latency-under-load.md:124,158-159`).
> 5. ICMP-only loaded-latency evidence SHALL NOT support adoption; probes SHALL match the workload protocol/priority (TCP request-response or UDP echo preferred) **[fact]** (`bufferbloat-latency-under-load.md:166-167`).

**Acceptance tests:** replay of `auditing-bufferbloat-linux.md` Phases 0-6 against a staging host with an injected standing queue (deep `pfifo`/oversized buffers): audit must name the correct queue from counters before any fix is proposed; recovery phase must return to baseline. GRO/coalescing latency check (`ethtool -c`, `gro_max_size`) included as a named confounder.

**Measurement bounds:** thresholds (e.g. "added p95 < 30 ms") are workload-chosen `[design]`, explicitly per `auditing-bufferbloat-linux.md:223`. No universal ms budget is proposed.

### T04 — BDP budget and autotuning traps (AMEND, P0)

**Insertion targets:** `.kiro/specs/sweet-http2/design.md` §8.1 (lines 178-182) + Req 6 (requirements:96-106); `.kiro/specs/sweet-http-client/design.md` §8.1 Tier-1 row (line 248, "BDP windows"); `.kiro/specs/sweet-server/design.md` §3.3 Limits (lines 115-137).

**PROPOSED clauses:**

> (a) Any BDP-based window sizing SHALL compute from **loaded** RTT and state units (decimal bytes): `BDP_bytes = bandwidth_bit/s × loaded_RTT_s ÷ 8` **[fact]** (`long-fat-pipe-trap.md:49-57`; corrects the source summary's 500Kb/76 ms arithmetic). (b) Diagnostics SHALL distinguish negotiated shape from configured shape: `wscale:0:0` (scaling stripped in SYN) caps a flow near 64 KiB regardless of sysctls; host defaults (`tcp_window_scaling=1`, `tcp_rmem` 4K/131072/min(32 MB…)) prove host intent only **[fact]** (RFC 7323 negotiation, `long-fat-pipe-trap.md:61-65`). (c) Sweet SHALL NOT call `SO_RCVBUF`/`SO_SNDBUF` on sockets whose autotuning it relies on — setting either disables autotuning for that socket, the kernel doubles the value and caps it at `rmem_max`/`wmem_max`, and the FORCE variants need `CAP_NET_ADMIN` **[fact]** (`long-fat-pipe-trap.md:65-71,126`). Per-socket overrides are reserved for identified long-haul flows. (d) The global backstop `tcp_mem` (memory-pressure page vector) SHALL be named in capacity math: worst case = per-flow in-flight target × realistic concurrent flows + overhead — a global 100 MB/flow default is forbidden **[inference→proposal]** (`long-fat-pipe-trap.md:71,127`). (e) H2's estimator (4 MiB → 16 MiB cap) creates *credit*, charged only on admission — already correct (http2 design:182); add: estimator growth SHALL NOT be reported as physical bufferbloat headroom, and CUBIC/BBR behaviour differences (CUBIC RFC 8312 `beta=0.7` cut on loss/ECN; BBR Startup up to 2×BDP excess queue + ProbeRTT 4-packet notch, `long-fat-pipe-trap.md:75-94`) SHALL be named confounders in client/server TCP benchmarks. (f) Jumbo frames / PMTUD: path MTU must be proven per-hop (RFC 1191 DF/ICMP loop); Sweet H3 PMTUD (design §4.3) is the model; TCP paths SHALL NOT claim MTU wins from local interface MTU.

**Acceptance tests:** single-flow vs multi-flow matrix (multi-flow-only win ⇒ per-flow limiter, `auditing-long-fat-pipe-throughput.md` Step 8); `ss -ti` capture fields (`rtt`, `cwnd`, `pacing_rate`, `wscale`) recorded in benchmark artifacts; a config-lint testfixtures asserting no `SO_RCVBUF`/`SO_SNDBUF` call sites outside the approved long-haul path.

### T05 — io_uring mediation precondition (AMEND, P0)

**Insertion targets:** `.kiro/specs/sweet-server/requirements.md` Req 13.2 (line 195); `.kiro/specs/sweet-api-framework/execution-model.md` Tier-1 bullet (line 16); `.kiro/specs/sweet-api-framework/native-migration.md` "Capabilities held behind the same rule" section — add mediation as a held capability dimension.

**PROPOSED language:**

> Tier-1 io_uring enablement SHALL require, in addition to kernel feature probes: (1) a recorded sysctl state (`/proc/sys/kernel/io_uring_disabled`: 0 enabled / 1 privileged / 2 disabled) and process `Seccomp:`/`NoNewPrivs` facts in admin status — the deployment checklist of `io-uring-security-and-identity.md:225-238`; (2) an explicit statement of the mediation story: seccomp alone cannot inspect the operation stream behind `io_uring_enter` **[fact]** (`io-uring-security-and-identity.md:144-167`), so deployments that require operation-level host mediation SHALL either block io_uring wholesale, enforce LSM `security_uring_*` policy (Linux 5.12+, SELinux/AppArmor), or — on 2026+ mainline kernels (`io_uring/bpf_filter.c`, post-6.19; NOT available on Sweet's 6.1+ floor) — use inherited per-task cBPF filters where the container/service runtime emits them. Sweet SHALL NOT claim a seccomp profile "allows io_uring safely" without naming which of these holds. (3) Enforcement-language rule: any Sweet-proposed io_uring filter SHALL be expressed in the weakest language that expresses the policy (cBPF over eBPF) because the policing facility must exist exactly where eBPF is disabled by hardening **[proposal, law from io-uring-security-and-identity.md:195-218]**. (4) Ring-scoped `IORING_REGISTER_RESTRICTIONS` (`IORING_SETUP_R_DISABLED`, Linux 5.10+) is cooperative single-ring lockdown and SHALL NOT be described as inherited per-task filtering (`fd == -1` cBPF chain, 2026 mainline) (`io-uring-security-and-identity.md:164-182`).

Registered-buffer planning facts to add to sweet-memory Req 4 (same insertion as T01): anonymous memory only; 1 GiB per-buffer cap with huge pages pinned whole; `RLIMIT_MEMLOCK` pre-5.12 vs cgroup accounting after; fixed-prep functions required to keep the benefit; registered buffers (`IORING_OP_*_FIXED` / `IORING_RECVSEND_FIXED_BUF`) and provided-buffer rings (`IOSQE_BUFFER_SELECT`) are mutually exclusive **per SQE** (an `io_uring` ring MAY still pair RX provided-buffer rings with TX slabs on separate SQEs) **[fact]** (`io-uring-security-and-identity.md:253-274`).

**Acceptance tests:** container-profile test — under a default Docker-style seccomp profile with io_uring blocked, Sweet Tier-1 probe must degrade to Tier-0 with a stable diagnostic (never fail-closed startup, never silently unmediated operation); admin-status snapshot test asserting sysctl/seccomp facts present whenever Tier-1 is active.

**[decision]:** whether Sweet *emits* cBPF filters itself or documents operator responsibility — OKF notes feature value is gated on systemd/container runtimes emitting them (`io-uring-security-and-identity.md:220-223`). Do not promise emission until the runtime story is verified on the target kernel (6.1+ floor per BRIEF; OKF pull is 2026-dated — re-verify merge/kernel availability at adoption).

### T06 — Receive-path steering audit: RSS/IRQ/NUMA (AMEND, P1)

**Insertion targets:** `.kiro/specs/sweet-server/design.md` §4.2 (lines 161-167) and §5.1 TCP bullet (line 188); `.kiro/specs/sweet-http3/design.md` §6.2 (lines 175-187) — add a receive-steering evidence paragraph; admin facts via sweet-server Req 11.4 (line 175).

**PROPOSED clauses:**

> (a) Sweet SHALL document that accept steering (`SO_REUSEPORT`) and H3 SCID steering distribute *connections/packets to workers*, while RX processing locality additionally depends on NIC RSS hash→queue→IRQ→CPU mapping; a single hot softirq CPU under many flows is first a steering/affinity diagnosis, not a queue-size problem **[fact]** (`network-receive-path-scaling.md:42-50`). (b) The deployment guide SHALL prescribe the read-first sequence: `ethtool -l/-x/-n`, `/proc/interrupts`, per-IRQ `effective_affinity` (not `smp_affinity` writes — managed IRQs ignore them), `/proc/net/softnet_stat` deltas (kernel-layout-verified column mapping), NUMA `local_cpulist`, irqbalance governance and `irqaffinity=` boot params (`auditing-nic-irq-affinity-and-rss.md` §§1-4). (c) Sweet SHALL NOT recommend "pin IRQ 0 off core 0", blanket irqbalance disablement, or ring-size increases as scaling fixes — each is corrected in `network-receive-path-scaling.md:62-69`; ring growth is burst absorption only. (d) Single long-lived flows cannot be RSS-spread (per-flow ordering); options (`SO_REUSEPORT` fanout, ntuple steering, app sharding) SHALL be documented with ordering consequences. (e) `SO_INCOMING_CPU` locality binding MAY be used to place workers; `SO_BUSY_POLL` is a latency/CPU trade, not a scaling fix. (f) Steering configuration SHALL be persisted via the distribution mechanism and verified after reboot; Sweet reports facts, operators own mutation (consistent with T03.4).

Acceptance: staging reproduction with all RX IRQs on one CPU — audit names affinity (not queue depth) as the limiter from `effective_affinity` + softnet deltas; after fix, per-CPU softnet and p99 move together.

### T07 — kTLS per-direction capability and fallback observability (AMEND, P1)

**Insertion targets:** `.kiro/specs/sweet-http2/requirements.md` Req 10 criteria 4-5 (line 153-154); `.kiro/specs/sweet-http2/design.md` §13.1 TLS row (line 317); `.kiro/specs/sweet-server/design.md` §5.1 TLS-over-TCP (line 190).

**PROPOSED clauses:**

> (a) Terminology SHALL distinguish userspace TLS, kTLS software (`TLS_SW`), kTLS device (`TLS_HW`, NIC record crypto, kernel TCP retained), and TOE/full TCP offload — TOE is a separate architecture and SHALL be a Sweet non-goal **[fact]** (`ktls-record-offload.md:41-87`). (b) Capability reporting SHALL be per-direction (`TlsCurrTxSw/TxDevice/RxSw/RxDevice`-style counters), never a single `ktls_enabled` boolean; TX/RX modes are independent and may differ per connection **[fact]** (`ktls-record-offload.md:117-119,135-145`). (c) Fallback to software crypto on device-setup failure is correct behaviour, not offload evidence; a drop from device to software mode SHALL be an observable operational signal where a capacity plan assumed device mode (`ktls-record-offload.md:131-135,178`). (d) Handshake/cert policy stays userspace-owned; key material enters kernel (and possibly NIC) state — threat-model text SHALL update the key-exposure boundary (`ktls-record-offload.md:173-175`). (e) TLS 1.3 rekey (`EKEYEXPIRED` pause semantics), control-record handling, and nonce/sequence correctness are integrating-library obligations; the kernel does not validate all reuse mistakes **[fact]** (`ktls-record-offload.md:121-129`). (f) `sendfile`+TLS zero-copy requires device offload + `TLS_TX_ZEROCOPY_RO` + immutable source (retransmission must not replay different bytes than the auth tag covered) (`ktls-record-offload.md:165-169`); software kTLS still allocates encrypted buffers. (g) kTLS is a TCP ULP; QUIC/DTLS paths SHALL NOT claim it (`ktls-record-offload.md:191`). (h) Adoption requires the record-boundary test plan (segmentation across TCP segments, retransmit/reorder/resync, directional matrix, fallback exhaustion) — `ktls-record-offload.md:197-210` — in addition to the existing equivalence measurement in Req 10.4.

**Measurement bounds:** compare userspace-TLS vs `TLS_SW` vs `TLS_HW` on identical cipher/record/concurrency; report CPU/byte split (app/softirq/system), session counts, resync/error counters, short-connection handshake-dominated cases separately (`ktls-record-offload.md:147-163`). Raw-socket comparisons are forbidden (different security contract).

### T08 — mmap and wire-view lifetime/alignment/SIGBUS (AMEND, P1)

**Insertion targets:** `.kiro/specs/sweet-memory/requirements.md` Req 5 (lines 101-113) — add criteria 6-10; design View Discipline (line 244); `.kiro/specs/sweet-http-client/design.md` §5.1 (line 178, views scoped to slab epoch) — cross-reference.

**PROPOSED clauses:**

> 6. Any future mmap-backed asset or zero-copy wire view (FlatBuffers-style accessor over a mapped/pooled buffer) SHALL validate, before minting a view: alignment of every typed offset (no direct pointer casting of unaligned bytes — UB/trap risk **[inference]** per `mmap-zero-copy-deserialization.md:53-57` and correction record item 4: SafeTensors does not guarantee 64-byte alignment), and every `(offset, byte_length)` against the verified `st_size`; malformed offsets are a security boundary, not a parse detail. 7. Mapped files SHALL be immutable for the mapping lifetime: publish by sibling-write → fsync → atomic rename (old inode stays alive for existing mappers) or `fcntl` seals; in-place truncate/overwrite risks torn `MAP_PRIVATE` visibility (unspecified **[fact]**) and `SIGBUS` beyond new EOF **[fact]** (`mmap-zero-copy-deserialization.md:57,77`). 8. Prefetch/readiness language SHALL distinguish mapping, cache warming, page-table population (`MADV_POPULATE_READ` one-time, still reclaimable), and serving readiness; `MADV_WILLNEED` SHALL NOT be described as guaranteeing residency or zero future faults (correction record item 5). 9. Page-table/VMA costs (PTE memory per worker, `vm.max_map_count` `ENOMEM` including mid-mapping `munmap` splits, TLB shootdown IPIs) SHALL be charged in the memory ledger for any mapping Sweet creates **[fact+inference]** (`mmap-zero-copy-deserialization.md:43-49,78`). 10. Retained-view hazard: a view stored past its buffer's pool release SHALL fault in debug builds — the negative test is holding a view past release and asserting rejection or byte preservation (extends INV-M5; `wire-format-boundaries-11.md:35-41`).

Where eviction control, WAL ordering, or catchable `EIO` matters, prefer `pread`/buffer-pool designs over `mmap` (`SIGBUS` cannot be caught in portable library code) — **[inference]** (`mmap-zero-copy-deserialization.md:66-69`). `MADV_DONTFORK` required where fork inherits DMA/pinned mappings (`mmap-zero-copy-deserialization.md:79`).

**Acceptance tests:** truncation-in-staging SIGBUS characterization (documented behaviour, not a crash to ship); alignment fuzz over unaligned offsets; VMA-count accounting under churn; benchmark `mmap` vs chunked `pread`+`posix_fadvise` per `auditing-mmap-vs-buffered-io.md` Phase 4, reporting minor/major faults.

**Quarantine note:** the "3× duplication / 30 GB" claim and "mmap is the only way to scale" claim from the source summary are withdrawn by the correction record (items 1-3) — see Rejection list. Streaming `pread` with `POSIX_FADV_DONTNEED` bounds memory tightly **[fact]**.

### T09 — Ghost-latency triage order (AMEND, P1)

**Insertion targets:** `.kiro/specs/sweet-server/requirements.md` Req 13 (add criterion 6) + Req 11 metrics; cross-reference from `.kiro/specs/sweet-api-framework/execution-model.md` "What has evidence" (lines 92-114). Logger *internals* stay owned by sweet-logger/sweet-observability (agent 05 theme) — this delta covers only the transport-benchmark precondition.

**PROPOSED language:**

> 6. A tail-latency regression investigation SHALL exclude, in order, before attributing cause: (i) cgroup CPU quota throttling — using interval **deltas** of `cpu.stat` (`nr_periods`, `nr_throttled`, `throttled_usec`) walked up the ancestor hierarchy (`cpu.stat.local` where available), never the ratio `nr_throttled/nr_periods` as "% CPU lost" **[fact]** (`revisions/cfs-quota-throttling-2026-11-05.md:38-56`); (ii) steal time/frequency; (iii) log-pipe/collector backpressure (bounded queue policy must be named: drop/block/spill + counter); (iv) allocation/page-fault rate changes. Only then may cache-pollution hypotheses be tested, and only with LLC MPKI + IPC + backend-stall counters at matched offered rate — flat counters falsify the cache story **[fact]** (`ghost-latency-cache-pollution.md:184-192,276-287`). Producer-side logging cost (event construction before any async ring) SHALL be budgeted as hot-path work; "async logger" naming proves nothing about which stages remain on the request thread (`ghost-latency-cache-pollution.md:127-142,230-243`).

Acceptance: fault-injection drill (throttle the leaf cgroup only) must be diagnosed as quota from deltas, with the ancestor-walk note recorded; A/A control run required before any regression claim (noise floor).

### T10 — Futex owner-vs-waiter attribution for bridges and wakes (AMEND, P2)

**Insertion targets:** `.kiro/specs/sweet-http-client/design.md` §4.2 (lines 164-168); `.kiro/specs/sweet-api-framework/execution-model.md` cross-core SPSC bullet (line 19).

**PROPOSED clauses:**

> (a) A stall observed inside a futex wait SHALL NOT be attributed without tracing the owner: hold wall-time vs owner on-CPU time, waiter runnable-vs-running delay, and cgroup quota state of both threads **[fact]** (`futex-contention.md:27-50`). Time in `futex()` is not kernel CPU time. (b) Aggregation by raw futex address across processes/lifetimes is forbidden in diagnostics (address reuse makes "hottest lock" meaningless); keys are (process lifetime, address, call site / object ID) (`futex-contention.md:62`). (c) Spin-vs-park for the sync bridge SHALL be decided by measured hold-time tails and CPU/completed-request, not syscall counts; padding a cache line is an experiment, never a cure for true sharing on one word (`futex-contention.md:52-66`). (d) Transport workers SHALL pass the hidden-blocking audit of `auditing-single-threaded-io-uring-systems.md` §1 adapted to Sweet: no synchronous DNS resolution, file I/O, or `fsync` on the worker turn (Sweet already forbids NSS/blocking DNS — client design §3.5 — this makes it a testable transport invariant); major faults during steady state must be 0 on the reference workload.

Acceptance: throttled-owner injection (owner descheduled by quota) must be distinguishable from waiter-scheduling delay in the drill output; bridge p99 with owner-throttle shows the owner-side signature.

### T11 — Instruction-cache evidence gate (OPEN, P1) — contradiction risk flagged

**Current Sweet position:** `.text.sweet.hot` packed into a 2 MiB HugePage (1 iTLB entry), Top-K `@hot` monomorphization tiers, `@noinline` cold outlining — `operation-ir.md` §5 (lines 215-236), `request-lifecycle-perf.md` Stage 10 (line 111), `sweet-memory/design.md:434`, `sweet-http3/design.md:372-374` (which honestly labels benefit `[est.]`).

**OKF position [fact]:** binary size ≠ hot working set; no universal 32 KB L1I rule (capacities/front-ends vary; L1I miss ≠ main-memory stall); I-fetch miss ≠ branch misprediction; monomorphization and dynamic dispatch are both trades decided by measured hot-code growth at representative production mix (logging/telemetry/runtime dispatch execute in the measured interval); PMU event names are host-specific (`instruction-cache-tax.md:29-40,44-56,76-78`).

**PROPOSED gate language (for operation-ir §5 / request-lifecycle Stage 10):**

> Packing, selective monomorphization, and outlining decisions SHALL be promoted beyond `[est.]` only after: (1) a representative-workload profile identifies hot functions in the deployed binary; (2) host-listed front-end/I-fetch/ITLB events (`perf list` on the target CPU — never a copied generic event name) correlate with those addresses; (3) a one-mechanism variant improves a user-visible metric (throughput/tail) at matched correctness. Binary/section size alone SHALL NOT be cited as an instruction-cache diagnosis.

**[decision] for owner:** demote current packing prose to `[est.]` now (matching sweet-http3's honest label), or keep as `[design]` intent with the gate as its promotion condition. This file does not resolve it — flagged OPEN because Sweet's texts currently state the mechanism more strongly than the evidence OKF requires. Note also: Mojo codegen control over layout/inlining is itself S1-held; do not promise BOLT-style post-link layout (ELF/profile prerequisites, `instruction-cache-tax.md:65`) as a Sweet capability.

### T12 — THP compaction falsification (AMEND, P2)

**Insertion target:** `.kiro/specs/sweet-memory/design.md` Per-Component Guidance, NUMA passage (line 435) — qualify the "zero … THP compaction stalls" assertion; Req 8 diagnostics (requirements:144+).

**PROPOSED clause:**

> The first-touch/pre-fault design intent (zero runtime minor faults) SHALL be verified, not asserted: before any THP policy recommendation, capture `/proc/vmstat` compaction/THP deltas and `/sys/kernel/mm/transparent_hugepage/{enabled,defrag}` over the incident window, distinguishing direct compaction, khugepaged collapse, and fallback; the least-disruptive probe is `defrag=never` with `enabled=always`, then process-level `madvise` controls, then HugeTLB evaluation — host-wide policy changes without demonstrated synchronous compaction are forbidden (`auditing-thp-compaction-stalls.md:26-75`).

Acceptance: induced-contiguous-pressure staging test shows whether stall counters move with tail latency; claim wording downgraded to `[design]` until the test exists.

### T13 — Readiness requeue on budget exhaustion (AMEND, P1)

**Insertion targets:** `.kiro/specs/sweet-api-framework/execution-model.md` Worker transitions (lines 24-48) + Reactor Liveness bound (line 118); `.kiro/specs/sweet-server/requirements.md` Req 13.1 (line 194).

**PROPOSED clause (extends the existing 64-completion turn bound):**

> WHEN a reactor turn stops processing a connection solely because its work budget expired while the descriptor remains ready, THE worker SHALL retain the connection on its user-space ready queue and resume it in a later turn; it SHALL NOT wait for a new readiness edge **[fact]** (edge-triggered contract; level-triggered Tier-0 makes this belt-and-braces but the rule also binds any future edge-triggered Tier-1 mode) (`linux-readiness-and-polling.md:39-43`). Readiness SHALL be treated as a state-machine input only — never as message completeness (framing state is independent) and never as completion. Descriptor numbers are reusable slots: queued work SHALL be fenced by the existing 32-bit generation before touching a connection (already INV-M4-era behaviour; stated here for the readiness path). Benchmark reports SHOULD separate on-CPU from off-CPU/blocked time (off-CPU graphs complement flame graphs; a sleeping async worker may simply be idle) (`latency-debugging.md:38-42`).

Acceptance: permanently-busy peer test — one flooding connection must not starve siblings beyond the turn bound, and must resume without a new edge after budget yield (adapted from `linux-readiness-and-polling.md:61` proposed checks).

### T14 — Announced-only kernel features: REJECT as requirements (P1)

**Quarantine wording for `.kiro/specs/sweet-api-framework/execution-model.md` Tier-1 bullet and `.kiro/specs/sweet-http3/design.md` §6.2 table:**

> The following are horizon items, NOT Sweet Tier-1 requirements, and SHALL appear only in a labelled horizon note: io_uring device-memory buffers and premap DMA (announced/experimental; DMA-mapping validity is device/IOMMU-scoped and not constant-time checkable for multi-device files), protocol-aware BPF wakes (RFC-stage; a wake filter without a specified failure-to-wake path is a remote sleep primitive), full user-visible thread-identity handoff for blocking inline issue (RFC-stage; credentials handoff is the merged part), Devmem TCP / `SO_RCV_ZEROCOPY` receive and AF_XDP receive (different stack, driver-gated; default receive remains kernel copy). Each promotion requires re-verification of merge status, kernel floor vs Sweet's 6.1+ baseline, and a stall/fallback proof. Sources: `io-uring-security-and-identity.md:246-374,433-445`; `zero-copy-network-paths.md:420-441`; `auditing-single-threaded-io-uring-systems.md` §4 (skb_copy_datagram_iter ceiling is a measurement result for one single-core design, not a Sweet requirement).

## Rejection / quarantine list (do NOT copy into Sweet specs)

1. **"3× duplication / 10 GB → 30 GB" and "mmap is the only way to scale"** — withdrawn by `revisions/llm-weight-loading-2026-11-15.md` items 1-3; streaming `pread` bounds memory. (OKF source summary preserved verbatim in `mmap-zero-copy-deserialization.md:103-120` — history only.)
2. **"SafeTensors tensors are 64-byte aligned / cast pointers directly"** — corrected (revision item 4); alignment + offset validation are mandatory (T08).
3. **"`MADV_WILLNEED` ⇒ resident, zero faults; mapping ms ⇒ loaded"** — withdrawn (revision item 5). `MADV_POPULATE_READ` ≠ permanent residency.
4. **Loopback/veth zero-copy "wins"** — kernel always defers a copy on local sockets (`zero-copy-network-paths.md:298-306,412`). Any OKF-era loopback number is quarantined.
5. **"`fq_codel` paces", "`default_qdisc` change applies live", "raise TSQ/`wmem` to fix latency"** — category errors; `fq_codel` is AQM not pacing, sysctl is not retroactive, `noqueue` devices bypass qdisc entirely (`bufferbloat-latency-under-load.md:124,158-161`).
6. **"Buffer = BDP" as a standing target; "parallel threads fixed the single flow"; "jumbo frames fix windows"** — BDP is burst absorption; threads don't repair one flow's window/cwnd; jumbo needs full-path PMTUD (`bufferbloat-latency-under-load.md:101`; `long-fat-pipe-trap.md:96-107`).
7. **"Core 0 is the Linux default; pin IRQ 0 elsewhere; always disable irqbalance"** — symptom, not constant; use real RX IRQs + `effective_affinity` (`network-receive-path-scaling.md:42,62-69`).
8. **Universal 32 KB L1I limit; "dynamic dispatch cures icache"; binary-size-as-diagnosis** — false as rules (`instruction-cache-tax.md:29,44-56`).
9. **"600-byte log lines saturated the memory bus"** — arithmetic refutes it at stated rates (60 MB/s @100k rps ≈ 0.06% of 100 GB/s); mechanism must be proven by counters (`ghost-latency-cache-pollution.md:157-166,323`).
10. **Futex folklore:** fixed 15 ns uncontended cost, uninterruptible sleep, global-hash spinlock as primary choke point, "sys% = futex" — corrected semantics in `futex-contention.md:31-50`; the verbatim chapters (lines 86-140) are history, not guidance.
11. **TOE as a "third kTLS mode"** — explicitly corrected (`ktls-record-offload.md:43,87`).
12. **Subsystem verdicts as deployment rationale** ("io_uring is a disaster" ⇒ ban forever, or ⇒ allow freely) — OKF: wrong rationale gets reverted under pressure; the control question is mediation visibility (T05) (`io-uring-security-and-identity.md:240-244`).
13. **TigerStyle absolutes as Sweet law** (`mlockall` everything, stall-the-world panic on one allocation, fixed 30 s DNS ticks as universal numbers) — Sweet's arena/pool model differs; only the *audit patterns* (hidden blocking calls, fault counting, proactive refresh thinking) transfer (T10). Sweet-client DNS already uses TTL + bounded stale-while-revalidate (client design §3.5) — do not overwrite with playbook constants.
14. **Blanket remedies from the weight-loading source summary** (global `swapoff`, storage bans, magic readiness timeouts) — withdrawn by revision item 10.

## Open decisions for the owner

1. **[T03/T08b]** Spec ownership: (a) new `sweet-loaded-latency` candidate spec vs. new sweet-server Requirement 15; (b) static-asset/`sendfile` owner (sweet-server transport feature vs. new spec). T01 sendfile clauses and T03 normative text cannot land until assigned.
2. **[T05]** Does Sweet emit io_uring cBPF filters, document operator responsibility, or Tier-1-gate on `io_uring_disabled=0` + named mediation only? Requires target-kernel verification (OKF cBPF pull is 2026-dated; Sweet floor is 6.1+).
3. **[T11]** Demote `.text.sweet.hot` packing/monomorphization prose to `[est.]` now, or retain `[design]` intent behind the proposed evidence gate? Owner call; either way the gate language should land.
4. **[T01]** Crossover authority: accept kernel ~10 KB guidance as interim `[design]` for `MSG_ZEROCOPY`, and Sweet's ≥4 KiB for `SEND_ZC`, pending physical-NIC measurement — or unify on one measured number per mechanism? (Recommendation: per-mechanism measured crossovers; the mechanisms have different cost shapes.)
5. **[T07]** kTLS ambition: `TLS_SW`-only design intent (simpler, S1-gated by the same TLS provider), with `TLS_HW` as probe-gated Tier-1 — confirm, given per-direction observability cost.
6. **[T09]** Counter portability: PMU/PSI/cgroup facts are Linux-host facts for benchmarks and admin status; confirm they never become hot-path requirements on the request path (consistent with sweet-server Req 11.3).

## Appendix — "chosen-ones" (senior rationale, hidden in plain sight)

Cited insights a spec author should internalize; each is traceable to the OKF source noted.

1. **Zero-copy replaces a copy with ownership.** The scarce resource moves from memcpy bandwidth to pinned pages, pipe refs, and completion queues; an undrained completion queue is a leak with extra steps. Bound outstanding bytes or you have bounded nothing. (`zero-copy-network-paths.md:342-363,461`)
2. **A completion notification is not a transmit acknowledgment** — for `MSG_ZEROCOPY` and `SEND_ZC` alike. Latency/retry logic built on the notification measures page-release time, not peer delivery. (`zero-copy-network-paths.md:296,417`)
3. **The NIC decides whether zero-copy survives.** No scatter-gather / no checksum offload / IOMMU bounce buffer silently reintroduces the copy; `ethtool -k`/`-S` are part of the benchmark, not ops trivia. (`zero-copy-network-paths.md:466-467`)
4. **Time-denominated queues travel; byte-denominated queues lie.** 5 ms is 625 KB at 1 Gbps and 62.5 KB at 100 Mbps — CoDel's sojourn-time signal is the portable formulation; BDP sizing is burst absorption, and a BDP-sized *standing* queue at 300 ms RTT is 300 ms of user-perceived delay. (`bufferbloat-latency-under-load.md:97-101`)
5. **You can only AQM a queue you own.** If the standing queue is upstream (ISP/AP), the fix is to create a controlled bottleneck below it (CAKE `bandwidth` ≈ 85-95% of *measured* access rate) — local sysctl tuning against an upstream queue is theatre. (`bufferbloat-latency-under-load.md:130-141,194`)
6. **Policy that never triggers is not bypassed — it is absent.** Seccomp didn't "fail to inspect io_uring"; its trigger condition (syscall entry per operation) never occurs for a multiplexed ring. Separate "bugs exist / policy can see / policy is on" or every audit concludes the wrong thing. (`io-uring-security-and-identity.md:77-88,152-157`)
7. **Enforcement must be weaker than what it polices.** cBPF beat eBPF for io_uring filters because the targets (lockdown containers, `kernel.unprivileged_bpf_disabled=2`) disable eBPF by design. Ship policy in the weakest language that expresses it. (`io-uring-security-and-identity.md:195-218`)
8. **A cached precomputation is sound only if its validity set is checkable in constant time at use.** Premap DMA fails this for multi-device files — the general law behind registration, caching, and route-metric staleness bugs. (`io-uring-security-and-identity.md:315-324`)
9. **A wake filter is only as safe as its failure-to-wake path.** "Don't wake on incomplete frame" + crashed peer = wedged connection with a closed TCP window. Design the stall case first; bound the wake-on-complete size. (`io-uring-security-and-identity.md:350-374`)
10. **kTLS's hard part is not AES on the NIC — it's record-sequence state across a retransmitting, segmenting TCP stream.** RETRANSMIT/reorder/resync counters, not capability bits, tell you offload is real. (`ktls-record-offload.md:91-102,219-225`)
11. **CPU% measures non-idle, not useful.** A core can be 100% non-idle retiring almost nothing (memory stalls, throttling, blocked pipes all look alike from above). MPKI/IPC/backend-stall deltas and `cpu.stat` hierarchy walks are the discriminating evidence — and `nr_throttled/nr_periods` is a count ratio, not lost time. (`ghost-latency-cache-pollution.md:112-125`; `revisions/cfs-quota-throttling-2026-11-05.md:38-46`)
12. **Futex time is where the request waited, not what kept it from finishing.** Trace the owner: a descheduled lock holder exports its stall to every waiter, and the same acquisition histogram supports opposite fixes (shrink critical section vs. fix quota). (`futex-contention.md:27,58-66`)
13. **Submitted ≠ completed ≠ received — three different events, three different specs clauses.** Readiness, primary CQE, ZC notification, and peer receipt are routinely collapsed into one "sent" in dashboards; Sweet's honesty discipline (`[design]`/`[est.]`/`[measured]`) exists precisely to keep them apart. (`linux-readiness-and-polling.md:35-43`; `zero-copy-network-paths.md:138-139`)
14. **The fastest zero-copy fix is often changing the source** — immutable publish-rename files, a pipe proxy, a bounded pool — not micro-tuning the syscall. The last 5% is the syscall. (`zero-copy-network-paths.md:469`)
