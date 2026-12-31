#!/usr/bin/env python3
"""Time read-only Pearcleaner list scans and check a disposable fixture manifest."""
import argparse
import json
import itertools
import re
import statistics
import subprocess
import time
import tempfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEBUG = ROOT / "build/DerivedData/Build/Products/Debug/Pear Review.app"


def measure(bundle, app, expected, workdir=None):
    binary = bundle.expanduser().resolve() / "Contents/MacOS/Pearcleaner"
    start = time.perf_counter()
    result = subprocess.run([str(binary), "list", app], capture_output=True, text=True, timeout=40, cwd=workdir)
    elapsed = time.perf_counter() - start
    paths = {line for line in result.stdout.splitlines() if line.startswith("/")}
    if result.returncode not in (0, 2) or paths != expected:
        raise SystemExit(f"{bundle.name} exited {result.returncode}, "
                         f"{len(expected - paths)} missing, {len(paths - expected)} unexpected")
    issues = set(re.findall(r"^\[(permission|timedOut|notStarted|other)\] (.+?): ",
                            result.stderr, re.MULTILINE))
    if (result.returncode == 2) != bool(issues):
        raise SystemExit("The CLI exit status and scan diagnostics disagree.")
    return elapsed, issues


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixture", type=Path, default=ROOT / "build/fixture.json")
    parser.add_argument("--candidate", type=Path, default=DEBUG)
    parser.add_argument("--baseline", type=Path, help="Optional older .app bundle to compare")
    parser.add_argument("--control", type=Path, help="Optional baseline rebuilt with the candidate's settings")
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--warmups", type=int, default=0, help="Discard this many complete rounds before timing")
    args = parser.parse_args()
    if args.runs < 1 or args.warmups < 0:
        parser.error("--runs must be positive and --warmups cannot be negative")
    if args.control and not args.baseline:
        parser.error("--control also requires --baseline")
    fixture = json.loads(args.fixture.read_text())
    app = fixture["app"]
    expected = {app, *fixture["related"]}
    if not all(Path(path).is_absolute() and Path(path).exists() for path in expected):
        parser.error("The fixture needs absolute paths to an existing app and its related files.")

    builds = [("candidate", args.candidate)]
    if args.baseline:
        builds.insert(0, ("baseline", args.baseline))
    if args.control:
        builds.insert(1, ("control", args.control))
    with tempfile.TemporaryDirectory(prefix="pear-benchmark-") as workspace:
        compare(builds, args, app, expected, workspace)


def compare(builds, args, app, expected, workspace):
    # Balance startup order across two or three builds. Older builds may
    # write a coverage file into their working directory, so use a private one.
    orders = list(itertools.permutations(builds))
    timings = {label: [] for label, _ in builds}
    first_issues = None
    changed = False
    for index in range(-args.warmups, args.runs):
        for label, bundle in orders[index % len(orders)]:
            elapsed, issues = measure(bundle, app, expected, workspace)
            if first_issues is None:
                first_issues = issues
            changed |= issues != first_issues
            if index < 0:
                continue
            timings[label].append(elapsed)
            counts = dict(Counter(kind for kind, _ in issues))
            print(f"{label} {index + 1}  {elapsed:.3f} s  {len(expected)} matches  {counts}", flush=True)
    for label, samples in timings.items():
        print(f"{label} median {statistics.median(samples):.3f} s "
              f"(range {min(samples):.3f}–{max(samples):.3f} s)")
    if changed:
        raise SystemExit("Scan coverage varied. Check diagnostics before comparing speed.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.TimeoutExpired, KeyError, ValueError) as error:
        raise SystemExit(str(error)) from error
