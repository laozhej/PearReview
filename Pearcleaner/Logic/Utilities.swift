// Modified for the personal Pear Review build on 2026-12-29.
//
//  Utilities.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/3/23.
//

import Foundation
import SwiftUI
import AlinFoundation
import AppKit
import AudioToolbox
import OpenDirectory

func ifOSBelow(macOS major: Int, _ minor: Int = 0, _ patch: Int = 0) -> Bool {
    if !ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    ) {
        return true
    } else {
        return false
    }
}

func playTrashSound(undo: Bool = false) {
    let soundName = undo ? "poof item off dock.aif" : "drag to trash.aif"
    let path = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/dock/\(soundName)"
    let url = URL(fileURLWithPath: path)

    var soundID: SystemSoundID = 0
    AudioServicesCreateSystemSoundID(url as CFURL, &soundID)
    AudioServicesPlaySystemSound(soundID)
}


// Check if pear symlink exists
func checkCLISymlink() -> Bool {
    let filePath = "/usr/local/bin/pear-review"
    let fileManager = FileManager.default

    guard fileManager.fileExists(atPath: filePath) else { return false }

    do {
        let destination = try fileManager.destinationOfSymbolicLink(atPath: filePath)
        return destination == Bundle.main.executablePath
    } catch {
        return false
    }
}

// Install/uninstall symlink for CLI
func manageSymlink(install: Bool, symlinkName: String = "pear-review") {
    @AppStorage("settings.general.cli") var isCLISymlinked = false

    guard let appPath = Bundle.main.executablePath else {
        printOS("Error: Unable to get the executable path.")
        return
    }

    let symlinkPath = "/usr/local/bin/\(symlinkName)"
    let symlinkExists = FileManager.default.fileExists(atPath: symlinkPath)
    let binPathExists = directoryExists(at: "/usr/local/bin")

    if install && symlinkExists {
        printOS("Symlink already exists at \(symlinkPath). No action needed.")
        return
    }

    if !install && !symlinkExists {
        printOS("Symlink does not exist at \(symlinkPath). No action needed.")
        return
    }

    // Prepare privileged commands
    var command = ""

    if install {
        // Create the /usr/local/bin directory if it doesn't exist, then create symlink
        if !binPathExists {
            command += "mkdir -p /usr/local/bin && "
        }
        command += "ln -s '\(appPath)' '\(symlinkPath)'"
    } else {
        // Remove the symlink using FileManagerUndo for safe trash deletion
        let _ = FileManagerUndo.shared.deleteFiles(at: [URL(fileURLWithPath: symlinkPath)], bundleName: "CLI-Symlink")
        return
    }

    // Perform privileged commands using unified wrapper (only for creating symlink)
    Task {
        let result = try! await runSUCommand(
            command,
            errorContext: "Failed to create CLI symlink",
            throwOnFailure: false
        )

        if !result.0 {
            printOS("Symlink creation failed: \(result.1)")
        }

        updateOnMain {
            isCLISymlinked = checkCLISymlink()
        }
    }
}

func directoryExists(at path: String) -> Bool {
    let fileManager = FileManager.default
    return fileManager.fileExists(atPath: path, isDirectory: nil)
}

// Open trash folder
func openTrash() {
    if let trashURL = try? FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false) {
        NSWorkspace.shared.open(trashURL)
    }
}

// Check if restricted app
func isRestricted(atPath path: URL) -> Bool {
    let candidate = path.standardizedFileURL.path
    return candidate == Bundle.main.bundleURL.standardizedFileURL.path ||
        candidate == "/Applications/Safari.app" ||
        candidate == "/Applications/Utilities" || candidate.hasPrefix("/Applications/Utilities/") ||
        candidate == "/System" || candidate.hasPrefix("/System/")
}


// Main function that now directly uses the Mach-O helper
func thinAppBundleArchitecture(at appBundlePath: URL, of arch: Arch, multi: Bool = false, dryRun: Bool = false, showAlert: Bool = true) -> (Bool, [String: UInt64]?) {
    guard arch.supportsThinningTarget,
          dryRun || checkAppBundleArchitecture(at: appBundlePath.path) == arch else { return (false, nil) }
    // Keep the existing size until an actual change has been measured.
    var success: Bool
    var sizes: [String: UInt64]?
    
    if dryRun {
        // For dry run, always use direct calculation without helper tools
        let result = thinAppBundle(at: appBundlePath, dryRun: true)
        success = result.0
        sizes = result.1
    } else {
        let result = thinAppBundle(at: appBundlePath)
        success = result.0
        sizes = result.1
    }

    // Only embedded frameworks might have changed. The host CPU cannot
    // tell us which architectures the main executable still supports.
    if success && !dryRun {
        let architecture = checkAppBundleArchitecture(at: appBundlePath.path)
        if !multi {
            // Update app sizes after lipo in sortedApps array and the AppInfo active object
            DispatchQueue.main.async {
                let app = AppState.shared.appInfo
                guard app.path == appBundlePath else { return }
                AppState.shared.getBundleSize(for: app, force: true) { newSize in
                    guard AppState.shared.appInfo.id == app.id else { return }
                    // Create a new appInfo instance with updated size values
                    var updatedAppInfo = AppState.shared.appInfo
                    updatedAppInfo.bundleSize = newSize
                    updatedAppInfo.fileSize[app.path] = newSize
                    updatedAppInfo.arch = architecture
                    // Replace the whole appInfo object
                    AppState.shared.appInfo = updatedAppInfo

                    // Show savings information if we have size data
                    if showAlert {
                        if let bundleSizes = sizes,
                           let preSize = bundleSizes["pre"],
                           let postSize = bundleSizes["post"] {
                            let savingsPercentage = preSize > postSize ? Int(Double(preSize - postSize) / Double(preSize) * 100) : 0
                            let title = String(format: NSLocalizedString("Space Savings: %d%%", comment: "Lipo result title"), savingsPercentage)
                            let message = String(format: NSLocalizedString("Bundle thinning complete.\nTotal space saved from all binaries in bundle.", comment: "Lipo result message"))
                            showCustomAlert(title: title, message: message, style: .informational)
                        }
                    }
                }
            }
        } else { // Update the appInfo in sortedApps array
            let calculatedSize = FileTreeSize.measure(appBundlePath) ?? totalSizeOnDisk(for: appBundlePath)
            DispatchQueue.main.async {
                // Update the array
                if let index = AppState.shared.sortedApps.firstIndex(where: { $0.path == appBundlePath }) {
                    var updatedAppInfo = AppState.shared.sortedApps[index]
                    updatedAppInfo.bundleSize = calculatedSize
                    updatedAppInfo.arch = architecture
                    AppState.shared.sortedApps[index] = updatedAppInfo
                }
            }
        }
    }

    return (success, sizes)
}



// Check if app is running before deleting app files
func killApp(appId: String) async {
    let runningApps = NSWorkspace.shared.runningApplications
    for app in runningApps {
        if app.bundleIdentifier == appId {
            app.terminate()
        }
    }
}


//MARK: Broken on 13.0
// Open app settings
//func openAppSettings() {
//    if #available(macOS 14.0, *) {
//        @Environment(\.openSettings) var openSettings
//        openSettings()
//    } else {
//        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
//    }
//}


func openAppSettingsWindow(tab: CurrentTabView? = nil, updater: PersonalUpdater) {
    // Determine which tab to open:
    // 1. If caller explicitly passes a tab (not nil), use it and save as new preference
    // 2. Otherwise, check for saved tab preference
    // 3. If no saved preference, default to .general

    if let requestedTab = tab {
        // Explicit tab request - use it and save as new preference
        UserDefaults.standard.set(requestedTab.rawValue, forKey: "settings.general.selectedTab")
    } else if UserDefaults.standard.object(forKey: "settings.general.selectedTab") == nil {
        // No saved preference - default to general and save it
        UserDefaults.standard.set(CurrentTabView.general.rawValue, forKey: "settings.general.selectedTab")
    }
    // Otherwise, use the existing saved preference (no need to set it again)

    // Note: Tab changes during use are handled by @AppStorage in SettingsView

    let nativeSidebar = !ifOSBelow(macOS: 27)
    // Create SettingsView with environment objects
    let settingsView = SettingsView()
        .environmentObject(AppState.shared)
        .environmentObject(Locations())
        .environmentObject(FolderSettingsManager.shared)
        .environmentObject(updater)
        .environmentObject(PermissionManagerLocal.shared)
        .frame(minWidth: nativeSidebar ? 760 : 800,
               idealWidth: nativeSidebar ? 840 : 800,
               minHeight: nativeSidebar ? 480 : 710,
               idealHeight: nativeSidebar ? 680 : 710)

    // Open using WindowManager
    WindowManager.shared.open(
        id: "settings",
        with: settingsView,
        width: nativeSidebar ? 840 : 800,
        height: nativeSidebar ? 680 : 710,
        resizable: nativeSidebar,
        toolbarStyle: .unified
    )
}

// Get user profile picture
struct UserProfile {
    let firstName: String?
    let image: NSImage?
}

func getUserProfile() async -> UserProfile {
    // Use Task.detached to completely break QoS inheritance and escalation
    // This prevents the system from escalating to match the caller's QoS
    await Task.detached(priority: .medium) {
        do {
            let session = ODSession.default()
            let node = try ODNode(session: session, type: UInt32(kODNodeTypeLocalNodes))
            let record = try node.record(
                withRecordType: kODRecordTypeUsers,
                name: NSUserName(),
                attributes: ["dsAttrTypeStandard:RealName",
                             kODAttributeTypeJPEGPhoto]
            )

            // First name
            var firstName: String? = nil
            if let realName = (try? record.values(forAttribute: "dsAttrTypeStandard:RealName") as? [String])?.first {
                firstName = realName.components(separatedBy: " ").first
            }

            // JPEG photo
            var resizedImage: NSImage? = nil
            if let dataList = try? record.values(forAttribute: kODAttributeTypeJPEGPhoto) as? [Data],
               let data = dataList.first,
               let img = NSImage(data: data) {
                let targetSize = NSSize(width: 50, height: 50)

                // Pre-render resized image (must run on main thread)
                // Note: NSImage Sendable conformance requires macOS 14+, but we ensure thread safety via DispatchQueue.main
                resizedImage = await withCheckedContinuation { continuation in
                    DispatchQueue.main.async {
                        let resized = NSImage(size: targetSize, flipped: false) { rect in
                            img.draw(in: rect,
                                    from: NSRect(origin: .zero, size: img.size),
                                    operation: .copy,
                                    fraction: 1.0)
                            return true
                        }
                        continuation.resume(returning: resized)
                    }
                }
            }

            return UserProfile(firstName: firstName, image: resizedImage)
        } catch {
            printOS("Failed fetching user profile: \(error)")
            return UserProfile(firstName: nil, image: nil)
        }
    }.value
}

// Check if file/folder name has localized variant
func showLocalized(url: URL) -> String {
    guard FileManager.default.fileExists(atPath: url.path) else {
        return url.lastPathComponent
    }
    do {
        // Retrieve the localized name
        let resourceValues = try url.resourceValues(forKeys: [.localizedNameKey])
        if let localizedName = resourceValues.localizedName {
            return localizedName
        }
    } catch {
        printOS("Error retrieving localized name: \(error)")
    }
    // Return the last path component as a fallback
    return url.lastPathComponent
}

extension URL {
    func localizedName(reportErrors: Bool = true) -> String {
        do {
            let resourceValues = try self.resourceValues(forKeys: [.localizedNameKey])
            return resourceValues.localizedName?.replacingOccurrences(of: ".app", with: "") ?? self.lastPathComponent.replacingOccurrences(of: ".app", with: "")
        } catch {
            if reportErrors { printOS("Error getting localized name: \(error)") }
            return self.lastPathComponent.replacingOccurrences(of: ".app", with: "")
        }
    }
}

extension String {
    func localizedName() -> String {
        let url = URL(fileURLWithPath: self)
        do {
            let resourceValues = try url.resourceValues(forKeys: [.localizedNameKey])
            return resourceValues.localizedName?.replacingOccurrences(of: ".app", with: "") ?? self
        } catch {
            printOS("Error getting localized name: \(error)")
            return self
        }
    }
}

extension String {
    /// Preserve both ends of a long path in a narrow review column. One text
    /// run also keeps VoiceOver and right-to-left truncation in path order.
    func pathWithArrows() -> some View {
        let path = (self as NSString).abbreviatingWithTildeInPath
        let parts = path.split(separator: "/").joined(separator: "  ›  ")
        return Text(verbatim: (path.hasPrefix("/") ? "/" : "") + parts)
            .lineLimit(1)
            .truncationMode(.middle)
            .accessibilityLabel(Text(verbatim: path))
    }
}

extension URL {
    /// Returns the bundle name of the container by its UUID if found.
    func containerNameByUUID() -> String {
        // Extract the last path component, which should be the UUID
        let uuid = self.lastPathComponent

        // Ensure the UUID matches the expected pattern.
        let uuidRegex = try! NSRegularExpression(
            pattern: "^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$",
            options: .caseInsensitive
        )
        let range = NSRange(location: 0, length: uuid.utf16.count)
        guard uuidRegex.firstMatch(in: uuid, options: [], range: range) != nil else {
            //            printOS("The URL does not point to a valid UUID container.")
            return ""
        }

        // Path to the Containers directory.
        let containersPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers")

        do {
            // List all directories in the Containers folder.
            let containerDirectories = try FileManager.default.contentsOfDirectory(
                at: containersPath,
                includingPropertiesForKeys: nil,
                options: .skipsHiddenFiles
            )

            // Iterate over each directory to find a match with the UUID.
            for directory in containerDirectories {
                let directoryName = directory.lastPathComponent

                if directoryName == uuid {
                    // Attempt to read the metadata plist file.
                    let metadataPlistURL = directory.appendingPathComponent(".com.apple.containermanagerd.metadata.plist")

                    if let metadataDict = NSDictionary(contentsOf: metadataPlistURL),
                       let applicationBundleID = metadataDict["MCMMetadataIdentifier"] as? String {
                        return applicationBundleID
                    }
                }
            }
        } catch {
            printOS("Error accessing the Containers directory: \(error)")
        }

        // Return nil if no matching UUID is found.
        return ""
    }
}

// Removes the sidebar toggle button from the toolbar, if running on macOS 14.0 or newer.
extension View {
    @ViewBuilder
    func removeSidebarToggle() -> some View {
        if #available(macOS 14.0, *) {
            self.toolbar(removing: .sidebarToggle)
        } else {
            self
        }
    }
}

// Drag window by background
extension View {
    // Helper function to apply the movable background window
    func movableByWindowBackground() -> some View {
        self.background(MovableWindowAccessor())
    }
}

// Custom NSWindow accessor to modify window properties
struct MovableWindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let nsView = NSView()

        DispatchQueue.main.async {
            if let window = nsView.window {
                // Enable dragging by the window's background
                window.isMovableByWindowBackground = true
            }
        }

        return nsView
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}


// Return image for different folders
func folderImages(for path: String) -> AnyView? {
    @Environment(\.colorScheme) var colorScheme

    if path.contains("/Library/Containers/") || path.contains("/Library/Group Containers/") {
        return AnyView(
            Image(systemName: "shippingbox.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 13)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText.opacity(0.5))
                .help("Container")
        )
    } else if path.contains("/Library/Application Scripts/") {
        return AnyView(
            Image(systemName: "applescript.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 13)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText.opacity(0.5))
                .help("Application Script")
        )
    } else if path.contains(".plist") {
        return AnyView(
            Image(systemName: "doc.badge.gearshape.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 13)
                .foregroundStyle(ThemeColors.shared(for: colorScheme).primaryText.opacity(0.5))
                .help("Plist File")
        )
    }

    // Return nil if no conditions are met
    return nil
}


// Check if app bundle is nested
func isNested(path: URL) -> Bool {
    let applicationsPath = "/Applications"
    let homeApplicationsPath = "\(home)/Applications"

    guard path.path.contains("Applications") else {
        return false
    }

    // Get the parent directory of the app
    let parentDirectory = path.deletingLastPathComponent().path

    // Check if the parent directory is not directly /Applications or ~/Applications
    return parentDirectory != applicationsPath && parentDirectory != homeApplicationsPath
}


// Date formatter for metadata
func formattedMDDate(from date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateStyle = .long
    formatter.timeZone = .current // Use the current timezone
    return formatter.string(from: date)
}



// --- Returns comma separated string as array of strings
extension String {
    func toConditionFormat() -> [String] {
        if self.isEmpty {
            return []
        }
        return self.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

func sendStartNotificationFW() {
    DistributedNotificationCenter.default().postNotificationName(Notification.Name("PearReview.StartFileWatcher"), object: nil, userInfo: nil, deliverImmediately: true)
}

func sendStopNotificationFW() {
    DistributedNotificationCenter.default().postNotificationName(Notification.Name("PearReview.StopFileWatcher"), object: nil, userInfo: nil, deliverImmediately: true)
}

func formatRelativeTime(_ date: Date) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .abbreviated
    return formatter.localizedString(for: date, relativeTo: Date())
}

/// Generate system and Pearcleaner environment information string for debugging
func getSystemDebugString() -> String {
    let processInfo = ProcessInfo.processInfo
    let osVersion = processInfo.operatingSystemVersionString
    let osVersionParts = processInfo.operatingSystemVersion
    let pcVersion = Bundle.main.version
    let pcBuild = Bundle.main.buildVersion
    let pcBundleID = Bundle.main.bundleIdentifier ?? "unknown"

    // Architecture info
    #if arch(arm64)
    let archRunning = "arm64 (Apple Silicon)"
    #elseif arch(x86_64)
    let archRunning = "x86_64 (Intel)"
    #else
    let archRunning = "unknown"
    #endif

    // Memory info
    let physicalMemory = processInfo.physicalMemory
    let memoryFormatted = formatBytes(Int64(physicalMemory))

    // Processor info
    let processorCount = processInfo.processorCount
    let activeProcessorCount = processInfo.activeProcessorCount

    // System uptime
    let uptime = processInfo.systemUptime
    let uptimeFormatted = formatTimeInterval(uptime)

    // Pearcleaner memory usage
    var taskInfo = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size)/4
    let result = withUnsafeMutablePointer(to: &taskInfo) {
        $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    let memoryUsage = result == KERN_SUCCESS ? formatBytes(Int64(taskInfo.resident_size)) : "unknown"

    // Full Disk Access status
    let diskAccessStatus: String
    if #available(macOS 27.0, *) {
        diskAccessStatus = "Not verified; review System Settings and scan access issues"
    } else {
        diskAccessStatus = PermissionManagerLocal.shared.results?.fullDiskAccess.map { $0 ? "Granted" : "Not granted" } ?? "Not verified"
    }

    return """

    ====================================
    System & Pear Review Debug Info
    ====================================
    Pear Review Version: \(pcVersion) (Build \(pcBuild))
    Bundle ID: \(pcBundleID)
    Running Architecture: \(archRunning)
    Memory Usage: \(memoryUsage)
    ====================================
    macOS Version: \(osVersion)
    macOS Build: \(osVersionParts.majorVersion).\(osVersionParts.minorVersion).\(osVersionParts.patchVersion)
    ====================================
    System Memory: \(memoryFormatted)
    Processor Cores: \(processorCount) total, \(activeProcessorCount) active
    System Uptime: \(uptimeFormatted)
    ====================================
    Full Disk Access: \(diskAccessStatus)
    ====================================
    Timestamp: \(Date().description)
    ====================================
    """
}

/// Format time interval into human-readable string
private func formatTimeInterval(_ interval: TimeInterval) -> String {
    let days = Int(interval) / 86400
    let hours = (Int(interval) % 86400) / 3600
    let minutes = (Int(interval) % 3600) / 60

    if days > 0 {
        return "\(days)d \(hours)h \(minutes)m"
    } else if hours > 0 {
        return "\(hours)h \(minutes)m"
    } else {
        return "\(minutes)m"
    }
}

/// Format bytes into human-readable string
func formatBytes(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.allowedUnits = [.useAll]
    formatter.countStyle = .file
    return formatter.string(fromByteCount: bytes)
}

// MARK: - Unified Privileged Command Execution
/// Only the system authorization prompt is available for administrator operations.
func runSUCommand(
    _ command: String,
    errorContext: String? = nil,
    throwOnFailure: Bool = false
) async throws -> (success: Bool, output: String) {

    let (success, output) = performPrivilegedCommands(commands: command)

    // Log custom error if provided and command failed
    if !success, let context = errorContext {
        printOS("\(context): \(output)")
    }

    // Throw error if requested
    if throwOnFailure && !success {
        throw NSError(domain: "SU Command", code: 1, userInfo: [NSLocalizedDescriptionKey: output])
    }

    return (success, output)
}
