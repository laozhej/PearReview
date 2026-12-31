// Modified for the personal Pear Review build on 2026-12-29.
//
//  SearchInstallSection.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/01/25.
//

import SwiftUI
import AlinFoundation

enum HomebrewSearchType: String, CaseIterable {
    case installed = "Installed"
    case available = "Available"
}

enum BrewPackageSortOption: String, CaseIterable {
    case name = "Name"
    case size = "Size"

    var systemImage: String {
        switch self {
        case .name: return "list.bullet"
        case .size: return "arrow.up.arrow.down"
        }
    }
}

// A package can appear in two sections and a tap can reuse a core token.
// The catalog's UUID changes on refresh and a short packageID omits the tap.
private struct BrewListKey: Hashable {
    let name: String
    let isCask: Bool
    let tap: String?
}

private extension HomebrewSearchResult {
    var listKey: BrewListKey { BrewListKey(name: name, isCask: isCask, tap: tap) }
}

private struct BrewSelection: Hashable {
    let section: InstalledCategory
    let package: BrewListKey
}

// An unqualified catalog row belongs to Homebrew's default tap. A short
// token identifies a directory on disk, but not which source owns it.
private enum BrewInstallation {
    case absent
    case installed(InstalledPackage)
    case differentSource

    var package: InstalledPackage? {
        if case .installed(let package) = self { return package }
        return nil
    }

    var canInstall: Bool {
        if case .absent = self { return true }
        return false
    }

    var hasConflict: Bool {
        if case .differentSource = self { return true }
        return false
    }

    static func source(name: String, isCask: Bool, tap: String?) -> String? {
        guard !name.isEmpty else { return nil }
        let source = tap?.lowercased()
        guard name.contains("/") else { return source ?? (isCask ? "homebrew/cask" : "homebrew/core") }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts.contains(where: \.isEmpty) else { return nil }
        let qualified = parts.prefix(2).joined(separator: "/").lowercased()
        guard source == nil || source == qualified else { return nil }
        return qualified
    }

    static func resolve(name: String, isCask: Bool, tap: String?, in rows: [InstalledPackage]) -> Self {
        let token = HomebrewPackageID(name: name, isCask: isCask).name
        guard let requested = source(name: name, isCask: isCask, tap: tap) else { return .differentSource }
        let suffix = "/" + token
        guard let installed = rows.first(where: {
            $0.isCask == isCask && ($0.name == token || $0.name.hasSuffix(suffix))
        }) else { return .absent }
        guard source(name: installed.name, isCask: isCask, tap: installed.tap) == requested else {
            return .differentSource
        }
        return .installed(installed)
    }

    @MainActor
    static func resolve(name: String, isCask: Bool, tap: String? = nil, in manager: HomebrewManager) -> Self {
        resolve(name: name, isCask: isCask, tap: tap, in: isCask ? manager.installedCasks : manager.installedFormulae)
    }
}

private extension HomebrewSearchResult {
    @MainActor
    func installation(in manager: HomebrewManager) -> BrewInstallation {
        BrewInstallation.resolve(name: name, isCask: isCask, tap: tap, in: manager)
    }
}

// InstalledPackage equality intentionally ignores the receipt and version.
// An asynchronous measurement must only update the exact row that started it.
private struct BrewReceipt: Equatable {
    let id: UUID
    let version: String?

    init(_ package: InstalledPackage) {
        id = package.id
        version = package.version
    }

    func index(in packages: [InstalledPackage]) -> Int? {
        guard !Task.isCancelled else { return nil }
        return packages.firstIndex { $0.id == id && $0.version == version }
    }
}

private struct BrewSourceNotice: View {
    var body: some View {
        Label("Installed from another source. Manage this package in Installed.", systemImage: "exclamationmark.triangle")
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct BrewGroup: Identifiable {
    let id: InstalledCategory
    let packages: [HomebrewSearchResult]

    var title: LocalizedStringKey {
        switch id {
        case .outdated: return "Available updates"
        case .formulae: return "Formula packages"
        case .casks: return "Cask packages"
        }
    }
}

private extension View {
    @ViewBuilder
    func onPackageReturn(_ action: @escaping () -> Bool) -> some View {
        if #available(macOS 14.0, *) {
            onKeyPress(.return) { action() ? .handled : .ignored }
        } else {
            self
        }
    }
}

struct SearchInstallSection: View {
    @Binding var inspectedPackage: HomebrewSearchResult?
    @Binding var inspectorVisible: Bool
    @EnvironmentObject var brewManager: HomebrewManager
    @EnvironmentObject var appState: AppState
    @State private var searchQuery = ""
    @State private var searchType: HomebrewSearchType = .installed
    @State private var installedCollapsed: Set<InstalledCategory> = []
    @State private var availableCollapsed: Set<InstalledCategory> = []
    @State private var searchCollapsed: Set<InstalledCategory> = []
    @State private var selection: BrewSelection?
    @State private var beforeSearch: (selection: BrewSelection, inspector: Bool)?
    @FocusState private var listFocused: Bool
    @State private var pendingSubmit: CatalogQuery?
    @State private var updatingPackages: Set<HomebrewPackageID> = []
    @State private var isUpdatingAll: Bool = false
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false
    @AppStorage("settings.brew.showOnlyInstalledOnRequest") private var showOnlyInstalledOnRequest: Bool = false
    @State private var sortOptions: [InstalledCategory: BrewPackageSortOption] = [:]

    private var term: String { searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) }

    // Searching temporarily reveals groups without changing either tab's disclosure state.
    private var collapsed: Binding<Set<InstalledCategory>> {
        if !term.isEmpty { return $searchCollapsed }
        return searchType == .installed ? $installedCollapsed : $availableCollapsed
    }

    /// Helper to match search query against package name, displayName, and description
    private nonisolated static func matchesSearchQuery(_ package: HomebrewSearchResult, query: String) -> Bool {
        // Search in name (brew ID)
        if package.name.localizedCaseInsensitiveContains(query) {
            return true
        }
        // Search in displayName (human-readable app name)
        if let displayName = package.displayName, displayName.localizedCaseInsensitiveContains(query) {
            return true
        }
        // Search in description
        if let description = package.description, description.localizedCaseInsensitiveContains(query) {
            return true
        }
        return false
    }

    private struct SelectionState: Equatable {
        let selection: BrewSelection?
        let package: UUID?
    }

    private struct CatalogQuery: Equatable {
        let text: String
        let revision: Int
    }

    @State private var matches: (query: CatalogQuery, formulae: [HomebrewSearchResult], casks: [HomebrewSearchResult])?

    private var catalogQuery: CatalogQuery? {
        guard searchType == .available, !term.isEmpty, !brewManager.availableByCategory.isEmpty else { return nil }
        return CatalogQuery(text: term, revision: brewManager.catalogRevision)
    }

    private var searchPending: Bool { catalogQuery != nil && catalogQuery != matches?.query }

    private nonisolated static func filter(_ rows: [HomebrewSearchResult], text: String) async -> [HomebrewSearchResult] {
        var results: [HomebrewSearchResult] = []
        for (index, row) in rows.enumerated() {
            if index.isMultiple(of: 128) && Task.isCancelled { return [] }
            if matchesSearchQuery(row, query: text) { results.append(row) }
        }
        return results
    }

    private func updateAllOutdated(packages: [HomebrewSearchResult]) {
        Task { @MainActor in
            isUpdatingAll = true
            defer { isUpdatingAll = false }

            var updatedPackages: [HomebrewPackageID] = []

            for package in packages {
                guard package.installation(in: brewManager).package != nil else { continue }
                printOS("Starting update for: \(package.name)")
                updatingPackages.insert(package.packageID)

                do {
                    try await HomebrewController.shared.upgradePackage(name: package.name, cask: package.isCask)
                    printOS("Successfully updated: \(package.name)")
                    if package.installation(in: brewManager).package != nil {
                        updatedPackages.append(package.packageID)
                        brewManager.markUpdated(package.packageID)
                    }
                } catch {
                    printOS("Error updating package \(package.name): \(error)")
                }

                updatingPackages.remove(package.packageID)
                printOS("Finished update for: \(package.name)")
            }

            printOS("All updates complete. Refreshing updated packages...")
            // Targeted refresh - only update the packages that were upgraded (much faster than full scan)
            await brewManager.refreshSpecificPackages(updatedPackages)
        }
    }


    private var searchText: Binding<String> {
        Binding(get: { searchQuery }) { value in
            let newTerm = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if term.isEmpty, !newTerm.isEmpty, let selection {
                beforeSearch = (selection, inspectorVisible)
            } else if newTerm.isEmpty, let saved = beforeSearch {
                selection = saved.selection
                inspectorVisible = saved.inspector
                beforeSearch = nil
            }
            if newTerm != term {
                pendingSubmit = nil
                searchCollapsed.removeAll()
            }
            searchQuery = value
        }
    }

    private func submitSearch(in groups: [BrewGroup]) {
        guard !term.isEmpty else { return }
        if searchPending {
            pendingSubmit = catalogQuery
            return
        }
        guard let group = groups.first, let first = group.packages.first else { return }
        collapsed.wrappedValue.remove(group.id)
        selection = BrewSelection(section: group.id, package: first.listKey)
        listFocused = true
    }

    private var packagePicker: some View {
        Picker("Packages", selection: $searchType) {
            ForEach(HomebrewSearchType.allCases, id: \.self) { type in
                Text(LocalizedStringKey(type.rawValue)).tag(type)
            }
        }
        .labelsHidden()
    }

    private func searchBar(groups: [BrewGroup]) -> some View {
        HStack(spacing: 12) {
            UtilitySearchBar(text: searchText, submit: { submitSearch(in: groups) })
                .frame(minWidth: 140, idealWidth: 280, maxWidth: 360)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                packagePicker.pickerStyle(.segmented).fixedSize()
                packagePicker.pickerStyle(.menu)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .onChange(of: searchType) { _ in
            beforeSearch = nil
            selection = nil
            inspectorVisible = false
            searchText.wrappedValue = ""
        }
        .onChange(of: matches?.query) { value in
            guard let value, value == pendingSubmit, value == catalogQuery else { return }
            pendingSubmit = nil
            submitSearch(in: groups)
        }
    }

    private var installedResults: [InstalledCategory: [HomebrewSearchResult]] {
        guard searchType == .installed else { return [:] }
        var rows = brewManager.installedByCategory
        if !term.isEmpty {
            rows = rows.mapValues { $0.filter { Self.matchesSearchQuery($0, query: term) } }
        }
        if showOnlyInstalledOnRequest {
            let requested = Set(brewManager.installedFormulae.filter(\.installedOnRequest).map(\.name))
            rows[.formulae] = rows[.formulae]?.filter { requested.contains($0.name) }
        }
        return rows
    }

    private var groups: [BrewGroup] {
        if searchType == .available {
            // Never offer actions on rows from a previous query or catalog.
            let query = catalogQuery
            let current = matches?.query == query ? matches : nil
            let formulae = query == nil ? brewManager.allAvailableFormulae : current?.formulae ?? []
            let casks = query == nil ? brewManager.allAvailableCasks : current?.casks ?? []
            return [BrewGroup(id: .formulae, packages: formulae), BrewGroup(id: .casks, packages: casks)]
                .filter { !$0.packages.isEmpty }
        }
        let installed = installedResults
        var sizes: [HomebrewPackageID: Int64] = [:]
        if sortOptions.values.contains(.size) {
            for item in brewManager.allPackages { sizes[item.packageID] = item.sizeBytes ?? 0 }
        }
        return InstalledCategory.allCases.compactMap { category in
            guard var rows = installed[category], !rows.isEmpty else { return nil }
            if sortOptions[category] == .size {
                rows.sort { (sizes[$0.packageID] ?? 0) > (sizes[$1.packageID] ?? 0) }
            }
            return BrewGroup(id: category, packages: rows)
        }
    }

    private var isLoading: Bool {
        searchType == .installed
            ? brewManager.isLoadingPackages || brewManager.isLoadingOutdated
            : brewManager.isLoadingAvailablePackages || searchPending
    }

    private func resultSummary(_ groups: [BrewGroup]) -> some View {
        let total = groups.reduce(0) { $0 + ($1.id == .outdated ? 0 : $1.packages.count) }
        return HStack(spacing: 8) {
            if total > 0 {
                Text(total == 1 ? LocalizedStringKey("1 package") : "\(total) packages")
                    .monospacedDigit()
                    .foregroundStyle(ThemeColors.metadataLabel)
            }
            if isLoading {
                ProgressView().controlSize(.small).accessibilityLabel("Loading packages...")
            }
            Spacer()
            if searchType == .installed {
                Toggle("Installed on request", isOn: $showOnlyInstalledOnRequest)
                    .toggleStyle(.checkbox)
                    .help("Show only formulae installed on request (not as dependencies)")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private func header(_ group: BrewGroup) -> some View {
        let isCollapsed = collapsed.wrappedValue.contains(group.id)
        return HStack(spacing: 8) {
            Button {
                if isCollapsed {
                    collapsed.wrappedValue.remove(group.id)
                } else {
                    collapsed.wrappedValue.insert(group.id)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isCollapsed ? "chevron.forward" : "chevron.down")
                        .frame(width: 12)
                        .accessibilityHidden(true)
                    Label(group.title, systemImage: group.id.icon)
                    Text(group.packages.count, format: .number)
                        .monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isCollapsed ? Text("Collapsed") : Text("Expanded"))
            Spacer(minLength: 0)
            if searchType == .installed {
                let sort = Binding(
                    get: { sortOptions[group.id] ?? .name },
                    set: { sortOptions[group.id] = $0 }
                )
                Menu {
                    Picker("Sorting", selection: sort) {
                        ForEach(BrewPackageSortOption.allCases, id: \.self) { option in
                            Label(LocalizedStringKey(option.rawValue), systemImage: option.systemImage).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(LocalizedStringKey(sort.wrappedValue.rawValue), systemImage: sort.wrappedValue.systemImage)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sorting")
                if group.id == .outdated && group.packages.count > 1 {
                    Button("Update All") { updateAllOutdated(packages: group.packages) }
                        .buttonStyle(.bordered)
                        .disabled(isLoading || isUpdatingAll || !updatingPackages.isEmpty)
                }
            }
        }
        .textCase(nil)
    }

    private func package(for id: BrewSelection?, in groups: [BrewGroup]) -> HomebrewSearchResult? {
        guard let id, !collapsed.wrappedValue.contains(id.section) else { return nil }
        return groups.first { $0.id == id.section }?.packages.first { $0.listKey == id.package }
    }

    private func inspect(_ id: BrewSelection, package: HomebrewSearchResult) {
        selection = id
        inspectedPackage = package
        inspectorVisible = true
    }

    private func packageList(_ groups: [BrewGroup], selected: HomebrewSearchResult?) -> some View {
        List(selection: Binding(
            get: { selected == nil ? nil : selection },
            set: { if selection != $0 { selection = $0 } }
        )) {
            ForEach(groups) { group in
                Section {
                    if !collapsed.wrappedValue.contains(group.id) {
                        ForEach(group.packages, id: \.listKey) { package in
                            let row = BrewSelection(section: group.id, package: package.listKey)
                            SearchResultRowView(
                                result: package,
                                isSelected: selection == row,
                                onInfoTapped: { inspect(row, package: package) },
                                updatingPackages: updatingPackages
                            )
                            .tag(row)
                        }
                    }
                } header: {
                    header(group)
                }
            }
        }
        .listStyle(.inset)
        .scrollIndicators(scrollIndicators ? .automatic : .never)
        .focused($listFocused)
        .onPackageReturn {
            guard listFocused, let selection, let selected else { return false }
            inspect(selection, package: selected)
            return true
        }
        .onExitCommand {
            if inspectorVisible { inspectorVisible = false } else { selection = nil }
        }
        .contextMenu(forSelectionType: BrewSelection.self) { rows in
            if let id = rows.first, let result = package(for: id, in: groups) {
                Button("See details") { inspect(id, package: result) }
            }
        } primaryAction: { rows in
            if let id = rows.first, let result = package(for: id, in: groups) {
                inspect(id, package: result)
            }
        }
        .id(searchType)
    }

    private var emptyResults: some View {
        VStack(spacing: 12) {
            if isLoading {
                ProgressView("Loading packages...")
            } else if !term.isEmpty {
                Text("No results found").foregroundStyle(.secondary)
                Button("Clear Search") { searchText.wrappedValue = "" }
            } else if searchType == .installed && showOnlyInstalledOnRequest && !brewManager.installedFormulae.isEmpty {
                Text("No items match the current filters").foregroundStyle(.secondary)
                Button("Show all formulae") { showOnlyInstalledOnRequest = false }
            } else {
                Text("No packages found").foregroundStyle(.secondary)
                if searchType == .installed {
                    Button("Browse available packages") { searchType = .available }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        let query = catalogQuery
        let groups = groups
        let selected = package(for: selection, in: groups)
        let issue = searchType == .available ? brewManager.availableCatalogIssue : nil
        VStack(alignment: .leading, spacing: 0) {
            searchBar(groups: groups)
            if let issue {
                HStack {
                    Label(issue, systemImage: "exclamationmark.triangle")
                    Button("Retry") {
                        Task { await brewManager.loadAvailablePackages(appState: appState) }
                    }
                    .disabled(brewManager.isLoadingAvailablePackages)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: groups.isEmpty ? .infinity : nil)
            }
            if !groups.isEmpty || (searchType == .installed && showOnlyInstalledOnRequest && !term.isEmpty) {
                resultSummary(groups)
            }
            if !groups.isEmpty {
                packageList(groups, selected: selected)
            } else if issue == nil {
                emptyResults
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: SelectionState(selection: selection, package: selected?.id)) {
            // Wait for the native list to reconcile its rows before clearing a stale selection.
            guard !Task.isCancelled else { return }
            if selected == nil {
                if selection != nil { selection = nil }
                if inspectorVisible { inspectorVisible = false }
            }
            if inspectorVisible || selected == nil, inspectedPackage?.id != selected?.id {
                inspectedPackage = selected
            }
        }
        .task(id: query) {
            guard let query else {
                matches = nil
                return
            }
            let catalog = brewManager.availableByCategory
            async let formulae = Self.filter(catalog[.formulae] ?? [], text: query.text)
            async let casks = Self.filter(catalog[.casks] ?? [], text: query.text)
            let rows = await (formulae, casks)
            guard !Task.isCancelled, query == catalogQuery else { return }
            matches = (query, rows.0, rows.1)
        }
        .task {
            async let installed: Void = loadInstalledIfNeeded()
            if !brewManager.hasLoadedAvailablePackages {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                await brewManager.loadAvailablePackages(appState: appState)
            }
            await installed
            if !Task.isCancelled { brewManager.updateInstalledCategories() }
        }
    }

    private func loadInstalledIfNeeded() async {
        if !brewManager.hasLoadedInstalledPackages {
            await brewManager.loadInstalledPackages()
        }
    }
}

// MARK: - Search Result Row View

struct SearchResultRowView: View {
    let result: HomebrewSearchResult
    let isSelected: Bool
    private var isCask: Bool { result.isCask }
    let onInfoTapped: () -> Void
    let updatingPackages: Set<HomebrewPackageID>
    @EnvironmentObject var brewManager: HomebrewManager
    @AppStorage("settings.general.confirmAlert") private var confirmAlert: Bool = false
    @State private var isInstalling: Bool = false
    @State private var isUninstalling: Bool = false
    @State private var showInstallAlert: Bool = false
    @State private var showUpdateAlert: Bool = false
    @State private var showUninstallAlert: Bool = false
    @State private var localPinState: Bool?  // Local state for immediate UI update

    private var installation: BrewInstallation { result.installation(in: brewManager) }
    private var installedPackage: InstalledPackage? { installation.package }
    private var isAlreadyInstalled: Bool { installedPackage != nil }

    private var isOutdated: Bool {
        isAlreadyInstalled && brewManager.outdatedPackagesMap[result.packageID] != nil
    }

    private var isPinned: Bool {
        guard !isCask, let installedPackage else { return false }
        return localPinState ?? installedPackage.isPinned
    }

    private var appIcon: NSImage? {
        guard isCask && isAlreadyInstalled else { return nil }

        let shortName = result.name.components(separatedBy: "/").last ?? result.name

        // Try 1: Find matching app in AppState.shared.sortedApps by cask name (preferred)
        if let app = AppState.shared.sortedApps.first(where: { appInfo in
            appInfo.cask == result.name || appInfo.cask == shortName
        }) {
            return app.appIcon
        }

        // Try 2: Fallback - manually fetch icon from likely bundle path
        // This handles newly installed casks that haven't been added to sortedApps yet
        let capitalizedName = shortName.prefix(1).uppercased() + shortName.dropFirst()
        let possiblePaths = [
            URL(fileURLWithPath: "/Applications/\(capitalizedName).app"),
            URL(fileURLWithPath: "/Applications/\(shortName).app"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/\(capitalizedName).app"),
            URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/\(shortName).app")
        ]

        for path in possiblePaths where FileManager.default.fileExists(atPath: path.path) {
            if let icon = AppInfoUtils.fetchAppIcon(for: path, wrapped: false) {
                return icon
            }
        }

        return nil
    }

    private var displayedName: String {
        // For installed casks, prefer the actual app name over the cask display name
        if isCask && isAlreadyInstalled {
            let shortName = result.name.components(separatedBy: "/").last ?? result.name

            // Find matching app in AppState.shared.sortedApps by cask name
            if let app = AppState.shared.sortedApps.first(where: { appInfo in
                appInfo.cask == result.name || appInfo.cask == shortName
            }) {
                return app.appName  // Use the actual app name (e.g., "Yandex Disk")
            }
        }

        // Fallback to cask display name or name
        return result.displayName ?? result.name
    }

    private var version: String? {
        if isAlreadyInstalled, let update = brewManager.outdatedPackagesMap[result.packageID] {
            return "\(update.installed) → \(update.available)"
        }
        return result.version.map { isCask ? $0.stripBrewRevisionSuffix() : $0 }
    }

    private func calculateSize(for item: InstalledPackage) async {
        let receipt = BrewReceipt(item)
        let measured: (Int64, String)
        if item.isCask {
            measured = await HomebrewController.shared.calculateCaskSize(name: item.name)
        } else {
            // The available catalog version may differ from the installed one.
            guard let version = item.version else { return }
            measured = await HomebrewController.shared.calculateFormulaSize(name: item.name, version: version)
        }

        let rows = item.isCask ? brewManager.installedCasks : brewManager.installedFormulae
        guard let index = receipt.index(in: rows) else { return }
        var updated = rows[index]
        updated.sizeBytes = measured.0
        updated.size = measured.1
        if item.isCask {
            brewManager.installedCasks[index] = updated
        } else {
            brewManager.installedFormulae[index] = updated
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if installation.hasConflict {
            EmptyView()
        } else if isInstalling || isUninstalling || updatingPackages.contains(result.packageID) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                if isUninstalling {
                    Text("Uninstalling...")
                } else if isAlreadyInstalled {
                    Text("Updating...")
                } else {
                    Text("Installing...")
                }
            }
            .accessibilityElement(children: .combine)
        } else if isAlreadyInstalled {
            if isOutdated {
                Button(isPinned ? LocalizedStringKey("Update (Pinned)") : "Update") {
                    if confirmAlert {
                        showUpdateAlert = true
                    } else {
                        performUpdate()
                    }
                }
                .buttonStyle(.bordered)
                .accessibilityValue(Text(verbatim: displayedName))
            }
            Button("Uninstall", role: .destructive) {
                if confirmAlert {
                    showUninstallAlert = true
                } else {
                    performUninstall()
                }
            }
            .buttonStyle(.bordered)
            .accessibilityValue(Text(verbatim: displayedName))
        } else {
            Button("Install") {
                if confirmAlert {
                    showInstallAlert = true
                } else {
                    performInstall()
                }
            }
            .buttonStyle(.bordered)
            .accessibilityValue(Text(verbatim: displayedName))
        }
    }

    @ViewBuilder
    private var secondaryActionButtons: some View {
        // Pin button (formulae only, and only if installed)
        if !isCask && isAlreadyInstalled {
            Button {
                guard let current = installedPackage else { return }
                let receipt = BrewReceipt(current)
                let currentlyPinned = isPinned

                // Toggle local state immediately for instant UI feedback
                localPinState = !currentlyPinned

                // Perform actual pin/unpin in background
                Task { @MainActor in
                    guard receipt.index(in: brewManager.installedFormulae) != nil else {
                        localPinState = nil
                        return
                    }
                    do {
                        if currentlyPinned {
                            try await HomebrewController.shared.unpinPackage(name: result.name)
                        } else {
                            try await HomebrewController.shared.pinPackage(name: result.name)
                        }

                        if let index = receipt.index(in: brewManager.installedFormulae) {
                            brewManager.installedFormulae[index].isPinned = !currentlyPinned
                        }
                        localPinState = nil
                    } catch {
                        printOS("Failed to toggle pin: \(error)")
                        // Revert local state on error
                        localPinState = nil
                    }
                }
            } label: {
                Label(isPinned ? LocalizedStringKey("Unpin version") : "Pin version",
                      systemImage: isPinned ? "pin.fill" : "pin")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .accessibilityValue(Text(verbatim: displayedName))
            .help(isPinned ? LocalizedStringKey("Unpin version") : "Pin version")
        }

        // Third-party taps have local details only. The drawer checks the source before fetching.
        Button(action: onInfoTapped) {
            Label("See details", systemImage: "info.circle").labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .accessibilityValue(Text(verbatim: displayedName))
        .help("See details")
    }

    private var packageSummary: some View {
        let name = displayedName
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(name)
                if let tap = result.tap, tap != "homebrew/core", tap != "homebrew/cask" {
                    Image(systemName: "spigot")
                        .accessibilityLabel("Installed from tap: \(tap)")
                        .help("Installed from tap: \(tap)")
                }
            }
            HStack(spacing: 8) {
                if let version, !version.isEmpty {
                    Text(verbatim: version)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(version)
                }
                if let installedPackage {
                    if let size = installedPackage.size {
                        Text(verbatim: size).fixedSize()
                    } else {
                        Text("Calculating...")
                    }
                }
            }
            .font(.callout)
            .foregroundStyle(isSelected ? Color.primary : ThemeColors.metadataLabel)
            if installation.hasConflict {
                BrewSourceNotice().font(.callout)
            }
            if let description = result.description, !description.isEmpty {
                Text(verbatim: description)
                    .font(.callout)
                    .foregroundStyle(isSelected ? Color.primary : ThemeColors.metadataLabel)
                    .lineLimit(2)
                    .help(description)
            }
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon = appIcon {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else {
                    Image(systemName: isCask ? "macwindow" : "terminal")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)

            packageSummary
                .frame(minWidth: 128, maxWidth: .infinity, alignment: .leading)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    actionButtons
                    secondaryActionButtons
                }
                .fixedSize()
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 8) { actionButtons }
                    HStack(spacing: 8) { secondaryActionButtons }
                }
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .task(id: installedPackage.map(BrewReceipt.init)) {
            guard let item = installedPackage, item.size == nil || (item.sizeBytes ?? 0) == 0 else { return }
            await calculateSize(for: item)
        }
        .onChange(of: installedPackage?.isPinned) { _ in localPinState = nil }
        .alert("Install \(result.name)?", isPresented: $showInstallAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Install") {
                Task { @MainActor in
                    guard installation.canInstall else { return }
                    isInstalling = true
                    defer { isInstalling = false }

                    do {
                        try await HomebrewController.shared.installPackage(name: result.name, cask: isCask)

                        // Targeted refresh - only update this newly installed package (much faster than full scan)
                        await brewManager.refreshSpecificPackages([result.packageID])

                        // Refresh AppState.sortedApps to include newly installed GUI app (casks only)
                        if isCask {
                            await loadAndAddCaskApp(caskName: result.name)
                        }
                    } catch let error as HomebrewError {
                        handleBrewInstallError(error, package: result, brewManager: brewManager)
                    } catch {
                        printOS("Error installing package \(result.name): \(error)")
                    }
                }
            }
        } message: {
            Text("This will install \(result.displayName ?? result.name) using Homebrew. This may take several minutes.")
        }
        .alert("Update \(result.displayName ?? result.name)?", isPresented: $showUpdateAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Update") {
                Task { @MainActor in
                    guard installedPackage != nil else { return }
                    isInstalling = true
                    defer { isInstalling = false }

                    do {
                        try await HomebrewController.shared.upgradePackage(name: result.name, cask: isCask)

                        // Targeted refresh - only update this specific package (much faster than full scan)
                        await brewManager.refreshSpecificPackages([result.packageID])

                        // Refresh AppState.sortedApps to reflect updated version (casks only)
                        if isCask {
                            await loadAndUpdateCaskApp(caskName: result.name)
                        }
                    } catch {
                        printOS("Error updating package \(result.name): \(error)")
                    }
                }
            }
        } message: {
            Text("This will upgrade \(result.displayName ?? result.name) to the latest version using Homebrew. This may take several minutes.")
        }
        .alert("Uninstall \(result.displayName ?? result.name)?", isPresented: $showUninstallAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Uninstall", role: .destructive) { performUninstall() }
        } message: {
            Text("This will completely uninstall \(result.displayName ?? result.name) and remove all associated files. This action cannot be undone.")
        }
    }

    // MARK: - Helper Functions

    private func performInstall() {
        Task { @MainActor in
            guard installation.canInstall else { return }
            isInstalling = true
            defer { isInstalling = false }

            do {
                try await HomebrewController.shared.installPackage(name: result.name, cask: isCask)

                // Targeted refresh - only update this newly installed package (much faster than full scan)
                await brewManager.refreshSpecificPackages([result.packageID])

                // Refresh AppState.sortedApps to include newly installed GUI app (casks only)
                if isCask {
                    await loadAndAddCaskApp(caskName: result.name)
                }
            } catch {
                printOS("Error installing package \(result.name): \(error)")
            }
        }
    }

    private func performUpdate() {
        Task { @MainActor in
            guard installedPackage != nil else { return }
            isInstalling = true
            defer { isInstalling = false }

            do {
                // Check if formula is pinned before updating
                let wasPinned = isPinned

                // If pinned, unpin before updating
                if wasPinned {
                    try await HomebrewController.shared.unpinPackage(name: result.name)
                }

                guard installedPackage != nil else { return }
                // Perform the update
                var updateSucceeded = false
                do {
                    try await HomebrewController.shared.upgradePackage(name: result.name, cask: isCask)
                    updateSucceeded = true
                } catch {
                    // Re-pin if update failed and package was originally pinned
                    if wasPinned && installedPackage != nil {
                        try? await HomebrewController.shared.pinPackage(name: result.name)
                    }
                    throw error  // Re-throw to be caught by outer catch
                }

                // Re-pin at new version if update succeeded and was originally pinned
                if wasPinned && updateSucceeded && installedPackage != nil {
                    try await HomebrewController.shared.pinPackage(name: result.name)
                }

                // Targeted refresh - only update this specific package (much faster than full scan)
                await brewManager.refreshSpecificPackages([result.packageID])

                // Refresh AppState.sortedApps to reflect updated version (casks only)
                if isCask {
                    await loadAndUpdateCaskApp(caskName: result.name)
                }
            } catch {
                printOS("Error updating package \(result.name): \(error)")
            }
        }
    }

    private func performUninstall() {
        Task { @MainActor in
            guard let installed = installedPackage else { return }
            let receipt = BrewReceipt(installed)
            isUninstalling = true
            defer { isUninstalling = false }

            do {
                try await HomebrewUninstaller.shared.uninstallPackage(name: result.name, cask: isCask, zap: true)

                if installedPackage.map(BrewReceipt.init) == receipt {
                    brewManager.removeInstalledPackage(result.packageID)
                }
                if isCask {
                    // Refresh AppState.sortedApps to remove uninstalled app (casks only)
                    let folderPaths = await MainActor.run { FolderSettingsManager.shared.folderPaths }

                    invalidateCaskLookupCache()

                    await loadAppsAsync(folderPaths: folderPaths, useStreaming: false)
                }
            } catch let error as HomebrewError {
                handleBrewUninstallError(error, package: result, receipt: receipt, brewManager: brewManager)
            } catch {
                printOS("Error uninstalling package \(result.name): \(error)")
            }
        }
    }
}

// MARK: - Package Details Drawer

struct PackageDetailsDrawer: View {
    let package: HomebrewSearchResult
    let isCask: Bool

    @EnvironmentObject var brewManager: HomebrewManager
    @Environment(\.colorScheme) var colorScheme
    @State private var analytics: HomebrewAnalytics?
    @State private var attempt = 0
    @State private var loadFailed = false
    @State private var isLoadingFullPackageInfo: Bool = false
    @State private var isInstalling: Bool = false
    @State private var showInstallAlert: Bool = false
    @State private var packageDetails: PackageDetailsType?  // Type-safe package details

    private var installation: BrewInstallation { package.installation(in: brewManager) }
    private var isAlreadyInstalled: Bool { installation.package != nil }

    private var isOfficial: Bool {
        BrewInstallation.source(name: package.name, isCask: isCask, tap: package.tap)
            == (isCask ? "homebrew/cask" : "homebrew/core")
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isOfficial || installation.hasConflict || loadFailed {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        PackageHeading(
                            name: package.name,
                            displayName: package.caskName?.joined(separator: ", ") ?? package.displayName,
                            version: package.version,
                            autoUpdates: package.autoUpdates == true
                        )
                        if let tap = package.tap { Text(verbatim: tap).foregroundStyle(ThemeColors.metadataLabel) }
                        if let description = package.description { Text(verbatim: description) }
                        if installation.hasConflict {
                            BrewSourceNotice()
                        } else if loadFailed {
                            Label("Couldn’t load package details.", systemImage: "exclamationmark.triangle")
                            Button("Retry") { attempt += 1 }
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                }
            } else if isLoadingFullPackageInfo || packageDetails == nil {
                ProgressView("Loading package details...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let packageDetails = packageDetails {
                // Render type-safe package details
                switch packageDetails {
                case .formula(let formula):
                    FormulaDetailsView(
                        formula: formula,
                        analytics: analytics,
                        isInstalling: $isInstalling,
                        isAlreadyInstalled: isAlreadyInstalled,
                        showInstallAlert: $showInstallAlert,
                        brewManager: brewManager,
                        colorScheme: colorScheme
                    )
                case .cask(let cask):
                    CaskDetailsView(
                        cask: cask,
                        analytics: analytics,
                        isInstalling: $isInstalling,
                        isAlreadyInstalled: isAlreadyInstalled,
                        showInstallAlert: $showInstallAlert,
                        brewManager: brewManager,
                        colorScheme: colorScheme
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: installation.hasConflict ? nil : attempt) {
            guard isOfficial, !installation.hasConflict, let name = package.name.split(separator: "/").last else { return }
            loadFailed = false
            isLoadingFullPackageInfo = true
            defer { isLoadingFullPackageInfo = false }
            do {
                try await Task.sleep(for: .milliseconds(150))
                let (details, stats) = try await HomebrewController.shared.getPackageDetails(
                    name: String(name), cask: isCask
                )
                try Task.checkCancellation()
                analytics = stats
                packageDetails = details
            } catch {
                guard !Task.isCancelled else { return }
                loadFailed = true
            }
        }
    }
}

// MARK: - Formula Details View

struct FormulaDetailsView: View {
    let formula: FormulaDetails
    let analytics: HomebrewAnalytics?
    @Binding var isInstalling: Bool
    let isAlreadyInstalled: Bool
    @Binding var showInstallAlert: Bool
    let brewManager: HomebrewManager
    let colorScheme: ColorScheme

    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false

    @State private var fileCount: Int?
    @State private var totalSize: Int64?

    private var installedFormula: InstalledPackage? {
        guard isAlreadyInstalled else { return nil }
        return BrewInstallation.resolve(name: formula.name, isCask: false, tap: formula.tap, in: brewManager).package
    }

    var body: some View {
        let installed = installedFormula
        ScrollView(.vertical, showsIndicators: scrollIndicators) {
            VStack(alignment: .leading, spacing: 16) {
                PackageHeading(
                    name: formula.name, displayName: nil, version: formula.version, pinned: installed?.isPinned == true
                )

                // Deprecation/Disable warnings
                if formula.isDeprecated || formula.isDisabled {
                    DeprecationDisableWarning(
                        isDeprecated: formula.isDeprecated,
                        deprecationReason: formula.deprecationReason,
                        deprecationDate: formula.deprecationDate,
                        isDisabled: formula.isDisabled,
                        disableReason: formula.disableReason,
                        disableDate: formula.disableDate
                    )
                }

                // Replacement suggestions
                ReplacementSuggestionsSection(
                    deprecationReplacementFormula: formula.deprecationReplacementFormula,
                    deprecationReplacementCask: formula.deprecationReplacementCask,
                    disableReplacementFormula: formula.disableReplacementFormula,
                    disableReplacementCask: formula.disableReplacementCask,
                    brewManager: brewManager,
                    colorScheme: colorScheme
                )

                // Analytics
                if let analytics = analytics {
                    AnalyticsSection(analytics: analytics)
                }

                Divider()

                // Service info
                if let service = formula.service {
                    ServiceInfoSection(service: service, colorScheme: colorScheme)
                }

                // Basic info
                FormulaDetailsSectionView(
                    formula: formula,
                    fileCount: fileCount,
                    totalSize: totalSize,
                    colorScheme: colorScheme
                )

                // Dependencies
                if (formula.dependencies != nil && !formula.dependencies!.isEmpty) ||
                   (formula.buildDependencies != nil && !formula.buildDependencies!.isEmpty) {
                    DependenciesSection(
                        runtimeDeps: formula.dependencies ?? [],
                        buildDeps: formula.buildDependencies ?? [],
                        installedFormulae: brewManager.installedFormulae.map { $0.name },
                        colorScheme: colorScheme
                    )
                }

                // Caveats
                if let caveats = formula.caveats {
                    CaveatsSection(caveats: caveats, colorScheme: colorScheme)
                }
            }
            .padding()
        }
        .scrollIndicators(scrollIndicators ? .automatic : .never)
        .task(id: installed.map(BrewReceipt.init)) {
            fileCount = nil
            totalSize = nil
            guard let installed, let version = installed.version else { return }
            let path = "\(HomebrewController.shared.brewPrefix)/Cellar/\(formula.name)/\(version)"
            guard let stats = await Self.installationStats(at: path), !Task.isCancelled,
                  installedFormula.map(BrewReceipt.init) == BrewReceipt(installed) else { return }
            fileCount = stats.count
            totalSize = stats.bytes
        }

        // Install button pinned to bottom
        InstallButtonSection(
            packageName: formula.name,
            isCask: false,
            isInstalling: $isInstalling,
            isAlreadyInstalled: isAlreadyInstalled,
            showInstallAlert: $showInstallAlert,
            brewManager: brewManager
        )
    }

    // Directory enumeration must not block keyboard navigation through the package list.
    private nonisolated static func installationStats(at path: String) async -> (count: Int, bytes: Int64)? {
        guard !Task.isCancelled, let entries = FileManager.default.enumerator(atPath: path) else { return nil }
        var count = 0
        var bytes: Int64 = 0
        while entries.nextObject() != nil {
            guard !Task.isCancelled else { return nil }
            count += 1
            if let size = entries.fileAttributes?[.size] as? Int64 { bytes += size }
        }
        return (count, bytes)
    }
}

// MARK: - Cask Details View

struct CaskDetailsView: View {
    let cask: CaskDetails
    let analytics: HomebrewAnalytics?
    @Binding var isInstalling: Bool
    let isAlreadyInstalled: Bool
    @Binding var showInstallAlert: Bool
    let brewManager: HomebrewManager
    let colorScheme: ColorScheme

    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: scrollIndicators) {
            VStack(alignment: .leading, spacing: 16) {
                PackageHeading(
                    name: cask.name, displayName: cask.caskName?.joined(separator: ", "),
                    version: cask.version, autoUpdates: cask.autoUpdates == true
                )

                // Deprecation/Disable warnings
                if cask.isDeprecated || cask.isDisabled {
                    DeprecationDisableWarning(
                        isDeprecated: cask.isDeprecated,
                        deprecationReason: cask.deprecationReason,
                        deprecationDate: cask.deprecationDate,
                        isDisabled: cask.isDisabled,
                        disableReason: cask.disableReason,
                        disableDate: cask.disableDate
                    )
                }

                // Replacement suggestions
                ReplacementSuggestionsSection(
                    deprecationReplacementFormula: cask.deprecationReplacementFormula,
                    deprecationReplacementCask: cask.deprecationReplacementCask,
                    disableReplacementFormula: cask.disableReplacementFormula,
                    disableReplacementCask: cask.disableReplacementCask,
                    brewManager: brewManager,
                    colorScheme: colorScheme
                )

                // System requirements
                SystemRequirementsSection(
                    minimumMacOSVersion: cask.minimumMacOSVersion,
                    architectureRequirement: cask.architectureRequirement,
                    colorScheme: colorScheme
                )

                // Analytics
                if let analytics = analytics {
                    AnalyticsSection(analytics: analytics)
                }

                Divider()

                // Basic info
                CaskDetailsSectionView(cask: cask, colorScheme: colorScheme)

                // Dependencies (formula dependencies for casks)
                if let dependencies = cask.dependencies, !dependencies.isEmpty {
                    DependenciesSection(
                        runtimeDeps: dependencies,
                        buildDeps: [],
                        installedFormulae: brewManager.installedFormulae.map { $0.name },
                        colorScheme: colorScheme
                    )
                }

                // Caveats
                if let caveats = cask.caveats {
                    CaveatsSection(caveats: caveats, colorScheme: colorScheme)
                }
            }
            .padding()
        }
        .scrollIndicators(scrollIndicators ? .automatic : .never)

        // Install button pinned to bottom
        InstallButtonSection(
            packageName: cask.name,
            isCask: true,
            isInstalling: $isInstalling,
            isAlreadyInstalled: isAlreadyInstalled,
            showInstallAlert: $showInstallAlert,
            brewManager: brewManager
        )
    }
}

// MARK: - Package Header Section

private struct PackageHeading: View {
    let name: String
    let displayName: String?
    let version: String?
    var pinned = false
    var autoUpdates = false

    var body: some View {
        let title = displayName.flatMap { $0.isEmpty ? nil : $0 } ?? name
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if title != name {
                Text(verbatim: name)
            }
            if let version, !version.isEmpty {
                Text("Version \(version)").foregroundStyle(ThemeColors.metadataLabel)
            }
            if pinned { Label("Version pinned", systemImage: "pin.fill") }
            if autoUpdates { Label("Auto Update", systemImage: "arrow.triangle.2.circlepath") }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Deprecation Warning Banner

struct DeprecationWarningBanner: View {
    let deprecated: Bool
    let reason: String?
    let disableDate: String?
    let colorScheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                Text("DEPRECATED")
                    .fontWeight(.bold)
            }
            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

            if let reason = reason {
                Text("Reason: \(formatReason(reason))")
                    .font(.caption)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
            }

            if let date = disableDate {
                Text("Will be disabled on \(date)")
                    .font(.caption)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.8))
        .cornerRadius(8)
    }

    func formatReason(_ reason: String) -> String {
        switch reason {
        case "fails_gatekeeper_check":
            return "Does not pass macOS Gatekeeper check"
        default:
            return reason.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

// MARK: - Analytics Section

private struct AnalyticsSection: View {
    let analytics: HomebrewAnalytics

    var body: some View {
        if analytics.install365d != nil || analytics.install90d != nil || analytics.install30d != nil {
            VStack(alignment: .leading, spacing: 6) {
                Text("Install count")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if let count = analytics.install365d { LabeledContent("365 days", value: count, format: .number) }
                if let count = analytics.install90d { LabeledContent("90 days", value: count, format: .number) }
                if let count = analytics.install30d { LabeledContent("30 days", value: count, format: .number) }
            }
            .monospacedDigit()
        }
    }
}

// MARK: - Details Section

struct DetailsSectionView: View {
    let package: HomebrewSearchResult
    let isCask: Bool
    let colorScheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Description (only if present)
            if let description = package.description {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Description")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
            }

            // Homepage (only if present)
            if let homepage = package.homepage, let url = URL(string: homepage) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Homepage")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Link(homepage, destination: url)
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                }
            }

            // License (only if present)
            if let license = package.license {
                DetailRow(label: "License", value: license)
            }

            // Tap (only if present)
            if let tap = package.tap {
                DetailRow(label: "Package source", value: tap)
            }

            // Deprecated warning
            if package.isDeprecated {
                VStack(alignment: .leading, spacing: 4) {
                    Text("⚠️ Deprecated")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    if let reason = package.deprecationReason {
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    }
                    if let date = package.deprecationDate {
                        Text("Since: \(date)")
                            .font(.caption2)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    }
                }
                .padding()
                .background(Color.orange.opacity(0.1))
                .cornerRadius(8)
            }

            // Disabled warning
            if package.isDisabled {
                VStack(alignment: .leading, spacing: 4) {
                    Text("🚫 Disabled")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    if let reason = package.disableReason {
                        Text(reason)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    }
                    if let date = package.disableDate {
                        Text("Since: \(date)")
                            .font(.caption2)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    }
                }
                .padding()
                .background(Color.red.opacity(0.1))
                .cornerRadius(8)
            }

            // Installation type (formulae only, only if present)
            if !isCask, let isBottled = package.isBottled {
                DetailRow(
                    label: "Installation",
                    value: isBottled ? "Bottled (pre-built binary)" : "From source"
                )
            }

            // Keg-only (formulae only)
            if !isCask {
                if let isKegOnly = package.isKegOnly, isKegOnly {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("🔒 Keg-Only")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                        Text(package.kegOnlyReason ?? "Not symlinked to Homebrew prefix")
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    }
                    .padding()
                    .background(Color.blue.opacity(0.1))
                    .cornerRadius(8)
                }
            }

            // Requirements (only if present)
            if !isCask, let requirements = package.requirements {
                DetailRow(label: "Requirements", value: requirements)
            }

            // Conflicts (only if present)
            if let conflicts = package.conflictsWith, !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("⚠️ Conflicts With")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    Text(conflicts.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
                .padding()
                .background(Color.yellow.opacity(0.1))
                .cornerRadius(8)
            }

            // Artifacts (only if present)
            if isCask, let artifacts = package.artifacts, !artifacts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Artifacts")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    ForEach(artifacts, id: \.self) { artifact in
                        Text(verbatim: "• \(artifact)")
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    }
                }
            }

            // Aliases (only if present)
            if !isCask, let aliases = package.aliases, !aliases.isEmpty {
                DetailRow(
                    label: "Aliases",
                    value: aliases.joined(separator: ", ")
                )
            }

            // Versioned formulae (only if present)
            if !isCask, let versionedFormulae = package.versionedFormulae, !versionedFormulae.isEmpty {
                DetailRow(
                    label: "Other Versions",
                    value: versionedFormulae.joined(separator: ", ")
                )
            }

            // Optional dependencies (formulae only)
            if !isCask, let optionalDeps = package.optionalDependencies, !optionalDeps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Optional Dependencies")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Text(optionalDeps.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
            }

            // Recommended dependencies (formulae only)
            if !isCask, let recommendedDeps = package.recommendedDependencies, !recommendedDeps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recommended Dependencies")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Text(recommendedDeps.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
            }

            // Uses from macOS (formulae only)
            if !isCask, let usesFromMacos = package.usesFromMacos, !usesFromMacos.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Uses from macOS")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Text(usesFromMacos.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
            }

            // Download URL (casks only)
            if isCask, let url = package.url {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Download URL")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    if let urlObj = URL(string: url) {
                        Link(url, destination: urlObj)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(url)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            // Appcast URL (casks only)
            if isCask, let appcast = package.appcast {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Appcast URL")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    if let urlObj = URL(string: appcast) {
                        Link(appcast, destination: urlObj)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(appcast)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }
}

// MARK: - Dependencies Section

struct DependenciesSection: View {
    let runtimeDeps: [String]
    let buildDeps: [String]
    let installedFormulae: [String]
    let colorScheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Dependencies")
                .font(.caption)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)

            if !runtimeDeps.isEmpty {
                if !buildDeps.isEmpty {
                    Text("Runtime:")
                        .font(.caption2)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                        .padding(.leading, 8)
                }

                ForEach(runtimeDeps, id: \.self) { dep in
                    HStack(spacing: 4) {
                        Text(verbatim: "•")
                        Text(dep)
                        if installedFormulae.contains(dep) {
                            Text(verbatim: "✓")
                                .foregroundStyle(.green)
                        } else {
                            Text(verbatim: "✗")
                                .foregroundStyle(.red)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    .padding(.leading, 8)
                }
            }

            if !buildDeps.isEmpty {
                Text("Build only:")
                    .font(.caption2)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    .padding(.leading, 8)
                    .padding(.top, 4)

                ForEach(buildDeps, id: \.self) { dep in
                    HStack(spacing: 4) {
                        Text(verbatim: "•")
                        Text(dep)
                        if installedFormulae.contains(dep) {
                            Text(verbatim: "✓")
                                .foregroundStyle(.green)
                        } else {
                            Text(verbatim: "✗")
                                .foregroundStyle(.red)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    .padding(.leading, 8)
                }
            }
        }
    }
}

// MARK: - Caveats Section

struct CaveatsSection: View {
    let caveats: String
    let colorScheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Notes")
                .font(.caption)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
            Text(caveats)
                .font(.caption)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
        }
    }
}

// MARK: - Install Button Section

// MARK: - Detail Row Helper

struct DetailRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).foregroundStyle(ThemeColors.metadataLabel)
            Text(verbatim: value).textSelection(.enabled)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Installed Info Section

struct InstalledInfoSection: View {
    let packageInfo: HomebrewPackageInfo
    let colorScheme: ColorScheme

    private var sizeText: String {
        if let sizeInBytes = packageInfo.sizeInBytes {
            return packageInfo.formattedSize(size: sizeInBytes)
        } else if let path = packageInfo.installedPath,
                  let dirSize = directorySize(at: path) {
            let formatter = ByteCountFormatter()
            formatter.allowsNonnumericFormatting = false
            formatter.countStyle = .file
            return formatter.string(fromByteCount: dirSize)
        }
        return "size unknown"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("✅ Installed")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

            if let path = packageInfo.installedPath, let count = packageInfo.fileCount {
                Text(verbatim: "\(path) (\(count) file\(count == 1 ? "" : "s"), \(sizeText))")
                    .font(.caption2)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    .textSelection(.enabled)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.1))
        .cornerRadius(8)
    }

    private func directorySize(at path: String) -> Int64? {
        guard let enumerator = FileManager.default.enumerator(atPath: path) else {
            return nil
        }

        var totalSize: Int64 = 0
        let basePath = path

        while let file = enumerator.nextObject() as? String {
            let filePath = (basePath as NSString).appendingPathComponent(file)
            if let attributes = try? FileManager.default.attributesOfItem(atPath: filePath),
               let fileSize = attributes[.size] as? Int64 {
                totalSize += fileSize
            }
        }

        return totalSize > 0 ? totalSize : nil
    }
}

// MARK: - New Sections for Type-Safe Models

// Combined Deprecation/Disable Warning
struct DeprecationDisableWarning: View {
    let isDeprecated: Bool
    let deprecationReason: String?
    let deprecationDate: String?
    let isDisabled: Bool
    let disableReason: String?
    let disableDate: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isDeprecated {
                Label("DEPRECATED", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                if let reason = deprecationReason { Text("Reason: \(reason)") }
                if let date = deprecationDate { Text("Since: \(date)") }
            }
            if isDisabled {
                Label("DISABLED", systemImage: "xmark.circle.fill")
                    .font(.headline)
                if let reason = disableReason { Text("Reason: \(reason)") }
                if let date = disableDate { Text("Since: \(date)") }
            }
        }
        .font(.callout)
        .textSelection(.enabled)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((isDisabled ? Color.red : Color.orange).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

// Replacement Suggestions Section
struct ReplacementSuggestionsSection: View {
    let deprecationReplacementFormula: String?
    let deprecationReplacementCask: String?
    let disableReplacementFormula: String?
    let disableReplacementCask: String?
    let brewManager: HomebrewManager
    let colorScheme: ColorScheme

    private var hasReplacements: Bool {
        deprecationReplacementFormula != nil || deprecationReplacementCask != nil ||
        disableReplacementFormula != nil || disableReplacementCask != nil
    }

    var body: some View {
        if hasReplacements {
            VStack(alignment: .leading, spacing: 8) {
                Text("📦 Recommended Replacements")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

                VStack(alignment: .leading, spacing: 4) {
                    if let formula = deprecationReplacementFormula ?? disableReplacementFormula {
                        ReplacementButton(name: formula, isCask: false, brewManager: brewManager, colorScheme: colorScheme)
                    }

                    if let cask = deprecationReplacementCask ?? disableReplacementCask {
                        ReplacementButton(name: cask, isCask: true, brewManager: brewManager, colorScheme: colorScheme)
                    }
                }
            }
            .padding()
            .background(ThemeColors.shared(for: colorScheme).accent.opacity(0.1))
            .cornerRadius(8)
        }
    }
}

struct ReplacementButton: View {
    let name: String
    let isCask: Bool
    let brewManager: HomebrewManager
    let colorScheme: ColorScheme
    @State private var isInstalling = false

    private var hasConflict: Bool {
        BrewInstallation.resolve(name: name, isCask: isCask, in: brewManager).hasConflict
    }

    var body: some View {
        Button {
            Task { @MainActor in
                guard !hasConflict else { return }
                isInstalling = true
                defer { isInstalling = false }

                do {
                    try await HomebrewController.shared.installPackage(name: name, cask: isCask)

                    // Targeted refresh - only update this newly installed package (much faster than full scan)
                    await brewManager.refreshSpecificPackages([HomebrewPackageID(name: name, isCask: isCask)])
                } catch {
                    printOS("Failed to install replacement \(name): \(error)")
                }
            }
        } label: {
            HStack(spacing: 6) {
                if isInstalling {
                    ProgressView()
                        .scaleEffect(0.7)
                } else {
                    Image(systemName: "arrow.down.circle.fill")
                }
                Text("Install \(name)")
                Text(verbatim: "(\(isCask ? "cask" : "formula"))")
                    .font(.caption2)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
            }
            .font(.caption)
            .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
        }
        .buttonStyle(.plain)
        .disabled(isInstalling || hasConflict)
        if hasConflict { BrewSourceNotice() }
    }
}

// System Requirements Section (Casks)
struct SystemRequirementsSection: View {
    let minimumMacOSVersion: String?
    let architectureRequirement: ArchRequirement?
    let colorScheme: ColorScheme

    private var hasRequirements: Bool {
        minimumMacOSVersion != nil || architectureRequirement != nil
    }

    var body: some View {
        if hasRequirements {
            VStack(alignment: .leading, spacing: 8) {
                Text("💻 System Requirements")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

                VStack(alignment: .leading, spacing: 4) {
                    if let macOSVersion = minimumMacOSVersion {
                        HStack(spacing: 4) {
                            Text(verbatim: "•")
                            Text(verbatim: "macOS: \(macOSVersion)")
                        }
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    }

                    if let arch = architectureRequirement {
                        HStack(spacing: 4) {
                            Text(verbatim: "•")
                            Text("Architecture: \(arch.displayName)")
                        }
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    }
                }
            }
            .padding()
            .background(Color.blue.opacity(0.1))
            .cornerRadius(8)
        }
    }
}

// Service Info Section (Formulae)
struct ServiceInfoSection: View {
    let service: ServiceInfo
    let colorScheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("⚙️ Service/Daemon")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

            VStack(alignment: .leading, spacing: 4) {
                if let run = service.run, !run.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Run Command:")
                            .font(.caption2)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                        Text(run.joined(separator: " "))
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    }
                }

                if let runType = service.runType {
                    HStack(spacing: 4) {
                        Text(verbatim: "•")
                        Text("Run Type: \(runType)")
                    }
                    .font(.caption)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }

                if let workingDir = service.workingDir {
                    HStack(spacing: 4) {
                        Text(verbatim: "•")
                        Text("Working Directory: \(workingDir)")
                    }
                    .font(.caption)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }

                if let keepAlive = service.keepAlive, keepAlive {
                    HStack(spacing: 4) {
                        Text(verbatim: "•")
                        Text("Keep Alive: Always")
                    }
                    .font(.caption)
                    .foregroundStyle(.green)
                }
            }
        }
        .padding()
        .background(Color.purple.opacity(0.1))
        .cornerRadius(8)
    }
}

// Formula-specific details section
struct FormulaDetailsSectionView: View {
    let formula: FormulaDetails
    let fileCount: Int?
    let totalSize: Int64?
    let colorScheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Description
            if let description = formula.description {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Description")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
            }

            // Homepage
            if let homepage = formula.homepage, let url = URL(string: homepage) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Homepage")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Link(homepage, destination: url)
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                }
            }

            // License
            if let license = formula.license {
                DetailRow(label: "License", value: license)
            }

            // Tap
            if let tap = formula.tap {
                DetailRow(label: "Package source", value: tap)
            }

            // Installation type
            if let isBottled = formula.isBottled {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Installation")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(isBottled ? "Bottled (pre-built binary)" : "From source")
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

                        // Show file count and size if available
                        if let count = fileCount, let size = totalSize {
                            Text(installationSizeText(count: count, size: size))
                                .font(.caption)
                                .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                        }
                    }
                }
            }

            // Keg-only
            if let isKegOnly = formula.isKegOnly, isKegOnly {
                VStack(alignment: .leading, spacing: 4) {
                    Text("🔒 Keg-Only")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    Text(formula.kegOnlyReason ?? "Not symlinked to Homebrew prefix")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                }
                .padding()
                .background(Color.blue.opacity(0.1))
                .cornerRadius(8)
            }

            // Requirements
            if let requirements = formula.requirements {
                DetailRow(label: "Requirements", value: requirements)
            }

            // Conflicts
            if let conflicts = formula.conflictsWith, !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("⚠️ Conflicts With")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

                    if let reasons = formula.conflictsWithReasons, reasons.count == conflicts.count {
                        // Show conflicts with their reasons
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(zip(conflicts, reasons)), id: \.0) { conflict, reason in
                                Text(verbatim: "\(conflict): \(reason)")
                                    .font(.caption)
                                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                            }
                        }
                    } else {
                        // No reasons available, just show conflicts
                        Text(conflicts.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    }
                }
                .padding()
                .background(Color.yellow.opacity(0.1))
                .cornerRadius(8)
            }

            // Aliases
            if let aliases = formula.aliases, !aliases.isEmpty {
                DetailRow(
                    label: "Aliases",
                    value: aliases.joined(separator: ", ")
                )
            }

            // Versioned formulae
            if let versionedFormulae = formula.versionedFormulae, !versionedFormulae.isEmpty {
                DetailRow(
                    label: "Other Versions",
                    value: versionedFormulae.joined(separator: ", ")
                )
            }

            // Optional dependencies
            if let optionalDeps = formula.optionalDependencies, !optionalDeps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Optional Dependencies")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Text(optionalDeps.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
            }

            // Recommended dependencies
            if let recommendedDeps = formula.recommendedDependencies, !recommendedDeps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recommended Dependencies")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Text(recommendedDeps.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
            }

            // Uses from macOS
            if let usesFromMacos = formula.usesFromMacos, !usesFromMacos.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Uses from macOS")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Text(usesFromMacos.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
            }
        }
    }

    private func installationSizeText(count: Int, size: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowsNonnumericFormatting = false
        formatter.countStyle = .file
        let sizeString = formatter.string(fromByteCount: size)
        return "(\(count) files, \(sizeString))"
    }
}

// Cask-specific details section
struct CaskDetailsSectionView: View {
    let cask: CaskDetails
    let colorScheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Description
            if let description = cask.description {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Description")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Text(description)
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                }
            }

            // Homepage
            if let homepage = cask.homepage, let url = URL(string: homepage) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Homepage")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    Link(homepage, destination: url)
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                }
            }

            // License
            if let license = cask.license {
                DetailRow(label: "License", value: license)
            }

            // Tap
            if let tap = cask.tap {
                DetailRow(label: "Package source", value: tap)
            }

            // Conflicts
            if let conflicts = cask.conflictsWith, !conflicts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("⚠️ Conflicts With")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

                    if let reasons = cask.conflictsWithReasons, reasons.count == conflicts.count {
                        // Show conflicts with their reasons
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(zip(conflicts, reasons)), id: \.0) { conflict, reason in
                                Text(verbatim: "\(conflict): \(reason)")
                                    .font(.caption)
                                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                            }
                        }
                    } else {
                        // No reasons available, just show conflicts
                        Text(conflicts.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    }
                }
                .padding()
                .background(Color.yellow.opacity(0.1))
                .cornerRadius(8)
            }

            // Artifacts
            if let artifacts = cask.artifacts, !artifacts.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Artifacts")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    ForEach(artifacts, id: \.self) { artifact in
                        Text(verbatim: "• \(artifact)")
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    }
                }
            }

            // Download URL
            if let url = cask.url {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Download URL")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    if let urlObj = URL(string: url) {
                        Link(url, destination: urlObj)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(url)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            // Appcast URL
            if let appcast = cask.appcast {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Appcast URL")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    if let urlObj = URL(string: appcast) {
                        Link(appcast, destination: urlObj)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(appcast)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }
}

// Updated InstallButtonSection to accept packageName instead of package object
struct InstallButtonSection: View {
    let packageName: String
    let isCask: Bool
    @Binding var isInstalling: Bool
    let isAlreadyInstalled: Bool
    @Binding var showInstallAlert: Bool
    let brewManager: HomebrewManager

    var body: some View {
        Group {
            if isInstalling {
                ProgressView("Installing...").controlSize(.small)
            } else if isAlreadyInstalled {
                Label("Installed", systemImage: "checkmark.circle")
            } else {
                Button("Install") { showInstallAlert = true }
                    .buttonStyle(.borderedProminent)
                    .accessibilityValue(Text(verbatim: packageName))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.bar)
        .alert("Install \(packageName)?", isPresented: $showInstallAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Install") {
                Task { @MainActor in
                    guard BrewInstallation.resolve(name: packageName, isCask: isCask, in: brewManager).canInstall else { return }
                    isInstalling = true
                    defer { isInstalling = false }

                    do {
                        try await HomebrewController.shared.installPackage(name: packageName, cask: isCask)

                        // Targeted refresh - only update this newly installed package (much faster than full scan)
                        await brewManager.refreshSpecificPackages([HomebrewPackageID(name: packageName, isCask: isCask)])

                        // Refresh AppState.sortedApps to include newly installed GUI app (casks only)
                        if isCask {
                            await loadAndAddCaskApp(caskName: packageName)
                        }
                    } catch {
                        printOS("Error installing package \(packageName): \(error)")
                    }
                }
            }
        } message: {
            Text("This will install \(packageName) using Homebrew. This may take several minutes.")
        }
    }
}

// MARK: - Helper Functions

/// Find AppInfo matching the given cask identifier
/// Used for optimized bundle flushing after Homebrew operations
fileprivate func findAppByCask(_ caskName: String) -> AppInfo? {
    let shortName = caskName.components(separatedBy: "/").last ?? caskName

    return AppState.shared.sortedApps.first(where: { appInfo in
        appInfo.cask == caskName || appInfo.cask == shortName
    })
}

/// Load a newly installed cask app from Caskroom and add it to sortedApps
/// Used after installing new casks to sync AppState without full rescan
fileprivate func loadAndAddCaskApp(caskName: String) async {
    let brewPrefix = HomebrewController.shared.brewPrefix
    let caskroomPath = "\(brewPrefix)/Caskroom/\(caskName)"
    let globPattern = "\(caskroomPath)/*/*.app"

    // Find the app symlink in Caskroom using glob
    var globResult = glob_t()
    defer { globfree(&globResult) }

    guard glob(globPattern, 0, nil, &globResult) == 0 else {
        printOS("No app found in Caskroom for cask: \(caskName)")
        return
    }

    guard globResult.gl_pathc > 0,
          let cPath = globResult.gl_pathv[0],
          let symlinkPath = String(validatingUTF8: cPath) else {
        printOS("No valid app path found for cask: \(caskName)")
        return
    }

    // Resolve symlink to get real path in /Applications
    let realPath = URL(fileURLWithPath: symlinkPath).resolvingSymlinksInPath()

    // Load app info from real path
    guard let appInfo = AppInfoFetcher.getAppInfo(atPath: realPath) else {
        printOS("Failed to load app info for: \(realPath.path)")
        return
    }

    // Add to sortedApps array and re-sort
    await MainActor.run {
        AppState.shared.sortedApps.append(appInfo)
        AppState.shared.sortedApps.sort { $0.appName < $1.appName }
        invalidateCaskLookupCache()
    }
}

/// Load an upgraded cask app from Caskroom and update it in sortedApps
/// Used after upgrading existing casks to sync AppState with new version
fileprivate func loadAndUpdateCaskApp(caskName: String) async {
    let brewPrefix = HomebrewController.shared.brewPrefix
    let caskroomPath = "\(brewPrefix)/Caskroom/\(caskName)"
    let globPattern = "\(caskroomPath)/*/*.app"

    // Find the app symlink in Caskroom using glob
    var globResult = glob_t()
    defer { globfree(&globResult) }

    guard glob(globPattern, 0, nil, &globResult) == 0 else {
        printOS("No app found in Caskroom for cask: \(caskName)")
        return
    }

    guard globResult.gl_pathc > 0,
          let cPath = globResult.gl_pathv[0],
          let symlinkPath = String(validatingUTF8: cPath) else {
        printOS("No valid app path found for cask: \(caskName)")
        return
    }

    // Resolve symlink to get real path in /Applications
    let realPath = URL(fileURLWithPath: symlinkPath).resolvingSymlinksInPath()

    // Load app info from real path with updated version
    guard let newAppInfo = AppInfoFetcher.getAppInfo(atPath: realPath) else {
        printOS("Failed to load app info for: \(realPath.path)")
        return
    }

    // Replace existing entry in sortedApps array and re-sort
    await MainActor.run {
        if let index = AppState.shared.sortedApps.firstIndex(where: { $0.bundleIdentifier == newAppInfo.bundleIdentifier }) {
            AppState.shared.sortedApps[index] = newAppInfo
        } else {
            // Fallback: if not found, just append (shouldn't happen for upgrades)
            AppState.shared.sortedApps.append(newAppInfo)
        }
        AppState.shared.sortedApps.sort { $0.appName < $1.appName }
        invalidateCaskLookupCache()
    }
}

// MARK: - Error Handlers (Free Functions)

private func handleBrewInstallError(_ error: HomebrewError, package: HomebrewSearchResult, brewManager: HomebrewManager) {
    let packageName = package.name
    let isCask = package.isCask
    switch error {
    case .appAlreadyExists(_, let path):
        showCustomAlert(
            title: "App Already Exists",
            message: "An app already exists at \(path). Would you like to force install and overwrite it?",
            style: .warning,
            onOk: {
                Task { @MainActor in
                    guard package.installation(in: brewManager).canInstall else { return }
                    do {
                        try await HomebrewController.shared.installPackage(name: packageName, cask: isCask, force: true)
                        await brewManager.refreshSpecificPackages([HomebrewPackageID(name: packageName, isCask: isCask)])
                    } catch {
                        printOS("Error force installing \(packageName): \(error)")
                    }
                }
            }
        )

    case .formulaConflict(_, let conflicts):
        showCustomAlert(
            title: "Formula Conflict",
            message: "Cannot install \(packageName) because it conflicts with: \(conflicts). Would you like to force install anyway?",
            style: .warning,
            onOk: {
                Task { @MainActor in
                    guard package.installation(in: brewManager).canInstall else { return }
                    do {
                        try await HomebrewController.shared.installPackage(name: packageName, cask: isCask, force: true)
                        await brewManager.refreshSpecificPackages([HomebrewPackageID(name: packageName, isCask: isCask)])
                    } catch {
                        printOS("Error force installing \(packageName): \(error)")
                    }
                }
            }
        )

    default:
        showCustomAlert(
            title: "Installation Error",
            message: error.localizedDescription,
            style: .critical
        )
    }
}

private func handleBrewUninstallError(_ error: HomebrewError, package: HomebrewSearchResult, receipt: BrewReceipt, brewManager: HomebrewManager) {
    let packageName = package.name
    let isCask = package.isCask
    switch error {
    case .dependencyConflict(_, let dependents):
        let depList = dependents.joined(separator: ", ")
        showCustomAlert(
            title: "Dependency Conflict",
            message: "Cannot uninstall \(packageName) because it is required by: \(depList). Would you like to uninstall it anyway (ignoring dependencies)?",
            style: .warning,
            onOk: {
                Task { @MainActor in
                    guard package.installation(in: brewManager).package.map(BrewReceipt.init) == receipt else { return }
                    do {
                        try await HomebrewController.shared.uninstallPackage(name: packageName, cask: isCask, ignoreDependencies: true)
                        if package.installation(in: brewManager).package.map(BrewReceipt.init) == receipt {
                            brewManager.removeInstalledPackage(package.packageID)
                        }
                    } catch {
                        printOS("Error uninstalling \(packageName) with --ignore-dependencies: \(error)")
                    }
                }
            }
        )

    default:
        showCustomAlert(
            title: "Uninstall Error",
            message: error.localizedDescription,
            style: .critical
        )
    }
}
