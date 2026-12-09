import sys
from pathlib import Path


# aipc_bluetooth_audio_recover ships from files/etc/aipc/ (see the module
# README); make the repo tree importable without an installed image.
sys.path.insert(
    0,
    str(Path(__file__).resolve().parents[1] / "files" / "etc" / "aipc"),
)
