# ClearView — Architecture

How the code is put together. Sign-in, trust, privacy and the widget snapshot are specified in
[signin-privacy.md](signin-privacy.md); why things are the way they are is in [decisions.md](decisions.md).
For a gentle walk-through, read [101.md](101.md).

## Shape

```text
clearview/
├── project.yml                 # XcodeGen spec: ClearView.app + ClearViewWidget.appex
├── App/                        # macOS SwiftUI app: window, menu bar, settings
│   ├── ClearViewApp.swift      # scenes, sheets, storage-problem banner
│   ├── State/HostMonitorStore.swift   # @MainActor @Observable store: the app's one owner of state
│   ├── Theme/ClearViewTheme.swift     # colours and type
│   └── Views/                  # Sidebar, NodeDetail, GroupOverview, AddEditNodeSheet, Settings, MenuBarPopover
├── WidgetExtension/            # read-only WidgetKit extension (reads the widget snapshot)
├── Packages/ClearViewCore/     # SwiftPM package with everything that is not UI
│   ├── Sources/ClearViewCore/
│   │   ├── Models/             # HostConfig, HostSnapshot, WidgetSnapshot, …
│   │   ├── Security/           # SignIn (key files, ClearView key, passphrases), HostTrust (known_hosts), key tools
│   │   ├── SSH/                # SSHTransport, ConnectionFences, CitadelSSHConnectionPool
│   │   ├── Polling/            # NodePoller actor, AgentSwitches, network-change trigger
│   │   ├── Telemetry/          # fixed scripts per OS, parsers, This Mac collector, overlay classifier
│   │   └── Storage/            # hosts.json, history ring, widget snapshot
│   └── Tests/ClearViewCoreTests/      # functional tests (no UI tests)
├── scripts/build-release.sh    # local release build (universal or one arch, optional signing)
└── .github/workflows/ci.yml    # manual CI: tests + unsigned build and disk image on native arm64 and x86_64 runners
```

`ClearViewCore` has no AppKit, builds and tests with `swift test`, and is where every rule that matters is
enforced, so it can be tested without the UI.

## Data flow

1. **`HostMonitorStore`** (main actor) holds the servers, their latest snapshots and history. It saves first
   and changes what the UI shows only after the write succeeded. It is the only writer of `hosts.json` and of
   the widget snapshot; a lock taken at launch (`SingleInstanceLock`) keeps a second copy from running.
2. A polling loop asks **`NodePoller`** to poll every server: every 15 s by default (5/30/60 s or off), every
   2 s in Live mode. A manual refresh or a network change (debounced `NWPathMonitor`) polls at once and resets
   backoff. The app runs its polls one at a time; a Refresh pressed during a poll runs when that poll ends.
   With refresh off (which also ends Live mode), only Refresh polls: a network change still closes every
   session but sends nothing, unless it interrupted a poll.
3. **`NodePoller`** (actor) polls servers concurrently, one poll per server at a time, with backoff for failing
   servers (5 → 15 → 30 → 60 s). For a remote server it runs, within one deadline: OS detection (once),
   capability discovery (once, cached until a manual refresh) and the probe script for that OS. This Mac is
   collected in process by `LocalMacMetricsCollector`, plus one fixed local `/bin/sh` script for Docker, VMs,
   ports and local LLMs.
4. **`CitadelSSHConnectionPool`** (actor) keeps one signed-in SSH session per server and runs each command on
   a new `exec` channel, so the key exchange and sign-in happen once, not every poll.
5. Parsers turn the output into a `HostSnapshot`. Rates (CPU %, disk and network per second) come from the
   difference to the previous snapshot, so the scripts never `sleep`. The store applies results and writes the
   history ring and the widget snapshot.

## Rules the code keeps

- **Fixed scripts.** Every command a server runs is built from constants and booleans only: no host name,
  user text or server output is ever put into a command. Each optional block ends in `2>/dev/null || true`,
  so a missing tool degrades one section, not the poll.
- **Capability-gated probes.** Optional tools (Docker, systemd, VM engines, port tools, local LLMs, agent
  folders) are detected once; servers without them pay nothing per poll.
- **Fencing.** `ConnectionFences` is shared by the store, the poller and the pool. The store bumps it
  synchronously on every change; work stamped before a change is refused at the host-key check, after sign-in,
  before each command and after it, and its results are dropped. See [signin-privacy.md](signin-privacy.md), "Trust".
- **Bounded work.** One deadline per poll (5 s default, 2–15 s in Settings), 512 KiB of output per SSH command and 1 MiB for both streams, read as it arrives (`BoundedOutput`; past it the connection is closed; see decisions.md, open work 4), 1,440
  history samples per server.
- **Honest states.** `online`, `degraded` (thresholds, failed systemd units, unhealthy containers),
  `overlayUnreachable` (an unreachable Tailscale/Defined address or `.ts.net` name: "Check Tailscale / Defined
  VPN"), `offline`, and `authError` (sign-in refused, no sign-in chosen, or a host key not trusted).
- **Hostile output.** A fuzz test feeds random and malformed output to every parser, also as a follow-up
  poll.

## Storage

All in `~/Library/Application Support/ClearView` (mode `0700`): `hosts.json` (schema 1), the history ring,
and ClearView's own key (the Secure Enclave key's sealed blob, or a key file when the Mac has no Secure
Enclave). Only the widget snapshot goes to the App Group
container.

## Networks

Tailscale and Defined Networking (Nebula) are OS-level VPNs, so ClearView needs no SDK: it uses the system
resolver (split DNS works) and plain sockets through Citadel's default event loop. Overlay addresses
(`100.64.0.0/10`) and `.ts.net` names get the calm "VPN" state instead of "offline".

## Builds

- **Develop:** `scripts/generate-project.sh` (XcodeGen plus the committed `Package.resolved`), then open `ClearView.xcodeproj` (see [AGENTS.md](../AGENTS.md)).
- **CI:** started by hand; tests and an unsigned build and disk image on `macos-26` (arm64) and `macos-26-intel` (x86_64).
- **Release:** `scripts/build-release.sh` builds a universal or single-arch app and disk image locally. With
  `DEVELOPMENT_TEAM` it archives and signs with Developer ID through the Apple account signed in to Xcode, and
  checks the App Group of both bundles; with `NOTARIZE=1` it also notarizes and staples the app. `scripts/build-dmg.sh` then
  packs the app into the disk image and checks the copy inside it; the image itself is signed and notarized only
  with a Developer ID certificate in the keychain and `NOTARY_PROFILE`.
