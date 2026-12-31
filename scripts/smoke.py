#!/usr/bin/env python3
"""Check a local build with a disposable app. Never call a removal operation on a file."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
from tempfile import TemporaryDirectory
import uuid


def check(value, message):
    if not value:
        raise SystemExit(message)


def exercise(bundle, compare=None):
    contents = bundle.resolve() / "Contents"
    binary = contents / "MacOS/Pearcleaner"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    check(info["CFBundleIdentifier"] == "local.tools.PearReview", "Wrong application")
    check(info["CFBundleVersion"] == "130", "Unexpected build")
    check(not (contents / "Library/LaunchDaemons").exists(), "Unexpected daemon")
    check(not (contents / "Resources/askpass.sh").exists(), "Unexpected password bridge")
    keys = {"items", "issues", "complete", "marked", "measured",
            "requestedSizes", "accessDenied", "unverifiedContainers"}
    with TemporaryDirectory(prefix="review-smoke-") as temp:
        root = Path(temp).resolve()

        def run(*args):
            return subprocess.run([binary, *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  cwd=root, timeout=45)

        version = run("--version")
        check(version.returncode == 0 and version.stdout.strip() == b"Pear Review 5.4.3 (130)",
              "Wrong command-line version")
        for command in ["uninstall", "uninstall-all", "remove-orphaned"]:
            help_text = run("help", command)
            check(help_text.returncode == 0 and b"--apply" in help_text.stdout, "Missing explicit change flag")
        missing = root / "missing-private.app"
        for command in ["uninstall", "uninstall-all"]:
            rejected = run(command, missing)
            check(rejected.returncode != 0 and b"--apply" in rejected.stderr, "Missing change gate")
        check(not missing.exists(), "Test target must not exist")
        bad = run("list", "--summary", missing)
        check(bad.returncode == 1 and not bad.stdout and b"missing-private" not in bad.stderr,
              "Invalid target did not fail privately")
        conflict = run("list", "--summary", "--json", missing)
        check(conflict.returncode != 0 and not conflict.stdout, "Conflicting output modes accepted")

        identity = "org.example.review" + uuid.uuid4().hex
        app = root / ("测试 & # " + identity[-12:] + ".app")
        data = {"CFBundleIdentifier": identity, "CFBundleShortVersionString": "1.0",
                "CFBundleName": identity[-12:], "CFBundlePackageType": "APPL",
                "CFBundleVersion": "1"}
        (app / "Contents").mkdir(parents=True)
        plist = app / "Contents/Info.plist"
        plist.write_bytes(plistlib.dumps(data))
        for depth in ("strict", "enhanced", "deep"):
            for measure in (False, True):
                options = ["--sensitivity", depth, *(["--sizes"] if measure else []), app]
                full = run("list", "--json", *options)
                check(full.returncode in (0, 2) and not full.stderr, "Report invocation failed")
                report = json.loads(full.stdout)
                check(report["target"]["bundleIdentifier"] == identity, "Bad target ID")
                check(Path(report["target"]["path"]) == app, "Bad target")
                check(report["target"]["sensitivity"] == depth, "Bad depth")
                check(report["build"] == "130" and report["schemaVersion"] == 1, "Incompatible report")
                check(report["complete"] == (full.returncode == 0), "Wrong completion status")
                matching = [i for i in report["items"] if Path(i["path"]) == app]
                check(len(matching) == 1, "Missing or duplicated fixture")
                if measure:
                    check(matching[0].get("logicalBytes") == plist.stat().st_size, "Incorrect byte count")
                redacted = run("list", "--summary", *options)
                check(redacted.returncode in (0, 2) and not redacted.stderr, "Public counts failed")
                payload = json.loads(redacted.stdout)
                check(set(payload) == {"summary"} and set(payload["summary"]) == keys, "Unexpected field")
                counts = payload["summary"]
                check(all(type(n) in (int, bool) for n in counts.values()), "Unexpected data in public counts")
                check(counts["complete"] == (redacted.returncode == 0), "Counts lost scan status")
                check(counts["requestedSizes"] == measure, "Wrong size status")
                if compare:
                    path = root / "private.pear-scan.json"
                    path.write_bytes(full.stdout)
                    readback = subprocess.run([compare, "--json", path], capture_output=True, timeout=15)
                    check(readback.returncode == full.returncode and not readback.stderr, "Viewer read failed")
                    check(payload == json.loads(readback.stdout), "Independent counts differ between scans")
                print(f"PASS {depth}, sizes={measure}, items={counts['items']}, complete={counts['complete']}")
        check((app / "Contents/Info.plist").read_bytes() == plistlib.dumps(data), "Changed fixture")


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=Path("build/Optimized/Build/Products/Release/Pear Review.app"))
    parser.add_argument("--compare", type=Path, help="Optional separately built scan-compare binary")
    args = parser.parse_args()
    exercise(args.app, args.compare.resolve() if args.compare else None)
