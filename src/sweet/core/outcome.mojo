"""Three disjoint exits. Only failure enters domain error handlers."""

from std.utils import Variant
from sweet.core.error import Error
from sweet.core.result import _Success, _Failure


struct PeerClosed(Copyable, Equatable, Movable):
    def __init__(out self):
        pass

    def __eq__(self, other: Self) -> Bool:
        return True


struct DeadlineExceeded(Copyable, Equatable, Movable):
    def __init__(out self):
        pass

    def __eq__(self, other: Self) -> Bool:
        return True


struct CapacityShed(Copyable, Equatable, Movable):
    def __init__(out self):
        pass

    def __eq__(self, other: Self) -> Bool:
        return True


struct ShutdownDrain(Copyable, Equatable, Movable):
    def __init__(out self):
        pass

    def __eq__(self, other: Self) -> Bool:
        return True


@fieldwise_init
struct Defect(Copyable, Equatable, Movable):
    var code: UInt32
    var callsite_id: UInt64

    def __eq__(self, other: Self) -> Bool:
        return (
            self.code == other.code and self.callsite_id == other.callsite_id
        )


comptime AbortCause = Variant[
    PeerClosed, DeadlineExceeded, CapacityShed, ShutdownDrain, Defect
]


@explicit_destroy(
    "Outcome must be explicitly consumed across Ok, Fail, and Abort (OUT-5)"
)
struct Outcome[A: Movable & Deinitable, E: Movable & Deinitable](
    Movable, not Deinitable
):
    # Flat 7-arm union stores a single discriminant byte (OUT-1).
    comptime _Storage = Variant[
        _Success[Self.A],
        _Failure[Self.E],
        PeerClosed,
        DeadlineExceeded,
        CapacityShed,
        ShutdownDrain,
        Defect,
    ]
    var _storage: Self._Storage

    def __init__(out self, *, var _storage: Self._Storage):
        self._storage = _storage^

    def __init__(out self, *, deinit move: Self):
        self._storage = move._storage^

    @staticmethod
    def _pack_abort(var cause: AbortCause) -> Self._Storage:
        if cause.isa[PeerClosed]():
            return Self._Storage(cause^.unwrap[PeerClosed]())
        if cause.isa[DeadlineExceeded]():
            return Self._Storage(cause^.unwrap[DeadlineExceeded]())
        if cause.isa[CapacityShed]():
            return Self._Storage(cause^.unwrap[CapacityShed]())
        if cause.isa[ShutdownDrain]():
            return Self._Storage(cause^.unwrap[ShutdownDrain]())
        return Self._Storage(cause^.unwrap[Defect]())

    @staticmethod
    def _unpack_abort(var storage: Self._Storage) -> AbortCause:
        if storage.isa[PeerClosed]():
            return AbortCause(storage^.unwrap[PeerClosed]())
        if storage.isa[DeadlineExceeded]():
            return AbortCause(storage^.unwrap[DeadlineExceeded]())
        if storage.isa[CapacityShed]():
            return AbortCause(storage^.unwrap[CapacityShed]())
        if storage.isa[ShutdownDrain]():
            return AbortCause(storage^.unwrap[ShutdownDrain]())
        return AbortCause(storage^.unwrap[Defect]())

    @staticmethod
    def ok(var value: Self.A) -> Self:
        return Self(_storage=Self._Storage(_Success[Self.A](value^)))

    @staticmethod
    def fail(var error: Self.E) -> Self:
        return Self(_storage=Self._Storage(_Failure[Self.E](error^)))

    @staticmethod
    def abort(var cause: AbortCause) -> Self:
        return Self(_storage=Self._pack_abort(cause^))

    def is_ok(self) -> Bool:
        return self._storage.isa[_Success[Self.A]]()

    def is_fail(self) -> Bool:
        return self._storage.isa[_Failure[Self.E]]()

    def is_abort(self) -> Bool:
        return not self.is_ok() and not self.is_fail()

    def unwrap(deinit self) raises Error -> Self.A:
        if not self.is_ok():
            var _drop = self._storage^
            raise Error("Tried to unwrap a non-Ok Outcome")
        return self._storage^.unwrap[_Success[Self.A]]().take()

    def unwrap_err(deinit self) raises Error -> Self.E:
        if not self.is_fail():
            var _drop = self._storage^
            raise Error("Tried to unwrap_err a non-Fail Outcome")
        return self._storage^.unwrap[_Failure[Self.E]]().take()

    def unwrap_abort(deinit self) raises Error -> AbortCause:
        if not self.is_abort():
            var _drop = self._storage^
            raise Error("Tried to unwrap_abort a non-Abort Outcome")
        return Self._unpack_abort(self._storage^)

    def fold[
        R: Movable,
        OkFn: def(var Self.A) -> R,
        FailFn: def(var Self.E) -> R,
        AbortFn: def(var AbortCause) -> R,
    ](
        deinit self,
        on_ok: OkFn,
        on_fail: FailFn,
        on_abort: AbortFn,
    ) -> R:
        if self.is_ok():
            return on_ok(self._storage^.unwrap[_Success[Self.A]]().take())
        if self.is_fail():
            return on_fail(self._storage^.unwrap[_Failure[Self.E]]().take())
        return on_abort(Self._unpack_abort(self._storage^))

    def consume_or_report[
        OkFn: def(var Self.A) -> None,
        FailFn: def(var Self.E) -> None,
        AbortFn: def(var AbortCause) -> None,
    ](
        deinit self,
        on_ok: OkFn,
        on_fail: FailFn,
        on_abort: AbortFn,
    ):
        if self.is_ok():
            on_ok(self._storage^.unwrap[_Success[Self.A]]().take())
            return
        if self.is_fail():
            on_fail(self._storage^.unwrap[_Failure[Self.E]]().take())
            return
        on_abort(Self._unpack_abort(self._storage^))

    def map[
        B: Movable & Deinitable,
        transform: def(var Self.A) thin -> B,
    ](deinit self) -> Outcome[B, Self.E]:
        comptime Next = Outcome[B, Self.E]
        if self.is_ok():
            return Next.ok(
                transform(self._storage^.unwrap[_Success[Self.A]]().take())
            )
        if self.is_fail():
            return Next.fail(self._storage^.unwrap[_Failure[Self.E]]().take())
        return Next.abort(Self._unpack_abort(self._storage^))

    def map[
        B: Movable & Deinitable,
        Fn: def(var Self.A) -> B,
    ](deinit self, transform: Fn) -> Outcome[B, Self.E]:
        comptime Next = Outcome[B, Self.E]
        if self.is_ok():
            return Next.ok(
                transform(self._storage^.unwrap[_Success[Self.A]]().take())
            )
        if self.is_fail():
            return Next.fail(self._storage^.unwrap[_Failure[Self.E]]().take())
        return Next.abort(Self._unpack_abort(self._storage^))

    def and_then[
        B: Movable & Deinitable,
        Fn: def(var Self.A) -> Outcome[B, Self.E],
    ](deinit self, next: Fn) -> Outcome[B, Self.E]:
        comptime Next = Outcome[B, Self.E]
        if self.is_ok():
            return next(self._storage^.unwrap[_Success[Self.A]]().take())
        if self.is_fail():
            return Next.fail(self._storage^.unwrap[_Failure[Self.E]]().take())
        return Next.abort(Self._unpack_abort(self._storage^))

    def map_err[
        F: Movable & Deinitable,
        transform: def(var Self.E) thin -> F,
    ](deinit self) -> Outcome[Self.A, F]:
        comptime Next = Outcome[Self.A, F]
        if self.is_fail():
            return Next.fail(
                transform(self._storage^.unwrap[_Failure[Self.E]]().take())
            )
        if self.is_abort():
            return Next.abort(Self._unpack_abort(self._storage^))
        return Next.ok(self._storage^.unwrap[_Success[Self.A]]().take())

    def map_err[
        F: Movable & Deinitable,
        Fn: def(var Self.E) -> F,
    ](deinit self, transform: Fn) -> Outcome[Self.A, F]:
        comptime Next = Outcome[Self.A, F]
        if self.is_fail():
            return Next.fail(
                transform(self._storage^.unwrap[_Failure[Self.E]]().take())
            )
        if self.is_abort():
            return Next.abort(Self._unpack_abort(self._storage^))
        return Next.ok(self._storage^.unwrap[_Success[Self.A]]().take())

    def recover[
        handler: def(var Self.E) thin -> Self.A
    ](deinit self) -> Self:
        if self.is_fail():
            return Self.ok(
                handler(self._storage^.unwrap[_Failure[Self.E]]().take())
            )
        return self^

    def recover[Fn: def(var Self.E) -> Self.A](deinit self, handler: Fn) -> Self:
        if self.is_fail():
            return Self.ok(
                handler(self._storage^.unwrap[_Failure[Self.E]]().take())
            )
        return self^

    def recover_with[
        F: Movable & Deinitable,
        Fn: def(var Self.E) -> Outcome[Self.A, F],
    ](deinit self, handler: Fn) -> Outcome[Self.A, F]:
        comptime Next = Outcome[Self.A, F]
        if self.is_fail():
            return handler(self._storage^.unwrap[_Failure[Self.E]]().take())
        if self.is_abort():
            return Next.abort(Self._unpack_abort(self._storage^))
        return Next.ok(self._storage^.unwrap[_Success[Self.A]]().take())
