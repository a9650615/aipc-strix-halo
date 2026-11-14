# Why

Boss agreed on 2026-11-13 to retire the unused local voice stack. On the
`aipc_server` side, `deploy/retired-units.json` now lists the seven voice/
ai-sleep units and `deploy/platform-release.sh`'s `retire_units` step stops,
disables and clears the failed state of each one that exists in
`/etc/systemd/system` on every release. That step is confirmed live on the
host: all seven units are `disabled`+`inactive` as of 2026-11-15 (release sha
`df8cd9b`).

`aipc_server` only reacts to units this repo (`aipc-strix-halo`) installed; it
never deletes a unit file, drop-in or script. The unit files, their drop-ins,
and the voice-stack code under `modules/voice-pipecat` and
`/usr/lib/systemd/system-sleep/aipc-ai-stack` are still shipped by this image
and still exist on disk, just stopped. See
`~/orca/workspaces/aipc_server/headless-r7-r1/docs/operations/retire-voice-stack.md`
for the full handoff note from that repo.
