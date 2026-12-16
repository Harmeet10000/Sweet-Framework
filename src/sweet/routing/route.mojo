struct Route(Copyable, Movable):
    var method: String
    var parts: List[String]
    var shape: String
    var rank: String

    def __init__(out self, method: String, path: String) raises:
        if (
            not path.startswith("/")
            or "%" in path
            or "\\" in path
            or "\x00" in path
        ):
            raise Error("SW203")
        self.method = method
        self.parts = List[String]()
        self.shape = ""
        self.rank = ""
        var names = List[String]()
        for part in path.split("/"):
            self.parts.append(String(part))
            if part.startswith(":"):
                if part == ":" or String(part) in names:
                    raise Error("SW203")
                names.append(String(part))
                self.shape += "/:"
                self.rank += "0"
            else:
                self.shape += "/" + String(part)
                self.rank += "1"

    def matches(self, parts: List[String]) -> Bool:
        if len(parts) != len(self.parts):
            return False
        for i in range(len(parts)):
            if self.parts[i].startswith(":"):
                if parts[i] == "":
                    return False
            elif self.parts[i] != parts[i]:
                return False
        return True
