#!/bin/bash
# Makes the README screenshots (assets/screenshots/) and the launch video (build/launch/clearview-launch.mp4)
# from the Debug build's demo mode (App/State/DemoMode.swift): example.net servers, no SSH, nothing saved.
#
#   scripts/launch-media/make.sh
#
# Needs Xcode, ffmpeg, pngquant and oxipng (brew install ffmpeg pngquant oxipng), and Screen Recording permission
# for the terminal. The demo copy is built in build/launch with its own bundle id (io.clearstack.clearview.demo),
# so it shares no settings, lock or windows with a ClearView you run; the script stops only the copies it started.
set -euo pipefail
cd "$(dirname "$0")/../.."
here=scripts/launch-media
out=build/launch
mkdir -p "$out/shots" "$out/frames" "$out/bin" assets/screenshots
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

scripts/generate-project.sh >/dev/null
# The bundle id is the one DemoMode requires; build/launch keeps this build apart from your own.
xcodebuild -project ClearView.xcodeproj -scheme ClearView -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath "$out/DerivedData" CODE_SIGNING_ALLOWED=NO CLEARVIEW_BUNDLE_ID=io.clearstack.clearview.demo \
  -onlyUsePackageVersionsFromResolvedFile build -quiet
app="$out/DerivedData/Build/Products/Debug/ClearView.app"
swiftc -O "$here/window.swift" -o "$out/bin/window"
swiftc -O "$here/compose.swift" -o "$out/bin/compose"

demo_pid=""
stop_demo() {
  if [ -n "$demo_pid" ]; then kill "$demo_pid" 2>/dev/null || true; wait "$demo_pid" 2>/dev/null || true; fi
  demo_pid=""
}
trap stop_demo EXIT

# shoot <scene> <dark|light>: one demo launch (this script's own process), one window capture.
shoot() {
  local mode=Dark; [ "$2" = light ] && mode=Light
  "$app/Contents/MacOS/ClearView" -ClearViewDemo "$1" -ClearViewDemoAppearance "$2" \
    -clearview.appearanceMode "$mode" >/dev/null 2>&1 &
  demo_pid=$!
  local window="" tries=0
  while [ -z "$window" ] && [ $tries -lt 40 ]; do # up to 20 s for the window
    sleep 0.5; tries=$((tries + 1))
    window=$("$out/bin/window" "$demo_pid" | cut -d' ' -f1)
  done
  [ -n "$window" ] || { echo "no window for scene $1 ($2)" >&2; exit 1; }
  sleep 3 # the window is placed and drawn
  screencapture -l "$window" -x "$out/shots/$1-$2.png"
  stop_demo
  echo "captured $1 ($2)"
}
for scene in fleet containers node node-history node-agents menu; do shoot "$scene" dark; done
for scene in fleet node menu; do shoot "$scene" light; done

# README screenshots: smaller files, same pixels.
for name in fleet-dark node-light node-history-dark node-agents-dark menu-dark; do
  pngquant --force --quality 80-95 --output "assets/screenshots/$name.png" "$out/shots/$name.png"
  oxipng -q -o 4 "assets/screenshots/$name.png"
done

# Video: 1920×1080, 30 fps, H.264, no audio, 29 s. Each frame gets a slow zoom; 0.5 s crossfades.
"$out/bin/compose" "$out/shots" App/Assets.xcassets/AppIcon.appiconset/icon_512x512_2x.png "$out/frames"
fps=30; fade=0.5
names=(00-intro 01-scene 02-scene 03-scene 04-scene 05-scene 06-scene 07-outro)
durations=(3.5 4 4 4 4 4.5 4 4.5)
inputs=(); filters=""
for i in "${!names[@]}"; do
  d=${durations[$i]}; frames=$(awk "BEGIN{print int($d*$fps)}")
  inputs+=(-loop 1 -framerate $fps -t "$d" -i "$out/frames/${names[$i]}.png")
  filters+="[$i:v]zoompan=z='1+0.035*on/$frames':x='iw/2-(iw/zoom/2)':y='ih/2-(ih/zoom/2)':d=1:s=1920x1080:fps=$fps,setsar=1,format=yuv420p[v$i];"
done
previous=v0; offset=0
for ((j = 1; j < ${#names[@]}; j++)); do
  offset=$(awk "BEGIN{print $offset + ${durations[$((j - 1))]} - $fade}")
  filters+="[$previous][v$j]xfade=transition=fade:duration=$fade:offset=$offset[x$j];"
  previous=x$j
done
ffmpeg -loglevel error -y "${inputs[@]}" -filter_complex "${filters%;}" -map "[$previous]" \
  -c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -profile:v high -movflags +faststart -r $fps "$out/clearview-launch.mp4"
echo "wrote $out/clearview-launch.mp4 and assets/screenshots/"
