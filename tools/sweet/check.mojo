"""Offline direct-import check. Link and loader evidence is collected separately."""
from std.pathlib import Path
from std.os import listdir
from sweet.json.serializer import quote


def enabled(feature: String) -> Bool:
    return feature in [
        "http1",
        "json",
        "epoll",
        "dns",
        "http-client",
        "pg-trusted-loopback",
    ]


def forbidden(path: String, line: String) -> Bool:
    if path == "src/sweet/platform/linux.mojo":
        if line == "from std.ffi import external_call":
            return False
    for name in [
        "std.python",
        "std.ffi",
        "import ffi",
        "import python",
        "DLHandle",
        "dlopen",
        "llhttp",
        "libuv",
        "yyjson",
        "c_ares",
        "liburing",
        "libpq",
    ]:
        if name in line:
            return True
    if "external_call" not in line:
        return False
    if path != "src/sweet/platform/linux.mojo":
        return True
    var calls = line.split("external_call")
    if len(calls) != 2:
        return True
    var args = String(calls[1]).replace(" ", "")
    for name in [
        "accept4",
        "bind",
        "clock_gettime",
        "connect",
        "getsockopt",
        "getrandom",
        "close",
        "epoll_create1",
        "epoll_ctl",
        "epoll_wait",
        "listen",
        "recv",
        "send",
        "sendto",
        "socket",
        "__errno_location",
    ]:
        if args.startswith('["' + name + '",'):
            return False
    return True


struct Audit:
    var files: Int
    var failures: Int

    def __init__(out self):
        self.files = 0
        self.failures = 0

    def diagnostic(mut self, text: String):
        if self.failures:
            print(",", end="")
        print(text, end="")
        self.failures += 1

    def scan(mut self, root: String, depth: Int = 0) raises:
        if depth > 32:
            raise Error("Source tree traversal limit exceeded")
        var names = listdir(root)
        for i in range(1, len(names)):
            var j = i
            while j > 0 and names[j] < names[j - 1]:
                var current = names[j]
                names[j] = names[j - 1]
                names[j - 1] = current
                j -= 1
        for name in names:
            var path = root + "/" + name
            var file = Path(path)
            if file.is_dir():
                self.scan(path, depth + 1)
            elif name.endswith(".mojo"):
                self.files += 1
                var source = file.read_text()
                var n = 0
                var lines = source.split("\n")
                for raw in lines:
                    n += 1
                    var line = String(raw.split("#", maxsplit=1)[0].strip())
                    if line.endswith("external_call[") and n < len(lines):
                        line += String(lines[n].strip())
                    if forbidden(path, line):
                        self.diagnostic(
                            '{"id":"SW301","path":'
                            + quote(path)
                            + ',"line":'
                            + String(n)
                            + ',"repair":"Use Mojo or a reviewed OS adapter"}'
                        )


def check(feature: String) raises:
    var audit = Audit()
    print(
        '{"version":1,"target":"linux-64","reactor":"epoll","scope":"direct-source","enabled":["http1","json","epoll","dns","http-client","pg-trusted-loopback"],"diagnostics":[',
        end="",
    )
    try:
        audit.scan("src/sweet")
        if audit.files == 0:
            raise Error("No sources found")
    except:
        audit.diagnostic(
            '{"id":"SW302","feature":"source-tree","path":"src/sweet","repair":"Run'
            ' from a readable Sweet checkout"}'
        )
    if feature != "" and not enabled(feature):
        audit.diagnostic(
            '{"id":"SW302","error":"unsupported_capability","feature":'
            + quote(feature)
            + ',"target":"linux-64","path":"--require"}'
        )
    print(
        '],"files":'
        + String(audit.files)
        + ',"ok":'
        + ("false" if audit.failures else "true")
        + "}"
    )
    if audit.failures:
        raise Error("Sweet check failed")
