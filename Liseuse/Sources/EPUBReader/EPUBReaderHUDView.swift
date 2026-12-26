import SwiftUI

/// Ultra-minimalist Kindle-style floating HUD for the full-screen EPUB reader.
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

    @State private var scrubbedProgress: Double? = nil
    @State private var isScrubbing: Bool = false

    init(
        state: EPUBReaderState,
        onClose: @escaping () -> Void,
        onOpenTypographySettings: @escaping () -> Void,
        isCurrentPositionBookmarked: Bool = false,
        onToggleBookmark: @escaping () -> Void = {},
        onOpenBookmarks: @escaping () -> Void = {},
        onOpenOutline: @escaping () -> Void = {},
        onOpenSearch: @escaping () -> Void = {}
    ) {
        self.state = state
        self.onClose = onClose
        self.onOpenTypographySettings = onOpenTypographySettings
        self.isCurrentPositionBookmarked = isCurrentPositionBookmarked
        self.onToggleBookmark = onToggleBookmark
        self.onOpenBookmarks = onOpenBookmarks
        self.onOpenOutline = onOpenOutline
        self.onOpenSearch = onOpenSearch
    }

    private var theme: ReadingTheme {
        state.theme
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
                currentPageInChapter: state.currentChapterIndex == lastIndex ? state.currentPageInChapter : 0,
                totalPagesInChapter: state.currentChapterIndex == lastIndex ? state.totalPagesInChapter : 1
            )
        }

        let scaled = clampedGlobal * Double(state.chapterCount)
        let targetChapter = min(max(Int(floor(scaled)), 0), state.chapterCount - 1)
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

    private var primaryColor: Color {
        theme.foregroundColor
    }

    private var secondaryColor: Color {
        switch theme {
        case .papier, .sepia:
            return EditorialPalette.pierre
        case .nuit:
            return EditorialPalette.encreNuit.opacity(0.68)
        }
    }

    private var surfaceColor: Color {
        switch theme {
        case .papier:
            return EditorialPalette.surfaceElevee.opacity(0.96)
        case .sepia:
            return EditorialPalette.sepia.opacity(0.96)
        case .nuit:
            return Color(hex: 0x1E1E1C).opacity(0.96)
        }
    }

    private var borderColor: Color {
        switch theme {
        case .papier:
            return EditorialPalette.bordure
        case .sepia:
            return EditorialPalette.encre.opacity(0.14)
        case .nuit:
            return EditorialPalette.encreNuit.opacity(0.14)
        }
    }

    private var bookmarkActiveColor: Color {
        switch theme {
        case .papier, .sepia:
            return Color(hex: 0x9A6B16)
        case .nuit:
            return Color(hex: 0xE5B84B)
        }
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: {
                scrubbedProgress ?? state.metrics.globalProgressFraction
            },
            set: { newValue in
                guard state.chapterCount > 0 else {
                    return
                }
                let clamped = min(max(newValue, 0.0), 1.0)
                if isScrubbing {
                    scrubbedProgress = clamped
                } else {
                    scrubbedProgress = nil
                    state.seekToGlobalProgress(clamped)
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomBar
        }
        .opacity(state.isHUDVisible ? 1.0 : 0.0)
        .allowsHitTesting(state.isHUDVisible)
        .accessibilityHidden(!state.isHUDVisible)
        .animation(.easeInOut(duration: 0.2), value: state.isHUDVisible)
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 6) {
            Button(action: onClose) {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(primaryColor)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer")
            .accessibilityHint("Revenir à la bibliothèque")

            Text(state.bookTitle)
                .font(.system(.subheadline, design: .serif).weight(.medium))
                .foregroundStyle(primaryColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 0) {
                Button(action: onToggleBookmark) {
                    Image(systemName: isCurrentPositionBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.body.weight(.medium))
                        .foregroundStyle(isCurrentPositionBookmarked ? bookmarkActiveColor : primaryColor)
                        .frame(width: 44, height: 44)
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
                        .foregroundStyle(primaryColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sommaire et marque-pages")

                Button(action: onOpenSearch) {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.medium))
                        .foregroundStyle(primaryColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rechercher dans le livre")

                Button(action: onOpenTypographySettings) {
                    Image(systemName: "textformat.size")
                        .font(.body.weight(.medium))
                        .foregroundStyle(primaryColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Réglages d'affichage")
                .accessibilityHint("Choisir le thème, la police, la taille du texte et l'interligne")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(surfaceColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(theme == .nuit ? 0.32 : 0.08), radius: 10, x: 0, y: 4)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        VStack(spacing: 10) {
            Slider(
                value: sliderBinding,
                in: 0.0...1.0,
                onEditingChanged: { isEditing in
                    guard state.chapterCount > 0 else {
                        isScrubbing = false
                        scrubbedProgress = nil
                        return
                    }
                    isScrubbing = isEditing
                    if !isEditing {
                        let finalProgress = scrubbedProgress ?? state.metrics.globalProgressFraction
                        scrubbedProgress = nil
                        state.seekToGlobalProgress(finalProgress)
                    }
                }
            )
            .tint(primaryColor)
            .disabled(state.chapterCount <= 0)
            .accessibilityLabel("Progression de lecture")
            .accessibilityValue("\(metrics.chapterIndicatorText), \(metrics.chapterPageText), \(metrics.percentageText)")

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    chapterSummaryLabel
                    Spacer(minLength: 8)
                    pageAndPercentageLabels
                }

                VStack(alignment: .leading, spacing: 6) {
                    chapterSummaryLabel
                    pageAndPercentageLabels
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(surfaceColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(theme == .nuit ? 0.36 : 0.08), radius: 12, x: 0, y: 4)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private var chapterSummaryLabel: some View {
        HStack(spacing: 6) {
            Text(metrics.chapterIndicatorText)
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(primaryColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            if let chapterTitle = metrics.chapterTitle, !chapterTitle.isEmpty {
                Text("·")
                    .font(.caption)
                    .foregroundStyle(secondaryColor)
                    .accessibilityHidden(true)

                Text(chapterTitle)
                    .font(.caption)
                    .foregroundStyle(secondaryColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var pageAndPercentageLabels: some View {
        HStack(spacing: 6) {
            Text(metrics.chapterPageText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(secondaryColor)
                .lineLimit(1)

            Text("·")
                .font(.caption)
                .foregroundStyle(secondaryColor)
                .accessibilityHidden(true)

            Text(metrics.percentageText)
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(primaryColor)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
