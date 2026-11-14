#!/bin/sh
set -eu
this_dir="$(cd "$(dirname "$0")" && pwd)"
# Static / light runtime
server="$this_dir/files/usr/lib/aipc-voice/aipc_audio_front/server.py"
if ! python3 - "$server" <<'PY'
import ast
import sys
from pathlib import Path
ast.parse(Path(sys.argv[1]).read_text())
PY
then
  echo "voice-audio-front: server.py syntax check failed" >&2
  exit 1
fi

echo "voice-audio-front: static OK (unit retired)"
exit 0
