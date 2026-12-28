import CryptoKit
import Foundation
import Observation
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
    private var testUserDefaultsSuiteName: String!
    private var testUserDefaults: UserDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let fileManager = FileManager.default
        tempRootDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("liseuse-library-store-tests-\(UUID().uuidString)", isDirectory: true)
        vaultDirectory = tempRootDirectory.appendingPathComponent("vault", isDirectory: true)
        inboxDirectory = tempRootDirectory.appendingPathComponent("Documents/Inbox", isDirectory: true)
        temporaryDirectory = tempRootDirectory.appendingPathComponent("tmp", isDirectory: true)
        externalDirectory = tempRootDirectory.appendingPathComponent("External", isDirectory: true)

        testUserDefaultsSuiteName = "liseuse.library.store.tests.\(UUID().uuidString)"
        testUserDefaults = UserDefaults(suiteName: testUserDefaultsSuiteName)!
        testUserDefaults.removePersistentDomain(forName: testUserDefaultsSuiteName)

        try fileManager.createDirectory(at: inboxDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: externalDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let testUserDefaultsSuiteName {
            testUserDefaults?.removePersistentDomain(forName: testUserDefaultsSuiteName)
        }
        testUserDefaults = nil
        testUserDefaultsSuiteName = nil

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
        temporaryDirectoryProvider: (() -> URL)? = nil,
        userDefaults: UserDefaults? = nil
    ) -> LibraryStore {
        let vaultDir = vaultDirectory!
        let inboxDir = inboxDirectory!
        let tmpDir = temporaryDirectory!
        let inboxProvider = inboxDirectoryProvider ?? { inboxDir }
        let tmpProvider = temporaryDirectoryProvider ?? { tmpDir }
        let defaults = userDefaults ?? testUserDefaults!
        return LibraryStore(
            vaultFactory: {
                try EncryptedVault(rootDirectory: vaultDir, keyStore: keyStore)
            },
            vaultResetter: {
                try EncryptedVault.resetVault(at: vaultDir, keyStore: keyStore)
            },
            inboxDirectoryProvider: inboxProvider,
            temporaryDirectoryProvider: tmpProvider,
            userDefaults: defaults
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

        XCTAssertEqual(
            LibraryStatusFilter.allCases,
            [.all, .reading, .paused, .toRead, .finished, .favorites]
        )
        XCTAssertEqual(LibraryStatusFilter.all.title, "Tous")
        XCTAssertEqual(LibraryStatusFilter.reading.title, "En cours")
        XCTAssertEqual(LibraryStatusFilter.paused.title, "En pause")
        XCTAssertEqual(LibraryStatusFilter.toRead.title, "À lire")
        XCTAssertEqual(LibraryStatusFilter.finished.title, "Terminé")
        XCTAssertEqual(LibraryStatusFilter.favorites.title, "Favoris")

        let bookToRead = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 3, title: "Livre À Lire"), fileExtension: "pdf")
        )
        let bookReading = try XCTUnwrap(
            store.importData(EPUBTestFixture.makeEPUB(title: "Livre En Cours", chapterCount: 4), fileExtension: "epub")
        )
        let bookPaused = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 5, title: "Livre En Pause"), fileExtension: "pdf")
        )
        let bookFinished = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 2, title: "Livre Terminé"), fileExtension: "pdf")
        )

        store.setStatus(.reading, for: bookReading.id)
        store.setStatus(.paused, for: bookPaused.id)
        store.setStatus(.finished, for: bookFinished.id)
        store.toggleFavorite(id: bookReading.id)
        store.toggleFavorite(id: bookFinished.id)

        // Continue reading prioritizes .reading books over non-.reading opened books
        XCTAssertEqual(store.continueReadingBook?.id, bookReading.id)

        // Opening a .toRead book records lastOpenedAt, while .reading book still takes priority
        store.openBook(bookToRead)
        XCTAssertEqual(store.continueReadingBook?.id, bookReading.id)

        let shelfFiction = try XCTUnwrap(store.createShelf(name: "Fiction"))
        let shelfEssais = try XCTUnwrap(store.createShelf(name: "Essais"))
        store.toggleShelf(shelfFiction.id, forBook: bookReading.id)
        store.toggleShelf(shelfFiction.id, forBook: bookFinished.id)
        store.toggleShelf(shelfEssais.id, forBook: bookToRead.id)

        // Status & favorites filters
        store.selectedFilter = .all
        XCTAssertEqual(store.filteredBooks.count, 4)

        store.selectedFilter = .toRead
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookToRead.id])

        store.selectedFilter = .reading
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookReading.id])

        store.selectedFilter = .paused
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookPaused.id])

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
        XCTAssertEqual(reloadedStore.books.count, 4)
        XCTAssertEqual(reloadedStore.shelves.map(\.name), ["Fiction", "Essais"])

        let reloadedReading = try XCTUnwrap(reloadedStore.books.first { $0.id == bookReading.id })
        XCTAssertEqual(reloadedReading.status, .reading)
        XCTAssertTrue(reloadedReading.isFavorite)
        XCTAssertEqual(reloadedReading.shelfIDs, [shelfFiction.id])

        let reloadedPaused = try XCTUnwrap(reloadedStore.books.first { $0.id == bookPaused.id })
        XCTAssertEqual(reloadedPaused.status, .paused)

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

    // MARK: - 9. Continue reading priority (excluding .paused & .finished)

    @MainActor
    func testContinueReadingBookExcludesPausedAndFinished() throws {
        let store = makeStore()

        let pausedBook = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 4, title: "En pause"), fileExtension: "pdf")
        )
        let finishedBook = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 3, title: "Terminé"), fileExtension: "pdf")
        )
        let toReadBook = try XCTUnwrap(
            store.importData(EPUBTestFixture.makeEPUB(title: "À lire ouvert", chapterCount: 3), fileExtension: "epub")
        )

        store.setStatus(.paused, for: pausedBook.id)
        store.setStatus(.finished, for: finishedBook.id)
        store.openBook(pausedBook)
        store.openBook(finishedBook)

        // Neither .paused nor .finished qualifies for continueReadingBook
        XCTAssertNil(store.continueReadingBook)

        // Opening a .toRead book makes it the fallback when no .reading book exists
        store.openBook(toReadBook)
        XCTAssertEqual(store.continueReadingBook?.id, toReadBook.id)

        // Once a book is .reading, it takes precedence over .toRead
        let readingBook = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 6, title: "En cours"), fileExtension: "pdf")
        )
        store.setStatus(.reading, for: readingBook.id)
        XCTAssertEqual(store.continueReadingBook?.id, readingBook.id)

        // Pausing the reading book falls back to the opened .toRead book
        store.setStatus(.paused, for: readingBook.id)
        XCTAssertEqual(store.continueReadingBook?.id, toReadBook.id)
    }

    // MARK: - 10. Reading state status preservation & theme sync

    @MainActor
    func testSaveReadingStatePreservesStatusUnlessPositionAdvanced() throws {
        let store = makeStore()

        let pdfBook = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 5, title: "PDF Statut"), fileExtension: "pdf")
        )
        let epubBook = try XCTUnwrap(
            store.importData(EPUBTestFixture.makeEPUB(title: "EPUB Statut", chapterCount: 4), fileExtension: "epub")
        )

        store.setStatus(.paused, for: pdfBook.id)
        store.setStatus(.paused, for: epubBook.id)

        // Saving with default didAdvancePosition: false preserves .paused
        store.savePDFReadingState(
            bookID: pdfBook.id,
            currentPageIndex: 2,
            preferredTheme: .nuit,
            autoCropMargins: true
        )
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.status, .paused)
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.currentPageIndex, 2)
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.preferredTheme, .nuit)

        store.saveEPUBReadingState(
            bookID: epubBook.id,
            currentChapterIndex: 1,
            chapterProgressFraction: 0.5,
            preferredTheme: .sepia
        )
        XCTAssertEqual(store.books.first { $0.id == epubBook.id }?.status, .paused)
        XCTAssertEqual(store.books.first { $0.id == epubBook.id }?.currentChapterIndex, 1)
        XCTAssertEqual(store.books.first { $0.id == epubBook.id }?.preferredTheme, .sepia)

        // Saving with didAdvancePosition: true updates status automatically
        store.savePDFReadingState(
            bookID: pdfBook.id,
            currentPageIndex: 3,
            preferredTheme: .nuit,
            autoCropMargins: true,
            didAdvancePosition: true
        )
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.status, .reading)

        store.saveEPUBReadingState(
            bookID: epubBook.id,
            currentChapterIndex: 3,
            chapterProgressFraction: 1.0,
            preferredTheme: .sepia,
            didAdvancePosition: true
        )
        XCTAssertEqual(store.books.first { $0.id == epubBook.id }?.status, .finished)
    }

    @MainActor
    func testSyncReadingThemesAcrossAppearanceModes() throws {
        let store = makeStore()

        let nilThemeBook = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 2, title: "Défaut"), fileExtension: "pdf")
        )
        let papierBook = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 3, title: "Papier"), fileExtension: "pdf")
        )
        let sepiaBook = try XCTUnwrap(
            store.importData(EPUBTestFixture.makeEPUB(title: "Sépia", chapterCount: 2), fileExtension: "epub")
        )

        store.savePDFReadingState(
            bookID: papierBook.id,
            currentPageIndex: 0,
            preferredTheme: .papier,
            autoCropMargins: false
        )
        store.saveEPUBReadingState(
            bookID: sepiaBook.id,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            preferredTheme: .sepia
        )

        store.syncReadingThemes(for: .dark)
        XCTAssertEqual(store.readerPreferences.theme, .nuit)
        XCTAssertEqual(store.books.first { $0.id == nilThemeBook.id }?.preferredTheme, .nuit)
        XCTAssertEqual(store.books.first { $0.id == papierBook.id }?.preferredTheme, .nuit)
        XCTAssertEqual(store.books.first { $0.id == sepiaBook.id }?.preferredTheme, .sepia)

        store.syncReadingThemes(for: .light)
        XCTAssertEqual(store.readerPreferences.theme, .papier)
        XCTAssertEqual(store.books.first { $0.id == nilThemeBook.id }?.preferredTheme, .papier)
        XCTAssertEqual(store.books.first { $0.id == papierBook.id }?.preferredTheme, .papier)
        XCTAssertEqual(store.books.first { $0.id == sepiaBook.id }?.preferredTheme, .sepia)
    }

    // MARK: - 11. Batch shelf state, non-destructive move, and batch deletion

    @MainActor
    func testBatchShelfSelectionStateAndNonDestructiveApplyBatchShelfChanges() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)

        let shelfA = try XCTUnwrap(store.createShelf(name: "Romans"))
        let shelfB = try XCTUnwrap(store.createShelf(name: "Essais"))
        let shelfC = try XCTUnwrap(store.createShelf(name: "Histoire"))
        let unknownShelfID = UUID()

        let book1 = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 2, title: "Livre 1"), fileExtension: "pdf")
        )
        let book2 = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 3, title: "Livre 2"), fileExtension: "pdf")
        )
        let book3 = try XCTUnwrap(
            store.importData(EPUBTestFixture.makeEPUB(title: "Livre 3", chapterCount: 2), fileExtension: "epub")
        )

        // book1: [A, B], book2: [A], book3: [C] (untouched by batch)
        store.setShelves([shelfA.id, shelfB.id], forBook: book1.id)
        store.setShelves([shelfA.id], forBook: book2.id)
        store.setShelves([shelfC.id], forBook: book3.id)

        let selectedPair = store.books.filter { $0.id == book1.id || $0.id == book2.id }
        XCTAssertEqual(LibraryStore.batchShelfState(shelfID: shelfA.id, books: []), .none)
        XCTAssertEqual(LibraryStore.batchShelfState(shelfID: shelfA.id, books: selectedPair), .all)
        XCTAssertEqual(LibraryStore.batchShelfState(shelfID: shelfB.id, books: selectedPair), .partial)
        XCTAssertEqual(LibraryStore.batchShelfState(shelfID: shelfC.id, books: selectedPair), .none)

        // Add C (and an invalid shelf ID) + remove A; leave partial shelf B untouched!
        store.applyBatchShelfChanges(
            bookIDs: Set([book1.id, book2.id]),
            addShelfIDs: Set([shelfC.id, unknownShelfID]),
            removeShelfIDs: Set([shelfA.id])
        )

        let updated1 = try XCTUnwrap(store.books.first { $0.id == book1.id })
        let updated2 = try XCTUnwrap(store.books.first { $0.id == book2.id })
        let updated3 = try XCTUnwrap(store.books.first { $0.id == book3.id })

        // book1 keeps B (partial shelf preserved), loses A, gains C (no unknownShelfID)
        XCTAssertEqual(updated1.shelfIDs, [shelfB.id, shelfC.id])
        // book2 had no B, loses A, gains C
        XCTAssertEqual(updated2.shelfIDs, [shelfC.id])
        // book3 was not in selection and remains untouched
        XCTAssertEqual(updated3.shelfIDs, [shelfC.id])

        // Verify persistence across reload
        let reloaded = makeStore(keyStore: keyStore)
        XCTAssertEqual(reloaded.books.first { $0.id == book1.id }?.shelfIDs, [shelfB.id, shelfC.id])
        XCTAssertEqual(reloaded.books.first { $0.id == book2.id }?.shelfIDs, [shelfC.id])
    }

    @MainActor
    func testBatchDeleteBooksRemovesVaultFilesAndClearsSelection() throws {
        let store = makeStore()

        let book1 = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 2, title: "Lot 1"), fileExtension: "pdf")
        )
        let book2 = try XCTUnwrap(
            store.importData(EPUBTestFixture.makeEPUB(title: "Lot 2", chapterCount: 2), fileExtension: "epub")
        )
        let book3 = try XCTUnwrap(
            store.importData(PDFTestFixture.makeValidPDF(pageCount: 3, title: "Lot 3"), fileExtension: "pdf")
        )

        XCTAssertNotNil(store.thumbnailData(for: book1.id))
        XCTAssertNotNil(store.thumbnailData(for: book2.id))

        store.openBook(book1)
        XCTAssertEqual(store.selectedBookToOpen?.id, book1.id)

        store.deleteBooks(ids: Set([book1.id, book2.id]))

        XCTAssertNil(store.errorMessage)
        XCTAssertNil(store.selectedBookToOpen)
        XCTAssertEqual(store.books.map(\.id), [book3.id])
        XCTAssertNil(store.thumbnailData(for: book1.id))
        XCTAssertNil(store.thumbnailData(for: book2.id))

        let fileManager = FileManager.default
        XCTAssertFalse(fileManager.fileExists(atPath: vaultDirectory.appendingPathComponent("pdfs/\(book1.id.uuidString).enc").path))
        XCTAssertFalse(fileManager.fileExists(atPath: vaultDirectory.appendingPathComponent("epubs/\(book2.id.uuidString).enc").path))
        XCTAssertTrue(fileManager.fileExists(atPath: vaultDirectory.appendingPathComponent("pdfs/\(book3.id.uuidString).enc").path))
    }

    // MARK: - 12. Discrete Library Search & Filter Reset

    @MainActor
    func testSearchQueryMatchesTitleAuthorAccentsAndCombinesWithFilters() throws {
        let store = makeStore()

        let etranger = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(
                    title: "L'Étranger",
                    author: "Albert Camus",
                    chapterCount: 2
                ),
                fileExtension: "epub"
            )
        )
        let fables = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(
                    pageCount: 3,
                    title: "Fables choisies",
                    author: "Jean de La Fontaine"
                ),
                fileExtension: "pdf"
            )
        )
        let misere = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(
                    title: "Les Misérables",
                    author: "Victor Hugo",
                    chapterCount: 2
                ),
                fileExtension: "epub"
            )
        )

        store.setStatus(.reading, for: etranger.id)
        store.setStatus(.reading, for: misere.id)
        store.setStatus(.finished, for: fables.id)

        let classicsShelf = try XCTUnwrap(store.createShelf(name: "Classiques"))
        store.toggleShelf(classicsShelf.id, forBook: etranger.id)
        store.toggleShelf(classicsShelf.id, forBook: fables.id)

        // Initial state has no active filter/search
        XCTAssertFalse(store.hasActiveSearchOrFilter)
        XCTAssertEqual(store.filteredBooks.count, 3)

        // Whitespace-only query does not filter or activate search state
        store.searchQuery = "   \n  "
        XCTAssertFalse(store.hasActiveSearchOrFilter)
        XCTAssertEqual(store.filteredBooks.count, 3)

        // French diacritic- & case-insensitive title match ("etranger" -> "L'Étranger")
        store.searchQuery = "etranger"
        XCTAssertTrue(store.hasActiveSearchOrFilter)
        XCTAssertEqual(store.filteredBooks.map(\.id), [etranger.id])

        // Uppercase + diacritic-insensitive title match ("MISERABLES" -> "Les Misérables")
        store.searchQuery = "MISERABLES"
        XCTAssertEqual(store.filteredBooks.map(\.id), [misere.id])

        // Author match (case-insensitive)
        store.searchQuery = "fontaine"
        XCTAssertEqual(store.filteredBooks.map(\.id), [fables.id])

        store.searchQuery = "camus"
        XCTAssertEqual(store.filteredBooks.map(\.id), [etranger.id])

        // Combined search + status filter + shelf filter
        store.searchQuery = "e"
        store.selectedFilter = .reading
        XCTAssertEqual(Set(store.filteredBooks.map(\.id)), Set([etranger.id, misere.id]))

        store.selectedShelfID = classicsShelf.id
        XCTAssertEqual(store.filteredBooks.map(\.id), [etranger.id])

        // Non-matching combination yields empty list
        store.searchQuery = "hugo"
        XCTAssertTrue(store.filteredBooks.isEmpty)

        // resetFilters() clears status filter, shelf filter, and search query
        store.resetFilters()
        XCTAssertEqual(store.selectedFilter, .all)
        XCTAssertNil(store.selectedShelfID)
        XCTAssertEqual(store.searchQuery, "")
        XCTAssertFalse(store.hasActiveSearchOrFilter)
        XCTAssertEqual(store.filteredBooks.count, 3)
    }

    // MARK: - 13. Library Sorting, Persistence & Cover Image Cache

    func testLibrarySortOptionsOrderBooksCorrectly() {
        XCTAssertEqual(
            LibrarySortOption.allCases,
            [.recentlyRead, .title, .author, .recentlyAdded, .progress]
        )
        XCTAssertEqual(LibrarySortOption.recentlyRead.title, "Récemment lu")
        XCTAssertEqual(LibrarySortOption.title.title, "Titre (A → Z)")
        XCTAssertEqual(LibrarySortOption.author.title, "Auteur (A → Z)")
        XCTAssertEqual(LibrarySortOption.recentlyAdded.title, "Ajouté récemment")
        XCTAssertEqual(LibrarySortOption.progress.title, "Progression")

        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        // PDF: 3/4 = 75% progress
        let pdfPartial = Book(
            title: "Zola Notes",
            author: "  Émile Zola  ",
            sha256: String(repeating: "a", count: 64),
            fileSizeBytes: 100,
            format: .pdf,
            pageCount: 5,
            currentPageIndex: 3,
            status: .reading,
            addedAt: baseDate.addingTimeInterval(100),
            lastOpenedAt: baseDate.addingTimeInterval(400)
        )

        // EPUB: (1 + 0.5) / 4 = 37.5% progress, no author
        let epubNoAuthor = Book(
            title: "Alpha Recueil",
            author: nil,
            sha256: String(repeating: "b", count: 64),
            fileSizeBytes: 100,
            format: .epub,
            pageCount: 4,
            currentChapterIndex: 1,
            chapterProgressFraction: 0.5,
            status: .reading,
            addedAt: baseDate.addingTimeInterval(300),
            lastOpenedAt: baseDate.addingTimeInterval(200)
        )

        // PDF: single page finished = 100% progress, author starts with A
        let pdfFinished = Book(
            title: "Mémoires",
            author: "Albert Camus",
            sha256: String(repeating: "c", count: 64),
            fileSizeBytes: 100,
            format: .pdf,
            pageCount: 1,
            currentPageIndex: 0,
            status: .finished,
            addedAt: baseDate.addingTimeInterval(50),
            lastOpenedAt: baseDate.addingTimeInterval(150)
        )

        // EPUB: unopened = 0% progress, blank whitespace author (must sort after real authors)
        let epubBlankAuthor = Book(
            title: "Brouillon",
            author: "   ",
            sha256: String(repeating: "d", count: 64),
            fileSizeBytes: 100,
            format: .epub,
            pageCount: 3,
            currentChapterIndex: 0,
            chapterProgressFraction: 0.0,
            status: .toRead,
            addedAt: baseDate.addingTimeInterval(500),
            lastOpenedAt: nil
        )

        let books = [pdfPartial, epubNoAuthor, pdfFinished, epubBlankAuthor]

        // 1. recentlyRead: lastOpenedAt ?? addedAt descending
        // epubBlankAuthor (500) > pdfPartial (400) > epubNoAuthor (200) > pdfFinished (150)
        XCTAssertEqual(
            LibrarySortOption.recentlyRead.sort(books).map(\.id),
            [epubBlankAuthor.id, pdfPartial.id, epubNoAuthor.id, pdfFinished.id]
        )

        // 2. title: localizedCaseInsensitiveCompare ascending
        XCTAssertEqual(
            LibrarySortOption.title.sort(books).map(\.id),
            [epubNoAuthor.id, epubBlankAuthor.id, pdfFinished.id, pdfPartial.id]
        )

        // 3. author: trimmed non-empty authors first (Albert Camus < Émile Zola), then missing/blank by title (Alpha Recueil < Brouillon)
        XCTAssertEqual(
            LibrarySortOption.author.sort(books).map(\.id),
            [pdfFinished.id, pdfPartial.id, epubNoAuthor.id, epubBlankAuthor.id]
        )

        // 4. recentlyAdded: addedAt descending (500 > 300 > 100 > 50)
        XCTAssertEqual(
            LibrarySortOption.recentlyAdded.sort(books).map(\.id),
            [epubBlankAuthor.id, epubNoAuthor.id, pdfPartial.id, pdfFinished.id]
        )

        // 5. progress: pdfFinished (1.0) > pdfPartial (0.75) > epubNoAuthor (0.375) > epubBlankAuthor (0.0)
        XCTAssertEqual(LibrarySortOption.readingProgress(for: pdfFinished), 1.0, accuracy: 0.0001)
        XCTAssertEqual(LibrarySortOption.readingProgress(for: pdfPartial), 0.75, accuracy: 0.0001)
        XCTAssertEqual(LibrarySortOption.readingProgress(for: epubNoAuthor), 0.375, accuracy: 0.0001)
        XCTAssertEqual(LibrarySortOption.readingProgress(for: epubBlankAuthor), 0.0, accuracy: 0.0001)
        XCTAssertEqual(
            LibrarySortOption.progress.sort(books).map(\.id),
            [pdfFinished.id, pdfPartial.id, epubNoAuthor.id, epubBlankAuthor.id]
        )
    }

    @MainActor
    func testSortOptionCombinesWithFiltersAndSurvivesResetFilters() throws {
        let store = makeStore()

        let zola = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 5, title: "Germinal", author: "Émile Zola"),
                fileExtension: "pdf"
            )
        )
        let camus = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "La Peste", author: "Albert Camus", chapterCount: 4),
                fileExtension: "epub"
            )
        )
        let hugo = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 5, title: "Notre-Dame", author: "Victor Hugo"),
                fileExtension: "pdf"
            )
        )

        store.setStatus(.reading, for: zola.id)
        store.setStatus(.reading, for: camus.id)
        store.setStatus(.finished, for: hugo.id)

        store.updateProgress(for: zola.id, pageIndex: 1) // 25%
        store.updateProgress(for: camus.id, chapterIndex: 2, chapterProgress: 0.5) // 62.5%

        let shelf = try XCTUnwrap(store.createShelf(name: "Littérature"))
        store.toggleShelf(shelf.id, forBook: zola.id)
        store.toggleShelf(shelf.id, forBook: camus.id)
        store.toggleShelf(shelf.id, forBook: hugo.id)

        store.selectedFilter = .reading
        store.selectedShelfID = shelf.id
        store.searchQuery = "a"

        // Author ascending: Albert Camus < Émile Zola
        store.sortOption = .author
        XCTAssertEqual(store.filteredBooks.map(\.id), [camus.id, zola.id])

        // Title ascending: Germinal < La Peste
        store.sortOption = .title
        XCTAssertEqual(store.filteredBooks.map(\.id), [zola.id, camus.id])

        // Progress descending: La Peste (62.5%) > Germinal (25%)
        store.sortOption = .progress
        XCTAssertEqual(store.filteredBooks.map(\.id), [camus.id, zola.id])

        // resetFilters() clears filter, shelf, and search query, but preserves sortOption
        store.resetFilters()
        XCTAssertEqual(store.selectedFilter, .all)
        XCTAssertNil(store.selectedShelfID)
        XCTAssertEqual(store.searchQuery, "")
        XCTAssertEqual(store.sortOption, .progress)
        XCTAssertEqual(store.filteredBooks.map(\.id), [hugo.id, camus.id, zola.id])
    }

    @MainActor
    func testSortOptionPersistsAcrossLibraryStoreInstances() {
        let suiteName = "liseuse.sort.persistence.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName)!
        isolatedDefaults.removePersistentDomain(forName: suiteName)
        defer {
            isolatedDefaults.removePersistentDomain(forName: suiteName)
        }

        let keyStore = InMemoryVaultKeyStore()
        let firstStore = makeStore(keyStore: keyStore, userDefaults: isolatedDefaults)
        XCTAssertEqual(firstStore.sortOption, .recentlyRead)

        firstStore.sortOption = .author
        XCTAssertEqual(
            isolatedDefaults.string(forKey: LibraryStore.sortOptionKey),
            LibrarySortOption.author.rawValue
        )

        let secondStore = makeStore(keyStore: keyStore, userDefaults: isolatedDefaults)
        XCTAssertEqual(secondStore.sortOption, .author)

        secondStore.sortOption = .progress
        let thirdStore = makeStore(keyStore: keyStore, userDefaults: isolatedDefaults)
        XCTAssertEqual(thirdStore.sortOption, .progress)

        // Unknown raw value falls back cleanly to .recentlyRead
        isolatedDefaults.set("invalid-sort-value", forKey: LibraryStore.sortOptionKey)
        let fallbackStore = makeStore(keyStore: keyStore, userDefaults: isolatedDefaults)
        XCTAssertEqual(fallbackStore.sortOption, .recentlyRead)
    }

    @MainActor
    func testBookCoverImageCacheHitsInvalidatesAndHandlesInvalidData() throws {
        let cache = BookCoverImageCache(countLimit: 10, totalCostLimit: 4 * 1024 * 1024)
        let bookID = UUID()

        let redData = try XCTUnwrap(makeSolidPNGData(color: .red, size: CGSize(width: 8, height: 12)))
        let blueData = try XCTUnwrap(makeSolidPNGData(color: .blue, size: CGSize(width: 8, height: 12)))

        // First decode caches the UIImage; second call returns the exact same instance
        let firstImage = try XCTUnwrap(cache.image(for: bookID, data: redData))
        let secondImage = try XCTUnwrap(cache.image(for: bookID, data: redData))
        XCTAssertTrue(firstImage === secondImage)

        // Replacing cover bytes for the same bookID invalidates and returns a new UIImage
        let replacedImage = try XCTUnwrap(cache.image(for: bookID, data: blueData))
        XCTAssertFalse(replacedImage === firstImage)

        // removeAll() clears cached entries
        cache.removeAll()
        let afterClearImage = try XCTUnwrap(cache.image(for: bookID, data: redData))
        XCTAssertFalse(afterClearImage === firstImage)

        // Empty or invalid image data returns nil safely
        XCTAssertNil(cache.image(for: bookID, data: Data()))
        XCTAssertNil(cache.image(for: bookID, data: Data("not-an-image".utf8)))
    }

    @MainActor
    func testBookCoverImageCacheRemoveImagesAndRemoveAllEvictDecryptedBitmaps() throws {
        let cache = BookCoverImageCache(countLimit: 10, totalCostLimit: 4 * 1024 * 1024)
        let targetBookID = UUID()
        let otherBookID = UUID()

        let redData = try XCTUnwrap(makeSolidPNGData(color: .red, size: CGSize(width: 8, height: 12)))
        let blueData = try XCTUnwrap(makeSolidPNGData(color: .blue, size: CGSize(width: 8, height: 12)))
        let greenData = try XCTUnwrap(makeSolidPNGData(color: .green, size: CGSize(width: 8, height: 12)))

        // (a) Caching blueData for targetBookID immediately evicts redData
        let targetRed = try XCTUnwrap(cache.image(for: targetBookID, data: redData))
        XCTAssertTrue(cache.image(for: targetBookID, data: redData) === targetRed)

        let targetBlue = try XCTUnwrap(cache.image(for: targetBookID, data: blueData))
        let otherImage = try XCTUnwrap(cache.image(for: otherBookID, data: greenData))

        XCTAssertTrue(cache.image(for: targetBookID, data: blueData) === targetBlue)
        XCTAssertTrue(cache.image(for: otherBookID, data: greenData) === otherImage)

        let redecodedRed = try XCTUnwrap(cache.image(for: targetBookID, data: redData))
        XCTAssertFalse(redecodedRed === targetRed)
        // Re-caching redData is now the active key for targetBookID (evicting blueData)
        XCTAssertTrue(cache.image(for: targetBookID, data: redData) === redecodedRed)
        let redecodedBlue = try XCTUnwrap(cache.image(for: targetBookID, data: blueData))
        XCTAssertFalse(redecodedBlue === targetBlue)

        // (b) removeImages(for:) evicts targetBookID's active cover while preserving otherBookID
        cache.removeImages(for: targetBookID)
        let afterRemoveBlue = try XCTUnwrap(cache.image(for: targetBookID, data: blueData))
        XCTAssertFalse(afterRemoveBlue === redecodedBlue)
        XCTAssertTrue(cache.image(for: otherBookID, data: greenData) === otherImage)

        // (c) removeAll() evicts all remaining cached covers
        cache.removeAll()
        let redecodedOther = try XCTUnwrap(cache.image(for: otherBookID, data: greenData))
        let redecodedTargetAfterAll = try XCTUnwrap(cache.image(for: targetBookID, data: blueData))
        XCTAssertFalse(redecodedOther === otherImage)
        XCTAssertFalse(redecodedTargetAfterAll === afterRemoveBlue)
    }

    @MainActor
    func testLibraryStoreDeleteAndResetVaultEvictSharedBookCoverImageCache() throws {
        BookCoverImageCache.shared.removeAll()
        defer {
            BookCoverImageCache.shared.removeAll()
        }

        let store = makeStore()
        let deletedBook = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 2, title: "Livre Supprimé"),
                fileExtension: "pdf"
            )
        )
        let batchDeletedBook = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 3, title: "Livre Supprimé Lot"),
                fileExtension: "pdf"
            )
        )
        let keptBook = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "Livre Conservé", chapterCount: 2, includeCover: true),
                fileExtension: "epub"
            )
        )

        let deletedThumb = try XCTUnwrap(store.thumbnailData(for: deletedBook.id))
        let batchDeletedThumb = try XCTUnwrap(store.thumbnailData(for: batchDeletedBook.id))
        let keptThumb = try XCTUnwrap(store.thumbnailData(for: keptBook.id))

        let cachedDeletedImage = try XCTUnwrap(BookCoverImageCache.shared.image(for: deletedBook.id, data: deletedThumb))
        let cachedBatchDeletedImage = try XCTUnwrap(BookCoverImageCache.shared.image(for: batchDeletedBook.id, data: batchDeletedThumb))
        let cachedKeptImage = try XCTUnwrap(BookCoverImageCache.shared.image(for: keptBook.id, data: keptThumb))
        XCTAssertTrue(BookCoverImageCache.shared.image(for: deletedBook.id, data: deletedThumb) === cachedDeletedImage)
        XCTAssertTrue(BookCoverImageCache.shared.image(for: batchDeletedBook.id, data: batchDeletedThumb) === cachedBatchDeletedImage)
        XCTAssertTrue(BookCoverImageCache.shared.image(for: keptBook.id, data: keptThumb) === cachedKeptImage)

        // deleteBook(id:) evicts the deleted book's cover while leaving other books cached
        store.deleteBook(id: deletedBook.id)
        let afterDeleteDeletedImage = try XCTUnwrap(BookCoverImageCache.shared.image(for: deletedBook.id, data: deletedThumb))
        XCTAssertFalse(afterDeleteDeletedImage === cachedDeletedImage)
        XCTAssertTrue(BookCoverImageCache.shared.image(for: batchDeletedBook.id, data: batchDeletedThumb) === cachedBatchDeletedImage)
        XCTAssertTrue(BookCoverImageCache.shared.image(for: keptBook.id, data: keptThumb) === cachedKeptImage)

        // deleteBooks(ids:) evicts each deleted book's cover while leaving keptBook cached
        store.deleteBooks(ids: Set([batchDeletedBook.id]))
        let afterBatchDeleteImage = try XCTUnwrap(BookCoverImageCache.shared.image(for: batchDeletedBook.id, data: batchDeletedThumb))
        XCTAssertFalse(afterBatchDeleteImage === cachedBatchDeletedImage)
        XCTAssertTrue(BookCoverImageCache.shared.image(for: keptBook.id, data: keptThumb) === cachedKeptImage)

        // resetVault() evicts all cached covers from BookCoverImageCache.shared
        store.resetVault()
        let afterResetKeptImage = try XCTUnwrap(BookCoverImageCache.shared.image(for: keptBook.id, data: keptThumb))
        XCTAssertFalse(afterResetKeptImage === cachedKeptImage)
    }

    // MARK: - 14. In-Place Book Mutation & Thumbnail Miss Caching

    @MainActor
    func testMutateBookOperationsUpdateInPlacePreserveOrderAndPersistToVault() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)

        let bookA = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 6, title: "Premier PDF", author: "Auteur 1"),
                fileExtension: "pdf"
            )
        )
        let bookB = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "Deuxième EPUB", author: "Auteur 2", chapterCount: 4),
                fileExtension: "epub"
            )
        )
        let bookC = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 3, title: "Troisième PDF", author: "Auteur 3"),
                fileExtension: "pdf"
            )
        )

        let shelf = try XCTUnwrap(store.createShelf(name: "Lectures"))
        _ = try XCTUnwrap(store.togglePDFBookmark(bookID: bookA.id, pageIndex: 1, excerpt: "Extrait"))
        let sessionStart = Date(timeIntervalSince1970: 1_740_300_000)
        _ = try XCTUnwrap(
            store.recordReadingSession(
                bookID: bookA.id,
                startedAt: sessionStart,
                endedAt: sessionStart.addingTimeInterval(120),
                activeDurationSeconds: 120
            )
        )

        let expectedOrder = store.books.map(\.id)
        XCTAssertEqual(expectedOrder, [bookA.id, bookB.id, bookC.id])

        // Open bookA so selectedBookToOpen tracks it
        store.openBook(bookA)
        XCTAssertEqual(store.selectedBookToOpen?.id, bookA.id)

        // Seed a transient error to confirm mutateBook clears errorMessage on success
        store.errorMessage = "Erreur transitoire"

        // 1. markBookOpened updates books in place and syncs selectedBookToOpen
        store.markBookOpened(id: bookA.id)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.map(\.id), expectedOrder)
        XCTAssertNotNil(store.books[0].lastOpenedAt)
        XCTAssertEqual(store.selectedBookToOpen?.lastOpenedAt, store.books[0].lastOpenedAt)

        // 2. renameBook updates books in place and syncs selectedBookToOpen
        store.renameBook(id: bookA.id, title: "Premier PDF Renommé", author: "Nouvel Auteur")
        XCTAssertEqual(store.books.map(\.id), expectedOrder)
        XCTAssertEqual(store.books[0].title, "Premier PDF Renommé")
        XCTAssertEqual(store.books[0].author, "Nouvel Auteur")
        XCTAssertEqual(store.selectedBookToOpen?.title, "Premier PDF Renommé")
        XCTAssertEqual(store.selectedBookToOpen?.author, "Nouvel Auteur")

        // 3. toggleFavorite updates books in place and syncs selectedBookToOpen
        store.toggleFavorite(id: bookA.id)
        XCTAssertEqual(store.books.map(\.id), expectedOrder)
        XCTAssertTrue(store.books[0].isFavorite)
        XCTAssertEqual(store.selectedBookToOpen?.isFavorite, true)

        // 4. savePDFReadingState updates books in place and syncs selectedBookToOpen
        let pdfOpenedAt = Date(timeIntervalSince1970: 1_740_301_000)
        store.savePDFReadingState(
            bookID: bookA.id,
            currentPageIndex: 3,
            preferredTheme: .sepia,
            autoCropMargins: true,
            openedAt: pdfOpenedAt,
            didAdvancePosition: true
        )
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.map(\.id), expectedOrder)
        XCTAssertEqual(store.books[0].currentPageIndex, 3)
        XCTAssertEqual(store.books[0].preferredTheme, .sepia)
        XCTAssertTrue(store.books[0].autoCropMargins)
        XCTAssertEqual(store.books[0].lastOpenedAt, pdfOpenedAt)
        XCTAssertEqual(store.books[0].status, .reading)
        XCTAssertEqual(store.selectedBookToOpen?.currentPageIndex, 3)
        XCTAssertEqual(store.selectedBookToOpen?.preferredTheme, .sepia)
        XCTAssertEqual(store.selectedBookToOpen?.autoCropMargins, true)

        // 5. saveEPUBReadingState updates bookB in place without disturbing bookA or selectedBookToOpen
        let epubOpenedAt = Date(timeIntervalSince1970: 1_740_302_000)
        store.saveEPUBReadingState(
            bookID: bookB.id,
            currentChapterIndex: 2,
            chapterProgressFraction: 0.65,
            preferredTheme: .nuit,
            openedAt: epubOpenedAt,
            didAdvancePosition: true
        )
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.books.map(\.id), expectedOrder)
        XCTAssertEqual(store.books[1].currentChapterIndex, 2)
        XCTAssertEqual(store.books[1].chapterProgressFraction, 0.65, accuracy: 0.0001)
        XCTAssertEqual(store.books[1].preferredTheme, .nuit)
        XCTAssertEqual(store.books[1].lastOpenedAt, epubOpenedAt)
        XCTAssertEqual(store.books[1].status, .reading)
        XCTAssertEqual(store.selectedBookToOpen?.id, bookA.id)

        // Untouched catalog collections remain intact
        XCTAssertEqual(store.shelves.map(\.id), [shelf.id])
        XCTAssertEqual(store.bookmarks.count, 1)
        XCTAssertEqual(store.readingSessions.count, 1)

        // Flush debounced reading progress before reloading from encrypted vault
        store.flushPendingReadingStateSaves()

        // Fresh store reloaded from encrypted vault confirms full persistence
        let reloadedStore = makeStore(keyStore: keyStore)
        XCTAssertEqual(reloadedStore.books.map(\.id), expectedOrder)

        let persistedA = try XCTUnwrap(reloadedStore.books.first { $0.id == bookA.id })
        XCTAssertEqual(persistedA.title, "Premier PDF Renommé")
        XCTAssertEqual(persistedA.author, "Nouvel Auteur")
        XCTAssertTrue(persistedA.isFavorite)
        XCTAssertEqual(persistedA.currentPageIndex, 3)
        XCTAssertEqual(persistedA.preferredTheme, .sepia)
        XCTAssertTrue(persistedA.autoCropMargins)
        XCTAssertEqual(persistedA.lastOpenedAt, pdfOpenedAt)
        XCTAssertEqual(persistedA.status, .reading)

        let persistedB = try XCTUnwrap(reloadedStore.books.first { $0.id == bookB.id })
        XCTAssertEqual(persistedB.currentChapterIndex, 2)
        XCTAssertEqual(persistedB.chapterProgressFraction, 0.65, accuracy: 0.0001)
        XCTAssertEqual(persistedB.preferredTheme, .nuit)
        XCTAssertEqual(persistedB.lastOpenedAt, epubOpenedAt)
        XCTAssertEqual(persistedB.status, .reading)
    }

    @MainActor
    func testThumbnailDataCachesMissingAndCorruptedThumbnailsAndRecoversAfterReloadAndResetVault() throws {
        let keyStore = InMemoryVaultKeyStore()
        let initialStore = makeStore(keyStore: keyStore)
        let restoredPNG = try XCTUnwrap(makeSolidPNGData(color: .systemBlue, size: CGSize(width: 12, height: 16)))

        // Repeated lookups for unknown book IDs stay safe and return nil
        let unknownID = UUID()
        XCTAssertNil(initialStore.thumbnailData(for: unknownID))
        XCTAssertNil(initialStore.thumbnailData(for: unknownID))

        let missingThumbBook = try XCTUnwrap(
            initialStore.importData(
                PDFTestFixture.makeValidPDF(pageCount: 2, title: "Miniature Absente"),
                fileExtension: "pdf"
            )
        )
        let corruptedThumbBook = try XCTUnwrap(
            initialStore.importData(
                PDFTestFixture.makeValidPDF(pageCount: 2, title: "Miniature Corrompue"),
                fileExtension: "pdf"
            )
        )

        // Remove one thumbnail file and corrupt the other on disk
        let missingThumbURL = vaultDirectory.appendingPathComponent("thumbnails/\(missingThumbBook.id.uuidString).enc")
        let corruptedThumbURL = vaultDirectory.appendingPathComponent("thumbnails/\(corruptedThumbBook.id.uuidString).enc")
        try FileManager.default.removeItem(at: missingThumbURL)
        try Data("corrupted-ciphertext".utf8).write(to: corruptedThumbURL, options: .atomic)

        // Fresh store with empty in-memory thumbnail cache
        let store = makeStore(keyStore: keyStore)
        XCTAssertNil(store.thumbnailData(for: missingThumbBook.id))
        XCTAssertNil(store.thumbnailData(for: corruptedThumbBook.id))

        // Restore both thumbnails directly in the vault on disk
        let directVault = try EncryptedVault(rootDirectory: vaultDirectory, keyStore: keyStore)
        try directVault.saveThumbnail(restoredPNG, for: missingThumbBook.id)
        try directVault.saveThumbnail(restoredPNG, for: corruptedThumbBook.id)

        // Before reload(), miss cache prevents hitting disk synchronously
        XCTAssertNil(store.thumbnailData(for: missingThumbBook.id))
        XCTAssertNil(store.thumbnailData(for: corruptedThumbBook.id))

        // reload() clears missingThumbnailIDs so recovered thumbnails load cleanly
        store.reload()
        XCTAssertEqual(store.thumbnailData(for: missingThumbBook.id), restoredPNG)
        XCTAssertEqual(store.thumbnailData(for: corruptedThumbBook.id), restoredPNG)

        // resetVault() clears both hit and miss caches and allows clean subsequent imports
        let missBeforeResetID = UUID()
        XCTAssertNil(store.thumbnailData(for: missBeforeResetID))
        store.resetVault()
        XCTAssertTrue(store.books.isEmpty)
        XCTAssertNil(store.errorMessage)

        let postResetBook = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 2, title: "Après Reset"),
                fileExtension: "pdf"
            )
        )
        XCTAssertNotNil(store.thumbnailData(for: postResetBook.id))
    }

    // MARK: - 15. Debounced Reading State Persistence, Flush Durability, Memoization & Async Covers

    @MainActor
    func testDebouncedReadingStatePersistenceFlushDurabilityAndMetadataEditCoherence() async throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)

        let pdfBook = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 10, title: "Lecture Fluide PDF"),
                fileExtension: "pdf"
            )
        )
        let epubBook = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "Lecture Fluide EPUB", chapterCount: 5),
                fileExtension: "epub"
            )
        )

        // Keep debounce comfortably above synchronous assertions
        store.readingStateSaveDebounceInterval = 2.0

        // Rapid page turns update in-memory state immediately without blocking MainActor on disk writes
        for page in 1...4 {
            store.savePDFReadingState(
                bookID: pdfBook.id,
                currentPageIndex: page,
                preferredTheme: .sepia,
                autoCropMargins: true,
                didAdvancePosition: true
            )
        }
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.currentPageIndex, 4)
        XCTAssertEqual(store.books.first { $0.id == pdfBook.id }?.status, .reading)
        XCTAssertTrue(store.hasPendingReadingStateSaves)

        // Before flush/debounce fires, encrypted catalog on disk still holds page 0
        let directVault = try EncryptedVault(rootDirectory: vaultDirectory, keyStore: keyStore)
        let preFlushCatalog = try directVault.loadCatalog()
        XCTAssertEqual(preFlushCatalog.books.first { $0.id == pdfBook.id }?.currentPageIndex, 0)

        // Explicit flush immediately writes coalesced progress durably to disk
        store.flushPendingReadingStateSaves()
        XCTAssertFalse(store.hasPendingReadingStateSaves)

        let postFlushCatalog = try directVault.loadCatalog()
        let flushedPDF = try XCTUnwrap(postFlushCatalog.books.first { $0.id == pdfBook.id })
        XCTAssertEqual(flushedPDF.currentPageIndex, 4)
        XCTAssertEqual(flushedPDF.preferredTheme, .sepia)
        XCTAssertTrue(flushedPDF.autoCropMargins)
        XCTAssertEqual(flushedPDF.status, .reading)

        // Metadata edit following a debounced progress update flushes pending progress first (no lost progress)
        store.saveEPUBReadingState(
            bookID: epubBook.id,
            currentChapterIndex: 3,
            chapterProgressFraction: 0.72,
            preferredTheme: .nuit,
            didAdvancePosition: true
        )
        XCTAssertTrue(store.hasPendingReadingStateSaves)

        store.renameBook(id: epubBook.id, title: "EPUB Renommé Sans Perte", author: "Auteur Préservé")
        XCTAssertFalse(store.hasPendingReadingStateSaves)

        let reloadedAfterMetadata = makeStore(keyStore: keyStore)
        let persistedEPUB = try XCTUnwrap(reloadedAfterMetadata.books.first { $0.id == epubBook.id })
        XCTAssertEqual(persistedEPUB.title, "EPUB Renommé Sans Perte")
        XCTAssertEqual(persistedEPUB.author, "Auteur Préservé")
        XCTAssertEqual(persistedEPUB.currentChapterIndex, 3)
        XCTAssertEqual(persistedEPUB.chapterProgressFraction, 0.72, accuracy: 0.0001)
        XCTAssertEqual(persistedEPUB.preferredTheme, .nuit)
        XCTAssertEqual(persistedEPUB.status, .reading)

        // Debounce timer persists automatically off MainActor after interval elapses
        store.readingStateSaveDebounceInterval = 0.04
        store.savePDFReadingState(
            bookID: pdfBook.id,
            currentPageIndex: 7,
            preferredTheme: .nuit,
            autoCropMargins: false,
            didAdvancePosition: true
        )
        try await Task.sleep(nanoseconds: 250_000_000)
        store.flushPendingReadingStateSaves()

        let reloadedAfterDebounce = makeStore(keyStore: keyStore)
        let debouncedPDF = try XCTUnwrap(reloadedAfterDebounce.books.first { $0.id == pdfBook.id })
        XCTAssertEqual(debouncedPDF.currentPageIndex, 7)
        XCTAssertEqual(debouncedPDF.preferredTheme, .nuit)
    }

    @MainActor
    func testFilteredBooksAndContinueReadingMemoizationAndInvalidationFreshness() throws {
        let store = makeStore()

        let bookAlpha = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 4, title: "Alpha", author: "Zola"),
                fileExtension: "pdf"
            )
        )
        let bookBeta = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "Beta", author: "Camus", chapterCount: 3),
                fileExtension: "epub"
            )
        )
        let shelf = try XCTUnwrap(store.createShelf(name: "Favoris Lecture"))
        store.toggleShelf(shelf.id, forBook: bookBeta.id)

        // Repeated reads of filteredBooks reuse memoized array without recomputing
        let initialCount = store.filteredBooksComputationCount
        let firstRead = store.filteredBooks
        let secondRead = store.filteredBooks
        let thirdRead = store.filteredBooks
        XCTAssertEqual(firstRead.map(\.id), secondRead.map(\.id))
        XCTAssertEqual(secondRead.map(\.id), thirdRead.map(\.id))
        XCTAssertEqual(store.filteredBooksComputationCount, initialCount + 1)

        // Changing sortOption invalidates memoization cleanly
        store.sortOption = .title
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookAlpha.id, bookBeta.id])
        XCTAssertEqual(store.filteredBooksComputationCount, initialCount + 2)
        _ = store.filteredBooks
        XCTAssertEqual(store.filteredBooksComputationCount, initialCount + 2)

        // Changing selectedFilter invalidates memoization cleanly
        store.toggleFavorite(id: bookBeta.id)
        store.selectedFilter = .favorites
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookBeta.id])

        // Changing searchQuery invalidates memoization cleanly
        store.selectedFilter = .all
        store.searchQuery = "alpha"
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookAlpha.id])

        // Changing selectedShelfID invalidates memoization cleanly
        store.searchQuery = ""
        store.selectedShelfID = shelf.id
        XCTAssertEqual(store.filteredBooks.map(\.id), [bookBeta.id])

        // Repeated reads of continueReadingBook reuse memoized value and invalidate on books change
        let continueStartCount = store.continueReadingComputationCount
        XCTAssertNil(store.continueReadingBook)
        XCTAssertNil(store.continueReadingBook)
        XCTAssertEqual(store.continueReadingComputationCount, continueStartCount + 1)

        store.savePDFReadingState(
            bookID: bookAlpha.id,
            currentPageIndex: 1,
            preferredTheme: .papier,
            autoCropMargins: false,
            didAdvancePosition: true
        )
        XCTAssertEqual(store.continueReadingBook?.id, bookAlpha.id)
        XCTAssertEqual(store.continueReadingComputationCount, continueStartCount + 2)
        _ = store.continueReadingBook
        XCTAssertEqual(store.continueReadingComputationCount, continueStartCount + 2)
        store.flushPendingReadingStateSaves()
    }

    @MainActor
    func testAsyncDownsampledThumbnailLoaderCachesBySizeAndEvictsOnDelete() async throws {
        BookCoverImageCache.shared.removeAll()
        defer { BookCoverImageCache.shared.removeAll() }

        let store = makeStore()
        let book = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "Couverture Async", chapterCount: 2, includeCover: true),
                fileExtension: "epub"
            )
        )

        // Strictly O(1) miss before async load
        XCTAssertNil(store.cachedDownsampledThumbnail(for: book.id, targetPixelSize: 224))

        let loadedCompactResult = await store.loadDownsampledThumbnail(for: book.id, targetPixelSize: 224)
        let loadedCompact = try XCTUnwrap(loadedCompactResult)
        let cachedCompact = try XCTUnwrap(
            store.cachedDownsampledThumbnail(for: book.id, targetPixelSize: 224)
        )
        XCTAssertTrue(loadedCompact === cachedCompact)

        // Different pixel size caches independently without clobbering compact entry
        let loadedGridResult = await store.loadDownsampledThumbnail(for: book.id, targetPixelSize: 570)
        let loadedGrid = try XCTUnwrap(loadedGridResult)
        XCTAssertTrue(store.cachedDownsampledThumbnail(for: book.id, targetPixelSize: 570) === loadedGrid)
        XCTAssertTrue(store.cachedDownsampledThumbnail(for: book.id, targetPixelSize: 224) === cachedCompact)

        // Deleting book evicts all downsampled sizes
        store.deleteBook(id: book.id)
        XCTAssertNil(store.cachedDownsampledThumbnail(for: book.id, targetPixelSize: 224))
        XCTAssertNil(store.cachedDownsampledThumbnail(for: book.id, targetPixelSize: 570))
    }

    @MainActor
    func testWillTerminateNotificationImmediatelyFlushesPendingReadingStateToVault() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)

        let pdfBook = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 8, title: "Sauvegarde Terminaison"),
                fileExtension: "pdf"
            )
        )

        store.readingStateSaveDebounceInterval = 30.0
        store.savePDFReadingState(
            bookID: pdfBook.id,
            currentPageIndex: 5,
            preferredTheme: .nuit,
            autoCropMargins: true,
            didAdvancePosition: true
        )
        XCTAssertTrue(store.hasPendingReadingStateSaves)

        let directVault = try EncryptedVault(rootDirectory: vaultDirectory, keyStore: keyStore)
        let preTerminateCatalog = try directVault.loadCatalog()
        XCTAssertEqual(preTerminateCatalog.books.first { $0.id == pdfBook.id }?.currentPageIndex, 0)

        NotificationCenter.default.post(name: UIApplication.willTerminateNotification, object: nil)

        XCTAssertFalse(store.hasPendingReadingStateSaves)
        let postTerminateCatalog = try directVault.loadCatalog()
        let flushedBook = try XCTUnwrap(postTerminateCatalog.books.first { $0.id == pdfBook.id })
        XCTAssertEqual(flushedBook.currentPageIndex, 5)
        XCTAssertEqual(flushedBook.preferredTheme, .nuit)
        XCTAssertTrue(flushedBook.autoCropMargins)
        XCTAssertEqual(flushedBook.status, .reading)
    }

    @MainActor
    func testClearDecryptedThumbnailCacheAndLifecycleNotificationsEvictCovers() async throws {
        BookCoverImageCache.shared.removeAll()
        defer { BookCoverImageCache.shared.removeAll() }

        let keyStore = InMemoryVaultKeyStore()
        let initialStore = makeStore(keyStore: keyStore)
        let pdfBook = try XCTUnwrap(
            initialStore.importData(
                PDFTestFixture.makeValidPDF(pageCount: 2, title: "Couverture Eviction PDF"),
                fileExtension: "pdf"
            )
        )
        let epubBook = try XCTUnwrap(
            initialStore.importData(
                EPUBTestFixture.makeEPUB(title: "Couverture Eviction EPUB", chapterCount: 2, includeCover: true),
                fileExtension: "epub"
            )
        )

        // Fresh store: loadDownsampledThumbnail populates BookCoverImageCache without retaining raw bytes in thumbnailCache
        let store = makeStore(keyStore: keyStore)
        XCTAssertEqual(store.decryptedThumbnailCacheCount, 0)

        let downsampledPDF = await store.loadDownsampledThumbnail(for: pdfBook.id, targetPixelSize: 224)
        XCTAssertNotNil(downsampledPDF)
        XCTAssertNotNil(store.cachedDownsampledThumbnail(for: pdfBook.id, targetPixelSize: 224))
        XCTAssertEqual(store.decryptedThumbnailCacheCount, 0)

        // Populate raw thumbnail cache too via thumbnailData(for:)
        XCTAssertNotNil(store.thumbnailData(for: pdfBook.id))
        XCTAssertNotNil(store.thumbnailData(for: epubBook.id))
        XCTAssertEqual(store.decryptedThumbnailCacheCount, 2)

        // Explicit clearDecryptedThumbnailCache() evicts both raw thumbnailCache and BookCoverImageCache.shared
        store.clearDecryptedThumbnailCache()
        XCTAssertEqual(store.decryptedThumbnailCacheCount, 0)
        XCTAssertNil(store.cachedDownsampledThumbnail(for: pdfBook.id, targetPixelSize: 224))

        // Memory warning notification clears both caches
        XCTAssertNotNil(store.thumbnailData(for: pdfBook.id))
        let reloadedForMemWarning = await store.loadDownsampledThumbnail(for: pdfBook.id, targetPixelSize: 224)
        XCTAssertNotNil(reloadedForMemWarning)
        XCTAssertEqual(store.decryptedThumbnailCacheCount, 1)

        NotificationCenter.default.post(
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
        XCTAssertEqual(store.decryptedThumbnailCacheCount, 0)
        XCTAssertNil(store.cachedDownsampledThumbnail(for: pdfBook.id, targetPixelSize: 224))

        // Background notification flushes pending debounced saves AND clears decrypted thumbnail caches
        store.readingStateSaveDebounceInterval = 30.0
        store.markBookOpened(id: pdfBook.id)
        XCTAssertTrue(store.hasPendingReadingStateSaves)
        XCTAssertNotNil(store.thumbnailData(for: epubBook.id))
        let reloadedForBackground = await store.loadDownsampledThumbnail(for: epubBook.id, targetPixelSize: 224)
        XCTAssertNotNil(reloadedForBackground)

        NotificationCenter.default.post(
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
        XCTAssertFalse(store.hasPendingReadingStateSaves)
        XCTAssertEqual(store.decryptedThumbnailCacheCount, 0)
        XCTAssertNil(store.cachedDownsampledThumbnail(for: epubBook.id, targetPixelSize: 224))
    }

    @MainActor
    func testDeleteBookAndCacheEvictionPreventStaleThumbnailsFromPersisting() async throws {
        BookCoverImageCache.shared.removeAll()
        defer { BookCoverImageCache.shared.removeAll() }

        // 1. Direct BookCoverImageCache eviction generation guard during async decode
        let isolatedCache = BookCoverImageCache(countLimit: 10, totalCostLimit: 4 * 1024 * 1024)
        let isolatedBookID = UUID()
        let coverPNG = try XCTUnwrap(
            makeSolidPNGData(color: .systemIndigo, size: CGSize(width: 96, height: 144))
        )

        @MainActor
        final class StartFlag {
            var started = false
        }

        let isolatedFlag = StartFlag()
        let decodeTask = Task { @MainActor in
            isolatedFlag.started = true
            return await isolatedCache.loadDownsampledImage(
                for: isolatedBookID,
                data: coverPNG,
                targetPixelSize: 256
            )
        }
        while !isolatedFlag.started {
            await Task.yield()
        }
        isolatedCache.removeImages(for: isolatedBookID)
        _ = await decodeTask.value
        XCTAssertNil(isolatedCache.cachedImage(for: isolatedBookID, targetPixelSize: 256))

        // 2. Deleting a book while an async thumbnail load is in flight never leaves a stale cover cached
        let keyStore = InMemoryVaultKeyStore()
        let seedStore = makeStore(keyStore: keyStore)
        let book = try XCTUnwrap(
            seedStore.importData(
                EPUBTestFixture.makeEPUB(title: "Suppression Course", chapterCount: 2, includeCover: true),
                fileExtension: "epub"
            )
        )

        let store = makeStore(keyStore: keyStore)
        let storeLoadFlag = StartFlag()
        let storeLoadTask = Task { @MainActor in
            storeLoadFlag.started = true
            return await store.loadDownsampledThumbnail(for: book.id, targetPixelSize: 256)
        }
        while !storeLoadFlag.started {
            await Task.yield()
        }
        store.deleteBook(id: book.id)
        _ = await storeLoadTask.value

        XCTAssertNil(store.cachedDownsampledThumbnail(for: book.id, targetPixelSize: 256))
        XCTAssertNil(store.thumbnailData(for: book.id))
        XCTAssertEqual(store.decryptedThumbnailCacheCount, 0)

        let postDeleteLoad = await store.loadDownsampledThumbnail(for: book.id, targetPixelSize: 256)
        XCTAssertNil(postDeleteLoad)
        XCTAssertNil(store.cachedDownsampledThumbnail(for: book.id, targetPixelSize: 256))
    }

    @MainActor
    func testDeletingOneBookDoesNotInvalidateConcurrentCoverLoadsForOtherBooks() async throws {
        BookCoverImageCache.shared.removeAll()
        defer { BookCoverImageCache.shared.removeAll() }

        // 1. Direct BookCoverImageCache: removeImages(for: deletedBookID) must not invalidate
        //    an in-flight loadDownsampledImage(for: otherBookID, ...).
        let isolatedCache = BookCoverImageCache(countLimit: 10, totalCostLimit: 4 * 1024 * 1024)
        let deletedBookID = UUID()
        let otherBookID = UUID()
        let deletedPNG = try XCTUnwrap(
            makeSolidPNGData(color: .systemRed, size: CGSize(width: 96, height: 144))
        )
        let otherPNG = try XCTUnwrap(
            makeSolidPNGData(color: .systemTeal, size: CGSize(width: 96, height: 144))
        )

        let preloadedDeleted = await isolatedCache.loadDownsampledImage(
            for: deletedBookID,
            data: deletedPNG,
            targetPixelSize: 256
        )
        XCTAssertNotNil(preloadedDeleted)

        @MainActor
        final class StartFlag {
            var started = false
        }

        let cacheLoadFlag = StartFlag()
        let otherDecodeTask = Task { @MainActor in
            cacheLoadFlag.started = true
            return await isolatedCache.loadDownsampledImage(
                for: otherBookID,
                data: otherPNG,
                targetPixelSize: 256
            )
        }
        while !cacheLoadFlag.started {
            await Task.yield()
        }
        isolatedCache.removeImages(for: deletedBookID)

        let decodedOther = await otherDecodeTask.value
        XCTAssertNotNil(decodedOther)
        XCTAssertNil(isolatedCache.cachedImage(for: deletedBookID, targetPixelSize: 256))
        let cachedOther = try XCTUnwrap(
            isolatedCache.cachedImage(for: otherBookID, targetPixelSize: 256)
        )
        XCTAssertTrue(decodedOther === cachedOther)

        // 2. LibraryStore: deleting Book A (single or batch) while Book B's async thumbnail load
        //    is in flight preserves Book B's loaded & cached thumbnail while evicting deleted books.
        let keyStore = InMemoryVaultKeyStore()
        let seedStore = makeStore(keyStore: keyStore)
        let bookA = try XCTUnwrap(
            seedStore.importData(
                EPUBTestFixture.makeEPUB(title: "Livre Supprimé A", chapterCount: 2, includeCover: true),
                fileExtension: "epub"
            )
        )
        let bookB = try XCTUnwrap(
            seedStore.importData(
                EPUBTestFixture.makeEPUB(title: "Livre Préservé B", chapterCount: 2, includeCover: true),
                fileExtension: "epub"
            )
        )
        let bookC = try XCTUnwrap(
            seedStore.importData(
                EPUBTestFixture.makeEPUB(title: "Livre Supprimé Lot C", chapterCount: 2, includeCover: true),
                fileExtension: "epub"
            )
        )

        let store = makeStore(keyStore: keyStore)
        let preloadedBookA = await store.loadDownsampledThumbnail(for: bookA.id, targetPixelSize: 256)
        let preloadedBookC = await store.loadDownsampledThumbnail(for: bookC.id, targetPixelSize: 256)
        XCTAssertNotNil(preloadedBookA)
        XCTAssertNotNil(preloadedBookC)

        let singleDeleteFlag = StartFlag()
        let bookBCompactTask = Task { @MainActor in
            singleDeleteFlag.started = true
            return await store.loadDownsampledThumbnail(for: bookB.id, targetPixelSize: 256)
        }
        while !singleDeleteFlag.started {
            await Task.yield()
        }
        store.deleteBook(id: bookA.id)

        let loadedBookBCompact = await bookBCompactTask.value
        XCTAssertNotNil(loadedBookBCompact)
        XCTAssertNil(store.cachedDownsampledThumbnail(for: bookA.id, targetPixelSize: 256))
        let cachedBookBCompact = try XCTUnwrap(
            store.cachedDownsampledThumbnail(for: bookB.id, targetPixelSize: 256)
        )
        XCTAssertTrue(loadedBookBCompact === cachedBookBCompact)

        let batchDeleteFlag = StartFlag()
        let bookBGridTask = Task { @MainActor in
            batchDeleteFlag.started = true
            return await store.loadDownsampledThumbnail(for: bookB.id, targetPixelSize: 512)
        }
        while !batchDeleteFlag.started {
            await Task.yield()
        }
        store.deleteBooks(ids: Set([bookC.id]))

        let loadedBookBGrid = await bookBGridTask.value
        XCTAssertNotNil(loadedBookBGrid)
        XCTAssertNil(store.cachedDownsampledThumbnail(for: bookC.id, targetPixelSize: 256))
        let cachedBookBGrid = try XCTUnwrap(
            store.cachedDownsampledThumbnail(for: bookB.id, targetPixelSize: 512)
        )
        XCTAssertTrue(loadedBookBGrid === cachedBookBGrid)
        XCTAssertTrue(
            store.cachedDownsampledThumbnail(for: bookB.id, targetPixelSize: 256) === cachedBookBCompact
        )
    }

    @MainActor
    func testBookmarkForPDFDirectScanAndDebouncedMarkBookOpened() throws {
        let keyStore = InMemoryVaultKeyStore()
        let store = makeStore(keyStore: keyStore)

        let pdfA = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 8, title: "Signets PDF A"),
                fileExtension: "pdf"
            )
        )
        let pdfB = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 6, title: "Signets PDF B"),
                fileExtension: "pdf"
            )
        )

        let bookmarkA0 = try XCTUnwrap(store.togglePDFBookmark(bookID: pdfA.id, pageIndex: 0, excerpt: "Page 1"))
        let bookmarkA5 = try XCTUnwrap(store.togglePDFBookmark(bookID: pdfA.id, pageIndex: 5, excerpt: "Page 6"))
        let bookmarkA2 = try XCTUnwrap(store.togglePDFBookmark(bookID: pdfA.id, pageIndex: 2, excerpt: "Page 3"))
        let bookmarkB2 = try XCTUnwrap(store.togglePDFBookmark(bookID: pdfB.id, pageIndex: 2, excerpt: "Autre livre"))

        // Direct scan resolves exact book & page without sorting
        XCTAssertEqual(store.bookmarkForPDF(bookID: pdfA.id, pageIndex: 0)?.id, bookmarkA0.id)
        XCTAssertEqual(store.bookmarkForPDF(bookID: pdfA.id, pageIndex: -3)?.id, bookmarkA0.id)
        XCTAssertEqual(store.bookmarkForPDF(bookID: pdfA.id, pageIndex: 2)?.id, bookmarkA2.id)
        XCTAssertEqual(store.bookmarkForPDF(bookID: pdfA.id, pageIndex: 5)?.id, bookmarkA5.id)
        XCTAssertNil(store.bookmarkForPDF(bookID: pdfA.id, pageIndex: 3))
        XCTAssertEqual(store.bookmarkForPDF(bookID: pdfB.id, pageIndex: 2)?.id, bookmarkB2.id)

        // Removing pdfA page 2 leaves pdfB page 2 untouched
        _ = store.togglePDFBookmark(bookID: pdfA.id, pageIndex: 2)
        XCTAssertNil(store.bookmarkForPDF(bookID: pdfA.id, pageIndex: 2))
        XCTAssertEqual(store.bookmarkForPDF(bookID: pdfB.id, pageIndex: 2)?.id, bookmarkB2.id)

        // markBookOpened is debounced and flushed cleanly on reload()
        store.readingStateSaveDebounceInterval = 30.0
        store.markBookOpened(id: pdfA.id)
        XCTAssertTrue(store.hasPendingReadingStateSaves)
        XCTAssertNotNil(store.books.first { $0.id == pdfA.id }?.lastOpenedAt)

        store.reload()
        XCTAssertFalse(store.hasPendingReadingStateSaves)
        let reloadedStore = makeStore(keyStore: keyStore)
        XCTAssertNotNil(reloadedStore.books.first { $0.id == pdfA.id }?.lastOpenedAt)
    }

    @MainActor
    func testPresentedReaderBookAndDisplaySnapshotStayFrozenDuringDebouncedReadingUpdates() throws {
        final class ObservationFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var triggered = false

            var wasTriggered: Bool {
                lock.lock()
                let value = triggered
                lock.unlock()
                return value
            }

            func markTriggered() {
                lock.lock()
                triggered = true
                lock.unlock()
            }
        }

        let store = makeStore()
        store.readingStateSaveDebounceInterval = 30.0

        let pdfBook = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 12, title: "PDF Lecture Fluide"),
                fileExtension: "pdf"
            )
        )
        let epubBook = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "EPUB Lecture Fluide", chapterCount: 6),
                fileExtension: "epub"
            )
        )

        // 1. Opening a book sets both selectedBookToOpen and presentedReaderBook
        store.openBook(pdfBook)
        XCTAssertEqual(store.selectedBookToOpen?.id, pdfBook.id)
        XCTAssertEqual(store.presentedReaderBook?.id, pdfBook.id)

        let initialPresentedBook = try XCTUnwrap(store.presentedReaderBook)
        let filteredCountBeforeTurns = store.filteredBooksComputationCount
        let continueCountBeforeTurns = store.continueReadingComputationCount

        // 2. While the reader is presented, observing `presentedReaderBook` and `visibleDisplaySnapshot`
        //    must NOT fire on debounced PDF/EPUB page turns, while `selectedBookToOpen` stays in sync.
        let pageTurnFlag = ObservationFlag()
        let frozenSnapshot = withObservationTracking {
            _ = store.presentedReaderBook
            return store.visibleDisplaySnapshot
        } onChange: {
            pageTurnFlag.markTriggered()
        }
        XCTAssertTrue(frozenSnapshot.hasBooks)
        XCTAssertEqual(frozenSnapshot.filteredBooks.count, 2)

        for page in 1...5 {
            store.savePDFReadingState(
                bookID: pdfBook.id,
                currentPageIndex: page,
                preferredTheme: .sepia,
                autoCropMargins: true,
                didAdvancePosition: true
            )
        }
        store.saveEPUBReadingState(
            bookID: epubBook.id,
            currentChapterIndex: 2,
            chapterProgressFraction: 0.5,
            preferredTheme: .nuit,
            didAdvancePosition: true
        )

        XCTAssertFalse(pageTurnFlag.wasTriggered)
        XCTAssertEqual(store.presentedReaderBook, initialPresentedBook)
        XCTAssertEqual(store.selectedBookToOpen?.currentPageIndex, 5)
        XCTAssertEqual(store.selectedBookToOpen?.preferredTheme, .sepia)
        XCTAssertEqual(store.selectedBookToOpen?.autoCropMargins, true)
        XCTAssertEqual(store.filteredBooksComputationCount, filteredCountBeforeTurns)
        XCTAssertEqual(store.continueReadingComputationCount, continueCountBeforeTurns)

        // 3. Closing the presented reader triggers observation, clears both tokens, and refreshes live display snapshot
        let closeFlag = ObservationFlag()
        _ = withObservationTracking {
            store.presentedReaderBook
        } onChange: {
            closeFlag.markTriggered()
        }
        store.closePresentedReader()
        XCTAssertTrue(closeFlag.wasTriggered)
        XCTAssertNil(store.presentedReaderBook)
        XCTAssertNil(store.selectedBookToOpen)

        let postCloseSnapshot = store.visibleDisplaySnapshot
        let refreshedPDF = try XCTUnwrap(postCloseSnapshot.filteredBooks.first { $0.id == pdfBook.id })
        let refreshedEPUB = try XCTUnwrap(postCloseSnapshot.filteredBooks.first { $0.id == epubBook.id })
        XCTAssertEqual(refreshedPDF.currentPageIndex, 5)
        XCTAssertEqual(refreshedEPUB.currentChapterIndex, 2)

        // 4. Deleting the presented book (single, batch) or resetting vault clears presentedReaderBook & selectedBookToOpen
        store.openBook(pdfBook)
        XCTAssertEqual(store.presentedReaderBook?.id, pdfBook.id)
        store.deleteBook(id: pdfBook.id)
        XCTAssertNil(store.presentedReaderBook)
        XCTAssertNil(store.selectedBookToOpen)

        store.openBook(epubBook)
        XCTAssertEqual(store.presentedReaderBook?.id, epubBook.id)
        store.deleteBooks(ids: Set([epubBook.id]))
        XCTAssertNil(store.presentedReaderBook)
        XCTAssertNil(store.selectedBookToOpen)

        let thirdBook = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 3, title: "Reset Vault Reader"),
                fileExtension: "pdf"
            )
        )
        store.openBook(thirdBook)
        XCTAssertEqual(store.presentedReaderBook?.id, thirdBook.id)
        store.resetVault()
        XCTAssertNil(store.presentedReaderBook)
        XCTAssertNil(store.selectedBookToOpen)
        XCTAssertFalse(store.visibleDisplaySnapshot.hasBooks)
    }

    func testEncryptedVaultUpdateBooksUpdatesMultipleAndSkipsMissingIDs() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: vaultDirectory, keyStore: keyStore)

        var bookA = try vault.importBook(
            data: PDFTestFixture.makeValidPDF(pageCount: 8, title: "Lot PDF A"),
            fileExtension: "pdf"
        )
        var bookB = try vault.importBook(
            data: EPUBTestFixture.makeEPUB(title: "Lot EPUB B", chapterCount: 5),
            fileExtension: "epub"
        )
        let missingBook = Book(
            title: "Livre Absent",
            sha256: String(repeating: "f", count: 64),
            fileSizeBytes: 256,
            format: .pdf,
            pageCount: 4
        )

        bookA.currentPageIndex = 4
        bookA.preferredTheme = .nuit
        bookA.autoCropMargins = true
        bookA.status = .reading

        bookB.currentChapterIndex = 2
        bookB.chapterProgressFraction = 0.75
        bookB.preferredTheme = .sepia
        bookB.status = .reading

        // Empty batch and missing-only batch are no-ops without throwing
        try vault.updateBooks([])
        try vault.updateBooks([missingBook])

        // Mixed batch updates both existing books in one catalog write and skips the missing ID
        try vault.updateBooks([bookA, missingBook, bookB])

        let catalog = try vault.loadCatalog()
        XCTAssertEqual(catalog.books.count, 2)

        let savedA = try XCTUnwrap(catalog.books.first { $0.id == bookA.id })
        XCTAssertEqual(savedA.currentPageIndex, 4)
        XCTAssertEqual(savedA.preferredTheme, .nuit)
        XCTAssertTrue(savedA.autoCropMargins)
        XCTAssertEqual(savedA.status, .reading)

        let savedB = try XCTUnwrap(catalog.books.first { $0.id == bookB.id })
        XCTAssertEqual(savedB.currentChapterIndex, 2)
        XCTAssertEqual(savedB.chapterProgressFraction, 0.75, accuracy: 0.0001)
        XCTAssertEqual(savedB.preferredTheme, .sepia)
        XCTAssertEqual(savedB.status, .reading)
    }

    @MainActor
    func testWebSourcesStoreSharesVaultLockAndFlushesPendingReadingStateBeforeMutating() throws {
        let keyStore = InMemoryVaultKeyStore()
        let libraryStore = makeStore(keyStore: keyStore)
        libraryStore.readingStateSaveDebounceInterval = 30.0

        let pdfBook = try XCTUnwrap(
            libraryStore.importData(
                PDFTestFixture.makeValidPDF(pageCount: 10, title: "Synchronisation Catalogue"),
                fileExtension: "pdf"
            )
        )

        let webSourcesStore = WebSourcesStore(
            libraryStore: libraryStore,
            loadImmediately: false
        )
        XCTAssertNil(webSourcesStore.currentVault)

        // Stage debounced reading progress inside the debounce window
        libraryStore.savePDFReadingState(
            bookID: pdfBook.id,
            currentPageIndex: 6,
            preferredTheme: .nuit,
            autoCropMargins: true,
            didAdvancePosition: true
        )
        XCTAssertTrue(libraryStore.hasPendingReadingStateSaves)

        // Mutating a WebSource flushes pending reading state first and shares the exact EncryptedVault instance
        let added = webSourcesStore.addWebSource(
            name: "Gallica",
            baseURLString: "https://gallica.bnf.fr",
            allowedHostsInput: "gallica.bnf.fr"
        )
        XCTAssertTrue(added)
        XCTAssertFalse(libraryStore.hasPendingReadingStateSaves)
        XCTAssertTrue(webSourcesStore.currentVault === libraryStore.sharedVault)

        let directVault = try EncryptedVault(rootDirectory: vaultDirectory, keyStore: keyStore)
        let catalogAfterAdd = try directVault.loadCatalog()
        let savedBookAfterAdd = try XCTUnwrap(catalogAfterAdd.books.first { $0.id == pdfBook.id })
        XCTAssertEqual(savedBookAfterAdd.currentPageIndex, 6)
        XCTAssertEqual(savedBookAfterAdd.preferredTheme, .nuit)
        XCTAssertTrue(savedBookAfterAdd.autoCropMargins)
        XCTAssertEqual(savedBookAfterAdd.status, .reading)
        let addedSource = try XCTUnwrap(catalogAfterAdd.webSources.first)
        XCTAssertEqual(addedSource.name, "Gallica")

        // Editing the WebSource within a second debounce window preserves newer reading progress too
        libraryStore.savePDFReadingState(
            bookID: pdfBook.id,
            currentPageIndex: 8,
            preferredTheme: .sepia,
            autoCropMargins: false,
            didAdvancePosition: true
        )
        XCTAssertTrue(libraryStore.hasPendingReadingStateSaves)

        let updated = webSourcesStore.updateWebSource(
            id: addedSource.id,
            name: "Gallica BnF",
            baseURLString: "https://gallica.bnf.fr",
            allowedHostsInput: "gallica.bnf.fr",
            isEnabled: false
        )
        XCTAssertTrue(updated)
        XCTAssertFalse(libraryStore.hasPendingReadingStateSaves)

        let catalogAfterUpdate = try directVault.loadCatalog()
        let savedBookAfterUpdate = try XCTUnwrap(catalogAfterUpdate.books.first { $0.id == pdfBook.id })
        XCTAssertEqual(savedBookAfterUpdate.currentPageIndex, 8)
        XCTAssertEqual(savedBookAfterUpdate.preferredTheme, .sepia)
        XCTAssertFalse(savedBookAfterUpdate.autoCropMargins)
        let updatedSource = try XCTUnwrap(catalogAfterUpdate.webSources.first { $0.id == addedSource.id })
        XCTAssertEqual(updatedSource.name, "Gallica BnF")
        XCTAssertFalse(updatedSource.isEnabled)

        // Resetting LibraryStore's vault makes WebSourcesStore dynamically adopt the new EncryptedVault instance
        let vaultBeforeReset = try XCTUnwrap(libraryStore.sharedVault)
        libraryStore.resetVault()
        let vaultAfterReset = try XCTUnwrap(libraryStore.sharedVault)
        XCTAssertFalse(vaultBeforeReset === vaultAfterReset)

        webSourcesStore.reload()
        XCTAssertTrue(webSourcesStore.currentVault === vaultAfterReset)
        XCTAssertTrue(webSourcesStore.webSources.isEmpty)
    }

    @MainActor
    func testExternalReaderPresentationFreezesDisplaySnapshotAndRestoresOnEnd() throws {
        final class ObservationFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var triggered = false

            var wasTriggered: Bool {
                lock.lock()
                let value = triggered
                lock.unlock()
                return value
            }

            func markTriggered() {
                lock.lock()
                triggered = true
                lock.unlock()
            }
        }

        let store = makeStore()
        store.readingStateSaveDebounceInterval = 30.0

        let pdfBook = try XCTUnwrap(
            store.importData(
                PDFTestFixture.makeValidPDF(pageCount: 10, title: "PDF Statistiques"),
                fileExtension: "pdf"
            )
        )
        let epubBook = try XCTUnwrap(
            store.importData(
                EPUBTestFixture.makeEPUB(title: "EPUB Statistiques", chapterCount: 6),
                fileExtension: "epub"
            )
        )

        XCTAssertFalse(store.isReaderPresented)

        store.beginExternalReaderPresentation()
        XCTAssertTrue(store.isReaderPresented)
        XCTAssertNil(store.presentedReaderBook)

        let filteredCountBeforeTurns = store.filteredBooksComputationCount
        let continueCountBeforeTurns = store.continueReadingComputationCount

        let pageTurnFlag = ObservationFlag()
        let frozenSnapshot = withObservationTracking {
            _ = store.isReaderPresented
            return store.visibleDisplaySnapshot
        } onChange: {
            pageTurnFlag.markTriggered()
        }
        XCTAssertTrue(frozenSnapshot.hasBooks)
        XCTAssertEqual(frozenSnapshot.filteredBooks.count, 2)

        for page in 1...4 {
            store.savePDFReadingState(
                bookID: pdfBook.id,
                currentPageIndex: page,
                preferredTheme: .sepia,
                autoCropMargins: true,
                didAdvancePosition: true
            )
        }
        store.saveEPUBReadingState(
            bookID: epubBook.id,
            currentChapterIndex: 2,
            chapterProgressFraction: 0.4,
            preferredTheme: .nuit,
            didAdvancePosition: true
        )

        XCTAssertFalse(pageTurnFlag.wasTriggered)
        XCTAssertEqual(store.filteredBooksComputationCount, filteredCountBeforeTurns)
        XCTAssertEqual(store.continueReadingComputationCount, continueCountBeforeTurns)
        XCTAssertEqual(
            store.visibleDisplaySnapshot.filteredBooks.first { $0.id == pdfBook.id }?.currentPageIndex,
            0
        )

        // Nested external presentations remain frozen until balanced
        store.beginExternalReaderPresentation()
        store.endExternalReaderPresentation()
        XCTAssertTrue(store.isReaderPresented)

        let endFlag = ObservationFlag()
        _ = withObservationTracking {
            store.isReaderPresented
        } onChange: {
            endFlag.markTriggered()
        }

        store.endExternalReaderPresentation()
        XCTAssertTrue(endFlag.wasTriggered)
        XCTAssertFalse(store.isReaderPresented)

        let liveSnapshot = store.visibleDisplaySnapshot
        XCTAssertEqual(
            liveSnapshot.filteredBooks.first { $0.id == pdfBook.id }?.currentPageIndex,
            4
        )
        XCTAssertEqual(
            liveSnapshot.filteredBooks.first { $0.id == epubBook.id }?.currentChapterIndex,
            2
        )

        // Extra end calls clamp at zero and resetVault clears active external presentation
        store.endExternalReaderPresentation()
        XCTAssertFalse(store.isReaderPresented)

        store.beginExternalReaderPresentation()
        XCTAssertTrue(store.isReaderPresented)
        store.resetVault()
        XCTAssertFalse(store.isReaderPresented)
        XCTAssertFalse(store.visibleDisplaySnapshot.hasBooks)
    }

    private func makeSolidPNGData(color: UIColor, size: CGSize) -> Data? {
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return image.pngData()
    }
}
