#!/usr/bin/env python3
"""Compare two binaries with read-only fixture reports, without writing names or paths."""
import argparse
import json
import plistlib
import statistics
import subprocess
import tempfile
import time
from pathlib import Path


def binary(app):
    contents = app.expanduser().resolve() / "Contents"
    build = plistlib.loads((contents / "Info.plist").read_bytes())["CFBundleVersion"]
    return contents / "MacOS/Pearcleaner", build


def observe(binary_and_build, target, sensitivity, cwd):
    program, build = binary_and_build
    start = time.perf_counter_ns()
    process = subprocess.run([program, "list", "--json", "--sensitivity", sensitivity, target],
                             cwd=cwd, capture_output=True, timeout=45)
    ms = (time.perf_counter_ns() - start) / 1e6
    if process.returncode != 0:
        raise SystemExit(f"Build {build} returned {process.returncode}. Use a desktop session with access to the fixture.")
    report = json.loads(process.stdout)
    if (report.get("build") != build or report["target"]["sensitivity"] != sensitivity
            or report["target"]["path"] != target or not report["complete"] or report["issues"]
            or report.get("sizeMode") is not None):
        raise SystemExit("The scan settings or coverage changed.")
    return round(ms, 3), sorted((row["path"], row.get("reviewReason")) for row in report["items"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("baseline", "candidate", "fixture"):
        parser.add_argument("--" + key, type=Path, required=True)
    parser.add_argument("--runs", type=int, default=24)
    parser.add_argument("--warmups", type=int, default=2)
    parser.add_argument("--modes", choices=["strict", "enhanced", "deep"], nargs="+", default=["strict", "enhanced"])
    args = parser.parse_args()
    if args.runs < 2 or args.runs % 2 or args.warmups < 0:
        parser.error("Use an even number of rounds and nonnegative warmups.")
    manifest = json.loads(args.fixture.read_bytes())
    nodes = [manifest["app"], *manifest["related"]]
    if not all(Path(p).is_absolute() and Path(p).exists() for p in nodes):
        raise SystemExit("Fixture must be present and use absolute paths.")
    builds = [binary(args.baseline), binary(args.candidate)]
    if builds[0][1] == builds[1][1]:
        raise SystemExit("Expected two distinct builds.")
    expected = sorted((p, None) for p in nodes)
    result = {"builds": [b for _, b in builds], "unit": "ms", "warmups": args.warmups,
              "runs": args.runs, "items": len(nodes), "modes": {}}
    for mode in args.modes:
        rows = []
        with tempfile.TemporaryDirectory(prefix="pear-timing-") as work:
            for i in range(-args.warmups, args.runs):
                order = (0, 1) if i % 2 == 0 else (1, 0)
                pair = [None, None]
                for index in order:
                    pair[index], actual = observe(builds[index], manifest["app"], mode, work)
                    if actual != expected:
                        raise SystemExit(f"{mode}: Unexpected path or review status in build {builds[index][1]}.")
                if i >= 0:
                    rows.append(pair)
        a, b = (statistics.median(column) for column in zip(*rows))
        result["modes"][mode] = {"median_ms": [a, b], "reduction_percent": round((1 - b / a) * 100, 2),
                                 "faster_pairs": sum(t1 < t0 for t0, t1 in rows), "pairs_ms": rows}
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
