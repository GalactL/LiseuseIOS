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
        XCTAssertEqual(startMetrics.chapterPageText, "Page 1 / 5")
        XCTAssertEqual(startMetrics.percentageText, "0 %")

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
        XCTAssertEqual(store.books.first { $0.id == importedBook.id }?.status, .reading)

        // Navigate to chapter 1 at progress 0.45 and customize theme + typography
        state.goToChapter(1, progressFraction: 0.45)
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
            persistBookState: { _, _, _, _, _ in didPersist = true },
            persistPreferences: { _, _, _, _, _ in }
        )
        failingState.open()
        XCTAssertNil(failingState.session)
        XCTAssertEqual(failingState.errorMessage, VaultError.corruptedEncryptedData.localizedDescription)
        XCTAssertFalse(didPersist)
    }
}
