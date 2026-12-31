#!/usr/bin/env python3
"""Verify local provenance and packaging inputs. No network or git writes."""
import hashlib
import json
import plistlib
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASE = "7724df7111bff82ae243301cf701992ef05ecf19"
LOCK = ROOT / "Pearcleaner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"


def git(*args):
    return subprocess.check_output(["git", "-c", "core.fsmonitor=false", *args], cwd=ROOT)


def require(valid, reason):
    if not valid:
        raise SystemExit(reason)


def main():
    history = (ROOT / ".git").exists()
    license_data = (ROOT / "LICENSE.md").read_bytes()
    require(hashlib.sha256(license_data).hexdigest() ==
            "2e3f6873b82c46bcec7ad793987484923e1c9e7a0c2127d6cfbbf2f54ef00642",
            "Unexpected upstream license")
    if history:
        if git("rev-parse", "--is-shallow-repository").strip() == b"true":
            raise SystemExit("Use a full clone for history checks or use an extracted source archive.")
        git("merge-base", "--is-ancestor", BASE, "HEAD")
        require(license_data == git("show", f"{BASE}:LICENSE.md"), "Upstream license changed")
    text = license_data.decode("utf-8")
    notice = (ROOT / "NOTICE").read_text()
    require(BASE in notice and text.split("Licensor: alienator88", 1)[0] + "Licensor: alienator88" in notice,
            "The upstream revision and complete Commons Clause notice are required")
    policy = f"https://github.com/alienator88/Pearcleaner/blob/{BASE}/README.md#license"
    for path, warning in (("README.md", "Non-commercial"), ("docs/zh-Hans.md", "非商业"), ("NOTICE", "non-commercial")):
        contents = (ROOT / path).read_text(encoding="utf-8")
        require(policy in contents and warning in contents, f"Check upstream monetization notice in {path}")
    credit_view = (ROOT / "Pearcleaner/Views/Settings/LicenseDocument.swift").read_text()
    require(f"alienator88/Pearcleaner/tree/{BASE}" in credit_view, "Check the in-app upstream link")
    pins = json.loads(LOCK.read_text())["pins"]
    expected = {
        "https://github.com/alienator88/AlinFoundation": "f61241c2ea1856ef41cbfc965afe9d756121456f",
        "https://github.com/sparkle-project/Sparkle": "9a1d2a19d3595fcf8d9c447173f9a1687b3dcadb",
        "https://github.com/apple/swift-argument-parser.git": "309a47b2b1d9b5e991f36961c983ecec72275be3"
    }
    require(len(pins) == len(expected) and {pin["location"]: pin["state"]["revision"] for pin in pins} == expected,
            "Check pinned revisions before publishing")
    for pin in pins:
        repo = pin["location"].removesuffix(".git")
        revision = pin["state"]["revision"]
        require(repo + "/tree/" + revision in notice, f"Review the NOTICE for {pin['identity']}")
        require((ROOT / "Licenses" / (repo.split("/")[-1] + ".txt")).is_file(),
                f"Missing license for {pin['identity']}")
    for project in ("SwiftPrivilegedHelper", "mas"):
        require((ROOT / f"Licenses/{project}.txt").is_file(), f"Missing license for {project}")
    project = (ROOT / "Pearcleaner.xcodeproj/project.pbxproj").read_text()
    require("APP_BUILD = 130;" in project and "PRODUCT_BUNDLE_IDENTIFIER = local.tools.PearReview;" in project,
            "Wrong application identity or version")
    for marker in ("PackageKit.framework", "PrivateFrameworks", "PearcleanerHelper", "askpass.sh"):
        require(marker not in project, f"Review unexpected project reference to {marker}")
    def entitlements(name):
        return plistlib.loads((ROOT / "Builds" / f"{name}.entitlements").read_bytes())

    require(entitlements("PersonalFinder") == {"com.apple.security.app-sandbox": True},
            "Check Finder extension sandbox")
    require(entitlements("Personal") == {} and
            entitlements("LocalAdHoc") == {"com.apple.security.cs.disable-library-validation": True},
            "Keep local signing exceptions separate from default entitlements")
    build = (ROOT / "scripts/build-local.sh").read_text()
    require("CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO" in build and "ENABLE_HARDENED_RUNTIME=NO" not in build,
            "Check local release signing options")
    bootstrap = (ROOT / "scripts/fetch-sparkle.sh").read_text()
    require("github.com/sparkle-project/Sparkle/releases/download/2.8.0/" in bootstrap and
            "dfb69c5b4d040a162c8076817e96ef635f5627f3af606222376c870e03b9f8ca" in bootstrap,
            "Review Sparkle distribution and checksum")
    for file in (ROOT / "Pearcleaner").rglob("*.swift"):
        code = file.read_text().replace('environment.removeValue(forKey: "SUDO_ASKPASS")', "")
        require(all(fragment not in code for fragment in (
            "pearcleaner-local-", "/tmp/homebrew-autoupdate.log", "cleanupPearcleanerTempDirs(",
            "com.alienator88.Pearcleaner", "uninstallPearcleaner(", "SUDO_ASKPASS")),
            f"Review legacy integration in {file.name}")
    if not history:
        print("PASS archive license, notices, dependencies and project configuration. No Git history in archive.")
        return
    # Git diff covers tracked paths in the worktree, including unstaged edits.
    changes = git("diff", "--no-ext-diff", "--name-only", "--diff-filter=MR", "-z", BASE).decode().split("\0")
    modified = [name for name in changes if name]
    for name in modified:
        header = (ROOT / name).read_bytes()[:1024].lower()
        require(any(tag in header for tag in (b"modified", b"adapted", b"personal")),
                f"Check change notice on {name}")
    tracked = git("ls-files", "-z").decode().split("\0")
    for name in tracked:
        require(not name.startswith(("build/", ".build/")) and
                not name.lower().endswith((".pear-scan.json", ".profraw", ".pyc", ".p12", ".p8", ".mobileprovision",
                                          ".key", ".pem", ".zip", ".bundle", ".profdata", ".xcuserstate")),
                f"Remove local output or signing materials from source control: {name}")
    print(f"PASS upstream ancestry and license, {len(pins)} pinned dependencies, "
          f"{len(modified)} modified file headings, tracked output exclusions")


if __name__ == "__main__":
    main()
