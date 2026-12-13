"""Translate a pinned TLC witness into a bounded data-only Mojo replay."""

import argparse
import hashlib
import json
import os
import random
import re
import subprocess
import sys
import tempfile
from pathlib import Path

from ax import HERE, ROOT, digest, encode, require

CACHE = Path(os.getenv("XDG_CACHE_HOME", Path.home() / ".cache")) / "sweet-formal"
JAR = CACHE / "tla2tools-1.7.4.jar"
JAR_SHA = "936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88"
EVENTS = ("timeout", "write_done")
REPORTS = HERE / "reports"


def run(args, cwd, expected=0):
    proc = subprocess.run(
        args, cwd=cwd, capture_output=True, text=True, check=False, timeout=60
    )
    if proc.returncode != expected:
        print((proc.stderr or proc.stdout)[-1500:], file=sys.stderr)
        raise ValueError(
            f"{Path(args[0]).name} exit {proc.returncode}, expected {expected}"
        )
    return proc.stdout


def build(source, out, *extra):
    run(
        [
            "pixi",
            "run",
            "--locked",
            "mojo",
            "build",
            "-I",
            source.parent,
            *extra,
            source,
            "-o",
            out,
        ],
        ROOT,
    )


def trace(events):
    require(
        len(events) == 2 and sorted(events) == sorted(EVENTS),
        "SW502 incomplete or unknown schedule",
    )
    body = {
        "version": 1,
        "operation": "users.get",
        "invariant": "AX-WAITER",
        "scenario": "pending-write",
        "slot": 17,
        "generation": 1,
        "model": digest(
            (HERE / "Waiter.tla").read_text() + (HERE / "Waiter.cfg").read_text()
        ),
        "events": [{"seq": i, "kind": kind} for i, kind in enumerate(events, 1)],
    }
    return {**body, "sha256": digest(encode(body))}


def validate(data):
    names = [e["kind"] for e in data["events"]]
    require(
        encode(data) == encode(trace(names)),
        "SW502 stale, corrupt or unsupported trace",
    )
    return names


def witness(tmp):
    require(
        hashlib.sha256(JAR.read_bytes()).hexdigest() == JAR_SHA, "TLC checksum mismatch"
    )
    REPORTS.mkdir(exist_ok=True)
    for broken in (False, True):
        folder = tmp / ("broken" if broken else "correct")
        folder.mkdir()
        config = (HERE / "Waiter.cfg").read_text()
        if broken:
            config = config.replace(
                "IgnoreGeneration = FALSE", "IgnoreGeneration = TRUE"
            )
        (folder / "Waiter.cfg").write_text(config)
        (folder / "Waiter.tla").write_bytes((HERE / "Waiter.tla").read_bytes())
        log = run(
            [
                "java",
                "-XX:+UseParallelGC",
                "-Xmx256m",
                "-jar",
                JAR,
                "-workers",
                "1",
                "-fp",
                "0",
                "-seed",
                "1212",
                "Waiter",
            ],
            folder,
            12 if broken else 0,
        )
        (REPORTS / (folder.name + ".log")).write_text(log)
        if not broken:
            require(
                "No error has been found" in log and "0 states left on queue" in log,
                "TLC did not finish",
            )
    require("Invariant OriginalOnly is violated" in log, "wrong mutant failure")
    names = re.findall(r'event = "(\w+)"', log)
    require(
        names == ["init", "timeout", "write_done"]
        and re.findall(r"delivered = (\d+)", log) == ["0", "0", "2"],
        "unexpected witness",
    )
    data = trace(names[1:])
    (REPORTS / "waiter.json").write_text(encode(data) + "\n")
    return data


def replay(exe, data):
    schedule = validate(data)
    actual = {
        mode: run([exe, mode, *schedule], exe.parent).strip()
        for mode in ("mutant", "fixed")
    }
    correct = "ok 2 0 0" if schedule[0] == "timeout" else "ok 2 0 1"
    expected = "stale_delivery 2" if schedule[0] == "timeout" else correct
    require(actual == {"mutant": expected, "fixed": correct}, "unexpected Mojo replay")
    return actual


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["counterexample", "simulate", "replay"])
    parser.add_argument("--seed", type=int, default=1212)
    parser.add_argument("--file", type=Path, default=REPORTS / "waiter.json")
    args = parser.parse_args()
    try:
        with tempfile.TemporaryDirectory() as td:
            tmp = Path(td)
            if args.mode == "counterexample":
                data = witness(tmp)
            elif args.mode == "simulate":
                names = list(EVENTS)
                random.Random(args.seed).shuffle(names)
                data = trace(names)
            else:
                with args.file.open("rb") as stream:
                    raw = stream.read(4097)
                require(len(raw) <= 4096, "SW502 oversize trace")
                data = json.loads(raw)
                validate(data)
                require(
                    raw.strip() == encode(data).encode(), "SW502 noncanonical input"
                )
            exe = tmp / "replay"
            build(HERE / "replay.mojo", exe)
            print(encode({"version": 1, "trace": data, "result": replay(exe, data)}))
    except (
        TypeError,
        ValueError,
        OSError,
        KeyError,
        RecursionError,
        subprocess.TimeoutExpired,
    ):
        print(encode({"version": 1, "error": "invalid trace or verifier failure"}))
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
