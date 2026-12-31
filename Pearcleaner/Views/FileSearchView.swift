// Modified for the personal Pear Review build on 2026-12-31.
//
//  FileSearchView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 09/29/25.
//

import SwiftUI
import AlinFoundation

struct FileSearchView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.controlActiveState) private var activeState
    @State private var results: [FileSearchResult] = []
    @State private var selectedResults: Set<FileSearchResult.ID> = []
    @State private var selectedVolume: String = "/"
    @State private var selectedVolumeName: String = "Startup Disk"
    @State private var activeFilters: [FilterType] = []
    @State private var nameQuery = ""
    @State private var nameFocusRequest = 0
    @State private var isSearching: Bool = false
    @State private var includeSubfolders: Bool = true
    @State private var includeHiddenFiles: Bool = false
    @State private var caseSensitive: Bool = false
    @State private var excludeSystemFolders: Bool = true
    @State private var searchType: SearchType = .filesAndFolders
    @State private var currentSearcher: FileSearchEngine?
    @State private var sortOrder: [KeyPathComparator<FileSearchResult>] = [.init(\.name, order: .forward)]
    @ObservedObject private var history = UndoHistoryManager.shared
    @State private var searchID = UUID()
    @State private var stopped = false
    @State private var renaming = false
    @State private var problems: [FileScanIssue] = []
    private var busy: Bool { renaming || appState.isMovingToTrash || history.isRestoring }
    @State private var showNameFilterDialog: Bool = false
    @State private var showExtensionFilterDialog: Bool = false
    @State private var showSizeFilterDialog: Bool = false
    @State private var showDateFilterDialog: Bool = false
    @State private var showTagsFilterDialog: Bool = false
    @State private var showCommentFilterDialog: Bool = false
    @State private var searchStartTime: Date?
    @State private var searchElapsedTime: TimeInterval = 0
    @State private var hasSearched: Bool = false
    @State private var filterText: String = ""
    @StateObject private var quickFilter = FileSearchFilter()
    @StateObject private var ordering = FileSearchOrdering()
    private var updatingResults: Bool { quickFilter.pending || ordering.pending }
    @State private var editingItemId: UUID?
    @State private var editingText: String = ""
    @FocusState private var isEditingFocused: Bool
    @FocusState private var resultsFocused: Bool
    @AppStorage("settings.general.confirmAlert") private var confirmAlert = false
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false
    @AppStorage("settings.interface.animationEnabled") private var animationEnabled: Bool = true

    private var selection: FileSearchSelection {
        FileSearchSelection(results: quickFilter.visible(in: results), selected: selectedResults)
    }

    var body: some View {
        let review = selection
        VStack(alignment: .leading, spacing: 0) {

            // Filter controls
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    NativeSearchField(text: $nameQuery, placeholder: NameFilterType.contains.displayName,
                                      identifier: "file-name-search", request: nameFocusRequest) {
                        guard !busy, !isSearching, !nameQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        startSearch()
                    }
                    .frame(minWidth: 180, idealWidth: 280, maxWidth: 360)
                    Spacer(minLength: 0)
                    searchScope
                }
                searchOptions

                // Active filters
                if !activeFilters.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(activeFilters) { filter in
                                FilterChip(filter: filter, onUpdate: { updatedFilter in
                                    guard let index = activeFilters.firstIndex(of: filter), !activeFilters.contains(updatedFilter)
                                    else { return }
                                    activeFilters[index] = updatedFilter
                                }, onRemove: {
                                    removeFilter(filter)
                                })
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .disabled(busy)
            .onChange(of: nameQuery) { _ in invalidateSearch() }
            .onChange(of: selectedVolume) { _ in invalidateSearch() }
            .onChange(of: activeFilters) { _ in invalidateSearch() }
            .onChange(of: searchType) { _ in invalidateSearch() }
            .onChange(of: includeSubfolders) { _ in invalidateSearch() }
            .onChange(of: includeHiddenFiles) { _ in invalidateSearch() }
            .onChange(of: caseSensitive) { _ in invalidateSearch() }
            .onChange(of: excludeSystemFolders) { _ in invalidateSearch() }

            // Stats header
            if !problems.isEmpty {
                if problems.count == 1, let problem = problems.first, problem.path == String(localized: "Filters") {
                    Label(problem.reason, systemImage: "exclamationmark.triangle")
                        .padding(.horizontal, 20)
                } else {
                    FileScanWarning(problems: problems, message: "Search incomplete").padding(.horizontal, 20)
                }
            }
            if hasSearched || isSearching {
                HStack(spacing: 12) {
                    resultCount(review)
                    Spacer(minLength: 0)
                    ViewThatFits(in: .horizontal) {
                        resultActions(review).labelStyle(.titleAndIcon)
                        resultActions(review).labelStyle(.iconOnly)
                    }
                    Spacer(minLength: 0)
                    elapsedTime
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }

            // Results table
            if !updatingResults && review.hiddenCount > 0 {
                HStack {
                    Label("\(review.hiddenCount) selected outside search", systemImage: "eye.slash")
                    Button("Clear Search") { filterText = "" }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }
            if review.rows.isEmpty && !isSearching && !updatingResults {
                VStack(spacing: 10) {
                    if !results.isEmpty {
                        Text("No matching files")
                        if review.hiddenCount == 0 { Button("Clear Search") { filterText = "" } }
                    } else if hasSearched && problems.isEmpty && !stopped {
                        Text("No results")
                    } else if stopped || (!hasSearched && (!activeFilters.isEmpty || !nameQuery.isEmpty)) {
                        Button("Search") { startSearch() }
                            .disabled(busy)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                resultsTable(review)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            // Bottom status bar - always visible when there are results
            if !results.isEmpty || isSearching {
                HStack(spacing: 12) {
                    Button { selectedResults = review.toggled } label: {
                        if filterText.isEmpty {
                            Text(review.all ? "Deselect All" : "Select All")
                        } else {
                            Text(review.all ? "Deselect Results" : "Select Results")
                        }
                    }
                    .disabled(!review.hasEditable || busy || updatingResults)
                    .buttonStyle(.borderless)
                    .padding(.leading, 4)

                    // Path when single item selected
                    if selectedResults.count == 1,
                       let selectedId = selectedResults.first,
                       let selectedResult = review.rows.first(where: { $0.id == selectedId }) {
                        Divider()
                            .frame(height: 12)
                        PathStatusBar(url: selectedResult.url)
                    } else {
                        Spacer()
                    }

                    // Filter field and searching indicator on the right
                    HStack(spacing: 8) {

                        if isSearching {
                            ProgressView()
                                .controlSize(.small)
                        }
                        
                        UtilitySearchBar(text: $filterText, placeholder: String(localized: "Filter files..."), submit: {
                            guard !updatingResults, !busy, let first = review.rows.first else { return }
                            if selectedResults.isEmpty { selectedResults = [first.id] }
                            resultsFocused = true
                        })
                        .frame(minWidth: 130, idealWidth: 200, maxWidth: 240)
                        .disabled(busy)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(ThemeColors.shared(for: colorScheme).primaryBG)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .focusUtilitySearch)) { _ in
            guard activeState == .key, !busy, results.isEmpty, !isSearching else { return }
            nameFocusRequest &+= 1
        }
        // While the walk streams rows the final order is not known. Apply
        // the latest headings once the walk ends, including a manual stop.
        .onChange(of: sortOrder) { _ in
            if !isSearching { sortResults() }
        }
        .onChange(of: filterText) { term in
            editingItemId = nil
            quickFilter.update(term, in: results)
        }
        .onDisappear { clearResults() }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("FileSearchViewShouldUndo"))) { _ in
            if hasSearched { startSearch() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("FileSearchViewShouldRefresh"))) { _ in
            // Re-run search with current parameters if a search has been performed
            if hasSearched {
                startSearch()
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Button("Name") {
                        showNameFilterDialog = true
                    }
                    Button("Extension") {
                        showExtensionFilterDialog = true
                    }
                    Button("Size") {
                        showSizeFilterDialog = true
                    }
                    Button("Date") {
                        showDateFilterDialog = true
                    }
                    Button("Tags") {
                        showTagsFilterDialog = true
                    }
                    Button("Comment") {
                        showCommentFilterDialog = true
                    }
                    Menu("Kind") {
                        ForEach(KindFilterType.allCases, id: \.self) { kind in
                            Button(kind.displayName) {
                                addFilter(.kind(kind))
                            }
                        }
                    }
                } label: {
                    Label("Add Filter", systemImage: "line.3.horizontal.decrease.circle")
                }
                .labelStyle(.titleAndIcon)
                .menuIndicator(.hidden)
                .disabled(busy)

                Button {
                    clearResults()
                    nameQuery = ""
                    activeFilters.removeAll()
                } label: {
                    Label("Clear Filters", systemImage: "xmark.circle")
                }
                .disabled(busy || (!hasSearched && activeFilters.isEmpty && nameQuery.isEmpty))

                if isSearching {
                    Button {
                        stopSearch()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                } else {
                    Button {
                        startSearch()
                    } label: {
                        Label("Search", systemImage: "magnifyingglass")
                    }
                    .disabled(busy)
                }
            }
            WindowPanels()
        }
        .sheet(isPresented: $showNameFilterDialog) {
            NameFilterDialog { type, value in
                addFilter(.name(type, value))
                showNameFilterDialog = false
            } onCancel: {
                showNameFilterDialog = false
            }
        }
        .sheet(isPresented: $showExtensionFilterDialog) {
            ExtensionFilterDialog { type, value in
                addFilter(.fileExtension(type, value))
                showExtensionFilterDialog = false
            } onCancel: {
                showExtensionFilterDialog = false
            }
        }
        .sheet(isPresented: $showSizeFilterDialog) {
            SizeFilterDialog { type, value, max in
                addFilter(.size(type, value, max))
                showSizeFilterDialog = false
            } onCancel: {
                showSizeFilterDialog = false
            }
        }
        .sheet(isPresented: $showDateFilterDialog) {
            DateFilterDialog { type, value, end in
                addFilter(.date(type, value, end))
                showDateFilterDialog = false
            } onCancel: {
                showDateFilterDialog = false
            }
        }
        .sheet(isPresented: $showTagsFilterDialog) {
            TagsFilterDialog { type, value in
                addFilter(.tags(type, value))
                showTagsFilterDialog = false
            } onCancel: {
                showTagsFilterDialog = false
            }
        }
        .sheet(isPresented: $showCommentFilterDialog) {
            CommentFilterDialog { type, value in
                addFilter(.comment(type, value))
                showCommentFilterDialog = false
            } onCancel: {
                showCommentFilterDialog = false
            }
        }
    }

    private var searchScope: some View {
        HStack(spacing: 12) {
            Menu {
                Button("Startup Disk") {
                    selectedVolume = "/"
                    selectedVolumeName = "Startup Disk"
                }
                let otherVolumes = appState.volumeInfos.filter { $0.path != "/" }
                if !otherVolumes.isEmpty {
                    Divider()
                    ForEach(otherVolumes) { volume in
                        Button(volume.name) {
                            selectedVolume = volume.path
                            selectedVolumeName = volume.name
                        }
                    }
                }
                Divider()
                Button("Choose Folder...") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.allowsMultipleSelection = false
                    panel.prompt = String(localized: "Choose")
                    if panel.runModal() == .OK, let url = panel.url {
                        selectedVolume = url.path
                        selectedVolumeName = url.lastPathComponent
                    }
                }
            } label: {
                Label(selectedVolume == "/" ? String(localized: "Startup Disk") : selectedVolumeName,
                      systemImage: selectedVolume == "/" ? "internaldrive" : "folder")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: 220)
            .help(Text(verbatim: selectedVolume))
            .accessibilityLabel("Location")
            .accessibilityValue(Text(verbatim: selectedVolume))

            Picker("Type", selection: $searchType) {
                ForEach(SearchType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
    }

    private var searchOptions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                folderOptions
                matchOptions
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) { folderOptions }
                HStack(spacing: 16) { matchOptions }
            }
        }
        .toggleStyle(.checkbox)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var folderOptions: some View {
        Toggle("Include subfolders", isOn: $includeSubfolders)
        Toggle("Exclude system folders", isOn: $excludeSystemFolders)
    }

    @ViewBuilder private var matchOptions: some View {
        Toggle("Include hidden files", isOn: $includeHiddenFiles)
        Toggle("Case sensitive", isOn: $caseSensitive)
    }

    private func resultCount(_ review: FileSearchSelection) -> some View {
        Group {
            if updatingResults {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(ordering.pending ? Text("Sorting results") : Text("Filter"))
            } else if stopped {
                Text("Search stopped")
            } else if review.rows.count != results.count {
                Text("\(review.rows.count) of \(results.count) results")
            } else if results.count == 1 {
                Text("1 result")
            } else {
                Text("\(results.count) results")
            }
        }
        .monospacedDigit()
        .foregroundStyle(ThemeColors.metadataLabel)
    }

    @ViewBuilder private var elapsedTime: some View {
        if let start = searchStartTime {
            if isSearching {
                TimelineView(.periodic(from: start, by: 1)) { tick in
                    Text("Elapsed Time: \(formatElapsedTime(tick.date.timeIntervalSince(start)))")
                        .monospacedDigit()
                }
            } else {
                Text("Elapsed Time: \(formatElapsedTime(searchElapsedTime))").monospacedDigit()
            }
        }
    }

    private func resultActions(_ review: FileSearchSelection) -> some View {
        HStack(spacing: 8) {
            Button {
                if let id = selectedResults.first, let row = review.rows.first(where: { $0.id == id }) {
                    NSWorkspace.shared.open(row.url)
                }
            } label: {
                Label("Open", systemImage: "arrow.up.forward.app")
            }
            .help("Open")
            .disabled(selectedResults.count != 1 || review.hiddenCount != 0)

            Button {
                if let id = selectedResults.first, let row = review.rows.first(where: { $0.id == id }) {
                    startRename(row)
                }
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            .help("Rename")
            .disabled(selectedResults.count != 1 || !review.mayEdit || isSearching)

            Button(role: .destructive, action: deleteSelectedItems) {
                Label("Move to Trash", systemImage: "trash")
            }
            .help("Move to Trash")
            .disabled(!review.mayEdit || isSearching)
        }
        .buttonStyle(.bordered)
        .disabled(updatingResults || busy || editingItemId != nil)
    }

    private func resultsTable(_ review: FileSearchSelection) -> some View {
        Table(review.rows, selection: $selectedResults, sortOrder: $sortOrder) {
            TableColumn("") { row in
                Toggle(row.name, isOn: Binding(
                    get: { selectedResults.contains(row.id) },
                    set: { checked in
                        if !checked { selectedResults.remove(row.id) }
                        else if row.isEditable { selectedResults.insert(row.id) }
                    }
                ))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!row.isEditable && !selectedResults.contains(row.id))
                .help(row.identity?.locked == true ? AppFileMatch.locked.explanation : row.name)
            }
            .width(32)

            TableColumn("Name", value: \.name) { row in
                HStack(spacing: 8) {
                    FileSearchIcon(url: row.url).id(row.url).accessibilityHidden(true)
                    if editingItemId == row.id {
                        TextField("Name", text: $editingText)
                            .textFieldStyle(.roundedBorder)
                            .focused($isEditingFocused)
                            .onAppear { isEditingFocused = true }
                            .onSubmit {
                                if !editingText.isEmpty && editingText != row.name {
                                    performRename(result: row, newName: editingText)
                                }
                                editingItemId = nil
                            }
                            .onExitCommand { editingItemId = nil }
                            .id(row.id)
                    } else {
                        Text(verbatim: row.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(Text(verbatim: row.url.path))
                    }
                }
            }
            .width(min: 180, ideal: 340)

            TableColumn("Type", value: \.type) { row in
                Text(row.isDirectory ? String(localized: "Folder")
                     : row.url.pathExtension.isEmpty ? String(localized: "File") : row.type)
                    .lineLimit(1)
            }
            .width(min: 70, ideal: 110, max: 240)

            TableColumn("Size", value: \.size) { row in
                SizeCell(result: row).id(row.id).monospacedDigit()
            }
            .width(min: 88, ideal: 108, max: 180)

            TableColumn("Modified", value: \.dateModified) { row in
                let modified = row.dateModified
                let fullDate = modified == .distantPast ? "—" : modified.formatted(date: .complete, time: .standard)
                Text(verbatim: modified == .distantPast ? "—" : modified.formatted(date: .numeric, time: .shortened))
                    .lineLimit(1)
                    .help(Text(verbatim: fullDate))
                    .accessibilityLabel(Text(verbatim: fullDate))
            }
            .width(min: 130, ideal: 165, max: 260)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .disabled(busy || quickFilter.pending)
        .focused($resultsFocused)
        .onDeleteCommand {
            guard editingItemId == nil, !selectedResults.isEmpty else { return }
            deleteSelectedItems()
        }
        .onChange(of: isEditingFocused) { focused in
            if !focused { editingItemId = nil }
        }
        .onChange(of: selectedResults) { ids in
            if let editingItemId, ids != [editingItemId] { self.editingItemId = nil }
        }
        .contextMenu(forSelectionType: FileSearchResult.ID.self) { items in
            if let firstID = items.first, let result = review.rows.first(where: { $0.id == firstID }) {
                Button("Rename") { startRename(result) }
                    .disabled(isSearching || busy || updatingResults || !result.isEditable || items.count != 1)
                Button("View in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([result.url])
                }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.url.path, forType: .string)
                }
                Divider()
                Button("Move to Trash", role: .destructive) {
                    moveToTrash([result.id])
                }
                .disabled(isSearching || busy || updatingResults || !result.isEditable || items.count != 1)
            }
        }
        .scrollIndicators(scrollIndicators ? .automatic : .never)
    }

    // MARK: - Helper Functions

    private func addFilter(_ filter: FilterType) {
        if !activeFilters.contains(filter) { activeFilters.append(filter) }
    }

    private func removeFilter(_ filter: FilterType) {
        activeFilters.removeAll { $0.id == filter.id }
    }

    private func startSearch() {
        guard !busy else { return }
        currentSearcher?.stop()
        GlobalConsoleManager.shared.appendOutput("Searching \(selectedVolumeName)…\n", source: CurrentPage.fileSearch.title)
        searchID = UUID()
        isSearching = true
        hasSearched = true
        stopped = false
        problems = []
        ordering.cancel()
        results = []
        selectedResults = []
        filterText = ""
        quickFilter.update("", in: [])
        editingItemId = nil
        searchStartTime = Date()
        searchElapsedTime = 0
        let engine = FileSearchEngine()
        currentSearcher = engine
        let filters = FilterType.includingName(nameQuery, in: activeFilters)
        engine.search(rootPaths: [selectedVolume], filters: filters,
                      includeSubfolders: includeSubfolders, includeHiddenFiles: includeHiddenFiles,
                      caseSensitive: caseSensitive, searchType: searchType,
                      excludeSystemFolders: excludeSystemFolders, onBatchFound: { batch in
            guard currentSearcher === engine else { return }
            results.append(contentsOf: batch)
            quickFilter.append(batch)
        }, completion: { issues in
            guard currentSearcher === engine else { return }
            problems = issues
            finishSearch()
            let status = issues.isEmpty ? "Search complete" : "Incomplete search"
            GlobalConsoleManager.shared.appendOutput("\(status). Results \(results.count).\n", source: CurrentPage.fileSearch.title)
        })
    }

    private func sortResults() {
        ordering.sort(results, using: sortOrder) { ordered in
            results = ordered
            // Read the latest text, including edits made while sorting.
            if !filterText.isEmpty { quickFilter.update(filterText, in: ordered) }
        }
    }

    private func finishSearch() {
        isSearching = false
        currentSearcher = nil
        if let start = searchStartTime { searchElapsedTime = Date().timeIntervalSince(start) }
        sortResults()
    }

    private func stopSearch() {
        guard isSearching else { return }
        currentSearcher?.stop()
        finishSearch()
        stopped = true
        GlobalConsoleManager.shared.appendOutput("Search stopped.\n", source: CurrentPage.fileSearch.title)
    }

    private func invalidateSearch() {
        if hasSearched { clearResults() }
    }

    private func clearResults() {
        currentSearcher?.stop()
        currentSearcher = nil
        searchID = UUID()
        isSearching = false
        hasSearched = false
        stopped = false
        ordering.cancel()
        results = []
        selectedResults = []
        problems = []
        filterText = ""
        quickFilter.update("", in: [])
        editingItemId = nil
        searchStartTime = nil
        searchElapsedTime = 0
    }

    private func startRename(_ result: FileSearchResult) {
        guard !busy, !isSearching, !updatingResults, selection.permits(result.id) else { return }
        selectedResults = [result.id]
        editingText = result.name
        editingItemId = result.id
    }

    private func performRename(result: FileSearchResult, newName: String) {
        guard !isSearching, !busy, !updatingResults, selectedResults == [result.id], editingItemId == result.id,
              selection.permits(result.id) else { return }
        let request = searchID
        renaming = true
        Task { @MainActor in
            defer { renaming = false }
            do {
                let updated = try await Task.detached(priority: .userInitiated) {
                    try result.renamed(to: newName)
                }.value
                guard searchID == request, let index = results.firstIndex(where: { $0.id == result.id }) else { return }
                results[index] = updated
                if result.isDirectory {
                    let prefix = result.url.path + "/"
                    results.removeAll { $0.url.path.hasPrefix(prefix) }
                    selectedResults.formIntersection(results.map(\.id))
                }
                sortResults()
            } catch {
                guard searchID == request else { return }
                showCustomAlert(title: String(localized: "Rename Failed"), message: error.localizedDescription, style: .critical)
            }
        }
    }

    private func deleteSelectedItems() {
        guard selection.mayEdit else { return }
        moveToTrash(selectedResults)
    }

    private func moveToTrash(_ ids: Set<UUID>) {
        guard !ids.isEmpty, !isSearching, !busy, !updatingResults, ids.isSubset(of: selection.editable) else { return }
        let request = searchID
        let rows = results.filter { ids.contains($0.id) }
        let paths = Set(ScanPath.uniqueRoots(rows.map(\.url)))
        let reviewed = Dictionary(rows.compactMap { item in
            item.identity.map { (item.url, $0) }
        }, uniquingKeysWith: { first, _ in first })
        let selected = selectedResults
        func valid() -> Bool {
            searchID == request && !isSearching && !updatingResults && selectedResults == selected && ids.isSubset(of: selection.editable)
        }
        let message = rows.contains(where: \.isDirectory)
            ? String(localized: "Selected folders include all their contents, even files outside the search results.")
            : String(localized: "Are you sure you want to remove these files?")
        showCustomAlert(enabled: confirmAlert || rows.contains(where: \.isDirectory),
                        title: String(localized: "Move to Trash"), message: message,
                        okText: String(localized: "Move to Trash"), style: .warning, onOk: {
            Task { @MainActor in
                guard valid(), !busy else { return }
                appState.isMovingToTrash = true
                defer { appState.isMovingToTrash = false }
                let moved = await FileManagerUndo.shared.moveReviewedFiles(
                    paths, reviewed: reviewed, appName: String(localized: "File Search"), stillReviewing: valid)
                guard searchID == request else { return }
                if !moved.isEmpty {
                    let roots = moved.map { ScanPath.key($0.path) }
                    results.removeAll { row in
                        let path = ScanPath.key(row.url.path)
                        return roots.contains { ScanPath.isUnder(path, $0) }
                    }
                    selectedResults.formIntersection(results.map(\.id))
                    quickFilter.update(filterText, in: results)
                }
                if moved != paths {
                    showCustomAlert(title: String(localized: "Deletion Failed"),
                                    message: String(localized: "Couldn’t move all items to Trash. Refresh to check the list."),
                                    style: .critical)
                }
            }
        })
    }

    private func formatElapsedTime(_ timeInterval: TimeInterval) -> String {
        let minutes = Int(timeInterval) / 60
        let seconds = Int(timeInterval) % 60
        if minutes > 0 {
            return String(format: "%d:%02d", minutes, seconds)
        } else {
            return String(format: "0:%02d", seconds)
        }
    }
}

// MARK: - Filter Chip View

struct FilterChip: View {
    let filter: FilterType
    let onUpdate: (FilterType) -> Void
    let onRemove: () -> Void
    @State private var editingText = ""
    @State private var isEditing = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            if case .name(let type, let value) = filter {
                if isEditing {
                    TextField("Value", text: $editingText)
                        .textFieldStyle(.plain)
                        .frame(width: 180)
                        .focused($focused)
                        .onAppear { focused = true }
                        .onSubmit {
                            if !editingText.isEmpty { onUpdate(.name(type, editingText)) }
                            isEditing = false
                        }
                        .onExitCommand { isEditing = false }
                        .onChange(of: focused) { if !$0 { isEditing = false } }
                } else {
                    Button {
                        editingText = value
                        isEditing = true
                    } label: {
                        Text(verbatim: filter.displayText)
                    }
                    .buttonStyle(.plain)
                    .help("Edit Filter")
                }
            } else {
                Text(verbatim: filter.displayText)
            }

            Button(action: onRemove) {
                Label("Remove Filter", systemImage: "xmark.circle.fill")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .accessibilityValue(Text(verbatim: filter.displayText))
            .help("Remove Filter")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.quaternary, in: Capsule())
    }
}

// MARK: - Filter Dialog Views

struct NameFilterDialog: View {
    let onAdd: (NameFilterType, String) -> Void
    let onCancel: () -> Void
    @State private var selectedType: NameFilterType = .contains
    @State private var value: String = ""
    @FocusState private var valueFocused: Bool

    var body: some View {
        VStack(spacing: 20) {
            Text("Add Name Filter")
                .font(.headline)

            Picker("Filter Type", selection: $selectedType) {
                ForEach(NameFilterType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }

            TextField("Value", text: $value)
                .textFieldStyle(.roundedBorder)
                .focused($valueFocused)
                .onAppear { valueFocused = true }

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add") {
                    if !value.isEmpty {
                        onAdd(selectedType, value)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(value.isEmpty)
            }
        }
        .padding()
        .frame(width: 300)
    }
}

struct ExtensionFilterDialog: View {
    let onAdd: (ExtensionFilterType, String) -> Void
    let onCancel: () -> Void
    @State private var selectedType: ExtensionFilterType = .includes
    @State private var value: String = ""
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(spacing: 20) {
            Text("Add Extension Filter")
                .font(.headline)

            Picker("Filter Type", selection: $selectedType) {
                ForEach(ExtensionFilterType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }

            TextField("Extensions (comma-separated, e.g., jpg,png,pdf)", text: $value)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add") {
                    if !value.isEmpty {
                        onAdd(selectedType, value)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(value.isEmpty)
            }
        }
        .padding()
        .frame(width: 400)
    }
}

struct SizeFilterDialog: View {
    let onAdd: (SizeFilterType, Int64, Int64?) -> Void
    let onCancel: () -> Void
    @State private var selectedType: SizeFilterType = .greaterThan
    @State private var value: String = ""
    @State private var maxValue: String = ""
    @State private var unit: Int64 = 1_048_576
    private var minimum: Int64? { FileSearchQuery.bytes(value, unit: unit) }
    private var maximum: Int64? { FileSearchQuery.bytes(maxValue, unit: unit) }
    private var valid: Bool {
        guard let minimum else { return false }
        return selectedType != .between || (maximum ?? -1) >= minimum
    }
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(spacing: 20) {
            Text("Add Size Filter")
                .font(.headline)

            Picker("Filter Type", selection: $selectedType) {
                ForEach(SizeFilterType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }

            HStack {
                TextField("Value", text: $value)
                    .textFieldStyle(.roundedBorder)

                Picker("Unit", selection: $unit) {
                    Text("KB").tag(Int64(1_024))
                    Text("MB").tag(Int64(1_048_576))
                    Text("GB").tag(Int64(1_073_741_824))
                }
                .fixedSize()
            }

            if selectedType == .between {
                HStack {
                    TextField("Max Value", text: $maxValue)
                        .textFieldStyle(.roundedBorder)
                    Text("(same unit)")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                }
            }

            if !value.isEmpty && minimum == nil || selectedType == .between && !maxValue.isEmpty && maximum == nil {
                Text("Enter a nonnegative whole number within the size limit.")
                    .foregroundStyle(.red)
            } else if selectedType == .between, let minimum, let maximum, maximum < minimum {
                Text("The maximum size must be at least the minimum.").foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add") {
                    if let minimum, valid { onAdd(selectedType, minimum, selectedType == .between ? maximum : nil) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!valid)
            }
        }
        .padding()
        .frame(width: 350)
    }
}

struct DateFilterDialog: View {
    let onAdd: (DateFilterType, Date, Date?) -> Void
    let onCancel: () -> Void
    @State private var selectedType: DateFilterType = .modifiedAfter
    @State private var date: Date = Date()
    @State private var endDate: Date = Date()
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(spacing: 20) {
            Text("Add Date Filter")
                .font(.headline)

            Picker("Filter Type", selection: $selectedType) {
                ForEach(DateFilterType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }

            DatePicker("Date", selection: $date, displayedComponents: [.date])
                .onChange(of: date) { newValue in
                    if endDate < newValue { endDate = newValue }
                }

            if selectedType == .createdBetween || selectedType == .modifiedBetween {
                DatePicker("End Date", selection: $endDate, in: Calendar.current.startOfDay(for: date)..., displayedComponents: [.date])
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add") {
                    let end = (selectedType == .createdBetween || selectedType == .modifiedBetween) ? endDate : nil
                    onAdd(selectedType, date, end)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 300)
    }
}

struct TagsFilterDialog: View {
    let onAdd: (TagFilterType, String) -> Void
    let onCancel: () -> Void
    @State private var selectedType: TagFilterType = .hasTag
    @State private var value: String = ""
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(spacing: 20) {
            Text("Add Tags Filter")
                .font(.headline)

            Picker("Filter Type", selection: $selectedType) {
                ForEach(TagFilterType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }

            if selectedType != .hasAnyOfTags && selectedType != .hasAllOfTags {
                TextField("Tag name", text: $value)
                    .textFieldStyle(.roundedBorder)
            } else {
                TextField("Tag names (comma-separated)", text: $value)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add") {
                    if !value.isEmpty {
                        onAdd(selectedType, value)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(value.isEmpty)
            }
        }
        .padding()
        .frame(width: 350)
    }
}

struct CommentFilterDialog: View {
    let onAdd: (CommentFilterType, String) -> Void
    let onCancel: () -> Void
    @State private var selectedType: CommentFilterType = .contains
    @State private var value: String = ""
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(spacing: 20) {
            Text("Add Comment Filter")
                .font(.headline)

            Picker("Filter Type", selection: $selectedType) {
                ForEach(CommentFilterType.allCases, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }

            if selectedType != .isEmpty {
                TextField("Value", text: $value)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Add") {
                    onAdd(selectedType, value)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selectedType != .isEmpty && value.isEmpty)
            }
        }
        .padding()
        .frame(width: 350)
    }
}

// MARK: - Size Cell with Lazy Folder Size Calculation

private struct FileSearchIcon: View {
    let url: URL
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: 24, height: 24)
        .onAppear {
            if icon == nil { icon = NSWorkspace.shared.icon(forFile: url.path) }
        }
    }
}

struct SizeCell: View {
    let result: FileSearchResult
    @State private var bytes: Int64?
    @State private var attempted = false

    var body: some View {
        Group {
            if !result.isDirectory {
                Text(formatBytes(result.size))
            } else if let bytes {
                Text(formatBytes(bytes))
            } else if attempted {
                Text("—").help("Size unavailable")
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .task(id: result.id) {
            guard result.isDirectory, !attempted else { return }
            let size = await FileTreeSize.visibleSize(result.url, identity: result.identity)
            guard !Task.isCancelled else { return }
            bytes = size
            attempted = true
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
    }
}

// MARK: - Path Status Bar

struct PathStatusBar: View {
    let url: URL
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        let components = pathComponents
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(components.enumerated()), id: \.offset) { index, component in
                    Button(action: {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: component.path)
                    }) {
                        Text(component.name)
                            .font(.caption)
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText)
                    }
                    .buttonStyle(.plain)
                    .help(component.path)

                    if index < components.count - 1 {
                        Image(systemName: "chevron.forward")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }

    private var pathComponents: [(name: String, path: String)] {
        let path = url.path
        var components: [(String, String)] = []
        var currentPath = ""

        let parts = path.components(separatedBy: "/").filter { !$0.isEmpty }

        // Add root
        components.append(("/", "/"))
        currentPath = "/"

        // Add each component
        for part in parts {
            currentPath += (currentPath == "/" ? "" : "/") + part
            components.append((part, currentPath))
        }

        return components
    }
}
