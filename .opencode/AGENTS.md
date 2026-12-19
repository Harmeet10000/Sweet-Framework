# Sweet Project

## Role

Use the repository docs as the source of truth for how this framework is meant to evolve. Favor the current Mojo-first architecture over generic backend advice.

## Stack Snapshot

- Locked Mojo 1.3.0 (421b1046), requirement `>=1.3.0,<1.4.0` via `pixi` (pure-Mojo runtime under N1 `SW301`; `vendor/{llhttp,yyjson,c-ares}` are out-of-tree differential oracles only)
- Thread-per-core server model (`io_uring` Tier-1 / level-triggered `epoll` Tier-0)
- `CanonicalOpIR` (`OperationSpec` + `SchemaNode`), closed 3-exit `Outcome[A, E]`, 256 B `PendingSlot` detached-arena parking
- HTTP/1.1, HTTP/2, HTTP/3, routing, guard perimeter, validation, serialization, background tasks, cron, SSE, WebSocket, structured logging

## First Reads

- `README.md`
- `.kiro/specs/README.md`
- `.kiro/specs/sweet-api-framework/philosophy.md`
- `.kiro/specs/sweet-api-framework/operation-ir.md`
- `.kiro/specs/sweet-api-framework/execution-model.md`
- `.kiro/specs/sweet-api-framework/request-lifecycle-perf.md`
- `.kiro/specs/sweet-api-framework/requirements.md`
- `.kiro/specs/sweet-api-framework/design.md`
- `.kiro/specs/sweet-api-framework/implementation-roadmap.md`

## Working Rules

- Keep handlers, transport, and core logic separated.
- Prefer explicit data flow and small functions.
- Reuse existing modules under `src/sweet/` before inventing new abstractions.
- Keep performance and memory ownership in view when editing server, parser, or serialization code.
- If `graphify-out/graph.json` appears later, use `graphify query`, `graphify path`, or `graphify explain` before raw grep.

## Audit Findings

- Live `.mojo` sources use `def` declarations (`fn` was removed and is 0 in `src/`); pre-1.2 fences in historical docs are pseudocode only.
- Watch Mojo ASAP destruction: a value can drop after its last use, including uses through references, before scope exit — never rely on unused C++/Rust-style scope-exit RAII guards.
- Implementation of S1-held specs remains gated on `@stable` API marker verification (`mojo-stability.md`); correctness and honest evidence bounds (`verification/sweet verify --pr`) always come before scope growth.

## Example Paths

- `examples/week2-http-server/main.mojo`
- `examples/week2-tcp-server/main.mojo`
- `examples/rest-api/main.mojo`
- `examples/hello-world/main.mojo`

## Useful Commands

```bash
./scripts/install-deps.sh
mojo --version
mojo run tests/test_ffi_libuv.mojo
mojo run tests/test_ffi_llhttp.mojo
mojo run tests/test_ffi_yyjson.mojo
valgrind mojo run tests/test_ffi_libuv.mojo
wrk -t4 -c100 -d30s http://localhost:8000/
```

## Quality Focus

- Keep the framework aligned with the current docs and roadmaps.
- Verify changes with the smallest relevant Mojo command set.
- Prefer correctness first, then performance, then broadening scope.

## Software Design Philosophy (*A Philosophy of Software Design*, John Ousterhout)

- **Deep Modules (Narrow Interface, Powerful Implementation):** Keep `sweet-http-client`, `sweet-logger`, `sweet-state`, `sweet-scheduler`, `sweet-validator`, `sweet-auth`, and `sweet-guard` behind tiny, obvious caller APIs (`request()`, `log.info()`, `step()`, `add_job()`) while hiding all internal complexity (shadow-cursor SPSC rings, RFC 8305 Happy Eyeballs, bitmask LCA, `PendingSlot` arena detachment) inside the module.
- **Pull Complexity Downward:** The framework author suffers once implementing bounded `BodyLease` draining, UTF-8-safe truncation, and `state_epoch` cancellation so application developers never have to remember those edge cases.
- **Define Errors Out of Existence:**
  - Use the closed sum type `Outcome[A, E]` instead of `Result` with independent flags/optionals so invalid states cannot be constructed.
  - Make `Outcome::Abort` structurally un-retryable so callers cannot accidentally retry cancelled requests.
  - Make `log.info(...)` work with zero config so "uninitialized logger" errors do not exist.
- **Strategic vs. Tactical Programming:** Invest in clean seams (`CanonicalOpIR`, sans-I/O parsers/ledgers) so future capabilities snap in without rewriting the core.
- **Design It Twice:** For every critical hot-path module (e.g., `TimerWheel` vs. binary heap, PHF vs. 10-header capture), compare two genuinely different designs and let measurements decide.
