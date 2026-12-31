// Modified for the personal Pear Review build on 2026-12-30.
//
//  AppCommands.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/31/23.
//

import SwiftUI
import AlinFoundation

struct AppCommands: Commands {

    @ObservedObject var appState: AppState
    @ObservedObject private var history = UndoHistoryManager.shared
    let locations: Locations
    let fsm: FolderSettingsManager
    let updater: PersonalUpdater
    @AppStorage("settings.interface.animationEnabled") private var animationEnabled: Bool = true
    @AppStorage("settings.interface.hiddenPages") private var hiddenPagesData = Data()
    @State private var windowController = WindowManager()
    @ObservedObject private var debugLogger = UpdaterDebugLogger.shared

    init(appState: AppState, locations: Locations, fsm: FolderSettingsManager, updater: PersonalUpdater) {
        self.appState = appState
        self.locations = locations
        self.fsm = fsm
        self.updater = updater
    }

    // Menu items can be cached before a window becomes key. Check the live
    // destination when invoking a shortcut, including during sheet transitions.
    private var commandScope: WindowCommandScope {
        WindowCommandScope.resolve(in: NSApp.keyWindow, mainActive: appState.activeMainWindow != nil,
                                   modal: NSApp.modalWindow != nil, busy: appState.isMovingToTrash)
    }

    private var canHandleMainCommand: Bool { commandScope == .main }

    private var canExport: Bool {
        canHandleMainCommand && appState.currentPage == .applications
            && appState.currentView == .files && !appState.selectedItems.isEmpty
    }

    var body: some Commands {
        
        // Pearcleaner Menu
        CommandGroup(replacing: .appInfo) {

            Button {
                openAppSettingsWindow(tab: .about, updater: updater)
            } label: {
                Label("About \(Bundle.main.name)", systemImage: "info.circle.fill")
            }

            Divider()

            Button {
                openAppSettingsWindow(updater: updater)
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .keyboardShortcut(",", modifiers: .command)

            Button {
                reviewOwnBundle(appState: appState)
            } label: {
                Label("Move Pear Review to Trash…", systemImage: "trash")
            }
            .disabled(appState.isMovingToTrash || appState.isArchiving || history.isRestoring || !canHandleMainCommand)

        }

        
        
        // Leave standard Undo and Redo to the focused field editor. Restoring
        // removed files is independent of text edits, even when undo is empty.
        CommandGroup(after: .undoRedo) {
            Divider()

            Button {
                guard canHandleMainCommand, !history.isRestoring, !appState.showDeleteHistory,
                      let id = history.latestUndo else { return }
                Task { @MainActor in
                    await restoreRemovedFiles([id], appState: appState, fsm: fsm, locations: locations)
                }
            } label: {
                Label("Undo Removal", systemImage: "clear")
            }
            .keyboardShortcut("z", modifiers: [.command, .option])
            .disabled(history.latestUndo == nil || history.isRestoring || appState.isMovingToTrash
                      || appState.showDeleteHistory)

            Divider()

            Button {
                guard canHandleMainCommand, !history.isRestoring else { return }
                history.dismissIssue()
                appState.showDeleteHistory = true
            } label: {
                Label("Delete History", systemImage: "clock.arrow.circlepath")
            }
            .keyboardShortcut("y", modifiers: [.command, .shift])
            .disabled(history.history.isEmpty || history.isRestoring || appState.isMovingToTrash)

        }


        CommandGroup(after: .textEditing) {
            Button("Search") {
                switch commandScope {
                case .packageReview:
                    NotificationCenter.default.post(name: .focusPackageFiles, object: NSApp.keyWindow)
                case .main, .settings:
                    NotificationCenter.default.post(name: .focusUtilitySearch, object: NSApp.keyWindow)
                case .unavailable:
                    break
                }
            }
            .keyboardShortcut("f")
            .disabled(appState.isMovingToTrash)
        }

        // Keep shortcuts stable even when some pages are hidden.
        CommandGroup(after: .sidebar) {
            Menu {
                ForEach(CurrentPage.availablePages) { page in
                    Button {
                        guard canHandleMainCommand else { return }
                        appState.currentPage = page
                    } label: {
                        Label(page.title, systemImage: page.icon)
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String((page.rawValue + 1) % 10))))
                    .disabled(appState.isMovingToTrash)
                }
            } label: {
                Label("Navigate To", systemImage: "location.north.fill")
            }
        }

        // Tools Menu
        CommandMenu(Text("Tools", comment: "Tools Menu")) {

            Button {
                Task { @MainActor in
                    guard canHandleMainCommand, !history.isRestoring else { return }
                    switch appState.currentPage {
                    case .applications:
                        if appState.currentView == .files {
                            // User is viewing an app's files - refresh the files list
                            let currentAppInfo = appState.appInfo
                            updateOnMain {
                                appState.selectedItems = []
                            }
                            withAnimation(Animation.easeInOut(duration: animationEnabled ? 0.35 : 0)) {
                                showAppInFiles(appInfo: currentAppInfo, appState: appState, locations: locations)
                            }
                        } else {
                            appState.loadVolumeInfo()
                            withAnimation(Animation.easeInOut(duration: animationEnabled ? 0.35 : 0)) {
                                loadApps(folderPaths: fsm.folderPaths, useStreaming: true)
                            }
                        }
                    case .development:
                        NotificationCenter.default.post(name: NSNotification.Name("DevelopmentViewShouldRefresh"), object: nil)
                    case .fileSearch:
                        NotificationCenter.default.post(name: NSNotification.Name("FileSearchViewShouldRefresh"), object: nil)
                    case .homebrew:
                        NotificationCenter.default.post(name: NSNotification.Name("HomebrewViewShouldRefresh"), object: nil)
                    case .lipo:
                        NotificationCenter.default.post(name: NSNotification.Name("LipoViewShouldRefresh"), object: nil)
                    case .orphans:
                        NotificationCenter.default.post(name: NSNotification.Name("ZombieViewShouldRefresh"), object: nil)
                    case .packages:
                        NotificationCenter.default.post(name: NSNotification.Name("PackagesViewShouldRefresh"), object: nil)
                    case .plugins:
                        NotificationCenter.default.post(name: NSNotification.Name("PluginsViewShouldRefresh"), object: nil)
                    case .services:
                        NotificationCenter.default.post(name: NSNotification.Name("DaemonViewShouldRefresh"), object: nil)
                    case .updater:
                        NotificationCenter.default.post(name: NSNotification.Name("UpdaterViewShouldRefresh"), object: nil)
                    }
                }
            } label: {
                Label("Refresh", systemImage: "arrow.counterclockwise.circle")
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(appState.isMovingToTrash || history.isRestoring ||
                      (appState.currentPage == .homebrew && !HomebrewController.shared.isInstalled))

            Button
            {
                if canExport {
                    createTarArchive(appState: appState)
                }
            } label: {
                if appState.isArchiving {
                    Label("Saving archive…", systemImage: "archivebox")
                } else {
                    Label("Bundle Files...", systemImage: "archivebox")
                }
            }
            .keyboardShortcut("b", modifiers: .command)
            .disabled(!canExport || appState.isArchiving)

            Button
            {
                if canExport, !appState.appInfo.bundleIdentifier.isEmpty {
                    saveURLsToFile(appState: appState)
                }
            } label: {
                Label("Export File Paths...", systemImage: "square.and.arrow.up")
            }
            .keyboardShortcut("e", modifiers: .command)
            .disabled(appState.currentPage != .applications ||
                      appState.currentView != .files || appState.selectedItems.isEmpty || appState.isMovingToTrash)

            Button
            {
                if canExport, !appState.appInfo.bundleIdentifier.isEmpty {
                    saveURLsToFile(appState: appState, copy: true)
                }
            } label: {
                Label("Copy File Paths", systemImage: "square.and.arrow.up")
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(appState.currentPage != .applications ||
                      appState.currentView != .files || appState.selectedItems.isEmpty || appState.isMovingToTrash)

        }

        CommandGroup(after: .help) {
            // Debug options
            Button {
                withAnimation(Animation.easeInOut(duration: animationEnabled ? 0.35 : 0)) {
                    windowController.open(with: ConsoleView(), width: 600, height: 400)
                }
            } label: {
                Label("Debug Console", systemImage: "ladybug")
            }
            .keyboardShortcut("d", modifiers: .command)

            Button {
                // Export debug info to file
                exportDebugInfo(appState: appState)
            } label: {
                Label("Export Debug Info...", systemImage: "info.circle")
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])

            // Updater debug log export (only visible on Updater page)
            if appState.currentPage == .updater {
                Button {
                    exportUpdaterDebugInfo()
                } label: {
                    Label("Export Updater Debug Log...", systemImage: "arrow.triangle.2.circlepath.circle")
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(!debugLogger.hasLogs)
            }

            Divider()

            Button {
                NSWorkspace.shared.open(LicenseDocument.upstream)
            } label: {
                Label("Upstream Repository", systemImage: "arrow.up.right.square")
            }

        }


    }
}
