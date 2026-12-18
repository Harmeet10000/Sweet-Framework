"""Real nonblocking TCP, including fragmented and pipelined HTTP/1.1."""
from std.testing import assert_equal, assert_true
from sweet.logging.photon import word
from sweet.platform.linux import (
    begin_connect,
    close_fd,
    connected,
    now_ms,
    receive,
    send_some,
    transient,
)
from sweet.server.live import LiveState, LoopbackDriver


def request(path: String, token: String = "") -> String:
    var text = "GET " + path + " HTTP/1.1\r\nHost: localhost\r\n"
    if token:
        text += "Authorization: Bearer " + token + "\r\n"
    return text + "\r\n"


struct Session:
    var driver: LoopbackDriver
    var state: LiveState
    var fd: Int

    def __init__(out self) raises:
        self.driver = LoopbackDriver()
        self.state = LiveState(8)
        self.fd = begin_connect("127.0.0.1", self.driver.port, False)

    def __deinit__(deinit self):
        close_fd(self.fd)

    def step(mut self, deadline: Int) raises:
        if now_ms() >= deadline:
            raise Error("loopback timeout")
        self.driver.poll_step(self.state)

    def send(mut self, text: String) raises:
        var deadline = now_ms() + 3000
        var sent = 0
        while sent < text.byte_length():
            var n = send_some(self.fd, text, sent)
            if n > 0:
                sent += n
            elif n < 0 and transient():
                self.step(deadline)
            else:
                raise Error("client send failed")

    def read(mut self, count: Int = 1) raises -> String:
        var deadline = now_ms() + 3000
        var data = List[UInt8](length=8192, fill=0)
        var wire = String()
        while True:
            self.step(deadline)
            var n = receive(self.fd, data)
            if n < 0 and transient():
                continue
            if n <= 0:
                raise Error("unexpected disconnect")
            wire += String(from_utf8=Span(data)[:n])
            var responses = wire.split("HTTP/1.1 ")
            if len(responses) == count + 1:
                var parts = responses[count].split("\r\n\r\n", maxsplit=1)
                if len(parts) == 2:
                    for line in parts[0].split("\r\n"):
                        if line.startswith("Content-Length: "):
                            if parts[1].byte_length() == Int(
                                line.split(": ")[1]
                            ):
                                return wire.copy()

    def get(
        mut self, path: String, status: String, token: String = ""
    ) raises -> String:
        self.send(request(path, token))
        var wire = self.read()
        assert_true(wire.startswith("HTTP/1.1 " + status + "\r\n"))
        return wire^


def main() raises:
    var s = Session()
    var deadline = now_ms() + 3000
    while s.driver.client.fd < 0:
        s.step(deadline)
    assert_true(connected(s.fd))
    var accepted = s.driver.client.fd
    _ = s.get("/healthz", "200 OK")
    var schema = s.get("/openapi.json", "200 OK")
    assert_true('"openapi":"3.1.0"' in schema and '"users.get"' in schema)
    _ = s.get("/users/1", "401 Unauthorized")
    var user = s.get("/users/1", "200 OK", "demo-token")
    assert_true('{"id":1,"name":"Ada"}' in user)
    s.state.revocations.revoke_subject("demo", "ada", 1, 1, 2, 3600, 2)
    _ = s.get("/users/1", "401 Unauthorized", "demo-token")
    _ = s.get("/users/999", "404 Not Found", "renewed-token")
    var bad = s.get("/users/-5", "422 Unprocessable Content", "renewed-token")
    assert_true("application/problem+json" in bad and "-5" not in bad)

    s.send(request("/readyz"))
    var prefix = String("GET /users/1 HTTP/1.1\r\nHo")
    s.send(prefix)
    deadline = now_ms() + 3000
    while (
        s.driver.client.request.consumed != prefix.byte_length()
        or s.driver.client.output
    ):
        s.step(deadline)
    s.send("st: localhost\r\n\r\n")
    s.send(request("/users/999", "renewed-token"))
    var pipeline = s.read(3)
    var messages = pipeline.split("HTTP/1.1 ")
    assert_equal(len(messages), 4)
    assert_true(messages[1].startswith("200 OK\r\n"))
    assert_true(messages[2].startswith("401 Unauthorized\r\n"))
    assert_true(messages[3].startswith("404 Not Found\r\n"))
    assert_equal(s.driver.client.fd, accepted)
    assert_equal(s.driver.client.epoch, 1)

    var total = 10
    for _ in range(16):
        s.send(request("/users/1", "renewed-token"))
        var wire = s.read()
        total += 1
        if wire.startswith("HTTP/1.1 429 Too Many Requests\r\n"):
            assert_true("\r\nRetry-After: 1\r\n" in wire)
            break
        assert_true(wire.startswith("HTTP/1.1 200 OK\r\n"))
    else:
        raise Error("burst was never rejected")

    assert_equal(s.state.recorder.write_seq.load(), UInt64(total * 2))
    s.state.logs.refresh()
    for i in range(total):
        var p = s.state.events.peek()
        assert_true(p >= 0)
        ref data = s.state.events.data
        assert_equal(word(data, p + 4, 4), UInt64(2))
        assert_equal(word(data, p + 108, 8), UInt64(i * 2))
        assert_equal(word(data, p + 116, 8), UInt64(i * 2 + 2))
        var status = word(data, p + 12, 2)
        # WideEvent v1 has no custom bytes. Each 16-byte transition ends
        # with its kind and resource, after the 8 + 144 byte frame header.
        assert_equal(word(data, p + 142, 2), UInt64(0))
        assert_equal(word(data, p + 164, 2), UInt64(1))
        assert_equal(word(data, p + 180, 2), UInt64(2))
        assert_equal(word(data, p + 182, 2), status)
        var line = s.state.logs.format_next(s.state.sites)
        assert_true('"status":"' + String(status) + '"' in line)
        assert_true(
            "token" not in line
            and "Bearer" not in line
            and "private" not in line
        )
        assert_true(s.state.events.consume())
    assert_equal(s.state.events.peek(), -1)
    assert_equal(s.state.logs.peek(), -1)
    print("live loopback HTTP passed")
