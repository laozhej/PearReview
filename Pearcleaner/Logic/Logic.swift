// Modified for the personal Pear Review build on 2026-12-29.
//
//  Logic.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/31/23.
//

import AlinFoundation
import Darwin
import Foundation
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// MARK: - String Sorting Extension

extension String {
    /// Returns a normalized sort key that handles Chinese characters via pinyin transformation
    /// Only applies expensive transformation when CJK characters are detected
    var sortKey: String {
        // Check if string contains CJK characters
        let containsCJK = self.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) ||  // CJK Unified Ideographs
            (0x3400...0x4DBF).contains(scalar.value) ||  // CJK Extension A
            (0x20000...0x2A6DF).contains(scalar.value)   // CJK Extension B
        }

        if containsCJK {
            // Apply pinyin transformation for Chinese characters
            let latin = self.applyingTransform(.toLatin, reverse: false) ?? self
            let noTone = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
            return noTone.lowercased()
        } else {
            // Fast path for non-CJK strings
            return self.lowercased()
        }
    }
}

private extension Array where Element == AppInfo {
    func sortedByAppName() -> [AppInfo] {
        map { (app: $0, key: $0.appName.sortKey) }
            .sorted { AppNameOrder.ascending($0.key, $1.key) }
            .map(\.app)
    }
}

/// Creates optimally-sized chunks for parallel processing based on system capabilities
/// - Parameters:
///   - array: The array to chunk
///   - minChunkSize: Minimum size per chunk (default: 10)
///   - maxChunkSize: Maximum size per chunk (default: 50)
/// - Returns: Array of chunks optimized for the current system
func createOptimalChunks<T>(from array: [T], minChunkSize: Int = 10, maxChunkSize: Int = 50) -> [[T]] {
    let coreCount = ProcessInfo.processInfo.activeProcessorCount
    let chunkSize = min(max(array.count / coreCount, minChunkSize), maxChunkSize)
    return array.chunked(into: chunkSize)
}

/// Workers compute each sort key once. Coalesce discovery and metadata
/// separately, leaving any rows changed by the user during a scan intact.
private struct AppListStream {
    let names: AppListDelivery<(app: AppInfo, key: String)>
    let details: AppListDelivery<AppInfo>

    @MainActor
    init(state: AppState, progress: Progress) {
        var keys: [String: String] = [:]
        names = AppListDelivery(progress: progress) { rows in
            for row in rows { keys[row.app.appName] = row.key }
            let all = state.sortedApps + rows.map(\.app)
            state.sortedApps = all.sorted {
                AppNameOrder.ascending(keys[$0.appName] ?? $0.appName, keys[$1.appName] ?? $1.appName)
            }
        }
        details = AppListDelivery(progress: progress) { rows in
            let updates = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            state.sortedApps = state.sortedApps.map { row in
                guard row.metadataPending, var info = updates[row.id] else { return row }
                info.fileSize = row.fileSize
                info.fileIcon = row.fileIcon
                return info
            }
        }
    }
}

/// All refresh paths share one owner. A cancelled load cannot replace a newer
/// folder selection, finish its progress indicator or trigger an updater scan.
func loadApps(folderPaths: [String], useStreaming: Bool = false) {
    Task { @MainActor in
        await loadAppsAsync(folderPaths: folderPaths, useStreaming: useStreaming)
    }
}

@MainActor
@discardableResult
func loadAppsAsync(folderPaths: [String], useStreaming: Bool = false,
                   state: AppState = .shared) async -> Bool {
    let request = Progress(totalUnitCount: -1)
    state.appLoad?.cancel()
    state.appLoad = request
    state.isLoadingApps = true
    state.appListIssues = []
    state.sortedApps = []
    let listing = await Task.detached(priority: .userInitiated) {
        return ApplicationFolders.list(in: folderPaths, cancellation: request, excluding: isRestricted(atPath:))
    }.value
    guard state.appLoad === request, !request.isCancelled else { return false }
    state.appListIssues = listing.issues

    let stream = useStreaming ? AppListStream(state: state, progress: request) : nil
    let apps = await Task.detached(priority: .userInitiated) {
        getSortedApps(listing.apps, stream: stream, request: request, state: state)
    }.value
    guard state.appLoad === request, !request.isCancelled else { return false }
    if !useStreaming {
        state.sortedApps = apps
        state.isLoadingApps = false
        if UserDefaults.standard.object(forKey: "settings.updater.loadOnStartup") as? Bool ?? false {
            NotificationCenter.default.post(name: NSNotification.Name("AllAppsFullyLoaded"), object: nil)
        }
    }
    return true
}

// In streaming mode the final delivery of the mini rows owns the transition
// to a ready list. Linked files are only inspected when reviewing their app.
private func getSortedApps(_ apps: [URL], stream: AppListStream?, request: Progress, state: AppState) -> [AppInfo] {
    guard !request.isCancelled else { return [] }
    let metadataDictionary = stream != nil ? [:] : getMDLSMetadata(for: apps.map { $0.path }) ?? [:]
    guard !request.isCancelled else { return [] }

    if let stream {
        let chunks = createOptimalChunks(from: apps, minChunkSize: 10, maxChunkSize: 40)
        let group = DispatchGroup()
        let results = DispatchQueue(label: "local.tools.PearReview.appRows")
        var allMiniInfos: [AppInfoMini] = []
        let started = DispatchTime.now()
        for chunk in chunks {
            DispatchQueue.global(qos: .userInitiated).async(group: group) {
                guard !request.isCancelled else { return }
                let batch: [AppInfoMini] = chunk.compactMap { url in
                    guard !request.isCancelled else { return nil }
                    return autoreleasepool {
                        MetadataAppInfoFetcher.getAppInfoMini(fromMetadata: [:], atPath: url)
                    }
                }
                results.sync { allMiniInfos.append(contentsOf: batch) }
                let rows = batch.map { (app: $0.toAppInfo(), key: $0.appName.sortKey) }
                DispatchQueue.main.async { stream.names.append(rows) }
            }
        }

        group.notify(queue: .global(qos: .utility)) {
            guard !request.isCancelled else { return }
            let discovered = results.sync { allMiniInfos }
            // All row deliveries were enqueued before this block on the same queue.
            DispatchQueue.main.async {
                guard !request.isCancelled else { return }
                stream.names.finish()
                state.isLoadingApps = false
                #if DEBUG
                let ms = (DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
                GlobalConsoleManager.shared.appendOutput("App list: \(discovered.count) rows in \(ms) ms\n", source: CurrentPage.applications.title)
                #endif
            }

            // Bound bundle reads separately from discovery. Reuse the metadata
            // query and update several rows together to avoid re-rendering every row.
            let metadata = getMDLSMetadata(for: discovered.map { $0.path.path }) ?? [:]
            guard !request.isCancelled else { return }
            let plan = AppListSizePlan(hints: discovered.map {
                metadata[$0.path.path]?["kMDItemLogicalSize"] as? Int64 ?? 0
            })
            DispatchQueue.concurrentPerform(iterations: plan.workers) { _ in
                var updates: [AppInfo] = []
                var lastDelivery = DispatchTime.now()
                func deliver() {
                    guard !updates.isEmpty else { return }
                    DispatchQueue.main.async { [updates] in stream.details.append(updates) }
                    updates.removeAll(keepingCapacity: true)
                    lastDelivery = .now()
                }
                while let index = plan.next() {
                    guard !request.isCancelled else { return }
                    let mini = discovered[index]
                    updates.append(autoreleasepool {
                        MetadataAppInfoFetcher.upgradeToFullAppInfo(
                            mini: mini, metadata: metadata[mini.path.path] ?? [:],
                            cancellation: request, sizeWork: plan.work(for: index))
                    })
                    // A large app should appear as soon as measured, without
                    // waiting for another five large bundles to finish.
                    if updates.count == 6 || DispatchTime.now() >= lastDelivery + .milliseconds(150) {
                        deliver()
                    }
                }
                deliver()
            }
            DispatchQueue.main.async {
                guard !request.isCancelled else { return }
                stream.details.finish()
                #if DEBUG
                let ms = (DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
                GlobalConsoleManager.shared.appendOutput("App details: \(discovered.count) apps in \(ms) ms\n", source: CurrentPage.applications.title)
                #endif
                if UserDefaults.standard.object(forKey: "settings.updater.loadOnStartup") as? Bool ?? false {
                    NotificationCenter.default.post(name: NSNotification.Name("AllAppsFullyLoaded"), object: nil)
                }
            }
        }
        return []
    } else {
        // === FULL MODE: Load complete AppInfo immediately (for Updater, post-uninstall, etc.) ===
        let chunks = createOptimalChunks(from: apps, minChunkSize: 10, maxChunkSize: 40)
        let queue = DispatchQueue(label: "com.pearcleaner.appinfo.full", qos: .userInitiated, attributes: .concurrent)
        let group = DispatchGroup()

        var allFullInfos: [AppInfo] = []
        let resultsQueue = DispatchQueue(label: "com.pearcleaner.appinfo.full.results")

        for chunk in chunks {
            group.enter()
            queue.async {
                autoreleasepool {
                    let chunkFullInfos: [AppInfo] = chunk.compactMap { appURL in
                        guard !request.isCancelled else { return nil }
                        return autoreleasepool {
                            let appPath = appURL.path

                            // Load full AppInfo with all expensive properties
                            if let appMetadata = metadataDictionary[appPath],
                               let mini = MetadataAppInfoFetcher.getAppInfoMini(fromMetadata: appMetadata, atPath: appURL) {
                                return MetadataAppInfoFetcher.upgradeToFullAppInfo(mini: mini, metadata: appMetadata, cancellation: request)
                            } else {
                                // Fallback to direct full version
                                return AppInfoFetcher.getAppInfo(atPath: appURL)
                            }
                        }
                    }

                    resultsQueue.sync {
                        allFullInfos.append(contentsOf: chunkFullInfos)
                    }
                }
                group.leave()
            }
        }

        group.wait()

        // Sort alphabetically and return
        return allFullInfos.sortedByAppName()
    }
}

/// Resolve both roots without launching a shell on the caller's thread.
func darwinCT() -> (String, String) {
    func directory(_ name: Int32) -> String {
        let length = confstr(name, nil, 0)
        guard length > 1 else { return "" }
        var path = [CChar](repeating: 0, count: length)
        guard confstr(name, &path, length) == length else { return "" }
        let value = FileManager.default.string(withFileSystemRepresentation: path, length: length - 1)
        return value.hasPrefix("/") ? value : ""
    }
    return (directory(_CS_DARWIN_USER_CACHE_DIR), directory(_CS_DARWIN_USER_TEMP_DIR))
}

// Load item in Files view
func showAppInFiles(
    appInfo: AppInfo, appState: AppState, locations: Locations, waitForSlowLocations: Bool = false) {
    @AppStorage("settings.interface.animationEnabled") var animationEnabled: Bool = true
    @AppStorage("settings.general.searchSensitivity") var globalSensitivityLevel: SearchSensitivityLevel = .strict

    updateOnMain {
        appState.selectedItems = []

        // Initialize per-app sensitivity from global setting if not already set
        if appState.perAppSensitivity[appInfo.path.path] == nil {
            appState.perAppSensitivity[appInfo.path.path] = globalSensitivityLevel
        }

        let sensitivity = appState.perAppSensitivity[appInfo.path.path]
        func findFiles(for app: AppInfo) {
            appState.appInfo = app
            let finder = AppPathFinder(appInfo: app, locations: locations, appState: appState,
                                       sensitivityOverride: sensitivity)
            finder.findPaths(waitForSlowLocations: waitForSlowLocations)
        }

        appState.currentView = .files
        guard appInfo.metadataPending else {
            findFiles(for: appInfo)
            return
        }
        // An early click needs the same app groups, entitlements and team as
        // a fully loaded row. Leave bundle measurement to the interactive scan.
        let request = Progress(totalUnitCount: -1)
        appState.fileScan?.request.cancel()
        appState.appInfo = appInfo
        appState.fileScanIssues = []
        appState.fileScan = FileScanPreview(request: request)
        DispatchQueue.global(qos: .userInitiated).async {
            guard !request.isCancelled else { return }
            let metadata = getMDLSMetadata(for: [appInfo.path.path])?[appInfo.path.path] ?? [:]
            let app = MetadataAppInfoFetcher.upgradeToFullAppInfo(
                mini: appInfo.toMini(), metadata: metadata, measureSize: false)
            DispatchQueue.main.async {
                guard appState.fileScan?.request === request, !request.isCancelled else { return }
                findFiles(for: app)
            }
        }
    }
}

/// Cmd-Z and Delete History share the same result. Keep authorization off
/// the main actor and refresh only after a confirmed change.
@MainActor
func restoreRemovedFiles(_ ids: Set<UUID>, appState: AppState, fsm: FolderSettingsManager, locations: Locations) async {
    let history = UndoHistoryManager.shared
    guard !appState.isMovingToTrash, !history.isRestoring else { return }
    let reviewID = appState.fileReviewID
    let count = await history.restoreRecords(ids) { command in
        do {
            return try await runSUCommand(command, errorContext: "Restore failed").output
        } catch {
            printOS("Restore failed: \(error.localizedDescription)")
            return ""
        }
    }
    if history.restoreIssue != nil { appState.showDeleteHistory = true }
    guard count > 0 else { return }
    if history.restoreIssue == nil { playTrashSound(undo: true) }

    let refresh: String
    switch appState.currentPage {
    case .plugins: refresh = "PluginsViewShouldRefresh"
    case .fileSearch: refresh = "FileSearchViewShouldUndo"
    case .orphans: refresh = "ZombieViewShouldRefresh"
    case .packages: refresh = "PackagesViewShouldRefresh"
    case .development: refresh = "DevelopmentViewShouldRefresh"
    default:
        loadApps(folderPaths: fsm.folderPaths, useStreaming: true)
        if appState.currentView == .files, appState.fileReviewID == reviewID,
           appState.fileScan == nil, !appState.appInfo.bundleIdentifier.isEmpty {
            showAppInFiles(appInfo: appState.appInfo, appState: appState, locations: locations)
        }
        return
    }
    NotificationCenter.default.post(name: NSNotification.Name(refresh), object: nil)
}

// Reload apps list
func reloadAppsList(
    appState: AppState, fsm: FolderSettingsManager,
    completion: @escaping () -> Void = {}
) {
    Task { @MainActor in
        guard !Task.isCancelled, await loadAppsAsync(folderPaths: fsm.folderPaths, state: appState) else { return }
        completion()
    }
}

// Process CLI // ========================================================================================================

func handleLaunchMode() {
    var arguments = CommandLine.arguments
    let appKitOptions = ["-NSDocumentRevisionsDebugMode", "-AppleTextDirection", "-AppleLanguages"]
    while arguments.count >= 3 && appKitOptions.contains(arguments[1]) {
        arguments.removeSubrange(1...2)
    }

    let termType = ProcessInfo.processInfo.environment["TERM"]
    let isRunningInTerminal = termType != nil && termType != "dumb"

    // Check if any CLI command arguments are present (even if not in terminal)
    let cliCommands = ["uninstall", "uninstall-all", "remove-orphaned", "list", "list-orphaned", "help", "-h"]
    let hasCLICommand = arguments.dropFirst().contains { arg in
        cliCommands.contains(arg) || arg.hasPrefix("--")
    }

    if isRunningInTerminal || hasCLICommand {
        PearCLI.setupDependencies(locations: Locations(), fsm: .shared)
        do {
            // Drop the program name as to not interfere with argument parsing
            let args = Array(arguments.dropFirst())
            var command = try PearCLI.parseAsRoot(args)

            // Run the command if no errors in parsing were caught
            try command.run()
        } catch {
            PearCLI.exit(withError: error)  // Cli exit
        }
    }

}

// MARK: - Translation Pruning

/// Information about a language translation in an app bundle
struct LanguageInfo: Identifiable, Hashable {
    let id = UUID()
    let code: String                // e.g., "en", "es", "en-GB"
    let displayName: String         // Localized language name
    let isPreferred: Bool           // Is in user's macOS preferred languages
    let fileCount: Int              // Number of files in .lproj folder
    let lprojPaths: [URL]           // All .lproj folder paths for this language
}

/// Find all available language translations in an app bundle
/// - Parameter appBundlePath: Path to .app bundle
/// - Returns: Array of LanguageInfo for all languages found (excludes Base.lproj)
func findAvailableLanguages(in appBundlePath: String) async -> [LanguageInfo] {
    let fileManager = FileManager.default

    // Find all .lproj folders in Resources, PlugIns, and Frameworks
    let searchPaths = ["Contents/Resources", "Contents/PlugIns", "Contents/Frameworks"]
    var lprojPathsByLang: [String: [URL]] = [:]

    for searchPath in searchPaths {
        let fullSearchPath = URL(fileURLWithPath: appBundlePath).appendingPathComponent(searchPath)
        guard fileManager.fileExists(atPath: fullSearchPath.path),
              let enumerator = fileManager.enumerator(at: fullSearchPath, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }

        while let fileURL = enumerator.nextObject() as? URL {
            if fileURL.pathExtension == "lproj" {
                let langCode = fileURL.deletingPathExtension().lastPathComponent
                // Skip Base.lproj - never removable
                if langCode != "Base" {
                    lprojPathsByLang[langCode, default: []].append(fileURL)
                }
            }
        }
    }

    guard !lprojPathsByLang.isEmpty else { return [] }

    // Get user's preferred language codes (e.g., ["en-US", "fr-FR"])
    let preferredLanguages = Locale.preferredLanguages

    // Extract full language codes and base codes separately
    let preferredFullCodes = Set(preferredLanguages)  // e.g., ["en-US", "fr-FR"]
    let preferredBaseCodes = Set(preferredLanguages.map { String($0.prefix(2)) })  // e.g., ["en", "fr"]

    // Check if user has region-specific preferences (e.g., "en-US" vs just "en")
    let hasRegionalPreferences = preferredLanguages.contains { $0.contains("-") }

    // Build LanguageInfo for each language
    var languages: [LanguageInfo] = []

    for (langCode, paths) in lprojPathsByLang {
        // Get base language code (e.g., "en" from "en-GB")
        let baseLangCode = String(langCode.prefix(2))

        // Check if this is a preferred language
        // Keep if:
        // 1. Exact match with user's preferred language (e.g., "en-US" matches "en-US")
        // 2. Base language with no region specifier (e.g., "en" when user has "en-US")
        // 3. User has base-only preference (e.g., user has "en", keep all "en*" variants)
        let isPreferred: Bool
        if preferredFullCodes.contains(langCode) {
            // Exact match (e.g., user has "en-US", language is "en-US")
            isPreferred = true
        } else if !langCode.contains("-") && preferredBaseCodes.contains(langCode) {
            // Base language without region (e.g., "en" when user has "en-US")
            isPreferred = true
        } else if !hasRegionalPreferences && preferredBaseCodes.contains(baseLangCode) {
            // User has base-only preference (e.g., user has "en", keep all "en*")
            isPreferred = true
        } else {
            isPreferred = false
        }

        // Count files in first .lproj folder (representative)
        let fileCount = (try? fileManager.contentsOfDirectory(atPath: paths[0].path))?.count ?? 0

        // Get localized display name
        let displayName = Locale.current.localizedString(forLanguageCode: langCode) ?? langCode

        languages.append(LanguageInfo(
            code: langCode,
            displayName: displayName,
            isPreferred: isPreferred,
            fileCount: fileCount,
            lprojPaths: paths
        ))
    }

    // Sort: preferred first, then alphabetically
    return languages.sorted { first, second in
        if first.isPreferred != second.isPreferred {
            return first.isPreferred
        }
        return first.displayName.localizedCaseInsensitiveCompare(second.displayName) == .orderedAscending
    }
}

/// Remove translation files manually based on user selection
/// - Parameter languagesToRemove: Array of LanguageInfo objects to remove
func pruneLanguagesManual(languagesToRemove: [LanguageInfo]) async throws {
    guard !languagesToRemove.isEmpty else { return }

    // Flatten all lproj paths from all languages
    let lprojsToRemove = languagesToRemove.flatMap { $0.lprojPaths }

    // Get app name from AppState (always available since pruning is from selected app)
    let appName = AppState.shared.appInfo.appName

    // Use FileManagerUndo which automatically handles:
    // - Protected files with system authorization when required
    // - Bundled trash organization
    // - Undo support
    let bundleName = "\(appName) - Translations"
    let success = FileManagerUndo.shared.deleteFiles(at: lprojsToRemove, bundleName: bundleName)

    if !success {
        throw NSError(
            domain: "com.pearcleaner.prune",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Failed to remove translation files."]
        )
    }
}

// Remove translations that are not in use (AUTO mode - keeps user's macOS preferred languages)
/// - Parameters:
///   - appBundlePath: Path to .app bundle
///   - showAlert: Whether to show success alert (default: false for silent background operation)
func pruneLanguages(in appBundlePath: String, showAlert: Bool = false) async throws {
    // Use helper to get all languages with URLs and preferred status
    let allLanguages = await findAvailableLanguages(in: appBundlePath)
    guard !allLanguages.isEmpty else { return }

    // Filter to non-preferred languages (auto-prune keeps only preferred)
    var languagesToRemove = allLanguages.filter { !$0.isPreferred }

    // If no preferred languages found, keep English as fallback
    if allLanguages.allSatisfy({ !$0.isPreferred }) {
        // None are preferred - keep English if it exists, remove all others
        languagesToRemove = allLanguages.filter { language in
            !language.code.hasPrefix("en")
        }
    }

    // If we're removing everything, keep English as absolute fallback
    if languagesToRemove.count == allLanguages.count {
        if let english = allLanguages.first(where: { $0.code.hasPrefix("en") }) {
            languagesToRemove.removeAll { $0.code == english.code }
        }
    }

    // Delegate to manual prune (reuses same deletion logic)
    try await pruneLanguagesManual(languagesToRemove: languagesToRemove)

    // Show success alert if requested (for UI-triggered pruning)
    if showAlert {
        let removedCount = languagesToRemove.count
        let keptCount = allLanguages.count - removedCount
        await MainActor.run {
            showCustomAlert(
                title: "Translations Pruned",
                message: "Successfully removed \(removedCount) language\(removedCount == 1 ? "" : "s"). Kept \(keptCount) language\(keptCount == 1 ? "" : "s").",
                style: .informational
            )
        }
    }
}

// FinderExtension Sequoia Fix
func manageFinderPlugin(install: Bool) {
    let task = Process()
    task.launchPath = "/usr/bin/pluginkit"

    task.arguments = ["-e", "\(install ? "use" : "ignore")", "-i", "local.tools.PearReview.FinderOpen"]

    task.launch()
    task.waitUntilExit()
}

// Brew cleanup
//func getBrewCleanupCommand(for caskName: String) -> String {
//    let brewPath = isOSArm() ? "/opt/homebrew/bin/brew" : "/usr/local/bin/brew"
//    return "\(brewPath) uninstall --cask \(caskName) --zap --force && \(brewPath) cleanup && clear; echo '\nHomebrew cleanup was successful, you may close this window..\n'"
//}

// MARK: - Cask Lookup Cache

/// Metadata extracted from Homebrew cask JSON files
struct CaskMetadata {
    let caskName: String      // from "full_token" field in cask JSON
    let autoUpdates: Bool?    // from "auto_updates" field in cask JSON
}

private var caskLookupTable: [String: CaskMetadata]?  // appName → CaskMetadata
private let caskLookupQueue = DispatchQueue(label: "com.pearcleaner.cask.lookup", attributes: .concurrent)

/// Get full cask metadata including auto_updates flag
/// Returns CaskMetadata with cask name and auto_updates flag from Homebrew cask JSON
/// - Parameters:
///   - appName: The display name from kMDItemDisplayName (e.g., "Yandex Disk")
///   - appPath: Optional app path URL to extract actual filename if display name doesn't match
func getCaskInfo(for appName: String, appPath: URL? = nil, bundleId: String? = nil) -> CaskMetadata? {
    // First, try a read-only access
    let existingTable = caskLookupQueue.sync {
        return caskLookupTable
    }

    // If table doesn't exist, build it with a barrier write
    if existingTable == nil {
        caskLookupQueue.sync(flags: .barrier) {
            // Double-check inside the barrier to avoid duplicate work
            if caskLookupTable == nil {
                caskLookupTable = buildCaskLookupTable()
            }
        }
    }

    // Now safely read the result
    return caskLookupQueue.sync {
        // Try with display name first (from kMDItemDisplayName)
        if let result = caskLookupTable?[appName.lowercased()] {
            return result
        }

        // If not found, try with actual filename (handles localized names)
        // Example: Display name "Yandex Disk" won't match, but filename "Yandex.Disk.2" will
        if let appPath = appPath {
            let filename = appPath.lastPathComponent.replacingOccurrences(of: ".app", with: "").lowercased()
            if let result = caskLookupTable?[filename] {
                return result
            }
        }

        // Fallback: Try with bundle ID (for PKG-based casks like Google Drive)
        if let bundleId = bundleId, !bundleId.isEmpty {
            if let result = caskLookupTable?[bundleId.lowercased()] {
                return result
            }
        }

        return nil
    }
}

/// Invalidate cask lookup cache (call after installing/uninstalling casks)
/// Next call to getCaskInfo will rebuild the table with updated cask metadata
func invalidateCaskLookupCache() {
    caskLookupQueue.sync(flags: .barrier) {
        caskLookupTable = nil
    }
}

/// Get cask identifier (name) for an app
/// Legacy function for backward compatibility - returns only cask name
func getCaskIdentifier(for appName: String) -> String? {
    return getCaskInfo(for: appName)?.caskName
}

/// Build lookup table mapping app names to cask metadata
/// Uses glob pattern to find all cask JSON files and extracts full_token, artifacts, and auto_updates
private func buildCaskLookupTable() -> [String: CaskMetadata] {
    let caskroomPath = isOSArm() ? "/opt/homebrew/Caskroom/" : "/usr/local/Caskroom/"
    let fileManager = FileManager.default
    var appToCask: [String: CaskMetadata] = [:]
    // Enumerate receipts at most once, and only if a PKG-based cask needs them.
    lazy var receipts = Dictionary(uniqueKeysWithValues: PKGManager.getAllPackages().map { ($0.identifier, $0) })

    // Safety check
    guard fileManager.fileExists(atPath: caskroomPath) else {
        printOS("Caskroom not found at: \(caskroomPath)")
        return [:]
    }

    // Single glob pattern to find ALL cask JSON files at once
    // Pattern: /opt/homebrew/Caskroom/*/.metadata/*/*/Casks/*.json
    let globPattern = "\(caskroomPath)*/.metadata/*/*/Casks/*.json"

    var globResult = glob_t()
    defer { globfree(&globResult) }

    guard glob(globPattern, 0, nil, &globResult) == 0 else {
        printOS("Glob pattern failed: \(globPattern)")
        return [:]
    }

    // Process each found JSON file
    let pathCount = Int(globResult.gl_pathc)
    for i in 0..<pathCount {
        guard let cPath = globResult.gl_pathv[i],
              let jsonPath = String(validatingUTF8: cPath) else {
            continue
        }

        // Read and parse JSON
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: jsonPath)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            continue
        }

        // Extract cask ID from "full_token" field (authoritative cask identifier)
        guard let caskName = json["full_token"] as? String else {
            continue
        }

        // Extract auto_updates flag (for smart Sparkle filtering)
        let autoUpdates = json["auto_updates"] as? Bool

        // Extract app artifacts (array of dictionaries, each may have "app" key)
        guard let artifacts = json["artifacts"] as? [[String: Any]] else {
            continue
        }

        // Find "app" artifacts and build appName → CaskMetadata mapping
        var foundAppArtifact = false
        for artifact in artifacts {
            if let apps = artifact["app"] as? [Any] {
                foundAppArtifact = true
                for app in apps {
                    if let appStr = app as? String {
                        // Direct app name (e.g., "Telegram.app")
                        let realAppName = appStr
                            .replacingOccurrences(of: ".app", with: "")
                            .lowercased()
                        appToCask[realAppName] = CaskMetadata(
                            caskName: caskName,
                            autoUpdates: autoUpdates
                        )
                    } else if let appDict = app as? [String: Any],
                              let targetName = appDict["target"] as? String {
                        // Renamed app (e.g., {"target": "Telegram Desktop.app"})
                        let realAppName = targetName
                            .replacingOccurrences(of: ".app", with: "")
                            .lowercased()
                        appToCask[realAppName] = CaskMetadata(
                            caskName: caskName,
                            autoUpdates: autoUpdates
                        )
                    }
                }
            }
        }

        // Also match via "name" property (handles renamed apps, localized names, PKG-based casks)
        // Examples: Telegram Desktop (renamed), Yandex Disk (localized), Google Drive (PKG-based)
        if let names = json["name"] as? [String] {
            for name in names {
                let normalizedName = name.lowercased()
                appToCask[normalizedName] = CaskMetadata(
                    caskName: caskName,
                    autoUpdates: autoUpdates
                )
            }
        }

        // Additional fallback: Match via "uninstall" → "quit" bundle IDs
        // This helps match apps where the display name differs from cask name
        if !foundAppArtifact {
            for artifact in artifacts {
                if let uninstalls = artifact["uninstall"] as? [[String: Any]] {
                    for uninstall in uninstalls {
                        // Extract bundle IDs from "quit" directive
                        if let quitBundleIds = uninstall["quit"] as? [String] {
                            for bundleId in quitBundleIds {
                                // Store bundle ID → cask mapping for later matching
                                let normalizedBundleId = bundleId.lowercased()
                                appToCask[normalizedBundleId] = CaskMetadata(
                                    caskName: caskName,
                                    autoUpdates: autoUpdates
                                )
                            }
                        }

                        // PKG-based casks: Extract app bundles from package receipts
                        if let pkgutilID = uninstall["pkgutil"] as? String {
                            if let receipt = receipts[pkgutilID] {
                                // Get package info to determine install location
                                guard let packageInfo = PKGManager.getPackageInfo(from: receipt) else {
                                    continue
                                }

                                // Get all files installed by this package
                                let installedFiles = PKGManager.getPackageFiles(
                                    receipt: receipt,
                                    installLocation: packageInfo.installLocation
                                )

                                // Extract .app bundles from Applications directory
                                let appBundles = installedFiles.filter { path in
                                    path.contains("/Applications/") && path.hasSuffix(".app/Contents")
                                }.compactMap { path -> String? in
                                    // Extract app name from path like "/Applications/VeraCrypt.app/Contents"
                                    let components = path.components(separatedBy: "/")
                                    if let appIndex = components.firstIndex(where: { $0.hasSuffix(".app") }) {
                                        return components[appIndex]
                                            .replacingOccurrences(of: ".app", with: "")
                                            .lowercased()
                                    }
                                    return nil
                                }

                                // Add each discovered app to lookup table
                                for appName in Set(appBundles) {  // Use Set to avoid duplicates
                                    appToCask[appName] = CaskMetadata(
                                        caskName: caskName,
                                        autoUpdates: autoUpdates
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Fallback for tap casks without .json files (only .rb files)
    // Use directory name as cask identifier
    let allCaskDirs = (try? fileManager.contentsOfDirectory(atPath: caskroomPath)) ?? []

    for caskDirName in allCaskDirs where !caskDirName.hasPrefix(".") {
        let receiptPath = "\(caskroomPath)\(caskDirName)/.metadata/INSTALL_RECEIPT.json"

        guard let data = try? Data(contentsOf: URL(fileURLWithPath: receiptPath)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let artifacts = json["uninstall_artifacts"] as? [[String: Any]] else {
            continue
        }

        // Extract auto_updates flag
        let autoUpdates = json["auto_updates"] as? Bool

        // Extract app names from uninstall_artifacts
        for artifact in artifacts {
            if let apps = artifact["app"] as? [String] {
                for appStr in apps {
                    let realAppName = appStr
                        .replacingOccurrences(of: ".app", with: "")
                        .lowercased()

                    // Only add if not already in lookup table (JSON takes precedence)
                    if appToCask[realAppName] == nil {
                        // Use directory name as cask identifier
                        appToCask[realAppName] = CaskMetadata(
                            caskName: caskDirName,  // e.g., "battery-toolkit"
                            autoUpdates: autoUpdates
                        )
                    }
                }
            }
        }
    }

    return appToCask
}

//func getCaskIdentifier(for appName: String) -> String? {
//    let caskroomPath = isOSArm() ? "/opt/homebrew/Caskroom/" : "/usr/local/Caskroom/"
//    let fileManager = FileManager.default
//    let lowercasedAppName = appName.lowercased()
//
//    do {
//        // Get all cask directories from Caskroom, ignoring hidden files
//        let casks = try fileManager.contentsOfDirectory(atPath: caskroomPath).filter {
//            !$0.hasPrefix(".")
//        }
//
//        for cask in casks {
//            // Construct the path to the cask directory
//            let caskSubPath = caskroomPath + cask
//
//            // Get all version directories for this cask, ignoring hidden files
//            let versions = try fileManager.contentsOfDirectory(atPath: caskSubPath).filter {
//                !$0.hasPrefix(".")
//            }
//
//            // Only check the first valid version directory to improve efficiency
//            if let latestVersion = versions.first {
//                let appDirectory = "\(caskSubPath)/\(latestVersion)/"
//
//                // List all files in the version directory and check for .app file
//                //                let appsInDir = try fileManager.contentsOfDirectory(atPath: appDirectory).filter { !$0.hasPrefix(".") }
//                let appsInDir = try fileManager.contentsOfDirectory(atPath: appDirectory).filter {
//                    !$0.hasPrefix(".") && $0.hasSuffix(".app")
//                    && !$0.lowercased().contains("uninstall")
//                }
//                if let appFile = appsInDir.first(where: { $0.hasSuffix(".app") }) {
//                    let realAppName = appFile.replacingOccurrences(of: ".app", with: "")
//                        .lowercased()
//                    // Compare the lowercased app names for case-insensitive match
//                    if realAppName == lowercasedAppName {
//                        return realAppName.replacingOccurrences(of: " ", with: "-").lowercased()
//                    }
//                }
//            }
//        }
//    } catch let error as NSError {
//        if !(error.domain == NSCocoaErrorDomain && error.code == 260) {
//            printOS("Cask Identifier: \(error)")
//        }
//    }
//
//    // If no match is found, return nil
//    return nil
//}

// Print list of files locally
func saveURLsToFile(appState: AppState, copy: Bool = false) {
    let urls = Set(appState.selectedItems)

    if copy {
        let homeDirectory = FileManager.default.homeDirectoryForCurrentUser.path
        var fileContent = ""
        let sortedUrls = urls.sorted { $0.path < $1.path }

        for url in sortedUrls {
            let pathWithTilde = url.path.replacingOccurrences(of: homeDirectory, with: "~")
            fileContent += "\(pathWithTilde)\n"
        }
        copyToClipboard(fileContent)
    } else {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Folder"

        if panel.runModal() == .OK, let selectedFolder = panel.url {
            let filePath = selectedFolder.appendingPathComponent(
                "Export-\(appState.appInfo.appName)(v\(appState.appInfo.appVersion)).txt")
            let homeDirectory = FileManager.default.homeDirectoryForCurrentUser.path
            var fileContent = ""
            let sortedUrls = urls.sorted { $0.path < $1.path }

            for url in sortedUrls {
                let pathWithTilde = url.path.replacingOccurrences(of: homeDirectory, with: "~")
                fileContent += "\(pathWithTilde)\n"
            }

            do {
                try fileContent.write(to: filePath, atomically: true, encoding: .utf8)
                printOS("File saved successfully at \(filePath.path)")
                // Open Finder and select the file
                NSWorkspace.shared.selectFile(
                    filePath.path,
                    inFileViewerRootedAtPath: filePath.deletingLastPathComponent().path)
            } catch {
                printOS("Error saving file: \(error)")
            }

        } else {
            printOS("Folder selection was canceled.")
        }
    }

}

/// Export debug information to a file with conditional content based on app context
func exportDebugInfo(appState: AppState) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Select Folder"

    if panel.runModal() == .OK, let selectedFolder = panel.url {
        // Determine filename based on context
        let filename: String
        if appState.currentView == .files && !appState.appInfo.bundleIdentifier.isEmpty {
            // App-specific debug
            filename = "Debug-\(appState.appInfo.appName)(v\(appState.appInfo.appVersion)).txt"
        } else {
            // System-only debug
            let dateFormatter = DateFormatter()
            dateFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let timestamp = dateFormatter.string(from: Date())
            filename = "PearcleanerDiagnostics-\(timestamp).txt"
        }

        let filePath = selectedFolder.appendingPathComponent(filename)

        // Generate debug content based on context
        let debugContent: String
        if appState.currentView == .files && !appState.appInfo.bundleIdentifier.isEmpty {
            // Full debug: AppInfo + System
            debugContent = appState.appInfo.getDebugString() + "\n" + getSystemDebugString()
        } else {
            // System-only debug
            debugContent = getSystemDebugString()
        }

        do {
            try debugContent.write(to: filePath, atomically: true, encoding: .utf8)
            printOS("Debug info saved successfully at \(filePath.path)")
            // Open Finder and select the file
            NSWorkspace.shared.selectFile(
                filePath.path,
                inFileViewerRootedAtPath: filePath.deletingLastPathComponent().path)
        } catch {
            printOS("Error saving debug info: \(error)")
        }
    } else {
        printOS("Folder selection was canceled.")
    }
}

func exportUpdaterDebugInfo() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = "Select Folder"

    if panel.runModal() == .OK, let selectedFolder = panel.url {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = dateFormatter.string(from: Date())
        let filename = "UpdaterDebugLog-\(timestamp).txt"
        let filePath = selectedFolder.appendingPathComponent(filename)

        let systemInfo = getSystemDebugString()
        let updaterLogs = UpdaterDebugLogger.shared.generateDebugReport()
        let debugContent = systemInfo + "\n\n" + updaterLogs

        do {
            try debugContent.write(to: filePath, atomically: true, encoding: .utf8)
            printOS("Updater debug log saved successfully at \(filePath.path)")
            // Open Finder and select the file
            NSWorkspace.shared.selectFile(
                filePath.path,
                inFileViewerRootedAtPath: filePath.deletingLastPathComponent().path)
            // Clear logs after successful export
            UpdaterDebugLogger.shared.clearLogs()
        } catch {
            printOS("Error saving updater debug log: \(error)")
        }
    } else {
        printOS("Folder selection was canceled.")
    }
}


// Remove app from cache
func removeApp(appState: AppState, withPath path: URL) async {
    @AppStorage("settings.general.brew") var brew: Bool = false
    await MainActor.run {

        // Remove from sortedApps if found
        if let index = appState.sortedApps.firstIndex(where: { $0.path == path }) {
            appState.sortedApps.remove(at: index)
        }
    }
}

// --- Remove bundle(s) from menubar items by patching the inner binary blob only ---
//func removeBundles(_ bundleIDs: [String]) throws {
//    let plistPath = NSHomeDirectory() + "/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist"
//    let plistURL = URL(fileURLWithPath: plistPath)
//
//    // Load outer plist and inner blob
//    let outerData = try Data(contentsOf: plistURL)
//    var outerFormat: PropertyListSerialization.PropertyListFormat = .binary
//    guard var outerPlist = try PropertyListSerialization.propertyList(from: outerData,
//                                                                      options: .mutableContainersAndLeaves,
//                                                                      format: &outerFormat) as? [String: Any],
//          let trackedBlob = outerPlist["trackedApplications"] as? Data else {
//        throw NSError(domain: "PlistError", code: 1,
//                      userInfo: [NSLocalizedDescriptionKey: "Invalid plist structure"])
//    }
//
//    // Decode trackedApplications
//    var innerFormat: PropertyListSerialization.PropertyListFormat = .binary
//    guard var innerList = try PropertyListSerialization.propertyList(from: trackedBlob,
//                                                                     options: .mutableContainersAndLeaves,
//                                                                     format: &innerFormat) as? [[String: Any]] else {
//        throw NSError(domain: "PlistError", code: 2,
//                      userInfo: [NSLocalizedDescriptionKey: "Invalid inner plist structure"])
//    }
//
//    // Remove any entries with a matching bundle at any level
//    innerList.removeAll { entry in
//        // Top-level bundle
//        if let bundle = (entry["bundle"] as? [String: Any])?["_0"] as? String {
//            if bundleIDs.contains(where: { bundle.caseInsensitiveCompare($0) == .orderedSame }) {
//                return true
//            }
//        }
//        // Nested bundle under location -> menuItemLocations
//        if let location = entry["location"] as? [String: Any],
//           let menuItems = location["menuItemLocations"] as? [[String: Any]] {
//            for menuItem in menuItems {
//                if let bundle = (menuItem["bundle"] as? [String: Any])?["_0"] as? String {
//                    if bundleIDs.contains(where: { bundle.caseInsensitiveCompare($0) == .orderedSame }) {
//                        return true
//                    }
//                }
//            }
//        }
//        return false
//    }
//
//    // Re-encode and save
//    let newTrackedBlob = try PropertyListSerialization.data(fromPropertyList: innerList,
//                                                            format: .binary,
//                                                            options: 0)
//    outerPlist["trackedApplications"] = newTrackedBlob
//    let newOuterData = try PropertyListSerialization.data(fromPropertyList: outerPlist,
//                                                          format: .binary,
//                                                          options: 0)
//    try newOuterData.write(to: plistURL, options: .atomic)
//}

// The running copy has no general file selection. Never borrow selectedItems
// from a different review or start a broad name-based scan on confirmation.
@MainActor
func reviewOwnBundle(appState: AppState) {
    guard !appState.isMovingToTrash, !appState.isArchiving, !UndoHistoryManager.shared.isRestoring else { return }
    let status = SMAppService.agent(plistName: "local.tools.PearReviewSentinel.plist").status
    guard status != .enabled, status != .requiresApproval else {
        showCustomAlert(title: String(localized: "Background monitoring is active"),
                        message: String(localized: "Turn off Sentinel in Settings before removing this copy."),
                        style: .warning)
        return
    }
    func failure() {
        showCustomAlert(title: String(localized: "Removal Failed"),
                        message: String(localized: "Verify the application in Finder and check its permissions."),
                        style: .warning)
    }
    guard let review = OwnBundleReview(Bundle.main.bundleURL) else { failure(); return }

    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = String(localized: "Move this copy of Pear Review to the Trash?")
    alert.informativeText = String(localized: "Preferences and undo history will be kept.") + "\n\n" + review.url.path
    alert.addButton(withTitle: String(localized: "Cancel"))
    alert.addButton(withTitle: String(localized: "Move to Trash")).hasDestructiveAction = true
    guard alert.runModal() == .alertSecondButtonReturn,
          !appState.isMovingToTrash, !appState.isArchiving, !UndoHistoryManager.shared.isRestoring else { return }
    appState.isMovingToTrash = true
    Task { @MainActor in
        let moved = await FileManagerUndo.shared.moveReviewedFiles(
            [review.url], reviewed: review.targets, appName: "Pear Review",
            stillReviewing: { review.isCurrent && appState.isMovingToTrash })
        appState.isMovingToTrash = false
        guard moved == [review.url] else { failure(); return }
        NSApp.terminate(nil)
    }
}

// --- Load Plist file with SMAppService ---
func launchctl(load: Bool, completion: @escaping () -> Void = {}) {
    let service = SMAppService.agent(plistName: "local.tools.PearReviewSentinel.plist")

    if load {
        do {
            try service.register()
        } catch let error as NSError {
            printOS("Error registering PearcleanerSentinel: \(error)")
        }
    } else {
        do {
            try service.unregister()
        } catch let error as NSError {
            printOS("Error unregistering PearcleanerSentinel: \(error)")
        }
    }

    completion()
}

// MARK: - Private selection archive
@MainActor
func createTarArchive(appState: AppState) {
    guard !appState.isArchiving, !appState.isMovingToTrash, !appState.selectedItems.isEmpty else { return }
    let selected = appState.selectedItems
    let reviewed = appState.appInfo.reviewedFiles
    let generation = appState.fileReviewID
    let panel = NSSavePanel()
    panel.canCreateDirectories = true
    panel.showsTagField = false
    panel.nameFieldStringValue = ReviewArchive.name(for: appState.appInfo.appName)
    if let tar = UTType(filenameExtension: "tar") { panel.allowedContentTypes = [tar] }
    panel.message = String(localized: "The archive includes the selected files, their contents and paths.")
    guard panel.runModal() == .OK, let output = panel.url else { return }
    guard appState.fileReviewID == generation, appState.selectedItems == selected,
          !appState.isMovingToTrash, !appState.isArchiving else { return }
    appState.isArchiving = true
    Task { @MainActor in
        defer { appState.isArchiving = false }
        do {
            try await ReviewArchive.save(selected, reviewed: reviewed, to: output)
            NSWorkspace.shared.activateFileViewerSelecting([output])
        } catch {
            let message: String
            switch error {
            case ReviewArchive.Failure.unsafeSelection:
                message = String(localized: "Select files in your home folder, Applications or Library.")
            case ReviewArchive.Failure.destinationInsideSelection:
                message = String(localized: "Choose a location outside the selected folders.")
            case ReviewArchive.Failure.changed:
                message = String(localized: "The selection or destination changed. Review the files again.")
            default:
                message = String(localized: "Check file access and available disk space.")
            }
            showCustomAlert(title: String(localized: "Could not save archive"), message: message, style: .warning)
        }
    }
}
