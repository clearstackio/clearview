#!/usr/bin/env bash
# Generates ClearView.xcodeproj from project.yml and puts the committed Package.resolved in it, so Xcode, CI and
# release builds use the same dependency versions (build with -onlyUsePackageVersionsFromResolvedFile).
#   scripts/generate-project.sh            generate the project with the committed versions
#   scripts/generate-project.sh --update   resolve the newest versions project.yml allows and rewrite
#                                          Package.resolved (Xcode does not write it for a generated project)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
RESOLVED_IN_PROJECT=ClearView.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved

xcodegen generate --quiet

if [[ "${1:-}" == "--update" ]]; then
  rm -f "$RESOLVED_IN_PROJECT"   # resolve afresh, not from the old pins
  scratch="$(mktemp -d)"
  trap 'rm -rf "$scratch"' EXIT
  xcodebuild -resolvePackageDependencies -project ClearView.xcodeproj -scheme ClearView \
    -derivedDataPath "$scratch" >/dev/null
  python3 - "$scratch/SourcePackages/workspace-state.json" > "$scratch/Package.resolved" <<'PY'
import json, sys
state = json.load(open(sys.argv[1]))
pins = []
for dep in state["object"]["dependencies"]:
    ref = dep["packageRef"]
    if ref["kind"] != "remoteSourceControl":
        continue
    checkout = dep["state"]["checkoutState"]
    pin_state = {k: checkout[k] for k in ("revision", "version", "branch") if checkout.get(k)}
    pins.append({"identity": ref["identity"], "kind": "remoteSourceControl",
                 "location": ref["location"], "state": pin_state})
json.dump({"pins": sorted(pins, key=lambda p: p["identity"]), "version": 2}, sys.stdout, indent=2)
print()
PY
  mv "$scratch/Package.resolved" Package.resolved   # only after it was written in full
  echo "Package.resolved updated: review the diff, then commit it."
fi

# The package's own pins (used by swift test) must match the app's for every package both use.
python3 - Package.resolved Packages/ClearViewCore/Package.resolved <<'PY'
import json, sys
app, core = ({p["identity"]: p["state"].get("revision") for p in json.load(open(f))["pins"]} for f in sys.argv[1:])
diff = sorted(k for k in app.keys() & core.keys() if app[k] != core[k])
if diff:
    sys.exit("Package.resolved and Packages/ClearViewCore/Package.resolved pin different revisions of: "
             + ", ".join(diff) + ". Resolve the package too (swift package update in Packages/ClearViewCore).")
PY

if [[ -f Package.resolved ]]; then
  mkdir -p "$(dirname "$RESOLVED_IN_PROJECT")"
  cp Package.resolved "$RESOLVED_IN_PROJECT"
fi
