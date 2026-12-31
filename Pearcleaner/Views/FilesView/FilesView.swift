// Modified for the personal Pear Review build on 2026-12-30.
// Modified for the personal Pear Review build: macOS 27 compatibility.
// Revised the review inspector and window controls on 2026-12-29.
//
//  FilesView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/1/23.
//

import AlinFoundation
import Foundation
import SwiftUI

private struct FileScanProgressView: View {
    let scan: FileScanPreview
    let app: AppInfo
    let cancel: () -> Void

    private var status: LocalizedStringKey {
        switch scan.stage {
        case .directories: return "Scanning..."
        case .spotlight: return "Searching Spotlight…"
        case .sizes: return "Calculating file sizes…"
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(status)
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(scan.paths, id: \.self) { url in
                        HStack(spacing: 12) {
                            if url.path == app.path.path, let icon = app.appIcon {
                                Image(nsImage: icon).resizable().frame(width: 30, height: 30)
                            } else {
                                Image(systemName: url.hasDirectoryPath ? "folder" : "doc")
                                    .font(.title2)
                                    .frame(width: 30)
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: url.lastPathComponent).font(.title3)
                                Text(verbatim: (url.path as NSString).abbreviatingWithTildeInPath)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(url.path)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10)
                        Divider()
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }
}

private struct CompactScanWarnings: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var compactScanWarnings: Bool {
        get { self[CompactScanWarnings.self] }
        set { self[CompactScanWarnings.self] = newValue }
    }
}

struct FileScanWarning: View {
    private let summary: ScanIssueSummary
    private let message: LocalizedStringKey?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.compactScanWarnings) private var compact
    // Changing the available height must never open a popover on its own.
    @State private var expandedInline = false
    @State private var showPopover = false

    init(problems: [FileScanIssue], message: LocalizedStringKey? = nil) {
        summary = ScanIssueSummary(problems)
        self.message = message
    }

    private var warningLabel: some View {
        Label {
            if let message {
                if summary.onlySizesUnavailable {
                    Text(verbatim: summary.headline)
                } else {
                    Text("\(Text(message)) · \(summary.headline)")
                }
            } else {
                Text(verbatim: summary.reviewMessage)
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        Group {
            if compact {
                Button { showPopover.toggle() } label: {
                    HStack(spacing: 6) {
                        warningLabel
                        Image(systemName: "info.circle").accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .help("Show Details")
                .popover(isPresented: $showPopover) {
                    issueList.frame(width: 390, height: 210).padding()
                        .modifier(PopoverKeyboardFocus())
                }
                .onDisappear { showPopover = false }
            } else {
                DisclosureGroup(isExpanded: $expandedInline) {
                    issueList.frame(maxHeight: 160)
                } label: {
                    warningLabel
                }
            }
        }
        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
    }

    private var issueList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(summary.sections) { section in
                        if summary.sections.count == 1 {
                            if section.kind == .timedOut || section.kind == .notStarted {
                                Text(verbatim: section.kind.displayName)
                            }
                            paths(in: section)
                        } else {
                            DisclosureGroup("\(section.kind.displayName) (\(section.issues.count))") {
                                paths(in: section)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Keep this reachable even when dozens of paths fill the list.
            if summary.hasDeniedAccess {
                Button("Open Privacy Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .fixedSize()
            }
        }
    }

    private func paths(in section: ScanIssueSummary.Section) -> some View {
        let reason = section.commonReason
        let showReason = reason == nil && (section.kind == .permission || section.kind == .other)
        return LazyVStack(alignment: .leading, spacing: 6) {
            if let reason {
                Text(verbatim: reason)
            }
            if !section.containerMetadata.isEmpty {
                DisclosureGroup("Unverified container owners (\(section.containerMetadata.count))") {
                    issuePaths(section.containerMetadata, showReason: showReason)
                }
            }
            issuePaths(section.remaining, showReason: showReason)
        }
        .textSelection(.enabled)
    }
    private func issuePaths(_ issues: [FileScanIssue], showReason: Bool) -> some View {
        ForEach(issues) { issue in
            Text(verbatim: showReason && !issue.reason.isEmpty
                 ? "\(issue.path)\n\(issue.reason)" : issue.path)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

}

struct FilesView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var fsm: FolderSettingsManager
    @EnvironmentObject var locations: Locations
    @State private var showPop: Bool = false
    @State private var windowController = WindowManager()
    @AppStorage("settings.sentinel.enable") private var sentinel: Bool = false
    @AppStorage("settings.general.brew") private var brew: Bool = false
    //    @AppStorage("settings.general.selectedSort") var selectedSortAlpha: Bool = true
    @AppStorage("settings.general.selectedSort") var selectedSort: SortOptionList = .name
    @AppStorage("settings.interface.fileListViewMode") private var viewMode: FileListViewMode = .simple
    @AppStorage("settings.general.filesWarning") private var warning: Bool = false
    @AppStorage("settings.interface.animationEnabled") private var animationEnabled: Bool = true
    @AppStorage("settings.general.confirmAlert") private var confirmAlert: Bool = false
    @AppStorage("settings.interface.details") private var detailsEnabled: Bool = true
    @AppStorage("settings.general.oneshot") private var oneShotMode: Bool = false
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false
    @State private var showAlert = false
    @Environment(\.colorScheme) var colorScheme
    @State private var sortedFiles: [URL] = []
    @State private var fileSearch = ""
    @State private var collapsedCategories = Set<FileCategory>()
    @State private var collapsedMatches = Set<FileCategory>()

    // Both the action bar and the final authorization check read this state.
    private var collapsed: Binding<Set<FileCategory>> {
        fileSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? $collapsedCategories : $collapsedMatches
    }

    private var foldedSelection: Set<URL> {
        guard viewMode == .categorized, !collapsed.wrappedValue.isEmpty else { return [] }
        let hidden = collapsed.wrappedValue
        let bundle = appState.appInfo.targetBundle
        return appState.selectedItems.filter { hidden.contains(categorizeFile($0, bundle: bundle)) }
    }

    @State private var moveIssue: FileMoveIssue?
    @Binding var infoSidebar: Bool
    @AppStorage("settings.general.searchSensitivity") private var globalSensitivityLevel: SearchSensitivityLevel = .strict
    @State private var permissionsSheetWindow: NSWindow?

    @ViewBuilder private var scanWarningActions: some View {
        FileScanWarning(problems: appState.fileScanIssues)
        if appState.fileScanIssues.contains(where: { $0.kind == .timedOut || $0.kind == .notStarted }) {
            Button("Retry with longer wait") {
                showAppInFiles(appInfo: appState.appInfo, appState: appState,
                               locations: locations, waitForSlowLocations: true)
            }
            .disabled(appState.isMovingToTrash)
        }
    }

    var body: some View {

        VStack(alignment: .center) {
            if !appState.fileScanIssues.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top) { scanWarningActions }
                    VStack(alignment: .leading, spacing: 6) { scanWarningActions }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 12)
            }
            if let scan = appState.fileScan {
                FileScanProgressView(scan: scan, app: appState.appInfo) {
                    guard appState.fileScan?.request === scan.request else { return }
                    appState.currentView = .empty
                }
            } else {
                FileListView(
                    collapsed: collapsed,
                    foldedSelection: foldedSelection,
                    searchText: $fileSearch,
                    sortedFiles: sortedFiles,
                    viewMode: viewMode,
                    locations: locations,
                    windowController: windowController,
                    moveIssue: moveIssue,
                    refreshFiles: refreshFiles,
                    handleUninstallAction: handleUninstallAction,
                    removeSingleZombieAssociation: removeSingleZombieAssociation,
                    removePath: removePath
                )
            }
        }
        .frame(minWidth: 320)
        .sheet(
            isPresented: $showAlert,
            content: {
                VStack(spacing: 10) {
                    Text("Important")
                        .font(.headline)
                    Divider()
                    Spacer()
                    Text(
                        "Always confirm the files marked for removal. In rare cases, unrelated files may be found when app names are too similar."
                    )
                    .font(.subheadline)
                    Spacer()
                    Button("Close") {
                        warning = true
                        showAlert = false
                    }
                    .buttonStyle(
                        SimpleButtonStyle(
                            icon: "x.circle.fill", label: String(localized: "Close"),
                            help: String(localized: "Dismiss")))  //                Spacer()
                }
                .padding(15)
                .frame(width: 400, height: 250)
                .background(GlassEffect(material: .hudWindow, blendingMode: .behindWindow))
            }
        )
        .onChange(of: fileSearch) { _ in collapsedMatches.removeAll() }
        .onChange(of: appState.appInfo.fileSize) { _ in updateSortedFiles() }
        .onChange(of: fsm.fileFolderPathsApps) { _ in refreshForSettings() }
        .onChange(of: fsm.folderPaths) { _ in refreshForSettings() }
        .onChange(of: appState.fileScan?.request) { request in
            if request != nil {
                fileSearch = ""
                collapsedCategories.removeAll()
                collapsedMatches.removeAll()
                moveIssue = nil
            }
        }
        .onAppear {
            updateSortedFiles()
            if !warning {
                showAlert = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("FileSearchViewShouldRefresh"))) { _ in
            // Refresh current app's files
            if !appState.isMovingToTrash && !appState.appInfo.bundleIdentifier.isEmpty {
                let currentAppInfo = appState.appInfo
                showAppInFiles(appInfo: currentAppInfo, appState: appState, locations: locations)
            }
        }
        .onChange(of: selectedSort) { _ in updateSortedFiles() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ReviewOptionsMenu(mode: $viewMode, sort: $selectedSort, canExport: canExportReport) {
                    let app = appState.appInfo
                    guard canExportReport, let sensitivity = app.reviewSensitivity else { return nil }
                    return .application(app, sensitivity: sensitivity, paths: Array(app.fileSize.keys),
                                        reviewed: app.reviewedFiles, reasons: app.reviewReasons,
                                        issues: appState.fileScanIssues, source: .window,
                                        sizes: ReportSizes(app.fileSize, unknown: app.unknownSizes))
                }
                Button(action: showPermissionsSheet) {
                    Label("Permissions", systemImage: "lock.shield")
                }
                .help("View TCC permissions for this app")
                Button(action: refreshFiles) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh")
                .disabled(appState.isMovingToTrash)
            }
            WindowPanels(inspector: $infoSidebar, help: "See app details")
        }

    }

    private var canExportReport: Bool {
        appState.fileScan == nil && appState.appInfo.reviewSensitivity != nil
            && !appState.isMovingToTrash && !UndoHistoryManager.shared.isRestoring && moveIssue == nil
    }

    private func refreshFiles() {
        guard !appState.isMovingToTrash else { return }
        let app = appState.appInfo
        GlobalConsoleManager.shared.appendOutput("Refreshing files for \(app.appName)...\n", source: CurrentPage.applications.title)
        withAnimation(Animation.easeInOut(duration: animationEnabled ? 0.35 : 0)) {
            showAppInFiles(appInfo: app, appState: appState, locations: locations)
        }
    }

    // A Homebrew uninstaller can affect items outside the file review. Keep
    // it separate from the default file-only action, even with alerts off.
    private func confirmRemoval(app: AppInfo, targets: Set<URL>, proceed: @escaping (ReviewedCask?) -> Void) {
        let size = app.displaySize(of: targets)
        let message = String(localized: "Move the selected files (\(size)) to Trash?")
        guard let cask = ReviewedCask(enabled: brew, name: app.cask, app: app.path,
                                     wrapped: app.wrapped, targets: targets) else {
            showCustomAlert(enabled: confirmAlert, title: app.appName, message: message,
                            okText: String(localized: "Move to Trash"), style: .warning, onOk: { proceed(nil) })
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = app.appName
        let scope = String(localized: "Uninstalling the Homebrew cask “\(cask.token)” can remove other files. Undo only restores the selected files.")
        alert.informativeText = message + "\n\n" + scope
        alert.addButton(withTitle: String(localized: "Move Files Only"))
        alert.addButton(withTitle: String(localized: "Move and Uninstall Cask"))
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn: proceed(nil)
        case .alertSecondButtonReturn: proceed(cask)
        default: break
        }
    }

    // Capture exactly the reviewed paths. A refresh of the same app also
    // invalidates a pending confirmation, even if its selections happen to match.
    private func handleUninstallAction(_ targets: Set<URL>) {
        let app = appState.appInfo
        let reviewID = appState.fileReviewID
        let page = appState.currentPage
        func stillReviewing() -> Bool {
            appState.currentPage == page && appState.currentView == .files && appState.fileScan == nil
                && appState.fileReviewID == reviewID && appState.appInfo.id == app.id
                && app.reviewAppRoots == fsm.folderPaths && app.reviewExclusions == fsm.fileFolderPathsApps
                && targets.allSatisfy { app.reviewedFiles[$0]?.locked == false }
                && FileReviewSelection.permits(targets, files: Array(appState.appInfo.fileSize.keys),
                                               query: fileSearch, selected: appState.selectedItems,
                                               names: appState.appInfo.fileDisplayNames, folded: foldedSelection)
        }
        guard !appState.isMovingToTrash, !UndoHistoryManager.shared.isRestoring, stillReviewing() else { return }
        confirmRemoval(app: app, targets: targets) { cask in
            Task { @MainActor in
                guard cask == nil || brew, !appState.isMovingToTrash, !UndoHistoryManager.shared.isRestoring, stillReviewing() else { return }
                moveIssue = nil
                appState.trashError = false
                appState.isMovingToTrash = true
                defer { appState.isMovingToTrash = false }
                let unchanged = await Task.detached(priority: .userInitiated) {
                    let index = InstalledAppIndex.discover(in: app.reviewAppRoots, includeSigning: false)
                    return app.reviewOwner?.matches(index) == true
                }.value
                guard stillReviewing() else { return }
                guard unchanged else {
                    moveIssue = FileMoveIssue(message: String(localized: "Files or app ownership changed. Refresh before removing them."),
                                              paths: [app.path])
                    return
                }
                let changed = await Task.detached(priority: .userInitiated) {
                    targets.filter { path in
                        guard let expected = app.reviewedFiles[path] else { return true }
                        return FileReviewIdentity(path) != expected
                    }.sorted { $0.path < $1.path }
                }.value
                guard stillReviewing() else { return }
                guard changed.isEmpty else {
                    moveIssue = FileMoveIssue(message: String(localized: "Files changed since the scan. Refresh before removing them."),
                                              paths: changed)
                    GlobalConsoleManager.shared.appendOutput("The file list changed. Refresh before retrying.\n",
                                                             source: CurrentPage.applications.title)
                    return
                }

                sendStopNotificationFW()
                defer { sendStartNotificationFW() }
                await killApp(appId: app.bundleIdentifier)
                guard stillReviewing() else { return }
                let moved = await FileManagerUndo.shared.moveReviewedFiles(
                    targets, reviewed: app.reviewedFiles, appName: app.appName, stillReviewing: stillReviewing)
                let inTrash = app.path.pathComponents.contains(".Trash")
                let wrapper = app.path.deletingLastPathComponent().deletingLastPathComponent()
                let appRemoved = moved.contains { path in
                    path.path == app.path.path || (app.wrapped && path.path == wrapper.path)
                }

                // Never apply an old request's UI changes to another app.
                if appRemoved { await removeApp(appState: appState, withPath: app.path) }
                guard stillReviewing() else { return }
                if !moved.isEmpty {
                    var remaining = appState.appInfo
                    remaining.reviewSensitivity = nil
                    for path in moved {
                        remaining.fileSize.removeValue(forKey: path)
                        remaining.fileIcon.removeValue(forKey: path)
                        remaining.fileDisplayNames.removeValue(forKey: path)
                        remaining.reviewedFiles.removeValue(forKey: path)
                        remaining.reviewReasons.removeValue(forKey: path)
                        remaining.unknownSizes.remove(path)
                    }
                    appState.appInfo = remaining
                    appState.selectedItems.subtract(moved)
                }
                guard moved == targets else {
                    moveIssue = FileMoveIssue(
                        message: String(localized: "Couldn’t move all items to Trash. Refresh to check the list."),
                        paths: targets.subtracting(moved).sorted { $0.path < $1.path })
                    GlobalConsoleManager.shared.appendOutput(
                        "Moved \(moved.count) of \(targets.count) items for \(app.appName). Review remaining paths.\n",
                        source: CurrentPage.applications.title)
                    return
                }
                GlobalConsoleManager.shared.appendOutput("Moved \(moved.count) items for \(app.appName) to Trash.\n",
                                                         source: CurrentPage.applications.title)
                if let cask, brew, cask.canRun(targets: targets, moved: moved) {
                    appState.isBrewCleanupInProgress = true
                    defer { appState.isBrewCleanupInProgress = false }
                    do {
                        try await HomebrewController.shared.uninstallReviewedCask(cask)
                    } catch {
                        GlobalConsoleManager.shared.appendOutput(
                            "Homebrew (\(cask.token)): \(error.localizedDescription)\n", source: CurrentPage.homebrew.title)
                        showCustomAlert(
                            title: String(localized: "Homebrew couldn’t uninstall “\(cask.token)”."),
                            message: String(localized: "The selected files are in the Trash. Check Homebrew before retrying."),
                            style: .warning)
                    }
                }
                guard appState.fileReviewID == reviewID else { return }
                if let index = appState.externalPaths.firstIndex(of: app.path) {
                    appState.externalPaths.remove(at: index)
                }
                await processRemainingApps(appWasRemoved: appRemoved || inTrash, reviewID: reviewID)
            }
        }
    }

    @MainActor
    private func processRemainingApps(appWasRemoved: Bool, reviewID: UUID) async {
        guard appState.fileReviewID == reviewID, appState.fileScan == nil, appState.currentView == .files else { return }
        if let nextApp = nextExternalApp() {
            showAppInFiles(appInfo: nextApp, appState: appState, locations: locations)
            return
        }
        if appWasRemoved {
            closeAppReview()
        }
        if oneShotMode && appState.externalMode && !appState.multiMode {
            NSApp.terminate(nil)
        }
    }

    private func nextExternalApp() -> AppInfo? {
        while let path = appState.externalPaths.first {
            if let next = AppInfoFetcher.getAppInfo(atPath: path) { return next }
            appState.externalPaths.removeFirst()
        }
        return nil
    }

    private func closeAppReview() {
        appState.selectedItems = []
        appState.appInfo = .empty
        withAnimation(Animation.easeInOut(duration: animationEnabled ? 0.35 : 0)) {
            appState.currentView = .empty
        }
    }

    private func removePath(_ path: URL) {
        appState.externalPaths.removeAll { $0 == path }
        guard appState.appInfo.path == path else { return }
        if let app = nextExternalApp() {
            showAppInFiles(appInfo: app, appState: appState, locations: locations)
        } else {
            closeAppReview()
        }
    }

    private func refreshForSettings() {
        guard !appState.isMovingToTrash, appState.currentView == .files,
              !appState.appInfo.bundleIdentifier.isEmpty else { return }
        showAppInFiles(appInfo: appState.appInfo, appState: appState, locations: locations)
    }

    private func updateSortedFiles() {
        let files = appState.appInfo.fileSize
        let names = appState.appInfo.fileDisplayNames
        let sort = selectedSort
        let bundle = appState.appInfo.targetBundle.path
        sortedFiles = files.keys.sorted { left, right in
            if sort == .size {
                let l = files[left, default: 0], r = files[right, default: 0]
                return l == r ? left.path < right.path : l > r
            }
            if (left.path == bundle) != (right.path == bundle) { return left.path == bundle }
            let l = sort == .name ? names[left] ?? left.lastPathComponent : left.path
            let r = sort == .name ? names[right] ?? right.lastPathComponent : right.path
            let order = l.localizedCaseInsensitiveCompare(r)
            return order == .orderedSame ? left.path < right.path : order == .orderedAscending
        }
    }

    private func removeSingleZombieAssociation(_ path: URL) {
        guard !appState.isMovingToTrash else { return }
        let app = appState.appInfo
        let storage = ZombieFileStorage.shared
        storage.removeAssociation(appPath: app.path, zombieFilePath: path)
        if storage.owners(of: path.path).isEmpty { fsm.removePathZ(path.path) }
        showAppInFiles(appInfo: app, appState: appState, locations: locations)
    }

    // MARK: - Show Permissions Sheet

    private func showPermissionsSheet() {
        guard let parentWindow = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else {
            return
        }

        let contentView = TCCPermissionViewer(
            bundleIdentifier: appState.appInfo.bundleIdentifier,
            appName: appState.appInfo.appName,
            onClose: {
                if let sheetWindow = self.permissionsSheetWindow {
                    parentWindow.endSheet(sheetWindow)
                }
                self.permissionsSheetWindow = nil
            }
        )

        let hostingController = NSHostingController(rootView: contentView)

        let sheetWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        sheetWindow.title = "TCC Permissions"
        sheetWindow.contentViewController = hostingController
        sheetWindow.isReleasedWhenClosed = false

        parentWindow.beginSheet(sheetWindow)
        self.permissionsSheetWindow = sheetWindow
    }

}

struct FileDetailsItem: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) var colorScheme
    @State private var isHovered = false
    @AppStorage("settings.interface.animationEnabled") private var animationEnabled: Bool = true
    let path: URL
    let removeAssociation: (URL) -> Void
    @Binding var isSelected: Bool

    var body: some View {

        let fileIcon = appState.appInfo.fileIcon[path]
        let iconImage = fileIcon.flatMap { $0.map(Image.init(nsImage:)) }
        let displaySize = appState.appInfo.displaySize(of: [path])

        HStack(alignment: .center, spacing: 10) {
            Button { isSelected.toggle() } label: {
                EmptyView()
            }
            .buttonStyle(CircleCheckboxButtonStyle(isSelected: isSelected))
            .disabled(!FileReviewSelection.canSelect(path) || appState.appInfo.reviewReasons[path] == .locked)
            .accessibilityLabel(Text(verbatim: (path.path as NSString).abbreviatingWithTildeInPath))
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            if let appIcon = iconImage {
                appIcon
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center) {
                    Text(verbatim: appState.appInfo.fileDisplayNames[path] ?? path.lastPathComponent)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                        .font(.title3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path.lastPathComponent)
                        .overlay {
                            if isHovered {
                                VStack {
                                    Spacer()
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(
                                            ThemeColors.shared(for: colorScheme).primaryText
                                                .opacity(0.5)
                                        )
                                        .frame(height: 1.5)
                                        .offset(y: 3)
                                }
                            }
                        }

                    if let match = appState.appInfo.reviewReasons[path] {
                        Label(match == .locked ? "Locked" : "Review", systemImage: match == .locked ? "lock" : "hand.raised")
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                            .fixedSize()
                            .help(match.explanation)
                            .accessibilityLabel(match.explanation)
                    } else if isNested(path: path) {
                        InfoButton(
                            text: String(
                                localized:
                                    "Application file is nested within subdirectories. To prevent deleting incorrect folders, Pear Review will leave these alone. You may manually delete the remaining folders if required."
                            ))
                    }

                    if let imageView = folderImages(for: path.path) {
                        imageView
                    }

                    if ZombieFileStorage.shared.isAssociated(path, with: appState.appInfo.path) {
                        Image(systemName: "link")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 13)
                            .foregroundStyle(
                                ThemeColors.shared(for: colorScheme).primaryText.opacity(0.5))
                    }

                }

                path.path.pathWithArrows()
                    .font(.callout)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    .help(path.path)

            }
            .onTapGesture {
                NSWorkspace.shared.selectFile(
                    path.path, inFileViewerRootedAtPath: path.deletingLastPathComponent().path)
            }
            .onHover { hovering in
                withAnimation(Animation.easeInOut(duration: animationEnabled ? 0.35 : 0)) {
                    self.isHovered = hovering
                }
            }

            Spacer(minLength: 0)

            Text(verbatim: displaySize)
                .monospacedDigit()
                .fixedSize()
                .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

        }
        .padding(.vertical, 8)
        .contextMenu {
            if path.path == appState.appInfo.targetBundle.path {
                Button("Open \(path.deletingPathExtension().lastPathComponent)") {
                    NSWorkspace.shared.open(path)
                }
                Divider()
            }
            Button("Copy Path") {
                copyToClipboard(text: path.path)
            }
            Button("View in Finder") {
                NSWorkspace.shared.selectFile(
                    path.path, inFileViewerRootedAtPath: path.deletingLastPathComponent().path)
            }
            if ZombieFileStorage.shared.isAssociated(path, with: appState.appInfo.path) {
                Button("Unlink File") {
                    removeAssociation(path)
                }
            }
        }

    }
}
