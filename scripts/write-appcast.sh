#!/usr/bin/env bash
# Writes site/appcast.xml, the Sparkle update feed GitHub Pages serves (SUFeedURL), for one notarized universal
# disk image. The feed points at that image in the GitHub release v<version>, so the release holds only the images.
#   write-appcast.sh <ClearView-universal.dmg> <Sparkle bin folder with generate_appcast>
# Signs with the "clearview" EdDSA key in this Mac's Keychain. Commit site/appcast.xml once the release is published.
set -euo pipefail

DMG="${1:?usage: write-appcast.sh <universal.dmg> <sparkle bin>}"
SPARKLE_BIN="${2:?usage: write-appcast.sh <universal.dmg> <sparkle bin>}"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$(awk -F'"' '/MARKETING_VERSION:/ {print $2; exit}' "$PROJECT_DIR/project.yml")"
BUILD="$(awk -F'"' '/CURRENT_PROJECT_VERSION:/ {print $2; exit}' "$PROJECT_DIR/project.yml")"
NAME="ClearView-universal.dmg"
URL="https://github.com/clearstackio/clearview/releases/download/v${VERSION}/${NAME}"

[[ "$(basename "$DMG")" == "$NAME" ]] || { echo "Error: expected $NAME, got $(basename "$DMG")" >&2; exit 1; }
[[ -x "$SPARKLE_BIN/generate_appcast" ]] || { echo "Error: no generate_appcast in $SPARKLE_BIN" >&2; exit 1; }

echo "==> Writing the Sparkle feed for ${VERSION} (build ${BUILD})..."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cp "$DMG" "$WORK/"
"$SPARKLE_BIN/generate_appcast" --account clearview \
  --download-url-prefix "https://github.com/clearstackio/clearview/releases/download/v${VERSION}/" "$WORK"

# The feed must offer this build from this release: Sparkle compares sparkle:version with the installed
# CFBundleVersion, so a build number that was not raised makes an update nobody is offered.
feed="$WORK/appcast.xml"
[[ "$(grep -c "<item>" "$feed")" -eq 1 ]] || { echo "Error: the feed should hold exactly one update" >&2; exit 1; }
grep -q "<sparkle:version>${BUILD}</sparkle:version>" "$feed" || { echo "Error: the feed does not offer build $BUILD" >&2; exit 1; }
grep -q "<sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>" "$feed" \
  || { echo "Error: the feed does not offer version $VERSION" >&2; exit 1; }
grep -q "url=\"${URL}\"" "$feed" || { echo "Error: the feed does not point at $URL" >&2; exit 1; }
grep -q 'sparkle:edSignature="' "$feed" || { echo "Error: the feed is not signed" >&2; exit 1; }
cp "$feed" "$PROJECT_DIR/site/appcast.xml"
echo "    site/appcast.xml offers ${VERSION} (build ${BUILD}) from ${URL}"
echo "    Raise CURRENT_PROJECT_VERSION in project.yml above every published build before the next release."
