#!/bin/sh
set -eu
# dnf5, not rpm-ostree: build-time install inside a container — the
# system is not booted via libostree there (see render_bootc.py).
dnf5 install -y rocm-smi amd-smi rocm-hip-runtime
dnf5 clean all
rm -rf /var/cache/libdnf5 /var/cache/dnf /var/log/dnf5.log /var/log/dnf.log
