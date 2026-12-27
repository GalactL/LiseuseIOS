import CoreGraphics
import Foundation
import XCTest
@testable import Liseuse

final class EPUBReaderStateTests: XCTestCase {
    private var tempRootDirectory: URL!
    private var vaultDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-epub-reader-state-tests-\(UUID().uuidString)", isDirectory: true)
        vaultDirectory = tempRootDirectory.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRootDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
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
        keyStore: InMemoryVaultKeyStore = InMemoryVaultKeyStore()
    ) -> LibraryStore {
        let vaultDir = vaultDirectory!
        return LibraryStore(
            vaultFactory: {
                try EncryptedVault(rootDirectory: vaultDir, keyStore: keyStore)
            },
            vaultResetter: {
                try EncryptedVault.resetVault(at: vaultDir, keyStore: keyStore)
            }
        )
    }

    // MARK: - 1. Metrics & Automatic Status Transitions

    func testReadingMetricsAndAutomaticStatusTransitions() {
        let startMetrics = EPUBReadingMetrics(
            chapterIndex: 0,
            chapterCount: 4,
            chapterTitle: "Introduction",
            chapterProgressFraction: 0.0,
            currentPageInChapter: 0,
            totalPagesInChapter: 5
        )
        XCTAssertEqual(startMetrics.globalProgressFraction, 0.0, accuracy: 0.0001)
        XCTAssertEqual(startMetrics.globalPercentage, 0)
        XCTAssertEqual(startMetrics.chapterIndicatorText, "Chapitre 1 / 4")
        XCTAssertEqual(startMetrics.sectionDisplayTitle, "Introduction")
        XCTAssertEqual(startMetrics.compactFooterLabel, "Introduction")
        XCTAssertEqual(startMetrics.chapterPageText, "Page 1 / 5")
        XCTAssertEqual(startMetrics.percentageText, "0 %")

        let shiftedChapterMetrics = EPUBReadingMetrics(
            chapterIndex: 11,
            chapterCount: 40,
            chapterTitle: "Chapitre 1",
            chapterProgressFraction: 0.25,
            currentPageInChapter: 1,
            totalPagesInChapter: 4
        )
        XCTAssertEqual(shiftedChapterMetrics.sectionDisplayTitle, "Chapitre 1")
        XCTAssertEqual(shiftedChapterMetrics.compactFooterLabel, "Chapitre 1")

        let untitledMetrics = EPUBReadingMetrics(
            chapterIndex: 3,
            chapterCount: 15,
            chapterTitle: "   ",
            chapterProgressFraction: 0.0
        )
        XCTAssertEqual(untitledMetrics.sectionDisplayTitle, "Section 4 / 15")
        XCTAssertEqual(untitledMetrics.compactFooterLabel, "Section 4")

        let emptyBookMetrics = EPUBReadingMetrics(
            chapterIndex: 0,
            chapterCount: 0,
            chapterTitle: nil,
            chapterProgressFraction: 0.0
        )
        XCTAssertEqual(emptyBookMetrics.sectionDisplayTitle, "Section 0 / 0")
        XCTAssertEqual(emptyBookMetrics.compactFooterLabel, "Section 0")

        let midMetrics = EPUBReadingMetrics(
            chapterIndex: 1,
            chapterCount: 4,
            chapterTitle: "Le Voyage",
            chapterProgressFraction: 0.5,
            currentPageInChapter: 2,
            totalPagesInChapter: 5
        )
        XCTAssertEqual(midMetrics.globalProgressFraction, 1.5 / 4.0, accuracy: 0.0001)
        XCTAssertEqual(midMetrics.globalPercentage, 38)
        XCTAssertEqual(midMetrics.chapterIndicatorText, "Chapitre 2 / 4")
        XCTAssertEqual(midMetrics.chapterPageText, "Page 3 / 5")
        XCTAssertEqual(midMetrics.percentageText, "38 %")

        let lastPageMetrics = EPUBReadingMetrics(
            chapterIndex: 3,
            chapterCount: 4,
            chapterProgressFraction: 0.85,
            currentPageInChapter: 3,
            totalPagesInChapter: 4
        )
        XCTAssertEqual(lastPageMetrics.globalProgressFraction, 1.0, accuracy: 0.0001)
        XCTAssertEqual(lastPageMetrics.globalPercentage, 100)
        XCTAssertEqual(lastPageMetrics.percentageText, "100 %")

        XCTAssertEqual(
            EPUBReadingMetrics.automaticStatus(
                chapterIndex: 0,
                chapterCount: 3,
                chapterProgressFraction: 0.0,
                hasBeenOpened: false
            ),
            .toRead
        )
        XCTAssertEqual(
            EPUBReadingMetrics.automaticStatus(
                chapterIndex: 0,
                chapterCount: 3,
                chapterProgressFraction: 0.0,
                hasBeenOpened: true
            ),
            .reading
        )
        XCTAssertEqual(
            EPUBReadingMetrics.automaticStatus(
                chapterIndex: 2,
                chapterCount: 3,
                chapterProgressFraction: 0.98,
                hasBeenOpened: true
            ),
            .finished
        )
        XCTAssertEqual(
            EPUBReadingMetrics.automaticStatus(
                chapterIndex: 0,
                chapterCount: 1,
                chapterProgressFraction: 0.99,
                hasBeenOpened: true
            ),
            .finished
        )
        XCTAssertEqual(
            EPUBReadingMetrics.automaticStatus(
                chapterIndex: 0,
                chapterCount: 0,
                chapterProgressFraction: 1.0,
                hasBeenOpened: true
            ),
            .toRead
        )
    }

    // MARK: - 2. End-to-End EncryptedVault + LibraryStore Exact Resume

    @MainActor
    func testEPUBReaderStateExactResumeAndTypographyPersistenceAcrossReload() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)

        let epubData = EPUBTestFixture.makeEPUB(
            title: "L'Odyssée Éditoriale",
            author: "Camille Laurent",
            chapterCount: 3,
            compressionMethod: 8,
            includeCover: true
        )
        let importedBook = try XCTUnwrap(store.importData(epubData, fileExtension: "epub"))
        XCTAssertEqual(importedBook.format, .epub)
        XCTAssertEqual(importedBook.pageCount, 3)
        XCTAssertEqual(importedBook.status, .toRead)

        let fixedDate = Date(timeIntervalSince1970: 1_745_000_000)
        let state = EPUBReaderState(book: importedBook, store: store, nowProvider: { fixedDate })
        state.open()

        XCTAssertNil(state.errorMessage)
        XCTAssertNotNil(state.session)
        XCTAssertEqual(state.chapterCount, 3)
        XCTAssertEqual(state.currentChapterIndex, 0)
        // Opening without advancing position preserves existing status (.toRead)
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.status, .toRead)

        // Navigate to chapter 1 at progress 0.45 -> advances position & flips status to .reading
        state.goToChapter(1, progressFraction: 0.45)
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.status, .reading)
        state.setTheme(.nuit)
        state.setFontFamily(.dyslexic)
        state.setFontSizePoints(22.0)
        state.setLineSpacing(.relaxed)
        state.setPrefersTwoColumnsInLandscape(false)
        state.closeSession()

        XCTAssertNil(state.session)

        // Verify zero plaintext EPUB content written to vault tmp/ directory
        let tmpDirectory = vaultDirectory.appendingPathComponent("tmp", isDirectory: true)
        let tmpFilesAfterClose = try FileManager.default.contentsOfDirectory(
            at: tmpDirectory,
            includingPropertiesForKeys: nil
        )
        XCTAssertTrue(tmpFilesAfterClose.isEmpty)

        // Reload fresh LibraryStore from the exact same encrypted vault
        let reloadedStore = makeStore(keyStore: keyStore)
        XCTAssertEqual(reloadedStore.readerPreferences.theme, .nuit)
        XCTAssertEqual(reloadedStore.readerPreferences.fontFamily, .dyslexic)
        XCTAssertEqual(reloadedStore.readerPreferences.fontSizePoints, 22.0, accuracy: 0.001)
        XCTAssertEqual(reloadedStore.readerPreferences.lineSpacing, .relaxed)
        XCTAssertFalse(reloadedStore.readerPreferences.twoPageSpreadOnPadLandscape)

        let reloadedBook = try XCTUnwrap(reloadedStore.books.first { $0.id == importedBook.id })
        XCTAssertEqual(reloadedBook.currentChapterIndex, 1)
        XCTAssertEqual(reloadedBook.chapterProgressFraction, 0.45, accuracy: 0.001)
        XCTAssertEqual(reloadedBook.preferredTheme, .nuit)
        XCTAssertEqual(reloadedBook.status, .reading)
        XCTAssertEqual(reloadedBook.lastOpenedAt, fixedDate)

        // Open new EPUBReaderState -> exact restoration
        let resumedState = EPUBReaderState(book: reloadedBook, store: reloadedStore)
        XCTAssertEqual(resumedState.currentChapterIndex, 1)
        XCTAssertEqual(resumedState.chapterProgressFraction, 0.45, accuracy: 0.001)
        XCTAssertEqual(resumedState.theme, .nuit)
        XCTAssertEqual(resumedState.fontFamily, .dyslexic)
        XCTAssertEqual(resumedState.fontSizePoints, 22.0, accuracy: 0.001)
        XCTAssertEqual(resumedState.lineSpacing, .relaxed)
        XCTAssertFalse(resumedState.prefersTwoColumnsInLandscape)

        resumedState.open()
        XCTAssertEqual(resumedState.currentChapterIndex, 1)
        XCTAssertEqual(resumedState.chapterProgressFraction, 0.45, accuracy: 0.001)

        // Advance to end of final chapter -> status transitions to .finished & 100%
        resumedState.goToNextChapter()
        XCTAssertEqual(resumedState.currentChapterIndex, 2)
        resumedState.updateChapterPagination(pageIndex: 4, pageCount: 5, progressFraction: 1.0)
        XCTAssertEqual(resumedState.metrics.globalPercentage, 100)
        XCTAssertEqual(reloadedStore.books.first { $0.id == importedBook.id }?.status, .finished)

        resumedState.closeSession()
    }

    // MARK: - 3. Typography Adjustments Preserve Reading Progress Fraction

    @MainActor
    func testTypographyAndThemeChangesNeverResetChapterProgressFraction() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "Typographie Stable", chapterCount: 3),
                fileExtension: "epub"
            )
        )

        let state = EPUBReaderState(book: book, store: store)
        state.open()
        state.goToChapter(1, progressFraction: 0.62)

        state.increaseFontSize()
        XCTAssertEqual(state.chapterProgressFraction, 0.62, accuracy: 0.0001)
        XCTAssertEqual(state.fontSizePoints, 19.5, accuracy: 0.0001)

        state.decreaseFontSize()
        XCTAssertEqual(state.chapterProgressFraction, 0.62, accuracy: 0.0001)
        XCTAssertEqual(state.fontSizePoints, 18.0, accuracy: 0.0001)

        state.setFontFamily(.sansSerif)
        XCTAssertEqual(state.chapterProgressFraction, 0.62, accuracy: 0.0001)

        state.setLineSpacing(.compact)
        XCTAssertEqual(state.chapterProgressFraction, 0.62, accuracy: 0.0001)

        state.setTheme(.sepia)
        XCTAssertEqual(state.chapterProgressFraction, 0.62, accuracy: 0.0001)

        state.setFontSizePoints(100.0)
        XCTAssertEqual(state.fontSizePoints, EPUBTypographyLimits.maxFontSizePoints, accuracy: 0.0001)
        XCTAssertEqual(state.chapterProgressFraction, 0.62, accuracy: 0.0001)

        state.setFontSizePoints(2.0)
        XCTAssertEqual(state.fontSizePoints, EPUBTypographyLimits.minFontSizePoints, accuracy: 0.0001)
        XCTAssertEqual(state.chapterProgressFraction, 0.62, accuracy: 0.0001)

        state.closeSession()
    }

    // MARK: - 4. Security Lifecycle (Background Wipe, Foreground Reopen, User Close Guard, Zero Tmp Files)

    @MainActor
    func testBackgroundWipeForegroundReopenAndUserCloseGuardWithZeroTmpFiles() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "EPUB Confidentiel", chapterCount: 4),
                fileExtension: "epub"
            )
        )

        let tmpDirectory = vaultDirectory.appendingPathComponent("tmp", isDirectory: true)
        let state = EPUBReaderState(book: book, store: store)
        state.open()

        let initialSession = try XCTUnwrap(state.session)
        XCTAssertFalse(initialSession.isClosed)
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )

        state.goToChapter(2, progressFraction: 0.35)
        state.setTheme(.sepia)

        // Scene moves to background -> session wiped from RAM, persisted to encrypted catalog
        state.handleScenePhaseBackground()
        XCTAssertTrue(initialSession.isClosed)
        XCTAssertNil(state.session)
        XCTAssertNil(state.package)
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )

        // Scene returns to active -> transparently reopens preserving exact chapter, fraction & theme
        state.handleScenePhaseActive()
        let reopenedSession = try XCTUnwrap(state.session)
        XCTAssertFalse(reopenedSession === initialSession)
        XCTAssertFalse(reopenedSession.isClosed)
        XCTAssertEqual(state.currentChapterIndex, 2)
        XCTAssertEqual(state.chapterProgressFraction, 0.35, accuracy: 0.0001)
        XCTAssertEqual(state.theme, .sepia)
        XCTAssertNil(state.errorMessage)
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )

        // User explicitly closes reader -> session closed AND handleScenePhaseActive must NOT reopen
        state.closeSession()
        XCTAssertTrue(reopenedSession.isClosed)
        XCTAssertNil(state.session)

        state.handleScenePhaseActive()
        XCTAssertNil(state.session)
        XCTAssertNil(state.package)
        XCTAssertTrue(
            try FileManager.default.contentsOfDirectory(at: tmpDirectory, includingPropertiesForKeys: nil).isEmpty
        )
    }

    // MARK: - 5. Scrubber Seek, Backwards Chapter Start-At-End, and Open Failure

    @MainActor
    func testSeekToGlobalProgressPreviousChapterStartAtEndAndOpenFailure() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "Navigation Chapitres", chapterCount: 4),
                fileExtension: "epub"
            )
        )

        let state = EPUBReaderState(book: book, store: store)
        state.open()

        state.seekToGlobalProgress(0.375)
        XCTAssertEqual(state.currentChapterIndex, 1)
        XCTAssertEqual(state.chapterProgressFraction, 0.5, accuracy: 0.001)
        XCTAssertFalse(state.pendingChapterLoadStartsAtEnd)

        state.goToPreviousChapter()
        XCTAssertEqual(state.currentChapterIndex, 0)
        XCTAssertEqual(state.chapterProgressFraction, 1.0, accuracy: 0.001)
        XCTAssertTrue(state.pendingChapterLoadStartsAtEnd)

        state.updateChapterPagination(pageIndex: 3, pageCount: 4, progressFraction: 1.0)
        XCTAssertFalse(state.pendingChapterLoadStartsAtEnd)
        XCTAssertEqual(state.currentPageInChapter, 3)
        XCTAssertEqual(state.totalPagesInChapter, 4)

        state.seekToGlobalProgress(1.0)
        XCTAssertEqual(state.currentChapterIndex, 3)
        XCTAssertEqual(state.chapterProgressFraction, 1.0, accuracy: 0.001)
        XCTAssertTrue(state.pendingChapterLoadStartsAtEnd)

        state.closeSession()

        // Failure case sets localized French error message without persisting
        var didPersist = false
        let failingState = EPUBReaderState(
            bookID: UUID(),
            bookTitle: "EPUB Corrompu",
            chapterCount: 2,
            openSession: { _ in throw VaultError.corruptedEncryptedData },
            persistBookState: { _, _, _, _, _, _ in didPersist = true },
            persistPreferences: { _, _, _, _, _ in }
        )
        failingState.open()
        XCTAssertNil(failingState.session)
        XCTAssertEqual(failingState.errorMessage, VaultError.corruptedEncryptedData.localizedDescription)
        XCTAssertFalse(didPersist)
    }

    // MARK: - 6. Status Preservation, Metadata Sync, Open-Book Deletion Safety & Pinch State

    @MainActor
    func testOpeningPausedOrToReadBookPreservesStatusUntilPositionAdvances() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "Statut Préservé", chapterCount: 3),
                fileExtension: "epub"
            )
        )

        // Mark book as paused at chapter 1
        store.updateProgress(for: book.id, chapterIndex: 1, chapterProgress: 0.30)
        store.setStatus(.paused, for: book.id)
        let pausedBook = try XCTUnwrap(store.books.first { $0.id == book.id })
        XCTAssertEqual(pausedBook.status, .paused)

        // Opening, receiving initial layout report, changing theme, and closing MUST keep .paused
        let state = EPUBReaderState(book: pausedBook, store: store)
        state.open()
        state.updateChapterPagination(
            pageIndex: 1,
            pageCount: 4,
            progressFraction: 0.33,
            persist: false,
            didAdvancePosition: false
        )
        state.setTheme(.sepia)
        state.closeSession()

        XCTAssertEqual(store.books.first { $0.id == book.id }?.status, .paused)

        // Reopening and actually navigating advances position -> flips status to .reading
        let reopened = EPUBReaderState(book: try XCTUnwrap(store.books.first { $0.id == book.id }), store: store)
        reopened.open()
        XCTAssertEqual(store.books.first { $0.id == book.id }?.status, .paused)

        reopened.goToNextChapter()
        XCTAssertEqual(store.books.first { $0.id == book.id }?.status, .reading)

        reopened.updateChapterPagination(
            pageIndex: 3,
            pageCount: 4,
            progressFraction: 1.0,
            persist: true,
            didAdvancePosition: true
        )
        XCTAssertEqual(store.books.first { $0.id == book.id }?.status, .finished)
        reopened.closeSession()
    }

    @MainActor
    func testSyncMetadataUpdatesTitleAndAuthorAndIgnoresMismatchedBook() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "Titre Initial", author: "Auteur Initial", chapterCount: 2),
                fileExtension: "epub"
            )
        )

        let state = EPUBReaderState(book: book, store: store)
        XCTAssertEqual(state.bookTitle, "Titre Initial")
        XCTAssertEqual(state.bookAuthor, "Auteur Initial")

        var renamed = book
        renamed.title = "Nouveau Titre"
        renamed.author = "Nouvel Auteur"
        state.syncMetadata(from: renamed)
        XCTAssertEqual(state.bookTitle, "Nouveau Titre")
        XCTAssertEqual(state.bookAuthor, "Nouvel Auteur")

        let unrelatedBook = Book(
            id: UUID(),
            title: "Autre Livre",
            author: "Autre Auteur",
            sha256: "abc",
            fileSizeBytes: 128,
            format: .epub,
            pageCount: 1
        )
        state.syncMetadata(from: unrelatedBook)
        XCTAssertEqual(state.bookTitle, "Nouveau Titre")
        XCTAssertEqual(state.bookAuthor, "Nouvel Auteur")
    }

    @MainActor
    func testDidDeleteCurrentBookSkipsPersistenceOnCloseSession() throws {
        let epubData = EPUBTestFixture.makeEPUB(title: "À Supprimer", chapterCount: 2)
        let bookID = UUID()
        var persistCallCount = 0

        let state = EPUBReaderState(
            bookID: bookID,
            bookTitle: "À Supprimer",
            chapterCount: 2,
            openSession: { id in try DecryptedEPUBSession(bookID: id, data: epubData) },
            persistBookState: { _, _, _, _, _, _ in persistCallCount += 1 },
            persistPreferences: { _, _, _, _, _ in }
        )

        state.open()
        XCTAssertEqual(persistCallCount, 1)

        state.didDeleteCurrentBook = true
        state.persistReadingState()
        state.handleScenePhaseBackground()
        state.closeSession()

        // No additional persistence calls occurred after deletion flag was set
        XCTAssertEqual(persistCallCount, 1)
        XCTAssertNil(state.session)
    }

    @MainActor
    func testPinchFontResizeStateTransitionsAndDoubleTapEdgeTapBehavior() throws {
        let suiteName = "com.galactl.liseuse.tests.epub-state-pinch-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let epubData = EPUBTestFixture.makeEPUB(title: "Gestes EPUB", chapterCount: 3)
        var persistedFontSizes: [Double] = []

        let state = EPUBReaderState(
            bookID: UUID(),
            bookTitle: "Gestes EPUB",
            chapterCount: 3,
            fontSizePoints: 18.0,
            userDefaults: defaults,
            openSession: { id in try DecryptedEPUBSession(bookID: id, data: epubData) },
            persistBookState: { _, _, _, _, _, _ in },
            persistPreferences: { _, _, fontSizePoints, _, _ in
                persistedFontSizes.append(fontSizePoints)
            }
        )

        state.open()
        XCTAssertTrue(state.isPinchFontResizeEnabled)
        XCTAssertFalse(state.isPinchingFontSize)
        XCTAssertNil(state.pinchPreviewFontSizePoints)

        state.setPinchFontResizeEnabled(false)
        XCTAssertFalse(state.isPinchFontResizeEnabled)
        XCTAssertFalse(EPUBPinchFontResizePolicy.isEnabled(in: defaults))

        state.setPinchFontResizeEnabled(true)
        XCTAssertTrue(state.isPinchFontResizeEnabled)

        // Pinch gesture live preview -> final commit persists to preferences
        state.beginPinchFontResize()
        XCTAssertTrue(state.isPinchingFontSize)
        XCTAssertEqual(state.pinchPreviewFontSizePoints ?? -1, 18.0, accuracy: 0.001)
        XCTAssertTrue(persistedFontSizes.isEmpty)

        state.updatePinchFontResize(to: 21.5)
        XCTAssertEqual(state.fontSizePoints, 21.5, accuracy: 0.001)
        XCTAssertEqual(state.pinchPreviewFontSizePoints ?? -1, 21.5, accuracy: 0.001)
        XCTAssertTrue(persistedFontSizes.isEmpty)

        state.endPinchFontResize()
        XCTAssertFalse(state.isPinchingFontSize)
        XCTAssertNil(state.pinchPreviewFontSizePoints)
        XCTAssertEqual(state.fontSizePoints, 21.5, accuracy: 0.001)
        XCTAssertEqual(persistedFontSizes, [21.5])

        // Double tap toggles HUD; single center tap is strict no-op; edge taps turn page & hide HUD
        let displayPrefs = ReadingDisplayPreferencesStore(userDefaults: defaults)
        XCTAssertFalse(state.isHUDVisible)
        XCTAssertTrue(displayPrefs.shouldShowDoubleTapHint(isScreenshotMode: false, isHUDVisible: state.isHUDVisible))
        state.handleDoubleTap()
        XCTAssertTrue(state.isHUDVisible)
        XCTAssertFalse(displayPrefs.shouldShowDoubleTapHint(isScreenshotMode: false, isHUDVisible: state.isHUDVisible))

        let handledCenter = state.handleEdgeTap(zone: .toggleHUD)
        XCTAssertFalse(handledCenter)
        XCTAssertTrue(state.isHUDVisible)
        XCTAssertEqual(state.currentChapterIndex, 0)

        let handledNext = state.handleEdgeTap(zone: .nextPage)
        XCTAssertTrue(handledNext)
        XCTAssertFalse(state.isHUDVisible)
        XCTAssertEqual(state.currentChapterIndex, 1)

        state.handleDoubleTap()
        XCTAssertTrue(state.isHUDVisible)
        let handledPrev = state.handleEdgeTap(zone: .previousPage)
        XCTAssertTrue(handledPrev)
        XCTAssertFalse(state.isHUDVisible)
        XCTAssertEqual(state.currentChapterIndex, 0)

        state.closeSession()
    }

    // MARK: - 7. Fast Tap Integration & Snappy Transitions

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
    func testFastTapConstantsAndSnappyEPUBTransitionDuration() {
        XCTAssertEqual(FastReaderTapConstants.doubleTapWindow, 0.25, accuracy: 0.0001)
        XCTAssertEqual(FastReaderTapConstants.maxDoubleTapDistance, 44, accuracy: 0.0001)
        XCTAssertEqual(EPUBPageWebView.pageTurnTransitionDuration, 0.09, accuracy: 0.0001)
        XCTAssertEqual(
            ReaderCenterTapHintPill.hintText,
            "Touchez le centre pour afficher les menus"
        )
    }

    @MainActor
    func testFastTapResolverWithEPUBReaderStateInstantEdgeTurnsAndCenterHUDToggle() throws {
        let epubData = EPUBTestFixture.makeEPUB(title: "Tap Rapide EPUB", chapterCount: 5)
        let state = EPUBReaderState(
            bookID: UUID(),
            bookTitle: "Tap Rapide EPUB",
            chapterCount: 5,
            openSession: { id in try DecryptedEPUBSession(bookID: id, data: epubData) },
            persistBookState: { _, _, _, _, _, _ in },
            persistPreferences: { _, _, _, _, _ in }
        )

        state.open()
        state.goToChapter(1, progressFraction: 0.0)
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
                isZoomed: false
            ) { action in
                switch action {
                case .toggleHUD:
                    state.handleDoubleTap()
                case .previousPage:
                    state.handleEdgeTap(zone: .previousPage)
                case .nextPage:
                    state.handleEdgeTap(zone: .nextPage)
                case .none:
                    break
                }
            }
        }

        // Rapid consecutive right-edge taps advance chapters immediately at 0 ms (never hijacked as HUD)
        dispatchTap(CGPoint(x: 360, y: 200))
        XCTAssertEqual(state.currentChapterIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        scheduler.advance(by: 0.05)
        dispatchTap(CGPoint(x: 360, y: 200))
        XCTAssertEqual(state.currentChapterIndex, 3)
        XCTAssertFalse(state.isHUDVisible)

        // Left-edge single tap turns previous chapter immediately at 0 ms
        dispatchTap(CGPoint(x: 1, y: 0))
        XCTAssertEqual(state.currentChapterIndex, 2)
        XCTAssertFalse(state.isHUDVisible)

        // Center single tap immediately toggles HUD (0 ms latency) and absorbs rapid 2nd tap within 250 ms
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertTrue(state.isHUDVisible)
        XCTAssertEqual(state.currentChapterIndex, 2)

        scheduler.advance(by: 0.15)
        dispatchTap(CGPoint(x: 205, y: 205))
        XCTAssertTrue(state.isHUDVisible)

        // Center single tap after > 250 ms toggles HUD off
        scheduler.advance(by: 0.26)
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertFalse(state.isHUDVisible)

        // Left-edge tap while HUD is open hides HUD and turns page immediately at 0 ms
        scheduler.advance(by: 0.26)
        dispatchTap(CGPoint(x: 200, y: 200))
        XCTAssertTrue(state.isHUDVisible)
        dispatchTap(CGPoint(x: 1, y: 0))
        XCTAssertEqual(state.currentChapterIndex, 1)
        XCTAssertFalse(state.isHUDVisible)

        state.closeSession()
    }

    @MainActor
    func testAsyncEPUBOpenLazyWordCountsAndPerSessionAdjacentChapterCache() async throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)
        let epubData = EPUBTestFixture.makeEPUB(
            title: "Ouverture Asynchrone EPUB",
            author: "Clara Dev",
            chapterCount: 4,
            compressionMethod: 8,
            includeCover: true
        )
        let book = try XCTUnwrap(store.importData(epubData, fileExtension: "epub"))

        let state = EPUBReaderState(book: book, store: store)
        state.openAsync()
        await state.waitForOpenCompletion()

        let session = try XCTUnwrap(state.session)
        XCTAssertNil(state.errorMessage)
        XCTAssertEqual(state.chapterCount, 4)

        // Lazy word counts populate asynchronously off MainActor
        await state.waitForWordCountsCompletion()
        XCTAssertEqual(state.chapterWordCounts.count, 4)
        XCTAssertTrue(state.chapterWordCounts.allSatisfy { $0 > 0 })
        XCTAssertNotNil(state.readingETAEstimate(book: book, readingSessions: []))

        // Adjacent chapter prefetch populates per-session cache off MainActor and wipes on close
        let typography = state.typographySettings(twoColumns: false)
        let handler = EPUBURLSchemeHandler(session: session, typography: typography)
        handler.prefetchAdjacentChapters(around: 1)

        let deadline = Date().addingTimeInterval(2.0)
        while session.preparedChapterCacheCount < 2 && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertGreaterThanOrEqual(session.preparedChapterCacheCount, 2)

        let chapters = try XCTUnwrap(session.package?.chapters)
        XCTAssertNotNil(
            session.cachedPreparedChapter(at: chapters[2].archivePath, typography: typography)
        )
        XCTAssertNotNil(
            session.cachedPreparedChapter(at: chapters[0].archivePath, typography: typography)
        )

        state.closeSession()
        XCTAssertTrue(session.isClosed)
        XCTAssertEqual(session.preparedChapterCacheCount, 0)
    }

    // MARK: - 8. Jump-Back History Integration

    @MainActor
    func testEPUBReaderStateJumpHistoryRecordsReturnsAndAutoClearsOnSequentialTurns() throws {
        let epubData = EPUBTestFixture.makeEPUB(title: "Historique Sauts EPUB", chapterCount: 5)
        let state = EPUBReaderState(
            bookID: UUID(),
            bookTitle: "Historique Sauts EPUB",
            chapterCount: 5,
            openSession: { id in try DecryptedEPUBSession(bookID: id, data: epubData) },
            persistBookState: { _, _, _, _, _, _ in },
            persistPreferences: { _, _, _, _, _ in }
        )

        state.open()
        state.goToChapter(1, progressFraction: 0.42)
        XCTAssertNil(state.jumpReturnPoint)

        // Outline jump records chapter 1 @ 0.42 with authentic chapter title
        state.goToOutlineDestination(chapterIndex: 4, fragment: "sec-1")
        XCTAssertEqual(state.currentChapterIndex, 4)
        XCTAssertEqual(
            state.jumpReturnPoint?.origin,
            .epub(chapterIndex: 1, chapterProgressFraction: 0.42, chapterTitle: "Chapitre 2")
        )
        XCTAssertEqual(state.jumpReturnPoint?.buttonLabel, "Revenir à Chapitre 2")

        // Chained search jump preserves original chapter 1 @ 0.42 anchor
        state.jumpToSearchResult(chapterIndex: 3, occurrenceIndexInChapter: 0, query: "test")
        XCTAssertEqual(state.currentChapterIndex, 3)
        XCTAssertEqual(
            state.jumpReturnPoint?.origin,
            .epub(chapterIndex: 1, chapterProgressFraction: 0.42, chapterTitle: "Chapitre 2")
        )

        // Returning restores exact chapter and progress fraction and clears pill
        state.returnToPreviousJumpPosition()
        XCTAssertEqual(state.currentChapterIndex, 1)
        XCTAssertEqual(state.chapterProgressFraction, 0.42, accuracy: 0.0001)
        XCTAssertNil(state.jumpReturnPoint)

        // Scrubber seek records jump return point; 2 sequential page turns auto-clear it
        state.seekToGlobalProgress(0.85)
        XCTAssertEqual(state.currentChapterIndex, 4)
        XCTAssertEqual(
            state.jumpReturnPoint?.origin,
            .epub(chapterIndex: 1, chapterProgressFraction: 0.42, chapterTitle: "Chapitre 2")
        )

        state.recordSequentialPageTurn()
        XCTAssertNotNil(state.jumpReturnPoint)

        state.goToPreviousChapter()
        XCTAssertNil(state.jumpReturnPoint)

        // Manual dismiss clears return point
        state.recordJumpReturnPoint(toChapterIndex: 0, progressFraction: 0.0)
        XCTAssertNotNil(state.jumpReturnPoint)
        state.dismissJumpReturnPoint()
        XCTAssertNil(state.jumpReturnPoint)

        state.closeSession()
    }
}
