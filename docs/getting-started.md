# Getting started with Sweet

Use Linux x86-64 with Pixi installed. Run the commands from the repository
root. The installer uses the [Pixi manifest](../pixi.toml) and
[lockfile](../pixi.lock), prints the Mojo version and builds `build/sweet`.

```sh
./scripts/install-deps.sh
```

These examples let you observe the existing bootstrap. [S1](../.kiro/specs/sweet-api-framework/mojo-stability.md)
holds implementation and release. See [supported environments](supported-environments.md)
for the platform assumptions.

## Start a local server

```sh
pixi run --locked mojo run -I src examples/week2-http-server/main.mojo
```

In another terminal, request the root route and then an unknown route.

```sh
curl -i http://127.0.0.1:8000/
curl -i http://127.0.0.1:8000/missing
```

Expect `200` with the body `Hello from Sweet!` followed by `404` for the missing
path. The root route accepts GET and HEAD. Other methods on that route return
`405`. Stop the server with Ctrl+C.

If the port is busy, append `127.0.0.1 8001` to the server command and change
the port in both requests. The [example](../examples/week2-http-server/main.mojo)
takes an IPv4 address and port in that order. Keep the loopback address for
local experiments. For request ownership and connection limits see the
[bootstrap profile](../.kiro/specs/sweet-api-framework/native-migration.md).

## Explore the compiled example

```sh
build/sweet discover --json
build/sweet check --json
build/sweet inspect users.get --json
```

`inspect` displays a built-in example declaration. Its output describes only
that example. For a one-off source invocation use
`pixi run --locked sweet check --json`. To rebuild the CLI use
`pixi run --locked build-sweet`.

The dependency scan reports prohibited direct imports and OS calls with
`SW301` and a source location. To see how an unavailable capability is
reported, try `build/sweet check --require tls --json`. Expect a nonzero exit
and `SW302`. Read JSON from stdout and compiler or runtime messages from
stderr. The [verification guide](../verification/README.md) covers external
tools and evidence limits.

## Standalone outbound diagnostics

With the local HTTP example running, open a second shell in the checkout.

```sh
pixi run --locked mojo build -I src tools/transport/main.mojo -o build/transport
build/transport get http://127.0.0.1:8000/
```

- **DNS.** For a named host, use `build/transport dns RESOLVER_IP A HOST`
  or replace `A` with `AAAA`. Supply the recursive resolver's IPv4 address
  after the URL when using `get` with a hostname.
- **HTTP.** The synchronous driver waits on epoll outside the worker.
  It handles one fixed body over plain HTTP without redirects, retries or
  connection reuse. The high-level client expects UTF-8 text. See
  [`exchange`](../src/sweet/client/protocol.mojo) for arbitrary response bytes.
- **PostgreSQL.** `build/transport pg-trusted-loopback PORT USER DATABASE`
  queries the current database name on an existing peer at `127.0.0.1`.
  This diagnostic lacks credentials and TLS. Use only a disposable development
  peer that already permits the connection. Leave access controls in place.

## Before relying on background tasks

**A locally accepted task can be lost before commit.** The [draft enqueue
contract](../.kiro/specs/sweet-tasks/requirements.md#requirement-2-enqueue-and-the-durability-window)
calls this the at-most-once window. A crash can discard work still in the
in-memory intent ring. A task staged in a transaction becomes durable only
when the transaction commits. Where durability matters, the design calls
for a confirmed receipt. A timeout can leave the commit outcome unknown.
This example server does not measure that window.
