#if DEBUG
import CryptoKit
import Foundation
import PDFKit
import XCTest
@testable import Liseuse

final class ScreenshotModeTests: XCTestCase {
    private var tempRootDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-screenshot-mode-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: tempRootDirectory,
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        if let tempRootDirectory,
           FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        tempRootDirectory = nil
        try super.tearDownWithError()
    }

    func testLaunchConfigurationReturnsNilForNormalLaunchArguments() {
        XCTAssertNil(
            ScreenshotLaunchConfiguration.from(
                arguments: ["Liseuse"],
                environment: [:]
            )
        )
        XCTAssertNil(
            ScreenshotLaunchConfiguration.from(
                arguments: ["Liseuse", "-LISEUSE_UI_EMPTY_STATE"],
                environment: ["LISEUSE_UI_DEMO_EPUB_PATH": "/tmp/demo.epub"]
            )
        )
    }

    func testLaunchConfigurationParsesModeEmptyStateAndDemoEPUBPath() throws {
        let populated = try XCTUnwrap(
            ScreenshotLaunchConfiguration.from(
                arguments: ["Liseuse", "-LISEUSE_UI_SCREENSHOT_MODE"],
                environment: ["LISEUSE_UI_DEMO_EPUB_PATH": "  /tmp/tour-du-monde.epub  "]
            )
        )
        XCTAssertFalse(populated.isEmptyState)
        XCTAssertEqual(populated.demoEPUBPath, "/tmp/tour-du-monde.epub")

        let empty = try XCTUnwrap(
            ScreenshotLaunchConfiguration.from(
                arguments: ["Liseuse", "-LISEUSE_UI_SCREENSHOT_MODE", "-LISEUSE_UI_EMPTY_STATE"],
                environment: ["LISEUSE_UI_DEMO_EPUB_PATH": "   "]
            )
        )
        XCTAssertTrue(empty.isEmptyState)
        XCTAssertNil(empty.demoEPUBPath)
    }

    func testDebugInMemoryVaultKeyStoreLifecycleAndValidation() throws {
        let keyStore = DebugInMemoryVaultKeyStore()
        XCTAssertNil(try keyStore.loadKey())

        let key = KeychainMasterKeyStore.generateMasterKey()
        try keyStore.saveKey(key)
        let loaded = try XCTUnwrap(try keyStore.loadKey())
        XCTAssertEqual(
            loaded.withUnsafeBytes { Data($0) },
            key.withUnsafeBytes { Data($0) }
        )

        let invalidKey = SymmetricKey(size: .bits128)
        XCTAssertThrowsError(try keyStore.saveKey(invalidKey)) { error in
            XCTAssertEqual(error as? VaultError, .keyMismatch)
        }

        try keyStore.deleteKey()
        XCTAssertNil(try keyStore.loadKey())
    }

    @MainActor
    func testDemoVaultFactorySeedsPopulatedIsolatedVaultWithoutTouchingDefaultVault() throws {
        let defaultRoot = EncryptedVault.defaultRootDirectory().standardizedFileURL
        let defaultCatalogURL = defaultRoot.appendingPathComponent("catalog.enc", isDirectory: false)
        let defaultCatalogExistedBefore = FileManager.default.fileExists(atPath: defaultCatalogURL.path)
        let defaultCatalogMtimeBefore = (try? FileManager.default.attributesOfItem(atPath: defaultCatalogURL.path)[.modificationDate]) as? Date

        let demoEPUBData = EPUBTestFixture.makeEPUB(
            title: "Le Tour du monde en quatre-vingts jours",
            author: "Jules Verne",
            chapterCount: 4,
            compressionMethod: 8,
            includeCover: true
        )

        let fixedNow = Date()
        let isolatedBase = tempRootDirectory.appendingPathComponent("populated", isDirectory: true)
        let bootstrap = ScreenshotDemoVaultFactory.makeBootstrap(
            configuration: ScreenshotLaunchConfiguration(isEmptyState: false, demoEPUBPath: nil),
            epubData: demoEPUBData,
            rootDirectory: isolatedBase,
            now: fixedNow
        )

        XCTAssertNotEqual(bootstrap.rootDirectory.standardizedFileURL, defaultRoot)
        XCTAssertTrue(bootstrap.rootDirectory.standardizedFileURL.path.hasPrefix(isolatedBase.standardizedFileURL.path))
        XCTAssertFalse(bootstrap.libraryStore.isKeyMismatch)
        XCTAssertNil(bootstrap.libraryStore.errorMessage)
        XCTAssertFalse(bootstrap.webSourcesStore.isKeyMismatch)
        XCTAssertNil(bootstrap.webSourcesStore.errorMessage)

        XCTAssertEqual(bootstrap.libraryStore.books.count, 2)

        let epubBook = try XCTUnwrap(bootstrap.libraryStore.books.first { $0.format == .epub })
        XCTAssertEqual(epubBook.title, "Le Tour du monde en quatre-vingts jours")
        XCTAssertEqual(epubBook.author, "Jules Verne")
        XCTAssertEqual(epubBook.status, .reading)
        XCTAssertTrue(epubBook.isFavorite)
        XCTAssertEqual(epubBook.currentChapterIndex, 1)
        XCTAssertEqual(epubBook.progressFraction, 0.28, accuracy: 0.01)
        XCTAssertEqual(epubBook.preferredTheme, .papier)
        XCTAssertNotNil(epubBook.lastOpenedAt)
        XCTAssertTrue(epubBook.hasThumbnail)
        XCTAssertEqual(epubBook.shelfIDs.count, 2)

        let pdfBook = try XCTUnwrap(bootstrap.libraryStore.books.first { $0.format == .pdf })
        XCTAssertEqual(pdfBook.title, "Fables choisies")
        XCTAssertEqual(pdfBook.author, "Jean de La Fontaine")
        XCTAssertEqual(pdfBook.pageCount, 4)
        XCTAssertEqual(pdfBook.status, .reading)
        XCTAssertEqual(pdfBook.currentPageIndex, 1)
        XCTAssertEqual(pdfBook.preferredTheme, .papier)
        XCTAssertTrue(pdfBook.hasThumbnail)
        XCTAssertEqual(pdfBook.shelfIDs.count, 1)

        XCTAssertEqual(bootstrap.libraryStore.continueReadingBook?.id, epubBook.id)
        XCTAssertEqual(
            bootstrap.libraryStore.shelves.map(\.name),
            ["Classiques français", "Voyages & Aventures"]
        )
        XCTAssertEqual(bootstrap.libraryStore.bookmarks.count, 2)
        XCTAssertEqual(bootstrap.libraryStore.bookmarks(for: epubBook.id).count, 1)
        XCTAssertEqual(bootstrap.libraryStore.bookmarks(for: pdfBook.id).count, 1)

        XCTAssertEqual(bootstrap.libraryStore.readingSessions.count, 4)
        let stats = ReadingStatisticsCalculator.summarize(
            sessions: bootstrap.libraryStore.readingSessions,
            books: bootstrap.libraryStore.books,
            referenceDate: fixedNow
        )
        XCTAssertEqual(stats.currentStreakDays, 4)
        XCTAssertGreaterThan(stats.todayDurationSeconds, 0)
        XCTAssertEqual(stats.perBookStats.count, 2)

        let sourceNames = Set(bootstrap.webSourcesStore.webSources.map(\.name))
        XCTAssertEqual(sourceNames.count, 2)
        XCTAssertTrue(sourceNames.contains("Bibliothèque électronique du Québec (BEQ)"))
        XCTAssertTrue(sourceNames.contains("Gallica (BnF)"))

        let epubSession = try bootstrap.libraryStore.openEPUBSession(for: epubBook.id)
        XCTAssertEqual(epubSession.package?.chapters.count, 4)
        epubSession.close()

        let pdfSession = try bootstrap.libraryStore.openPDFSession(for: pdfBook.id)
        XCTAssertEqual(pdfSession.document?.pageCount, 4)
        pdfSession.close()

        let defaultCatalogExistsAfter = FileManager.default.fileExists(atPath: defaultCatalogURL.path)
        XCTAssertEqual(defaultCatalogExistedBefore, defaultCatalogExistsAfter)
        if defaultCatalogExistedBefore {
            let defaultCatalogMtimeAfter = (try? FileManager.default.attributesOfItem(atPath: defaultCatalogURL.path)[.modificationDate]) as? Date
            XCTAssertEqual(defaultCatalogMtimeBefore, defaultCatalogMtimeAfter)
        }
    }

    @MainActor
    func testDemoVaultFactoryLeavesVaultEmptyWhenEmptyStateIsActive() throws {
        let demoEPUBData = EPUBTestFixture.makeEPUB(
            title: "Ignored In Empty State",
            author: "Test",
            chapterCount: 2
        )
        let isolatedBase = tempRootDirectory.appendingPathComponent("empty", isDirectory: true)
        let bootstrap = ScreenshotDemoVaultFactory.makeBootstrap(
            configuration: ScreenshotLaunchConfiguration(isEmptyState: true, demoEPUBPath: nil),
            epubData: demoEPUBData,
            rootDirectory: isolatedBase
        )

        XCTAssertFalse(bootstrap.libraryStore.isKeyMismatch)
        XCTAssertFalse(bootstrap.webSourcesStore.isKeyMismatch)
        XCTAssertTrue(bootstrap.libraryStore.books.isEmpty)
        XCTAssertTrue(bootstrap.libraryStore.shelves.isEmpty)
        XCTAssertTrue(bootstrap.libraryStore.bookmarks.isEmpty)
        XCTAssertTrue(bootstrap.libraryStore.readingSessions.isEmpty)
        XCTAssertTrue(bootstrap.webSourcesStore.webSources.isEmpty)
    }
}
#endif
