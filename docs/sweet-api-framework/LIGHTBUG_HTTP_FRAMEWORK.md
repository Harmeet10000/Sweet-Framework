# Lightbug HTTP Framework Documentation
## Simple and Sweet Mojo HTTP Framework

---

## Overview

Lightbug is a simple and sweet HTTP framework for Mojo that builds on best practices from systems programming (Golang FastHTTP, Rust may_minihttp).

> ⚠️ **Note**: Lightbug is not production-ready yet. Use for experimentation and development.

### Current Features

- ✅ Pure Mojo networking (no Python dependencies by default)
- ✅ TCP-based server and client implementation
- ✅ Custom route handlers
- ✅ HTTP request/response primitives
- ✅ Fully typed (no `def` functions used)

### Roadmap

- 🔄 WebSocket Support
- 🔄 SSL/HTTPS support
- 🔄 UDP support
- 🔄 Better error handling
- 🔄 JSON/form/multipart support
- 🔄 HTTP 2.0/3.0 support
- 🔄 ASGI spec conformance

---

## Installation

Add to your `mojoproject.toml`:

```toml
[project]
channels = ["conda-forge", "https://conda.modular.com/max", "https://repo.prefix.dev/mojo-community"]

[dependencies]
lightbug_http = ">=0.1.8"
```

Then run:
```bash
magic install
```

---

## Quick Start

### Basic Server

```mojo
from lightbug_http import *

fn main() raises:
    var server = Server()
    var handler = Welcome()
    server.listen_and_serve("0.0.0.0:8080", handler)
```

### HTTPService Trait

Create handlers by implementing the `HTTPService` trait:

```mojo
trait HTTPService:
    fn func(mut self, req: HTTPRequest) raises -> HTTPResponse:
        ...

@value
struct Printer(HTTPService):
    fn func(mut self, req: HTTPRequest) raises -> HTTPResponse:
        var uri = req.uri
        print("Request URI: ", to_string(uri.request_uri))
        print("Request method: ", req.method)
        print("Request protocol: ", req.protocol)
        
        var body = req.body_raw
        print("Request Body: ", to_string(body))
        
        return OK(body)
```

---

## Routing

### Basic Router

```mojo
from lightbug_http import *

@value
struct ExampleRouter(HTTPService):
    fn func(mut self, req: HTTPRequest) raises -> HTTPResponse:
        var body = req.body_raw
        var uri = req.uri

        if uri.path == "/":
            print("I'm on the index path!")
            return OK("Home")
            
        elif uri.path == "/first":
            print("I'm on /first!")
            return OK("First")
            
        elif uri.path == "/second":
            print("I'm on /second!")
            return OK("Second")
            
        elif uri.path == "/echo":
            print(to_string(body))
            return OK(body)

        return NotFound(uri.path)
```

---

## Serving Static Files

```mojo
from lightbug_http import *

@value
struct Welcome(HTTPService):
    fn func(mut self, req: HTTPRequest) raises -> HTTPResponse:
        var uri = req.uri

        if uri.path == "/":
            var html: Bytes
            with open("static/index.html", "r") as f:
                html = f.read_bytes()
            return OK(html, "text/html; charset=utf-8")

        if uri.path == "/logo.png":
            var image: Bytes
            with open("static/logo.png", "r") as f:
                image = f.read_bytes()
            return OK(image, "image/png")

        return NotFound(uri.path)
```

---

## HTTP Client

### Making Requests

```mojo
from lightbug_http import *
from lightbug_http.client import Client

fn test_request(mut client: Client) raises -> None:
    var uri = URI.parse_raises("http://httpbin.org/status/404")
    var headers = Header("Host", "httpbin.org")

    var request = HTTPRequest(uri, headers)
    var response = client.do(request^)

    # Print status code
    print("Response:", response.status_code)

    # Print parsed headers
    print("Content-Type:", response.headers["Content-Type"])
    print("Content-Length:", response.headers["Content-Length"])
    print("Server:", to_string(response.headers["Server"]))

    print("Is connection set to connection-close? ", response.connection_close())

    # Print body
    print(to_string(response.body_raw))

fn main() -> None:
    try:
        var client = Client()
        test_request(client)
    except e:
        print(e)
```

---

## Response Helpers

```mojo
# 200 OK with body
OK(body)

# 200 OK with content type
OK(body, "application/json")

# 404 Not Found
NotFound(path)
```

---

## Server Implementation

### Pure Mojo (Default)

```mojo
from lightbug_http.sys.server import SysServer
from lightbug_http.service import Printer

fn main() raises:
    var server = SysServer()
    let handler = Printer()
    server.listen_and_serve("0.0.0.0:8080", handler)
```

### Python Socket Backend

```mojo
from lightbug_http.python.server import PythonServer
from lightbug_http.service import Printer

fn main() raises:
    var server = PythonServer()
    let handler = Printer()
    server.listen_and_serve("0.0.0.0:8080", handler)
```

> Note: As of September 2024, PythonServer and PythonClient may throw compilation errors.

---

## Request Object

### HTTPRequest Fields

```mojo
struct HTTPRequest:
    var uri: URI           # Request URI
    var method: String     # HTTP method (GET, POST, etc.)
    var protocol: String   # HTTP protocol version
    var headers: Headers   # Request headers
    var body_raw: Bytes    # Raw request body
```

### URI Access

```mojo
var uri = req.uri
print("Path: ", uri.path)
print("Query: ", uri.query)
print("Host: ", uri.host)
```

### Header Access

```mojo
var header = req.headers
print("Content-Type: ", to_string(header[HeaderKey.CONTENT_TYPE]))
```

---

## Response Object

### HTTPResponse Fields

```mojo
struct HTTPResponse:
    var status_code: Int      # HTTP status code
    var headers: Dict         # Response headers
    var body_raw: Bytes       # Response body
```

### Creating Responses

```mojo
# OK response
fn ok_response() -> HTTPResponse:
    return OK("Hello, World!")

# JSON response
fn json_response() -> HTTPResponse:
    return OK('{"status": "ok"}', "application/json")

# Custom status
fn custom_response() -> HTTPResponse:
    var resp = HTTPResponse()
    resp.status_code = 201
    resp.body_raw = "Created"
    return resp
```

---

## Future Libraries

The Lightbug vision includes three libraries:

1. **lightbug_http** - HTTP infrastructure (current)
   - Pure Mojo networking
   - Server and client
   - Basic routing

2. **lightbug_api** - Tools for great APIs (coming later)
   - OpenAPI spec support
   - Domain-driven design utilities
   - Enhanced routing

3. **lightbug_web** - Full-stack framework (future)
   - Similar to NextJS/SvelteKit
   - Full modern web application support

---

## Community Libraries

### Logging
- `@toasty/stump` - Logging library

### CLI and Terminal
- `@toasty/prism` - CLI utilities
- `@toasty/mog` - Terminal utilities

### Date/Time
- `@mojoto/morrow` - Date/time library
- `@toasty/small-time` - Lightweight time utilities

---

## Contributing

1. Fork the Project
2. Create your Feature Branch (`git checkout -b feature/AmazingFeature`)
3. Commit your Changes (`git commit -m 'Add some AmazingFeature'`)
4. Push to the Branch (`git push origin feature/AmazingFeature`)
5. Open a Pull Request

---

## Acknowledgments

Lightbug draws inspiration from:
- FastHTTP (Golang)
- may_minihttp (Rust)
- FireTCP (Early Mojo TCP implementation)

---

## License

Distributed under the MIT License.

---

## Links

- **GitHub**: https://github.com/snyata/mojo_http
- **Documentation**: https://lightbug-docs.vercel.app/
