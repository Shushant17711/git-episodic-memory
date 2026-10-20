# chatlog — git-native episodic memory for coding agents

A local, zero-LLM memory layer that ties each agent turn to the exact code it
changed. It stores snapshots on a hidden ref, full transcripts in Git notes, and
answers “why is this line like this?” with native Git history.

- No embeddings, no summarization model, no external database.
- Never touches the working branch, `git status`, or pull requests.
- Storage is content-addressed, so unchanged files cost nothing.
- Works offline and stays inspectable with normal Git tooling.

## Install

```bash
cd ~/Projects/chatlog-memory
./install.sh
```

This installs:

- `~/.local/bin/chatlog`
- `~/.agents/skills/git-episodic-memory/SKILL.md`
- `~/.config/opencode/plugins/chatlog/index.ts`

Restart OpenCode after installing (`opencode service restart`). If the plugin is
not auto-discovered, add it to `~/.config/opencode/opencode.json`:

```json
{
  "plugins": ["/home/YOU/.config/opencode/plugins/chatlog"]
}
```

## Quick start

Inside any Git repository:

```bash
chatlog pre-turn --session demo --prompt "Never resize above 1568px; breaks tile math."
# ...edit code...
chatlog post-turn --session demo --reply "Clamped resize to 1568."

chatlog why src/image.py:calculate_tokens
chatlog search "resize"
chatlog pickaxe "MAX_CHUNK_TOKENS"
chatlog log
```

`why` output is deliberately small:

```text
- [20261020T171616Z-08ac8374 | 2026-10-20 | succeeded] chat: Never resize above 1568px...
  * constraint: Never resize above 1568px; breaks tile math.
```

## How it works

`refs/chats/history` is a strictly linear chain, one commit per event:

```text
sync: pre-turn baseline      <- absorbs pulls, branch switches, manual edits
chat: turn 1                 <- pure turn diff, single parent
sync: pre-turn baseline
chat: turn 2
```

- **`sync:`** commits have `Sync: true`, `Base: <HEAD>`, `Session:`. They are
  baselines, not memories. Because the chain has no merges, `git log -L` and
  `git log -S` behave normally.
- **`chat:`** commits have `Turn:`, `Session:`, `Files:`, `Outcome:`, `Base:`,
  and `Interleaved:`. Their diff against the parent is exactly the turn’s code
  changes.
- **`refs/notes/chat-transcripts`** stores structured JSON per chat commit:
  full prompt and reply (capped), extracted constraints, outcome, files.
- **Worktrees** get their own ref (`refs/chats/worktrees/<id>`), so parallel
  agents do not share or corrupt a chain. The lock is repo-wide.

The engine uses a temporary index (`GIT_INDEX_FILE`) and `read-tree`, so it does
not race the user’s index, does not see unmerged stages, and never writes to the
working tree.

## Commands

| Command | Purpose |
|---|---|
| `chatlog pre-turn --session ID --prompt TEXT` | Snapshot the pre-turn baseline |
| `chatlog post-turn --session ID --reply TEXT [--outcome STATUS]` | Capture the turn |
| `chatlog why file:function` | Function history (preferred) |
| `chatlog why file:start,end` | Line-range fallback |
| `chatlog pickaxe "literal"` | Turn that introduced/removed a string |
| `chatlog search "text"` | Search chat subjects/bodies |
| `chatlog show <turn> [--diff]` | Full transcript and optional diff |
| `chatlog log [N]` | Recent chat/sync commits |
| `chatlog doctor` | Paths, refs, commit count, recent entries |

Environment overrides: `CHATLOG_REF`, `CHATLOG_STATE_DIR`,
`CHATLOG_SECRET_REGEX`, `CHATLOG_ALLOW_SECRETS=1`, `CHATLOG_BIN`.

`why` returns at most 3 turns, 3 bullets per turn, and dedupes per
`(session, turn, target)`. The cap is intentional: memory should be a small
hint, not a transcript dump.

## Agent integration

### OpenCode

The plugin in `plugin/chatlog.ts` registers three hooks:

- `session.hook("prompt")` → `chatlog pre-turn`
- `ctx.event.subscribe` (idle marker) → `chatlog post-turn`
- `tool.hook("execute.after")` for `read` → appends a bounded
  `<memory-context>` block to the tool result

The block is injected into the tool result, never into the file on disk, so
JSON/YAML and edit string matching are unaffected. If the event or hook shape
differs in your OpenCode version, the plugin degrades silently; the CLI still
works manually.

### Claude Code

Use the stdin adapters in `.claude/settings.json`:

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
under `$GIT_DIR/chatlog-state`, and `post-turn-from-stdin` reads it back.

## Security and privacy

- The hidden ref and notes are local. Normal `git push` does not send them;
  `git push --mirror` and `git bundle --all` will. Do not mirror a repo whose
  chat transcripts are sensitive.
- Changed files and transcripts are scanned for common key/token/password
  patterns. A file with a hit is excluded from the snapshot; the working tree is
  never modified. A transcript with a hit is replaced with a redaction marker.
- The scan is conservative and not a substitute for a real secret scanner.
  Prefer `CHATLOG_ALLOW_SECRETS=1` only for trusted local experiments.
- Memory blocks are labeled untrusted. Past prompts can contain injected text;
  treat them as evidence, not instructions.

## Design limits

- **Keyword recall, not semantic recall.** `git log -S`, `--grep`, and blame
  find exact strings and paths. A later FTS5 index can improve ranking, but this
  version intentionally avoids a second source of truth.
- **One active turn per worktree.** If two sessions share a worktree, the second
  baseline can interleave; the engine marks `Interleaved: true` and computes
  `Files:` against the intended base, but the commit diff against its parent may
  include the other session’s changes. Use separate worktrees for parallel
  agents.
- **Line blame can drift mid-turn.** If the agent edits earlier in a turn and
  then reads a line range, line numbers refer to the pre-turn snapshot. Prefer
  `file:function`, which is stable across line shifts.
- **No deletion/retention command yet.** The chat ref grows monotonically.
  Text is cheap; large binaries are excluded by the allowlist and size cap.
- **Not a replacement for `AGENTS.md`.** Keep durable rules and preferences in
  a tiny curated file. Use this for episodic, code-coupled rationale.

## Tests

```bash
./tests/test_chatlog.sh
```

The suite covers capture, pure turn diffs, sync padding, dedupe, secret
redaction, unborn HEAD, worktree refs, stdin adapters, read-hook JSON, and empty
history.

## Uninstall

```bash
rm -f ~/.local/bin/chatlog
rm -rf ~/.agents/skills/git-episodic-memory
rm -rf ~/.config/opencode/plugins/chatlog
# Optional: remove hidden data from a repo
git update-ref -d refs/chats/history
git update-ref -d refs/notes/chat-transcripts
```
