// Modified for the personal Pear Review build on 2026-12-29.
//
//  DevelopmentView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/15/24.
//
import SwiftUI
import AlinFoundation

struct PathEnv: Identifiable, Hashable, Equatable {
    let id = UUID()
    let name: String
    let paths: [String]
}

struct EnvironmentCleanerView: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject private var history = UndoHistoryManager.shared
    @State private var checking: UUID?
    @State private var pendingRemoval: DevelopmentPathReview?
    @State private var paths: [PathEnv] = []
    @State private var selectedPaths: Set<String> = []
    @State private var searchText: String = ""
    @State private var lastRefreshDate: Date?
    @State private var isLoading: Bool = false
    @State private var collapsedCategories: Set<String> = []
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false

    @State private var collapsedMatches: Set<String> = []
    private var collapsed: Binding<Set<String>> {
        searchText.isEmpty ? $collapsedCategories : $collapsedMatches
    }

    private var busy: Bool {
        isLoading || appState.isMovingToTrash || history.isRestoring || checking != nil || pendingRemoval != nil
    }

    private func refreshPaths() {
        guard !isLoading, !appState.isMovingToTrash, pendingRemoval == nil else { return }
        checking = nil
        GlobalConsoleManager.shared.appendOutput("Refreshing development paths...\n", source: CurrentPage.development.title)
        isLoading = true

        Task {
            await refreshPathsAsync()
        }
    }

    private func refreshPathsAsync(retaining selection: Set<String> = []) async {
        // Check each configured directory once, off the UI thread. The "All"
        // list is the union of those same rows and needs no second enumeration.
        let refreshedPaths = await Task.detached(priority: .userInitiated) {
            let manager = FileManager.default
            let environments = PathLibrary.getPaths().map { environment in
                let valid = environment.paths.filter { path in
                    let expanded = (path as NSString).expandingTildeInPath
                    var directory: ObjCBool = false
                    guard manager.fileExists(atPath: expanded, isDirectory: &directory) else { return false }
                    if !directory.boolValue { return true }
                    return (try? manager.contentsOfDirectory(atPath: expanded).contains { $0 != ".DS_Store" }) == true
                }
                return PathEnv(name: environment.name, paths: valid)
            }
            return [PathEnv(name: "All", paths: environments.flatMap(\.paths))] + environments
        }.value

        await MainActor.run {
            self.paths = refreshedPaths
            self.lastRefreshDate = Date()
            self.isLoading = false
            GlobalConsoleManager.shared.appendOutput("✓ Refreshed development paths\n", source: CurrentPage.development.title)

            // Update selected environment to its refreshed version
            if let selected = appState.selectedEnvironment {
                if let updated = paths.first(where: { $0.name == selected.name }) {
                    appState.selectedEnvironment = updated
                } else {
                    appState.selectedEnvironment = nil
                }
            } else {
                // Default to "All" if no environment is selected and paths exist
                if let allEnvironment = paths.first(where: { $0.name == "All" }),
                   !allEnvironment.paths.isEmpty {
                    appState.selectedEnvironment = allEnvironment
                }
            }

            // A row action should leave unrelated checkmarks intact.
            selectedPaths = selection.intersection(appState.selectedEnvironment?.paths ?? [])
        }
    }

    private var visiblePaths: [String] {
        guard let environment = appState.selectedEnvironment else { return [] }
        if searchText.isEmpty { return environment.paths }
        return environment.paths.filter { $0.localizedCaseInsensitiveContains(searchText) }
    }

    private var shownPaths: Set<String> {
        guard let environment = appState.selectedEnvironment else { return [] }
        return environment.shownPaths(matching: visiblePaths, groups: paths, collapsed: collapsed.wrappedValue)
    }

    var body: some View {
        let visible = visiblePaths
        VStack(alignment: .leading, spacing: 0) {
            UtilityListHeader(search: $searchText, lastRefresh: lastRefreshDate) {
                if !visible.isEmpty {
                    Text(visible.count == 1 ? LocalizedStringKey("1 path") : "\(visible.count) paths")
                    if checking != nil || (isLoading && !paths.isEmpty) {
                        ProgressView().controlSize(.small).accessibilityLabel("Loading...")
                    } else if appState.isMovingToTrash {
                        ProgressView().controlSize(.small).accessibilityLabel("Moving to Trash…")
                    }
                }
            }

            if isLoading && paths.isEmpty {
                ProgressView("Loading...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let environment = appState.selectedEnvironment {
                if ["VS Code", "Cursor", "Zed"].contains(environment.name) {
                    WorkspaceStorageCleanerView(ideName: environment.name)
                        .id(environment.name)
                        .padding(.bottom, 10)
                } else if environment.name == "Pip" {
                    PipPackageCleanerView()
                        .padding(.bottom, 10)
                }

                if visible.isEmpty {
                    emptyPaths
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            if environment.name == "All" {
                                let matches = Set(visible)
                                ForEach(paths.filter { $0.name != "All" }, id: \.name) { group in
                                    let rows = group.paths.filter(matches.contains)
                                    if !rows.isEmpty {
                                        pathGroup(group.name, rows: rows)
                                    }
                                }
                            } else {
                                ForEach(visible, id: \.self) { path in pathRow(path) }
                            }
                        }
                    }
                    .id(environment.id)
                    .disabled(isLoading)
                    .scrollIndicators(scrollIndicators ? .automatic : .never)
                }
            } else {
                emptyPaths
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 20)
        .onChange(of: searchText) { _ in collapsedMatches.removeAll() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isLoading && !selectedPaths.isEmpty {
                UtilitySelectionBar(visible: shownPaths, selected: $selectedPaths, search: $searchText) {
                    bulkActions
                }
                .disabled(busy)
            }
        }
        .confirmationDialog(
            removalTitle,
            isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { review in
            Button("Move to Trash", role: .destructive) { moveReviewed(review) }
            Button("Cancel", role: .cancel) {}
        } message: { review in
            if review.request.paths.count == 1, let path = review.request.paths.first {
                Text(verbatim: path)
            } else {
                Text("Selected folders include all their contents, even files outside the search results.")
            }
        }
        .onDisappear {
            checking = nil
            pendingRemoval = nil
        }
        .onAppear {
            refreshPaths()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("DevelopmentViewShouldRefresh"))) { _ in
            refreshPaths()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Development Environments", selection: selectedEnvironment) {
                        ForEach(paths, id: \.name) { environment in
                            Text(verbatim: "\(environment.title) (\(environment.paths.count))")
                                .tag(environment.name)
                                .disabled(environment.paths.isEmpty)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(appState.selectedEnvironment?.title ?? String(localized: "All"), systemImage: "list.bullet")
                }
                .labelStyle(.titleAndIcon)
                .help("Development Environments")
                .disabled(isLoading || paths.isEmpty || appState.isMovingToTrash)

                Button {
                    refreshPaths()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Refresh")
                .disabled(isLoading || appState.isMovingToTrash)
            }
            WindowPanels()
        }
    }

    private var selectedEnvironment: Binding<String> {
        Binding(
            get: { appState.selectedEnvironment?.name ?? "All" },
            set: { name in
                guard !appState.isMovingToTrash,
                      let environment = paths.first(where: { $0.name == name && !$0.paths.isEmpty }) else { return }
                checking = nil
                appState.selectedEnvironment = environment
                selectedPaths.removeAll()
            }
        )
    }

    @ViewBuilder private var emptyPaths: some View {
        if !searchText.isEmpty {
            VStack(spacing: 10) {
                Text("No results")
                if selectedPaths.isEmpty { Button("Clear Search") { searchText = "" } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            UtilityListEmptyState(message: "No paths found", icon: "folder", action: "Refresh", perform: refreshPaths)
        }
    }

    private func pathGroup(_ name: String, rows: [String]) -> some View {
        let isCollapsed = collapsed.wrappedValue.contains(name)
        return GroupBox {
            if !isCollapsed {
                ForEach(rows, id: \.self) { path in pathRow(path) }
            }
        }
        .groupBoxStyle(.collapsible(title: name, count: rows.count, isCollapsed: isCollapsed, onToggle: {
            if isCollapsed { collapsed.wrappedValue.remove(name) }
            else { collapsed.wrappedValue.insert(name) }
        }))
    }

    private func pathRow(_ path: String) -> some View {
        PathRowView(path: path, isSelected: Binding(
            get: { selectedPaths.contains(path) },
            set: { selected in
                guard !busy else { return }
                if selected { selectedPaths.insert(path) }
                else { selectedPaths.remove(path) }
            }
        ), busy: busy) { matchedPath, operation in
            requestRemoval(operation, paths: [matchedPath], row: path)
        }
    }

    @ViewBuilder private var bulkActions: some View {
        Button("Delete \(selectedPaths.count) Selected Folders", role: .destructive) {
            requestRemoval(.folders, paths: selectedPaths)
        }
        Button("Delete \(selectedPaths.count) Selected Contents", role: .destructive) {
            requestRemoval(.contents, paths: selectedPaths)
        }
    }

    private var removalTitle: Text {
        guard let request = pendingRemoval?.request else { return Text(verbatim: "") }
        if request.paths.count == 1 {
            return request.operation == .folders ? Text("Delete Folder") : Text("Delete Contents")
        }
        return request.operation == .folders
            ? Text("Delete \(request.paths.count) Selected Folders")
            : Text("Delete \(request.paths.count) Selected Contents")
    }

    private func isCurrent(_ request: DevelopmentPathRequest) -> Bool {
        request.isCurrent(environment: appState.selectedEnvironment?.id, shown: shownPaths, selected: selectedPaths)
    }

    private func requestRemoval(_ operation: DevelopmentPathRequest.Operation, paths: Set<String>, row: String? = nil) {
        guard !busy, let environment = appState.selectedEnvironment else { return }
        let request = DevelopmentPathRequest(operation: operation, paths: paths, row: row, environment: environment.id)
        guard isCurrent(request) else { return }
        let ticket = UUID()
        checking = ticket
        Task { @MainActor in
            defer { if checking == ticket { checking = nil } }
            do {
                let review = try await request.review()
                guard checking == ticket, !appState.isMovingToTrash, !history.isRestoring,
                      isCurrent(request) else { return }
                pendingRemoval = review
            } catch {
                guard checking == ticket, isCurrent(request) else { return }
                reportFailure(error.localizedDescription)
            }
        }
    }

    private func moveReviewed(_ review: DevelopmentPathReview) {
        let request = review.request
        guard !isLoading, !appState.isMovingToTrash, !history.isRestoring,
              checking == nil, isCurrent(request) else { return }
        appState.isMovingToTrash = true
        let retained = selectedPaths.subtracting(request.rows)
        Task { @MainActor in
            // Never use a later enumeration to enlarge the confirmed operation.
            guard await review.isUnchanged(), appState.selectedEnvironment?.id == request.environment,
                  !history.isRestoring else {
                appState.isMovingToTrash = false
                reportFailure(String(localized: "Files changed since the scan. Refresh before removing them."))
                return
            }
            let moved = await FileManagerUndo.shared.moveReviewedFiles(
                review.targets, reviewed: review.identities, appName: request.undoName
            ) {
                !history.isRestoring && appState.selectedEnvironment?.id == request.environment
            }
            appState.isMovingToTrash = false
            let message = String(localized: "Moved \(moved.count) of \(review.targets.count) items to Trash.")
            if moved == review.targets {
                GlobalConsoleManager.shared.appendOutput("✓ \(message)\n", source: CurrentPage.development.title)
            } else {
                reportFailure(message)
            }
            if !moved.isEmpty {
                isLoading = true
                await refreshPathsAsync(retaining: retained)
            }
        }
    }

    private func reportFailure(_ message: String) {
        GlobalConsoleManager.shared.appendOutput("\(message)\n", source: CurrentPage.development.title)
        showCustomAlert(title: String(localized: "Removal Failed"), message: message, style: .warning)
    }
}

private extension PathEnv {
    var title: String { name == "All" ? String(localized: "All") : name }

    func shownPaths(matching matches: [String], groups: [PathEnv], collapsed: Set<String>) -> Set<String> {
        guard name == "All" else { return Set(matches) }
        let open = groups.lazy.filter { $0.name != "All" && !collapsed.contains($0.name) }
        return Set(matches).intersection(open.flatMap(\.paths))
    }
}

private struct DevelopmentPathRequest: Equatable {
    enum Operation { case folders, contents }
    let operation: Operation
    let paths: Set<String>
    let row: String?
    let environment: PathEnv.ID

    var rows: Set<String> { row.map { [$0] } ?? paths }

    func isCurrent(environment: PathEnv.ID?, shown: Set<String>, selected: Set<String>) -> Bool {
        self.environment == environment && !paths.isEmpty && rows.isSubset(of: shown)
            && (row != nil ? paths.count == 1 : selected == paths)
    }

    var undoName: String {
        if row != nil, let path = paths.first {
            let name = (path as NSString).lastPathComponent
            return operation == .contents ? "Development - \(name) Contents" : "Development - \(name)"
        }
        let kind = operation == .contents ? "Contents" : "Folders"
        return "Development - \(kind) (\(paths.count))"
    }

    func review() async throws -> DevelopmentPathReview {
        try await Task.detached(priority: .userInitiated) {
            try DevelopmentPathReview(request: self)
        }.value
    }
}

/// The selected folders and their immediate contents are inspected off the main
/// thread. The undo manager will check these same identities after authorization.
private struct DevelopmentPathReview: Equatable {
    let request: DevelopmentPathRequest
    let targets: Set<URL>
    let identities: [URL: FileReviewIdentity]

    private enum Problem: LocalizedError {
        case empty, unavailable

        var errorDescription: String? {
            switch self {
            case .empty: return String(localized: "There are no files to remove")
            case .unavailable: return String(localized: "Some files could not be verified. Refresh the list before removing them.")
            }
        }
    }

    init(request: DevelopmentPathRequest) throws {
        self.request = request
        let folders = Set(request.paths.map { path in
            URL(filePath: ScanPath.key((path as NSString).expandingTildeInPath), directoryHint: .isDirectory)
        })
        guard let roots = FileReviewIdentity.capture(folders),
              roots.values.allSatisfy({ $0.kind == S_IFDIR }) else { throw Problem.unavailable }

        if request.operation == .folders {
            targets = Set(ScanPath.uniqueRoots(Array(folders)))
            identities = roots
        } else {
            let contents = try folders.flatMap {
                try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [])
            }
            guard !contents.isEmpty else { throw Problem.empty }
            // Overlapping folders can make a child redundant for the move.
            // Its identity still belongs to the review.
            guard let checked = FileReviewIdentity.capture(Set(contents)),
                  FileReviewIdentity.matches(folders, reviewed: roots) else { throw Problem.unavailable }
            identities = roots.merging(checked) { original, _ in original }
            targets = Set(ScanPath.uniqueRoots(contents))
        }
    }

    func isUnchanged() async -> Bool {
        await Task.detached(priority: .userInitiated) {
            self == (try? Self(request: request))
        }.value
    }
}

private struct PathRowView: View {
    @Environment(\.colorScheme) var colorScheme
    let path: String
    @Binding var isSelected: Bool
    let busy: Bool
    let onDelete: (String, DevelopmentPathRequest.Operation) -> Void
    @State private var checked = false
    @State private var isEmpty = true
    @State private var matchingPaths: [String] = []

    var body: some View {

        VStack(alignment: .leading, spacing: 10) {
            if !matchingPaths.isEmpty {
                ForEach(matchingPaths, id: \.self) { matchedPath in
                    HStack(spacing: 12) {
                        Toggle(matchedPath, isOn: $isSelected)
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .disabled(busy)
                        Button {
                            openInFinder(matchedPath)
                        } label: {
                            Label("Open in Finder", systemImage: "folder")
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Open in Finder")
                        matchedPath.pathWithArrows()
                            .help(Text(verbatim: matchedPath))
                        Spacer(minLength: 8)
                        UtilityFileSize(path: matchedPath).id(matchedPath)
                        Button("Delete Folder", role: .destructive) { onDelete(matchedPath, .folders) }
                            .disabled(busy)
                            .help("Delete the folder")
                        Button("Delete Contents", role: .destructive) { onDelete(matchedPath, .contents) }
                            .disabled(busy || isEmpty)
                            .help("Delete all files within this folder")
                    }
                    .controlSize(.small)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    .background(ThemeColors.shared(for: colorScheme).secondaryBG, in: RoundedRectangle(cornerRadius: 8))
                }
            } else {
                HStack {
                    Text(expandTilde(path))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)

                    Spacer()
                    if checked {
                        Text("Not Found").foregroundStyle(ThemeColors.metadataLabel)
                    } else {
                        ProgressView().controlSize(.small).accessibilityLabel("Loading...")
                    }
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(ThemeColors.shared(for: colorScheme).secondaryBG.clipShape(RoundedRectangle(cornerRadius: 8)))
            }
        }
        .task(id: path) {
            let result = await Task.detached(priority: .utility) { [path] in
                Self.inspect(path)
            }.value
            guard !Task.isCancelled else { return }
            matchingPaths = result.paths
            isEmpty = result.empty
            checked = true
        }
    }

    // A folder may disappear after the initial scan. Recheck without blocking
    // scrolling on large directories.
    private nonisolated static func inspect(_ path: String) -> (paths: [String], empty: Bool) {
        let expanded = (path as NSString).expandingTildeInPath
        let manager = FileManager.default
        let matches: [String]

        if !path.contains("*") {
            matches = manager.fileExists(atPath: expanded) ? [expanded] : []
        } else if expanded.contains("/*/") {
            let components = expanded.split(separator: "*", maxSplits: 1)
            guard components.count == 2 else { return ([], true) }
            let base = String(components[0])
            let suffix = String(components[1])
            let names = (try? manager.contentsOfDirectory(atPath: base)) ?? []
            matches = names.compactMap { name in
                guard name != ".DS_Store" else { return nil }
                let folder = (base as NSString).appendingPathComponent(name)
                let target = (folder as NSString).appendingPathComponent(suffix)
                return manager.fileExists(atPath: target) ? target : nil
            }
        } else {
            let base = (expanded as NSString).deletingLastPathComponent
            let prefix = (expanded as NSString).lastPathComponent.replacingOccurrences(of: "*", with: "")
            let names = (try? manager.contentsOfDirectory(atPath: base)) ?? []
            matches = names.filter { $0 != ".DS_Store" && $0.hasPrefix(prefix) }
                .map { (base as NSString).appendingPathComponent($0) }
        }

        let empty = matches.allSatisfy { folder in
            guard let contents = try? manager.contentsOfDirectory(atPath: folder) else { return true }
            return !contents.contains { $0 != ".DS_Store" }
        }
        return (matches, empty)
    }

    private func expandTilde(_ path: String) -> String {
        return NSString(string: path).expandingTildeInPath
    }

    private func openInFinder(_ matchedPath: String) {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: matchedPath) {
            NSWorkspace.shared.open(URL(fileURLWithPath: matchedPath))
        }
    }

}

struct WorkspaceStorageCleanerView: View {
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false
    @Environment(\.colorScheme) var colorScheme
    let ideName: String
    @State private var orphanedWorkspaces: [OrphanedWorkspace] = []
    @State private var isScanning = false
    @State private var lastScanDate: Date?
    
    struct OrphanedWorkspace {
        let id = UUID()
        let name: String
        let path: String
        let folderPath: String
        let size: String
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "macwindow")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Workspace Storage Cleaner")
                        .font(.headline)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    Text("Remove workspace storage for deleted project folders")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                }
                
                Spacer()
                
                Button(action: scanForOrphanedWorkspaces) {
                    HStack(spacing: 6) {
                        if isScanning {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "magnifyingglass")
                        }
                        Text(isScanning ? "Scanning..." : "Scan")
                    }
                }
                .disabled(isScanning)
                .controlSize(.small)
                .buttonStyle(.plain)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                .padding(.vertical, 8)
                .padding(.horizontal, 14)
                .controlGroup(Capsule(style: .continuous), level: .primary)
            }
            
            if !orphanedWorkspaces.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Found \(orphanedWorkspaces.count) orphaned workspace\(orphanedWorkspaces.count == 1 ? "" : "s")")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                        
                        Spacer()
                    }

                    ScrollView {
                        ForEach(orphanedWorkspaces, id: \.id) { workspace in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(workspace.name)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

                                    Text(verbatim: "\(workspace.folderPath)")
                                        .font(.caption)
                                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                }

                                Spacer()

                                Text(workspace.size)
                                    .font(.caption2)
                                    .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)

                                Button("Delete") {
                                    cleanOrphanedWorkspace(workspace)
                                }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                                .foregroundStyle(.red)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(ThemeColors.shared(for: colorScheme).secondaryText.opacity(0.1))
                            .cornerRadius(6)
                        }
                    }
                    .scrollIndicators(scrollIndicators ? .automatic : .never)
                    .frame(maxHeight: 180)
                    .fixedSize(horizontal: false, vertical: true)

                    HStack {
                        Spacer()

                        Button("Delete All") {
                            cleanAllOrphanedWorkspaces()
                        }
                        .disabled(isScanning)
                        .controlSize(.small)
                        .buttonStyle(.plain)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 14)
                        .controlGroup(Capsule(style: .continuous), level: .primary)

                        Button("Cancel") {
                            cancelWorkspaceCleanup()
                        }
                        .disabled(isScanning)
                        .controlSize(.small)
                        .buttonStyle(.plain)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 14)
                        .controlGroup(Capsule(style: .continuous), level: .primary)
                    }
                }
            } else if lastScanDate != nil {
                Text("No orphaned workspaces found")
                    .font(.caption)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    .italic()
            }
        }
        .padding()
        .background(ThemeColors.shared(for: colorScheme).primaryText.opacity(0.05))
        .cornerRadius(10)
    }
    
    private func scanForOrphanedWorkspaces() {
        isScanning = true
        orphanedWorkspaces = []
        
        Task {
            let found = await findOrphanedWorkspaces()
            
            await MainActor.run {
                self.orphanedWorkspaces = found
                self.lastScanDate = Date()
                self.isScanning = false
            }
        }
    }
    
    private func findOrphanedWorkspaces() async -> [OrphanedWorkspace] {
        let configPath = ideName == "VS Code" ? 
            "~/Library/Application Support/Code" : 
            "~/Library/Application Support/Cursor"
        
        let expandedPath = NSString(string: configPath).expandingTildeInPath
        let workspaceStoragePath = "\(expandedPath)/User/workspaceStorage"
        
        let fileManager = FileManager.default
        var orphaned: [OrphanedWorkspace] = []
        
        guard let workspaceDirs = try? fileManager.contentsOfDirectory(atPath: workspaceStoragePath) else {
            return orphaned
        }
        
        for workspaceDir in workspaceDirs {
            let workspacePath = "\(workspaceStoragePath)/\(workspaceDir)"
            let workspaceJsonPath = "\(workspacePath)/workspace.json"
            
            if fileManager.fileExists(atPath: workspaceJsonPath) {
                if let folderPath = extractFolderPath(from: workspaceJsonPath),
                   !fileManager.fileExists(atPath: folderPath) {
                    
                    let size = calculateDirectorySize(at: workspacePath)
                    
                    orphaned.append(OrphanedWorkspace(
                        name: workspaceDir,
                        path: workspacePath,
                        folderPath: folderPath,
                        size: size
                    ))
                }
            }
        }
        
        return orphaned
    }
    
    private func extractFolderPath(from workspaceJsonPath: String) -> String? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: workspaceJsonPath)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let folder = json["folder"] as? String else {
            return nil
        }
        
        // Remove file:// prefix and decode URL encoding
        var cleanPath = folder.replacingOccurrences(of: "file://", with: "")
        cleanPath = cleanPath.removingPercentEncoding ?? cleanPath
        cleanPath = cleanPath.replacingOccurrences(of: "+", with: " ")
        
        return cleanPath
    }
    
    private func calculateDirectorySize(at path: String) -> String {
        let url = URL(fileURLWithPath: path)
        
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return "0 B"
        }
        
        var totalSize: Int64 = 0
        
        for case let fileURL as URL in enumerator {
            guard let resourceValues = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]),
                  let fileSize = resourceValues.fileSize,
                  let isDirectory = resourceValues.isDirectory,
                  !isDirectory else {
                continue
            }
            
            totalSize += Int64(fileSize)
        }
        
        return ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)
    }
    
    private func cleanOrphanedWorkspace(_ workspace: OrphanedWorkspace) {
        let bundleName = "Development - Workspace (\(workspace.name))"
        let url = URL(fileURLWithPath: workspace.path)
        let result = FileManagerUndo.shared.deleteFiles(at: [url], bundleName: bundleName)
        if result {
            orphanedWorkspaces.removeAll { $0.id == workspace.id }
        }
    }

    private func cleanAllOrphanedWorkspaces() {
        let urls = orphanedWorkspaces.map { URL(fileURLWithPath: $0.path) }
        let bundleName = "Development - Workspaces (\(orphanedWorkspaces.count))"
        let result = FileManagerUndo.shared.deleteFiles(at: urls, bundleName: bundleName)
        if result {
            orphanedWorkspaces.removeAll()
        }
    }

    private func cancelWorkspaceCleanup() {
        orphanedWorkspaces = []
        lastScanDate = nil
        isScanning = false
    }
}

// MARK: - Pip Package Cleaner View

struct PipPackageCleanerView: View {
    @Environment(\.colorScheme) var colorScheme
    @State private var packages: [PipPackage] = []
    @State private var isScanning = false
    @State private var selectedPackages = Set<UUID>()
    @State private var lastScanDate: Date? = nil
    @State private var showAlert = false
    @State private var alertMessage = ""
    @State private var pythonPath: String = "/usr/bin/python3"
    @State private var sitePackages: [String] = []
    @State private var showFileImporter: Bool = false
    @State private var sortOption: PipSortOption = .name

    struct PipPackage: Identifiable {
        let id = UUID()
        let name: String
        let version: String
        var size: String?
        var sizeBytes: Int64?
    }

    enum PipSortOption: String, CaseIterable {
        case name = "Name"
        case size = "Size"

        var systemImage: String {
            switch self {
            case .name: return "list.bullet"
            case .size: return "arrow.up.arrow.down"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "shippingbox")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pip Packages")
                        .font(.headline)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)

                    HStack(spacing: 6) {
                        Text("Python:")
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)

                        Text(pythonPath)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Button {
                            showFileImporter = true
                        } label: {
                            Text("Change")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                        .controlSize(.small)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 8)
                        .controlGroup(Capsule(style: .continuous), level: .secondary)
                    }
                }

                Spacer()

                Button(action: {
                    Task {
                        await scanForInstalledPackages()
                    }
                }) {
                    HStack(spacing: 6) {
                        if isScanning {
                            ProgressView()
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(isScanning ? "Scanning..." : "Scan Packages")
                    }
                }
                .disabled(isScanning)
                .controlSize(.small)
                .buttonStyle(.plain)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                .padding(.vertical, 8)
                .padding(.horizontal, 14)
                .controlGroup(Capsule(style: .continuous), level: .primary)
            }

            if !packages.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(packages.count) package\(packages.count == 1 ? "" : "s") installed")
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)

                        Spacer()

                        Menu {
                            ForEach(PipSortOption.allCases, id: \.self) { option in
                                Button {
                                    sortOption = option
                                } label: {
                                    Label(LocalizedStringKey(option.rawValue), systemImage: option.systemImage)
                                }
                            }
                        } label: {
                            Label(LocalizedStringKey(sortOption.rawValue), systemImage: sortOption.systemImage)
                                .font(.caption)
                        }
                        .labelStyle(.titleAndIcon)
                        .buttonStyle(.plain)
                        .help("Sort by \(sortOption.rawValue)")

                        if !selectedPackages.isEmpty {
                            Button {
                                Task {
                                    await uninstallSelectedPackages()
                                }
                            } label: {
                                Label("Uninstall Selected (\(selectedPackages.count))", systemImage: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(ControlGroupButtonStyle(
                                foregroundColor: .red,
                                shape: Capsule(style: .continuous),
                                level: .secondary,
                                skipControlGroup: true
                            ))
                        }
                    }

                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(sortedPackages()) { package in
                                HStack(spacing: 12) {
                                    Toggle(package.name, isOn: Binding(
                                        get: { selectedPackages.contains(package.id) },
                                        set: { checked in
                                            if checked { selectedPackages.insert(package.id) }
                                            else { selectedPackages.remove(package.id) }
                                        }
                                    ))
                                    .toggleStyle(.checkbox)
                                    .labelsHidden()

                                    HStack(spacing: 6) {
                                        Text(verbatim: package.name)
                                            .font(.system(.body, design: .monospaced))
                                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                                        Text(verbatim: "v\(package.version)")
                                            .font(.caption)
                                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                                    }

                                    Spacer()

                                    if let size = package.size {
                                        Text(size)
                                            .font(.caption)
                                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                                    } else {
                                        Text("Calculating...")
                                            .font(.caption)
                                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                                    }

                                    Button {
                                        Task {
                                            await uninstallPackage(package)
                                        }
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundStyle(.red)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Uninstall \(package.name)")
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(Color.primary.opacity(0.05))
                                )
                                .task(id: package.id) {
                                    // Calculate size lazily when row appears
                                    if package.size == nil {
                                        let packageId = package.id  // Capture ID before async
                                        let packageName = package.name  // Capture name before async

                                        let (sizeBytes, sizeFormatted) = await calculatePackageSize(packageName: packageName)

                                        await MainActor.run {
                                            if let index = packages.firstIndex(where: { $0.id == packageId }) {
                                                packages[index].size = sizeFormatted
                                                packages[index].sizeBytes = sizeBytes
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)

                    HStack {
                        Spacer()

                        Button("Uninstall All") {
                            Task {
                                await uninstallAllPackages()
                            }
                        }
                        .disabled(isScanning || packages.isEmpty)
                        .controlSize(.small)
                        .buttonStyle(.plain)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).accent)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 14)
                        .controlGroup(Capsule(style: .continuous), level: .primary)

                        Button("Cancel") {
                            cancelPackageScan()
                        }
                        .disabled(isScanning)
                        .controlSize(.small)
                        .buttonStyle(.plain)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 14)
                        .controlGroup(Capsule(style: .continuous), level: .primary)
                    }
                }
                .frame(minHeight: 250, maxHeight: 300)
            } else if lastScanDate != nil {
                Text("No packages found")
                    .font(.caption)
                    .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                    .italic()
            }
        }
        .padding()
        .background(ThemeColors.shared(for: colorScheme).primaryText.opacity(0.05))
        .cornerRadius(10)
        .alert("Error", isPresented: $showAlert) {
            Button("Okay", role: .cancel) { }
        } message: {
            Text(alertMessage)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.executable, .unixExecutable],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    pythonPath = url.path
                }
            case .failure(let error):
                alertMessage = "Failed to select Python: \(error.localizedDescription)"
                showAlert = true
            }
        }
        .task {
            // Detect active Python and site-packages on view appear
            let detectedPath = await detectActivePython()
            pythonPath = detectedPath
            let detectedPackages = await detectSitePackages(pythonPath: pythonPath)
            sitePackages = detectedPackages
        }
        .onChange(of: pythonPath) { newPath in
            // When Python path changes, detect new site-packages
            Task {
                let detectedPackages = await detectSitePackages(pythonPath: newPath)
                sitePackages = detectedPackages
            }
        }
        .onChange(of: sortOption) { _ in
            // When sort option changes, calculate sizes for packages that haven't been calculated yet
            if sortOption == .size {
                Task {
                    // Trigger size calculation for all packages without sizes
                    for package in packages where package.size == nil {
                        let (sizeBytes, sizeFormatted) = await calculatePackageSize(packageName: package.name)

                        await MainActor.run {
                            if let index = packages.firstIndex(where: { $0.id == package.id }) {
                                packages[index].size = sizeFormatted
                                packages[index].sizeBytes = sizeBytes
                            }
                        }
                    }

                    // Sort after all sizes are calculated
                    await MainActor.run {
                        packages.sort { ($0.sizeBytes ?? 0) > ($1.sizeBytes ?? 0) }
                    }
                }
            } else {
                // Sort by name immediately
                packages.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            }
        }
    }

    // MARK: - Scan for Installed Packages

    private func scanForInstalledPackages() async {
        isScanning = true
        selectedPackages.removeAll()

        let packagesFound = await findInstalledPackages()
        await MainActor.run {
            // Sort packages based on selected sort option
            switch sortOption {
            case .name:
                self.packages = packagesFound.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            case .size:
                self.packages = packagesFound.sorted { ($0.sizeBytes ?? 0) > ($1.sizeBytes ?? 0) } // Largest first
            }
            self.lastScanDate = Date()
        }

        isScanning = false
    }

    private func sortedPackages() -> [PipPackage] {
        switch sortOption {
        case .name:
            return packages.sorted { $0.name.lowercased() < $1.name.lowercased() }
        case .size:
            return packages.sorted { ($0.sizeBytes ?? 0) > ($1.sizeBytes ?? 0) }
        }
    }

    private func findInstalledPackages() async -> [PipPackage] {
        var foundPackages: [PipPackage] = []

        do {
            // Run pip list --format=json
            let listOutput = try await runPipCommand(["list", "--format=json"])

            // Parse JSON
            guard let data = listOutput.data(using: .utf8) else { return [] }

            struct PipListItem: Codable {
                let name: String
                let version: String
            }

            let decoder = JSONDecoder()
            let items = try decoder.decode([PipListItem].self, from: data)

            // Create packages immediately without size (will be calculated lazily on row appear)
            for item in items {
                foundPackages.append(PipPackage(
                    name: item.name,
                    version: item.version,
                    size: nil,
                    sizeBytes: nil
                ))
            }

        } catch {
            // Silent error handling - return empty array
        }

        return foundPackages
    }

    private func calculatePackageSize(packageName: String) async -> (Int64, String) {
        do {
            // Use pip show (without -f) to get package location
            let showOutput = try await runPipCommand(["show", packageName])

            // Check if package not found
            if showOutput.contains("WARNING: Package(s) not found") {
                return (0, "0 KB")
            }

            // Parse Location line
            var location = ""

            for line in showOutput.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)

                if trimmed.starts(with: "Location:") {
                    location = trimmed.replacingOccurrences(of: "Location:", with: "")
                        .trimmingCharacters(in: .whitespaces)
                    break
                }
            }

            guard !location.isEmpty else {
                return (0, "0 KB")
            }

            // Find package directories using FileManager
            let fileManager = FileManager.default
            guard fileManager.fileExists(atPath: location) else {
                return (0, "0 KB")
            }

            let normalizedName = packageName.replacingOccurrences(of: "-", with: "_").lowercased()
            var packagePaths: [String] = []

            do {
                let contents = try fileManager.contentsOfDirectory(atPath: location)

                for item in contents {
                    let itemLower = item.lowercased()

                    // Match package directory and dist-info directory
                    if itemLower == normalizedName ||
                       itemLower.starts(with: normalizedName + "-") ||
                       itemLower.starts(with: packageName.lowercased() + "-") {

                        let itemPath = (location as NSString).appendingPathComponent(item)
                        packagePaths.append(itemPath)
                    }
                }
            } catch {
                return (0, "0 KB")
            }

            guard !packagePaths.isEmpty else {
                return (0, "0 KB")
            }

            // Calculate total size using totalSizeOnDisk function
            var totalSizeBytes: Int64 = 0
            for path in packagePaths {
                let url = URL(fileURLWithPath: path)
                totalSizeBytes += totalSizeOnDisk(for: url)
            }

            let formatted = ByteCountFormatter.string(fromByteCount: totalSizeBytes, countStyle: .file)
            return (totalSizeBytes, formatted)

        } catch {
            return (0, "0 KB")
        }
    }

    // MARK: - Uninstall Methods

    private func uninstallPackage(_ package: PipPackage) async {
        do {
            _ = try await runPipCommand(["uninstall", "-y", package.name])

            await MainActor.run {
                packages.removeAll { $0.id == package.id }
                selectedPackages.remove(package.id)
            }
        } catch {
            await MainActor.run {
                alertMessage = "Failed to uninstall \(package.name): \(error.localizedDescription)"
                showAlert = true
            }
        }
    }

    private func uninstallSelectedPackages() async {
        let packagesToUninstall = packages.filter { selectedPackages.contains($0.id) }

        for package in packagesToUninstall {
            await uninstallPackage(package)
        }
    }

    private func uninstallAllPackages() async {
        for package in packages {
            await uninstallPackage(package)
        }
    }

    private func cancelPackageScan() {
        packages = []
        selectedPackages = []
        lastScanDate = nil
        isScanning = false
    }

    // MARK: - Helper Methods

    private func runPipCommand(_ arguments: [String], attempt: Int = 1) async throws -> String {
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [pythonPath] in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: pythonPath)

                // Add --disable-pip-version-check flag for faster execution
                var pipArgs = ["-m", "pip"]
                pipArgs.append(contentsOf: arguments)
                if !arguments.contains("--disable-pip-version-check") {
                    pipArgs.append("--disable-pip-version-check")
                }
                process.arguments = pipArgs

                // Set environment, prioritizing the selected Python's directory
                var env = ProcessInfo.processInfo.userEnvironment

                // Extract the directory containing the Python executable
                let pythonDir = (pythonPath as NSString).deletingLastPathComponent

                // Prepend Python's directory to PATH to ensure we use the correct pip
                let oldPath = env["PATH"] ?? ""
                if !oldPath.isEmpty {
                    env["PATH"] = "\(pythonDir):\(oldPath)"
                } else {
                    env["PATH"] = pythonDir
                }

                process.environment = env

                // Close stdin to prevent any waiting
                process.standardInput = nil

                let pipe = Pipe()
                let errorPipe = Pipe()
                process.standardOutput = pipe
                process.standardError = errorPipe

                do {
                    try process.run()

                    // Read output asynchronously to prevent pipe buffer deadlock
                    // (packages with large file lists like botocore, numpy, pip can exceed pipe buffer)
                    var outputData = Data()
                    var errorData = Data()

                    let outputHandle = pipe.fileHandleForReading
                    let errorHandle = errorPipe.fileHandleForReading

                    // Set up non-blocking read handlers
                    outputHandle.readabilityHandler = { handle in
                        outputData.append(handle.availableData)
                    }
                    errorHandle.readabilityHandler = { handle in
                        errorData.append(handle.availableData)
                    }

                    // Implement timeout (5 seconds) to prevent infinite hanging
                    let timeoutTask = DispatchWorkItem {
                        if process.isRunning {
                            process.terminate()
                        }
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + 5.0, execute: timeoutTask)

                    process.waitUntilExit()
                    timeoutTask.cancel() // Cancel timeout if process finished normally

                    // Clean up handlers and read any remaining data
                    outputHandle.readabilityHandler = nil
                    errorHandle.readabilityHandler = nil
                    outputData.append(outputHandle.readDataToEndOfFile())
                    errorData.append(errorHandle.readDataToEndOfFile())

                    if process.terminationStatus == 0 {
                        let output = String(data: outputData, encoding: .utf8) ?? ""
                        continuation.resume(returning: output)
                    } else if process.terminationStatus == 15 && attempt < 2 { // SIGTERM from timeout
                        // Retry once if timed out
                        Task {
                            do {
                                let result = try await self.runPipCommand(arguments, attempt: attempt + 1)
                                continuation.resume(returning: result)
                            } catch {
                                continuation.resume(throwing: error)
                            }
                        }
                    } else {
                        let errorOutput = String(data: errorData, encoding: .utf8) ?? "Unknown error"
                        continuation.resume(throwing: NSError(domain: "PipError", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: errorOutput]))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Python Detection

    private func detectActivePython() async -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        process.arguments = ["python3"]

        // Use user's environment to respect their PATH (e.g., Homebrew Python)
        process.environment = ProcessInfo.processInfo.userEnvironment

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()

            if process.terminationStatus == 0 {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !output.isEmpty {
                    return output
                }
            }
        } catch {
            // Fallback to system Python on error
        }

        return "/usr/bin/python3" // Fallback
    }

    private func detectSitePackages(pythonPath: String) async -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: pythonPath)
        process.arguments = ["-c", "import site; print('\\n'.join(site.getsitepackages()))"]

        // Set environment, prioritizing the selected Python's directory
        var env = ProcessInfo.processInfo.userEnvironment
        let pythonDir = (pythonPath as NSString).deletingLastPathComponent
        if let currentPath = env["PATH"] {
            env["PATH"] = "\(pythonDir):\(currentPath)"
        } else {
            env["PATH"] = pythonDir
        }
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()

            if process.terminationStatus == 0 {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8) ?? ""
                let paths = output.components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                return paths
            }
        } catch {
            // Silent error handling - return empty array
        }

        return []
    }
}

struct PathLibrary {
    static func getPaths() -> [PathEnv] {
        return [
            PathEnv(name: "Android Studio", paths: [
                "~/.android/",
                "~/Library/Application Support/Google/AndroidStudio*/",
                "~/Library/Logs/AndroidStudio/",
                "~/Library/Caches/Google/AndroidStudio*/"
            ]),
            PathEnv(name: "Cargo", paths: [
                "~/.cargo/",
                "~/.cargo/git/",
                "~/.cargo/registry/"
            ]),
            PathEnv(name: "Carthage", paths: [
                "~/Carthage/",
                "~/Library/Caches/org.carthage.CarthageKit/"
            ]),
            PathEnv(name: "CocoaPods", paths: [
                "~/Library/Caches/CocoaPods/",
                "~/.cocoapods/repos/"
            ]),
            PathEnv(name: "Composer", paths: [
                "~/.composer/cache/"
            ]),
            PathEnv(name: "Conda", paths: [
                "~/.conda/",
                "~/anaconda3/",
                "~/miniconda3/"
            ]),
            PathEnv(name: "Cursor", paths: [
                "~/Library/Application Support/Cursor/",
                "~/Library/Application Support/Cursor/Cache",
                "~/Library/Application Support/Cursor/GPUCache",
                "~/Library/Application Support/Cursor/CachedConfigurations",
                "~/Library/Application Support/Cursor/CachedData",
                "~/Library/Application Support/Cursor/CachedExtensionVSIXs",
                "~/Library/Application Support/Cursor/CachedExtensions",
                "~/Library/Application Support/Cursor/CachedProfilesData",
                "~/Library/Application Support/Cursor/Code Cache",
                "~/Library/Application Support/Cursor/User",
                "~/.cursor/",
                "~/.cursor/extensions/"
            ]),
            PathEnv(name: "Deno", paths: [
                "~/Library/Caches/deno"
            ]),
            PathEnv(name: "Go Modules", paths: [
                "~/go/bin/",
                "~/go/pkg/mod/"
            ]),
            PathEnv(name: "Gradle", paths: [
                "~/.gradle/caches/",
                "~/.gradle/wrapper/"
            ]),
            PathEnv(name: "Haskell Stack", paths: [
                "~/.stack/",
                "~/.stack/global-project/",
                "~/.stack/snapshots/"
            ]),
            PathEnv(name: "IntelliJ IDEA", paths: [
                "~/Library/Application Support/JetBrains/",
                "~/Library/Caches/JetBrains/",
                "~/Library/Logs/JetBrains/"
            ]),
            PathEnv(name: "Maven", paths: [
                "~/.m2/"
            ]),
            PathEnv(name: "Nix", paths: [
                "/nix/store/",
                "~/.cache/nix/"
            ]),
            PathEnv(name: "Npm", paths: [
                "/usr/local/lib/node_modules/",
                "~/.nvm/versions/node/*/",
                "~/.npm/",
                "~/.nvm/",
                "~/Library/pnpm/store",
                "~/.bun/install/cache"
            ]),
            PathEnv(name: "Pip", paths: [
                "~/Library/Caches/pip/"
            ]),
            PathEnv(name: "Poetry", paths: [
                "~/Library/Caches/pypoetry/",
                "~/Library/Application Support/pypoetry/"
            ]),
            PathEnv(name: "Pub", paths: [
                "~/.pub-cache/",
                "~/Library/Caches/flutter_engine/"
            ]),
            PathEnv(name: "Pyenv", paths: [
                "~/.pyenv/",
                "~/.pyenv/cache/"
            ]),
            PathEnv(name: "Ruby Gems", paths: [
                "~/.gem/",
                "~/.gem/ruby/*/"
            ]),
            PathEnv(name: "Swift", paths: [
                "~/.swiftpm/"
            ]),
            PathEnv(name: "Uv", paths: [
                "~/.cache/uv/",
                "~/.config/uv/",
                "~/.local/share/uv/"
            ]),
            PathEnv(name: "VS Code", paths: [
                "~/Library/Application Support/Code/",
                "~/Library/Application Support/Code/Cache",
                "~/Library/Application Support/Code/GPUCache",
                "~/Library/Application Support/Code/CachedConfigurations",
                "~/Library/Application Support/Code/CachedData",
                "~/Library/Application Support/Code/CachedExtensionVSIXs",
                "~/Library/Application Support/Code/CachedExtensions",
                "~/Library/Application Support/Code/CachedProfilesData",
                "~/Library/Application Support/Code/Code Cache",
                "~/Library/Application Support/Code/User",
                "~/.vscode/",
                "~/.vscode/extensions/",
                "~/.vscode/cli/"
            ]),
            PathEnv(name: "Xcode", paths: [
                "~/Library/Caches/com.apple.dt.xcodebuild/",
                "~/Library/Caches/com.apple.dt.Xcode.sourcecontrol.Git/",
                "~/Library/Developer/CoreSimulator/Devices/",
                "~/Library/Developer/DeveloperDiskImages/",
                "~/Library/Developer/Xcode/Archives/",
                "~/Library/Developer/Xcode/DerivedData/",
                "~/Library/Developer/Xcode/DocumentationCache/",
                "~/Library/Developer/Xcode/iOS DeviceSupport/",
                "~/Library/Developer/Xcode/tvOS DeviceSupport/",
                "~/Library/Developer/Xcode/watchOS DeviceSupport/",
                "~/Library/Developer/Xcode/macOS DeviceSupport/",
                "~/Library/Developer/Xcode/UserData/"
            ]),
            PathEnv(name: "Yarn", paths: [
                "~/.cache/yarn/",
                "~/.yarn-cache/",
                "~/.yarn/global/"
            ]),
            PathEnv(name: "Zed", paths: [
                "~/.config/zed/",
                "~/Library/Caches/Zed/",
                "~/Library/Application Support/Zed/",
                "~/Library/Application Support/Zed/node/cache/"
            ])
        ]
            .map { PathEnv(name: $0.name, paths: $0.paths.sorted()) } // Sort paths within each environment
            .sorted { $0.name < $1.name } // Sort environments by name
    }
}
