"""Model the build-time graph check on small, deliberately breakable fixtures."""

import argparse
import json

CASES = ("valid", "fixture", "missing", "cycle", "unmapped", "ambiguous", "scope")


def inspect_graph(case):
    # One example application, including a dependency introduced by middleware.
    operation = {
        "id": "users.get",
        "method": "GET",
        "path": "/users/:id",
        "input": {"id": "decimal[0..2147483647]"},
        "success": "User",
        "errors": ["UserMissing"],
        "requires": ["Users"],
        "middleware": ["authenticate"],
    }
    auth = {"requires": ["Verifier"], "provides": ["Principal"], "errors": ["Denied"]}
    bindings = [
        ("Users", "UserRepo", "worker", ["Db"]),
        ("Db", "Pool", "worker", []),
        ("Verifier", "Auth", "worker", []),
        ("Principal", "authenticate", "request", auth["requires"]),
    ]
    mappings = {"User": 200, "UserMissing": 404, "Denied": 401, "ValidationError": 422}
    if case == "fixture":
        bindings[0] = ("Users", "FixtureUsers", "worker", [])
        bindings.pop(1)
    elif case == "missing":
        bindings.pop(1)
    elif case == "cycle":
        bindings[1][-1].append("Users")
    elif case == "unmapped":
        del mappings["Denied"]
    elif case == "ambiguous":
        bindings.append(("Db", "TestPool", "worker", []))
    elif case == "scope":
        bindings[0][-1].append("Principal")

    errors = sorted(set(operation["errors"] + auth["errors"] + ["ValidationError"]))
    roots = sorted(set(operation["requires"] + auth["provides"]))
    diagnostics, graph = [], {}

    def report(code, path, fix):
        diagnostics.append(
            {"code": code, "operation": operation["id"], "path": path, "fix": fix}
        )

    def check(port, path, parent="request"):
        chain = path + [port]
        candidates = [b for b in bindings if b[0] == port]
        if port in path:
            report("SW102", chain, "Remove one dependency along the cycle.")
        elif not candidates:
            report("SW101", chain, f"Provide {port} at the application root.")
        elif len(candidates) > 1:
            report(
                "SW103",
                chain,
                "Select one provider: " + ", ".join(sorted(b[1] for b in candidates)),
            )
        else:
            _, provider, scope, needs = candidates[0]
            if parent == "worker" and scope == "request":
                report("SW104", chain, f"Pass {port} to the operation on each call.")
            elif port not in graph:
                for child in sorted(needs):
                    check(child, chain, scope)
                graph[port] = {
                    "provider": provider,
                    "scope": scope,
                    "requires": sorted(needs),
                }

    for port in roots:
        check(port, [operation["id"]])
    for tag in errors:
        if tag not in mappings:
            source = operation["middleware"] if tag in auth["errors"] else []
            report(
                "SW201",
                [operation["id"], *source, tag],
                f"Map {tag} to a public response.",
            )
    return {
        "version": 1,
        "operation": operation,
        "roots": roots,
        "providers": graph,
        "errors": errors,
        "responses": mappings,
        "diagnostics": diagnostics,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--case", choices=CASES, default="valid")
    result = inspect_graph(parser.parse_args().case)
    print(json.dumps(result, indent=2, sort_keys=True))
    raise SystemExit(int(bool(result["diagnostics"])))
