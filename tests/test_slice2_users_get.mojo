from std.testing import assert_equal, assert_true
from sweet.app import (
    AppPlan,
    Auth,
    MissingUsers,
    users_plan,
    UsersPort,
    InMemoryUsers,
)
from sweet.ax.manifest import OperationSpec
from sweet.ax.query import fixture_json
from sweet.http.parser import RequestParser
from sweet.http.request import HttpRequest
from sweet.json.serializer import validate_json
from sweet.openapi.generator import openapi_json
from sweet.routing.router import Router
from sweet.server.http import Routes


def fixture_auth(request: HttpRequest) -> Auth:
    return Auth(request.get_header("authorization") is not None)


def main() raises:
    var provider: UsersPort = InMemoryUsers.get
    var missing: UsersPort = MissingUsers.get
    assert_equal(AppPlan().freeze().unwrap_err().code, "SW101")
    var builder = AppPlan(provider)
    _ = builder.operations[0].errors.pop("UserMissing")
    assert_equal(builder.freeze().unwrap_err().code, "SW201")
    builder.operations[0] = OperationSpec()
    builder.operations.append(OperationSpec())
    builder.operations[1].path = "/users/:other"
    assert_equal(builder.freeze().unwrap_err().code, "SW203")

    var router = Router()
    router.add("GET", "/users/:name")
    router.add("GET", "/users/me")
    router.add("POST", "/users/me")
    assert_equal(router.resolve("GET", "/users/%6de").index, 1)
    assert_equal(router.resolve("POST", "/users/me").index, 2)
    assert_equal(router.resolve("GET", "/users/%252f").params["name"], "%2f")
    assert_equal(router.resolve("GET", "/users/").status, 404)

    var plan = users_plan()
    var auth = Auth(True)
    var ok = plan.dispatch("GET", "/users/%34%32", auth, provider)
    assert_equal(ok.status, 200)
    assert_equal(ok.body, '{"id":42,"name":"Ada"}')
    assert_equal(plan.dispatch("GET", "/users/0", auth, provider).status, 200)
    assert_equal(
        plan.dispatch("GET", "/users/2147483647", auth, provider).status, 200
    )
    var absent = plan.dispatch("GET", "/users/42", auth, missing)
    assert_equal(absent.status, 404)
    assert_equal(
        absent.body, '{"type":"about:blank","title":"Not Found","status":404}'
    )
    var denied = plan.dispatch("GET", "/users/42", Auth(False), missing)
    assert_equal(denied.status, 401)
    assert_equal(denied.headers["WWW-Authenticate"], "Bearer")
    assert_equal(
        denied.body,
        '{"type":"about:blank","title":"Unauthorized","status":401}',
    )
    var bad: List[String] = [
        "-1",
        "2147483648",
        "99999999999999999999999999999",
        "secret",
    ]
    for raw in bad:
        var rejected = plan.dispatch("GET", "/users/" + raw, auth, provider)
        assert_equal(rejected.status, 422)
        assert_equal(
            rejected.headers["Content-Type"], "application/problem+json"
        )
        assert_equal(
            rejected.body,
            (
                '{"type":"about:blank","title":"Unprocessable'
                ' Content","status":422}'
            ),
        )
    var unsafe: List[String] = [
        "%2f",
        "%2F",
        "%5c",
        "%5C",
        "%00",
        "\x00",
        "\\",
        "%f",
        "%zz",
        "%ff",
    ]
    for raw in unsafe:
        assert_equal(
            plan.dispatch("GET", "/users/" + raw, auth, provider).status, 400
        )
    var wrong = plan.dispatch("POST", "/users/42", auth, provider)
    assert_equal(wrong.status, 405)
    assert_equal(wrong.headers["Allow"], "GET, HEAD")

    var routes = Routes()
    routes.plan = plan.copy()
    var parser = RequestParser()
    var wire = String(
        "GET /users/17 HTTP/1.1\r\nHost: localhost\r\nAuthorization:"
        " fixture\r\n\r\n"
    )
    for c in wire.as_bytes():
        parser.feed(c)
    assert_equal(routes.dispatch(parser).status, 401)
    routes.authenticate = fixture_auth
    assert_equal(routes.dispatch(parser).body, '{"id":17,"name":"Ada"}')

    var spec = openapi_json(plan)
    validate_json(spec)
    var tokens: List[String] = [
        '"openapi":"3.1.0"',
        '"/users/{id}"',
        '"operationId":"users.get"',
        '"maximum":2147483647',
        '"200":',
        '"401":',
        '"404":',
        '"422":',
    ]
    for piece in tokens:
        assert_true(piece in spec)
    var custom = AppPlan(provider)
    custom.operations[0].maximum = 7
    var frozen = custom.freeze().unwrap()
    custom.operations[0].maximum = 99
    assert_true('"maximum":7}' in openapi_json(frozen))
    assert_equal(frozen.dispatch("GET", "/users/8", auth, provider).status, 422)
    assert_true(
        '"body":{"id":5,"name":"Ada"}' in fixture_json('{"id":5}', True, True)
    )
    assert_true('"status":401' in fixture_json('{"id":5}', False, True))
    assert_true('"status":404' in fixture_json('{"id":5}', True, False))
    assert_true('"status":422' in fixture_json('{"id":-5}', True, True))
    print("slice2 users.get passed")
