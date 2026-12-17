# Review of the ClearView 0.1.1 update feed

Reviewer: Codex CLI (default Codex home), read-only.

Reviewed change: 758c62de5e68f6756e276cde182e97aa0e6a202f to ffea70b75d76e2fab6deaa777390a09d69f9fb0f.

**Verdict: Pass for the exact feed diff `758c62d` → `ffea70b`. No blocking findings.** The diff changes only `site/appcast.xml`.

- **Version and build.** The feed advances from `0.1.0` build `1` to `0.1.1` build `2`, matching the app and widget settings. Sparkle compares the installed `CFBundleVersion` with `sparkle:version`, so build `1` is eligible and build `2` won’t be offered the same update. [appcast.xml](../../site/appcast.xml) · [project.yml](../../project.yml:8)
- **macOS floor and runtime.** The feed, app, widget, and core agree on macOS 14.0. Swift 6 and the selected Xcode SDK are build-time requirements. The installed app’s Sparkle runtime handles discovery and installation. The pinned Sparkle version and updater configuration are unchanged. Unsigned CI on macOS 26 cannot establish that the signed app and its embedded updater work on macOS 14. [project.yml](../../project.yml) · [CI workflow](../../.github/workflows/ci.yml)
- **Enclosure and publishing order.** The version-specific GitHub URL names the universal DMG for Intel and Apple Silicon and declares `20,100,666` bytes with an EdDSA signature. The release procedure builds universal last, checks the Developer ID–signed and stapled app inside the image, then generates the feed from the finished DMG. The DMG goes public before the feed push, and Pages checks the download before deploying. [appcast.xml](../../site/appcast.xml) · [release checklist](../../docs/release-checklist.md:22) · [Pages workflow](../../.github/workflows/pages.yml:30)

The pipeline covers the hosted bytes and signature. A fresh install on macOS 14 and a signed `0.1.0` → `0.1.1` upgrade remain the runtime checks. This review used public tracked files and the exact diff, with no network or writes.