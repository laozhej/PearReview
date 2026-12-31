// Modified for the personal Pear Review build: macOS 27 compatibility.
//
//  AppInfoFetch.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 3/20/24.
//

import Foundation
import SwiftUI
import AlinFoundation

// MARK: - Helper Functions

/// Read Info.plist directly from disk without using Bundle cache
/// This is useful when Bundle(url:) returns nil due to macOS not yet indexing a newly installed app
private func readInfoPlistDirect(at appPath: URL) -> [String: Any]? {
    let info = appPath.appendingPathComponent("Contents/Info.plist", isDirectory: false)
    return try? ScanPath.propertyList(info) ?? ScanPath.propertyList(appPath.appendingPathComponent("Info.plist", isDirectory: false))
}

// Metadata-based AppInfo Fetcher Class
class MetadataAppInfoFetcher {
    static func getAppInfo(fromMetadata metadata: [String: Any], atPath path: URL) -> AppInfo? {
        // Extract metadata attributes for known fields
        var displayName = metadata["kMDItemDisplayName"] as? String ?? ""
        displayName = displayName.replacingOccurrences(of: ".app", with: "")
        let fsName = metadata["kMDItemFSName"] as? String ?? path.lastPathComponent
        let appName = displayName.isEmpty ? fsName : displayName

        let bundleIdentifier = metadata["kMDItemCFBundleIdentifier"] as? String ?? ""

        // Get version and build number directly from bundle Info.plist instead of metadata (always up-to-date)
        let (version, buildNumber): (String, String?) = {
            // Read the current plist so replacing an app at the same path is visible immediately.
            let values = readInfoPlistDirect(at: path) ?? Bundle(url: path)?.infoDictionary
            let version = values?["CFBundleShortVersionString"] as? String ?? ""
            let build = values?["CFBundleVersion"] as? String ?? ""
            return version.isEmpty ? (build, nil) : (version, build)
        }()

        // Size
        let logicalSize = metadata["kMDItemLogicalSize"] as? Int64 ?? 0

        // Extract optional date fields early so we can pass them to fallback if needed
        let creationDate = metadata["kMDItemFSCreationDate"] as? Date
        let contentChangeDate = metadata["kMDItemFSContentChangeDate"] as? Date
        let lastUsedDate = metadata["kMDItemLastUsedDate"] as? Date
        let dateAdded = metadata["kMDItemDateAdded"] as? Date

        // Check if any of the critical fields are missing or invalid
        // Note: Size can be 0 for some apps where Spotlight hasn't indexed size yet, so only require core identifiers
        if appName.isEmpty || bundleIdentifier.isEmpty || version.isEmpty {
            // Fallback to the regular AppInfoFetcher for this app, but preserve dates we extracted from metadata
            return AppInfoFetcher.getAppInfo(atPath: path, dates: (creationDate, contentChangeDate, lastUsedDate, dateAdded))
        }

        // Determine architecture type
        let arch = checkAppBundleArchitecture(at: path.path)

        // Use similar helper functions as `AppInfoFetcher` for attributes not found in metadata
        let wrapped = AppInfoFetcher.isDirectoryWrapped(path: path)
        let appIcon = AppInfoUtils.fetchAppIcon(for: path, wrapped: wrapped, md: true)
        let webApp = AppInfoUtils.isWebApp(appPath: path)
        let system = !path.path.contains(NSHomeDirectory())

        // Get cask metadata (includes cask name and auto_updates flag)
        // Pass both display name, path, and bundle ID to handle various matching scenarios
        let caskInfo = getCaskInfo(for: appName, appPath: path, bundleId: bundleIdentifier)
        let cask = caskInfo?.caskName
        let autoUpdates = caskInfo?.autoUpdates

        // Get entitlements for the app
        let (entitlements, teamIdentifier) = signingDetails(for: path)

        // Detect update sources (done at load time for performance)
        let bundle = Bundle(url: path)
        let hasSparkle = AppCategoryDetector.checkForSparkle(bundle: bundle, infoDict: bundle?.infoDictionary)
        let isAppStore = AppCategoryDetector.checkForAppStore(bundle: bundle, path: path, wrapped: wrapped)

        // Extract App Store adamID from metadata (if available)
        let adamID: UInt64? = {
            if let adamValue = metadata["kMDItemAppStoreAdamID"] {
                // Handle NSNumber conversion
                if let number = adamValue as? NSNumber {
                    return number.uint64Value
                }
                // Handle direct UInt64
                if let uint = adamValue as? UInt64 {
                    return uint
                }
            }
            return nil
        }()

        return AppInfo(id: UUID(), path: path, bundleIdentifier: bundleIdentifier, appName: appName,
                       appVersion: version, appBuildNumber: buildNumber, appIcon: appIcon, webApp: webApp, wrapped: wrapped, system: system,
                       arch: arch, cask: cask, steam: false, hasSparkle: hasSparkle, isAppStore: isAppStore, adamID: adamID, autoUpdates: autoUpdates, bundleSize: logicalSize, fileSize: [:],
                       fileIcon: [:], creationDate: creationDate, contentChangeDate: contentChangeDate, lastUsedDate: lastUsedDate, dateAdded: dateAdded, entitlements: entitlements, teamIdentifier: teamIdentifier)
    }

    // MARK: - Phase 1: Fast Loading with AppInfoMini

    /// Fast lightweight app info loading for initial display
    /// Skips expensive operations: arch detection, entitlements, cask lookup, team identifier
    /// Defers size calculation until the background upgrade.
    static func getAppInfoMini(fromMetadata metadata: [String: Any], atPath path: URL) -> AppInfoMini? {
        if AppInfoFetcher.isDirectoryWrapped(path: path) {
            return AppInfoFetcher.getAppInfo(atPath: path)?.toMini()
        }
        let info = readInfoPlistDirect(at: path) ?? Bundle(url: path)?.infoDictionary ?? [:]
        guard let identity = AppBundleIdentity(info: info, metadata: metadata, path: path) else {
            // Keep the existing handlers for nonstandard app launchers.
            return AppInfoFetcher.getAppInfo(atPath: path)?.toMini()
        }
        let appName = identity.name
        let bundleIdentifier = identity.bundleIdentifier
        let version = identity.version

        // SwiftUI resizes this workspace icon when the row becomes visible.
        // Wrapping each icon in a drawing handler costs a main-queue round trip.
        let appIcon = getIconForFileOrFolderNS(atPath: path)

        // Determine if system app
        let system = !path.path.contains(NSHomeDirectory())

        // Prefer an existing index value and defer missing sizes to phase 2.
        let bundleSize: Int64 = {
            // Try mdls metadata first (fast)
            if let mdlsSize = metadata["kMDItemLogicalSize"] as? Int64, mdlsSize > 0 {
                return mdlsSize
            }

            // Leave unknown size for the background upgrade.
            return 0  // The background upgrade calculates size without delaying discovery.
        }()

        // Extract date fields from metadata
        let creationDate = metadata["kMDItemFSCreationDate"] as? Date
        let contentChangeDate = metadata["kMDItemFSContentChangeDate"] as? Date
        let lastUsedDate = metadata["kMDItemLastUsedDate"] as? Date
        let dateAdded = metadata["kMDItemDateAdded"] as? Date

        return AppInfoMini(
            id: UUID(),
            path: path,
            bundleIdentifier: bundleIdentifier,
            appName: appName,
            appVersion: version,
            appIcon: appIcon,
            system: system,
            bundleSize: bundleSize,
            creationDate: creationDate,
            contentChangeDate: contentChangeDate,
            lastUsedDate: lastUsedDate,
            dateAdded: dateAdded
        )
    }

    // MARK: - Phase 2: Upgrade to Full AppInfo

    /// Upgrade AppInfoMini to full AppInfo with all expensive properties
    /// Runs expensive operations: arch, entitlements, cask lookup, team identifier
    static func upgradeToFullAppInfo(
        mini: AppInfoMini, metadata: [String: Any], measureSize: Bool = true,
        cancellation: Progress? = nil, sizeWork: FileTreeSize.Work = .appList
    ) -> AppInfo {
        let path = mini.path

        // Get bundle for further inspection
        let bundle = Bundle(url: path)
        let infoDict = readInfoPlistDirect(at: path) ?? bundle?.infoDictionary

        // NOW do the expensive operations that were skipped in Phase 1

        // Architecture detection (expensive: reads Mach-O binary headers)
        let arch = checkAppBundleArchitecture(at: path.path)

        let (entitlements, teamIdentifier) = signingDetails(for: path)

        // Cask lookup (expensive: first-time builds entire lookup table)
        let caskInfo = getCaskInfo(for: mini.appName, appPath: path, bundleId: mini.bundleIdentifier)
        let cask = caskInfo?.caskName
        let autoUpdates = caskInfo?.autoUpdates

        // Detect app properties
        let wrapped = mini.wrapped
        let target = AppBundleIdentity.target(for: path, wrapped: wrapped)
        let webApp = AppInfoUtils.isWebApp(info: infoDict)

        // Detect update sources
        let hasSparkle = AppCategoryDetector.checkForSparkle(bundle: bundle, infoDict: infoDict)
        let isAppStore = AppCategoryDetector.checkForAppStore(bundle: bundle, path: path, wrapped: wrapped)

        // Get build number
        let appBuildNumber: String? = {
            if let dict = infoDict {
                let shortVersion = dict["CFBundleShortVersionString"] as? String ?? ""
                let buildVer = dict["CFBundleVersion"] as? String ?? ""
                return shortVersion.isEmpty ? nil : buildVer
            }
            return nil
        }()

        // Fallback launchers have already been classified before conversion to a row.
        let steam = mini.steam

        // Restore the App Store identifier from background metadata.
        let adamID = (metadata["kMDItemAppStoreAdamID"] as? NSNumber)?.uint64Value

        return AppInfo(
            id: mini.id,
            path: mini.path,
            bundleIdentifier: mini.bundleIdentifier,
            appName: mini.appName,
            appVersion: mini.appVersion,
            appBuildNumber: appBuildNumber,
            appIcon: mini.appIcon,
            webApp: webApp,
            wrapped: wrapped,
            system: mini.system,
            arch: arch,                      // ✅ Phase 2 populated
            cask: cask,                      // ✅ Phase 2 populated
            steam: steam,
            hasSparkle: hasSparkle,          // ✅ Phase 2 populated
            isAppStore: isAppStore,          // ✅ Phase 2 populated
            adamID: adamID,
            autoUpdates: autoUpdates,
            bundleSize: !measureSize || mini.bundleSize > 0 ? mini.bundleSize
                : (FileTreeSize.measure(target, cancellation: cancellation, work: sizeWork)
                    ?? totalSizeOnDisk(for: [target], cancellation: cancellation)),
            lipoSavings: nil,
            fileSize: [:],                   // Populated when user selects app
            fileIcon: [:],                   // Populated when user selects app
            creationDate: mini.creationDate ?? (metadata["kMDItemFSCreationDate"] as? Date),
            contentChangeDate: mini.contentChangeDate ?? (metadata["kMDItemFSContentChangeDate"] as? Date),
            lastUsedDate: mini.lastUsedDate ?? (metadata["kMDItemLastUsedDate"] as? Date),
            dateAdded: mini.dateAdded ?? (metadata["kMDItemDateAdded"] as? Date),
            entitlements: entitlements,      // ✅ Phase 2 populated
            teamIdentifier: teamIdentifier   // ✅ Phase 2 populated
        )
    }
}


// MARK: - Update Source Detection Helpers

class AppCategoryDetector {
    /// Check if app has Sparkle update framework
    /// Detects Sparkle by checking for common Info.plist keys
    /// Excludes SetApp apps (they use Sparkle but are managed by SetApp)
    static func checkForSparkle(bundle: Bundle?, infoDict: [String: Any]?) -> Bool {
        guard let dict = infoDict ?? bundle?.infoDictionary else { return false }

        // Check for common Sparkle keys
        let hasSparkleKeys = dict["SUFeedURL"] != nil ||
               dict["SUFeedUrl"] != nil ||
               dict["SUPublicEDKey"] != nil ||
               dict["SUPublicDSAKeyFile"] != nil ||
               dict["SUEnableAutomaticChecks"] != nil

        // Exclude SetApp apps (they use Sparkle but are managed by SetApp)
        if hasSparkleKeys && isSetAppApp(bundle: bundle, infoDict: dict) {
            return false
        }

        return hasSparkleKeys
    }

    /// Check if app is a SetApp-managed app
    /// SetApp requires all apps to use the "-setapp" bundle ID suffix
    static func isSetAppApp(bundle: Bundle?, infoDict: [String: Any]?) -> Bool {
        // Try to get bundle ID from bundle first, then from infoDict
        if let bundleID = bundle?.bundleIdentifier ?? infoDict?["CFBundleIdentifier"] as? String {
            return bundleID.hasSuffix("-setapp")
        }
        return false
    }

    /// Check if app is from App Store
    /// Detects by checking for receipt or iTunes metadata
    static func checkForAppStore(bundle: Bundle?, path: URL, wrapped: Bool) -> Bool {
        // Check for wrapped iPad/iOS app first
        if wrapped {
            // Determine if path is wrapped or not
            // No wrapper: /Applications/App.app
            // With wrapper: /Applications/App.app/Wrapper/App.app
            let wrapperDir = path.appendingPathComponent("Wrapper")
            let isOuterWrapper = FileManager.default.fileExists(atPath: wrapperDir.path)

            // Use path directly if it's the outer wrapper, otherwise go up two levels to find it
            let outerWrapperPath = isOuterWrapper ? path : path.deletingLastPathComponent().deletingLastPathComponent()
            let iTunesMetadataPath = outerWrapperPath.appendingPathComponent("Wrapper/iTunesMetadata.plist").path

            if FileManager.default.fileExists(atPath: iTunesMetadataPath) {
                return true
            }
        }

        // Check for traditional Mac app receipt
        guard let receiptPath = bundle?.appStoreReceiptURL?.path else { return false }
        return FileManager.default.fileExists(atPath: receiptPath)
    }
}


class AppInfoUtils {
    /// Determines if the app is a web application by directly reading its `Info.plist` using the app path.
    static func isWebApp(appPath: URL) -> Bool {
        let infoPlistURL = appPath.appendingPathComponent("Contents/Info.plist")
        return isWebApp(info: NSDictionary(contentsOf: infoPlistURL) as? [String: Any])
    }

    /// Determines if the app is a web application based on its bundle.
    static func isWebApp(bundle: Bundle?) -> Bool {
        isWebApp(info: bundle?.infoDictionary)
    }

    static func isWebApp(info infoDict: [String: Any]?) -> Bool {
        guard let infoDict else { return false }
        return (infoDict["LSTemplateApplication"] as? Bool ?? false) ||
        (infoDict["CFBundleExecutable"] as? String == "app_mode_loader")
    }

    /// Fetch app icon.
    static func fetchAppIcon(for path: URL, wrapped: Bool, md: Bool = false) -> NSImage? {
        let iconPath = wrapped ? (md ? path : path.deletingLastPathComponent().deletingLastPathComponent()) : path
        guard let appIcon = getIconForFileOrFolderNS(atPath: iconPath) else {
            printOS("App Icon not found for app at path: \(path)")
            return nil
        }

        let targetSize = NSSize(width: 50, height: 50)

        // OPTIMIZATION: Pre-render icon with cached representation using modern API
        // This must run on main thread to avoid deadlock with AppKit initialization
        func createRenderedIcon() -> NSImage {
            return NSImage(size: targetSize, flipped: false) { rect in
                appIcon.draw(in: rect)
                return true
            }
        }

        if Thread.isMainThread {
            return createRenderedIcon()
        } else {
            return DispatchQueue.main.sync {
                createRenderedIcon()
            }
        }
    }
}



func getMDLSMetadata(for paths: [String]) -> [String: [String: Any]]? {
    let kMDItemLogicalSize: CFString = "kMDItemLogicalSize" as CFString
    let kMDItemPhysicalSize: CFString = "kMDItemPhysicalSize" as CFString
    let kMDItemAppStoreAdamID: CFString = "kMDItemAppStoreAdamID" as CFString

    // List of metadata attributes to fetch
    let attributes: [CFString] = [
        kMDItemFSCreationDate,
        kMDItemFSContentChangeDate,
        kMDItemLastUsedDate,
        kMDItemDateAdded,
        kMDItemDisplayName,
        kMDItemCFBundleIdentifier,
        kMDItemFSName,
        kMDItemLogicalSize,
        kMDItemPhysicalSize,
        kMDItemAppStoreAdamID
    ]

    // OPTIMIZATION: Process in parallel chunks
    let chunks = createOptimalChunks(from: paths, minChunkSize: 15, maxChunkSize: 50)
    let queue = DispatchQueue(label: "com.pearcleaner.metadata", qos: .userInitiated, attributes: .concurrent)
    let group = DispatchGroup()

    var allResults: [String: [String: Any]] = [:]
    let resultsQueue = DispatchQueue(label: "com.pearcleaner.metadata.results")

    for chunk in chunks {
        group.enter()
        queue.async {
            autoreleasepool {
                var chunkResults: [String: [String: Any]] = [:]

                // Process each path in this chunk
                for path in chunk {
                    autoreleasepool {
                        guard let mdItem = MDItemCreate(nil, path as CFString) else {
                            return
                        }

                        // Fetch the same attributes in one Spotlight call per app.
                        if let values = MDItemCopyAttributes(mdItem, attributes as CFArray) as? [String: Any] {
                            chunkResults[path] = values
                        }
                    }
                }

                // Safely merge results
                resultsQueue.sync {
                    allResults.merge(chunkResults) { _, new in new }
                }
            }
            group.leave()
        }
    }

    group.wait()
    return allResults.isEmpty ? nil : allResults
}

// Add this helper extension if you don't have it yet:
extension Array {
    func chunked(into size: Int) -> [[Element]] {
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}




//MARK: Fallback legacy function in case metadata doesn't contain the needed information
class AppInfoFetcher {
    static let fileManager = FileManager.default

    enum Purpose {
        case display
        // No icons, architecture, Homebrew catalog or software update metadata.
        // Retain all inputs to file matching, including the signing information.
        case listing
    }

    typealias Dates = (creation: Date?, contentChange: Date?, lastUsed: Date?, dateAdded: Date?)

    static func getAppInfo(atPath path: URL, wrapped: Bool = false,
                           dates: Dates? = nil, purpose: Purpose = .display) -> AppInfo? {
        if isDirectoryWrapped(path: path) {
            return handleWrappedDirectory(atPath: path, dates: dates, purpose: purpose)
        }
        return createAppInfoFromBundle(atPath: path, wrapped: wrapped, dates: dates, purpose: purpose)
    }

    public static func isDirectoryWrapped(path: URL) -> Bool {
        let wrapperURL = path.appendingPathComponent("Wrapper", isDirectory: true)
        return ScanPath.physicalType(wrapperURL) == S_IFDIR
    }

    private static func handleWrappedDirectory(atPath path: URL, dates: Dates?, purpose: Purpose) -> AppInfo? {
        let wrapperURL = path.appendingPathComponent("Wrapper")
        do {
            let contents = try fileManager.contentsOfDirectory(at: wrapperURL, includingPropertiesForKeys: nil)
            guard let app = contents.first(where: { $0.pathExtension.lowercased() == "app" && ScanPath.physicalType($0) == S_IFDIR }) else {
                if purpose == .display { printOS("No .app files found in the 'Wrapper' directory: \(wrapperURL)") }
                return nil
            }
            return getAppInfo(atPath: app, wrapped: true, dates: dates, purpose: purpose)
        } catch {
            if purpose == .display { printOS("Error reading contents of 'Wrapper' directory: \(error.localizedDescription)\n\(wrapperURL)") }
            return nil
        }
    }

    private static func createAppInfoFromBundle(atPath path: URL, wrapped: Bool,
                                               dates: Dates?, purpose: Purpose) -> AppInfo? {
        // A newly installed app can have a valid plist before Bundle sees its ID.
        let candidate = Bundle(url: path)
        let bundle = candidate?.bundleIdentifier != nil ? candidate : nil
        let info = readInfoPlistDirect(at: path) ?? bundle?.infoDictionary
        guard let identifier = info?["CFBundleIdentifier"] as? String ?? bundle?.bundleIdentifier else {
            if let steam = SteamAppInfoFetcher.checkForSteamGame(launcherPath: path, purpose: purpose) {
                return steam
            }
            if purpose == .display { printOS("Bundle not found or missing bundle identifier at path: \(path)") }
            return nil
        }

        let display = purpose == .display
        let name = wrapped
            ? path.deletingLastPathComponent().deletingLastPathComponent().deletingPathExtension().lastPathComponent
            : path.localizedName(reportErrors: display)
        let cask = display ? getCaskInfo(for: name, appPath: path, bundleId: identifier) : nil
        let (entitlements, teamIdentifier) = signingDetails(for: path)
        return AppInfo(
            id: UUID(), path: path, bundleIdentifier: identifier, appName: name,
            appVersion: info?["CFBundleShortVersionString"] as? String ?? "",
            appBuildNumber: info?["CFBundleVersion"] as? String,
            appIcon: display ? AppInfoUtils.fetchAppIcon(for: path, wrapped: wrapped) : nil,
            webApp: AppInfoUtils.isWebApp(info: info), wrapped: wrapped, system: !path.path.contains(NSHomeDirectory()),
            arch: display ? checkAppBundleArchitecture(at: path.path) : .empty,
            cask: cask?.caskName, steam: false,
            hasSparkle: display && AppCategoryDetector.checkForSparkle(bundle: bundle, infoDict: info),
            isAppStore: display && AppCategoryDetector.checkForAppStore(bundle: bundle, path: path, wrapped: wrapped),
            adamID: nil, autoUpdates: cask?.autoUpdates, bundleSize: 0, fileSize: [:], fileIcon: [:],
            creationDate: dates?.creation, contentChangeDate: dates?.contentChange,
            lastUsedDate: dates?.lastUsed, dateAdded: dates?.dateAdded,
            entitlements: entitlements, teamIdentifier: teamIdentifier)
    }
}

//MARK: Steam Games Support
class SteamAppInfoFetcher {
    static let fileManager = FileManager.default
    
    /// Check if a failed app bundle is actually a Steam game launcher and find the real bundle
    static func checkForSteamGame(launcherPath: URL, purpose: AppInfoFetcher.Purpose) -> AppInfo? {
        // Extract the app name from the launcher path (e.g., "Helltaker" from "Helltaker.app")
        let appName = launcherPath.deletingPathExtension().lastPathComponent
        
        // Check if this app exists in the Steam common directory
        let steamCommonPath = "\(NSHomeDirectory())/Library/Application Support/Steam/steamapps/common"
        let steamGamePath = steamCommonPath + "/" + appName
        
        guard fileManager.fileExists(atPath: steamGamePath) else {
            return nil
        }
        
        // Look for the actual .app bundle within the Steam game directory
        guard let actualAppBundle = findAppBundle(in: steamGamePath, purpose: purpose) else {
            return nil
        }
        
        // Create AppInfo using the actual Steam game bundle but keep the launcher path
        return createSteamAppInfo(launcherPath: launcherPath, actualBundlePath: actualAppBundle, gameFolderName: appName, purpose: purpose)
    }
    
    /// Find the .app bundle within a Steam game directory
    private static func findAppBundle(in directory: String, purpose: AppInfoFetcher.Purpose) -> URL? {
        do {
            let contents = try fileManager.contentsOfDirectory(atPath: directory)
            
            // Look for .app files
            for item in contents {
                if item.hasSuffix(".app") {
                    let appPath = directory + "/" + item
                    let appURL = URL(fileURLWithPath: appPath)
                    
                    // Verify it has an Info.plist
                    let infoPlistPath = appPath + "/Contents/Info.plist"
                    if fileManager.fileExists(atPath: infoPlistPath) {
                        return appURL
                    }
                }
            }
        } catch {
            if purpose == .display { printOS("Error searching for app bundle in \(directory): \(error)") }
        }
        
        return nil
    }
    
    /// Create AppInfo for Steam games using the launcher path but actual bundle info
    private static func createSteamAppInfo(launcherPath: URL, actualBundlePath: URL, gameFolderName: String, purpose: AppInfoFetcher.Purpose) -> AppInfo? {
        guard let bundle = Bundle(url: actualBundlePath) else {
            if purpose == .display { printOS("Steam game bundle not found at path: \(actualBundlePath)") }
            return nil
        }
        
        // Handle missing bundle identifier by providing a fallback
        let bundleIdentifier = bundle.bundleIdentifier?.isEmpty == false ? bundle.bundleIdentifier! : "com.no.bundleid"
        
        // Use the game folder name as the app name
        let appName = gameFolderName.capitalizingFirstLetter()

        // Extract marketing version (CFBundleShortVersionString) - no fallback to build number
        let appVersion = (bundle.infoDictionary?["CFBundleShortVersionString"] as? String)?.isEmpty ?? true
            ? ""
            : bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

        // Extract build number (CFBundleVersion) separately
        let appBuildNumber = bundle.infoDictionary?["CFBundleVersion"] as? String

        // Use the actual bundle path for the icon (proper game icon) instead of launcher
        let appIcon = purpose == .display ? AppInfoUtils.fetchAppIcon(for: actualBundlePath, wrapped: false) : nil
        let webApp = false
        let system = false // Steam games are never system apps
        let arch = purpose == .display ? checkAppBundleArchitecture(at: actualBundlePath.path) : .empty
        
        // Use the launcher path as the main path (so users see the ~/Applications version)
        // but store the actual bundle path info
        // Get entitlements for the Steam app
        let (entitlements, teamIdentifier) = signingDetails(for: actualBundlePath)

        // Steam games: typically no Sparkle or App Store (distributed via Steam)
        let hasSparkle = purpose == .display && AppCategoryDetector.checkForSparkle(bundle: bundle, infoDict: bundle.infoDictionary)
        let isAppStore = false  // Steam games are never from App Store
        let adamID: UInt64? = nil  // Steam games don't have App Store adamID
        let autoUpdates: Bool? = nil  // Steam games don't use Homebrew

        return AppInfo(id: UUID(), path: launcherPath, bundleIdentifier: bundleIdentifier, appName: appName,
                       appVersion: appVersion, appBuildNumber: appBuildNumber, appIcon: appIcon, webApp: webApp, wrapped: false,
                       system: system, arch: arch, cask: nil, steam: true, hasSparkle: hasSparkle, isAppStore: isAppStore, adamID: adamID, autoUpdates: autoUpdates, bundleSize: 0, fileSize: [:],
                       fileIcon: [:], creationDate: nil, contentChangeDate: nil, lastUsedDate: nil, dateAdded: nil, entitlements: entitlements, teamIdentifier: teamIdentifier)
    }
}



/// Read the two sets of signing metadata from the same static code object.
private func signingDetails(for path: URL) -> ([String]?, String?) {
    autoreleasepool {
        let signature = AppSigningMetadata.read(path)
        let groups = signature.declaredGroups
        return (groups.isEmpty ? nil : groups, signature.teamIdentifier)
    }
}
