# Tasks

- [ ] 1.1 Inventory + root causes written to `docs/architecture.md` §14
      and the PR description (tree, consumers, dead/dup/misplaced files,
      naming, test coverage, baselines).
- [ ] 1.2 Correct §7 inventory (60 dirs, Status column, 9 missing
      modules), §8 tags, §9.7 link, §11 layout; mirror counts in
      `CLAUDE.md`/`AGENTS.md`.
- [ ] 2.1 Ruff: 121 → 0 in `tools/` (code fixes only, ruff version pinned).
- [ ] 2.2 ShellCheck: all tracked `*.sh` clean at `-S warning`.
- [ ] 2.3 YAMLlint: `.yamllint.yaml` with single documented ignore.
- [ ] 2.4 F821 in `modules/` shipped Python: 8 → 0 (ratchet in CI).
- [ ] 3.1 Delete `package-lock.json`, `dev-ai-codexbar-usage/src/`,
      duplicate SELinux `.pp`; repoint module tests conftest.
- [ ] 3.2 Rename `Install-AIPC-Windows.ps1` → `install-aipc-windows.ps1`,
      all references updated, no shim.
- [ ] 3.3 Move root integration test into `tools/tests/`; fix
      `voice-pipecat` tests conftest.
- [ ] 4.1 `tools/check_repo_structure.py` + CI wiring (pins, deps,
      expanded shellcheck/pytest scope).
- [ ] 4.2 Pytest: zero regressions vs `main` baseline (same-env
      comparison) and green Pytest step in CI; pre-existing failures
      classified and fixed test-side where intentional.
- [ ] 5.1 Render parity: bootc Containerfile identical pre/post;
      shipped-file diff explained in the PR.
- [ ] 5.2 PR CI + Build Image green via
      `gh run watch <id> --exit-status`; image pushed only as
      `ci-pr-<n>`; `@rolling` untouched.
- [ ] 5.3 `docs/agent-log.md` row appended; temp clone and processes
      cleaned up; worker_done sent (PR not merged by the worker).
