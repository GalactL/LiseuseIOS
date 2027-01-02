import CoreGraphics
import Foundation
import QuartzCore
import UIKit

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
        nowProvider: NowProvider? = nil,
        scheduleProvider: ScheduleProvider? = nil
    ) {
        _ = scheduleProvider
        self.doubleTapWindow = doubleTapWindow.isFinite
            ? max(0, doubleTapWindow)
            : FastReaderTapConstants.doubleTapWindow
        self.maxDoubleTapDistance = maxDoubleTapDistance.isFinite
            ? max(0, maxDoubleTapDistance)
            : FastReaderTapConstants.maxDoubleTapDistance
        self.nowProvider = nowProvider ?? { CACurrentMediaTime() }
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

/// Pure-Swift gesture-delegate and selection-suppression policy shared by PDF and EPUB
/// single-tap page-turn recognizers.
///
/// On iOS 17–26, both `PDFView` (`PDFDocumentView` / `UITextInteraction`) and `WKWebView`
/// (`WKContentView` / `UITextInteraction`) attach internal text-interaction recognizers
/// when a touch lands directly on text (short-delay highlight long-presses with
/// `minimumPressDuration < 0.35`, `UITextMultiTapRecognizer`, `_UITextSelectionForceGesture`,
/// `WKDeferringGestureRecognizer`, etc.). Allowing simultaneous recognition with those
/// non-pan/non-pinch/short-delay recognizers while keeping genuine long-presses (`>= 0.35s`
/// or active `.began`/`.changed`), pans, pinches, swipes, and multi-taps exclusive ensures
/// single-tap edge turns work reliably directly on words without breaking text selection.
enum ReaderSingleTapGesturePolicy {
    /// Minimum `minimumPressDuration` (in seconds) for a `UILongPressGestureRecognizer`
    /// to be treated as a genuine text-selection / context-menu long-press that blocks
    /// simultaneous recognition with the reader's single-tap recognizer.
    static let minimumBlockingLongPressDuration: TimeInterval = 0.35

    /// Classification of a competing gesture recognizer for deterministic policy evaluation.
    enum CompetingGesture: Equatable, Sendable {
        case pan
        case pinch
        case swipe
        case tap(requiredTaps: Int)
        case longPress(minimumPressDuration: TimeInterval, state: UIGestureRecognizer.State)
        case other
    }

    @MainActor
    static func classify(_ recognizer: UIGestureRecognizer) -> CompetingGesture {
        if recognizer is UIPanGestureRecognizer {
            return .pan
        }
        if recognizer is UIPinchGestureRecognizer {
            return .pinch
        }
        if recognizer is UISwipeGestureRecognizer {
            return .swipe
        }
        if let tap = recognizer as? UITapGestureRecognizer {
            return .tap(requiredTaps: tap.numberOfTapsRequired)
        }
        if let longPress = recognizer as? UILongPressGestureRecognizer {
            return .longPress(
                minimumPressDuration: longPress.minimumPressDuration,
                state: longPress.state
            )
        }
        return .other
    }

    static func shouldRecognizeSimultaneously(
        with other: CompetingGesture,
        isExplicitBlockingRecognizer: Bool = false
    ) -> Bool {
        if isExplicitBlockingRecognizer {
            return false
        }

        switch other {
        case .pan, .pinch, .swipe:
            return false
        case .tap(let requiredTaps):
            return requiredTaps < 2
        case .longPress(let minimumPressDuration, let state):
            if state == .began || state == .changed {
                return false
            }
            return minimumPressDuration.isFinite
                && minimumPressDuration < minimumBlockingLongPressDuration
        case .other:
            return true
        }
    }

    @MainActor
    static func shouldRecognizeSimultaneously(
        singleTapRecognizer: UITapGestureRecognizer?,
        gestureRecognizer: UIGestureRecognizer,
        with otherGestureRecognizer: UIGestureRecognizer,
        explicitlyBlockedRecognizers: [UIGestureRecognizer?] = []
    ) -> Bool {
        guard let singleTapRecognizer, gestureRecognizer === singleTapRecognizer else {
            return false
        }
        let isExplicitlyBlocked = explicitlyBlockedRecognizers.contains { blocked in
            guard let blocked else {
                return false
            }
            return blocked === otherGestureRecognizer
        }
        return shouldRecognizeSimultaneously(
            with: classify(otherGestureRecognizer),
            isExplicitBlockingRecognizer: isExplicitlyBlocked
        )
    }

    @MainActor
    static func shouldRequireFailureOf(
        singleTapRecognizer: UITapGestureRecognizer?,
        gestureRecognizer: UIGestureRecognizer,
        otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        _ = otherGestureRecognizer
        guard let singleTapRecognizer, gestureRecognizer === singleTapRecognizer else {
            return false
        }
        return false
    }

    @MainActor
    static func shouldBeRequiredToFailBy(
        singleTapRecognizer: UITapGestureRecognizer?,
        gestureRecognizer: UIGestureRecognizer,
        otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let singleTapRecognizer,
              gestureRecognizer === singleTapRecognizer,
              let otherTap = otherGestureRecognizer as? UITapGestureRecognizer,
              otherTap !== singleTapRecognizer else {
            return false
        }
        return otherTap.numberOfTapsRequired >= 2
    }

    /// Suppresses a single tap only when a selection already existed at touch-down or was
    /// recently cleared before touch-down, so a transient selection created during a clean
    /// single tap directly on text does not swallow a page turn.
    static func shouldSuppressTapForSelection(
        hadSelectionAtTouchDown: Bool,
        hasActiveSelectionNow: Bool,
        recentlyClearedSelection: Bool
    ) -> Bool {
        _ = hasActiveSelectionNow
        return hadSelectionAtTouchDown || recentlyClearedSelection
    }
}
