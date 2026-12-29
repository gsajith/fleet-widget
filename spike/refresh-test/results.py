#!/usr/bin/env python3
"""Prints the results table for the refresh test, as Markdown.

Reads the logs in the app group container and results/observations.tsv, which holds one line per
screenshot: run, placement, screenshot time (seconds since 1970), counter seen on screen.
"""
import sys
from pathlib import Path

here = Path(__file__).parent
team = (here / "Local.xcconfig").read_text().split("=")[1].strip()
logs = Path.home() / "Library/Group Containers" / f"{team}.fleet-widget.refresh-test"


def rows(path):
    return [line.split("\t") for line in path.read_text().splitlines()] if path.exists() else []


runs = {}  # name -> (interval, {counter: time})
for time, run, interval, counter, front in rows(logs / "requests.log"):
    runs.setdefault(run, (int(interval), {}))[1][int(counter)] = float(time)
    if front != "background":
        print(f"warning: the app was in front at request {counter} of {run}", file=sys.stderr)
seen = {(run, place): (float(time), int(counter))
        for run, place, time, counter in rows(here / "results/observations.tsv")}

print("| Run | Placement | Interval | Requests | Longest request gap | Timeline calls | "
      "Requests seen | Longest gap | Counter behind | Verdict |")
print("|---|---|---|---|---|---|---|---|---|---|")
for run, (interval, requests) in runs.items():
    if len(sys.argv) > 1 and run not in sys.argv[1:]:
        continue
    sent = sorted(requests.values())
    request_gap = max((b - a for a, b in zip(sent, sent[1:])), default=0)
    for place in ("desktop", "center"):
        # A call belongs to the run whose counter it read.
        calls = [(float(t), int(c)) for t, c in rows(logs / f"timeline-{place}.log")
                 if int(c) in requests]
        reached = len({c for _, c in calls}) / len(requests)
        # The start and end of the run count, so a widget that stops early shows a long gap.
        times = sorted([sent[0], *(t for t, _ in calls), sent[-1]])
        gap = max(b - a for a, b in zip(times, times[1:])) if len(times) > 1 else 0
        # Notification Center stays closed during the runs, so only its log is reported.
        behind, verdict = None, "no screenshot" if place == "desktop" else "not judged"
        if (run, place) in seen:
            shot, counter = seen[run, place]
            last = max(t for t in sent if t <= shot)
            behind = last - requests[counter] if counter in requests else float("inf")
            passed = reached >= 0.9 and gap <= 3 * interval and behind <= 2 * interval
            verdict = "pass" if passed else "fail"
        print(f"| {run} | {place} | {interval} s | {len(requests)} | {request_gap:.1f} s | "
              f"{len(calls)} | {reached:.0%} | {gap:.1f} s | "
              f"{'-' if behind is None else f'{behind:.0f} s'} | {verdict} |")
