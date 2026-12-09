# Why

By 2026-12-10 the `main` branch's CI had been red at its first step
(`ruff check tools`, 121 findings) for months. Because GitHub stops a job
at the first failed step, ShellCheck, YAMLlint and Pytest behind it never
ran in CI, so their debt accumulated invisibly: erroring `verify.sh`
scripts, a YAML syntax error, and ~17-21 pytest failures (host-measured).

In parallel the tree drifted out of shape: the documented inventory said
"46 modules" while `modules/` held 60 directories (41 enabled, 19
`.disabled`); nine modules were missing from `docs/architecture.md`
entirely; one Python package (`dev-ai-codexbar-usage`) was maintained as
two verbatim copies (`src/` for tests, `files/…` for the image); one
SELinux `.pp` was committed twice; an empty root `package-lock.json` stub
existed with no manifest; the Windows entry point broke the repo's own
kebab-case installer naming; and tests lived in three places
(`tools/tests/`, `modules/*/tests/`, root `tests/`) with only the first
wired into CI. A stale `docs/recovery.md` reference and a host checkout
carrying unpushed commits completed the picture. Full inventory and root
causes: `docs/architecture.md` §14.
