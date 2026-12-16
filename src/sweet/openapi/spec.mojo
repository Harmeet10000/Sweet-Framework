from sweet.ax.manifest import OperationSpec
from sweet.json.serializer import quote


def operation_json(op: OperationSpec) raises -> String:
    var schema = (
        '{"type":"integer","minimum":0,"maximum":' + String(op.maximum) + "}"
    )
    var responses = List[String]()
    responses.append(
        quote(String(op.success))
        + ':{"description":"User","content":{"application/json":{"schema":{"type":"object","additionalProperties":false,"required":["id","name"],"properties":{"id":'
        + schema
        + ',"name":{"type":"string"}}}}}}'
    )
    for tag in op.errors.keys():
        responses.append(
            quote(String(op.errors[tag]))
            + ':{"description":'
            + quote(tag)
            + ',"content":{"application/problem+json":{"schema":{"type":"object","required":["type","title","status"]}}}}'
        )
    return (
        '{"operationId":'
        + quote(op.operation)
        + ',"parameters":[{"name":"id","in":"path","required":true,"schema":'
        + schema
        + '}],"responses":{'
        + ",".join(responses)
        + "}}"
    )
