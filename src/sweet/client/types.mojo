# Core types for HTTP client

struct Protocol(Copyable):
    """HTTP protocol version."""
    var value: String
    
    def __init__(out self, value: String):
        self.value = value
    
    def __eq__(self, other: Protocol) -> Bool:
        return self.value == other.value
    
    def __ne__(self, other: Protocol) -> Bool:
        return self.value != other.value
    
    def __str__(self) -> String:
        return self.value

# Protocol constants
comptime HTTP_1_1 = Protocol("HTTP/1.1")
comptime HTTP_2 = Protocol("HTTP/2")


struct HTTPMethod(Copyable):
    """HTTP request methods."""
    var value: String
    
    def __init__(out self, value: String):
        self.value = value
    
    def __eq__(self, other: HTTPMethod) -> Bool:
        return self.value == other.value
    
    def __ne__(self, other: HTTPMethod) -> Bool:
        return self.value != other.value
    
    def __str__(self) -> String:
        return self.value
    
    def is_idempotent(self) -> Bool:
        """Check if this HTTP method is idempotent."""
        return self.value == "GET" or self.value == "PUT" or self.value == "DELETE" or self.value == "HEAD" or self.value == "OPTIONS"

# HTTP Method constants
comptime GET = HTTPMethod("GET")
comptime POST = HTTPMethod("POST")
comptime PUT = HTTPMethod("PUT")
comptime DELETE = HTTPMethod("DELETE")
comptime PATCH = HTTPMethod("PATCH")
comptime HEAD = HTTPMethod("HEAD")
comptime OPTIONS = HTTPMethod("OPTIONS")


struct ConnectionState(Copyable):
    """Connection lifecycle state."""
    var value: Int
    
    def __init__(out self, value: Int):
        self.value = value
    
    def __eq__(self, other: ConnectionState) -> Bool:
        return self.value == other.value
    
    def __ne__(self, other: ConnectionState) -> Bool:
        return self.value != other.value
    
    def __str__(self) -> String:
        if self.value == 0:
            return "IDLE"
        elif self.value == 1:
            return "ACTIVE"
        elif self.value == 2:
            return "CLOSING"
        else:
            return "CLOSED"

# Constants for ConnectionState
comptime IDLE_STATE = ConnectionState(0)
comptime ACTIVE_STATE = ConnectionState(1)
comptime CLOSING_STATE = ConnectionState(2)
comptime CLOSED_STATE = ConnectionState(3)
