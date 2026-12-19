# Contributing to Sweet

A useful contribution can start with a counterexample, a clearer contract or
a reproducible bug. For suspected vulnerabilities, use the [private reporting
instructions](SECURITY.md#reporting-a-vulnerability).

## Choose a change

1. Find the owning package in the [specification index](.kiro/specs/README.md).
   Read the relevant finalized decisions and [constitution](sweet/.specify/memory/constitution.md).
2. Consult the [build order](.kiro/specs/sweet-api-framework/tasks.md#build-order).
   [S1](.kiro/specs/sweet-api-framework/mojo-stability.md) holds implementation
   and release until the required Mojo APIs have been admitted.
3. For a proposal, give one example of the behavior you want and one case
   that should be rejected. Explain compatibility and resource costs.
   Keep the contract in its owning package and link to it from guides.

## Work locally

Fork the repository, clone your fork and create a branch from `main`.
Follow [Getting started](docs/getting-started.md) for the Linux x86-64 bootstrap.
Pixi reads the [toolchain range](pixi.toml) and [locked build](pixi.lock).
Include the output of `pixi run --locked mojo --version` in compiler reports.

Use the [style guide](.kiro/specs/sweet-style/requirements.md) for Mojo and
normative examples. Choose [evidence by failure mode](.kiro/specs/sweet-verification/requirements.md#evidence-by-failure-mode).
The [verification guide](verification/README.md) covers setup, commands,
expected control failures and the limits of each result.

## Open a pull request

- Keep one change per branch. Use a descriptive conventional commit message
  such as `docs(http): clarify when a request body is released`.
- Link the issue and affected criteria. Describe what changed and why.
  Include a minimal reproduction, expected result, observed result, revision,
  CPU architecture, OS and kernel when reporting a bug.
- List the evidence you collected, its scope and anything you skipped.
  For a performance claim, compare the same workload and hardware before and
  after the change. Include core count, latency percentiles and memory use.
- Update affected examples and guides. For breaking changes follow the
  [release and migration policy](sweet/.specify/memory/constitution.md#xiii-release--compatibility-policy).
- Push your branch to your fork, open a pull request against `main` and
  address the review with a maintainer before merge.

By contributing, you agree to license your contribution under the
[Apache License 2.0](LICENSE).
