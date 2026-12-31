// Pear Review additions. Distributed under LICENSE.md.
import Darwin
import Foundation

/// Export the reviewed selection without recopying its contents to a shared
/// staging tree or deriving a filesystem path from an application's name.
enum ReviewArchive {
    enum Failure: Error {
        case unsafeSelection, destinationInsideSelection, changed, failed
    }

    static func name(for app: String) -> String {
        let filtered = app.unicodeScalars.map { character -> String in
            if character == "/" || character == ":" || CharacterSet.controlCharacters.contains(character) {
                return "-"
            }
            return String(character)
        }.joined()
        var short = ""
        for character in filtered {
            guard short.utf8.count + character.utf8.count <= 160 else { break }
            short.append(character)
        }
        return short.isEmpty ? "PearReview.tar" : "Bundle-\(short).tar"
    }

    private static func temporaryFile(in directory: URL) throws -> (String, FileHandle) {
        var template = directory.appendingPathComponent(".pear-archive.XXXXXX", isDirectory: false).path.utf8CString
        let fd = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard fd >= 0 else { throw Failure.failed }
        let name = String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return (name, FileHandle(fileDescriptor: fd, closeOnDealloc: true))
    }

    @concurrent
    static func save(_ selection: Set<URL>, reviewed: [URL: FileReviewIdentity], to destination: URL,
                     roots: [URL] = [FileManager.default.homeDirectoryForCurrentUser,
                                     URL(fileURLWithPath: "/Applications", isDirectory: true),
                                     URL(fileURLWithPath: "/Library", isDirectory: true)]) async throws {
        let allowed = roots.map { ScanPath.key($0.path) + "/" }
        guard !selection.isEmpty, selection.allSatisfy({ file in
            FileReviewSelection.canSelect(file) && allowed.contains(where: ScanPath.key(file.path).hasPrefix)
        }) else { throw Failure.unsafeSelection }
        guard FileReviewIdentity.matches(selection, reviewed: reviewed) else { throw Failure.changed }
        let parent = destination.deletingLastPathComponent()
        guard destination.isFileURL, destination.pathExtension.lowercased() == "tar",
              ScanPath.physicalType(parent) == S_IFDIR else { throw Failure.failed }
        let target = ScanPath.key(destination.path)
        let entries = ScanPath.uniqueRoots(Array(selection)).map { ScanPath.key($0.path) }
        guard !entries.contains(where: { ScanPath.isUnder(target.lowercased(), $0.lowercased()) }) else {
            throw Failure.destinationInsideSelection
        }
        let original = FileReviewIdentity(destination)
        guard original == nil || original?.kind == S_IFREG else { throw Failure.failed }

        // A NUL-delimited input file supports literal line breaks and selections
        // larger than ARG_MAX. Unlink the list before spawning the subprocess.
        let (listName, list) = try temporaryFile(in: FileManager.default.temporaryDirectory)
        defer { try? list.close() }
        guard unlink(listName) == 0 else { throw Failure.failed }
        var names = Data()
        for entry in entries {
            names.append(contentsOf: entry.utf8.dropFirst())
            names.append(0)
        }
        try list.write(contentsOf: names)
        try list.seek(toOffset: 0)

        let (temporary, output) = try temporaryFile(in: parent)
        var published = false
        defer {
            try? output.close()
            if !published { unlink(temporary) }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["-c", "-f", "-", "-C", "/", "--null", "-T", "-"]
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8"]
        process.standardInput = list
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        process.waitUntilExit()
        try output.close()
        try Task.checkCancellation()
        guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw Failure.failed }
        guard FileReviewIdentity.matches(selection, reviewed: reviewed),
              FileReviewIdentity(destination) == original else { throw Failure.changed }
        let result = original == nil ? renamex_np(temporary, target, UInt32(RENAME_EXCL)) : rename(temporary, target)
        guard result == 0 else { throw Failure.failed }
        published = true
    }
}
