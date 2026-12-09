# Review: publish-0.1.0

- Reviewer: Codex (`CODEX_HOME=~/.codex.CS`, `codex exec --sandbox read-only`), told to read only files inside the
  repository.
- The change: version 0.1.0 is published as three disk images with version-free names (universal, Apple Silicon,
  Intel) and nothing else in the release; the Sparkle feed moves into `site/appcast.xml` and points at the universal
  image; the home page gets always-latest download links, the tour video, screenshots, Homebrew and ClearStack
  links; docs drop the pre-release wording.

## Rounds

| Round | Verdict | Blocking findings (P1/P2) |
| --- | --- | --- |
| 1 | Request changes | 2 P2 |
| 2 | Request changes | 1 P2 |

## Outcome

Round 1: Pages now publishes the feed only when its disk image downloads from the release and matches the feed's
length and EdDSA signature (checked with openssl against the app's public key; verified locally); the silent tour
has a text transcript; the README documents the feed, its key and the build order.

Round 2: each version builds into its own folder (`build/release/<version>/`), so a failed or skipped build cannot
leave an older image under a current name; the README's Homebrew code block is closed on its own line. These fixes
came after round 2 and were not reviewed again.

Found while building, not by the review: the universal app's arm64 slice is identical to the Apple Silicon build,
so notarizing the Apple Silicon build after the universal one made Gatekeeper read the universal app as not
notarized. The universal image is now built and notarized last; all three images pass Gatekeeper.

## Round 2 answer

**Verdict: Request changes.** No P1 findings. One P2 release issue and one P3 README issue.

- **P2 — A new release can pick up a previous version’s DMG.** The fixed filenames share one output directory across releases. If an Intel build fails before packaging or is skipped during a retry, the previous `ClearView-intel.dmg` remains under the expected name. The current universal image can still pass the Pages check while the Intel download serves the older build. Keep the public filenames and stage each version in its own directory, or verify the app version inside all three images before publishing. [scripts/build-release.sh:183](/opt/apps/dev/clearstack/clearview/scripts/build-release.sh:183) · [.github/workflows/pages.yml:40](/opt/apps/dev/clearstack/clearview/.github/workflows/pages.yml:40)
- **P3 — The Homebrew code block swallows the README through the Build heading.** The closing backticks share a line with prose, so GitHub Markdown treats the intervening sections as code until the next bare fence. Put the closing backticks on their own line and start the signing sentence in a new paragraph. [README.md:40](/opt/apps/dev/clearstack/clearview/README.md:40)

The three Round 1 fixes are present. Pages downloads the enclosure and checks its byte count and EdDSA signature before deployment. The expandable transcript covers all eight scenes. The README documents the feed, signing key, and release order, including building and notarizing universal last. The repository’s download links and Homebrew command agree across the site and docs. Shell syntax, XML, and media-path checks passed. Live assets, the external tap, and Gatekeeper were outside the repository-only review.
## Round 1 answer

**Verdict: Request changes.** No P1 findings. The Pages deployment can publish an unusable update feed, and the silent tour needs a text alternative.

- **P2** [.github/workflows/pages.yml:38](/opt/apps/dev/clearstack/clearview/.github/workflows/pages.yml:38) — Pages publishes the committed appcast without checking the GitHub release asset. If the site lands before the DMG is attached, downloads fail. If a rebuilt DMG is uploaded under the same name, Sparkle rejects it because the signature covers the original bytes. Before deployment, verify that the enclosure is publicly downloadable and that its byte length and EdDSA signature match the feed and the app’s public key.
- **P2** [site/index.html:162](/opt/apps/dev/clearstack/clearview/site/index.html:162) — The tour has no audio track and conveys information through on-screen titles and app demonstrations. The accessible name and duration identify the video but don’t describe its content. Add a nearby text alternative that describes each scene and includes the on-screen text. The screenshots below omit some scenes, including the Docker demonstration.
- **P3** [README.md:57](/opt/apps/dev/clearstack/clearview/README.md:57) — The documented notarized universal build now requires the `clearview` Sparkle signing key and rewrites the tracked `site/appcast.xml`. Document both effects and the order for publishing the DMGs and committing the feed.

Both release scripts passed `bash -n` and ShellCheck. The workflow passed `actionlint`, and every relative media, font, and documentation path checked resolved against the target tree and the Pages copy layout. The appcast contains one universal DMG enclosure, a correctly encoded signature, and version `0.1.0`, build `1`, and minimum macOS `14.0`, all matching the project. The changelog, supported versions, roadmap, and decisions agree on the release status. Live Pages deployment, release asset availability, and signature verification against the actual DMG remain unverified under the repository-only scope.