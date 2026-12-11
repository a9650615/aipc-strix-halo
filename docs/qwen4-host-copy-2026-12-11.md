# Qwen4 double-residency: host anonymous copy (2026-12-11)

Status: **fix written to repo (0025), not applied live**. Applying
needs sudo + a `lemonade.service` restart — see §Apply. The writer of
this note did not modify any live file, service, or process.

## Symptom (Boss measurement, confirmed here)

Live `llama-server` for Qwen4-35B-A3B-Uncensored-Q4_K_M (Lemonade
vulkan backend, port 8002, pid seen 2026-12-11):

| Counter | Value |
|---|---|
| `VmSize` | 48,207,760 kB |
| `VmData` | 18,967,656 kB (18.09 GiB) |
| `VmHWM` (peak resident) | 16,098,644 kB |
| `RssAnon` | 3,413,128 kB (3.26 GiB) |
| `VmSwap` (zram) | 14,336,740 kB (13.67 GiB) |
| `RssAnon + VmSwap` | 17,749,868 kB (**16.93 GiB**) |
| `RssFile` | 1,104 kB |

System at the same time: zram swap 32 GiB used / 32 GiB,
`MemAvailable` ~20 GiB, GTT (`mem_info_gtt_used`) ~37.5 GB.

Production args include `--ctx-size 131072 -np 2 -kvu
--cache-type-k/v q8_0 --cache-ram 4096 --checkpoint-min-step 2048`
(from `/var/lib/aipc-lemonade/config/recipe_options.json` key
`user.Qwen4-35B-A3B-Uncensored`; the same string is carried by the
dashboard-generated `/etc/aipc/models/models.yaml` aliases
`local-coder` / `local-inkling` / `local-vision`).

## Root cause

1. **Host-assigned embedding tensors are CPU-buffer copies.**
   GGUF inventory (python header parse of the live file):
   `per_layer_token_embd` is one **13.11 GiB** tensor, `token_embd`
   0.27 GiB; MoE experts total 18.16 GiB; file total 33.52 GiB.
   `llama-fit-params -ngl all -c 8192` memory breakdown:
   Vulkan0 model **20,628 MiB**, **Host model 13,700 MiB**
   (= PLE 13,425 MiB + token_embd ≈ 275 MiB). The GPU part is
   legitimate; the host part is the second copy.
2. **`--load-mode auto` → `none` on this device.** Verbose logs say
   `(load_mode = none)` for both bge-m3 and Qwen4 probes here.
   With `none`, CPU-buffer tensors are malloc-copied (anonymous),
   instead of `CPU_Mapped` file-backed pages. Idle, they swap to
   zram — hence `RssFile ≈ 0`, `VmSwap` 13.7 GiB.
3. **Prompt cache adds up to 4 GiB more.** `--cache-ram 4096`
   (log: `prompt cache is enabled, size limit: 4096 MiB`) stores KV
   snapshots in anonymous RAM.

13.4 GiB (host tensors) + ≤4 GiB (prompt cache) ≈ the observed
16.9 GiB. `-ngl` is not the problem: fit puts all 41 layers on GPU.

## Fix (repo side, 0025)

Pin into both Qwen4 recipe entries, idempotently, at every
`lemonade.service` start (`configure-lemonade.sh`, ExecStartPre):

- `--load-mode mmap` — explicit mmap is accepted with Vulkan present
  (probe below); host tensors become evictable file pages.
- `--cache-ram 0` — no anonymous KV copy. Trade-off: repeated-prefix
  reuse loses the RAM prompt cache (disk slot save unchanged).

Rejected: `--no-host`. On bge-m3 it moves the embedding tensor from
the Vulkan_Host buffer into the CPU buffer and *creates* a 520 MiB
anonymous copy (`RssAnon` 0.14 → 0.65 GiB).

## Evidence (user-layer probes, production untouched)

Probes ran the Lemonade backend binary
(`/var/lib/aipc-lemonade/cache/bin/llamacpp/vulkan/llama-server`,
b12977) as the normal user on ports 18091/18092, read-only gguf,
small ctx, with guardrails: refuse start below 16 GiB
`MemAvailable`, kill if child `RssAnon+VmSwap` > 6 GiB or
`MemAvailable` < 12 GiB. Every probe was killed and verified gone;
production counters were byte-identical afterwards.

| Probe | Result |
|---|---|
| bge-m3 auto (ctx 8192) | `RssAnon+VmSwap` 0.14 GiB; GTT +1.11 GiB, `MemAvailable` −0.97 GiB (GTT counts ~1:1 against RAM) |
| bge-m3 `--load-mode none` | identical 0.14 GiB (its CPU buffer is empty) |
| bge-m3 `--no-host` | `RssAnon` 0.65 GiB, `VmHWM` 0.72 GiB — embedding moved to CPU buffer (520.29 MiB) |
| Qwen4 `-ngl 1 --load-mode mmap` (ctx 2048, `--cache-ram 0`, mmproj) | `CPU_Mapped` 20,495 + 13,428 MiB, Vulkan0 406 MiB; after load `RssAnon` **0.24 GiB**, `RssFile` 2.50 GiB, `VmSwap` 0 |
| Qwen4 `-ngl 1 --load-mode mmap --cache-ram 4096` + 1-token generation | after load `RssAnon` 0.24 / `RssFile` 2.55 GiB; after generation `RssAnon` **0.24** / `RssFile` 2.87 GiB, `VmSwap` 0 |
| Qwen4 `-ngl 1` auto (guardrail abort) | log `load_mode = none`; CPU allocation grew to 14.34 GiB `VmData` within seconds; probe killed it, production unchanged |

Not done, deliberately: a second **full** GPU copy. It needs
+33 GiB GTT while `MemAvailable` is ~20 GiB and zram is full —
OOM-killer would likely pick the production process. The `-ngl 1`
probes isolate the host-backing question (the root cause) without
that risk; the production-scale before→after is §Apply's verify
step (task 1.7).

Script check (repo side): running the updated
`configure-lemonade.sh` against a copy of the live
`recipe_options.json` changes exactly the two Qwen4 keys (both end
`--load-mode mmap --cache-ram 0`, other flags preserved), leaves
every other entry identical, and is byte-idempotent on re-run.
Covered by `tools/tests/test_configure_lemonade_qwen4.py`.

## Apply (operator, sudo — not done by the author)

Goal: the next `lemonade.service` start re-pins the Qwen4 entries and
the reload uses mmap. Fastest durable-enough path today is the
script drop-in (the live `/usr` copy is ostree read-only); a later
`bootc switch` installs the same script into `/usr` and the drop-in
can then be removed.

```bash
# 0. Back up the live recipe options (rollback source).
sudo cp -a /var/lib/aipc-lemonade/config/recipe_options.json \
  /var/lib/aipc-lemonade/config/recipe_options.json.bak-qwen4mmap-20261211

# 1. Install the updated configure script to a writable path.
sudo install -d -m 0755 /etc/aipc/llm-lemonade
sudo install -o root -g root -m 0755 \
  modules/llm-lemonade/files/usr/lib/aipc/llm-lemonade/configure-lemonade.sh \
  /etc/aipc/llm-lemonade/configure-lemonade.sh

# 2. Redirect ExecStartPre to it. The empty ExecStartPre= resets the
#    list, so repeat the existing entries verbatim (see the unit file).
sudo install -d -m 0755 /etc/systemd/system/lemonade.service.d
sudo tee /etc/systemd/system/lemonade.service.d/20-qwen4-pin.conf >/dev/null <<'EOF'
[Service]
ExecStartPre=
ExecStartPre=-/usr/bin/podman rm -f lemonade
ExecStartPre=/usr/bin/mkdir -p /var/lib/aipc-lemonade/cache /var/lib/aipc-lemonade/flm /var/lib/aipc-models/hf
ExecStartPre=/etc/aipc/llm-lemonade/configure-lemonade.sh
EOF
sudo systemctl daemon-reload

# 3. Also update the dashboard registry llamacpp_args for
#    local-coder / local-inkling / local-vision (remove
#    "--cache-ram 4096", append "--load-mode mmap --cache-ram 0") so
#    aipc-llm-applier regeneration stays consistent. The ExecStartPre
#    pin above re-applies on every start regardless.

# 4. Restart and verify.
sudo systemctl restart lemonade.service
grep -o '"user.Qwen4[^"]*": {[^]*}' /var/lib/aipc-lemonade/config/recipe_options.json | grep -o -- '--load-mode mmap --cache-ram 0'
pid=$(pgrep -f 'Qwen4-35B-A3B-Uncensored-Q4_K_M.*port 8002' | head -1)
grep -E 'RssAnon|RssFile|VmSwap|VmHWM' /proc/$pid/status
free -h; swapon --show
curl -s http://127.0.0.1:4000/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"local-coder","messages":[{"role":"user","content":"hi"}],"max_tokens":8}'
```

Expected after: production `RssAnon + VmSwap` falls from 16.93 GiB
to well under 1 GiB (heap/misc only); `RssFile` grows as PLE/expert
pages are touched, but those are clean, evictable file pages — they
do not consume zram. Free swap space returns as the old anonymous
pages are released on restart.

## Rollback

```bash
# 1. Stop the re-pin first, or step 2 is undone at the next start.
sudo rm /etc/systemd/system/lemonade.service.d/20-qwen4-pin.conf
sudo systemctl daemon-reload
# 2. Restore the backed-up recipe options.
sudo cp -a /var/lib/aipc-lemonade/config/recipe_options.json.bak-qwen4mmap-20261211 \
  /var/lib/aipc-lemonade/config/recipe_options.json
# 3. Revert the dashboard registry llamacpp_args likewise.
# 4. Restart.
sudo systemctl restart lemonade.service
```

## Out of scope / follow-ups

- Other live entries carry the same class of cost (`--cache-ram`
  8192–16384 on Inkling/Qwen3.8 entries, llama.cpp default 8192 MiB
  where unspecified). Not changed here; same pinning pattern can be
  extended deliberately per model.
- This repo's `modules/llm-models/.../models.yaml` has no Qwen4
  alias — the live alias registry is dashboard-generated
  (`/etc/aipc/models/models.yaml`), pre-existing drift worth its
  own change.
- `configure-lemonade.sh`'s older merges still point at the cache/
  layout (`config.json`, `user_models.json`), which is a no-op on
  the v11.6+ live layout. Noted, not fixed here.
