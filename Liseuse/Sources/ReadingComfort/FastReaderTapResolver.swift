import CoreGraphics
import Foundation
import QuartzCore

enum FastReaderTapConstants {
    /// Window (in seconds) after a center-zone HUD toggle during which a rapid 2nd
    /// center tap within `maxDoubleTapDistance` is absorbed to prevent HUD flicker
    /// for users with double-tap muscle memory.
    static let doubleTapWindow: TimeInterval = 0.25

    /// Maximum Euclidean distance (in points) between two center taps to absorb
    /// an accidental rapid 2nd tap.
    static let maxDoubleTapDistance: CGFloat = 44
}

/// Deterministic `@MainActor` 0 ms tap resolver for EPUB and PDF readers.
///
/// - **Left edge (`< 25%`) & right edge (`> 75%`)**: fire `.previousPage` / `.nextPage`
///   immediately at `0 ms` with zero timer delay (or `.none` when zoomed so panning
///   and zooming remain undisturbed). Rapid consecutive edge taps fire sequential page
///   turns immediately and are never cancelled or hijacked as `.toggleHUD`.
/// - **Center zone (`25% ... 75%`)**: toggles the reader HUD immediately at `0 ms`
///   (whether zoomed or not), while absorbing an accidental rapid 2nd center tap within
///   `doubleTapWindow` (`250 ms`) and `maxDoubleTapDistance` (`44 pt`) so users with
///   double-tap muscle memory never flicker the HUD open-then-closed.
@MainActor
final class FastReaderTapResolver {
    typealias NowProvider = @MainActor () -> TimeInterval
    typealias CancelToken = @MainActor () -> Void
    typealias ScheduleProvider = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> CancelToken

    let doubleTapWindow: TimeInterval
    let maxDoubleTapDistance: CGFloat

    private let nowProvider: NowProvider
    private var lastImmediateToggleTap: (point: CGPoint, timestamp: TimeInterval)?

    var hasPendingTap: Bool {
        false
    }

    init(
        doubleTapWindow: TimeInterval = FastReaderTapConstants.doubleTapWindow,
        maxDoubleTapDistance: CGFloat = FastReaderTapConstants.maxDoubleTapDistance,
        nowProvider: @escaping NowProvider = { CACurrentMediaTime() },
        scheduleProvider: ScheduleProvider? = nil
    ) {
        _ = scheduleProvider
        self.doubleTapWindow = doubleTapWindow.isFinite
            ? max(0, doubleTapWindow)
            : FastReaderTapConstants.doubleTapWindow
        self.maxDoubleTapDistance = maxDoubleTapDistance.isFinite
            ? max(0, maxDoubleTapDistance)
            : FastReaderTapConstants.maxDoubleTapDistance
        self.nowProvider = nowProvider
    }

    /// Resolves a completed tap at `point` inside a reader view of width `containerWidth`
    /// synchronously with `0 ms` latency.
    ///
    /// - Parameters:
    ///   - point: Tap coordinates in the reader view's coordinate space.
    ///   - containerWidth: Reader view width in points.
    ///   - isZoomed: Whether the reader surface is currently zoomed in.
    ///   - onAction: Callback invoked immediately with the resolved `ReaderTapAction`
    ///     (`.previousPage`, `.nextPage`, `.toggleHUD`, or `.none`).
    func registerTap(
        at point: CGPoint,
        containerWidth: CGFloat,
        isZoomed: Bool,
        onAction: @escaping @MainActor (ReaderTapAction) -> Void
    ) {
        let now = nowProvider()
        let action = PDFTouchZone.resolveSingleTapAction(
            tapX: point.x,
            containerWidth: containerWidth,
            isZoomed: isZoomed
        )

        switch action {
        case .toggleHUD:
            if let immediate = lastImmediateToggleTap {
                let elapsed = now - immediate.timestamp
                let distance = hypot(point.x - immediate.point.x, point.y - immediate.point.y)
                let isWithinTimeWindow = elapsed.isFinite && elapsed >= 0 && elapsed <= doubleTapWindow + 1e-9
                let isWithinSpatialRadius = distance.isFinite && distance <= maxDoubleTapDistance + 1e-9

                lastImmediateToggleTap = nil

                if isWithinTimeWindow && isWithinSpatialRadius {
                    // Absorb the rapid 2nd tap on the center zone so double-tapping the center
                    // toggles the HUD once without flickering open-then-closed.
                    return
                }
            }

            lastImmediateToggleTap = (point: point, timestamp: now)
            onAction(.toggleHUD)

        case .previousPage, .nextPage, .none:
            lastImmediateToggleTap = nil
            onAction(action)
        }
    }

    /// Resets internal center-tap absorption state.
    /// Call on swipe, pinch, brightness drag, text selection dismissal, and view tear-down.
    func cancel() {
        lastImmediateToggleTap = nil
    }
}
