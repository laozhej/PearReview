// Modified for the personal Pear Review build on 2026-12-30.
//
//  AppListDetails.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/10/23.
//

import SwiftUI

extension AppState {
    @MainActor func isReviewing(_ app: AppInfo) -> Bool {
        currentView == .files && appInfo.path == app.path && appInfo.bundleIdentifier == app.bundleIdentifier
    }

    @MainActor func closeAppReview() {
        guard currentView == .files, !isMovingToTrash else { return }
        currentView = .empty
        appInfo = .empty
        selectedItems = []
        fileScanIssues = []
    }
}

extension AppInfo {
    var sidebarSize: String {
        if metadataPending { return "…" }
        return bundleSize > 0 ? bundleSizeLabel : "—"
    }

    var sidebarSizeLabel: Text {
        if metadataPending { return Text("Loading...") }
        guard bundleSize > 0 else { return Text("Size unavailable") }
        return Text("Size: \(bundleSizeLabel)")
    }
}

struct AppListItems: View {
    let appInfo: AppInfo
    @EnvironmentObject private var appState: AppState
    @Environment(\.sidebarRowSize) private var rowSize
    private var metadataColor: Color {
        if appState.isReviewing(appInfo) { return .primary }
        return ThemeColors.metadataLabel
    }
    @AppStorage("settings.interface.minimalist") private var minimal = true
    @AppStorage("settings.interface.multiSelect") private var multiSelect = false

    private var iconSize: CGFloat {
        if minimal, #available(macOS 27, *) {
            switch rowSize {
            case .small: return 18
            case .large: return 28
            default: return 22
            }
        }
        switch rowSize {
        case .small: return 22
        case .large: return 36
        default: return 28
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            if multiSelect { AppQueueToggle(app: appInfo) }
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: appInfo.appName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if !minimal {
                        HStack(spacing: 6) {
                            if !appInfo.appVersion.isEmpty {
                                Text(verbatim: appInfo.appVersion).truncationMode(.middle)
                            }
                            size
                        }
                        .font(.callout)
                        .foregroundStyle(metadataColor)
                        .lineLimit(1)
                    }
                }
            } icon: {
                AppSidebarIcon(app: appInfo, size: iconSize)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if minimal {
                size
                    .font(.callout)
                    .foregroundStyle(metadataColor)
            }
        }
        .padding(.vertical, minimal ? 0 : 2)
        .contentShape(Rectangle())
        .help(Text(verbatim: "\(appInfo.appName)\n\(appInfo.path.path)"))
        .onAppear { appState.getBundleSize(for: appInfo) }
    }

    private var size: some View {
        Text(verbatim: appInfo.sidebarSize)
            .monospacedDigit()
            .fixedSize()
            .accessibilityLabel(appInfo.sidebarSizeLabel)
    }
}

struct AppSidebarIcon: View {
    let app: AppInfo
    let size: CGFloat

    var body: some View {
        Group {
            if let icon = app.appIcon {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: "app.dashed").resizable()
            }
        }
        .scaledToFit()
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The removal queue is independent of which app the single-selection
/// sidebar is displaying. Never use List's selection as a deletion target.
struct AppQueueToggle: View {
    let app: AppInfo
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var locations: Locations

    private var queued: Binding<Bool> {
        Binding {
            appState.externalPaths.contains(app.path)
        } set: { selected in
            guard !appState.isMovingToTrash else { return }
            if selected {
                guard !appState.externalPaths.contains(app.path) else { return }
                let first = appState.externalPaths.isEmpty
                appState.externalPaths.append(app.path)
                if first && appState.currentView != .files {
                    appState.multiMode = true
                    showAppInFiles(appInfo: app, appState: appState, locations: locations)
                }
            } else {
                appState.externalPaths.removeAll { $0 == app.path }
                if appState.externalPaths.isEmpty { appState.multiMode = false }
            }
        }
    }

    var body: some View {
        Toggle(isOn: queued) { Text(verbatim: app.appName) }
            .labelsHidden()
            .toggleStyle(.checkbox)
            .accessibilityLabel(Text("Select \(app.appName) for removal"))
    }
}
