import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import Liseuse

final class ReadingComfortCoreTests: XCTestCase {
    private var tempRootDirectory: URL!
    private var vaultDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-reading-comfort-tests-\(UUID().uuidString)", isDirectory: true)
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
    private func makeStore(keyStore: InMemoryVaultKeyStore = InMemoryVaultKeyStore()) -> LibraryStore {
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

    // MARK: - 1. Bookmark Backward Compatibility & Vault/Store CRUD

    func testBookmarkV1JSONBackwardCompatibleDecoding() throws {
        let bookmarkID = UUID()
        let bookID = UUID()
        let v1JSON = """
        {
          "bookID": "\(bookID.uuidString)",
          "createdAt": "2025-02-01T10:30:00Z",
          "excerpt": "Un passage mémorable",
          "id": "\(bookmarkID.uuidString)",
          "pageIndex": 12
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let decoded = try decoder.decode(Bookmark.self, from: Data(v1JSON.utf8))
        XCTAssertEqual(decoded.id, bookmarkID)
        XCTAssertEqual(decoded.bookID, bookID)
        XCTAssertEqual(decoded.pageIndex, 12)
        XCTAssertEqual(decoded.excerpt, "Un passage mémorable")
        XCTAssertNil(decoded.chapterProgressFraction)
        XCTAssertNil(decoded.chapterTitle)
        XCTAssertFalse(decoded.isEPUBBookmark)
        XCTAssertEqual(decoded.createdAt, Date(timeIntervalSince1970: 1_738_405_800))

        // Also test v1 JSON without optional excerpt
        let minimalV1JSON = """
        {
          "bookID": "\(bookID.uuidString)",
          "createdAt": "2025-02-01T10:30:00Z",
          "id": "\(bookmarkID.uuidString)",
          "pageIndex": 0
        }
        """
        let minimalDecoded = try decoder.decode(Bookmark.self, from: Data(minimalV1JSON.utf8))
        XCTAssertNil(minimalDecoded.excerpt)
        XCTAssertNil(minimalDecoded.chapterProgressFraction)
        XCTAssertNil(minimalDecoded.chapterTitle)
    }

    @MainActor
    func testBookmarkCRUDForPDFAndEPUBPersistenceAndCascadeDelete() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)

        let pdfBook = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 6, title: "Essai PDF"),
                fileExtension: "pdf"
            )
        )
        let epubBook = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "Roman EPUB", chapterCount: 4),
                fileExtension: "epub"
            )
        )

        // Vault rejects bookmark for unknown bookID
        let directVault = try EncryptedVault(rootDirectory: vaultDirectory, keyStore: keyStore)
        XCTAssertThrowsError(
            try directVault.addBookmark(Bookmark(bookID: UUID(), pageIndex: 0))
        ) { error in
            XCTAssertEqual(error as? VaultError, .fileNotFound)
        }

        // PDF bookmark add, excerpt trimming <= 160 chars, and toggle off
        let t1 = Date(timeIntervalSince1970: 1_740_000_100)
        let t2 = Date(timeIntervalSince1970: 1_740_000_200)
        let longExcerpt = String(repeating: "Mot ", count: 60)

        let pdfBookmark1 = try XCTUnwrap(
            store.togglePDFBookmark(
                bookID: pdfBook.id,
                pageIndex: 3,
                excerpt: longExcerpt,
                createdAt: t1
            )
        )
        XCTAssertEqual(pdfBookmark1.pageIndex, 3)
        XCTAssertFalse(pdfBookmark1.isEPUBBookmark)
        XCTAssertNotNil(pdfBookmark1.excerpt)
        XCTAssertLessThanOrEqual(pdfBookmark1.excerpt?.count ?? 999, 160)
        XCTAssertEqual(store.bookmarkForPDF(bookID: pdfBook.id, pageIndex: 3)?.id, pdfBookmark1.id)

        let pdfBookmark2 = try XCTUnwrap(
            store.togglePDFBookmark(
                bookID: pdfBook.id,
                pageIndex: 1,
                excerpt: "   \n  ",
                createdAt: t2
            )
        )
        XCTAssertNil(pdfBookmark2.excerpt)

        // Sorted ascending by pageIndex
        XCTAssertEqual(store.bookmarks(for: pdfBook.id).map(\.pageIndex), [1, 3])

        // Toggle off existing PDF bookmark at page 3
        let toggledOffPDF = store.togglePDFBookmark(bookID: pdfBook.id, pageIndex: 3)
        XCTAssertNil(toggledOffPDF)
        XCTAssertNil(store.bookmarkForPDF(bookID: pdfBook.id, pageIndex: 3))
        XCTAssertEqual(store.bookmarks(for: pdfBook.id).map(\.pageIndex), [1])

        // EPUB bookmarks: tolerance matching, clamping, sorting, and toggle off
        let epubBookmark1 = try XCTUnwrap(
            store.toggleEPUBBookmark(
                bookID: epubBook.id,
                chapterIndex: 1,
                chapterProgressFraction: 0.40,
                chapterTitle: "  Chapitre Deux  ",
                excerpt: "Passage au milieu du chapitre",
                createdAt: t1
            )
        )
        XCTAssertTrue(epubBookmark1.isEPUBBookmark)
        XCTAssertEqual(epubBookmark1.chapterTitle, "Chapitre Deux")
        XCTAssertEqual(epubBookmark1.chapterProgressFraction ?? -1, 0.40, accuracy: 0.0001)

        // Within default tolerance (0.06) matches existing bookmark
        XCTAssertEqual(
            store.bookmarkForEPUB(
                bookID: epubBook.id,
                chapterIndex: 1,
                chapterProgressFraction: 0.45
            )?.id,
            epubBookmark1.id
        )

        // Outside tolerance creates a second bookmark on the same chapter
        let epubBookmark2 = try XCTUnwrap(
            store.toggleEPUBBookmark(
                bookID: epubBook.id,
                chapterIndex: 1,
                chapterProgressFraction: 1.4, // clamped to 1.0
                chapterTitle: "Chapitre Deux",
                excerpt: "Fin du chapitre",
                createdAt: t2
            )
        )
        XCTAssertEqual(epubBookmark2.chapterProgressFraction ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            store.bookmarks(for: epubBook.id).map(\.id),
            [epubBookmark1.id, epubBookmark2.id]
        )

        // Toggle off near 0.42 removes epubBookmark1 while keeping epubBookmark2
        XCTAssertNil(
            store.toggleEPUBBookmark(
                bookID: epubBook.id,
                chapterIndex: 1,
                chapterProgressFraction: 0.42
            )
        )
        XCTAssertEqual(store.bookmarks(for: epubBook.id).map(\.id), [epubBookmark2.id])

        // Persist across fresh LibraryStore reload
        let reloadedStore = makeStore(keyStore: keyStore)
        XCTAssertEqual(reloadedStore.bookmarks(for: pdfBook.id).count, 1)
        XCTAssertEqual(reloadedStore.bookmarks(for: pdfBook.id).first?.createdAt, t2)
        XCTAssertEqual(reloadedStore.bookmarks(for: epubBook.id).count, 1)
        XCTAssertEqual(reloadedStore.bookmarks(for: epubBook.id).first?.chapterTitle, "Chapitre Deux")
        XCTAssertEqual(reloadedStore.bookmarks(for: epubBook.id).first?.chapterProgressFraction ?? -1, 1.0, accuracy: 0.0001)

        // Explicit deleteBookmark(id:)
        reloadedStore.deleteBookmark(id: pdfBookmark2.id)
        XCTAssertTrue(reloadedStore.bookmarks(for: pdfBook.id).isEmpty)

        // Cascade removal when deleting book
        reloadedStore.deleteBook(id: epubBook.id)
        XCTAssertTrue(reloadedStore.bookmarks(for: epubBook.id).isEmpty)
        XCTAssertTrue(reloadedStore.bookmarks.isEmpty)
    }

    // MARK: - 2. Hierarchical PDF Outline Extraction

    func testPDFOutlineExtractorNestedLevelsGoToActionAndEmptyDocument() throws {
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 5, title: "Livre Structuré")
        let document = try XCTUnwrap(PDFDocument(data: pdfData))

        // Document without outline -> empty
        XCTAssertTrue(PDFOutlineExtractor.extract(from: document).isEmpty)

        let page0 = try XCTUnwrap(document.page(at: 0))
        let page1 = try XCTUnwrap(document.page(at: 1))
        let page2 = try XCTUnwrap(document.page(at: 2))
        let page4 = try XCTUnwrap(document.page(at: 4))

        let root = PDFOutline()

        // Level 0: Part I with direct destination
        let part1 = PDFOutline()
        part1.label = "  Partie I  "
        part1.destination = PDFDestination(page: page0, at: CGPoint(x: 0, y: 700))

        // Level 1: Chapter 1 with PDFActionGoTo fallback (no direct destination)
        let chap1 = PDFOutline()
        chap1.label = "Chapitre 1"
        chap1.action = PDFActionGoTo(destination: PDFDestination(page: page1, at: CGPoint(x: 0, y: 700)))

        // Level 2: Section 1.1
        let sec11 = PDFOutline()
        sec11.label = "Section 1.1"
        sec11.destination = PDFDestination(page: page2, at: CGPoint(x: 0, y: 500))
        chap1.insertChild(sec11, at: 0)
        part1.insertChild(chap1, at: 0)

        // Empty-label wrapper whose child should be promoted to level 0
        let emptyWrapper = PDFOutline()
        emptyWrapper.label = "   "
        let promotedChild = PDFOutline()
        promotedChild.label = "Annexe"
        promotedChild.destination = PDFDestination(page: page4, at: CGPoint(x: 0, y: 700))
        emptyWrapper.insertChild(promotedChild, at: 0)

        // Empty-label leaf with no children -> skipped
        let emptyLeaf = PDFOutline()
        emptyLeaf.label = ""

        root.insertChild(part1, at: 0)
        root.insertChild(emptyWrapper, at: 1)
        root.insertChild(emptyLeaf, at: 2)
        document.outlineRoot = root

        let outline = PDFOutlineExtractor.extract(from: document)
        XCTAssertEqual(outline.count, 2)

        XCTAssertEqual(outline[0].title, "Partie I")
        XCTAssertEqual(outline[0].level, 0)
        XCTAssertEqual(outline[0].destination, .pdfPage(0))
        XCTAssertEqual(outline[0].pageNumberDisplay, 1)
        XCTAssertEqual(outline[0].children.count, 1)

        let extractedChap1 = outline[0].children[0]
        XCTAssertEqual(extractedChap1.title, "Chapitre 1")
        XCTAssertEqual(extractedChap1.level, 1)
        XCTAssertEqual(extractedChap1.destination, .pdfPage(1))
        XCTAssertEqual(extractedChap1.pageNumberDisplay, 2)
        XCTAssertEqual(extractedChap1.children.count, 1)

        let extractedSec11 = extractedChap1.children[0]
        XCTAssertEqual(extractedSec11.title, "Section 1.1")
        XCTAssertEqual(extractedSec11.level, 2)
        XCTAssertEqual(extractedSec11.destination, .pdfPage(2))
        XCTAssertEqual(extractedSec11.pageNumberDisplay, 3)

        // Promoted child sits at level 0
        XCTAssertEqual(outline[1].title, "Annexe")
        XCTAssertEqual(outline[1].level, 0)
        XCTAssertEqual(outline[1].destination, .pdfPage(4))
        XCTAssertEqual(outline[1].pageNumberDisplay, 5)

        // Pre-order flattening preserves hierarchy levels
        let flat = ReaderOutlineItem.flatten(outline)
        XCTAssertEqual(flat.map(\.title), ["Partie I", "Chapitre 1", "Section 1.1", "Annexe"])
        XCTAssertEqual(flat.map(\.level), [0, 1, 2, 0])
    }

    // MARK: - 3. Hierarchical EPUB 3 Nav, EPUB 2 NCX & Empty TOC

    func testEPUB3HierarchicalNavWithFragmentsAndSpanGroupHeader() throws {
        XCTAssertEqual(EPUBPackageParser.extractFragment(from: "text/ch1.xhtml#sec-1"), "sec-1")
        XCTAssertEqual(EPUBPackageParser.extractFragment(from: "text/ch1.xhtml#partie%202"), "partie 2")
        XCTAssertNil(EPUBPackageParser.extractFragment(from: "text/ch1.xhtml"))
        XCTAssertNil(EPUBPackageParser.extractFragment(from: "text/ch1.xhtml#"))

        let navXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
          <head><title>Sommaire</title></head>
          <body>
            <nav epub:type="toc">
              <ol>
                <li>
                  <span>Partie I</span>
                  <ol>
                    <li>
                      <a href="text/chapter1.xhtml#intro">Chapitre 1</a>
                      <ol>
                        <li><a href="text/chapter1.xhtml#sous-section">Sous-section 1.1</a></li>
                      </ol>
                    </li>
                    <li><a href="text/missing.xhtml#dead">Lien mort</a></li>
                  </ol>
                </li>
                <li><a href="text/chapter2.xhtml">Chapitre 2</a></li>
                <li><span>Groupe sans lien valide</span><ol><li><a href="text/absent.xhtml">Mort</a></li></ol></li>
              </ol>
            </nav>
          </body>
        </html>
        """

        let epubData = makeEPUBWithCustomChapters(
            version: "3.0",
            title: "EPUB Hiérarchique",
            chapters: [
                "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h1 id=\"intro\">Chapitre 1</h1><p id=\"sous-section\">Contenu</p></body></html>",
                "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><h1>Chapitre 2</h1><p>Suite</p></body></html>"
            ],
            extraManifestItems: [
                ##"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"##
            ],
            extraEntries: [
                .init(path: "OEBPS/nav.xhtml", data: Data(navXHTML.utf8), compressionMethod: 8)
            ]
        )

        let (package, _) = try EPUBPackageParser.parse(data: epubData)
        XCTAssertEqual(package.outline.count, 2)

        let part1 = package.outline[0]
        XCTAssertEqual(part1.title, "Partie I")
        XCTAssertEqual(part1.level, 0)
        XCTAssertNil(part1.destination)
        XCTAssertEqual(part1.children.count, 1)

        let chap1 = part1.children[0]
        XCTAssertEqual(chap1.title, "Chapitre 1")
        XCTAssertEqual(chap1.level, 1)
        XCTAssertEqual(chap1.destination, .epubChapter(chapterIndex: 0, fragment: "intro"))
        XCTAssertEqual(chap1.children.count, 1)

        let sub11 = chap1.children[0]
        XCTAssertEqual(sub11.title, "Sous-section 1.1")
        XCTAssertEqual(sub11.level, 2)
        XCTAssertEqual(sub11.destination, .epubChapter(chapterIndex: 0, fragment: "sous-section"))

        let chap2 = package.outline[1]
        XCTAssertEqual(chap2.title, "Chapitre 2")
        XCTAssertEqual(chap2.level, 0)
        XCTAssertEqual(chap2.destination, .epubChapter(chapterIndex: 1, fragment: nil))

        let flattened = ReaderOutlineItem.flatten(package.outline)
        XCTAssertEqual(flattened.map(\.title), ["Partie I", "Chapitre 1", "Sous-section 1.1", "Chapitre 2"])
    }

    func testEPUB2HierarchicalNCXAndEPUBWithoutTOC() throws {
        let ncxXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <navMap>
            <navPoint id="np-1" playOrder="1">
              <navLabel><text>Livre Premier</text></navLabel>
              <content src="text/chapter1.xhtml#debut"/>
              <navPoint id="np-1-1" playOrder="2">
                <navLabel><text>Scène I</text></navLabel>
                <content src="text/chapter1.xhtml#scene-1"/>
              </navPoint>
            </navPoint>
            <navPoint id="np-2" playOrder="3">
              <navLabel><text>Livre Second</text></navLabel>
              <content src="text/chapter2.xhtml"/>
            </navPoint>
          </navMap>
        </ncx>
        """

        let epub2Data = makeEPUBWithCustomChapters(
            version: "2.0",
            title: "Classique NCX",
            chapters: [
                "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>Un</p></body></html>",
                "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>Deux</p></body></html>"
            ],
            spineTOCID: "ncx",
            extraManifestItems: [
                ##"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"##
            ],
            extraEntries: [
                .init(path: "OEBPS/toc.ncx", data: Data(ncxXML.utf8), compressionMethod: 8)
            ]
        )

        let (package, _) = try EPUBPackageParser.parse(data: epub2Data)
        XCTAssertEqual(package.outline.count, 2)
        XCTAssertEqual(package.outline[0].title, "Livre Premier")
        XCTAssertEqual(package.outline[0].level, 0)
        XCTAssertEqual(package.outline[0].destination, .epubChapter(chapterIndex: 0, fragment: "debut"))
        XCTAssertEqual(package.outline[0].children.count, 1)
        XCTAssertEqual(package.outline[0].children[0].title, "Scène I")
        XCTAssertEqual(package.outline[0].children[0].level, 1)
        XCTAssertEqual(
            package.outline[0].children[0].destination,
            .epubChapter(chapterIndex: 0, fragment: "scene-1")
        )
        XCTAssertEqual(package.outline[1].title, "Livre Second")
        XCTAssertEqual(package.outline[1].destination, .epubChapter(chapterIndex: 1, fragment: nil))

        // EPUB without Nav/NCX automatically generates a navigable spine fallback outline
        let noTOCEPUB = makeEPUBWithCustomChapters(
            version: "3.0",
            title: "Sans Sommaire",
            chapters: [
                "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>Unique chapitre</p></body></html>"
            ]
        )
        let (noTOCPackage, _) = try EPUBPackageParser.parse(data: noTOCEPUB)
        XCTAssertEqual(noTOCPackage.outline.count, 1)
        XCTAssertEqual(noTOCPackage.outline[0].id, "epub-spine.0")
        XCTAssertEqual(noTOCPackage.outline[0].title, "Section 1")
        XCTAssertEqual(noTOCPackage.outline[0].level, 0)
        XCTAssertEqual(
            noTOCPackage.outline[0].destination,
            .epubChapter(chapterIndex: 0, fragment: nil)
        )
        XCTAssertTrue(noTOCPackage.outline[0].children.isEmpty)
    }

    func testEPUBWithoutTOCGeneratesMultiChapterSpineFallbackWithTitleExtraction() throws {
        let epubData = makeEPUBWithCustomChapters(
            version: "3.0",
            title: "Recueil Sans TOC",
            chapters: [
                """
                <?xml version="1.0" encoding="UTF-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml">
                  <head><title>  L&rsquo;Aurore   d&rsquo;&eacute;t&eacute;  </title></head>
                  <body><p>Premier chapitre</p></body>
                </html>
                """,
                """
                <?xml version="1.0" encoding="UTF-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml">
                  <head><title>chapter2.xhtml</title></head>
                  <body><p>Deuxième chapitre avec nom de fichier générique</p></body>
                </html>
                """,
                """
                <?xml version="1.0" encoding="UTF-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml">
                  <head><title>chapter3</title></head>
                  <body><p>Troisième chapitre avec stem générique</p></body>
                </html>
                """,
                """
                <?xml version="1.0" encoding="UTF-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml">
                  <body><p>Quatrième chapitre sans balise title</p></body>
                </html>
                """
            ]
        )

        let (package, _) = try EPUBPackageParser.parse(data: epubData)
        XCTAssertEqual(package.outline.count, 4)

        let expectedTitles = [
            "L’Aurore d’été",
            "Section 2",
            "Section 3",
            "Section 4"
        ]
        for (index, expectedTitle) in expectedTitles.enumerated() {
            let item = package.outline[index]
            XCTAssertEqual(item.id, "epub-spine.\(index)")
            XCTAssertEqual(item.title, expectedTitle)
            XCTAssertEqual(item.level, 0)
            XCTAssertEqual(item.destination, .epubChapter(chapterIndex: index, fragment: nil))
            XCTAssertNil(item.pageNumberDisplay)
            XCTAssertTrue(item.children.isEmpty)
        }
    }

    // MARK: - 4. Async PDF Search & Cancellation

    func testAsyncPDFSearchCaseDiacriticRangesSnippetsAndBlankQuery() async throws {
        let pages: [String] = [
            "Au cœur de l'Été brûlant, les cigales chantaient tout l'été dans la vallée.",
            "Rien ici sur cette saison particulière.",
            "Un très long paragraphe d'introduction qui dépasse largement la fenêtre de contexte habituelle avant d'arriver au mot ETE puis continue longuement après la correspondance pour vérifier les points de suspension."
        ]

        // Blank query returns empty
        let emptyResults = try await BookSearchEngine.searchPDF(
            pageCount: pages.count,
            query: "   \n  "
        ) { pageIndex in
            pages[pageIndex]
        }
        XCTAssertTrue(emptyResults.isEmpty)

        // Case- and diacritic-insensitive matching
        let results = try await BookSearchEngine.searchPDF(
            pageCount: pages.count,
            query: "  ete  "
        ) { pageIndex in
            pages[pageIndex]
        }

        XCTAssertEqual(results.count, 3)

        // Match 0 on page 0: "Été"
        XCTAssertEqual(results[0].locationLabel, "Page 1")
        XCTAssertEqual(results[0].matchedText, "Été")
        if case let .pdf(pageIndex, location, length) = results[0].target {
            XCTAssertEqual(pageIndex, 0)
            let extracted = (pages[0] as NSString).substring(with: NSRange(location: location, length: length))
            XCTAssertEqual(extracted, "Été")
        } else {
            XCTFail("Expected PDF search target")
        }

        // Match 1 on page 0: "été"
        XCTAssertEqual(results[1].matchedText, "été")
        if case let .pdf(pageIndex, location, length) = results[1].target {
            XCTAssertEqual(pageIndex, 0)
            let extracted = (pages[0] as NSString).substring(with: NSRange(location: location, length: length))
            XCTAssertEqual(extracted, "été")
        } else {
            XCTFail("Expected PDF search target")
        }

        // Match 2 on page 2: "ETE" with ellipsis truncation before and after
        XCTAssertEqual(results[2].locationLabel, "Page 3")
        XCTAssertEqual(results[2].matchedText, "ETE")
        XCTAssertTrue(results[2].excerptBefore.hasPrefix("…"))
        XCTAssertTrue(results[2].excerptAfter.hasSuffix("…"))
    }

    func testAsyncPDFSearchMultiWordAcrossLineWrapAndLigatureMapsExactRawRange() async throws {
        let rawPage = "Au cœur de\nl'été   doux"
        let results = try await BookSearchEngine.searchPDF(
            pageCount: 1,
            query: "coeur de l'ete"
        ) { _ in
            rawPage
        }

        XCTAssertEqual(results.count, 1)
        let match = try XCTUnwrap(results.first)
        XCTAssertEqual(match.locationLabel, "Page 1")
        XCTAssertEqual(match.matchedText, "cœur de l'été")
        XCTAssertEqual(match.excerptBefore, "Au ")
        XCTAssertEqual(match.excerptAfter, " doux")

        if case let .pdf(pageIndex, location, length) = match.target {
            XCTAssertEqual(pageIndex, 0)
            let extracted = (rawPage as NSString).substring(
                with: NSRange(location: location, length: length)
            )
            XCTAssertEqual(extracted, "cœur de\nl'été")
        } else {
            XCTFail("Expected PDF search target")
        }
    }

    func testAsyncPDFSearchHonorsTaskCancellation() async {
        let task = Task<[BookSearchResult], Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await BookSearchEngine.searchPDF(
                pageCount: 20,
                query: "mot"
            ) { pageIndex in
                "Un mot sur la page \(pageIndex)"
            }
        }

        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    // MARK: - 5. HTML Plain-Text Extraction, Async EPUB Search & Excerpts

    func testExtractPlainTextStripsScriptsStylesCommentsAndDecodesEntities() {
        let html = """
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head>
            <title>Ignoré dans head</title>
            <style>body { color: red; }</style>
            <script>var hidden = "secret";</script>
          </head>
          <body>
            <!-- Commentaire invisible -->
            <h1>Chapitre&nbsp;I</h1>
            <p>L&rsquo;<em>in</em>croyable &laquo;&nbsp;voyage&nbsp;&raquo; &mdash; d&#39;été &amp; d&#x2019;hiver&hellip;</p><p>Second paragraphe.</p>
            <script type="text/javascript">alert("ignored");</script>
          </body>
        </html>
        """

        let extracted = BookSearchEngine.extractPlainText(fromHTML: html)
        XCTAssertFalse(extracted.contains("Ignoré"))
        XCTAssertFalse(extracted.contains("color: red"))
        XCTAssertFalse(extracted.contains("secret"))
        XCTAssertFalse(extracted.contains("Commentaire"))
        XCTAssertFalse(extracted.contains("alert"))
        XCTAssertEqual(
            extracted,
            "Chapitre I L’incroyable « voyage » — d'été & d’hiver… Second paragraphe."
        )
    }

    func testAsyncEPUBSearchMultiChapterCacheReuseAndCancellation() async throws {
        let navXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
          <body>
            <nav epub:type="toc">
              <ol>
                <li><a href="text/chapter1.xhtml">L'Aurore</a></li>
                <li><a href="text/chapter2.xhtml">Le Crépuscule</a></li>
              </ol>
            </nav>
          </body>
        </html>
        """

        let epubData = makeEPUBWithCustomChapters(
            version: "3.0",
            title: "Étoiles",
            chapters: [
                """
                <?xml version="1.0" encoding="UTF-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml">
                  <head><title>Meta Étoile</title><script>var étoile = 1;</script></head>
                  <body><p>La première Étoile brillait. Une autre etoile suivit.</p></body>
                </html>
                """,
                """
                <?xml version="1.0" encoding="UTF-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml">
                  <body><p>Sous une étoile solitaire.</p></body>
                </html>
                """
            ],
            extraManifestItems: [
                ##"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"##
            ],
            extraEntries: [
                .init(path: "OEBPS/nav.xhtml", data: Data(navXHTML.utf8), compressionMethod: 8)
            ]
        )

        let session = try DecryptedEPUBSession(bookID: UUID(), data: epubData)
        defer { session.close() }

        let firstSearch = try await BookSearchEngine.searchEPUB(
            session: session,
            query: "etoile"
        )

        XCTAssertEqual(firstSearch.results.count, 3)
        XCTAssertEqual(firstSearch.chapterTexts.count, 2)

        XCTAssertEqual(firstSearch.results[0].locationLabel, "L'Aurore")
        XCTAssertEqual(firstSearch.results[0].matchedText, "Étoile")
        XCTAssertEqual(
            firstSearch.results[0].target,
            .epub(chapterIndex: 0, occurrenceIndexInChapter: 0, query: "etoile")
        )

        XCTAssertEqual(firstSearch.results[1].matchedText, "etoile")
        XCTAssertEqual(
            firstSearch.results[1].target,
            .epub(chapterIndex: 0, occurrenceIndexInChapter: 1, query: "etoile")
        )

        XCTAssertEqual(firstSearch.results[2].locationLabel, "Le Crépuscule")
        XCTAssertEqual(firstSearch.results[2].matchedText, "étoile")
        XCTAssertEqual(
            firstSearch.results[2].target,
            .epub(chapterIndex: 1, occurrenceIndexInChapter: 0, query: "etoile")
        )

        // Reuse cachedChapterTexts directly (verify cached entry is used without re-extracting)
        var customCache = firstSearch.chapterTexts
        customCache[0] = "Texte en cache contenant luciole."
        let cachedSearch = try await BookSearchEngine.searchEPUB(
            session: session,
            query: "luciole",
            cachedChapterTexts: customCache
        )
        XCTAssertEqual(cachedSearch.results.count, 1)
        XCTAssertEqual(cachedSearch.results[0].matchedText, "luciole")

        // Cancellation throws CancellationError deterministically
        let cancelledTask = Task<(results: [BookSearchResult], chapterTexts: [Int: String]), Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await BookSearchEngine.searchEPUB(session: session, query: "etoile")
        }
        do {
            _ = try await cancelledTask.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        }
    }

    func testAsyncEPUB2SearchDecodesFrenchAndLatin1NamedEntities() async throws {
        let epub2Data = makeEPUBWithCustomChapters(
            version: "2.0",
            title: "Café Français",
            chapters: [
                """
                <?xml version="1.0" encoding="UTF-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml">
                  <body><p>Le caf&eacute; &agrave; c&ocirc;t&eacute; du ch&acirc;teau co&ucirc;te 5&nbsp;&euro; (&frac12; tasse&middot;&deg;). Au c&oelig;ur du bois, mon coeur bat.</p></body>
                </html>
                """
            ]
        )

        let session = try DecryptedEPUBSession(bookID: UUID(), data: epub2Data)
        defer { session.close() }

        let search = try await BookSearchEngine.searchEPUB(
            session: session,
            query: "cafe a cote"
        )

        XCTAssertEqual(search.results.count, 1)
        let match = try XCTUnwrap(search.results.first)
        XCTAssertEqual(match.matchedText, "café à côté")
        XCTAssertEqual(
            match.target,
            .epub(chapterIndex: 0, occurrenceIndexInChapter: 0, query: "cafe a cote")
        )
        XCTAssertEqual(
            search.chapterTexts[0],
            "Le café à côté du château coûte 5 € (½ tasse·°). Au cœur du bois, mon coeur bat."
        )

        // Ligature parity with EPUBPageWebView JS highlighter: "coeur" matches both "cœur" and "coeur" in order
        let ligatureSearch = try await BookSearchEngine.searchEPUB(
            session: session,
            query: "coeur",
            cachedChapterTexts: search.chapterTexts
        )
        XCTAssertEqual(ligatureSearch.results.count, 2)
        XCTAssertEqual(ligatureSearch.results[0].matchedText, "cœur")
        XCTAssertEqual(
            ligatureSearch.results[0].target,
            .epub(chapterIndex: 0, occurrenceIndexInChapter: 0, query: "coeur")
        )
        XCTAssertEqual(ligatureSearch.results[1].matchedText, "coeur")
        XCTAssertEqual(
            ligatureSearch.results[1].target,
            .epub(chapterIndex: 0, occurrenceIndexInChapter: 1, query: "coeur")
        )
    }

    func testBookmarkExcerptBuilders() {
        XCTAssertNil(BookSearchEngine.makePDFExcerpt(from: "   \n  "))
        let pdfExcerpt = BookSearchEngine.makePDFExcerpt(
            from: "  Première   ligne\n\nDeuxième ligne avec beaucoup de mots pour tester la troncature propre.  ",
            maxLength: 45
        )
        XCTAssertNotNil(pdfExcerpt)
        XCTAssertLessThanOrEqual(pdfExcerpt?.count ?? 999, 45)
        XCTAssertTrue(pdfExcerpt?.hasSuffix("…") == true)

        let longChapter = Array(repeating: "paragraphe", count: 40).joined(separator: " ")
        let startExcerpt = BookSearchEngine.makeEPUBExcerpt(
            fromPlainText: longChapter,
            progressFraction: 0.0,
            maxLength: 60
        )
        XCTAssertNotNil(startExcerpt)
        XCTAssertLessThanOrEqual(startExcerpt?.count ?? 999, 60)
        XCTAssertFalse(startExcerpt?.hasPrefix("…") == true)

        let midExcerpt = BookSearchEngine.makeEPUBExcerpt(
            fromPlainText: longChapter,
            progressFraction: 0.5,
            maxLength: 60
        )
        XCTAssertNotNil(midExcerpt)
        XCTAssertLessThanOrEqual(midExcerpt?.count ?? 999, 60)
        XCTAssertTrue(midExcerpt?.hasPrefix("…") == true)
    }

    // MARK: - 6. ReaderJumpHistory (PDF & EPUB Jump-Back Pill Model)

    func testReaderJumpHistoryPDFRecordNoOpChainedConsumeAutoClearAndManualClear() {
        var history = ReaderJumpHistory()
        XCTAssertNil(history.returnPoint)
        XCTAssertEqual(ReaderJumpHistory.maxSequentialStepsBeforeAutoClear, 2)

        // No-op jump to same PDF page is ignored
        history.recordJump(from: .pdf(pageIndex: 41), to: .pdf(pageIndex: 41))
        XCTAssertNil(history.returnPoint)

        // Real jump records pre-jump anchor with French labels
        history.recordJump(from: .pdf(pageIndex: 41), to: .pdf(pageIndex: 80))
        XCTAssertEqual(history.returnPoint?.origin, .pdf(pageIndex: 41))
        XCTAssertEqual(history.returnPoint?.sequentialStepsSinceJump, 0)
        XCTAssertEqual(history.returnPoint?.buttonLabel, "Revenir à p. 42")
        XCTAssertEqual(history.returnPoint?.accessibilityLabel, "Revenir à la page 42")

        // 1 sequential page turn keeps anchor; chained jump preserves original anchor and resets step count
        history.recordSequentialPageTurn()
        XCTAssertEqual(history.returnPoint?.sequentialStepsSinceJump, 1)

        history.recordJump(from: .pdf(pageIndex: 81), to: .pdf(pageIndex: 120))
        XCTAssertEqual(history.returnPoint?.origin, .pdf(pageIndex: 41))
        XCTAssertEqual(history.returnPoint?.sequentialStepsSinceJump, 0)

        // 2 sequential page turns auto-clear the return point
        history.recordSequentialPageTurn()
        XCTAssertNotNil(history.returnPoint)
        XCTAssertEqual(history.returnPoint?.sequentialStepsSinceJump, 1)

        history.recordSequentialPageTurn()
        XCTAssertNil(history.returnPoint)

        // Consume returns origin once and clears
        history.recordJump(from: .pdf(pageIndex: 12), to: .pdf(pageIndex: 3))
        XCTAssertEqual(history.consumeReturnPoint(), .pdf(pageIndex: 12))
        XCTAssertNil(history.returnPoint)
        XCTAssertNil(history.consumeReturnPoint())

        // Jumping back to original anchor clears redundant return point
        history.recordJump(from: .pdf(pageIndex: 5), to: .pdf(pageIndex: 25))
        XCTAssertEqual(history.returnPoint?.origin, .pdf(pageIndex: 5))
        history.recordJump(from: .pdf(pageIndex: 25), to: .pdf(pageIndex: 5))
        XCTAssertNil(history.returnPoint)

        // Manual clear
        history.recordJump(from: .pdf(pageIndex: 0), to: .pdf(pageIndex: 9))
        XCTAssertEqual(history.returnPoint?.buttonLabel, "Revenir à p. 1")
        history.clear()
        XCTAssertNil(history.returnPoint)
    }

    func testReaderJumpHistoryEPUBRecordNoOpThresholdChainedAndLabels() {
        var history = ReaderJumpHistory()

        // Same chapter with delta < 0.05 is ignored as no-op
        history.recordJump(
            from: .epub(chapterIndex: 2, chapterProgressFraction: 0.40),
            to: .epub(chapterIndex: 2, chapterProgressFraction: 0.44)
        )
        XCTAssertNil(history.returnPoint)

        // Same chapter with delta >= 0.05 is recorded
        history.recordJump(
            from: .epub(chapterIndex: 2, chapterProgressFraction: 0.40),
            to: .epub(chapterIndex: 2, chapterProgressFraction: 0.85)
        )
        XCTAssertEqual(
            history.returnPoint?.origin,
            .epub(chapterIndex: 2, chapterProgressFraction: 0.40)
        )
        XCTAssertEqual(history.returnPoint?.buttonLabel, "Revenir à Section 3")
        XCTAssertEqual(history.returnPoint?.accessibilityLabel, "Revenir à Section 3")

        // Chained jump to another chapter preserves original chapter 2 @ 0.40 anchor
        history.recordJump(
            from: .epub(chapterIndex: 2, chapterProgressFraction: 0.85),
            to: .epub(chapterIndex: 7, chapterProgressFraction: 0.0)
        )
        XCTAssertEqual(
            history.returnPoint?.origin,
            .epub(chapterIndex: 2, chapterProgressFraction: 0.40)
        )

        // Consume yields exact original chapter + fraction
        let consumed = history.consumeReturnPoint()
        XCTAssertEqual(consumed, .epub(chapterIndex: 2, chapterProgressFraction: 0.40))
        XCTAssertNil(history.returnPoint)

        // Cross-chapter jump with out-of-range/negative values is sanitized safely
        history.recordJump(
            from: .epub(chapterIndex: -1, chapterProgressFraction: 1.5),
            to: .epub(chapterIndex: 4, chapterProgressFraction: 0.0)
        )
        XCTAssertEqual(
            history.returnPoint?.origin,
            .epub(chapterIndex: 0, chapterProgressFraction: 1.0)
        )
        XCTAssertEqual(history.returnPoint?.buttonLabel, "Revenir à Section 1")
        history.clear()

        // Authentic section title is displayed directly and truncated cleanly if very long
        history.recordJump(
            from: .epub(chapterIndex: 3, chapterProgressFraction: 0.20, chapterTitle: "Préface"),
            to: .epub(chapterIndex: 11, chapterProgressFraction: 0.0, chapterTitle: "Chapitre 1")
        )
        XCTAssertEqual(history.returnPoint?.buttonLabel, "Revenir à Préface")
        XCTAssertEqual(history.returnPoint?.accessibilityLabel, "Revenir à Préface")

        // Jumping back to same chapter/fraction with different/nil title is treated as no-op and clears pill
        history.recordJump(
            from: .epub(chapterIndex: 11, chapterProgressFraction: 0.0),
            to: .epub(chapterIndex: 3, chapterProgressFraction: 0.21, chapterTitle: nil)
        )
        XCTAssertNil(history.returnPoint)

        // Long title truncates cleanly at 24 characters with ellipsis
        let longTitle = "Appendice I — L’Écologie de Dune et des Vers des Sables"
        history.recordJump(
            from: .epub(chapterIndex: 25, chapterProgressFraction: 0.1, chapterTitle: longTitle),
            to: .epub(chapterIndex: 0, chapterProgressFraction: 0.0)
        )
        let truncatedLabel = history.returnPoint?.buttonLabel ?? ""
        XCTAssertTrue(truncatedLabel.hasPrefix("Revenir à "))
        XCTAssertTrue(truncatedLabel.hasSuffix("…"))
        XCTAssertLessThanOrEqual(truncatedLabel.count, "Revenir à ".count + 24)
        XCTAssertEqual(history.returnPoint?.accessibilityLabel, "Revenir à \(longTitle)")
    }

    // MARK: - 7. ReadingETACalculator EPUB Prefix Word Counts Parity

    func testReadingETACalculatorPrefixWordCountsMatchesNonPrefixPathAcrossEdgeCases() {
        XCTAssertEqual(ReadingETACalculator.prefixWordCounts(for: []), [0])
        XCTAssertEqual(ReadingETACalculator.prefixWordCounts(for: [0, -50]), [0, 0, 0])
        XCTAssertEqual(
            ReadingETACalculator.prefixWordCounts(for: [1100, 2200, 1100]),
            [0, 1100, 3300, 4400]
        )
        XCTAssertEqual(
            ReadingETACalculator.prefixWordCounts(for: [100, -20, 0, 450, -5, 250]),
            [0, 100, 100, 100, 550, 550, 800]
        )

        let bookID = UUID()
        let book = Book(
            id: bookID,
            title: "Roman Test",
            author: "Auteur Test",
            sha256: String(repeating: "b", count: 64),
            fileSizeBytes: 256_000,
            format: .epub,
            pageCount: 6
        )
        let now = Date()
        let sessionSets: [[ReadingSession]] = [
            [],
            [
                ReadingSession(
                    bookID: bookID,
                    startedAt: now.addingTimeInterval(-300),
                    endedAt: now,
                    activeDurationSeconds: 300
                )
            ],
            [
                ReadingSession(
                    bookID: bookID,
                    startedAt: now.addingTimeInterval(-900),
                    endedAt: now,
                    activeDurationSeconds: 900
                )
            ]
        ]

        let wordCountCases: [[Int]] = [
            [],
            [0, -50],
            [1100],
            [1100, 2200, 1100],
            [100, -20, 0, 450, -5, 250]
        ]
        let chapterIndices = [-3, 0, 1, 2, 3, 5, 99]
        let progressFractions: [Double] = [-0.5, 0.0, 0.25, 0.5, 0.75, 1.0, 1.5, .nan, .infinity]

        for counts in wordCountCases {
            let prefix = ReadingETACalculator.prefixWordCounts(for: counts)
            XCTAssertEqual(prefix.count, counts.count + 1)

            for sessions in sessionSets {
                for chapterIndex in chapterIndices {
                    for fraction in progressFractions {
                        let baseline = ReadingETACalculator.estimateEPUB(
                            chapterWordCounts: counts,
                            currentChapterIndex: chapterIndex,
                            chapterProgressFraction: fraction,
                            recentSessions: sessions,
                            book: book
                        )
                        let withPrefix = ReadingETACalculator.estimateEPUB(
                            chapterWordCounts: counts,
                            currentChapterIndex: chapterIndex,
                            chapterProgressFraction: fraction,
                            recentSessions: sessions,
                            book: book,
                            prefixWordCounts: prefix
                        )

                        XCTAssertEqual(withPrefix, baseline)
                        XCTAssertEqual(
                            withPrefix.chapterRemainingSeconds?.bitPattern,
                            baseline.chapterRemainingSeconds?.bitPattern
                        )
                        XCTAssertEqual(
                            withPrefix.bookRemainingSeconds?.bitPattern,
                            baseline.bookRemainingSeconds?.bitPattern
                        )
                        XCTAssertEqual(
                            withPrefix.effectiveWordsPerMinute?.bitPattern,
                            baseline.effectiveWordsPerMinute?.bitPattern
                        )
                        XCTAssertEqual(withPrefix.effectiveSecondsPerPage, baseline.effectiveSecondsPerPage)

                        // Mismatched-length prefix array safely falls back to the non-prefix path
                        let mismatchedFallback = ReadingETACalculator.estimateEPUB(
                            chapterWordCounts: counts,
                            currentChapterIndex: chapterIndex,
                            chapterProgressFraction: fraction,
                            recentSessions: sessions,
                            book: book,
                            prefixWordCounts: [0]
                        )
                        XCTAssertEqual(mismatchedFallback, baseline)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func makeEPUBWithCustomChapters(
        version: String,
        title: String,
        chapters: [String],
        spineTOCID: String? = nil,
        extraManifestItems: [String] = [],
        extraEntries: [EPUBTestFixture.ArchiveEntrySpec] = []
    ) -> Data {
        var entries: [EPUBTestFixture.ArchiveEntrySpec] = [
            .init(path: "mimetype", data: Data("application/epub+zip".utf8), compressionMethod: 0),
            .init(
                path: "META-INF/container.xml",
                data: Data("""
                <?xml version="1.0" encoding="UTF-8"?>
                <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
                  <rootfiles>
                    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
                  </rootfiles>
                </container>
                """.utf8),
                compressionMethod: 8
            )
        ]

        var manifestLines: [String] = []
        var spineLines: [String] = []

        for (index, xhtml) in chapters.enumerated() {
            let number = index + 1
            let itemID = "chap\(number)"
            let href = "text/chapter\(number).xhtml"
            entries.append(.init(path: "OEBPS/\(href)", data: Data(xhtml.utf8), compressionMethod: 8))
            manifestLines.append("    <item id=\"\(itemID)\" href=\"\(href)\" media-type=\"application/xhtml+xml\"/>")
            spineLines.append("    <itemref idref=\"\(itemID)\"/>")
        }

        for item in extraManifestItems {
            manifestLines.append("    \(item)")
        }

        let spineTag = spineTOCID.map { "<spine toc=\"\($0)\">" } ?? "<spine>"
        let opfXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="\(version)" unique-identifier="bookid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>\(title)</dc:title>
            <dc:creator>Auteur Test</dc:creator>
          </metadata>
          <manifest>
        \(manifestLines.joined(separator: "\n"))
          </manifest>
          \(spineTag)
        \(spineLines.joined(separator: "\n"))
          </spine>
        </package>
        """

        entries.append(.init(path: "OEBPS/content.opf", data: Data(opfXML.utf8), compressionMethod: 8))
        entries.append(contentsOf: extraEntries)
        return EPUBTestFixture.makeZIP(entries: entries)
    }
}
