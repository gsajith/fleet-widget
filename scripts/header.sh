#!/bin/bash
# Rebuilds the README header and the social preview picture in docs/ from fresh demo screenshots.
# Opens no window. Needs Google Chrome, or another Chromium named in CHROME.
# Usage: scripts/header.sh [photo]
# The photo, a cut-out with a clear background, stands in for the drawn PC. Without one named here it is
# local/header-pc.png, which Git ignores, and without that file the header shows the drawn PC.
set -euo pipefail
photo=${1:-}
[ -z "$photo" ] || photo=$(realpath "$photo")
cd "$(dirname "$0")/.."
if [ -z "$photo" ] && [ -f local/header-pc.png ]; then photo=$PWD/local/header-pc.png; fi
# The app would draw the PC in place of a file that is no picture.
if [ -n "$photo" ] && ! sips -g pixelWidth "$photo" 2> /dev/null | grep -q 'pixelWidth: [1-9]'; then
  echo "$photo is not a picture." >&2
  exit 1
fi
chrome=${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}
[ -x "$chrome" ] || { echo "Google Chrome is missing. Name another Chromium in CHROME." >&2; exit 1; }

# The build has the real app's identifier, so macOS must not keep it beside the installed one.
built=$PWD/build/shots/Build/Products/Release/FleetWidget.app
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
profile=$(mktemp -d)
finish() {
  code=$?
  rm -rf "$profile"
  "$lsregister" -u "$built" > /dev/null 2>&1 || true
  if "$lsregister" -dump | grep -F "$PWD/build/shots/" >&2; then
    echo "macOS still lists this build. Run scripts/cleanup.sh --remove." >&2
    code=1
  fi
  exit "$code"
}
trap finish EXIT

shots=$PWD/build/header-shots
rm -rf "$shots"
mkdir -p "$shots"
if ! LOOK_OUT=$shots bash .github/look-shots > build/header.log 2>&1; then
  echo "The app could not draw its screenshots. The full log is in build/header.log." >&2
  exit 1
fi
if [ -n "$photo" ]; then
  if ! "$built/Contents/MacOS/FleetWidget" -screenshots "$shots" -picture "$photo" >> build/header.log 2>&1; then
    echo "The app could not draw with $photo." >&2
    exit 1
  fi
  for theme in light dark; do cp "$shots/own-picture-$theme.png" "$shots/two-machines-$theme.png"; done
fi

draw() { # <file> <width> <height> <query>
  rm -f "docs/$1"
  # Chrome can fail while it closes, after it wrote the picture, so the picture decides.
  "$chrome" --headless --no-first-run --user-data-dir="$profile" --hide-scrollbars \
    --force-device-scale-factor=1 --default-background-color=00000000 --window-size="$2,$3" \
    --screenshot="$PWD/docs/$1" "file://$PWD/scripts/header.html?$4" >> build/header.log 2>&1 || true
  sips -g pixelWidth "docs/$1" 2> /dev/null | grep -q "pixelWidth: $2\$" || { echo "Chrome did not draw docs/$1. See build/header.log." >&2; exit 1; }
  echo "docs/$1"
}

# As tall as the panel plus margins. 1760 pixels show the cards at about their real size on GitHub.
panel=$(sips -g pixelHeight "$shots/panel-light.png" | awk '/pixelHeight/ { print $2 }')
for theme in light dark; do
  draw "header-$theme.png" 1760 $((panel + 180)) "theme=$theme"
  # For narrow screens: the same cards with less space around them.
  draw "header-narrow-$theme.png" 1036 $((panel + 80)) "theme=$theme"
done
draw social-preview.png 1280 640 "theme=light&social"
