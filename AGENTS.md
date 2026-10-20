# AGENTS.md

Instructions for coding agents working on **this repository** (not for agents
using the skill in another project).

## What this repo is

A Bash CLI (`bin/chatlog`), an OpenCode plugin (`adapters/opencode/index.ts`), a
portable skill (`SKILL.md`), and integration tests. The tool records agent turns
as hidden Git commits and answers code-history questions with native Git.

## Layout

| Path | Purpose |
|---|---|
| `bin/chatlog` | Engine and CLI; all capture/query logic |
| `SKILL.md` | Skill policy for agents using the tool |
| `adapters/opencode/` | OpenCode V2 plugin |
| `adapters/claude-code/` | Claude Code hook settings |
| `adapters/generic/` | Command contract for other agents |
| `tests/test_chatlog.sh` | Integration suite |
| `tests/plugin-smoke.mjs` | Plugin mock-context smoke test |
| `docs/` | Architecture, security, compatibility |
| `install.sh` / `uninstall.sh` | Installers |

## Commands

```bash
./tests/test_chatlog.sh
node tests/plugin-smoke.mjs
bash -n bin/chatlog install.sh tests/test_chatlog.sh
shellcheck -S error bin/chatlog install.sh tests/test_chatlog.sh
```

Run the full suite before proposing a change.

## Invariants — do not break these

1. **The chat ref is strictly linear.** Never create a merge commit on
   `refs/chats/history`. A chat commit has exactly one parent (a `sync:` or a
   previous `chat:`).
2. **A chat commit's diff is one turn.** Manual edits and pulls belong in
   `sync:` commits, not `chat:` commits.
3. **Never mutate the working tree during capture.** Use a temporary index and
   `read-tree`. For secret exclusion, reset the temp index only. Do not use
   `git checkout HEAD -- file` in the snapshot path.
4. **No merges in the chain, no second `HEAD` parent.** `Base:` trailers carry
   provenance.
5. **Every memory query is bounded.** Function-first; at most 3 turns, 3 bullets,
   20 lines. Do not add a code path that dumps full transcripts by default.
6. **Filter to `chat:` commits.** Sync commits and any reachable real commits
   must not appear in `why`/`pickaxe` output.
7. **`-L` must use `--no-patch`.** Without it, diff text poisons SHA parsing.
8. **Use `--grep='^chat:'` before `-n`.** It filters before the limit, so sync
   commits cannot starve recall.
9. **Capture is zero-LLM.** Do not add an API call, embedding, or model-based
   summary to the capture or query path.
10. **Secrets never reach the snapshot.** Scan the staged delta and the
    transcript; leave the working tree untouched.

## Style

- Bash 4+, `set -euo pipefail`, quote expansions, prefer arrays.
- No new runtime dependency without updating `README.md` and CI.
- Keep CLI output compact and deterministic; tests assert on it.
- Adapters stay thin: call the CLI, do not reimplement Git logic.

## Commit messages

Use a short imperative subject, then a body explaining the invariant affected.
If a change touches capture, query semantics, or the plugin hooks, add a test.
