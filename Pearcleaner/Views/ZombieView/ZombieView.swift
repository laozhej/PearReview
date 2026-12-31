// Modified for the personal Pear Review build on 2026-12-29.
//
//  ZombieView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 2/26/24.
//

import Foundation
import SwiftUI
import AlinFoundation

struct ZombieView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locations: Locations
    @EnvironmentObject var fsm: FolderSettingsManager
    @ObservedObject private var consoleManager = GlobalConsoleManager.shared
    @ObservedObject private var linkStorage = ZombieFileStorage.shared
    @ObservedObject private var history = UndoHistoryManager.shared
    @AppStorage("settings.general.leftoverWarning") private var warning = false
    @AppStorage("settings.interface.animationEnabled") private var animationEnabled = true
    @AppStorage("settings.general.selectedSort") private var selectedSort: SortOptionList = .name
    @AppStorage("settings.interface.zombieListViewMode") private var viewMode: FileListViewMode = .simple
    @AppStorage("settings.general.confirmAlert") private var confirmAlert = false
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showAlert = false
    @State private var search = ""
    @State private var selection = Set<URL>()
    @State private var collapsedCategories = Set<FileCategory>()
    @State private var collapsedMatches = Set<FileCategory>()
    @State private var infoSidebar = false
    @State private var lastRefreshDate: Date?
    @State private var request: Progress?
    @State private var input: OrphanScan?
    @State private var result: OrphanScan.Result?
    @State private var details = OrphanFileDetails()
    @State private var reviewID = UUID()
    @State private var moveError: String?

    private var moving: Bool { appState.isMovingToTrash || history.isRestoring }
    private var scanning: Bool { request != nil }
    private var issues: [FileScanIssue] { (result?.issues ?? []) + details.issues }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var collapsed: Binding<Set<FileCategory>> {
        query.isEmpty ? $collapsedCategories : $collapsedMatches
    }

    // A collapsed section hides its files even when they match the search.
    private var foldedSelection: Set<URL> {
        guard viewMode == .categorized, !collapsed.wrappedValue.isEmpty else { return [] }
        let hidden = collapsed.wrappedValue
        return selection.filter { hidden.contains(categorizeFile($0)) }
    }

    private func reveal(_ files: Set<URL>) {
        guard viewMode == .categorized, !collapsed.wrappedValue.isEmpty else { return }
        collapsed.wrappedValue.subtract(files.map { categorizeFile($0) })
    }

    private func ordered(_ paths: [URL]) -> [URL] {
        paths.sorted { left, right in
            switch selectedSort {
            case .name:
                let order = left.lastPathComponent.localizedStandardCompare(right.lastPathComponent)
                if order != .orderedSame { return order == .orderedAscending }
            case .size:
                let a = details.sizes[left] ?? -1, b = details.sizes[right] ?? -1
                if a != b { return a > b }
            case .path:
                let order = left.path.localizedStandardCompare(right.path)
                if order != .orderedSame { return order == .orderedAscending }
            }
            return left.path < right.path
        }
    }

    var body: some View {
        let review = FileReviewSelection(files: result?.paths ?? [], query: search, selected: selection, locked: details.locked, folded: foldedSelection)
        VStack(alignment: .leading, spacing: 0) {
            UtilityListHeader(search: $search, lastRefresh: lastRefreshDate) {
                if !review.visible.isEmpty {
                    Text(review.visible.count == 1 ? LocalizedStringKey("1 file") : "\(review.visible.count) files")
                    if scanning {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                        Text("Calculating file sizes…")
                    }
                }
            }
            .disabled(moving)
            if !issues.isEmpty {
                FileScanWarning(problems: issues, message: issues.allSatisfy { $0.kind == .sizeUnavailable }
                                ? "Some sizes are unavailable" : "Scan incomplete")
                    .padding(.bottom, 12)
            }
            if let moveError {
                Label(moveError, systemImage: "exclamationmark.triangle")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 12)
            }
            list(review)
                .disabled(scanning || moving)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
        .onChange(of: query) { _ in collapsedMatches.removeAll() }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer(review) }
        .utilityInspector(isPresented: $infoSidebar) {
            ZombieSidebarView(displaySizeTotal: scanning || review.visible.isEmpty ? nil : details.total(review.visible),
                              selectedCount: review.visibleSelection.count, totalCount: review.visible.count, fsm: fsm)
                .disabled(moving)
        }
        .onAppear {
            if warning { startSearch() } else { showAlert = true }
        }
        .onDisappear { stopSearch() }
        .onChange(of: fsm.folderPaths) { _ in startSearch() }
        .onChange(of: fsm.fileFolderPathsZ + linkStorage.linkedPaths) { _ in startSearch() }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("ZombieViewShouldRefresh"))) { _ in
            startSearch()
        }
        .sheet(isPresented: $showAlert) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Review possible leftovers").font(.headline)
                Text("Apps outside your scan folders may still use these files. Check each path before moving it to Trash.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Scan") {
                        warning = true
                        showAlert = false
                        startSearch()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 400)
            .interactiveDismissDisabled()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ReviewOptionsMenu(mode: $viewMode, sort: $selectedSort,
                                  canExport: !scanning && lastRefreshDate != nil && moveError == nil) {
                    guard !moving, !scanning, lastRefreshDate != nil, moveError == nil, let result else { return nil }
                    return .orphans(result, source: .window, sizes: ReportSizes(details.sizes, issues: details.issues))
                }
                .disabled(moving)
                if scanning {
                    Button { stopSearch() } label: { Label("Stop", systemImage: "stop.circle") }
                        .help("Stop")
                } else {
                    Button { startSearch() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .help("Refresh")
                        .disabled(moving)
                }
            }
            WindowPanels(inspector: $infoSidebar)
        }
    }

    @ViewBuilder
    private func empty(_ review: FileReviewSelection) -> some View {
        if scanning {
            ProgressView("Scanning...")
        } else if !warning {
            Color.clear
        } else if result == nil {
            UtilityListEmptyState(message: "Scan stopped", icon: "stop.circle", action: "Scan", perform: startSearch)
        } else if result?.paths.isEmpty == false {
            if review.hiddenCount > 0 {
                // The selection bar owns the single Clear Search action.
                Text("No matching files").font(.headline)
            } else {
                UtilityListEmptyState(message: "No matching files", icon: "magnifyingglass",
                                      action: "Clear Search") { search = "" }
            }
        } else if result?.missingOwners == true {
            UtilityListEmptyState(message: "Cannot verify app ownership.", icon: "exclamationmark.triangle",
                                  action: "Retry", perform: startSearch)
        } else if issues.isEmpty {
            UtilityListEmptyState(message: "No orphaned files found", icon: "checkmark.circle",
                                  action: "Refresh", perform: startSearch)
        } else {
            UtilityListEmptyState(message: "No files found in the locations scanned.", icon: "folder",
                                  action: "Retry", perform: startSearch)
        }
    }

    @ViewBuilder
    private func list(_ review: FileReviewSelection) -> some View {
        if review.visible.isEmpty {
            empty(review).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let visible = ordered(review.visible)
            ScrollView {
                LazyVStack(spacing: 0) {
                    if viewMode == .simple {
                        rows(visible)
                    } else {
                        let groups = Dictionary(grouping: visible) { categorizeFile($0) }
                        ForEach(FileCategory.allCases) { category in
                            if let files = groups[category] {
                                groupHeader(category, files: files, review: review)
                                if !collapsed.wrappedValue.contains(category) {
                                    rows(files).padding(.leading, 24)
                                }
                            }
                        }
                    }
                }
            }
            .scrollIndicators(scrollIndicators ? .automatic : .never)
        }
    }

    private func rows(_ files: [URL]) -> some View {
        ForEach(files, id: \.self) { path in
            VStack(spacing: 0) {
                ZombieFileDetailsItem(details: details, path: path, isSelected: binding(for: path), calculating: scanning)
                if path != files.last { Divider() }
            }
        }
    }

    private func groupHeader(_ category: FileCategory, files: [URL], review: FileReviewSelection) -> some View {
        let isCollapsed = collapsed.wrappedValue.contains(category)
        let selected = review.visibleSelection.intersection(files).count
        let eligible = review.bulkSelectable.intersection(files).count
        let all = review.deselects(files)
        let title = LocalizedStringKey(category.rawValue)
        let action: LocalizedStringKey = all ? "Deselect all files in this category" : "Select all files in this category"
        return HStack(spacing: 10) {
            Button {
                let next = review.toggling(files)
                if !all { collapsed.wrappedValue.remove(category) }
                selection = next
            } label: {
                Label(action, systemImage: all ? "checkmark.square.fill" : selected > 0 ? "minus.square.fill" : "square")
                    .labelStyle(.iconOnly)
                    .imageScale(.large)
            }
            .buttonStyle(.borderless)
            .accessibilityValue(Text("\(selected) of \(eligible) selected"))
            .accessibilityHint(Text(title))
            .help(Text(action))
            .disabled(eligible == 0)

            Button {
                withAnimation(animationEnabled && !reduceMotion ? .easeInOut(duration: 0.2) : nil) {
                    if isCollapsed { collapsed.wrappedValue.remove(category) }
                    else { collapsed.wrappedValue.insert(category) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isCollapsed ? "chevron.forward" : "chevron.down")
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                        .accessibilityHidden(true)
                    Label(title, systemImage: category.icon)
                    Text(files.count, format: .number).monospacedDigit().foregroundStyle(ThemeColors.metadataLabel)
                }
                .font(.headline)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isCollapsed ? Text("Collapsed") : Text("Expanded"))

            Spacer(minLength: 4)
            if !scanning {
                Text(verbatim: details.total(files)).monospacedDigit()
            }
        }
        .padding(.vertical, 10)
    }

    private func binding(for file: URL) -> Binding<Bool> {
        Binding(get: { selection.contains(file) }, set: { selected in
            guard !scanning, !moving, result?.identities[file]?.locked == false,
                  FileReviewSelection.canSelect(file) else { return }
            if selected { selection.insert(file) } else { selection.remove(file) }
        })
    }

    @ViewBuilder
    private func footer(_ review: FileReviewSelection) -> some View {
        if moving {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                if history.isRestoring { Text("Restoring...") }
                else { Text("Moving to Trash…") }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        } else if !scanning && !selection.isEmpty {
            let folded = review.foldedSelection
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 12) {
                    if review.hiddenCount > 0 {
                        Label("\(review.hiddenCount) selected outside search", systemImage: "eye.slash")
                        Spacer()
                        Button("Clear Search") { search = "" }
                    } else if !folded.isEmpty {
                        Label("\(folded.count) selected in collapsed groups", systemImage: "eye.slash")
                        Spacer()
                        Button("Show Selected") { reveal(folded) }
                    } else if let targets = review.removalTargets {
                        selectionActions(review, targets: targets)
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 20)
            }
            .background(.background)
        }
    }

    private func selectionActions(_ review: FileReviewSelection, targets: Set<URL>) -> some View {
        let controls = HStack(spacing: 12) {
            Button {
                let next = review.toggling()
                reveal(next)
                selection = next
            } label: {
                if query.isEmpty {
                    Text(review.allSelected ? "Deselect All" : "Select All")
                } else {
                    Text(review.allSelected ? "Deselect Results" : "Select Results")
                }
            }
            Menu("Actions") {
                Button("Exclude \(targets.count) Selected") { exclude(targets) }
                Menu("Link Selected to App") {
                    ForEach(appState.sortedApps, id: \.id) { app in
                        Button(app.appName) { exclude(targets, link: app.path) }
                    }
                }
                .disabled(appState.sortedApps.isEmpty)
            }
            .fixedSize()
        }
        let removal = HStack(spacing: 12) {
            Text(verbatim: details.total(targets)).monospacedDigit()
            Button(role: .destructive) { remove(targets) } label: {
                Label("Delete \(targets.count) Selected", systemImage: "trash")
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack {
                controls
                Spacer(minLength: 12)
                removal
            }
            VStack(spacing: 8) {
                controls.frame(maxWidth: .infinity, alignment: .leading)
                removal.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func exclude(_ targets: Set<URL>, link: URL? = nil) {
        guard !moving, !scanning, foldedSelection.isEmpty, let result,
              FileReviewSelection.permits(targets, files: result.paths, query: search, selected: selection)
        else { return }
        let paths = targets.sorted { $0.path < $1.path }
        if let link { ZombieFileStorage.shared.addAssociations(appPath: link, files: paths) }
        fsm.addPathsZ(paths.map(\.path))
        selection = []
    }

    private func stopSearch() {
        request?.cancel()
        request = nil
        reviewID = UUID()
        selection = []
        result = nil
        details = OrphanFileDetails()
        lastRefreshDate = nil
        input = nil
        moveError = nil
    }

    private func startSearch() {
        guard warning, !moving, appState.currentPage == .orphans else { return }
        stopSearch()
        let scan = OrphanScan(locations: locations, fsm: fsm)
        let progress = Progress(totalUnitCount: -1)
        input = scan
        request = progress
        consoleManager.appendOutput("Starting orphan file search...\n", source: CurrentPage.orphans.title)
        Task { @MainActor in
            let found = await Task.detached(priority: .userInitiated) {
                scan.run(cancellation: progress)
            }.value
            guard request === progress, !found.cancelled, !progress.isCancelled,
                  appState.currentPage == .orphans else { return }
            result = found
            let measured = await Task.detached(priority: .userInitiated) {
                OrphanFileDetails.read(found, cancellation: progress)
            }.value
            guard request === progress, !progress.isCancelled, appState.currentPage == .orphans else { return }
            details = measured
            request = nil
            lastRefreshDate = Date()
            let unknown = issues.filter { $0.kind == .sizeUnavailable }.count
            let message = issues.isEmpty ? "Found \(found.paths.count) possible leftovers."
                : "Candidates \(found.paths.count), read errors \(issues.count - unknown), unavailable sizes \(unknown)."
            consoleManager.appendOutput(message + "\n", source: CurrentPage.orphans.title)
        }
    }

    private func remove(_ targets: Set<URL>) {
        guard let input, let result, !moving else { return }
        let id = reviewID
        func stillReviewing() -> Bool {
            id == reviewID && appState.currentPage == .orphans && !scanning && foldedSelection.isEmpty
                && input == OrphanScan(locations: locations, fsm: fsm)
                && FileReviewSelection.permits(targets, files: result.paths, query: search, selected: selection)
        }
        guard stillReviewing() else { return }
        showCustomAlert(enabled: confirmAlert, title: String(localized: "Warning"),
                        message: String(localized: "Are you sure you want to remove these files?"),
                        style: .warning, onOk: {
            Task { @MainActor in
                guard !moving, stillReviewing() else { return }
                appState.isMovingToTrash = true
                defer { appState.isMovingToTrash = false }
                moveError = nil
                let current = await Task.detached(priority: .userInitiated) { input.run() }.value
                guard stillReviewing() else { return }
                guard current.complete else {
                    moveError = current.issues.first?.reason ?? String(localized: "Scan incomplete")
                    return
                }
                guard current.confirms(targets, reviewed: result.identities) else {
                    moveError = String(localized: "Files or app ownership changed. Refresh before removing them.")
                    return
                }
                let moved = await FileManagerUndo.shared.moveReviewedFiles(
                    targets, reviewed: result.identities, appName: String(localized: "Orphaned Files"),
                    stillReviewing: stillReviewing)
                guard stillReviewing() else { return }
                self.result = OrphanScan.Result(paths: result.paths.filter { !moved.contains($0) },
                                                identities: result.identities.filter { !moved.contains($0.key) },
                                                issues: result.issues, cancelled: false)
                if !moved.isEmpty { lastRefreshDate = nil }
                reviewID = UUID()
                selection.subtract(moved)
                if moved != targets {
                    moveError = String(localized: "Couldn’t move all items to Trash. Refresh to check the list.")
                }
                consoleManager.appendOutput("Moved \(moved.count) of \(targets.count) items to Trash.\n",
                                            source: CurrentPage.orphans.title)
            }
        })
    }
}

struct ZombieFileDetailsItem: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var fsm: FolderSettingsManager
    let details: OrphanFileDetails
    let path: URL
    @Binding var isSelected: Bool
    var calculating = false
    @State private var displayName: String?

    private func showInFinder() {
        NSWorkspace.shared.selectFile(path.path, inFileViewerRootedAtPath: path.deletingLastPathComponent().path)
    }

    private nonisolated static func localizedName(for path: URL) async -> String {
        showLocalized(url: path)
    }

    var body: some View {
        let name = displayName ?? path.lastPathComponent
        let locked = details.locked.contains(path)
        HStack(spacing: 12) {
            Toggle(isOn: $isSelected) {
                Text(verbatim: name)
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(locked || !FileReviewSelection.canSelect(path))
            .accessibilityLabel(Text(verbatim: name))
            .accessibilityHint(Text(verbatim: path.path))

            Button(action: showInFinder) {
                HStack(spacing: 10) {
                    Group {
                        if let icon = details.icons[path] {
                            Image(nsImage: icon).resizable().scaledToFit()
                        } else {
                            Image(systemName: "doc").font(.title2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 30, height: 30)
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(verbatim: name)
                                .font(.headline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let image = folderImages(for: path.path) { image }
                        }
                        path.path.pathWithArrows()
                            .font(.callout)
                            .foregroundStyle(ThemeColors.metadataLabel)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: path.path))
            .accessibilityLabel("Show in Finder")
            .accessibilityValue(Text(verbatim: path.path))

            Spacer(minLength: 0)
            if locked {
                Label("Locked", systemImage: "lock")
                    .help(AppFileMatch.locked.explanation)
                    .fixedSize()
            }
            if !calculating {
                Text(verbatim: details.total([path]))
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .padding(.vertical, 8)
        .task(id: path) {
            guard displayName == nil else { return }
            let localized = await Self.localizedName(for: path)
            if !Task.isCancelled { displayName = localized }
        }
        .contextMenu {
            Button("Copy Path") {
                copyToClipboard(text: path.path)
            }
            Button("Show in Finder", action: showInFinder)
            Divider()
            Menu("Link To") {
                ForEach(appState.sortedApps, id: \.id) { app in
                    Button(app.appName) {
                        ZombieFileStorage.shared.addAssociations(appPath: app.path, files: [path])
                        fsm.addPathZ(path.path)
                    }
                }
            }
            Button("Exclude") { fsm.addPathZ(path.path) }
        }
    }
}
