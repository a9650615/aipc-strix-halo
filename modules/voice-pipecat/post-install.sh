#!/bin/sh
# post-install.sh — voice-pipecat
# BUILD-TIME ONLY. No services started, no listeners probed.
set -eu

chmod +x /usr/bin/aipc-voice-once
chmod +x /usr/bin/aipc-voice-stream
chmod +x /usr/bin/aipc-voice-template
chmod +x /usr/bin/aipc-voice-say
chmod +x /etc/aipc/aipc-bluetooth-audio-recover
mkdir -p /var/lib/aipc-voice/persona/templates

ln -sf ../aipc-bluetooth-audio-recover.service \
    /usr/lib/systemd/user/default.target.wants/aipc-bluetooth-audio-recover.service
