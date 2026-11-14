#!/bin/sh
set -eu
this_dir="$(cd "$(dirname "$0")" && pwd)"

fail() { echo "voice-tts-cosyvoice: $*" >&2; exit 1; }

server="$this_dir/files/usr/lib/aipc-voice/aipc_tts_cosyvoice/server.py"

[ -f "$server" ] || fail "server.py missing"

# No fictitious container image under quadlet/ (the old scaffold lived there).
if [ -d "$this_dir/quadlet" ]; then
  fail "quadlet/ must be removed (native systemd replaces fictitious container)"
fi

python3 -c "import ast; ast.parse(open('$server').read())" \
  || fail "syntax error in server.py"

if [ -f "$this_dir/.disabled" ]; then
  echo "voice-tts-cosyvoice: static OK; disabled (optional, awaiting hardware-verify)" >&2
  exit 2
fi

# Live optional
if command -v curl >/dev/null 2>&1; then
  code=$(curl -s -m 3 -o /tmp/cosyvoice-hz -w '%{http_code}' \
    http://127.0.0.1:9880/healthz 2>/dev/null || true)
  if [ "$code" = "200" ]; then
    body=$(head -c 300 /tmp/cosyvoice-hz 2>/dev/null || true)
    echo "voice-tts-cosyvoice: static OK + live healthz ($body)"
    exit 0
  fi
fi

echo "voice-tts-cosyvoice: static OK (live healthz optional)"
exit 0
