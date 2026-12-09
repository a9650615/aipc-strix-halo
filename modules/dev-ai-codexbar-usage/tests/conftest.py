import sys
from pathlib import Path


# Single source of truth is the shipped tree (files/…/aipc-codexbar-usage,
# which also carries pyproject.toml); there is no second src/ copy anymore.
sys.path.insert(
    0,
    str(
        Path(__file__).resolve().parents[1]
        / "files"
        / "usr"
        / "lib"
        / "aipc-codexbar-usage"
    ),
)
