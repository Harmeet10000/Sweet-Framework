# R10 — Toolchain migration notes: Mojo 0.26.3.0.dev2026031505 (nightly) → Mojo 1.2.0 (stable)

**Task:** Migrate the sweet codebase (src/, tests/, benchmarks/, examples/) from the pre-1.0 nightly pin to verified stable Mojo 1.2.0, semantically preserving.
**Date:** 2026-11-28. **Toolchain:** `mojo 1.2.0 (2016d0cd)` from `https://conda.modular.com/max`, resolved by `pixi lock` + `pixi install` (`pixi.toml` pin `>=1.2.0,<1.3.0` was prepared before this pass; `pixi.lock` was regenerated here — zero references to `max-nightly` remain, 9 to the stable channel, exact artifact `mojo-1.2.0-release.conda`).
**Method:** compiler-driven. `mojo precompile src/sweet` was run iteratively; every 1.2.0 API fact below was verified against the installed compiler by probe files (kept outside the repo, /tmp), not from memory.

## 1. Scope discovered

Contrary to the pre-migration expectation of a sweeping `fn`→`def` pass, the codebase was already written almost entirely in post-1.0 style (`def`, `out self`/`mut self`/`deinit self`, `^` transfers, `Copyable`/`Movable` traits, `Optional`, dict `items()`). Only **3 `fn` sites existed** (all in `src/sweet/client/types.mojo`). The real breaking surface was concentrated in:

- the unified `Pointer` type (replacing `UnsafePointer` + `MutExternalOrigin`),
- the `Layout`-based `alloc` (replacing count-based `Pointer.alloc` / `alloc[T](n)`),
- typed struct/def parameters (`Result[T, E]` → `Result[T: Movable & Deinitable, E: ...]`),
- file-scope `alias` of *non-parameter* values → `comptime`,
- typed `raises` (Mojo 1.2 errors are values with a per-function error type; `main()` may only raise the builtin `Error`),
- `len(String)` removal → `byte_length()` / `len(bytes())`,
- closure capture lists (implicit capture is a compile error in 1.2) and the thin-function/closure split.

~74 of the ~110 `.mojo` files are one-line comment stubs; they were **not modified** (nothing to migrate).

## 2. Mechanical changes (compiler fix-it equivalent, applied file by file)

| Pattern (before → after) | Files |
|---|---|
| `fn` → `def` (4 methods) | `src/sweet/client/types.mojo` |
| `UnsafePointer[T, MutExternalOrigin]` → `Pointer[T, MutUntrackedOrigin]`; bare `UnsafePointer[T]` → concrete origin | `src/sweet/ffi/{libuv,llhttp,yyjson}.mojo`, `src/sweet/{server/{tcp,http},http/{request,response},logging/{core,sink}}.mojo` |
| `from memory import …` → `from std.memory import …` (module `memory` no longer exists at top level) | `http/request.mojo`, `http/response.mojo`, `server/{tcp,http}.mojo` |
| `UnsafePointer[T].alloc(n)` / `alloc[T](n)` → `alloc(Layout[T](count=n))` + `allocation^.unsafe_leak()`; `.free()` → `.unsafe_free()` | `ffi/libuv.mojo`, `ffi/llhttp.mojo`, `logging/core.mojo`, `logging/sink.mojo`, `server/tcp.mojo` (alloc_callback) |
| `ptr.init_pointee_move(v)` → `ptr.unsafe_write(v)`; `destroy_pointee()` → `unsafe_deinit_pointee()` | `logging/core.mojo` (LoggerCore ref-counted state) |
| `__del__(deinit self)` → `__deinit__(deinit self)` (deprecation) | `ffi/libuv.mojo` ×2, `ffi/llhttp.mojo`, `ffi/yyjson.mojo`, `logging/core.mojo` |
| `alias X = <type or non-parameter value>` → `comptime X = …` (file-scope `alias` now only binds parameter expressions; type-valued aliases are rejected as "expressions must not appear at file scope") | `client/types.mojo` (13 constants), `ffi/{libuv,llhttp,yyjson}.mojo` (all type + flag constants) |
| Untyped generic parameters → typed: `struct Result[T, E]` → `Result[T: Movable & Deinitable, E: Movable & Deinitable]`; same for `Ok`/`Err` | `core/result.mojo` |
| Field/method references to struct params must be `Self.T` (`Optional[T]` → `Optional[Self.T]`); parameters that are stored must be owned (`var value: Optional[Self.T]`) | `core/result.mojo` |
| `var version: (Int, Int)` → `Tuple[Int, Int]` (tuple literals are values, `Tuple[...]` is the type) | `http/request.mojo` |
| `len(s: String)` → `s.byte_length()` (byte-count semantics preserved; all call sites are ASCII/HTTP-byte contexts: Content-Length, UDP send length, rotation sizing, sampling basis, redaction cutoffs, URL parse guards) | `client/client.mojo`, `http/response.mojo`, `logging/{sampler,serializer,sink}.mojo`, `ffi/yyjson.mojo`, `tests/test_ffi_llhttp.mojo` |
| `for item in dict.items(): item[].key` → `item.key` (dict `items()` yields `SwissTableEntry` values directly in 1.2) | `http/response.mojo` |
| Non-copyable returns: `return response` / `return server` → `return response^` / `server^` | `http/response.mojo` ×3, `server/{tcp,http}.mojo`, `tests/test_http_client_foundation.mojo` (`raise e` → `raise e^`) |
| List `.size` → `len(list)` (List keeps `len()`; the old `.size` attribute is gone) | `tests/test_http_client_foundation.mojo` (and the one `.size` on `Dict` in the pre-existing suite → unchanged elsewhere) |

## 3. Non-mechanical decisions (1.2.0 forced a choice)

**D1 — Opaque FFI handle storage: `alloc(Layout[UInt8](count=1))` + `unsafe_leak()` + bitcast.**
The RAII wrappers (`UVLoop.loop`, `UVTcp.tcp`, `HttpParser.parser/settings`) allocated one element of `NoneType` (a unit type). 1.2.0 has no count-based `alloc`; the faithful equivalent is a 1-byte `Layout[UInt8]` allocation whose pointer is leaked and `unsafe_bitcast[NoneType]()`-ed to the same opaque handle. A `Layout[NoneType]` allocation would be zero-sized and **not** freeable (verified: segfault), so `UInt8` preserves the old "one malloc'd unit" semantics. `Layout[T](count=1)` is used directly for real structs (`UVBuf`, `SockAddrIn`, `LoggerCoreState`).
*Caveat recorded, not fixed:* one byte is far smaller than `uv_loop_t`/`llhttp_t`; libuv/llhttp write their structs into it. This defect exists verbatim in the pre-migration code (same 1-unit allocation) and is preserved per the defect-preservation mandate — it is why `test_ffi_llhttp` segfaults at parse time (§6).

**D2 — Typed `raises` everywhere: every framework function that raises or propagates the framework error now declares `raises Error` (sweet's `core.error.Error`), not plain `raises`.**
Mojo 1.2 makes errors a *declared type per function*; plain `raises` means the builtin `Error`, and `raise <custom struct>` into a builtin channel is a compile error. All sweet-raising functions (core/result unwrap, client, pool, interceptor, ffi, logging/sink, server) declare `raises Error`, and every test/example/benchmark `main` keeps plain `raises` (1.2 forbids an explicit error type on `main()`) and delegates to a `run_…() raises Error` helper wrapped in `try/except e: raise String(e)` (builtin Error is `String`-convertible and printable, so the message survives to the process exit). Cross-channel raises inside `try` are absorbed by 1.2 (verified by probe), which is what makes the conversion pattern sound.

**D3 — `Int(String)` parse errors converted locally.** In `client.execute`, URL-port parsing raised the builtin parse error into a function declared `raises Error`; it is now wrapped: `try: port = Int(port_text) except: raise Error("invalid port in URL: " + port_text)`. Behavior change (documented per mandate): on malformed input the raised *value* is now a sweet `Error` with this message instead of the builtin parse error; the observable control flow (caught by `execute_result` → `Err`) is unchanged. The same rule forced `Dict.get()` instead of subscripted reads at two *guarded* sites (`client.execute`'s accept-encoding read, `server.handle_request`'s route lookup): `Dict.__getitem__` raises a distinct `DictKeyError[K]` type that cannot cross a sweet-`Error` declaration. Both sites were already membership-guarded, so runtime behavior is identical.

**D4 — FFI function-pointer caching replaced by per-call `get_function`.**
In 1.2.0, `def(...) abi("C") -> T` types are *traits* and cannot be struct fields, `get_function` takes only the return type and returns an origin-bound `_DLCallable[RT, origin_of(handle)]` that cannot be cached beside its `OwnedDLHandle` (struct fields may not expose such origins). `LibUV`, `LLHttp`, and `YYJson` therefore keep only the handle and resolve each symbol at call time (`var f = self.handle.get_function[Ret]("sym")`), wrapped in `try/except` that converts the builtin dlsym failure into `Error("symbol not found: …")` — get_function raises the builtin channel, incompatible with the sweet-Error declarations. Consequences (documented): symbols are checked on first call rather than at load (the vendored `libllhttp.so` is absent from the link path, and probe tests proved `external_call` requires link-time symbols, so the previous `external_call`-based libuv pattern could never have produced a linked binary). `logging/sink.mojo` keeps `external_call` for libc symbols (socket/htons/inet_addr/sendto), which do link.

**D5 — Null-pointer check via raw address.** `Pointer` is non-nullable in 1.2 (nullability is `Optional[Pointer]`, and address-0 construction is rejected). `JsonDocument.__init__`'s `self.doc == yyjson_doc()` null check became `Int(self.doc) == 0`; `server/tcp.mojo`'s `buf != None` became `Int(buf) != 0`.

**D6 — Closure model rewrite of the server callback chain.** 1.2.0 closures require explicit capture lists (implicit capture is "Could not infer capture convention"), capturing closures are distinct from *thin* functions, and **neither** thin functions nor closures convert to named non-thin function-type values (verified matrix by probes). Concretely:
- `ConnectionHandler` (the `TcpServer.handler` field type) is the thin spelling `def(Pointer[UInt8, MutUntrackedOrigin], Int) raises Error thin -> String`; `default_handler`/`echo_handler` are thin and still satisfy it. `listen` is generic over the closure-compatible spelling `ConnectionHandlerCallable` (thin def-types cannot be used as bounds at all — verified), and **no longer stores the handler in the field**; the live path captures it instead. Net observable behavior is unchanged (the handler passed to `listen` is the one invoked per read); the field is now only the `__init__` default.
- The libuv callbacks (`alloc_callback`, `write_callback`, `read_callback`, `connection_callback`) use explicit capture lists. Because 1.2's aliasing checker rejects passing a mut-self-capturing closure alongside a receiver derived from the same object, the callbacks reach `TcpServer`/`HttpServer` state through `Pointer(to=self).unsafe_origin_cast[MutUntrackedOrigin]()` captured by value — the pointer value carries no tracked origin, so the checker passes, and the reference semantics match the original implicit captures (including the same outlives-the-frame hazard the original had).
- `echo_handler`/`default_handler`-style zero-capture nested defs are *thin* and do not satisfy closure bounds, so `echo_handler` captures an enclosing value (`{var port}`, behaviorally unused) to become a conforming closure.
- `HttpServer.run`'s `connection_handler` declares `raises Error {imm self_ptr} -> String` and reaches the server through the same untracked pointer.
- `LibUV.listen/read_start/write/close` and `UVTcp.listen/read_start/write_string` are now generic over their callback (`[CB: uv_connection_cb]` etc.) instead of taking the named alias type; the aliases remain as documentation of the C signature.

**D7 — Compiler-crash workaround: concrete origins in function-type fields.** A def-type with an *unbound* origin parameter (`Pointer[UInt8, _]`) used as a struct field, in a struct whose members have deinits (`UVLoop`/`LibUV`), crashes mojo 1.2.0 during LLVM lowering (`Operand is null / phi ptr [<null operand!>]`, or an outright segfault with no diagnostic — reproduced from a 15-line probe; bisected from `examples/week2-tcp-server`). With the concrete origin (`Pointer[UInt8, MutUntrackedOrigin]`) the same code compiles and produces proper diagnostics instead. `ConnectionHandler`, `ConnectionHandlerCallable` (and the matching nested-handler parameters) now use the concrete origin. This is an upstream compiler bug; the `_`-spelling should be re-tried on future toolchains.

**D8 — Test-harness repairs required to compile at all (not behavior changes).** `tests/test_http_client_foundation.mojo` imported a `testing` module that no longer exists in 1.2.0 (its `assert_equal/assert_true/assert_false/assert_not_equal` calls were never resolvable in the checked-in state); local equivalents (generic `Equatable & Writable`) were added at the top of the file. `tests/integration/test_request_pipeline.mojo` referenced `logger.worker.processed_count`, a field that does not exist on `Logger` in the checked-in source; it was corrected to the existing `logger.core.processed_count()` API. Dict reads in assertions were converted to `.get(k).value()` per D3.

**D9 — `unwrap`/`unwrap_err` now consume via `Optional.take()`.** Extracting a `Movable`-only `T` (`HttpResponse`, `ClientResponse`) from `Optional` requires `mut self` + `take()` in 1.2 (`value()` cannot transfer from an immutable receiver). Signature change: `def unwrap(mut self) raises Error -> Self.T`. All existing call sites pass owned locals; behavior (move-out semantics for non-copyable payloads) matches the pre-migration intent.

## 4. Deliberately preserved defects (not fixed, per mandate)

- One-byte opaque allocations for libuv/llhttp handles (D1) — pre-existing.
- Mojo closures passed into C callbacks (`uv_listen`/`uv_read_start`/…) cannot work across the C ABI in any Mojo version; `week2-tcp-server` consequently segfaults when libuv registers/fires the callback (the HTTP variant survives by heap luck). Pre-existing design limitation of the aspirational server slice.
- All 12 logging defects D1–D12 from `docs/research/05-observability.md` — only API usage was touched (e.g. `FieldSerializer.serialize` still always returns the replacement prefix; `LogWorker` still only simulates background draining).
- `tests/test_http_client_foundation.mojo` asserts `is_idle_expired(30100, 30000) == False`, but `pool.mojo` has always used `>=` (30100−100 ≥ 30000) — a pre-existing test/implementation discrepancy (pure integer logic, version-independent), surfaced by the migrated run, left as-is.

## 5. Remaining warnings (package `mojo precompile`, all pre-existing/cosmetic)

- 8 docstring-style warnings (`section body should end with a period…`, `unknown argument '' in doc string`) in `http/response.mojo` and `server/{tcp,http}.mojo` — pre-existing prose style.
- 3 unused-name notices: `pool.mojo:316/319` (`j` in the shutdown counting loops — pre-existing), `client/client.mojo:340` (`port_text` reported unused in one branch — an artifact of the interior-origin-safe restructure; the variable *is* used in the other branch and by the error message).
- No deprecation warnings remain (`__del__`, positional `Pointer.__getitem__`, count-based `alloc` were all migrated).

## 6. Build & test status (honest)

**Build:** `pixi run mojo precompile src/sweet` — **0 errors**. All 14 entry points compile with `-I src` and link: 9 test binaries, 4 example binaries, 1 benchmark binary. `pixi.lock` regenerated (stable channel, `mojo-1.2.0-release.conda`).

**Tests run from the project root** (relative `vendor/…` library paths resolve from cwd):

| Binary | Result |
|---|---|
| `tests/unit/test_http_client_logger_enhancement.mojo` | **PASS** (exit 0) |
| `tests/property/test_http_properties.mojo` | **PASS** |
| `tests/property/test_logger_properties.mojo` | **PASS** |
| `tests/integration/test_request_pipeline.mojo` | **PASS** |
| `tests/integration/test_http_client_logger_enhancement.mojo` (with `tests/integration/udp_log_receiver.py` running on `:15140`) | **PASS** — end-to-end: JSON log payload produced by the logger, sent over the libc UDP FFI sink, received and written by the Python receiver |
| `tests/test_ffi_libuv.mojo` | **PASS** (load, event loop, TCP handle creation, RAII cleanup) |
| `tests/test_http_client_foundation.mojo` | **FAIL at `test_connection_creation`** — pre-existing `>=` vs strict-`>` discrepancy (§4); the remaining tests in that binary are not reached because the helper re-raises |
| `tests/test_ffi_llhttp.mojo` | **SEGFAULT at "simple request parsing"** — pre-existing one-byte opaque allocation for `llhttp_t` (D1); load + parser creation pass |
| `tests/test_ffi_yyjson.mojo` | **FAIL: "Failed to load yyjson library"** — `vendor/yyjson/build/libyyjson.so` does not exist in the repo (the vendored yyjson build was never completed); environment/data issue, not a migration issue |
| `examples/http-client-and-logger`, `…-advanced`, `benchmarks/http_client_logger_enhancement.mojo` | **PASS** (exit 0) |
| `examples/week2-http-server/main.mojo` | starts, binds, blocks in the event loop as designed (killed by timeout) |
| `examples/week2-tcp-server/main.mojo` | starts, binds, segfaults when libuv uses the Mojo closure as a C callback (§4, pre-existing C-ABI boundary defect) |

**Tally:** 9 pass, 3 fail (all three failures traced to pre-existing defects or missing vendored artifacts, each documented above), 2 blocking-server examples run as designed.

## 7. Files changed by this migration

Modified (30): `pixi.lock`; `src/sweet/`: `client/{client,interceptor,pool,types}.mojo`, `core/result.mojo`, `ffi/{libuv,llhttp,yyjson}.mojo`, `http/{request,response}.mojo`, `logging/{core,sampler,serializer,sink}.mojo`, `server/{http,tcp}.mojo`; `tests/`: `test_http_client_foundation.mojo`, `test_ffi_{libuv,llhttp,yyjson}.mojo`, `unit/test_http_client_logger_enhancement.mojo`, `integration/{test_http_client_logger_enhancement,test_request_pipeline}.mojo`, `property/{test_http_properties,test_logger_properties}.mojo`; `examples/{week2-tcp-server,week2-http-server,http-client-and-logger,http-client-and-logger-advanced}/main.mojo`; `benchmarks/http_client_logger_enhancement.mojo`.
Not modified: all 1-line stubs; `docs/research/05-observability.md` defect list; `.kiro/`, `.pi/`, `sweet/.specify/`, `vendor/` (note: `vendor/llhttp` shows a *pre-existing* dirty submodule state in `git status`, unrelated to this pass); `tests/integration/udp_log_receiver.py` (Python, unchanged).

## 8. Watch items for the next toolchain bump

1. Re-try `_`-unbound origins in function-type fields (D7 is a workaround for an upstream LLVM-lowering crash).
2. Re-try closure→named-function-type conversions; the D6 field/bound split exists only because 1.2.0 rejects both directions.
3. `external_call` is link-time-bound; if the project ever links the vendor libs at build time, `LibUV`/`LLHttp`/`YYJson` could go back to typed cached pointers (revisit with a pixi-build recipe).
4. `Layout[NoneType]` is zero-sized in 1.2; any new opaque-handle code must allocate a real unit (e.g. `UInt8`) — see D1.
