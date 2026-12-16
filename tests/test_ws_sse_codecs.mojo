from std.testing import assert_equal, assert_false, assert_true
from std.collections import Dict, List, Span
from sweet.websocket.frame import (
    WsCodecConfig,
    WsCloseCode,
    WsEvent,
    WsFrameCodec,
    WsOpcode,
    WS_EVENT_CLOSE,
    WS_EVENT_ERROR,
    WS_EVENT_MESSAGE,
    WS_EVENT_PING,
    encode_masked_frame,
    encode_server_frame,
)
from sweet.websocket.handshake import (
    WsHandshakeDecision,
    WsHandshakePolicy,
    compute_websocket_accept,
    normalize_origin,
    validate_h1_upgrade,
)
from sweet.sse.event import (
    REPLAY_BACKPRESSURE,
    REPLAY_OK,
    REPLAY_TOO_LARGE,
    ReplayRing,
    SseEncoder,
    SseEvent,
)


def as_string(data: List[UInt8]) -> String:
    try:
        return String(from_utf8=data)
    except:
        return ""


def copy_event(e: WsEvent) -> WsEvent:
    return WsEvent(e.kind, e.opcode, List[UInt8](e.payload), e.close_code)


def feed_chunks(mut codec: WsFrameCodec, frame: List[UInt8], chunk: Int) -> List[WsEvent]:
    var all = List[WsEvent]()
    var pos = 0
    while pos < len(frame):
        var end = min(pos + chunk, len(frame))
        var evs = codec.feed(Span(frame)[pos:end])
        for i in range(len(evs)):
            all.append(copy_event(evs[i]))
        pos = end
    return all^


def expect_error(frame: List[UInt8], code: UInt16, chunk: Int = 1) raises:
    var codec = WsFrameCodec()
    var evs = feed_chunks(codec, frame, chunk)
    assert_true(len(evs) >= 1)
    var last = copy_event(evs[len(evs) - 1])
    assert_equal(last.kind, WS_EVENT_ERROR)
    assert_equal(last.close_code, code)
    assert_true(codec.is_rejected())


def valid_h1_headers() -> Dict[String, String]:
    var headers = Dict[String, String]()
    headers["host"] = "example.com"
    headers["upgrade"] = "websocket"
    headers["connection"] = "keep-alive, Upgrade"
    headers["sec-websocket-version"] = "13"
    headers["sec-websocket-key"] = "dGhlIHNhbXBsZSBub25jZQ=="
    headers["origin"] = "https://example.com"
    return headers^


def expect_origin_status(origin: String, allowed: List[String], status: Int) raises:
    var headers = valid_h1_headers()
    headers["origin"] = origin
    var decision = validate_h1_upgrade(
        "GET", headers, WsHandshakePolicy(allowed)
    )
    assert_equal(decision.status, status)


def test_frame_prebuffer_1009() raises:
    var hdr = List[UInt8]()
    hdr.append(UInt8(0x82))
    hdr.append(UInt8(0xFF))
    var huge: UInt64 = UInt64(1) << UInt64(60)
    for shift in range(7, -1, -1):
        hdr.append(UInt8((huge >> UInt64(shift * 8)) & UInt64(0xFF)))
    assert_equal(len(hdr), 10)
    var codec = WsFrameCodec()
    var evs = codec.feed(Span(hdr))
    assert_equal(len(evs), 1)
    assert_equal(evs[0].kind, WS_EVENT_ERROR)
    assert_equal(evs[0].close_code, WsCloseCode.MESSAGE_TOO_BIG)
    assert_equal(evs[0].close_code, UInt16(1009))
    assert_true(codec.is_rejected())
    assert_equal(codec.buffered_payload_bytes(), 0)
    var tail = List[UInt8](length=4, fill=0)
    assert_equal(len(codec.feed(Span(tail))), 0)

    var small_cfg = WsCodecConfig(max_frame_bytes=16, max_message_bytes=64)
    var small = WsFrameCodec(small_cfg)
    var over = List[UInt8]()
    over.append(UInt8(0x82))
    over.append(UInt8(0x80 | 17))
    var small_evs = small.feed(Span(over))
    assert_equal(small_evs[0].kind, WS_EVENT_ERROR)
    assert_equal(small_evs[0].close_code, WsCloseCode.MESSAGE_TOO_BIG)

    var msg = WsFrameCodec(WsCodecConfig(max_frame_bytes=64, max_message_bytes=10))
    var six = List[UInt8](length=6, fill=65)
    var first = encode_masked_frame(WsOpcode.TEXT, Span(six), 7, False)
    assert_equal(len(msg.feed(Span(first))), 0)
    var five = List[UInt8](length=5, fill=66)
    var second = encode_masked_frame(WsOpcode.CONTINUATION, Span(five), 8, True)
    var msg_evs = msg.feed(Span(second))
    assert_equal(msg_evs[0].kind, WS_EVENT_ERROR)
    assert_equal(msg_evs[0].close_code, WsCloseCode.MESSAGE_TOO_BIG)
    assert_equal(msg.buffered_payload_bytes(), 6)


def test_frame_protocol_1002() raises:
    var hi = List[UInt8]()
    hi.append(72)
    hi.append(105)
    var unmasked = encode_server_frame(WsOpcode.TEXT, Span(hi))
    expect_error(unmasked, WsCloseCode.PROTOCOL_ERROR, 1)

    var client_codec = WsFrameCodec(WsCodecConfig(is_server=False))
    var masked = encode_masked_frame(WsOpcode.TEXT, Span(hi), 5)
    var masked_evs = client_codec.feed(Span(masked))
    assert_equal(masked_evs[0].kind, WS_EVENT_ERROR)
    assert_equal(masked_evs[0].close_code, WsCloseCode.PROTOCOL_ERROR)

    var rsvs: List[UInt8] = [UInt8(0x40), UInt8(0x20), UInt8(0x10)]
    for rsv in rsvs:
        var codec = WsFrameCodec()
        var raw = List[UInt8]()
        raw.append(UInt8(0x80) | rsv | WsOpcode.TEXT)
        raw.append(UInt8(0x80))
        var evs = codec.feed(Span(raw))
        assert_equal(evs[0].kind, WS_EVENT_ERROR)
        assert_equal(evs[0].close_code, WsCloseCode.PROTOCOL_ERROR)

    var frag_ctrl = List[UInt8]()
    frag_ctrl.append(WsOpcode.PING)
    expect_error(frag_ctrl, WsCloseCode.PROTOCOL_ERROR, 1)

    for len7 in [UInt8(126), UInt8(127)]:
        var raw = List[UInt8]()
        raw.append(UInt8(0x80) | WsOpcode.PING)
        raw.append(UInt8(0x80) | len7)
        expect_error(raw, WsCloseCode.PROTOCOL_ERROR, 1)

    var nc16 = List[UInt8]()
    nc16.append(UInt8(0x80) | WsOpcode.TEXT)
    nc16.append(UInt8(0x80) | UInt8(126))
    nc16.append(UInt8(0))
    nc16.append(UInt8(100))
    expect_error(nc16, WsCloseCode.PROTOCOL_ERROR, 1)

    var nc64 = List[UInt8]()
    nc64.append(UInt8(0x80) | WsOpcode.TEXT)
    nc64.append(UInt8(0x80) | UInt8(127))
    var val100: UInt64 = 100
    for shift in range(7, -1, -1):
        nc64.append(UInt8((val100 >> UInt64(shift * 8)) & UInt64(0xFF)))
    expect_error(nc64, WsCloseCode.PROTOCOL_ERROR, 1)

    var msb64 = List[UInt8]()
    msb64.append(UInt8(0x80) | WsOpcode.TEXT)
    msb64.append(UInt8(0x80) | UInt8(127))
    msb64.append(UInt8(0x80))
    for _ in range(7):
        msb64.append(UInt8(0))
    expect_error(msb64, WsCloseCode.PROTOCOL_ERROR, 1)

    var reserved_ops: List[UInt8] = [
        UInt8(3), UInt8(4), UInt8(5), UInt8(6), UInt8(7),
        UInt8(11), UInt8(12), UInt8(13), UInt8(14), UInt8(15),
    ]
    for op in reserved_ops:
        var raw = List[UInt8]()
        raw.append(UInt8(0x80) | op)
        expect_error(raw, WsCloseCode.PROTOCOL_ERROR, 1)

    var cont_only = List[UInt8]()
    cont_only.append(UInt8(0x80) | WsOpcode.CONTINUATION)
    expect_error(cont_only, WsCloseCode.PROTOCOL_ERROR, 1)

    var c = WsFrameCodec()
    var part = encode_masked_frame(WsOpcode.TEXT, Span(hi), 9, False)
    assert_equal(len(c.feed(Span(part))), 0)
    var new_data = encode_masked_frame(WsOpcode.TEXT, Span(hi), 10, True)
    var new_evs = c.feed(Span(new_data))
    assert_equal(new_evs[0].kind, WS_EVENT_ERROR)
    assert_equal(new_evs[0].close_code, WsCloseCode.PROTOCOL_ERROR)

    var one_byte = List[UInt8]()
    one_byte.append(UInt8(7))
    var close_len1 = encode_masked_frame(WsOpcode.CLOSE, Span(one_byte), 11)
    expect_error(close_len1, WsCloseCode.PROTOCOL_ERROR, 1)

    var bad_code = List[UInt8]()
    bad_code.append(UInt8(1005 >> 8))
    bad_code.append(UInt8(1005 & 0xFF))
    var close_1005 = encode_masked_frame(WsOpcode.CLOSE, Span(bad_code), 12)
    expect_error(close_1005, WsCloseCode.PROTOCOL_ERROR, 1)

    var bad_reason = List[UInt8]()
    bad_reason.append(UInt8(1000 >> 8))
    bad_reason.append(UInt8(1000 & 0xFF))
    bad_reason.append(UInt8(0xC0))
    bad_reason.append(UInt8(0x80))
    var close_bad_utf8 = encode_masked_frame(WsOpcode.CLOSE, Span(bad_reason), 13)
    expect_error(close_bad_utf8, WsCloseCode.INVALID_PAYLOAD, 1)

    var good_close = List[UInt8]()
    good_close.append(UInt8(1000 >> 8))
    good_close.append(UInt8(1000 & 0xFF))
    good_close.extend("bye".as_bytes())
    var cc = WsFrameCodec()
    var good_frame = encode_masked_frame(WsOpcode.CLOSE, Span(good_close), 14)
    var good_evs = feed_chunks(cc, good_frame, 1)
    assert_equal(len(good_evs), 1)
    assert_equal(good_evs[0].kind, WS_EVENT_CLOSE)
    assert_equal(good_evs[0].close_code, WsCloseCode.NORMAL)
    assert_equal(as_string(good_evs[0].payload), String("bye"))


def expect_utf8_error(payload: List[UInt8], mask: UInt32) raises:
    var f = encode_masked_frame(WsOpcode.TEXT, Span(payload), mask)
    expect_error(f, WsCloseCode.INVALID_PAYLOAD, 1)


def test_frame_utf8_unmask_chunk_invariance() raises:
    var raw = List[UInt8]()
    raw.extend("Hello ".as_bytes())
    raw.extend([UInt8(0xE4), UInt8(0xB8), UInt8(0x96)])
    raw.extend([UInt8(0xE7), UInt8(0x95), UInt8(0x8C)])
    raw.extend([UInt8(0xF0), UInt8(0x9F), UInt8(0x98), UInt8(0x80)])
    var frame = encode_masked_frame(WsOpcode.TEXT, Span(raw), 0xA1B2C3D4)
    var whole_codec = WsFrameCodec()
    var whole_evs = whole_codec.feed(Span(frame))
    assert_equal(len(whole_evs), 1)
    assert_equal(whole_evs[0].kind, WS_EVENT_MESSAGE)
    assert_equal(whole_evs[0].opcode, WsOpcode.TEXT)
    assert_equal(len(whole_evs[0].payload), len(raw))
    for i in range(len(raw)):
        assert_equal(whole_evs[0].payload[i], raw[i])

    for chunk in [1, 2, 3, 5, 7, 11]:
        var c = WsFrameCodec()
        var evs = feed_chunks(c, frame, chunk)
        assert_equal(len(evs), 1)
        assert_equal(evs[0].kind, WS_EVENT_MESSAGE)
        assert_equal(len(evs[0].payload), len(raw))
        for i in range(len(raw)):
            assert_equal(evs[0].payload[i], raw[i])

    var overlong2: List[UInt8] = [UInt8(0xC0), UInt8(0x80)]
    expect_utf8_error(overlong2, 0x55AA55AA)
    var overlong3: List[UInt8] = [UInt8(0xE0), UInt8(0x80), UInt8(0x80)]
    expect_utf8_error(overlong3, 0x55AA5501)
    var surrogate: List[UInt8] = [UInt8(0xED), UInt8(0xA0), UInt8(0x80)]
    expect_utf8_error(surrogate, 0x55AA5502)
    var too_high: List[UInt8] = [UInt8(0xF4), UInt8(0x90), UInt8(0x80), UInt8(0x80)]
    expect_utf8_error(too_high, 0x55AA5503)
    var lone_cont: List[UInt8] = [UInt8(0x80)]
    expect_utf8_error(lone_cont, 0x55AA5504)
    var truncated: List[UInt8] = [UInt8(0xE2), UInt8(0x82)]
    expect_utf8_error(truncated, 0x55AA5505)
    var invalid_ff: List[UInt8] = [UInt8(0xFF)]
    expect_utf8_error(invalid_ff, 0x55AA5506)

    var c = WsFrameCodec()
    var frag1 = List[UInt8]([UInt8(65), UInt8(0xC3)])
    var f1 = encode_masked_frame(WsOpcode.TEXT, Span(frag1), 21, False)
    assert_equal(len(c.feed(Span(f1))), 0)
    var ping_payload = List[UInt8]()
    ping_payload.append(UInt8(112))
    var f2 = encode_masked_frame(WsOpcode.PING, Span(ping_payload), 22, True)
    var ping_evs = c.feed(Span(f2))
    assert_equal(len(ping_evs), 1)
    assert_equal(ping_evs[0].kind, WS_EVENT_PING)
    assert_equal(as_string(ping_evs[0].payload), String("p"))
    var frag2 = List[UInt8]([UInt8(0xA9), UInt8(90)])
    var f3 = encode_masked_frame(WsOpcode.CONTINUATION, Span(frag2), 23, True)
    var split_evs = feed_chunks(c, f3, 1)
    assert_equal(len(split_evs), 1)
    assert_equal(split_evs[0].kind, WS_EVENT_MESSAGE)
    assert_equal(len(split_evs[0].payload), 4)
    assert_equal(split_evs[0].payload[0], UInt8(65))
    assert_equal(split_evs[0].payload[1], UInt8(0xC3))
    assert_equal(split_evs[0].payload[2], UInt8(0xA9))
    assert_equal(split_evs[0].payload[3], UInt8(90))

    var client = WsFrameCodec(WsCodecConfig(is_server=False))
    var server_frame = encode_server_frame(WsOpcode.TEXT, Span(raw))
    var cevs = feed_chunks(client, server_frame, 1)
    assert_equal(len(cevs), 1)
    assert_equal(cevs[0].kind, WS_EVENT_MESSAGE)
    assert_equal(len(cevs[0].payload), len(raw))


def test_handshake_accept_and_guard() raises:
    var accept = compute_websocket_accept(String("dGhlIHNhbXBsZSBub25jZQ=="))
    assert_equal(accept, String("s3pPLMBiTxaQ9kYGzzhZRbK+xOo="))
    assert_equal(accept.byte_length(), 28)
    assert_equal(normalize_origin(String("HTTPS://EXAMPLE.COM:443")), String("https://example.com"))
    assert_equal(normalize_origin(String("http://example.com:80")), String("http://example.com"))

    var allowed: List[String] = [String("https://example.com")]
    var headers = valid_h1_headers()
    var ok = validate_h1_upgrade("GET", headers, WsHandshakePolicy(allowed))
    assert_equal(ok.status, 101)
    assert_true(ok.accepted())
    assert_equal(ok.accept, accept)

    var smuggle = valid_h1_headers()
    smuggle["content-length"] = "1"
    var denied = validate_h1_upgrade("GET", smuggle, WsHandshakePolicy(allowed))
    assert_equal(denied.status, 400)
    assert_equal(denied.reason, String("upgrade_body_smuggling"))

    var zero_cl = valid_h1_headers()
    zero_cl["content-length"] = "0"
    assert_equal(
        validate_h1_upgrade("GET", zero_cl, WsHandshakePolicy(allowed)).status,
        101,
    )

    var dup_cl = valid_h1_headers()
    dup_cl["content-length"] = "0"
    dup_cl["Content-Length"] = "5"
    var dup_decision = validate_h1_upgrade(
        "GET", dup_cl, WsHandshakePolicy(allowed)
    )
    assert_equal(dup_decision.status, 400)
    assert_equal(dup_decision.reason, String("upgrade_body_smuggling"))

    var te = valid_h1_headers()
    te["transfer-encoding"] = "chunked"
    var te_decision = validate_h1_upgrade("GET", te, WsHandshakePolicy(allowed))
    assert_equal(te_decision.status, 400)
    assert_equal(te_decision.reason, String("upgrade_body_smuggling"))

    expect_origin_status(String("https://example.com"), allowed, 101)
    expect_origin_status(String("https://example.com:443"), allowed, 101)
    expect_origin_status(String("https://example.com.evil.com"), allowed, 403)
    expect_origin_status(String("https://evil-example.com"), allowed, 403)
    expect_origin_status(String("http://example.com"), allowed, 403)
    expect_origin_status(String("null"), allowed, 403)

    var null_allowed: List[String] = [String("null")]
    expect_origin_status(String("null"), null_allowed, 403)

    var missing = valid_h1_headers()
    _ = missing.pop("origin")
    assert_equal(
        validate_h1_upgrade("GET", missing, WsHandshakePolicy(allowed)).status,
        403,
    )
    var missing_policy = WsHandshakePolicy(allowed, True, False)
    assert_equal(
        validate_h1_upgrade("GET", missing, missing_policy).status, 101
    )

    var wildcard_policy = WsHandshakePolicy(List[String](), False, True)
    var wildcard_headers = valid_h1_headers()
    wildcard_headers["origin"] = "https://anything.example"
    assert_equal(
        validate_h1_upgrade("GET", wildcard_headers, wildcard_policy).status,
        101,
    )
    wildcard_headers["origin"] = "null"
    assert_equal(
        validate_h1_upgrade("GET", wildcard_headers, wildcard_policy).status,
        403,
    )

    var post = validate_h1_upgrade("POST", headers, WsHandshakePolicy(allowed))
    assert_equal(post.status, 400)


def test_sse_encoder_lines_and_injection() raises:
    var multiline = SseEvent(data=String("a\nb\r\nc\rd"))
    var out = SseEncoder.encode(multiline)
    assert_equal(
        as_string(out),
        String("data: a\ndata: b\ndata: c\ndata: d\n\n"),
    )

    var injected_data = SseEvent(
        data=String("ok\revent: admin\nid: forged\r\nretry: 1")
    )
    var injected_out = as_string(SseEncoder.encode(injected_data))
    assert_equal(
        injected_out,
        String("data: ok\ndata: event: admin\ndata: id: forged\ndata: retry: 1\n\n"),
    )
    for line in injected_out.split("\n"):
        if line.byte_length() > 0:
            assert_true(line.startswith("data: "))

    var injected_event = SseEvent(
        data=String("body"),
        event=String("tick\r\nevent: forged\rid: hacked"),
        has_event=True,
    )
    var event_out = as_string(SseEncoder.encode(injected_event))
    assert_equal(
        event_out,
        String("event: tickevent: forgedid: hacked\ndata: body\n\n"),
    )

    var empty_data = SseEvent()
    assert_equal(as_string(SseEncoder.encode(empty_data)), String("data:\n\n"))

    var full = SseEvent(
        data=String("line1\nline2"),
        id=String("42"),
        event=String("message"),
        retry_ms=1500,
        has_id=True,
        has_event=True,
        has_retry=True,
    )
    assert_equal(
        as_string(SseEncoder.encode(full)),
        String("id: 42\nevent: message\ndata: line1\ndata: line2\nretry: 1500\n\n"),
    )

    var comment = SseEvent(data=String("keep-alive"), is_comment=True)
    assert_equal(as_string(SseEncoder.encode(comment)), String(": keep-alive\n\n"))
    var evil_comment = SseEvent(data=String("x\revent: admin\n"), is_comment=True)
    assert_equal(
        as_string(SseEncoder.encode(evil_comment)),
        String(": x\n: event: admin\n: \n\n"),
    )


def test_sse_id_nul_and_cap() raises:
    var nul = String(chr(0))
    var nul_id = String("a") + nul + String("b")
    var ev = SseEvent(data=String("payload"), id=nul_id, has_id=True)
    var encoded = as_string(SseEncoder.encode(ev))
    assert_equal(encoded, String("data: payload\n\n"))
    assert_false("id:" in encoded)
    var effective = SseEncoder.effective_id(nul_id, True)
    assert_false(effective.present)

    var ring = ReplayRing(4, 4096)
    var res = ring.push(ev)
    assert_true(res.ok())
    var snap = ring.snapshot()
    assert_equal(len(snap), 1)
    assert_false(snap[0].has_id)
    assert_equal(snap[0].id, String())
    assert_false(ring.replay_after(String("ab")).found)
    assert_false(ring.replay_after(String("a")).found)
    assert_false(ring.replay_after(String("a") + nul + String("b")).found)

    var id128 = String("x") * 128
    var ev128 = SseEvent(data=String("d"), id=id128, has_id=True)
    var enc128 = as_string(SseEncoder.encode(ev128))
    assert_true(enc128.startswith("id: "))
    assert_true(SseEncoder.effective_id(id128, True).present)

    var id129 = String("x") * 129
    var ev129 = SseEvent(data=String("d"), id=id129, has_id=True)
    var enc129 = as_string(SseEncoder.encode(ev129))
    assert_equal(enc129, String("data: d\n\n"))
    assert_false(SseEncoder.effective_id(id129, True).present)
    _ = ring.push(ev129)
    var snap2 = ring.snapshot()
    assert_equal(len(snap2), 2)
    assert_false(snap2[1].has_id)
    assert_equal(snap2[1].id, String())


def test_replay_ring_refcount_and_suffix() raises:
    var ring = ReplayRing(3, 4096)
    var e1 = SseEvent(data=String("one"), id=String("1"), has_id=True)
    var e2 = SseEvent(data=String("two"), id=String("2"), has_id=True)
    var e3 = SseEvent(data=String("three"), id=String("3"), has_id=True)
    var e4 = SseEvent(data=String("four"), id=String("4"), has_id=True)
    var r1 = ring.push(e1)
    var r2 = ring.push(e2)
    var r3 = ring.push(e3)
    assert_true(r1.ok() and r2.ok() and r3.ok())
    assert_equal(r1.seq, UInt64(0))
    assert_equal(r3.seq, UInt64(2))
    assert_equal(ring.entry_count(), 3)

    var lease1 = ring.acquire(UInt64(0))
    assert_true(lease1.valid)
    var lease1b = ring.acquire(UInt64(0))
    assert_true(lease1b.valid)
    assert_equal(ring.refcount_for(UInt64(0)), UInt32(2))

    var blocked = ring.push(e4)
    assert_false(blocked.ok())
    assert_equal(blocked.status, REPLAY_BACKPRESSURE)
    assert_equal(ring.entry_count(), 3)
    assert_true(ring.has_seq(UInt64(0)))
    assert_false(ring.has_seq(UInt64(3)))
    var blocked_snap = ring.snapshot()
    assert_equal(blocked_snap[0].seq, UInt64(0))
    assert_equal(as_string(blocked_snap[0].payload), String("id: 1\ndata: one\n\n"))
    assert_equal(ring.refcount_for(UInt64(0)), UInt32(2))

    assert_true(ring.release(lease1))
    assert_equal(ring.refcount_for(UInt64(0)), UInt32(1))
    assert_false(ring.push(e4).ok())
    assert_true(ring.release(lease1b))
    assert_false(ring.release(lease1b))
    assert_equal(ring.refcount_for(UInt64(0)), UInt32(0))

    var replaced = ring.push(e4)
    assert_true(replaced.ok())
    assert_equal(replaced.status, REPLAY_OK)
    assert_equal(replaced.seq, UInt64(3))
    assert_equal(replaced.evicted, 1)
    assert_false(ring.has_seq(UInt64(0)))
    assert_true(ring.has_seq(UInt64(1)))
    assert_true(ring.has_seq(UInt64(3)))
    assert_equal(ring.entry_count(), 3)

    var suffix = ring.replay_after(String("2"))
    assert_true(suffix.found)
    assert_equal(len(suffix.events), 2)
    assert_equal(suffix.events[0].seq, UInt64(2))
    assert_equal(suffix.events[0].id, String("3"))
    assert_equal(
        as_string(suffix.events[0].payload), String("id: 3\ndata: three\n\n")
    )
    assert_equal(suffix.events[1].seq, UInt64(3))
    assert_equal(suffix.events[1].id, String("4"))
    assert_equal(
        as_string(suffix.events[1].payload), String("id: 4\ndata: four\n\n")
    )

    var empty_suffix = ring.replay_after(String("4"))
    assert_true(empty_suffix.found)
    assert_equal(len(empty_suffix.events), 0)
    assert_false(ring.replay_after(String("1")).found)
    assert_false(ring.replay_after(String("missing")).found)

    var tiny = ReplayRing(4, 10)
    var too_big = SseEvent(data=String("0123456789"))
    var tr = tiny.push(too_big)
    assert_equal(tr.status, REPLAY_TOO_LARGE)
    assert_equal(tiny.entry_count(), 0)
    assert_equal(tiny.byte_count(), 0)

    var byte_ring = ReplayRing(8, 64)
    var bseq = UInt64(0)
    for i in range(10):
        var item = SseEvent(
            data=String("payload-") + String(i % 10),
            id=String("b") + String(i % 10),
            has_id=True,
        )
        var pushed = byte_ring.push(item)
        assert_true(pushed.ok())
        bseq = pushed.seq
        assert_true(byte_ring.byte_count() <= 64)
        assert_true(byte_ring.entry_count() <= 8)
    assert_equal(byte_ring.has_seq(bseq), True)
    var tail = byte_ring.replay_after(String("b8"))
    assert_true(tail.found)
    assert_equal(len(tail.events), 1)
    assert_equal(tail.events[0].id, String("b9"))


def main() raises:
    test_frame_prebuffer_1009()
    test_frame_protocol_1002()
    test_frame_utf8_unmask_chunk_invariance()
    test_handshake_accept_and_guard()
    test_sse_encoder_lines_and_injection()
    test_sse_id_nul_and_cap()
    test_replay_ring_refcount_and_suffix()
    print("PASS ws+sse codecs")
