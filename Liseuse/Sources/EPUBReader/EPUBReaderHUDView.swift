import SwiftUI

/// Floating iOS Liquid Glass HUD for the full-screen EPUB reader.
/// Completely invisible and non-interactive when hidden.
struct EPUBReaderHUDView: View {
    private struct ScrubDisplaySnapshot: Equatable {
        let chapterIndex: Int
        let pageInChapter: Int
        let pagesInChapter: Int
        let percentageText: String
        let sectionTitle: String

        var chapterPageText: String {
            "Page \(pageInChapter + 1) / \(pagesInChapter)"
        }
    }

    let state: EPUBReaderState
    let onClose: () -> Void
    let onOpenTypographySettings: () -> Void
    let isCurrentPositionBookmarked: Bool
    let onToggleBookmark: () -> Void
    let onOpenBookmarks: () -> Void
    let onOpenOutline: () -> Void
    let onOpenSearch: () -> Void
    let onOpenBookActions: () -> Void
    let remainingTimeText: String?
    let onBottomBarHeightChange: ((CGFloat) -> Void)?
    let onScrubbingChanged: ((Bool) -> Void)?

    @State private var scrubSnapshot: ScrubDisplaySnapshot? = nil
    @State private var isScrubbing: Bool = false
    @State private var activeScrubTooltipTitle: String? = nil
    @State private var cachedScrubberSegments: [ChapterScrubberSegment]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?
    @Environment(ReaderIdleTimerController.self) private var idleTimer: ReaderIdleTimerController?

    init(
        state: EPUBReaderState,
        onClose: @escaping () -> Void,
        onOpenTypographySettings: @escaping () -> Void,
        isCurrentPositionBookmarked: Bool = false,
        onToggleBookmark: @escaping () -> Void = {},
        onOpenBookmarks: @escaping () -> Void = {},
        onOpenOutline: @escaping () -> Void = {},
        onOpenSearch: @escaping () -> Void = {},
        onOpenBookActions: @escaping () -> Void = {},
        remainingTimeText: String? = nil,
        onBottomBarHeightChange: ((CGFloat) -> Void)? = nil,
        onScrubbingChanged: ((Bool) -> Void)? = nil
    ) {
        self.state = state
        self.onClose = onClose
        self.onOpenTypographySettings = onOpenTypographySettings
        self.isCurrentPositionBookmarked = isCurrentPositionBookmarked
        self.onToggleBookmark = onToggleBookmark
        self.onOpenBookmarks = onOpenBookmarks
        self.onOpenOutline = onOpenOutline
        self.onOpenSearch = onOpenSearch
        self.onOpenBookActions = onOpenBookActions
        self.remainingTimeText = remainingTimeText
        self.onBottomBarHeightChange = onBottomBarHeightChange
        self.onScrubbingChanged = onScrubbingChanged
        _cachedScrubberSegments = State(
            initialValue: ChapterScrubberSegment.forEPUB(chapters: state.package?.chapters ?? [])
        )
    }

    private var glass: ReaderGlassPalette {
        ReaderGlassPalette.forTheme(state.theme)
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    private var packageChapterCount: Int {
        state.package?.chapters.count ?? 0
    }

    private func refreshScrubberSegments() {
        let updated = ChapterScrubberSegment.forEPUB(chapters: state.package?.chapters ?? [])
        if updated != cachedScrubberSegments {
            cachedScrubberSegments = updated
        }
    }

    private func makeScrubSnapshot(for progress: Double) -> ScrubDisplaySnapshot {
        let clampedGlobal = progress.isFinite ? min(max(progress, 0.0), 1.0) : 0.0
        let resolvedMetrics: EPUBReadingMetrics
        if clampedGlobal >= 1.0 {
            let lastIndex = max(0, state.chapterCount - 1)
            let lastTitle = state.package?.chapters[safe: lastIndex]?.title
            resolvedMetrics = EPUBReadingMetrics(
                chapterIndex: lastIndex,
                chapterCount: state.chapterCount,
                chapterTitle: lastTitle,
                chapterProgressFraction: 1.0,
                currentPageInChapter: state.currentChapterIndex == lastIndex ? max(0, state.totalPagesInChapter - 1) : 0,
                totalPagesInChapter: state.currentChapterIndex == lastIndex ? state.totalPagesInChapter : 1
            )
        } else {
            let scaled = clampedGlobal * Double(state.chapterCount)
            let targetChapter = min(max(Int(floor(scaled + 1e-9)), 0), state.chapterCount - 1)
            let targetFraction = min(max(scaled - Double(targetChapter), 0.0), 1.0)
            let targetTitle = state.package?.chapters[safe: targetChapter]?.title

            let previewTotalPages = state.currentChapterIndex == targetChapter ? state.totalPagesInChapter : 1
            let previewPage = previewTotalPages > 1
                ? min(max(Int((targetFraction * Double(previewTotalPages - 1)).rounded()), 0), previewTotalPages - 1)
                : 0

            resolvedMetrics = EPUBReadingMetrics(
                chapterIndex: targetChapter,
                chapterCount: state.chapterCount,
                chapterTitle: targetTitle,
                chapterProgressFraction: targetFraction,
                currentPageInChapter: previewPage,
                totalPagesInChapter: previewTotalPages
            )
        }

        return ScrubDisplaySnapshot(
            chapterIndex: resolvedMetrics.chapterIndex,
            pageInChapter: resolvedMetrics.currentPageInChapter,
            pagesInChapter: resolvedMetrics.totalPagesInChapter,
            percentageText: resolvedMetrics.percentageText,
            sectionTitle: resolvedMetrics.sectionDisplayTitle
        )
    }

    private var displayedChapterIndex: Int {
        scrubSnapshot?.chapterIndex ?? state.metrics.chapterIndex
    }

    private var displayedSectionTitle: String {
        scrubSnapshot?.sectionTitle ?? state.metrics.sectionDisplayTitle
    }

    private var displayedChapterPageText: String {
        scrubSnapshot?.chapterPageText ?? state.metrics.chapterPageText
    }

    private var displayedPercentageText: String {
        scrubSnapshot?.percentageText ?? state.metrics.percentageText
    }

    /// Page counts are only known for the currently rendered chapter; hide fake "Page 1 / 1"
    /// when scrubbing across a different chapter.
    private var showsRealChapterPageCount: Bool {
        !isScrubbing || displayedChapterIndex == state.currentChapterIndex
    }

    private var scrubberAccessibilityValue: String {
        if showsRealChapterPageCount {
            return "\(displayedSectionTitle), \(displayedChapterPageText), \(displayedPercentageText)"
        }
        return "\(displayedSectionTitle), \(displayedPercentageText)"
    }

    var body: some View {
        LiquidGlassContainer(spacing: 12) {
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                bottomBar
            }
        }
        .opacity(state.isHUDVisible ? 1.0 : 0.0)
        .allowsHitTesting(state.isHUDVisible)
        .accessibilityHidden(!state.isHUDVisible)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: state.isHUDVisible)
        .onAppear {
            refreshScrubberSegments()
        }
        .onChange(of: state.chapterCount) { _, _ in
            refreshScrubberSegments()
        }
        .onChange(of: packageChapterCount) { _, _ in
            refreshScrubberSegments()
        }
        .onChange(of: state.isHUDVisible) { _, isVisible in
            if !isVisible {
                let wasScrubbing = isScrubbing || scrubSnapshot != nil || activeScrubTooltipTitle != nil
                isScrubbing = false
                scrubSnapshot = nil
                activeScrubTooltipTitle = nil
                if wasScrubbing {
                    onScrubbingChanged?(false)
                }
            }
        }
        .onDisappear {
            if isScrubbing || scrubSnapshot != nil || activeScrubTooltipTitle != nil {
                isScrubbing = false
                scrubSnapshot = nil
                activeScrubTooltipTitle = nil
                onScrubbingChanged?(false)
            }
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 4) {
            Button(action: onClose) {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(glass.textPrimary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer")
            .accessibilityHint("Revenir à la bibliothèque")

            Text(state.bookTitle)
                .font(.system(.subheadline, design: .serif).weight(.medium))
                .foregroundStyle(glass.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 0) {
                Button(action: onToggleBookmark) {
                    Image(systemName: isCurrentPositionBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.body.weight(.medium))
                        .foregroundStyle(isCurrentPositionBookmarked ? glass.bookmarkAccent : glass.textPrimary)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(action: onOpenBookmarks) {
                        Label("Voir les marque-pages", systemImage: "bookmark")
                    }
                }
                .accessibilityLabel("Marque-page")
                .accessibilityValue(isCurrentPositionBookmarked ? "Enregistré" : "Non enregistré")
                .accessibilityHint("Ajoute ou retire un marque-page à cet emplacement. Appui long pour voir tous les marque-pages.")
                .accessibilityAddTraits(isCurrentPositionBookmarked ? .isSelected : [])

                Button(action: onOpenOutline) {
                    Image(systemName: "list.bullet")
                        .font(.body.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sommaire et marque-pages")

                Button(action: onOpenTypographySettings) {
                    Image(systemName: "textformat.size")
                        .font(.body.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Réglages d'affichage")
                .accessibilityHint("Choisir le thème, la police, la taille du texte et l'interligne")

                Menu {
                    Button {
                        onOpenSearch()
                    } label: {
                        Label("Rechercher dans le livre", systemImage: "magnifyingglass")
                    }

                    Button {
                        onOpenBookActions()
                    } label: {
                        Label("Actions et détails du livre", systemImage: "info.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.body.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Plus d'options")
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .readerGlassSurface(.hud, cornerRadius: LiquidGlassRadii.hudCapsule, palette: glass)
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        VStack(spacing: 4) {
            ChapterScrubberView(
                segments: cachedScrubberSegments,
                progress: state.metrics.globalProgressFraction,
                accentColor: glass.accentFill,
                trackColor: glass.sliderTrack,
                primaryTextColor: glass.textPrimary,
                secondaryTextColor: glass.textSecondary,
                isEnabled: state.chapterCount > 0,
                accessibilityLabelText: "Progression de lecture",
                accessibilityValueText: scrubberAccessibilityValue,
                showsTooltip: false,
                onScrubPreviewTitleChanged: { title in
                    if activeScrubTooltipTitle != title {
                        activeScrubTooltipTitle = title
                    }
                    if title != nil && !isScrubbing && state.chapterCount > 0 {
                        isScrubbing = true
                        onScrubbingChanged?(true)
                    }
                },
                onScrubChanged: { progress, _ in
                    guard state.chapterCount > 0 else {
                        let wasScrubbing = isScrubbing || scrubSnapshot != nil || activeScrubTooltipTitle != nil
                        isScrubbing = false
                        scrubSnapshot = nil
                        activeScrubTooltipTitle = nil
                        if wasScrubbing {
                            onScrubbingChanged?(false)
                        }
                        return
                    }
                    if !isScrubbing {
                        isScrubbing = true
                        onScrubbingChanged?(true)
                    }
                    let nextSnapshot = makeScrubSnapshot(for: progress)
                    if scrubSnapshot != nextSnapshot {
                        scrubSnapshot = nextSnapshot
                    }
                    (idleTimer ?? ReaderIdleTimerController.shared).registerActivity()
                },
                onScrubEnded: { finalProgress, _ in
                    let wasScrubbing = isScrubbing || scrubSnapshot != nil || activeScrubTooltipTitle != nil
                    isScrubbing = false
                    scrubSnapshot = nil
                    activeScrubTooltipTitle = nil
                    if wasScrubbing {
                        onScrubbingChanged?(false)
                    }
                    guard state.chapterCount > 0 else {
                        return
                    }
                    state.seekToGlobalProgress(min(max(finalProgress, 0.0), 1.0))
                }
            )

            if dynamicTypeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 6) {
                    chapterSummaryLabel
                    pageAndPercentageLabels
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 10) {
                    chapterSummaryLabel
                        .layoutPriority(0)
                    Spacer(minLength: 8)
                    pageAndPercentageLabels
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .readerGlassSurface(.hud, cornerRadius: LiquidGlassRadii.hudCapsule, palette: glass)
        .overlay(alignment: .top) {
            if let title = activeScrubTooltipTitle, !title.isEmpty {
                ChapterScrubberTooltipPill(
                    title: title,
                    primaryTextColor: glass.textPrimary,
                    secondaryTextColor: glass.textSecondary,
                    backgroundColor: isReducedGlass ? glass.reducedTransparencyBg : glass.reducedTransparencyBg.opacity(0.92),
                    borderColor: glass.hairline
                )
                .padding(.horizontal, 16)
                .alignmentGuide(.top) { d in d[.bottom] + 10 }
                .allowsHitTesting(false)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: activeScrubTooltipTitle != nil)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            onBottomBarHeightChange?(newHeight)
        }
    }

    private var chapterSummaryLabel: some View {
        Text(displayedSectionTitle)
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(glass.textPrimary)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private var trimmedRemainingTimeText: String? {
        guard let remainingTimeText else {
            return nil
        }
        let trimmed = remainingTimeText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var pageAndPercentageLabels: some View {
        HStack(spacing: 6) {
            if showsRealChapterPageCount {
                Text(displayedChapterPageText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(glass.textSecondary)
                    .lineLimit(1)

                Text("·")
                    .font(.caption)
                    .foregroundStyle(glass.textSecondary)
                    .accessibilityHidden(true)
            }

            Text(displayedPercentageText)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(glass.accentText)
                .lineLimit(1)

            if let remaining = trimmedRemainingTimeText {
                Text("·")
                    .font(.caption)
                    .foregroundStyle(glass.textSecondary)
                    .accessibilityHidden(true)

                Text(remaining)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(glass.textSecondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
