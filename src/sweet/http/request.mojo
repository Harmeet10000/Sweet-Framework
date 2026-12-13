"""Owned request data. Decode text only at the application boundary."""


struct HttpRequest:
    var method: String
    var path: String
    var query: String
    var headers: Dict[String, String]
    var trailers: Dict[String, String]
    var body: List[UInt8]
    var version: Tuple[Int, Int]

    def __init__(out self, method: String = "GET", path: String = "/"):
        self.method = method
        self.path = path
        self.query = ""
        self.headers = Dict[String, String]()
        self.trailers = Dict[String, String]()
        self.body = List[UInt8]()
        self.version = (1, 1)

    def text(self) raises -> String:
        return String(from_utf8=self.body)

    def get_header(self, name: String) -> Optional[String]:
        return self.headers.get(name.lower())

    def set_header(mut self, name: String, value: String):
        self.headers[name.lower()] = value
