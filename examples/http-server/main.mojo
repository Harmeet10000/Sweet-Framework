"""Serve the HTTP example locally. Supply a bind address to opt into wider access."""
from std.sys import argv
from sweet.server.http import create_simple_server


def main() raises:
    var args = argv()
    var host = String(args[1]) if len(args) > 1 else "127.0.0.1"
    var port = Int(args[2]) if len(args) > 2 else 8000
    print("Starting HTTP example on", host, port)
    var server = create_simple_server(host, port)
    server.run()
