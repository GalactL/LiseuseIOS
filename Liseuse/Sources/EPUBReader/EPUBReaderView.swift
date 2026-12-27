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
    @State private var bookmarkFeedbackMessage: String? = nil
    @State private var bookmarkFeedbackShowsViewAction: Bool = false
    @State private var bookmarkToastTask: Task<Void, Never>? = nil
    @State private var pinchPillSizePoints: Double? = nil
    @State private var pinchPillDismissTask: Task<Void, Never>? = nil
    @State private var isDoubleTapHintVisible: Bool = false
    @State private var doubleTapHintDismissTask: Task<Void, Never>? = nil
    @State private var isDismissing: Bool = false
    @State private var brightnessGestureStart: Double? = nil
    @State private var previousPageTrigger: Int = 0
    @State private var leftEdgeTapResolver = FastReaderTapResolver()
    @State private var fallbackReadingPrefs: ReadingDisplayPreferencesStore
    @State private var dictionaryLookupRequest: DictionaryLookupRequest? = nil
    @State private var hasEnteredOrientationLock: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?
    @Environment(ReadingDisplayPreferencesStore.self) private var readingDisplayPrefs: ReadingDisplayPreferencesStore?
    @Environment(ReaderOrientationLockController.self) private var orientationLock: ReaderOrientationLockController?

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

    private var liveBook: Book {
        store.books.first(where: { $0.id == readerState.bookID }) ?? initialBook
    }

    private var currentETA: ReadingETAEstimate? {
        readerState.readingETAEstimate(
            book: liveBook,
            readingSessions: store.readingSessions
        )
    }

    private var footerProgressText: String {
        "Ch. \(readerState.currentChapterIndex + 1) · \(readerState.metrics.percentageText)"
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

    private var jumpBackBottomPadding: CGFloat {
        if readerState.isHUDVisible {
            return 116
        }
        return (activeReadingPrefs.isRemainingTimeEnabled && activeReadingPrefs.footerDisplayMode != .hidden) ? 46 : 28
    }

    var body: some View {
        applyingEyeProtection {
            GeometryReader { geometry in
                let isLandscape = geometry.size.width > geometry.size.height
                let isPad = UIDevice.current.userInterfaceIdiom == .pad
                let twoColumns = readerState.prefersTwoColumnsInLandscape && isPad && isLandscape

                ZStack {
                    theme.backgroundColor
                        .ignoresSafeArea()

                    if readerState.session != nil {
                        EPUBPageWebView(
                            state: readerState,
                            twoColumns: twoColumns,
                            previousPageTrigger: previousPageTrigger,
                            onRequestDictionaryLookup: { term in
                                sessionTracker.registerActivity()
                                dictionaryLookupRequest = DictionaryLookupRequest(term: term)
                            }
                        )
                        .ignoresSafeArea()

                        leftEdgeBrightnessStrip(containerSize: geometry.size)
                    } else if let errorMessage = readerState.errorMessage {
                        errorFallbackView(message: errorMessage)
                    } else if !isDismissing {
                        loadingView
                    }

                    if readerState.isAdjustingBrightness {
                        brightnessIndicatorPill
                            .transition(.opacity)
                    } else if let previewSize = pinchPillSizePoints {
                        pinchFontSizeIndicatorPill(fontSizePoints: previewSize)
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

                    if readerState.session != nil && !readerState.isHUDVisible && activeReadingPrefs.isRemainingTimeEnabled {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            ReaderDiscreteFooterBar(
                                preferences: activeReadingPrefs,
                                estimate: currentETA,
                                progressText: footerProgressText,
                                textColor: glass.textPrimary,
                                isHUDVisible: readerState.isHUDVisible,
                                onCycleTap: {
                                    sessionTracker.registerActivity()
                                }
                            )
                        }
                    }

                    EPUBReaderHUDView(
                        state: readerState,
                        onClose: closeReader,
                        onOpenTypographySettings: {
                            sessionTracker.registerActivity()
                            dismissBookmarkToast()
                            isTypographySettingsPresented = true
                        },
                        isCurrentPositionBookmarked: isCurrentPositionBookmarked,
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
                            actionMenuBook = liveBook
                        },
                        remainingTimeText: activeReadingPrefs.hudRemainingTimeText(estimate: currentETA)
                    )
                    .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity)

                    if let jumpReturnPoint = readerState.jumpReturnPoint,
                       readerState.session != nil,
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
                                .padding(
                                    .bottom,
                                    readerState.isHUDVisible
                                        ? 116
                                        : (activeReadingPrefs.isRemainingTimeEnabled && activeReadingPrefs.footerDisplayMode != .hidden ? 46 : 32)
                                )
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: readerState.isAdjustingBrightness)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: pinchPillSizePoints != nil)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isDoubleTapHintVisible)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: readerState.isHUDVisible)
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
                leftEdgeTapResolver.cancel()
                exitOrientationLockIfNeeded()
                dismissBookmarkToast()
                dismissPinchPill()
                dismissDoubleTapHint()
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
                                sessionTracker.registerActivity()
                                readerState.isHUDVisible = false
                                readerState.goToOutlineDestination(
                                    chapterIndex: chapterIndex,
                                    fragment: fragment
                                )
                            }
                        },
                        onSelectBookmark: { bookmark in
                            sessionTracker.registerActivity()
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
                            sessionTracker.registerActivity()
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
                            sessionTracker.registerActivity()
                            guard let session = readerState.session, !session.isClosed else {
                                return []
                            }
                            let cachedTexts = epubSearchTextCache
                            let outcome = try await BookSearchEngine.searchEPUB(
                                session: session,
                                query: query,
                                cachedChapterTexts: cachedTexts
                            )
                            if scenePhase == .active && !isDismissing && readerState.session === session && !session.isClosed {
                                epubSearchTextCache = outcome.chapterTexts
                            }
                            return outcome.results
                        },
                        onSelectResult: { result in
                            if case .epub(let chapterIndex, let occurrenceIndex, let matchedQuery) = result.target {
                                sessionTracker.registerActivity()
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
                pinchPillSizePoints = readerState.pinchPreviewFontSizePoints ?? readerState.fontSizePoints
            } else if pinchPillSizePoints != nil {
                pinchPillSizePoints = readerState.fontSizePoints
                schedulePinchPillDismiss()
            }
        }
        .onChange(of: readerState.pinchPreviewFontSizePoints) { _, newSize in
            if let newSize, readerState.isPinchingFontSize {
                pinchPillDismissTask?.cancel()
                pinchPillDismissTask = nil
                pinchPillSizePoints = newSize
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
            if readerState.session != nil {
                maybeShowDoubleTapHint()
            }
        }
        .onDisappear {
            isDismissing = true
            leftEdgeTapResolver.cancel()
            exitOrientationLockIfNeeded()
            dismissBookmarkToast()
            dismissPinchPill()
            dismissDoubleTapHint()
            epubSearchTextCache.removeAll()
            readerState.onUserActivity = nil
            if !readerState.didDeleteCurrentBook {
                sessionTracker.stopAndFlush()
                readerState.closeSession()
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
                if !readerState.didDeleteCurrentBook {
                    sessionTracker.handleScenePhaseInactiveOrBackground()
                }
                epubSearchTextCache.removeAll()
                readerState.handleScenePhaseBackground()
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
                            handleBrightnessDragEnded(value: value)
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
            isZoomed: false
        ) { action in
            switch action {
            case .previousPage:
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

    private func handleBrightnessDragEnded(value: DragGesture.Value) {
        if readerState.isAdjustingBrightness {
            readerState.isAdjustingBrightness = false
            brightnessGestureStart = nil
            return
        }

        let absWidth = abs(value.translation.width)
        let absHeight = abs(value.translation.height)
        if value.translation.width > 36, absWidth > absHeight * 1.25 {
            previousPageTrigger &+= 1
        }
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

    // MARK: - Jump-Back Pill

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

    // MARK: - Pinch Font-Size Indicator Pill

    private func pinchFontSizeIndicatorPill(fontSizePoints: Double) -> some View {
        let formatted = Self.formattedFontSize(fontSizePoints)

        return HStack(spacing: 8) {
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

    private func schedulePinchPillDismiss() {
        pinchPillDismissTask?.cancel()
        pinchPillDismissTask = Task {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else {
                return
            }
            pinchPillSizePoints = nil
            pinchPillDismissTask = nil
        }
    }

    private func dismissPinchPill() {
        pinchPillDismissTask?.cancel()
        pinchPillDismissTask = nil
        pinchPillSizePoints = nil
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

    private static func formattedFontSize(_ sizePoints: Double) -> String {
        let rounded = (sizePoints * 2.0).rounded() / 2.0
        if abs(rounded.rounded() - rounded) < 0.01 {
            return "\(Int(rounded.rounded())) pt"
        }
        return String(format: "%.1f pt", rounded)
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
                    readerState.open()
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
        sessionTracker.registerActivity()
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
                    sessionTracker.registerActivity()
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

    private func closeReader() {
        isDismissing = true
        leftEdgeTapResolver.cancel()
        exitOrientationLockIfNeeded()
        dismissBookmarkToast()
        dismissPinchPill()
        dismissDoubleTapHint()
        epubSearchTextCache.removeAll()
        if !readerState.didDeleteCurrentBook {
            sessionTracker.stopAndFlush()
        }
        readerState.onUserActivity = nil
        readerState.closeSession()
        dismiss()
    }

    private func activeScreen() -> UIScreen? {
        let windowScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        return windowScenes.first(where: { $0.activationState == .foregroundActive })?.screen
            ?? windowScenes.first?.screen
    }
}
