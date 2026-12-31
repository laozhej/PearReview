// Modified for the personal Pear Review build on 2026-12-29.
//
//  AdoptionSheetView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/18/25.
//

import SwiftUI

enum AdoptionContext {
    case updaterView
    case filesView
}

struct AdoptionSheetView: View {
    let appInfo: AppInfo
    let context: AdoptionContext
    @EnvironmentObject var brewManager: HomebrewManager
    @Environment(\.colorScheme) var colorScheme
    @Binding var isPresented: Bool
    @State private var matchingCasks: [AdoptableCask] = []
    @State private var selectedCaskToken: String? = nil
    @State private var manualEntry: String = ""
    @State private var manualEntryValidation: AdoptableCask? = nil
    @State private var isAdopting: Bool = false
    @State private var adoptionError: String? = nil
    @State private var isSearching: Bool = true

    var body: some View {
        StandardSheetView(
            title: String(localized: "Adopt \(appInfo.appName) with Homebrew"),
            width: 700,
            height: 600,
            onClose: {
                isPresented = false
            },
            content: {
                VStack(alignment: .leading, spacing: 20) {
                    // Description
                    Text("Select a Homebrew cask to manage this app. Homebrew will adopt the existing installation without moving or duplicating files.")
                        .font(.body)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    if isSearching || (brewManager.allAvailableCasks.isEmpty && brewManager.isLoadingAvailablePackages) {
                        ProgressView("Searching for matching casks...")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if brewManager.allAvailableCasks.isEmpty {
                        VStack(spacing: 12) {
                            if let issue = brewManager.availableCatalogIssue {
                                Label(issue, systemImage: "exclamationmark.triangle")
                            } else {
                                Text("No packages found").foregroundStyle(.secondary)
                            }
                            Button("Retry") {
                                Task {
                                    await brewManager.loadAvailablePackages(appState: AppState.shared)
                                    searchForMatchingCasks()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        CaskAdoptionContentView(
                            matchingCasks: matchingCasks,
                            selectedCaskToken: $selectedCaskToken,
                            manualEntry: $manualEntry,
                            manualEntryValidation: $manualEntryValidation,
                            adoptionError: $adoptionError,
                            onManualEntryChange: validateManualEntry
                        )
                        .disabled(isAdopting)
                    }
                }
            },
            actionButtons: {
                HStack(spacing: 12) {
                    Button("Cancel") {
                        isPresented = false
                    }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isAdopting)

                    Button(isAdopting ? LocalizedStringKey("Adopting...") : "Adopt") {
                        performAdoption()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isAdopting || !canAdopt)
                }
            }
        )
        .onAppear {
            searchForMatchingCasks()
        }
    }

    // MARK: - Computed Properties

    private var canAdopt: Bool {
        if isSearching { return false }
        if isAdopting { return false }

        // Either a cask is selected from the list, or manual entry is valid
        if let selected = selectedCaskToken, !selected.isEmpty {
            return true
        }

        if manualEntryValidation != nil, !manualEntry.isEmpty {
            return true
        }

        return false
    }

    private var selectedCask: AdoptableCask? {
        if let token = selectedCaskToken {
            return matchingCasks.first(where: { $0.token == token })
        }
        return manualEntryValidation
    }

    // MARK: - Methods

    private func searchForMatchingCasks() {
        isSearching = true

        Task {
            // Small delay to show loading state
            try? await Task.sleep(nanoseconds: 100_000_000)  // 0.1 seconds

            let matches = findMatchingCasks(for: appInfo, from: brewManager.allAvailableCasks)

            await MainActor.run {
                matchingCasks = matches
                isSearching = false

                // Auto-select first compatible cask if there's only one
                if matches.count == 1, matches[0].isVersionCompatible {
                    selectedCaskToken = matches[0].token
                }
            }
        }
    }

    private func validateManualEntry(_ token: String) {
        guard !token.isEmpty, token.count >= 2 else {
            manualEntryValidation = nil
            return
        }

        // Validate against loaded casks
        let validated = validateManualCaskEntry(token, for: appInfo, from: brewManager.allAvailableCasks)
        if validated != nil {
            manualEntryValidation = validated
            selectedCaskToken = nil  // Clear list selection when manual entry is valid
        } else {
            manualEntryValidation = nil
        }
    }

    private func performAdoption() {
        guard let cask = selectedCask else { return }

        isAdopting = true
        adoptionError = nil

        Task {
            do {
                try await HomebrewController.shared.adoptCask(token: cask.token)

                // Success - reload installed packages
                await brewManager.loadInstalledPackages()

                // Clear cask cache to pick up new adoption
                invalidateCaskLookupCache()

                // Reload apps to get updated cask metadata (non-streaming for full AppInfo)
                let folderPaths = await MainActor.run {
                    FolderSettingsManager.shared.folderPaths
                }
                await loadAppsAsync(folderPaths: folderPaths, useStreaming: false)

                // Trigger Updater refresh to recategorize and check for updates
                await MainActor.run {
                    // Only update AppState.appInfo when adopting from FilesView
                    if context == .filesView {
                        // Create updated AppInfo copy with new cask token
                        let updatedAppInfo = AppInfo(
                            id: appInfo.id,
                            path: appInfo.path,
                            bundleIdentifier: appInfo.bundleIdentifier,
                            appName: appInfo.appName,
                            appVersion: appInfo.appVersion,
                            appBuildNumber: appInfo.appBuildNumber,
                            appIcon: appInfo.appIcon,
                            webApp: appInfo.webApp,
                            wrapped: appInfo.wrapped,
                            system: appInfo.system,
                            arch: appInfo.arch,
                            cask: cask.token,
                            steam: appInfo.steam,
                            hasSparkle: appInfo.hasSparkle,
                            isAppStore: appInfo.isAppStore,
                            adamID: appInfo.adamID,
                            autoUpdates: cask.autoUpdates,
                            bundleSize: appInfo.bundleSize,
                            lipoSavings: appInfo.lipoSavings,
                            fileSize: appInfo.fileSize,
                            fileIcon: appInfo.fileIcon,
                            creationDate: appInfo.creationDate,
                            contentChangeDate: appInfo.contentChangeDate,
                            lastUsedDate: appInfo.lastUsedDate,
                            dateAdded: appInfo.dateAdded,
                            entitlements: appInfo.entitlements,
                            teamIdentifier: appInfo.teamIdentifier
                        )

                        // Update AppState.appInfo immediately for UI feedback
                        AppState.shared.appInfo = updatedAppInfo

                        // Also update in sortedApps array
                        if let index = AppState.shared.sortedApps.firstIndex(where: { $0.path == appInfo.path }) {
                            AppState.shared.sortedApps[index] = updatedAppInfo
                        }
                    }

                    // Always trigger Updater refresh (for both contexts)
                    NotificationCenter.default.post(
                        name: NSNotification.Name("UpdaterViewShouldRefresh"),
                        object: nil
                    )
                    isPresented = false
                }
            } catch {
                await MainActor.run {
                    isAdopting = false
                    adoptionError = "Failed to adopt: \(error.localizedDescription)"
                }
            }
        }
    }
}

// MARK: - Cask Row View

struct CaskRowView: View {
    let cask: AdoptableCask
    private var confidence: LocalizedStringKey {
        if cask.matchScore >= 80 { return "High match confidence" }
        if cask.matchScore >= 30 { return "Medium match confidence" }
        return "Low match confidence"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: cask.displayName).font(.headline)
                if cask.displayName != cask.token {
                    Text(verbatim: cask.token).foregroundStyle(.secondary)
                }
            }
            .textSelection(.disabled)
            HStack(spacing: 8) {
                Text("Version \(cask.version)")
                if cask.autoUpdates { Text("• Auto-updates") }
            }
            HStack(spacing: 8) {
                Text(confidence)
                if !cask.isVersionCompatible {
                    Label("Version mismatch", systemImage: "exclamationmark.triangle")
                }
            }
            if let description = cask.description, !description.isEmpty {
                Text(verbatim: description)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(description)
            }
            if let homepage = cask.homepage, let url = URL(string: homepage) {
                Link(destination: url) {
                    Label(homepage, systemImage: "link")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.borderless)
                .help(homepage)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5)
    }
}
