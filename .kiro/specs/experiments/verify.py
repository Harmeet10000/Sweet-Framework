"""Run from the repository root with pixi run python .kiro/specs/experiments/verify.py."""

import ctypes
import itertools
import json
import random
import re
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SEED = 1212


def require(ok, evidence):
    if not ok:
        raise AssertionError(evidence)


def run(*args):
    return subprocess.check_output(args, text=True)


def check_graph(observations):
    cases = {
        "valid": None,
        "fixture": None,
        "missing": ("SW101", ["Users", "Db"]),
        "cycle": ("SW102", ["Users", "Db", "Users"]),
        "ambiguous": ("SW103", ["Users", "Db"]),
        "scope": ("SW104", ["Users", "Principal"]),
        "unmapped": ("SW201", ["authenticate", "Denied"]),
    }
    for case, expected in cases.items():
        cmd = [sys.executable, HERE / "contract.py", "--case", case]
        proc = subprocess.run(cmd, check=False, stdout=subprocess.PIPE, text=True)
        report = json.loads(proc.stdout)
        require(proc.returncode == int(bool(expected)), report)
        require(report["version"] == 1, report)
        require(
            report["errors"] == ["Denied", "UserMissing", "ValidationError"], report
        )
        if expected:
            code, path = expected
            (diag,) = report["diagnostics"]
            require(diag["code"] == code and diag["path"] == ["users.get", *path], diag)
            require(diag["fix"], diag)
            observations[case] = diag["code"]
        else:
            require(not report["diagnostics"] and run(*cmd) == proc.stdout, report)
            expected_ports = {"Principal", "Users", "Verifier"}
            if case == "valid":
                expected_ports.add("Db")
                original = report["operation"]
            else:
                require(report["operation"] == original, report)
            require(set(report["providers"]) == expected_ports, report)
            observations[case] = "pass"
    return len(cases)


def simulate(trace, mutant=None):
    # "finish" and "cancel" race to close the original request. Immediately
    # reuse its waiter index for a different request when the winner closes.
    waiter_generation = 1
    submitted_generation = waiter_generation
    cleanups = ["outer", "inner"]
    releases = []
    live = {"write", "commit"}
    notifications = []
    resets = 0
    for event in trace:
        if event in ("finish", "cancel") and waiter_generation == submitted_generation:
            while cleanups:
                releases.append(cleanups.pop())
            resets += 1
            waiter_generation += 1
        if event == "cancel_ack" and mutant == "early_release":
            live.discard("write")
        if event == "commit" and (
            mutant == "no_generation" or waiter_generation == submitted_generation
        ):
            notifications.append(waiter_generation)
        if event in ("write", "commit"):
            if event not in live:
                return "premature release"
            live.remove(event)
    require(not live and resets == 1 and releases == ["inner", "outer"], trace)
    return notifications


def check_lifetimes():
    # A cancel acknowledgement can arrive before or after the target CQE.
    schedules = bad_cancel = bad_slot = 0
    for trace in itertools.permutations(
        ("cancel", "cancel_ack", "write", "commit", "finish")
    ):
        if trace.index("cancel") > trace.index("cancel_ack"):
            continue
        schedules += 1
        closes_at = min(trace.index("finish"), trace.index("cancel"))
        expected = [1] if trace.index("commit") < closes_at else []
        require(simulate(trace) == expected, trace)
        bad_cancel += int(simulate(trace, "early_release") != expected)
        bad_slot += int(simulate(trace, "no_generation") != expected)
    require((schedules, bad_cancel, bad_slot) == (60, 20, 45), "schedule coverage")
    return {
        "schedules": schedules,
        "early_release": bad_cancel,
        "stale_delivery": bad_slot,
    }


def reference(path, is_get, present):
    match = re.fullmatch(rb"/users/([^/]+)", path)
    if not match:
        return 404
    if not is_get:
        return 405
    value = match[1]
    if value == b"me":
        return 204
    if not value.isdigit() or int(value) > 2147483647:
        return 422
    return 200 if int(value) == present else 404


def check_endpoint(tmp):
    src = HERE / "endpoint.mojo"
    obj = tmp / "endpoint.o"
    build = ["mojo", "build", "-O3", "--emit", "object"]
    subprocess.run([*build, src, "-o", obj], check=True)
    undefined = run("nm", "-u", obj)
    asm = run("objdump", "-d", obj)
    require("<route>:" in asm and "<empty_status>:" in asm, asm)
    require(not undefined.strip(), undefined)
    require(not re.search(r"\b(callq?\b|syscall\b|jmpq?\s+\*)", asm), asm)

    lib = tmp / "endpoint.so"
    subprocess.run(["cc", "-shared", "-Wl,-z,defs", obj, "-o", lib], check=True)
    probe = ctypes.CDLL(str(lib))
    word = ctypes.c_ssize_t
    probe.route.argtypes = [ctypes.c_char_p, word, ctypes.c_bool, word]
    probe.route.restype = word
    probe.empty_status.argtypes = [word]
    probe.empty_status.restype = word
    require(probe.empty_status(7) == 404, "empty adapter")
    rng = random.Random(SEED)
    paths = [
        b"",
        b"/",
        b"/other/7",
        b"/users/",
        b"/users/me",
        b"/users/7/x",
        b"/users/7",
        b"/users/007",
        b"/users/2147483647",
        b"/users/2147483648",
        b"/users/" + b"0" * 2040 + b"7",
        b"/users/" + b"9" * 2041,
    ]
    paths.extend(b"/users/" + bytes([i]) for i in range(256))
    paths.extend(
        b"/users/" + bytes(rng.choices(b"0123456789/me_", k=rng.randrange(20)))
        for _ in range(1024)
    )
    count = 0
    for path, is_get, present in itertools.product(
        paths, (True, False), (0, 7, 2147483647)
    ):
        status = probe.route(path, len(path), is_get, present)
        expected = reference(path, is_get, present)
        require(status == expected, (SEED, path, is_get, present, status, expected))
        count += 1

    for name, old, new, diagnostic in [
        ("port", "status(Empty(), id)", "status(7, id)", "trait 'Users'"),
        (
            "failure",
            "return Lookup(User(id))",
            "return Lookup(False)",
            "Type does not exist in Variant",
        ),
    ]:
        mutant = tmp / f"{name}.mojo"
        require(src.read_text().count(old) == 1, old)
        mutant.write_text(src.read_text().replace(old, new))
        proc = subprocess.run(
            [*build, mutant, "-o", tmp / "invalid.o"],
            check=False,
            capture_output=True,
            text=True,
        )
        require(proc.returncode and diagnostic in proc.stderr, proc.stderr or name)
    return {
        "cases": count,
        "seed": SEED,
        "rejected_mutants": 2,
        "external_symbols": 0,
        "calls": 0,
    }


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as folder:
        graph = {}
        results = {
            "toolchain": run("mojo", "--version").strip(),
            "graph_cases": check_graph(graph),
            "graph_observations": graph,
            "lifetime": check_lifetimes(),
            "endpoint": check_endpoint(Path(folder)),
        }
        results["task_header_bytes"] = struct.calcsize("!HHHIQQHQI")
        require(results["task_header_bytes"] == 40, results)
        print(json.dumps(results, indent=2, sort_keys=True))
