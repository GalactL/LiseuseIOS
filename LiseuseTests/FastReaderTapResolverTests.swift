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
        XCTAssertEqual(FastReaderTapConstants.doubleTapWindow, 0.25, accuracy: 0.0001)
        XCTAssertEqual(FastReaderTapConstants.maxDoubleTapDistance, 44, accuracy: 0.0001)
    }

    func testCenterSingleTapTogglesHUDImmediatelyWhetherZoomedOrNot() {
        for isZoomed in [false, true] {
            let scheduler = ManualClockScheduler()
            let resolver = makeResolver(scheduler: scheduler)
            var actions: [ReaderTapAction] = []

            resolver.registerTap(at: CGPoint(x: 200, y: 200), containerWidth: 400, isZoomed: isZoomed) {
                actions.append($0)
            }

            // 0 ms latency: toggled immediately with no pending timer scheduled
            XCTAssertEqual(actions, [.toggleHUD])
            XCTAssertFalse(resolver.hasPendingTap)
            XCTAssertTrue(scheduler.entries.isEmpty)
        }
    }

    func testRapidCenterDoubleTapTogglesOnceAndAbsorbsSecondTapWithoutFlicker() {
        for isZoomed in [false, true] {
            let scheduler = ManualClockScheduler()
            let resolver = makeResolver(scheduler: scheduler)
            var actions: [ReaderTapAction] = []

            resolver.registerTap(at: CGPoint(x: 200, y: 220), containerWidth: 400, isZoomed: isZoomed) {
                actions.append($0)
            }
            XCTAssertEqual(actions, [.toggleHUD])
            XCTAssertFalse(resolver.hasPendingTap)

            // 2nd center tap within 250 ms and 44 pt is absorbed
            scheduler.now += 0.14
            resolver.registerTap(at: CGPoint(x: 212, y: 210), containerWidth: 400, isZoomed: isZoomed) {
                actions.append($0)
            }
            XCTAssertEqual(actions, [.toggleHUD])
            XCTAssertFalse(resolver.hasPendingTap)
            XCTAssertTrue(scheduler.entries.isEmpty)

            // Exact 250 ms & 44 pt boundary also absorbs a 2nd center tap
            scheduler.now += 0.30
            resolver.registerTap(at: CGPoint(x: 200, y: 200), containerWidth: 400, isZoomed: isZoomed) {
                actions.append($0)
            }
            XCTAssertEqual(actions, [.toggleHUD, .toggleHUD])

            scheduler.now += 0.25
            resolver.registerTap(at: CGPoint(x: 244, y: 200), containerWidth: 400, isZoomed: isZoomed) {
                actions.append($0)
            }
            XCTAssertEqual(actions, [.toggleHUD, .toggleHUD])
        }
    }

    func testCenterTapsMoreThan250msOr44ptApartToggleHUDTwice() {
        let scheduler = ManualClockScheduler()
        let resolver = makeResolver(scheduler: scheduler)
        var actions: [ReaderTapAction] = []

        resolver.registerTap(at: CGPoint(x: 200, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.toggleHUD])

        // > 250 ms apart toggles again
        scheduler.now += 0.26
        resolver.registerTap(at: CGPoint(x: 200, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.toggleHUD, .toggleHUD])

        // > 44 pt apart within 250 ms also toggles again
        scheduler.now += 0.10
        resolver.registerTap(at: CGPoint(x: 246, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.toggleHUD, .toggleHUD, .toggleHUD])
        XCTAssertFalse(resolver.hasPendingTap)
        XCTAssertTrue(scheduler.entries.isEmpty)
    }

    func testEdgeTapsResolveImmediatelyAt0msWithZeroTimerDelay() {
        let scheduler = ManualClockScheduler()
        let resolver = makeResolver(scheduler: scheduler)
        var actions: [ReaderTapAction] = []

        // Left zone -> .previousPage immediately at 0 ms
        resolver.registerTap(at: CGPoint(x: 40, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.previousPage])
        XCTAssertFalse(resolver.hasPendingTap)
        XCTAssertTrue(scheduler.entries.isEmpty)

        // Right zone -> .nextPage immediately at 0 ms
        resolver.registerTap(at: CGPoint(x: 360, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.previousPage, .nextPage])
        XCTAssertFalse(resolver.hasPendingTap)
        XCTAssertTrue(scheduler.entries.isEmpty)

        // Zoomed left edge -> .none immediately at 0 ms
        resolver.registerTap(at: CGPoint(x: 30, y: 200), containerWidth: 400, isZoomed: true) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.previousPage, .nextPage, .none])

        // Zoomed right edge -> .none immediately at 0 ms
        resolver.registerTap(at: CGPoint(x: 370, y: 200), containerWidth: 400, isZoomed: true) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.previousPage, .nextPage, .none, .none])
        XCTAssertTrue(scheduler.entries.isEmpty)
    }

    func testRapidConsecutiveEdgeTapsFireSequentialPageTurnsAndNeverHijackAsHUD() {
        let scheduler = ManualClockScheduler()
        let resolver = makeResolver(scheduler: scheduler)
        var actions: [ReaderTapAction] = []

        // 4 rapid taps on the exact same right-edge spot within 150 ms -> 4 immediate .nextPage turns
        for _ in 0..<4 {
            resolver.registerTap(at: CGPoint(x: 365, y: 220), containerWidth: 400, isZoomed: false) {
                actions.append($0)
            }
            scheduler.now += 0.05
        }
        XCTAssertEqual(actions, [.nextPage, .nextPage, .nextPage, .nextPage])

        // 3 rapid taps on the exact same left-edge spot within 100 ms -> 3 immediate .previousPage turns
        for _ in 0..<3 {
            resolver.registerTap(at: CGPoint(x: 35, y: 220), containerWidth: 400, isZoomed: false) {
                actions.append($0)
            }
            scheduler.now += 0.05
        }
        XCTAssertEqual(
            actions,
            [.nextPage, .nextPage, .nextPage, .nextPage, .previousPage, .previousPage, .previousPage]
        )

        // Zoomed rapid edge taps return .none sequentially and never toggle HUD
        var zoomedActions: [ReaderTapAction] = []
        for _ in 0..<2 {
            resolver.registerTap(at: CGPoint(x: 35, y: 220), containerWidth: 400, isZoomed: true) {
                zoomedActions.append($0)
            }
            scheduler.now += 0.08
        }
        XCTAssertEqual(zoomedActions, [.none, .none])
        XCTAssertFalse(resolver.hasPendingTap)
        XCTAssertTrue(scheduler.entries.isEmpty)
    }

    func testEdgeTapClearsPriorCenterTapAbsorptionAndCancelResetsState() {
        let scheduler = ManualClockScheduler()
        let resolver = makeResolver(scheduler: scheduler)
        var actions: [ReaderTapAction] = []

        // Center tap toggles HUD
        resolver.registerTap(at: CGPoint(x: 200, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.toggleHUD])

        // Immediate edge tap fires page turn and clears center absorption
        scheduler.now += 0.05
        resolver.registerTap(at: CGPoint(x: 360, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.toggleHUD, .nextPage])

        // Subsequent center tap toggles HUD immediately
        scheduler.now += 0.05
        resolver.registerTap(at: CGPoint(x: 200, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.toggleHUD, .nextPage, .toggleHUD])

        // cancel() clears center absorption state so an immediate center tap toggles HUD
        resolver.cancel()
        scheduler.now += 0.05
        resolver.registerTap(at: CGPoint(x: 200, y: 200), containerWidth: 400, isZoomed: false) {
            actions.append($0)
        }
        XCTAssertEqual(actions, [.toggleHUD, .nextPage, .toggleHUD, .toggleHUD])
    }
}
