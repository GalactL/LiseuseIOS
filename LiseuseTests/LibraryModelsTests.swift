import Foundation
import XCTest
@testable import Liseuse

final class LibraryModelsTests: XCTestCase {
    func testReadingStatusCasesRawValuesAndFrenchDisplayNames() throws {
        XCTAssertEqual(ReadingStatus.allCases, [.toRead, .reading, .paused, .finished])

        XCTAssertEqual(ReadingStatus.toRead.rawValue, "toRead")
        XCTAssertEqual(ReadingStatus.toRead.id, "toRead")
        XCTAssertEqual(ReadingStatus.toRead.displayName, "À lire")

        XCTAssertEqual(ReadingStatus.reading.rawValue, "reading")
        XCTAssertEqual(ReadingStatus.reading.id, "reading")
        XCTAssertEqual(ReadingStatus.reading.displayName, "En cours")

        XCTAssertEqual(ReadingStatus.paused.rawValue, "paused")
        XCTAssertEqual(ReadingStatus.paused.id, "paused")
        XCTAssertEqual(ReadingStatus.paused.displayName, "En pause")

        XCTAssertEqual(ReadingStatus.finished.rawValue, "finished")
        XCTAssertEqual(ReadingStatus.finished.id, "finished")
        XCTAssertEqual(ReadingStatus.finished.displayName, "Terminé")

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for status in ReadingStatus.allCases {
            let data = try encoder.encode(status)
            let decoded = try decoder.decode(ReadingStatus.self, from: data)
            XCTAssertEqual(decoded, status)
        }
    }

    func testReadingThemeCodableRoundTrip() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let expectedPairs: [(ReadingTheme, String)] = [
            (.papier, "\"papier\""),
            (.sepia, "\"sepia\""),
            (.nuit, "\"nuit\"")
        ]

        XCTAssertEqual(ReadingTheme.allCases.count, expectedPairs.count)

        for (theme, expectedJSON) in expectedPairs {
            let data = try encoder.encode(theme)
            let jsonString = try XCTUnwrap(String(data: data, encoding: .utf8))
            XCTAssertEqual(jsonString, expectedJSON)

            let decoded = try decoder.decode(ReadingTheme.self, from: data)
            XCTAssertEqual(decoded, theme)
        }

        let invalidData = Data("\"invalidTheme\"".utf8)
        XCTAssertThrowsError(try decoder.decode(ReadingTheme.self, from: invalidData))
    }

    func testLibraryCatalogEmptyDefaults() {
        let catalog = LibraryCatalog.empty
        XCTAssertEqual(LibraryCatalog.currentSchemaVersion, 1)
        XCTAssertEqual(catalog.schemaVersion, 1)
        XCTAssertTrue(catalog.books.isEmpty)
        XCTAssertTrue(catalog.shelves.isEmpty)
        XCTAssertTrue(catalog.bookmarks.isEmpty)
        XCTAssertTrue(catalog.readingSessions.isEmpty)
        XCTAssertTrue(catalog.webSources.isEmpty)
        XCTAssertEqual(catalog.readerPreferences, ReaderPreferences.default)
    }

    func testReaderPreferencesDefaultValues() {
        let prefs = ReaderPreferences.default
        XCTAssertEqual(prefs.theme, .papier)
        XCTAssertEqual(prefs.pageTransition, .slide)
        XCTAssertFalse(prefs.autoCropMargins)
        XCTAssertTrue(prefs.twoPageSpreadOnPadLandscape)
        XCTAssertEqual(prefs.fontFamily, .serif)
        XCTAssertEqual(prefs.fontSizePoints, 18.0, accuracy: 0.0001)
        XCTAssertEqual(prefs.lineSpacing, .normal)

        XCTAssertEqual(PageTransitionStyle.allCases, [.slide, .curl])
        XCTAssertEqual(ReaderFontFamily.allCases, [.serif, .sansSerif, .dyslexic])
        XCTAssertEqual(ReaderLineSpacing.allCases, [.compact, .normal, .relaxed])
    }

    func testBookProgressFractionEdgeCases() {
        let zeroPages = makeBook(pageCount: 0, currentPageIndex: 0, status: .toRead)
        XCTAssertEqual(zeroPages.progressFraction, 0.0, accuracy: 0.0001)

        let zeroPagesFinished = makeBook(pageCount: 0, currentPageIndex: 0, status: .finished)
        XCTAssertEqual(zeroPagesFinished.progressFraction, 0.0, accuracy: 0.0001)

        let negativePages = makeBook(pageCount: -4, currentPageIndex: 2, status: .reading)
        XCTAssertEqual(negativePages.progressFraction, 0.0, accuracy: 0.0001)

        let singlePageStart = makeBook(pageCount: 1, currentPageIndex: 0, status: .toRead)
        XCTAssertEqual(singlePageStart.progressFraction, 0.0, accuracy: 0.0001)

        let singlePageAdvanced = makeBook(pageCount: 1, currentPageIndex: 1, status: .reading)
        XCTAssertEqual(singlePageAdvanced.progressFraction, 1.0, accuracy: 0.0001)

        let singlePageFinished = makeBook(pageCount: 1, currentPageIndex: 0, status: .finished)
        XCTAssertEqual(singlePageFinished.progressFraction, 1.0, accuracy: 0.0001)

        let multiStart = makeBook(pageCount: 5, currentPageIndex: 0, status: .toRead)
        XCTAssertEqual(multiStart.progressFraction, 0.0, accuracy: 0.0001)

        let multiMid = makeBook(pageCount: 5, currentPageIndex: 2, status: .reading)
        XCTAssertEqual(multiMid.progressFraction, 0.5, accuracy: 0.0001)

        let multiEnd = makeBook(pageCount: 5, currentPageIndex: 4, status: .reading)
        XCTAssertEqual(multiEnd.progressFraction, 1.0, accuracy: 0.0001)

        let clampedLow = makeBook(pageCount: 5, currentPageIndex: -3, status: .reading)
        XCTAssertEqual(clampedLow.progressFraction, 0.0, accuracy: 0.0001)

        let clampedHigh = makeBook(pageCount: 5, currentPageIndex: 99, status: .reading)
        XCTAssertEqual(clampedHigh.progressFraction, 1.0, accuracy: 0.0001)

        let finishedOverridesIndex = makeBook(pageCount: 120, currentPageIndex: 10, status: .finished)
        XCTAssertEqual(finishedOverridesIndex.progressFraction, 1.0, accuracy: 0.0001)
    }

    func testLibraryCatalogISO8601JSONRoundTrip() throws {
        let shelfID = UUID()
        let bookID = UUID()
        let bookmarkID = UUID()
        let sessionID = UUID()
        let sourceID = UUID()

        let baseDate = Date(timeIntervalSince1970: 1_735_689_600) // 2025-01-01T00:00:00Z
        let openedDate = Date(timeIntervalSince1970: 1_735_693_200)
        let sessionEndDate = Date(timeIntervalSince1970: 1_735_695_000)

        let shelf = Shelf(
            id: shelfID,
            name: "Essais",
            createdAt: baseDate,
            sortOrder: 2
        )

        let book = Book(
            id: bookID,
            title: "Les Misérables",
            author: "Victor Hugo",
            sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            fileSizeBytes: 4_820_192,
            pageCount: 320,
            currentPageIndex: 42,
            status: .reading,
            isFavorite: true,
            shelfIDs: [shelfID],
            addedAt: baseDate,
            lastOpenedAt: openedDate,
            hasThumbnail: true,
            preferredTheme: .sepia,
            autoCropMargins: true,
            prefersReflowMode: true
        )

        let bookmark = Bookmark(
            id: bookmarkID,
            bookID: bookID,
            pageIndex: 42,
            excerpt: "Chapitre premier",
            createdAt: openedDate
        )

        let session = ReadingSession(
            id: sessionID,
            bookID: bookID,
            startedAt: openedDate,
            endedAt: sessionEndDate,
            activeDurationSeconds: 1_620
        )

        let webSource = WebSource(
            id: sourceID,
            name: "Gallica",
            baseURLString: "https://gallica.bnf.fr",
            allowedHosts: ["gallica.bnf.fr"],
            isEnabled: true,
            isBuiltIn: true,
            createdAt: baseDate
        )

        let customPreferences = ReaderPreferences(
            theme: .nuit,
            pageTransition: .curl,
            autoCropMargins: true,
            twoPageSpreadOnPadLandscape: false,
            fontFamily: .dyslexic,
            fontSizePoints: 22.0,
            lineSpacing: .relaxed
        )

        let original = LibraryCatalog(
            schemaVersion: LibraryCatalog.currentSchemaVersion,
            books: [book],
            shelves: [shelf],
            bookmarks: [bookmark],
            readingSessions: [session],
            webSources: [webSource],
            readerPreferences: customPreferences
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let data = try encoder.encode(original)
        let decoded = try decoder.decode(LibraryCatalog.self, from: data)

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.books.first?.preferredTheme, .sepia)
        XCTAssertEqual(decoded.readerPreferences.theme, .nuit)
        XCTAssertEqual(decoded.readerPreferences.pageTransition, .curl)
        XCTAssertEqual(decoded.readerPreferences.fontFamily, .dyslexic)
        XCTAssertEqual(decoded.readerPreferences.lineSpacing, .relaxed)
    }

    func testBookFormatCodableDisplayNameAndFileExtension() throws {
        XCTAssertEqual(BookFormat.allCases, [.pdf, .epub])

        XCTAssertEqual(BookFormat.pdf.rawValue, "pdf")
        XCTAssertEqual(BookFormat.pdf.id, "pdf")
        XCTAssertEqual(BookFormat.pdf.displayName, "PDF")
        XCTAssertEqual(BookFormat.pdf.fileExtension, "pdf")

        XCTAssertEqual(BookFormat.epub.rawValue, "epub")
        XCTAssertEqual(BookFormat.epub.id, "epub")
        XCTAssertEqual(BookFormat.epub.displayName, "EPUB")
        XCTAssertEqual(BookFormat.epub.fileExtension, "epub")

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for format in BookFormat.allCases {
            let encoded = try encoder.encode(format)
            let decoded = try decoder.decode(BookFormat.self, from: encoded)
            XCTAssertEqual(decoded, format)
        }

        let invalidData = Data("\"mobi\"".utf8)
        XCTAssertThrowsError(try decoder.decode(BookFormat.self, from: invalidData))
    }

    func testBookLegacyIssue2JSONBackwardCompatibilityDecoding() throws {
        let bookID = UUID()
        let shelfID = UUID()
        let legacyJSON = """
        {
          "addedAt": "2025-01-01T00:00:00Z",
          "author": "Victor Hugo",
          "autoCropMargins": true,
          "currentPageIndex": 14,
          "fileSizeBytes": 2048000,
          "hasThumbnail": true,
          "id": "\(bookID.uuidString)",
          "isFavorite": true,
          "lastOpenedAt": "2025-01-02T12:00:00Z",
          "pageCount": 120,
          "preferredTheme": "sepia",
          "prefersReflowMode": false,
          "sha256": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
          "shelfIDs": ["\(shelfID.uuidString)"],
          "status": "reading",
          "title": "Notre-Dame de Paris"
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decoded = try decoder.decode(Book.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.id, bookID)
        XCTAssertEqual(decoded.title, "Notre-Dame de Paris")
        XCTAssertEqual(decoded.author, "Victor Hugo")
        XCTAssertEqual(decoded.format, .pdf)
        XCTAssertEqual(decoded.pageCount, 120)
        XCTAssertEqual(decoded.currentPageIndex, 14)
        XCTAssertEqual(decoded.currentChapterIndex, 0)
        XCTAssertEqual(decoded.chapterProgressFraction, 0.0, accuracy: 0.0001)
        XCTAssertEqual(decoded.status, .reading)
        XCTAssertEqual(decoded.shelfIDs, [shelfID])
        XCTAssertEqual(decoded.preferredTheme, .sepia)

        let epubBook = Book(
            title: "Vingt Mille Lieues sous les mers",
            author: "Jules Verne",
            sha256: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
            fileSizeBytes: 512_000,
            format: .epub,
            pageCount: 24,
            currentChapterIndex: 5,
            chapterProgressFraction: 0.4,
            status: .reading,
            addedAt: Date(timeIntervalSince1970: 1_735_689_600)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let epubData = try encoder.encode(epubBook)
        let decodedEPUB = try decoder.decode(Book.self, from: epubData)
        XCTAssertEqual(decodedEPUB, epubBook)
        XCTAssertEqual(decodedEPUB.format, .epub)
        XCTAssertEqual(decodedEPUB.currentChapterIndex, 5)
        XCTAssertEqual(decodedEPUB.chapterProgressFraction, 0.4, accuracy: 0.0001)
    }

    func testBookProgressFractionForEPUB() {
        let finishedZeroChapters = makeEPUBBook(
            chapterCount: 0,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            status: .finished
        )
        XCTAssertEqual(finishedZeroChapters.progressFraction, 1.0, accuracy: 0.0001)

        let finishedOverridesChapter = makeEPUBBook(
            chapterCount: 10,
            currentChapterIndex: 1,
            chapterProgressFraction: 0.2,
            status: .finished
        )
        XCTAssertEqual(finishedOverridesChapter.progressFraction, 1.0, accuracy: 0.0001)

        let zeroChaptersMid = makeEPUBBook(
            chapterCount: 0,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.35,
            status: .reading
        )
        XCTAssertEqual(zeroChaptersMid.progressFraction, 0.35, accuracy: 0.0001)

        let zeroChaptersClampedLow = makeEPUBBook(
            chapterCount: 0,
            currentChapterIndex: 0,
            chapterProgressFraction: -0.5,
            status: .reading
        )
        XCTAssertEqual(zeroChaptersClampedLow.progressFraction, 0.0, accuracy: 0.0001)

        let zeroChaptersClampedHigh = makeEPUBBook(
            chapterCount: 0,
            currentChapterIndex: 0,
            chapterProgressFraction: 1.7,
            status: .reading
        )
        XCTAssertEqual(zeroChaptersClampedHigh.progressFraction, 1.0, accuracy: 0.0001)

        let start = makeEPUBBook(
            chapterCount: 4,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            status: .toRead
        )
        XCTAssertEqual(start.progressFraction, 0.0, accuracy: 0.0001)

        let mid = makeEPUBBook(
            chapterCount: 4,
            currentChapterIndex: 1,
            chapterProgressFraction: 0.5,
            status: .reading
        )
        XCTAssertEqual(mid.progressFraction, 0.375, accuracy: 0.0001)

        let end = makeEPUBBook(
            chapterCount: 4,
            currentChapterIndex: 3,
            chapterProgressFraction: 1.0,
            status: .reading
        )
        XCTAssertEqual(end.progressFraction, 1.0, accuracy: 0.0001)

        let clampedChapterLow = makeEPUBBook(
            chapterCount: 4,
            currentChapterIndex: -3,
            chapterProgressFraction: 0.5,
            status: .reading
        )
        XCTAssertEqual(clampedChapterLow.progressFraction, 0.125, accuracy: 0.0001)

        let clampedChapterHigh = makeEPUBBook(
            chapterCount: 4,
            currentChapterIndex: 99,
            chapterProgressFraction: 0.5,
            status: .reading
        )
        XCTAssertEqual(clampedChapterHigh.progressFraction, 0.875, accuracy: 0.0001)
    }

    private func makeBook(
        pageCount: Int,
        currentPageIndex: Int,
        status: ReadingStatus
    ) -> Book {
        Book(
            title: "Test PDF",
            sha256: "0000000000000000000000000000000000000000000000000000000000000000",
            fileSizeBytes: 1_024,
            pageCount: pageCount,
            currentPageIndex: currentPageIndex,
            status: status
        )
    }

    private func makeEPUBBook(
        chapterCount: Int,
        currentChapterIndex: Int,
        chapterProgressFraction: Double,
        status: ReadingStatus
    ) -> Book {
        Book(
            title: "Test EPUB",
            sha256: "1111111111111111111111111111111111111111111111111111111111111111",
            fileSizeBytes: 2_048,
            format: .epub,
            pageCount: chapterCount,
            currentChapterIndex: currentChapterIndex,
            chapterProgressFraction: chapterProgressFraction,
            status: status
        )
    }
}
