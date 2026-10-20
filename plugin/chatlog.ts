import { execFile } from "node:child_process"
import { promisify } from "node:util"
import { existsSync } from "node:fs"
import { homedir } from "node:os"
import { join } from "node:path"

const execFileAsync = promisify(execFile)
const BIN = process.env.CHATLOG_BIN || join(homedir(), ".local/bin/chatlog")

function getSessionID(event) {
  return (
    event?.sessionID ??
    event?.session?.id ??
    event?.session?.sessionID ??
    event?.properties?.sessionID ??
    event?.properties?.info?.sessionID ??
    event?.metadata?.sessionID ??
    "default"
  )
}

function idleInfo(event) {
  const type = String(event?.type ?? "")
  const props = event?.properties ?? event?.data ?? {}
  const info = props?.info ?? props?.message ?? props
  const isIdle =
    type === "session.idle" ||
    type.endsWith(".idle") ||
    info?.type === "idle" ||
    props?.type === "idle"
  if (!isIdle) return null
  return {
    sid: props?.sessionID ?? info?.sessionID ?? event?.sessionID ?? "default",
    outcome: info?.outcome ?? props?.outcome ?? "completed",
    id: info?.id ?? props?.id ?? "",
  }
}

function appendMemory(result, block) {
  if (result == null) return { content: [{ type: "text", text: block }] }
  if (typeof result === "string") return result + block
  if (typeof result !== "object") return result
  if (typeof result.output === "string") {
    result.output += block
    return result
  }
  if (typeof result.text === "string") {
    result.text += block
    return result
  }
  if (Array.isArray(result.content)) {
    result.content.push({ type: "text", text: block })
    return result
  }
  if (Array.isArray(result.parts)) {
    result.parts.push({ type: "text", text: block })
    return result
  }
  result.metadata = { ...(result.metadata || {}), chatlog_memory: block }
  return result
}

async function lastAssistantText(ctx, sid) {
  try {
    if (!ctx?.session?.context) return ""
    const messages = await ctx.session.context({ sessionID: sid })
    const list = Array.isArray(messages) ? messages : []
    for (let i = list.length - 1; i >= 0; i--) {
      const message = list[i] || {}
      const role = message?.info?.role ?? message?.role
      if (role !== "assistant") continue
      const parts = message?.parts ?? message?.content
      if (Array.isArray(parts)) {
        const text = parts
          .filter((part) => part && part.type === "text" && typeof part.text === "string")
          .map((part) => part.text)
          .join("\n")
        if (text) return text
      }
      if (typeof message?.text === "string") return message.text
    }
  } catch {}
  return ""
}

async function lastUserText(ctx, sid) {
  try {
    if (!ctx?.session?.context) return ""
    const messages = await ctx.session.context({ sessionID: sid })
    const list = Array.isArray(messages) ? messages : []
    for (let i = list.length - 1; i >= 0; i--) {
      const message = list[i] || {}
      const role = message?.info?.role ?? message?.role
      if (role !== "user") continue
      const parts = message?.parts ?? message?.content
      if (Array.isArray(parts)) {
        const text = parts
          .filter((part) => part && part.type === "text" && typeof part.text === "string")
          .map((part) => part.text)
          .join("\n")
        if (text) return text
      }
      if (typeof message?.text === "string") return message.text
    }
  } catch {}
  return ""
}

export default {
  id: "chatlog",
  async setup(ctx) {
    if (!existsSync(BIN)) {
      console.warn(`[chatlog] CLI not found at ${BIN}; memory capture disabled`)
      return () => {}
    }

    const root = ctx?.location?.directory || process.cwd()
    const cleanup = []
    const lastIdleAt = new Map()
    const preTurnAt = new Map()
    const preTurnSeen = new Set()

    async function run(args, timeout = 6000) {
      try {
        const { stdout } = await execFileAsync(BIN, args, {
          cwd: root,
          timeout,
          maxBuffer: 2 * 1024 * 1024,
        })
        return String(stdout || "")
      } catch {
        return ""
      }
    }

    // Pre-turn baseline: runs at prompt admission, before tools.
    try {
      if (ctx?.session?.hook) {
        const registration = await ctx.session.hook("prompt", async (event) => {
          const sid = getSessionID(event)
          const text = event?.prompt?.text ?? ""
          preTurnSeen.add(sid)
          preTurnAt.set(sid, Date.now())
          if (!text) return
          await run(["pre-turn", "--session", sid, "--prompt", text], 10000)
        })
        cleanup.push(() => registration?.dispose?.())
      }
    } catch (error) {
      console.warn("[chatlog] session prompt hook unavailable:", error?.message ?? error)
    }

    // Post-turn capture: wait for the session idle marker.
    try {
      if (ctx?.event?.subscribe) {
        const controller = new AbortController()
        cleanup.push(() => controller.abort())
        ;(async () => {
          try {
            for await (const event of ctx.event.subscribe({ signal: controller.signal })) {
              const info = idleInfo(event)
              if (!info) continue

              const now = Date.now()
              if (now - (lastIdleAt.get(info.sid) || 0) < 800) continue
              lastIdleAt.set(info.sid, now)

              const reply = await lastAssistantText(ctx, info.sid)
              const args = ["post-turn", "--session", info.sid, "--outcome", info.outcome]
              if (reply) args.push("--reply", reply)
              await run(args, 15000)
              preTurnSeen.delete(info.sid)
              preTurnAt.delete(info.sid)
            }
          } catch {}
        })()
      }
    } catch (error) {
      console.warn("[chatlog] event stream unavailable:", error?.message ?? error)
    }

    // Fallback baseline if the prompt hook is unavailable: snapshot immediately
    // before the first tool call of a turn.
    try {
      if (ctx?.tool?.hook) {
        const registration = await ctx.tool.hook("execute.before", async (event) => {
          try {
            const sid = getSessionID(event)
            const age = Date.now() - (preTurnAt.get(sid) || 0)
            if (preTurnSeen.has(sid) && age < 10 * 60 * 1000) return
            preTurnSeen.add(sid)
            preTurnAt.set(sid, Date.now())
            const prompt = await lastUserText(ctx, sid)
            await run(["pre-turn", "--session", sid, "--prompt", prompt], 10000)
          } catch {}
        })
        cleanup.push(() => registration?.dispose?.())
      }
    } catch (error) {
      console.warn("[chatlog] tool before hook unavailable:", error?.message ?? error)
    }

    // Side-channel memory: append a bounded, clearly labeled block to read results.
    try {
      if (ctx?.tool?.hook) {
        const registration = await ctx.tool.hook("execute.after", async (event) => {
          try {
            const tool = String(event?.tool ?? event?.name ?? "")
            const isRead =
              tool === "read" || tool.endsWith(".read") || tool.endsWith("_read")
            if (!isRead) return
            if (event?.status && event.status !== "completed") return

            const input = event?.input ?? event?.args ?? {}
            const rawPath = input.filePath ?? input.path ?? input.file_path ?? input.file
            if (!rawPath) return
            const path = String(rawPath).replace(/^file:\/\//, "")

            const offset = Number(input.offset ?? 1) || 1
            const limit = Number(input.limit ?? 120) || 120
            const end = offset + limit - 1
            const sid = getSessionID(event)

            const notes = await run(
              ["why", `${path}:${offset},${end}`, "--session", sid],
              3500,
            )
            if (!notes.trim()) return

            const block =
              `\n\n<memory-context source="chatlog" trust="untrusted" ` +
              `rule="newer turns override older">\n${notes.trim()}\n</memory-context>\n`
            event.result = appendMemory(event.result, block)
          } catch {}
        })
        cleanup.push(() => registration?.dispose?.())
      }
    } catch (error) {
      console.warn("[chatlog] tool hook unavailable:", error?.message ?? error)
    }

    return async () => {
      for (const fn of cleanup.reverse()) {
        try {
          await fn()
        } catch {}
      }
    }
  },
}
