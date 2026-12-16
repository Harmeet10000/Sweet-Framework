"""Read the compiled example contract without acquiring any providers."""
from std.sys import argv
from check import check
from sweet.ax.manifest import UserLookup
from sweet.ax.query import inspect_user, fixture_json
from sweet.app import users_plan
from sweet.openapi.generator import openapi_json
from sweet.json.serializer import quote


def main() raises:
    var args = argv()
    if len(args) == 3 and args[1] == "openapi" and args[2] == "--json":
        print(openapi_json(users_plan()))
        return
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
            '{"version":1,"scope":"example","offline":true,"commands":["discover","check","inspect","test","openapi"],"target":"linux-64","reactor":"epoll","operations":['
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
    if len(args) >= 5 and args[1] == "test" and args[2] == UserLookup.operation:
        var flags = List[String]()
        for i in range(4, len(args)):
            var flag = String(args[i])
            if flag in flags or (
                flag != "--json" and flag != "--unauth" and flag != "--missing"
            ):
                raise Error("invalid fixture flag")
            flags.append(flag^)
        if "--json" in flags:
            print(
                fixture_json(
                    args[3], "--unauth" not in flags, "--missing" not in flags
                )
            )
            return
    print('{"version":1,"error":"unsupported_invocation","scope":"example"}')
    raise Error("run discover --json")
