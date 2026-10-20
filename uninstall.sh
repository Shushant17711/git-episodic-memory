#!/usr/bin/env bash
set -euo pipefail

BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
SKILL_DIR="${SKILL_DIR:-$HOME/.agents/skills/git-episodic-memory}"
CLAUDE_SKILL_DIR="${CLAUDE_SKILL_DIR:-$HOME/.claude/skills/git-episodic-memory}"
PLUGIN_DIR="${PLUGIN_DIR:-$HOME/.config/opencode/plugins/chatlog}"

rm -f "$BIN_DIR/chatlog"
rm -rf "$SKILL_DIR" "$CLAUDE_SKILL_DIR" "$PLUGIN_DIR"

printf 'Removed:\n'
printf '  %s\n' "$BIN_DIR/chatlog"
printf '  %s\n' "$SKILL_DIR"
printf '  %s\n' "$CLAUDE_SKILL_DIR"
printf '  %s\n' "$PLUGIN_DIR"
printf '\n'
printf 'Memory data was not touched. To remove it from a repository:\n'
printf '  git update-ref -d refs/chats/history\n'
printf '  git update-ref -d refs/notes/chat-transcripts\n'
printf '  git for-each-ref --format="%%(refname)" refs/chats/worktrees | xargs -r -n1 git update-ref -d\n'
printf 'Then run: git gc\n'
