#!/bin/sh
# configure-lemonade.sh — llm-lemonade
# Idempotent config.json merge, run by lemonade.service's ExecStartPre on
# the host, before the container starts (the file lives on the
# bind-mounted cache dir below). Hardware-verified 2026-07-05: default
# config.json has max_loaded_models=1 (coder-agentic and ornith-35b can't
# both stay resident) and enable_dgpu_gtt=false (the ROCm backend's
# allocator can't cross the 4GB VRAM carve-out into GTT without it — see
# README). Skips silently if config.json doesn't exist yet (first-ever
# boot: lemond creates it with defaults, and this merge then takes effect
# starting the next restart — Restart=always guarantees that happens).
# llamacpp.backend=vulkan pins the auto-load backend choice to the one
# that actually measured fastest on this hardware (see README).
#
# A plain shell one-liner in ExecStartPre= hit systemd's own unit-file
# quoting rules mangling jq's nested quotes (the literal string "vulkan"
# lost its quotes and jq mis-parsed it as a field reference) — a real
# script file sidesteps that entirely.
#
# mktemp deliberately NOT used bare (default /tmp): this unit's plain
# systemd service runs as init_t, which has no write access to tmp_t —
# hardware-verified 2026-07-05 via `ausearch -m avc` showing
# `denied { write } ... tcontext=system_u:object_r:tmp_t:s0` — same class
# of SELinux-vs-custom-systemd-unit gap documented elsewhere in this repo
# (init_t has no write access to several path types by default). Writing
# the temp file next to config.json instead (container_file_t, which
# init_t can already write given the ExecStartPre mkdir above succeeds)
# avoids tmp_t entirely.
set -eu

# Base dirs default to the live layout; env-overridable only so tests
# can run this script against temp dirs (tools/tests). Lemonade
# v11.6+ keeps config/recipe_options under config/ (host
# /var/lib/aipc-lemonade/config, bind-mounted to
# /opt/lemonade/.config/lemonade); the pre-v11.6 layout used cache/.
CACHE_DIR=${AIPC_LEMONADE_CACHE_DIR:-/var/lib/aipc-lemonade/cache}
CONFIG_DIR=${AIPC_LEMONADE_CONFIG_DIR:-/var/lib/aipc-lemonade/config}

CFG=$CACHE_DIR/config.json

if [ -f "$CFG" ]; then
  tmp=$(mktemp -p "$(dirname "$CFG")")
  # High slot count: 128GB unified memory — keep FLM + several Vulkan LLMs
  # resident. Pin the resident-small FLM model via ensure-resident-small.sh so LRU never
  # evicts the always-on chat model. Do not thrash by unloading big models.
  # FLM is type=llm in this lemond build and counts against the pool.
  #
  # Hardware-verified 2026-07-11: lemond 10.8.1's `/api/v1/health` reports a
  # per-type `max_models: {llm, embedding, ...}` breakdown, but there is no
  # separate per-type config.json key backing it — read the lemond binary's
  # symbols (RuntimeConfig::max_loaded_models(), Router::get_max_model_limits())
  # and confirmed live: setting only `max_loaded_models` here makes every
  # `max_models.<type>` in the health response mirror that same number
  # (max_loaded_models=8 -> max_models.llm=8, verified with 3 LLMs resident
  # simultaneously, no eviction, no swap thrashing). A machine whose live
  # `/api/v1/health` still shows `max_models.llm: 2` almost certainly has a
  # stale pre-fix copy of this script deployed (compare
  # /usr/lib/aipc/llm-lemonade/configure-lemonade.sh's mtime/content against
  # this repo file, see docs/live-hotfix-workflow.md) rather than a real
  # 10.8.1 schema change requiring a new key.
  #
  # 8 -> 4 (OOM 2026-07-11) -> 2 (SMO 2026-07-16): multi-auto-load thrash
  # with 122B + mid models left MemAvailable~0 / GTT 70Gi+ / swap 60Gi+.
  # FLM (resident-small, NPU) counts as type=llm in lemond 10.8.1, so
  # max_loaded_models=3 == pinned NPU + up to TWO GPU LLMs (capacity-first:
  # one large workhorse + optional small). SMO enforces at-most-one large
  # and exclusive 122B alone. Do not raise without re-proving UMA.
  # global_timeout 1800: coder-122b ready-wait (0012).
  jq '.max_loaded_models = 3 | .enable_dgpu_gtt = true | .llamacpp.backend = "vulkan" | .global_timeout = 1800' "$CFG" > "$tmp"
  mv "$tmp" "$CFG"
fi

# Ensure coder-122b's Lemonade id is registered (weights live under HF hub
# bind-mount; without this entry lemond 404s "Model was not found" even when
# GGUF is on disk — hardware-verified 2026-07-16 dry-run).
UM=$CACHE_DIR/user_models.json
if [ -f "$UM" ]; then
  tmpu=$(mktemp -p "$(dirname "$UM")")
  jq '
    .["Qwen3.5-122B-A10B-Uncensored-APEX-Compact"] = (
      .["Qwen3.5-122B-A10B-Uncensored-APEX-Compact"] // {
        "checkpoints": {
          "main": "SC117/Qwen3.5-122B-A10B-Uncensored-APEX-Compact-GGUF:Qwen3.5-122B-A10B-Uncensored-APEX-Compact.gguf",
          "mmproj": "SC117/Qwen3.5-122B-A10B-Uncensored-APEX-Compact-GGUF:mmproj-Qwen3.5-122B-A10B-Uncensored-HauhauCS-Aggressive-f16.gguf"
        },
        "labels": ["custom", "tool-calling", "exclusive"],
        "recipe": "llamacpp",
        "suggested": true
      }
    )
  ' "$UM" > "$tmpu"
  mv "$tmpu" "$UM"
fi

# Qwen4 host-copy pin (0025, measured 2026-12-11 — see
# docs/qwen4-host-copy-2026-12-11.md): llama.cpp --load-mode auto
# resolves to none on this RADV/Vulkan device, so Qwen4's host-assigned
# tensors (per_layer_token_embd 13.1 GiB + token_embd) were malloc-copied
# into anonymous memory (~16.9 GiB RssAnon+VmSwap with the 4 GiB prompt
# cache) on top of the GPU weights. Pin --load-mode mmap (explicit mmap
# is accepted with Vulkan present; CPU tensors become CPU_Mapped,
# file-backed, evictable) and --cache-ram 0 (no anonymous KV copy; the
# GPU KV pool already holds the working KV on this UMA box). Only the
# two Qwen4 ids, only when the entry already carries a string
# llamacpp_args; every other entry/flag is left untouched. Idempotent:
# existing --load-mode/--cache-ram pairs are stripped before re-appending.
pin_qwen4_recipe_options() {
  ro=$1
  [ -f "$ro" ] || return 0
  tmpr=$(mktemp -p "$(dirname "$ro")")
  if jq '
    def pin_args:
      (gsub("--load-mode[= ][^ ]+"; "")
       | gsub("--cache-ram[= ][^ ]+"; "")
       | gsub(" +"; " ")
       | ltrimstr(" ")
       | rtrimstr(" ")) + " --load-mode mmap --cache-ram 0"
      | ltrimstr(" ");
    def pin_entry($id):
      if (has($id) and (.[$id].llamacpp_args | type == "string"))
      then .[$id].llamacpp_args |= pin_args
      else . end;
    pin_entry("user.Qwen4-35B-A3B-Uncensored")
    | pin_entry("user.Qwen4-35B-A3B-Uncensored-MTP")
  ' "$ro" > "$tmpr"; then
    mv "$tmpr" "$ro"
  else
    rm -f "$tmpr"
  fi
}

pin_qwen4_recipe_options "$CONFIG_DIR/recipe_options.json"
pin_qwen4_recipe_options "$CACHE_DIR/recipe_options.json"
