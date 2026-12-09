# Review: release-disk-image

- Reviewer: Codex (`CODEX_HOME=~/.codex.CS`, `codex exec --sandbox read-only`), told to read only files inside the
  repository.
- The change: the download becomes a disk image with a drag-to-Applications window (`scripts/build-dmg.sh`, dmgbuild
  through uv), made by `scripts/build-release.sh` in place of the zip; CI builds it unsigned through the same script;
  the default branch is `master`; the changelog dates 0.1.0.

## Rounds

| Round | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- |
| 1 | PASS WITH CHANGES | 3 P2 |
| 2 | PASS WITH CHANGES | 1 P2 |

## Outcome

Round 1's P2s are fixed: the app inside the mounted image is checked (strict signature, and with `NOTARIZE=1` its
staple and Gatekeeper); `NOTARY_PROFILE` without a local Developer ID certificate is an error; CI passes the Xcode it
tested with. Its P3s are fixed too: awk reads the whole identity list, one cleanup trap detaches the image, and the
docs tell app notarization from image notarization and list uv. The new mount check found that dmgbuild's
`hide_extensions` sets `com.apple.FinderInfo` on the app, which strict signature checks reject; it was removed.

Round 2's P2 (`NOTARY_PROFILE` without `DEVELOPMENT_TEAM` fell back to an unsigned image) and P3 (the fallback
message claimed notarization before checking) are fixed after round 2 and were not reviewed again. The v0.1.0 image
built from the notarized app passed every check inside the mount; an unsigned run of `build-release.sh` passed end
to end.

## Round 2 answer

**Verdict: PASS WITH CHANGES**  
Reviewed `f6207971` → `a5c05329`. No P1 findings.

- **P2 — `NOTARY_PROFILE` still silently falls back to an unsigned DMG when `DEVELOPMENT_TEAM` is unset.** The missing-certificate error is inside the team guard, so this combination skips signing and notarization and can exit successfully. Both the standalone helper and the release wrapper accept it. Reject it before packaging. [scripts/build-dmg.sh:35](/opt/apps/dev/clearstack/clearview/scripts/build-dmg.sh:35) · [scripts/build-release.sh:53](/opt/apps/dev/clearstack/clearview/scripts/build-release.sh:53)
- **P3 — The unsigned-DMG fallback can falsely report that the app is notarized.** With `DEVELOPMENT_TEAM` set, no matching local signing identity, and `NOTARIZE=0`, the fallback says the app is “signed and notarized.” Print the notarization status only after the mounted app’s staple and Gatekeeper checks pass. [scripts/build-dmg.sh:57](/opt/apps/dev/clearstack/clearview/scripts/build-dmg.sh:57)

The other Round 1 fixes are present. The mounted app gets strict signature verification and, when requested, staple validation and Gatekeeper assessment. The cleanup trap attempts to detach after a failed check, `awk` consumes the full identity listing, and CI passes its selected Xcode to the release script. The docs distinguish app notarization from DMG notarization and list `uv` in the walkthrough. Removing `hide_extensions` addresses the FinderInfo issue reported from the mounted image. [scripts/build-dmg.sh:24](/opt/apps/dev/clearstack/clearview/scripts/build-dmg.sh:24) · [.github/workflows/ci.yml:42](/opt/apps/dev/clearstack/clearview/.github/workflows/ci.yml:42) · [README.md:61](/opt/apps/dev/clearstack/clearview/README.md:61) · [docs/101.md:280](/opt/apps/dev/clearstack/clearview/docs/101.md:280) · [scripts/dmg/settings.py:22](/opt/apps/dev/clearstack/clearview/scripts/dmg/settings.py:22)

`bash -n` passed for both scripts, and `git diff --check` passed. I used only repository files. The mounted-image results are from your reported run.
## Round 1 answer

**Verdict: PASS WITH CHANGES.** No P1 findings. The existing signature and notarization checks still cover the app before packaging. The release should verify the copy users will install, and CI should use the same Xcode for tests and packaging.

### P2

- **The mounted app’s signature and notarization are unchecked.** The release verifies the source app, then copies it into the image. The mount check only tests for an app directory and an `Applications` symlink. A packaging error that damages the bundle or drops its staple can pass, particularly when image notarization is skipped. For signed releases, run `codesign --verify --deep --strict` on the mounted app. With `NOTARIZE=1`, also validate its staple. Check that the symlink points to `/Applications`. [scripts/build-release.sh:145](/opt/apps/dev/clearstack/clearview/scripts/build-release.sh:145) · [scripts/build-dmg.sh:53](/opt/apps/dev/clearstack/clearview/scripts/build-dmg.sh:53)
- **A requested DMG notarization can silently fall back to an unsigned image.** If `NOTARY_PROFILE` is set and `security find-identity` finds no matching local Developer ID identity, the script still succeeds. This matters on the documented release machine, where Xcode can sign the app with a managed certificate. Treat an explicit `NOTARY_PROFILE` as a requirement and fail with a clear error when the local signing identity is missing. [scripts/build-dmg.sh:27](/opt/apps/dev/clearstack/clearview/scripts/build-dmg.sh:27) · [docs/decisions.md:80](/opt/apps/dev/clearstack/clearview/docs/decisions.md:80)
- **CI tests and packaging can resolve different Xcode installations.** The toolchain and test steps use the runner’s selected Xcode. The new packaging step defaults to `/Applications/Xcode.app` and fails immediately if that path is absent, even if the selected Xcode worked. Export one `DEVELOPER_DIR` for all three steps using the selected or explicitly pinned Xcode path. [ci.yml:32](/opt/apps/dev/clearstack/clearview/.github/workflows/ci.yml:32) · [scripts/build-release.sh:14](/opt/apps/dev/clearstack/clearview/scripts/build-release.sh:14)

### P3

- **The identity lookup can abort after finding a match.** `awk` exits on the first match. If `security` is still writing, it can receive `SIGPIPE`, and `pipefail` makes the assignment fatal. I reproduced exit status 141 with a synthetic producer. Have `awk` remember the first match and drain the stream. [scripts/build-dmg.sh:28](/opt/apps/dev/clearstack/clearview/scripts/build-dmg.sh:28)
- **Mount cleanup can miss an interrupted attach and attempts to detach twice on success.** The detach trap is installed after `attach` returns and remains armed after the explicit detach. Install one cleanup handler before attaching, track the attachment, and clear it after a successful detach. [scripts/build-dmg.sh:49](/opt/apps/dev/clearstack/clearview/scripts/build-dmg.sh:49)
- **The release docs need to distinguish app notarization from DMG notarization.** The README command notarizes the app only, the decisions doc says the bundled app is always signed and stapled despite unsigned CI, and the architecture guide omits the image’s separate signing requirements. Document both modes and add `uv` to the 101 packaging prerequisites. [README.md:55](/opt/apps/dev/clearstack/clearview/README.md:55) · [docs/decisions.md:76](/opt/apps/dev/clearstack/clearview/docs/decisions.md:76) · [docs/architecture.md:90](/opt/apps/dev/clearstack/clearview/docs/architecture.md:90) · [docs/101.md:280](/opt/apps/dev/clearstack/clearview/docs/101.md:280)

Both scripts passed `bash -n`, and `git diff --check` passed. The `master` references agree, the changelog version matches `project.yml`, and the Sparkle ZIP remains on its separate update path. The repository-only review leaves the hosted runner, actual DMG build and mount, and Apple notarization unverified.