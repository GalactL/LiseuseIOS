import SwiftUI

/// Floating iOS Liquid Glass HUD for the full-screen PDF reader.
/// Completely absent from visual presentation and hit testing when hidden.
struct PDFReaderHUDView: View {
    let state: PDFReaderState
    let onClose: () -> Void
    let onOpenDisplaySettings: () -> Void
    let isCurrentPageBookmarked: Bool
    let onToggleBookmark: () -> Void
    let onOpenBookmarks: () -> Void
    let onOpenOutline: () -> Void
    let onOpenSearch: () -> Void
    let onOpenBookActions: () -> Void
    var remainingTimeText: String? = nil
    let onBottomBarHeightChange: ((CGFloat) -> Void)?
    let onScrubbingChanged: ((Bool) -> Void)?

    @State private var scrubbedPageIndex: Int? = nil
    @State private var activeScrubTooltipTitle: String? = nil
    @State private var cachedScrubberSegments: [ChapterScrubberSegment]
    @State private var measuredBottomBarWidth: CGFloat = 390
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppAppearanceStore.self) private var appearanceStore: AppAppearanceStore?

    init(
        state: PDFReaderState,
        onClose: @escaping () -> Void,
        onOpenDisplaySettings: @escaping () -> Void,
        isCurrentPageBookmarked: Bool = false,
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
        self.onOpenDisplaySettings = onOpenDisplaySettings
        self.isCurrentPageBookmarked = isCurrentPageBookmarked
        self.onToggleBookmark = onToggleBookmark
        self.onOpenBookmarks = onOpenBookmarks
        self.onOpenOutline = onOpenOutline
        self.onOpenSearch = onOpenSearch
        self.onOpenBookActions = onOpenBookActions
        self.remainingTimeText = remainingTimeText
        self.onBottomBarHeightChange = onBottomBarHeightChange
        self.onScrubbingChanged = onScrubbingChanged
        _cachedScrubberSegments = State(
            initialValue: ChapterScrubberSegment.forPDF(
                outlineItems: state.outlineItems,
                pageCount: state.pageCount
            )
        )
    }

    private var glass: ReaderGlassPalette {
        ReaderGlassPalette.forTheme(state.theme)
    }

    private var isReducedGlass: Bool {
        appearanceStore?.effectiveReducedGlass(systemReduceTransparency: systemReduceTransparency)
            ?? systemReduceTransparency
    }

    private var metrics: PDFReadingMetrics {
        let activePage = scrubbedPageIndex ?? state.currentPageIndex
        return PDFReadingMetrics(currentPageIndex: activePage, pageCount: state.pageCount)
    }

    private func refreshScrubberSegments() {
        let updated = ChapterScrubberSegment.forPDF(
            outlineItems: state.outlineItems,
            pageCount: state.pageCount
        )
        if updated != cachedScrubberSegments {
            cachedScrubberSegments = updated
        }
    }

    private var isStackedLayout: Bool {
        dynamicTypeSize >= .xLarge || measuredBottomBarWidth < 348
    }

    private var trimmedRemainingTimeText: String? {
        guard let remainingTimeText else {
            return nil
        }
        let trimmed = remainingTimeText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var scrubberProgress: Double {
        if let scrubbedPageIndex {
            return PDFReadingMetrics(
                currentPageIndex: scrubbedPageIndex,
                pageCount: state.pageCount
            ).progressFraction
        }
        return state.metrics.progressFraction
    }

    private func pageIndex(forProgress progress: Double) -> Int {
        guard state.pageCount > 1 else {
            return 0
        }
        let clamped = progress.isFinite ? min(max(progress, 0.0), 1.0) : 0.0
        let raw = (clamped * Double(state.pageCount - 1)).rounded()
        return min(max(Int(raw), 0), state.pageCount - 1)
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
        .onChange(of: state.pageCount) { _, _ in
            refreshScrubberSegments()
        }
        .onChange(of: state.outlineItems.count) { _, _ in
            refreshScrubberSegments()
        }
        .onChange(of: state.isHUDVisible) { _, isVisible in
            if !isVisible {
                let wasScrubbing = scrubbedPageIndex != nil || activeScrubTooltipTitle != nil
                activeScrubTooltipTitle = nil
                scrubbedPageIndex = nil
                if wasScrubbing {
                    onScrubbingChanged?(false)
                }
            }
        }
        .onDisappear {
            if scrubbedPageIndex != nil || activeScrubTooltipTitle != nil {
                activeScrubTooltipTitle = nil
                scrubbedPageIndex = nil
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
                    Image(systemName: isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.body.weight(.medium))
                        .foregroundStyle(isCurrentPageBookmarked ? glass.bookmarkAccent : glass.textPrimary)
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
                .accessibilityValue(isCurrentPageBookmarked ? "Enregistré" : "Non enregistré")
                .accessibilityHint("Ajoute ou retire un marque-page sur cette page. Appui long pour voir tous les marque-pages.")
                .accessibilityAddTraits(isCurrentPageBookmarked ? .isSelected : [])

                Button(action: onOpenOutline) {
                    Image(systemName: "list.bullet")
                        .font(.body.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .frame(width: 36, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sommaire et marque-pages")

                Button(action: onOpenDisplaySettings) {
                    Image(systemName: "textformat.size")
                        .font(.body.weight(.medium))
                        .foregroundStyle(glass.textPrimary)
                        .frame(width: 36, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Réglages d'affichage")
                .accessibilityHint("Choisir le thème de lecture, le recadrage des marges et les transitions")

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
        VStack(spacing: 6) {
            ChapterScrubberView(
                segments: cachedScrubberSegments,
                progress: scrubberProgress,
                accentColor: glass.accentFill,
                trackColor: glass.sliderTrack,
                primaryTextColor: glass.textPrimary,
                secondaryTextColor: glass.textSecondary,
                isEnabled: state.pageCount > 1,
                accessibilityLabelText: "Progression de lecture",
                accessibilityValueText: "\(metrics.pageIndicatorText), \(metrics.percentageText)",
                showsTooltip: false,
                onScrubPreviewTitleChanged: { title in
                    if activeScrubTooltipTitle != title {
                        activeScrubTooltipTitle = title
                    }
                    if title != nil && scrubbedPageIndex == nil && state.pageCount > 1 {
                        scrubbedPageIndex = state.currentPageIndex
                        onScrubbingChanged?(true)
                    }
                },
                onScrubChanged: { newProgress, _ in
                    guard state.pageCount > 1 else {
                        if scrubbedPageIndex != nil || activeScrubTooltipTitle != nil {
                            scrubbedPageIndex = nil
                            activeScrubTooltipTitle = nil
                            onScrubbingChanged?(false)
                        }
                        return
                    }
                    let clamped = newProgress.isFinite ? min(max(newProgress, 0.0), 1.0) : 0.0
                    let newPage = pageIndex(forProgress: clamped)
                    let wasScrubbing = scrubbedPageIndex != nil
                    if scrubbedPageIndex != newPage {
                        scrubbedPageIndex = newPage
                    }
                    if !wasScrubbing {
                        onScrubbingChanged?(true)
                    }
                },
                onScrubEnded: { finalProgress, _ in
                    let wasScrubbing = scrubbedPageIndex != nil || activeScrubTooltipTitle != nil
                    activeScrubTooltipTitle = nil
                    scrubbedPageIndex = nil
                    if wasScrubbing {
                        onScrubbingChanged?(false)
                    }
                    guard state.pageCount > 1 else {
                        return
                    }
                    let targetPage = pageIndex(forProgress: finalProgress)
                    state.commitScrub(toPageIndex: targetPage)
                }
            )

            if isStackedLayout {
                VStack(alignment: .leading, spacing: 8) {
                    metadataLabels
                    autoCropPillButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 10) {
                    metadataLabels
                        .layoutPriority(0)
                    Spacer(minLength: 8)
                    autoCropPillButton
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
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if newSize.width.isFinite && newSize.width > 0 && abs(newSize.width - measuredBottomBarWidth) > 0.5 {
                measuredBottomBarWidth = newSize.width
            }
            onBottomBarHeightChange?(newSize.height)
        }
    }

    private var metadataLabels: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(metrics.pageIndicatorText)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(glass.textPrimary)
                    .lineLimit(1)

                Text("·")
                    .font(.caption)
                    .foregroundStyle(glass.textSecondary)
                    .accessibilityHidden(true)

                Text(metrics.percentageText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(glass.textSecondary)
                    .lineLimit(1)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)

            HStack(spacing: 6) {
                Text(metrics.remainingPagesText)
                    .font(.caption)
                    .foregroundStyle(glass.textSecondary)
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
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .accessibilityElement(children: .combine)
    }

    private var autoCropPillButton: some View {
        let isActive = state.autoCropMargins

        return Button {
            state.toggleAutoCropMargins()
        } label: {
            autoCropPillLabel(isActive: isActive)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Recadrage automatique des marges")
        .accessibilityValue(isActive ? "Activé" : "Désactivé")
        .accessibilityHint("Réduit automatiquement les marges blanches des pages")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    @ViewBuilder
    private func autoCropPillLabel(isActive: Bool) -> some View {
        let content = HStack(spacing: 5) {
            Image(systemName: "crop")
                .font(.caption.weight(.semibold))
            Text("Recadrage")
                .font(.caption.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(isActive ? glass.accentButtonText : glass.textPrimary)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(minHeight: 34)

        if isActive {
            content
                .background {
                    ZStack {
                        Capsule(style: .continuous)
                            .fill(glass.accentButtonBg)
                        if !isReducedGlass {
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(glass.isDark ? 0.16 : 0.24),
                                            .clear
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .center
                                    )
                                )
                        }
                    }
                }
                .clipShape(Capsule(style: .continuous))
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
        } else {
            content
                .background {
                    Capsule(style: .continuous)
                        .fill(isReducedGlass ? glass.reducedTransparencyBg : glass.segmentedTrackBg)
                }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(glass.hairline, lineWidth: 1)
                        .allowsHitTesting(false)
                }
        }
    }
}
