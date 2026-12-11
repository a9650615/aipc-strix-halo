from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT = (
    REPO_ROOT
    / "modules/llm-lemonade/files/usr/lib/aipc/llm-lemonade/configure-lemonade.sh"
)

QWEN4_ARGS = (
    "-np 2 -kvu --flash-attn on --cache-type-k q8_0 --cache-type-v q8_0 "
    "--cache-ram 4096 --checkpoint-min-step 2048 -b 2048 -ub 1024 "
    "--reasoning-budget 4096 --presence-penalty 0.5 --top-k 20 "
    "--host 0.0.0.0 --slot-save-path /opt/lemonade/.cache/lemonade/slots --no-warmup"
)
QWEN4_MTP_ARGS = QWEN4_ARGS.replace("--cache-ram 4096", "--cache-ram 16384") + (
    " --spec-type draft-mtp --spec-draft-n-max 2"
)


def _seed() -> dict:
    return {
        "user.Qwen4-35B-A3B-Uncensored": {
            "ctx_size": 131072,
            "llamacpp_args": QWEN4_ARGS,
            "llamacpp_backend": "vulkan",
        },
        "user.Qwen4-35B-A3B-Uncensored-MTP": {
            "ctx_size": 262144,
            "llamacpp_args": QWEN4_MTP_ARGS,
            "llamacpp_backend": "vulkan",
        },
        "user.Ornith-1.0-35B-AEON-Ultimate-Uncensored-MTP-Q4_K_M": {
            "ctx_size": 98304,
            "llamacpp_args": "-np 1 -kvu",
            "llamacpp_backend": "vulkan",
        },
        "builtin.qwen3.5-9b-FLM": {"ctx_size": 32768},
    }


def _run(tmp_path: Path) -> subprocess.CompletedProcess[str]:
    env = dict(os.environ)
    env["AIPC_LEMONADE_CACHE_DIR"] = str(tmp_path / "cache")
    env["AIPC_LEMONADE_CONFIG_DIR"] = str(tmp_path / "config")
    return subprocess.run(
        ["sh", str(SCRIPT)],
        capture_output=True,
        text=True,
        timeout=60,
        check=False,
        env=env,
    )


@pytest.fixture()
def script_path() -> Path:
    if shutil.which("sh") is None or shutil.which("jq") is None:
        pytest.skip("sh/jq not available")
    assert SCRIPT.is_file()
    return SCRIPT


def _setup_dirs(tmp_path: Path, data: dict) -> Path:
    config_dir = tmp_path / "config"
    config_dir.mkdir(parents=True, exist_ok=True)
    (tmp_path / "cache").mkdir(parents=True, exist_ok=True)
    ro = config_dir / "recipe_options.json"
    ro.write_text(json.dumps(data), encoding="utf-8")
    return ro


def test_qwen4_entries_pinned_other_entries_untouched(
    tmp_path: Path, script_path: Path
) -> None:
    ro = _setup_dirs(tmp_path, _seed())
    before = json.loads(ro.read_text(encoding="utf-8"))

    result = _run(tmp_path)
    assert result.returncode == 0, result.stderr

    after = json.loads(ro.read_text(encoding="utf-8"))
    for key in (
        "user.Qwen4-35B-A3B-Uncensored",
        "user.Qwen4-35B-A3B-Uncensored-MTP",
    ):
        args = after[key]["llamacpp_args"]
        assert args.endswith("--load-mode mmap --cache-ram 0"), args
        assert "--cache-ram 4096" not in args
        assert "--cache-ram 16384" not in args
        # every other flag survives, in order
        for flag in ("-np 2", "-kvu", "--flash-attn on", "-b 2048", "--no-warmup"):
            assert flag in args, args
        assert after[key]["ctx_size"] == before[key]["ctx_size"]
    for key in (
        "user.Ornith-1.0-35B-AEON-Ultimate-Uncensored-MTP-Q4_K_M",
        "builtin.qwen3.5-9b-FLM",
    ):
        assert after[key] == before[key]


def test_pinning_is_idempotent(tmp_path: Path, script_path: Path) -> None:
    ro = _setup_dirs(tmp_path, _seed())
    assert _run(tmp_path).returncode == 0
    once = ro.read_bytes()
    assert _run(tmp_path).returncode == 0
    assert ro.read_bytes() == once


def test_existing_load_mode_value_is_replaced(tmp_path: Path, script_path: Path) -> None:
    data = _seed()
    key = "user.Qwen4-35B-A3B-Uncensored"
    data[key]["llamacpp_args"] = QWEN4_ARGS + " --load-mode none"
    ro = _setup_dirs(tmp_path, data)
    assert _run(tmp_path).returncode == 0
    args = json.loads(ro.read_text(encoding="utf-8"))[key]["llamacpp_args"]
    assert args.count("--load-mode") == 1, args
    assert "--load-mode mmap" in args


def test_missing_qwen4_key_is_not_created(tmp_path: Path, script_path: Path) -> None:
    data = {"builtin.qwen3.5-9b-FLM": {"ctx_size": 32768}}
    ro = _setup_dirs(tmp_path, data)
    assert _run(tmp_path).returncode == 0
    assert json.loads(ro.read_text(encoding="utf-8")) == data


def test_cache_layout_file_is_pinned_too(tmp_path: Path, script_path: Path) -> None:
    _setup_dirs(tmp_path, _seed())
    cache_ro = tmp_path / "cache" / "recipe_options.json"
    cache_ro.write_text(json.dumps(_seed()), encoding="utf-8")
    assert _run(tmp_path).returncode == 0
    args = json.loads(cache_ro.read_text(encoding="utf-8"))[
        "user.Qwen4-35B-A3B-Uncensored"
    ]["llamacpp_args"]
    assert args.endswith("--load-mode mmap --cache-ram 0"), args


def test_no_files_is_ok(tmp_path: Path, script_path: Path) -> None:
    (tmp_path / "cache").mkdir(parents=True, exist_ok=True)
    (tmp_path / "config").mkdir(parents=True, exist_ok=True)
    result = _run(tmp_path)
    assert result.returncode == 0, result.stderr
