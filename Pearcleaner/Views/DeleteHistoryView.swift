// Modified for the personal Pear Review build on 2026-12-15.
//
//  DeleteHistoryView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/10/25.
//

import SwiftUI
import AlinFoundation

struct DeleteHistoryView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locations: Locations
    @EnvironmentObject var fsm: FolderSettingsManager
    @StateObject private var historyManager = UndoHistoryManager.shared
    @Environment(\.colorScheme) var colorScheme
    @State private var selectedRecords = Set<UUID>()

    private var isRestoring: Bool { historyManager.isRestoring }

    private var availableIDs: Set<UUID> {
        Set(historyManager.history.filter(historyManager.isRecordValid).map(\.id))
    }

    private var selectedIDs: Set<UUID> { selectedRecords.intersection(availableIDs) }

    var body: some View {
        StandardSheetView(
            title: "Delete History",
            width: 700,
            height: 500,
            onClose: {
                guard !isRestoring else { return }
                appState.showDeleteHistory = false
            },
            content: {
                if historyManager.history.isEmpty {
                    Text("No delete history")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        if let issue = historyManager.restoreIssue {
                            restoreWarning(issue)
                        } else {
                            Text("Restore previously deleted files from trash (last 10 operations)")
                                .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                        }

                        // List of history records
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(historyManager.history.enumerated()), id: \.element.id) { index, record in
                                    HistoryRecordRow(
                                        record: record,
                                        isSelected: selectedIDs.contains(record.id),
                                        isValid: historyManager.isRecordValid(record),
                                        onToggle: {
                                            if selectedRecords.contains(record.id) {
                                                selectedRecords.remove(record.id)
                                            } else {
                                                selectedRecords.insert(record.id)
                                            }
                                        }
                                    )

                                    if index < historyManager.history.count - 1 {
                                        Divider()
                                    }
                                }
                            }
                        }
                        .disabled(isRestoring)
                        .background(ThemeColors.shared(for: colorScheme).secondaryBG)
                        .cornerRadius(8)
                    }
                }
            },
            selectionControls: {
                if !availableIDs.isEmpty {
                    Button(selectedIDs == availableIDs ? "Deselect All" : "Select All") {
                        if selectedIDs == availableIDs {
                            selectedRecords.removeAll()
                        } else {
                            selectedRecords = availableIDs
                        }
                    }
                    .buttonStyle(ControlGroupButtonStyle(
                        foregroundColor: ThemeColors.shared(for: colorScheme).accent,
                        shape: Capsule(style: .continuous),
                        level: .primary,
                        skipControlGroup: true
                    ))
                    .disabled(isRestoring)
                }
            },
            actionButtons: {
                HStack(spacing: 10) {
                    Button("Cancel") {
                        appState.showDeleteHistory = false
                    }
                    .buttonStyle(ControlGroupButtonStyle(
                        foregroundColor: ThemeColors.shared(for: colorScheme).accent,
                        shape: Capsule(style: .continuous),
                        level: .primary,
                        skipControlGroup: true
                    ))
                    .disabled(isRestoring)

                    if !selectedIDs.isEmpty || isRestoring {
                        Divider().frame(height: 10)
                        
                        Button {
                            restoreSelectedRecords()
                        } label: {
                            if isRestoring {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .scaleEffect(0.7)
                                    Text("Restoring...")
                                }
                            } else {
                                Label("Restore \(selectedIDs.count)", systemImage: "arrow.uturn.backward")
                            }
                        }
                        .buttonStyle(ControlGroupButtonStyle(
                            foregroundColor: ThemeColors.shared(for: colorScheme).accent,
                            shape: Capsule(style: .continuous),
                            level: .primary,
                            skipControlGroup: true
                        ))
                        .disabled(isRestoring)
                    }
                }
                .controlGroup(Capsule(style: .continuous), level: .primary)
            }
        )
        .interactiveDismissDisabled(isRestoring)
        .onAppear {
            historyManager.refreshAvailability()
            if let id = historyManager.restoreIssue?.recordID, availableIDs.contains(id) {
                selectedRecords = [id]
            }
        }
    }

    @ViewBuilder
    private func restoreWarning(_ issue: UndoHistoryManager.RestoreIssue) -> some View {
        let message = switch issue.problem {
        case .conflict: String(localized: "A file already exists at the original location for \(issue.appName).")
        case .missing: String(localized: "An item for \(issue.appName) is missing from Trash.")
        case .failed: String(localized: "Couldn’t finish restoring \(issue.appName).")
        }
        if issue.paths.isEmpty {
            Label(message, systemImage: "exclamationmark.triangle")
        } else {
            DisclosureGroup {
                ForEach(issue.paths, id: \.self) { path in
                    Text(verbatim: (path as NSString).abbreviatingWithTildeInPath)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } label: {
                Label(message, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func restoreSelectedRecords() {
        let ids = selectedIDs
        guard !isRestoring, !ids.isEmpty else { return }
        Task { @MainActor in
            await restoreRemovedFiles(ids, appState: appState, fsm: fsm, locations: locations)
            selectedRecords.formIntersection(availableIDs)
            if historyManager.history.isEmpty { appState.showDeleteHistory = false }
        }
    }

}

// MARK: - History Record Row

struct HistoryRecordRow: View {
    let record: UndoHistoryRecord
    let isSelected: Bool
    let isValid: Bool
    let onToggle: () -> Void

    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            // Checkbox button
            Button {
                onToggle()
            } label: {
                EmptyView()
            }
            .buttonStyle(CircleCheckboxButtonStyle(isSelected: isSelected))
            .disabled(!isValid)
            .accessibilityLabel(Text(verbatim: record.appName))
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            VStack(alignment: .leading, spacing: 4) {
                // App name and timestamp
                HStack {
                    Text(verbatim: record.appName)
                        .font(.headline)
                        .foregroundStyle(isValid ? ThemeColors.shared(for: colorScheme).primaryText : ThemeColors.shared(for: colorScheme).secondaryText.opacity(0.5))

                    Spacer()

                    Text(formatRelativeTime(record.timestamp))
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)
                }

                // File count
                HStack {
                    Text("\(record.fileCount) file\(record.fileCount == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)

                    if !isValid {
                        Text(verbatim: "•")
                            .foregroundStyle(ThemeColors.shared(for: colorScheme).secondaryText)

                        Text("Files no longer in trash")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(isSelected ? ThemeColors.shared(for: colorScheme).accent.opacity(0.1) : Color.clear)
    }
}
