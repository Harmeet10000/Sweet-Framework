"""One bounded room per manager. Slots are reused after transport teardown."""
from sweet.websocket.connection import WsConnection
from sweet.websocket.handshake import WsHandshakePolicy
from sweet.websocket.frame import encode_server_frame


struct WsRoomManager(Movable):
    var peers: List[WsConnection]
    var capacity: Int

    def __init__(out self, capacity: Int):
        self.capacity = capacity
        self.peers = []

    def join(mut self, var peer: WsConnection) -> Int:
        for i in range(len(self.peers)):
            if self.peers[i].closing and not self.peers[i].want_write():
                self.peers[i] = peer^
                return i
        if len(self.peers) >= self.capacity:
            return -1
        self.peers.append(peer^)
        return len(self.peers) - 1

    def leave(mut self, i: Int):
        self.peers[i] = WsConnection()
        self.peers[i].closing = True

    def feed(mut self, i: Int, mut buf: List[UInt8], policy: WsHandshakePolicy):
        var messages = self.peers[i].feed(buf, policy)
        for k in range(len(messages)):
            ref msg = messages[k]
            var wire = encode_server_frame(msg.opcode, Span(msg.payload))
            for j in range(len(self.peers)):
                if (
                    j != i
                    and self.peers[j].upgraded
                    and not self.peers[j].closing
                ):
                    self.peers[j].enqueue(wire.copy())
