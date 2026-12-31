// Modified for the personal Pear Review build on 2026-12-29.
//
//  UpdaterHiddenSidebar.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/16/25.
//

import Foundation
import SwiftUI
import AlinFoundation


// Main updater hidden sidebar view
struct UpdaterDetailsSidebar: View {
    @Binding var sources: UpdaterSourcesSettings
    @Binding var display: UpdaterDisplaySettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                UpdaterSourceCheckboxSection(sources: $sources, display: $display)
                Divider()
                UpdaterHiddenAppsSection()
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            UpdaterHiddenSidebarFooter()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.bar)
        }
    }
}

// Source checkboxes section component
struct UpdaterSourceCheckboxSection: View {
    @Binding var sources: UpdaterSourcesSettings
    @Binding var display: UpdaterDisplaySettings
    @EnvironmentObject var updateManager: UpdateManager

    private func enabled(_ flag: Binding<Bool>, source: UpdateSource) -> Binding<Bool> {
        Binding(get: { flag.wrappedValue }) { value in
            flag.wrappedValue = value
            if value {
                Task { await updateManager.scanIfNeeded(sources: [source]) }
            } else {
                updateManager.updatesBySource[source] = nil
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Update sources")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            HStack {
                Toggle(isOn: enabled($sources.appStore.enabled, source: .appStore)) {
                    Label("App Store", systemImage: ifOSBelow(macOS: 14) ? "cart.fill" : "storefront.fill")
                }
            }

            Toggle(isOn: enabled($sources.homebrew.enabled, source: .homebrew)) {
                Label("Homebrew", systemImage: "mug")
            }
            Toggle("Show auto-updating apps in Homebrew", isOn: Binding(
                get: { sources.homebrew.showAutoUpdates },
                set: { value in
                    sources.homebrew.showAutoUpdates = value
                    Task { await updateManager.scanIfNeeded(sources: [.homebrew]) }
                }
            ))
            .disabled(!sources.homebrew.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 20)

            Toggle(isOn: enabled($sources.sparkle.enabled, source: .sparkle)) {
                Label("Sparkle", systemImage: "sparkles")
            }
            Toggle("Enable pre-releases", isOn: Binding(
                get: { sources.sparkle.includePreReleases },
                set: { value in
                    sources.sparkle.includePreReleases = value
                    if value {
                        Task { await updateManager.scanIfNeeded(sources: [.sparkle]) }
                    } else {
                        updateManager.removePreReleaseApps(from: .sparkle)
                    }
                }
            ))
            .disabled(!sources.sparkle.enabled)
            .padding(.leading, 20)

            Divider()
            Text("Categories")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Toggle(isOn: $display.showCurrent) {
                Label("Current", systemImage: "checkmark.circle")
            }
            .help("Show apps that are already up-to-date")
            Toggle(isOn: $display.showUnsupported) {
                Label("Unsupported", systemImage: "questionmark.circle")
            }
            .help("Show apps without a supported update mechanism")
        }
        .toggleStyle(.checkbox)
    }

    // MARK: - Private Methods

}

// Hidden apps section component (combines header, list, and manual hide)
struct UpdaterHiddenAppsSection: View {
    @StateObject private var appState = AppState.shared
    @EnvironmentObject var updateManager: UpdateManager

    private var availableApps: [AppInfo] {
        let hiddenBundleIds = Set(updateManager.hiddenUpdates.map { $0.appInfo.bundleIdentifier })
        return appState.sortedApps.filter { !hiddenBundleIds.contains($0.bundleIdentifier) }
            .sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Text("Hidden")
                    Text(updateManager.hiddenUpdates.count, format: .number)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .font(.headline)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    let apps = availableApps
                    if apps.isEmpty {
                        Text("All updates are hidden")
                    } else {
                        ForEach(apps, id: \.path) { app in
                            Button { hideApp(app) } label: {
                                if let icon = app.appIcon {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .frame(width: 16, height: 16)
                                }
                                Text(verbatim: app.appName)
                            }
                        }
                    }
                } label: {
                    Label("Manually hide an app from update checks", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Manually hide an app from update checks")
            }

            if updateManager.hiddenUpdates.isEmpty {
                Text("No hidden updates").foregroundStyle(.secondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(updateManager.hiddenUpdates) { app in
                        UpdaterHiddenAppRow(app: app)
                    }
                }
            }
        }
    }

    private func hideApp(_ appInfo: AppInfo) {
        // Determine the update source for this app
        let source: UpdateSource = {
            if appInfo.hasSparkle {
                return .sparkle
            } else if appInfo.brew {
                return .homebrew
            } else if appInfo.isAppStore {
                return .appStore
            } else {
                return .unsupported
            }
        }()

        // Create UpdateableApp instance
        let updateableApp = UpdateableApp(
            appInfo: appInfo,
            availableVersion: nil,
            availableBuildNumber: nil,
            source: source,
            adamID: nil,
            appStoreURL: nil,
            status: .idle,
            progress: 0.0,
            isSelectedForUpdate: false,
            releaseTitle: nil,
            releaseDescription: nil,
            releaseNotesLink: nil,
            releaseDate: nil,
            isPreRelease: false,
            isIOSApp: false,
            foundInRegion: nil,
            appcastItem: nil
        )

        updateManager.hideApp(updateableApp)
    }
}

// Individual hidden app row component
struct UpdaterHiddenAppRow: View {
    let app: UpdateableApp
    @EnvironmentObject var updateManager: UpdateManager

    private var sourceIcon: String {
        switch app.source {
        case .appStore: return ifOSBelow(macOS: 14) ? "cart.fill" : "storefront.fill"
        case .homebrew: return "mug"
        case .sparkle: return "sparkles"
        case .unsupported: return "questionmark.circle"
        case .current: return "checkmark.circle"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let icon = app.appInfo.appIcon {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else {
                    Image(systemName: sourceIcon).font(.title3)
                }
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: app.appInfo.appName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(app.appInfo.appName)
                HStack(spacing: 4) {
                    Text(LocalizedStringKey(app.source.rawValue))
                    if let version = updateManager.getIgnoredVersion(for: app) {
                        Text("(Skipped \(version))")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                Task { await updateManager.unhideApp(app) }
            } label: {
                Label("Unhide update", systemImage: "eye").labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .accessibilityValue(Text(verbatim: app.appInfo.appName))
            .help("Unhide update")
        }
        .padding(.vertical, 2)
    }
}

// Footer component
struct UpdaterHiddenSidebarFooter: View {
    @EnvironmentObject var updateManager: UpdateManager
    @AppStorage("settings.updater.debugLogging") private var debugLogging: Bool = true

    var body: some View {
        HStack {
            Toggle(isOn: Binding(
                get: { debugLogging },
                set: { newValue in
                    debugLogging = newValue
                    if !newValue {
                        UpdaterDebugLogger.shared.clearLogs()
                    } else {
                        Task { await updateManager.scanIfNeeded() }
                    }
                }
            )) {
                Text("Debug logging")
            }
            .toggleStyle(.checkbox)
            .help("Enable verbose logging and bundle cache flushing for troubleshooting")
        }
    }
}
