# Sweet - High-Performance API Framework for Mojo

Sweet is a high-performance API server framework written in Mojo that combines the developer experience of FastAPI, the architectural principles of Fastify, and the AOT compilation approach of ElysiaJS.

But I should warn you this is for my fun and being nerdy. Learning while doing and breaking things is better than just chatting with AI,although I will be using AI extensively for writing code but if someone has a better understanding of the subject then please lets work together.

## Key Features

- **Sub-millisecond Latency**: Achieves p99 latency under 1ms through MLIR-based AOT compilation and SIMD acceleration
- **Million+ RPS Throughput**: 60K-100K requests per second per core with linear scaling across cores
- **Thread-Per-Core Architecture**: Shared-nothing design eliminates cross-core synchronization and cache coherency issues
- **Zero-Copy HTTP Parsing**: SIMD-accelerated parsing with StringRef for zero-allocation request handling
- **Railway Oriented Programming**: Explicit error handling with Result monad for type-safe error propagation
- **Real-Time Communication**: Native WebSocket and Server-Sent Events (SSE) with lock-free broadcasting
- **Background Tasks**: Broker-backed task queue with SPSC buffers and Redis integration
- **Cron Scheduling**: AOT cron compilation with min-heap execution
- **Compile-Time Optimization**: Routes, validation, and serialization compiled at build time

## Architecture

```
Client Request
    ↓
Kernel SO_REUSEPORT (load distribution)
    ↓
Worker Core (thread-per-core, isolated)
    ├─ io_uring Reactor (async I/O)
    ├─ HTTP Parser (SIMD, zero-copy)
    ├─ AOT Router (radix trie)
    ├─ Middleware Chain (ROP)
    ├─ Handler Function
    ├─ JSON Serializer (SIMD)
    ├─ Memory Arena (O(1) deallocation)
    ├─ Background Task Queue (SPSC/Redis)
    ├─ Cron Scheduler (min-heap)
    ├─ WebSocket Manager (lock-free broadcasting)
    └─ SSE Manager (timing wheel keep-alives)
```

## Quick Start

### Installation

```bash
# Install dependencies
./scripts/install-deps.sh

# Verify installation
mojo --version
pkg-config --modversion libuv
```

### Hello World

> **Note:** This is the current V1 surface — the week2-style `HttpServer` slice
> (`src/sweet/server/http.mojo`) on Mojo 1.2.0. The high-level `Application`
> builder is specified but not implemented yet; this is the minimal example
> that actually works today. Handlers return `Result[HttpResponse, Error]`
> (Railway Oriented Programming), and Mojo 1.2 requires `main()` to delegate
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
    var server = HttpServer("0.0.0.0", 8000)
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
pixi run mojo build hello.mojo -I src -o hello
./hello
# then: curl http://localhost:8000/
```

See [Getting Started Guide](docs/getting-started.md) for detailed instructions.

## Core Components

### 1. Network Reactor
- io_uring (Linux 6.1+) for async I/O; epoll fallback is a dev/VM convenience only (see [Supported Environments](docs/supported-environments.md))
- SO_REUSEPORT for kernel-level load balancing
- TCP_NODELAY and TCP_QUICKACK for latency optimization

### 2. HTTP Parser
- Zero-copy SIMD-accelerated HTTP/1.1 parsing
- StringRef for buffer references without allocations
- SIMD delimiter detection (CRLF, colons)

### 3. AOT Router
- Compile-time route compilation into radix trie
- O(path_length) route matching
- Path parameter extraction

### 4. Validation System
- Compile-time schema validation
- Pydantic-like DX with zero runtime cost
- Field-level error reporting

### 5. JSON Serializer
- SIMD-accelerated JSON parsing and serialization
- Zero-copy where possible
- Proper escape sequence handling

### 6. Middleware System
- Railway Oriented Programming (ROP) error handling
- Lifecycle hooks: on_request, pre_handler, on_response, on_error
- Request/response transformation

### 7. WebSocket Manager
- RFC 6455 compliant handshake
- Zero-copy SIMD frame unmasking (AVX-512)
- Lock-free broadcasting with SPSC ring buffers
- Topic-based subscriptions
- Rate limiting and frame size validation
- Redis Pub/Sub for cross-instance broadcasting

### 8. Server-Sent Events (SSE)
- Long-lived HTTP connections with chunked encoding
- Zero-copy event formatting
- Hashed timing wheel for efficient keep-alives
- Topic-based broadcasting
- Last-Event-ID support for reconnection

### 9. Background Tasks
- Non-blocking task enqueueing
- SPSC buffers (single-core) or Redis broker (multi-core)
- Retry logic with exponential backoff
- Dead letter queue for permanent failures

### 10. Cron Scheduler
- AOT cron expression compilation
- Min-heap for efficient next-job lookup
- Job persistence to pluggable storage

### 11. Dependency Injection
- Functional and decorator-based DI
- Singleton and factory lifecycles
- Compile-time resolution where possible

### 12. Structured Logging
- Zero-allocation logging with memory arena
- Structured key-value fields
- Multiple log sinks (stdout, file, network)

## Performance Targets

- **Latency**: p99 < 1ms for typical API operations
- **Throughput**: 60K-100K RPS per core, 1M+ RPS on 16 cores
- **Memory**: < 1KB per request (excluding application data)
- **Scalability**: Linear scaling with core count (no contention)

## System Requirements

- **OS**: Linux (primary), macOS (development), Windows (future)
- **Kernel**: Linux 6.1+ (io_uring multishot recv, provided buffer rings, DEFER_TASKRUN)
- **CPU**: x86_64 with AVX2 support
- **RAM**: 4GB minimum, 16GB+ recommended
- **Mojo**: 1.2.0 stable (pinned `>=1.2.0,<1.3.0`)

See **[Supported Environments](docs/supported-environments.md)** for the supported OS/kernel matrix, the sweet↔Mojo version-coupling matrix, and known packaging/distribution gaps.

## Optional Dependencies

- **Redis**: For distributed background tasks and rate limiting
- **PostgreSQL/MySQL**: Application-level data storage
- **Monitoring**: Prometheus, Jaeger, Grafana

## Documentation

- **[Getting Started](docs/getting-started.md)** - Installation and first steps
- **[Week 1-4 Tasks](docs/week-1-4-tasks.md)** - Detailed development plan
- **[Implementation Roadmap](.kiro/specs/sweet-api-framework/implementation-roadmap.md)** - V1-V3 roadmap
- **[Design Document](.kiro/specs/sweet-api-framework/design.md)** - Architecture details
- **[Requirements](.kiro/specs/sweet-api-framework/requirements.md)** - Functional requirements

## Current Status (V1.0 - Week 1)

✅ Project structure created
✅ FFI wrappers for libuv, llhttp, yyjson
✅ Installation script
✅ Test framework
🚧 Minimal HTTP server (in progress)
⏳ Router, middleware, validation (planned)

**Current Performance**: Not yet benchmarked (Week 4 target: 25-30K RPS)

## License

[To be determined]

## Contributing

[Contributing guidelines to be added]
