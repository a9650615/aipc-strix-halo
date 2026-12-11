# Tasks

- [x] 1.1 Root-cause measurement on the live box (production
      `/proc` counters, GGUF tensor inventory, `llama-fit-params`
      buffer split, guarded user-layer probes: bge auto/none/no-host,
      Qwen4 `-ngl 1` mmap vs auto, mmap + 1-token generation).
      Production process untouched; probe guardrail abort verified
      production counters byte-identical afterwards.
- [x] 1.2 `configure-lemonade.sh`: idempotently pin
      `--load-mode mmap --cache-ram 0` into the Qwen4 recipe entries
      in both `recipe_options.json` layouts (config/ and cache/).
- [x] 1.3 `verify.sh`: anti-regression check — a present Qwen4 entry
      must carry both flags.
- [x] 1.4 Behavioral test `tools/tests/test_configure_lemonade_qwen4.py`
      runs the real script against temp dirs (pinning, idempotency,
      other entries untouched, missing key not created, missing
      files tolerated).
- [x] 1.5 Docs: `docs/qwen4-host-copy-2026-12-11.md` (root cause,
      before→after probe numbers, live apply/rollback commands) and
      a short section in `modules/llm-lemonade/README.md`.
- [x] 1.6 Static + render verification: shellcheck, ruff, pytest,
      `tools/aipc render bootc`, `tools/aipc render ansible --check`,
      `openspec validate 0025 --strict`. No live file changed.
- [ ] 1.7 OPERATOR (sudo, not done by this change): apply to the live
      box per `docs/qwen4-host-copy-2026-12-11.md` §Apply (back up
      `recipe_options.json`, pin the two flags — directly and/or via
      the dashboard registry for `local-coder`/`local-inkling`/
      `local-vision` — deploy the updated `configure-lemonade.sh`,
      `systemctl restart lemonade.service`), then confirm production
      `RssAnon + VmSwap` dropped from ~16.9 GiB and a chat completion
      succeeds. That is the hardware-verified tier for this change.
- [x] 1.8 Append the `docs/agent-log.md` row and commit with the
      Agent-Role/Agent-Run/Spec-Task trailers (CLAUDE.md §11).
