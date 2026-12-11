// ============================================================================
// localllm -- "Local LLM" Aequalyn plugin   *** REAL, offline, GUI chat ***
//
// A full GUI window (not a console) for a completely local LLM stack:
//
//   1. INSTALL a backend      Ollama | llama.cpp; OpenCode needs none (root ONLY via the
//                              Aequalyn needsRoot gate: aequalyn-watchdog exec-root)
//   2. START the service      this plugin runs BOXED (group "background") behind the
//                              watchdog's wall, so inference servers are the host's:
//                              Ollama's system service via the root gate, a llama.cpp
//                              server the user already runs, OpenCode's own service.
//                              The plugin never spawns a model server inside its wall
//                              (the wall's RAM/CPU budget is for the chat, not a model).
//   3. SCAN hardware          real CPU / RAM / GPU VRAM / disk -> model tier
//   4. DOWNLOAD + LOAD a model  real Ollama /api/pull (NDJSON), local GGUF files;
//                              real fit check + quantization; keep_alive load/unload
//   5. CHAT                   REAL streaming (Ollama NDJSON / llama.cpp SSE),
//                              thinking tokens, stop, history, persistence
//   6. FILES & FOLDERS        attach files/folders AND OpenCode-style scoped,
//                              per-item-granted file access. Read tools plus
//                              OPTIONAL editing (edit_file/write_file, ask by
//                              default, backups) and Aequalyn OS/desktop tools.
//
// Inference + chats are local (127.0.0.1). The optional web/news/git tools
// fetch public data from the network ONLY when the model calls them.
// Aequalyn conventions (shell/PLUGINS.md): Scope entry, `theme`, kit, KitHost,
// IpcHandler "localllm", KitStore persistence, `Component.onDestruction` cleanup.
// ============================================================================
import QtQuick
import QtQuick.Controls
import QtQuick.Window
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "root:/plugins/kit"
import "root:/settings"
import "root:/settings/center"
import QtQuick.Effects
import "root:/Plugins.js" as Registry
import "js/Backend.js" as BE
import "js/ModelCatalog.js" as Catalog

Item {
    id: root
    property var theme: null

    // Boxed: the watchdog host runs this plugin in its own process behind its wall
    // (QS_APP_ID=org.aequalyn.sandbox.localllm there). A few host-side things are
    // impossible from inside the wall (launching apps, changing settings, asking
    // the user's systemd-user session); those paths say so instead of failing oddly.
    readonly property bool sandboxed: String(Quickshell.env("QS_APP_ID") || "").indexOf(".sandbox.") >= 0

    // Loopback HTTP through our own bin/ helper (no in-QML HTTP client).
    Net { id: net }

    // ------------------------------------------------------------------
    // palette
    // ------------------------------------------------------------------
    readonly property color c_bg:       theme ? theme.bgBase        : "#141414"
    readonly property color c_surface:  theme ? theme.bgSurface     : "#1e1e1e"
    readonly property color c_hover:    theme ? theme.bgHover       : "#2a2a2a"
    readonly property color c_selected: theme && theme.bgSelected   ? theme.bgSelected   : "#283457"
    readonly property color c_overlay:  theme && theme.bgOverlay    ? theme.bgOverlay    : "#88000000"
    readonly property color c_border:   theme ? theme.bgBorder      : "#333333"
    readonly property color c_text:     theme ? theme.textPrimary   : "#e0e0e0"
    readonly property color c_text2:    theme ? theme.textSecondary : "#c0c0c0"
    readonly property color c_muted:    theme ? theme.textMuted     : "#8a8a8a"
    readonly property color c_accent:   theme ? theme.accentPrimary : "#7aa2f7"
    readonly property color c_green:    theme && theme.accentGreen  ? theme.accentGreen  : "#9ece6a"
    readonly property color c_orange:   theme && theme.accentOrange ? theme.accentOrange : "#ff9e64"
    readonly property color c_red:      theme && theme.accentRed    ? theme.accentRed    : "#f7768e"
    readonly property color c_cyan:     theme && theme.accentCyan   ? theme.accentCyan   : "#7dcfff"
    readonly property string sans: AequalynSettings.uiFont
    readonly property string mono: AequalynSettings.monoFont
    function tint(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

    readonly property string home: Quickshell.env("HOME") || ""
    readonly property string baseUrl: BE.baseUrl(root.backend, root.port)

    // The folders plugin.json's needs.files lets this plugin see through the wall
    // (kept in step with the manifest by hand). Outside them there is simply
    // nothing to read or write, so grants are refused up front with the reason.
    readonly property var wallReadRoots: [home + "/Projects", home + "/Documents", home + "/Desktop",
                                          home + "/Downloads", home + "/models", home + "/.ollama/models",
                                          home + "/.local/state/aequalyn/localllm/models"]
    readonly property var wallWriteRoots: [home + "/Projects", home + "/Documents", home + "/Desktop", home + "/Downloads"]
    function underAny(path, roots) { return roots.some(function (r) { return r !== "" && BE.pathUnder(path, r) }) }
    function tilde(s) { return String(s).split(root.home).join("~") }   // no String.replaceAll in this JS engine
    function wallBlocked(path, write) {
        if (!root.sandboxed || !path) return ""
        if (write) return root.underAny(path, root.wallWriteRoots) ? "" : "outside the folders this plugin may change (" + root.tilde(root.wallWriteRoots.join(", ")) + ")"
        return root.underAny(path, root.wallReadRoots) ? "" : "outside the folders this plugin may read (" + root.tilde(root.wallReadRoots.join(", ")) + ")"
    }

    // ==================================================================
    //  persistence (kit KitStore -> ~/.local/state/aequalyn/localllm/)
    // ==================================================================
    KitStore {
        id: store
        pluginId: "localllm"
        defaults: ({ backend: "ollama", port: 0, accessScope: "workspace", quant: "Q4_K_M",
                     workspace: [], lastModel: "", think: false, maxRounds: 8, editMode: "ask", actionMode: "ask", newsRegion: "auto", numCtx: 8192 })
        onLoadedChanged: if (loaded) root.restore()
    }
    // the sandbox host reads settings through a root property of this name
    property alias settingsStore: store
    // chat history persistence -> ~/.local/state/aequalyn/localllm/chats.json
    KitStore {
        id: chatStore
        pluginId: "localllm"
        fileName: "chats.json"
        defaults: ({ chats: [], currentChatId: "" })
        onLoadedChanged: if (loaded) root.restoreChats()
    }
    function restore() {
        root.backend = store.values.backend || "ollama"
        root.port = store.values.port || 0
        root.accessScope = store.values.accessScope || "workspace"
        root.quant = store.values.quant || "Q4_K_M"
        root.workspace = Array.isArray(store.values.workspace) ? store.values.workspace : []
        root.think = store.values.think === true
        root.editMode = store.values.editMode || "ask"
        root.actionMode = store.values.actionMode || "ask"
        root.newsRegion = store.values.newsRegion || "auto"
        root.numCtx = store.values.numCtx || 8192
        root.maxRounds = store.values.maxRounds || 8
        if (store.values.lastModel) { root.loadedModel = store.values.lastModel; root.selectedModelId = store.values.lastModel }
    }
    function persist() {
        store.set("backend", root.backend); store.set("port", root.port)
        store.set("accessScope", root.accessScope); store.set("quant", root.quant)
        store.set("workspace", root.workspace); store.set("think", root.think); store.set("editMode", root.editMode); store.set("actionMode", root.actionMode); store.set("newsRegion", root.newsRegion); store.set("numCtx", root.numCtx)
        store.set("lastModel", root.loadedModel)
    }

    // ==================================================================
    //  BACKENDS (real)
    // ==================================================================
    property string backend: "ollama"                       // "ollama" | "llamacpp"
    property int port: 0                                    // 0 -> backend default
    readonly property var backendInfo: BE.DEFAULTS[root.backend]
    property bool installed: false
    property bool sysServiceActive: false
    property bool serviceRunning: false
    property bool serviceBusy: false
    property string serviceNote: ""
    property string version: ""

    readonly property string hwScript: Qt.resolvedUrl("helper/detect-hardware.sh").toString().replace("file://", "")
    readonly property string ctxScript: Qt.resolvedUrl("helper/read-context.sh").toString().replace("file://", "")

    ContextReader { id: cr }

    // ----- root gate (Aequalyn): pinned actions only, no privilege escalation in QML -----
    // ----- root gate: all privilege escalation goes through `aequalyn-watchdog exec-root` -----
    // `aequalyn-watchdog exec-root <id> --as <id>` runs a PINNED argv declared in `needsRoot`;
    // the shell shows the escalation window; password on stdin, never in argv. NO direct
    // privilege escalation from plugin QML (Aequalyn forbids + would kill; market rejects).
    // The watchdog accepts this caller: an in-process Store plugin names itself with
    // `--as localllm`, and `root_actions_of()` reads the pinned actions from this
    // plugin's plugin.json first (then Plugins.js for built-ins). The approval window
    // names the plugin, the action and the exact command; a denial or an unavailable
    // gate lands in `onErr`, and the caller says how to start the service on the
    // machine instead. No root is ever reached any other way. (Boxed, the caller is
    // pinned by its process and needs no `--as`; it is passed anyway, harmlessly.)
    // a root action with visible feedback: the shell's approval window asks first
    function gateAction(actionId) {
        root.serviceNote = actionId + ": waiting for approval…"
        root.gateRun(actionId,
            function (out) { root.serviceNote = actionId + ": done " + String(out || "").slice(0, 200); root.refreshService() },
            function (out) { root.serviceNote = actionId + ": " + String(out || "denied").slice(0, 200) })
    }
    // Behind the wall there is no ~/.local/bin and no aequalyn-watchdog on PATH
    // (it lives in the shell config's tools/, and as a ~/.local/bin symlink on the
    // host). The host sets QS_CONFIG_PATH to the running shell's config, which the
    // wall binds read-only at the same path — so call the watchdog from there.
    function watchdogPath() {
        var cfg = Quickshell.env("QS_CONFIG_PATH") || ""
        return cfg !== "" ? cfg + "/tools/watchdog/aequalyn-watchdog" : "aequalyn-watchdog"
    }
    function gateRun(actionId, onOk, onErr) {
        // The window may wait out its own timeout (120s by default) and the pinned
        // command itself (a package install) may then run for minutes: the watchdog
        // client is allowed up to ~780s, so don't cut it off at 180s mid-install.
        cr.run([root.watchdogPath(), "exec-root", actionId, "--as", "localllm"], function (out, code) {
            if (code === 0) { if (onOk) onOk(out) } else if (onErr) onErr(out)
        }, 900)
    }

    // ----- install (real; needsRoot gate; see registration/) -----
    property bool installing: false
    property string installLog: ""
    function installBackend() {
        if (root.installing) return
        if (root.backend === "opencode") {
            root.installLog = "OpenCode needs no install: it manages its own service and models. Pick a model in Model.\n"
            return
        }
        root.installing = true; root.installLog = "requesting install via Aequalyn root gate…\n"
        var action = root.backend === "ollama" ? "install-ollama" : "install-llamacpp"
        root.installLog += "aequalyn-watchdog exec-root " + action + "\n"
        gateRun(action,
            function (out) { root.installLog += (out || "install ok") + "\n"; root.installing = false; root.refreshService() },
            function (out) {
                root.installLog += "The root gate didn't run it (see above). Install the backend with your package manager, then press Refresh.\n" + (out || "") + "\n"
                root.installing = false
                root.refreshService()
            })
    }

    // ----- service start/stop -----
    // Boxed: model servers belong to the host machine, never to this process.
    // Ollama's and llama.cpp's system services are started/stopped through the
    // root gate (the supervisor runs them outside the wall, so their RAM is
    // never this plugin's budget problem); a llama.cpp server the user already
    // runs (e.g. a user service) is detected as-is and left alone. OpenCode
    // manages its own service process.
    function startService() {
        if (root.serviceBusy) return
        root.serviceBusy = true; root.serviceNote = "starting…"
        if (root.backend === "opencode") {
            // OpenCode manages its own service. If one already answers (started
            // by an earlier Start in this same run), don't start another.
            cr.run(["opencode", "api", "get", "/api/info"], function (out, code) {
                if (code === 0) { root.pollHealth(); return }
                cr.run(["opencode", "service", "start"], function () {
                    cr.run(["opencode", "service", "status"], function (out2) { root.serviceNote = "OpenCode service " + (out2.trim() || "unknown"); root.installLog = out2 })
                    root.pollHealth()
                }, 30)
            }, 15)
            return
        }
        if (root.backend === "ollama") {
            BE.health("ollama", root.baseUrl, function (ok) {
                if (ok) { root.serviceBusy = false; root.serviceNote = ""; root.refreshService(); return }
                // the host's ollama system service, through the root gate
                root.gateRun("start-ollama",
                    function () { root.pollHealth() },
                    function (out) { root.serviceBusy = false; root.serviceNote = "Ollama not started (root gate: " + String(out || "denied").slice(0, 160) + "). Start it on this machine (systemctl start ollama), then Refresh."; root.refreshService() })
            })
            return
        }
        // llama.cpp: if a server already answers, just use it. Otherwise ask
        // the root gate to start the user's own llama-server user service
        // (running as them — the gate action derives the user from the
        // invoking session), then poll until it serves.
        BE.health("llamacpp", root.baseUrl, function (ok) {
            if (ok) { root.serviceBusy = false; root.serviceNote = ""; root.refreshService(); return }
            root.gateRun("start-llamacpp-user",
                function () { root.pollHealth() },
                function (out) { root.serviceBusy = false; root.serviceNote = "llama-server not started (root gate: " + String(out || "denied").slice(0, 160) + "). If you have no llama-server user service, create one (systemctl --user edit llama-server.service) or start any llama-server on 127.0.0.1:" + root.effPort + ", then press Start again."; root.refreshService() })
        })
    }
    property string ggufModel: ""          // path to a .gguf for llama.cpp (what to ask the host's server for)

    property int _healthTries: 0
    // One probe at a time: a health check can take seconds (the opencode CLI
    // starting, a sleeping llama.cpp waking) and the 600ms timer must not
    // stack up concurrent copies of it inside the wall's RAM budget.
    property bool _healthBusy: false
    property double _lastRefreshAt: 0
    property bool _ocPollBusy: false
    property bool _ocFormBusy: false
    function pollHealth() {
        root._healthTries = 0
        healthTimer.start()
    }
    Timer {
        id: healthTimer; interval: 600; repeat: true
        onTriggered: {
            if (root._healthBusy) return
            root._healthBusy = true
            if (root.backend === "opencode") {
                cr.run(["opencode", "api", "get", "/api/info"], function (o, code) {
                    root._healthBusy = false
                    if (code === 0) { healthTimer.stop(); root.serviceBusy = false; root.serviceNote = ""; root.refreshService() }
                    else if (++root._healthTries > 20) { healthTimer.stop(); root.serviceBusy = false; root.serviceNote = "OpenCode service unavailable" }
                }); return
            }
            BE.health(root.backend, root.baseUrl, function (ok) {
                root._healthBusy = false
                if (ok) { healthTimer.stop(); root.serviceBusy = false; root.serviceNote = ""; root.refreshService() }
                else if (++root._healthTries > 48) {
                    healthTimer.stop(); root.serviceBusy = false
                    root.serviceNote = root.backend === "llamacpp"
                        ? "no llama-server reachable on 127.0.0.1:" + root.effPort + " — start one on this machine (e.g. your llama-server service), then Refresh"
                        : "service did not come up"
                }
            })
        }
    }

    function stopService() {
        healthTimer.stop()
        if (root.backend === "opencode") {
            // opencode manages its own service; we only stop this chat
            root.ocInterrupt(); root.serviceBusy = false
            root.serviceNote = "OpenCode service is managed by OpenCode; only this chat was stopped."
            root.serviceRunning = false; root.loadedModel = ""
            return
        }
        if (root.backend === "ollama") {
            // only the root gate can stop the host's system service from in here
            root.gateRun("stop-ollama",
                function () { root.serviceNote = "Ollama stopped" },
                function (out) { root.serviceNote = "Ollama was not stopped (root gate: " + String(out || "denied").slice(0, 160) + ")" })
        } else if (root.backend === "llamacpp") {
            // stop the user's own llama-server user service through the gate
            root.gateRun("stop-llamacpp-user",
                function () { root.serviceNote = "llama-server stopped (user service)" },
                function (out) { root.serviceNote = "llama-server not stopped (root gate: " + String(out || "denied").slice(0, 160) + "). A server running any other way is unaffected either way." })
        }
        root.serviceRunning = false; root.serviceBusy = false; root.loadedModel = ""
        root._healthTries = 0
        root.refreshService()
    }

    // ==============================================================
    //  BACKEND SWITCHING: clear this plugin's own state, then switch.
    //  Host services are the machine's, not this plugin's to stop: switching
    //  unloads any Ollama model over its API, interrupts (and, when OpenCode
    //  is not the target, stops) OpenCode's chat, and leaves a llama.cpp
    //  server exactly as it was. It never asks for root.
    //  `keep` = the backend being selected.
    // ==============================================================
    function stopEverything(keep): void {
        healthTimer.stop(); root._healthTries = 0; root.serviceBusy = false
        if (root.streaming) { root.streaming = false; root.streamed = "" }
        if (root.backend === "ollama" && root.loadedModel) BE.unload("ollama", root.baseUrl, root.loadedModel, function () {})
        if (root.backend === "opencode") root.ocInterrupt()
        if (keep !== "opencode") { cr.run(["opencode", "service", "stop"], function () {}, 20); root.ocInterrupt() }
        root.loadedModel = ""; root.ocSessionId = ""; root.serviceNote = ""; root.serviceRunning = false
        root.ggufModel = ""
    }
    function switchBackend(key) {
        if (root.backend === key) return
        root.stopEverything(key)                              // stop everything else first
        root.backend = key
        root.loadedModel = ""; root.ocSessionId = ""; root.serviceNote = ""; root.serviceBusy = false
        root.ggufModel = ""
        root.persist(); root.refreshService(); root.scanGGUF()
    }

    readonly property int effPort: root.port > 0 ? root.port : root.backendInfo.port

    // ----- service + model refresh (real) -----
    function refreshService() {
        var now = Date.now()
        if (now - root._lastRefreshAt < 3500) return   // coalesce into one round of probes
        root._lastRefreshAt = now
        // installed?
        cr.run(["sh", "-c", "command -v " + root.backendInfo.binary], function (out, code) {
            root.installed = (code === 0 && out.trim() !== "")
        })
        // systemd system service active? (ollama)
        if (root.backend === "ollama") {
            cr.run(["systemctl", "is-active", "ollama"], function (out) { root.sysServiceActive = out.trim() === "active" })
        } else root.sysServiceActive = false   // llama.cpp/OpenCode: the health check decides
        // version
        if (root.backend === "ollama") BE.getJson(root.baseUrl + "/api/version", function (j) { root.version = (j && j.version) || "" })
        // health -> serviceRunning
        if (root.backend === "opencode") {
            cr.run(["opencode", "api", "get", "/api/info"], function (out, code) {
                root.serviceRunning = code === 0
                root.version = BE.ocInfo(out) || root.version
                if (code === 0) root.refreshModels()
            })
        } else BE.health(root.backend, root.baseUrl, function (ok) {
            root.serviceRunning = ok || root.sysServiceActive
            if (ok) root.refreshModels()
        })
    }
    // Quiet when idle (PLUGINS.md): the 4s service refresh (a few short processes)
    // runs only while the window is open. Opening it refreshes at once (see
    // panel.onVisibleChanged), and start/stop/load refresh through their own paths.
    Timer { interval: 4000; repeat: true; running: panel.visible; triggeredOnStart: true; onTriggered: root.refreshService() }

    // ==================================================================
    //  HARDWARE (real scan)
    // ==================================================================
    property var hardware: ({ cpu: "scanning…", cores: 0, threads: 0, ramGB: 0, ramFreeGB: 0,
                              gpu: "", vramGB: 0, vramFreeGB: 0, diskFreeGB: 0, os: "", modelsDir: "" })
    readonly property var hwTier: Catalog.tier(root.hardware)
    function scanHardware() {
        var modelsDir = root.backend === "ollama" ? (root.home + "/.ollama/models") : (root.home + "/.local/share/aequalyn/localllm/models")
        cr.run(["sh", root.hwScript, modelsDir], function (out) {
            var hw = { cpu: "unknown", cores: 0, threads: 0, ramGB: 0, ramFreeGB: 0, gpu: "", vramGB: 0, vramFreeGB: 0, diskFreeGB: 0, os: "", modelsDir: modelsDir }
            out.split("\n").forEach(function (line) {
                var eq = line.indexOf("="); if (eq < 0) return
                var k = line.slice(0, eq), v = line.slice(eq + 1).trim()
                if (k === "cpu_model") hw.cpu = v
                else if (k === "cores") hw.cores = parseInt(v, 10) || 0
                else if (k === "threads") hw.threads = parseInt(v, 10) || 0
                else if (k === "ram_gb") hw.ramGB = parseInt(v, 10) || 0
                else if (k === "ram_free_gb") hw.ramFreeGB = parseInt(v, 10) || 0
                else if (k === "gpu_name") hw.gpu = v
                else if (k === "vram_gb") hw.vramGB = parseInt(v, 10) || 0
                else if (k === "vram_free_gb") hw.vramFreeGB = parseInt(v, 10) || 0
                else if (k === "disk_free_gb") hw.diskFreeGB = parseInt(v, 10) || 0
                else if (k === "os") hw.os = v
                else if (k === "models_dir") hw.modelsDir = v
            })
            root.hardware = hw
        })
    }

    // ==================================================================
    //  MODELS (real: backend list + curated suggestions + fit)
    // ==================================================================
    property string quant: "Q4_K_M"
    readonly property real quantFactor: (Catalog.QUANTS.find(q => q.id === root.quant) || { sizeFactor: 1 }).sizeFactor
    property var models: []                 // downloaded, from backend
    property string loadedModel: ""         // currently loaded
    property string selectedModelId: "qwen3.5:4b"
    readonly property var selectedModel: root.findModel(root.selectedModelId) || Catalog.SUGGESTIONS.find(m => m.id === root.selectedModelId) || null
    readonly property var recommendations: Catalog.recommend(root.hardware, root.quantFactor, root.models.map(m => m.id))

    function findModel(id) { return root.models.find(m => m.id === id) || null }

    // download
    property bool downloading: false
    property real downloadPct: 0
    property string downloadLabel: ""
    property string downloadStatus: ""
    property var _pullXhr: null
    property var ggufUrl: ""

    function refreshModels() {
        if (root.backend === "opencode") {
            cr.run(["opencode", "api", "get", "/api/model"], function (out, code) {
                if (code === 0) {
                    root.models = BE.ocModels(out)
                    if (!root.models.some(m => m.id === root.selectedModelId) && root.models.length > 0) root.selectedModelId = root.models[0].id
                }
            }, 30)
            return
        }
        BE.listModels(root.backend, root.baseUrl, function (list, err) { if (!err) root.models = list })
        BE.listLoaded(root.backend, root.baseUrl, function (list) {
            if (list.length > 0 && !root.loadedModel) root.loadedModel = list[0].id
        })
    }

    function downloadModel() {
        if (root.downloading) return
        if (root.backend === "llamacpp") { root.downloadGGUF(); return }
        if (root.backend === "opencode") { root.serviceNote = "OpenCode models come from OpenCode config; select one above"; return }
        var m = root.selectedModel; if (!m) return
        root.downloading = true; root.downloadPct = 0; root.downloadLabel = m.name; root.downloadStatus = "pulling manifest"
        root._pullXhr = BE.pull(m.id, root.baseUrl, {
            onProgress: function (status, completed, total) {
                root.downloadStatus = status
                if (total > 0) root.downloadPct = Math.round(completed / total * 100)
            },
            onDone: function () { root.downloading = false; root.downloadPct = 100; root.refreshModels(); root.loadModel(m.id) },
            onError: function (e) { root.downloading = false; root.serviceNote = "download failed: " + e }
        })
    }
    function cancelDownload() { if (root._pullXhr) root._pullXhr.abort(); root.downloading = false }

    // llama.cpp: use a GGUF the user's own server already serves (no downloads here,
    // and this plugin never starts a server inside its wall)
    function downloadGGUF() {
        root.serviceNote = "Start your llama-server with that .gguf on this machine, press Refresh, then Load. This plugin does not download files or spawn servers."
    }

    // local .gguf scan for llama.cpp
    function scanGGUF() {
        var dir = root.home + "/models"
        var hwDir = root.hardware.modelsDir || (root.home + "/.local/share/aequalyn/localllm/models")
        // match *.gguf OR any file whose first 4 bytes are 'GGUF' (e.g. Ollama blobs); skip mmproj projectors
        var script =
            'scan() { d="$1"; [ -d "$d" ] || return; find "$d" \\( -type f -o -type l \\) 2>/dev/null | while IFS= read -r f; do ' +
            'case "$f" in *mmproj*|*projector*) continue;; esac; ' +
            'n=$(basename "$f"); case "$n" in *.gguf|*.GGUF) echo "$f"; continue;; esac; ' +
            'if [ "$(head -c4 "$f" 2>/dev/null)" = "GGUF" ]; then echo "$f"; fi; done; }; ' +
            '{ scan "$1"; scan "$2"; scan "$3"; } | sort -u | head -n 50'
        var ollamaBlobs = root.home + "/.ollama/models/blobs"
        cr.run(["sh", "-c", script, "sh", dir, hwDir, ollamaBlobs], function (out, code) {
            if (code !== 0) return   // never let a failed scan's stderr become "model names"
            var files = out.split("\n").filter(function (s) { return s.trim() !== "" })
            if (files.length > 0 && !root.ggufModel) root.ggufModel = files[0]
            if (root.backend === "llamacpp")
                root.models = files.map(function (f) { return { id: f, name: f.split("/").pop(), sizeGB: 0, kind: "chat", source: "gguf" } })
        })
    }

    function loadModel(id) {
        if (root.backend === "opencode") { root.ocSessionId = ""; root.loadedModel = id; root.persist(); return }
        if (root.backend === "ollama") {
            // STRICT: `loadedModel` is set ONLY when Ollama confirms it warmed (ok);
            // never set eagerly; cleared on !ok; nothing in refreshModels can clear it.
            BE.load("ollama", root.baseUrl, id, "30m", function (ok) {
                if (ok) { root.loadedModel = id; root.selectedModelId = id; root.persist() }
                else { if (root.loadedModel === id) root.loadedModel = ""; root.serviceNote = "could not load " + id; root.persist() }
                root.refreshModels()
            })
            return
        }
        // llama.cpp: the host's server serves the one model it was started with.
        // Load = ask for that model by the name the server itself reports.
        root.ggufModel = id
        BE.listModels("llamacpp", root.baseUrl, function (list, err) {
            if (!err && list.some(function (m) { return m.id === id })) {
                root.loadedModel = id; root.selectedModelId = id; root.persist(); root.serviceNote = ""
            } else {
                root.serviceNote = "your llama-server is not serving " + id + " — point its ExecStart -m at that GGUF (for a model Ollama downloaded, link its blob into ~/models and use that path), then Load again"
                root.refreshService()
            }
        })
    }
    function unloadModel() {
        var id = root.loadedModel; var backend = root.backend
        root.loadedModel = ""; root.persist()
        if (backend === "opencode") { root.ocInterrupt(); root.ocSessionId = ""; return }
        if (backend === "ollama" && id) { BE.unload("ollama", root.baseUrl, id, function () { root.refreshModels() }); return }
        if (backend === "llamacpp") { // forget the model here; the host server keeps serving it
            healthTimer.stop(); root._healthTries = 0
            root.serviceBusy = false; root.serviceNote = "forgotten here — your llama-server keeps running outside this plugin"
            root.refreshService()
        }
    }

    // ==================================================================
    //  WORKSPACE + FILE ACCESS (real, read-only, OpenCode-style)
    // ==================================================================
    property var workspace: []     // { path, name, type, size, files, granted }
    property string accessScope: "workspace"   // "workspace" | "ask" | "home" | "off"
    // EDITING: "off" (read-only) | "ask" (confirm every change; DEFAULT) | "allow" (inside granted)
    property string editMode: "ask"
    property var editLog: []       // { op, path, time }
    // OS / desktop actions: "off" | "ask" (DEFAULT) | "allow"
    property string actionMode: "ask"
    property string newsRegion: "auto"           // country code or "auto" (timezone/locale)
    property int numCtx: 8192                    // Ollama num_ctx (tool schemas + news need room)
    readonly property string webScript: Qt.resolvedUrl("helper/web.py").toString().replace("file://", "")
    property var pendingAction: null
    property bool showActionConfirm: false
    property var _actionConfirmCb: null
    property string helperOs: Qt.resolvedUrl("helper/system-actions.sh").toString().replace("file://", "")
    property bool think: false
    property int maxRounds: 8
    property bool showToolConfirm: false
    property var pendingTool: null
    property var _toolConfirmCb: null

    function addPath(path, type, name, size, files) {
        if (!path) return
        if (BE.isSensitive(path)) { root.serviceNote = "refused sensitive path: " + name; return }
        var blocked = root.wallBlocked(path, false)
        if (blocked) { root.serviceNote = "refused: " + blocked; return }
        if (root.workspace.some(w => w.path === path)) return
        root.workspace = root.workspace.concat([{ path: path, name: name || path.split("/").pop() || path,
            type: type || "file", size: size || "unknown", files: files != null ? files : null, granted: true }])
        root.persist()
    }
    function removePath(i) { var w = root.workspace.slice(); w.splice(i, 1); root.workspace = w; root.persist() }
    function toggleGrant(i) { var w = root.workspace.slice(); w[i] = Object.assign({}, w[i], { granted: !w[i].granted }); root.workspace = w; root.persist() }

    function addPathReal(path, type) {
        cr.statPath(path, function (st) {
            root.addPath(path, st.type || type, path.split("/").pop(), st.size, st.files)
            var w = root.workspace.find(function (x) { return x.path === path })
            if (w) root.attachToComposer(w)
        })
    }
    function expandHome(p) {
        var s = String(p || "").trim()
        if (s === "~") return root.home
        return s.indexOf("~/") === 0 ? root.home + s.slice(1) : s
    }
    property string newPath: ""      // Files page: path being typed (no portal dialogs behind the wall)

    // No file/folder dialogs: behind the wall there is no desktop portal, so paths
    // are typed (Files page) — the plugin can only be granted what its manifest declares.

    function confirmTool(ok) { root.showToolConfirm = false; if (root._toolConfirmCb) { let cb = root._toolConfirmCb; root._toolConfirmCb = null; cb(ok) } }

    // ==================================================================
    //  CHAT (real streaming + read-only agent loop)
    // ==================================================================
    property var messages: []
    // ---- persistent chat sessions (survive shell restart) ----
    property var chats: []         // { id, title, messages:[], created, updated }
    property string currentChatId: ""
    property bool _restoringChats: false

    function persistChats() { chatStore.set("chats", root.chats); chatStore.set("currentChatId", root.currentChatId) }
    function curChat() { return root.chats.find(c => c.id === root.currentChatId) || null }
    function titleFor(c, msgs) {
        if (c && c.title && c.title !== "New chat") return c.title
        var first = (msgs || []).find(m => m.role === "user" && (m.text || "").trim() !== "")
        return first ? first.text.trim().slice(0, 48) : "New chat"
    }
    function restoreChats() {
        root._restoringChats = true
        var arr = Array.isArray(chatStore.values.chats) ? chatStore.values.chats : []
        root.chats = arr.map(c => Object.assign({ id: "", title: "New chat", messages: [], created: 0, updated: 0 }, c))
        root.currentChatId = chatStore.values.currentChatId || ""
        var cur = root.curChat()
        root.messages = cur && Array.isArray(cur.messages) ? cur.messages.slice() : []
        root.ocSessionId = cur && cur.ocSessionId ? cur.ocSessionId : ""
        root._restoringChats = false
        if (!cur && root.chats.length === 0) root.newChat(true)
    }
    function ensureCurrentChat() {
        if (root.currentChatId === "" || root.curChat() === null) {
            var id = "c" + Date.now() + Math.floor(Math.random() * 100000)
            root.chats = root.chats.concat([{ id: id, title: "New chat", messages: [], created: Date.now(), updated: Date.now() }])
            root.currentChatId = id
        }
    }
    function syncChat() {
        if (root._restoringChats) return
        root.ensureCurrentChat()
        var idx = -1
        for (var i = 0; i < root.chats.length; i++) if (root.chats[i].id === root.currentChatId) { idx = i; break }
        if (idx < 0) return
        var cs = root.chats.slice()
        var c = Object.assign({}, cs[idx])
        c.messages = root.messages.slice(); c.updated = Date.now(); c.title = root.titleFor(c, root.messages)
        c.ocSessionId = root.ocSessionId
        cs[idx] = c; root.chats = cs; root.persistChats()
    }
    function newChat(silent) {
        var id = "c" + Date.now() + Math.floor(Math.random() * 100000)
        root.chats = root.chats.concat([{ id: id, title: "New chat", messages: [], created: Date.now(), updated: Date.now() }])
        root.currentChatId = id
        root._restoringChats = true; root.messages = []; root.composerAttachments = []; root.ocSessionId = ""; root._restoringChats = false
        root.liveThinking = ""; root.thinkingEvents = []
        root.persistChats()
    }
    function switchChat(id) {
        var c = root.chats.find(x => x.id === id); if (!c) return
        root.currentChatId = id
        root._restoringChats = true; root.messages = Array.isArray(c.messages) ? c.messages.slice() : []; root.ocSessionId = c.ocSessionId || ""; root._restoringChats = false
        root.persistChats(); root.scrollEnd()
    }
    function deleteChat(id) {
        var wasCurrent = root.currentChatId === id
        root.chats = root.chats.filter(c => c.id !== id)
        if (wasCurrent) {
            if (root.chats.length > 0) root.switchChat(root.chats[root.chats.length - 1].id)
            else { root.currentChatId = ""; root._restoringChats = true; root.messages = []; root._restoringChats = false; root.newChat(true) }
        }
        root.persistChats()
    }
    function clearChat() { root.messages = []; root.composerAttachments = []; root.syncChat() }

    // ---- copy from the GUI (wl-copy through KitHost) ----
    function copyText(s) {
        var t = String(s == null ? "" : s)
        if (t === "") return
        KitHost.copy(t)
    }
    function messageAsText(m) {
        if (!m) return ""
        var head = m.role === "user" ? "You" : "Assistant" + ((m.model || "") ? " (" + m.model + ")" : "")
        var atts = (m.attachments || []).map(function (a) { return (a.type === "folder" ? "[folder] " : "[file] ") + a.path })
        return head + (m.time ? "  " + m.time : "") + "\n" + (m.text || "") + (atts.length ? "\n\n" + atts.join("\n") : "")
    }
    function copyMessage(m) { root.copyText(root.messageAsText(m)) }
    function copyAllChat() {
        root.copyText(root.messages.map(function (m) { return root.messageAsText(m) }).join("\n\n---\n\n"))
    }
    function questionAsText() {
        var p = root.ocPending; if (!p) return ""
        if (p.kind === "permission") return "Agent asked permission:\n" + p.action + " · " + p.resources + (p.message ? "\n" + p.message : "")
        var lines = ["Agent question: " + p.title]
        p.fields.forEach(function (f) {
            lines.push("- " + f.title + (f.description ? ": " + f.description : ""))
            var v = root.ocFieldValue(f.key)
            lines.push("  answer: " + (v !== "" ? v : "(not answered yet)"))
        })
        return lines.join("\n")
    }
    property var composerAttachments: []
    property string composerText: ""
    property bool streaming: false
    property string streamingText: ""
    property string streamingThinking: ""
    property string lastStat: ""
    property var toolTrace: []   // recent tool calls + short result
    // thinking/agent process, shown in the strip between the chat and the composer
    property var thinkingEvents: []        // { kind, text, t }
    property string liveThinking: ""
    property bool thinkingPaneOpen: true
    readonly property string thinkingSummary: root.streaming
        ? (root.streamingThinking !== "" ? "thinking…" : "working…") : (root.thinkingEvents.length + " steps")

    function logThought(kind, text) {
        var t = String(text || "").trim(); if (t === "") return
        var ev = { kind: kind, text: t.slice(0, 6000), t: nowString() }
        root.thinkingEvents = root.thinkingEvents.concat([ev]).slice(-250)
    }
    function thoughtText() {
        var out = []
        root.thinkingEvents.forEach(function (e) { out.push("[" + e.t + "] " + e.kind.toUpperCase() + "  " + e.text) })
        if (root.liveThinking.trim() !== "") out.push("[now] STREAM  " + root.liveThinking)
        if (root.streamingThinking.trim() !== "") out.push("[now] THINK  " + root.streamingThinking.slice(-1200))
        return out.length > 0 ? out.join("\n")
            : "The agent's reasoning, tool calls and their results appear here as it works."
    }
    property var _chatXhr: null
    property var _typeTimer: null
    property var chatListRef: null
    // OpenCode backend: one OpenCode session per chat, polled via `opencode api`
    property string ocSessionId: ""
    property int _ocTicks: 0
    property int _ocToolCount: 0
    property string _ocAfterId: ""        // last message id before this prompt
    property var ocPending: null          // OpenCode question / permission awaiting the user
    property var ocAnswers: ({})           // all fields of the current OpenCode form
    Timer { id: ocTimer; interval: 1000; repeat: true; onTriggered: root.ocPoll() }

    function attachToComposer(w) { if (!w) return; if (root.composerAttachments.some(a => a.path === w.path)) return; root.composerAttachments = root.composerAttachments.concat([w]) }
    function detachFromComposer(i) { var c = root.composerAttachments.slice(); c.splice(i, 1); root.composerAttachments = c }

    function send() {
        var text = (root.composerText || "").trim()
        if (text === "" && root.composerAttachments.length === 0) return
        if (root.streaming) return
        if (!root.serviceRunning) { root.serviceNote = "start the service first"; return }
        // auto-pick + warm a model if none explicitly loaded (real inference loads on demand)
        if (root.loadedModel === "") {
            var pick = root.selectedModelId
            if (root.backend === "llamacpp") pick = "local"
            else if (root.models.length > 0 && !root.models.some(m => m.id === pick)) pick = root.models[0].id
            if (pick === "" && root.models.length > 0) pick = root.models[0].id
            root.loadedModel = pick; root.persist()
            if (root.backend === "ollama" && pick !== "") BE.load("ollama", root.baseUrl, pick, "30m", function () {})
        }
        if (root.loadedModel === "") { root.serviceNote = "download + load a model first"; root.streaming = false; return }

        var attachments = root.composerAttachments.slice()
        root.messages = root.messages.concat([{ role: "user", text: text, time: nowString(), attachments: attachments }])
        root.composerAttachments = []; root.composerText = ""
        root.streaming = true; root.streamingText = ""; root.streamingThinking = ""; root.lastStat = ""
        scrollEnd()

        // real read-only reading of explicitly attached files/folders
        readAttachments(attachments, function (ctxText) {
            root.beginAssistant(text, ctxText, attachments)
        })
    }

    function readAttachments(atts, done) {
        var parts = [], i = 0
        function next() {
            if (i >= atts.length) { done(parts.join("\n")); return }
            var a = atts[i++]
            if (BE.isSensitive(a.path)) { parts.push("[skipped sensitive: " + a.path + "]"); next(); return }
            if (!BE.isPathAllowed(a.path, root.accessScope, root.workspace, root.home, true)) { parts.push("[not granted: " + a.path + "]"); next(); return }
            cr.readPath(a.path, function (t) { parts.push(t); next() })
        }
        next()
    }

    function beginAssistant(userText, ctxText, attachments) {
        root.liveThinking = ""; root.thinkingEvents = []
        root.logThought("user", userText)
        var history = []
        for (let i = 0; i < root.messages.length - 1; i++)
            history.push({ role: root.messages[i].role, content: root.messages[i].text })
        var userContent = userText
        if (ctxText && ctxText.trim() !== "") userContent += "\n\n[Attached context]\n" + ctxText
        history.push({ role: "user", content: userContent })

        var sys = BE.contextNote(root.accessScope, attachments.length + (root.accessScope !== "off" ? root.workspace.filter(w => w.granted).length : 0), root.editMode)
        if (root.accessScope !== "off") sys += root.editMode === "off" ? "\nRead-only tools are available; never claim to modify files." : "\nRead tools are available."
        if (root.accessScope !== "off") {
            let granted = root.workspace.filter(w => w.granted)
            if (granted.length > 0) sys += "\nGranted paths:\n" + granted.map(w => "- " + w.path + " (" + w.type + ")").join("\n")
            if (root.accessScope === "home") sys += "\nYou may read anywhere under " + root.home + " (read-only); sensitive paths are refused."
        }
        if (root.actionMode !== "off") sys += "\n" + BE.OS_NOTE
        root._systemPrompt = sys

        if (root.backend === "opencode") { root.ocTurn(userContent); return }
        // tool-calling loop when file tools OR OS tools are available
        var toolsOn = root.accessScope !== "off" || root.actionMode !== "off"
        if (toolsOn) root.agentRound(history, 0, sys)
        else root.streamFinal(history, sys)
    }
    property string _systemPrompt: ""

    // ----- read-only agent loop (OpenCode-style) -----
    function agentRound(msgs, round, sys) {
        var tools = root.accessScope !== "off" ? BE.TOOLS.slice() : []
        if (root.accessScope !== "off" && root.editMode !== "off") tools = tools.concat(BE.TOOLS_EDIT)
        if (root.actionMode !== "off") tools = tools.concat(BE.TOOLS_OS_READ, BE.TOOLS_OS_ACTION)
        root.logThought("round", "step " + (round + 1) + " · " + tools.length + " tools available")
        BE.chatOnce(root.backend, root.baseUrl, root.loadedModel, msgs, tools,
                    { system: sys, think: root.think, numCtx: root.numCtx }, function (resp) {
            if (resp.error) { root.logThought("error", resp.error); root.finishError(resp.error); return }
            if (resp.thinking) root.logThought("thought", resp.thinking)
            if (resp.toolCalls.length === 0 || round >= root.maxRounds) {
                if (resp.content && resp.content.trim() !== "") root.typeOut(resp.content)
                else root.streamFinal(msgs, sys)   // empty -> try streaming once
                return
            }
            var assistantMsg = { role: "assistant", content: resp.content || "",
                                 tool_calls: resp.toolCalls.map(function (t) {
                                     return { id: t.id, type: "function", function: { name: t.name, arguments: t.arguments } }
                                 }) }
            var next = msgs.concat([assistantMsg])
            root.executeTools(resp.toolCalls, next, 0, function (doneMsgs) { root.agentRound(doneMsgs, round + 1, sys) })
        })
    }

    function executeTools(calls, msgs, i, done) {
        if (i >= calls.length) { done(msgs); return }
        root.executeOneTool(calls[i], function (resultText) {
            root.toolTrace = root.toolTrace.concat([{ name: calls[i].name, result: String(resultText || "").slice(0, 300) }])
            root.logThought("tool", calls[i].name + " → " + String(resultText || "").slice(0, 400).replace(/\n/g, " "))
            var toolMsg = { role: "tool", content: resultText, tool_name: calls[i].name, tool_call_id: calls[i].id }
            root.executeTools(calls, msgs.concat([toolMsg]), i + 1, done)
        })
    }

    readonly property var editTools: ({ write_file: true, edit_file: true, create_directory: true })
    readonly property var osReadTools: ({
        list_webapps: true, list_applications: true, list_plugins: true, list_wallpapers: true,
        list_themes: true, system_report: true, cpu_usage: true, memory_usage: true, disk_usage: true,
        list_windows: true, web_search: true, read_website: true,
        local_news: true, news_sources: true, git_status: true
    })
    readonly property var osActionTools: ({
        open_website: true, open_webapp: true, open_application: true,
        set_plugin: true, set_wallpaper: true, set_theme: true, git_clone: true
    })

    function executeOneTool(tc, done) {
        var args = tc.arguments || {}
        var path = args.path || ""
        var scope = root.accessScope
        if (BE.isSensitive(path)) { done(root.toolResult("error: sensitive path refused")); return }

        // ---------------- OS / DESKTOP tools ----------------
        // actionMode gates only these; the file tools below are governed by
        // accessScope/editMode, so file access still works with OS tools off.
        if (root.osReadTools[tc.name]) {
            if (root.actionMode === "off") { done(root.toolResult("error: OS tools are off")); return }
            root.runOsTool(tc, done); return
        }
        if (root.osActionTools[tc.name]) {
            if (root.actionMode === "off") { done(root.toolResult("error: OS tools are off")); return }
            var desc = root.actionDescription(tc)
            var detail = root.actionDetail(tc)
            function doAction() { root.runOsAction(tc, done) }
            if (root.actionMode === "ask") {
                root.pendingAction = { name: tc.name, desc: desc, detail: detail }
                root.showActionConfirm = true
                root._actionConfirmCb = function (ok) { root.showActionConfirm = false; if (ok) doAction(); else done(root.toolResult("error: user denied the action")) }
                return
            }
            doAction(); return
        }

        // ---------------- WRITE / EDIT tools ----------------
        if (root.editTools[tc.name]) {
            if (root.editMode === "off") { done(root.toolResult("error: editing is off (read-only mode)")); return }
            if (scope === "off") { done(root.toolResult("error: file access is off")); return }
            var wok = BE.isWriteAllowed(path, root.editMode, scope, root.workspace)
            if (!wok) { done(root.toolResult("error: write not allowed for " + path + " (must be inside a granted folder; sensitive/.git refused)")); return }

            function applyEdit() { root.runEditTool(tc, path, done) }

            // compute preview for the confirmation
            if (root.editMode === "ask") {
                root.makeEditPreview(tc, path, function (prev) {
                    root.pendingTool = { name: tc.name, path: path, write: true, op: prev.op, old: prev.old, new: prev.new, exists: prev.exists }
                    root.showToolConfirm = true
                    root._toolConfirmCb = function (ok) { if (ok) applyEdit(); else done(root.toolResult("error: user denied the edit")) }
                })
                return
            }
            applyEdit(); return
        }

        // ---------------- READ tools ----------------
        function proceed() { root.runTool(tc, path, done) }

        var allowed = BE.isPathAllowed(path, scope, root.workspace, root.home, false)
        if (allowed) { proceed(); return }
        if (scope === "ask") {
            root.pendingTool = { name: tc.name, path: path, write: false }
            root.showToolConfirm = true
            root._toolConfirmCb = function (ok) { if (ok) proceed(); else done(root.toolResult("error: user denied access")) }
            return
        }
        done(root.toolResult("error: access not granted for " + path + "; ask the user to add it to the workspace"))
    }

    // ---- real read-only-safe editing ----
    function makeEditPreview(tc, path, cb) {
        if (tc.name === "write_file") {
            cr.run(["sh", "-c", '[ -f "$1" ] && echo yes || echo no', "sh", path], function (out) {
                cb({ op: "write_file", old: "", new: String((tc.arguments || {}).content || "").slice(0, 4000), exists: out.trim() === "yes" })
            }); return
        }
        if (tc.name === "edit_file") {
            cb({ op: "edit_file", old: String((tc.arguments || {}).old_string || ""), new: String((tc.arguments || {}).new_string || ""), exists: true }); return
        }
        cb({ op: tc.name, old: "", new: "", exists: false })
    }

    function runEditTool(tc, path, done) {
        var args = tc.arguments || {}
        var scope = root.accessScope
        // re-check at apply time (TOCTOU): still allowed + not sensitive
        if (BE.isSensitive(path) || !BE.isWriteAllowed(path, root.editMode, scope, root.workspace)) { done(root.toolResult("error: write not allowed")); return }

        if (tc.name === "create_directory") {
            cr.run(["mkdir", "-p", path], function (out, code) { root.logEdit("create_directory", path); done(root.toolResult(code === 0 ? "ok created directory " + path : "error: mkdir failed")) }); return
        }
        if (tc.name === "write_file") {
            var content = String(args.content != null ? args.content : "")
            cr.writeFile(path, content, function (ok, out) { if (ok) { root.logEdit("write_file", path); done(root.toolResult("ok wrote " + path + " (backup .localllm-bak; " + content.length + " bytes)")) } else done(root.toolResult("error: write failed " + out)) }); return
        }
        if (tc.name === "edit_file") {
            var oldS = String(args.old_string != null ? args.old_string : "")
            var newS = String(args.new_string != null ? args.new_string : "")
            if (oldS === "") { done(root.toolResult("error: old_string is empty")); return }
            // read RAW file, require exactly one match, replace, write
            cr.run(["sh", "-c", 'cat -- "$1"', "sh", path], function (raw, code) {
                if (code !== 0) { done(root.toolResult("error: cannot read " + path)); return }
                var occurrences = raw.split(oldS).length - 1
                if (occurrences === 0) { done(root.toolResult("error: old_string not found in " + path)); return }
                if (occurrences > 1) { done(root.toolResult("error: old_string matches " + occurrences + " times; provide more context")); return }
                var updated = raw.replace(oldS, newS)
                cr.writeFile(path, updated, function (ok, out) {
                    if (ok) { root.logEdit("edit_file", path); done(root.toolResult("ok edited " + path + " (backup .localllm-bak)")) }
                    else done(root.toolResult("error: write failed " + out))
                })
            }); return
        }
        done(root.toolResult("error: unknown edit tool"))
    }
    function logEdit(op, path) { root.editLog = root.editLog.concat([{ op: op, path: path, time: Date.now() }]); root.scrollEnd() }

    // ---- OS / Aequalyn integration (read-only queries + validated actions) ----
    function actionDescription(tc) {
        return ({
            open_website: "Open website in your browser",
            open_webapp: "Launch Aequalyn web app",
            open_application: "Launch application",
            set_plugin: "Enable/disable a shell plugin",
            set_wallpaper: "Change wallpaper",
            set_theme: "Change theme", git_clone: "Clone a git repository"
        })[tc.name] || "Perform action: " + tc.name
    }
    function actionDetail(tc) {
        var a = tc.arguments || {}
        switch (tc.name) {
        case "open_website": return String(a.url || "")
        case "open_webapp": return "aequalyn-webapp launch " + String(a.name || "")
        case "open_application": return "gtk-launch " + String(a.name || "")
        case "set_plugin": return String(a.id || "") + " -> " + (a.enabled === true ? "enabled" : "disabled")
        case "set_wallpaper": return "aequalyn-wallpaper set " + String(a.path || "")
        case "set_theme": return "aequalyn-themes set " + String(a.id || "")
        case "git_clone": return "git clone " + String(a.url || "") + " → " + String(a.dest || "~/Projects/<repo>")
        default: return tc.name
        }
    }
    function osText(s) { return String(s || "").slice(0, 30000) }

    function runOsTool(tc, done) {
        var mode = ({
            system_report: "report", cpu_usage: "cpu", memory_usage: "memory",
            disk_usage: "disk", list_applications: "applications"
        })[tc.name] || ""
        if (mode !== "") { cr.run(["sh", root.helperOs, mode], function (out) { done(root.toolResult(osText(out))) }, 30); return }

        switch (tc.name) {
        case "list_windows":
            cr.run(["hyprctl", "clients"], function (out) {
                var lines = String(out || "").split("\n").filter(l => /class:|title:/i.test(l))
                done(root.toolResult(osText(lines.slice(0, 120).join("\n"))))
            }, 10); break
        case "list_webapps":
            cr.run(["aequalyn-webapp", "list", "--json"], function (out) { done(root.toolResult(osText(out))) }, 20); break
        case "list_wallpapers":
            cr.run(["aequalyn-wallpaper", "status"], function (st) {
                cr.run(["aequalyn-wallpaper", "list", "--json"], function (lst) {
                    done(root.toolResult(osText("status:\n" + st + "\navailable:\n" + lst)))
                }, 20)
            }, 20); break
        case "list_themes":
            cr.run(["aequalyn-themes", "current"], function (cur) {
                cr.run(["aequalyn-themes", "list", "--json"], function (lst) {
                    done(root.toolResult(osText("active: " + cur.trim() + "\ninstalled:\n" + lst)))
                }, 20)
            }, 20); break
        case "list_plugins": {
            var ids = Registry.list.map(p => p.id + ": " + p.label)
            cr.run(["aequalyn-settings", "get", ".plugins", "[]"], function (out) {
                var on = []; try { on = JSON.parse(out) || [] } catch (e) { on = [] }
                done(root.toolResult(osText("enabled: " + on.join(", ") + "\navailable:\n" + ids.join("\n"))))
            }, 10); break
        }
        case "web_search":
            cr.run(["python3", root.webScript, "search", String((tc.arguments || {}).query || "")],
                   function (out) { done(root.toolResult(osText(out))) }, 40); break
        case "read_website": {
            var u = String((tc.arguments || {}).url || "").trim()
            if (!BE.safeHttpUrl(u)) { done(root.toolResult("error: only http(s) URLs")); return }
            cr.run(["python3", root.webScript, "fetch", u], function (out) { done(root.toolResult(osText(out))) }, 40); break
        }
        case "local_news": {
            var region = String((tc.arguments || {}).region || root.newsRegion || "auto")
            cr.run(["python3", root.webScript, "news", region, "4"], function (out) { done(root.toolResult(osText(out))) }, 60); break
        }
        case "news_sources":
            cr.run(["python3", root.webScript, "sources", root.newsRegion || "auto"],
                   function (out) { done(root.toolResult(osText(out))) }, 20); break
        case "git_status":
            cr.run(["git", "-C", String((tc.arguments || {}).path || ""), "status", "--short"],
                   function (out, code) { done(root.toolResult(code === 0 ? (out || "(clean)") : "error: not a git repo")) }, 20); break
        default: done(root.toolResult("error: unknown OS tool " + tc.name))
        }
    }

    function runOsAction(tc, done) {
        var a = tc.arguments || {}
        // Behind the wall a launched app would run in this plugin's empty home and
        // private session, and Aequalyn's own folders are read-only here: only
        // git_clone (network + a declared write folder) still makes sense.
        if (root.sandboxed && tc.name !== "git_clone") {
            done(root.toolResult("error: " + tc.name + " is unavailable behind this plugin's wall (it cannot launch apps or change desktop settings from here); git_clone still works"))
            return
        }
        switch (tc.name) {
        case "open_website": {
            var url = String(a.url || "").trim()
            if (!BE.safeHttpUrl(url)) { done(root.toolResult("error: only http(s) URLs may be opened; refused " + url)); return }
            // detached: GUI launches must NOT be owned/killed by a Quickshell Process
            Quickshell.execDetached(["xdg-open", url])
            done(root.toolResult("requested opening " + url + " in the default browser (detached)")); return
        }
        case "open_webapp": {
            var n = String(a.name || "").trim()
            if (n === "") { done(root.toolResult("error: no web app name")); return }
            Quickshell.execDetached(["aequalyn-webapp", "launch", n])
            done(root.toolResult("requested launch of web app " + n + " (detached)")); return
        }
        case "open_application": {
            var app = String(a.name || "").trim()
            if (app === "") { done(root.toolResult("error: no application")); return }
            // validate against installed .desktop ids/names first (no arbitrary exec)
            cr.run(["sh", root.helperOs, "applications"], function (list) {
                var match = list.split("\n").map(l => l.split("\t")).filter(x => x.length >= 2 &&
                    (x[0] === app || x[1] === app || x[0] === app + ".desktop" || x[1].toLowerCase() === app.toLowerCase()))
                if (match.length === 0) { done(root.toolResult("error: application not found: " + app)); return }
                var id = match[0][0]
                // Quickshell.execDetached = the shell's own way to launch apps;
                // a Process child would be torn down with the plugin/process.
                Quickshell.execDetached(["gtk-launch", id])
                done(root.toolResult("requested launch of " + id + " (detached). If no window appears, the app itself failed to start."))
            }, 20); return
        }
        case "set_plugin": {
            var id = String(a.id || "").trim()
            var known = Registry.list.some(p => p.id === id)
            if (!known) { done(root.toolResult("error: unknown plugin " + id)); return }
            cr.run(["aequalyn-settings", "get", ".plugins", "[]"], function (out) {
                var arr = []; try { arr = JSON.parse(out) || [] } catch (e) { arr = [] }
                var want = a.enabled === true
                var has = arr.indexOf(id) >= 0
                if (want && !has) arr.push(id)
                if (!want && has) arr = arr.filter(x => x !== id)
                cr.run(["aequalyn-settings", "set", ".plugins", JSON.stringify(arr)], function (o2, c2) {
                    done(root.toolResult(c2 === 0 ? "ok " + id + (want ? " enabled" : " disabled") + " (shell live-reloads)" : "error: " + osText(o2)))
                }, 20)
            }, 10); return
        }
        case "set_wallpaper": {
            var p = String(a.path || "").trim()
            if (!/\.(png|jpe?g|webp|avif|gif)$/i.test(p)) { done(root.toolResult("error: not an image path")); return }
            cr.run(["sh", "-c", '[ -f "$1" ] && echo yes || echo no', "sh", p], function (chk) {
                if (chk.trim() !== "yes") { done(root.toolResult("error: wallpaper file not found")); return }
                cr.run(["aequalyn-wallpaper", "set", p], function (out, code) {
                    done(root.toolResult(code === 0 ? "ok wallpaper set to " + p : "error: " + osText(out)))
                }, 30)
            }, 10); return
        }
        case "set_theme": {
            var tid = String(a.id || "").trim()
            if (tid === "") { done(root.toolResult("error: no theme id")); return }
            cr.run(["aequalyn-themes", "list", "--json"], function (out) {
                var okId = false
                try { var arr = JSON.parse(out) || []; okId = arr.some(t => (t.id || t.name) === tid) } catch (e) { okId = out.indexOf(tid) >= 0 }
                if (!okId) { done(root.toolResult("error: theme not found: " + tid)); return }
                cr.run(["aequalyn-themes", "set", tid], function (o2, c2) {
                    done(root.toolResult(c2 === 0 ? "ok theme set to " + tid : "error: " + osText(o2)))
                }, 30)
            }, 20); return
        }
        case "git_clone": {
            var url = String(a.url || "").trim()
            if (!BE.safeGitUrl(url)) { done(root.toolResult("error: only https: git URLs are allowed")); return }
            var repo = url.replace(/\.git\/?$/i, "").split("/").pop()
            var dest = String(a.dest || "").trim()
            if (dest === "") dest = root.home + "/Projects/" + repo
            if (!BE.pathUnder(dest, root.home) && !BE.isPathAllowed(dest, root.accessScope, root.workspace, root.home, false)) {
                done(root.toolResult("error: destination must be inside home or a granted folder")); return
            }
            cr.run(["sh", "-c", '[ -e "$1" ] && echo yes || echo no', "sh", dest], function (chk) {
                if (chk.trim() === "yes") { done(root.toolResult("error: destination already exists: " + dest)); return }
                cr.run(["git", "clone", url, dest], function (out, code) {
                    done(root.toolResult(code === 0 ? "ok cloned " + url + " → " + dest : "error: " + osText(out)))
                }, 300)
            }, 10); return
        }
        default: done(root.toolResult("error: unknown OS action " + tc.name))
        }
    }

    function runTool(tc, path, done) {
        switch (tc.name) {
        case "read_file":
            if (BE.isSensitive(path)) { done(root.toolResult("error: sensitive path refused")); return }
            cr.run(["sh", root.ctxScript, path, "32768", "1"], function (out) { done(root.toolResult(out)) }, 20); break
        case "read_directory":
            cr.readPath(path, function (t) { done(root.toolResult(t)) }); break
        case "list_directory":
            cr.run(["sh", "-c", 'ls -la -- "$1" 2>/dev/null || echo error', "sh", path], function (out) { done(root.toolResult(out)) }); break
        case "search_files":
            cr.run(["sh", "-c", 'find "$1" -iname "$2" -not -path "*/.git/*" 2>/dev/null | head -n 100', "sh", path, (tc.arguments.pattern || "*")],
                   function (out) { done(root.toolResult(out)) }); break
        default: done(root.toolResult("error: unknown tool " + tc.name))
        }
    }
    function toolResult(s) {
        var v = String(s == null ? "" : s)
        if (v === "") return "(empty)"
        return v.length > 6000 ? v.slice(0, 6000) + "\n… [truncated to 6000 chars to fit the context window]" : v
    }

    // ----- OpenCode backend: its own agent loop, via `opencode api` (auth-aware) -----
    function ocModelRef() {
        var m = root.selectedModel
        if (m && m.source === "opencode" && m.providerID && m.modelID) return { providerID: m.providerID, id: m.modelID }
        var parts = String(root.selectedModelId).split("/")
        if (parts.length === 2) return { providerID: parts[0], id: parts[1] }
        return { providerID: "opencode", id: String(root.selectedModelId) }
    }
    function ocTurn(text) {
        root.streaming = true; root.streamingText = ""; root.streamingThinking = ""
        root._ocTicks = 0; root._ocToolCount = 0; root.ocPending = null
        function afterSession(sid) {
            root.ocSessionId = sid
            // baseline: ignore every older assistant message (incl. any greeting)
            cr.run(["opencode", "api", "get", "/api/session/" + sid + "/message?limit=200"], function (mout) {
                root._ocAfterId = BE.ocLastMessageId(mout)
                cr.run(["opencode", "api", "post", "/api/session/" + sid + "/prompt", "--data",
                        JSON.stringify({ text: text })], function (out, code) {
                    if (code !== 0) { root.finishError("OpenCode prompt failed: " + String(out || "").slice(0, 300)); return }
                    root.logThought("round", "OpenCode session " + sid + " · " + root.selectedModelId)
                    ocTimer.start()
                }, 60)
            }, 30)
        }
        if (root.ocSessionId !== "") { afterSession(root.ocSessionId); return }
        cr.run(["opencode", "api", "post", "/api/session", "--data",
                JSON.stringify({ model: root.ocModelRef(), title: root.titleFor(root.curChat(), root.messages) })],
               function (out, code) {
                   var sid = BE.ocSessionId(out)
                   if (code !== 0 || sid === "") { root.finishError("OpenCode session failed: " + String(out || "").slice(0, 300)); return }
                   afterSession(sid)
               }, 60)
    }
    function ocCheckQuestions() {
        if (root.ocSessionId === "" || root._ocFormBusy) return
        root._ocFormBusy = true
        cr.run(["opencode", "api", "get", "/api/session/" + root.ocSessionId + "/form"], function (out, code) {
            if (code !== 0) { root._ocFormBusy = false; return }
            var fs = BE.ocForms(out)
            if (fs.length > 0) {
                var f = fs[0]
                if (!root.ocPending || root.ocPending.kind !== "form" || root.ocPending.id !== f.id) {
                    root.ocPending = Object.assign({ kind: "form" }, f)
                    var a = {}
                    f.fields.forEach(function (x) { if (x.default !== "") a[x.key] = x.default })
                    root.ocAnswers = a
                    root.logThought("question", f.title)
                }
                root._ocFormBusy = false
                return
            }
            if (root.ocPending && root.ocPending.kind === "form") root.ocPending = null
            cr.run(["opencode", "api", "get", "/api/session/" + root.ocSessionId + "/permission"], function (po, pc) {
                root._ocFormBusy = false
                if (pc !== 0) return
                var ps = BE.ocPermissions(po)
                if (ps.length > 0) {
                    var q = ps[0]
                    if (!root.ocPending || root.ocPending.kind !== "permission" || root.ocPending.id !== q.id) {
                        root.ocPending = Object.assign({ kind: "permission" }, q)
                        root.logThought("question", q.action + ": " + q.resources)
                    }
                } else if (root.ocPending && root.ocPending.kind === "permission") root.ocPending = null
            }, 10)
        }, 10)
    }
    function ocFieldValue(key) { return root.ocAnswers[key] != null ? String(root.ocAnswers[key]) : "" }
    function setOcAnswer(key, value) {
        var a = Object.assign({}, root.ocAnswers); a[key] = value; root.ocAnswers = a
    }
    function ocSubmitForm() {
        var p = root.ocPending; if (!p || p.kind !== "form") return
        // send ALL fields; empty ones as "" so OpenCode can validate them
        var ans = Object.assign({}, root.ocAnswers)
        p.fields.forEach(function (f) { if (ans[f.key] == null) ans[f.key] = "" })
        var summary = p.fields.map(function (f) { return f.key + " = " + ans[f.key] }).join(", ")
        cr.run(["opencode", "api", "post", "/api/session/" + root.ocSessionId + "/form/" + p.id + "/reply",
                "--data", JSON.stringify({ answer: ans })], function (out, code) {
            root.logThought("answer", summary)
            root.ocPending = null; root.ocAnswers = {}
        }, 30)
    }

    function ocAnswer(key, value) {
        var p = root.ocPending; if (!p) return
        var path = p.kind === "form"
            ? "/api/session/" + root.ocSessionId + "/form/" + p.id + "/reply"
            : "/api/session/" + root.ocSessionId + "/permission/" + p.id + "/reply"
        var body = p.kind === "form" ? { answer: ({}) } : { decision: value }
        if (p.kind === "form") body.answer[key] = value
        cr.run(["opencode", "api", "post", path, "--data", JSON.stringify(body)], function (out, code) {
            root.logThought("answer", key + ": " + value)
            root.ocPending = null; root.ocAnswers = {}
        }, 30)
    }
    function ocPoll() {
        if (root.ocSessionId === "") { ocTimer.stop(); return }
        if (root._ocPollBusy) return   // one CLI call at a time (see _healthBusy)
        root._ocPollBusy = true
        root.ocCheckQuestions()
        cr.run(["opencode", "api", "get", "/api/session/" + root.ocSessionId + "/message?limit=200"], function (out, code) {
            root._ocPollBusy = false
            if (code !== 0) { ocTimer.stop(); root.finishError("OpenCode read failed: " + String(out || "").slice(0, 200)); return }
            var r = BE.ocMessages(out, root._ocAfterId)
            if (r.text) root.streamingText = r.text
            if (r.thinking) { root.streamingThinking = r.thinking; root.liveThinking = r.thinking }
            if (r.tools.length > root._ocToolCount) {
                for (var i = root._ocToolCount; i < r.tools.length; i++) root.logThought("tool", "OpenCode " + r.tools[i].name)
                root._ocToolCount = r.tools.length
            }
            if ((r.done && r.text.trim() !== "") || ++root._ocTicks > 300) {
                ocTimer.stop(); root.commitAssistant(r.text || root.streamingText)
            }
        }, 30)
    }
    function ocInterrupt() {
        if (root.ocSessionId === "") return
        cr.run(["opencode", "api", "post", "/api/session/" + root.ocSessionId + "/interrupt"], function () {}, 15)
    }

    // ----- streaming final (no tools) -----
    function streamFinal(msgs, sys) {
        root._chatXhr = BE.chatStream(root.backend, root.baseUrl, root.loadedModel, msgs,
            { system: sys, think: root.think, temperature: 0.7, numCtx: root.numCtx }, {
                onToken: function (t) { root.streamingText += t; root.scrollEnd() },
                onThinking: function (t) { root.streamingThinking += t; root.liveThinking += t },
                onStat: function (s) { root.lastStat = statString(s) },
                onDone: function (full) { root.commitAssistant(root.streamingText !== "" ? root.streamingText : full) },
                onError: function (e) { root.finishError(e) }
            })
    }

    // ----- type-out for agent-mode answers (already complete) -----
    Timer { id: typeTimer; interval: 12; repeat: true
        onTriggered: {
            if (root._typeRest.length === 0) { typeTimer.stop(); root.commitAssistant(root.streamingText); return }
            root.streamingText += root._typeRest.slice(0, 3); root._typeRest = root._typeRest.slice(3); root.scrollEnd()
        }
    }
    property string _typeRest: ""
    function typeOut(text) { root.streamingText = ""; root._typeRest = text; typeTimer.start() }

    function commitAssistant(text) {
        root.messages = root.messages.concat([{ role: "assistant", text: text, thinking: root.liveThinking,
                                                 time: nowString(), model: root.loadedModel, attachments: [] }])
        root.streaming = false; root.streamingText = ""; root.streamingThinking = ""; root._typeRest = ""; root.scrollEnd(); root.persist()
    }
    function finishError(e) {
        typeTimer.stop(); root.streaming = false
        root.messages = root.messages.concat([{ role: "assistant", text: "⚠ " + e, time: nowString(), model: root.loadedModel, attachments: [] }])
        root.streamingText = ""; root.scrollEnd()
    }
    function stopStreaming() {
        typeTimer.stop(); ocTimer.stop()
        if (root._chatXhr) root._chatXhr.abort()
        if (root.backend === "opencode") root.ocInterrupt()
        root.commitAssistant(root.streamingText)
    }

    function statString(s) {
        var toks = s.evalCount || 0, sec = (s.evalDuration || 0) / 1e9
        var tps = sec > 0 ? Math.round(toks / sec * 10) / 10 : 0
        return toks + " tok · " + tps + " tok/s"
    }

    // run one or two read-only OS tools from a UI button and show the result
    function osQuick(name1, name2) {
        if (root.actionMode === "off") { root.serviceNote = "OS tools are off"; return }
        var names = [name1]; if (name2) names.push(name2)
        var out = [], i = 0
        function next() {
            if (i >= names.length) {
                root.messages = root.messages.concat([{ role: "assistant", text: out.join("\n\n"), time: nowString(), model: "system", attachments: [] }])
                root.scrollEnd(); return
            }
            var tc = { name: names[i++] }
            root.runOsTool(tc, function (txt) { out.push(txt); next() })
        }
        next()
    }

    function nowString() { return Qt.formatTime(new Date(), "hh:mm") }
    function scrollEnd() { Qt.callLater(function () { if (root.chatListRef) root.chatListRef.positionViewAtEnd() }) }
    onMessagesChanged: { if (!root._restoringChats) root.syncChat(); root.scrollEnd() }
    onStreamingTextChanged: scrollEnd()

    // ==================================================================
    //  lifecycle + IPC
    // ==================================================================
    Component.onCompleted: {
        BE.net = net
        LocalLLMH.svc = root
        root.scanHardware(); root.refreshService(); root.scanGGUF()
    }
    Component.onDestruction: {
        healthTimer.stop(); typeTimer.stop(); ocTimer.stop()
        if (root._chatXhr) root._chatXhr.abort(); if (root._pullXhr) root._pullXhr.abort()
        LocalLLMH.svc = null
    }
    IpcHandler {
        target: "localllm"
        function toggle(): void { root.toggle() }
        function status(): string { return root.serviceRunning ? "running" : "stopped" }
        // service control + model lifecycle (same functions the buttons call)
        function start(): void { root.startService() }
        function stop(): void { root.stopService() }
        function load(id: string): void { root.loadModel(id) }
        function unload(): void { root.unloadModel() }
        function backend(key: string): string { root.switchBackend(key); return root.backend }
        function serviceNote(): string { return root.serviceNote }
    }
    function show(): void { panel.visible = true }
    function toggle(): void { panel.visible = !panel.visible }

    // ==================================================================
    //  UI -- the Aequalyn control-centre pattern, in a REAL app window.
    //  Title bar + 96px icon rail + page list + page; Cc.* controls, the
    //  shared palette, mono labels, quiet boxes and hairlines. Like Settings.
    // ==================================================================
    FloatingWindow {
        id: panel
        title: "Local LLM"
        visible: false
        onVisibleChanged: if (visible) root.refreshService()
        implicitWidth: 1320
        implicitHeight: 860
        color: root.c_bg

        // the control-centre controls read the palette from the same singleton
        Binding { target: Cc; property: "theme"; value: root.theme; when: panel.visible }

        readonly property var cats: [
            { key: "chat",   title: "Chat",    icon: "\u{F06A9}" },
            { key: "setup",  title: "Setup",   icon: "\u{F0493}" },
            { key: "model",  title: "Model",   icon: "\u{F02DC}" },
            { key: "files",  title: "Files",   icon: "\u{F0E09}" },
            { key: "system", title: "System",  icon: "\u{F0379}" }
        ]
        readonly property var pageMap: ({
            chat:   [{ title: "Conversation" }, { title: "Sessions" }],
            setup:  [{ title: "Backend" },      { title: "Hardware" }],
            model:  [{ title: "Model" },        { title: "Download" }],
            files:  [{ title: "Workspace" },    { title: "Editing" }],
            system: [{ title: "Actions" },      { title: "About" }]
        })
        property string section: "chat"
        property int pageIndex: 0
        readonly property var pageList: pageMap[section] || []
        readonly property int contentIndex: ({ chat: 0, setup: 2, model: 4, files: 6, system: 8 })[section] + Math.min(pageIndex, 1)
        onSectionChanged: pageIndex = 0

        Rectangle {
            anchors.fill: parent
            color: Cc.theme.bgBase

            // ---- title bar (as ControlCenter) ----
            Item {
                id: titleBar
                anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                height: 60
                Row {
                    anchors.left: parent.left; anchors.leftMargin: 18
                    anchors.verticalCenter: parent.verticalCenter; spacing: 10
                    Image {
                        source: "root:/assets/ae-mark.svg"
                        sourceSize.width: 36; sourceSize.height: 24; width: 36; height: 24
                        fillMode: Image.PreserveAspectFit; smooth: true
                        layer.enabled: true
                        layer.effect: MultiEffect { colorization: 1.0; colorizationColor: Cc.theme.accentPrimary }
                    }
                    Text { text: "Local LLM"; color: Cc.theme.textPrimary; font.family: Cc.sans; font.pixelSize: 14; font.weight: Font.DemiBold }
                    Text { text: "·  offline"; color: Cc.theme.textMuted; font.family: Cc.mono; font.pixelSize: 10; anchors.verticalCenter: parent.verticalCenter }
                }
                Row {
                    anchors.right: closeButton.left; anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter; spacing: 8
                    Rectangle {
                        implicitHeight: 22; implicitWidth: lab.implicitWidth + 16; radius: 11
                        color: root.loadedModel !== "" ? Cc.alpha(Cc.theme.accentPrimary, 0.14) : Cc.alpha(Cc.theme.textPrimary, 0.05)
                        border.width: 1; border.color: root.loadedModel !== "" ? Cc.theme.accentPrimary : Cc.alpha(Cc.theme.textPrimary, 0.08)
                        Text { id: lab; anchors.centerIn: parent; text: root.loadedModel !== "" ? root.loadedModel : "no model loaded"
                            color: root.loadedModel !== "" ? Cc.theme.accentPrimary : Cc.theme.textMuted; font.family: Cc.mono; font.pixelSize: 9 }
                    }
                    Text { color: root.serviceRunning ? Cc.theme.accentGreen : Cc.theme.textMuted
                           font.family: Cc.mono; font.pixelSize: 11; text: root.serviceRunning ? "●" : "○" }
                }
                Rectangle {
                    id: closeButton; anchors.right: parent.right; anchors.rightMargin: 16; anchors.verticalCenter: parent.verticalCenter
                    width: 32; height: 32; radius: 8; color: closeArea.containsMouse ? Cc.theme.bgHover : "transparent"
                    Text { anchors.centerIn: parent; text: "✕"; color: Cc.theme.textSecondary; font.family: Cc.sans; font.pixelSize: 13 }
                    MouseArea { id: closeArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: panel.visible = false }
                }
            }
            Rectangle { anchors.top: titleBar.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: Cc.theme.bgBorder }

            // ---- icon rail (exactly the Settings squares) ----
            Item {
                id: rail; anchors.left: parent.left; anchors.top: titleBar.bottom; anchors.bottom: footer.top; width: 96
                ColumnLayout {
                    anchors.top: parent.top; anchors.topMargin: 12; anchors.horizontalCenter: parent.horizontalCenter; spacing: 4
                    Repeater {
                        model: panel.cats
                        delegate: Item {
                            required property var modelData
                            readonly property bool on: panel.section === modelData.key
                            width: 84; height: 64
                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter; y: 4; width: 40; height: 34; radius: 10
                                color: on ? Cc.theme.bgSelected : (ma.containsMouse ? Cc.theme.bgSurface : "transparent")
                                border.width: on ? 1 : 0; border.color: Cc.theme.accentPrimary
                                Text { anchors.centerIn: parent; text: modelData.icon; color: on ? Cc.theme.accentPrimary : Cc.theme.textSecondary
                                    font.family: Cc.mono; font.pixelSize: 17 }
                            }
                            Text { anchors.horizontalCenter: parent.horizontalCenter; anchors.top: parent.top; anchors.topMargin: 42
                                text: modelData.title; color: on ? Cc.theme.textPrimary : Cc.theme.textMuted
                                font.family: Cc.mono; font.pixelSize: 9 }
                            MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: { panel.section = modelData.key; panel.pageIndex = 0 } }
                        }
                    }
                }
            }
            Rectangle { anchors.left: rail.right; anchors.top: titleBar.bottom; anchors.bottom: footer.top; width: 1; color: Cc.theme.bgBorder }

            // ---- page list ----
            Item {
                id: side; anchors.left: rail.right; anchors.top: titleBar.bottom; anchors.bottom: footer.top; width: 206
                ColumnLayout {
                    anchors.fill: parent; anchors.margins: 10; spacing: 4
                    Text { text: panel.section.toUpperCase(); color: Cc.theme.textSecondary; font.family: Cc.mono
                        font.pixelSize: 9; font.weight: Font.DemiBold; opacity: 0.55; Layout.leftMargin: 6; Layout.bottomMargin: 4 }
                    Repeater {
                        model: panel.pageList
                        delegate: Rectangle {
                            required property var modelData; required property int index
                            Layout.fillWidth: true; implicitHeight: 34; radius: 6
                            color: panel.pageIndex === index ? Cc.theme.bgSelected : (navMa.containsMouse ? Cc.theme.bgSurface : "transparent")
                            Rectangle { visible: panel.pageIndex === index; anchors.left: parent.left; anchors.leftMargin: 4
                                anchors.verticalCenter: parent.verticalCenter; width: 2; height: 16; radius: 1; color: Cc.theme.accentPrimary }
                            Text { anchors.left: parent.left; anchors.leftMargin: 14; anchors.verticalCenter: parent.verticalCenter
                                text: modelData.title; color: panel.pageIndex === index ? Cc.theme.textPrimary : Cc.theme.textSecondary
                                font.family: Cc.sans; font.pixelSize: 11 }
                            MouseArea { id: navMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                onClicked: panel.pageIndex = index }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Rectangle { anchors.left: side.right; anchors.top: titleBar.bottom; anchors.bottom: footer.top; width: 1; color: Cc.theme.bgBorder }

            // ---- pages, same controls as Settings ----
            StackLayout {
                anchors.left: side.right; anchors.right: parent.right; anchors.top: titleBar.bottom; anchors.bottom: footer.top
                anchors.margins: 10
                clip: true                                   // a page's overflow must not bleed into another page
                currentIndex: panel.contentIndex

                // ===== 0: Conversation =====
                ColumnLayout {
                    spacing: 10
                    RowLayout { Layout.fillWidth: true; spacing: 8
                        Text { text: "Chat"; color: Cc.theme.textPrimary; font.family: Cc.sans; font.pixelSize: 13; font.weight: Font.DemiBold }
                        Item { Layout.fillWidth: true }
                        CcButton { text: "Copy chat"; onClicked: root.copyAllChat() }
                        CcButton { text: "Clear"; onClicked: root.clearChat() }
                        CcButton { text: "New chat"; primary: true; onClicked: root.newChat() }
                    }
                    Rectangle { Layout.fillWidth: true; Layout.fillHeight: true; radius: 8; color: Cc.alpha(Cc.theme.bgBase, 0.55)
                        border.width: 1; border.color: Cc.alpha(Cc.theme.textPrimary, 0.08)
                        ListView {
                            id: chatList; Component.onCompleted: root.chatListRef = chatList
                            anchors.fill: parent; anchors.margins: 10; clip: true; spacing: 10; model: root.messages; boundsBehavior: Flickable.StopAtBounds
                            Column { anchors.centerIn: parent; width: Math.min(440, chatList.width - 40); spacing: 8
                                visible: root.messages.length === 0 && !root.streaming
                                Text { width: parent.width; horizontalAlignment: Text.AlignHCenter; color: Cc.theme.textPrimary
                                    font.family: Cc.sans; font.pixelSize: 13; text: root.loadedModel !== "" ? "Ask anything" : "Set up a local model first" }
                                CcNote { text: root.loadedModel !== "" ? "Attach files/folders or grant access. Real local inference; nothing leaves your machine."
                                    : "Setup → Backend → start service → Model → download + load." } }
                            delegate: Item { required property var modelData; width: chatList.width; implicitHeight: bubble.implicitHeight
                                Rectangle { id: bubble; width: Math.min(chatList.width * 0.86, 640)
                                    anchors.right: modelData.role === "user" ? parent.right : undefined
                                    anchors.left: modelData.role === "user" ? undefined : parent.left
                                    implicitHeight: inner.implicitHeight + 14; radius: 9
                                    color: modelData.role === "user" ? Cc.alpha(Cc.theme.accentPrimary, 0.16) : Cc.alpha(Cc.theme.textPrimary, 0.05)
                                    border.width: 1; border.color: modelData.role === "user" ? Cc.alpha(Cc.theme.accentPrimary, 0.45) : Cc.alpha(Cc.theme.textPrimary, 0.08)
                                    ColumnLayout { id: inner; anchors.fill: parent; anchors.margins: 8; spacing: 4; width: bubble.width - 16
                                        RowLayout { Layout.fillWidth: true; spacing: 6
                                            Text { text: modelData.role === "user" ? "you" : "assistant"; color: modelData.role === "user" ? Cc.theme.accentPrimary : Cc.theme.accentGreen
                                                font.family: Cc.mono; font.pixelSize: 9; font.weight: Font.DemiBold }
                                            Item { Layout.fillWidth: true }
                                            CopyBtn { tip: "Copy message"; onClicked: root.copyMessage(modelData) }
                                            Text { text: modelData.time || ""; color: Cc.theme.textMuted; font.family: Cc.mono; font.pixelSize: 9 }
                                            Text { visible: (modelData.model || "") !== ""; text: modelData.model || ""
                                                color: Cc.theme.textMuted; font.family: Cc.mono; font.pixelSize: 9 } }
                                        Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; color: Cc.theme.textPrimary
                                            font.family: Cc.sans; font.pixelSize: 11; text: modelData.text }
                                        Flow { visible: (modelData.attachments || []).length > 0; Layout.fillWidth: true; spacing: 5
                                            Repeater { model: modelData.attachments || []
                                                delegate: Rectangle { required property var modelData; implicitHeight: 18; implicitWidth: at.implicitWidth + 12; radius: 9
                                                    color: Cc.alpha(Cc.theme.accentPrimary, 0.12); border.width: 1; border.color: Cc.alpha(Cc.theme.accentPrimary, 0.35)
                                                    Text { id: at; anchors.centerIn: parent; text: (modelData.type === "folder" ? "📁 " : "📄 ") + modelData.name
                                                        color: Cc.theme.accentPrimary; font.family: Cc.sans; font.pixelSize: 9 } } } }
                                    } } }
                            footer: Item { width: chatList.width; implicitHeight: root.streaming ? sb.implicitHeight + 8 : 0; visible: root.streaming
                                Rectangle { id: sb; width: Math.min(chatList.width * 0.86, 640); implicitHeight: si.implicitHeight + 14; radius: 9
                                    color: Cc.alpha(Cc.theme.textPrimary, 0.05); border.width: 1; border.color: Cc.alpha(Cc.theme.textPrimary, 0.08)
                                    ColumnLayout { id: si; anchors.fill: parent; anchors.margins: 8; width: sb.width - 16; spacing: 4
                                        Text { text: "assistant"; color: Cc.theme.accentGreen; font.family: Cc.mono; font.pixelSize: 9; font.weight: Font.DemiBold }
                                        Text { visible: root.streamingThinking !== ""; Layout.fillWidth: true; wrapMode: Text.WordWrap; color: Cc.theme.textMuted
                                            font.italic: true; font.family: Cc.sans; font.pixelSize: 10; text: root.streamingThinking.slice(-400) }
                                        Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; color: Cc.theme.textPrimary; font.family: Cc.sans
                                            font.pixelSize: 11; text: root.streamingText + "▍" } } } }
                        }
                    }
                    // ---- thinking / agent process: between the chat and the message box ----
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: root.thinkingPaneOpen ? 132 : 28
                        radius: 6
                        color: Cc.alpha(Cc.theme.textPrimary, 0.03)
                        border.width: 1; border.color: Cc.alpha(Cc.theme.textPrimary, 0.08)
                        ColumnLayout {
                            anchors.fill: parent; anchors.margins: 8; spacing: 5
                            RowLayout { Layout.fillWidth: true; spacing: 6
                                Text { text: "AGENT THINKING"; color: Cc.theme.textSecondary; font.family: Cc.mono
                                    font.pixelSize: 9; font.weight: Font.DemiBold; font.letterSpacing: 1; opacity: 0.7 }
                                Rectangle { width: 6; height: 6; radius: 3; color: root.streaming ? Cc.theme.accentGreen : Cc.theme.textMuted }
                                Text { text: root.thinkingSummary; color: Cc.theme.textMuted; font.family: Cc.mono; font.pixelSize: 9 }
                                Item { Layout.fillWidth: true }
                                CopyBtn { tip: "Copy thinking"; onClicked: root.copyText(root.thoughtText()) }
                                CcButton { text: root.thinkingPaneOpen ? "hide" : "show"; onClicked: root.thinkingPaneOpen = !root.thinkingPaneOpen }
                            }
                            Flickable {
                                id: thinkFlick; visible: root.thinkingPaneOpen; clip: true
                                Layout.fillWidth: true; Layout.fillHeight: true
                                contentWidth: width; contentHeight: thought.implicitHeight
                                boundsBehavior: Flickable.StopAtBounds
                                onContentHeightChanged: Qt.callLater(function () { thinkFlick.contentY = Math.max(0, thinkFlick.contentHeight - thinkFlick.height) })
                                Text {
                                    id: thought; width: parent.width; wrapMode: Text.WordWrap
                                    font.family: Cc.mono; font.pixelSize: 9; color: Cc.theme.textMuted
                                    text: root.thoughtText()
                                }
                            }
                        }
                    }

                    // composer, in the same quiet frame
                    Rectangle { Layout.fillWidth: true; implicitHeight: composer.implicitHeight + 16; radius: 8
                        color: Cc.alpha(Cc.theme.textPrimary, 0.03); border.width: 1; border.color: Cc.alpha(Cc.theme.textPrimary, 0.08)
                        ColumnLayout { id: composer; anchors.fill: parent; anchors.margins: 8; spacing: 7
                            Flow { visible: root.composerAttachments.length > 0; Layout.fillWidth: true; spacing: 5
                                Repeater { model: root.composerAttachments
                                    delegate: Rectangle { required property var modelData; required property int index; implicitHeight: 20; implicitWidth: ar.implicitWidth + 12; radius: 10
                                        color: Cc.alpha(Cc.theme.accentPrimary, 0.14); border.width: 1; border.color: Cc.alpha(Cc.theme.accentPrimary, 0.4)
                                        RowLayout { id: ar; anchors.centerIn: parent; spacing: 5
                                            Text { text: (modelData.type === "folder" ? "📁" : "📄") + " " + modelData.name; color: Cc.theme.accentPrimary
                                                font.family: Cc.sans; font.pixelSize: 9 }
                                            Text { text: "✕"; color: Cc.theme.textMuted; font.pixelSize: 9
                                                MouseArea { anchors.fill: parent; anchors.margins: -5; onClicked: root.detachFromComposer(index) } } } } } }
                            TextArea {
                                Layout.fillWidth: true; implicitHeight: Math.max(40, Math.min(130, contentHeight + 12))
                                placeholderText: root.loadedModel !== "" ? "Message " + root.loadedModel + "…  (Ctrl+Enter)" : "Load a model to chat…"
                                color: Cc.theme.textPrimary; font.family: Cc.sans; font.pixelSize: 11; wrapMode: TextEdit.Wrap
                                background: Rectangle { color: "transparent" }
                                palette.window: Cc.theme.bgBase; palette.windowText: Cc.theme.textPrimary
                                palette.base: Cc.theme.bgBase; palette.text: Cc.theme.textPrimary
                                palette.highlight: Cc.theme.accentPrimary; palette.highlightedText: Cc.theme.bgBase
                                text: root.composerText; onTextChanged: root.composerText = text
                                Keys.onPressed: event => {
                                    if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) { root.send(); event.accepted = true }
                                    else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_O) { for (let i = 0; i < root.workspace.length; i++) if (root.workspace[i].granted) root.attachToComposer(root.workspace[i]); event.accepted = true }
                                }
                            }
                            RowLayout { Layout.fillWidth: true; spacing: 6
                                CcButton { text: "@ granted"; onClicked: { for (let i = 0; i < root.workspace.length; i++) if (root.workspace[i].granted) root.attachToComposer(root.workspace[i]) } }
                                Item { Layout.fillWidth: true }
                                Text { visible: root.lastStat !== ""; text: root.lastStat; color: Cc.theme.textMuted; font.family: Cc.mono; font.pixelSize: 9 }
                                CcButton { visible: root.streaming; text: "Stop"; warning: true; onClicked: root.stopStreaming() }
                                CcButton { text: "Send"; primary: true; enabled: !root.streaming; onClicked: root.send() }
                            }
                        } }
                }

                // ===== 1: Sessions =====
                Flickable { clip: true; contentWidth: width; contentHeight: sess.implicitHeight; boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout { id: sess; width: parent.width; spacing: 10
                        RowLayout { Layout.fillWidth: true
                            Text { text: "Chats"; color: Cc.theme.textPrimary; font.family: Cc.sans; font.pixelSize: 13; font.weight: Font.DemiBold }
                            Item { Layout.fillWidth: true }
                            CcButton { text: "New chat"; primary: true; onClicked: root.newChat() } }
                        CcNote { text: "Conversations are saved to chats.json and restored when the shell restarts." }
                        CcSection { title: "saved conversations"; hint: "switch, rename by the first message, or remove"
                            Repeater { model: root.chats
                                delegate: CcRow { required property var modelData
                                    icon: "\u{F086F}"; title: modelData.title || "New chat"
                                    sub: (modelData.messages || []).length + " messages · " + Qt.formatDate(new Date(modelData.updated), "yyyy-MM-dd hh:mm")
                                    highlight: modelData.id === root.currentChatId
                                    action: "open"; action2: "delete"; danger2: true
                                    onActivated: root.switchChat(modelData.id)
                                    onActivated2: root.deleteChat(modelData.id)
                                } }
                            }
                        }
                }

                // ===== 2: Backend =====
                Flickable { clip: true; contentWidth: width; contentHeight: be.implicitHeight; boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout { id: be; width: parent.width; spacing: 10
                        CcSection { title: "runner"; hint: "the local engine that serves your models"
                            CcChoice { options: [{ key: "ollama", label: "Ollama" }, { key: "llamacpp", label: "llama.cpp" },
                                                 { key: "opencode", label: "OpenCode" }]
                                current: root.backend; onChosen: root.switchBackend(key) }
                            CcNote { text: root.backendInfo.tagline }
                            CcRow { visible: root.backend !== "opencode"; icon: "●"; title: "Service"; sub: root.serviceRunning ? "running on 127.0.0.1:" + root.effPort : "stopped"
                                highlight: root.serviceRunning; action: root.serviceRunning ? "Stop" : "Start"
                                onActivated: root.serviceRunning ? root.stopService() : root.startService() }
                            CcRow { visible: root.backend !== "opencode"; icon: "◇"; title: "Installed"; sub: root.installed ? (root.version || "yes") + (root.sysServiceActive ? " · systemd active" : "") : "not installed"
                                highlight: root.installed; action: "Install"; onActivated: root.installBackend() }
                            // systemd enable/disable (root only via aequalyn-watchdog exec-root; the approval window asks)
                            CcRow { visible: root.backend === "ollama"; icon: "⏻"; title: "At boot"; sub: "systemd enable / disable ollama"
                                action: "Enable"; onActivated: root.gateAction("enable-ollama") }
                            CcRow { visible: root.backend === "ollama"; icon: "⏼"; title: "At boot"; sub: "turn ollama off at boot"
                                action: "Disable"; onActivated: root.gateAction("disable-ollama") }
                            CcNote { visible: root.backend === "opencode"; text: "OpenCode needs nothing extra: no package, no model download. Its configured providers/models are listed under Model. Its background service is discovered and started by `opencode api` itself." }
                            CcRow { icon: "↻"; title: "Health"; sub: "refresh service / version"; action: "Refresh"; onActivated: root.refreshService() }
                        }
                        CcSection { visible: root.backend !== "opencode"; title: "install command"
                                    hint: "root via aequalyn-watchdog (needsRoot pinned); install the backend with your package manager"
                            CcNote { text: root.backend === "ollama"
                                        ? "Ollama, then press Refresh; pull a model. Start asks the root gate to start this machine's ollama service."
                                        : "llama.cpp: Start asks the root gate to start your llama-server user service, serving the model in its ExecStart. Already running your own server? Start connects to it instead." } }
                        CcNote { visible: root.installLog !== ""; text: root.installLog.slice(-800) }
                        CcNote { visible: root.serviceNote !== ""; text: root.serviceNote }
                    }
                }

                // ===== 3: Hardware =====
                Flickable { clip: true; contentWidth: width; contentHeight: hw.implicitHeight; boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout { id: hw; width: parent.width; spacing: 10
                        CcSection { title: "detected hardware"; hint: "read-only scan — CPU, memory, GPU VRAM, disk"
                            CcRow { icon: "▤"; title: "CPU"; sub: root.hardware.cpu + " · " + root.hardware.cores + " cores / " + root.hardware.threads + " threads" }
                            CcRow { icon: "▥"; title: "Memory"; sub: root.hardware.ramGB + " GB total · " + root.hardware.ramFreeGB + " GB available" }
                            CcRow { icon: "◈"; title: "GPU"; sub: root.hardware.gpu }
                            CcRow { icon: "◇"; title: "VRAM"; sub: root.hardware.vramGB > 0 ? root.hardware.vramGB + " GB (" + root.hardware.vramFreeGB + " GB free)" : "none — CPU inference" }
                            CcRow { icon: "▣"; title: "Disk"; sub: root.hardware.diskFreeGB + " GB free for models" }
                            CcRow { icon: "↻"; title: "Rescan"; sub: root.hardware.modelsDir; action: "Scan"; onActivated: root.scanHardware() }
                        }
                        CcSection { title: "recommendation"; hint: "estimated from VRAM / RAM"
                            CcRow { icon: "★"; title: root.hwTier.label; sub: "runs on " + root.hwTier.basis; highlight: true }
                        }
                    }
                }

                // ===== 4: Model =====
                Flickable { clip: true; contentWidth: width; contentHeight: md.implicitHeight; boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout { id: md; width: parent.width; spacing: 10
                        CcSection { title: "model"; hint: "installed models come from the backend; suggestions are a curated list"
                            CcChoice { options: (root.models.map(m => ({ key: m.id, label: m.name + "  (installed)" })))
                                    .concat(Catalog.SUGGESTIONS.filter(x => !root.models.some(m => m.id === x.id)).map(x => ({ key: x.id, label: x.name + "  (suggest)" })))
                                current: root.selectedModelId; onChosen: root.selectedModelId = key }
                            CcChoice { visible: root.backend === "ollama"; options: Catalog.QUANTS.map(q => ({ key: q.id, label: q.label }))
                                current: root.quant; onChosen: { root.quant = key; root.persist() } }
                            CcNote { visible: root.selectedModel !== null; text: root.selectedModel ? String(root.selectedModel.blurb || "") : "" }
                            CcNote { visible: root.backend === "opencode"; text: "OpenCode models come from OpenCode's configured providers (see its config / /api/model). No download is needed; pick one above and chat." }
                            CcRow { visible: root.backend !== "opencode"; icon: "◉"; title: "Fit"; sub: root.selectedModel ? Catalog.fitLabel(Catalog.fit(root.selectedModel, root.hardware, root.quantFactor)) : ""
                                highlight: root.selectedModel && Catalog.fit(root.selectedModel, root.hardware, root.quantFactor) === "gpu"
                                action: "Load"; onActivated: if (root.selectedModel) root.loadModel(root.selectedModel.id) }
                            CcRow { visible: root.backend !== "opencode"; icon: "▣"; title: "Size"; sub: root.selectedModel ? "~" + Math.round((root.selectedModel.sizeGB || 0) * root.quantFactor * 10) / 10 + " GB on disk · " + (root.selectedModel.contextK || "?") + "k context" : "" }
                            CcField { visible: root.backend !== "opencode"; Layout.fillWidth: true; placeholder: "context window"; text: String(root.numCtx)
                                onTextChanged: { var n = parseInt(text, 10); if (n >= 1024 && n <= 262144) { root.numCtx = n; root.persist() } } }
                            CcNote { visible: root.backend !== "opencode"; text: "Ollama num_ctx. Tool schemas + web/news results need room; too small gives HTTP 400 'prompt longer than context'." }
                            CcToggle { visible: root.backend !== "opencode"; title: "Thinking"; sub: "show the model's reasoning tokens, when supported"; checked: root.think
                                onToggled: { root.think = checked; root.persist() } }
                        }
                        CcSection { title: "recommended for your hardware"; hint: "biggest that fits, GPU first"
                            Repeater { model: root.recommendations.slice(0, 5)
                                delegate: CcRow { required property var modelData; icon: "◆"; title: modelData.model.name
                                    sub: Catalog.fitLabel(modelData.fit) + (modelData.installed ? " · installed" : "")
                                    highlight: modelData.installed; action: "pick"; onActivated: root.selectedModelId = modelData.model.id } }
                        }
                        CcNote { visible: root.downloading; text: root.downloadLabel + " — " + Math.round(root.downloadPct) + "% · " + root.downloadStatus }
                        Rectangle { visible: root.downloading; Layout.fillWidth: true; height: 4; radius: 2; color: Cc.alpha(Cc.theme.textPrimary, 0.08)
                            Rectangle { width: parent.width * Math.max(0, Math.min(1, root.downloadPct / 100)); height: 4; radius: 2; color: Cc.theme.accentPrimary } }
                        RowLayout { Layout.fillWidth: true
                            CcButton { text: root.downloading ? "Cancel" : "Download"; primary: !root.downloading; warning: root.downloading
                                enabled: !root.downloading && root.serviceRunning && root.backend !== "opencode" && (root.backend === "ollama" || root.ggufUrl !== "")
                                onClicked: root.downloading ? root.cancelDownload() : root.downloadModel() }
                            Item { Layout.fillWidth: true }
                            CcButton { text: "Unload"; enabled: root.loadedModel !== ""; onClicked: root.unloadModel() }
                        }
                    }
                }

                // ===== 5: Download / llama.cpp =====
                // No visible: binding here: the StackLayout owns page visibility,
                // and a binding on it draws this page over whichever page is current.
                Flickable { clip: true; contentWidth: width; contentHeight: dl.implicitHeight; boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout { id: dl; width: parent.width; spacing: 10
                        CcNote { visible: root.backend !== "llamacpp"; text: "This page is for the llama.cpp backend. Switch the runner to llama.cpp (Setup → Backend) to pick a model file here; downloading models is the Ollama backend's job (Model → Download)." }
                        CcSection { visible: root.backend === "llamacpp"; title: "llama.cpp GGUF"; hint: "your server serves one .gguf at a time, started by you on this machine"
                            CcField { placeholder: "local .gguf path"; text: root.ggufUrl; onTextChanged: root.ggufUrl = text; Layout.fillWidth: true }
                            CcRow { icon: "📄"; title: "Model to ask for"; sub: root.ggufModel || "none picked yet" }
                            CcRow { icon: "↻"; title: "Scan models"; sub: "local .gguf + Ollama GGUF blobs"; action: "Scan"; onActivated: root.scanGGUF() }
                        }
                        CcNote { visible: root.backend === "llamacpp"; text: "Start asks the root gate to start your llama-server user service (systemctl --user start llama-server.service, run as you). It serves the model in its ExecStart — point -m at the GGUF you want (for a model Ollama downloaded, link its blob into ~/models and use that path). Already running a server? Start finds and uses it instead, and Load picks from what it serves." }
                    }
                }

                // ===== 6: Workspace =====
                Flickable { clip: true; contentWidth: width; contentHeight: ws.implicitHeight; boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout { id: ws; width: parent.width; spacing: 10
                        CcSection { title: "file access"; hint: "OpenCode-style scope — read-only unless Editing is enabled"
                            CcChoice { options: [ { key: "workspace", label: "Granted folders" }, { key: "ask", label: "Ask each time" },
                                    { key: "home", label: "Whole home" }, { key: "off", label: "Off" } ]
                                current: root.accessScope; onChosen: { root.accessScope = key; root.persist() } }
                            CcNote { text: root.accessScope === "off" ? "The model sees only what you attach." : "Nothing outside granted folders · sensitive paths and .git refused." }
                        }
                        CcSection { title: "files & folders"; hint: "add, grant, attach with @, remove"
                            Repeater { model: root.workspace
                                delegate: CcRow { required property var modelData; required property int index
                                    icon: modelData.type === "folder" ? "📁" : "📄"; title: modelData.name; sub: modelData.path
                                    highlight: modelData.granted; action: modelData.granted ? "✓ granted" : "✕ denied"; action2: "🗑"
                                    onActivated: root.toggleGrant(index); onActivated2: root.removePath(index)
                                    trailing: CcButton { text: "@"; onClicked: root.attachToComposer(modelData) } }
                            }
                            CcNote { visible: root.workspace.length === 0; text: "No files or folders added yet." }
                        }
                        RowLayout { Layout.fillWidth: true; spacing: 8
                            CcField { Layout.fillWidth: true; placeholder: "~/Projects/myrepo or ~/Documents/file.txt"; text: root.newPath; onTextChanged: root.newPath = text }
                            CcButton { text: "Add path"; primary: true; onClicked: { var p = root.expandHome(root.newPath); if (p !== "") root.addPathReal(p, "file"); root.newPath = "" } }
                        }
                        CcNote { visible: root.sandboxed; text: "Behind its wall this plugin can only see the folders its manifest declares — read: " + root.tilde(root.wallReadRoots.join(", ")) + "; change: " + root.tilde(root.wallWriteRoots.join(", ")) + ". Paths outside them are refused." }
                    }
                }

                // ===== 7: Editing =====
                Flickable { clip: true; contentWidth: width; contentHeight: ed.implicitHeight; boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout { id: ed; width: parent.width; spacing: 10
                        CcSection { title: "editing"; hint: "separate from file access; only inside granted folders; never sensitive files"
                            CcChoice { options: [ { key: "off", label: "Off — read-only" }, { key: "ask", label: "Ask — confirm each (recommended)" },
                                    { key: "allow", label: "Allow inside granted folders" } ]
                                current: root.editMode; onChosen: { root.editMode = key; root.persist() } }
                            CcNote { text: root.editMode === "off" ? "The model cannot modify files."
                                : "Tools: edit_file (exact replacement), write_file (full content), create_directory. Existing files are backed up to .localllm-bak." }
                        }
                        CcSection { title: "edits this session"; hint: "newest last"
                            Repeater { model: root.editLog.slice(-8)
                                delegate: CcRow { required property var modelData; icon: "✎"; title: modelData.op; sub: modelData.path } }
                            CcNote { visible: root.editLog.length === 0; text: "No edits yet." }
                        }
                    }
                }

                // ===== 8: Actions =====
                Flickable { clip: true; contentWidth: width; contentHeight: act.implicitHeight; boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout { id: act; width: parent.width; spacing: 10
                        CcSection { title: "desktop actions"; hint: "reads are free; launches and settings changes ask first"
                            CcChoice { options: [ { key: "off", label: "Off" }, { key: "ask", label: "Ask (recommended)" }, { key: "allow", label: "Allow" } ]
                                current: root.actionMode; onChosen: { root.actionMode = key; root.persist() } }
                            CcNote { text: root.sandboxed
                                ? "Behind its wall the model can still read system state and clone a repo into a declared folder, but it cannot launch apps or change desktop settings from in here. Nothing runs as root."
                                : "Model can list apps, web apps, plugins, themes, wallpapers, windows, CPU/RAM/disk/GPU; open websites, web apps and apps; enable/disable plugins; set wallpaper or theme; git clone. Nothing runs as root." }
                        }
                        CcSection { title: "web & local news"; hint: "the LLM is local; these tools fetch public pages only when asked"
                            CcField { Layout.fillWidth: true; placeholder: "region: auto | RO | US | GB | DE …"; text: root.newsRegion
                                onTextChanged: { root.newsRegion = text; root.persist() } }
                            CcNote { text: "Local news comes from RSS feeds picked from your timezone/locale (Europe/Bucharest → RO). Add your own feeds in ~/.config/aequalyn/localllm/news-feeds.json as [{\"name\":\"...\",\"url\":\"...\"}]." }
                            RowLayout { Layout.fillWidth: true; spacing: 6
                                CcButton { text: "Local news"; onClicked: root.osQuick("local_news") }
                                CcButton { text: "News sources"; onClicked: root.osQuick("news_sources") }
                                CcButton { text: "Location"; onClicked: {
                                    cr.run(["python3", root.webScript, "location"], function (o) {
                                        root.messages = root.messages.concat([{ role: "assistant", text: o, time: nowString(), model: "system", attachments: [] }])
                                        root.scrollEnd()
                                    }) } }
                                Item { Layout.fillWidth: true } }
                        }
                        CcSection { title: "quick reports"; hint: "read-only, shown in the chat"
                            RowLayout { Layout.fillWidth: true; spacing: 6
                                CcButton { text: "System report"; onClicked: root.osQuick("system_report") }
                                CcButton { text: "CPU"; onClicked: root.osQuick("cpu_usage") }
                                CcButton { text: "RAM"; onClicked: root.osQuick("memory_usage") }
                                CcButton { text: "Disk"; onClicked: root.osQuick("disk_usage") }
                                Item { Layout.fillWidth: true } }
                            RowLayout { Layout.fillWidth: true; spacing: 6
                                CcButton { text: "Apps"; onClicked: root.osQuick("list_applications") }
                                CcButton { text: "Web apps"; onClicked: root.osQuick("list_webapps") }
                                CcButton { text: "Plugins"; onClicked: root.osQuick("list_plugins") }
                                CcButton { text: "Themes"; onClicked: root.osQuick("list_themes") }
                                Item { Layout.fillWidth: true } }
                        }
                        CcSection { title: "recent tool calls"
                            Repeater { model: root.toolTrace.slice(-6)
                                delegate: CcRow { required property var modelData; icon: "›"; title: modelData.name; sub: modelData.result } }
                            CcNote { visible: root.toolTrace.length === 0; text: "No tool calls yet." }
                        }
                    }
                }

                // ===== 9: About =====
                Flickable { clip: true; contentWidth: width; contentHeight: ab.implicitHeight; boundsBehavior: Flickable.StopAtBounds
                    ColumnLayout { id: ab; width: parent.width; spacing: 10
                        CcSection { title: "local llm"; hint: "a real, offline GUI chat for Ollama / llama.cpp"
                            CcRow { icon: "\u{F06A9}"; title: "Backend"; sub: root.backendInfo.label + " · " + (root.serviceRunning ? "running" : "stopped") }
                            CcRow { icon: "▤"; title: "Model"; sub: root.loadedModel !== "" ? root.loadedModel : "none loaded" }
                            CcRow { icon: "◈"; title: "File access"; sub: root.accessScope + " · editing " + root.editMode + " · actions " + root.actionMode }
                            CcRow { icon: "▣"; title: "Chats"; sub: root.chats.length + " saved conversations" }
                            CcRow { icon: "↻"; title: "Shell restart"; sub: "chats and settings are restored from ~/.local/state/aequalyn/localllm/" }
                        }
                        CcNote { text: "Keybind: Super + Shift + A (bind: aequalyn-watchdog plugin-call localllm toggle) · bar robot icon" }
                    }
                }
            }

            // ---- footer ----
            Rectangle {
                id: footer; anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom; height: 30
                color: Cc.alpha(Cc.theme.textPrimary, 0.02)
                Text { anchors.left: parent.left; anchors.leftMargin: 16; anchors.verticalCenter: parent.verticalCenter
                    text: root.backendInfo.label + " · " + (root.serviceRunning ? "127.0.0.1:" + root.effPort : "stopped") + " · offline"
                    color: Cc.theme.textMuted; font.family: Cc.mono; font.pixelSize: 9 }
                Text { anchors.right: parent.right; anchors.rightMargin: 16; anchors.verticalCenter: parent.verticalCenter
                    text: "Esc close    Ctrl+Enter send    Ctrl+O attach granted"
                    color: Cc.theme.textMuted; font.family: Cc.mono; font.pixelSize: 9 }
            }

            // ---- OpenCode ASKS A QUESTION: shown as a question, not buried in thinking ----
            Rectangle {
                visible: root.ocPending !== null
                anchors.bottom: footer.top; anchors.right: parent.right; anchors.margins: 16
                width: 440; implicitHeight: qcol.implicitHeight + 20; radius: 10
                color: Cc.theme.bgSurface; border.width: 1; border.color: Cc.theme.accentOrange
                z: 5
                ColumnLayout { id: qcol; anchors.fill: parent; anchors.margins: 12; spacing: 8
                    RowLayout { Layout.fillWidth: true; spacing: 8
                        Text { text: "QUESTION"; color: Cc.theme.accentOrange; font.family: Cc.mono
                            font.pixelSize: 9; font.weight: Font.DemiBold; font.letterSpacing: 1 }
                        Item { Layout.fillWidth: true }
                        CopyBtn { tip: "Copy question"; onClicked: root.copyText(root.questionAsText()) }
                        Text { text: root.ocPending ? root.ocPending.kind : ""; color: Cc.theme.textMuted
                            font.family: Cc.mono; font.pixelSize: 9 } }
                    Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; color: Cc.theme.textPrimary
                        font.family: Cc.sans; font.pixelSize: 12; font.weight: Font.DemiBold
                        text: root.ocPending ? (root.ocPending.title || root.ocPending.action || "The agent asked:") : "" }
                    CcNote { visible: root.ocPending && root.ocPending.kind === "permission" && root.ocPending.message !== ""
                        text: root.ocPending ? root.ocPending.message : "" }
                    // form fields
                    Repeater { visible: root.ocPending && root.ocPending.kind === "form"
                        model: (root.ocPending && root.ocPending.kind === "form") ? root.ocPending.fields : []
                        delegate: ColumnLayout { required property var modelData; Layout.fillWidth: true; spacing: 5
                            Text { Layout.fillWidth: true; wrapMode: Text.WordWrap; text: modelData.title
                                color: Cc.theme.textSecondary; font.family: Cc.sans; font.pixelSize: 11 }
                            CcNote { visible: modelData.description !== ""; text: modelData.description }
                            Flow { Layout.fillWidth: true; spacing: 6
                                Repeater { model: modelData.options || []
                                    delegate: CcButton { required property var modelData
                                        text: modelData.label
                                        primary: root.ocFieldValue(parentFieldKey) === modelData.value
                                        property string parentFieldKey: fieldKey
                                        onClicked: root.setOcAnswer(fieldKey, modelData.value) } }
                            }
                            RowLayout { visible: !(modelData.options && modelData.options.length) && modelData.type !== "boolean"
                                Layout.fillWidth: true; spacing: 6
                                CcField { Layout.fillWidth: true; placeholder: modelData.description || "Your answer"
                                    text: root.ocFieldValue(fieldKey)
                                    onTextChanged: if (text !== root.ocFieldValue(fieldKey)) root.setOcAnswer(fieldKey, text) }
                            }
                            RowLayout { visible: modelData.type === "boolean"; Layout.fillWidth: true; spacing: 6
                                CcButton { text: "Yes"; primary: root.ocFieldValue(fieldKey) === "true"
                                    onClicked: root.setOcAnswer(fieldKey, "true") }
                                CcButton { text: "No"; primary: root.ocFieldValue(fieldKey) === "false"
                                    onClicked: root.setOcAnswer(fieldKey, "false") }
                            }
                            property string fieldKey: modelData.key
                        }
                    }
                    RowLayout { visible: root.ocPending && root.ocPending.kind === "form"
                        Layout.fillWidth: true; spacing: 6
                        CcNote { Layout.fillWidth: true; text: "Answer every field, then submit once." }
                        CcButton { text: "Submit answers"; primary: true; onClicked: root.ocSubmitForm() }
                    }
                    // permission request (allow/ask/deny)
                    ColumnLayout { visible: root.ocPending && root.ocPending.kind === "permission"
                        Layout.fillWidth: true; spacing: 5
                        CcNote { text: root.ocPending ? (root.ocPending.action + " · " + root.ocPending.resources) : "" }
                        RowLayout { Layout.fillWidth: true; spacing: 6
                            CcButton { text: "Allow once"; primary: true; onClicked: root.ocAnswer("decision", "once") }
                            CcButton { text: "Always"; onClicked: root.ocAnswer("decision", "always") }
                            CcButton { text: "Reject"; danger: true; onClicked: root.ocAnswer("decision", "reject") }
                            Item { Layout.fillWidth: true } }
                    }
                }
            }

            // ---- the two approval surfaces, in the same quiet card style ----
            Rectangle { visible: root.showToolConfirm; anchors.fill: parent; color: Cc.alpha(Cc.theme.bgBase, 0.72)
                MouseArea { anchors.fill: parent }
                Rectangle { anchors.centerIn: parent; width: 440; implicitHeight: 170; radius: 10
                    color: Cc.theme.bgBase; border.width: 1; border.color: Cc.theme.accentPrimary
                    ColumnLayout { anchors.fill: parent; anchors.margins: 14; spacing: 8
                        Text { text: (root.pendingTool && root.pendingTool.write) ? "Apply edit to file?" : "Allow read access?"
                            color: Cc.theme.textPrimary; font.family: Cc.sans; font.pixelSize: 13; font.weight: Font.DemiBold }
                        CcNote { text: (root.pendingTool && root.pendingTool.write)
                            ? (root.pendingTool.op + ": " + root.pendingTool.path + (root.pendingTool.exists ? " · backed up to .localllm-bak" : " · new file"))
                            : "The model wants to " + (root.pendingTool ? root.pendingTool.name : "read") + ": " + (root.pendingTool ? root.pendingTool.path : "") }
                        Rectangle { visible: root.pendingTool && root.pendingTool.write && (root.pendingTool.old !== "" || root.pendingTool.new !== "")
                            Layout.fillWidth: true; implicitHeight: 80; radius: 6; color: Cc.alpha(Cc.theme.textPrimary, 0.04)
                            border.width: 1; border.color: Cc.alpha(Cc.theme.textPrimary, 0.08); clip: true
                            Flickable { anchors.fill: parent; anchors.margins: 6; contentHeight: dt.implicitHeight
                                Text { id: dt; width: parent.width; wrapMode: Text.WordWrap; color: Cc.theme.textSecondary
                                    font.family: Cc.mono; font.pixelSize: 9
                                    text: root.pendingTool ? ("− " + String(root.pendingTool.old || "").replace(/\n/g, "\n− ") + "\n+ " + String(root.pendingTool.new || "").replace(/\n/g, "\n+ ")) : "" } } }
                        RowLayout { Layout.fillWidth: true; Item { Layout.fillWidth: true }
                            CcButton { text: "Deny"; onClicked: root.confirmTool(false) }
                            CcButton { text: (root.pendingTool && root.pendingTool.write) ? "Apply" : "Allow once"; primary: true; onClicked: root.confirmTool(true) } }
                    }
                }
            }
            Rectangle { visible: root.showActionConfirm; anchors.fill: parent; color: Cc.alpha(Cc.theme.bgBase, 0.72)
                MouseArea { anchors.fill: parent }
                Rectangle { anchors.centerIn: parent; width: 440; implicitHeight: 150; radius: 10
                    color: Cc.theme.bgBase; border.width: 1; border.color: Cc.theme.accentOrange
                    ColumnLayout { anchors.fill: parent; anchors.margins: 14; spacing: 8
                        Text { text: "Allow this action?"; color: Cc.theme.accentOrange; font.family: Cc.sans; font.pixelSize: 13; font.weight: Font.DemiBold }
                        CcNote { text: (root.pendingAction ? root.pendingAction.desc : "") + "\n" + (root.pendingAction ? root.pendingAction.detail : "") +
                            "\n(read-only queries are free; nothing runs as root)" }
                        RowLayout { Layout.fillWidth: true; Item { Layout.fillWidth: true }
                            CcButton { text: "Deny"; onClicked: { root.showActionConfirm = false; let f = root._actionConfirmCb; root._actionConfirmCb = null; if (f) f(false) } }
                            CcButton { text: "Allow"; primary: true; onClicked: { root.showActionConfirm = false; let f = root._actionConfirmCb; root._actionConfirmCb = null; if (f) f(true) } } }
                    }
                }
            }
        }
    }

    component CopyBtn: Rectangle {
        id: cb
        property string tip: "Copy"
        signal clicked()
        implicitWidth: 20; implicitHeight: 18; radius: 5
        color: ma.containsMouse ? Cc.alpha(Cc.theme.textPrimary, 0.12) : "transparent"
        Text { anchors.centerIn: parent; text: "⧉"; color: Cc.theme.textMuted
            font.family: Cc.mono; font.pixelSize: 10 }
        MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
            onClicked: cb.clicked() }
        ToolTip.visible: ma.containsMouse; ToolTip.text: cb.tip
    }
}
