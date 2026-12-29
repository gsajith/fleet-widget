#!/bin/bash
# Rebuilds the README header and the social preview picture in docs/ from fresh demo screenshots.
# Opens no window. Needs Google Chrome, or another Chromium named in CHROME.
# Usage: scripts/header.sh
set -euo pipefail
cd "$(dirname "$0")/.."
chrome=${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}
[ -x "$chrome" ] || { echo "Google Chrome is missing. Name another Chromium in CHROME." >&2; exit 1; }

shots=$PWD/build/header-shots
rm -rf "$shots"
mkdir -p "$shots"
if ! LOOK_OUT=$shots bash .github/look-shots > build/header.log 2>&1; then
  echo "The app could not draw its screenshots. The full log is in build/header.log." >&2
  exit 1
fi

profile=$(mktemp -d)
trap 'rm -rf "$profile"' EXIT

draw() { # <file> <width> <height> <query>
  rm -f "docs/$1"
  "$chrome" --headless --no-first-run --user-data-dir="$profile" --hide-scrollbars \
    --force-device-scale-factor=1 --default-background-color=00000000 --window-size="$2,$3" \
    --screenshot="$PWD/docs/$1" "file://$PWD/scripts/header.html?$4" >> build/header.log 2>&1
  [ -s "docs/$1" ] || { echo "Chrome did not draw docs/$1. See build/header.log." >&2; exit 1; }
  echo "docs/$1"
}

# The header is as tall as the panel plus its margins.
panel=$(sips -g pixelHeight "$shots/panel-light.png" | awk '/pixelHeight/ { print $2 }')
for theme in light dark; do
  draw "header-$theme.png" 1440 $((panel + 180)) "theme=$theme"
  # For narrow screens: the same cards with less space around them.
  draw "header-narrow-$theme.png" 1036 $((panel + 80)) "theme=$theme"
done
draw social-preview.png 1280 640 "theme=light&social"
