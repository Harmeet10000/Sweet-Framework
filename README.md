# Sweet

Sweet is an API framework project in Mojo. I'm building it to learn how much of
a server can feel like writing an ordinary function while still making memory
ownership, failure and the cost of each request explicit. If you've found a
counterexample or a simpler design, I'd love to work through it with you.

## Quick start

On Linux x86-64 with Pixi installed, run the local HTTP example from the
repository root.

```sh
./scripts/install-deps.sh
pixi run --locked mojo run -I src examples/http-server/main.mojo
```

In another terminal, run `curl -i http://127.0.0.1:8000/`. Look for a 200
response and `Hello from Sweet!`. Press Ctrl+C in the first terminal to stop.

Use this example to observe the existing bootstrap. The [S1 admission policy](.kiro/specs/sweet-api-framework/mojo-stability.md)
holds implementation and release pending evidence for the required Mojo APIs.

## Explore Sweet

- [Example inventory](examples/README.md) separates bootstrap programs from sketches and placeholders.
- [Getting started](docs/getting-started.md) covers the server, CLI and transport examples.
- [Supported environments](docs/supported-environments.md) explains the platform and compiler lock.
- [Specification index](.kiro/specs/README.md) identifies the owner of each behavior.
- [Verification guide](verification/README.md) explains how to interpret evidence and its limits.
- [Contributing](CONTRIBUTING.md) covers proposals, bug reports and pull requests.

Sweet is licensed under the [Apache License 2.0](LICENSE).
