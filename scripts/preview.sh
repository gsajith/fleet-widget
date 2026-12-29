#!/bin/bash
# `./run.sh preview`: installs a second app beside the real one, with its own identifier and app group
# and the made-up machines, and says "ready" once a placed widget of it shows the new build. While no
# widget of the copy is placed, it prints how to add one and leaves the check to the next run.
# `./run.sh preview --remove` removes that copy and its data.
# PREVIEW_NAME=Other makes a further copy, with its own app, identifier and data.
# Exits non-zero when the build fails, a placed widget did not draw, the check cannot run or data is
# left over.
set -euo pipefail
cd "$(dirname "$0")/.."

word=${PREVIEW_NAME:-Preview}
name=$(tr '[:upper:]' '[:lower:]' <<<"$word")
if ! [[ $name =~ ^[a-z0-9]+$ ]] || [ "$name" = app ]; then
  echo "PREVIEW_NAME takes letters and digits, and not \"app\", which is the real app." >&2
  exit 2
fi
if [ $# -gt 1 ] || { [ $# -eq 1 ] && [ "$1" != --remove ]; }; then
  echo "Usage: ./run.sh preview [--remove]" >&2
  exit 2
fi
id=dev.fleetwidget.$name
installed="$HOME/Applications/Fleet Widget $word.app"
derived=$PWD/build/$name
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# Another app may have the file name already, such as a trial made by hand. Leave it alone.
if [ -d "$installed" ]; then
  found=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$installed/Contents/Info.plist" 2> /dev/null) || found=
  if [ "$found" != "$id" ]; then
    echo "$installed is not this command's copy. Choose another PREVIEW_NAME." >&2
    exit 2
  fi
fi

# Stops the copy's app and widget processes. The path keeps every other app out of it.
stop_copy() {
  while pkill -U "$UID" -f "^$installed/Contents/"; do sleep 0.2; done
}

if [ "${1:-}" = --remove ]; then
  stop_copy
  if [ -d "$installed" ]; then
    "$lsregister" -u "$installed" > /dev/null || true
    rm -rf "$installed"
  fi
  rm -rf "$derived"
  shopt -s nullglob
  data=("$HOME/Library/Group Containers/"*".dev.fleetwidget.shared.$name"
    "$HOME/Library/Containers/$id.widget" "$HOME/Library/Preferences/$id.plist")
  left=
  for path in ${data[@]+"${data[@]}"}; do
    [ -e "$path" ] || continue
    # macOS may keep a container's folder and its own record in it. Everything else has to go.
    rm -rf "$path" 2> /dev/null || true
    [ -e "$path" ] || continue
    if ! files=$(find "$path" ! -type d ! -name .com.apple.containermanagerd.metadata.plist) || [ -n "$files" ]; then
      left+="  $path"$'\n'
    fi
  done
  if [ -n "$left" ]; then
    printf 'Removed the app, but data of the copy is left in:\n%s' "$left" >&2
    exit 1
  fi
  echo "Removed Fleet Widget $word and its data."
  exit 0
fi

if [ ! -f Local.xcconfig ]; then
  echo "Copy Local.example.xcconfig to Local.xcconfig and fill in your signing team." >&2
  exit 1
fi
mkdir -p build
stamp=$(date +%s)
if ! xcodebuild -project FleetWidget.xcodeproj -scheme FleetWidget -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "$derived" \
  APP_ID="$id" APP_GROUP="\$(DEVELOPMENT_TEAM).dev.fleetwidget.shared.$name" \
  NAME_SUFFIX="$word" NAME_LABEL=" $word" PREVIEW_STAMP="$stamp" \
  build > "build/$name.log" 2>&1; then
  grep 'error:' "build/$name.log" >&2 || true
  echo "The build failed. The full log is in build/$name.log." >&2
  exit 1
fi

built="$derived/Build/Products/Release/FleetWidget.app"
stop_copy
mkdir -p "$HOME/Applications"
rm -rf "$installed"
ditto "$built" "$installed"
# Drop the registration of the build's own copy, so only the installed one provides the widget.
"$lsregister" -u "$built" > /dev/null || true
# A widget process of the old build may have started again while the app was replaced.
pkill -U "$UID" -f "^$installed/Contents/PlugIns/" || true
# The app saves the made-up machines as it starts and asks the widget to reload.
open -g "$installed"

checked=0
swift scripts/placed.swift --drew "$id" "$stamp" || checked=$?
case $checked in
  0) echo "Fleet Widget $word is ready." ;;
  3)
    echo "Installed, not checked yet. Right-click the desktop, choose Edit Widgets and add Fleet Widget $word."
    echo "Then run this again: that run checks that the widget drew."
    ;;
  4) echo "Installed, not checked." ;;
  *) exit "$checked" ;;
esac
