#!/bin/sh
# read-context.sh <path> <max_bytes_per_file> <max_files> [label]
#
# READ-ONLY. Emits a marked-up text block of a file or directory for inclusion
# as LLM context. Never writes. Skips VCS dirs, node_modules, build output,
# binaries, and sensitive files. Called by ContextReader.qml on paths the user
# has explicitly granted. `timeout`-friendly; bounded output.

set -eu

PATH_IN="${1:-}"
MAXB="${2:-16384}"
MAXF="${3:-200}"
LABEL="${4:-}"

[ -n "$PATH_IN" ] || exit 0

# never read sensitive material, even if somehow reached
case "$(printf '%s' "$PATH_IN" | tr 'A-Z' 'a-z')" in
  *.ssh*|*.gnupg*|*.aws*|*.kube*|*.password-store*|*keyring*|*.env|*id_rsa*|*id_ed25519*|*id_ecdsa*|*.pem|*.key|*.p12|*.pfx|*shadow*|*sudoers*|*.npmrc|*.pypirc|*.netrc|*credentials*|*secret*) exit 0 ;;
esac

emit_file() {
    f=$1
    # skip if not a regular readable file, or looks binary
    [ -f "$f" ] || return 0
    [ -r "$f" ] || return 0
    case "$(printf '%s' "$f" | tr 'A-Z' 'a-z')" in
      *.ssh*|*.gnupg*|*.aws*|*.env|*.pem|*.key|*id_rsa*|*id_ed25519*|*.png|*.jpg|*.jpeg|*.gif|*.webp|*.ico|*.pdf|*.zip|*.gz|*.tar|*.7z|*.bin|*.so|*.o|*.a|*.class|*.jar|*.woff|*.woff2|*.ttf|*.otf|*.mp3|*.mp4|*.wav|*.mov|*.sqlite|*.db) return 0 ;;
    esac
    # binary sniff: a NUL in first 4K => skip (portable; no ANSI-C quoting)
    _a=$(head -c 4096 "$f" 2>/dev/null | wc -c)
    _b=$(head -c 4096 "$f" 2>/dev/null | LC_ALL=C tr -d '\000' | wc -c)
    if [ "${_a:-0}" -gt "${_b:-0}" ]; then return 0; fi
    printf '\n===== FILE: %s =====\n' "$f"
    head -c "$MAXB" "$f" 2>/dev/null || true
    printf '\n'
}

if [ -d "$PATH_IN" ]; then
    printf '===== FOLDER: %s%s =====\n' "$PATH_IN" "${LABEL:+ ($LABEL)}"
    # list matching files first (bounded), then emit contents (bounded)
    find "$PATH_IN" \
        \( -name .git -o -name .hg -o -name .svn -o -name node_modules -o -name .cache \
           -o -name dist -o -name build -o -name target -o -name .venv -o -name __pycache__ \) -prune \
        -o -type f -print 2>/dev/null \
      | LC_ALL=C sort \
      | head -n "$MAXF" \
      | while IFS= read -r f; do emit_file "$f"; done
elif [ -f "$PATH_IN" ]; then
    emit_file "$PATH_IN"
fi
