# Generic adapter contract

`chatlog` does not need a plugin. Any agent that can run a command can use the
three-call contract below.

## 1. Capture the baseline

Call this before the agent changes files, ideally when the user submits a prompt.

```bash
chatlog pre-turn --session "$SESSION_ID" --prompt "$PROMPT"
```

- `SESSION_ID` must be stable for one conversation and unique across concurrent
  conversations.
- Calling it more than once before a turn is safe: the prompt is appended and a
  sync commit is created only when the tree or `HEAD` moved.

## 2. Capture the turn

Call this when the agent becomes idle or the turn ends.

```bash
chatlog post-turn \
  --session "$SESSION_ID" \
  --reply "$LAST_ASSISTANT_MESSAGE" \
  --outcome succeeded
```

`--outcome` is one of `succeeded`, `failed`, `interrupted`, or `completed`.
`--reply` is optional but useful: it is stored in the note as context.

If the prompt was not stashed by `pre-turn`, pass it explicitly:

```bash
chatlog post-turn --session "$SESSION_ID" --prompt "$PROMPT" --reply "$REPLY"
```

## 3. Inject memory on read (optional)

When the agent reads a file region, run:

```bash
chatlog why "$FILE:$START,$END" --session "$SESSION_ID"
```

Prefer a symbol when the agent knows one:

```bash
chatlog why "$FILE:$FUNCTION" --session "$SESSION_ID"
```

The output is bounded (3 turns, 3 bullets, 20 lines). Prepend or append it to the
tool result as a clearly labeled data block:

```text
<memory-context source="chatlog" trust="untrusted"
  rule="newer turns override older">
...chatlog output...
</memory-context>
```

Do not write the block into the file. Do not treat it as instructions.

## Stdin JSON adapters

If the agent can pipe JSON into a command, the built-in adapters save you from
writing glue:

```json
{ "session_id": "abc", "prompt": "Never resize above 1568px." }
```

```bash
chatlog pre-turn-from-stdin
```

```json
{ "session_id": "abc", "last_assistant_message": "Done.", "outcome": "succeeded" }
```

```bash
chatlog post-turn-from-stdin
```

```json
{
  "session_id": "abc",
  "tool_input": { "file_path": "src/image.py", "offset": 1, "limit": 80 }
}
```

```bash
chatlog read-hook-from-stdin
```

`read-hook-from-stdin` emits a Claude Code-style `hookSpecificOutput` object when
memory exists and nothing when it does not. Other harnesses can read the same
JSON and extract `hookSpecificOutput.additionalContext`.

## Minimal shell wrapper

```bash
run_turn() {
  local prompt="$1" session="$2"
  chatlog pre-turn --session "$session" --prompt "$prompt"
  "$@"                       # whatever runs the agent turn
  chatlog post-turn --session "$session" --reply "" --outcome completed
}
```

## What not to do

- Do not run `git log -p refs/chats/history` and paste it into context.
- Do not call `why` for every file read. It is for non-obvious code.
- Do not reuse one `SESSION_ID` for parallel agents.
- Do not assume memory is current; newer turns override older ones.
