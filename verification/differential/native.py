"""Compare vendor-free native builds to a minimal binary on the same toolchain."""

import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MOJO = ["pixi", "run", "--locked", "mojo"]
LOADER = "/lib64/ld-linux-x86-64.so.2"


def run(*args):
    return subprocess.run(
        args, check=True, stdout=subprocess.PIPE, text=True, timeout=120
    ).stdout


def inspect(binary, link_map):
    direct = sorted(
        set(re.findall(r"Shared library: \[(.*?)\]", run("readelf", "-d", binary)))
    )
    # GNU ld writes one LOAD line for each input. Only the compiler's own
    # temporary archive varies by invocation. Preserve system paths.
    inputs = []
    for line in link_map.read_text().splitlines():
        if line.startswith("LOAD "):
            path = Path(line[5:].strip())
            if re.fullmatch(r"mojo_archive-[0-9a-fA-F]+\.a", path.name):
                inputs.append("<compiler archive>")
            else:
                inputs.append(str(path.resolve()))
    if not direct or inputs.count("<compiler archive>") != 1:
        raise ValueError(f"SW301 incomplete ELF or link map for {binary.name}")
    listing = run(LOADER, "--list", binary)
    resolved = {}
    for name, path in re.findall(r"^\s*(\S+) => (/.+?) \(0x", listing, re.MULTILINE):
        obj = Path(path).resolve()
        resolved[name] = [str(obj), hashlib.sha256(obj.read_bytes()).hexdigest()]
    if not set(direct) <= resolved.keys() or "not found" in listing:
        raise ValueError(f"SW301 unresolved dependency of {binary.name}")
    return {"direct": direct, "link_inputs": sorted(inputs), "resolved": resolved}


def observed_loads(binary, work, *args):
    result = subprocess.run(
        [binary, *args],
        cwd=work,
        text=True,
        capture_output=True,
        timeout=30,
        env={**os.environ, "LD_DEBUG": "files"},
        check=True,
    )
    names = set(re.findall(r"file=(\S+) \[\d+\];\s+generating link map", result.stderr))
    if not names:
        raise ValueError("SW301 unavailable loader trace")
    return sorted(names)


def main():
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder)
        for relative in (
            "src",
            "tools/sweet",
            "tools/transport",
            "examples/week2-http-server",
            "examples/week2-tcp-server",
        ):
            shutil.copytree(ROOT / relative, work / relative)
        (work / "baseline.mojo").write_text('def main():\n    print("baseline")\n')

        def inventory(source, name):
            binary = work / name
            link_map = work / (name + ".map")
            run(
                *MOJO,
                "build",
                "-I",
                work / "src",
                work / source,
                "-Xlinker",
                "-Map=" + str(link_map),
                "-o",
                binary,
            )
            return inspect(binary, link_map)

        baseline = inventory("baseline.mojo", "baseline")
        observed = observed_loads(work / "baseline", work)
        products = {}
        for name, source in [
            ("http", "examples/week2-http-server/main.mojo"),
            ("tcp", "examples/week2-tcp-server/main.mojo"),
            ("cli", "tools/sweet/cli.mojo"),
            ("transport", "tools/transport/main.mojo"),
        ]:
            actual = inventory(source, name)
            for key in baseline:
                if baseline[key] != actual[key]:
                    raise ValueError(f"SW301 {source} changed {key}: {actual[key]}")
            products[name] = actual
        trace = observed_loads(work / "cli", work, "check", "--json")
        if trace != observed:
            raise ValueError(
                f"SW301 tools/sweet/cli.mojo changed loader trace: {trace}"
            )
        print(
            json.dumps(
                {
                    "target": "linux-64",
                    "compiler": run(*MOJO, "--version").strip(),
                    "baseline": baseline,
                    "products": products,
                    "loader_trace": {"scope": "CLI check only", "objects": trace},
                    "complete_runtime_audit": False,
                },
                sort_keys=True,
            )
        )


if __name__ == "__main__":
    main()
