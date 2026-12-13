# CodeRabbit for sweet: Document Reviews Without Billing Surprises

_Current as of November 2026._

## Executive Summary

- **Markdown Review Is Documented**: Official documentation explicitly asks CodeRabbit to check Markdown for clarity, accuracy, completeness, and outdated APIs -> use it for prose review, without assuming exhaustive factual verification. [12]
- **Your Organization State Matters**: An unmatched repository falls back to limited/free behavior; paid connected repositories gain learned context -> connect the actual repository, not merely your login. [20]
- **Free CLI Is Limited**: The plans table lists **3 CLI reviews per developer/hour** -> inspect `coderabbit usage` before planning repeated agent loops. [22][20]
- **Several Requested Names Are Incorrect**: The schema uses `chat`, not `chats`, and supports `quiet`, `chill`, and `assertive`, not `patrol` -> correct these before deployment. [30]
- **Pricing Has Changed**: Lite is retired; Pro is now Essentials, **$30 monthly or $24/month annually** -> budget against current plans, not old comparisons. [26][17]
- **Credits Are Explicit Overage**: Eligible CLI reviews use included allowance first, then metered usage -> choose On demand and set a spending cap before authorizing paid reviews. [9]

## 1) CLI: complete review surface and organization connection

The current reference is generated from **CLI 0.9.7** help; the changelog dates that release **November 24, 2026**. Its documented review options are below. [19][6]

| Option | Documented behavior |
|---|---|
| `--deep [focus]` | Full PR-review capability policy; optional focus text requires early access. [19] |
| `--fresh` | Ignore the previous local review checkpoint. [19] |
| `--show-prompts` | Print AI prompts without starting another review. [19] |
| `--agent` | Structured findings for agents; the CLI guide describes NDJSON output. [19][20] |
| `--review-card` | Save the review card locally and include its ID in the final agent result. [19] |
| `--gate <severity>` | Review fresh; exit **2** for findings at or above `critical`, `major`, `minor`, `trivial`, or `info`. [19] |
| `--committed` | Only committed changes. [19] |
| `--uncommitted` | Staged changes and unstaged tracked-file edits. [20] |
| `--include-untracked` | Include files not added to Git. [19] |
| `-c, --config <files...>` | Additional instruction files, including Markdown or YAML. [19] |
| `--use-credits` | Authorize usage credits if this review exceeds included limits. [19] |
| `--context <path...>` | Supporting files/folders as read-only context; repeatable. [19] |
| `--base <branch>` / `--base-commit <commit>` | Select comparison branch or commit. [19] |
| `--dir <path>` | Restrict review to a directory. [19] |
| `--remote <owner/repo>` / `--source-branch <ref>` | Server-side GitHub repository review without a checkout, optionally selecting its source ref. [19] |
| `--api-key <key>` / `--region <region>` | Inline authentication; region is `us` or `eu`. [19] |
| `--usage` | Show allowance/billing usage instead of reviewing; aliases `coderabbit usage`. [19] |

By default, review includes committed, staged, and unstaged tracked changes. Untracked files require opt-in; `--include-untracked` can accompany `--uncommitted`, but not `--committed`. Failed or incomplete coverage exits **1**, even if findings were printed. [20][19]

Other root commands are `verify`, `auth`, `pullrequest`, `stats`, `api`, `usage`, `update`, `config`, `doctor`, `skills`, `code`, and `completion`. [19]

**Authentication.** `coderabbit auth login` opens browser sign-in; `coderabbit auth status` reports authentication and region. US is the default; `--region eu` selects EU. Login also supports `--agent`, `--self-hosted`, `--no-browser`, and `--api-key`; status supports `--agent`. API keys use their own organization. [20][19]

**Your observed state.** The exact error sentence is not reproduced in the guide. Its documented equivalent is that an installed, accessible repository cannot be matched, so review falls back to limited/free behavior. A saved active organization is not a silent billing fallback for unrelated repositories; accessible repositories belonging to another organization are attributed to that organization. [20]

Connect through the app's organization switcher, refresh organizations, grant access, and select repositories in GitHub's installation flow; administrator approval may be necessary. Paid users reviewing connected repositories gain learnings, contextual analysis, team standards, and advanced issue detection. `--deep` preserves existing access, limits, and billing; it is not an entitlement upgrade. [3][20]

**Allowance mechanics:** current plans specify rolling limits and **3 free CLI reviews/hour**. CLI prose instead says "limited daily usage" without a numerical daily ceiling. `coderabbit usage` shows remaining capacity, the rolling window, and when capacity returns. The cited pages do not precisely explain which failed/checkpoint-reused CLI runs debit allowance. [22][20]

For an installed public repository whose owning organization you cannot access, the documented alternative is OSS behavior. [20]

**Decision:** connect the repository first, inspect attribution and usage, then evaluate paid context.

## 2) Configuration: valid names, V2 compatibility, and precedence

Use **`.coderabbit.yaml`** at repository root. Hosted reviews also accept `.coderabbit.yml`; the CLI additionally discovers undotted `coderabbit.yaml` and `coderabbit.yml`. Hosted reviews do not use those undotted names. [16] Without explicit config files, local discovery checks the review directory before repository root and uses the first readable matching configuration. [20]

The full generated reference is https://docs.coderabbit.ai/reference/configuration; its linked machine schema is https://coderabbit.ai/integrations/schema.v2.json. [16][28]

| Requested area | Verified configuration |
|---|---|
| Review profile | `reviews.profile`: `quiet`, `chill` (default), or `assertive`; **not `patrol`**. [30] |
| Request changes | `request_changes_walkthrough` is absent. Older reference documents `reviews.request_changes_workflow`, default false; the exported schema retains it as deprecated/undocumented. [27][30] |
| Summary | `reviews.high_level_summary`, default true. [30] |
| File selection | `reviews.path_filters`: include/exclude globs. [28] |
| Review guidance | `reviews.path_instructions`: `{path, instructions}` entries, maximum **20,000 characters** per instruction. [28] |
| Pre-merge checks | Title, description, linked-issue assessment, and custom checks; modes `off`, `warning`, `error`. Custom checks use name, mode, instructions. [15] |
| Tools | `reviews.tools.<tool>` settings; Markdown uses `markdownlint.enabled`, default true. [28] |
| Chat | Singular `chat`; `auto_reply` defaults true. [30] |
| Knowledge | `knowledge_base`: opt-out, learnings, code guidelines, web search, issues, PRs, and linked repositories. [15] |
| Early access | `early_access`, default false. [30] |

CodeRabbit integrates **50+ tools**, mostly enabled by default and invoked only for applicable files; tool configuration is separate from prose instructions. [31][23]

**Version transition:** V3 launched **November 21, 2026**. Files without `version: 3` remain V2. V3 moves path instructions and custom checks into Markdown files under `.coderabbit/`; simply adding the version line is insufficient. The single-file example below deliberately stays V2. [6]

**Precedence is more nuanced than "YAML wins."** The starting layer is repository file, central configuration, repository UI, organization/workspace settings, then defaults. Parent layers merge only when inheritance enables them. Organization global overrides, then workspace global overrides, apply above the result. Trusted same-repository PRs can use head configuration; other PRs use base configuration. [2]

**Decision:** keep review policy in a V2 repository file, but check administrative overrides before diagnosing ignored settings.

## 3) Knowledge base: durable rules versus learned preferences

**Learnings are not edits to your YAML.** CodeRabbit derives natural-language review preferences from chat and stores internal records associated with the Git-platform organization. They can target files, repositories, or the organization. Admins edit/delete them at `https://app.coderabbit.ai/learnings`; users can request changes by mentioning `@coderabbitai` in PR or issue comments. [18]

`knowledge_base.learnings.scope` accepts `local`, `global`, or default `auto`. Auto uses only a public repository's own learnings, but organization-wide learnings for private repositories. `approval_delay` defaults to **0 days**, with a **0-30** range. [18]

**Checked-in rules are different.** `knowledge_base.user_rules` is not an exported YAML property. Code guidelines automatically read files including `AGENTS.md`, `CLAUDE.md`, and `.github/copilot-instructions.md`; custom `filePatterns` add sources. Edit those files in Git. [30][25]

For sweet, I recommend putting citation standards and terminology rules in Git, while reserving learnings for preferences such as avoiding repeated stylistic suggestions. Set learning scope to `local` to keep that policy isolated.

**Indexing also has distinct meanings.** Reviews use relevant repository context beyond the diff; linked source repositories support cross-repository analysis. The reviewed pages do not document a complete ordinary-repository embedding/index implementation. [5][29]

Separately, connected knowledge repositories index default-branch Markdown documents and automatically re-index after pushes. They are a Cloud private-preview feature for Team, Advanced, and Enterprise, with manual Re-index controls. These reference-document indexes should not be confused with reviewing a changed Markdown file. [24]

Retention matters: repository-configured `knowledge_base.opt_out: true` deletes stored knowledge-base data after the next default-branch merge; UI opt-out stops use/storage without deleting existing data. [14]

**Decision:** maintain authoritative rules in Git and audit learned preferences separately.

## 4) Markdown and documentation: a qualified, documented yes

**Yes: official instructions explicitly contemplate semantic documentation review, not just Markdown syntax.** The decisive page is https://docs.coderabbit.ai/pr-reviews/review-instructions. Its `docs/**/*.md` example says: "Check for clarity, accuracy, and completeness" and "Flag any references to deprecated APIs or outdated behavior." The path-instructions guide provides the same documentation-review example. [12][23]

That establishes intended prose-review capability, not guaranteed research-grade verification. Instructions steer comments; they do not change file selection. Independently, markdownlint checks Markdown standards and consistency. Hidden paths participate in file matching, so `.kiro/` is not inherently excluded merely because its name starts with a dot. [12][15][10]

The official example is directly relevant to sweet: clarity and deprecated-API checks become API-contract consistency, requirement completeness, and evidence checks. Those are proposed review instructions, not demonstrated accuracy results.

| Boundary | Published limit or behavior |
|---|---|
| PR file count | Essentials **150**; Team/Advanced **300** files per review, after filters. [22] |
| Local CLI capture | **100 MiB** before compression; **16 MiB** compressed. Narrow selection if exceeded. [20] |
| Connected knowledge references | Per review/task: up to **96 files / 96 KB**, and **24 KB** from one file. These are reference-reading limits, not PR-size limits. [24] |

The cited documentation publishes no docs-only-specific completeness guarantee, Markdown token/line threshold, or promise to read every related specification. Large reference documents can therefore hit a separate knowledge-reading ceiling even when a PR fits its file allowance. [12][10][24]

**Decision:** pilot representative docs-only changes with deliberately planted citation and consistency errors; retain independent Markdown/link validation and human factual review.

## 5) Plans and limits: current names, retired Lite, and credits

**Free/Lite/Pro is no longer the current lineup.** The official sunset article says Lite and Pro Legacy retired **June 8, 2026**. Current pricing calls Pro **Essentials** and Pro Plus **Team**. The sunset article does not publish historical Lite list prices; there is no current Lite allowance to quote. [26][17]

| Access | Monthly billing | Annual equivalent | CLI reviews/developer/hour |
|---|---:|---:|---:|
| Free | Free access | Not applicable | **3** [22] |
| Lite | Retired | Retired | No current tier [26] |
| Pro / Essentials | **$30** | **$24/month** | **5** [22] |
| Team | **$60** | **$48/month** | **8** [22] |
| Advanced | **$90** | **$72/month** | **10** [22] |
| OSS | Free | Free | **3** [22] |

Paid prices are per developer. Free provides PR summaries, plus CLI/IDE reviews, rather than full private-repository PR review. Paid PR allowances can adjust with sustained activity; hourly values should not be treated as unlimited burst capacity. [22]

**OSS contradiction:** docs promise **Team features**, while GitHub Marketplace labels its free OSS offer **Advanced**. Both support free public-repository reviews, but they disagree on the feature tier. Public repositories below **10 stars** require manual triggering according to the plans page. [22][21][17] OSS PR limits range from **1-10 reviews/hour** and **100-300 files/review**, depending on popularity/community. New organizations receive a **14-day Advanced trial**, reverting to Free without a subscription. [22]

**Does CLI consume credits?** Included allowance comes first. Eligible over-limit reviews use metered billing at **$1/credit**, **4 reviewed files/credit**, or **$0.25/file**. Current docs describe allowance plus overage, not a universal monthly credit bundle. [9]

Admins choose Automatic, On demand, or Off. In On demand, `--use-credits` authorizes the current review; generic retry/force commands do not. The CLI shows billable files and maximum price before paid work. Authorization requires an assigned seat, and changed review content requires consent again. Marketplace/INR subscriptions are excluded from this usage-based offering; the default spending cap is **Unlimited**. [9][20]

**Decision:** budget using the actual connected organization's plan and explicit continuation mode.

## 6) Practical setup: make sweet's review policy explicit

My recommendation is a single V2 `.coderabbit.yaml`, repository-local learnings, Markdown linting, focused specification/research instructions, and warning-level custom checks. Path instructions are advisory review guidance; checks provide separate pass/fail reporting, not proof that every cited claim is true. [12][28]

## Synthesis

| Layer | Mechanism | Scope | Trade-off |
|---|---|---|---|
| AI instructions | Natural-language review guidance | Meaning, evidence, consistency | Coverage is not guaranteed. [12] |
| Markdown linting | Static analysis | Markdown consistency | Does not establish factual truth. [15] |
| Custom checks | Explicit pass/fail criteria | Defined PR acceptance conditions | Criteria must be narrow and deterministic. [28] |

Use these layers together. More context is valuable, but learned preferences are not authoritative specifications, and a larger plan's file allowance does not remove reference-reading limits. Connecting the organization addresses access/context; it does not replace validation. [18][24][20]

## References

Primary pages are linked through the inline citations. Core URLs:

- CLI: https://docs.coderabbit.ai/cli and https://docs.coderabbit.ai/cli/reference
- Configuration: https://docs.coderabbit.ai/reference/configuration, https://docs.coderabbit.ai/configuration/file, https://docs.coderabbit.ai/configuration/resolution, https://coderabbit.ai/integrations/schema.v2.json
- Learning/context: https://docs.coderabbit.ai/knowledge-base, https://docs.coderabbit.ai/knowledge-base/learnings, https://docs.coderabbit.ai/knowledge-base/code-guidelines, https://docs.coderabbit.ai/knowledge-base/connected-repositories, https://docs.coderabbit.ai/knowledge-base/multi-repo-analysis, https://docs.coderabbit.ai/faq
- Documentation: https://docs.coderabbit.ai/pr-reviews/review-instructions, https://docs.coderabbit.ai/configuration/path-instructions, https://docs.coderabbit.ai/pr-reviews/which-files, https://docs.coderabbit.ai/tools
- Access/billing: https://docs.coderabbit.ai/management/adding-organizations, https://docs.coderabbit.ai/management/plans, https://docs.coderabbit.ai/management/usage-based-addon, https://www.coderabbit.ai/pricing, https://github.com/marketplace/coderabbitai
- Changes/legacy: https://docs.coderabbit.ai/changelog, https://kb.coderabbit.ai/articles/2508018126-sunset-of-lite-and-pro-legacy-subscription-plans

## Recommended setup for sweet

Save this complete example as **`.coderabbit.yaml`**. Omitting `version` selects V2; this avoids mixing V3's moved settings into the requested single-file layout. The options below are supported by the V2 reference/schema. The actual review policies are recommendations. [16][28][30]

```yaml
# yaml-language-server: $schema=https://coderabbit.ai/integrations/schema.v2.json
early_access: false

reviews:
  profile: chill
  high_level_summary: true
  path_filters:
    - "!**/node_modules/**"
    - "!**/dist/**"
  path_instructions:
    - path: "**/*.md"
      instructions: |
        Review prose and technical meaning, not only Markdown syntax.
        Check headings, lists, tables, fenced code language tags,
        relative links, anchors, terminology, and executable examples.
        Identify contradictions with related repository documents.
        Name the conflicting paths and sections; do not guess which wins.
        Separate verified facts, assumptions, proposals, and open questions.
    - path: ".kiro/specs/**/*.md"
      instructions: |
        Check API contracts, inputs, outputs, errors, authentication,
        authorization, versioning, and backward compatibility.
        Require clear, uniquely identifiable, testable requirements.
        Check traceability from requirements to design and acceptance tests.
        Compare related specs for conflicting names, types, and behavior.
        Cite the exact conflicting document and section in each finding.
        Flag unresolved decisions presented as settled requirements.
    - path: "docs/research/**/*.md"
      instructions: |
        Require source URLs beside externally verifiable factual claims.
        Prefer primary sources; require dates for time-sensitive claims.
        Check that each citation supports the stated scope and qualifier.
        Distinguish observations, calculations, inference, and recommendations.
        Flag unsupported numbers, stale evidence, and contradictory sources.
        If a source cannot be checked, say so; never invent verification.
        Compare conclusions against related reports and API specifications.
  pre_merge_checks:
    custom_checks:
      - name: "Documentation evidence and consistency"
        mode: warning
        instructions: |
          For changed research reports, flag factual claims without
          adjacent source URLs and undated time-sensitive assertions.
          For changed specs, flag requirements without identifiable,
          testable acceptance criteria.
          Report explicit cross-document contradictions with both paths.
          Report missing evidence; do not claim inaccessible sources passed.
  tools:
    markdownlint:
      enabled: true

chat:
  auto_reply: true

knowledge_base:
  opt_out: false
  learnings:
    scope: local
    approval_delay: 0
  code_guidelines:
    enabled: true
  web_search:
    enabled: true
```

Run these from the repository root. Replace `main` if your comparison branch differs. Context paths are read-only supporting material; `--config` explicitly supplies the instruction file. [19]

```bash
# Authenticate and inspect organization/allowance.
coderabbit auth login
coderabbit auth status
coderabbit auth org
coderabbit usage

# Working changes, including newly created documentation.
coderabbit review --deep --uncommitted --include-untracked --config .coderabbit.yaml --context .kiro/specs --context docs/research

# Committed branch changes against main.
coderabbit review --deep --committed --base main --context .kiro/specs --context docs/research

# Fresh rerun without the previous local checkpoint.
coderabbit review --deep --fresh --uncommitted --include-untracked

# Agent-readable review; gate at major or critical findings.
coderabbit review --deep --committed --base main --agent --gate major --review-card

# Optional paid continuation: only after checking eligibility and price.
coderabbit review --deep --uncommitted --include-untracked --use-credits
```

## References

1. *Repository settings*. https://docs.coderabbit.ai/guides/repository-settings
2. *How CodeRabbit resolves configuration*. https://docs.coderabbit.ai/configuration/resolution
3. *Add organizations*. https://docs.coderabbit.ai/management/adding-organizations
4. *Read permitted credit balances (beta)*. https://docs.coderabbit.ai/api/reference/get-credits
5. *CodeRabbit FAQs: reviews, pricing, security, and setup*. https://docs.coderabbit.ai/faq
6. *Changelog*. https://docs.coderabbit.ai/changelog
7. *Write review instructions that work*. https://docs.coderabbit.ai/configuration/guides/write-instructions
8. *Instruction and check documents*. https://docs.coderabbit.ai/configuration/documents
9. *Usage-based reviews*. https://docs.coderabbit.ai/management/usage-based-addon
10. *Choose which files are reviewed*. https://docs.coderabbit.ai/pr-reviews/which-files
11. *Review rate limits*. https://docs.coderabbit.ai/management/rate-limits
12. *Teach CodeRabbit your review rules*. https://docs.coderabbit.ai/pr-reviews/review-instructions
13. *How configuration works*. https://docs.coderabbit.ai/configuration
14. *Knowledge Base overview*. https://docs.coderabbit.ai/knowledge-base
15. *Configuration V2 reference*. https://docs.coderabbit.ai/reference/configuration
16. *Configuration file - CodeRabbit*. https://docs.coderabbit.ai/configuration/file
17. *CodeRabbit Pricing*. https://www.coderabbit.ai/pricing
18. *Learnings*. https://docs.coderabbit.ai/knowledge-base/learnings
19. *CLI Command Reference*. https://docs.coderabbit.ai/cli/reference
20. *Command-Line Review Tool*. https://docs.coderabbit.ai/cli
21. *CodeRabbit · GitHub Marketplace · GitHub*. https://github.com/marketplace/coderabbitai
22. *Plans and pricing*. https://docs.coderabbit.ai/management/plans
23. *Path-based review instructions*. https://docs.coderabbit.ai/configuration/path-instructions
24. *Knowledge repositories*. https://docs.coderabbit.ai/knowledge-base/connected-repositories
25. *Code Guidelines*. https://docs.coderabbit.ai/knowledge-base/code-guidelines
26. *Sunset of Lite and Pro Legacy subscription plans | CodeRabbit Knowledge Base*. https://kb.coderabbit.ai/articles/2508018126-sunset-of-lite-and-pro-legacy-subscription-plans
27. *Configuration reference*. https://docs.coderabbit.ai/reference/configuration?dub_id=BhdJNoujVLI1PbS6
28. *Configuration V2 reference*. https://docs.coderabbit.ai/reference/configuration.md
29. *Multi-Repo Analysis*. https://docs.coderabbit.ai/knowledge-base/multi-repo-analysis
30. *coderabbit.ai*. https://coderabbit.ai/integrations/schema.v2.json
31. *Third-party tools overview*. https://docs.coderabbit.ai/tools
