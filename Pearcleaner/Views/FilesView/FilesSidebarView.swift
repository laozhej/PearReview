// Modified for the personal Pear Review build on 2026-12-29.
//
//  SidebarView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 7/31/25.
//

import Foundation
import SwiftUI
import AlinFoundation

struct SidebarView: View {
    let displaySizeTotal: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AppDetailsHeaderView(displaySizeTotal: displaySizeTotal)
                Divider()
                AppDetails()
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                ExtraOptions().padding(12)
            }
            .background(.bar)
        }
    }
}

struct AppDetailsHeaderView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) var colorScheme
    let displaySizeTotal: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {

            headerMain()


            if let buildNumber = appState.appInfo.appBuildNumber {
                headerDetailRow(label: "Version", value: "\(appState.appInfo.appVersion) (\(buildNumber))")
            } else {
                headerDetailRow(label: "Version", value: appState.appInfo.appVersion)
            }
            headerDetailRow(label: "Bundle", value: appState.appInfo.bundleIdentifier)
            headerDetailRow(label: "Total size of all files", value: displaySizeTotal)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { badges }
                VStack(alignment: .leading, spacing: 6) { badges }
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var badges: some View {
        if appState.appInfo.webApp { badge("Web") }
        if appState.appInfo.wrapped { badge("iOS") }
        if appState.appInfo.arch != .empty { badge(appState.appInfo.arch.filterTitle) }
        badge(appState.appInfo.system ? String(localized: "System") : String(localized: "User"))
        if appState.appInfo.brew { badge("Homebrew") }
        if appState.appInfo.hasSparkle { badge("Sparkle") }
        if appState.appInfo.isAppStore { badge("App Store") }
        if appState.appInfo.steam { badge("Steam") }
    }

    private func headerMain() -> some View {
        HStack(spacing: 10) {
            AppSidebarIcon(app: appState.appInfo, size: 42)
            Text(verbatim: appState.appInfo.appName)
                .font(.title3.weight(.semibold))
                .lineLimit(2)
                .textSelection(.enabled)
        }
        .padding(.bottom, 4)
    }

    private func headerDetailRow(label: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
            Text(verbatim: value.isEmpty ? "—" : value)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func badge(_ text: String) -> some View {
        Text(verbatim: text)
            .fixedSize()
            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(ThemeColors.shared(for: colorScheme).primaryText.opacity(0.1))
            .clipShape(Capsule())
    }
}


struct AppDetails: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locations: Locations
    @Environment(\.colorScheme) var colorScheme
    @AppStorage("settings.general.searchSensitivity") private var globalSensitivityLevel: SearchSensitivityLevel = .strict

    private var localSensitivity: SearchSensitivityLevel {
        get {
            appState.perAppSensitivity[appState.appInfo.path.path] ?? globalSensitivityLevel
        }
        nonmutating set {
            appState.perAppSensitivity[appState.appInfo.path.path] = newValue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {

            detailRow(label: "Location", value: appState.appInfo.path.deletingLastPathComponent().path, location: true)
            detailRow(label: "Date Created", value: appState.appInfo.creationDate.map { formattedMDDate(from: $0) })
            detailRow(label: "Date Added", value: appState.appInfo.dateAdded.map { formattedMDDate(from: $0) })
            detailRow(label: "Modified Date", value: appState.appInfo.contentChangeDate.map { formattedMDDate(from: $0) })
            detailRow(label: "Last Used Date", value: appState.appInfo.lastUsedDate.map { formattedMDDate(from: $0) })

            Divider().padding(.vertical, 5)

            VStack(alignment: .leading, spacing: 6) {
                Text("Custom Sensitivity")
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                ViewThatFits(in: .horizontal) {
                    sensitivityPicker.pickerStyle(.segmented).fixedSize(horizontal: true, vertical: false)
                    sensitivityPicker.pickerStyle(.menu)
                }
            }
            .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5)
    }


    private var sensitivityPicker: some View {
        Picker("Custom Sensitivity", selection: Binding(
            get: { localSensitivity },
            set: { level in
                guard localSensitivity != level, !appState.isMovingToTrash,
                      appState.fileScan == nil, appState.currentView == .files else { return }
                localSensitivity = level
                refreshFiles()
            }
        )) {
            ForEach(SearchSensitivityLevel.allCases) { level in
                Text(level.title).tag(level)
            }
        }
        .labelsHidden()
        .help(Text(verbatim: localSensitivity.description))
    }

    private func refreshFiles() {
        // Refresh the file search with the current sensitivity level
        showAppInFiles(appInfo: appState.appInfo, appState: appState, locations: locations)
    }

    @ViewBuilder
    private func detailRow(label: LocalizedStringKey, value: String?, location: Bool = false) -> some View {
        VStack(alignment: .leading) {
            HStack(spacing: 2) {
                Text(label)
                if location {
                    Button {
                        NSWorkspace.shared.selectFile(appState.appInfo.path.path, inFileViewerRootedAtPath: appState.appInfo.path.deletingLastPathComponent().path)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Show in Finder")
                    .help("Show in Finder")
                }

            }
            .font(.subheadline)
            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)

            Text(verbatim: value ?? "—")
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 5)
    }
}



struct ExtraOptions: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var brewManager: HomebrewManager
    @Environment(\.colorScheme) var colorScheme
    @AppStorage("settings.files.showSidebarOnLoad") private var showSidebarOnLoad: Bool = false

    // Translation selection sheet state
    @State private var languageSheetWindow: NSWindow?
    @State private var availableLanguages: [LanguageInfo] = []
    @State private var selectedLanguagesToRemove: Set<String> = []
    @State private var isLoadingLanguages: Bool = false

    // Homebrew adoption state
    @State private var showAdoptionSheet: Bool = false
    @State private var isLoadingCasks: Bool = false

    var body: some View {
        HStack {
            Spacer()
            Menu {
                Toggle("Show sidebar on view load", isOn: $showSidebarOnLoad)

                // Homebrew Adoption (only show for non-App Store and non-Homebrew apps)
                if !appState.appInfo.isAppStore && appState.appInfo.cask == nil {
                    Divider()

                    Button(isLoadingCasks ? "Loading..." : "Adopt with Homebrew") {
                        // Lazy load casks only when user clicks
                        if brewManager.allAvailableCasks.isEmpty {
                            isLoadingCasks = true
                            Task {
                                await brewManager.loadAvailablePackages(appState: appState)
                                await MainActor.run {
                                    isLoadingCasks = false
                                    showAdoptionSheet = true
                                }
                            }
                        } else {
                            showAdoptionSheet = true
                        }
                    }
                    .disabled(isLoadingCasks)
                }

                Divider()

                if appState.appInfo.arch == .universal && !appState.appInfo.wrapped {
                    Button("Lipo Architectures") {
                        let app = appState.appInfo
                        let title = NSLocalizedString("App Lipo", comment: "Lipo alert title")
                        let message = String(format: NSLocalizedString("Pear Review will strip the %@ architecture from %@'s executable file to save space. Would you like to proceed?", comment: "Lipo alert message"), isOSArm() ? "intel" : "arm64", app.appName)
                        showCustomAlert(title: title, message: message, style: .informational, onOk: {
                            Task {
                                let warning = String(localized: "Could not thin this app. Refresh the list and review it again.")
                                guard appState.appInfo.id == app.id,
                                      checkAppBundleArchitecture(at: app.path.path) == .universal else {
                                    showCustomAlert(title: app.appName, message: warning, style: .warning)
                                    return
                                }
                                await killApp(appId: app.bundleIdentifier)
                                if !thinAppBundleArchitecture(at: app.path, of: app.arch).0 {
                                    showCustomAlert(title: app.appName, message: warning, style: .warning)
                                }
                            }
                        })
                    }
                }

                Menu("Translations") {
                    Button("Auto Prune (Keep macOS Language)") {
                        let title = NSLocalizedString("Prune Translations", comment: "Prune alert title")
                        let message = String(format: NSLocalizedString("This will remove all unused language translation files except your macOS language", comment: "Prune alert message"))
                        showCustomAlert(title: title, message: message, style: .warning, onOk: {
                            Task {
                                do {
                                    try await pruneLanguages(in: appState.appInfo.path.path, showAlert: true)
                                } catch {
                                    printOS("Translation prune error: \(error)")
                                }
                            }
                        })
                    }

                    Button("Choose Languages...") {
                        Task {
                            await showLanguageSelectionSheet()
                        }
                    }
                }
            } label: {
                Label("Options", systemImage: "ellipsis.circle")
            }
            .menuStyle(.borderedButton)
            .menuIndicator(.hidden)
            .fixedSize()

        }
        .sheet(isPresented: $showAdoptionSheet) {
            AdoptionSheetView(
                appInfo: appState.appInfo,
                context: .filesView,
                isPresented: $showAdoptionSheet
            )
            .environmentObject(brewManager)
        }
    }

    // MARK: - Language Selection Sheet

    private func showLanguageSelectionSheet() async {
        guard let parentWindow = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else {
            return
        }

        await MainActor.run {
            // Set initial loading state
            self.isLoadingLanguages = true
            self.availableLanguages = []
            self.selectedLanguagesToRemove = []

            // Create the SwiftUI view with loading state
            let contentView = TranslationSelectionSheet(
                appName: appState.appInfo.appName,
                appPath: appState.appInfo.path.path,
                languages: $availableLanguages,
                selectedLanguages: $selectedLanguagesToRemove,
                isLoading: $isLoadingLanguages,
                onConfirm: {
                    if let sheetWindow = self.languageSheetWindow {
                        parentWindow.endSheet(sheetWindow)
                    }
                    self.languageSheetWindow = nil
                    Task {
                        await performManualPrune()
                    }
                },
                onCancel: {
                    if let sheetWindow = self.languageSheetWindow {
                        parentWindow.endSheet(sheetWindow)
                    }
                    self.languageSheetWindow = nil
                }
            )

            // Create sheet window
            let hostingController = NSHostingController(rootView: contentView)

            let sheetWindow = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            sheetWindow.title = "Choose Translations"
            sheetWindow.contentViewController = hostingController
            sheetWindow.isReleasedWhenClosed = false

            // Present as sheet (shows loading state immediately)
            parentWindow.beginSheet(sheetWindow)

            self.languageSheetWindow = sheetWindow
        }

        // Load languages in background
        let languages = await findAvailableLanguages(in: appState.appInfo.path.path)

        // Update with results
        await MainActor.run {
            self.availableLanguages = languages
            self.isLoadingLanguages = false
        }
    }

    private func performManualPrune() async {
        // Filter selected languages from available languages by code
        let languagesToRemove = availableLanguages.filter { language in
            selectedLanguagesToRemove.contains(language.code)
        }

        do {
            try await pruneLanguagesManual(languagesToRemove: languagesToRemove)

            // Show success message
            await MainActor.run {
                let removedCount = languagesToRemove.count
                let keptCount = availableLanguages.count - removedCount
                showCustomAlert(
                    title: "Translations Pruned",
                    message: "Successfully removed \(removedCount) language\(removedCount == 1 ? "" : "s"). Kept \(keptCount) language\(keptCount == 1 ? "" : "s").",
                    style: .informational
                )
            }
        } catch {
            await MainActor.run {
                showCustomAlert(
                    title: "Prune Failed",
                    message: "Failed to prune translations: \(error.localizedDescription)",
                    style: .critical
                )
            }
            printOS("Manual translation prune error: \(error)")
        }
    }
}
