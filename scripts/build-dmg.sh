#!/usr/bin/env bash
# Packs a built ClearView.app into the download people install from: a disk image whose window shows ClearView,
# an arrow and an Applications link to drag it onto. Run by scripts/build-release.sh; can be run on its own.
#   build-dmg.sh <ClearView.app> <out.dmg>
# With DEVELOPMENT_TEAM it checks the signature of the app inside the image, and with NOTARIZE=1 its staple.
# Signs the image with a "Developer ID Application" certificate of DEVELOPMENT_TEAM when this Mac has one, and with
# NOTARY_PROFILE (a profile saved by `xcrun notarytool store-credentials`) notarizes and staples it; NOTARY_PROFILE
# without that certificate is an error. Without either the image is unsigned; the app inside keeps its own
# signature and stapled notarization.
# Needs uv (https://docs.astral.sh/uv/) for dmgbuild, which lays out the window without scripting Finder.
set -euo pipefail

APP="${1:?usage: build-dmg.sh <ClearView.app> <out.dmg>}"
OUT="${2:?usage: build-dmg.sh <ClearView.app> <out.dmg>}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DMGBUILD_VERSION="1.6.5"

[[ -d "$APP" ]] || { echo "Error: no app at $APP" >&2; exit 1; }
command -v uvx >/dev/null 2>&1 || { echo "Error: uv is not installed (brew install uv)" >&2; exit 1; }
if [[ -n "${NOTARY_PROFILE:-}" && -z "${DEVELOPMENT_TEAM:-}" ]]; then
  echo "Error: NOTARY_PROFILE needs DEVELOPMENT_TEAM, the team whose certificate signs the disk image" >&2
  exit 1
fi

WORK="$(mktemp -d)"
MOUNT="$WORK/mnt"
MOUNTED=0
cleanup() {
  if [[ "$MOUNTED" == 1 ]]; then hdiutil detach -quiet "$MOUNT" 2>/dev/null || true; fi
  rm -rf "$WORK"
}
trap cleanup EXIT
swift "$SCRIPT_DIR/dmg/background.swift" "$WORK/background.png" "$WORK/background@2x.png"

rm -f "$OUT"
uvx --from "dmgbuild==${DMGBUILD_VERSION}" dmgbuild -s "$SCRIPT_DIR/dmg/settings.py" \
  -D app="$APP" -D background="$WORK/background.png" "ClearView" "$OUT"

if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  # awk reads to the end (no early exit), so security never gets SIGPIPE under pipefail.
  identity="$(security find-identity -v -p codesigning \
    | awk -F'"' -v team="($DEVELOPMENT_TEAM)" '!found && /Developer ID Application/ && index($2, team) {found = $2} END {print found}')"
  if [[ -n "$identity" ]]; then
    echo "==> Signing the disk image with $identity..."
    codesign --sign "$identity" --timestamp "$OUT"
    codesign --verify --strict "$OUT"
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
      echo "==> Notarizing the disk image..."
      xcrun notarytool submit "$OUT" --keychain-profile "$NOTARY_PROFILE" --wait
      xcrun stapler staple "$OUT"
      xcrun stapler validate "$OUT"
    else
      echo "    The disk image is signed, not notarized (set NOTARY_PROFILE to notarize it)."
    fi
  elif [[ -n "${NOTARY_PROFILE:-}" ]]; then
    echo "Error: NOTARY_PROFILE is set, but this Mac's keychain has no Developer ID Application certificate of" >&2
    echo "team $DEVELOPMENT_TEAM to sign the disk image with (Xcode → Settings → Accounts → Manage Certificates)." >&2
    exit 1
  else
    echo "    No Developer ID Application certificate of team $DEVELOPMENT_TEAM in this Mac's keychain:"
    echo "    the disk image is unsigned; the app inside is checked below."
  fi
fi

# What people install is the copy inside the image: check it, not only the app it was made from.
mkdir -p "$MOUNT"
hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$OUT" >/dev/null
MOUNTED=1
INSIDE="$MOUNT/$(basename "$APP")"
[[ -d "$INSIDE" ]] || { echo "Error: $OUT does not hold $(basename "$APP")" >&2; exit 1; }
[[ -L "$MOUNT/Applications" && "$(readlink "$MOUNT/Applications")" == /Applications ]] \
  || { echo "Error: $OUT has no Applications link to /Applications" >&2; exit 1; }
if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  codesign --verify --deep --strict "$INSIDE"
  if [[ "${NOTARIZE:-0}" == 1 ]]; then
    xcrun stapler validate "$INSIDE"
    spctl --assess --type execute "$INSIDE"
    echo "    The app inside the image is signed, notarized and stapled."
  else
    echo "    The app inside the image is signed (not notarized)."
  fi
fi
hdiutil detach -quiet "$MOUNT"
MOUNTED=0
echo "    $OUT"
