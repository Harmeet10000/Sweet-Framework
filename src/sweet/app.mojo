from std.utils import Variant
from sweet.ax.manifest import UserLookup, OperationSpec, FreezeDiagnostic
from sweet.core.outcome import Outcome
from sweet.core.result import Result, Ok, Err
from sweet.routing.router import Router
from sweet.http.response import HttpResponse
from sweet.json.serializer import ObjectWriter


@fieldwise_init
struct Auth(Copyable, Movable):
    var authorized: Bool


struct UserId(Copyable, Movable):
    var value: Int

    def __init__(out self, raw: String, maximum: Int) raises:
        self.value = 0
        if not raw:
            raise Error("empty id")
        for c in raw.as_bytes():
            var d = Int(c) - 48
            if not 0 <= d <= 9 or self.value * 10 + d > maximum:
                raise Error("invalid id")
            self.value = self.value * 10 + d


@fieldwise_init
struct UserRecord(Movable):
    var id: UserId
    var name: String
    var internal: String


@fieldwise_init
struct Denied(Movable):
    pass


@fieldwise_init
struct UserMissing(Movable):
    pass


@fieldwise_init
struct ValidationError(Movable):
    pass


comptime UserError = Variant[Denied, UserMissing, ValidationError]
comptime Lookup = Outcome[UserRecord, UserError]
comptime UsersPort = def(UserId) thin -> Lookup


struct InMemoryUsers:
    @staticmethod
    def get(id: UserId) -> Lookup:
        return Lookup.ok(UserRecord(id.copy(), "Ada", "private"))


struct MissingUsers:
    @staticmethod
    def get(id: UserId) -> Lookup:
        return Lookup.fail(UserError(UserMissing()))


def lookup(raw: String, auth: Auth, users: UsersPort, maximum: Int) -> Lookup:
    var id: UserId
    try:
        id = UserId(raw, maximum)
    except:
        return Lookup.fail(UserError(ValidationError()))
    if not auth.authorized:
        return Lookup.fail(UserError(Denied()))
    return users(id)


def problem(status: Int, title: String) raises -> HttpResponse:
    var writer = ObjectWriter()
    writer.string("type", "about:blank")
    writer.string("title", title)
    writer.integer("status", status)
    var response = HttpResponse(status)
    response.set_header("Content-Type", "application/problem+json")
    if status == 401:
        response.set_header("WWW-Authenticate", "Bearer")
    response.body = writer^.finish()
    return response^


@fieldwise_init
struct FrozenPlan(Copyable, Movable):
    var _router: Router
    var _ops: List[OperationSpec]
    var users: UsersPort

    def operations(self) -> List[OperationSpec]:
        return self._ops.copy()

    def dispatch(
        self, method: String, path: String, auth: Auth, users: UsersPort
    ) raises -> HttpResponse:
        var hit = self._router.resolve(method, path)
        if hit.status == 400:
            return problem(400, "Bad Request")
        if hit.status == 404:
            return problem(404, "Not Found")
        if hit.status == 405:
            var rejected = problem(405, "Method Not Allowed")
            rejected.set_header("Allow", hit.allow)
            return rejected^
        ref op = self._ops[hit.index]
        var outcome = lookup(hit.params["id"], auth, users, op.maximum)
        if outcome.is_abort():
            _ = outcome^.unwrap_abort()
            return problem(500, "Internal Server Error")
        if outcome.is_fail():
            var failure = outcome^.unwrap_err()
            if failure.isa[Denied]():
                return problem(op.errors["Denied"], "Unauthorized")
            if failure.isa[UserMissing]():
                return problem(op.errors["UserMissing"], "Not Found")
            return problem(
                op.errors["ValidationError"], "Unprocessable Content"
            )
        var record = outcome^.unwrap()
        var writer = ObjectWriter()
        writer.integer("id", record.id.value)
        writer.string("name", record.name)
        var response = HttpResponse(op.success)
        response.set_json(writer^.finish())
        return response^


struct AppPlan:
    var operations: List[OperationSpec]
    var users: Optional[UsersPort]

    def __init__(out self, users: Optional[UsersPort] = None):
        self.operations = [OperationSpec()]
        self.users = users

    def freeze(self) -> Result[FrozenPlan, FreezeDiagnostic]:
        var router = Router()
        var names = List[String]()
        if self.users is None:
            return Err[FrozenPlan, FreezeDiagnostic](
                FreezeDiagnostic("SW101", UserLookup.port)
            )
        for op in self.operations:
            if op.port != UserLookup.port:
                return Err[FrozenPlan, FreezeDiagnostic](
                    FreezeDiagnostic("SW101", op.port)
                )
            var tags: List[String] = [
                "Denied",
                "UserMissing",
                "ValidationError",
            ]
            var statuses = List[Int]()
            if len(op.errors) != len(tags):
                return Err[FrozenPlan, FreezeDiagnostic](
                    FreezeDiagnostic("SW201", op.operation)
                )
            for tag in tags:
                var status = op.errors.get(tag, 0)
                if status in statuses or not 400 <= status <= 599:
                    return Err[FrozenPlan, FreezeDiagnostic](
                        FreezeDiagnostic("SW201", tag)
                    )
                statuses.append(status)
            try:
                router.add(op.method, op.path)
            except:
                return Err[FrozenPlan, FreezeDiagnostic](
                    FreezeDiagnostic("SW203", op.path)
                )
            if (
                not op.path.endswith("/:id")
                or op.path.count(":") != 1
                or not 0 <= op.maximum <= UserLookup.max_id
            ):
                return Err[FrozenPlan, FreezeDiagnostic](
                    FreezeDiagnostic("SW203", op.path)
                )
            if op.operation in names:
                return Err[FrozenPlan, FreezeDiagnostic](
                    FreezeDiagnostic("SW203", op.operation)
                )
            names.append(op.operation)
        return Ok[FrozenPlan, FreezeDiagnostic](
            FrozenPlan(router^, self.operations.copy(), self.users.value())
        )


def users_plan() raises -> FrozenPlan:
    var provider: UsersPort = InMemoryUsers.get
    return AppPlan(provider).freeze().unwrap()
