# Review: release-first-release

- Reviewer: Claude (Claude Code review subagents, agent-skills:code-reviewer, read-only, told not to read
  ~/.ssh, ~/Library, build/ or anything outside the repository). The owner approved a Claude self-review
  ("self review") because every outside reviewer was out of quota: Codex (~/.codex.CS out of credits, ~/.codex at
  its usage limit until 2026-12-12) and agy (Gemini quota, about 140 hours).
- One review covered three commits, each answered separately: (a) release (`project.yml`, `Package.resolved`,
  `scripts/`), (b) ci (`.github/`), (c) site (`site/`). This file is the record for the part named below; the
  answers are kept whole.
- This record: part (a) release.

## Rounds

| Round | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- |
| 1 | PASS WITH CHANGES | 7 (2 P1) |
| 2 | PASS | 0 |

## Outcome

Fixed: the update feed is checked after generate_appcast (one item, sparkle:version equals the app's
CFBundleVersion, the expected enclosure URL, an EdDSA signature); the signature check asserts a Developer ID
Application leaf of the team, the TeamIdentifier, a timestamp and the Hardened Runtime; an unreadable entitlement
fails with a message; lipo checks one architecture per call and the App Group is read with PlistBuddy (both bugs
were found while packaging the first notarized build); the notarization wait is 60 minutes; a missing
MARKETING_VERSION is an error and the app's version must match it; `generate-project.sh --update` writes
Package.resolved through a temp file, and every run checks that both pin files agree on shared packages.

Not accepted, with reasons: the one-item appcast (Sparkle needs only the newest item); refusing when the previous
published build is not lower (needs the network, belongs to the publish step); `xcodeVersion 27.2` (it only sets
LastUpgradeCheck, Xcode 26 opens the project); unpinned XcodeGen in CI. Round 2 P3s: the display line no longer
stops the script before its error message, and the version check was added; the widget's runtime flag is left to
notarization.

## Round 2 answer

**(a) PASS.** No P1 or P2. I read `scripts/build-release.sh` and `scripts/generate-project.sh` and ran nothing.

- P3, `scripts/build-release.sh:146`: this line fails silently. With `set -euo pipefail`, if `grep -E` finds none of Authority, TeamIdentifier or Timestamp, the pipeline exits non-zero here. The script stops before the clear error messages on lines 147-153. It still fails closed, just without the message. Add `|| true` to the display line.
- P3, `scripts/build-release.sh:154-163`: the Hardened Runtime and Timestamp checks run only on the main app. The widget appex gets `--deep` validity and an entitlements check, but no `runtime` or `Timestamp` assertion. Notarization would reject it anyway, so this only gives an earlier error.
- P3, `scripts/build-release.sh:58` and `:196-202`: the zip name and feed URL come from `VERSION`, read from `project.yml`. Nothing checks that the built app's `CFBundleShortVersionString` equals `VERSION`. Compare it to `VERSION` next to the `CFBundleVersion` read.
- P3, `scripts/build-release.sh:198-203`: `generate_appcast` only emits the item when it finds the zip, and `UPDATES_DIR` is wiped first, so the one-item check is sound.
- Accepted: the one-item appcast, and leaving the "previous build >= new build" check to the publish step.

**(b) PASS WITH CHANGES.** No P1. I read `.github/workflows/pages.yml`.

- P2, `.github/workflows/pages.yml:45`: the newest published release is whatever `gh release list` returns first, with no check that it carries Sparkle assets. A later release without `appcast.xml` fails the download at line 52, and every `site/` push then fails to deploy. The header comment documents this, but it blocks home-page deploys. Either skip releases lacking `appcast.xml`, or accept it knowingly.
- P3, `.github/workflows/pages.yml:58`: the `edSignature` check is presence only. A malformed signature would still pass, and the feed would then fail on clients. The Sparkle `sign_update` tool can't run on the Ubuntu runner, so the check at build time (build-release.sh:203) is the real guard.
- P3, `.github/workflows/pages.yml:45-50`: if the first release is published as a pre-release, the job deploys the home page only. The app's `SUFeedURL` then 404s with no warning.
- Verified: a missing enclosure, a second enclosure, a wrong URL and a size mismatch each fail the job, and zero enclosures is caught by the `case` on line 56. A failed grep in the `url=`/`length=` assignments also exits non-zero under `set -e` and `pipefail`. Only the update zip and `appcast.xml` are copied into `site/`.

**(c) PASS.** `site/index.html:115` and `:191-192` ("No public release yet") are true today. Updating them on release day is a manual step with no check, so a stale message is possible. That's a process note, not a defect.

`scripts/generate-project.sh` also looks correct. The temp-file then `mv` for `Package.resolved` is sound, and the shared-package revision check handles packages present in only one file. `Packages/ClearViewCore/Package.resolved` exists, so the Python check won't crash.

## Round 1 answer

## (a) release: PASS WITH CHANGES

1. **P1** `build-release.sh:175-185`: nothing checks the appcast after `generate_appcast`. The script doesn't verify that `appcast.xml` exists, has one `<item>`, carries `sparkle:edSignature`, or has `sparkle:version` equal to `CURRENT_PROJECT_VERSION`. It also doesn't check that the enclosure URL ends in `ClearView-${VERSION}-update.zip`. Scenario: you forget to bump `project.yml:11`, so `CURRENT_PROJECT_VERSION` is still `1`. The script notarizes for up to 60 minutes and produces a feed whose version equals the installed one, so no client is offered the update. Nothing fails, so you find out after publishing. Fix: read the version from `Info.plist` in `$BUILT_APP` and assert the appcast values. Also refuse to run if the previous published `sparkle:version` is `>=` the new one. That needs a record of the previous build number, such as a `last-released-build` file or `gh release view`.
2. **P1** `build-release.sh:178`: `rm -rf "$UPDATES_DIR"` empties the folder before `generate_appcast`. The new appcast therefore holds only the current release, with no history. Say so in the docs, or seed the folder from the previous release.
3. **P2** `build-release.sh:145`: the signature check only prints. `grep ^Authority=Developer` also matches `Developer ID Certification Authority`. Nothing asserts that the leaf is `Developer ID Application`, that `TeamIdentifier == $DEVELOPMENT_TEAM`, or that `flags` includes `runtime`. Scenario: Xcode has no Developer ID certificate and falls back to an Apple Development identity. The unnotarized signed path (no `NOTARIZE`) passes all checks and prints a misleading success. Fix: capture the output and `grep -q` for each expected value.
4. **P2** `build-release.sh:149`: `codesign -d ... 2>/dev/null` fails silently under `set -e` and prints no message. `ents` reads only `application-groups:0`. If the app later lists two groups, the check can pass or fail for the wrong reason. Fix: add an explicit error message and compare the whole array.
5. **P2** `project.yml:6` and `README.md` (Requirements: "Xcode 26"): `xcodeVersion: "27.2"` contradicts this. CI runs on macOS 26 runners, whose default Xcode may be older. The generated project may then use a newer `objectVersion` and fail to open. Verify, or align the two.
6. **P2** `generate-project.sh:14-20`: with `--update`, `rm -f "$RESOLVED_IN_PROJECT"` runs and `xcodebuild -resolvePackageDependencies` output goes to `/dev/null`. If resolution fails, `set -e` aborts, but the first `> Package.resolved` redirect has already truncated the committed file. Scenario: python fails on the `workspace-state.json` schema, which has changed between Xcode versions, and leaves an empty `Package.resolved`. Fix: write to a temp file and `mv`.
7. **P2** `Packages/ClearViewCore/Package.resolved` and the root `Package.resolved` are two separate pin files. They agree today except for Sparkle, but nothing keeps them in sync. `--update` rewrites only the root file. Scenario: tests run against the old Citadel and the release ships a new one.
8. **P3** `build-release.sh:113`: the `grep "is processing"` match depends on Apple's wording. If the wording changes, the script fails fast with a message, which is safe but looks like a rejection. `build-release.sh:106`: `BUILT_APP` is set to the upload export dir, which may not exist for `destination=upload`. This is harmless because it is overwritten, but it is confusing.
9. **P3** `build-release.sh:58-59`: `VERSION="${VERSION:-0.1.0}"` silently falls back to `0.1.0` if the awk match fails. It should be an error.

Over-built or missing: the 120-attempt poll loop is a lot of script for something `notarytool --wait` could do. What's missing is a post-build assertion that the Sparkle artifacts are consistent (item 1).

## (b) ci: FAIL (P1s on the Pages job)

1. **P1** `pages.yml:41-53`: `|| true` on the downloads and an unchecked `gh release list` hide transient failures. Scenario: `gh release download` fails on a network blip for the newest tag. The loop moves on and publishes an older release's appcast and zip. This silently downgrades the live feed, which is the exact outcome the comment says it avoids. If `gh release list` itself fails, `site/appcast.xml` never exists and the job deploys the home page only. Pages replaces the whole site, so existing installs get a 404 feed. A plain `site/` push triggers the same failure. Fix: run with `set -euo pipefail`. Distinguish "asset not found" from other errors. Fail the job if the newest release's assets are missing and an appcast is already live. Choose the release by `sparkle:version`, not list order.
2. **P1** `pages.yml:45`: the job publishes whatever the release holds. It doesn't check that the appcast's `enclosure url` basename matches the zip, that `length` equals the file size, or that `sparkle:edSignature` is present. Scenario: someone attaches `appcast.xml` for 0.2.0 and a zip for 0.1.0, or a hand-edited appcast. Pages ships a feed pointing at a missing file, or at a stale zip with a wrong signature. The job also doesn't check that the appcast is the notarized build's. Add `grep` and size checks, and ideally run `sign_update --verify` with the public key.
3. **P2** `pages.yml:41`: `gh release list` includes prereleases and orders by creation date. A prerelease or a hotfix tag on an old line becomes the stable feed. Use `--exclude-pre-releases --exclude-drafts`. Fix the ordering as in item 1.
4. **P2** `pages.yml:48`: `mv ...-update.zip` moves every matching zip. The appcast references one of them, so the others are published unreferenced.
5. **P2** `pages.yml:14` and `pages.yml:10`: both hardcode `main`. `docs/decisions.md` (Repository) says the default branch is undecided, and the monorepo uses `master`. If the default branch differs, push-triggered deploys never run. `gh workflow run --ref main` also fails. `workflow_dispatch` on another ref checks out that ref's `site/`, and only the `github-pages` environment's branch rule limits it, so confirm that rule.
6. **P2** `ci.yml:34-35` vs `ci.yml:40-44`: `swift test` uses `Packages/ClearViewCore/Package.resolved`, but the app build uses the root file (see item 7 under (a)). `brew install xcodegen` is unpinned, so the generated project is not reproducible. CI also runs unsigned and has no step that fails when `Package.resolved` is stale beyond what `-onlyUsePackageVersionsFromResolvedFile` already enforces.
7. **P3** Actions are pinned by tag (`actions/checkout@v7`, `upload-pages-artifact@v5`, `deploy-pages@v5`), not by SHA. `checkout` keeps `persist-credentials` at its default. I could not confirm that `@v7`/`@v5` exist.
8. **P3** `ci.yml:43`: `${{ matrix.arch }}` is interpolated into `run:`. It comes from a constant matrix, so there is no injection. No untrusted input reaches any `run:` line. Permissions are least-privilege: `contents: read` for CI, and `pages: write` plus `id-token: write` for Pages.

Over-built or missing: the release-selection loop is more logic than the job needs. Add a `needs` check or a `sparkle:version` ordering instead.

## (c) site: PASS WITH CHANGES

1. **P2** `site/index.html:7`: the `crossorigin` attribute on a same-origin font preload is harmless but unnecessary. There are no third-party requests: no external `http(s)` URLs, no `@import`, no external scripts, and the font is self-hosted. This meets the docs' claim.
2. **P2** `site/index.html:115` and `:191-192` say "No public release yet" and "no download", while `README.md` and `docs/decisions.md` describe an active Sparkle feed. The feed is published from the same Pages site. When the first release ships, the site needs an update, and the Pages path filter will not trigger on release. This is a contradiction only until the release, but nothing reminds you.
3. **P3** `site/index.html:8,12`: `lang="en-GB"` and the sentence "Nothing is installed on the servers" are fine. `--sans` and `--mono` are both JetBrains Mono, so the sans variable is redundant. `h2` has `font-size:13px` immediately overridden by the `font` shorthand.
4. **P3** `site/fonts/OFL.txt` is present, which satisfies the OFL notice. I did not check that `JetBrainsMono-latin.woff2` is the unmodified subset. If it is subsetted or renamed, check the OFL Reserved Font Name clause.
5. **P3** No `<meta name="theme-color">`, favicon or CSP meta tag. A missing favicon causes a `/favicon.ico` 404 on the same origin, which is not a third-party request.

Over-built or missing: nothing over-built. It lacks a favicon and any mention of the update feed.
