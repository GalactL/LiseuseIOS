import Foundation
import XCTest
@testable import Liseuse

final class ReaderIdleTimerTests: XCTestCase {
    @MainActor
    private final class FakeScheduler {
        struct Entry {
            let delay: TimeInterval
            let fire: @MainActor () -> Void
            var isCancelled: Bool = false
        }

        private(set) var entries: [Entry] = []

        var activeEntryCount: Int {
            entries.filter { !$0.isCancelled }.count
        }

        func schedule(
            delay: TimeInterval,
            action: @escaping @MainActor () -> Void
        ) -> (@MainActor () -> Void) {
            let index = entries.count
            entries.append(Entry(delay: delay, fire: action))
            return { [weak self] in
                self?.entries[index].isCancelled = true
            }
        }

        func fire(at index: Int) {
            guard entries.indices.contains(index), !entries[index].isCancelled else {
                return
            }
            entries[index].fire()
        }

        func fireIgnoringCancellation(at index: Int) {
            guard entries.indices.contains(index) else {
                return
            }
            entries[index].fire()
        }
    }

    @MainActor
    private func makeController(
        timeout: TimeInterval = ReaderIdleTimerController.defaultInactivityTimeoutSeconds
    ) -> (
        controller: ReaderIdleTimerController,
        scheduler: FakeScheduler,
        getAppliedValues: () -> [Bool]
    ) {
        let scheduler = FakeScheduler()
        var appliedValues: [Bool] = []
        let controller = ReaderIdleTimerController(
            inactivityTimeout: timeout,
            idleTimerDisabledSetter: { disabled in
                appliedValues.append(disabled)
            },
            timeoutScheduler: { delay, action in
                scheduler.schedule(delay: delay, action: action)
            }
        )
        return (controller, scheduler, { appliedValues })
    }

    @MainActor
    func testDefaultAndInvalidTimeoutsFallBackToSixHundredSeconds() {
        XCTAssertEqual(ReaderIdleTimerController.defaultInactivityTimeoutSeconds, 600.0)

        let invalidTimeouts: [TimeInterval] = [0, -5, .nan, .infinity, -.infinity]
        for invalid in invalidTimeouts {
            let (controller, _, _) = makeController(timeout: invalid)
            XCTAssertEqual(controller.inactivityTimeout, 600.0)
        }

        let (custom, _, _) = makeController(timeout: 300.0)
        XCTAssertEqual(custom.inactivityTimeout, 300.0)
    }

    @MainActor
    func testEnterReaderDisablesAutoLockAndSchedulesTimeout() {
        let (controller, scheduler, applied) = makeController()

        XCTAssertEqual(controller.activeReaderCount, 0)
        XCTAssertFalse(controller.isReaderActive)
        XCTAssertTrue(controller.isSceneActive)
        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertFalse(controller.isTimedOutForInactivity)
        XCTAssertTrue(applied().isEmpty)
        XCTAssertTrue(scheduler.entries.isEmpty)

        controller.enterReader()

        XCTAssertEqual(controller.activeReaderCount, 1)
        XCTAssertTrue(controller.isReaderActive)
        XCTAssertTrue(controller.isIdleTimerDisabled)
        XCTAssertFalse(controller.isTimedOutForInactivity)
        XCTAssertEqual(applied(), [true])
        XCTAssertEqual(scheduler.entries.count, 1)
        XCTAssertEqual(scheduler.entries[0].delay, 600.0)
        XCTAssertEqual(scheduler.activeEntryCount, 1)
    }

    @MainActor
    func testRegisterActivityResetsTimeoutWithoutRedundantSetterWrites() {
        let (controller, scheduler, applied) = makeController()
        controller.enterReader()

        controller.registerActivity()
        controller.registerActivity()

        XCTAssertEqual(applied(), [true])
        XCTAssertTrue(controller.isIdleTimerDisabled)
        XCTAssertFalse(controller.isTimedOutForInactivity)
        XCTAssertEqual(scheduler.entries.count, 3)
        XCTAssertTrue(scheduler.entries[0].isCancelled)
        XCTAssertTrue(scheduler.entries[1].isCancelled)
        XCTAssertFalse(scheduler.entries[2].isCancelled)
        XCTAssertEqual(scheduler.entries[2].delay, 600.0)
        XCTAssertEqual(scheduler.activeEntryCount, 1)
    }

    @MainActor
    func testTimeoutRestoresAutoLockAndActivityReengages() {
        let (controller, scheduler, applied) = makeController()
        controller.enterReader()

        // Timeout fires after 10 minutes of inactivity
        scheduler.fire(at: 0)

        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertTrue(controller.isTimedOutForInactivity)
        XCTAssertTrue(controller.isReaderActive)
        XCTAssertEqual(applied(), [true, false])

        // Subsequent user activity re-disables auto-lock with a fresh 600s countdown
        controller.registerActivity()

        XCTAssertTrue(controller.isIdleTimerDisabled)
        XCTAssertFalse(controller.isTimedOutForInactivity)
        XCTAssertEqual(applied(), [true, false, true])
        XCTAssertEqual(scheduler.entries.count, 2)
        XCTAssertFalse(scheduler.entries[1].isCancelled)
        XCTAssertEqual(scheduler.entries[1].delay, 600.0)
    }

    @MainActor
    func testStaleTimeoutClosureIsIgnoredAfterActivityResetAndReentry() {
        let (controller, scheduler, applied) = makeController()
        controller.enterReader()
        controller.registerActivity()

        // Even if the stale first closure executes ignoring cancellation, generation guard ignores it
        scheduler.fireIgnoringCancellation(at: 0)
        XCTAssertTrue(controller.isIdleTimerDisabled)
        XCTAssertFalse(controller.isTimedOutForInactivity)
        XCTAssertEqual(applied(), [true])

        // Exiting and re-entering invalidates the previous entry too
        controller.exitReader()
        controller.enterReader()
        scheduler.fireIgnoringCancellation(at: 1)

        XCTAssertTrue(controller.isIdleTimerDisabled)
        XCTAssertFalse(controller.isTimedOutForInactivity)
        XCTAssertEqual(applied(), [true, false, true])
    }

    @MainActor
    func testNestedEnterExitReferenceCountingAndExtraExitNoOp() {
        let (controller, scheduler, applied) = makeController()

        // Extra exit at 0 is a safe no-op
        controller.exitReader()
        XCTAssertEqual(controller.activeReaderCount, 0)
        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertTrue(applied().isEmpty)

        controller.enterReader()
        controller.enterReader()
        XCTAssertEqual(controller.activeReaderCount, 2)
        XCTAssertEqual(applied(), [true])
        XCTAssertTrue(scheduler.entries[0].isCancelled)
        XCTAssertFalse(scheduler.entries[1].isCancelled)

        // First exit leaves one active reader, so auto-lock stays disabled
        controller.exitReader()
        XCTAssertEqual(controller.activeReaderCount, 1)
        XCTAssertTrue(controller.isReaderActive)
        XCTAssertTrue(controller.isIdleTimerDisabled)
        XCTAssertEqual(applied(), [true])
        XCTAssertFalse(scheduler.entries[1].isCancelled)

        // Final exit cancels timer and restores auto-lock
        controller.exitReader()
        XCTAssertEqual(controller.activeReaderCount, 0)
        XCTAssertFalse(controller.isReaderActive)
        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertTrue(scheduler.entries[1].isCancelled)
        XCTAssertEqual(applied(), [true, false])

        // Extra exit after returning to 0 is a safe no-op
        controller.exitReader()
        XCTAssertEqual(controller.activeReaderCount, 0)
        XCTAssertEqual(applied(), [true, false])
    }

    @MainActor
    func testScenePhaseInactiveAndActiveTransitions() {
        let (controller, scheduler, applied) = makeController()
        controller.enterReader()

        // Moving to inactive/background cancels timer and restores auto-lock while keeping reader count
        controller.handleScenePhaseInactiveOrBackground()
        XCTAssertFalse(controller.isSceneActive)
        XCTAssertEqual(controller.activeReaderCount, 1)
        XCTAssertTrue(controller.isReaderActive)
        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertTrue(scheduler.entries[0].isCancelled)
        XCTAssertEqual(applied(), [true, false])

        // Returning to active re-engages wake lock with a fresh 600s timeout
        controller.handleScenePhaseActive()
        XCTAssertTrue(controller.isSceneActive)
        XCTAssertTrue(controller.isIdleTimerDisabled)
        XCTAssertFalse(controller.isTimedOutForInactivity)
        XCTAssertEqual(scheduler.entries.count, 2)
        XCTAssertFalse(scheduler.entries[1].isCancelled)
        XCTAssertEqual(scheduler.entries[1].delay, 600.0)
        XCTAssertEqual(applied(), [true, false, true])

        // After a timeout and background round-trip, returning active re-engages and clears timeout
        scheduler.fire(at: 1)
        XCTAssertTrue(controller.isTimedOutForInactivity)
        XCTAssertFalse(controller.isIdleTimerDisabled)
        controller.handleScenePhaseInactiveOrBackground()
        controller.handleScenePhaseActive()

        XCTAssertTrue(controller.isIdleTimerDisabled)
        XCTAssertFalse(controller.isTimedOutForInactivity)
        XCTAssertEqual(applied(), [true, false, true, false, true])
        XCTAssertEqual(scheduler.entries.count, 3)
        XCTAssertFalse(scheduler.entries[2].isCancelled)
    }

    @MainActor
    func testScenePhaseActiveWithoutReaderKeepsAutoLockEnabled() {
        let (controller, scheduler, applied) = makeController()

        controller.handleScenePhaseInactiveOrBackground()
        controller.handleScenePhaseActive()

        XCTAssertTrue(controller.isSceneActive)
        XCTAssertFalse(controller.isReaderActive)
        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertTrue(scheduler.entries.isEmpty)
        XCTAssertTrue(applied().isEmpty)
    }

    @MainActor
    func testRegisterActivityIgnoredOutsideReaderOrWhenInactive() {
        let (controller, scheduler, applied) = makeController()

        // No reader active
        controller.registerActivity()
        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertTrue(scheduler.entries.isEmpty)
        XCTAssertTrue(applied().isEmpty)

        // Reader active, then scene goes inactive/background
        controller.enterReader()
        controller.handleScenePhaseInactiveOrBackground()
        controller.registerActivity()

        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertEqual(scheduler.entries.count, 1)
        XCTAssertTrue(scheduler.entries[0].isCancelled)
        XCTAssertEqual(applied(), [true, false])
    }

    @MainActor
    func testEnterReaderWhileSceneInactiveDefersWakeLockUntilActive() {
        let (controller, scheduler, applied) = makeController()

        controller.enterReader(isSceneActive: false)

        XCTAssertEqual(controller.activeReaderCount, 1)
        XCTAssertTrue(controller.isReaderActive)
        XCTAssertFalse(controller.isSceneActive)
        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertTrue(applied().isEmpty)
        XCTAssertTrue(scheduler.entries.isEmpty)

        // Becoming active engages wake lock with a fresh 600s timeout
        controller.handleScenePhaseActive()

        XCTAssertTrue(controller.isSceneActive)
        XCTAssertTrue(controller.isIdleTimerDisabled)
        XCTAssertFalse(controller.isTimedOutForInactivity)
        XCTAssertEqual(applied(), [true])
        XCTAssertEqual(scheduler.entries.count, 1)
        XCTAssertEqual(scheduler.entries[0].delay, 600.0)
        XCTAssertFalse(scheduler.entries[0].isCancelled)

        // Nested enterReader(isSceneActive: false) restores auto-lock until scene becomes active again
        controller.enterReader(isSceneActive: false)

        XCTAssertEqual(controller.activeReaderCount, 2)
        XCTAssertFalse(controller.isSceneActive)
        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertTrue(scheduler.entries[0].isCancelled)
        XCTAssertEqual(applied(), [true, false])

        controller.handleScenePhaseActive()

        XCTAssertTrue(controller.isSceneActive)
        XCTAssertTrue(controller.isIdleTimerDisabled)
        XCTAssertEqual(applied(), [true, false, true])
        XCTAssertEqual(scheduler.entries.count, 2)
        XCTAssertEqual(scheduler.entries[1].delay, 600.0)
        XCTAssertFalse(scheduler.entries[1].isCancelled)
    }

    @MainActor
    func testExitReaderAfterTimeoutResetsStateCleanly() {
        let (controller, scheduler, applied) = makeController()
        controller.enterReader()

        scheduler.fire(at: 0)
        XCTAssertTrue(controller.isTimedOutForInactivity)
        XCTAssertFalse(controller.isIdleTimerDisabled)

        controller.exitReader()

        XCTAssertEqual(controller.activeReaderCount, 0)
        XCTAssertFalse(controller.isReaderActive)
        XCTAssertFalse(controller.isTimedOutForInactivity)
        XCTAssertTrue(controller.isSceneActive)
        XCTAssertFalse(controller.isIdleTimerDisabled)
        XCTAssertEqual(applied(), [true, false])
    }
}
