"""Single-worker HTTP adapter and a one-connection loopback driver."""
from std.memory import Pointer
from sweet.app import (
    AppPlan,
    Auth,
    FrozenPlan,
    InMemoryUsers,
    MissingUsers,
    Lookup,
    UserId,
    UsersPort,
    problem,
)
from sweet.auth.revocation import RevocationFilter
from sweet.core.error import Error as ServerError
from sweet.http.parser import RequestParser, COMPLETE, NEED_INPUT
from sweet.http.response import HttpResponse, FAILED
from sweet.logging.photon import CoreLogRing, BoundContext, CallsiteDescriptor
from sweet.middleware.builtin.rate_limit import RateLimitTable
from sweet.observability.flight_recorder import FlightRecorder
from sweet.observability.wide_event import WideEventRing, WideEventSlot
from sweet.openapi.generator import openapi_json
from sweet.platform.linux import (
    ADD,
    READ,
    Event,
    accept_one,
    close_fd,
    interest,
    listener,
    now_ms,
    poll_create,
    transient,
    wait,
)
from sweet.reactor.epoll import Client, Protocol
from sweet.reactor.progress import current


def _users(id: UserId) -> Lookup:
    if id.value == 1:
        return InMemoryUsers.get(id)
    return MissingUsers.get(id)


struct LiveState:
    var plan: FrozenPlan
    var schema: String
    var revocations: RevocationFilter
    var limits: RateLimitTable[1]
    var burst: UInt64
    var recorder: FlightRecorder
    var events: WideEventRing
    var logs: CoreLogRing
    var sites: List[CallsiteDescriptor]

    def __init__(out self, burst: UInt64 = 32) raises:
        var provider: UsersPort = _users
        self.plan = AppPlan(provider).freeze().unwrap()
        self.schema = openapi_json(self.plan)
        self.revocations = RevocationFilter(0)
        self.limits = RateLimitTable[1]()
        self.burst = burst
        self.recorder = FlightRecorder()
        self.events = WideEventRing()
        self.logs = CoreLogRing()
        self.sites = [
            CallsiteDescriptor(["status", "fr_start_seq", "fr_end_seq"], 0)
        ]

    def dispatch(
        mut self, parser: RequestParser, now: UInt64
    ) raises -> HttpResponse:
        if parser.status != COMPLETE:
            return HttpResponse.error(parser.status, "Request rejected")
        ref req = parser.request
        if req.method == "GET" or req.method == "HEAD":
            if req.path == "/healthz" or req.path == "/readyz":
                return HttpResponse.json('{"ok":true}')
            if req.path == "/openapi.json":
                return HttpResponse.json(self.schema)
        # One shared budget for the loopback listener. Never key on a token.
        var admission = self.limits.check(
            1, now, 1_000_000_000, self.burst * 1_000_000_000
        )
        if not admission.allowed:
            var limited = problem(429, "Too Many Requests")
            limited.set_header("Retry-After", String(admission.retry_after_s))
            return limited^
        # Local example credentials map to fixed subject and issuance claims.
        var header = req.headers.get("authorization", "")
        var accepted = False
        if header == "Bearer demo-token":
            accepted = self.revocations.is_accepted("demo", "ada", 1, 1, 1)
        elif header == "Bearer renewed-token":
            accepted = self.revocations.is_accepted("demo", "ada", 1, 2, 2)
        return self.plan.dispatch(
            req.method, req.path, Auth(accepted), self.plan.users
        )

    def respond(mut self, mut parser: RequestParser) raises -> String:
        var now = UInt64(now_ms()) * 1_000_000
        var start = self.recorder.write_seq.load()
        self.recorder.record(1, 0, 0)
        var response: HttpResponse
        try:
            response = self.dispatch(parser, now)
        except:
            response = HttpResponse.error(500, "Internal Server Error")
        var wire = response.to_bytes(
            parser.request.method == "HEAD", parser.persistent
        )
        if wire == FAILED:
            parser.persistent = False
            response.status = 500
        var elapsed = UInt64(now_ms()) * 1_000_000 - now
        self.recorder.record(
            2, UInt16(response.status), UInt32(min(elapsed, UInt64(UInt32.MAX)))
        )
        var end = self.recorder.write_seq.load()
        var slot = WideEventSlot()
        _ = slot.lease()
        slot.header.http_status = UInt16(response.status)
        slot.header.start_ns_mono = now
        slot.header.total_duration_us = elapsed // 1000
        slot.header.bytes_in = UInt64(parser.consumed)
        slot.header.bytes_out = UInt64(wire.byte_length())
        slot.header.fr_start_seq = start
        slot.header.fr_end_seq = end
        _ = self.events.push(slot, self.recorder.causal_slice(start, end))
        var frame = self.sites[0].encode(
            0,
            now,
            BoundContext(),
            [String(response.status), String(start), String(end)],
        )
        _ = self.logs.push(frame, 2)
        return wire^


@fieldwise_init
struct LiveHttpProtocol[o: MutOrigin](Protocol):
    var state: Pointer[LiveState, Self.o]

    def consume(
        self,
        mut parser: RequestParser,
        mut buf: List[UInt8],
        start: Int,
        n: Int,
    ) raises ServerError -> String:
        if parser.consume(Span(buf)[start:n]).status == NEED_INPUT:
            return ""
        try:
            return self.state[].respond(parser)
        except:
            raise ServerError("live response failed")


struct LoopbackDriver:
    """One active connection. Bind directly so no probe/rebind race is possible.
    """

    var sock: Int
    var port: Int
    var ep: Int
    var client: Client
    var events: List[Event]

    def __init__(out self) raises:
        var sock = -1
        var port = 49152 + now_ms() % 16000
        for offset in range(256):
            try:
                sock = listener("127.0.0.1", port + offset, 8)
                port += offset
                break
            except:
                continue
        if sock < 0:
            raise Error("no loopback port available")
        var ep = poll_create()
        if ep < 0 or not interest(ep, sock, ADD, READ, 1, 0):
            close_fd(ep)
            close_fd(sock)
            raise Error("listener registration failed")
        self.sock = sock
        self.port = port
        self.ep = ep
        self.client = Client()
        self.events = List[Event](length=2, fill=Event(0, 0, 0))

    def __deinit__(deinit self):
        close_fd(self.client.fd)
        close_fd(self.ep)
        close_fd(self.sock)

    def poll_step(mut self, mut state: LiveState) raises:
        var count = wait(self.ep, self.events, 1)
        if count < 0 and not transient():
            raise Error("epoll wait failed")
        var now = now_ms()
        if self.client.fd >= 0 and now >= self.client.deadline:
            self.client.retire()
        for j in range(count):
            if self.events[j].slot == 1:
                var fd = accept_one(self.sock)
                if fd < 0:
                    if transient():
                        continue
                    raise Error("accept failed")
                var epoch = self.client.epoch + 1
                if self.client.fd >= 0 or not interest(
                    self.ep, fd, ADD, READ, 0, epoch
                ):
                    close_fd(fd)
                    raise Error("cannot register loopback client")
                self.client = Client(fd, epoch, now + 10000)
            elif current(
                self.client.fd, self.client.epoch, Int(self.events[j].epoch)
            ):
                self.client.step(
                    self.ep, 0, LiveHttpProtocol(Pointer(to=state)), now
                )
