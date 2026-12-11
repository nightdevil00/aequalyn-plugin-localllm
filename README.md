# Local LLM

A GUI chat window for models you already run locally: **Ollama**, **llama.cpp**
or **OpenCode**. Inference stays on this machine (`127.0.0.1`); web, news and
git tools use the network only when you ask for them.

## Before you start

Install and start a backend yourself with your package manager (or use
OpenCode, which needs no extra service). The only root actions this plugin
declares are installing Ollama/llama.cpp and starting, stopping, enabling or
disabling the Ollama systemd service; each runs only after you approve it in
Aequalyn's root-gate window, which names the exact command. File editing
(when enabled) writes only inside folders you grant, backing up first.

- `Super + Shift + A` — toggle the window
- bar robot icon — toggle the window
- `qs ipc call localllm toggle` — toggle
- `qs ipc call localllm status` — `running` / `stopped`

`Super + Shift + A` is the suggested binding, not one a Store plugin can set
itself: bind `qs ipc call localllm toggle` in your compositor's config
(Hyprland: `keybinds.lua` or `user.lua`; niri: `user-keys.kdl`) if you want it.

## What it does

- Chat with streaming answers, thinking tokens, stop, history and multiple
  saved sessions.
- Hardware scan and model suggestions so you can pick a model that fits.
- Attach files/folders, or grant a workspace and let the model read it through
  scoped, read-only tools. Sensitive paths are always refused.
- Optional editing and desktop actions, both **ask** by default.
- Web search, website reading, local news and read-only git status — opt-in.

Everything follows the shell theme: the window and the bar widget take their
colours from the current palette.

## State

Settings and chats live in `~/.local/state/aequalyn/localllm/`. The plugin
never touches the shell's registries, rc files or Hyprland config.
