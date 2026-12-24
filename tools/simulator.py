"""Prints the UDID of the simulator to test on: an iPhone Pro on the newest iOS that has one."""
import json
import re
import subprocess
import sys

devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"]))["devices"]
best = None
for runtime, phones in devices.items():
    m = re.search(r"\.iOS-(\d+)-(\d+)$", runtime)
    if not m:
        continue
    for d in phones:
        if not d["name"].startswith("iPhone"):
            continue
        rank = ("Pro" in d["name"], int(m[1]), int(m[2]))
        if best is None or rank > best[0]:
            best = (rank, d["udid"], d["name"])
if best is None:
    sys.exit("Kein iPhone-Simulator gefunden")
print(f"{best[2]}, iOS {best[0][1]}.{best[0][2]}", file=sys.stderr)
print(best[1])
