// Modified for the personal Pear Review build on 2026-12-15.
//
//  FileCategory.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/18/25.
//

import Foundation
import SwiftUI
import AppKit
import AlinFoundation

// MARK: - FileCategory Enum

enum FileCategory: String, CaseIterable, Identifiable {
    case application = "Application Bundles"
    case preferences = "Preferences"
    case caches = "Caches"
    case applicationSupport = "Application Support"
    case containers = "Containers"
    case logs = "Logs"
    case launchAgents = "Launch Agents & Daemons"
    case savedState = "Saved Application State"
    case internetPlugins = "Internet Plug-Ins"
    case applicationScripts = "Application Scripts"
    case systemFiles = "System Files"
    case userFiles = "User Files"
    case other = "Other"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .application:
            return "app.fill"
        case .preferences:
            return "gearshape.fill"
        case .caches:
            return "tray.fill"
        case .applicationSupport:
            return "folder.fill"
        case .containers:
            return "cube.box.fill"
        case .logs:
            return "doc.text.fill"
        case .launchAgents:
            return "gearshape.2.fill"
        case .savedState:
            return "clock.arrow.circlepath"
        case .internetPlugins:
            return "network"
        case .applicationScripts:
            return "applescript.fill"
        case .systemFiles:
            return "cpu.fill"
        case .userFiles:
            return "person.fill"
        case .other:
            return "questionmark.folder.fill"
        }
    }

    var sortOrder: Int {
        // Application bundle should always be first
        return FileCategory.allCases.firstIndex(of: self) ?? 100
    }
}

// MARK: - Categorization Function

func categorizeFile(_ url: URL, bundle: URL? = nil) -> FileCategory {
    let path = url.path

    // Check if it's an app bundle (should be first)
    if path == bundle?.path {
        return .application
    }

    // Check preferences
    if path.contains("/Library/Preferences") {
        return .preferences
    }

    // Check caches
    if path.contains("/Library/Caches") {
        return .caches
    }

    // Check application support
    if path.contains("/Library/Application Support") {
        return .applicationSupport
    }

    // Check containers
    if path.contains("/Library/Containers") || path.contains("/Library/Group Containers") {
        return .containers
    }

    // Check logs
    if path.contains("/Library/Logs") {
        return .logs
    }

    // Check launch agents/daemons
    if path.contains("/LaunchAgents") || path.contains("/LaunchDaemons") {
        return .launchAgents
    }

    // Check saved application state
    if path.contains("/Saved Application State") {
        return .savedState
    }

    // Check internet plug-ins
    if path.contains("/Internet Plug-Ins") {
        return .internetPlugins
    }

    // Check application scripts
    if path.contains("/Application Scripts") {
        return .applicationScripts
    }

    // Check system files
    if path.contains("/Library/Extensions") ||
       path.contains("/Library/PrivilegedHelperTools") ||
       path.contains("/private/var/db/receipts") ||
       path.contains("/HTTPStorages") ||
       path.contains("/Library/WebKit") {
        return .systemFiles
    }

    // Check user files (anything in home directory, excluding ~/Applications)
    if path.hasPrefix(home) && !path.contains("\(home)/Applications") {
        return .userFiles
    }

    // Default to other
    return .other
}

// MARK: - GroupedFiles Struct

struct GroupedFiles {
    let category: FileCategory
    let files: [URL]
    let isExpanded: Bool
    let selected: Int
    let eligible: Int
    let canToggle: Bool
    var allSelected: Bool { eligible > 0 && selected == eligible }
}

struct FileCategoryView: View {
    @EnvironmentObject var appState: AppState
    let group: GroupedFiles
    let onToggleExpand: () -> Void
    let onToggleSelection: () -> Void
    let fileItemBinding: (URL) -> Binding<Bool>
    let removeAssociation: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let title = LocalizedStringKey(group.category.rawValue)
            HStack(spacing: 10) {
                Button(action: onToggleSelection) {
                    Image(systemName: group.allSelected ? "checkmark.square.fill" :
                          (group.selected > 0 ? "minus.square.fill" : "square"))
                        .imageScale(.large)
                }
                .buttonStyle(.borderless)
                .disabled(!group.canToggle)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text("\(group.selected) of \(group.eligible) selected"))
                .help(group.files.contains { appState.appInfo.reviewReasons[$0] != nil }
                      ? "Toggle verified items in this category"
                      : (group.allSelected ? "Deselect all files in this category" : "Select all files in this category"))

                // Keep the disclosure and bulk actions separate so a checkbox
                // click never bubbles up to a second collapse gesture.
                Button(action: onToggleExpand) {
                    HStack(spacing: 8) {
                        Image(systemName: group.isExpanded ? "chevron.down" : "chevron.forward")
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                            .accessibilityHidden(true)
                        Label(title, systemImage: group.category.icon)
                        Text(group.files.count, format: .number)
                            .monospacedDigit()
                            .foregroundStyle(ThemeColors.metadataLabel)
                        Spacer(minLength: 4)
                        Text(verbatim: appState.appInfo.displaySize(of: group.files))
                            .monospacedDigit()
                    }
                    .contentShape(Rectangle())
                }
                .font(.headline)
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(group.isExpanded ? Text("Expanded") : Text("Collapsed"))
            }
            .padding(.vertical, 8)

            // Files in category (only if expanded)
            if group.isExpanded {
                LazyVStack(spacing: 0) {
                    ForEach(Array(group.files.enumerated()), id: \.element) { index, path in
                        VStack(spacing: 0) {
                            FileDetailsItem(
                                path: path,
                                removeAssociation: removeAssociation,
                                isSelected: fileItemBinding(path)
                            )
                            .padding(.leading, 35) // Indent files under category

                            if index < group.files.count - 1 {
                                Divider()
                                    .padding(.leading, 35)
                            }
                        }
                    }
                }
            }
        }
    }
}
