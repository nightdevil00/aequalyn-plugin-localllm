# Local LLM

A GUI chat window for models you already run locally: **Ollama**, **llama.cpp**
or **OpenCode**. Inference stays on this machine (`127.0.0.1`); web, news and
git tools use the network only when you ask for them.

This plugin runs **boxed**: its own process behind Aequalyn's watchdog wall,
with a bar widget drawn over its slot. The wall lets through only what
`plugin.json` declares — the network, and read/write in `~/Projects`,
`~/Documents`, `~/Desktop` and `~/Downloads`, read-only in `~/models` and
`~/.ollama/models` (the GGUF scan), read-only in `~/.config/opencode` (so the
OpenCode backend can use the providers and logins you already configured
there), plus its own state folder. Nothing else of your home is visible to it,
and sensitive paths are refused in code on top of that.

## Before you start

The model servers are yours and stay yours: this plugin never starts a model
server inside its wall. Install a backend yourself with your package manager
(or use OpenCode, which needs no extra service), then:

- **Ollama** — the window's Start button asks Aequalyn's root gate to start
  this machine's `ollama` systemd service (the gate window names the exact
  command, and nothing runs as root until you approve it), or start it
  yourself with `systemctl start ollama`.
- **llama.cpp** — Start in the window asks the root gate to start your
  `llama-server` user service (`systemctl --user start llama-server.service`,
  run as you). It serves the model in its ExecStart — point `-m` at the
  GGUF you want (for a model Ollama downloaded, link its blob into
  `~/models` and point `-m` there). Already running your own llama-server?
  Start connects to it on 127.0.0.1:8080 instead, and Stop only stops the
  user service.
- **OpenCode** — nothing extra; its service and your configured
  providers/models are used as OpenCode itself manages them. The service
  runs inside this plugin's wall (the service plus its CLI calls peak well
  past the default 512MB), so raise the plugin's RAM budget or the watchdog
  will restart it when the service starts: in
  `~/.config/aequalyn/watchdog.json` put
  `{"pluginRamMbById": {"localllm": 2048}}` and restart the supervisor
  (`aequalyn-watchdog stop && aequalyn-watchdog start`).

The only root actions this plugin declares are installing Ollama/llama.cpp,
starting/stopping/enabling/disabling the Ollama systemd service, and
starting/stopping your llama-server user service; each runs only after
you approve it in the root-gate window. File editing
(when enabled) writes only inside folders you grant that the wall also lets
it change, with a backup first.

- `Super + Shift + A` — toggle the window
- bar robot icon — toggle the window
- `aequalyn-watchdog plugin-call localllm toggle` — toggle (for keybinds)
- `aequalyn-watchdog status` — the plugin's process, RAM and failure count

`Super + Shift + A` is the suggested binding, not one a Store plugin can set
itself: bind `aequalyn-watchdog plugin-call localllm toggle` in your
compositor's config (Hyprland: `keybinds.lua` or `user.lua`; niri:
`user-keys.kdl`) if you want it.

## What it does

- Chat with streaming answers, thinking tokens, stop, history and multiple
  saved sessions.
- Hardware scan and model suggestions so you can pick a model that fits.
- Attach files/folders by path (Files page), or grant a workspace and let the
  model read it through scoped, read-only tools. Sensitive paths are always
  refused, and behind the wall only the declared folders exist at all.
- Optional editing and desktop actions, both **ask** by default. From inside
  the wall the model cannot launch apps or change desktop settings (those
  would run in its empty sandbox home); reads, system reports and `git clone`
  into a declared folder still work.
- Web search, website reading, local news and read-only git status — opt-in.

Everything follows the shell theme: the window and the bar widget take their
colours from the current palette.

## State

Settings and chats live in `~/.local/state/aequalyn/localllm/`. The plugin
never touches the shell's registries, rc files or compositor config.
