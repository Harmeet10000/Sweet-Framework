"""Run the AX experiments. Python is only the external observer and test driver."""

import argparse
import json
import os
import random
import shutil
import subprocess
import sys
import tempfile
from copy import deepcopy
from pathlib import Path

import ax
import editor
import traces
from ax import HERE, ROOT, digest, encode, require


def rejects(fn, *args):
    try:
        fn(*args)
    except ValueError:
        return
    raise ValueError(f"{fn.__name__} accepted a broken fixture")


def validate_projection(m, observed):
    lower, upper = m["input"]["id"]
    for (value, auth, found), status in observed.items():
        if not lower <= value <= upper:
            tag = "ValidationError"
        elif not auth:
            tag = "Denied"
        else:
            tag = m["success"] if found else "UserMissing"
        require(
            m["responses"][tag] == status, f"manifest/dispatch divergence for {tag}"
        )


def compiled(tmp, name, source):
    work = tmp / name
    work.mkdir()
    (work / "declarations.mojo").write_text(source)
    for file in ("inspect_route.mojo", "runtime.mojo"):
        shutil.copy(HERE / file, work)
    traces.build(work / "inspect_route.mojo", work / "probe")
    header, numbers, summary, *rows = traces.run([work / "probe"], work).splitlines()
    fields, _ = ax.parse(source)
    actual = dict(
        zip(
            ("operation", "method", "path", "port", "middleware"),
            header.split(),
            strict=True,
        )
    )
    actual.update(
        zip(
            ("max_id", "ok", "missing", "invalid", "denied", "scratch"),
            map(int, numbers.split()),
            strict=True,
        )
    )
    actual["summary"] = summary
    require(fields == actual, "host view differs from compiled descriptor")
    observed = {}
    for row in rows:
        value, auth, found, status = map(int, row.split())
        limit = 7 if name == "limited" else 2147483647
        want = (
            422
            if not 0 <= value <= limit
            else 401
            if not auth
            else 404
            if not found
            else 200
        )
        require(status == want, row)
        observed[value, auth, found] = status
    require(len(observed) == 24, "incomplete execution matrix")
    projection = ax.manifest(source, ax.load_graph())
    validate_projection(projection, observed)
    corrupt = deepcopy(projection)
    corrupt["responses"]["Denied"] = 200
    rejects(validate_projection, corrupt, observed)
    traces.build(work / "runtime.mojo", work / "runtime.o", "-O3", "--emit", "object")
    traces.run(["objcopy", "--dump-section", ".text=text.bin", "runtime.o"], work)
    code = (work / "text.bin").read_bytes()
    require(
        code and not traces.run(["nm", "-u", "runtime.o"], work).strip(),
        "unexpected linkage",
    )
    require(
        fields["summary"].encode() not in (work / "runtime.o").read_bytes(),
        "summary in runtime",
    )
    return observed, code


def descriptor(tmp):
    original = ax.SOURCE.read_text()
    before = ax.manifest(original, ax.load_graph())
    revision = digest(original)
    edits = ax.preview(original, revision, 7)
    limited = ax.apply(original, edits)
    require(not ax.preview(limited, digest(limited), 7), "non-idempotent edit")
    rejects(ax.apply, original + "\n", edits)
    rejects(ax.apply, original, edits + edits)
    rejects(ax.apply, original, [{**edits[0], "span": [0, 0, 10]}])
    rejects(
        ax.parse,
        original.replace("    comptime ok", "    comptime ok = 503\n    comptime ok"),
    )
    after = ax.manifest(limited, ax.load_graph())
    require(
        ax.difference(before, after)
        == [
            {
                "field": "input",
                "before": {"id": [0, 2147483647]},
                "after": {"id": [0, 7]},
            }
        ],
        "diff failed",
    )
    rejects(ax.difference, before, {**after, "version": 2})
    docs = original.replace("Look up one user", "AX_METADATA_ONLY_MARKER")
    require(not ax.difference(before, ax.manifest(docs, ax.load_graph())), "doc churn")
    old, code = compiled(tmp, "original", original)
    new, changed = compiled(tmp, "limited", limited)
    other, clean = compiled(tmp, "docs", docs)
    require(
        code == clean and old == other and code != changed and old != new,
        "wrong specialization",
    )
    return {
        "cases": len(old) * 3,
        "drifted_manifests_rejected": 3,
        "changed_cases": sum(new[k] != v for k, v in old.items()),
        "runtime_text_bytes": len(code),
        "docs_only_text_identical": True,
        "edit_controls_rejected": 4,
        "schema_major_rejected": True,
    }


def graph_tests():
    graph = ax.load_graph()
    view = ax.manifest(ax.SOURCE.read_text(), graph)
    require(
        ax.impact(view, graph, "Db")["operations"] == ["users.get", "users.list"],
        "Db impact",
    )
    require(
        ax.impact(view, graph, "Verifier")["operations"] == ["users.get"],
        "middleware edge",
    )
    for item in ax.registry().values():
        require(
            (HERE.parent.parent / item["source"]).is_file(), "missing invariant source"
        )
    roots = {**graph["other_operations"], view["id"]: view["requires"]}
    rng = random.Random(1212)
    nodes = list(graph["providers"])
    comparisons = 0
    for _ in range(100):
        g = deepcopy(graph)
        for index, node in enumerate(nodes):
            g["providers"][node] = [
                other for other in nodes[index + 1 :] if rng.randrange(3) == 0
            ]

        # Independent forward expansion. The system under test walks the reverse graph.
        def expand(port, edges):
            return {port}.union(*(expand(dep, edges) for dep in edges[port]))

        for node in nodes:
            expected = sorted(
                op
                for op, ports in roots.items()
                if any(node in expand(port, g["providers"]) for port in ports)
            )
            got = ax.impact(view, g, node)
            require(
                got["complete"] and got["operations"] == expected, (node, expected, got)
            )
            comparisons += 1
    broken = deepcopy(graph)
    broken["providers"]["Db"].append("Users")
    incomplete = deepcopy(graph)
    del incomplete["providers"]["Db"]
    for g, name in [(graph, "unknown"), (broken, "Db"), (incomplete, "Db")]:
        got = ax.impact(view, g, name)
        require(
            not got["complete"] and got["operations"] == sorted(roots),
            "unsafe narrowing",
        )
    return {
        "generated_dags": 100,
        "impact_queries": comparisons,
        "conservative_fallbacks": 3,
    }


def editor_tests():
    source = ax.SOURCE.read_text()
    revision = digest(source)
    g = ax.load_graph()
    m = ax.manifest(source, g)
    removed = deepcopy(g)
    removed["providers"]["Users"] = []
    require(not ax.impact(m, removed, "Db")["operations"], "fixture still uses Db")
    result = ax.impact_delta((m, g), (m, removed), "Db")
    require(
        result["operations"] == ["users.get", "users.list"]
        and "AX-WAITER" in result["obligations"]
        and not result["after"],
        "removed dependency missed",
    )
    broken = deepcopy(removed)
    del broken["providers"]["Db"]
    require(
        not ax.impact_delta((m, g), (m, broken), "Db")["complete"],
        "unknown deletion narrowed plan",
    )
    del g["providers"]["Db"]
    view = editor.projection(source, g, revision)
    require(
        view["diagnostics"][0]["data"]
        == ax.query("check", missing=True)["diagnostics"][0],
        "CLI and editor diverged",
    )
    require(view["hover"]["contents"] == ax.query("explain")["summary"], "hover drift")
    change = editor.action(source, revision, 5, 7)
    staged = editor.stage(source, 5, change)
    require(
        staged == ax.apply(source, ax.preview(source, revision, 7)), "edit mismatch"
    )
    rejects(editor.stage, source, 6, change)
    rejects(editor.stage, source + " ", 5, change)
    require(editor.position("🧪a", 4) == {"line": 0, "character": 2}, "surrogate pair")
    require(
        editor.position("🧪a\r\ne\u0301", 10) == {"line": 1, "character": 2},
        "combining character",
    )
    rejects(editor.position, "🧪a", 2)
    return {
        "former_consumers": result["operations"],
        "cli_parity": True,
        "stale_actions_refused": 2,
        "position_cases": 3,
    }


def cli_tests(tokens):
    def invoke(seed, args, code):
        env = {
            **os.environ,
            "PYTHONHASHSEED": str(seed),
            "SWEET_TEST_SECRET": "redact-me-1212",
        }
        p = subprocess.run(
            [sys.executable, HERE / "ax.py", *args],
            env=env,
            check=False,
            timeout=10,
            capture_output=True,
            cwd=ROOT,
        )
        require(p.returncode == code and not p.stderr, (args, p.stderr.decode()))
        require(
            b"redact-me" not in p.stdout and str(ROOT).encode() not in p.stdout,
            "leaked input",
        )
        return p.stdout

    cases = [([name], 0) for name in ax.COMMANDS] + [
        (["check", "--missing-db"], 1),
        (["impact", "--changed", "unknown"], 1),
        (["fix", "--max-id", "-1"], 2),
    ]
    for args, code in cases:
        first = invoke(1, args, code)
        require(first == invoke(999, args, code), "unstable JSON")
        json.loads(first)
    diag = json.loads(invoke(1, ["check", "--missing-db"], 1))["data"]["diagnostics"][0]
    require(
        diag["code"] == "SW101" and diag["path"] == ["users.get", "Users", "Db"],
        "unhelpful diagnosis",
    )
    compact = json.loads(invoke(1, ["explain"], 0))["data"]
    full = {
        "operation": ax.query("inspect"),
        "graph": ax.load_graph(),
        "invariants": ax.registry(),
    }
    keys = ("id", "summary", "source", "requires", "input", "responses")
    require(compact == {k: full["operation"][k] for k in keys}, "missing task facts")
    pair = [encode(o) for o in (full, compact)]
    sizes = [len(s.encode()) for s in pair]
    require(sizes[1] <= 512 and sizes[1] < sizes[0], "context budget")
    result = {
        "stable_cli_cases": len(cases),
        "full_bytes": sizes[0],
        "focused_bytes": sizes[1],
        "facts_preserved": len(keys),
    }
    if tokens:
        import tiktoken

        require(tiktoken.__version__ == "0.12.0", "expected tiktoken 0.12.0")
        tokenizer = tiktoken.get_encoding("o200k_base")
        result["o200k_base"] = {
            k: len(tokenizer.encode(s))
            for k, s in zip(("full", "focused"), pair, strict=True)
        }
    return result


def replay_tests(tmp):
    bad = traces.witness(tmp)
    exe = tmp / "replay"
    traces.build(HERE / "replay.mojo", exe)
    exposed = traces.replay(exe, bad)
    good = traces.replay(exe, traces.trace(list(reversed(traces.EVENTS))))
    for key, value in [
        ("version", 2),
        ("model", "stale"),
        ("sha256", "x"),
        ("generation", 2),
        ("events", bad["events"][:1]),
        ("secret", "unexpected"),
    ]:
        rejects(traces.validate, {**bad, key: value})
    return {
        "counterexample": [e["kind"] for e in bad["events"]],
        "failing_order": exposed,
        "reverse_order": good,
        "invalid_traces_rejected": 6,
        "trace_sha256": bad["sha256"],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--tokens", action="store_true", help="Optional tiktoken 0.12.0 measurement"
    )
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        result = {
            "version": 1,
            "compiler": traces.run(
                ["pixi", "run", "--locked", "mojo", "--version"], ROOT
            ).strip(),
            "graph": graph_tests(),
            "cli": cli_tests(args.tokens),
            "editor": editor_tests(),
            "descriptor": descriptor(tmp),
            "replay": replay_tests(tmp),
            "production_refinement": False,
            "agent_trials": 0,
        }
    print(json.dumps(result, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
