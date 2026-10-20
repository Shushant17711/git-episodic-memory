# Changelog

All notable changes are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
