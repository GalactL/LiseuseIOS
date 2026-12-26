import SwiftUI

/// Ultra-minimalist Kindle-style floating HUD for the full-screen PDF reader.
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

    @State private var scrubbedPageIndex: Double? = nil
    @State private var isScrubbing: Bool = false

    init(
        state: PDFReaderState,
        onClose: @escaping () -> Void,
        onOpenDisplaySettings: @escaping () -> Void,
        isCurrentPageBookmarked: Bool = false,
        onToggleBookmark: @escaping () -> Void = {},
        onOpenBookmarks: @escaping () -> Void = {},
        onOpenOutline: @escaping () -> Void = {},
        onOpenSearch: @escaping () -> Void = {}
    ) {
        self.state = state
        self.onClose = onClose
        self.onOpenDisplaySettings = onOpenDisplaySettings
        self.isCurrentPageBookmarked = isCurrentPageBookmarked
        self.onToggleBookmark = onToggleBookmark
        self.onOpenBookmarks = onOpenBookmarks
        self.onOpenOutline = onOpenOutline
        self.onOpenSearch = onOpenSearch
    }

    private var theme: ReadingTheme {
        state.theme
    }

    private var metrics: PDFReadingMetrics {
        let activePage = scrubbedPageIndex.map { Int($0.rounded()) } ?? state.currentPageIndex
        return PDFReadingMetrics(currentPageIndex: activePage, pageCount: state.pageCount)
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
                if state.pageCount <= 1 {
                    return 1.0
                }
                return scrubbedPageIndex ?? Double(state.currentPageIndex)
            },
            set: { newValue in
                guard state.pageCount > 1 else {
                    return
                }
                let clamped = min(max(newValue, 0), Double(state.pageCount - 1))
                let targetPage = Int(clamped.rounded())
                if isScrubbing {
                    scrubbedPageIndex = clamped
                    state.goToPage(targetPage, persist: false)
                } else {
                    scrubbedPageIndex = nil
                    state.goToPage(targetPage, persist: true)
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
                    Image(systemName: isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
                        .font(.body.weight(.medium))
                        .foregroundStyle(isCurrentPageBookmarked ? bookmarkActiveColor : primaryColor)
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
                .accessibilityValue(isCurrentPageBookmarked ? "Enregistré" : "Non enregistré")
                .accessibilityHint("Ajoute ou retire un marque-page sur cette page. Appui long pour voir tous les marque-pages.")
                .accessibilityAddTraits(isCurrentPageBookmarked ? .isSelected : [])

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

                Button(action: onOpenDisplaySettings) {
                    Image(systemName: "textformat.size")
                        .font(.body.weight(.medium))
                        .foregroundStyle(primaryColor)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Réglages d'affichage")
                .accessibilityHint("Choisir le thème de lecture, le recadrage des marges et les transitions")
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
                in: 0...Double(max(1, state.pageCount - 1)),
                step: 1,
                onEditingChanged: { isEditing in
                    guard state.pageCount > 1 else {
                        isScrubbing = false
                        scrubbedPageIndex = nil
                        return
                    }
                    isScrubbing = isEditing
                    if !isEditing {
                        let finalPage = Int((scrubbedPageIndex ?? Double(state.currentPageIndex)).rounded())
                        scrubbedPageIndex = nil
                        state.goToPage(finalPage, persist: true)
                    }
                }
            )
            .tint(primaryColor)
            .disabled(state.pageCount <= 1)
            .accessibilityLabel("Progression de lecture")
            .accessibilityValue("\(metrics.pageIndicatorText), \(metrics.percentageText)")

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    metadataLabels
                    Spacer(minLength: 8)
                    autoCropPillButton
                }

                VStack(alignment: .leading, spacing: 8) {
                    metadataLabels
                    autoCropPillButton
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

    private var metadataLabels: some View {
        HStack(spacing: 6) {
            Text(metrics.pageIndicatorText)
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(primaryColor)
                .lineLimit(1)

            Text("·")
                .font(.caption)
                .foregroundStyle(secondaryColor)
                .accessibilityHidden(true)

            Text(metrics.percentageText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(secondaryColor)
                .lineLimit(1)

            Text("·")
                .font(.caption)
                .foregroundStyle(secondaryColor)
                .accessibilityHidden(true)

            Text(metrics.remainingPagesText)
                .font(.caption)
                .foregroundStyle(secondaryColor)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var autoCropPillButton: some View {
        let isActive = state.autoCropMargins

        return Button {
            state.toggleAutoCropMargins()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "crop")
                    .font(.caption.weight(.semibold))
                Text("Recadrage")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? theme.backgroundColor : primaryColor)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .frame(minHeight: 34)
            .background(
                Capsule()
                    .fill(isActive ? primaryColor : Color.clear)
            )
            .overlay(
                Capsule()
                    .stroke(isActive ? primaryColor : borderColor, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Recadrage automatique des marges")
        .accessibilityValue(isActive ? "Activé" : "Désactivé")
        .accessibilityHint("Réduit automatiquement les marges blanches des pages")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
