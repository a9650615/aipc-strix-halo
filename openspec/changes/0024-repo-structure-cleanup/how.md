# How

## Method

1. Inventory first (this change + `docs/architecture.md` §14): tree
   counts, per-module shape, `.disabled` set, render/test consumers,
   installed-path families, host systemd units (read-only), twin/mirror
   diffs, duplicate trees (content diffs), baseline lint/test numbers in
   an isolated venv at `mktemp -d` — never the host checkout.
2. Fix in place; move only with every reference updated in the same
   commit and no shim (CLAUDE.md §8). Image parity is proven by rendering
   the bootc Containerfile before/after (must be identical) and by
   listing the shipped-file set difference (expected: only `tools/`
   lint fixes, the moved integration test joining `tools/tests/`, and
   the four F821 import fixes in `files/` Python).
3. Ruff: `ruff check --fix` for safe fixes, then manual fixes per site
   (blind `except` → specific exceptions or boundary catch with reason;
   `try/except/pass` → logged/re-raised; needless collapses → restructure).
   Re-run the affected test files after each batch.
4. Structure gate is stdlib-only Python so it runs anywhere
   `pip install -e tools` ran; it renders in-memory via
   `aipc_lib.render_bootc.render` instead of shelling out to the CLI.
5. Verification tiers (CLAUDE.md §9): Static + Render-verified only.
   No hardware claim: no image is booted, no host is reconfigured.
6. PR hygiene: PR builds publish only `ci-pr-<n>` tags (PR #1 rule);
   `@rolling` and live tags are never touched from this branch.

## Risks and mitigations

- **Masked-step surprises:** unblocking Ruff exposes ShellCheck/YAMLlint/
  Pytest state for the first time in months. Budgeted as part of this
  change (see what.md); CI runs are the ground truth (host-local pytest
  imports live `/var/lib/aipc-agent` copies and real user files).
- **Stale-test judgement calls:** each pre-existing pytest failure is
  classified test-stale vs code-bug from git history before touching
  either side; shipped-code behaviour changes beyond the F821 fixes are
  out of scope and reported instead.
- **Host 0023 collision:** the on-host checkout's unpushed
  retire-voice-stack commits touch files this change also repairs
  (`voice-*/verify.sh`, `docs/architecture.md`). Expected textual
  conflicts at merge time; flagged in the PR description.
- **Same-spot rule:** any single site needing a third fix attempt stops
  and is reported to the coordinator instead of iterated blindly.
