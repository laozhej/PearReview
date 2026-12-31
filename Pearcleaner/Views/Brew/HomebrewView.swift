// Modified for the personal Pear Review build on 2026-12-30.
//
//  HomebrewView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/01/25.
//

import SwiftUI
import AlinFoundation

enum HomebrewViewSection: String, CaseIterable {
    case browse = "Browse"
    case taps = "Taps"
    case autoUpdate = "Auto Update"
    case maintenance = "Maintenance"

    var icon: String {
        switch self {
        case .browse:
            return "magnifyingglass"
        case .taps:
            return "point.3.filled.connected.trianglepath.dotted"
        case .autoUpdate:
            return "clock.arrow.2.circlepath"
        case .maintenance:
            return "wrench.and.screwdriver.fill"
        }
    }
}

struct HomebrewView: View {
    @EnvironmentObject var brewManager: HomebrewManager
    @ObservedObject private var brewController = HomebrewController.shared
    @ObservedObject private var consoleManager = GlobalConsoleManager.shared
    @EnvironmentObject var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState
    @State private var selectedSection: HomebrewViewSection = .browse
    @State private var focusAfterSwitch = false
    @State private var drawerOpen: Bool = false
    @State private var selectedPackage: HomebrewSearchResult?
    @AppStorage("settings.interface.animationEnabled") private var animationEnabled: Bool = true

    private var sectionPicker: some View {
        Picker("Homebrew", selection: $selectedSection) {
            ForEach(HomebrewViewSection.allCases, id: \.self) { section in
                Label(section == .taps ? "Package sources" : LocalizedStringKey(section.rawValue), systemImage: section.icon)
                    .tag(section)
            }
        }
        .labelsHidden()
    }

    var body: some View {
        let installed = brewController.isInstalled
        VStack(spacing: 0) {
            if !installed {
                VStack(spacing: 12) {
                    Text("Homebrew Not Installed").font(.title2.weight(.semibold))
                    if let url = URL(string: "https://brew.sh") {
                        Link("Install Homebrew", destination: url)
                            .buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    if #unavailable(macOS 27) {
                        ViewThatFits(in: .horizontal) {
                            sectionPicker.pickerStyle(.segmented).fixedSize()
                            sectionPicker.pickerStyle(.menu)
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                    }

                    // Section Content
                    Group {
                        switch selectedSection {
                        case .browse:
                            SearchInstallSection(inspectedPackage: $selectedPackage, inspectorVisible: $drawerOpen)
                        case .taps:
                            TapManagementSection()
                        case .autoUpdate:
                            AutoUpdateSection()
                        case .maintenance:
                            MaintenanceSection()
                        }
                    }
                    .transition(.opacity)
                    .animation(animationEnabled && !reduceMotion ? .easeInOut(duration: 0.2) : .none, value: selectedSection)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .utilityInspector(isPresented: $drawerOpen, idealWidth: 320) {
                    if let selectedPackage {
                        PackageDetailsSidebar(package: selectedPackage, isCask: selectedPackage.isCask) {
                            drawerOpen = false
                        }
                    }
                }
                .onChange(of: selectedSection) { section in
                    drawerOpen = false
                    selectedPackage = nil
                    if focusAfterSwitch && section == .browse {
                        focusAfterSwitch = false
                        DispatchQueue.main.async {
                            NotificationCenter.default.post(name: .focusUtilitySearch, object: nil)
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .focusUtilitySearch)) { _ in
                    guard activeState == .key, selectedSection != .browse else { return }
                    focusAfterSwitch = true
                    selectedSection = .browse
                }
                .task {
                    // Load other data in parallel (installed packages loaded in SearchInstallSection)
                    async let taps: Void = brewManager.loadTaps()
                    async let version: Void = brewManager.loadBrewVersion()
                    async let cache: Void = brewManager.loadCacheSize()
                    async let analytics: Void = brewManager.checkAnalyticsStatus()
                    _ = await (taps, version, cache, analytics)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("HomebrewViewShouldRefresh"))) { _ in
            guard brewController.isInstalled, !brewController.isOperationRunning else { return }
            Task {
                switch selectedSection {
                case .browse:
                    await brewManager.loadInstalledPackages()
                    await brewManager.loadAvailablePackages(appState: appState, forceRefresh: true)
                case .taps:
                    await brewManager.loadTaps()
                case .autoUpdate:
                    HomebrewAutoUpdateManager.shared.refreshState()
                case .maintenance:
                    await brewManager.refreshMaintenance()
                }
            }
        }
        .toolbar {
            if #available(macOS 27, *), installed {
                ToolbarItem(placement: .principal) {
                    sectionPicker.pickerStyle(.segmented)
                        .labelStyle(.titleOnly)
                        .controlSize(.regular)
                        .accessibilityIdentifier("homebrew-sections")
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if brewController.isOperationRunning {
                    Button {
                        brewController.cancelOperation()
                    } label: {
                        Label("Stop", systemImage: "stop.circle")
                    }
                    .help("Cancel running Homebrew operation")
                } else if installed {
                    Button {
                        guard brewController.isInstalled, !brewController.isOperationRunning else { return }
                        Task {
                            switch selectedSection {
                            case .browse:
                                await brewManager.loadInstalledPackages()
                                await brewManager.loadAvailablePackages(appState: appState, forceRefresh: true)
                                // Refresh sortedApps to pick up newly installed casks with proper size
                                let folderPaths = await MainActor.run { FolderSettingsManager.shared.folderPaths }
                                await loadAppsAsync(folderPaths: folderPaths, useStreaming: false)
                                // Update categories to pick up latest app names from sortedApps and re-sort
                                await MainActor.run {
                                    brewManager.updateInstalledCategories()
                                }
                            case .taps:
                                await brewManager.loadTaps()
                            case .autoUpdate:
                                HomebrewAutoUpdateManager.shared.refreshState()
                            case .maintenance:
                                await brewManager.refreshMaintenance()
                            }
                        }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .help("Refresh")
                }
            }
            WindowPanels()
        }
        .onAppear { brewController.consoleEnabled = consoleManager.showConsole }
        .onChange(of: consoleManager.showConsole) { newValue in
            Task { @MainActor in
                brewController.consoleEnabled = newValue
            }
        }
    }
}
