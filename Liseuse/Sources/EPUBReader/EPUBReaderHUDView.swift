import SwiftUI

/// Floating iOS Liquid Glass HUD for the full-screen EPUB reader.
/// Completely invisible and non-interactive when hidden.
struct EPUBReaderHUDView: View {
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

    @State private var scrubbedProgress: Double? = nil
    @State private var isScrubbing: Bool = false
    @State private var activeScrubTooltipTitle: String? = nil
    @State private var cachedScrubberSegments: [ChapterScrubberSegment] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?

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
        remainingTimeText: String? = nil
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

    private var metrics: EPUBReadingMetrics {
        guard let scrubbedProgress, state.chapterCount > 0 else {
            return state.metrics
        }

        let clampedGlobal = min(max(scrubbedProgress, 0.0), 1.0)
        if clampedGlobal >= 1.0 {
            let lastIndex = max(0, state.chapterCount - 1)
            let lastTitle = state.package?.chapters[safe: lastIndex]?.title
            return EPUBReadingMetrics(
                chapterIndex: lastIndex,
                chapterCount: state.chapterCount,
                chapterTitle: lastTitle,
                chapterProgressFraction: 1.0,
                currentPageInChapter: state.currentChapterIndex == lastIndex ? max(0, state.totalPagesInChapter - 1) : 0,
                totalPagesInChapter: state.currentChapterIndex == lastIndex ? state.totalPagesInChapter : 1
            )
        }

        let scaled = clampedGlobal * Double(state.chapterCount)
        let targetChapter = min(max(Int(floor(scaled + 1e-9)), 0), state.chapterCount - 1)
        let targetFraction = min(max(scaled - Double(targetChapter), 0.0), 1.0)
        let targetTitle = state.package?.chapters[safe: targetChapter]?.title

        let previewTotalPages = state.currentChapterIndex == targetChapter ? state.totalPagesInChapter : 1
        let previewPage = previewTotalPages > 1
            ? min(max(Int((targetFraction * Double(previewTotalPages - 1)).rounded()), 0), previewTotalPages - 1)
            : 0

        return EPUBReadingMetrics(
            chapterIndex: targetChapter,
            chapterCount: state.chapterCount,
            chapterTitle: targetTitle,
            chapterProgressFraction: targetFraction,
            currentPageInChapter: previewPage,
            totalPagesInChapter: previewTotalPages
        )
    }

    /// Page counts are only known for the currently rendered chapter; hide fake "Page 1 / 1"
    /// when scrubbing across a different chapter.
    private var showsRealChapterPageCount: Bool {
        !isScrubbing || metrics.chapterIndex == state.currentChapterIndex
    }

    private var scrubberAccessibilityValue: String {
        if showsRealChapterPageCount {
            return "\(metrics.sectionDisplayTitle), \(metrics.chapterPageText), \(metrics.percentageText)"
        }
        return "\(metrics.sectionDisplayTitle), \(metrics.percentageText)"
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
                activeScrubTooltipTitle = nil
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
                    .frame(width: 40, height: 40)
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
                        .frame(width: 36, height: 40)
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
                        .frame(width: 36, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sommaire et marque-pages")

                Button(action: onOpenTypographySettings) {
                    Image(systemName: "textformat.size")
                        .font(.body.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .frame(width: 36, height: 40)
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
                        .frame(width: 36, height: 40)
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
                progress: scrubbedProgress ?? state.metrics.globalProgressFraction,
                accentColor: glass.accentFill,
                trackColor: glass.sliderTrack,
                primaryTextColor: glass.textPrimary,
                secondaryTextColor: glass.textSecondary,
                isEnabled: state.chapterCount > 0,
                accessibilityLabelText: "Progression de lecture",
                accessibilityValueText: scrubberAccessibilityValue,
                showsTooltip: false,
                onScrubPreviewTitleChanged: { title in
                    activeScrubTooltipTitle = title
                },
                onScrubChanged: { progress, _ in
                    guard state.chapterCount > 0 else {
                        isScrubbing = false
                        scrubbedProgress = nil
                        activeScrubTooltipTitle = nil
                        return
                    }
                    isScrubbing = true
                    scrubbedProgress = min(max(progress, 0.0), 1.0)
                },
                onScrubEnded: { finalProgress, _ in
                    isScrubbing = false
                    scrubbedProgress = nil
                    activeScrubTooltipTitle = nil
                    guard state.chapterCount > 0 else {
                        return
                    }
                    state.seekToGlobalProgress(min(max(finalProgress, 0.0), 1.0))
                }
            )

            if dynamicTypeSize.isAccessibilitySize {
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
    }

    private var chapterSummaryLabel: some View {
        Text(metrics.sectionDisplayTitle)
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
                Text(metrics.chapterPageText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(glass.textSecondary)
                    .lineLimit(1)

                Text("·")
                    .font(.caption)
                    .foregroundStyle(glass.textSecondary)
                    .accessibilityHidden(true)
            }

            Text(metrics.percentageText)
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
