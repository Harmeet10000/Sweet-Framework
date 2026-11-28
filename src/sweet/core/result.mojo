from sweet.core.error import Error


struct Result[T: Movable & Deinitable, E: Movable & Deinitable]:
    var _is_ok: Bool
    var _value: Optional[Self.T]
    var _error: Optional[Self.E]

    def __init__(out self, is_ok: Bool, var value: Optional[Self.T], var error: Optional[Self.E]):
        self._is_ok = is_ok
        self._value = value^
        self._error = error^

    def is_ok(self) -> Bool:
        return self._is_ok

    def unwrap(mut self) raises Error -> Self.T:
        if self._value is None:
            raise Error("Tried to unwrap an Err result")
        return self._value.take()

    def unwrap_err(mut self) raises Error -> Self.E:
        if self._error is None:
            raise Error("Tried to unwrap_err an Ok result")
        return self._error.take()


def Ok[T: Movable & Deinitable, E: Movable & Deinitable](var value: T) -> Result[T, E]:
    return Result[T, E](True, Optional(value^), None)


def Err[T: Movable & Deinitable, E: Movable & Deinitable](var error: E) -> Result[T, E]:
    return Result[T, E](False, None, Optional(error^))
