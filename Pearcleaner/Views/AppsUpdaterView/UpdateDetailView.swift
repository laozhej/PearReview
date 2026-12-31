// Modified for the personal Pear Review build on 2026-12-29.
//
//  UpdateDetailView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/19/25.
//

import SwiftUI
import WebKit
import AlinFoundation

struct UpdateDetailView: View {
    let appId: UUID
    @EnvironmentObject var updateManager: UpdateManager
    @EnvironmentObject var brewManager: HomebrewManager
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) var colorScheme
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false
    @State private var showAdoptionSheet: Bool = false
    @State private var isLoadingCasks: Bool = false

    // Inline adoption state for unsupported apps
    @State private var matchingCasks: [AdoptableCask] = []
    @State private var selectedCaskToken: String? = nil
    @State private var manualEntry: String = ""
    @State private var manualEntryValidation: AdoptableCask? = nil
    @State private var isAdopting: Bool = false
    @State private var adoptionError: String? = nil
    @State private var isSearchingCasks = true
    @State private var caskAttempt = 0
    @State private var showMASWarning = false
    @State private var loadingNotesID: UUID?
    @ScaledMetric(relativeTo: .body) private var notesFontSize = NSFont.systemFontSize

    // Look up live app data from updateManager - this makes the view reactive to status changes
    private var app: UpdateableApp? {
        updateManager.updatesBySource.values.joined().first { $0.id == appId }
    }

    private var isNonPrimaryRegion: Bool {
        guard let app = app, app.source == .appStore, let foundRegion = app.foundInRegion else {
            return false
        }
        let primaryRegion = Locale.autoupdatingCurrent.region?.identifier ?? "US"
        return foundRegion != primaryRegion
    }

    var body: some View {
        Group {
            if let app = app {
                contentView(for: app)
            } else {
                VStack {
                    Spacer()
                    Text("App not found")
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                        .font(.title2)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .confirmationDialog(
            "App Store App Detected",
            isPresented: $showMASWarning,
            titleVisibility: .visible
        ) {
            if let app = app {
                Button("Update Anyway", role: .destructive) {
                    Task { await updateManager.updateApp(app) }
                }
                if let availableVersion = app.availableVersion {
                    let displayVersion = app.source == .homebrew ?
                    availableVersion.stripBrewRevisionSuffix() : availableVersion
                    Button("Skip \(displayVersion)") {
                        updateManager.hideApp(app, skipVersion: app.availableVersion)
                    }
                } else {
                    Button("Skip This Version") {
                        updateManager.hideApp(app, skipVersion: app.availableVersion)
                    }
                }


                Button("Cancel", role: .cancel) { }
            }
        } message: {
            if let app = app {
                let sourceName = app.source == .sparkle ? "Sparkle" :
                                 app.source == .homebrew ? "Homebrew" : "this source"
                Text("This app was installed from the App Store. Updating it via \(sourceName) will:\n• Break the App Store receipt and licensing\n• Remove the app from App Store tracking\n• Prevent future App Store updates\n\nProceed with caution.")
            }
        }
    }

    private func appIdentity(_ app: UpdateableApp) -> some View {
        let versions = versionDescription(for: app)
        return HStack(spacing: 12) {
            if let icon = app.appInfo.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: app.appInfo.appName)
                        .font(.title2.weight(.semibold))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(Text(verbatim: app.appInfo.appName))
                        .accessibilityAddTraits(.isHeader)
                    if app.source == .sparkle && app.isPreRelease {
                        Image(systemName: ifOSBelow(macOS: 14) ? "testtube.2" : "flask.fill")
                            .accessibilityLabel("Pre-release")
                            .help("Pre-release")
                    }
                    if app.source == .appStore, let url = app.appStoreURL {
                        Button { openInAppStore(urlString: url) } label: {
                            Label("View in App Store", systemImage: ifOSBelow(macOS: 14) ? "cart.fill" : "storefront.fill")
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .help("View in App Store")
                    }
                    if app.source == .unsupported {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Unsupported")
                            .help("Unsupported")
                    }
                }
                if !versions.isEmpty {
                    Text(verbatim: versions)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(Text(verbatim: versions))
                        .textSelection(.enabled)
                }
            }
        }
    }

    @ViewBuilder
    private func contentView(for app: UpdateableApp) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            let identity = appIdentity(app)
            let action = buildExpandableActionButton(for: app).id(app.id)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    identity
                    Spacer(minLength: 0)
                    action
                }
                VStack(alignment: .leading, spacing: 10) {
                    identity
                    action
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isNonPrimaryRegion, let region = app.foundInRegion {
                Label("Found in \(region) App Store. Open in App Store to update.", systemImage: "globe")
                    .fixedSize(horizontal: false, vertical: true)
            }
            statusView(for: app)
            Divider()

            // Unsupported apps: Show inline adoption view
            if app.source == .unsupported {
                unsupportedContentView(for: app)
                    .id(app.id)
            }
            // Current apps: Show simple "up to date" message
            else if app.source == .current {
                VStack {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(.green)
                    Text("App is up to date")
                        .font(.title2)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                        .padding(.top, 8)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(app.id)
            }
            // All other apps: Show normal info and release notes
            else {
                Group {
                    if let notes = app.fetchedReleaseNotes ?? app.releaseDescription,
                       notes.contains(where: { !$0.isWhitespace }) {
                        let colors = ThemeColors.shared(for: colorScheme)
                        ScrollView {
                            ReleaseNotesText(
                                notes: notes, source: app.source, fontSize: notesFontSize,
                                primaryText: colors.primaryText, accent: colors.accent
                            )
                            .equatable()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                        }
                        .scrollIndicators(scrollIndicators ? .automatic : .never)
                    } else if loadingNotesID == app.id {
                        ProgressView("Loading...")
                    } else {
                        Text("No release notes were found")
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                            .font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 5)
                .id(app.id)

                // Metadata row at bottom
                Divider()

                metadataRow(for: app)
                    .id(app.id)
            }

            Spacer()
        }
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showAdoptionSheet) {
            AdoptionSheetView(
                appInfo: app.appInfo,
                context: .updaterView,
                isPresented: $showAdoptionSheet
            )
        }
        .task(id: app.id) {
            await loadReleaseNotes(for: app)
        }
    }

    private func metadataRow(for app: UpdateableApp) -> some View {
        let source = HStack(spacing: 6) {
            Text(LocalizedStringKey(app.source.rawValue))
            if app.isIOSApp { Text(verbatim: "(iOS)") }
            if let date = app.releaseDate {
                Text(verbatim: formatDate(date)).foregroundStyle(.secondary)
            }
        }
        return Group {
            if let link = app.releaseNotesLink, let url = URL(string: link),
               let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        source
                        Spacer(minLength: 10)
                        Link("View Changelog", destination: url)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        source
                        Link("View Changelog", destination: url)
                    }
                }
            } else {
                source
            }
        }
        .font(.callout)
        .padding(.vertical, 5)
    }

    @ViewBuilder
    private func statusView(for app: UpdateableApp) -> some View {
        switch app.status {
        case .checking, .downloading, .extracting, .installing, .verifying:
            let title = statusText(for: app.status)
            if app.progress.isFinite, app.progress > 0 {
                ProgressView(value: min(app.progress, 1)) { Text(title) } currentValueLabel: {
                    Text(min(app.progress, 1), format: .percent.precision(.fractionLength(0)))
                }
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(title)
                }
                .accessibilityElement(children: .combine)
            }
        case .completed:
            Label("Update completed", systemImage: "checkmark.circle")
        case .failed(let message):
            Label("Operation failed: \(message)", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case .idle:
            EmptyView()
        }
    }

    private func buildExpandableActionButton(for app: UpdateableApp) -> ExpandableActionButton {
        let hide = ActionButtonItem(title: "Hide") {
            updateManager.hideApp(app, skipVersion: nil)
        }
        let adopt = ActionButtonItem(title: "Adopt", isDisabled: isLoadingCasks) {
            guard !isLoadingCasks else { return }
            if brewManager.allAvailableCasks.isEmpty {
                isLoadingCasks = true
                Task { @MainActor in
                    await brewManager.loadAvailablePackages(appState: appState)
                    isLoadingCasks = false
                    guard self.app?.id == app.id else { return }
                    showAdoptionSheet = true
                }
            } else {
                showAdoptionSheet = true
            }
        }

        if app.source == .current || app.source == .unsupported {
            let canAdopt = app.source == .current && app.appInfo.cask == nil
            return ExpandableActionButton(primaryAction: hide, secondaryActions: canAdopt ? [adopt] : [])
        }

        let openStore = app.source == .appStore || app.isIOSApp || isNonPrimaryRegion
        let primaryAction = ActionButtonItem(
            title: openStore ? "Update in App Store" : "Update",
            isDisabled: app.status != .idle || updateManager.isUpdatingAll
        ) {
            if openStore, let url = app.appStoreURL {
                openInAppStore(urlString: url)
            } else if app.appInfo.isAppStore && app.source != .appStore {
                showMASWarning = true
            } else {
                Task { await updateManager.updateApp(app) }
            }
        }

        var alternatives: [ActionButtonItem] = []
        if let version = app.availableVersion {
            let display = app.source == .homebrew ? version.stripBrewRevisionSuffix() : version
            alternatives.append(ActionButtonItem(title: "Skip \(display)") {
                updateManager.hideApp(app, skipVersion: version)
            })
        }
        alternatives.append(hide)
        if app.source != .homebrew && app.appInfo.cask == nil { alternatives.append(adopt) }
        return ExpandableActionButton(primaryAction: primaryAction, secondaryActions: alternatives)
    }

    private func statusText(for status: UpdateStatus) -> LocalizedStringKey {
        switch status {
        case .checking: return "Checking..."
        case .downloading: return "Downloading..."
        case .extracting: return "Extracting..."
        case .installing: return "Installing..."
        case .verifying: return "Verifying installation..."
        default: return "Updating..."
        }
    }

    private func versionDescription(for app: UpdateableApp) -> String {
        func version(_ raw: String, build: String?) -> String {
            if app.source == .homebrew { return raw.stripBrewRevisionSuffix() }
            guard app.source == .sparkle, let build, !build.isEmpty else { return raw }
            return raw.isEmpty ? build : "\(raw) (\(build))"
        }
        let installed = version(app.appInfo.appVersion, build: app.appInfo.appBuildNumber)
        guard app.source != .current, let available = app.availableVersion else { return installed }
        let update = version(available, build: app.availableBuildNumber)
        return [installed, update].filter { !$0.isEmpty }.joined(separator: " → ")
    }

    private static func preprocessChangelogText(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        var processed: [String] = []
        var currentLine = ""

        for line in lines {
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)

            // Empty line = paragraph break
            if trimmedLine.isEmpty {
                if !currentLine.isEmpty {
                    processed.append(currentLine)
                    currentLine = ""
                }
                processed.append("")  // Preserve paragraph break
                continue
            }

            // Check if this is a continuation line (starts with spaces in original)
            let isContinuation = line.hasPrefix("  ") || line.hasPrefix("\t")

            // Check if this starts a new item (bullet, number, or header)
            let startsNewItem = trimmedLine.hasPrefix("-") ||
                               trimmedLine.hasPrefix("•") ||
                               trimmedLine.hasPrefix("*") ||
                               trimmedLine.first?.isNumber == true ||
                               trimmedLine.hasSuffix(":")

            if isContinuation && !startsNewItem {
                // Join with previous line (add space if needed)
                if !currentLine.isEmpty && !currentLine.hasSuffix(" ") {
                    currentLine += " "
                }
                currentLine += trimmedLine
            } else {
                // Start new line
                if !currentLine.isEmpty {
                    processed.append(currentLine)
                }
                currentLine = trimmedLine
            }
        }

        // Don't forget the last line
        if !currentLine.isEmpty {
            processed.append(currentLine)
        }

        // Join with proper line breaks
        return processed.joined(separator: "\n")
    }

    private static func preprocessHTML(_ html: String) -> String {
        var cleaned = html

        // Remove leading/trailing whitespace and newlines from the entire HTML
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        // First pass: Remove empty list items before processing lists
        // Match <li> followed by only whitespace/br tags and then </li>
        cleaned = cleaned.replacingOccurrences(of: #"<li>(\s|<br\s*/?>)*</li>"#, with: "", options: .regularExpression)

        // Remove completely empty lists
        cleaned = cleaned.replacingOccurrences(of: #"<ul>(\s|<br\s*/?>)*</ul>"#, with: "", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"<ol>(\s|<br\s*/?>)*</ol>"#, with: "", options: .regularExpression)

        // Fix malformed structure: </ul><h3>...</h3><ul> → </ul>\n<h3>...</h3>\n<ul>
        // This pattern happens in Postico where lists are split by headers
        cleaned = cleaned.replacingOccurrences(of: #"</ul>\s*(<h[1-6]>)"#, with: "</ul>\n$1", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"(</h[1-6]>)\s*<ul>"#, with: "$1\n<ul>", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"</ol>\s*(<h[1-6]>)"#, with: "</ol>\n$1", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"(</h[1-6]>)\s*<ol>"#, with: "$1\n<ol>", options: .regularExpression)

        // Second pass: After fixing structure, remove any newly created empty lists
        cleaned = cleaned.replacingOccurrences(of: #"<ul>(\s|<br\s*/?>)*</ul>"#, with: "", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"<ol>(\s|<br\s*/?>)*</ol>"#, with: "", options: .regularExpression)

        // Remove multiple consecutive <br> tags (more than 2)
        cleaned = cleaned.replacingOccurrences(of: #"(<br\s*/?>){3,}"#, with: "<br><br>", options: .regularExpression)

        // Remove excessive whitespace between block elements (more than 1 blank line)
        cleaned = cleaned.replacingOccurrences(of: #"\n\s*\n\s*\n+"#, with: "\n\n", options: .regularExpression)

        // Clean up whitespace around list tags
        cleaned = cleaned.replacingOccurrences(of: #"\s*<ul>\s*"#, with: "<ul>", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"\s*</ul>\s*"#, with: "</ul>", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"\s*<ol>\s*"#, with: "<ol>", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"\s*</ol>\s*"#, with: "</ol>", options: .regularExpression)

        return cleaned
    }

    private func formatDate(_ dateString: String) -> String {
        // RFC 2822 format (e.g., "Mon, 17 Nov 2025 18:53:41 -0800")
        let rfc2822Formatter = DateFormatter()
        rfc2822Formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        rfc2822Formatter.locale = Locale(identifier: "en_US_POSIX")

        if let date = rfc2822Formatter.date(from: dateString) {
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .none
            return displayFormatter.string(from: date)
        }

        // Sparkle format (e.g., "17 November 2025 18:53:41 +0000")
        let sparkleFormatter = DateFormatter()
        sparkleFormatter.dateFormat = "dd MMMM yyyy HH:mm:ss Z"
        sparkleFormatter.locale = Locale(identifier: "en_US_POSIX")

        if let date = sparkleFormatter.date(from: dateString) {
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .none
            return displayFormatter.string(from: date)
        }

        // Common datetime format (e.g., "2021-11-18 17:06:23")
        let datetimeFormatter = DateFormatter()
        datetimeFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        datetimeFormatter.locale = Locale(identifier: "en_US_POSIX")

        if let date = datetimeFormatter.date(from: dateString) {
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .none
            return displayFormatter.string(from: date)
        }

        // Date-only format (e.g., "2021-11-18")
        let dateOnlyFormatter = DateFormatter()
        dateOnlyFormatter.dateFormat = "yyyy-MM-dd"
        dateOnlyFormatter.locale = Locale(identifier: "en_US_POSIX")

        if let date = dateOnlyFormatter.date(from: dateString) {
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .none
            return displayFormatter.string(from: date)
        }

        // ISO 8601 format without separators (e.g., "2025-11-03T04:59:29Z")
        let compactISO8601Formatter = DateFormatter()
        compactISO8601Formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        compactISO8601Formatter.locale = Locale(identifier: "en_US_POSIX")
        compactISO8601Formatter.timeZone = TimeZone(secondsFromGMT: 0)

        if let date = compactISO8601Formatter.date(from: dateString) {
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .none
            return displayFormatter.string(from: date)
        }

        // ISO 8601 format (flexible catch-all)
        let iso8601Formatter = ISO8601DateFormatter()
        iso8601Formatter.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate, .withColonSeparatorInTime, .withFractionalSeconds]
        if let date = iso8601Formatter.date(from: dateString) {
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .none
            return displayFormatter.string(from: date)
        }

        // If all parsing fails, return original string
        return dateString
    }

    private static func standardizeFont(
        in nsAttributedString: NSAttributedString, fontSize: CGFloat, primaryText: Color, accent: Color
    ) -> AttributedString {
        let mutableString = NSMutableAttributedString(attributedString: nsAttributedString)
        let textRange = NSRange(location: 0, length: mutableString.length)
        let systemFont = NSFont.systemFont(ofSize: fontSize)

        // Convert SwiftUI colors to NSColor
        let bodyColor = NSColor(primaryText)
        let linkColor = NSColor(accent)

        // Remove all existing styling attributes
        mutableString.removeAttribute(.foregroundColor, range: textRange)
        mutableString.removeAttribute(.backgroundColor, range: textRange)
        mutableString.removeAttribute(.shadow, range: textRange)
        mutableString.removeAttribute(.font, range: textRange)

        // Apply base styling: system font + body text color
        mutableString.addAttribute(.font, value: systemFont, range: textRange)
        mutableString.addAttribute(.foregroundColor, value: bodyColor, range: textRange)

        // Preserve bold/italic traits from original HTML
        nsAttributedString.enumerateAttribute(.font, in: textRange, options: .reverse) { (fontObject, range, _) in
            guard let font = fontObject as? NSFont else { return }

            let traits = font.fontDescriptor.symbolicTraits
            let fontDescriptor = systemFont.fontDescriptor.withSymbolicTraits(traits)
            if let font = NSFont(descriptor: fontDescriptor, size: systemFont.pointSize) {
                mutableString.addAttribute(.font, value: font, range: range)
            }
        }

        // Apply accent color to links
        nsAttributedString.enumerateAttribute(.link, in: textRange, options: []) { (linkValue, range, _) in
            if linkValue != nil {
                mutableString.addAttribute(.foregroundColor, value: linkColor, range: range)
            }
        }

        return AttributedString(mutableString)
    }

    // MARK: - Unsupported App Content View

    @ViewBuilder
    private func unsupportedContentView(for app: UpdateableApp) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("This application does not have a supported installer. You may try to adopt it into Homebrew if it exists in the Cask repo.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if isSearchingCasks || (brewManager.isLoadingAvailablePackages && brewManager.allAvailableCasks.isEmpty) {
                ProgressView("Searching for matching casks...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if brewManager.allAvailableCasks.isEmpty {
                VStack(spacing: 12) {
                    if let issue = brewManager.availableCatalogIssue {
                        Label(issue, systemImage: "exclamationmark.triangle")
                    } else {
                        Text("No packages found").foregroundStyle(.secondary)
                    }
                    Button("Retry") { caskAttempt += 1 }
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

                Button(isAdopting ? LocalizedStringKey("Adopting...") : "Adopt with Homebrew") {
                    performAdoption(for: app)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canAdopt)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .task(id: caskAttempt) { await loadCasksForAdoption(for: app) }
    }

    // MARK: - Adoption Support Methods

    private var canAdopt: Bool {
        if isSearchingCasks || isAdopting { return false }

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

    // The selection owns this task. Ignore stale results when moving through the sidebar.
    private func loadCasksForAdoption(for app: UpdateableApp) async {
        isSearchingCasks = true
        if brewManager.allAvailableCasks.isEmpty {
            await brewManager.loadAvailablePackages(appState: appState)
        }
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        let matches = findMatchingCasks(for: app.appInfo, from: brewManager.allAvailableCasks)
        guard !Task.isCancelled else { return }
        matchingCasks = matches
        isSearchingCasks = false
        if matches.count == 1, matches[0].isVersionCompatible {
            selectedCaskToken = matches[0].token
        }
    }

    private func validateManualEntry(_ token: String) {
        guard let app = app else { return }
        guard !token.isEmpty, token.count >= 2 else {
            manualEntryValidation = nil
            return
        }

        let validated = validateManualCaskEntry(token, for: app.appInfo, from: brewManager.allAvailableCasks)
        if validated != nil {
            manualEntryValidation = validated
            selectedCaskToken = nil
        } else {
            manualEntryValidation = nil
        }
    }

    private func performAdoption(for app: UpdateableApp) {
        guard let cask = selectedCask else { return }

        isAdopting = true
        adoptionError = nil

        Task {
            do {
                try await HomebrewController.shared.adoptCask(token: cask.token)

                await brewManager.loadInstalledPackages()
                invalidateCaskLookupCache()

                let folderPaths = await MainActor.run {
                    FolderSettingsManager.shared.folderPaths
                }
                await loadAppsAsync(folderPaths: folderPaths, useStreaming: false)

                await MainActor.run {
                    isAdopting = false
                }

                // Trigger update scan to recategorize the app
                await UpdateManager.shared.scanIfNeeded(forceReload: true, sources: [.homebrew])
            } catch {
                await MainActor.run {
                    adoptionError = "Failed to adopt: \(error.localizedDescription)"
                    isAdopting = false
                }
            }
        }
    }

    // MARK: - Helper Methods

    private func openInAppStore(urlString: String) {
        guard var urlComponents = URLComponents(string: urlString) else {
            return
        }
        urlComponents.scheme = "macappstore"
        if let url = urlComponents.url {
            NSWorkspace.shared.open(url)
        }
    }

    private func loadReleaseNotes(for app: UpdateableApp) async {
        guard app.fetchedReleaseNotes == nil,
              let link = app.releaseNotesLink, let url = URL(string: link) else { return }

        loadingNotesID = app.id
        defer {
            if loadingNotesID == app.id { loadingNotesID = nil }
        }
        do {
            // Avoid fetching external pages for rows passed over during keyboard navigation.
            try await Task.sleep(for: .milliseconds(180))
            let request = URLRequest(url: url, timeoutInterval: 3)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled,
                  let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  let content = String(data: data, encoding: .utf8),
                  !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            updateManager.updateFetchedReleaseNotes(for: app.id, content: content)
        } catch {
            // Keep any inline notes when selection changes or the request fails.
        }
    }

    /// Keep progress ticks out of the HTML importer. The rendered text still
    /// tracks the selected source, the user's theme and the scaled body font.
    private struct ReleaseNotesText: View, Equatable {
        let notes: String
        let source: UpdateSource
        let fontSize: CGFloat
        let primaryText: Color
        let accent: Color

        var body: some View {
            let description = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if description.range(of: #"</?[A-Za-z][^>]*>"#, options: .regularExpression) != nil {
                HTMLNotes(html: description, fontSize: fontSize, primaryText: primaryText, accent: accent)
                    .id(description)
            } else {
                let text = source == .appStore ? description : UpdateDetailView.preprocessChangelogText(description)
                Text(verbatim: text).font(.body).foregroundStyle(primaryText)
            }
        }
    }

    /// Keep WebKit imports out of SwiftUI layout and table selection callbacks.
    /// Release notes are text. Linked images, scripts and stylesheets aren't needed.
    private struct HTMLNotes: View {
        let html: String
        let fontSize: CGFloat
        let primaryText: Color
        let accent: Color
        @State private var document: NSAttributedString?
        @State private var failed = false

        var body: some View {
            Group {
                if let document {
                    Text(UpdateDetailView.standardizeFont(
                        in: document, fontSize: fontSize, primaryText: primaryText, accent: accent
                    ))
                } else if failed {
                    Text("No release notes were found").foregroundStyle(.secondary)
                } else {
                    ProgressView("Loading...").controlSize(.small)
                }
            }
            .task {
                guard document == nil else { return }
                do {
                    try await Task.sleep(for: .milliseconds(120))
                    let policy = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">"#
                    let source = policy + UpdateDetailView.preprocessHTML(html)
                    let (result, _) = try await NSAttributedString.fromHTML(source, options: [.timeout: 5])
                    try Task.checkCancellation()
                    if result.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        failed = true
                    } else {
                        document = result
                    }
                } catch {
                    if !Task.isCancelled { failed = true }
                }
            }
        }
    }
}
