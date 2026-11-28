#!/bin/sh
# system-actions.sh <mode> -- READ-ONLY system information for the agent.
# Never writes, never runs as root. Modes: report | cpu | memory | disk | applications

set -eu
MODE="${1:-report}"

case "$MODE" in
  cpu)
    echo "CPU: $(LC_ALL=C grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2- | sed 's/^ *//')"
    echo "cores: $(nproc 2>/dev/null || echo 1)"
    echo "load: $(cat /proc/loadavg 2>/dev/null)"
    echo "top processes:"
    ps -eo pid,comm,%cpu,%mem --sort=-%cpu 2>/dev/null | head -n 8
    ;;
  memory)
    free -h 2>/dev/null || awk '/MemTotal|MemAvailable|SwapTotal/{print}' /proc/meminfo
    echo "top memory:"
    ps -eo pid,comm,%mem,rss --sort=-%mem 2>/dev/null | head -n 8
    ;;
  disk)
    df -hT 2>/dev/null | head -n 30
    echo "largest dirs in HOME:"
    du -h --max-depth=1 "$HOME" 2>/dev/null | sort -hr | head -n 12
    ;;
  applications)
    # desktop id + Name + Exec, one per line: id<TAB>Name<TAB>Exec
    for d in /usr/share/applications "$HOME/.local/share/applications" /usr/local/share/applications; do
      [ -d "$d" ] || continue
      for f in "$d"/*.desktop; do
        [ -f "$f" ] || continue
        case "$(basename "$f")" in *skel*|*template*) continue;; esac
        id=$(basename "$f")
        name=$(LC_ALL=C awk -F= '/^Name=/{print $2; exit}' "$f" 2>/dev/null)
        exec_line=$(LC_ALL=C awk -F= '/^Exec=/{print $2; exit}' "$f" 2>/dev/null)
        case "$name" in ""|*[![:print:]]*) continue;; esac
        printf '%s\t%s\t%s\n' "$id" "$name" "$exec_line"
      done
    done | LC_ALL=C sort -u | head -n 300
    ;;
  report|*)
    echo "===== SYSTEM REPORT (read-only) ====="
    echo "host: $(hostname 2>/dev/null)"
    echo "os: $(. /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown}")"
    echo "kernel: $(uname -sr 2>/dev/null)"
    echo "uptime: $(uptime -p 2>/dev/null || cat /proc/uptime)"
    echo "date: $(date 2>/dev/null)"
    echo
    echo "--- CPU ---"
    echo "model: $(LC_ALL=C grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2- | sed 's/^ *//')"
    echo "cores: $(nproc 2>/dev/null || echo 1)"
    echo "load: $(cat /proc/loadavg 2>/dev/null)"
    echo
    echo "--- MEMORY ---"
    free -h 2>/dev/null || awk '/MemTotal|MemAvailable|SwapTotal/{print}' /proc/meminfo
    echo
    echo "--- DISK ---"
    df -hT 2>/dev/null | head -n 25
    echo
    echo "--- GPU ---"
    command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi --query-gpu=name,memory.total,memory.used,memory.free --format=csv,noheader 2>/dev/null || echo "nvidia-smi unavailable"
    echo
    echo "--- TOP PROCESSES (cpu) ---"
    ps -eo pid,comm,%cpu,%mem --sort=-%cpu 2>/dev/null | head -n 10
    echo
    echo "--- SESSION ---"
    echo "user: $(id -un 2>/dev/null)  display: ${WAYLAND_DISPLAY:-${DISPLAY:-none}}"
    echo "shell: ${SHELL:-unknown}"
    ;;
esac
