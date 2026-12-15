"""In-memory editor projection over a pinned fixture. No editor or workspace writes."""

import ax


def position(text, byte_offset):
    raw = text.encode()
    ax.require(0 <= byte_offset <= len(raw), "outside document")
    prefix = raw[:byte_offset].decode()
    line = prefix.rsplit("\n", 1)[-1]
    return {"line": prefix.count("\n"), "character": len(line.encode("utf-16-le")) // 2}


def span(text, location):
    line, start, end = location
    lines = text.splitlines(keepends=True)

    def at(column):
        # The restricted fixture tokenizer counts Unicode code points on one line.
        return position(
            text, len(("".join(lines[:line]) + lines[line][:column]).encode())
        )

    return {"start": at(start), "end": at(end)}


def projection(text, graph, revision):
    ax.require(revision == ax.digest(text), "SW451 document changed")
    info = ax.manifest(text, graph)
    return {
        "revision": revision,
        "hover": {"contents": info["summary"], "range": span(text, info["span"])},
        "diagnostics": [
            {
                "code": d["code"],
                "range": span(text, d["span"]),
                "message": d["fix"],
                "data": d,
            }
            for d in ax.diagnostics(info, graph)
        ],
    }


def action(text, revision, version, maximum):
    edits = ax.preview(text, revision, maximum)
    return {
        "version": version,
        "revision": revision,
        "edits": [
            {"range": span(text, e["span"]), "newText": e["text"]} for e in edits
        ],
    }


def stage(text, version, plan):
    ax.require(
        version == plan["version"] and ax.digest(text) == plan["revision"],
        "SW451 stale action",
    )
    if not plan["edits"]:
        return text
    maximum = int(plan["edits"][0]["newText"])
    ax.require(
        plan == action(text, plan["revision"], version, maximum), "SW453 changed action"
    )
    return ax.apply(text, ax.preview(text, plan["revision"], maximum))
