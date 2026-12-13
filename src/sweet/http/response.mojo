# HTTP Response struct

from sweet.http.parser import token, valid_field

comptime MAX_RESPONSE = 2097152
comptime FAILED = (
    "HTTP/1.1 500 Internal Server Error\r\nConnection: close\r\nContent-Length:"
    " 0\r\n\r\n"
)


struct HttpResponse:
    """
    HTTP response representation.

    Contains status code, headers, and body.
    """

    var status: Int
    var headers: Dict[String, String]
    var body: String

    def __init__(out self, status: Int = 200):
        """Create HTTP response with status code."""
        self.status = status
        self.headers = Dict[String, String]()
        self.body = ""

        # Set default headers
        self.headers["Content-Type"] = "text/plain"
        self.headers["Server"] = "Sweet/0.1.0"

    def set_header(mut self, name: String, value: String):
        """Set response header."""
        self.headers[name] = value

    def set_json(mut self, json: String):
        """Set JSON body and content type."""
        self.body = json
        self.headers["Content-Type"] = "application/json"

    def set_html(mut self, html: String):
        """Set HTML body and content type."""
        self.body = html
        self.headers["Content-Type"] = "text/html"

    def to_bytes(self, head: Bool = False, persistent: Bool = False) -> String:
        # Reserve space for the status, connection, length and final CRLF.
        # Reject before concatenating any user-controlled header or body.
        if not 200 <= self.status <= 599:
            return FAILED
        var has_body = self.status != 204 and self.status != 304
        var size = self.body.byte_length() if has_body and not head else 0
        var budget = MAX_RESPONSE - 128 - size
        if budget < 0 or len(self.headers) > 100:
            return FAILED
        for item in self.headers.items():
            budget -= item.key.byte_length() + item.value.byte_length() + 4
            if budget < 0 or not token(item.key) or not valid_field(item.value):
                return FAILED
        var result = (
            "HTTP/1.1 "
            + String(self.status)
            + " "
            + self.status_text()
            + "\r\n"
        )
        if not persistent:
            result += "Connection: close\r\n"
        if has_body:
            result += (
                "Content-Length: " + String(self.body.byte_length()) + "\r\n"
            )
        for item in self.headers.items():
            var key = item.key.lower()
            if (
                key != "connection"
                and key != "content-length"
                and key != "transfer-encoding"
                and key != "trailer"
            ):
                result += item.key + ": " + item.value + "\r\n"
        result += "\r\n"
        if size:
            result += self.body
        return result

    def status_text(self) -> String:
        """Get status text for status code."""
        if self.status == 200:
            return "OK"
        elif self.status == 201:
            return "Created"
        elif self.status == 204:
            return "No Content"
        elif self.status == 400:
            return "Bad Request"
        elif self.status == 404:
            return "Not Found"
        elif self.status == 405:
            return "Method Not Allowed"
        elif self.status == 413:
            return "Content Too Large"
        elif self.status == 414:
            return "URI Too Long"
        elif self.status == 431:
            return "Request Header Fields Too Large"
        elif self.status == 501:
            return "Not Implemented"
        elif self.status == 500:
            return "Internal Server Error"
        else:
            return "Unknown"

    @staticmethod
    def error(status: Int, message: String) -> HttpResponse:
        """Create error response."""
        var response = HttpResponse(status)
        response.body = message
        return response^

    @staticmethod
    def ok(body: String) -> HttpResponse:
        """Create 200 OK response."""
        var response = HttpResponse(200)
        response.body = body
        return response^

    @staticmethod
    def json(data: String) -> HttpResponse:
        """Create JSON response."""
        var response = HttpResponse(200)
        response.set_json(data)
        return response^
