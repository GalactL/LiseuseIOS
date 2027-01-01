import CryptoKit
import Foundation
import PDFKit

protocol FileProtectionApplying: Sendable {
    func protectDirectory(_ url: URL) throws
    func protectFile(_ url: URL) throws
}

struct SystemFileProtection: FileProtectionApplying {
    init() {}

    func protectDirectory(_ url: URL) throws {
        try applyProtection(to: url)
    }

    func protectFile(_ url: URL) throws {
        try applyProtection(to: url)
    }

    private func applyProtection(to url: URL) throws {
        var mutableURL = url
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try mutableURL.setResourceValues(resourceValues)

        do {
            try FileManager.default.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: url.path
            )
        } catch {
            if Self.isFileProtectionUnsupportedError(error) {
                VaultLogger.warning("Complete file protection attribute is unsupported on the current volume")
            } else {
                throw error
            }
        }
    }

    private static func isFileProtectionUnsupportedError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain &&
            nsError.code == CocoaError.featureUnsupported.rawValue {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain &&
            (nsError.code == Int(POSIXErrorCode.ENOTSUP.rawValue) ||
             nsError.code == Int(POSIXErrorCode.EOPNOTSUPP.rawValue)) {
            return true
        }
        if let underlyingError = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isFileProtectionUnsupportedError(underlyingError)
        }
        return false
    }
}

private final class EphemeralSessionRegistry: @unchecked Sendable {
    private final class WeakSessionBox {
        weak var session: DecryptedPDFSession?

        init(_ session: DecryptedPDFSession) {
            self.session = session
        }
    }

    static let shared = EphemeralSessionRegistry()

    private let lock = NSLock()
    private var sessionsByVaultPath: [String: [WeakSessionBox]] = [:]

    func register(_ session: DecryptedPDFSession, for rootDirectory: URL) {
        let key = Self.normalizedPath(for: rootDirectory)
        lock.lock()
        defer { lock.unlock() }

        var boxes = (sessionsByVaultPath[key] ?? []).filter { $0.session != nil }
        boxes.append(WeakSessionBox(session))
        sessionsByVaultPath[key] = boxes
    }

    func activeEphemeralFilePaths(for rootDirectory: URL) -> Set<String> {
        let key = Self.normalizedPath(for: rootDirectory)
        let sessions: [DecryptedPDFSession]

        lock.lock()
        let liveBoxes = (sessionsByVaultPath[key] ?? []).filter { $0.session != nil }
        if liveBoxes.isEmpty {
            sessionsByVaultPath.removeValue(forKey: key)
        } else {
            sessionsByVaultPath[key] = liveBoxes
        }
        sessions = liveBoxes.compactMap(\.session)
        lock.unlock()

        var paths = Set<String>()
        for session in sessions {
            if let fileURL = session.activeEphemeralFileURL {
                paths.insert(Self.normalizedPath(for: fileURL))
            }
        }
        return paths
    }

    func drainSessions(for rootDirectory: URL) -> [DecryptedPDFSession] {
        let key = Self.normalizedPath(for: rootDirectory)
        lock.lock()
        let boxes = sessionsByVaultPath.removeValue(forKey: key) ?? []
        lock.unlock()
        return boxes.compactMap(\.session)
    }

    static func normalizedPath(for url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}

final class EncryptedVault: @unchecked Sendable {
    private struct VaultMetadata: Codable {
        let schemaVersion: Int
        let salt: Data
        let keyFingerprint: Data
    }

    static let defaultInMemoryThresholdBytes: Int = 50 * 1024 * 1024

    private static let metadataSchemaVersion = 1
    private static let untitledFallbackTitle = "Document sans titre"
    private static let catalogAAD = Data("liseuse:v1:catalog".utf8)

    let rootDirectory: URL

    private let pdfsDirectoryURL: URL
    private let epubsDirectoryURL: URL
    private let thumbnailsDirectoryURL: URL
    private let tmpDirectoryURL: URL
    private let catalogFileURL: URL
    private let metadataFileURL: URL

    private let keyStore: VaultKeyProviding
    private let protection: FileProtectionApplying
    private let inMemoryThresholdBytes: Int

    private let lock = NSLock()
    private var masterKey: SymmetricKey

    static func defaultRootDirectory(fileManager: FileManager = .default) -> URL {
        if let appSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            return appSupport.appendingPathComponent("LiseuseVault", isDirectory: true)
        }
        return fileManager.temporaryDirectory.appendingPathComponent("LiseuseVault", isDirectory: true)
    }

    static func purgeEphemeralFiles(
        in rootDirectory: URL = EncryptedVault.defaultRootDirectory(),
        fileManager: FileManager = .default
    ) {
        let liveSessions = EphemeralSessionRegistry.shared.drainSessions(for: rootDirectory)
        for session in liveSessions {
            session.close()
        }

        purgeFilesInTmpDirectory(
            in: rootDirectory,
            fileManager: fileManager,
            excludingNormalizedPaths: []
        )
    }

    static func resetVault(
        at rootDirectory: URL = EncryptedVault.defaultRootDirectory(),
        keyStore: VaultKeyProviding = KeychainMasterKeyStore(),
        protection: FileProtectionApplying = SystemFileProtection()
    ) throws {
        _ = try performResetVault(
            at: rootDirectory,
            keyStore: keyStore,
            protection: protection,
            fileManager: .default
        )
    }

    init(
        rootDirectory: URL = EncryptedVault.defaultRootDirectory(),
        keyStore: VaultKeyProviding = KeychainMasterKeyStore(),
        protection: FileProtectionApplying = SystemFileProtection(),
        inMemoryThresholdBytes: Int = EncryptedVault.defaultInMemoryThresholdBytes
    ) throws {
        let pdfsDir = rootDirectory.appendingPathComponent("pdfs", isDirectory: true)
        let epubsDir = rootDirectory.appendingPathComponent("epubs", isDirectory: true)
        let thumbnailsDir = rootDirectory.appendingPathComponent("thumbnails", isDirectory: true)
        let tmpDir = rootDirectory.appendingPathComponent("tmp", isDirectory: true)
        let catalogURL = rootDirectory.appendingPathComponent("catalog.enc", isDirectory: false)
        let metaURL = rootDirectory.appendingPathComponent("vault-meta.json", isDirectory: false)

        let fileManager = FileManager.default
        try Self.ensureDirectoriesExistAndProtected(
            rootDirectory: rootDirectory,
            protection: protection,
            fileManager: fileManager
        )

        Self.purgeOrphanedEphemeralFiles(in: rootDirectory, fileManager: fileManager)

        let resolvedMasterKey: SymmetricKey
        if fileManager.fileExists(atPath: metaURL.path) {
            let metadata = try Self.readMetadata(at: metaURL)
            guard let key = try keyStore.loadKey() else {
                VaultLogger.warning("Vault metadata exists but master key is missing from key store")
                throw VaultError.keyMismatch
            }
            guard AESGCMCipher.verifyKeyFingerprint(
                metadata.keyFingerprint,
                for: key,
                salt: metadata.salt
            ) else {
                VaultLogger.warning("Master key does not match existing vault fingerprint")
                throw VaultError.keyMismatch
            }
            resolvedMasterKey = key
        } else {
            let hasExistingData = try Self.hasExistingEncryptedData(
                catalogFileURL: catalogURL,
                pdfsDirectoryURL: pdfsDir,
                epubsDirectoryURL: epubsDir,
                thumbnailsDirectoryURL: thumbnailsDir,
                fileManager: fileManager
            )
            if hasExistingData {
                VaultLogger.warning("Encrypted vault files exist without metadata sentinel")
                throw VaultError.keyMismatch
            }

            let resolvedKey: SymmetricKey
            if let existingKey = try keyStore.loadKey() {
                resolvedKey = existingKey
            } else {
                let generatedKey = KeychainMasterKeyStore.generateMasterKey()
                try keyStore.saveKey(generatedKey)
                resolvedKey = generatedKey
            }

            try Self.writeFreshMetadata(
                for: resolvedKey,
                to: metaURL,
                protection: protection
            )
            resolvedMasterKey = resolvedKey
        }

        self.rootDirectory = rootDirectory
        self.pdfsDirectoryURL = pdfsDir
        self.epubsDirectoryURL = epubsDir
        self.thumbnailsDirectoryURL = thumbnailsDir
        self.tmpDirectoryURL = tmpDir
        self.catalogFileURL = catalogURL
        self.metadataFileURL = metaURL
        self.keyStore = keyStore
        self.protection = protection
        self.inMemoryThresholdBytes = max(0, inMemoryThresholdBytes)
        self.masterKey = resolvedMasterKey
    }

    func loadCatalog() throws -> LibraryCatalog {
        lock.lock()
        defer { lock.unlock() }
        return try loadCatalogLocked()
    }

    func saveCatalog(_ catalog: LibraryCatalog) throws {
        lock.lock()
        defer { lock.unlock() }
        try saveCatalogLocked(catalog)
    }

    func findDuplicateBook(sha256: String) throws -> Book? {
        lock.lock()
        defer { lock.unlock() }
        let catalog = try loadCatalogLocked()
        let normalizedHash = sha256.lowercased()
        return catalog.books.first { $0.sha256.lowercased() == normalizedHash }
    }

    func importPDF(
        data: Data,
        suggestedTitle: String? = nil,
        allowDuplicate: Bool = false
    ) throws -> Book {
        lock.lock()
        defer { lock.unlock() }

        let validated = try PDFValidator.validate(data)
        let catalog = try loadCatalogLocked()

        if !allowDuplicate,
           let existing = catalog.books.first(where: {
               $0.sha256.lowercased() == validated.sha256.lowercased()
           }) {
            throw VaultError.duplicateBook(existingID: existing.id, sha256: validated.sha256)
        }

        let resolvedTitle = Self.resolveTitle(
            pdfTitle: validated.title,
            suggestedTitle: suggestedTitle
        )
        let bookID = UUID()
        let pdfURL = pdfFileURL(for: bookID)
        let thumbnailURL = thumbnailFileURL(for: bookID)
        let fileManager = FileManager.default

        let previousCatalogData: Data?
        if fileManager.fileExists(atPath: catalogFileURL.path) {
            do {
                previousCatalogData = try Data(contentsOf: catalogFileURL)
            } catch {
                VaultLogger.error("Failed to snapshot existing catalog before import", code: "catalog_snapshot")
                throw VaultError.ioFailure
            }
        } else {
            previousCatalogData = nil
        }
        var attemptedCatalogSave = false

        do {
            let sealedPDF = try AESGCMCipher.seal(
                data,
                using: masterKey,
                authenticating: Self.pdfAAD(for: bookID)
            )
            try writeProtectedAtomically(sealedPDF, to: pdfURL)

            var hasThumbnail = false
            if let thumbnailData = PDFValidator.renderThumbnail(from: data) {
                let sealedThumbnail = try AESGCMCipher.seal(
                    thumbnailData,
                    using: masterKey,
                    authenticating: Self.thumbnailAAD(for: bookID)
                )
                try writeProtectedAtomically(sealedThumbnail, to: thumbnailURL)
                hasThumbnail = true
            }

            let book = Book(
                id: bookID,
                title: resolvedTitle,
                author: validated.author,
                sha256: validated.sha256,
                fileSizeBytes: validated.fileSizeBytes,
                pageCount: validated.pageCount,
                hasThumbnail: hasThumbnail
            )

            var updatedCatalog = catalog
            updatedCatalog.books.append(book)
            attemptedCatalogSave = true
            try saveCatalogLocked(updatedCatalog)
            return book
        } catch {
            try? Self.removeItemIfExists(at: pdfURL, fileManager: fileManager)
            try? Self.removeItemIfExists(at: thumbnailURL, fileManager: fileManager)
            if attemptedCatalogSave {
                if let previousCatalogData {
                    try? Self.writeProtectedAtomically(
                        previousCatalogData,
                        to: catalogFileURL,
                        protection: protection
                    )
                } else {
                    try? Self.removeItemIfExists(at: catalogFileURL, fileManager: fileManager)
                }
            }
            throw error
        }
    }

    func importEPUB(
        data: Data,
        suggestedTitle: String? = nil,
        allowDuplicate: Bool = false
    ) throws -> Book {
        lock.lock()
        defer { lock.unlock() }

        let validated = try EPUBValidator.validate(data)
        let catalog = try loadCatalogLocked()

        if !allowDuplicate,
           let existing = catalog.books.first(where: {
               $0.sha256.lowercased() == validated.sha256.lowercased()
           }) {
            throw VaultError.duplicateBook(existingID: existing.id, sha256: validated.sha256)
        }

        let resolvedTitle = Self.resolveTitle(
            pdfTitle: validated.title,
            suggestedTitle: suggestedTitle
        )
        let bookID = UUID()
        let epubURL = epubFileURL(for: bookID)
        let thumbnailURL = thumbnailFileURL(for: bookID)
        let fileManager = FileManager.default

        let previousCatalogData: Data?
        if fileManager.fileExists(atPath: catalogFileURL.path) {
            do {
                previousCatalogData = try Data(contentsOf: catalogFileURL)
            } catch {
                VaultLogger.error("Failed to snapshot existing catalog before EPUB import", code: "catalog_snapshot")
                throw VaultError.ioFailure
            }
        } else {
            previousCatalogData = nil
        }
        var attemptedCatalogSave = false

        do {
            let sealedEPUB = try AESGCMCipher.seal(
                data,
                using: masterKey,
                authenticating: Self.epubAAD(for: bookID)
            )
            try writeProtectedAtomically(sealedEPUB, to: epubURL)

            var hasThumbnail = false
            if let thumbnailData = validated.coverImageData {
                let sealedThumbnail = try AESGCMCipher.seal(
                    thumbnailData,
                    using: masterKey,
                    authenticating: Self.thumbnailAAD(for: bookID)
                )
                try writeProtectedAtomically(sealedThumbnail, to: thumbnailURL)
                hasThumbnail = true
            }

            let book = Book(
                id: bookID,
                title: resolvedTitle,
                author: validated.author,
                sha256: validated.sha256,
                fileSizeBytes: validated.fileSizeBytes,
                format: .epub,
                pageCount: validated.chapterCount,
                hasThumbnail: hasThumbnail
            )

            var updatedCatalog = catalog
            updatedCatalog.books.append(book)
            attemptedCatalogSave = true
            try saveCatalogLocked(updatedCatalog)
            return book
        } catch {
            try? Self.removeItemIfExists(at: epubURL, fileManager: fileManager)
            try? Self.removeItemIfExists(at: thumbnailURL, fileManager: fileManager)
            if attemptedCatalogSave {
                if let previousCatalogData {
                    try? Self.writeProtectedAtomically(
                        previousCatalogData,
                        to: catalogFileURL,
                        protection: protection
                    )
                } else {
                    try? Self.removeItemIfExists(at: catalogFileURL, fileManager: fileManager)
                }
            }
            throw error
        }
    }

    func importBook(
        data: Data,
        fileExtension: String? = nil,
        suggestedTitle: String? = nil,
        allowDuplicate: Bool = false
    ) throws -> Book {
        guard !data.isEmpty else {
            throw VaultError.emptyData
        }

        if PDFValidator.hasValidPDFHeader(data) {
            return try importPDF(
                data: data,
                suggestedTitle: suggestedTitle,
                allowDuplicate: allowDuplicate
            )
        }

        if EPUBValidator.hasValidZIPHeader(data) {
            return try importEPUB(
                data: data,
                suggestedTitle: suggestedTitle,
                allowDuplicate: allowDuplicate
            )
        }

        switch fileExtension?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "pdf":
            return try importPDF(
                data: data,
                suggestedTitle: suggestedTitle,
                allowDuplicate: allowDuplicate
            )
        case "epub":
            return try importEPUB(
                data: data,
                suggestedTitle: suggestedTitle,
                allowDuplicate: allowDuplicate
            )
        default:
            throw VaultError.unsupportedFileFormat
        }
    }

    func loadEPUBData(bookID: UUID) throws -> Data {
        lock.lock()
        defer { lock.unlock() }

        let epubURL = epubFileURL(for: bookID)
        guard FileManager.default.fileExists(atPath: epubURL.path) else {
            throw VaultError.fileNotFound
        }

        let sealedData: Data
        do {
            sealedData = try Data(contentsOf: epubURL)
        } catch {
            VaultLogger.error("Failed to read encrypted EPUB blob", code: "epub_read")
            throw VaultError.ioFailure
        }

        return try AESGCMCipher.open(
            sealedData,
            using: masterKey,
            authenticating: Self.epubAAD(for: bookID)
        )
    }

    func saveThumbnail(_ imageData: Data, for bookID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        let sealed = try AESGCMCipher.seal(
            imageData,
            using: masterKey,
            authenticating: Self.thumbnailAAD(for: bookID)
        )
        try writeProtectedAtomically(sealed, to: thumbnailFileURL(for: bookID))
    }

    func loadThumbnail(for bookID: UUID) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }

        let url = thumbnailFileURL(for: bookID)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }

        let sealedData: Data
        do {
            sealedData = try Data(contentsOf: url)
        } catch {
            VaultLogger.error("Failed to read encrypted thumbnail", code: "thumbnail_read")
            throw VaultError.ioFailure
        }

        return try AESGCMCipher.open(
            sealedData,
            using: masterKey,
            authenticating: Self.thumbnailAAD(for: bookID)
        )
    }

    func openPDF(bookID: UUID) throws -> DecryptedPDFSession {
        lock.lock()
        defer { lock.unlock() }

        let fileManager = FileManager.default
        let pdfURL = pdfFileURL(for: bookID)
        guard fileManager.fileExists(atPath: pdfURL.path) else {
            throw VaultError.fileNotFound
        }

        let sealedData: Data
        do {
            sealedData = try Data(contentsOf: pdfURL)
        } catch {
            VaultLogger.error("Failed to read encrypted PDF blob", code: "pdf_read")
            throw VaultError.ioFailure
        }

        let plaintext = try AESGCMCipher.open(
            sealedData,
            using: masterKey,
            authenticating: Self.pdfAAD(for: bookID)
        )

        if plaintext.count <= inMemoryThresholdBytes {
            guard let document = PDFDocument(data: plaintext) else {
                throw VaultError.corruptedPDF
            }
            return DecryptedPDFSession(
                bookID: bookID,
                document: document,
                storageMode: .inMemory,
                inMemoryData: plaintext
            )
        }

        try Self.ensureDirectoryExistsAndProtected(
            tmpDirectoryURL,
            protection: protection,
            fileManager: fileManager
        )

        let tempURL = tmpDirectoryURL.appendingPathComponent("\(UUID().uuidString).pdf", isDirectory: false)
        do {
            try writeProtectedAtomically(plaintext, to: tempURL)
        } catch {
            try? Self.removeItemIfExists(at: tempURL, fileManager: fileManager)
            throw error
        }

        guard let document = PDFDocument(url: tempURL) else {
            try? Self.removeItemIfExists(at: tempURL, fileManager: fileManager)
            throw VaultError.corruptedPDF
        }

        let session = DecryptedPDFSession(
            bookID: bookID,
            document: document,
            storageMode: .ephemeralFile,
            ephemeralFileURL: tempURL
        )
        EphemeralSessionRegistry.shared.register(session, for: rootDirectory)
        return session
    }

    func deleteBook(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        catalog.books.removeAll { $0.id == id }
        catalog.bookmarks.removeAll { $0.bookID == id }
        catalog.readingSessions.removeAll { $0.bookID == id }
        try saveCatalogLocked(catalog)

        let fileManager = FileManager.default
        try Self.removeItemIfExists(at: pdfFileURL(for: id), fileManager: fileManager)
        try Self.removeItemIfExists(at: epubFileURL(for: id), fileManager: fileManager)
        try Self.removeItemIfExists(at: thumbnailFileURL(for: id), fileManager: fileManager)
    }

    /// Removes the book, its local encrypted files, thumbnail, and bookmarks while
    /// preserving all historical `ReadingSession` rows so cumulative reading time and streaks remain accurate.
    func deleteBookPreservingSessions(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        catalog.books.removeAll { $0.id == id }
        catalog.bookmarks.removeAll { $0.bookID == id }
        try saveCatalogLocked(catalog)

        let fileManager = FileManager.default
        try Self.removeItemIfExists(at: pdfFileURL(for: id), fileManager: fileManager)
        try Self.removeItemIfExists(at: epubFileURL(for: id), fileManager: fileManager)
        try Self.removeItemIfExists(at: thumbnailFileURL(for: id), fileManager: fileManager)
    }

    /// Deletes only the local encrypted PDF/EPUB file for `id`, preserving the catalog entry and cover thumbnail.
    func evictBookFile(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        let fileManager = FileManager.default
        try Self.removeItemIfExists(at: pdfFileURL(for: id), fileManager: fileManager)
        try Self.removeItemIfExists(at: epubFileURL(for: id), fileManager: fileManager)
    }

    func hasLocalBookFile(bookID: UUID, format: BookFormat) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let targetURL = format == .pdf ? pdfFileURL(for: bookID) : epubFileURL(for: bookID)
        return FileManager.default.fileExists(atPath: targetURL.path)
    }

    func restoreEvictedBookFile(bookID: UUID, format: BookFormat, data: Data) throws {
        guard !data.isEmpty else {
            throw VaultError.emptyData
        }

        lock.lock()
        defer { lock.unlock() }

        let targetURL: URL
        let aad: Data
        switch format {
        case .pdf:
            targetURL = pdfFileURL(for: bookID)
            aad = Self.pdfAAD(for: bookID)
        case .epub:
            targetURL = epubFileURL(for: bookID)
            aad = Self.epubAAD(for: bookID)
        }

        let sealed = try AESGCMCipher.seal(
            data,
            using: masterKey,
            authenticating: aad
        )
        try writeProtectedAtomically(sealed, to: targetURL)
    }

    func loadRawBookPlaintextData(bookID: UUID, format: BookFormat) throws -> Data {
        lock.lock()
        defer { lock.unlock() }

        let targetURL: URL
        let aad: Data
        switch format {
        case .pdf:
            targetURL = pdfFileURL(for: bookID)
            aad = Self.pdfAAD(for: bookID)
        case .epub:
            targetURL = epubFileURL(for: bookID)
            aad = Self.epubAAD(for: bookID)
        }

        guard FileManager.default.fileExists(atPath: targetURL.path) else {
            throw VaultError.fileNotFound
        }

        let sealedData: Data
        do {
            sealedData = try Data(contentsOf: targetURL)
        } catch {
            VaultLogger.error("Failed to read encrypted book blob for sync", code: "sync_book_read")
            throw VaultError.ioFailure
        }

        return try AESGCMCipher.open(
            sealedData,
            using: masterKey,
            authenticating: aad
        )
    }

    func loadRawThumbnailData(bookID: UUID) throws -> Data? {
        try loadThumbnail(for: bookID)
    }

    func updateBook(_ book: Book) throws {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        guard let index = catalog.books.firstIndex(where: { $0.id == book.id }) else {
            throw VaultError.fileNotFound
        }
        catalog.books[index] = book
        try saveCatalogLocked(catalog)
    }

    func updateBooks(_ books: [Book]) throws {
        guard !books.isEmpty else {
            return
        }

        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        var indexByID: [UUID: Int] = Dictionary(minimumCapacity: catalog.books.count)
        for (index, existingBook) in catalog.books.enumerated() {
            if indexByID[existingBook.id] == nil {
                indexByID[existingBook.id] = index
            }
        }

        var didUpdateAny = false
        for book in books {
            guard let index = indexByID[book.id] else {
                continue
            }
            catalog.books[index] = book
            didUpdateAny = true
        }

        if didUpdateAny {
            try saveCatalogLocked(catalog)
        }
    }

    func createShelf(name: String) throws -> Shelf {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextSortOrder = (catalog.shelves.map(\.sortOrder).max() ?? -1) + 1
        let shelf = Shelf(name: trimmedName, sortOrder: nextSortOrder)
        catalog.shelves.append(shelf)
        try saveCatalogLocked(catalog)
        return shelf
    }

    func renameShelf(id: UUID, name: String) throws -> Shelf {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        guard let index = catalog.shelves.firstIndex(where: { $0.id == id }) else {
            throw VaultError.fileNotFound
        }
        catalog.shelves[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let updated = catalog.shelves[index]
        try saveCatalogLocked(catalog)
        return updated
    }

    func deleteShelf(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        catalog.shelves.removeAll { $0.id == id }
        for index in catalog.books.indices {
            catalog.books[index].shelfIDs.removeAll { $0 == id }
        }
        try saveCatalogLocked(catalog)
    }

    func setShelves(_ shelfIDs: [UUID], forBook bookID: UUID) throws -> Book {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        guard let bookIndex = catalog.books.firstIndex(where: { $0.id == bookID }) else {
            throw VaultError.fileNotFound
        }

        let validShelfIDs = Set(catalog.shelves.map(\.id))
        var seen = Set<UUID>()
        let filteredShelfIDs = shelfIDs.filter { id in
            validShelfIDs.contains(id) && seen.insert(id).inserted
        }
        catalog.books[bookIndex].shelfIDs = filteredShelfIDs
        let updated = catalog.books[bookIndex]
        try saveCatalogLocked(catalog)
        return updated
    }

    @discardableResult
    func addWebSource(_ source: WebSource) throws -> WebSource {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        if let existingIndex = catalog.webSources.firstIndex(where: { $0.id == source.id }) {
            catalog.webSources[existingIndex] = source
        } else {
            catalog.webSources.append(source)
        }
        try saveCatalogLocked(catalog)
        return source
    }

    @discardableResult
    func updateWebSource(_ source: WebSource) throws -> WebSource {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        guard let index = catalog.webSources.firstIndex(where: { $0.id == source.id }) else {
            throw VaultError.fileNotFound
        }
        catalog.webSources[index] = source
        try saveCatalogLocked(catalog)
        return source
    }

    func deleteWebSource(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        catalog.webSources.removeAll { $0.id == id }
        try saveCatalogLocked(catalog)
    }

    @discardableResult
    func addBookmark(_ bookmark: Bookmark) throws -> Bookmark {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        guard catalog.books.contains(where: { $0.id == bookmark.bookID }) else {
            throw VaultError.fileNotFound
        }
        if let existingIndex = catalog.bookmarks.firstIndex(where: { $0.id == bookmark.id }) {
            catalog.bookmarks[existingIndex] = bookmark
        } else {
            catalog.bookmarks.append(bookmark)
        }
        try saveCatalogLocked(catalog)
        return bookmark
    }

    func deleteBookmark(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        catalog.bookmarks.removeAll { $0.id == id }
        try saveCatalogLocked(catalog)
    }

    @discardableResult
    func addReadingSession(_ session: ReadingSession) throws -> ReadingSession {
        lock.lock()
        defer { lock.unlock() }

        guard session.activeDurationSeconds.isFinite,
              session.activeDurationSeconds > 0 else {
            throw VaultError.catalogEncodingFailure
        }

        var catalog = try loadCatalogLocked()
        guard catalog.books.contains(where: { $0.id == session.bookID }) else {
            throw VaultError.fileNotFound
        }
        if let existingIndex = catalog.readingSessions.firstIndex(where: { $0.id == session.id }) {
            catalog.readingSessions[existingIndex] = session
        } else {
            catalog.readingSessions.append(session)
        }
        try saveCatalogLocked(catalog)
        return session
    }

    func setInternetArchiveEnabled(_ enabled: Bool) throws {
        lock.lock()
        defer { lock.unlock() }

        var catalog = try loadCatalogLocked()
        catalog.readerPreferences.isInternetArchiveEnabled = enabled
        try saveCatalogLocked(catalog)
    }

    func purgeEphemeralFiles() {
        lock.lock()
        defer { lock.unlock() }
        Self.purgeEphemeralFiles(in: rootDirectory)
    }

    func resetVault() throws {
        lock.lock()
        defer { lock.unlock() }
        masterKey = try Self.performResetVault(
            at: rootDirectory,
            keyStore: keyStore,
            protection: protection,
            fileManager: .default
        )
    }

    // MARK: - Private Helpers

    private func pdfFileURL(for bookID: UUID) -> URL {
        pdfsDirectoryURL.appendingPathComponent("\(bookID.uuidString).enc", isDirectory: false)
    }

    private func epubFileURL(for bookID: UUID) -> URL {
        epubsDirectoryURL.appendingPathComponent("\(bookID.uuidString).enc", isDirectory: false)
    }

    private func thumbnailFileURL(for bookID: UUID) -> URL {
        thumbnailsDirectoryURL.appendingPathComponent("\(bookID.uuidString).enc", isDirectory: false)
    }

    private static func pdfAAD(for bookID: UUID) -> Data {
        Data("liseuse:v1:pdf:\(bookID.uuidString)".utf8)
    }

    private static func epubAAD(for bookID: UUID) -> Data {
        Data("liseuse:v1:epub:\(bookID.uuidString)".utf8)
    }

    private static func thumbnailAAD(for bookID: UUID) -> Data {
        Data("liseuse:v1:thumbnail:\(bookID.uuidString)".utf8)
    }

    private static func resolveTitle(pdfTitle: String?, suggestedTitle: String?) -> String {
        if let pdfTitle {
            let trimmed = pdfTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        if let suggestedTitle {
            let trimmed = suggestedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return untitledFallbackTitle
    }

    private func loadCatalogLocked() throws -> LibraryCatalog {
        guard FileManager.default.fileExists(atPath: catalogFileURL.path) else {
            return .empty
        }

        let sealedData: Data
        do {
            sealedData = try Data(contentsOf: catalogFileURL)
        } catch {
            VaultLogger.error("Failed to read encrypted catalog", code: "catalog_read")
            throw VaultError.ioFailure
        }

        let plaintext = try AESGCMCipher.open(
            sealedData,
            using: masterKey,
            authenticating: Self.catalogAAD
        )

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(LibraryCatalog.self, from: plaintext)
        } catch {
            VaultLogger.error("Failed to decode library catalog", code: "catalog_decode")
            throw VaultError.catalogDecodingFailure
        }
    }

    private func saveCatalogLocked(_ catalog: LibraryCatalog) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        let plaintext: Data
        do {
            plaintext = try encoder.encode(catalog)
        } catch {
            VaultLogger.error("Failed to encode library catalog", code: "catalog_encode")
            throw VaultError.catalogEncodingFailure
        }

        let sealedData = try AESGCMCipher.seal(
            plaintext,
            using: masterKey,
            authenticating: Self.catalogAAD
        )
        try writeProtectedAtomically(sealedData, to: catalogFileURL)
    }

    private func writeProtectedAtomically(_ data: Data, to url: URL) throws {
        try Self.writeProtectedAtomically(data, to: url, protection: protection)
    }

    private static func writeProtectedAtomically(
        _ data: Data,
        to url: URL,
        protection: FileProtectionApplying
    ) throws {
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch let error as VaultError {
            throw error
        } catch {
            VaultLogger.error("Atomic protected file write failed", code: "vault_write")
            throw VaultError.ioFailure
        }
        try protection.protectFile(url)
    }

    private static func ensureDirectoriesExistAndProtected(
        rootDirectory: URL,
        protection: FileProtectionApplying,
        fileManager: FileManager
    ) throws {
        let directories = [
            rootDirectory,
            rootDirectory.appendingPathComponent("pdfs", isDirectory: true),
            rootDirectory.appendingPathComponent("epubs", isDirectory: true),
            rootDirectory.appendingPathComponent("thumbnails", isDirectory: true),
            rootDirectory.appendingPathComponent("tmp", isDirectory: true)
        ]

        for directory in directories {
            try ensureDirectoryExistsAndProtected(
                directory,
                protection: protection,
                fileManager: fileManager
            )
        }
    }

    private static func ensureDirectoryExistsAndProtected(
        _ directory: URL,
        protection: FileProtectionApplying,
        fileManager: FileManager
    ) throws {
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: nil
            )
        } catch let error as VaultError {
            throw error
        } catch {
            VaultLogger.error("Failed to create vault directory", code: "vault_mkdir")
            throw VaultError.ioFailure
        }
        try protection.protectDirectory(directory)
    }

    private static func readMetadata(at url: URL) throws -> VaultMetadata {
        let rawData: Data
        do {
            rawData = try Data(contentsOf: url)
        } catch {
            VaultLogger.error("Failed to read vault metadata file", code: "vault_meta_read")
            throw VaultError.ioFailure
        }

        let metadata: VaultMetadata
        do {
            metadata = try JSONDecoder().decode(VaultMetadata.self, from: rawData)
        } catch {
            VaultLogger.warning("Failed to decode vault metadata sentinel")
            throw VaultError.corruptedEncryptedData
        }

        guard metadata.schemaVersion == metadataSchemaVersion,
              !metadata.salt.isEmpty,
              !metadata.keyFingerprint.isEmpty else {
            VaultLogger.warning("Vault metadata sentinel has invalid schema or empty fields")
            throw VaultError.corruptedEncryptedData
        }

        return metadata
    }

    private static func writeFreshMetadata(
        for key: SymmetricKey,
        to url: URL,
        protection: FileProtectionApplying
    ) throws {
        let salt = try AESGCMCipher.generateRandomSalt()
        let fingerprint = AESGCMCipher.keyFingerprint(for: key, salt: salt)
        guard !fingerprint.isEmpty else {
            throw VaultError.keyMismatch
        }

        let metadata = VaultMetadata(
            schemaVersion: metadataSchemaVersion,
            salt: salt,
            keyFingerprint: fingerprint
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded: Data
        do {
            encoded = try encoder.encode(metadata)
        } catch {
            VaultLogger.error("Failed to encode vault metadata sentinel", code: "vault_meta_encode")
            throw VaultError.ioFailure
        }

        try writeProtectedAtomically(encoded, to: url, protection: protection)
    }

    private static func hasExistingEncryptedData(
        catalogFileURL: URL,
        pdfsDirectoryURL: URL,
        epubsDirectoryURL: URL,
        thumbnailsDirectoryURL: URL,
        fileManager: FileManager
    ) throws -> Bool {
        if fileManager.fileExists(atPath: catalogFileURL.path) {
            return true
        }

        for directory in [pdfsDirectoryURL, epubsDirectoryURL, thumbnailsDirectoryURL] {
            let contents: [URL]
            do {
                contents = try fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: nil,
                    options: []
                )
            } catch {
                VaultLogger.error("Failed to inspect existing vault directory", code: "vault_inspect")
                throw VaultError.ioFailure
            }
            if !contents.isEmpty {
                return true
            }
        }

        return false
    }

    private static func purgeOrphanedEphemeralFiles(
        in rootDirectory: URL,
        fileManager: FileManager
    ) {
        let protectedPaths = EphemeralSessionRegistry.shared.activeEphemeralFilePaths(for: rootDirectory)
        purgeFilesInTmpDirectory(
            in: rootDirectory,
            fileManager: fileManager,
            excludingNormalizedPaths: protectedPaths
        )
    }

    private static func purgeFilesInTmpDirectory(
        in rootDirectory: URL,
        fileManager: FileManager,
        excludingNormalizedPaths: Set<String>
    ) {
        let tmpDirectory = rootDirectory.appendingPathComponent("tmp", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: tmpDirectory.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return
        }

        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(
                at: tmpDirectory,
                includingPropertiesForKeys: nil,
                options: []
            )
        } catch {
            VaultLogger.warning("Failed to list ephemeral temporary directory during purge")
            return
        }

        for entryURL in entries {
            let normalizedEntryPath = EphemeralSessionRegistry.normalizedPath(for: entryURL)
            if excludingNormalizedPaths.contains(normalizedEntryPath) {
                continue
            }
            do {
                try fileManager.removeItem(at: entryURL)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                continue
            } catch {
                VaultLogger.warning("Failed to remove an ephemeral file during purge")
            }
        }
    }

    @discardableResult
    private static func performResetVault(
        at rootDirectory: URL,
        keyStore: VaultKeyProviding,
        protection: FileProtectionApplying,
        fileManager: FileManager
    ) throws -> SymmetricKey {
        let liveSessions = EphemeralSessionRegistry.shared.drainSessions(for: rootDirectory)
        for session in liveSessions {
            session.close()
        }

        try ensureDirectoriesExistAndProtected(
            rootDirectory: rootDirectory,
            protection: protection,
            fileManager: fileManager
        )

        let pdfsDirectory = rootDirectory.appendingPathComponent("pdfs", isDirectory: true)
        let epubsDirectory = rootDirectory.appendingPathComponent("epubs", isDirectory: true)
        let thumbnailsDirectory = rootDirectory.appendingPathComponent("thumbnails", isDirectory: true)
        let tmpDirectory = rootDirectory.appendingPathComponent("tmp", isDirectory: true)
        let catalogURL = rootDirectory.appendingPathComponent("catalog.enc", isDirectory: false)
        let metadataURL = rootDirectory.appendingPathComponent("vault-meta.json", isDirectory: false)

        try removeItemIfExists(at: catalogURL, fileManager: fileManager)
        try removeItemIfExists(at: metadataURL, fileManager: fileManager)
        try removeAllContents(of: pdfsDirectory, fileManager: fileManager)
        try removeAllContents(of: epubsDirectory, fileManager: fileManager)
        try removeAllContents(of: thumbnailsDirectory, fileManager: fileManager)
        try removeAllContents(of: tmpDirectory, fileManager: fileManager)

        try keyStore.deleteKey()
        let newKey = KeychainMasterKeyStore.generateMasterKey()
        try keyStore.saveKey(newKey)

        try writeFreshMetadata(
            for: newKey,
            to: metadataURL,
            protection: protection
        )

        VaultLogger.info("Encrypted vault was reset with a fresh master key")
        return newKey
    }

    private static func removeItemIfExists(at url: URL, fileManager: FileManager) throws {
        guard fileManager.fileExists(atPath: url.path) else {
            return
        }
        do {
            try fileManager.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        } catch {
            VaultLogger.error("Failed to remove vault file", code: "vault_remove")
            throw VaultError.ioFailure
        }
    }

    private static func removeAllContents(of directory: URL, fileManager: FileManager) throws {
        guard fileManager.fileExists(atPath: directory.path) else {
            return
        }
        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            )
        } catch {
            VaultLogger.error("Failed to list vault subdirectory during reset", code: "vault_list_reset")
            throw VaultError.ioFailure
        }

        for entryURL in entries {
            try removeItemIfExists(at: entryURL, fileManager: fileManager)
        }
    }
}
