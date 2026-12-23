"""Does `chatlog why file:function` find the turns that really changed that function?

    python replay.py --chatlog ../../bin/chatlog --out results.jsonl

Replays the last N commits of real projects as if each had been one agent turn: the
commit message is the prompt, and the files are changed between `pre-turn` and
`post-turn`, exactly as an agent would. Then it asks chatlog about functions, methods and
classes and compares the answer with ground truth.

Ground truth does not use Git's line tracking. Every version of every file is parsed with
tree-sitter, and a turn "changed" a function if the function's source text differs before
and after it. File renames are followed.
"""

from __future__ import annotations

import argparse
import json
import os
import random
import re
import shutil
import subprocess
import tempfile
from collections import defaultdict
from pathlib import Path

import tree_sitter_go
import tree_sitter_python
import tree_sitter_typescript
from tree_sitter import Language, Parser

PROJECTS = {  # name: (url, file suffix)
    "click": ("https://github.com/pallets/click", ".py"),
    "requests": ("https://github.com/psf/requests", ".py"),
    "httpx": ("https://github.com/encode/httpx", ".py"),
    "zod": ("https://github.com/colinhacks/zod", ".ts"),
    "cobra": ("https://github.com/spf13/cobra", ".go"),
    # Held out: chosen and run only after the lookup code was finished.
    "typer": ("https://github.com/fastapi/typer", ".py"),
    "pinia": ("https://github.com/vuejs/pinia", ".ts"),
    "gin": ("https://github.com/gin-gonic/gin", ".go"),
}
HELD_OUT = {"typer", "pinia", "gin"}
PINS = Path(__file__).with_name("commits.json")  # exact commits used for the published numbers
PARSERS = {
    ".py": Parser(Language(tree_sitter_python.language())),
    ".ts": Parser(Language(tree_sitter_typescript.language_typescript())),
    ".go": Parser(Language(tree_sitter_go.language())),
}
CLASSES = {"class_definition", "class_declaration", "abstract_class_declaration"}
FUNCTIONS = {"function_definition", "function_declaration", "method_definition", "method_declaration"}


def git(repo, *args, **kw) -> str:
    return subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True, errors="replace", **kw).stdout


def definitions(source: bytes, suffix: str) -> dict[str, tuple[str, str]]:
    """qualified name -> (kind, source text). Names defined twice in a file are dropped as ambiguous."""
    found: dict[str, tuple[str, str]] = {}
    twice = set()

    def visit(node, owner):
        for child in node.children:
            if child.type in CLASSES or child.type in FUNCTIONS:
                name = child.child_by_field_name("name")
                if name is None:
                    continue
                name = name.text.decode()
                whole = child.parent if child.parent.type == "decorated_definition" else child
                kind = "class" if child.type in CLASSES else "method" if owner or child.type == "method_declaration" else "function"
                key = f"{owner}.{name}" if owner else name
                if child.type == "method_declaration":  # Go: use the receiver's type as the owner
                    recv = re.search(rb"(\w+)\s*(?:\[[^\]]*\])?\s*\)$", child.child_by_field_name("receiver").text)
                    key = f"{recv.group(1).decode()}.{name}" if recv else name
                if key in found:
                    twice.add(key)
                found[key] = (kind, whole.text.decode(errors="replace"))
                if child.type in CLASSES:
                    visit(child, key)
            else:
                visit(child, owner)

    visit(PARSERS[suffix].parse(source).root_node, "")
    return {k: v for k, v in found.items() if k not in twice}


def replay(source: Path, tip: str, turns: int, chatlog: str, work: Path):
    """Build a repo whose agent turns are the project's commits. Returns [(turn sha, commit)], oldest first."""
    commits = git(source, "rev-list", "--first-parent", "-n", str(turns + 1), tip).split()[::-1]
    subprocess.run(["git", "init", "-q", str(work)], check=True)
    git(work, "config", "user.name", "bench")
    git(work, "config", "user.email", "bench@local")
    git(work, "config", "gc.auto", "0")
    env = os.environ | {"GIT_DIR": str(source / ".git"), "GIT_WORK_TREE": str(work), "GIT_INDEX_FILE": str(work / ".git/bench-index")}

    def checkout(commit):
        subprocess.run(["git", "read-tree", "-u", "--reset", commit], check=True, env=env, cwd=work, capture_output=True)

    checkout(commits[0])
    git(work, "add", "-A")
    git(work, "commit", "-qm", "start")
    log = []
    for commit in commits[1:]:
        message = git(source, "log", "-1", "--format=%B", commit).strip()
        subprocess.run([chatlog, "pre-turn", "--session", "s", "--prompt", message], cwd=work, check=True, capture_output=True)
        checkout(commit)
        out = subprocess.run([chatlog, "post-turn", "--session", "s", "--reply", "done"], cwd=work, check=True, capture_output=True, text=True)
        git(work, "add", "-A")
        git(work, "commit", "-q", "--allow-empty", "-m", "work")  # the user commits after each turn
        log.append((out.stdout.strip().splitlines()[-1], commit))
    return commits[0], log


def truth(source: Path, start: str, commits: list[str], suffix: str) -> dict[tuple[str, str], dict]:
    """(file, name) at the end -> {kind, turns that changed it (newest first)}."""
    blobs = {}

    def defs(commit, path):
        key = git(source, "rev-parse", f"{commit}:{path}").strip()
        if key not in blobs:
            raw = subprocess.run(["git", "-C", str(source), "cat-file", "blob", key], check=True, capture_output=True).stdout
            blobs[key] = definitions(raw, suffix)
        return blobs[key]

    history: dict[str, dict[str, list[int]]] = defaultdict(lambda: defaultdict(list))
    chain = [start, *commits]
    for i in range(1, len(chain)):
        moved = {}
        for line in git(source, "diff", "-M", "--name-status", chain[i - 1], chain[i]).splitlines():
            status, *paths = line.split("\t")
            old, new = paths[0], paths[-1]
            if status[0] == "D" or not new.endswith(suffix):
                continue
            before = defs(chain[i - 1], old) if status[0] != "A" and old.endswith(suffix) else {}
            if status[0] == "R":
                moved[new] = history.pop(old, defaultdict(list))
            untouched = {(name.rsplit(".", 1)[-1], text) for name, (_, text) in before.items()}
            for name, (_, text) in defs(chain[i], new).items():
                # comparing by last name too: renaming a class does not change its methods
                if (name.rsplit(".", 1)[-1], text) not in untouched:
                    (moved.get(new) if new in moved else history[new])[name].append(i - 1)
        history.update(moved)
    out = {}
    for path in git(source, "ls-tree", "-r", "--name-only", chain[-1]).splitlines():
        if path.endswith(suffix) and path in history:
            for name, (kind, _) in defs(chain[-1], path).items():
                if history[path].get(name):
                    out[path, name] = {"kind": kind, "turns": history[path][name][::-1]}
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--chatlog", default=str(Path(__file__).resolve().parents[2] / "bin/chatlog"))
    ap.add_argument("--out", default="results.jsonl")
    ap.add_argument("--turns", type=int, default=200)
    ap.add_argument("--sample", type=int, default=150, help="functions asked about per project")
    ap.add_argument("--cache", type=Path, default=Path(tempfile.gettempdir()) / "chatlog-replay")
    ap.add_argument("--only", help="comma-separated project names")
    ap.add_argument("--reuse", action="store_true", help="ask again, using the repositories a --keep run left")
    ap.add_argument("--keep", type=Path, help="keep the replayed repositories here")
    a = ap.parse_args()
    pins = json.loads(PINS.read_text()) if PINS.exists() else {}
    with open(a.out, "w") as f:
        for name, (url, suffix) in PROJECTS.items():
            if a.only and name not in a.only.split(","):
                continue
            source = a.cache / name
            if not source.exists():
                subprocess.run(["git", "clone", "-q", "--no-checkout", url, str(source)], check=True)
            tip = pins.setdefault(name, git(source, "rev-parse", "HEAD").strip())
            work = (a.keep or Path(tempfile.mkdtemp())) / name
            if a.reuse and work.exists():
                commits = git(source, "rev-list", "--first-parent", "-n", str(a.turns + 1), tip).split()[::-1]
                shas = git(work, "rev-list", "--first-parent", "--reverse", "--grep=^chat:", "refs/chats/history").split()
                start, log = commits[0], list(zip(shas, commits[1:], strict=True))
            else:
                shutil.rmtree(work, ignore_errors=True)
                work.parent.mkdir(parents=True, exist_ok=True)
                start, log = replay(source, tip, a.turns, a.chatlog, work)
            for seen in (work / ".git/chatlog-state").glob("seen_*"):
                seen.unlink()  # chatlog never repeats itself within a session; every question here is a new one
            index = {sha: i for i, (sha, _) in enumerate(log)}
            answers = truth(source, start, [c for _, c in log], suffix)
            targets = sorted(answers)
            random.Random(0).shuffle(targets)
            for n, (path, func) in enumerate(targets[: a.sample]):
                bare = func.rsplit(".", 1)[-1]
                row = {"project": name, "file": path, "name": func, **answers[path, func]}
                for form, query in (("bare", bare), ("qualified", func)):
                    out = subprocess.run([a.chatlog, "why", f"{path}:{query}", "--session", f"q{n}{form}"], cwd=work,
                                         capture_output=True, text=True, errors="replace").stdout
                    ids = re.findall(r"^- \[(\S+) \|", out, re.M)
                    row[form] = [index[s] for t in ids for s in [turn_sha(work, t)] if s in index]
                f.write(json.dumps(row) + "\n")
            print(name, f"{len(log)} turns, {len(answers)} definitions changed, {min(len(targets), a.sample)} asked", flush=True)
            if not a.keep:
                shutil.rmtree(work)
    PINS.write_text(json.dumps(pins, indent=1) + "\n")


_shas: dict[tuple[str, str], str] = {}


def turn_sha(work: Path, turn: str) -> str:
    if (str(work), turn) not in _shas:
        for line in git(work, "log", "--format=%H %(trailers:key=Turn,valueonly,separator=)", "refs/chats/history").splitlines():
            sha, _, t = line.partition(" ")
            _shas[str(work), t.strip()] = sha
    return _shas.get((str(work), turn), "")


if __name__ == "__main__":
    main()
