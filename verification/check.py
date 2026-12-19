"""Offline verification pilots. Never imported into Sweet or its application builds."""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
CACHE = Path(os.getenv("XDG_CACHE_HOME", Path.home() / ".cache")) / "sweet-formal"
JAR = CACHE / "tla2tools-1.7.4.jar"
LEAN = CACHE / "lean-4.22.0-linux/bin"
JAR_SHA = "936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88"
PILOTS = (
    "request",
    "arena",
    "smt",
    "ring",
    "http",
    "pipeline",
    "timer",
    "jobs",
    "readiness",
    "lifecycle",
    "router",
    "phase0",
)
MODELS = (
    "pipeline",
    "ring",
    "http",
    "request",
    "timer",
    "jobs",
    "readiness",
    "lifecycle",
    "phase0",
)
Z3 = CACHE / "z3-4.15.4"
COMMAND = "python3 verification/check.py"
REPORTS = HERE / "reports"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def run(label, argv, cwd, code=0, marker="", timeout=60):
    """Keep complete stdout/stderr, including expected counterexamples."""
    log = REPORTS / (label + ".log")
    with log.open("w") as stream:
        try:
            status = subprocess.run(
                argv,
                cwd=cwd,
                stdout=stream,
                stderr=subprocess.STDOUT,
                timeout=timeout,
                check=False,
            ).returncode
        except subprocess.TimeoutExpired as exc:
            raise TimeoutError(
                f"{label} exceeded {timeout}s, see {log.relative_to(ROOT)}"
            ) from exc
    text = log.read_text(errors="replace")
    require(
        status == code and marker in text,
        f"{label} exited {status}, expected {code} with {marker!r}. See {log.relative_to(ROOT)}",
    )
    return text


def require_tool(condition, reason):
    if not condition:
        raise OSError(reason)


def locked_mojo_version():
    """The Mojo release `pixi.lock` selects, e.g. '1.3.0'. Never a literal here."""
    versions = set(
        re.findall(
            r"mojo-(\d+\.\d+\.\d+)-release\.conda", (ROOT / "pixi.lock").read_text()
        )
    )
    require_tool(
        len(versions) == 1,
        f"pixi.lock must select exactly one Mojo release, found {sorted(versions)}",
    )
    return versions.pop()


def tools(target):
    versions = {}
    if target in (*MODELS, "all", "doctor"):
        require_tool(
            JAR.is_file() and digest(JAR) == JAR_SHA,
            "Missing or mismatched TLC jar. Run bash verification/setup.sh tlc",
        )
        versions["java"] = run("java", ["java", "-version"], ROOT).splitlines()[0]
        versions["tla2tools"] = "1.7.4"
    if target in ("request", "ring", "readiness", "http", "all", "doctor"):
        versions["mojo"] = (
            run(
                "mojo",
                ["pixi", "run", "--locked", "mojo", "--version"],
                ROOT,
                marker=f"Mojo {locked_mojo_version()}",
            )
            .strip()
            .splitlines()[-1]
        )
    if target in ("arena", "router", "all", "doctor"):
        require_tool(
            (LEAN / "lean").is_file() and (LEAN / "lake").is_file(),
            "Missing Lean. Run bash verification/setup.sh lean",
        )
        versions["lean"] = run(
            "lean", [LEAN / "lean", "--version"], ROOT, marker="4.22.0"
        ).strip()
    if target in ("all", "smt", "doctor"):
        require_tool(
            Z3.is_file()
            and digest(Z3)
            == "44c00197fc576e02775a493dad255a20bb41fa5b4c47378a5f9d090cbc1a25c5",
            "Run bash verification/setup.sh z3",
        )
        versions["z3"] = run("z3", [Z3, "--version"], ROOT, marker="4.15.4").strip()
    return versions


def tlc(work, name, mutation=None):
    folder = work / (name + ("-" + mutation[0] if mutation else ""))
    folder.mkdir()
    for ext in ("tla", "cfg"):
        shutil.copy(HERE / "tla" / f"{name}.{ext}", folder)
    negative = name == "Deadlock" or mutation
    code = 0
    expected = "Model checking completed. No error has been found."
    if mutation:
        key, invariant = mutation
        config = folder / (name + ".cfg")
        old = f"{key} = FALSE"
        require(config.read_text().count(old) == 1, f"Missing control {key}")
        config.write_text(config.read_text().replace(old, f"{key} = TRUE"))
        if key in ("Unfair", "SkipDispatch"):
            code, expected = 13, "Temporal properties were violated"
        else:
            code, expected = 12, f"Invariant {invariant} is violated"
    elif name == "Deadlock":
        code, expected = 11, "Deadlock reached"
    log = run(
        folder.name,
        [
            "java",
            "-XX:+UseParallelGC",
            "-Xmx384m",
            "-jar",
            JAR,
            "-workers",
            "1",
            "-fp",
            "0",
            "-seed",
            "1212",
            name,
        ],
        folder,
        code,
        expected,
    )
    require("Warning:" not in log, f"{folder.name} emitted TLC warning")
    if negative:
        require("State 2:" in log, f"{name} missing counterexample")
        return None
    count = re.search(r"(\d+) distinct states found, 0 states left on queue", log)
    require(count is not None, f"{name} incomplete state exploration")
    return int(count[1]), log


def history(index):
    sequence = []
    while index:
        index, operation = divmod(index - 1, 3)
        sequence.append(("put(1)", "put(2)", "take")[operation])
    return sequence[::-1]


def observations(log):
    expected = {}
    for key, result, drops, values in re.findall(
        r'^<<"SWEET", (\d+), (\d+), (\d+), <<([12, ]*)>>>>$', log, re.MULTILINE
    ):
        contents = [int(x) for x in values.split(", ")] if values else []
        require(int(key) not in expected, f"duplicate model row {key}")
        expected[int(key)] = [
            int(result),
            int(drops),
            len(contents),
            *contents,
            *([0] * (2 - len(contents))),
        ]
    return expected


def compare(expected, stdout):
    lines = stdout.splitlines()
    require(
        len(lines) == len(expected),
        f"Mojo emitted {len(lines)} rows, expected {len(expected)}",
    )
    for index, line in enumerate(lines):
        actual = list(map(int, line.split()))
        wanted = [index, *expected[index]]
        require(
            actual == wanted,
            f"history {index} {history(index)} expected {wanted}, got {actual}",
        )


def ring(work):
    states, log = tlc(work, "Ring")
    expected = observations(log)
    require(
        states == 9841 and set(expected) == set(range(9841)),
        "Expected every history through depth 8, including the empty history",
    )
    tlc(work, "Ring", ("AliasFull", "Agreement"))
    publication, checks = tlc(work, "Publication")
    require(
        publication == 137 and "Finished checking temporal properties" in checks,
        "Expected 137 publication states and a completed liveness check",
    )
    tlc(work, "Publication", ("EarlyPublish", "Published"))
    tlc(work, "Publication", ("Unfair", "HeadRetires"))
    exe = work / "queue"
    run(
        "queue-build",
        [
            "pixi",
            "run",
            "--locked",
            "mojo",
            "build",
            "-I",
            "src",
            HERE / "replay/queue.mojo",
            "-o",
            exe,
        ],
        ROOT,
    )
    compare(expected, run("queue", [exe], work))
    return {
        "bounded_states": states,
        "sequential_histories": len(expected),
        "publication_states": publication,
        "controls": [
            "full/empty alias",
            "early publication",
            "missing release fairness",
        ],
        "capacity": 2,
        "depth": 8,
        "implementation": "LogQueue(drop_on_full=True), sequential only",
    }


def project_http(work, framing, headers):
    observations = {}
    for need, cursor, available, done in re.findall(
        r'^<<"FRAME", (\d+), (\d+), (\d+), (\d+)>>$', framing, re.MULTILINE
    ):
        if cursor == available or done == "1":
            key = "F" + need + available
            require(key not in observations, "ambiguous model cursor")
            observations[key] = [int(cursor), int(done), max(0, int(cursor) - 1)]
    for fields, rejected in re.findall(
        r'^<<"FIELDS", <<([LT", ]*)>>, (\d+)>>$', headers, re.MULTILINE
    ):
        key = "H" + "".join(re.findall("[LT]", fields))
        require(key not in observations, "ambiguous header projection")
        observations[key] = [int(rejected)]
    require(
        len(observations) == 25 and "HTL" in observations and "F13" in observations,
        "missing HTTP read or field observation",
    )
    exe = work / "http"
    run(
        "http-build",
        [
            "pixi",
            "run",
            "--locked",
            "mojo",
            "build",
            "-I",
            "src",
            HERE / "replay/http.mojo",
            "-o",
            exe,
        ],
        ROOT,
    )
    lines = run("http-replay", [exe, *observations], work).splitlines()
    require(len(lines) == len(observations), "incomplete HTTP replay")
    for key, line in zip(observations, lines, strict=True):
        observed, *values = line.split()
        require(
            observed == key and list(map(int, values)) == observations[key],
            f"HTTP {key} expected {observations[key]}, got {line}",
        )
    return len(lines)


def pipeline(work):
    states, log = tlc(work, "Pipeline")
    require(states == 417, "Review changed pipeline bounds")
    for witness in (
        "suffix_during_short_write",
        "both_responses_sent",
        "disconnect_during_write",
    ):
        require(witness in log, f"Missing pipeline witness {witness}")
    tlc(work, "Pipeline", ("DropSuffix", "ExactPrefix"))
    tlc(work, "Pipeline", ("Overwrite", "Ordered"))
    return {"bounded_states": states, "controls": ["DropSuffix", "Overwrite"]}


def http(work):
    states, _ = tlc(work, "HttpBoundary")
    require(states == 147, "Review changed HTTP bounds or transition coverage")
    tlc(work, "HttpBoundary", ("LosePrefix", "FirstBoundary"))
    header_states, header_log = tlc(work, "Headers")
    require(
        header_states == 7 and "rejected_conflict" in header_log,
        "missing framing conflict",
    )
    tlc(work, "Headers", ("AcceptConflict", "Unique"))
    framing, log = tlc(work, "HttpFraming")
    require(framing == 48 and "body_then_suffix" in log, "missing body boundary")
    tlc(work, "HttpFraming", ("StopAtHead", "Boundary"))
    return {
        "bounded_states": states,
        "header_states": header_states,
        "controls": ["lost prefix", "stop at head", "conflicting lengths"],
        "framing_states": framing,
        "scope": "whole head token, 0–3 body bytes and one suffix token, L/T pairs",
        "implementation": "RequestParser.consume",
        "native_observations": project_http(work, log, header_log),
    }


def arena(work):
    project = work / "lean"
    shutil.copytree(
        HERE / "lean",
        project,
        ignore=shutil.ignore_patterns(".lake", "lake-manifest.json"),
    )
    run("lake", [LEAN / "lake", "build"], project)
    audit = run("audit", [LEAN / "lake", "env", "lean", "Audit.lean"], project)
    goals = [
        "reserve_live",
        "reset_invalidates",
        "reuse_invalidates",
        "prior_preserved",
        "failure_atomic",
        "retirement_guard",
        "dispatch_safe",
        "foreign_rejected",
        "exhausted",
        "retirement_witness",
        "reuse_witness",
    ]
    require(
        len(audit.strip().splitlines()) == len(goals), "Unexpected Lean audit inventory"
    )
    for goal in goals:
        require(
            f"'Sweet.{goal}' does not depend on any axioms" in audit,
            f"Missing or untrusted theorem {goal}. See reports/audit.log",
        )
    lifetime = project / "Sweet/Lifetime.lean"
    original = lifetime.read_text()
    require(original.count("a.borrowers = 0 ∧ a.active") == 1, "Missing borrower guard")
    lifetime.write_text(
        original.replace(
            "a.borrowers = 0 ∧ a.active", "a.borrowers = a.borrowers ∧ a.active"
        )
    )
    rejected = run(
        "live-borrow",
        [LEAN / "lake", "env", "lean", "Sweet/Lifetime.lean"],
        project,
        1,
        "error:",
    )
    require(
        "a.borrowers = 0" in rejected and "a.borrowers = a.borrowers" in rejected,
        "Unexpected guard failure in live-borrow.log",
    )
    lifetime.write_text(original)
    source = project / "Sweet/Arena.lean"
    require("epoch := a.epoch + 1" in source.read_text(), "Missing stale epoch control")
    source.write_text(
        source.read_text().replace("epoch := a.epoch + 1", "epoch := a.epoch")
    )
    rejection = run(
        "stale-epoch",
        [LEAN / "lean", "Sweet/Arena.lean"],
        project,
        1,
        "error: Application type mismatch",
    )
    require(
        "a.epoch.succ" in rejection and "(reset a).epoch" in rejection,
        "Unexpected failure mode in reports/stale-epoch.log",
    )
    return {
        "theorems": goals,
        "controls": ["stale-epoch", "live-borrow"],
        "implementation": None,
    }


def router(work):
    project = work / "trie"
    shutil.copytree(
        HERE / "lean",
        project,
        ignore=shutil.ignore_patterns(".lake", "lake-manifest.json"),
    )
    run("router-build", [LEAN / "lake", "build", "Sweet.Router"], project)
    audit = run(
        "router-audit", [LEAN / "lake", "env", "lean", "RouterAudit.lean"], project
    )
    goals = ["registered", "lookup_bound", "sibling_preserved", "two_byte_hit"]
    require(
        audit.strip().splitlines()
        == [f"'Sweet.Router.{g}' does not depend on any axioms" for g in goals],
        "Unexpected router proof or axiom dependency",
    )
    source = project / "Sweet/Router.lean"
    original = source.read_text()
    for control, before, after, expected in [
        (
            "WrongBranch",
            "then updated else child t k",
            "then child t k else updated",
            "(lookup (child t b) rest).fst",
        ),
        ("ExtraVisit", "result.2 + 1", "result.2 + 2", "Nat.succ_le_succ"),
    ]:
        require(original.count(before) == 1, "Missing router control")
        source.write_text(original.replace(before, after))
        failure = run(
            control, [LEAN / "lean", "Sweet/Router.lean"], project, 1, "type mismatch"
        )
        require(expected in failure, "Unexpected router failure " + control)
    return {
        "theorems": goals,
        "controls": ["WrongBranch", "ExtraVisit"],
        "scope": "Uncompressed byte trie. Unit cost per child selection.",
        "implementation": None,
    }


def smt(work):
    log = run("allocation", [Z3, HERE / "smt/allocation.smt2"], work)
    require(
        log.splitlines()[:3] == ["unsat", "sat", "sat"] and "(count #x" in log,
        "Missing proof, accepted witness or overflow control",
    )
    extra = {}
    for name, expected in (
        ("handle", ["unsat", "unsat", "sat", "sat", "sat"]),
        ("authz_filter", ["unsat", "sat", "sat", "sat"]),
        ("stratify", ["sat", "unsat", "unsat", "sat"]),
        ("allocation_padded", ["unsat", "sat", "sat"]),
    ):
        out = run(name, [Z3, HERE / f"smt/{name}.smt2"], work).splitlines()
        require(out == expected, f"{name} expected {expected}, got {out}")
        extra[name] = out
    return {
        "layout": "u64 offsets, alignment 16, stride 8",
        "reference_bits": 128,
        "counterexample": log.split("sat\n")[-1].strip(),
        "phase0_smt": extra,
    }


def phase0(work):
    specs = (
        (
            "Seqlock",
            131,
            "seqlock_wrapped_and_validated",
            [("MutantNoPostCheck", "NoTornRead"), ("MutantNoBump", "NoTornRead")],
        ),
        (
            "ParkSafety",
            60,
            "park_reset_invalidated_old_ticket",
            [
                ("MutantDropBorrowGuard", "NoStaleOrBorrowedReset"),
                ("MutantEpochAfterCleanup", "NoStaleOrBorrowedReset"),
                ("MutantWrapBorrowers", "NoStaleOrBorrowedReset"),
            ],
        ),
        (
            "AuthzOrder",
            20,
            "lfp_converged_ab_allow",
            [("MutantInProgressMemo", "OrderIndependentLFP")],
        ),
        (
            "AuthzSnapshot",
            7,
            "commit_visible_denied_revoked_bob",
            [("MutantAllocAsToken", "NoNewEnemy")],
        ),
        (
            "BodyLease",
            16,
            "bodylease_reused_and_fenced",
            [
                ("MutantDropSlabEpoch", "BodyLeaseSafe"),
                ("MutantDropConsumerGen", "BodyLeaseSafe"),
                ("MutantDualFinalizer", "BodyLeaseSafe"),
            ],
        ),
        (
            "Upgrade",
            17,
            "clean_ws_pipelined_frame_consumed",
            [("MutantStopAtHead", "NoUpgradeSmuggling")],
        ),
        (
            "PullRelease",
            5,
            "pull_release_drained_and_reborrowed",
            [
                ("MutantPoolBeforeReady", "PullReleaseSafe"),
                ("MutantReuseOnEagain", "PullReleaseSafe"),
            ],
        ),
        (
            "IdempotencyFence",
            10,
            "fenced_zombie_worker_a_after_b_completed",
            [
                ("MutantDropFencing", "NoDuplicateChargeOrStaleCommit"),
                ("MutantReleaseAmbiguous", "NoDuplicateChargeOrStaleCommit"),
            ],
        ),
    )
    summary = {}
    for name, expected_states, witness, controls in specs:
        tla_src = (HERE / f"tla/{name}.tla").read_text()
        inv_block = re.sub(r"\\\*.*", "", tla_src.split("Spec ==", 1)[-1])
        require(
            not re.search(r"\bMutant\w*\b", inv_block),
            f"{name}.tla references Mutant constant after Spec ==",
        )
        states, log = tlc(work, name)
        require(
            states == expected_states and witness in log,
            f"{name} expected {expected_states} states with {witness}, got {states}",
        )
        for control in controls:
            tlc(work, name, control)
        summary[name] = {
            "bounded_states": states,
            "witness": witness,
            "controls": [c[0] for c in controls],
            "implementation": None,
        }
    return summary


def lifecycle(work, name, bound, witness, controls):
    states, log = tlc(work, name)
    require(
        states == bound
        and witness in log
        and "Finished checking temporal properties" in log,
        f"{name} missing witness, coverage or progress",
    )
    for control in controls:
        tlc(work, name, control)
    return {
        "bounded_states": states,
        "witness": witness,
        "controls": controls,
        "implementation": None,
    }, log


def timer(work):
    return lifecycle(
        work, "Timer", 98, "late_dispatch", [("SkipDispatch", "Eventually")]
    )[0]


def jobs(work):
    result, log = lifecycle(
        work,
        "Jobs",
        22,
        "recovered_stale",
        [("AcceptOld", "Lease"), ("ReuseUnknown", "Isolation")],
    )
    for marker in ("failed_then_retried", "uncertain_rollback"):
        require(marker in log, f"Missing transaction witness {marker}")
    return result


def shutdown(work):
    result, log = lifecycle(
        work,
        "Lifecycle",
        21,
        "drained_retry",
        [
            ("ForwardCleanup", "Order"),
            ("DestroyBusy", "Lifetime"),
            ("FreshDeadline", "Deadline"),
            ("ReplayConsumed", "Replay"),
        ],
    )
    for marker in ("partial_start", "busy_drain"):
        require(marker in log, f"Missing lifecycle witness {marker}")
    return result


def readiness(work):
    result, log = lifecycle(
        work,
        "Readiness",
        48,
        '<<"READY", <<1, 3, 4, 1>>, 2, 2>>',
        [("AcceptStale", "NoStale"), ("SkipTail", "Complete")],
    )
    rows = {}
    for trace, sent, state in re.findall(
        r'^<<"READY", <<([1-5, ]*)>>, (\d+), (\d+)>>$', log, re.MULTILINE
    ):
        key = trace.replace(", ", "")
        require(key not in rows, "duplicate readiness projection")
        rows[key] = [int(sent), int(state)]
    require(
        len(rows) == 48 and "" in rows and "15" in rows, "missing readiness history"
    )
    exe = work / "readiness"
    run(
        "readiness-build",
        [
            "pixi",
            "run",
            "--locked",
            "mojo",
            "build",
            "-I",
            "src",
            HERE / "replay/readiness.mojo",
            "-o",
            exe,
        ],
        ROOT,
    )
    actual = run("readiness-replay", [exe, *rows], work).splitlines()
    require(len(actual) == len(rows), "incomplete readiness observations")
    for i, (key, row) in enumerate(rows.items(), 1):
        require(
            list(map(int, actual[i - 1].split())) == [i, *row],
            f"readiness {key} expected {row}, got {actual[i - 1]}",
        )
    return dict(
        result, implementation="current + WriteProgress.advance", histories=len(rows)
    )


def request(work):
    result, log = lifecycle(
        work,
        "Request",
        278,
        '<<"REQUEST", <<2, 8, 7, 5, 6>>',
        [
            ("EarlyRelease", "Retirement"),
            ("IgnoreEpoch", "Delivery"),
            ("DoubleCleanup", "Once"),
            ("BorrowJob", "Owned"),
        ],
    )
    rows = {}
    for line in log.splitlines():
        if line.startswith('<<"REQUEST"'):
            trace, values = (
                line.removeprefix('<<"REQUEST", <<').removesuffix(">>").split(">>, ")
            )
            key = trace.replace(", ", "")
            require(key not in rows, "duplicate request history")
            rows[key] = list(map(int, values.split(", ")))
    require(len(rows) == 278 and "" in rows, "incomplete request history coverage")
    require(
        {"1", "2", "4", "27", "28", "28756"} <= rows.keys(),
        "missing cancellation, reuse or shutdown witness",
    )
    exe = work / "request"
    run(
        "request-build",
        [
            "pixi",
            "run",
            "--locked",
            "mojo",
            "build",
            HERE / "replay/request.mojo",
            "-o",
            exe,
        ],
        ROOT,
    )
    actual = run("request-replay", [exe, *rows], work).splitlines()
    require(len(actual) == len(rows), "incomplete request replay")
    for i, (key, row) in enumerate(rows.items(), 1):
        require(
            list(map(int, actual[i - 1].split())) == [i, *row],
            f"request {key} expected {row}, got {actual[i - 1]}",
        )
    return dict(result, mojo_fixture_histories=len(rows))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "target", choices=(*PILOTS, "doctor", "all"), default="all", nargs="?"
    )
    target = parser.parse_args().target
    REPORTS.mkdir(exist_ok=True)
    report = {
        "schema": 1,
        "target": target,
        "replay": f"{COMMAND} {target}",
        "results": {},
        "refinement_proved": False,
    }
    checks = {
        "request": request,
        "arena": arena,
        "smt": smt,
        "ring": ring,
        "http": http,
        "pipeline": pipeline,
        "timer": timer,
        "jobs": jobs,
        "readiness": readiness,
        "lifecycle": shutdown,
        "router": router,
        "phase0": phase0,
    }
    try:
        report["tools"] = tools(target)
        inputs = [HERE / "check.py", ROOT / "pixi.lock", ROOT / "pixi.toml"]
        for pattern in (
            "smt/*.smt2",
            "tla/*.cfg",
            "tla/*.tla",
            "replay/*.mojo",
            "lean/Sweet/*.lean",
            "lean/*.lean",
            "lean/lakefile.toml",
            "lean/lean-toolchain",
        ):
            inputs.extend(HERE.glob(pattern))
        inputs.extend((ROOT / "src/sweet").rglob("*.mojo"))
        fingerprint = hashlib.sha256()
        for path in sorted(inputs):
            fingerprint.update(f"{path.relative_to(ROOT)} {digest(path)}\n".encode())
        report["inputs_sha256"] = fingerprint.hexdigest()
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            if target in ("all", *MODELS):
                tlc(work, "Deadlock")
                report["deadlock_control"] = "detected"
            for name, check in checks.items():
                if target in (name, "all"):
                    report["results"][name] = check(work)
        report["status"] = "pass"
        code = 0
    except (OSError, ValueError) as exc:
        code = 2 if isinstance(exc, OSError) else 1
        report.update(status="inconclusive" if code == 2 else "fail", reason=str(exc))
    text = json.dumps(report, sort_keys=True, indent=2)
    (REPORTS / f"{target}.json").write_text(text + "\n")
    print(text)
    return code


if __name__ == "__main__":
    sys.exit(main())
