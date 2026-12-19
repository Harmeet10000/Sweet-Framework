"""Cross-file drift checks. Pure file reads: no subprocess, network or TOML parser."""

import json
import re
from pathlib import Path
from urllib.parse import unquote

LIMIT = 200
RETIRED = frozenset(
    {
        # Superseded 2026-12-13 and kept, not deleted. Its requirements.md says
        # "Retain this file for historical traceability" and its tasks.md says
        # "execute against the upgraded authoritative specifications".
        # `.kiro/specs/README.md` links it only as a historical spec, so no
        # registry row may own an invariant there. A name may outlive its
        # directory: this set is never checked against the tree.
        "http-client-and-logger-enhancement",
    }
)
LOCKED = re.compile(
    r"/([\w-]+)/[\w-]+/mojo(?:-(compiler|python))?-(\d[^\s/]*)-([^\s/]+)\.conda"
)
MARKER = re.compile(r"marker\s*=\s*f?[\"']Mojo \d")
DERIVED = re.compile(r"(?<!def )locked_mojo_version\(\)")
CLAUSE = re.compile(r"(>=|<=|==|!=|>|<|=)?\s*(\d+(?:\.\d+)*|\d+(?:\.\d+)*\.[*x]|\*)")
OPS = {
    ">": lambda order: order > 0,
    ">=": lambda order: order >= 0,
    "<": lambda order: order < 0,
    "<=": lambda order: order <= 0,
    "=": lambda order: order == 0,
    "==": lambda order: order == 0,
    "!=": lambda order: order != 0,
}
# A citation, then at most four plain words, then the verb: the report is the
# subject. A sentence end or a closing bracket stops the gap, so a live document
# that "defines" something on the same line as a citation passes.
GAP = r"(?:\s+[^\s();:]{1,40}(?<!\.)){0,4}"
FENCE = re.compile(r"\s*(`{3,}|~{3,})")
CODE = re.compile(r"`[^`]*`")
LINK = re.compile(r"\[([^\]]*)\]\(([^()\s]*)\)")
DESTINATION = r"(<[^>]*>|[^\s()]+(?:\([^()\s]*\)[^\s()]*)*)"
MD_LINK = re.compile(r"\[[^\]]*\]\(\s*" + DESTINATION + r'\s*("[^"]*")?\s*\)')
SCHEME = re.compile(r"[a-zA-Z][a-zA-Z0-9+.-]*:")


def lines(path):
    return path.read_text().splitlines() if path.is_file() else None


def table(text, name):
    """Yield (line, text) inside the `[name]` table of a small TOML document."""
    current = None
    for n, line in enumerate(text or [], 1):
        head = re.match(r"\s*\[([^\]]+)\]", line)
        if head:
            current = head[1].strip()
        if current == name:
            yield n, line


def version(text):
    """'1.3.0' -> (1, 3, 0); None for anything but a dotted integer release."""
    try:
        return tuple(int(part) for part in text.split("."))
    except ValueError:
        return None


def order(left, right):
    """-1, 0 or 1 for dotted versions of any length."""
    size = max(len(left), len(right))
    left += (0,) * (size - len(left))
    right += (0,) * (size - len(right))
    return (left > right) - (left < right)


def clauses(spec):
    """Parse '>=1.3.0,<1.4.0' into [(operator, bound)], or None when unparsable."""
    parsed = []
    for clause in filter(None, (part.strip() for part in spec.split(","))):
        found = CLAUSE.fullmatch(clause)
        if not found:
            return None
        op, bound = found[1] or "==", found[2]
        if bound == "*":
            continue
        if bound.endswith((".x", ".*")):
            if op not in ("=", "=="):
                return None
            prefix = version(bound[:-2])
            parsed += [(">=", prefix), ("<", prefix[:-1] + (prefix[-1] + 1,))]
        else:
            parsed.append((op, version(bound)))
    return parsed


def inside(parsed, have):
    return all(OPS[op](order(have, bound)) for op, bound in parsed)


def toolchain(root):
    """pixi.toml range, pixi.lock build, pyproject.toml mirror and check.py agree."""
    found = []
    pixi = lines(root / "pixi.toml")
    line = spec = None
    for n, text in table(pixi, "dependencies"):
        requirement = re.match(r"\s*mojo\s*=\s*[\"']([^\"']+)[\"']", text)
        if requirement:
            line, spec = n, requirement[1]
    parsed = clauses(spec) if spec else None
    if line is None:
        found.append("pixi.toml:1: no Mojo requirement under [dependencies]")
    elif parsed is None:
        found.append(f"pixi.toml:{line}: cannot parse the Mojo range {spec!r}")
    for n, text in table(pixi, "workspace"):
        if "nightly" in text.partition("#")[0]:
            found.append(f"pixi.toml:{n}: nightly channel; use the stable max channel")
    # (package, version, build) -> (first line, channel). Each URL is listed twice.
    builds = {}
    for n, text in enumerate(lines(root / "pixi.lock") or [], 1):
        for m in LOCKED.finditer(text):
            package = "mojo" + ("-" + m[2] if m[2] else "")
            builds.setdefault((package, m[3], m[4]), (n, m[1]))
    entries = sorted(builds.items(), key=lambda item: item[1])
    releases = sorted(
        {
            v
            for (package, v, build) in builds
            if package == "mojo" and build == "release" and version(v)
        }
    )
    for (package, v, build), (n, channel) in entries:
        release = version(v) and "nightly" not in channel
        if not release or (package == "mojo" and build != "release"):
            found.append(
                f"pixi.lock:{n}: nightly or non-release build {package}-{v}-{build}"
                f" on channel {channel}"
            )
        elif package != "mojo" and len(releases) == 1 and v != releases[0]:
            found.append(f"pixi.lock:{n}: {package} {v} disagrees with mojo {releases[0]}")
    if not releases:
        found.append(
            "pixi.lock:1: no locked Mojo release; expected one mojo-X.Y.Z-release.conda"
        )
    else:
        first = min(n for (p, v, b), (n, channel) in entries if p == "mojo" and v in releases)
        if len(releases) > 1:
            found.append(f"pixi.lock:{first}: {len(releases)} locked Mojo releases {releases}")
        elif parsed is not None and not inside(parsed, version(releases[0])):
            found.append(
                f"pixi.lock:{first}: locked Mojo {releases[0]} lies outside the"
                f" pixi.toml:{line} range {spec!r}"
            )
    for n, mirror in pep508(lines(root / "pyproject.toml"), "mojo"):
        if mirror.replace(" ", "") != (spec or "").replace(" ", ""):
            other = f"pixi.toml:{line} {spec!r}" if line else "pixi.toml [dependencies]"
            found.append(f"pyproject.toml:{n}: Mojo requirement {mirror!r} differs from {other}")
    check = lines(root / "verification/check.py") or []
    for n, text in enumerate(check, 1):
        if MARKER.search(text):
            found.append(
                f"verification/check.py:{n}: hard-coded compiler marker; derive it"
                " from pixi.lock with locked_mojo_version()"
            )
    if not any(DERIVED.search(text) for text in check):
        found.append(
            "verification/check.py:1: the compiler marker is no longer derived from"
            " pixi.lock; call locked_mojo_version()"
        )
    return found


def pep508(text, name):
    """Yield (line, specifier) for each PEP 508 `name` in `[project].dependencies`."""
    array = False
    for n, line in table(text, "project"):
        if re.match(r"\s*dependencies\s*=\s*\[", line):
            array = True
        if array:
            for quoted in re.findall(r"[\"']([^\"']+)[\"']", line):
                found = re.fullmatch(
                    r"\s*([A-Za-z0-9][-\w.]*)\s*(?:\[[^\]]*\])?\s*([^;]*?)\s*(?:;.*)?",
                    quoted,
                )
                if found and found[1].lower() == name:
                    yield n, found[2]
            if "]" in line:
                array = False


def owners(root):
    """Every registry owner is a live package directory with a requirements.md."""
    path = root / "verification/registry/invariants.json"
    text = path.read_text()
    rows = json.loads(text)
    places = list(re.finditer(r"\"owner\"\s*:\s*\"([^\"]*)\"", text))
    if [m[1] for m in places] != [row["owner"] for row in rows]:
        raise ValueError("registry owner values do not match their JSON text")
    found = []
    for row, m in zip(rows, places):
        n = text.count("\n", 0, m.start()) + 1
        where = f"{path.relative_to(root)}:{n}"
        name = row["owner"]
        if "/" in name or name in ("", ".", ".."):
            found.append(f"{where}: {row['id']} owner {name!r} is not a package under .kiro/specs")
        elif name in RETIRED:
            found.append(f"{where}: {row['id']} names the retired package {name!r} as owner")
        elif not (root / ".kiro/specs" / name / "requirements.md").is_file():
            found.append(f"{where}: {row['id']} owner {name!r} has no requirements.md")
    return found


def specs(root):
    """Live spec prose: no `history/` directory and no session transcript."""
    for path in sorted((root / ".kiro/specs").rglob("*.md")):
        parts = path.relative_to(root / ".kiro/specs").parts
        if "history" not in parts and path.name != "grok-session-transcript.md":
            yield path


def patterns(root):
    """Citations of a research report and the shapes that make one binding.

    A report is cited by its `docs/research/` path, its bare `NN-name` stem or its
    `R<n>` label, all taken from the files under docs/research. It is binding when
    it is the subject of an authority verb, the complement of one, the `per` of an
    obligation, or a subject-less clause such as "normative for". A merge record
    ("merged per R10") carries no obligation and passes.
    """
    stems, labels = set(), set()
    for path in (root / "docs/research").rglob("*.md"):
        found = re.match(r"(\d+)([a-z]?)-", path.name)
        if found:
            stems.add(path.stem)
            labels.add("R" + str(int(found[1])) + found[2])
    # One non-capturing group, so a suffix binds to the whole citation.
    cite = "(?:docs/research/[\\w./#-]*"
    if stems:
        cite += "|(?<![\\w/.-])(?:%s)(?![\\w-])" % "|".join(map(re.escape, sorted(stems)))
    if labels:
        cite += "|(?<!\\w-)(?:%s)(?!\\w)" % "|".join(sorted(labels))
    cite += ")"
    subject = (
        r"\s+(?P<phrase>defines|governs|mandates|is the definition|is normative"
        r"|is authoritative|is the ground truth)\b"
    )
    complement = (
        r"\b(?P<phrase>(?:defined|governed|specified)\s+(?:by|in|per)"
        r"|normative\s+per)\b" + GAP + r"\s+(?:the\s+)?"
    )
    obligation = r"\b(?:SHALL|must|required|binding)\b[^.;|]{0,160}?\b(?P<phrase>per)\s+(?:the\s+)?"
    clause = (
        r"(?<![\w-])(?P<phrase>(?:normative|authoritative|binding)\s+for\b"
        r"|(?:is|are)\s+binding\b)"
    )
    return [
        re.compile(cite),
        re.compile(cite + r"`?" + GAP + subject, re.IGNORECASE),
        re.compile(complement + cite, re.IGNORECASE),
        re.compile(obligation + cite, re.IGNORECASE),
        re.compile(clause, re.IGNORECASE),
    ]


def research_references(root):
    """`docs/research/**` is decision support. Live specs may cite it only as provenance."""
    cite, *rules = patterns(root)
    found = []
    for path in specs(root):
        for n, line in enumerate(path.read_text(errors="replace").splitlines(), 1):
            line = LINK.sub(
                lambda m: m[1] + (" " + m[2] if cite.search(m[2]) else ""), line
            )
            if not cite.search(line):
                continue
            for rule in rules:
                hit = rule.search(line)
                if hit:
                    found.append(
                        f"{path.relative_to(root)}:{n}: cites a research report as"
                        f" authority ({hit['phrase'].lower().strip()!r})"
                    )
                    break
    return found


def prose(path):
    """Yield (line, text) outside fenced code, with inline code removed."""
    fence = None
    for n, line in enumerate(path.read_text(errors="replace").splitlines(), 1):
        found = FENCE.match(line)
        if found:
            if fence is None:
                fence = found[1][0]
            elif fence == found[1][0]:
                fence = None
            continue
        if fence is None:
            yield n, CODE.sub("", line)


def broken(root, path):
    """Yield (line, target) for each local link whose file or directory is absent."""
    for n, line in prose(path):
        for m in MD_LINK.finditer(line):
            raw = m[1].removeprefix("<").removesuffix(">")
            target = unquote(raw.partition("#")[0].partition("?")[0])
            if not target or SCHEME.match(raw) or target.startswith("//"):
                continue
            if target.startswith("/"):
                resolved = root / target.lstrip("/")
            else:
                resolved = path.parent / target
            if not resolved.exists():
                yield n, raw


def docs(root):
    """`docs/**/*.md` except the immutable research reports."""
    for path in sorted((root / "docs").rglob("*.md")):
        if path.relative_to(root / "docs").parts[0] != "research":
            yield path


def local_links(root):
    """Every relative link in live specs, root Markdown and other docs resolves."""
    found = []
    for path in [*specs(root), *sorted(root.glob("*.md")), *docs(root)]:
        for n, raw in broken(root, path):
            found.append(f"{path.relative_to(root)}:{n}: broken link to {raw!r}")
    return found


def link_counts(root):
    """Broken links in areas deliberately not gated. Informational, not violations."""
    history = [p for p in sorted((root / ".kiro/specs").rglob("*.md")) if "history" in p.parts]
    research = sorted((root / "docs/research").rglob("*.md"))
    return {
        ".kiro/specs/**/history": sum(1 for p in history for _ in broken(root, p)),
        "docs/research": sum(1 for p in research for _ in broken(root, p)),
    }


def run_all(root):
    return {
        "toolchain": toolchain(root),
        "owners": owners(root),
        "research_references": research_references(root),
        "local_links": local_links(root),
    }
