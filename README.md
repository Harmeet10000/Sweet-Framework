# Sweet - High-Performance API Framework for Mojo

Sweet is a high-performance API server framework written in Mojo that combines the developer experience of FastAPI, the architectural principles of Fastify, and the AOT compilation approach of ElysiaJS.

But I should warn you this is for my fun and being nerdy. Learning while doing and breaking things is better than just chatting with AI,although I will be using AI extensively for writing code but if someone has a better understanding of the subject then please lets work together.

## Current scope

**Design and formal verification are active.** The [stable Mojo policy](.kiro/specs/sweet-api-framework/mojo-stability.md)
holds implementation and release until each dependency has a Modular stable marker.
The [execution model](.kiro/specs/sweet-api-framework/execution-model.md) separates
the protocol contract from the existing bootstrap.

The Linux x86-64 bootstrap uses level-triggered epoll, persistent HTTP/1.1,
ordered responses, bounded incremental framing and method-aware exact routes.
The [standalone transport driver](docs/getting-started.md) supports explicit
DNS peers, HTTP/1.1 and trusted loopback PostgreSQL. Run
`verification/sweet verify --pr` after [verification setup](verification/README.md).
The [architecture](.kiro/specs/README.md) and [performance profiles](.kiro/specs/sweet-api-framework/implementation-roadmap.md)
describe targets. Throughput, zero-copy operation and production readiness remain unverified.

## Quick Start

### Installation

```bash
# Install dependencies
./scripts/install-deps.sh

# Verify installation
pixi run --locked mojo --version
build/sweet check --json
```

### Hello World

> **Note:** This is the current V1 surface — the week2-style `HttpServer` slice
> (`src/sweet/server/http.mojo`) on Mojo 1.3.0 (421b1046). The high-level `Application`
> builder is specified but not implemented yet; this is the minimal example
> that actually works today. Handlers return `Result[HttpResponse, Error]`
> (Railway Oriented Programming), and the current Mojo compiler requires `main()` to delegate
> framework errors through a `run_*() raises Error` helper.

```mojo
from sweet.server.http import HttpServer
from sweet.http.request import HttpRequest
from sweet.http.response import HttpResponse
from sweet.core.result import Result, Ok
from sweet.core.error import Error


def hello_handler(request: HttpRequest) raises Error -> Result[HttpResponse, Error]:
    var response = HttpResponse(200)
    response.body = "Hello, Sweet!"
    return Ok[HttpResponse, Error](response^)


def run_server() raises Error:
    var server = HttpServer("127.0.0.1", 8000)
    server.route("/", hello_handler)
    server.run()  # blocking event loop


def main() raises:
    try:
        run_server()
    except e:
        raise String(e)
```

Build and run (from the repo root):

```bash
pixi run --locked mojo build hello.mojo -I src -o hello
./hello
# then: curl http://localhost:8000/
```

See [Getting Started Guide](docs/getting-started.md) for detailed instructions.

## Architecture and performance

The [implementation roadmap](.kiro/specs/sweet-api-framework/implementation-roadmap.md) defines proof, correctness and performance gates for the proposed components. Linux x86-64 and locked Mojo 1.3.0 (421b1046), constrained to `>=1.3.0,<1.4.0` by `pixi.toml`, are the current bootstrap target. See [supported environments](docs/supported-environments.md) for compatibility.

## Documentation

- **[Getting Started](docs/getting-started.md)** - Installation and first steps
- [Verification and open work](.kiro/specs/session-audit.md)
- **[Implementation Roadmap](.kiro/specs/sweet-api-framework/implementation-roadmap.md)** - V1-V3 roadmap
- **[Design Document](.kiro/specs/sweet-api-framework/design.md)** - Architecture details
- **[Requirements](.kiro/specs/sweet-api-framework/requirements.md)** - Functional requirements

## Implementation status

✅ Project structure created
✅ Native Mojo HTTP parser, JSON syntax reader and Linux worker

See the [migration status](.kiro/specs/sweet-api-framework/native-migration.md) for API changes and remaining limitations.

## License

[To be determined]

## Contributing

[Contributing guidelines to be added]
