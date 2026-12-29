#!/bin/bash
# Opens an app in the background and checks that it runs. Just after a reinstall `open` can fail,
# such as with error -600, so it gets a few tries. Exits 1 when the app is still not running.
# Usage: scripts/open-app.sh <app> [--args argument...]
set -euo pipefail
app=$1

# The path tells the app from other copies, which have the same process name.
running() { pgrep -U "$UID" -f "^$app/Contents/MacOS/" > /dev/null; }

for _ in 1 2 3 4 5; do
  if open -g "$@" && running; then exit 0; fi
  sleep 2
  # It may run all the same, or only now be listed.
  if running; then exit 0; fi
done
echo "$app is not running: it did not open in 5 tries." >&2
exit 1
