# Getting started with Sweet

Use Linux x86-64 and Pixi. The repository lockfile supplies Mojo 1.3.0 (421b1046), with the `pixi.toml` requirement `>=1.3.0,<1.4.0`. Run from the project root.

```sh
./scripts/install-deps.sh
```

## Start a local server

The [HTTP example](../examples/week2-http-server/main.mojo) serves the root path on port 8000. It binds 127.0.0.1 by default. Optional positional arguments select a different IPv4 address and port.

```sh
pixi run --locked mojo run -I src examples/week2-http-server/main.mojo
```

From another shell run `curl -i http://127.0.0.1:8000/`. Expect a 200 response with the body `Hello from Sweet!`. A missing path returns 404. Stop the process with Ctrl+C. If binding fails check port availability. The worker serves one response at a time, preserves unread requests and renews a ten-second deadline after each persistent reply. A request owns its body bytes. Call `request.text()` only for text payloads. A non-GET method other than HEAD on the example route returns 405. Read [the supported profile](../.kiro/specs/sweet-api-framework/native-migration.md) before using it for other traffic.

## Explore the compiled example

```sh
build/sweet discover --json
build/sweet check --json
build/sweet inspect users.get --json
verification/sweet effects users.get
```

This offline command projects an example declaration. It does not inspect arbitrary applications. For verification profiles, counterexamples, external tool setup and testing see [the runbook](../verification/README.md). For implementation work see [the spec index](../.kiro/specs/README.md).

## Native build and capability checks

The installer builds `build/sweet`. Rebuild after editing sources with `pixi run --locked build-sweet`. For a one-off invocation use `pixi run --locked sweet check --json`. Run from the checkout root. The command scans direct imports and OS calls in the framework source. SW301 reports the file and line for a prohibited dependency. `build/sweet check --require tls --json` deliberately returns a nonzero status and SW302. Read JSON on stdout. Compiler or runtime messages can appear on stderr.

## Standalone outbound diagnostics

Build once and use the running HTTP example from another shell.

```sh
pixi run --locked mojo build -I src tools/transport/main.mojo -o build/transport
build/transport get http://127.0.0.1:8000/
```

Use `build/transport dns RESOLVER_IP A HOST` or `AAAA` with an explicitly chosen recursive server. For HTTP names pass its IPv4 address after the URL. Only plain HTTP with one fixed body, no automatic redirects, no automatic retries and no connection reuse is available. The synchronous driver waits on epoll and must run outside the worker. Use `exchange` in [protocol.mojo](../src/sweet/client/protocol.mojo) for arbitrary response bytes. The high-level client returns UTF-8 text.

`build/transport pg-trusted-loopback PORT USER DATABASE` sends a read-only current-database query to an explicitly trusted PostgreSQL development peer at 127.0.0.1. There is no credential or TLS support. Keep existing database access controls in place. Only use a disposable peer that already permits the connection. These diagnostics never start a peer themselves.
