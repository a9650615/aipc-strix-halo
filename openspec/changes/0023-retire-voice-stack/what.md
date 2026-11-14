# What

Remove the local voice stack's unit files, drop-ins and sleep-hook sections
from this image, now that `aipc_server` no longer references them (all seven
units are stopped+disabled on every release; see `why.md`).

## Requirements

- Remove these unit files from wherever this repo installs them into
  `/etc/systemd/system` (module(s) under `modules/`, likely `voice-pipecat`
  and whatever module owns `ai-sleep`):
  - `aipc-voice-wake.service`
  - `aipc-voice-stt-sensevoice.service`
  - `aipc-voice-tts-local.service`
  - `aipc-voice-tts-cosyvoice.service`
  - `aipc-voice-audio-front.service`
  - `aipc-ai-sleep-pre.service`
  - `aipc-ai-sleep-post.service`
- Remove their drop-ins, at least:
  - `aipc-voice-tts-cosyvoice.service.d/rocm.conf`
  - the drop-in(s) of `aipc-voice-wake.service`
  - any other `aipc-voice-*.service.d/` belonging to the removed units
- In `/usr/lib/systemd/system-sleep/aipc-ai-stack`, remove the `aipc-voice-*`
  sections only. Keep the restore of `aipc-mem0` and
  `aipc-agent-orchestrator`.
- Remove `aipc-voice-overlay.service` from `modules/voice-pipecat` (it is
  already masked on the host via `aipc_server`'s `retired-user-units.json`;
  see `retired-user-units.md` there).
- Not touched on purpose, keep as-is:
  - `asr-shim.service` (still used; confirmed active+enabled on the host).
  - `aipc-voice-mute.service` / `.target` (do not depend on
    `/var/lib/aipc-voice`).
  - `DESKTOP_UNITS` in `aipc_server`'s `server_mode_host.py` (desktop units
    server mode stops; keep while autostart exists — not this repo's file).
- Both render targets (bootc + ansible, see CLAUDE.md §4) must drop the same
  units; do not let one target keep a unit the other removes.
