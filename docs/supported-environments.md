# Supported environments

## 1. OS and runtime

The [bootstrap](../.kiro/specs/sweet-api-framework/native-migration.md) is
available for observation on Linux x86-64. It uses nonblocking sockets, a
monotonic clock and level-triggered epoll. Other platforms are unverified.
[S1](../.kiro/specs/sweet-api-framework/mojo-stability.md) holds implementation
and release pending review of each required API.

The [server design](../.kiro/specs/sweet-server/design.md#42-accept-strategies)
separates the epoll baseline from optional io_uring features. The latter need
direct Mojo OS bindings, kernel capability checks and a measured comparison
against the same workload on epoll. A kernel version alone cannot establish
whether the host permits a particular operation.

## 2. Sweet and Mojo compatibility matrix

Read the following files at the revision you intend to use. A release tag and
a moving branch can select different compiler builds.

| Question | Where to look |
|---|---|
| Which platform, stable channel and compiler range does Sweet request? | [Pixi workspace and dependencies](../pixi.toml) |
| Which packages and exact build does that revision resolve? | [Pixi lockfile](../pixi.lock) |
| Which compiler is running locally? | `pixi run --locked mojo --version` from the checkout root |
| Which APIs have been reviewed for that build? | [S1 admission and migration record](../.kiro/specs/sweet-api-framework/mojo-stability.md) |

Changes to memory lifetimes, pointer operations, typed errors and standard
library imports can affect compatibility even within the declared range.
For compiler changes, see [S1](../.kiro/specs/sweet-api-framework/mojo-stability.md)
and [the release policy](../sweet/.specify/memory/constitution.md#xiii-release--compatibility-policy).

## 3. Packaging

Use `pixi install --locked` for a source checkout or follow the
[local setup guide](getting-started.md) to build the CLI. Running the CLI
locally establishes no portability guarantee. The [N1 release audit](../.kiro/specs/sweet-api-framework/native-migration.md#release-audit)
covers shipped dependencies, the compiler runtime and system ABI. See the
[verification guide](../verification/README.md) for optional external tools.
