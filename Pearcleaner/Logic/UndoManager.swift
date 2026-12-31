// Modified for the personal Pear Review build on 2026-12-15.
//
//  UndoManager.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 2/24/25.
//

import Foundation
import SwiftUI
import AlinFoundation

class FileManagerUndo {
    // MARK: - Singleton Instance
    static let shared = FileManagerUndo()

    // Private initializer to enforce singleton pattern
    private init() {}

    // MARK: - Path Validation
    /// Validates that a path is safe to delete (not a critical system path or app folder)
    private func validatePath(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let normalized = ScanPath.key(url.path).lowercased()
        let protected = FolderSettingsManager.shared.folderPaths
        guard path.hasPrefix("/"), FileReviewSelection.canSelect(url),
              !protected.contains(where: { ScanPath.isUnder(ScanPath.key($0).lowercased(), normalized) }) else {
            printOS("Blocked move of a protected path: \(path)")
            return false
        }
        return true
    }

    /// The Files view owns an immutable selection. Keep authorization and
    /// file I/O off the main actor, and register only confirmed moves for undo.
    @MainActor
    func moveReviewedFiles(_ paths: Set<URL>, reviewed: [URL: FileReviewIdentity], appName: String,
                           stillReviewing: () -> Bool) async -> Set<URL> {
        guard paths.allSatisfy({ validatePath($0.path) }) else { return [] }
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
        let batch = await Task.detached(priority: .userInitiated) {
            ReviewedTrashBatch(targets: paths, reviewed: reviewed, appName: appName, trash: trash)
        }.value
        guard let batch, stillReviewing() else { return [] }

        do {
            let result = try await runSUCommand(batch.command, errorContext: "Move to Trash failed")
            let moved = batch.confirmed(in: result.output)
            guard !moved.isEmpty else { return [] }
            registerRemoval(filePairs: moved, folderName: appName, bundleFolderPath: batch.folder.path)
            playTrashSound()
            return Set(moved.map(\.originalURL))
        } catch {
            printOS("Move to Trash failed: \(error.localizedDescription)")
            return []
        }
    }

    @MainActor
    private func registerRemoval(filePairs: [ReviewedTrashBatch.Pair], folderName: String, bundleFolderPath: String) {
        UndoHistoryManager.shared.addRecord(
            appName: folderName, bundleFolderPath: bundleFolderPath,
            filePairs: filePairs.map { ($0.originalURL.path, $0.trashURL.path) }
        )
    }

    /// A synchronous command can exit before an enqueued history update
    /// runs. Persist just the confirmed moves before reporting its status.
    func moveReviewedFromCLI(_ paths: Set<URL>, reviewed: [URL: FileReviewIdentity], appName: String) -> Bool {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
        guard paths.allSatisfy({ validatePath($0.path) }),
              let batch = ReviewedTrashBatch(targets: paths, reviewed: reviewed, appName: appName, trash: trash)
        else {
            FileHandle.standardError.write(Data("Files changed or are protected. Run the scan again.\n".utf8))
            return false
        }
        let result = executeFileCommands(batch.command, hasProtectedFiles: paths.contains { $0.isProtected })
        let moved = batch.confirmed(in: result.output)
        guard !moved.isEmpty else { return false }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                registerRemoval(filePairs: moved, folderName: appName, bundleFolderPath: batch.folder.path)
            }
        } else {
            DispatchQueue.main.sync {
                self.registerRemoval(filePairs: moved, folderName: appName, bundleFolderPath: batch.folder.path)
            }
        }
        if moved.count != paths.count {
            FileHandle.standardError.write(Data("Moved \(moved.count) of \(paths.count) items to Trash.\n".utf8))
        }
        return moved.count == paths.count
    }

    func deleteFiles(at urls: [URL], bundleName: String? = nil) -> Bool {
        // Filter out invalid/dangerous paths before deletion
        let validURLs = urls.filter { validatePath($0.path) }

        // If no valid paths remain, return early
        guard !validURLs.isEmpty else {
            printOS("⚠️ All paths were blocked - no files deleted")
            return false
        }

        // Log if any paths were filtered out
        if validURLs.count < urls.count {
            printOS("⚠️ Filtered out \(urls.count - validURLs.count) dangerous path(s)")
        }
        let trashPath = (NSHomeDirectory() as NSString).appendingPathComponent(".Trash")

        var tempFilePairs: [(trashURL: URL, originalURL: URL)] = []
        var seenFileNames: [String: Int] = [:]

        let hasProtectedFiles = validURLs.contains { $0.isProtected }

        // Create bundle folder name with app name and timestamp
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let timestamp = dateFormatter.string(from: Date())

        let folderName: String
        if let customBundleName = bundleName {
            folderName = customBundleName
        } else if !AppState.shared.appInfo.appName.isEmpty {
            folderName = AppState.shared.appInfo.appName
        } else {
            // Fallback for plugins: use the first file's name or "Mixed Files"
            if let firstFile = validURLs.first {
                folderName = firstFile.deletingPathExtension().lastPathComponent
            } else {
                folderName = "Mixed Files"
            }
        }

        let bundleFolderName = "\(folderName.replacingOccurrences(of: "/", with: "-"))_\(timestamp)"
        let bundleFolderPath = (trashPath as NSString).appendingPathComponent(bundleFolderName)
        let bundleFolderURL = URL(fileURLWithPath: bundleFolderPath)

        // Create the bundle folder first
        let createFolderCommand = "/bin/mkdir -p \(ReviewedTrashBatch.quote(bundleFolderPath))"

        let mvCommands = validURLs.map { file -> String in
            let baseName = file.lastPathComponent
            var count = seenFileNames[baseName] ?? 0
            var finalName = baseName

            // Check for duplicate names within the bundle folder
            repeat {
                if count > 0 {
                    finalName = "\(baseName)-\(count)"
                }
                count += 1
            } while FileManager.default.fileExists(atPath: (bundleFolderPath as NSString).appendingPathComponent(finalName))

            seenFileNames[baseName] = count

            let destinationURL = bundleFolderURL.appendingPathComponent(finalName)
            tempFilePairs.append((trashURL: destinationURL, originalURL: file))

            let source = ReviewedTrashBatch.quote(file.path)
            let destination = ReviewedTrashBatch.quote(destinationURL.path)
            return "/bin/mv \(source) \(destination)"
        }.joined(separator: " ; ")

        // Combine folder creation and file moves
        let finalCommands = "\(createFolderCommand) ; \(mvCommands)"
        let filePairs = tempFilePairs

        if executeFileCommands(finalCommands, hasProtectedFiles: hasProtectedFiles).success {
            Task { @MainActor in
                self.registerRemoval(filePairs: filePairs, folderName: folderName, bundleFolderPath: bundleFolderPath)
            }

            // Play trash sound after successful deletion
            playTrashSound()

            return true
        }
        updateOnMain { AppState.shared.trashError = true }
        return false
    }

    // Synchronous callers outside the app review and restore flows.
    private func executeFileCommands(_ commands: String, hasProtectedFiles: Bool) -> (success: Bool, output: String) {
        let semaphore = DispatchSemaphore(value: 0)
        var outcome = (success: false, output: "")

        // Try privileged wrapper (helper tool or Authorization Services)
        Task {
            defer { semaphore.signal() }
            do {
                let result = try await runSUCommand(
                    commands,
                    errorContext: "Move to Trash failed"
                )
                outcome = result
                if !result.success {
                    printOS("Trash Error: \(result.output)")
                    if !hasProtectedFiles && result.output.isEmpty {
                        outcome = runDirectShellCommand(command: commands)
                    }
                }
            } catch {
                printOS("File operation failed: \(error.localizedDescription)")
            }
        }
        semaphore.wait()

        return outcome
    }

    // Helper to run direct non-privileged shell commands
    private func runDirectShellCommand(command: String) -> (Bool, String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", command]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe

        do { try task.run() }
        catch { return (false, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let output = String(data: data, encoding: .utf8) ?? ""

        if output.lowercased().contains("permission denied") {
            return (false, output)
        }

        return (task.terminationStatus == 0, output)
    }

}

extension URL {
    var isProtected: Bool {
        !FileManager.default.isWritableFile(atPath: self.path)
    }
}
