# Decisions and open work

What was decided, why, and what is still open. Read this before changing direction. The rules themselves live
in [signin-privacy.md](signin-privacy.md) (sign-in, trust, privacy, widget) and
[architecture.md](architecture.md) (how the code is put together).

## Decisions

### Product

- **Simple, opinionated, readable.** One way to do each thing. No speculative abstractions, no
  dependency-injection framework, no third-party UI kit.
- **macOS first.** Main window, menu bar and a read-only widget. An iOS/iPadOS companion is a goal only:
  there is no iOS target and `ClearViewCore` still uses macOS-only APIs for This Mac.
- **All new.** There are no earlier users, so there is no migration or legacy code (decided 2026-12-07). The
  first `hosts.json` schema is `1`; anything else is refused, never overwritten.
- **Zero agents, zero `sudo`.** Servers get fixed, read-only shell scripts; every optional block degrades on
  its own. Nothing a server prints is ever put into a later command.

### Sign-in and trust

- **No Keychain.** Keychain prompts and access-group rules were the main source of friction and broke on
  ad-hoc-signed builds. ClearView reads `~/.ssh` key files in place, or uses its own Secure Enclave key.
- **Ed25519 key files only.** ClearView parses `openssh-key-v1` itself (plain, or `aes256-ctr`/`aes128-ctr`
  with bcrypt up to 10,000 rounds), because Citadel's reader stops at 31 rounds and `ssh-keygen -a 100` is
  common. Uses Citadel's bundled `CCitadelBcrypt` for bcrypt_pbkdf and CommonCrypto for AES-CTR.
- **RSA is not supported.** Citadel signs RSA only with SHA-1 (`ssh-rsa`), which OpenSSH 8.8+ refuses by
  default. `rsa-sha2-256` needs the user-auth algorithm name to differ from the key's name, and swift-nio-ssh
  writes one name for both, so it would mean patching the SSH library. People with RSA keys use "Create a
  ClearView key" or make an Ed25519 key. Revisit only if a server cannot take a new key.
- **One jump host (ProxyJump), added 2026-12-07.** Signs in to the jump host, then reaches the server over a
  `direct-tcpip` channel; each hop has its own trust check and its own sign-in ("Same as server" by default).
  More than one hop and `ProxyCommand` stay unsupported. Reviewed by an independent Claude reviewer while Codex had no
  credits: round 1 (design) PASS WITH CHANGES, 7 blocking findings, all built in; round 2 (code) PASS WITH
  CHANGES, 1 blocking (test the hop-2 timeout), done.
- **`~/.ssh/config` is read by OpenSSH itself** (`ssh -G <alias>`), so `Host *`, `Include`, `Match` and every
  other rule apply exactly as `ssh` applies them, instead of a partial parser. It runs `Match exec` commands
  from the person's own config, as `ssh` does. Only hosts ClearView can connect to are offered. The Mac App
  Store target cannot run `ssh` and will need another way.
- **No ssh-agent, certificates or ECDSA** for now. `@cert-authority` entries refuse, so a certificate host is
  never treated as first contact.
- **Trust = known_hosts or a fingerprint the person confirmed**, stored per server and bound to address and
  port. Polling never trusts anything new. ClearView never writes `~/.ssh/known_hosts`.
- **One shared fence** (`ConnectionFences`) stamps all SSH work; the app bumps it synchronously on every
  change, and stale work is refused at every step. Chosen over per-layer generation counters after several
  review rounds found races between them.

### Privacy

- **AI-agent and MCP details are opt-in per server** (This Mac on by default). MCP keeps name, transport and
  status only; the port of an HTTP MCP server is read only to tell whether it is running.
- **This Mac reads agent files in the app, never in its shell script**, so switching off stops reads not yet
  made.
- **The AI-agent opt-in is for one destination** (decided 2026-12-08). An edit that changes a server's
  address, port, user or jump host switches it off in the sheet, as duplicating does; the person can switch it
  on again before saving.
- **One running copy per user** (decided 2026-12-08). The app takes an exclusive lock in its private folder at
  launch (`SingleInstanceLock`); a second copy brings the running one forward and quits before reading or
  writing anything, so two copies can no longer undo each other's saved changes.
- **Refresh off means no automatic probes** (decided 2026-12-08). Only Refresh polls, and choosing Off also ends
  Live mode; saving a server or a network change sends nothing until then (a poll a network change interrupts
  runs again). The setting is kept across launches. The app's polls run one at a time, so a Refresh is never
  skipped by a poll already running.
- **The widget sees only what it draws**, through a team-prefixed App Group. Unsigned builds show "Open
  ClearView".

### Distribution

- **Direct download first:** Hardened Runtime on, App Sandbox off for the main app (so This Mac can see real
  `~` agent folders and local tools), sandbox on for the widget. Developer ID signing and notarization are
  for the owner's release machine.
- **Mac App Store later, as a second target** (`ClearView-MAS`): sandbox on, no `/bin/sh` on This Mac
  (the `MAC_APP_STORE` flag already gates it in ClearViewCore; that target must also leave out Sparkle, which
  is linked into the one app target today), agent folders through a user-granted bookmark or This Mac over SSH
  to `127.0.0.1`. Same `ClearViewCore`.
- **The download is a disk image** (decided 2026-12-08), one per build: `ClearView-universal.dmg`,
  `ClearView-apple-silicon.dmg` and `ClearView-intel.dmg`, and nothing else in the release (GitHub shows each
  file's SHA-256). The names carry no version, so `releases/latest/download/<name>` always gives the newest.
  Build and notarize the universal image last: its arm64 slice is identical to the Apple Silicon build, and
  Gatekeeper looks the slice's code hash up in the newest notarization ticket, which must cover both slices
  (found 2026-12-08, when a later Apple Silicon build made the universal app read as not notarized). Its
  window shows ClearView, an arrow and an Applications link, as Mac users expect. `scripts/build-dmg.sh` lays it
  out with dmgbuild (through `uv`, no Finder scripting) and signs and notarizes it when the release Mac has a
  Developer ID certificate and a `notarytool` profile (`NOTARY_PROFILE`); in a release the app inside is always
  signed, notarized and stapled, and checked inside the mounted image. CI makes an unsigned image.
- **Homebrew through our own tap** (decided 2026-12-08): `clearstackio/homebrew-tap`, cask `clearview`
  (`brew tap clearstackio/tap`, `brew trust clearstackio/tap`, `brew install --cask clearview`; Homebrew loads
  casks from other taps only once they are trusted), installing the Apple Silicon or Intel image. Each release
  updates its version and SHA-256 values; `brew audit --cask --online` and `brew style` pass for 0.1.0. `auto_updates` is on, because Sparkle updates the app.
- **Developer ID for CLEARSTACK, INC. (team 7Z62LJQY3D)**, through the Apple account signed in to Xcode:
  `scripts/build-release.sh` archives, exports for Developer ID, and with `NOTARIZE=1` notarizes and staples.
  The certificate is managed by Xcode, so it cannot be exported to CI yet.
- **Updates: Sparkle, no updater of our own** (decided 2026-12-07; it is what Ghostty and most Mac apps use).
  Sparkle 2.10.1, pinned exactly. The feed is `site/appcast.xml`, served by GitHub Pages
  (`clearstackio.github.io/clearview/appcast.xml`); `scripts/write-appcast.sh` writes it for the universal disk
  image, which Sparkle downloads from the GitHub release (the repository is public since 2026-12-08). Updates are
  signed with an EdDSA key kept in the release Mac's login Keychain (account `clearview`); only its public
  half is in the app. Losing it means rotating keys (Sparkle supports this for Developer ID apps), so back it
  up (`generate_keys --account clearview -x <file>`, stored offline). Sparkle asks on second launch whether to
  check automatically; system profiling stays off. Not in the Mac App Store target.
- **Release on tag in GitHub Actions: later.** It needs an exportable Developer ID certificate, an App Store
  Connect API key and the Sparkle key as repository secrets; until then releases are built on the owner's Mac.

### Engineering

- **Functional tests only, no UI tests.** `swift test` in `Packages/ClearViewCore`: trust, saving, keys,
  privacy, an in-process SSH server handshake, and a fuzz test of every parser with hostile output.
- **CI runs only when started by hand** (Actions → CI → Run workflow), on native runners (`macos-26` arm64,
  `macos-26-intel` x86_64): tests plus an unsigned build and disk image through `scripts/build-release.sh`, kept 7 days. No signing in CI.
- **Dependency versions are committed** in `Package.resolved` at the root. `ClearView.xcodeproj` is generated
  and ignored, so `scripts/generate-project.sh` copies the file into it; CI and release builds use
  `-onlyUsePackageVersionsFromResolvedFile`. Xcode does not write the file for a generated project, so
  `scripts/generate-project.sh --update` writes it.
- **Citadel pinned exactly** (0.12.1). It depends on a personal fork of swift-nio-ssh
  (`Wellz26/swift-nio-ssh`, 0.3.8); watch it for advisories.
- **AES-GCM interoperability (2026-12-16).** The pinned SSH library requires a shared MAC name before it
  selects AES-GCM. ClearView advertises the common HMAC-SHA-2 encrypt-then-MAC names on both SSH hops so
  servers with that policy can connect. The library's existing AES-GCM implementation protects every packet.
  Remove the adapter when the pinned dependency incorporates [apple/swift-nio-ssh#236](https://github.com/apple/swift-nio-ssh/pull/236)
  or an equivalent fix.
- **Reviews:** designs and decisions were reviewed by Codex (read-only, no private data) and, when Codex had
  no credits, by an independent Claude reviewer. The review records were removed from the repository once
  their findings were resolved or listed below; the last Codex round on Sign-in & Privacy (round 5) was a
  FAIL with 4 blocking findings, all fixed and passed by two independent rounds after it.
- **One owner for how a timed SSH step ends** (2026-12-08): `withTimeout` lets completion, the timeout or the
  caller's cancellation decide, whichever comes first, so a cancelled poll reports cancellation, never a timeout
  or a late result.
- **Local programs leave nothing behind** (2026-12-08): the This Mac script and `ssh -G` run through
  `BoundedProcess`, in their own process group, which is killed at the deadline, on too much output, or when the
  program ends.
- **Demo mode for screenshots and the launch video** (2026-12-08): Debug builds only (`DemoMode`, launch
  flag `-ClearViewDemo <scene>`) show the preview fixtures, example.net servers with no SSH and no This Mac
  data, in a throwaway folder, without the instance lock or Sparkle. `scripts/launch-media/make.sh` drives
  it: README screenshots in `assets/screenshots/`, a 29-second 1080p video in `build/launch/`. The app
  drives itself, so no Accessibility permission is needed, only Screen Recording.

## Open work

### After the first release (0.1.0, published 2026-12-08)

1. **Codex review of the current code: done (2026-12-08)**, in [reviews/core-codex-review.md](reviews/core-codex-review.md).
   Its findings are fixed, except the two Citadel limits in item 4.
2. **License of the bundled Blowfish code: decided (2026-12-08).** Citadel's `CCitadelBcrypt/blf.c` (OpenBSD,
   Niels Provos) still has the 2007 header with an advertising clause, which the FSF lists as GPL-incompatible.
   On 2021-11-29 OpenBSD changed its own copies to the three-clause BSD licence, recording that the author agreed to
   remove the clause (`include/blf.h` revision 1.8; the current `sys/crypto/blf.c`, the file Citadel copied, and
   `lib/libc/crypt/blowfish.c` carry the same text; OpenSSH portable commit 158bf854). The FSF lists that licence
   as GPL-compatible. ClearView relies on the author's consent and uses the code in Citadel's older copy under the
   three-clause terms; `THIRD_PARTY_LICENSES.txt` says why. Not chosen: a GPLv3 section 7 exception or a Blowfish
   of our own (Citadel links its copy either way). Citadel was asked to update the header on 2026-12-08
   (orlandos-nl/Citadel#151). Still to do: check the inventory against the exact release resolution.
3. **Owner checks on the signed 0.1.0 build: done (2026-12-08).** Notarization, stapling and Gatekeeper pass on
   the release Mac. On a clean account the owner reported "works"; the two checks there were no unexpected prompts
   and the installed widget showing a value the app changed.
4. **Citadel limits (2026-12-08).** Both need a Citadel change (a channel handler, a bounded stream, or a way to
   open a channel and send its request separately) or a fork. Codex rated the first a P1 in round 1 and a P2 in
   round 2, after the result is dropped and nothing more is sent:
   - An agent probe whose last fence check passed just before agents were switched off can still be sent after
     the switch, while its channel opens (one round trip). Its result is dropped (signin-privacy.md, "Privacy").
   - **SSH response memory: partly done.** ClearView reads each command's output stream itself
     (`BoundedOutput`): 512 KiB of standard output and 1 MiB for both streams together. Past either, it stops
     reading and closes the whole connection, which stops the data at the socket. What remains: Citadel queues
     a channel's output in an unbounded stream, so chunks that arrive faster than they are read are held until
     the connection closes.
5. **`hosts.json` across Xcode rebuilds.** An Xcode run has been reported to lose the server list. A second
   running copy, the likely cause, is now refused (Decisions, Privacy); check this again on a signed build. If
   the lock file cannot be made, the app runs and says so in the window's banner.

### Product gaps (track as issues)

- Docker "daemon stopped" is printed by the Linux script (`DOCKER:STOPPED`) but parsed as "not installed",
  and a failed Docker lookup on macOS can suggest adding the user to the docker group. Add a distinct state
  and base permission advice on evidence.
- Metrics that are missing show as zero in some capacity bars; label probe time as "probe time", not SSH RTT.
- The app's poll chain (`HostMonitorStore`: Refresh during a poll, network changes, refresh off) has no tests.
  Move it into ClearViewCore as a plain type and test those cases.
- The agent opt-in reset for a new destination is in the sheet only; `HostConfigStore` cannot tell it from a
  person switching agents back on. Every save goes through the sheet or the agents switch today.
- Settings → Sign-in says a file-backed ClearView key is one "only ClearView can read"; other unsandboxed apps
  running as the same user can read it too. Say what protects it instead.
- History is rewritten for every result; batch once per poll. Availability counts samples, and failing hosts
  are sampled less often (backoff).
- The About tab in Settings shows the licence, the no-warranty notice and the dependencies; it does not yet
  open the bundled LICENSE, NOTICE and THIRD_PARTY_LICENSES.txt files.
- Expected later: alerts, host list export/import, `os.Logger`
  diagnostics, Low Power Mode awareness in Live mode, VoiceOver on charts, a string catalog, a privacy
  manifest.
- Windows hosts: detection uses POSIX redirection; verify against stock Windows OpenSSH and show an
  unsupported-shell state when detection fails.

### Repository

- **Repository:** `clearstackio/clearview`, public, default branch `master` (decided 2026-12-08). Still open: the commit
  convention for outside contributors (Conventional Commits in `CONTRIBUTING.md`).
- `docs/launch.md` is private launch copy, ignored by git; it must stay out of the repository.
