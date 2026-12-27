import Foundation
import Observation
import UniformTypeIdentifiers

struct PendingDuplicateImport: Identifiable, Equatable, Sendable {
    let id: UUID
    let existingBook: Book
    let rawData: Data
    let fileExtension: String?
    let suggestedTitle: String?
    let sha256: String

    init(
        id: UUID = UUID(),
        existingBook: Book,
        rawData: Data,
        fileExtension: String?,
        suggestedTitle: String?,
        sha256: String
    ) {
        self.id = id
        self.existingBook = existingBook
        self.rawData = rawData
        self.fileExtension = fileExtension
        self.suggestedTitle = suggestedTitle
        self.sha256 = sha256
    }

    static func == (lhs: PendingDuplicateImport, rhs: PendingDuplicateImport) -> Bool {
        lhs.id == rhs.id && lhs.existingBook == rhs.existingBook && lhs.sha256 == rhs.sha256
    }
}

enum BatchShelfSelectionState: Equatable, Hashable, Sendable {
    case none
    case partial
    case all
}

@MainActor
@Observable
final class LibraryStore {
    static let sortOptionKey = "liseuse.library.sortOption"

    private(set) var books: [Book] = []
    private(set) var shelves: [Shelf] = []
    private(set) var bookmarks: [Bookmark] = []
    private(set) var readingSessions: [ReadingSession] = []
    private(set) var readerPreferences: ReaderPreferences = .default
    var selectedFilter: LibraryStatusFilter = .all
    var selectedShelfID: UUID? = nil
    var searchQuery: String = ""
    var displayMode: LibraryDisplayMode = .grid
    var sortOption: LibrarySortOption {
        didSet {
            userDefaults.set(sortOption.rawValue, forKey: Self.sortOptionKey)
        }
    }
    var selectedBookToOpen: Book? = nil
    var pendingDuplicate: PendingDuplicateImport? = nil
    var errorMessage: String? = nil
    private(set) var isKeyMismatch: Bool = false

    @ObservationIgnored private var vault: EncryptedVault?
    @ObservationIgnored private let userDefaults: UserDefaults
    private let vaultFactory: () throws -> EncryptedVault
    private let vaultResetter: () throws -> Void
    private let inboxDirectoryProvider: () -> URL?
    private let temporaryDirectoryProvider: () -> URL
    @ObservationIgnored private var thumbnailCache: [UUID: Data] = [:]
    @ObservationIgnored private var missingThumbnailIDs: Set<UUID> = []

    static var supportedImportTypes: [UTType] {
        [.epub, .pdf]
    }

    static func defaultInboxDirectory() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    convenience init(userDefaults: UserDefaults = .standard) {
        self.init(
            vaultFactory: { try EncryptedVault() },
            vaultResetter: { try EncryptedVault.resetVault() },
            inboxDirectoryProvider: LibraryStore.defaultInboxDirectory,
            temporaryDirectoryProvider: { FileManager.default.temporaryDirectory },
            userDefaults: userDefaults
        )
    }

    init(
        vaultFactory: @escaping () throws -> EncryptedVault,
        vaultResetter: @escaping () throws -> Void,
        inboxDirectoryProvider: @escaping () -> URL? = LibraryStore.defaultInboxDirectory,
        temporaryDirectoryProvider: @escaping () -> URL = { FileManager.default.temporaryDirectory },
        userDefaults: UserDefaults = .standard
    ) {
        self.vaultFactory = vaultFactory
        self.vaultResetter = vaultResetter
        self.inboxDirectoryProvider = inboxDirectoryProvider
        self.temporaryDirectoryProvider = temporaryDirectoryProvider
        self.userDefaults = userDefaults
        if let rawValue = userDefaults.string(forKey: Self.sortOptionKey),
           let storedSortOption = LibrarySortOption(rawValue: rawValue) {
            self.sortOption = storedSortOption
        } else {
            self.sortOption = .recentlyRead
        }
        initializeVault()
    }

    // MARK: - Computed Properties

    var continueReadingBook: Book? {
        if let activeReading = books
            .filter({ $0.status == .reading })
            .sorted(by: { lhs, rhs in
                let lhsDate = lhs.lastOpenedAt ?? lhs.addedAt
                let rhsDate = rhs.lastOpenedAt ?? rhs.addedAt
                if lhsDate != rhsDate {
                    return lhsDate > rhsDate
                }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            })
            .first {
            return activeReading
        }

        return books
            .filter { $0.lastOpenedAt != nil && $0.status != .paused && $0.status != .finished }
            .sorted { lhs, rhs in
                let lhsDate = lhs.lastOpenedAt ?? .distantPast
                let rhsDate = rhs.lastOpenedAt ?? .distantPast
                if lhsDate != rhsDate {
                    return lhsDate > rhsDate
                }
                if lhs.addedAt != rhs.addedAt {
                    return lhs.addedAt > rhs.addedAt
                }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
            .first
    }

    var hasActiveSearchOrFilter: Bool {
        selectedFilter != .all
            || selectedShelfID != nil
            || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func resetFilters() {
        selectedFilter = .all
        selectedShelfID = nil
        searchQuery = ""
    }

    var filteredBooks: [Book] {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        let matching = books.filter { book in
            guard selectedFilter.matches(book) else {
                return false
            }
            if let selectedShelfID, !book.shelfIDs.contains(selectedShelfID) {
                return false
            }
            if !trimmedQuery.isEmpty,
               !Self.matchesSearchQuery(trimmedQuery, in: book) {
                return false
            }
            return true
        }

        return sortOption.sort(matching)
    }

    // MARK: - Catalog & Import Operations

    func reload() {
        guard let vault else {
            return
        }

        do {
            let catalog = try vault.loadCatalog()
            missingThumbnailIDs.removeAll()
            books = catalog.books
            shelves = catalog.shelves.sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder {
                    return lhs.sortOrder < rhs.sortOrder
                }
                return lhs.createdAt < rhs.createdAt
            }
            bookmarks = catalog.bookmarks
            readingSessions = catalog.readingSessions
            readerPreferences = catalog.readerPreferences
            if let selectedShelfID,
               !shelves.contains(where: { $0.id == selectedShelfID }) {
                self.selectedShelfID = nil
            }
        } catch VaultError.keyMismatch {
            isKeyMismatch = true
            errorMessage = VaultError.keyMismatch.localizedDescription
            VaultLogger.warning("Key mismatch encountered while reloading library catalog")
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to reload library catalog", code: "catalog_reload")
        }
    }

    func importFile(at url: URL) {
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
            cleanupInboxCopyIfNeeded(at: url)
        }

        let rawSuggestedTitle = url.deletingPathExtension().lastPathComponent
        let suggestedTitle = rawSuggestedTitle.isEmpty ? nil : rawSuggestedTitle
        let rawExtension = url.pathExtension
        let fileExtension = rawExtension.isEmpty ? nil : rawExtension

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            errorMessage = VaultError.ioFailure.localizedDescription
            VaultLogger.error("Failed to read file for library import", code: "import_read")
            return
        }

        _ = importData(
            data,
            fileExtension: fileExtension,
            suggestedTitle: suggestedTitle
        )
    }

    @discardableResult
    func importData(
        _ data: Data,
        fileExtension: String? = nil,
        suggestedTitle: String? = nil,
        allowDuplicate: Bool = false
    ) -> Book? {
        guard let vault else {
            if isKeyMismatch {
                errorMessage = VaultError.keyMismatch.localizedDescription
            } else {
                errorMessage = VaultError.ioFailure.localizedDescription
            }
            return nil
        }

        do {
            let importedBook = try vault.importBook(
                data: data,
                fileExtension: fileExtension,
                suggestedTitle: suggestedTitle,
                allowDuplicate: allowDuplicate
            )
            errorMessage = nil
            missingThumbnailIDs.remove(importedBook.id)
            reload()
            if importedBook.hasThumbnail,
               let thumbnail = try? vault.loadThumbnail(for: importedBook.id) {
                thumbnailCache[importedBook.id] = thumbnail
            }
            VaultLogger.info("Imported book into encrypted vault")
            return importedBook
        } catch let VaultError.duplicateBook(existingID, sha256) {
            reload()
            if let existingBook = books.first(where: { $0.id == existingID }) {
                errorMessage = nil
                pendingDuplicate = PendingDuplicateImport(
                    existingBook: existingBook,
                    rawData: data,
                    fileExtension: fileExtension,
                    suggestedTitle: suggestedTitle,
                    sha256: sha256
                )
            } else {
                errorMessage = VaultError.duplicateBook(existingID: existingID, sha256: sha256).localizedDescription
            }
            VaultLogger.info("Detected duplicate book during import")
            return nil
        } catch let vaultError as VaultError {
            errorMessage = vaultError.localizedDescription
            VaultLogger.error("Rejected book import", code: "import_vault_error")
            return nil
        } catch {
            errorMessage = VaultError.ioFailure.localizedDescription
            VaultLogger.error("Unexpected failure during book import", code: "import_unknown")
            return nil
        }
    }

    func openExistingDuplicate() {
        guard let duplicate = pendingDuplicate else {
            return
        }
        pendingDuplicate = nil
        openBook(duplicate.existingBook)
    }

    @discardableResult
    func confirmImportDuplicateCopy() -> Book? {
        guard let duplicate = pendingDuplicate else {
            return nil
        }
        pendingDuplicate = nil
        return importData(
            duplicate.rawData,
            fileExtension: duplicate.fileExtension,
            suggestedTitle: duplicate.suggestedTitle,
            allowDuplicate: true
        )
    }

    func cancelPendingDuplicate() {
        pendingDuplicate = nil
    }

    // MARK: - Book Mutations

    func openBook(_ book: Book) {
        markBookOpened(id: book.id)
        selectedBookToOpen = books.first(where: { $0.id == book.id }) ?? book
    }

    func markBookOpened(id: UUID) {
        mutateBook(id: id) { book in
            book.lastOpenedAt = Date()
        }
    }

    func renameBook(id: UUID, title: String, author: String?) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            return
        }
        let trimmedAuthor = author?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedAuthor = (trimmedAuthor?.isEmpty == false) ? trimmedAuthor : nil

        mutateBook(id: id) { book in
            book.title = trimmedTitle
            book.author = normalizedAuthor
        }
    }

    func toggleFavorite(id: UUID) {
        mutateBook(id: id) { book in
            book.isFavorite.toggle()
        }
    }

    func setStatus(_ status: ReadingStatus, for bookID: UUID) {
        mutateBook(id: bookID) { book in
            book.status = status
        }
    }

    func updateProgress(
        for bookID: UUID,
        pageIndex: Int? = nil,
        chapterIndex: Int? = nil,
        chapterProgress: Double? = nil
    ) {
        mutateBook(id: bookID) { book in
            if let pageIndex {
                book.currentPageIndex = max(0, pageIndex)
            }
            if let chapterIndex {
                book.currentChapterIndex = max(0, chapterIndex)
            }
            if let chapterProgress, chapterProgress.isFinite {
                book.chapterProgressFraction = min(max(chapterProgress, 0.0), 1.0)
            }
            book = LibraryStatusTransition.applyingAutomaticStatus(to: book)
        }
    }

    func syncReadingThemes(for mode: AppAppearanceMode) {
        guard let vault else {
            errorMessage = isKeyMismatch
                ? VaultError.keyMismatch.localizedDescription
                : VaultError.ioFailure.localizedDescription
            return
        }
        do {
            var catalog = try vault.loadCatalog()
            catalog.readerPreferences.theme = AppThemeSyncPolicy.syncedDefaultReaderTheme(
                for: mode,
                current: catalog.readerPreferences.theme
            )
            for index in catalog.books.indices {
                catalog.books[index].preferredTheme = AppThemeSyncPolicy.syncedReadingTheme(
                    for: mode,
                    current: catalog.books[index].preferredTheme
                )
            }
            try vault.saveCatalog(catalog)
            errorMessage = nil
            reload()
        } catch VaultError.keyMismatch {
            isKeyMismatch = true
            errorMessage = VaultError.keyMismatch.localizedDescription
            VaultLogger.warning("Key mismatch encountered while syncing reading themes")
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to sync reading themes", code: "sync_reading_themes")
        }
    }

    // MARK: - PDF Reader Session & Persistence

    func openPDFSession(for bookID: UUID) throws -> DecryptedPDFSession {
        guard let vault else {
            throw isKeyMismatch ? VaultError.keyMismatch : VaultError.ioFailure
        }
        return try vault.openPDF(bookID: bookID)
    }

    func savePDFReadingState(
        bookID: UUID,
        currentPageIndex: Int,
        preferredTheme: ReadingTheme,
        autoCropMargins: Bool,
        openedAt: Date = Date(),
        didAdvancePosition: Bool = false
    ) {
        mutateBook(id: bookID) { book in
            let clampedPage = min(max(currentPageIndex, 0), max(0, book.pageCount - 1))
            book.currentPageIndex = clampedPage
            book.preferredTheme = preferredTheme
            book.autoCropMargins = autoCropMargins
            book.lastOpenedAt = openedAt
            if didAdvancePosition {
                book.status = PDFReadingMetrics.automaticStatus(
                    currentPageIndex: clampedPage,
                    pageCount: book.pageCount,
                    hasBeenOpened: true
                )
            }
        }
    }

    // MARK: - EPUB Reader Session & Persistence

    func openEPUBSession(for bookID: UUID) throws -> DecryptedEPUBSession {
        guard let vault else {
            throw isKeyMismatch ? VaultError.keyMismatch : VaultError.ioFailure
        }
        let data = try vault.loadEPUBData(bookID: bookID)
        return try DecryptedEPUBSession(bookID: bookID, data: data)
    }

    func saveEPUBReadingState(
        bookID: UUID,
        currentChapterIndex: Int,
        chapterProgressFraction: Double,
        preferredTheme: ReadingTheme,
        openedAt: Date = Date(),
        didAdvancePosition: Bool = false
    ) {
        mutateBook(id: bookID) { book in
            let clampedChapter = min(max(currentChapterIndex, 0), max(0, book.pageCount - 1))
            let clampedFraction = chapterProgressFraction.isFinite
                ? min(max(chapterProgressFraction, 0.0), 1.0)
                : 0.0
            book.currentChapterIndex = clampedChapter
            book.chapterProgressFraction = clampedFraction
            book.preferredTheme = preferredTheme
            book.lastOpenedAt = openedAt
            if didAdvancePosition {
                book.status = EPUBReadingMetrics.automaticStatus(
                    chapterIndex: clampedChapter,
                    chapterCount: book.pageCount,
                    chapterProgressFraction: clampedFraction,
                    hasBeenOpened: true
                )
            }
        }
    }

    func updateReaderPreferences(_ transform: (inout ReaderPreferences) -> Void) {
        guard let vault else {
            errorMessage = isKeyMismatch
                ? VaultError.keyMismatch.localizedDescription
                : VaultError.ioFailure.localizedDescription
            return
        }
        do {
            var catalog = try vault.loadCatalog()
            transform(&catalog.readerPreferences)
            try vault.saveCatalog(catalog)
            readerPreferences = catalog.readerPreferences
            errorMessage = nil
        } catch VaultError.keyMismatch {
            isKeyMismatch = true
            errorMessage = VaultError.keyMismatch.localizedDescription
            VaultLogger.warning("Key mismatch encountered while saving reader preferences")
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to persist reader preferences", code: "update_reader_preferences")
        }
    }

    func deleteBook(id: UUID) {
        guard let vault else {
            return
        }
        do {
            try vault.deleteBook(id: id)
            thumbnailCache.removeValue(forKey: id)
            BookCoverImageCache.shared.removeImages(for: id)
            missingThumbnailIDs.remove(id)
            if selectedBookToOpen?.id == id {
                selectedBookToOpen = nil
            }
            if pendingDuplicate?.existingBook.id == id {
                pendingDuplicate = nil
            }
            errorMessage = nil
            reload()
            VaultLogger.info("Deleted book from encrypted vault")
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to delete book", code: "delete_book")
        }
    }

    func deleteBooks(ids: Set<UUID>) {
        guard !ids.isEmpty, let vault else {
            return
        }

        let existingIDs = Set(books.map(\.id))
        let matchingIDs = books.map(\.id).filter { ids.contains($0) && existingIDs.contains($0) }
        guard !matchingIDs.isEmpty else {
            return
        }

        var lastError: Error?
        for id in matchingIDs {
            do {
                try vault.deleteBook(id: id)
                thumbnailCache.removeValue(forKey: id)
                BookCoverImageCache.shared.removeImages(for: id)
                missingThumbnailIDs.remove(id)
                if selectedBookToOpen?.id == id {
                    selectedBookToOpen = nil
                }
                if pendingDuplicate?.existingBook.id == id {
                    pendingDuplicate = nil
                }
            } catch {
                lastError = error
                VaultLogger.error("Failed to delete book in batch", code: "delete_books")
            }
        }

        if let lastError {
            errorMessage = Self.localizedMessage(for: lastError)
        } else {
            errorMessage = nil
            VaultLogger.info("Deleted books batch from encrypted vault")
        }
        reload()
    }

    // MARK: - Bookmarks & Reading Sessions

    func bookmarks(for bookID: UUID) -> [Bookmark] {
        bookmarks
            .filter { $0.bookID == bookID }
            .sorted { lhs, rhs in
                if lhs.pageIndex != rhs.pageIndex {
                    return lhs.pageIndex < rhs.pageIndex
                }
                let lhsFraction = lhs.chapterProgressFraction ?? 0.0
                let rhsFraction = rhs.chapterProgressFraction ?? 0.0
                if lhsFraction != rhsFraction {
                    return lhsFraction < rhsFraction
                }
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt > rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    func bookmarkForPDF(bookID: UUID, pageIndex: Int) -> Bookmark? {
        let safePageIndex = max(0, pageIndex)
        return bookmarks(for: bookID).first { $0.pageIndex == safePageIndex }
    }

    func bookmarkForEPUB(
        bookID: UUID,
        chapterIndex: Int,
        chapterProgressFraction: Double,
        tolerance: Double = 0.06
    ) -> Bookmark? {
        let safeChapterIndex = max(0, chapterIndex)
        let clampedFraction = chapterProgressFraction.isFinite
            ? min(max(chapterProgressFraction, 0.0), 1.0)
            : 0.0
        let safeTolerance = tolerance.isFinite ? max(0.0, tolerance) : 0.0

        return bookmarks
            .filter { bookmark in
                guard bookmark.bookID == bookID,
                      bookmark.pageIndex == safeChapterIndex else {
                    return false
                }
                let fraction = bookmark.chapterProgressFraction ?? 0.0
                return abs(fraction - clampedFraction) <= safeTolerance
            }
            .min { lhs, rhs in
                let lhsDistance = abs((lhs.chapterProgressFraction ?? 0.0) - clampedFraction)
                let rhsDistance = abs((rhs.chapterProgressFraction ?? 0.0) - clampedFraction)
                if lhsDistance != rhsDistance {
                    return lhsDistance < rhsDistance
                }
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt > rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    @discardableResult
    func togglePDFBookmark(
        bookID: UUID,
        pageIndex: Int,
        excerpt: String? = nil,
        createdAt: Date = Date()
    ) -> Bookmark? {
        guard let vault else {
            return nil
        }

        let safePageIndex = max(0, pageIndex)
        if let existing = bookmarkForPDF(bookID: bookID, pageIndex: safePageIndex) {
            do {
                try vault.deleteBookmark(id: existing.id)
                errorMessage = nil
                reload()
            } catch {
                errorMessage = Self.localizedMessage(for: error)
                VaultLogger.error("Failed to remove PDF bookmark", code: "remove_pdf_bookmark")
            }
            return nil
        }

        let bookmark = Bookmark(
            bookID: bookID,
            pageIndex: safePageIndex,
            excerpt: Self.normalizedBookmarkExcerpt(excerpt),
            createdAt: createdAt
        )

        do {
            let saved = try vault.addBookmark(bookmark)
            errorMessage = nil
            reload()
            return saved
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to save PDF bookmark", code: "add_pdf_bookmark")
            return nil
        }
    }

    @discardableResult
    func toggleEPUBBookmark(
        bookID: UUID,
        chapterIndex: Int,
        chapterProgressFraction: Double,
        chapterTitle: String? = nil,
        excerpt: String? = nil,
        createdAt: Date = Date()
    ) -> Bookmark? {
        guard let vault else {
            return nil
        }

        let safeChapterIndex = max(0, chapterIndex)
        let clampedFraction = chapterProgressFraction.isFinite
            ? min(max(chapterProgressFraction, 0.0), 1.0)
            : 0.0

        if let existing = bookmarkForEPUB(
            bookID: bookID,
            chapterIndex: safeChapterIndex,
            chapterProgressFraction: clampedFraction,
            tolerance: 0.06
        ) {
            do {
                try vault.deleteBookmark(id: existing.id)
                errorMessage = nil
                reload()
            } catch {
                errorMessage = Self.localizedMessage(for: error)
                VaultLogger.error("Failed to remove EPUB bookmark", code: "remove_epub_bookmark")
            }
            return nil
        }

        let trimmedChapterTitle = chapterTitle?
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let normalizedChapterTitle = (trimmedChapterTitle?.isEmpty == false) ? trimmedChapterTitle : nil

        let bookmark = Bookmark(
            bookID: bookID,
            pageIndex: safeChapterIndex,
            excerpt: Self.normalizedBookmarkExcerpt(excerpt),
            createdAt: createdAt,
            chapterProgressFraction: clampedFraction,
            chapterTitle: normalizedChapterTitle
        )

        do {
            let saved = try vault.addBookmark(bookmark)
            errorMessage = nil
            reload()
            return saved
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to save EPUB bookmark", code: "add_epub_bookmark")
            return nil
        }
    }

    func deleteBookmark(id: UUID) {
        guard let vault else {
            return
        }
        do {
            try vault.deleteBookmark(id: id)
            errorMessage = nil
            reload()
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to delete bookmark", code: "delete_bookmark")
        }
    }

    @discardableResult
    func recordReadingSession(
        bookID: UUID,
        startedAt: Date,
        endedAt: Date,
        activeDurationSeconds: TimeInterval
    ) -> ReadingSession? {
        guard let vault,
              activeDurationSeconds.isFinite,
              activeDurationSeconds >= 1.0 else {
            return nil
        }

        let clampedEndedAt = max(startedAt, endedAt)
        let session = ReadingSession(
            bookID: bookID,
            startedAt: startedAt,
            endedAt: clampedEndedAt,
            activeDurationSeconds: activeDurationSeconds
        )

        do {
            let saved = try vault.addReadingSession(session)
            errorMessage = nil
            reload()
            return saved
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to persist reading session", code: "record_reading_session")
            return nil
        }
    }

    // MARK: - Shelf Operations

    @discardableResult
    func createShelf(name: String) -> Shelf? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let vault else {
            return nil
        }
        do {
            let shelf = try vault.createShelf(name: trimmedName)
            errorMessage = nil
            reload()
            return shelf
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to create shelf", code: "create_shelf")
            return nil
        }
    }

    func renameShelf(id: UUID, name: String) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let vault else {
            return
        }
        do {
            _ = try vault.renameShelf(id: id, name: trimmedName)
            errorMessage = nil
            reload()
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to rename shelf", code: "rename_shelf")
        }
    }

    func deleteShelf(id: UUID) {
        guard let vault else {
            return
        }
        do {
            try vault.deleteShelf(id: id)
            if selectedShelfID == id {
                selectedShelfID = nil
            }
            errorMessage = nil
            reload()
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to delete shelf", code: "delete_shelf")
        }
    }

    func toggleShelf(_ shelfID: UUID, forBook bookID: UUID) {
        guard let vault,
              let book = books.first(where: { $0.id == bookID }) else {
            return
        }
        var updatedShelfIDs = book.shelfIDs
        if let existingIndex = updatedShelfIDs.firstIndex(of: shelfID) {
            updatedShelfIDs.remove(at: existingIndex)
        } else {
            updatedShelfIDs.append(shelfID)
        }
        do {
            _ = try vault.setShelves(updatedShelfIDs, forBook: bookID)
            errorMessage = nil
            reload()
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to update shelves for book", code: "toggle_shelf")
        }
    }

    func setShelves(_ shelfIDs: [UUID], forBook bookID: UUID) {
        guard let vault else {
            return
        }
        do {
            _ = try vault.setShelves(shelfIDs, forBook: bookID)
            errorMessage = nil
            reload()
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to set shelves for book", code: "set_shelves")
        }
    }

    static func batchShelfState(shelfID: UUID, books: [Book]) -> BatchShelfSelectionState {
        guard !books.isEmpty else {
            return .none
        }
        let matchingCount = books.reduce(into: 0) { count, book in
            if book.shelfIDs.contains(shelfID) {
                count += 1
            }
        }
        if matchingCount == 0 {
            return .none
        }
        if matchingCount == books.count {
            return .all
        }
        return .partial
    }

    func applyBatchShelfChanges(
        bookIDs: Set<UUID>,
        addShelfIDs: Set<UUID>,
        removeShelfIDs: Set<UUID>
    ) {
        guard !bookIDs.isEmpty,
              !addShelfIDs.isEmpty || !removeShelfIDs.isEmpty,
              let vault else {
            return
        }

        do {
            var catalog = try vault.loadCatalog()
            let validOrderedAddIDs = catalog.shelves
                .map(\.id)
                .filter { addShelfIDs.contains($0) && !removeShelfIDs.contains($0) }

            for index in catalog.books.indices where bookIDs.contains(catalog.books[index].id) {
                var updatedShelfIDs = catalog.books[index].shelfIDs.filter { !removeShelfIDs.contains($0) }
                for shelfID in validOrderedAddIDs where !updatedShelfIDs.contains(shelfID) {
                    updatedShelfIDs.append(shelfID)
                }
                catalog.books[index].shelfIDs = updatedShelfIDs
            }

            try vault.saveCatalog(catalog)
            errorMessage = nil
            reload()
        } catch VaultError.keyMismatch {
            isKeyMismatch = true
            errorMessage = VaultError.keyMismatch.localizedDescription
            VaultLogger.warning("Key mismatch encountered while applying batch shelf changes")
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to apply batch shelf changes", code: "apply_batch_shelves")
        }
    }

    // MARK: - Thumbnails & Recovery

    func thumbnailData(for bookID: UUID) -> Data? {
        if let cached = thumbnailCache[bookID] {
            return cached
        }
        if missingThumbnailIDs.contains(bookID) {
            return nil
        }
        if books.first(where: { $0.id == bookID })?.hasThumbnail == false {
            return nil
        }
        guard let vault else {
            return nil
        }
        do {
            guard let data = try vault.loadThumbnail(for: bookID) else {
                missingThumbnailIDs.insert(bookID)
                return nil
            }
            thumbnailCache[bookID] = data
            return data
        } catch {
            missingThumbnailIDs.insert(bookID)
            VaultLogger.error("Failed to load decrypted thumbnail", code: "thumbnail_load")
            return nil
        }
    }

    func resetVault() {
        thumbnailCache.removeAll()
        BookCoverImageCache.shared.removeAll()
        missingThumbnailIDs.removeAll()
        books = []
        shelves = []
        bookmarks = []
        readingSessions = []
        readerPreferences = .default
        selectedFilter = .all
        selectedShelfID = nil
        searchQuery = ""
        selectedBookToOpen = nil
        pendingDuplicate = nil
        vault = nil

        do {
            try vaultResetter()
            vault = try vaultFactory()
            isKeyMismatch = false
            errorMessage = nil
            reload()
            VaultLogger.info("Reset encrypted vault successfully")
        } catch VaultError.keyMismatch {
            vault = nil
            isKeyMismatch = true
            errorMessage = VaultError.keyMismatch.localizedDescription
            VaultLogger.error("Vault key mismatch persisted after reset", code: "reset_key_mismatch")
        } catch {
            vault = nil
            isKeyMismatch = false
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to reset encrypted vault", code: "reset_vault")
        }
    }

    // MARK: - Private Helpers

    private func initializeVault() {
        do {
            vault = try vaultFactory()
            isKeyMismatch = false
            errorMessage = nil
            reload()
        } catch VaultError.keyMismatch {
            vault = nil
            isKeyMismatch = true
            errorMessage = VaultError.keyMismatch.localizedDescription
            VaultLogger.warning("Vault key mismatch detected on initialization")
        } catch {
            vault = nil
            isKeyMismatch = false
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to initialize encrypted vault", code: "vault_init")
        }
    }

    private func mutateBook(id: UUID, _ transform: (inout Book) -> Void) {
        guard let vault,
              let index = books.firstIndex(where: { $0.id == id }) else {
            return
        }
        var book = books[index]
        transform(&book)
        do {
            try vault.updateBook(book)
            if books.indices.contains(index), books[index].id == id {
                books[index] = book
            } else if let refreshedIndex = books.firstIndex(where: { $0.id == id }) {
                books[refreshedIndex] = book
            }
            if selectedBookToOpen?.id == id, selectedBookToOpen != book {
                selectedBookToOpen = book
            }
            if errorMessage != nil {
                errorMessage = nil
            }
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to persist book update", code: "update_book")
        }
    }

    private func cleanupInboxCopyIfNeeded(at url: URL) {
        guard url.isFileURL else {
            return
        }

        let normalizedFile = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard isInboxCopyPath(normalizedFile) else {
            return
        }

        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: normalizedFile) else {
            return
        }

        do {
            try fileManager.removeItem(atPath: normalizedFile)
            VaultLogger.info("Removed plaintext import copy from Inbox")
        } catch {
            VaultLogger.error("Failed to remove plaintext import copy from Inbox", code: "inbox_cleanup")
        }
    }

    private func isInboxCopyPath(_ normalizedFile: String) -> Bool {
        if let inboxDirectory = inboxDirectoryProvider() {
            let normalizedInbox = inboxDirectory.standardizedFileURL.resolvingSymlinksInPath().path
            let inboxPrefix = normalizedInbox.hasSuffix("/") ? normalizedInbox : normalizedInbox + "/"
            if normalizedFile.hasPrefix(inboxPrefix), normalizedFile.count > inboxPrefix.count {
                return true
            }
        }

        let normalizedTmp = temporaryDirectoryProvider().standardizedFileURL.resolvingSymlinksInPath().path
        let tmpPrefix = normalizedTmp.hasSuffix("/") ? normalizedTmp : normalizedTmp + "/"
        guard normalizedFile.hasPrefix(tmpPrefix) else {
            return false
        }

        let relativePath = String(normalizedFile.dropFirst(tmpPrefix.count))
        let relativeComponents = relativePath.split(separator: "/", omittingEmptySubsequences: true)
        guard relativeComponents.count >= 2,
              let firstComponent = relativeComponents.first else {
            return false
        }

        return firstComponent.hasSuffix("-Inbox") && firstComponent.count > "-Inbox".count
    }

    private static func matchesSearchQuery(_ trimmedQuery: String, in book: Book) -> Bool {
        if book.title.localizedStandardContains(trimmedQuery) {
            return true
        }
        if let author = book.author, author.localizedStandardContains(trimmedQuery) {
            return true
        }

        let foldedQuery = trimmedQuery.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: .current
        )
        guard !foldedQuery.isEmpty else {
            return true
        }
        if book.title.folding(
            options: [.diacriticInsensitive, .caseInsensitive],
            locale: .current
        ).contains(foldedQuery) {
            return true
        }
        if let author = book.author,
           author.folding(
               options: [.diacriticInsensitive, .caseInsensitive],
               locale: .current
           ).contains(foldedQuery) {
            return true
        }
        return false
    }

    private static func normalizedBookmarkExcerpt(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else {
            return nil
        }
        let maxLength = 160
        guard collapsed.count > maxLength else {
            return collapsed
        }
        let prefix = String(collapsed.prefix(maxLength - 1))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix + "…"
    }

    private static func localizedMessage(for error: Error) -> String {
        if let vaultError = error as? VaultError {
            return vaultError.localizedDescription
        }
        if let localizedError = error as? LocalizedError,
           let description = localizedError.errorDescription,
           !description.isEmpty {
            return description
        }
        return VaultError.ioFailure.localizedDescription
    }
}
