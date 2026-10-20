// Mock-context smoke test for the OpenCode adapter.
// Creates a throwaway Git repository, imports the plugin, simulates a prompt
// hook, an idle event, and a read result, then verifies capture and injection.

import { execFileSync } from "node:child_process"
import { copyFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { dirname, join } from "node:path"
import { fileURLToPath, pathToFileURL } from "node:url"
import { setTimeout as sleep } from "node:timers/promises"

const ROOT = dirname(dirname(fileURLToPath(import.meta.url)))
const BIN = join(ROOT, "bin", "chatlog")
const TMP = mkdtempSync(join(tmpdir(), "chatlog-plugin-"))
const REPO = join(TMP, "repo")
let failed = 0

function check(condition, message) {
  if (condition) {
    console.log(`ok - ${message}`)
  } else {
    failed += 1
    console.error(`not ok - ${message}`)
  }
}

function git(...args) {
  return execFileSync("git", args, { cwd: REPO, encoding: "utf8", stdio: "pipe" })
}

try {
  execFileSync("mkdir", ["-p", REPO])
  git("init", "-q")
  git("config", "user.email", "test@example.com")
  git("config", "user.name", "test")
  git("config", "commit.gpgsign", "false")
  writeFileSync(
    join(REPO, "code.py"),
    "def resize(w):\n    return w * 2\n\ndef other():\n    return 1\n",
  )
  git("add", "code.py")
  git("commit", "-qm", "init")

  const pluginPath = join(TMP, "plugin.mjs")
  copyFileSync(join(ROOT, "adapters", "opencode", "index.ts"), pluginPath)
  process.env.CHATLOG_BIN = BIN

  const hooks = {}
  let releaseIdle
  const idleGate = new Promise((resolve) => {
    releaseIdle = resolve
  })

  const ctx = {
    location: { directory: REPO },
    session: {
      hook: async (name, callback) => {
        hooks[name] = callback
        return { async dispose() {} }
      },
      context: async () => [
        { info: { role: "user" }, parts: [{ type: "text", text: "go" }] },
        {
          info: { role: "assistant" },
          parts: [{ type: "text", text: "Clamped resize to 1568." }],
        },
      ],
    },
    tool: {
      hook: async (name, callback) => {
        hooks[name] = callback
        return { async dispose() {} }
      },
    },
    event: {
      subscribe: async function* () {
        await idleGate
        yield {
          type: "session.idle",
          properties: { sessionID: "p1", outcome: "succeeded", id: "idle-1" },
        }
      },
    },
  }

  const mod = await import(pathToFileURL(pluginPath).href)
  const cleanup = await mod.default.setup(ctx)

  check(typeof hooks.prompt === "function", "plugin registers the prompt hook")
  check(typeof hooks["execute.after"] === "function", "plugin registers the tool hook")

  await hooks.prompt({
    sessionID: "p1",
    prompt: { text: "Never resize above 1568px; breaks tile math." },
  })

  writeFileSync(
    join(REPO, "code.py"),
    "def resize(w):\n    return min(w, 1568) * 2\n\ndef other():\n    return 1\n",
  )

  releaseIdle()

  let captured = false
  for (let i = 0; i < 50; i++) {
    await sleep(100)
    let log = ""
    try {
      log = git("log", "--oneline", "refs/chats/history")
    } catch {
      continue
    }
    if (log.includes("Never resize above 1568px")) {
      captured = true
      break
    }
  }
  check(captured, "plugin captures the post-turn snapshot")

  const event = {
    tool: "read",
    status: "completed",
    sessionID: "p2",
    input: { filePath: "code.py", offset: 1, limit: 3 },
    result: { content: [{ type: "text", text: "def resize(w): ..." }] },
  }
  await hooks["execute.after"](event)

  const injected = event.result.content.map((part) => part.text || "").join("\n")
  check(injected.includes("memory-context"), "read hook injects a memory block")
  check(
    injected.includes("Never resize above 1568px"),
    "injected block contains the constraint",
  )
  check(injected.includes("untrusted"), "injected block is labeled untrusted")

  const onDisk = readFileSync(join(REPO, "code.py"), "utf8")
  check(!onDisk.includes("memory-context"), "memory block is not written to disk")

  await cleanup()
} finally {
  rmSync(TMP, { recursive: true, force: true })
}

if (failed > 0) {
  console.error(`\n${failed} plugin smoke check(s) failed`)
  process.exitCode = 1
} else {
  console.log("\nplugin smoke test passed")
}
