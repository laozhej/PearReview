#!/bin/bash
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: bash scripts/build-local.sh [--check | --test | --optimized | --help]

Builds Pear Review for this Mac with ad hoc signing.
Requires full Xcode 26 or newer. Does not install the app or open its window.
Verifies the bundle signature and license texts, then runs the read-only CLI help command.
Use --test to run the independent macOS XCTest suite and save results in build/XCTest/Logs/Test.
Use --optimized for a separate Release build signed locally for this Mac.
Use DEVELOPER_DIR to select an Xcode installation for this command.
HELP
}

case "${1:-build}" in
    --help|-h) usage; exit 0 ;;
    --check|--test|--optimized|build) mode="${1:-build}" ;;
    *) usage >&2; exit 2 ;;
esac
if (( $# > 1 )); then
    usage >&2
    exit 2
fi

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if ! xcode_version="$(xcodebuild -version 2>&1)"; then
    printf '%s\n' 'Full Xcode 26 or newer is required; Command Line Tools alone cannot build this app.' >&2
    printf '%s\n' 'After installing Xcode and completing its first launch, run:' >&2
    printf '%s\n' 'DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash scripts/build-local.sh' >&2
    exit 1
fi
if [[ ! "$xcode_version" =~ Xcode[[:space:]]+([0-9]+) ]] || (( BASH_REMATCH[1] < 26 )); then
    printf '%s\n' 'Xcode 26 or newer is required for the SwiftUI and macOS SDK features.' >&2
    exit 1
fi
if ! xcodebuild -license check >/dev/null 2>&1; then
    printf '%s\n' 'Xcode license acceptance is pending. Open Xcode, review its license agreement, and complete the first-launch setup.' >&2
    exit 1
fi
if ! xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
    printf '%s\n' 'Xcode reports pending first-launch components. If the build needs them, open Xcode to finish setup.' >&2
    # Optional platform downloads need not block a native macOS build.
fi
xcrun --find actool >/dev/null
xcrun --sdk macosx --show-sdk-path >/dev/null
xcrun --find swiftc >/dev/null
printf '%s\n' "$xcode_version"
if [[ "$mode" == --check ]]; then
    exit 0
fi

package_cache="$repo_dir/.build/PackageCache"
mkdir -p "$package_cache/artifacts"
if [[ ! -d "$repo_dir/.build/SourcePackages/artifacts/sparkle/Sparkle/Sparkle.xcframework" ]]; then
    bash "$repo_dir/scripts/fetch-sparkle.sh"
fi

derived_dir="$repo_dir/build/DerivedData"
action=build
configuration=Debug
# Only the local main app loads the Sparkle binary without a shared signing team.
settings=(CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PEAR_APP_ENTITLEMENTS=Builds/LocalAdHoc.entitlements)
# Coverage belongs to XCTest only. An instrumented CLI otherwise creates or
# appends default.profraw in the caller's working directory on every launch.
if [[ "$mode" != --test ]]; then
    settings+=(ENABLE_CODE_COVERAGE=NO)
fi
if [[ "$mode" == --test ]]; then
    derived_dir="$repo_dir/build/XCTest"
    action=test
elif [[ "$mode" == --optimized ]]; then
    derived_dir="$repo_dir/build/Optimized"
    configuration=Release
    # Locally signed Sparkle and the app lack a common Developer ID team.
    # Do not upload this local build as a signed or notarized download.
    settings+=(ONLY_ACTIVE_ARCH=YES SWIFT_OPTIMIZATION_LEVEL=-O SWIFT_COMPILATION_MODE=wholemodule)
    settings+=(ENABLE_HARDENED_RUNTIME=YES CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
    # Do not encode this Mac's source and object file names in the local app.
    settings+=(GCC_GENERATE_DEBUGGING_SYMBOLS=NO DEBUG_INFORMATION_FORMAT=dwarf SWIFT_SERIALIZE_DEBUGGING_OPTIONS=NO)

fi

xcodebuild \
    -project "$repo_dir/Pearcleaner.xcodeproj" \
    -scheme 'Pearcleaner Debug' \
    -configuration "$configuration" \
    -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$derived_dir" \
    -clonedSourcePackagesDirPath "$repo_dir/.build/SourcePackages" \
    -packageCachePath "$package_cache" \
    -onlyUsePackageVersionsFromResolvedFile \
    "${settings[@]}" \
    "$action"

bundle="$derived_dir/Build/Products/$configuration/Pear Review.app"
codesign --verify --deep --strict "$bundle"
if [[ "$mode" == --optimized ]]; then
    # The monitor is signed by its own target. Re-signing it on copy can
    # preserve old debug entitlements from a previous local build.
    cmp "$derived_dir/Build/Products/$configuration/PearcleanerSentinel" "$bundle/Contents/MacOS/PearcleanerSentinel"
    python3 "$repo_dir/scripts/check-signature.py" "$bundle"
fi
if [[ -e "$bundle/Contents/Library/LaunchDaemons" || -e "$bundle/Contents/MacOS/PearcleanerHelper" || -e "$bundle/Contents/Resources/askpass.sh" ]]; then
    printf '%s\n' 'Unexpected privileged service or password bridge in build output.' >&2
    exit 1
fi
for file in "$bundle/Contents/MacOS/"*; do
    links="$(otool -L "$file")"
    if grep -Eq '/PrivateFrameworks/|/(PackageKit|CommerceKit|StoreFoundation)\.framework/' <<<"$links"; then
        printf '%s\n' 'Unexpected private framework linkage.' >&2
        exit 1
    fi
done
# A dependency update also requires updating the bundled credit and text.
for package in AlinFoundation Sparkle swift-argument-parser; do
    checkout="$repo_dir/.build/SourcePackages/checkouts/$package"
    if [[ -n "$(git -c core.fsmonitor=false -C "$checkout" status --porcelain --untracked-files=normal)" ]]; then
        printf 'Unexpected changes in the %s dependency.\n' "$package" >&2
        exit 1
    fi
    revision="$(git -c core.fsmonitor=false -C "$checkout" rev-parse HEAD)"
    lockfile="$repo_dir/Pearcleaner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    expected="$(python3 -c 'import json,sys
with open(sys.argv[1]) as stream:
    pins = json.load(stream)["pins"]
print(next(pin["state"]["revision"] for pin in pins if pin["identity"] == sys.argv[2].lower()))' "$lockfile" "$package")"
    if [[ "$revision" != "$expected" ]] || ! grep -Fq "/tree/$revision" "$repo_dir/NOTICE"; then
        printf 'Review the NOTICE for %s at %s before packaging.\n' "$package" "$revision" >&2
        exit 1
    fi
    license=LICENSE
    if [[ "$package" == swift-argument-parser ]]; then license=LICENSE.txt; fi
    cmp "$checkout/$license" "$repo_dir/Licenses/$package.txt"
done
for notice in LICENSE.md NOTICE "$repo_dir"/Licenses/*.txt; do
    relative="${notice#"$repo_dir"/}"
    cmp "$repo_dir/$relative" "$bundle/Contents/Resources/$relative"
done
if [[ "$mode" == --test ]]; then
    (cd "$derived_dir" && "$bundle/Contents/MacOS/Pearcleaner" help >/dev/null)
else
    probe="$(mktemp -d "$derived_dir/help.XXXXXX")"
    (cd "$probe" && unset LLVM_PROFILE_FILE && "$bundle/Contents/MacOS/Pearcleaner" help >/dev/null)
    # The help command must leave its working directory empty.
    rmdir "$probe"
fi
printf '\nBuilt and verified: %s\n' "$bundle"
