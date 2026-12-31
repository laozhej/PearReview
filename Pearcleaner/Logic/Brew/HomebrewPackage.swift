// Modified for the personal Pear Review build on 2026-12-29.
//
//  HomebrewPackage.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 10/01/25.
//

import Foundation

/// Homebrew installs formulae and casks into separate namespaces. A tap-qualified
/// name still resolves to the short token on disk, but must stay intact in commands.
struct HomebrewPackageID: Hashable, Sendable {
    let name: String
    let isCask: Bool

    init(name: String, isCask: Bool) {
        self.name = name.lastIndex(of: "/").map { String(name[name.index(after: $0)...]) } ?? name
        self.isCask = isCask
    }

    var installDirectory: String { isCask ? "Caskroom" : "Cellar" }

    // The updater stores both package kinds in AppInfo.cask and assigns formulae
    // a synthetic bundle identifier. Compare the entire identifier, not a prefix.
    static func formulaBundleIdentifier(_ name: String) -> String { "com.homebrew.formula.\(name)" }

    static func isCaskForUpdate(name: String, bundleIdentifier: String) -> Bool {
        bundleIdentifier != formulaBundleIdentifier(name)
    }

    enum Operation: String { case upgrade, uninstall, info }

    static func arguments(_ operation: Operation, name: String, cask: Bool, options: [String] = []) -> [String]? {
        guard HomebrewCatalog.validName(name, allowTap: true) else { return nil }
        return [operation.rawValue, cask ? "--cask" : "--formula"] + options + [name]
    }
}

/// Old versions can remain in Cellar or Caskroom after an upgrade.
enum HomebrewReceipts {
    static func latestFormulaVersion(_ versions: [String]) -> String? {
        versions.filter { !$0.hasPrefix(".") }.max { $0.compare($1, options: .numeric) == .orderedAscending }
    }

    static func newestCaskRecord(_ paths: [String]) -> String? {
        // .metadata/<version>/<timestamp>/Casks/<token>.{json,rb}
        // Prefer the newest installation, including a deliberate downgrade.
        func timestamp(_ path: String) -> String {
            String(path.split(separator: "/").dropLast(2).last ?? "")
        }
        return paths.filter { $0.hasSuffix(".json") || $0.hasSuffix(".rb") }.max {
            let lhs = timestamp($0), rhs = timestamp($1)
            if lhs == rhs { return $0 > $1 } // Prefer JSON when both formats exist.
            return lhs.compare(rhs, options: .numeric) == .orderedAscending
        }
    }
}

// MARK: - Legacy Model (for search/list views)

struct HomebrewSearchResult: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let isCask: Bool
    var packageID: HomebrewPackageID { HomebrewPackageID(name: name, isCask: isCask) }
    let displayName: String?  // Human-readable app name (e.g., "FreeMacSoft AppCleaner" instead of "appcleaner")
    let description: String?
    let homepage: String?
    let license: String?
    let version: String?
    let dependencies: [String]?
    let caveats: String?

    // Common fields (from JWS)
    let tap: String?
    let fullName: String?
    let isDeprecated: Bool
    let deprecationReason: String?
    let deprecationDate: String?
    let isDisabled: Bool
    let disableDate: String?
    let disableReason: String?
    let conflictsWith: [String]?
    let conflictsWithReasons: [String]?

    // Formula-specific fields (from JWS)
    let isBottled: Bool?
    let isKegOnly: Bool?
    let kegOnlyReason: String?
    let buildDependencies: [String]?
    let optionalDependencies: [String]?
    let recommendedDependencies: [String]?
    let usesFromMacos: [String]?
    let aliases: [String]?
    let versionedFormulae: [String]?
    let requirements: String?

    // Cask-specific fields (from JWS)
    let caskName: [String]?
    let autoUpdates: Bool?
    let artifacts: [String]?
    let url: String?
    let appcast: String?
}

extension HomebrewSearchResult {
    static func summary(name: String, isCask: Bool, displayName: String?, description: String?,
                        version: String?, tap: String? = nil) -> Self {
        Self(name: name, isCask: isCask, displayName: displayName, description: description, homepage: nil, license: nil,
             version: version, dependencies: nil, caveats: nil, tap: tap, fullName: nil,
             isDeprecated: false, deprecationReason: nil, deprecationDate: nil, isDisabled: false,
             disableDate: nil, disableReason: nil, conflictsWith: nil, conflictsWithReasons: nil,
             isBottled: nil, isKegOnly: nil, kegOnlyReason: nil, buildDependencies: nil,
             optionalDependencies: nil, recommendedDependencies: nil, usesFromMacos: nil,
             aliases: nil, versionedFormulae: nil, requirements: nil, caskName: nil,
             autoUpdates: nil, artifacts: nil, url: nil, appcast: nil)
    }
}

// MARK: - Type-Safe Package Details Models

/// Enum wrapper for type-safe package details
enum PackageDetailsType {
    case formula(FormulaDetails)
    case cask(CaskDetails)

    var name: String {
        switch self {
        case .formula(let details): return details.name
        case .cask(let details): return details.name
        }
    }

    var isCask: Bool {
        switch self {
        case .formula: return false
        case .cask: return true
        }
    }
}

/// Base protocol with fields common to both formulae and casks
protocol HomebrewPackageDetails {
    var name: String { get }
    var description: String? { get }
    var homepage: String? { get }
    var license: String? { get }
    var version: String? { get }
    var dependencies: [String]? { get }
    var caveats: String? { get }
    var tap: String? { get }
    var fullName: String? { get }
    var isDeprecated: Bool { get }
    var deprecationReason: String? { get }
    var deprecationDate: String? { get }
    var isDisabled: Bool { get }
    var disableDate: String? { get }
    var disableReason: String? { get }
    var conflictsWith: [String]? { get }
    var conflictsWithReasons: [String]? { get }
}

/// Formula-specific package details
struct FormulaDetails: HomebrewPackageDetails {
    // Common fields
    let name: String
    let description: String?
    let homepage: String?
    let license: String?
    let version: String?
    let dependencies: [String]?
    let caveats: String?
    let tap: String?
    let fullName: String?
    let isDeprecated: Bool
    let deprecationReason: String?
    let deprecationDate: String?
    let isDisabled: Bool
    let disableDate: String?
    let disableReason: String?
    let conflictsWith: [String]?
    let conflictsWithReasons: [String]?

    // Formula-specific fields
    let isBottled: Bool?
    let isKegOnly: Bool?
    let kegOnlyReason: String?
    let buildDependencies: [String]?
    let optionalDependencies: [String]?
    let recommendedDependencies: [String]?
    let usesFromMacos: [String]?
    let aliases: [String]?
    let versionedFormulae: [String]?
    let requirements: String?
    let service: ServiceInfo?

    // Replacement suggestions
    let deprecationReplacementFormula: String?
    let deprecationReplacementCask: String?
    let disableReplacementFormula: String?
    let disableReplacementCask: String?
}

/// Cask-specific package details
struct CaskDetails: HomebrewPackageDetails {
    // Common fields
    let name: String
    let description: String?
    let homepage: String?
    let license: String?
    let version: String?
    let dependencies: [String]?
    let caveats: String?
    let tap: String?
    let fullName: String?
    let isDeprecated: Bool
    let deprecationReason: String?
    let deprecationDate: String?
    let isDisabled: Bool
    let disableDate: String?
    let disableReason: String?
    let conflictsWith: [String]?
    let conflictsWithReasons: [String]?

    // Cask-specific fields
    let caskName: [String]?
    let autoUpdates: Bool?
    let artifacts: [String]?
    let url: String?
    let appcast: String?
    let minimumMacOSVersion: String?
    let architectureRequirement: ArchRequirement?
    let bundleVersion: String?         // CFBundleVersion from API (e.g., "7390.122" or "446000104")
    let bundleShortVersion: String?    // CFBundleShortVersionString from API

    // Replacement suggestions
    let deprecationReplacementFormula: String?
    let deprecationReplacementCask: String?
    let disableReplacementFormula: String?
    let disableReplacementCask: String?
}

/// Service/daemon information for formulae
struct ServiceInfo {
    let run: [String]?  // Command array
    let runType: String?  // immediate, interval, cron, etc.
    let workingDir: String?
    let keepAlive: Bool?
}

/// Architecture requirement for casks
enum ArchRequirement: String {
    case intel = "x86_64"
    case arm = "arm64"
    case universal = "universal"

    var displayName: String {
        switch self {
        case .intel: return "Intel only"
        case .arm: return "Apple Silicon only"
        case .universal: return "Universal (Intel & Apple Silicon)"
        }
    }
}

struct HomebrewAnalytics {
    let install30d: Int?
    let install90d: Int?
    let install365d: Int?
}

// Lightweight model for installed packages list (only name + description + version displayed)
struct HomebrewOutdatedPackage {
    let name: String
    let installedVersion: String
    let availableVersion: String
    let isPinned: Bool
    let isCask: Bool

    static func index(_ packages: [Self]) -> [HomebrewPackageID: OutdatedVersionInfo] {
        // Multiple receipts can identify the same package. Keep one entry per kind.
        var versions: [HomebrewPackageID: OutdatedVersionInfo] = [:]
        for package in packages {
            let id = HomebrewPackageID(name: package.name, isCask: package.isCask)
            versions[id] = OutdatedVersionInfo(
                installed: id.isCask ? package.installedVersion.stripBrewRevisionSuffix() : package.installedVersion,
                available: id.isCask ? package.availableVersion.stripBrewRevisionSuffix() : package.availableVersion
            )
        }
        return versions
    }
}

struct OutdatedVersionInfo: Equatable, Hashable {
    let installed: String
    let available: String
}

extension String {
    /// Strip all Homebrew revision suffixes and metadata from version string
    /// Used for both directory scan and API comparison to ensure consistent version matching
    /// Handles all common patterns: underscores, hyphens, commas, plus signs
    ///
    /// Keeps only alphanumeric characters and periods - strips from first suffix marker onward
    /// Then trims trailing non-alphanumeric characters (periods, etc.)
    ///
    /// Valid characters: digits (0-9), letters (a-z, A-Z), periods (.)
    /// Suffix markers: anything else (comma, plus, underscore, hyphen, etc.)
    ///
    /// Examples:
    ///   - "0.14.1,fc796f5b" → "0.14.1"
    ///   - "4.1.0+8404-main" → "4.1.0"
    ///   - "2.14.1_1" → "2.14.1"
    ///   - "8.27.2-4" → "8.27.2"
    ///   - "141.0.7390.122-1.1" → "141.0.7390.122"
    ///   - "1.0b5" → "1.0b5" (letters preserved)
    ///   - "1.2.3a" → "1.2.3a" (pre-release preserved)
    ///   - "v1.2.3" → "v1.2.3" (prefix preserved)
    ///   - "1.2." → "1.2" (trailing period removed)
    func stripBrewRevisionSuffix() -> String {
        var result = self

        // Find first character that's not alphanumeric or period (suffix marker)
        if let firstSuffixIndex = result.firstIndex(where: { !$0.isLetter && !$0.isNumber && $0 != "." }) {
            result = String(result[..<firstSuffixIndex])
        }

        // Trim any trailing periods or other non-alphanumeric characters
        while let last = result.last, !last.isLetter && !last.isNumber {
            result.removeLast()
        }

        return result
    }
}

struct InstalledPackage: Identifiable, Equatable, Hashable {
    var packageID: HomebrewPackageID { HomebrewPackageID(name: name, isCask: isCask) }
    let id = UUID()
    let name: String
    let displayName: String?  // Human-readable app name from Ruby file (e.g., "Battery Toolkit" for casks, nil for formulae)
    let description: String?
    let version: String?
    let isCask: Bool
    var isPinned: Bool
    let tap: String?        // e.g., "homebrew/core", "mhaeuser/mhaeuser"
    let tapRbPath: String?  // Cached path to tap's .rb file for version checking
    let installedOnRequest: Bool  // True if user explicitly installed (not as dependency) - formulae only, always true for casks
    var size: String?       // Human-readable size (e.g., "15 MB") - calculated lazily
    var sizeBytes: Int64?   // Size in bytes for sorting - calculated lazily

    static func == (lhs: InstalledPackage, rhs: InstalledPackage) -> Bool {
        return lhs.name == rhs.name && lhs.isCask == rhs.isCask
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(isCask)
    }
}

struct HomebrewPackageInfo: Identifiable, Equatable, Hashable {
    let id = UUID()
    let name: String
    let isCask: Bool
    let installedOn: Date?
    let versions: [String]
    let sizeInBytes: Int64?
    let isPinned: Bool
    let isOutdated: Bool
    let description: String?
    let homepage: String?
    let tap: String?
    let installedPath: String?  // Cellar path for formulae, Caskroom path for casks
    let fileCount: Int?  // Number of files in installation

    var displayVersion: String {
        return versions.joined(separator: ", ")
    }

    func formattedInstallDate(date: Date) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "d MMM y (E), HH:mm"
        return dateFormatter.string(from: date)
    }

    func formattedSize(size: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowsNonnumericFormatting = false
        formatter.countStyle = .file
        return formatter.string(fromByteCount: size)
    }

    static func == (lhs: HomebrewPackageInfo, rhs: HomebrewPackageInfo) -> Bool {
        return lhs.name == rhs.name && lhs.isCask == rhs.isCask
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(isCask)
    }

    // Full initializer (for backward compatibility with old loadInstalledPackages)
    init(
        name: String,
        isCask: Bool,
        installedOn: Date?,
        versions: [String],
        sizeInBytes: Int64?,
        isPinned: Bool,
        isOutdated: Bool,
        description: String?,
        homepage: String?,
        tap: String?,
        installedPath: String?,
        fileCount: Int?
    ) {
        self.name = name
        self.isCask = isCask
        self.installedOn = installedOn
        self.versions = versions
        self.sizeInBytes = sizeInBytes
        self.isPinned = isPinned
        self.isOutdated = isOutdated
        self.description = description
        self.homepage = homepage
        self.tap = tap
        self.installedPath = installedPath
        self.fileCount = fileCount
    }

}
