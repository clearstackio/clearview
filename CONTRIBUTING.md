# Contributing to ClearView

Thank you for your interest in contributing to ClearView!

## Development Setup

1. **Prerequisites:** macOS 14+, Xcode 26, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
2. **Run core unit tests:**
   ```bash
   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
     swift test --package-path Packages/ClearViewCore
   ```
3. **Generate the Xcode project and open it:**
   ```bash
   scripts/generate-project.sh
   open ClearView.xcodeproj
   ```
4. **Optional: a local release build** (universal, or `--arch arm64` / `--arch x86_64`):
   ```bash
   ./scripts/build-release.sh --arch universal
   ```
5. **CI** runs only when started by hand: Actions → CI → Run workflow, or `gh workflow run ci.yml`. It runs the
   tests and an unsigned build on native arm64 and x86_64 runners.

## Architectural Rules

- **Keep `Packages/ClearViewCore` AppKit-free:** do not import `AppKit` there. (An iOS companion is a goal, not a target yet.)
- **Functional tests only:** test behaviour in `ClearViewCore` with `swift test`; no UI tests.
- **Swift 6 strict concurrency:** All new types and actors must build cleanly under `SWIFT_VERSION: "6.0"`.
- **Zero `sudo` and zero user-input shell interpolation:** Remote telemetry probes must be compile-time constant, unprivileged, read-only commands with per-block graceful degradation (`2>/dev/null || true`).
- **Capability-gated probes:** New optional telemetry (hypervisors, runtimes, agent harnesses) should be detected once in `EcosystemTelemetry.discoverCapabilitiesCommand` and gated in `probeBlocks(for:isDarwin:)` so hosts without those tools pay zero steady-state cost.
- **Minimal macOS entitlements:** Do not add new entitlements or privacy usage descriptions without strong justification and a corresponding update to [SECURITY.md](SECURITY.md).
- **Zero private data:** Never commit real private IP addresses, personal usernames, real hostnames, SSH keys, or production telemetry into source files, previews, docs, or tests. Use RFC 5737 / RFC 6598 placeholder addresses (e.g., `100.64.0.10`, `192.0.2.10`) and generic names (e.g., `ops`, `studio-mac`).

## Pull Request Checklist

- [ ] `swift test --package-path Packages/ClearViewCore` passes with zero warnings or failures.
- [ ] The app builds (`scripts/generate-project.sh` + Xcode, or the manual CI run) when touching app/widget targets or `project.yml`.
- [ ] No private keys, personal hostnames/usernames, or production IPs are included in code, fixtures, or tests.
- [ ] `SECURITY.md` is updated if any new remote command or entitlement was added.
- [ ] `CHANGELOG.md` has an entry for user-visible changes, at the top under the next version.

## Licensing

By contributing to ClearView, you agree that your contributions will be licensed under the **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)** with the **Section 7(b) and Section 7(e) Additional Terms** described in [LICENSE](LICENSE) and [NOTICE](NOTICE).
