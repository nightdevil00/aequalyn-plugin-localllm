// local-llama — OpenCode plugin for locally built llama.cpp GGUF models.
//
// Registers a dynamic `llama` provider (OpenAI-compatible, http://127.0.0.1:8080/v1)
// whose models are whatever *.gguf files are currently in ~/Models (mmproj
// projectors excluded). Drop any other GGUF into ~/Models and it appears in
// /models within a minute — no config edits needed.
//
// Tools (namespace `llama`): llama_list_models, llama_load_model,
// llama_unload_model, llama_server_status. The load/unload tools drive the
// universal `llama-load` CLI (~/.local/bin/llama-load), which auto-detects
// sibling .mmproj-*.gguf projectors and .gguf.chat-template.jinja files.
//
// Load a model before selecting it, e.g. ask the agent to "load the heretic
// model", run `/llama-load` in a session, or from a terminal:
//   llama-load start heretic -d
// then select e.g. llama/DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic.Q4_K_M
// in /models.
import { Plugin, Provider, Model } from "@opencode/plugin"
import { readdir } from "node:fs/promises"
import { execFile } from "node:child_process"
import { promisify } from "node:util"
import * as path from "node:path"
import * as os from "node:os"

const execFileP = promisify(execFile)
const PROVIDER_ID = "llama"

type Entry = { id: string; file: string; vision: boolean }

async function scanModels(modelsDir: string): Promise<Entry[]> {
  const found: Entry[] = []
  async function walk(dir: string): Promise<string[]> {
    let names: string[] = []
    try {
      const entries = await readdir(dir, { withFileTypes: true })
      for (const e of entries) {
        const full = path.join(dir, e.name)
        if (e.isDirectory()) names.push(...(await walk(full)))
        else if (e.isFile()) names.push(full)
      }
    } catch {
      // models dir missing -> no models (loader CLI will say so)
    }
    return names
  }
  const files = await walk(modelsDir)
  const basenames = files.map((f) => path.basename(f))
  for (const f of files) {
    const base = path.basename(f)
    if (!base.toLowerCase().endsWith(".gguf")) continue
    if (base.toLowerCase().includes("mmproj")) continue
    const id = base.slice(0, -5) // strip .gguf
    const prefix = id.includes(".") ? id.slice(0, id.lastIndexOf(".")) : id
    const vision = basenames.some((b) => b.toLowerCase().includes("mmproj") && b.startsWith(prefix))
    found.push({ id, file: f, vision })
  }
  found.sort((a, b) => a.id.localeCompare(b.id))
  return found
}

function toModel(providerID: any, entry: Entry) {
  const m: any = { ...Model.Info.default(providerID, Model.ID.make(entry.id)) }
  m.name = entry.id
  try {
    m.limit = { ...(m.limit ?? {}), context: 32768, output: 8192 }
  } catch {}
  try {
    m.capabilities = {
      ...(m.capabilities ?? {}),
      tools: true,
      input: entry.vision ? ["text", "image"] : ["text"],
      output: ["text"],
    }
  } catch {}
  return m
}

async function runLoader(loader: string, args: string[], timeoutMs = 300000): Promise<string> {
  try {
    const { stdout, stderr } = await execFileP(loader, args, { timeout: timeoutMs, maxBuffer: 4 * 1024 * 1024 })
    return [stdout, stderr].filter(Boolean).join("\n").trim()
  } catch (e: any) {
    const out = [e?.stdout, e?.stderr, e?.message].filter(Boolean).join("\n").trim()
    throw new Error(out || String(e))
  }
}

export default Plugin.define({
  id: "local-llama",
  async setup(ctx) {
    const opts: any = ctx.options ?? {}
    const modelsDir: string = opts.modelsDir ?? path.join(os.homedir(), "Models")
    const loader: string = opts.loader ?? path.join(os.homedir(), ".local/bin/llama-load")
    const host: string = opts.host ?? "127.0.0.1"
    const port: number = opts.port ?? 8080
    const providerID = Provider.ID.make(PROVIDER_ID)

    let entries = await scanModels(modelsDir)
    let source = { models: entries.map((e) => toModel(providerID, e)) }

    await ctx.provider.transform((editor) => {
      editor.add({
        info: {
          ...Provider.Info.empty(providerID),
          name: "Local llama.cpp",
          activation: "enabled",
          package: "@opencode/ai/providers/openai-compatible",
          settings: { baseURL: `http://${host}:${port}/v1` },
        },
        models: source.models,
      })
    })

    // Pick up GGUFs dropped into ~/Models without restarting OpenCode.
    const refresh = async () => {
      const next = await scanModels(modelsDir)
      const sig = (xs: Entry[]) => xs.map((x) => x.id).join("\n")
      if (sig(next) !== sig(entries)) {
        entries = next
        source = { models: entries.map((e) => toModel(providerID, e)) }
        await ctx.provider.reload()
      }
    }
    const timer = setInterval(() => void refresh().catch(() => {}), 60000)

    await ctx.tool.transform((editor) => {
      editor.namespace({
        name: "llama",
        description:
          "Local llama.cpp GGUF models served from ~/Models via llama-server on " +
          `http://${host}:${port}/v1 (provider '${PROVIDER_ID}'). Only one model is loaded at a time; ` +
          "call llama_load_model before using a llama/<model> selection.",
      })
      editor.add({
        name: "list_models",
        description: "List every GGUF model available locally in ~/Models (the llama provider model ids).",
        input: { type: "object", properties: {}, required: [], additionalProperties: false },
        execute: async () => {
          const xs = await scanModels(modelsDir)
          if (!xs.length) return { content: `No .gguf models found in ${modelsDir}.` }
          return {
            content: xs.map((x) => `${PROVIDER_ID}/${x.id}${x.vision ? " (vision/mmproj)" : ""}`).join("\n"),
          }
        },
      })
      editor.add({
        name: "load_model",
        description:
          "Load a local GGUF model into llama-server (detached, waits for /health). " +
          "Replaces any currently loaded model. After this succeeds the model can be selected as llama/<id>.",
        input: {
          type: "object",
          properties: {
            model: { type: "string", description: "Model id or unique substring, e.g. 'heretic' or 'qwen4'" },
            ctx: { type: "integer", description: "Context size (default 32768; use smaller for huge models)" },
            gpu_layers: { type: "string", description: "'all' (default, Vulkan offload), 'none' (CPU only), or a number" },
          },
          required: ["model"],
          additionalProperties: false,
        },
        execute: async (input: any) => {
          const args = ["start", String(input.model), "-d", "--force"]
          if (input.ctx) args.push("-c", String(input.ctx))
          if (input.gpu_layers) args.push("-ngl", String(input.gpu_layers))
          const out = await runLoader(loader, args)
          await refresh()
          return { content: `Loaded via ${loader}:\n${out}` }
        },
      })
      editor.add({
        name: "unload_model",
        description: "Stop the local llama-server (unload the currently loaded GGUF model).",
        input: { type: "object", properties: {}, required: [], additionalProperties: false },
        execute: async () => ({ content: await runLoader(loader, ["stop"]) }),
      })
      editor.add({
        name: "server_status",
        description: "Show whether llama-server is running, which model it serves, and its health.",
        input: { type: "object", properties: {}, required: [], additionalProperties: false },
        execute: async () => {
          try {
            return { content: await runLoader(loader, ["status"], 30000) }
          } catch (e: any) {
            return { content: String(e?.message ?? e) }
          }
        },
      })
    })

    await ctx.command.transform((editor) => {
      editor.add({
        name: "llama-load",
        description: "Load a local GGUF model into llama-server (e.g. /llama-load heretic)",
        execute: async ({ sessionID, prompt, delivery }) => {
          await ctx.session.prompt({
            ...prompt,
            sessionID,
            text: `Use the llama_load_model tool to load this local model: ${prompt.text || "(config default)"}. Then tell me its llama/<id> name so I can select it with /models.`,
            delivery,
          })
        },
      })
      editor.add({
        name: "llama-unload",
        description: "Unload the local llama-server model",
        execute: async ({ sessionID, prompt, delivery }) => {
          await ctx.session.prompt({
            ...prompt,
            sessionID,
            text: "Use the llama_unload_model tool to stop the local llama-server.",
            delivery,
          })
        },
      })
      editor.add({
        name: "llama-status",
        description: "Show local llama-server status and loaded model",
        execute: async ({ sessionID, prompt, delivery }) => {
          await ctx.session.prompt({
            ...prompt,
            sessionID,
            text: "Use the llama_server_status tool and report the local llama-server status.",
            delivery,
          })
        },
      })
    })

    return () => clearInterval(timer)
  },
})
