# Sweet review standards (prose context for Greptile)

This repository's content is mostly **planning material** — engineering specifications and research reports — plus a Mojo 1.2.0 codebase. Review accordingly.

## Specifications (.kiro/specs/)

- Specs follow house format: Intro → Glossary → Requirements (User Story + EARS criteria "THE … SHALL …") → NFPs, then design docs with Architecture, Invariants (INV-*), Correctness Properties (P-*), and Evidence sections.
- Every non-trivial claim must cite evidence: a `docs/research/` report, a primary source, or an explicit `unverified`/`estimate` label. Flag unsupported claims.
- Invariant, requirement, and property IDs must be consistent: anything referenced (INV-M5, Req 11, T11, P-M9, DR-xx) must be defined; flag defined-but-unused and used-but-undefined.
- New or amended text must use **Mojo 1.2.0 vocabulary**: argument conventions `(imm)`/`mut`/`var`/`out`/`deinit`/`ref`, `StringSpan`, `Array`, `alloc(Layout)`. The old 0.26-era spellings (`borrowed`, `inout`, the `^` transfer operator, `StringSlice`, `InlineArray`) appear in OLDER prose as a known, deferred audit — flag them only in newly added or amended lines.
- Cross-document consistency is a standing review target: ownership rules, timeouts/budgets, performance targets, and lifecycle semantics must agree across sweet-memory, sweet-observability, sweet-tasks, sweet-scheduler, sweet-lifecycle, mojo-orm, http-client-and-logger-enhancement, sweet-api-framework, and sweet-validator.

## Research reports (docs/research/)

- Estimated numbers must be labeled as estimates with stated assumptions.
- Claims sourced from the Grok session transcript (`.kiro/specs/grok-session-transcript.md`) are leads — they must be marked verified or unverified against primary sources.

## Ground truth (do not flag these as issues)

- Ratified decisions DR-01..29 live in `docs/research/11-synthesis-spec-merge-proposal.md`; stress-test decisions D1–D6 + E7a/E7b are owner-ratified (2026-11-28).
- Foundation: vendored C via FFI; Flare is a design-study reference only (report 07).
- Supported kernels: 6.1+ only (`docs/supported-environments.md`).
- Intentionally preserved defects (owned by the DR-19 fix phase): pool idle-expiry `>=` vs `>` test disagreement, llhttp 1-byte opaque allocation segfault, missing `vendor/yyjson` build artifact, week2 TCP C-ABI callback flaw.
- `mojoproject.toml` is a comment-only stub; the nightly pin lives in history only — `pixi.toml` (stable channel, `mojo >=1.2.0,<1.3.0`) is the single source of truth.
