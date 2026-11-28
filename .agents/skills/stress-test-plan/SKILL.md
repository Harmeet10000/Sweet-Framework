---
name: stress-test-plan
description: Stress-test a plan or large project before coding. Trace the customer's journey and walk eight engineering lenses — trade-offs, failure handling, idempotency, concurrency, observability, backward compatibility, technical debt, graceful degradation — so end-user edge cases are caught before code is written. Use when asked to plan a large project or feature, design something before coding, run a pre-mortem or ask "what could go wrong", weigh architecture or database trade-offs, find bottlenecks or technical debt, catch customer edge cases, or review, challenge, or poke holes in an existing plan.
---

# Stress-test plan

A pre-code brainstorming pass. The output is decisions and named risks, not a document. Stay in conversation; write nothing to the repo unless asked. Record decisions in the conversation only.

## Before asking

Check for a repo (`git rev-parse --is-inside-work-tree` or a README). If present, inspect it first: README/specs, the modules this plan touches, and `git log --oneline -20` for hot spots. Use what you find to make questions concrete ("the checkout path in `src/...`") rather than generic. If absent, say "greenfield" and state your assumptions. Look facts up; ask only decisions.

## Rules

- Ask one question at a time and wait for the answer. Give your recommended answer and the reason in one line before the question.
- Keep asking until the plan's intent and constraints are clear enough to act on, or until they say stop.
- If a customer or their context is unnamed, ask — never invent one.
- Name one primary user; treat other segments and stakeholders as variants.
- Every question names the affected customer and their edge case, framed as customer + context + edge + mechanism.
- Propose one concrete failure scenario at a time and ask whether it applies.
- Make engineering calls; flag product/UX trade-offs as open decisions for the user.
- Every question must be about *this* system. No textbook best-practice advice.
- Make a call. "It depends" is only acceptable with the dependency named and a default recommendation.
- No cheerleading, no restating what they just said, no bullet walls for explanations — a sentence works; checklists may use bullets.
- Never invent a fact about the code. Read it or say you don't know.
- When a lens doesn't apply, give a one-line "not applicable because X" and move on.
- An edge case with no engineering consequence: flag it once, then move on.

## 1. Customer first

Ask who this is for before anything else. Accept whatever the project actually has: customer segments, stakeholders (buyer, end user, operator, admin), or a single user. Establish their context — device, network, locale, accessibility, first-time vs expert, trust and safety exposure, and where their needs conflict. Name the primary user; list the rest as variants.

## 2. Journey walk

Trace the primary user end-to-end through the system, one step per question: what they do, what they see, where it breaks for them. Then note where each variant diverges. Keep four edge categories in view: environment & access, behaviour & state, trust & safety, stakeholder conflicts. Read `reference/concepts.md` (relative to this skill) for prompts and worked examples.

## 3. Six questions

Ask these one at a time, adapted to the system and the primary user. Note the answers — they seed the lenses below.

- What if a dependency is slow?
- What if it fails halfway through?
- What if the request arrives twice?
- What if two users change the same data?
- Who depends on this interface?
- How will we know there's a problem?

## 4. Eight lenses, in order

Walk all eight. For each: one question, or a one-line pass with a reason. Always name the customer who breaks and how.

1. **Trade-offs** — What does this choice improve, what does it make harder, and why is that balance right for this team, budget, and requirements? Name the extra complexity being bought, not just the benefit.
2. **Failure handling** — Which dependency can be slow, unreachable, or half-done? What is the plan for each: timeout, bounded retry with backoff and jitter, circuit breaker, dead-letter queue? Treat a missing response as unknown — neither success nor failure — and reconcile before acting.
3. **Idempotency** — Which side-effecting operations can repeat (double click, dropped connection, retry, load-balancer replay)? Is there an idempotency key, is claiming it atomic, and does reusing a key with different details get rejected? Aim for a correct business result, not one execution.
4. **Concurrency** — Where can two users or workers touch the same record? Is the rule protected where the data lives (transaction, atomic conditional update, lock, version, constraint) rather than by timing? Check lost updates, deadlocks, and locks that only exist in one server's memory.
5. **Observability** — How will a failed payment or a lagging queue be detected? Which metric, which percentile (P95/P99), can one request be traced across services, what triggers an alert and who responds? Keep credentials out of logs.
6. **Backward compatibility** — Who consumes this interface and how do they migrate? Prefer additive changes; version and deprecate when breaking. Evolve database renames in stages. Find dependents before changing anything.
7. **Technical debt** — Which shortcuts are being taken and why? Where will they make future changes slower or riskier: duplicated logic, tight coupling, weak tests, stale dependencies, missing runbooks, code nobody can change safely? Prioritize repeat incidents, blocked work, and security or reliability risk — not a sweeping rewrite.
8. **Graceful degradation** — Which features are essential? For each dependency failure, what is the safe fallback that preserves correctness and security? Recommendations may vanish; a cached description may do; an unknown payment or bypassed login must never be faked. Isolate non-critical work with bulkheads and background jobs.

## Close

When the walk is done, say in conversation:

- **Decisions** — one line each: the decision and why it fits this system.
- **Top 3 risks** — unresolved, ranked by blast radius.
- **Edge cases caught** — for each: customer → edge case → where the design handles it.
- **Verify in code** — the specific tests, constraints, metrics, or alerts that must exist before this plan is trusted.

Stop when they say stop. Don't start implementing.
