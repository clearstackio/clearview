# Security Policy & Zero-`sudo` Probe Reference

## Supported Versions

| Version | Supported |
| ------- | --------- |
| 0.1.x (latest release) | Yes |
| Older | No |

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities.

Instead, report security issues privately via **GitHub Security Advisories** (Report a Vulnerability) on the repository, or contact the ClearStack maintainers directly. Include:

- Affected ClearView version and macOS version (`arm64` or `x86_64`)
- Steps to reproduce or proof of concept
- Potential impact (e.g., credential exposure, host-key bypass, command injection)

We aim to acknowledge reports within 72 hours and coordinate a fix before public disclosure.

---

## Security Architecture

- **Pure-Swift SSH (`Citadel` 0.12.1 pinned exact):** every connection and poll goes through Citadel, never `/usr/bin/ssh`, and no secret is passed in arguments or environment variables. The one exception is "Fill from ~/.ssh/config", which runs `/usr/bin/ssh -G -- <alias>` locally to read your config as `ssh` resolves it: ClearView starts `ssh` without a shell and `ssh -G` opens no connection, but OpenSSH still runs any `Match exec` commands in your own config, as `ssh` does. Note on supply chain: Citadel 0.12.1 links `https://github.com/Wellz26/swift-nio-ssh` (`0.3.8`, rev `053c2aa`, fork of `apple/swift-nio-ssh`). Only OpenSSH **Ed25519** key files are accepted (unencrypted, or passphrase-protected with `aes256-ctr` or `aes128-ctr` and bcrypt; ClearView reads the `openssh-key-v1` format itself and accepts up to 10,000 bcrypt rounds); RSA and ECDSA files are refused.
- **No Keychain, no copies:** ClearView never uses the Keychain. "Use my SSH setup" reads your key file in place each time it connects and stores only its path. A passphrase is asked once per session, kept in memory after it works, and never written anywhere. "Create a ClearView key" makes a P-256 key in the Secure Enclave (on Macs without one, an Ed25519 file in ClearView's Application Support folder, mode 600: readable by your macOS user and other unsandboxed apps running as you, not by other users). ClearView never writes to `~/.ssh` and never copies a private key to the clipboard.
- **Host keys you confirmed:** `~/.ssh/known_hosts` is read (never written); `@revoked` entries always win. A server is trusted if known_hosts already lists its key or you confirmed its fingerprint; the confirmed key is stored with the server, bound to its address and port. Polling never trusts a new key, and a changed key is refused before sign-in until you confirm it again. Full rules: [docs/signin-privacy.md](docs/signin-privacy.md).
- **AI-agent details are opt-in per server:** session names, counts and last-active times, and MCP server names, transport and status, only for This Mac (on by default) and servers you switch on. MCP commands, URLs and endpoints are never collected.
- **The widget sees only what it draws:** server name, status, CPU, memory, disk and running containers, through a team-signed App Group. No hostnames, users, keys or fingerprints.
- **Compile-Time Constant Probes:** All remote telemetry scripts are compile-time constants in `ClearViewCore`. User-supplied strings (such as host display names or group labels) are never interpolated into shell commands.
- **Zero Remote Agents & Zero `sudo`:** ClearView executes only unprivileged, read-only inspection commands. Every optional block degrades cleanly if a tool is missing or access is restricted.

---

## Hardened Runtime & Minimal Entitlements

Direct downloads (**Option 1**) are signed with Developer ID (CLEARSTACK, INC.), notarized by Apple, and run with the **Hardened Runtime** on both `ClearView.app` and `ClearViewWidget.appex`. The main app disables App Sandbox so `localhost` can inspect your real `~` coding-agent sessions, MCP configs, local Docker/VM runtimes, and listening dev ports with zero permission popups; `ClearViewWidget.appex` remains sandboxed. The future sandboxed Mac App Store track (**Option 2**) is described in [docs/decisions.md](docs/decisions.md).

| Target | Entitlement | Why It Is Needed |
| ------ | ----------- | ---------------- |
| `ClearView` | `com.apple.security.app-sandbox = false` | Direct-download track: allows zero-friction `localhost` visibility into `~/.claude`, `~/.pi`, `~/.codex`, `~/.gemini`, MCP configs, and local VM/Docker/port tools. |
| `ClearView` | `com.apple.security.network.client` | Outgoing TCP connections for SSH (`22` or custom port) over LAN, Tailscale, or Defined Networking, and HTTPS to `clearstackio.github.io` for Sparkle update checks. |
| `ClearView`, `ClearViewWidget` | `com.apple.security.application-groups` (`<TEAM>.io.clearstack.clearview`) | The app writes, and the widget reads, the minimal widget snapshot. |
| `ClearViewWidget` | `com.apple.security.app-sandbox = true` | Isolates the WidgetKit extension in the macOS App Sandbox. It has no network access and never connects to a server. |

ClearView **never** requests:
- Incoming network server (`network.server`)
- Camera, microphone, contacts, calendar, photos, or location
- Full Disk Access, Accessibility, Input Monitoring, or AppleEvents/Automation

On macOS 15+, macOS may display a one-time **Local Network** prompt (`NSLocalNetworkUsageDescription`) only if you connect to a host on your local LAN/mDNS network.

---

## Zero-`sudo` Commands and Files Read

### 1. Localhost (macOS — This Mac)

**No SSH and no shell commands are executed for core metrics.** `LocalMacMetricsCollector` reads CPU ticks, memory, swap, load averages, mounted volumes, network interface counters and disk read/write counters directly in-process via Mach/Darwin and IOKit APIs (`host_statistics`, `host_statistics64`, `sysctl`, `getloadavg`, `getifaddrs`, `IOBlockStorageDriver` statistics, `FileManager`). Agent folders on This Mac (including `~/.claude.<name>/projects` for a second Claude Code profile) are read the same way, only while AI-agent details are on.

Optional local discovery (direct build only) runs one fixed `/bin/sh` script for top processes, Docker, VMs, listening ports and local LLMs, with a 2.5-second watchdog that stops the script and every process it started. It never contains agent or MCP lines: those files are read in the app, only while AI-agent details are on for This Mac.

### 2. One-Shot Capability Discovery (First Connect per Linux or macOS Server)

Run once on first connect (and cached until a manual Refresh) to avoid calling tools that are not installed:

- Checks binary presence via `command -v` for: `systemctl`, `docker`, `incus`, `colima`, `orb`, `tart`, `limactl`, `virsh`, `ollama`, `ss`, `lsof`.
- Only for a server with AI-agent details switched on: checks existence of user-home coding agent directories (`~/.claude/projects`, `~/.pi/agent/sessions`, `~/.codex/sessions`, `~/.gemini/antigravity-cli/brain`, `~/.gemini/tmp`, `~/.local/share/opencode`, `~/.cursor/chats`, `~/.copilot/session-state`, `~/.local/share/goose`).

### 3. Remote Linux Hosts (over SSH)

All commands run as the unprivileged SSH user with errors silenced (`2>/dev/null || true`):

| Telemetry | Command |
| --------- | ------- |
| OS & kernel | `uname -n`, `uname -r`, `uname -m`, `grep "^PRETTY_NAME=" /etc/os-release` |
| Uptime & load | `cat /proc/uptime`, `cat /proc/loadavg` |
| CPU & memory | `/proc/stat`, `/proc/meminfo` |
| Disks & I/O | `df -lkP`, `/proc/diskstats` |
| Network | `cat /proc/net/dev` |
| Thermal | `cat /sys/class/thermal/thermal_zone0/temp` |
| Top processes | `ps -eo pid,user:16,pcpu,pmem,comm --no-headers --sort=-pcpu \| head -n 10` |
| Systemd (if present) | `systemctl --failed --no-legend --no-pager` |
| Docker (if present) | `docker version`, `docker ps -a`, `docker stats --no-stream` |

### 4. Remote macOS Hosts (over SSH)

| Telemetry | Command |
| --------- | ------- |
| OS & kernel | `uname -n`, `uname -r`, `uname -m`, `sw_vers` |
| Uptime, load, CPU | `sysctl -n kern.boottime`, `sysctl -n vm.loadavg`, `sysctl -n hw.logicalcpu`, `top -l 1 -n 0 -s 0` |
| Memory & swap | `sysctl -n hw.memsize`, `vm_stat`, `sysctl -n vm.swapusage` |
| Disks & network | `df -lkP`, `netstat -ibn` |
| Top processes | `ps -Aceo pid,user,pcpu,pmem,comm -r \| tail -n +2 \| head -n 10` |
| Docker (if present) | `docker version`, `docker ps -a`, `docker stats --no-stream` |

### 5. Remote Windows Hosts (over SSH)

One PowerShell command (`powershell -NoProfile -Command …`, fixed text in `WindowsMetricsAdapter`) reads the
computer name, `Win32_OperatingSystem` (caption, version, last boot, memory) and the average
`Win32_Processor` load. Nothing else runs on Windows yet.

### Jump hosts (`ProxyJump`)

A server behind a jump host is reached through one SSH connection to the jump host and a forwarded channel
from it. No command runs on the jump host. The jump host's own key is checked first, the same way as a
server's (known_hosts or a fingerprint you confirmed), and it signs in with its own key. Details:
[docs/signin-privacy.md](docs/signin-privacy.md), "Jump host".

### 6. Capability-Gated Ecosystem Probes (Only If Detected)

- **Virtual Machines:** `incus info` / `incus list --format csv`, `colima list`, `orb list`, `tart list`, `limactl list`, `virsh list --all`.
- **Listening Ports:** `ss -tlnp` (Linux) or `lsof -iTCP -sTCP:LISTEN -P -n` (macOS).
- **Local LLMs:** `ollama ps` / `ollama list`.
- **Coding Agents & MCP Servers (only with AI-agent details on for that server):** Read-only inspection of recent session metadata and MCP config files under the SSH user's home directory (`~/.claude`, `~/.codex`, `~/.pi`, `~/.gemini`, `~/.config`, etc.). No file contents are modified and no secrets are uploaded anywhere.
