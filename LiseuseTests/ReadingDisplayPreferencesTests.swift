import Foundation
import XCTest
@testable import Liseuse

final class ReadingDisplayPreferencesTests: XCTestCase {
    private var suiteName: String!
    private var userDefaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "com.galactl.liseuse.tests.readingDisplayPreferences.\(UUID().uuidString)"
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

    @MainActor
    func testDefaultsAndFullFooterCycleIncludingHideAndReshow() {
        let store = ReadingDisplayPreferencesStore(userDefaults: userDefaults)
        let estimate = ReadingETAEstimate(
            chapterRemainingSeconds: 720,
            bookRemainingSeconds: 5100,
            effectiveWordsPerMinute: 220,
            effectiveSecondsPerPage: nil
        )

        XCTAssertTrue(store.isRemainingTimeEnabled)
        XCTAssertEqual(store.footerDisplayMode, .chapterTimeRemaining)
        XCTAssertEqual(
            store.footerText(estimate: estimate, progressText: "Ch. 3 · 34 %"),
            "~12 min dans le chapitre"
        )
        XCTAssertEqual(store.hudRemainingTimeText(estimate: estimate), "~12 min")

        // Cycle 1: chapter -> book
        store.cycleFooterDisplayMode()
        XCTAssertEqual(store.footerDisplayMode, .bookTimeRemaining)
        XCTAssertEqual(
            store.footerText(estimate: estimate, progressText: "Ch. 3 · 34 %"),
            "~1 h 25 dans le livre"
        )

        // Cycle 2: book -> progress
        store.cycleFooterDisplayMode()
        XCTAssertEqual(store.footerDisplayMode, .progress)
        XCTAssertEqual(
            store.footerText(estimate: estimate, progressText: "Ch. 3 · 34 %"),
            "Ch. 3 · 34 %"
        )

        // Cycle 3: progress -> hidden
        store.cycleFooterDisplayMode()
        XCTAssertEqual(store.footerDisplayMode, .hidden)
        XCTAssertNil(store.footerText(estimate: estimate, progressText: "Ch. 3 · 34 %"))

        // Cycle 4: hidden -> chapterTimeRemaining (re-shows on screen)
        store.cycleFooterDisplayMode()
        XCTAssertEqual(store.footerDisplayMode, .chapterTimeRemaining)
        XCTAssertEqual(
            store.footerText(estimate: estimate, progressText: "Ch. 3 · 34 %"),
            "~12 min dans le chapitre"
        )
    }

    @MainActor
    func testHideFooterFromScreenAndEstimateFallbacks() {
        let store = ReadingDisplayPreferencesStore(userDefaults: userDefaults)

        // PDF without chapter estimate falls back to book remaining in chapterTimeRemaining mode
        let bookOnlyEstimate = ReadingETAEstimate(
            chapterRemainingSeconds: nil,
            bookRemainingSeconds: 1800,
            effectiveWordsPerMinute: nil,
            effectiveSecondsPerPage: 90
        )
        XCTAssertEqual(
            store.footerText(estimate: bookOnlyEstimate, progressText: "p. 10 / 30 · 31 %"),
            "~30 min dans le livre"
        )
        XCTAssertEqual(store.hudRemainingTimeText(estimate: bookOnlyEstimate), "~30 min")

        // Nil estimate falls back to progressText
        XCTAssertEqual(
            store.footerText(estimate: nil, progressText: "p. 10 / 30 · 31 %"),
            "p. 10 / 30 · 31 %"
        )
        XCTAssertNil(store.hudRemainingTimeText(estimate: nil))

        // Direct on-screen hide
        store.hideFooterFromScreen()
        XCTAssertEqual(store.footerDisplayMode, .hidden)
        XCTAssertNil(store.footerText(estimate: bookOnlyEstimate, progressText: "p. 10 / 30 · 31 %"))
    }

    @MainActor
    func testDisablingInSettingsSuppressesFooterHUDAndCycling() {
        let store = ReadingDisplayPreferencesStore(userDefaults: userDefaults)
        let estimate = ReadingETAEstimate(
            chapterRemainingSeconds: 600,
            bookRemainingSeconds: 3600,
            effectiveWordsPerMinute: 220,
            effectiveSecondsPerPage: nil
        )

        store.footerDisplayMode = .bookTimeRemaining
        store.isRemainingTimeEnabled = false

        XCTAssertNil(store.footerText(estimate: estimate, progressText: "Ch. 2 · 20 %"))
        XCTAssertNil(store.hudRemainingTimeText(estimate: estimate))

        // Cycling while disabled must be a no-op
        store.cycleFooterDisplayMode()
        XCTAssertEqual(store.footerDisplayMode, .bookTimeRemaining)
    }

    @MainActor
    func testPersistenceAcrossInstancesAndInvalidStoredModeFallback() {
        let first = ReadingDisplayPreferencesStore(userDefaults: userDefaults)
        first.isRemainingTimeEnabled = false
        first.footerDisplayMode = .progress

        XCTAssertEqual(
            userDefaults.object(forKey: ReadingDisplayPreferencesStore.isRemainingTimeEnabledKey) as? Bool,
            false
        )
        XCTAssertEqual(
            userDefaults.string(forKey: ReadingDisplayPreferencesStore.footerDisplayModeKey),
            ReaderFooterDisplayMode.progress.rawValue
        )

        let reloaded = ReadingDisplayPreferencesStore(userDefaults: userDefaults)
        XCTAssertFalse(reloaded.isRemainingTimeEnabled)
        XCTAssertEqual(reloaded.footerDisplayMode, .progress)

        // Corrupt raw value falls back cleanly to default mode
        userDefaults.set("unknown_mode", forKey: ReadingDisplayPreferencesStore.footerDisplayModeKey)
        let recovered = ReadingDisplayPreferencesStore(userDefaults: userDefaults)
        XCTAssertEqual(recovered.footerDisplayMode, .chapterTimeRemaining)
    }

    @MainActor
    func testDiscreteFooterBarHiddenModeRendersNoInteractiveButton() {
        let store = ReadingDisplayPreferencesStore(userDefaults: userDefaults)
        let estimate = ReadingETAEstimate(
            chapterRemainingSeconds: 480,
            bookRemainingSeconds: 2400,
            effectiveWordsPerMinute: 220,
            effectiveSecondsPerPage: nil
        )

        let visibleText = store.footerText(estimate: estimate, progressText: "Ch. 1 · 15 %")
        XCTAssertNotNil(visibleText)
        XCTAssertTrue(
            ReaderDiscreteFooterBar.shouldRenderInteractiveButton(
                isHUDVisible: false,
                isRemainingTimeEnabled: store.isRemainingTimeEnabled,
                footerText: visibleText
            )
        )

        // HUD visible suppresses the footer button
        XCTAssertFalse(
            ReaderDiscreteFooterBar.shouldRenderInteractiveButton(
                isHUDVisible: true,
                isRemainingTimeEnabled: store.isRemainingTimeEnabled,
                footerText: visibleText
            )
        )

        // Disabled setting suppresses the footer button
        XCTAssertFalse(
            ReaderDiscreteFooterBar.shouldRenderInteractiveButton(
                isHUDVisible: false,
                isRemainingTimeEnabled: false,
                footerText: visibleText
            )
        )

        // Hidden footer mode yields nil footerText and renders NO interactive button (zero hit trap)
        store.hideFooterFromScreen()
        XCTAssertEqual(store.footerDisplayMode, .hidden)
        let hiddenText = store.footerText(estimate: estimate, progressText: "Ch. 1 · 15 %")
        XCTAssertNil(hiddenText)
        XCTAssertFalse(
            ReaderDiscreteFooterBar.shouldRenderInteractiveButton(
                isHUDVisible: false,
                isRemainingTimeEnabled: store.isRemainingTimeEnabled,
                footerText: hiddenText
            )
        )

        // Blank/whitespace-only text also renders no interactive button
        XCTAssertFalse(
            ReaderDiscreteFooterBar.shouldRenderInteractiveButton(
                isHUDVisible: false,
                isRemainingTimeEnabled: true,
                footerText: "   "
            )
        )

        // Re-enabling from settings/AA restores the interactive footer button
        store.footerDisplayMode = .progress
        let restoredText = store.footerText(estimate: estimate, progressText: "Ch. 1 · 15 %")
        XCTAssertEqual(restoredText, "Ch. 1 · 15 %")
        XCTAssertTrue(
            ReaderDiscreteFooterBar.shouldRenderInteractiveButton(
                isHUDVisible: false,
                isRemainingTimeEnabled: store.isRemainingTimeEnabled,
                footerText: restoredText
            )
        )
    }

    @MainActor
    func testDoubleTapHintOneTimePersistenceAndGuards() {
        let store = ReadingDisplayPreferencesStore(userDefaults: userDefaults)

        XCTAssertFalse(store.hasSeenDoubleTapHint)
        XCTAssertNil(userDefaults.object(forKey: ReadingDisplayPreferencesStore.hasSeenDoubleTapHintKey))

        // Eligible only on normal first open with HUD hidden
        XCTAssertTrue(store.shouldShowDoubleTapHint(isScreenshotMode: false, isHUDVisible: false))
        XCTAssertFalse(store.shouldShowDoubleTapHint(isScreenshotMode: true, isHUDVisible: false))
        XCTAssertFalse(store.shouldShowDoubleTapHint(isScreenshotMode: false, isHUDVisible: true))
        XCTAssertFalse(store.shouldShowDoubleTapHint(isScreenshotMode: true, isHUDVisible: true))

        // Marking seen persists to UserDefaults and permanently suppresses future hints
        store.markDoubleTapHintSeen()
        XCTAssertTrue(store.hasSeenDoubleTapHint)
        XCTAssertEqual(
            userDefaults.object(forKey: ReadingDisplayPreferencesStore.hasSeenDoubleTapHintKey) as? Bool,
            true
        )
        XCTAssertFalse(store.shouldShowDoubleTapHint(isScreenshotMode: false, isHUDVisible: false))

        // Reloaded instance remembers the hint was already seen
        let reloaded = ReadingDisplayPreferencesStore(userDefaults: userDefaults)
        XCTAssertTrue(reloaded.hasSeenDoubleTapHint)
        XCTAssertFalse(reloaded.shouldShowDoubleTapHint(isScreenshotMode: false, isHUDVisible: false))
    }
}
