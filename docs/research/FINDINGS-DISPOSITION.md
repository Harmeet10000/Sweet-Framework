# Research findings follow-up · 2026-12-19

Of the [baseline audit](FINDINGS-AUDIT.md)’s 283 NO rows, **196 have a
disposition and 87 still need evidence or action**. The 431 historical YES rows
were outside this review. Counts refer to source rows. A priority, its underlying
finding and its owner decision can describe the same change.

| Group | Original | Covered before this pass | Added this pass | Decision | Retired | Pending |
|---|---:|---:|---:|---:|---:|---:|
| OKF | 148 | 113 | 8 | 27 | 0 | 0 |
| Experiments | 54 | 0 | 0 | 0 | 6 | 48 |
| Logger | 14 | 0 | 0 | 0 | 0 | 14 |
| Other | 67 | 23 | 6 | 13 | 0 | 25 |
| Total | 283 | 136 | 14 | 40 | 6 | 87 |

**Covered** means the current draft or policy already addresses the request.
**Added** means this pass supplied missing text, a repository change or a
recorded check. **Decision** means the owner or governing architecture settled
scope, including alternatives to a proposal. **Retired** identifies five obsolete
comparisons and one mislabeled row. None of those six produced an experiment
result. **Pending** requires the action in the row even when its specification
is complete. Only move a pending row when its evidence exists.

Keep the original audit while these rows depend on its evidence and stable line
numbers. The tables use its 2026-12-19 line numbers and the report-local IDs.
The [spec index](../../.kiro/specs/README.md) owns current contracts.

## Work that still needs evidence

| Audit lines | Rows | What remains |
|---|---:|---|
| 246–252, 290–297, 431–437, 669–676, 784–790, 826, 893–899, 1026–1028 | 48 | [Research runs](../../.kiro/specs/sweet-api-framework/tasks.md#research-runs-still-awaiting-evidence) for R2, R3, R4, R5, R6, R7 E-F5, R8b and DR-20. The spike fallbacks settle the baseline. No execution is claimed. |
| 583–594, 1023–1024 | 14 | [R5 D1–12](../../.kiro/specs/sweet-logger/design.md#12-dr-19-regression-ledger) and the first two [DR-19 waves](../../.kiro/specs/sweet-logger/tasks.md). Wave 1 covers D4/D5, wave 2 covers D1–3 and D9–12, wave 3 covers D6–8. The wave rows overlap the defect rows. |
| 193, 195, 206–207, 253, 960 | 6 | Pin enforcement, upgrade evidence and compiler probes. Two rows concern the same reset question. |
| 394, 396–397 | 3 | Client pool key, retry execution and configuration. |
| 1057, 1059, 1063–1064, 1066–1074, 1076, 1102, 1105 | 16 | Review services, historical PR evidence and account decisions. See the R12/R13 rows below. |

**Six retired rows.** Line 438 mislabels R4 amendment groups as spikes.
DR-02 ruled out Flare adoption (822–825). N1 removed the foreign parser
comparison (827). R4 E1 stays pending because a native parser comparison
remains useful, with its changed comparator recorded explicitly.

**Logger evidence.** The original D5 diagnosis needs qualification. The baseline
helper already closes a socket after each send. Count opens and descriptor balance
across success and failure, then check reuse and the datagram cap. Similarly,
bounded local dequeue alone cannot establish D2 cross-thread safety.
Keep the live regression ledger separate from the Photon P identifiers.

## OKF synthesis

**Source status.** This reconciliation uses the archived reports and current
drafts. The [December 16 bundle](README.md)
was unpinned. All 624 tiered entries were unverified. Its validator checked
structure only. The later digest cannot validate those earlier references.

Lines 1141–1154 cover all fourteen priority amendments. The package rows resolve
as follows.

| Lines | Status | Draft home |
|---|---|---|
| 1162–1164 | Covered | [Webhooks](../../.kiro/specs/sweet-webhooks/requirements.md), [events](../../.kiro/specs/sweet-events/requirements.md) and [tenancy](../../.kiro/specs/sweet-tenancy/requirements.md) each have a live draft. |
| 1165 | Covered | [Loaded latency](../../.kiro/specs/sweet-server/design.md#loaded-latency) belongs to the server. |
| 1166 | Covered | [Lifecycle §11](../../.kiro/specs/sweet-lifecycle/requirements.md) owns deployment skew with SW215 and ORM §67. |
| 1167 | Decision | Decision 10 leaves experimentation and notification products to applications. |
| 1175–1186 | Decision | The [owner register](../../.kiro/specs/README.md#owner-decisions-from-the-research-synthesis) records decisions 1–12 in audit order. |
| 1196 | Decision | Decision 12 uses Git for the [local skill](../../.agents/skills/bun-rust-rewrite/SKILL.md). No external lock entry is required. |

## Fourteen priority amendments

| Priority | Draft owner and decisive case |
|---|---|
| 1 | [V-SPEC-01…03](../../.kiro/specs/sweet-verification/requirements.md) binds evidence to criterion text and mappings. A predicate edit invalidates an unchanged binary's prior result. |
| 2 | [Framework Req 21](../../.kiro/specs/sweet-api-framework/requirements.md) makes contract failures visible even with unchanged coverage. |
| 3 | [Memory boundary matrix](../../.kiro/specs/sweet-memory/design.md#zero-copy-boundary-matrix) names the owner, reuse event, caps and fallback for retained bytes. |
| 4 | [Driver contract](../../.kiro/specs/sweet-server/design.md#driver-contract) requires sufficient deployment policy evidence even when setup succeeds. |
| 5 | [Memory](../../.kiro/specs/sweet-memory/design.md) budgets for 4 KiB pages. [Operation IR §5.3](../../.kiro/specs/sweet-api-framework/operation-ir.md#53-hot-text-placement-and-mapping-evidence) separates alignment from observed executable backing. |
| 6 | [INV-M9 and P-M13](../../.kiro/specs/sweet-memory/design.md) reject zero authority even when slot zero is occupied. |
| 7 | [P-S11](../../.kiro/specs/sweet-scheduler/design.md) covers every wait. [M12](../../.kiro/specs/sweet-observability/requirements.md) exposes queues whose depth stays constant while work ages. |
| 8–10 | [AUTH-21, AUTH-19, AUTH-20](../../.kiro/specs/sweet-auth/design.md) cover revocation between enqueue and execution, stale cached disclosure and a membership change before token expiry. |
| 11 | [RES-03-G and RES-13](../../.kiro/specs/sweet-resilience/requirements.md) plus [lifecycle 8.13](../../.kiro/specs/sweet-lifecycle/requirements.md) separate uncertain work from rejected streams and promotion from readiness. |
| 12 | [OBX-02…05](../../.kiro/specs/sweet-events/requirements.md) handles late commits below an already observed ID and duplicate IDs from distinct producers. |
| 13 | [SW215](../../.kiro/specs/sweet-agent-experience/diagnostic-catalog.md) checks retained releases. [ORM Req 67](../../.kiro/specs/mojo-orm/requirements.md) requires data parity before removal. |
| 14 | [Research evidence convention](README.md), [Greptile](../../.greptile/rules.md) and [CodeRabbit](../../.coderabbit.yaml) separate external leads, reported data and measured results. |

<a id="open-owner-decisions-in-the-synthesis"></a>

## Owner decisions resolved on 2026-12-19

The owner approved [all twelve decisions](../../.kiro/specs/README.md#owner-decisions-from-the-research-synthesis)
in [synthesis order](okf-swarm/SYNTHESIS.md#master-open-decisions-for-the-owner).
The earlier suggestion to put cache storage in State was superseded by
[Sweet Cache](../../.kiro/specs/sweet-cache/requirements.md). Decisions 6, 7 and
10 settle package boundaries while detailed contracts remain open. The original
synthesis and audit retain their historical status.

## OKF findings by report

These are the 115 individual NO findings. The preceding 33 synthesis and
deliverable rows complete the 148. Historical confirmations and rejections
remain in the original audit.

### 01 · Contracts and tests

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 1204 | F01 | Covered | [README.md](../../.kiro/specs/README.md) §SPEC-RULE-1…3 — Negative cases, neighboring behavior and timing scope. |
| 1205 | F02 | Covered | [sweet-verification/requirements.md](../../.kiro/specs/sweet-verification/requirements.md) §V-SPEC-02 — Normative text and mapping changes invalidate results. |
| 1206 | F03 | Decision | [sweet-api-framework/requirements.md](../../.kiro/specs/sweet-api-framework/requirements.md) §21.5–10 — Decision 1 gates release on contracts and uses coverage for investigation. |
| 1207 | F04 | Covered | [sweet-plugins/requirements.md](../../.kiro/specs/sweet-plugins/requirements.md) §PLG-11 + [sweet-api-framework/requirements.md](../../.kiro/specs/sweet-api-framework/requirements.md) §21.8–9 — Shared semantics plus durable boundary faults. |
| 1208 | F05 | Covered | [sweet-static-analysis/requirements.md](../../.kiro/specs/sweet-static-analysis/requirements.md) §ARCH-009 — Owner and observable exhaustion response. |
| 1209 | F06 | Covered | [formal-verification-methodology/requirements.md](../../.kiro/specs/formal-verification-methodology/requirements.md) §EV-ASSERT-1…3 — Release checks survive optimization and separate defects from invalid input. |
| 1210 | F07 | Covered | [sweet-static-analysis/requirements.md](../../.kiro/specs/sweet-static-analysis/requirements.md) §ARCH-009 (rule ledger following table) — Owner, mechanism, version, failure and benign controls. |
| 1211 | F08 | Covered | [sweet-static-analysis/requirements.md](../../.kiro/specs/sweet-static-analysis/requirements.md) §ARCH-010…012 — Transition effects, retry identity and ambient input independence. |
| 1212 | F09 | Covered | [formal-verification-methodology/requirements.md](../../.kiro/specs/formal-verification-methodology/requirements.md) §EV-IND-1…5 — Count original experimental lineages. |
| 1213 | F10 | Covered | [sweet-agent-experience/agent-evaluations.md](../../.kiro/specs/sweet-agent-experience/agent-evaluations.md) §Measurement contract + [sweet-api-framework/requirements.md](../../.kiro/specs/sweet-api-framework/requirements.md) §18.8 — Predeclare population, environment, scoring and decision. |
| 1214 | F11 | Covered | [sweet-agent-experience/requirements.md](../../.kiro/specs/sweet-agent-experience/requirements.md) §AX-04.4 — Bidirectional compatibility, faults, transitions and replay. |
| 1215 | F12 | Covered | [sweet-api-framework/requirements.md](../../.kiro/specs/sweet-api-framework/requirements.md) §16.9–10 — Validate emitted 3.1 data and compare alternatives with policy. |
| 1216 | F13 | Added | [sweet-api-framework/design.md](../../.kiro/specs/sweet-api-framework/design.md) §Agent and developer interface + [sweet-api-framework/requirements.md](../../.kiro/specs/sweet-api-framework/requirements.md) §17.15 — Added caller obligations and early termination cleanup alongside existing three tags. |
| 1217 | F14 | Covered | [sweet-api-framework/requirements.md](../../.kiro/specs/sweet-api-framework/requirements.md) §18.9 — Workload, timing boundaries, percentile and timeout accounting. |
| 1218 | F15 | Decision | [README.md](../../.kiro/specs/README.md) §SPEC-RULE-4 + [sweet-verification/requirements.md](../../.kiro/specs/sweet-verification/requirements.md) §V-SPEC-01 — Decisions 2–3 retain stable IDs and derive trace from authored criteria. |
| 1219 | F16 | Covered | [sweet-api-framework/requirements.md](../../.kiro/specs/sweet-api-framework/requirements.md) §21.11 — Independent observable invariant for duplicate delivery. |
| 1220 | F17 | Added | [sweet-api-framework/design.md](../../.kiro/specs/sweet-api-framework/design.md) §Agent and developer interface — Check generated claims against frozen revision and separately authorize disclosure. |

### 02 · Transport and kernel

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 1231 | T01 | Covered | [sweet-memory/design.md](../../.kiro/specs/sweet-memory/design.md) §Zero-copy boundary matrix — Mechanism-specific retention and release. |
| 1232 | T02 | Covered | [sweet-memory/requirements.md](../../.kiro/specs/sweet-memory/requirements.md) §Lifetime and capacity safeguards 1–2 — Connection and worker caps refunded only on definitive release. |
| 1233 | T03 | Covered | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §Loaded latency — Matched saturation profiles, sojourn interval and seven queue observations. |
| 1234 | T04 | Covered | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §Loaded latency — Negotiated scaling, actual windows, autotuning and aggregate memory. |
| 1235 | T05 | Covered | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §Driver contract — Unknown required mediation evidence disables backend. |
| 1236 | T06 | Covered | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §Driver contract — Trace RSS through effective IRQ placement and irqbalance to worker. |
| 1237 | T07 | Covered | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §Driver contract — Independent TX and RX processing, failures and downgrades. |
| 1238 | T08 | Covered | [sweet-memory/requirements.md](../../.kiro/specs/sweet-memory/requirements.md) §Lifetime and capacity safeguards 6–7 — Checked aligned views and immutable mapped leases. |
| 1239 | T08b | Decision | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §Static assets — Decision 4 assigns authorized file transfer and fallback to server. |
| 1240 | T09 | Covered | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §Loaded latency — Inspect cgroup throttling, steal and frequency before application costs. |
| 1241 | T10 | Covered | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §Loaded latency — Correlate owner CPU and wall time with waiter scheduling and quotas. |
| 1242 | T11 | Covered | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §Loaded latency — Require deployed addresses, counters and isolated change. |
| 1243 | T12 | Covered | [sweet-memory/design.md](../../.kiro/specs/sweet-memory/design.md) §Capacity and evidence plan E8 — Compare observed backing and dTLB deltas against baseline. Study pending. |
| 1244 | T13 | Covered | [sweet-server/requirements.md](../../.kiro/specs/sweet-server/requirements.md) §13.6 — Requeue once without another edge and recheck generation. |

### 03 · Memory and state

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 1253 | F-03-01 | Covered | [sweet-memory/requirements.md](../../.kiro/specs/sweet-memory/requirements.md) §Lifetime and capacity safeguards 3 — Same-slot rate, stale lifetime and fence before wrap. |
| 1254 | F-03-02 | Covered | [sweet-memory/requirements.md](../../.kiro/specs/sweet-memory/requirements.md) §Lifetime and capacity safeguards 4 — Freeze overload mode, recovery watermark and counter. |
| 1255 | F-03-03 | Covered | [sweet-memory/requirements.md](../../.kiro/specs/sweet-memory/requirements.md) §Lifetime and capacity safeguards 5 — Single-block LIFO marks invalidate rewound views. |
| 1256 | F-03-04 | Covered | [sweet-memory/design.md](../../.kiro/specs/sweet-memory/design.md) §P-M13 — Zero state conveys no internal authority. |
| 1257 | F-03-05 | Covered | [sweet-memory/requirements.md](../../.kiro/specs/sweet-memory/requirements.md) §Lifetime and capacity safeguards 4 — Retain free pages for reuse until teardown. |
| 1258 | F-03-06 | Decision | [sweet-memory/design.md](../../.kiro/specs/sweet-memory/design.md) §Capacity and evidence plan — Decision 5 budgets 4 KiB pages pending observed backing. |
| 1259 | F-03-07 | Covered | [sweet-memory/requirements.md](../../.kiro/specs/sweet-memory/requirements.md) §Lifetime and capacity safeguards 4 — Quarantine by reason and RSS admission response. |
| 1260 | F-03-08 | Covered | [sweet-plugins/requirements.md](../../.kiro/specs/sweet-plugins/requirements.md) §PLG-11 — Shared adapter cases and sealed boundary fault inputs. |
| 1261 | F-03-09 | Covered | [sweet-api-framework/requirements.md](../../.kiro/specs/sweet-api-framework/requirements.md) §17.15 — Disabled stops inheritance and preserves distinct explicit zero values. |
| 1262 | F-03-10 | Covered | [sweet-observability/requirements.md](../../.kiro/specs/sweet-observability/requirements.md) §M12 — Queue depth plus oldest age. |
| 1263 | F-03-11 | Covered | [sweet-scheduler/design.md](../../.kiro/specs/sweet-scheduler/design.md) §P-S11 — Cancellation completeness at wait sites. |
| 1264 | F-03-12 | Covered | [sweet-state/requirements.md](../../.kiro/specs/sweet-state/requirements.md) §ST-08 — Versioned checksum before decode and independent replay twice. |
| 1265 | F-03-13 | Added | [sweet-state/requirements.md](../../.kiro/specs/sweet-state/requirements.md) §ST-08 — Live restore is fenced and preserves committed effect history. |
| 1266 | F-03-14 | Covered | [sweet-scheduler/design.md](../../.kiro/specs/sweet-scheduler/design.md) §Calendar arithmetic — Range and equivalence checks before measured optimization. |
| 1267 | F-03-15 | Covered | [sweet-lifecycle/requirements.md](../../.kiro/specs/sweet-lifecycle/requirements.md) §8.12 — Local samples label epoch, age and missing cores. |
| 1268 | F-03-16 | Covered | [sweet-memory/design.md](../../.kiro/specs/sweet-memory/design.md) §P-M7b — Cancel before publication, restore capacity once and race late completion. |
| 1269 | F-03-17 | Added | [sweet-memory/design.md](../../.kiro/specs/sweet-memory/design.md) §Capacity and evidence plan — Compare allocator and resident costs with fragmentation after equal-occupancy churn. |
| 1270 | F-03-18 | Covered | [sweet-memory/requirements.md](../../.kiro/specs/sweet-memory/requirements.md) §Lifetime and capacity safeguards 6 + [sweet-api-framework/operation-ir.md](../../.kiro/specs/sweet-api-framework/operation-ir.md) §4 — Freeze proofs and runtime checks for borrowed views. |

### 04 · Authorization

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 1280 | F-01 | Covered | [sweet-auth/requirements.md](../../.kiro/specs/sweet-auth/requirements.md) §AUTH-19 — Scope and revision gate on every disclosure. |
| 1281 | F-02 | Covered | [sweet-auth/requirements.md](../../.kiro/specs/sweet-auth/requirements.md) §AUTH-20 — Role and scope writes advance auth_ver. |
| 1282 | F-03 | Covered | [sweet-auth/requirements.md](../../.kiro/specs/sweet-auth/requirements.md) §AUTH-21 — Verified identity rechecked on every firing. |
| 1283 | F-04 | Covered | [sweet-tenancy/requirements.md](../../.kiro/specs/sweet-tenancy/requirements.md) §TEN-05 — Source-bound tenant-inclusive foreign keys enforced at freeze. |
| 1285 | F-06 | Decision | [sweet-auth/requirements.md](../../.kiro/specs/sweet-auth/requirements.md) §AUTH-16 — Decision 7 defers DBSC. |
| 1286 | F-07 | Decision | [sweet-auth/requirements.md](../../.kiro/specs/sweet-auth/requirements.md) §AUTH-16 — Decision 7 delegates passkeys and defers native verification. |
| 1287 | F-08 | Covered | [sweet-auth/requirements.md](../../.kiro/specs/sweet-auth/requirements.md) §AUTH-01 — On-login policy upgrade with reset-safe CAS and compromise trigger. |
| 1288 | F-09 | Covered | [sweet-auth/requirements.md](../../.kiro/specs/sweet-auth/requirements.md) §AUTH-03 — Session sid persists across fresh token jti values. |
| 1289 | F-10 | Covered | [sweet-auth/requirements.md](../../.kiro/specs/sweet-auth/requirements.md) §AUTH-11 — AllActions expansion and schema diff at freeze. |
| 1290 | F-11 | Covered | [sweet-auth/requirements.md](../../.kiro/specs/sweet-auth/requirements.md) §AUTH-15 — Security WideEvents at WARNING or higher. |
| 1291 | F-12 | Decision | [sweet-agent-experience/requirements.md](../../.kiro/specs/sweet-agent-experience/requirements.md) §AX-08 — Tool capability checks with MCP gateway deferred by decision 7. |
| 1292 | F-13 | Covered | [sweet-agent-experience/requirements.md](../../.kiro/specs/sweet-agent-experience/requirements.md) §AX-08.5 — Single-use approval binds action, arguments and expiry. |
| 1293 | F-14 | Covered | [sweet-agent-experience/agent-evaluations.md](../../.kiro/specs/sweet-agent-experience/agent-evaluations.md) §Measurement contract — Score necessary refusal and stopping on insufficient evidence. |
| 1294 | F-15 | Covered | [sweet-auth/design.md](../../.kiro/specs/sweet-auth/design.md) §INV-AUTH-21 — Reject opener rebinding and require new handle on version change. |
| 1295 | F-16 | Covered | [sweet-tasks/requirements.md](../../.kiro/specs/sweet-tasks/requirements.md) §8.3–5 — Bounded tenant shares include prefetched work. |

### 05 · Observability and failures

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 1303 | F-OBS-01 | Covered | [sweet-observability/requirements.md](../../.kiro/specs/sweet-observability/requirements.md) §T12 — Fresh attempt IDs preserve logical effect identity. |
| 1304 | F-OBS-02 | Covered | [sweet-observability/requirements.md](../../.kiro/specs/sweet-observability/requirements.md) §T12.3 and M12 — Separate queue and service spans with missing-stage mask and critical path. |
| 1305 | F-OBS-03 | Covered | [sweet-debugging/design.md](../../.kiro/specs/sweet-debugging/design.md) §SW410 — Align ancestor quota and PSI with tails under sweet-observability/requirements.md §M12.4 cost controls. |
| 1306 | F-OBS-04 | Covered | [sweet-lifecycle/requirements.md](../../.kiro/specs/sweet-lifecycle/requirements.md) §11 — Observe parity across rollout and rollback before contraction. |
| 1307 | F-OBS-05 | Covered | [sweet-resilience/requirements.md](../../.kiro/specs/sweet-resilience/requirements.md) §RES-03-G and RES-13 — Protocol cutoffs determine uncertainty and admission ramps after warm-up. |
| 1308 | F-OBS-06 | Covered | [sweet-webhooks/requirements.md](../../.kiro/specs/sweet-webhooks/requirements.md) §WH-02–08 — Verify raw bytes, commit inbox before ack and sign outbound attempts. |
| 1309 | F-OBS-07 | Covered | [sweet-resilience/requirements.md](../../.kiro/specs/sweet-resilience/requirements.md) §RES-13 — Single probe with bounded waiters and cold promotion drill. |
| 1310 | F-OBS-08 | Covered | [mojo-orm/requirements.md](../../.kiro/specs/mojo-orm/requirements.md) §60.1 — Passive evidence only for automated slow-query analysis. |
| 1311 | F-OBS-09 | Decision | [sweet-observability/requirements.md](../../.kiro/specs/sweet-observability/requirements.md) §Optional application experiment telemetry — Decision 10 leaves analysis to apps with separate exposure and assignment checks. |
| 1312 | F-OBS-10 | Decision | [sweet-webhooks/requirements.md](../../.kiro/specs/sweet-webhooks/requirements.md) §WH-09 — Decision 10 assigns entitlement transitions and reconciliation policy to apps. |
| 1313 | F-OBS-11 | Covered | [sweet-tasks/requirements.md](../../.kiro/specs/sweet-tasks/requirements.md) §8.3 and 13.10 — Bounded aging and dispatch TTL with sweet-resilience/requirements.md §RES-14 adaptive quotas. |

### 06 · Data and events

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 1321 | F-01 | Covered | [sweet-events/requirements.md](../../.kiro/specs/sweet-events/requirements.md) §EVT-01–02 — Projected integration types and matching payload majors. |
| 1322 | F-02 | Covered | [sweet-events/requirements.md](../../.kiro/specs/sweet-events/requirements.md) §OBX-01–05 — Atomic outbox, fenced claims and scoped transactional inbox. |
| 1323 | F-03 | Covered | [sweet-webhooks/requirements.md](../../.kiro/specs/sweet-webhooks/requirements.md) §WH-02–08 — Raw signature checks and transactional outbound intent. |
| 1324 | F-04 | Covered | [sweet-api-framework/operation-ir.md](../../.kiro/specs/sweet-api-framework/operation-ir.md) §4.1 — SW215 checks supported published schema versions offline. |
| 1325 | F-05 | Covered | [sweet-events/design.md](../../.kiro/specs/sweet-events/design.md) §Evolution and resource limits — Defaults for missing optional fields and bounded unknown-field handling. |
| 1326 | F-06 | Covered | [mojo-orm/requirements.md](../../.kiro/specs/mojo-orm/requirements.md) §67 — Require N−1 reads and writes, phased backfill, full parity and closed rollback window before contraction. |
| 1327 | F-07 | Covered | [mojo-orm/requirements.md](../../.kiro/specs/mojo-orm/requirements.md) §68 — Sparse storage selection criteria. |
| 1328 | F-08 | Added | [sweet-tasks/requirements.md](../../.kiro/specs/sweet-tasks/requirements.md) §3.4 and 9.3 — Preserve provider keys and tokens per intent across retries. Separate new acceptances. Alert on lag and dead-set growth. |
| 1329 | F-09 | Covered | [sweet-events/design.md](../../.kiro/specs/sweet-events/design.md) §Four delivery boundaries — Separate intent, transport, SQL and external effect recovery. |
| 1330 | F-10 | Covered | [sweet-tasks/requirements.md](../../.kiro/specs/sweet-tasks/requirements.md) §8.3 — V1 excludes priority fields and later classes use separate queues. |
| 1331 | F-11 | Covered | [sweet-tasks/requirements.md](../../.kiro/specs/sweet-tasks/requirements.md) §Application delivery profiles — Bounded authorized immutable references and orphan reclamation. |
| 1332 | F-12 | Covered | [sweet-events/design.md](../../.kiro/specs/sweet-events/design.md) §Evolution and resource limits — Pure upcasters and deterministic replay with dispatch disabled. |

### 07 · Package boundaries

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 1347 | F-01 | Covered | [sweet-webhooks/requirements.md](../../.kiro/specs/sweet-webhooks/requirements.md) §WH-01–08 — Tenant-bound identity, signed bytes, freshness and inbox dedupe. |
| 1348 | F-02 | Covered | [sweet-events/requirements.md](../../.kiro/specs/sweet-events/requirements.md) §OBX-01–05 — Fenced relay and transactional inbox ownership. |
| 1349 | F-03 | Covered | [sweet-tenancy/requirements.md](../../.kiro/specs/sweet-tenancy/requirements.md) §TEN-01–03 — Verified context follows streams and deferred work. |
| 1350 | F-04 | Decision | [sweet-tasks/requirements.md](../../.kiro/specs/sweet-tasks/requirements.md) §Application delivery profiles — Decision 10 assigns policy to apps and scheduling to tasks. |
| 1351 | F-05 | Covered | [sweet-lifecycle/requirements.md](../../.kiro/specs/sweet-lifecycle/requirements.md) §11 — Lifecycle owns supported skew and references SW215. |
| 1352 | F-06 | Covered | [sweet-lifecycle/requirements.md](../../.kiro/specs/sweet-lifecycle/requirements.md) §8.10–11 — Required dependency failures close admission. |
| 1353 | F-07 | Covered | [sweet-lifecycle/requirements.md](../../.kiro/specs/sweet-lifecycle/requirements.md) §11.5 — One drain rule with protocol-specific GOAWAY cutoffs. |
| 1354 | F-08 | Covered | [sweet-lifecycle/requirements.md](../../.kiro/specs/sweet-lifecycle/requirements.md) §11.1–3 — Bidirectional N−1 support and parity gate. |
| 1355 | F-09 | Covered | [sweet-events/design.md](../../.kiro/specs/sweet-events/design.md) §Four delivery boundaries — Scoped event identity preserved and distinct external keys derived. |
| 1356 | F-10 | Covered | [sweet-agent-experience/requirements.md](../../.kiro/specs/sweet-agent-experience/requirements.md) §AX-08.4 — Classify by full capability closure before independent authorization. |
| 1357 | F-11 | Added | [sweet-verification/requirements.md](../../.kiro/specs/sweet-verification/requirements.md) §New candidate test obligations — Negative and preservation cases with independent durable effect model. |
| 1358 | F-12 | Covered | [sweet-lifecycle/requirements.md](../../.kiro/specs/sweet-lifecycle/requirements.md) §11.4 — Both peer directions preserve error tags, retries and emission order. |
| 1359 | F-13 | Covered | [sweet-resilience/requirements.md](../../.kiro/specs/sweet-resilience/requirements.md) §RES-13 — Promotion drill requires dispersed reconnects within fleet ceiling. |
| 1360 | F-14 | Covered | [sweet-lifecycle/requirements.md](../../.kiro/specs/sweet-lifecycle/requirements.md) §8.11 — Readiness and guard share generation. |
| 1361 | F-15 | Covered | [sweet-tenancy/tasks.md](../../.kiro/specs/sweet-tenancy/tasks.md) §TEN-05 — Remove predicates and exercise direct SQL, foreign writes and bypass roles. |
| 1365 | F-19 | Covered | [sweet-events/design.md](../../.kiro/specs/sweet-events/design.md) §Evolution and resource limits — Application validates digest, tenant, size and expiry on reference retrieval. |
| 1366 | F-20 | Decision | [sweet-observability/requirements.md](../../.kiro/specs/sweet-observability/requirements.md) §Optional application experiment telemetry — Decision 10 assigns flag policy and statistical decisions to apps. |
| 1367 | F-21 | Decision | [sweet-webhooks/requirements.md](../../.kiro/specs/sweet-webhooks/requirements.md) §WH-02 — Decision 8 puts raw verification in standalone webhooks. |

### 09 · Evidence

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 1375 | F-01 | Covered | [docs/research/README.md](../../docs/research/README.md) — A lead requires independent primary support before adoption. Both review policies apply. |
| 1376 | F-02 | Covered | [docs/research/README.md](../../docs/research/README.md) — Preserve provenance, revision and correction with historical excerpts. |
| 1377 | F-03 | Covered | [docs/research/README.md](../../docs/research/README.md) — Require the usage header and T0–T4 classification. |
| 1381 | F-07 | Covered | [docs/research/README.md](../../docs/research/README.md) — Cite the primary mechanism at G1. Exclude the reported branch-prediction speedup. |
| 1384 | F-10 | Covered | [docs/research/README.md](../../docs/research/README.md) — Block expired sources until separately rechecked. No expired source was cleared. |
| 1385 | F-11 | Covered | [docs/research/README.md](../../docs/research/README.md) — Use Appendix A as the dated inventory of expired and unqualified sources. |
| 1386 | F-12 | Covered | [docs/research/README.md](../../docs/research/README.md) — Require the version introducing the specific behavior, deployment floor and fallback. |
| 1388 | F-14 | Added | [docs/research/README.md](../../docs/research/README.md) — The dated addendum covers the historical reports as a set. Require trust status in each new report. |
| 1389 | F-15 | Added | [docs/research/README.md](../../docs/research/README.md) — Mapped all fourteen correction rows to their Sweet constraints or exclusions. |
| 1390 | F-16 | Decision | [docs/research/README.md](../../docs/research/README.md) — Decision 11 keeps the bundle external with a content digest. The old snapshot remains unpinned. |

## Other findings

### Toolchain, memory and ORM

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 179 | R1 §1.3.3 | Covered | [Quick start](../../README.md#quick-start) uses the checked-in server example and locked Pixi environment. |
| 180 | R1 §1.3.4 | Added | [sweet-api-framework/mojo-stability.md](../../.kiro/specs/sweet-api-framework/mojo-stability.md) §Migration record for the 1.3 draft — Retired the empty mojoproject.toml stub. Pixi supplies the range. |
| 181 | R1 §3.1 | Covered | [sweet/.specify/memory/constitution.md](../../sweet/.specify/memory/constitution.md) §I — Current signatures distinguish default imm, mut and transfer. Historical sketches retain old syntax. |
| 183 | R1 §3.3 | Covered | [sweet/.specify/memory/constitution.md](../../sweet/.specify/memory/constitution.md) §I — Layout-based allocation and unified Pointer govern current examples. Prohibited forms remain in diagnostic text. |
| 184 | R1 §3.4 | Covered | [sweet/.specify/memory/constitution.md](../../sweet/.specify/memory/constitution.md) §I — Current contracts use immutable StringSpan, Array and length. Historical comparisons remain labelled. |
| 185 | R1 §3.5 | Covered | [sweet-api-framework/design.md](../../.kiro/specs/sweet-api-framework/design.md) §Hybrid .rodata Router — Ordered List[RouteDecl] plus Dict[RouteKey, Int] duplicate index freeze into contiguous records. |
| 188 | R1 §3.8 | Decision | [sweet-api-framework/native-migration.md](../../.kiro/specs/sweet-api-framework/native-migration.md) §N1 — OS bindings replace the proposed vendored reactor libraries. |
| 190 | R1 §3.10 | Covered | [Pixi](../../pixi.toml) and [the lock](../../pixi.lock) now supply the only range and selected build. The metadata mirror was retired. |
| 191 | R1 §3.11 | Covered | The [README](../../README.md) links the environment guide and uses the lock instead of repeating a version. |
| 192 | R1 §3.12 | Covered | [sweet-api-framework/mojo-stability.md](../../.kiro/specs/sweet-api-framework/mojo-stability.md) §Toolchain syntax and upgrade obligations — Current examples exclude legacy @parameter syntax. Historical and diagnostic references remain. |
| 193 | R1.1 | Pending | [sweet-api-framework/mojo-stability.md](../../.kiro/specs/sweet-api-framework/mojo-stability.md) §Migration record for the 1.3 draft — Pixi owns the range. The existing consistency check now targets the manifest and lock. CI drift evidence for the revised configuration remains pending. |
| 195 | R1.3 | Pending | [sweet-api-framework/mojo-stability.md](../../.kiro/specs/sweet-api-framework/mojo-stability.md) §Migration record for the 1.3 draft — Retrospective release review recorded. The upgrade still needs the instantiated API inventory and build evidence. |
| 200 | R1.8 | Decision | [sweet-api-framework/native-migration.md](../../.kiro/specs/sweet-api-framework/native-migration.md) §N1 — The OS boundary survives. Vendored reactor dependencies are excluded. |
| 206 | R1 §5.4 | Pending | [sweet-api-framework/mojo-stability.md](../../.kiro/specs/sweet-api-framework/mojo-stability.md) §Migration record for the 1.3 draft — Static route materialization and compile cost await a probe. Retain deterministic boot construction. |
| 207 | R1 §5.5 | Pending | [sweet-api-framework/mojo-stability.md](../../.kiro/specs/sweet-api-framework/mojo-stability.md) §Migration record for the 1.3 draft — Interior-origin diagnostics across reset remain unmeasured. Keep generation guards. |
| 208 | R1 §5.6 | Added | [sweet-api-framework/mojo-stability.md](../../.kiro/specs/sweet-api-framework/mojo-stability.md) §1.2 to 1.3 change review — Revisited origins, matching, async, diagnostic tooling and API stabilizations on the released compiler. |
| 209 | R1 §5.7 | Added | [sweet-api-framework/mojo-stability.md](../../.kiro/specs/sweet-api-framework/mojo-stability.md) §Migration record for the 1.3 draft — Removed the redundant manifest instead of maintaining a third pin. |
| 228 | R2 D6 | Covered | [sweet/.specify/memory/constitution.md](../../sweet/.specify/memory/constitution.md) §I — Current memory contracts follow the active lock. Deleted transcripts are historical. |
| 242 | R2 ledger: `docs/rough_plan_server.md` | Decision | `1109985:docs/rough_plan_server.md` — Deleted plan excluded from live drafting. Ownership and budgets belong to sweet-memory. |
| 243 | R2 ledger: `docs/rough_plan_blitz.md` | Decision | `1109985:docs/rough_plan_blitz.md` — Deleted plan excluded from live drafting. No NUMA, LSA or SMP scope inferred from it. |
| 253 | R2 §5.8 | Pending | [sweet-api-framework/mojo-stability.md](../../.kiro/specs/sweet-api-framework/mojo-stability.md) §Migration record for the 1.3 draft — A view retained across reset still needs a compile rejection probe. Generation checks remain required. |
| 272 | R3 F7 | Covered | [mojo-orm/requirements.md](../../.kiro/specs/mojo-orm/requirements.md) §A7 / DR-15 — ORM signatures use def and Pointer under the 1.3 range. Compilation remains held. |

### Transport, logging and security

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 366 | R4 §3.2 S1.4 (SQPOLL) | Covered | [sweet-server/requirements.md](../../.kiro/specs/sweet-server/requirements.md) §3.11 — Optional completion backend leaves SQPOLL off by default. |
| 369 | R4 §3.2 S1.5 (SO_INCOMING_CPU) | Covered | [sweet-server/requirements.md](../../.kiro/specs/sweet-server/requirements.md) §3.10 — SO_INCOMING_CPU requires opt-in and reports whether affinity applied. |
| 376 | R4 §3.2 S2.5 | Decision | [sweet-api-framework/native-migration.md](../../.kiro/specs/sweet-api-framework/native-migration.md) §N1 — Native parsing removes the proposed C callback budget. No E1 measurement claimed. |
| 379 | R4 §3.2 S4.1 | Decision | [sweet-api-framework/native-migration.md](../../.kiro/specs/sweet-api-framework/native-migration.md) §N1 — Native HTTP/2 excludes nghttp2 from the roadmap. |
| 386 | R4 §3.2 S5.5 | Covered | [sweet-server/requirements.md](../../.kiro/specs/sweet-server/requirements.md) §9.9 — One terminal outcome per request, no writes after abort and repeat shutdown joins the existing drain. |
| 394 | R4 §3.3 I1 | Pending | [sweet-http-client/requirements.md](../../.kiro/specs/sweet-http-client/requirements.md) §CLI-02.5 — Replace host-port concatenation with interned scheme, host, port, proxy and TLS profile in the client. |
| 396 | R4 §3.3 I3 | Pending | [sweet-http-client/requirements.md](../../.kiro/specs/sweet-http-client/requirements.md) §CLI-08 — Wire full jitter and budget admission into actual retry execution. |
| 397 | R4 §3.3 I4 | Pending | [sweet-http-client/requirements.md](../../.kiro/specs/sweet-http-client/requirements.md) §CLI-03 and CLI-06 — Expose pipeline trust and enforce pool, TLS and header timeouts in client configuration. |
| 414 | R4 F8 SQPOLL opt-in | Covered | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §4.2 — SQPOLL requires explicit CPU budget and wakeup support. No benchmark result claimed. |
| 420 | R4 F9 SO_INCOMING_CPU | Covered | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §4.2 — Keep CPU steering off in the baseline and vary it independently. |
| 422 | R4 F9 XDP / AF_XDP | Decision | [sweet-server/design.md](../../.kiro/specs/sweet-server/design.md) §Loaded latency — XDP early drop remains research only. AF_XDP is excluded from shipping scope. |
| 447 | R4 R-T3 | Covered | [sweet-http-client/tasks.md](../../.kiro/specs/sweet-http-client/tasks.md) §Pending integration and measurement — Requires at least two concurrent synchronous callers per worker with deadline and cancellation races. Execution outstanding. |
| 685 | R5 R-03 | Covered | [sweet-logger/requirements.md](../../.kiro/specs/sweet-logger/requirements.md) §R-LOG-05 — Start worker-local. Cross-core publication waits for E3 evidence including wrap and loss accounting. |
| 819 | R7 §4.3-8 | Covered | [SECURITY.md](../../SECURITY.md) and [sweet/.specify/README.md](../../sweet/.specify/README.md) §Threat model template — Security guidance and feature prompts cover assets, boundaries, threats, controls and residual risk. |

### Governance and decision register

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 927 | R9 §6.4 | Decision | The owner retired the generator. Review the [retained checklist](../../sweet/.specify/templates/checklist-template.md) directly on policy changes. No upgrade recheck was run. |
| 928 | R9 §6.5 | Covered | The earlier CLI version policy is preserved at `ba1a108:sweet/.specify/README.md`. [Current drafting](../../sweet/.specify/README.md) uses no generator. |
| 929 | R9 §7.1 | Decision | The retired generator will no longer rewrite the constitution. No automated no-change pass is claimed. |
| 931 | R9 §7.3 | Decision | The [owner-approved workflow](../../sweet/.specify/README.md) replaces the supervised Spec Kit pilot with package-local drafting. No pilot ran. |
| 932 | R9 §7.4 | Decision | Use the same retained templates and the [constitution](../../sweet/.specify/memory/constitution.md) for systems features. No generator cycle ran. |
| 960 | R10 §8.1 | Pending | [sweet-api-framework/mojo-stability.md](../../.kiro/specs/sweet-api-framework/mojo-stability.md) §Migration record for the 1.3 draft — Retry unbound origins in stored function signatures on 1.3. Retain concrete origins until evidence exists. |
| 985 | DR-04 | Decision | [sweet-api-framework/native-migration.md](../../.kiro/specs/sweet-api-framework/native-migration.md) §N1 — Native parser replaces vendored transport dependency choices in DR-04. |
| 1007 | DR-15 A7 | Covered | [mojo-orm/requirements.md](../../.kiro/specs/mojo-orm/requirements.md) §A7 / DR-15 — ORM vocabulary and locked compiler requirement updated. Historical language reports retain original spellings. |
| 1035 | DR-27 | Decision | [sweet-api-framework/native-migration.md](../../.kiro/specs/sweet-api-framework/native-migration.md) §N1 — Native parsing is the baseline. No llhttp fallback or foreign parity prerequisite. |
| 1038 | DR-29 SQPOLL | Covered | [sweet-server/requirements.md](../../.kiro/specs/sweet-server/requirements.md) §3.11 — Default-off SQPOLL is explicit. Reject unavailable mandatory capabilities before serving. |

### Review tools

The 2026-12-19 CodeRabbit review covered the three Sweet Tasks drafts. Of four
findings, two identified missing cases. [Property 4 and Property 10](../../.kiro/specs/sweet-tasks/design.md)
now distinguish reuse after completion and expiry during a delayed claim.
The other two relied on dependencies at `1109985`. The working tree contains
[AUTH-21 §8.9](../../.kiro/specs/sweet-auth/design.md#89-executionidentity-and-independent-freshness-proofs-auth-2021)
and the [1.3 lock and admission rule](../../.kiro/specs/sweet-api-framework/mojo-stability.md).
The CLI reviewed the earlier text. No second review or runtime result is claimed.

#### Greptile review recovered from GitHub

[PR #1](https://github.com/Harmeet10000/Sweet-Framework/pull/1) and
[PR #2](https://github.com/Harmeet10000/Sweet-Framework/pull/2) have identical
specification and research trees. `git diff --name-status 493ac43 2efae77`
lists only the four review configuration files. On #2 the author requested
Apex. The Greptile check succeeded and the reviewer gave 0/5 with 14 findings.
The check confirms delivery. It does not establish the billed tier, approval
or the reason for the earlier reported skip.

The numbers below follow the GitHub review order. These are dispositions in
the working drafts as of 2026-12-19. They do not change GitHub thread status
or add rows to the baseline audit.

| Threads | Where the finding is addressed |
|---|---|
| [1](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865250), [2](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865254), [3](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865257) | [ORM Property 7](../../.kiro/specs/mojo-orm/design.md#property-7-migration-dependency-ordering) and [tasks 12.7–8](../../.kiro/specs/mojo-orm/tasks.md) retain all operations per table, order prerequisites first, split cyclic foreign keys and reject incomplete plans before emitting SQL. |
| [4](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865259) | [Lifecycle §5](../../.kiro/specs/sweet-lifecycle/requirements.md) starts one services deadline before scheduler drain. Task acknowledgement, stop waves and pool closure share the remainder. |
| [5](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865262), [6](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865264) | [Scheduler](../../.kiro/specs/sweet-scheduler/design.md) handles saturation before publication. [Tasks](../../.kiro/specs/sweet-tasks/design.md) specifies a 40-byte big-endian header. |
| [7](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865269) | [R-LOG-07](../../.kiro/specs/sweet-logger/requirements.md) checks the entire aligned frame before reservation. Count and drop an oversized frame without moving the cursor. |
| [8](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865272), [9](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865274) | [Memory §2.7](../../.kiro/specs/sweet-memory/requirements.md) includes cleanups, returned blocks and secret bytes in reset cost. [Scheduler Property 5](../../.kiro/specs/sweet-scheduler/design.md) permits collisions within a discrete jitter distribution. |
| [10](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865279) | The retired combined client's Properties 4 and 14 cite obsolete criteria. The [live client](../../.kiro/specs/sweet-http-client/requirements.md) uses CLI-02.10 for idle expiry and CLI-06 for timeouts. |
| [11](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865281) | [Observability](../../.kiro/specs/sweet-observability/requirements.md) uses `INV-OBS-M*` and `P-OBS-M*`. Memory keeps `INV-M*` and `P-M*`. |
| [12](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865286) | [Validator performance](../../.kiro/specs/sweet-validator/requirements.md#performance) compares identical scalar and SIMD workloads. [ORM §55.7](../../.kiro/specs/mojo-orm/requirements.md) limits 15× to an unmeasured parsing target for a specified batch. No protocol speedup is claimed. |
| [13](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865294) | At `ba1a108` the two ranges agreed. [Pixi](../../pixi.toml) now owns the range and [the lock](../../pixi.lock) pins the build. The Python mirror was retired. |
| [14](https://github.com/Harmeet10000/Sweet-Framework/pull/2#discussion_r4728865306) | The following correction supplies the missing assumptions for [R2 D9](02-memory-architecture.md). |

**R2 D9 correction.** Suppose each positive payload of size `s` gets its own
64-byte multiple and the baseline packs payloads tightly. Ignoring headers and
allocator overhead, the total footprint ratio is
`sum(64 * ceil(s / 64)) / sum(s)`. Uniform 8, 16 and 32 byte payloads yield
8×, 4× and 2× respectively. These are footprint ratios, so the extra space for
a 32-byte payload is 32 bytes. A 64-byte payload yields 1×. The cited range
depends on the size mix and supplies no measured budget for Sweet.

#### Account and configuration follow-up

Of the 17 previously pending actions, F.10 is complete in this checkout.
The other 16 retain their original acceptance criteria. Leaving automatic
approval off is a recommendation pending an owner decision. Resolving local
configuration through the service does not indicate deployment.

| Audit line | ID | Status | Evidence or remaining action |
|---:|---|---|---|
| 1057 | R12 F.1 | Pending | Confirm the plan in organization billing. CLI sign-in and repository enablement establish access only. |
| 1059 | R12 F.3 | Pending | [PR #2](https://github.com/Harmeet10000/Sweet-Framework/pull/2) delivered the 145-file review. On 2026-12-19, `greptile review status --commit … --json` returned null status and run ID for both `493ac43` and `2efae77`. Obtain the tier from the original PR review record before considering any rerun. The Apex request alone cannot establish which tier ran. |
| 1061 | R12 F.5 | Covered | [.greptile/files.json](../../.greptile/files.json) — Review context includes report 09, supported environments and memory and scheduler requirements. |
| 1063 | R12 F.7 | Pending | Greptile resolved local rules and disabled auto-approval for Tasks, Events and ORM. Compare deployed settings with learned rules, clusters and knowledge-base state in the dashboard. |
| 1064 | R12 F.8 | Pending | Use [targeted feedback](https://www.greptile.com/docs/code-review/training-the-learning-system) on confirmed findings such as the three migration errors. No reactions or comments were sent. |
| 1065 | R12 F.10 | Added | Installed [greptile-cli](../../.agents/skills/greptile-cli/SKILL.md) and [greploop](../../.agents/skills/greploop/SKILL.md) via Greptile CLI 3.8.0. The project catalog lists both with Codex copies. No review loop started. |
| 1066 | R12 K10 | Pending | Sweet had 0 stars on 2026-12-19. The [program](https://www.greptile.com/open-source) requires 50 for a new application. Check existing enrollment first and defer any new application until eligible. |
| 1067 | R12 K12 | Pending | Inspect learned and suggested rules for obsolete foreign-runtime exemptions and Mojo 1.2 defaults. Keep rules consistent with N1, the active pin and the [review standards](../../.greptile/rules.md). |
| 1068 | R12 K13 | Pending | Keep human approval for draft specs. [Local configuration](../../.greptile/config.json) explicitly disables auto-approval. The proposed Low ceiling remains unapproved. Check [effective policy](https://www.greptile.com/docs/code-review/greptile-config-reference) after deployment. |
| 1069 | R12 K14 | Pending | Keep Sweet isolated until a dependency and access scope are approved. Inspect [dashboard cluster membership](https://www.greptile.com/docs/code-review/cross-repo-context) separately from local context. |
| 1070 | R12 K15 | Pending | Check [knowledge-base availability](https://www.greptile.com/docs/mcp/tools) before requesting generation. Reuse an existing fresh index. |
| 1071 | R12 OQ1 | Pending | Confirm CLI inclusion, allowance and overflow for this organization. The [OSS description](https://www.greptile.com/open-source) and [standard billing terms](https://www.greptile.com/docs/account/billing-seats) do not establish this entitlement. Avoid a billable probe. |
| 1072 | R12 OQ2 | Pending | Look for an active OSS grant covering Sweet. A public license or an installed app alone cannot establish enrollment. |
| 1073 | R12 OQ3 | Pending | Neither PR supplies a skip reason for the original request. Seek the original review event and reason code. Avoid inferring a historical limit from the file count or [current configuration](https://www.greptile.com/docs/code-review/greptile-config-reference). |
| 1074 | R12 OQ4 | Pending | Match the [knowledge-base record](https://www.greptile.com/docs/mcp/tools) to Sweet and check freshness against the intended branch and revision. Confirm retrieval reflects N1 and the current compiler pin. |
| 1075 | R12 OQ5 | Added | [docs/research/12-greptile-customization-deep-dive.md](../../docs/research/12-greptile-customization-deep-dive.md) §Open Questions — Yes. The [program FAQ](https://www.greptile.com/open-source) still requires at least 50 stars as of 2026-12-19. Eligibility alone does not establish enrollment. |
| 1076 | R12 OQ6 | Pending | [Billing](https://www.greptile.com/docs/account/billing-seats) covers completed reviews and pausing new work. In-flight exhaustion remains unspecified. Check final status, skip reason and billed credits before retrying. |
| 1102 | R13 ES-2 | Pending | CodeRabbit read the configuration on PR #2 and the CLI currently associates Sweet with an organization. Confirm the current GitHub App repository selection before changing access. [CLI resolution](https://docs.coderabbit.ai/cli#organization-selection) can fall back to public or free behavior. |
| 1103 | R13 ES-3 | Added | [docs/research/README.md](../../docs/research/README.md) §Correction and review context — Checked `coderabbit usage` before the scoped task review on 2026-12-19. Check again before another loop. |
| 1105 | R13 ES-6 | Pending | Keep [usage-based continuation](https://docs.coderabbit.ai/management/usage-based-addon) Off. If paid work is authorized later, select On demand with a finite owner-approved cap before use. No account setting was changed. |
| 1110 | R13 added | Covered | [.coderabbit.yaml](../../.coderabbit.yaml) — Review instructions follow N1 and S1 and reference current DR-19 meanings. Obsolete foreign-parser defect claims removed. |

## Kept research notes

The [driver report](../sweet-api-framework/KERNEL_NETWORK_DRIVER_RESEARCH.md)
informed the server boundary, explicit steering observations,
failure reporting and per-profile measurement plan. Proposed driver tiers stay
outside release scope. For the
[data structures report](../sweet-api-framework/HIGH_PERFORMANCE_DATA_STRUCTURES_RESEARCH.md), use the
[simulation schedule](../../.kiro/specs/sweet-simulation/requirements.md) for
model comparisons. Swiss tables, Eytzinger indexes and loser-tree merging remain
measurement candidates. No new log store, probabilistic membership dependency or
distributed configuration service is justified by these notes. In particular, an
approximate membership result cannot confer authority or prove duplicate delivery.
