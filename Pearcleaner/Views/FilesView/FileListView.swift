// Modified for the personal Pear Review build on 2026-12-29.
//
//  FileListView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 7/31/25.
//

import AlinFoundation
import Foundation
import SwiftUI

enum FileListViewMode: String {
    case simple = "Simple"
    case categorized = "Categorized"
}

struct FileMoveIssue {
    let message: String
    let paths: [URL]
}

struct FileListView: View {
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators: Bool = false
    @AppStorage("settings.interface.animationEnabled") private var animationEnabled: Bool = true
    @EnvironmentObject var appState: AppState
    @Environment(\.colorScheme) var colorScheme
    @ObservedObject private var history = UndoHistoryManager.shared
    @Binding var collapsed: Set<FileCategory>
    let foldedSelection: Set<URL>
    @Binding var searchText: String
    let sortedFiles: [URL]
    let viewMode: FileListViewMode
    let locations: Locations
    let windowController: WindowManager
    let moveIssue: FileMoveIssue?
    let refreshFiles: () -> Void
    let handleUninstallAction: (Set<URL>) -> Void
    let removeSingleZombieAssociation: (URL) -> Void
    let removePath: (URL) -> Void

    private var isFiltering: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func reveal(_ selection: Set<URL>) {
        guard viewMode == .categorized, !collapsed.isEmpty else { return }
        let bundle = appState.appInfo.targetBundle
        collapsed.subtract(selection.map { categorizeFile($0, bundle: bundle) })
    }

    private func select(_ next: Set<URL>) {
        reveal(next.subtracting(appState.selectedItems))
        appState.selectedItems = next
    }

    var body: some View {
        VStack(spacing: 0) {
            if appState.appInfo.fileSize.isEmpty {
                emptyState
            } else {
                let review = FileReviewSelection(files: sortedFiles, query: searchText,
                                                 selected: appState.selectedItems, names: appState.appInfo.fileDisplayNames,
                                                 individual: Set(appState.appInfo.reviewReasons.keys),
                                                 locked: Set(appState.appInfo.reviewReasons.compactMap { $0.value == .locked ? $0.key : nil }),
                                                 folded: foldedSelection)
                VStack(alignment: .leading, spacing: 0) {
                    searchField
                    if !review.visible.isEmpty { selectionHeader(review) }
                    if review.visible.isEmpty {
                        VStack(spacing: 10) {
                            Text("No matching files")
                            if review.hiddenCount == 0 {
                                Button("Clear Search") { searchText = "" }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        fileRows(review)
                    }
                    if let moveIssue {
                        moveWarning(moveIssue)
                    } else if appState.trashError {
                        HStack {
                            Label("File operation failed.", systemImage: "exclamationmark.triangle")
                            Spacer()
                            Button("View Log") {
                                windowController.open(with: ConsoleView(), width: 600, height: 400)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    selectionActions(review)
                }
                .disabled(appState.isMovingToTrash)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 20)
            }
            if !appState.externalPaths.isEmpty {
                externalApps
            }
        }
    }

    private func moveWarning(_ issue: FileMoveIssue) -> some View {
        HStack(alignment: .top) {
            DisclosureGroup {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(issue.paths, id: \.self) { path in
                            Text(verbatim: (path.path as NSString).abbreviatingWithTildeInPath)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 110)
            } label: {
                Label(issue.message, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Refresh", action: refreshFiles)
        }
        .padding(.vertical, 8)
    }

    private var emptyState: some View {
        VStack {
            if appState.isBrewCleanupInProgress {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Uninstalling Homebrew cask…")
                }
            } else if !appState.fileScanIssues.isEmpty {
                Text("No files found in the locations scanned.")
            } else {
                Text(appState.externalMode ? "Sentinel Monitor found no other files to remove" : "There are no files to remove")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var searchField: some View {
        NativeSearchField(text: $searchText, placeholder: String(localized: "Search files…"), identifier: "file-review-search")
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
    }

    private func selectionHeader(_ review: FileReviewSelection) -> some View {
        HStack {
            Text("\(review.visibleSelection.count) of \(review.selectable.count) selected")
                .monospacedDigit()
                .foregroundStyle(ThemeColors.metadataLabel)
            Spacer()
            if !review.bulkSelectable.isEmpty || !review.visibleSelection.isEmpty {
                Button {
                    select(review.toggling())
                } label: {
                    if !review.allSelected && review.bulkSelectable != review.selectable {
                        Text("Select verified")
                    } else if !isFiltering {
                        Text(review.allSelected ? "Deselect All" : "Select All")
                    } else {
                        Text(review.allSelected ? "Deselect Results" : "Select Results")
                    }
                }
                .buttonStyle(.link)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func selectionActions(_ review: FileReviewSelection) -> some View {
        if appState.isMovingToTrash {
            HStack {
                ProgressView().controlSize(.small)
                if appState.isBrewCleanupInProgress {
                    Text("Uninstalling Homebrew cask…")
                } else {
                    Text("Moving to Trash…")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        } else if history.isRestoring {
            HStack {
                ProgressView().controlSize(.small)
                Text("Restoring...")
            }
            .padding(.vertical, 12)
        } else if review.hiddenCount > 0 {
            Divider()
            HStack {
                Label("\(review.hiddenCount) selected outside search", systemImage: "eye.slash")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Clear Search") { searchText = "" }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
        } else if !review.foldedSelection.isEmpty {
            Divider()
            HStack {
                Label("\(review.foldedSelection.count) selected in collapsed groups", systemImage: "eye.slash")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Show Selected") { reveal(review.foldedSelection) }
            }
            .padding(.vertical, 12)
        } else if let targets = review.removalTargets {
            let size = appState.appInfo.displaySize(of: targets)
            Divider()
            HStack(spacing: 12) {
                Spacer()
                Text(verbatim: size)
                    .monospacedDigit()
                Button(role: .destructive) {
                    handleUninstallAction(targets)
                } label: {
                    Label("Move to Trash", systemImage: "trash")
                }
                .controlSize(.large)
            }
            .padding(.vertical, 10)
        }
    }

    private func fileRows(_ review: FileReviewSelection) -> some View {
        ScrollView {
            if viewMode == .simple {
                LazyVStack(spacing: 0) {
                    ForEach(review.visible, id: \.self) { path in
                        VStack(spacing: 0) {
                            FileDetailsItem(path: path, removeAssociation: removeSingleZombieAssociation,
                                            isSelected: binding(for: path))
                            if path != review.visible.last { Divider() }
                        }
                    }
                }
            } else {
                let groups = categorizedFiles(review)
                LazyVStack(spacing: 8) {
                    ForEach(groups, id: \.category) { group in
                        FileCategoryView(
                            group: group,
                            onToggleExpand: {
                                withAnimation(.easeInOut(duration: animationEnabled ? 0.2 : 0)) {
                                    if !collapsed.insert(group.category).inserted {
                                        collapsed.remove(group.category)
                                    }
                                }
                            },
                            onToggleSelection: { select(review.toggling(group.files)) },
                            fileItemBinding: binding(for:),
                            removeAssociation: removeSingleZombieAssociation
                        )
                        if group.category != groups.last?.category { Divider().padding(.vertical, 4) }
                    }
                }
            }
        }
        .id(searchText)
        .scrollIndicators(scrollIndicators ? .automatic : .never)
    }

    private func categorizedFiles(_ review: FileReviewSelection) -> [GroupedFiles] {
        let bundle = appState.appInfo.targetBundle
        return Dictionary(grouping: review.visible, by: { categorizeFile($0, bundle: bundle) }).map { category, files in
            let selectable = review.selectable.intersection(files)
            let count = review.visibleSelection.intersection(selectable).count
            return GroupedFiles(
                category: category, files: files,
                isExpanded: !collapsed.contains(category),
                selected: count, eligible: selectable.count,
                canToggle: count > 0 || !review.bulkSelectable.isDisjoint(with: files)
            )
        }.sorted { $0.category.sortOrder < $1.category.sortOrder }
    }

    private func binding(for file: URL) -> Binding<Bool> {
        Binding(
            get: { appState.selectedItems.contains(file) },
            set: { selected in
                guard appState.appInfo.fileSize[file] != nil, appState.appInfo.reviewReasons[file] != .locked,
                      FileReviewSelection.canSelect(file) else { return }
                if selected {
                    appState.selectedItems.insert(file)
                } else {
                    appState.selectedItems.remove(file)
                }
            }
        )
    }

    private var externalApps: some View {
        ScrollView(.horizontal, showsIndicators: scrollIndicators) {
            HStack(spacing: 10) {
                ForEach(appState.externalPaths, id: \.self) { path in
                    HStack(spacing: 5) {
                        Button(path.deletingPathExtension().lastPathComponent) {
                            if let app = AppInfoFetcher.getAppInfo(atPath: path) {
                                showAppInFiles(appInfo: app, appState: appState, locations: locations)
                            } else {
                                removePath(path)
                            }
                        }
                        .buttonStyle(.link)
                        Button { removePath(path) } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(path.lastPathComponent)")
                    }
                    .controlSize(.small)
                }
            }
        }
        .disabled(appState.isMovingToTrash)
        .padding()
    }
}
