import CoreGraphics
import Foundation
import SwiftUI
import UIKit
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

    // MARK: - Native UIKit Tab Pager

    @MainActor
    func testTabPagerScrollViewTouchesShouldCancelControls() {
        let scrollView = TabPagerScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

        XCTAssertTrue(scrollView.touchesShouldCancel(in: UIButton()))
        XCTAssertTrue(scrollView.touchesShouldCancel(in: UISwitch()))
        XCTAssertFalse(scrollView.touchesShouldCancel(in: UISlider()))
    }

    @MainActor
    func testTabPagerScrollViewAllowsMidPageRecoveryInsideExclusionRect() {
        let scrollView = TabPagerScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        scrollView.contentSize = CGSize(width: 1600, height: 800)
        scrollView.isSwipeEnabled = true
        scrollView.exclusionRects = [CGRect(x: -10, y: -10, width: 420, height: 820)]

        // Settled on an exact page boundary: touch inside exclusion rect is rejected.
        scrollView.contentOffset = CGPoint(x: 0, y: 0)
        XCTAssertFalse(scrollView.isMidPageTransition)
        XCTAssertFalse(scrollView.gestureRecognizerShouldBegin(scrollView.panGestureRecognizer))

        // Mid-page offset: bypasses exclusion rects so halted deceleration can recover cleanly.
        scrollView.contentOffset = CGPoint(x: 160, y: 0)
        XCTAssertTrue(scrollView.isMidPageTransition)
        XCTAssertTrue(scrollView.gestureRecognizerShouldBegin(scrollView.panGestureRecognizer))

        // When swiping is disabled, gesture remains rejected.
        scrollView.isSwipeEnabled = false
        XCTAssertFalse(scrollView.gestureRecognizerShouldBegin(scrollView.panGestureRecognizer))
    }

    @MainActor
    func testTabPagerViewControllerStuckInteractionRecoveryUnlocksAndSnaps() {
        let controller = TabPagerViewController(pageCount: 4, initialSelectedIndex: 0) { _ in
            EmptyView()
        }
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.view.layoutIfNeeded()

        var committedIndices: [Int] = []
        var progressEvents: [CGFloat?] = []
        var stateEvents: [(Bool, Bool)] = []

        controller.update(
            selectedIndex: 0,
            scrubProgress: nil,
            isSwipeEnabled: true,
            isContentInteractionBlocked: false,
            exclusionRects: [],
            reduceMotion: true,
            onInteractiveProgressChanged: { progressEvents.append($0) },
            onCommittedIndexChanged: { committedIndices.append($0) },
            onInteractionStateChanged: { stateEvents.append(($0, $1)) },
            pageContent: { _ in EmptyView() }
        )

        // Simulate a flick that entered deceleration and was halted mid-page without delegate end callbacks.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 310, y: 0)
        controller.scrollViewDidEndDragging(controller.scrollView, willDecelerate: true)
        progressEvents.removeAll()
        stateEvents.removeAll()

        controller.recoverStuckUserInteractionIfNeeded()

        XCTAssertEqual(controller.scrollView.contentOffset.x, 400, accuracy: 0.001)
        XCTAssertEqual(committedIndices.last, 1)
        XCTAssertFalse(progressEvents.isEmpty)
        if let lastProgress = progressEvents.last {
            XCTAssertNil(lastProgress)
        }
        XCTAssertEqual(stateEvents.last?.0, false)
        XCTAssertEqual(stateEvents.last?.1, false)
    }

    @MainActor
    func testTabPagerViewControllerScrubHandoffAndResizeRealignment() {
        let controller = TabPagerViewController(pageCount: 4, initialSelectedIndex: 0) { _ in
            EmptyView()
        }
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.view.layoutIfNeeded()

        var progressEvents: [CGFloat?] = []
        var stateEvents: [(Bool, Bool)] = []

        func applyUpdate(
            selectedIndex: Int,
            scrubProgress: CGFloat?,
            reduceMotion: Bool = true
        ) {
            controller.update(
                selectedIndex: selectedIndex,
                scrubProgress: scrubProgress,
                isSwipeEnabled: true,
                isContentInteractionBlocked: false,
                exclusionRects: [],
                reduceMotion: reduceMotion,
                onInteractiveProgressChanged: { progressEvents.append($0) },
                onCommittedIndexChanged: { _ in },
                onInteractionStateChanged: { stateEvents.append(($0, $1)) },
                pageContent: { _ in EmptyView() }
            )
        }

        applyUpdate(selectedIndex: 0, scrubProgress: nil)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 0, accuracy: 0.001)

        // 1. Tab-bar scrub handoff during active deceleration cancels deceleration and tracks scrub.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 180, y: 0)
        controller.scrollViewDidEndDragging(controller.scrollView, willDecelerate: true)
        progressEvents.removeAll()
        stateEvents.removeAll()

        applyUpdate(selectedIndex: 0, scrubProgress: 2.5)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 1000, accuracy: 0.001)
        XCTAssertTrue(stateEvents.isEmpty)
        XCTAssertTrue(progressEvents.isEmpty)

        flushMainQueue()
        XCTAssertEqual(stateEvents.last?.0, false)
        XCTAssertEqual(stateEvents.last?.1, false)
        XCTAssertFalse(progressEvents.isEmpty)
        if let lastProgress = progressEvents.last {
            XCTAssertNil(lastProgress)
        }

        // Settling scrub aligns contentOffset.x to exact multiple of pageWidth (3 * 400 = 1200).
        applyUpdate(selectedIndex: 3, scrubProgress: nil)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 1200, accuracy: 0.001)

        // 2. Direct tab tap during active deceleration preempts deceleration cleanly.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 950, y: 0)
        controller.scrollViewDidEndDragging(controller.scrollView, willDecelerate: true)
        progressEvents.removeAll()
        stateEvents.removeAll()

        applyUpdate(selectedIndex: 1, scrubProgress: nil)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 400, accuracy: 0.001)
        XCTAssertTrue(stateEvents.isEmpty)
        XCTAssertTrue(progressEvents.isEmpty)

        flushMainQueue()
        XCTAssertEqual(stateEvents.last?.0, false)
        XCTAssertEqual(stateEvents.last?.1, false)
        XCTAssertFalse(progressEvents.isEmpty)
        if let lastProgress = progressEvents.last {
            XCTAssertNil(lastProgress)
        }

        // 3. Resize / rotation realignment cancels active deceleration and snaps to exact pageWidth multiple.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 520, y: 0)
        controller.scrollViewDidEndDragging(controller.scrollView, willDecelerate: true)
        progressEvents.removeAll()
        stateEvents.removeAll()

        let rotatedWidth: CGFloat = 844
        controller.view.frame = CGRect(x: 0, y: 0, width: rotatedWidth, height: 390)
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()

        XCTAssertEqual(controller.scrollView.contentOffset.x, 1 * rotatedWidth, accuracy: 0.001)
        XCTAssertTrue(stateEvents.isEmpty)
        XCTAssertTrue(progressEvents.isEmpty)

        flushMainQueue()
        XCTAssertEqual(stateEvents.last?.0, false)
        XCTAssertEqual(stateEvents.last?.1, false)
        XCTAssertFalse(progressEvents.isEmpty)
        if let lastProgress = progressEvents.last {
            XCTAssertNil(lastProgress)
        }
    }

    @MainActor
    func testTabPagerViewControllerDeferredResetDoesNotClobberNewDrag() {
        let controller = TabPagerViewController(pageCount: 4, initialSelectedIndex: 0) { _ in
            EmptyView()
        }
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.view.layoutIfNeeded()

        var progressEvents: [CGFloat?] = []
        var stateEvents: [(Bool, Bool)] = []

        func applyUpdate(selectedIndex: Int, scrubProgress: CGFloat?) {
            controller.update(
                selectedIndex: selectedIndex,
                scrubProgress: scrubProgress,
                isSwipeEnabled: true,
                isContentInteractionBlocked: false,
                exclusionRects: [],
                reduceMotion: true,
                onInteractiveProgressChanged: { progressEvents.append($0) },
                onCommittedIndexChanged: { _ in },
                onInteractionStateChanged: { stateEvents.append(($0, $1)) },
                pageContent: { _ in EmptyView() }
            )
        }

        applyUpdate(selectedIndex: 0, scrubProgress: nil)

        // Enter active deceleration, then trigger a scrub handoff that queues a deferred reset.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 180, y: 0)
        controller.scrollViewDidEndDragging(controller.scrollView, willDecelerate: true)
        progressEvents.removeAll()
        stateEvents.removeAll()

        applyUpdate(selectedIndex: 0, scrubProgress: 1.5)
        XCTAssertTrue(stateEvents.isEmpty)
        XCTAssertTrue(progressEvents.isEmpty)

        // Before the main queue drains, start a new drag (bumping interactionEpoch).
        controller.scrollViewWillBeginDragging(controller.scrollView)
        XCTAssertEqual(stateEvents.count, 1)
        XCTAssertEqual(stateEvents.last?.0, true)
        XCTAssertEqual(stateEvents.last?.1, false)

        // Pumping the main queue must drop the stale deferred reset so active drag state stays intact.
        flushMainQueue()
        XCTAssertEqual(stateEvents.count, 1)
        XCTAssertEqual(stateEvents.last?.0, true)
        XCTAssertEqual(stateEvents.last?.1, false)
        XCTAssertTrue(progressEvents.isEmpty)
    }

    // MARK: - Stale-Binding Rollback Prevention & Live Progress Channel

    func testSelectionReconcilerClassifiesCaughtUpStaleAndOverride() {
        let pending = TabPagerPendingCommit(targetIndex: 1, previousSelectedIndex: 0, epoch: 3)

        XCTAssertEqual(
            TabPagerSelectionReconciler.reconcile(incomingSelectedIndex: 1, pendingCommit: pending),
            .caughtUp
        )
        XCTAssertEqual(
            TabPagerSelectionReconciler.reconcile(incomingSelectedIndex: 0, pendingCommit: pending),
            .ignoreStale
        )
        XCTAssertEqual(
            TabPagerSelectionReconciler.reconcile(incomingSelectedIndex: 3, pendingCommit: pending),
            .overrideWithNewSelection
        )
    }

    @MainActor
    func testStaleParentBindingAfterSwipeDoesNotRollBackOrFlicker() {
        let controller = TabPagerViewController(pageCount: 4, initialSelectedIndex: 0) { _ in
            EmptyView()
        }
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.view.layoutIfNeeded()

        var committedIndices: [Int] = []

        func applyUpdate(
            selectedIndex: Int,
            isContentInteractionBlocked: Bool = false
        ) {
            controller.update(
                selectedIndex: selectedIndex,
                scrubProgress: nil,
                isSwipeEnabled: true,
                isContentInteractionBlocked: isContentInteractionBlocked,
                exclusionRects: [],
                reduceMotion: true,
                onInteractiveProgressChanged: { _ in },
                onCommittedIndexChanged: { committedIndices.append($0) },
                onInteractionStateChanged: { _, _ in },
                pageContent: { _ in EmptyView() }
            )
        }

        applyUpdate(selectedIndex: 0)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 0, accuracy: 0.001)
        XCTAssertEqual(controller.committedIndex, 0)
        XCTAssertFalse(controller.hasPendingUserCommit)

        // User swipes from tab 0 -> tab 1 and finishes deceleration.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 400, y: 0)
        controller.scrollViewDidScroll(controller.scrollView)
        controller.scrollViewDidEndDecelerating(controller.scrollView)

        XCTAssertEqual(committedIndices, [1])
        XCTAssertEqual(controller.committedIndex, 1)
        XCTAssertTrue(controller.hasPendingUserCommit)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 400, accuracy: 0.001)

        // Stale parent binding (selectedIndex == 0) arrives before parent state propagates.
        applyUpdate(selectedIndex: 0, isContentInteractionBlocked: false)

        // Must NOT roll back contentOffset.x to 0 or overwrite committedIndex.
        XCTAssertEqual(controller.scrollView.contentOffset.x, 400, accuracy: 0.001)
        XCTAssertEqual(controller.committedIndex, 1)
        XCTAssertTrue(controller.hasPendingUserCommit)
        XCTAssertFalse(controller.children[0].view.isUserInteractionEnabled)
        XCTAssertTrue(controller.children[1].view.isUserInteractionEnabled)

        // Parent catches up with selectedIndex == 1 -> clears pending commit cleanly with no jump.
        applyUpdate(selectedIndex: 1, isContentInteractionBlocked: false)

        XCTAssertEqual(controller.scrollView.contentOffset.x, 400, accuracy: 0.001)
        XCTAssertEqual(controller.committedIndex, 1)
        XCTAssertFalse(controller.hasPendingUserCommit)
        XCTAssertTrue(controller.children[1].view.isUserInteractionEnabled)
    }

    @MainActor
    func testDirectTabTapOverridesActivePendingUserCommit() {
        let controller = TabPagerViewController(pageCount: 4, initialSelectedIndex: 0) { _ in
            EmptyView()
        }
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.view.layoutIfNeeded()

        func applyUpdate(selectedIndex: Int) {
            controller.update(
                selectedIndex: selectedIndex,
                scrubProgress: nil,
                isSwipeEnabled: true,
                isContentInteractionBlocked: false,
                exclusionRects: [],
                reduceMotion: true,
                onInteractiveProgressChanged: { _ in },
                onCommittedIndexChanged: { _ in },
                onInteractionStateChanged: { _, _ in },
                pageContent: { _ in EmptyView() }
            )
        }

        applyUpdate(selectedIndex: 0)

        // Swipe 0 -> 1 leaves pendingUserCommit(target: 1, previous: 0).
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 400, y: 0)
        controller.scrollViewDidEndDecelerating(controller.scrollView)
        XCTAssertTrue(controller.hasPendingUserCommit)
        XCTAssertEqual(controller.committedIndex, 1)

        // User immediately taps tab 3 before parent propagates tab 1.
        applyUpdate(selectedIndex: 3)

        XCTAssertFalse(controller.hasPendingUserCommit)
        XCTAssertEqual(controller.committedIndex, 3)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 1200, accuracy: 0.001)
    }

    @MainActor
    func testRapidChainedSwipesAndCancelledPartialSwipeSettleWithoutRollback() {
        let controller = TabPagerViewController(pageCount: 4, initialSelectedIndex: 0) { _ in
            EmptyView()
        }
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.view.layoutIfNeeded()

        var committedIndices: [Int] = []

        func applyUpdate(selectedIndex: Int) {
            controller.update(
                selectedIndex: selectedIndex,
                scrubProgress: nil,
                isSwipeEnabled: true,
                isContentInteractionBlocked: false,
                exclusionRects: [],
                reduceMotion: true,
                onInteractiveProgressChanged: { _ in },
                onCommittedIndexChanged: { committedIndices.append($0) },
                onInteractionStateChanged: { _, _ in },
                pageContent: { _ in EmptyView() }
            )
        }

        applyUpdate(selectedIndex: 0)

        // 1. Rapid chained swipe 0 -> 1 -> 2 before parent delivers 1.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 400, y: 0)
        controller.scrollViewDidEndDecelerating(controller.scrollView)
        XCTAssertEqual(controller.committedIndex, 1)

        // Start second swipe immediately toward tab 2.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 620, y: 0)
        controller.scrollViewDidEndDragging(controller.scrollView, willDecelerate: true)

        // Stale selectedIndex == 0 arrives mid-deceleration of swipe 2 -> must NOT cancel or roll back.
        applyUpdate(selectedIndex: 0)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 620, accuracy: 0.001)

        // Swipe 2 finishes at tab 2.
        controller.scrollView.contentOffset = CGPoint(x: 800, y: 0)
        controller.scrollViewDidEndDecelerating(controller.scrollView)
        XCTAssertEqual(controller.committedIndex, 2)
        XCTAssertTrue(controller.hasPendingUserCommit)

        // Stale selectedIndex == 0 arrives after swipe 2 settles -> still ignored.
        applyUpdate(selectedIndex: 0)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 800, accuracy: 0.001)
        XCTAssertEqual(controller.committedIndex, 2)

        // Parent catches up to 2 -> clears pending commit cleanly.
        applyUpdate(selectedIndex: 2)
        XCTAssertFalse(controller.hasPendingUserCommit)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 800, accuracy: 0.001)
        XCTAssertEqual(committedIndices, [1, 2])

        // 2. Cancelled partial swipe from tab 2 (drags 80 pt, snaps back to tab 2).
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 880, y: 0)
        controller.scrollViewDidScroll(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 800, y: 0)
        controller.scrollViewDidEndDecelerating(controller.scrollView)

        XCTAssertEqual(controller.committedIndex, 2)
        XCTAssertFalse(controller.hasPendingUserCommit)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 800, accuracy: 0.001)

        applyUpdate(selectedIndex: 2)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 800, accuracy: 0.001)
        XCTAssertEqual(controller.committedIndex, 2)
    }

    @MainActor
    func testLiveProgressChannelIsolatesScrollFramesFromClosureCallback() {
        let controller = TabPagerViewController(pageCount: 4, initialSelectedIndex: 0) { _ in
            EmptyView()
        }
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.view.layoutIfNeeded()

        let liveProgress = TabPagerLiveProgress()
        var legacyCallbackCount = 0

        controller.update(
            selectedIndex: 0,
            scrubProgress: nil,
            isSwipeEnabled: true,
            isContentInteractionBlocked: false,
            exclusionRects: [],
            reduceMotion: true,
            liveProgress: liveProgress,
            onInteractiveProgressChanged: { _ in legacyCallbackCount += 1 },
            onCommittedIndexChanged: { _ in },
            onInteractionStateChanged: { _, _ in },
            pageContent: { _ in EmptyView() }
        )

        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 100, y: 0)
        controller.scrollViewDidScroll(controller.scrollView)
        XCTAssertEqual(liveProgress.interactiveProgress ?? -1, 0.25, accuracy: 0.0001)

        controller.scrollView.contentOffset = CGPoint(x: 300, y: 0)
        controller.scrollViewDidScroll(controller.scrollView)
        XCTAssertEqual(liveProgress.interactiveProgress ?? -1, 0.75, accuracy: 0.0001)

        controller.scrollView.contentOffset = CGPoint(x: 400, y: 0)
        controller.scrollViewDidEndDecelerating(controller.scrollView)
        XCTAssertNil(liveProgress.interactiveProgress)
        XCTAssertEqual(legacyCallbackCount, 0)
    }

    @MainActor
    func testLiveProgressScreenSwipeSettlePreventsBubbleRollbackOnStaleParentIndex() {
        let liveProgress = TabPagerLiveProgress(interactiveProgress: 1.0)

        liveProgress.commitPendingIndex(1, previousSelectedIndex: 0)
        liveProgress.interactiveProgress = nil

        XCTAssertEqual(liveProgress.pendingCommit?.targetIndex, 1)
        XCTAssertEqual(liveProgress.pendingCommit?.previousSelectedIndex, 0)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 0, tabCount: 4),
            1.0,
            accuracy: 0.0001
        )

        // Reconciling a stale parent index keeps the pending commit intact.
        liveProgress.reconcileParentSelection(0)
        XCTAssertNotNil(liveProgress.pendingCommit)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 0, tabCount: 4),
            1.0,
            accuracy: 0.0001
        )

        // Parent catches up -> clears pending commit and remains locked at 1.0.
        liveProgress.reconcileParentSelection(1)
        XCTAssertNil(liveProgress.pendingCommit)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 1, tabCount: 4),
            1.0,
            accuracy: 0.0001
        )

        // Degenerate/non-finite inputs remain safely clamped.
        liveProgress.interactiveProgress = .nan
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 1, tabCount: 4),
            1.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 1, tabCount: 0),
            0.0,
            accuracy: 0.0001
        )
    }

    @MainActor
    func testLiveProgressBottomBarScrubEndPreventsBubbleRollbackOnStaleParentIndex() {
        let liveProgress = TabPagerLiveProgress()

        liveProgress.setScrubProgress(1.8)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 0, tabCount: 4),
            1.8,
            accuracy: 0.0001
        )

        liveProgress.commitPendingIndex(2, previousSelectedIndex: 0)
        liveProgress.setScrubProgress(nil)

        XCTAssertNil(liveProgress.scrubProgress)
        XCTAssertEqual(liveProgress.pendingCommit?.targetIndex, 2)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 0, tabCount: 4),
            2.0,
            accuracy: 0.0001
        )

        // Stale parent index does not roll back; caught-up index clears pending commit.
        liveProgress.reconcileParentSelection(0)
        XCTAssertNotNil(liveProgress.pendingCommit)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 0, tabCount: 4),
            2.0,
            accuracy: 0.0001
        )

        liveProgress.reconcileParentSelection(2)
        XCTAssertNil(liveProgress.pendingCommit)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 2, tabCount: 4),
            2.0,
            accuracy: 0.0001
        )
    }

    @MainActor
    func testLiveProgressDirectTapOverrideClearsPendingCommitAndResolvesToNewTab() {
        let liveProgress = TabPagerLiveProgress()

        liveProgress.commitPendingIndex(1, previousSelectedIndex: 0)
        XCTAssertEqual(liveProgress.pendingCommit?.targetIndex, 1)

        // External override / direct tap to tab 3 resolves immediately to 3.0 and clears pendingCommit.
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 3, tabCount: 4),
            3.0,
            accuracy: 0.0001
        )

        liveProgress.reconcileParentSelection(3)
        XCTAssertNil(liveProgress.pendingCommit)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 3, tabCount: 4),
            3.0,
            accuracy: 0.0001
        )
    }

    @MainActor
    func testTabPagerViewControllerIntegrationWithLiveProgressPreventsBubbleRollback() {
        let controller = TabPagerViewController(pageCount: 4, initialSelectedIndex: 0) { _ in
            EmptyView()
        }
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.view.layoutIfNeeded()

        let liveProgress = TabPagerLiveProgress()
        var committedIndices: [Int] = []

        func applyUpdate(selectedIndex: Int) {
            controller.update(
                selectedIndex: selectedIndex,
                scrubProgress: nil,
                isSwipeEnabled: true,
                isContentInteractionBlocked: false,
                exclusionRects: [],
                reduceMotion: true,
                liveProgress: liveProgress,
                onInteractiveProgressChanged: { _ in },
                onCommittedIndexChanged: { committedIndices.append($0) },
                onInteractionStateChanged: { _, _ in },
                pageContent: { _ in EmptyView() }
            )
        }

        applyUpdate(selectedIndex: 0)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 0, tabCount: 4),
            0.0,
            accuracy: 0.0001
        )

        // Simulate user swipe from tab 0 -> tab 1 without parent binding updating yet.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 200, y: 0)
        controller.scrollViewDidScroll(controller.scrollView)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 0, tabCount: 4),
            0.5,
            accuracy: 0.0001
        )

        controller.scrollView.contentOffset = CGPoint(x: 400, y: 0)
        controller.scrollViewDidScroll(controller.scrollView)
        controller.scrollViewDidEndDecelerating(controller.scrollView)

        XCTAssertEqual(committedIndices, [1])
        XCTAssertNil(liveProgress.interactiveProgress)
        XCTAssertEqual(liveProgress.pendingCommit?.targetIndex, 1)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 0, tabCount: 4),
            1.0,
            accuracy: 0.0001
        )

        // Stale parent update (selectedIndex == 0) must keep bubble locked at 1.0.
        applyUpdate(selectedIndex: 0)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 400, accuracy: 0.001)
        XCTAssertEqual(liveProgress.pendingCommit?.targetIndex, 1)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 0, tabCount: 4),
            1.0,
            accuracy: 0.0001
        )

        // Caught-up parent update (selectedIndex == 1) clears pendingCommit cleanly and stays at 1.0.
        applyUpdate(selectedIndex: 1)
        XCTAssertEqual(controller.scrollView.contentOffset.x, 400, accuracy: 0.001)
        XCTAssertNil(liveProgress.pendingCommit)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 1, tabCount: 4),
            1.0,
            accuracy: 0.0001
        )
    }

    @MainActor
    func testTabPagerViewControllerChainedSwipeEmitsInteractiveProgressBeforeClearingPendingCommit() {
        let controller = TabPagerViewController(pageCount: 4, initialSelectedIndex: 0) { _ in
            EmptyView()
        }
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.view.layoutIfNeeded()

        let liveProgress = TabPagerLiveProgress()

        controller.update(
            selectedIndex: 0,
            scrubProgress: nil,
            isSwipeEnabled: true,
            isContentInteractionBlocked: false,
            exclusionRects: [],
            reduceMotion: true,
            liveProgress: liveProgress,
            onInteractiveProgressChanged: { _ in },
            onCommittedIndexChanged: { _ in },
            onInteractionStateChanged: { _, _ in },
            pageContent: { _ in EmptyView() }
        )

        // Settle swipe 0 -> 1 while parent selectedIndex is still 0.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        controller.scrollView.contentOffset = CGPoint(x: 400, y: 0)
        controller.scrollViewDidScroll(controller.scrollView)
        controller.scrollViewDidEndDecelerating(controller.scrollView)
        XCTAssertNil(liveProgress.interactiveProgress)
        XCTAssertEqual(liveProgress.pendingCommit?.targetIndex, 1)

        // Immediately start chained swipe from tab 1 before scrollViewDidScroll fires.
        controller.scrollViewWillBeginDragging(controller.scrollView)
        XCTAssertNil(liveProgress.pendingCommit)
        XCTAssertEqual(liveProgress.interactiveProgress ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            liveProgress.resolvedBubbleProgress(selectedIndex: 0, tabCount: 4),
            1.0,
            accuracy: 0.0001
        )
    }

    @MainActor
    func testTabPagerScrollViewDirectionalConeAcceptsAngledHorizontalSwipesAndRejectsVerticalScrolls() {
        // Horizontal and mildly angled horizontal swipes (|dx| > |dy| * 1.35) are accepted
        XCTAssertTrue(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: CGPoint(x: -120, y: 60),
                velocity: .zero
            )
        )
        XCTAssertTrue(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: CGPoint(x: 120, y: -60),
                velocity: .zero
            )
        )

        // Translation takes priority over noisy initial-frame vertical velocity
        XCTAssertTrue(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: CGPoint(x: -120, y: 60),
                velocity: CGPoint(x: 10, y: 500)
            )
        )

        // Vertical and slightly diagonal vertical thumb scrolls remain cleanly rejected
        XCTAssertFalse(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: CGPoint(x: 40, y: 120),
                velocity: .zero
            )
        )
        XCTAssertFalse(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: CGPoint(x: 0, y: 120),
                velocity: .zero
            )
        )
        XCTAssertFalse(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: CGPoint(x: 12, y: 15),
                velocity: .zero
            )
        )
        XCTAssertFalse(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: CGPoint(x: -60, y: 75),
                velocity: .zero
            )
        )

        // Zero translation + zero velocity never hijacks ambiguous starts
        XCTAssertFalse(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: .zero,
                velocity: .zero
            )
        )

        // Falls back to velocity only when translation == .zero
        XCTAssertTrue(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: .zero,
                velocity: CGPoint(x: -140, y: 80)
            )
        )
        XCTAssertFalse(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: .zero,
                velocity: CGPoint(x: 40, y: 120)
            )
        )
        XCTAssertFalse(
            TabPagerScrollView.shouldBeginHorizontalSwipe(
                translation: .zero,
                velocity: CGPoint(x: 60, y: 75)
            )
        )
    }

    @MainActor
    func testTabPagerScrollViewActivePageLocationHasZeroSafeAreaOffsetDrift() {
        final class StubLocationGestureRecognizer: UIGestureRecognizer {
            var stubbedLocation: CGPoint = .zero
            override func location(in view: UIView?) -> CGPoint {
                stubbedLocation
            }
        }

        let scrollView = TabPagerScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let pageController = UIViewController()
        pageController.additionalSafeAreaInsets = UIEdgeInsets(top: 59, left: 12, bottom: 34, right: 12)
        pageController.view.frame = scrollView.bounds
        scrollView.addSubview(pageController.view)
        pageController.view.layoutIfNeeded()

        scrollView.activePageViewProvider = { pageController.view }

        let recognizer = StubLocationGestureRecognizer(target: nil, action: nil)
        recognizer.stubbedLocation = CGPoint(x: 140, y: 260)

        let reported = scrollView.activePageLocation(for: recognizer)
        XCTAssertEqual(reported.x, 140, accuracy: 0.001)
        XCTAssertEqual(reported.y, 260, accuracy: 0.001)
    }

    @MainActor
    func testTabPagerScrollViewShouldBeRequiredToFailByNestedGestures() {
        let scrollView = TabPagerScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        scrollView.isSwipeEnabled = true

        // 1. Nested navigation/screen-edge pan recognizer at tab root -> pager goes first
        let navContainerView = UIView(frame: scrollView.bounds)
        let contentPopPan = UIPanGestureRecognizer()
        let edgePopPan = UIScreenEdgePanGestureRecognizer()
        navContainerView.addGestureRecognizer(contentPopPan)
        navContainerView.addGestureRecognizer(edgePopPan)
        scrollView.addSubview(navContainerView)

        XCTAssertTrue(
            scrollView.gestureRecognizer(
                scrollView.panGestureRecognizer,
                shouldBeRequiredToFailBy: contentPopPan
            )
        )
        XCTAssertTrue(
            scrollView.gestureRecognizer(
                scrollView.panGestureRecognizer,
                shouldBeRequiredToFailBy: edgePopPan
            )
        )

        // 2. Nested vertical UIScrollView -> never delayed/frozen by the horizontal pager
        let verticalScroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        verticalScroll.contentSize = CGSize(width: 390, height: 1800)
        navContainerView.addSubview(verticalScroll)
        XCTAssertFalse(
            scrollView.gestureRecognizer(
                scrollView.panGestureRecognizer,
                shouldBeRequiredToFailBy: verticalScroll.panGestureRecognizer
            )
        )

        // 3. Nested horizontal UIScrollView (e.g. filter chips) -> defers to child
        let horizontalScroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 48))
        horizontalScroll.contentSize = CGSize(width: 780, height: 48)
        navContainerView.addSubview(horizontalScroll)
        XCTAssertFalse(
            scrollView.gestureRecognizer(
                scrollView.panGestureRecognizer,
                shouldBeRequiredToFailBy: horizontalScroll.panGestureRecognizer
            )
        )

        // 4. Nested UISlider -> preserved (returns false)
        let slider = UISlider(frame: CGRect(x: 20, y: 200, width: 300, height: 32))
        let sliderPan = UIPanGestureRecognizer()
        slider.addGestureRecognizer(sliderPan)
        navContainerView.addSubview(slider)
        XCTAssertFalse(
            scrollView.gestureRecognizer(
                scrollView.panGestureRecognizer,
                shouldBeRequiredToFailBy: sliderPan
            )
        )

        // 5. Never requires itself to fail, and never blocks nested gestures when swipe is disabled
        XCTAssertFalse(
            scrollView.gestureRecognizer(
                scrollView.panGestureRecognizer,
                shouldBeRequiredToFailBy: scrollView.panGestureRecognizer
            )
        )
        scrollView.isSwipeEnabled = false
        XCTAssertFalse(
            scrollView.gestureRecognizer(
                scrollView.panGestureRecognizer,
                shouldBeRequiredToFailBy: contentPopPan
            )
        )
    }

    @MainActor
    func testTabPagerScrollViewDoesNotDelayContentTouches() {
        let scrollView = TabPagerScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

        XCTAssertFalse(scrollView.delaysContentTouches)
        XCTAssertTrue(scrollView.canCancelContentTouches)
    }

    @MainActor
    func testTabPagerScrollViewShouldRejectTouchExcludesSliderAndHorizontalScrollView() {
        let scrollView = TabPagerScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

        let button = UIButton(frame: CGRect(x: 16, y: 16, width: 120, height: 44))
        let buttonChild = UIView(frame: button.bounds)
        button.addSubview(buttonChild)
        scrollView.addSubview(button)

        let verticalScroll = UIScrollView(frame: CGRect(x: 0, y: 80, width: 390, height: 300))
        verticalScroll.contentSize = CGSize(width: 390, height: 1200)
        let verticalChild = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 100))
        verticalScroll.addSubview(verticalChild)
        scrollView.addSubview(verticalScroll)

        let horizontalScroll = UIScrollView(frame: CGRect(x: 0, y: 400, width: 390, height: 48))
        horizontalScroll.contentSize = CGSize(width: 780, height: 48)
        let horizontalChild = UIView(frame: CGRect(x: 0, y: 0, width: 120, height: 44))
        horizontalScroll.addSubview(horizontalChild)
        scrollView.addSubview(horizontalScroll)

        let slider = UISlider(frame: CGRect(x: 20, y: 480, width: 300, height: 32))
        let sliderChild = UIView(frame: CGRect(x: 0, y: 0, width: 24, height: 24))
        slider.addSubview(sliderChild)
        scrollView.addSubview(slider)

        XCTAssertFalse(scrollView.shouldRejectTouch(in: nil))
        XCTAssertFalse(scrollView.shouldRejectTouch(in: scrollView))
        XCTAssertFalse(scrollView.shouldRejectTouch(in: button))
        XCTAssertFalse(scrollView.shouldRejectTouch(in: buttonChild))
        XCTAssertFalse(scrollView.shouldRejectTouch(in: verticalScroll))
        XCTAssertFalse(scrollView.shouldRejectTouch(in: verticalChild))

        XCTAssertTrue(scrollView.shouldRejectTouch(in: horizontalScroll))
        XCTAssertTrue(scrollView.shouldRejectTouch(in: horizontalChild))
        XCTAssertTrue(scrollView.shouldRejectTouch(in: slider))
        XCTAssertTrue(scrollView.shouldRejectTouch(in: sliderChild))
    }

    @MainActor
    private func flushMainQueue() {
        let drained = expectation(description: "Drain main queue")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        wait(for: [drained], timeout: 1.0)
    }
}
