"""Pure readiness decisions shared by epoll and offline trace projection."""
comptime RETIRE = 0
comptime PENDING = 1
comptime COMPLETE = 2


def current(fd: Int, epoch: Int, event_epoch: Int) -> Bool:
    return fd >= 0 and epoch == event_epoch


struct WriteProgress(Copyable):
    var sent: Int

    def __init__(out self):
        self.sent = 0

    def advance(mut self, total: Int, count: Int, retryable: Bool) -> Int:
        if count < 0 and retryable:
            return PENDING
        if count <= 0 or count > total - self.sent:
            return RETIRE
        self.sent += count
        return COMPLETE if self.sent == total else PENDING
