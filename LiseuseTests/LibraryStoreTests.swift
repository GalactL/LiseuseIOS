import CryptoKit
import Foundation
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Liseuse

final class LibraryStoreTests: XCTestCase {
    private var tempRootDirectory: URL!
    private var vaultDirectory: URL!
    private var inboxDirectory: URL!
    private var temporaryDirectory: URL!
    private var externalDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let fileManager = FileManager.default
        tempRootDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("liseuse-library-store-tests-\(UUID().uuidString)", isDirectory: true)
        vaultDirectory = tempRootDirectory.appendingPathComponent("vault", isDirectory: true)
        inboxDirectory = tempRootDirectory.appendingPathComponent("Documents/Inbox", isDirectory: true)
        temporaryDirectory = tempRootDirectory.appendingPathComponent("tmp", isDirectory: true)
        externalDirectory = tempRootDirectory.appendingPathComponent("External", isDirectory: true)

        try fileManager.createDirectory(at: inboxDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: externalDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRootDirectory,
           FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        tempRootDirectory = nil
        vaultDirectory = nil
        inboxDirectory = nil
        temporaryDirectory = nil
        externalDirectory = nil
        try super.tearDownWithError()
    }

    @MainActor
    private func makeStore(
        keyStore: InMemoryVaultKeyStore = InMemoryVaultKeyStore(),
        inboxDirectoryProvider: (() -> URL?)? = nil,
        temporaryDirectoryProvider: (() -> URL)? = nil
    ) -> LibraryStore {
        let vaultDir = vaultDirectory!
        let inboxDir = inboxDirectory!
        let tmpDir = temporaryDirectory!
        let inboxProvider = inboxDirectoryProvider ?? { inboxDir }
        let tmpProvider = temporaryDirectoryProvider ?? { tmpDir }
        return LibraryStore(
            vaultFactory: {
                try EncryptedVault(rootDirectory: vaultDir, keyStore: keyStore)
            },
            vaultResetter: {
                try EncryptedVault.resetVault(at: vaultDir, keyStore: keyStore)
            },
            inboxDirectoryProvider: inboxProvider,
            temporaryDirectoryProvider: tmpProvider
        )
    }

    // MARK: - 1. Import PDF & EPUB from disk

    @MainActor
    func testImportValidPDFAndEPUBFromDisk() throws {
        let store = makeStore()
        XCTAssertEqual(LibraryStore.supportedImportTypes, [.epub, .pdf])

        let pdfData = PDFTestFixture.makeValidPDF(
            pageCount: 4,
            title: "Guide de lecture PDF",
            author: "Camille Laurent"
        )
        let epubData = EPUBTestFixture.makeEPUB(
            title: "Voyage en EPUB",
            author: "Jules Verne",
            chapterCount: 3,
            compressionMethod: 8,
            includeCover: true
        )

        let pdfURL = externalDirectory.appendingPathComponent("guide.pdf")
        let epubURL = externalDirectory.appendingPathComponent("voyage.epub")
        try pdfData.write(to: pdfURL)
        try epubData.write(to: epubURL)

        store.importFile(at: pdfURL)
        store.importFile(at: epubURL)

        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 2)

        let importedPDF = try XCTUnwrap(store.books.first { $0.format == .pdf })
        XCTAssertEqual(importedPDF.title, "Guide de lecture PDF")
        XCTAssertEqual(importedPDF.author, "Camille Laurent")
        XCTAssertEqual(importedPDF.status, .toRead)
        XCTAssertEqual(importedPDF.pageCount, 4)
        XCTAssertTrue(importedPDF.hasThumbnail)

        let importedEPUB = try XCTUnwrap(store.books.first { $0.format == .epub })
        XCTAssertEqual(importedEPUB.title, "Voyage en EPUB")
        XCTAssertEqual(importedEPUB.author, "Jules Verne")
        XCTAssertEqual(importedEPUB.status, .toRead)
        XCTAssertEqual(importedEPUB.pageCount, 3)
        XCTAssertTrue(importedEPUB.hasThumbnail)

        // Thumbnails decrypted in memory
        let pdfThumb = try XCTUnwrap(store.thumbnailData(for: importedPDF.id))
        XCTAssertNotNil(UIImage(data: pdfThumb))
        XCTAssertEqual(store.thumbnailData(for: importedPDF.id), pdfThumb)

        let epubThumb = try XCTUnwrap(store.thumbnailData(for: importedEPUB.id))
        XCTAssertNotNil(UIImage(data: epubThumb))
        XCTAssertEqual(store.thumbnailData(for: importedEPUB.id), epubThumb)

        // Encrypted blobs exist in vault
        let fileManager = FileManager.default
        let encryptedPDFPath = vaultDirectory
            .appendingPathComponent("pdfs/\(importedPDF.id.uuidString).enc").path
        let encryptedEPUBPath = vaultDirectory
            .appendingPathComponent("epubs/\(importedEPUB.id.uuidString).enc").path
        let encryptedPDFThumbPath = vaultDirectory
            .appendingPathComponent("thumbnails/\(importedPDF.id.uuidString).enc").path
        let encryptedEPUBThumbPath = vaultDirectory
            .appendingPathComponent("thumbnails/\(importedEPUB.id.uuidString).enc").path

        XCTAssertTrue(fileManager.fileExists(atPath: encryptedPDFPath))
        XCTAssertTrue(fileManager.fileExists(atPath: encryptedEPUBPath))
        XCTAssertTrue(fileManager.fileExists(atPath: encryptedPDFThumbPath))
        XCTAssertTrue(fileManager.fileExists(atPath: encryptedEPUBThumbPath))

        // External files outside Inbox must remain untouched
        XCTAssertTrue(fileManager.fileExists(atPath: pdfURL.path))
        XCTAssertTrue(fileManager.fileExists(atPath: epubURL.path))
    }

    // MARK: - 2. Inbox plaintext cleanup

    @MainActor
    func testInboxPlaintextCleanupOnSuccessDuplicateAndFailure() throws {
        let store = makeStore()
        let fileManager = FileManager.default

        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 2, title: "Inbox PDF")
        let epubData = EPUBTestFixture.makeEPUB(title: "Inbox EPUB", chapterCount: 2)

        let inboxPDFURL = inboxDirectory.appendingPathComponent("inbox-book.pdf")
        let inboxEPUBURL = inboxDirectory.appendingPathComponent("inbox-book.epub")
        try pdfData.write(to: inboxPDFURL)
        try epubData.write(to: inboxEPUBURL)

        store.importFile(at: inboxPDFURL)
        store.importFile(at: inboxEPUBURL)

        XCTAssertEqual(store.books.count, 2)
        XCTAssertFalse(fileManager.fileExists(atPath: inboxPDFURL.path))
        XCTAssertFalse(fileManager.fileExists(atPath: inboxEPUBURL.path))

        // Duplicate import from Inbox must still delete the plaintext Inbox copy
        let inboxDuplicateURL = inboxDirectory.appendingPathComponent("inbox-duplicate.pdf")
        try pdfData.write(to: inboxDuplicateURL)

        store.importFile(at: inboxDuplicateURL)
        XCTAssertNotNil(store.pendingDuplicate)
        XCTAssertFalse(fileManager.fileExists(atPath: inboxDuplicateURL.path))
        store.cancelPendingDuplicate()

        // Invalid/corrupted file in Inbox must still be deleted from Inbox
        let inboxCorruptedURL = inboxDirectory.appendingPathComponent("inbox-corrupted.pdf")
        try Data("%PDF-1.7\ncorrupted-payload".utf8).write(to: inboxCorruptedURL)

        store.importFile(at: inboxCorruptedURL)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(fileManager.fileExists(atPath: inboxCorruptedURL.path))
    }

    @MainActor
    func testInboxContainmentPreventsDeletingSiblingSymlinkOrTraversalFiles() throws {
        let store = makeStore()
        let fileManager = FileManager.default
        let documentsDirectory = tempRootDirectory.appendingPathComponent("Documents", isDirectory: true)

        // 1. Sibling directory Documents/Inbox2/book.pdf must be imported and NOT deleted
        let inbox2Directory = documentsDirectory.appendingPathComponent("Inbox2", isDirectory: true)
        try fileManager.createDirectory(at: inbox2Directory, withIntermediateDirectories: true)
        let siblingPDFURL = inbox2Directory.appendingPathComponent("book.pdf")
        try PDFTestFixture.makeValidPDF(pageCount: 2, title: "Sibling Inbox2 PDF").write(to: siblingPDFURL)

        store.importFile(at: siblingPDFURL)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 1)
        XCTAssertTrue(fileManager.fileExists(atPath: siblingPDFURL.path))

        // 2. Symlink inside Inbox/ pointing to External/target.pdf must NOT delete External/target.pdf
        let externalTargetURL = externalDirectory.appendingPathComponent("target.pdf")
        try PDFTestFixture.makeValidPDF(pageCount: 2, title: "Symlink External Target PDF").write(to: externalTargetURL)
        let inboxSymlinkURL = inboxDirectory.appendingPathComponent("symlink-target.pdf")
        try fileManager.createSymbolicLink(at: inboxSymlinkURL, withDestinationURL: externalTargetURL)

        store.importFile(at: inboxSymlinkURL)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 2)
        XCTAssertTrue(fileManager.fileExists(atPath: externalTargetURL.path))

        // 3. Traversal path Inbox/../External/book.pdf must NOT delete the external file
        let documentsExternalDirectory = documentsDirectory.appendingPathComponent("External", isDirectory: true)
        try fileManager.createDirectory(at: documentsExternalDirectory, withIntermediateDirectories: true)
        let traversalTargetURL = documentsExternalDirectory.appendingPathComponent("book.pdf")
        try PDFTestFixture.makeValidPDF(pageCount: 2, title: "Traversal External PDF").write(to: traversalTargetURL)
        let traversalURL = inboxDirectory
            .appendingPathComponent("..")
            .appendingPathComponent("External")
            .appendingPathComponent("book.pdf")

        store.importFile(at: traversalURL)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 3)
        XCTAssertTrue(fileManager.fileExists(atPath: traversalTargetURL.path))

        // 4. Genuine file directly inside Inbox/real.pdf MUST still be deleted
        let realInboxURL = inboxDirectory.appendingPathComponent("real.pdf")
        try PDFTestFixture.makeValidPDF(pageCount: 2, title: "Real Inbox PDF").write(to: realInboxURL)

        store.importFile(at: realInboxURL)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 4)
        XCTAssertFalse(fileManager.fileExists(atPath: realInboxURL.path))
    }

    @MainActor
    func testSceneTemporaryInboxCleanupAndContainment() throws {
        let store = makeStore()
        let fileManager = FileManager.default

        let sceneInboxDirectory = temporaryDirectory.appendingPathComponent("com.galactl.liseuse-Inbox", isDirectory: true)
        try fileManager.createDirectory(at: sceneInboxDirectory, withIntermediateDirectories: true)

        // 1. Valid PDF in tmp/<bundle-id>-Inbox/ is imported and deleted
        let mailSharePDFURL = sceneInboxDirectory.appendingPathComponent("mail-share.pdf")
        try PDFTestFixture.makeValidPDF(pageCount: 2, title: "Mail Share PDF").write(to: mailSharePDFURL)

        store.importFile(at: mailSharePDFURL)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 1)
        XCTAssertFalse(fileManager.fileExists(atPath: mailSharePDFURL.path))

        // 2. Valid EPUB in tmp/<bundle-id>-Inbox/ is imported and deleted
        let messagesShareEPUBURL = sceneInboxDirectory.appendingPathComponent("messages-share.epub")
        try EPUBTestFixture.makeEPUB(title: "Messages Share EPUB", chapterCount: 2).write(to: messagesShareEPUBURL)

        store.importFile(at: messagesShareEPUBURL)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 2)
        XCTAssertFalse(fileManager.fileExists(atPath: messagesShareEPUBURL.path))

        // 3. Corrupted file in tmp/<bundle-id>-Inbox/ fails import but is still deleted
        let corruptedShareURL = sceneInboxDirectory.appendingPathComponent("corrupted-share.pdf")
        try Data("%PDF-1.7\ncorrupted-scene-inbox".utf8).write(to: corruptedShareURL)

        store.importFile(at: corruptedShareURL)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 2)
        XCTAssertFalse(fileManager.fileExists(atPath: corruptedShareURL.path))

        // 4. File in tmp/other-folder/keep.pdf must NOT be deleted
        let otherFolderDirectory = temporaryDirectory.appendingPathComponent("other-folder", isDirectory: true)
        try fileManager.createDirectory(at: otherFolderDirectory, withIntermediateDirectories: true)
        let otherFolderPDFURL = otherFolderDirectory.appendingPathComponent("keep.pdf")
        try PDFTestFixture.makeValidPDF(pageCount: 2, title: "Other Folder PDF").write(to: otherFolderPDFURL)

        store.importFile(at: otherFolderPDFURL)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 3)
        XCTAssertTrue(fileManager.fileExists(atPath: otherFolderPDFURL.path))

        // 5. File in tmp/com.galactl.liseuse-Inbox2/keep.pdf must NOT be deleted
        let siblingSceneInboxDirectory = temporaryDirectory.appendingPathComponent("com.galactl.liseuse-Inbox2", isDirectory: true)
        try fileManager.createDirectory(at: siblingSceneInboxDirectory, withIntermediateDirectories: true)
        let siblingScenePDFURL = siblingSceneInboxDirectory.appendingPathComponent("keep.pdf")
        try PDFTestFixture.makeValidPDF(pageCount: 2, title: "Sibling Scene Inbox2 PDF").write(to: siblingScenePDFURL)

        store.importFile(at: siblingScenePDFURL)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 4)
        XCTAssertTrue(fileManager.fileExists(atPath: siblingScenePDFURL.path))

        // 6. Symlink inside tmp/com.galactl.liseuse-Inbox/ pointing to External/ must NOT delete external target
        let externalTargetURL = externalDirectory.appendingPathComponent("scene-symlink-target.pdf")
        try PDFTestFixture.makeValidPDF(pageCount: 2, title: "Scene Symlink External PDF").write(to: externalTargetURL)
        let sceneSymlinkURL = sceneInboxDirectory.appendingPathComponent("symlink-external.pdf")
        try fileManager.createSymbolicLink(at: sceneSymlinkURL, withDestinationURL: externalTargetURL)

        store.importFile(at: sceneSymlinkURL)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 5)
        XCTAssertTrue(fileManager.fileExists(atPath: externalTargetURL.path))

        // 7. File directly in tmp/ (only 1 component under tmp/) must NOT be deleted
        let directTmpPDFURL = temporaryDirectory.appendingPathComponent("direct-tmp.pdf")
        try PDFTestFixture.makeValidPDF(pageCount: 2, title: "Direct Tmp PDF").write(to: directTmpPDFURL)

        store.importFile(at: directTmpPDFURL)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.count, 6)
        XCTAssertTrue(fileManager.fileExists(atPath: directTmpPDFURL.path))
    }

    // MARK: - 3. Duplicate SHA-256 handling

    @MainActor
    func testDuplicateSHA256OpenExistingAndConfirmCopy() throws {
        let store = makeStore()

        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 3, title: "Doublon PDF")
        let epubData = EPUBTestFixture.makeEPUB(title: "Doublon EPUB", chapterCount: 2)

        let originalPDF = try XCTUnwrap(store.importData(pdfData, fileExtension: "pdf"))
        let originalEPUB = try XCTUnwrap(store.importData(epubData, fileExtension: "epub"))
        XCTAssertEqual(store.books.count, 2)

        // Second import of identical PDF populates pendingDuplicate without errorMessage
        let duplicateResultPDF = store.importData(pdfData, fileExtension: "pdf", suggestedTitle: "Doublon PDF")
        XCTAssertNil(duplicateResultPDF)
        XCTAssertNil(store.errorMessage)
        let pendingPDF = try XCTUnwrap(store.pendingDuplicate)
        XCTAssertEqual(pendingPDF.existingBook.id, originalPDF.id)
        XCTAssertEqual(pendingPDF.sha256, originalPDF.sha256)
        XCTAssertEqual(store.books.count, 2)

        // Open existing duplicate -> updates lastOpenedAt and selects book
        store.openExistingDuplicate()
        XCTAssertNil(store.pendingDuplicate)
        XCTAssertEqual(store.selectedBookToOpen?.id, originalPDF.id)
        XCTAssertNotNil(store.selectedBookToOpen?.lastOpenedAt)
        let updatedPDF = try XCTUnwrap(store.books.first { $0.id == originalPDF.id })
        XCTAssertNotNil(updatedPDF.lastOpenedAt)

        // Second import of identical EPUB -> confirmImportDuplicateCopy creates a distinct copy
        let duplicateResultEPUB = store.importData(epubData, fileExtension: "epub", suggestedTitle: "Doublon EPUB")
        XCTAssertNil(duplicateResultEPUB)
        XCTAssertEqual(store.pendingDuplicate?.existingBook.id, originalEPUB.id)

        let secondCopy = try XCTUnwrap(store.confirmImportDuplicateCopy())
        XCTAssertNil(store.pendingDuplicate)
        XCTAssertNotEqual(secondCopy.id, originalEPUB.id)
        XCTAssertEqual(secondCopy.sha256, originalEPUB.sha256)
        XCTAssertEqual(store.books.count, 3)

        // Cancel pending duplicate leaves library unchanged
        _ = store.importData(pdfData, fileExtension: "pdf")
        XCTAssertNotNil(store.pendingDuplicate)
        store.cancelPendingDuplicate()
        XCTAssertNil(store.pendingDuplicate)
        XCTAssertEqual(store.books.count, 3)
    }

    // MARK: - 4. Invalid, locked, and DRM files

    @MainActor
    func testInvalidLockedAndDRMFilesSetFrenchErrorMessage() throws {
        let store = makeStore()

        let lockedPDF = try PDFTestFixture.makePasswordProtectedPDF()
        XCTAssertNil(store.importData(lockedPDF, fileExtension: "pdf"))
        XCTAssertEqual(store.errorMessage, VaultError.passwordProtectedPDF.localizedDescription)
        XCTAssertTrue(store.books.isEmpty)

        let drmXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"
                    xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
          <enc:EncryptedData>
            <enc:EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/>
            <enc:CipherData>
              <enc:CipherReference URI="OEBPS/text/chapter1.xhtml"/>
            </enc:CipherData>
          </enc:EncryptedData>
        </encryption>
        """
        let drmEPUB = EPUBTestFixture.makeEPUB(title: "Protégé DRM", encryptionXML: drmXML)
        XCTAssertNil(store.importData(drmEPUB, fileExtension: "epub"))
        XCTAssertEqual(store.errorMessage, VaultError.drmProtectedEPUB.localizedDescription)
        XCTAssertTrue(store.books.isEmpty)

        XCTAssertNil(store.importData(Data("texte simple".utf8), fileExtension: "txt"))
        XCTAssertEqual(store.errorMessage, VaultError.unsupportedFileFormat.localizedDescription)
        XCTAssertTrue(store.books.isEmpty)

        let missingURL = externalDirectory.appendingPathComponent("absent.pdf")
        store.importFile(at: missingURL)
        XCTAssertEqual(store.errorMessage, VaultError.ioFailure.localizedDescription)
        XCTAssertTrue(store.books.isEmpty)
    }

    // MARK: - 5. Filters & persistence across reload

    @MainActor
    func testFiltersAndPersistenceAcrossStoreReload() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)

        XCTAssertEqual(LibraryStatusFilter.all.title, "Tous")
        XCTAssertEqual(LibraryStatusFilter.reading.title, "En cours")
        XCTAssertEqual(LibraryStatusFilter.toRead.title, "À lire")
        XCTAssertEqual(LibraryStatusFilter.finished.title, "Terminé")
        XCTAssertEqual(LibraryStatusFilter.favorites.title, "Favoris")

        let bookToRead = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 3, title: "Livre À Lire"), fileExtension: "pdf")
        )
        let bookReading = try XCTUnwrap(
            store.importData(EPUBTestFixture.makeEPUB(title: "Livre En Cours", chapterCount: 4), fileExtension: "epub")
        )
        let bookFinished = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 2, title: "Livre Terminé"), fileExtension: "pdf")
        )

        store.setStatus(.reading, for: bookReading.id)
        store.setStatus(.finished, for: bookFinished.id)
        store.toggleFavorite(id: bookReading.id)
        store.toggleFavorite(id: bookFinished.id)

        // Continue reading falls back to most recently added .reading book when none has lastOpenedAt
        XCTAssertEqual(store.continueReadingBook?.id, bookReading.id)

        // Opening a book promotes it as continueReadingBook
        store.openBook(bookToRead)
        XCTAssertEqual(store.continueReadingBook?.id, bookToRead.id)

        let shelfFiction = try XCTUnwrap(store.createShelf(name: "Fiction"))
        let shelfEssais = try XCTUnwrap(store.createShelf(name: "Essais"))
        store.toggleShelf(shelfFiction.id, forBook: bookReading.id)
        store.toggleShelf(shelfFiction.id, forBook: bookFinished.id)
        store.toggleShelf(shelfEssais.id, forBook: bookToRead.id)

        // Status & favorites filters
        store.selectedFilter = .all
        XCTAssertEqual(store.filteredBooks.count, 3)

        store.selectedFilter = .toRead
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookToRead.id])

        store.selectedFilter = .reading
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookReading.id])

        store.selectedFilter = .finished
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookFinished.id])

        store.selectedFilter = .favorites
        XCTAssertEqual(Set(store.filteredBooks.map(\.id)), Set([bookReading.id, bookFinished.id]))

        // Shelf filter combined with status filter
        store.selectedFilter = .all
        store.selectedShelfID = shelfFiction.id
        XCTAssertEqual(Set(store.filteredBooks.map(\.id)), Set([bookReading.id, bookFinished.id]))

        store.selectedFilter = .finished
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookFinished.id])

        // Fresh LibraryStore backed by same vault & keyStore persists everything
        let reloadedStore = makeStore(keyStore: keyStore)
        XCTAssertEqual(reloadedStore.books.count, 3)
        XCTAssertEqual(reloadedStore.shelves.map(\.name), ["Fiction", "Essais"])

        let reloadedReading = try XCTUnwrap(reloadedStore.books.first { $0.id == bookReading.id })
        XCTAssertEqual(reloadedReading.status, .reading)
        XCTAssertTrue(reloadedReading.isFavorite)
        XCTAssertEqual(reloadedReading.shelfIDs, [shelfFiction.id])

        let reloadedFinished = try XCTUnwrap(reloadedStore.books.first { $0.id == bookFinished.id })
        XCTAssertEqual(reloadedFinished.status, .finished)
        XCTAssertTrue(reloadedFinished.isFavorite)
        XCTAssertEqual(reloadedFinished.shelfIDs, [shelfFiction.id])

        let reloadedToRead = try XCTUnwrap(reloadedStore.books.first { $0.id == bookToRead.id })
        XCTAssertEqual(reloadedToRead.status, .toRead)
        XCTAssertFalse(reloadedToRead.isFavorite)
        XCTAssertEqual(reloadedToRead.shelfIDs, [shelfEssais.id])
        XCTAssertNotNil(reloadedToRead.lastOpenedAt)
    }

    // MARK: - 6. Automatic & manual status transitions

    @MainActor
    func testAutomaticAndManualStatusTransitions() throws {
        // Pure unit checks for LibraryStatusTransition
        let singlePagePDFStart = Book(
            title: "Une page",
            sha256: String(repeating: "1", count: 64),
            fileSizeBytes: 100,
            format: .pdf,
            pageCount: 1,
            currentPageIndex: 0
        )
        XCTAssertEqual(LibraryStatusTransition.automaticStatus(for: singlePagePDFStart), .toRead)

        var singlePagePDFDone = singlePagePDFStart
        singlePagePDFDone.currentPageIndex = 1
        XCTAssertEqual(LibraryStatusTransition.automaticStatus(for: singlePagePDFDone), .finished)

        let zeroPagePDF = Book(
            title: "Zero",
            sha256: String(repeating: "2", count: 64),
            fileSizeBytes: 100,
            format: .pdf,
            pageCount: 0,
            status: .reading
        )
        XCTAssertEqual(LibraryStatusTransition.automaticStatus(for: zeroPagePDF), .reading)

        // End-to-end transitions via LibraryStore.updateProgress
        let store = makeStore()
        let pdfBook = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 4, title: "Progression PDF"), fileExtension: "pdf")
        )
        let epubBook = try XCTUnwrap(
            store.importData(EPUBTestFixture.makeEPUB(title: "Progression EPUB", chapterCount: 3), fileExtension: "epub")
        )

        // PDF: toRead -> reading -> finished -> manual override to .toRead
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.status, .toRead)

        store.updateProgress(for: pdfBook.id, pageIndex: 1)
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.status, .reading)

        store.updateProgress(for: pdfBook.id, pageIndex: 3)
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.status, .finished)

        store.setStatus(.toRead, for: pdfBook.id)
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.status, .toRead)

        // EPUB: toRead -> reading -> finished -> manual override to .toRead
        XCTAssertEqual(store.books.first { $0.id == epubBook.id }?.status, .toRead)

        store.updateProgress(for: epubBook.id, chapterIndex: 0, chapterProgress: 0.4)
        XCTAssertEqual(store.books.first { $0.id == epubBook.id }?.status, .reading)

        store.updateProgress(for: epubBook.id, chapterIndex: 2, chapterProgress: 1.0)
        XCTAssertEqual(store.books.first { $0.id == epubBook.id }?.status, .finished)

        // Moving progress back from finished updates status to reading
        store.updateProgress(for: epubBook.id, chapterIndex: 1, chapterProgress: 0.2)
        XCTAssertEqual(store.books.first { $0.id == epubBook.id }?.status, .reading)

        store.setStatus(.toRead, for: epubBook.id)
        XCTAssertEqual(store.books.first { $0.id == epubBook.id }?.status, .toRead)
    }

    // MARK: - 7. Rename, shelf CRUD, and permanent deletion

    @MainActor
    func testRenameShelfCRUDAndPermanentDeletion() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)

        let pdfBook = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 2, title: "Ancien PDF", author: "Ancien"), fileExtension: "pdf")
        )
        let epubBook = try XCTUnwrap(
            store.importData(EPUBTestFixture.makeEPUB(title: "Ancien EPUB", author: "Auteur Initial"), fileExtension: "epub")
        )

        // Populate thumbnail cache
        XCTAssertNotNil(store.thumbnailData(for: pdfBook.id))
        XCTAssertNotNil(store.thumbnailData(for: epubBook.id))

        // Rename book & ignore empty title / normalize blank author
        store.renameBook(id: pdfBook.id, title: "   ", author: "Ignoré")
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.title, "Ancien PDF")

        store.renameBook(id: pdfBook.id, title: "  Nouveau Titre PDF  ", author: "   ")
        let renamedPDF = try XCTUnwrap(store.books.first { $0.id == pdfBook.id })
        XCTAssertEqual(renamedPDF.title, "Nouveau Titre PDF")
        XCTAssertNil(renamedPDF.author)

        store.renameBook(id: epubBook.id, title: "Nouveau EPUB", author: "  Nouvel Auteur  ")
        let renamedEPUB = try XCTUnwrap(store.books.first { $0.id == epubBook.id })
        XCTAssertEqual(renamedEPUB.title, "Nouveau EPUB")
        XCTAssertEqual(renamedEPUB.author, "Nouvel Auteur")

        // Shelf CRUD
        XCTAssertNil(store.createShelf(name: "   "))
        let shelf = try XCTUnwrap(store.createShelf(name: "  Classiques  "))
        XCTAssertEqual(shelf.name, "Classiques")

        store.renameShelf(id: shelf.id, name: "   ")
        XCTAssertEqual(store.shelves.first { $0.id == shelf.id }?.name, "Classiques")

        store.renameShelf(id: shelf.id, name: "  Grands Classiques  ")
        XCTAssertEqual(store.shelves.first { $0.id == shelf.id }?.name, "Grands Classiques")

        store.toggleShelf(shelf.id, forBook: pdfBook.id)
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.shelfIDs, [shelf.id])
        store.selectedShelfID = shelf.id

        store.deleteShelf(id: shelf.id)
        XCTAssertTrue(store.shelves.isEmpty)
        XCTAssertNil(store.selectedShelfID)
        XCTAssertTrue(store.books.first { $0.id == pdfBook.id }?.shelfIDs.isEmpty == true)

        // Attach bookmark & reading session to PDF directly in vault to verify cascade deletion
        let directVault = try EncryptedVault(rootDirectory: vaultDirectory, keyStore: keyStore)
        var catalog = try directVault.loadCatalog()
        catalog.bookmarks.append(Bookmark(bookID: pdfBook.id, pageIndex: 1, excerpt: "Passage"))
        catalog.readingSessions.append(
            ReadingSession(
                bookID: pdfBook.id,
                startedAt: Date().addingTimeInterval(-300),
                endedAt: Date(),
                activeDurationSeconds: 300
            )
        )
        try directVault.saveCatalog(catalog)

        store.openBook(pdfBook)
        XCTAssertEqual(store.selectedBookToOpen?.id, pdfBook.id)

        // Permanently delete both books
        store.deleteBook(id: pdfBook.id)
        store.deleteBook(id: epubBook.id)

        XCTAssertTrue(store.books.isEmpty)
        XCTAssertNil(store.selectedBookToOpen)
        XCTAssertNil(store.thumbnailData(for: pdfBook.id))
        XCTAssertNil(store.thumbnailData(for: epubBook.id))

        let fileManager = FileManager.default
        XCTAssertFalse(fileManager.fileExists(atPath: vaultDirectory.appendingPathComponent("pdfs/\(pdfBook.id.uuidString).enc").path))
        XCTAssertFalse(fileManager.fileExists(atPath: vaultDirectory.appendingPathComponent("thumbnails/\(pdfBook.id.uuidString).enc").path))
        XCTAssertFalse(fileManager.fileExists(atPath: vaultDirectory.appendingPathComponent("epubs/\(epubBook.id.uuidString).enc").path))
        XCTAssertFalse(fileManager.fileExists(atPath: vaultDirectory.appendingPathComponent("thumbnails/\(epubBook.id.uuidString).enc").path))

        let finalCatalog = try directVault.loadCatalog()
        XCTAssertTrue(finalCatalog.books.isEmpty)
        XCTAssertTrue(finalCatalog.bookmarks.isEmpty)
        XCTAssertTrue(finalCatalog.readingSessions.isEmpty)
    }

    // MARK: - 8. Key-mismatch state & resetVault() recovery

    @MainActor
    func testKeyMismatchStateAndResetVaultRecovery() throws {
        let originalKeyStore = InMemoryVaultKeyStore()
        let initialStore = makeStore(keyStore: originalKeyStore)
        _ = try XCTUnwrap(
            initialStore.importData(PDFTestFixture.makeValidPDF(pageCount: 2, title: "Avant réinstallation"), fileExtension: "pdf")
        )
        XCTAssertEqual(initialStore.books.count, 1)

        // Open same vault with a different key -> keyMismatch, no crash
        let wrongKeyStore = InMemoryVaultKeyStore(initialKey: KeychainMasterKeyStore.generateMasterKey())
        let mismatchedStore = makeStore(keyStore: wrongKeyStore)

        XCTAssertTrue(mismatchedStore.isKeyMismatch)
        XCTAssertEqual(mismatchedStore.errorMessage, VaultError.keyMismatch.localizedDescription)
        XCTAssertTrue(mismatchedStore.books.isEmpty)

        // Importing while mismatched returns nil and keeps keyMismatch error
        XCTAssertNil(
            mismatchedStore.importData(PDFTestFixture.makeValidPDF(pageCount: 1, title: "Refusé"), fileExtension: "pdf")
        )
        XCTAssertEqual(mismatchedStore.errorMessage, VaultError.keyMismatch.localizedDescription)

        // resetVault() recovers cleanly to an empty usable vault
        mismatchedStore.resetVault()
        XCTAssertFalse(mismatchedStore.isKeyMismatch)
        XCTAssertNil(mismatchedStore.errorMessage)
        XCTAssertTrue(mismatchedStore.books.isEmpty)

        let recoveredBook = try XCTUnwrap(
            mismatchedStore.importData(PDFTestFixture.makeValidPDF(pageCount: 2, title: "Après réinitialisation"), fileExtension: "pdf")
        )
        XCTAssertEqual(recoveredBook.title, "Après réinitialisation")
        XCTAssertEqual(mismatchedStore.books.count, 1)
    }
}
