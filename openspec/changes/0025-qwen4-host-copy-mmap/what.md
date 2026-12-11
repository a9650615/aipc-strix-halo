# What

Pin two flags into the Qwen4 entries' `llamacpp_args` in Lemonade's
`recipe_options.json`, idempotently, from the same place that already
merges `config.json` / `user_models.json` on every `lemonade.service`
start (`modules/llm-lemonade/files/usr/lib/aipc/llm-lemonade/configure-lemonade.sh`):

- `--load-mode mmap` — CPU-buffer tensors (`per_layer_token_embd`,
  `token_embd`, and any non-offloaded layer) become CPU_Mapped
  file-backed pages: evictable clean cache pages, no anonymous copy,
  no zram swap. Explicit `mmap` is accepted with the Vulkan device
  present (hardware-measured; only `auto` falls back to `none`).
  GPU weights upload from the mapped file exactly as before.
- `--cache-ram 0` — disables the RAM prompt cache (bounded 4 GiB
  anonymous copy of KV; on UMA this duplicates KV that already lives
  in the GPU KV pool). Trade-off: repeated-prefix reuse no longer
  hits a RAM cache; disk slot save (`--slot-save-path`) is unchanged.

Scoped to the two Qwen4 recipe ids present on the live box
(`user.Qwen4-35B-A3B-Uncensored`, `user.Qwen4-35B-A3B-Uncensored-MTP`),
only when the entry already exists with a string `llamacpp_args`.
Other models' recipes are not touched by this change.

Requirements:

- The merge is idempotent (re-running `configure-lemonade.sh` yields
  byte-identical `recipe_options.json`), preserves every other flag
  and every other entry, and writes temp files next to the target
  (same SELinux constraint as the existing merges).
- It covers both on-disk layouts: `/var/lib/aipc-lemonade/config/`
  (Lemonade v11.6+ live layout) and `/var/lib/aipc-lemonade/cache/`
  (pre-v11.6 layout this repo's render still uses).
- `modules/llm-lemonade/verify.sh` fails if a present Qwen4 entry
  loses either flag (anti-regression check).
- Evidence and live apply/rollback steps are recorded in
  `docs/qwen4-host-copy-2026-12-11.md`. Applying to the live service
  (file edit + `systemctl restart lemonade`) is a separate,
  sudo-requiring step for the operator — not part of this commit.
