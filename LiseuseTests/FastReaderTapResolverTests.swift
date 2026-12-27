import CoreGraphics
import Foundation
import XCTest
@testable import Liseuse

@MainActor
final class FastReaderTapResolverTests: XCTestCase {
    @MainActor
    private final class ManualClockScheduler {
        struct Entry {
            let id: Int
            let delay: TimeInterval
            let fireAt: TimeInterval
            var isCancelled: Bool
            var hasFired: Bool
            let action: @MainActor () -> Void
        }

        var now: TimeInterval = 100.0
        private(set) var entries: [Entry] = []

        func schedule(
            delay: TimeInterval,
            action: @escaping @MainActor () -> Void
        ) -> FastReaderTapResolver.CancelToken {
            let id = entries.count
            entries.append(
                Entry(
                    id: id,
                    delay: delay,
                    fireAt: now + delay,
                    isCancelled: false,
                    hasFired: false,
                    action: action
                )
            )
            return { [weak self] in
                guard let self, self.entries.indices.contains(id) else {
                    return
                }
                self.entries[id].isCancelled = true
            }
        }

        func advance(by seconds: TimeInterval) {
            now += seconds
            fireDueTimers()
        }

        func fireDueTimers() {
            var index = 0
            while index < entries.count {
                if !entries[index].isCancelled
                    && !entries[index].hasFired
                    && entries[index].fireAt <= now + 1e-9 {
                    entries[index].hasFired = true
                    entries[index].action()
                }
                index += 1
            }
        }

        func forceFireAllIncludingCancelled() {
            for index in entries.indices where !entries[index].hasFired {
                entries[index].hasFired = true
                entries[index].action()
            }
        }
    }

    private func makeResolver(
        scheduler: ManualClockScheduler,
        doubleTapWindow: TimeInterval = FastReaderTapConstants.doubleTapWindow,
        maxDoubleTapDistance: CGFloat = FastReaderTapConstants.maxDoubleTapDistance
    ) -> FastReaderTapResolver {
        FastReaderTapResolver(
            doubleTapWindow: doubleTapWindow,
            maxDoubleTapDistance: maxDoubleTapDistance,
            nowProvider: { scheduler.now },
            scheduleProvider: { delay, action in
                scheduler.schedule(delay: delay, action: action)
            }
        )
    }

    func testConstantsMatchSpecification() {
        XCTAssertEqual(FastReaderTapConstants.doubleTapWindow, 0.15, accuracy: 0.0001)
        XCTAssertEqual(FastReaderTapConstants.maxDoubleTapDistance, 44, accuracy: 0.0001)
    }

    func testSingleTapResolvesLeftRightCenterAndZoomedAfter150ms() {
        let scheduler = ManualClockScheduler()
        let resolver = makeResolver(scheduler: scheduler)
        var actions: [ReaderTapAction] = []

        // Left zone -> .previousPage after 150 ms
        resolver.registerTap(at: CGPoint(x: 40, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertTrue(actions.isEmpty)
        XCTAssertTrue(resolver.hasPendingTap)
        XCTAssertEqual(scheduler.entries.last?.delay ?? -1, 0.15, accuracy: 0.0001)

        scheduler.advance(by: 0.14)
        XCTAssertTrue(actions.isEmpty)

        scheduler.advance(by: 0.01)
        XCTAssertEqual(actions, [.previousPage])
        XCTAssertFalse(resolver.hasPendingTap)

        // Right zone -> .nextPage after 150 ms
        resolver.registerTap(at: CGPoint(x: 360, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        scheduler.advance(by: 0.15)
        XCTAssertEqual(actions, [.previousPage, .nextPage])

        // Center zone -> .none after 150 ms
        resolver.registerTap(at: CGPoint(x: 200, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        scheduler.advance(by: 0.15)
        XCTAssertEqual(actions, [.previousPage, .nextPage, .none])

        // Zoomed left edge -> .none after 150 ms
        resolver.registerTap(at: CGPoint(x: 30, y: 200), containerWidth: 400, isZoomed: true) {
            actions.append($0)
        }
        scheduler.advance(by: 0.15)
        XCTAssertEqual(actions, [.previousPage, .nextPage, .none, .none])
    }

    func testDoubleTapCancelsSingleTapAndTogglesHUDAnywhere() {
        let testPoints: [(CGPoint, Bool)] = [
            (CGPoint(x: 35, y: 220), false),   // left zone
            (CGPoint(x: 200, y: 220), false),  // center zone
            (CGPoint(x: 365, y: 220), false),  // right zone
            (CGPoint(x: 35, y: 220), true)     // zoomed
        ]

        for (firstPoint, isZoomed) in testPoints {
            let scheduler = ManualClockScheduler()
            let resolver = makeResolver(scheduler: scheduler)
            var actions: [ReaderTapAction] = []

            resolver.registerTap(at: firstPoint, containerWidth: 400, isZoomed: isZoomed) {
                actions.append($0)
            }
            XCTAssertTrue(resolver.hasPendingTap)

            scheduler.now += 0.10
            let secondPoint = CGPoint(x: firstPoint.x + 12, y: firstPoint.y - 8)
            resolver.registerTap(at: secondPoint, containerWidth: 400, isZoomed: isZoomed) {
                actions.append($0)
            }

            XCTAssertEqual(actions, [.toggleHUD])
            XCTAssertFalse(resolver.hasPendingTap)
            XCTAssertTrue(scheduler.entries[0].isCancelled)

            // Even if an old timer callback fires spuriously, it must not emit a stale page turn.
            scheduler.advance(by: 0.30)
            scheduler.forceFireAllIncludingCancelled()
            XCTAssertEqual(actions, [.toggleHUD])
        }
    }

    func testDoubleTapAtExactTimeAndSpatialBoundariesTriggersToggleHUD() {
        let scheduler = ManualClockScheduler()
        let resolver = makeResolver(scheduler: scheduler)
        var actions: [ReaderTapAction] = []

        resolver.registerTap(at: CGPoint(x: 50, y: 100), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }

        // Exact 0.15 s elapsed and exact 44 pt Euclidean distance
        scheduler.now += 0.15
        resolver.registerTap(at: CGPoint(x: 94, y: 100), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }

        XCTAssertEqual(actions, [.toggleHUD])
        XCTAssertFalse(resolver.hasPendingTap)
    }

    func testSecondTapFartherThan44ptFlushesFirstAndSchedulesSecond() {
        let scheduler = ManualClockScheduler()
        let resolver = makeResolver(scheduler: scheduler)
        var actions: [ReaderTapAction] = []

        // First tap on left edge -> .previousPage
        resolver.registerTap(at: CGPoint(x: 40, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }

        // Second tap 50 pt away (45+ > 44 pt) on right edge within 80 ms
        scheduler.now += 0.08
        resolver.registerTap(at: CGPoint(x: 360, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }

        // First tap flushed immediately; second tap still pending
        XCTAssertEqual(actions, [.previousPage])
        XCTAssertTrue(scheduler.entries[0].isCancelled)
        XCTAssertTrue(resolver.hasPendingTap)

        // Advancing 150 ms resolves second tap as .nextPage
        scheduler.advance(by: 0.15)
        XCTAssertEqual(actions, [.previousPage, .nextPage])
        XCTAssertFalse(resolver.hasPendingTap)
    }

    func testSecondTapJustOver44ptSameZoneDoesNotDoubleTap() {
        let scheduler = ManualClockScheduler()
        let resolver = makeResolver(scheduler: scheduler)
        var actions: [ReaderTapAction] = []

        resolver.registerTap(at: CGPoint(x: 20, y: 100), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }

        scheduler.now += 0.05
        // Distance = 45 pt > 44 pt, still in left zone
        resolver.registerTap(at: CGPoint(x: 65, y: 100), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }

        XCTAssertEqual(actions, [.previousPage])
        scheduler.advance(by: 0.15)
        XCTAssertEqual(actions, [.previousPage, .previousPage])
    }

    func testSecondTapAfterWindowExpiresBeforeTimerFiresFlushesFirst() {
        let scheduler = ManualClockScheduler()
        let resolver = makeResolver(scheduler: scheduler)
        var actions: [ReaderTapAction] = []

        resolver.registerTap(at: CGPoint(x: 360, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }

        // Advance clock past 150 ms without firing timers yet (simulating delayed runloop)
        scheduler.now += 0.16
        resolver.registerTap(at: CGPoint(x: 360, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }

        XCTAssertEqual(actions, [.nextPage])
        XCTAssertTrue(resolver.hasPendingTap)

        scheduler.advance(by: 0.15)
        XCTAssertEqual(actions, [.nextPage, .nextPage])
    }

    func testCancelClearsPendingTapAndPreventsDoubleTapChain() {
        let scheduler = ManualClockScheduler()
        let resolver = makeResolver(scheduler: scheduler)
        var actions: [ReaderTapAction] = []

        resolver.registerTap(at: CGPoint(x: 360, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertTrue(resolver.hasPendingTap)

        resolver.cancel()
        XCTAssertFalse(resolver.hasPendingTap)
        XCTAssertTrue(scheduler.entries[0].isCancelled)

        // Firing timers after cancel must emit nothing
        scheduler.advance(by: 0.05)
        scheduler.forceFireAllIncludingCancelled()
        XCTAssertTrue(actions.isEmpty)

        // A tap shortly after cancel starts a brand-new single tap instead of toggling HUD
        resolver.registerTap(at: CGPoint(x: 360, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertTrue(actions.isEmpty)
        scheduler.advance(by: 0.15)
        XCTAssertEqual(actions, [.nextPage])
    }
}
