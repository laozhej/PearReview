#!/bin/bash
# Personal Pear Review additions. Distributed under LICENSE.md.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p build/checks
xcrun swiftc -parse-as-library -O -whole-module-optimization \
    Pearcleaner/Logic/FileSearch/{FileScanSession,ScanDirectory,ScanSafety,FileReviewSelection,FileSearchModels,FileSearchOrdering}.swift \
    tests/FileSearchOrderingBenchmark.swift -o build/checks/ordering
build/checks/ordering "$@"
