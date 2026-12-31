// Modified for the personal Pear Review build on 2026-12-29.
//
//  LipoView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 3/20/25.
//

import AlinFoundation
import SwiftUI

struct LipoView: View {
    @EnvironmentObject var appState: AppState
    @State private var selectedApps = Set<LipoItem.ID>()
    @State private var isProcessing = false
    @State private var estimates: [LipoItem.ID: LipoEstimate] = [:]
    @State private var revision = 0
    @State private var totalSpaceSaved: UInt64 = 0
    @State private var infoSidebar: Bool = false
    @State private var selectedSort: LipoSortOption = .name
    @State private var searchText: String = ""
    @State private var lastRefreshDate: Date?
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false
    @AppStorage("settings.lipo.pruneTranslations") private var prune = false
    @AppStorage("settings.lipo.filterMinSavings") private var filterMinSavings = false
    @AppStorage("settings.lipo.showZeroPercentSavings") private var showZeroPercentSavings = false
    @AppStorage("settings.lipo.excludedApps") private var excludedAppsData: Data = Data()
    @AppStorage("settings.lipo.warning") private var warning: Bool = false
    @State private var showAlert = false

    enum LipoSortOption: String, CaseIterable {
        case name = "Name"
        case savings = "Savings Size"
        case binary = "Bundle Size"

        var systemImage: String {
            switch self {
            case .name: return "list.bullet"
            case .savings: return "arrow.down.circle"
            case .binary: return "doc.circle"
            }
        }
    }

    private var excludedApps: Set<String> {
        if let decoded = try? JSONDecoder().decode(Set<String>.self, from: excludedAppsData) {
            return decoded
        }
        return Set<String>()
    }

    private func addToExcluded(_ apps: Set<String>) {
        var current = excludedApps
        current.formUnion(apps)
        if let encoded = try? JSONEncoder().encode(current) {
            excludedAppsData = encoded
        }
    }

    private func removeAppFromExcluded(_ appPath: String) {
        var current = excludedApps
        current.remove(appPath)
        if let encoded = try? JSONEncoder().encode(current) {
            excludedAppsData = encoded
        }
    }

    private var candidates: [LipoItem] {
        let excluded = excludedApps
        var seen = Set<String>()
        return appState.sortedApps.compactMap { app in
            guard !app.metadataPending, !app.wrapped, app.arch.supportsThinningTarget,
                  !excluded.contains(app.path.path), seen.insert(app.path.path).inserted else { return nil }
            let key = LipoItem.ID(app)
            // An explicit refresh or a completed operation must bypass old app metadata.
            let estimate = estimates[key] ?? (revision == 0 ? LipoEstimate.cached(app) : nil)
            return LipoItem(id: key, app: app, estimate: estimate)
        }
    }

    private func filtered(_ items: [LipoItem]) -> [LipoItem] {
        let term = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            guard term.isEmpty || item.app.appName.localizedCaseInsensitiveContains(term)
                    || item.id.path.localizedCaseInsensitiveContains(term) else { return false }
            // Keep pending rows mounted. Otherwise the first result would keep
            // every other row from ever computing its savings under a size filter.
            guard let estimate = item.estimate else { return true }
            guard let savings = estimate.savings else { return !filterMinSavings }
            return (showZeroPercentSavings || estimate.percent > 0)
                && (!filterMinSavings || savings >= 1024 * 1024)
        }.sorted { a, b in
            switch selectedSort {
            case .savings:
                let first = a.estimate?.savings ?? -1
                let second = b.estimate?.savings ?? -1
                if first != second { return first > second }
            case .binary:
                if a.bundleSize != b.bundleSize { return a.bundleSize > b.bundleSize }
            case .name:
                break
            }
            let order = a.app.appName.localizedStandardCompare(b.app.appName)
            return order == .orderedSame ? a.id.path < b.id.path : order == .orderedAscending
        }
    }

    var body: some View {
        let available = candidates
        let visible = filtered(available)
        let revision = self.revision
        VStack(alignment: .leading, spacing: 0) {
            UtilityListHeader(search: $searchText, lastRefresh: lastRefreshDate) {
                if !visible.isEmpty {
                    Text(visible.count == 1 ? LocalizedStringKey("1 app") : "\(visible.count) apps")
                }
            }
            if visible.isEmpty {
                emptyState(hasCandidates: !available.isEmpty)
            } else {
                List(visible) { item in
                    LipoAppRowView(item: item, selected: Binding(
                        get: { selectedApps.contains(item.id) },
                        set: { checked in
                            if checked { selectedApps.insert(item.id) }
                            else { selectedApps.remove(item.id) }
                        }
                    ))
                    .disabled(isProcessing || (filterMinSavings && item.estimate == nil))
                    .task(id: revision) {
                        guard item.estimate == nil, !isProcessing else { return }
                        let estimate = await LipoEstimate.measure(item.app.path, arch: item.app.arch)
                        guard !Task.isCancelled, revision == self.revision, !isProcessing,
                              appState.sortedApps.contains(where: { $0.id == item.id.appID && $0.path == item.app.path
                                  && $0.arch == item.app.arch }) else { return }
                        estimates[item.id] = estimate
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .scrollIndicators(scrollIndicators ? .automatic : .never)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !selectedApps.isEmpty {
                let selectable = visible.filter { !filterMinSavings || $0.estimate != nil }
                selectionBar(visible: Set(selectable.map(\.id)), available: Set(available.map(\.id)))
            }
        }
        .utilityInspector(isPresented: $infoSidebar) {
            let savings = available.compactMap { $0.estimate?.savings }
            LipoSidebarView(
                excludedApps: excludedApps, prune: $prune,
                filterMinSavings: $filterMinSavings, showZeroPercentSavings: $showZeroPercentSavings,
                onRemoveExcluded: removeAppFromExcluded, totalSpaceSaved: totalSpaceSaved,
                savingsAllApps: savings.reduce(0, +), checked: savings.count, total: available.count
            )
            .disabled(isProcessing)
        }
        .onAppear {
            if !warning {
                showAlert = true
            }
            if lastRefreshDate == nil {
                lastRefreshDate = Date()
            }
        }
        .sheet(
            isPresented: $showAlert,
            content: {
                VStack(spacing: 10) {
                    Text("Important")
                        .font(.headline)
                    Divider()
                    Spacer()
                    Text(
                        "Bundle thinning (lipo) is an aggressive operation that modifies the binaries within app bundles by removing unused architectures. While generally safe, some applications may experience issues or fail to launch after this process. It is strongly recommended to create a backup of your applications before proceeding, especially for critical or frequently used apps."
                    )
                    .font(.subheadline)
                    Spacer()
                    Button("Close") {
                        warning = true
                        showAlert = false
                    }
                    .keyboardShortcut(.defaultAction)
                    Spacer()
                }
                .padding(15)
                .frame(width: 400, height: 250)
                .background(.background)
            })
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("LipoViewShouldRefresh"))) { _ in
            refreshList()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Sort By", selection: $selectedSort) {
                        ForEach(LipoSortOption.allCases, id: \.self) { option in
                            Label(LocalizedStringKey(option.rawValue), systemImage: option.systemImage).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(LocalizedStringKey(selectedSort.rawValue), systemImage: selectedSort.systemImage)
                }
                .labelStyle(.titleAndIcon)
                .help("Sort By")

                Button {
                    refreshList()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh")
                .disabled(isProcessing)
            }
            WindowPanels(inspector: $infoSidebar, help: "See lipo details")
        }
    }

    @ViewBuilder
    private func emptyState(hasCandidates: Bool) -> some View {
        if searchText.isEmpty && (appState.isLoadingApps || appState.sortedApps.contains(where: \.metadataPending)) {
            ProgressView("Checking architecture…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !searchText.isEmpty || hasCandidates {
            if !selectedApps.isEmpty {
                // The selection bar already offers the relevant reset action.
                Text("No items match the current filters")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !searchText.isEmpty {
                UtilityListEmptyState(message: "No results", icon: "magnifyingglass", action: "Clear Search") {
                    searchText = ""
                }
            } else {
                UtilityListEmptyState(message: "No items match the current filters", icon: "line.3.horizontal.decrease.circle",
                                      action: "Clear Filters", perform: clearFilters)
            }
        } else if !excludedApps.isEmpty && !infoSidebar {
            UtilityListEmptyState(message: "No apps available for thinning", icon: "scissors", action: "Show Details") {
                infoSidebar = true
            }
        } else {
            Text("No apps available for thinning")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func selectionBar(visible: Set<LipoItem.ID>, available: Set<LipoItem.ID>) -> some View {
        let hidden = selectedApps.subtracting(visible)
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                if isProcessing {
                    ProgressView().controlSize(.small)
                    Text("App Lipo")
                    Spacer()
                } else if !hidden.isEmpty {
                    Label("\(hidden.count) selected apps hidden or unavailable", systemImage: "eye.slash")
                    Spacer()
                    if !searchText.isEmpty {
                        Button("Clear Search") { searchText = "" }
                    } else if !hidden.isDisjoint(with: available) {
                        Button("Clear Filters", action: clearFilters)
                    }
                    Button("Deselect All") { selectedApps.removeAll() }
                } else {
                    let all = visible.isSubset(of: selectedApps)
                    Button {
                        if all { selectedApps.subtract(visible) }
                        else { selectedApps.formUnion(visible) }
                    } label: {
                        if searchText.isEmpty { Text(all ? "Deselect All" : "Select All") }
                        else { Text(all ? "Deselect Results" : "Select Results") }
                    }
                    Spacer()
                    Button("Exclude \(selectedApps.count) Selected") {
                        addToExcluded(Set(selectedApps.map(\.path)))
                        selectedApps.removeAll()
                    }
                    Button(action: startLipo) {
                        Label("Start Lipo", systemImage: "scissors")
                    }
                }
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .background(.background)
    }

    private func clearFilters() {
        filterMinSavings = false
        showZeroPercentSavings = true
    }

    private func refreshList() {
        guard !isProcessing else { return }
        estimates.removeAll()
        revision &+= 1
        lastRefreshDate = Date()
        GlobalConsoleManager.shared.appendOutput("✓ Refreshed app list\n", source: CurrentPage.lipo.title)
    }

    private func startLipo() {
        guard !isProcessing else { return }
        let submitted = selectedApps
        let targets = filtered(candidates).filter { submitted.contains($0.id) && (!filterMinSavings || $0.estimate != nil) }.map(\.app)
        guard targets.count == submitted.count, !targets.isEmpty else {
            showCustomAlert(title: String(localized: "App Lipo"),
                            message: String(localized: "Some selected apps are hidden or unavailable. Review the selection before continuing."),
                            style: .warning)
            return
        }
        GlobalConsoleManager.shared.appendOutput("Starting lipo operation on \(selectedApps.count) app(s)...\n", source: CurrentPage.lipo.title)
        let pruneLanguagesAfterThinning = prune
        isProcessing = true
        revision &+= 1
        Task {
            var totalPreSize: UInt64 = 0
            var totalPostSize: UInt64 = 0

            var skipped: [String] = []
            for app in targets {
                guard appState.sortedApps.contains(where: { $0.id == app.id && $0.path == app.path }),
                      checkAppBundleArchitecture(at: app.path.path) == app.arch else {
                    skipped.append(app.appName)
                    continue
                }
                // Kill app if running before lipo'ing to prevent corruption
                await killApp(appId: app.bundleIdentifier)

                guard appState.sortedApps.contains(where: { $0.id == app.id && $0.path == app.path }) else {
                    skipped.append(app.appName)
                    continue
                }
                let (success, sizes) = thinAppBundleArchitecture(
                    at: app.path, of: app.arch, multi: true)
                guard success else {
                    skipped.append(app.appName)
                    continue
                }
                if let sizes {
                    totalPreSize += sizes["pre"] ?? 0
                    totalPostSize += sizes["post"] ?? 0
                }

                // Prune languages if enabled
                if pruneLanguagesAfterThinning {
                    do {
                        try await pruneLanguages(in: app.path.path)
                    } catch {
                        printOS("Translation prune error: \(error)")
                    }
                }
            }

            let actualSpaceSaved = totalPreSize > totalPostSize ? totalPreSize - totalPostSize : 0
            let overallSavings = totalPreSize > 0 ? Int(Double(actualSpaceSaved) / Double(totalPreSize) * 100) : 0

            let titleFormat = NSLocalizedString(
                "Space Savings: %d%%\nTotal Space Saved: %@", comment: "Lipo completion title")
            let messageFormat = NSLocalizedString(
                "The total space savings between all the lipo'd apps\nSize Before: %@\nSize After: %@",
                comment: "Lipo completion message")

            let title = String(
                format: titleFormat, overallSavings, formatByte(size: Int64(actualSpaceSaved)).human
            )
            let message = String(
                format: messageFormat, formatByte(size: Int64(totalPreSize)).human,
                formatByte(size: Int64(totalPostSize)).human)

            await MainActor.run {
                self.totalSpaceSaved += actualSpaceSaved
                GlobalConsoleManager.shared.appendOutput("Lipo saved \(formatByte(size: Int64(actualSpaceSaved)).human), skipped \(skipped.count)\n", source: CurrentPage.lipo.title)
                if skipped.isEmpty {
                    showCustomAlert(title: title, message: message, style: .informational)
                } else {
                    let warning = String(localized: "Could not thin these apps. Refresh the list and review them again.")
                    showCustomAlert(title: warning, message: skipped.joined(separator: "\n") + "\n\n" + message, style: .warning)
                }
                self.isProcessing = false

                // Recheck only the apps submitted, never a later selection.
                selectedApps.subtract(submitted)
                for key in submitted { estimates.removeValue(forKey: key) }
                revision &+= 1
            }
        }
    }
}

private struct LipoItem: Identifiable {
    struct ID: Hashable {
        let path: String
        let appID: UUID

        init(_ app: AppInfo) {
            path = app.path.path
            appID = app.id
        }
    }

    let id: ID
    let app: AppInfo
    let estimate: LipoEstimate?

    var bundleSize: Int64 {
        if let estimate, estimate.bundle > 0 { return estimate.bundle }
        return max(0, app.bundleSize)
    }
}

private struct LipoEstimate {
    let bundle: Int64
    let savings: Int64?

    var percent: Int {
        guard let savings, bundle > 0 else { return 0 }
        return Int(Double(savings) / Double(bundle) * 100)
    }

    static func cached(_ app: AppInfo) -> Self? {
        guard let bytes = app.lipoSavings, bytes >= 0, bytes <= app.bundleSize else { return nil }
        return Self(bundle: app.bundleSize, savings: bytes)
    }

    // Limit simultaneous bundle walks even during quick scrolling. A dry run
    // already in progress may finish, but its cancelled row cannot publish.
    private static let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()

    static func measure(_ path: URL, arch: Arch) async -> Self {
        let stop = Progress(totalUnitCount: -1)
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                workers.addOperation {
                    let unavailable = Self(bundle: 0, savings: nil)
                    guard !stop.isCancelled else {
                        continuation.resume(returning: unavailable)
                        return
                    }
                    let (success, sizes) = thinAppBundleArchitecture(at: path, of: arch, multi: true, dryRun: true)
                    guard success, let pre = sizes?["pre"], let post = sizes?["post"], pre >= post else {
                        continuation.resume(returning: unavailable)
                        return
                    }
                    continuation.resume(returning: Self(bundle: Int64(clamping: pre), savings: Int64(clamping: pre - post)))
                }
            }
        }, onCancel: { stop.cancel() })
    }
}

private struct LipoAppRowView: View {
    let item: LipoItem
    @Binding var selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Toggle(item.app.appName, isOn: $selected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .accessibilityHint(Text(verbatim: item.id.path))
            if let icon = item.app.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.app.appName).fontWeight(.medium)
                Text(verbatim: item.id.path).font(.callout).foregroundStyle(ThemeColors.metadataLabel)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(Text(verbatim: item.id.path))

            Text(item.bundleSize.formatted(.byteCount(style: .file, spellsOutZero: false)))
                .monospacedDigit()
                .help("Full app size")
                .fixedSize()

            Group {
                if let estimate = item.estimate {
                    if let savings = estimate.savings {
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(savings.formatted(.byteCount(style: .file, spellsOutZero: false)))
                            Text("**\(estimate.percent)%** savings").font(.callout).foregroundStyle(ThemeColors.metadataLabel)
                        }
                        .monospacedDigit()
                        .help("Potential savings from bundle thinning")
                    } else {
                        Text("Size unavailable").foregroundStyle(ThemeColors.metadataLabel)
                    }
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel("Calculating...")
                }
            }
            .frame(minWidth: 104, alignment: .trailing)
        }
        .padding(.vertical, 5)
    }
}
