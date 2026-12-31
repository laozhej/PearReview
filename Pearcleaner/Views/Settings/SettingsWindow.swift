// Modified for the personal Pear Review build on 2026-12-30.
//
//  SettingsWindow.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/31/23.
//

import SwiftUI
import AlinFoundation

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("settings.general.selectedTab") private var selectedTab: CurrentTabView = .general
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators = false
    @AppStorage("settings.general.searchSensitivity") private var sensitivity: SearchSensitivityLevel = .strict
    @State private var showPerms = false
    @State private var windowReady = false
    @State private var searchText = ""
    @State private var searchRequest = 0
    @State private var destination: SettingsItem?
    @State private var revealRequest = 0
    @State private var history = NavigationHistory<CurrentTabView>()
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.sidebarRowSize) private var rowSize
    @ObservedObject private var themeManager = ThemeManager.shared

    var body: some View {
        layout
            .task {
                // WindowManager configures the title bar after creating the hosting controller.
                // Publish the initial tab and its actions once the window is attached.
                await Task.yield()
                guard !Task.isCancelled else { return }
                if #available(macOS 27, *) { history.visit(selectedTab) }
                windowReady = true
            }
            .onChange(of: selectedTab) { tab in
                // Deep links and the About menu can target an already open settings window.
                if #available(macOS 27, *), windowReady { history.visit(tab) }
                if destination?.tab != tab { clearSearch() }
            }
            .onChange(of: activeState) { state in
                if #available(macOS 27, *), state == .key, history.current == nil {
                    history.visit(selectedTab)
                }
            }
            .onChange(of: sensitivity) { level in
                if level != .deep && destination == .logContent { destination = nil }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
                if (event.object as? NSWindow)?.frameAutosaveName == "settings" {
                    clearSearch()
                    history = NavigationHistory<CurrentTabView>()
                }
            }
            .sheet(isPresented: $showPerms) {
                PermissionsSheetView()
            }
    }

    @ViewBuilder
    private var layout: some View {
        if #available(macOS 27.0, *) {
            NavigationSplitView {
                sidebar
                    .environment(\.defaultMinListRowHeight, iconSize + 12)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            NativeSearchField(text: query, placeholder: String(localized: "Search"),
                                              identifier: "settings-search", request: searchRequest,
                                              submit: submitSearch)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            Divider()
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .focusUtilitySearch)) { _ in
                        if acceptsCommands { searchRequest &+= 1 }
                    }
                    .toolbar(removing: .sidebarToggle)
                    .navigationSplitViewColumnWidth(min: 195, ideal: 231, max: 300)
            } detail: {
                detailView
                    .background(theme(for: colorScheme).primaryBG)
                    .navigationTitle(windowReady ? selectedTab.title : "")
                    .toolbar { settingsToolbar }
            }
            .tint(customAccent)
        } else {
            HStack(spacing: 0) {
                sidebar
                    .scrollContentBackground(.hidden)
                    .padding(.top, 35)
                    .frame(width: 180)
                    .ifGlassMain()
                    .padding(8)
                detailView
                    .padding(.top)
            }
            .ignoresSafeArea(edges: .top)
            .background(backgroundView(color: theme(for: colorScheme).primaryBG))
            .toolbarBackground(.hidden, for: .windowToolbar)
            .toolbar { settingsToolbar }
        }
    }

    // Let the system accent follow the active window unless a custom theme is in use.
    private var customAccent: Color? {
        let colors = colorScheme == .dark ? themeManager.customDarkColorsString : themeManager.customLightColorsString
        return colors.isEmpty ? nil : theme(for: colorScheme).accent
    }

    private enum Selection: Hashable {
        case tab(CurrentTabView)
        case setting(SettingsItem)
    }

    private var searching: Bool { !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // Invalidate the old result before Return can select a new one in the same event cycle.
    private var query: Binding<String> {
        Binding(get: { searchText }, set: {
            destination = nil
            searchText = $0
        })
    }

    private var matches: [SettingsItem] {
        SettingsItem.matches(searchText, deepSearch: sensitivity == .deep)
    }

    private var selection: Binding<Selection?> {
        Binding {
            searching ? destination.map(Selection.setting) : .tab(selectedTab)
        } set: { choice in
            switch choice {
            case .tab(let tab): selectedTab = tab
            case .setting(let item): reveal(item)
            case nil: break
            }
        }
    }

    private func submitSearch() {
        guard acceptsCommands else { return }
        let results = matches
        // Returning to the search field with ⌘F keeps an existing result selected.
        if let destination, results.contains(destination) {
            reveal(destination)
        } else if let first = results.first {
            reveal(first)
        }
    }

    private func reveal(_ item: SettingsItem) {
        guard matches.contains(item) else { return }
        if item == .permissions {
            showPerms = true
            return
        }
        destination = item
        selectedTab = item.tab
        revealRequest &+= 1
    }

    private func clearSearch() {
        destination = nil
        searchText = ""
    }

    private var acceptsCommands: Bool {
        guard let window = NSApp.keyWindow, window.frameAutosaveName == "settings",
              window.attachedSheet == nil, window.sheetParent == nil, NSApp.modalWindow == nil,
              !showPerms else { return false }
        return (window.firstResponder as? NSTextView)?.hasMarkedText() != true
    }

    private func navigate(backward: Bool) {
        guard acceptsCommands else { return }
        let page = backward ? history.goBack() : history.goForward()
        guard let page else { return }
        clearSearch()
        selectedTab = page
    }

    private var sidebar: some View {
        List(selection: selection) {
            if #available(macOS 27, *), searching {
                let results = matches
                if results.isEmpty {
                    Text("No results found")
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                } else {
                    ForEach(CurrentTabView.allCases, id: \.self) { tab in
                        let items = results.filter { $0.tab == tab }
                        if !items.isEmpty {
                            Section(tab.title) {
                                ForEach(items) { item in
                                    if item == .permissions {
                                        // Present the sheet only on explicit activation, never just by arrowing past it.
                                        Button { reveal(item) } label: {
                                            Text(item.title)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .selectionDisabled()
                                    } else {
                                        Text(item.title)
                                            .lineLimit(3)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .tag(Selection.setting(item))
                                    }
                                }
                            }
                        }
                    }
                }
            } else if #available(macOS 27, *) {
                Section { pageRows([.general, .interface, .folders]) }
                Section { pageRows([.update]) }
                Section { pageRows([.about]) }
            } else {
                pageRows(CurrentTabView.allCases)
            }
        }
        .listStyle(.sidebar)
        .accessibilityLabel("Settings")
        .scrollIndicators(scrollIndicators ? .automatic : .never)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    versionButton
                    Spacer(minLength: 8)
                    permissionsButton
                }
                VStack(spacing: 8) {
                    permissionsButton
                    versionButton
                }
            }
            .buttonStyle(.borderless)
            .padding(12)
        }
    }

    private var iconSize: CGFloat {
        switch rowSize {
        case .small: 16
        case .large: 24
        default: 20
        }
    }

    private func pageRows(_ pages: [CurrentTabView]) -> some View {
        ForEach(pages, id: \.self) { tab in
            tabLabel(tab).tag(Selection.tab(tab))
        }
    }

    @ViewBuilder
    private func tabLabel(_ tab: CurrentTabView) -> some View {
        let label = Label {
            Text(tab.title)
        } icon: {
            if #available(macOS 27, *) {
                Image(systemName: tab.sidebarIcon)
                    .font(.system(size: iconSize * 0.63, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: iconSize, height: iconSize)
                    .background(tab.iconColor.gradient, in: RoundedRectangle(cornerRadius: iconSize * 0.23))
                    .opacity(activeState == .inactive ? 0.65 : 1)
            } else {
                Image(systemName: tab.sidebarIcon)
            }
        }
        label
    }

    private var versionButton: some View {
        Button {
            clearSearch()
            selectedTab = .about
        } label: {
            Text(verbatim: "v\(Bundle.main.version) (\(Bundle.main.buildVersion))")
                .monospacedDigit()
        }
        .accessibilityLabel("About")
        .accessibilityValue(Text(verbatim: "\(Bundle.main.version) (\(Bundle.main.buildVersion))"))
        .help("About")
    }

    private var permissionsButton: some View {
        Button("Permissions") { showPerms = true }
    }

    private var detailView: some View {
        ScrollViewReader { proxy in
            pane
                .environment(\.highlightedSetting, destination)
                .id(selectedTab)
                .task(id: revealRequest) {
                    guard destination != nil else { return }
                    await Task.yield()
                    // Typing, clearing the search or hiding a conditional control
                    // can invalidate the request while the new pane is laid out.
                    guard !Task.isCancelled, let destination, destination.tab == selectedTab,
                          matches.contains(destination) else { return }
                    proxy.scrollTo(destination, anchor: .center)
                }
        }
        .scrollIndicators(scrollIndicators ? .automatic : .never)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var pane: some View {
        switch selectedTab {
        case .general: GeneralSettingsTab()
        case .interface: InterfaceSettingsTab()
        case .folders: FolderSettingsTab()
        case .update: UpdateSettingsTab()
        case .about: AboutSettingsTab()
        }
    }

    @ToolbarContentBuilder
    private var settingsToolbar: some ToolbarContent {
        if #available(macOS 27, *), windowReady {
            ToolbarItemGroup(placement: .navigation) {
                Button { navigate(backward: true) } label: {
                    Label("Back", systemImage: "chevron.backward")
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!history.canGoBack)
                .help("Back")
                Button { navigate(backward: false) } label: {
                    Label("Forward", systemImage: "chevron.forward")
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!history.canGoForward)
                .help("Forward")
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if windowReady && selectedTab == .about {
                Link(destination: URL(string: "https://github.com/sponsors/alienator88")!) {
                    Label("Sponsor", systemImage: "heart")
                }
                .help("Sponsor")
            }
        }
    }
}

private extension CurrentTabView {
    var iconColor: Color {
        switch self {
        case .general: .gray
        case .interface: .indigo
        case .folders: .blue
        case .update: .green
        case .about: .blue
        }
    }

    var sidebarIcon: String {
        switch self {
        case .general: return "gearshape"
        case .interface: return "macwindow"
        case .folders: return "folder"
        case .update: return "arrow.down.circle"
        case .about: return "info.circle"
        }
    }
}
