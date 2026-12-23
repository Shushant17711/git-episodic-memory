# Changelog

All notable changes are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- `why file:method` returned nothing for methods inside a class, in every language, because Git's
  default function rule only sees lines that start in column one.
- `search` only looked at the first 72 characters of a prompt and never at replies, and treated the
  query as a regular expression.
- New files that were already staged (`git add`, `git mv`) were missing from snapshots, so a renamed
  file lost its history until the next commit.
- `why` reported turns that had only edited the lines next to a function.
- `why file:1,20` printed a shell error for a file that was never recorded.

### Added

- `why` accepts `Class.method`, constants, and names in Python, JavaScript, TypeScript, Go, Rust and Java.
- `benchmarks/replay/`: replays real projects as agent turns and checks `why` against parsed source.

- `chatlog brief`: bounded (≤1800 chars), zero-LLM session-start context made
  of pins, extracted user constraints, the last session's turns and final
  reply excerpt, earlier failed turns, and hot files.
- `chatlog session-start-from-stdin` plus a `SessionStart` entry in the Claude
  Code example settings.
- Pins: `chatlog pin` / `pins` / `unpin` on `refs/chats/pins`, auto-captured
  from `remember:` / `pin:` / `note to self:` prompt lines; secret-like text is
  refused.
- `chatlog recall "prompt"`: zero-LLM keyword retrieval (IDF-weighted, ≤3
  turns); the UserPromptSubmit hook injects it on a session's first prompt.

### Changed
- Brief rules are single sentences, merged by token overlap; newest wording
  wins and rules repeated across sessions rank first.
- "Where it ended" uses the last paragraph of the final reply, not the first
  400 characters; orphan headings are dropped on truncation; pins beyond 10
  show "+N more"; hot files need at least 2 touches.
- Hook entry points exit silently outside Git repositories.

## [0.1.1] - 2026-10-20

### Changed

- Enabled GitHub Actions CI (engine integration tests plus plugin smoke test) on
  pushes to `main` and on pull requests.
- Switched the README badge from a static test count to the live Actions status.

### Fixed

- Removed the temporary workflow-scope installation workaround now that CI is
  enabled.

## [0.1.0] - 2026-10-20

### Added

- `chatlog` CLI: `pre-turn`, `post-turn`, `why`, `search`, `pickaxe`, `show`,
  `log`, `doctor`.
- Hidden `refs/chats/history` chain with `sync:` baseline commits and pure
  single-parent `chat:` turn commits.
- `refs/notes/chat-transcripts` JSON notes with prompt/reply excerpts and
  mechanically extracted constraints.
- Function-level history via `git log -L --grep='^chat:' --no-patch`.
- Line-range fallback via `git blame`, with range clamping.
- Pickaxe search filtered to chat turns.
- Per-worktree refs and a common-directory lock for concurrent worktrees.
- Secret scanning of the staged delta; temp-index-only exclusion; working tree
  never modified.
- Prompt/reply redaction for secret-like transcripts.
- OpenCode V2 adapter with prompt, idle, read, and fallback tool hooks.
- Claude Code stdin adapters (`pre-turn-from-stdin`, `post-turn-from-stdin`,
  `read-hook-from-stdin`).
- Portable `SKILL.md` and generic adapter contract.
- 37 integration tests and a plugin mock-context smoke test.
- CI, MIT license, architecture/security/compatibility docs.

### Known limits

- Keyword recall only; no embeddings or FTS index.
- One active turn per worktree.
- Line blame can drift mid-turn; prefer function-level lookup.
- No retention/prune command yet.
