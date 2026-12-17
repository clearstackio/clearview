# ClearView release checklist

Run commands from the ClearView repository unless a step names the Homebrew tap.
Use the release Mac with Xcode, XcodeGen, uv, the ClearStack Apple Developer team,
and the `clearview` Sparkle signing key in its login Keychain.

## Prepare

- [ ] Check the working tree, upstream `master`, latest GitHub release, and published
  [Sparkle feed](https://clearstackio.github.io/clearview/appcast.xml).
- [ ] Set `MARKETING_VERSION` and increase `CURRENT_PROJECT_VERSION` above every
  published build in `project.yml`. Write the GitHub release notes.
- [ ] Export `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` or the chosen
  release Xcode path. Record `xcodebuild -version` and run
  `swift test --package-path Packages/ClearViewCore`. Keep that Xcode selected for all
  three local builds. Commit the reviewed source, version and documentation.
- [ ] Record the release commit SHA, push it, and start CI with
  `gh workflow run ci.yml --ref master`. Check the run's head SHA and that both
  native architectures pass.

## Build and verify

- [ ] Start with a clean checkout of the release commit and an empty release output
  directory. Run the builds sequentially in this order. Apple Silicon and universal
  can share an identical arm64 slice. Submit universal last so Gatekeeper finds a
  notarization ticket that covers both slices.

  ```bash
  export DEVELOPMENT_TEAM=7Z62LJQY3D
  export NOTARIZE=1
  scripts/build-release.sh --arch arm64
  scripts/build-release.sh --arch x86_64
  scripts/build-release.sh --arch universal
  ```

  If the release Mac also has a local Developer ID Application identity and notarytool
  profile, set `NOTARY_PROFILE` to sign, notarize and staple the disk images themselves.
  With Xcode-managed signing, the release script checks the signed, notarized and
  stapled app inside each image.

- [ ] Check the logs for architecture, Developer ID, Hardened Runtime, app and widget
  App Group, stapling, and Gatekeeper verification of the packaged apps.
- [ ] Verify the three DMGs in `build/release/<version>/` and record their SHA-256
  digests. Check the app and widget's bundle versions against `project.yml`. Check
  the local `site/appcast.xml` offers that build and minimum macOS version, points to
  the versioned universal DMG, and carries its length and EdDSA signature.
- [ ] Before publishing, launch the signed build and smoke-test the changed feature
  and widget. Check a fresh DMG install on the minimum supported macOS and use a test
  feed to check an upgrade from the previous signed release to the candidate. Confirm
  settings survive and the widget refreshes. Record which checks and hardware were
  available.

  For the upgrade check, serve the unchanged universal DMG over test HTTPS. Copy the
  generated appcast and replace its enclosure URL with the test DMG URL, keeping the
  signature and length. In a disposable macOS account, set the old installation's
  feed override with `defaults write io.clearstack.clearview SUFeedURL -string <test-feed-url>`.
  Launch the old app, use Check for Updates, and check the new build after relaunch.
  Remove the override with `defaults delete io.clearstack.clearview SUFeedURL`.
  [Sparkle feed override reference](https://sparkle-project.org/documentation/api-reference/Classes/SPUUpdater.html)

## Publish and check

- [ ] Create a draft GitHub release for `v<version>` targeting the reviewed release commit.
  Upload `ClearView-universal.dmg`, `ClearView-apple-silicon.dmg` and
  `ClearView-intel.dmg`. Check the tag points to that commit and compare the uploaded
  asset digests to the local digests before publishing as latest.
- [ ] Commit and push the generated `site/appcast.xml` after the universal DMG downloads
  publicly. Wait for the Pages workflow to verify the download and EdDSA signature.
  Fetch the live feed and check the version, build and enclosure.
- [ ] In [homebrew-tap](https://github.com/clearstackio/homebrew-tap), update
  `Casks/clearview.rb` to the version and the two architecture-specific digests. Run
  `brew style` and `brew audit --cask --online` for the cask, then commit, push and
  verify the published cask.
- [ ] Check that the three `releases/latest/download/` links resolve to the new assets.

## If a published build needs to be withdrawn

- [ ] Restore the last working update feed and cask, and mark the last working release
  as latest. Flag the affected release with manual recovery instructions. For a build
  that is unsafe to install, withdraw its assets where GitHub permits it. Verify the
  public feed, latest downloads and the affected version's URLs again.
- [ ] Ship a corrected build with a higher build number. Sparkle will offer it to
  users who already installed the affected build.
