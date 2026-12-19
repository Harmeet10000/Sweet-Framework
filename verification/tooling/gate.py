import argparse
import hashlib
import json
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from differential.timer import compare
from simulation.scenario import SCENARIO, campaign, replay, trace
from tooling.architecture import ROOT, check
from tooling.effects import obligations
from tooling.evidence import evidence
from tooling.stability import audit as audit_stability

HERE = ROOT / "verification"
REPORTS = HERE / "reports"
SNAPSHOT_MARKER = "<!-- CURRENT-EVIDENCE -->"
PYTHON = sys.executable
TARGETS = (
    "arena",
    "http",
    "pipeline",
    "request",
    "jobs",
    "timer",
    "ring",
    "smt",
    "readiness",
    "lifecycle",
    "router",
)
BUDGETS = {"quick": 10, "changed": 60, "pr": 600, "extended": 7200, "release": 7200}
FULL = ["formal", "native", "effects", "ax"]
COMMANDS = {
    "formal": [PYTHON, "verification/check.py", "all"],
    "native": [PYTHON, "verification/differential/native.py"],
    "effects": [
        "pixi",
        "run",
        "--locked",
        "python",
        ".kiro/specs/experiments/verify.py",
    ],
    "ax": [PYTHON, ".kiro/specs/sweet-agent-experience/experiments/verify.py"],
    **{k: [PYTHON, "verification/check.py", k] for k in TARGETS},
}


def registry():
    def read(name):
        return json.loads((HERE / "registry" / (name + ".json")).read_text())

    rows = read("invariants")
    assumptions = read("assumptions")
    plan = read("targets")
    ids = set()
    for row in rows:
        if (
            row["id"] in ids
            or not all(
                row.get(k)
                for k in (
                    "id",
                    "owner",
                    "predicate",
                    "source",
                    "claim",
                    "control",
                    "witness",
                    "evidence",
                )
            )
            or row["target"] not in assumptions
            or row["target"] not in (*TARGETS, "effects", "simulation")
            or row["evidence"]
            not in (
                "specified",
                "model_checked",
                "theorem_proved",
                "implementation_validated",
            )
            or row.get("implementation_proved") is not False
            or not (ROOT / row["source"]).is_file()
            or not (ROOT / ".kiro/specs" / row["owner"] / "requirements.md").is_file()
        ):
            raise ValueError("invalid registry record " + str(row.get("id")))
        if row["evidence"] == "implementation_validated":
            source = (ROOT / row["source"]).read_text()
            for name in row["symbol"].split("."):
                if not re.search(
                    r"(?m)^\s*(?:struct|def)\s+" + re.escape(name) + r"\b", source
                ):
                    raise ValueError(
                        f"Missing implementation symbol {row['symbol']} for {row['id']}"
                    )
        ids.add(row["id"])
    for required in plan["effects"].values():
        if not set(required) <= ids:
            raise ValueError("unknown invariant in effect plan")
    if not rows or any(
        not effects or not set(effects) <= plan["effects"].keys()
        for effects in plan["operations"].values()
    ):
        raise ValueError("Missing obligations or unknown effect in operation")
    return rows, plan


def git(*args):
    return subprocess.check_output(
        ["git", *args], cwd=ROOT, text=True, stderr=subprocess.DEVNULL
    )


def changes():
    try:
        return sorted(
            set(
                (
                    git("diff", "--name-only", "-z", "--no-renames", "HEAD")
                    + git("ls-files", "-z", "--others", "--exclude-standard")
                ).split("\0")
            )
            - {""}
        )
    except (OSError, subprocess.CalledProcessError):
        return ["unknown"]


def select(paths, rows):
    ids = set()
    for path in paths:
        found = {r["id"] for r in rows if r["source"] == path}
        if path.startswith("src/sweet/tasks/"):
            found.update(
                r["id"]
                for r in rows
                if r["target"]
                in ("request", "arena", "jobs", "simulation", "lifecycle")
            )
        if path.startswith(
            ("src/sweet/reactor/", "src/sweet/server/", "src/sweet/http/")
        ):
            found.update(
                r["id"]
                for r in rows
                if r["target"]
                in ("request", "readiness", "http", "pipeline", "lifecycle", "router")
            )
        if path.startswith("src/sweet/memory/"):
            found.update(
                r["id"] for r in rows if r["target"] in ("request", "arena", "smt")
            )
        if path.startswith("src/sweet/postgres/"):
            found.update(
                r["id"]
                for r in rows
                if r["target"] in ("jobs", "lifecycle", "readiness")
            )
        if not found:
            return (
                FULL,
                sorted(r["id"] for r in rows),
                "unknown edge or changed verification input",
            )
        ids.update(found)
    targets = {r["target"] for r in rows if r["id"] in ids}
    if any(p.startswith("src/sweet/tasks/") for p in paths):
        targets.update(["request", "jobs", "arena"])
        ids.update(["INV-M3", "INV-M4", "INV-M5", "INV-M7"])
    # Any source edit can affect a compiled consumer through re-exports.
    if paths:
        targets.update(["native", "effects", "ax"])
    return (
        sorted(targets - {"simulation"}),
        sorted(ids),
        "registered paths and compiled consumers",
    )


def fingerprint():
    h = hashlib.sha256()
    for folder in [
        "src",
        "verification",
        "examples/week2-http-server",
        "examples/week2-tcp-server",
        "tools/sweet",
        "tools/transport",
        ".github/workflows",
        ".kiro/specs/sweet-api-framework",
        ".kiro/specs/experiments",
        ".kiro/specs/sweet-agent-experience",
    ]:
        for p in sorted((ROOT / folder).rglob("*")):
            if (
                set(p.parts) & {"reports", ".lake", "__pycache__", ".ruff_cache"}
                or not p.is_file()
                or p.name == "lake-manifest.json"
            ):
                continue
            data = p.read_bytes()
            if p == HERE / "verification-status.md":
                # Publishing the generated result must not change its own inputs.
                data = data.partition(SNAPSHOT_MARKER.encode())[0]
            h.update(
                str(p.relative_to(ROOT)).encode()
                + b"\0"
                + hashlib.sha256(data).digest()
            )
    for name in [
        "pixi.lock",
        "pixi.toml",
        "scripts/install-deps.sh",
    ]:
        h.update((ROOT / name).read_bytes())
    return h.hexdigest()


def run(name, cmd, timeout):
    start = time.monotonic()
    log = REPORTS / (name + "-gate.log")
    status = "inconclusive"
    with log.open("w") as stream:
        try:
            code = subprocess.run(
                cmd,
                check=False,
                cwd=ROOT,
                stdout=stream,
                stderr=subprocess.STDOUT,
                timeout=timeout,
            ).returncode
            status = "pass" if code == 0 else "inconclusive" if code == 2 else "fail"
        except (OSError, subprocess.TimeoutExpired) as error:
            print(error, file=stream)
    return {
        "log_sha256": hashlib.sha256(log.read_bytes()).hexdigest(),
        "target": name,
        "status": status,
        "seconds": round(time.monotonic() - start, 3),
        "log": str(log.relative_to(ROOT)),
        "argv": cmd,
    }


def verify(profile):
    start = time.monotonic()
    REPORTS.mkdir(exist_ok=True)
    rows, plan = registry()
    paths = changes() if profile == "changed" else []
    commands, ids, reason = (
        select(paths, rows)
        if profile == "changed"
        else (FULL, sorted(r["id"] for r in rows), "full suite")
    )
    if profile == "quick":
        commands = []
        ids = [row["id"] for row in rows if row["target"] == "simulation"]
        reason = "architecture and synthetic regressions with the Mojo CLI"
    report = {
        "schema": 2,
        "profile": profile,
        "inputs_sha256": fingerprint(),
        "paths": paths,
        "invariants": ids,
        "selection": reason,
        "checks": [],
        "refinement_proved": False,
    }
    try:
        report["revision"] = git("rev-parse", "HEAD").strip()
    except (OSError, subprocess.CalledProcessError):
        report["revision"] = None
    report["diagnostics"] = check()
    report["assumptions"] = json.loads((HERE / "registry/assumptions.json").read_text())
    report["impact"] = {
        p: {"selection": part[2], "invariants": part[1]}
        for p in paths
        for part in [select([p], rows)]
    }
    desc = obligations("users.get", plan, rows)
    report["declaration"] = desc
    if desc["fallback"]:
        report["diagnostics"].append(
            {"id": "AX-PORT", "reason": "Unmapped AX provider or operation"}
        )
    count = 10000 if profile in ("extended", "release") else 96
    report["local"] = {
        "simulation": campaign(count),
        "timers": compare(count),
    }
    with tempfile.TemporaryDirectory() as work:
        if profile in ("quick", "changed"):
            report["checks"].append(
                run(
                    "compile",
                    [
                        "pixi",
                        "run",
                        "--locked",
                        "mojo",
                        "build",
                        "-O0",
                        "-I",
                        "src",
                        "tools/sweet/cli.mojo",
                        "-o",
                        work + "/smoke",
                    ],
                    60,
                )
            )
        for name in commands:
            report["checks"].append(run(name, COMMANDS[name], 600))
    report["release_gaps"] = list(plan["release_gaps"])
    if not report["refinement_proved"]:
        gap = "implementation refinement for safety-critical claims"
        if gap not in report["release_gaps"]:
            report["release_gaps"].append(gap)
    if profile == "release":
        audit = audit_stability()
        report["mojo_stability"] = audit
        gap = "Modular stable markers for every required Mojo API and member"
        if gap not in report["release_gaps"]:
            report["release_gaps"].append(gap)
    report["seconds"] = round(time.monotonic() - start, 3)
    report["budget_seconds"] = BUDGETS[profile]
    report["within_budget"] = report["seconds"] <= BUDGETS[profile]
    states = [c["status"] for c in report["checks"]]
    if report.get("mojo_stability", {}).get("status") == "inconclusive":
        states.append("inconclusive")
    if fingerprint() != report["inputs_sha256"]:
        report["inputs_changed"] = True
        states.append("inconclusive")
    if report["diagnostics"] or "fail" in states:
        status = "fail"
    elif "inconclusive" in states:
        status = "inconclusive"
    elif profile == "release" and report["release_gaps"]:
        status = "blocked"
    else:
        status = "pass"
    report["status"] = status
    details = {c["target"]: c["status"] for c in report["checks"]}
    report["coverage"] = {}
    for row in rows:
        target = row["target"]
        if target == "simulation":
            outcome = "pass"
        elif target in TARGETS:
            outcome = details.get("formal", details.get(target, "skipped"))
        else:
            outcome = details.get(target, "skipped")
        records = []
        if outcome == "pass":
            try:
                records = evidence(row, report["local"])
            except (ValueError, OSError, KeyError, IndexError) as err:
                outcome = "fail"
                report["status"] = "fail"
                report["diagnostics"].append({"id": row["id"], "reason": str(err)})
        source = ROOT / row["source"]
        replay = (
            ["python3", "verification/check.py", target]
            if target in TARGETS
            else [
                "verification/sweet",
                "replay",
                "verification/regressions/stale-confirmation.json",
            ]
            if target == "simulation"
            else COMMANDS[target]
        )
        report["coverage"][row["id"]] = {
            "owner": row["owner"],
            "claim": row["claim"],
            "predicate": row["predicate"],
            "control": row["control"],
            "witness": row["witness"],
            "records": records,
            "replay": replay,
            "source": row["source"],
            "validated_symbol": row.get("symbol") if outcome == "pass" else None,
            "source_kind": "implementation" if row.get("symbol") else "mapping only",
            "source_sha256": hashlib.sha256(source.read_bytes()).hexdigest(),
            "implementation_validated": outcome == "pass"
            and row["evidence"] == "implementation_validated",
            "target": target,
            "status": outcome,
            "scope": row["evidence"],
            "implementation_proved": False,
        }
    report["counts"] = {
        key: sum(item["status"] == key for item in report["coverage"].values())
        for key in ("pass", "fail", "inconclusive", "skipped")
    }
    if report.get("inputs_changed"):
        report["coverage"] = {}
        report["counts"] = {"inconclusive": len(rows)}
    status = report["status"]
    summary = [
        "# Verification observations",
        "",
        f"Profile `{profile}` · {status} · inputs `{report['inputs_sha256']}`",
        "",
        "| ID | Check | Run | Scope |",
        "|---|---|---|---|",
    ]
    for name, item in report["coverage"].items():
        summary.append(
            f"| {name} | {item['target']} | {item['status']} | {item['scope']} |"
        )
    summary.extend(
        [
            "",
            "Scope describes registered evidence. A run result covers only the named check. No implementation refinement is proved.",
            "",
            "## Release gaps",
            "",
            *["- " + g for g in report["release_gaps"]],
        ]
    )
    (REPORTS / (profile + "-coverage.md")).write_text("\n".join(summary) + "\n")
    (REPORTS / (profile + ".json")).write_text(
        json.dumps(report, sort_keys=True, indent=2) + "\n"
    )
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    verify_parser = sub.add_parser("verify")
    profiles = verify_parser.add_mutually_exclusive_group(required=True)
    for name in BUDGETS:
        profiles.add_argument(
            "--" + name, dest="profile", action="store_const", const=name
        )
    sim = sub.add_parser("simulate")
    sim.add_argument("--seed", type=int, default=847291)
    sim.add_argument("--scenario", choices=[SCENARIO], default=SCENARIO)
    sim.add_argument("--minimal", action="store_true")
    sim.add_argument("--workers", type=int, choices=[2], default=2)
    sim.add_argument(
        "--virtual-time", help="Synthetic recovery clock budget, e.g. 60s or 500ms"
    )
    sub.add_parser("replay").add_argument("file", type=Path)
    sub.add_parser("effects").add_argument("operation")
    args = parser.parse_args()
    try:
        if args.command == "simulate":
            budget = None
            if args.virtual_time is not None:
                value = args.virtual_time
                if value.endswith("ms"):
                    budget = int(value[:-2])
                elif value.endswith("s"):
                    budget = 1000 * int(value[:-1])
                else:
                    raise ValueError("Use ms or s for --virtual-time")
            result = trace(args.seed, args.minimal, budget)
        elif args.command == "replay":
            result = {"status": "pass", "observed": replay(args.file)}
        elif args.command == "effects":
            rows, plan = registry()
            result = obligations(args.operation, plan, rows)
        else:
            result = verify(args.profile)
    except (
        ValueError,
        KeyError,
        TypeError,
        RecursionError,
        AssertionError,
        OSError,
    ) as err:
        result = {
            "status": "inconclusive" if isinstance(err, OSError) else "fail",
            "reason": str(err),
        }
    print(json.dumps(result, indent=2, sort_keys=True))
    return {"pass": 0, "inconclusive": 2}.get(result.get("status", "pass"), 1)
