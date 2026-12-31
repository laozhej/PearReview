#!/usr/bin/env python3
"""Cross-check read-only list results against an independent local bundle inventory.

This measures specific error classes. It cannot determine ownership of every
file. No test creates data in real application folders or invokes an uninstall.
"""
import argparse
import json
import os
import plistlib
import re
import subprocess
import time
from pathlib import Path
from typing import NamedTuple
from xml.parsers.expat import ExpatError

ROOT = Path(__file__).resolve().parents[1]
DEBUG = ROOT / "build/DerivedData/Build/Products/Debug/Pear Review.app"
HOME = Path.home()
APPLICATIONS = (Path("/Applications"), HOME / "Applications")
PERSONAL = (HOME / "Documents", HOME / "Desktop", HOME / "Downloads")
COMMON = ("AppCleaner", "Google Chrome", "Xcode", "Visual Studio Code", "Firefox",
          "Discord", "Keynote", "ChatGPT", "Claude")
ISSUE = re.compile(r"^\[(permission|timedOut|notStarted|sizeUnavailable|other)\] (.+?): ", re.M)
SUFFIX = re.compile(r"\.(plist|savedstate|sfl[234]?|shipit|log|binarycookies)$")
HOST = re.compile(r"\.[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$")


def plist_id(path, key="CFBundleIdentifier"):
    try:
        if path.is_symlink() or not path.is_file() or path.stat().st_size > 8 * 1024 * 1024:
            return None
        raw = path.read_bytes()
        info = plistlib.loads(raw.rstrip(b"\0") if raw.startswith(b"<?xml") else raw)
        value = info.get(key) if isinstance(info, dict) else None
        return value.casefold() if isinstance(value, str) else None
    except (OSError, plistlib.InvalidFileException, ExpatError, ValueError):
        return None


def identifier(app):
    return plist_id(app / "Contents/Info.plist") or plist_id(app / "Info.plist")


def component_index():
    """Independent sample of installed helpers, plug-ins, and service labels."""
    seen, ids = set(), set()
    folders = ("PlugIns", "XPCServices", "Library/LoginItems", "Library/SystemExtensions",
               "Helpers", "Library/QuickLook", "Library/Spotlight", "Library/LaunchServices",
               "Library/Services", "Extensions", "Frameworks")
    extensions = {".app", ".xpc", ".plugin", ".qlgenerator", ".appex",
                  ".systemextension", ".dext", ".kext", ".bundle", ".mdimporter", ".framework"}

    def inspect(app, level=0):
        if app in seen or level > 4 or app.is_symlink() or not app.is_dir():
            return
        seen.add(app)
        if value := identifier(app):
            ids.add(value)
        contents = app / "Contents"
        for name in folders:
            directory = contents / name
            if directory.is_symlink() or not directory.is_dir():
                continue
            for item in directory.iterdir():
                if item.suffix.lower() in extensions:
                    inspect(item, level + 1)
        for helper in (contents / "Frameworks").glob("*.framework/Versions/*/Helpers/*.app"):
            if not helper.parent.parent.is_symlink():
                inspect(helper, level + 1)

    for root in APPLICATIONS:
        for pattern in ("*.app", "*/*.app", "*/*/*.app"):
            for item in root.glob(pattern):
                inspect(item)
    for library in (HOME / "Library", Path("/Library")):
        for name in ("PreferencePanes", "QuickLook", "Services", "Spotlight", "Audio/Plug-Ins/HAL",
                     "Audio/Plug-Ins/Components", "Audio/Plug-Ins/VST3", "Audio/Plug-Ins/VST",
                     "Internet Plug-Ins", "Input Methods", "Screen Savers"):
            for item in (library / name).glob("*"):
                inspect(item)
        for framework in (library / "Frameworks").glob("*.framework"):
            for pattern in ("Resources/Info.plist", "Versions/*/Resources/Info.plist"):
                for file in framework.glob(pattern):
                    if not any(folder.is_symlink() for folder in file.parents):
                        if value := plist_id(file):
                            ids.add(value)
        for name in ("LaunchAgents", "LaunchDaemons"):
            for item in (library / name).glob("*.plist"):
                if value := plist_id(item, "Label"):
                    ids.add(value)
    for directory in ("Extensions", "Filesystems", "SystemExtensions", "DriverExtensions",
                      "Security/SecurityAgentPlugins", "CoreMediaIO/Plug-Ins/DAL"):
        location = Path("/Library") / directory
        for pattern in (("*", "*/*") if directory == "SystemExtensions" else ("*",)):
            for item in location.glob(pattern):
                if not item.parent.is_symlink():
                    inspect(item)
    print(f"Independent component inventory: {len(ids)} distinct bundle IDs and service labels")
    return ids


def storage_stem(path):
    stem = SUFFIX.sub("", path.name.casefold())
    return HOST.sub("", stem) if path.parent.name == "ByHost" else stem


def component_conflicts(paths, components):
    conflicts = set()
    for path in paths:
        stem = storage_stem(path)
        shared = str(path).startswith(("/Library/", "/Users/Shared/"))
        if any(key == stem or key.startswith(stem + ".") or stem.startswith(key + ".")
               or (shared and key.startswith(stem)) for key in components):
            conflicts.add(path)
    return conflicts


def owner(path, known):
    name = path.name.casefold()
    if name in known:
        return name
    stem = storage_stem(path)
    return stem if stem in known else None


def normalized(path):
    # Match the /var and /private/var spellings without following user links.
    value = str(path)
    return Path("/private" + value) if value.startswith(("/var/", "/tmp/")) else path


def run_cli(bundle, app, baseline, sensitivity=None):
    binary = bundle.expanduser().resolve() / "Contents/MacOS/Pearcleaner"
    args = ["list", str(app)] if app else ["list-orphaned"]
    if app and sensitivity:
        args += ["--sensitivity", sensitivity]
    # Older builds only recognize list-orphaned when TERM is set.
    env = dict(os.environ, TERM="xterm" if baseline else "dumb")
    start = time.monotonic()
    result = subprocess.run([str(binary), *args], stdin=subprocess.DEVNULL, capture_output=True,
                            text=True, env=env, timeout=50)
    elapsed = time.monotonic() - start
    issues = ISSUE.findall(result.stderr)
    if result.returncode not in (0, 2) or (result.returncode == 2) != bool(issues):
        raise SystemExit(f"{args[0]} failed or reported inconsistent diagnostics (exit {result.returncode})")
    raw = [normalized(Path(line)) for line in result.stdout.splitlines() if line.startswith("/")]
    if not baseline and len(raw) != len(set(raw)):
        raise SystemExit(f"{args[0]} emitted duplicate paths")
    review = {normalized(Path(line[9:])) for line in result.stderr.splitlines() if line.startswith("[review] ")}
    if not review.issubset(raw):
        raise SystemExit(f"{args[0]} reported a review path outside the scan")
    return set(raw), len(issues), review, elapsed


def direct_index(identifiers):
    """Independently enumerate top-level storage names without using scanner output."""
    folders = ["Preferences", "Caches", "Application Support", "Application Scripts", "HTTPStorages",
               "WebKit", "Containers", "Saved Application State", "Logs", "Preferences/ByHost",
               "Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"]
    roots = [HOME / "Library" / folder for folder in folders]
    roots += [Path("/Library") / name for name in ("Preferences", "Application Support", "Caches", "Logs")]
    for key in ("DARWIN_USER_CACHE_DIR", "DARWIN_USER_TEMP_DIR"):
        location = subprocess.check_output(["/usr/bin/getconf", key], text=True).strip()
        if location.startswith("/"):
            roots.append(Path(location))
    entries = {key: set() for key in identifiers}
    checked = 0
    for root in roots:
        try:
            for path in root.iterdir():
                key = owner(path, identifiers)
                if key and not path.is_symlink():
                    entries[key].add(normalized(path))
            checked += 1
        except FileNotFoundError:
            continue
    print(f"Independent data inventory: {checked} directories, {sum(map(len, entries.values()))} exact paths")
    return entries


class Scan(NamedTuple):
    exact: set
    issues: int
    paths: set
    review: set


def additional_owner(path, identifier):
    """Check the remaining forms that may be eligible for bulk selection."""
    name = path.name.casefold()
    if name in {identifier + ".db", identifier + ".sqlite"}:
        return path.parent.name in {"Application Support", "Caches"}
    if name in {"com.apple.webkit." + helper + "+" + identifier for helper in ("networking", "webcontent", "gpu")}:
        return path.is_dir() and not path.is_symlink()
    if path.parent.name == "Containers" and HOST.fullmatch("." + name) and not path.is_symlink():
        metadata = path / ".com.apple.containermanagerd.metadata.plist"
        return plist_id(metadata, "MCMMetadataIdentifier") == identifier
    return False


def sample(bundle, targets, inventory, baseline, expected, direct=None, components=None, sensitivity=None):
    known = set(inventory.values())
    checks = {}
    scans = targets if sensitivity in ("enhanced", "deep") else [None, *targets]
    for app in scans:
        paths, issues, review, seconds = run_cli(bundle, app, baseline, sensitivity)
        current = inventory[app] if app else None
        owners = {p: owner(p, known) for p in paths}
        foreign = {p for p, value in owners.items() if value and value != current}
        matches = {p for p, value in owners.items() if value and value == current}
        personal = {p for p in paths if p != app and any(root == p or root in p.parents for root in PERSONAL)}
        bundles = {p for p in paths if p != app and p.suffix.lower() == ".app"
                   and (p.name.casefold() != current or (p / "Contents").exists() or (p / "Info.plist").exists())}
        shared = {p for p in paths if p.name in {
            "ByHost", "CrashReporter", "DiagnosticReports", "Application Support", "Google",
            "JetBrains", "FileProvider", "Group Containers", "Containers", "Preferences", "Caches"
        }}
        label = app.stem if app else "Orphan review"
        print(f"{label}: {len(paths)} paths, {len(matches)} exact, {len(foreign)} other IDs, "
              f"{len(personal)} personal, {len(shared)} shared roots, {len(review)} manual, "
              f"{issues} issues, {seconds:.3f}s", flush=True)
        checks[app] = Scan(matches, issues, paths, review)
        if app is None and components is not None:
            conflicts = component_conflicts(paths, components)
            print(f"Orphan candidates matching installed components: {len(conflicts)}")
            if conflicts and not baseline:
                raise SystemExit("Check registered components before treating these paths as leftovers.")
        if baseline:
            continue
        if app:
            extras = paths - review - matches - {normalized(app)}
            if any(not additional_owner(path, current) for path in extras):
                raise SystemExit(f"{label}: cannot verify an item eligible for bulk selection")
        if app and direct is not None:
            missing = direct[current] - paths
            if missing:
                raise SystemExit(f"{label}: {len(missing)} exact data paths missing. Check exclusions, permissions and changes on disk.")
        if app and normalized(app) not in paths:
            raise SystemExit(f"{label}: missing selected application (check exclusions)")
        if foreign or personal or bundles or shared:
            raise SystemExit(f"{label}: unexpected ownership, location or shared folder")
        if app in expected and (paths != expected[app] or review):
            raise SystemExit(f"{label}: unexpected fixture paths or review status")
        if not app and any(paths.intersection(items) for items in expected.values()):
            raise SystemExit("A live fixture appeared in the orphan scan")
    return checks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate", type=Path, default=DEBUG)
    parser.add_argument("--baseline", type=Path, help="Optional previous local build")
    parser.add_argument("--fixture", type=Path, help="Existing benchmark-scan.py fixture manifest")
    parser.add_argument("--app", type=Path, action="append", help="App to check (repeatable, replaces default examples)")
    parser.add_argument("--all-installed", action="store_true",
                        help="Check every direct, non-symlink bundle in the default app folders plus an independent data inventory")
    parser.add_argument("--all-modes", action="store_true",
                        help="Compare Strict, Enhanced and Deep without modifying saved preferences")
    args = parser.parse_args()
    if args.all_installed and args.app:
        parser.error("Choose --all-installed or --app")
    expected = {}
    targets = [a.expanduser().absolute() for a in args.app or []]
    if not args.app:
        targets = [p for p in [HOME / "Applications/Pear Review.app",
                                *(APPLICATIONS[0] / (n + ".app") for n in COMMON)] if p.is_dir()]
    if args.fixture:
        fixture = json.loads(args.fixture.read_text())
        app = Path(fixture["app"])
        files = {normalized(Path(path)) for path in [str(app), *fixture["related"]]}
        if not all(p.is_absolute() and p.exists() for p in files):
            parser.error("Fixture paths must be absolute and present")
        expected[app] = files
        targets.insert(0, app)
    targets = list(dict.fromkeys(targets))
    apps = [p for folder in APPLICATIONS for p in folder.glob("*.app")]
    inventory = {app: identifier(app) for app in dict.fromkeys(apps + targets)}
    inventory = {app: value for app, value in inventory.items() if value}
    if args.all_installed:
        targets = sorted(app for app in inventory if not app.is_symlink())
    if not targets or any(app not in inventory for app in targets):
        parser.error("Specify a readable installed application with a bundle ID using --app")
    print(f"Independent inventory: {len(inventory)} bundles, {len(set(inventory.values()))} IDs")
    components = component_index() if args.all_installed else None
    before = None
    if args.baseline:
        print("Baseline")
        before = sample(args.baseline, targets, inventory, True, expected, components=components)
    print("Candidate")
    direct = direct_index({inventory[app] for app in targets}) if args.all_installed else None
    after = sample(args.candidate, targets, inventory, False, expected, direct, components,
                   sensitivity="strict" if args.all_modes else None)
    if before:
        missing = sum(len(before[app].exact - after[app].exact) for app in targets)
        if missing:
            raise SystemExit(f"Missing {missing} previously matched exact-ID paths. Inspect changes on disk and exclusions.")
    if any(scan.issues for scan in after.values()):
        raise SystemExit("Incomplete scans. Review list diagnostics before drawing conclusions.")
    if args.all_modes:
        previous = after
        for mode in ("enhanced", "deep"):
            print(mode.title())
            current = sample(args.candidate, targets, inventory, False, expected, direct, components, mode)
            for app in targets:
                scan = current[app]
                if scan.issues or previous[app].paths - scan.paths:
                    raise SystemExit(f"{app.stem}: incomplete {mode} scan or missing earlier paths. Check for disk changes.")
                if scan.paths - scan.review != after[app].paths - after[app].review:
                    raise SystemExit(f"{app.stem}: {mode} changed which items are eligible for bulk selection")
            extras = [len(current[app].paths - after[app].paths) for app in targets]
            print(f"{mode.title()} added {sum(extras)} manual matches in {sum(bool(n) for n in extras)} apps over Strict")
            previous = current
    print(f"PASS: {len(targets)} applications, {sum(len(scan.exact) for scan in after.values())} exact-ID paths")


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.TimeoutExpired, KeyError, ValueError) as error:
        raise SystemExit(str(error)) from error
