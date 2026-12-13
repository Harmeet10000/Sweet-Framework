"""Resolve the literal AX declaration through the existing offline provider snapshot."""

import runpy
from graphlib import TopologicalSorter
from pathlib import Path

PILOT = (
    Path(__file__).resolve().parents[2]
    / ".kiro/specs/sweet-agent-experience/experiments"
)


def obligations(operation, plan, rows):
    parser = runpy.run_path(str(PILOT / "ax.py"))
    graph = parser["load_graph"]()
    desc = parser["manifest"](parser["SOURCE"].read_text(), graph)
    scope = "declared fixture"
    revision = None
    if desc["id"] == operation:
        scope = "Mojo declaration + AX provider snapshot"
        revision = desc["revision"]
        providers = graph["providers"]
        list(TopologicalSorter(providers).static_order())
        roots = [*desc["requires"], "Errors", "RequestScope"]
        paths = parser["paths"]({**providers, operation: roots}, operation)
        paths.pop(operation)
    else:
        paths = {
            effect: [operation, effect]
            for effect in plan["operations"].get(operation, [])
        }
    missing = sorted(set(paths) - plan["effects"].keys())
    unknown = not paths or bool(missing)
    ids = sorted(
        {r["id"] for r in rows}
        if unknown
        else {id for effect in paths for id in plan["effects"][effect]}
    )
    return {
        "operation": operation,
        "scope": scope,
        "revision": revision,
        "effects": sorted(paths),
        "paths": paths,
        "unresolved": missing,
        "invariants": ids,
        "fallback": unknown,
        "status": "incomplete" if unknown else "pass",
        "argv": ["verification/sweet", "verify", "--pr"],
    }
