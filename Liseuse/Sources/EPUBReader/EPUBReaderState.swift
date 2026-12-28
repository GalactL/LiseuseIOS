import Foundation
import Observation

struct EPUBSearchHighlightRequest: Equatable, Sendable {
    let id: UUID
    let chapterIndex: Int
    let occurrenceIndexInChapter: Int
    let query: String
}

struct EPUBFragmentJumpRequest: Equatable, Sendable {
    let id: UUID
    let chapterIndex: Int
    let fragment: String
}

@MainActor
@Observable
final class EPUBReaderState {
    let bookID: UUID
    var bookTitle: String
    var bookAuthor: String?

    private(set) var session: DecryptedEPUBSession?
    private(set) var chapterCount: Int
    private(set) var currentChapterIndex: Int
    private(set) var chapterProgressFraction: Double
    private(set) var currentPageInChapter: Int = 0
    private(set) var totalPagesInChapter: Int = 1
    private(set) var pendingChapterLoadStartsAtEnd: Bool = false
    private(set) var chapterWordCounts: [Int] = []
    private(set) var jumpHistory = ReaderJumpHistory()

    var theme: ReadingTheme
    var fontFamily: ReaderFontFamily
    var fontSizePoints: Double
    private(set) var committedFontSizePoints: Double
    var lineSpacing: ReaderLineSpacing
    var prefersTwoColumnsInLandscape: Bool

    var isPinchFontResizeEnabled: Bool
    var isPinchingFontSize: Bool = false
    var pinchPreviewFontSizePoints: Double? = nil

    var isHUDVisible: Bool = false
    var brightness: Double = 0.5
    var isAdjustingBrightness: Bool = false
    var didDeleteCurrentBook: Bool = false
    var pendingFragmentJump: EPUBFragmentJumpRequest? = nil
    var pendingSearchHighlight: EPUBSearchHighlightRequest? = nil
    var errorMessage: String? = nil

    @ObservationIgnored var onUserActivity: (@MainActor () -> Void)? = nil
    @ObservationIgnored var onDirectPreviousPageTap: (@MainActor () -> Bool)? = nil

    @ObservationIgnored private let userDefaults: UserDefaults
    private let openSessionClosure: @MainActor (UUID) throws -> DecryptedEPUBSession
    private let openSessionAsyncClosure: (@MainActor (UUID) async throws -> DecryptedEPUBSession)?
    private let flushPendingSavesClosure: (@MainActor () -> Void)?
    private let persistBookStateClosure: @MainActor (
        _ bookID: UUID,
        _ chapterIndex: Int,
        _ chapterProgressFraction: Double,
        _ theme: ReadingTheme,
        _ openedAt: Date,
        _ didAdvancePosition: Bool
    ) -> Void
    private let persistPreferencesClosure: @MainActor (
        _ theme: ReadingTheme,
        _ fontFamily: ReaderFontFamily,
        _ fontSizePoints: Double,
        _ lineSpacing: ReaderLineSpacing,
        _ twoColumnsInLandscape: Bool
    ) -> Void
    private let nowProvider: @MainActor () -> Date

    @ObservationIgnored private var hasOpenedSession: Bool = false
    @ObservationIgnored private var isClosedByUser: Bool = false
    @ObservationIgnored private var hasUnpersistedStateChanges: Bool = false
    @ObservationIgnored private var chapterWordCountPrefixSums: [Int] = []
    @ObservationIgnored private weak var wordCountedSession: DecryptedEPUBSession? = nil
    @ObservationIgnored private var sessionLifecycleGeneration: UInt64 = 0
    @ObservationIgnored private var openSessionTask: Task<Void, Never>? = nil
    @ObservationIgnored private var wordCountTask: Task<Void, Never>? = nil

    var package: EPUBPackage? {
        session?.package
    }

    var outlineItems: [ReaderOutlineItem] {
        package?.outline ?? []
    }

    var currentChapter: EPUBSpineChapter? {
        guard let chapters = package?.chapters,
              chapters.indices.contains(currentChapterIndex) else {
            return nil
        }
        return chapters[currentChapterIndex]
    }

    var metrics: EPUBReadingMetrics {
        EPUBReadingMetrics(
            chapterIndex: currentChapterIndex,
            chapterCount: chapterCount,
            chapterTitle: currentChapter?.title,
            chapterProgressFraction: chapterProgressFraction,
            currentPageInChapter: currentPageInChapter,
            totalPagesInChapter: totalPagesInChapter
        )
    }

    var canGoToPreviousChapter: Bool {
        currentChapterIndex > 0
    }

    var canGoToNextChapter: Bool {
        chapterCount > 0 && currentChapterIndex < chapterCount - 1
    }

    var jumpReturnPoint: ReaderJumpReturnPoint? {
        jumpHistory.returnPoint
    }

    convenience init(
        book: Book,
        store: LibraryStore,
        userDefaults: UserDefaults? = nil,
        nowProvider: (@MainActor () -> Date)? = nil
    ) {
        let initialTheme = book.preferredTheme ?? store.readerPreferences.theme
        self.init(
            bookID: book.id,
            bookTitle: book.title,
            bookAuthor: book.author,
            chapterCount: book.pageCount,
            initialChapterIndex: book.currentChapterIndex,
            initialChapterProgressFraction: book.chapterProgressFraction,
            theme: initialTheme,
            fontFamily: store.readerPreferences.fontFamily,
            fontSizePoints: EPUBTypographyLimits.clampFontSize(store.readerPreferences.fontSizePoints),
            lineSpacing: store.readerPreferences.lineSpacing,
            prefersTwoColumnsInLandscape: store.readerPreferences.twoPageSpreadOnPadLandscape,
            userDefaults: userDefaults,
            openSession: { [weak store] bookID in
                guard let store else {
                    throw VaultError.ioFailure
                }
                return try store.openEPUBSession(for: bookID)
            },
            openSessionAsync: { [weak store] bookID in
                guard let store else {
                    throw VaultError.ioFailure
                }
                return try await store.openEPUBSessionAsync(for: bookID)
            },
            flushPendingSaves: { [weak store] in
                store?.flushPendingReadingStateSaves()
            },
            persistBookState: { [weak store] bookID, chapterIndex, chapterProgressFraction, theme, openedAt, didAdvancePosition in
                store?.saveEPUBReadingState(
                    bookID: bookID,
                    currentChapterIndex: chapterIndex,
                    chapterProgressFraction: chapterProgressFraction,
                    preferredTheme: theme,
                    openedAt: openedAt,
                    didAdvancePosition: didAdvancePosition
                )
            },
            persistPreferences: { [weak store] theme, fontFamily, fontSizePoints, lineSpacing, twoColumnsInLandscape in
                store?.updateReaderPreferences { preferences in
                    preferences.theme = theme
                    preferences.fontFamily = fontFamily
                    preferences.fontSizePoints = EPUBTypographyLimits.clampFontSize(fontSizePoints)
                    preferences.lineSpacing = lineSpacing
                    preferences.twoPageSpreadOnPadLandscape = twoColumnsInLandscape
                }
            },
            nowProvider: nowProvider
        )
    }

    init(
        bookID: UUID,
        bookTitle: String,
        bookAuthor: String? = nil,
        chapterCount: Int,
        initialChapterIndex: Int = 0,
        initialChapterProgressFraction: Double = 0.0,
        theme: ReadingTheme = .papier,
        fontFamily: ReaderFontFamily = .serif,
        fontSizePoints: Double = ReaderPreferences.default.fontSizePoints,
        lineSpacing: ReaderLineSpacing = .normal,
        prefersTwoColumnsInLandscape: Bool = true,
        brightness: Double = 0.5,
        userDefaults: UserDefaults? = nil,
        openSession: @escaping @MainActor (UUID) throws -> DecryptedEPUBSession,
        openSessionAsync: (@MainActor (UUID) async throws -> DecryptedEPUBSession)? = nil,
        flushPendingSaves: (@MainActor () -> Void)? = nil,
        persistBookState: @escaping @MainActor (
            _ bookID: UUID,
            _ chapterIndex: Int,
            _ chapterProgressFraction: Double,
            _ theme: ReadingTheme,
            _ openedAt: Date,
            _ didAdvancePosition: Bool
        ) -> Void,
        persistPreferences: @escaping @MainActor (
            _ theme: ReadingTheme,
            _ fontFamily: ReaderFontFamily,
            _ fontSizePoints: Double,
            _ lineSpacing: ReaderLineSpacing,
            _ twoColumnsInLandscape: Bool
        ) -> Void,
        nowProvider: (@MainActor () -> Date)? = nil
    ) {
        let safeChapterCount = max(0, chapterCount)
        let resolvedUserDefaults = userDefaults ?? .standard
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.bookAuthor = bookAuthor
        self.chapterCount = safeChapterCount
        self.currentChapterIndex = Self.clampedChapterIndex(initialChapterIndex, chapterCount: safeChapterCount)
        self.chapterProgressFraction = Self.clampedFraction(initialChapterProgressFraction)
        self.theme = theme
        self.fontFamily = fontFamily
        let clampedFontSize = EPUBTypographyLimits.clampFontSize(fontSizePoints)
        self.fontSizePoints = clampedFontSize
        self.committedFontSizePoints = clampedFontSize
        self.lineSpacing = lineSpacing
        self.prefersTwoColumnsInLandscape = prefersTwoColumnsInLandscape
        self.brightness = brightness.isFinite ? min(max(brightness, 0.0), 1.0) : 0.5
        self.userDefaults = resolvedUserDefaults
        self.isPinchFontResizeEnabled = EPUBPinchFontResizePolicy.isEnabled(in: resolvedUserDefaults)
        self.openSessionClosure = openSession
        self.openSessionAsyncClosure = openSessionAsync
        self.flushPendingSavesClosure = flushPendingSaves
        self.persistBookStateClosure = persistBookState
        self.persistPreferencesClosure = persistPreferences
        self.nowProvider = nowProvider ?? { Date() }
    }

    func syncMetadata(from book: Book) {
        guard book.id == bookID else {
            return
        }
        bookTitle = book.title
        bookAuthor = book.author
    }

    func typographySettings(twoColumns: Bool) -> EPUBTypographySettings {
        EPUBTypographySettings(
            theme: theme,
            fontFamily: fontFamily,
            fontSizePoints: isPinchingFontSize ? committedFontSizePoints : fontSizePoints,
            lineSpacing: lineSpacing,
            twoColumns: twoColumns
        )
    }

    // MARK: - Session Lifecycle

    func open() {
        isClosedByUser = false
        openSessionTask?.cancel()
        openSessionTask = nil
        sessionLifecycleGeneration &+= 1

        if let existingSession = session, !existingSession.isClosed, existingSession.package != nil {
            errorMessage = nil
            refreshChapterWordCountsIfNeeded()
            return
        }

        do {
            let openedSession = try openSessionClosure(bookID)
            try finishOpeningSession(openedSession, persistInitialOpen: true)
        } catch {
            handleOpenFailure(error, code: "epub_open")
        }
    }

    /// Offloads vault decryption and EPUB ZIP/OPF parsing off `@MainActor` via
    /// `Task.detached(priority: .userInitiated)` so the reader opens without main-thread stalls,
    /// while chapter word counts populate lazily in a cancellable utility task.
    func openAsync() {
        isClosedByUser = false
        if let existingSession = session, !existingSession.isClosed, existingSession.package != nil {
            errorMessage = nil
            refreshChapterWordCountsIfNeeded()
            return
        }

        startAsyncOpen(persistInitialOpen: true, failureCode: "epub_open")
    }

    func closeSession() {
        isClosedByUser = true
        sessionLifecycleGeneration &+= 1
        openSessionTask?.cancel()
        openSessionTask = nil
        wordCountTask?.cancel()
        wordCountTask = nil

        if isPinchingFontSize {
            endPinchFontResize()
        }

        if !didDeleteCurrentBook && (hasOpenedSession || session != nil) && hasUnpersistedStateChanges {
            persistCurrentBookState(didAdvancePosition: false)
        }
        flushPendingSavesClosure?()
        session?.close()
        session = nil
        chapterWordCounts = []
        chapterWordCountPrefixSums = []
        wordCountedSession = nil
        pendingFragmentJump = nil
        pendingSearchHighlight = nil
        jumpHistory.clear()
        hasOpenedSession = false
        hasUnpersistedStateChanges = false
    }

    func handleScenePhaseBackground() {
        sessionLifecycleGeneration &+= 1
        openSessionTask?.cancel()
        openSessionTask = nil
        wordCountTask?.cancel()
        wordCountTask = nil

        if isPinchingFontSize {
            endPinchFontResize()
        }

        if !didDeleteCurrentBook && (hasOpenedSession || session != nil) && hasUnpersistedStateChanges {
            persistCurrentBookState(didAdvancePosition: false)
        }
        flushPendingSavesClosure?()
        session?.close()
        session = nil
        wordCountedSession = nil
    }

    func handleScenePhaseActive() {
        guard !isClosedByUser, session == nil || session?.isClosed == true else {
            return
        }

        openSessionTask?.cancel()
        openSessionTask = nil
        sessionLifecycleGeneration &+= 1

        do {
            let reopenedSession = try openSessionClosure(bookID)
            try finishOpeningSession(reopenedSession, persistInitialOpen: false)
        } catch {
            handleOpenFailure(error, code: "epub_reopen")
        }
    }

    func handleScenePhaseActiveAsync() {
        guard !isClosedByUser, session == nil || session?.isClosed == true else {
            return
        }
        startAsyncOpen(persistInitialOpen: false, failureCode: "epub_reopen")
    }

    internal func waitForOpenCompletion() async {
        await openSessionTask?.value
    }

    internal func waitForWordCountsCompletion() async {
        await wordCountTask?.value
    }

    private func startAsyncOpen(persistInitialOpen: Bool, failureCode: String) {
        openSessionTask?.cancel()
        sessionLifecycleGeneration &+= 1
        let generation = sessionLifecycleGeneration
        let targetBookID = bookID
        let asyncOpener = openSessionAsyncClosure

        openSessionTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }

            do {
                let openedSession: DecryptedEPUBSession
                if let asyncOpener {
                    openedSession = try await asyncOpener(targetBookID)
                } else {
                    openedSession = try self.openSessionClosure(targetBookID)
                }

                guard !Task.isCancelled,
                      !self.isClosedByUser,
                      self.sessionLifecycleGeneration == generation else {
                    openedSession.close()
                    return
                }

                try self.finishOpeningSession(openedSession, persistInitialOpen: persistInitialOpen)
            } catch {
                guard !Task.isCancelled,
                      !self.isClosedByUser,
                      self.sessionLifecycleGeneration == generation else {
                    return
                }
                self.handleOpenFailure(error, code: failureCode)
            }

            if self.sessionLifecycleGeneration == generation {
                self.openSessionTask = nil
            }
        }
    }

    private func finishOpeningSession(
        _ openedSession: DecryptedEPUBSession,
        persistInitialOpen: Bool
    ) throws {
        guard !openedSession.isClosed, let epubPackage = openedSession.package else {
            openedSession.close()
            throw VaultError.corruptedEPUB
        }
        guard !epubPackage.chapters.isEmpty else {
            openedSession.close()
            throw VaultError.emptyEPUBSpine
        }

        session = openedSession
        chapterCount = epubPackage.chapters.count
        currentChapterIndex = Self.clampedChapterIndex(currentChapterIndex, chapterCount: chapterCount)
        chapterProgressFraction = Self.clampedFraction(chapterProgressFraction)
        hasOpenedSession = true
        errorMessage = nil
        refreshChapterWordCountsIfNeeded()
        if persistInitialOpen {
            persistCurrentBookState(didAdvancePosition: false)
        }
    }

    private func handleOpenFailure(_ error: Error, code: String) {
        wordCountTask?.cancel()
        wordCountTask = nil
        session = nil
        chapterWordCounts = []
        chapterWordCountPrefixSums = []
        wordCountedSession = nil
        errorMessage = Self.localizedMessage(for: error)
        VaultLogger.error("Failed to open decrypted EPUB session", code: code)
    }

    // MARK: - Reading ETA Word Counts

    func refreshChapterWordCountsIfNeeded() {
        guard let session,
              !session.isClosed,
              let epubPackage = session.package else {
            wordCountTask?.cancel()
            wordCountTask = nil
            chapterWordCounts = []
            chapterWordCountPrefixSums = []
            wordCountedSession = nil
            return
        }

        if chapterWordCounts.count == epubPackage.chapters.count {
            if chapterWordCountPrefixSums.count != chapterWordCounts.count + 1 {
                chapterWordCountPrefixSums = ReadingETACalculator.prefixWordCounts(for: chapterWordCounts)
            }
            wordCountedSession = session
            return
        }

        wordCountTask?.cancel()
        let generation = sessionLifecycleGeneration
        let targetSession = session
        let chapters = epubPackage.chapters

        wordCountTask = Task.detached(priority: .utility) { [weak self] in
            var counts: [Int] = []
            counts.reserveCapacity(chapters.count)

            for chapter in chapters {
                guard !Task.isCancelled, !targetSession.isClosed else {
                    return
                }
                if let data = try? targetSession.resourceData(at: chapter.archivePath),
                   let html = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1) {
                    let plainText = BookSearchEngine.extractPlainText(fromHTML: html)
                    counts.append(ReadingETACalculator.wordCount(inPlainText: plainText))
                } else {
                    counts.append(0)
                }
            }

            guard !Task.isCancelled, !targetSession.isClosed else {
                return
            }

            let finalCounts = counts
            let finalPrefixSums = ReadingETACalculator.prefixWordCounts(for: finalCounts)
            await MainActor.run { [weak self] in
                guard let self,
                      self.sessionLifecycleGeneration == generation,
                      self.session === targetSession,
                      !targetSession.isClosed else {
                    return
                }
                self.chapterWordCountPrefixSums = finalPrefixSums
                self.chapterWordCounts = finalCounts
                self.wordCountedSession = targetSession
                self.wordCountTask = nil
            }
        }
    }

    func readingETAEstimate(
        book: Book,
        readingSessions: [ReadingSession]
    ) -> ReadingETAEstimate? {
        guard !chapterWordCounts.isEmpty else {
            return nil
        }
        return ReadingETACalculator.estimateEPUB(
            chapterWordCounts: chapterWordCounts,
            currentChapterIndex: currentChapterIndex,
            chapterProgressFraction: chapterProgressFraction,
            recentSessions: readingSessions,
            book: book,
            prefixWordCounts: chapterWordCountPrefixSums
        )
    }

    // MARK: - Navigation & Pagination

    func goToChapter(
        _ index: Int,
        progressFraction: Double = 0.0,
        startAtEnd: Bool = false,
        persist: Bool = true
    ) {
        onUserActivity?()
        guard chapterCount > 0 else {
            return
        }
        let clampedIndex = Self.clampedChapterIndex(index, chapterCount: chapterCount)
        let clampedProgress = startAtEnd ? 1.0 : Self.clampedFraction(progressFraction)

        currentChapterIndex = clampedIndex
        chapterProgressFraction = clampedProgress
        currentPageInChapter = 0
        totalPagesInChapter = 1
        pendingChapterLoadStartsAtEnd = startAtEnd
        hasUnpersistedStateChanges = true

        if persist {
            persistCurrentBookState(didAdvancePosition: true)
        }
    }

    func recordJumpReturnPoint(
        toChapterIndex destinationChapterIndex: Int,
        progressFraction destinationProgressFraction: Double = 0.0
    ) {
        guard chapterCount > 0 else {
            return
        }
        let clampedDest = Self.clampedChapterIndex(destinationChapterIndex, chapterCount: chapterCount)
        let clampedProgress = Self.clampedFraction(destinationProgressFraction)
        jumpHistory.recordJump(
            from: .epub(
                chapterIndex: currentChapterIndex,
                chapterProgressFraction: chapterProgressFraction,
                chapterTitle: currentChapter?.title
            ),
            to: .epub(
                chapterIndex: clampedDest,
                chapterProgressFraction: clampedProgress
            )
        )
    }

    func recordJump(
        from origin: ReaderJumpOrigin,
        toChapterIndex destinationChapterIndex: Int,
        progressFraction destinationProgressFraction: Double
    ) {
        guard chapterCount > 0 else {
            return
        }
        let clampedDest = Self.clampedChapterIndex(destinationChapterIndex, chapterCount: chapterCount)
        let clampedProgress = Self.clampedFraction(destinationProgressFraction)
        let enrichedOrigin: ReaderJumpOrigin
        if case .epub(let originIndex, let originFraction, nil) = origin,
           let chapters = package?.chapters,
           chapters.indices.contains(originIndex) {
            enrichedOrigin = .epub(
                chapterIndex: originIndex,
                chapterProgressFraction: originFraction,
                chapterTitle: chapters[originIndex].title
            )
        } else {
            enrichedOrigin = origin
        }
        jumpHistory.recordJump(
            from: enrichedOrigin,
            to: .epub(
                chapterIndex: clampedDest,
                chapterProgressFraction: clampedProgress
            )
        )
    }

    func recordSequentialPageTurn() {
        jumpHistory.recordSequentialPageTurn()
    }

    func returnToPreviousJumpPosition() {
        guard let origin = jumpHistory.consumeReturnPoint(),
              case .epub(let chapterIndex, let fraction, _) = origin else {
            return
        }
        isHUDVisible = false
        pendingFragmentJump = nil
        pendingSearchHighlight = nil
        goToChapter(
            chapterIndex,
            progressFraction: fraction,
            startAtEnd: false,
            persist: true
        )
    }

    func dismissJumpReturnPoint() {
        onUserActivity?()
        jumpHistory.clear()
    }

    func goToOutlineDestination(chapterIndex: Int, fragment: String?) {
        guard chapterCount > 0 else {
            return
        }
        let clampedIndex = Self.clampedChapterIndex(chapterIndex, chapterCount: chapterCount)
        let trimmedFragment = fragment?.trimmingCharacters(in: .whitespacesAndNewlines)

        if clampedIndex != currentChapterIndex || trimmedFragment == nil || trimmedFragment?.isEmpty == true {
            recordJumpReturnPoint(toChapterIndex: clampedIndex, progressFraction: 0.0)
        }

        if let trimmedFragment, !trimmedFragment.isEmpty {
            pendingFragmentJump = EPUBFragmentJumpRequest(
                id: UUID(),
                chapterIndex: clampedIndex,
                fragment: trimmedFragment
            )
        } else {
            pendingFragmentJump = nil
        }

        goToChapter(clampedIndex, progressFraction: 0.0, startAtEnd: false, persist: true)
    }

    func jumpToSearchResult(
        chapterIndex: Int,
        occurrenceIndexInChapter: Int,
        query: String
    ) {
        onUserActivity?()
        guard chapterCount > 0 else {
            return
        }
        let clampedIndex = Self.clampedChapterIndex(chapterIndex, chapterCount: chapterCount)
        if clampedIndex != currentChapterIndex {
            recordJumpReturnPoint(toChapterIndex: clampedIndex, progressFraction: 0.0)
        }
        isHUDVisible = false
        pendingSearchHighlight = EPUBSearchHighlightRequest(
            id: UUID(),
            chapterIndex: clampedIndex,
            occurrenceIndexInChapter: max(0, occurrenceIndexInChapter),
            query: query
        )
        if clampedIndex != currentChapterIndex {
            goToChapter(clampedIndex, progressFraction: 0.0, startAtEnd: false, persist: true)
        }
    }

    func clearPendingFragmentJump(id: UUID) {
        if pendingFragmentJump?.id == id {
            pendingFragmentJump = nil
        }
    }

    func clearPendingSearchHighlight(id: UUID) {
        if pendingSearchHighlight?.id == id {
            pendingSearchHighlight = nil
        }
    }

    func currentChapterExcerpt() -> String? {
        guard let session,
              !session.isClosed,
              let chapter = currentChapter,
              let data = try? session.resourceData(at: chapter.archivePath),
              let html = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        let plainText = BookSearchEngine.extractPlainText(fromHTML: html)
        return BookSearchEngine.makeEPUBExcerpt(
            fromPlainText: plainText,
            progressFraction: chapterProgressFraction
        )
    }

    func updateChapterPagination(
        pageIndex: Int,
        pageCount: Int,
        progressFraction: Double,
        persist: Bool = true,
        didAdvancePosition: Bool = true
    ) {
        let safePageCount = max(1, pageCount)
        let clampedPageIndex = min(max(pageIndex, 0), safePageCount - 1)
        let clampedProgress = Self.clampedFraction(progressFraction)

        let didFractionChange = abs(chapterProgressFraction - clampedProgress) > 0.0001
        let didChange = currentPageInChapter != clampedPageIndex
            || totalPagesInChapter != safePageCount
            || didFractionChange
            || pendingChapterLoadStartsAtEnd

        currentPageInChapter = clampedPageIndex
        totalPagesInChapter = safePageCount
        chapterProgressFraction = clampedProgress
        pendingChapterLoadStartsAtEnd = false

        if didFractionChange {
            hasUnpersistedStateChanges = true
        }

        if persist && didChange {
            persistCurrentBookState(didAdvancePosition: didAdvancePosition)
        }
    }

    func seekToGlobalProgress(_ fraction: Double) {
        onUserActivity?()
        guard chapterCount > 0 else {
            return
        }
        let clampedGlobal = Self.clampedFraction(fraction)
        if clampedGlobal >= 1.0 {
            recordJumpReturnPoint(toChapterIndex: chapterCount - 1, progressFraction: 1.0)
            goToChapter(chapterCount - 1, progressFraction: 1.0, startAtEnd: true, persist: true)
            return
        }

        let scaled = clampedGlobal * Double(chapterCount)
        let targetChapter = Self.clampedChapterIndex(Int(floor(scaled + 1e-9)), chapterCount: chapterCount)
        let targetProgress = Self.clampedFraction(scaled - Double(targetChapter))
        recordJumpReturnPoint(toChapterIndex: targetChapter, progressFraction: targetProgress)
        goToChapter(targetChapter, progressFraction: targetProgress, startAtEnd: false, persist: true)
    }

    func goToNextChapter() {
        guard canGoToNextChapter else {
            return
        }
        goToChapter(currentChapterIndex + 1, progressFraction: 0.0, startAtEnd: false, persist: true)
        jumpHistory.recordSequentialPageTurn()
    }

    func goToPreviousChapter(startAtEnd: Bool = true) {
        guard canGoToPreviousChapter else {
            return
        }
        goToChapter(
            currentChapterIndex - 1,
            progressFraction: startAtEnd ? 1.0 : 0.0,
            startAtEnd: startAtEnd,
            persist: true
        )
        jumpHistory.recordSequentialPageTurn()
    }

    // MARK: - HUD & Typography Preferences

    func toggleHUD() {
        onUserActivity?()
        isHUDVisible.toggle()
    }

    func handleDoubleTap() {
        toggleHUD()
    }

    @discardableResult
    func handleEdgeTap(
        zone: PDFTouchZone,
        onPreviousPage: (() -> Void)? = nil,
        onNextPage: (() -> Void)? = nil
    ) -> Bool {
        switch zone {
        case .previousPage:
            onUserActivity?()
            if isHUDVisible {
                isHUDVisible = false
            }
            if let onPreviousPage {
                onPreviousPage()
            } else {
                goToPreviousChapter(startAtEnd: true)
            }
            return true
        case .nextPage:
            onUserActivity?()
            if isHUDVisible {
                isHUDVisible = false
            }
            if let onNextPage {
                onNextPage()
            } else {
                goToNextChapter()
            }
            return true
        case .toggleHUD:
            return false
        }
    }

    func setTheme(_ newTheme: ReadingTheme) {
        onUserActivity?()
        if theme != newTheme {
            hasUnpersistedStateChanges = true
        }
        theme = newTheme
        persistCurrentBookState(didAdvancePosition: false)
        persistCurrentPreferences()
    }

    func setFontFamily(_ newFontFamily: ReaderFontFamily) {
        onUserActivity?()
        fontFamily = newFontFamily
        persistCurrentPreferences()
    }

    func setFontSizePoints(_ newSize: Double) {
        onUserActivity?()
        let clamped = EPUBTypographyLimits.clampFontSize(newSize)
        fontSizePoints = clamped
        committedFontSizePoints = clamped
        persistCurrentPreferences()
    }

    func increaseFontSize() {
        setFontSizePoints(fontSizePoints + EPUBTypographyLimits.fontSizeStepPoints)
    }

    func decreaseFontSize() {
        setFontSizePoints(fontSizePoints - EPUBTypographyLimits.fontSizeStepPoints)
    }

    func setLineSpacing(_ newLineSpacing: ReaderLineSpacing) {
        onUserActivity?()
        lineSpacing = newLineSpacing
        persistCurrentPreferences()
    }

    func setPrefersTwoColumnsInLandscape(_ enabled: Bool) {
        onUserActivity?()
        prefersTwoColumnsInLandscape = enabled
        persistCurrentPreferences()
    }

    func setPinchFontResizeEnabled(_ enabled: Bool) {
        onUserActivity?()
        isPinchFontResizeEnabled = enabled
        EPUBPinchFontResizePolicy.setEnabled(enabled, in: userDefaults)
    }

    func beginPinchFontResize() {
        onUserActivity?()
        isPinchingFontSize = true
        pinchPreviewFontSizePoints = fontSizePoints
    }

    func updatePinchFontResize(to size: Double) {
        onUserActivity?()
        let clamped = EPUBTypographyLimits.clampFontSize(size)
        isPinchingFontSize = true
        fontSizePoints = clamped
        pinchPreviewFontSizePoints = clamped
    }

    func endPinchFontResize() {
        let finalSize = pinchPreviewFontSizePoints ?? fontSizePoints
        isPinchingFontSize = false
        pinchPreviewFontSizePoints = nil
        setFontSizePoints(finalSize)
    }

    func persistReadingState() {
        if hasUnpersistedStateChanges {
            persistCurrentBookState(didAdvancePosition: false)
        }
        flushPendingSavesClosure?()
    }

    // MARK: - Private Helpers

    private func persistCurrentBookState(didAdvancePosition: Bool = false) {
        guard !didDeleteCurrentBook else {
            return
        }
        persistBookStateClosure(
            bookID,
            currentChapterIndex,
            chapterProgressFraction,
            theme,
            nowProvider(),
            didAdvancePosition
        )
        hasUnpersistedStateChanges = false
    }

    private func persistCurrentPreferences() {
        persistPreferencesClosure(
            theme,
            fontFamily,
            fontSizePoints,
            lineSpacing,
            prefersTwoColumnsInLandscape
        )
    }

    private static func clampedChapterIndex(_ index: Int, chapterCount: Int) -> Int {
        guard chapterCount > 0 else {
            return 0
        }
        return min(max(index, 0), chapterCount - 1)
    }

    private static func clampedFraction(_ fraction: Double) -> Double {
        guard fraction.isFinite else {
            return 0.0
        }
        return min(max(fraction, 0.0), 1.0)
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
