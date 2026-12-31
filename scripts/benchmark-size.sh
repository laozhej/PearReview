#!/bin/bash
# Compare two read-only bundle walks. No app launches or permissions changes.
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$repo_dir/build/checks"
xcrun swiftc -O -parse-as-library \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileReviewSelection.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/ScanSafety.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/ScanDirectory.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileScanSession.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileTreeSize.swift" \
    "$repo_dir/tests/BundleSizeBenchmark.swift" \
    -o "$repo_dir/build/checks/bundle-size"
"$repo_dir/build/checks/bundle-size" "$@"
