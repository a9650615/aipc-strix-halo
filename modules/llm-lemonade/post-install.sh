#!/bin/sh
# post-install.sh — llm-lemonade
# Build-time only: enable the unit (a symlink write, not a running
# process) and stage the port marker. NO systemctl --now (build has no
# running init) and no device check here — the build container never has
# /dev/accel/accel0 regardless of the real target machine, so gating
# `systemctl enable` on it here would always skip it. The unit's own
# ConditionPathExists=/dev/accel/accel0 is what actually gates whether the
# service starts, evaluated for real at boot on the deployed machine.
set -eu

mkdir -p /etc/aipc/env.d/llm-lemonade
printf '8001\n' > /etc/aipc/env.d/llm-lemonade/port

chmod 0755 /usr/lib/aipc/llm-lemonade/configure-lemonade.sh
chmod 0755 /usr/lib/aipc/llm-lemonade/ensure-resident-small.sh
chmod 0755 /usr/lib/aipc/llm-lemonade/lemonade-idle-release.py
# Live path used by aipc-resident-small.service (SELinux-friendly under /etc)
mkdir -p /etc/aipc/llm-lemonade
cp -a /usr/lib/aipc/llm-lemonade/ensure-resident-small.sh \
  /etc/aipc/llm-lemonade/ensure-resident-small.sh
cp -a /usr/lib/aipc/llm-lemonade/lemonade-idle-release.py \
  /etc/aipc/llm-lemonade/lemonade-idle-release.py
chmod 0755 /etc/aipc/llm-lemonade/ensure-resident-small.sh
chmod 0755 /etc/aipc/llm-lemonade/lemonade-idle-release.py

systemctl enable lemonade.service
# Pin + warm resident-small (FLM) after lemonade so LRU cannot evict the
# always-on NPU chat model (see ensure-resident-small.sh header).
#
# These two units ship under files/usr/lib/systemd/system/ and are enabled
# with symlinks in /usr/lib/systemd/system/*.wants/ — NOT `systemctl
# enable`, which writes symlinks into /etc. On 2026-11-29 a host /etc sync
# (platform-release) rewrote /etc/systemd/system without this module's
# units, deleting aipc-lemonade-idle-release.{service,timer} and
# aipc-resident-small.service plus their /etc wants symlinks from the
# booted deployment (the same-image staged deployment kept them). Image
# /etc is also subject to ostree 3-way-merge deletion semantics, so a
# local /etc deletion would persist across rebases. /usr/lib is immutable
# image territory: neither sync nor merge can delete the units or their
# enablement. (lemonade.service stays under files/etc/systemd/system/ —
# its live /etc copy is intentionally host-customised; out of scope here.)
mkdir -p /usr/lib/systemd/system/timers.target.wants \
         /usr/lib/systemd/system/multi-user.target.wants \
         /usr/lib/systemd/system/lemonade.service.wants
ln -sf ../aipc-lemonade-idle-release.timer \
  /usr/lib/systemd/system/timers.target.wants/aipc-lemonade-idle-release.timer
ln -sf ../aipc-resident-small.service \
  /usr/lib/systemd/system/multi-user.target.wants/aipc-resident-small.service
ln -sf ../aipc-resident-small.service \
  /usr/lib/systemd/system/lemonade.service.wants/aipc-resident-small.service
