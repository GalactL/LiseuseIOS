import CoreGraphics
import Foundation
import PDFKit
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
        XCTAssertEqual(FastReaderTapConstants.doubleTapWindow, 0.28, accuracy: 0.0001)
        XCTAssertEqual(FastReaderTapConstants.maxDoubleTapDistance, 44, accuracy: 0.0001)
        XCTAssertEqual(PDFPageCanvasView.curlTransitionDuration, 0.18, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(PDFPageCanvasView.curlTransitionDuration, 0.18)
        XCTAssertGreaterThan(PDFPageCanvasView.slideTransitionDuration, 0.0)
        XCTAssertLessThanOrEqual(PDFPageCanvasView.slideTransitionDuration, 0.18)
    }

    @MainActor
    func testFastTapResolverWithPDFReaderStateUnzoomedAndZoomed() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 5, title: "Tap Rapide PDF"),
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

        // Double-tap on left edge (x = 1) within 280 ms toggles HUD cleanly without turning a page
        dispatchTap(CGPoint(x: 1, y: 0))
        scheduler.advance(by: 0.20)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        dispatchTap(CGPoint(x: 1, y: 0))
        XCTAssertTrue(state.isHUDVisible)
        XCTAssertEqual(state.currentPageIndex, 2)

        scheduler.advance(by: 0.35)
        XCTAssertTrue(state.isHUDVisible)
        XCTAssertEqual(state.currentPageIndex, 2)

        // Single-tap on left edge turns previous page after 280 ms and hides HUD
        dispatchTap(CGPoint(x: 1, y: 0))
        scheduler.advance(by: 0.27)
        XCTAssertEqual(state.currentPageIndex, 2)
        scheduler.advance(by: 0.01)
        XCTAssertEqual(state.currentPageIndex, 1)
        XCTAssertFalse(state.isHUDVisible)

        // Single-tap on right edge turns next page after 280 ms
        dispatchTap(CGPoint(x: 360, y: 200))
        scheduler.advance(by: 0.28)
        XCTAssertEqual(state.currentPageIndex, 2)

        // Single-tap center toggles HUD immediately (0 ms) and absorbs rapid 2nd tap
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertTrue(state.isHUDVisible)

        scheduler.advance(by: 0.14)
        dispatchTap(CGPoint(x: 204, y: 204))
        XCTAssertTrue(state.isHUDVisible)

        // Second center tap > 280 ms closes HUD
        scheduler.advance(by: 0.30)
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertFalse(state.isHUDVisible)

        // Zoomed PDF: single-tap on left/right edges is suppressed, center tap & edge double-tap toggle HUD
        state.isZoomed = true
        dispatchTap(CGPoint(x: 1, y: 0))
        scheduler.advance(by: 0.28)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        dispatchTap(CGPoint(x: 380, y: 200))
        scheduler.advance(by: 0.28)
        XCTAssertEqual(state.currentPageIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        // Center single-tap toggles HUD while zoomed
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertTrue(state.isHUDVisible)
        XCTAssertEqual(state.currentPageIndex, 2)

        scheduler.advance(by: 0.30)
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertFalse(state.isHUDVisible)

        // Edge double-tap toggles HUD while zoomed
        dispatchTap(CGPoint(x: 1, y: 0))
        scheduler.advance(by: 0.18)
        dispatchTap(CGPoint(x: 1, y: 0))
        XCTAssertTrue(state.isHUDVisible)
        XCTAssertEqual(state.currentPageIndex, 2)

        // Cancelling pending tap prevents stale page turn
        state.isZoomed = false
        dispatchTap(CGPoint(x: 1, y: 0))
        resolver.cancel()
        scheduler.advance(by: 0.35)
        XCTAssertEqual(state.currentPageIndex, 2)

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
}
