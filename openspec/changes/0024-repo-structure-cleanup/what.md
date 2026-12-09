# What

No behaviour change to the shipped image beyond bug fixes called out
below. Installed paths under `/usr/lib/aipc/…`, `/etc/aipc/…` etc. are
unchanged; the rendered Containerfile is byte-identical before/after.

## Lint/test gates (all currently masked or red)

- Fix all 121 `ruff check tools` findings in code (no global ignores, no
  rule relaxation; per-line suppressions only where a rule truly does not
  apply, with a reason). Pin the ruff version in CI.
- Fix all ShellCheck `-S warning` findings across every tracked `*.sh`
  (138 files): syntax-broken `voice-audio-front/verify.sh`, bash arrays
  under `/bin/sh` in `dev-ai-codexbar-gui/verify.sh`, `CDPATH=` idiom
  (×2), unicode quotes, unused `SCRIPT_DIR`, `eval` in clean-process.
- YAMLlint: targeted ignore for `agent-runtime.yaml` (distrobox INI by
  spec despite the extension) via `.yamllint.yaml`.
- `ruff check modules --select F821` ratchet at zero: fix 4 real
  undefined-name sites in shipped `files/` Python (assistant-aggregator
  onboarding `urllib`, codexbar-usage copilot `Path`, openai_codex
  `asyncio_get_event_loop`, server `threading` annotation).
- Pytest: install the agent-orchestrator requirements in CI (tests import
  `langchain_core` via `aipc_agent.graphs`); pay down pre-existing
  failures test-side where the product change was intentional; wire in
  the already-passing module suites. Acceptance: zero regressions vs the
  `main` baseline measured in the same environment, green Pytest step.

## Structure

- Delete dead/duplicate files: root `package-lock.json` (empty stub),
  `modules/dev-ai-codexbar-usage/src/` (verbatim second copy; single
  source becomes `files/usr/lib/aipc-codexbar-usage/`), duplicate
  `modules/agent-orchestrator/selinux/aipc_agent_network.pp`.
- Rename `Install-AIPC-Windows.ps1` → `install-aipc-windows.ps1`;
  update every reference; no compatibility shim (CLAUDE.md §8).
- Move root `tests/test_integration_codexbar.py` →
  `tools/tests/test_integration_codexbar.py` so CI runs it.
- Add `modules/voice-pipecat/tests/conftest.py` path fix so that suite
  imports its module from the repo tree.
- Correct `docs/architecture.md`: §7 inventory (60 dirs, Status column,
  9 missing modules), §8 tag safety, §9.7 stale `docs/recovery.md`
  reference, §11 layout, new §14 governance (who-consumes-what, root
  causes, checks, test coverage, known follow-ups). Mirror count fixes
  in `CLAUDE.md`/`AGENTS.md`.
- Add `tools/check_repo_structure.py` + CI step enforcing §14.3
  (module shape/inventory sync, render COPY sources, hard-coded module
  paths, twin/mirror sync, SELinux single-copy, orphan lockfiles,
  doc-link resolution, root entry points).

## Explicitly out of scope

Modules-wide Ruff debt (2,269 findings — ratchet plan in §14.5), image
bloat cleanup, secrets pipeline wiring, OpenSpec history renumbering,
`targets/windows/` rename, anything on the aipc host (no rebase/upgrade/
reboot/config change), `~/aipc-strix-halo` host checkout (read-only
observation only; its unpushed 0023 work is flagged, not touched).
