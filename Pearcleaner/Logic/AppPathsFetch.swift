// Modified for the personal Pear Review build on 2026-11-17 and 2026-11-26.
//
//  AppPathsFetch.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 2/6/25.
//

import Foundation
import AppKit
import SwiftUI
import AlinFoundation

class AppPathFinder {
    private let appInfo: AppInfo
    private let targetBundle: URL
    private let appRoots: [String]
    private let exclusions: [String]
    private let linkedPaths: [URL]
    private let temporary: [String]
    private let collectionAccessQueue = DispatchQueue(label: "local.tools.PearReview.appPathFinder.collectionAccess")
    private let searchTextContent = UserDefaults.standard.bool(forKey: "settings.general.searchTextContent")
    private let spotlightQueue = DispatchQueue(label: "local.tools.PearReview.spotlight", qos: .userInitiated)
    private var spotlightPaths: [URL: AppFileMatch] = [:]
    private var spotlightIssue: FileScanIssue?
    let effectiveSensitivityLevel: SearchSensitivityLevel
    private let appState: AppState?
    private let undo: Bool
    private let completion: (() -> Void)?
    private let request = Progress(totalUnitCount: -1)
    private let listingCache: ScanDirectory.Cache?
    private let previewQueue = DispatchQueue(label: "local.tools.PearReview.preview", qos: .userInitiated)
    private var previewScheduled = false
    private let start = DispatchTime.now()
    private var loggedPreview = false
    private(set) var scanIssues: [FileScanIssue] = []
    private(set) var reviewReasons: [URL: AppFileMatch] = [:]
    private(set) var reviewOwner: AppReviewOwner?
    private(set) var reviewedCLI: [URL: FileReviewIdentity] = [:]
    private var candidates: [URL: AppFileMatch] = [:]

    init(appInfo: AppInfo, locations: Locations, appState: AppState? = nil, undo: Bool = false,
         sensitivityOverride: SearchSensitivityLevel? = nil, completion: (() -> Void)? = nil) {
        self.appInfo = appInfo
        self.targetBundle = appInfo.targetBundle
        let settings = FolderSettingsManager.shared
        self.appRoots = settings.folderPaths
        self.exclusions = settings.fileFolderPathsApps
        self.temporary = [locations.cacheDir, locations.tempDir]
        self.linkedPaths = ZombieFileStorage.shared.getAssociatedFiles(for: appInfo.path)
        self.appState = appState
        self.listingCache = appState == nil ? nil : ScanDirectory.Cache()
        self.undo = undo
        let defaultLevel = UserDefaults.standard.integer(forKey: "settings.general.searchSensitivity")
        self.effectiveSensitivityLevel = sensitivityOverride ?? SearchSensitivityLevel(rawValue: defaultLevel) ?? .strict
        self.completion = completion
    }

    private func prepare() -> AppFileMatchPolicy? {
        guard !request.isCancelled else { return nil }
        let index = InstalledAppIndex.discover(in: appRoots, cancellation: request, includeSigning: false)
        scanIssues = index.issues
        if temporary.contains("") {
            scanIssues.append(FileScanIssue(path: String(localized: "Cache and temporary folders"), kind: .other,
                                            reason: String(localized: "macOS could not locate a user folder.")))
        }
        guard !request.isCancelled else { return nil }
        let depth: AppFileMatchPolicy.Depth
        switch effectiveSensitivityLevel {
        case .strict: depth = .strict
        case .enhanced: depth = .enhanced
        case .deep: depth = .deep
        }

        let app = appInfo.path
        let info: [String: Any]
        do {
            info = try ScanPath.propertyList(app.appendingPathComponent("Contents/Info.plist", isDirectory: false))
                ?? ScanPath.propertyList(app.appendingPathComponent("Info.plist", isDirectory: false)) ?? [:]
        } catch {
            scanIssues.append(FileScanIssue(path: app.path, kind: .other, reason: error.localizedDescription))
            return nil
        }
        let gameID = appInfo.steam ? getSteamGameId(from: app) : nil
        guard app.pathExtension.lowercased() == "app",
              let owner = AppReviewOwner(app: app, identifier: appInfo.bundleIdentifier, index: index, shortcut: gameID != nil),
              gameID != nil || ((info["CFBundleIdentifier"] as? String)?.lowercased() == appInfo.bundleIdentifier.lowercased()
                                && !appInfo.bundleIdentifier.pearFormat().isEmpty) else {
            scanIssues.append(FileScanIssue(path: app.path, kind: .other,
                                            reason: String(localized: "The item changed or became unavailable during the scan.")))
            return nil
        }
        reviewOwner = owner
        let aliases = [appInfo.appName] + ["CFBundleName", "CFBundleDisplayName"].compactMap { info[$0] as? String }
        var components = Set<String>()
        if depth != .strict, index.issues.isEmpty, gameID == nil, !appInfo.webApp {
            let scan = InstalledComponentIndex.declared(in: app, cancellation: request)
            guard !request.isCancelled else { return nil }
            scanIssues.append(contentsOf: scan.issues)
            components = scan.identifiers
        }
        let policy = AppFileMatchPolicy(identifier: appInfo.bundleIdentifier, target: targetBundle, names: aliases,
                                        declared: appInfo.entitlements ?? [], components: components,
                                        team: appInfo.teamIdentifier, depth: depth, gameID: gameID,
                                        temporary: temporary,
                                        exclusions: exclusions, index: index)
        recordCandidate(targetBundle, confidence: .owned, policy: policy)
        for url in linkedPaths {
            guard !request.isCancelled, let type = ScanPath.physicalType(url) else { continue }
            let item = URL(fileURLWithPath: url.path, isDirectory: type == S_IFDIR)
            recordCandidate(item, confidence: .linked, policy: policy)
        }
        return policy
    }

    private func collectLocations(_ policy: AppFileMatchPolicy, privacyIdleTimeout: TimeInterval? = nil) {
        let containers = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers", isDirectory: true)
        let issues = FileScanSession.collect(paths: policy.roots, cancellation: request,
                                             privacyIdleTimeout: privacyIdleTimeout) { location, session in
            let directory = URL(fileURLWithPath: location, isDirectory: true)
            let checkMetadata = location == ScanPath.key(containers.path)
            let matchEntry = policy.matcher(in: directory)
            ScanDirectory.read(directory, session: session, cache: self.listingCache) { entry in
                guard session.isActive else { return }
                if checkMetadata && entry.isDirectory && UUID(uuidString: entry.name) != nil {
                    let url = directory.appendingPathComponent(entry.name, isDirectory: true)
                    let metadata = url.appendingPathComponent(".com.apple.containermanagerd.metadata.plist", isDirectory: false)
                    session.enqueue(path: metadata.path, privacySensitive: true) { read in
                        guard read.isActive else { return }
                        do {
                            guard let owner = try ScanPath.containerOwner(at: metadata, isActive: { read.isActive }),
                                  let match = policy.verifiedContainer(owner) else { return }
                            self.recordCandidate(url, confidence: match, policy: policy, session: read)
                        } catch {
                            read.recordFailure(path: metadata.path, error: error)
                        }
                    }
                } else if let match = matchEntry(entry) {
                    let url = directory.appendingPathComponent(entry.name, isDirectory: entry.isDirectory)
                    self.recordCandidate(url, confidence: match, policy: policy, session: session)
                }
            }
        }
        scanIssues.append(contentsOf: issues)
    }

    private func getSteamGameId(from app: URL) -> String? {
        let file = app.appendingPathComponent("Contents/MacOS/run.sh", isDirectory: false)
        guard ScanPath.physicalType(file) == S_IFREG,
              let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1024 * 1024,
              let content = try? String(contentsOf: file, encoding: .utf8),
              let prefix = content.range(of: "steam://run/") else { return nil }
        let digits = content[prefix.upperBound...].prefix(while: { $0.isASCII && $0.isNumber })
        return digits.isEmpty ? nil : String(digits)
    }

    private func startSpotlight(_ policy: AppFileMatchPolicy) {
        // Both name-based modes already visit every supported directory.
        // Only Deep uses metadata to supplement the direct log matches.
        guard effectiveSensitivityLevel == .deep, !appInfo.webApp,
              !appInfo.bundleIdentifier.isEmpty, !appInfo.appName.isEmpty else { return }
        spotlightQueue.async {
            guard !self.request.isCancelled else { return }
            self.spotlightPaths = self.spotlightSupplementalPaths(policy)
        }
    }

    private func spotlightSupplementalPaths(_ policy: AppFileMatchPolicy) -> [URL: AppFileMatch] {
        var results: [URL: AppFileMatch] = [:]
        let query = NSMetadataQuery()
        let terms = [appInfo.appName, appInfo.bundleIdentifier].filter { $0.count >= 3 }
        guard !terms.isEmpty else { return [:] }
        var predicates = terms.flatMap { term in
            [NSPredicate(format: "kMDItemCreator ==[cd] %@", term),
             NSPredicate(format: "kMDItemEncodingApplications ==[cd] %@", term)]
        }
        let id = appInfo.bundleIdentifier
        if id.contains("."), id.count > 5 {
            predicates.append(NSPredicate(format: "kMDItemComment CONTAINS[cd] %@", id))
            if searchTextContent {
                predicates.append(NSPredicate(format: "kMDItemTextContent CONTAINS[cd] %@", id))
            }
        }
        query.predicate = NSCompoundPredicate(orPredicateWithSubpredicates: predicates)
        let home = FileManager.default.homeDirectoryForCurrentUser
        query.searchScopes = [home.appendingPathComponent("Library/Logs", isDirectory: true)]
        guard !request.isCancelled else { return [:] }
        let deadline = DispatchTime.now() + 5
        let gather = SpotlightGather(query)
        defer { gather.stop() }
        switch gather.wait(deadline: deadline, cancellation: request) {
        case .ready: break
        case .cancelled: return [:]
        case .unavailable:
            spotlightIssue = FileScanIssue(path: "Spotlight", kind: .other,
                                           reason: String(localized: "Spotlight couldn’t start the search."))
            return [:]
        case .timedOut:
            spotlightIssue = FileScanIssue(path: "Spotlight", kind: .other,
                                           reason: String(localized: "Spotlight didn’t finish the search."))
            return [:]
        }
        for position in 0..<query.resultCount {
            guard !request.isCancelled else { return [:] }
            guard DispatchTime.now() < deadline else {
                spotlightIssue = FileScanIssue(path: "Spotlight", kind: .other,
                                               reason: String(localized: "Spotlight didn’t finish the search."))
                break
            }
            guard let item = query.result(at: position) as? NSMetadataItem,
                  let path = item.value(forAttribute: kMDItemPath as String) as? String,
                  policy.roots.contains(ScanPath.key((path as NSString).deletingLastPathComponent)) else { continue }
            let url = URL(fileURLWithPath: path)
            guard let match = policy.match(url, directory: url.hasDirectoryPath, metadata: true),
                  accepts(url, policy: policy) else { continue }
            guard results.count < 500 else {
                spotlightIssue = FileScanIssue(path: "Spotlight", kind: .other,
                                               reason: String(localized: "Only the first 500 Spotlight matches were included."))
                break
            }
            results[url] = match
        }
        return results
    }

    private func accepts(_ url: URL, policy: AppFileMatchPolicy) -> Bool {
        guard !request.isCancelled, policy.eligible(url), let type = ScanPath.physicalType(url) else { return false }
        if ScanPath.key(url.path) == ScanPath.key(targetBundle.path) { return type == S_IFDIR }
        guard !AppDataDirectoryMatcher.isUserProject(url) else { return false }
        return type != S_IFDIR || ScanPath.isStorageDirectory(url)
    }

    private func recordCandidate(_ url: URL, confidence: AppFileMatch, policy: AppFileMatchPolicy,
                                 session: FileScanSession? = nil) {
        guard session?.isActive != false, accepts(url, policy: policy) else { return }
        collectionAccessQueue.sync {
            guard !request.isCancelled, session?.isActive != false, candidates[url] == nil else { return }
            candidates[url] = confidence
            if appState != nil && !previewScheduled {
                previewScheduled = true
                collectionAccessQueue.asyncAfter(deadline: .now() + .milliseconds(80)) {
                    self.previewScheduled = false
                    guard !self.request.isCancelled else { return }
                    let snapshot = Array(self.candidates.keys)
                    self.previewQueue.async {
                        self.publishPreview(ScanPath.uniqueRoots(snapshot, target: self.targetBundle), stage: .directories)
                    }
                }
            }
        }
    }

    private func finalPaths() -> [URL] {
        var found = collectionAccessQueue.sync { candidates }
        if appState != nil && effectiveSensitivityLevel == .deep && !appInfo.webApp {
            publishPreview(ScanPath.uniqueRoots(Array(found.keys), target: targetBundle), stage: .spotlight)
        }
        let (supplement, issue) = spotlightQueue.sync { (spotlightPaths, spotlightIssue) }
        if let issue { scanIssues.append(issue) }
        guard !request.isCancelled else { return [] }
        found.merge(supplement) { current, _ in current }
        let selected = ScanPath.uniqueRoots(Array(found.keys), target: targetBundle)
        for path in selected {
            if let match = found[path], match != .owned { reviewReasons[path] = match }
        }
        return selected
    }

    private func publishPreview(_ paths: [URL], stage: FileScanPreview.Stage) {
        DispatchQueue.main.async {
            guard let state = self.appState, state.fileScan?.request === self.request,
                  !self.request.isCancelled else { return }
            state.fileScan?.update(for: self.request, stage: stage, paths: paths)
            if !self.loggedPreview && paths.contains(where: { $0.path != self.targetBundle.path }) {
                self.loggedPreview = true
                GlobalConsoleManager.shared.appendOutput("First related files: \(self.elapsedMilliseconds) ms\n", source: CurrentPage.applications.title)
            }
        }
    }

    private var elapsedMilliseconds: UInt64 {
        (DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
    }

    private struct FileDetails {
        let identity: FileReviewIdentity
        let size: Int64?
        let icon: NSImage?
        let name: String
    }

    // Keep the display name, size and identity together. A missing or replaced
    // entry cannot participate in a review, even if a cached name matched.
    private func fileDetails(for path: URL, bundleRead: BundleSizeRead?, stop: Progress) -> FileDetails? {
        guard !request.isCancelled, !stop.isCancelled else { return nil }
        let identity: FileReviewIdentity?
        let bytes: Int64?
        if let bundleRead {
            identity = bundleRead.identity
            bytes = bundleRead.result()
        } else {
            guard let current = FileReviewIdentity(path) else { return nil }
            identity = current
            bytes = FileTreeSize.measure(path, cancellation: stop)
        }
        guard !request.isCancelled, !stop.isCancelled, let identity, FileReviewIdentity(path) == identity else { return nil }
        let icon: NSImage? = path.path == targetBundle.path ? appInfo.appIcon : nil
        return FileDetails(identity: identity, size: bytes, icon: icon ?? getSmartIcon(for: path),
                           name: showLocalized(url: path))
    }

    private func handlePostProcessing(sortedCollection: [URL], bundleRead: BundleSizeRead?,
                                      privacyIdleTimeout: TimeInterval? = nil) {
        guard !request.isCancelled else { return }
        publishPreview(sortedCollection, stage: .sizes)
        let bundle = sortedCollection.first { $0.path == targetBundle.path }
        let measured = FileDetailScan.read(sortedCollection, cancellation: request,
                                           privacyIdleTimeout: privacyIdleTimeout) { path, stop in
            self.fileDetails(for: path, bundleRead: path == bundle ? bundleRead : nil, stop: stop)
        }
        let details = measured.values
        scanIssues.append(contentsOf: measured.issues)
        guard !request.isCancelled else { return }

        var resolved = appInfo
        resolved.arch = checkAppBundleArchitecture(at: appInfo.path.path)
        resolved.fileSize = details.mapValues { $0.size ?? 0 }
        resolved.fileIcon = details.mapValues(\.icon)
        resolved.fileDisplayNames = details.mapValues(\.name)
        resolved.reviewedFiles = details.mapValues(\.identity)
        resolved.reviewReasons = reviewReasons.filter { details[$0.key] != nil }
        for (url, detail) in details where detail.identity.locked {
            resolved.reviewReasons[url] = .locked
        }
        resolved.reviewExclusions = exclusions
        resolved.reviewAppRoots = appRoots
        resolved.reviewSensitivity = effectiveSensitivityLevel
        resolved.reviewOwner = reviewOwner
        resolved.unknownSizes = Set(details.compactMap { $0.value.size == nil ? $0.key : nil })
        if let bundle, let size = details[bundle]?.size { resolved.bundleSize = size }

        let reported = Set(scanIssues.map(\.path))
        for path in sortedCollection where (details[path] == nil || resolved.unknownSizes.contains(path)) && !reported.contains(path.path) {
            let issue = FileScanIssue.detail(path: path.path, changed: details[path] == nil)
            if !scanIssues.contains(where: { $0.id == issue.id }) { scanIssues.append(issue) }
        }
        let selectable = details.keys.filter(FileReviewSelection.canSelect)

        DispatchQueue.main.async { [resolved] in
            guard let state = self.appState, state.fileScan?.request === self.request,
                  !self.request.isCancelled else { return }
            state.fileReviewID = UUID()
            state.trashError = false
            state.appInfo = resolved
            if !self.undo {
                state.selectedItems = self.scanIssues.isEmpty ? Set(selectable).subtracting(resolved.reviewReasons.keys) : []
            }
            var reported = Set<String>()
            state.fileScanIssues = self.scanIssues.filter { reported.insert($0.id).inserted }
            state.fileScan = nil

            let sizeString = resolved.displaySize(of: resolved.fileSize.keys)
            GlobalConsoleManager.shared.appendOutput("✓ Found \(selectable.count) items (\(sizeString)) in \(self.elapsedMilliseconds) ms\n", source: CurrentPage.applications.title)
            self.completion?()
        }
    }

    // Public method for GUI
    func findPaths(waitForSlowLocations: Bool = true) {
        appState?.fileScan?.request.cancel()
        appState?.fileScan = FileScanPreview(request: request)
        appState?.fileScanIssues = []
        DispatchQueue.global(qos: .userInitiated).async {
            guard !self.request.isCancelled else { return }
            guard let policy = self.prepare() else {
                self.handlePostProcessing(sortedCollection: [], bundleRead: nil)
                return
            }
            self.startSpotlight(policy)
            let bundleStop = Progress(totalUnitCount: -1)
            defer { bundleStop.cancel() }
            let bundleRead = self.collectionAccessQueue.sync { self.candidates[self.targetBundle] != nil }
                ? BundleSizeRead(url: self.targetBundle, cancellation: bundleStop) : nil
            let quickReview = !waitForSlowLocations && self.effectiveSensitivityLevel == .strict
            self.collectLocations(policy, privacyIdleTimeout: quickReview ? 1 : nil)
            guard !self.request.isCancelled else { return }
            let directoryMS = self.elapsedMilliseconds
            let paths = self.finalPaths()
            let searchMS = self.elapsedMilliseconds
            DispatchQueue.main.async {
                guard self.appState?.fileScan?.request === self.request else { return }
                GlobalConsoleManager.shared.appendOutput("Directory scan: \(directoryMS) ms, \(self.listingCache?.hitCount ?? 0) reused listings. Additional matches: \(searchMS - directoryMS) ms\n", source: CurrentPage.applications.title)
            }
            guard !self.request.isCancelled else { return }
            self.handlePostProcessing(sortedCollection: paths, bundleRead: bundleRead, privacyIdleTimeout: quickReview ? 2 : nil)
        }
    }

    func findPathsCLI() -> Set<URL> {
        guard let policy = prepare() else { return [] }
        startSpotlight(policy)
        collectLocations(policy)
        let paths = finalPaths()
        for url in paths {
            guard let identity = FileReviewIdentity(url) else {
                scanIssues.append(FileScanIssue(path: url.path, kind: .other,
                                                reason: String(localized: "The item changed or became unavailable during the scan.")))
                continue
            }
            reviewedCLI[url] = identity
            if identity.locked { reviewReasons[url] = .locked }
        }
        return Set(paths)
    }

    private func getSmartIcon(for path: URL) -> NSImage? {
        // For wrapped apps, check if this is the container path
        if self.appInfo.wrapped {
            // Get container path from inner app path
            let containerPath = self.appInfo.path
                .deletingLastPathComponent()  // Remove ActualApp.app
                .deletingLastPathComponent()  // Remove Wrapper -> get Container.app

            // If the current path matches the container, use the app's icon
            if path.absoluteString == containerPath.absoluteString {
                return self.appInfo.appIcon
            }
        }

        // Regular logic for all other files
        if path.pathExtension == "app" {
            let contentsPath = path.appendingPathComponent("Contents")
            var isDirectory: ObjCBool = false

            if FileManager.default.fileExists(atPath: contentsPath.path, isDirectory: &isDirectory) && isDirectory.boolValue {
                // It's a real app bundle, get the app icon
                return getIconForFileOrFolderNS(atPath: path)
            } else {
                // It's just a folder that ends with .app, get the folder icon
                return NSWorkspace.shared.icon(for: .folder)
            }
        } else {
            // For all other files/folders, use the standard function
            return getIconForFileOrFolderNS(atPath: path)
        }
    }
}
