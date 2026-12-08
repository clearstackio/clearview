# clearview

ClearView — native macOS monitor for Linux, macOS and Windows hosts over SSH, and for This Mac.

Read first: [docs/decisions.md](docs/decisions.md) (decisions and open work), then
[docs/architecture.md](docs/architecture.md) and [docs/signin-privacy.md](docs/signin-privacy.md).

## Commands

Run from inside `clearview/`:

```bash
# Run the functional tests (no UI tests)
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Packages/ClearViewCore

# Generate Xcode project from project.yml
scripts/generate-project.sh

# Build macOS app + WidgetKit extension
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project ClearView.xcodeproj -scheme ClearView -configuration Debug build CODE_SIGNING_ALLOWED=NO
```

## Rules

- Simple, opinionated, readable. Functional tests in `ClearViewCore` only; no UI tests.
- Keep `Packages/ClearViewCore` free of AppKit; rules that matter belong there, where they can be tested.
- Never commit private SSH keys, host lists with private IPs/credentials, or production data.
- Zero `sudo` in any remote SSH probe; every optional telemetry block must degrade gracefully.
- Never put host names, user text or server output into a command sent to a server.
- Follow the GUI design contract in `docs/design.md` and Paper (`ClearStack | ClearView`).
- Use documentation-safe data in code, tests and docs (`192.0.2.x`, `203.0.113.x`, `example.net`).
- Record new decisions and open work in `docs/decisions.md`. `docs/launch.md` is private and ignored: keep it
  out of the repository.
- CI runs only when started by hand (`gh workflow run ci.yml`); there is no automatic build.
- Commit with the `pw-commit-message` skill (porchwright-skills): areas are in `.commit-areas`, and
  `bin/setup-skills` installs the skills and the commit-msg hook. Reviews of a commit go in `docs/reviews/`.
