#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
xcodebuild -version
python3 scripts/check-provenance.py
bash scripts/check-macos27.sh
bash scripts/build-local.sh --test
bash scripts/build-local.sh --optimized
python3 scripts/smoke.py
if [[ -e .git ]]; then
    git -c core.fsmonitor=false diff --exit-code -- Pearcleaner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
fi
