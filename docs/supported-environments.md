# Supported environments

## 1. OS and runtime

The matrix documents the compiler used for observation. **Implementation and release
are held** by [S1](../.kiro/specs/sweet-api-framework/mojo-stability.md).
Check individual API markers even on the stable channel. Preserve the current pin
until a separate migration is reviewed.

The [N1 decision](../.kiro/specs/sweet-api-framework/native-migration.md) governs the current linux-64 build. The bootstrap uses Linux x86-64, nonblocking sockets, a monotonic clock and level-triggered epoll. Other platforms are unverified. There is no production readiness claim. Optional io_uring requires direct Mojo OS bindings, kernel tests and measured improvement over the same epoll workload.

## 2. sweet ↔ Mojo Version-Coupling Matrix

sweet is tightly coupled to the Mojo compiler: memory-lifetime APIs (`Layout`-based `alloc`/`dealloc`, unified `Pointer`), typed `raises`, closure/thin-function semantics, and `std.*` module layout all change across compiler releases (docs/research/10). The matrix below is the authoritative coupling table for the current release.

| sweet version | Mojo requirement | Channel | Locked toolchain |
|---|---|---|---|
| **0.1.x** | **`>=1.3.0,<1.4.0`** | stable (`conda.modular.com/max`) | `mojo 1.3.0 (421b1046)` |

- **Single source of truth for the current requirement:** [`pixi.toml`](../pixi.toml) sets the range. [`pyproject.toml`](../pyproject.toml) and the [README](../README.md) must match it. The lock selects Mojo 1.3.0 (421b1046). DR-01 records the owner's historical decision on 2026-11-28 to use the stable channel for the then-current `>=1.2.0,<1.3.0` pin. It does not ratify the current range. The S1 implementation and release hold remains in force.
- **The Mojo compiler is a compatibility-breaking surface.** A Mojo upgrade inside the pin range is treated as a toolchain migration and validated by `mojo precompile src/sweet` plus the test suite before release (method and watch items: docs/research/10 §2, §8).
- **This matrix updates per release.** Every sweet release MUST publish the refreshed coupling row as part of its release notes and migration notes (see the Release & Compatibility principle in `sweet/.specify/memory/constitution.md`). Do not treat the row above as permanent; check it against the release you are installing.

**Amended:** stress-test D1 + D6 / owner-ratified 2026-11-28.

---

## 3. Packaging

Use `pixi install --locked` and the local source tree. Application packaging must account for the compiler runtime and system ABI. Distribution, portable binaries and the full link audit remain open. See [the verification guide](../verification/README.md) for optional external tools.
