"""Bounded, Linux worker with one response in flight per slot. Each slot owns its input and unsent output."""
from std.memory import Pointer
from sweet.platform.linux import (
    READ,
    WRITE,
    ADD,
    MODIFY,
    Event,
    interest,
    wait,
    close_fd,
    transient,
    receive,
    send_some,
    listener,
    accept_one,
    poll_create,
    now_ms,
)
from sweet.http.parser import RequestParser
from sweet.core.error import Error
from sweet.reactor.progress import current, WriteProgress, RETIRE, PENDING


trait Protocol:
    def consume(
        self,
        mut parser: RequestParser,
        mut buf: List[UInt8],
        start: Int,
        n: Int,
    ) raises Error -> String:
        ...


struct Client(Movable):
    var fd: Int
    var epoch: Int
    var deadline: Int
    var request: RequestParser
    var output: String
    var progress: WriteProgress
    var buf: List[UInt8]
    var start: Int
    var end: Int

    def __init__(out self, fd: Int = -1, epoch: Int = 0, deadline: Int = 0):
        self.fd = fd
        self.epoch = epoch
        self.deadline = deadline
        self.request = RequestParser()
        self.output = ""
        self.progress = WriteProgress()
        self.buf = List[UInt8](length=8192 if fd >= 0 else 0, fill=0)
        self.start = 0
        self.end = 0

    def retire(mut self):
        close_fd(self.fd)
        self = Client(-1, self.epoch)

    def step[P: Protocol](mut self, ep: Int, i: Int, handler: P, now: Int):
        # Do at most one send and one message dispatch per readiness event.
        # A buffered suffix needs no new READ event once a write completes.
        if self.output.byte_length() > 0:
            var sent = send_some(self.fd, self.output, self.progress.sent)
            var state = self.progress.advance(
                self.output.byte_length(), sent, sent < 0 and transient()
            )
            if state == PENDING:
                return
            if state == RETIRE or not self.request.persistent:
                self.retire()
                return
            self.request = RequestParser()
            self.output = ""
            self.progress = WriteProgress()
            self.deadline = now + 10000
            if self.start == self.end:
                if not interest(ep, self.fd, MODIFY, READ, i, self.epoch):
                    self.retire()
                return
        else:
            var n = receive(self.fd, self.buf)
            if n < 0 and transient():
                return
            if n <= 0:
                self.request.eof()
                self.retire()
                return
            self.start = 0
            self.end = n
        var before = self.request.consumed
        try:
            self.output = handler.consume(
                self.request, self.buf, self.start, self.end
            )
        except:
            self.retire()
            return
        self.start += self.request.consumed - before
        var writing = self.output.byte_length() > 0
        if self.output.byte_length() > 2097152 or not interest(
            ep, self.fd, MODIFY, WRITE if writing else READ, i, self.epoch
        ):
            self.retire()


def serve[
    P: Protocol
](
    host: String,
    port: Int,
    backlog: Int,
    handler: P,
    running: Pointer[Bool, MutUntrackedOrigin],
) raises Error:
    comptime SLOTS = 128
    var clients = List[Client]()
    for _ in range(SLOTS):
        clients.append(Client())
    var events = List[Event](length=32, fill=Event(0, 0, 0))
    var sock = listener(host, port, backlog)
    var ep = poll_create()
    try:
        if ep < 0 or not interest(ep, sock, ADD, READ, SLOTS, 0):
            raise Error("epoll registration failed")
        while running[]:
            var count = wait(ep, events)
            if count < 0 and not transient():
                raise Error("epoll wait failed")
            var now = now_ms()
            for j in range(count):
                var i = Int(events[j].slot)
                if i == SLOTS:
                    var fd = accept_one(sock)
                    if fd < 0:
                        if transient():
                            continue
                        raise Error("accept failed")
                    for slot in range(SLOTS):
                        if (
                            clients[slot].fd < 0
                            and clients[slot].epoch < 0xFFFFFFFF
                        ):
                            var generation = clients[slot].epoch + 1
                            if interest(ep, fd, ADD, READ, slot, generation):
                                clients[slot] = Client(
                                    fd, generation, now + 10000
                                )
                                fd = -1
                            break
                    close_fd(fd)
                elif i < SLOTS and current(
                    clients[i].fd, clients[i].epoch, Int(events[j].epoch)
                ):
                    if now >= clients[i].deadline:
                        clients[i].retire()
                    else:
                        clients[i].step(ep, i, handler, now)
            for k in range(SLOTS):
                if clients[k].fd >= 0 and now >= clients[k].deadline:
                    clients[k].retire()
    finally:
        for i in range(SLOTS):
            close_fd(clients[i].fd)
        close_fd(ep)
        close_fd(sock)
