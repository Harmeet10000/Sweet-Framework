"""Bind a successful command to individual observations before granting credit."""

import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REPORTS = ROOT / "verification/reports"


def artifact(name, *markers):
    path = REPORTS / name
    data = path.read_bytes()
    text = data.decode(errors="replace")
    for marker in markers:
        if not marker or marker not in text:
            raise ValueError(f"Missing observation {marker!r} in {name}")
    return {
        "file": str(path.relative_to(ROOT)),
        "sha256": hashlib.sha256(data).hexdigest(),
        "observations": list(markers),
    }


def evidence(row, local):
    target, control = row["target"], row["control"]
    if target == "simulation":
        result = local["simulation"]
        if (
            result["controls"][control]["id"] != row["id"]
            or result["explored_orders"] != 880
        ):
            raise ValueError("Missing simulation observation")
        return [result["controls"][control]]
    if target == "effects":
        report = json.loads((REPORTS / "effects-gate.log").read_text())
        if (
            report["graph_observations"].get("valid") != "pass"
            or report["graph_observations"][control]
            != {"missing": "SW101", "unmapped": "SW201"}[control]
        ):
            raise ValueError("Missing graph control")
        return [artifact("effects-gate.log", control)]
    if target == "router":
        return [
            artifact(
                "router-audit.log",
                f"'{row['predicate']}' does not depend on any axioms",
                "'Sweet.Router.two_byte_hit' does not depend on any axioms",
            ),
            artifact(control + ".log", "type mismatch"),
        ]
    if target == "arena":
        witness = {"live-borrow": "retirement_witness", "stale-epoch": "reuse_witness"}[
            control
        ]
        return [
            artifact(
                "audit.log",
                f"'{row['predicate']}' does not depend on any axioms",
                f"'Sweet.{witness}' does not depend on any axioms",
            ),
            artifact(control + ".log", "error: Application type mismatch"),
        ]
    if target == "smt":
        return [artifact("allocation.log", "unsat\nsat\nsat", "(count #x")]
    model, predicate = row["predicate"].split(".", 1)
    if target == "timer":
        predicate = "Eventually"
    cfg = (ROOT / f"verification/tla/{model}.cfg").read_text().split()
    if predicate not in cfg or control not in cfg:
        raise ValueError("Invariant or control absent from model config")
    expected = (
        "Temporal properties were violated"
        if predicate == "Eventually"
        else f"Invariant {predicate} is violated"
    )
    results = [
        artifact(model + ".log", row["observation"], "0 states left on queue"),
        artifact(model + "-" + control + ".log", expected, "State 2:"),
    ]
    if row["evidence"] == "implementation_validated":
        if target == "ring":
            results.append(artifact("queue.log", "42 1 1 1 1 0"))
        elif target == "http":
            results.append(
                artifact(
                    "http-replay.log",
                    "F13 2 1 1" if model == "HttpFraming" else "HTL 1",
                )
            )
        elif target == "readiness":
            snapshots = [
                line
                for line in (REPORTS / "Readiness.log").read_text().splitlines()
                if line.startswith('<<"READY"')
            ]
            i = snapshots.index(row["observation"]) + 1
            values = row["observation"].split(">>, ")[1].rstrip(">").replace(",", "")
            results.append(artifact("readiness-replay.log", f"\n{i} {values}\n"))
        else:
            raise ValueError("No implementation observer")
    return results
