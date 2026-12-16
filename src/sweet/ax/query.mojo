"""Offline single-operation reader. Only compiled fixtures are available."""
from sweet.ax.manifest import UserLookup
from sweet.app import users_plan, Auth, MissingUsers, UsersPort
from sweet.http.response import HttpResponse
from sweet.json.serializer import quote, decode_id


def inspect_user() raises -> String:
    var op = users_plan().operations()[0].copy()
    return (
        '{"version":1,"scope":"example","id":'
        + quote(op.operation)
        + ',"method":'
        + quote(op.method)
        + ',"path":'
        + quote(op.path)
        + ',"ports":['
        + quote(op.port)
        + '],"middleware":['
        + quote(UserLookup.middleware)
        + '],"max_id":'
        + String(op.maximum)
        + ',"responses":{"User":'
        + String(op.success)
        + ',"UserMissing":'
        + String(op.errors["UserMissing"])
        + ',"ValidationError":'
        + String(op.errors["ValidationError"])
        + ',"Denied":'
        + String(op.errors["Denied"])
        + '},"scratch_bytes":'
        + String(UserLookup.scratch)
        + ',"summary":'
        + quote(UserLookup.summary)
        + "}"
    )


def fixture_response(
    payload: String, authorized: Bool, found: Bool
) raises -> HttpResponse:
    var plan = users_plan()
    var provider: UsersPort = plan.users
    if not found:
        provider = MissingUsers.get
    var raw = String("invalid")
    try:
        raw = String(decode_id(payload))
    except:
        pass
    var op = plan.operations()[0].copy()
    return plan.dispatch(
        op.method, op.path.replace(":id", raw), Auth(authorized), provider
    )


def run_fixture(payload: String, authorized: Bool, found: Bool) raises -> Int:
    return fixture_response(payload, authorized, found).status


def fixture_json(
    payload: String, authorized: Bool, found: Bool
) raises -> String:
    var response = fixture_response(payload, authorized, found)
    var label = String("authorized-present")
    if not authorized:
        label = "unauthorized"
    elif not found:
        label = "authorized-missing"
    return (
        '{"version":1,"fixture":'
        + quote(label)
        + ',"status":'
        + String(response.status)
        + ',"body":'
        + response.body
        + "}"
    )
