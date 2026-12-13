"""Translate the framing and field model alphabets to native parser observations.

The model represents the entire header block as one token. Preserve this
abstraction in the reported cursor. Compare only at a read suspension or end.
"""
from std.sys import argv
from sweet.http.parser import RequestParser, COMPLETE, NEED_INPUT


def main():
    var args = argv()
    for i in range(1, len(args)):
        var key = args[i]
        var parser = RequestParser()
        if key.startswith("F"):
            var bytes = key.as_bytes()
            var need = Int(bytes[1]) - 48
            var available = Int(bytes[2]) - 48
            var head = (
                "POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: "
                + String(need)
                + "\r\n\r\n"
            )
            var wire = head + "abcd"
            var end = head.byte_length() + available - 1 if available else 0
            var step = parser.consume(wire.as_bytes()[:end])
            var cursor = (
                step.consumed - head.byte_length() + 1 if available else 0
            )
            print(
                key,
                cursor,
                Int(step.status == COMPLETE),
                len(parser.request.body),
            )
        else:
            var wire = String("POST / HTTP/1.1\r\nHost: localhost\r\n")
            for c in key.as_bytes():
                if c == 76:
                    wire += "Content-Length: 0\r\n"
                elif c == 84:
                    wire += "Transfer-Encoding: chunked\r\n"
            wire += "\r\n"
            var step = parser.consume(wire.as_bytes())
            print(
                key, Int(step.status != NEED_INPUT and step.status != COMPLETE)
            )
