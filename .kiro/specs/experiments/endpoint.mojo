"""A closed result and a required port, with a small ABI for the test driver."""

from std.memory import Pointer
from std.utils import Variant


@fieldwise_init
struct User(Copyable, Movable):
    var id: Int


@fieldwise_init
struct UserMissing(Copyable, Movable):
    var id: Int


comptime Lookup = Variant[User, UserMissing]


trait Users:
    def lookup(self, id: Int) -> Lookup:
        ...


@fieldwise_init
struct Fixture(Users):
    var present: Int

    def lookup(self, id: Int) -> Lookup:
        if id == self.present:
            return Lookup(User(id))
        return Lookup(UserMissing(id))


@fieldwise_init
struct Empty(Users):
    def lookup(self, id: Int) -> Lookup:
        return Lookup(UserMissing(id))


def get_user[T: Users](users: T, id: Int) -> Lookup:
    return users.lookup(id)


def status[T: Users](users: T, id: Int) -> Int:
    var result = get_user(users, id)
    if result.isa[User]():
        return 200
    return 404


@export
def empty_status(id: Int) abi("C") -> Int:
    return status(Empty(), id)


# ABI precondition: data points at length readable bytes for this call only.
# The caller has already separated the query. No retention, decoding or I/O.
@export
def route(
    data: Pointer[UInt8, ImmutAnyOrigin],
    length: Int,
    is_get: Bool,
    present: Int,
) abi("C") -> Int:
    comptime PREFIX = "/users/"
    comptime N = PREFIX.byte_length()
    if length <= N:
        return 404
    comptime for i in range(N):
        if data[unsafe_offset=i] != PREFIX.as_bytes()[i]:
            return 404
    for j in range(N, length):
        if data[unsafe_offset=j] == 47:
            return 404
    if not is_get:
        return 405
    if (
        length == N + 2
        and data[unsafe_offset=N] == 109
        and data[unsafe_offset=N + 1] == 101
    ):
        return 204  # Static /users/me wins over /users/:id.
    var id = 0
    for k in range(N, length):
        var digit = Int(data[unsafe_offset=k]) - 48
        if digit < 0 or digit > 9 or id > (2147483647 - digit) // 10:
            return 422
        id = id * 10 + digit
    return status(Fixture(present), id)
