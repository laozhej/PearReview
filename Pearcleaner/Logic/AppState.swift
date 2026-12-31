// Modified for the personal Pear Review build on 2026-12-30.
// Modified for the personal Pear Review build: macOS 27 compatibility.
// Revised volume discovery and reporting on 2026-12-29.
//
//  AppState.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/31/23.
//

import AlinFoundation
import Combine
import FinderSync
import Foundation
import SwiftUI

let home = FileManager.default.homeDirectoryForCurrentUser.path

struct AutoSlimStats: Codable {
    var originalSize: Int64
    var currentSize: Int64
    var lastRunVersion: String
}

class AppState: ObservableObject {
    // MARK: - Singleton Instance
    static let shared = AppState()

    @Published var appInfo: AppInfo
    private(set) var appListRevision = 0
    @Published var sortedApps: [AppInfo] = [] {
        didSet { appListRevision &+= 1 }
    }
    @Published var selectedItems = Set<URL>()
    @Published var currentView = CurrentDetailsView.empty {
        didSet {
            if currentView != .files { cancelFileScan() }
        }
    }
    @Published var currentPage: CurrentPage {
        didSet {
            if oldValue == .applications && currentPage != .applications && fileScan != nil {
                currentView = .empty
            }
        }
    }
    @Published var showAlert: Bool = false
    @Published var showDeleteHistory: Bool = false
    // Command routing only. A focus change need not reload every table row.
    var activeMainWindow: UUID?
    @Published var showProgress: Bool = false
    @Published var fileScan: FileScanPreview?

    private func cancelFileScan() {
        guard let scan = fileScan else { return }
        scan.request.cancel()
        fileScan = nil
        appInfo = .empty
        selectedItems = []
    }

    @Published var fileScanIssues: [FileScanIssue] = []
    @Published var isLoadingApps = false
    @Published var appListIssues: [FileScanIssue] = []
    var appLoad: Progress?  // Main queue owns the current app-list refresh.
    @Published var isBrewCleanupInProgress: Bool = false
    @Published var leftoverProgress: (String, Double) = ("", 0.0)
    @Published var finderExtensionEnabled: Bool = false
    @Published var externalMode: Bool = false
    @Published var multiMode: Bool = false
    @Published var externalPaths: [URL] = []  // for handling multiple app from drops or deeplinks
    @Published var selectedEnvironment: PathEnv?  // for handling dev environments
    @Published var trashError: Bool = false
    @Published var isMovingToTrash = false
    @Published var isArchiving = false
    var fileReviewID = UUID()

    @Published private(set) var volumeInfos: [VolumeInfo] = []
    @Published private(set) var isLoadingVolumes = false
    private var volumeEvents: AnyCancellable?
    private var volumeRefreshPending = false

    // Per-app sensitivity level (session-only, not persisted)
    @Published var perAppSensitivity: [String: SearchSensitivityLevel] = [:]

    // Streaming rows already have a background owner. Only fill missing
    // sizes for other sources, or explicitly refresh a changed app.
    func getBundleSize(for app: AppInfo, force: Bool = false, updateState: @escaping (Int64) -> Void = { _ in }) {
        guard force || (!app.metadataPending && app.bundleSize == 0) else { return }
        DispatchQueue.global(qos: .utility).async {
            let size = FileTreeSize.measure(app.targetBundle, work: .appList) ?? totalSizeOnDisk(for: app.targetBundle)
            let architecture = checkAppBundleArchitecture(at: app.path.path)
            DispatchQueue.main.async {
                if let index = self.sortedApps.firstIndex(where: { $0.id == app.id }) {
                    var updated = self.sortedApps[index]
                    updated.bundleSize = size
                    updated.arch = architecture
                    self.sortedApps[index] = updated
                }
                updateState(size)
            }
        }
    }

    init() {
        // Initialize currentPage from stored startup view preference
        let storedStartupView = UserDefaults.standard.integer(forKey: "settings.interface.startupView")

        // Load hidden pages
        let hiddenPages = AppState.loadHiddenPages()

        // Validate: If startup page is hidden, default to .applications
        if hiddenPages.contains(storedStartupView) {
            self.currentPage = .applications
            UserDefaults.standard.set(CurrentPage.applications.rawValue, forKey: "settings.interface.startupView")
        } else {
            self.currentPage = CurrentPage(rawValue: storedStartupView) ?? .applications
        }

        self.appInfo = AppInfo(
            id: UUID(),
            path: URL(fileURLWithPath: ""),
            bundleIdentifier: "",
            appName: "",
            appVersion: "",
            appBuildNumber: nil,
            appIcon: nil,
            webApp: false,
            wrapped: false,
            system: false,
            arch: .empty,
            cask: nil,
            steam: false,
            hasSparkle: false,
            isAppStore: false,
            adamID: nil,
            autoUpdates: nil,
            bundleSize: 0,
            fileSize: [:],
            fileIcon: [:],
            creationDate: nil,
            contentChangeDate: nil,
            lastUsedDate: nil,
            dateAdded: nil,
            entitlements: nil,
            teamIdentifier: nil
        )

        updateExtensionStatus()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(updateExtensionStatus),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )

    }

    @objc func updateExtensionStatus() {
        let extensionStatus = FIFinderSyncController.isExtensionEnabled
        DispatchQueue.main.async {
            self.finderExtensionEnabled = extensionStatus
        }
    }

    // MARK: - Hidden Pages Management

    static func loadHiddenPages() -> Set<Int> {
        guard let data = UserDefaults.standard.data(forKey: "settings.interface.hiddenPages"),
              let decoded = try? JSONDecoder().decode(Set<Int>.self, from: data) else {
            return []
        }
        return decoded
    }

    static func saveHiddenPages(_ pages: Set<Int>) {
        if let encoded = try? JSONEncoder().encode(pages) {
            UserDefaults.standard.set(encoded, forKey: "settings.interface.hiddenPages")
        }
    }

    @MainActor
    func loadVolumeInfo() {
        if volumeEvents == nil {
            // Install only for the GUI. A single device can mount several partitions.
            let center = NSWorkspace.shared.notificationCenter
            volumeEvents = center.publisher(for: NSWorkspace.didMountNotification)
                .merge(with: center.publisher(for: NSWorkspace.didUnmountNotification),
                       center.publisher(for: NSWorkspace.didRenameVolumeNotification))
                .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
                .sink { [weak self] _ in self?.loadVolumeInfo() }
        }

        // Coalesce events while an external drive is responding. Never apply a
        // snapshot made obsolete by a mount, removal or rename during the read.
        guard !isLoadingVolumes else {
            volumeRefreshPending = true
            return
        }
        isLoadingVolumes = true
        Task {
            var volumes: [VolumeInfo] = []
            for await volume in VolumeInfo.readMounted() where !volumeRefreshPending {
                volumes.append(volume)
                // Show the startup disk without waiting on a slow external share.
                if volumeInfos.isEmpty { volumeInfos = volumes }
            }
            if !volumeRefreshPending && volumes != volumeInfos { volumeInfos = volumes }
            isLoadingVolumes = false
            if volumeRefreshPending {
                volumeRefreshPending = false
                loadVolumeInfo()
            }
        }
    }
}

struct VolumeInfo: Identifiable, Equatable, Sendable {
    var id: String { path }
    let name: String
    let path: String
    let icon: Image
    let capacity: VolumeCapacity?
    let ejectTarget: EjectTarget?

    static func readMounted() -> AsyncStream<VolumeInfo> {
        AsyncStream { stream in
            DispatchQueue.global(qos: .utility).async {
                defer { stream.finish() }
                let mounts = FileManager.default.mountedVolumeURLs(
                    includingResourceValuesForKeys: nil, options: .skipHiddenVolumes
                ) ?? []
                for url in VolumeMounts.visible(in: mounts) {
                    if let volume = VolumeInfo(url: url) { stream.yield(volume) }
                }
            }
        }
    }

    private init?(url: URL) {
        guard url.path == "/" || !Self.isTimeMachineVolume(url: url),
              let info = try? url.resourceValues(forKeys: EjectTarget.keys.union([.volumeLocalizedNameKey])),
              info.isVolume != false else { return nil }

        // A missing capacity estimate must not hide an otherwise usable disk.
        let sizes = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        let important = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        capacity = VolumeCapacity(total: sizes?.volumeTotalCapacity, available: sizes?.volumeAvailableCapacity,
                                  important: important?.volumeAvailableCapacityForImportantUsage)
        name = info.volumeLocalizedName ?? url.lastPathComponent
        path = url.path
        icon = Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
        ejectTarget = EjectTarget(url: url, info: info)
    }

    // A different drive may now be mounted under the same name. Recheck the
    // mount and its device identity immediately before asking macOS to eject it.
    struct EjectTarget: Equatable, Sendable {
        fileprivate static let keys: Set<URLResourceKey> = [
            .isVolumeKey, .volumeUUIDStringKey, .volumeIsRemovableKey, .volumeIsEjectableKey
        ]
        private let path: String
        private let device: dev_t
        private let uuid: String?

        fileprivate init?(url: URL, info: URLResourceValues) {
            guard url.path != "/", info.isVolume == true,
                  info.volumeIsRemovable == true || info.volumeIsEjectable == true else { return nil }
            var node = stat()
            guard lstat(url.path, &node) == 0, node.st_mode & S_IFMT == S_IFDIR else { return nil }
            path = url.path
            device = node.st_dev
            uuid = info.volumeUUIDString
        }

        func eject() throws {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            let info = try url.resourceValues(forKeys: Self.keys)
            guard Self(url: url, info: info) == self else { throw CocoaError(.fileNoSuchFile) }
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
        }
    }

    private static func isTimeMachineVolume(url: URL) -> Bool {
        let volumeName = url.lastPathComponent.lowercased()
        return volumeName.contains("timemachine") || volumeName.contains("time machine")
            || volumeName.contains("time_machine")
            || FileManager.default.fileExists(atPath: url.appendingPathComponent("Backups.backupdb").path)
            || FileManager.default.fileExists(atPath: url.appendingPathComponent(".com.apple.timemachine").path)
    }
}

struct AppInfo: Identifiable, Equatable, Hashable {
    let id: UUID
    let path: URL
    let bundleIdentifier: String
    let appName: String
    let appVersion: String
    let appBuildNumber: String?
    let appIcon: NSImage?
    let webApp: Bool
    let wrapped: Bool
    let system: Bool
    var arch: Arch
    let cask: String?
    let steam: Bool  // New property to mark Steam games
    let hasSparkle: Bool  // Has Sparkle framework or Sparkle keys in Info.plist (detected at load time)
    let isAppStore: Bool  // Has App Store receipt or iTunes metadata (detected at load time)
    let adamID: UInt64?  // App Store adamID from mdls metadata (nil if not App Store or not indexed)
    let autoUpdates: Bool?  // Homebrew cask auto_updates flag from cask JSON (nil if not Homebrew or unknown)
    var bundleSize: Int64  // Only used in the app list view
    var lipoSavings: Int64?  // Cached lipo savings (nil=not calculated, 0=no savings, >0=savings available)
    var fileSize: [URL: Int64]  // Logical file sizes (matches Finder)
    var fileIcon: [URL: NSImage?]
    let creationDate: Date?
    let contentChangeDate: Date?
    let lastUsedDate: Date?
    let dateAdded: Date?
    let entitlements: [String]?
    let teamIdentifier: String?
    var metadataPending = false
    var fileDisplayNames: [URL: String] = [:]
    var reviewedFiles: [URL: FileReviewIdentity] = [:]
    var unknownSizes = Set<URL>()
    var reviewReasons: [URL: AppFileMatch] = [:]
    var reviewExclusions: [String] = []
    var reviewAppRoots: [String] = []
    var reviewSensitivity: SearchSensitivityLevel?
    var reviewOwner: AppReviewOwner?

    var targetBundle: URL {
        AppBundleIdentity.target(for: path, wrapped: wrapped)
    }

    func displaySize<S: Sequence>(of files: S) -> String where S.Element == URL {
        FileReviewTotal(files, sizes: fileSize, unknown: unknownSizes).text
    }

    var bundleSizeLabel: String {
        ByteCountFormatter.string(fromByteCount: bundleSize, countStyle: .file)
    }

    var totalSize: Int64 {
        return fileSize.values.reduce(0, +)
    }

    var brew: Bool {
        return cask != nil
    }

    var executableURL: URL? {
        let infoPlistURL = path.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: infoPlistURL) as? [String: Any],
            let execName = info["CFBundleExecutable"] as? String
        else {
            return nil
        }
        return path.appendingPathComponent("Contents/MacOS").appendingPathComponent(execName)
    }

    var averageColor: Color? {
        Color(appIcon?.averageColor ?? .clear)
    }

    var isEmpty: Bool {
        return path == URL(fileURLWithPath: "./") && bundleIdentifier.isEmpty && appName.isEmpty
    }

    static let empty = AppInfo(
        id: UUID(), path: URL(fileURLWithPath: ""), bundleIdentifier: "", appName: "",
        appVersion: "", appBuildNumber: nil, appIcon: nil, webApp: false, wrapped: false, system: false, arch: .empty,
        cask: nil, steam: false, hasSparkle: false, isAppStore: false, adamID: nil, autoUpdates: nil, bundleSize: 0, lipoSavings: 0, fileSize: [:], fileIcon: [:],
        creationDate: nil, contentChangeDate: nil, lastUsedDate: nil, dateAdded: nil, entitlements: nil, teamIdentifier: nil)

}

// MARK: - AppInfoMini (Phase 1 Fast Loading)

/// Lightweight version of AppInfo for fast initial app list display
/// Contains only essential properties needed for list rendering and sorting
/// Converts to full AppInfo with placeholder values for deferred properties
struct AppInfoMini {
    let id: UUID
    let path: URL
    let bundleIdentifier: String
    let appName: String
    let appVersion: String
    let appIcon: NSImage?
    let system: Bool
    let bundleSize: Int64           // Zero while the background upgrade calculates size.
    let creationDate: Date?
    let contentChangeDate: Date?
    let lastUsedDate: Date?
    let dateAdded: Date?

    var wrapped = false
    var steam = false

    /// Convert AppInfoMini to full AppInfo with placeholder values for expensive properties
    /// Phase 2 will populate these expensive properties in background
    func toAppInfo() -> AppInfo {
        return AppInfo(
            id: self.id,
            path: self.path,
            bundleIdentifier: self.bundleIdentifier,
            appName: self.appName,
            appVersion: self.appVersion,
            appBuildNumber: nil,                // Phase 2
            appIcon: self.appIcon,
            webApp: false,                      // Phase 2
            wrapped: wrapped,
            system: self.system,
            arch: .empty,                       // Phase 2 (expensive)
            cask: nil,                          // Phase 2 (expensive)
            steam: steam,
            hasSparkle: false,                  // Phase 2 (expensive)
            isAppStore: false,                  // Phase 2 (expensive)
            adamID: nil,                        // Phase 2
            autoUpdates: nil,                   // Phase 2
            bundleSize: self.bundleSize,        // May be deferred to Phase 2
            lipoSavings: nil,                   // Phase 2
            fileSize: [:],                      // Populated when user selects app
            fileIcon: [:],                      // Populated when user selects app
            creationDate: self.creationDate,
            contentChangeDate: self.contentChangeDate,
            lastUsedDate: self.lastUsedDate,
            dateAdded: self.dateAdded,
            entitlements: nil,                  // Phase 2 (expensive)
            teamIdentifier: nil,                // Phase 2 (expensive)
            metadataPending: true
        )
    }
}

extension AppInfo {
    /// Convert full AppInfo to lightweight AppInfoMini (for fallback case when no mdls metadata)
    func toMini() -> AppInfoMini {
        return AppInfoMini(
            id: self.id,
            path: self.path,
            bundleIdentifier: self.bundleIdentifier,
            appName: self.appName,
            appVersion: self.appVersion,
            appIcon: self.appIcon,
            system: self.system,
            bundleSize: self.bundleSize,
            creationDate: self.creationDate,
            contentChangeDate: self.contentChangeDate,
            lastUsedDate: self.lastUsedDate,
            dateAdded: self.dateAdded,
            wrapped: self.wrapped,
            steam: self.steam
        )
    }

    /// Generate debug string that excludes NSImage properties for cleaner output
    func getDebugString() -> String {
        // Format file paths with sizes
        let filePathsFormatted = fileSize
            .sorted { $0.key.path < $1.key.path }
            .map { "  • \($0.key.path) (\(formatBytes($0.value)))" }
            .joined(separator: "\n")

        return """
        ====================================
        AppInfo Debug Output
        ====================================
        ID: \(id)
        App Name: \(appName)
        Bundle ID: \(bundleIdentifier)
        Path: \(path.path)
        Version: \(appVersion)
        Build Number: \(appBuildNumber ?? "nil")
        ====================================
        Architecture: \(arch)
        Web App: \(webApp)
        Wrapped: \(wrapped)
        System App: \(system)
        Steam Game: \(steam)
        Cask: \(cask ?? "nil")
          Auto Updates: \(autoUpdates ?? false)
        ====================================
        Bundle Size: \(formatBytes(bundleSize))
        Total Size: \(formatBytes(totalSize))
        Lipo Savings: \(lipoSavings.map { formatBytes($0) } ?? "nil")
        ====================================
        Creation Date: \(creationDate?.description ?? "nil")
        Content Change: \(contentChangeDate?.description ?? "nil")
        Last Used: \(lastUsedDate?.description ?? "nil")
        Date Added: \(dateAdded?.description ?? "nil")
        ====================================
        Entitlements/Binaries:
        \(entitlements?.joined(separator: "\n") ?? "nil")
        ====================================
        Team ID: \(teamIdentifier ?? "nil")
        ====================================
        Update Sources:
          App Store: \(isAppStore)
          Homebrew: \(brew)
          Sparkle: \(hasSparkle)
        ====================================
        Files (\(fileSize.count)):
        \(filePathsFormatted.isEmpty ? "  (none)" : filePathsFormatted)
        ====================================
        """
    }
}

// MARK: - Fuzzy Search
extension AppInfo: FuzzySearchable {
    var searchableString: String {
        return appName
    }
}

enum CurrentPage: Int, CaseIterable, Identifiable {
    case applications
    case development
    case fileSearch
    case homebrew
    case lipo
    case orphans
    case packages
    case plugins
    case services
    case updater

    var id: Int { rawValue }

    /// Pages that are hidden in release builds (only visible in DEBUG mode)
    static var debugOnlyPages: [CurrentPage] {
        return []
    }

    /// Returns all pages filtered based on build configuration and user visibility settings
    static var availablePages: [CurrentPage] {
        let hiddenPages = AppState.loadHiddenPages()

        #if DEBUG
        return CurrentPage.allCases.filter { !hiddenPages.contains($0.rawValue) }
        #else
        return CurrentPage.allCases
            .filter { !debugOnlyPages.contains($0) }
            .filter { !hiddenPages.contains($0.rawValue) }
        #endif
    }

    var details: (title: String, icon: String) {
        switch self {
        case .applications:
            return (String(localized: "Apps"), "macwindow")
        case .development:
            return (String(localized: "Developer"), "hammer.circle")
        case .fileSearch:
            return (String(localized: "File Search"), "magnifyingglass")
        case .homebrew:
            return (String(localized: "Homebrew"), "mug")
        case .lipo:
            return (String(localized: "Lipo"), "scissors")
        case .orphans:
            return (String(localized: "Orphans"), "doc.text.magnifyingglass")
        case .packages:
            return (String(localized: "Packages"), "shippingbox")
        case .plugins:
            return (String(localized: "Plugins"), "puzzlepiece")
        case .services:
            return (String(localized: "Services"), "gearshape.2")
        case .updater:
            return (String(localized: "Updater"), "arrow.down.circle")
        }
    }

    var title: String { details.title }
    var icon: String { details.icon }
}

//MARK: Sorting for sidebar apps list
enum SortOption: Int, CaseIterable, Identifiable {
    case alphabetical
    case size
    case creationDate
    case dateAdded
    case contentChangeDate
    case lastUsedDate

    var id: Int { rawValue }

    var title: String {
        let titles: [String] = [
            String(localized: "App Name"),
            String(localized: "App Size"),
            String(localized: "Date Created"),
            String(localized: "Date Added"),
            String(localized: "Modified Date"),
            String(localized: "Last Used Date"),
        ]
        return titles[rawValue]
    }
}

//MARK: Sorting for file list view
enum SortOptionList: String, CaseIterable {
    case name = "name"
    case path = "path"
    case size = "size"

    var title: String {
        switch self {
        case .name: return String(localized: "Name")
        case .path: return String(localized: "Path")
        case .size: return String(localized: "Size")
        }
    }

    var systemImage: String {
        switch self {
        case .name: return "textformat"
        case .path: return "folder"
        case .size: return "number"
        }
    }
}

enum CurrentDetailsView: Int {
    case empty
    case files
//    case zombie
}
