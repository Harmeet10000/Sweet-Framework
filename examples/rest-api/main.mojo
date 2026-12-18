"""Loopback example. Use Authorization: Bearer demo-token for GET /users/1."""
from std.memory import Pointer
from sweet.server.live import LiveHttpProtocol, LiveState
from sweet.server.tcp import TcpServer


def main() raises:
    var state = LiveState()
    var server = TcpServer("127.0.0.1", 8000)
    server.run_with(LiveHttpProtocol(Pointer(to=state)))
