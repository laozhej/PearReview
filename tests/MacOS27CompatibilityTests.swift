// Modified for the personal Pear Review build on 2026-12-29.
// Run through scripts/check-macos27.sh; all fixtures are temporary and disposable.
import Foundation
import Security

@main
struct MacOS27CompatibilityTests {
    static func main() async throws {
        var reads: [UInt32] = []
        let fields = [kSecCodeInfoEntitlementsDict as String: ["id": "container"] as Any,
                      kSecCodeInfoTeamIdentifier as String: "TEAM" as Any]
        let together = AppSigningMetadata.load { flags in reads.append(flags); return fields }
        precondition(reads == [kSecCSRequirementInformation | kSecCSSigningInformation])
        precondition(together.teamIdentifier == "TEAM" && together.entitlements?["id"] as? String == "container")
        reads.removeAll()
        let partial = AppSigningMetadata.load { flags in
            reads.append(flags)
            return flags == kSecCSSigningInformation ? fields : nil
        }
        precondition(reads.count == 3 && partial.entitlements == nil && partial.teamIdentifier == "TEAM")
        let unsigned = AppSigningMetadata.read(URL(fileURLWithPath: "/no-such-pearcleaner-test.app"))
        precondition(unsigned.entitlements == nil && unsigned.teamIdentifier == nil)
        let unindexed = AppBundleIdentity(
            info: ["CFBundleIdentifier": "org.example.newapp", "CFBundleDisplayName": "", "CFBundleName": "New App"],
            metadata: [:], path: URL(fileURLWithPath: "/Applications/New App.app")
        )
        precondition(unindexed?.name == "New App" && unindexed?.version == "")
        let fallback = AppBundleIdentity(
            info: ["CFBundleIdentifier": "org.example.fixture", "CFBundleName": " "],
            metadata: [:], path: URL(fileURLWithPath: "/Applications/Fixture.app")
        )
        precondition(fallback?.name == "Fixture")
        precondition(AppBundleIdentity(info: [:], metadata: [:], path: URL(fileURLWithPath: "/tmp/Unrelated.app")) == nil)
        let id = "org.example.cedarfixture.a1b2c3d4"
        let matcher = AppDataDirectoryMatcher(bundleID: id, declaredNames: [id + ".shared"])
        let library = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("Library")
        let support = library.appendingPathComponent("Application Support")
        let sibling = support.appendingPathComponent(id + ".insiders", isDirectory: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: library.deletingLastPathComponent()) }
        precondition(matcher.isSiblingData(URL(fileURLWithPath: sibling.path, isDirectory: false)))
        precondition(matcher.isSiblingData(sibling.appendingPathComponent(id + ".plist")))
        precondition(matcher.isSiblingData(support.appendingPathComponent(id + "Studio", isDirectory: true)))
        precondition(!matcher.isSiblingData(support.appendingPathComponent(id.uppercased(), isDirectory: true)))
        precondition(!matcher.isSiblingData(support.appendingPathComponent(id + ".shared", isDirectory: true)))
        precondition(!matcher.isSiblingData(library.appendingPathComponent("Caches/" + id + ".ShipIt", isDirectory: true)))
        precondition(!matcher.isSiblingData(library.appendingPathComponent("Saved Application State/" + id + ".savedState", isDirectory: true)))
        let log = support.appendingPathComponent(id + ".log", isDirectory: false)
        try Data().write(to: log)
        precondition(!matcher.isSiblingData(log))
        let testHome = library.deletingLastPathComponent()
        SidebarTests.run()
        try SidebarTests.historyAndPreferences()
        try SettingsBackupTests.run()
        print("PASS: portable settings export, typed import, unknown fields, path and service exclusions, malformed backups")
        try await SidebarTests.checkDelivery()
        VolumeCapacityTests.run()
        UpdaterSidebarTests.run()
        try HomebrewCatalogTests.run()
        try AppArchitectureTests.run(in: testHome)
        ConsoleLogTests.run()
        FileReviewTests.run(in: testHome)
        try PackageReviewTests.run(in: testHome)
        try await ReviewedCaskTests.run(in: testHome)
        try ReviewedTrashTests.run(in: testHome)
        try await ReviewedTrashTests.history(in: testHome)
        try ScanPerformanceTests.run(in: testHome)
        try ScanAccuracyTests.run(in: testHome)
        try await FileSearchAccuracyTests.run(in: testHome)
        let repo = testHome.appendingPathComponent("Documents/Projects/Review-Demo")
        let worktree = testHome.appendingPathComponent("Documents/Other")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try Data().write(to: worktree.appendingPathComponent(".git"))
        precondition(AppDataDirectoryMatcher.isUserProject(repo, home: testHome))
        let canonicalHome = URL(fileURLWithPath: ScanPath.key(testHome.path), isDirectory: true)
        precondition(AppDataDirectoryMatcher.isUserProject(repo, home: canonicalHome))
        precondition(AppDataDirectoryMatcher.isUserProject(repo.appendingPathComponent("Sources/Pearcleaner"), home: testHome))
        precondition(AppDataDirectoryMatcher.isUserProject(worktree, home: testHome))
        precondition(!AppDataDirectoryMatcher.isUserProject(testHome.appendingPathComponent("Documents/Projects/Review-Demo-2"), home: testHome))
        precondition(!AppDataDirectoryMatcher.isUserProject(support, home: testHome))
        precondition(!AppDataDirectoryMatcher.isUserProject(log, home: testHome))
        let listing = library.appendingPathComponent("listing")
        try FileManager.default.createDirectory(at: listing, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: listing.appendingPathComponent("目录"), withIntermediateDirectories: false)
        try Data().write(to: listing.appendingPathComponent(".hidden"))
        try FileManager.default.createSymbolicLink(at: listing.appendingPathComponent("redirect"), withDestinationURL: support)
        var entries = [String: Bool]()
        let listingIssues = FileScanSession.collect(paths: [listing.path]) { _, session in
            ScanDirectory.read(listing, session: session) { entries[$0.name] = $0.isDirectory }
        }
        precondition(listingIssues.isEmpty && entries == ["目录": true, ".hidden": false])
        // A stalled filesystem read must not keep the caller waiting indefinitely.
        let start = Date()
        let issues = FileScanSession.collect(paths: ["blocked", "readable"], timeout: 0.05) { path, _ in
            if path == "blocked" { Thread.sleep(forTimeInterval: 0.25) }
        }
        precondition(Date().timeIntervalSince(start) < 0.2, "Directory reads exceeded the deadline")
        precondition(issues.map(\.path) == ["blocked"] && issues.first?.kind == .timedOut, "Completed paths were incorrectly marked unavailable")
        let unfinished = FileScanSession.collect(paths: ["unfinished"], timeout: 0.025) { _, session in
            while session.isActive { Thread.sleep(forTimeInterval: 0.001) }
        }
        precondition(unfinished.map(\.path) == ["unfinished"], "An interrupted enumeration was marked complete")

        // A late worker cannot introduce new errors into a completed scan.
        var completedSession: FileScanSession?
        let completed = FileScanSession.collect(paths: ["quick"], timeout: 3) { _, session in
            completedSession = session
        }
        precondition(completed.isEmpty && completedSession?.isActive == false)

        let lock = NSLock()
        var active = 0
        var peak = 0
        let normal = FileScanSession.collect(paths: (0..<24).map(String.init), timeout: 3) { _, _ in
            lock.lock()
            active += 1
            peak = max(peak, active)
            lock.unlock()
            Thread.sleep(forTimeInterval: 0.01)
            lock.lock()
            active -= 1
            lock.unlock()
        }
        precondition(normal.isEmpty)
        precondition(peak > 1 && peak <= 4, "Directory concurrency was not bounded")

        // Alphabetical sorting would block all four workers before reaching the preferred root.
        let gate = DispatchSemaphore(value: 0)
        var preferredVisits = 0
        _ = FileScanSession.collect(paths: ["z-preferred", "a", "b", "c", "d", "z-preferred"], timeout: 1) { path, _ in
            if path == "z-preferred" {
                lock.lock()
                preferredVisits += 1
                lock.unlock()
                for _ in 0..<4 { gate.signal() }
            } else {
                _ = gate.wait(timeout: .now() + 1.5)
            }
        }
        precondition(preferredVisits == 1, "The preferred directory was skipped or scanned twice")

        // The outer callback can return before children or grandchildren finish.
        // Overlapping tasks may legitimately refer to the same directory.
        var nestedVisits = 0
        let nested = FileScanSession.collect(paths: ["root"], timeout: 2) { _, root in
            for _ in 0..<2 {
                root.enqueue(path: "same") { child in
                    child.enqueue(path: "same/leaf") { _ in
                        lock.withLock { nestedVisits += 1 }
                    }
                }
            }
        }
        precondition(nested.isEmpty && nestedVisits == 2)

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let childPaths = [home + "/Documents/paused"] + (0..<7).map { "child-\($0)" }
        let blockedReads = DispatchSemaphore(value: 0)
        let timed = FileScanSession.collect(paths: ["root"], timeout: 0.3) { _, root in
            for path in childPaths {
                root.enqueue(path: path) { child in
                    child.reading(path: path + "/current-file")
                    _ = blockedReads.wait(timeout: .now() + 2)
                    child.recordFailure(path: "late", error: POSIXError(.EIO))
                }
            }
        }
        for _ in 0..<4 { blockedReads.signal() }
        let activePaths = timed.filter { $0.kind == .timedOut }.map(\.path)
        let queuedPaths = timed.filter { $0.kind == .notStarted }.map(\.path)
        precondition(activePaths.count == 4 && queuedPaths.count == 4)
        precondition(activePaths.allSatisfy { $0.hasSuffix("/current-file") })
        let interrupted = activePaths.map { String($0.dropLast("/current-file".count)) }
        precondition(Set(queuedPaths + interrupted) == Set(childPaths))

        // Privacy-prone roots and an unexpected slow ordinary directory may all
        // stall. Remaining ordinary roots and children must still finish.
        let privacyRoots = [
            home + "/Desktop", home + "/Documents/private",
            home + "/Library/Application Support/com.apple.sharedfilelist/recent",
            home + "/Library/Application Support/CallHistoryTransactions",
            home + "/Library/Application Support/CloudDocs/cache",
            home + "/Library/Application Support/MobileSync",
            home + "/Library/Containers/12345/Data"
        ]
        let slowOrdinary = "/ordinary-unexpected-slow-read"
        let metadataJob = home + "/Library/Containers"
        let ordinaryRoots = [home + "/Documents-archive", home + "/Library/Caches",
                             home + "/Library/Application Support/CloudDocs-archive"]
        let ordinaryChild = ordinaryRoots[1] + "/example"
        let releaseStalls = DispatchSemaphore(value: 0)
        var ordinaryVisits = Set<String>()
        let fair = FileScanSession.collect(paths: privacyRoots + [slowOrdinary] + ordinaryRoots, timeout: 0.4) { path, root in
            if privacyRoots.contains(path) || path == slowOrdinary {
                _ = releaseStalls.wait(timeout: .now() + 2)
            } else {
                lock.withLock { _ = ordinaryVisits.insert(path) }
                if path == ordinaryRoots[1] {
                    // Metadata and ordinary container enumeration can share a path.
                    root.enqueue(path: metadataJob, privacySensitive: true) { _ in
                        _ = releaseStalls.wait(timeout: .now() + 2)
                    }
                    root.enqueue(path: ordinaryChild) { _ in
                        lock.withLock { _ = ordinaryVisits.insert(ordinaryChild) }
                    }
                }
            }
        }
        for _ in 0..<4 { releaseStalls.signal() }
        let privacyJobs = Set(privacyRoots + [metadataJob])
        precondition(ordinaryVisits == Set(ordinaryRoots + [ordinaryChild]))
        precondition(fair.filter { $0.path == slowOrdinary }.map(\.kind) == [.timedOut])
        precondition(Set(fair.filter { privacyJobs.contains($0.path) }.map(\.path)) == privacyJobs)
        precondition(fair.filter { privacyJobs.contains($0.path) && $0.kind == .timedOut }.count == 1)
        precondition(fair.filter { $0.kind == .notStarted }.count == privacyJobs.count - 1)

        // Ordinary files must finish even if they run longer than the privacy grace
        // period. Keep both the blocked read and queued location in diagnostics.
        let gateForPrivacy = DispatchSemaphore(value: 0)
        let privacyStart = Date()
        let privacyOnly = FileScanSession.collect(
            paths: [home + "/Documents", home + "/Library/Caches/com.apple.Music", "ordinary"],
            timeout: 3, privacyIdleTimeout: 0.1
        ) { path, session in
            if path == "ordinary" {
                Thread.sleep(forTimeInterval: 0.2)
                session.enqueue(path: "ordinary/child") { child in
                    child.recordFailure(path: "ordinary/child", error: POSIXError(.EACCES))
                }
            } else {
                _ = gateForPrivacy.wait(timeout: .now() + 2)
            }
        }
        for _ in 0..<2 { gateForPrivacy.signal() }
        precondition(Date().timeIntervalSince(privacyStart) < 1.5)
        precondition(privacyOnly.count == 3)
        precondition(privacyOnly.filter { $0.kind == .notStarted }.count == 1)
        precondition(privacyOnly.filter { $0.kind == .timedOut }.count == 1)
        precondition(privacyOnly.first { $0.path == "ordinary/child" }?.kind == .permission)

        // A stalled privacy read and ordinary work overlap. Finishing the
        // ordinary job must not add another full privacy wait to the scan.
        let startedPrivacy = DispatchSemaphore(value: 0)
        let releasePrivacy = DispatchSemaphore(value: 0)
        let ordinaryDone = DispatchSemaphore(value: 0)
        let overlap = FileScanSession.collect(paths: [home + "/Documents", "ordinary"],
                                              timeout: 3, privacyIdleTimeout: 0.4) { path, session in
            if path == "ordinary" {
                precondition(startedPrivacy.wait(timeout: .now() + 1) == .success)
                Thread.sleep(forTimeInterval: 0.48)
                ordinaryDone.signal()
            } else {
                startedPrivacy.signal()
                precondition(ordinaryDone.wait(timeout: .now() + 2) == .success)
                if releasePrivacy.wait(timeout: .now() + 0.30) == .timedOut {
                    session.recordFailure(path: path, error: POSIXError(.EPERM))
                }
            }
        }
        releasePrivacy.signal()
        precondition(overlap.map(\.kind) == [.timedOut], "Ordinary work incorrectly restarted a stalled privacy read")

        // A stale, blocked kernel call should not multiply with every click.
        // Keep this separate from actual macOS privacy access. The reader
        // below only waits on a semaphore and never opens the named path.
        let simulatedPrivacyPath = home + "/Documents/Pearcleaner-test"
        let stalledGate = DispatchSemaphore(value: 0)
        let drained = DispatchGroup()
        let counterLock = NSLock()
        var starts = 0
        for _ in 0..<5 {
            let stalled = FileScanSession.collect(paths: [simulatedPrivacyPath],
                                                   timeout: 2, privacyIdleTimeout: 0.08) { _, _ in
                drained.enter()
                defer { drained.leave() }
                counterLock.withLock { starts += 1 }
                _ = stalledGate.wait(timeout: .now() + 3)
            }
            precondition(stalled.map(\.kind) == [.timedOut])
        }
        let other = FileScanSession.collect(paths: [home + "/Documents/Other"], timeout: 1) { _, _ in }
        precondition(other.isEmpty, "One blocked location stalled an unrelated scan")
        for _ in 0..<5 { stalledGate.signal() }
        precondition(drained.wait(timeout: .now() + 1) == .success)
        precondition(counterLock.withLock { starts } == 1, "Repeated privacy requests accumulated")
        let retry = FileScanSession.collect(paths: [simulatedPrivacyPath], timeout: 1) { _, session in
            session.recordFailure(path: simulatedPrivacyPath, error: POSIXError(.EPERM))
        }
        precondition(retry.map(\.kind) == [.permission], "A new scan must perform its own read")

        // A privacy worker reporting progress gets a fresh idle period.
        let advancing = FileScanSession.collect(paths: [home + "/Documents"], timeout: 2,
                                                privacyIdleTimeout: 0.20) { _, session in
            for step in 1...6 {
                Thread.sleep(forTimeInterval: 0.05)
                session.reading(path: "metadata/\(step)")
            }
        }
        precondition(advancing.isEmpty)
        let fullWait = FileScanSession.collect(paths: [home + "/Documents"], timeout: 2) { _, _ in
            Thread.sleep(forTimeInterval: 0.25)
        }
        precondition(fullWait.isEmpty)
        let empty = FileScanSession.collect(paths: [], timeout: 3) { _, _ in preconditionFailure() }
        precondition(empty.isEmpty)

        // Cancelling a scan must unblock its caller even if a read is still in the OS.
        let cancellation = Progress(totalUnitCount: -1)
        let unblock = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let cancelStart = Date()
        let cancelled = FileScanSession.collect(paths: ["slow"], timeout: 3, cancellation: cancellation) { _, session in
            cancellation.cancel()
            _ = unblock.wait(timeout: .now() + 2)
            precondition(!session.isActive)
            session.enqueue(path: "late") { _ in preconditionFailure("Cancelled job accepted work") }
            finished.signal()
        }
        unblock.signal()
        precondition(cancelled.isEmpty && Date().timeIntervalSince(cancelStart) < 1)
        precondition(finished.wait(timeout: .now() + 1) == .success)
        _ = FileScanSession.collect(paths: ["cancelled"], cancellation: cancellation) { _, _ in
            preconditionFailure("A cancelled scan started reading")
        }
        let replacement = Progress(totalUnitCount: -1)
        var replacementVisits = 0
        let replacementIssues = FileScanSession.collect(paths: ["new"], cancellation: replacement) { _, session in
            session.enqueue(path: "child") { _ in lock.withLock { replacementVisits += 1 } }
        }
        precondition(replacementIssues.isEmpty && replacementVisits == 1)

        var preview = FileScanPreview(request: replacement)
        preview.update(for: replacement, stage: .directories, paths: [log])
        precondition(preview.paths == [log])
        preview.update(for: replacement, stage: .sizes, paths: [support])
        preview.update(for: replacement, stage: .directories, paths: [sibling])
        preview.update(for: Progress(totalUnitCount: -1), stage: .sizes, paths: [sibling])
        precondition(preview.paths == [support] && preview.stage == .sizes)
        replacement.cancel()
        preview.update(for: replacement, stage: .sizes, paths: [sibling])
        precondition(preview.paths == [support])

        precondition(FileScanIssue.detail(path: "size", changed: false).kind == .sizeUnavailable)
        precondition(FileScanIssue.detail(path: "replaced", changed: true).kind == .other)
        let errors: [(String, NSError, FileScanIssue.Kind?)] = [
            ("privacy", NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)), .permission),
            ("denied", NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)), .permission),
            ("foundation", NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError), .permission),
            ("wrapped", NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
                                userInfo: [NSUnderlyingErrorKey: POSIXError(.EACCES) as NSError]), .permission),
            ("other", POSIXError(.EIO) as NSError, .other),
            ("missing", POSIXError(.ENOENT) as NSError, nil),
            ("optional", NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError), nil)
        ]
        let reported = FileScanSession.collect(paths: ["test"], timeout: 2) { _, session in
            for (path, error, _) in errors { session.recordFailure(path: path, error: error) }
        }
        let kinds = Dictionary(uniqueKeysWithValues: reported.map { ($0.path, $0.kind) })
        for (path, _, expected) in errors { precondition(kinds[path] == expected) }
        precondition(reported.allSatisfy { !$0.reason.isEmpty })

        if #available(macOS 27.0, *) {
            // This invalid path must never be opened or interpreted as an empty
            // permissions table on macOS 27, where database access was removed.
            let result = TCCQueryHelper.queryTCCDatabase(
                dbPath: "/nonexistent/compatibility-test.db",
                bundleIdentifier: "org.example.fixture", source: .user
            )
            switch result {
            case .success: preconditionFailure("Privacy database query was attempted")
            case .failure(let error):
                precondition(error.localizedDescription.contains("macOS 27"))
            }
            let all = await TCCQueryHelper.queryAllDatabases(bundleIdentifier: "org.example.fixture")
            precondition(!all.hasAnyPermissions && all.userError != nil && all.systemError != nil)
        }
        print("PASS: signing metadata and fallback, sibling data directories, Git project protection, preferred roots, scan deadline, bounded concurrency, privacy queue fairness, privacy idle limit, cancellation and preview ownership, nested scheduling, scan issue classification, and macOS 27 privacy compatibility")
    }
}
