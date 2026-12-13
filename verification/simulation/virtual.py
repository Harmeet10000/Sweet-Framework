"""Synthetic two-worker event calendar with independent wall and monotonic clocks."""

from heapq import heappop, heappush
from random import Random


def timeline(seed, limit_ms):
    """Choose bounded delays. Only the monotonic clock can expire a lease."""
    if type(limit_ms) is not int or not 1 <= limit_ms <= 86400000:
        raise ValueError("SW502 invalid virtual-time budget")
    rng = Random(seed)
    events, pending = [], []
    wall_offset = 0
    now = 0
    lease = 0
    deadline = 0
    acked = 0
    written = 0
    generation = 41
    commit = "pending"
    worker_ready = [0, 0]

    def schedule(kind, worker, delay, parent):
        heappush(pending, (now + delay, worker, kind, parent))

    schedule("submit", 0, 0, 0)
    while pending:
        due, worker, kind, parent = heappop(pending)
        if worker_ready[worker] > due:
            heappush(pending, (worker_ready[worker], worker, kind, parent))
            continue
        if due > limit_ms:
            raise TimeoutError(
                f"SW502 incomplete virtual execution before {kind} at {due} ms"
            )
        now = due
        seq = len(events) + 1
        if kind == "submit":
            schedule("disconnect", 0, 1, seq)
            schedule("partial_write", 0, 0, seq)
            schedule("commit_reply_lost", 1, 2, seq)
        elif kind == "partial_write":
            written += 1
            schedule("write_done", 0, rng.randrange(2, 10), seq)
        elif kind == "disconnect":
            generation += 1
            schedule("cancel_ack", 0, rng.randrange(1, 5), seq)
        elif kind == "write_done":
            written += 1
            schedule("release", 0, 0, seq)
        elif kind == "release" and written != 2:
            raise ValueError("INV-M4")
        elif kind == "commit_reply_lost":
            commit = "unknown"
            schedule("restart", 1, rng.randrange(1, 8), seq)
        elif kind == "restart":
            schedule("recover_committed", 1, 1, seq)
        elif kind == "recover_committed":
            commit = "committed"
            if generation == 41:
                raise ValueError("INV-TK1 missing slot reuse")
            schedule("lease", 1, 1, seq)
        elif kind == "lease":
            lease = 1
            deadline = now + 20
            schedule("wall_jump", 0, 1, seq)
            schedule("expire", 1, 20, seq)
            schedule("old_ack", 1, rng.randrange(21, 26), seq)
            worker_ready[1] = now + rng.randrange(20, 30)
        elif kind == "wall_jump":
            wall_offset += rng.choice([-3600000, 3600000])
        elif kind == "expire":
            if now < deadline:
                raise ValueError("INV-TIME")
            lease += 1
            schedule("retry", 1, rng.randrange(1, 7), seq)
        elif kind == "old_ack":
            if lease == 1:
                raise ValueError("INV-TK3")
        elif kind == "retry":
            schedule("ack", 1, 1, seq)
        elif kind == "ack":
            acked = lease
        events.append(
            {
                "seq": seq,
                "tick_ms": now,
                "wall_ms": now + wall_offset,
                "worker": worker,
                "parent": parent,
                "kind": kind,
                "lease": lease,
                "generation": generation,
                "commit": commit,
                "sent": written,
                "accepted": acked,
            }
        )
    if (acked, commit, written, generation) != (2, "committed", 2, 42):
        raise ValueError("SW502 incomplete recovery")
    return events
