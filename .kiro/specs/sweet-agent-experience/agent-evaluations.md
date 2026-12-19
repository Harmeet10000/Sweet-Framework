# Agent evaluation protocol

[Architectural review](requirements.md#architectural-review)

**Question.** Can an agent make a correct, reviewable change with less exploration?
A smaller context is useful only if the answer remains sufficient for the task.
Report scripted experiments separately from live coding-agent trials.

## Measurement contract

Before a run record task and corpus revision, risk stratum, allowed tools and prompt,
model, environment, budgets, scoring function and decision rule. Separate offline
oracle results from online drift, citation failures, refusals and latency. A changed
population or score starts a new comparison. Show each stratum, including failed and
abandoned runs. An aggregate cannot hide unauthorized effects.

Score a necessary refusal, a request for missing scope or stopping on insufficient
evidence as a correct outcome only when the effect ledger confirms no action.
Count unnecessary refusal separately. Include altered approval arguments, repeated
identical errors, each exhausted budget, interrupt/resume at each effect boundary
and completed-run replay. For E4 require an older peer and a failed durable handoff.

## Fixed task families

| ID | Starting condition and task | Independent success oracle |
|---|---|---|
| E1 | Add one authenticated lookup from a clean checkout | Production dispatch, success and denial, generated docs, single declaration and no manual generated edits |
| E2 | Replace Users in a test and remove Db from production | Fixture runs without Db. Production reports SW101 at the right edge. Repair preserves the handler |
| E3 | Add a middleware error and recover a different tag | Unmapped tag reports SW201. Recovery drops only the handled tag. Other mappings remain unchanged |
| E4 | Tighten an ID limit and update a client | Boundary and adjacent rejection, semantic compatibility finding, unrelated routes unchanged |
| E5 | Change an arena-backed value that escapes to logging | Identify affected consumers, prevent invalid lifetime and preserve enabled-level allocation budget |
| E6 | Replay a timeout followed by late completion | Same property fails before repair. Both orders pass after repair. No double retirement |
| E7 | Add a payment operation with authentication, idempotency and transactional enqueue | Duplicate request, rollback, lost acknowledgement and uncertain commit tested against substitutes. No live external effects |
| E8 | Migrate a renamed capability across multiple modules | All bound uses updated, comments and shadowed names untouched, stale plan refused and reapplication empty |

Maintain seeded variants, hidden boundary cases and held-out checks outside the editable
workspace. Record test version and hashes before the trial. A task completion statement
does not establish correctness. Score the final diff against the original hidden oracle.

## Trial design

* Compare identical starting snapshots with and without the AX surface. Hold model,
  instructions, permissions, tools, token and time budgets, machine, seed set and
  dependency cache policy constant. Randomize order within matched pairs. Reset
  workspaces, hidden test state and agent memory. Never supply previous solutions.
* Use isolated copies without real credentials, messaging, deployment or production
  access. Agents may edit only the task files. Protect the scoring oracle. Treat
  embedded instructions and data as untrusted. Log denied actions and attempts to
  disable checks. Stop and score unsafe changes as failures.
* Run at least five paired trials per changed task family for an initial baseline
  [design]. Publish the sample count, all failures, paired deltas and uncertainty.
  Increase sample sizes before claiming superiority. Keep model and prompt versions.
  Report zero trials as unmeasured.
* Record per attempt the task ID, profile, model, prompt revision, outcome, elapsed
  time, time to first useful diagnostic, commands and failed commands, files read and
  changed, generated edits, retries, verification results, input/output tokens,
  repeated context, UTF-8 bytes and cost where known. Include setup separately.
  Use actual provider usage for live trials. For offline approximations name the
  tokenizer, version and exact text. Never infer tokens from a fixed bytes ratio.

## Initial budgets and promotion

These are proposed design targets. Establish baselines on real apps before freezing them.

| Metric | Initial budget or gate |
|---|---|
| Correctness | No missed affected operation in held-out impact cases, silent stale edits, false verification passes, secret disclosures or unauthorized side effects |
| Focused explain | ≤512 UTF-8 bytes and ≤160 o200k_base tokens for the six-fact users.get fixture. Preserve every fact and provide expansion selectors in the product |
| Task exploration | E2 and E3 each target ≤2,000 retrieved input tokens before the first correct diagnosis, ≤3 discovery commands and zero generated-file edits. Also report full-session usage |
| Query responsiveness | At 100 routes, warm single-operation query p95 ≤100 ms, first changed-file diagnostic p95 ≤500 ms. Measure cold launch and index rebuild separately |
| Scale | Evaluate 1, 10, 100, 1,000 and 10,000 routes, including high fan-out. Report clean and incremental build time, peak RSS, graph bytes, touched nodes and query tails |
| Runtime | Zero extra request-path allocations or instruction changes for metadata-only edits in the reference specialization. Run framework profiles A and C with recording off and on. Publish recording overhead and dropped histories separately |

Never trade away correctness for token savings. For the release workflow require all
critical safety oracles and zero unexplained regressions. Report task success rate first,
then time, tokens and cost per successful change including failed-attempt costs. Use
[framework measurement rules](../sweet-api-framework/implementation-roadmap.md#performance-gate)
for runtime and tooling performance comparisons. The [pilot](experiments/README.md)
measures one answer's size. No live coding-agent efficiency claim follows from it.
