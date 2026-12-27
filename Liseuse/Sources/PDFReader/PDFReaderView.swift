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
    @State private var brightnessGestureStart: Double? = nil
    @State private var previousPageTrigger: Int = 0
    @State private var leftEdgeTapResolver = FastReaderTapResolver()
    @State private var fallbackReadingPrefs = ReadingDisplayPreferencesStore()
    @State private var fallbackOrientationLock = ReaderOrientationLockController.shared

    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection
    @Environment(ReadingDisplayPreferencesStore.self) private var readingDisplayPrefs: ReadingDisplayPreferencesStore?
    @Environment(ReaderOrientationLockController.self) private var orientationLock: ReaderOrientationLockController?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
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

    private var liveBook: Book {
        store.books.first(where: { $0.id == readerState.bookID }) ?? initialBook
    }

    private var currentETA: ReadingETAEstimate {
        readerState.readingETAEstimate(
            book: liveBook,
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

    private var zoomResetBottomPadding: CGFloat {
        readerState.isHUDVisible ? 132 : 28
    }

    private var bookmarkToastBottomPadding: CGFloat {
        if readerState.isHUDVisible {
            return readerState.isZoomed ? 186 : 132
        }
        return readerState.isZoomed ? 82 : 32
    }

    private var jumpBackBottomPadding: CGFloat {
        if readerState.isHUDVisible {
            return readerState.isZoomed ? 186 : 132
        }
        if readerState.isZoomed {
            return 82
        }
        return (activeReadingPrefs.isRemainingTimeEnabled && activeReadingPrefs.footerDisplayMode != .hidden) ? 46 : 28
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
                        previousPageTrigger: previousPageTrigger,
                        onRequestDictionaryLookup: { term in
                            sessionTracker.registerActivity()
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
                    brightnessIndicatorPill
                        .transition(.opacity)
                }

                if isDoubleTapHintVisible && !readerState.isHUDVisible {
                    VStack(spacing: 0) {
                        ReaderDoubleTapHintPill(glass: glass)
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
                            textColor: glass.textPrimary,
                            isHUDVisible: readerState.isHUDVisible || readerState.isZoomed,
                            onCycleTap: {
                                sessionTracker.registerActivity()
                            }
                        )
                        .padding(.bottom, 6)
                    }
                }

                PDFReaderHUDView(
                    state: readerState,
                    onClose: closeReader,
                    onOpenDisplaySettings: {
                        sessionTracker.registerActivity()
                        dismissBookmarkToast()
                        isDisplaySettingsPresented = true
                    },
                    isCurrentPageBookmarked: isCurrentPageBookmarked,
                    onToggleBookmark: handleToggleBookmark,
                    onOpenBookmarks: {
                        sessionTracker.registerActivity()
                        dismissBookmarkToast()
                        activeNavigationTab = .bookmarks
                    },
                    onOpenOutline: {
                        sessionTracker.registerActivity()
                        dismissBookmarkToast()
                        activeNavigationTab = .outline
                    },
                    onOpenSearch: {
                        sessionTracker.registerActivity()
                        dismissBookmarkToast()
                        isSearchPresented = true
                    },
                    onOpenBookActions: {
                        sessionTracker.registerActivity()
                        dismissBookmarkToast()
                        if let liveBook = store.books.first(where: { $0.id == readerState.bookID }) {
                            actionMenuBook = liveBook
                        }
                    },
                    remainingTimeText: activeReadingPrefs.hudRemainingTimeText(estimate: eta)
                )
                .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity)

                if readerState.isZoomed && readerState.document != nil {
                    VStack {
                        Spacer(minLength: 0)
                        zoomResetPill
                            .padding(.bottom, zoomResetBottomPadding)
                    }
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
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }

                if let feedbackMessage = bookmarkFeedbackMessage {
                    VStack {
                        Spacer(minLength: 0)
                        bookmarkFeedbackToast(message: feedbackMessage)
                            .padding(.bottom, bookmarkToastBottomPadding)
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: readerState.isAdjustingBrightness)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isDoubleTapHintVisible)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: readerState.isZoomed)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: readerState.isHUDVisible)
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
                leftEdgeTapResolver.cancel()
                exitOrientationLockIfNeeded()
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
                            sessionTracker.registerActivity()
                            readerState.isHUDVisible = false
                            readerState.recordJumpBeforeNavigating(toPageIndex: pageIndex)
                            readerState.goToPage(pageIndex, persist: true)
                        }
                    },
                    onSelectBookmark: { bookmark in
                        sessionTracker.registerActivity()
                        readerState.isHUDVisible = false
                        readerState.recordJumpBeforeNavigating(toPageIndex: bookmark.pageIndex)
                        readerState.goToPage(bookmark.pageIndex, persist: true)
                    },
                    onDeleteBookmark: { bookmarkID in
                        sessionTracker.registerActivity()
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
                        sessionTracker.registerActivity()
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
                            sessionTracker.registerActivity()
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
            }
        }
        .onAppear {
            isDismissing = false
            enterOrientationLockIfNeeded()
            if let screen = activeScreen() {
                readerState.brightness = Double(screen.brightness)
            }
            let tracker = sessionTracker
            readerState.onUserActivity = { [weak tracker] in
                tracker?.registerActivity()
            }
            readerState.open()
            sessionTracker.start()
            if readerState.document != nil {
                maybeShowDoubleTapHint()
            }
        }
        .onDisappear {
            isDismissing = true
            leftEdgeTapResolver.cancel()
            exitOrientationLockIfNeeded()
            dismissBookmarkToast()
            dismissDoubleTapHint()
            searchCacheGeneration &+= 1
            pdfPageTextCache.removeAll()
            readerState.onUserActivity = nil
            if !readerState.didDeleteCurrentBook {
                sessionTracker.stopAndFlush()
                readerState.closeSession()
            }
        }
        .onChange(of: readerState.isZoomed) { _, isZoomed in
            if isZoomed {
                leftEdgeTapResolver.cancel()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .inactive:
                leftEdgeTapResolver.cancel()
                if !readerState.didDeleteCurrentBook {
                    sessionTracker.handleScenePhaseInactiveOrBackground()
                    readerState.persistReadingState()
                }
            case .background:
                leftEdgeTapResolver.cancel()
                dismissDoubleTapHint()
                searchCacheGeneration &+= 1
                pdfPageTextCache.removeAll()
                if !readerState.didDeleteCurrentBook {
                    sessionTracker.handleScenePhaseInactiveOrBackground()
                    readerState.persistReadingState()
                }
            case .active:
                if !isDismissing && !readerState.didDeleteCurrentBook {
                    readerState.handleScenePhaseActive()
                    sessionTracker.handleScenePhaseActive()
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
                .onTapGesture(coordinateSpace: .local) { location in
                    handleLeftEdgeTap(
                        at: location,
                        containerWidth: containerSize.width
                    )
                }
                .gesture(
                    DragGesture(minimumDistance: 10, coordinateSpace: .local)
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

    private func handleLeftEdgeTap(at location: CGPoint, containerWidth: CGFloat) {
        guard containerWidth.isFinite, containerWidth > 0 else {
            return
        }
        let resolvedLocation = CGPoint(
            x: min(max(location.x, 1), PDFBrightnessGesture.leftEdgeWidth),
            y: location.y
        )
        leftEdgeTapResolver.registerTap(
            at: resolvedLocation,
            containerWidth: containerWidth,
            isZoomed: readerState.isZoomed
        ) { action in
            switch action {
            case .previousPage:
                guard !readerState.isZoomed else {
                    return
                }
                previousPageTrigger &+= 1
            case .toggleHUD:
                readerState.handleDoubleTap()
            case .nextPage, .none:
                break
            }
        }
    }

    private func handleBrightnessDragChanged(
        value: DragGesture.Value,
        containerHeight: CGFloat
    ) {
        leftEdgeTapResolver.cancel()
        let absWidth = abs(value.translation.width)
        let absHeight = abs(value.translation.height)

        if !readerState.isAdjustingBrightness {
            guard PDFBrightnessGesture.isWithinLeftEdge(startX: value.startLocation.x),
                  absHeight > absWidth * 1.2 else {
                return
            }
            let currentBrightness = activeScreen().map { Double($0.brightness) } ?? readerState.brightness
            brightnessGestureStart = currentBrightness
            readerState.brightness = currentBrightness
            readerState.isAdjustingBrightness = true
        }

        guard readerState.isAdjustingBrightness else {
            return
        }

        let startBrightness = brightnessGestureStart ?? readerState.brightness
        let trackHeight = max(containerHeight * 0.65, 220)
        let updated = PDFBrightnessGesture.updatedBrightness(
            startingAt: startBrightness,
            verticalDelta: value.translation.height,
            trackHeight: trackHeight
        )
        readerState.brightness = updated
        activeScreen()?.brightness = CGFloat(updated)
    }

    private func handleBrightnessDragEnded(
        value: DragGesture.Value,
        spreadMode: PDFSpreadMode
    ) {
        if readerState.isAdjustingBrightness {
            readerState.isAdjustingBrightness = false
            brightnessGestureStart = nil
            return
        }

        let absWidth = abs(value.translation.width)
        let absHeight = abs(value.translation.height)
        if !readerState.isZoomed,
           value.translation.width > 36,
           absWidth > absHeight * 1.25 {
            let step = spreadMode == .twoUp ? 2 : 1
            readerState.previousPage(step: step)
        }
    }

    // MARK: - Floating Liquid Glass Indicators

    private func jumpBackPill(_ returnPoint: ReaderJumpReturnPoint) -> some View {
        HStack(spacing: 4) {
            Button {
                sessionTracker.registerActivity()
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
                sessionTracker.registerActivity()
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
    }

    private var zoomResetPill: some View {
        Button {
            sessionTracker.registerActivity()
            readerState.requestZoomReset()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(glass.accentText)
                    .accessibilityHidden(true)

                Text("\(readerState.zoomPercentage) %")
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
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 40)
            .readerGlassCapsule(.hud, palette: glass)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Zoom \(readerState.zoomPercentage) pour cent, réinitialiser le zoom")
    }

    private var brightnessIndicatorPill: some View {
        let percentage = Int((min(max(readerState.brightness, 0.0), 1.0) * 100.0).rounded())

        return HStack(spacing: 10) {
            Image(systemName: "sun.max.fill")
                .font(.subheadline)
                .foregroundStyle(glass.accentText)

            ProgressView(value: min(max(readerState.brightness, 0.0), 1.0))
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
                    readerState.open()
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
        sessionTracker.registerActivity()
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
                    sessionTracker.registerActivity()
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

    private func closeReader() {
        isDismissing = true
        leftEdgeTapResolver.cancel()
        exitOrientationLockIfNeeded()
        dismissBookmarkToast()
        dismissDoubleTapHint()
        searchCacheGeneration &+= 1
        pdfPageTextCache.removeAll()
        readerState.onUserActivity = nil
        if !readerState.didDeleteCurrentBook {
            sessionTracker.stopAndFlush()
            readerState.closeSession()
        }
        dismiss()
    }

    private func activeScreen() -> UIScreen? {
        let windowScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        return windowScenes.first(where: { $0.activationState == .foregroundActive })?.screen
            ?? windowScenes.first?.screen
    }
}

@MainActor
private final class PDFPageTextCacheBox {
    var pages: [Int: String]

    init(pages: [Int: String]) {
        self.pages = pages
    }
}
