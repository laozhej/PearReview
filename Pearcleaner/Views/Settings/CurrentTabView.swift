// Personal Pear Review additions. Distributed under LICENSE.md.
// Extracted from AppState.swift by Alin Lupascu. Modified on 2026-12-30.

import Foundation

enum CurrentTabView: Int, CaseIterable {
    case general
    case interface
    case folders
    case update
    case about

    var title: String { String(localized: titleResource) }

    var titleResource: LocalizedStringResource {
        switch self {
        case .general: "General"
        case .interface: "Interface"
        case .folders: "Folders"
        case .update: "Update"
        case .about: "About"
        }
    }
}
