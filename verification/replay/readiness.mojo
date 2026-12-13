"""Project TLC histories through the exact decisions used by the epoll worker."""
from std.sys import argv
from sweet.reactor.progress import current, WriteProgress, PENDING


def main():
    var args = argv()
    for index in range(1, len(args)):
        var progress = WriteProgress()
        var state = PENDING
        for byte in args[index].as_bytes():
            var event = Int(byte) - 48
            if current(7, 42, 41 if event == 3 else 42):
                var count = (
                    -1 if event
                    == 4 else 0 if event
                    == 5 else 2 if event
                    == 2 else 1
                )
                state = progress.advance(2, count, event == 4)
        print(index, progress.sent, state)
