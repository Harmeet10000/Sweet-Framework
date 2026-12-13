"""Conservative source tripwires. These do not resolve types or transitive aliases."""

import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BOUNDS = ROOT / "verification/registry/bounds.json"
OS_CALLS = {
    "accept4",
    "bind",
    "clock_gettime",
    "connect",
    "getsockopt",
    "getrandom",
    "close",
    "epoll_create1",
    "epoll_ctl",
    "epoll_wait",
    "listen",
    "recv",
    "send",
    "sendto",
    "socket",
    "__errno_location",
}
RULES = {
    "ARCH-001": (
        r"\b(?:from|import)\s+(?:sweet\.|\.+)reactor\b",
        "Use a declared port instead of reactor internals",
    ),
    "ARCH-002": (
        r"\b(?:sleep|blocking_read|blocking_connect|open|query_trusted_loopback|execute_result|resolve_until|get_response|post_response)\s*\(",
        "Move blocking calls to an isolated provider",
    ),
    "ARCH-003": (r"\b(?:alloc|unsafe_free|unsafe_leak)\s*\(", "Use a memory owner"),
    "ARCH-004": (r"\benqueue\s*\(\s*(?:request|borrowed)\b", "Transfer owned data"),
    "ARCH-005": (
        r"""\b(?:resolve_port|lookup_provider)\s*\(\s*['"]""",
        "Resolve dependencies during composition",
    ),
    "ARCH-006": (
        r"\b(?:public_operation|Operation)\s*\([^)]*\)",
        "Declare failures explicitly",
    ),
    "ARCH-007": (
        r"\b(?:disabled_log|log_disabled)\s*\([^)]*\w+\(",
        "Defer expensive arguments",
    ),
    "SW301": (
        r"\b(?:OwnedDLHandle|DLHandle|external_call|ffi|python|Python|dlopen|libuv|llhttp|yyjson|c_ares)\b",
        "Use Mojo or an enumerated platform call",
    ),
}


def lint(path, text):
    request = any(
        x in path for x in ("/handlers/", "/operations/", "/routes/", "/middleware/")
    )
    lines = text.splitlines()
    for n, line in enumerate(lines, 1):
        line = line.split("#", 1)[0]
        for key, (pattern, repair) in RULES.items():
            if key in ("ARCH-001", "ARCH-002") and not request:
                continue
            if key == "ARCH-003" and "/memory/" in path:
                continue
            if key == "ARCH-006" and "failures=" in line.replace(" ", ""):
                continue
            if key == "SW301" and path == "src/sweet/platform/linux.mojo":
                if line.strip() == "from std.ffi import external_call":
                    continue
                if line.rstrip().endswith("external_call[") and n < len(lines):
                    line += lines[n].strip()
                calls = re.findall(r'external_call\["(\w+)"', line)
                if calls and all(c in OS_CALLS for c in calls):
                    continue
            if re.search(pattern, line):
                yield {"id": key, "path": path, "line": n, "repair": repair}


def fingerprint():
    folder = ROOT / "verification"
    return {
        str(p.relative_to(folder)): hashlib.sha256(p.read_bytes()).hexdigest()
        for pattern in [
            "tla/*.cfg",
            "tla/*.tla",
            "lean/Sweet/*.lean",
            "lean/*Audit.lean",
            "smt/*.smt2",
            "registry/assumptions.json",
            "registry/invariants.json",
            "simulation/*.py",
            "replay/*.mojo",
            "check.py",
        ]
        for p in sorted(folder.glob(pattern))
    }


def check():
    sources = {
        str(p.relative_to(ROOT)): p.read_text()
        for p in sorted((ROOT / "src/sweet").rglob("*.mojo"))
    }
    errors = [d for path, source in sources.items() for d in lint(path, source)]
    errors.extend(import_boundaries(sources))
    expected = json.loads(BOUNDS.read_text())
    if not expected.get("review") or expected["files"] != fingerprint():
        errors.append(
            {
                "id": "ARCH-008",
                "path": str(BOUNDS.relative_to(ROOT)),
                "repair": "Review changed assumptions, bounds and witness counts before updating hashes",
            }
        )
    return errors


def import_boundaries(sources):
    """Resolve local module aliases conservatively and explain reactor reachability."""
    import io
    import tokenize
    from collections import deque

    paths = {
        path.removeprefix("src/")
        .removesuffix(".mojo")
        .removesuffix("/__init__")
        .replace("/", "."): path
        for path in sources
    }
    edges = {name: {} for name in paths}
    for module, path in paths.items():
        package = (
            module if path.endswith("/__init__.mojo") else module.rpartition(".")[0]
        )
        try:
            tokens = tokenize.generate_tokens(io.StringIO(sources[path]).readline)
            statement = []
            for tok in tokens:
                if tok.type in (
                    tokenize.INDENT,
                    tokenize.DEDENT,
                    tokenize.NL,
                    tokenize.COMMENT,
                ):
                    continue
                if tok.type != tokenize.NEWLINE:
                    if tok.string.strip() and tok.string not in ("(", ")"):
                        statement.append(tok)
                    continue
                line, statement = statement, []
                if not line or line[0].string not in ("from", "import"):
                    continue
                words = [t.string for t in line]
                if "import" not in words:
                    continue
                i = words.index("import")
                root = "".join(words[1:i])
                if root.startswith("."):
                    n = len(root) - len(root.lstrip("."))
                    pieces = package.split(".")
                    root = ".".join(pieces[: len(pieces) - n + 1] + [root[n:]]).rstrip(
                        "."
                    )
                # Preserve identifiers containing 'as' by trimming only alias tokens.
                names = [
                    x.split(" as ")[0]
                    for x in "".join(
                        " as " if x == "as" else x for x in words[i + 1 :]
                    ).split(",")
                ]
                for name in [
                    root,
                    *[(root + "." if root else "") + item for item in names if item],
                ]:
                    if name in paths:
                        edges[module][name] = line[0].start[0]
        except (tokenize.TokenError, IndentationError):
            yield {
                "id": "ARCH-001",
                "path": path,
                "repair": "Resolve incomplete import syntax before graph analysis",
            }
    for name, source_path in paths.items():
        if not any(
            x in source_path
            for x in ("/handlers/", "/operations/", "/routes/", "/middleware/")
        ):
            continue
        queue = deque([[name]])
        visited = {name}
        while queue:
            chain = queue.popleft()
            target = chain[-1]
            if target == "sweet.reactor" or target.startswith("sweet.reactor."):
                if len(chain) > 2 or not re.search(
                    RULES["ARCH-001"][0],
                    sources[source_path].splitlines()[edges[name][chain[1]] - 1],
                ):
                    yield {
                        "id": "ARCH-001",
                        "path": source_path,
                        "line": edges[name][chain[1]],
                        "via": chain,
                        "repair": "Expose a declared port at the first adapter edge",
                    }
                break
            for child in sorted(edges[target]):
                if child not in visited:
                    visited.add(child)
                    queue.append([*chain, child])
