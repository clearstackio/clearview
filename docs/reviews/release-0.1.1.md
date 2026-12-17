# Review of the ClearView 0.1.1 release

Reviewer: Codex CLI (default Codex home), read-only.

Reviewed change: 5aa59b2a238044a1cb7d358c1f5582facb264434 to 6f3df869ef48ce8287bc225f26127b0c509cffec.

**Pass. No P1 or P2 blockers** in `5aa59b2` → `6f3df86`.

- **Both prior P2s are resolved in the checklist.** The exported `DEVELOPER_DIR` carries from local tests through all three signed builds. The Sparkle rehearsal uses a test HTTPS feed and the unchanged signed DMG, so it can run before the GitHub assets go public. Live reachability remains a release-day check. [Toolchain](../../docs/release-checklist.md) · [Sparkle rehearsal](/opt/apps/dev/clearstack/clearview/docs/release-checklist.md:53)
- **P3 — Clarify draft tagging.** If `v<version>` is new, GitHub creates it when the draft is published. To verify the tag before publication, explicitly create and push it at the recorded SHA before drafting the release. [Publish checklist](../../docs/release-checklist.md)

The offline review found no further blockers in the Swift and SDK requirements, macOS 14 deployment target, native packaging, GitHub Pages sequencing, or Homebrew cask handoff.