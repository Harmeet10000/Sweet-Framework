# Customer edge cases and eight engineering lenses — detail

Loaded on demand from `SKILL.md`. Each lens: the failure it prevents, the questions worth asking, red flags, and the shop example. Keep answers tied to the system at hand.

## Contents

- [Customer first](#customer-first)
- [Journey walk](#journey-walk)
- [Four edge categories](#four-edge-categories)
- [1. Trade-offs](#1-trade-offs)
- [2. Failure handling](#2-failure-handling)
- [3. Idempotency](#3-idempotency)
- [4. Concurrency](#4-concurrency)
- [5. Observability](#5-observability)
- [6. Backward compatibility](#6-backward-compatibility)
- [7. Technical debt](#7-technical-debt)
- [8. Graceful degradation](#8-graceful-degradation)
- [Worked example: one order](#worked-example-one-order)

## Customer first

The point of the skill is to catch what breaks for the actual end user before code exists. Never invent a customer: ask who it is and get their context. A project may have segments, several stakeholders, or one user — accept what it has, then force one primary user. The others are variants described as deltas, not separate full analyses.

Stakeholder conflicts are a first-class edge case: the buyer's reporting need, the operator's runbook, and the end user's checkout can pull the design apart. Surface the conflict as a decision for the human; do not silently pick one.

Product and UX calls stay open for the human. Make the engineering call; flag the customer-facing trade-off.

## Journey walk

Trace the primary user end to end, one step per question: what they do, what they see, what state they leave behind, where it can break for them. Then walk each variant only as a delta — where they diverge from the primary path. Propose one concrete failure scenario at a time and ask whether it applies before moving on.

Question shape: customer + context + edge + mechanism. Example: "For a first-time buyer on a flaky mobile network, what happens when the payment response is lost?" The answer must name the engineering mechanism that handles it, or name it as an open risk.

An edge case with no engineering consequence gets one line of coverage, then move on.

## Four edge categories

- **Environment & access** — device, network quality and offline, locale, timezone, language, accessibility. What does the primary user actually have at the moment of failure?
- **Behaviour & state** — first-time vs expert, abandoned flow, double click, return after a long gap, recovery after an error. What state is left behind when they leave?
- **Trust & safety** — adversarial users, fraud, privacy, consent, data exposure. What can the customer see or do that they should not?
- **Stakeholder conflicts** — buyer vs user vs operator vs admin. Whose need wins when they pull against each other?

Contractual constraints are out of scope here — do not add a fifth category.

## 1. Trade-offs

No universally best database, architecture, or framework — only a choice that fits this problem, team, budget, and requirements.

- Relational store: relationships, transactions, rules that protect data. Document store: flexible structure. Redis: fast access to frequently requested data, added for a specific reason.
- Every addition buys a new maintenance question: cache expiry, invalidation when the source changes, behaviour when the cache is unavailable. A queue buys background work and costs retries, duplicate messages, ordering, and worker-crash handling.
- Monolith: one deployable unit, easier to build, test, operate for a small team. Microservices: independent deploy and scale, paid for with network calls, partial failures, distributed data, operational load.
- Good answer shape: what it improves, what it makes harder, why the balance fits here. Red flag: a technology chosen by popularity, with no named cost.

## 2. Failure handling

On a laptop the database is up and APIs respond. In production a database is temporarily unreachable, an API is slow, a connection drops mid-operation. These are normal conditions.

- Partial failure: one part of a larger operation succeeds while another fails or is uncertain. Email down after payment succeeds → don't cancel the order; send later. Payment response missing → must not assume the charge failed or succeeded; reconcile it.
- Mechanisms: timeouts (never wait indefinitely), limited retries only when repeating is safe, exponential backoff, jitter so clients don't retry in lockstep, circuit breaker to stop hammering a failing service, dead-letter queue for messages that fail repeatedly.
- Red flag: retry storms during an outage (extra traffic prolongs it), or retrying a side effect like charging a card without idempotency.

## 3. Idempotency

Repeating the operation has the same intended business result as doing it once. Setting a name to "James" ten times leaves "James"; charging a card ten times does not.

- Duplicates arrive from double clicks, dropped mobile connections, service retries, load-balancer replays after timeout, or a provider that processed the charge but lost the response.
- Idempotency key: a unique id for one logical operation (the payment attempt for a particular order). On replay, return the recorded result or status instead of starting a second charge.
- Store what the key represents (request details, operation status). Reusing a key for a different amount or order must be rejected, not treated as the original.
- Two identical requests can arrive simultaneously: claiming the key must be atomic in the database, so only one request owns it.
- Red flag: "the code only runs once" — wrong target. Correctness under repeated processing is the target. Applies to payments, order creation, inventory updates, subscriptions, message processing.

## 4. Concurrency

Requests overlap in production even though code reads as sequential.

- Race condition: result depends on which operation wins. One item in stock, two buyers both read 1 before either writes, both confirm → sold something unavailable. A check followed by a separate update leaves a gap.
- Protect the rule where the data lives: transaction, atomic update that succeeds only if stock still exists, lock, version number that detects change, or a constraint that prevents invalid data.
- Contention dictates strictness: a heavily contested ticket or last item needs tighter coordination than a rarely edited profile field.
- Lost updates: one change overwrites another. Deadlocks: transactions wait on resources held by each other. An in-memory lock on one server cannot coordinate other servers — the shared database or a coordination system must enforce it.
- Red flag: relying on timing, or "we check then update so it's fine".

## 5. Observability

Unable to tell what the system is doing, engineers guess. Logs record events (order received, payment started, provider timed out) — structured, correlated by a shared id, free of passwords, tokens, credentials. Metrics show behaviour over time: arrival rate, failures, latency, CPU/memory, queue depth. Traces follow one request across services.

- Look beyond averages: a healthy mean can hide a small group waiting seconds. Use P95 and P99.
- A 2-second checkout trace should show how much time went to the API, inventory, provider, and database — pointing at the actually slow part.
- Ask: how is a failed payment detected? Which metric says the queue is falling behind? Can one request be followed across services? What triggers an alert and who responds?
- Red flag: "we'll add logging later", or alerts with no named responder.

## 6. Backward compatibility

An API is a contract with the web app, mobile app, partners, and internal services. Renaming `name` to `full_name` leaves the backend working and breaks the web app.

- Prefer changes old consumers tolerate: add an optional field rather than rename or remove. Breaking changes need a migration path, versioning, gradual deprecation, and contract tests. Watch usage to learn when an old field is truly unused.
- Database rename in stages: add the new column keeping the old; make the app work with both; move data and switch to the new; confirm no active version needs the old; remove it later.
- Software is never updated everywhere at once — old mobile apps and differently scheduled services persist.
- Red flag: finding out who depends on an interface *after* changing it.

## 7. Technical debt

Extra effort future changes require because of earlier decisions. Usually a shortcut with a good reason (tight deadline, uncertain requirement, small solution sufficient) whose cost is then ignored.

- A single service handling payments, orders, email, and data access works at first; later a payment change affects order creation, tests need unrelated dependencies, developers avoid touching it.
- Signs: duplicated logic, tight coupling, weak tests, outdated dependencies, missing operational procedures, code nobody understands well enough to change safely. Cost shows up as slower, riskier work — harder bug isolation, longer features, difficult security updates.
- Not every shortcut must go, and a rewrite is not the default: sweeping rewrites introduce new problems while old behaviour stays poorly understood.
- Prioritize debt that causes repeated incidents, blocks important work, creates security or reliability risk, or makes common changes unusually hard. Pay down in small steps: tests around existing behaviour, separate one responsibility, replace a risky dependency, document a decision.
- Red flag: "we'll clean it up after launch" with no named trigger or owner.

## 8. Graceful degradation

Not every dependency failure should take down the application.

- Recommendations can disappear while browse and checkout continue. Search suggestions can be unavailable while ordinary search works. Email confirmation can be queued. Payments and authentication are different: never claim an unknown payment succeeded, never bypass login because the identity provider is down.
- Fallbacks: popular items instead of personalised recommendations; recently retrieved cache if stale data is safe; circuit breaker to stop repeated calls; bulkhead so one feature cannot consume all connections or worker threads; background jobs for non-critical work.
- Start by deciding which features are essential and what safe behaviour looks like when each dependency fails.
- Red flag: a fallback that preserves appearance but violates correctness or security.

## Worked example: one order

Trade-offs shaped storage and service boundaries. Failure handling defines behaviour when the payment provider slows. Idempotency protects a repeated request. Concurrency stops two customers buying the last item. Observability locates the slow step. Backward compatibility lets the API evolve without breaking apps. Debt management keeps the order system changeable. Graceful degradation lets optional features fail without stopping checkout.

Customer framing: a first-time buyer on a flaky mobile connection is the primary user; a returning buyer and a support operator are variants. The journey catches the lost payment response as the moment of uncertainty — handled by idempotency and reconciliation, never by assuming success. The eight lenses are then walked with that buyer in mind. The closing ledger records buyer → lost payment response → reconcile before confirmation.

The habit to instil: whenever code depends on something else, ask what if it's slow, fails halfway, arrives twice, two users change the same data, who depends on this interface, and how we'll know there's a problem.
