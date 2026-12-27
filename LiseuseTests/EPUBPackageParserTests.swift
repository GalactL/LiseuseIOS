import Foundation
import XCTest
@testable import Liseuse

final class EPUBPackageParserTests: XCTestCase {
    private var tempRootDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-epub-parser-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRootDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRootDirectory,
           FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        tempRootDirectory = nil
        try super.tearDownWithError()
    }

    // MARK: - 1. EPUB 3 Parsing (Nav TOC, Metadata, Manifest, Spine, Assets)

    func testParseValidEPUB3ExtractsMetadataSpineOrderNavTitlesAndAssets() throws {
        let navXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
          <head><title>Table des matières</title></head>
          <body>
            <nav epub:type="toc">
              <ol>
                <li><a href="text/chapter1.xhtml#top">Prologue — L'Aube</a></li>
                <li><a href="text/chapter2.xhtml"><span>Chapitre II</span> : Le Voyage</a></li>
                <li><a href="text/chapter3.xhtml">Épilogue</a></li>
              </ol>
            </nav>
          </body>
        </html>
        """

        let cssData = Data("body { font-family: serif; }".utf8)
        let imageData = EPUBTestFixture.makeSamplePNG(width: 40, height: 60)

        let epubData = makeCustomEPUB(
            version: "3.0",
            title: "Les Mémoires de l'Océan",
            author: "Claire Moreau",
            chapterCount: 3,
            extraManifestItems: [
                #"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#,
                #"<item id="book-css" href="styles/book.css" media-type="text/css"/>"#,
                #"<item id="fig1" href="images/fig1.png" media-type="image/png"/>"#
            ],
            extraEntries: [
                .init(path: "OEBPS/nav.xhtml", data: Data(navXHTML.utf8), compressionMethod: 8),
                .init(path: "OEBPS/styles/book.css", data: cssData, compressionMethod: 8),
                .init(path: "OEBPS/images/fig1.png", data: imageData, compressionMethod: 0)
            ]
        )

        let (package, archive) = try EPUBPackageParser.parse(data: epubData)

        XCTAssertEqual(package.title, "Les Mémoires de l'Océan")
        XCTAssertEqual(package.author, "Claire Moreau")
        XCTAssertEqual(package.opfPath, "OEBPS/content.opf")
        XCTAssertEqual(package.chapters.count, 3)

        XCTAssertEqual(package.chapters[0].index, 0)
        XCTAssertEqual(package.chapters[0].id, 0)
        XCTAssertEqual(package.chapters[0].idRef, "chap1")
        XCTAssertEqual(package.chapters[0].archivePath, "OEBPS/text/chapter1.xhtml")
        XCTAssertEqual(package.chapters[0].mediaType, "application/xhtml+xml")
        XCTAssertEqual(package.chapters[0].title, "Prologue — L'Aube")

        XCTAssertEqual(package.chapters[1].index, 1)
        XCTAssertEqual(package.chapters[1].archivePath, "OEBPS/text/chapter2.xhtml")
        XCTAssertEqual(package.chapters[1].title, "Chapitre II : Le Voyage")

        XCTAssertEqual(package.chapters[2].index, 2)
        XCTAssertEqual(package.chapters[2].archivePath, "OEBPS/text/chapter3.xhtml")
        XCTAssertEqual(package.chapters[2].title, "Épilogue")

        XCTAssertEqual(package.chapterIndex(forArchivePath: "OEBPS/text/chapter2.xhtml"), 1)
        XCTAssertEqual(package.chapterIndex(forArchivePath: "./OEBPS/text/chapter3.xhtml"), 2)
        XCTAssertNil(package.chapterIndex(forArchivePath: "OEBPS/styles/book.css"))
        XCTAssertNil(package.chapterIndex(forArchivePath: "../OEBPS/text/chapter1.xhtml"))

        XCTAssertNotNil(package.manifestByPath["OEBPS/styles/book.css"])
        XCTAssertNotNil(package.manifestByPath["OEBPS/images/fig1.png"])
        XCTAssertEqual(try archive.extractEntry(named: "OEBPS/styles/book.css"), cssData)
        XCTAssertEqual(try archive.extractEntry(named: "OEBPS/images/fig1.png"), imageData)
    }

    // MARK: - 2. EPUB 2 Parsing (NCX TOC & Graceful Fallback on Malformed TOC)

    func testParseValidEPUB2ExtractsNCXChapterTitles() throws {
        let ncxXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
          <navMap>
            <navPoint id="np-1" playOrder="1">
              <navLabel><text>  Première Partie  </text></navLabel>
              <content src="text/chapter1.xhtml#start"/>
            </navPoint>
            <navPoint id="np-2" playOrder="2">
              <navLabel><text>Deuxième Partie</text></navLabel>
              <content src="text/chapter2.xhtml"/>
            </navPoint>
          </navMap>
        </ncx>
        """

        let epub2Data = makeCustomEPUB(
            version: "2.0",
            title: "Germinal",
            author: "Émile Zola",
            chapterCount: 2,
            spineTOCID: "ncx",
            extraManifestItems: [
                #"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#
            ],
            extraEntries: [
                .init(path: "OEBPS/toc.ncx", data: Data(ncxXML.utf8), compressionMethod: 8)
            ]
        )

        let (package, _) = try EPUBPackageParser.parse(data: epub2Data)
        XCTAssertEqual(package.title, "Germinal")
        XCTAssertEqual(package.author, "Émile Zola")
        XCTAssertEqual(package.chapters.count, 2)
        XCTAssertEqual(package.chapters[0].title, "Première Partie")
        XCTAssertEqual(package.chapters[1].title, "Deuxième Partie")
    }

    func testMalformedTOCFallsBackGracefullyWithoutFailingOpen() throws {
        let brokenNav = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><nav><unclosed"
        let epubData = makeCustomEPUB(
            version: "3.0",
            title: "Livre Résilient",
            author: "Auteur",
            chapterCount: 2,
            extraManifestItems: [
                #"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#
            ],
            extraEntries: [
                .init(path: "OEBPS/nav.xhtml", data: Data(brokenNav.utf8), compressionMethod: 0)
            ]
        )

        let (package, _) = try EPUBPackageParser.parse(data: epubData)
        XCTAssertEqual(package.chapters.count, 2)
        // Falls back cleanly to HTML <h1> headings instead of failing open
        XCTAssertEqual(package.chapters[0].title, "Chapitre 1")
        XCTAssertEqual(package.chapters[1].title, "Chapitre 2")
    }

    func testDuneStyleFrontMatterExtractsAuthenticSectionTitlesWithoutShiftedChapters() throws {
        let navXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
          <head><title>Sommaire</title></head>
          <body>
            <nav epub:type="toc">
              <ol>
                <li><a href="text/ch01.xhtml">Chapitre 1</a></li>
              </ol>
            </nav>
          </body>
        </html>
        """

        let coverXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>Dune</title></head>
          <body><div><img src="../images/cover.png" alt="Cover"/></div></body>
        </html>
        """

        let copyrightXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>Dune</title></head>
          <body><p>Copyright © 1965 Frank Herbert. Tous droits réservés.</p></body>
        </html>
        """

        let prefaceXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>Dune</title></head>
          <body><h1><span>Préface</span></h1><p>Au commencement était Arrakis.</p></body>
        </html>
        """

        let chapter1XHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>Dune</title></head>
          <body><h1>I</h1><p>Dans la semaine qui précéda le départ vers Arrakis...</p></body>
        </html>
        """

        let dedicationXHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
          <head><title>dune</title></head>
          <body epub:type="frontmatter dedication"><p>À Beverly.</p></body>
        </html>
        """

        let opfXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Dune</dc:title>
            <dc:creator>Frank Herbert</dc:creator>
          </metadata>
          <manifest>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="cover" href="text/cover.xhtml" media-type="application/xhtml+xml"/>
            <item id="copyright" href="text/copyright.xhtml" media-type="application/xhtml+xml"/>
            <item id="front3" href="text/front3.xhtml" media-type="application/xhtml+xml"/>
            <item id="ch01" href="text/ch01.xhtml" media-type="application/xhtml+xml"/>
            <item id="front_ded" href="text/front_05.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine>
            <itemref idref="cover"/>
            <itemref idref="copyright"/>
            <itemref idref="front3"/>
            <itemref idref="ch01"/>
            <itemref idref="front_ded"/>
          </spine>
        </package>
        """

        let entries: [EPUBTestFixture.ArchiveEntrySpec] = [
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
            ),
            .init(path: "OEBPS/content.opf", data: Data(opfXML.utf8), compressionMethod: 8),
            .init(path: "OEBPS/nav.xhtml", data: Data(navXHTML.utf8), compressionMethod: 8),
            .init(path: "OEBPS/text/cover.xhtml", data: Data(coverXHTML.utf8), compressionMethod: 8),
            .init(path: "OEBPS/text/copyright.xhtml", data: Data(copyrightXHTML.utf8), compressionMethod: 8),
            .init(path: "OEBPS/text/front3.xhtml", data: Data(prefaceXHTML.utf8), compressionMethod: 8),
            .init(path: "OEBPS/text/ch01.xhtml", data: Data(chapter1XHTML.utf8), compressionMethod: 8),
            .init(path: "OEBPS/text/front_05.xhtml", data: Data(dedicationXHTML.utf8), compressionMethod: 8)
        ]

        let epubData = EPUBTestFixture.makeZIP(entries: entries)
        let (package, _) = try EPUBPackageParser.parse(data: epubData)

        XCTAssertEqual(package.chapters.count, 5)
        XCTAssertEqual(package.chapters[0].title, "Couverture")
        XCTAssertEqual(package.chapters[1].title, "Mentions légales")
        XCTAssertEqual(package.chapters[2].title, "Préface")
        XCTAssertEqual(package.chapters[3].title, "Chapitre 1")
        XCTAssertEqual(package.chapters[4].title, "Dédicace")
    }

    func testSelfClosingHeadingTagDoesNotPolluteExtractedChapterTitle() throws {
        let ch1XHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>Mon Livre</title></head>
          <body>
            <h1 class="spacer"/>
            <p>Texte décoratif intermédiaire</p>
            <h1>Chapitre 1</h1>
            <p>Début du récit.</p>
          </body>
        </html>
        """

        let ch2XHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title/><title>Mon Livre</title></head>
          <body>
            <h2 class="ornament"/>
            <p>Bruit avant sous-titre</p>
            <h2>Section II</h2>
            <p>Suite du récit.</p>
          </body>
        </html>
        """

        let opfXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Mon Livre</dc:title>
            <dc:creator>Auteur</dc:creator>
          </metadata>
          <manifest>
            <item id="c1" href="text/s01.xhtml" media-type="application/xhtml+xml"/>
            <item id="c2" href="text/s02.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine>
            <itemref idref="c1"/>
            <itemref idref="c2"/>
          </spine>
        </package>
        """

        let entries: [EPUBTestFixture.ArchiveEntrySpec] = [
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
            ),
            .init(path: "OEBPS/content.opf", data: Data(opfXML.utf8), compressionMethod: 8),
            .init(path: "OEBPS/text/s01.xhtml", data: Data(ch1XHTML.utf8), compressionMethod: 8),
            .init(path: "OEBPS/text/s02.xhtml", data: Data(ch2XHTML.utf8), compressionMethod: 8)
        ]

        let epubData = EPUBTestFixture.makeZIP(entries: entries)
        let (package, _) = try EPUBPackageParser.parse(data: epubData)

        XCTAssertEqual(package.chapters.count, 2)
        XCTAssertEqual(package.chapters[0].title, "Chapitre 1")
        XCTAssertEqual(package.chapters[1].title, "Section II")
    }

    func testTOCLessEPUBWithBookTitleInChapterHeadFallsBackToChapterNumberInOutline() throws {
        let ch1XHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>Les Misérables</title></head>
          <body><p>En 1815, M. Charles-François-Bienvenu Myriel était évêque de Digne.</p></body>
        </html>
        """

        let ch2XHTML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml">
          <head><title>les misérables</title></head>
          <body><p>Suite de l'histoire.</p></body>
        </html>
        """

        let opfXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Les Misérables</dc:title>
            <dc:creator>Victor Hugo</dc:creator>
          </metadata>
          <manifest>
            <item id="s1" href="text/part01.xhtml" media-type="application/xhtml+xml"/>
            <item id="s2" href="text/part02.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine>
            <itemref idref="s1"/>
            <itemref idref="s2"/>
          </spine>
        </package>
        """

        let entries: [EPUBTestFixture.ArchiveEntrySpec] = [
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
            ),
            .init(path: "OEBPS/content.opf", data: Data(opfXML.utf8), compressionMethod: 8),
            .init(path: "OEBPS/text/part01.xhtml", data: Data(ch1XHTML.utf8), compressionMethod: 8),
            .init(path: "OEBPS/text/part02.xhtml", data: Data(ch2XHTML.utf8), compressionMethod: 8)
        ]

        let epubData = EPUBTestFixture.makeZIP(entries: entries)
        let (package, _) = try EPUBPackageParser.parse(data: epubData)

        XCTAssertEqual(package.chapters.count, 2)
        XCTAssertNil(package.chapters[0].title)
        XCTAssertNil(package.chapters[1].title)
        XCTAssertEqual(package.outline.count, 2)
        XCTAssertEqual(package.outline[0].title, "Chapitre 1")
        XCTAssertEqual(package.outline[1].title, "Chapitre 2")
    }

    // MARK: - 3. Relative Path Resolution & Anti-Path-Traversal

    func testResolveRelativeArchivePathAndAntiTraversal() {
        XCTAssertEqual(
            EPUBPackageParser.resolveRelativeArchivePath("../images/pic.png", relativeTo: "OEBPS/text/ch1.xhtml"),
            "OEBPS/images/pic.png"
        )
        XCTAssertEqual(
            EPUBPackageParser.resolveRelativeArchivePath("text/ch1.xhtml#sec2?v=1", relativeTo: "OEBPS/content.opf"),
            "OEBPS/text/ch1.xhtml"
        )
        XCTAssertEqual(
            EPUBPackageParser.resolveRelativeArchivePath("./chapter%201.xhtml", relativeTo: "OEBPS/content.opf"),
            "OEBPS/chapter 1.xhtml"
        )
        XCTAssertEqual(
            EPUBPackageParser.resolveRelativeArchivePath("chapter1.xhtml", relativeTo: "content.opf"),
            "chapter1.xhtml"
        )

        // Reject traversal above archive root, external schemes, absolute paths, backslashes, null bytes
        XCTAssertNil(
            EPUBPackageParser.resolveRelativeArchivePath("../../../etc/passwd", relativeTo: "OEBPS/text/ch1.xhtml")
        )
        XCTAssertNil(
            EPUBPackageParser.resolveRelativeArchivePath("http://evil.com/x.png", relativeTo: "OEBPS/content.opf")
        )
        XCTAssertNil(
            EPUBPackageParser.resolveRelativeArchivePath("https://evil.com/x.png", relativeTo: "OEBPS/content.opf")
        )
        XCTAssertNil(
            EPUBPackageParser.resolveRelativeArchivePath("//evil.com/x.png", relativeTo: "OEBPS/content.opf")
        )
        XCTAssertNil(
            EPUBPackageParser.resolveRelativeArchivePath("javascript:alert(1)", relativeTo: "OEBPS/content.opf")
        )
        XCTAssertNil(
            EPUBPackageParser.resolveRelativeArchivePath("/etc/passwd", relativeTo: "OEBPS/content.opf")
        )
        XCTAssertNil(
            EPUBPackageParser.resolveRelativeArchivePath("text\\ch1.xhtml", relativeTo: "OEBPS/content.opf")
        )
        XCTAssertNil(
            EPUBPackageParser.resolveRelativeArchivePath("text/ch1\0.xhtml", relativeTo: "OEBPS/content.opf")
        )
        XCTAssertNil(
            EPUBPackageParser.resolveRelativeArchivePath("", relativeTo: "OEBPS/content.opf")
        )
    }

    // MARK: - 4. Rejection of DRM / Corrupted / Invalid / Empty-Spine EPUBs

    func testParserRejectsDRMCorruptedInvalidAndEmptySpineEPUBs() {
        let drmEPUB = EPUBTestFixture.makeEPUB(
            extraEntries: [
                .init(
                    path: "META-INF/rights.xml",
                    data: Data("<rights xmlns=\"http://ns.adobe.com/adept\"/>".utf8),
                    compressionMethod: 0
                )
            ]
        )
        XCTAssertThrowsError(try EPUBPackageParser.parse(data: drmEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .drmProtectedEPUB)
        }

        let missingContainerEPUB = EPUBTestFixture.makeEPUB(includeContainerXML: false)
        XCTAssertThrowsError(try EPUBPackageParser.parse(data: missingContainerEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEPUB)
        }

        let notAnArchive = Data("Not a ZIP file".utf8)
        XCTAssertThrowsError(try EPUBPackageParser.parse(data: notAnArchive)) { error in
            XCTAssertEqual(error as? VaultError, .invalidEPUBArchive)
        }

        let emptySpineEPUB = EPUBTestFixture.makeEPUB(chapterCount: 0)
        XCTAssertThrowsError(try EPUBPackageParser.parse(data: emptySpineEPUB)) { error in
            XCTAssertEqual(error as? VaultError, .emptyEPUBSpine)
        }
    }

    // MARK: - 5. DecryptedEPUBSession In-Memory Lifecycle

    func testDecryptedEPUBSessionExtractsInMemoryAndWipesOnClose() throws {
        let epubData = EPUBTestFixture.makeEPUB(
            title: "Session En Mémoire",
            author: "Auteur",
            chapterCount: 2,
            compressionMethod: 8,
            includeCover: true
        )

        let beforeFiles = try FileManager.default.contentsOfDirectory(
            at: tempRootDirectory,
            includingPropertiesForKeys: nil
        )

        let bookID = UUID()
        let session = try DecryptedEPUBSession(bookID: bookID, data: epubData)
        XCTAssertEqual(session.bookID, bookID)
        XCTAssertFalse(session.isClosed)
        XCTAssertEqual(session.sessionToken, session.sessionToken.lowercased())
        XCTAssertFalse(session.sessionToken.isEmpty)

        let package = try XCTUnwrap(session.package)
        XCTAssertEqual(package.chapters.count, 2)

        let chapter1Data = try session.resourceData(at: "OEBPS/text/chapter1.xhtml")
        let chapter1Text = try XCTUnwrap(String(data: chapter1Data, encoding: .utf8))
        XCTAssertTrue(chapter1Text.contains("Chapitre 1"))

        XCTAssertThrowsError(try session.resourceData(at: "OEBPS/text/missing.xhtml")) { error in
            XCTAssertEqual(error as? VaultError, .fileNotFound)
        }

        // Verify zero files were created on disk during session extraction
        let afterOpenFiles = try FileManager.default.contentsOfDirectory(
            at: tempRootDirectory,
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(beforeFiles, afterOpenFiles)

        // Close wipes package & blocks subsequent reads (idempotent)
        session.close()
        session.close()
        XCTAssertTrue(session.isClosed)
        XCTAssertNil(session.package)

        XCTAssertThrowsError(try session.resourceData(at: "OEBPS/text/chapter1.xhtml")) { error in
            XCTAssertEqual(error as? VaultError, .fileNotFound)
        }
    }

    // MARK: - Helpers

    private func makeCustomEPUB(
        version: String,
        title: String,
        author: String,
        chapterCount: Int,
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

        for index in 0..<chapterCount {
            let number = index + 1
            let itemID = "chap\(number)"
            let href = "text/chapter\(number).xhtml"
            let xhtml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml">
              <head><title>Chapitre \(number)</title></head>
              <body><h1>Chapitre \(number)</h1><p>Texte du chapitre \(number).</p></body>
            </html>
            """
            entries.append(.init(path: "OEBPS/\(href)", data: Data(xhtml.utf8), compressionMethod: 8))
            manifestLines.append(#"    <item id="\#(itemID)" href="\#(href)" media-type="application/xhtml+xml"/>"#)
            spineLines.append(#"    <itemref idref="\#(itemID)"/>"#)
        }

        for item in extraManifestItems {
            manifestLines.append("    \(item)")
        }

        let spineTag = spineTOCID.map { #"<spine toc="\#($0)">"# } ?? "<spine>"
        let opfXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="\(version)" unique-identifier="bookid">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>\(title)</dc:title>
            <dc:creator>\(author)</dc:creator>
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
