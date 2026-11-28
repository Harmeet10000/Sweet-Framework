# Supported Environments

**Status:** Owner-ratified policy (stress-test review D1 + D3, owner-ratified 2026-11-28).
**Scope:** The OS/kernel and toolchain combinations sweet declares as supported production targets, the sweet↔Mojo version-coupling matrix, and the known packaging/distribution gap.

---

## 1. Supported OS / Kernel

| Platform | Status | Notes |
|---|---|---|
| Linux, kernel **6.1+** | **SUPPORTED** (only production target) | The io_uring feature set sweet's reactor design assumes is present: multishot recv (`io_uring_prep_recv_multishot`, 6.0+), provided buffer rings (`io_uring_register_buf_ring`, 5.19+), multishot accept (5.19+), and `IORING_SETUP_DEFER_TASKRUN` (6.1+). |
| Linux, kernel < 6.1 | **OUT OF SCOPE** | Older fleets (including 5.15 LTS and earlier) are explicitly **out of scope** for support. The required io_uring features are missing or partial (multishot recv needs 6.0, DEFER_TASKRUN needs 6.1); sweet's V1 reactor assumes them present and does not ship a production degradation path for them. |
| macOS | Development only | Build/develop the framework; not a production serving target (no io_uring). |
| Windows | Future | Not supported in V1. |

**Runtime feature probing is still performed** (liburing `io_uring_get_probe` at startup, per docs/research/04 §R1.1): missing features degrade the reactor to plain submit/recv, but a kernel lacking 6.1+ features is a *development/VM convenience* configuration, not a supported production target.

### Epoll fallback — dev/VM convenience only

The epoll fallback (docs/research/04 F8: "keep the epoll fallback and feature-probe at runtime") is documented as a **development and VM convenience**, not a supported production target. Production deployments run on Linux 6.1+ with the io_uring path active. The fallback exists so contributors can build and test sweet on machines whose kernels cannot host io_uring; performance and lifecycle budgets (shutdown phases, admission control) are validated against the io_uring path only.

**Amended:** stress-test D3 / owner-ratified 2026-11-28.

---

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

## 3. Packaging & Distribution — known gap

Binary distribution, air-gapped installs, and proxied/offline installs are **UNSUPPORTED today**.

- There is no published sweet binary, package artifact, or install feed in V1. The only supported way to obtain and run sweet is cloning the repository and building with `pixi` from the pinned environment (`pixi install` resolves the Mojo toolchain and system dependencies; `pixi run mojo build … -I src` links against vendored/system C libraries).
- Air-gapped environments (no registry/network access) and proxied environments (pixi/conda traffic forced through a proxy) have no documented, supported install path. There is no offline bundle of the `conda.modular.com/max` channel artifacts or the vendored C libraries.
- **Roadmap items that close this gap:** the `sweet new` project scaffolder (generate a ready-to-build project pinned to the coupling matrix) and a static vendored-lib build path (link the vendored C libraries at build time so a produced binary does not require system `libuv`/`liburing` at runtime — see docs/research/10 §8 item 3 for the toolchain prerequisite). Neither is scheduled for V1.
- **Trigger to close the gap: the first external user.** When someone outside the core project attempts to install and use sweet, packaging/distribution work moves from "known gap, roadmap" to a scheduled deliverable with priority.

**Amended:** stress-test D1 / owner-ratified 2026-11-28.
