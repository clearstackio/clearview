# ClearView

A macOS app that shows how your Mac and your servers are doing: main window, menu bar and desktop widgets.
Servers are read over plain SSH. Nothing is installed on them and nothing uses `sudo`.

![ClearView's main window: four example servers in two groups; one needs attention and one is behind a VPN that is off](assets/screenshots/fleet-dark.png)

- **This Mac:** CPU, memory, disk and network, read in the app; Docker, VMs, listening ports, local LLMs,
  AI coding-agent sessions and MCP servers.
- **Servers (Linux and macOS):** the same metrics, plus failed systemd units on Linux, over one SSH session
  per server. Windows servers show CPU, memory and uptime for now. A jump host (`ProxyJump`) is
  supported, and "Fill from ~/.ssh/config" reads your setup.
- **Networks:** Tailscale and Defined Networking aware; a server behind a VPN that is off shows "Check VPN".
- **History:** charts for 15 minutes, 1 hour, 6 hours and 24 hours.
- **Updates:** through [Sparkle](https://sparkle-project.org), signed and notarized.

| | |
| --- | --- |
| ![One server: CPU, memory, disks, systemd and VMs, in light mode](assets/screenshots/node-light.png) | ![One server's history: CPU, memory, network and disk charts with availability and events](assets/screenshots/node-history-dark.png) |
| ![AI coding-agent sessions on one server: Claude Code, Pi, Antigravity and Codex, with MCP servers](assets/screenshots/node-agents-dark.png) | ![The menu bar panel: each server's state, with CPU and memory for the servers it reaches](assets/screenshots/menu-dark.png) |

The screenshots use example servers. `scripts/launch-media/make.sh` makes them again, with the launch video.

## Install

Download `ClearView-<version>.dmg` from [Releases](https://github.com/clearstackio/clearview/releases), open it
and drag ClearView onto Applications. It is signed with Developer ID and notarized by Apple, and it updates
itself through Sparkle.

## Sign-in and privacy

- An Ed25519 key from `~/.ssh`, read where it is, or a key ClearView keeps in the Secure Enclave
  (a private key file on Macs without one). A passphrase
  is asked once per session and never saved. ClearView does not use the Keychain.
- A server is trusted only if `~/.ssh/known_hosts` trusts it or you confirmed its fingerprint.
- AI-agent details are on for This Mac and off for every server until you switch them on.
- Every server command is a fixed, read-only script. [SECURITY.md](SECURITY.md) lists what each one reads.

Details: [docs/signin-privacy.md](docs/signin-privacy.md).

## Requirements

- macOS 14 or later, Apple Silicon or Intel.
- To build: Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`); for the
  disk image, [uv](https://docs.astral.sh/uv/) (`brew install uv`).

## Build

```bash
swift test --package-path Packages/ClearViewCore   # tests
scripts/generate-project.sh && open ClearView.xcodeproj   # develop
./scripts/build-release.sh                         # universal .app, .dmg and .sha256 in build/release/
```

A signed, notarized release, with the team's Apple account signed in to Xcode (Settings → Accounts):

```bash
DEVELOPMENT_TEAM=<TEAMID> NOTARIZE=1 ./scripts/build-release.sh
```

That notarizes the app. To sign and notarize the disk image as well, the Mac also needs a Developer ID
Application certificate in its keychain and a `notarytool` profile: add `NOTARY_PROFILE=<profile>`.

CI (tests and an unsigned build and disk image on arm64 and x86_64) runs by hand: `gh workflow run ci.yml`.

## Documentation

- [docs/101.md](docs/101.md): how the app is built, for newcomers to Mac apps and Swift
- [docs/architecture.md](docs/architecture.md): how the code fits together
- [docs/signin-privacy.md](docs/signin-privacy.md): sign-in, trust and what is collected
- [docs/design.md](docs/design.md): the design contract
- [docs/decisions.md](docs/decisions.md): decisions and open work
- [docs/roadmap.md](docs/roadmap.md): now, next and later
- [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), [CHANGELOG.md](CHANGELOG.md)

## Licence

GPL-3.0-or-later with two additional terms under Section 7: keep the ClearView and ClearStack attribution in
any redistribution, and give a modified version its own name. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
