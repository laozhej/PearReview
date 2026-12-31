// Modified for the personal Pear Review build on 2026-12-30.
//
//  AppsListView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 3/4/24.
//

import SwiftUI

enum AppSidebarFocus: Hashable {
    case content
    case cell(URL)
}

struct AppsListView: View {
    let results: SidebarResults
    let grid: Bool
    let search: String
    let architecture: Arch?
    let submitRequest: Int
    let inspect: (AppInfo) -> Void
    private var filtering: Bool {
        !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || architecture != nil
    }
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var locations: Locations
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators = false
    @AppStorage("settings.interface.userAppsExpanded") private var userExpanded = true
    @AppStorage("settings.interface.systemAppsExpanded") private var systemExpanded = true
    @State private var userMatches = true
    @State private var systemMatches = true

    @Environment(\.layoutDirection) private var direction
    @ScaledMetric(relativeTo: .body) private var minimumWidth: CGFloat = 94
    @State private var columns = 1
    @FocusState private var focus: AppSidebarFocus?
    @State private var restoreFocusFor: URL?

    private var focusedPath: URL? {
        if case let .cell(path) = focus { return path }
        return selection.wrappedValue
    }

    private var users: Binding<Bool> { filtering ? $userMatches : $userExpanded }
    private var system: Binding<Bool> { filtering ? $systemMatches : $systemExpanded }

    private func visibleApp(at path: URL) -> AppInfo? {
        if users.wrappedValue, let app = results.user.first(where: { $0.path == path }) { return app }
        return system.wrappedValue ? results.system.first(where: { $0.path == path }) : nil
    }

    // Hiding a selection must not dismiss the detail pane or change the queue.
    private var selection: Binding<URL?> {
        Binding {
            guard appState.currentView == .files,
                  let app = visibleApp(at: appState.appInfo.path), appState.isReviewing(app) else { return nil }
            return app.path
        } set: { path in
            if let path, let app = visibleApp(at: path) { activate(app) }
        }
    }

    private func activate(_ app: AppInfo) {
        guard !appState.isMovingToTrash,
              let live = appState.sortedApps.first(where: {
                  $0.path == app.path && $0.bundleIdentifier == app.bundleIdentifier
              }), !appState.isReviewing(live) else { return }
        showAppInFiles(appInfo: live, appState: appState, locations: locations)
    }

    var body: some View {
        ScrollViewReader { proxy in
            Group {
                if grid {
                    gridContent(proxy)
                } else {
                    List(selection: selection) {
                        listSection("User", apps: results.user, expanded: users)
                        listSection("System", apps: results.system, expanded: system)
                    }
                    .listStyle(.sidebar)
                    .focused($focus, equals: .content)
                }
            }
            .accessibilityLabel("Applications")
            .background {
                if #available(macOS 27, *) {
                    AppSidebarKeyLoop { canFocus in
                        defer { restoreFocusFor = nil }
                        guard canFocus, let path = restoreFocusFor, selection.wrappedValue == path,
                              !appState.isMovingToTrash else { return }
                        focus = .content
                    }
                    .id(grid)
                }
            }
            .scrollIndicators(scrollIndicators ? .automatic : .never)
            .onChange(of: search) { _ in revealMatches() }
            .onChange(of: architecture) { _ in revealMatches() }
            .onChange(of: submitRequest) { _ in
                guard filtering, let first = results.first, !appState.isMovingToTrash else { return }
                revealMatches()
                activate(first)
                focus = .content
                proxy.scrollTo(first.path)
            }
            .onChange(of: grid) { _ in
                // Carry keyboard focus through an automatic layout change only
                // when it belonged to the visible selection, never a search field.
                let selected = selection.wrappedValue
                if #available(macOS 27, *) {
                    restoreFocusFor = focus == nil ? nil : selected
                }
                if let path = selected { proxy.scrollTo(path) }
            }
            .disabled(appState.isMovingToTrash)
        }
    }

    @ViewBuilder
    private func gridContent(_ proxy: ScrollViewProxy) -> some View {
        let content = ScrollView {
            LazyVStack(spacing: 12) {
                gridSection("User", apps: results.user, expanded: users)
                gridSection("System", apps: results.system, expanded: system)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
        }
        .focusable()
        .focused($focus, equals: .content)
        .onMoveCommand { command in
            guard focus != nil, !appState.isMovingToTrash else { return }
            let move: AppGridNavigation.Direction
            switch command {
            case .left: move = .left
            case .right: move = .right
            case .up: move = .up
            case .down: move = .down
            default: return
            }
            let navigation = AppGridNavigation(
                user: users.wrappedValue ? results.user.map(\.path) : [],
                system: system.wrappedValue ? results.system.map(\.path) : [],
                columns: columns)
            guard let path = navigation.destination(from: focusedPath, direction: move,
                                                    rightToLeft: direction == .rightToLeft),
                  let app = visibleApp(at: path) else { return }
            activate(app)
            focus = .content
            proxy.scrollTo(path)
        }

        if #available(macOS 14, *) {
            // Scope Return to the grid. The search editor, disclosure controls and
            // queue toggles must keep their own keyboard handling.
            // When a tile carries keyboard focus, its own ring replaces the
            // second rectangle around the entire scroll area.
            content.focusEffectDisabled(focus == .content && selection.wrappedValue != nil)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    guard focus != nil, press.modifiers.isEmpty, !appState.isMovingToTrash else { return .ignored }
                    let first = (users.wrappedValue ? results.user.first : nil)
                        ?? (system.wrappedValue ? results.system.first : nil)
                    guard let app = focusedPath.flatMap(visibleApp) ?? first else { return .ignored }
                    activate(app)
                    focus = .content
                    proxy.scrollTo(app.path)
                    return .handled
                }
        } else {
            content
        }
    }

    @ViewBuilder
    private func listSection(_ title: LocalizedStringKey, apps: [AppInfo], expanded: Binding<Bool>) -> some View {
        if !apps.isEmpty {
            if #available(macOS 14, *) {
                Section(isExpanded: expanded) {
                    rows(apps)
                } header: {
                    header(title, count: apps.count)
                }
            } else {
                DisclosureGroup(isExpanded: expanded) {
                    rows(apps)
                } label: {
                    header(title, count: apps.count)
                }
            }
        }
    }

    private func revealMatches() {
        userMatches = true
        systemMatches = true
    }

    @ViewBuilder
    private func appActions(_ app: AppInfo) -> some View {
        Button {
            inspect(app)
        } label: {
            Label("Show Details", systemImage: "info.circle")
        }
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([app.path])
        } label: {
            Label("Show in Finder", systemImage: "folder")
        }
    }

    private func rows(_ apps: [AppInfo]) -> some View {
        ForEach(apps, id: \.path) { app in
            AppListItems(appInfo: app)
                .tag(app.path)
                .contextMenu { appActions(app) }
        }
    }

    @ViewBuilder
    private func gridSection(_ title: LocalizedStringKey, apps: [AppInfo], expanded: Binding<Bool>) -> some View {
        if !apps.isEmpty {
            DisclosureGroup(isExpanded: expanded) {
                let item = GridItem(.adaptive(minimum: minimumWidth, maximum: minimumWidth * 1.4),
                                    spacing: AppGridNavigation.spacing)
                LazyVGrid(columns: [item], spacing: 0) {
                    ForEach(apps, id: \.path) { app in
                        GridAppItem(appInfo: app, focus: $focus) {
                            activate(app)
                            focus = .content
                        }
                        .contextMenu { appActions(app) }
                        .padding(.vertical, 4)
                    }
                }
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: Int.self) { geometry in
                    AppGridNavigation.columnCount(width: geometry.size.width, minimum: minimumWidth)
                } action: { columns = $0 }
                .padding(.top, 2)
            } label: {
                header(title, count: apps.count)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func header(_ title: LocalizedStringKey, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
            Text(count, format: .number).monospacedDigit()
        }
        .foregroundStyle(ThemeColors.metadataLabel)
        .accessibilityElement(children: .combine)
    }
}
