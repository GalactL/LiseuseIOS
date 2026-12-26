import Foundation
import UIKit
import XCTest
@testable import Liseuse

final class ReaderOrientationLockTests: XCTestCase {
    private var suiteName: String!
    private var userDefaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "com.galactl.liseuse.tests.orientationLock.\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        userDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        if let suiteName {
            userDefaults?.removePersistentDomain(forName: suiteName)
        }
        userDefaults = nil
        suiteName = nil
        try super.tearDownWithError()
    }

    func testOrientationLockModePropertiesAndCodable() throws {
        XCTAssertEqual(ReaderOrientationLockMode.allCases, [.auto, .portrait, .landscape])

        XCTAssertEqual(ReaderOrientationLockMode.auto.displayName, "Auto")
        XCTAssertEqual(ReaderOrientationLockMode.auto.systemImage, "arrow.triangle.2.circlepath")

        XCTAssertEqual(ReaderOrientationLockMode.portrait.displayName, "Portrait")
        XCTAssertEqual(ReaderOrientationLockMode.portrait.systemImage, "iphone")

        XCTAssertEqual(ReaderOrientationLockMode.landscape.displayName, "Paysage")
        XCTAssertEqual(ReaderOrientationLockMode.landscape.systemImage, "iphone.landscape")

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for mode in ReaderOrientationLockMode.allCases {
            XCTAssertEqual(mode.id, mode.rawValue)
            let data = try encoder.encode(mode)
            let decoded = try decoder.decode(ReaderOrientationLockMode.self, from: data)
            XCTAssertEqual(decoded, mode)
        }
    }

    func testOrientationLockStateSupportedMaskMatrix() {
        // Inactive reader always allows default device orientations regardless of preferred mode
        for mode in ReaderOrientationLockMode.allCases {
            let inactive = ReaderOrientationLockState(preferredMode: mode, isReaderActive: false)
            XCTAssertEqual(inactive.supportedMask(isPad: false), .allButUpsideDown)
            XCTAssertEqual(inactive.supportedMask(isPad: true), .all)
        }

        // Active reader respects preferred mode
        let activeAuto = ReaderOrientationLockState(preferredMode: .auto, isReaderActive: true)
        XCTAssertEqual(activeAuto.supportedMask(isPad: false), .allButUpsideDown)
        XCTAssertEqual(activeAuto.supportedMask(isPad: true), .all)

        let activePortrait = ReaderOrientationLockState(preferredMode: .portrait, isReaderActive: true)
        XCTAssertEqual(activePortrait.supportedMask(isPad: false), .portrait)
        XCTAssertEqual(activePortrait.supportedMask(isPad: true), .portrait)

        let activeLandscape = ReaderOrientationLockState(preferredMode: .landscape, isReaderActive: true)
        XCTAssertEqual(activeLandscape.supportedMask(isPad: false), .landscape)
        XCTAssertEqual(activeLandscape.supportedMask(isPad: true), .landscape)
    }

    @MainActor
    func testControllerReferenceCountingGeometryUpdatesAndRelease() {
        var appliedMasks: [UIInterfaceOrientationMask] = []
        let controller = ReaderOrientationLockController(
            userDefaults: userDefaults,
            isPadProvider: { false },
            geometryUpdateHandler: { mask in
                appliedMasks.append(mask)
            }
        )

        XCTAssertEqual(controller.mode, .auto)
        XCTAssertEqual(controller.activeReaderCount, 0)
        XCTAssertFalse(controller.isReaderActive)
        XCTAssertEqual(controller.supportedInterfaceOrientations, .allButUpsideDown)
        XCTAssertTrue(appliedMasks.isEmpty)

        // Changing mode while reader is inactive persists but does NOT trigger geometry updates
        controller.setMode(.portrait)
        XCTAssertEqual(controller.mode, .portrait)
        XCTAssertEqual(controller.supportedInterfaceOrientations, .allButUpsideDown)
        XCTAssertTrue(appliedMasks.isEmpty)

        // Entering reader applies locked portrait mask
        controller.enterReader()
        XCTAssertEqual(controller.activeReaderCount, 1)
        XCTAssertTrue(controller.isReaderActive)
        XCTAssertEqual(controller.supportedInterfaceOrientations, .portrait)
        XCTAssertEqual(appliedMasks, [.portrait])

        // Changing mode while reader is active triggers geometry update immediately
        controller.setMode(.landscape)
        XCTAssertEqual(controller.supportedInterfaceOrientations, .landscape)
        XCTAssertEqual(appliedMasks, [.portrait, .landscape])

        // Nested enterReader keeps count accurate; first exitReader does NOT release lock yet
        controller.enterReader()
        XCTAssertEqual(controller.activeReaderCount, 2)
        XCTAssertEqual(appliedMasks, [.portrait, .landscape, .landscape])

        controller.exitReader()
        XCTAssertEqual(controller.activeReaderCount, 1)
        XCTAssertTrue(controller.isReaderActive)
        XCTAssertEqual(controller.supportedInterfaceOrientations, .landscape)
        XCTAssertEqual(appliedMasks, [.portrait, .landscape, .landscape])

        // Final exitReader releases lock cleanly back to .allButUpsideDown
        controller.exitReader()
        XCTAssertEqual(controller.activeReaderCount, 0)
        XCTAssertFalse(controller.isReaderActive)
        XCTAssertEqual(controller.supportedInterfaceOrientations, .allButUpsideDown)
        XCTAssertEqual(appliedMasks, [.portrait, .landscape, .landscape, .allButUpsideDown])

        // Extra exitReader when count is already 0 is a safe no-op
        controller.exitReader()
        XCTAssertEqual(controller.activeReaderCount, 0)
        XCTAssertEqual(appliedMasks, [.portrait, .landscape, .landscape, .allButUpsideDown])
    }

    @MainActor
    func testPadReleaseMaskAndUserDefaultsPersistence() {
        var appliedMasks: [UIInterfaceOrientationMask] = []
        let controller = ReaderOrientationLockController(
            userDefaults: userDefaults,
            isPadProvider: { true },
            geometryUpdateHandler: { mask in
                appliedMasks.append(mask)
            }
        )

        controller.setMode(.portrait)
        controller.enterReader()
        controller.exitReader()

        XCTAssertEqual(appliedMasks, [.portrait, .all])
        XCTAssertEqual(
            userDefaults.string(forKey: ReaderOrientationLockController.orientationLockModeKey),
            ReaderOrientationLockMode.portrait.rawValue
        )

        // Fresh controller restores persisted mode without firing geometry update until reader opens
        var reloadedMasks: [UIInterfaceOrientationMask] = []
        let reloaded = ReaderOrientationLockController(
            userDefaults: userDefaults,
            isPadProvider: { true },
            geometryUpdateHandler: { mask in
                reloadedMasks.append(mask)
            }
        )
        XCTAssertEqual(reloaded.mode, .portrait)
        XCTAssertTrue(reloadedMasks.isEmpty)

        // Invalid stored value defaults safely to .auto
        userDefaults.set("invalid_orientation", forKey: ReaderOrientationLockController.orientationLockModeKey)
        let recovered = ReaderOrientationLockController(
            userDefaults: userDefaults,
            isPadProvider: { false },
            geometryUpdateHandler: { _ in }
        )
        XCTAssertEqual(recovered.mode, .auto)
    }
}
