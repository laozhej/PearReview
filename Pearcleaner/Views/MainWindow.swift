// Modified for the personal Pear Review build on 2026-12-30.
//
//  MainWindow.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/5/23.
//

import AlinFoundation
import FinderSync
import Foundation
import SwiftUI

struct MainWindow: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var consoleManager = GlobalConsoleManager.shared
    @StateObject private var brewManager = HomebrewManager()
    @StateObject private var updateManager = UpdateManager.shared
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locations: Locations
    @EnvironmentObject var fsm: FolderSettingsManager
    @EnvironmentObject var updater: PersonalUpdater
    @EnvironmentObject var permissionManager: PermissionManagerLocal
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("settings.interface.animationEnabled") private var animationEnabled = true
    @AppStorage("settings.interface.hiddenPages") private var hiddenPagesData = Data()
    @AppStorage("settings.console.state") private var consoleStateData = Data()
    @Environment(\.controlActiveState) private var activeState
    @State private var windowID = UUID()
    @State private var contentHeight = WindowLayout.minimumHeight
    @State private var noticeHeight: CGFloat = 40
    @State private var isDraggingOver = false
    @AppStorage("settings.files.showSidebarOnLoad") private var showInspectorOnLoad = false
    @State private var fileInspectorOpen: Bool?
    @State private var reviewTitleWidth: CGFloat = 280
    @State private var history = NavigationHistory<UtilityLocation>()
    @State private var appArchitecture: Arch?
    @State private var appSearch = ""
    @AppStorage("settings.interface.appListLayout") private var appLayout = AppListLayout.automatic

    @AppStorage("settings.interface.badgeOverlaysEnabled") private var showNotices = true
    @State private var dismissedNotices: Set<WindowNotice.Kind> = []
    @State private var noticeSheet: WindowNotice.Kind?

    private var notices: [WindowNotice.Kind] {
        var values: [WindowNotice.Kind] = []
        if permissionManager.shouldShowPermissionWarning { values.append(.permissions) }
        if updater.updateAvailable { values.append(.update) }
        if updater.announcementAvailable { values.append(.announcement) }
        return values
    }

    private var activeNotice: WindowNotice.Kind? {
        showNotices ? notices.first { !dismissedNotices.contains($0) } : nil
    }

    var body: some View {

        pageContent
        .environment(\.compactScanWarnings, availablePageHeight < 520)
        .overlay {
            // Drop overlay
            if isDraggingOver {
                ZStack {
                    ThemeColors.shared(for: colorScheme).primaryBG
                        .ignoresSafeArea()

                    Image(systemName: "arrow.down")
                        .font(.system(size: 100))
                        .foregroundColor(ThemeColors.shared(for: colorScheme).primaryText)
                        .padding(40)
                        .background(
                            RoundedRectangle(cornerRadius: 20)
                                .strokeBorder(style: StrokeStyle(lineWidth: 5, dash: [10, 5]))
                                .foregroundColor(ThemeColors.shared(for: colorScheme).primaryText)
                        )
                }
                .transition(.opacity)
            }

        }
        .onAppear {
            trackWindow(activeState == .key)
            history.visit(UtilityLocation(appState))
        }
        .onChange(of: UtilityLocation(appState)) { history.visit($0) }
        .onChange(of: appState.currentView) { view in
            if view == .empty { fileInspectorOpen = nil }
            else if fileInspectorOpen == nil { fileInspectorOpen = showInspectorOnLoad }
        }
        .onChange(of: appState.isLoadingApps) { loading in
            if !loading { pruneHistory() }
        }
        .onChange(of: activeState) { trackWindow($0 == .key) }
        .onDisappear { trackWindow(false) }
        .sheet(item: $noticeSheet) { notice in
            switch notice {
            case .update: updater.getUpdateView()
            case .announcement: updater.getAnnouncementView()
            case .permissions: PermissionsSheetView()
            }
        }
        .background(backgroundView(color: ThemeColors.shared(for: colorScheme).primaryBG))
        .frame(minWidth: WindowLayout.minimumWidth, minHeight: WindowLayout.minimumHeight)
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.height.rounded(.down)
        } action: { height in
            if height > 0, height.isFinite { contentHeight = height }
        }
        .handlesExternalEvents(preferring: Set(arrayLiteral: "pear"), allowing: Set(arrayLiteral: "*"))
        .handleFileDrop(
            updater: updater,
            fsm: fsm,
            appState: appState,
            locations: locations,
            isTargeted: $isDraggingOver
        )
        .onOpenURL(perform: { url in
            let deeplinkManager = DeeplinkManager()
            deeplinkManager.manage(url: url, appState: appState, locations: locations)
        })
        .sheet(isPresented: $updater.sheet, content: {
            /// This will show the update sheet based on the frequency check function only
            updater.getUpdateView()
        })
        .sheet(isPresented: $appState.showDeleteHistory, content: {
            DeleteHistoryView()
                .environmentObject(appState)
                .environmentObject(locations)
                .environmentObject(fsm)
        })
        .onChange(of: hiddenPagesData) { _ in
            pruneHistory()
            let pages = CurrentPage.availablePages
            if !pages.contains(appState.currentPage), let first = pages.first {
                appState.currentPage = first
            }
        }
        .task {
            if let stored = try? JSONDecoder().decode(ConsoleState.self, from: consoleStateData) {
                consoleManager.showConsole = stored.isOpen
                consoleManager.consoleHeight = ConsoleState.clampedHeight(stored.height)
            }
        }
        .onChange(of: fsm.folderPaths) { paths in
            loadApps(folderPaths: paths, useStreaming: true)
        }
        .onChange(of: consoleManager.showConsole) { _ in saveConsoleState() }
        .task(id: consoleManager.consoleHeight) {
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            saveConsoleState()
        }
        .transaction { transaction in
            if reduceMotion || !animationEnabled {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    // Keep the spacer in the detail column. A root-level spacer belongs to
    // the sidebar and can strand the page controls next to the title.
    @ToolbarContentBuilder
    private var windowToolbar: some ToolbarContent {
        if #available(macOS 27, *) {
            ToolbarItemGroup(placement: .navigation) {
                Button { traverse(backward: true) } label: {
                    Label("Go Back", systemImage: "chevron.backward")
                }
                .keyboardShortcut("[", modifiers: .command)
                .help("Go Back")
                .accessibilityIdentifier("utility-back")
                .disabled(!history.canGoBack || appState.isMovingToTrash)

                Button { traverse(backward: false) } label: {
                    Label("Go Forward", systemImage: "chevron.forward")
                }
                .keyboardShortcut("]", modifiers: .command)
                .help("Go Forward")
                .accessibilityIdentifier("utility-forward")
                .disabled(!history.canGoForward || appState.isMovingToTrash)
            }
            ToolbarItem(placement: .navigation) { destinationMenu }
                .sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.flexible, placement: .navigation)
            if appState.currentPage == .applications && appState.currentView == .empty {
                ToolbarItem(placement: .primaryAction) {
                    Picker("App Layout", selection: $appLayout) {
                        AppLayoutChoices()
                    }
                    .pickerStyle(.segmented)
                    .labelStyle(.iconOnly)
                    .help("App Layout")
                    .accessibilityIdentifier("app-layout")
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItemGroup(placement: .primaryAction) {
                    SidebarFilterMenu(architecture: $appArchitecture, inToolbar: true)
                    Button {
                        appState.loadVolumeInfo()
                        loadApps(folderPaths: fsm.folderPaths, useStreaming: true)
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .help("Refresh")
                    .disabled(appState.isLoadingApps || appState.isMovingToTrash)
                }
            }
        } else {
            ToolbarItem(placement: .navigation) { destinationMenu }
        }
        if appState.currentPage == .applications && appState.currentView == .files {
            if #available(macOS 26, *) {
                ToolbarItem(placement: .principal) { reviewTitle }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) { reviewTitle }
            }
        }
        if let shortcut = notices.first(where: { $0 != activeNotice }) {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openNotice(shortcut, fromToolbar: true)
                } label: {
                    Image(systemName: shortcut.icon)
                        .foregroundStyle(shortcut.color)
                }
                .accessibilityLabel(Text(shortcut.title))
                .help(Text(shortcut.title))
            }
        }
    }

    private var destinationMenu: some View {
        Menu {
            Picker("Navigate To", selection: $appState.currentPage) {
                ForEach(CurrentPage.availablePages) { page in
                    Label(page.title, systemImage: page.icon)
                        .badge(page == .updater ? updateManager.totalUpdateCount : 0)
                        .tag(page)
                }
            }
            .pickerStyle(.inline)
        } label: {
            if #available(macOS 27, *) {
                Text(verbatim: appState.currentPage.title)
                    .font(.headline)
                    .lineLimit(1)
            } else {
                Label(appState.currentPage.title, systemImage: appState.currentPage.icon)
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
            }
        }
        .disabled(appState.isMovingToTrash)
        .help("Switch Utilities")
        .accessibilityLabel("Switch Utilities")
        .accessibilityValue(Text(appState.currentPage.title))
        .accessibilityIdentifier("switch-utilities")
    }

    private var reviewTitle: some View {
        HStack(spacing: 6) {
            Text(verbatim: appState.appInfo.appName)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: reviewTitleWidth)
                .accessibilityLabel(Text(verbatim: appState.appInfo.appName))
                .help(Text(verbatim: appState.appInfo.path.path))
            Button { appState.closeAppReview() } label: {
                Label("Close review", systemImage: "xmark.circle.fill")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.plain)
            .help("Close review")
            .disabled(appState.isMovingToTrash)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: appState.appInfo.appName))
    }

    private func pruneHistory() {
        let pages = Set(CurrentPage.availablePages)
        history.prune { location in
            pages.contains(location.page) &&
                (location.path == nil || appState.isLoadingApps || location.app(in: appState.sortedApps) != nil)
        }
    }

    private func traverse(backward: Bool) {
        guard activeState == .key, !appState.isMovingToTrash, NSApp.modalWindow == nil,
              let window = NSApp.keyWindow, window.attachedSheet == nil, window.sheetParent == nil,
              window.frameAutosaveName != "settings" else { return }
        pruneHistory()
        let destination = backward ? history.goBack() : history.goForward()
        guard let destination else { return }
        if destination.page != .applications {
            appState.currentPage = destination.page
        } else if destination.path == nil {
            appState.currentPage = .applications
            appState.closeAppReview()
        } else if let app = destination.app(in: appState.sortedApps) {
            appState.currentPage = .applications
            if appState.currentView != .files || appState.appInfo.path != app.path ||
                appState.appInfo.bundleIdentifier != app.bundleIdentifier {
                showAppInFiles(appInfo: app, appState: appState, locations: locations)
            }
        } else {
            // A refresh currently has a partial inventory. Stay put until the
            // app is available instead of attempting to open a stale path.
            if backward { _ = history.goForward() } else { _ = history.goBack() }
        }
    }

    // App-wide commands must leave a settings or auxiliary window in control.
    private func trackWindow(_ active: Bool) {
        if active {
            appState.activeMainWindow = windowID
        } else if appState.activeMainWindow == windowID {
            appState.activeMainWindow = nil
        }
    }

    private func saveConsoleState() {
        let state = ConsoleState(isOpen: consoleManager.showConsole, height: consoleManager.consoleHeight)
        if let encoded = try? JSONEncoder().encode(state), encoded != consoleStateData {
            consoleStateData = encoded
        }
    }

    private func openNotice(_ kind: WindowNotice.Kind, fromToolbar: Bool = false) {
        switch kind {
        case .permissions where !fromToolbar:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                NSWorkspace.shared.open(url)
            }
        default:
            noticeSheet = kind
        }
    }

    private var fileInspector: Binding<Bool> {
        Binding {
            appState.currentView == .files && (fileInspectorOpen ?? showInspectorOnLoad)
        } set: { open in
            if appState.currentView == .files { fileInspectorOpen = open }
        }
    }

    private func inspectApp(_ app: AppInfo) {
        guard !appState.isMovingToTrash, let current = appState.sortedApps.first(where: {
            $0.path == app.path && $0.bundleIdentifier == app.bundleIdentifier
        }) else { return }
        fileInspectorOpen = true
        if appState.currentView != .files || appState.appInfo.path != current.path ||
            appState.appInfo.bundleIdentifier != current.bundleIdentifier {
            showAppInFiles(appInfo: current, appState: appState, locations: locations)
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch appState.currentPage {
        case .applications:
            SidebarDetailLayout(applications: true, inspectorVisible: fileInspector.wrappedValue) {
                AppSearchView(search: $appSearch, architecture: $appArchitecture, inspect: inspectApp)
            } detail: {
                VStack(spacing: 0) {
                    switch appState.currentView {
                    case .empty:
                        MountedVolumeView()
                    case .files:
                        FilesView(infoSidebar: fileInspector)
                            .id(appState.appInfo.id)
                            .environmentObject(brewManager)
                    }
                    windowFooter
                }
                .onGeometryChange(for: CGFloat.self) { geometry in
                    // Leave room for history, the destination menu and Close
                    // before the inspector divider, even for long app names.
                    min(280, max(88, geometry.size.width.rounded(.down) - 210))
                } action: { reviewTitleWidth = $0 }
                .toolbar { windowToolbar }
            }
            // Keep the inspector outside the split. AppKit can then constrain
            // both dividers together when the window is resized.
            .utilityInspector(isPresented: fileInspector) {
                let app = appState.appInfo
                SidebarView(displaySizeTotal: app.displaySize(of: app.fileSize.keys))
                    .id(app.id)
                    .environmentObject(brewManager)
                    .disabled(appState.isMovingToTrash || appState.fileScan != nil)
            }
            .onExitCommand {
                if fileInspector.wrappedValue { fileInspector.wrappedValue = false }
                else { appState.closeAppReview() }
            }
        case .updater:
            AppsUpdaterView(navigation: { windowToolbar }, footer: { windowFooter })
                .environmentObject(brewManager)
                .environmentObject(updateManager)
        default:
            VStack(spacing: 0) {
                utility
                windowFooter
            }
            .toolbar { windowToolbar }
        }
    }

    @ViewBuilder
    private var utility: some View {
        switch appState.currentPage {
        case .orphans: ZombieView()
        case .development: EnvironmentCleanerView()
        case .lipo: LipoView()
        case .services: DaemonView()
        case .packages: PackageView()
        case .plugins: PluginsView()
        case .fileSearch: FileSearchView()
        case .homebrew: HomebrewView().environmentObject(brewManager)
        case .applications, .updater: EmptyView()
        }
    }

    private var showsConsole: Bool {
        consoleManager.showConsole && !(appState.currentPage == .applications && appState.currentView == .empty)
    }

    private var windowLayout: WindowLayout {
        WindowLayout(contentHeight: contentHeight, noticeHeight: activeNotice == nil ? 0 : noticeHeight)
    }

    private var consoleLimit: CGFloat {
        let reserve: CGFloat = switch appState.currentPage {
        case .packages, .fileSearch: 410
        case .applications, .orphans, .updater, .homebrew: 340
        default: 300
        }
        return windowLayout.consoleLimit(reserving: reserve)
    }

    private var availablePageHeight: CGFloat {
        let console = showsConsole ? WindowLayout.visibleConsole(consoleManager.consoleHeight, limit: consoleLimit) : 0
        return windowLayout.contentHeight - windowLayout.noticeHeight - console
    }

    // Status and logs belong to the detail column. Keep the sidebar full height,
    // including while a scan is in progress or the console is expanded.
    @ViewBuilder
    private var windowFooter: some View {
        if showsConsole {
            GlobalConsoleView(log: consoleManager.log, preferredHeight: $consoleManager.consoleHeight,
                              limit: consoleLimit)
                .transition(animationEnabled && !reduceMotion ? .move(edge: .bottom) : .identity)
        }
        if let kind = activeNotice {
            WindowNotice(kind: kind, open: { openNotice(kind) }, dismiss: {
                dismissedNotices.insert(kind)
            })
            .id(kind)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { measured in
                if measured > 0, measured.isFinite { noticeHeight = measured }
            }
        }
    }
}
