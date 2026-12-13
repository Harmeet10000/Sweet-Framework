"""One pending write for generation 1. Its waiter may end before the write retires."""
from std.sys import argv


def main() raises:
    var args = argv()
    var waiter = 1
    var live = True
    var delivered = 0
    var mutant = args[1] == "mutant"
    for index in range(2, len(args)):
        var event = args[index]
        if event == "timeout":
            waiter += 1
        elif event == "write_done":
            live = False
            if waiter == 1 or mutant:
                delivered = waiter
            if delivered > 1:
                print("stale_delivery", index - 1)
                return
        else:
            raise Error("unexpected event")
    print("ok", waiter, Int(live), delivered)
