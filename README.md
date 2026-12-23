# git-episodic-memory

**Your coding agent forgets every chat. This gives it a Git-native memory of why the code looks like this.**

`chatlog` records each agent turn as a hidden Git commit, stores the prompt and reply in Git notes, and retrieves memory by function, line range, symbol, or pickaxe search. No LLM summaries. No vector database. No transcript dump into the context window.

[![test](https://github.com/Shushant17711/git-episodic-memory/actions/workflows/test.yml/badge.svg)](https://github.com/Shushant17711/git-episodic-memory/actions/workflows/test.yml)
[![license](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![shell](https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white)](bin/chatlog)
[![git](https://img.shields.io/badge/storage-git--native-F05032?logo=git&logoColor=white)](docs/architecture.md)

```console
$ chatlog why src/image.py:calculate_tokens
- [20261020T171616Z-08ac8374 | 2026-10-20 | succeeded] chat: Never resize above 1568px...
  * constraint: Never resize above 1568px; breaks tile math.
```

---

## Why this exists

Coding agents are amnesiac across sessions. A rule file such as `CLAUDE.md` or
`AGENTS.md` stores durable preferences, but not the reason a specific line exists.
A vector memory is fuzzy, costs embeddings on every turn, and drifts away from
the code. Plain `git log` knows the code but not the conversation that produced
it. A raw transcript dump burns context and is hard to search.

This project sits between those options: **episodic, code-coupled memory** with
zero inference cost.

| Question | Where the answer lives |
|---|---|
| “Why is this constant 1568?” | `chatlog why src/image.py:calculate_tokens` |
| “When did we try Redis?” | `chatlog pickaxe "redis"` |
| “What did the user reject last week?” | The exact constraint, attached to the line |
| “What did the code look like at turn 19?” | `git show <turn>:path` |
| “What did we decide about deployment?” | `chatlog search "deployment"` |

## Does it find the right turn?

Yes, and that's measured rather than assumed. [`benchmarks/replay/`](benchmarks/replay) takes the last 200
commits of real projects, replays each one as an agent turn, and then asks `chatlog why` about functions,
methods and classes. The right answers come from parsing every version of the code, not from Git.

| `chatlog why file:name` finds the latest turn that changed it | Before | Now |
|---|---|---|
| Five projects used while fixing it: click, requests, httpx, zod, cobra | 503 of 750 (67%) | **739 of 750 (99%)** |
| Three projects kept back until it was finished: typer, pinia, gin | 293 of 353 (83%) | **352 of 353 (99.7%)** |

Methods were the gap: 85 of 307 before, 296 of 307 now. Of the turns it returns, 94% really did change that
definition. Most of the rest come from asking for a name several classes share, such as `__init__`. Ask for
`Class.method` and it's 98%.

## What it is — and is not

**It is:**

- a local Git ref plus Git notes and a small CLI
- deterministic, offline, and fully inspectable with normal Git tooling
- compatible with any agent that can run a shell command
- bounded: at most 3 turns, 3 bullets per turn, 20 output lines per query

**It is not:**

- a semantic vector store
- an autonomous summarizer
- a replacement for a tiny curated `AGENTS.md`
- a hosted service
- a way to push transcripts to your remote by default

---

## 60-second demo

Inside any Git repository:

```bash
chatlog pre-turn --session demo \
  --prompt "Never resize above 1568px; breaks tile math."

# ...edit src/image.py...

chatlog post-turn --session demo \
  --reply "Clamped resize to 1568." --outcome succeeded

chatlog why src/image.py:calculate_tokens
chatlog search "resize"
chatlog pickaxe "MAX_CHUNK_TOKENS"
chatlog log
```

The `why` output is intentionally small:

```text
- [20261020T171616Z-08ac8374 | 2026-10-20 | succeeded] chat: Never resize above 1568px...
  * constraint: Never resize above 1568px; breaks tile math.
```

## Why not a vector database?

| | Static rules (`AGENTS.md`) | Vector memory | Transcript grep | **chatlog** |
|---|---|---|---|---|
| Cost per turn | ~0 | Embedding + query | ~0 | ~0 |
| Fuzzy/semantic recall | No | Yes | Weak | No (keyword + code search) |
| Tied to exact code state | No | No | No | **Yes** |
| Function-level blame | No | No | No | **Yes** |
| Works offline | Yes | Usually no | Yes | **Yes** |
| Context cost | Tiny, always on | Medium | High if dumped | **Bounded, on demand** |
| Survives refactors | No | No | No | **Mostly, at function level** |

Use all three where they fit: a 40-line `AGENTS.md` for rules, a vector store only
if fuzzy recall matters, and this for “why is this line like this?”

---

## Install

### Requirements

- Git 2.31+ (tested on 2.55)
- Bash 4+
- `jq`
- `flock` on Linux (`util-linux`); on macOS install it with `brew install flock`
- `git` identity configured

### OpenCode

```bash
git clone https://github.com/Shushant17711/git-episodic-memory.git
cd git-episodic-memory
./install.sh
opencode service restart
```

The installer puts:

- the CLI at `~/.local/bin/chatlog`
- the skill at `~/.agents/skills/git-episodic-memory/SKILL.md`
- the plugin at `~/.config/opencode/plugins/chatlog/index.ts`

If the plugin is not auto-discovered, add it to `~/.config/opencode/opencode.json`:

```json
{
  "plugins": ["/home/YOU/.config/opencode/plugins/chatlog"]
}
```

### Claude Code

If `~/.claude` exists (or you set `INSTALL_CLAUDE=1`), the installer also copies
the skill to `~/.claude/skills/git-episodic-memory/`.
Add the hooks from [`adapters/claude-code/settings.example.json`](adapters/claude-code/settings.example.json)
to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "UserPromptSubmit": [
      { "hooks": [{ "type": "command", "command": "chatlog pre-turn-from-stdin" }] }
    ],
    "PostToolUse": [
      {
        "matcher": "Read|Edit",
        "hooks": [{ "type": "command", "command": "chatlog read-hook-from-stdin" }]
      }
    ],
    "Stop": [
      { "hooks": [{ "type": "command", "command": "chatlog post-turn-from-stdin" }] }
    ]
  }
}
```

The `Stop` payload has no prompt field. `pre-turn-from-stdin` stashes the prompt
under `$GIT_DIR/chatlog-state`; `post-turn-from-stdin` reads it back.

### Codex, Cursor, Copilot, Windsurf, and other agents

Use the generic command contract. Any agent with shell access can call:

```bash
chatlog pre-turn  --session "$SESSION_ID" --prompt "$PROMPT"
chatlog post-turn --session "$SESSION_ID" --reply "$REPLY" --outcome succeeded
chatlog why "$FILE:$FUNCTION" --session "$SESSION_ID"
```

If the agent supports stdin JSON hooks, use the adapters:

```bash
chatlog pre-turn-from-stdin
chatlog post-turn-from-stdin
chatlog read-hook-from-stdin
```

See [`adapters/generic/README.md`](adapters/generic/README.md) for the payload
shapes and integration patterns.

### Manual use

No hooks, no plugin:

```bash
chatlog pre-turn --session work --prompt "..."
chatlog post-turn --session work --reply "..."
chatlog why path/to/file.py:function
```

## Commands

| Command | Purpose |
|---|---|
| `chatlog pre-turn --session ID --prompt TEXT` | Snapshot the pre-turn baseline |
| `chatlog post-turn --session ID --reply TEXT [--outcome STATUS]` | Capture the turn |
| `chatlog why file:name` | History of a function, method, class or constant (preferred). Also `file:Class.method` |
| `chatlog why file:start,end` | Line-range fallback |
| `chatlog pickaxe "literal"` | Turn that introduced or removed a string |
| `chatlog search "text"` | Search whole prompts, replies and file names. Exact phrase first, then all words |
| `chatlog show <turn> [--diff]` | Full transcript and optional diff |
| `chatlog log [N]` | Recent chat and sync commits |
| `chatlog brief [--max-chars N]` | Bounded session-start context (default ≤1800 chars) |
| `chatlog recall "prompt"` | Up to 3 past turns matching a prompt's keywords |
| `chatlog pin "fact"` / `pins` / `unpin <n\|text>` | Durable facts shown in every brief |
| `chatlog doctor` | Paths, refs, commit count, recent entries |

Environment overrides:

| Variable | Meaning |
|---|---|
| `CHATLOG_REF` | Override the hidden ref |
| `CHATLOG_STATE_DIR` | Override the per-worktree state directory |
| `CHATLOG_SECRET_REGEX` | Override the secret detector |
| `CHATLOG_ALLOW_SECRETS=1` | Store secret-like transcripts unredacted |
| `CHATLOG_BIN` | CLI path used by the OpenCode plugin |

`why` dedupes per `(session, turn, target)`, so reading the same function twice
in one session does not repeat the note. Use a new session to see it again.

---

## How it works

```text
refs/chats/history
  sync: pre-turn baseline      <- absorbs pulls, branch switches, manual edits
  chat: turn 1                 <- pure turn diff, one parent
  sync: pre-turn baseline
  chat: turn 2
  ...
```

- **`sync:`** commits are baselines. They carry `Sync: true`, `Base: <HEAD>`, and
  `Session:` trailers. They are not memory.
- **`chat:`** commits are turns. They carry `Turn:`, `Session:`, `Files:`,
  `Outcome:`, `Base:`, and `Interleaved:` trailers. Their diff against the parent
  is exactly what happened in that turn.
- **`refs/notes/chat-transcripts`** stores structured JSON: full prompt and reply
  (capped), extracted constraints, outcome, and files.
- **Worktrees** get their own ref (`refs/chats/worktrees/<id>`). A common-dir lock
  serializes writes across worktrees.

The chain is **strictly linear**. There are no merge commits, so `git log -L`
and `git log -S` never have to resolve a merge. That is the core invariant.

### Retrieval

```bash
# Function-level: chatlog finds the definition's lines, Git follows them back in time
git log -L 40,62:src/image.py --grep='^chat:' -n 20 --no-patch --format='%H' refs/chats/history

# Line-level, only when a function boundary is not useful
git blame -w -M -L 40,90 -l refs/chats/history -- src/image.py

# Pickaxe: the turn that introduced or removed a literal
git log -S 'MAX_CHUNK_TOKENS' --format='%H' refs/chats/history
```

The CLI wraps those with compact output, `Turn:` filtering, staleness ordering,
session dedupe, and hard caps.

### Capture safety

- The snapshot is built with a **temporary index** (`GIT_INDEX_FILE` +
  `git read-tree`), not by copying or mutating the real index.
- The working tree is never modified. In particular, the secret path uses
  `git reset` on the temp index, never `git checkout HEAD -- file`.
- Untracked files are allowlisted by source extension and capped at 100 KB.
- Secret-like content in changed files is excluded from the snapshot; the
  working tree stays untouched. Secret-like prompts/replies are redacted in the
  note.

Read the full design in [`docs/architecture.md`](docs/architecture.md).

---

## Context discipline

Memory is useful only when it is small. Recall happens in three tiers:

| Tier | When | Size | Source |
|---|---|---|---|
| 0. `brief` | Injected once at session start (SessionStart hook) | ≤1800 chars | pins, extracted user constraints, last session's prompts + the agent's own final reply, earlier dead ends, hot files |
| 0b. `recall` | Injected on the first prompt of a session (UserPromptSubmit hook) | ≤3 turns, ≤20 lines | IDF-weighted keyword match of that prompt against past subjects, files, prompts and reply endings |
| 1. `why` / `search` / `pickaxe` | On demand, when touching code | ≤20 lines | turn trailers and notes |
| 2. `show <turn> [--diff]` | Rarely, one turn | full | transcript note and diff |

The brief is zero-LLM: it only selects and truncates text that already exists.
The "where it ended" line is the last paragraph of the agent's final reply
(skipping a trailing question), which is usually the status. User rules are
single sentences containing never/always/must/avoid/prefer/…; similar rules
are merged, the newest wording wins (so a reversal replaces the old rule), and
rules repeated across sessions rank first.

The brief is generic because it runs before you type. `recall` fixes that: on
the session's first prompt it finds the past turns that share the prompt's
rarer words and adds them, or adds nothing when nothing matches. Hooks exit
silently outside Git repositories. Facts that must survive every session belong in
pins: `chatlog pin "deploy target is fly.io"`, or write `remember: ...` on its
own line in any prompt. Pins live on `refs/chats/pins`; every change is a
commit, so an unpin can be recovered.

The engine and skill also enforce:

- **3 turns maximum** per `why` call
- **3 bullets maximum** per turn
- **20 output lines maximum** per query
- **function-first** lookup, because line numbers drift the moment an agent edits
- **no raw `git log -p`** or full transcript dumps
- **dedupe** per session, turn, and target

The OpenCode plugin injects memory into the tool result, not the file on disk:

```text
<memory-context source="chatlog" trust="untrusted"
  rule="newer turns override older">
- [T19 | 2026-10-20 | succeeded] chat: Never resize above 1568px...
  * constraint: Never resize above 1568px; breaks tile math.
</memory-context>
```

That keeps JSON/YAML valid, keeps `edit_file` string matching intact, and makes
the memory block impossible to accidentally commit.

## Security and privacy

- The hidden ref and notes are local. Normal `git push` does not send them.
  `git push --mirror` and `git bundle --all` **will** include them.
- Secret-like content is scanned in changed files and transcripts. A file with a
  hit is excluded from the snapshot; the working tree is not changed.
- The scanner is conservative and is not a replacement for
  `gitleaks`/`trufflehog`.
- Memory blocks are labeled untrusted. Past prompts can contain injected text;
  treat them as evidence, not instructions.
- There is no network call and no LLM in the capture or query path.

See [`docs/security.md`](docs/security.md) for the threat model and edge cases.

## Compatibility

| Agent | Capture | Inline read memory | Status |
|---|---|---|---|
| OpenCode V2 | Plugin hooks | `tool.execute.after` | Smoke-tested against a mock context |
| Claude Code | `UserPromptSubmit` / `Stop` hooks | `PostToolUse` `additionalContext` | Adapter included |
| Codex / Cursor / Copilot / Windsurf | Manual or shell wrapper | Optional, via `why` | Command contract |
| Any agent | `pre-turn` / `post-turn` | Manual `why` | Always available |

The engine does not depend on any agent-specific API. Only the thin adapters do.

## Limitations

- **Keyword recall, not semantic recall.** Exact identifiers, paths, and phrases
  work well; “the caching thing we discussed” may not.
- **One active turn per worktree.** Parallel agents should use separate
  worktrees. Same-worktree interleaving is marked `Interleaved: true` but cannot
  be perfectly pure.
- **Line blame drifts mid-turn.** Prefer `file:function`.
- **No retention/prune command yet.** The chain grows monotonically. Text is
  cheap; large binaries are excluded.
- **Renaming a function starts its history again.** Renaming or moving the *file* is fine.
- **Definitions are found by layout, not by a parser.** Python, JavaScript, TypeScript, Go, Rust
  and Java are tested. Unusual formatting can hide a definition or cut it short.
- **The secret scan is blunt.** If a changed file has anything that looks like a secret, even an
  example password in a docstring, that file is left out of the turn.
- **Early project.** The engine has 101 integration checks and the OpenCode adapter
  has a mock-context smoke test; verify the adapter against your exact agent
  version.

## FAQ

**Does it use an LLM to summarize?** No. It stores the raw prompt/reply and
mechanically extracts constraint lines, failing outcomes, and files.

**Does it modify my working branch?** No. It writes commits and notes to hidden
refs, and it never touches the working branch or index.

**Will it show up in `git status`?** No. It uses `refs/chats/*` and
`refs/notes/*`, not `refs/heads/*`.

**Can I inspect it like normal Git history?**

```bash
git log --oneline refs/chats/history
tig refs/chats/history
git show <turn>:path/to/file
```

**Can I delete it?**

```bash
git update-ref -d refs/chats/history
git update-ref -d refs/notes/chat-transcripts
```

That removes the refs; unreachable objects are pruned by `git gc` later.

**Why not just use `git notes` on normal commits?** Because a normal commit is
not a turn. A turn may include failed attempts, tool calls, and no commit at all.
The dedicated linear chain gives you one commit per turn with a pure diff.

## Development

```bash
git clone https://github.com/Shushant17711/git-episodic-memory.git
cd git-episodic-memory
./tests/test_chatlog.sh
node tests/plugin-smoke.mjs
```

The test suite creates throwaway repositories and covers:

- capture and every query surface
- pure turn diffs after pulls/manual edits
- sync padding and `-L` filtering
- dedupe per session, turn, and target
- secret redaction that preserves the working tree
- unborn `HEAD`
- worktree ref isolation
- Claude Code stdin adapters
- read-hook JSON output
- empty history

CI runs `tests/test_chatlog.sh` and `tests/plugin-smoke.mjs` on every push to
`main` and on pull requests.

See [`CONTRIBUTING.md`](CONTRIBUTING.md) for the invariants a PR must preserve.

## License

MIT. See [`LICENSE`](LICENSE).
