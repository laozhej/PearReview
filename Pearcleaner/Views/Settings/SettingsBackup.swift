// Personal Pear Review additions. Distributed under LICENSE.md.
// Modified for the personal Pear Review build on 2026-12-29.

import Foundation

/// Preserve the original flat JSON format. Structured preferences travel as
/// JSON objects or arrays, never as untyped data blobs or file paths.
struct SettingsBackup {
    let pageIDs: Set<Int>
    let sensitivities: Set<Int>
    let appSortOptions: Set<Int>
    let fileSortOptions: Set<String>
    let updateCategories: Set<String>

    static let byteLimit = 1_000_000
    private static let startup = "settings.interface.startupView"
    private static let hidden = "settings.interface.hiddenPages"

    struct Preview {
        let values: [String: Any]
        let entryCount: Int
    }

    enum Problem: LocalizedError {
        case invalidFile, invalidValues, empty

        var errorDescription: String? {
            switch self {
            case .invalidFile: String(localized: "Choose a Pear Review JSON file up to 1 MB.")
            case .invalidValues: String(localized: "Some settings have invalid values.")
            case .empty: String(localized: "No supported settings were found.")
            }
        }
    }

    static func readFile(_ url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size > 0, size <= byteLimit else {
            throw Problem.invalidFile
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: byteLimit + 1), data.count == size else { throw Problem.invalidFile }
        return data
    }

    func export(_ preferences: [String: Any]) throws -> Data {
        let values = try validated(preferences, current: [:])
        let json = try values.mapValues { value -> Any in
            guard let data = value as? Data else { return value }
            return try JSONSerialization.jsonObject(with: data)
        }
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        guard data.count <= Self.byteLimit else { throw Problem.invalidValues }
        return data
    }

    func preview(_ data: Data, current: [String: Any] = [:]) throws -> Preview {
        guard data.count <= Self.byteLimit,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Problem.invalidFile
        }
        return Preview(values: try validated(json, current: current), entryCount: json.count)
    }

    private func validated(_ input: [String: Any], current: [String: Any]) throws -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in input {
            // Empty Data is the default for several @AppStorage fields.
            if let data = value as? Data, data.isEmpty { continue }
            result[key] = try checked(value, for: key)
        }
        guard !result.isEmpty else { throw Problem.empty }

        // An older backup can contain only one half of this pair. Check the
        // proposed result without changing any preferences during review.
        if result[Self.hidden] != nil || result[Self.startup] != nil {
            let startup = (result[Self.startup] ?? current[Self.startup]) as? Int ?? 0
            if let data = (result[Self.hidden] ?? current[Self.hidden]) as? Data,
               let hidden = try? JSONDecoder().decode(Set<Int>.self, from: data),
               hidden.contains(startup) { throw Problem.invalidValues }
        }
        return result
    }

    /// Unknown keys are ignored, even in the settings.* namespace. A known
    /// key with an invalid value rejects the entire import before confirmation.
    private func checked(_ value: Any, for key: String) throws -> Any? {
        switch key {
        case "settings.general.brew", "settings.general.confirmAlert", "settings.general.oneshot",
             "settings.general.glass", "settings.general.spotlight", "settings.general.searchTextContent",
             "settings.interface.animationEnabled", "settings.interface.badgeOverlaysEnabled",
             "settings.interface.details", "settings.interface.greetingEnabled", "settings.interface.minimalist",
             "settings.interface.multiSelect", "settings.interface.scrollIndicators",
             "settings.interface.userAppsExpanded", "settings.interface.systemAppsExpanded",
             "settings.brew.showOnlyInstalledOnRequest", "settings.files.showSidebarOnLoad",
             "settings.lipo.filterMinSavings", "settings.lipo.showZeroPercentSavings",
             "settings.updater.loadOnStartup":
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                throw Problem.invalidValues
            }
            return number.boolValue
        case Self.startup, "settings.general.searchSensitivity", "settings.general.selectedSortAppsList":
            let options = key == Self.startup ? pageIDs :
                (key == "settings.general.searchSensitivity" ? sensitivities : appSortOptions)
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let integer = value as? Int, options.contains(integer) else { throw Problem.invalidValues }
            return integer
        case "settings.general.glassEffect":
            guard let text = value as? String, ["Regular", "Clear"].contains(text) else { throw Problem.invalidValues }
        case "settings.general.selectedSort":
            guard let text = value as? String, fileSortOptions.contains(text) else { throw Problem.invalidValues }
        case "settings.interface.appListLayout":
            guard let text = value as? String, AppListLayout(rawValue: text) != nil else { throw Problem.invalidValues }
        case "settings.interface.fileListViewMode", "settings.interface.zombieListViewMode":
            guard let text = value as? String, ["Simple", "Categorized"].contains(text) else { throw Problem.invalidValues }
        case "settings.interface.customDarkColors", "settings.interface.customLightColors":
            guard let text = value as? String, Self.validPalette(text) else { throw Problem.invalidValues }
        case "settings.general.sudoCacheTimeout":
            return try encoded(value, as: SudoCacheTimeout.self) { SudoCacheTimeout.range.contains($0.value) }
        case Self.hidden:
            return try encoded(value, as: Set<Int>.self) { $0.isStrictSubset(of: pageIDs) }
        case "settings.updater.collapsedCategories":
            return try encoded(value, as: Set<String>.self) { $0.isSubset(of: updateCategories) }
        case "settings.updater.sources":
            return try encoded(value, as: UpdaterSourcesSettings.self)
        case "settings.updater.display":
            return try encoded(value, as: UpdaterDisplaySettings.self)
        default:
            return nil
        }
        return value
    }

    private func encoded<T: Codable>(_ value: Any, as type: T.Type, valid: (T) -> Bool = { _ in true }) throws -> Data {
        let data: Data
        if let stored = value as? Data {
            data = stored
        } else {
            guard JSONSerialization.isValidJSONObject(value) else { throw Problem.invalidValues }
            data = try JSONSerialization.data(withJSONObject: value)
        }
        guard data.count <= Self.byteLimit, let decoded = try? JSONDecoder().decode(type, from: data),
              valid(decoded) else { throw Problem.invalidValues }
        // Re-encode from the model so unknown nested properties cannot enter defaults.
        return try JSONEncoder().encode(decoded)
    }

    private static func validPalette(_ text: String) -> Bool {
        if text.isEmpty { return true }
        guard text.utf8.count <= 128 else { return false }
        let colors = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return colors.count == 5 && colors.allSatisfy {
            $0.count == 7 && $0.first == "#" && $0.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }
        }
    }
}
