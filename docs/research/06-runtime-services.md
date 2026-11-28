# R6 — Runtime Services: Task Queue, Scheduling, Config Engine, Lifecycle, Dependency Injection

**Research task:** R6 of the sweet research series (runtime services union-scope; absent or under-specified in current specs).
**Date:** 2026-11-28 (all external citations accessed this date).
**Inputs read:** `docs/rough_plan_blitz.md` (Layered Configuration Engine ~L224–280, boot sequence, retry/circuit-breaker plans, background-task finalization), `docs/rough_plan_server.md` (Functional Ports & Adapters DI, `@inject` reconciliation section, background-task patterns Q&A, single/multi-core finalization, plugin/hook design), master spec `.kiro/specs/sweet-api-framework/` (Req 14 plugin lifecycle, Req 15 DI, Req 17 ServerConfig, Req 20.7/20.8 background-task error recovery, Req 23 deployment, Req 24.5 queue-depth metric, Components 8–10, Models 1–2), `.kiro/specs/mojo-orm/design.md` (connection pool, HikariCP formula), `docs/todo.md` (items 5, 17, 27, 37), all `src/sweet/{tasks,cron,config,di,plugins,worker}/*.mojo` stubs (comment-only, verified 2026-11-28), `src/sweet/app.mojo` (comment-only).
**Sibling reports honored:** [R1 toolchain](01-mojo-toolchain-verification.md) (Mojo 1.2.0 spellings: `def`, `imm`/`mut`/`var`/`out`/`deinit`, `^` transfer, `Layout`-based `alloc`; comptime support confirmed), [R2 memory](02-memory-architecture.md) (block-list arena tiers; **allocation core == free core**; cross-core = owned transfer `^` or copy; INV-M3), [R3 ORM](03-orm-deep-dive.md) (A1/A2 fixes; native PG wire transport A5; fast pool checkout A8), [R4 transport](04-http-transport.md) (three-phase drain S5; completion slots; full-jitter retry budget A6), [R5 observability](05-observability.md) (INV-L1..L6 ring slots; per-core metric cells; coarse cached time; admin-scope metrics), [R8a Platformatic](08a-platformatic-runtime-data.md) (supervision state machine; dependency waves; capability contract; ITC envelope; typed-globals verdict; middleware-vs-plugins split — **its §3.1 lifecycle skeleton is adopted here with scheduling/task services integrated**).
**R8b note:** the sibling Platformatic perf-engineering study (kafka client, durable-workflows blog) is still running; broker/perf techniques flagged in §7 will be reconciled with R8b at synthesis. This report does not depend on R8b's conclusions.
**Flare status:** not adopted as a foundation (R7); used only as a design-study reference where noted.

Numbers are labeled **[measured]** (cited source's own data), **[est.]** (engineering estimate with basis), or **[design]** (property of the proposed design).

---

## Executive summary

| Service | Recommended V1 (opinionated) | Key evidence anchor |
|---|---|---|
| **A. Task queue** | Two-tier: (1) zero-alloc in-process `TaskIntent` ring + timing-wheel delayed execution (at-most-once, documented); (2) durable DB-backed queue over mojo-orm's Postgres pool (River model: transactional enqueue, lease/ack, retries+DLQ). `Broker` trait; Redis/NATS adapters = V2. No result backend. | River transactional enqueue; Celery `acks_late` + visibility-timeout caveats; Sidekiq "at least once, not exactly once"; gRPC length-prefix framing |
| **B. Scheduling** | Per-core hashed timing wheel (O(1) insert) as the shared timer substrate (serves B + retry backoff + connection timeouts); comptime-parsed cron + interval triggers; wall-clock cron with UTC default; misfire policy enum (fire-now/skip/coalesce) + `max_instances=1`; MemoryJobStore V1; DB JobStore + lease-based multi-node V2 | Varghese & Lauck SOSP'87; Kafka `TimingWheel.java` O(1)-vs-O(log n) comment; apscheduler misfire/grace/coalesce; ShedLock caveats |
| **C. Config engine** | Blitz's AOT-typed frozen struct kept; **layer order amended to CLI > OS env > .env > defaults** (evidence: pydantic-settings, Viper, k8s); merge exactly once at boot; fail-fast `exit(1)` with ROP diagnostics; mprotect'd read-only page (mechanism precedented by V8 read-only space; novel as a *config* pattern, low risk); no hot-reload V1 (drain+restart instead); `@secret` redaction wired to logger serializers | Viper precedence list; k8s "env vars not updated automatically"; nginx SIGHUP rollback; V8 `read-only-spaces.h` |
| **D. Lifecycle** | Adopt R8a §3.1 wholesale: three-level state machine, comptime dependency waves (cycle = compile error), dependents-first shutdown, budgeted restarts, three-budget `graceful_shutdown` struct; admin socket `/healthz` (liveness) + `/readyz` (readiness, k8s probe semantics); ASGI-lifespan-equivalent semantics without ASGI | Platformatic runtime.js state machine + MAX_BOOTSTRAP_ATTEMPTS=5; ASGI lifespan spec; Seastar `sharded::start/stop`; k8s probes doc |
| **E. DI** | Comptime-only on the request path: frozen per-core `RuntimeContext` composed in dependency waves; `@inject` = comptime codegen that fails the build on missing port (Wire/shaku evidence); singleton (per-core, boot-frozen), factory (init-phase), request-scoped (arena, no container); string-keyed `Dict[String, Any]` confined to the boot registry, drained after init | Wire codegen rationale; shaku `HasComponent` bounds; 08a §3.3; Spring constructor-injection lesson |

---

## A. Durable background task queue (Celery-like)

### A.1 Findings

**1. Delivery semantics: everyone is at-least-once, and every "exactly-once" is an illusion built on idempotency or dedup windows.**
- Celery's docs make the default explicit: a message is acked "just before it's executed, so that a task invocation that already started is never executed again" — early-ack trades task loss on worker crash for no duplicates. With `acks_late=True` the ack happens "after the task has been executed," so a mid-execution crash redelivers; hence the docs' standing demand: "Ideally task functions should be idempotent." Even with `acks_late`, the worker still acks when the child process executing the task is terminated by signal; `task_reject_on_worker_lost` is the opt-in that changes it (docs.celeryq.dev/en/stable/userguide/tasks.html, fetched 2026-11-28).
- Sidekiq's wiki is the bluntest primary source: "Just remember that Sidekiq will execute your job at least once, not exactly once. Even a job which has completed can be re-run." and "Sidekiq makes no exactly-once guarantee at all" (github.com/sidekiq/sidekiq/wiki/Best-Practices). Its args guidance — arguments "must be composed of simple JSON datatypes… Don't save state to Sidekiq, save simple identifiers" — is the serialization-discipline precedent for a small fixed-envelope payload.
- NATS JetStream implements at-least-once honestly: "A message is not done until the client says so," with `AckPolicy=explicit` as "the right default for work that must not be lost," four ack responses (`ack`/`nak`/`in-progress`/`term`), `AckWait` default 30 s ("the server treats it as a silent failure and redelivers"), `MaxDeliver` default -1, **no built-in DLQ** (drops observable via `$JS.EVENT.ADVISORY.CONSUMER.MAX_DELIVERIES.*` advisories), and *publish-side* exactly-once only via the `Nats-Msg-Id` deduplication window (docs.nats.io/learn/jetstream/acknowledgment, fetched 2026-11-28). This is the cleanest *interface* to copy: four explicit verbs, a lease timer, a redelivery cap, and an advisory stream instead of hidden magic.
- River (Go, Postgres/SQLite-backed) is the strongest evidence for the "single binary, DB-as-broker" trend: "River encourages using the same database for application data and the job queue… By enqueueing jobs transactionally along with other database changes, whole classes of distributed systems problems are avoided"; jobs "are guaranteed to be enqueued if their transaction commits, are removed if their transaction rolls back, and aren't visible for work until commit." Feature map: unique jobs "by args, period, queue, and state," periodic/cron jobs, batch insertion using "Postgres COPY FROM," transactional job completion, graceful shutdown via context cancellation (github.com/riverqueue/river README, fetched 2026-11-28).
- Temporal is the durable-execution ceiling and the weight lesson: "The Temporal Server consists of four independently scalable services" (Frontend — stateless gateway doing "rate limiting, authorizing, validating, and routing"; History — "responsible for persisting Workflow Execution state to the Event History" with a **fixed** shard count "cannot be changed", sizing guidance "1 History Service process for every 500 History Shards"; Matching — "hosting user-facing Task Queues for Task dispatching"; Worker service — internal background processing), plus a required persistence datastore and Ringpop membership (docs.temporal.io/temporal-service/temporal-server, fetched 2026-11-28). For a batteries-included web framework, shipping a four-service cluster + database + SDK plumbing inside V1 would triple the operational surface for a feature most sweet users need at Celery granularity. **Verdict: durable *execution* (replayable event histories, timers-as-features) is out of scope indefinitely for `sweet.tasks`; durable *queueing* is in scope.** Record Temporal as the V3+ study item for long-running sagas, noting its own docs' operational weight as the reason.

**2. Broker reality check (why sweet should not hard-couple to Redis).** Celery's Redis transport documents the cost of emulating queue semantics on a system without native acks: the default **visibility timeout is 1 hour**; "If a task isn't acknowledged within the Visibility Timeout the task will be redelivered to another worker and executed," and for ETA/countdown tasks that outlive the window, "it will be executed again, and again in a loop." The transport emulates acks by moving messages to an `unacked` hash with a periodic sweep, and consumption uses blocking `BRPOP` (docs.celeryq.dev/en/stable/getting-started/backends-and-brokers/redis.html). Priorities on Redis are also emulation: "Redis itself has no notion of priorities," implemented by "creating n lists for each queue" (10 levels "consolidated into 4"), and the docs concede it "may be approximate at best" (docs.celeryq.dev/en/stable/userguide/routing.html). These two caveats are the strongest published evidence that the *lease/ack model* is the product, not the broker: whatever broker sits behind the trait must provide lease-redelivery, and the lease-vs-ETA interaction must be documented (Celery's is a known pitfall class we should not clone).

**3. Rate limits and prefetch: per-worker means per-worker.** Celery: `rate_limit` is "a *per worker instance* rate limit, and not a global rate limit"; a 5.7-era warning adds that rate-limited tasks still occupy prefetch slots, so bursts can starve even non-rate-limited tasks; route them to dedicated workers. Prefetch ordering also distorts priorities; docs suggest `worker_prefetch_multiplier = 1` (same routing page + tasks page). Sweet design implication: the queue *layer* must own fairness (per-queue, per-task-name concurrency caps), not the executor.

**4. Retries, backoff, and the dead set.**
- Celery: `retry_backoff` exponential doubling (1 s, 2 s, 4 s…), `retry_backoff_max` default **600 s**, `retry_jitter` **default True** ("the actual delay value will be a random number between zero and that maximum"), `max_retries` default 3 (tasks page).
- Sidekiq: retries use `(retry_count ** 4) + 15 + (rand(10) * (retry_count + 1))` — "It will perform 25 retries over approximately 20 days"; after exhaustion the job moves to the **Dead set**, "limited by default to 10,000 jobs or 6 months so it doesn't grow infinitely," with class-level `sidekiq_retries_exhausted` hooks and global `config.death_handlers` ("email yourself, send a Slack message, etc."), and Web UI inspection; `sidekiq_retry_in` can return `:kill`/`:discard` (wiki/Error-Handling).
- Full jitter (not Celery's "random between 0 and max" only-on-demand, not sweet `retry.mojo`'s deterministic pseudo-jitter — R4 A6) is the right default; R4 already carries the AWS evidence ("The no-jitter exponential backoff approach is the clear loser", aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter).
- DLQ design: Sidekiq's DeadSet (bounded size + bounded retention + death notification hooks + manual replay) is the most operationally mature pattern; JetStream's advisory-based observability is the most honest minimal one. Adopt the Sidekiq shape: `dead` state, `max_dead` + `dead_retention`, `on_dead` handler list, replay API.

**5. Poison pills and time limits.** Celery enforces limits by killing the child process: soft limit raises `SoftTimeLimitExceeded`; "a time limit event will actually kill the process by force so only use them to detect cases where you haven't used manual timeouts yet" (tasks page). Sweet has no child-process model — a cooperative handler cannot be force-killed from the scheduler. Honest design: tasks run with a **cooperative deadline** (handler checks a deadline token between steps; ROP-wrapped APIs return `Err(TaskError::DeadlineExceeded)`), plus a **lease-expiry safety net**: when the lease lapses the task is redelivered *whether or not the stuck handler eventually completes*, which converts "stuck forever" into "duplicate work," pushing the real fix to idempotency + handler-level timeouts (R4 F4's deadline ladder). Document this asymmetry vs Celery explicitly — it is the single biggest semantic difference users migrating from Python will feel.

**6. Serialization: length-prefixed binary envelope.** The owner prefers fixed/length-prefixed binary; the wire precedent is gRPC's: `Length-Prefixed-Message → Compressed-Flag (1 byte) Message-Length (4 bytes, big endian) Message`, with "DATA frame boundaries have no relation to Length-Prefixed-Message boundaries" (github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md, fetched 2026-11-28). R8a's ITC envelope (T1: `{type, version, reqId, name, data}` with reqId built from "per-process random prefix + counter" to avoid per-message allocation) supplies the versioning discipline. Sweet envelope: `[magic u16][version u16][flags u16][name-hash u32][task-id u64][correlation u64][attempt u16][lease-ms u64][payload-len u32]` + payload `Span[UInt8]` — fixed 36-byte header, payload length-prefixed, version-tagged for rolling upgrades. Payload discipline follows Sidekiq's rule (identifiers, not object graphs): scalars and `Span`s copied into arena/pool memory; no embedded pointers (INV-M3).

**7. Worker isolation and drain.** Celery/Sidekiq both ship the worker as a *separate process fleet*; rough_plan_server already fixed sweet's shape ("Sweet itself does not execute the background tasks… `Sweet-Worker` processes pull from the broker") with the in-process local deque for single-core. R4 S5's three-phase drain extends to task workers: stop fetching → finish in-flight tasks with lease renewal → ack/flush → exit within budget. Idle-core local execution (the "dynamic work stealing" idea) stays **V2+**: it couples queue fate to HTTP-core fate and breaks the process-isolation story that makes Celery-class ops predictable (rough_plan_blitz's own final answer adopted the separation).

**8. Result backends: don't build one in V1.** The ecosystem's own advice is to avoid results: Celery exposes `task_ignore_result` as a first-class control, and the two best-practice corpora (Celery FAQ guidance, Sidekiq "save simple identifiers") push state into the database instead. V1: task *state* rows (`queued → running → done | failed | dead`) readable via the DB queue itself; a promise-style result backend is V2+ behind a trait.

### A.2 Comparison table

| System | Backing store | Ack model | Duplicate behavior | Retry policy | Dead-letter | Priority | Cite |
|---|---|---|---|---|---|---|---|
| **Celery + Redis** | Redis lists + `unacked` hash | Early-ack default; `acks_late` post-exec; `task_reject_on_worker_lost` opt-in | Visibility timeout (default 1 h) redelivers; ETA tasks can loop | `retry_backoff` exp, cap 600 s, jitter default on; `max_retries` 3 | Custom (no built-in; user routes failures) | Redis: n-lists emulation, "approximate at best" | docs.celeryq.dev tasks / redis broker / routing |
| **Celery + RabbitMQ** | AMQP queues | Consumer acks; quorum-queue redelivery | Same idempotency burden | same | RabbitMQ DLX (config) | Native `x-max-priority` "broker ordering rather than a strict guarantee" | docs.celeryq.dev routing |
| **Sidekiq** | Redis | Open-source: fetch-and-forget (crash loses in-flight); Pro `super_fetch` reliable | "at least once, not exactly once… makes no exactly-once guarantee" | 25 retries / ~20 days, `(n**4)+15+rand(10)*(n+1)` | Dead set: 10k jobs / 6 months, death handlers, UI replay | Queue-weight + concurrency caps (no per-job priority in OSS) | sidekiq wiki Best-Practices / Error-Handling |
| **River** | Postgres (or SQLite) | Transactional enqueue; lease-style ack on completion; "transactional job completion" | At-least-once; unique-jobs table for dedup opt-in | "automatic retries" with per-queue policy (docs) | Failed-branch state + requeue API | Multiple queues "for isolation" | github.com/riverqueue/river README |
| **NATS JetStream** | NATS cluster (Raft streams) | `AckPolicy=explicit`; ack/nak/term/in-progress; `AckWait` 30 s default | Redeliver until acked; publish dedup via `Nats-Msg-Id` window | Delivery attempts + backoff via consumer config | No built-in DLQ; `MaxDeliver` drops emit advisories | Consumer priority groups (V2.10+ feature; not core) | docs.nats.io/learn/jetstream/acknowledgment |
| **Temporal** | Dedicated cluster + DB | Durable execution: activity heartbeats + event history | Replay-safe by design; activity retries explicit | Per-activity retry policy | Retry-then-fail workflow semantics | Task-queue routing by build-ID/task-type | docs.temporal.io/temporal-service/temporal-server |
| **sweet V1 (proposed)** | In-proc ring (at-most-once) + Postgres queue via mojo-orm | Local: fire-and-forget. DB: lease + explicit ack post-exec; lease renew for long tasks | At-least-once documented; `idempotency_key` unique index opt-in | Exp + full jitter, cap 600 s, `max_attempts` default 5 | `dead` state, `max_dead`/`retention`, `on_dead` hooks, replay | Queue names + per-name concurrency; priorities V2 | this report §A.3 |

### A.3 Merge-ready spec draft

**Proposed placement:** new spec directory `.kiro/specs/sweet-tasks/{requirements.md,design.md}` (sibling to sweet-lifecycle); master spec Component 9 (design.md:474–535) is superseded by reference — keep Component 9 as a pointer; Req 20.7 ("background task fails → retry with exponential backoff") is absorbed. Cross-core channel = R8a T1 envelope protocol; memory law = R2 INV-M3.

```mojo
# --- Envelope (fixed-layout, length-prefixed; gRPC PROTOCOL-HTTP2 precedent) ---
@register_passable
struct TaskHeader:
    var magic: UInt16          # 'SW' — broker/interop guard
    var version: UInt16        # envelope version (R8a T1 discipline)
    var flags: UInt16          # bit 0: durable; bit 1: idempotent-keyed
    var name_hash: UInt32      # fnv1a64(task_name) low 32 — dispatch key
    var task_id: UInt64        # monotonic per-producer + boot nonce
    var correlation: UInt64    # request trace correlation (R5 TraceContext id)
    var attempt: UInt16
    var lease_ms: UInt64
    var payload_len: UInt32    # length prefix; payload follows as Span[UInt8]

# --- Producer side: zero-alloc intent ring on the request core ---
struct TaskIntent:          # 16 bytes; owned copy into SPSC slot (R2 law)
    var name_hash: UInt32
    var task_id: UInt64
    var payload_off: UInt32   # offset into the request arena's payload block
    var payload_len: UInt32

# --- Broker trait (V1 impls: MemoryBroker, PostgresBroker) ---
trait Broker:
    fn enqueue(inout self, header: TaskHeader, payload: Span[UInt8]) -> Result[None, TaskError]
    fn fetch(inout self, batch: Int) -> Result[Array[Lease], TaskError]      # lease = header + lease deadline
    fn ack(inout self, task_id: UInt64) -> Result[None, TaskError]
    fn fail(inout self, task_id: UInt64, backoff_ms: UInt64) -> Result[None, TaskError]
```

Requirements sketch (SHALL statements, kiro style):

1. **Delivery.** THE DB queue SHALL provide at-least-once execution with explicit post-execution ack; WHEN a lease expires without ack, THE broker SHALL redeliver; THE docs SHALL state that a task which completed but did not ack before lease expiry will run again. THE in-process ring SHALL be documented at-most-once (lost on process exit) and SHALL carry `flags.durable = 0` in its envelope.
2. **Transactional enqueue (PostgresBroker).** WHEN `enqueue` is called inside a DB session, THE broker SHALL insert the task row in the caller's transaction (River semantics: visible only on commit, removed on rollback). WHEN called outside a session, the producer SHALL batch via the per-core intent ring, and a **flusher** SHALL commit batches (COPY FROM for batches > 8 [design, River batch-insertion precedent]) — the durability window between intent and commit SHALL be a published metric (`enqueue_commit_lag_ms`) and an explicit `enqueue_sync()` SHALL wait on a completion slot for commit confirmation.
3. **Idempotency.** THE queue SHALL support an optional `idempotency_key` column with a unique partial index (state not in `done`); conflicting insert SHALL return `Ok(duplicate)` with the existing task id (publish-side dedup, JetStream `Nats-Msg-Id` precedent).
4. **Retries.** THE default retry policy SHALL be `max_attempts = 5`, exponential backoff with **full jitter** (R4 A6), base 1 s, cap 600 s (Celery `retry_backoff_max` default); per-task overrides via the comptime task table.
5. **Dead letter.** WHEN attempts are exhausted, THE task SHALL move to `dead` state with `max_dead = 10_000` and `dead_retention = 6 months` defaults (Sidekiq DeadSet); THE framework SHALL invoke registered `on_dead` handlers (Sidekiq `death_handlers` precedent) and SHALL expose replay + inspect APIs on the admin socket.
6. **Deadline.** Every task SHALL declare `soft_deadline_ms` (cooperative check token) and `lease_ms` (default 30 min for DB queue); WHEN a handler misses its soft deadline, THE executor SHALL return `Err(TaskError::DeadlineExceeded)` on the next check point; WHEN the lease lapses, redelivery occurs regardless of handler state. THE docs SHALL document the no-force-kill asymmetry vs Celery's process-kill model.
7. **Worker mode.** THE CLI SHALL provide `sweet worker` (separate process, dedicated cores, drains per R4 S5 phases: stop-fetch → finish in-flight with lease renew → ack/flush → exit); in-process execution SHALL be opt-in (`tasks.mode = "inline" | "worker"`, default `"worker"` when a durable broker is configured).
8. **Fairness.** THE executor SHALL enforce per-task-name concurrency caps (apscheduler `max_instances` analog) so one task type cannot starve the pool (Celery prefetch-starvation caveat).
9. **Observability.** THE queue SHALL expose queue depth, lease-expired count, dead count, enqueue→commit lag, per-core executor utilization (Req 24.5 + R5 per-core cells).
10. **No result backend in V1.** Result retrieval SHALL be by task-state query; a promise-style backend is V2 behind a `ResultBackend` trait.

### A.4 V1 scope slice

1. `TaskHeader`/`TaskIntent` envelope + per-core intent ring + flusher (owned-transfer, R2/R8a).
2. `PostgresBroker` on mojo-orm pool (transactional enqueue, `FOR UPDATE SKIP LOCKED` batch fetch, lease/ack/fail, dead set).
3. Inline executor (single-core: event-loop flush phase; multi-core: one task core) + `sweet worker` process mode with drain.
4. Retry policy + full jitter + dead set + `on_dead` hooks.
5. Metrics + admin-socket inspection (list/replay dead).
**Cut to V2:** Redis/NATS broker adapters; priorities; result backend; cross-node worker leases beyond the DB row lock; WAL fallback for broker-outage buffering (rough_plan_server's mmap WAL idea — keep as documented V2 item; R8b's durable-workflows findings may refine it).

### A.5 Risks

| Risk | Sev | Mitigation |
|---|---|---|
| Durability window: tasks accepted into the intent ring are lost on crash before the flusher commits (unlike Celery where `enqueue` is a blocking round-trip) | High | Publish `enqueue_commit_lag` metric; `enqueue_sync()` opt-in; document at-most-once window in getting-started; E5 experiment quantifies it |
| PG queue throughput vs Redis: polling + row locks cost more than `LPUSH/BRPOP` [est. 10× slower per-op] | Med | Batch `SKIP LOCKED` fetches; COPY FROM inserts; E2 experiment gate (≥2k durable tasks/s/core [est. target]); Redis adapter is the V2 escape hatch |
| Stuck handler cannot be force-killed (no child-process model) | Med | Cooperative deadline + lease-lapse redelivery; handler guidance: every loop checks the token; document asymmetry |
| Duplicate execution on lease lapse burns non-idempotent side effects | High | Idempotency-key unique index; docs make idempotency a first-class requirement (Celery/Sidekiq wording) |
| comptime task-table + fn-pointer registry feasibility in Mojo 1.2 | Med | E3 spike first; fallback: boot-time registration (same as plugins) |
| R8b synthesis may shift broker/perf techniques (kafka client, durable workflows) | Low | Flagged; §7 open question |

---

## B. Cron / periodic scheduling

### B.1 Findings

**1. The timer substrate: hashed/hierarchical timing wheels win on churn; heaps win on simplicity.**
- Primary paper: **George Varghese and Tony Lauck, "Hashed and Hierarchical Timing Wheels: Data Structures for the Implementation of a Timer Facility," Proc. 11th ACM Symposium on Operating Systems Principles (SOSP '87), Nov. 1987, pp. 25–38; reprint in IEEE/ACM Transactions on Networking 4(6), Dec. 1996.** It establishes O(1) start/stop-timer for hashed wheels and O(1) insert with hierarchical resolution handling, versus O(log n) for priority-queue timers.
- Kafka's implementation is the production proof at web scale, and its own header comment is the citation we need (server-common/src/main/java/org/apache/kafka/server/util/timer/TimingWheel.java @ tag 3.9.0, fetched via GitHub API): "A timing wheel has O(1) cost for insert/delete (start-timer/stop-timer) whereas priority queue based timers, such as java.util.concurrent.DelayQueue and java.util.Timer, have O(log n) insert/delete cost… At each level overflows are delegated to the wheel in one level higher. When the wheel in the higher level ticks, it reinsert[s] timer tasks to the lower level. An overflow wheel can be created on-demand… The insert (start-timer) cost is O(m) where m is the number of wheels." Kafka's `SystemTimer` default: `tickMs = 1`, `wheelSize = 20` (`SystemTimer.java:44-45`), buckets driven through a `DelayQueue`, with the explicit concurrency note: "This class is not thread-safe. There should not be any add calls while advanceClock is executing" — on sweet's thread-per-core model each core owns its wheel, so this constraint is free.
- Heap model evidence: Go's runtime stores timers in per-P heaps (`timerHeaped` state in src/runtime/time.go, golang/go, fetched 2026-11-28) — i.e., the standard-library-grade alternative is a heap **sharded per core**, which is exactly the sweet-shaped compromise. Trade-off: wheel = O(1) insert, tick-quantized expiry (deadline fuzziness = tick size); heap = exact deadlines, O(log n) insert. Seastar ships both (`timer-set` uses a cascade timer wheel; `lowres_clock`-based timers at 10 ms granularity, per R5's citation of seastar timer.hh) — the production thread-per-core precedent that a coarse wheel suffices for timeouts and background scheduling.
- **Decision [design]:** one per-core hashed timing wheel (tick 1 ms, 2048 buckets, hierarchical overflow wheels on demand) as sweet's shared timer substrate, serving: cron/interval dispatch, task-retry backoff parking, connection/socket timeouts (R4's Idle Timeout Wheel intent), SSE keep-alives (R4), and rate-limiter token refills. The rough_plan_blitz "Min-Heap Timer Queue" sketch is superseded: heaps remain the fallback for far-future one-shots (large `delay_ms`), which the overflow wheel handles anyway. E1 experiment quantifies insert/pop cost at 10^6 timers.

**2. Cron semantics: wall clock, timezone, and DST are documented reality, not edge cases.**
- APScheduler's CronTrigger docs: "The cron trigger works with the so-called 'wall clock' time… schedules falling in skipped or repeated periods may execute more often or less often than expected. **This is not a bug.**" Mitigations offered: "use a DST-free timezone 'e.g. UTC', or avoid the DST-switch times" (apscheduler.readthedocs.io/en/3.x/modules/triggers/cron.html). Also the interoperability trap: "Due to a historical mistake, there is a mismatch between weekday numbers, as APScheduler treats 0 as Monday while the original crontab treats it as Sunday" (userguide.html) — sweet must pick one and document it; pick Vixie-cron numbering (0 = Sunday) since `0 0 * * 0` muscle memory comes from `crontab(5)`.
- Quartz gives the misfire-policy vocabulary: `MISFIRE_INSTRUCTION_FIRE_NOW`, `MISFIRE_INSTRUCTION_DO_NOTHING`, `MISFIRE_INSTRUCTION_IGNORE_MISFIRE_POLICY`, with `MISFIRE_INSTRUCTION_SMART_POLICY` as "the default for all trigger types," which CronTrigger interprets as FIRE_NOW (quartz-scheduler.org/documentation/quartz-2.3.0/tutorials/tutorial-lesson-06.html).
- APScheduler's operational knobs: `misfire_grace_time` (run if the missed time is within grace; else skip), `coalesce` ("roll[s] all these missed executions into one"), `max_instances` — "By default, only one instance of each job is allowed to be run at the same time," and an overrun run "is considered a misfire" (userguide.html). These three knobs are the de-facto API surface the industry copied; sweet's spec should mirror them (names may differ, semantics should not).
- Interval triggers are duration-based (monotonic) — immune to DST; cron triggers are wall-clock — DST-exposed. Sweet must schedule *waits* on the monotonic clock and compute *next fire* on the wall clock, re-reading the wall clock every dispatch (never extrapolating intervals across DST boundaries).

**3. Multi-instance coordination: leases, not distributed locks dressed up as one.**
- ShedLock's README states the honest contract: "ShedLock makes sure that your scheduled tasks are executed at most once at the same time… If the JVM crashes before the task finishes, lockAtMostFor attribute comes to play. The lock is always released after lockAtMostFor… You have to set lockAtMostFor to a value which is much longer than normal execution time," and warns: "If the task runs longer than lockAtMostFor the resulting behavior may be unpredictable (more than one process will effectively hold the lock)"; "If the clock difference between two nodes is more than lockAtLeastFor… the task can be executed more than once"; "execution on other nodes does not wait, it is simply skipped"; and "ShedLock is not and will never be full-fledged scheduler, it's just a lock" (github.com/lukas-krecan/ShedLock, fetched 2026-11-28). Its JDBC provider is a `shedlock(name, lock_until, locked_at, locked_by)` table.
- Translation for sweet: multi-node cron = one row per job with `next_fire` + `owner` + `lease_until`, claimed via `UPDATE … WHERE lease_until < now()`; duplicates possible on clock skew and lease overrun — the same at-least-once contract as A. This is why B rides on A's durability model when clustered (cron fires enqueue durable tasks; execution honors A's semantics). rough_plan_blitz's Redlock-via-Lua idea is the V2+ external-store variant; the DB lease keeps V1 inside the batteries-included boundary.

**4. Misfires when the scheduler itself is down:** persistent JobStore (DB) + catch-up policy on boot: enumerate missed fires since `last_completed`, apply policy (`fire_now` | `skip` | `coalesce`), never replay unbounded loops (Quartz's SMART_POLICY default = FIRE_NOW; cap catch-up at one execution per job [design]).

### B.2 Comparison table

| System | Timer substrate | Trigger model | Missed-fire policy | Concurrency guard | Multi-node | Cite |
|---|---|---|---|---|---|---|
| **Kafka** | Hierarchical timing wheel (tick 1 ms, wheelSize 20, on-demand overflow) | — (internal delay ops) | — | — | — | TimingWheel.java/SystemTimer.java @ 3.9.0 |
| **Go runtime** | Per-P timer heaps | `time.AfterFunc`/`Tickers` | — | — | — | src/runtime/time.go (`timerHeaped`) |
| **APScheduler 3.x** | Per-scheduler loop; JobStores | date / interval / cron (+combining) | `misfire_grace_time` + `coalesce` | `max_instances` (default 1) | None in OSS (external lock needed) | apscheduler.readthedocs.io 3.x |
| **Quartz** | Clustered JDBC row locks | SimpleTrigger / CronTrigger | `MISFIRE_INSTRUCTION_*`, SMART_POLICY default | `@DisallowConcurrentExecution` | Built-in cluster (row-lock based) | quartz-scheduler.org tutorial 6 |
| **ShedLock** | n/a (lock only) | delegates to host scheduler | skip if lock taken | "at most once at the same time" | JDBC/Redis/etc lease, `lock_until` | github.com/lukas-krecan/ShedLock |
| **Platformatic runtime** | libuv timers | cron → HTTP calls with maxRetries (`lib/scheduler.js`) | retry budget per fire | — | per-worker | R8a §1 mapping table |
| **sweet V1 (proposed)** | Per-core hashed wheel (tick 1 ms, 2048 buckets) + overflow wheels | comptime cron + interval + one-shot | policy enum `fire_now/skip/coalesce` + `grace_ms`; boot catch-up capped | `max_instances=1` per job | None V1 (single node); DB lease V2 riding A's PG | this report §B.3 |

### B.3 Merge-ready spec draft

**Proposed placement:** new spec directory `.kiro/specs/sweet-scheduler/{requirements.md,design.md}`; master Component 10 (design.md:537–598) superseded by reference. The timing wheel itself is **runtime infrastructure** and belongs in the lifecycle/runtime spec (D §3) so tasks/retry/transport all consume one substrate.

```mojo
# --- Timer substrate (per-core; R2 law: core-local, no locks) ---
struct TimerWheel:                     # hashed wheel, Varghese-Lauck / Kafka shape
    var tick_ms: UInt32                # default 1
    var buckets: Array[TimerList]      # wheelSize default 2048
    var overflow: ?*TimerWheel         # created on demand, resolution *= wheelSize
    var cursor_ms: UInt64              # monotonic ms, rounded to tick

# --- Triggers (comptime-parsed where literal; blitz AOT-cron idea) ---
struct CronExpr:                       # Vixie numbering: 0=Sunday (documented!)
    var minute: Bitset64; var hour: Bitset24; var dom: Bitset31
    var month: Bitset12; var dow: Bitset7
    var tz: TzId                       # UTC default; IANA id opt-in
    fn next_fire(self, after_wall_ms: Int64, tz: Tz) -> ?Int64

# --- Job record ---
struct Job:
    var name: StringSpan
    var trigger: Trigger               # cron | interval_ms | once_ms
    var handler: *const fn(mut JobCtx) -> Result[None, TaskError]
    var policy: MisfirePolicy          # fire_now | skip | coalesce (grace_ms)
    var max_instances: UInt8           # default 1
    var jitter_ms: UInt32              # interval jobs; full jitter for herd control
```

Requirements sketch:

1. **Substrate.** THE scheduler SHALL dispatch all timers through the per-core hashed timing wheel; WHEN a deadline exceeds the wheel's span, an overflow wheel SHALL be created on demand (Kafka semantics). THE wheel SHALL be core-local; cross-core dispatch SHALL enqueue a durable task via A's broker, never share wheel state.
2. **Triggers.** THE scheduler SHALL support `cron`, `interval`, and one-shot triggers; cron expressions SHALL be parsed at comptime when written as string literals (blitz AOT-cron) and at boot otherwise. Cron numbering SHALL follow `crontab(5)` (0=Sunday) with the divergence from APScheduler 3.x documented.
3. **Clocks.** Scheduling *waits* SHALL use the monotonic clock (per-core coarse cache per R5); cron *next-fire computation* SHALL use wall-clock time in the job's timezone; THE scheduler SHALL NOT extrapolate cron intervals across DST boundaries (recompute `next_fire` after each run).
4. **DST policy.** Jobs scheduled into a nonexistent local time (spring-forward gap) SHALL NOT fire that day (documented, apscheduler "not a bug" precedent); jobs in repeated local time (fall-back) SHALL fire once (first occurrence). Default timezone: UTC.
5. **Misfire.** THE scheduler SHALL implement `fire_now`, `skip`, and `coalesce` policies with `grace_ms`; on boot after downtime, each missed fire SHALL be evaluated once (never unbounded catch-up); the default SHALL be `fire_now` with `grace_ms = 60_000` (Quartz SMART_POLICY ≈ FIRE_NOW).
6. **Concurrency.** WHEN a job's previous run is in flight, a due run SHALL be treated as a misfire under `max_instances=1` default (apscheduler semantics); per-job override SHALL be validated at boot.
7. **Jitter.** Interval jobs with > 100 instances SHALL apply full jitter to interval placement to prevent synchronized herds (A.1.4 evidence).
8. **Multi-node (V2).** WHEN >1 node registers jobs, THE DB JobStore SHALL claim each fire via `UPDATE jobs SET owner=?, lease_until=? WHERE name=? AND (lease_until < now OR owner=?)` (ShedLock `lock_until` model); duplicate-execution risk on clock skew SHALL be documented verbatim-grade.
9. **Persistence.** V1 MemoryJobStore: the job table is code (comptime/boot registration), so restart is recovery by re-registration — no persistence needed (Platformatic's cron scheduler is likewise runtime-defined; R8a mapping). DB JobStore + catch-up is V2 with A's PG.
10. **Metrics.** fires_total, misfires_total{policy}, overrun_total, wheel_depth per core, catch-up count — per-core cells (R5).

### B.4 V1 scope slice

1. TimerWheel (per-core, hierarchical overflow) as runtime substrate.
2. comptime cron parser + `next_fire` computation (wall-clock, UTC default) + interval + one-shot.
3. Misfire policy enum + `max_instances` + boot catch-up (capped).
4. MemoryJobStore; jobs execute inline on the job core or enqueue durable tasks (config per job: `run_inline | enqueue`).
5. Metrics.
**Cut to V2:** DB JobStore + multi-node lease claim; non-UTC timezone matrix testing; persisted `last_completed` for cross-restart catch-up; cron → HTTP hop (Platformatic's model) as a special `enqueue` form.

### B.5 Risks

| Risk | Sev | Mitigation |
|---|---|---|
| Wheel tick fuzziness (1 ms) surprises users expecting exact deadlines | Low | Document quantization; heap one-shots available for exact deadlines |
| DST edge semantics (gap/repeat) misfire complaints | Med | UTC default; documented gap/repeat behavior; timezone test matrix in V2 |
| Multi-node duplicate fires (clock skew / lease overrun) — ShedLock's own caveats | Med | V2 lease model rides A's idempotency-keys; docs state at-least-once |
| comptime cron parser complexity (bitset materialization) on Mojo 1.2 | Med | E4 spike; boot-time parse fallback is trivial |
| Job handler blocking the scheduler core | High | Handlers default `enqueue` mode (durable task) when `max_instances` risk exists; inline mode reserved for fast jobs; deadline token per B.5/A.6 |

---

## C. Layered config engine

### C.1 Findings

**1. Layer order: the ecosystem puts environment above file — blitz's draft has them reversed.** Evidence, all fetched 2026-11-28:
- Viper's README states the canonical order verbatim: "Viper uses the following precedence for merging: explicit call to Set > flags > environment variables > config files > external key/value stores > defaults" (github.com/spf13/viper).
- pydantic-settings' effective default order is CLI args > init kwargs > env vars > dotenv file > secrets dir > field defaults, with "environment variables will always take priority over values loaded from a dotenv file" (docs.pydantic.dev/latest/concepts/pydantic_settings/).
- config-rs brands itself a "Layered configuration system for Rust applications (with strong support for 12-factor applications)" with sources = defaults, explicit values, files (JSON/TOML/YAML/INI/RON/JSON5), environment (github.com/rust-cli/config-rs).
- The operational reason is Kubernetes: "ConfigMaps consumed as environment variables are not updated automatically and require a pod restart" — i.e., in the dominant deployment target, **OS env is the deployment-intent channel** (kubernetes.io/docs/concepts/configuration/configmap/). A leftover `.env` file baked into an image must not be able to override it silently; that is exactly the config-drift failure mode.
- **Amendment C-A1 (merge-ready): change blitz's cascade from `defaults → .env → OS env → CLI` to `defaults → .env → OS env → CLI` *read* as `defaults < .env < OS env < CLI` — i.e., .env ABOVE defaults but BELOW OS env.** This matches Viper/pydantic/12factor and k8s reality; the blitz text's ambiguity ("The .env File: Overwrites defaults if present. OS Environment Variables: Overwrites both defaults and .env") actually already reads OS-env-above-.env in its step list while the prose summary can be misread; this amendment just nails it. (If the owner truly wants .env to win over env — dev-machine convenience — make it `env_precedence = "env_wins" | "dotenv_wins"` with `env_wins` default and a loud boot warning in `dotenv_wins` mode.)
- 12factor grounds the layering itself: config is "everything that is likely to vary between deploys"; "Store config in the environment"; the litmus test is that the codebase "could be made open source at any moment, without compromising any credentials" (12factor.net/config).

**2. Parse-once, freeze, share-by-pointer: the mprotect idea is precedented as a mechanism, novel as a config pattern.** Honest precedent hunt:
- The OS loader maps `.rodata` PROT_READ — every AOT binary already ships read-only statics; mprotect'ing a *heap page* to PROT_READ after populating is the same mechanism applied to a boot-composed object.
- V8 seals its read-only space: `src/heap/read-only-spaces.h` defines `SharedReadOnlySpace` ("pages shared between all Isolates"), and the sealing path in `read-only-spaces.cc` flips pages read-only — Chromium then shares those physical pages across processes (chromium.googlesource.com/v8/v8, read-only-spaces.h/.cc; salivity.github.io write-up, fetched 2026-11-28). That is the closest production precedent: boot-time-populated immutable object graph → sealed read-only → shared by every worker.
- PostgreSQL/nginx do **not** mprotect config; nginx copies config into per-worker memory on reload (nginx.org control doc). So: **novel as a *config* hardening pattern; standard as a runtime mechanism; cost is one `mprotect` call plus 4 KiB page-rounding [est. trivial]; benefit is a hardware-enforced freeze matching R2's "config is frozen" law.** Failure mode to document: any plugin wanting to mutate config at runtime breaks the model — which is a feature (08a's verdict: no runtime mutation after boot), and reload = restart (below).
- The `getenv()`-mutex-motivation in blitz is overstated for glibc (getenv is not thread-safe against setenv but reads are lock-free in practice) — the real justification is architectural: zero dynamic lookup on the request path, and the value is the same either way. Keep the design, fix the rationale in the spec text.

**3. Fail-fast validation at boot is the norm, with rollback precedents.** nginx: "The master process first checks the syntax validity, then tries to apply new configuration… If this fails, it rolls back changes and continues to work with old configuration" (nginx.org/en/docs/control.html). ASGI lifespan: `lifespan.startup.failed` → the server must "log/print the message provided and then exit" (asgi.readthedocs.io). Blitz's `exit(1)` + miette-style diagnostic with `hint_ptr` is consistent with both; the ROP framing (`Result.Err(ConfigError::…)`) with domain/hint strings (rough_plan_blitz Phase 4) gives the exact error taxonomy. pydantic-settings' `extra='forbid'` default for dotenv files is the silent-drift counterexample worth adopting: unknown keys in `.env` should warn loudly at boot [design].

**4. Hot reload: nginx's SIGHUP model maps to drain-and-replace, and in-place mutation is out.** nginx on HUP: "start[s] new worker processes, and sends messages to old worker processes requesting them to shut down gracefully. Old worker processes close listen sockets and continue to service old clients. After all clients are serviced, old worker processes are shut down" (control.html). For sweet, the same semantics come from D's lifecycle: reload = validate new config → if invalid, keep serving (nginx rollback rule) → if valid, drain via R4 S5 phases → rebuild the frozen config page → re-init services in waves. What may NOT hot-reload (documented no-list, because they are boot-time-shaped): `num_workers`/core count, arena/block-pool sizes (R2), `io_uring_entries`, connection-pool sizes (mojo-orm A8 sizing), TLS cert/key paths (explicit reload hook V2), scheduler job table (re-register on start), metric label schemas (R5/08a: relabel = restart).

**5. Secrets: redaction is a logger+config joint contract.** 12factor keeps credentials in env; k8s Secrets are ConfigMap-shaped; the sweet rule: fields marked `@secret` are (a) parsed into the frozen struct like any other, (b) **never** emitted by debug/config dumps (the admin socket's `/config` must mask them), (c) never logged — wired to the logger's sensitive-field serializer (R5's NDJSON pipeline: redaction happens at slot-write time, so arena-copied values cannot leak via later mutation), and (d) never included in validation error output (the dev diagnostic must print the field name, not the value). `chmod 600 .env` + docs recommendation; no secret-in-log regression test hook in the logger test suite [design].

### C.2 Comparison table

| System | Layers (high→low) | Types | Fail-fast | Hot reload | Secrets | Cite |
|---|---|---|---|---|---|---|
| **Viper** | Set > flags > env > config files > KV store > defaults | loose (map[string]any + Unmarshal via mapstructure) | per-Get errors | WatchConfig + OnConfigChange (fsnotify) | none built-in | github.com/spf13/viper README |
| **config-rs** | explicit > env > files > defaults (builder order) | loosely typed, serde-into-struct | `required(true)` | none (read-only by design) | none | github.com/rust-cli/config-rs |
| **pydantic-settings** | CLI > init > env > dotenv > secrets dir > defaults | Pydantic models (validated) | ValidationError at init | re-instantiate (no in-place) | secrets dir source | docs.pydantic.dev pydantic_settings |
| **12factor** | env-as-config | n/a (principle) | n/a | env is per-deploy | credentials live in env | 12factor.net/config |
| **nginx** | file + CLI args | parsed structs per worker | syntax check + rollback on reload | SIGHUP: validate→spawn new workers→drain old | file perms | nginx.org control.html |
| **k8s** | env (restart to change) / mounted files (eventual) | strings | kubelet skips invalid env keys silently | pod restart / volume propagation delay | Secrets objects; immutable ConfigMaps | k8s docs configmap |
| **sweet (proposed)** | CLI > OS env > .env > comptime defaults | AOT struct, SIMD/env-parsed, validated once | ROP ConfigError → exit(1) + hint | drain-and-restart only (nginx semantics via D) | `@secret` redaction at config+logger boundary | this report §C.3 |

### C.3 Merge-ready spec draft

**Proposed placement:** master spec amendments — Req 17 (Configuration Management) expanded in place; new design subsection appended to master design.md as "Component 17: Layered Config Engine" (or a compact `docs/` RFC if the team prefers; do not split into a separate spec — config is small and cross-cutting). Amendments numbered C-A1..C-A6.

1. **C-A1 (layer order).** THE cascade SHALL resolve `comptime defaults < .env file < OS environment < CLI args`, merged exactly once at boot (blitz merge-once rule kept). Rationale recorded: Viper precedence, pydantic-settings env>dotenv, k8s env-as-deployment-intent. An `env_precedence` escape hatch (`dotenv_wins`) SHALL exist with a boot warning.
2. **C-A2 (AOT struct + parse).** THE developer SHALL declare a `@config struct` whose fields are the schema (blitz Phase 1 kept); parsing SHALL write values directly into the struct's memory from mmap'd `.env` (SIMD key split) and `environ` (prefix-matched, `SWEET_` prefix + nested `__` delimiter, pydantic-settings `env_nested_delimiter` precedent); unknown `.env` keys SHALL produce a boot warning; unknown OS env keys SHALL be ignored (namespaced by prefix).
3. **C-A3 (fail-fast).** WHEN validation fails (type mismatch, range, missing `@required`, TLS enabled without paths per Req 17.2–17.4), THE engine SHALL return `Err(ConfigError{domain, hint})` and the entrypoint SHALL print the miette-style diagnostic and `exit(1)` **before binding any socket** (blitz rule + ASGI startup.failed + nginx rollback ordering).
4. **C-A4 (freeze).** WHEN the cascade completes, THE engine SHALL relocate the struct to a page-aligned buffer, `mprotect(PROT_READ)`, and every core SHALL receive a pointer into it (R2: process-lifetime, never freed). Any code path requiring mutation SHALL be a compile-time error against the frozen view (a `mut` accessor does not exist).
5. **C-A5 (no hot-reload).** THE engine SHALL NOT mutate the frozen page after boot; `SIGHUP`/admin-socket `reload` SHALL run the D-lifecycle reload path (validate → rollback-or-drain → rebuild). THE no-hot-reload list (§C.1.4) SHALL be normative documentation.
6. **C-A6 (secrets).** `@secret` fields SHALL be redacted in: `/config` admin output, validation diagnostics (name only), logger slot-writes (R5 serializer), and OpenAPI/debug dumps. `.env` file permission guidance (0600) SHALL be in docs.
7. **Validation knobs retained from Req 17:** port range, num_workers ≥ 1, TLS path presence; extended with: `io_uring_entries` power-of-two check, arena budgets within R2 limits, task/scheduler table consistency (B.3 req 6).

### C.4 V1 scope slice

1. `@config` struct + cascade (C-A1 order) + SIMD `.env` parse + prefix-matched env + CLI parse.
2. Validation + ROP `ConfigError` + exit(1) diagnostics (dev pretty / prod NDJSON via R5).
3. Freeze + mprotect page + per-core pointer (one syscall, one page).
4. `@secret` redaction hooks into logger + admin dump.
5. Reload = restart via D (SIGHUP → drain path). **Cut to V2:** file-watching auto-reload suggestion (Viper WatchConfig analog — sweet recommends explicit reload, never auto), multi-file layering, remote KV source (consul/etcd class).

### C.5 Risks

| Risk | Sev | Mitigation |
|---|---|---|
| Owner's written order (".env overwrites… OS env overwrites both") conflicts with ecosystem norm — amendment C-A1 changes it | Med | Present evidence table to owner at merge; escape hatch `env_precedence` preserves the old behavior loudly |
| mprotect misuse (accidentally freezing a page containing mutable neighbors) | Low | Page-isolate the struct (align + pad); assert page boundary in debug; R2 INV-M family test |
| getenv/putenv thread-safety during early boot (other libs may call setenv) | Low | Read environ once into the page before spawning cores; never call getenv after freeze |
| Config drift between nodes when .env baked into images overrides intent | Med | C-A1 ordering + unknown-key warnings + `/config` (masked) diffing tool V2 |
| Silent k8s env-key skipping (invalid names) on the deployment side is outside sweet's control | Low | Document; boot-time `required` fields catch the symptom |

---

## D. Application lifecycle (boot ordering, drain, supervision, health)

### D.1 Findings

**1. The proven shape: a small explicit state machine with budgets, at three levels.** R8a extracted Platformatic's machine from source (runtime.js): runtime `init→starting→started→stopping→stopped→closing→closed`; worker `boot→starting→started→stopping→stopped|exited`; capability `''→init→starting→started→stopping→stopped`; `MAX_BOOTSTRAP_ATTEMPTS = 5` for boot failures; restart-delay semantics (immediate below a 10 ms threshold); health checks gated by `gracePeriod`; start under `startTimeout` → terminate. Shutdown ordering rule from source: entrypoint stopped **first** (nothing that accepts work stays accepting), then dependents, then the rest (08a §2 Family 1). ASGI's lifespan spec gives the same contract in protocol form: the server must wait for `lifespan.startup.complete` "before it starts processing connections," shutdown is signaled only after the server "stopped accepting connections and closed all active connections," and failure on startup means "log/print the message provided and then exit" (asgi.readthedocs.io/en/latest/specs/lifespan.html). Seastar's `sharded<Service>` gives the per-core version: `start()` is "constructing an instance on every logical core," `stop()` means "For every started instance, its stop() method is called, and then it is destroyed," and destroying a started `sharded` is prohibited (docs.seastar.io/master/classseastar_1_1sharded.html). **These three agree: order is load-bearing; state is explicit; failure is loud; destruction is ordered.**

**2. Startup ordering = topological waves; shutdown = reverse waves, dependents first.** Platformatic does runtime waits (`waitForDependenciesStart` via ITC status polling; `waitForDependentsStop` before self-stop; runtime collects transitive dependents — 08a T5). In a single process with comptime-known `depends_on`, waiting becomes *ordering*: compute waves at compile time, reject cycles as compile errors (08a §3.1 explicitly prefers waves over runtime polling for sweet). The wave model also matches Kiro's own task-wave execution model the owner already uses (todo.md's kiro section) — same mental shape at spec time and runtime [design analogy].

**3. Drain: adopt R4 S5 verbatim and extend it to services.** Go's `Server.Shutdown` (R4 F11): close listeners → close idle → wait for active; hijacked connections excluded. R4 S5: Phase 1 close listeners/reuseport → Phase 2 stop reading + `Connection: close`/GOAWAY with deadline → Phase 3 force-abort stragglers, abort WS/SSE post-notification, wait for logger Flusher (R5 shutdown drain). The lifecycle spec's contribution is *budgets*: one `graceful_shutdown` struct with separate `drain` (requests), `services` (per-service stop), `flush` (observability) budgets — Platformatic conflates them in `gracefulShutdown.application` (08a §3.1 calls for the split; adopt it).

**4. Health: liveness ≠ readiness, and readiness-only failures must not fail liveness.** k8s (kubernetes.io probes doc, fetched 2026-11-28): liveness "kills the container and restarts it" on failure; readiness means "a pod with containers reporting that they are not ready does not receive traffic through Kubernetes Services"; startup probes "delay… liveness and readiness probes until [the app has started]," with the startup budget = `failureThreshold * periodSeconds`. Platformatic's prom-server applies the operational rule: readiness = workers/services started + custom readiness checks; liveness excludes readiness-only extension failures (08a §3.6.3). Sweet mapping (with R5 metrics + 08a admin-socket): admin UDS serves `/healthz` (liveness: process up, all cores responsive — heartbeats from each core's event loop), `/readyz` (readiness: lifecycle state `started` AND all services report ready AND custom checks pass), `/status` (state machine dump + dependency graph), `/metrics` (R5). Never wire readiness to request-rate or queue-depth thresholds (restart loops); keep probes cheap [design].

**5. Restart/supervision budget for services.** Platformatic: restart_on_error with immediate-vs-delayed thresholds, boot attempts capped at 5, health signals (ELU/heap/loop-delay) consumed only when restarts enabled, grace period after start (08a T2/T6). Sweet V1: a crashed core (poisoned worker, R4 Red Track) fails the process fast (Erlang-style let-it-crash at process granularity — restart is the orchestrator's job via k8s restartPolicy); *service-level* restart (a failed DB pool re-init) uses the budgeted machine from 08a with `max_boot_attempts = 5` and in-flight requests during the window failed 503. Per-core service instances (Seastar model) make "restart one service" = rebuild on all cores in wave order — accept the simplicity: service restart is whole-service, all cores [design].

### D.2 Comparison table

| System | State machine | Startup order | Shutdown order | Drain model | Health surface | Cite |
|---|---|---|---|---|---|---|
| **Platformatic runtime** | runtime/worker/capability 3-level; MAX_BOOTSTRAP_ATTEMPTS=5; restart budgets; startTimeout→terminate | dependency waits via ITC (`waitForDependenciesStart`) | entrypoint first; `waitForDependentsStop`; transitive dependents | `gracefulShutdown.application` deadline → terminate | `/ready` `/status` `/metrics` on :9090 + UDS management API | R8a runtime.js citations |
| **ASGI lifespan (Starlette/FastAPI)** | startup/shutdown messages + state dict | server waits for `lifespan.startup.complete` before connections | shutdown after "stopped accepting connections and closed all active connections" | none (delegated to server) | none (protocol-level only) | asgi.readthedocs.io lifespan |
| **Seastar** | `sharded<T>`: start = construct per shard; stop = per-instance stop() then destroy; destructor forbids started state | `sharded::start` across cores (app-template orders user code) | reverse of start; user code owns ordering | per-listener: stop accepting, "connections… are told to stop reading" (R4) | shard-local metric registration (R5) | docs.seastar.io sharded; httpd.hh |
| **Go net/http** | — | — | Shutdown: listeners → idle → active-wait; hijacked excluded | bounded by caller ctx | net/http/serve his /debug/pprof | R4 F11 (net/http/server.go) |
| **nginx** | config reload = validate→rollback-or-apply | master validates, then spawns workers | old workers graceful after HUP | "continue to service old clients" until done | stub_status / signals | nginx.org control.html |
| **k8s** | pod/container via restartPolicy | startupProbe budget gates others | SIGTERM + `terminationGracePeriodSeconds` | readiness flip + SIGTERM handling | liveness/readiness/startup probes | k8s probes doc |
| **sweet (proposed)** | 3-level machine (R8a §3.1) + comptime waves | config→logger→services in waves→bind→accept | listeners→drain→dependents-first service stop→flush→admin close | R4 S5 three phases + 3-budget struct | admin UDS: /healthz /readyz /status /metrics | this report §D.3 |

### D.3 Merge-ready spec draft

**Proposed placement:** new spec `.kiro/specs/sweet-lifecycle/{requirements.md,design.md}` — R8a §3.1's skeleton is adopted as the base text (it was written for exactly this placement); this section adds what R6 owns: scheduler/task-service integration, config-reload integration, health endpoints.

1. **States** (R8a, adopted verbatim): runtime `constructed→init→starting→started→stopping→stopped→closing→closed`; service `registered→init→starting→started→draining→stopping→stopped|crashed`; plugin `registered→init→started→stopping→stopped` (subset; 08a §3.2 middleware-vs-plugin split is normative: middleware has no lifecycle).
2. **Boot order (normative sequence):** (1) config cascade + freeze (C-A3/C-A4; failure exits 1 pre-socket) → (2) logger core + per-core rings (R5) → (3) boot DI registry materialized into waves (E) → (4) services `init` in dependency waves (comptime `depends_on`; cycle = compile error) → (5) services `start` in wave order; scheduler/job tables registered (B.3) and task brokers opened (A.3) as services → (6) bind listeners (reuseport) → (7) state `started`; `/readyz` flips true. ASGI-equivalence: no connection is accepted before all `start` waves complete (asgi "must wait for this message before it starts processing connections").
3. **Shutdown order:** (1) stop listeners (R4 Phase 1) → (2) drain requests within `graceful_shutdown.drain` (R4 Phase 2/3) → (3) scheduler stops dispatching (jobs in flight finish or are left to A's lease semantics) → (4) task executor drains: stop fetch, finish in-flight with lease renewal, ack/flush (A.3 req 7) → (5) services `stop` dependents-first in reverse wave order within `services` budget → (6) ORM pools close (mojo-orm) → (7) logger/OTLP flush within `flush` budget (R5 req 5) → (8) admin socket closes. Property set carried from R8a §3.1 (no unanswered accepted request; dependents awaited; bounded shutdown even with wedged service → force-abort + metric, not exception).
4. **Reload:** `SIGHUP` or admin `reload` = validate new config → invalid: keep serving + log (nginx rollback rule) → valid: run the full shutdown path, then boot path in-process (exec-restart variant available for whole-binary swaps; V2).
5. **Supervision:** per-service `restart_on_error: false | immediate | delay_ms`, `max_boot_attempts = 5` (Platformatic constant), `grace_period_ms` after start before health gates; core crash = process fail-fast (k8s restartPolicy owns process restarts in V1); in-flight during service-restart window → 503 with metric `restart_window_503_total`.
6. **Health endpoints (admin UDS; V2 TCP):** `/healthz` liveness: all cores heartbeated within N ticks (cheap counter check; never checks services/readiness-only failures — Platformatic rule); `/readyz` readiness: state==started ∧ services ready ∧ custom checks (plugins may register readiness callbacks via the capability surface); `/status`: state machine + dependency graph dump (08a §3.3.5) + per-core heartbeats; probe mapping documented for k8s (startupProbe=/readyz until first success; readinessProbe=/readyz; livenessProbe=/healthz; failureThreshold×periodSeconds guidance quoted).
7. **Timeouts:** `graceful_shutdown {drain_ms, services_ms, flush_ms}` — Platformatic conflation split per 08a; defaults 30 s / 10 s / 5 s [est. defaults; ops-tunable].

### D.4 V1 scope slice

1. Three-level state machine + comptime dependency waves + reverse-wave shutdown with 3-budget struct.
2. Signal handling: SIGTERM/SIGINT → drain path; SIGHUP → reload; SIGQUIT → fast abort (documented data-loss semantics for tasks: in-flight leases lapse → redelivered).
3. Admin UDS with `/healthz` `/readyz` `/status` `/metrics` (metrics per R5).
4. Service supervision struct (budgets present; auto-restart default `false` in V1 — crash = process exit; restart-on-error default on for the DB-pool service only).
5. Plugin/service traits `init/start/stop` + `depends_on` + readiness callback (08a §3.7 contract, minus `build`/`inject`).
**Cut to V2:** TCP admin listener + k8s gRPC probes; live reload without exec; per-service auto-restart policies beyond pool; health-signal-based adaptive behavior (Platformatic scaling windows recorded, deferred — 08a T6).

### D.5 Risks

| Risk | Sev | Mitigation |
|---|---|---|
| Shutdown budget wedge (task handler ignores deadline → drain budget burns) | High | Force-abort path with metric; leases lapse → redelivery; documented SIGQUIT escape |
| Comptime waves reject legitimate late-binding graphs (optional deps) | Med | 08a §5.3: optional deps = two waves, never runtime waits |
| Readiness flapping from custom checks → k8s restart loops | Med | readiness checks must be hysteresis-gated; docs forbid rate/queue-depth-based readiness |
| Reload in-process while arena/pools are live (re-init bugs) | Med | Reload reuses boot path from a clean `stopping` state; no in-place config mutation (C-A5) |
| Multi-service stop ordering wrong → ORM closed while scheduler enqueues | Med | Wave computation unit-tested against 08a's rule "a service's stop is awaited by all its dependents"; property test P-L |

---

## E. Dependency injection (compile-time, functional Ports & Adapters)

### E.1 Findings

**1. Compile-time DI has two production-grade precedents, and both validate sweet's direction.**
- **Google Wire (Go):** "Wire runs as a code generator, which means that the injector works without making calls to a runtime library" — contrasted with dig/facebookgo inject "based on reflection"; providers are plain functions so standard tooling resolves them; duplicate providers in the graph are a *generation-time* error ("ERROR! Multiple providers for *Foo") chosen as "the simpler behavior"; interface bindings must be declared explicitly so adding a second implementer "doesn't silently break the graph" (github.com/google/wire/blob/main/docs/faq.md). Operational note: **Wire was archived on Aug 25, 2025 and is read-only** — cite it as validated rationale, not as a live dependency.
- **shaku (Rust):** crates.io tagline "Compile Time Dependency Injection for Rust" (crates.io/crates/shaku; github.com/AzureMarker/shaku) — services declared in a `Module`, resolution enforced via `HasComponent<T>` trait bounds: an unregistered dependency is a *type error at the call site*, the Rust-typing analog of what Mojo's comptime gives directly.
- **The counterexample is Spring-style runtime containers:** Spring's own docs steer users *away* from the runtime-magic parts — constructor injection is recommended for mandatory dependencies because it enables "immutable objects" and ensures beans "are not returned to client code until they are in a fully-initialized state," i.e., even the flagship runtime-DI framework's best practice is to converge on constructor-time wiring (docs.spring.io/spring-framework/reference/core/beans/dependencies/factory-collaborators.html). Field injection bypasses the constructor via reflection; runtime resolution costs a graph walk per request in reflection-heavy containers [est., class of cost, not a benchmark]. Sweet's functional direction makes the container *disappear*: the composed `Context` struct IS the graph, materialized at boot.

**2. Reconciling Req 15 (`@inject`, functional `Dependencies`) with rough_plan_server's Ports & Adapters: same graph, two syntaxes, one codegen.** rough_plan_server's reconciliation section already sketches it: "`@inject` is not a runtime wrapper. It is a compiler instruction that rewrites the AST… generates the currying/partial application function required for the ROP pipeline… If `PostgresPort` isn't initialized in your bootstrap file, the code refuses to compile." The master spec's Component 8, however, still carries a runtime `DIContainer` with `Dict[String, Any]` + `resolve[T](name)` on the same struct — 08a §3.3's verdict is to kill string-keyed runtime resolution from the request path ("Platformatic never resolves by string at runtime"). **Amendment DI-A1: comptime resolution is the only request-path mechanism (Req 15.3's "where possible" becomes "always"); the `Dict[String, Any]` registry survives only as a boot-phase registry drained at init-wave completion.**

**3. Lifecycles under arena-per-request and thread-per-core.** Three lifecycles survive the R2 memory law:
- **Singleton → per-core frozen context member.** Not a process-global: R2's ownership law (INV-M3) forbids shared mutable state; Seastar's `sharded<T>` is the canonical shape ("creating a copy of the service on each logical core", docs.seastar.io). Construction happens once per core during init waves; the instance is frozen into the per-core `RuntimeContext` (08a T3's typed-context shape, with the *mechanism* rejected and the *shape* adopted).
- **Factory → init-phase creation, frozen at the same time.** Platformatic's third lifecycle ("scoped to capability init", 08a §3.3.2): factories run during `Service.init()`, results frozen into the context. No factory executes on the request path.
- **Request-scoped → request arena, no container.** Anything per-request is arena-allocated and dies with the arena (R2 request tier); "container involvement" is zero. This is strictly simpler than ASP.NET/Spring scoped services because the arena's reset is the scope's destructor.
- Circular dependencies: comptime waves cannot be computed for a cycle → compile error (08a §3.3.4; Wire's duplicate-provider generation error is the same philosophy at the provider level). Diagnostics: name the cycle path in the error [design].

**4. What the request path looks like (whole-environment injection).** With no ambient context and no preemption (R5 F7), the handler signature *is* the injection point: `def handle(req: Request, mut ctx: RequestContext, env: Env) -> Result[Response, HttpError]` where `Env` is the frozen per-core context struct. `@inject` codegen applies to *adapters composing handlers* (currying ports into closures at comptime), not to per-request resolution. Test ergonomics: construct `Env` with mock adapters in one expression — Req 15.6's "descriptive error" becomes a compile error naming the missing port (stronger than the current runtime wording).

**5. Boot registry (the one dynamic piece).** Plugins may register factories by name during registration (build phase) for cross-plugin provision (e.g., a metrics plugin exposing a registry handle). This registry is `Dict[String, FactorySlot]`, consulted only during init waves, and **drained + asserted-empty** at `started`; the admin socket exposes the resolved graph (08a §3.3.5). This keeps Req 14/15 interplay (plugins provide services) without a permanent runtime container.

### E.2 Comparison table

| System | Resolution | Graph errors | Lifecycles | Runtime cost | Cite |
|---|---|---|---|---|---|
| **Spring (Java)** | Runtime reflection + proxies | startup bean-graph errors | singleton/prototype/request/session | per-request resolution walk + proxy interception [est. class-of-cost] | docs.spring.io factory-collaborators (constructor-injection guidance) |
| **Dagger 2 (Java)** | APT codegen | compile-time graph errors | @Singleton/@Scoped | zero (static calls) | Wire FAQ ("inspired by Dagger 2") |
| **Google Wire (Go)** | codegen from provider functions | generation-time ("Multiple providers for *Foo"); explicit interface bindings | none (initializer functions) | zero — "injector works without making calls to a runtime library" | github.com/google/wire docs/faq.md (archived 2025-08) |
| **shaku (Rust)** | `Module` builder + `HasComponent<T>` bounds | type error at call site | singleton-scoped modules | zero (trait dispatch only) | crates.io/crates/shaku |
| **Platformatic** | config-validated at load; typed fields (never string-resolved at runtime) | config-load errors | singleton/factory/capability-init | JS object field access | R8a §3.3 |
| **sweet (proposed)** | comptime composition + `@inject` codegen; boot registry drained | compile error (missing port, cycle path named) | per-core singleton / init-phase factory / arena request-scope | zero on request path [design] | this report §E.3 |

### E.3 Merge-ready spec draft

**Proposed placement:** master spec amendments — Req 15 acceptance criteria rewritten (below), Component 8 (design.md:431–473) replaced with the comptime design; plugins interplay per 08a §3.2. Amendments DI-A1..DI-A5.

```mojo
# --- The frozen environment (one per core; built during init waves) ---
@config(struct)
struct RuntimeContext:            # 08a T3 shape; mechanism = comptime field set
    var config: *const AppConfig        # C-A4 frozen page pointer
    var db: DatabasePort                # trait-provided adapter (frozen instance)
    var tasks: TaskBroker               # A.3 broker handle
    var scheduler: SchedulerHandle      # B.3
    var logger: Logger                  # R5
    # plugin fields are comptime-aggregated (rough_plan_server Compile-Time Decoration)

# --- @inject: comptime codegen, not a runtime wrapper ---
@inject(db=DatabasePort)
def close_account(req: Request, mut ctx: RequestContext, db: DatabasePort) -> Result[Response, HttpError]:
    ...   # codegen generates the curried handler referencing ctx.db; missing port = compile error
```

Requirements rewrite for Req 15 (acceptance criteria):

1. WHEN a service is registered, THE container SHALL materialize it once per core during the init waves and freeze it into the per-core `RuntimeContext` (singleton lifecycle; Seastar sharded shape).
2. WHEN a dependency declares a factory, THE factory SHALL execute during `init()` of the providing service, and its result SHALL be frozen like a singleton (factory lifecycle; no request-path execution).
3. WHEN a handler declares a port (directly or via `@inject`), THE compiler SHALL resolve it against the composed `RuntimeContext`; THE build SHALL fail naming the missing port (Req 15.3 upgraded: always, not "where possible"; Wire/shaku precedent).
4. THE framework SHALL support functional composition (`Dependencies` struct / explicit `Env` parameter) and decorator codegen (`@inject`) producing the same call graph — the two syntaxes SHALL be interconvertible at comptime.
5. WHEN a dependency graph contains a cycle, THE compiler SHALL fail naming the cycle path (waves incomputable; 08a §3.3.4).
6. WHEN resolution would otherwise be dynamic (plugin-registered factories), THE boot registry SHALL be consulted only during init waves and SHALL be drained and asserted empty at `started`; any post-boot dynamic resolution SHALL be a framework error (DI-A1).
7. Request-scoped values SHALL be allocated in the request arena and SHALL NOT pass through any container (R2).
8. WHEN a test constructs an `Env` with mock adapters, THE framework SHALL require no container configuration (handlers are plain functions).
9. THE admin socket SHALL expose the resolved dependency graph and per-service lifecycle state (08a §3.3.5).

### E.4 V1 scope slice

1. `RuntimeContext` comptime composition + per-core freeze (rides D boot waves).
2. `@inject` codegen for handler currying + compile errors for missing ports/cycles (E3 spike gates feasibility; fallback = explicit `Env` parameter only, `@inject` deferred one milestone — the functional path carries V1 alone if needed).
3. Boot registry (plugin factories) with drain assertion.
4. Test harness `Env` builder.
**Cut to V2:** `@inject` advanced forms (scoped graphs per plugin subtree), interconvertibility tooling, graph-diff CLI.

### E.5 Risks

| Risk | Sev | Mitigation |
|---|---|---|
| Mojo 1.2 comptime codegen limits (AST rewriting for `@inject`) — unproven at this scale | High | E3 spike before spec freeze; fallback design (explicit `Env`) keeps the semantic contract with zero metaprogramming |
| Per-core "singleton" surprises users expecting process-global singletons (e.g., a global counter in a service) | Med | Docs: state is per-core; cross-core coordination goes through A's broker or a sequencer core (R2 law) |
| Boot registry name collisions between plugins | Low | Namespaced keys + duplicate-registration compile/boot error (Wire duplicate-provider philosophy) |
| Frozen context vs plugin teardown/re-init (restart window) | Med | Service restart rebuilds the whole context on all cores (D.1.5); no partial mutation of the frozen struct |

---

## 6. Combined risk register (cross-service)

| # | Risk | Services | Sev | Mitigation / owner |
|---|---|---|---|---|
| X1 | **Durability window**: intent-ring enqueues and inline tasks are at-most-once; crash before flusher commit loses work — the single most likely "sweet lost my task" report | A (and B if `run_inline`) | High | `enqueue_sync()` opt-in; `enqueue_commit_lag` metric; loud docs; WAL fallback V2 (R8b synthesis may refine) |
| X2 | **Config-layer order amendment** (C-A1) contradicts the owner's written cascade; if merged without sign-off, .env-baked drift can silently override orchestrator intent (or vice versa) | C (affects all) | Med-High | Present §C.1.1 evidence table at spec merge; escape hatch `env_precedence` |
| X3 | **comptime feasibility cluster**: `@inject` codegen (E), comptime cron bitsets (B), task-table fn registries (A) all lean on unproven Mojo 1.2 metaprogramming depth; failure cascades across A/B/E | A, B, E | High | Three spikes (E3/E4/A-spike) before spec freeze; every draft carries a zero-metaprogramming fallback path |
| X4 | **Timer substrate is a shared dependency**: cron, retry backoff, connection timeouts, SSE keep-alive all sit on the per-core wheel; a wheel bug or a blocking job handler stalls *everything* on that core | B (and A/C/D) | High | Wheel = library code with property tests; handlers always dispatch through tasks/durable queue by default; E1 benchmark + stall-detection metric |
| X5 | **At-least-once honesty gap**: users arriving from Celery's early-ack default may assume no duplicates; lease-lapse redelivery can double-apply non-idempotent work | A, B | High | Idempotency-key unique index; docs adopt Sidekiq's exact warning wording; `on_dead` + replay UX |
| X6 | **Lifecycle waves vs plugin reality**: plugins registering services with undeclared dependencies get wave-computed ordering that may differ from registration order expectations | D, E | Med | Compile-time graph dump in `/status`; docs make `depends_on` mandatory for service plugins |
| X7 | **Admin-scope sprawl**: /healthz /readyz /status /metrics /config /dead-replay on one UDS socket grows into an attack/config surface | D (C, A consumers) | Med | Auth on admin socket (V1: fs-perms only; V2: token), endpoint allowlist config, no hot mutations except documented `reload` |
| X8 | **R8b synthesis** may re-rank broker/perf techniques (kafka client pipelining, durable-workflows patterns) after this report freezes | A | Low | Flagged in §7; reconcile at synthesis pass |

## 7. Open questions & experiments

1. **E1 — Wheel vs heap.** Insert/pop 10^6 timers (mixed 1 ms–10 min deadlines) on one core: hashed wheel (tick 1 ms, 2048 buckets) vs 4-ary heap. Hypothesis (Varghese-Lauck/Kafka): wheel insert O(1) wins ≥2× on churn-heavy mixes [est.]; heap wins on exact-deadline pop latency. Output: substrate choice is *measured*, not doctrinal.
2. **E2 — DB queue throughput gate.** PostgresBroker on localhost PG via mojo-orm native wire (R3 A5): batch `FOR UPDATE SKIP LOCKED` (batch 10) + COPY FROM inserts. Target ≥2,000 durable tasks/s/core [est. target]; compare enqueue-only vs Redis-pipelined `LPUSH` micro-batch (rough_plan_server claims ~100k enqueue/s — re-verify with methodology). Gate: if PG fetch cannot hold ≥1k/s/core with p99 < 5 ms, Redis adapter moves to V1.
3. **E3 — comptime `@inject` spike (Mojo 1.2.0).** Can a comptime macro rewrite a handler into a curried closure over `RuntimeContext` fields with a compile error on a missing field? Flare's `ComptimeRouter[ROUTES]` (R1 §1.5) proves comptime tables of functions work; the open question is *codegen into callables*. 30-line spike; fallback = explicit `Env` (already spec'd as the base form).
4. **E4 — comptime cron materialization.** Parse `"0 9 * * 1-5"` at comptime into five `Bitset` constants + `next_fire` inline; verify comptime-if/for constraints (R1 §1.4 claim 3 confirms comptime interpreter exists). Compare runtime-parse boot cost on 100 jobs [expect comptime ≈ 0; measure anyway].
5. **E5 — enqueue→commit durability window.** Under 10k req/s enqueue load, measure p50/p99 `enqueue_commit_lag_ms` at flusher batch sizes 1/8/64. Output: documented at-most-once window + batch-size default.
6. **E6 — mprotect freeze cost & semantics.** Verify: page-align + populate + `mprotect(PROT_READ)`; first-touch fault count; fork() inheritance; interaction with ASLR/pkey alt; cost expected ~0 amortized [design]. Also confirm Mojo `*const` views compile cleanly against the frozen page (R1 Layout/Pointer vocabulary).
7. **E7 — health-check cost.** `/readyz` with 20 services + custom checks: target < 1 ms on admin socket [design]; readiness callbacks must be non-blocking (state reads only) — enforce by trait shape.
8. **E8 — R8b reconciliation.** When R8b lands: (a) does its durable-workflows analysis change the "Temporal stays out" verdict? (b) do kafka-client pipelining techniques change `Broker` trait shape (batching semantics on the interface)? Log at synthesis.

---

### Provenance appendix

Primary external sources (all fetched 2026-11-28): docs.celeryq.dev/en/stable/userguide/tasks.html; docs.celeryq.dev/en/stable/getting-started/backends-and-brokers/redis.html; docs.celeryq.dev/en/stable/userguide/routing.html; github.com/sidekiq/sidekiq/wiki/Best-Practices; github.com/sidekiq/sidekiq/wiki/Error-Handling; github.com/riverqueue/river (README); docs.temporal.io/temporal-service/temporal-server; docs.nats.io/learn/jetstream/acknowledgment; github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md; apache/kafka server-common/src/main/java/org/apache/kafka/server/util/timer/{TimingWheel,SystemTimer}.java @ tag 3.9.0 (via GitHub API); apscheduler.readthedocs.io/en/3.x/userguide.html and /modules/triggers/cron.html; quartz-scheduler.org/documentation/quartz-2.3.0/tutorials/tutorial-lesson-06.html; github.com/lukas-krecan/ShedLock (README); golang/go src/runtime/time.go (via GitHub API); github.com/spf13/viper; github.com/rust-cli/config-rs; docs.pydantic.dev/latest/concepts/pydantic_settings/; 12factor.net/config; kubernetes.io/docs/concepts/configuration/configmap/; kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/; nginx.org/en/docs/control.html; chromium.googlesource.com/v8/v8 src/heap/read-only-spaces.h (+ salivity.github.io Chromium RO-sharing analysis); asgi.readthedocs.io/en/latest/specs/lifespan.html; docs.seastar.io/master/classseastar_1_1sharded.html; github.com/google/wire/blob/main/docs/faq.md; crates.io/crates/shaku (github.com/AzureMarker/shaku); docs.spring.io/spring-framework/reference/core/beans/dependencies/factory-collaborators.html. Paper: G. Varghese and T. Lauck, "Hashed and Hierarchical Timing Wheels: Data Structures for the Implementation of a Timer Facility," Proc. ACM SOSP '87; reprint IEEE/ACM Trans. Networking 4(6), 1996.

Repo sources: docs/rough_plan_blitz.md; docs/rough_plan_server.md; docs/todo.md; .kiro/specs/sweet-api-framework/{requirements.md,design.md}; .kiro/specs/mojo-orm/design.md; src/sweet/{app.mojo,tasks/,cron/,config/,di/,plugins/,worker/} (verified comment-only stubs 2026-11-28). Sibling reports: docs/research/{00,01,02,03,04,05,07,08a}.md as cited inline; R8b pending (flagged §6 X8, §7 E8).

*Report ends. No files outside docs/research/06-runtime-services.md were modified; nothing under .kiro/, src/, or other docs/ content was touched.*
