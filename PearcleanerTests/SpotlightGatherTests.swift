// Personal Pear Review additions. Distributed under LICENSE.md.
import XCTest

final class SpotlightGatherTests: XCTestCase {
    private final class Query: NSMetadataQuery, @unchecked Sendable {
        enum Behavior { case failure, immediate, stalled }
        let behavior: Behavior
        let begun = DispatchSemaphore(value: 0)
        let didStopSignal = DispatchSemaphore(value: 0)
        var frozen = false

        init(_ behavior: Behavior) {
            self.behavior = behavior
            super.init()
        }

        override func start() -> Bool {
            XCTAssertTrue(OperationQueue.current === operationQueue)
            begun.signal()
            if behavior == .immediate {
                NotificationCenter.default.post(name: .NSMetadataQueryDidFinishGathering, object: self)
            }
            return behavior != .failure
        }
        override func disableUpdates() {
            XCTAssertTrue(OperationQueue.current === operationQueue)
            frozen = true
        }
        override func stop() {
            XCTAssertTrue(OperationQueue.current === operationQueue)
            didStopSignal.signal()
        }
    }

    func testCompletionIsObservedEvenWhenPostedFromStart() {
        let query = Query(.immediate)
        let reader = SpotlightGather(query)
        XCTAssertEqual(reader.wait(deadline: .now() + 2, cancellation: Progress(totalUnitCount: -1)), .ready)
        XCTAssertTrue(query.frozen)
        reader.stop()
        XCTAssertEqual(query.didStopSignal.wait(timeout: .now() + 2), .success)
    }

    func testFailureAndTimeoutNeverExposePartialResults() {
        let query = Query(.failure)
        let reader = SpotlightGather(query)
        XCTAssertEqual(reader.wait(deadline: .now() + 2, cancellation: Progress(totalUnitCount: -1)), .unavailable)
        reader.stop()
        XCTAssertFalse(query.frozen)
        let late = Query(.stalled)
        let session = SpotlightGather(late)
        XCTAssertEqual(session.wait(deadline: .now() + 0.15, cancellation: Progress(totalUnitCount: -1)), .timedOut)
        NotificationCenter.default.post(name: .NSMetadataQueryDidFinishGathering, object: late)
        session.stop()
        XCTAssertEqual(late.didStopSignal.wait(timeout: .now() + 2), .success)
        XCTAssertFalse(late.frozen)
    }

    func testCancellationAndIndependentObservers() {
        let query = Query(.stalled)
        let unrelated = Query(.immediate)
        let reader = SpotlightGather(query)
        let progress = Progress(totalUnitCount: -1)
        DispatchQueue.global().async {
            guard query.begun.wait(timeout: .now() + 1) == .success else { return }
            NotificationCenter.default.post(name: .NSMetadataQueryDidFinishGathering, object: unrelated)
            progress.cancel()
        }
        XCTAssertEqual(reader.wait(deadline: .now() + 2, cancellation: progress), .cancelled)
        reader.stop()
        XCTAssertEqual(query.didStopSignal.wait(timeout: .now() + 2), .success)
        XCTAssertFalse(query.frozen)
        let skipped = Query(.immediate)
        let second = SpotlightGather(skipped)
        XCTAssertEqual(second.wait(deadline: .now() + 2, cancellation: progress), .cancelled)
        XCTAssertEqual(skipped.begun.wait(timeout: .now()), .timedOut)
        second.stop()
    }
}
