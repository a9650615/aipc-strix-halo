# How

Grounded in a `modules/` scan done when filing this proposal (2026-11-15):

- `modules/voice-wake/` installs `aipc-voice-wake.service`, its drop-in(s),
  and `/usr/lib/systemd/system-sleep/aipc-ai-stack` (the sleep hook that
  also defines/references `aipc-ai-sleep-pre`/`aipc-ai-sleep-post`). This is
  the module to edit for the sleep-hook change in `what.md`, and for
  `aipc-voice-wake.service`.
- `modules/voice-stt-sensevoice/` installs `aipc-voice-stt-sensevoice.service`.
- `modules/voice-tts-kokoro/` installs `aipc-voice-tts-local.service`
  (`aipc_tts_local` server — the unit name and the module name differ).
- `modules/voice-tts-cosyvoice/` installs `aipc-voice-tts-cosyvoice.service`
  and its `rocm.conf` drop-in.
- `modules/voice-audio-front/` installs `aipc-voice-audio-front.service`.
- `modules/voice-pipecat/` is the one with `aipc-voice-status` and likely
  `aipc-voice-overlay.service` — recheck before editing; not confirmed by
  this scan.

Per CLAUDE.md §9, removing units from `files/` and `post-install.sh` only
reaches render-verified (`tools/aipc render bootc`, `tools/aipc render
ansible --check`) without physical access to the Strix Halo box. Treat the
actual boot/sleep behaviour (does the machine still suspend/resume cleanly
once the sleep hook loses its voice sections?) as hardware-verified-only,
and say so plainly in the task report rather than claiming more.

Do not delete `/var/lib/aipc-voice` or any already-downloaded voice-model
weights as part of this change — `aipc_server`'s note says this repo's
`deploy/` already has no `/var/lib/aipc-voice`, i.e. that path is this
repo's concern, not a live-host file to touch from here.
