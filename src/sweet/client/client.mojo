from sweet.client.config import BinaryIP, EgressPolicy, validate_egress_ip
from sweet.client.interceptor import FrozenChain
from sweet.client.protocol import Target, parse_target, redirect_headers, ResponseFraming
from sweet.client.pool import OriginPool
from sweet.client.types import BodyLease, GenerationalHandle
from sweet.client.retry import CircuitBreakerSlot, CircuitBreakerSpec, TestRng
from sweet.http.parser import RequestParser, COMPLETE, NEED_INPUT, token, valid_field, MAX_BODY
from sweet.platform.linux import ipv4
from sweet.reactor.outbound import Channel, ExchangeDriver, Standalone, remaining, delay_until
# HTTP client foundations for the enhancement spec.

from sweet.client.config import ClientConfig, PoolConfig, DNSConfig
from sweet.client.interceptor import RequestInterceptor, ResponseInterceptor, ensure_required_header
from sweet.client.pool import HostPort, Connection, ConnectionPool, ConnectionMetrics
from sweet.client.dns import DNSResolver
from sweet.client.protocol import ProtocolHandler, create_http1_handler, create_http2_handler
from sweet.platform.linux import now_ms as monotonic_ms
from sweet.client.retry import RetryPolicy
from sweet.core.error import Error
from sweet.core.result import Result, Ok, Err


struct ClientTimeouts(Copyable):
    var connect_timeout_ms: Int
    var request_timeout_ms: Int
    var idle_timeout_ms: Int
    var dns_timeout_ms: Int

    def __init__(out self, connect_timeout_ms: Int = 1_000, request_timeout_ms: Int = 5_000, idle_timeout_ms: Int = 30_000, dns_timeout_ms: Int = 500):
        self.connect_timeout_ms = connect_timeout_ms
        self.request_timeout_ms = request_timeout_ms
        self.idle_timeout_ms = idle_timeout_ms
        self.dns_timeout_ms = dns_timeout_ms


struct StreamingBody(Copyable):
    var chunks: List[String]
    var next_index: Int
    var chunked_transfer: Bool

    def __init__(out self):
        self.chunks = List[String]()
        self.next_index = 0
        self.chunked_transfer = False

    def append_chunk(mut self, chunk: String):
        self.chunks.append(chunk)

    def has_next(self) -> Bool:
        return self.next_index < len(self.chunks)

    def next_chunk(mut self) -> Optional[String]:
        if not self.has_next():
            return None
        var chunk = self.chunks[self.next_index]
        self.next_index += 1
        return chunk

    def rewind(mut self):
        self.next_index = 0

    def to_string(self) -> String:
        var result = ""
        for i in range(len(self.chunks)):
            result += self.chunks[i]
        return result


struct ClientRequest(Movable):
    var method: String
    var url: String
    var headers: Dict[String, String]
    var body: String
    var timeout_ms: Int
    var connect_timeout_ms: Int
    var idle_timeout_ms: Int
    var metadata: Dict[String, String]
    var streaming_body: StreamingBody
    var max_retries: Int
    var allow_non_idempotent_retry: Bool
    var follow_redirects: Bool
    var use_http2: Bool
    var discard_body: Bool
    var use_pipelining: Bool

    def __init__(out self, method: String, url: String):
        self.method = method
        self.url = url
        self.headers = Dict[String, String]()
        self.body = ""
        self.timeout_ms = 5_000
        self.connect_timeout_ms = 1_000
        self.idle_timeout_ms = 30_000
        self.metadata = Dict[String, String]()
        self.streaming_body = StreamingBody()
        self.max_retries = 3
        self.allow_non_idempotent_retry = False
        self.follow_redirects = False
        self.use_http2 = False
        self.discard_body = False
        self.use_pipelining = False

    def with_header(mut self, key: String, value: String):
        self.headers[key] = value

    def with_body(mut self, body: String):
        self.body = body

    def with_timeout(mut self, timeout_ms: Int):
        self.timeout_ms = timeout_ms

    def with_connect_timeout(mut self, timeout_ms: Int):
        self.connect_timeout_ms = timeout_ms

    def with_idle_timeout(mut self, timeout_ms: Int):
        self.idle_timeout_ms = timeout_ms

    def with_metadata(mut self, key: String, value: String):
        self.metadata[key] = value

    def with_stream_chunk(mut self, chunk: String):
        self.streaming_body.chunked_transfer = True
        self.streaming_body.append_chunk(chunk)

    def enable_http2(mut self):
        self.use_http2 = True

    def enable_pipelining(mut self):
        self.use_pipelining = True

    def allow_retry_for_non_idempotent(mut self):
        self.allow_non_idempotent_retry = True

    def set_max_retries(mut self, max_retries: Int):
        self.max_retries = max_retries

    def body_payload(self) -> String:
        if self.body.byte_length() > 0:
            return self.body
        return self.streaming_body.to_string()


struct ClientResponse(Movable):
    var status: Int
    var headers: Dict[String, String]
    var body: String
    var protocol: String
    var metadata: Dict[String, String]
    var body_chunks: List[String]
    var trailers: Dict[String, String]
    var stream_complete: Bool

    def __init__(out self, status: Int = 200):
        self.status = status
        self.headers = Dict[String, String]()
        self.body = ""
        self.protocol = "HTTP/1.1"
        self.metadata = Dict[String, String]()
        self.body_chunks = List[String]()
        self.trailers = Dict[String, String]()
        self.stream_complete = True

    def is_success(self) -> Bool:
        return self.status >= 200 and self.status < 300

    def is_redirect(self) -> Bool:
        return self.status >= 300 and self.status < 400

    def is_error(self) -> Bool:
        return self.status >= 400

    def append_chunk(mut self, chunk: String):
        self.body_chunks.append(chunk)
        self.body += chunk
        self.stream_complete = False

    def finish_stream(mut self):
        self.stream_complete = True


struct _Origin(Movable):
    # Synchronous ownership permits one outstanding request per origin.
    var key: String
    var pool: OriginPool
    var sockets: List[Channel]
    var breaker: CircuitBreakerSlot
    var peer_ip: Int
    var last_used: Int

    def __init__(out self, key: String):
        self.key = key
        self.pool = OriginPool(1)
        self.sockets = []
        self.breaker = CircuitBreakerSlot()
        self.peer_ip = -1
        self.last_used = 0

    def release(mut self, handle: GenerationalHandle, retire: Bool):
        _ = self.pool.release(handle, retire)
        if retire:
            self.sockets.clear()


def follow_location(source: String, location: String, mut headers: Dict[String, String]) raises Error -> String:
    var secure = source.lower().startswith("https://")
    if secure and location.lower().startswith("http://"):
        raise Error("SW320 HTTPS downgrade")
    var old = parse_target(source)
    var url = location.copy()
    if location.startswith("//"):
        url = "http:" + location
    elif location.startswith("/"):
        url = "http://" + old.authority + location
    var target = parse_target(url)
    var cross = old.host != target.host or old.port != target.port
    if redirect_headers(headers, cross, secure, False) != 0:
        raise Error("SW320 HTTPS downgrade")
    return url^


struct HTTPClient:
    var origins: List[_Origin]
    var egress: EgressPolicy
    var discard_drain_max_bytes: UInt64
    var breaker_spec: CircuitBreakerSpec
    var rng: TestRng
    var config: ClientConfig
    var default_headers: Dict[String, String]
    var pool: ConnectionPool
    var dns: DNSResolver
    var retry_policy: RetryPolicy
    var request_interceptors: List[RequestInterceptor]
    var response_interceptors: List[ResponseInterceptor]
    var clock_ms: Int
    var redirect_count: Int

    def __init__(out self, config: ClientConfig = ClientConfig(), egress: EgressPolicy = EgressPolicy.PublicOnly()):
        self.origins = []
        self.egress = egress.copy()
        self.discard_drain_max_bytes = 65536
        self.breaker_spec = CircuitBreakerSpec()
        self.rng = TestRng(1)
        self.config = config.copy()
        self.default_headers = Dict[String, String]()
        self.default_headers["User-Agent"] = "SweetHTTPClient/0.1.0"
        self.pool = ConnectionPool(PoolConfig(config.max_connections_per_host, config.idle_timeout_ms, config.max_pending_requests_per_host))
        self.dns = DNSResolver(DNSConfig(60, 10, 128, config.dns_timeout_ms))
        self.retry_policy = RetryPolicy()
        self.request_interceptors = List[RequestInterceptor]()
        self.response_interceptors = List[ResponseInterceptor]()
        self.clock_ms = 0
        self.redirect_count = 0

    def tick(mut self, delta_ms: Int = 1):
        self.clock_ms += delta_ms

    def now_ms(self) -> Int:
        return self.clock_ms

    def configure_retry_policy(mut self, retry_policy: RetryPolicy):
        self.retry_policy = retry_policy.copy()

    def add_request_interceptor(mut self, interceptor: RequestInterceptor):
        self.request_interceptors.append(interceptor.copy())

    def add_response_interceptor(mut self, interceptor: ResponseInterceptor):
        self.response_interceptors.append(interceptor.copy())

    def apply_request_interceptors(mut self, req: ClientRequest) raises Error -> ClientRequest:
        var updated = ClientRequest(req.method, req.url)
        updated.body = req.body
        updated.timeout_ms = req.timeout_ms
        updated.connect_timeout_ms = req.connect_timeout_ms
        updated.idle_timeout_ms = req.idle_timeout_ms
        updated.streaming_body = req.streaming_body.copy()
        updated.max_retries = req.max_retries
        updated.allow_non_idempotent_retry = req.allow_non_idempotent_retry
        updated.follow_redirects = req.follow_redirects
        updated.use_http2 = req.use_http2
        updated.use_pipelining = req.use_pipelining
        for item in req.headers.items():
            updated.headers[item.key] = item.value
        for item in req.metadata.items():
            updated.metadata[item.key] = item.value
        updated.discard_body = req.discard_body
        FrozenChain(self.request_interceptors, self.response_interceptors).prepare(updated.headers, updated.metadata)
        return updated^

    def apply_response_interceptors(mut self, response: ClientResponse) raises Error -> ClientResponse:
        var updated = ClientResponse(response.status)
        updated.trailers = response.trailers.copy()
        updated.body = response.body
        updated.protocol = response.protocol
        updated.stream_complete = response.stream_complete
        for item in response.headers.items():
            updated.headers[item.key] = item.value
        for item in response.metadata.items():
            updated.metadata[item.key] = item.value
        for i in range(len(response.body_chunks)):
            updated.body_chunks.append(response.body_chunks[i])
        FrozenChain(self.request_interceptors, self.response_interceptors).finish(updated.status, updated.metadata)
        return updated^

    def new_request(self, method: String, url: String) -> ClientRequest:
        var request = ClientRequest(method, url)
        request.timeout_ms = self.config.request_timeout_ms
        request.connect_timeout_ms = self.config.connect_timeout_ms
        request.idle_timeout_ms = self.config.idle_timeout_ms
        request.follow_redirects = self.config.follow_redirects
        request.use_http2 = self.config.enable_http2
        request.use_pipelining = self.config.enable_pipelining
        for item in self.default_headers.items():
            request.headers[item.key] = item.value
        return request^

    def get(self, url: String) -> ClientRequest:
        return self.new_request("GET", url)

    def post(self, url: String, body: String) -> ClientRequest:
        var request = self.new_request("POST", url)
        request.body = body
        return request^

    def resolve_host(mut self, host: String) -> List[String]:
        return self.dns.resolve(host, self.now_ms())

    def acquire_connection(mut self, host: String, port: Int, protocol: String = "HTTP/1.1") raises Error -> Connection:
        if len(self.dns.resolve(host, self.now_ms())) == 0:
            raise Error("SW302: no resolved address. Configure a hosts entry or supply an IPv4 literal")
        var pipeline_depth = 1
        if self.config.enable_pipelining and protocol == "HTTP/1.1":
            pipeline_depth = self.config.max_pipelined_requests
        return self.pool.acquire(host, port, protocol, self.now_ms(), pipeline_depth)

    def release_connection(mut self, conn: Connection):
        self.pool.release(conn, self.now_ms())

    def remove_connection(mut self, conn: Connection):
        self.pool.remove(conn)

    def pool_metrics(self) -> ConnectionMetrics:
        return self.pool.stats()

    def cleanup_idle_connections(mut self) -> Int:
        return self.pool.cleanup_idle(self.now_ms())

    def make_protocol_handler(self, request: ClientRequest) -> ProtocolHandler:
        if request.use_http2:
            return create_http2_handler(100)
        var pipeline_depth = 1
        if request.use_pipelining:
            pipeline_depth = self.config.max_pipelined_requests
        return create_http1_handler(pipeline_depth)

    def apply_redirect_and_compression_metadata(mut self, request: ClientRequest, mut response: ClientResponse):
        if request.follow_redirects and "location" in response.headers:
            self.redirect_count += 1
            response.metadata["redirect_count"] = String(self.redirect_count)
        if "accept-encoding" in request.headers and "content-encoding" in response.headers:
            for item in response.headers.items():
                if item.key == "content-encoding":
                    response.metadata["compression"] = item.value

    def execute_async(mut self, req: ClientRequest) -> Result[ClientResponse, Error]:
        return Err[ClientResponse, Error](Error("SW302 unsupported_capability client.async on linux-64. Use execute outside the worker"))

    def get_async(mut self, url: String) -> Result[ClientResponse, Error]:
        return self.execute_async(self.get(url))

    def post_async(mut self, url: String, body: String) -> Result[ClientResponse, Error]:
        return self.execute_async(self.post(url, body))

    def execute(mut self, req: ClientRequest) raises Error -> ClientResponse:
        var driver = Standalone()
        return self.execute_with(req, driver)

    def execute_with[D: ExchangeDriver](mut self, req: ClientRequest, mut driver: D) raises Error -> ClientResponse:
        if min(req.timeout_ms, req.connect_timeout_ms) <= 0 or max(req.timeout_ms, req.connect_timeout_ms) > 2147483647:
            raise Error("Invalid request deadline")
        var deadline = monotonic_ms() + req.timeout_ms
        var chain = FrozenChain(self.request_interceptors, self.response_interceptors)
        var headers = req.headers.copy()
        var metadata = req.metadata.copy()
        chain.prepare(headers, metadata)
        if req.use_http2 or req.use_pipelining or req.streaming_body.chunked_transfer:
            raise Error("SW302 unsupported_capability client.transport")
        var url = req.url.copy()
        var method = req.method.copy()
        var body = req.body.copy()
        var redirects = 0
        var attempt = 1
        while True:
            _ = remaining(deadline)
            var target = parse_target(url)
            var wire = _encode(target, method, headers, body)
            var addresses = self.dns.resolve_until(target.host, deadline)
            if len(addresses) == 0:
                raise Error("No IPv4 answer")
            var ip = ipv4(addresses[0])
            var network = UInt32(0)
            for i in range(4):
                network = (network << 8) | UInt32((ip >> (8*i)) & 255)
            if ip < 0 or not validate_egress_ip(BinaryIP.ipv4(network), self.egress):
                raise Error("SW323 egress denied")
            var key = target.host + ":" + String(target.port)
            var idx = 0
            while idx < len(self.origins) and self.origins[idx].key != key:
                idx += 1
            if idx == len(self.origins):
                self.origins.append(_Origin(key))
            ref origin = self.origins[idx]
            var now = monotonic_ms()
            var ticket = origin.breaker.before_call(UInt64(now)*1000000, self.breaker_spec)
            if not ticket.allowed:
                raise Error("Circuit open")
            var response = ClientResponse()
            try:
                if len(origin.sockets) and (
                    origin.peer_ip != ip or now - origin.last_used >= req.idle_timeout_ms
                ):
                    var stale = origin.pool.acquire(1)
                    origin.release(stale, True)
                if not len(origin.sockets):
                    var socket = Channel(addresses[0], target.port, min(deadline, now + req.connect_timeout_ms))
                    if not origin.pool.install(0):
                        raise Error("Origin slot unavailable")
                    origin.peer_ip = ip
                    origin.sockets.append(socket^)
                var handle = origin.pool.acquire(1)
                if handle.bits == 0:
                    raise Error("Origin busy")
                try:
                    var retire = _transfer(origin.sockets[0], handle, driver, wire, body, method, deadline, req.discard_body, self.discard_drain_max_bytes, response)
                    origin.last_used = monotonic_ms()
                    origin.release(handle, retire)
                except err:
                    origin.release(handle, True)
                    raise err^
            except err:
                origin.breaker.complete(ticket, CircuitBreakerSlot.ProbeFail, UInt64(monotonic_ms())*1000000, self.breaker_spec, self.rng)
                raise err^
            now = monotonic_ms()
            origin.breaker.complete(ticket, CircuitBreakerSlot.ProbeFail if response.status >= 500 else CircuitBreakerSlot.ProbeOk, UInt64(now)*1000000, self.breaker_spec, self.rng)
            var status = response.status
            if req.follow_redirects and (status == 301 or status == 302 or status == 303 or status == 307 or status == 308):
                var location = response.headers.get("location")
                if location is not None:
                    if redirects >= 5:
                        raise Error("Redirect limit exceeded")
                    redirects += 1
                    url = follow_location(url, location.value(), headers)
                    if (status == 303 and method != "HEAD") or ((status == 301 or status == 302) and method == "POST"):
                        method = "GET"
                        body = ""
                    continue
            var retryable = self.retry_policy.is_idempotent_method(method) and self.retry_policy.should_retry(method, attempt, status)
            if retryable and attempt <= req.max_retries:
                var delay = self.retry_policy.jittered_delay_ms(attempt-1)
                if 0 <= delay < deadline - now:
                    delay_until(now + delay)
                    attempt += 1
                    continue
            _ = remaining(deadline)
            response.metadata = metadata^
            response.metadata["retryable"] = String(retryable)
            response.metadata["redirect_count"] = String(redirects)
            self.redirect_count += redirects
            chain.finish(status, response.metadata)
            return response^

    def execute_result(mut self, req: ClientRequest) -> Result[ClientResponse, Error]:
        try:
            return Ok[ClientResponse, Error](self.execute(req))
        except err:
            return Err[ClientResponse, Error](err^)

    def get_response(mut self, url: String) raises Error -> ClientResponse:
        var request = self.get(url)
        return self.execute(request)

    def post_response(mut self, url: String, body: String) raises Error -> ClientResponse:
        var request = self.post(url, body)
        return self.execute(request)


def _encode(target: Target, method: String, headers: Dict[String, String], body: String) raises Error -> String:
    if (
        not token(method)
        or len(headers) > 97
        or method.byte_length() > 64
        or method == "CONNECT"
    ):
        raise Error("Invalid HTTP method or header count")
    if body.byte_length() > MAX_BODY:
        raise Error("Request exceeds body budget")
    var wire = (
        method + " " + target.path + " HTTP/1.1\r\nHost: " + target.authority
    )
    wire += (
        "\r\nConnection: keep-alive\r\nContent-Length: "
        + String(body.byte_length())
        + "\r\n"
    )
    var names = Dict[String, Bool]()
    for entry in headers.items():
        if (
            wire.byte_length()
            + entry.key.byte_length()
            + entry.value.byte_length()
            + 6
            > 8192
        ):
            raise Error("Request header budget exceeded")
        var key = entry.key.lower()
        if (
            key in names
            or not token(entry.key)
            or not valid_field(entry.value)
            or key == "connection"
            or key == "host"
            or key == "transfer-encoding"
            or key == "content-length"
            or key == "upgrade"
            or key == "expect"
            or key == "trailer"
        ):
            raise Error("Invalid or transport-owned HTTP field")
        names[key] = True
        wire += entry.key + ": " + entry.value + "\r\n"
    wire += "\r\n"
    if wire.byte_length() > 8192:
        raise Error("Request header budget exceeded")
    return wire^


def _transfer[D: ExchangeDriver](
    mut channel: Channel, handle: GenerationalHandle, mut driver: D,
    wire: String, body: String, method: String, deadline: Int,
    discard: Bool, budget: UInt64, mut response: ClientResponse,
) raises Error -> Bool:
    channel.write(wire.as_bytes(), deadline)
    channel.write(body.as_bytes(), deadline)
    driver.step(deadline)
    var framing = ResponseFraming(method)
    var parser = RequestParser(MAX_BODY, method)
    var lease = BodyLease.open(handle, 0, handle.generation(), 1, 1, 0)
    var buf = List[UInt8](length=8192, fill=0)
    var eof = False
    while parser.status == NEED_INPUT:
        var n = channel.read(buf, deadline)
        if n == 0:
            eof = True
            parser.eof()
            break
        var offset = 0
        if not framing.complete:
            offset = framing.feed(Span(buf)[:n])
            if framing.error != 0:
                raise Error("SW" + String(framing.error) + " invalid response")
            _ = parser.consume(Span(buf)[:offset])
            if framing.complete and discard and parser.status == NEED_INPUT:
                # Unknown lengths cannot promise a bounded drain.
                if framing.body_length < 0 or lease.discard(UInt64(framing.body_length), budget) == BodyLease.RETIRE:
                    response.status = parser.code
                    response.headers = parser.request.headers.copy()
                    response.stream_complete = False
                    return True
        if offset < n:
            var step = parser.consume(Span(buf)[offset:n])
            if step.consumed != n-offset:
                raise Error("SW316 unsolicited response bytes")
    if parser.status != COMPLETE or not framing.complete:
        raise Error("SW316 incomplete response")
    response.status = parser.code
    response.headers = parser.request.headers.copy()
    response.trailers = parser.request.trailers.copy()
    if not discard:
        if lease.read(handle.bits, 0, handle.generation(), 1, 1, 0, UInt64(len(parser.request.body))) != 0:
            raise Error("SW319 response body budget")
        try:
            response.body = parser.request.text()
        except:
            raise Error("Non-UTF-8 response")
    var connection = response.headers.get("connection")
    if connection is not None:
        for option in connection.value().split(","):
            if String(option.strip()).lower() == "close":
                return True
    return eof
