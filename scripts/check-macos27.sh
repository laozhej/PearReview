#!/bin/bash
set -euo pipefail
repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mkdir -p "$repo_dir/build/checks"
binary="$repo_dir/build/checks/macos27-compatibility"
compiler=(xcrun swiftc -parse-as-library)
case "${1:-}" in
    "") ;;
    --optimized) compiler+=(-O -whole-module-optimization); binary+="-opt" ;;
    --asan) compiler+=(-sanitize=address -g); binary+="-address" ;;
    --tsan) compiler+=(-sanitize=thread -g); binary+="-thread" ;;
    *) echo "Usage: bash scripts/check-macos27.sh [--optimized | --asan | --tsan]" >&2; exit 2 ;;
esac
"${compiler[@]}" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/AppListDelivery.swift" \
    "$repo_dir/Pearcleaner/Logic/NavigationHistory.swift" \
    "$repo_dir/Pearcleaner/Logic/SudoCacheTimeout.swift" \
    "$repo_dir/Pearcleaner/Logic/AppsUpdater/UpdaterSettings.swift" \
    "$repo_dir/Pearcleaner/Views/Settings/SettingsBackup.swift" \
    "$repo_dir/Pearcleaner/Logic/PKG/PackageReviewPaths.swift" \
    "$repo_dir/tests/PackageReviewTests.swift" \
    "$repo_dir/tests/SettingsBackupTests.swift" \
    "$repo_dir/Pearcleaner/Logic/FuzzySearch.swift" \
    "$repo_dir/Pearcleaner/Views/Components/SidebarDetailView/SidebarPreferences.swift" \
    "$repo_dir/Pearcleaner/Views/Components/SidebarDetailView/SidebarListCategory.swift" \
    "$repo_dir/Pearcleaner/Views/Components/VolumeCapacity.swift" \
    "$repo_dir/Pearcleaner/Logic/Brew/HomebrewPackage.swift" \
    "$repo_dir/Pearcleaner/Logic/Brew/HomebrewCatalog.swift" \
    "$repo_dir/Pearcleaner/Logic/Brew/ReviewedCask.swift" \
    "$repo_dir/Pearcleaner/Logic/Lipo.swift" \
    "$repo_dir/Pearcleaner/Logic/GlobalConsoleManager.swift" \
    "$repo_dir/Pearcleaner/Logic/UndoHistoryManager.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/ReviewedTrashBatch.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileReviewSelection.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileSearchModels.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileSearchOrdering.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileSearchSelection.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileSearchQuery.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileSearchLogic.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/PluginDataScan.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileDetailScan.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileTreeSize.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/ScanSafety.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/ScanSettings.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/AppFileMatchPolicy.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/AppDataName.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/OrphanScan.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/InstalledAppIndex.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/InstalledComponentIndex.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/ScanDirectory.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/FileScanSession.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/AppDataDirectoryMatcher.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/AppSigningMetadata.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/AppArchitecture.swift" \
    "$repo_dir/Pearcleaner/Logic/FileSearch/AppBundleIdentity.swift" \
    "$repo_dir/Pearcleaner/Logic/TCC/TCCModels.swift" \
    "$repo_dir/Pearcleaner/Logic/TCC/TCCQueryHelper.swift" \
    "$repo_dir/tests/SidebarTests.swift" \
    "$repo_dir/tests/VolumeCapacityTests.swift" \
    "$repo_dir/tests/UpdaterSidebarTests.swift" \
    "$repo_dir/tests/AppArchitectureTests.swift" \
    "$repo_dir/tests/HomebrewCatalogTests.swift" \
    "$repo_dir/tests/ReviewedCaskTests.swift" \
    "$repo_dir/tests/ConsoleLogTests.swift" \
    "$repo_dir/tests/ReviewedTrashTests.swift" \
    "$repo_dir/tests/FileReviewTests.swift" \
    "$repo_dir/tests/FileSearchAccuracyTests.swift" \
    "$repo_dir/tests/ScanAccuracyTests.swift" \
    "$repo_dir/tests/ScanPerformanceTests.swift" \
    "$repo_dir/tests/MacOS27CompatibilityTests.swift" \
    -o "$binary"
"$binary"
