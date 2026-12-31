// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation
import Combine

enum ConsoleLogTests {
    @MainActor static func run() {
        let manager = GlobalConsoleManager.shared
        precondition(ConsoleState.clampedHeight(100) == 150)
        precondition(ConsoleState.clampedHeight(278.6) == 279)
        precondition(ConsoleState.clampedHeight(550) == 400)
        precondition(ConsoleState.clampedHeight(.nan) == ConsoleState.default.height)
        let log = manager.log
        manager.showConsole = false
        manager.clearOutput()
        var windowChanges = 0
        let subscription = manager.objectWillChange.sink { windowChanges += 1 }
        defer { subscription.cancel() }
        let revision = log.revision

        for i in 1...10_000 {
            manager.appendOutput("目录 \(i) 🍐\n", source: "Apps")
        }
        precondition(windowChanges == 0 && log.revision == revision)
        let last300 = (9_701...10_000).map { "[Apps] 目录 \($0) 🍐\n" }.joined()
        precondition(log.output == last300 && log.lineCount == 300 && log.hasEarlierLines)
        manager.showConsole = true
        precondition(log.output == last300)
        let changesAtOpen = windowChanges
        manager.appendOutput("partial ", source: "Scan")
        manager.appendOutput("line\r\n", source: "Scan")
        manager.appendOutput("next", source: "Scan")
        precondition(log.output.hasSuffix("[Scan] partial line\r\n[Scan] next"))
        precondition(log.lineCount == 302 && log.revision > revision && windowChanges == changesAtOpen)
        manager.showConsole = false
        precondition(log.output.hasPrefix("[Apps] 目录 9703 🍐\n") && log.lineCount == 300)
        manager.clearOutput()
        precondition(log.output.isEmpty && !log.hasEarlierLines && log.lineCount == 0)
        manager.appendOutput((1...501).map { "\($0)\n" }.joined())
        precondition(log.lineCount == 300 && log.output.hasPrefix("202\n") && log.output.hasSuffix("501\n"))
        manager.clearOutput()
        print("PASS: console visibility, 10,000 hidden messages, rolling history, Unicode and split lines")
    }
}
