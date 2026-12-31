// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Synthetic rows only. Each pair uses the same input and must agree on
/// every row ID, including ties. Do not time fixture creation or verification.
@main
struct FileSearchOrderingBenchmark {
    typealias Row = FileSearchResult
    typealias Key = KeyPathComparator<Row>

    static func sample(_ n: Int) -> [Row] {
        let labels = ["Café", "报告", "Ｃａｃｈｅ", "Index", "IMG", "Notes 2"]
        let root = URL(fileURLWithPath: "/tmp/ordering-sample", isDirectory: true)
        return (0..<n).map { i in
            let key = (i * 7919) % n
            let name = "\(labels[key % labels.count])-\(key).txt"
            return Row(url: root.appendingPathComponent(name, isDirectory: false),
                       name: name, type: key % 3 == 0 ? "TXT" : "LOG",
                       size: Int64(key % 953), dateModified: Date(timeIntervalSince1970: Double(key)),
                       isDirectory: false, identity: nil)
        }
    }

    static func main() async throws {
        let count = CommandLine.arguments.dropFirst().first.flatMap(Int.init) ?? 20_000
        let pairs = CommandLine.arguments.dropFirst(2).first.flatMap(Int.init) ?? 5
        precondition((1...500_000).contains(count) && (1...50).contains(pairs))
        let rows = sample(count)
        let columns: [(String, [Key])] = [
            ("name", [.init(\.name, order: .forward)]),
            ("size", [.init(\.size, order: .reverse)]),
            ("modified", [.init(\.dateModified, order: .reverse)]),
            ("type+size", [.init(\.type), .init(\.size, order: .reverse)])
        ]

        func elapsed(_ start: UInt64) -> Double {
            Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        }
        print("rows,column,pair,original_ms,candidate_ms")
        for (column, order) in columns {
            for pair in 0...pairs {
                var baseline: [Row] = [], sorted: [Row] = []
                var before = 0.0, after = 0.0
                for original in [pair.isMultiple(of: 2), !pair.isMultiple(of: 2)] {
                    let start = DispatchTime.now().uptimeNanoseconds
                    if original {
                        baseline = rows.sorted(using: order)
                        before = elapsed(start)
                    } else {
                        sorted = try await FileSearchOrdering.sorted(rows, using: order)
                        after = elapsed(start)
                    }
                }
                precondition(baseline.map(\.id) == sorted.map(\.id), "Order changed for \(column)")
                if pair > 0 { print("\(count),\(column),\(pair),\(before),\(after)") }
            }
        }
    }
}
