"""Publish a checked snapshot from the latest full local verification profile."""

import argparse
import hashlib
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0, str(ROOT / "verification"))

from tooling.evidence import evidence
from tooling.gate import REPORTS, fingerprint, registry

MARKER = "<!-- CURRENT-EVIDENCE -->"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def summarize(profile):
    rows, plan = registry()
    report = json.loads((REPORTS / f"{profile}.json").read_text())
    require(
        report["schema"] == 2 and report["profile"] == profile, "Unexpected profile"
    )
    require(
        report["status"] in ("pass", "blocked") and not report["diagnostics"],
        "No complete run",
    )
    require(report["inputs_sha256"] == fingerprint(), "Stale working inputs")
    require(report["release_gaps"] == plan["release_gaps"], "Review release register")
    checks = {item["target"]: item for item in report["checks"]}
    require(
        checks.keys() == {"formal", "native", "effects", "ax"},
        "Expected a complete run",
    )
    for key, check in checks.items():
        require(
            check["status"] == "pass"
            and check["log_sha256"] == digest(REPORTS / f"{key}-gate.log"),
            f"Missing or replaced {key} output. Rerun the requested profile",
        )
    formal = json.loads((REPORTS / "formal-gate.log").read_text())["results"]
    data = report["coverage"]
    require(set(data) == {r["id"] for r in rows}, "Changed claim denominator")
    for row in rows:
        result = data[row["id"]]
        require(
            result["status"] == "pass"
            and result["scope"] == row["evidence"]
            and result["predicate"] == row["predicate"]
            and result["records"] == evidence(row, report["local"])
            and result["source_sha256"] == digest(ROOT / row["source"])
            and result["validated_symbol"] == row.get("symbol")
            and result["implementation_validated"] == bool(row.get("symbol"))
            and not result["implementation_proved"],
            f"Unconfirmed evidence for {row['id']}",
        )
    total = len(rows)
    inventory = (HERE / "verification-status.md").read_text().split(MARKER)[0]
    components = [
        line.split("|")[3].strip()
        for line in inventory.splitlines()
        if line.startswith("| ") and line.split("|")[1].strip().isdigit()
    ]
    require(len(components) == 12, "Review changed component denominator")
    planned = sum(entry.startswith("**planned**") for entry in components)

    def metric(label, count):
        return f"| {label} | {count}/{total} | {100 * count / total:.1f}% |"

    lines = [
        "## Generated evidence snapshot",
        "",
        f"Profile `{profile}` returned **{report['status']}**. Input digest `{report['inputs_sha256']}`.",
        "",
        "**Warning**  No production refinement proof is present. The release register has "
        + str(len(report["release_gaps"]))
        + " open items.",
        "",
        "The denominator includes every registered claim, even while release is blocked. Categories overlap. The component inventory above is separate. This table measures registered claims only.",
        "",
        "| Evidence | Claims | Share |",
        "|---|---:|---:|",
        metric("Registered contract", total),
        metric(
            "Bounded TLC model",
            sum(
                r["target"] in formal and "bounded_states" in formal[r["target"]]
                for r in rows
            ),
        ),
        metric("Lean theorem", sum(r["target"] in ("arena", "router") for r in rows)),
        metric("Z3 layout", sum(r["target"] == "smt" for r in rows)),
        metric("Named implementation symbol", sum(bool(r.get("symbol")) for r in rows)),
        metric(
            "Implementation replay",
            sum(r["implementation_validated"] for r in data.values()),
        ),
        metric("Checked refinement", 0),
        "",
        f"Components with at least one formal artifact listed in the inventory cover {len(components) - planned}/{len(components)}. {planned} first models remain pending, including deferred adapters. A model alone gives no component-wide guarantee.",
        "",
        "### Target assumptions",
        "",
        "| Target | Observed bound or proof count | Assumption |",
        "|---|---|---|",
    ]
    for key, result in sorted(formal.items()):
        counts = [
            f"{k.replace('_', ' ')} {v}" for k, v in result.items() if type(v) is int
        ]
        if "theorems" in result:
            counts.append(f"{len(result['theorems'])} audited goals")
        lines.append(f"| {key} | {', '.join(counts)} | {report['assumptions'][key]} |")
    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile", choices=("pr", "extended", "release"))
    parser.add_argument("--publish", action="store_true")
    args = parser.parse_args()
    try:
        summary = summarize(args.profile)
        if args.publish:
            path = HERE / "verification-status.md"
            original = path.read_text()
            require(original.count(MARKER) == 1, "Missing snapshot marker")
            text = original.split(MARKER)[0] + MARKER + "\n\n" + summary
            tmp = path.with_suffix(".md.tmp")
            tmp.write_text(text)
            tmp.replace(path)
        print(summary, end="")
    except (ValueError, KeyError, OSError, TypeError) as err:
        sys.exit(f"Evidence unavailable: {err}")


if __name__ == "__main__":
    main()
