from __future__ import annotations

from aipc_lib.modules import Module


def _has_hwdb(mods: list[Module]) -> bool:
    for m in mods:
        hwdb_dir = m.path / "files/etc/udev/hwdb.d"
        if hwdb_dir.is_dir() and any(hwdb_dir.glob("*.hwdb")):
            return True
    return False


def render(
    mods: list[Module],
    *,
    base: str,
    image_ref: str,
    build_date: str,
) -> str:
    lines: list[str] = []

    lines.append(f"FROM {base}")
    lines.append(f"ENV AIPC_IMAGE_REF={image_ref}")
    lines.append(f"ENV AIPC_BUILD_DATE={build_date}")
    lines.append("")

    # Build-time package install must use dnf5, not rpm-ostree: inside a
    # container build the system is not booted via libostree, so
    # `rpm-ostree install` exits with "This system was not booted via
    # libostree" (every weekly CI build failed this way from 2026-11-09,
    # after bazzite-dx:stable moved to F45). rpm-ostree remains the tool
    # for layered installs on the booted host; in a Containerfile the
    # upstream-recommended spelling is dnf5 (ublue-os/image-template
    # build.sh). Dedupe preserving order: several modules list the same
    # package (e.g. python3-pyyaml) and dnf5 must not see repeats.
    # Clean dnf cache/logs in the same layer or they bloat the image and
    # trip `bootc container lint` warnings on /var.
    all_pkgs = list(dict.fromkeys(pkg for m in mods for pkg in m.packages))
    if all_pkgs:
        lines.append(
            "RUN dnf5 install -y \\\n    "
            + " \\\n    ".join(all_pkgs)
            + " \\\n    && dnf5 clean all"
            + " \\\n    && rm -rf /var/cache/libdnf5 /var/cache/dnf /var/log/dnf5.log /var/log/dnf.log"
        )
        lines.append("")

    # aipc CLI itself: not module-owned (tools/ lives at repo root), but every
    # image needs it for `aipc doctor`/`aipc render` post-switch — was
    # previously a manual "pip install --user -e" runbook step
    # (openspec/changes/phase-0-foundation/tasks.md#8.5) that never actually
    # ran on a real deployed image.
    #
    # Symlink target is /usr/bin, not /usr/local/bin: on this bootc image
    # /usr/local is a symlink to /var/usrlocal, which doesn't exist yet at
    # build time (write goes to the read-only /usr layer, `ln` fails with
    # "No such file or directory") -- the same trap already hit and
    # documented in db-postgres's README and secrets-sops (503c175).
    lines.append("COPY tools/ /usr/lib/aipc/tools/")
    lines.append(
        "RUN python3 -m venv /usr/lib/aipc/tools/.venv "
        "&& /usr/lib/aipc/tools/.venv/bin/pip install --no-cache-dir /usr/lib/aipc/tools "
        "&& ln -sf /usr/lib/aipc/tools/.venv/bin/aipc /usr/bin/aipc"
    )
    lines.append("")

    for m in mods:
        if m.kargs:
            kargs_toml = ", ".join(f'"{k}"' for k in m.kargs)
            lines.append(
                "RUN mkdir -p /usr/lib/bootc/kargs.d && "
                f"printf 'kargs = [{kargs_toml}]\\n' "
                f"> /usr/lib/bootc/kargs.d/{m.name}.toml"
            )

        files_dir = m.path / "files"
        if files_dir.is_dir():
            lines.append(f"COPY modules/{m.name}/files/ /")

        modprobe_dir = m.path / "modprobe.d"
        if modprobe_dir.is_dir():
            lines.append(f"COPY modules/{m.name}/modprobe.d/ /etc/modprobe.d/")

        env_dir = m.path / "env"
        if env_dir.is_dir():
            lines.append(f"COPY modules/{m.name}/env/ /etc/aipc/env.d/{m.name}/")

        quadlet_dir = m.path / "quadlet"
        if quadlet_dir.is_dir():
            lines.append(f"COPY modules/{m.name}/quadlet/ /etc/containers/systemd/")

        post = m.path / "post-install.sh"
        if post.exists():
            tmp = f"/tmp/post-install-{m.name}.sh"
            lines.append(f"COPY modules/{m.name}/post-install.sh {tmp}")
            lines.append(f"RUN /bin/sh -eux {tmp} && rm -f {tmp}")

        if m.kargs or files_dir.is_dir() or modprobe_dir.is_dir() or env_dir.is_dir() or quadlet_dir.is_dir() or post.exists():
            lines.append("")

    if _has_hwdb(mods):
        lines.append("RUN systemd-hwdb update")
        lines.append("")

    lines.append("RUN bootc container lint")
    return "\n".join(lines) + "\n"
