// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Homebrew can run an independent package uninstaller. Offer it only for
/// the reviewed bundle, and never infer consent from a partial file move.
struct ReviewedCask: Equatable {
    let token: String
    let bundle: URL

    init?(enabled: Bool, name: String?, app: URL, wrapped: Bool, targets: Set<URL>) {
        guard enabled, let name, !name.isEmpty else { return nil }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard (parts.count == 1 || parts.count == 3), parts.allSatisfy({ part in
            guard let first = part.first, first.isLetter || first.isNumber else { return false }
            return part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.+@".contains($0)) }
        }) else { return nil }
        let wrapper = app.deletingLastPathComponent().deletingLastPathComponent()
        guard let target = targets.first(where: {
            $0.path == app.path || (wrapped && $0.path == wrapper.path)
        }), target.pathExtension.lowercased() == "app", FileReviewSelection.canSelect(target) else { return nil }
        token = name
        bundle = target
    }

    // File review never requests zap, force, global cleanup, or removal of
    // unrelated dependencies. The Homebrew package manager has its own UI.
    var arguments: [String] { ["uninstall", "--cask", token] }
    var environment: [String: String] { ["HOMEBREW_NO_AUTOREMOVE": "1"] }

    func canRun(targets: Set<URL>, moved: Set<URL>) -> Bool {
        moved.contains(bundle) && moved == targets
    }
}

/// Drain both pipes concurrently. Reading stdout to EOF first can stall the
/// child indefinitely when diagnostics fill stderr. Blocking reads and waits
/// run outside the main thread and the cooperative concurrency pool.
struct BrewProcessOutput: Sendable {
    let output: String
    let error: String
    let status: Int32

    static func collect(_ process: Process, stdout: Pipe, stderr: Pipe,
                        onOutput: @escaping @Sendable (String) -> Void) async -> Self {
        async let diagnostics = read(stderr.fileHandleForReading)
        async let messages = read(stdout.fileHandleForReading, onOutput: onOutput)
        let (out, err) = await (messages, diagnostics)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                process.waitUntilExit()
                continuation.resume(returning: Self(output: out, error: err, status: process.terminationStatus))
            }
        }
    }

    private static func read(_ handle: FileHandle, onOutput: (@Sendable (String) -> Void)? = nil) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                var data = Data()
                var sent = 0
                while true {
                    let chunk = handle.availableData
                    guard !chunk.isEmpty else { break }
                    data.append(chunk)
                    // A multibyte character can be split between pipe reads.
                    if let onOutput {
                        if let text = String(data: data[sent...], encoding: .utf8) {
                            onOutput(text)
                            sent = data.count
                        } else if data.count - sent > 128 * 1024 {
                            // Malformed output must not rescan an increasing
                            // prefix of the stream on every read.
                            onOutput(String(decoding: data[sent...], as: UTF8.self))
                            sent = data.count
                        }
                    }
                }
                if sent < data.count { onOutput?(String(decoding: data[sent...], as: UTF8.self)) }
                continuation.resume(returning: String(decoding: data, as: UTF8.self))
            }
        }
    }
}
