#!/usr/bin/env python3
"""Resumable author -> check -> adversarial review -> fixer loop for Sweet specs.

External tooling: never imported into Sweet or its application builds.
Requires the `opencode` CLI for model stages; deterministic checks use Python stdlib.
"""

from __future__ import annotations

import argparse
import difflib
import fcntl
import hashlib
import json
import os
import re
import shlex
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
STATE_FILE = "state.json"
ANSI = re.compile(r"\x1b\[[0-9;?]*[ -/]*[@-~]")
VERDICT = re.compile(r"VERDICT:\s*(APPROVE|CHANGES_REQUIRED)\b", re.IGNORECASE)
LINK = re.compile(r"!?\[[^\]]*\]\(([^)\n]+)\)")
FORBIDDEN = (
    (re.compile(r"\bfn\b"), "fn"),
    (re.compile(r"\bborrowed\b"), "borrowed"),
    (re.compile(r"\binout\b"), "inout"),
    (re.compile(r"\bStringSlice\b"), "StringSlice"),
    (re.compile(r"\bInlineArray\b"), "InlineArray"),
)
NEGATION = re.compile(
    r"\b(no|not|never|forbid|forbidden|ban|banned|reject|rejected|removed|instead of|0\.26|old)\b",
    re.IGNORECASE,
)


def now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relpath(path: Path) -> str:
    try:
        return str(path.relative_to(ROOT))
    except ValueError:
        return str(path)


def git(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *args], cwd=ROOT, text=True, capture_output=True, check=False
    )


def git_paths() -> set[str]:
    result = git("status", "--porcelain=v1", "--untracked-files=all")
    paths = set()
    for line in result.stdout.splitlines():
        if len(line) < 4:
            continue
        raw = line[3:]
        if " -> " in raw:
            raw = raw.split(" -> ", 1)[1]
        paths.add(raw.strip().strip('"'))
    return paths


def strip_ansi(text: str) -> str:
    return ANSI.sub("", text)


def markdown_body(text: str) -> list[str]:
    out = []
    fenced = False
    for line in text.splitlines():
        if line.lstrip().startswith("```"):
            fenced = not fenced
            continue
        if not fenced:
            out.append(line)
    return out


def local_link_failures(rel: str) -> list[str]:
    path = ROOT / rel
    text = path.read_text(errors="replace")
    failures = []
    for line_no, line in enumerate(markdown_body(text), 1):
        for match in LINK.finditer(line):
            target = match.group(1).strip().split()[0].strip("<>")
            if not target or target.startswith(("#", "http://", "https://", "mailto:", "tel:", "data:")):
                continue
            target = target.split("#", 1)[0]
            if not target or "{" in target or "..." in target or target.endswith("..."):
                continue
            candidate = (
                ROOT / target.lstrip("/")
                if target.startswith("/")
                else (path.parent / target)
            )
            if not candidate.exists():
                failures.append(f"{rel}:{line_no}: broken local link `{match.group(1).strip()}`")
    return failures


def vocab_failures(rel: str, added_lines: list[str]) -> list[str]:
    failures = []
    for line_no, line in added_lines:
        if NEGATION.search(line):
            continue
        for pattern, label in FORBIDDEN:
            if pattern.search(line):
                failures.append(f"{rel}:{line_no}: forbidden pre-1.2 Mojo token `{label}`")
    return failures


def added_lines_from(old_lines: list[str], new_lines: list[str]) -> list[tuple[int, str]]:
    out = []
    matcher = difflib.SequenceMatcher(a=old_lines, b=new_lines)
    for tag, _i1, _i2, j1, j2 in matcher.get_opcodes():
        if tag in ("insert", "replace"):
            for j in range(j1, j2):
                out.append((j + 1, new_lines[j]))
    return out


def diff_from(old_lines: list[str], new_lines: list[str], rel: str) -> str:
    old = [line + "\n" for line in old_lines]
    new = [line + "\n" for line in new_lines]
    return "".join(
        difflib.unified_diff(old, new, fromfile=f"a/{rel}", tofile=f"b/{rel}", lineterm="\n")
    )


def read_text(rel: str, limit: int = 120000) -> str:
    path = ROOT / rel
    if not path.is_file():
        return f"[missing: {rel}]"
    text = path.read_text(errors="replace")
    if len(text) > limit:
        return text[:limit] + f"\n[truncated at {limit} characters; read file directly]\n"
    return text


def run_command(
    argv: list[str], timeout: int, log_path: Path, cwd: Path = ROOT
) -> dict:
    start = time.monotonic()
    log_path.parent.mkdir(parents=True, exist_ok=True)
    with log_path.open("w") as stream:
        try:
            proc = subprocess.run(
                argv,
                cwd=cwd,
                stdout=stream,
                stderr=subprocess.STDOUT,
                text=True,
                timeout=timeout,
                check=False,
            )
            code = proc.returncode
        except subprocess.TimeoutExpired:
            stream.write(f"\n[timeout after {timeout}s]\n")
            code = 124
        except OSError as error:
            stream.write(f"\n[exec error: {error}]\n")
            code = 127
    return {
        "argv": argv,
        "returncode": code,
        "seconds": round(time.monotonic() - start, 3),
        "log": relpath(log_path),
    }


def parse_opencode(log_path: Path) -> dict:
    text_parts = []
    tokens = {"total": 0, "input": 0, "output": 0, "reasoning": 0, "cache_read": 0, "cache_write": 0}
    cost = 0.0
    for raw in log_path.read_text(errors="replace").splitlines():
        raw = raw.strip()
        if not raw.startswith("{"):
            continue
        try:
            event = json.loads(raw)
        except json.JSONDecodeError:
            continue
        part = event.get("part") or {}
        if event.get("type") == "text" and isinstance(part.get("text"), str):
            text_parts.append(part["text"])
        if event.get("type") == "step_finish":
            usage = part.get("tokens") or {}
            cache = usage.get("cache") or {}
            for key, source in (
                ("total", "total"),
                ("input", "input"),
                ("output", "output"),
                ("reasoning", "reasoning"),
            ):
                tokens[key] += int(usage.get(source) or 0)
            tokens["cache_read"] += int(cache.get("read") or 0)
            tokens["cache_write"] += int(cache.get("write") or 0)
            cost += float(event.get("cost") or part.get("cost") or 0.0)
    return {"text": strip_ansi("\n".join(text_parts)).strip(), "tokens": tokens, "cost": round(cost, 4)}


class Loop:
    def __init__(self, state_dir: Path):
        self.state_dir = state_dir.resolve()
        self.path = self.state_dir / STATE_FILE
        if not self.path.is_file():
            raise SystemExit(f"missing state file: {self.path}")
        self.state = json.loads(self.path.read_text())
        self.config = self.state["config"]
        self.root = ROOT

    def save(self) -> None:
        self.state["updated_at"] = now()
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.state, indent=2) + "\n")
        tmp.replace(self.path)

    def record(self, key: str, value: dict) -> None:
        self.state["steps"][key] = value
        self.save()

    def baseline_path(self, rel: str) -> Path:
        return self.state_dir / "baseline" / rel

    def old_lines(self, rel: str) -> list[str]:
        path = self.baseline_path(rel)
        if not path.is_file():
            return []
        return path.read_text(errors="replace").splitlines()

    def added_lines(self, rel: str) -> list[tuple[int, str]]:
        path = self.root / rel
        if not path.is_file():
            return []
        return added_lines_from(self.old_lines(rel), path.read_text(errors="replace").splitlines())

    def target_diff(self) -> str:
        chunks = []
        for rel in self.targets():
            current = self.root / rel
            old = self.old_lines(rel)
            new = current.read_text(errors="replace").splitlines() if current.is_file() else []
            diff = diff_from(old, new, rel)
            if diff:
                chunks.append(diff)
            elif old != new:
                chunks.append(f"--- {rel}: newline-only change ---\n")
        return "".join(chunks) or "no changes relative to loop baseline\n"

    def get(self, key: str) -> dict | None:
        value = self.state["steps"].get(key)
        if value and value.get("completed"):
            return value
        return None

    def artifact(self, rel: str) -> Path:
        path = (self.root / rel).resolve()
        if self.root not in path.parents and path != self.root:
            raise SystemExit(f"path escapes repository: {rel}")
        return path

    def targets(self) -> list[str]:
        return self.config["targets"]

    def model_call(
        self,
        key: str,
        model: str,
        agent: str,
        prompt: str,
        timeout: int,
    ) -> dict:
        prefix = self.state_dir / "logs" / key
        log = prefix.with_suffix(".jsonl")
        argv = [
            "opencode",
            "run",
            "--pure",
            "--auto",
            "--format",
            "json",
            "--agent",
            agent,
            "-m",
            model,
            prompt,
        ]
        step = run_command(argv, timeout, log)
        parsed = parse_opencode(log)
        step.update(
            {
                "completed": True,
                "key": key,
                "model": model,
                "agent": agent,
                "text_path": "",
                "text_sha256": hashlib.sha256(parsed["text"].encode()).hexdigest(),
                "tokens": parsed["tokens"],
                "cost": parsed["cost"],
                "finished_at": now(),
            }
        )
        if step["returncode"] != 0 or not parsed["text"]:
            step["completed"] = False
            step["error"] = parsed["text"][-2000:] if parsed["text"] else "empty model output"
            self.record(key, step)
            raise RuntimeError(f"{key} failed (exit {step['returncode']}); see {step['log']}")
        text_path = prefix.with_suffix(".md")
        text_path.write_text(parsed["text"] + "\n")
        step["text_path"] = relpath(text_path)
        self.record(key, step)
        return {"step": step, "text": parsed["text"]}

    def state_prefix(self) -> str:
        if self.state_dir.is_relative_to(self.root):
            return self.state_dir.relative_to(self.root).as_posix()
        return ""

    def snapshot_scope(self) -> dict:
        state_prefix = self.state_prefix()
        dirty = {}
        for path in sorted(git_paths()):
            if state_prefix and (path == state_prefix or path.startswith(state_prefix + "/")):
                continue
            candidate = self.root / path
            dirty[path] = sha256(candidate) if candidate.is_file() else "<missing>"
        return {"dirty_hashes": dirty}

    def check_scope(self, key: str) -> list[str]:
        baseline = self.state.get("scope_baseline")
        if not baseline:
            return []
        current = self.snapshot_scope()["dirty_hashes"]
        allowed = set(self.targets())
        violations = []
        for path in sorted(set(baseline["dirty_hashes"]) | set(current)):
            if path in allowed:
                continue
            if path not in current:
                candidate = self.root / path
                now = sha256(candidate) if candidate.is_file() else "<missing>"
                if now != baseline["dirty_hashes"][path]:
                    violations.append(f"scope violation: path left the dirty set `{path}` (restored/deleted against baseline)")
                continue
            if baseline["dirty_hashes"].get(path) != current[path]:
                violations.append(f"scope violation: unexpected path touched `{path}`")
        return violations

    def deterministic_checks(self, key: str) -> dict:
        checks = []
        targets = self.targets()
        scope = self.check_scope(key)
        checks.append(
            {
                "name": "scope",
                "passed": not scope,
                "detail": "\n".join(scope) if scope else "only declared targets changed",
            }
        )
        whitespace = []
        header = []
        links = []
        vocab = []
        for rel in targets:
            path = self.artifact(rel)
            if not path.is_file():
                whitespace.append(f"{rel}: target file missing")
                continue
            text = path.read_text(errors="replace")
            if not text.strip():
                whitespace.append(f"{rel}: target file is empty")
            for line_no, line in enumerate(text.splitlines(), 1):
                if line.rstrip(" \t") != line:
                    whitespace.append(f"{rel}:{line_no}: trailing whitespace")
            if not any(line.startswith("# ") for line in markdown_body(text)):
                header.append(f"{rel}: missing H1 heading")
            links.extend(local_link_failures(rel))
            if rel.startswith(".kiro/specs/"):
                vocab.extend(vocab_failures(rel, self.added_lines(rel)))
        checks.append(
            {
                "name": "markdown-structure",
                "passed": not whitespace and not header,
                "detail": "\n".join(whitespace + header) if (whitespace or header) else "targets exist, non-empty, H1 present, no trailing whitespace",
            }
        )
        checks.append(
            {
                "name": "local-links",
                "passed": not links,
                "detail": "\n".join(links) if links else "all local markdown links resolve",
            }
        )
        checks.append(
            {
                "name": "mojo-vocabulary",
                "passed": not vocab,
                "detail": "\n".join(vocab) if vocab else "no forbidden pre-1.2 tokens in added spec lines",
            }
        )
        for i, cmd in enumerate(self.config.get("check_cmds") or [], 1):
            log = self.state_dir / "logs" / f"{key}-cmd-{i}.log"
            result = run_command(shlex.split(cmd), int(self.config["timeout"]), log)
            detail = log.read_text(errors="replace")[-4000:]
            checks.append(
                {
                    "name": f"cmd:{cmd}",
                    "passed": result["returncode"] == 0,
                    "detail": detail if result["returncode"] != 0 else "passed",
                    **result,
                }
            )
        verify = self.config.get("verify") or "none"
        if verify != "none":
            log = self.state_dir / "logs" / f"{key}-verify-{verify}.log"
            argv = ["python3", "verification/sweet", "verify", f"--{verify}"]
            result = run_command(argv, max(int(self.config["timeout"]), 700), log)
            detail = log.read_text(errors="replace")[-4000:]
            checks.append(
                {
                    "name": f"verify:{verify}",
                    "passed": result["returncode"] == 0,
                    "detail": detail if result["returncode"] != 0 else "passed",
                    **result,
                }
            )
        hard = [c for c in checks if c["name"] != "mojo-vocabulary" or self.config.get("vocab_strict", True)]
        passed = all(c["passed"] for c in hard)
        result = {"passed": passed, "checks": checks, "at": now()}
        self.record(key, {"completed": True, "key": key, "result": result})
        self.state["last_checks"] = result
        self.save()
        return result

    def check_summary(self, result: dict) -> str:
        lines = []
        for check in result["checks"]:
            status = "PASS" if check["passed"] else "FAIL"
            lines.append(f"- [{status}] {check['name']}: {check.get('detail', '')[:2500]}")
        return "\n".join(lines)

    def author_prompt(self) -> str:
        targets = "\n".join(f"- {t}" for t in self.targets())
        return f"""You are the author in a Sweet specification/research loop.

Repository root: {self.root}
Task file: {self.config['task']}
You may create or modify ONLY these paths:
{targets}

Instructions:
1. Read the task file and the sources it names.
2. Produce or update the target artifact(s) so the task is fully satisfied.
3. Do not edit any other file, do not modify OKF or pre-existing user work, and do not run git commit/stash/reset/clean. No destructive commands.
4. Use the repository's pinned Mojo vocabulary (the syntax current since Mojo 1.2; the pin is in `pixi.toml`) if writing spec text: def, (imm)/mut/var/out/deinit/ref, StringSpan, Array, alloc(Layout). Never fn/borrowed/inout/^ transfer/StringSlice/InlineArray.
5. Mark every proposed requirement/invariant/test ID PROPOSED and name its owning spec.
6. Write the files directly with your tools, then end with a short summary of changes and open questions.
"""

    def fixer_prompt(self, key: str, feedback: str) -> str:
        targets = "\n".join(f"- {t}" for t in self.targets())
        return f"""You are the fixer in a Sweet specification/research loop.

Repository root: {self.root}
Task file: {self.config['task']}
You may modify ONLY these paths:
{targets}

Apply ONLY accepted fixes for the findings below to the target file(s). Do not add unrelated edits. The author's reasoning is intentionally withheld. Preserve evidence citations, PROPOSED markers, and existing user changes. No git commit/stash/reset/clean.

Deterministic checks and/or adversarial review findings ({key}):
{feedback}

Use the repository's pinned Mojo vocabulary (syntax current since Mojo 1.2; see "Toolchain syntax and upgrade obligations" in `.kiro/specs/sweet-api-framework/mojo-stability.md`) for new/amended spec text. After editing, end with a concise list of what you changed and what you rejected and why.
"""

    def reviewer_prompt(self, index: int, total: int) -> str:
        targets = "\n".join(f"- {t}" for t in self.targets())
        diff = self.target_diff()
        if len(diff) > 60000:
            diff = diff[:60000] + "\n[diff truncated; read target files directly]\n"
        checks = self.state.get("last_checks") or {}
        return f"""You are adversarial reviewer {index + 1} of {total} in a Sweet specification/research loop.
Assume the artifact is wrong. Your job is falsification, not praise.

Context is intentionally split: you get the task brief, the target file(s), the diff, and deterministic check results only. Do NOT read author/fixer logs, other reviewer outputs, or unrelated repository files; everything you need is in this prompt, so do not glob or search the repository. Do NOT edit any file.

Task file: {self.config['task']}
Targets:
{targets}

Task brief:
{read_text(self.config['task'], 30000)}

Current target content:
{''.join(f'\n--- {t} ---\n' + read_text(t) for t in self.targets())}

Diff:
{diff}

Deterministic checks:
{self.check_summary(checks) if checks else 'not run'}

Review for:
- factual claims without exact citations; inference presented as fact; stale/contradicted OKF claims vs revisions/research-and-corrections.md
- ID collisions across owner specs; PROPOSED markers missing; cross-spec contradictions
- missing testable acceptance criteria / verification obligations; unstated failure semantics
- pinned Mojo vocabulary violations (pre-1.2 tokens) or S1/N1/ground-truth conflicts
- scope creep, filler, and anything the task required but the artifact omitted

Return concise markdown findings with severity (blocking/major/minor), exact file:line evidence, and a concrete fix. End with a final line that is exactly `VERDICT: APPROVE` if there are no blocking or major findings, otherwise `VERDICT: CHANGES_REQUIRED`.
"""

    def run_stage(self, key: str, model: str, agent: str, prompt: str) -> dict:
        existing = self.get(key)
        if existing:
            return existing
        self.state["status"] = "running"
        self.save()
        timeout = int(self.config["timeout"])
        return self.model_call(key, model, agent, prompt, timeout)["step"]

    def author(self) -> None:
        if not self.state.get("scope_baseline"):
            self.state["scope_baseline"] = self.snapshot_scope()
            self.save()
        self.run_stage("author", self.config["author_model"], self.config.get("author_agent", "build"), self.author_prompt())
        self.state["phase"] = "author-check-1"
        self.save()

    def run_checks_with_fixes(self, label: str) -> bool:
        attempt = 0
        max_fix = int(self.config.get("max_check_fixes", 2))
        while True:
            attempt += 1
            key = f"{label}-check-{attempt}"
            result = self.deterministic_checks(key)
            if result["passed"]:
                self.state["phase"] = "review"
                self.save()
                return True
            if attempt > max_fix:
                self.state["status"] = "blocked"
                self.state["phase"] = "blocked-checks"
                self.state["block_reason"] = f"deterministic checks still failing after {max_fix} fix attempts"
                self.save()
                return False
            fix_key = f"{label}-fix-{attempt}"
            prompt = self.fixer_prompt(key, self.check_summary(result))
            self.run_stage(fix_key, self.config["fixer_model"], self.config.get("fixer_agent", "build"), prompt)

    def targets_digest(self) -> str:
        h = hashlib.sha256()
        for rel in self.targets():
            h.update(rel.encode() + b"\0")
            path = self.root / rel
            h.update(path.read_bytes() if path.is_file() else b"<missing>")
            h.update(b"\0")
        return h.hexdigest()

    def review(self, iteration: int) -> bool:
        digest = self.targets_digest()
        for idx in range(len(self.config["reviewers"])):
            key = f"iter-{iteration}-review-{idx}"
            step = self.state["steps"].get(key)
            if step and step.get("completed") and step.get("targets_digest") not in (None, digest):
                del self.state["steps"][key]
                self.state.pop("review_verdicts", None)
        reviewers = self.config["reviewers"]
        results = []
        for idx, reviewer in enumerate(reviewers):
            key = f"iter-{iteration}-review-{idx}"
            prompt = self.reviewer_prompt(idx, len(reviewers))
            step = self.run_stage(key, reviewer["model"], reviewer.get("agent", "plan"), prompt)
            text_path = Path(step["text_path"])
            if not text_path.is_absolute():
                text_path = self.root / text_path
            text = text_path.read_text(errors="replace")
            matches = VERDICT.findall(text)
            if not matches:
                self.state["status"] = "blocked"
                self.state["phase"] = "blocked-review-format"
                self.state["block_reason"] = f"{key} missing VERDICT line; see {step.get('log')}"
                self.save()
                return False
            verdict = matches[-1].upper()
            step["verdict"] = verdict
            step["targets_digest"] = digest
            self.record(key, step)
            results.append((key, verdict, text))
        blocking = [r for r in results if r[1] != "APPROVE"]
        if not blocking:
            self.state["review_verdicts"] = {k: v for k, v, _ in results}
            self.state["phase"] = "done"
            self.state["status"] = "done"
            self.state["finished_at"] = now()
            self.save()
            return True
        feedback = "\n\n".join(
            f"### Reviewer {k} ({v})\n{text}" for k, v, text in results
        )
        if len(feedback) > 90000:
            feedback = feedback[:90000] + "\n[feedback truncated]\n"
        fix_key = f"iter-{iteration}-fixer"
        self.run_stage(fix_key, self.config["fixer_model"], self.config.get("fixer_agent", "build"), self.fixer_prompt("review", feedback))
        self.state["review_verdicts"] = {k: v for k, v, _ in results}
        self.state["phase"] = "fix-check-1"
        self.save()
        return False

    def run(self) -> int:
        max_iterations = int(self.config["max_iterations"])
        if self.state["status"] == "done":
            return 0
        while True:
            phase = self.state.get("phase", "author")
            if phase == "author":
                self.author()
            elif phase == "author-check-1" or phase == "fix-check-1" or phase.startswith("review-check-"):
                if phase == "author-check-1":
                    label = "author"
                elif phase == "fix-check-1":
                    label = f"iter-{self.state['iteration'] or 1}-postfix"
                else:
                    label = phase.rsplit("-check-", 1)[0]
                # A resumed check/fix sequence must reuse the same attempt numbering.
                if phase == "author-check-1":
                    self.state["check_label"] = "author"
                    self.state["check_attempt"] = 0
                elif phase == "fix-check-1":
                    self.state["check_label"] = label
                    self.state["check_attempt"] = 0
                ok = self.run_checks_with_fixes(self.state.get("check_label", label))
                if not ok:
                    return 1
            elif phase == "review":
                iteration = self.state.get("iteration") if self.state.get("iteration") is not None else 1
                self.state["iteration"] = iteration
                self.save()
                approved = self.review(iteration)
                if approved:
                    self.maybe_external()
                    return 0
                if iteration >= max_iterations:
                    self.state["status"] = "blocked"
                    self.state["phase"] = "blocked-max-iterations"
                    self.state["block_reason"] = f"review still requires changes after {max_iterations} iteration(s)"
                    self.save()
                    return 1
                self.state["iteration"] = iteration + 1
                self.state["phase"] = "fix-check-1"
                self.save()
            elif phase in ("done", "blocked"):
                return 0 if phase == "done" else 1
            else:
                raise SystemExit(f"unknown phase: {phase}")

    def maybe_external(self) -> None:
        mode = self.config.get("external", "none")
        if mode in ("coderabbit", "both"):
            self.run_coderabbit()
        if mode in ("greptile", "both"):
            self.run_greptile()

    def run_coderabbit(self) -> dict:
        key = "external-coderabbit"
        existing = self.get(key)
        if existing:
            return existing
        tool = shutil_which("coderabbit")
        if not tool:
            result = {"completed": True, "key": key, "status": "skipped", "reason": "coderabbit CLI not found"}
            self.record(key, result)
            return result
        parents = [str(PurePathParent(t)) for t in self.targets()]
        common = os.path.commonpath(parents) if len(set(parents)) == 1 else "."
        argv = [tool, "review", "--agent", "--uncommitted", "--include-untracked", "--dir", common]
        log = self.state_dir / "logs" / "coderabbit.log"
        run = run_command(argv, int(self.config["timeout"]), log)
        text = log.read_text(errors="replace")
        out = self.state_dir / "external" / "coderabbit.md"
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(text)
        result = {
            "completed": True,
            "key": key,
            "status": "ok" if run["returncode"] == 0 else "error",
            "tool_returncode": run["returncode"],
            "seconds": run["seconds"],
            "log": run["log"],
            "output": relpath(out),
        }
        self.record(key, result)
        return result

    def run_greptile(self) -> dict:
        key = "external-greptile"
        existing = self.get(key)
        if existing:
            return existing
        tool = shutil_which("greptile")
        if not tool:
            result = {"completed": True, "key": key, "status": "skipped", "reason": "greptile CLI not found"}
            self.record(key, result)
            return result
        base = self.config.get("greptile_base", "main")
        ahead = git("rev-list", "--count", f"{base}..HEAD")
        if ahead.returncode != 0 or int((ahead.stdout or "0").strip() or 0) == 0:
            result = {
                "completed": True,
                "key": key,
                "status": "skipped",
                "reason": f"no committed changes ahead of {base}; Greptile only reviews committed branch diffs",
            }
            self.record(key, result)
            return result
        argv = [tool, "review", "--agent", "--branch", base]
        log = self.state_dir / "logs" / "greptile.log"
        run = run_command(argv, max(int(self.config["timeout"]), 1200), log)
        text = log.read_text(errors="replace")
        out = self.state_dir / "external" / "greptile.md"
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(text)
        result = {
            "completed": True,
            "key": key,
            "status": "ok" if run["returncode"] == 0 else "error",
            "tool_returncode": run["returncode"],
            "seconds": run["seconds"],
            "log": run["log"],
            "output": relpath(out),
        }
        self.record(key, result)
        return result


def PurePathParent(rel: str) -> str:
    return str(Path(rel).parent)


def shutil_which(name: str) -> str | None:
    import shutil

    return shutil.which(name)


def cmd_init(args: argparse.Namespace) -> int:
    state_dir = Path(args.state).resolve()
    state_dir.mkdir(parents=True, exist_ok=True)
    lock_path = state_dir / ".lock"
    with lock_path.open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit(f"another loop is running for {state_dir}")
        return _cmd_init_locked(args)


def _cmd_init_locked(args: argparse.Namespace) -> int:
    state_dir = Path(args.state).resolve()
    if state_dir.exists() and (state_dir / STATE_FILE).exists() and not args.force:
        raise SystemExit(f"state already exists at {state_dir}; pass --force to reinitialize")
    state_dir.mkdir(parents=True, exist_ok=True)
    task = args.task
    targets = args.target or []
    if not targets:
        raise SystemExit("at least one --target is required")
    if not (ROOT / task).is_file():
        raise SystemExit(f"task file not found: {task}")
    for target in targets:
        path = (ROOT / target).resolve()
        if ROOT not in path.parents:
            raise SystemExit(f"target escapes repository: {target}")
        if not path.parent.is_dir():
            raise SystemExit(f"target parent directory missing: {target}")
    reviewers = [{"model": m, "agent": args.reviewer_agent} for m in (args.reviewer or [])]
    if len(reviewers) < 2:
        raise SystemExit("at least two --reviewer models are required for split-context review")
    config = {
        "task": task,
        "targets": targets,
        "state_dir": str(state_dir),
        "max_iterations": args.max_iterations,
        "max_check_fixes": args.max_check_fixes,
        "timeout": args.timeout,
        "author_model": args.author_model,
        "author_agent": args.author_agent,
        "fixer_model": args.fixer_model,
        "fixer_agent": args.fixer_agent,
        "reviewers": reviewers,
        "check_cmds": args.check_cmd or [],
        "verify": args.verify,
        "vocab_strict": not args.vocab_warn_only,
        "external": args.external,
        "greptile_base": args.greptile_base,
    }
    baseline_dir = state_dir / "baseline"
    try:
        state_rel = state_dir.relative_to(ROOT).as_posix()
    except ValueError:
        state_rel = ""
    dirty = {}
    for path in sorted(git_paths()):
        if state_rel and (path == state_rel or path.startswith(state_rel + "/")):
            continue
        candidate = ROOT / path
        dirty[path] = sha256(candidate) if candidate.is_file() else "<missing>"
    for target in targets:
        source = ROOT / target
        if source.is_file():
            dest = baseline_dir / target
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(source.read_bytes())
    state = {
        "version": 1,
        "created_at": now(),
        "updated_at": now(),
        "status": "initialized",
        "phase": "author",
        "iteration": 1,
        "config": config,
        "steps": {},
        "scope_baseline": {"dirty_hashes": dirty},
    }
    (state_dir / STATE_FILE).write_text(json.dumps(state, indent=2) + "\n")
    print(f"initialized {state_dir / STATE_FILE}")
    return 0


def cmd_run(args: argparse.Namespace) -> int:
    state_dir = Path(args.state).resolve()
    lock_path = state_dir / ".lock"
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    with lock_path.open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit(f"another loop is running for {state_dir}")
        loop = Loop(state_dir)
        try:
            return loop.run()
        except RuntimeError as error:
            print(f"loop blocked: {error}", file=sys.stderr)
            return 1


def cmd_status(args: argparse.Namespace) -> int:
    loop = Loop(Path(args.state).resolve())
    state = loop.state
    tokens = {"total": 0, "input": 0, "output": 0, "reasoning": 0, "cache_read": 0, "cache_write": 0}
    cost = 0.0
    for step in state.get("steps", {}).values():
        for key, value in (step.get("tokens") or {}).items():
            tokens[key] = tokens.get(key, 0) + int(value or 0)
        cost += float(step.get("cost") or 0.0)
    summary = {
        "status": state.get("status"),
        "phase": state.get("phase"),
        "iteration": state.get("iteration"),
        "max_iterations": state["config"]["max_iterations"],
        "targets": state["config"]["targets"],
        "last_checks_passed": (state.get("last_checks") or {}).get("passed"),
        "review_verdicts": state.get("review_verdicts"),
        "block_reason": state.get("block_reason"),
        "tokens": tokens,
        "cost": round(cost, 4),
        "steps": {k: {"completed": v.get("completed"), "model": v.get("model"), "verdict": v.get("verdict")} for k, v in state.get("steps", {}).items()},
    }
    print(json.dumps(summary, indent=2))
    return 0 if state.get("status") == "done" else 1


def cmd_checks(args: argparse.Namespace) -> int:
    state_dir = Path(args.state).resolve()
    lock_path = state_dir / ".lock"
    with lock_path.open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise SystemExit(f"another loop is running for {state_dir}")
        loop = Loop(state_dir)
        label = args.label or "manual"
        result = loop.deterministic_checks(label)
        print(loop.check_summary(result))
        return 0 if result["passed"] else 1


def cmd_external(args: argparse.Namespace) -> int:
    state_dir = Path(args.state).resolve()
    lock_path = state_dir / ".lock"
    with lock_path.open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        loop = Loop(state_dir)
        which = args.tool
        results = {}
        if which in ("coderabbit", "both"):
            results["coderabbit"] = loop.run_coderabbit()
        if which in ("greptile", "both"):
            results["greptile"] = loop.run_greptile()
        print(json.dumps(results, indent=2))
        return 0 if all(r.get("status") in ("ok", "skipped") for r in results.values()) else 1


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    init = sub.add_parser("init", help="create a resumable loop state file")
    init.add_argument("--task", required=True, help="repo-relative task markdown file")
    init.add_argument("--target", action="append", required=True, help="repo-relative file the loop may edit")
    init.add_argument("--state", required=True, help="directory for state, logs, reviews")
    init.add_argument("--author-model", default="openai/gpt-6.3-astra", help="author model (default: %(default)s)")
    init.add_argument("--author-agent", default="build")
    init.add_argument("--fixer-model", default=None, help="defaults to --author-model")
    init.add_argument("--fixer-agent", default="build")
    init.add_argument("--reviewer", action="append", default=[], help="reviewer model; pass twice or more")
    init.add_argument("--reviewer-agent", default="plan")
    init.add_argument("--max-iterations", type=int, default=3)
    init.add_argument("--max-check-fixes", type=int, default=2)
    init.add_argument("--timeout", type=int, default=900)
    init.add_argument("--check-cmd", action="append", default=[], help="extra deterministic command run from repo root")
    init.add_argument("--verify", choices=("none", "quick", "changed", "pr"), default="none")
    init.add_argument("--vocab-warn-only", action="store_true")
    init.add_argument("--external", choices=("none", "coderabbit", "greptile", "both"), default="none")
    init.add_argument("--greptile-base", default="main")
    init.add_argument("--force", action="store_true")
    init.set_defaults(func=cmd_init)

    run = sub.add_parser("run", help="run or resume the loop")
    run.add_argument("--state", required=True)
    run.set_defaults(func=cmd_run)

    status = sub.add_parser("status", help="print state, verdicts, tokens, and cost")
    status.add_argument("--state", required=True)
    status.set_defaults(func=cmd_status)

    checks = sub.add_parser("checks", help="run deterministic checks once against targets")
    checks.add_argument("--state", required=True)
    checks.add_argument("--label", default="manual")
    checks.set_defaults(func=cmd_checks)

    external = sub.add_parser("external", help="run CodeRabbit/Greptile on the finished artifact")
    external.add_argument("--state", required=True)
    external.add_argument("--tool", choices=("coderabbit", "greptile", "both"), default="both")
    external.set_defaults(func=cmd_external)
    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    if args.command == "init" and not args.fixer_model:
        args.fixer_model = args.author_model
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
