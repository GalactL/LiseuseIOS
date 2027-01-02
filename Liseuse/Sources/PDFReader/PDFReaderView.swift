import PDFKit
import SwiftUI
import UIKit

/// Full-screen immersive Liquid Glass PDF reader view managing decrypted session lifecycle,
/// reading themes, eye protection overlay, left-edge vertical brightness gestures,
/// double-tap floating HUD, pinch-to-zoom reset pill, book actions, and display settings.
struct PDFReaderView: View {
    private let store: LibraryStore
    private let initialBook: Book

    @State private var readerState: PDFReaderState
    @State private var sessionTracker: ReadingSessionTracker
    @State private var isDisplaySettingsPresented: Bool = false
    @State private var activeNavigationTab: ReaderNavigationTab? = nil
    @State private var isSearchPresented: Bool = false
    @State private var actionMenuBook: Book? = nil
    @State private var dictionaryLookupRequest: DictionaryLookupRequest? = nil
    @State private var pdfPageTextCache: [Int: String] = [:]
    @State private var searchCacheGeneration: Int = 0
    @State private var bookmarkFeedbackMessage: String? = nil
    @State private var bookmarkFeedbackShowsViewAction: Bool = false
    @State private var bookmarkToastTask: Task<Void, Never>? = nil
    @State private var isDoubleTapHintVisible: Bool = false
    @State private var doubleTapHintDismissTask: Task<Void, Never>? = nil
    @State private var isDismissing: Bool = false
    @State private var hasEnteredOrientationLock: Bool = false
    @State private var hasEnteredIdleTimer: Bool = false
    @State private var brightnessGestureStart: Double? = nil
    @State private var brightnessDragScreen: UIScreen? = nil
    @GestureState private var isBrightnessDragActive: Bool = false
    @State private var hudBottomBarHeight: CGFloat = 136
    @State private var isHUDScrubbing: Bool = false
    @State private var fallbackReadingPrefs = ReadingDisplayPreferencesStore()
    @State private var fallbackOrientationLock = ReaderOrientationLockController.shared
    @State private var periodicSyncTask: Task<Void, Never>? = nil
    @State private var remoteJumpToastDismissTask: Task<Void, Never>? = nil

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection
    @Environment(ReadingDisplayPreferencesStore.self) private var readingDisplayPrefs: ReadingDisplayPreferencesStore?
    @Environment(ReaderOrientationLockController.self) private var orientationLock: ReaderOrientationLockController?
    @Environment(ReaderIdleTimerController.self) private var idleTimer: ReaderIdleTimerController?
    @Environment(SyncStore.self) private var syncStore: SyncStore?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency

    init(book: Book, store: LibraryStore) {
        self.store = store
        self.initialBook = book
        _readerState = State(initialValue: PDFReaderState(book: book, store: store))
        _sessionTracker = State(initialValue: ReadingSessionTracker(bookID: book.id, store: store))
    }

    private var activeReadingPrefs: ReadingDisplayPreferencesStore {
        readingDisplayPrefs ?? fallbackReadingPrefs
    }

    private var activeOrientationLock: ReaderOrientationLockController {
        orientationLock ?? fallbackOrientationLock
    }

    private var activeIdleTimer: ReaderIdleTimerController {
        idleTimer ?? ReaderIdleTimerController.shared
    }

    private var shouldComputeETA: Bool {
        readerState.isHUDVisible
            || (activeReadingPrefs.isRemainingTimeEnabled
                && (activeReadingPrefs.footerDisplayMode == .chapterTimeRemaining
                    || activeReadingPrefs.footerDisplayMode == .bookTimeRemaining))
    }

    private var currentETA: ReadingETAEstimate? {
        guard shouldComputeETA else {
            return nil
        }
        return readerState.readingETAEstimate(
            book: initialBook,
            readingSessions: store.readingSessions
        )
    }

    private var footerProgressText: String {
        "p. \(readerState.metrics.displayPageNumber) / \(readerState.metrics.pageCount) · \(readerState.metrics.percentageText)"
    }

    private var isCurrentPageBookmarked: Bool {
        store.bookmarkForPDF(
            bookID: readerState.bookID,
            pageIndex: readerState.currentPageIndex
        ) != nil
    }

    private var theme: ReadingTheme {
        readerState.theme
    }

    private var glass: ReaderGlassPalette {
        ReaderGlassPalette.forTheme(theme)
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    private var isScreenshotMode: Bool {
        #if DEBUG
        return ScreenshotLaunchConfiguration.isActive
        #else
        return false
        #endif
    }

    private var hudBottomClearance: CGFloat {
        max(148, hudBottomBarHeight + 16)
    }

    private var zoomResetBottomPadding: CGFloat {
        readerState.isHUDVisible ? hudBottomClearance : 28
    }

    private var zoomedStackOffset: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 76 : 54
    }

    private var footerBottomClearance: CGFloat {
        (activeReadingPrefs.isRemainingTimeEnabled && activeReadingPrefs.footerDisplayMode != .hidden)
            ? (dynamicTypeSize.isAccessibilitySize ? 56 : 48)
            : 32
    }

    private var bookmarkToastBottomPadding: CGFloat {
        if readerState.isHUDVisible {
            return readerState.isZoomed ? (hudBottomClearance + zoomedStackOffset) : hudBottomClearance
        }
        if readerState.isZoomed {
            return 28 + zoomedStackOffset
        }
        return footerBottomClearance
    }

    private var jumpBackBottomPadding: CGFloat {
        if readerState.isHUDVisible {
            return readerState.isZoomed ? (hudBottomClearance + zoomedStackOffset) : hudBottomClearance
        }
        if readerState.isZoomed {
            return 28 + zoomedStackOffset
        }
        return (activeReadingPrefs.isRemainingTimeEnabled && activeReadingPrefs.footerDisplayMode != .hidden)
            ? (dynamicTypeSize.isAccessibilitySize ? 56 : 46)
            : 28
    }

    var body: some View {
        GeometryReader { geometry in
            let isLandscape = geometry.size.width > geometry.size.height
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            let spreadMode = PDFSpreadMode.effectiveMode(
                prefersTwoUpInLandscape: readerState.prefersTwoUpInLandscape,
                isPad: isPad,
                isLandscape: isLandscape
            )
            let eta = currentETA

            ZStack {
                theme.backgroundColor
                    .ignoresSafeArea()

                if readerState.document != nil {
                    PDFPageCanvasView(
                        state: readerState,
                        spreadMode: spreadMode,
                        onRequestDictionaryLookup: { term in
                            registerUserActivity()
                            dictionaryLookupRequest = DictionaryLookupRequest(term: term)
                        }
                    )
                        .pdfReadingThemeEffect(theme)
                        .ignoresSafeArea()

                    leftEdgeBrightnessStrip(
                        containerSize: geometry.size,
                        spreadMode: spreadMode
                    )
                } else if let errorMessage = readerState.errorMessage {
                    errorFallbackView(message: errorMessage)
                } else if !isDismissing {
                    loadingView
                }

                if readerState.isAdjustingBrightness {
                    PDFBrightnessIndicatorPillView(readerState: readerState, glass: glass)
                        .transition(.opacity)
                }

                if isDoubleTapHintVisible && !readerState.isHUDVisible {
                    VStack(spacing: 0) {
                        ReaderCenterTapHintPill(glass: glass)
                            .padding(.top, 16)
                            .padding(.horizontal, 20)
                        Spacer(minLength: 0)
                    }
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }

                if readerState.document != nil {
                    VStack {
                        Spacer(minLength: 0)
                        ReaderDiscreteFooterBar(
                            preferences: activeReadingPrefs,
                            estimate: eta,
                            progressText: footerProgressText,
                            leadingProgressLabel: "p. \(readerState.metrics.displayPageNumber) / \(readerState.metrics.pageCount)",
                            trailingProgressMetric: readerState.metrics.percentageText,
                            textColor: glass.textPrimary,
                            isHUDVisible: readerState.isHUDVisible || readerState.isZoomed,
                            onCycleTap: {
                                registerUserActivity()
                            }
                        )
                        .padding(.bottom, 6)
                    }
                }

                if readerState.isHUDVisible {
                    PDFReaderHUDView(
                        state: readerState,
                        onClose: closeReader,
                        onOpenDisplaySettings: {
                            registerUserActivity()
                            dismissBookmarkToast()
                            isDisplaySettingsPresented = true
                        },
                        isCurrentPageBookmarked: isCurrentPageBookmarked,
                        onToggleBookmark: handleToggleBookmark,
                        onOpenBookmarks: {
                            registerUserActivity()
                            dismissBookmarkToast()
                            activeNavigationTab = .bookmarks
                        },
                        onOpenOutline: {
                            registerUserActivity()
                            dismissBookmarkToast()
                            activeNavigationTab = .outline
                        },
                        onOpenSearch: {
                            registerUserActivity()
                            dismissBookmarkToast()
                            isSearchPresented = true
                        },
                        onOpenBookActions: {
                            registerUserActivity()
                            dismissBookmarkToast()
                            if let liveBook = store.books.first(where: { $0.id == readerState.bookID }) {
                                actionMenuBook = liveBook
                            }
                        },
                        remainingTimeText: activeReadingPrefs.hudRemainingTimeText(estimate: eta),
                        onBottomBarHeightChange: { newHeight in
                            if newHeight.isFinite && newHeight > 0 && abs(newHeight - hudBottomBarHeight) > 0.5 {
                                hudBottomBarHeight = newHeight
                            }
                        },
                        onScrubbingChanged: { scrubbing in
                            if isHUDScrubbing != scrubbing {
                                isHUDScrubbing = scrubbing
                            }
                        }
                    )
                    .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity)
                    .transition(.opacity)
                }

                if readerState.isZoomed && readerState.document != nil {
                    VStack {
                        Spacer(minLength: 0)
                        PDFZoomResetPillView(
                            readerState: readerState,
                            glass: glass,
                            onReset: {
                                registerUserActivity()
                                readerState.requestZoomReset()
                            }
                        )
                        .padding(.bottom, zoomResetBottomPadding)
                    }
                    .opacity(isHUDScrubbing ? 0 : 1)
                    .allowsHitTesting(!isHUDScrubbing)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }

                if let jumpReturnPoint = readerState.jumpReturnPoint,
                   readerState.document != nil,
                   bookmarkFeedbackMessage == nil {
                    VStack {
                        Spacer(minLength: 0)
                        jumpBackPill(jumpReturnPoint)
                            .padding(.bottom, jumpBackBottomPadding)
                    }
                    .opacity(isHUDScrubbing ? 0 : 1)
                    .allowsHitTesting(!isHUDScrubbing)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }

                if let feedbackMessage = bookmarkFeedbackMessage {
                    VStack {
                        Spacer(minLength: 0)
                        bookmarkFeedbackToast(message: feedbackMessage)
                            .padding(.bottom, bookmarkToastBottomPadding)
                    }
                    .opacity(isHUDScrubbing ? 0 : 1)
                    .allowsHitTesting(!isHUDScrubbing)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }

                if let conflict = store.readingConflicts[readerState.bookID],
                   readerState.document != nil {
                    VStack {
                        SyncProgressConflictBanner(
                            conflict: conflict,
                            bookFormat: .pdf,
                            glass: glass,
                            onChooseLocal: {
                                resolveSyncConflict(chooseRemote: false)
                            },
                            onChooseRemote: {
                                resolveSyncConflict(chooseRemote: true)
                            }
                        )
                        .padding(.top, readerState.isHUDVisible ? 74 : 18)
                        Spacer(minLength: 0)
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                } else if let pendingRevert = store.pendingRemoteJumpReverts[readerState.bookID],
                          readerState.document != nil {
                    VStack {
                        SyncRemoteJumpRevertToast(
                            revert: pendingRevert,
                            glass: glass,
                            onRevert: {
                                revertSyncRemoteJump()
                            },
                            onDismiss: {
                                dismissSyncRemoteJumpToast()
                            }
                        )
                        .padding(.top, readerState.isHUDVisible ? 74 : 18)
                        Spacer(minLength: 0)
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: readerState.isAdjustingBrightness)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isDoubleTapHintVisible)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: readerState.isZoomed)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: readerState.isHUDVisible)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: isHUDScrubbing)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: readerState.jumpReturnPoint)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: bookmarkFeedbackMessage)
        }
        .eyeProtectionOverlay(eyeProtection, isDarkSurface: theme == .nuit)
        .statusBarHidden(!readerState.isHUDVisible)
        .persistentSystemOverlays(readerState.isHUDVisible ? .automatic : .hidden)
        .preferredColorScheme(glass.colorScheme)
        .bookActionsHost(
            presentedBook: $actionMenuBook,
            store: store,
            mode: .reader,
            readerTheme: readerState.theme,
            onDidRename: { updatedBook in
                readerState.syncMetadata(from: updatedBook)
            },
            onDidDelete: {
                readerState.didDeleteCurrentBook = true
                isDismissing = true
                exitOrientationLockIfNeeded()
                exitIdleTimerIfNeeded()
                endBrightnessDragAdjustment()
                dismissBookmarkToast()
                dismissDoubleTapHint()
                searchCacheGeneration &+= 1
                pdfPageTextCache.removeAll()
                readerState.onUserActivity = nil
                readerState.closeSession()
                dismiss()
            }
        )
        .sheet(isPresented: $isDisplaySettingsPresented) {
            applyingAppearanceEnvironment {
                PDFDisplaySettingsSheet(state: readerState)
                    .environment(activeReadingPrefs)
                    .environment(activeOrientationLock)
                    .eyeProtectionOverlay(eyeProtection, isDarkSurface: theme == .nuit)
            }
            .presentationDetents([.fraction(0.68), .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $dictionaryLookupRequest) { request in
            applyingAppearanceEnvironment {
                OfflineDictionarySheet(
                    term: request.term,
                    theme: readerState.theme
                )
            }
        }
        .sheet(item: $activeNavigationTab) { tab in
            applyingAppearanceEnvironment {
                ReaderNavigationSheet(
                    theme: readerState.theme,
                    bookFormat: .pdf,
                    initialTab: tab,
                    outlineItems: readerState.outlineItems,
                    bookmarks: store.bookmarks(for: readerState.bookID),
                    currentPDFPageIndex: readerState.currentPageIndex,
                    currentEPUBChapterIndex: nil,
                    onSelectOutline: { destination in
                        if case .pdfPage(let pageIndex) = destination {
                            registerUserActivity()
                            readerState.isHUDVisible = false
                            readerState.recordJumpBeforeNavigating(toPageIndex: pageIndex)
                            readerState.goToPage(pageIndex, persist: true)
                        }
                    },
                    onSelectBookmark: { bookmark in
                        registerUserActivity()
                        readerState.isHUDVisible = false
                        readerState.recordJumpBeforeNavigating(toPageIndex: bookmark.pageIndex)
                        readerState.goToPage(bookmark.pageIndex, persist: true)
                    },
                    onDeleteBookmark: { bookmarkID in
                        registerUserActivity()
                        store.deleteBookmark(id: bookmarkID)
                    },
                    appliesEyeProtectionOverlay: false
                )
                .eyeProtectionOverlay(eyeProtection, isDarkSurface: theme == .nuit)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isSearchPresented) {
            applyingAppearanceEnvironment {
                BookSearchSheet(
                    theme: readerState.theme,
                    performSearch: { query in
                        registerUserActivity()
                        let gen = searchCacheGeneration
                        let totalPages = readerState.pageCount
                        let state = readerState
                        let cacheBox = PDFPageTextCacheBox(pages: pdfPageTextCache)
                        let found = try await BookSearchEngine.searchPDF(
                            pageCount: totalPages,
                            query: query,
                            pageTextProvider: { pageIndex in
                                await MainActor.run {
                                    if let cached = cacheBox.pages[pageIndex] {
                                        return cached
                                    }
                                    guard let text = state.document?.page(at: pageIndex)?.string else {
                                        return nil
                                    }
                                    cacheBox.pages[pageIndex] = text
                                    return text
                                }
                            }
                        )
                        if !isDismissing && scenePhase == .active && searchCacheGeneration == gen {
                            pdfPageTextCache = cacheBox.pages
                        }
                        return found
                    },
                    onSelectResult: { result in
                        if case .pdf(let pageIndex, let matchLocation, let matchLength) = result.target {
                            registerUserActivity()
                            readerState.jumpToSearchResult(
                                pageIndex: pageIndex,
                                matchRangeLocation: matchLocation,
                                matchRangeLength: matchLength,
                                query: result.matchedText
                            )
                        }
                    },
                    appliesEyeProtectionOverlay: false
                )
                .eyeProtectionOverlay(eyeProtection, isDarkSurface: theme == .nuit)
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: readerState.document != nil) { _, isLoaded in
            if isLoaded {
                maybeShowDoubleTapHint()
            }
        }
        .onChange(of: readerState.isHUDVisible) { _, isHUDVisible in
            if isHUDVisible {
                dismissDoubleTapHint()
            } else if isHUDScrubbing {
                isHUDScrubbing = false
            }
            if !isDismissing {
                activeIdleTimer.registerActivity()
            }
        }
        .onChange(of: isBrightnessDragActive) { _, isActive in
            if !isActive && (readerState.isAdjustingBrightness || brightnessGestureStart != nil || brightnessDragScreen != nil) {
                endBrightnessDragAdjustment()
            }
        }
        .onChange(of: store.pendingRemoteJumpReverts[readerState.bookID]) { _, newRevert in
            guard !isDismissing else {
                return
            }
            guard newRevert != nil else {
                remoteJumpToastDismissTask?.cancel()
                remoteJumpToastDismissTask = nil
                return
            }
            if let updatedBook = store.books.first(where: { $0.id == readerState.bookID }) {
                readerState.goToPage(updatedBook.currentPageIndex, persist: false)
                readerState.clearPendingScrubOrigin()
            }
            scheduleRemoteJumpToastAutoDismissIfNeeded()
        }
        .onAppear {
            isDismissing = false
            enterOrientationLockIfNeeded()
            enterIdleTimerIfNeeded()
            if let screen = activeScreen() {
                readerState.brightness = Double(screen.brightness)
            }
            let tracker = sessionTracker
            let controller = activeIdleTimer
            readerState.onUserActivity = { [weak tracker, weak controller] in
                tracker?.registerActivity()
                controller?.registerActivity()
            }
            readerState.openAsync()
            sessionTracker.start()
            startPeriodicReaderSyncIfNeeded()
            scheduleRemoteJumpToastAutoDismissIfNeeded()
            if readerState.document != nil {
                maybeShowDoubleTapHint()
            }
        }
        .onDisappear {
            isDismissing = true
            periodicSyncTask?.cancel()
            periodicSyncTask = nil
            remoteJumpToastDismissTask?.cancel()
            remoteJumpToastDismissTask = nil
            exitOrientationLockIfNeeded()
            exitIdleTimerIfNeeded()
            endBrightnessDragAdjustment()
            dismissBookmarkToast()
            dismissDoubleTapHint()
            searchCacheGeneration &+= 1
            pdfPageTextCache.removeAll()
            readerState.onUserActivity = nil
            if !readerState.didDeleteCurrentBook {
                sessionTracker.stopAndFlush()
                readerState.closeSession()
                store.flushPendingReadingStateSaves()
                syncStore?.triggerAutomaticSync()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            searchCacheGeneration &+= 1
            pdfPageTextCache.removeAll()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .inactive:
                endBrightnessDragAdjustment()
                activeIdleTimer.handleScenePhaseInactiveOrBackground()
                if !readerState.didDeleteCurrentBook {
                    sessionTracker.handleScenePhaseInactiveOrBackground()
                    readerState.persistReadingState()
                }
            case .background:
                endBrightnessDragAdjustment()
                dismissDoubleTapHint()
                activeIdleTimer.handleScenePhaseInactiveOrBackground()
                searchCacheGeneration &+= 1
                pdfPageTextCache.removeAll()
                if !readerState.didDeleteCurrentBook {
                    sessionTracker.handleScenePhaseInactiveOrBackground()
                }
                readerState.handleScenePhaseBackground()
            case .active:
                if !isDismissing && !readerState.didDeleteCurrentBook {
                    readerState.handleScenePhaseActiveAsync()
                    sessionTracker.handleScenePhaseActive()
                    activeIdleTimer.handleScenePhaseActive()
                }
            @unknown default:
                break
            }
        }
    }

    @ViewBuilder
    private func applyingAppearanceEnvironment<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if let appearanceStore {
            content()
                .environment(appearanceStore)
        } else {
            content()
        }
    }

    // MARK: - Left-Edge Brightness Gesture

    private func leftEdgeBrightnessStrip(
        containerSize: CGSize,
        spreadMode: PDFSpreadMode
    ) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: PDFBrightnessGesture.leftEdgeWidth)
                .contentShape(Rectangle())
                .onTapGesture {
                    handleLeftEdgeTap(spreadMode: spreadMode)
                }
                .gesture(
                    DragGesture(minimumDistance: 10, coordinateSpace: .local)
                        .updating($isBrightnessDragActive) { _, active, _ in
                            active = true
                        }
                        .onChanged { value in
                            handleBrightnessDragChanged(
                                value: value,
                                containerHeight: containerSize.height
                            )
                        }
                        .onEnded { value in
                            handleBrightnessDragEnded(
                                value: value,
                                spreadMode: spreadMode
                            )
                        }
                )
                .padding(.vertical, readerState.isHUDVisible ? 88 : 20)
                .accessibilityHidden(true)

            Spacer(minLength: 0)
        }
    }

    private func handleLeftEdgeTap(spreadMode: PDFSpreadMode) {
        guard !readerState.isZoomed else {
            return
        }
        if let handled = readerState.onDirectLeftEdgeTap?(), handled {
            return
        }
        if readerState.isHUDVisible {
            readerState.isHUDVisible = false
        }
        let step = spreadMode == .twoUp ? 2 : 1
        readerState.previousPage(step: step)
    }

    private func handleBrightnessDragChanged(
        value: DragGesture.Value,
        containerHeight: CGFloat
    ) {
        let absWidth = abs(value.translation.width)
        let absHeight = abs(value.translation.height)

        if !readerState.isAdjustingBrightness {
            guard PDFBrightnessGesture.isWithinLeftEdge(startX: value.startLocation.x),
                  absHeight > absWidth * 1.2 else {
                return
            }
            let screen = activeScreen()
            brightnessDragScreen = screen
            let currentBrightness = screen.map { Double($0.brightness) } ?? readerState.brightness
            brightnessGestureStart = currentBrightness
            readerState.brightness = currentBrightness
            readerState.isAdjustingBrightness = true
        }

        guard readerState.isAdjustingBrightness else {
            return
        }

        activeIdleTimer.registerActivity()
        let startBrightness = brightnessGestureStart ?? readerState.brightness
        let trackHeight = max(containerHeight * 0.65, 220)
        let updated = PDFBrightnessGesture.updatedBrightness(
            startingAt: startBrightness,
            verticalDelta: value.translation.height,
            trackHeight: trackHeight
        )
        if abs(readerState.brightness - updated) >= 0.004
            || (updated == 0.0 && readerState.brightness != 0.0)
            || (updated == 1.0 && readerState.brightness != 1.0) {
            readerState.brightness = updated
        }
        brightnessDragScreen?.brightness = CGFloat(updated)
    }

    private func handleBrightnessDragEnded(
        value: DragGesture.Value,
        spreadMode: PDFSpreadMode
    ) {
        if readerState.isAdjustingBrightness {
            activeIdleTimer.registerActivity()
            endBrightnessDragAdjustment()
            return
        }

        let absWidth = abs(value.translation.width)
        let absHeight = abs(value.translation.height)
        if !readerState.isZoomed,
           value.translation.width > 36,
           absWidth > absHeight * 1.25 {
            handleLeftEdgeTap(spreadMode: spreadMode)
        }
    }

    private func endBrightnessDragAdjustment() {
        if readerState.isAdjustingBrightness {
            readerState.isAdjustingBrightness = false
        }
        brightnessGestureStart = nil
        brightnessDragScreen = nil
    }

    // MARK: - Floating Liquid Glass Indicators

    private func jumpBackPill(_ returnPoint: ReaderJumpReturnPoint) -> some View {
        HStack(spacing: 4) {
            Button {
                registerUserActivity()
                readerState.returnToPreviousJumpPosition()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(glass.accentText)
                        .accessibilityHidden(true)

                    Text(returnPoint.buttonLabel)
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(glass.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(returnPoint.accessibilityLabel)

            Divider()
                .frame(height: 16)
                .overlay(glass.hairline)
                .accessibilityHidden(true)

            Button {
                registerUserActivity()
                readerState.dismissJumpReturnPoint()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(glass.textSecondary)
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Ignorer le retour")
        }
        .padding(.trailing, 4)
        .readerGlassCapsule(.hud, palette: glass)
        .padding(.horizontal, 16)
    }

    // MARK: - Loading & Error Fallbacks

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(glass.accentFill)
            Text("Ouverture du document…")
                .font(.subheadline)
                .foregroundStyle(glass.textSecondary)
        }
        .padding(24)
    }

    private func errorFallbackView(message: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2)
                .foregroundStyle(glass.textPrimary)
                .accessibilityHidden(true)

            Text("Impossible d'ouvrir ce PDF")
                .font(.system(.title3, design: .serif).weight(.medium))
                .foregroundStyle(glass.textPrimary)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(glass.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button {
                    readerState.openAsync()
                } label: {
                    Text("Réessayer")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(glass.accentButtonText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                                .fill(glass.accentButtonBg)
                        )
                        .overlay {
                            if !isReducedGlass {
                                RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [
                                                Color.white.opacity(glass.isDark ? 0.34 : 0.48),
                                                Color.white.opacity(0.08)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 0.9
                                    )
                                    .allowsHitTesting(false)
                            }
                        }
                }
                .buttonStyle(.plain)

                Button(action: closeReader) {
                    Text("Fermer")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                                .fill(isReducedGlass ? glass.reducedTransparencyBg : glass.cardTint)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: LiquidGlassRadii.innerRow, style: .continuous)
                                .strokeBorder(glass.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(22)
        .readerGlassSurface(.sheet, cornerRadius: LiquidGlassRadii.sheet, palette: glass)
        .padding(.horizontal, 24)
        .frame(maxWidth: 460)
    }

    // MARK: - Bookmark Feedback & Helpers

    private func handleToggleBookmark() {
        registerUserActivity()
        let saved = store.togglePDFBookmark(
            bookID: readerState.bookID,
            pageIndex: readerState.currentPageIndex,
            excerpt: readerState.currentPageExcerpt()
        )
        showBookmarkFeedback(added: saved != nil)
    }

    private func showBookmarkFeedback(added: Bool) {
        bookmarkToastTask?.cancel()
        let message = added ? "Marque-page ajouté" : "Marque-page retiré"
        bookmarkFeedbackMessage = message
        bookmarkFeedbackShowsViewAction = added
        UIAccessibility.post(notification: .announcement, argument: message)

        let durationNanos: UInt64 = UIAccessibility.isVoiceOverRunning ? 4_000_000_000 : 2_500_000_000
        bookmarkToastTask = Task {
            try? await Task.sleep(nanoseconds: durationNanos)
            guard !Task.isCancelled else {
                return
            }
            bookmarkFeedbackMessage = nil
            bookmarkFeedbackShowsViewAction = false
            bookmarkToastTask = nil
        }
    }

    private func dismissBookmarkToast() {
        bookmarkToastTask?.cancel()
        bookmarkToastTask = nil
        bookmarkFeedbackMessage = nil
        bookmarkFeedbackShowsViewAction = false
    }

    private func maybeShowDoubleTapHint() {
        guard !isDismissing,
              readerState.document != nil,
              activeReadingPrefs.shouldShowDoubleTapHint(
                  isScreenshotMode: isScreenshotMode,
                  isHUDVisible: readerState.isHUDVisible
              ) else {
            return
        }
        activeReadingPrefs.markDoubleTapHintSeen()
        isDoubleTapHintVisible = true
        doubleTapHintDismissTask?.cancel()
        doubleTapHintDismissTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else {
                return
            }
            isDoubleTapHintVisible = false
            doubleTapHintDismissTask = nil
        }
    }

    private func dismissDoubleTapHint() {
        doubleTapHintDismissTask?.cancel()
        doubleTapHintDismissTask = nil
        isDoubleTapHintVisible = false
    }

    private func bookmarkFeedbackToast(message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: bookmarkFeedbackShowsViewAction ? "bookmark.fill" : "bookmark.slash")
                .font(.caption.weight(.semibold))
                .foregroundStyle(bookmarkFeedbackShowsViewAction ? glass.bookmarkAccent : glass.textSecondary)
                .accessibilityHidden(true)

            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(glass.textPrimary)

            if bookmarkFeedbackShowsViewAction {
                Button {
                    registerUserActivity()
                    dismissBookmarkToast()
                    activeNavigationTab = .bookmarks
                } label: {
                    Text("Voir")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(glass.accentButtonText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(glass.accentButtonBg)
                        )
                        .overlay {
                            if !isReducedGlass {
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [
                                                Color.white.opacity(glass.isDark ? 0.34 : 0.48),
                                                Color.white.opacity(0.08)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 0.9
                                    )
                                    .allowsHitTesting(false)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Voir les marque-pages")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .readerGlassCapsule(.hud, palette: glass)
        .padding(.horizontal, 20)
    }

    private func enterOrientationLockIfNeeded() {
        guard !hasEnteredOrientationLock else {
            return
        }
        hasEnteredOrientationLock = true
        activeOrientationLock.enterReader()
    }

    private func exitOrientationLockIfNeeded() {
        guard hasEnteredOrientationLock else {
            return
        }
        hasEnteredOrientationLock = false
        activeOrientationLock.exitReader()
    }

    private func enterIdleTimerIfNeeded() {
        guard !hasEnteredIdleTimer else {
            return
        }
        hasEnteredIdleTimer = true
        activeIdleTimer.enterReader(isSceneActive: scenePhase == .active)
    }

    private func exitIdleTimerIfNeeded() {
        guard hasEnteredIdleTimer else {
            return
        }
        hasEnteredIdleTimer = false
        activeIdleTimer.exitReader()
    }

    private func registerUserActivity() {
        sessionTracker.registerActivity()
        activeIdleTimer.registerActivity()
    }

    private func closeReader() {
        isDismissing = true
        periodicSyncTask?.cancel()
        periodicSyncTask = nil
        remoteJumpToastDismissTask?.cancel()
        remoteJumpToastDismissTask = nil
        exitOrientationLockIfNeeded()
        exitIdleTimerIfNeeded()
        endBrightnessDragAdjustment()
        dismissBookmarkToast()
        dismissDoubleTapHint()
        searchCacheGeneration &+= 1
        pdfPageTextCache.removeAll()
        readerState.onUserActivity = nil
        if !readerState.didDeleteCurrentBook {
            sessionTracker.stopAndFlush()
            readerState.closeSession()
            store.flushPendingReadingStateSaves()
            syncStore?.triggerAutomaticSync()
        }
        dismiss()
    }

    private func startPeriodicReaderSyncIfNeeded() {
        periodicSyncTask?.cancel()
        guard let syncStore, syncStore.isConfigured else {
            return
        }
        periodicSyncTask = Task { @MainActor in
            let intervalNanos = UInt64(SyncStore.defaultPeriodicReaderSyncIntervalSeconds * 1_000_000_000)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalNanos)
                guard !Task.isCancelled, !isDismissing, scenePhase == .active else {
                    continue
                }
                store.flushPendingReadingStateSaves()
                await syncStore.syncNow()
            }
        }
    }

    private func scheduleRemoteJumpToastAutoDismissIfNeeded() {
        remoteJumpToastDismissTask?.cancel()
        guard store.pendingRemoteJumpReverts[readerState.bookID] != nil else {
            return
        }
        remoteJumpToastDismissTask = Task { @MainActor in
            let nanos: UInt64 = UIAccessibility.isVoiceOverRunning ? 12_000_000_000 : 8_000_000_000
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else {
                return
            }
            dismissSyncRemoteJumpToast()
        }
    }

    private func revertSyncRemoteJump() {
        remoteJumpToastDismissTask?.cancel()
        remoteJumpToastDismissTask = nil
        registerUserActivity()
        if let updatedBook = syncStore?.revertRemoteJump(for: readerState.bookID) {
            readerState.goToPage(updatedBook.currentPageIndex, persist: false)
            readerState.clearPendingScrubOrigin()
        } else {
            store.pendingRemoteJumpReverts.removeValue(forKey: readerState.bookID)
        }
    }

    private func dismissSyncRemoteJumpToast() {
        remoteJumpToastDismissTask?.cancel()
        remoteJumpToastDismissTask = nil
        if let syncStore {
            syncStore.dismissRemoteJumpRevert(for: readerState.bookID)
        } else {
            store.pendingRemoteJumpReverts.removeValue(forKey: readerState.bookID)
        }
    }

    private func resolveSyncConflict(chooseRemote: Bool) {
        registerUserActivity()
        if let updatedBook = syncStore?.resolveConflict(for: readerState.bookID, chooseRemote: chooseRemote) {
            readerState.goToPage(updatedBook.currentPageIndex, persist: false)
            readerState.clearPendingScrubOrigin()
        } else {
            store.readingConflicts.removeValue(forKey: readerState.bookID)
        }
    }

    private func activeScreen() -> UIScreen? {
        let windowScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        return windowScenes.first(where: { $0.activationState == .foregroundActive })?.screen
            ?? windowScenes.first?.screen
    }
}

private struct PDFZoomResetPillView: View {
    let readerState: PDFReaderState
    let glass: ReaderGlassPalette
    let onReset: () -> Void

    var body: some View {
        let zoomPercentage = readerState.zoomPercentage
        Button(action: onReset) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(glass.accentText)
                    .accessibilityHidden(true)

                Text("\(zoomPercentage) %")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(glass.textPrimary)

                Text("·")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(glass.textSecondary)
                    .accessibilityHidden(true)

                Text("Réinitialiser")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(glass.accentText)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 40)
            .readerGlassCapsule(.hud, palette: glass)
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Zoom \(zoomPercentage) pour cent, réinitialiser le zoom")
    }
}

private struct PDFBrightnessIndicatorPillView: View {
    let readerState: PDFReaderState
    let glass: ReaderGlassPalette

    var body: some View {
        let clampedBrightness = min(max(readerState.brightness, 0.0), 1.0)
        let percentage = Int((clampedBrightness * 100.0).rounded())

        HStack(spacing: 10) {
            Image(systemName: "sun.max.fill")
                .font(.subheadline)
                .foregroundStyle(glass.accentText)

            ProgressView(value: clampedBrightness)
                .tint(glass.accentFill)
                .frame(width: 96)

            Text("\(percentage) %")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(glass.textPrimary)
                .frame(minWidth: 36, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .readerGlassCapsule(.hud, palette: glass)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Luminosité \(percentage) pour cent")
    }
}

@MainActor
private final class PDFPageTextCacheBox {
    var pages: [Int: String]

    init(pages: [Int: String]) {
        self.pages = pages
    }
}
