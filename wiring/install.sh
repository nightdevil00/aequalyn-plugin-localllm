#!/usr/bin/env bash
# Wiring installer for the Local LLM models plugin: the llama-load CLI, the
# OpenCode plugin (dynamic `llama` provider), the loader config template and
# the systemd user unit. It does not build llama.cpp or download models, and
# it does not edit an existing opencode.jsonc (it prints the snippet instead).
set -euo pipefail

DRY=0
[ "${1:-}" = "--dry-run" ] && DRY=1
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CFG="$HOME/.config/opencode/opencode.jsonc"
[ -f "$CFG" ] || CFG="$HOME/.config/opencode/opencode.json"

run() {
  if [ "$DRY" = 1 ]; then echo "+ $*"; else echo "+ $*"; "$@"; fi
}

run mkdir -p "$HOME/.local/bin" "$HOME/.config/opencode/plugins/local-llama" \
  "$HOME/.config/llama-load" "$HOME/.config/systemd/user"

run install -m 0755 "$ROOT/bin/llama-load" "$HOME/.local/bin/llama-load"

run cp "$ROOT/wiring/opencode-plugin/package.json" \
       "$ROOT/wiring/opencode-plugin/index.ts" \
       "$HOME/.config/opencode/plugins/local-llama/"

if [ -f "$HOME/.config/llama-load/config.json" ]; then
  echo "keep existing ~/.config/llama-load/config.json"
else
  run cp "$ROOT/wiring/llama-load-config.json" "$HOME/.config/llama-load/config.json"
fi

run cp "$ROOT/wiring/llama-server.service" "$HOME/.config/systemd/user/llama-server.service"
if [ "$DRY" = 0 ]; then
  systemctl --user daemon-reload 2>/dev/null || true
fi

# OpenCode config: create a minimal one only when there is none at all.
if [ ! -f "$CFG" ]; then
  if [ "$DRY" = 1 ]; then
    echo "+ create $CFG with the local-llama plugin registered"
  else
    mkdir -p "$(dirname "$CFG")"
    cat > "$CFG" <<'EOF'
{
  "$schema": "https://opencode.ai/config.json",
  "plugins": [
    {
      "package": "/home/mihai/.config/opencode/plugins/local-llama",
      "options": {
        "modelsDir": "/home/mihai/Models",
        "loader": "/home/mihai/.local/bin/llama-load",
        "host": "127.0.0.1",
        "port": 8080
      }
    }
  ]
}
EOF
    echo "created $CFG (adjust the home path above if your home is not /home/mihai)"
  fi
elif grep -q "local-llama" "$CFG"; then
  echo "opencode config already registers local-llama: $CFG"
else
  echo "Add this to $CFG (merge the plugins entry; see wiring/opencode.jsonc.example):"
  cat "$ROOT/wiring/opencode.jsonc.example"
  run cp "$ROOT/wiring/opencode.jsonc.example" "$HOME/.config/opencode/opencode.local-llama.example.jsonc"
fi

echo
echo "Next steps:"
if ! command -v llama-cli >/dev/null 2>&1 && [ ! -x "$HOME/llama.cpp/build/bin/llama-cli" ]; then
  echo "  * Build latest llama.cpp (Vulkan example):"
  echo "      sudo pacman -S --needed cmake vulkan-headers ninja"
  echo "      git clone --depth 1 https://github.com/ggml-org/llama.cpp.git ~/llama.cpp"
  echo "      cmake -S ~/llama.cpp -B ~/llama.cpp/build -DCMAKE_BUILD_TYPE=Release -DGGML_VULKAN=ON -DGGML_NATIVE=ON -DLLAMA_CURL=ON -G Ninja"
  echo "      cmake --build ~/llama.cpp/build -j\"\$(nproc)\" --target llama-cli llama-server llama-bench"
  echo "      ln -sf ~/llama.cpp/build/bin/llama-cli ~/.local/bin/llama-cli"
  echo "      ln -sf ~/llama.cpp/build/bin/llama-server ~/.local/bin/llama-server"
  echo "      ln -sf ~/llama.cpp/build/bin/llama-bench ~/.local/bin/llama-bench"
else
  echo "  * llama.cpp found."
fi
echo "  * Get a model:  llama-load list   (empty ~/Models? try: llama-load download <hf-repo> <file.gguf>)"
echo "  * Enable the plugin (Store, or Settings -> Plugins), then click its bar chip."
echo "  * Optional server at login: systemctl --user enable --now llama-server.service"
