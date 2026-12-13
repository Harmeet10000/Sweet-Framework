"""Verification-only CLI for the Sweet AX contracts. Reads inert local fixtures."""

import argparse
import ast
import hashlib
import io
import json
import sys
import tokenize
from collections import deque
from graphlib import CycleError, TopologicalSorter
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
SOURCE = HERE / "declarations.mojo"
COMMAND = "python3 " + (HERE / "ax.py").relative_to(ROOT).as_posix()
FIELDS = {
    "operation",
    "method",
    "path",
    "port",
    "middleware",
    "max_id",
    "ok",
    "denied",
    "invalid",
    "missing",
    "scratch",
    "summary",
}
COMMANDS = (
    "discover",
    "inspect",
    "explain",
    "check",
    "impact",
    "verify",
    "diff",
    "fix",
)


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def encode(obj):
    return json.dumps(obj, separators=(",", ":"), sort_keys=True, ensure_ascii=False)


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def parse(source):
    """Parse the fixture grammar: one struct with literal comptime assignments."""
    lines = source.splitlines()
    require(lines.count("struct UserLookup:") == 1, "ambiguous descriptor")
    fields, spans = {}, {}
    for line_no in range(lines.index("struct UserLookup:") + 1, len(lines)):
        line = lines[line_no]
        if line and not line.startswith(" "):
            break
        if not line.strip() or line.strip().startswith("#"):
            continue
        tokens = [
            t
            for t in tokenize.generate_tokens(io.StringIO(line).readline)
            if t.type
            in (
                tokenize.NAME,
                tokenize.NUMBER,
                tokenize.STRING,
                tokenize.OP,
                tokenize.ERRORTOKEN,
            )
        ]
        require(
            len(tokens) == 4
            and tokens[0].string == "comptime"
            and tokens[2].string == "=",
            "unsupported field syntax",
        )
        name, value = tokens[1].string, tokens[3]
        require(name in FIELDS and name not in fields, "ambiguous field")
        require(value.type in (tokenize.NUMBER, tokenize.STRING), "literal required")
        fields[name] = ast.literal_eval(value.string)
        require(type(fields[name]) in (int, str), "unsupported literal")
        spans[name] = [line_no, value.start[1], value.end[1]]
    require(set(fields) == FIELDS, "missing descriptor field")
    return fields, spans


def preview(source, revision, maximum):
    require(digest(source) == revision, "SW401 stale revision")
    require(type(maximum) is int and 0 <= maximum <= 2147483647, "invalid limit")
    fields, spans = parse(source)
    if fields["max_id"] == maximum:
        return []
    return [
        {
            "field": "max_id",
            "span": spans["max_id"],
            "text": str(maximum),
            "revision": revision,
        }
    ]


def apply(source, edits):
    if not edits:
        return source
    require(len(edits) == 1, "overlapping or ambiguous edits")
    edit = edits[0]
    require(
        edits == preview(source, edit["revision"], int(edit["text"])), "unsafe edit"
    )
    line, start, end = edit["span"]
    lines = source.splitlines(keepends=True)
    lines[line] = lines[line][:start] + edit["text"] + lines[line][end:]
    return "".join(lines)


def load_graph():
    return json.loads((HERE / "graph.json").read_text())


def registry():
    records = json.loads((HERE.parent / "invariants.json").read_text())
    require(records["version"] == 1, "unknown registry")
    rows = {x["id"]: x for x in records["invariants"]}
    require(len(rows) == len(records["invariants"]), "duplicate invariant")
    return rows


def manifest(source, graph):
    d, spans = parse(source)
    roots = [d["port"], *graph["middleware"][d["middleware"]]]
    return {
        "version": 1,
        "id": d["operation"],
        "method": d["method"],
        "path": d["path"],
        "summary": d["summary"],
        "input": {"id": [0, d["max_id"]]},
        "success": "User",
        "responses": {
            "User": d["ok"],
            "Denied": d["denied"],
            "UserMissing": d["missing"],
            "ValidationError": d["invalid"],
        },
        "middleware": [d["middleware"]],
        "requires": sorted(roots),
        "ownership": "request borrow",
        "scratch_bytes": d["scratch"],
        "source": SOURCE.relative_to(ROOT).as_posix(),
        "span": spans["operation"],
        "revision": digest(source),
    }


def paths(edges, start):
    reached = {}
    todo = deque([[start]])
    while todo:
        path = todo.popleft()
        node = path[-1]
        if node in reached:
            continue
        reached[node] = path
        for child in sorted(edges.get(node, [])):
            todo.append([*path, child])
    return reached


def impact(m, graph, changed):
    """Compare the reverse closure with each affected operation's forward obligations."""
    providers = graph["providers"]
    ops = {**graph["other_operations"], m["id"]: m["requires"]}
    edges = {**providers, **ops}
    reverse = {node: [] for node in edges}
    for parent, children in edges.items():
        for child in children:
            reverse.setdefault(child, []).append(parent)
    try:
        TopologicalSorter(edges).prepare()
        complete = all(k in edges for k in reverse)
    except CycleError:
        complete = False
    if changed not in reverse or not complete:
        return {"complete": False, "operations": sorted(ops), "fallback": "full_suite"}
    affected = sorted(set(paths(reverse, changed)) & ops.keys())
    rows = {}
    obligations = set()
    for op in affected:
        forward = paths(edges, op)
        rows[op] = forward[changed]
        for node in forward:
            obligations.update(graph["obligations"].get(node, []))
    records = registry()
    return {
        "complete": True,
        "operations": affected,
        "paths": rows,
        "obligations": sorted(obligations),
        "checks": sorted({records[i]["check"] for i in obligations}),
    }


def impact_delta(before, after, changed):
    """Union both profile snapshots so removed edges still have witnesses."""
    plans = [impact(m, g, changed) for m, g in (before, after)]
    if not all(p["complete"] for p in plans):
        ops = {
            op for m, g in (before, after) for op in [m["id"], *g["other_operations"]]
        }
        return {"complete": False, "fallback": "full_suite", "operations": sorted(ops)}
    return {
        "complete": True,
        "before": plans[0]["paths"],
        "after": plans[1]["paths"],
        **{
            key: sorted(set(plans[0][key]) | set(plans[1][key]))
            for key in ("operations", "obligations", "checks")
        },
    }


def diagnostics(m, graph):
    edges = {**graph["providers"], m["id"]: m["requires"]}
    errors = []
    for node, path in sorted(paths(edges, m["id"]).items()):
        if node not in edges:
            errors.append(
                {
                    "code": "SW101",
                    "path": path,
                    "operation": m["id"],
                    "file": m["source"],
                    "span": m["span"],
                    "expected": "one provider",
                    "actual": "absent",
                    "fix": f"Provide {node} at the application root.",
                    "recheck": COMMAND + " check --missing-db",
                }
            )
    return errors


def difference(before, after):
    require(before["version"] == after["version"] == 1, "unsupported manifest major")
    return [
        {"field": key, "before": before.get(key), "after": after.get(key)}
        for key in sorted(
            (before.keys() | after.keys()) - {"revision", "span", "source", "summary"}
        )
        if before.get(key) != after.get(key)
    ]


def query(command, target="Db", missing=False, maximum=7):
    graph = load_graph()
    source = SOURCE.read_text()
    m = manifest(source, graph)
    if missing:
        del graph["providers"]["Db"]
    if command == "discover":
        return {
            "commands": list(COMMANDS),
            "transport": "local fixture",
            "effects": "read-only",
            "schema": 1,
            "production": False,
        }
    if command == "check":
        return {"diagnostics": diagnostics(m, graph)}
    if command == "inspect":
        return m
    if command == "explain":
        return {
            "id": m["id"],
            "summary": m["summary"],
            "source": m["source"],
            "requires": m["requires"],
            "input": m["input"],
            "responses": m["responses"],
        }
    if command in ("impact", "verify"):
        return impact(m, graph, target)
    edits = preview(source, m["revision"], maximum)
    if command == "fix":
        return {"preview": edits}
    return {"changes": difference(m, manifest(apply(source, edits), graph))}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=COMMANDS)
    parser.add_argument("--changed", default="Db")
    parser.add_argument("--missing-db", action="store_true")
    parser.add_argument("--max-id", type=int, default=7)
    args = parser.parse_args()
    try:
        data = query(args.command, args.changed, args.missing_db, args.max_id)
        print(encode({"version": 1, "command": args.command, "data": data}))
        return int(bool(data.get("diagnostics")) or data.get("complete") is False)
    except (ValueError, OSError, KeyError, tokenize.TokenError, SyntaxError):
        print(encode({"version": 1, "error": "invalid fixture or argument"}))
        return 2


if __name__ == "__main__":
    sys.exit(main())
