"""Single-owner bounded intent ring and in-memory model of store transitions."""

from .queue import LocalReceipt, CommittedReceipt, Lease
from .executor import ClockSample


@fieldwise_init
struct _Slot(Copyable):
    var job_id: Int
    var payload: List[UInt8]
    var expires_at_utc: Int
    var commit_epoch: Int
    var lease_epoch: Int
    var leased_until: Int


struct TaskQueue(Movable):
    var _slots: List[_Slot]
    var _tail: Int
    var _last_id: Int
    var _store_utc: Int

    def __init__(out self, capacity: Int) raises:
        if capacity <= 0:
            raise Error("InvalidCapacity")
        self._slots = List[_Slot](capacity=capacity)
        for _ in range(capacity):
            self._slots.append(_Slot(0, [], 0, 0, 0, 0))
        self._tail = 0
        self._last_id = 0
        self._store_utc = 0

    def enqueue(
        mut self, payload: List[UInt8], expires_at_utc: Int
    ) raises -> LocalReceipt:
        if expires_at_utc <= self._store_utc:
            raise Error("Expired")
        if self._last_id == Int.MAX:
            raise Error("IdExhausted")
        for _ in range(len(self._slots)):
            var i = self._tail
            self._tail = (i + 1) % len(self._slots)
            if self._slots[i].job_id == 0:
                self._last_id += 1
                self._slots[i] = _Slot(
                    self._last_id, payload.copy(), expires_at_utc, 0, 0, 0
                )
                return LocalReceipt(self._last_id)
        raise Error("QueueFull")

    def confirm_commit(
        mut self, receipt: LocalReceipt, commit_epoch: Int
    ) raises -> CommittedReceipt:
        """Apply a positive store confirmation. A timeout leaves the intent pending.
        """
        for i in range(len(self._slots)):
            ref slot = self._slots[i]
            if (
                slot.job_id == receipt.job_id
                and slot.job_id > 0
                and commit_epoch > 0
                and slot.commit_epoch == 0
            ):
                slot.commit_epoch = commit_epoch
                return CommittedReceipt(slot.job_id, commit_epoch)
        raise Error("InvalidCommit")

    def advance_store(mut self, utc: Int) raises:
        if utc < self._store_utc:
            raise Error("ClockRegression")
        self._store_utc = utc
        for i in range(len(self._slots)):
            ref slot = self._slots[i]
            if slot.job_id and slot.expires_at_utc <= utc:
                slot = _Slot(0, [], 0, 0, 0, 0)

    def claim(mut self, clock: ClockSample, lease_ms: Int) raises -> Lease:
        self.advance_store(clock.store_utc)
        var idx = -1
        for i in range(len(self._slots)):
            ref item = self._slots[i]
            if item.commit_epoch > 0 and item.leased_until <= self._store_utc:
                if idx < 0 or item.job_id < self._slots[idx].job_id:
                    idx = i
        if idx < 0:
            raise Error("NoReadyJob")
        ref slot = self._slots[idx]
        var duration = clock.duration(slot.expires_at_utc, lease_ms)
        if slot.lease_epoch == Int.MAX:
            raise Error("LeaseExhausted")
        slot.lease_epoch += 1
        slot.leased_until = self._store_utc + duration
        return Lease(
            slot.job_id,
            slot.lease_epoch,
            clock.worker_mono + duration,
            slot.payload.copy(),
        )

    def _owner(self, job_id: Int, epoch: Int) raises -> Int:
        for i in range(len(self._slots)):
            ref slot = self._slots[i]
            if (
                slot.job_id == job_id
                and slot.lease_epoch == epoch
                and slot.leased_until > self._store_utc
            ):
                return i
        raise Error("StaleLease")

    def ack(mut self, job_id: Int, lease_epoch: Int) raises:
        var i = self._owner(job_id, lease_epoch)
        self._slots[i] = _Slot(0, [], 0, 0, 0, 0)

    def nack(mut self, job_id: Int, lease_epoch: Int) raises:
        var i = self._owner(job_id, lease_epoch)
        self._slots[i].leased_until = 0
