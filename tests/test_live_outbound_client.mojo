from sweet.client.client import HTTPClient, follow_location
from sweet.client.config import BinaryIP, CIDR, EgressPolicy
from sweet.client.interceptor import RequestInterceptor, ResponseInterceptor
from sweet.client.retry import CircuitBreakerSpec
from sweet.core.error import Error
from sweet.platform.linux import listener, accept_one, receive, send_some, close_fd, transient, query_id, now_ms
from sweet.reactor.outbound import ExchangeDriver, remaining
from sweet.http.parser import RequestParser, COMPLETE, NEED_INPUT


def check(ok: Bool, message: String) raises Error:
    if not ok:
        raise Error(message)


struct Peer(Movable):
    var fd: Int
    var port: Int
    var conn: Int
    var accepts: Int
    var requests: Int
    var last: String

    def __init__(out self) raises Error:
        self.fd = -1
        self.port = 0
        self.conn = -1
        self.accepts = 0
        self.requests = 0
        self.last = ""
        for _ in range(64):
            self.port = 20000 + query_id() % 40000
            try:
                self.fd = listener("127.0.0.1", self.port, 8)
                return
            except:
                continue
        raise Error("No loopback port")

    def __deinit__(deinit self):
        close_fd(self.conn)
        close_fd(self.fd)

    def url(self) -> String:
        return "http://127.0.0.1:" + String(self.port)

    def accept_pending(mut self) raises Error:
        var fd = accept_one(self.fd)
        if fd >= 0:
            close_fd(self.conn)
            self.conn = fd
            self.accepts += 1
        elif not transient():
            raise Error("accept failed")

    def read_request(mut self, deadline: Int) raises Error -> Bool:
        self.accept_pending()
        if self.conn < 0:
            return False
        var parser = RequestParser()
        var bytes = List[UInt8]()
        var buf = List[UInt8](length=1024, fill=0)
        while parser.status == NEED_INPUT:
            _ = remaining(deadline)
            var n = receive(self.conn, buf)
            if n < 0 and transient():
                if not len(bytes):
                    return False
                continue
            if n <= 0:
                close_fd(self.conn)
                self.conn = -1
                return False
            for i in range(n):
                bytes.append(buf[i])
            _ = parser.consume(Span(buf)[:n])
        check(parser.status == COMPLETE, "invalid wire request")
        try:
            self.last = String(from_utf8=bytes)
        except:
            raise Error("invalid request encoding")
        self.requests += 1
        return True

    def reply(self, wire: String, deadline: Int) raises Error:
        var sent = 0
        while sent < wire.byte_length():
            _ = remaining(deadline)
            var n = send_some(self.conn, wire, sent)
            if n < 0 and transient():
                continue
            check(n > 0, "server send failed")
            sent += n


struct Server(ExchangeDriver):
    var first: Peer
    var second: Peer
    var retries: Int

    def __init__(out self) raises Error:
        self.first = Peer()
        self.second = Peer()
        self.retries = 0

    def step(mut self, deadline: Int) raises Error:
        var ok = String("HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\npong")
        while True:
            _ = remaining(deadline)
            if self.second.read_request(deadline):
                self.second.reply(ok, deadline)
                return
            if not self.first.read_request(deadline):
                continue
            var req = self.first.last.copy()
            var reply = ok.copy()
            if req.startswith("HEAD "):
                reply = "HTTP/1.1 200 OK\r\nContent-Length: 9999\r\n\r\n"
            elif req.startswith("GET /empty "):
                reply = "HTTP/1.1 204 No Content\r\n\r\n"
            elif req.startswith("GET /cached "):
                reply = "HTTP/1.1 304 Not Modified\r\nContent-Length: 9999\r\n\r\n"
            elif req.startswith("GET /redirect "):
                reply = "HTTP/1.1 302 Found\r\nLocation: " + self.second.url() + "/next\r\nContent-Length: 0\r\n\r\n"
            elif req.startswith("GET /retry ") or req.startswith("POST "):
                self.retries += 1
                if self.retries <= 2 or req.startswith("POST "):
                    reply = "HTTP/1.1 503 Busy\r\nContent-Length: 0\r\n\r\n"
            elif req.startswith("GET /large "):
                # Withhold the tail. Draining past the cap would time out.
                reply = "HTTP/1.1 200 OK\r\nContent-Length: 100000\r\n\r\npartial"
            self.first.reply(reply, deadline)
            return


def main() raises:
    var server = Server()
    var base = server.first.url()
    var blocked = HTTPClient()
    var denied = False
    try:
        _ = blocked.execute_with(blocked.get(base + "/ping"), server)
    except err:
        denied = err.message.startswith("SW323")
    server.first.accept_pending()
    check(denied and server.first.accepts == 0, "egress gate")
    var policy = EgressPolicy.AllowInternal([CIDR(BinaryIP.ipv4(0x7F000001), 32)])
    var client = HTTPClient(egress=policy)
    var inject = RequestInterceptor("credentials")
    inject.add_header("Authorization", "Bearer secret")
    inject.add_header("cOoKiE", "session=secret")
    client.add_request_interceptor(inject)
    var require = RequestInterceptor("ordered")
    require.require_header("Authorization", "missing auth")
    client.add_request_interceptor(require)
    for _ in range(4):
        var req = client.get(base + "/ping")
        var result = client.execute_with(req, server)
        check(result.status == 200 and result.body == "pong", "ping")
        check(server.first.last.startswith("GET /ping HTTP/1.1\r\n"), "wire path")
    check(server.first.accepts == 1 and server.first.requests == 4, "keep-alive")
    var head = client.new_request("HEAD", base + "/ping")
    check(client.execute_with(head, server).body == "", "HEAD")
    var empty = client.get(base + "/empty")
    check(client.execute_with(empty, server).status == 204, "204")
    var cached = client.get(base + "/cached")
    check(client.execute_with(cached, server).status == 304, "304")
    var redirect = client.get(base + "/redirect")
    redirect.follow_redirects = True
    check(client.execute_with(redirect, server).status == 200, "redirect")
    check(server.first.accepts == 1 and "Bearer secret" in server.first.last and "session=secret" in server.first.last, "first hop")
    check(server.second.last.startswith("GET /next ") and "authorization:" not in server.second.last.lower() and "cookie:" not in server.second.last.lower(), "credential leak")
    var downgrade = False
    try:
        _ = follow_location("https://example.org", base, redirect.headers)
    except err:
        downgrade = err.message.startswith("SW320")
    check(downgrade, "downgrade")
    var retry = client.get(base + "/retry")
    check(client.execute_with(retry, server).status == 200 and server.retries == 3, "retry")
    var post = client.post(base + "/retry", "payload")
    check(client.execute_with(post, server).status == 503 and server.retries == 4 and server.first.last.endswith("payload"), "POST replay")
    var small = client.get(base + "/ping")
    small.discard_body = True
    check(client.execute_with(small, server).body == "", "small discard")
    var large = client.get(base + "/large")
    large.discard_body = True
    check(not client.execute_with(large, server).stream_complete, "bounded discard")
    check(server.first.accepts == 1, "premature close")
    var ping = client.get(base + "/ping")
    check(client.execute_with(ping, server).body == "pong" and server.first.accepts == 2, "retire")
    var abort = ResponseInterceptor("abort")
    abort.fail_at_or_above(200)
    client.add_response_interceptor(abort)
    var aborted = False
    try:
        _ = client.execute_with(ping, server)
    except err:
        aborted = err.message == "response interceptor aborted"
    client.response_interceptors.clear()
    check(aborted and client.execute_with(ping, server).status == 200 and server.first.accepts == 2, "interceptor release")
    server.retries = 0
    client.retry_policy.base_delay_ms = 2000
    retry.timeout_ms = 1000
    check(client.execute_with(retry, server).status == 503 and server.retries == 1, "backoff beyond deadline")
    client.dns.put("127.0.0.1", ["127.0.0.2"], now_ms=now_ms())
    denied = False
    var previous = server.first.requests
    try:
        _ = client.execute_with(ping, server)
    except err:
        denied = err.message.startswith("SW323")
    check(denied and previous == server.first.requests, "cached socket bypassed egress")
    client.dns.invalidate("127.0.0.1")
    client.breaker_spec = CircuitBreakerSpec(min_reqs=1, failure_rate_bps=1)
    check(client.execute_with(post, server).status == 503, "breaker failure")
    var before = server.first.requests
    var opened = False
    try:
        _ = client.execute_with(ping, server)
    except err:
        opened = err.message == "Circuit open"
    check(opened and before == server.first.requests, "breaker admission")
    print("PASS live outbound HTTP/1.1 loopback")
