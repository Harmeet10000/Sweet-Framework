# Core types for HTTP client

struct Protocol(Copyable):
    """HTTP protocol version."""
    var value: String
    
    fn __init__(out self, value: String):
        self.value = value
    
    fn __eq__(self, other: Protocol) -> Bool:
        return self.value == other.value
    
    fn __ne__(self, other: Protocol) -> Bool:
        return self.value != other.value
    
    fn __str__(self) -> String:
        return self.value

# Protocol constants
alias HTTP_1_1 = Protocol("HTTP/1.1")
alias HTTP_2 = Protocol("HTTP/2")


struct HTTPMethod(Copyable):
    """HTTP request methods."""
    var value: String
    
    fn __init__(out self, value: String):
        self.value = value
    
    fn __eq__(self, other: HTTPMethod) -> Bool:
        return self.value == other.value
    
    fn __ne__(self, other: HTTPMethod) -> Bool:
        return self.value != other.value
    
    fn __str__(self) -> String:
        return self.value
    
    fn is_idempotent(self) -> Bool:
        """Check if this HTTP method is idempotent."""
        return self.value == "GET" or self.value == "PUT" or self.value == "DELETE" or self.value == "HEAD" or self.value == "OPTIONS"

# HTTP Method constants
alias GET = HTTPMethod("GET")
alias POST = HTTPMethod("POST")
alias PUT = HTTPMethod("PUT")
alias DELETE = HTTPMethod("DELETE")
alias PATCH = HTTPMethod("PATCH")
alias HEAD = HTTPMethod("HEAD")
alias OPTIONS = HTTPMethod("OPTIONS")


struct ConnectionState(Copyable):
    """Connection lifecycle state."""
    var value: Int
    
    fn __init__(out self, value: Int):
        self.value = value
    
    fn __eq__(self, other: ConnectionState) -> Bool:
        return self.value == other.value
    
    fn __ne__(self, other: ConnectionState) -> Bool:
        return self.value != other.value
    
    fn __str__(self) -> String:
        if self.value == 0:
            return "IDLE"
        elif self.value == 1:
            return "ACTIVE"
        elif self.value == 2:
            return "CLOSING"
        else:
            return "CLOSED"

# Constants for ConnectionState
alias IDLE_STATE = ConnectionState(0)
alias ACTIVE_STATE = ConnectionState(1)
alias CLOSING_STATE = ConnectionState(2)
alias CLOSED_STATE = ConnectionState(3)
