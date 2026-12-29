#!/bin/bash
# `./run.sh preview [suffix]`: installs a second app beside the real one, with its own identifier and
# app group and the made-up machines, and says "ready" once a placed widget of it shows the new build.
# While no widget of the copy is placed, it prints how to add one and leaves the check to the next run.
# `./run.sh preview [suffix] --remove` removes that copy and its data.
# `./run.sh preview [suffix] --panel` installs the copy and opens its floating panel at the pointer, with
# no widget needed.
# The suffix keeps copies apart. Without one, it is the number the branch name starts with, such as the
# issue number, or none.
# `--snapshot <file>` shows the machines of a saved snapshot file in place of the made-up ones.
# `--once` saves them one time and quits the app, so the widget's numbers can be watched as they age.
# `./run.sh preview [suffix] --stop` quits that copy's app.
# Exits non-zero when the build fails, a placed widget did not draw, the check cannot run or data is
# left over.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  echo -e "Usage: ./run.sh preview [suffix] [--snapshot <file>] [--once | --panel]\n       ./run.sh preview [suffix] --stop | --remove    a suffix takes letters and digits" >&2
  exit 2
}
suffix= remove= panel= stop= once= snapshot=
while [ $# -gt 0 ]; do
  argument=$1
  shift
  if [ "$argument" = --remove ]; then
    remove=yes
  elif [ "$argument" = --panel ]; then
    panel=yes
  elif [ "$argument" = --stop ]; then
    stop=yes
  elif [ "$argument" = --once ]; then
    once=yes
  elif [ "$argument" = --snapshot ] && [ $# -gt 0 ]; then
    snapshot=$1
    shift
  elif [ -z "$suffix" ] && [[ $argument =~ ^[A-Za-z0-9]+$ ]]; then
    # One spelling per copy: the file system ignores case and pkill does not.
    suffix=$(tr '[:upper:]' '[:lower:]' <<<"$argument")
  else
    usage
  fi
done
# --stop and --remove stand alone, and a panel would close with the app that --once quits.
if [ -n "$stop$remove" ] && [ -n "$panel$once$snapshot" ]; then usage; fi
if [ -n "$stop" ] && [ -n "$remove" ]; then usage; fi
if [ -n "$panel" ] && [ -n "$once" ]; then usage; fi
if [ -n "$snapshot" ]; then
  [[ $snapshot == /* ]] || snapshot=${CALLER_PWD:-.}/$snapshot
  if [ ! -f "$snapshot" ]; then
    echo "No snapshot file at $snapshot" >&2
    exit 2
  fi
fi
if [ -z "$suffix" ] && [[ $(git branch --show-current 2> /dev/null) =~ (^|/)([0-9]+)- ]]; then
  suffix=${BASH_REMATCH[2]}
fi
name=preview$suffix
label="Preview${suffix:+ $suffix}"
id=dev.fleetwidget.$name
installed="$HOME/Applications/Fleet Widget $label.app"
derived=$PWD/build/$name
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# Another app may have the file name already, such as a trial made by hand. Leave it alone.
if [ -d "$installed" ]; then
  found=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$installed/Contents/Info.plist" 2> /dev/null) || found=
  if [ "$found" != "$id" ]; then
    echo "$installed is not this command's copy. Choose another suffix." >&2
    exit 2
  fi
fi

# Stops the copy's app and widget processes. The path keeps every other app out of it.
stop_copy() {
  while pkill -U "$UID" -f "^$installed/Contents/"; do sleep 0.2; done
}

if [ -n "$stop" ]; then
  stop_copy
  echo "Fleet Widget $label is not running."
  exit 0
fi

if [ -n "$remove" ]; then
  stop_copy
  if [ -d "$installed" ]; then
    # Its menu may have turned on Open at login. macOS keeps that entry when only the app goes.
    # A copy built before that menu ignores the option and would run on, so it is stopped after 5 seconds.
    for binary in "$installed/Contents/MacOS/"*; do
      perl -e 'alarm 5; exec @ARGV' "$binary" -removeLoginItem YES || echo "No answer about its login item. If System Settings lists it under Login Items, remove it there." >&2
    done
    "$lsregister" -u "$installed" > /dev/null || true
    rm -rf "$installed"
  fi
  # macOS may have registered the build's own copy again.
  built="$derived/Build/Products/Release/FleetWidget.app"
  [ ! -d "$built" ] || "$lsregister" -u "$built" > /dev/null 2>&1 || true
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
  echo "Removed Fleet Widget $label and its data."
  exit 0
fi

if [ ! -f Local.xcconfig ]; then
  echo "Copy Local.example.xcconfig to Local.xcconfig and fill in your signing team." >&2
  exit 1
fi
mkdir -p build
stamp=$(date +%s)
# scripts/cleanup.sh knows this worktree's installed copies by these.
echo "$stamp" >> "build/$name.stamps"
if ! xcodebuild -project FleetWidget.xcodeproj -scheme FleetWidget -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "$derived" \
  APP_ID="$id" APP_GROUP="\$(DEVELOPMENT_TEAM).dev.fleetwidget.shared.$name" \
  CURRENT_PROJECT_VERSION="$(date +%y%m%d%H%M)" \
  NAME_SUFFIX="Preview$suffix" NAME_LABEL=" $label" PREVIEW_SUFFIX="$suffix" PREVIEW_STAMP="$stamp" \
  build > "build/$name.log" 2>&1; then
  grep 'error:' "build/$name.log" >&2 || true
  echo "The build failed. The full log is in build/$name.log." >&2
  exit 1
fi

built="$derived/Build/Products/Release/FleetWidget.app"
# The app itself says whether it can read the file, before it replaces the running copy.
if [ -n "$snapshot" ] && ! "$built/Contents/MacOS/"* -screenshots "$derived/check" -snapshot "$snapshot" > /dev/null 2>&1; then
  "$lsregister" -u "$built" > /dev/null || true
  echo "$snapshot is not a saved snapshot." >&2
  exit 1
fi
# The app reads a copy in the build folder. It may not be allowed to read where the file is, such as
# the Desktop, when the terminal is.
if [ -n "$snapshot" ]; then
  cp -f "$snapshot" "$derived/snapshot.json"
  snapshot=$derived/snapshot.json
fi
stop_copy
mkdir -p "$HOME/Applications"
rm -rf "$installed"
ditto "$built" "$installed"
# Drop the registration of the build's own copy, so only the installed one provides the widget.
"$lsregister" -u "$built" > /dev/null || true
# A widget process of the old build may have started again while the app was replaced.
pkill -U "$UID" -f "^$installed/Contents/PlugIns/" || true
args=()
[ -z "$snapshot" ] || args+=(-snapshot "$snapshot")
[ -z "$once" ] || args+=(-once YES)
if [ -n "$panel" ]; then
  scripts/open-app.sh "$installed" --args -panel YES ${args[@]+"${args[@]}"}
  echo "The panel of Fleet Widget $label is open. Escape or a click elsewhere closes it."
  exit 0
fi
# The app saves its machines as it starts and asks the widget to reload.
scripts/open-app.sh "$installed" ${args[@]+--args "${args[@]}"}

checked=0
swift scripts/placed.swift --drew "$id" "$stamp" || checked=$?
case $checked in
  0) echo "Fleet Widget $label is ready." ;;
  3)
    echo "Installed, not checked yet. Right-click the desktop, choose Edit Widgets and add Fleet Widget $label."
    echo "Then run this again: that run checks that the widget drew."
    ;;
  4) echo "Installed, not checked." ;;
  *) exit "$checked" ;;
esac
