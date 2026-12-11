# Why

Boss measured the live Lemonade Qwen4-35B-A3B-Uncensored-Q4_K_M
llama-server (Vulkan, port 8002) on 2026-12-11: GPU/GTT use is normal
(~35 GiB), but the same process also holds ~16.9 GiB of host anonymous
memory (`RssAnon` 3.4 GiB + `VmSwap` 14.3 GiB in the full 32 GiB zram),
with `RssFile` ≈ 1 MiB. The weights effectively exist twice — once in
GTT, once as a host anonymous copy that idle pressure squeezes into
zram (32 GiB swap full, ~20 GiB physical RAM left for the whole box).
Boss: two copies is waste, fix it.

Root cause (measured, see `docs/qwen4-host-copy-2026-12-11.md`):

- llama.cpp `--load-mode auto` resolves to `none` on this RADV/Vulkan
  device (log line `load_mode = none`), so tensors assigned to the CPU
  buffer are malloc-copied into anonymous memory instead of mmap'd.
- `llama-fit-params -ngl all` puts 13,700 MiB of model tensors on the
  host: `per_layer_token_embd` (13.1 GiB) + `token_embd` (0.3 GiB).
  Those are the ~13.4 GiB anonymous copy.
- `--cache-ram 4096` adds up to a further 4 GiB of host prompt cache.
  13.4 + 4.0 ≈ the observed 16.9 GiB.
