// Personal Pear Review additions. No Homebrew installation required.
import Foundation

enum ReviewedCaskTests {
    private final class Capture: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = ""
        func append(_ text: String) { lock.withLock { buffer.append(text) } }
        var output: String { lock.withLock { buffer } }
    }

    static func run(in root: URL) async throws {
        let app = root.appendingPathComponent("Test.app", isDirectory: true)
        let cache = root.appendingPathComponent("Cache")
        let targets: Set<URL> = [app, cache]
        func plan(_ name: String?, enabled: Bool = true, selection: Set<URL>? = nil) -> ReviewedCask? {
            ReviewedCask(enabled: enabled, name: name, app: app, wrapped: false, targets: selection ?? targets)
        }
        precondition(plan("test", enabled: false) == nil && plan("test", selection: [cache]) == nil)
        precondition(plan(nil) == nil)
        for invalid in ["", "--zap", "test test", "a/b", "a/../c", "a//c", "test\nx", "/tmp/test", "test.rb;"] {
            precondition(plan(invalid) == nil)
        }
        let cask = plan("sample/tap/test@2")!
        precondition(cask.arguments == ["uninstall", "--cask", "sample/tap/test@2"])
        precondition(cask.environment["HOMEBREW_NO_AUTOREMOVE"] == "1")
        precondition(cask.canRun(targets: targets, moved: targets))
        precondition(!cask.canRun(targets: targets, moved: [app]))
        precondition(!cask.canRun(targets: [cache], moved: [cache]))
        let wrapped = app.appendingPathComponent("Wrapper/Inner.app")
        precondition(ReviewedCask(enabled: true, name: "test", app: wrapped, wrapped: true, targets: targets)?.bundle == app)
        let old = root.appendingPathComponent(".Trash/Test.app")
        precondition(ReviewedCask(enabled: true, name: "test", app: old, wrapped: false, targets: [old]) == nil)

        // The child writes more diagnostics than fit in a pipe, then a long
        // stdout stream and finally exits with a nonzero code and no "Error".
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", """
            /usr/bin/head -c 1048576 /dev/zero >&2
            /usr/bin/head -c 1048576 /dev/zero
            printf '雪松🌲\\n'
            exit 17
            """]
        let out = Pipe(), err = Pipe(), captured = Capture()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: watchdog)
        defer { watchdog.cancel() }
        let result = await BrewProcessOutput.collect(process, stdout: out, stderr: err) { captured.append($0) }
        precondition(result.status == 17 && result.error.utf8.count == 1_048_576)
        precondition(result.output.utf8.count == 1_048_576 + "雪松🌲\n".utf8.count)
        precondition(result.output.hasSuffix("雪松🌲\n") && result.output == captured.output)
        print("PASS: explicit cask scope, partial moves, separate output pipes, exit status and streamed Unicode")
    }
}
