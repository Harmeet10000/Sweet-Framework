"""Offline single-operation reader. Only compiled fixtures are available."""
from sweet.ax.manifest import UserLookup, dispatch
from sweet.json.serializer import quote, decode_id


def inspect_user() raises -> String:
    return (
        '{"version":1,"scope":"example","id":'
        + quote(UserLookup.operation)
        + ',"method":'
        + quote(UserLookup.method)
        + ',"path":'
        + quote(UserLookup.path)
        + ',"ports":['
        + quote(UserLookup.port)
        + '],"middleware":['
        + quote(UserLookup.middleware)
        + '],"max_id":'
        + String(UserLookup.max_id)
        + ',"responses":{"User":'
        + String(UserLookup.ok)
        + ',"UserMissing":'
        + String(UserLookup.missing)
        + ',"ValidationError":'
        + String(UserLookup.invalid)
        + ',"Denied":'
        + String(UserLookup.denied)
        + '},"scratch_bytes":'
        + String(UserLookup.scratch)
        + ',"summary":'
        + quote(UserLookup.summary)
        + "}"
    )


def run_fixture(payload: String, authorized: Bool, found: Bool) -> Int:
    try:
        return dispatch(decode_id(payload), authorized, found)
    except:
        return UserLookup.invalid
