import Foundation
import XCTest
@testable import Liseuse

final class EPUBPinchFontResizeTests: XCTestCase {
    private var suiteName: String!
    private var userDefaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "com.galactl.liseuse.tests.epub-pinch-\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        if let suiteName {
            userDefaults?.removePersistentDomain(forName: suiteName)
        }
        userDefaults = nil
        suiteName = nil
        try super.tearDownWithError()
    }

    func testDeadZoneSuppressesSmallPinchVariationsUntilThresholdCrossed() {
        XCTAssertNil(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: 1.0,
                hasExitedDeadZone: false
            )
        )
        XCTAssertNil(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: 1.05,
                hasExitedDeadZone: false
            )
        )
        XCTAssertNil(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: 1.079,
                hasExitedDeadZone: false
            )
        )
        XCTAssertNil(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: 0.95,
                hasExitedDeadZone: false
            )
        )
        XCTAssertNil(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: 0.921,
                hasExitedDeadZone: false
            )
        )
    }

    func testSmoothScalingPastDeadZoneAndHalfPointSnapping() throws {
        // Crossing dead zone boundary exits cleanly with zero sudden jump
        let atPositiveBoundary = try XCTUnwrap(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: 1.08,
                hasExitedDeadZone: false
            )
        )
        XCTAssertTrue(atPositiveBoundary.exitedDeadZone)
        XCTAssertEqual(atPositiveBoundary.fontSize, 18.0, accuracy: 0.001)

        // Effective delta = (1.18 - 1.0) - 0.08 = 0.10 -> 18.0 + 1.4 = 19.4 -> snapped to 19.5
        let scaledUp = try XCTUnwrap(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: 1.18,
                hasExitedDeadZone: true
            )
        )
        XCTAssertTrue(scaledUp.exitedDeadZone)
        XCTAssertEqual(scaledUp.fontSize, 19.5, accuracy: 0.001)

        // Effective delta = (0.80 - 1.0) + 0.08 = -0.12 -> 18.0 - 1.68 = 16.32 -> snapped to 16.5
        let scaledDown = try XCTUnwrap(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: 0.80,
                hasExitedDeadZone: false
            )
        )
        XCTAssertTrue(scaledDown.exitedDeadZone)
        XCTAssertEqual(scaledDown.fontSize, 16.5, accuracy: 0.001)

        // Once dead zone has been exited, returning inside [0.92, 1.08] continues responding cleanly
        let returnedNearNeutral = try XCTUnwrap(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: 1.03,
                hasExitedDeadZone: true
            )
        )
        XCTAssertTrue(returnedNearNeutral.exitedDeadZone)
        XCTAssertEqual(returnedNearNeutral.fontSize, 18.0, accuracy: 0.001)
    }

    func testClampingToTypographyBoundsAndInvalidInputs() throws {
        let clampedMax = try XCTUnwrap(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 26.0,
                pinchScale: 2.5,
                hasExitedDeadZone: true
            )
        )
        XCTAssertEqual(clampedMax.fontSize, EPUBTypographyLimits.maxFontSizePoints, accuracy: 0.001)

        let clampedMin = try XCTUnwrap(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 15.0,
                pinchScale: 0.2,
                hasExitedDeadZone: true
            )
        )
        XCTAssertEqual(clampedMin.fontSize, EPUBTypographyLimits.minFontSizePoints, accuracy: 0.001)

        XCTAssertNil(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: 0.0,
                hasExitedDeadZone: true
            )
        )
        XCTAssertNil(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: -0.5,
                hasExitedDeadZone: true
            )
        )
        XCTAssertNil(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: .nan,
                pinchScale: 1.5,
                hasExitedDeadZone: true
            )
        )
        XCTAssertNil(
            EPUBPinchFontResizePolicy.resolvedFontSize(
                startingAt: 18.0,
                pinchScale: .infinity,
                hasExitedDeadZone: true
            )
        )
    }

    func testUserDefaultsPreferenceDefaultsToTrueAndPersistsToggles() {
        XCTAssertTrue(EPUBPinchFontResizePolicy.isEnabled(in: userDefaults))

        EPUBPinchFontResizePolicy.setEnabled(false, in: userDefaults)
        XCTAssertFalse(EPUBPinchFontResizePolicy.isEnabled(in: userDefaults))

        EPUBPinchFontResizePolicy.setEnabled(true, in: userDefaults)
        XCTAssertTrue(EPUBPinchFontResizePolicy.isEnabled(in: userDefaults))
    }
}
