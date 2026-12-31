#!/usr/bin/env python3
"""Check actual local Release signatures, independently of project settings."""
import plistlib
from pathlib import Path
import re
import subprocess
import sys


def check(executable, allowed):
    info = subprocess.run(["codesign", "-dv", str(executable)], capture_output=True, check=True).stderr
    if not re.search(rb"flags=.*\([^\n)]*\bruntime\b", info):
        raise SystemExit(f"Hardened runtime missing on {executable.name}")
    result = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", str(executable)],
                            capture_output=True, check=True)
    entitlements = plistlib.loads(result.stdout) if result.stdout else {}
    if entitlements not in allowed:
        raise SystemExit(f"Unexpected entitlements on {executable.name}")


app = Path(sys.argv[1])
source = Path(__file__).resolve().parents[1]
for path in (app / "Contents/MacOS/Pearcleaner", app / "Contents/MacOS/PearcleanerSentinel",
             app / "Contents/PlugIns/FinderOpen.appex/Contents/MacOS/FinderOpen"):
    binary = path.read_bytes()
    for directory in (source, Path.home()):
        if directory.parent != directory and (str(directory) + "/").encode() in binary:
            raise SystemExit(f"Local build paths found in {path.name}")
check(app, [{"com.apple.security.cs.disable-library-validation": True}])
check(app / "Contents/PlugIns/FinderOpen.appex", [{"com.apple.security.app-sandbox": True}])
check(app / "Contents/MacOS/PearcleanerSentinel", [
    {}, {"com.apple.application-identifier": "local.tools.PearReviewSentinel"}
])
print("PASS hardened local app, Finder sandbox and monitor, no debugger entitlements.")
