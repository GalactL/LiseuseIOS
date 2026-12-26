import CryptoKit
import Foundation
import PDFKit
import UIKit
import XCTest
@testable import Liseuse

private final class SpyFileProtection: FileProtectionApplying, @unchecked Sendable {
    private let wrapped = SystemFileProtection()
    private let lock = NSLock()
    private var _protectedDirectoryPaths: [String] = []
    private var _protectedFilePaths: [String] = []

    var protectedDirectoryPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _protectedDirectoryPaths
    }

    var protectedFilePaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _protectedFilePaths
    }

    func protectDirectory(_ url: URL) throws {
        try wrapped.protectDirectory(url)
        lock.lock()
        _protectedDirectoryPaths.append(Self.normalizedPath(url))
        lock.unlock()
    }

    func protectFile(_ url: URL) throws {
        try wrapped.protectFile(url)
        lock.lock()
        _protectedFilePaths.append(Self.normalizedPath(url))
        lock.unlock()
    }

    static func normalizedPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}

private final class FailingFileProtection: FileProtectionApplying, @unchecked Sendable {
    private let wrapped = SystemFileProtection()
    private let shouldFailFile: @Sendable (URL) -> Bool
    private let failureError: Error

    init(
        failureError: Error = VaultError.ioFailure,
        shouldFailFile: @escaping @Sendable (URL) -> Bool
    ) {
        self.failureError = failureError
        self.shouldFailFile = shouldFailFile
    }

    func protectDirectory(_ url: URL) throws {
        try wrapped.protectDirectory(url)
    }

    func protectFile(_ url: URL) throws {
        if shouldFailFile(url) {
            throw failureError
        }
        try wrapped.protectFile(url)
    }
}

final class EncryptedVaultTests: XCTestCase {
    private static let pdfHeaderBytes: [UInt8] = [0x25, 0x50, 0x44, 0x46, 0x2D]

    private var tempRootDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRootDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("liseuse-encrypted-vault-tests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let tempRootDirectory,
           FileManager.default.fileExists(atPath: tempRootDirectory.path) {
            try? FileManager.default.removeItem(at: tempRootDirectory)
        }
        tempRootDirectory = nil
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func allRegularFiles(under root: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else {
            return []
        }

        var files: [URL] = []
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true {
                files.append(fileURL)
            }
        }
        return files
    }

    private func containsBytes(_ needle: [UInt8], in data: Data) -> Bool {
        data.range(of: Data(needle)) != nil
    }

    private func assertNoPlaintextPDFHeaderOnDisk(
        under root: URL,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let files = try allRegularFiles(under: root)
        for fileURL in files {
            let contents = try Data(contentsOf: fileURL)
            XCTAssertFalse(
                containsBytes(Self.pdfHeaderBytes, in: contents),
                "Found plaintext %PDF- signature on disk in \(fileURL.lastPathComponent)",
                file: file,
                line: line
            )
        }
    }

    private func isExcludedFromBackup(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        return values.isExcludedFromBackup == true
    }

    private func flipByte(at indexFromEnd: Int, in fileURL: URL) throws {
        var data = try Data(contentsOf: fileURL)
        XCTAssertGreaterThan(data.count, indexFromEnd)
        let targetIndex = data.count - 1 - indexFromEnd
        data[targetIndex] ^= 0xFF
        try data.write(to: fileURL, options: [.atomic])
    }

    // MARK: - 1. No Plaintext %PDF- on Disk

    func testImportOpenAndCloseLeavesZeroPlaintextPDFHeadersOnDisk() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)

        let secretTitle = "Carnet Secret Confidentiel"
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 2, title: secretTitle, author: "Auteur Privé")
        let book = try vault.importPDF(data: pdfData)

        let encryptedPDFURL = tempRootDirectory
            .appendingPathComponent("pdfs", isDirectory: true)
            .appendingPathComponent("\(book.id.uuidString).enc", isDirectory: false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: encryptedPDFURL.path))

        let rawEncryptedPDF = try Data(contentsOf: encryptedPDFURL)
        XCTAssertFalse(containsBytes(Self.pdfHeaderBytes, in: rawEncryptedPDF))
        XCTAssertNil(rawEncryptedPDF.range(of: Data(secretTitle.utf8)))

        let session = try vault.openPDF(bookID: book.id)
        XCTAssertEqual(session.storageMode, .inMemory)
        XCTAssertEqual(session.document?.pageCount, 2)
        session.close()
        XCTAssertNil(session.document)
        XCTAssertTrue(session.isClosed)

        try assertNoPlaintextPDFHeaderOnDisk(under: tempRootDirectory)
    }

    // MARK: - 2. Encrypted Thumbnails & Catalog Persistence

    func testEncryptedThumbnailsAndCatalogPersistAcrossVaultReopen() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)

        let pdfData = PDFTestFixture.makeValidPDF(
            pageCount: 3,
            title: "Roman Persistant",
            author: "Clara Auteure"
        )
        let importedBook = try vault.importPDF(data: pdfData)
        XCTAssertTrue(importedBook.hasThumbnail)

        let thumbnailFileURL = tempRootDirectory
            .appendingPathComponent("thumbnails", isDirectory: true)
            .appendingPathComponent("\(importedBook.id.uuidString).enc", isDirectory: false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: thumbnailFileURL.path))

        let rawThumbnailBlob = try Data(contentsOf: thumbnailFileURL)
        let decryptedThumbnail = try XCTUnwrap(try vault.loadThumbnail(for: importedBook.id))
        XCTAssertNotEqual(rawThumbnailBlob, decryptedThumbnail)
        XCTAssertNil(rawThumbnailBlob.range(of: decryptedThumbnail))
        XCTAssertFalse(containsBytes(Self.pdfHeaderBytes, in: rawThumbnailBlob))
        XCTAssertNotNil(UIImage(data: decryptedThumbnail))
        XCTAssertNil(try vault.loadThumbnail(for: UUID()))

        let customThumbnailPayload = Data("custom-thumbnail-bytes".utf8)
        let customBookID = UUID()
        try vault.saveThumbnail(customThumbnailPayload, for: customBookID)
        XCTAssertEqual(try vault.loadThumbnail(for: customBookID), customThumbnailPayload)

        let fixedDate = Date(timeIntervalSince1970: 1_735_000_000)
        let shelf = Shelf(name: "Étagère Privée", createdAt: fixedDate, sortOrder: 1)
        let persistedBook = Book(
            id: importedBook.id,
            title: importedBook.title,
            author: importedBook.author,
            sha256: importedBook.sha256,
            fileSizeBytes: importedBook.fileSizeBytes,
            pageCount: importedBook.pageCount,
            currentPageIndex: 1,
            status: .reading,
            isFavorite: true,
            shelfIDs: [shelf.id],
            addedAt: fixedDate,
            lastOpenedAt: fixedDate,
            hasThumbnail: true,
            preferredTheme: .sepia,
            autoCropMargins: true,
            prefersReflowMode: false
        )
        let bookmark = Bookmark(
            bookID: importedBook.id,
            pageIndex: 2,
            excerpt: "Passage confidentiel à relire",
            createdAt: fixedDate
        )
        let readingSession = ReadingSession(
            bookID: importedBook.id,
            startedAt: fixedDate,
            endedAt: fixedDate.addingTimeInterval(900),
            activeDurationSeconds: 840
        )
        let webSource = WebSource(
            name: "Catalogue Perso",
            baseURLString: "https://bibliotheque.exemple.invalid",
            allowedHosts: ["bibliotheque.exemple.invalid"],
            isEnabled: true,
            isBuiltIn: false,
            createdAt: fixedDate
        )
        let preferences = ReaderPreferences(
            theme: .nuit,
            pageTransition: .curl,
            autoCropMargins: true,
            twoPageSpreadOnPadLandscape: false,
            fontFamily: .dyslexic,
            fontSizePoints: 20.0,
            lineSpacing: .relaxed
        )
        let richCatalog = LibraryCatalog(
            books: [persistedBook],
            shelves: [shelf],
            bookmarks: [bookmark],
            readingSessions: [readingSession],
            webSources: [webSource],
            readerPreferences: preferences
        )
        try vault.saveCatalog(richCatalog)

        let catalogURL = tempRootDirectory.appendingPathComponent("catalog.enc", isDirectory: false)
        let rawCatalogBlob = try Data(contentsOf: catalogURL)
        XCTAssertNil(rawCatalogBlob.range(of: Data("Roman Persistant".utf8)))
        XCTAssertNil(rawCatalogBlob.range(of: Data("Étagère Privée".utf8)))
        XCTAssertNil(rawCatalogBlob.range(of: Data("Passage confidentiel".utf8)))
        XCTAssertNil(rawCatalogBlob.range(of: Data("bibliotheque.exemple.invalid".utf8)))
        XCTAssertFalse(containsBytes(Self.pdfHeaderBytes, in: rawCatalogBlob))

        let reopenedVault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)
        let loadedCatalog = try reopenedVault.loadCatalog()
        XCTAssertEqual(loadedCatalog, richCatalog)
    }

    // MARK: - 3. GCM Tag & Ciphertext Tampering Detection

    func testGCMTagAndCiphertextTamperingThrowsCorruptedEncryptedData() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)

        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 1, title: "Intégrité GCM")
        let book = try vault.importPDF(data: pdfData)

        let pdfURL = tempRootDirectory
            .appendingPathComponent("pdfs", isDirectory: true)
            .appendingPathComponent("\(book.id.uuidString).enc", isDirectory: false)
        let thumbnailURL = tempRootDirectory
            .appendingPathComponent("thumbnails", isDirectory: true)
            .appendingPathComponent("\(book.id.uuidString).enc", isDirectory: false)
        let catalogURL = tempRootDirectory.appendingPathComponent("catalog.enc", isDirectory: false)

        // Flip last byte (GCM authentication tag) of PDF blob
        try flipByte(at: 0, in: pdfURL)
        XCTAssertThrowsError(try vault.openPDF(bookID: book.id)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }

        // Flip last byte (GCM authentication tag) of thumbnail blob
        try flipByte(at: 0, in: thumbnailURL)
        XCTAssertThrowsError(try vault.loadThumbnail(for: book.id)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }

        // Flip last byte (GCM authentication tag) of catalog blob
        try flipByte(at: 0, in: catalogURL)
        XCTAssertThrowsError(try vault.loadCatalog()) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }

        // Nonexistent book ID throws .fileNotFound
        XCTAssertThrowsError(try vault.openPDF(bookID: UUID())) { error in
            XCTAssertEqual(error as? VaultError, .fileNotFound)
        }
    }

    func testAADCrossSwapBetweenBooksFailsAuthentication() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)

        let bookA = try vault.importPDF(data: PDFTestFixture.makeValidPDF(pageCount: 1, title: "Livre AAD A"))
        let bookB = try vault.importPDF(data: PDFTestFixture.makeValidPDF(pageCount: 2, title: "Livre AAD B"))

        let pdfsDir = tempRootDirectory.appendingPathComponent("pdfs", isDirectory: true)
        let bookAURL = pdfsDir.appendingPathComponent("\(bookA.id.uuidString).enc", isDirectory: false)
        let bookBURL = pdfsDir.appendingPathComponent("\(bookB.id.uuidString).enc", isDirectory: false)

        let bookACiphertext = try Data(contentsOf: bookAURL)
        try bookACiphertext.write(to: bookBURL, options: [.atomic])

        XCTAssertThrowsError(try vault.openPDF(bookID: bookB.id)) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }
    }

    // MARK: - 4. Backup Exclusion & File Protection

    func testBackupExclusionAndFileProtectionAppliedToAllDirectoriesAndFiles() throws {
        let keyStore = InMemoryVaultKeyStore()
        let spyProtection = SpyFileProtection()
        let vault = try EncryptedVault(
            rootDirectory: tempRootDirectory,
            keyStore: keyStore,
            protection: spyProtection
        )

        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 1, title: "Protection Fichiers")
        let book = try vault.importPDF(data: pdfData)

        let rootDirectory = try XCTUnwrap(tempRootDirectory)
        let pdfsDir = rootDirectory.appendingPathComponent("pdfs", isDirectory: true)
        let thumbnailsDir = rootDirectory.appendingPathComponent("thumbnails", isDirectory: true)
        let tmpDir = rootDirectory.appendingPathComponent("tmp", isDirectory: true)
        let metadataURL = rootDirectory.appendingPathComponent("vault-meta.json", isDirectory: false)
        let catalogURL = rootDirectory.appendingPathComponent("catalog.enc", isDirectory: false)
        let pdfURL = pdfsDir.appendingPathComponent("\(book.id.uuidString).enc", isDirectory: false)
        let thumbnailURL = thumbnailsDir.appendingPathComponent("\(book.id.uuidString).enc", isDirectory: false)

        let expectedDirectories = [rootDirectory, pdfsDir, thumbnailsDir, tmpDir]
        let expectedFiles = [metadataURL, catalogURL, pdfURL, thumbnailURL]

        for dir in expectedDirectories {
            XCTAssertTrue(try isExcludedFromBackup(dir), "Directory not excluded from backup: \(dir.lastPathComponent)")
            XCTAssertTrue(
                spyProtection.protectedDirectoryPaths.contains(SpyFileProtection.normalizedPath(dir)),
                "SpyFileProtection.protectDirectory was not called for \(dir.lastPathComponent)"
            )
        }

        for file in expectedFiles {
            XCTAssertTrue(try isExcludedFromBackup(file), "File not excluded from backup: \(file.lastPathComponent)")
            XCTAssertTrue(
                spyProtection.protectedFilePaths.contains(SpyFileProtection.normalizedPath(file)),
                "SpyFileProtection.protectFile was not called for \(file.lastPathComponent)"
            )
        }
    }

    // MARK: - 5. Key-Mismatch Resilience & Reset Vault

    func testKeyMismatchPreservesFilesAndStaticAndInstanceResetRecoverCleanly() throws {
        let originalKeyStore = InMemoryVaultKeyStore()
        let initialVault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: originalKeyStore)

        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 1, title: "Livre Avant Réinstallation")
        let book = try initialVault.importPDF(data: pdfData)

        let catalogURL = tempRootDirectory.appendingPathComponent("catalog.enc", isDirectory: false)
        let pdfURL = tempRootDirectory
            .appendingPathComponent("pdfs", isDirectory: true)
            .appendingPathComponent("\(book.id.uuidString).enc", isDirectory: false)
        let catalogSnapshot = try Data(contentsOf: catalogURL)
        let pdfSnapshot = try Data(contentsOf: pdfURL)

        // Case A: Empty key store -> throws .keyMismatch without altering files on disk
        let emptyKeyStore = InMemoryVaultKeyStore()
        XCTAssertThrowsError(
            try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: emptyKeyStore)
        ) { error in
            XCTAssertEqual(error as? VaultError, .keyMismatch)
        }
        XCTAssertEqual(try Data(contentsOf: catalogURL), catalogSnapshot)
        XCTAssertEqual(try Data(contentsOf: pdfURL), pdfSnapshot)

        // Case B: Different key -> throws .keyMismatch without altering files on disk
        let wrongKeyStore = InMemoryVaultKeyStore(initialKey: KeychainMasterKeyStore.generateMasterKey())
        XCTAssertThrowsError(
            try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: wrongKeyStore)
        ) { error in
            XCTAssertEqual(error as? VaultError, .keyMismatch)
        }
        XCTAssertEqual(try Data(contentsOf: catalogURL), catalogSnapshot)
        XCTAssertEqual(try Data(contentsOf: pdfURL), pdfSnapshot)

        // Case C: Static recovery via EncryptedVault.resetVault(at:keyStore:)
        try EncryptedVault.resetVault(at: tempRootDirectory, keyStore: emptyKeyStore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: catalogURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pdfURL.path))
        XCTAssertNotNil(try emptyKeyStore.loadKey())

        let recoveredVault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: emptyKeyStore)
        XCTAssertEqual(try recoveredVault.loadCatalog(), .empty)

        let freshPDF = PDFTestFixture.makeValidPDF(pageCount: 2, title: "Livre Après Reset")
        let freshBook = try recoveredVault.importPDF(data: freshPDF)
        let session = try recoveredVault.openPDF(bookID: freshBook.id)
        XCTAssertEqual(session.document?.pageCount, 2)
        session.close()

        // Case D: Instance resetVault() wipes old files, rotates key, and supports fresh imports
        let keyBeforeInstanceReset = try XCTUnwrap(try emptyKeyStore.loadKey()).withUnsafeBytes { Data($0) }
        try recoveredVault.resetVault()
        let keyAfterInstanceReset = try XCTUnwrap(try emptyKeyStore.loadKey()).withUnsafeBytes { Data($0) }
        XCTAssertNotEqual(keyBeforeInstanceReset, keyAfterInstanceReset)
        XCTAssertEqual(try recoveredVault.loadCatalog(), .empty)

        let postResetBook = try recoveredVault.importPDF(data: freshPDF)
        let reopenedAfterInstanceReset = try EncryptedVault(
            rootDirectory: tempRootDirectory,
            keyStore: emptyKeyStore
        )
        XCTAssertEqual(try reopenedAfterInstanceReset.loadCatalog().books.map(\.id), [postResetBook.id])
    }

    func testMissingMetadataWithExistingEncryptedFilesThrowsKeyMismatchWithoutDataLoss() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)
        let book = try vault.importPDF(data: PDFTestFixture.makeValidPDF(pageCount: 1, title: "Orphelin"))

        let metadataURL = tempRootDirectory.appendingPathComponent("vault-meta.json", isDirectory: false)
        let pdfURL = tempRootDirectory
            .appendingPathComponent("pdfs", isDirectory: true)
            .appendingPathComponent("\(book.id.uuidString).enc", isDirectory: false)
        try FileManager.default.removeItem(at: metadataURL)

        XCTAssertThrowsError(
            try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)
        ) { error in
            XCTAssertEqual(error as? VaultError, .keyMismatch)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdfURL.path))

        // Unreadable vault-meta.json (e.g. I/O failure) throws .ioFailure without deleting encrypted files
        try FileManager.default.createDirectory(at: metadataURL, withIntermediateDirectories: true)
        XCTAssertThrowsError(
            try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)
        ) { error in
            XCTAssertEqual(error as? VaultError, .ioFailure)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdfURL.path))
        try FileManager.default.removeItem(at: metadataURL)

        // Corrupted vault-meta.json throws .corruptedEncryptedData without deleting encrypted files
        try Data("{not-valid-json".utf8).write(to: metadataURL, options: [.atomic])
        XCTAssertThrowsError(
            try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)
        ) { error in
            XCTAssertEqual(error as? VaultError, .corruptedEncryptedData)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdfURL.path))
    }

    // MARK: - 6. SHA-256 Deduplication & Title Resolution

    func testSHA256DeduplicationAndAllowDuplicateOverride() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)

        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 2, title: "Essai Unique")
        let firstBook = try vault.importPDF(data: pdfData)
        XCTAssertEqual(try vault.findDuplicateBook(sha256: firstBook.sha256)?.id, firstBook.id)

        XCTAssertThrowsError(try vault.importPDF(data: pdfData)) { error in
            XCTAssertEqual(
                error as? VaultError,
                .duplicateBook(existingID: firstBook.id, sha256: firstBook.sha256)
            )
        }
        XCTAssertEqual(try vault.loadCatalog().books.count, 1)

        let duplicateBook = try vault.importPDF(data: pdfData, allowDuplicate: true)
        XCTAssertNotEqual(duplicateBook.id, firstBook.id)
        XCTAssertEqual(duplicateBook.sha256, firstBook.sha256)
        XCTAssertEqual(try vault.loadCatalog().books.count, 2)

        // Title resolution fallback: PDF title -> trimmed suggestedTitle -> "Document sans titre"
        let untitledPDF = PDFTestFixture.makeValidPDF(pageCount: 1, title: nil, author: nil)
        let withSuggested = try vault.importPDF(data: untitledPDF, suggestedTitle: "  Manuel Illustré  ")
        XCTAssertEqual(withSuggested.title, "Manuel Illustré")

        let withFallback = try vault.importPDF(data: untitledPDF, suggestedTitle: "   ", allowDuplicate: true)
        XCTAssertEqual(withFallback.title, "Document sans titre")
    }

    // MARK: - 7. Decryption Lifecycle (In-Memory vs Ephemeral File + Deinit)

    func testDecryptionLifecycleInMemoryAndEphemeralFileAndDeinitCleanup() throws {
        let keyStore = InMemoryVaultKeyStore()
        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 3, title: "Cycle de Vie Déchiffrement")
        let tmpDir = tempRootDirectory.appendingPathComponent("tmp", isDirectory: true)

        // In-memory mode (file size <= default 50 MiB threshold)
        let inMemoryVault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)
        let book = try inMemoryVault.importPDF(data: pdfData)

        let memorySession = try inMemoryVault.openPDF(bookID: book.id)
        XCTAssertEqual(memorySession.storageMode, .inMemory)
        XCTAssertEqual(memorySession.document?.pageCount, 3)
        XCTAssertFalse(memorySession.isClosed)
        XCTAssertNil(memorySession.activeEphemeralFileURL)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil).isEmpty)

        memorySession.close()
        memorySession.close() // Idempotent
        XCTAssertTrue(memorySession.isClosed)
        XCTAssertNil(memorySession.document)

        // Ephemeral file mode (file size > 16 bytes threshold) with explicit close()
        let ephemeralVault = try EncryptedVault(
            rootDirectory: tempRootDirectory,
            keyStore: keyStore,
            inMemoryThresholdBytes: 16
        )
        let ephemeralSession = try ephemeralVault.openPDF(bookID: book.id)
        XCTAssertEqual(ephemeralSession.storageMode, .ephemeralFile)
        XCTAssertEqual(ephemeralSession.document?.pageCount, 3)
        XCTAssertFalse(ephemeralSession.isClosed)

        let tempFileURL = try XCTUnwrap(ephemeralSession.activeEphemeralFileURL)
        XCTAssertEqual(
            SpyFileProtection.normalizedPath(tempFileURL.deletingLastPathComponent()),
            SpyFileProtection.normalizedPath(tmpDir)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempFileURL.path))
        XCTAssertTrue(try isExcludedFromBackup(tempFileURL))

        ephemeralSession.close()
        XCTAssertTrue(ephemeralSession.isClosed)
        XCTAssertNil(ephemeralSession.document)
        XCTAssertNil(ephemeralSession.activeEphemeralFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempFileURL.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil).isEmpty)
        try assertNoPlaintextPDFHeaderOnDisk(under: tempRootDirectory)

        // Ephemeral file automatic cleanup on deinit without calling close()
        let cleanedURL: URL = try autoreleasepool {
            let scopedSession = try ephemeralVault.openPDF(bookID: book.id)
            XCTAssertEqual(scopedSession.storageMode, .ephemeralFile)
            let url = try XCTUnwrap(scopedSession.activeEphemeralFileURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            return url
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: cleanedURL.path))
        try assertNoPlaintextPDFHeaderOnDisk(under: tempRootDirectory)
    }

    // MARK: - 8. Residual Ephemeral File Purge

    func testResidualEphemeralFilesArePurgedOnVaultInitAndStaticPurge() throws {
        let tmpDir = tempRootDirectory.appendingPathComponent("tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        let staleFileURL = tmpDir.appendingPathComponent("stale.pdf", isDirectory: false)
        try Data("%PDF-1.7 residual plaintext".utf8).write(to: staleFileURL, options: [.atomic])
        XCTAssertTrue(FileManager.default.fileExists(atPath: staleFileURL.path))

        // Init immediately purges tmp/
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleFileURL.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil).isEmpty)
        try assertNoPlaintextPDFHeaderOnDisk(under: tempRootDirectory)

        // Direct static purgeEphemeralFiles(in:) also removes leftover files
        let secondStaleURL = tmpDir.appendingPathComponent("crash-leftover.pdf", isDirectory: false)
        try Data("%PDF-1.7 leftover".utf8).write(to: secondStaleURL, options: [.atomic])
        EncryptedVault.purgeEphemeralFiles(in: tempRootDirectory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondStaleURL.path))

        // Instance purgeEphemeralFiles() also cleans tmp/
        let thirdStaleURL = tmpDir.appendingPathComponent("background-leftover.pdf", isDirectory: false)
        try Data("%PDF-1.7 background".utf8).write(to: thirdStaleURL, options: [.atomic])
        vault.purgeEphemeralFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: thirdStaleURL.path))
    }

    func testPurgeEphemeralFilesClosesLiveEphemeralSessions() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(
            rootDirectory: tempRootDirectory,
            keyStore: keyStore,
            inMemoryThresholdBytes: 16
        )
        let book = try vault.importPDF(data: PDFTestFixture.makeValidPDF(pageCount: 2, title: "Session Active"))

        let session = try vault.openPDF(bookID: book.id)
        XCTAssertEqual(session.storageMode, .ephemeralFile)
        XCTAssertFalse(session.isClosed)
        XCTAssertEqual(session.document?.pageCount, 2)

        let tempFileURL = try XCTUnwrap(session.activeEphemeralFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempFileURL.path))

        EncryptedVault.purgeEphemeralFiles(in: tempRootDirectory)

        XCTAssertTrue(session.isClosed)
        XCTAssertNil(session.document)
        XCTAssertNil(session.activeEphemeralFileURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempFileURL.path))

        let tmpDir = tempRootDirectory.appendingPathComponent("tmp", isDirectory: true)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil).isEmpty)
        try assertNoPlaintextPDFHeaderOnDisk(under: tempRootDirectory)
    }

    func testInitPreservesOtherLiveEphemeralSessionWhilePurgingOrphans() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault1 = try EncryptedVault(
            rootDirectory: tempRootDirectory,
            keyStore: keyStore,
            inMemoryThresholdBytes: 16
        )
        let book = try vault1.importPDF(data: PDFTestFixture.makeValidPDF(pageCount: 2, title: "Session Partagée"))

        let session = try vault1.openPDF(bookID: book.id)
        XCTAssertEqual(session.storageMode, .ephemeralFile)
        XCTAssertFalse(session.isClosed)

        let liveTempFileURL = try XCTUnwrap(session.activeEphemeralFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: liveTempFileURL.path))

        let tmpDir = tempRootDirectory.appendingPathComponent("tmp", isDirectory: true)
        let orphanFileURL = tmpDir.appendingPathComponent("orphan-crash.pdf", isDirectory: false)
        try Data("%PDF-1.7 orphan".utf8).write(to: orphanFileURL, options: [.atomic])
        XCTAssertTrue(FileManager.default.fileExists(atPath: orphanFileURL.path))

        let vault2 = try EncryptedVault(
            rootDirectory: tempRootDirectory,
            keyStore: keyStore,
            inMemoryThresholdBytes: 16
        )
        _ = try vault2.loadCatalog()

        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanFileURL.path))
        XCTAssertFalse(session.isClosed)
        XCTAssertEqual(session.document?.pageCount, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: liveTempFileURL.path))

        session.close()
        XCTAssertTrue(session.isClosed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: liveTempFileURL.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil).isEmpty)
    }

    // MARK: - 9. Complete deleteBook(id:)

    func testDeleteBookRemovesBookBookmarksSessionsAndEncryptedBlobsOnlyForTargetBook() throws {
        let keyStore = InMemoryVaultKeyStore()
        let vault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)

        let bookA = try vault.importPDF(data: PDFTestFixture.makeValidPDF(pageCount: 2, title: "Livre A"))
        let bookB = try vault.importPDF(data: PDFTestFixture.makeValidPDF(pageCount: 3, title: "Livre B"))

        let now = Date(timeIntervalSince1970: 1_735_100_000)
        var catalog = try vault.loadCatalog()
        catalog.bookmarks = [
            Bookmark(bookID: bookA.id, pageIndex: 0, excerpt: "Signet A1", createdAt: now),
            Bookmark(bookID: bookA.id, pageIndex: 1, excerpt: "Signet A2", createdAt: now),
            Bookmark(bookID: bookB.id, pageIndex: 2, excerpt: "Signet B1", createdAt: now)
        ]
        catalog.readingSessions = [
            ReadingSession(bookID: bookA.id, startedAt: now, endedAt: now.addingTimeInterval(300), activeDurationSeconds: 280),
            ReadingSession(bookID: bookB.id, startedAt: now, endedAt: now.addingTimeInterval(600), activeDurationSeconds: 590)
        ]
        try vault.saveCatalog(catalog)

        try vault.deleteBook(id: bookA.id)

        let updatedCatalog = try vault.loadCatalog()
        XCTAssertEqual(updatedCatalog.books.map(\.id), [bookB.id])
        XCTAssertEqual(updatedCatalog.bookmarks.map(\.bookID), [bookB.id])
        XCTAssertEqual(updatedCatalog.readingSessions.map(\.bookID), [bookB.id])

        let pdfsDir = tempRootDirectory.appendingPathComponent("pdfs", isDirectory: true)
        let thumbnailsDir = tempRootDirectory.appendingPathComponent("thumbnails", isDirectory: true)

        XCTAssertFalse(FileManager.default.fileExists(atPath: pdfsDir.appendingPathComponent("\(bookA.id.uuidString).enc").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: thumbnailsDir.appendingPathComponent("\(bookA.id.uuidString).enc").path))

        XCTAssertTrue(FileManager.default.fileExists(atPath: pdfsDir.appendingPathComponent("\(bookB.id.uuidString).enc").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: thumbnailsDir.appendingPathComponent("\(bookB.id.uuidString).enc").path))

        let sessionB = try vault.openPDF(bookID: bookB.id)
        XCTAssertEqual(sessionB.document?.pageCount, 3)
        sessionB.close()
    }

    // MARK: - 10. Import Rollback on Failure

    func testImportRollbackCleansUpOrphanFilesWhenCatalogSaveFails() throws {
        let keyStore = InMemoryVaultKeyStore()
        let failingProtection = FailingFileProtection(failureError: VaultError.ioFailure) { url in
            url.lastPathComponent == "catalog.enc"
        }
        let vault = try EncryptedVault(
            rootDirectory: tempRootDirectory,
            keyStore: keyStore,
            protection: failingProtection
        )

        let pdfData = PDFTestFixture.makeValidPDF(pageCount: 2, title: "Import Échoué")
        XCTAssertThrowsError(try vault.importPDF(data: pdfData)) { error in
            XCTAssertEqual(error as? VaultError, .ioFailure)
        }

        let pdfsDir = tempRootDirectory.appendingPathComponent("pdfs", isDirectory: true)
        let thumbnailsDir = tempRootDirectory.appendingPathComponent("thumbnails", isDirectory: true)
        let catalogURL = tempRootDirectory.appendingPathComponent("catalog.enc", isDirectory: false)

        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: pdfsDir, includingPropertiesForKeys: nil).isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(at: thumbnailsDir, includingPropertiesForKeys: nil).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: catalogURL.path))
        XCTAssertEqual(try vault.loadCatalog(), .empty)
    }

    func testImportRollbackPreservesExistingBookWhenSubsequentImportFails() throws {
        let keyStore = InMemoryVaultKeyStore()
        let initialVault = try EncryptedVault(rootDirectory: tempRootDirectory, keyStore: keyStore)
        let existingBook = try initialVault.importPDF(
            data: PDFTestFixture.makeValidPDF(pageCount: 1, title: "Livre Existant")
        )

        let failingProtection = FailingFileProtection(failureError: VaultError.ioFailure) { url in
            url.lastPathComponent == "catalog.enc"
        }
        let vault = try EncryptedVault(
            rootDirectory: tempRootDirectory,
            keyStore: keyStore,
            protection: failingProtection
        )

        let secondPDF = PDFTestFixture.makeValidPDF(pageCount: 2, title: "Deuxième Import Échoué")
        XCTAssertThrowsError(try vault.importPDF(data: secondPDF)) { error in
            XCTAssertEqual(error as? VaultError, .ioFailure)
        }

        let pdfsDir = tempRootDirectory.appendingPathComponent("pdfs", isDirectory: true)
        let thumbnailsDir = tempRootDirectory.appendingPathComponent("thumbnails", isDirectory: true)

        let pdfEntries = try FileManager.default.contentsOfDirectory(at: pdfsDir, includingPropertiesForKeys: nil)
        let thumbnailEntries = try FileManager.default.contentsOfDirectory(at: thumbnailsDir, includingPropertiesForKeys: nil)

        XCTAssertEqual(pdfEntries.map(\.lastPathComponent), ["\(existingBook.id.uuidString).enc"])
        XCTAssertEqual(thumbnailEntries.map(\.lastPathComponent), ["\(existingBook.id.uuidString).enc"])
        XCTAssertEqual(try vault.loadCatalog().books.map(\.id), [existingBook.id])
    }
}
