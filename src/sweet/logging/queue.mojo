"""Worker-local bounded FIFO. Cross-thread publication needs a separate adapter."""


struct LogQueue(Copyable):
    var capacity: Int
    var drop_on_full: Bool
    var slots: List[String]
    var read: Int
    var write: Int
    var dropped_count: Int

    def __init__(out self, capacity: Int = 1024, drop_on_full: Bool = True):
        self.capacity = max(0, capacity)
        self.drop_on_full = drop_on_full
        self.slots = List[String](length=self.capacity, fill="")
        self.read = 0
        self.write = 0
        self.dropped_count = 0

    def size(self) -> Int:
        # The phase distinguishes full from empty even at capacity one.
        if self.write >= self.read:
            return self.write - self.read
        return 2 * self.capacity - self.read + self.write

    def enqueue(mut self, payload: String) -> Bool:
        if self.size() == self.capacity:
            self.dropped_count += 1
            if self.drop_on_full or self.capacity == 0:
                return False
            self.read = (self.read + 1) % (2 * self.capacity)
        self.slots[self.write % self.capacity] = payload
        self.write = (self.write + 1) % (2 * self.capacity)
        return True

    def dequeue(mut self) -> Optional[String]:
        if self.is_empty():
            return None
        var index = self.read % self.capacity
        var value = self.slots[index]
        self.slots[index] = ""
        self.read = (self.read + 1) % (2 * self.capacity)
        return Optional(value^)

    def is_empty(self) -> Bool:
        return self.read == self.write
