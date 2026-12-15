"""Linux x86-64 socket and level-triggered readiness ABI."""
from std.ffi import external_call
from std.memory import Pointer
from sweet.core.error import Error

comptime READ = 1
comptime WRITE = 4
comptime ADD = 1
comptime MODIFY = 3
comptime FLAGS = 0x80800  # NONBLOCK | CLOEXEC


def close_fd(fd: Int):
    if fd >= 0:
        _ = external_call["close", Int32](Int32(fd))


def transient() -> Bool:
    var err = external_call[
        "__errno_location", Pointer[Int32, MutUntrackedOrigin]
    ]()[]
    return err == 4 or err == 11


def ipv4(host: String) -> Int:
    if host == "localhost":
        return 0x0100007F
    var value = 0
    var shift = 0
    var part = 0
    var digits = 0
    for byte in host.as_bytes():
        if byte == 46 and digits and shift < 24:
            value |= part << shift
            shift += 8
            digits = 0
            part = 0
        elif 48 <= Int(byte) <= 57 and digits < 3:
            if digits and part == 0:
                return -1
            part = part * 10 + Int(byte) - 48
            if part > 255:
                return -1
            digits += 1
        else:
            return -1
    if digits == 0 or shift != 24:
        return -1
    return value | (part << shift)


@fieldwise_init
struct Address(Copyable):
    var family: UInt16
    var port: UInt16
    var ip: UInt32
    var pad: UInt64


def address(host: String, port: Int) raises Error -> Address:
    var ip = ipv4(host)
    if ip < 0 or port < 0 or port > 65535:
        raise Error("expected IPv4 address and 16-bit port")
    return Address(2, UInt16((port >> 8) | ((port & 255) << 8)), UInt32(ip), 0)


def send_udp_payload(host: String, port: Int, payload: String) raises Error:
    var addr = address(host, port)
    var fd = external_call["socket", Int32](
        Int32(2), Int32(2 | FLAGS), Int32(0)
    )
    if fd < 0:
        raise Error("UDP socket failed")
    var n = external_call["sendto", Int](
        fd,
        payload.unsafe_ptr(),
        payload.byte_length(),
        Int32(0),
        Pointer(to=addr),
        UInt32(16),
    )
    close_fd(Int(fd))
    if n != payload.byte_length():
        raise Error("UDP send failed")


def listener(host: String, port: Int, backlog: Int) raises Error -> Int:
    var addr = address(host, port)
    var fd = external_call["socket", Int32](
        Int32(2), Int32(1 | FLAGS), Int32(0)
    )
    if fd < 0:
        raise Error("socket failed")
    if (
        external_call["bind", Int32](fd, Pointer(to=addr), UInt32(16)) < 0
        or external_call["listen", Int32](fd, Int32(backlog)) < 0
    ):
        close_fd(Int(fd))
        raise Error("bind or listen failed")
    return Int(fd)


def accept_one(fd: Int) -> Int:
    return Int(
        external_call["accept4", Int32](Int32(fd), Int(0), Int(0), Int32(FLAGS))
    )


def _set_einval() -> Int:
    external_call[
        "__errno_location", Pointer[Int32, MutUntrackedOrigin]
    ]()[] = Int32(22)
    return -1


def receive(fd: Int, mut buf: List[UInt8]) -> Int:
    if len(buf) <= 0:
        return _set_einval()
    return external_call["recv", Int](
        Int32(fd), buf.unsafe_ptr(), len(buf), Int32(0)
    )


def send_some(fd: Int, text: String, sent: Int) -> Int:
    var total = text.byte_length()
    if sent < 0 or sent > total:
        return _set_einval()
    if sent == total:
        return 0
    return external_call["send", Int](
        Int32(fd),
        text.unsafe_ptr().unsafe_offset(sent),
        total - sent,
        Int32(0x4000),
    )


# Linux x86-64 epoll_event is packed. Two 32-bit fields avoid alignment padding.
@fieldwise_init
struct Event(Copyable):
    var flags: UInt32
    var slot: UInt32
    var epoch: UInt32


def poll_create() -> Int:
    return Int(external_call["epoll_create1", Int32](Int32(0x80000)))


def interest(
    ep: Int, fd: Int, op: Int, flags: Int, slot: Int, epoch: Int
) -> Bool:
    var ev = Event(UInt32(flags), UInt32(slot), UInt32(epoch))
    return (
        external_call["epoll_ctl", Int32](
            Int32(ep), Int32(op), Int32(fd), Pointer(to=ev)
        )
        == 0
    )


def wait(ep: Int, mut events: List[Event], timeout_ms: Int = 100) -> Int:
    return Int(
        external_call["epoll_wait", Int32](
            Int32(ep),
            events.unsafe_ptr(),
            Int32(len(events)),
            Int32(timeout_ms),
        )
    )


@fieldwise_init
struct Timespec(Copyable):
    var sec: Int
    var ns: Int


def now_ms() raises Error -> Int:
    var t = Timespec(0, 0)
    if external_call["clock_gettime", Int32](Int32(1), Pointer(to=t)) != 0:
        raise Error("monotonic clock unavailable")
    return t.sec * 1000 + t.ns // 1000000


def begin_connect(host: String, port: Int, datagram: Bool) raises Error -> Int:
    var addr = address(host, port)
    var fd = external_call["socket", Int32](
        Int32(2), Int32((2 if datagram else 1) | FLAGS), Int32(0)
    )
    if fd < 0:
        raise Error("socket failed")
    if external_call["connect", Int32](fd, Pointer(to=addr), UInt32(16)) < 0:
        var err = external_call[
            "__errno_location", Pointer[Int32, MutUntrackedOrigin]
        ]()[]
        if err != 115:  # EINPROGRESS
            close_fd(Int(fd))
            raise Error("connect failed")
    return Int(fd)


def connected(fd: Int) -> Bool:
    var code = Int32(-1)
    var length = UInt32(4)
    return (
        external_call["getsockopt", Int32](
            Int32(fd), Int32(1), Int32(4), Pointer(to=code), Pointer(to=length)
        )
        == 0
        and code == 0
        and length == 4
    )


def send_bytes(fd: Int, data: Span[UInt8, _], sent: Int) -> Int:
    var total = len(data)
    if sent < 0 or sent > total:
        return _set_einval()
    if sent == total:
        return 0
    return external_call["send", Int](
        Int32(fd),
        data.unsafe_ptr().unsafe_offset(sent),
        total - sent,
        Int32(0x4000),
    )


def query_id() raises Error -> Int:
    var value = UInt16(0)
    if (
        external_call["getrandom", Int](Pointer(to=value), Int(2), UInt32(1))
        != 2
    ):
        raise Error("No entropy available")
    return Int(value)
