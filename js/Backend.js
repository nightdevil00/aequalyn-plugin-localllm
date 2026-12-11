// Backend.js -- REAL backend layer for localllm.
//
// Pure JS helpers. HTTP goes through Net.qml -> bin/llm-http (a Process),
// never an in-QML HTTP client. Nothing leaves 127.0.0.1.
//
//   Ollama     http://127.0.0.1:11434   NDJSON streaming   /api/*        (no auth)
//   llama.cpp  http://127.0.0.1:8080    SSE streaming      /v1/* + /health
//
// Streaming reads the helper's stdout chunk by chunk; we parse only the
// newly-arrived tail, exactly as before.

.pragma library

// Set by LocalLLM.qml: the QML Process-based loopback HTTP channel.
var net = null;

// ---------------------------------------------------------------------------
// endpoints
// ---------------------------------------------------------------------------
var DEFAULTS = {
    ollama:   { id: "ollama",   label: "Ollama",    port: 11434, base: "http://127.0.0.1:11434",
                serviceName: "ollama", binary: "ollama",
                tagline: "One-command runner; manages model downloads itself.",
                healthPath: "/api/version", chatPath: "/api/chat", modelsPath: "/api/tags" },
    opencode: { id: "opencode", label: "OpenCode", port: 0, base: "opencode",
                serviceName: "opencode service", binary: "opencode",
                tagline: "Use the models OpenCode already has configured (its providers, agents and auth) from this GUI.",
                healthPath: "/api/info", chatPath: "/api/session/{id}/prompt", modelsPath: "/api/model" },
    llamacpp: { id: "llamacpp", label: "llama.cpp", port: 8080,  base: "http://127.0.0.1:8080",
                serviceName: "llama-server", binary: "llama-server",
                tagline: "Bare-metal engine; serve any local .gguf file.",
                healthPath: "/health", chatPath: "/v1/chat/completions", modelsPath: "/v1/models" }
};

function baseUrl(backend, port) {
    var d = DEFAULTS[backend];
    if (backend === "opencode") return "";   // CLI handles discovery + auth
    if (port && Number(port) !== d.port) return "http://127.0.0.1:" + Number(port);
    return d.base;
}

// ---------------------------------------------------------------------------
// low-level HTTP
// ---------------------------------------------------------------------------
function http(method, url, bodyObj, cb, timeoutMs) {
    if (!net) { cb(false, 0, "", "network layer not available"); return { abort: function () {} } }
    var status = 0, text = "";
    return net.stream([method, url,
                       (bodyObj === null || bodyObj === undefined) ? "" : JSON.stringify(bodyObj),
                       String(Math.ceil((timeoutMs || 30000) / 1000))], {
        onStatus: function (s) { status = s; },
        onData: function (d) { text += d; },
        onDone: function (code, err) {
            var ok = code === 0 && status >= 200 && status < 300;
            cb(ok, status, text, ok ? null : (err || ("HTTP " + status)));
        }
    });
}

function getJson(url, cb, timeoutMs) {
    return http("GET", url, null, function (ok, status, text, err) {
        if (!ok) { cb(null, err || ("HTTP " + status)); return; }
        try { cb(JSON.parse(text || "null"), null); } catch (e) { cb(null, "bad json: " + e); }
    }, timeoutMs);
}

// health: cb(bool). ollama -> /api/version; llama.cpp -> /health (200).
// llama.cpp gets longer: a server in idle sleep (--sleep-idle-seconds) needs
// a few seconds to wake and reload before it answers.
function health(backend, base, cb) {
    var d = DEFAULTS[backend];
    return http("GET", base + d.healthPath, null, function (ok) { cb(ok); }, backend === "llamacpp" ? 12000 : 4000);
}

// ---------------------------------------------------------------------------
// model listing
// ---------------------------------------------------------------------------
// returns cb(models, err); model: { id, name, sizeGB, quant, family, paramsB,
// contextK, kind, loaded, source }
function listModels(backend, base, cb) {
    var d = DEFAULTS[backend];
    getJson(base + d.modelsPath, function (j, err) {
        if (err) { cb([], err); return; }
        var out = [];
        if (backend === "ollama") {
            var arr = (j && j.models) || [];
            for (var i = 0; i < arr.length; i++) {
                var m = arr[i], det = m.details || {};
                out.push({
                    id: m.name || m.model, name: m.name || m.model,
                    sizeGB: bytesToGB(m.size), quant: det.quantization_level || "",
                    family: det.family || "", paramsB: parseParams(det.parameter_size),
                    contextK: det.context_length ? Math.round(det.context_length / 1024) : 0,
                    kind: kindFromCaps(m.capabilities), loaded: false, source: "ollama"
                });
            }
        } else {
            var arr2 = (j && j.data) || [];
            for (var k = 0; k < arr2.length; k++) {
                var mm = arr2[k];
                out.push({
                    id: mm.id, name: mm.id, sizeGB: 0, quant: "", family: "",
                    paramsB: 0, contextK: 0, kind: "chat", loaded: true, source: "llamacpp"
                });
            }
        }
        cb(out, null);
    });
}

// currently loaded (ollama /api/ps); cb(list, err)
function listLoaded(backend, base, cb) {
    if (backend !== "ollama") { cb([], null); return; }
    getJson(base + "/api/ps", function (j, err) {
        if (err) { cb([], err); return; }
        var arr = (j && j.models) || [];
        cb(arr.map(function (m) {
            return { id: m.name || m.model, name: m.name || m.model,
                     vramGB: bytesToGB(m.size_vram), sizeGB: bytesToGB(m.size) };
        }), null);
    });
}

function kindFromCaps(caps) {
    caps = caps || [];
    if (caps.indexOf("vision") >= 0) return "vision";
    return "chat";
}
function bytesToGB(b) { return Math.round(((b || 0) / 1e9) * 100) / 100; }
function parseParams(s) {
    if (!s) return 0;
    var n = parseFloat(s); if (isNaN(n)) return 0;
    if (/[bB]/.test(s)) return n; if (/[mM]/.test(s)) return n / 1000; return n;
}

// ---------------------------------------------------------------------------
// Ollama model download (POST /api/pull, NDJSON progress)
// cb { onProgress(status, completed, total), onDone, onError } ; returns xhr
// ---------------------------------------------------------------------------
function pull(name, base, cb) {
    if (!net) { cb.onError("network layer not available"); return { abort: function () {} } }
    var buf = "", done = false, status = 0;
    return net.stream(["POST", base + "/api/pull", JSON.stringify({ name: name, stream: true }), "300"], {
        onStatus: function (s) { status = s; },
        onData: function (chunk) {
            buf += chunk;
            var lines = buf.split("\n"); buf = lines.pop();
            for (var i = 0; i < lines.length; i++) {
                var line = lines[i].trim(); if (line === "") continue;
                var j; try { j = JSON.parse(line); } catch (e) { continue; }
                if (j.error) { if (!done) { done = true; cb.onError(j.error); } return; }
                if (j.status) cb.onProgress(j.status, j.completed || 0, j.total || 0);
                if (j.status === "success") { if (!done) { done = true; cb.onDone(); } return; }
            }
        },
        onDone: function (code, err) {
            if (done) return;
            done = true;
            if (code === 0 && status >= 200 && status < 300) cb.onDone();
            else cb.onError(err || ("HTTP " + status));
        }
    });
}

// ---------------------------------------------------------------------------
// load / unload (ollama keep_alive; llama.cpp model is fixed per server)
// ---------------------------------------------------------------------------
function load(backend, base, model, keepAlive, cb) {
    if (backend !== "ollama") { cb(true, null); return; }
    // warm the model; empty prompt just loads it
    http("POST", base + "/api/generate",
         { model: model, prompt: "", keep_alive: keepAlive || "10m", stream: false },
         function (ok, status, text, err) { cb(ok, err); }, 120000);
}
function unload(backend, base, model, cb) {
    if (backend !== "ollama") { cb(true, null); return; }
    http("POST", base + "/api/generate",
         { model: model, prompt: "", keep_alive: 0, stream: false },
         function (ok, status, text, err) { cb(ok, err); }, 30000);
}

// ---------------------------------------------------------------------------
// streaming chat. messages: [{role, content}]. opts { temperature, numPredict,
//   think, system }. cb { onToken(text), onThinking(text), onStat(stat),
//   onDone(full), onError(msg) } ; returns xhr (call .abort()).
// ---------------------------------------------------------------------------
function chatStream(backend, base, model, messages, opts, cb) {
    opts = opts || {};
    var msgs = [];
    if (opts.system) msgs.push({ role: "system", content: opts.system });
    for (var i = 0; i < messages.length; i++) msgs.push(messages[i]);

    var url, body;
    if (backend === "ollama") {
        url = base + "/api/chat";
        body = {
            model: model, messages: msgs, stream: true,
            think: opts.think === true,
            options: { temperature: opts.temperature != null ? opts.temperature : 0.7 }
        };
        if (opts.numPredict) body.options.num_predict = opts.numPredict;
        if (opts.numCtx) body.options.num_ctx = opts.numCtx;
    } else {
        url = base + "/v1/chat/completions";
        body = {
            model: model, messages: msgs, stream: true,
            temperature: opts.temperature != null ? opts.temperature : 0.7
        };
        if (opts.numPredict) body.max_tokens = opts.numPredict;
    }

    if (!net) { cb.onError("network layer not available"); return { abort: function () {} } }
    var buf = "", full = "", done = false, status = 0, errText = "";
    function finishDone() { if (done) return; done = true; cb.onDone(full); }
    function finishErr(m) { if (done) return; done = true; cb.onError(m); }

    function onData(chunk) {
        if (status >= 400) { errText += chunk; return; }
        buf += chunk;

        // SSE frames are separated by blank lines; NDJSON by newlines. Splitting
        // on newlines and stripping a leading "data:" handles both.
        var lines = buf.split("\n"); buf = lines.pop();
        for (var n = 0; n < lines.length; n++) {
            var line = lines[n].trim();
            if (line === "") continue;
            if (line.indexOf("data:") === 0) line = line.slice(5).trim();
            if (line === "[DONE]") { finishDone(); return; }
            if (line.indexOf("event:") === 0) continue;
            var j; try { j = JSON.parse(line); } catch (e) { continue; }

            if (j.error) { finishErr(typeof j.error === "string" ? j.error : (j.error.message || "error")); return; }

            if (backend === "ollama") {
                var msg = j.message || {};
                if (msg.thinking) cb.onThinking(msg.thinking);
                if (msg.content) { full += msg.content; cb.onToken(msg.content); }
                if (j.done) {
                    if (cb.onStat) cb.onStat({
                        evalCount: j.eval_count || 0, evalDuration: j.eval_duration || 0,
                        promptEvalCount: j.prompt_eval_count || 0, totalDuration: j.total_duration || 0,
                        loadDuration: j.load_duration || 0
                    });
                    finishDone(); return;
                }
            } else {
                var choices = j.choices || [];
                for (var c = 0; c < choices.length; c++) {
                    var delta = choices[c].delta || {};
                    if (delta.reasoning_content) cb.onThinking(delta.reasoning_content);
                    if (delta.content) { full += delta.content; cb.onToken(delta.content); }
                    if (choices[c].finish_reason) { finishDone(); return; }
                }
            }
        }
    }

    return net.stream(["POST", url, JSON.stringify(body), "300"], {
        onStatus: function (s) { status = s; },
        onData: onData,
        onDone: function (code, err) {
            if (done) return;
            if (code === 0 && status >= 200 && status < 300) finishDone();
            else finishErr(err || errText.slice(0, 300) || ("HTTP " + status));
        }
    });
}

// ---------------------------------------------------------------------------
// FILE ACCESS (OpenCode-style; read-only). Path safety + sensitive exclusion.
// Actual reading is done by QML calling helper/read-context.sh on allowed paths.
// ---------------------------------------------------------------------------
var SENSITIVE = [
    "/.ssh/", "/.gnupg/", "/.aws/", "/.kube/", "/.password-store/",
    "/.config/keyring", "/.local/share/keyrings/", "/.mozilla/", "/.config/google-chrome",
    ".env", "id_rsa", "id_ed25519", "id_ecdsa", ".pem", ".key", ".p12", ".pfx",
    "shadow", "/etc/sudoers", ".npmrc", ".pypirc", ".netrc", "credentials", "secret"
];

function isSensitive(path) {
    var p = String(path).toLowerCase();
    for (var i = 0; i < SENSITIVE.length; i++) if (p.indexOf(SENSITIVE[i]) >= 0) return true;
    return false;
}

// scope: "off" | "workspace" | "ask" | "home"; explicit attachments are always
// allowed (the user added them), but sensitive paths are always denied.
function isPathAllowed(path, scope, workspace, home, explicitlyAttached) {
    if (!path) return false;
    if (isSensitive(path)) return false;
    if (explicitlyAttached) return true;
    if (scope === "off") return false;
    if (scope === "home") return home ? pathUnder(path, home) : true;
    // workspace (+ "ask" handled by caller before reading)
    var ws = workspace || [];
    for (var i = 0; i < ws.length; i++) {
        var w = ws[i]; if (!w.granted) continue;
        if (path === w.path || pathUnder(path, w.path)) return true;
    }
    return false;
}

function pathUnder(child, parent) {
    if (!parent) return false;
    var c = norm(child), p = norm(parent);
    if (c === p) return true;
    return c.indexOf(p.endsWith("/") ? p : p + "/") === 0;
}
function norm(p) { return String(p).replace(/\/+$/, ""); }

// system prompt: what it can read + whether it may EDIT (editMode off|ask|allow)
function contextNote(scope, count, editMode) {
    var base = "You are a helpful assistant running locally. You cannot run shell commands.";
    if (scope === "off") return base + " You have NO access to the user's FILES (only pasted text), BUT you still have the separate callable system/utility tools when they are enabled -- use them when asked.";
    var read = base + " The user has granted access to files/folders; relevant contents are included below when available. " + count + " context source(s) attached this turn.";
    if (editMode === "off" || !editMode)
        return read + " READ-ONLY: you cannot modify files.";
    var edit = " EDITING IS ENABLED inside granted folders: use `edit_file` (exact old->new string replacement) or `write_file` (full contents) to modify/create files. ";
    if (editMode === "ask") edit += "Every change is shown to the user for approval before it is applied; do not claim a change until it succeeds.";
    else edit += "Changes inside granted folders are applied; sensitive paths and anything outside granted folders are refused.";
    edit += " Never edit files outside granted folders; never touch sensitive files; existing files are backed up to .localllm-bak.";
    return read + edit;
}

// stricter check for WRITES: must be inside a granted workspace item, not sensitive
function isWriteAllowed(path, editMode, scope, workspace) {
    if (!editMode || editMode === "off") return false;
    if (!path) return false;
    if (isSensitive(path)) return false;
    if (scope === "off") return false;
    if (/(^|\/)\.git(\/|$)/.test(String(path))) return false;   // never edit VCS internals
    var ws = workspace || [];
    for (var i = 0; i < ws.length; i++) {
        var w = ws[i]; if (!w.granted) continue;
        if (path === w.path || pathUnder(path, w.path)) return true;
    }
    return false;   // writing requires a granted folder; 'home' is read-only for edits
}

// ---------------------------------------------------------------------------
// non-streaming chat (used for tool-calling rounds + final answer in agent mode)
// cb({ content, thinking, toolCalls, error })
// toolCall: { name, arguments(obj), id }
// ---------------------------------------------------------------------------
function chatOnce(backend, base, model, messages, tools, opts, cb) {
    opts = opts || {};
    var msgs = [];
    if (opts.system) msgs.push({ role: "system", content: opts.system });
    for (var i = 0; i < messages.length; i++) msgs.push(messages[i]);

    var url, body;
    if (backend === "ollama") {
        url = base + "/api/chat";
        body = { model: model, messages: msgs, stream: false, think: opts.think === true,
                 options: { temperature: opts.temperature != null ? opts.temperature : 0.7 } };
        if (opts.numPredict) body.options.num_predict = opts.numPredict;
        if (opts.numCtx) body.options.num_ctx = opts.numCtx;
        if (tools && tools.length) body.tools = tools;
    } else {
        url = base + "/v1/chat/completions";
        body = { model: model, messages: msgs, stream: false,
                 temperature: opts.temperature != null ? opts.temperature : 0.7 };
        if (tools && tools.length) body.tools = tools;
    }

    http("POST", url, body, function (ok, status, text, err) {
        if (!ok) { cb({ error: (err || ("HTTP " + status)) + ": " + String(text || "").slice(0, 600) }); return; }
        var j; try { j = JSON.parse(text || "{}"); } catch (e) { cb({ error: "bad json" }); return; }
        if (j.error) { cb({ error: typeof j.error === "string" ? j.error : (j.error.message || "error") }); return; }

        var content = "", thinking = "", toolCalls = [];
        if (backend === "ollama") {
            var msg = j.message || {};
            content = msg.content || ""; thinking = msg.thinking || "";
            var tc = msg.tool_calls || [];
            for (var a = 0; a < tc.length; a++) {
                var fn = tc[a].function || {};
                toolCalls.push({ name: fn.name, arguments: parseArgs(fn.arguments), id: tc[a].id || ("call_" + a) });
            }
        } else {
            var ch = (j.choices && j.choices[0] && j.choices[0].message) || {};
            content = ch.content || ""; thinking = ch.reasoning_content || "";
            var tc2 = ch.tool_calls || [];
            for (var b = 0; b < tc2.length; b++) {
                var f2 = tc2[b].function || {};
                toolCalls.push({ name: f2.name, arguments: parseArgs(f2.arguments), id: tc2[b].id || ("call_" + b) });
            }
        }
        cb({ content: content, thinking: thinking, toolCalls: toolCalls, error: null });
    }, 300000);
}

function parseArgs(a) {
    if (a == null) return {};
    if (typeof a === "object") return a;
    try { return JSON.parse(a); } catch (e) { return {}; }
}

// EDITING tools advertised to the model when editMode != off (still scoped +
// permission-gated + sensitive-denied + backed up). NOT shell.
var TOOLS_EDIT = [
    { type: "function", function: {
        name: "write_file",
        description: "Create or OVERWRITE a text file inside a granted folder with full contents. Existing file is backed up to .localllm-bak.",
        parameters: { type: "object", properties: {
            path: { type: "string", description: "absolute path inside a granted folder" },
            content: { type: "string", description: "full new file contents" }
        }, required: ["path", "content"] } } },
    { type: "function", function: {
        name: "edit_file",
        description: "Replace an exact substring in a file inside a granted folder. `old_string` must match exactly once. File is backed up to .localllm-bak.",
        parameters: { type: "object", properties: {
            path: { type: "string" },
            old_string: { type: "string", description: "exact text to find (must occur exactly once)" },
            new_string: { type: "string", description: "replacement text" }
        }, required: ["path", "old_string", "new_string"] } } },
    { type: "function", function: {
        name: "create_directory",
        description: "Create a directory (mkdir -p) inside a granted folder.",
        parameters: { type: "object", properties: { path: { type: "string" } }, required: ["path"] } } }
];

// read-only agent tools advertised to the model
var TOOLS = [
    { type: "function", function: {
        name: "read_file",
        description: "Read the full text of a UTF-8 file from disk (read-only). Sensitive files are refused.",
        parameters: { type: "object", properties: { path: { type: "string", description: "absolute path" } }, required: ["path"] } } },
    { type: "function", function: {
        name: "list_directory",
        description: "List files and subdirectories in a directory (read-only).",
        parameters: { type: "object", properties: { path: { type: "string", description: "absolute path" } }, required: ["path"] } } },
    { type: "function", function: {
        name: "read_directory",
        description: "Read a directory's files as text, bounded (read-only).",
        parameters: { type: "object", properties: { path: { type: "string", description: "absolute path" } }, required: ["path"] } } },
    { type: "function", function: {
        name: "search_files",
        description: "Find files whose name matches a glob under a directory (read-only).",
        parameters: { type: "object", properties: { path: { type: "string" }, pattern: { type: "string", description: "glob, e.g. *.qml" } }, required: ["path", "pattern"] } } }
];

// ---------------------------------------------------------------------------
// OS / desktop tools (Aequalyn integration). Reads are plain; actions are
// permission-gated in QML (default: ask), never root, validated before running.
// ---------------------------------------------------------------------------
var TOOLS_OS_READ = [
    { type: "function", function: {
        name: "list_webapps",
        description: "List installed Aequalyn web apps (own-window websites).",
        parameters: { type: "object", properties: {}, required: [] } } },
    { type: "function", function: {
        name: "list_applications",
        description: "List installed desktop applications (id, name, command). Use the id with open_application.",
        parameters: { type: "object", properties: {}, required: [] } } },
    { type: "function", function: {
        name: "list_plugins",
        description: "List Aequalyn shell plugins and which are enabled. Use ids with set_plugin.",
        parameters: { type: "object", properties: {}, required: [] } } },
    { type: "function", function: {
        name: "list_wallpapers",
        description: "list installed wallpapers / active wallpaper status.",
        parameters: { type: "object", properties: {}, required: [] } } },
    { type: "function", function: {
        name: "list_themes",
        description: "list installed Aequalyn folder themes and the active one.",
        parameters: { type: "object", properties: {}, required: [] } } },
    { type: "function", function: {
        name: "web_search",
        description: "Search the public web. Returns title, URL and snippet. Then use read_website to open a result.",
        parameters: { type: "object", properties: { query: { type: "string" } }, required: ["query"] } } },
    { type: "function", function: {
        name: "read_website",
        description: "Fetch a public http(s) page and return its readable text (scripts/ads removed). Use it to read/search results or news links.",
        parameters: { type: "object", properties: { url: { type: "string" } }, required: ["url"] } } },
    { type: "function", function: {
        name: "local_news",
        description: "Headlines + summaries from LOCAL news RSS sources, chosen from the user's timezone/locale or a country code (RO, US, GB, DE...). Use it to summarize local news.",
        parameters: { type: "object", properties: { region: { type: "string", description: "country code or 'auto'; omit for the user's configured region" } }, required: [] } } },
    { type: "function", function: {
        name: "news_sources",
        description: "List the configured local-news RSS feeds (built-in by location + user's own news-feeds.json).",
        parameters: { type: "object", properties: {}, required: [] } } },
    { type: "function", function: {
        name: "git_status",
        description: "Read-only git status of a local repository.",
        parameters: { type: "object", properties: { path: { type: "string" } }, required: ["path"] } } },
    { type: "function", function: {
        name: "list_windows",
        description: "List currently open Hyprland windows (class + title). Use it to VERIFY that an app/website/web app actually opened.",
        parameters: { type: "object", properties: {}, required: [] } } },
    { type: "function", function: {
        name: "system_report",
        description: "Overall system report: OS, CPU, RAM, disk, GPU, top processes, session.",
        parameters: { type: "object", properties: {}, required: [] } } },
    { type: "function", function: {
        name: "cpu_usage",
        description: "CPU model, core count, load average and top CPU processes.",
        parameters: { type: "object", properties: {}, required: [] } } },
    { type: "function", function: {
        name: "memory_usage",
        description: "RAM/swap usage and top memory processes.",
        parameters: { type: "object", properties: {}, required: [] } } },
    { type: "function", function: {
        name: "disk_usage",
        description: "Disk usage per filesystem and largest home directories.",
        parameters: { type: "object", properties: {}, required: [] } } }
];

var TOOLS_OS_ACTION = [
    { type: "function", function: {
        name: "open_website",
        description: "Open an http(s) website in your default browser / web app window.",
        parameters: { type: "object", properties: { url: { type: "string" } }, required: ["url"] } } },
    { type: "function", function: {
        name: "open_webapp",
        description: "Launch an installed Aequalyn web app by slug or name (see list_webapps).",
        parameters: { type: "object", properties: { name: { type: "string" } }, required: ["name"] } } },
    { type: "function", function: {
        name: "open_application",
        description: "Launch an installed application by its desktop id or name (see list_applications).",
        parameters: { type: "object", properties: { name: { type: "string" } }, required: ["name"] } } },
    { type: "function", function: {
        name: "set_plugin",
        description: "Enable or disable an Aequalyn shell plugin by id (see list_plugins).",
        parameters: { type: "object", properties: { id: { type: "string" }, enabled: { type: "boolean" } }, required: ["id", "enabled"] } } },
    { type: "function", function: {
        name: "set_wallpaper",
        description: "Set the desktop wallpaper to an existing image file (see list_wallpapers).",
        parameters: { type: "object", properties: { path: { type: "string" } }, required: ["path"] } } },
    { type: "function", function: {
        name: "git_clone",
        description: "Clone an https: git repository into a new directory under the user's home (or a granted folder). Never overwrites an existing path.",
        parameters: { type: "object", properties: {
            url: { type: "string", description: "https:// git URL" },
            dest: { type: "string", description: "optional destination directory; defaults to ~/Projects/<repo>" }
        }, required: ["url"] } } },
    { type: "function", function: {
        name: "set_theme",
        description: "Activate an installed Aequalyn folder theme by id (see list_themes).",
        parameters: { type: "object", properties: { id: { type: "string" } }, required: ["id"] } } }
];

// note used in the system prompt
var OS_NOTE = "IMPORTANT: you HAVE callable tools (not shell commands): use them by calling their function. " +
  "The model itself runs locally; web_search / read_website / local_news deliberately fetch public pages from the network only when called. Never claim you browsed unless the tool returned content. " + "You can also read system state (CPU/RAM/disk/GPU, list applications, web apps, plugins, wallpapers, themes) with read-only tools, and launch apps/websites or change plugins/wallpaper/theme with action tools. Actions are shown for approval unless allowed. Never claim an action succeeded unless its tool says so.";

function safeHttpUrl(u) {
    if (!u) return false;
    try {
        var s = String(u).trim();
        return /^https?:\/\//i.test(s);
    } catch (e) { return false; }
}

function safeGitUrl(u) {
    var s = String(u || "").trim();
    if (!/^https:\/\//i.test(s)) return false;
    if (/[\s;&|`$<>\\]/.test(s)) return false;   // no shell metacharacters
    return true;
}

// ---------------------------------------------------------------------------
// OpenCode CLI helpers (the local service requires auth; `opencode api` knows it)
// ---------------------------------------------------------------------------
function ocInfo(text) {
    try { var j = JSON.parse(text || "{}"); var d = j.data || j; return d.version || ""; } catch (e) { return ""; }
}

// GET /api/model -> [{ id:"providerID/modelID", name, family, ... }]
function ocModels(text) {
    var out = [];
    try {
        var j = JSON.parse(text || "{}"), arr = j.data || [];
        for (var i = 0; i < arr.length; i++) {
            var m = arr[i], pid = m.providerID || "opencode", mid = m.modelID || m.id || "";
            out.push({
                id: pid + "/" + mid, name: (m.name || mid) + "  (" + pid + ")",
                sizeGB: 0, quant: "", family: pid, paramsB: 0,
                contextK: m.limit && m.limit.context ? Math.round(m.limit.context / 1024) : 0,
                kind: (m.capabilities && m.capabilities.input && m.capabilities.input.indexOf("image") >= 0) ? "vision" : "chat",
                source: "opencode", providerID: pid, modelID: mid
            });
        }
    } catch (e) {}
    return out;
}

// GET /api/session/{id}/message -> arrays are NEWEST FIRST. Only turn
// messages newer than `afterId` (the last id before the prompt) are ours.
function ocLastMessageId(text) {
    try { var a = JSON.parse(text || "{}").data || []; return a.length ? (a[0].id || "") : ""; } catch (e) { return ""; }
}
function ocMessages(text, afterId) {
    var res = { text: "", thinking: "", tools: [], done: false };
    try {
        var arr = JSON.parse(text || "{}").data || [];
        var end = arr.length, foundAfter = !afterId;
        if (afterId) {
            for (var k = 0; k < arr.length; k++) if (arr[k].id === afterId) { end = k; foundAfter = true; break }
        }
        // Baseline aged out of this page (very long session): nothing here is
        // provably this turn's, so report nothing yet instead of replaying history.
        if (!foundAfter) return res;
        var fresh = arr.slice(0, end);           // newer than the baseline
        // `idle` at the head of the fresh slice means this turn finished
        for (var d = 0; d < fresh.length; d++) if (fresh[d].type === "idle") res.done = true;
        // gather this turn's assistants in chronological order (array is newest first)
        var turns = [];
        for (var i = 0; i < fresh.length; i++) if (fresh[i] && fresh[i].type === "assistant") turns.push(fresh[i])
        for (var a = turns.length - 1; a >= 0; a--) {
            var parts = turns[a].content || [];
            for (var p = 0; p < parts.length; p++) {
                var c = parts[p];
                if (c.type === "text" && c.text) res.text += c.text;
                else if (c.type === "reasoning" && c.text) res.thinking += c.text;
                else if (c.type === "tool") res.tools.push({ name: c.tool || c.name || "tool", state: c.state || "" });
            }
        }
        if (turns.length && turns[0].finish === "error") { res.done = true; res.text = res.text || "(error)"; }
    } catch (e) {}
    return res;
}

function ocSessionId(text) {
    try { return (JSON.parse(text || "{}").data || {}).id || ""; } catch (e) { return ""; }
}

// OpenCode asks the user through forms / permission requests. Surface them.
function ocForms(text) {
    var out = [];
    try {
        var arr = JSON.parse(text || "{}").data || [];
        for (var i = 0; i < arr.length; i++) {
            var f = arr[i], fields = [];
            var fs = f.fields || [];
            for (var j = 0; j < fs.length; j++) {
                var x = fs[j], opts = [];
                var os = x.options || [];
                for (var k = 0; k < os.length; k++)
                    opts.push({ value: os[k].value || "", label: os[k].label || "", description: os[k].description || "" })
                fields.push({ key: x.key || "", title: x.title || x.key || "", description: x.description || "",
                              type: x.type || "string", options: opts,
                              default: x.default != null ? String(x.default) : "" })
            }
            out.push({ id: f.id || "", title: f.title || "Question", fields: fields })
        }
    } catch (e) {}
    return out;
}

function ocPermissions(text) {
    var out = [];
    try {
        var arr = JSON.parse(text || "{}").data || [];
        for (var i = 0; i < arr.length; i++) {
            var p = arr[i];
            out.push({ id: p.id || "", action: p.action || "", resources: (p.resources || []).join(", "),
                       message: p.message || "" })
        }
    } catch (e) {}
    return out;
}
