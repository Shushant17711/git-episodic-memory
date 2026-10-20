#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
SKILL_DIR="${SKILL_DIR:-$HOME/.agents/skills/git-episodic-memory}"
CLAUDE_SKILL_DIR="${CLAUDE_SKILL_DIR:-$HOME/.claude/skills/git-episodic-memory}"
PLUGIN_DIR="${PLUGIN_DIR:-$HOME/.config/opencode/plugins/chatlog}"

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  cat <<'EOF'
Install chatlog.

Environment overrides:
  BIN_DIR           default: ~/.local/bin
  SKILL_DIR         default: ~/.agents/skills/git-episodic-memory
  CLAUDE_SKILL_DIR  default: ~/.claude/skills/git-episodic-memory
  PLUGIN_DIR        default: ~/.config/opencode/plugins/chatlog
  INSTALL_CLAUDE    set to 1 to install the skill even without ~/.claude

Examples:
  ./install.sh
  BIN_DIR="$HOME/bin" ./install.sh
EOF
  exit 0
fi

command -v git >/dev/null || { printf 'git is required\n' >&2; exit 1; }
command -v jq  >/dev/null || { printf 'jq is required (install jq first)\n' >&2; exit 1; }

mkdir -p "$BIN_DIR" "$SKILL_DIR" "$PLUGIN_DIR"
chmod +x "$ROOT/bin/chatlog"
ln -sfn "$ROOT/bin/chatlog" "$BIN_DIR/chatlog"

cp "$ROOT/SKILL.md" "$SKILL_DIR/SKILL.md"
cp "$ROOT/adapters/opencode/index.ts" "$PLUGIN_DIR/index.ts"

if [[ -d "$HOME/.claude" || "${INSTALL_CLAUDE:-0}" == "1" ]]; then
  mkdir -p "$CLAUDE_SKILL_DIR"
  cp "$ROOT/SKILL.md" "$CLAUDE_SKILL_DIR/SKILL.md"
fi

printf 'Installed:\n'
printf '  %s -> %s\n' "$BIN_DIR/chatlog" "$ROOT/bin/chatlog"
printf '  %s\n' "$SKILL_DIR/SKILL.md"
printf '  %s\n' "$PLUGIN_DIR/index.ts"
if [[ -f "$CLAUDE_SKILL_DIR/SKILL.md" ]]; then
  printf '  %s\n' "$CLAUDE_SKILL_DIR/SKILL.md"
fi
printf '\n'
printf 'Next:\n'
printf '  1. Ensure %s is on PATH.\n' "$BIN_DIR"
printf '  2. Restart OpenCode: opencode service restart\n'
printf '  3. If the plugin is not auto-discovered, add this to ~/.config/opencode/opencode.json:\n'
printf '       "plugins": ["%s"]\n' "$PLUGIN_DIR"
printf '\n'
printf 'Claude Code hooks: %s\n' "$ROOT/adapters/claude-code/settings.example.json"
printf 'Verify inside a Git repo: chatlog doctor\n'
printf 'Uninstall: %s/uninstall.sh\n' "$ROOT"
