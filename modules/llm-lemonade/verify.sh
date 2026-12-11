#!/bin/sh
# verify.sh — llm-lemonade
# Exits 0 on success; exits 1 with one-line stderr diagnosis on failure.
set -eu

fail() {
  printf '%s\n' "$1" >&2
  exit 1
}

# NPU device node exists
[ -e /dev/accel/accel0 ] || fail "llm-lemonade: /dev/accel/accel0 not found (amd-xdna driver not loaded?)"

# Plain systemd unit (not a quadlet) is active
systemctl is-active --quiet lemonade.service \
  || fail "llm-lemonade: lemonade.service not active"

# API responds — hardware-verified 2026-07-04 both /health and
# /api/v1/health return 200 on the real container image.
port=$(cat /etc/aipc/env.d/llm-lemonade/port 2>/dev/null || echo "8001")
curl -fsS "http://127.0.0.1:${port}/health" >/dev/null 2>&1 \
  || fail "llm-lemonade: API not responding on 127.0.0.1:${port}"

# The production local models in the live registry must actually be
# pulled — `aipc models sync` handles this; a missing pull here means
# every request to the alias 404s until someone runs it. Current set
# (live registry, Dec 2026): resident-small is qwen3.5-9b-FLM (the 4B
# FLM model was replaced 2026-12-03); local-coder / local-inkling /
# local-vision are all Qwen4-35B-A3B-Uncensored (the Gemma
# coder-agentic alias was replaced 2026-12-05); embed-bge is bge-m3
# (downloaded as bge-m3-F16). The ornith-35b and coder-122b aliases
# are retired from the live registry — their recipe entries may
# linger in recipe_options.json, but their weights are not pulled.
downloaded=$(podman exec lemonade /opt/lemonade/lemonade list --downloaded 2>/dev/null)
printf '%s\n' "$downloaded" | grep -q "qwen3.5-9b-FLM" \
  || fail "llm-lemonade: qwen3.5-9b-FLM (resident-small) not pulled — run 'aipc models sync'"
printf '%s\n' "$downloaded" | grep -q "Qwen4-35B-A3B-Uncensored" \
  || fail "llm-lemonade: Qwen4-35B-A3B-Uncensored (local-coder) not pulled — run 'aipc models sync'"
printf '%s\n' "$downloaded" | grep -q "bge-m3" \
  || fail "llm-lemonade: bge-m3 (embed-bge) not pulled — run 'aipc models sync'"

# Paths below use the v11.6+ image layout (HOME=/opt/lemonade):
# backends under .cache/lemonade/bin, config + recipe_options under
# .config/lemonade (host /var/lib/aipc-lemonade/config). The pre-v11.6
# /root/.cache/lemonade paths no longer exist in the container.
# llamacpp:vulkan backend must be installed — hardware-verified 2026-07-05
# to be the fastest backend on this hardware for coder-agentic/ornith-35b
# (see README). Checked by binary presence, not `lemonade backends`' status
# column — that command doesn't mark vulkan "installed" even right after a
# successful `lemonade load --llamacpp vulkan` auto-installed it (verified
# 2026-07-05: binary present and working, status column still said
# "installable"). A missing binary here means the first chat request to
# either alias pays a ~220MB download before it can respond.
podman exec lemonade test -x /opt/lemonade/.cache/lemonade/bin/llamacpp/vulkan/llama-server \
  || fail "llm-lemonade: llamacpp:vulkan backend not installed — run 'podman exec lemonade /opt/lemonade/lemonade backends install llamacpp:vulkan'"

# config.json must have the merged settings lemonade.service's ExecStartPre
# applies — on a fresh first boot the file may not exist until lemond's
# first run, in which case this fails once and clears on the next restart.
config_json=$(podman exec lemonade cat /opt/lemonade/.config/lemonade/config.json 2>/dev/null || echo '{}')
# Expect a generous slot budget (memory-rich box keeps multiple LLMs resident).
printf '%s' "$config_json" | grep -qE '"max_loaded_models": *([3-9]|[1-9][0-9]+)' \
  || fail "llm-lemonade: config.json max_loaded_models too low — restart lemonade.service to reapply"

# Also check the live health endpoint directly — config.json alone doesn't
# prove the running lemond process actually picked the value up (a stale
# pre-fix copy of configure-lemonade.sh deployed under /usr/lib/aipc/...
# would leave config.json correct-looking while the server itself never
# re-ran ExecStartPre with it — see docs/live-hotfix-workflow.md). 10.8.1
# hardware-verified 2026-07-11: `/api/v1/health`'s `max_models.llm` mirrors
# `max_loaded_models` directly, no separate per-type key exists.
health_json=$(curl -fsS "http://127.0.0.1:${port}/api/v1/health" 2>/dev/null || echo '{}')
printf '%s' "$health_json" | python3 -c "
import json, sys
d = json.load(sys.stdin)
sys.exit(0 if d.get('max_models', {}).get('llm', 0) >= 3 else 1)
" || fail "llm-lemonade: /api/v1/health max_models.llm < 3 — restart lemonade.service to reapply config.json"
# ensure-resident-small must be installed (pin path for always-on FLM)
[ -x /usr/lib/aipc/llm-lemonade/ensure-resident-small.sh ] \
  || [ -x /etc/aipc/llm-lemonade/ensure-resident-small.sh ] \
  || [ -x /var/lib/aipc-lemonade/ensure-resident-small.sh ] \
  || fail "llm-lemonade: ensure-resident-small.sh missing"

[ -x /usr/lib/aipc/llm-lemonade/lemonade-idle-release.py ] \
  || [ -x /etc/aipc/llm-lemonade/lemonade-idle-release.py ] \
  || fail "llm-lemonade: lemonade-idle-release.py missing"
idle_release=/usr/lib/aipc/llm-lemonade/lemonade-idle-release.py
[ -x "${idle_release}" ] || idle_release=/etc/aipc/llm-lemonade/lemonade-idle-release.py
python3 "${idle_release}" --self-test >/dev/null \
  || fail "llm-lemonade: lemonade-idle-release.py self-test failed"
# The idle-release timer/service and aipc-resident-small.service ship
# under /usr/lib/systemd/system/ (immutable image territory) with
# enablement symlinks in /usr/lib/systemd/system/*.wants/, created by
# post-install.sh. They deliberately do NOT live in /etc: a host /etc
# sync on 2026-11-29 deleted the /etc copies and their /etc wants
# symlinks from the booted deployment, and ostree 3-way merge would
# have preserved that deletion across rebases. Missing or disabled
# here is deployment drift, not a retired unit — hard fail so `aipc
# doctor` surfaces it instead of silently never running the timer.
systemctl cat aipc-lemonade-idle-release.timer >/dev/null 2>&1 \
  || fail "llm-lemonade: aipc-lemonade-idle-release.timer unit missing — module ships it under /usr/lib/systemd/system/ (drift: check image contents / host /etc sync)"
systemctl cat aipc-lemonade-idle-release.service >/dev/null 2>&1 \
  || fail "llm-lemonade: aipc-lemonade-idle-release.service unit missing — module ships it under /usr/lib/systemd/system/"
systemctl is-enabled --quiet aipc-lemonade-idle-release.timer \
  || fail "llm-lemonade: aipc-lemonade-idle-release.timer not enabled"
systemctl cat aipc-resident-small.service >/dev/null 2>&1 \
  || fail "llm-lemonade: aipc-resident-small.service unit missing — module ships it under /usr/lib/systemd/system/ (drift: check image contents / host /etc sync)"
systemctl is-enabled --quiet aipc-resident-small.service \
  || fail "llm-lemonade: aipc-resident-small.service not enabled"

printf '%s' "$config_json" | grep -q '"enable_dgpu_gtt": *true' \
  || fail "llm-lemonade: config.json enable_dgpu_gtt != true — restart lemonade.service to reapply, or check jq is installed"

# The production coder entry (local-coder, now Qwen4-35B; previously
# coder-agentic/ornith-35b at -np 4) must be saved with -np + -kvu
# (see README's
# "Concurrency" section) — without kv-unified, an explicit -np statically
# divides the context budget per slot, and Claude Code's system prompt
# (36.8k-56k tokens, hardware-verified 2026-07-05) blows past a divided
# per-slot cap with a context_length_exceeded 400. This is a saved
# per-model load option, not a config.json key, so it doesn't self-heal on
# restart — a missing entry here means someone needs to re-run the
# `lemonade load ... --llamacpp-args "-np 4 -kvu" --save-options` command
# from the README for that model. (Check below only greps for "-np"/"-kvu"
# substrings, not the specific slot count, so it doesn't need updating
# every time the slot count is retuned.)
recipe_options=$(podman exec lemonade cat /opt/lemonade/.config/lemonade/recipe_options.json 2>/dev/null || echo '{}')
printf '%s' "$recipe_options" | python3 -c "
import json, sys
d = json.load(sys.stdin)
for key in ('user.Qwen4-35B-A3B-Uncensored',):
    args = d.get(key, {}).get('llamacpp_args', '')
    if '-np' not in args or '-kvu' not in args:
        sys.exit(1)
" 2>/dev/null || fail "llm-lemonade: recipe_options.json missing -np/-kvu for local-coder (Qwen4) — see README's Concurrency section"

# Qwen4 host-copy guard (0025): with --load-mode auto resolving to none
# on this Vulkan device, Qwen4's host tensors (per_layer_token_embd
# 13.1 GiB + token_embd) sit in anonymous memory on top of the GPU
# weights (~16.9 GiB RssAnon+VmSwap measured 2026-12-11, see
# docs/qwen4-host-copy-2026-12-11.md). configure-lemonade.sh pins
# --load-mode mmap + --cache-ram 0 at every lemonade start; this check
# fails if a present Qwen4 entry loses either flag (e.g. a dashboard
# registry rewrite that landed without the ExecStartPre re-pin).
ro_host=""
for cand in /var/lib/aipc-lemonade/config/recipe_options.json /var/lib/aipc-lemonade/cache/recipe_options.json; do
  if [ -f "$cand" ]; then ro_host=$cand; break; fi
done
if [ -n "$ro_host" ]; then
  python3 - "$ro_host" <<'PYEOF' || fail "llm-lemonade: Qwen4 recipe_options missing '--load-mode mmap'/'--cache-ram 0' — deploy updated configure-lemonade.sh, then restart lemonade.service to re-pin (see docs/qwen4-host-copy-2026-12-11.md)"
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    d = json.load(f)
def flag_value(tokens, name):
    for i, tok in enumerate(tokens):
        if tok == name and i + 1 < len(tokens):
            return tokens[i + 1]
        if tok.startswith(name + "="):
            return tok.split("=", 1)[1]
    return None
for key in ("user.Qwen4-35B-A3B-Uncensored", "user.Qwen4-35B-A3B-Uncensored-MTP"):
    entry = d.get(key) or {}
    args = entry.get("llamacpp_args")
    if not isinstance(args, str):
        continue
    tokens = args.split()
    if flag_value(tokens, "--load-mode") != "mmap" or flag_value(tokens, "--cache-ram") != "0":
        sys.exit(1)
PYEOF
fi
