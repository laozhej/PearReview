// Modified for the personal Pear Review build on 2026-12-29.
//
//  General.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/5/23.
//

import Foundation
import SwiftUI
import FinderSync
import AlinFoundation

struct GeneralSettingsTab: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage("settings.sentinel.enable") private var sentinel = false
    @AppStorage("settings.general.brew") private var brew = false
    @AppStorage("settings.general.oneshot") private var oneShotMode = false
    @AppStorage("settings.general.confirmAlert") private var confirmAlert = false
    @AppStorage("settings.general.cli") private var isCLISymlinked = false
    @AppStorage("settings.general.searchSensitivity") private var sensitivityLevel: SearchSensitivityLevel = .strict
    @AppStorage("settings.general.deepLevelAlertShown") private var deepLevelAlertShown = false
    @AppStorage("settings.general.searchTextContent") private var searchTextContent = false
    @State private var showDeepAlert = false
    #if !PERSONAL_BUILD
    @State private var showAppIconInMenu = UserDefaults.showAppIconInMenu
    #endif

    var body: some View {
        SettingsForm {
            SettingsSection {
                SettingsToggleRow(item: .homebrew, icon: "mug", value: $brew,
                                  info: String(localized: "When you select an app, choose whether to uninstall its matching Homebrew cask as well. Undo only restores files moved to Trash."))
                    .settingsAnchor()
                SettingsToggleRow(item: .confirmations, icon: "exclamationmark.triangle", value: $confirmAlert,
                                  info: String(localized: "When executing certain write actions, show an alert before proceeding."))
                    .settingsAnchor()
                SettingsToggleRow(item: .closeAfterUninstall, icon: "scope", value: $oneShotMode,
                                  info: String(localized: "Applies only when Pear Review opens from Finder, Sentinel or a deep link."))
                    .settingsAnchor()
            }

            SettingsSection(SettingsItem.sensitivity.title) {
                sensitivity
                    .settingsAnchor(.sensitivity)
                if sensitivityLevel == .deep {
                    Toggle(SettingsItem.logContent.title, isOn: $searchTextContent)
                        .toggleStyle(.switch)
                        .settingsAnchor(.logContent)
                }
            }

            SettingsSection(String(localized: "System Integration")) {
                SettingsToggleRow(item: .sentinel, icon: "eye", value: Binding(
                    get: { sentinel },
                    set: { enabled in
                        guard enabled != sentinel else { return }
                        sentinel = enabled
                        launchctl(load: enabled)
                    }
                ), info: String(localized: "Review related files when an app moves to the Trash."))
                .settingsAnchor()
                finderExtension
                    .settingsAnchor(.finder)
                commandLine
                    .settingsAnchor()
            }
        }
        .task {
            // Read system state without invoking the installation bindings.
            appState.updateExtensionStatus()
            let installed = checkCLISymlink()
            if isCLISymlinked != installed { isCLISymlinked = installed }
        }
        .alert("Deep Search Level", isPresented: $showDeepAlert) {
            Button("Okay") { deepLevelAlertShown = true }
        } message: {
            Text(SearchSensitivityLevel.deep.description)
        }
    }

    private var sensitivity: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Search Sensitivity", selection: $sensitivityLevel) {
                ForEach(SearchSensitivityLevel.allCases) { level in
                    Text(level.title).tag(level)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .onChange(of: sensitivityLevel) { level in
                if level == .deep && !deepLevelAlertShown { showDeepAlert = true }
            }

            Text(sensitivityLevel.description)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var finderExtension: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsToggleRow(item: .finder, icon: "puzzlepiece.extension", value: Binding(
                get: { appState.finderExtensionEnabled },
                set: { enabled in
                    guard enabled != appState.finderExtensionEnabled else { return }
                    appState.finderExtensionEnabled = enabled
                    manageFinderPlugin(install: enabled)
                }
            ), info: String(localized: "Adds an Open in Pear Review action to the Finder menu."))

            if !appState.finderExtensionEnabled {
                Text("macOS only enables extensions if the main app is in Applications folder")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Open System Settings") {
                FIFinderSyncController.showExtensionManagementInterface()
            }
            .buttonStyle(.link)
            .accessibilityHint("Finder Extension")

            #if !PERSONAL_BUILD
            if appState.finderExtensionEnabled {
                Toggle("Enable icon for Finder extension", isOn: $showAppIconInMenu)
                    .toggleStyle(.switch)
                    .onChange(of: showAppIconInMenu) { UserDefaults.showAppIconInMenu = $0 }
            }
            #endif
        }
    }

    private var commandLine: SettingsToggleRow {
        SettingsToggleRow(item: .commandLine, icon: "terminal", value: Binding(
            get: { isCLISymlinked },
            set: { enabled in
                guard enabled != isCLISymlinked else { return }
                isCLISymlinked = enabled
                manageSymlink(install: enabled)
            }
        ), info: String(localized: "Adds pear-review to /usr/local/bin for use in Terminal. Administrator approval may be required."))
    }
}

enum SearchSensitivityLevel: Int, CaseIterable, Identifiable {
    case strict, enhanced, deep

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .strict: return String(localized: "Strict")
        case .enhanced: return String(localized: "Enhanced")
        case .deep: return String(localized: "Deep")
        }
    }

    var color: Color {
        switch self {
        case .strict: return .orange
        case .enhanced: return .green
        case .deep: return .red
        }
    }

    var description: String {
        switch self {
        case .strict:
            return String(localized: "Match app identifiers and exact names in app data folders. Name matches and shared files need individual review.")
        case .enhanced:
            return String(localized: "Also check versioned names and related helpers in app data folders.")
        case .deep:
            return String(localized: "Also check team identifiers and Spotlight metadata for related logs. Review extra matches individually.")
        }
    }

}
