import CoreGraphics
import Foundation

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
