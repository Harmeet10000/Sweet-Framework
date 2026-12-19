# Sweet examples

These files illustrate the bootstrap or record proposed API shapes. The
[owning specifications](../.kiro/specs/README.md) define the target API.
[S1](../.kiro/specs/sweet-api-framework/mojo-stability.md) holds implementation
and release. The inventory makes no claim that a program passed on this revision.

## Bootstrap observations

| Program | What to look for |
|---|---|
| [HTTP server](http-server/main.mojo) | Local HTTP example with host and port arguments. Start with the [walkthrough](../docs/getting-started.md). |
| [TCP echo server](tcp-echo-server/main.mojo) | Echo protocol on port 8000. It binds all interfaces. Use an isolated environment and stop other listeners on that port first. |
| [REST API](rest-api/main.mojo) | Loopback server for the demo-token request to `GET /users/1`. |

## API sketches

- [HTTP client and logger](http-client-and-logger/main.mojo) shows request interception, a local request and log flushing.
- [Advanced client and logger](http-client-and-logger-advanced/main.mojo) illustrates protocol selection, streaming, interceptors and sinks. Consult the [client contract](../.kiro/specs/sweet-http-client/requirements.md) for capability gates.

## Reserved examples

[Hello world](hello-world/main.mojo), [CRUD](crud-api/main.mojo),
[background tasks](background-tasks/main.mojo), [SSE](sse-streaming/main.mojo)
and [WebSocket chat](websocket-chat/main.mojo) contain headings only.
