import SwiftUI
import UIKit

/// Full-screen immersive EPUB reader managing in-memory decrypted session
/// lifecycle (purge on background, transparent reopen on foreground), reading themes,
/// typography customization, two-finger pinch font resize, left-edge brightness gesture,
/// Eye Protection overlay, Book Actions host, and floating iOS Liquid Glass HUD.
struct EPUBReaderView: View {
    private let store: LibraryStore
    private let initialBook: Book

    @State private var readerState: EPUBReaderState
    @State private var sessionTracker: ReadingSessionTracker
    @State private var isTypographySettingsPresented: Bool = false
    @State private var activeNavigationTab: ReaderNavigationTab? = nil
    @State private var isSearchPresented: Bool = false
    @State private var actionMenuBook: Book? = nil
    @State private var epubSearchTextCache: [Int: String] = [:]
    @State private var searchCacheGeneration: Int = 0
    @State private var bookmarkFeedbackMessage: String? = nil
    @State private var bookmarkFeedbackShowsViewAction: Bool = false
    @State private var bookmarkToastTask: Task<Void, Never>? = nil
    @State private var isPinchPillVisible: Bool = false
    @State private var pinchPillFallbackSize: Double = ReaderPreferences.default.fontSizePoints
    @State private var pinchPillDismissTask: Task<Void, Never>? = nil
    @State private var isDoubleTapHintVisible: Bool = false
    @State private var doubleTapHintDismissTask: Task<Void, Never>? = nil
    @State private var isDismissing: Bool = false
    @State private var brightnessGestureStart: Double? = nil
    @State private var brightnessDragScreen: UIScreen? = nil
    @GestureState private var isBrightnessDragActive: Bool = false
    @State private var previousPageTrigger: Int = 0
    @State private var hudBottomBarHeight: CGFloat = 100
    @State private var isHUDScrubbing: Bool = false
    @State private var fallbackReadingPrefs: ReadingDisplayPreferencesStore
    @State private var dictionaryLookupRequest: DictionaryLookupRequest? = nil
    @State private var hasEnteredOrientationLock: Bool = false
    @State private var hasEnteredIdleTimer: Bool = false
    @State private var periodicSyncTask: Task<Void, Never>? = nil
    @State private var remoteJumpToastDismissTask: Task<Void, Never>? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?
    @Environment(ReadingDisplayPreferencesStore.self) private var readingDisplayPrefs: ReadingDisplayPreferencesStore?
    @Environment(ReaderOrientationLockController.self) private var orientationLock: ReaderOrientationLockController?
    @Environment(ReaderIdleTimerController.self) private var idleTimer: ReaderIdleTimerController?
    @Environment(SyncStore.self) private var syncStore: SyncStore?

    init(book: Book, store: LibraryStore) {
        self.store = store
        self.initialBook = book
        _readerState = State(initialValue: EPUBReaderState(book: book, store: store))
        _sessionTracker = State(initialValue: ReadingSessionTracker(bookID: book.id, store: store))
        _fallbackReadingPrefs = State(initialValue: ReadingDisplayPreferencesStore())
    }

    private var activeReadingPrefs: ReadingDisplayPreferencesStore {
        readingDisplayPrefs ?? fallbackReadingPrefs
    }

    private var activeOrientationLock: ReaderOrientationLockController {
        orientationLock ?? ReaderOrientationLockController.shared
    }

    private var activeIdleTimer: ReaderIdleTimerController {
        idleTimer ?? ReaderIdleTimerController.shared
    }

    private var liveBook: Book {
        store.books.first(where: { $0.id == readerState.bookID }) ?? initialBook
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
        "\(readerState.metrics.compactFooterLabel) · \(readerState.metrics.percentageText)"
    }

    private var isCurrentPositionBookmarked: Bool {
        store.bookmarkForEPUB(
            bookID: readerState.bookID,
            chapterIndex: readerState.currentChapterIndex,
            chapterProgressFraction: readerState.chapterProgressFraction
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
        max(116, hudBottomBarHeight + 16)
    }

    private var jumpBackBottomPadding: CGFloat {
        if readerState.isHUDVisible {
            return hudBottomClearance
        }
        return (activeReadingPrefs.isRemainingTimeEnabled && activeReadingPrefs.footerDisplayMode != .hidden) ? 46 : 28
    }

    private var bookmarkToastBottomPadding: CGFloat {
        if readerState.isHUDVisible {
            return hudBottomClearance
        }
        return (activeReadingPrefs.isRemainingTimeEnabled && activeReadingPrefs.footerDisplayMode != .hidden) ? 46 : 32
    }

    var body: some View {
        applyingEyeProtection {
            GeometryReader { geometry in
                let isLandscape = geometry.size.width > geometry.size.height
                let isPad = UIDevice.current.userInterfaceIdiom == .pad
                let twoColumns = readerState.prefersTwoColumnsInLandscape && isPad && isLandscape
                let eta = currentETA

                ZStack {
                    theme.backgroundColor
                        .ignoresSafeArea()

                    if let errorMessage = readerState.errorMessage {
                        errorFallbackView(message: errorMessage)
                    } else if readerState.session != nil {
                        EPUBPageWebView(
                            state: readerState,
                            twoColumns: twoColumns,
                            previousPageTrigger: previousPageTrigger,
                            onRequestDictionaryLookup: { term in
                                registerUserActivity()
                                dictionaryLookupRequest = DictionaryLookupRequest(term: term)
                            }
                        )
                        .ignoresSafeArea()

                        leftEdgeBrightnessStrip(containerSize: geometry.size)
                    } else if !isDismissing {
                        loadingView
                    }

                    if readerState.isAdjustingBrightness {
                        EPUBBrightnessIndicatorPillView(readerState: readerState, glass: glass)
                            .transition(.opacity)
                    } else if isPinchPillVisible {
                        EPUBPinchFontSizePillView(
                            readerState: readerState,
                            glass: glass,
                            fallbackSize: pinchPillFallbackSize
                        )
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

                    if readerState.session != nil && readerState.errorMessage == nil && !readerState.isHUDVisible && activeReadingPrefs.isRemainingTimeEnabled {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            ReaderDiscreteFooterBar(
                                preferences: activeReadingPrefs,
                                estimate: eta,
                                progressText: footerProgressText,
                                leadingProgressLabel: readerState.metrics.compactFooterLabel,
                                trailingProgressMetric: readerState.metrics.percentageText,
                                textColor: glass.textPrimary,
                                isHUDVisible: readerState.isHUDVisible,
                                onCycleTap: {
                                    registerUserActivity()
                                }
                            )
                        }
                    }

                    if readerState.isHUDVisible {
                        EPUBReaderHUDView(
                            state: readerState,
                            onClose: closeReader,
                            onOpenTypographySettings: {
                                registerUserActivity()
                                dismissBookmarkToast()
                                isTypographySettingsPresented = true
                            },
                            isCurrentPositionBookmarked: isCurrentPositionBookmarked,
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
                                actionMenuBook = liveBook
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

                    if let jumpReturnPoint = readerState.jumpReturnPoint,
                       readerState.session != nil,
                       readerState.errorMessage == nil,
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
                       readerState.session != nil,
                       readerState.errorMessage == nil {
                        VStack {
                            SyncProgressConflictBanner(
                                conflict: conflict,
                                bookFormat: .epub,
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
                              readerState.session != nil,
                              readerState.errorMessage == nil {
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
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isPinchPillVisible)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isDoubleTapHintVisible)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: readerState.isHUDVisible)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: isHUDScrubbing)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: readerState.jumpReturnPoint)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: bookmarkFeedbackMessage)
            }
        }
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
                dismissPinchPill()
                dismissDoubleTapHint()
                searchCacheGeneration &+= 1
                epubSearchTextCache.removeAll()
                readerState.onUserActivity = nil
                readerState.closeSession()
                dismiss()
            }
        )
        .sheet(item: $dictionaryLookupRequest) { request in
            applyingAppearanceEnvironment {
                OfflineDictionarySheet(term: request.term, theme: readerState.theme)
            }
        }
        .sheet(isPresented: $isTypographySettingsPresented) {
            applyingAppearanceEnvironment {
                applyingEyeProtection {
                    EPUBTypographySettingsSheet(state: readerState)
                        .environment(activeReadingPrefs)
                        .environment(activeOrientationLock)
                }
            }
            .presentationDetents([.fraction(0.68), .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $activeNavigationTab) { tab in
            applyingAppearanceEnvironment {
                applyingEyeProtection {
                    ReaderNavigationSheet(
                        theme: readerState.theme,
                        bookFormat: .epub,
                        initialTab: tab,
                        outlineItems: readerState.outlineItems,
                        bookmarks: store.bookmarks(for: readerState.bookID),
                        currentPDFPageIndex: nil,
                        currentEPUBChapterIndex: readerState.currentChapterIndex,
                        onSelectOutline: { destination in
                            if case .epubChapter(let chapterIndex, let fragment) = destination {
                                registerUserActivity()
                                readerState.isHUDVisible = false
                                readerState.goToOutlineDestination(
                                    chapterIndex: chapterIndex,
                                    fragment: fragment
                                )
                            }
                        },
                        onSelectBookmark: { bookmark in
                            registerUserActivity()
                            readerState.isHUDVisible = false
                            let targetProgress = bookmark.chapterProgressFraction ?? 0.0
                            readerState.recordJumpReturnPoint(
                                toChapterIndex: bookmark.pageIndex,
                                progressFraction: targetProgress
                            )
                            readerState.goToChapter(
                                bookmark.pageIndex,
                                progressFraction: targetProgress,
                                startAtEnd: false,
                                persist: true
                            )
                        },
                        onDeleteBookmark: { bookmarkID in
                            registerUserActivity()
                            store.deleteBookmark(id: bookmarkID)
                        },
                        appliesEyeProtectionOverlay: false
                    )
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isSearchPresented) {
            applyingAppearanceEnvironment {
                applyingEyeProtection {
                    BookSearchSheet(
                        theme: readerState.theme,
                        performSearch: { query in
                            registerUserActivity()
                            guard let session = readerState.session, !session.isClosed else {
                                return []
                            }
                            let gen = searchCacheGeneration
                            let cachedTexts = epubSearchTextCache
                            let outcome = try await BookSearchEngine.searchEPUB(
                                session: session,
                                query: query,
                                cachedChapterTexts: cachedTexts
                            )
                            if scenePhase == .active && !isDismissing && searchCacheGeneration == gen && readerState.session === session && !session.isClosed {
                                epubSearchTextCache = outcome.chapterTexts
                            }
                            return outcome.results
                        },
                        onSelectResult: { result in
                            if case .epub(let chapterIndex, let occurrenceIndex, let matchedQuery) = result.target {
                                registerUserActivity()
                                readerState.jumpToSearchResult(
                                    chapterIndex: chapterIndex,
                                    occurrenceIndexInChapter: occurrenceIndex,
                                    query: matchedQuery
                                )
                            }
                        },
                        appliesEyeProtectionOverlay: false
                    )
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: readerState.isPinchingFontSize) { _, isPinching in
            if isPinching {
                pinchPillDismissTask?.cancel()
                pinchPillDismissTask = nil
                pinchPillFallbackSize = readerState.pinchPreviewFontSizePoints ?? readerState.fontSizePoints
                isPinchPillVisible = true
            } else if isPinchPillVisible {
                pinchPillFallbackSize = readerState.fontSizePoints
                schedulePinchPillDismiss()
            }
        }
        .onChange(of: isBrightnessDragActive) { _, isActive in
            if !isActive && (readerState.isAdjustingBrightness || brightnessGestureStart != nil || brightnessDragScreen != nil) {
                endBrightnessDragAdjustment()
            }
        }
        .onChange(of: readerState.session != nil) { _, isLoaded in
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
                readerState.goToChapter(
                    updatedBook.currentChapterIndex,
                    progressFraction: updatedBook.chapterProgressFraction,
                    startAtEnd: false,
                    persist: false
                )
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
            if readerState.session != nil {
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
            dismissPinchPill()
            dismissDoubleTapHint()
            searchCacheGeneration &+= 1
            epubSearchTextCache.removeAll()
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
            epubSearchTextCache.removeAll()
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .inactive:
                endBrightnessDragAdjustment()
                dismissPinchPill()
                activeIdleTimer.handleScenePhaseInactiveOrBackground()
                if !readerState.didDeleteCurrentBook {
                    sessionTracker.handleScenePhaseInactiveOrBackground()
                    readerState.persistReadingState()
                }
            case .background:
                endBrightnessDragAdjustment()
                dismissPinchPill()
                dismissDoubleTapHint()
                activeIdleTimer.handleScenePhaseInactiveOrBackground()
                if !readerState.didDeleteCurrentBook {
                    sessionTracker.handleScenePhaseInactiveOrBackground()
                }
                searchCacheGeneration &+= 1
                epubSearchTextCache.removeAll()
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

    @ViewBuilder
    private func applyingEyeProtection<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if let eyeProtection {
            content()
                .eyeProtectionOverlay(eyeProtection, isDarkSurface: theme == .nuit)
        } else {
            content()
        }
    }

    // MARK: - Left-Edge Brightness Gesture

    private func leftEdgeBrightnessStrip(containerSize: CGSize) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .frame(width: PDFBrightnessGesture.leftEdgeWidth)
                .contentShape(Rectangle())
                .onTapGesture {
                    handleLeftEdgeTap()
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
                            handleBrightnessDragEnded(value: value)
                        }
                )
                .padding(.vertical, readerState.isHUDVisible ? 88 : 20)
                .accessibilityHidden(true)

            Spacer(minLength: 0)
        }
    }

    private func handleLeftEdgeTap() {
        if let handled = readerState.onDirectPreviousPageTap?(), handled {
            return
        }
        previousPageTrigger &+= 1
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

    private func handleBrightnessDragEnded(value: DragGesture.Value) {
        if readerState.isAdjustingBrightness {
            activeIdleTimer.registerActivity()
            endBrightnessDragAdjustment()
            return
        }

        let absWidth = abs(value.translation.width)
        let absHeight = abs(value.translation.height)
        if value.translation.width > 36, absWidth > absHeight * 1.25 {
            handleLeftEdgeTap()
        }
    }

    private func endBrightnessDragAdjustment() {
        if readerState.isAdjustingBrightness {
            readerState.isAdjustingBrightness = false
        }
        brightnessGestureStart = nil
        brightnessDragScreen = nil
    }

    // MARK: - Jump-Back Pill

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

    // MARK: - Pinch Font-Size Indicator Helpers

    private func schedulePinchPillDismiss() {
        pinchPillDismissTask?.cancel()
        pinchPillDismissTask = Task {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else {
                return
            }
            isPinchPillVisible = false
            pinchPillDismissTask = nil
        }
    }

    private func dismissPinchPill() {
        pinchPillDismissTask?.cancel()
        pinchPillDismissTask = nil
        isPinchPillVisible = false
    }

    private func maybeShowDoubleTapHint() {
        guard !isDismissing,
              readerState.session != nil,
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

    // MARK: - Loading & Error Fallbacks

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(glass.accentFill)
            Text("Ouverture du livre…")
                .font(.subheadline)
                .foregroundStyle(glass.textSecondary)
        }
        .padding(24)
    }

    private func errorFallbackView(message: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title2)
                .foregroundStyle(glass.accentText)
                .accessibilityHidden(true)

            Text("Impossible d'ouvrir cet EPUB")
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
                        .padding(.vertical, 12)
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

                Button(action: closeReader) {
                    Text("Fermer")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isReducedGlass ? glass.reducedTransparencyBg : glass.cardTint)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(glass.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(22)
        .readerGlassSurface(.sheet, cornerRadius: LiquidGlassRadii.card, palette: glass)
        .padding(.horizontal, 24)
        .frame(maxWidth: 460)
    }

    // MARK: - Bookmark Feedback & Helpers

    private func handleToggleBookmark() {
        registerUserActivity()
        let excerpt: String?
        if let cachedText = epubSearchTextCache[readerState.currentChapterIndex] {
            excerpt = BookSearchEngine.makeEPUBExcerpt(
                fromPlainText: cachedText,
                progressFraction: readerState.chapterProgressFraction
            )
        } else {
            excerpt = readerState.currentChapterExcerpt()
        }
        let saved = store.toggleEPUBBookmark(
            bookID: readerState.bookID,
            chapterIndex: readerState.currentChapterIndex,
            chapterProgressFraction: readerState.chapterProgressFraction,
            chapterTitle: readerState.currentChapter?.title,
            excerpt: excerpt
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
                        .padding(.horizontal, 12)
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
        dismissPinchPill()
        dismissDoubleTapHint()
        searchCacheGeneration &+= 1
        epubSearchTextCache.removeAll()
        if !readerState.didDeleteCurrentBook {
            sessionTracker.stopAndFlush()
        }
        readerState.onUserActivity = nil
        readerState.closeSession()
        if !readerState.didDeleteCurrentBook {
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
            readerState.goToChapter(
                updatedBook.currentChapterIndex,
                progressFraction: updatedBook.chapterProgressFraction,
                startAtEnd: false,
                persist: false
            )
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
            readerState.goToChapter(
                updatedBook.currentChapterIndex,
                progressFraction: updatedBook.chapterProgressFraction,
                startAtEnd: false,
                persist: false
            )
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

private struct EPUBBrightnessIndicatorPillView: View {
    let readerState: EPUBReaderState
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
                .font(.caption.monospacedDigit().weight(.semibold))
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

private struct EPUBPinchFontSizePillView: View {
    let readerState: EPUBReaderState
    let glass: ReaderGlassPalette
    let fallbackSize: Double

    var body: some View {
        let activeSize = readerState.pinchPreviewFontSizePoints ?? fallbackSize
        let formatted = Self.formattedFontSize(activeSize)

        HStack(spacing: 8) {
            Image(systemName: "textformat.size")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(glass.accentText)

            Text(formatted)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(glass.textPrimary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .readerGlassCapsule(.hud, palette: glass)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Taille du texte \(formatted)")
    }

    private static func formattedFontSize(_ sizePoints: Double) -> String {
        let rounded = (sizePoints * 2.0).rounded() / 2.0
        if abs(rounded.rounded() - rounded) < 0.01 {
            return "\(Int(rounded.rounded())) pt"
        }
        return String(format: "%.1f pt", rounded)
    }
}
