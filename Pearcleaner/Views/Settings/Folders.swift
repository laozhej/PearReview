// Modified for the personal Pear Review build on 2026-12-29.
//
//  Folders.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 3/20/24.
//


import Foundation
import SwiftUI
import AppKit
import AlinFoundation

struct FolderSettingsTab: View {
    @EnvironmentObject private var fsm: FolderSettingsManager
    @AppStorage("settings.folders.defaultPathsLocked") private var defaultPathsLocked = true
    @State private var newKeyword = ""
    @State private var showUnlockWarning = false

    var body: some View {
        SettingsForm {
            SettingsSection(SettingsItem.applicationFolders.title) {
                applicationFolders
                    .settingsAnchor(.applicationFolders)
            }

            SettingsSection(SettingsItem.exclusions.title) {
                exclusions
                    .settingsAnchor(.exclusions)
            }
        }
        .alert("Default Paths Unlocked", isPresented: $showUnlockWarning) {
            Button("Okay") {}
        } message: {
            Text("If you remove every folder, Pear Review won’t find any apps.")
        }
    }

    private var applicationFolders: some View {
        let folders = fsm.folderPaths.sorted()
        let lockTitle = defaultPathsLocked ? String(localized: "Unlock to remove default paths")
                                           : String(localized: "Lock to restore default paths")
        return VStack(alignment: .leading, spacing: 12) {
            pathList(count: folders.count) {
                if folders.isEmpty {
                    Text("No app folders selected.").foregroundStyle(.secondary)
                } else {
                    ForEach(folders, id: \.self) { path in
                        let locked = defaultPathsLocked && fsm.defaultPaths.contains(path)
                        HStack(spacing: 8) {
                            pathLabel(path)
                            Button {
                                if !locked { fsm.removePath(path) }
                            } label: {
                                Label("Remove folder", systemImage: "minus.circle")
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .accessibilityValue(Text(verbatim: path))
                            .help("Remove folder")
                            .disabled(locked)
                        }
                        if path != folders.last { Divider() }
                    }
                }
            }

            HStack {
                Button { selectPath(applications: true) } label: {
                    Label("Add folder", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                Spacer()
                Button {
                    defaultPathsLocked.toggle()
                    if defaultPathsLocked {
                        fsm.restoreDefaultPaths()
                    } else {
                        showUnlockWarning = true
                    }
                } label: {
                    Label(lockTitle, systemImage: defaultPathsLocked ? "lock.fill" : "lock.open")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help(lockTitle)
            }
        }
        .onDrop(of: ["public.file-url"], isTargeted: nil) { drop($0, applications: true) }
    }

    private var exclusions: some View {
        let paths = Array(Set(fsm.fileFolderPathsZ + fsm.fileFolderPathsApps)).sorted()
        return VStack(alignment: .leading, spacing: 12) {
            pathList(count: paths.count) {
                if paths.isEmpty {
                    Text("No files or folders added").foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                        GridRow {
                            Text("Path / Keyword")
                            Text("Orphans").gridColumnAlignment(.center)
                            Text("Apps").gridColumnAlignment(.center)
                            Color.clear.frame(width: 18, height: 1)
                        }
                        .foregroundStyle(.secondary)
                        Divider().gridCellUnsizedAxes(.horizontal)

                        ForEach(paths, id: \.self) { path in
                            GridRow {
                                pathLabel(path)
                                exclusionToggle(path, apps: false)
                                exclusionToggle(path, apps: true)
                                Button {
                                    fsm.removePathZ(path)
                                    fsm.removePathApps(path)
                                } label: {
                                    Label("Remove from both lists", systemImage: "minus.circle")
                                }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                                .accessibilityValue(Text(verbatim: path))
                                .help("Remove from both lists")
                            }
                        }
                    }
                }
            }

            HStack {
                TextField("Path / Keyword", text: $newKeyword)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addKeyword)
                    .accessibilityHint("Exclude from orphaned file search")
                    .help("Exclude from orphaned file search")
                Button("Add", action: addKeyword)
                    .buttonStyle(.bordered)
                    .disabled(newKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack {
                Button { selectPath(applications: false) } label: {
                    Label("Add file/folder", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Exclude from orphaned file search")
                .help("Exclude from orphaned file search")
                Spacer()
                Button("Remove All", role: .destructive) {
                    fsm.removeAllPathsZ()
                    fsm.removeAllPathsApps()
                }
                .buttonStyle(.borderless)
                .disabled(paths.isEmpty)
            }
        }
        .onDrop(of: ["public.file-url"], isTargeted: nil) { drop($0, applications: false) }
    }

    @ViewBuilder
    private func pathList<Rows: View>(count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        if count > 5 {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) { rows() }
            }
            .frame(height: 210)
        } else {
            VStack(alignment: .leading, spacing: 8) { rows() }
        }
    }

    private func pathLabel(_ path: String) -> some View {
        Text(verbatim: path)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .help(path)
    }

    private func exclusionToggle(_ path: String, apps: Bool) -> some View {
        let title = apps ? String(localized: "Exclude from app file search")
                         : String(localized: "Exclude from orphaned file search")
        return Toggle(title, isOn: Binding(
            get: { (apps ? fsm.fileFolderPathsApps : fsm.fileFolderPathsZ).contains(path) },
            set: { enabled in
                if apps {
                    if enabled { fsm.addPathApps(path) } else { fsm.removePathApps(path) }
                } else {
                    if enabled { fsm.addPathZ(path) } else { fsm.removePathZ(path) }
                }
            }
        ))
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.small)
        .accessibilityLabel(Text(verbatim: "\(title) · \(path)"))
        .help(title)
    }

    private func addKeyword() {
        guard !newKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        fsm.addPathZ(newKeyword)
        newKeyword = ""
    }

    private func selectPath(applications: Bool) {
        let dialog = NSOpenPanel()
        dialog.title = applications ? String(localized: "Add folder") : String(localized: "Add file/folder")
        dialog.showsHiddenFiles = !applications
        dialog.canChooseDirectories = true
        dialog.canCreateDirectories = applications
        dialog.canChooseFiles = !applications
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        if applications { fsm.addPath(url.path) } else { fsm.addPathZ(url.path) }
    }

    private func drop(_ providers: [NSItemProvider], applications: Bool) -> Bool {
        for provider in providers {
            provider.loadDataRepresentation(forTypeIdentifier: "public.file-url") { data, _ in
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else { return }
                if applications {
                    var directory: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue else { return }
                    updateOnMain { fsm.addPath(url.path) }
                } else {
                    updateOnMain { fsm.addPathZ(url.path) }
                }
            }
        }
        return !providers.isEmpty
    }
}
