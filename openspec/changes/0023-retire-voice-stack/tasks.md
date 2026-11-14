# Tasks

- [ ] 1.1 Confirm which module owns `aipc-voice-overlay.service` (likely
      `voice-pipecat`) and remove it there; cross-check against
      `aipc_server`'s `retired-user-units.md`.
- [ ] 1.2 Remove `aipc-voice-wake.service` + drop-in(s) from `voice-wake`.
- [ ] 1.3 Remove `aipc-voice-stt-sensevoice.service` from `voice-stt-sensevoice`.
- [ ] 1.4 Remove `aipc-voice-tts-local.service` from `voice-tts-kokoro`.
- [ ] 1.5 Remove `aipc-voice-tts-cosyvoice.service` + `rocm.conf` drop-in
      from `voice-tts-cosyvoice`.
- [ ] 1.6 Remove `aipc-voice-audio-front.service` from `voice-audio-front`.
- [ ] 1.7 Edit `voice-wake`'s `/usr/lib/systemd/system-sleep/aipc-ai-stack`
      to drop only the `aipc-voice-*` sections and the
      `aipc-ai-sleep-pre`/`aipc-ai-sleep-post` units; keep the
      `aipc-mem0` / `aipc-agent-orchestrator` restore.
- [ ] 1.8 Leave `asr-shim.service`, `aipc-voice-mute.service`/`.target`, and
      `DESKTOP_UNITS` untouched.
- [ ] 1.9 Render both targets (`tools/aipc render bootc`,
      `tools/aipc render ansible --check`) and confirm parity (CLAUDE.md §4).
- [ ] 1.10 Run each touched module's `verify.sh` (static/render tier only;
      no hardware here).
- [ ] 1.11 `bootc switch` + reboot on the physical Strix Halo box; run
      `aipc doctor`; confirm the seven units are gone (not just disabled)
      and voice-stack-unrelated services (asr-shim, audio, suspend/resume)
      are unaffected. Hardware-verified tier only — do not claim this from
      a render check.
- [ ] 1.12 Append the `docs/agent-log.md` row and commit with the
      Agent-Role/Agent-Run/Spec-Task trailers (CLAUDE.md §11).
- [ ] 1.13 Once this change is live, drop the then-harmless
      `retired-units.json` entries in `aipc_server` in a later release (see
      that repo's `docs/operations/retire-voice-stack.md`).
