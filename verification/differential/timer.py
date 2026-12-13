"""Eight-bucket pilot versus an independent deadline heap under simulated stalls."""

from heapq import heapify, heappop
from random import Random


def compare(count):
    for seed in range(count):
        rng = Random(seed)
        timers = [(rng.randint(1, 48), i) for i in range(32)]
        heap = timers.copy()
        heapify(heap)
        wheel = [[] for _ in range(8)]
        for due, i in timers:
            wheel[due % 8].append((due, i))
        cancelled = set(rng.sample(range(32), 5))
        now = 0
        while now < 48:
            stop = now + rng.randint(1, 6)
            expected = []
            while heap and heap[0][0] <= stop:
                due, i = heappop(heap)
                if i not in cancelled:
                    expected.append((due, i))
            actual = []
            for tick in range(now + 1, stop + 1):
                slot = wheel[tick % 8]
                for due, i in slot.copy():
                    if due == tick:
                        slot.remove((due, i))
                        if i not in cancelled:
                            actual.append((due, i))
            if actual != expected:
                raise ValueError(f"timer divergence {seed} {stop}")
            now = stop
    return count * 32
