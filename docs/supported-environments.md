# Supported environments

## 1. OS and runtime

The matrix documents the compiler used for observation. **Implementation and release
are held** by [S1](../.kiro/specs/sweet-api-framework/mojo-stability.md).
Check individual API markers even on the stable channel. Preserve the current pin
until a separate migration is reviewed.

The [N1 decision](../.kiro/specs/sweet-api-framework/native-migration.md) governs the current linux-64 build. The bootstrap uses Linux x86-64, nonblocking sockets, a monotonic clock and level-triggered epoll. Other platforms are unverified. There is no production readiness claim. Optional io_uring requires direct Mojo OS bindings, kernel tests and measured improvement over the same epoll workload.

## 2. sweet ↔ Mojo Version-Coupling Matrix

sweet is tightly coupled to the Mojo compiler: memory-lifetime APIs (`Layout`-based `alloc`/`dealloc`, unified `Pointer`), typed `raises`, closure/thin-function semantics, and `std.*` module layout all change across compiler releases (docs/research/10). The matrix below is the authoritative coupling table for the current release.

| sweet version | Mojo requirement | Channel | Verified toolchain |
|---|---|---|---|
| **0.1.x** | **`>=1.2.0,<1.3.0`** | stable (`conda.modular.com/max`) | `mojo 1.2.0 (2016d0cd)`, MAX 26.7, released 2026-10-22 (`mojo-1.2.0-release.conda`) |

- **Single source of truth for the pin:** `pixi.toml` (the conda environment source); `pyproject.toml` mirrors it; the README states it. Drift among the three is a defect (docs/research/01 R1.1; sweet Constitution, Technology & Dependency Standards). The stable-channel pin `>=1.2.0,<1.3.0` was ratified by the owner on 2026-11-28 (DR-01) and applied on disk [verified].
- **The Mojo compiler is a compatibility-breaking surface.** A Mojo upgrade inside the pin range is treated as a toolchain migration and validated by `mojo precompile src/sweet` plus the test suite before release (method and watch items: docs/research/10 §2, §8).
- **This matrix updates per release.** Every sweet release MUST publish the refreshed coupling row as part of its release notes and migration notes (see the Release & Compatibility principle in `sweet/.specify/memory/constitution.md`). Do not treat the row above as permanent; check it against the release you are installing.

**Amended:** stress-test D1 + D6 / owner-ratified 2026-11-28.

---

## 3. Packaging

Use `pixi install --locked` and the local source tree. Application packaging must account for the compiler runtime and system ABI. Distribution, portable binaries and the full link audit remain open. See [the verification guide](../verification/README.md) for optional external tools.
