# Requirements Document: Sweet Lifecycle

## Introduction

This document specifies the application lifecycle for the sweet framework: a three-level supervision state machine (runtime/service/plugin) with explicit states and loud failures, compile-time dependency waves (cycle = compile error), dependents-first shutdown ordering, a three-budget graceful-shutdown struct (`drain | services | flush`), budgeted service supervision (`MAX_BOOTSTRAP_ATTEMPTS = 5`), the service/capability contract (`init/start/stop` + status-with-events), and the admin Unix-domain-socket health surface (`/healthz /readyz /status /metrics`) with k8s probe mapping. The lifecycle owns *order and budgets*; the request-drain mechanics belong to the transport specs (R4 S5) and are referenced, not restated.

The spec fills the gap left by master-spec Req 14 hooks + Req 23.6 drain (R8a §3.1). It is the evidence-aligned fifth new package (R10 §3.0 N5 / DR-12): both sources drafted for exactly this placement — R8a §3.1 is the adopted skeleton, R6 §D.3 adds boot/shutdown integration steps, supervision defaults, health endpoints, and timeouts. Master-spec Req 23 becomes a pointer at the amendment pass (MERGE-B).

**Source precedence:** `docs/research/08a-platformatic-runtime-data.md` §3.1 + §3.7 (R8a; states, waves, shutdown ordering, budgets, restart semantics, capability contract extract) and `docs/research/06-runtime-services.md` §D.3 + §D.4 (R6; integration: boot steps 1–7, shutdown steps 1–8, supervision, health, timeouts), approved for merge by R10 §3.0 item N5 / decision DR-12.

## Glossary

- **Runtime**: the process-level lifecycle owner (constructed → … → closed)
- **Service**: a long-lived capability with lifecycle states (DB pool, scheduler, task broker, logger core)
- **Plugin**: build-phase composition unit with the lifecycle subset (registered → init → started → stopping → stopped); middleware has no lifecycle (R8a §3.2 split)
- **Wave**: a topologically ordered group of services computed at compile time from `depends_on`
- **Dependents-First Shutdown**: each provider waits for its dependents to stop before releasing its resources (Platformatic `waitForDependentsStop` rule)
- **Entrypoint-First Rule**: nothing that accepts work stays accepting after shutdown begins
- **Graceful_Shutdown_Budgets**: config struct `{drain, services, flush}` with independent deadlines
- **MAX_BOOTSTRAP_ATTEMPTS**: Platformatic's boot-failure cap, adopted verbatim as 5
- **Liveness / Readiness**: k8s probe semantics — liveness failure kills the container; readiness failure withholds traffic only
- **Admin_UDS**: Unix-domain-socket management listener hosting `/healthz /readyz /status /metrics`
- **Status-With-Events**: service status changes emitted as events (Platformatic `updateStatus()` contract)
- **Force-Abort**: the bounded-timeout escalation path: signal cancellation, isolate the straggler, record a metric, never raise into the shutdown path

## Requirements

### Requirement 1: Three-Level State Machine

**User Story:** As a framework developer, I want explicit lifecycle states at runtime, service, and plugin levels, so that every component's health is observable and failures are loud instead of implicit.

**Source:** R8a §3.1 states; R6 §D.3 item 1.

#### Acceptance Criteria

1. THE runtime SHALL implement the state sequence `constructed → init → starting → started → stopping → stopped → closing → closed`
2. THE service level SHALL implement `registered → init → starting → started → draining → stopping → stopped | crashed`
3. THE plugin level SHALL implement the subset `registered → init → started → stopping → stopped` (middleware has no lifecycle)
4. WHEN a fatal boot error occurs, THE runtime SHALL exit non-zero BEFORE binding a socket
5. THE current state of every runtime/service SHALL be queryable via the admin `/status` endpoint
6. Destroying or stopping a service out of order (e.g., `stop` on a service whose dependents are still `started`) SHALL be a programming error rejected by the lifecycle machinery

### Requirement 2: Compile-Time Dependency Waves

**User Story:** As a framework developer, I want boot and shutdown order computed at compile time from `depends_on`, so that ordering errors are build errors and no runtime polling exists.

**Source:** R8a §3.1 startup ordering; R8a §5.3; R6 §D.3 item 2; R6 X6.

#### Acceptance Criteria

1. THE framework SHALL compute topological dependency waves at compile time from service `depends_on` declarations
2. WHEN a dependency cycle exists, THE build SHALL fail with a compile error naming the cycle path
3. A service's `init` SHALL observe its declared dependencies' `started` state by wave ordering — not by runtime status polling (waves make the ITC-status-polling phase unnecessary in a single process)
4. WHEN an optional dependency is declared, THE framework SHALL model it as two waves — never as a runtime wait (R8a §5.3)
5. THE resolved dependency graph SHALL be dumped by the admin `/status` endpoint (R6 X6 mitigation: compile-time graph dump)
6. `depends_on` SHALL be mandatory for service-shaped plugins (R6 X6 mitigation)

### Requirement 3: Boot Order

**User Story:** As an operator, I want a normative boot sequence, so that no connection is ever accepted before the application is genuinely ready.

**Source:** R6 §D.3 item 2; ASGI lifespan equivalence; R8a §3.1.

#### Acceptance Criteria

1. THE boot sequence SHALL be: (1) config cascade + freeze (failure exits 1 pre-socket) → (2) logger core + per-core rings → (3) boot DI registry materialized into waves → (4–5) for each wave run `init` then `start` before advancing to dependents, including job tables and task brokers → (6) bind listeners → (7) state `started`; `/readyz` flips true
2. THE runtime SHALL NOT accept a connection before all `start` waves complete (ASGI equivalence: the server must wait for lifespan-startup completion before processing connections)
3. WHEN a service fails `init` or `start` beyond the supervision budget, THE boot SHALL unwind successful acquisitions once in reverse dependency order, including partially started waves, then fail loudly per Requirement 6. Register release immediately after each acquisition

### Requirement 4: Shutdown Order (Dependents-First)

**User Story:** As an operator, I want a load-bearing shutdown sequence, so that nothing accepts work after shutdown begins and no service's resources are freed while a dependent still uses them.

**Source:** R6 §D.3 item 3; R8a §3.1 shutdown ordering + property list; R6 §D.5 risk 5.

#### Acceptance Criteria

1. THE shutdown sequence SHALL be: (1) stop listeners, cron admissions and new task fetches (R4 Phase 1) → (2) drain requests within the `drain` budget (R4 Phases 2/3) → (3) scheduler drains (jobs in flight finish or fall to lease semantics) → (4) task executor drains (stop fetch, finish in-flight with lease renewal, ack/flush) → (5) services `stop` dependents-first in reverse wave order within the `services` budget → (6) ORM pools close → (7) logger/OTLP flush within the `flush` budget → (8) admin socket closes
2. THE entrypoint-first rule SHALL hold: nothing that accepts work stays accepting after shutdown begins
3. THE framework SHALL guarantee that all dependents finish stopping before their provider releases resources
4. THE framework SHALL record one terminal outcome per accepted request, including disconnect and deadline abort
5. Shutdown SHALL complete in bounded time even with a wedged service: on budget expiry, THE framework SHALL cancel remaining work and record a metric. Never destroy a resource still in use. Escalate an uncooperative in-process worker to supervisor-managed process termination
6. Wave-computed stop ordering SHALL be unit-tested against the dependents-awaited rule (R6 §D.5 property test P-L)

### Requirement 5: Graceful Shutdown Budgets

**User Story:** As an operator, I want three independent shutdown budgets, so that request drain, service stop, and observability flush are tuned separately instead of conflated.

**Source:** R8a §3.1 timeouts (Platformatic conflation split); R6 §D.3 item 7.

#### Acceptance Criteria

1. THE framework SHALL define one `graceful_shutdown` config struct with separate budgets: `drain` (requests), `services` (one shared absolute deadline across all stop waves), `flush` (observability)
2. The defaults SHALL be 30 s / 10 s / 5 s [est. defaults; ops-tunable]
3. WHEN a budget expires, THE framework SHALL execute the force-abort path for that phase and record the event as a metric
4. Shutdown SHALL signal only after the server has stopped accepting connections and closed/aborted active connections per the drain phases (ASGI shutdown semantics)
5. WHEN deploying under an orchestrator (e.g., Kubernetes), THE documented operator rule SHALL be that the `drain + services + flush` budget sum SHALL be configured below the orchestrator's `terminationGracePeriodSeconds` for the workload, so the graceful path always completes before SIGKILL; the deployment documentation SHALL state this rule alongside the default budget sum **Amended:** stress-test E7b / owner-ratified 2026-11-28
6. WHEN shutdown Phase 1 begins (listeners stop), THE `/readyz` endpoint SHALL flip to not-ready immediately — before draining begins — so load balancers and orchestrators stop routing new traffic ahead of the drain (complements boot step 7's `/readyz`-flips-true rule) **Amended:** stress-test E7b / owner-ratified 2026-11-28

### Requirement 6: Supervision and Restart

**User Story:** As an operator, I want budgeted, explicit restart semantics per service, so that a failing service is restarted deliberately or fails loudly — never flapping.

**Source:** R8a §3.1 restart semantics; R8a §3.7 error semantics; R6 §D.3 item 5; R6 §D.4 item 4.

#### Acceptance Criteria

1. THE framework SHALL support per-service `restart_on_error: false | immediate | delay(ms)`, with immediate applied below the 10 ms threshold (Platformatic semantics)
2. THE boot-failure budget SHALL be `max_boot_attempts = 5` (Platformatic constant, adopted verbatim)
3. THE framework SHALL apply a `grace_period_ms` after start before health gates become active
4. WHEN a core crashes (poisoned worker), THE process SHALL fail fast (Erlang-style let-it-crash at process granularity; restart is the orchestrator's job via k8s restartPolicy in V1)
5. WHEN a service restarts, THE restart SHALL be whole-service on all cores in wave order (Seastar `sharded` model: rebuild from `init` with saved config; pools re-established)
6. WHEN in-flight requests overlap a service-restart window, THE framework SHALL fail them with 503 and count `restart_window_503_total`
7. WHEN `EADDRINUSE`/`EACCES` occurs at bind, THE framework SHALL fail the boot with no restart attempt (Platformatic rule)
8. Health-signal-driven adaptive behavior (ELU/heap/loop-delay scaling windows) SHALL be deferred (R8a T6); restart budgets only in V1

### Requirement 7: Service/Capability Contract

**User Story:** As a plugin author, I want one explicit service contract with status-with-events, so that long-lived resources compose predictably and the admin surface can introspect them.

**Source:** R8a §3.7 capability contract (verbatim extract) + sweet translation; R8a §3.2.

#### Acceptance Criteria

1. THE `Service` trait SHALL be: `init()` (idempotent, dependencies started by wave order), `start()` (begins serving), `stop()` (dependents awaited first), plus comptime `depends_on` and a name
2. THE status field SHALL be `'' | init | starting | started | stopping | stopped`, changed via an update-status operation that emits the new value as an event (Platformatic `updateStatus()` contract)
3. THE admin metadata SHALL be `name / version / provides / health()` for the admin surface
4. THE contract SHALL NOT include runtime request injection (`inject`) — the test harness calls handlers directly
5. THE contract SHALL NOT include subprocess builds — sweet's build pipeline is compile-time
6. THE plugin composition surface SHALL follow the middleware/plugins split (R8a §3.2, DR-13): plugins register routes/middleware/services at the build phase; a plugin's request-path behavior SHALL be fully described by the middleware it registered (compile-time auditable)
7. The gateway `getMeta()` surface SHALL NOT exist in V1 (revive only with the V2 reverse-proxy capability; DR-03/DR-28)

### Requirement 8: Health Endpoints and Probe Mapping

**User Story:** As an operator, I want liveness, readiness, status, and metrics on the admin UDS with correct k8s probe semantics, so that orchestration restarts happen for the right reasons.

**Source:** R6 §D.3 item 6; R6 §D.1 finding 4; R8a §3.6.3 readiness/liveness rule; R6 X7.

#### Acceptance Criteria

1. THE admin UDS SHALL serve `/healthz` (liveness), `/readyz` (readiness), `/status` (state machine + dependency graph dump + per-core heartbeats), and `/metrics` (observability spec)
2. `/healthz` SHALL report liveness as: process up AND all cores heartbeated within N ticks (cheap counter check); it SHALL NOT check services or readiness-only extension failures (Platformatic prom-server rule)
3. `/readyz` SHALL report readiness as: state == `started` AND all services report ready AND custom checks pass; plugins MAY register readiness callbacks via the capability surface
4. Readiness checks SHALL be hysteresis-gated; THE framework SHALL NOT wire readiness to request-rate or queue-depth thresholds (restart-loop prevention; R6 §D.5)
5. THE k8s mapping SHALL be documented: startupProbe = `/readyz` until first success; readinessProbe = `/readyz`; livenessProbe = `/healthz`; startup budget = `failureThreshold × periodSeconds`
6. Readiness callbacks SHALL be non-blocking (state reads only), enforced by trait shape (R6 §7 E7)
7. Admin-surface auth posture: V1 filesystem permissions on the UDS; endpoint allowlist configurable; no hot mutations except the documented `reload` (R6 X7)
8. The admin listener SHALL be a UDS in V1; a TCP admin listener is V2 (with the TCP move, token auth moves from V2-parked to required per X7)
9. `/readyz` with 20 services + custom checks SHALL target < 1 ms [design; R6 §7 E7]

### Requirement 9: Reload

**User Story:** As an operator, I want validate-then-apply reload semantics, so that a bad config never takes a serving process down.

**Source:** R6 §D.3 item 4; nginx rollback rule.

#### Acceptance Criteria

1. WHEN `SIGHUP` or an admin `reload` arrives, THE framework SHALL validate the new config first
2. WHEN the new config is invalid, THE framework SHALL keep serving and log the validation failure (nginx rollback rule)
3. WHEN the new config is valid, THE framework SHALL run the full shutdown path, then the boot path in-process (no in-place config mutation; the frozen config page is rebuilt)
4. Exec-restart for whole-binary swaps SHALL be a V2 variant
5. Reload SHALL reuse the boot path from a clean `stopping` state (R6 §D.5: no in-place re-init while arenas/pools are live)

### Requirement 10: Signal Handling

**User Story:** As an operator, I want documented semantics for SIGTERM, SIGHUP, and SIGQUIT, so that every kill path's data-loss behavior is known in advance.

**Source:** R6 §D.4 item 2; R6 §D.5 SIGQUIT escape.

#### Acceptance Criteria

1. WHEN `SIGTERM`/`SIGINT` arrives, THE framework SHALL run the drain path (Requirements 4–5)
2. WHEN `SIGHUP` arrives, THE framework SHALL run the reload path (Requirement 9)
3. WHEN `SIGQUIT` arrives, THE framework SHALL fast-abort with documented data-loss semantics: in-flight task leases lapse → redelivered by the durable tier

## Non-Functional Requirements

### Reliability

1. Shutdown SHALL complete in bounded time under all conditions, via force-abort escalation (Requirement 5.3)
2. Boot SHALL either reach `started` or exit non-zero pre-socket — no half-serving states
3. Service restart SHALL be bounded by `max_boot_attempts = 5` and the restart delay policy

### Performance

1. `/readyz` SHALL complete in < 1 ms at 20 services + custom checks [design target; R6 §7 E7]
2. `/healthz` SHALL be a cheap counter check (no service traversal) suitable for 1 s probe periods

### Compatibility

1. THE implementation SHALL compile with Mojo 1.2.0 stable under the ratified pin (constitution Principle I; DR-01): `def`, `(imm)/mut/var/out/deinit/ref`, `Pointer`, `StringSpan`, `alloc(Layout)`, `Array`, `length`
2. THE lifecycle SHALL integrate with the framework's signal model and the k8s probe contract (Requirement 8.5)

### Maintainability

1. The wave computation SHALL have a compile-time graph dump for diagnostics (`/status`)
2. Shutdown ordering SHALL have the standing property test (dependents-awaited; Requirement 4.6)
3. No spec-freeze spike gates this package (DI/spike gates SP-1/SP-2/SP-3 bind sweet-tasks, sweet-scheduler, and Req 15 — not the lifecycle states)

## Evidence & Traceability

- **Primary sources:** `docs/research/08a-platformatic-runtime-data.md` §3.1 (adopted skeleton: states, waves, shutdown ordering, budgets, restart semantics, property list) + §3.7 (capability contract verbatim extract and sweet translation) + §2 Family 1 (runtime.js/worker/controller evidence: `MAX_BOOTSTRAP_ATTEMPTS = 5`, restart thresholds, `waitForDependenciesStart`/`waitForDependentsStop`, entrypoint-first); `docs/research/06-runtime-services.md` §D.1–D.5 (state machine adoption, boot/shutdown step lists, supervision defaults, health endpoints, reload, risks) + §6 X6/X7 + §7 E7.
- **Synthesis decisions:** DR-12 (5th new package — the structural choice ratified by owner approval of the synthesis package; Req 23 pointer edit is MERGE-B), DR-13 (middleware/plugins split referenced by Requirement 7.6 — the Req 5/14 restructure itself is MERGE-B), DR-14 (DI rework referenced by boot step 3 — Req 15/Component 8 edits are MERGE-B), DR-03/DR-28 (gateway meta + reverse-proxy non-goals/V2), DR-29 (not lifecycle; noted to avoid scope pull), R10 §7 risk 13 cross-reference, R10 §6 Step 9 (lifecycle waves implemented post-broker).
- **Cross-references:** sweet-tasks (shutdown step 4 executor drain; lease semantics for SIGQUIT), sweet-scheduler (shutdown step 3), sweet-observability (`/metrics`; logger flush budget step 7), sweet-memory (per-core rings at boot step 2), config amendments C-A3/C-A4 (boot step 1 freeze — MERGE-B), transport S5 (drain phases referenced, not restated — MERGE-B).
- **Amended:** stress-test E7b / owner-ratified 2026-11-28 — added Requirement 5.5 (operator rule: `drain + services + flush` budget sum below the orchestrator's `terminationGracePeriodSeconds`) and Requirement 5.6 (`/readyz` flips to not-ready at shutdown Phase 1, before draining, so load balancers stop routing first). Signal delivery mechanism (signalfd via the reactor loop) is specified in design.md (stress-test E7a).
