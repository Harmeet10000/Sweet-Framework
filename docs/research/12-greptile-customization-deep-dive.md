# Deep Research: Customizing Greptile for a Documentation-Heavy Repository — Dashboard + CLI, Context Feeding, and the Markdown Question

**Project context:** sweet (Harmeet10000/Sweet-Framework, Greptile org HellSpace) is a docs-heavy Mojo API framework: `.kiro/specs/*` engineering specifications and `docs/research/*` evidence reports outnumber code. Research date: 2026-11-29.

## Executive Summary

Greptile's customization surface is large and split across three systems: the **dashboard** (org/team defaults: review tier, strictness, filters, tier rules, auto-approve with risk definitions, Memory → Custom rules and File context, Repo Clusters, TREX settings, billing/usage), **repo files** (`.greptile/config.json` + `rules.md` + `files.json`, or the legacy root `greptile.json`), and the **CLI** (v3.8.0: `review` with `--plus/--apex/--instructions/--json/--diff`, `config` to inspect effective merged config, `trex simulate`/`flows`, `environment build` for TREX sandboxes, `skills install`, `init`, `onboard`, `settings`). File-level and dashboard systems are deliberately separate: settings from files override the dashboard, rules from both apply, and only dashboard rules are visible in the dashboard UI. Customization precedence is closest-config-wins with additive rules.

**The markdown verdict is yes, with nuance.** Greptile reviews `.md` files as first-class diff content by default: the official docs list `*.md` as a *recommended ignore pattern* (pointless unless markdown is otherwise reviewed), an official "RFC and documentation review" recipe exists for docs-only PRs, and — the strongest evidence — on a real docs-only pull request (morluto/rea #7101, a README translation), the `greptile-apps[bot]` posted P1/P2 inline comments **on the `.md` files themselves**, including a markdown fix suggestion. However, the three comment types (`logic`, `syntax`, `style`) are code-oriented, so high-quality docs review must be driven by instructions and scoped rules — exactly what sweet's config already does.

**The OSS program is officially the "Open Source Program"** ("Free for OSS projects" on the pricing page). Eligibility: a public GitHub/GitLab repo with an OSI-approved license that is a community project, not part of a commercial product (the open-source page FAQ also mentions ≥50 stars); activation is a form at greptile.com/pricing/open-source completed by a repo owner/admin. Per the official FAQ it grants "free access to all Greptile features, including AI code reviews, Plus and Apex reviews, and TREX runtime testing" — i.e., above the Starter plan's 1 developer / 50 credits/month. **No official document states the OSS plan's credit number or whether CLI reviews are included**; billing docs only say the *free (Starter) plan* excludes CLI reviews, which is consistent with the error sweet saw. The owner's reported CLI failure ("The free plan includes PR reviews only. Upgrade to run CLI reviews.") matches a Starter/trial-expired state, not necessarily an enrolled-OSS state — verifying that HellSpace actually carries the OSS plan is a required next step.

## Key Findings

1. **Three customization systems with defined precedence.** Nested `.greptile/` (per-directory) > root `.greptile/` > `greptile.json` (ignored if `.greptile/` exists) > dashboard org defaults. Settings override; rules from dashboard + files all apply; a file config can disable a dashboard/parent rule by ID. ([Customization Overview](https://www.greptile.com/docs/code-review/customization-overview), [Custom Standards](https://www.greptile.com/docs/code-review/custom-standards))

2. **Review tiers (effort) are: Base = 1 credit, Plus = 3, Apex = 10, Auto = picks per PR (you pay for what ran).** Set via dashboard (Settings → Code Review → Greptile Review Configuration → Default review tier), via `effort` in `.greptile/config.json` (`base|plus|apex|auto`), via tier rules (first-match wins; recommended: Apex for PRs into `main`/`production` and for >30 files changed), or per-PR via `@greptileai review this at apex` (can raise, never lower). ([Review Tiers](https://www.greptile.com/docs/code-review/review-tiers), [Billing](https://www.greptile.com/docs/account/billing-seats))

3. **CLI reviews exist and cost the same as PR reviews, but are plan-gated.** Official docs: "CLI reviews cost the same as pull request reviews. The free plan doesn't include them," and CLI onboarding's troubleshooting: "CLI reviews require an active trial or a paid plan; the free plan includes pull request reviews only." Without `--plus`/`--apex`, CLI reviews run at Base regardless of configured tier; unavailable tiers fail rather than fall back. ([Billing](https://www.greptile.com/docs/account/billing-seats), [CLI Onboarding](https://www.greptile.com/docs/code-review/cli-onboarding), [Greptile CLI](https://www.greptile.com/docs/code-review/greptile-cli))

4. **The real CLI (v3.8.0, verified locally in this environment) exposes more than the docs page shows:** `review` (`-b/--branch`, `--resume`, `--include`, `--instructions`, `--plus/--apex`, `--json`, `--agent/--text`, `--diff/--layout`, `--context`, `--width`), `review show/status`, `config [path]` (prints the effective merged config — the fastest way to verify rules land), `init` (enable repo; needs OAuth, not API key), `onboard`, `settings`, `fix`, `update`, plus **`trex simulate`/`trex flows`** (TREX simulations need an active environment build) and **`environment`** (`setup-script`, `setup-instructions`, `network-policy`, `env-var`, `build`, `log`, `invalidate`, `blockers`, `delete`; repo-admin required) and **`skills`** (`list/install/update` — fetches Greptile's agent-skill catalog into `.agents/skills`). (`greptile --help` on the installed CLI; [TREX docs](https://www.greptile.com/docs/trex/overview))

5. **Agent skills are Claude Code skills, not review settings.** Greptile ships `check-pr`, `cli-review`, and `greploop` at [github.com/greptileai/skills](https://github.com/greptileai/skills) (`npx skills add greptileai/skills -g`), and the CLI's `greptile skills install` pulls a Greptile-authored catalog. `cli-review` runs `greptile review --json` pre-PR; `greploop` loops fixes until 5/5. None of these change plan entitlements; they consume the same credits. ([Agent Skills](https://www.greptile.com/docs/mcp/skills))

6. **Markdown IS reviewed.** Primary evidence: on docs-only PR [morluto/rea#7101](https://github.com/morluto/rea/pull/7101) (3 files, +185/−2, all markdown), `greptile-apps[bot]` left severity-badged inline comments on `README.md`, `docs/readme/README_hi.md`, and `.github/pull_request_template.md`, including a ```suggestion``` block on markdown content (verified via GitHub API). Official corroboration: the docs list `*.md — Documentation` among "common patterns to ignore" for reviews (opt-out implies default-on), and an official recipe is dedicated to reviewing RFCs/design docs in PRs. ([Controlling Nitpickiness](https://www.greptile.com/docs/code-review/controlling-nitpickiness), [Tips & Recipes](https://www.greptile.com/docs/code-review/tips-recipes))

7. **Markdown quality-of-review is instruction-driven.** Comment types are only `logic`/`syntax`/`style`; there is no "docs" category. To get substantive docs review you feed context and rules: `instructions` string, `rules[]` with glob scope, `rules.md` (free-form markdown passed whole to the reviewer), `files.json` (point the reviewer at architecture docs/specs — official examples literally use `docs/architecture.md` and `docs/auth-flow.md`), dashboard Memory → Custom rules (Rule type) and File type context (supports Markdown/plaintext/YAML/JSON — e.g., `docs/style-guide.md`, `CONTRIBUTING.md`), and CLI onboarding auto-imports `CLAUDE.md`, `AGENTS.md`, `.claude/rules/**/*.md`, `.cursorrules`, `.cursor/rules/**/*.mdc` as org-wide custom context. ([Custom Standards](https://www.greptile.com/docs/code-review/custom-standards), [File Reference](https://www.greptile.com/docs/code-review/greptile-config-reference), [CLI Onboarding](https://www.greptile.com/docs/code-review/cli-onboarding))

8. **Indexing covers everything; ignoring is review-only.** `ignorePatterns` (gitignore syntax, newline-separated) skips files **during PR review only** — "Greptile will still index them." Docs even warn indexing non-code (e.g., large binaries) can error and to contact support. The indexer also treats markdown as knowledge: PRs' repo docs (README/specs) are indexed into the codebase graph and the auto-built Knowledge Base read on every review. ([Controlling Nitpickiness](https://www.greptile.com/docs/code-review/controlling-nitpickiness), [Knowledge Base](https://www.greptile.com/docs/how-greptile-works/knowledge-bases))

9. **Large-PR behavior: no official numeric cap today, but a real-world skip-and-tag bypass.** The config reference states "Previously saved review and auto-approval file limits no longer apply"; third-party comparisons note "No hourly or file-count cap in its docs. You pay per review instead." Yet a third-party skill entrypoint (greploop-apps, Oct 2026) exists specifically "when the normal trigger refuses a large PR" — i.e., tag `@greptile-apps`/`@greptileai` to force review. Official troubleshooting only recommends splitting large PRs and using `ignorePatterns` for generated files. Sweet's skipped 145-file/+21.7k PR is consistent with an auto-review refusal; a comment trigger is the documented manual path. ([File Reference](https://www.greptile.com/docs/code-review/greptile-config-reference), [Troubleshooting](https://www.greptile.com/docs/troubleshooting/common-issues), [greploop-apps registry](https://tessl.io/registry/skills/github/michaelshimeles/skills/greploop-apps), [cubic.dev comparison](https://www.cubic.dev/blog/greptile-review))

10. **The OSS program is called the "Open Source Program."** Official eligibility: "Public GitHub or GitLab repositories with an OSI-approved license... a community project that is not part of a commercial product" (FAQ adds "at least 50 stars"). Activation: submit the repository URL at [greptile.com/pricing/open-source](https://www.greptile.com/pricing/open-source); "A repository owner or administrator with permission to install apps must complete the application and setup" — the form funnels to the Greptile dashboard. Grant per FAQ: "free access to all Greptile features, including AI code reviews, Plus and Apex reviews, and TREX runtime testing." ([Open Source page](https://www.greptile.com/open-source), [Pricing](https://www.greptile.com/pricing))

11. **Starter (free) is explicitly 1 active developer / 50 credits / month / unlimited repos; credits reset monthly, no rollover, no overage charges (marketplace listing).** Pro is $1/credit shared org-wide; the GitHub Marketplace listing carries only Starter — "Paid plans and usage are billed by Greptile outside GitHub Marketplace." ([Pricing](https://www.greptile.com/pricing), [Marketplace](https://github.com/marketplace/greptile-apps), [Changelog 2026-06-29](https://www.greptile.com/changelog))

12. **Learning/memory is automatic but slow, and partially dashboard-gated.** 👍/👎 reactions, replies ("@greptileai this is intentional — …"), and commit/addressed-rate analysis tune comments over 2–3 weeks; after ~10 PRs Greptile proposes "Suggested rules" an admin must approve. Memory → Custom rules is the dashboard home; MCP `create_custom_context` can create rules from the IDE (create-only; deactivate in dashboard). Learning & custom context are listed as Pro-plan features on the pricing page. ([Memory and Learning](https://www.greptile.com/docs/how-greptile-works/memory-and-learning), [Custom Standards](https://www.greptile.com/docs/code-review/custom-standards), [MCP Custom Context](https://www.greptile.com/docs/mcp/custom-context))

13. **Auto-approve is beta and fits docs repos.** Requires the confidence-score section; approves only clean 5/5 PRs under a risk ceiling — "Low: docs, tests, styling, small code changes" is the recommended setting. Risk *definitions* (natural language) are dashboard-only ("not read from `.greptile` files, so a PR cannot change them"); `autoApprove.filters` (excludePaths etc.) live in config; merging is strictest-wins and policy is read from the PR's **base branch**. ([Auto-approve](https://www.greptile.com/docs/code-review/auto-approve-prs), [File Reference](https://www.greptile.com/docs/code-review/greptile-config-reference))

14. **Context feeds beyond the repo:** `context.repos` in config (owner/repo, same SCM host) and dashboard **Repo Clusters** (≥2 repos, ≤20 GB total, suggested by shared contributors; Greptile reads up to 7 related repos per review). Jira/Linear integrations pull tickets as context. PR-body text and `@greptileai <instruction>` comments act as per-review instructions; `greptile review --instructions "…"` behaves "like an `@greptile` comment." ([Cross Repo Context](https://www.greptile.com/docs/code-review/cross-repo-context), [Developer Essentials](https://www.greptile.com/docs/code-review/developer-essentials), [Greptile CLI](https://www.greptile.com/docs/code-review/greptile-cli))

15. **Knowledge Base is free context maintenance.** Greptile auto-builds per-repo living docs (index, per-area docs, reverts section) and "reads it on every review"; editable by the team and readable via MCP. Rollout is per-organization — "ask your Greptile contact if you need it enabled." This is the single highest-leverage mechanism for a docs-heavy repo: sweet's own markdown corpus becomes reviewer context automatically. ([Knowledge Base](https://www.greptile.com/docs/how-greptile-works/knowledge-bases), [Changelog 2026-08-25](https://www.greptile.com/changelog))

## Detailed Analysis

### A. Dashboard customization surface (verified paths)

| Area | Dashboard location | What it controls |
|---|---|---|
| Default review tier (Base/Plus/Apex/Auto) | Settings → Code Review → Greptile Review Configuration | Org-wide tier; teams inherit and can override |
| Tier rules | Same page, under **Review tier** | First-match rules using any filter (label, target branch, file path, files-changed) to raise tier |
| Strictness | Settings → Code Review → **Greptile Comments** → Strictness Level | Low/Medium/High comment threshold (config equivalent: `strictness` 1–3) |
| Automatic reviews / drafts | Greptile Review Configuration → Automatic reviews; "Review draft pull requests" toggle | Never / on open / on push / all events; draft handling |
| Filters | Greptile Review Configuration → **Filters** rules | Labels, authors (bot exclusion), branches, keywords; a PR is reviewed when any allow-rule matches |
| Custom rules | **Memory → Custom rules** → Add Context → Rule | Specific, measurable rules with glob scope; Usage + Addressed Rate columns; suggested rules after ~10 PRs |
| File context / style guides | Memory → Custom rules → Add Context → **File** | Point at repo docs (`docs/style-guide.md`, `CONTRIBUTING.md`); Markdown/plaintext/YAML/JSON |
| Cross-repo context | **Memory → Cross-repo context** → Create Repo Cluster | Group related repos as read-only review context |
| Auto-approve | Settings → Code Review → **Auto-approve PRs** | Toggle, risk ceiling (Low for docs), **Risk definitions** (dashboard-only), Only-certain-PRs filters |
| TREX | Settings → Agent Config → TREX | Enable, When-runs (Always/Sometimes + rules), on-demand `@greptileai trex`, live progress, TREX auto-approve |
| Billing/usage | Settings → Billing, Settings → Usage | Buy credits, automatic recharge, per-developer credit usage |
| Org/team hierarchy | Settings → Organization; team pages | Inheritance & sync (reset team to org defaults) |

### B. CLI surface by plan

All CLI commands authenticate the same way (`greptile login` OAuth, or `GREPTILE_API_KEY` for CI); API keys cannot onboard or enable repos. Documented plan gates:

| Capability | Starter (free) | Pro/paid | OSS program |
|---|---|---|---|
| PR auto-review + `@greptileai` triggers | Yes (credits) | Yes | Yes ("all features") |
| `greptile review` (CLI) | **No** ("free plan includes PR reviews only") | Yes | **Unverified** — docs silent; FAQ's "all features" suggests yes; test post-activation |
| `--plus` / `--apex` tiers | No (CLI reviews absent) | Yes | Yes per OSS FAQ ("Plus and Apex reviews") |
| TREX runs | Gated behind CLI/credits | Yes (3 cr/run) | Yes per OSS FAQ |
| Learning & custom context, cross-repo, analytics | Listed as Pro features on pricing page | Yes | Not itemized; "all features" implies yes |

CLI workflow value for sweet: `greptile review` pre-push on a branch, `--json` for scripted checks, `greptile config [path]` to prove a rule/scope actually resolves, `greptile review --instructions "focus on spec consistency"` for one-off docs passes, `evaluate-with-CLI` patterns to re-review merged PRs (e.g., the skipped 145-file PR) against any tier.

### C. Context mechanisms (how to feed Greptile more)

1. **`.greptile/config.json` `instructions`** — concatenated across parent configs when cascading; sweet already carries a long ground-truth instruction block.
2. **`rules[]`** — structured, glob-scoped, severity-rated, disableable by `id`; sweet has 5 spec-quality rules.
3. **`rules.md`** — whole-file prose rules scoped to the directory; ideal for documentation standards that don't fit JSON.
4. **`files.json`** — official examples point the reviewer at `docs/architecture.md`, OpenAPI specs, auth-flow docs; `scope` limits which reviews include each file; parent lists accumulate.
5. **Dashboard Memory → Custom rules (Rule + File types)** — org/team-wide, no commit needed, applies in 2–3 minutes.
6. **`context.repos` / Repo Clusters** — cross-repo read-only context (≤7 repos/review).
7. **PR text + comments** — PR description is context; `@greptileai <instruction>` steers a review (e.g., "review this RFC for completeness"); replies teach the memory system.
8. **Knowledge Base** — auto-generated, read every review, no setup.
9. **Jira/Linear** — tickets/issues as context (Pro integrations).
10. **CLI onboarding rules import** — CLAUDE.md/AGENTS.md/.cursor rules become org-wide custom context automatically.

### D. The markdown verdict, evidence-ranked

| Evidence | Strength | Finding |
|---|---|---|
| Bot inline comments on `.md` files in a docs-only PR (GitHub API, morluto/rea#7101) | **Direct/primary** | Markdown diffs get severity-badged, file-anchored comments incl. suggestions |
| Official "RFC and documentation review" recipe | **Official** | Docs-only PRs are a supported workflow, driven by `@greptileai` prompts |
| `*.md` listed as common **ignorePatterns** entry | **Official (implication)** | Markdown is reviewed by default; excluding it is opt-in |
| `ignorePatterns` affects review, not indexing | **Official** | Markdown is always indexed into codebase context |
| `files.json`/dashboard File-context examples reference `docs/*.md` | **Official** | Markdown is a first-class *context input* |
| commentTypes = logic/syntax/style only | **Official (limitation)** | No docs-specific category; docs review quality depends on your instructions/rules |
| Any official statement that docs are ignored | **None found** | Docs are silent on exclusion; nothing supports "Greptile skips .md" |

**Verdict: Greptile indexes and reviews markdown files by default.** For a docs-heavy repo the risk is not exclusion but *shallowness* — generic logic/syntax framing — unless instructions, scoped rules, and docs-as-context (files.json, Knowledge Base) are configured. Sweet already does most of this.

### E. OSS/plan mechanics and credit math

- Costs: Base 1 / Plus 3 / Apex 10 credits; TREX +3/run (charged only if a flow reaches pass/fail); only completed reviews spend credits; CLI reviews bill identically; excluded authors (bots) spend nothing.
- Starter: 50 credits/month, 1 active developer — roughly 50 Base or 16 Plus or 5 Apex reviews/month before pausing.
- OSS program: application-gated; free access to all features per FAQ — effectively removes the credit ceiling for eligible repos, but **no numeric grant is published**. If HellSpace is enrolled, Plus/Apex on every docs PR is cost-free; if it is not (or the app lapsed), sweet is on Starter and will see CLI errors and credit pauses.
- Discrepancy to resolve: the open-source FAQ mentions ≥50 stars; the application page asks only OSI-license + community-project + owner/admin. Sweet-Framework's star count may matter at review time.

### F. Ready-to-apply sweet setup

Current state (read from `/home/harmeet/Desktop/Projects/sweet/.greptile/config.json`): strictness 2; commentTypes logic+syntax; autoReview open+push; long ground-truth `instructions`; 5 scoped rules (spec-evidence-citation, invariant-id-consistency, mojo-120-vocabulary, cross-spec-contradictions, research-claims-labeled); `files.json` present. No `effort`, no `ignorePatterns`, no `rules.md`.

1. **Confirm plan identity first.** Open app.greptile.com → Settings → Billing: check whether HellSpace shows the Open Source Program (or a credit balance beyond Starter). If not, apply at greptile.com/pricing/open-source (owner/admin action). Then retry `greptile review` on a scratch branch — that single test resolves the OSS-CLI question empirically.
2. **Add `"effort": "auto"`** to root `.greptile/config.json` (OSS makes tier spend moot; Auto gives Base on small PRs, Apex on big spec merges). On a paid/paid-like plan, add a dashboard tier rule: Files changed > 30 → Apex, targeting exactly the PR size that was skipped.
3. **Recover the skipped 145-file PR:** comment `@greptileai review this at apex` on it (comment triggers force a review; a tier request raises the tier). If the org is still Starter, expect the review to consume the monthly credits quickly — another reason to confirm OSS status first.
4. **Add `.greptile/rules.md` at repo root** for prose documentation standards that JSON rules express poorly (e.g., "specs must state non-goals; research reports must carry a Sources section with one-line notes; estimates must state assumptions").
5. **Extend `files.json`** with the documents the reviewer should always read: `docs/research/09-speckit-constitution-customization.md` (constitution), `docs/supported-environments.md`, the memory/scheduler specs — scoped so each review pulls only relevant ones.
6. **Do NOT add `*.md` to ignorePatterns** for sweet — markdown is the product here. Reserve ignorePatterns for generated/vendor content (`**/vendor/**`, lockfiles) per official recommendations.
7. **Dashboard homework (org admin):** Memory → Custom rules for cross-repo Mojo conventions; check Memory → Cross-repo context for a Sweet-adjacent cluster if a second repo exists; Settings → Code Review → Auto-approve PRs with risk ceiling **Low** so docs/test PRs self-approve after a clean 5/5; verify Knowledge Base generation for Sweet-Framework (ask Greptile support if it isn't present — rollout is per-org).
8. **Train the memory:** 👍/👎 and "this is intentional because…" replies on spec reviews; expect adaptation in 2–3 weeks; approve suggested rules after ~10 PRs.
9. **CLI habits:** `greptile config .kiro/specs/sweet-memory/…` to verify rule scoping; `greptile review --instructions "audit this spec package against constitution Principle XIII"`; `greptile trex flows`/`environment build` only if runtime validation is wanted (needs a runnable environment — probably low value for a planning-heavy repo).
10. **Optionally install agent skills:** `npx skills add greptileai/skills -g` (check-pr / cli-review / greploop) to automate the fix-loop on docs PRs.

## Contrarian Views And Risks

- **"All features free" is a marketing FAQ, not a contract.** The OSS page lists AI code reviews, Plus/Apex, and TREX — it never says "unlimited credits" or "CLI included." Treat OSS scope as unverified until tested or confirmed by support (support@greptile.com).
- **OSS eligibility is discretionary.** "Qualify" language plus the 50-star FAQ line mean approval isn't guaranteed for a young repo; the application requires owner/admin action, and the grant could be revoked for commercialization.
- **Markdown review is real but not magic.** Without docs-specific instructions the reviewer applies code heuristics (logic/syntax/style) to prose; the official recipe relies on explicit `@greptileai` prompts. Sweet's config compensates, but the single-data-point bot review came from a repo with its own conventions — depth on sweet's specs is unproven.
- **Large-PR claims rest on thin official ground.** No current doc states a file-count cap; the "previously saved limits no longer apply" note and third-party "refuses a large PR" wording conflict in recency. The tagging bypass is well-attested informally (community skills, the Developer Essentials "failed → tag @greptileai to retry") but never formally documented as a file-count override. Other causes for a skipped big PR exist: credits exhausted mid-cycle, draft state, filters, or the review failing silently.
- **Dashboard ≠ files drift.** Rules live in two systems; a dashboard rule can silently duplicate or contradict `.greptile/` rules, and repo-level rules never appear in the dashboard. `greptile config [path]` is the only ground truth.
- **Credits pause, not bill.** When credits run out "new reviews pause until you add more" — on Starter a 145-file Apex-style re-review could burn a month's allowance in one PR.
- **Auto-approve on a docs repo can rubber-stamp.** Risk "Low" is designed for docs/tests, but the risk level comes from *what the change does*, not paths; natural-language risk definitions are dashboard-only and could mis-scope spec merges if written loosely.
- **`ignorePatterns` won't reduce indexing cost** — large or odd files still index and can cause indexing errors; only support can help there.

## Open Questions

1. Does the Open Source Program include CLI reviews and what is its actual credit allowance? (Docs silent; FAQ implies "all features"; needs a `greptile review` test post-activation or a support email.)
2. Is HellSpace currently enrolled in the OSS program at all, or is sweet on Starter with an expired 14-day trial? (Billing page shows the truth.)
3. What was the actual numeric auto-review file/size cap that skipped sweet's 145-file PR, and was it removed by the "file limits no longer apply" change? (No official threshold published.)
4. Does Knowledge Base generation cover Sweet-Framework, given per-org rollout? (Check the dashboard or ask support.)
5. Does the ≥50-star OSS FAQ criterion still apply, given the application page omits it?
6. Does `@greptileai review this at apex` spend credits on Starter if credits are insufficient — fail or partial? (Unverified.)

## Sources

1. https://www.greptile.com/docs/llms.txt — full docs index; map of all 60+ doc pages.
2. https://www.greptile.com/docs/code-review/customization-overview — three systems, precedence, dashboard vs files.
3. https://www.greptile.com/docs/code-review/review-tiers — Base/Plus/Apex/Auto credits, tier rules, `--plus/--apex`, `@greptileai … at apex`.
4. https://www.greptile.com/docs/code-review/greptile-cli — CLI flags, `config`, `settings`, command reference (v3.2.3-era).
5. https://www.greptile.com/docs/account/billing-seats — credit prices; "CLI reviews… the free plan doesn't include them"; bot exclusion.
6. https://www.greptile.com/docs/code-review/custom-standards — Memory → Custom rules UI, File context (Markdown), suggested rules, permissions.
7. https://www.greptile.com/docs/code-review/controlling-nitpickiness — strictness, commentTypes, `*.md` ignore recommendation, ignorePatterns review-vs-indexing, triggers.
8. https://www.greptile.com/docs/code-review/greptile-config-reference — full config.json/rules.md/files.json schema; "file limits no longer apply"; auto-approve merge semantics.
9. https://www.greptile.com/docs/code-review/cross-repo-context — Repo Clusters, 20 GB cap, context.repos priority.
10. https://www.greptile.com/docs/how-greptile-works/knowledge-bases — auto-built KB read on every review.
11. https://www.greptile.com/docs/how-greptile-works/memory-and-learning — reactions, commit-based learning, auto-generated rules.
12. https://www.greptile.com/docs/code-review/developer-essentials — @greptileai triggers, draft PRs, retry by tagging, review durations.
13. https://www.greptile.com/docs/troubleshooting/common-issues — large-PR guidance, filters, tier-overrun debugging.
14. https://www.greptile.com/docs/code-review/tips-recipes — official "RFC and documentation review" recipe; targeted partial reviews.
15. https://www.greptile.com/docs/code-review/cli-onboarding — AI rules import list; "CLI reviews require an active trial or a paid plan."
16. https://www.greptile.com/docs/code-review/evaluate-with-cli — reviewing merged PRs; JSON contract; plan note.
17. https://www.greptile.com/docs/trex/overview — TREX pricing (3 cr), on-demand `@greptileai trex`, environment requirement.
18. https://www.greptile.com/docs/mcp/skills — check-pr/cli-review/greploop skills and install.
19. https://www.greptile.com/docs/mcp/custom-context — MCP rule create/search; dashboard-only deactivation.
20. https://www.greptile.com/docs/code-review/auto-approve-prs — risk levels ("Low: docs…"), dashboard-only risk definitions, filters.
21. https://www.greptile.com/docs/code-review/first-pr-review — review anatomy, confidence scores, section toggles.
22. https://www.greptile.com/docs/introduction — "All languages supported."
23. https://www.greptile.com/open-source — OSS FAQ: eligibility (OSI license, ≥50 stars), "free access to all Greptile features, including Plus and Apex… and TREX."
24. https://www.greptile.com/pricing — Starter/Pro/Enterprise; credit math; "Free for OSS projects" panel; startup discount.
25. https://www.greptile.com/pricing/open-source — the application form (repo URL, owner/admin, community-project confirmation).
26. https://www.greptile.com/changelog — Starter launch (2026-06-29), Review Tiers (2026-09-25), KB (2026-08-25), CLI onboarding rules import (2026-07-15), auto-approve beta (2026-06-26).
27. https://github.com/marketplace/greptile-apps — Starter-only listing; credits reset monthly, no rollover; paid billing outside GitHub.
28. https://www.greptile.com/cli — CLI marketing page (14-day trial framing).
29. https://github.com/morluto/rea/pull/7101 (via GitHub API, review comments) — greptile-apps[bot] inline P1/P2 comments on `.md` files in a docs-only PR; primary markdown evidence.
30. https://tessl.io/registry/skills/github/michaelshimeles/skills/greploop-apps — third-party entrypoint "when the normal trigger refuses a large PR" (tagging bypass).
31. https://www.cubic.dev/blog/greptile-review — independent credit/pricing analysis; "no file-count cap in docs."
32. https://repowise.dev/blog/comparisons/greptile-pricing — independent OSS/plan summary (Nov 2026).
33. https://raw.githubusercontent.com/greptileai/skills/main/skills/greploop/SKILL.md — official greploop skill source (bot handle `greptile-apps[bot]`).
34. Local: `greptile --help` / `trex --help` / `environment --help` / `skills --help` / `init --help` / `whoami` on installed CLI v3.8.0 — verified command surface beyond docs.

## Rerun Inputs

workflow: firecrawl-deep-research
topic: Customizing Greptile code review for a documentation-heavy repository (dashboard + CLI), context feeding, markdown-file review capability, and the Open Source Program plan mechanics
depth: thorough
output: markdown
owner_context: sweet project (Harmeet10000/Sweet-Framework, Greptile org HellSpace); OSS-maintainer license claimed; CLI review previously failed with "The free plan includes PR reviews only"; a 145-file/+21.7k PR was skipped by auto-review
searches: 7 Firecrawl searches (OSS plan, markdown review, large-PR skip x2, community markdown evidence, 50-file limit, OSS feature scope)
scrapes: 34 sources above via Firecrawl CLI (docs .md mirrors), plus 1 WebFetch and 1 web-reader fallback for a JS-rendered registry page, plus GitHub REST API for PR evidence
