// Modified for the personal Pear Review build on 2026-12-30.
//
//  GlobalConsoleManager.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 11/13/24.
//

import Foundation
import SwiftUI

/// Console state persisted across app launches
struct ConsoleState: Codable {
    var isOpen: Bool
    var height: Double

    static let adjustableHeights = 150.0...400.0
    static let `default` = ConsoleState(isOpen: false, height: 200)

    static func clampedHeight(_ value: Double) -> Double {
        guard value.isFinite else { return Self.default.height }
        return min(adjustableHeights.upperBound, max(adjustableHeights.lowerBound, value.rounded()))
    }
}

/// Only the console view observes log output. Closing the console keeps the
/// latest 300 lines available without invalidating the window for every write.
final class ConsoleLog: ObservableObject {
    @MainActor @Published private(set) var revision: UInt = 0
    @MainActor private var storage = ""
    @MainActor private var skippedBytes = 0
    @MainActor private var breaks = 0
    @MainActor private(set) var hasEarlierLines = false

    @MainActor var output: String {
        if skippedBytes == 0 { return storage }
        return String(decoding: storage.utf8.dropFirst(skippedBytes), as: UTF8.self)
    }

    @MainActor var lineCount: Int {
        breaks + (storage.isEmpty || storage.utf8.last == 10 ? 0 : 1)
    }

    @MainActor func append(_ text: String, source: String?, visible: Bool) {
        guard !text.isEmpty else { return }
        if let source, !source.isEmpty, storage.isEmpty || storage.utf8.last == 10 {
            storage.append("[\(source)] ")
        }
        storage.append(text)
        for byte in text.utf8 where byte == 10 { breaks += 1 }
        if visible {
            revision &+= 1
        } else {
            keepRecentLines()
        }
    }

    @MainActor func keepRecentLines() {
        let excess = lineCount - 300
        guard excess > 0 else { return }
        var bytes = storage.utf8.dropFirst(skippedBytes)
        for _ in 0..<excess {
            guard let newline = bytes.firstIndex(of: 10) else { break }
            bytes = bytes[bytes.index(after: newline)...]
            breaks -= 1
        }
        hasEarlierLines = true
        skippedBytes = storage.utf8.count - bytes.count
        // Reclaim a discarded prefix in batches rather than copying the
        // entire tail each time a line scrolls off the hidden console.
        if skippedBytes >= 64 * 1024 { compact() }
    }

    @MainActor func compact() {
        guard skippedBytes > 0 else { return }
        storage = output
        skippedBytes = 0
    }

    @MainActor func clear() {
        storage = ""
        skippedBytes = 0
        breaks = 0
        hasEarlierLines = false
        revision &+= 1
    }
}

final class GlobalConsoleManager: ObservableObject {
    static let shared = GlobalConsoleManager()
    let log = ConsoleLog()

    @MainActor @Published var isOperationRunning = false
    @MainActor @Published var showConsole = false {
        didSet {
            if showConsole { log.compact() } else { log.keepRecentLines() }
        }
    }
    @MainActor @Published var consoleHeight: Double = 200

    private init() {}

    @MainActor func appendOutput(_ text: String, source: String? = nil) {
        log.append(text, source: source, visible: showConsole)
    }

    @MainActor func clearOutput() { log.clear() }
}
