"""Collect negative API evidence. Only a separate marker review can admit a feature."""

import json
import re
import subprocess
import tempfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MOJO = ["pixi", "run", "--locked", "mojo"]
TARGETS = (
    "examples/week2-http-server/main.mojo",
    "examples/week2-tcp-server/main.mojo",
    "tools/transport/main.mojo",
    "tools/sweet/cli.mojo",
    ".kiro/specs/experiments/endpoint.mojo",
    "verification/replay/readiness.mojo",
)
WARNING = re.compile(
    r"^(.+?:\d+:\d+): warning: use of unstable API '([^']+)'", re.MULTILINE
)


def audit():
    report = {"status": "review_required", "targets": {}}
    try:
        report["compiler"] = subprocess.check_output(
            [*MOJO, "--version"],
            cwd=ROOT,
            text=True,
            stderr=subprocess.STDOUT,
            timeout=60,
        ).strip()
        with tempfile.TemporaryDirectory() as tmp:
            for i, path in enumerate(TARGETS):
                cmd = [
                    *MOJO,
                    "build",
                    "--warn-on-unstable-apis",
                    "-I",
                    "src",
                    "--emit",
                    "object",
                    path,
                    "-o",
                    str(Path(tmp) / f"{i}.o"),
                ]
                log = subprocess.check_output(
                    cmd, cwd=ROOT, text=True, stderr=subprocess.STDOUT, timeout=240
                ).replace(str(ROOT) + "/", "")
                hits = WARNING.findall(log)
                if len(hits) != log.count("warning: use of unstable API"):
                    raise ValueError(f"Unrecognized stability diagnostic in {path}")
                counts = Counter(name for _, name in hits)
                first = {}
                for location, name in hits:
                    first.setdefault(name, location)
                report["targets"][path] = {
                    "warnings": len(hits),
                    "by_name": dict(counts),
                    "first_use": first,
                }
                if hits:
                    report["status"] = "blocked"
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        report.update(status="inconclusive", reason=str(error))
        if isinstance(error, subprocess.CalledProcessError):
            report["diagnostic"] = error.output[-2000:]
    return report


if __name__ == "__main__":
    result = audit()
    print(json.dumps(result, sort_keys=True, indent=2))
    raise SystemExit(2 if result["status"] == "inconclusive" else 1)
