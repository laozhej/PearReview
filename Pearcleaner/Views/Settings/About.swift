// Modified for the personal Pear Review build on 2026-12-29.
//
//  About.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/5/23.
//

import SwiftUI
import AlinFoundation

struct AboutSettingsTab: View {
    @State private var showLicenses = false
    @State private var isResetting = false
    @State private var notice: TransferNotice?

    private static let backup = SettingsBackup(
        pageIDs: Set(CurrentPage.allCases.map(\.rawValue)),
        sensitivities: Set(SearchSensitivityLevel.allCases.map(\.rawValue)),
        appSortOptions: Set(SortOption.allCases.map(\.rawValue)),
        fileSortOptions: Set(SortOptionList.allCases.map(\.rawValue)),
        updateCategories: Set(UpdateSource.allCases.map(\.rawValue))
    )

    private enum TransferNotice {
        case review(SettingsBackup.Preview)
        case failure(title: Text, message: String)

        var title: Text {
            switch self {
            case .review: Text("Import Settings?")
            case .failure(let title, _): title
            }
        }
    }

    var body: some View {
        SettingsForm {
            SettingsSection {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 72, height: 72)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Bundle.main.name).font(.title2).bold()
                        HStack(spacing: 4) {
                            Text("Version \(Bundle.main.version)")
                            Text(verbatim: "(\(Bundle.main.buildVersion))")
                        }
                        .monospacedDigit()
                        .textSelection(.enabled)
                        Link("Based on Pearcleaner by Alin Lupascu", destination: LicenseDocument.upstream)
                            .fixedSize(horizontal: false, vertical: true)
                            .help("Upstream Repository")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .settingsAnchor(.version)

                Button {
                    showLicenses = true
                } label: {
                    Label(SettingsItem.licenses.title, systemImage: "doc.text")
                }
                .settingsAnchor(.licenses)
            }

            SettingsSection {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Translation", systemImage: "globe")
                        Spacer()
                        Link("View", destination: URL(string: "https://github.com/alienator88/Pearcleaner/discussions/137")!)
                            .accessibilityLabel("View project contributors")
                    }
                    Text(verbatim: translators)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .settingsAnchor(.translations)
            }

            SettingsSection(SettingsItem.preferences.title) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button("Import", action: importUserDefaults)
                        Button("Export", action: exportUserDefaults)
                        Spacer()
                        if isResetting { ProgressView().controlSize(.small) }
                        Button("Reset Settings", role: .destructive, action: resetUserDefaults)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isResetting)
                    Text("Backups omit folders, exclusions, services, and scheduled tasks.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .settingsAnchor(.preferences)
            }
        }
        .sheet(isPresented: $showLicenses) { LicenseSheet() }
        .alert(notice?.title ?? Text(verbatim: ""), isPresented: Binding(
            get: { notice != nil }, set: { if !$0 { notice = nil } }
        ), presenting: notice) { notice in
            if case .review(let preview) = notice {
                Button("Import") {
                    for (key, value) in preview.values {
                        UserDefaults.standard.set(value, forKey: key)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("Okay") {}
            }
        } message: { notice in
            switch notice {
            case .review(let preview):
                Text("Matching preferences will be replaced. \(preview.values.count) of \(preview.entryCount) entries are supported.")
            case .failure(_, let message):
                Text(message)
            }
        }
    }

    private func resetUserDefaults() {
        isResetting = true
        DispatchQueue.global(qos: .background).async {
            let keys = UserDefaults.standard.dictionaryRepresentation().keys
                .filter { $0.hasPrefix("settings.") }
            for key in keys {
                UserDefaults.standard.removeObject(forKey: key)
            }
            DispatchQueue.main.async {
                isResetting = false
            }
        }
    }

    private func exportUserDefaults() {
        guard let window = NSApp.keyWindow, window.attachedSheet == nil else { return }
        do {
            let data = try Self.backup.export(UserDefaults.standard.dictionaryRepresentation())
            let savePanel = NSSavePanel()
            savePanel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            savePanel.allowedContentTypes = [.json]
            savePanel.nameFieldStringValue = "PearReview-Settings.json"
            savePanel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = savePanel.url else { return }
                do {
                    try data.write(to: url, options: .atomic)
                } catch {
                    notice = .failure(title: Text("Export failed"), message: error.localizedDescription)
                }
            }
        } catch {
            notice = .failure(title: Text("Export failed"), message: error.localizedDescription)
        }
    }

    private func importUserDefaults() {
        guard let window = NSApp.keyWindow, window.attachedSheet == nil else { return }
        let openPanel = NSOpenPanel()
        openPanel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        openPanel.allowedContentTypes = [.json]
        openPanel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = openPanel.url else { return }
            do {
                let data = try SettingsBackup.readFile(url)
                let preview = try Self.backup.preview(data, current: UserDefaults.standard.dictionaryRepresentation())
                notice = .review(preview)
            } catch {
                notice = .failure(title: Text("Import failed"), message: error.localizedDescription)
            }
        }
    }
}


let translators = "changanmoon, L1cardo, funsiyuan, megabitsenmzq, iFloneUEFN, matxpa, vogt65, AgiMaulana, kiwamizamurai, readingsnail, rokartur, MARCELOisME, exituser, Skro11-ru, Svec-Tomas, DrRoglaa, realkeremcam, Ihor-Khomenko, HungThinhIT"
