# Design Document: Sweet Lifecycle

[Architectural review](requirements.md#architectural-review)

## Overview

### Purpose and Scope

Sweet Lifecycle owns boot ordering, shutdown ordering, supervision, and the health surface. Its design adopts the Platformatic runtime's proven shape — extracted from source by R8a (`runtime.js` state machine, `MAX_BOOTSTRAP_ATTEMPTS = 5`, `waitForDependenciesStart`/`waitForDependentsStop`, entrypoint-first) — and sharpens it for a compiled, thread-per-core, single-process system: dependency waits become compile-time waves (runtime polling deleted), cycles become compile errors, and Platformatic's conflated shutdown deadline splits into three budgets (`drain | services | flush`). ASGI's lifespan spec supplies the protocol-level contract (no connections before startup completes; shutdown signaled only after connections are closed), and Seastar's `sharded<Service>` supplies the per-core restart semantics (start = construct on every core; stop = per-instance stop then destroy; destruction of a started service is prohibited).

Three sources agree on the design's spine, and the spine is the spec: **order is load-bearing; state is explicit; failure is loud; destruction is ordered** (R6 §D.1 finding 1).

### Key Design Principles

1. **Three explicit state machines.** Runtime, service, plugin — each with named states; health is queryable; failure is loud (R8a §3.1)
2. **Compile-time waves, not runtime waits.** `depends_on` waves are computed at compile time; cycles are build errors; optional dependencies are two waves (R8a §3.1, §5.3)
3. **Dependents-first shutdown.** The load-bearing rule: a provider waits for dependents to stop before releasing resources; generalized entrypoint-first — nothing that accepts work stays accepting (R8a §3.1)
4. **Budgets, not one deadline.** `graceful_shutdown {drain, services, flush}` with force-abort escalation and a metric per expiry — Platformatic's conflation, split (R8a §3.1)
5. **Liveness ≠ readiness.** Liveness checks never consult readiness-only failures (Platformatic prom-server rule); readiness is never wired to traffic thresholds (k8s restart-loop prevention)
6. **Bounded supervision.** `MAX_BOOTSTRAP_ATTEMPTS = 5`, immediate-vs-delayed restart, grace period; core crash = process fail-fast; service restart is whole-service on all cores (Seastar model)

### Target Performance Characteristics

- `/readyz`: **< 1 ms** at 20 services + custom checks [design target; R6 §7 E7]
- `/healthz`: cheap counter check (per-core heartbeat comparison), 1 s probe-period capable
- Restart delay threshold: **immediate below 10 ms** (Platformatic semantics)
- Boot-failure budget: **5 attempts** (`MAX_BOOTSTRAP_ATTEMPTS`, adopted verbatim)
- Shutdown budget defaults: **30 s drain / 10 s services / 5 s flush** [est. defaults; ops-tunable]

## Architecture

### State Machines

```mermaid
stateDiagram-v2
    direction LR
    state "Runtime (process)" as RT {
        [*] --> constructed
        constructed --> init
        init --> starting
        starting --> started
        started --> stopping
        stopping --> stopped
        stopped --> closing
        closing --> closed
    }
    note right of RT
        fatal boot error: exit non-zero
        BEFORE binding a socket
    end note

    state "Service / capability" as SVC {
        [*] --> registered
        registered --> s_init: init()
        s_init --> s_starting
        s_starting --> s_started: start()
        s_started --> s_draining: drain begins
        s_draining --> s_stopping
        s_stopping --> s_stopped: stop()
        s_stopping --> crashed: fatal error
    }

    state "Plugin (subset)" as PLG {
        [*] --> p_registered
        p_registered --> p_init
        p_init --> p_started
        p_started --> p_stopping
        p_stopping --> p_stopped
    }
```

### Boot Sequence (normative steps 1–7)

```mermaid
sequenceDiagram
    participant Sig as Signals
    participant RT as Runtime
    participant CFG as Config (C-A3/C-A4)
    participant LOG as Logger core + rings (R5)
    participant DI as Boot DI registry (waves)
    participant SVC as Services (waves)
    participant LST as Listeners

    Sig->>RT: process start
    RT->>CFG: (1) cascade + freeze (failure: exit 1 pre-socket)
    RT->>LOG: (2) logger core + per-core rings
    RT->>DI: (3) boot registry materialized into waves
    RT->>SVC: (4) init providers in the current wave
    RT->>SVC: (5) start this wave before repeating 4–5 for dependents. Roll back acquisitions on failure
    RT->>LST: (6) bind listeners
    RT->>RT: (7) state started; /readyz flips true
    Note over LST: no connection accepted before step 7 (ASGI equivalence)
```

### Shutdown Sequence (normative steps 1–8)

```mermaid
sequenceDiagram
    participant LST as Listeners
    participant REQ as Request drain
    participant SCH as Scheduler
    participant EXC as Task executor
    participant SVC as Services (reverse waves)
    participant ORM as ORM pools
    participant FLS as Logger/OTLP flush
    participant ADM as Admin UDS

    LST->>LST: (1) stop listeners, cron dispatch and task fetch (nothing accepts after this; /readyz flips not-ready — LBs stop routing first)
    REQ->>REQ: (2) drain within drain budget (Connection: close / GOAWAY; force-abort stragglers)
    Note over SCH,ORM: Start one services deadline for steps 3–6
    SCH->>SCH: (3) stop dispatching (in-flight finish or fall to lease semantics)
    EXC->>EXC: (4) stop fetch, finish in-flight with lease renewal, ack/flush
    SVC->>SVC: (5) services stop dependents-first, reverse wave order, services budget
    ORM->>ORM: (6) pools close
    FLS->>FLS: (7) logger/OTLP flush within flush budget
    ADM->>ADM: (8) admin socket closes
    Note over SVC: every budget expiry force-aborts + records a metric — never raises
```

## Components and Interfaces

### Dependency Waves (compile-time)

```mojo
# Service trait — lifecycle + metadata (R8a §3.7 sweet translation)
trait Service:
    def depends_on() -> List[StringLiteral]:
        # comptime; cycles = compile error; optional deps = two waves
    def init(mut self) -> Result[None, LifecycleError]:
        # idempotent; deps' started observable by wave order, not polling
    def start(mut self) -> Result[None, LifecycleError]
    def stop(mut self) -> Result[None, LifecycleError]:
        # dependents awaited first (lifecycle machinery enforces)
    def name(self) -> StringSpan
    def health(mut self) -> HealthReport:
        # admin metadata: name / version / provides / health()
```

Wave computation is a comptime topological sort over `depends_on`; a cycle fails the build naming the path. Optional dependencies compile as two waves (present → ordered normally; absent → skipped), never runtime waits. The resolved graph is dumped by `/status`. Status changes go through one update-status operation that emits the value as an event (Platformatic `updateStatus()` contract), which is what the admin surface and readiness aggregation consume.

### Graceful Shutdown Budgets

```mojo
struct GracefulShutdownBudgets:
    var drain_ms: UInt32      # requests; default 30_000 [est.]
    var services_ms: UInt32   # shared across steps 3–6, default 10_000 [est.]
    var flush_ms: UInt32      # observability flush; default 5_000 [est.]
```

For example, if scheduler and task drain together consume 7 s of a 10 s
`services` budget, all subsequent stop waves and pool closure share at most
3 s. Pass the same monotonic deadline down the dependency chain. On expiry,
cancel outstanding work and count the timeout. Escalate stuck workers to the
process supervisor without releasing resources still in use.

Request drain uses R4 Phase 3 on expiry. Flush drops and counts the remainder.
The shutdown path records each expiry without raising. See R8a §3.1 for the
reason to separate these budgets.

### Supervision

```mojo
struct SupervisionPolicy:
    var restart_on_error: RestartPolicy   # false | immediate | delay(ms); immediate < 10 ms
    var max_boot_attempts: UInt8          # 5 (Platformatic MAX_BOOTSTRAP_ATTEMPTS)
    var grace_period_ms: UInt32           # health gates idle until this elapses post-start
```

Semantics: a service `crashed` state rebuilds from `init` with saved config on all cores in wave order (whole-service restart — Seastar `sharded` simplicity accepted by design). In-flight requests during the window get 503 + `restart_window_503_total`. A poisoned core fails the process fast (R4 Red Track); k8s `restartPolicy` owns process restarts in V1. `EADDRINUSE`/`EACCES` at bind fails the boot with no restart. Health signals (ELU/heap/loop-delay) are parked with R8a T6 — restart budgets only in V1.

### Admin UDS Endpoints

| Endpoint | Semantics | Source rule |
|---|---|---|
| `/healthz` | liveness: process up ∧ all cores heartbeated within N ticks (counter check) | never consults services or readiness-only failures (Platformatic prom-server.js:33–40) |
| `/readyz` | readiness: state == `started` ∧ services ready ∧ custom checks (plugin-registered callbacks) | hysteresis-gated; never rate/queue-depth thresholds (restart-loop prevention) |
| `/status` | state machine dump + dependency graph + per-core heartbeats | R8a §3.3.5 / R6 X6 graph dump |
| `/metrics` | observability exposition | sweet-observability M7 |

Auth posture (R6 X7): V1 filesystem permissions on the socket; endpoint allowlist config; no hot mutations except `reload`. TCP listener + token auth is V2 (token auth becomes required when the surface leaves the UDS). k8s mapping: startupProbe = `/readyz` until first success; readinessProbe = `/readyz`; livenessProbe = `/healthz`; startup budget = `failureThreshold × periodSeconds`.

### Signals

| Signal | Path |
|---|---|
| SIGTERM / SIGINT | drain path (shutdown steps 1–8, budgets) |
| SIGHUP | reload: validate → invalid: keep serving + log (nginx rollback) / valid: full shutdown path then boot path in-process from a clean `stopping` state |
| SIGQUIT | fast abort with documented data-loss semantics: in-flight task leases lapse → durable-tier redelivery |

**Linux signal delivery.** Register a nonblocking **signalfd** with the Mojo reactor. The baseline reads it on epoll readiness. The optional direct io_uring backend submits a read. Both deliver the same ordered lifecycle events. The signal-block mask (`SIGTERM`, `SIGINT`, `SIGHUP`, `SIGQUIT`) is configured — blocked — **before worker threads start**, so every thread inherits the mask and only the signalfd consumes the signals. Rationale: in a thread-per-core runtime, default handlers running on arbitrary threads race the reactor and cannot safely touch per-core state; a signalfd turns signal delivery into an ordered reactor event the lifecycle state machine consumes deterministically. **Amended:** stress-test E7a / owner-ratified 2026-11-28.

## Data Models

### Service Status Model (status-with-events)

| Status | Meaning | Event |
|---|---|---|
| `''` | constructed, not initialized | — |
| `init` | `init()` running/complete | status event |
| `starting` | `start()` running | status event |
| `started` | serving; readiness candidate | status event |
| `draining` | shutdown begun; no new work accepted | status event |
| `stopping` | `stop()` running | status event |
| `stopped` | resources released | status event |
| `crashed` | fatal error; supervision decides | error event + metric |

### Ownership and Lifetimes

| Object | Owner | Freed when |
|---|---|---|
| Wave tables (comptime) | Process/static | Never |
| Service instances | Runtime supervision | Reverse-wave stop; per-instance stop then destroy (Seastar rule: never destroy a started `sharded` out of order) |
| Admin UDS socket | Runtime | Shutdown step 8 |
| Budget/supervision config | Frozen config page (C-A4) | Process lifetime (reload rebuilds) |
| Heartbeat counters | Per-core event loops | Process lifetime |

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — a formal statement bridging human-readable specifications and machine-verifiable correctness guarantees.* (House preamble.) The first four properties are lifted verbatim from R8a §3.1's property list.

### Property 1: Exactly One Terminal Outcome

*For any* request accepted before drain begins, the request completes within the `drain` budget or is explicitly aborted by the force-abort path with a recorded metric — every accepted request reaches one terminal outcome.

**Validates:** Requirements 4.1, 4.4, 5.1, 5.3

### Property 2: Dependents Awaited Before Resource Free

*For any* service `stop`, all dependents' stops complete before the service's own resources are freed (unit-tested against the wave ordering; R6 §D.5 property test P-L).

**Validates:** Requirements 4.3, 4.6

### Property 3: Bounded Restart Budget

*For any* sequence of boot failures, attempts are capped at `max_boot_attempts = 5` with the configured delay policy — no unbounded flapping.

**Validates:** Requirements 6.1, 6.2

### Property 4: Bounded Shutdown Under Wedge

*For any* wedged service or handler, shutdown completes in bounded time: each budget expires into the force-abort path with a metric, and the sequence reaches step 8.

**Validates:** Requirements 4.5, 5.2, 5.3

### Property 5: No Serving Before Started (ASGI equivalence)

*For any* boot, no connection is accepted before the runtime state is `started` (all start waves complete); any pre-`started` fatal error exits non-zero pre-socket.

**Validates:** Requirements 1.4, 3.2

### Property 6: Cycle Rejection at Compile Time

*For any* service graph containing a `depends_on` cycle, the build fails with the cycle path named; no runtime detection or tolerance exists (stricter than Platformatic's runtime wait, correct for a compiled system).

**Validates:** Requirements 2.2

### Property 7: Readiness Stability Under Hysteresis

*For any* readiness check sequence, flapping inputs do not produce rapid ready/not-ready oscillations beyond the hysteresis gate, and no rate/queue-depth signal participates in readiness.

**Validates:** Requirements 8.3, 8.4

## Implementation Sequencing (V1 scope slice — R6 §D.4; no separate tasks.md, not spike-gated)

1. Three-level state machine + comptime dependency waves + reverse-wave shutdown with the 3-budget struct
2. Signal handling: SIGTERM/SIGINT → drain; SIGHUP → reload; SIGQUIT → fast abort (documented task data-loss semantics) — delivered via signalfd registered with the reactor loop, signal mask blocked before worker threads start (E7a)
3. Admin UDS with `/healthz /readyz /status /metrics` (metrics per the observability spec)
4. Supervision struct: budgets present; auto-restart default `false` in V1 (crash = process exit); restart-on-error default on for the DB-pool service only
5. Service/plugin traits `init/start/stop` + `depends_on` + readiness callback (R8a §3.7 contract minus `build`/`inject`)

**Cut to V2:** TCP admin listener + k8s gRPC probes; live reload without exec; per-service auto-restart policies beyond the pool; health-signal-based adaptive behavior (Platformatic scaling windows — R8a T6).

## Non-Goals

1. **Multi-app runtime topology** — Watt's model exists to multiplex heterogeneous JS apps; sweet stays single-process multi-core (R8a R1 over-adoption guard)
2. **Runtime dependency waits / ITC status polling** — replaced by compile-time waves (Requirement 2.3)
3. **Middleware lifecycle** — middleware has no lifecycle (R8a §3.2 split; DR-13)
4. **Runtime request injection (`inject`)** — test harness calls handlers (Requirement 7.4; DR-14 territory)
5. **Subprocess builds** — compile-time pipeline (Requirement 7.5)
6. **Gateway meta surface** — V2 only with the reverse-proxy capability (DR-03/DR-28)
7. **Ambient globals** — no process-wide statics; per-core frozen context (R8a R2 ambient-context guard)
8. **In-place config mutation on reload** — rebuild via the boot path (Requirement 9.5; C-A5 no-hot-reload, MERGE-B)

## Evidence & Traceability

- **Primary sources:** `docs/research/08a-platformatic-runtime-data.md` §3.1 (skeleton: states, waves, shutdown ordering, budgets, restart semantics, property list), §3.7 (capability contract verbatim: `create/init/start/stop/build/close` + status-with-events + error semantics incl. `MAX_BOOTSTRAP_ATTEMPTS=5`, restart thresholds, `EADDRINUSE` no-restart, `exitOnUnhandledErrors`), §2 Family 1, §4 risks R1–R3, §5 open questions 2–3; `docs/research/06-runtime-services.md` §D.1–D.5 (adopted skeleton + integration: boot steps 1–7, shutdown steps 1–8, supervision defaults, health endpoints, reload, signals, risks, E7), §6 X6/X7.
- **Synthesis decisions:** DR-12 (5th package — R10 §8 T-3 resolution recorded: both sources drafted for a separate spec; the 5th package is the evidence-aligned default), DR-13/DR-14 (adjacent amendments — MERGE-B, referenced not applied), DR-03/DR-28 (non-goals/V2), R10 §6 Step 9, R10 §7 risk 13 adjacency.
- **Open question resolved during merge (recorded per tasking):** none structural. The one judgment call: R6 §D.3's plugin state subset (`registered→init→started→stopping→stopped`) omits `draining`, while services include it — kept as written (plugins never accept work, so a drain state is meaningless for them; consistent with the middleware/plugins split).
- **Cross-references:** sweet-tasks (drain step 4; SIGQUIT lease semantics), sweet-scheduler (drain step 3), sweet-observability (metrics endpoint; flush budget), sweet-memory (boot step 2 rings; frozen config page tier), the historical http-client-and-logger-enhancement package + sweet-api-framework S5 (drain phases referenced — MERGE-B), config amendments C-A3/C-A4/C-A5 (boot step 1, reload — MERGE-B).
- **Amended:** stress-test E7a / owner-ratified 2026-11-28 — Signals section now specifies the delivery mechanism: signalfd registered with the reactor loop (backend mapping updated by N1); no default handlers on arbitrary threads; signal block mask configured before worker threads start. Shutdown Sequence step 1 note amended per stress-test E7b (`/readyz` flips not-ready before draining).
