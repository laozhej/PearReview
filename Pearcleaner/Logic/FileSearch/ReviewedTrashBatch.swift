// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Paths are always single shell arguments. The existing authorization service
/// can report successful launch even when an individual move fails, so accept
/// only receipts generated after that particular move.
struct ReviewedTrashBatch {
    typealias Pair = (trashURL: URL, originalURL: URL)
    let folder: URL
    let pairs: [Pair]
    let command: String
    private let receipt: String

    init?(targets: Set<URL>, reviewed: [URL: FileReviewIdentity], appName: String, trash: URL) {
        guard targets.allSatisfy(FileReviewSelection.canSelect),
              FileReviewIdentity.matches(targets, reviewed: reviewed) else { return nil }

        let token = UUID().uuidString
        let date = DateFormatter()
        date.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let name = String(appName.replacingOccurrences(of: "/", with: "-").prefix(40))
        let folder = trash.appendingPathComponent("\(name)_\(date.string(from: Date()))_\(token.prefix(8))",
                                                  isDirectory: true)
        let receipt = "m-\(token.prefix(12))-"
        var pairs: [Pair] = []
        // Preflight every entry before moving the first one. Check the same
        // device and inode again after waiting for the authorization dialog.
        var checks: [String] = []
        var moves: [String] = []
        var names: Set<String> = []
        for file in targets.sorted(by: { $0.path < $1.path }) {
            guard let identity = reviewed[file], !identity.locked else { return nil }
            let base = file.lastPathComponent
            var destination = base
            var suffix = 1
            while !names.insert(destination.lowercased()).inserted {
                destination = "\(base)-\(suffix)"
                suffix += 1
            }
            let output = folder.appendingPathComponent(destination, isDirectory: file.hasDirectoryPath)
            let source = Self.quote(file.path)
            let key = "\(identity.device):\(identity.inode)"
            checks.append("[ \"$(/usr/bin/stat -f '%d:%i' \(source))\" = '\(key)' ] || exit 1")
            let move = Self.move(source: file, destination: output)
            moves.append("if \(move); then printf '\\n\(receipt)\(pairs.count)\\n'; fi")
            pairs.append((output, file))
        }
        self.folder = folder
        self.pairs = pairs
        self.receipt = receipt
        command = (checks + ["/bin/mkdir \(Self.quote(folder.path)) || exit 1"] + moves).joined(separator: "\n")
    }

    func confirmed(in output: String) -> [Pair] {
        let lines = Set(output.split(whereSeparator: \.isNewline).map(String.init))
        return pairs.indices.compactMap { lines.contains(receipt + String($0)) ? pairs[$0] : nil }
    }

    static func quote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // Refuse existing destinations (including dangling links and folders).
    // A skipped move can return success with -n, so verify both ends.
    static func move(source: URL, destination: URL) -> String {
        let from = quote(source.path), to = quote(destination.path)
        return "[ ! -e \(to) ] && [ ! -L \(to) ] && /bin/mv -n \(from) \(to)"
            + " && [ ! -e \(from) ] && [ ! -L \(from) ] && { [ -e \(to) ] || [ -L \(to) ]; }"
    }

    struct Restore {
        enum Problem: String { case conflict, missing, failed }
        struct Report {
            let restored: Set<Int>
            let problem: Problem?
            let paths: [String]
        }

        private let receipt: String
        private let pairs: [Pair]
        let command: String

        init?(_ pairs: [Pair]) {
            guard let first = pairs.first else { return nil }
            let parent = first.trashURL.deletingLastPathComponent()
            guard parent.path != "/",
                  pairs.allSatisfy({ $0.trashURL.deletingLastPathComponent().path == parent.path }),
                  Set(pairs.map(\.originalURL.path)).count == pairs.count,
                  Set(pairs.map(\.trashURL.path)).count == pairs.count else { return nil }
            self.pairs = pairs
            let token = UUID().uuidString
            receipt = token
            let directory = quote(parent.path)
            // Report handled errors in-band. A nonzero exit from the helper
            // would otherwise cause a second authorization attempt.
            var checks = ["[ -d \(directory) ] && [ ! -L \(directory) ] || exit 0"]
            var moves: [String] = []
            for (index, pair) in pairs.enumerated() {
                let from = quote(pair.trashURL.path), to = quote(pair.originalURL.path)
                func failure(_ kind: Problem) -> String {
                    "{ printf '\\n\(token)-\(kind.rawValue)-\(index)\\n'; exit 0; }"
                }
                checks.append("[ -e \(from) ] || [ -L \(from) ] || \(failure(.missing))")
                checks.append("{ [ ! -e \(to) ] && [ ! -L \(to) ]; } || \(failure(.conflict))")
                let restore = move(source: pair.trashURL, destination: pair.originalURL)
                moves.append("\(restore) || \(failure(.failed))")
                moves.append("printf '\\n\(token)-ok-\(index)\\n'")
            }
            // Leave any unexpected contents in place.
            if parent.lastPathComponent.contains("_") { moves.append("/bin/rmdir \(directory) || :") }
            command = (checks + moves).joined(separator: "\n")
        }

        func report(in output: String) -> Report {
            let lines = Set(output.split(whereSeparator: \.isNewline).map(String.init))
            let restored = Set(pairs.indices.filter { lines.contains("\(receipt)-ok-\($0)") })
            if restored.count == pairs.count { return Report(restored: restored, problem: nil, paths: []) }
            for index in pairs.indices where !restored.contains(index) {
                for kind in [Problem.conflict, .missing, .failed]
                where lines.contains("\(receipt)-\(kind.rawValue)-\(index)") {
                    let pair = pairs[index]
                    return Report(restored: restored, problem: kind,
                                  paths: [kind == .missing ? pair.trashURL.path : pair.originalURL.path])
                }
            }
            return Report(restored: restored, problem: .failed, paths: [])
        }

        func confirmed(in output: String) -> Bool { report(in: output).problem == nil }
    }
}
