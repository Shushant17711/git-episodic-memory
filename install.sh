#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${HOME}/.local/bin"
SKILL_DIR="${HOME}/.agents/skills/git-episodic-memory"
PLUGIN_DIR="${HOME}/.config/opencode/plugins/chatlog"

mkdir -p "$BIN_DIR" "$SKILL_DIR" "$PLUGIN_DIR"

chmod +x "$ROOT/bin/chatlog"
ln -sfn "$ROOT/bin/chatlog" "$BIN_DIR/chatlog"
cp "$ROOT/SKILL.md" "$SKILL_DIR/SKILL.md"
cp "$ROOT/plugin/chatlog.ts" "$PLUGIN_DIR/index.ts"

printf 'Installed:\n'
printf '  %s -> %s\n' "$BIN_DIR/chatlog" "$ROOT/bin/chatlog"
printf '  %s\n' "$SKILL_DIR/SKILL.md"
printf '  %s\n' "$PLUGIN_DIR/index.ts"
printf '\n'
printf 'Next:\n'
printf '  1. Ensure %s is on PATH.\n' "$BIN_DIR"
printf '  2. Restart OpenCode so the plugin loads: opencode service restart\n'
printf '  3. If the plugin is not auto-discovered, add this to ~/.config/opencode/opencode.json:\n'
printf '       "plugins": ["%s"]\n' "$PLUGIN_DIR"
printf '\n'
printf 'Verify: chatlog doctor (inside a Git repository)\n'
printf 'Uninstall: rm -f %s/chatlog %s/SKILL.md %s/index.ts\n' "$BIN_DIR" "$SKILL_DIR" "$PLUGIN_DIR"
