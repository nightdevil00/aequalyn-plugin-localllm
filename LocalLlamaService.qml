pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Local LLM models: the shared state behind the bar widget (Llama.qml), its
// quick panel (LlamaQuick.qml) and the control-center page. Everything goes
// through the `llama-load` CLI (~/.local/bin/llama-load), the one loader for
// every GGUF in ~/Models: loading a model here also wires it into OpenCode
// (~/.config/opencode/opencode.jsonc `model`), so the next plain
// `opencode` run starts on it.
Singleton {
  id: root

  // our own bin/ helper first (shipped with the plugin), then the copy the
  // wiring installer puts in ~/.local/bin
  readonly property string loaderHome: (Quickshell.env("HOME") || "") + "/.local/bin/llama-load"
  readonly property string loaderPlugin: {
    const u = String(Qt.resolvedUrl("bin/llama-load"))
    return u.indexOf("file://") === 0 ? decodeURIComponent(u.slice(7)) : loaderHome
  }
  property string loader: loaderHome

  FileView {
    id: loaderProbe
    path: root.loaderPlugin
    printErrors: false
    onLoaded: if (String(text()).length > 0) root.loader = root.loaderPlugin
  }

  property var models: []
  property bool ready: false
  property bool running: false
  property bool healthy: false
  property string loadedAlias: ""
  property string loadedFile: ""
  property int port: 8080
  property string wired: ""
  property bool busy: false
  property string busyLabel: ""
  property string notice: ""
  property string pending: ""
  property string pendingAlias: ""

  // Wire the loaded model into OpenCode on load. Ours to keep, in our own
  // state folder: <state>/aequalyn/localllm/wire ("1" or "0").
  property bool wireOnLoad: true
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") || "") + "/.local/state") + "/aequalyn/localllm"

  function setWireOnLoad(v) {
    wireOnLoad = !!v
    wireSaveProc.command = ["sh", "-c", 'mkdir -p "$1" && printf %s "$2" > "$1/wire"', "sh", stateDir, wireOnLoad ? "1" : "0"]
    wireSaveProc.running = true
  }

  FileView {
    id: wireState
    path: root.stateDir + "/wire"
    printErrors: false
    onLoaded: root.wireOnLoad = String(text()).trim() !== "0"
  }

  Process { id: wireSaveProc; running: false }

  Component.onCompleted: root.refreshAll()

  Timer {
    interval: 15000; repeat: true
    running: root.ready && !root.busy
    onTriggered: statusProc.running = true
  }

  function refreshAll() {
    listProc.running = true
    statusProc.running = true
  }

  function shortName(alias) {
    let s = String(alias || "").replace(/\.gguf$/, "")
    s = s.replace(/^Qwen_/, "")
    s = s.replace(/^DeepSeek-V4-Pro-Qwen3\.5-/, "")
    s = s.replace(/\.((?:IQ|Q)\d(?:_[A-Za-z0-9]+)*)$/, " $1")
    s = s.replace(/-UNCENSORED-heretic/i, " heretic")
    s = s.replace(/^Qwen3-Coder-/, "Coder ")
    s = s.replace(/^Qwen4-/, "Qwen4 ")
    s = s.replace(/^Qwen3\.5-/, "Qwen3.5 ")
    s = s.replace(/^Qwen3-/, "Qwen3 ")
    s = s.replace(/^Devstral-Small-2-/, "Devstral ")
    s = s.replace(/-Instruct-2512$/, "")
    s = s.replace(/-RCO-layout-control$/, " RCO")
    s = s.replace(/-layout-control$/, "")
    s = s.replace(/_/g, " ")
    return s
  }

  function findModel(ref) {
    const want = String(ref || "")
    if (!want) return null
    for (let i = 0; i < models.length; i++) {
      const m = models[i]
      if (m.name === want || m.id === want) return m
    }
    const hits = models.filter(m => m.name.toLowerCase().indexOf(want.toLowerCase()) >= 0
                                    || m.id.toLowerCase().indexOf(want.toLowerCase()) >= 0)
    return hits.length === 1 ? hits[0] : null
  }

  function loadDefault() {
    const d = models.find(m => m.default) || models[0]
    if (d) load(d.name)
    else notice = "No models found in ~/Models"
  }

  function load(modelRef) {
    if (busy) return
    const m = findModel(modelRef)
    if (!m) { notice = "Model not found: " + modelRef; return }
    if (running && loadedAlias === m.id) { notice = shortName(m.id) + " is already loaded"; return }
    busy = true
    busyLabel = "Loading " + shortName(m.id) + "…"
    notice = ""
    pending = "load"
    pendingAlias = m.id
    // --force: the user picked it in the panel, even if it is tight on RAM
    actionProc.command = [loader, "start", m.name, "-d", "--force"]
    actionProc.running = true
  }

  function unload() {
    if (busy || !running) return
    busy = true
    busyLabel = "Unloading…"
    notice = ""
    pending = "unload"
    pendingAlias = loadedAlias
    actionProc.command = [loader, "stop"]
    actionProc.running = true
  }

  function chat() {
    if (busy || !running) return
    busy = true
    busyLabel = "Opening OpenCode…"
    notice = ""
    pending = "chat"
    pendingAlias = loadedAlias
    actionProc.command = [loader, "launch-opencode"]
    actionProc.running = true
  }

  function finishBusy(msg) {
    busy = false
    busyLabel = ""
    pendingAlias = ""
    notice = msg
    refreshAll()
  }

  function applyStatus(d) {
    running = !!d.running
    healthy = !!d.healthy
    loadedAlias = String(d.alias || "")
    loadedFile = String(d.model || "")
    port = Number(d.port || 8080)
    wired = String(d.wired || "")
  }

  Process {
    id: listProc
    command: [root.loader, "list", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          const d = JSON.parse(text)
          if (Array.isArray(d)) root.models = d
        } catch (e) {}
        root.ready = true
      }
    }
  }

  Process {
    id: statusProc
    command: [root.loader, "status", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { root.applyStatus(JSON.parse(text)) } catch (e) {}
      }
    }
  }

  Process {
    id: wireProc
    stdout: StdioCollector {}
    onExited: (code) => {
      const was = root.pending
      const alias = root.pendingAlias
      root.pending = ""
      if (was === "wireload")
        root.finishBusy(code === 0 ? "Loaded " + root.shortName(alias) + " · wired into OpenCode"
                                   : "Loaded " + root.shortName(alias) + " (wiring into OpenCode failed)")
      else if (was === "wireoff")
        root.finishBusy("Unloaded")
    }
  }

  Process {
    id: actionProc
    stdout: StdioCollector {}
    onExited: (code) => {
      const was = root.pending
      const alias = root.pendingAlias
      if (was === "load") {
        if (code !== 0) { root.pending = ""; root.finishBusy("Load failed — see llama-load logs"); return }
        if (root.wireOnLoad) {
          root.pending = "wireload"
          wireProc.command = [root.loader, "wire-opencode", alias]
          wireProc.running = true
        } else {
          root.pending = ""
          root.finishBusy("Loaded " + root.shortName(alias) + " (OpenCode default unchanged)")
        }
      } else if (was === "unload") {
        if (code !== 0) { root.pending = ""; root.finishBusy("Unload failed — see llama-load status"); return }
        root.pending = "wireoff"
        wireProc.command = [root.loader, "wire-opencode", "off"]
        wireProc.running = true
      } else if (was === "chat") {
        root.pending = ""
        root.finishBusy(code === 0 ? "OpenCode opened with " + root.shortName(alias)
                                   : "Could not open OpenCode")
      }
    }
  }

  IpcHandler {
    target: "localllm"
    function load(model: string): void { root.load(model) }
    function unload(): void { root.unload() }
    function chat(): void { root.chat() }
    function refresh(): void { root.refreshAll() }
  }
}
