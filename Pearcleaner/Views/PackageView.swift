// Modified for the personal Pear Review build on 2026-12-30.
//
//  PackageView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 8/10/25.
//

import SwiftUI
import AlinFoundation

private enum PackageSortOption: String, CaseIterable {
    case packageName = "Name"
    case packageId = "ID"
    case installer = "Installer"
    case version = "Version"
    case installDate = "Install Date"
    case size = "Size"
    case files = "Files"

    var displayName: String {
        String(localized: String.LocalizationValue(rawValue))
    }

    var systemImage: String {
        switch self {
        case .packageName: return "list.bullet"
        case .packageId: return "number"
        case .installer: return "app.badge"
        case .version: return "tag"
        case .installDate: return "calendar"
        case .size: return "internaldrive"
        case .files: return "doc.on.doc"
        }
    }

    var comparator: KeyPathComparator<PackageInfo> {
        switch self {
        case .packageName: return .init(\.displayName)
        case .packageId: return .init(\.packageId)
        case .installer: return .init(\.installProcessName)
        case .version: return .init(\.version)
        case .installDate: return .init(\.installTimestamp)
        case .size: return .init(\.totalSizeFromBOM)
        case .files: return .init(\.totalFilesInBOM)
        }
    }
}

struct PackageInfo: Identifiable, Hashable, Equatable {
    let id = UUID()
    let packageId: String
    let packageName: String
    let packageFileName: String
    let version: String
    let installDate: String
    let installProcessName: String
    var bomFiles: [String]
    let receiptPath: String
    let installLocation: String
    var bomFilesLoaded: Bool = false

    // Additional metadata from the installer receipt.
    let packageGroups: [String]           // Groups this package belongs to
    let additionalInfo: String            // Extra package information
    let readOnly: Bool
    let receiptStamps: [ReceiptCatalog.Stamp]
    let receiptStoragePaths: [String]     // All receipt file paths
    var totalSizeFromBOM: Int64           // Total installed size from BOM
    var totalFilesInBOM: Int              // Total file count from BOM

    var displayName: String {
        if !packageFileName.isEmpty {
            // Remove .pkg extension for cleaner display
            let name = packageFileName.hasSuffix(".pkg") ? String(packageFileName.dropLast(4)) : packageFileName
            return name
        } else if !packageName.isEmpty {
            return packageName
        } else {
            return packageId
        }
    }
}

private extension PackageInfo {
    var identityLabel: String {
        displayName == packageId ? packageId : "\(displayName)\n\(packageId)"
    }

    var installationDate: Date? {
        guard let time = TimeInterval(installDate), time.isFinite else { return nil }
        return Date(timeIntervalSince1970: time)
    }

    var installTimestamp: TimeInterval {
        if let installationDate { return installationDate.timeIntervalSince1970 }
        // Some receipts contain a calendar date without a time of day.
        guard !installDate.isEmpty else { return -.infinity }
        let calendarDate = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
        return (try? calendarDate.parse(installDate))?.timeIntervalSince1970 ?? -.infinity
    }

    func dateLabel(detailed: Bool = false) -> String {
        guard let installationDate else { return installDate.isEmpty ? "—" : installDate }
        return installationDate.formatted(date: detailed ? .abbreviated : .numeric,
                                          time: detailed ? .standard : .omitted)
    }


    var sizeLabel: String {
        totalSizeFromBOM > 0 ? totalSizeFromBOM.formatted(.byteCount(style: .file)) : "—"
    }

    var fileCountLabel: String {
        totalFilesInBOM > 0 ? totalFilesInBOM.formatted() : "—"
    }
}

struct PackageView: View {
    @EnvironmentObject var appState: AppState
    @State private var packages: [PackageInfo] = []
    @State private var isLoading: Bool = false
    @State private var receiptReadFailed = false
    @State private var lastRefreshDate: Date?
    @State private var searchText: String = ""
    @State private var selectedPackage: PackageInfo.ID?
    @State private var showingDetails = false
    @State private var pendingForget: PackageInfo?
    @State private var loadingReceipts: [PackageInfo.ID: Task<[String]?, Never>] = [:]
    @State private var unreadableReceipts = Set<PackageInfo.ID>()
    @State private var sortOrder: [KeyPathComparator<PackageInfo>] = [.init(\.displayName)]
    @FocusState private var tableFocused: Bool
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false

    // Uninstall sheet state
    @State private var uninstallSheetWindow: NSWindow?
    @State private var selectedFilesToUninstall: Set<String> = []

    private var filteredPackages: [PackageInfo] {
        var packages = self.packages.filter { !$0.packageId.hasPrefix("com.apple.") }

        if !searchText.isEmpty {
            packages = packages.filter { package in
                package.displayName.localizedCaseInsensitiveContains(searchText) ||
                package.packageId.localizedCaseInsensitiveContains(searchText) ||
                package.version.localizedCaseInsensitiveContains(searchText)
            }
        }

        // Keep receipts without a recorded installer at the end.
        if sortOption == .installer {
            return packages.sorted { first, second in
                if first.installProcessName.isEmpty != second.installProcessName.isEmpty {
                    return !first.installProcessName.isEmpty
                }
                if first.installProcessName == second.installProcessName {
                    return first.displayName.localizedStandardCompare(second.displayName) == .orderedAscending
                }
                return first.installProcessName.localizedStandardCompare(second.installProcessName) == .orderedAscending
            }
        }
        return packages.sorted(using: sortOrder)
    }

    private var sortOption: PackageSortOption {
        PackageSortOption.allCases.first { $0.comparator.keyPath == sortOrder.first?.keyPath } ?? .packageName
    }

    var body: some View {
        let visible = filteredPackages
        let selection = selectedPackage.flatMap { id in visible.first(where: { $0.id == id }) }
        VStack(alignment: .leading, spacing: 0) {
            UtilityListHeader(search: $searchText, lastRefresh: lastRefreshDate, submit: {
                guard let first = visible.first else { return }
                selectedPackage = first.id
                tableFocused = true
            }) {
                if !isLoading && !visible.isEmpty {
                    Text(visible.count == 1 ? LocalizedStringKey("1 package") : "\(visible.count) packages")
                }
            }
            if receiptReadFailed {
                Label("Some receipts could not be verified. The package list is incomplete.", systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal)
            }
            if isLoading {
                ProgressView("Loading packages...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                if !searchText.isEmpty {
                    UtilityListEmptyState(message: "No results", icon: "magnifyingglass", action: "Clear Search") {
                        searchText = ""
                    }
                } else {
                    UtilityListEmptyState(message: "No packages found", icon: "shippingbox",
                                          action: "Refresh", perform: refreshPackages)
                }
            } else {
                GeometryReader { geometry in
                    let minima = WindowLayout.packagePaneMinima(height: geometry.size.height)
                    VSplitView {
                        packageTable(visible)
                            .frame(minHeight: minima.list)
                        if showingDetails, let package = selection {
                            packageDetails(package)
                                .id(package.id)
                                .frame(minHeight: minima.detail, idealHeight: minima.detail + 15)
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
        .onChange(of: selection?.id) { id in
            guard id == nil else { return }
            selectedPackage = nil
            showingDetails = false
        }
        .confirmationDialog(
            Text(verbatim: pendingForget?.identityLabel ?? ""),
            isPresented: Binding(get: { pendingForget != nil }, set: { if !$0 { pendingForget = nil } }),
            titleVisibility: .visible,
            presenting: pendingForget
        ) { package in
            Button("Forget", role: .destructive) { forgetPackage(package) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Remove package from system records (does not delete files)")
        }
        .onAppear {
            if packages.isEmpty {
                refreshPackages()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("PackagesViewShouldRefresh"))) { _ in
            // Refresh packages
            refreshPackages()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Sort By", selection: Binding(get: { sortOption }, set: { sortOrder = [$0.comparator] })) {
                        ForEach(PackageSortOption.allCases, id: \.self) { option in
                            Label(option.displayName, systemImage: option.systemImage).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(sortOption.displayName, systemImage: sortOption.systemImage)
                }
                .labelStyle(.titleAndIcon)
                .help("Sort By")

                Button {
                    refreshPackages()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh")
                .disabled(isLoading)
            }
            WindowPanels()
        }
    }

    private func packageTable(_ visible: [PackageInfo]) -> some View {
        Table(visible, selection: $selectedPackage, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.displayName) { package in
                PackageNameCell(package: package, selected: selectedPackage == package.id,
                                idFirst: sortOrder.first?.keyPath == \PackageInfo.packageId)
            }
            .width(min: 168, ideal: 200)

            TableColumn("Version", value: \.version) { package in
                Text(verbatim: package.version.isEmpty ? "—" : package.version)
                    .lineLimit(1).truncationMode(.middle)
                    .help(Text(verbatim: package.version))
            }
            .width(min: 58, ideal: 78, max: 220)

            TableColumn("Install Date", value: \.installTimestamp) { package in
                PackageDateCell(package: package, selected: selectedPackage == package.id)
            }
            .width(min: 96, ideal: 110, max: 240)

            TableColumn("Size", value: \.totalSizeFromBOM) { package in
                Text(verbatim: package.sizeLabel)
                    .monospacedDigit().lineLimit(1)
                    .help(Text(verbatim: package.sizeLabel))
            }
            .width(min: 68, ideal: 82, max: 160)

            TableColumn("Files", value: \.totalFilesInBOM) { package in
                Text(verbatim: package.fileCountLabel)
                    .monospacedDigit().lineLimit(1)
                    .help(Text(verbatim: package.fileCountLabel))
            }
            .width(min: 48, ideal: 59, max: 130)

            TableColumn("Actions") { package in
                packageControls(package)
            }
            .width(min: 60, ideal: 68, max: 100)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .scrollIndicators(scrollIndicators ? .automatic : .never)
        .focused($tableFocused)
        .contextMenu(forSelectionType: PackageInfo.ID.self) { ids in
            if let id = ids.first, let package = visible.first(where: { $0.id == id }) {
                Button("Show Details") { showDetails(for: package) }
                Divider()
                packageActions(package)
            }
        } primaryAction: { ids in
            if let id = ids.first, let package = visible.first(where: { $0.id == id }) {
                showDetails(for: package)
            }
        }
    }

    private func showDetails(for package: PackageInfo) {
        selectedPackage = package.id
        showingDetails = true
    }

    private func packageControls(_ package: PackageInfo) -> some View {
        let open = showingDetails && selectedPackage == package.id
        return HStack(spacing: 10) {
            Button {
                if open {
                    showingDetails = false
                } else {
                    showDetails(for: package)
                }
            } label: {
                Label(open ? LocalizedStringKey("Hide details") : "Details", systemImage: open ? "info.circle.fill" : "info.circle")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help(open ? LocalizedStringKey("Hide details") : "Show file details")
            .accessibilityValue(Text(verbatim: package.identityLabel))

            Menu {
                packageActions(package)
            } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityValue(Text(verbatim: package.identityLabel))
        }
        .font(.title3)
        .disabled(appState.isMovingToTrash || uninstallSheetWindow != nil)
    }

    @ViewBuilder
    private func packageActions(_ package: PackageInfo) -> some View {
        if package.readOnly {
            Label("System receipt · Read only", systemImage: "lock")
        } else {
            Button("Uninstall", role: .destructive) { uninstallPackage(package) }
                .help("Review package files before moving them to the Trash.")
                .disabled(appState.isMovingToTrash || uninstallSheetWindow != nil)
            Divider()
            Button("Forget", role: .destructive) { pendingForget = package }
                .help("Remove package from system records (does not delete files)")
                .disabled(appState.isMovingToTrash || uninstallSheetWindow != nil)
        }
    }

    private func packageDetails(_ package: PackageInfo) -> some View {
        PackageDetailsView(package: package, receiptUnavailable: unreadableReceipts.contains(package.id)) {
            showingDetails = false
            tableFocused = true
        } onRefresh: {
            refreshPackages()
        } isCurrent: {
            packages.contains(where: { $0 == package })
        }
        .task(id: package.id) {
            _ = await packageWithFiles(package)
        }
    }

    // Only expand receipts when a user requests details or starts an action.
    // Share work across a details pane and a sheet for the same receipt.
    private func packageWithFiles(_ package: PackageInfo) async -> PackageInfo? {
        guard let current = packages.first(where: { $0.id == package.id }) else { return nil }
        if current.bomFilesLoaded { return current }
        let request = loadingReceipts[current.id] ?? Task { await loadBOMFiles(for: current) }
        loadingReceipts[current.id] = request
        let files = await request.value
        loadingReceipts[current.id] = nil
        guard let index = packages.firstIndex(where: { $0.id == current.id }) else { return nil }
        guard let files else {
            unreadableReceipts.insert(current.id)
            return nil
        }
        unreadableReceipts.remove(current.id)
        if !packages[index].bomFilesLoaded {
            packages[index].bomFiles = files
            packages[index].bomFilesLoaded = true
        }
        return packages[index]
    }

    private func loadBOMFiles(for package: PackageInfo) async -> [String]? {
        let result = await Task.detached(priority: .userInitiated) { () -> ([String], Int64, Int)? in
            guard let receipt = PKGManager.current(package),
                  let paths = PKGManager.readPackageFiles(receipt: receipt, installLocation: receipt.location) else {
                return nil
            }
            let counts = PKGManager.getBOMInfo(for: receipt)
            return (paths, counts?.totalSize ?? 0, counts?.fileCount ?? 0)
        }.value
        guard let result, let index = packages.firstIndex(where: { $0.id == package.id }) else { return nil }
        packages[index].totalSizeFromBOM = result.1
        packages[index].totalFilesInBOM = result.2
        return result.0
    }

    private func reportMissingReceipt() {
        showCustomAlert(title: String(localized: "Removal Failed"),
                        message: String(localized: "The package file list is unavailable or has changed. Refresh and try again."),
                        style: .warning)
    }

    private func refreshPackages() {
        guard !isLoading, !appState.isMovingToTrash, uninstallSheetWindow == nil else { return }
        GlobalConsoleManager.shared.appendOutput("Refreshing packages...\n", source: CurrentPage.packages.title)
        isLoading = true
        packages = []
        receiptReadFailed = false
        unreadableReceipts.removeAll()

        Task {
            let (loaded, incomplete) = await Task.detached(priority: .userInitiated) {
                let catalog = ReceiptCatalog()
                let records = catalog.records.compactMap { PKGManager.getPackageInfo(from: $0) }
                return (records, catalog.skipped > 0 || records.count != catalog.records.count)
            }.value
            packages = loaded
            receiptReadFailed = incomplete
            lastRefreshDate = Date()
            isLoading = false
        }
    }

    private func forgetPackage(_ package: PackageInfo) {
        guard !package.readOnly, !appState.isMovingToTrash, !UndoHistoryManager.shared.isRestoring,
              uninstallSheetWindow == nil, packages.contains(where: { $0.id == package.id }) else { return }
        appState.isMovingToTrash = true
        GlobalConsoleManager.shared.appendOutput("Starting forget operation for \(package.displayName)...\n", source: CurrentPage.packages.title)
        Task { @MainActor in
            defer { appState.isMovingToTrash = false }
            guard let receipt = await packageWithFiles(package) else {
                reportMissingReceipt()
                return
            }
            await performPackageForget(receipt)
        }
    }

    private func uninstallPackage(_ package: PackageInfo) {
        guard !package.readOnly else { return }
        GlobalConsoleManager.shared.appendOutput("Starting uninstall operation for \(package.displayName)...\n", source: CurrentPage.packages.title)
        Task {
            await prepareUninstall(package)
        }
    }

    private func performPackageForget(_ package: PackageInfo) async {
        let files = package.bomFiles
        let name = extractAppBundleName(from: files)
        let review = await Task.detached(priority: .userInitiated) { () -> [URL: FileReviewIdentity]? in
            guard !package.readOnly, let receipt = PKGManager.current(package),
                  let manifest = PKGManager.readPackageFiles(receipt: receipt, installLocation: receipt.location),
                  manifest == files else { return nil }
            if let name {
                let roots = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
                if roots.contains(where: { FileManager.default.fileExists(atPath: $0 + "/" + name) }) { return nil }
            }
            return Dictionary(uniqueKeysWithValues: zip(receipt.files, receipt.identities))
        }.value
        guard let review, !review.isEmpty else {
            reportMissingReceipt()
            return
        }
        let records = Set(review.keys)
        let moved = await FileManagerUndo.shared.moveReviewedFiles(
            records, reviewed: review, appName: "PKG-\(package.packageId)",
            stillReviewing: { packages.contains(package) })
        let success = moved == records
        await MainActor.run {
            if success {
                GlobalConsoleManager.shared.appendOutput("✓ Completed forget operation for \(package.displayName)\n", source: CurrentPage.packages.title)
                // Remove the package from the local array
                packages.removeAll { $0.id == package.id }
            } else {
                showCustomAlert(
                    title: "Forget Failed",
                    message: "Failed to forget package '\(package.displayName)'. The package may require additional permissions or may not exist.",
                    style: .critical
                )
            }
        }
    }

    private func prepareUninstall(_ package: PackageInfo) async {
        guard uninstallSheetWindow == nil, !appState.isMovingToTrash, !UndoHistoryManager.shared.isRestoring,
              packages.contains(where: { $0.id == package.id }) else { return }
        selectedFilesToUninstall = []
        showUninstallSheet(package: package, snapshot: nil)
        guard let review = uninstallSheetWindow else { return }

        let loaded = await packageWithFiles(package)
        guard uninstallSheetWindow === review, let owner = review.sheetParent else { return }
        guard let updatedPackage = loaded else {
            owner.endSheet(review)
            uninstallSheetWindow = nil
            reportMissingReceipt()
            return
        }

        // Both receipt lookup and path inspection can outlive a cancelled sheet.
        let snapshot = await PackageFileReview.load(updatedPackage, includeReceipts: true)
        guard uninstallSheetWindow === review, let parent = review.sheetParent else { return }
        if snapshot.files.isEmpty {
            parent.endSheet(review)
            uninstallSheetWindow = nil
            showCustomAlert(
                title: "No Files Found",
                message: "No files found to uninstall for package '\(package.displayName)'.\n\nWould you like to forget this package? This will remove it from system records only.",
                style: .informational,
                onOk: { forgetPackage(updatedPackage) }
            )
            return
        }
        selectedFilesToUninstall = snapshot.verified
        showUninstallSheet(package: updatedPackage, snapshot: snapshot)
    }

    private func showUninstallSheet(package: PackageInfo, snapshot: PackageFileReview?) {
        guard let parentWindow = uninstallSheetWindow?.sheetParent ?? NSApp.keyWindow else {
            return
        }

        // Create the SwiftUI view
        let contentView = PackageUninstallSheet(
            package: package,
            snapshot: snapshot,
            selectedFiles: $selectedFilesToUninstall,
            onConfirm: {
                let selection = selectedFilesToUninstall
                guard let snapshot, snapshot.canUninstall, !selection.isEmpty,
                      selection.isSubset(of: snapshot.verified), !snapshot.includesUncheckedFiles(selection),
                      let sheet = uninstallSheetWindow, sheet.sheetParent === parentWindow,
                      !appState.isMovingToTrash, !UndoHistoryManager.shared.isRestoring else { return }
                parentWindow.endSheet(sheet)
                uninstallSheetWindow = nil
                appState.isMovingToTrash = true
                Task { @MainActor in
                    let success = await snapshot.remove(selection, from: package, uninstall: true) {
                        packages.contains(where: { $0 == package })
                    }
                    appState.isMovingToTrash = false
                    if success, snapshot.completesPackage(selection) {
                        packages.removeAll { $0.id == package.id }
                    } else {
                        refreshPackages()
                    }
                }
            },
            onCancel: {
                if let sheetWindow = self.uninstallSheetWindow {
                    parentWindow.endSheet(sheetWindow)
                }
                self.uninstallSheetWindow = nil
            }
        )

        // If sheet already exists, update its content
        if let existingSheet = uninstallSheetWindow,
           let hostingController = existingSheet.contentViewController as? NSHostingController<PackageUninstallSheet> {
            hostingController.rootView = contentView
            return
        }

        // Create new sheet window
        let hostingController = NSHostingController(rootView: contentView)

        let sheetWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        sheetWindow.identifier = .packageReview
        sheetWindow.title = String(localized: "Uninstall Package")
        sheetWindow.contentViewController = hostingController
        sheetWindow.isReleasedWhenClosed = false

        self.uninstallSheetWindow = sheetWindow
        parentWindow.beginSheet(sheetWindow) { [weak sheetWindow] _ in
            // The window's standard close command can also end a sheet.
            if self.uninstallSheetWindow === sheetWindow {
                self.uninstallSheetWindow = nil
            }
        }
    }

    private func extractAppBundleName(from bomFiles: [String]) -> String? {
        // Look for .app bundle in the BOM files
        for file in bomFiles {
            if file.contains(".app/") {
                let components = file.components(separatedBy: "/")
                for component in components {
                    if component.hasSuffix(".app") {
                        return component
                    }
                }
            }
        }
        return nil
    }

}


private struct PackageNameCell: View {
    let package: PackageInfo
    let selected: Bool
    let idFirst: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "shippingbox")
                .font(.title3)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: idFirst ? package.packageId : package.displayName)
                    .fontWeight(.medium)
                if package.displayName != package.packageId {
                    Text(verbatim: idFirst ? package.displayName : package.packageId)
                        .font(.callout)
                        .foregroundStyle(selected ? Color.primary : ThemeColors.metadataLabel)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
        }
        .frame(minHeight: 40)
        .help(Text(verbatim: package.identityLabel))
    }
}

private struct PackageDateCell: View {
    let package: PackageInfo
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: package.dateLabel())
                .monospacedDigit()
            if !package.installProcessName.isEmpty {
                Text(verbatim: package.installProcessName)
                    .font(.callout)
                    .foregroundStyle(selected ? Color.primary : ThemeColors.metadataLabel)
            }
        }
        .lineLimit(1)
        .help(Text(verbatim: [package.dateLabel(detailed: true), package.installProcessName]
            .filter { !$0.isEmpty }.joined(separator: "\n")))
    }
}

private struct PackageDetailsView: View {
    let package: PackageInfo
    let receiptUnavailable: Bool
    let onClose: () -> Void
    let onRefresh: () -> Void
    let isCurrent: () -> Bool
    @EnvironmentObject private var appState: AppState
    @State private var isPerformingAction = false
    @State private var inspectedFiles: PackageFileReview?
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: package.displayName).font(.headline)
                    .lineLimit(2).truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer()
                if isPerformingAction { ProgressView().controlSize(.small) }
                Button(action: onClose) {
                    Label("Close", systemImage: "xmark.circle")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Hide details")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    receiptDetails
                    Divider()
                    fileHeader
                    contents
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(scrollIndicators ? .automatic : .never)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .task(id: package) {
            inspectedFiles = nil
            guard package.bomFilesLoaded else { return }
            let files = await PackageFileReview.load(package)
            guard !Task.isCancelled else { return }
            inspectedFiles = files
        }
    }

    private var receiptDetails: some View {
        VStack(alignment: .leading, spacing: 5) {
            if package.displayName != package.packageId {
                Text(verbatim: package.packageId)
            }
            HStack {
                Text("Receipt Path:").foregroundStyle(.secondary)
                Text(verbatim: package.receiptPath)
            }
            if !package.installLocation.isEmpty {
                HStack {
                    Text("Install Location:").foregroundStyle(.secondary)
                    Text(verbatim: package.installLocation.hasPrefix("/") ? package.installLocation : "/" + package.installLocation)
                }
            }
            DisclosureGroup("Details") {
                VStack(alignment: .leading, spacing: 6) {
                    if !package.version.isEmpty { Text("Version: \(package.version)") }
                    if !package.installDate.isEmpty {
                        HStack {
                            Text("Install Date").foregroundStyle(.secondary)
                            Text(verbatim: package.dateLabel(detailed: true))
                        }
                    }
                    if !package.installProcessName.isEmpty {
                        HStack {
                            Text("Installer:").foregroundStyle(.secondary)
                            Text(verbatim: package.installProcessName)
                        }
                    }
                    if !package.packageGroups.isEmpty {
                        HStack(alignment: .top) {
                            Text("Package Groups").foregroundStyle(.secondary)
                            Text(verbatim: package.packageGroups.joined(separator: "\n"))
                        }
                    }
                    if !package.additionalInfo.isEmpty {
                        HStack(alignment: .top) {
                            Text("Additional Info:").foregroundStyle(.secondary)
                            Text(verbatim: package.additionalInfo)
                        }
                    }
                    if package.readOnly {
                        Label("System receipt · Read only", systemImage: "lock")
                    }
                    if package.receiptStoragePaths.count > 1 {
                        Text("Receipt Storage Paths (\(package.receiptStoragePaths.count))")
                            .foregroundStyle(.secondary)
                        Text(verbatim: package.receiptStoragePaths.joined(separator: "\n"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 16)
                .padding(.top, 4)
            }
        }
        .textSelection(.enabled)
    }

    private var fileHeader: some View {
        HStack {
            InfoButton(text: String(localized: "Only existing files and recognized bundles are listed. Shared folders and symbolic links are skipped."))
            Text("Bill of Materials").font(.headline)
            if let inspectedFiles {
                let count = inspectedFiles.files.count
                Text(count == 1 ? LocalizedStringKey("1 file") : "\(count) files")
                    .foregroundStyle(.secondary)
                Spacer()
                if count > 1 && !package.readOnly {
                    Button("Remove All", role: .destructive) {
                        removeBomFiles(inspectedFiles.verified, review: inspectedFiles)
                    }
                    .disabled(isPerformingAction || appState.isMovingToTrash || !inspectedFiles.canUninstall)
                    .help("Delete all remaining package files")
                }
            }
        }
    }

    @ViewBuilder private var contents: some View {
        if receiptUnavailable {
            HStack {
                Label("The package file list is unavailable or has changed. Refresh and try again.",
                      systemImage: "exclamationmark.triangle")
                Spacer()
                Button("Refresh", action: onRefresh)
            }
        } else if let inspectedFiles {
            if !inspectedFiles.canUninstall {
                Label("Some files could not be verified. Refresh the list before removing them.",
                      systemImage: "exclamationmark.triangle")
            }
            if inspectedFiles.files.isEmpty {
                Text("No matching files")
            } else {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(inspectedFiles.files, id: \.self) { file in
                        BomFileRowView(
                            file: file,
                            onView: { openFileInFinder(file) },
                            canRemove: !package.readOnly && inspectedFiles.verified.contains(file) && !isPerformingAction
                                && !appState.isMovingToTrash && !inspectedFiles.includesUncheckedFiles([file]),
                            onRemove: { removeBomFiles([file], review: inspectedFiles) }
                        )
                    }
                }
            }
        } else {
            HStack {
                ProgressView().controlSize(.small)
                Text("Loading files...")
            }
        }
    }

    private func openFileInFinder(_ filePath: String) {
        let url = URL(fileURLWithPath: filePath)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func removeBomFiles(_ selected: Set<String>, review: PackageFileReview) {
        guard !isPerformingAction, !appState.isMovingToTrash, !UndoHistoryManager.shared.isRestoring,
              isCurrent(), !selected.isEmpty, selected.isSubset(of: review.verified),
              !review.includesUncheckedFiles(selected) else { return }
        isPerformingAction = true
        appState.isMovingToTrash = true
        Task { @MainActor in
            _ = await review.remove(selected, from: package, uninstall: false, stillCurrent: isCurrent)
            appState.isMovingToTrash = false
            isPerformingAction = false
            onRefresh()
        }
    }
}

/// A check can invalidate the list, but it must never add a target to an action.
private struct PackageFileReview {
    let files: [String]
    let verified: Set<String>
    private let containingFolders: Set<String>
    private let identities: [URL: FileReviewIdentity]
    private let receipts: [URL: FileReviewIdentity]?

    var canUninstall: Bool { receipts != nil && verified.count == files.count }

    func completesPackage(_ selection: Set<String>) -> Bool {
        PackageReviewPaths.completesPackage(selected: selection, verified: verified, total: files.count)
    }

    static func load(_ package: PackageInfo, includeReceipts: Bool = false) async -> Self {
        await Task.detached(priority: .userInitiated) {
            Self(package: package, includeReceipts: includeReceipts)
        }.value
    }

    private static func url(_ path: String) -> URL {
        URL(filePath: ScanPath.key(path), directoryHint: .inferFromPath)
    }

    private init(package: PackageInfo, includeReceipts: Bool) {
        files = PackageReviewPaths.existing(in: package.bomFiles, prefix: package.installLocation)
        let listed = Set(files.map { ScanPath.key($0).lowercased() })
        var parents = Set<String>()
        var valid = Set<String>()
        var checked: [URL: FileReviewIdentity] = [:]
        for file in files where file.hasPrefix("/") {
            let url = Self.url(file)
            var parent = (url.path.lowercased() as NSString).deletingLastPathComponent
            while !parent.isEmpty, parent != "/" {
                if listed.contains(parent) { parents.insert(parent) }
                parent = (parent as NSString).deletingLastPathComponent
            }
            guard FileReviewSelection.canSelect(url), let identity = FileReviewIdentity(url),
                  !identity.locked else { continue }
            valid.insert(file)
            checked[url] = identity
        }
        containingFolders = parents
        verified = valid
        identities = checked
        let records = includeReceipts ? Set(package.receiptStoragePaths) : []
        if records.isEmpty {
            receipts = [:]
        } else if records.allSatisfy({ $0.hasPrefix("/") }) {
            receipts = FileReviewIdentity.capture(Set(records.map(Self.url)))
        } else {
            receipts = nil
        }
    }

    // Moving a parent directory would also move a deselected child.
    func includesUncheckedFiles(_ selection: Set<String>) -> Bool {
        guard !selection.isEmpty && selection.count < files.count else { return false }
        let selected = Set(selection.map { ScanPath.key($0).lowercased() })
        guard !selected.isDisjoint(with: containingFolders) else { return false }
        for file in files where !selection.contains(file) {
            var path = ScanPath.key(file).lowercased()
            while path != "/" && !path.isEmpty {
                if selected.contains(path) { return true }
                path = (path as NSString).deletingLastPathComponent
            }
        }
        return false
    }

    func matches(_ other: Self) -> Bool {
        files == other.files && identities == other.identities && receipts == other.receipts
    }

    @MainActor
    func remove(_ selected: Set<String>, from package: PackageInfo, uninstall: Bool,
                stillCurrent: () -> Bool) async -> Bool {
        guard !package.readOnly, !selected.isEmpty, selected.isSubset(of: verified), !includesUncheckedFiles(selected),
              let receipts, !uninstall || canUninstall else { return false }
        let unchanged = await Task.detached(priority: .userInitiated) {
            guard let receipt = PKGManager.current(package),
                  let files = PKGManager.readPackageFiles(receipt: receipt, installLocation: receipt.location) else { return false }
            return files == package.bomFiles
        }.value
        guard unchanged else { Self.reportChange(); return false }
        let latest = await Self.load(package, includeReceipts: uninstall)
        guard stillCurrent(), matches(latest) else {
            Self.reportChange()
            return false
        }

        // Use only the user's selection and the original identities. The undo
        // manager checks those identities again after the authorization prompt.
        let targets = Set(ScanPath.uniqueRoots(selected.map(Self.url)))
        let name = uninstall ? "Package - \(package.displayName)" : "PKG-\(package.packageId)"
        let moved = await FileManagerUndo.shared.moveReviewedFiles(
            targets, reviewed: identities, appName: name, stillReviewing: stillCurrent)
        guard moved == targets else {
            Self.reportFailure()
            return false
        }
        // Keep the receipt if even one of the selected files could not be moved.
        if uninstall && completesPackage(selected) && !receipts.isEmpty {
            let records = Set(receipts.keys)
            let removed = await FileManagerUndo.shared.moveReviewedFiles(
                records, reviewed: receipts, appName: "PKG-\(package.packageId)", stillReviewing: stillCurrent)
            guard removed == records else {
                Self.reportFailure()
                return false
            }
        }
        return true
    }

    @MainActor
    private static func reportChange() {
        showCustomAlert(title: String(localized: "Removal Failed"),
                        message: String(localized: "The package files changed. Review the list and confirm again."),
                        style: .warning)
    }

    @MainActor
    private static func reportFailure() {
        showCustomAlert(title: String(localized: "Removal Failed"),
                        message: String(localized: "Couldn’t move all items to Trash. Refresh to check the list."),
                        style: .critical)
    }
}

private struct BomFileRowView: View {
    let file: String
    let onView: () -> Void
    let canRemove: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.text").foregroundStyle(.secondary).accessibilityHidden(true)
            Text(verbatim: file)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(Text(verbatim: file))
                .textSelection(.enabled)
            Spacer(minLength: 0)
            Button(action: onView) {
                Label("Show in Finder", systemImage: "folder")
            }
            .help("Show in Finder")
            Button(role: .destructive, action: onRemove) {
                Label("Move to Trash", systemImage: "trash")
            }
            .disabled(!canRemove)
            .help("Move to Trash")
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .padding(.vertical, 5)
    }
}

// MARK: - Package Uninstall Sheet

private struct PackageUninstallSheet: View {
    let package: PackageInfo
    let snapshot: PackageFileReview?
    @Binding var selectedFiles: Set<String>
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @State private var searchText = ""
    @State private var focusRequest = 0

    var body: some View {
        let files = snapshot?.files ?? []
        let canUninstall = snapshot?.canUninstall == true
        let nested = snapshot?.includesUncheckedFiles(selectedFiles) == true
        let matches = searchText.isEmpty ? files : files.filter { $0.localizedCaseInsensitiveContains(searchText) }
        let visible = Set(matches)
        let hidden = selectedFiles.subtracting(visible).count
        let all = !visible.isEmpty && visible.isSubset(of: selectedFiles)
        StandardSheetView(
            title: String(localized: "Uninstall Package"),
            width: 600,
            height: 500,
            onClose: onCancel
        ) {
            VStack(spacing: 12) {
                HStack {
                    Text(verbatim: package.displayName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Text(verbatim: package.displayName))
                    Spacer()
                    Text("\(selectedFiles.count) of \(files.count) selected")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if files.isEmpty {
                    ProgressView("Loading package files...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    NativeSearchField(text: $searchText, placeholder: String(localized: "Filter files..."),
                                      identifier: "package-file-search", request: focusRequest)
                        .onReceive(NotificationCenter.default.publisher(for: .focusPackageFiles)) { _ in
                            if NSApp.keyWindow?.identifier == .packageReview { focusRequest &+= 1 }
                        }
                    if !canUninstall {
                        Label("Some files could not be verified. Refresh the list before removing them.",
                              systemImage: "exclamationmark.triangle")
                    } else if nested {
                        Label("Deselect folders that contain unchecked files.", systemImage: "exclamationmark.triangle")
                    }
                    if canUninstall && !nested && !selectedFiles.isEmpty && selectedFiles.count < files.count && hidden == 0 {
                        Label("The receipt will be kept because some files are unchecked.", systemImage: "info.circle")
                    }
                    if hidden > 0 {
                        HStack {
                            Label("\(hidden) selected outside search", systemImage: "eye.slash")
                            Spacer()
                            Button("Clear Search") { searchText = "" }
                        }
                    }
                    if matches.isEmpty {
                        VStack(spacing: 10) {
                            Text("No matching files")
                            if hidden == 0 { Button("Clear Search") { searchText = "" } }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(matches, id: \.self) { file in
                            Toggle(isOn: Binding(
                                get: { selectedFiles.contains(file) },
                                set: { checked in
                                    if checked { selectedFiles.insert(file) }
                                    else { selectedFiles.remove(file) }
                                }
                            )) {
                                Text(verbatim: file).lineLimit(1).truncationMode(.middle)
                            }
                            .toggleStyle(.checkbox)
                            .disabled(!canUninstall)
                            .help(Text(verbatim: file))
                        }
                        .listStyle(.inset(alternatesRowBackgrounds: true))
                    }
                }
            }
        } selectionControls: {
            Button {
                if all { selectedFiles.subtract(visible) }
                else { selectedFiles.formUnion(visible) }
            } label: {
                if searchText.isEmpty {
                    Text(all ? "Deselect All" : "Select All")
                } else {
                    Text(all ? "Deselect Results" : "Select Results")
                }
            }
            .buttonStyle(.borderless)
            .disabled(matches.isEmpty || !canUninstall)
        } actionButtons: {
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            // Return in the search field must never confirm removal.
            Button("Move to Trash", role: .destructive, action: onConfirm)
                .disabled(selectedFiles.isEmpty || !canUninstall || nested || hidden != 0)
        }
    }
}
