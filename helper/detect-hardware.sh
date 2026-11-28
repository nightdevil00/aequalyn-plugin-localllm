#!/bin/sh
# detect-hardware.sh -- emit KEY=VALUE lines for localllm hardware scan.
# Read-only. Best-effort across NVIDIA / AMD / integrated; CPU-only fallback.

emit() { printf '%s=%s\n' "$1" "$2"; }

# ---- CPU ----
CPU_MODEL=$(LC_ALL=C grep -m1 'model name' /proc/cpuinfo 2>/dev/null | cut -d: -f2- | sed 's/^[ \t]*//;s/[ \t]*$//')
[ -n "$CPU_MODEL" ] || CPU_MODEL=$(uname -m)
CORES=$(nproc 2>/dev/null || echo 1)
THREADS=$(LC_ALL=C grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo "$CORES")
emit cpu_model "$CPU_MODEL"
emit cores "$CORES"
emit threads "$THREADS"

# ---- RAM (kB in meminfo -> GB) ----
MEM_TOTAL_KB=$(LC_ALL=C awk '/MemTotal/{print $2}' /proc/meminfo 2>/dev/null || echo 0)
MEM_AVAIL_KB=$(LC_ALL=C awk '/MemAvailable/{print $2}' /proc/meminfo 2>/dev/null || echo 0)
emit ram_gb "$(( (MEM_TOTAL_KB + 524288) / 1048576 ))"
emit ram_free_gb "$(( (MEM_AVAIL_KB + 524288) / 1048576 ))"

# ---- GPU / VRAM (MiB -> GB); first discrete GPU ----
GPU_NAME=""
VRAM_TOTAL_MB=0
VRAM_FREE_MB=0
if command -v nvidia-smi >/dev/null 2>&1; then
    LINE=$(nvidia-smi --query-gpu=name,memory.total,memory.free --format=csv,noheader,nounits 2>/dev/null | head -n1)
    if [ -n "$LINE" ]; then
        GPU_NAME=$(printf '%s' "$LINE" | cut -d, -f1 | sed 's/^[ \t]*//;s/[ \t]*$//')
        VRAM_TOTAL_MB=$(printf '%s' "$LINE" | cut -d, -f2 | tr -dc '0-9')
        VRAM_FREE_MB=$(printf '%s' "$LINE" | cut -d, -f3 | tr -dc '0-9')
    fi
fi
if [ -z "$GPU_NAME" ] && command -v rocm-smi >/dev/null 2>&1; then
    GPU_NAME=$(rocm-smi --showproductname 2>/dev/null | LC_ALL=C awk -F: '/Card series|GPU/{print $2; exit}' | sed 's/^[ \t]*//')
    VRAM_TOTAL_MB=$(rocm-smi --showmeminfo vram 2>/dev/null | LC_ALL=C awk '/Total Memory/{print $NF; exit}' | tr -dc '0-9')
    VRAM_TOTAL_MB=$(( ${VRAM_TOTAL_MB:-0} / 1048576 ))
fi
if [ -z "$GPU_NAME" ] && command -v lspci >/dev/null 2>&1; then
    GPU_NAME=$(lspci 2>/dev/null | LC_ALL=C awk -F: '/VGA compatible controller|3D controller/{print $3; exit}' | sed 's/^[ \t]*//;s/[ \t]*$//')
fi
[ -n "$GPU_NAME" ] || GPU_NAME="none (CPU inference)"
VRAM_TOTAL_MB=${VRAM_TOTAL_MB:-0}; VRAM_FREE_MB=${VRAM_FREE_MB:-0}
emit gpu_name "$GPU_NAME"
emit vram_gb "$(( (VRAM_TOTAL_MB + 512) / 1024 ))"
emit vram_free_gb "$(( (VRAM_FREE_MB + 512) / 1024 ))"

# ---- disk free where models live ----
MODELS_DIR="${1:-$HOME/.ollama/models}"
mkdir -p "$MODELS_DIR" 2>/dev/null || true
DISK_FREE_KB=$(df -Pk "$MODELS_DIR" 2>/dev/null | awk 'NR==2{print $4}' || echo 0)
emit disk_free_gb "$(( (DISK_FREE_KB + 524288) / 1048576 ))"
emit models_dir "$MODELS_DIR"
emit os "$(uname -sm 2>/dev/null || echo unknown)"
