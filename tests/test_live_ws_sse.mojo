from sweet.sse.manager import SseTopicManager
from sweet.websocket.manager import WsRoomManager
from sweet.websocket.connection import WsConnection
from sweet.websocket.handshake import WsHandshakePolicy

from sweet.platform.linux import (
    listener,
    accept_one,
    begin_connect,
    transient,
    close_fd,
    now_ms,
    send_bytes,
    receive,
)
from sweet.websocket.frame import encode_masked_frame, WsOpcode
from sweet.http.parser import RequestParser, COMPLETE
from sweet.sse.event import SseEvent
from std.testing import assert_equal, assert_true, assert_false


def pair() raises -> Tuple[Int, Int]:
    for port in range(26100, 26300):
        var fd: Int
        try:
            fd = listener("127.0.0.1", port, 4)
        except:
            continue
        var client = begin_connect("127.0.0.1", port, False)
        var until = now_ms() + 2000
        while now_ms() < until:
            var server = accept_one(fd)
            if server >= 0:
                close_fd(fd)
                return client, server
            assert_true(transient())
        raise Error("accept timeout")
    raise Error("no loopback port")


def write_some(fd: Int, data: Span[UInt8, _], sent: Int) raises -> Int:
    var until = now_ms() + 2000
    while now_ms() < until:
        var n = send_bytes(fd, data, sent)
        if n > 0:
            return n
        assert_true(n < 0 and transient())
    raise Error("send timeout")


def transfer(
    client: Int, server: Int, data: Span[UInt8, _]
) raises -> List[UInt8]:
    var sent = 0
    while sent < len(data):
        sent += write_some(client, data, sent)
    return read_exact(server, sent)


def read_exact(fd: Int, count: Int) raises -> List[UInt8]:
    var result = List[UInt8]()
    var until = now_ms() + 2000
    while len(result) < count and now_ms() < until:
        var buf = List[UInt8](length=count - len(result), fill=0)
        var n = receive(fd, buf)
        if n < 0:
            assert_true(transient())
            continue
        assert_true(n > 0)
        result.extend(Span(buf)[:n])
    assert_equal(len(result), count)
    return result^


def flush_ws(server: Int, mut peer: WsConnection) raises:
    while peer.want_write():
        var n = write_some(server, Span(peer.queue[0]), peer.sent)
        peer.advance(n)
    if peer.closing:
        close_fd(server)


def check_ws(extra: String, status: Int) raises:
    var (client, server) = pair()
    var policy = WsHandshakePolicy(["https://ok"])
    var room = WsRoomManager(2)
    var i = room.join(WsConnection())
    var head = (
        String(
            "GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade:"
            " websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version:"
            " 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n"
        )
        + extra
        + "\r\n"
    )
    var buf = transfer(client, server, head.as_bytes())
    room.feed(i, buf, policy)
    flush_ws(server, room.peers[i])
    if status != 101:
        var reason = "403 Forbidden" if status == 403 else "400 Bad Request"
        var denied = (
            String("HTTP/1.1 ")
            + reason
            + "\r\nConnection: close\r\nContent-Length: 0\r\n\r\n"
        )
        assert_equal(
            String(from_utf8=read_exact(client, denied.byte_length())), denied
        )
        close_fd(client)
        return
    var expected = String(
        "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection:"
        " Upgrade\r\nSec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n\r\n"
    )
    assert_equal(
        String(from_utf8=read_exact(client, expected.byte_length())), expected
    )
    var (other, remote) = pair()
    var j = room.join(WsConnection())
    assert_equal(room.join(WsConnection()), -1)
    buf = transfer(other, remote, head.as_bytes())
    room.feed(j, buf, policy)
    flush_ws(remote, room.peers[j])
    assert_equal(
        String(from_utf8=read_exact(other, expected.byte_length())), expected
    )
    var first: List[UInt8] = [0xE2]
    var last: List[UInt8] = [0x82, 0xAC]
    var a = encode_masked_frame(WsOpcode.TEXT, Span(first), 0x12345678, False)
    a.extend(encode_masked_frame(WsOpcode.PING, "x".as_bytes(), 0xABCD1234))
    buf = transfer(client, server, Span(a))
    room.feed(i, buf, policy)
    flush_ws(server, room.peers[i])
    var pong: List[UInt8] = [0x8A, 1, 120]
    assert_equal(read_exact(client, 3), pong)
    var b = encode_masked_frame(WsOpcode.CONTINUATION, Span(last), 0x11111111)
    buf = transfer(client, server, Span(b))
    room.feed(i, buf, policy)
    flush_ws(server, room.peers[i])
    var echo: List[UInt8] = [0x81, 3, 0xE2, 0x82, 0xAC]
    assert_equal(read_exact(client, 5), echo)
    flush_ws(remote, room.peers[j])
    assert_equal(read_exact(other, 5), echo)
    var normal: List[UInt8] = [3, 232, 120]
    var goodbye = encode_masked_frame(WsOpcode.CLOSE, Span(normal), 0xABCDEF01)
    buf = transfer(other, remote, Span(goodbye))
    room.feed(j, buf, policy)
    flush_ws(remote, room.peers[j])
    var reply: List[UInt8] = [0x88, 3, 3, 232, 120]
    assert_equal(read_exact(other, 5), reply)
    assert_true(room.peers[j].closing)
    close_fd(other)
    room.leave(j)
    var huge: List[UInt8] = [0x82, 0xFF, 0, 0, 0, 0, 0, 0x98, 0x96, 0x80]
    buf = transfer(client, server, Span(huge))
    room.feed(i, buf, policy)
    assert_equal(len(buf), 0)
    assert_equal(room.peers[i].codec.buffered_payload_bytes(), 0)
    flush_ws(server, room.peers[i])
    var close: List[UInt8] = [0x88, 2, 3, 0xF1]
    assert_equal(read_exact(client, 4), close)
    var until = now_ms() + 2000
    while receive(client, close) < 0:
        assert_true(transient() and now_ms() < until)
    assert_equal(receive(client, close), 0)
    close_fd(client)


def subscribe(
    mut topic: SseTopicManager, client: Int, server: Int, extra: String
) raises -> Int:
    var request = (
        String("GET /events HTTP/1.1\r\nHost: localhost\r\n") + extra + "\r\n"
    )
    var buf = transfer(client, server, request.as_bytes())
    var parser = RequestParser()
    assert_equal(parser.consume(Span(buf)).status, COMPLETE)
    return topic.subscribe(parser.request)


def write_chunk(fd: Int, data: Span[UInt8, _], sent: Int) raises -> Int:
    return write_some(fd, data[: min(sent + 7, len(data))], sent)


def drain(
    mut topic: SseTopicManager,
    i: Int,
    server: Int,
    client: Int,
    expected: String,
) raises:
    while topic.peers[i].want_write():
        ref peer = topic.peers[i]
        var n: Int
        if len(peer.prefix):
            n = write_chunk(server, Span(peer.prefix), peer.sent)
        else:
            n = write_chunk(
                server,
                Span(topic.ring.slots[peer.leases[0].slot].payload),
                peer.sent,
            )
        topic.peers[i].advance(topic.ring, n)
    assert_false(topic.peers[i].want_write())
    assert_equal(
        String(from_utf8=read_exact(client, expected.byte_length())), expected
    )


def check_sse() raises:
    var topic = SseTopicManager(2, 3)
    var (c1, s1) = pair()
    var i = subscribe(topic, c1, s1, "")
    assert_true(topic.publish(SseEvent("one", "1", has_id=True)).ok())
    assert_true(topic.publish(SseEvent("two\rline", "2", has_id=True)).ok())
    assert_true(topic.publish(SseEvent("three", "3\x00bad", has_id=True)).ok())
    var head = String(
        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control:"
        " no-cache\r\nConnection: close\r\n\r\n"
    )
    var suffix = String("id: 2\ndata: two\ndata: line\n\ndata: three\n\n")
    drain(topic, i, s1, c1, head + "id: 1\ndata: one\n\n" + suffix)
    topic.tick(14999)
    assert_false(topic.peers[i].want_write())
    topic.tick(15000)
    drain(topic, i, s1, c1, ": keepalive\n\n")
    var (c2, s2) = pair()
    var j = subscribe(topic, c2, s2, "Last-Event-ID: 1\r\n")
    assert_equal(topic.ring.refcount_for(1), UInt32(1))
    assert_equal(topic.ring.refcount_for(2), UInt32(1))
    drain(topic, j, s2, c2, head + suffix)
    assert_true(topic.publish(SseEvent("pending")).ok())
    assert_equal(topic.ring.refcount_for(3), UInt32(2))
    topic.disconnect(i)
    close_fd(s1)
    close_fd(c1)
    assert_equal(topic.ring.refcount_for(3), UInt32(1))
    topic.disconnect(j)
    close_fd(s2)
    close_fd(c2)
    for seq in range(1, 4):
        assert_equal(topic.ring.refcount_for(UInt64(seq)), UInt32(0))


def main() raises:
    check_ws("Origin: https://bad\r\n", 403)
    check_ws("Origin: https://ok\r\nContent-Length: 4\r\n", 400)
    check_ws("Origin: https://ok\r\nTransfer-Encoding: chunked\r\n", 400)
    check_ws("Origin: https://ok\r\n", 101)
    check_sse()
    var slow = WsConnection(6, True)
    slow.enqueue([0x82, 1, 1])
    slow.advance(1)
    slow.enqueue([0x82, 1, 2])
    slow.enqueue([0x82, 1, 3])
    assert_equal(slow.pending, 5)
    assert_equal(slow.queue[0][2], UInt8(1))
    assert_equal(slow.queue[1][2], UInt8(3))
    var capped = WsConnection(2)
    capped.enqueue([0x82, 1, 1])
    assert_true(capped.closing and not capped.want_write())
    print("PASS live WebSocket and SSE loopback")
