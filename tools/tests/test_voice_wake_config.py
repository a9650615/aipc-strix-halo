from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_wake_unit_and_dropins_are_retired_from_image():
    system_units = ROOT / "modules/voice-wake/files/etc/systemd/system"
    assert not (system_units / "aipc-voice-wake.service").exists()
    assert not list((system_units / "aipc-voice-wake.service.d").glob("*"))


def test_wake_policy_env_is_shipped_and_referenced():
    """Single policy file for arm/thrash/reprompt (config truth)."""
    policy = ROOT / "modules/voice-wake/files/etc/aipc/voice/wake-policy.env"
    assert policy.is_file()
    text = policy.read_text(encoding="utf-8")
    assert "AIPC_WAKE_ALLOW_FUZZY_PROMOTE=0" in text
    assert "AIPC_WAKE_MISS_BACKOFF_BASE=" in text
