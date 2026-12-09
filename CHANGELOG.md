# Changelog

All notable changes to ClearView will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-08

First release, for macOS 14 or later. The app is signed with Developer ID and notarized by Apple.

### Added
- **macOS app:** main window (`NavigationSplitView`) with server groups and multi-select overview, menu bar
  popover, Swift Charts history (15m / 1h / 6h / 24h), read-only desktop widgets (small, medium, large),
  Dark / Light / System appearance, Open at login.
- **This Mac:** CPU, memory, disk and network collected in process; optional local discovery (Docker, VMs,
  listening ports, local LLMs, AI-agent sessions, MCP servers).
- **Servers over SSH:** Linux, macOS and Windows; one signed-in session per server with an `exec` channel per
  poll, no agents, no `sudo`, capability discovery once per server, per-block degradation, backoff for failing
  servers, Live mode (2 s).
- **Sign-in & Privacy** ([docs/signin-privacy.md](docs/signin-privacy.md)): an Ed25519 key from `~/.ssh` (read
  in place; passphrase asked once per session, never saved; any `ssh-keygen` bcrypt rounds up to 10,000) or a
  Secure Enclave ClearView key; no Keychain. Servers are trusted through `~/.ssh/known_hosts` or a fingerprint
  you confirm, stored with the server. AI-agent details are opt-in per server. Duplicate a server.
- **Jump hosts:** a server reached through one jump host (OpenSSH `ProxyJump`), with its own trust check and
  sign-in; "Fill from ~/.ssh/config" uses `ssh -G`, so `Host *`, `Include` and `Match` apply as in `ssh`.
- **This Mac details:** disk read/write speeds; Claude Code profiles in `~/.claude.<name>`; subagents counted
  with their session; each MCP server counted once, with the tools that configure it.
- **Ports and systemd:** listening ports owned by root or Docker are named from Docker's published ports, or
  guessed from the port number and marked as a guess; failed systemd units show their names.
- **Networks:** Tailscale and Defined Networking (Nebula) addresses and names, with a "Check VPN" state instead
  of "offline", and reconnect on network changes.
- **Updates:** Sparkle checks once a day (you can switch it off) and installs updates signed with ClearStack's
  update key; "Check for Updates…" in the app menu.
- **Release tooling:** `scripts/build-release.sh` (universal or single-arch, optional Developer ID signing with
  an App Group check) and a manual CI workflow on native arm64 and x86_64 runners.
- **Licence:** `GPL-3.0-or-later` with Section 7(b)/(e) terms (`LICENSE`, `NOTICE`, `THIRD_PARTY_LICENSES.txt`).

[Unreleased]: https://github.com/clearstackio/clearview/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/clearstackio/clearview/releases/tag/v0.1.0
