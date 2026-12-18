"""Standalone synchronous driver for deadline-bound nonblocking exchanges.

Use outside the server event loop. One owner closes both descriptors on all exits.
"""
from sweet.core.error import Error
from sweet.platform.linux import (
    READ,
    WRITE,
    ADD,
    MODIFY,
    Event,
    begin_connect,
    connected,
    close_fd,
    interest,
    now_ms,
    poll_create,
    receive,
    send_bytes,
    transient,
    wait,
)


def remaining(deadline: Int) raises Error -> Int:
    var ms = deadline - now_ms()
    if ms <= 0:
        raise Error("Transport deadline exceeded")
    return min(ms, 2147483647)


struct Channel(Movable):
    var fd: Int
    var ep: Int
    var flags: Int
    var events: List[Event]
    var datagram: Bool

    def __init__(
        out self, host: String, port: Int, deadline: Int, datagram: Bool = False
    ) raises Error:
        _ = remaining(deadline)
        self.fd = begin_connect(host, port, datagram)
        self.ep = poll_create()
        self.flags = 0
        self.events = List[Event](length=1, fill=Event(0, 0, 0))
        self.datagram = datagram
        if self.ep < 0:
            raise Error("epoll unavailable")
        self.ready(WRITE, deadline)
        if not connected(self.fd):
            raise Error("Connection refused")

    def __deinit__(deinit self):
        close_fd(self.fd)
        close_fd(self.ep)

    def ready(mut self, flags: Int, deadline: Int) raises Error:
        if self.flags != flags:
            if not interest(
                self.ep,
                self.fd,
                ADD if self.flags == 0 else MODIFY,
                flags,
                0,
                1,
            ):
                raise Error("Cannot register outbound socket")
            self.flags = flags
        while True:
            var count = wait(self.ep, self.events, remaining(deadline))
            if count > 0:
                return
            if count < 0 and not transient():
                raise Error("Outbound wait failed")

    def write(mut self, data: Span[UInt8, _], deadline: Int) raises Error:
        var sent = 0
        while sent < len(data):
            _ = remaining(deadline)
            var n = send_bytes(self.fd, data, sent)
            if n < 0 and transient():
                self.ready(WRITE, deadline)
            elif n <= 0 or (self.datagram and n != len(data)):
                raise Error("Incomplete send")
            else:
                sent += n

    def read(
        mut self, mut data: List[UInt8], deadline: Int
    ) raises Error -> Int:
        while True:
            _ = remaining(deadline)
            var n = receive(self.fd, data)
            if n >= 0:
                return n
            if not transient():
                raise Error("Receive failed")
            self.ready(READ, deadline)

    def exact(mut self, size: Int, deadline: Int) raises Error -> List[UInt8]:
        if size < 0 or size > 1048576 or self.datagram:
            raise Error("Invalid frame length or transport")
        var data = List[UInt8](capacity=size)
        while len(data) < size:
            var chunk = List[UInt8](length=min(8192, size - len(data)), fill=0)
            var n = self.read(chunk, deadline)
            if n == 0:
                raise Error("Unexpected end of frame")
            for i in range(n):
                data.append(chunk[i])
        return data^


trait ExchangeDriver:
    """Cooperative peer work after a request has reached the kernel."""
    def step(mut self, deadline: Int) raises Error:
        ...


@fieldwise_init
struct Standalone(ExchangeDriver):
    def step(mut self, deadline: Int) raises Error:
        pass


def delay_until(wake: Int) raises Error:
    var ep = poll_create()
    if ep < 0:
        raise Error("Retry timer unavailable")
    var events = List[Event](length=1, fill=Event(0, 0, 0))
    try:
        while True:
            var left = wake - now_ms()
            if left <= 0:
                break
            if wait(ep, events, left) < 0 and not transient():
                raise Error("Retry wait failed")
    finally:
        close_fd(ep)
