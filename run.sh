#!/bin/bash
# Builds Fleet Widget, installs it in ~/Applications and starts it in the background, replacing the
# one that runs. The placed widgets belong to the installed copy, so they outlive this checkout.
# Usage: ./run.sh [demo]              demo shows made-up machines
#        ./run.sh preview [suffix] [--snapshot <file>] [--once]
#        ./run.sh preview [suffix] [--panel | --stop | --remove]  a second copy with made-up machines, see scripts/preview.sh
set -euo pipefail
# Where a relative path given to the preview starts.
caller=$PWD
cd "$(dirname "$0")"
if [ "${1:-}" = preview ]; then CALLER_PWD=$caller exec scripts/preview.sh "${@:2}"; fi

if [ ! -f Local.xcconfig ]; then
  echo "Copy Local.example.xcconfig to Local.xcconfig and fill in your signing team." >&2
  exit 1
fi
mkdir -p build
# macOS reads the widget's kind and sizes again only when the build number is new.
number=$(date +%y%m%d%H%M)
if ! xcodebuild -project FleetWidget.xcodeproj -scheme FleetWidget -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/dd \
  CURRENT_PROJECT_VERSION="$number" build > build/build.log 2>&1; then
  grep 'error:' build/build.log >&2 || true
  echo "The build failed. The full log is in build/build.log." >&2
  exit 1
fi

built=$PWD/build/dd/Build/Products/Release/FleetWidget.app
if pkill -U "$UID" -x FleetWidget; then
  while pgrep -U "$UID" -xq FleetWidget; do sleep 0.1; done
fi
installed=$HOME/Applications/FleetWidget.app
mkdir -p "$HOME/Applications"
rm -rf "$installed"
ditto "$built" "$installed"
# A widget process started from the replaced copy can live on. macOS starts a new one when it needs it.
pkill -U "$UID" -x FleetWidgetExtension || true

# The build registers its own copy with macOS. Drop that, so only the installed one provides the
# widget. This comes after the stop: macOS registers an app again when it was still running.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -u "$built" > /dev/null || true

args=()
[ "${1:-}" = demo ] && args=(--args -demo YES)
scripts/open-app.sh "$installed" ${args[@]+"${args[@]}"}
echo "Installed build $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$installed/Contents/Info.plist")."
# pluginkit names no build number, only the copy that provides the widget. It can lag behind the open.
listed=
for _ in 1 2 3 4 5; do
  if pluginkit -m -v -i dev.fleetwidget.app.widget | grep -F "$installed/Contents/PlugIns/" > /dev/null; then
    listed=yes
    break
  fi
  sleep 1
done
[ -n "$listed" ] || echo "macOS does not list the installed widget yet. AGENTS.md has the troubleshooting." >&2
echo "Fleet Widget is running in the background. Stop it with: pkill -x FleetWidget"
