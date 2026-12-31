// Modified for the personal Pear Review build on 2026-12-29.
//
//  PluginsView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 09/29/25.
//

import SwiftUI
import AlinFoundation

enum PluginSortOption: String, CaseIterable {
    case name = "Name"
    case category = "Category"
    case size = "Size"
    case dateModified = "Date Modified"

    var displayName: String {
        String(localized: String.LocalizationValue(rawValue))
    }

    var systemImage: String {
        switch self {
        case .name: return "list.bullet"
        case .category: return "folder.fill"
        case .size: return "arrow.up.arrow.down"
        case .dateModified: return "clock"
        }
    }
}

struct PluginInfo: Identifiable, Hashable, Equatable {
    let name: String
    let path: String

    // Use path as stable ID for proper SwiftUI row reuse
    var id: String { path }
    let category: String
    let isDirectory: Bool
    var size: Int64?  // Optional - calculated lazily on row appear
    let dateModified: Date
    let bundleId: String?
    let customIcon: NSImage?
    var reviewedIdentity: FileReviewIdentity? = nil

    var displayName: String {
        return name
    }

    static func == (lhs: PluginInfo, rhs: PluginInfo) -> Bool {
        return lhs.id == rhs.id &&
               lhs.name == rhs.name &&
               lhs.path == rhs.path &&
               lhs.category == rhs.category &&
               lhs.bundleId == rhs.bundleId
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(name)
        hasher.combine(path)
        hasher.combine(category)
        hasher.combine(bundleId)
    }
}

struct PluginsView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locations: Locations
    @Environment(\.colorScheme) var colorScheme
    @State private var allPlugins: [PluginInfo] = []
    @ObservedObject private var undoHistory = UndoHistoryManager.shared
    private var busy: Bool { appState.isMovingToTrash || undoHistory.isRestoring }

    private func shownIDs(_ plugins: [PluginInfo]) -> Set<String> {
        let hidden = collapsed.wrappedValue
        return Set(plugins.lazy.filter { !hidden.contains($0.category) }.map(\.id))
    }
    @State private var isLoading: Bool = false
    @State private var lastRefreshDate: Date?
    @State private var searchText: String = ""
    @State private var sortOption: PluginSortOption = .name
    @State private var selectedPlugins: Set<String> = []
    @State private var collapsedCategories: Set<String> = []
    @State private var collapsedMatches: Set<String> = []
    private var collapsed: Binding<Set<String>> {
        searchText.isEmpty ? $collapsedCategories : $collapsedMatches
    }
    @State private var cachedSizes: [String: Int64] = [:]  // Cache for lazily calculated sizes, keyed by plugin path
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false
    @AppStorage("settings.interface.animationEnabled") private var animationEnabled: Bool = true

    private var filteredPlugins: [PluginInfo] {
        var filteredList = allPlugins

        if !searchText.isEmpty {
            filteredList = filteredList.filter { plugin in
                plugin.name.localizedCaseInsensitiveContains(searchText) ||
                plugin.path.localizedCaseInsensitiveContains(searchText) ||
                plugin.category.localizedCaseInsensitiveContains(searchText)
            }
        }

        switch sortOption {
        case .name:
            filteredList = filteredList.sorted { first, second in
                return first.name.localizedCaseInsensitiveCompare(second.name) == .orderedAscending
            }
        case .category:
            filteredList = filteredList.sorted { first, second in
                if first.category != second.category {
                    return first.category.localizedCaseInsensitiveCompare(second.category) == .orderedAscending
                }
                return first.name.localizedCaseInsensitiveCompare(second.name) == .orderedAscending
            }
        case .size:
            let sizes = cachedSizes
            filteredList.sort { first, second in
                let a = sizes[first.path] ?? first.size ?? -1
                let b = sizes[second.path] ?? second.size ?? -1
                return a == b ? first.name.localizedStandardCompare(second.name) == .orderedAscending : a > b
            }
        case .dateModified:
            filteredList = filteredList.sorted { $0.dateModified > $1.dateModified }
        }

        return filteredList
    }

    var body: some View {
        let visible = filteredPlugins
        let groupedPlugins = Dictionary(grouping: visible, by: \.category)
        VStack(alignment: .leading, spacing: 0) {
            UtilityListHeader(search: $searchText, lastRefresh: lastRefreshDate) {
                if !visible.isEmpty {
                    Text(visible.count == 1 ? LocalizedStringKey("1 plugin") : "\(visible.count) plugins")
                    if isLoading { ProgressView().controlSize(.small).accessibilityLabel("Loading plugins...") }
                }
            }

            if visible.isEmpty && isLoading {
                ProgressView("Loading plugins...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                if !searchText.isEmpty {
                    VStack(spacing: 10) {
                        Text("No results")
                        if selectedPlugins.isEmpty { Button("Clear Search") { searchText = "" } }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    UtilityListEmptyState(message: "No plugins found", icon: "puzzlepiece.extension",
                                          action: "Refresh", perform: refreshPlugins)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(groupedPlugins.keys.sorted()), id: \.self) { category in
                            if let categoryPlugins = groupedPlugins[category] {
                                GroupBox {
                                    if !collapsed.wrappedValue.contains(category) {
                                        LazyVStack(spacing: 8) {
                                            ForEach(categoryPlugins) { plugin in
                                                pluginRow(plugin)
                                                    .disabled(isLoading || busy)
                                            }
                                        }
                                    }
                                }
                                .groupBoxStyle(.collapsible(
                                    icon: iconForCategory(category),
                                    title: category,
                                    count: categoryPlugins.count,
                                    isCollapsed: collapsed.wrappedValue.contains(category),
                                    onToggle: { toggleCategoryCollapse(for: category) }
                                ))

                            }
                        }
                    }
                }
                .scrollIndicators(scrollIndicators ? .automatic : .never)
            }

        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
        .onChange(of: searchText) { _ in collapsedMatches.removeAll() }
        .onAppear {
            // Start loading plugins immediately but non-blocking
            if allPlugins.isEmpty {
                Task {
                    await refreshPluginsAsync()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("PluginsViewShouldRefresh"))) { _ in
            // Refresh plugins
            Task {
                await refreshPluginsAsync()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !selectedPlugins.isEmpty {
                UtilitySelectionBar(visible: shownIDs(visible), selected: $selectedPlugins, search: $searchText) {
                    Button("Delete \(selectedPlugins.count) Selected", role: .destructive, action: deleteSelectedItems)
                        .disabled(busy || isLoading)
                }
                .disabled(busy)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Sort By", selection: $sortOption) {
                        ForEach(PluginSortOption.allCases, id: \.self) { option in
                            Label(option.displayName, systemImage: option.systemImage).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(sortOption.displayName, systemImage: sortOption.systemImage)
                }
                .labelStyle(.titleAndIcon)
                .help("Sort By")

                Button {
                    refreshPlugins()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh")
                .disabled(isLoading || busy)
            }
            WindowPanels()
        }
    }

    @ViewBuilder
    private func pluginRow(_ plugin: PluginInfo) -> some View {
        let saveSize: (Int64) -> Void = { cachedSizes[plugin.path] = $0 }
        let remove = { removePlugin(plugin) }
        let toggle = { toggleSelection(plugin.id) }
        if plugin.category == "Audio" {
            AudioPluginRowView(
                plugin: plugin, isSelected: selectedPlugins.contains(plugin.id), sortOption: sortOption,
                cachedSize: cachedSizes[plugin.path], onSizeCalculated: saveSize, onRemove: remove,
                onRefresh: refreshPlugins, onToggleSelection: toggle
            )
        } else {
            PluginRowView(
                plugin: plugin, isSelected: selectedPlugins.contains(plugin.id), sortOption: sortOption,
                cachedSize: cachedSizes[plugin.path], onSizeCalculated: saveSize, onRemove: remove,
                onRefresh: refreshPlugins, onToggleSelection: toggle
            )
        }
    }

    // MARK: - Helper Functions

    private func refreshPlugins() {
        Task {
            await refreshPluginsAsync()
        }
    }

    @MainActor
    private func refreshPluginsAsync() async {
        guard !isLoading, !busy else { return }
        GlobalConsoleManager.shared.appendOutput("Refreshing plugins...\n", source: CurrentPage.plugins.title)
        isLoading = true
        allPlugins = []
        selectedPlugins = []
        cachedSizes = [:]

        // Load plugins with incremental updates
        await loadPluginsIncremental()

        await MainActor.run {
            self.lastRefreshDate = Date()
            self.isLoading = false
            GlobalConsoleManager.shared.appendOutput("✓ Loaded \(allPlugins.count) plugins\n", source: CurrentPage.plugins.title)
        }
    }

    private func loadPluginsIncremental() async {
        let fileManager = FileManager.default
        let pluginCategories = locations.plugins.subcategories

        // Process categories concurrently with incremental UI updates
        await withTaskGroup(of: Void.self) { group in

            // Add tasks for each category
            for (category, paths) in pluginCategories {
                group.addTask {
                    await self.processCategory(category: category, paths: paths, fileManager: fileManager)
                }
            }

            // Wait for all categories to complete (no results to collect - processCategory updates UI directly)
            await group.waitForAll()
        }
    }

    nonisolated private func processCategory(category: String, paths: [String], fileManager: FileManager) async {
        var batchBuffer: [PluginInfo] = []
        let batchSize = 20  // Update UI every 20 plugins for smooth incremental loading

        for path in paths {
            // Check if path exists before trying to read it
            guard fileManager.fileExists(atPath: path) else { continue }

            do {
                let contents = try fileManager.contentsOfDirectory(
                    at: URL(fileURLWithPath: path),
                    includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                )

                for itemURL in contents {
                    do {
                        let resourceValues = try itemURL.resourceValues(
                            forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
                        )

                        let isDirectory = resourceValues.isDirectory ?? false
                        // Don't calculate size during initial load - will be lazily calculated on row appear
                        let size: Int64? = nil
                        let dateModified = resourceValues.contentModificationDate ?? Date()
                        let name = itemURL.lastPathComponent

                        // Filter out system files and hidden files
                        if !name.hasPrefix(".") && !name.hasPrefix("~") {
                            // Check if file matches the expected types for this category
                            if shouldIncludeFile(name: name, isDirectory: isDirectory, category: category) {
                                // Bundle ID will be loaded lazily when needed for search
                                let bundleId: String? = nil

                                let plugin = PluginInfo(
                                    name: name,
                                    path: itemURL.path,
                                    category: category,
                                    isDirectory: isDirectory,
                                    size: size,
                                    dateModified: dateModified,
                                    bundleId: bundleId,
                                    customIcon: nil,
                                    reviewedIdentity: FileReviewIdentity(itemURL)
                                )
                                batchBuffer.append(plugin)

                                // Update UI every batchSize plugins for incremental loading
                                if batchBuffer.count >= batchSize {
                                    let pluginsToAdd = batchBuffer
                                    batchBuffer = []

                                    await MainActor.run {
                                        self.allPlugins.append(contentsOf: pluginsToAdd)
                                    }
                                }
                            }
                        }
                    } catch {
                        // Skip items that can't be read
                        continue
                    }
                }
            } catch {
                // Skip directories that don't exist or can't be read
                continue
            }
        }

        // Flush any remaining plugins in the batch buffer
        if !batchBuffer.isEmpty {
            let remaining = batchBuffer
            await MainActor.run {
                self.allPlugins.append(contentsOf: remaining)
            }
        }

    }

    private func removePlugin(_ plugin: PluginInfo) {
        movePlugins([plugin.id], bulk: false)
    }

    private func toggleSelection(_ id: String) {
        guard !busy else { return }
        if selectedPlugins.contains(id) { selectedPlugins.remove(id) }
        else { selectedPlugins.insert(id) }
    }

    private func deleteSelectedItems() {
        movePlugins(selectedPlugins, bulk: true)
    }

    private func movePlugins(_ requested: Set<String>, bulk: Bool) {
        func current() -> Bool {
            appState.currentPage == .plugins && !isLoading && !requested.isEmpty &&
                (!bulk || requested == selectedPlugins) && requested.isSubset(of: shownIDs(filteredPlugins))
        }
        guard !busy, current() else { return }
        let rows = allPlugins.filter { requested.contains($0.id) }
        var reviewed = [URL: FileReviewIdentity]()
        for row in rows {
            let url = URL(fileURLWithPath: row.path, isDirectory: row.isDirectory)
            if let identity = row.reviewedIdentity, !identity.locked { reviewed[url] = identity }
        }
        guard reviewed.count == requested.count, let first = rows.first else {
            showCustomAlert(title: String(localized: "Removal Failed"),
                            message: String(localized: "Files changed since the scan. Refresh before removing them."),
                            style: .warning)
            return
        }
        let name = rows.count == 1 ? first.name : "\(CurrentPage.plugins.title) (\(requested.count))"
        let targets = Set(reviewed.keys)
        Task { @MainActor in
            guard !busy, current() else { return }
            appState.isMovingToTrash = true
            defer { appState.isMovingToTrash = false }
            let moved = await FileManagerUndo.shared.moveReviewedFiles(
                targets, reviewed: reviewed, appName: name, stillReviewing: current)
            let confirmed = Set(moved.map(\.path))
            allPlugins.removeAll { confirmed.contains($0.id) }
            selectedPlugins.subtract(confirmed)
            let report = String(localized: "Moved \(moved.count) of \(targets.count) items to Trash.")
            GlobalConsoleManager.shared.appendOutput(report + "\n", source: CurrentPage.plugins.title)
            if moved != targets {
                showCustomAlert(title: String(localized: "Removal Failed"),
                                message: String(localized: "Couldn’t move all items to Trash. Refresh to check the list."),
                                style: .warning)
            }
        }
    }

    private func toggleCategoryCollapse(for category: String) {
        if collapsed.wrappedValue.contains(category) {
            collapsed.wrappedValue.remove(category)
        } else {
            collapsed.wrappedValue.insert(category)
        }
    }

    private func iconForCategory(_ category: String) -> String? {
        switch category {
        case "Audio": return "music.note"
        case "PreferencePanes": return "gearshape.2"
        case "QuickLook": return "eye"
        case "Screen Savers": return "photo.on.rectangle.angled"
        case "Internet Plug-Ins": return "network"
        case "Core Image": return "camera.filters"
        case "ColorPickers": return "paintpalette"
        case "Fonts": return "textformat"
        case "Dictionaries": return "book.closed"
        case "Automator": return "gearshape.arrow.triangle.2.circlepath"
        case "Safari Extensions": return "safari"
        case "Motion Templates": return "film"
        case "Spotlight": return "magnifyingglass"
        case "Services": return "gear"
        case "Address Book": return "person.crop.rectangle"
        case "Contextual Menu": return "contextualmenu.and.cursorarrow"
        case "Input Methods": return "keyboard"
        case "Widgets": return "square.grid.2x2"
        default: return nil
        }
    }

    private func extractBundleId(from path: String, category: String, isDirectory: Bool) async -> String? {
        // Only process Audio category .driver bundles
        guard category == "Audio",
              isDirectory,
              path.lowercased().hasSuffix(".driver") else {
            return nil
        }

        let infoPlistPath = path + "/Contents/Info.plist"
        guard FileManager.default.fileExists(atPath: infoPlistPath) else {
            return nil
        }

        // Read Info.plist
        if let plistData = NSDictionary(contentsOfFile: infoPlistPath) {
            // Extract bundle identifier
            return plistData["CFBundleIdentifier"] as? String
        }

        return nil
    }

    nonisolated private func shouldIncludeFile(name: String, isDirectory: Bool, category: String) -> Bool {
        let lowercaseName = name.lowercased()

        switch category {
        case "Audio":
            // Audio category includes all files and directories
            return true

        case "PreferencePanes":
            // System Preference Panes (.prefPane)
            return lowercaseName.hasSuffix(".prefpane")

        case "QuickLook":
            // QuickLook Generators (.qlgenerator)
            return lowercaseName.hasSuffix(".qlgenerator")

        case "Screen Savers":
            // Screen Savers (.saver)
            return lowercaseName.hasSuffix(".saver")

        case "Internet Plug-Ins":
            // Browser plugins (.plugin, .webplugin)
            return lowercaseName.hasSuffix(".plugin") || lowercaseName.hasSuffix(".webplugin")

        case "Core Image":
            // Core Image filters (.plugin)
            return lowercaseName.hasSuffix(".plugin")

        case "ColorPickers":
            // Color Picker plugins (.colorPicker)
            return lowercaseName.hasSuffix(".colorpicker")

        case "Fonts":
            // Font files (.ttf, .otf, .dfont, .ttc)
            return lowercaseName.hasSuffix(".ttf") ||
                   lowercaseName.hasSuffix(".otf") ||
                   lowercaseName.hasSuffix(".dfont") ||
                   lowercaseName.hasSuffix(".ttc")

        case "Dictionaries":
            // Dictionary files (.dictionary)
            return lowercaseName.hasSuffix(".dictionary")

        case "Automator":
            // Automator Actions (.action, .workflow)
            return lowercaseName.hasSuffix(".action") || lowercaseName.hasSuffix(".workflow")

        case "Safari Extensions":
            // Safari Extensions (.safariextz, .appex)
            return lowercaseName.hasSuffix(".safariextz") || lowercaseName.hasSuffix(".appex")

        case "Motion Templates":
            // Final Cut Pro and Motion templates (various extensions, check for directories too)
            return isDirectory || lowercaseName.contains("template") || lowercaseName.hasSuffix(".motn")

        case "Spotlight":
            // Spotlight importers (.mdimporter)
            return lowercaseName.hasSuffix(".mdimporter")

        case "Services":
            // System Services (.service)
            return lowercaseName.hasSuffix(".service")

        case "Address Book":
            // Address Book plugins (usually directories or .plugin files)
            return isDirectory || lowercaseName.hasSuffix(".plugin")

        case "Contextual Menu":
            // Context menu plugins (various formats)
            return isDirectory || lowercaseName.hasSuffix(".plugin") || lowercaseName.hasSuffix(".bundle")

        case "Input Methods":
            // Input method editors (usually .app bundles or directories)
            return isDirectory || lowercaseName.hasSuffix(".app") || lowercaseName.hasSuffix(".bundle")

        case "Widgets":
            // Dashboard and notification widgets (.wdgt, .appex)
            return lowercaseName.hasSuffix(".wdgt") || lowercaseName.hasSuffix(".appex")

        default:
            // For unknown categories, include all files
            return true
        }
    }

}

private struct PluginSummary: View {
    let plugin: PluginInfo
    let icon: String
    let sortOption: PluginSortOption
    let cachedSize: Int64?
    let onSizeCalculated: (Int64) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let image = plugin.customIcon {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: icon).font(.title3).foregroundStyle(.secondary)
                }
            }
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: plugin.name).fontWeight(.medium)
                Text(verbatim: plugin.path)
                    .foregroundStyle(ThemeColors.metadataLabel)
                    .help(Text(verbatim: plugin.path))
                if let bundle = plugin.bundleId, !bundle.isEmpty {
                    Text(verbatim: bundle)
                        .textSelection(.enabled)
                        .accessibilityLabel("Bundle ID:")
                        .accessibilityValue(Text(verbatim: bundle))
                }
                if sortOption == .dateModified {
                    Text(plugin.dateModified.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(ThemeColors.metadataLabel)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            UtilityFileSize(path: plugin.path, cachedSize: cachedSize ?? plugin.size, onMeasured: onSizeCalculated)
        }
    }
}

struct PluginRowView: View {
    let plugin: PluginInfo
    let isSelected: Bool
    let sortOption: PluginSortOption
    let cachedSize: Int64?  // Size from cache, nil if not yet calculated
    let onSizeCalculated: (Int64) -> Void  // Callback to update cache
    let onRemove: () -> Void
    let onRefresh: () -> Void
    let onToggleSelection: () -> Void
    @EnvironmentObject var appState: AppState

    var body: some View {
        HStack(spacing: 12) {
            Toggle(plugin.name, isOn: Binding(
                get: { isSelected },
                set: { if $0 != isSelected { onToggleSelection() } }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            PluginSummary(plugin: plugin, icon: pluginIcon, sortOption: sortOption,
                          cachedSize: cachedSize, onSizeCalculated: onSizeCalculated)
            Button("View") { openInFinder(plugin.path) }
                .help("Show in Finder")
            Button("Delete", role: .destructive, action: onRemove)
                .help("Delete plugin")
        }
        .disabled(appState.isMovingToTrash)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    private var pluginIcon: String {
        switch plugin.category {
        case "Audio":
            return "waveform"
        case "PreferencePanes":
            return "gearshape"
        case "QuickLook":
            return "magnifyingglass"
        case "Screen Savers":
            return "display"
        case "Internet Plug-Ins":
            return "globe"
        case "ColorPickers":
            return "paintpalette"
        case "Fonts":
            return "textformat"
        case "Safari Extensions":
            return "safari"
        case "Widgets":
            return "square.grid.3x3"
        default:
            return "puzzlepiece"
        }
    }

    private func openInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

}

// MARK: - Audio Plugin Row View (with Related Files Search)

struct AudioPluginRowView: View {
    let plugin: PluginInfo
    let isSelected: Bool
    let sortOption: PluginSortOption
    let cachedSize: Int64?  // Size from cache, nil if not yet calculated
    let onSizeCalculated: (Int64) -> Void  // Callback to update cache
    let onRemove: () -> Void
    let onRefresh: () -> Void
    let onToggleSelection: () -> Void
    @EnvironmentObject var appState: AppState
    @ObservedObject private var settings = FolderSettingsManager.shared
    @ObservedObject private var history = UndoHistoryManager.shared
    @Environment(\.colorScheme) var colorScheme
    @State private var isPerformingAction = false
    @State private var isExpanded = false
    @State private var relatedFiles: [FileSearchResult] = []
    @State private var isSearching = false
    @State private var searchRequest: Progress?
    @State private var searchProblems: [FileScanIssue] = []
    @State private var pluginIdentity: FileReviewIdentity?
    private var busy: Bool { isPerformingAction || appState.isMovingToTrash || history.isRestoring }
    @State private var selectedRelatedFiles: Set<UUID> = []

    var body: some View {
        HStack(spacing: 12) {
            Toggle(plugin.name, isOn: Binding(
                get: { isSelected },
                set: { checked in
                    guard checked != isSelected else { return }
                    if !checked { selectedRelatedFiles.removeAll() }
                    onToggleSelection()
                }
            ))
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(busy)

            // Content with background
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    PluginSummary(plugin: plugin, icon: "waveform", sortOption: sortOption,
                                  cachedSize: cachedSize, onSizeCalculated: onSizeCalculated)
                    if isPerformingAction { ProgressView().controlSize(.small) }
                    Button(isExpanded ? "Close" : "Search") {
                        withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                    }
                    .disabled(busy)
                    .help(isExpanded ? "Close related files search" : "Search for related files")
                    Button("View") { openInFinder(plugin.path) }
                        .disabled(busy)
                        .help("Show in Finder")
                    Button("Delete", role: .destructive) { deletePluginAndRelatedFiles() }
                        .disabled(busy || isSearching)
                        .help("Delete plugin and selected related files")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                // Expandable related files section
                if isExpanded {
                    VStack(alignment: .leading, spacing: 8) {
                        Divider()
                            .padding(.horizontal)

                        if !searchProblems.isEmpty {
                            FileScanWarning(problems: searchProblems, message: "Search incomplete")
                                .padding(.horizontal)
                        }
                        if isSearching {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Searching for related files...")
                                    .font(.caption)
                                    .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                            }
                            .padding(.horizontal)
                            .padding(.vertical, 8)
                        } else if relatedFiles.isEmpty && searchProblems.isEmpty {
                            Text("No related files found")
                                .font(.caption)
                                .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                                .padding(.horizontal)
                                .padding(.vertical, 8)
                        } else if !relatedFiles.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Group {
                                    if relatedFiles.count == 1 { Text("1 related file") }
                                    else { Text("\(relatedFiles.count) related files") }
                                }
                                    .font(.caption)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                                    .padding(.horizontal)

                                ForEach(relatedFiles, id: \.id) { result in
                                    HStack(spacing: 8) {
                                        Toggle(result.name, isOn: Binding(
                                            get: { selectedRelatedFiles.contains(result.id) },
                                            set: { if $0 != selectedRelatedFiles.contains(result.id) { toggleRelatedFileSelection(result) } }
                                        ))
                                        .toggleStyle(.checkbox)
                                        .labelsHidden()
                                        .disabled(busy || !result.isEditable)

                                        Image(systemName: result.isDirectory ? "folder.fill" : "doc.fill")
                                            .font(.caption)
                                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                                            .frame(width: 12)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(verbatim: result.name)
                                                .lineLimit(1)
                                            Text(verbatim: result.url.path)
                                                .foregroundStyle(ThemeColors.metadataLabel)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                                .help(Text(verbatim: result.url.path))
                                        }

                                        Spacer(minLength: 8)

                                        Text(result.isDirectory ? "—" : formatFileSize(result.size))
                                            .monospacedDigit()
                                            .foregroundStyle(ThemeColors.metadataLabel)

                                        Button("View") {
                                            NSWorkspace.shared.activateFileViewerSelecting([result.url])
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .help("Show in Finder")

                                        Button("Delete", role: .destructive) {
                                            moveRelatedFiles([result], includePlugin: false)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(busy || !result.isEditable)
                                        .help(result.isEditable ? String(localized: "Delete this file") : AppFileMatch.locked.explanation)
                                    }
                                    .padding(.horizontal)
                                    .padding(.vertical, 4)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        }
        .onChange(of: isExpanded) { expanded in
            if expanded { searchForRelatedFiles() } else { stopSearch() }
        }
        .onChange(of: settings.fileFolderPathsApps) { _ in
            if isExpanded { searchForRelatedFiles() }
        }
        .onChange(of: settings.folderPaths) { _ in
            if isExpanded { searchForRelatedFiles() }
        }
        .onDisappear {
            isExpanded = false
            stopSearch()
        }
    }

    private func stopSearch() {
        searchRequest?.cancel()
        searchRequest = nil
        isSearching = false
        selectedRelatedFiles.removeAll()
        relatedFiles.removeAll()
        searchProblems.removeAll()
        pluginIdentity = nil
    }

    private func searchForRelatedFiles() {
        stopSearch()
        let request = Progress(totalUnitCount: -1)
        searchRequest = request
        isSearching = true
        let url = URL(fileURLWithPath: plugin.path, isDirectory: plugin.isDirectory)
        let identifier = plugin.bundleId
        let roots = settings.folderPaths
        let exclusions = settings.fileFolderPathsApps
        Task { @MainActor in
            let scan = await Task.detached(priority: .userInitiated) {
                PluginDataScan.find(url, identifier: identifier, appRoots: roots,
                                    exclusions: exclusions, cancellation: request)
            }.value
            guard searchRequest === request, !request.isCancelled, isExpanded else { return }
            pluginIdentity = scan.plugin
            searchProblems = scan.problems
            relatedFiles = scan.files
            isSearching = false
        }
    }

    private func toggleRelatedFileSelection(_ file: FileSearchResult) {
        if selectedRelatedFiles.contains(file.id) { selectedRelatedFiles.remove(file.id) }
        else { selectedRelatedFiles.insert(file.id) }
    }

    private func deletePluginAndRelatedFiles() {
        guard !busy, !isSearching else { return }
        guard isExpanded && !selectedRelatedFiles.isEmpty else {
            onRemove()
            return
        }
        let rows = relatedFiles.filter { selectedRelatedFiles.contains($0.id) }
        guard rows.count == selectedRelatedFiles.count else { return }
        moveRelatedFiles(rows, includePlugin: true)
    }

    private func moveRelatedFiles(_ rows: [FileSearchResult], includePlugin: Bool) {
        guard let request = searchRequest, let pluginIdentity, !busy, !rows.isEmpty else { return }
        let selected = selectedRelatedFiles
        let paths = Set(rows.map(\.url))
        var reviewed = [URL: FileReviewIdentity]()
        for row in rows { reviewed[row.url] = row.identity }
        guard reviewed.count == paths.count else { return }
        if includePlugin {
            reviewed[URL(fileURLWithPath: plugin.path, isDirectory: plugin.isDirectory)] = pluginIdentity
        }
        let targets = Set(reviewed.keys)
        func valid() -> Bool {
            isExpanded && !isSearching && searchRequest === request && selected == selectedRelatedFiles
                && paths.isSubset(of: Set(relatedFiles.map(\.url)))
        }
        Task { @MainActor in
            guard valid(), !busy else { return }
            isPerformingAction = true
            appState.isMovingToTrash = true
            defer { isPerformingAction = false; appState.isMovingToTrash = false }
            let moved = await FileManagerUndo.shared.moveReviewedFiles(
                targets, reviewed: reviewed, appName: plugin.name, stillReviewing: valid)
            if includePlugin && !moved.isEmpty {
                stopSearch()
                isExpanded = false
                // The refresh guard waits for this move to leave its busy state.
                Task { @MainActor in onRefresh() }
            } else if searchRequest === request {
                relatedFiles.removeAll { moved.contains($0.url) }
                selectedRelatedFiles.formIntersection(relatedFiles.map(\.id))
            }
            if moved != targets {
                showCustomAlert(title: String(localized: "Deletion Failed"),
                                message: String(localized: "Couldn’t move all items to Trash. Refresh to check the list."),
                                style: .critical)
            }
        }
    }

    private func formatFileSize(_ size: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowsNonnumericFormatting = false
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }

    private func openInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
