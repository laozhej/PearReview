// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-30.

import Foundation

/// The same label identifies a control in its form and in sidebar search.
/// Results are navigation targets only. Searching never writes a preference.
enum SettingsItem: CaseIterable, Identifiable {
    case homebrew, confirmations, closeAfterUninstall
    case sensitivity, logContent, sentinel, finder, commandLine, permissions
    case animations, scrollBars, compact, checkboxes, profile, status, startup, theme
    case applicationFolders, exclusions
    case appUpdates
    case version, licenses, translations, preferences

    var id: Self { self }

    private var details: (tab: CurrentTabView, label: LocalizedStringResource) {
        switch self {
        case .homebrew: (.general, "Offer Homebrew uninstall")
        case .confirmations: (.general, "Confirmation alerts")
        case .closeAfterUninstall: (.general, "Close after uninstall")
        case .sensitivity: (.general, "Search Sensitivity")
        case .logContent: (.general, "Search log contents for the app ID")
        case .sentinel: (.general, "Detect when apps are moved to Trash")
        case .finder: (.general, "Enable context menu extension for Finder")
        case .commandLine: (.general, "Pear Review CLI support")
        case .permissions: (.general, "Permission Status")
        case .animations: (.interface, "Transition animations")
        case .scrollBars: (.interface, "Use system scroll bars")
        case .compact: (.interface, "Compact app list")
        case .checkboxes: (.interface, "Show app checkboxes")
        case .profile: (.interface, "Show name and photo")
        case .status: (.interface, "Show status messages")
        case .startup: (.interface, "Startup view & page visibility")
        case .theme: (.interface, "Theme")
        case .applicationFolders: (.folders, "Search these folders for applications")
        case .exclusions: (.folders, "Exclude these files and folders")
        case .appUpdates: (.update, "Load app updates on startup")
        case .version: (.about, "Version")
        case .licenses: (.about, "Licenses and notices")
        case .translations: (.about, "Translation")
        case .preferences: (.about, "Preferences")
        }
    }

    var tab: CurrentTabView { details.tab }
    var title: String { String(localized: details.label) }

    private var related: [LocalizedStringResource] {
        switch self {
        case .sensitivity: ["Strict", "Enhanced", "Deep", "Search for related files"]
        case .sentinel: ["System Integration", "Sentinel Monitor"]
        case .finder: ["System Integration", "Finder Extension"]
        case .commandLine: ["System Integration", "Command Line"]
        case .permissions: ["Permissions", "Full Disk Access"]
        case .animations, .scrollBars, .compact, .checkboxes, .profile, .status: ["Appearance"]
        case .startup: ["Appearance", "Set as startup page", "Show page", "Hide page"]
        case .theme: ["Color String", "Primary background", "Secondary background", "Primary text", "Secondary text",
                      "Accent", "Reset Current Appearance", "Reset Both Appearances"]
        case .applicationFolders: ["Application Folder", "Add folder", "Unlock to remove default paths", "Lock to restore default paths"]
        case .exclusions: ["Path / Keyword", "Orphans", "Exclude from orphaned file search", "Exclude from app file search"]
        case .version: ["Based on Pearcleaner by Alin Lupascu", "Upstream Repository"]
        case .licenses: ["License", "Apache 2.0", "Commons Clause", "AlinFoundation", "Swift Argument Parser", "Sparkle"]
        case .preferences: ["Reset Settings", "Import", "Export"]
        default: []
        }
    }

    /// Only index static control labels. A search never reads the user's paths,
    /// keywords or diagnostics. The bundle can also be supplied by a test target.
    struct SearchIndex {
        private let entries: [(SettingsItem, String)]

        init(bundle: Bundle = .main) {
            let available = bundle.localizations
            let chinese = available.filter { $0 == "zh" || $0.hasPrefix("zh-") }
            // A resource bundle can inherit the host's fallback language.
            let preferred = Bundle.preferredLocalizations(from: available, forPreferences: Locale.preferredLanguages)
            let languages = Set(preferred + chinese + ["en"]).subtracting(bundle.preferredLocalizations.prefix(1))
            // Resolve each extra localization once, not on every label or keystroke.
            let resources = [bundle] + languages.compactMap { language in
                bundle.url(forResource: language, withExtension: "lproj").flatMap(Bundle.init(url:))
            }
            var cache: [String: String] = [:]

            func aliases(_ label: LocalizedStringResource) -> String {
                if let cached = cache[label.key] { return cached }
                var terms: Set<String> = [label.key]
                for resource in resources {
                    terms.insert(resource.localizedString(forKey: label.key, value: nil, table: label.table))
                }
                let result = Self.fold(terms.joined(separator: " "))
                cache[label.key] = result
                return result
            }

            entries = SettingsItem.allCases.map { item in
                let labels = [item.details.label, item.tab.titleResource] + item.related
                return (item, labels.map(aliases).joined(separator: " "))
            }
        }

        private static func fold(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                         locale: Locale(identifier: "en_US_POSIX"))
        }

        func matches(_ query: String, deepSearch: Bool) -> [SettingsItem] {
            let tokens = Self.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
            guard !tokens.isEmpty else { return [] }
            return entries.compactMap { item, text in
                guard item != .logContent || deepSearch else { return nil }
                return tokens.allSatisfy { text.contains($0) } ? item : nil
            }
        }
    }

    private static let index = SearchIndex()

    static func matches(_ query: String, deepSearch: Bool) -> [Self] {
        index.matches(query, deepSearch: deepSearch)
    }
}
