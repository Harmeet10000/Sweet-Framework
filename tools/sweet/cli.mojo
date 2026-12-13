"""Read the compiled example contract without acquiring any providers."""
from std.sys import argv
from check import check
from sweet.ax.manifest import UserLookup
from sweet.ax.query import inspect_user, run_fixture
from sweet.json.serializer import quote, ObjectWriter


def main() raises:
    var args = argv()
    if len(args) == 3 and args[1] == "check" and args[2] == "--json":
        check("")
        return
    if (
        len(args) == 5
        and args[1] == "check"
        and args[2] == "--require"
        and args[4] == "--json"
    ):
        check(String(args[3]))
        return
    if len(args) == 3 and args[1] == "discover" and args[2] == "--json":
        print(
            '{"version":1,"scope":"example","offline":true,"commands":["discover","check","inspect","test"],"target":"linux-64","reactor":"epoll","operations":['
            + quote(UserLookup.operation)
            + "]}"
        )
        return
    if (
        len(args) == 4
        and args[1] == "inspect"
        and args[2] == UserLookup.operation
        and args[3] == "--json"
    ):
        print(inspect_user())
        return
    if (
        len(args) == 5
        and args[1] == "test"
        and args[2] == UserLookup.operation
        and args[4] == "--json"
    ):
        var writer = ObjectWriter(256)
        writer.integer("version", 1)
        writer.string("fixture", "authorized-present")
        writer.integer("status", run_fixture(args[3], True, True))
        print(writer^.finish())
        return
    print('{"version":1,"error":"unsupported_invocation","scope":"example"}')
    raise Error("run discover --json")
