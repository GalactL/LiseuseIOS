import Foundation
import XCTest
@testable import Liseuse

final class LibraryModelsTests: XCTestCase {
    func testReadingStatusCasesRawValuesAndFrenchDisplayNames() throws {
        XCTAssertEqual(ReadingStatus.allCases, [.toRead, .reading, .finished])

        XCTAssertEqual(ReadingStatus.toRead.rawValue, "toRead")
        XCTAssertEqual(ReadingStatus.toRead.id, "toRead")
        XCTAssertEqual(ReadingStatus.toRead.displayName, "À lire")

        XCTAssertEqual(ReadingStatus.reading.rawValue, "reading")
        XCTAssertEqual(ReadingStatus.reading.id, "reading")
        XCTAssertEqual(ReadingStatus.reading.displayName, "En cours")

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
}
