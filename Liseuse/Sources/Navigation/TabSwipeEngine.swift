import CoreGraphics
import Foundation
import Observation

/// Pure geometric & gesture-commit math for continuous horizontal tab swiping
/// and bottom-bar finger scrubbing across the main application tabs.
enum TabSwipeEngine: Sendable {
    /// Minimum horizontal drag distance (as a fraction of container width) to commit a tab switch.
    static let commitThresholdFraction: CGFloat = 0.30

    /// Minimum horizontal momentum projection (in points/sec equivalent) to commit a fast flick.
    static let commitVelocityPointsPerSecond: CGFloat = 350

    /// Applies smooth asymptotic rubber-banding when `rawProgress` overshoots `0 ... (tabCount - 1)`.
    static func rubberBandedProgress(
        rawProgress: CGFloat,
        tabCount: Int,
        resistance: CGFloat = 0.28
    ) -> CGFloat {
        guard tabCount > 1, rawProgress.isFinite else {
            return 0
        }

        let maxIndex = CGFloat(tabCount - 1)
        let clampedResistance = resistance.isFinite ? min(max(resistance, 0), 1) : 0.28

        if rawProgress < 0 {
            let overshoot = -rawProgress
            let damped = (overshoot * clampedResistance) / (1 + overshoot)
            return -damped
        }

        if rawProgress > maxIndex {
            let overshoot = rawProgress - maxIndex
            let damped = (overshoot * clampedResistance) / (1 + overshoot)
            return maxIndex + damped
        }

        return rawProgress
    }

    /// Maps an active horizontal drag translation into continuous rubber-banded tab progress.
    ///
    /// Dragging left (`translationX < 0`) moves toward higher tab indices (`startIndex + 1`);
    /// dragging right (`translationX > 0`) moves toward lower tab indices (`startIndex - 1`).
    static func dragProgress(
        startIndex: Int,
        translationX: CGFloat,
        containerWidth: CGFloat,
        tabCount: Int
    ) -> CGFloat {
        guard tabCount > 1 else {
            return 0
        }

        let safeStart = min(max(startIndex, 0), tabCount - 1)
        guard translationX.isFinite, containerWidth.isFinite, containerWidth > 0 else {
            return CGFloat(safeStart)
        }

        let rawProgress = CGFloat(safeStart) - (translationX / containerWidth)
        return rubberBandedProgress(rawProgress: rawProgress, tabCount: tabCount)
    }

    /// Resolves the committed destination tab index at the end of a horizontal drag gesture.
    ///
    /// Commits at most one tab forward or backward when either:
    /// - drag distance meets `commitThresholdFraction` of `containerWidth`,
    /// - predicted end translation crosses `commitThresholdFraction` in the same direction, or
    /// - predicted momentum exceeds `commitVelocityPointsPerSecond`.
    static func resolvedTargetIndex(
        startIndex: Int,
        translationX: CGFloat,
        predictedEndTranslationX: CGFloat,
        containerWidth: CGFloat,
        tabCount: Int
    ) -> Int {
        guard tabCount > 1 else {
            return 0
        }

        let safeStart = min(max(startIndex, 0), tabCount - 1)
        guard translationX.isFinite, containerWidth.isFinite, containerWidth > 0 else {
            return safeStart
        }

        let safePredicted = predictedEndTranslationX.isFinite ? predictedEndTranslationX : translationX
        let distanceThreshold = containerWidth * commitThresholdFraction

        if translationX < 0 {
            // Dragged left (toward next tab). Cancel if user reversed strongly right before lift.
            if safePredicted > 0 {
                return safeStart
            }
            let momentumLeft = -(safePredicted - translationX)
            let crossedDistance = -translationX >= distanceThreshold
            let crossedPredicted = -safePredicted >= distanceThreshold
            let crossedVelocity = momentumLeft >= commitVelocityPointsPerSecond
            if crossedDistance || crossedPredicted || crossedVelocity {
                return min(safeStart + 1, tabCount - 1)
            }
            return safeStart
        }

        if translationX > 0 {
            // Dragged right (toward previous tab). Cancel if user reversed strongly left before lift.
            if safePredicted < 0 {
                return safeStart
            }
            let momentumRight = safePredicted - translationX
            let crossedDistance = translationX >= distanceThreshold
            let crossedPredicted = safePredicted >= distanceThreshold
            let crossedVelocity = momentumRight >= commitVelocityPointsPerSecond
            if crossedDistance || crossedPredicted || crossedVelocity {
                return max(safeStart - 1, 0)
            }
            return safeStart
        }

        // Zero translation with pure instantaneous flick impulse.
        if safePredicted <= -commitVelocityPointsPerSecond {
            return min(safeStart + 1, tabCount - 1)
        }
        if safePredicted >= commitVelocityPointsPerSecond {
            return max(safeStart - 1, 0)
        }

        return safeStart
    }

    /// Maps a finger x-coordinate across the bottom tab bar into continuous tab progress
    /// in `0 ... CGFloat(max(0, tabCount - 1))`, aligning each slot's visual center with
    /// its integer tab index.
    static func scrubProgress(
        locationX: CGFloat,
        barWidth: CGFloat,
        tabCount: Int
    ) -> CGFloat {
        guard tabCount > 1, locationX.isFinite, barWidth.isFinite, barWidth > 0 else {
            return 0
        }

        let slotWidth = barWidth / CGFloat(tabCount)
        let rawProgress = (locationX / slotWidth) - 0.5
        let maxIndex = CGFloat(tabCount - 1)
        return min(max(rawProgress, 0), maxIndex)
    }

    /// Returns the nearest valid tab index for a continuous progress value.
    static func nearestIndex(for progress: CGFloat, tabCount: Int) -> Int {
        guard tabCount > 0, progress.isFinite else {
            return 0
        }
        let rounded = Int(progress.rounded())
        return min(max(rounded, 0), tabCount - 1)
    }
}

/// Deterministic post-slide interaction guard ("slide invincibility") that blocks accidental
/// taps, toggles, or book opens while a horizontal tab swipe or tab-bar scrub is active
/// and during a short cooldown window immediately after it settles.
enum TabSwipeInvincibilityPolicy: Sendable {
    /// Post-slide cooldown duration (240 ms) after horizontal dragging, deceleration,
    /// or tab-bar scrubbing ends.
    static let cooldownDuration: TimeInterval = 0.24

    /// Returns whether page content interactions should be blocked right now.
    ///
    /// - Stationary taps (`lastSlideEndedAt == nil` with no active drag/deceleration/scrub)
    ///   are never delayed (`false`).
    /// - Active dragging, deceleration, or tab-bar scrubbing always blocks (`true`).
    /// - After a slide or scrub ends, interactions stay blocked until `cooldown` seconds have
    ///   elapsed (`0 <= now - lastSlideEndedAt < cooldown`).
    /// - Non-finite values or negative elapsed time (`now < lastSlideEndedAt` from a clock
    ///   anomaly) safely fail open (`false`) so the UI can never lock up.
    static func isInteractionBlocked(
        isDragging: Bool,
        isDecelerating: Bool,
        isScrubbing: Bool,
        lastSlideEndedAt: TimeInterval?,
        now: TimeInterval,
        cooldown: TimeInterval = cooldownDuration
    ) -> Bool {
        if isDragging || isDecelerating || isScrubbing {
            return true
        }
        return remainingCooldown(
            lastSlideEndedAt: lastSlideEndedAt,
            now: now,
            cooldown: cooldown
        ) > 0
    }

    /// Returns the remaining invincibility cooldown in seconds (`0` when no cooldown is active).
    static func remainingCooldown(
        lastSlideEndedAt: TimeInterval?,
        now: TimeInterval,
        cooldown: TimeInterval = cooldownDuration
    ) -> TimeInterval {
        guard
            let lastSlideEndedAt,
            lastSlideEndedAt.isFinite,
            now.isFinite,
            cooldown.isFinite,
            cooldown > 0
        else {
            return 0
        }

        let deadline = lastSlideEndedAt + cooldown
        guard deadline.isFinite, now >= lastSlideEndedAt, now < deadline else {
            return 0
        }

        return deadline - now
    }
}

/// Isolated 120 Hz observable channel for live horizontal tab-pager drag and bottom-bar scrub progress.
///
/// Updating `interactiveProgress` or `scrubProgress` notifies only views that read these properties
/// (such as the floating glass tab pill) without invalidating `RootShellView.body` on every frame.
@MainActor
@Observable
final class TabPagerLiveProgress {
    var interactiveProgress: CGFloat?
    var scrubProgress: CGFloat?
    private(set) var pendingCommit: TabPagerPendingCommit? = nil
    @ObservationIgnored private var pendingCommitEpoch: UInt64 = 0
    @ObservationIgnored var onLiveScrubChanged: ((CGFloat?) -> Void)?

    init(
        interactiveProgress: CGFloat? = nil,
        scrubProgress: CGFloat? = nil
    ) {
        self.interactiveProgress = interactiveProgress
        self.scrubProgress = scrubProgress
    }

    func setScrubProgress(_ progress: CGFloat?) {
        guard scrubProgress != progress else {
            return
        }
        scrubProgress = progress
        onLiveScrubChanged?(progress)
    }

    func commitPendingIndex(_ targetIndex: Int, previousSelectedIndex: Int) {
        if targetIndex != previousSelectedIndex {
            pendingCommitEpoch &+= 1
            pendingCommit = TabPagerPendingCommit(
                targetIndex: targetIndex,
                previousSelectedIndex: previousSelectedIndex,
                epoch: pendingCommitEpoch
            )
        } else if pendingCommit != nil {
            pendingCommit = nil
        }
    }

    func reconcileParentSelection(_ incomingSelectedIndex: Int) {
        guard let pending = pendingCommit else {
            return
        }
        switch TabPagerSelectionReconciler.reconcile(
            incomingSelectedIndex: incomingSelectedIndex,
            pendingCommit: pending
        ) {
        case .caughtUp, .overrideWithNewSelection:
            pendingCommit = nil
        case .ignoreStale:
            break
        }
    }

    func clearPendingCommit() {
        if pendingCommit != nil {
            pendingCommit = nil
        }
    }

    func resolvedRestIndex(parentSelectedIndex: Int, tabCount: Int) -> Int {
        guard tabCount > 0 else {
            return 0
        }
        let clampedParent = min(max(parentSelectedIndex, 0), tabCount - 1)
        if let pending = pendingCommit {
            switch TabPagerSelectionReconciler.reconcile(
                incomingSelectedIndex: clampedParent,
                pendingCommit: pending
            ) {
            case .ignoreStale:
                return min(max(pending.targetIndex, 0), tabCount - 1)
            case .caughtUp, .overrideWithNewSelection:
                return clampedParent
            }
        }
        return clampedParent
    }

    func resolvedBubbleProgress(selectedIndex: Int, tabCount: Int) -> CGFloat {
        guard tabCount > 0 else {
            return 0
        }
        let restIndex = resolvedRestIndex(
            parentSelectedIndex: selectedIndex,
            tabCount: tabCount
        )
        let raw = scrubProgress ?? interactiveProgress ?? CGFloat(restIndex)
        let finiteRaw = raw.isFinite ? raw : CGFloat(restIndex)
        let maxIndex = CGFloat(max(0, tabCount - 1))
        return min(max(finiteRaw, 0), maxIndex)
    }
}

/// Tracks a user-initiated swipe commit waiting for the parent SwiftUI binding to propagate.
struct TabPagerPendingCommit: Equatable, Sendable {
    let targetIndex: Int
    let previousSelectedIndex: Int
    let epoch: UInt64
}

/// Outcome of reconciling an incoming parent `selectedIndex` against an active `TabPagerPendingCommit`.
enum TabPagerPendingCommitResolution: Equatable, Sendable {
    /// Parent binding caught up to `targetIndex`; clear the pending commit with no scroll jump.
    case caughtUp
    /// Parent binding delivered the stale `previousSelectedIndex`; ignore it to prevent rollback.
    case ignoreStale
    /// Parent binding delivered a different selection (e.g. direct tap); clear and scroll to it.
    case overrideWithNewSelection
}

/// Pure state-reconciliation rules for eliminating stale-binding rollbacks in `TabPagerViewController`.
enum TabPagerSelectionReconciler: Sendable {
    static func reconcile(
        incomingSelectedIndex: Int,
        pendingCommit: TabPagerPendingCommit
    ) -> TabPagerPendingCommitResolution {
        if incomingSelectedIndex == pendingCommit.targetIndex {
            return .caughtUp
        }
        if incomingSelectedIndex == pendingCommit.previousSelectedIndex {
            return .ignoreStale
        }
        return .overrideWithNewSelection
    }
}
