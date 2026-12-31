// Modified for the personal Pear Review build on 2026-12-29.
//
//  AppsUpdaterView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/13/25.
//

import SwiftUI
import AlinFoundation

struct AppsUpdaterView<Footer: View, Navigation: ToolbarContent>: View {
    @ToolbarContentBuilder let navigation: () -> Navigation
    @ViewBuilder let footer: () -> Footer
    @EnvironmentObject var updateManager: UpdateManager
    @State private var filter = SidebarListFilter()
    @State private var hiddenSidebar = false
    @State private var selectedAppID: UpdateableApp.ID?
    @State private var beforeSearch: UpdateableApp.ID?
    @AppStorage("settings.updater.collapsedCategories") private var collapsedCategoriesData = Data()
    @AppStorage("settings.updater.sources") private var sourcesData: Data = UpdaterSourcesSettings.defaultEncoded()
    @AppStorage("settings.updater.display") private var displayData: Data = UpdaterDisplaySettings.defaultEncoded()

    private var sources: UpdaterSourcesSettings {
        UpdaterSourcesSettings.decode(from: sourcesData)
    }

    private var display: UpdaterDisplaySettings {
        UpdaterDisplaySettings.decode(from: displayData)
    }

    private var searchText: Binding<String> {
        Binding(get: { filter.text }) { value in
            let wasEmpty = filter.query.isEmpty
            filter.text = value
            if wasEmpty && !filter.query.isEmpty {
                beforeSearch = selectedAppID
            } else if !wasEmpty && filter.query.isEmpty {
                if let beforeSearch { selectedAppID = beforeSearch }
                beforeSearch = nil
            }
        }
    }

    private var collapsedCategories: Binding<Set<String>> {
        Binding {
            filter.collapsedIDs(
                from: collapsedCategoriesData,
                defaults: [UpdateSource.current.rawValue, UpdateSource.unsupported.rawValue]
            )
        } set: { newValue in
            if let data = filter.updateCollapsedIDs(newValue) {
                collapsedCategoriesData = data
            }
        }
    }

    private func sidebarCategories(matching query: String, sources: UpdaterSourcesSettings) -> [SidebarListCategory<UpdateableApp>] {
        let display = display
        var visible: [UpdateSource] = []
        if sources.appStore.enabled { visible.append(.appStore) }
        if sources.homebrew.enabled { visible.append(.homebrew) }
        if sources.sparkle.enabled { visible.append(.sparkle) }

        // Keep sources with available updates ahead of empty sources.
        let appsBySource = updateManager.updatesBySource
        visible.sort { !(appsBySource[$0] ?? []).isEmpty && (appsBySource[$1] ?? []).isEmpty }
        if display.showCurrent { visible.append(.current) }
        if display.showUnsupported { visible.append(.unsupported) }

        return visible.compactMap { source in
            SidebarListCategory(
                id: source.rawValue,
                items: appsBySource[source] ?? [],
                isScanning: updateManager.scanningSources.contains(source),
                matching: query
            )
        }
    }

    var body: some View {
        let query = filter.query
        let sources = sources
        let categories = sidebarCategories(matching: query, sources: sources)
        let sourcesEnabled = sources.appStore.enabled || sources.homebrew.enabled || sources.sparkle.enabled
        let hasRows = categories.contains { !$0.items.isEmpty }
        let hasSelection = selectedAppID.map { id in
            let collapsed = collapsedCategories.wrappedValue
            return categories.contains { $0.shows(id, collapsed: collapsed) }
        } ?? false
        SidebarDetailLayout(inspectorVisible: hiddenSidebar) {
            GenericSidebarListView(
                categories: categories,
                searchText: searchText,
                selection: Binding(
                    get: { hasSelection ? selectedAppID : nil },
                    set: { if $0 != selectedAppID { selectedAppID = $0 } }
                ),
                collapsedCategories: collapsedCategories
            ) { app in
                UpdateRowViewSidebar(app: app, selected: hasSelection && app.id == selectedAppID)
            }
        } detail: {
            VStack(spacing: 0) {
                Group {
                    if let selectedAppID, hasSelection {
                        UpdateDetailView(appId: selectedAppID).id(selectedAppID)
                    } else if updateManager.isScanning && (!hasRows || updateManager.totalUpdateCount == 0) {
                        ProgressView("Scanning...")
                    } else if !query.isEmpty && !hasRows {
                        VStack(spacing: 12) {
                            Text("No results found").foregroundStyle(.secondary)
                            Button("Clear Search") { searchText.wrappedValue = "" }
                        }
                    } else if !sourcesEnabled && query.isEmpty {
                        VStack(spacing: 12) {
                            Text("No update sources enabled").foregroundStyle(.secondary)
                            if !hiddenSidebar {
                                Button("Update sources") { hiddenSidebar = true }
                            }
                        }
                    } else if !hasRows || (query.isEmpty && updateManager.totalUpdateCount == 0) {
                        VStack(spacing: 12) {
                            Text("No apps to update").foregroundStyle(.secondary)
                            if !updateManager.hiddenUpdates.isEmpty && !hiddenSidebar {
                                Button("Show hidden updates") { hiddenSidebar = true }
                            }
                        }
                    } else {
                        Text("Select an app to view details")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                footer()
            }
            .toolbar {
                navigation()
                updateActions
            }
        }
        .task(id: hasSelection ? nil : selectedAppID) {
            // A filtered or removed row must disappear before its selection
            // changes. Don't reenter NSTableView while it is reconciling rows.
            if !hasSelection, selectedAppID != nil, !Task.isCancelled { selectedAppID = nil }
        }
        .utilityInspector(isPresented: $hiddenSidebar) {
            UpdaterDetailsSidebar(
                sources: Binding(
                    get: { self.sources },
                    set: { newValue in
                        self.sourcesData = newValue.encode()
                    }
                ),
                display: Binding(
                    get: { self.display },
                    set: { newValue in
                        self.displayData = newValue.encode()
                    }
                )
            )
        }
        .transition(.opacity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("UpdaterViewShouldRefresh"))) { _ in
            Task {
                let task = Task { await updateManager.scanIfNeeded(forceReload: true) }
                updateManager.currentScanTask = task
                await task.value
            }
        }
        .task {
            // Skip scan if background scan already completed
            guard updateManager.lastScanDate == nil else {
                GlobalConsoleManager.shared.appendOutput("Using cached updates from background scan\n", source: CurrentPage.updater.title)
                return
            }

            GlobalConsoleManager.shared.appendOutput("Loading app updates...\n", source: CurrentPage.updater.title)
            let task = Task { await updateManager.scanIfNeeded() }
            updateManager.currentScanTask = task
            await task.value
            GlobalConsoleManager.shared.appendOutput("✓ Loaded app updates\n", source: CurrentPage.updater.title)
        }
        .onDisappear {
            UpdaterDebugLogger.shared.clearLogs()
        }
    }

    @ToolbarContentBuilder
    private var updateActions: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {

            Button {
                selectAllApps()
                updateSelectedApps()
            } label: {
                if updateManager.isUpdatingAll {
                    // Show circular progress with count during batch update
                    CircularProgressView(
                        progress: updateManager.updateAllProgress,
                        size: 20,
                        lineWidth: 3,
                        badgeText: "\(updateManager.completedAppsCount)/\(updateManager.totalAppsToUpdate)"
                    )
                } else {
                    Label("Update All", systemImage: "arrow.down.circle")
                        .badge(updateManager.batchUpdateCount)
                }
            }
            .help(updateManager.isUpdatingAll ? "Updating apps..." : "Update Homebrew and Sparkle apps")
            .accessibilityLabel("Update All")
            .disabled(updateManager.batchUpdateCount == 0 || updateManager.isScanning ||
                      !updateManager.scanningSources.isEmpty || updateManager.isUpdatingAll)

            if updateManager.isScanning {
                // Show stop button during scan
                Button {
                    updateManager.cancelScan()
                } label: {
                    Label("Stop", systemImage: "stop.circle")
                }
                .help("Stop checking for updates")
            } else {
                // Show refresh button when not scanning
                Button {
                    GlobalConsoleManager.shared.appendOutput("Refreshing app updates...\n", source: CurrentPage.updater.title)
                    Task {
                        let task = Task { await updateManager.scanIfNeeded(forceReload: true) }
                        updateManager.currentScanTask = task
                        await task.value
                        GlobalConsoleManager.shared.appendOutput("✓ Completed update scan\n", source: CurrentPage.updater.title)
                    }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Scan for app updates")
            }
        }
        WindowPanels(inspector: $hiddenSidebar, help: "Show hidden updates")
    }

    private func selectAllApps() {
        for (source, apps) in updateManager.updatesBySource {
            guard source != .appStore && source != .unsupported && source != .current else { continue }
            var updatedApps = apps
            for index in updatedApps.indices {
                updatedApps[index].isSelectedForUpdate = true
            }
            updateManager.updatesBySource[source] = updatedApps
        }
    }

    private func updateSelectedApps() {
        GlobalConsoleManager.shared.appendOutput("Starting update of \(updateManager.batchUpdateCount) selected app(s)...\n", source: CurrentPage.updater.title)
        Task {
            await updateManager.updateSelectedApps()
            GlobalConsoleManager.shared.appendOutput("✓ Completed update operation\n", source: CurrentPage.updater.title)
        }
    }
}
