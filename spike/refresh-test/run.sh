#!/bin/zsh
# Usage: ./run.sh <run name> <interval in seconds> [minutes, default 15]
# Starts the app in the background, screenshots the desktop widget after the last request, then
# quits the app. results/conditions.tsv gets the load and how covered the widget was, every 30 s.
set -eu
cd "${0:h}"
name=$1 interval=$2 requests=$(( ${3:-15} * 60 / $2 ))
team=$(sed 's/.*= *//' Local.xcconfig)
log="$HOME/Library/Group Containers/$team.fleet-widget.refresh-test/requests.log"
sent() { awk -F'\t' -v run="$name" '$2 == run { n++ } END { print n + 0 }' "$log" }
window() { build/widget-window "Refresh Test Desktop" || echo "none none" }

mkdir -p results
[[ -x build/widget-window ]] || swiftc -O widget-window.swift -o build/widget-window
[[ $(sent) == 0 ]] || { echo "run name $name is already used"; exit 1 }
! pgrep -xq RefreshTest || { echo "the app is already running"; exit 1 }

open -g build/dd/Build/Products/Release/RefreshTest.app --args -run "$name" -interval "$interval"
next=0
while (( $(sent) < requests )); do
    pgrep -xq RefreshTest || (( SECONDS < 10 )) || { echo "the app is not running"; exit 1 }
    if (( SECONDS >= next )); then
        printf '%s\t%s\t%s\t%s\n' "$(date +%s)" "$name" "$(sysctl -n vm.loadavg | cut -d' ' -f2)" \
            "$(window | cut -d' ' -f2)" >> results/conditions.tsv
        next=$(( SECONDS + 30 ))
    fi
    sleep 0.5
done
sleep 2 # time for the widget to draw the last counter
date +%s > "results/$name-desktop.time"
screencapture -x -o -l "$(window | cut -d' ' -f1)" "results/$name-desktop.png" || echo "no screenshot"
pkill -x RefreshTest
