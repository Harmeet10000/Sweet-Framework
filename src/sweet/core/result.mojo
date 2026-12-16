from std.utils import Variant
from sweet.core.error import Error


# Distinct arms keep Result[T, T] and Outcome[A, A] unambiguous.
@fieldwise_init
struct _Success[T: Movable & Deinitable](Movable):
    var value: Self.T

    def take(deinit self) -> Self.T:
        return self.value^


@fieldwise_init
struct _Failure[E: Movable & Deinitable](Movable):
    var error: Self.E

    def take(deinit self) -> Self.E:
        return self.error^


struct Result[T: Movable & Deinitable, E: Movable & Deinitable](Movable):
    comptime _Storage = Variant[_Success[Self.T], _Failure[Self.E]]
    var _storage: Self._Storage

    def __init__(out self, *, var _storage: Self._Storage):
        self._storage = _storage^

    def __init__(out self, *, deinit move: Self):
        self._storage = move._storage^

    def is_ok(self) -> Bool:
        return self._storage.isa[_Success[Self.T]]()

    def is_err(self) -> Bool:
        return self._storage.isa[_Failure[Self.E]]()

    def unwrap(deinit self) raises Error -> Self.T:
        if not self.is_ok():
            raise Error("Tried to unwrap an Err result")
        return self._storage^.unwrap[_Success[Self.T]]().take()

    def unwrap_err(deinit self) raises Error -> Self.E:
        if not self.is_err():
            raise Error("Tried to unwrap_err an Ok result")
        return self._storage^.unwrap[_Failure[Self.E]]().take()


def Ok[
    T: Movable & Deinitable, E: Movable & Deinitable
](var value: T) -> Result[T, E]:
    return Result[T, E](_storage=Result[T, E]._Storage(_Success[T](value^)))


def Err[
    T: Movable & Deinitable, E: Movable & Deinitable
](var error: E) -> Result[T, E]:
    return Result[T, E](_storage=Result[T, E]._Storage(_Failure[E](error^)))
