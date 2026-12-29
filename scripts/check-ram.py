#!/usr/bin/env python3
"""Compares the RAM figure in the app's snapshot with Activity Monitor's Memory Used.

Usage: scripts/check-ram.py                  the running app, for 40 seconds, matched in time
       scripts/check-ram.py <snapshot.json>  a snapshot file, against the figure of this moment

Open Activity Monitor on its Memory tab first. The terminal needs the Accessibility permission, and
permission to control System Events.
Exits 1 when the two are more than 3 percentage points apart, 2 when it cannot tell.
"""
import json
import re
import statistics
import subprocess
import sys
import time
from pathlib import Path

LIMIT = 3  # percentage points
SECONDS = 40
APPLE_EPOCH = 978307200  # the snapshot counts seconds from 2001, Python from 1970

READ_TEXTS = """
JSON.stringify(Application("System Events").processes.byName("Activity Monitor")
    .windows[0].groups.groups.staticTexts.value())
"""


def stop(message):
    print(message, file=sys.stderr)
    sys.exit(2)


def activity_monitor():
    """Memory Used over Physical Memory in percent, or None when the window does not show them."""
    try:
        answer = subprocess.run(["osascript", "-l", "JavaScript", "-e", READ_TEXTS],
                                capture_output=True, text=True, timeout=20)
    except subprocess.TimeoutExpired:  # macOS may be asking for permission
        return None
    texts = re.findall(r'"([^"]*)"', answer.stdout)

    def gigabytes(label):
        # The figure is the text after its label.
        if label not in texts[:-1]:
            return None
        found = re.fullmatch(r"([\d.,]+)\sGB", texts[texts.index(label) + 1])
        return float(found[1].replace(",", ".")) if found else None

    used, physical = gigabytes("Memory Used:"), gigabytes("Physical Memory:")
    return used / physical * 100 if used and physical else None


def snapshot(path):
    """When this Mac's figure was taken, and the figure in percent."""
    try:
        data = json.loads(path.read_text())
        ram = data["machines"][0]["ram"]
        # A fraction, or used and installed bytes.
        fraction = ram["used"] / ram["installed"] if isinstance(ram, dict) else ram
        return data["takenAt"] + APPLE_EPOCH, fraction * 100
    except (OSError, ValueError, KeyError, IndexError, TypeError) as error:
        stop(f"No RAM figure in the snapshot: {error!r}")


def show(ram, value):
    print(f"app {ram:.1f}%  Activity Monitor {value:.1f}%  difference {ram - value:+.1f}")
    return ram - value


now = activity_monitor()
if now is None:
    stop("No Memory Used figure. Open Activity Monitor on its Memory tab, and allow this terminal "
         "under System Settings, Privacy & Security, both Accessibility and Automation.")

if len(sys.argv) > 1:
    difference = show(snapshot(Path(sys.argv[1]))[1], now)
else:
    found = list(Path.home().glob("Library/Group Containers/*.dev.fleetwidget.shared/snapshot.json"))
    if len(found) != 1:
        stop(f"Found {len(found)} snapshots of the app instead of one. Start it with ./run.sh.")

    readings, snapshots = [], {}
    end = time.time() + SECONDS
    while time.time() < end:
        before = time.time()
        value = activity_monitor()
        if value is not None:
            readings.append(((before + time.time()) / 2, value))
        taken, ram = snapshot(found[0])
        snapshots[taken] = ram
        time.sleep(0.3)

    # Memory can move by gigabytes in seconds, so only readings from the same second are compared.
    differences = []
    for taken, ram in snapshots.items():
        when, value = min(readings, key=lambda reading: abs(reading[0] - taken), default=(0, 0))
        if abs(when - taken) <= 1:
            differences.append(show(ram, value))
    if len(differences) < 3:
        stop(f"Only {len(differences)} snapshots had a reading within a second. Is the app running?")
    difference = statistics.median(differences)
    print(f"Median difference {difference:+.1f} points over {len(differences)} snapshots.")

print(f"The limit is {LIMIT} points.")
sys.exit(0 if abs(difference) <= LIMIT else 1)
