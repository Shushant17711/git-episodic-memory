# OpenCode adapter

`index.ts` is an OpenCode V2 plugin. It is a plain object export, so it does not
need a package manifest or a build step.

## Install

```bash
mkdir -p ~/.config/opencode/plugins/chatlog
cp index.ts ~/.config/opencode/plugins/chatlog/index.ts
```

Enable it in `~/.config/opencode/opencode.json` if your build does not
auto-discover global plugin directories:

```json
{
  "plugins": ["/home/YOU/.config/opencode/plugins/chatlog"]
}
```

Restart OpenCode:

```bash
opencode service restart
```

## Hooks

| Hook | Call |
|---|---|
| `ctx.session.hook("prompt", ...)` | `chatlog pre-turn --session <id> --prompt <text>` |
| `ctx.tool.hook("execute.before", ...)` | fallback `pre-turn` on the first tool call |
| `ctx.event.subscribe` idle | `chatlog post-turn --session <id> --outcome <status> --reply <text>` |
| `ctx.tool.hook("execute.after", ...)` for `read` | `chatlog why <path>:<start>,<end> --session <id>` |

The read hook appends a `<memory-context trust="untrusted">` block to the tool
result. It never edits the file on disk.

## Failure behavior

Every registration and every `execFile` is wrapped. If a hook is missing or a
command times out, the plugin does nothing. It must never break an agent session.

If capture is not working:

```bash
chatlog doctor
chatlog log
```

Check that `chatlog` is on `PATH` or set `CHATLOG_BIN` to its absolute path.
