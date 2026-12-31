#!/usr/bin/env python3
"""Read-only checks for the app and orphan report formats. Prints counts only."""
import argparse
from datetime import datetime, timezone
import json
import plistlib
import subprocess
import tempfile
from pathlib import Path


def require(condition, reason):
    if not condition:
        raise SystemExit(reason)


def run(binary, *args):
    return subprocess.run([str(binary), *args], capture_output=True, timeout=45)


def logical_bytes(path):
    # This independent check walks only the known, disposable fixture.
    if path.is_symlink() or not path.is_dir():
        return path.lstat().st_size
    return sum(logical_bytes(child) for child in path.iterdir())


def verify(binary, build, command, sensitivity=None, fixture=None, sizes=False):
    args = [command]
    if sensitivity:
        args += ["--sensitivity", sensitivity]
    if fixture:
        args.append(fixture["app"])
    json_run = run(binary, args[0], "--json", *(["--sizes"] if sizes else []), *args[1:])
    require(json_run.returncode in (0, 2), f"Unexpected JSON exit code {json_run.returncode}")
    require(json_run.stdout.count(b"\n") == 1, "Expected one JSON line")
    d = json.loads(json_run.stdout)
    require(d["schemaVersion"] == 1 and d["build"] == build and d["source"] == "cli", "Unexpected report header")
    require(d["complete"] is (json_run.returncode == 0), "Exit code disagrees with completeness")
    require(not d["issues"] or not d["complete"], "Issues suppressed")
    for issue in d["issues"]:
        require(issue["kind"] in {"permission", "timedOut", "notStarted", "sizeUnavailable", "other"},
                "Unknown issue kind")
        require(all(isinstance(issue[k], str) for k in ("path", "reason")), "Incomplete issue")
    items = d["items"]
    if int(build) >= 129:
        exported = datetime.strptime(d["exportedAt"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
        require(abs((datetime.now(timezone.utc) - exported).total_seconds()) < 120, "Wrong export time")
    if not sizes:
        require("sizeMode" not in d and all("logicalBytes" not in row for row in items), "Unexpected sizes")
    paths = {e["path"] for e in items}
    require(len(paths) == len(items) and all(p.startswith("/") for p in paths), "Bad or duplicate path")
    if fixture:
        require(d["kind"] == "application" and d["target"]["path"] == fixture["app"], "Wrong app target")
        require(d["target"]["bundleIdentifier"] == fixture["bundle_id"], "Wrong bundle ID")
        require(d["target"]["sensitivity"] in {"strict", "enhanced", "deep"}, "Unknown sensitivity")
        if sensitivity:
            require(d["target"]["sensitivity"] == sensitivity, "Wrong sensitivity override")
        require(paths == {fixture["app"], *fixture["related"]}, "Fixture path mismatch")
        require(all("reviewReason" not in row for row in items), "Unexpected review reason for exact fixture")
    else:
        require(d["kind"] == "orphans" and "target" not in d, "Invalid orphan report")
        require(all(e.get("reviewReason") in {"locked", "orphan", "unavailable"} for e in items),
                "Unexpected orphan reason")
    if sizes:
        require(fixture and d["sizeMode"] == "logical", "Unexpected size mode")
        for row in items:
            require(type(row.get("logicalBytes")) is int and row["logicalBytes"] >= 0, "Missing fixture size")
            require(row["logicalBytes"] == logical_bytes(Path(row["path"])), "Incorrect fixture size")
        print(f"PASS --sizes: {len(items)} known logical byte counts, exit {json_run.returncode}", flush=True)
        return d["target"]["sensitivity"]
    # The original line protocol cannot delimit names containing literal line breaks.
    if not any("\n" in path or "\r" in path for path in paths):
        plain = run(binary, *args)
        plain_paths = {line for line in plain.stdout.decode().split("\n") if line.startswith("/")}
        require(plain_paths == paths and plain.returncode == json_run.returncode, "Plain and JSON scans differ")
    print(f"PASS {command} {sensitivity or 'default'}: {len(items)} matches, {len(d['issues'])} issues, exit {json_run.returncode}",
          flush=True)
    return d.get("target", {}).get("sensitivity")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate", type=Path, required=True, help="Built .app")
    parser.add_argument("--fixture", type=Path, required=True, help="Existing isolated fixture manifest")
    parser.add_argument("--orphans", action="store_true", help="Also compare two consecutive orphan listings")
    args = parser.parse_args()
    fixture = json.loads(args.fixture.read_text())
    contents = args.candidate.resolve() / "Contents"
    binary = contents / "MacOS/Pearcleaner"
    build = plistlib.loads((contents / "Info.plist").read_bytes())["CFBundleVersion"]
    with tempfile.TemporaryDirectory() as temp:
        missing = run(binary, "list", "--json", str(Path(temp) / "missing-report-fixture.app"))
        require(missing.returncode == 1 and missing.stderr and not missing.stdout, "Invalid target protocol")
        print("PASS invalid app: stderr only, exit 1")
    saved = verify(binary, build, "list", fixture=fixture)
    for mode in ("strict", "enhanced", "deep"):
        verify(binary, build, "list", mode, fixture)
    require(saved == verify(binary, build, "list", fixture=fixture), "Sensitivity override leaked")
    if int(build) >= 129:
        for command in [["list", "--sizes", fixture["app"]], ["list-orphaned", "--sizes"]]:
            bad = run(binary, *command)
            require(bad.returncode != 0 and b"--sizes requires --json" in bad.stderr and not bad.stdout,
                    "Invalid --sizes invocation accepted")
        print("PASS --sizes requires --json for both commands", flush=True)
        verify(binary, build, "list", "strict", fixture, sizes=True)
    if args.orphans:
        verify(binary, build, "list-orphaned")


if __name__ == "__main__":
    try:
        main()
    except (KeyError, OSError, ValueError, subprocess.TimeoutExpired) as error:
        raise SystemExit(f"Report check failed ({type(error).__name__})") from error
