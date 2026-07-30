<!--
Sync Impact Report:
- Version change: Initial → 1.0.0
- Modified principles: Added 5 core principles (Code Quality, Testing Standards, UX Consistency, Performance, Simplicity)
- Added sections: Technology Standards, Development Workflow, Governance
- Removed sections: N/A
- Templates requiring updates:
  - ✅ sweet/.specify/templates/plan-template.md
  - ✅ sweet/.specify/templates/spec-template.md
  - ✅ sweet/.specify/templates/tasks-template.md
- Follow-up TODOs: None
-->

# Sweet Constitution

## Core Principles

### I. Code Quality & Maintainability
All code MUST prioritize readability and clarity over cleverness. Functions MUST be single-responsibility and explicitly typed. Code reviews MUST ensure that 'as any' or unsafe type assertions are avoided unless absolutely necessary, leaning on type inference instead. Appropriate linting and formatting tools MUST be run prior to completion.

### II. Testing Standards & Reliability
Tests MUST be written for all critical business logic and new features prior to merging. Integration tests MUST cover the happy path and key failure modes. A strict "evidence before assertions" rule applies: tests MUST be run and proven passing before marking work as complete. Verification and test-driven approaches MUST precede implementation.

### III. User Experience Consistency
User interfaces MUST adhere to established design system patterns and modern web practices. UI components MUST be responsive, accessible by default, and functionally tested for visual consistency across common viewports. All interactive features MUST guarantee clear user feedback mechanisms.

### IV. Performance Requirements
Performance regressions MUST NOT be introduced without explicit justification and architectural review. Frontend applications MUST optimize for Core Web Vitals (LCP, INP) and ensure efficient rendering. Backend services MUST ensure optimal database querying, efficient resource management, and avoid unnecessary processing overhead.

### V. Simplicity & YAGNI
Features MUST be built starting with the simplest solution that meets the requirement. "You Aren't Gonna Need It" (YAGNI) MUST be followed to avoid speculative engineering, unnecessary abstractions, and over-architecting.

## Technology Standards

The technology stack defaults to standard tooling as defined in the repository. Adding new dependencies MUST be done via the package manager install commands rather than manual `package.json` edits. Any architectural deviations from existing patterns require a documented proposal. Explicit return types SHOULD be avoided unless absolutely needed.

## Development Workflow

All changes MUST follow systematic debugging when encountering issues. Features MUST be validated through appropriate testing strategies. Any significant feature additions MUST undergo an explicit brainstorming and planning phase to establish design and behavior before any implementation code is written.

## Governance

This Constitution supersedes all other documentation. Amendments require discussion and explicit rationale. Compliance is verified through continuous integration and code reviews. Any exceptions to these principles MUST be explicitly documented. The constitution is versioned using semantic versioning (MAJOR.MINOR.PATCH).

**Version**: 1.0.0 | **Ratified**: 2026-06-29 | **Last Amended**: 2026-06-29
