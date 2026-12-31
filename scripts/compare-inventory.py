#!/usr/bin/env python3
"""Paired read-only comparison of two local builds. Print only aggregate results."""
import argparse
import collections
import json
from pathlib import Path
import plistlib
import runpy
import statistics
import subprocess
import tempfile
import time
from unicodedata import normalize


app_id = runpy.run_path(str(Path(__file__).with_name("check-scan-accuracy.py")))["identifier"]


def measure(bundle, target, mode, cwd):
    args = ["list", "--json", "--sensitivity", mode, str(target)] if target else ["list-orphaned", "--json"]
    start = time.perf_counter_ns()
    result = subprocess.run([bundle / "Contents/MacOS/Pearcleaner", *args],
                            capture_output=True, cwd=cwd, timeout=55)
    ms = (time.perf_counter_ns() - start) / 1e6
    if result.returncode not in (0, 2):
        raise SystemExit(f"{mode} process exited {result.returncode}.")
    doc = json.loads(result.stdout)
    if bool(doc["complete"]) != (result.returncode == 0) or doc["source"] != "cli":
        raise SystemExit("Incomplete status disagrees with exit code or source.")
    if target and (doc["target"]["sensitivity"] != mode or
                   normalize("NFC", doc["target"]["path"]) != normalize("NFC", str(target))):
        raise SystemExit("Unexpected report settings.")
    rows = {row["path"]: row.get("reviewReason") for row in doc["items"]}
    if len(rows) != len(doc["items"]):
        raise SystemExit("Duplicate paths.")
    return ms, rows, doc


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path, required=True)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--reverse", action="store_true", help="Reverse the order of both apps and binaries.")
    args = parser.parse_args()
    bundles = [p.expanduser().resolve() for p in (args.baseline, args.candidate)]
    builds = [plistlib.loads((p / "Contents/Info.plist").read_bytes())["CFBundleVersion"] for p in bundles]
    if builds[0] == builds[1]:
        raise SystemExit("Choose two distinct builds.")
    roots = [Path("/Applications"), Path.home() / "Applications"]
    targets = sorted(p for root in roots for p in root.glob("*.app") if not p.is_symlink() and app_id(p))
    if not targets:
        raise SystemExit("No direct application targets.")
    if args.reverse:
        targets.reverse()
    report = {"builds": builds, "apps": len(targets), "reverse": args.reverse, "modes": {}}
    passed = True
    with tempfile.TemporaryDirectory(prefix="pear-inventory-") as work:
        for number, mode in enumerate(["strict", "enhanced", "deep", "orphans"]):
            series = [[], []]
            counts = [0, 0]
            incomplete = collections.Counter()
            locations = collections.Counter()
            only_a = only_b = marks = unchanged = faster = 0
            for index, target in enumerate(targets if mode != "orphans" else [None]):
                order = (index + number + int(args.reverse)) % 2
                pair = [None, None]
                for k in (order, 1 - order):
                    elapsed, rows, doc = measure(bundles[k], target, mode, work)
                    if doc["build"] != builds[k]:
                        raise SystemExit("Unexpected executable build.")
                    if not doc["complete"] or doc["issues"]:
                        passed = False
                        for issue in doc["issues"] or [{"kind": "cancelled"}]:
                            kind = issue["kind"]
                            path = issue.get("path", "")
                            if path == "Spotlight":
                                zone = "spotlight"
                            elif path.endswith("/.com.apple.containermanagerd.metadata.plist"):
                                zone = "container-metadata"
                            elif path == "Launch Services":
                                zone = "registration"
                            else:
                                zone = "other"
                            locations[f"{builds[k]}-{zone}"] += 1
                            incomplete[f"{builds[k]}-{kind}"] += 1
                    series[k].append(elapsed)
                    counts[k] += len(rows)
                    pair[k] = (rows, doc.get("target"))
                if pair[0][1] != pair[1][1]:
                    raise SystemExit("Targets differ.")
                a, b = pair[0][0], pair[1][0]
                only_a += len(a.keys() - b.keys())
                only_b += len(b.keys() - a.keys())
                marks += sum(a[key] != b[key] for key in a.keys() & b.keys())
                unchanged += int(a == b)
                faster += int(series[0][-1] > series[1][-1])
            medians = [statistics.median(x) for x in series]
            if only_a or only_b or marks:
                passed = False
            report["modes"][mode] = dict(matches=counts, same_lists=unchanged,
                only_baseline=only_a, only_candidate=only_b, changed_marks=marks,
                issues=dict(incomplete), issue_locations=dict(locations), faster_pairs=faster,
                median_ms=[round(x, 3) for x in medians],
                reduction_percent=round((1-medians[1]/medians[0])*100, 2))
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0 if passed else 2


if __name__ == "__main__":
    raise SystemExit(main())
