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


@fieldwise_init
struct FreezeDiagnostic(Movable):
    var code: String
    var detail: String


struct OperationSpec(Copyable, Movable):
    var operation: String
    var method: String
    var path: String
    var port: String
    var errors: Dict[String, Int]
    var maximum: Int
    var success: Int

    def __init__(out self):
        self.operation = UserLookup.operation
        self.method = UserLookup.method
        self.path = UserLookup.path
        self.port = UserLookup.port
        self.maximum = UserLookup.max_id
        self.success = UserLookup.ok
        self.errors = {
            "Denied": UserLookup.denied,
            "UserMissing": UserLookup.missing,
            "ValidationError": UserLookup.invalid,
        }
