// Modified for the personal Pear Review build on 2026-12-29.
//
//  HomebrewManager.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/01/25.
//

import Foundation
import AlinFoundation

enum InstalledCategory: String, CaseIterable {
    case outdated = "Outdated"
    case formulae = "Formulae"
    case casks = "Casks"

    var icon: String {
        switch self {
        case .outdated: return "arrow.triangle.2.circlepath"
        case .formulae: return "terminal"
        case .casks: return "shippingbox"
        }
    }
}

enum AvailableCategory: String, CaseIterable {
    case formulae = "Formulae"
    case casks = "Casks"

    var icon: String {
        switch self {
        case .formulae: return "terminal"
        case .casks: return "shippingbox"
        }
    }
}

@MainActor
class HomebrewManager: ObservableObject {
    // Lightweight models for Browse tab Installed section (fast streaming)
    @Published var installedFormulae: [InstalledPackage] = []
    @Published var installedCasks: [InstalledPackage] = []
    @Published private(set) var outdatedPackagesMap: [HomebrewPackageID: OutdatedVersionInfo] = [:]
    @Published var isLoadingOutdated: Bool = false

    // Organized categories for Browse tab (matches UpdateManager pattern)
    @Published var installedByCategory: [InstalledCategory: [HomebrewSearchResult]] = [:]
    @Published private(set) var availableByCategory: [AvailableCategory: [HomebrewSearchResult]] = [:]

    @Published var availableTaps: [HomebrewTapInfo] = []
    @Published var isLoadingPackages: Bool = false
    @Published var isLoadingTaps: Bool = false
    @Published var brewVersion: String = ""
    @Published var latestBrewVersion: String = ""
    @Published var updateAvailable: Bool = false
    @Published var cacheSize: Int64 = 0 // Swift-calculated cache size (instant)
    @Published var analyticsEnabled: Bool = false
    @Published var isCheckingAnalytics: Bool = false

    // Browse tab cached packages
    var allAvailableFormulae: [HomebrewSearchResult] { availableByCategory[.formulae] ?? [] }
    var allAvailableCasks: [HomebrewSearchResult] { availableByCategory[.casks] ?? [] }
    @Published private(set) var availableCatalogIssue: String?
    private(set) var catalogRevision = 0
    private var caskDisplayNames: [String: String] = [:]
    private var catalogLoad: (task: Task<Void, Never>, refresh: Bool)?
    private var installedLoad: Task<Void, Never>?
    private var fullVersionCheck: Task<Void, Never>?
    private var activeVersionChecks = 0

    // Track if initial data has been loaded for session
    var hasLoadedInstalledPackages: Bool = false
    var hasLoadedAvailablePackages: Bool = false
    @Published var isLoadingAvailablePackages: Bool = false

    // Maintenance tab refresh trigger
    @Published var maintenanceRefreshTrigger: Bool = false

    var allPackages: [InstalledPackage] {
        return installedFormulae + installedCasks
    }

    var outdatedPackages: [InstalledPackage] {
        allPackages.filter { outdatedPackagesMap[$0.packageID] != nil }
    }

    func markUpdated(_ id: HomebrewPackageID) {
        outdatedPackagesMap.removeValue(forKey: id)
        installedByCategory[.outdated]?.removeAll { $0.packageID == id }
    }

    func removeInstalledPackage(_ id: HomebrewPackageID) {
        if id.isCask {
            installedCasks.removeAll { $0.packageID == id }
        } else {
            installedFormulae.removeAll { $0.packageID == id }
        }
        outdatedPackagesMap.removeValue(forKey: id)
        updateInstalledCategories()
    }

    func refreshAll() async {
        async let packages: Void = loadInstalledPackages()
        async let taps: Void = loadTaps()
        async let version: Void = loadBrewVersion()
        async let cache: Void = loadCacheSize()
        async let analytics: Void = checkAnalyticsStatus()

        _ = await (packages, taps, version, cache, analytics)
    }

    func refreshMaintenance() async {
        // Toggle trigger immediately to notify MaintenanceSection to re-run checks
        maintenanceRefreshTrigger.toggle()

        async let version: Void = loadBrewVersion()
        async let cache: Void = loadCacheSize()
        async let analytics: Void = checkAnalyticsStatus()
        async let update: Void = checkForUpdate()

        _ = await (version, cache, analytics, update)
    }

    func loadInstalledPackages() async {
        if let installedLoad {
            await installedLoad.value
            return
        }
        let task = Task {
            defer { installedLoad = nil }
            await readInventory()
        }
        installedLoad = task
        await task.value
    }

    private static func ordered<Row>(_ rows: [Row], by name: (Row) -> String) -> [Row] {
        rows.map { (item: $0, key: name($0).sortKey) }
            .sorted { $0.key < $1.key }
            .map(\.item)
    }

    private func scan(casks: Bool, matching names: Set<String>? = nil) async throws -> [InstalledPackage] {
        if names?.isEmpty == true { return [] }
        var rows: [InstalledPackage] = []
        try await HomebrewController.shared.streamInstalledPackages(cask: casks, matching: names) {
            name, displayName, desc, version, pinned, tap, path, requested in
            rows.append(InstalledPackage(
                name: name, displayName: displayName, description: desc, version: version,
                isCask: casks, isPinned: pinned, tap: tap, tapRbPath: path, installedOnRequest: requested
            ))
        }
        return rows
    }

    private func readInventory() async {
        isLoadingPackages = true
        defer { isLoadingPackages = false }

        do {
            let formulae = try await scan(casks: false)
            let casks = try await scan(casks: true)
            try Task.checkCancellation()
            fullVersionCheck?.cancel()
            installedFormulae = Self.ordered(formulae) { $0.displayName ?? $0.name }
            installedCasks = Self.ordered(casks) { $0.displayName ?? $0.name }
            outdatedPackagesMap = [:]
            hasLoadedInstalledPackages = true
            updateInstalledCategories()

            // Checking remote versions must not delay browsing local packages.
            fullVersionCheck = Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                await refreshOutdatedStatus(for: formulae + casks)
                if !Task.isCancelled, UserDefaults.standard.object(forKey: "settings.updater.debugLogging") as? Bool ?? true {
                    printOS("\n" + UpdaterDebugLogger.shared.generateDebugReport())
                }
            }
        } catch is CancellationError {
            return
        } catch {
            printOS("Error loading packages: \(error)")
        }
    }

    /// Process each installation directory once, even after a batch upgrade.
    func refreshSpecificPackages(_ packages: [HomebrewPackageID]) async {
        let ids = Set(packages)
        guard !ids.isEmpty else { return }
        if let installedLoad { await installedLoad.value }
        isLoadingPackages = true
        defer { isLoadingPackages = false }
        do {
            let formulae = try await scan(casks: false, matching: Set(ids.filter { !$0.isCask }.map(\.name)))
            let casks = try await scan(casks: true, matching: Set(ids.filter(\.isCask).map(\.name)))
            try Task.checkCancellation()
            // Keep an existing entry if its directory is present but a receipt
            // is temporarily unreadable, for example during a package upgrade.
            let refreshed = formulae + casks
            var replace = Set(refreshed.map(\.packageID))
            for id in ids where !replace.contains(id) {
                let path = "\(HomebrewController.shared.brewPrefix)/\(id.installDirectory)/\(id.name)"
                if !FileManager.default.fileExists(atPath: path) { replace.insert(id) }
            }
            if replace.contains(where: { !$0.isCask }) {
                let retained = installedFormulae.filter { !replace.contains($0.packageID) }
                installedFormulae = Self.ordered(retained + formulae) { $0.displayName ?? $0.name }
            }
            if replace.contains(where: \.isCask) {
                let retained = installedCasks.filter { !replace.contains($0.packageID) }
                installedCasks = Self.ordered(retained + casks) { $0.displayName ?? $0.name }
            }
            outdatedPackagesMap = outdatedPackagesMap.filter { !replace.contains($0.key) }
            updateInstalledCategories()
            await refreshOutdatedStatus(for: refreshed)
        } catch is CancellationError {
            return
        } catch {
            printOS("Error refreshing packages: \(error)")
        }
    }

    private func refreshOutdatedStatus(for snapshot: [InstalledPackage]) async {
        guard !snapshot.isEmpty else { return }
        activeVersionChecks += 1
        isLoadingOutdated = true
        defer {
            activeVersionChecks -= 1
            isLoadingOutdated = activeVersionChecks > 0
        }
        let packages = await HomebrewController.shared.getOutdatedPackagesHybrid(
            formulae: snapshot.filter { !$0.isCask }, casks: snapshot.filter(\.isCask)
        )
        guard !Task.isCancelled else { return }
        // A later install/upgrade creates a new row UUID. Never apply the old
        // response to that row, or restore a removed package's update button.
        let current = Set(allPackages.map(\.id))
        let refreshed = HomebrewOutdatedPackage.index(packages)
        var versions = outdatedPackagesMap
        for package in snapshot where current.contains(package.id) {
            versions[package.packageID] = refreshed[package.packageID]
        }
        outdatedPackagesMap = versions
        updateInstalledCategories()
    }

    // Update the installedByCategory dictionary (matches UpdateManager pattern)
    func updateInstalledCategories() {
        let allPackages = installedFormulae + installedCasks

        // Separate into categories
        var outdated: [HomebrewSearchResult] = []
        var formulae: [HomebrewSearchResult] = []
        var casks: [HomebrewSearchResult] = []

        var apps: [String: String] = [:]
        for app in AppState.shared.sortedApps {
            guard let token = app.cask, !token.isEmpty else { continue }
            let name = HomebrewPackageID(name: token, isCask: true).name
            if apps[name] == nil { apps[name] = app.appName }
        }
        for package in allPackages {
            let result = convertToSearchResult(package, apps: apps)
            if package.isCask {
                casks.append(result)
            } else {
                formulae.append(result)
            }

            // Also add to Outdated if outdated
            if outdatedPackagesMap[result.packageID] != nil {
                outdated.append(result)
            }
        }

        // Publish one coherent snapshot. Each name is transliterated once per sort.
        installedByCategory = [
            .outdated: Self.ordered(outdated) { $0.displayName ?? $0.name },
            .formulae: formulae,
            .casks: Self.ordered(casks) { $0.displayName ?? $0.name }
        ]
    }

    private func convertToSearchResult(_ package: InstalledPackage, apps: [String: String]) -> HomebrewSearchResult {
        let token = package.packageID.name
        let finalDisplayName = package.isCask
            ? (apps[token] ?? package.displayName ?? caskDisplayNames[token])
            : package.displayName
        return .summary(name: package.name, isCask: package.isCask, displayName: finalDisplayName, description: package.description,
                        version: package.version, tap: package.tap)
    }

    func loadTaps() async {
        isLoadingTaps = true
        defer { isLoadingTaps = false }

        do {
            availableTaps = try await HomebrewController.shared.loadTaps()
        } catch {
            printOS("Error loading taps: \(error)")
        }
    }

    func removeTapFromList(name: String) {
        availableTaps.removeAll { $0.name == name }
    }

    func loadBrewVersion() async {
        do {
            brewVersion = try await HomebrewController.shared.getBrewVersion()
        } catch {
            printOS("Error loading brew version: \(error)")
        }
    }

    func checkForUpdate() async {
        do {
            let result = try await HomebrewController.shared.checkForBrewUpdate()
            brewVersion = result.current
            latestBrewVersion = result.latest
            updateAvailable = result.updateAvailable
        } catch {
            printOS("Error checking for brew update: \(error)")
        }
    }

    func loadCacheSize() async {
        let result = await HomebrewController.shared.calculateCacheSize()
        cacheSize = result.bytes
    }

    func checkAnalyticsStatus() async {
        isCheckingAnalytics = true
        defer { isCheckingAnalytics = false }

        do {
            analyticsEnabled = try await HomebrewController.shared.getAnalyticsStatus()
        } catch {
            printOS("Error checking analytics status: \(error)")
        }
    }

    func loadAvailablePackages(appState: AppState, forceRefresh: Bool = false) async {
        // The browser and cask adoption can request the same catalog simultaneously.
        if let current = catalogLoad {
            await current.task.value
            if forceRefresh && !current.refresh {
                await loadAvailablePackages(appState: appState, forceRefresh: true)
            }
            return
        }
        guard forceRefresh || !hasLoadedAvailablePackages || availableCatalogIssue != nil else { return }

        let task = Task {
            isLoadingAvailablePackages = true
            availableCatalogIssue = nil
            defer {
                isLoadingAvailablePackages = false
                catalogLoad = nil
            }
            do {
                // Only an explicit Refresh requests a Homebrew update. Retry stays local.
                if forceRefresh { try await HomebrewController.shared.updateBrew() }
                let catalog = try await Task.detached(priority: .userInitiated) {
                    try AvailableCatalog()
                }.value
                caskDisplayNames = catalog.caskNames
                catalogRevision += 1
                availableByCategory = [.formulae: catalog.formulae, .casks: catalog.casks]
                hasLoadedAvailablePackages = true
                GlobalConsoleManager.shared.appendOutput(
                    "Loaded \(catalog.formulae.count) formulae and \(catalog.casks.count) casks\n",
                    source: CurrentPage.homebrew.title)
            } catch {
                // Keep a previous working catalog visible if a refresh failed.
                availableCatalogIssue = String(localized: "Couldn’t read the local Homebrew catalog.")
                printOS("Error loading package metadata: \(error)")
            }
        }
        catalogLoad = (task, forceRefresh)
        await task.value
    }
}

private struct AvailableCatalog {
    let formulae: [HomebrewSearchResult]
    let casks: [HomebrewSearchResult]
    let caskNames: [String: String]

    init() throws {
        let entries = try HomebrewController.shared.loadAvailableCatalog()
        func sorted(_ rows: [HomebrewCatalog.Entry], isCask: Bool) -> [HomebrewSearchResult] {
            // Transliteration is expensive. Derive the key once per row off the main actor.
            var keyed: [(entry: HomebrewCatalog.Entry, key: String)] = rows.map {
                ($0, ($0.displayName ?? $0.name).sortKey)
            }
            keyed.sort { lhs, rhs in
                if lhs.key == rhs.key { return lhs.entry.name < rhs.entry.name }
                return lhs.key < rhs.key
            }
            return keyed.map { row in
                let entry = row.entry
                return HomebrewSearchResult.summary(name: entry.name, isCask: isCask, displayName: entry.displayName,
                                                   description: entry.description, version: entry.version)
            }
        }
        formulae = sorted(entries.formulae, isCask: false)
        casks = sorted(entries.casks, isCask: true)
        var names: [String: String] = [:]
        for entry in entries.casks { names[entry.name] = entry.displayName }
        caskNames = names
    }
}
