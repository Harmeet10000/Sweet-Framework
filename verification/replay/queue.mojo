"""Replay breadth-first put(1), put(2), take histories on Sweet's actual queue."""

from sweet.logging.queue import LogQueue


def main():
    comptime depth = 8
    for history in range((3 ** (depth + 1) - 1) // 2):
        var q = LogQueue(2, True)
        var rev = List[Int]()
        var cursor = history
        while cursor > 0:
            rev.append(1 + (cursor - 1) % 3)
            cursor = (cursor - 1) // 3
        var result = 0
        while len(rev) > 0:
            var op = rev.pop()
            if op == 3:
                var value = q.dequeue()
                if value is None:
                    result = 0
                elif value.value() == "1":
                    result = 1
                elif value.value() == "2":
                    result = 2
                else:
                    result = -1
            else:
                result = 3 if q.enqueue(String(op)) else 0
        var first = q.slots[q.read % q.capacity] if q.size() > 0 else "0"
        var second = q.slots[(q.read + 1) % q.capacity] if q.size() > 1 else "0"
        print(history, result, q.dropped_count, q.size(), first, second)
