// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-29.

import AlinFoundation
import SwiftUI

/// Keep actions that change a result separate from the controls for window panels.
struct WindowPanels: ToolbarContent {
    var inspector: Binding<Bool>? = nil
    var help: LocalizedStringKey = "See details"
    @ObservedObject private var console = GlobalConsoleManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("settings.interface.animationEnabled") private var animated = true

    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: $console.showConsole.animation(animated && !reduceMotion ? .default : nil)) {
                Label("Console", systemImage: "terminal")
            }
            .toggleStyle(.button)
            .help("Toggle console output")
            .accessibilityIdentifier("toggle-console")
            if let inspector {
                InspectorToggle(isPresented: inspector, help: help)
            }
        }
    }
}

struct ReviewOptionsMenu: View {
    @Binding var mode: FileListViewMode
    @Binding var sort: SortOptionList
    let canExport: Bool
    let report: () -> ScanReport?

    var body: some View {
        Menu {
            Picker("View", selection: $mode) {
                Label("Simple", systemImage: "list.bullet").tag(FileListViewMode.simple)
                Label("Categorized", systemImage: "checklist").tag(FileListViewMode.categorized)
            }
            .pickerStyle(.inline)
            Divider()
            Picker("Sort By", selection: $sort) {
                ForEach(SortOptionList.allCases, id: \.self) { item in
                    Label(item.title, systemImage: item.systemImage).tag(item)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button(action: copyCounts) {
                Label("Copy Counts Only", systemImage: "doc.on.doc")
            }
            .disabled(!canExport)
            Button(action: export) {
                Label("Export Scan Report…", systemImage: "square.and.arrow.up")
            }
            .disabled(!canExport)
        } label: {
            Label("View Options", systemImage: mode == .simple ? "list.bullet" : "checklist")
        }
        .help("View Options")
        .accessibilityValue(Text(verbatim: sort.title))
    }

    private func copyCounts() {
        guard canExport, let snapshot = report(), let data = try? snapshot.summaryData() else { return }
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        if !clipboard.setString(String(decoding: data, as: UTF8.self), forType: .string) {
            showCustomAlert(title: String(localized: "Copy failed"),
                            message: String(localized: "Could not copy counts to the clipboard."), style: .warning)
        }
    }

    // Capture at the user's click. Filtering and checkboxes do not change
    // the report. Opening or cancelling the save sheet never re-runs a scan.
    private func export() {
        guard canExport, let window = NSApp.keyWindow, window.attachedSheet == nil,
              let snapshot = report() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = snapshot.suggestedFilename
        panel.message = String(localized: "The report includes full paths for all results, even those hidden by a filter.")
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    try await snapshot.save(to: url)
                } catch {
                    showCustomAlert(title: String(localized: "Export failed"),
                                    message: error.localizedDescription, style: .critical)
                }
            }
        }
    }
}

/// Keep only a location. History must never retain scanned files, a queue of
/// removals, an AppInfo object or the user's previous destructive selection.
struct UtilityLocation: Equatable {
    let page: CurrentPage
    var path: URL?
    var bundleID: String?

    @MainActor init(_ state: AppState) {
        page = state.currentPage
        if page == .applications && state.currentView == .files {
            path = state.appInfo.path
            bundleID = state.appInfo.bundleIdentifier
        }
    }

    func app(in rows: [AppInfo]) -> AppInfo? {
        guard let path else { return nil }
        return rows.first { $0.path == path && $0.bundleIdentifier == bundleID }
    }
}
