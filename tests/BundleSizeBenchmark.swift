// Personal Pear Review additions. Run from scripts/benchmark-size.sh.
import CoreServices
import Foundation

@main
enum BundleSizeBenchmark {
    // Same .fileSizeKey enumeration as totalSizeOnDisk in Lipo.swift. Treat
    // access failures as invalid samples so a partial result cannot win.
    static func foundationSize(_ url: URL, cancellation: Progress) throws -> Int64 {
        var failure: Error?
        guard let entries = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey], errorHandler: { _, error in
                failure = error
                return false
            }) else { throw CocoaError(.fileReadUnknown) }
        var bytes: Int64 = 0
        for case let item as URL in entries {
            if cancellation.isCancelled { throw CancellationError() }
            if let size = try item.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                bytes += Int64(size)
            }
        }
        if let failure { throw failure }
        return bytes
    }

    static func median(_ samples: [Double]) -> Double {
        let values = samples.sorted()
        return (values[(samples.count - 1) / 2] + values[samples.count / 2]) / 2
    }

    static func run(_ path: String, runs: Int) throws {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard url.pathExtension == "app", try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        else { throw CocoaError(.fileReadInvalidFileName) }
        var old: [Double] = [], new: [Double] = []
        var expected: Int64?
        let token = Progress(totalUnitCount: -1)
        for round in 0..<runs {
            for reference in [round.isMultiple(of: 2), !round.isMultiple(of: 2)] {
                let start = DispatchTime.now()
                let bytes: Int64 = try autoreleasepool {
                    if reference { return try foundationSize(url, cancellation: token) }
                    guard let size = FileTreeSize.measure(url, cancellation: token, work: .review) else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    return size
                }
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
                if let expected, bytes != expected {
                    print("\(path) changed or gave different totals (\(expected) and \(bytes) bytes)")
                    exit(1)
                }
                expected = bytes
                if reference { old.append(ms) } else { new.append(ms) }
            }
        }
        let before = median(old), after = median(new)
        print("\(url.lastPathComponent)  \(expected ?? 0) bytes  \(runs) pairs  "
              + String(format: "Foundation %.2f ms  FTS %.2f ms  %.2fx", before, after, before / after))
    }

    // Time only the size phase. Both schedules see the same Spotlight hints
    // and perform full physical walks. Do not drop an unreadable result.
    static func appList(_ paths: [String], runs: Int) throws {
        let urls = paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter { $0.pathExtension.lowercased() == "app" && ScanPath.physicalType($0) == S_IFDIR }
        guard !urls.isEmpty else { throw CocoaError(.fileReadInvalidFileName) }
        let hints = urls.map { url -> Int64 in
            guard let item = MDItemCreate(nil, url.path as CFString) else { return 0 }
            return MDItemCopyAttribute(item, "kMDItemLogicalSize" as CFString) as? Int64 ?? 0
        }
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let queue = DispatchQueue(label: "local.tools.PearReview.sizeBenchmark", qos: .utility)
        var reference: [Int: Int64]?
        var fixed: [Double] = [], adaptive: [Double] = []
        for round in 0..<runs {
            for baseline in [round.isMultiple(of: 2), !round.isMultiple(of: 2)] {
                // The eight-core budget uses two workers and no subtree split.
                let plan = AppListSizePlan(hints: hints, processors: baseline ? 8 : cores)
                let token = Progress(totalUnitCount: -1)
                let lock = NSLock()
                var sizes: [Int: Int64] = [:]
                let start = DispatchTime.now()
                queue.sync {
                    DispatchQueue.concurrentPerform(iterations: plan.workers) { _ in
                        while let index = plan.next() {
                            let size = FileTreeSize.measure(urls[index], cancellation: token, work: plan.work(for: index))
                            lock.withLock { sizes[index] = size }
                        }
                    }
                }
                let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
                for index in urls.indices {
                    guard let size = sizes[index], reference == nil || reference?[index] == size else {
                        print("Changed, unreadable or inconsistent bundle: \(urls[index].path)")
                        throw CocoaError(.fileReadUnknown)
                    }
                }
                reference = sizes
                if baseline { fixed.append(ms) } else { adaptive.append(ms) }
            }
        }
        let budget = AppListSizePlan(hints: hints)
        let split = urls.indices.contains { budget.work(for: $0) == .largeAppList }
        print("\(urls.count) apps  \(hints.filter { $0 > 0 }.count) indexed  \(runs) pairs  "
              + "\(budget.workers) workers  split: \(split)  identical logical sizes")
        print(String(format: "Two workers %.2f ms  adaptive %.2f ms", median(fixed), median(adaptive)))
    }

    static func main() {
        var args = CommandLine.arguments
        let list = args.dropFirst().first == "--app-list"
        if list { args.remove(at: 1) }
        guard args.count >= 3, let runs = Int(args[1]), runs > 0 else {
            print("Usage: bash scripts/benchmark-size.sh [--app-list] PAIRS /path/to/App.app [...]")
            exit(2)
        }
        if list {
            do { try appList(Array(args.dropFirst(2)), runs: runs) }
            catch { print(error.localizedDescription); exit(1) }
            return
        }
        for path in args.dropFirst(2) {
            do { try run(path, runs: runs) }
            catch {
                print("\(path) could not be measured. \(error.localizedDescription)")
                exit(1)
            }
        }
    }
}
