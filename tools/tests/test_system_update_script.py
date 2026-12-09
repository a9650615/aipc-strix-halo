from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT = REPO_ROOT / "tools" / "system-update.sh"


@pytest.fixture()
def script_path() -> Path:
    if shutil.which("bash") is None:
        pytest.skip("bash not available")
    assert SCRIPT.is_file()
    return SCRIPT


def _run(script: Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [str(script), *args],
        capture_output=True,
        text=True,
        timeout=60,
        check=False,
    )


def test_status_json_is_machine_readable(script_path: Path) -> None:
    # On a non-ostree CI runner this must still emit one parseable JSON
    # object and exit 1 (rpm-ostree unavailable), never crash silently.
    # On the aipc host it exits 0 with a deployment object.
    proc = _run(script_path, "status", "--json")
    obj = json.loads(proc.stdout.strip().splitlines()[-1])
    assert obj["command"] == "status"
    assert obj["result"] in {"ok", "error"}
    assert proc.returncode in {0, 1}


def test_last_json_without_state(script_path: Path, tmp_path: Path) -> None:
    env_state = tmp_path / "state.json"
    proc = subprocess.run(
        [str(script_path), "last", "--json"],
        capture_output=True,
        text=True,
        timeout=60,
        check=False,
        env={"PATH": "/usr/bin:/bin", "AIPC_UPDATE_STATE_DIR": str(tmp_path)},
    )
    assert env_state.parent == tmp_path  # sanity: tmp dir wired as intended
    obj = json.loads(proc.stdout.strip().splitlines()[-1])
    assert obj["command"] == "last"
    assert obj["state"] is None
    assert proc.returncode == 0


def test_apply_requires_yes_and_root(script_path: Path) -> None:
    # Local/CI user is not root and passes no --yes: must refuse with
    # the documented usage-error exit code 5, before touching anything.
    proc = _run(script_path, "apply", "ghcr.io/a9650615/aipc@sha256:" + "a" * 64, "--json")
    assert proc.returncode == 5
    summary = json.loads(proc.stdout.strip().splitlines()[-1])
    assert summary["result"] == "usage-error"


def test_unknown_subcommand_exit_5(script_path: Path) -> None:
    proc = _run(script_path, "nonsense", "--json")
    assert proc.returncode == 5
