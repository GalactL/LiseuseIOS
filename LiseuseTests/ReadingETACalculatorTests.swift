import Foundation
import XCTest
@testable import Liseuse

final class ReadingETACalculatorTests: XCTestCase {
    private func makeBook(format: BookFormat, pageCount: Int) -> Book {
        Book(
            id: UUID(),
            title: "Le Tour du monde en quatre-vingts jours",
            author: "Jules Verne",
            sha256: String(repeating: "a", count: 64),
            fileSizeBytes: 512_000,
            format: format,
            pageCount: pageCount
        )
    }

    private func makeSession(bookID: UUID, duration: TimeInterval) -> ReadingSession {
        let now = Date()
        return ReadingSession(
            bookID: bookID,
            startedAt: now.addingTimeInterval(-max(0, duration.isFinite ? duration : 0)),
            endedAt: now,
            activeDurationSeconds: duration
        )
    }

    // MARK: - Footer Display Mode & Formatting

    func testFooterDisplayModeCycleNamesAndCodable() throws {
        XCTAssertEqual(
            ReaderFooterDisplayMode.allCases,
            [.chapterTimeRemaining, .bookTimeRemaining, .progress, .hidden]
        )

        XCTAssertEqual(ReaderFooterDisplayMode.chapterTimeRemaining.displayName, "Temps restant (chapitre)")
        XCTAssertEqual(ReaderFooterDisplayMode.bookTimeRemaining.displayName, "Temps restant (livre)")
        XCTAssertEqual(ReaderFooterDisplayMode.progress.displayName, "Pourcentage")
        XCTAssertEqual(ReaderFooterDisplayMode.hidden.displayName, "Masqué")

        XCTAssertEqual(ReaderFooterDisplayMode.chapterTimeRemaining.shortDisplayName, "Chapitre")
        XCTAssertEqual(ReaderFooterDisplayMode.bookTimeRemaining.shortDisplayName, "Livre")
        XCTAssertEqual(ReaderFooterDisplayMode.progress.shortDisplayName, "%")
        XCTAssertEqual(ReaderFooterDisplayMode.hidden.shortDisplayName, "Masqué")

        XCTAssertEqual(ReaderFooterDisplayMode.chapterTimeRemaining.nextCycledMode, .bookTimeRemaining)
        XCTAssertEqual(ReaderFooterDisplayMode.bookTimeRemaining.nextCycledMode, .progress)
        XCTAssertEqual(ReaderFooterDisplayMode.progress.nextCycledMode, .hidden)
        XCTAssertEqual(ReaderFooterDisplayMode.hidden.nextCycledMode, .chapterTimeRemaining)

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for mode in ReaderFooterDisplayMode.allCases {
            XCTAssertEqual(mode.id, mode.rawValue)
            let data = try encoder.encode(mode)
            let decoded = try decoder.decode(ReaderFooterDisplayMode.self, from: data)
            XCTAssertEqual(decoded, mode)
        }
    }

    func testFormatRemainingDurationBoundariesAndProperties() {
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(-10), "< 1 min")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(.nan), "< 1 min")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(.infinity), "< 1 min")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(0), "< 1 min")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(59.9), "< 1 min")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(60), "~1 min")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(89), "~1 min")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(720), "~12 min")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(3569), "~59 min")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(3570), "~1 h")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(3600), "~1 h")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(3900), "~1 h 05")
        XCTAssertEqual(ReadingETAEstimate.formatRemainingDuration(5100), "~1 h 25")

        let estimate = ReadingETAEstimate(
            chapterRemainingSeconds: 720,
            bookRemainingSeconds: 5100,
            effectiveWordsPerMinute: 220,
            effectiveSecondsPerPage: nil
        )
        XCTAssertEqual(estimate.formattedChapterRemaining, "~12 min dans le chapitre")
        XCTAssertEqual(estimate.formattedBookRemaining, "~1 h 25 dans le livre")
        XCTAssertEqual(estimate.compactChapterRemaining, "~12 min")
        XCTAssertEqual(estimate.compactBookRemaining, "~1 h 25")
    }

    func testWordCountInPlainText() {
        XCTAssertEqual(ReadingETACalculator.wordCount(inPlainText: ""), 0)
        XCTAssertEqual(ReadingETACalculator.wordCount(inPlainText: "   \n\t  "), 0)
        XCTAssertEqual(
            ReadingETACalculator.wordCount(inPlainText: "Phileas Fogg habitait au numéro 7,\nSaville-row."),
            7
        )
    }

    // MARK: - EPUB Estimation

    func testEPUBFallbackWordsPerMinuteAndChapterVsBookRemaining() {
        let book = makeBook(format: .epub, pageCount: 3)
        let chapters = [1100, 2200, 1100]

        let estimate = ReadingETACalculator.estimateEPUB(
            chapterWordCounts: chapters,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.5,
            recentSessions: [],
            book: book
        )

        XCTAssertEqual(estimate.effectiveWordsPerMinute ?? 0, 220.0, accuracy: 0.001)
        XCTAssertNil(estimate.effectiveSecondsPerPage)
        // Chapter remaining: 550 words @ 220 WPM = 150s
        XCTAssertEqual(estimate.chapterRemainingSeconds ?? -1, 150.0, accuracy: 0.01)
        // Book remaining: 550 + 2200 + 1100 = 3850 words @ 220 WPM = 1050s
        XCTAssertEqual(estimate.bookRemainingSeconds ?? -1, 1050.0, accuracy: 0.01)
    }

    func testEPUBBlendsObservedReadingPaceAndReachesFullConfidence() {
        let book = makeBook(format: .epub, pageCount: 3)
        let otherBookID = UUID()
        let chapters = [1000, 1000, 1000]

        // totalWordsRead = 1000 + 500 = 1500 words; validDuration = 300s (5 min) => observed = 300 WPM
        // weight = 300 / 900 = 1/3 => effectiveWPM = 220 * (2/3) + 300 * (1/3) = 246.6667
        let sessions = [
            makeSession(bookID: book.id, duration: 150.0),
            makeSession(bookID: book.id, duration: 150.0),
            makeSession(bookID: book.id, duration: 10.0), // below minValidSessionDurationSeconds (30s) -> ignored
            makeSession(bookID: otherBookID, duration: 600.0) // different book -> ignored
        ]

        let blended = ReadingETACalculator.estimateEPUB(
            chapterWordCounts: chapters,
            currentChapterIndex: 1,
            chapterProgressFraction: 0.5,
            recentSessions: sessions,
            book: book
        )

        let expectedWPM = 220.0 * (2.0 / 3.0) + 300.0 * (1.0 / 3.0)
        XCTAssertEqual(blended.effectiveWordsPerMinute ?? 0, expectedWPM, accuracy: 0.01)
        XCTAssertEqual(blended.chapterRemainingSeconds ?? -1, (500.0 / expectedWPM) * 60.0, accuracy: 0.05)
        XCTAssertEqual(blended.bookRemainingSeconds ?? -1, (1500.0 / expectedWPM) * 60.0, accuracy: 0.05)

        // Full confidence (>= 900s): 4500 words in 900s => 300 WPM, weight = 1.0
        let longBook = makeBook(format: .epub, pageCount: 2)
        let fullConfidence = ReadingETACalculator.estimateEPUB(
            chapterWordCounts: [4500, 1500],
            currentChapterIndex: 1,
            chapterProgressFraction: 0.0,
            recentSessions: [makeSession(bookID: longBook.id, duration: 900.0)],
            book: longBook
        )
        XCTAssertEqual(fullConfidence.effectiveWordsPerMinute ?? 0, 300.0, accuracy: 0.001)
        XCTAssertEqual(fullConfidence.chapterRemainingSeconds ?? -1, 300.0, accuracy: 0.01)
        XCTAssertEqual(fullConfidence.bookRemainingSeconds ?? -1, 300.0, accuracy: 0.01)
    }

    func testEPUBFiltersOutlierPausesRapidFlippingAndEdgeCases() {
        let book = makeBook(format: .epub, pageCount: 2)

        // Long pause outlier: 300 words in 600s => 30 WPM (< 90) -> falls back to default 220 WPM
        let slowEstimate = ReadingETACalculator.estimateEPUB(
            chapterWordCounts: [600, 600],
            currentChapterIndex: 0,
            chapterProgressFraction: 0.5,
            recentSessions: [makeSession(bookID: book.id, duration: 600.0)],
            book: book
        )
        XCTAssertEqual(slowEstimate.effectiveWordsPerMinute ?? 0, 220.0, accuracy: 0.001)

        // Rapid flip outlier: 4000 words in 180s => 1333 WPM (> 600) -> falls back to default 220 WPM
        let fastEstimate = ReadingETACalculator.estimateEPUB(
            chapterWordCounts: [4000, 1000],
            currentChapterIndex: 1,
            chapterProgressFraction: 0.0,
            recentSessions: [makeSession(bookID: book.id, duration: 180.0)],
            book: book
        )
        XCTAssertEqual(fastEstimate.effectiveWordsPerMinute ?? 0, 220.0, accuracy: 0.001)

        // Empty / all-zero chapters
        let emptyEstimate = ReadingETACalculator.estimateEPUB(
            chapterWordCounts: [],
            currentChapterIndex: 0,
            chapterProgressFraction: 0.5,
            recentSessions: [],
            book: book
        )
        XCTAssertNil(emptyEstimate.chapterRemainingSeconds)
        XCTAssertNil(emptyEstimate.bookRemainingSeconds)
        XCTAssertEqual(emptyEstimate.effectiveWordsPerMinute ?? 0, 220.0, accuracy: 0.001)

        let zeroWordsEstimate = ReadingETACalculator.estimateEPUB(
            chapterWordCounts: [0, -50],
            currentChapterIndex: 0,
            chapterProgressFraction: 0.5,
            recentSessions: [],
            book: book
        )
        XCTAssertNil(zeroWordsEstimate.chapterRemainingSeconds)
        XCTAssertNil(zeroWordsEstimate.bookRemainingSeconds)

        // NaN progress clamped to 0.0; end-of-book clamped to 0 remaining seconds
        let nanEstimate = ReadingETACalculator.estimateEPUB(
            chapterWordCounts: [220, 220],
            currentChapterIndex: -3,
            chapterProgressFraction: .nan,
            recentSessions: [],
            book: book
        )
        XCTAssertEqual(nanEstimate.chapterRemainingSeconds ?? -1, 60.0, accuracy: 0.01)
        XCTAssertEqual(nanEstimate.bookRemainingSeconds ?? -1, 120.0, accuracy: 0.01)

        let endOfBook = ReadingETACalculator.estimateEPUB(
            chapterWordCounts: [220, 220],
            currentChapterIndex: 99,
            chapterProgressFraction: 1.5,
            recentSessions: [],
            book: book
        )
        XCTAssertEqual(endOfBook.chapterRemainingSeconds ?? -1, 0.0, accuracy: 0.001)
        XCTAssertEqual(endOfBook.bookRemainingSeconds ?? -1, 0.0, accuracy: 0.001)
        XCTAssertEqual(endOfBook.compactBookRemaining, "< 1 min")
    }

    // MARK: - PDF Estimation

    func testPDFFallbackBlendedPaceOutlineChaptersAndEdgeCases() {
        let book = makeBook(format: .pdf, pageCount: 40)

        // Without outline -> chapterRemainingSeconds is nil
        let noOutline = ReadingETACalculator.estimatePDF(
            currentPageIndex: 5,
            pageCount: 40,
            outlineItems: [],
            recentSessions: [],
            book: book
        )
        XCTAssertNil(noOutline.chapterRemainingSeconds)
        XCTAssertEqual(noOutline.bookRemainingSeconds ?? -1, 34.0 * 90.0, accuracy: 0.01)
        XCTAssertEqual(noOutline.effectiveSecondsPerPage ?? 0, 90.0, accuracy: 0.001)
        XCTAssertNil(noOutline.effectiveWordsPerMinute)

        // Single-chapter outline -> still nil chapter estimate
        let singleOutline = [
            ReaderOutlineItem(id: "c1", title: "Unique", level: 0, destination: .pdfPage(0))
        ]
        let singleOutlineEstimate = ReadingETACalculator.estimatePDF(
            currentPageIndex: 5,
            pageCount: 40,
            outlineItems: singleOutline,
            recentSessions: [],
            book: book
        )
        XCTAssertNil(singleOutlineEstimate.chapterRemainingSeconds)

        // Multi-chapter outline (>= 2 chapters): starts at pages 0, 10, 25
        let multiOutline = [
            ReaderOutlineItem(id: "c1", title: "Chapitre 1", level: 0, destination: .pdfPage(0)),
            ReaderOutlineItem(id: "c2", title: "Chapitre 2", level: 0, destination: .pdfPage(10)),
            ReaderOutlineItem(id: "c3", title: "Chapitre 3", level: 0, destination: .pdfPage(25))
        ]

        // Mid chapter 1 (page 4): next chapter at 10 => 6 chapter pages, 35 book pages
        let midCh1 = ReadingETACalculator.estimatePDF(
            currentPageIndex: 4,
            pageCount: 40,
            outlineItems: multiOutline,
            recentSessions: [],
            book: book
        )
        XCTAssertEqual(midCh1.chapterRemainingSeconds ?? -1, 6.0 * 90.0, accuracy: 0.01)
        XCTAssertEqual(midCh1.bookRemainingSeconds ?? -1, 35.0 * 90.0, accuracy: 0.01)

        // Final chapter (page 30): boundary is last page 39 => 9 chapter pages, 9 book pages
        let finalCh = ReadingETACalculator.estimatePDF(
            currentPageIndex: 30,
            pageCount: 40,
            outlineItems: multiOutline,
            recentSessions: [],
            book: book
        )
        XCTAssertEqual(finalCh.chapterRemainingSeconds ?? -1, 9.0 * 90.0, accuracy: 0.01)
        XCTAssertEqual(finalCh.bookRemainingSeconds ?? -1, 9.0 * 90.0, accuracy: 0.01)

        // Session-blended SPP: 6 pages read in 360s => observed = 60 s/page; weight = 0.4 => 78 s/page
        let blendedPDF = ReadingETACalculator.estimatePDF(
            currentPageIndex: 6,
            pageCount: 40,
            outlineItems: multiOutline,
            recentSessions: [makeSession(bookID: book.id, duration: 360.0)],
            book: book
        )
        XCTAssertEqual(blendedPDF.effectiveSecondsPerPage ?? 0, 78.0, accuracy: 0.01)
        XCTAssertEqual(blendedPDF.chapterRemainingSeconds ?? -1, 4.0 * 78.0, accuracy: 0.05)
        XCTAssertEqual(blendedPDF.bookRemainingSeconds ?? -1, 33.0 * 78.0, accuracy: 0.05)

        // Outlier SPP rejected (> 420 s/page or < 15 s/page)
        let slowPDF = ReadingETACalculator.estimatePDF(
            currentPageIndex: 2,
            pageCount: 40,
            outlineItems: [],
            recentSessions: [makeSession(bookID: book.id, duration: 1200.0)], // 600 s/page
            book: book
        )
        XCTAssertEqual(slowPDF.effectiveSecondsPerPage ?? 0, 90.0, accuracy: 0.001)

        let fastPDF = ReadingETACalculator.estimatePDF(
            currentPageIndex: 20,
            pageCount: 40,
            outlineItems: [],
            recentSessions: [makeSession(bookID: book.id, duration: 180.0)], // 9 s/page
            book: book
        )
        XCTAssertEqual(fastPDF.effectiveSecondsPerPage ?? 0, 90.0, accuracy: 0.001)

        // Zero page count & end-of-book
        let zeroPages = ReadingETACalculator.estimatePDF(
            currentPageIndex: 0,
            pageCount: 0,
            outlineItems: [],
            recentSessions: [],
            book: book
        )
        XCTAssertNil(zeroPages.chapterRemainingSeconds)
        XCTAssertNil(zeroPages.bookRemainingSeconds)
        XCTAssertEqual(zeroPages.effectiveSecondsPerPage ?? 0, 90.0, accuracy: 0.001)

        let lastPage = ReadingETACalculator.estimatePDF(
            currentPageIndex: 99,
            pageCount: 40,
            outlineItems: multiOutline,
            recentSessions: [],
            book: book
        )
        XCTAssertEqual(lastPage.chapterRemainingSeconds ?? -1, 0.0, accuracy: 0.001)
        XCTAssertEqual(lastPage.bookRemainingSeconds ?? -1, 0.0, accuracy: 0.001)
    }
}
