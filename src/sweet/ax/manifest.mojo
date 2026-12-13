"""One portable operation descriptor. The host reads only literal fields."""


struct UserLookup:
    comptime operation = "users.get"
    comptime method = "GET"
    comptime path = "/users/:id"
    comptime port = "Users"
    comptime middleware = "authenticate"
    comptime max_id = 2147483647
    comptime ok = 200
    comptime missing = 404
    comptime invalid = 422
    comptime denied = 401
    comptime scratch = 256
    comptime summary = "Look up one user"


def dispatch(id: Int, authorized: Bool, found: Bool) -> Int:
    if id < 0 or id > UserLookup.max_id:
        return UserLookup.invalid
    if not authorized:
        return UserLookup.denied
    if not found:
        return UserLookup.missing
    return UserLookup.ok
