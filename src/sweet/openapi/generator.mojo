from sweet.app import FrozenPlan
from sweet.openapi.spec import operation_json
from sweet.json.serializer import quote


def openapi_json(plan: FrozenPlan) raises -> String:
    var paths = Dict[String, List[String]]()
    for op in plan.operations():
        var path = op.path.replace("/:id", "/{id}")
        if path not in paths:
            paths[path] = List[String]()
        paths[path].append(quote(op.method.lower()) + ":" + operation_json(op))
    var entries = List[String]()
    for key in paths.keys():
        entries.append(quote(key) + ":{" + ",".join(paths[key]) + "}")
    return (
        '{"openapi":"3.1.0","info":{"title":"Sweet","version":"1"},"paths":{'
        + ",".join(entries)
        + "}}"
    )
