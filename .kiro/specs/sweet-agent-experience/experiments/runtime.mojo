from declarations import dispatch


@export
def resolve_user(id: Int, authorized: Bool, found: Bool) abi("C") -> Int:
    return dispatch(id, authorized, found)
