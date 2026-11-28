#!/bin/sh
# write-file.sh <path> <content-as-argv> [mode]
#
# Writes a file. Content is passed as a SINGLE ARGV (never interpolated into a
# shell string) and emitted with `printf '%s'` -> no injection, no mangling.
# Caller (QML) has ALREADY verified: editing enabled, path inside a granted
# folder, path not sensitive, user asked/approved. Creates parent dirs.
# Backs up an existing file to <path>.localllm-bak before truncating.
set -eu

P="${1:-}"
CONTENT="${2-}"
[ -n "$P" ] || { echo "error: no path" >&2; exit 1; }

# defense in depth: refuse sensitive targets even if caller slipped
case "$(printf '%s' "$P" | tr 'A-Z' 'a-z')" in
  *.ssh*|*.gnupg*|*.aws*|*.kube*|*.password-store*|*keyring*|*.env|*id_rsa*|*id_ed25519*|*.pem|*.key|*.p12|*.pfx|*shadow*|*sudoers*|*.npmrc|*.pypirc|*.netrc|*credentials*|*secret*|*/.git/*|*/.git|*.git/hooks*) echo "error: sensitive target refused" >&2; exit 1 ;;
esac

D=$(dirname -- "$P")
mkdir -p -- "$D" 2>/dev/null || true

if [ -f "$P" ]; then cp -- "$P" "$P.localllm-bak" 2>/dev/null || true; fi

# printf '%s' writes content verbatim, no trailing newline added, no shell eval
printf '%s' "$CONTENT" > "$P"
echo "ok wrote $P"
