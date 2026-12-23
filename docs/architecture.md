# Architecture

This document describes the storage model, the invariants, and the failure modes
behind `chatlog`. It is intentionally specific: most of the design exists because
a simpler version broke in a reproducible way.

## Goals

1. Tie each agent turn to the exact code state it produced.
2. Keep the working branch, index, and status clean.
3. Spend zero tokens on capture and near-zero on retrieval.
4. Stay inspectable with standard Git tooling.
5. Never require a network call, embedding model, or hosted database.

## Non-goals

- Semantic search over arbitrary prose.
- Replacing `AGENTS.md` / `CLAUDE.md`.
- Being a team-shared, server-side memory service.
- Perfect attribution when two agents edit one working tree at once.

## Storage model

```text
refs/chats/history              linear chain of sync:/chat: commits
refs/chats/worktrees/<id>       per-worktree chain (linked worktrees only)
refs/notes/chat-transcripts     JSON note per chat commit
```

A turn produces at most two commits:

```text
sync: pre-turn baseline
  Sync: true
  Base: <HEAD at baseline>
  Session: <id>

chat: <prompt excerpt>
  Turn: <unique id>
  Session: <id>
  Files: <changed paths>
  Outcome: succeeded|failed|interrupted|completed
  Base: <baseline commit>
  Interleaved: true|false
```

`sync:` commits are baselines, not memories. `chat:` commits are turns. The
extractor only trusts commits with a `Turn:` trailer.

### Why the chain is strictly linear

An earlier design used a two-parent commit per turn:

```text
chat: turn 4  parents: [chat: turn 3, HEAD after pull]
```

That looks attractive because the second parent gives `git blame` a real commit
to attribute pulled lines to. It fails in two ways:

1. Without `--first-parent`, pickaxe skips the merge and finds the real commit,
   so the chat turn is invisible to memory search.
2. With `--first-parent`, the turn's diff is computed against turn 3 and therefore
   includes the entire pull. Every pulled line is falsely credited to the turn.

There is no way to have both a merge commit and a pure turn diff. The fix is to
separate the two events:

```text
sync: pre-turn baseline   <- absorbs the pull, manual edits, branch switch
chat: turn 4              <- single parent; diff is exactly the turn
```

No merges ever appear in the chain. `git log -L` and `git log -S` work natively,
and the extractor skips sync commits by the `Turn:` trailer.

### Why `sync:` commits carry `Base:` instead of a second parent

`Base:` stores the real `HEAD` for provenance without dragging repository
history into the chat ref. This keeps the chain isolated, avoids pinning old
histories after rebases, and lets `git log --first-parent` be redundant rather
than mandatory.

## Capture lifecycle

```text
UserPromptSubmit / session prompt hook
  └─ chatlog pre-turn --session ID --prompt TEXT
       ├─ build snapshot tree from a temp index
       ├─ if tree or HEAD changed vs the ref tip, create sync: commit
       └─ store baseline SHA in $GIT_DIR/chatlog-state/base_<sid>

... agent runs tools, edits files ...

session idle
  └─ chatlog post-turn --session ID --reply TEXT --outcome STATUS
       ├─ build snapshot tree again
       ├─ create chat: commit with one parent (the sync baseline)
       ├─ attach JSON note to refs/notes/chat-transcripts
       └─ remove the stashed prompt
```

If the pre-turn hook is unavailable, the OpenCode adapter falls back to
`tool.execute.before` on the first tool call of the turn and recovers the last
user message from the session context. If neither runs, `post-turn` still creates
a chat commit, but the diff may include changes since the previous turn.

### Snapshot construction

The snapshot must represent the current working tree without disturbing it:

```bash
tmp_idx=$(mktemp)
GIT_INDEX_FILE=$tmp_idx git read-tree HEAD      # clean base, no unmerged stages
GIT_INDEX_FILE=$tmp_idx git add -u              # tracked changes
# allowlisted source files HEAD does not have, untracked or already staged, one by one
tree=$(GIT_INDEX_FILE=$tmp_idx git write-tree)
```

Why not copy `.git/index`?

- In a linked worktree, `.git` is a file, not a directory.
- During a merge or rebase, the live index can contain unmerged stages and
  `write-tree` fails.
- Copying races the user's own `git add` / `git commit`.

Why not `git add -A`?

- It captures `.env`, credentials, build output, and large binaries.
- A hidden ref is still a backup and mirror risk.

### Secret handling

The staged delta is scanned before `write-tree`:

```bash
git diff --cached -U0 "$head_tree" -- "$file" | grep -Ei "$SECRET_REGEX"
```

If a file matches:

- a tracked file is reset **in the temp index only** with
  `GIT_INDEX_FILE=$tmp git reset -q HEAD -- "$file"`;
- an untracked file is removed from the temp index with `git rm --cached`;
- a warning goes to stderr and the state log.

The working tree is never modified. `git checkout HEAD -- "$file"` is forbidden
here: even with `GIT_INDEX_FILE` set, it rewrites the actual file.

Prompts and replies are scanned separately and replaced with a redaction marker
if they match.

## Query paths

### Function-level (`why file:name`)

1. `find_definitions` (awk) reads the file at the tip of the chain and prints the line range of
   every definition of the name: functions, methods, classes, constants, `Class.method`.
2. Git follows those lines back through the chain, across file renames:

   ```bash
   git log -L 40,62:path --grep='^chat:' -n 20 --no-patch --format='%H' refs/chats/history
   ```
3. `-L` also reports edits that only touch the lines next to a range, so the definition's text is
   compared before and after each turn, and turns that left it alone are dropped.

`git log -L :name:path` is only the fallback. Its default rule sees definitions that start in
column one, so it misses every method, and Git ships no rule for JavaScript or TypeScript.

`--grep` filters commits **before** `-n` is applied, so sync commits do not consume the limit.
`--no-patch` is mandatory: without it, `-L` emits diff text after each SHA and downstream parsing
breaks.

### Line-level (`why file:start,end`)

```bash
git blame -w -M -L start,end -l refs/chats/history -- path
```

The range is clamped to the file length. Line blame is a fallback: if the agent
edited earlier in the same turn, the working file's line numbers no longer match
the snapshot. Function-level lookup avoids that class of error.

### Pickaxe (`pickaxe "literal"`)

```bash
git log -S 'literal' --format='%H' refs/chats/history
```

Results are filtered by the `Turn:` trailer and capped. Without the filter,
sync commits and any reachable real commits can appear in the output.

### Search (`search "text"`)

Git greps commit messages and notes together (`git log --notes=... -F -i --grep`), which narrows
the candidates quickly. jq then checks the real fields (subject, prompt, reply, files), so JSON
keys never match. The exact phrase is tried first, then turns containing every word. This is
keyword search over raw text, not semantic search.

### Output discipline

- Newest first, by commit timestamp.
- At most 3 turns per call.
- At most 3 bullets per turn.
- At most 20 lines total.
- Dedupe key: `(session, turn, target)`.

The goal is a hint that costs a few hundred tokens, not a transcript.

## Concurrency and worktrees

- The lock lives in the **common** Git directory, so all worktrees serialize
  writes to the notes ref and state.
- The chat ref is **per worktree** in a linked worktree. Two agents in separate
  worktrees therefore have independent chains.
- Two sessions in the same worktree can interleave. The engine detects that the
  ref advanced between pre-turn and post-turn, sets `Interleaved: true`, and
  computes `Files:` against the intended baseline. The commit diff against its
  parent may still include the other session's changes. Use separate worktrees
  for parallel agents.

## Performance

- Capture walks tracked files with `git add -u` and writes a tree. That is
  proportional to the repository size, not the diff size.
- Unchanged blobs and trees deduplicate, so storage growth is roughly the size of
  the text and changed files.
- Queries are `git log`/`git blame` calls. `-L` is the expensive one; the
  function path is capped at 10 candidate commits and is normally sub-second on
  medium repositories.
- The OpenCode read hook runs `why` with a 3.5s timeout and injects nothing on
  failure. It never blocks a read indefinitely.

## Data schema

`refs/notes/chat-transcripts` note body:

```json
{
  "turn": "20261020T171616Z-08ac8374",
  "session": "s1",
  "outcome": "succeeded",
  "files": ["src/image.py"],
  "constraints": [
    "Never resize above 1568px; breaks tile math."
  ],
  "failures": [],
  "prompt": "...",
  "reply": "...",
  "prompt_excerpt": "...",
  "reply_excerpt": "..."
}
```

`prompt` and `reply` are capped at 50 KB each. `constraints` is extracted
mechanically with a regex over user sentences, not generated by a model.

## Failure modes and responses

| Failure | Response |
|---|---|
| No pre-turn hook | `post-turn` still records; diff may include earlier changes |
| Ref advanced mid-turn | `Interleaved: true`; files computed against the baseline |
| Secret in a changed file | Exclude the file from the snapshot; warn; leave disk untouched |
| Secret in a prompt/reply | Store a redaction marker instead of the text |
| Unborn `HEAD` | Seed the temp index with `read-tree --empty` |
| Merge/rebase in progress | `read-tree HEAD` avoids unmerged stages |
| Linked worktree | Per-worktree ref, common-dir lock |
| `-L` emits patch noise | Always pass `--no-patch`; filter to 40-hex SHAs |
| Sync commits starve `-n` | `--grep='^chat:'` before the limit |
| No `jq` | CLI exits with a clear dependency error |
| Note attach fails | Turn still exists; warning logged |

## Test map

`tests/test_chatlog.sh` covers the engine end to end:

1. capture and all query surfaces
2. pure turn diffs after manual edits
3. linear-chain invariant
4. sync padding and `-L` filtering
5. dedupe semantics
6. secret redaction with an untouched working tree
7. unborn `HEAD`
8. worktree ref isolation
9. stdin adapters
10. read-hook JSON
11. empty history

`tests/plugin-smoke.mjs` covers the OpenCode adapter against a mock context:
hook registration, idle capture, read-result injection, untrusted labeling, and
the guarantee that the file on disk is unchanged.
