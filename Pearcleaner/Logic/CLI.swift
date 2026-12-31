// Modified for the personal Pear Review build on 2026-12-31.
import AlinFoundation
import ArgumentParser
import Foundation
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// Main command structure
struct PearCLI: ParsableCommand {
    static var configuration = CommandConfiguration(
        commandName: "pear-review",
        abstract: "Command-line interface for Pear Review",
        version: {
            let metadata = Bundle.main.infoDictionary
            let version = metadata?["CFBundleShortVersionString"] as? String ?? "unknown"
            let build = metadata?["CFBundleVersion"] as? String ?? "unknown"
            return "Pear Review \(version) (\(build))"
        }(),
        subcommands: [
            List.self,
            ListOrphaned.self,
            Uninstall.self,
            UninstallAll.self,
            RemoveOrphaned.self,
        ]
    )

    // For dependency management
    static var locations: Locations!
    static var fsm: FolderSettingsManager!

    // Set up dependencies before running commands
    static func setupDependencies(
        locations: Locations, fsm: FolderSettingsManager
    ) {
        Self.locations = locations
        Self.fsm = fsm
    }

    struct List: ParsableCommand {
        static var configuration = CommandConfiguration(
            commandName: "list",
            abstract: "List application files available for uninstall at the specified path"
        )

        enum Sensitivity: String, ExpressibleByArgument, CaseIterable {
            case strict, enhanced, deep

            var level: SearchSensitivityLevel {
                switch self {
                case .strict: return .strict
                case .enhanced: return .enhanced
                case .deep: return .deep
                }
            }
        }

        @Option(help: "Override the saved search sensitivity for this read-only scan.")
        var sensitivity: Sensitivity?

        @Flag(help: "Write one JSON report with local paths and review reasons. A partial scan exits with status 2.")
        var json = false

        @Flag(help: "Measure logical bytes for JSON results. A missing size makes the report partial.")
        var sizes = false

        @Flag(help: "Output only counts and scan status as JSON. Omits paths, identifiers and error messages.")
        var summary = false

        func validate() throws {
            if summary && json { throw ValidationError("Choose --summary or --json.") }
            if sizes && !json && !summary { throw ValidationError("--sizes requires --json or --summary.") }
        }

        @Argument(help: "Path to the application")
        var path: String

        func run() throws {
            let url = URL(fileURLWithPath: path)
            guard let appInfo = AppInfoFetcher.getAppInfo(atPath: url, purpose: .listing) else {
                FileHandle.standardError.write(Data("Invalid path or unable to read application metadata.\n".utf8))
                Foundation.exit(1)
            }
            let finder = AppPathFinder(appInfo: appInfo, locations: PearCLI.locations,
                                       sensitivityOverride: sensitivity?.level)
            let found = finder.findPathsCLI()

            if json || summary {
                let paths = Array(found)
                let measured = sizes ? ReportSizes.measure(paths, reviewed: finder.reviewedCLI) : nil
                try ScanReport.application(appInfo, sensitivity: finder.effectiveSensitivityLevel, paths: paths,
                                           reviewed: finder.reviewedCLI, reasons: finder.reviewReasons,
                                           issues: finder.scanIssues, source: .cli, sizes: measured).writeAndExit(summary: summary)
            }

            // Send file listings only to the requesting terminal or pipe.
            // printOS would also write each private path to the public system log.
            for file in found.sorted(by: { $0.path < $1.path }) { print(file.path) }
            print("\nFound \(found.count) application files.\n")
            for file in finder.reviewReasons.keys.sorted(by: { $0.path < $1.path }) {
                FileHandle.standardError.write(Data("[review] \(file.path)\n".utf8))
            }
            PearCLI.requireComplete(finder.scanIssues)
            Foundation.exit(0)
        }
    }

    struct ListOrphaned: ParsableCommand {
        static var configuration = CommandConfiguration(
            commandName: "list-orphaned",
            abstract: "List possible orphaned app data for review"
        )

        @Flag(help: "Write one JSON report with local paths and scan issues. A partial scan exits with status 2.")
        var json = false

        @Flag(help: "Measure logical bytes for JSON results. A missing size makes the report partial.")
        var sizes = false

        @Flag(help: "Output only counts and scan status as JSON. Omits paths, identifiers and error messages.")
        var summary = false

        func validate() throws {
            if summary && json { throw ValidationError("Choose --summary or --json.") }
            if sizes && !json && !summary { throw ValidationError("--sizes requires --json or --summary.") }
        }

        func run() throws {
            let result = OrphanScan(locations: PearCLI.locations, fsm: PearCLI.fsm).run()
            if json || summary {
                let measured = sizes ? ReportSizes.measure(result.paths, reviewed: result.identities) : nil
                try ScanReport.orphans(result, source: .cli, sizes: measured).writeAndExit(summary: summary)
            }
            for file in result.paths { print(file.path) }
            print("\nFound \(result.paths.count) possible orphaned files.\n")
            PearCLI.requireComplete(result.issues)
            Foundation.exit(result.complete ? 0 : 2)
        }
    }

    static func requireComplete(_ issues: [FileScanIssue]) {
        guard !issues.isEmpty else { return }
        let details = issues.map { "[\($0.kind.rawValue)] \($0.path): \($0.reason)" }.joined(separator: "\n")
        FileHandle.standardError.write(Data("Incomplete scan:\n\(details)\n".utf8))
        Foundation.exit(2)
    }

    // The command parser calls the synchronous run() entry point. A CLI
    // request must never close every running copy of a shared bundle ID.
    struct ChangeOptions: ParsableArguments {
        @Flag(help: "Explicitly allow this operation to move reviewed items to Trash.")
        var apply = false

        func validate() throws {
            guard apply else {
                throw ValidationError("Review the list first. No changes are made without --apply.")
            }
        }

        func application(at path: String) throws -> AppInfo {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard apply, path.hasPrefix("/"), ReviewLink.parse(url) != nil,
                  ScanPath.physicalType(url) == S_IFDIR,
                  let app = AppInfoFetcher.getAppInfo(atPath: url, purpose: .listing),
                  app.bundleIdentifier != Bundle.main.bundleIdentifier,
                  ScanPath.key(app.targetBundle.path) == ScanPath.key(url.path) else {
                throw ValidationError("Supply the absolute path of a local application bundle.")
            }
            return app
        }

        func verifyClosed(_ app: AppInfo) throws {
            let running = NSWorkspace.shared.runningApplications
            guard !running.isEmpty, !running.contains(where: {
                $0.bundleIdentifier == app.bundleIdentifier ||
                $0.bundleURL.map { ScanPath.key($0.path) == ScanPath.key(app.targetBundle.path) } == true
            }) else { throw ValidationError("Close the app and check running applications before retrying.") }
        }
    }

    struct Uninstall: ParsableCommand {
        static var configuration = CommandConfiguration(
            commandName: "uninstall",
            abstract: "Uninstall only the application bundle at the specified path"
        )

        @Argument(help: "Path to the application")
        var path: String

        @OptionGroup var changes: ChangeOptions

        func run() throws {
            try changes.validate()
            let appInfo = try changes.application(at: path)
            let targets: Set<URL> = [appInfo.targetBundle]
            guard let reviewed = FileReviewIdentity.capture(targets) else {
                FileHandle.standardError.write(Data("Application unavailable or locked. Nothing moved.\n".utf8))
                Foundation.exit(2)
            }
            try changes.verifyClosed(appInfo)
            let success = FileManagerUndo.shared.moveReviewedFromCLI(targets, reviewed: reviewed, appName: appInfo.appName)

            if success {
                printOS("Application deleted successfully.\n")
                Foundation.exit(0)
            } else {
                printOS("Failed to delete application.\n")
                Foundation.exit(1)
            }
        }
    }

    struct UninstallAll: ParsableCommand {
        static var configuration = CommandConfiguration(
            commandName: "uninstall-all",
            abstract: "Move the application and verified data to Trash if the scan is complete"
        )

        @Argument(help: "Path to the application")
        var path: String

        @OptionGroup var changes: ChangeOptions

        func run() throws {
            try changes.validate()
            let appInfo = try changes.application(at: path)
            // Use the AppPathFinder to find paths synchronously
            let appPathFinder = AppPathFinder(appInfo: appInfo, locations: PearCLI.locations)

            // Call findPaths to get the Set of URLs
            let foundPaths = appPathFinder.findPathsCLI()
            guard appPathFinder.reviewReasons.isEmpty else {
                FileHandle.standardError.write(Data("Some matches require individual review. Check them in Pear Review.\n".utf8))
                Foundation.exit(2)
            }
            guard appPathFinder.scanIssues.isEmpty else {
                FileHandle.standardError.write(Data("Scan incomplete. No files were removed. Use the list command to see which locations were incomplete.\n".utf8))
                Foundation.exit(2)
            }


            // Check if any file is protected (non-writable)
            let protectedFiles = foundPaths.filter {
                !FileManager.default.isWritableFile(atPath: $0.path)
            }

            // If protected files are found, echo message and exit
            if !protectedFiles.isEmpty {
                printOS("Protected files detected. Review these paths in Pear Review.\n")
                Foundation.exit(1)
            }

            let reviewed = appPathFinder.reviewedCLI
            guard foundPaths.contains(appInfo.targetBundle),
                  FileReviewIdentity.matches(foundPaths, reviewed: reviewed),
                  reviewed.values.allSatisfy({ !$0.locked }) else {
                FileHandle.standardError.write(Data("Application or files unavailable, excluded or locked. Nothing moved.\n".utf8))
                Foundation.exit(2)
            }
            try changes.verifyClosed(appInfo)
            let owners = InstalledAppIndex.discover(in: PearCLI.fsm.folderPaths, includeSigning: false)
            guard appPathFinder.reviewOwner?.matches(owners) == true else {
                FileHandle.standardError.write(Data("App ownership changed. Run the scan again.\n".utf8))
                Foundation.exit(2)
            }
            let success = FileManagerUndo.shared.moveReviewedFromCLI(
                foundPaths, reviewed: reviewed, appName: appInfo.appName)

            if success {
                printOS("The application and related files have been deleted successfully.\n")
                Foundation.exit(0)
            } else {
                printOS("Failed to delete some files, they might be protected or in use.\n")
                Foundation.exit(1)
            }
        }
    }

    struct RemoveOrphaned: ParsableCommand {
        static var configuration = CommandConfiguration(
            commandName: "remove-orphaned",
            abstract:
                "Move all rechecked orphan candidates to Trash. Review list-orphaned and exclusions first."
        )

        @OptionGroup var changes: ChangeOptions

        func run() throws {
            try changes.validate()

            let scan = OrphanScan(locations: PearCLI.locations, fsm: PearCLI.fsm)
            let result = scan.run()
            PearCLI.requireComplete(result.issues)
            guard result.complete else { Foundation.exit(2) }
            let foundPaths = result.paths
            guard !foundPaths.isEmpty else {
                printOS("No orphaned files found.\n")
                Foundation.exit(0)
            }

            // Check if any file is protected (non-writable)
            let protectedFiles = foundPaths.filter {
                !FileManager.default.isWritableFile(atPath: $0.path)
            }

            // If protected files are found, echo message and exit
            if !protectedFiles.isEmpty {
                printOS("Protected files detected. Review these paths in Pear Review.\n")
                Foundation.exit(1)
            }

            let current = scan.run()
            PearCLI.requireComplete(current.issues)
            guard current.complete, current.confirms(Set(foundPaths), reviewed: result.identities),
                  FileReviewIdentity.matches(Set(foundPaths), reviewed: result.identities) else {
                FileHandle.standardError.write(Data("App ownership or files changed. Run list-orphaned again.\n".utf8))
                Foundation.exit(2)
            }
            guard result.identities.values.allSatisfy({ !$0.locked }) else {
                FileHandle.standardError.write(Data("Some files are locked. Nothing moved.\n".utf8))
                Foundation.exit(2)
            }
            let success = FileManagerUndo.shared.moveReviewedFromCLI(
                Set(foundPaths), reviewed: result.identities, appName: String(localized: "Orphaned Files"))
            if success {
                printOS("Orphaned files have been deleted successfully.\n")
                Foundation.exit(0)
            } else {
                printOS("Failed to delete some orphaned files.\n")
                Foundation.exit(1)
            }
        }
    }
}
