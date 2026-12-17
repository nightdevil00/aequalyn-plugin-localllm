# Local LLM models

Load a local GGUF model from the Aequalyn bar, then chat with it in OpenCode.
Inference stays on this machine (`127.0.0.1:8080`, llama.cpp). The plugin
itself makes no network requests; downloading models is a separate, manual
`llama-load download` step (see Wiring).

This is a `screen` (full-access) plugin: it runs inside the shell as you, so
it can start `llama-server` and open a terminal for OpenCode. The Store
badges it **Full access** for exactly that reason. What it runs is in plain
sight below and in `bin/llama-load`.

## What it does

- A chip on the right of the bar shows the loaded model's short name
  (or `LLM` when nothing is loaded, `Loading…` while one loads). It hides
  itself while `~/Models` has no models.
- Clicking it opens its panel: what is loaded now, a **Wire into OpenCode**
  toggle, **Chat in OpenCode**, and every model in `~/Models` (size, quant,
  vision projector, RAM-fit warning). Click a model to load it — loading
  replaces whatever is running, waits until the server answers, then wires
  it in (below). Click the loaded model, or Unload, to stop it.
  Keyboard works too: ↑/↓ move, Enter loads/unloads, Esc closes.
- Right-click on the chip unloads (or loads the default model), middle-click
  chats. Drag the chip to move it, or off the bar to remove it, like any widget.

## Wiring into OpenCode

This is the point of the plugin: after loading a model from the bar, a plain
`opencode` run starts on that model — no `/models` picking, no `--model`
flag (the OpenCode TUI has none; the config default is the mechanism).

On load, the plugin runs `llama-load wire-opencode <alias>`, which sets
`"model": "llama/<id>"` in `~/.config/opencode/opencode.jsonc`. On unload it
clears that key again — but only if it still points at a `llama/*` model, so
a default you set yourself by hand is never removed. **Chat in OpenCode**
always wires the loaded model, then opens OpenCode in your terminal
(`xdg-terminal-exec`, falling back to kitty/foot/alacritty/ghostty/wezterm).

Turning the panel's **Wire into OpenCode** toggle off keeps loading
server-only (the choice is kept in `~/.local/state/aequalyn/localllm/wire`).

The OpenCode side is a small plugin (`wiring/opencode-plugin/`) that registers
a dynamic `llama` provider whose models are whatever `*.gguf` files are in
`~/Models`, plus `llama_load_model` / `llama_unload_model` /
`llama_list_models` / `llama_server_status` tools for the agent to call.

## Requirements

- Aequalyn shell (tested on the Hyprland variant).
- Latest llama.cpp built with Vulkan (any backend works; the loader just
  calls `llama-server`/`llama-cli`/`llama-bench`). The wiring installer
  prints build commands when it cannot find them.
- Models in `~/Models` (changeable in `~/.config/llama-load/config.json`,
  key `models_dir`). Per model, two optional siblings are picked up
  automatically: a vision projector (`<prefix>.mmproj-*.gguf`) and a chat
  template (`<model>.gguf.chat-template.jinja`).
- OpenCode (optional — the bar loading works without it).
- `python3` and `curl` for the loader CLI. A terminal (`xdg-terminal-exec`,
  kitty, foot, alacritty, ghostty or wezterm) for the chat button.

## Install

Via the Store: install **Local LLM models**, tick the full-access trust box,
and the widget appears on the right of the bar. Then run the wiring
installer from a clone of this repo (below) — the plugin's own
`bin/llama-load` already works for bar loading, but the OpenCode wiring and
the `llama-load` terminal commands need the copies in `~/.local/bin` and
`~/.config/opencode/`.

By hand:

```bash
git clone https://github.com/nightdevil00/aequalyn-plugin-localllm
cp -r aequalyn-plugin-localllm ~/.local/share/aequalyn/plugins/localllm
qs ipc call plugins rescan
# enable it in Settings -> Plugins (or: qs ipc call aequalyn plugin localllm on)
./aequalyn-plugin-localllm/wiring/install.sh          # add --dry-run to preview
```

`wiring/install.sh` installs `bin/llama-load` to `~/.local/bin/llama-load`,
the OpenCode plugin to `~/.config/opencode/plugins/local-llama/`, a loader
config template to `~/.config/llama-load/config.json` (only if absent), and
the `llama-server` systemd user unit (not enabled). If you already have an
`opencode.jsonc`, it prints the snippet to merge instead of editing your
file for you — see `wiring/opencode.jsonc.example`.

## Usage

```bash
llama-load list                       # models in ~/Models (+ RAM fit)
llama-load start <model-substring> -d # load (replaces any running server)
llama-load stop                       # unload
llama-load status                     # pid, model, health, wired default
llama-load chat <model>               # llama-cli in the terminal window
llama-load bench <model>              # llama-bench throughput
llama-load download <hf-owner/repo> <file.gguf>   # resumable, into ~/Models
llama-load wire-opencode <model|off>  # set/clear OpenCode's default model
llama-load launch-opencode            # wire + open OpenCode in a terminal
llama-load update                     # git pull + rebuild latest llama.cpp
```

From the shell: `qs ipc call localllm load <model|substring>`,
`qs ipc call localllm unload`, `qs ipc call localllm chat`,
`qs ipc call localllm refresh`, `qs ipc call bar popup localllm`.

Loader defaults live in `~/.config/llama-load/config.json` (models dir,
default model, host/port, context size, GPU layers). Big models: pass a
smaller context when loading, e.g. from the terminal
`llama-load start <model> -d -c 8192`, and unload before heavy multitasking
on a 30 GiB machine — a 20 GiB model leaves little room next to the desktop.

Optional, a server that follows you at login instead of the bar loads:
`systemctl --user enable --now llama-server.service` (edit
`~/.config/llama-load/config.json` for which model it serves).

## Uninstall

Disable the plugin in Settings → Plugins and delete
`~/.local/share/aequalyn/plugins/localllm`. To remove the wiring too:
`llama-load wire-opencode off`, delete `~/.local/bin/llama-load`,
`~/.config/opencode/plugins/local-llama/`, the `local-llama` entry in your
`opencode.jsonc`, and `systemctl --user disable --now llama-server.service`.
Your models in `~/Models` are untouched.

## Files

- `plugin.json`, `LocalLlama.qml` (entry), `LocalLlamaService.qml` (state and
  actions), `LocalLlamaHost.qml`, `Llama.qml` (bar widget),
  `LlamaQuick.qml` (its panel), `Preview.qml`, `DefaultTheme.qml`, `qmldir`
- `bin/llama-load` — the universal GGUF loader CLI the plugin drives
- `wiring/` — OpenCode plugin, config examples, systemd unit, `install.sh`
