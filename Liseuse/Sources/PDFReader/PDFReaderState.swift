import CoreGraphics
import Foundation
import Observation
import PDFKit

struct PDFSearchHighlightRequest: Equatable, Sendable {
    let id: UUID
    let pageIndex: Int
    let matchRangeLocation: Int
    let matchRangeLength: Int
    let query: String
}

@MainActor
@Observable
final class PDFReaderState {
    let bookID: UUID
    var bookTitle: String
    var bookAuthor: String?

    private(set) var session: DecryptedPDFSession?
    private(set) var pageCount: Int
    private(set) var currentPageIndex: Int
    private(set) var outlineItems: [ReaderOutlineItem] = []
    private(set) var jumpHistory = ReaderJumpHistory()

    var theme: ReadingTheme
    var autoCropMargins: Bool
    var transitionStyle: PageTransitionStyle
    var prefersTwoUpInLandscape: Bool

    var isHUDVisible: Bool = false
    var isZoomed: Bool = false
    var zoomScaleRatio: Double = 1.0
    var zoomResetTrigger: Int = 0
    var didDeleteCurrentBook: Bool = false
    var brightness: Double = 0.5
    var isAdjustingBrightness: Bool = false
    var pendingSearchHighlight: PDFSearchHighlightRequest? = nil
    var errorMessage: String? = nil

    let marginCropper = PDFMarginCropper()
    @ObservationIgnored var onUserActivity: (@MainActor () -> Void)? = nil
    @ObservationIgnored var onDirectLeftEdgeTap: (@MainActor () -> Bool)? = nil

    private let openSessionClosure: @MainActor (UUID) throws -> DecryptedPDFSession
    private let openSessionAsyncClosure: (@MainActor (UUID) async throws -> DecryptedPDFSession)?
    private let flushPendingSavesClosure: (@MainActor () -> Void)?
    private let persistBookStateClosure: @MainActor (
        _ bookID: UUID,
        _ pageIndex: Int,
        _ theme: ReadingTheme,
        _ autoCropMargins: Bool,
        _ openedAt: Date,
        _ didAdvancePosition: Bool
    ) -> Void
    private let persistPreferencesClosure: @MainActor (
        _ theme: ReadingTheme,
        _ transitionStyle: PageTransitionStyle,
        _ twoUpInLandscape: Bool
    ) -> Void
    private let nowProvider: @MainActor () -> Date
    @ObservationIgnored private var hasOpenedSession: Bool = false
    @ObservationIgnored private var isClosedByUser: Bool = false
    @ObservationIgnored private var hasUnpersistedStateChanges: Bool = false
    @ObservationIgnored private var lastPersistedPageIndex: Int
    @ObservationIgnored private var pendingScrubOriginPageIndex: Int? = nil
    @ObservationIgnored private var cachedSortedOutlineChapterPageIndices: [Int] = []
    @ObservationIgnored internal private(set) var sessionLifecycleGeneration: UInt64 = 0
    @ObservationIgnored private var openSessionTask: Task<Void, Never>? = nil

    internal var isOpenTaskInFlight: Bool {
        openSessionTask != nil
    }

    var document: PDFDocument? {
        session?.document
    }

    var metrics: PDFReadingMetrics {
        PDFReadingMetrics(currentPageIndex: currentPageIndex, pageCount: pageCount)
    }

    var zoomPercentage: Int {
        guard zoomScaleRatio.isFinite else {
            return 100
        }
        return max(100, Int((zoomScaleRatio * 100.0).rounded()))
    }

    var canGoToPreviousPage: Bool {
        currentPageIndex > 0
    }

    var canGoToNextPage: Bool {
        pageCount > 0 && currentPageIndex < pageCount - 1
    }

    var jumpReturnPoint: ReaderJumpReturnPoint? {
        jumpHistory.returnPoint
    }

    convenience init(
        book: Book,
        store: LibraryStore,
        nowProvider: (@MainActor () -> Date)? = nil
    ) {
        let initialTheme = book.preferredTheme ?? store.readerPreferences.theme
        self.init(
            bookID: book.id,
            bookTitle: book.title,
            bookAuthor: book.author,
            pageCount: book.pageCount,
            initialPageIndex: book.currentPageIndex,
            theme: initialTheme,
            autoCropMargins: book.autoCropMargins,
            transitionStyle: store.readerPreferences.pageTransition,
            prefersTwoUpInLandscape: store.readerPreferences.twoPageSpreadOnPadLandscape,
            openSession: { [weak store] bookID in
                guard let store else {
                    throw VaultError.ioFailure
                }
                return try store.openPDFSession(for: bookID)
            },
            openSessionAsync: { [weak store] bookID in
                guard let store else {
                    throw VaultError.ioFailure
                }
                return try await store.openPDFSessionAsync(for: bookID)
            },
            flushPendingSaves: { [weak store] in
                store?.flushPendingReadingStateSaves()
            },
            persistBookState: { [weak store] bookID, pageIndex, theme, autoCropMargins, openedAt, didAdvancePosition in
                store?.savePDFReadingState(
                    bookID: bookID,
                    currentPageIndex: pageIndex,
                    preferredTheme: theme,
                    autoCropMargins: autoCropMargins,
                    openedAt: openedAt,
                    didAdvancePosition: didAdvancePosition
                )
            },
            persistPreferences: { [weak store] theme, transitionStyle, twoUpInLandscape in
                store?.updateReaderPreferences { preferences in
                    preferences.theme = theme
                    preferences.pageTransition = transitionStyle
                    preferences.twoPageSpreadOnPadLandscape = twoUpInLandscape
                }
            },
            nowProvider: nowProvider
        )
    }

    init(
        bookID: UUID,
        bookTitle: String,
        bookAuthor: String? = nil,
        pageCount: Int,
        initialPageIndex: Int = 0,
        theme: ReadingTheme = .papier,
        autoCropMargins: Bool = false,
        transitionStyle: PageTransitionStyle = .slide,
        prefersTwoUpInLandscape: Bool = true,
        brightness: Double = 0.5,
        openSession: @escaping @MainActor (UUID) throws -> DecryptedPDFSession,
        openSessionAsync: (@MainActor (UUID) async throws -> DecryptedPDFSession)? = nil,
        flushPendingSaves: (@MainActor () -> Void)? = nil,
        persistBookState: @escaping @MainActor (
            _ bookID: UUID,
            _ pageIndex: Int,
            _ theme: ReadingTheme,
            _ autoCropMargins: Bool,
            _ openedAt: Date,
            _ didAdvancePosition: Bool
        ) -> Void,
        persistPreferences: @escaping @MainActor (
            _ theme: ReadingTheme,
            _ transitionStyle: PageTransitionStyle,
            _ twoUpInLandscape: Bool
        ) -> Void,
        nowProvider: (@MainActor () -> Date)? = nil
    ) {
        let safePageCount = max(0, pageCount)
        let clampedInitialPage = Self.clampedPageIndex(initialPageIndex, pageCount: safePageCount)
        self.bookID = bookID
        self.bookTitle = bookTitle
        self.bookAuthor = bookAuthor
        self.pageCount = safePageCount
        self.currentPageIndex = clampedInitialPage
        self.lastPersistedPageIndex = clampedInitialPage
        self.theme = theme
        self.autoCropMargins = autoCropMargins
        self.transitionStyle = transitionStyle
        self.prefersTwoUpInLandscape = prefersTwoUpInLandscape
        self.brightness = brightness.isFinite ? min(max(brightness, 0.0), 1.0) : 0.5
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

    func requestZoomReset() {
        onUserActivity?()
        zoomResetTrigger &+= 1
        isZoomed = false
        zoomScaleRatio = 1.0
    }

    // MARK: - Session Lifecycle

    func open() {
        isClosedByUser = false
        openSessionTask?.cancel()
        openSessionTask = nil
        sessionLifecycleGeneration &+= 1

        if let existingSession = session, !existingSession.isClosed, existingSession.document != nil {
            return
        }

        do {
            let openedSession = try openSessionClosure(bookID)
            guard !openedSession.isClosed, let pdfDocument = openedSession.document else {
                openedSession.close()
                throw VaultError.corruptedPDF
            }
            guard pdfDocument.pageCount > 0 else {
                openedSession.close()
                throw VaultError.emptyPDFPages
            }

            let extractedOutline = PDFOutlineExtractor.extract(from: pdfDocument)
            finishOpeningSession(
                openedSession,
                pageCount: pdfDocument.pageCount,
                outlineItems: extractedOutline,
                persistInitialOpen: true
            )
        } catch {
            handleOpenFailure(error, code: "pdf_open")
        }
    }

    /// Offloads vault decryption, `PDFDocument` opening, and `PDFOutlineExtractor` traversal
    /// off `@MainActor` so opening or resuming large PDFs never stalls the UI thread.
    func openAsync() {
        isClosedByUser = false
        if let existingSession = session, !existingSession.isClosed, existingSession.document != nil {
            return
        }
        startAsyncOpen(persistInitialOpen: true, failureCode: "pdf_open")
    }

    func closeSession() {
        isClosedByUser = true
        sessionLifecycleGeneration &+= 1
        openSessionTask?.cancel()
        openSessionTask = nil

        if !didDeleteCurrentBook && (hasOpenedSession || session != nil) && hasUnpersistedStateChanges {
            persistCurrentBookState(didAdvancePosition: false)
        }
        flushPendingSavesClosure?()
        session?.close()
        session = nil
        outlineItems = []
        cachedSortedOutlineChapterPageIndices = []
        pendingSearchHighlight = nil
        pendingScrubOriginPageIndex = nil
        jumpHistory.clear()
        hasOpenedSession = false
        hasUnpersistedStateChanges = false
        marginCropper.clearCache()
    }

    func handleScenePhaseBackground() {
        sessionLifecycleGeneration &+= 1
        openSessionTask?.cancel()
        openSessionTask = nil
        isZoomed = false
        zoomScaleRatio = 1.0

        if !didDeleteCurrentBook && (hasOpenedSession || session != nil) && hasUnpersistedStateChanges {
            persistCurrentBookState(didAdvancePosition: false)
        }
        flushPendingSavesClosure?()
        session?.close()
        session = nil
        outlineItems = []
        cachedSortedOutlineChapterPageIndices = []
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
            guard !reopenedSession.isClosed, let pdfDocument = reopenedSession.document else {
                reopenedSession.close()
                throw VaultError.corruptedPDF
            }
            guard pdfDocument.pageCount > 0 else {
                reopenedSession.close()
                throw VaultError.emptyPDFPages
            }

            let extractedOutline = PDFOutlineExtractor.extract(from: pdfDocument)
            finishOpeningSession(
                reopenedSession,
                pageCount: pdfDocument.pageCount,
                outlineItems: extractedOutline,
                persistInitialOpen: false
            )
        } catch {
            handleOpenFailure(error, code: "pdf_reopen")
        }
    }

    func handleScenePhaseActiveAsync() {
        guard !isClosedByUser, session == nil || session?.isClosed == true else {
            return
        }
        startAsyncOpen(persistInitialOpen: false, failureCode: "pdf_reopen")
    }

    internal func waitForOpenCompletion() async {
        await openSessionTask?.value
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

            var pendingSession: DecryptedPDFSession? = nil
            do {
                let openedSession: DecryptedPDFSession
                if let asyncOpener {
                    openedSession = try await asyncOpener(targetBookID)
                } else {
                    openedSession = try self.openSessionClosure(targetBookID)
                }
                pendingSession = openedSession

                guard !Task.isCancelled,
                      !self.isClosedByUser,
                      self.sessionLifecycleGeneration == generation else {
                    openedSession.close()
                    pendingSession = nil
                    return
                }

                let extractTask = Task.detached(priority: .userInitiated) {
                    guard !Task.isCancelled else {
                        throw CancellationError()
                    }
                    guard !openedSession.isClosed, let pdfDocument = openedSession.document else {
                        throw VaultError.corruptedPDF
                    }
                    guard pdfDocument.pageCount > 0 else {
                        throw VaultError.emptyPDFPages
                    }
                    let outline = PDFOutlineExtractor.extract(from: pdfDocument)
                    return (pdfDocument.pageCount, outline)
                }

                let (resolvedPageCount, extractedOutline) = try await withTaskCancellationHandler {
                    try await extractTask.value
                } onCancel: {
                    extractTask.cancel()
                }

                guard !Task.isCancelled,
                      !self.isClosedByUser,
                      self.sessionLifecycleGeneration == generation else {
                    openedSession.close()
                    pendingSession = nil
                    return
                }

                pendingSession = nil
                self.finishOpeningSession(
                    openedSession,
                    pageCount: resolvedPageCount,
                    outlineItems: extractedOutline,
                    persistInitialOpen: persistInitialOpen
                )
            } catch {
                pendingSession?.close()
                pendingSession = nil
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
        _ openedSession: DecryptedPDFSession,
        pageCount resolvedPageCount: Int,
        outlineItems extractedOutline: [ReaderOutlineItem],
        persistInitialOpen: Bool
    ) {
        session = openedSession
        pageCount = max(1, resolvedPageCount)
        currentPageIndex = Self.clampedPageIndex(currentPageIndex, pageCount: pageCount)
        if persistInitialOpen {
            lastPersistedPageIndex = currentPageIndex
        }
        outlineItems = extractedOutline
        rebuildCachedOutlineChapterPageIndices()
        hasOpenedSession = true
        errorMessage = nil
        if persistInitialOpen {
            persistCurrentBookState(didAdvancePosition: false)
        }
    }

    private func handleOpenFailure(_ error: Error, code: String) {
        session = nil
        outlineItems = []
        cachedSortedOutlineChapterPageIndices = []
        errorMessage = Self.localizedMessage(for: error)
        VaultLogger.error("Failed to open decrypted PDF session", code: code)
    }

    // MARK: - Navigation & Touch Interactions

    func recordJumpBeforeNavigating(toPageIndex destinationPageIndex: Int) {
        guard pageCount > 0 else {
            return
        }
        let clampedDest = Self.clampedPageIndex(destinationPageIndex, pageCount: pageCount)
        pendingScrubOriginPageIndex = nil
        jumpHistory.recordJump(
            from: .pdf(pageIndex: currentPageIndex),
            to: .pdf(pageIndex: clampedDest)
        )
    }

    func recordSequentialPageTurn() {
        jumpHistory.recordSequentialPageTurn()
    }

    func clearPendingScrubOrigin() {
        pendingScrubOriginPageIndex = nil
    }

    func returnToPreviousJumpPosition() {
        guard let origin = jumpHistory.consumeReturnPoint(),
              case .pdf(let pageIndex) = origin else {
            return
        }
        pendingScrubOriginPageIndex = nil
        isHUDVisible = false
        pendingSearchHighlight = nil
        goToPage(pageIndex, persist: true)
    }

    func dismissJumpReturnPoint() {
        onUserActivity?()
        jumpHistory.clear()
    }

    func goToPage(_ index: Int, persist: Bool = true) {
        onUserActivity?()
        guard pageCount > 0 else {
            return
        }
        let clamped = Self.clampedPageIndex(index, pageCount: pageCount)
        if !persist {
            if pendingScrubOriginPageIndex == nil {
                pendingScrubOriginPageIndex = currentPageIndex
            }
        } else if let scrubOrigin = pendingScrubOriginPageIndex {
            pendingScrubOriginPageIndex = nil
            jumpHistory.recordJump(
                from: .pdf(pageIndex: scrubOrigin),
                to: .pdf(pageIndex: clamped)
            )
        }

        let didChangeCurrentPage = clamped != currentPageIndex
        let didAdvanceFromPersisted = clamped != lastPersistedPageIndex

        if didChangeCurrentPage {
            currentPageIndex = clamped
            hasUnpersistedStateChanges = true
        }

        if persist && (didChangeCurrentPage || didAdvanceFromPersisted) {
            lastPersistedPageIndex = clamped
            persistCurrentBookState(didAdvancePosition: true)
        }
    }

    func jumpToSearchResult(
        pageIndex: Int,
        matchRangeLocation: Int,
        matchRangeLength: Int,
        query: String
    ) {
        onUserActivity?()
        guard pageCount > 0 else {
            return
        }
        let clampedPage = Self.clampedPageIndex(pageIndex, pageCount: pageCount)
        recordJumpBeforeNavigating(toPageIndex: clampedPage)
        goToPage(clampedPage, persist: true)
        isHUDVisible = false
        pendingSearchHighlight = PDFSearchHighlightRequest(
            id: UUID(),
            pageIndex: clampedPage,
            matchRangeLocation: max(0, matchRangeLocation),
            matchRangeLength: max(0, matchRangeLength),
            query: query
        )
    }

    func clearPendingSearchHighlight(id: UUID) {
        if pendingSearchHighlight?.id == id {
            pendingSearchHighlight = nil
        }
    }

    func currentPageExcerpt() -> String? {
        BookSearchEngine.makePDFExcerpt(from: document?.page(at: currentPageIndex)?.string)
    }

    private func rebuildCachedOutlineChapterPageIndices() {
        cachedSortedOutlineChapterPageIndices = ReadingETACalculator.sortedPDFChapterPageIndices(
            from: outlineItems,
            pageCount: pageCount
        )
    }

    func readingETAEstimate(
        book: Book,
        readingSessions: [ReadingSession]
    ) -> ReadingETAEstimate {
        ReadingETACalculator.estimatePDF(
            currentPageIndex: currentPageIndex,
            pageCount: pageCount,
            outlineItems: outlineItems,
            sortedChapterPageIndices: cachedSortedOutlineChapterPageIndices,
            recentSessions: readingSessions,
            book: book
        )
    }

    func commitScrub(toPageIndex index: Int) {
        guard pageCount > 0 else {
            return
        }
        let clamped = Self.clampedPageIndex(index, pageCount: pageCount)
        if pendingScrubOriginPageIndex == nil {
            recordJumpBeforeNavigating(toPageIndex: clamped)
        }
        goToPage(clamped, persist: true)
    }

    func nextPage(step: Int = 1) {
        guard pageCount > 0 else {
            return
        }
        pendingScrubOriginPageIndex = nil
        let safeStep = max(1, step)
        let previousPageIndex = currentPageIndex
        goToPage(currentPageIndex + safeStep)
        if currentPageIndex != previousPageIndex {
            jumpHistory.recordSequentialPageTurn()
        }
    }

    func previousPage(step: Int = 1) {
        guard pageCount > 0 else {
            return
        }
        pendingScrubOriginPageIndex = nil
        let safeStep = max(1, step)
        let previousPageIndex = currentPageIndex
        goToPage(currentPageIndex - safeStep)
        if currentPageIndex != previousPageIndex {
            jumpHistory.recordSequentialPageTurn()
        }
    }

    func handleTap(at x: CGFloat, containerWidth: CGFloat, step: Int = 1) {
        onUserActivity?()
        switch PDFTouchZone.resolveSingleTapAction(
            tapX: x,
            containerWidth: containerWidth,
            isZoomed: isZoomed
        ) {
        case .previousPage:
            if isHUDVisible {
                isHUDVisible = false
            }
            previousPage(step: step)
        case .nextPage:
            if isHUDVisible {
                isHUDVisible = false
            }
            nextPage(step: step)
        case .toggleHUD:
            toggleHUD()
        case .none:
            break
        }
    }

    func handleDoubleTap() {
        if PDFTouchZone.resolveDoubleTapAction() == .toggleHUD {
            toggleHUD()
        }
    }

    // MARK: - HUD & Preferences

    func toggleHUD() {
        onUserActivity?()
        isHUDVisible.toggle()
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

    func toggleAutoCropMargins() {
        onUserActivity?()
        autoCropMargins.toggle()
        hasUnpersistedStateChanges = true
        persistCurrentBookState(didAdvancePosition: false)
    }

    func setTransitionStyle(_ style: PageTransitionStyle) {
        onUserActivity?()
        transitionStyle = style
        persistCurrentPreferences()
    }

    func setPrefersTwoUpInLandscape(_ enabled: Bool) {
        onUserActivity?()
        prefersTwoUpInLandscape = enabled
        persistCurrentPreferences()
    }

    func persistReadingState() {
        if hasUnpersistedStateChanges {
            persistCurrentBookState(didAdvancePosition: false)
        }
        flushPendingSavesClosure?()
    }

    // MARK: - Private Helpers

    private func persistCurrentBookState(didAdvancePosition: Bool) {
        guard !didDeleteCurrentBook else {
            return
        }
        persistBookStateClosure(
            bookID,
            currentPageIndex,
            theme,
            autoCropMargins,
            nowProvider(),
            didAdvancePosition
        )
        hasUnpersistedStateChanges = false
    }

    private func persistCurrentPreferences() {
        persistPreferencesClosure(theme, transitionStyle, prefersTwoUpInLandscape)
    }

    private static func clampedPageIndex(_ index: Int, pageCount: Int) -> Int {
        guard pageCount > 0 else {
            return 0
        }
        return min(max(index, 0), pageCount - 1)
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
