#!/bin/bash
# Builds Fleet Widget and starts it in the background, replacing the one that runs.
# Usage: ./run.sh [demo]    demo shows made-up machines
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -f Local.xcconfig ]; then
  echo "Copy Local.example.xcconfig to Local.xcconfig and fill in your signing team." >&2
  exit 1
fi
mkdir -p build
if ! xcodebuild -project FleetWidget.xcodeproj -scheme FleetWidget -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build/dd build > build/build.log 2>&1; then
  grep 'error:' build/build.log >&2 || true
  echo "The build failed. The full log is in build/build.log." >&2
  exit 1
fi

if pkill -U "$UID" -x FleetWidget; then
  while pgrep -U "$UID" -xq FleetWidget; do sleep 0.1; done
fi
args=()
[ "${1:-}" = demo ] && args=(--args -demo YES)
open -g build/dd/Build/Products/Release/FleetWidget.app ${args[@]+"${args[@]}"}
echo "Fleet Widget is running in the background. Stop it with: pkill -x FleetWidget"
