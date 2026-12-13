"""Data-only pilot, separate from production capture. Two workers and one owned job."""

import hashlib
import json
from pathlib import Path
from random import Random

from simulation.virtual import timeline

SCENARIO = "task-commit-after-disconnect"
REGRESSION = (
    Path(__file__).resolve().parents[1] / "regressions" / "stale-confirmation.json"
)
AFTER = {
    "submit": set(),
    "disconnect": {"submit"},
    "reuse": {"disconnect"},
    "confirm": {"reuse"},
    "write": {"submit"},
    "release": {"write"},
    "cancel_ack": {"disconnect"},
    "lease": {"confirm"},
    "expire": {"lease"},
    "old_ack": {"expire"},
    "retry": {"expire"},
    "ack": {"retry", "old_ack"},
}


def encode(data):
    return json.dumps(data, sort_keys=True, separators=(",", ":"))


def schedule(seed):
    rng = Random(seed)
    events = []
    while len(events) < len(AFTER):
        options = sorted(
            k for k, v in AFTER.items() if k not in events and v.issubset(events)
        )
        events.append(rng.choice(options))
    return events


def observe(events, mutant=None):
    seen = set()
    retired = False
    generation = 41
    committed = False
    lease = 0
    accepted = 0
    delivered = 0
    for i, event in enumerate(events, 1):
        if event in seen or event not in AFTER or not AFTER[event] <= seen:
            raise ValueError("SW502 illegal transition")
        seen.add(event)
        if event == "reuse":
            generation += 1
        if event == "confirm":
            committed = True
            if generation == 41 or mutant == "stale":
                delivered = generation
        if event == "release" or (mutant == "early" and event == "cancel_ack"):
            retired = True
        if event == "lease":
            lease = 1
        if event == "expire":
            lease += 1
        if event == "old_ack" and (lease == 1 or mutant == "lease"):
            accepted = 1
        if event == "ack":
            accepted = 2
        if delivered not in (0, 41):
            return ["INV-TK1", i]
        if retired and "release" not in seen:
            return ["INV-M4", i]
        if accepted and accepted != lease:
            return ["INV-TK3", i]
    return ["ok", generation, committed, delivered, retired, accepted]


def shrink(events, mutant):
    events = events.copy()
    target = observe(events, mutant)[0]
    if target == "ok":
        raise ValueError("no counterexample")
    for i in reversed(range(len(events))):
        trial = events[:i] + events[i + 1 :]
        try:
            if observe(trial, mutant)[0] == target:
                events = trial
        except ValueError:
            continue
    return events


def trace(seed, minimal=False, limit_ms=None):
    if type(seed) is not int or not 0 <= seed < 2**63:
        raise ValueError("invalid seed")
    if limit_ms is not None:
        if minimal:
            raise ValueError(
                "SW502 minimization is available for causal order traces only"
            )
        events = timeline(seed, limit_ms)
        body = {
            "version": 2,
            "scenario": SCENARIO,
            "workers": 2,
            "seed": seed,
            "limit_ms": limit_ms,
            "redaction": "synthetic",
            "events": events,
            "result": events[-1],
        }
        return dict(body, sha256=hashlib.sha256(encode(body).encode()).hexdigest())
    events = schedule(seed)
    if minimal:
        events = shrink(events, "stale")
    return record(seed, minimal, events)


def record(seed, minimal, events):
    body = {
        "version": 1,
        "scenario": SCENARIO,
        "seed": seed,
        "slot": 7,
        "generation": 41,
        "redaction": "synthetic",
        "minimal": minimal,
        "events": [
            {
                "seq": i,
                "tick": i,
                "kind": k,
                "worker": int(
                    k in {"confirm", "lease", "expire", "old_ack", "retry", "ack"}
                ),
            }
            for i, k in enumerate(events, 1)
        ],
        "result": observe(events),
        "control": observe(events, "stale"),
    }
    return dict(body, sha256=hashlib.sha256(encode(body).encode()).hexdigest())


def unique(pairs):
    if len(dict(pairs)) != len(pairs):
        raise ValueError("SW502 duplicate key")
    return dict(pairs)


def replay(path):
    if not path.is_file() or path.stat().st_size > 16384:
        raise ValueError("SW502 missing or oversized trace")
    data = json.loads(path.read_bytes(), object_pairs_hook=unique)
    if isinstance(data, dict) and data.get("version") == 2:
        expected = trace(data["seed"], limit_ms=data["limit_ms"])
        if encode(data) != encode(expected):
            for i, (a, b) in enumerate(zip(data["events"], expected["events"]), 1):
                if encode(a) != encode(b):
                    raise ValueError(
                        f"SW502 first divergent event {i} expected {b['kind']}"
                    )
            raise ValueError("SW502 incomplete or inconsistent schedule")
        return expected["result"]
    if (
        not isinstance(data, dict)
        or type(data.get("minimal")) is not bool
        or type(data.get("seed")) is not int
        or not 0 <= data["seed"] < 2**63
    ):
        raise ValueError("SW502 invalid header")
    events = [e["kind"] for e in data["events"]]
    required = (
        set(AFTER)
        if not data["minimal"]
        else {"submit", "disconnect", "reuse", "confirm"}
    )
    if set(events) != required or encode(data) != encode(
        record(data["seed"], data["minimal"], events)
    ):
        raise ValueError("SW502 invalid evidence")
    return data["result"]


def schedules(prefix=(), done=frozenset()):
    """Enumerate linear extensions. No probability or seed determines coverage."""
    if len(prefix) == len(AFTER):
        yield prefix
        return
    for event in sorted(AFTER.keys() - done):
        if AFTER[event] <= done:
            yield from schedules(prefix + (event,), done | {event})


def campaign(count):
    if replay(REGRESSION) != ["ok", 42, True, 0, False, 0]:
        raise ValueError("bad minimized history")
    sampled = {tuple(schedule(seed)) for seed in range(count)}
    clocks = set()
    for seed in range(count):
        events = timeline(seed, 60000)
        clocks.add(events[-1]["wall_ms"] - events[-1]["tick_ms"])
    if clocks != {-3600000, 3600000}:
        raise ValueError("Missing wall-clock discontinuity")
    complete = set(schedules())
    if len(complete) != 880 or not sampled <= complete:
        raise ValueError("Review changed schedule bounds")
    controls = {}
    for events in sorted(complete):
        if observe(events) != ["ok", 42, True, 0, True, 2]:
            raise ValueError(f"divergent schedule {events}")
        for mutant, expected in (
            ("stale", "INV-TK1"),
            ("early", "INV-M4"),
            ("lease", "INV-TK3"),
        ):
            violation = observe(events, mutant)[0]
            if violation == "ok":
                continue
            if violation != expected:
                raise ValueError(f"unexpected mutation outcome {mutant}: {violation}")
            if mutant not in controls:
                controls[mutant] = {
                    "id": violation,
                    "prefix": shrink(list(events), mutant),
                }
    if len(controls) != 3:
        raise ValueError("missing mutation")
    return {
        "seeds": count,
        "virtual_recoveries": count,
        "wall_jumps_ms": sorted(clocks),
        "distinct_seed_orders": len(sampled),
        "legal_orders": len(complete),
        "explored_orders": len(complete),
        "controls": controls,
        "killed": sorted(item["id"] for item in controls.values()),
    }
