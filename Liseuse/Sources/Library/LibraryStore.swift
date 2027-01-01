import Foundation
import Observation
import UIKit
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

struct LibraryDisplaySnapshot: Equatable, Sendable {
    let hasBooks: Bool
    let continueReadingBook: Book?
    let filteredBooks: [Book]
}

enum BatchShelfSelectionState: Equatable, Hashable, Sendable {
    case none
    case partial
    case all
}

@MainActor
@Observable
final class LibraryStore {
    private final class LifecycleObserverBag: @unchecked Sendable {
        private let lock = NSLock()
        private var tokens: [NSObjectProtocol] = []

        func add(_ token: NSObjectProtocol) {
            lock.lock()
            tokens.append(token)
            lock.unlock()
        }

        func removeAll() {
            lock.lock()
            let currentTokens = tokens
            tokens.removeAll()
            lock.unlock()

            for token in currentTokens {
                NotificationCenter.default.removeObserver(token)
            }
        }

        deinit {
            removeAll()
        }
    }

    private final class AtomicCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Int = 0

        var count: Int {
            lock.lock()
            let current = value
            lock.unlock()
            return current
        }

        func increment() {
            lock.lock()
            value += 1
            lock.unlock()
        }

        func decrement() {
            lock.lock()
            value = max(0, value - 1)
            lock.unlock()
        }
    }

    static let sortOptionKey = "liseuse.library.sortOption"
    static let defaultReadingStateSaveDebounceInterval: TimeInterval = 0.5
    static let maxThumbnailCacheEntries: Int = 24

    private(set) var books: [Book] = [] {
        didSet {
            invalidateFilteredBooksCache()
            invalidateContinueReadingCache()
        }
    }
    private(set) var bookMetadataRevision: UInt64 = 0
    private(set) var shelves: [Shelf] = []
    private(set) var bookmarks: [Bookmark] = []
    private(set) var readingSessions: [ReadingSession] = []
    private(set) var readerPreferences: ReaderPreferences = .default
    var selectedFilter: LibraryStatusFilter = .all {
        didSet {
            invalidateFilteredBooksCache()
        }
    }
    var selectedShelfID: UUID? = nil {
        didSet {
            invalidateFilteredBooksCache()
        }
    }
    var searchQuery: String = "" {
        didSet {
            invalidateFilteredBooksCache()
        }
    }
    var displayMode: LibraryDisplayMode = .grid
    var sortOption: LibrarySortOption {
        didSet {
            userDefaults.set(sortOption.rawValue, forKey: Self.sortOptionKey)
            invalidateFilteredBooksCache()
        }
    }
    var selectedBookToOpen: Book? = nil {
        didSet {
            if selectedBookToOpen == nil, presentedReaderBook != nil {
                presentedReaderBook = nil
            }
        }
    }
    var presentedReaderBook: Book? = nil {
        didSet {
            if presentedReaderBook == nil {
                if !isReaderPresented {
                    frozenDisplaySnapshotForReader = nil
                }
                if selectedBookToOpen != nil {
                    selectedBookToOpen = nil
                }
            } else if frozenDisplaySnapshotForReader == nil {
                frozenDisplaySnapshotForReader = makeLiveDisplaySnapshot()
            }
        }
    }
    private var externalReaderPresentationCount: Int = 0
    var pendingDuplicate: PendingDuplicateImport? = nil
    var errorMessage: String? = nil
    private(set) var isKeyMismatch: Bool = false

    // MARK: - Sync State Bridge
    var evictedBookIDs: Set<UUID> = []
    var pendingRemoteJumpReverts: [UUID: PendingRemoteJumpRevert] = [:]
    var readingConflicts: [UUID: ReadingProgressConflict] = [:]
    @ObservationIgnored var onSyncableMutation: (@MainActor (SyncableLocalMutation) -> Void)? = nil
    @ObservationIgnored private var isSuppressingSyncNotifications: Bool = false

    @ObservationIgnored private var vault: EncryptedVault?
    @ObservationIgnored private let userDefaults: UserDefaults
    private let vaultFactory: () throws -> EncryptedVault
    private let vaultResetter: () throws -> Void
    private let inboxDirectoryProvider: () -> URL?
    private let temporaryDirectoryProvider: () -> URL
    @ObservationIgnored private var thumbnailCache: [UUID: Data] = [:]
    @ObservationIgnored private var thumbnailCacheOrder: [UUID] = []
    @ObservationIgnored private var thumbnailCacheGeneration: UInt64 = 0
    @ObservationIgnored private var thumbnailGenerationByBookID: [UUID: UInt64] = [:]
    @ObservationIgnored private var missingThumbnailIDs: Set<UUID> = []
    @ObservationIgnored private var lastBookMetadataSnapshot: [StatisticsBookMetadataSnapshot] = []

    @ObservationIgnored private let persistenceQueue = DispatchQueue(
        label: "com.galactl.liseuse.library.persistence",
        qos: .userInitiated
    )
    @ObservationIgnored internal var readingStateSaveDebounceInterval: TimeInterval = LibraryStore.defaultReadingStateSaveDebounceInterval
    @ObservationIgnored private var pendingReadingStateBooks: [UUID: Book] = [:]
    @ObservationIgnored private var pendingSaveWorkItem: DispatchWorkItem? = nil
    @ObservationIgnored private var persistenceGeneration: UInt64 = 0
    @ObservationIgnored private let inFlightPersistenceWrites = AtomicCounter()
    @ObservationIgnored private let lifecycleObserverBag = LifecycleObserverBag()

    @ObservationIgnored private var cachedFilteredBooks: [Book]? = nil
    @ObservationIgnored private var cachedContinueReadingBook: Book?? = nil
    @ObservationIgnored private var frozenDisplaySnapshotForReader: LibraryDisplaySnapshot? = nil
    @ObservationIgnored internal private(set) var filteredBooksComputationCount: Int = 0
    @ObservationIgnored internal private(set) var continueReadingComputationCount: Int = 0

    internal var sharedVault: EncryptedVault? {
        vault
    }

    var isReaderPresented: Bool {
        presentedReaderBook != nil || externalReaderPresentationCount > 0
    }

    internal var hasPendingReadingStateSaves: Bool {
        !pendingReadingStateBooks.isEmpty || pendingSaveWorkItem != nil
    }

    internal var decryptedThumbnailCacheCount: Int {
        thumbnailCache.count
    }

    private var needsPersistenceFlush: Bool {
        hasPendingReadingStateSaves || inFlightPersistenceWrites.count > 0
    }

    static var supportedImportTypes: [UTType] {
        [.epub, .pdf]
    }

    nonisolated static func defaultInboxDirectory() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    convenience init(userDefaults: UserDefaults = .standard) {
        self.init(
            vaultFactory: { try EncryptedVault() },
            vaultResetter: { try EncryptedVault.resetVault() },
            inboxDirectoryProvider: nil,
            temporaryDirectoryProvider: nil,
            userDefaults: userDefaults
        )
    }

    init(
        vaultFactory: @escaping () throws -> EncryptedVault,
        vaultResetter: @escaping () throws -> Void,
        inboxDirectoryProvider: (() -> URL?)? = nil,
        temporaryDirectoryProvider: (() -> URL)? = nil,
        userDefaults: UserDefaults = .standard
    ) {
        self.vaultFactory = vaultFactory
        self.vaultResetter = vaultResetter
        self.inboxDirectoryProvider = inboxDirectoryProvider ?? LibraryStore.defaultInboxDirectory
        self.temporaryDirectoryProvider = temporaryDirectoryProvider ?? { FileManager.default.temporaryDirectory }
        self.userDefaults = userDefaults
        if let rawValue = userDefaults.string(forKey: Self.sortOptionKey),
           let storedSortOption = LibrarySortOption(rawValue: rawValue) {
            self.sortOption = storedSortOption
        } else {
            self.sortOption = .recentlyRead
        }
        initializeVault()
        installLifecycleObservers()
    }

    deinit {
        lifecycleObserverBag.removeAll()
    }

    // MARK: - Computed Properties

    var continueReadingBook: Book? {
        // Touch observed `books` so `@Observable` always registers dependency even on cache hits.
        let currentBooks = books
        if let cached = cachedContinueReadingBook {
            return cached
        }
        let computed = Self.computeContinueReadingBook(from: currentBooks)
        cachedContinueReadingBook = .some(computed)
        continueReadingComputationCount &+= 1
        return computed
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
        // Touch observed properties so `@Observable` registers dependencies even on cache hits.
        let currentBooks = books
        let filter = selectedFilter
        let shelfID = selectedShelfID
        let query = searchQuery
        let sort = sortOption

        if let cached = cachedFilteredBooks {
            return cached
        }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        let matching = currentBooks.filter { book in
            guard filter.matches(book) else {
                return false
            }
            if let shelfID, !book.shelfIDs.contains(shelfID) {
                return false
            }
            if !trimmedQuery.isEmpty,
               !Self.matchesSearchQuery(trimmedQuery, in: book) {
                return false
            }
            return true
        }

        let sorted = sort.sort(matching)
        cachedFilteredBooks = sorted
        filteredBooksComputationCount &+= 1
        return sorted
    }

    /// Returns the live library display snapshot while browsing, or the frozen pre-presentation
    /// snapshot while a full-screen reader is active (`isReaderPresented == true`) without
    /// reading the observed `books` property — preventing hidden `LibraryView` rebuilds and
    /// O(N log N) library sorts on every debounced page turn.
    var visibleDisplaySnapshot: LibraryDisplaySnapshot {
        if isReaderPresented, let frozen = frozenDisplaySnapshotForReader {
            return frozen
        }
        return makeLiveDisplaySnapshot()
    }

    private func makeLiveDisplaySnapshot() -> LibraryDisplaySnapshot {
        LibraryDisplaySnapshot(
            hasBooks: !books.isEmpty,
            continueReadingBook: continueReadingBook,
            filteredBooks: filteredBooks
        )
    }

    private func invalidateFilteredBooksCache() {
        cachedFilteredBooks = nil
    }

    private func invalidateContinueReadingCache() {
        cachedContinueReadingBook = nil
    }

    private static func computeContinueReadingBook(from books: [Book]) -> Book? {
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

    // MARK: - Catalog & Import Operations

    func reload() {
        flushPendingReadingStateSaves()
        guard let vault else {
            return
        }

        do {
            let catalog = try vault.loadCatalog()
            missingThumbnailIDs.removeAll()
            books = catalog.books
            updateBookMetadataRevisionIfNeeded()
            shelves = catalog.shelves.sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder {
                    return lhs.sortOrder < rhs.sortOrder
                }
                return lhs.createdAt < rhs.createdAt
            }
            bookmarks = catalog.bookmarks
            if readingSessions != catalog.readingSessions {
                readingSessions = catalog.readingSessions
            }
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
        flushPendingReadingStateSaves()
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
                cacheThumbnailData(thumbnail, for: importedBook.id)
            }
            evictedBookIDs.remove(importedBook.id)
            notifySyncableMutation(.bookImported(bookID: importedBook.id, isIntentionalDuplicate: allowDuplicate))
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
        let resolvedBook = books.first(where: { $0.id == book.id }) ?? book
        frozenDisplaySnapshotForReader = makeLiveDisplaySnapshot()
        selectedBookToOpen = resolvedBook
        presentedReaderBook = resolvedBook
    }

    func closePresentedReader() {
        if presentedReaderBook != nil {
            presentedReaderBook = nil
        }
        if selectedBookToOpen != nil {
            selectedBookToOpen = nil
        }
    }

    func beginExternalReaderPresentation() {
        if frozenDisplaySnapshotForReader == nil {
            frozenDisplaySnapshotForReader = makeLiveDisplaySnapshot()
        }
        externalReaderPresentationCount += 1
    }

    func endExternalReaderPresentation() {
        guard externalReaderPresentationCount > 0 else {
            return
        }
        externalReaderPresentationCount -= 1
        if !isReaderPresented {
            frozenDisplaySnapshotForReader = nil
        }
    }

    func markBookOpened(id: UUID) {
        mutateBookDebounced(id: id) { book in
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
        updateBookMetadataRevisionIfNeeded()
        notifySyncableMutation(.bookMetadataUpdated(bookID: id))
    }

    func toggleFavorite(id: UUID) {
        mutateBook(id: id) { book in
            book.isFavorite.toggle()
        }
        notifySyncableMutation(.bookMetadataUpdated(bookID: id))
    }

    func setStatus(_ status: ReadingStatus, for bookID: UUID) {
        mutateBook(id: bookID) { book in
            book.status = status
        }
        notifySyncableMutation(.bookProgressUpdated(bookID: bookID))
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
        notifySyncableMutation(.bookProgressUpdated(bookID: bookID))
    }

    func syncReadingThemes(for mode: AppAppearanceMode) {
        flushPendingReadingStateSaves()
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

    func openPDFSessionAsync(for bookID: UUID) async throws -> DecryptedPDFSession {
        guard let vault else {
            throw isKeyMismatch ? VaultError.keyMismatch : VaultError.ioFailure
        }
        return try await Task.detached(priority: .userInitiated) {
            try vault.openPDF(bookID: bookID)
        }.value
    }

    func savePDFReadingState(
        bookID: UUID,
        currentPageIndex: Int,
        preferredTheme: ReadingTheme,
        autoCropMargins: Bool,
        openedAt: Date = Date(),
        didAdvancePosition: Bool = false
    ) {
        let previousBook = books.first(where: { $0.id == bookID })
        var didProgressChange = didAdvancePosition
        mutateBookDebounced(id: bookID) { book in
            let clampedPage = min(max(currentPageIndex, 0), max(0, book.pageCount - 1))
            if book.currentPageIndex != clampedPage {
                didProgressChange = true
            }
            book.currentPageIndex = clampedPage
            book.preferredTheme = preferredTheme
            book.autoCropMargins = autoCropMargins
            book.lastOpenedAt = openedAt
            if didAdvancePosition {
                let newStatus = PDFReadingMetrics.automaticStatus(
                    currentPageIndex: clampedPage,
                    pageCount: book.pageCount,
                    hasBeenOpened: true
                )
                if book.status != newStatus {
                    didProgressChange = true
                }
                book.status = newStatus
            }
        }
        if didProgressChange && previousBook != nil {
            notifySyncableMutation(.bookProgressUpdated(bookID: bookID))
        }
    }

    // MARK: - EPUB Reader Session & Persistence

    func openEPUBSession(for bookID: UUID) throws -> DecryptedEPUBSession {
        guard let vault else {
            throw isKeyMismatch ? VaultError.keyMismatch : VaultError.ioFailure
        }
        let data = try vault.loadEPUBData(bookID: bookID)
        return try DecryptedEPUBSession(bookID: bookID, data: data, skipFullValidation: true)
    }

    func openEPUBSessionAsync(for bookID: UUID) async throws -> DecryptedEPUBSession {
        guard let vault else {
            throw isKeyMismatch ? VaultError.keyMismatch : VaultError.ioFailure
        }
        return try await Task.detached(priority: .userInitiated) {
            let data = try vault.loadEPUBData(bookID: bookID)
            return try DecryptedEPUBSession(bookID: bookID, data: data, skipFullValidation: true)
        }.value
    }

    func saveEPUBReadingState(
        bookID: UUID,
        currentChapterIndex: Int,
        chapterProgressFraction: Double,
        preferredTheme: ReadingTheme,
        openedAt: Date = Date(),
        didAdvancePosition: Bool = false
    ) {
        let previousBook = books.first(where: { $0.id == bookID })
        var didProgressChange = didAdvancePosition
        mutateBookDebounced(id: bookID) { book in
            let clampedChapter = min(max(currentChapterIndex, 0), max(0, book.pageCount - 1))
            let clampedFraction = chapterProgressFraction.isFinite
                ? min(max(chapterProgressFraction, 0.0), 1.0)
                : 0.0
            if book.currentChapterIndex != clampedChapter
                || abs(book.chapterProgressFraction - clampedFraction) > 0.0005 {
                didProgressChange = true
            }
            book.currentChapterIndex = clampedChapter
            book.chapterProgressFraction = clampedFraction
            book.preferredTheme = preferredTheme
            book.lastOpenedAt = openedAt
            if didAdvancePosition {
                let newStatus = EPUBReadingMetrics.automaticStatus(
                    chapterIndex: clampedChapter,
                    chapterCount: book.pageCount,
                    chapterProgressFraction: clampedFraction,
                    hasBeenOpened: true
                )
                if book.status != newStatus {
                    didProgressChange = true
                }
                book.status = newStatus
            }
        }
        if didProgressChange && previousBook != nil {
            notifySyncableMutation(.bookProgressUpdated(bookID: bookID))
        }
    }

    /// Immediately persists all pending debounced reading progress updates to the encrypted
    /// catalog and waits for any in-flight background catalog writes to complete.
    func flushPendingReadingStateSaves() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil

        let pendingBatch = Array(pendingReadingStateBooks.values)
        pendingReadingStateBooks.removeAll()

        guard !pendingBatch.isEmpty || inFlightPersistenceWrites.count > 0 else {
            return
        }

        let currentVault = vault
        let writeError: Error? = persistenceQueue.sync {
            guard let currentVault, !pendingBatch.isEmpty else {
                return nil
            }
            do {
                try currentVault.updateBooks(pendingBatch)
                return nil
            } catch {
                return error
            }
        }

        if let writeError {
            errorMessage = Self.localizedMessage(for: writeError)
            VaultLogger.error("Failed to flush debounced reading state", code: "flush_reading_state")
        }
    }

    func updateReaderPreferences(_ transform: (inout ReaderPreferences) -> Void) {
        flushPendingReadingStateSaves()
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

    func isBookEvicted(_ bookID: UUID) -> Bool {
        evictedBookIDs.contains(bookID)
    }

    func evictBookFile(id: UUID) {
        pendingReadingStateBooks.removeValue(forKey: id)
        flushPendingReadingStateSaves()
        guard let vault else {
            return
        }
        do {
            try vault.evictBookFile(id: id)
            evictedBookIDs.insert(id)
            if presentedReaderBook?.id == id {
                presentedReaderBook = nil
            }
            if selectedBookToOpen?.id == id {
                selectedBookToOpen = nil
            }
            errorMessage = nil
            VaultLogger.info("Evicted local encrypted book file while keeping catalog entry and thumbnail")
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to evict local book file", code: "evict_book")
        }
    }

    func deleteBookEverywhere(id: UUID) {
        pendingReadingStateBooks.removeValue(forKey: id)
        flushPendingReadingStateSaves()
        guard let vault else {
            return
        }
        do {
            try vault.deleteBookPreservingSessions(id: id)
            thumbnailGenerationByBookID[id, default: 0] &+= 1
            removeCachedThumbnail(for: id)
            BookCoverImageCache.shared.removeImages(for: id)
            missingThumbnailIDs.remove(id)
            evictedBookIDs.remove(id)
            pendingRemoteJumpReverts.removeValue(forKey: id)
            readingConflicts.removeValue(forKey: id)
            if presentedReaderBook?.id == id {
                presentedReaderBook = nil
            }
            if selectedBookToOpen?.id == id {
                selectedBookToOpen = nil
            }
            if pendingDuplicate?.existingBook.id == id {
                pendingDuplicate = nil
            }
            errorMessage = nil
            reload()
            VaultLogger.info("Deleted book everywhere while preserving reading sessions")
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to delete book everywhere", code: "delete_book_everywhere")
        }
    }

    func applySyncedCatalogUpdate(
        _ catalog: LibraryCatalog,
        evictedBookIDs updatedEvictedIDs: Set<UUID>,
        pendingReverts: [UUID: PendingRemoteJumpRevert],
        conflicts: [UUID: ReadingProgressConflict]
    ) throws {
        flushPendingReadingStateSaves()
        guard let vault else {
            throw isKeyMismatch ? VaultError.keyMismatch : VaultError.ioFailure
        }

        isSuppressingSyncNotifications = true
        defer { isSuppressingSyncNotifications = false }

        try vault.saveCatalog(catalog)
        evictedBookIDs = updatedEvictedIDs
        pendingRemoteJumpReverts = pendingReverts
        readingConflicts = conflicts
        missingThumbnailIDs.removeAll()
        books = catalog.books
        updateBookMetadataRevisionIfNeeded()
        shelves = catalog.shelves.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            return lhs.createdAt < rhs.createdAt
        }
        bookmarks = catalog.bookmarks
        if readingSessions != catalog.readingSessions {
            readingSessions = catalog.readingSessions
        }
        if let selectedShelfID,
           !shelves.contains(where: { $0.id == selectedShelfID }) {
            self.selectedShelfID = nil
        }
        errorMessage = nil
    }

    func deleteBook(id: UUID) {
        pendingReadingStateBooks.removeValue(forKey: id)
        flushPendingReadingStateSaves()
        guard let vault else {
            return
        }
        do {
            try vault.deleteBook(id: id)
            thumbnailGenerationByBookID[id, default: 0] &+= 1
            removeCachedThumbnail(for: id)
            BookCoverImageCache.shared.removeImages(for: id)
            missingThumbnailIDs.remove(id)
            if presentedReaderBook?.id == id {
                presentedReaderBook = nil
            }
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
        guard !ids.isEmpty else {
            return
        }
        for id in ids {
            pendingReadingStateBooks.removeValue(forKey: id)
        }
        flushPendingReadingStateSaves()
        guard let vault else {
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
                thumbnailGenerationByBookID[id, default: 0] &+= 1
                removeCachedThumbnail(for: id)
                BookCoverImageCache.shared.removeImages(for: id)
                missingThumbnailIDs.remove(id)
                if presentedReaderBook?.id == id {
                    presentedReaderBook = nil
                }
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
        return bookmarks.first {
            $0.bookID == bookID && $0.pageIndex == safePageIndex
        }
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

        var bestBookmark: Bookmark?
        var bestDistance = Double.infinity

        for bookmark in bookmarks {
            guard bookmark.bookID == bookID,
                  bookmark.pageIndex == safeChapterIndex else {
                continue
            }
            let distance = abs((bookmark.chapterProgressFraction ?? 0.0) - clampedFraction)
            guard distance <= safeTolerance else {
                continue
            }
            guard let currentBest = bestBookmark else {
                bestBookmark = bookmark
                bestDistance = distance
                continue
            }
            if distance < bestDistance
                || (distance == bestDistance && bookmark.createdAt > currentBest.createdAt)
                || (distance == bestDistance
                    && bookmark.createdAt == currentBest.createdAt
                    && bookmark.id.uuidString < currentBest.id.uuidString) {
                bestBookmark = bookmark
                bestDistance = distance
            }
        }

        return bestBookmark
    }

    @discardableResult
    func togglePDFBookmark(
        bookID: UUID,
        pageIndex: Int,
        excerpt: String? = nil,
        createdAt: Date = Date()
    ) -> Bookmark? {
        flushPendingReadingStateSaves()
        guard let vault else {
            return nil
        }

        let safePageIndex = max(0, pageIndex)
        if let existing = bookmarkForPDF(bookID: bookID, pageIndex: safePageIndex) {
            do {
                try vault.deleteBookmark(id: existing.id)
                bookmarks.removeAll { $0.id == existing.id }
                if errorMessage != nil {
                    errorMessage = nil
                }
                notifySyncableMutation(.bookmarkDeleted(bookmark: existing))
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
            if let existingIndex = bookmarks.firstIndex(where: { $0.id == saved.id }) {
                bookmarks[existingIndex] = saved
            } else {
                bookmarks.append(saved)
            }
            if errorMessage != nil {
                errorMessage = nil
            }
            notifySyncableMutation(.bookmarkChanged(bookmarkID: saved.id))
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
        flushPendingReadingStateSaves()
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
                bookmarks.removeAll { $0.id == existing.id }
                if errorMessage != nil {
                    errorMessage = nil
                }
                notifySyncableMutation(.bookmarkDeleted(bookmark: existing))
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
            if let existingIndex = bookmarks.firstIndex(where: { $0.id == saved.id }) {
                bookmarks[existingIndex] = saved
            } else {
                bookmarks.append(saved)
            }
            if errorMessage != nil {
                errorMessage = nil
            }
            notifySyncableMutation(.bookmarkChanged(bookmarkID: saved.id))
            return saved
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to save EPUB bookmark", code: "add_epub_bookmark")
            return nil
        }
    }

    func deleteBookmark(id: UUID) {
        flushPendingReadingStateSaves()
        guard let vault else {
            return
        }
        let existing = bookmarks.first { $0.id == id }
        do {
            try vault.deleteBookmark(id: id)
            bookmarks.removeAll { $0.id == id }
            if errorMessage != nil {
                errorMessage = nil
            }
            if let existing {
                notifySyncableMutation(.bookmarkDeleted(bookmark: existing))
            }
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
        flushPendingReadingStateSaves()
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
            if let existingIndex = readingSessions.firstIndex(where: { $0.id == saved.id }) {
                readingSessions[existingIndex] = saved
            } else {
                readingSessions.append(saved)
            }
            if errorMessage != nil {
                errorMessage = nil
            }
            notifySyncableMutation(.readingSessionRecorded(sessionID: saved.id))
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
        flushPendingReadingStateSaves()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let vault else {
            return nil
        }
        do {
            let shelf = try vault.createShelf(name: trimmedName)
            errorMessage = nil
            reload()
            notifySyncableMutation(.shelfChanged(shelfID: shelf.id))
            return shelf
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to create shelf", code: "create_shelf")
            return nil
        }
    }

    func renameShelf(id: UUID, name: String) {
        flushPendingReadingStateSaves()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, let vault else {
            return
        }
        do {
            _ = try vault.renameShelf(id: id, name: trimmedName)
            errorMessage = nil
            reload()
            notifySyncableMutation(.shelfChanged(shelfID: id))
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to rename shelf", code: "rename_shelf")
        }
    }

    func deleteShelf(id: UUID) {
        flushPendingReadingStateSaves()
        guard let vault else {
            return
        }
        let existingShelf = shelves.first { $0.id == id }
        let affectedBookIDs = books.filter { $0.shelfIDs.contains(id) }.map(\.id)
        do {
            try vault.deleteShelf(id: id)
            if selectedShelfID == id {
                selectedShelfID = nil
            }
            errorMessage = nil
            reload()
            if let existingShelf {
                notifySyncableMutation(.shelfDeleted(shelf: existingShelf))
            }
            for bookID in affectedBookIDs {
                notifySyncableMutation(.bookMetadataUpdated(bookID: bookID))
            }
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to delete shelf", code: "delete_shelf")
        }
    }

    func toggleShelf(_ shelfID: UUID, forBook bookID: UUID) {
        flushPendingReadingStateSaves()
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
            notifySyncableMutation(.bookMetadataUpdated(bookID: bookID))
        } catch {
            errorMessage = Self.localizedMessage(for: error)
            VaultLogger.error("Failed to update shelves for book", code: "toggle_shelf")
        }
    }

    func setShelves(_ shelfIDs: [UUID], forBook bookID: UUID) {
        flushPendingReadingStateSaves()
        guard let vault else {
            return
        }
        do {
            _ = try vault.setShelves(shelfIDs, forBook: bookID)
            errorMessage = nil
            reload()
            notifySyncableMutation(.bookMetadataUpdated(bookID: bookID))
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
        flushPendingReadingStateSaves()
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
            for id in bookIDs {
                notifySyncableMutation(.bookMetadataUpdated(bookID: id))
            }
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

    func clearDecryptedThumbnailCache() {
        thumbnailCacheGeneration &+= 1
        thumbnailGenerationByBookID.removeAll()
        thumbnailCache.removeAll()
        thumbnailCacheOrder.removeAll()
        BookCoverImageCache.shared.removeAll()
    }

    func cachedDownsampledThumbnail(for bookID: UUID, targetPixelSize: Int) -> UIImage? {
        BookCoverImageCache.shared.cachedImage(
            for: bookID,
            targetPixelSize: targetPixelSize,
            data: thumbnailCache[bookID]
        )
    }

    func loadDownsampledThumbnail(for bookID: UUID, targetPixelSize: Int) async -> UIImage? {
        let safePixelSize = max(1, targetPixelSize)
        if let cached = cachedDownsampledThumbnail(for: bookID, targetPixelSize: safePixelSize) {
            return cached
        }
        if missingThumbnailIDs.contains(bookID) {
            return nil
        }
        guard let book = books.first(where: { $0.id == bookID }),
              book.hasThumbnail else {
            return nil
        }

        let capturedGeneration = persistenceGeneration
        let capturedThumbGen = thumbnailCacheGeneration
        let capturedBookThumbGen = thumbnailGenerationByBookID[bookID] ?? 0

        if let cachedData = thumbnailCache[bookID] {
            touchThumbnailCacheOrder(for: bookID)
            let image = await BookCoverImageCache.shared.loadDownsampledImage(
                for: bookID,
                data: cachedData,
                targetPixelSize: safePixelSize
            )
            guard !Task.isCancelled,
                  persistenceGeneration == capturedGeneration,
                  thumbnailCacheGeneration == capturedThumbGen,
                  (thumbnailGenerationByBookID[bookID] ?? 0) == capturedBookThumbGen,
                  books.contains(where: { $0.id == bookID }) else {
                return nil
            }
            return image
        }

        guard let currentVault = vault else {
            return nil
        }

        let result: (data: Data?, image: UIImage?, failed: Bool) = await Task.detached(
            priority: .userInitiated
        ) {
            do {
                guard let rawData = try currentVault.loadThumbnail(for: bookID),
                      !rawData.isEmpty else {
                    return (nil, nil, true)
                }
                let image = BookCoverImageCache.downsampleAndPrepare(
                    data: rawData,
                    maxPixelSize: safePixelSize
                )
                return (rawData, image, image == nil)
            } catch {
                return (nil, nil, true)
            }
        }.value

        guard !Task.isCancelled,
              persistenceGeneration == capturedGeneration,
              thumbnailCacheGeneration == capturedThumbGen,
              (thumbnailGenerationByBookID[bookID] ?? 0) == capturedBookThumbGen,
              books.contains(where: { $0.id == bookID }) else {
            return nil
        }

        if let data = result.data, let image = result.image {
            BookCoverImageCache.shared.storeDownsampledImage(
                image,
                for: bookID,
                targetPixelSize: safePixelSize,
                data: data
            )
            return image
        }

        if result.failed {
            missingThumbnailIDs.insert(bookID)
        }
        return nil
    }

    func thumbnailData(for bookID: UUID) -> Data? {
        if let cached = thumbnailCache[bookID] {
            touchThumbnailCacheOrder(for: bookID)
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
            cacheThumbnailData(data, for: bookID)
            return data
        } catch {
            missingThumbnailIDs.insert(bookID)
            VaultLogger.error("Failed to load decrypted thumbnail", code: "thumbnail_load")
            return nil
        }
    }

    func resetVault() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        pendingReadingStateBooks.removeAll()
        persistenceGeneration &+= 1
        if inFlightPersistenceWrites.count > 0 {
            persistenceQueue.sync {}
        }

        clearDecryptedThumbnailCache()
        missingThumbnailIDs.removeAll()
        books = []
        updateBookMetadataRevisionIfNeeded()
        shelves = []
        bookmarks = []
        if !readingSessions.isEmpty {
            readingSessions = []
        }
        readerPreferences = .default
        selectedFilter = .all
        selectedShelfID = nil
        searchQuery = ""
        externalReaderPresentationCount = 0
        presentedReaderBook = nil
        selectedBookToOpen = nil
        frozenDisplaySnapshotForReader = nil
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

    private func notifySyncableMutation(_ mutation: SyncableLocalMutation) {
        guard !isSuppressingSyncNotifications else {
            return
        }
        onSyncableMutation?(mutation)
    }

    private func updateBookMetadataRevisionIfNeeded() {
        let snapshot = StatisticsBookMetadataSnapshot.make(from: books)
        if snapshot != lastBookMetadataSnapshot {
            lastBookMetadataSnapshot = snapshot
            bookMetadataRevision &+= 1
        }
    }

    private func touchThumbnailCacheOrder(for bookID: UUID) {
        if let existingIndex = thumbnailCacheOrder.firstIndex(of: bookID) {
            thumbnailCacheOrder.remove(at: existingIndex)
        }
        thumbnailCacheOrder.append(bookID)
    }

    private func cacheThumbnailData(_ data: Data, for bookID: UUID) {
        thumbnailCache[bookID] = data
        touchThumbnailCacheOrder(for: bookID)
        while thumbnailCacheOrder.count > Self.maxThumbnailCacheEntries {
            let oldestID = thumbnailCacheOrder.removeFirst()
            thumbnailCache.removeValue(forKey: oldestID)
        }
    }

    private func removeCachedThumbnail(for bookID: UUID) {
        thumbnailCache.removeValue(forKey: bookID)
        if let existingIndex = thumbnailCacheOrder.firstIndex(of: bookID) {
            thumbnailCacheOrder.remove(at: existingIndex)
        }
    }

    private func installLifecycleObservers() {
        let resignToken = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.needsPersistenceFlush else {
                    return
                }
                self.flushPendingReadingStateSaves()
            }
        }
        lifecycleObserverBag.add(resignToken)

        let backgroundAndTerminateNotifications: [Notification.Name] = [
            UIApplication.didEnterBackgroundNotification,
            UIApplication.willTerminateNotification
        ]

        for name in backgroundAndTerminateNotifications {
            let token = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else {
                        return
                    }
                    if self.needsPersistenceFlush {
                        self.flushPendingReadingStateSaves()
                    }
                    self.clearDecryptedThumbnailCache()
                }
            }
            lifecycleObserverBag.add(token)
        }

        let memoryWarningToken = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.clearDecryptedThumbnailCache()
            }
        }
        lifecycleObserverBag.add(memoryWarningToken)
    }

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
        flushPendingReadingStateSaves()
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

    private func mutateBookDebounced(id: UUID, _ transform: (inout Book) -> Void) {
        guard vault != nil,
              let index = books.firstIndex(where: { $0.id == id }) else {
            return
        }
        var book = books[index]
        transform(&book)

        books[index] = book
        if selectedBookToOpen?.id == id, selectedBookToOpen != book {
            selectedBookToOpen = book
        }
        if errorMessage != nil {
            errorMessage = nil
        }

        pendingReadingStateBooks[id] = book
        scheduleDebouncedReadingStateSave()
    }

    private func scheduleDebouncedReadingStateSave() {
        pendingSaveWorkItem?.cancel()

        let delay = readingStateSaveDebounceInterval.isFinite
            ? max(0, readingStateSaveDebounceInterval)
            : Self.defaultReadingStateSaveDebounceInterval

        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.dispatchPendingReadingStateSavesAsync()
            }
        }
        pendingSaveWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func dispatchPendingReadingStateSavesAsync() {
        pendingSaveWorkItem = nil
        guard !pendingReadingStateBooks.isEmpty,
              let currentVault = vault else {
            return
        }

        let batch = Array(pendingReadingStateBooks.values)
        pendingReadingStateBooks.removeAll()
        let generation = persistenceGeneration
        let inFlightCounter = inFlightPersistenceWrites
        inFlightCounter.increment()

        persistenceQueue.async { [weak self] in
            defer {
                inFlightCounter.decrement()
            }
            var capturedError: Error?
            do {
                try currentVault.updateBooks(batch)
            } catch {
                capturedError = error
            }

            if let capturedError {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.persistenceGeneration == generation else {
                            return
                        }
                        self.errorMessage = Self.localizedMessage(for: capturedError)
                        VaultLogger.error("Failed to persist debounced reading state", code: "update_book_debounced")
                    }
                }
            }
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
