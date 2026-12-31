// Modified for the personal Pear Review build on 2026-12-29.
//
//  ZombieSidebarView.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 8/9/25.
//

import Foundation
import SwiftUI
import AlinFoundation


struct ZombieSidebarView: View {
    let displaySizeTotal: String?
    let selectedCount: Int
    let totalCount: Int
    @ObservedObject var fsm: FolderSettingsManager

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let displaySizeTotal {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Total Size:", value: displaySizeTotal)
                    LabeledContent("Selected Items:", value: "\(selectedCount) / \(totalCount)")
                        .accessibilityValue(Text("\(selectedCount) of \(totalCount) selected"))
                }
                .monospacedDigit()
                Divider()
            }
            ZombieExcludedPathsSection(fsm: fsm)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ZombieExcludedPathsSection: View {
    @ObservedObject private var storage = ZombieFileStorage.shared
    @ObservedObject var fsm: FolderSettingsManager
    @AppStorage("settings.interface.scrollIndicators") private var scrollIndicators = false

    var body: some View {
        let paths = Set(fsm.fileFolderPathsZ + storage.linkedPaths)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        VStack(alignment: .leading, spacing: 8) {
            Text("Excluded Paths")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if paths.isEmpty {
                Text("No paths excluded or linked to an app").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(paths, id: \.self) { path in
                            ZombieExcludedPathRow(path: path, fsm: fsm)
                            if path != paths.last { Divider() }
                        }
                    }
                }
                .scrollIndicators(scrollIndicators ? .automatic : .never)
            }
        }
    }
}

struct ZombieExcludedPathRow: View {
    @EnvironmentObject var appState: AppState
    let path: String
    @ObservedObject var fsm: FolderSettingsManager
    @ObservedObject private var storage = ZombieFileStorage.shared

    var body: some View {
        let owner = storage.owners(of: path).first
        let name = owner.map { key in
            appState.sortedApps.first { ScanPath.key($0.path.path) == key }?.appName
                ?? URL(fileURLWithPath: key, isDirectory: true).deletingPathExtension().lastPathComponent
        }
        let action: LocalizedStringKey = owner == nil ? "Remove from exclusion list" : "Remove association and exclusion"
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: (path as NSString).lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                path.pathWithArrows()
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let name {
                    Label(name, systemImage: "link")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(name)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(path)
            .accessibilityElement(children: .combine)

            Button {
                if let owner {
                    storage.removeAssociation(appPath: URL(fileURLWithPath: owner, isDirectory: true),
                                              zombieFilePath: URL(fileURLWithPath: path, isDirectory: false))
                }
                if storage.owners(of: path).isEmpty { fsm.removePathZ(path) }
            } label: {
                Label(action, systemImage: "minus.circle")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help(Text(action))
            .accessibilityValue(Text(verbatim: path))
        }
        .padding(.vertical, 2)
    }
}
