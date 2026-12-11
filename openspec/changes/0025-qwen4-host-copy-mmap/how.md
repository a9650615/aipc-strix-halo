# How

Measurement first, on the live box, without touching the production
process (full numbers in `docs/qwen4-host-copy-2026-12-11.md`):

- GGUF tensor inventory (python header parse): `per_layer_token_embd`
  is a single 13.11 GiB tensor; MoE experts total 18.16 GiB; whole
  file 33.52 GiB.
- `llama-fit-params -ngl all -c 8192`: Vulkan0 model 20,628 MiB,
  Host model 13,700 MiB (PLE + token_embd). So the experts/layers are
  legitimately on GPU; only the embedding tensors belong on host.
- User-layer probe instances (`llama-server` b12977 from the Lemonade
  vulkan backend dir, own ports, small ctx, read-only gguf):
  - bge-m3 (1.1 GiB): auto → `load_mode = none`; `--no-host` moves
    its embedding tensor into the CPU buffer and *creates* a 520 MiB
    anonymous copy (rejected as a fix direction).
  - Qwen4 `-ngl 1 --load-mode mmap`: buffers become `CPU_Mapped`
    (33.1 GiB mapped, 0.4 GiB Vulkan0 for the one GPU layer);
    `RssAnon` 0.24 GiB, `RssFile` 2.50 GiB, `VmSwap` 0 — also after a
    real 1-token generation (`RssFile` 2.87 GiB, `RssAnon` still
    0.24 GiB).
  - Qwen4 `-ngl 1` auto: log line `load_mode = none`, CPU buffer
    allocation grows into the tens of GiB; the probe's guardrail
    killed it within seconds (production process verified unchanged
    afterwards, byte-identical `/proc/<pid>/status` counters).
- A second full GPU copy was deliberately not started: a bge probe
  showed GTT allocations count ~1:1 against `MemAvailable`
  (~20 GiB free, zram full), so +33 GiB GTT risked OOM-killing the
  production process. The `-ngl 1` probes isolate exactly the
  host-tensor backing question without that risk.

Implementation: `configure-lemonade.sh` gains a `pin_qwen4_*`
section (jq filter that strips any existing `--load-mode` /
`--cache-ram` pair and appends `--load-mode mmap --cache-ram 0` to
the two Qwen4 ids). Base dirs become env-overridable
(`AIPC_LEMONADE_CACHE_DIR` / `AIPC_LEMONADE_CONFIG_DIR`, defaults
unchanged) so `tools/tests/test_configure_lemonade_qwen4.py` can run
the real script against temp dirs.

Verification tier for this commit: static + render only
(shellcheck, pytest incl. the new behavioral test, `tools/aipc render
bootc`, `tools/aipc render ansible --check`, `openspec validate
--strict`). The live before→after is hardware-verified only after
the operator applies it and restarts Lemonade — expected production
`RssAnon + VmSwap` to fall from ~16.9 GiB to well under 1 GiB. Do
not claim that from the probes alone.
