import CoreGraphics
import Foundation
import PDFKit
import UIKit
import XCTest
@testable import Liseuse

final class PDFReaderCoreTests: XCTestCase {
    private var tempRootDirectory: URL!
    private var vaultDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-pdf-reader-core-tests-\(UUID().uuidString)", isDirectory: true)
        vaultDirectory = tempRootDirectory.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRootDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let vaultDirectory {
            EncryptedVault.purgeEphemeralFiles(in: vaultDirectory)
        }
        if let tempRootDirectory,
           FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        tempRootDirectory = nil
        vaultDirectory = nil
        try super.tearDownWithError()
    }

    @MainActor
    private func makeStore(
        keyStore: InMemoryVaultKeyStore = InMemoryVaultKeyStore(),
        inMemoryThresholdBytes: Int = EncryptedVault.defaultInMemoryThresholdBytes
    ) -> LibraryStore {
        let vaultDir = vaultDirectory!
        return LibraryStore(
            vaultFactory: {
                try EncryptedVault(
                    rootDirectory: vaultDir,
                    keyStore: keyStore,
                    inMemoryThresholdBytes: inMemoryThresholdBytes
                )
            },
            vaultResetter: {
                try EncryptedVault.resetVault(at: vaultDir, keyStore: keyStore)
            }
        )
    }

    // MARK: - 1. Transition Display Names & Touch Zones

    func testPageTransitionStyleFrenchDisplayNames() {
        XCTAssertEqual(PageTransitionStyle.slide.displayName, "Glissement")
        XCTAssertEqual(PageTransitionStyle.curl.displayName, "Page tournée")
    }

    func testTouchZonesResolveLeftCenterRightAndInvalidWidths() {
        let width: CGFloat = 400

        // Left 25% -> previous page
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 0, containerWidth: width), .previousPage)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 40, containerWidth: width), .previousPage)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 99.6, containerWidth: width), .previousPage)

        // Center 50% (25%...75% inclusive) -> toggle HUD
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 100, containerWidth: width), .toggleHUD)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 200, containerWidth: width), .toggleHUD)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 300, containerWidth: width), .toggleHUD)

        // Right 25% -> next page
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 300.4, containerWidth: width), .nextPage)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 360, containerWidth: width), .nextPage)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 400, containerWidth: width), .nextPage)

        // Non-positive or non-finite values safely toggle HUD
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 50, containerWidth: 0), .toggleHUD)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 50, containerWidth: -200), .toggleHUD)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 50, containerWidth: .nan), .toggleHUD)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: 50, containerWidth: .infinity), .toggleHUD)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: .nan, containerWidth: width), .toggleHUD)
        XCTAssertEqual(PDFTouchZone.resolve(tapX: .infinity, containerWidth: width), .toggleHUD)
    }

    func testSingleAndDoubleTapActionResolution() {
        let width: CGFloat = 400

        // Unzoomed single-tap: left/right turn pages, center toggles HUD
        XCTAssertEqual(
            PDFTouchZone.resolveSingleTapAction(tapX: 40, containerWidth: width, isZoomed: false),
            .previousPage
        )
        XCTAssertEqual(
            PDFTouchZone.resolveSingleTapAction(tapX: 100, containerWidth: width, isZoomed: false),
            .toggleHUD
        )
        XCTAssertEqual(
            PDFTouchZone.resolveSingleTapAction(tapX: 200, containerWidth: width, isZoomed: false),
            .toggleHUD
        )
        XCTAssertEqual(
            PDFTouchZone.resolveSingleTapAction(tapX: 300, containerWidth: width, isZoomed: false),
            .toggleHUD
        )
        XCTAssertEqual(
            PDFTouchZone.resolveSingleTapAction(tapX: 360, containerWidth: width, isZoomed: false),
            .nextPage
        )
        XCTAssertEqual(
            PDFTouchZone.resolveSingleTapAction(tapX: 50, containerWidth: 0, isZoomed: false),
            .toggleHUD
        )

        // Zoomed single-tap: edges are no-ops, center still toggles HUD
        XCTAssertEqual(
            PDFTouchZone.resolveSingleTapAction(tapX: 20, containerWidth: width, isZoomed: true),
            .none
        )
        XCTAssertEqual(
            PDFTouchZone.resolveSingleTapAction(tapX: 200, containerWidth: width, isZoomed: true),
            .toggleHUD
        )
        XCTAssertEqual(
            PDFTouchZone.resolveSingleTapAction(tapX: 380, containerWidth: width, isZoomed: true),
            .none
        )

        // Double-tap always toggles HUD
        XCTAssertEqual(PDFTouchZone.resolveDoubleTapAction(), .toggleHUD)
    }

    // MARK: - 2. Spread Mode

    func testSpreadModeDependsOnDeviceOrientationAndPreference() {
        // iPhone always singlePage
        XCTAssertEqual(
            PDFSpreadMode.effectiveMode(prefersTwoUpInLandscape: true, isPad: false, isLandscape: false),
            .singlePage
        )
        XCTAssertEqual(
            PDFSpreadMode.effectiveMode(prefersTwoUpInLandscape: true, isPad: false, isLandscape: true),
            .singlePage
        )
        XCTAssertEqual(
            PDFSpreadMode.effectiveMode(prefersTwoUpInLandscape: false, isPad: false, isLandscape: true),
            .singlePage
        )

        // iPad portrait always singlePage
        XCTAssertEqual(
            PDFSpreadMode.effectiveMode(prefersTwoUpInLandscape: true, isPad: true, isLandscape: false),
            .singlePage
        )
        XCTAssertEqual(
            PDFSpreadMode.effectiveMode(prefersTwoUpInLandscape: false, isPad: true, isLandscape: false),
            .singlePage
        )

        // iPad landscape honors preference
        XCTAssertEqual(
            PDFSpreadMode.effectiveMode(prefersTwoUpInLandscape: true, isPad: true, isLandscape: true),
            .twoUp
        )
        XCTAssertEqual(
            PDFSpreadMode.effectiveMode(prefersTwoUpInLandscape: false, isPad: true, isLandscape: true),
            .singlePage
        )
    }

    // MARK: - 3. Brightness Gesture

    func testBrightnessGestureLeftEdgeDirectionClampingAndGuards() {
        XCTAssertEqual(PDFBrightnessGesture.leftEdgeWidth, 36)
        XCTAssertTrue(PDFBrightnessGesture.isWithinLeftEdge(startX: 0))
        XCTAssertTrue(PDFBrightnessGesture.isWithinLeftEdge(startX: 18))
        XCTAssertTrue(PDFBrightnessGesture.isWithinLeftEdge(startX: 36))
        XCTAssertFalse(PDFBrightnessGesture.isWithinLeftEdge(startX: -0.1))
        XCTAssertFalse(PDFBrightnessGesture.isWithinLeftEdge(startX: 36.1))
        XCTAssertFalse(PDFBrightnessGesture.isWithinLeftEdge(startX: 120))
        XCTAssertFalse(PDFBrightnessGesture.isWithinLeftEdge(startX: .nan))

        // Dragging UP (negative verticalDelta) increases brightness
        XCTAssertEqual(
            PDFBrightnessGesture.updatedBrightness(startingAt: 0.5, verticalDelta: -100, trackHeight: 400),
            0.75,
            accuracy: 0.0001
        )

        // Dragging DOWN (positive verticalDelta) decreases brightness
        XCTAssertEqual(
            PDFBrightnessGesture.updatedBrightness(startingAt: 0.5, verticalDelta: 100, trackHeight: 400),
            0.25,
            accuracy: 0.0001
        )

        // Strictly clamped to 0.0...1.0
        XCTAssertEqual(
            PDFBrightnessGesture.updatedBrightness(startingAt: 0.9, verticalDelta: -200, trackHeight: 400),
            1.0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PDFBrightnessGesture.updatedBrightness(startingAt: 0.1, verticalDelta: 200, trackHeight: 400),
            0.0,
            accuracy: 0.0001
        )

        // Invalid track height or non-finite inputs safely return clamped initial value
        XCTAssertEqual(
            PDFBrightnessGesture.updatedBrightness(startingAt: 0.4, verticalDelta: -100, trackHeight: 0),
            0.4,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PDFBrightnessGesture.updatedBrightness(startingAt: 0.4, verticalDelta: -100, trackHeight: -50),
            0.4,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PDFBrightnessGesture.updatedBrightness(startingAt: 0.4, verticalDelta: .nan, trackHeight: 400),
            0.4,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            PDFBrightnessGesture.updatedBrightness(startingAt: 1.5, verticalDelta: 0, trackHeight: 0),
            1.0,
            accuracy: 0.0001
        )
    }

    // MARK: - 4. Reading Metrics & Status Transitions

    func testReadingMetricsAndAutomaticStatusTransitions() {
        let firstPage = PDFReadingMetrics(currentPageIndex: 0, pageCount: 10)
        XCTAssertEqual(firstPage.currentPageIndex, 0)
        XCTAssertEqual(firstPage.displayPageNumber, 1)
        XCTAssertEqual(firstPage.progressFraction, 0.0, accuracy: 0.0001)
        XCTAssertEqual(firstPage.progressPercentage, 0)
        XCTAssertEqual(firstPage.remainingPages, 9)
        XCTAssertEqual(firstPage.pageIndicatorText, "Page 1 / 10")
        XCTAssertEqual(firstPage.remainingPagesText, "9 pages restantes")
        XCTAssertEqual(firstPage.percentageText, "0 %")
        XCTAssertEqual(
            PDFReadingMetrics.automaticStatus(currentPageIndex: 0, pageCount: 10, hasBeenOpened: false),
            .toRead
        )
        XCTAssertEqual(
            PDFReadingMetrics.automaticStatus(currentPageIndex: 0, pageCount: 10, hasBeenOpened: true),
            .reading
        )

        let middlePage = PDFReadingMetrics(currentPageIndex: 4, pageCount: 10)
        XCTAssertEqual(middlePage.displayPageNumber, 5)
        XCTAssertEqual(middlePage.progressFraction, 4.0 / 9.0, accuracy: 0.0001)
        XCTAssertEqual(middlePage.progressPercentage, 44)
        XCTAssertEqual(middlePage.remainingPages, 5)
        XCTAssertEqual(middlePage.pageIndicatorText, "Page 5 / 10")
        XCTAssertEqual(middlePage.remainingPagesText, "5 pages restantes")
        XCTAssertEqual(middlePage.percentageText, "44 %")
        XCTAssertEqual(
            PDFReadingMetrics.automaticStatus(currentPageIndex: 4, pageCount: 10, hasBeenOpened: false),
            .reading
        )

        let penultimatePage = PDFReadingMetrics(currentPageIndex: 8, pageCount: 10)
        XCTAssertEqual(penultimatePage.remainingPages, 1)
        XCTAssertEqual(penultimatePage.remainingPagesText, "1 page restante")

        let lastPage = PDFReadingMetrics(currentPageIndex: 9, pageCount: 10)
        XCTAssertEqual(lastPage.displayPageNumber, 10)
        XCTAssertEqual(lastPage.progressFraction, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lastPage.progressPercentage, 100)
        XCTAssertEqual(lastPage.remainingPages, 0)
        XCTAssertEqual(lastPage.pageIndicatorText, "Page 10 / 10")
        XCTAssertEqual(lastPage.remainingPagesText, "Dernière page")
        XCTAssertEqual(lastPage.percentageText, "100 %")
        XCTAssertEqual(
            PDFReadingMetrics.automaticStatus(currentPageIndex: 9, pageCount: 10, hasBeenOpened: true),
            .finished
        )

        // Single-page PDF becomes finished as soon as it is opened
        let singlePage = PDFReadingMetrics(currentPageIndex: 0, pageCount: 1)
        XCTAssertEqual(singlePage.displayPageNumber, 1)
        XCTAssertEqual(singlePage.progressFraction, 1.0, accuracy: 0.0001)
        XCTAssertEqual(singlePage.progressPercentage, 100)
        XCTAssertEqual(singlePage.remainingPages, 0)
        XCTAssertEqual(singlePage.remainingPagesText, "Dernière page")
        XCTAssertEqual(
            PDFReadingMetrics.automaticStatus(currentPageIndex: 0, pageCount: 1, hasBeenOpened: false),
            .toRead
        )
        XCTAssertEqual(
            PDFReadingMetrics.automaticStatus(currentPageIndex: 0, pageCount: 1, hasBeenOpened: true),
            .finished
        )

        // Zero-page edge case
        let emptyMetrics = PDFReadingMetrics(currentPageIndex: 3, pageCount: 0)
        XCTAssertEqual(emptyMetrics.displayPageNumber, 0)
        XCTAssertEqual(emptyMetrics.progressPercentage, 0)
        XCTAssertEqual(emptyMetrics.remainingPages, 0)
        XCTAssertEqual(
            PDFReadingMetrics.automaticStatus(currentPageIndex: 0, pageCount: 0, hasBeenOpened: true),
            .toRead
        )
    }

    // MARK: - 5. Exact Resume & Persistence with Real EncryptedVault + LibraryStore

    @MainActor
    func testPDFReaderStateExactResumeAndStatusPersistenceAcrossReload() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let pdfData = PDFTestFixture.makeValidPDF(
            pageCount: 4,
            title: "Roman de Reprise",
            author: "Clara Auteure"
        )
        let importedBook = try XCTUnwrap(store.importData(pdfData, fileExtension: "pdf"))
        XCTAssertEqual(importedBook.status, .toRead)

        let fixedDate = Date(timeIntervalSince1970: 1_740_000_000)
        let readerState = PDFReaderState(book: importedBook, store: store, nowProvider: { fixedDate })
        readerState.open()

        XCTAssertNil(readerState.errorMessage)
        XCTAssertNotNil(readerState.document)
        XCTAssertEqual(readerState.pageCount, 4)
        XCTAssertEqual(readerState.currentPageIndex, 0)
        // Opening without advancing page preserves .toRead status
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.status, .toRead)

        // Navigate to page 2 of 4 -> transitions to .reading; customize theme, crop, and reader preferences
        readerState.goToPage(2)
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.status, .reading)

        readerState.setTheme(.nuit)
        XCTAssertEqual(store.readerPreferences.theme, .nuit)

        readerState.toggleAutoCropMargins()
        readerState.setTransitionStyle(.curl)
        readerState.setPrefersTwoUpInLandscape(false)
        readerState.closeSession()

        XCTAssertNil(readerState.session)

        // Reload fresh LibraryStore backed by the exact same encrypted vault
        let reloadedStore = makeStore(keyStore: keyStore)
        XCTAssertEqual(reloadedStore.readerPreferences.theme, .nuit)
        XCTAssertEqual(reloadedStore.readerPreferences.pageTransition, .curl)
        XCTAssertFalse(reloadedStore.readerPreferences.twoPageSpreadOnPadLandscape)

        let reloadedBook = try XCTUnwrap(reloadedStore.books.first { $0.id == importedBook.id })
        XCTAssertEqual(reloadedBook.currentPageIndex, 2)
        XCTAssertEqual(reloadedBook.preferredTheme, .nuit)
        XCTAssertTrue(reloadedBook.autoCropMargins)
        XCTAssertEqual(reloadedBook.status, .reading)
        XCTAssertEqual(reloadedBook.lastOpenedAt, fixedDate)

        // Open new PDFReaderState from reloaded book and verify exact restoration
        let resumedState = PDFReaderState(book: reloadedBook, store: reloadedStore)
        XCTAssertEqual(resumedState.currentPageIndex, 2)
        XCTAssertEqual(resumedState.theme, .nuit)
        XCTAssertTrue(resumedState.autoCropMargins)
        XCTAssertEqual(resumedState.transitionStyle, .curl)
        XCTAssertFalse(resumedState.prefersTwoUpInLandscape)

        resumedState.open()
        XCTAssertEqual(resumedState.currentPageIndex, 2)

        // Navigate to last page -> status transitions to .finished
        resumedState.nextPage()
        XCTAssertEqual(resumedState.currentPageIndex, 3)
        XCTAssertEqual(resumedState.metrics.progressPercentage, 100)
        XCTAssertEqual(reloadedStore.books.first { $0.id == importedBook.id }?.status, .finished)

        resumedState.closeSession()
    }

    @MainActor
    func testPDFReaderPreservesPausedStatusUntilPositionAdvances() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 5, title: "Livre en pause")
        let importedBook = try XCTUnwrap(store.importData(pdfData, fileExtension: "pdf"))

        store.setStatus(.paused, for: importedBook.id)
        let pausedBook = try XCTUnwrap(store.books.first { $0.id == importedBook.id })
        XCTAssertEqual(pausedBook.status, .paused)

        // Opening, changing display settings, and closing without turning pages keeps .paused
        let state = PDFReaderState(book: pausedBook, store: store)
        state.open()
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.status, .paused)

        state.setTheme(.sepia)
        state.toggleAutoCropMargins()
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.status, .paused)

        state.closeSession()
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.status, .paused)

        // Re-open and scrub with live preview (persist: false) then commit (persist: true)
        let reopenedBook = try XCTUnwrap(store.books.first { $0.id == importedBook.id })
        let secondState = PDFReaderState(book: reopenedBook, store: store)
        secondState.open()
        secondState.goToPage(2, persist: false)
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.status, .paused)

        secondState.goToPage(2, persist: true)
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.currentPageIndex, 2)
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.status, .reading)

        secondState.closeSession()
    }

    // MARK: - 6. Security Lifecycle: closeSession() & Background Ephemeral Purge Recovery

    @MainActor
    func testCloseSessionClosesSessionAndRemovesEphemeralTmpFile() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore, inMemoryThresholdBytes: 1)
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 3, title: "PDF Éphémère")
        let book = try XCTUnwrap(store.importData(pdfData, fileExtension: "pdf"))

        let state = PDFReaderState(book: book, store: store)
        state.open()

        let session = try XCTUnwrap(state.session)
        XCTAssertEqual(session.storageMode, .ephemeralFile)
        XCTAssertFalse(session.isClosed)

        let tmpDirectory = vaultDirectory.appendingPathComponent("tmp", isDirectory: true)
        let filesWhileOpen = try FileManager.default.contentsOfDirectory(
            at: tmpDirectory,
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(filesWhileOpen.count, 1)

        state.closeSession()

        XCTAssertTrue(session.isClosed)
        XCTAssertNil(state.session)
        XCTAssertNil(state.document)

        let filesAfterClose = try FileManager.default.contentsOfDirectory(
            at: tmpDirectory,
            includingPropertiesForKeys: nil
        )
        XCTAssertTrue(filesAfterClose.isEmpty)
    }

    @MainActor
    func testBackgroundPurgeRecoveryTransparentlyReopensAndPreservesPosition() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore, inMemoryThresholdBytes: 1)
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 4, title: "Grand PDF Sécurisé")
        let book = try XCTUnwrap(store.importData(pdfData, fileExtension: "pdf"))

        let state = PDFReaderState(book: book, store: store)
        state.open()
        state.goToPage(2)
        state.setTheme(.sepia)
        state.toggleAutoCropMargins()

        let initialSession = try XCTUnwrap(state.session)
        XCTAssertEqual(initialSession.storageMode, .ephemeralFile)
        XCTAssertFalse(initialSession.isClosed)

        let tmpDirectory = vaultDirectory.appendingPathComponent("tmp", isDirectory: true)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).count,
            1
        )

        // Simulate scenePhase == .background purging ephemeral plaintext files
        EncryptedVault.purgeEphemeralFiles(in: vaultDirectory)

        XCTAssertTrue(initialSession.isClosed)
        XCTAssertNil(state.document)
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )

        // Simulate scenePhase == .active -> transparently reopens preserving reading state
        state.handleScenePhaseActive()

        let reopenedSession = try XCTUnwrap(state.session)
        XCTAssertFalse(reopenedSession === initialSession)
        XCTAssertFalse(reopenedSession.isClosed)
        XCTAssertEqual(reopenedSession.storageMode, .ephemeralFile)
        XCTAssertEqual(state.document?.pageCount, 4)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertEqual(state.theme, .sepia)
        XCTAssertTrue(state.autoCropMargins)
        XCTAssertNil(state.errorMessage)

        state.closeSession()
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )

        // Once explicitly closed by the user, returning to .active must never re-decrypt
        state.handleScenePhaseActive()
        XCTAssertNil(state.session)
        XCTAssertNil(state.document)
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )
    }

    // MARK: - 7. Double-Tap HUD, Zoomed Tap Behavior, Deletion Safety & Metadata Sync

    @MainActor
    func testZoomedTapBehaviorBlocksPageTurnsButStillTogglesHUD() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 5, title: "Test Zoom"), fileExtension: "pdf")
        )

        let state = PDFReaderState(book: book, store: store)
        state.open()
        state.goToPage(2)
        XCTAssertFalse(state.isHUDVisible)

        // Single-tap center toggles HUD immediately when unzoomed
        let hintSuiteName = "com.galactl.liseuse.tests.pdf-double-tap-hint.\(UUID().uuidString)"
        let hintDefaults = try XCTUnwrap(UserDefaults(suiteName: hintSuiteName))
        defer { hintDefaults.removePersistentDomain(forName: hintSuiteName) }
        let displayPrefs = ReadingDisplayPreferencesStore(userDefaults: hintDefaults)
        XCTAssertTrue(displayPrefs.shouldShowDoubleTapHint(isScreenshotMode: false, isHUDVisible: state.isHUDVisible))

        state.handleTap(at: 200, containerWidth: 400)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertTrue(state.isHUDVisible)
        XCTAssertFalse(displayPrefs.shouldShowDoubleTapHint(isScreenshotMode: false, isHUDVisible: state.isHUDVisible))

        state.handleTap(at: 200, containerWidth: 400)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        // Double-tap also toggles HUD when unzoomed
        state.handleDoubleTap()
        XCTAssertTrue(state.isHUDVisible)
        state.handleDoubleTap()
        XCTAssertFalse(state.isHUDVisible)

        // While zoomed, left/right edge single-taps are no-ops, but center single-tap still toggles HUD
        state.isZoomed = true
        state.handleTap(at: 20, containerWidth: 400)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        state.handleTap(at: 380, containerWidth: 400)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        state.handleTap(at: 200, containerWidth: 400)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertTrue(state.isHUDVisible)

        state.handleTap(at: 200, containerWidth: 400)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        // Double-tap still toggles HUD while zoomed
        state.handleDoubleTap()
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertTrue(state.isHUDVisible)

        state.handleDoubleTap()
        XCTAssertFalse(state.isHUDVisible)

        // Once unzoomed, left/right single-taps turn pages and auto-hide HUD if visible
        state.isZoomed = false
        state.handleDoubleTap()
        XCTAssertTrue(state.isHUDVisible)

        state.handleTap(at: 380, containerWidth: 400)
        XCTAssertEqual(state.currentPageIndex, 3)
        XCTAssertFalse(state.isHUDVisible)

        state.handleTap(at: 20, containerWidth: 400)
        XCTAssertEqual(state.currentPageIndex, 2)

        // Two-up spread step = 2
        state.handleTap(at: 380, containerWidth: 400, step: 2)
        XCTAssertEqual(state.currentPageIndex, 4)

        state.handleTap(at: 20, containerWidth: 400, step: 2)
        XCTAssertEqual(state.currentPageIndex, 2)

        state.closeSession()
    }

    @MainActor
    func testDidDeleteCurrentBookSkipsPersistenceOnCloseSession() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 3, title: "Livre à supprimer")
        let book = try XCTUnwrap(store.importData(pdfData, fileExtension: "pdf"))

        var persistCallCount = 0
        let spyState = PDFReaderState(
            bookID: book.id,
            bookTitle: book.title,
            bookAuthor: book.author,
            pageCount: book.pageCount,
            openSession: { bookID in
                try store.openPDFSession(for: bookID)
            },
            persistBookState: { _, _, _, _, _, _ in
                persistCallCount += 1
            },
            persistPreferences: { _, _, _ in }
        )

        spyState.open()
        XCTAssertEqual(persistCallCount, 1)

        spyState.didDeleteCurrentBook = true
        spyState.persistReadingState()
        spyState.closeSession()
        XCTAssertEqual(persistCallCount, 1)
        XCTAssertNil(spyState.session)

        // Verify with live LibraryStore that deleting an open book and closing triggers no store error
        let liveState = PDFReaderState(book: book, store: store)
        liveState.open()
        store.deleteBook(id: book.id)
        XCTAssertNil(store.errorMessage)

        liveState.didDeleteCurrentBook = true
        liveState.closeSession()
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(store.books.isEmpty)
    }

    @MainActor
    func testSyncMetadataAndZoomResetBehavior() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 3, title: "Titre Initial", author: "Auteur Initial")
        let book = try XCTUnwrap(store.importData(pdfData, fileExtension: "pdf"))

        let state = PDFReaderState(book: book, store: store)
        XCTAssertEqual(state.bookTitle, "Titre Initial")
        XCTAssertEqual(state.bookAuthor, "Auteur Initial")

        // Rename matching book and sync metadata
        var renamedBook = book
        renamedBook.title = "Titre Renommé"
        renamedBook.author = "Nouvel Auteur"
        state.syncMetadata(from: renamedBook)
        XCTAssertEqual(state.bookTitle, "Titre Renommé")
        XCTAssertEqual(state.bookAuthor, "Nouvel Auteur")

        // Unrelated book ID is ignored
        let otherBook = Book(
            title: "Autre Livre",
            author: "Autre Auteur",
            sha256: "deadbeef",
            fileSizeBytes: 128,
            format: .pdf,
            pageCount: 2
        )
        state.syncMetadata(from: otherBook)
        XCTAssertEqual(state.bookTitle, "Titre Renommé")
        XCTAssertEqual(state.bookAuthor, "Nouvel Auteur")

        // Zoom percentage & programmatic zoom reset
        XCTAssertEqual(state.zoomScaleRatio, 1.0, accuracy: 0.0001)
        XCTAssertEqual(state.zoomPercentage, 100)
        XCTAssertEqual(state.zoomResetTrigger, 0)

        state.zoomScaleRatio = 1.85
        state.isZoomed = true
        XCTAssertEqual(state.zoomPercentage, 185)

        state.zoomScaleRatio = 0.5
        XCTAssertEqual(state.zoomPercentage, 100)

        state.zoomScaleRatio = .nan
        XCTAssertEqual(state.zoomPercentage, 100)

        state.zoomScaleRatio = 2.2
        state.isZoomed = true
        state.requestZoomReset()
        XCTAssertEqual(state.zoomResetTrigger, 1)
        XCTAssertFalse(state.isZoomed)
        XCTAssertEqual(state.zoomScaleRatio, 1.0, accuracy: 0.0001)
        XCTAssertEqual(state.zoomPercentage, 100)
    }

    @MainActor
    func testOpenFailureSetsFrenchErrorMessageWithoutPersisting() {
        var didPersist = false
        let state = PDFReaderState(
            bookID: UUID(),
            bookTitle: "Document Inaccessible",
            pageCount: 3,
            openSession: { _ in
                throw VaultError.corruptedEncryptedData
            },
            persistBookState: { _, _, _, _, _, _ in
                didPersist = true
            },
            persistPreferences: { _, _, _ in }
        )

        state.open()
        XCTAssertNil(state.session)
        XCTAssertEqual(state.errorMessage, VaultError.corruptedEncryptedData.localizedDescription)
        XCTAssertFalse(didPersist)

        state.closeSession()
        XCTAssertFalse(didPersist)
    }

    // MARK: - 8. Fast Tap Integration & Snappy Transitions

    @MainActor
    private final class DeterministicTapScheduler {
        struct ScheduledEntry {
            let fireAt: TimeInterval
            var isCancelled: Bool
            var hasFired: Bool
            let action: @MainActor () -> Void
        }

        var now: TimeInterval = 50.0
        private var entries: [ScheduledEntry] = []

        func schedule(
            delay: TimeInterval,
            action: @escaping @MainActor () -> Void
        ) -> FastReaderTapResolver.CancelToken {
            let index = entries.count
            entries.append(
                ScheduledEntry(
                    fireAt: now + delay,
                    isCancelled: false,
                    hasFired: false,
                    action: action
                )
            )
            return { [weak self] in
                guard let self, self.entries.indices.contains(index) else {
                    return
                }
                self.entries[index].isCancelled = true
            }
        }

        func advance(by seconds: TimeInterval) {
            now += seconds
            var index = 0
            while index < entries.count {
                if !entries[index].isCancelled
                    && !entries[index].hasFired
                    && entries[index].fireAt <= now + 1e-9 {
                    entries[index].hasFired = true
                    entries[index].action()
                }
                index += 1
            }
        }
    }

    @MainActor
    func testFastTapConstantsAndSnappyPDFTransitionDurations() {
        XCTAssertEqual(FastReaderTapConstants.doubleTapWindow, 0.25, accuracy: 0.0001)
        XCTAssertEqual(FastReaderTapConstants.maxDoubleTapDistance, 44, accuracy: 0.0001)
        XCTAssertEqual(PDFPageCanvasView.curlTransitionDuration, 0.12, accuracy: 0.0001)
        XCTAssertEqual(PDFPageCanvasView.slideTransitionDuration, 0.09, accuracy: 0.0001)
        XCTAssertEqual(
            ReaderCenterTapHintPill.hintText,
            "Touchez le centre pour afficher les menus"
        )
    }

    @MainActor
    func testFastTapResolverWithPDFReaderStateUnzoomedAndZoomed() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 6, title: "Tap Rapide PDF"),
                fileExtension: "pdf"
            )
        )

        let state = PDFReaderState(book: book, store: store)
        state.open()
        state.goToPage(2)
        XCTAssertFalse(state.isHUDVisible)

        let scheduler = DeterministicTapScheduler()
        let resolver = FastReaderTapResolver(
            nowProvider: { scheduler.now },
            scheduleProvider: { delay, action in
                scheduler.schedule(delay: delay, action: action)
            }
        )

        let dispatchTap: @MainActor (CGPoint) -> Void = { point in
            resolver.registerTap(
                at: point,
                containerWidth: 400,
                isZoomed: state.isZoomed
            ) { action in
                switch action {
                case .toggleHUD:
                    state.handleDoubleTap()
                case .previousPage:
                    guard !state.isZoomed else { return }
                    if state.isHUDVisible { state.isHUDVisible = false }
                    state.previousPage()
                case .nextPage:
                    guard !state.isZoomed else { return }
                    if state.isHUDVisible { state.isHUDVisible = false }
                    state.nextPage()
                case .none:
                    break
                }
            }
        }

        // Rapid consecutive right-edge taps advance immediately at 0 ms (never hijacked as HUD)
        dispatchTap(CGPoint(x: 360, y: 200))
        XCTAssertEqual(state.currentPageIndex, 3)
        XCTAssertFalse(state.isHUDVisible)

        scheduler.advance(by: 0.05)
        dispatchTap(CGPoint(x: 360, y: 200))
        XCTAssertEqual(state.currentPageIndex, 4)
        XCTAssertFalse(state.isHUDVisible)

        // Rapid consecutive left-edge taps turn backward immediately at 0 ms
        dispatchTap(CGPoint(x: 1, y: 0))
        XCTAssertEqual(state.currentPageIndex, 3)
        scheduler.advance(by: 0.05)
        dispatchTap(CGPoint(x: 1, y: 0))
        XCTAssertEqual(state.currentPageIndex, 2)

        // Single-tap center toggles HUD immediately (0 ms) and absorbs rapid 2nd tap within 250 ms
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertTrue(state.isHUDVisible)

        scheduler.advance(by: 0.14)
        dispatchTap(CGPoint(x: 204, y: 204))
        XCTAssertTrue(state.isHUDVisible)

        // Second center tap > 250 ms closes HUD
        scheduler.advance(by: 0.26)
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertFalse(state.isHUDVisible)

        // Zoomed PDF: left/right edge taps return .none immediately, center tap still toggles HUD
        state.isZoomed = true
        dispatchTap(CGPoint(x: 1, y: 0))
        dispatchTap(CGPoint(x: 1, y: 0))
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        dispatchTap(CGPoint(x: 380, y: 200))
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        // Center single-tap toggles HUD while zoomed and absorbs rapid 2nd tap
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertTrue(state.isHUDVisible)
        XCTAssertEqual(state.currentPageIndex, 2)

        scheduler.advance(by: 0.10)
        dispatchTap(CGPoint(x: 204, y: 204))
        XCTAssertTrue(state.isHUDVisible)

        scheduler.advance(by: 0.26)
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertFalse(state.isHUDVisible)

        state.closeSession()
    }

    // MARK: - 9. Jump-Back History Integration

    @MainActor
    func testPDFReaderStateJumpHistoryRecordsOutlineSearchScrubberAndAutoClears() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 12, title: "Sauts PDF"),
                fileExtension: "pdf"
            )
        )

        let state = PDFReaderState(book: book, store: store)
        state.open()
        state.goToPage(2)
        XCTAssertNil(state.jumpReturnPoint)

        // Outline/Bookmark jump records pre-jump page index
        state.recordJumpBeforeNavigating(toPageIndex: 9)
        state.goToPage(9, persist: true)
        XCTAssertEqual(state.currentPageIndex, 9)
        XCTAssertEqual(state.jumpReturnPoint?.origin, .pdf(pageIndex: 2))
        XCTAssertEqual(state.jumpReturnPoint?.buttonLabel, "Revenir à p. 3")

        // Chained search jump keeps original anchor (page 2)
        state.jumpToSearchResult(
            pageIndex: 6,
            matchRangeLocation: 0,
            matchRangeLength: 4,
            query: "test"
        )
        XCTAssertEqual(state.currentPageIndex, 6)
        XCTAssertEqual(state.jumpReturnPoint?.origin, .pdf(pageIndex: 2))

        // Return restores exact previous page and clears pill
        state.returnToPreviousJumpPosition()
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertNil(state.jumpReturnPoint)

        // Scrubber preview (persist: false) + commit (persist: true) records pre-scrub anchor
        state.goToPage(5, persist: false)
        state.goToPage(8, persist: false)
        XCTAssertNil(state.jumpReturnPoint)
        state.goToPage(8, persist: true)
        XCTAssertEqual(state.currentPageIndex, 8)
        XCTAssertEqual(state.jumpReturnPoint?.origin, .pdf(pageIndex: 2))

        // Sequential page turns auto-clear after 2 turns
        state.nextPage()
        XCTAssertEqual(state.currentPageIndex, 9)
        XCTAssertNotNil(state.jumpReturnPoint)

        state.nextPage()
        XCTAssertEqual(state.currentPageIndex, 10)
        XCTAssertNil(state.jumpReturnPoint)

        // Dismiss clears manually
        state.recordJumpBeforeNavigating(toPageIndex: 1)
        state.goToPage(1, persist: true)
        XCTAssertNotNil(state.jumpReturnPoint)
        state.dismissJumpReturnPoint()
        XCTAssertNil(state.jumpReturnPoint)

        state.closeSession()
    }

    // MARK: - 10. Isolated CGPDFDocument Lookahead Auto-Crop & Scrubber Edge Cases

    private func makeMarginPDFData(
        pageCount: Int,
        pageSize: CGSize = CGSize(width: 612, height: 792),
        contentRect: CGRect = CGRect(x: 150, y: 180, width: 312, height: 432)
    ) -> Data {
        let pageBounds = CGRect(origin: .zero, size: pageSize)
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)
        return renderer.pdfData { context in
            for _ in 0..<max(1, pageCount) {
                context.beginPage()
                UIColor.white.setFill()
                context.fill(pageBounds)
                UIColor.black.setFill()
                context.fill(contentRect)
            }
        }
    }

    func testDecryptedPDFSessionIsolatedCGPDFDocumentLifecycleAndEphemeralCloseCoordination() throws {
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 3, title: "Session Isolée")
        let document = try XCTUnwrap(PDFDocument(data: pdfData))

        // Direct .inMemory session with inMemoryData exposes an isolated CGPDFDocument until closed
        let directInMemorySession = DecryptedPDFSession(
            bookID: UUID(),
            document: document,
            storageMode: .inMemory,
            inMemoryData: pdfData
        )
        let directCGDocument = try XCTUnwrap(directInMemorySession.makeIsolatedCGPDFDocument())
        XCTAssertEqual(directCGDocument.numberOfPages, 3)

        directInMemorySession.close()
        XCTAssertTrue(directInMemorySession.isClosed)
        XCTAssertNil(directInMemorySession.makeIsolatedCGPDFDocument())
        XCTAssertNil(directInMemorySession.acquireIsolatedCGPDFDocument())

        // Backward-compatible initializer with default nil inMemoryData safely returns nil
        let sessionWithoutData = DecryptedPDFSession(
            bookID: UUID(),
            document: document,
            storageMode: .inMemory
        )
        XCTAssertNil(sessionWithoutData.makeIsolatedCGPDFDocument())
        sessionWithoutData.close()

        // Direct .ephemeralFile session without a backing file URL safely returns nil
        let directEphemeralSessionWithoutURL = DecryptedPDFSession(
            bookID: UUID(),
            document: document,
            storageMode: .ephemeralFile,
            ephemeralFileURL: nil,
            inMemoryData: pdfData
        )
        XCTAssertNil(directEphemeralSessionWithoutURL.makeIsolatedCGPDFDocument())
        directEphemeralSessionWithoutURL.close()

        // EncryptedVault.openPDF(bookID:) populates inMemoryData for .inMemory sessions
        let inMemoryVault = try EncryptedVault(
            rootDirectory: vaultDirectory,
            keyStore: InMemoryVaultKeyStore(),
            inMemoryThresholdBytes: EncryptedVault.defaultInMemoryThresholdBytes
        )
        let inMemoryBook = try inMemoryVault.importPDF(data: pdfData)
        let vaultInMemorySession = try inMemoryVault.openPDF(bookID: inMemoryBook.id)
        XCTAssertEqual(vaultInMemorySession.storageMode, .inMemory)

        let vaultCGDocument = try XCTUnwrap(vaultInMemorySession.makeIsolatedCGPDFDocument())
        XCTAssertEqual(vaultCGDocument.numberOfPages, 3)

        vaultInMemorySession.close()
        XCTAssertNil(vaultInMemorySession.makeIsolatedCGPDFDocument())

        // EncryptedVault.openPDF(bookID:) supports safe isolated CGPDFDocument(url) for .ephemeralFile
        // and defers temp-file unlink while an active handle is in use so the file is never read after deletion
        let ephemeralVaultDir = tempRootDirectory.appendingPathComponent("ephemeral-session-vault", isDirectory: true)
        defer { EncryptedVault.purgeEphemeralFiles(in: ephemeralVaultDir) }
        let ephemeralVault = try EncryptedVault(
            rootDirectory: ephemeralVaultDir,
            keyStore: InMemoryVaultKeyStore(),
            inMemoryThresholdBytes: 1
        )
        let ephemeralBook = try ephemeralVault.importPDF(data: pdfData)
        let vaultEphemeralSession = try ephemeralVault.openPDF(bookID: ephemeralBook.id)
        XCTAssertEqual(vaultEphemeralSession.storageMode, .ephemeralFile)

        let ephemeralFileURL = try XCTUnwrap(vaultEphemeralSession.activeEphemeralFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ephemeralFileURL.path))

        let handle = try XCTUnwrap(vaultEphemeralSession.acquireIsolatedCGPDFDocument())
        XCTAssertEqual(vaultEphemeralSession.activeEphemeralReaderCount, 1)
        XCTAssertEqual(handle.withDocument { $0.numberOfPages }, 3)

        // Closing the session marks it closed immediately, prevents new readers, keeps
        // activeEphemeralFileURL non-nil while an active reader holds the handle, and
        // defers file removal until all active borrows finish.
        vaultEphemeralSession.close()
        XCTAssertTrue(vaultEphemeralSession.isClosed)
        XCTAssertNil(vaultEphemeralSession.document)
        XCTAssertNil(vaultEphemeralSession.acquireIsolatedCGPDFDocument())
        XCTAssertNil(vaultEphemeralSession.makeIsolatedCGPDFDocument())
        XCTAssertEqual(vaultEphemeralSession.activeEphemeralFileURL, ephemeralFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ephemeralFileURL.path))

        // Borrow-counted release deferral: calling handle.release() while inside withDocument
        // keeps the borrowed document valid and defers reader decrement & unlink until exit.
        let pageValidDuringRelease: Bool? = handle.withDocument { cgDocument in
            handle.release()
            XCTAssertEqual(vaultEphemeralSession.activeEphemeralReaderCount, 1)
            XCTAssertEqual(vaultEphemeralSession.activeEphemeralFileURL, ephemeralFileURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: ephemeralFileURL.path))
            XCTAssertNil(handle.withDocument { $0.numberOfPages })
            return cgDocument.page(at: 1) != nil
        }
        XCTAssertEqual(pageValidDuringRelease, true)

        // Once the active borrow exits, CGPDFDocument is dropped and the ephemeral file is unlinked
        XCTAssertNil(handle.withDocument { $0.numberOfPages })
        XCTAssertEqual(vaultEphemeralSession.activeEphemeralReaderCount, 0)
        XCTAssertNil(vaultEphemeralSession.activeEphemeralFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ephemeralFileURL.path))

        // makeIsolatedCGPDFDocument() for .ephemeralFile uses an unlink-safe POSIX fd + pread
        // CGDataProvider, so reads remain valid even after close() removes the directory entry.
        let secondEphemeralSession = try ephemeralVault.openPDF(bookID: ephemeralBook.id)
        let secondEphemeralURL = try XCTUnwrap(secondEphemeralSession.activeEphemeralFileURL)
        let detachedEphemeralCGDoc = try XCTUnwrap(secondEphemeralSession.makeIsolatedCGPDFDocument())
        XCTAssertEqual(secondEphemeralSession.activeEphemeralReaderCount, 0)
        secondEphemeralSession.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondEphemeralURL.path))
        XCTAssertEqual(detachedEphemeralCGDoc.numberOfPages, 3)
        XCTAssertNotNil(detachedEphemeralCGDoc.page(at: 1))
    }

    func testPDFMarginCropperCGPDFPageMatchesPDFPageAndPopulatesCache() throws {
        let pdfData = makeMarginPDFData(pageCount: 2)
        let pdfDocument = try XCTUnwrap(PDFDocument(data: pdfData))
        let pdfPage = try XCTUnwrap(pdfDocument.page(at: 0))

        let provider = try XCTUnwrap(CGDataProvider(data: pdfData as CFData))
        let cgDocument = try XCTUnwrap(CGPDFDocument(provider))
        let cgPage = try XCTUnwrap(cgDocument.page(at: 1))

        let cropperA = PDFMarginCropper()
        let cropperB = PDFMarginCropper()

        let cgCropRect = try XCTUnwrap(cropperA.cropRect(for: cgPage, pageIndex: 0))
        let pdfCropRect = try XCTUnwrap(cropperB.cropRect(for: pdfPage, pageIndex: 0))

        XCTAssertEqual(cgCropRect.minX, pdfCropRect.minX, accuracy: 0.01)
        XCTAssertEqual(cgCropRect.minY, pdfCropRect.minY, accuracy: 0.01)
        XCTAssertEqual(cgCropRect.width, pdfCropRect.width, accuracy: 0.01)
        XCTAssertEqual(cgCropRect.height, pdfCropRect.height, accuracy: 0.01)
        XCTAssertEqual(cropperA.cachedEntryCount, 1)
        XCTAssertEqual(cropperB.cachedEntryCount, 1)

        // Second lookup hits the cache without adding duplicate entries
        let cachedCGRect = try XCTUnwrap(cropperA.cropRect(for: cgPage, pageIndex: 0))
        XCTAssertEqual(cachedCGRect, cgCropRect)
        XCTAssertEqual(cropperA.cachedEntryCount, 1)
    }

    @MainActor
    func testPDFReaderStateCommitScrubVoiceOverAndInterruptedDragCleanup() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 12, title: "Scrubber Edge Cases"),
                fileExtension: "pdf"
            )
        )

        let state = PDFReaderState(book: book, store: store)
        state.open()
        state.goToPage(2)
        XCTAssertNil(state.jumpReturnPoint)

        // Direct commitScrub (e.g. VoiceOver adjustable action without prior persist: false) records jump-back
        state.commitScrub(toPageIndex: 8)
        XCTAssertEqual(state.currentPageIndex, 8)
        XCTAssertEqual(state.jumpReturnPoint?.origin, .pdf(pageIndex: 2))

        state.returnToPreviousJumpPosition()
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertNil(state.jumpReturnPoint)

        // Interrupted drag followed by nextPage() clears pendingScrubOriginPageIndex with no spurious jump pill
        state.goToPage(6, persist: false)
        XCTAssertEqual(state.currentPageIndex, 6)
        XCTAssertNil(state.jumpReturnPoint)

        state.nextPage()
        XCTAssertEqual(state.currentPageIndex, 7)
        XCTAssertNil(state.jumpReturnPoint)

        // Interrupted drag followed by previousPage() also clears pendingScrubOriginPageIndex cleanly
        state.goToPage(4, persist: false)
        XCTAssertEqual(state.currentPageIndex, 4)
        XCTAssertNil(state.jumpReturnPoint)

        state.previousPage()
        XCTAssertEqual(state.currentPageIndex, 3)
        XCTAssertNil(state.jumpReturnPoint)

        // Interrupted drag followed by native PDFView swipe clears pendingScrubOriginPageIndex cleanly
        let document = try XCTUnwrap(state.document)
        let container = PDFCanvasContainerView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let coordinator = PDFPageCanvasView.Coordinator(state: state)
        coordinator.attach(to: container)
        defer { coordinator.tearDown() }

        coordinator.apply(
            document: document,
            currentPageIndex: state.currentPageIndex,
            theme: .papier,
            autoCropMargins: false,
            transitionStyle: .slide,
            spreadMode: .singlePage,
            searchHighlight: nil,
            zoomResetTrigger: 0,
            previousPageTrigger: 0
        )

        state.goToPage(6, persist: false)
        XCTAssertEqual(state.currentPageIndex, 6)
        XCTAssertNil(state.jumpReturnPoint)

        coordinator.apply(
            document: document,
            currentPageIndex: 6,
            theme: .papier,
            autoCropMargins: false,
            transitionStyle: .slide,
            spreadMode: .singlePage,
            searchHighlight: nil,
            zoomResetTrigger: 0,
            previousPageTrigger: 0
        )

        let swipedPage = try XCTUnwrap(document.page(at: 7))
        container.pdfView.go(to: swipedPage)
        NotificationCenter.default.post(name: .PDFViewPageChanged, object: container.pdfView)
        XCTAssertEqual(state.currentPageIndex, 7)
        XCTAssertNil(state.jumpReturnPoint)

        // Normal drag preview + commitScrub preserves the pre-drag origin
        state.goToPage(9, persist: false)
        XCTAssertNil(state.jumpReturnPoint)
        state.commitScrub(toPageIndex: 10)
        XCTAssertEqual(state.currentPageIndex, 10)
        XCTAssertEqual(state.jumpReturnPoint?.origin, .pdf(pageIndex: 7))

        state.closeSession()
    }

    @MainActor
    func testPDFPageCanvasCoordinatorOffMainActorAutoCropForInMemoryAndEphemeralSessions() async throws {
        let marginPDFData = makeMarginPDFData(pageCount: 5)

        // 1. .inMemory session: enabling Auto-Crop offloads ALL pixel analysis (visible + lookahead) off MainActor
        let inMemoryStore = makeStore(keyStore: InMemoryVaultKeyStore())
        let inMemoryBook = try XCTUnwrap(inMemoryStore.importData(marginPDFData, fileExtension: "pdf"))
        let state = PDFReaderState(book: inMemoryBook, store: inMemoryStore)
        state.open()
        state.goToPage(1)

        XCTAssertEqual(state.session?.storageMode, .inMemory)
        let document = try XCTUnwrap(state.document)
        let mediaBox = try XCTUnwrap(document.page(at: 0)?.bounds(for: .mediaBox))

        let container = PDFCanvasContainerView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let coordinator = PDFPageCanvasView.Coordinator(state: state)
        coordinator.attach(to: container)

        coordinator.apply(
            document: document,
            currentPageIndex: 1,
            theme: .papier,
            autoCropMargins: false,
            transitionStyle: .slide,
            spreadMode: .singlePage,
            searchHighlight: nil,
            zoomResetTrigger: 0,
            previousPageTrigger: 0
        )
        XCTAssertEqual(state.marginCropper.cachedEntryCount, 0)
        XCTAssertFalse(coordinator.isLookaheadTaskActive)

        coordinator.apply(
            document: document,
            currentPageIndex: 1,
            theme: .papier,
            autoCropMargins: true,
            transitionStyle: .slide,
            spreadMode: .singlePage,
            searchHighlight: nil,
            zoomResetTrigger: 0,
            previousPageTrigger: 0
        )

        // Zero synchronous pixel analysis on MainActor; background task analyzes visible + lookahead
        XCTAssertEqual(state.marginCropper.cachedEntryCount, 0)
        XCTAssertTrue(coordinator.isLookaheadTaskActive)

        await coordinator.waitForLookaheadCropCompletion()
        XCTAssertFalse(coordinator.isLookaheadTaskActive)

        // Visible page 1 + lookahead pages [2, 3, 0] are cached and cropped; page 4 stays uncropped
        XCTAssertEqual(state.marginCropper.cachedEntryCount, 4)
        for croppedIndex in [0, 1, 2, 3] {
            let bounds = try XCTUnwrap(document.page(at: croppedIndex)?.bounds(for: .cropBox))
            XCTAssertLessThan(bounds.width, mediaBox.width, "Expected page \(croppedIndex) to be cropped")
            XCTAssertLessThan(bounds.height, mediaBox.height, "Expected page \(croppedIndex) to be cropped")
        }
        XCTAssertEqual(document.page(at: 4)?.bounds(for: .cropBox), mediaBox)

        // Toggling Auto-Crop OFF restores all original crop boxes
        coordinator.apply(
            document: document,
            currentPageIndex: 1,
            theme: .papier,
            autoCropMargins: false,
            transitionStyle: .slide,
            spreadMode: .singlePage,
            searchHighlight: nil,
            zoomResetTrigger: 0,
            previousPageTrigger: 0
        )
        for index in 0..<5 {
            XCTAssertEqual(document.page(at: index)?.bounds(for: .cropBox), mediaBox)
        }

        // Immediate toggle OFF cancels in-flight task cleanly without re-cropping pages
        state.marginCropper.clearCache()
        coordinator.apply(
            document: document,
            currentPageIndex: 1,
            theme: .papier,
            autoCropMargins: true,
            transitionStyle: .slide,
            spreadMode: .singlePage,
            searchHighlight: nil,
            zoomResetTrigger: 0,
            previousPageTrigger: 0
        )
        XCTAssertTrue(coordinator.isLookaheadTaskActive)
        coordinator.apply(
            document: document,
            currentPageIndex: 1,
            theme: .papier,
            autoCropMargins: false,
            transitionStyle: .slide,
            spreadMode: .singlePage,
            searchHighlight: nil,
            zoomResetTrigger: 0,
            previousPageTrigger: 0
        )
        XCTAssertFalse(coordinator.isLookaheadTaskActive)
        await coordinator.waitForLookaheadCropCompletion()
        for index in 0..<5 {
            XCTAssertEqual(document.page(at: index)?.bounds(for: .cropBox), mediaBox)
        }

        // tearDown() cancels task and restores all crop boxes
        state.marginCropper.clearCache()
        coordinator.apply(
            document: document,
            currentPageIndex: 1,
            theme: .papier,
            autoCropMargins: true,
            transitionStyle: .slide,
            spreadMode: .singlePage,
            searchHighlight: nil,
            zoomResetTrigger: 0,
            previousPageTrigger: 0
        )
        XCTAssertTrue(coordinator.isLookaheadTaskActive)
        coordinator.tearDown()
        XCTAssertFalse(coordinator.isLookaheadTaskActive)
        await coordinator.waitForLookaheadCropCompletion()
        for index in 0..<5 {
            XCTAssertEqual(document.page(at: index)?.bounds(for: .cropBox), mediaBox)
        }
        state.closeSession()

        // 2. .ephemeralFile session: ALSO runs ALL auto-crop analysis off MainActor via coordinated CGPDFDocument(url)
        let ephemeralVaultDir = tempRootDirectory.appendingPathComponent("ephemeral-lookahead-vault", isDirectory: true)
        defer { EncryptedVault.purgeEphemeralFiles(in: ephemeralVaultDir) }
        let ephemeralKeyStore = InMemoryVaultKeyStore()
        let ephemeralStore = LibraryStore(
            vaultFactory: {
                try EncryptedVault(
                    rootDirectory: ephemeralVaultDir,
                    keyStore: ephemeralKeyStore,
                    inMemoryThresholdBytes: 1
                )
            },
            vaultResetter: {
                try EncryptedVault.resetVault(at: ephemeralVaultDir, keyStore: ephemeralKeyStore)
            }
        )
        let ephemeralBook = try XCTUnwrap(ephemeralStore.importData(marginPDFData, fileExtension: "pdf"))
        let ephemeralState = PDFReaderState(book: ephemeralBook, store: ephemeralStore)
        ephemeralState.open()
        ephemeralState.goToPage(1)

        XCTAssertEqual(ephemeralState.session?.storageMode, .ephemeralFile)
        XCTAssertNotNil(ephemeralState.session?.makeIsolatedCGPDFDocument())
        let ephemeralDocument = try XCTUnwrap(ephemeralState.document)

        let ephemeralContainer = PDFCanvasContainerView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let ephemeralCoordinator = PDFPageCanvasView.Coordinator(state: ephemeralState)
        ephemeralCoordinator.attach(to: ephemeralContainer)

        ephemeralCoordinator.apply(
            document: ephemeralDocument,
            currentPageIndex: 1,
            theme: .papier,
            autoCropMargins: true,
            transitionStyle: .slide,
            spreadMode: .singlePage,
            searchHighlight: nil,
            zoomResetTrigger: 0,
            previousPageTrigger: 0
        )

        XCTAssertTrue(ephemeralCoordinator.isLookaheadTaskActive)
        await ephemeralCoordinator.waitForLookaheadCropCompletion()
        XCTAssertFalse(ephemeralCoordinator.isLookaheadTaskActive)

        // Visible page 1 + adjacent pages [2, 3, 0] are cropped asynchronously off MainActor
        XCTAssertEqual(ephemeralState.marginCropper.cachedEntryCount, 4)
        for croppedIndex in [0, 1, 2, 3] {
            let bounds = try XCTUnwrap(ephemeralDocument.page(at: croppedIndex)?.bounds(for: .cropBox))
            XCTAssertLessThan(bounds.width, mediaBox.width)
            XCTAssertLessThan(bounds.height, mediaBox.height)
        }
        XCTAssertEqual(ephemeralDocument.page(at: 4)?.bounds(for: .cropBox), mediaBox)

        ephemeralCoordinator.tearDown()
        ephemeralState.closeSession()
    }

    @MainActor
    func testAsyncPDFOpenLoadsSessionOffMainActorAndCleansUpOnClose() async throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore, inMemoryThresholdBytes: 1)
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 4, title: "PDF Asynchrone")
        let book = try XCTUnwrap(store.importData(pdfData, fileExtension: "pdf"))

        let state = PDFReaderState(book: book, store: store)
        state.openAsync()
        await state.waitForOpenCompletion()

        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(state.pageCount, 4)
        let session = try XCTUnwrap(state.session)
        XCTAssertEqual(session.storageMode, .ephemeralFile)
        XCTAssertFalse(session.isClosed)

        state.closeSession()
        XCTAssertTrue(session.isClosed)
        XCTAssertNil(state.session)
        let tmpDirectory = vaultDirectory.appendingPathComponent("tmp", isDirectory: true)
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )
    }

    private final class AsyncOpenGate: @unchecked Sendable {
        private let lock = NSLock()
        private var callCount = 0
        private var continuation: CheckedContinuation<DecryptedPDFSession, Error>? = nil

        func nextCallIndex() -> Int {
            lock.lock()
            defer { lock.unlock() }
            callCount += 1
            return callCount
        }

        func store(_ continuation: CheckedContinuation<DecryptedPDFSession, Error>) {
            lock.lock()
            self.continuation = continuation
            lock.unlock()
        }

        func takeContinuation() -> CheckedContinuation<DecryptedPDFSession, Error>? {
            lock.lock()
            defer { lock.unlock() }
            let stored = continuation
            continuation = nil
            return stored
        }
    }

    @MainActor
    func testHandleScenePhaseBackgroundCancelsInFlightOpenClosesSessionAndAllowsForegroundReopen() async throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore, inMemoryThresholdBytes: 1)
        store.readingStateSaveDebounceInterval = 30.0

        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 4, title: "PDF Arrière-plan")
        let book = try XCTUnwrap(store.importData(pdfData, fileExtension: "pdf"))
        let tmpDirectory = vaultDirectory.appendingPathComponent("tmp", isDirectory: true)
        let gate = AsyncOpenGate()

        let state = PDFReaderState(
            bookID: book.id,
            bookTitle: book.title,
            bookAuthor: book.author,
            pageCount: book.pageCount,
            openSession: { bookID in
                try store.openPDFSession(for: bookID)
            },
            openSessionAsync: { bookID in
                if gate.nextCallIndex() == 1 {
                    return try await withCheckedThrowingContinuation { continuation in
                        gate.store(continuation)
                    }
                }
                return try await store.openPDFSessionAsync(for: bookID)
            },
            flushPendingSaves: {
                store.flushPendingReadingStateSaves()
            },
            persistBookState: { bookID, pageIndex, theme, autoCropMargins, openedAt, didAdvancePosition in
                store.savePDFReadingState(
                    bookID: bookID,
                    currentPageIndex: pageIndex,
                    preferredTheme: theme,
                    autoCropMargins: autoCropMargins,
                    openedAt: openedAt,
                    didAdvancePosition: didAdvancePosition
                )
            },
            persistPreferences: { _, _, _ in }
        )

        let initialGeneration = state.sessionLifecycleGeneration
        state.openAsync()
        XCTAssertEqual(state.sessionLifecycleGeneration, initialGeneration + 1)
        XCTAssertTrue(state.isOpenTaskInFlight)

        var pendingContinuation: CheckedContinuation<DecryptedPDFSession, Error>? = nil
        for _ in 0..<40 {
            if let captured = gate.takeContinuation() {
                pendingContinuation = captured
                break
            }
            await Task.yield()
        }
        let continuation = try XCTUnwrap(pendingContinuation)

        // Backgrounding while openAsync() is in flight bumps generation, cancels/nils task,
        // and preserves isClosedByUser == false.
        let generationBeforeBackground = state.sessionLifecycleGeneration
        state.handleScenePhaseBackground()
        XCTAssertEqual(state.sessionLifecycleGeneration, generationBeforeBackground + 1)
        XCTAssertFalse(state.isOpenTaskInFlight)
        XCTAssertNil(state.session)

        // Late completion of the cancelled background open must immediately close the stale
        // session and never attach it to state.
        let staleSession = try store.openPDFSession(for: book.id)
        XCTAssertFalse(staleSession.isClosed)
        continuation.resume(returning: staleSession)

        for _ in 0..<40 where !staleSession.isClosed {
            await Task.yield()
        }
        XCTAssertTrue(staleSession.isClosed)
        XCTAssertNil(state.session)
        XCTAssertNil(state.errorMessage)
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )

        // Foregrounding reopens cleanly because isClosedByUser remained false
        state.handleScenePhaseActiveAsync()
        await state.waitForOpenCompletion()

        let activeSession = try XCTUnwrap(state.session)
        XCTAssertFalse(activeSession.isClosed)
        XCTAssertEqual(activeSession.storageMode, .ephemeralFile)
        XCTAssertEqual(state.pageCount, 4)
        XCTAssertNil(state.errorMessage)

        // Advancing page (debounced) then backgrounding persists, flushes, closes & nils session
        state.goToPage(2)
        XCTAssertTrue(store.hasPendingReadingStateSaves)

        let generationBeforeSecondBackground = state.sessionLifecycleGeneration
        state.handleScenePhaseBackground()
        XCTAssertEqual(state.sessionLifecycleGeneration, generationBeforeSecondBackground + 1)
        XCTAssertTrue(activeSession.isClosed)
        XCTAssertNil(state.session)
        XCTAssertFalse(store.hasPendingReadingStateSaves)
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )

        let directVault = try EncryptedVault(rootDirectory: vaultDirectory, keyStore: keyStore)
        let persistedCatalog = try directVault.loadCatalog()
        XCTAssertEqual(persistedCatalog.books.first { $0.id == book.id }?.currentPageIndex, 2)

        // Returning to foreground reopens transparently at page 2
        state.handleScenePhaseActiveAsync()
        await state.waitForOpenCompletion()

        let reopenedSession = try XCTUnwrap(state.session)
        XCTAssertFalse(reopenedSession === activeSession)
        XCTAssertFalse(reopenedSession.isClosed)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertEqual(state.document?.pageCount, 4)

        state.closeSession()
        XCTAssertTrue(reopenedSession.isClosed)
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )
    }

    @MainActor
    func testEphemeralPDFFileIsUnlinkedWhenHandleReleasesAfterSessionCloseAndDeinit() throws {
        let store = makeStore(keyStore: InMemoryVaultKeyStore(), inMemoryThresholdBytes: 1)
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 2, title: "PDF Éphémère")
        let book = try XCTUnwrap(store.importData(pdfData, fileExtension: "pdf"))

        var session: DecryptedPDFSession? = try store.openPDFSession(for: book.id)
        XCTAssertEqual(session?.storageMode, .ephemeralFile)

        let ephemeralURL = try XCTUnwrap(session?.activeEphemeralFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ephemeralURL.path))

        let handle = try XCTUnwrap(session?.acquireIsolatedCGPDFDocument())
        XCTAssertEqual(session?.activeEphemeralReaderCount, 1)

        // Closing the session and dropping the owner's reference while an isolated handle
        // is still active must keep the backing file until the handle releases, then unlink it.
        session?.close()
        XCTAssertTrue(FileManager.default.fileExists(atPath: ephemeralURL.path))
        session = nil

        XCTAssertEqual(handle.withDocument { $0.numberOfPages }, 2)
        handle.release()

        XCTAssertFalse(FileManager.default.fileExists(atPath: ephemeralURL.path))
    }
}
