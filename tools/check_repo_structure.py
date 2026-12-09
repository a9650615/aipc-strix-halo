"""Repo structure gate (see docs/architecture.md §14.3).

Stdlib-only so it runs anywhere `pip install -e tools` ran. Each check
prints FAIL lines and the process exits 1 if any check fails. Keep this
list in sync with §14.3 of docs/architecture.md.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(Path(__file__).resolve().parent))

FAILURES: list[str] = []


def fail(msg: str) -> None:
    FAILURES.append(msg)
    print(f"FAIL: {msg}", file=sys.stderr)


def check_module_shape_and_inventory() -> None:
    modules_root = ROOT / "modules"
    module_dirs = sorted(p for p in modules_root.iterdir() if p.is_dir())
    for mod in module_dirs:
        if not (mod / "README.md").is_file():
            fail(f"modules/{mod.name}/README.md missing")
        if not (mod / "verify.sh").is_file():
            fail(f"modules/{mod.name}/verify.sh missing")

    arch = (ROOT / "docs" / "architecture.md").read_text()
    section7 = arch.split("## 7. Module Inventory", 1)[1].split("## 8.", 1)[0]
    inventory = dict(
        re.findall(r"^\| `([a-z0-9-]+)` \|.*\| (enabled|disabled) \|", section7, re.MULTILINE)
    )
    for mod in module_dirs:
        expected = "disabled" if (mod / ".disabled").exists() else "enabled"
        actual = inventory.get(mod.name)
        if actual is None:
            fail(f"modules/{mod.name}/ missing from docs/architecture.md §7 inventory")
        elif actual != expected:
            fail(
                f"modules/{mod.name}/ §7 status is {actual!r}, "
                f"expected {expected!r} (.disabled marker)"
            )
    for name in inventory:
        if not (modules_root / name).is_dir():
            fail(f"docs/architecture.md §7 lists {name!r} but modules/{name}/ does not exist")


def check_render_copy_sources() -> None:
    from aipc_lib.modules import discover
    from aipc_lib.render_bootc import render

    mods = discover(ROOT / "modules")
    containerfile = render(
        mods,
        base="scratch/base:latest",
        image_ref="scratch/image:test",
        build_date="2000-01-01",
    )
    for line in containerfile.splitlines():
        if not line.startswith("COPY "):
            continue
        src = line.split()[1].rstrip("/")
        if not (ROOT / src).exists():
            fail(f"rendered Containerfile COPY source does not exist: {src}")


def check_hardcoded_module_paths() -> None:
    pattern = re.compile(r"modules/[a-z0-9-]+(?:/[A-Za-z0-9_.\-]+)*")
    for py in sorted((ROOT / "tools" / "aipc_lib").glob("*.py")):
        for match in pattern.finditer(py.read_text()):
            rel = match.group(0).rstrip(".")
            current = ROOT
            for part in rel.split("/"):
                current = current / part
                if not current.exists():
                    fail(f"{py.relative_to(ROOT)} references missing path: {rel}")
                    break


def _normalize_rules_twin(text: str) -> str:
    for token in ("CLAUDE.md", "AGENTS.md"):
        text = text.replace(token, "RULESFILE")
    for token in ("claude-code", "Claude Code", "Codex", "Claude", "claude", "codex"):
        text = text.replace(token, "harness")
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def check_twins_and_mirrors() -> None:
    claude = _normalize_rules_twin((ROOT / "CLAUDE.md").read_text())
    agents = _normalize_rules_twin((ROOT / "AGENTS.md").read_text())
    if claude != agents:
        fail("CLAUDE.md and AGENTS.md twins diverged beyond agent-name tokens")

    for skill in (
        "openspec-apply-change",
        "openspec-archive-change",
        "openspec-explore",
        "openspec-propose",
        "openspec-sync-specs",
    ):
        blobs = []
        for root_name in (".claude", ".cline", ".continue"):
            path = ROOT / root_name / "skills" / skill / "SKILL.md"
            blobs.append(path.read_bytes() if path.is_file() else None)
        if len(set(blobs)) != 1 or blobs[0] is None:
            fail(f"skill mirror diverged or missing: {skill} (.claude/.cline/.continue)")


def check_selinux_single_pp() -> None:
    modules_root = ROOT / "modules"
    for pp in modules_root.rglob("*.pp"):
        if "/files/" not in f"/{pp.relative_to(modules_root).as_posix()}":
            fail(f"SELinux .pp outside a files/ tree (single source is files/): {pp.relative_to(ROOT)}")
    for te in modules_root.glob("*/selinux/*.te"):
        shipped = list(te.parents[1].glob(f"files/**/{te.stem}.pp"))
        if len(shipped) != 1:
            fail(
                f"{te.relative_to(ROOT)}: expected exactly one shipped {te.stem}.pp "
                f"under files/, found {len(shipped)}"
            )


def check_single_source_leftovers() -> None:
    if (ROOT / "modules" / "dev-ai-codexbar-usage" / "src").exists():
        fail(
            "modules/dev-ai-codexbar-usage/src/ reappeared: single source is "
            "files/usr/lib/aipc-codexbar-usage/ (see architecture.md §14)"
        )
    skip_dirs = {".git", ".venv", "node_modules", "__pycache__"}
    for lock in ROOT.rglob("package-lock.json"):
        if skip_dirs & set(lock.relative_to(ROOT).parts):
            continue
        if not (lock.parent / "package.json").is_file():
            fail(f"orphan lockfile without sibling manifest: {lock.relative_to(ROOT)}")


def check_doc_links_and_entrypoints() -> None:
    pattern = re.compile(r"docs/[A-Za-z0-9_.\-/]+\.md")
    for doc_rel in ("docs/architecture.md", "README.md"):
        doc = ROOT / doc_rel
        for match in pattern.finditer(doc.read_text()):
            if not (ROOT / match.group(0)).is_file():
                fail(f"{doc_rel} references missing file: {match.group(0)}")

    for entry in ("install-aipc-linux.sh", "install-aipc-windows.ps1"):
        if not (ROOT / entry).is_file():
            fail(f"root installer entry point missing: {entry}")

    bootstrap = (ROOT / "tools" / "bootstrap.sh").read_text()
    url_match = re.search(r'ENTRY_URL="https://[^"]+/([^"/]+)"', bootstrap)
    if url_match and not (ROOT / url_match.group(1)).is_file():
        fail(f"tools/bootstrap.sh fetches missing root file: {url_match.group(1)}")


CHECKS = (
    check_module_shape_and_inventory,
    check_render_copy_sources,
    check_hardcoded_module_paths,
    check_twins_and_mirrors,
    check_selinux_single_pp,
    check_single_source_leftovers,
    check_doc_links_and_entrypoints,
)


def main() -> int:
    for check in CHECKS:
        check()
    if FAILURES:
        print(f"structure check: {len(FAILURES)} failure(s)", file=sys.stderr)
        return 1
    print(f"structure check: all {len(CHECKS)} checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
