// Modified for the personal Pear Review build on 2026-12-30.
//
//  Searchbar.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 4/26/24.
//

import AlinFoundation
import SwiftUI

struct AppSearchView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var fsm: FolderSettingsManager
    @Binding var search: String
    @Binding var architecture: Arch?
    let inspect: (AppInfo) -> Void
    @AppStorage("settings.general.selectedSortAppsList") private var sort = SortOption.alphabetical
    @AppStorage("settings.interface.appListLayout") private var layout = AppListLayout.automatic
    @State private var grid = false
    @State private var results = SidebarResults()
    @State private var submitRequest = 0
    @State private var discoveryDeadline: ContinuousClock.Instant?

    private var showSidebarMenu: Bool {
        if #available(macOS 27, *) { return appState.currentView == .files }
        return true
    }

    var body: some View {
        VStack(spacing: 0) {
            SearchBarSidebar(search: $search, architecture: $architecture, menu: showSidebarMenu, onSubmit: {
                guard !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !appState.isMovingToTrash else { return }
                // Return can arrive before the query change or the discovery batch.
                refresh(appState.sortedApps)
                if results.first != nil { submitRequest &+= 1 }
            })
            if let active = architecture {
                HStack {
                    Button { architecture = nil } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: active.filterTitle)
                            Image(systemName: "xmark.circle.fill")
                        }
                    }
                    .buttonStyle(.borderless)
                    .help("Clear architecture filter")
                    .accessibilityHint("Clear architecture filter")
                    Spacer()
                    if checking && results.first != nil {
                        ProgressView().controlSize(.small).accessibilityLabel("Checking architecture…")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
            }
            if !appState.appListIssues.isEmpty {
                FileScanWarning(problems: appState.appListIssues, message: "App list incomplete")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
            }
            // Keep the system list mounted across an empty query or a refresh.
            // Replacing its outline view mid-selection can reenter AppKit.
            AppsListView(results: results, grid: grid, search: search, architecture: architecture,
                         submitRequest: submitRequest, inspect: inspect)
                .overlay {
                    if results.first == nil {
                        emptyState.multilineTextAlignment(.center).padding(.horizontal, 12)
                    }
                }
        }
        .onGeometryChange(for: Bool.self) { size in
            layout.usesGrid(width: size.size.width)
        } action: { useGrid in grid = useGrid }
        .task(id: appState.appListRevision) {
            // AppKit can reenter its outline delegate when an initial handful of
            // rows is immediately reordered by a large insertion. Merge that burst
            // up to a fixed deadline. A completed list and direct searches never wait.
            if appState.isLoadingApps && !appState.sortedApps.isEmpty {
                let deadline = discoveryDeadline ?? .now.advanced(by: .milliseconds(120))
                discoveryDeadline = deadline
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            }
            guard !Task.isCancelled else { return }
            discoveryDeadline = nil
            refresh(appState.sortedApps)
        }
        .onChange(of: search) { _ in refresh(appState.sortedApps) }
        .onChange(of: architecture) { _ in refresh(appState.sortedApps) }
        .onChange(of: sort) { _ in refresh(appState.sortedApps) }
    }

    private var checking: Bool {
        architecture != nil && (appState.isLoadingApps || results.metadataPending)
    }

    @ViewBuilder
    private var emptyState: some View {
        if appState.isLoadingApps {
            ProgressView("Loading apps…").controlSize(.small)
        } else if !appState.appListIssues.isEmpty && appState.sortedApps.isEmpty {
            Button("Retry") { loadApps(folderPaths: fsm.folderPaths, useStreaming: true) }
        } else if fsm.folderPaths.isEmpty {
            Text("No app folders selected.").foregroundStyle(.secondary)
        } else if appState.sortedApps.isEmpty {
            Text("No apps found").foregroundStyle(.secondary)
        } else if checking {
            ProgressView("Checking architecture…").controlSize(.small)
        } else {
            VStack(spacing: 10) {
                Text("No results").foregroundStyle(.secondary)
                Button(architecture == nil ? "Clear Search" : "Clear Filters") {
                    search = ""
                    architecture = nil
                }
            }
        }
    }

    private func refresh(_ apps: [AppInfo]) {
        results.update(apps, query: search, architecture: architecture, sort: sort)
    }
}

/// Only re-filter when app data or the query changes. File-scan progress,
/// hover and window resizing shouldn't run fuzzy search or transliteration.
struct SidebarResults {
    private(set) var user: [AppInfo] = []
    private(set) var system: [AppInfo] = []
    private(set) var metadataPending = false
    private var nameKeys: [String: String] = [:]

    var first: AppInfo? { user.first ?? system.first }

    mutating func update(_ apps: [AppInfo], query: String, architecture: Arch?, sort: SortOption) {
        if apps.isEmpty { nameKeys.removeAll(keepingCapacity: true) }
        metadataPending = apps.contains(where: \.metadataPending)
        var matches = apps.filter { $0.arch.matches(architecture, pending: $0.metadataPending) }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty, sort != .alphabetical {
            let pattern = FuzzyQuery(query)
            matches = matches.filter { pattern.score(in: $0.searchableString) > 0 }
        }

        switch sort {
        case .alphabetical:
            for app in matches where nameKeys[app.appName] == nil {
                nameKeys[app.appName] = app.appName.replacingOccurrences(of: ".", with: "").sortKey
            }
            matches.sort {
                AppNameOrder.ascending(nameKeys[$0.appName, default: ""], nameKeys[$1.appName, default: ""])
            }
            if !query.isEmpty { matches = matches.fuzzySearch(query: query) }
        case .size:
            matches.sort { $0.bundleSize > $1.bundleSize }
        case .creationDate:
            matches.sort { ($0.creationDate ?? .distantPast) > ($1.creationDate ?? .distantPast) }
        case .dateAdded:
            matches.sort { ($0.dateAdded ?? .distantPast) > ($1.dateAdded ?? .distantPast) }
        case .contentChangeDate:
            matches.sort { ($0.contentChangeDate ?? .distantPast) > ($1.contentChangeDate ?? .distantPast) }
        case .lastUsedDate:
            matches.sort { ($0.lastUsedDate ?? .distantPast) > ($1.lastUsedDate ?? .distantPast) }
        }
        user = matches.filter { !$0.system }
        system = matches.filter(\.system)
    }
}

struct SearchBarSidebar: View {
    @Binding var search: String
    var architecture: Binding<Arch?> = .constant(nil)
    var menu = true
    var onSubmit: (() -> Void)? = nil
    @Environment(\.sidebarSearchRequest) private var request

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                NativeSearchField(text: $search, placeholder: String(localized: "Search"),
                                  identifier: "sidebar-search", request: request, submit: onSubmit)
                    .frame(maxWidth: .infinity)
                if menu {
                    SidebarFilterMenu(architecture: architecture)
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            if #available(macOS 27, *) { Divider() }
        }
    }
}

struct AppLayoutChoices: View {
    var body: some View {
        Label("Automatic", systemImage: "arrow.left.and.right").tag(AppListLayout.automatic).help("Automatic")
        Label("List View", systemImage: "list.bullet").tag(AppListLayout.list).help("List View")
        Label("Grid View", systemImage: "square.grid.2x2").tag(AppListLayout.grid).help("Grid View")
    }
}

struct SidebarFilterMenu: View {
    @Binding var architecture: Arch?
    var inToolbar = false
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var fsm: FolderSettingsManager
    @AppStorage("settings.general.selectedSortAppsList") private var sort = SortOption.alphabetical
    @AppStorage("settings.interface.appListLayout") private var layout = AppListLayout.automatic
    @AppStorage("settings.interface.multiSelect") private var multiSelect = false

    var body: some View {
        Menu {
            Picker("Architecture", selection: $architecture) {
                Text("All Apps").tag(Arch?.none)
                ForEach(Arch.allCases, id: \.self) { arch in
                    Text(verbatim: arch.filterTitle).tag(Optional(arch))
                }
            }
            .pickerStyle(.menu)
            Picker("Sort By", selection: $sort) {
                ForEach(SortOption.allCases) { option in Text(option.title).tag(option) }
            }
            .pickerStyle(.inline)
            if !inToolbar {
                Picker("App Layout", selection: $layout) { AppLayoutChoices() }
                    .pickerStyle(.inline)
            }
            Divider()
            Button(multiSelect ? "Hide multi-select" : "Show multi-select") { multiSelect.toggle() }
            if !inToolbar {
                Button("Refresh List") {
                    loadApps(folderPaths: fsm.folderPaths, useStreaming: true)
                }
                .disabled(appState.isLoadingApps)
            }
        } label: {
            Label(inToolbar ? "Filter and Sort" : "Filter, sort and layout",
                  systemImage: architecture == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .labelStyle(.iconOnly)
        }
        .help(inToolbar ? "Filter and Sort" : "Filter, sort and layout")
        .disabled(appState.isMovingToTrash)
    }
}
