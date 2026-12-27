import CoreGraphics
import Foundation
import XCTest
@testable import Liseuse

final class TabSwipeEngineTests: XCTestCase {
    func testConstantsMatchSpecification() {
        XCTAssertEqual(TabSwipeEngine.commitThresholdFraction, 0.30, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.commitVelocityPointsPerSecond, 350, accuracy: 0.0001)
    }

    func testRubberBandedProgressWithinBoundsAndOverscroll() {
        // Inside valid range 0 ... 3 remains untouched
        XCTAssertEqual(TabSwipeEngine.rubberBandedProgress(rawProgress: 0.0, tabCount: 4), 0.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.rubberBandedProgress(rawProgress: 1.45, tabCount: 4), 1.45, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.rubberBandedProgress(rawProgress: 3.0, tabCount: 4), 3.0, accuracy: 0.0001)

        // Leading overscroll (< 0) is damped strictly within (-resistance, 0)
        let smallNegative = TabSwipeEngine.rubberBandedProgress(rawProgress: -0.25, tabCount: 4, resistance: 0.28)
        let largeNegative = TabSwipeEngine.rubberBandedProgress(rawProgress: -2.0, tabCount: 4, resistance: 0.28)
        XCTAssertLessThan(smallNegative, 0)
        XCTAssertGreaterThan(smallNegative, -0.25)
        XCTAssertLessThan(largeNegative, smallNegative)
        XCTAssertGreaterThan(largeNegative, -0.28)

        // Trailing overscroll (> 3) is damped strictly within (3, 3 + resistance)
        let smallOverflow = TabSwipeEngine.rubberBandedProgress(rawProgress: 3.25, tabCount: 4, resistance: 0.28)
        let largeOverflow = TabSwipeEngine.rubberBandedProgress(rawProgress: 5.0, tabCount: 4, resistance: 0.28)
        XCTAssertGreaterThan(smallOverflow, 3.0)
        XCTAssertLessThan(smallOverflow, 3.25)
        XCTAssertGreaterThan(largeOverflow, smallOverflow)
        XCTAssertLessThan(largeOverflow, 3.28)

        // Zero resistance clamps hard to bounds
        XCTAssertEqual(TabSwipeEngine.rubberBandedProgress(rawProgress: -1.0, tabCount: 4, resistance: 0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.rubberBandedProgress(rawProgress: 4.5, tabCount: 4, resistance: 0), 3.0, accuracy: 0.0001)

        // Degenerate inputs stay safe
        XCTAssertEqual(TabSwipeEngine.rubberBandedProgress(rawProgress: 1.5, tabCount: 1), 0.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.rubberBandedProgress(rawProgress: .nan, tabCount: 4), 0.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.rubberBandedProgress(rawProgress: .infinity, tabCount: 4), 0.0, accuracy: 0.0001)
    }

    func testDragProgressMapsDirectionAndRubberBandsEdges() {
        // Swiping left (negative translation) advances from tab 0 toward tab 1
        XCTAssertEqual(
            TabSwipeEngine.dragProgress(startIndex: 0, translationX: -200, containerWidth: 400, tabCount: 4),
            0.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            TabSwipeEngine.dragProgress(startIndex: 0, translationX: -400, containerWidth: 400, tabCount: 4),
            1.0,
            accuracy: 0.0001
        )

        // Swiping right (positive translation) moves back from tab 2 toward tab 1
        XCTAssertEqual(
            TabSwipeEngine.dragProgress(startIndex: 2, translationX: 100, containerWidth: 400, tabCount: 4),
            1.75,
            accuracy: 0.0001
        )

        // Overscroll past leading edge (start 0, swipe right) rubber-bands slightly negative
        let leadingOverscroll = TabSwipeEngine.dragProgress(
            startIndex: 0,
            translationX: 200,
            containerWidth: 400,
            tabCount: 4
        )
        XCTAssertLessThan(leadingOverscroll, 0)
        XCTAssertGreaterThan(leadingOverscroll, -0.28)

        // Overscroll past trailing edge (start 3, swipe left) rubber-bands slightly above 3
        let trailingOverscroll = TabSwipeEngine.dragProgress(
            startIndex: 3,
            translationX: -200,
            containerWidth: 400,
            tabCount: 4
        )
        XCTAssertGreaterThan(trailingOverscroll, 3.0)
        XCTAssertLessThan(trailingOverscroll, 3.28)

        // Invalid container width safely returns clamped startIndex
        XCTAssertEqual(
            TabSwipeEngine.dragProgress(startIndex: 2, translationX: -100, containerWidth: 0, tabCount: 4),
            2.0,
            accuracy: 0.0001
        )
    }

    func testResolvedTargetIndexThresholdFlickCancellationAndBounds() {
        // Below 30% slow drag snaps back
        XCTAssertEqual(
            TabSwipeEngine.resolvedTargetIndex(
                startIndex: 1,
                translationX: -110,
                predictedEndTranslationX: -115,
                containerWidth: 400,
                tabCount: 4
            ),
            1
        )

        // At/above 30% commits forward (left) and backward (right)
        XCTAssertEqual(
            TabSwipeEngine.resolvedTargetIndex(
                startIndex: 1,
                translationX: -120,
                predictedEndTranslationX: -120,
                containerWidth: 400,
                tabCount: 4
            ),
            2
        )
        XCTAssertEqual(
            TabSwipeEngine.resolvedTargetIndex(
                startIndex: 2,
                translationX: 130,
                predictedEndTranslationX: 130,
                containerWidth: 400,
                tabCount: 4
            ),
            1
        )

        // Fast flick below 30% translation commits via predicted end translation
        XCTAssertEqual(
            TabSwipeEngine.resolvedTargetIndex(
                startIndex: 0,
                translationX: -45,
                predictedEndTranslationX: -180,
                containerWidth: 400,
                tabCount: 4
            ),
            1
        )

        // Fast flick on wide iPad canvas commits via momentum >= 350 pt
        XCTAssertEqual(
            TabSwipeEngine.resolvedTargetIndex(
                startIndex: 2,
                translationX: 30,
                predictedEndTranslationX: 390,
                containerWidth: 1600,
                tabCount: 4
            ),
            1
        )

        // Reversed direction before lift cancels commit
        XCTAssertEqual(
            TabSwipeEngine.resolvedTargetIndex(
                startIndex: 1,
                translationX: -160,
                predictedEndTranslationX: 40,
                containerWidth: 400,
                tabCount: 4
            ),
            1
        )

        // Clamped at bounds (first & last tab) and never skips more than 1 tab
        XCTAssertEqual(
            TabSwipeEngine.resolvedTargetIndex(
                startIndex: 0,
                translationX: 300,
                predictedEndTranslationX: 450,
                containerWidth: 400,
                tabCount: 4
            ),
            0
        )
        XCTAssertEqual(
            TabSwipeEngine.resolvedTargetIndex(
                startIndex: 3,
                translationX: -300,
                predictedEndTranslationX: -450,
                containerWidth: 400,
                tabCount: 4
            ),
            3
        )
        XCTAssertEqual(
            TabSwipeEngine.resolvedTargetIndex(
                startIndex: 0,
                translationX: -900,
                predictedEndTranslationX: -1200,
                containerWidth: 400,
                tabCount: 4
            ),
            1
        )
    }

    func testScrubProgressAndNearestIndexMapping() {
        // 4 tabs across 400 pt -> slot width 100 pt, centers at 50, 150, 250, 350
        XCTAssertEqual(TabSwipeEngine.scrubProgress(locationX: -20, barWidth: 400, tabCount: 4), 0.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.scrubProgress(locationX: 0, barWidth: 400, tabCount: 4), 0.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.scrubProgress(locationX: 50, barWidth: 400, tabCount: 4), 0.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.scrubProgress(locationX: 100, barWidth: 400, tabCount: 4), 0.5, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.scrubProgress(locationX: 150, barWidth: 400, tabCount: 4), 1.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.scrubProgress(locationX: 250, barWidth: 400, tabCount: 4), 2.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.scrubProgress(locationX: 350, barWidth: 400, tabCount: 4), 3.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.scrubProgress(locationX: 400, barWidth: 400, tabCount: 4), 3.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.scrubProgress(locationX: 520, barWidth: 400, tabCount: 4), 3.0, accuracy: 0.0001)
        XCTAssertEqual(TabSwipeEngine.scrubProgress(locationX: 100, barWidth: 0, tabCount: 4), 0.0, accuracy: 0.0001)

        XCTAssertEqual(TabSwipeEngine.nearestIndex(for: -0.4, tabCount: 4), 0)
        XCTAssertEqual(TabSwipeEngine.nearestIndex(for: 0.49, tabCount: 4), 0)
        XCTAssertEqual(TabSwipeEngine.nearestIndex(for: 0.51, tabCount: 4), 1)
        XCTAssertEqual(TabSwipeEngine.nearestIndex(for: 1.6, tabCount: 4), 2)
        XCTAssertEqual(TabSwipeEngine.nearestIndex(for: 2.8, tabCount: 4), 3)
        XCTAssertEqual(TabSwipeEngine.nearestIndex(for: 9.0, tabCount: 4), 3)
        XCTAssertEqual(TabSwipeEngine.nearestIndex(for: .nan, tabCount: 4), 0)
        XCTAssertEqual(TabSwipeEngine.nearestIndex(for: 1.0, tabCount: 0), 0)
    }

    func testRootTabBarPolicyHidesTabBarOnPushedSubroutesAndSelectionMode() {
        // Root of every tab shows the floating tab bar when not hidden by selection mode
        for section in AppSection.allCases {
            XCTAssertFalse(
                RootTabBarPolicy.isCurrentTabSubroutePushed(
                    selectedSection: section,
                    sourcesDepth: 0,
                    settingsDepth: 0
                )
            )
            XCTAssertTrue(
                RootTabBarPolicy.shouldShowFloatingTabBar(
                    isTabBarHidden: false,
                    selectedSection: section,
                    sourcesDepth: 0,
                    settingsDepth: 0
                )
            )
            XCTAssertTrue(
                RootTabBarPolicy.shouldScrollToTopOnRetap(
                    selectedSection: section,
                    sourcesDepth: 0,
                    settingsDepth: 0
                )
            )
        }

        // Pushed subroute in Sources hides tab bar on Sources only
        XCTAssertTrue(
            RootTabBarPolicy.isCurrentTabSubroutePushed(
                selectedSection: .sources,
                sourcesDepth: 1,
                settingsDepth: 0
            )
        )
        XCTAssertFalse(
            RootTabBarPolicy.shouldShowFloatingTabBar(
                isTabBarHidden: false,
                selectedSection: .sources,
                sourcesDepth: 1,
                settingsDepth: 0
            )
        )
        XCTAssertFalse(
            RootTabBarPolicy.shouldScrollToTopOnRetap(
                selectedSection: .sources,
                sourcesDepth: 1,
                settingsDepth: 0
            )
        )
        XCTAssertTrue(
            RootTabBarPolicy.shouldShowFloatingTabBar(
                isTabBarHidden: false,
                selectedSection: .bibliotheque,
                sourcesDepth: 1,
                settingsDepth: 0
            )
        )

        // Pushed subroute in Réglages hides tab bar on Réglages only
        XCTAssertTrue(
            RootTabBarPolicy.isCurrentTabSubroutePushed(
                selectedSection: .reglages,
                sourcesDepth: 0,
                settingsDepth: 1
            )
        )
        XCTAssertFalse(
            RootTabBarPolicy.shouldShowFloatingTabBar(
                isTabBarHidden: false,
                selectedSection: .reglages,
                sourcesDepth: 0,
                settingsDepth: 1
            )
        )
        XCTAssertFalse(
            RootTabBarPolicy.shouldScrollToTopOnRetap(
                selectedSection: .reglages,
                sourcesDepth: 0,
                settingsDepth: 1
            )
        )
        XCTAssertTrue(
            RootTabBarPolicy.shouldShowFloatingTabBar(
                isTabBarHidden: false,
                selectedSection: .statistiques,
                sourcesDepth: 0,
                settingsDepth: 1
            )
        )

        // Multi-select mode hides floating tab bar even at root
        XCTAssertFalse(
            RootTabBarPolicy.shouldShowFloatingTabBar(
                isTabBarHidden: true,
                selectedSection: .bibliotheque,
                sourcesDepth: 0,
                settingsDepth: 0
            )
        )
    }

    // MARK: - Slide Invincibility Policy

    func testInvincibilityCooldownConstantIs240Milliseconds() {
        XCTAssertEqual(TabSwipeInvincibilityPolicy.cooldownDuration, 0.24, accuracy: 0.0001)
    }

    func testInvincibilityBlocksDuringActiveDragDecelerationAndScrub() {
        XCTAssertTrue(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: true,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: nil,
                now: 10.0
            )
        )
        XCTAssertTrue(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: true,
                isScrubbing: false,
                lastSlideEndedAt: nil,
                now: 10.0
            )
        )
        XCTAssertTrue(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: true,
                lastSlideEndedAt: nil,
                now: 10.0
            )
        )
        // Active gesture blocks even if timestamp is non-finite or stale
        XCTAssertTrue(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: true,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: 1.0,
                now: .nan
            )
        )
    }

    func testInvincibilityBlocksInsideCooldownAndUnblocksAtAndAfter240ms() {
        let endedAt: TimeInterval = 100.0

        // Inside 240 ms cooldown window: 0 ms, 120 ms, 239 ms
        XCTAssertTrue(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: endedAt,
                now: endedAt + 0.0
            )
        )
        XCTAssertTrue(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: endedAt,
                now: endedAt + 0.12
            )
        )
        XCTAssertTrue(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: endedAt,
                now: endedAt + 0.239
            )
        )

        // At and after 240 ms: 240 ms, 300 ms
        XCTAssertFalse(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: endedAt,
                now: endedAt + 0.24
            )
        )
        XCTAssertFalse(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: endedAt,
                now: endedAt + 0.30
            )
        )
    }

    func testInvincibilityAllowsStationaryTapsWithZeroDelay() {
        XCTAssertFalse(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: nil,
                now: 42.0
            )
        )
        XCTAssertEqual(
            TabSwipeInvincibilityPolicy.remainingCooldown(lastSlideEndedAt: nil, now: 42.0),
            0.0,
            accuracy: 0.0001
        )
    }

    func testInvincibilityHandlesNonFiniteAndClockRewindSafely() {
        // Clock rewind (now < lastSlideEndedAt) fails open so UI never locks up
        XCTAssertFalse(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: 50.0,
                now: 49.9
            )
        )
        XCTAssertEqual(
            TabSwipeInvincibilityPolicy.remainingCooldown(lastSlideEndedAt: 50.0, now: 49.9),
            0.0,
            accuracy: 0.0001
        )

        // Non-finite timestamps or non-positive cooldown fail open
        XCTAssertFalse(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: .nan,
                now: 10.0
            )
        )
        XCTAssertFalse(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: 10.0,
                now: .nan
            )
        )
        XCTAssertFalse(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: .infinity,
                now: .infinity
            )
        )
        XCTAssertFalse(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: 10.0,
                now: 10.05,
                cooldown: 0.0
            )
        )
        XCTAssertFalse(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: 10.0,
                now: 10.05,
                cooldown: -0.5
            )
        )
        XCTAssertFalse(
            TabSwipeInvincibilityPolicy.isInteractionBlocked(
                isDragging: false,
                isDecelerating: false,
                isScrubbing: false,
                lastSlideEndedAt: 10.0,
                now: 10.05,
                cooldown: .nan
            )
        )
    }

    func testInvincibilityRemainingCooldownAccuracy() {
        let endedAt: TimeInterval = 25.0

        XCTAssertEqual(
            TabSwipeInvincibilityPolicy.remainingCooldown(lastSlideEndedAt: endedAt, now: endedAt),
            0.24,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            TabSwipeInvincibilityPolicy.remainingCooldown(lastSlideEndedAt: endedAt, now: endedAt + 0.10),
            0.14,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            TabSwipeInvincibilityPolicy.remainingCooldown(lastSlideEndedAt: endedAt, now: endedAt + 0.239),
            0.001,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            TabSwipeInvincibilityPolicy.remainingCooldown(lastSlideEndedAt: endedAt, now: endedAt + 0.24),
            0.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            TabSwipeInvincibilityPolicy.remainingCooldown(lastSlideEndedAt: endedAt, now: endedAt + 1.0),
            0.0,
            accuracy: 0.0001
        )
        // Custom cooldown override
        XCTAssertEqual(
            TabSwipeInvincibilityPolicy.remainingCooldown(
                lastSlideEndedAt: endedAt,
                now: endedAt + 0.15,
                cooldown: 0.50
            ),
            0.35,
            accuracy: 0.0001
        )
    }
}
