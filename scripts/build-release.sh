#!/usr/bin/env bash
# Builds ClearView for release: a .app, the disk image people download (.dmg, from scripts/build-dmg.sh), and a .sha256.
# Unsigned by default. With DEVELOPMENT_TEAM it archives, signs with Developer ID through the Apple account
# signed in to Xcode (Xcode → Settings → Accounts), and with NOTARIZE=1 notarizes and staples the app.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

ARCH="universal"
OUTPUT_DIR="$PROJECT_DIR/build/release"
WORK_DIR="$PROJECT_DIR/build"
SKIP_XCODEGEN=0
DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
NOTARIZE="${NOTARIZE:-0}"

usage() {
  cat <<'EOF'
Usage: build-release.sh [--arch universal|arm64|x86_64] [--output-dir <path>] [--skip-xcodegen]

Environment:
  DEVELOPMENT_TEAM   Apple Team ID. When set, the app is archived and signed with "Developer ID Application"
                     for that team through the Apple account signed in to Xcode. Unset: an unsigned build.
  NOTARIZE=1         With DEVELOPMENT_TEAM: send the app to Apple for notarization, wait, and staple it,
                     then write the Sparkle update (build/release/updates/: the update zip and appcast.xml),
                     signed with the "clearview" key in this Mac's Keychain. Bump CURRENT_PROJECT_VERSION in
                     project.yml for every release: Sparkle compares it.
  NOTARY_PROFILE     A `xcrun notarytool store-credentials` profile: with a Developer ID certificate in this Mac's
                     keychain, the disk image is signed, notarized and stapled too (scripts/build-dmg.sh).
  DEVELOPER_DIR      Xcode (default: /Applications/Xcode.app/Contents/Developer).
Needs uv (brew install uv) for the disk image.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --arch) ARCH="${2:?--arch needs a value}"; shift 2 ;;
    --arch=*) ARCH="${1#*=}"; shift ;;
    --output-dir) OUTPUT_DIR="${2:?--output-dir needs a path}"; shift 2 ;;
    --output-dir=*) OUTPUT_DIR="${1#*=}"; shift ;;
    --skip-xcodegen) SKIP_XCODEGEN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Error: unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
done

case "$ARCH" in
  universal) XCODE_ARCHS="arm64 x86_64"; EXPECTED_ARCHS=(arm64 x86_64) ;;
  arm64) XCODE_ARCHS="arm64"; EXPECTED_ARCHS=(arm64) ;;
  x86_64) XCODE_ARCHS="x86_64"; EXPECTED_ARCHS=(x86_64) ;;
  *) echo "Error: unsupported --arch '$ARCH' (universal, arm64 or x86_64)" >&2; exit 1 ;;
esac
if [[ -n "${NOTARY_PROFILE:-}" && -z "${DEVELOPMENT_TEAM:-}" ]]; then
  echo "Error: NOTARY_PROFILE needs DEVELOPMENT_TEAM" >&2
  exit 1
fi
if [[ "$NOTARIZE" == 1 && -z "${DEVELOPMENT_TEAM:-}" ]]; then
  echo "Error: NOTARIZE=1 needs DEVELOPMENT_TEAM" >&2
  exit 1
fi
[[ -d "$DEVELOPER_DIR" ]] || { echo "Error: DEVELOPER_DIR not found at $DEVELOPER_DIR" >&2; exit 1; }
export DEVELOPER_DIR
cd "$PROJECT_DIR"

VERSION="$(awk -F'"' '/MARKETING_VERSION:/ {print $2; exit}' project.yml || true)"
[[ -n "$VERSION" ]] || { echo "Error: no MARKETING_VERSION in project.yml" >&2; exit 1; }
SIGNING="unsigned"
[[ -n "${DEVELOPMENT_TEAM:-}" ]] && SIGNING="signed for team $DEVELOPMENT_TEAM"
echo "==> ClearView ${VERSION} (${ARCH}, ${SIGNING})"

if [[ "$SKIP_XCODEGEN" -eq 0 ]]; then
  command -v xcodegen >/dev/null 2>&1 || { echo "Error: xcodegen is not installed (brew install xcodegen)" >&2; exit 1; }
  scripts/generate-project.sh
fi

COMMON_ARGS=(
  -project ClearView.xcodeproj -scheme ClearView -configuration Release
  -derivedDataPath "$WORK_DIR/DerivedData" -onlyUsePackageVersionsFromResolvedFile
  "ARCHS=${XCODE_ARCHS}" ONLY_ACTIVE_ARCH=NO
)

if [[ -z "${DEVELOPMENT_TEAM:-}" ]]; then
  echo "==> Building (unsigned)..."
  xcodebuild "${COMMON_ARGS[@]}" CODE_SIGNING_ALLOWED=NO build
  BUILT_APP="$WORK_DIR/DerivedData/Build/Products/Release/ClearView.app"
else
  ARCHIVE="$WORK_DIR/ClearView.xcarchive"
  EXPORT_DIR="$WORK_DIR/export"
  OPTIONS_DIR="$(mktemp -d)"
  OPTIONS="$OPTIONS_DIR/ExportOptions.plist"
  trap 'rm -rf "$OPTIONS_DIR"' EXIT
  cat > "$OPTIONS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>${DEVELOPMENT_TEAM}</string>
  <key>signingStyle</key><string>automatic</string>
  $([[ "$NOTARIZE" == 1 ]] && echo '<key>destination</key><string>upload</string>')
</dict></plist>
EOF
  echo "==> Archiving..."
  rm -rf "$ARCHIVE" "$EXPORT_DIR"
  xcodebuild "${COMMON_ARGS[@]}" -archivePath "$ARCHIVE" -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic archive
  if [[ "$NOTARIZE" == 1 ]]; then
    echo "==> Signing with Developer ID and sending to Apple for notarization..."
  else
    echo "==> Signing with Developer ID..."
  fi
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$OPTIONS" -allowProvisioningUpdates
  BUILT_APP="$EXPORT_DIR/ClearView.app"

  if [[ "$NOTARIZE" == 1 ]]; then
    echo "==> Waiting for notarization (minutes; a first upload can take over half an hour)..."
    NOTARIZED_DIR="$WORK_DIR/notarized"
    for attempt in $(seq 1 120); do
      rm -rf "$NOTARIZED_DIR"
      if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$NOTARIZED_DIR" > "$WORK_DIR/notarize.log" 2>&1; then
        break
      fi
      # Still processing: wait. Anything else (rejected, signed out) stops here with Apple's answer.
      if ! grep -q "is processing" "$WORK_DIR/notarize.log"; then
        echo "Error: notarization failed:" >&2
        grep -E "error|Error" "$WORK_DIR/notarize.log" >&2 || tail -5 "$WORK_DIR/notarize.log" >&2
        exit 1
      fi
      if [[ "$attempt" -eq 120 ]]; then
        echo "Error: notarization did not finish in 60 minutes; run xcodebuild -exportNotarizedApp later" >&2
        exit 1
      fi
      sleep 30
    done
    BUILT_APP="$NOTARIZED_DIR/ClearView.app"
  fi
fi

[[ -d "$BUILT_APP" ]] || { echo "Error: expected the app at $BUILT_APP" >&2; exit 1; }

echo "==> Checking architectures..."
for binary in "$BUILT_APP/Contents/MacOS/ClearView" \
              "$BUILT_APP/Contents/PlugIns/ClearViewWidget.appex/Contents/MacOS/ClearViewWidget"; do
  echo "    $(lipo -info "$binary")"
  # One architecture per call: lipo reads a second one as a file name.
  for arch in "${EXPECTED_ARCHS[@]}"; do lipo "$binary" -verify_arch "$arch"; done
done

if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  echo "==> Checking the signature and the App Group..."
  codesign --verify --deep --strict "$BUILT_APP"
  signature="$(codesign -d --verbose=2 "$BUILT_APP" 2>&1)"
  grep -E "^(Authority=Developer ID Application|TeamIdentifier|Timestamp)" <<< "$signature" | sed 's/^/    /' || true
  grep -q "^Authority=Developer ID Application: .*(${DEVELOPMENT_TEAM})$" <<< "$signature" \
    || { echo "Error: not signed with a Developer ID Application certificate of team $DEVELOPMENT_TEAM" >&2; exit 1; }
  grep -q "^TeamIdentifier=${DEVELOPMENT_TEAM}$" <<< "$signature" \
    || { echo "Error: the signature's team is not $DEVELOPMENT_TEAM" >&2; exit 1; }
  grep -q "^Timestamp=" <<< "$signature" || { echo "Error: the signature has no secure timestamp" >&2; exit 1; }
  grep -qE "^CodeDirectory .*flags=.*runtime" <<< "$signature" \
    || { echo "Error: the app is not signed with the Hardened Runtime" >&2; exit 1; }
  GROUP="${DEVELOPMENT_TEAM}.io.clearstack.clearview"
  for bundle in "$BUILT_APP" "$BUILT_APP/Contents/PlugIns/ClearViewWidget.appex"; do
    # PlistBuddy, not plutil -extract: plutil splits key paths at dots, and this key has dots.
    codesign -d --entitlements - --xml "$bundle" > "$WORK_DIR/entitlements.plist" 2>/dev/null \
      || { echo "Error: cannot read the entitlements of $bundle" >&2; exit 1; }
    ents="$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.application-groups:0" "$WORK_DIR/entitlements.plist" 2>/dev/null || true)"
    [[ "$ents" == "$GROUP" ]] || { echo "Error: $bundle is not signed with the App Group $GROUP (found: ${ents:-none})" >&2; exit 1; }
    plist_group="$(/usr/libexec/PlistBuddy -c "Print :ClearViewAppGroup" "$bundle/Contents/Info.plist")"
    [[ "$plist_group" == "$GROUP" ]] || { echo "Error: $bundle/Contents/Info.plist names $plist_group, not $GROUP" >&2; exit 1; }
  done
  if [[ "$NOTARIZE" == 1 ]]; then
    xcrun stapler validate "$BUILT_APP"
    spctl --assess --type execute --verbose=2 "$BUILT_APP"
  fi
fi

echo "==> Packaging..."
mkdir -p "$OUTPUT_DIR"
OUT_APP="$OUTPUT_DIR/ClearView.app"
# The universal build is the plain download; a single-architecture one says which.
if [[ "$ARCH" == universal ]]; then OUT_DMG="$OUTPUT_DIR/ClearView-${VERSION}.dmg"
else OUT_DMG="$OUTPUT_DIR/ClearView-${VERSION}-${ARCH}.dmg"; fi
rm -rf "$OUT_APP" "$OUT_DMG" "$OUT_DMG.sha256"
ditto "$BUILT_APP" "$OUT_APP"
# LICENSE, NOTICE and THIRD_PARTY_LICENSES.txt are in the app's Resources.
for file in LICENSE NOTICE THIRD_PARTY_LICENSES.txt; do
  [[ -f "$OUT_APP/Contents/Resources/$file" ]] || { echo "Error: the app does not bundle $file" >&2; exit 1; }
done
NOTARIZE="$NOTARIZE" "$SCRIPT_DIR/build-dmg.sh" "$OUT_APP" "$OUT_DMG"
(cd "$OUTPUT_DIR" && shasum -a 256 "$(basename "$OUT_DMG")" > "$(basename "$OUT_DMG").sha256")

if [[ "$NOTARIZE" == 1 ]]; then
  echo "==> Writing the Sparkle update..."
  UPDATES_DIR="$OUTPUT_DIR/updates"
  rm -rf "$UPDATES_DIR"
  mkdir -p "$UPDATES_DIR"
  ditto -c -k --sequesterRsrc --keepParent "$BUILT_APP" "$UPDATES_DIR/ClearView-${VERSION}-update.zip"
  "$WORK_DIR/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast" \
    --account clearview \
    --download-url-prefix "https://clearstackio.github.io/clearview/updates/" \
    "$UPDATES_DIR"
  # The feed must offer this build: Sparkle compares sparkle:version with the installed CFBundleVersion, so a
  # build number that was not raised makes an update nobody is offered.
  build_number="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$BUILT_APP/Contents/Info.plist")"
  app_version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$BUILT_APP/Contents/Info.plist")"
  [[ "$app_version" == "$VERSION" ]] || { echo "Error: the app is version $app_version, project.yml says $VERSION" >&2; exit 1; }
  feed="$UPDATES_DIR/appcast.xml"
  [[ "$(grep -c "<item>" "$feed")" -eq 1 ]] || { echo "Error: $feed should hold exactly one update" >&2; exit 1; }
  grep -q "<sparkle:version>${build_number}</sparkle:version>" "$feed" \
    || { echo "Error: $feed does not offer build $build_number" >&2; exit 1; }
  grep -q "url=\"https://clearstackio.github.io/clearview/updates/ClearView-${VERSION}-update.zip\"" "$feed" \
    || { echo "Error: $feed does not point at ClearView-${VERSION}-update.zip" >&2; exit 1; }
  grep -q 'sparkle:edSignature="' "$feed" || { echo "Error: $feed is not signed" >&2; exit 1; }
  echo "    Update feed offers ${VERSION} (build ${build_number}). Raise CURRENT_PROJECT_VERSION in project.yml"
  echo "    above every published build before the next release."
fi

echo "==> Done:"
echo "    $OUT_APP"
echo "    $OUT_DMG"
echo "    $OUT_DMG.sha256"
if [[ "$NOTARIZE" == 1 ]]; then
  echo "    $OUTPUT_DIR/updates/ (attach ClearView-${VERSION}-update.zip and appcast.xml to the GitHub release,"
  echo "    then: gh workflow run pages.yml --ref master)"
fi
