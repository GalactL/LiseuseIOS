import CoreGraphics
import Foundation
import QuartzCore

enum FastReaderTapConstants {
    /// Maximum interval (in seconds) between two taps to recognize a double-tap.
    static let doubleTapWindow: TimeInterval = 0.15

    /// Maximum Euclidean distance (in points) between two taps to recognize a double-tap.
    static let maxDoubleTapDistance: CGFloat = 44
}

/// Deterministic `@MainActor` tap disambiguator for EPUB and PDF readers.
///
/// Resolves single-tap page turns after `doubleTapWindow` (`150 ms`) instead of waiting
/// for UIKit's default ~300–350 ms `require(toFail:)` delay, while recognizing double-taps
/// anywhere within `maxDoubleTapDistance` (`44 pt`) to toggle the reader HUD immediately.
///
/// Behavior of `onAction`:
/// - Double-tap within `doubleTapWindow` and `maxDoubleTapDistance`: immediately invokes
///   `onAction(.toggleHUD)` and cancels the pending single-tap timer.
/// - Single-tap after `doubleTapWindow` (or flushed when a second tap lands farther than
///   `maxDoubleTapDistance` or after `doubleTapWindow`): invokes `onAction` with the
///   resolved `PDFTouchZone.resolveSingleTapAction(...)` value (`.previousPage`,
///   `.nextPage`, or `.none`).
@MainActor
final class FastReaderTapResolver {
    typealias NowProvider = @MainActor () -> TimeInterval
    typealias CancelToken = @MainActor () -> Void
    typealias ScheduleProvider = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> CancelToken

    private struct PendingTap {
        let id: UInt64
        let point: CGPoint
        let timestamp: TimeInterval
        let singleTapAction: ReaderTapAction
        let onAction: @MainActor (ReaderTapAction) -> Void
        var cancelTimer: CancelToken?
    }

    let doubleTapWindow: TimeInterval
    let maxDoubleTapDistance: CGFloat

    private let nowProvider: NowProvider
    private let scheduleProvider: ScheduleProvider
    private var pendingTap: PendingTap?
    private var nextTapID: UInt64 = 0

    var hasPendingTap: Bool {
        pendingTap != nil
    }

    init(
        doubleTapWindow: TimeInterval = FastReaderTapConstants.doubleTapWindow,
        maxDoubleTapDistance: CGFloat = FastReaderTapConstants.maxDoubleTapDistance,
        nowProvider: @escaping NowProvider = { CACurrentMediaTime() },
        scheduleProvider: ScheduleProvider? = nil
    ) {
        self.doubleTapWindow = doubleTapWindow.isFinite
            ? max(0, doubleTapWindow)
            : FastReaderTapConstants.doubleTapWindow
        self.maxDoubleTapDistance = maxDoubleTapDistance.isFinite
            ? max(0, maxDoubleTapDistance)
            : FastReaderTapConstants.maxDoubleTapDistance
        self.nowProvider = nowProvider
        self.scheduleProvider = scheduleProvider ?? { delay, action in
            Self.defaultSchedule(delay: delay, action: action)
        }
    }

    /// Registers a completed tap at `point` inside a reader view of width `containerWidth`.
    ///
    /// - Parameters:
    ///   - point: Tap coordinates in the reader view's coordinate space.
    ///   - containerWidth: Reader view width in points.
    ///   - isZoomed: Whether the reader surface is currently zoomed in.
    ///   - onAction: Callback invoked with the resolved `ReaderTapAction`
    ///     (`.previousPage`, `.nextPage`, `.toggleHUD`, or `.none`).
    func registerTap(
        at point: CGPoint,
        containerWidth: CGFloat,
        isZoomed: Bool,
        onAction: @escaping @MainActor (ReaderTapAction) -> Void
    ) {
        let now = nowProvider()

        if let previous = pendingTap {
            let elapsed = now - previous.timestamp
            let distance = hypot(point.x - previous.point.x, point.y - previous.point.y)
            let isWithinTimeWindow = elapsed.isFinite && elapsed >= 0 && elapsed <= doubleTapWindow + 1e-9
            let isWithinSpatialRadius = distance.isFinite && distance <= maxDoubleTapDistance + 1e-9

            previous.cancelTimer?()
            pendingTap = nil

            if isWithinTimeWindow && isWithinSpatialRadius {
                onAction(.toggleHUD)
                return
            }

            // Flush the superseded first tap as a resolved single-tap action before
            // arming the newly arrived tap.
            previous.onAction(previous.singleTapAction)
        }

        nextTapID &+= 1
        let tapID = nextTapID
        let singleTapAction = PDFTouchZone.resolveSingleTapAction(
            tapX: point.x,
            containerWidth: containerWidth,
            isZoomed: isZoomed
        )

        pendingTap = PendingTap(
            id: tapID,
            point: point,
            timestamp: now,
            singleTapAction: singleTapAction,
            onAction: onAction,
            cancelTimer: nil
        )

        let cancelToken = scheduleProvider(doubleTapWindow) { [weak self] in
            self?.firePendingTap(expectedID: tapID)
        }

        if pendingTap?.id == tapID {
            pendingTap?.cancelTimer = cancelToken
        }
    }

    /// Cancels any pending scheduled tap and resets internal disambiguation state.
    /// Call on swipe, pinch, brightness drag, text selection dismissal, and view tear-down.
    func cancel() {
        guard let current = pendingTap else {
            return
        }
        pendingTap = nil
        current.cancelTimer?()
    }

    private func firePendingTap(expectedID: UInt64) {
        guard let current = pendingTap, current.id == expectedID else {
            return
        }
        pendingTap = nil
        current.onAction(current.singleTapAction)
    }

    nonisolated private static func defaultSchedule(
        delay: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> CancelToken {
        let clampedDelay = delay.isFinite ? max(0, delay) : 0
        let workItem = DispatchWorkItem {
            MainActor.assumeIsolated {
                action()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + clampedDelay, execute: workItem)
        return {
            workItem.cancel()
        }
    }
}
