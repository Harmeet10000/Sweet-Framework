"""Explicitly invoked transport diagnostics. No network activity at discovery."""
from std.sys import argv
from sweet.client.client import HTTPClient
from sweet.platform.linux import now_ms
from sweet.postgres.wire import query_trusted_loopback
from sweet.json.serializer import ObjectWriter


def main() raises:
    var args = argv()
    var output = ObjectWriter()
    var client = HTTPClient()
    if len(args) == 5 and args[1] == "dns":
        client.dns.configure(String(args[2]))
        if args[3] != "A" and args[3] != "AAAA":
            raise Error("Select A or AAAA")
        var answers = client.dns.resolve_until(
            String(args[4]), now_ms() + 1000, 1 if args[3] == "A" else 28
        )
        output.integer("count", len(answers))
        output.string("addresses", " ".join(answers))
    elif (len(args) == 3 or len(args) == 4) and args[1] == "get":
        if len(args) == 4:
            client.dns.configure(String(args[3]))
        var response = client.get_response(String(args[2]))
        output.integer("status", response.status)
        output.integer("body_bytes", response.body.byte_length())
    elif len(args) == 5 and args[1] == "pg-trusted-loopback":
        var rows = query_trusted_loopback(
            Int(args[2]),
            String(args[3]),
            String(args[4]),
            "SELECT current_database()",
            List[String](),
        )
        output.integer("rows", len(rows))
        if len(rows) and len(rows[0]) and rows[0][0] is not None:
            output.string("database", rows[0][0].value())
    else:
        raise Error(
            "Use get URL [RESOLVER], dns RESOLVER A|AAAA HOST or"
            " pg-trusted-loopback PORT USER DATABASE"
        )
    print(output^.finish())
