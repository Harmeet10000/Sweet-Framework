"""Independent projection of a single admitted request with two owned operations."""
from std.sys import argv


def main() raises:
    var args = argv()
    for i in range(1, len(args)):
        var trace = args[i]
        var outcome = 0
        var delivered = 0
        var confirmed = False
        var writes = 1
        var releases = 1
        var cleanup = 0
        var finals = 0
        var generation = 41
        var ack = False
        for b in trace.as_bytes():
            var k = Int(b) - 48
            if 1 <= k <= 4 and outcome == 0:
                outcome = k
                generation += 1
                cleanup += 1
                if k == 1:
                    finals += 1
            elif k == 5 and writes > 0:
                writes -= 1
            elif k == 6 and writes == 0 and releases > 0:
                releases -= 1
            elif k == 7 and not confirmed:
                confirmed = True
                if outcome == 0:
                    delivered = generation
            elif k == 8 and outcome >= 2 and not ack:
                ack = True
            else:
                raise Error("invalid request trace")
        print(
            i,
            outcome,
            generation,
            delivered,
            cleanup,
            finals,
            Int(writes + releases == 0),
            Int(confirmed),
        )
