"""Suspend/resume artifacts retained after retiring the voice stack."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_sleep_hook_only_restores_ai_companions():
    hook = ROOT / "modules/voice-wake/files/usr/lib/systemd/system-sleep/aipc-ai-stack"
    text = hook.read_text()
    assert "aipc-mem0" in text
    assert "aipc-agent-orchestrator" in text
    assert "aipc-voice-" not in text


def test_retired_voice_and_sleep_units_are_not_shipped():
    retired = (
        ROOT / "modules/voice-wake/files/etc/systemd/system/aipc-voice-wake.service",
        ROOT / "modules/voice-wake/files/etc/systemd/system/aipc-ai-sleep-pre.service",
        ROOT / "modules/voice-wake/files/etc/systemd/system/aipc-ai-sleep-post.service",
        ROOT / "modules/voice-stt-sensevoice/files/etc/systemd/system/aipc-voice-stt-sensevoice.service",
        ROOT / "modules/voice-tts-kokoro/files/etc/systemd/system/aipc-voice-tts-local.service",
        ROOT / "modules/voice-tts-cosyvoice/files/etc/systemd/system/aipc-voice-tts-cosyvoice.service",
        ROOT / "modules/voice-audio-front/files/etc/systemd/system/aipc-voice-audio-front.service",
        ROOT / "modules/voice-pipecat/files/usr/lib/systemd/user/aipc-voice-overlay.service",
    )
    assert all(not path.exists() for path in retired)
    assert not list(
        (ROOT / "modules/voice-wake/files/etc/systemd/system/aipc-voice-wake.service.d").glob("*")
    )
    assert not (
        ROOT / "modules/voice-wake/files/var/lib/aipc-voice/bin/aipc-ai-stack-sleep"
    ).exists()


def test_wake_reconnects_mic_in_source():
    wake = (
        ROOT / "modules/voice-wake/files/usr/lib/aipc-voice/aipc_voice_wake.py"
    ).read_text()
    assert "mic reconnected" in wake
    assert "mic-reconnect" in wake
