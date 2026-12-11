# AI PC Setup

A reproducible, modular setup for transforming an **AMD Ryzen AI MAX+ 395 (Strix Halo)** workstation into a local-first AI assistant, RAG-equipped knowledge worker, agentic operator, gaming console, and developer rig — all on a single immutable Linux base, defined declaratively.

---

## 1. Hardware

| Component | Spec |
|---|---|
| CPU | AMD Ryzen AI MAX+ 395 (Strix Halo APU, Zen 5) |
| iGPU | Radeon 8060S, 40 CUs, gfx1151 |
| NPU | XDNA 2, ~50 TOPS |
| RAM | 128 GB DDR5X-8000 (unified, shared across CPU/iGPU/NPU) |
| Storage | NVMe (BTRFS planned for system + model subvolumes) |
| Display | Single monitor at v1; satellite/headless extensible |
| Audio | USB / Bluetooth mic + speaker/headset |

The 128 GB unified memory is the defining capability — large LLMs (70B-class Q4) can coexist with multiple inference daemons and desktop workload without VRAM management gymnastics.

---

## 2. Goals

1. **Always-on local AI assistant (closed loop)** — hear → think → speak → remember → manage as one product loop, not a pile of CLIs. Standing baseline: SenseVoice (STT) → `resident-small` via LiteLLM `/chat` → Kokoro (TTS) + mem0, with localhost portal for status and voice “open dashboard”. Heavy agent/122B models are optional role layers on top. Details: `docs/voice-pipeline.md`.
2. **Persistent intelligence** — RAG over personal documents, code, browser, screen, and email/calendar; long-term memory of facts, preferences, and conversations via mem0 (part of the always-on closed loop).
3. **Capable agent layer** — multi-agent orchestration (code/shell, browser, screen-control, file/calendar) coordinated by LangGraph, with broad tool surface via MCP.
4. **First-class gaming** — SteamOS-equivalent gamescope session, AI overlay callable by voice for game strategy assistance.
5. **Developer rig** — VSCode + Zed + Neovim; Node + Python distrobox; Continue.dev + Cline + Aider + Goose + Claude Code, all sharing one LiteLLM gateway, giving a Claude-Code-equivalent local experience.
6. **Reproducible installer** — entire system declared in this repo; rebuild from scratch in under an hour; identical on every install.
7. **Modular (Lego-style)** — each capability is an independent module; the base system is immutable and cannot be corrupted by customisation.

---

## 3. Non-Goals

| Excluded | Reason |
|---|---|
| Windows / dual boot | User chose pure Linux explicitly |
| SteamOS upstream | Strix Halo not officially supported; bazzite-dx covers the same UX |
| Cursor / closed-source IDE-bundled AI | Not local-first |
| Obsidian / Notion sync (v1) | User did not select; OpenSpec change can add later |
| Discord / Slack / Telegram chat ingest (v1) | Same as above |
| Multi-user host | Single-user workstation |
| iOS dev | Not possible on Linux |
| Mobile / tablet voice satellites (v1) | Pipecat transport keeps the path open for v2 |

---

## 4. Architecture Decisions (locked)

| # | Decision | Choice |
|---|---|---|
| Q1 | OS strategy | Pure Linux, no Windows |
| Q1.5 | Migration from preinstalled Win11 Home | Full wipe; documented pre-flight + BIOS prep in §9.1-9.2 |
| Q2 | Distribution | bazzite-dx (Universal Blue, Fedora bootc base) |
| Q2.5 | Module rendering | `modules/` shared source; `targets/bootc/` (primary) + `targets/ansible/` (fallback) |
| Q3 | LLM stack | LiteLLM gateway + Lemonade SDK (NPU + iGPU/Vulkan, primary local backend as of 2026-07-05) + Ollama (iGPU, installed/enabled but idle — no aliases registered) + vLLM (on-demand) |
| Q4 | Voice pipeline | Pipecat orchestrator; openWakeWord (NPU); Silero VAD; SenseVoice (short Chinese) + Paraformer-zh-streaming (long/streaming Chinese); CosyVoice 2 (Chinese TTS) + Kokoro/Piper (English/fallback) |
| Q5 | RAG + Memory | mem0 + Qdrant + Postgres/pgvector + bge-m3 embeddings + bge-reranker-v2-m3; ingest desktop docs, code, browser history+bookmarks, screen+OCR, email+calendar |
| Q6 | Agent framework | LangGraph orchestrator + Open Interpreter (code/shell) + browser-use (web) + Computer-Use (Qwen2-VL + xdotool) + MCP gateway; main brain Hermes-3-70B or Qwen2.5-72B-Instruct (Phase 0 bake-off) |
| Q7 | Gaming | gamescope session + voice-callable AI overlay (Bluetooth headset primary) + smart-prompt strategy RAG (ask once on game launch) + shared mem0 with desktop |
| Q8a | Install | Vanilla bazzite-dx ISO + `bootstrap.sh` `bootc switch` to our image |
| Q8b | Secrets | SOPS + age, encrypted YAML in repo, private key on USB/YubiKey |
| Q8c | Model weights | Independent BTRFS subvolume at `/var/lib/aipc-models`, bind-mounted into containers; not baked into image |
| Q8d | First-boot | Interactive CLI wizard (`aipc init`), supports `--non-interactive --config foo.yaml` for unattended |
| Q8e | Updates | Dual-tag: `:rolling` (weekly upstream sync) + `:stable` (monthly cut); user selects per deployment |
| Q9a | Dev languages | Node + Python distrobox templates at v1 (Go/Rust/Android via OpenSpec change later) |
| Q9b | Editors | VSCode + Zed + Neovim (LazyVim) |
| Q9c | AI coding | Continue.dev (autocomplete) + Cline (VSCode agentic) + Aider (terminal pair) + Goose (Claude-Code-like CLI) + Claude Code (Anthropic CLI, user's API key) |

---

## 5. System Topology

```
┌──────────────────────────────────────────────────────────────────────────┐
│ Hardware: Strix Halo + 128GB unified RAM                                 │
├──────────────────────────────────────────────────────────────────────────┤
│ Fedora bootc kernel (kargs tuned for unified memory + XDNA + ROCm)       │
├──────────────────────────────────────────────────────────────────────────┤
│ bazzite-dx base image (read-only)                                        │
├──────────────────────────────────────────────────────────────────────────┤
│ aipc image layer (this repo, built via Containerfile, hosted on ghcr.io) │
│ - Phase 0 system tuning, ROCm 7, XDNA driver, Lemonade SDK               │
│ - Phase 1-6 runtime daemons baked as Podman quadlets                     │
│ - SOPS-encrypted secret blobs                                            │
├──────────────────────────────────────────────────────────────────────────┤
│ Distrobox containers (mutable dev envs: Node, Python, general)           │
├──────────────────────────────────────────────────────────────────────────┤
│ Bind-mounted state                                                       │
│ - /var/lib/aipc-models    (BTRFS subvol, model weights)                  │
│ - /var/lib/aipc-state     (BTRFS subvol, mem0 / qdrant / postgres data)  │
│ - /home/$USER             (BTRFS subvol, user data)                      │
└──────────────────────────────────────────────────────────────────────────┘
```

---

## 6. Data Flow (Voice + Memory + Agent Loop)

```
microphone
   │
   ▼
openWakeWord  (NPU, always-on, < 2W)
   │  wake event
   ▼
Silero VAD   (NPU)
   │  speech segment
   ▼
SenseVoice / Paraformer-zh-streaming  (iGPU)
   │  text
   ▼
Pipecat handler
   │
   ├─→ mem0.search(user_id, recent_episodes)
   ├─→ RAG.search(query)  → Qdrant + reranker
   │
   ▼
LiteLLM gateway
   │ routed by model name
   ├─→ Lemonade (NPU + iGPU/Vulkan) : resident-small, coder-agentic, ornith-35b (primary local backend)
   ├─→ Ollama (iGPU)     : installed/enabled, currently idle — no aliases registered
   └─→ vLLM (iGPU)       : high-throughput / vision (on demand)
   │  response stream
   ▼
LangGraph agent (if tool use required)
   ├─→ Open Interpreter (code/shell)
   ├─→ browser-use      (web)
   ├─→ Computer-Use     (screen)
   ├─→ MCP gateway      (100+ tools)
   └─→ File / Calendar / Search tools
   │  final reply
   ▼
CosyVoice 2 / Kokoro / Piper  (iGPU/CPU)
   │
   ▼
speaker / Bluetooth headset

Side-effects:
   • mem0.add(conversation) — auto-extract facts and episodes
   • RAG.ingest(any new artefacts referenced)
```

---

## 7. Module Inventory (60 module directories across 7 phases: 41 enabled, 19 disabled)

Module structure (each module follows the same shape):

```
modules/<name>/
├── README.md            # what / how / depends-on
├── packages.txt         # rpm-ostree / dnf packages (consumed by both targets)
├── files/               # tracked file overlays
├── env/                 # environment vars (sourced at boot)
├── quadlet/             # Podman quadlet units (services)
├── kargs.conf           # kernel cmdline additions (Phase 0 only)
├── modprobe.d/          # kernel module params (Phase 0 only)
├── post-install.sh      # idempotent setup (image build time)
└── verify.sh            # health check, used by `aipc doctor`
```

### Phase 0 — System Foundation

| Module | Purpose | Status |
|---|---|---|
| `system-unified-memory` | UMA min, `amdgpu.gttsize`, HSA env, "Mac-like" memory pool | enabled |
| `system-base` | Base packages, locale, timezone, networking, firewalld profile | enabled |
| `secrets-sops` | SOPS + age installation, key locations | enabled |
| `system-asus-input` | ASUS input-device support for the ROG Flow Z13 (GZ302EA) | enabled |
| `system-hardware-power-guard` | Battery back-feed guard daemon: clamp CPU on weak AC, persist charge cap | enabled |
| `system-suspend-gpu-guard` | Blocks suspend while the amdgpu compute queue is busy (AC only) | enabled |
| `system-memory-oom-guard` | Unified-memory-aware OOM watchdog (total RAM pressure + swap) | disabled |

### Phase 1 — AI Runtime

| Module | Purpose | Status |
|---|---|---|
| `ai-rocm` | ROCm 7 stack (HIP runtime, rocm-smi, etc.) | disabled |
| `ai-xdna` | amd-xdna driver + Lemonade SDK userspace | disabled |
| `llm-litellm` | Gateway daemon + router config | enabled |
| `llm-lemonade` | NPU inference service (small / routing models) | enabled |
| `llm-ollama` | iGPU inference service — installed/enabled but idle as of 2026-07-05 (no aliases registered; Lemonade is the primary local backend, see `llm-lemonade`) | enabled |
| `llm-vllm` | High-throughput / vision inference (on-demand) | disabled |
| `llm-models` | `models.yaml` manifest + `aipc models sync` | enabled |

### Phase 2 — Knowledge & Memory

| Module | Purpose | Status |
|---|---|---|
| `db-postgres` | Postgres + pgvector quadlet | enabled |
| `db-qdrant` | Qdrant quadlet | disabled |
| `rag-embedder` | bge-m3 + reranker service | enabled |
| `rag-ingest` | Watcher daemons: desktop docs, code repos, browser, screen+OCR, email+calendar | disabled |
| `memory-mem0` | mem0 server, LiteLLM integration | enabled |

### Phase 3 — Voice (retired local service stack)

As of the `0023-retire-voice-stack` change, local voice systemd units are no
longer shipped or enabled by the image. Module source remains for reference;
the former always-on loop below is not active by default:

```text
mic → SenseVoice :9001 → local intent (e.g. open portal) OR /chat :4100
      (resident-small via LiteLLM :4000 + mem0 :7000) → Kokoro :8880 TTS
      + notify · manage UI: system-aipc-portal :7080
```

| Module | Purpose | Status |
|---|---|---|
| `voice-pipecat` | One-shot loop client (`aipc-voice-once`), hotkey, local intents, TTS router | enabled |
| `voice-wake` | openWakeWord (NPU, ONNX) + wake-word training docs | enabled |
| `voice-audio-front` | Localhost audio front gate for the always-on voice loop | enabled |
| `voice-stt-sensevoice` | SenseVoice-Small service (short utterance) — **hear** | enabled |
| `voice-stt-paraformer` | Paraformer-zh-streaming service (long / dictation) | disabled |
| `voice-tts-cosyvoice` | CosyVoice 2 service (Chinese clone TTS; preferred when ready) | disabled |
| `voice-tts-kokoro` | Kokoro service (English + Chinese fallback) — **speak** | enabled |
| `system-aipc-portal` | Localhost management homepage (`aipc portal`) — **manage** | enabled |

Control plane: `aipc voice status|loop|start`, `aipc portal open`,  
`aipc models use agent|122b|free|voice` (heavy LLMs only; `voice` frees
APU/UMA for Cosy ROCm TTS vs Vulkan agent thrash).  

Canonical write-up: **`docs/voice-pipeline.md`** (closed-loop diagram, baseline table, voice→dashboard phrases).

### Phase 4 — Agent

| Module | Purpose | Status |
|---|---|---|
| `agent-orchestrator` | LangGraph `/chat` entry for the voice loop; default model `resident-small` (`AIPC_SUPERVISOR_MODEL` override); mem0 recall/remember | enabled |
| `assistant-aggregator` | Modular super-aggregator hub between the host assistant loop and pluggable backends | enabled |
| `assistant-chatgpt` | Online ChatGPT backend (Playwright Chromium profile) for `assistant-aggregator` | enabled |
| `agent-code-shell` | Open Interpreter wrapper | disabled |
| `agent-browser` | browser-use + Playwright | disabled |
| `agent-screen-control` | Qwen2-VL + xdotool/ydotool + window blacklist + session gate | enabled |
| `agent-tools-files` | File system tools | enabled |
| `agent-tools-calendar` | Calendar + Email (CalDAV / IMAP) tools | disabled |
| `agent-tools-search` | SearXNG self-host + search tool | disabled |
| `agent-tools-usage` | AI coding usage/quota lookup for Daily Assistant (`usage_lookup`) | enabled |
| `agent-mcp-gateway` | MCP server registry + gateway daemon | disabled |
| `agent-gate` | Permission gate: grant/revoke/check/audit for risky actions (UNIX-socket RPC, `aipc-agent-gate.service`) | enabled |

### Phase 5 — Gaming

| Module | Purpose | Status |
|---|---|---|
| `gaming-base` | gamescope session, controller mapping, HUD presets | disabled |
| `gaming-ai-overlay` | In-game voice overlay (wake word stays active) + floating HUD | disabled |
| `game-strategy-rag` | Smart-prompt strategy ingest (Fextralife / wikis / Chinese wikis) | disabled |

### Phase 6 — Dev

| Module | Purpose | Status |
|---|---|---|
| `dev-cli` | fish/gh/zoxide/bat/eza + fonts (build-time); starship/lazygit/ghostty/mise/atuin documented as manual installs | enabled |
| `dev-editors` | Zed (primary) + VSCode (secondary), runtime Flatpak installs + fonts | enabled |
| `dev-distrobox-templates` | Node, Python distrobox-assemble templates (INI syntax) | enabled |
| `dev-ai-continue` | Continue.dev → LiteLLM config | enabled |
| `dev-ai-cline` | Cline (VSCode) → LiteLLM config | enabled |
| `dev-ai-aider` | Aider → LiteLLM config | enabled |
| `dev-ai-goose` | Goose → LiteLLM + MCP config | enabled |
| `dev-ai-claude-code` | Claude Code CLI | enabled |
| `dev-ai-opencode` | OpenCode CLI → LiteLLM config | enabled |
| `dev-ai-warp` | Warp AI-native terminal, installed from its own repo | enabled |
| `dev-ai-hermes-webui` | Reproducible integration of the Hermes WebUI (local Hermes web UI) | enabled |
| `dev-ai-codexbar-usage` | CodexBar Python port — `aipc-usage` / `aipc usage show|cost|serve` provider windows | enabled |
| `dev-ai-codexbar-gui` | CodexBar PySide6 tray GUI — polls local usage HTTP server | enabled |
| `ccs` | CCS — multi-provider Claude Code/Codex/Droid switcher, `aipc` profile → LiteLLM | enabled |
| `dev-ai-mcp-dev-servers` | GitHub / FS / Playwright MCP servers (blocked on phase-4-agent) | disabled |

### Phase 7 — Ops

| Module | Purpose | Status |
|---|---|---|
| `ops-backup` | BTRFS snapshot policy (snapper) for mem0 / Qdrant / Postgres / `/home` | disabled |
| `ops-doctor` | `aipc doctor` health check (rocm-smi, xdna-smi, service status, model presence) | disabled |
| `ops-firstboot` | First-boot wizard (`aipc init`) — name, voice, models, Steam, API keys | enabled |

---

## 8. Build & Deploy

```
┌─────────────────────────┐
│  modules/  (source)     │  ← single source of truth
└──────┬──────────┬───────┘
       │          │
       ▼          ▼
┌──────────┐  ┌──────────┐
│ targets/ │  │ targets/ │
│ bootc/   │  │ ansible/ │
│ Container│  │ playbook │
│ file     │  │ (gener.) │
└────┬─────┘  └─────┬────┘
     │              │
     ▼              ▼
 GitHub Actions   Ansible (manual)
     │
     ▼
ghcr.io/<user>/aipc:rolling
ghcr.io/<user>/aipc:stable
ghcr.io/<user>/aipc:YYYY-MM-DD
```

CI tags:

| Tag | Refresh | Promotion |
|---|---|---|
| `:rolling` | Weekly (rebases on upstream bazzite-dx) | Automatic (main builds only) |
| `:stable` | Monthly | Manual: re-tag the latest rolling that has passed `aipc doctor` (main dispatch only) |
| `:YYYY-MM-DD` | Each successful build | Immutable, for rollback (main builds only) |
| `:ci-pr-<n>` | Each pull-request build (push skipped for forks) | Test only; never boot aipc from it |
| `:ci-test-<branch>-<date>` | Manual dispatch on a feature branch | Test only |

Tag safety (since PR #1, see `docs/system-update.md`): only `main` builds may
move the live `:rolling`/`:stable`/date tags. PR and feature-branch builds
publish under `ci-*` tags so an unreviewed branch can never overwrite the
image aipc is currently booted from. Rendered outputs are generated and
gitignored: `targets/bootc/Containerfile` (workflow-local name;
`aipc render bootc` default is `Containerfile.generated`) and
`targets/ansible/site.generated.yml`.

---

## 9. Install Flow

> No USB stick available? See **§9 Alt: Windows-Direct Install (No USB Required)** below for a path installed entirely from the running Windows host.

The machine ships from the vendor with **Windows 11 Home preinstalled**. Migration is one-way: Windows is wiped. The flow below assumes the user has another machine (e.g., a Mac) available to prepare the USB installer.

> **The very first time** this project is built (by the project owner), the published aipc image does not yet exist. In that case: complete §9.1 through §9.4 to land on vanilla bazzite-dx, then jump to §10 Phase 0 Hardware Verification. Only after the first :rolling tag is pushed to ghcr.io do §9.5 and §9.6 become applicable. Subsequent installs (rebuilds, friends, replacements) run §9.1 → §9.6 end to end.

### 9.1 Pre-flight on Windows (one-time, before wipe)

```
[ ] Sign out of Microsoft account (Settings → Accounts → Your info → Sign out)
[ ] Back up BitLocker recovery key from account.microsoft.com/devices (insurance)
[ ] Back up any Windows-only data to external drive or NAS
    - /Users/<you>/Documents, Desktop, Downloads, Pictures, Videos
    - Browser bookmarks export (.html) and password CSV if not in cloud
    - Steam library list (so we know what to re-download on Linux)
    - Save list of installed apps (`winget list > apps.txt` in PowerShell)
[ ] Record Windows OEM product key (in case of future warranty support)
    - PowerShell: (Get-WmiObject -query 'select * from SoftwareLicensingService').OA3xOriginalProductKey
[ ] Note current BIOS version and firmware build
[ ] Confirm the machine has no vendor-locked recovery partition that wipes silently
[ ] Disable BitLocker on the system drive (Settings → Privacy → Device encryption → Off)
    Otherwise the bazzite installer cannot resize / wipe encrypted partitions cleanly.
```

### 9.2 BIOS Preparation (one-time)

Reboot to BIOS (Del / F2 at POST). Apply once and save:

```
[ ] CPU / RAM:
      - Enable EXPO / DOCP profile (DDR5X-8000 official speed)
      - Enable Smart Access Memory (Resizable BAR)
[ ] Integrated Graphics:
      - UMA Frame Buffer Size: minimum (512 MB or 1 GB)
        (Strix Halo treats the rest of the 128 GB pool as dynamic GTT)
[ ] Security:
      - Secure Boot: Disabled
        (bazzite-dx supports Secure Boot with a one-time MOK enrolment; for v1
         we recommend Disabled and revisit in an OpenSpec change later)
      - TPM: enabled (left untouched)
[ ] Boot:
      - Boot mode: UEFI only (no CSM / Legacy)
      - Set USB stick first in boot priority
[ ] Save and exit.
```

### 9.3 USB Installer Creation (from macOS, since the user is on Mac)

```
# On the Mac:
1. Download vanilla bazzite-dx ISO:
       https://download.bazzite.gg/bazzite-stable-amd64.iso
2. Verify SHA-256 against the .CHECKSUM file from bazzite.gg.
3. Identify the USB stick (≥ 16 GB; the ISO is ~7.9 GB, an "8 GB" stick may not fit):
       diskutil list
4. Unmount (NOT eject):
       diskutil unmountDisk /dev/diskN
5. Write the ISO:
       sudo dd if=/path/to/bazzite-dx.iso of=/dev/rdiskN bs=4m status=progress
6. Eject:
       diskutil eject /dev/diskN
```

(Alternative: balenaEtcher for a guided GUI flow. Avoid Rufus — Windows only and rewrites bootloader; the raw `dd` write is what bazzite expects.)

### 9.4 Bazzite-DX Install on the AI PC

```
[ ] Insert USB, power on, hit F12 / F11 for one-time boot menu
[ ] Select the USB → bazzite installer boots
[ ] Choose: "Erase entire disk and install" → bazzite layout (BTRFS, /home and /var-home subvolumes)
[ ] Set hostname (e.g., `aipc-strix`), timezone, locale, username
[ ] Wait ~10 minutes
[ ] Reboot, remove USB
[ ] First boot into vanilla bazzite-dx desktop
```

⚠ **Strix Halo Wi-Fi 7 + Bluetooth firmware** may need network at install for full functionality. Bazzite-dx ships kernel ≥ 6.14 which has the firmware; verify in §9.6. If Wi-Fi fails to initialise on first boot, plug in Ethernet (or USB-Ethernet) for the bootstrap step.

### §9 Alt: Windows-Direct Install (No USB Required)

**This section describes an alternative install path that boots the bazzite-dx installer directly from the machine's own NVMe via an EFI boot manager dropped into the ESP from Windows. Use this path ONLY if you cannot acquire a USB stick.**

The USB path (§9.3–§9.4) remains the primary recommendation: faster, lower-risk, with years of community documentation. The Windows-direct path is for users who cannot acquire a USB stick but who have a working Windows 11 install, UEFI firmware, and ≥150 GB of unallocated NVMe space.

**Prerequisites:**
- Windows 11 installed and booting
- UEFI firmware (not Legacy/CSM)
- ≥150 GB of unallocated NVMe space
- No USB stick available

**Key design decisions:**

| Decision | Choice | Rationale |
|---|---|---|
| **D1: EFI boot manager** | rEFInd 0.14+ | Ships Windows-side installer (`refind-install.bat`), registers via `bcdedit`/NVRAM, stable ISO chainload, mature project |
| **D2: ISO boot method** | Extract vmlinuz + initrd + LiveOS | Mount ISO, copy kernel/initrd to ESP, LiveOS to exFAT partition. More reliable than chainloading raw ISO across firmware variants |
| **D3: Disk layout** | 30 GB exFAT AIPC_LIVE partition + 120 GB unallocated | LiveOS squashfs can exceed FAT32's 4 GiB limit. Two-step shrink: Windows → 150 GB unallocated → carve 30 GB for AIPC_LIVE, leave 120 GB for bazzite |
| **D4: Windows handling** | Dual-boot 30 days, then wipe | Wiping same-session is high-risk (no rollback if Linux fails). After 30-day soak (`aipc doctor` green), user manually removes Windows + 30 GB partition |
| **D5: Recovery without USB** | WinRE + System Image Backup | WinRE lives on hidden Windows partition, reachable via Shift+Restart. Pre-flight requires System Image Backup to NAS/OneDrive/second internal drive (NOT USB) |
| **D6: Secure Boot** | Disabled (unchanged from §9.2) | rEFInd supports Secure Boot via shim, but MOK key enrolment is advanced setup. Defer to later OpenSpec change |
| **D7: Default status** | Opt-in alternative, not default | USB path is faster and lower-risk. Windows-direct is fallback when USB unavailable. |

**Cross-references:**
- §9.1 Pre-flight on Windows (unchanged, plus mandatory System Image Backup)
- §9.2 BIOS Preparation (unchanged — no new BIOS settings for this path)
- §9.5 Bootstrap to the aipc Image (converges on same vanilla bazzite-dx state)
- §9.6 First-boot Wizard (unchanged — same `aipc init` flow)
- §9.7 Rollback Insurance (same GRUB previous deployment mechanism)
- §9.8 Time Estimate (same ~2.5 hours total)

**Runbook:** See `docs/install-windows-direct-runbook.md` for step-by-step walkthrough (~30 numbered steps) with screenshot placeholders grouped into Pre-flight, EFI loader setup, Disk partitioning, Boot flow, and Post-install cleanup (30-day deferred).

**Recovery path:** WinRE (Shift+Restart → Troubleshoot → Advanced → System Image Recovery) restores from the pre-flight System Image Backup. No USB stick required at any point. WinRE lives on a hidden Windows partition and boots independently of the main bootloader.

**Dual-boot soak period:** Both Windows and bazzite-dx remain bootable via rEFInd menu for 30 days. After `aipc doctor` has been green for ≥30 days and the user confirms Windows rollback is not needed, the Windows partition and 30 GB install partition are removed with:
- Future `aipc disk wipe-windows` CLI (interactive confirmation, `aipc doctor` precondition, auto-extends BTRFS)
- Manual fallback: `gparted` + `btrfs filesystem resize` (documented in runbook)

**Boot flow summary:**
1. From Windows: download rEFInd 0.14.0+, verify SHA-256, run `refind-install.bat` as administrator
2. Shrink Windows C: by 150 GB → create 30 GB exFAT AIPC_LIVE partition → extract vmlinuz + initrd to ESP, LiveOS to AIPC_LIVE
3. Reboot → rEFInd menu → select "bazzite-installer" → installer boots from local ISO
4. Bazzite installer: target 120 GB unallocated (NOT "use entire disk") → bazzite-dx installs
5. Post-install: rEFInd menu shows bazzite-dx + Windows Boot Manager → verify both boot
6. After 30-day soak: wipe Windows + 30 GB partition → extend BTRFS

**Risks and mitigations:**
| Risk | Mitigation |
|---|---|
| Bricked bootloader → no install media | WinRE on disk + mandatory pre-flight System Image Backup (D5) |
| rEFInd not registering on this firmware | `bcdedit` chainload fallback documented in runbook (Q1) |
| Bazzite installer wipes Windows by accident | "Install to unallocated space only" (D4), explicit user disk selection step, no automation |
| 30-day dual-boot soak forgotten → disk waste | `aipc doctor` adds "stale Windows partition detected, day N of soak" note (future work) |

**Convergence:** Both paths (R6a USB Live and R6b Windows-direct) converge on the same vanilla bazzite-dx host state before `install-aipc-linux.sh` runs (which delegates to the bootstrap phases). From that point onward, §9.5 Bootstrap and §9.6 First-boot Wizard are identical.

### 9.5 Bootstrap to the aipc Image

```
[ ] Open a terminal (Konsole, default in bazzite-dx)
[ ] Verify network (Ethernet or Wi-Fi)
[ ] Run:
       ./install-aipc-linux.sh          # guided menu (recommended)
       # or: curl -fsSL https://raw.githubusercontent.com/a9650615/aipc-strix-halo/main/tools/bootstrap.sh | bash
    The guided menu shows the install journey, preconditions, and recovery info.
    Direct/curl mode runs bootstrap phases without the menu:
       a. Probes hardware (XDNA presence, gfx1151, RAM size)
       b. Asks: "switch to :stable (recommended) or :rolling?"
       c. Imports the user's age public key (from prompt or USB)
       d. `bootc switch ghcr.io/<user>/aipc:<tag>`
       e. Triggers reboot
[ ] Machine reboots into the aipc image
```

### 9.6 First-boot Wizard (`aipc init`)

```
[ ] On first login after bootc switch, `aipc init` auto-runs (systemd user unit)
    Wizard steps:
       a. Hardware report (rocm-smi / xdna-smi snapshot)
       b. Ask name + voice profile (CosyVoice voice clone optional)
       c. Ask primary language (zh-TW default for this user)
       d. Ask which agents to enable (file / browser / screen / calendar / search)
       e. Ask for API keys (Anthropic, OpenAI, search providers) — optional, encrypted via SOPS
       f. Ask Steam credentials — optional
       g. Pull model weights to /var/lib/aipc-models (~50-100 GB, takes time)
       h. Start service tree (LiteLLM → Lemonade → Ollama → Pipecat → …)
[ ] `aipc doctor` runs final verification
[ ] Voice assistant active; say wake word to begin
```

### 9.7 Rollback Insurance

At every step, the **previous deployment** stays bootable from GRUB. If anything goes wrong post-bootc-switch:

```
1. Reboot, hold Spacebar at firmware → GRUB
2. Choose "ostree previous deployment"
3. Boot back to vanilla bazzite-dx
4. Investigate, fix, retry bootc switch
```

If both deployments are unbootable, the bazzite USB stick re-installs from scratch in 10 minutes. User data on `/var/home` and `/var/lib/aipc-models` survives a reinstall when the BTRFS layout is preserved (advanced; see `docs/live-hotfix-workflow.md` for the live-copy vs image-copy path rules and `docs/system-update.md` for the scripted update/rollback flow).

### 9.8 Time Estimate

| Step | Time |
|---|---|
| §9.1 Windows pre-flight | 30 min |
| §9.2 BIOS prep | 10 min |
| §9.3 USB creation | 15 min |
| §9.4 Bazzite install | 15 min |
| §9.5 Bootstrap + bootc switch | 20 min (image pull) |
| §9.6 First-boot wizard + model pull | 30-90 min (depends on bandwidth) |
| **Total first-time install** | **~2.5 hours** |

Subsequent rebuilds (same machine, different machine, friend's machine) skip §9.1 and complete in ~1 hour.

---

## 10. Phase 0 Hardware Verification Checklist

Phase 0 is intentionally manual-first: verify the hardware on the actual AMD Ryzen AI MAX+ 395 machine **before committing any of the stack to a Containerfile**. The project owner runs this once on the first install, on top of vanilla bazzite-dx (after §9.1-§9.4). Everything below the line then becomes a tracked module.

```
[ ] BIOS: UMA framebuffer set to minimum (512 MB or 1 GB)
[ ] BIOS: Smart Access Memory enabled
[ ] Kernel ≥ 6.14 booted
[ ] dmesg | grep amdgpu reports GTT ≈ 120 GB
[ ] rocm-smi recognises gfx1151
[ ] xdna-smi (or amd-smi) recognises XDNA 2
[ ] llama.cpp loads Qwen2.5-72B-Q4 without OOM
[ ] Lemonade SDK can load a small ONNX model on NPU
[ ] Concurrent: 70B LLM + SenseVoice + 8 GB free for desktop
[ ] CosyVoice 2 Chinese output passes the user's listening test
[ ] SenseVoice Chinese transcription baseline measured
[ ] Pipecat end-to-end demo (text input, text output) runs
```

Each failed item becomes an OpenSpec change before Phase 1 proceeds.

---

## 11. Repository Layout

```
aipc-strix-halo/
├── openspec/
│   ├── config.yaml                # OpenSpec project config
│   ├── specs/<capability>/        # archived capability specs (populated on archive)
│   └── changes/<id>-<slug>/       # change proposals (why/what/how/tasks + specs/)
├── modules/                       # 60 module dirs, 41 enabled / 19 .disabled (see §7)
│   └── <name>/                    # README.md + verify.sh required; renderer consumes
│                                  # packages.txt, kargs.conf, files/, env/, quadlet/,
│                                  # modprobe.d/, post-install.sh (see §14)
├── targets/
│   ├── bootc/                     # GENERATED (gitignored): Containerfile[.generated]
│   ├── ansible/                   # GENERATED (gitignored): site.generated.yml
│   └── windows/                   # SOURCE (tracked): PS installer backend + preflight
├── tools/
│   ├── pyproject.toml             # aipc CLI package (pip install -e tools → `aipc`)
│   ├── aipc_lib/                  # CLI implementation (render, doctor, sync, voice…)
│   ├── tests/                     # pytest suite run by CI (§14 test coverage)
│   ├── check_repo_structure.py    # structure/reference gate run by CI (§14)
│   ├── bootstrap.sh               # thin wrapper → install-aipc-linux.sh --direct
│   └── system-update.sh           # scripted image update (see docs/system-update.md)
├── install-aipc-windows.ps1       # guided Windows entry point (menu + USB SSD + no-USB)
├── install-aipc-linux.sh          # guided Linux entry point (menu + bootstrap phases)
├── secrets/                       # SOPS *.example templates only (no real secrets in repo)
├── .github/workflows/             # ci.yml (lint-test) + build-image.yml (Build Image, §8 tags)
├── docs/                          # human-facing docs; agent-log.md is append-only history
├── CLAUDE.md / AGENTS.md          # twin AI-work rules (kept in sync by CI check, §14)
└── README.md
```

---

## 12. Constraints, Risks, and Open Questions

| Area | Constraint / Risk | Mitigation |
|---|---|---|
| Strix Halo is bleeding-edge silicon (2025) | ROCm / XDNA support evolves week by week | Phase 0 manual verify; pin module versions; revisit pins monthly |
| Lemonade SDK Linux story newer than Windows | Possible undocumented edge cases | Validate in Phase 0; fall back to "iGPU only" if blocked |
| Pipecat + Lemonade integration not an AMD demo | Custom processor required | Ship our own Pipecat processor; ~50 LoC Python wrapper |
| CosyVoice 2 Chinese quality vs Kokoro-zh | TBD by user listening test | Dual-install; user picks default at first-boot wizard |
| Screen-control agent capability | Privacy / safety sensitive | Explicit session gate (`agent screen on`); window blacklist (password managers, banking); audit log |
| Image size with ROCm | Layer ~30 GB | Bake ROCm; keep model weights out via BTRFS bind mount; downloads are layer-diffs |
| GitHub Actions free tier | 2000 min/month private | Keep `aipc` repo public; tracks zero cost at planned cadence |
| AGPL / license drift across 40+ upstream tools | License obligations vary | Track upstream licenses in the module READMEs; user repo stays MIT |
| User new to bootc / Universal Blue | Learning curve | Phase 0 documentation; emergency rollback `bootc switch ghcr.io/ublue-os/bazzite-dx:latest` always works |
| Wiping Windows is destructive and irreversible | User loses pre-installed Windows; no in-place dual boot in v1 | §9.1 pre-flight checklist; BitLocker recovery key backed up; OEM key recorded; bazzite USB always re-installs |
| Strix Halo Wi-Fi 7 firmware in older kernels | Possible no network at bazzite first boot if installer image lags | §9.4 fallback: USB-Ethernet adapter recommended for install day; kernel ≥ 6.14 in current bazzite-dx ships the firmware |
| Secure Boot disabled in v1 | Reduced boot integrity guarantees | Documented choice; OpenSpec change to enrol MOK and re-enable Secure Boot planned for v2 |
| BIOS EXPO / SAM not enabled by default on some shipping units | Reduced memory bandwidth, missed unified-memory perf | §9.2 BIOS checklist; `aipc doctor` reports DDR speed and SAM state |
| Idle memory drift (specialist models holding GTT after use) | Erodes the "Mac-like fluidity" the unified-memory design promises | Owned by `modules/llm-lemonade/` (primary local backend as of 2026-07-05): `resident-small` stays resident via NPU/FLM, `coder-agentic`/`ornith-35b` stay resident via `max_loaded_models=2` (Lemonade has no per-model keep_alive knob, unlike Ollama). `llm-ollama`'s `OLLAMA_KEEP_ALIVE` knob still exists but is unused while idle. vLLM eviction remains an open gap (see `llm-litellm` README). Reviewed in Phase 1. Power-management deferred to Phase 7 (no `ops-power` module in v1). |

---

## 13. Definition of Done (per phase)

A phase is complete when:

1. Every module in the phase has `verify.sh` passing on the user's hardware.
2. `aipc doctor` reports OK for the phase.
3. An OpenSpec change has been archived (specs updated) for any deviation from this document.
4. The image at `ghcr.io/<user>/aipc:rolling` builds cleanly in CI.
5. A `:YYYY-MM-DD` immutable tag exists so the phase can be reverted to.

Phase 7 (Ops) is "complete" continuously — backups, doctor, and first-boot must keep passing forever; their CI runs are gating for all later changes.

---

## 14. Repository Governance & Structure (2026-12-10 cleanup)

This section is the repo map: what each part is for, who consumes it, why the
tree had drifted out of shape by 2026-12-10, and which CI checks now keep it
from drifting again. Change `openspec/changes/0024-repo-structure-cleanup/`
is the record of this cleanup.

### 14.1 Who consumes what (move paths only with all of these updated)

| Path in repo | Consumed by | Lands in image at |
|---|---|---|
| `tools/` (whole dir) | `pip install -e tools` (CI, Build Image, `tools/build-local.sh`); `render_bootc.py`/`render_ansible.py` `COPY tools/ …` | `/usr/lib/aipc/tools/` (+ venv, `/usr/bin/aipc` symlink) |
| `tools/aipc_lib/render_bootc.py` output | Build Image workflow → `targets/bootc/Containerfile` → buildah | Defines every `COPY` below |
| `modules/<enabled>/packages.txt` | Both renderers (deduped `dnf5 install` / ansible `dnf`) | — (packages only) |
| `modules/<enabled>/files/` | Renderer `COPY modules/<name>/files/ /` | Mirrored at same absolute path (`/usr/lib/aipc/…`, `/etc/aipc/…`, systemd units, …) |
| `modules/<enabled>/env/` | Renderer | `/etc/aipc/env.d/<name>/` |
| `modules/<enabled>/quadlet/` | Renderer | `/etc/containers/systemd/` |
| `modules/<enabled>/modprobe.d/` | Renderer | `/etc/modprobe.d/` |
| `modules/<enabled>/kargs.conf` | Renderer | `/usr/lib/bootc/kargs.d/<name>.toml` |
| `modules/<enabled>/post-install.sh` | Renderer (build-time `RUN`, `dnf5` era) | Executed at build, not shipped |
| `modules/<name>/verify.sh` | `aipc doctor` (`/bin/sh` + exit-code contract, CLAUDE.md §8) | Not shipped; runs from a checkout |
| `modules/<name>/tests/` | pytest (only the suites listed in §14.4) | Not shipped |
| `modules/<name>/selinux/*.te` | Review source; compiled `.pp` shipped under `files/usr/share/selinux/packages/` and `semodule -i`ed by `post-install.sh` | `/usr/share/selinux/packages/*.pp` |
| `.disabled` marker file | `aipc_lib.modules.discover()` skips the module in both renders | Excluded from image |
| `install-aipc-linux.sh` (root) | `tools/bootstrap.sh` (local exec + raw-URL fetch), README | Not shipped (host-side only) |
| `install-aipc-windows.ps1` (root) | README guided flow; delegates to `targets/windows/install-windows.ps1` | Not shipped (Windows host only) |
| `targets/windows/` | Root Windows entry point + specs (path fixed by OpenSpec) | Not shipped |
| `targets/bootc/`, `targets/ansible/` | Generated by `aipc render …`; gitignored | — |
| `secrets/*.yaml` (SOPS) | `secrets-sops` module decrypt unit at runtime | Encrypted blobs only; key never in repo/image |

Installed-path families on the host (from `modules/*/files/` + unit
`ExecStart=` lines): `/usr/lib/aipc/…`, `/usr/lib/aipc-agent/…`,
`/usr/lib/aipc-voice/…`, `/usr/lib/aipc-mem0/…`, `/usr/lib/aipc-portal/…`,
`/usr/lib/aipc-rag/…`, `/etc/aipc/…`. Host systemd units `ExecStart=` into
those installed paths, not into a repo checkout (verified read-only
2026-12-10; the only checkout references on the host are `Documentation=`
links and comments — see §14.5). Moving a repo path therefore never requires
moving an installed path, and vice versa: `files/` is the single mapping.

### 14.2 Root causes (why it got messy)

1. **A permanently red first CI step masked everything behind it.** `ruff
   check tools` failed on `main` for months (121 findings), and GitHub stops
   the job at the failed step — ShellCheck, YAMLlint and Pytest never ran in
   CI, so their own debt (3 broken/erroring verify scripts, 1 YAML syntax
   error, ~17–21 pytest failures) accumulated invisibly. Fixing the first
   step without fixing the masked ones would still leave `lint-test` red.
2. **No structure gate.** Module shape (`README.md`/`verify.sh`), the
   enabled/disabled inventory in this file, twin-file sync
   (`CLAUDE.md`/`AGENTS.md`, `.claude`/`.cline`/`.continue` skill mirrors)
   and path references were enforced by convention only. The inventory
   drifted to "46 modules" while the tree reached 60 directories.
3. **Copy-paste as a distribution mechanism.** OpenSpec skills exist in
   three harness trees, the rules file in two, and the `dev-ai-codexbar-usage`
   package existed twice (`src/` for tests, `files/…` for the image) —
   every fix had to be made twice (see the manual `diff` instruction in
   `docs/superpowers/plans/2026-07-11-glm-tool.md`). One SELinux `.pp` was
   also committed twice.
4. **Tests grew in three places with different wiring.** `tools/tests/`
   runs in CI; `modules/*/tests/` (307 test functions) and the root
   `tests/` never ran anywhere. Several suites additionally assume host
   state (live `/var/lib/aipc-agent` copies, installed agent requirements,
   real usage files), so local results on the host differ from CI.
5. **Unpinned lint tooling.** CI installed latest `ruff` every run, so the
   enabled rule set could change under the repo without any commit.
6. **Host checkout drift.** The machine-local checkout
   (`~/aipc-strix-halo`) carried unpushed `main` commits while PR #1 merged
   remotely, and live-hotfix copies under `/etc`/`/var/lib` diverge from
   `files/` by design (see `docs/live-hotfix-workflow.md`). Two copies of
   the truth invite fixing the wrong one.

### 14.3 Prevention: what CI now checks

`tools/check_repo_structure.py` (stdlib only, run by the `lint-test` job)
fails when any of these break; keep this list and the script in sync:

- Every `modules/<name>/` has `README.md` and `verify.sh`; every module
  appears in §7 with a Status (`enabled`/`disabled`) matching its
  `.disabled` marker.
- The bootc render's `COPY` sources all exist in the checkout; literal
  `modules/<name>/…` paths hard-coded in `tools/aipc_lib/*.py` exist.
- `CLAUDE.md` and `AGENTS.md` stay in sync (agent-name tokens and blank
  lines normalised); the five OpenSpec `SKILL.md` mirrors under
  `.claude/skills/`, `.cline/skills/`, `.continue/skills/` stay identical.
- Each `modules/*/selinux/*.te` has exactly one compiled `.pp` under that
  module's `files/` tree, and no `.pp` lives outside a `files/` tree.
- `modules/dev-ai-codexbar-usage/src/` does not reappear (single source is
  `files/usr/lib/aipc-codexbar-usage/`); lockfiles have a sibling manifest
  (no orphan `package-lock.json`); `docs/*.md` paths referenced from this
  file and `README.md` exist; root installer entry points exist and
  `tools/bootstrap.sh` fetches an existing filename.
- `llm-lemonade`'s idle-release timer/service and `aipc-resident-small`
  ship under `files/usr/lib/systemd/system/` with `/usr/lib/*.wants/`
  enablement symlinks from `post-install.sh` (not image `/etc`, which a
  host sync deleted on 2026-11-29), and its `verify.sh` hard-fails when
  they are missing or disabled; the build-image workflow additionally
  asserts the built image contains the units and wants symlinks.
- ShellCheck covers every tracked `*.sh` (`-S warning`), not just
  `verify.sh`/`post-install.sh`; YAMLlint uses `.yamllint.yaml` (relaxed +
  one documented ignore: `agent-runtime.yaml` is distrobox INI by spec, not
  YAML); `ruff check modules --select F821` ratchets undefined-name bugs in
  shipped Python at zero, without requiring the full modules lint debt
  (2,269 findings at cleanup time, mostly `UP*`/`BLE001` style — see §14.5)
  to be paid first; the ruff version is pinned in CI.

### 14.4 Test coverage (measured 2026-12-10)

| Suite | Test functions | In CI? | Needs |
|---|---|---|---|
| `tools/tests/` (incl. moved `test_integration_codexbar`) | 476 + 11 | yes | tools deps + agent-orchestrator `requirements.txt` |
| `modules/agent-orchestrator/tests/` | ~110 of 307 | yes | same agent requirements |
| `modules/dev-ai-codexbar-usage/tests/` | 104 passed locally | yes | tools deps (imports the `files/` tree since cleanup) |
| `modules/system-aipc-portal/tests/` | 7 passed locally | yes | tools deps |
| `modules/voice-pipecat/tests/` | 2 files | yes (after conftest path fix) | tools deps; Qt parts skip without PySide6 |
| `modules/dev-ai-codexbar-gui/tests/` | 61 collected | **no** | PySide6 + GUI libs — not installed in CI; documented exclusion |

Pre-existing failures on `main` (host venv, tools deps only: `tools/tests/`
21 failed / 431 passed / 26 skipped; with agent requirements: 17 failed —
mostly stale tests vs intentionally changed behaviour, masked for months
by root cause #1) were paid down in the cleanup PR: test-side where the
product change was intentional, code-side where the shipped heuristic was
wrong (router analyze creative-writing/`research` misroutes), and
hermetic fixtures where the test depended on host state (fake official
codexbar binary via `CODEXBAR_BIN` instead of skipping). No new
skip/xfail was added to make CI green. Final CI (clean checkout): all
five wired suites green — 705 passed / 32 skipped / 0 failed (tools 467,
agent-orchestrator 110 + 5 subtests, codexbar-usage 104, portal 7, voice
17). Host-local numbers are not the CI truth: several suites import host
live copies (`/var/lib/aipc-agent`) or read real user data files when
present, so only the CI run decides. Verification tiers per CLAUDE.md §9:
this cleanup claims Static + Render-verified only — no `bootc switch`,
no hardware verification.

### 14.5 Known issues deliberately not fixed here

- **Modules Python lint debt (2,269 findings).** `files/` Python ships in
  the image; only undefined names (`F821`, 8 sites incl. 4 real
  `NameError` paths) were fixed now. Ratchet plan: add rule families to the
  CI `modules` select family-by-family (start: `F821` done; next `F401`,
  `UP035`), fixing in `files/` only — never reintroduce a second source tree.
- **Image ships `tools/tests/` and pip build leftovers** (`build/`,
  `*.egg-info`) under `/usr/lib/aipc/tools/`. Harmless but untidy; needs a
  `.containerignore`/cleanup step in `render_bootc.py` plus its tests —
  separate change so image-content parity for this PR stays reviewable.
- **Host checkout divergence.** `~/aipc-strix-halo` on aipc was 2 commits
  ahead of `origin/main` at cleanup time (`0023-retire-voice-stack` +
  retire-voice-units implementation touching `voice-audio-front/verify.sh`,
  `voice-wake/verify.sh`, this file). Expect textual conflicts when those
  land; the retire-stack direction supersedes this PR's syntax-only
  `verify.sh` repairs. The checkout itself was not touched.
- **Secrets pipeline unwired.** `secrets/` holds only `*.example`
  templates; no real SOPS file or age key exists on the host (see
  `docs/live-hotfix-workflow.md`). Needs key material only the owner has.
- **OpenSpec backlog.** 46 change dirs, 1 archived, 1 capability spec
  (`system-foundation`); three naming eras (`NNNN-…`, `phase-*`, bare
  slugs) and a parallel track in `docs/superpowers/` (24 plan/spec files)
  plus dated handoffs in `docs/`. Historical records stay put; new work
  follows §2 (`NNNN-slug`, archive updates `specs/`). Renumbering history
  would break links for no behavioural gain.
- **`targets/windows/` is source, not a generated target**, despite the
  `targets/` name (which elsewhere means generated renders). The path is
  fixed by OpenSpec specs and the root entry point; renaming is left to a
  spec change.
- **A `recovery.md` doc never existed** (referenced from §9.7 and a
  phase-0 design doc). §9.7 now points at the live-hotfix/system-update
  docs; the historical design reference is left as history.
